class_name ResidentNpc
extends HostileNpc

## Someone who lives in one of a [BuildingInterior]'s flats. Spawned and
## despawned by [ApartmentResidents].
##
## Routine: potters between the flat's rooms, sits on the couch, sleeps in bed
## at night. Residents hold keys: they open shut doors on their way and close
## them behind (locking the flat's own door again).
##
## Awake, they notice a player they can see inside the flat or one walking
## about it uncrouched within earshot (picking the front door from the landing
## goes unnoticed). Asleep,
## only uncrouched footsteps inside the flat wake them. The eye meter fills;
## when it is full a coward runs out and dials 911, a shooter draws a pistol
## and a stabber pulls a knife. They give up the fight past
## [constant LEASH] from home.


enum Temper { COWARD, SHOOTER, STABBER }
enum Routine { IDLE, SIT, SLEEP, ARRIVE }
enum Pose { NONE, SIT, SLEEP }

const SLEEP_CLIP := &"sleep_position"
const NIGHT_FROM := 22
const NIGHT_UNTIL := 6
const AWARE_TICK := 0.25
const SIGHT_RANGE := 10.0
## Shoes on the floor of the flat, awake / asleep.
const STEP_HEAR_RANGE := 6.5
const SLEEP_HEAR_RANGE := 5.0
## Meter per second: seen close / seen at range / heard.
const SEEN_FILL := Vector2(0.9, 0.35)
const HEARD_FILL := 0.28
const SLEEP_FILL := 0.4
const DECAY := 1.0 / 7.0
## Asleep: they wake up (and look) once the meter is this full.
const WAKE_AT := 0.35
const LEASH := 30.0
const HEAR_COMBAT_RANGE := 14.0
const WALK_GIVE_UP := 30.0
const PLAYER_LOUD := [1, 2, 3]  # Player.MoveState WALK, RUN, AIR
const PANIC_LINES := [
	"Get out of my flat!",
	"Someone's breaking in! Police!",
	"Help! I'm calling the police!",
]
const FIGHT_LINES := [
	"Wrong flat, mate.",
	"You picked the wrong door.",
	"Get out of my home!",
	"Not in my house!",
]

var net_pose: int = Pose.NONE
## Which bed / seat in the flat [member net_pose] is using. -1 when standing.
var net_spot: int = -1

var home: BuildingInterior
var apartment := -1
var temper: int = Temper.COWARD

var _home_path := NodePath()
var _start := Routine.IDLE
var _start_spot := -1
var _goal := Vector3.INF
var _goal_pose: int = Pose.NONE
var _goal_spot := -1
var _goal_age := 0.0
var _wait := 0.0
var _pose_exit := Vector3.INF
var _aware_wait := 0.0
var _aware_rate := 0.0
var _closing: Node
## A walk being planned on a worker thread ([method _ask_walk]) and what it
## is for: the pose and spot at its end, the door to shut there.
var _ask: NpcNav.PathJob = null
var _ask_pose: int = Pose.NONE
var _ask_spot := -1
var _ask_door: Node
## Skip the lock-up check once (its walk had no way to the door).
var _skip_lock := false
var _shown_pose := -1
## Floating "zZz" over a resident asleep in bed. Built on first sleep.
var _snore: Label3D
var _collider_rest := Transform3D.IDENTITY


## From the spawn payload, on every peer, before the node enters the tree.
func apply_spawn_extra(data: Dictionary) -> void:
	_home_path = NodePath(String(data.get("home", "")))
	apartment = int(data.get("apt", -1))
	temper = int(data.get("temper", Temper.COWARD))
	_start = int(data.get("start", Routine.IDLE)) as Routine
	_start_spot = int(data.get("spot", -1))
	_cull_range = float(data.get("cull", 30.0))
	wander_radius = 0.0


func _ready() -> void:
	super._ready()
	ambient_chance_per_second = 0.012
	if collider != null:
		_collider_rest = collider.transform
	home = get_node_or_null(_home_path) as BuildingInterior
	if not NetUtil.is_server(self):
		return
	net_melee = temper == Temper.STABBER
	if home == null or apartment < 0:
		return
	home_position = _home_anchor()
	match _start:
		Routine.SLEEP:
			_take_pose(Pose.SLEEP, _start_spot)
		Routine.SIT:
			_take_pose(Pose.SIT, _start_spot)
		Routine.ARRIVE:
			_go_wander(true)
		_:
			_wait = randf_range(1.0, 5.0)


static func is_night() -> bool:
	var hour := int(GameState.time_of_day * 24.0) % 24
	return hour >= NIGHT_FROM or hour < NIGHT_UNTIL


func _ensure_brain() -> void:
	pass


func can_panic() -> bool:
	return temper == Temper.COWARD and not is_dead() and not _ragdolling \
		and net_carried_by == 0


## Walls and floors in between: only shots in the same stairwell or flat count.
func hear_combat(origin: Vector3, kind: StringName) -> void:
	if origin.distance_to(global_position) > HEAR_COMBAT_RANGE:
		return
	super.hear_combat(origin, kind)


func _combat_source() -> StringName:
	return &"resident"


func opens_doors() -> bool:
	return true


func _home_awake() -> bool:
	return home != null and is_instance_valid(home) and home.is_interior_active()


func _home_anchor() -> Vector3:
	var points := home.apartment_points(apartment)
	return points[0] if not points.is_empty() else global_position


# --- simulation ---------------------------------------------------------------


func _physics_process(delta: float) -> void:
	if NetUtil.is_server(self):
		if _ragdolling and net_pose != Pose.NONE:
			net_pose = Pose.NONE
		# Asleep, the interior's floors collide with nothing. Hold still until
		# someone comes back (or the spawner takes this body away).
		if not _home_awake() and not _ragdolling:
			if is_dead():
				queue_free()
				return
			if _aggro:
				_reset_hunt()
			if _calling_peer != 0:
				_tick_call(delta)
				net_call = Npc.net_meter(_call_progress) if _calling_peer != 0 else 0.0
			_panic_left = 0.0
			velocity = Vector3.ZERO
			_update_visual()
			return
	super._physics_process(delta)


## Sat down or in bed is as still as standing (the pose skips the floor
## sweep, so it never reads as on the floor): think on its turn near a player.
func _calm_idle() -> bool:
	if net_pose != Pose.NONE:
		return _state == 0 and not is_busy()
	return super._calm_idle()


func _simulate(delta: float) -> void:
	if _aggro:
		if _suspect != null and is_instance_valid(_suspect) \
				and _suspect.global_position.distance_to(home_position) > LEASH:
			_reset_hunt()
			return
		nav.door_behind = null
		super._simulate(delta)
		return
	if net_pose != Pose.NONE and (_panic_left > 0.0 or _calling_peer != 0):
		_leave_pose()
	if net_pose != Pose.NONE:
		nav.tick_door_behind(delta)
		_tick_awareness(delta)
		if net_pose != Pose.NONE:
			_tick_pose(delta)
		velocity = Vector3.ZERO
		_state = 0
		net_position = global_position
		net_yaw = world_yaw()
		net_state = _state
		return
	if _panic_left > 0.0:
		nav.door_behind = null
	else:
		nav.tick_door_behind(delta)
	super._simulate(delta)


## The base loop calls this for idle walkers; here it drives the routine.
func ped_tick_route(delta: float) -> void:
	if home == null or apartment < 0:
		ped_stand(delta)
		return
	if _ask != null:
		# Standing while the worker thread plans the walk.
		_state = 0
		ped_stand(delta)
		if _ask.is_done():
			var job := _ask
			_ask = null
			_take_asked_walk(job)
		return
	if _goal != Vector3.INF:
		var to := _goal - global_position
		if Vector2(to.x, to.z).length() < 0.8 and absf(to.y) < 1.2:
			_goal = Vector3.INF
			_state = 0
			_arrived()
			return
		_goal_age += delta
		if _goal_age > WALK_GIVE_UP:
			_goal = Vector3.INF
			_wait = randf_range(1.0, 3.0)
			return
		if nav.goal_stuck(_goal, delta):
			# Furniture in the way: next to the seat or bed takes it anyway,
			# anything further off is dropped for something else.
			var near := Vector2(to.x, to.z).length() < GOAL_NEAR_ENOUGH and absf(to.y) < 1.2
			_goal = Vector3.INF
			_state = 0
			ped_clear_chase()
			if near:
				_arrived()
			else:
				_goal_pose = Pose.NONE
				_closing = null
				_wait = randf_range(0.5, 1.5)
			return
		_state = 1
		ped_chase_toward(_goal, delta, walk_speed)
		return
	_state = 0
	ped_stand(delta)
	_wait -= delta
	if _wait <= 0.0:
		_next_activity()


func ped_resume_walk() -> void:
	ped_clear_chase()
	_ask = null
	_goal = Vector3.INF
	_state = 0
	_wait = randf_range(1.5, 4.0)


func _reset_hunt() -> void:
	super._reset_hunt()
	_ask = null
	_goal = Vector3.INF
	_wait = randf_range(2.0, 4.0)


func _exit_tree() -> void:
	# Taken away by the spawner mid-walk: leave the flat as it was.
	if _aggro:
		nav.door_behind = null
		return
	nav.close_door_behind_now()


# --- routine ------------------------------------------------------------------


func _next_activity() -> void:
	var skip_lock := _skip_lock
	_skip_lock = false
	if not skip_lock and _go_lock_up():
		return
	var beds := home.apartment_beds(apartment)
	var seats := home.apartment_seats(apartment)
	var roll := randf()
	if is_night():
		if not beds.is_empty() and roll < 0.85:
			_go_pose(Pose.SLEEP, beds)
			return
	elif not seats.is_empty() and roll < 0.4:
		_go_pose(Pose.SIT, seats)
		return
	elif not beds.is_empty() and roll < 0.45:
		_go_pose(Pose.SLEEP, beds)
		return
	if roll < 0.9:
		_go_wander(false)
	else:
		_wait = randf_range(5.0, 12.0)


func _go_pose(kind: int, spots: Array) -> void:
	if not NpcMover.take_budget(1):
		_wait = randf_range(0.1, 0.3)
		return
	var i := randi() % spots.size()
	var exit := _floor_point(spots[i]["sides"])
	if exit != Vector3.INF and _async_plans():
		_ask_walk(NpcNav.request_path(global_position, exit, _nav_layers()), kind, i, null)
		return
	if exit == Vector3.INF or not _plan_to(exit, kind, i):
		_go_wander(false)


## A spot somewhere in the flat. [param far] prefers one away from here (just
## got home: walk in properly instead of stopping in the hall).
func _go_wander(far: bool) -> void:
	var points := home.apartment_points(apartment)
	if points.is_empty():
		_wait = 5.0
		return
	if _async_plans():
		if not NpcMover.take_budget(1):
			_wait = randf_range(0.1, 0.3)
			return
		var tries := PackedVector3Array()
		for _try in 4:
			tries.append(points[randi() % points.size()] \
				+ Vector3(randf_range(-1.2, 1.2), 0.0, randf_range(-1.2, 1.2)))
		_ask_walk(NpcNav.request_flat_walk(global_position, tries, 0.0 if far else 1.2,
			_nav_layers()), Pose.NONE, -1, null)
		return
	for _try in 4:
		var p := points[randi() % points.size()]
		p += Vector3(randf_range(-1.2, 1.2), 0.0, randf_range(-1.2, 1.2))
		var at := NpcNav.closest_point(p + Vector3.UP * 0.3)
		# The mesh also has scraps on top of beds and wardrobes.
		if absf(at.y - p.y) > 0.5 or home.apartment_at(at + Vector3.UP * 0.2) != apartment:
			continue
		if not far and at.distance_to(global_position) < 1.2:
			continue
		if not NpcMover.take_budget(1):
			break
		if _plan_to(at, Pose.NONE, -1):
			return
	_wait = randf_range(1.0, 3.0)


## Walks are planned on a worker thread ([NpcNav.PathJob]) when the mesh is up.
func _async_plans() -> bool:
	return NpcNav.async_queries and NpcNav.is_ready()


## Wait for [param job] (null: too many queries running, ask again soon).
func _ask_walk(job: NpcNav.PathJob, pose: int, spot: int, door: Node) -> void:
	_ask = job
	_ask_pose = pose
	_ask_spot = spot
	_ask_door = door
	if job == null:
		_wait = randf_range(0.1, 0.3)


## The planned walk landed: take it, or do what the old synchronous plan did
## when there was no way (wander instead of a seat, skip the lock-up).
func _take_asked_walk(job: NpcNav.PathJob) -> void:
	if job.from.distance_to(global_position) > 1.0:
		_wait = randf_range(0.3, 1.0)
		return
	if not job.raw.is_empty():
		for i in job.found_at.size():
			var at := job.found_at[i]
			if home.apartment_at(at + Vector3.UP * 0.2) == apartment:
				_set_goal(at, Pose.NONE, -1)
				nav.adopt(job.found_paths[i], at)
				return
		_wait = randf_range(1.0, 3.0)
		return
	if NpcNav.reaches(job.path, job.to):
		_set_goal(job.to, _ask_pose, _ask_spot)
		nav.adopt(job.path, job.to)
		_closing = _ask_door if is_instance_valid(_ask_door) else null
		return
	if _ask_door != null:
		_skip_lock = true
		_next_activity()
	elif _ask_pose != Pose.NONE:
		_go_wander(false)
	else:
		_wait = randf_range(1.0, 3.0)


## Walk plan to [param at] when the mesh really gets there.
func _plan_to(at: Vector3, pose: int, spot: int) -> bool:
	var path := NpcNav.path_toward(global_position, at, _nav_layers())
	if not NpcNav.reaches(path, at):
		return false
	_set_goal(at, pose, spot)
	nav.adopt(path, at)
	return true


func _set_goal(at: Vector3, pose: int, spot: int) -> void:
	ped_clear_chase()
	_closing = null
	_goal = at
	_goal_pose = pose
	_goal_spot = spot
	_goal_age = 0.0
	nav.reset_goal_progress()
	_state = 1
	if stand_pose >= 0:
		stand_pose = -1
		_drop_stand_fx()


## Home with the front door standing open (left that way after a scare, or
## by a burglar): walk over and lock up.
func _go_lock_up() -> bool:
	if home.apartment_at(global_position + Vector3.UP * 0.2) != apartment:
		return false
	for door: Node3D in home.apartment_doors(apartment):
		if not bool(door.get("is_open")):
			continue
		var stand := NpcNav.closest_point(door.call("approach_point", global_position))
		if not NpcMover.take_budget(1):
			return false
		if _async_plans():
			_ask_walk(NpcNav.request_path(global_position, stand, _nav_layers()),
				Pose.NONE, -1, door)
			return true
		if not _plan_to(stand, Pose.NONE, -1):
			return false
		_closing = door
		return true
	return false


func _arrived() -> void:
	if _closing != null and is_instance_valid(_closing) and bool(_closing.get("is_open")):
		var center: Vector3 = _closing.call("passage_center")
		if not _someone_near(center, 1.1):
			_closing.call("npc_close", true)
	_closing = null
	match _goal_pose:
		Pose.SIT, Pose.SLEEP:
			_take_pose(_goal_pose, _goal_spot)
		_:
			_wait = randf_range(4.0, 12.0)
	_goal_pose = Pose.NONE


func _floor_point(points: PackedVector3Array) -> Vector3:
	for p: Vector3 in points:
		var at := NpcNav.closest_point_cached(p + Vector3.UP * 0.3)
		if Vector2(at.x - p.x, at.z - p.z).length() < 1.2 and absf(at.y - p.y) < 0.5:
			return at
	return Vector3.INF


func _take_pose(kind: int, spot: int) -> void:
	var spots := home.apartment_beds(apartment) if kind == Pose.SLEEP \
		else home.apartment_seats(apartment)
	if spot < 0 or spot >= spots.size():
		_wait = randf_range(2.0, 4.0)
		return
	var pose: Transform3D = spots[spot]["pose"]
	_pose_exit = _floor_point(spots[spot]["sides"])
	if _pose_exit == Vector3.INF:
		_pose_exit = global_position
	ped_clear_chase()
	velocity = Vector3.ZERO
	if kind == Pose.SLEEP:
		_apply_sleep_xform(pose)
	else:
		global_position = pose.origin
		rotation = Vector3(0.0, local_yaw_for(pose.basis.get_euler().y), 0.0)
		net_position = global_position
		net_yaw = world_yaw()
	net_pose = kind
	net_spot = spot
	_state = 0
	_wait = randf_range(60.0, 150.0) if kind == Pose.SLEEP else randf_range(25.0, 70.0)


func _tick_pose(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	if net_pose == Pose.SLEEP and is_night():
		_wait = randf_range(30.0, 60.0)
		return
	_leave_pose()
	_wait = randf_range(1.0, 3.0)


func _leave_pose() -> void:
	if net_pose == Pose.NONE:
		return
	net_pose = Pose.NONE
	net_spot = -1
	if _pose_exit != Vector3.INF:
		global_position = _pose_exit
	rotation.x = 0.0
	rotation.z = 0.0
	velocity = Vector3.ZERO
	net_position = global_position
	net_yaw = world_yaw()
	_pose_exit = Vector3.INF


# --- awareness ----------------------------------------------------------------


## Replaces the street gun-spotting: the base loop calls it every frame the
## resident is not already fleeing, calling or talking.
func _tick_gun_spot(delta: float) -> void:
	_tick_awareness(delta)


func _tick_awareness(delta: float) -> void:
	if is_dead() or _ragdolling or _aggro or home == null:
		if _suspicion > 0.0:
			_clear_suspicion()
		return
	_aware_wait -= delta
	if _aware_wait <= 0.0:
		_aware_wait = AWARE_TICK + randf() * 0.05
		_scan_intruders()
	var intruder := NetUtil.player_for_peer(_suspect_peer) if _suspect_peer != 0 else null
	if intruder != null and _aware_rate > 0.0 and not intruder.is_dead():
		_set_suspicion(_suspicion + delta * _aware_rate)
		if net_pose == Pose.SLEEP and _suspicion >= WAKE_AT:
			_leave_pose()
		elif net_pose == Pose.SIT and _suspicion >= WAKE_AT:
			_leave_pose()
		if _suspicion >= 1.0:
			_react(intruder)
		return
	_suspect_seen = false
	if _suspicion > 0.0:
		_set_suspicion(_suspicion - delta * DECAY)
	if _suspicion <= 0.0:
		_suspect_peer = 0


## Picks the player this resident is most aware of right now, and how fast.
func _scan_intruders() -> void:
	_aware_rate = 0.0
	_suspect_seen = false
	var asleep := net_pose == Pose.SLEEP
	var eye := global_position + Vector3.UP * (0.4 if asleep else 1.55)
	var forward := -global_basis.z
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead() or player.is_in_vehicle():
			continue
		# Only someone inside the flat: a player picking the lock out on the
		# landing is not noticed until they step in.
		if not home.apartment_contains(apartment, player.global_position):
			continue
		var to := player.los_position()
		var dist := _flat_distance(eye, to)
		var loud := not player.is_crouched() and PLAYER_LOUD.has(player.net_state)
		var rate := 0.0
		var seen := false
		if asleep:
			if loud and dist <= SLEEP_HEAR_RANGE:
				rate = SLEEP_FILL
		else:
			var limit := notice_range_for(SIGHT_RANGE, player)
			if notice_reaches(eye, to, forward, limit) \
					and _can_see_point(eye, to, player):
				seen = true
				rate = notice_fill_for(
					lerpf(SEEN_FILL.x, SEEN_FILL.y, clampf(dist / SIGHT_RANGE, 0.0, 1.0)),
					player)
			elif loud and dist <= STEP_HEAR_RANGE:
				rate = HEARD_FILL
		if rate > _aware_rate:
			_aware_rate = rate
			_suspect_peer = player.peer_id
			# Awake, they turn and stare at whatever they noticed.
			_suspect_seen = not asleep
			_suspect_dist = dist
			if seen:
				_suspect_seen = true


func _react(player: Player) -> void:
	_clear_suspicion()
	_leave_pose()
	_goal = Vector3.INF
	if temper == Temper.COWARD:
		_start_police_call(player, PANIC_LINES[randi() % PANIC_LINES.size()])
		return
	say_line(FIGHT_LINES[randi() % FIGHT_LINES.size()])
	_start_aggro(player)


## Cowards run for the lobby (out of the flat, out of reach) rather than
## along the nearest sidewalk.
func _retarget_flee() -> void:
	if home == null:
		super._retarget_flee()
		return
	var lobby := home.lobby_points()
	if lobby.is_empty() or (randf() < 0.3 and nav.flee_dest != Vector3.ZERO):
		super._retarget_flee()
		return
	var best := Vector3.ZERO
	var best_d := -1.0
	for p: Vector3 in lobby:
		var d := p.distance_to(_panic_from)
		if d > best_d:
			best_d = d
			best = p
	nav.flee_dest = NpcNav.closest_point(best + Vector3.UP * 0.3)


func _on_damaged(amount: float) -> void:
	if not NetUtil.is_server(self) or health <= 0.0:
		return
	_leave_pose()
	if temper != Temper.COWARD:
		super._on_damaged(amount)
		return
	var attacker := _player_near(_last_hit_from)
	if attacker == null:
		attacker = _closest_living_player()
	if attacker != null and _calling_peer == 0:
		_start_police_call(attacker, PANIC_LINES[randi() % PANIC_LINES.size()],
			_held_weapon_kind(attacker) == &"gun")
	else:
		_refresh_panic(_last_hit_from, &"melee")
		_state = STATE_PANIC


func apply_hit(amount: float, hit_from: Vector3, knockback: float,
		shot_dir: Vector3 = Vector3.ZERO, source: StringName = &"") -> void:
	if NetUtil.is_server(self) and health > 0.0:
		_leave_pose()
	super.apply_hit(amount, hit_from, knockback, shot_dir, source)


func apply_prop_knock(impulse: Vector3, from: Vector3, seconds: float = -1.0, vehicle: bool = false,
		limbs: int = 0) -> void:
	if NetUtil.is_server(self):
		_leave_pose()
	super.apply_prop_knock(impulse, from, seconds, vehicle, limbs)


# --- visuals ------------------------------------------------------------------


func _apply_cull() -> void:
	if visual == null:
		return
	var show := _home_awake() or home == null
	var dist := 0.0
	if show and _cull_range > 0.1:
		var local := _local_player()
		if local != null:
			dist = _viewer_position(local).distance_to(global_position)
			show = dist <= _cull_range * GameConfig.view_scale()
	_cull_visual(show, dist)


func _apply_sleep_xform(pose: Transform3D) -> void:
	global_transform = Transform3D(pose.basis.orthonormalized(), pose.origin)
	net_position = global_position
	net_yaw = world_yaw()


func _sleep_entry() -> Dictionary:
	if home == null or apartment < 0:
		return {}
	var beds := home.apartment_beds(apartment)
	if net_spot >= 0 and net_spot < beds.size():
		return beds[net_spot]
	var best: Dictionary = {}
	var best_d := 2.8
	for entry: Dictionary in beds:
		var pose: Transform3D = entry["pose"]
		var d := pose.origin.distance_to(global_position)
		if d < best_d:
			best_d = d
			best = entry
	return best


func _update_visual() -> void:
	_sync_pose()
	if _shown_pose == Pose.SLEEP:
		var entry := _sleep_entry()
		if not entry.is_empty():
			_apply_sleep_xform(entry["pose"])
	_tick_snore()
	if _shown_pose != Pose.NONE:
		_apply_cull()
		_sync_call_meter()
		return
	super._update_visual()
	_sync_call_meter()


const SNORE_LIFT := 0.75
const SNORE_CYCLE := 2.4
const SNORE_RANGE := 22.0


## "z" → "zZ" → "zZz", drifting up over the pillow while they sleep. Lives
## under Visual, so the NPC cull hides it with the body.
func _tick_snore() -> void:
	var asleep := _shown_pose == Pose.SLEEP and not is_dead() and not _ragdolling
	if not asleep:
		if _snore != null:
			_snore.visible = false
		return
	if _snore == null:
		var visual := get_node_or_null(^"Visual")
		if visual == null:
			return
		_snore = Label3D.new()
		_snore.name = "Snore"
		_snore.top_level = true
		_snore.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_snore.no_depth_test = false
		_snore.fixed_size = false
		_snore.pixel_size = 0.006
		_snore.font_size = 42
		_snore.outline_size = 10
		_snore.modulate = Color(0.92, 0.95, 1.0)
		_snore.outline_modulate = Color(0.05, 0.06, 0.1)
		_snore.visibility_range_end = SNORE_RANGE
		_snore.font = UITheme.font_title()
		visual.add_child(_snore)
	var phase := fmod(Time.get_ticks_msec() / 1000.0 + float(get_instance_id() % 97) * 0.31,
		SNORE_CYCLE) / SNORE_CYCLE
	var text: String = ["z", "zZ", "zZz"][mini(int(phase * 3.0), 2)]
	if _snore.text != text:
		_snore.text = text
	_snore.visible = true
	_snore.global_position = global_position + Vector3(0.0, SNORE_LIFT + phase * 0.3, 0.0)
	_snore.modulate.a = clampf(1.2 - phase, 0.0, 1.0)


## Every peer, on the ragdoll start (shot down, knocked, killed) and the body
## fade. A ragdoll skips [method _update_visual], so [method _tick_snore] would
## never get to hide the "zZz" again.
func _hide_head_meters() -> void:
	super._hide_head_meters()
	if _snore != null:
		_snore.visible = false


## True while the "zZz" shows (smoke).
func is_snore_shown() -> bool:
	return _snore != null and _snore.is_visible_in_tree()


## Seat or bed pose from the replicated [member net_pose], on every peer.
func _sync_pose() -> void:
	var want := net_pose
	if is_dead() or _ragdolling:
		want = Pose.NONE
	if want == _shown_pose:
		return
	var was := _shown_pose
	_shown_pose = want
	if collider != null and not _ragdolling:
		if want == Pose.SLEEP:
			# Lying along the bed: hips at the origin, head toward -Z.
			collider.transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0.0, 0.3, -0.1))
		else:
			collider.transform = _collider_rest
	if character == null:
		return
	if want != Pose.SIT and character.is_seated():
		character.set_seated(false)
	if want == Pose.SIT:
		character.set_seated(true)
	elif want == Pose.SLEEP:
		character.play_body_loop(SLEEP_CLIP)
	elif was == Pose.SLEEP and not _ragdolling:
		character.set_locomotion(0.0)
		rotation.x = 0.0
		rotation.z = 0.0
	if interactable != null and not is_dead() and not _ragdolling:
		if want == Pose.SLEEP:
			interactable.enabled = false
		else:
			_refresh_living_interactable()
