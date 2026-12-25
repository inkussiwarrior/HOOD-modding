class_name StoreEmployeeNpc
extends Npc

## A shop's hired employee (Upgrades.exe EMPLOYEE branch,
## [constant StoreCatalog.PERK_EMPLOYEE]). Spawned and dismissed by [Stores]
## only, one per owned shop that orders stock, with the name the crew gave
## him (spawn payload `employee_name`, every peer).
##
## Host-run: he waits at his stand (by the store computer or the shopkeeper,
## [method Stores.employee_stand]). When a Stock.gom van has boxes for the
## shop and a sale shelf stands in it, he walks to the van, takes a box
## ([method Stores.employee_take_box]), carries it to the nearest shelf and
## shelves it the way a thrown box does ([method Stores.employee_shelve]),
## box after box, then walks back. No shelves: he waits (and says so). A
## shelf gone mid-carry: the next one, else the box goes back in the van (or
## down at his feet when the van left). The carried box is the real
## [StoreBox]: frozen, no collision, meta `carrier_peer` = [constant CARRIER]
## so no player grabs it; every peer draws it in his arms through `net_box`
## ([method CharacterVisual.set_carry_prop]).
##
## He walks on the navmesh with the shop's keys ([method opens_doors]) and
## does not collide with placed props (shelves, furniture); a walk that makes
## no headway for [constant STUCK_SECONDS] while nobody sees him (or
## [constant STUCK_HARD_SECONDS] anyway) puts him at the goal.

## `carrier_peer` meta on the box in his hands (no player holds it).
const CARRIER := -7
const OPT_WHY := &"employee_why"
const OPT_JOB := &"employee_job"
const NO_SHELVES_LINE := "There are no shelves to stock up."
const NO_DELIVERY_LINE := "There is no stock delivery yet, boss."
const JOB_LINE := "I'm gonna make sure all the shelves are stocked, boss. Just make sure you order the stock."
const BUSY_LINE := "I'm on it, boss."
const WORK_SPEED := 1.9
## Seconds between looks for a box while idle.
const CHECK_EVERY := 0.5
## Flat metres from a walk's goal that count as there.
const BOX_REACH := 1.1
const VAN_REACH := 1.4
const SHELF_REACH := 1.0
const STAND_REACH := 0.6
## Pushed further than this off his stand while idle, he walks back.
const OFF_STAND := 1.2
const STUCK_SECONDS := 5.0
const STUCK_HARD_SECONDS := 14.0
## A player this close with a clear line sees him (no warp then).
const SEEN_RANGE := 32.0
## Where the box sits in front of him (server body; peers draw it in the arms).
const BOX_HOLD := Vector3(0.0, 1.0, -0.4)
## Every peer: the name over his head shows inside this range.
const NAME_RANGE := 7.0

enum Work { IDLE, TO_BOX, TO_SHELF, PUT_BACK, RETURN }

## Smoke: walks finished by the stuck warp.
static var stuck_warps := 0

var business: StringName = &""
var employee_name: String = ""
## Every peer: the name of the [StoreBox] in his arms ("" = none).
var net_box: String = "":
	set(value):
		if value == net_box:
			return
		net_box = value
		_bind_carry()

# Server.
var work: Work = Work.IDLE
var _stand := Transform3D(Basis.IDENTITY, Vector3.INF)
var _box: StoreBox
var _aimed: StoreBox
var _shelf: StoreShelf
var _goal := Vector3.INF
var _check_left := 0.0
var _best_gap := INF
var _stuck_for := 0.0
var _told_no_shelves := false
# Every peer.
var _carried: Node3D
var _resolve_left := 0.0
var _tag_left := 0.0


## Spawned by [Stores]: the floor guard watches him, like a job's people.
func _init() -> void:
	floor_guarded = true


## The spawn payload, before the body enters the tree (every peer).
func apply_spawn_extra(data: Dictionary) -> void:
	business = StringName(data.get("business", &""))
	employee_name = String(data.get("employee_name", ""))
	if is_node_ready():
		_apply_name()


func _ready() -> void:
	super._ready()
	# Through placed props (sale shelves, furniture): the navmesh already walks
	# round their footprints, and he must never get wedged in a fit-out.
	collision_mask = 1 | 128
	if name_tag != null:
		name_tag.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_apply_name()
	_bind_carry()


func _apply_archetype() -> void:
	super._apply_archetype()
	_apply_name()


func _apply_name() -> void:
	if employee_name.is_empty():
		return
	display_name = employee_name
	storage_label = "%s's pockets" % employee_name
	if name_tag != null:
		name_tag.text = employee_name
	if interactable != null:
		interactable.display_name = employee_name
		interactable.name_context = &""
		interactable.refresh_visuals()
	_refresh_living_interactable()


## The player gave the name: the prompt shows it as typed, never translated.
func _refresh_living_interactable() -> void:
	super._refresh_living_interactable()
	if interactable != null and can_talk() and not is_dead():
		interactable.prompt_provider = _talk_prompt


func _talk_prompt(_player: Node) -> String:
	if Loc.is_english():
		return "Talk to %s" % employee_name # NO_TRANSLATE
	return Loc.text("{verb} {object}").format({"verb": Loc.text("Talk to"), "object": employee_name})


func speaker_is_name() -> bool:
	return true


## Batch 10: nobody can hurt him. The host drops every hit, knock and
## run-over at the root ([method Npc.apply_hit], [method Npc.apply_prop_knock],
## [method Vehicle._server_run_over]: bullets, blades, fists, blasts, thrown
## props, cars), deep water puts him back on his stand ([method Npc.drown]),
## pickpockets are refused ([NpcPickpocket]) and a round stops on him like on
## a wall (no hit marker, [Projectile]). No hit lands, so no kill, no wanted.
func is_protected_npc() -> bool:
	return true


## Nothing he hears or takes (shots, a swing at him) makes him run, swing
## back or dial 911 ([method Npc.hear_combat], [method Npc.react_to_attack]).
func can_panic() -> bool:
	return false


func can_be_robbed() -> bool:
	return false


func reports_crime() -> bool:
	return false


func _can_spot_guns() -> bool:
	return false


## He has the shop's keys.
func opens_doors() -> bool:
	return true


## A run keeps the shop's interior awake (floors in, shelves live).
func _floor_hunting() -> bool:
	return work != Work.IDLE


func _needs_full_tick() -> bool:
	return super._needs_full_tick() or work != Work.IDLE


func _calm_idle() -> bool:
	return work == Work.IDLE and super._calm_idle()


func is_working() -> bool:
	return work != Work.IDLE and work != Work.RETURN


## Server: his walking pace on a run, [constant WORK_SPEED] times the shop's
## Stocking Speed ([constant StoreCatalog.PERK_STOCK_SPEED]).
func work_speed() -> float:
	return WORK_SPEED * StoreCatalog.stock_speed_mult(Stores.perk_level(business, StoreCatalog.PERK_STOCK_SPEED))


## Server: he is out working the floor: alive, not dozing far from every
## player ([constant Npc.FREEZE_RANGE]) and not held still because his shop's
## interior sleeps ([method Npc._guard_floor]; a run keeps it awake). False:
## [Stores] stocks for him off-screen ([method Stores.employee_away]).
func on_duty() -> bool:
	return not is_dead() and not _asleep and not floor_held


func carried_box() -> StoreBox:
	return _box if is_instance_valid(_box) and not _box.is_queued_for_deletion() else null


## Server: where he waits between deliveries (feet, -Z facing the floor).
func set_stand(xform: Transform3D) -> void:
	_stand = xform
	home_position = xform.origin
	var forward := -xform.basis.z
	post_yaw = atan2(-forward.x, -forward.z) if Vector2(forward.x, forward.z).length() > 0.01 else world_yaw()


func stand() -> Transform3D:
	return _stand


# --------------------------------------------------------------------------
# Talk
# --------------------------------------------------------------------------

func _open_dialogue(player: Player) -> void:
	_present_to(player.peer_id, DialogueBank.random_line(archetype, "greeting"), _talk_options())


func _talk_options() -> Array:
	return [
		{"id": OPT_WHY, "label": "Why aren't you working?"},
		{"id": OPT_JOB, "label": "What's your job?"},
		{"id": &"leave", "label": "Leave"},
	]


func _handle_option(option_id: StringName, peer: int) -> void:
	match option_id:
		OPT_WHY:
			_present_to(peer, why_line(), _talk_options())
		OPT_JOB:
			_present_to(peer, JOB_LINE, _talk_options())
		_:
			super._handle_option(option_id, peer)


## Server: his answer to "Why aren't you working?".
func why_line() -> String:
	if is_working():
		return BUSY_LINE
	match Stores.employee_status(business):
		Stores.EMPLOYEE_NO_DELIVERY:
			return NO_DELIVERY_LINE
		Stores.EMPLOYEE_NO_SHELVES:
			return NO_SHELVES_LINE
	return BUSY_LINE


# --------------------------------------------------------------------------
# Work (server)
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	# Down (shot, run over): the box falls out of his arms.
	if _box != null and NetUtil.is_server(self) and (is_dead() or _ragdolling):
		_put_down_here()
	super._physics_process(delta)


func _simulate(delta: float) -> void:
	if _talking_to != 0 or is_dead() or business == &"":
		super._simulate(delta)
		_hold_box()
		return
	if _box != null and carried_box() == null:
		# The box left the world (a load, a reset): nothing in his hands now.
		_clear_carry()
		_go_home()
	if work == Work.IDLE or work == Work.RETURN:
		_check_left -= delta
		if _check_left <= 0.0:
			_check_left = CHECK_EVERY
			_look_for_work()
	if work == Work.IDLE:
		if _stand.origin != Vector3.INF and _flat_gap(_stand.origin) > OFF_STAND:
			_go_home()
		else:
			super._simulate(delta)
			return
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0
	match work:
		Work.TO_BOX:
			_tick_to_box(delta)
		Work.TO_SHELF:
			_tick_to_shelf(delta)
		Work.PUT_BACK:
			_tick_put_back(delta)
		Work.RETURN:
			_tick_return(delta)
	if not _resting_in_place():
		nav.move(delta)
	_hold_full()
	_hold_box()
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state


func _look_for_work() -> void:
	var box := Stores.employee_next_box(business, global_position)
	if box == null:
		_told_no_shelves = false
		return
	if StoreShelf.live_in(business, get_tree()).is_empty():
		# The guard: a van waits and nothing to stock. He stays put.
		if not _told_no_shelves:
			_told_no_shelves = true
			say_line(NO_SHELVES_LINE)
		return
	_told_no_shelves = false
	_aim_box(box)


func _aim_box(box: StoreBox) -> void:
	_aimed = box
	work = Work.TO_BOX
	_set_goal(Stores.employee_box_point(business, box))


func _set_goal(at: Vector3) -> void:
	_goal = at
	_best_gap = INF
	_stuck_for = 0.0
	nav.clear()


func _go_home() -> void:
	_aimed = null
	_shelf = null
	if _stand.origin == Vector3.INF:
		work = Work.IDLE
		return
	work = Work.RETURN
	_set_goal(_stand.origin)


func _tick_to_box(delta: float) -> void:
	if not Stores.employee_box_free(business, _aimed):
		# Taken by a crewmate, thrown onto a shelf or gone: the next one.
		var next := Stores.employee_next_box(business, global_position)
		if next != null:
			_aim_box(next)
		else:
			_go_home()
		return
	# A loose box can still roll: follow it.
	var at := Stores.employee_box_point(business, _aimed)
	if at.distance_to(_goal) > 0.5:
		_goal = at
	if _arrived(_goal, VAN_REACH if _aimed.has_meta(&"cargo_hold") else BOX_REACH, delta):
		if Stores.employee_take_box(business, _aimed, self):
			_box = _aimed
			_aimed = null
			net_box = String(_box.name)
			_aim_shelf()
		else:
			_go_home()


func _aim_shelf() -> void:
	_shelf = Stores.employee_shelf(business, global_position)
	if _shelf == null:
		# No shelf left to take it: back where it came from.
		work = Work.PUT_BACK
		var back := Stores.employee_van_point(business)
		if back == Vector3.INF:
			_put_down_here()
			_go_home()
			return
		_set_goal(back)
		return
	work = Work.TO_SHELF
	_set_goal(Stores.employee_shelf_point(business, _shelf, global_position))


func _tick_to_shelf(delta: float) -> void:
	if not Stores.employee_shelf_live(business, _shelf):
		_aim_shelf()
		return
	if not _arrived(_goal, SHELF_REACH, delta):
		return
	_face(_shelf.global_position)
	var box := _box
	_clear_carry()
	if not Stores.employee_shelve(business, box, _shelf):
		# Refused (the shop changed hands meanwhile): it goes down here.
		_drop_box(box, _drop_spot())
	_shelf = null
	var next := Stores.employee_next_box(business, global_position)
	if next != null and not StoreShelf.live_in(business, get_tree()).is_empty():
		_aim_box(next)
	else:
		_go_home()


func _tick_put_back(delta: float) -> void:
	var back := Stores.employee_van_point(business)
	if back == Vector3.INF:
		# The van left: the box goes down where he stands.
		_put_down_here()
		_go_home()
		return
	if back.distance_to(_goal) > 0.5:
		_goal = back
	if not _arrived(_goal, VAN_REACH, delta):
		return
	var box := _box
	_clear_carry()
	Stores.employee_put_back(business, box, _drop_spot())
	_go_home()


func _tick_return(delta: float) -> void:
	if _arrived(_goal, STAND_REACH, delta):
		work = Work.IDLE
		_state = 0
		velocity = Vector3(0.0, velocity.y, 0.0)


## Walks toward [param goal]; true once within [param reach] (flat). A walk
## that makes no headway is ended by [method _warp].
func _arrived(goal: Vector3, reach: float, delta: float) -> bool:
	if goal == Vector3.INF:
		return true
	var gap := _flat_gap(goal)
	if gap <= reach and absf(goal.y - global_position.y) < 1.6:
		velocity = Vector3(0.0, velocity.y, 0.0)
		_state = 0
		return true
	if ped_walk_toward(goal, delta, work_speed()):
		return true
	if gap < _best_gap - 0.25:
		_best_gap = gap
		_stuck_for = 0.0
		return false
	_stuck_for += delta
	if _stuck_for >= STUCK_HARD_SECONDS or (_stuck_for >= STUCK_SECONDS and not _seen(goal)):
		_warp(goal)
		return true
	return false


## Stuck: stand him at [param goal] (on the navmesh when there is one).
func _warp(goal: Vector3) -> void:
	var at := goal
	if NpcNav.is_ready():
		var on := NpcNav.closest_point(goal)
		if on != Vector3.INF and on.distance_to(goal) < 2.0:
			at = on
	global_position = at + Vector3.UP * 0.05
	velocity = Vector3.ZERO
	nav.clear()
	_best_gap = INF
	_stuck_for = 0.0
	stuck_warps += 1
	reset_physics_interpolation()


## A player near him or [param goal] with a clear line to either.
func _seen(goal: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Node3D
		if player == null:
			continue
		var eye := player.global_position + Vector3.UP * 1.6
		for at: Vector3 in [global_position, goal]:
			if eye.distance_to(at) > SEEN_RANGE:
				continue
			var query := PhysicsRayQueryParameters3D.create(eye, at + Vector3.UP * 1.2, 1)
			if space.intersect_ray(query).is_empty():
				return true
	return false


func _flat_gap(at: Vector3) -> float:
	return Vector2(at.x - global_position.x, at.z - global_position.z).length()


func _face(at: Vector3) -> void:
	var to := at - global_position
	if Vector2(to.x, to.z).length() > 0.05:
		set_world_yaw(atan2(-to.x, -to.z))


## Where a box he lets go of lands: just in front of him, on the floor.
func _drop_spot() -> Vector3:
	return global_position + (-global_basis.z) * 0.55 + Vector3.UP * 0.3


## Server: he is sent off ([method Stores._dismiss_employee]): the box in
## his arms goes down where he stands.
func server_drop_carry() -> void:
	if carried_box() != null:
		_put_down_here()
	elif _box != null:
		_clear_carry()


func _put_down_here() -> void:
	var box := _box
	_clear_carry()
	_drop_box(box, _drop_spot())


func _drop_box(box: StoreBox, at: Vector3) -> void:
	if box != null and is_instance_valid(box) and not box.is_queued_for_deletion():
		Stores.employee_drop_box(box, at)


func _clear_carry() -> void:
	_box = null
	net_box = ""


## Server: the box rides in front of his chest (peers draw it in his arms).
func _hold_box() -> void:
	var box := carried_box()
	if box == null:
		return
	box.global_transform = Transform3D(Basis(Vector3.UP, world_yaw()), global_transform * BOX_HOLD)
	PhysicsUtil.flush_pose(box, true)


## Server, leaving the world (dismissed, sold, a reset): never keep a box.
func _exit_tree() -> void:
	if NetUtil.is_server(self) and carried_box() != null and _box.is_inside_tree():
		var box := _box
		_box = null
		Stores.employee_drop_box(box, box.global_position)


# --------------------------------------------------------------------------
# Every peer: the box in his arms, the name over his head
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if net_box != "" and _carried == null:
		_resolve_left -= delta
		if _resolve_left <= 0.0:
			_resolve_left = 0.5
			_bind_carry()
	_tag_left -= delta
	if _tag_left <= 0.0 and name_tag != null:
		_tag_left = 0.25
		var local := _local_player()
		name_tag.visible = not employee_name.is_empty() and not is_dead() and local != null \
			and local.global_position.distance_to(global_position) <= NAME_RANGE


func _bind_carry() -> void:
	if not is_node_ready():
		return
	var box: Node3D = null
	if net_box != "" and WorldRuntime.current != null and WorldRuntime.current.props_root != null:
		box = WorldRuntime.current.props_root.get_node_or_null(NodePath(net_box)) as Node3D
	if box == _carried:
		return
	var old := _carried
	_carried = box
	if is_instance_valid(old):
		if character != null and character.carry_prop() == old:
			character.set_carry_prop(null)
		# A client's copy takes its collision back (the host's body is Stores').
		if not NetUtil.is_server(self) and old is RigidBody3D and old.has_method(&"restore_collision"):
			old.call(&"restore_collision")
	if box != null:
		if not NetUtil.is_server(self) and box is RigidBody3D:
			(box as RigidBody3D).collision_layer = 0
			(box as RigidBody3D).collision_mask = 0
		if character != null:
			character.set_carry_prop(box)
