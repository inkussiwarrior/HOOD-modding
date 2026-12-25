class_name DrillSocket
extends Area3D

## Snap volume for a held drill. Any locked prop can add one of these;
## the host only needs [method can_accept_drill] and [method on_drill_finished].
##
## The planted rig carries a "Pickup" [Interactable]: between jobs E pockets
## it with its jobs left ([method server_take]); while it drills the prompt
## only reads "Drill  ·  drilling…" with no key. The last job's rig stands
## spent for [constant BREAK_SECONDS], then puffs away on every peer. Clients
## ask the host for a rig planted before they loaded
## ([method _rpc_state_please]); saves keep rigs with jobs left
## ([method capture_saved] / [method restore_saved]).

const GROUP := &"drill_socket"
const RIG_SCENE := preload("res://scenes/props/drill.tscn")
## Seconds a burned-out drill stands spent before it puffs away.
const BREAK_SECONDS := 1.4
## Server: how far from the plate a player may stand to pocket the rig.
const TAKE_REACH := 6.5

## Seconds the planted drill must run before the host unlocks.
@export var job_seconds: float = 90.0
@export var attach_path: NodePath = ^"Attach"
## Item consumed when the drill is planted. Swap this to support other tools.
@export var item_id: StringName = &"drill"

var occupied := false

var _rig: Node3D
var _left := 0.0
var _total := 0.0
var _working := false
## Jobs remaining on the planted drill, including the one currently running.
var _jobs_left := 0
## Server: peer who planted the rig on the plate (0 = unknown, a saved rig).
var _planter := 0


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 8
	collision_mask = 0
	monitoring = false
	monitorable = true
	input_ray_pickable = false
	# Ticks only while a job runs ([method _begin] / [method _finish]).
	set_physics_process(false)
	# A late joiner asks for a rig planted before it loaded.
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		_rpc_state_please.rpc_id(1)


func host() -> Node:
	return get_parent()


func attach_node() -> Node3D:
	var node := get_node_or_null(attach_path) as Node3D
	return node if node != null else self


func attach_xform() -> Transform3D:
	return attach_node().global_transform


func can_accept(player: Node) -> bool:
	if occupied or _working:
		return false
	var owner := host()
	if owner != null and owner.has_method("can_accept_drill"):
		return bool(owner.call("can_accept_drill", player))
	return true


## Finished a job but still has uses: E on the rig pockets it.
func can_recover() -> bool:
	return occupied and not _working and _jobs_left > 0 \
			and _rig != null and is_instance_valid(_rig)


func jobs_left() -> int:
	return _jobs_left


## True while a job runs (the rig spins and cannot be taken).
func is_drilling() -> bool:
	return _working


## The planted rig's E volume, or null with nothing planted.
func pickup() -> Interactable:
	if _rig == null or not is_instance_valid(_rig):
		return null
	return _rig.get_node_or_null(^"Pickup") as Interactable


func ray_hits(from: Vector3, dir: Vector3, reach: float) -> bool:
	if dir.length_squared() < 0.0001:
		return false
	var col := _collision()
	var box := col.shape as BoxShape3D if col != null else null
	if col == null or box == null:
		return from.distance_to(attach_xform().origin) <= reach
	var inv := col.global_transform.affine_inverse()
	var local_from := inv * from
	var local_to := inv * (from + dir.normalized() * reach)
	var aabb := AABB(-box.size * 0.5, box.size)
	# Godot 4 returns the hit point, or null if the segment misses.
	var hit: Variant = aabb.intersects_segment(local_from, local_to)
	return hit != null


func server_place(player: Node) -> bool:
	if not NetUtil.is_server(self) or not (player is Player):
		return false
	var who := player as Player
	if not can_accept(who):
		return false
	if who.global_position.distance_to(attach_xform().origin) > 6.5:
		return false
	if who.inventory == null:
		return false
	var row := who.inventory.take_one(item_id, who.inventory.selected_index)
	if row.is_empty():
		return false
	var data := ItemDB.get_item(item_id)
	var cap := data.drill_jobs if data != null else 2
	var jobs := int(row.get("uses", cap))
	if jobs <= 0:
		jobs = cap
	_planter = who.peer_id
	if multiplayer.multiplayer_peer == null:
		_begin(job_seconds, jobs)
	else:
		_begin.rpc(job_seconds, jobs)
	return true


func request_place(player: Node) -> void:
	if NetUtil.is_server(self):
		server_place(player)
	else:
		_rpc_place.rpc_id(1)


## Server: [param player] pockets the idle rig with its jobs left (first bag
## slot with room, like any pickup; whatever the quick slot holds). False
## while it drills, out of reach, or with a full bag ("Pockets full.").
func server_take(player: Node) -> bool:
	if not NetUtil.is_server(self) or not (player is Player):
		return false
	var who := player as Player
	if not can_recover() or who.inventory == null:
		return false
	if who.global_position.distance_to(attach_xform().origin) > TAKE_REACH:
		return false
	if who.inventory.add(item_id, 1, _uses_extra(), true) > 0:
		_tell_full(who)
		return false
	if multiplayer.multiplayer_peer == null:
		_taken(who.peer_id)
	else:
		_taken.rpc(who.peer_id)
	return true


## The bag row's per-unit fields for the rig's jobs ([code]uses[/code]);
## none for a drill that still has all of them (absent = fresh).
func _uses_extra() -> Dictionary:
	return uses_extra(item_id, _jobs_left)


static func uses_extra(id: StringName, jobs: int) -> Dictionary:
	var data := ItemDB.get_item(id)
	var cap := data.drill_jobs if data != null else 2
	return {} if jobs >= cap else {"uses": jobs}


## Server ([HeistSite.reset_area], any run end): the plate is cleared for the
## next run. A rig on it (idle with jobs left, or cut off mid-job: that job
## was never done, so it is not spent) goes back to whoever planted it, like
## the gear a crew carries home ([method hand_back]). Before, it stayed on the
## plate and the next run's drill could not go on (the plate was taken), and
## a rig still drilling at the end opened the safe after the run was over.
## Returns the jobs handed back (0 = the plate was free).
func server_return_rig() -> int:
	if not NetUtil.is_server(self) or not occupied:
		return 0
	var jobs := _jobs_left
	var planter := _planter
	_planter = 0
	if multiplayer.multiplayer_peer == null:
		_clear_rig(false)
	else:
		_clear_rig.rpc(false)
	if jobs > 0:
		hand_back(get_tree(), item_id, jobs, planter, attach_xform().origin)
	return jobs


## Server: a drill with [param jobs] left, taken off a heist plate, back to
## peer [param peer]'s bag; a full bag, a player no longer in the session or an
## unknown one (a rig from a save) puts it down at the Kastel drop-off, where
## the crew brings its bags home ([param fallback] only on a map without one).
## Returns the pickup left in the world, or null.
static func hand_back(tree: SceneTree, id: StringName, jobs: int, peer: int, fallback: Vector3) -> ItemPickup:
	if tree == null or jobs <= 0:
		return null
	var extra := uses_extra(id, jobs)
	var who := NetUtil.player_for_peer(peer)
	if who != null and who.inventory != null and who.inventory.add(id, 1, extra, true) == 0:
		_tell(who, "Your drill came back from the job.")
		return null
	var drop := QuestSocket.first_of(QuestSocket.KASTEL_DROPOFF, tree)
	var at := drop.global_position + Vector3.UP * 0.4 if drop != null else fallback + Vector3.UP * 0.3
	var pickup := WorldRuntime.spawn_pickup(id, 1, at) as ItemPickup
	if pickup != null and not extra.is_empty():
		pickup.instance_state = extra
	if who != null:
		_tell(who, "Your drill from the job is at the Kastel drop-off.")
	return pickup


static func _tell(who: Player, text: String) -> void:
	if who.is_local or who.peer_id == NetUtil.SERVER_ID or who.multiplayer.multiplayer_peer == null:
		UIManager.toast(text, UIManager.ToastKind.INFO, 2.4)
	elif who.has_method(&"_notify"):
		who._notify.rpc_id(who.peer_id, text, UIManager.ToastKind.INFO)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_place() -> void:
	if not multiplayer.is_server():
		return
	var who := NetUtil.sender_player(self)
	if who != null:
		server_place(who)


@rpc("authority", "call_local", "reliable")
func _begin(seconds: float, jobs: int) -> void:
	occupied = true
	_jobs_left = maxi(1, jobs)
	_total = maxf(0.05, seconds)
	_left = _total
	_working = true
	set_physics_process(true)
	_ensure_rig()
	if _rig != null and _rig.has_method("set_working"):
		_rig.call("set_working", true)
	_push_meter()
	_pop_rig()
	var owner := host()
	if owner != null and owner.has_method("on_drill_started"):
		owner.call("on_drill_started")


func _physics_process(delta: float) -> void:
	if not _working:
		set_physics_process(false)
		return
	_left = maxf(_left - delta, 0.0)
	_push_meter()
	if not NetUtil.is_server(self):
		return
	if _left > 0.0:
		return
	if multiplayer.multiplayer_peer == null:
		_finish()
	else:
		_finish.rpc()


@rpc("authority", "call_local", "reliable")
func _finish() -> void:
	_working = false
	set_physics_process(false)
	_left = 0.0
	_jobs_left = maxi(0, _jobs_left - 1)
	if _rig != null and _rig.has_method("set_working"):
		_rig.call("set_working", false)
	var owner := host()
	if owner != null and owner.has_method("on_drill_finished"):
		owner.call("on_drill_finished")
	if _jobs_left <= 0:
		_break()
		return
	_push_meter()
	_pop_rig()


## Every peer: the last job is done. The spent rig stands for
## [constant BREAK_SECONDS] (no pickup, no meter), then puffs away
## ([method _poof]). The plate is free at once, so a late joiner never gets it.
func _break() -> void:
	occupied = false
	_working = false
	_jobs_left = 0
	set_physics_process(false)
	var dying := _rig
	_rig = null
	if dying != null and is_instance_valid(dying):
		_retire(dying)
		var tree := get_tree()
		if tree != null:
			tree.create_timer(BREAK_SECONDS).timeout.connect(_poof.bind(dying), CONNECT_ONE_SHOT)
		else:
			dying.queue_free()
	UIManager.toast("The bit burned out.", UIManager.ToastKind.WARN, 1.6)


## Smoke ring and a clunk at the plate, then the spent rig shrinks away.
func _poof(node: Node3D) -> void:
	if not is_instance_valid(node):
		return
	if not node.is_inside_tree():
		node.queue_free()
		return
	PlacementFx.puff(node)
	Sfx.play_at(&"destroy", self, -6.0)
	var tween := node.create_tween()
	tween.tween_property(node, "scale", Vector3.ONE * 0.05, 0.22) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tween.tween_callback(node.queue_free)


## Every peer: [param peer_id]'s player pocketed the rig. The plate frees and
## the model flies into them (pickup juice), or just goes.
@rpc("authority", "call_local", "reliable")
func _taken(peer_id: int) -> void:
	occupied = false
	_working = false
	_jobs_left = 0
	set_physics_process(false)
	var rig := _rig
	_rig = null
	if rig == null or not is_instance_valid(rig):
		return
	_retire(rig)
	var who := NetUtil.player_for_peer(peer_id)
	if who == null or ItemFly.into_player(rig, who) == null:
		rig.queue_free()


## A rig leaving the plate: no E volume, no meter, and its name freed for the
## next drill (the pickup's path must match on every peer).
func _retire(rig: Node3D) -> void:
	rig.name = "SpentDrill"
	var area := rig.get_node_or_null(^"Pickup") as Interactable
	if area != null:
		area.enabled = false
		area.collision_layer = 0
		area.queue_free()
	if rig.has_method("set_working"):
		rig.call("set_working", false)


@rpc("authority", "call_local", "reliable")
func _clear_rig(broke: bool) -> void:
	occupied = false
	_working = false
	_jobs_left = 0
	set_physics_process(false)
	if broke:
		_pop_rig()
	if _rig != null and is_instance_valid(_rig):
		_rig.queue_free()
	_rig = null


func _ensure_rig() -> void:
	if _rig != null and is_instance_valid(_rig):
		return
	var anchor := attach_node()
	_rig = RIG_SCENE.instantiate() as Node3D
	_rig.name = "PlacedDrill"
	anchor.add_child(_rig)
	_rig.transform = Transform3D.IDENTITY
	_add_pickup(_rig)


## The rig's E volume, a box over its model. Same path on every peer
## (`.../PlacedDrill/Pickup`), so a client's E reaches the host's copy.
func _add_pickup(rig: Node3D) -> void:
	var area := Interactable.new()
	area.name = "Pickup"
	var data := ItemDB.get_item(item_id)
	area.display_name = data.display_name if data != null else "Drill"
	area.verb = "Pocket"
	area.sound_on_interact = &""
	area.punch_on_interact = false
	area.max_distance = 3.0
	area.prompt_provider = _pickup_prompt
	area.info_provider = func(_p: Node) -> bool: return _working
	area.usable_check = func(_p: Node) -> bool: return occupied and _rig == rig
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box := BoxShape3D.new()
	var bounds := _model_bounds(rig)
	box.size = Vector3(maxf(bounds.size.x, 0.3), maxf(bounds.size.y, 0.3), maxf(bounds.size.z, 0.3))
	shape.shape = box
	shape.position = bounds.get_center()
	area.add_child(shape)
	rig.add_child(area)
	# Next frame: the E report reaches clients before the rig leaves the plate.
	area.interacted.connect(func(player: Node) -> void: server_take.call_deferred(player))


func _pickup_prompt(_player: Node) -> String:
	var area := pickup()
	var label := area.display_name if area != null else "Drill"
	if _working:
		return "%s  ·  drilling…" % label
	return "Pocket %s" % label


## [param rig]'s model meshes in its own space (the meter and smoke left out).
static func _model_bounds(rig: Node3D) -> AABB:
	var root := rig.get_node_or_null(^"Model") as Node3D
	if root == null:
		root = rig
	var to_rig := rig.global_transform.affine_inverse()
	var out := AABB()
	var first := true
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null:
			continue
		var box := (to_rig * mesh.global_transform) * mesh.get_aabb()
		out = box if first else out.merge(box)
		first = false
	if first:
		return AABB(Vector3(-0.3, 0.0, -0.3), Vector3(0.6, 1.0, 0.6))
	return out


func _pop_rig() -> void:
	if _rig == null or not is_instance_valid(_rig):
		return
	_rig.scale = Vector3.ONE
	PlacementFx.play(_rig)


func _push_meter() -> void:
	if _rig == null:
		return
	if _working:
		if _rig.has_method("set_job"):
			_rig.call("set_job", _left, _total, true)
		return
	if _jobs_left > 0 and _rig.has_method("set_idle_jobs"):
		_rig.call("set_idle_jobs", _jobs_left)
	elif _rig.has_method("set_job"):
		_rig.call("set_job", 0.0, 1.0, false)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_state_please() -> void:
	if not multiplayer.is_server() or not occupied:
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer != 0:
		_sync_state.rpc_id(peer, _jobs_left, _working, _left, _total)


## A planted rig as the host has it: a late joiner's catch-up, and a saved
## rig coming back ([method server_restore]). The host's hooks don't run.
@rpc("authority", "call_local", "reliable")
func _sync_state(jobs: int, working: bool, left: float, total: float) -> void:
	if jobs <= 0:
		return
	occupied = true
	_jobs_left = jobs
	_working = working
	_total = maxf(0.05, total)
	_left = clampf(left, 0.0, _total)
	set_physics_process(working)
	_ensure_rig()
	if _rig != null and _rig.has_method("set_working"):
		_rig.call("set_working", working)
	_push_meter()


## Server: put an idle rig with [param jobs] left back on the plate (load).
func server_restore(jobs: int) -> void:
	if not NetUtil.is_server(self) or jobs <= 0 or _working:
		return
	if multiplayer.multiplayer_peer == null:
		_sync_state(jobs, false, 0.0, job_seconds)
	else:
		_sync_state.rpc(jobs, false, 0.0, job_seconds)


## Server: every planted rig under [param world] that still has jobs, as save
## rows [code][path from world, jobs][/code]. A rig saved mid-job keeps that
## job (the door is shut again after a load).
static func capture_saved(world: Node) -> Array:
	var out: Array = []
	if world == null or not world.is_inside_tree():
		return out
	for node: Node in world.get_tree().get_nodes_in_group(GROUP):
		var socket := node as DrillSocket
		if socket == null or not socket.occupied or socket._jobs_left <= 0 \
				or not world.is_ancestor_of(socket):
			continue
		out.append([String(world.get_path_to(socket)), socket._jobs_left])
	return out


## Server: the rows [method capture_saved] wrote, back on their plates.
static func restore_saved(world: Node, rows: Variant) -> void:
	if world == null or typeof(rows) != TYPE_ARRAY:
		return
	for row: Variant in rows:
		if typeof(row) != TYPE_ARRAY or (row as Array).size() < 2:
			continue
		var socket := world.get_node_or_null(NodePath(str(row[0]))) as DrillSocket
		if socket == null:
			continue
		# A heist plate: no run survives a load ([method Heists.settle_interrupted_run]),
		# so the rig comes home instead of keeping the next run's plate.
		if socket.on_heist_site():
			hand_back(world.get_tree(), socket.item_id, int(row[1]), 0, socket.attach_xform().origin)
			continue
		socket.server_restore(int(row[1]))


## This plate belongs to a heist site (a safe or a door in one): its rigs
## never outlive the run ([method server_return_rig]).
func on_heist_site() -> bool:
	return heist_site_id() != &""


## The [HeistSite] id this plate's lock belongs to (a door's own
## `heist_site()`, else the site box round the host), or &"".
func heist_site_id() -> StringName:
	var owner := host() as Node3D
	if owner == null:
		return &""
	if owner.has_method(&"heist_site"):
		return StringName(owner.call(&"heist_site"))
	return HeistSite.site_of(owner)


func _tell_full(who: Player) -> void:
	if multiplayer.multiplayer_peer == null or who.is_local or who.peer_id == NetUtil.SERVER_ID:
		_deny_full()
	else:
		_deny_full.rpc_id(who.peer_id)


@rpc("authority", "call_remote", "reliable")
func _deny_full() -> void:
	UIManager.toast("Pockets full.", UIManager.ToastKind.ERROR, 1.8)


func _collision() -> CollisionShape3D:
	for child: Node in get_children():
		if child is CollisionShape3D:
			return child as CollisionShape3D
	return get_node_or_null(^"Shape") as CollisionShape3D
