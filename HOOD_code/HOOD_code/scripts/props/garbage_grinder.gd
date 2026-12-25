class_name GarbageGrinder
extends StaticBody3D

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

## The Recycler (the yellow SCRAP machine; scene `garbage_grinder.tscn`).
## Paid loot thrown or set on top ([member input_zone_path]) is taken by the
## server; after a goofy shake it spatters its materials at
## [member output_spawn_path] ([RecyclerCatalog] is the table). Anything
## without a recipe, unpaid shop goods, money, money bags and quest goods are
## spat back out with a toast to whoever threw them. A loose money printer
## gives back half its build recipe ([method RecyclerCatalog.printer_outputs]);
## its cash was paid to whoever took it off the rack. E opens the `grinder`
## window (Inspect: item -> materials); holding a recyclable item while
## aiming at it shows what it gives ([method readout_text]). Move those nodes
## (and their Overlay meshes) in the scene to aim the hopper and the chute.
## Overlay boxes are editor-only. Output lands clear of the machine's
## keep-out box ([method is_clear]); a stack that still comes to rest inside
## it is nudged back out ([method _nudge_out]). A street [TrashBag] (a carried
## prop) thrown or let go on top is taken too: it goes the way of one down
## the dump's chute ([method TrashBag.server_dump], back next morning, no
## job count) and gives a few random materials
## ([method RecyclerCatalog.trash_bag_outputs]).

@export var grind_seconds: float = 1.8
@export var input_zone_path: NodePath = ^"InputZone"
@export var output_spawn_path: NodePath = ^"OutputSpawn"
## Output speed (m/s, world, not scaled with the machine): x out along the
## chute marker's +X (flattened), y up. Gentle: a stack lands about a metre
## out and rolls a little.
@export var drop_impulse := Vector3(1.5, 1.3, 0.0)
## Each output stack leaves up to this many degrees either side of the
## chute's aim (and +/-20 % speed).
@export var drop_spread_degrees: float = 25.0

## One refusal toast per pickup per this long (it may bounce back in).
const REFUSE_TOAST_MS := 3000
## Players this close hear a refusal when nobody is known to have thrown it.
const REFUSE_RADIUS := 8.0
## Output spawns and settles at least this far (m) outside the keep-out box.
const CLEAR_MARGIN := 0.12
## Server: an output stack is watched this long (ms) after it leaves the
## chute (and again after each nudge), or until it sleeps.
const SETTLE_MS := 4000
## Nudges per stack before the watch gives up.
const NUDGES_MAX := 3
## Walls, furniture and cars: the chute aims round them, nudges never cross them.
const SOLID_MASK := 1 | 16 | 128

var _grinding := false
## Server: jobs, each { material id: count } ([method RecyclerCatalog.outputs_for]).
var _queue: Array[Dictionary] = []
## Server: pickups and trash bags over the top still in someone's hands.
## Checked each physics tick only while any is listed: let go there, they are
## taken.
var _held_over: Array[RigidBody3D] = []
## Server: output stacks (and refused bodies) still landing, { "pickup"
## (ItemPickup or TrashBag), "until" (msec), "nudges" }.
## Checked each physics tick only while any is listed.
var _settling: Array[Dictionary] = []
## Local space: the solid body and the mesh (chute included).
var _body_box := AABB()
## Local space: [member _body_box] plus the Inspect volume. A pickup resting
## in here is under the chute or loses the crosshair to "Inspect Recycler".
var _keep_out := AABB()
var _interact: Interactable
var _grind_timer: Timer
var _chatter_timer: Timer
var _model: Node3D
var _model_rest: Transform3D
var _shake_time: float = 0.0


func _ready() -> void:
	add_to_group(&"placed_prop")
	collision_layer = 16
	collision_mask = 0
	_hide_overlays()
	_wire_input_zone()
	_wire_interactable()
	_grind_timer = Timer.new()
	_grind_timer.name = "GrindTimer"
	_grind_timer.one_shot = true
	_grind_timer.timeout.connect(_finish_job)
	add_child(_grind_timer)
	_chatter_timer = Timer.new()
	_chatter_timer.name = "ChatterTimer"
	_chatter_timer.wait_time = 0.55
	_chatter_timer.timeout.connect(_play_grind_loop)
	add_child(_chatter_timer)
	_cache_model()
	_cache_boxes()
	set_process(false)
	set_physics_process(false)
	call_deferred("_swallow_overlapping")


func _hide_overlays() -> void:
	for path: String in ["InputZone/Overlay", "OutputSpawn/Overlay"]:
		var overlay := get_node_or_null(NodePath(path)) as Node3D
		if overlay != null:
			overlay.visible = false


func _wire_input_zone() -> void:
	var zone := get_node_or_null(input_zone_path) as Area3D
	if zone == null:
		return
	zone.monitoring = true
	zone.monitorable = false
	zone.collision_layer = 0
	# Loot stacks, and trash bags (scene clutter's layer).
	zone.collision_mask = ItemPickup.BODY_LAYER | WorldProp.BODY_LAYER
	if not zone.body_entered.is_connected(_on_body_entered):
		zone.body_entered.connect(_on_body_entered)


func _wire_interactable() -> void:
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact == null:
		return
	_interact.display_name = "Recycler"
	_interact.verb = "Inspect"
	_interact.opens_window = &"grinder"
	_interact.max_distance = 3.4
	_interact.visual_root_path = ^".."
	_interact.prompt_provider = _prompt
	_interact.window_gate = func(player: Node) -> bool: return carried_bag(player) == null
	if not _interact.interacted.is_connected(_on_interacted):
		_interact.interacted.connect(_on_interacted)
	_interact.refresh_visuals()


func _cache_model() -> void:
	_model = get_node_or_null(^"Mesh") as Node3D
	if _model != null:
		_model_rest = _model.transform


## The keep-out boxes in machine space, from the scene's own nodes (rest pose).
func _cache_boxes() -> void:
	var boxes: Array[AABB] = []
	var body := get_node_or_null(^"Shape") as CollisionShape3D
	if body != null and body.shape is BoxShape3D:
		boxes.append(body.transform * _box_of(body.shape as BoxShape3D))
	var mesh := _model as MeshInstance3D
	if mesh != null and mesh.mesh != null:
		boxes.append(_model_rest * mesh.get_aabb())
	if boxes.is_empty():
		boxes.append(AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE))
	_body_box = boxes[0]
	for box: AABB in boxes:
		_body_box = _body_box.merge(box)
	_keep_out = _body_box
	var use := get_node_or_null(^"Interactable/Shape") as CollisionShape3D
	if use != null and use.shape is BoxShape3D:
		var use_xform := (use.get_parent() as Node3D).transform * use.transform
		_keep_out = _keep_out.merge(use_xform * _box_of(use.shape as BoxShape3D))


static func _box_of(shape: BoxShape3D) -> AABB:
	return AABB(-shape.size * 0.5, shape.size)


## [param box] (machine space) grown by [param margin] metres of world space.
func _grown(box: AABB, margin: float) -> AABB:
	var machine_scale := global_basis.get_scale()
	var grow := Vector3(margin / maxf(machine_scale.x, 0.01), margin / maxf(machine_scale.y, 0.01),
		margin / maxf(machine_scale.z, 0.01))
	return AABB(box.position - grow, box.size + grow * 2.0)


## True when [param point] (world) lies outside the machine's keep-out box
## (solid body, mesh with its chute, and the Inspect volume, which would take
## the crosshair off a pickup) by at least [param margin] metres across the
## floor. Height does not count: under the chute is inside.
func is_clear(point: Vector3, margin: float = 0.0) -> bool:
	return _outside(_grown(_keep_out, margin), point)


## True when [param point] (world) is off [param box] (machine space) across
## the floor.
func _outside(box: AABB, point: Vector3) -> bool:
	var at := to_local(point)
	return at.x < box.position.x or at.x > box.end.x or at.z < box.position.z or at.z > box.end.z


## Walks [param from] (world) along the chute's aim until it is off [param box].
func _walk_out(box: AABB, from: Vector3) -> Vector3:
	var out := _out_dir()
	var at := from
	for _i in 80:
		if _outside(box, at):
			break
		at += out * 0.05
	return at


## Floor distance (m) from [param point] (world) to the machine's body (solid
## and mesh); 0 under or inside it.
func clearance(point: Vector3) -> float:
	var at := to_local(point)
	var machine_scale := global_basis.get_scale()
	var dx := maxf(maxf(_body_box.position.x - at.x, at.x - _body_box.end.x), 0.0) * machine_scale.x
	var dz := maxf(maxf(_body_box.position.z - at.z, at.z - _body_box.end.z), 0.0) * machine_scale.z
	return Vector2(dx, dz).length()


func _on_body_entered(body: Node) -> void:
	_try_swallow(body)


func _swallow_overlapping() -> void:
	if not NetUtil.is_server(self):
		return
	var zone := get_node_or_null(input_zone_path) as Area3D
	if zone == null:
		return
	for body: Node3D in zone.get_overlapping_bodies():
		_try_swallow(body)


func _try_swallow(body: Node) -> void:
	if not NetUtil.is_server(self) or body == null or not is_instance_valid(body):
		return
	if body is TrashBag:
		_try_swallow_bag(body as TrashBag)
		return
	var pickup := body as ItemPickup
	if pickup == null or pickup.item_id == &"":
		return
	if pickup.net_carried_by != 0:
		if not _held_over.has(pickup):
			_held_over.append(pickup)
			set_physics_process(true)
		return
	if pickup.has_meta(&"grinder_spit") or pickup.is_hand_proxy() or pickup.is_queued_for_deletion():
		return
	var why := RecyclerCatalog.refusal(pickup)
	if why != "":
		_spit_back(pickup, why)
		return
	var outputs := RecyclerCatalog.outputs_for(pickup.item_id, pickup.count)
	pickup.collision_layer = 0
	pickup.collision_mask = 0
	pickup.queue_free()
	_queue.append(outputs)
	_kick_grind()


## Server: a street trash bag on top. Still in someone's hands: watched until
## let go. Taken: it goes like one down the dump's chute (hidden under its
## spot until the next morning, saved as `dumped`) but reports nothing, so
## the Trash Collector job never counts it; a few random materials come out.
## A bag from the dump's own pile (`pays` off) is spat back.
func _try_swallow_bag(bag: TrashBag) -> void:
	if bag.net_carried_by != 0:
		if not _held_over.has(bag):
			_held_over.append(bag)
			set_physics_process(true)
		return
	if bag.dumped or bag.is_queued_for_deletion():
		return
	var why := RecyclerCatalog.trash_refusal(bag)
	if why != "":
		_spit_back(bag, why)
		return
	if not bag.server_dump():
		return
	_queue.append(RecyclerCatalog.trash_bag_outputs())
	_kick_grind()


func _physics_process(_delta: float) -> void:
	var zone := get_node_or_null(input_zone_path) as Area3D
	for i in range(_held_over.size() - 1, -1, -1):
		var body := _held_over[i]
		if not is_instance_valid(body) or body.is_queued_for_deletion() \
				or zone == null or not zone.overlaps_body(body):
			_held_over.remove_at(i)
		elif _carrier_of(body) == 0:
			_held_over.remove_at(i)
			_try_swallow(body)
	_tick_settling()
	if _held_over.is_empty() and _settling.is_empty():
		set_physics_process(false)


## Server: a refused pickup comes back out of the chute like output: moved
## to [method _spawn_position], the same gentle launch ([method
## _output_velocity]) and landing watch ([method _watch_landing]), so it
## never sits on the hopper or under the chute. (A hard toss off the top
## landed at 5-7 m/s and could drop a small can through the road's trimesh.)
## Whoever threw it (else everyone near) gets [param why]. [param pickup] is
## an [ItemPickup] or a [TrashBag].
func _spit_back(pickup: RigidBody3D, why: String) -> void:
	var at := _spawn_position()
	pickup.global_position = at
	pickup.reset_physics_interpolation()
	pickup.sleeping = false
	pickup.linear_velocity = _output_velocity(at)
	PhysicsUtil.flush_pose(pickup, true, true)
	_watch_landing(pickup)
	var now := Time.get_ticks_msec()
	if now - int(pickup.get_meta(&"recycler_refused", -REFUSE_TOAST_MS)) < REFUSE_TOAST_MS:
		return
	pickup.set_meta(&"recycler_refused", now)
	_spit_fx()
	_rpc_spit.rpc()
	var thrower := NetUtil.player_for_peer(int(pickup.get_meta(&"last_carrier", 0)))
	if thrower != null:
		thrower._toast_owner(why, UIManager.ToastKind.WARN)
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and player.global_position.distance_to(global_position) <= REFUSE_RADIUS:
			player._toast_owner(why, UIManager.ToastKind.WARN)


func _prompt(player: Node) -> String:
	if _grinding:
		return "Recycling..."
	if carried_bag(player) != null:
		return Loc.verb_object("Recycle", "Trash Bag")
	return Loc.verb_object("Inspect", "Recycler")


## The trash bag in [param player]'s hands (local copy on a client, the real
## body on the server), or null. With one, E at the machine recycles it
## instead of opening Inspect.
func carried_bag(player: Node) -> TrashBag:
	var p := player as Player
	if p == null or p.carry == null or not p.carry.is_carrying():
		return null
	var bag := p.carry.holding as TrashBag
	return bag if bag != null and not bag.dumped else null


## Server: E with a trash bag in the hands. A tall machine, so a held bag
## rarely reaches over the hopper: E lets go of it and puts it in the hopper,
## taken or spat back by the same rule as one thrown on top.
func _on_interacted(player: Node) -> void:
	if not NetUtil.is_server(self):
		return
	var bag := carried_bag(player)
	if bag == null:
		return
	(player as Player).carry._server_drop(false, true)
	var zone := get_node_or_null(input_zone_path) as Node3D
	bag.global_position = zone.global_position if zone != null else global_position + Vector3.UP
	bag.linear_velocity = Vector3.ZERO
	bag.angular_velocity = Vector3.ZERO
	bag.reset_physics_interpolation()
	_try_swallow_bag(bag)


## HUD (local): the prompt line while [method readout_text] has something.
func prompt_text(player: Node) -> String:
	return _prompt(player)


## HUD (local): what the item in the local player's hands (or quick slot)
## would give, "-> 2 Sheet Metal + Glass Pane"; "" with nothing in hand.
func readout_text() -> String:
	var player := UIManager.local_player as Player
	if player == null:
		return ""
	var item: ItemData = null
	if player.carry != null and player.carry.is_carrying():
		var bag := player.carry.holding as TrashBag
		if bag != null:
			return Loc.text(RecyclerCatalog.TRASH_HINT if RecyclerCatalog.trash_refusal(bag) == ""
				else RecyclerCatalog.NO_RECIPE)
		item = player.carry.holding_item()
	elif player.inventory != null and not player.is_weapon_holstered():
		item = player.inventory.selected_item()
	if item == null:
		return ""
	var outputs := RecyclerCatalog.outputs_for(item.id)
	if outputs.is_empty():
		return Loc.text(RecyclerCatalog.NO_RECIPE)
	return "-> %s" % RecyclerCatalog.outputs_text(outputs)


## The recycler behind an aimed-at [Interactable] (HUD readout), or null.
static func from_collider(target: Node) -> GarbageGrinder:
	return target.get_parent() as GarbageGrinder if target != null else null


func _kick_grind() -> void:
	if _grinding:
		return
	if _queue.is_empty():
		return
	_grinding = true
	_start_grind_fx()
	_rpc_set_grinding.rpc(true)
	_grind_timer.start(maxf(grind_seconds, 0.35))


func _finish_job() -> void:
	if not _queue.is_empty():
		var job: Dictionary = _queue.pop_front()
		if NetUtil.is_server(self):
			for mat: Variant in job:
				_spit_material(StringName(mat), int(job[mat]))
			Sfx.play_at(&"grind_done", self, -8.0)
			_rpc_grind_done.rpc()
	if _queue.is_empty():
		_grinding = false
		_stop_shake()
		if _chatter_timer != null:
			_chatter_timer.stop()
		_rpc_set_grinding.rpc(false)
		return
	_grind_timer.start(maxf(grind_seconds, 0.35))


## Server: [param count] of [param id] out of the chute, in full stacks.
## Each stack spawns clear of the body and leaves with a gentle push out of
## the chute ([method _output_velocity]); clients follow the server body's
## streamed pose like any thrown pickup.
func _spit_material(id: StringName, count: int) -> void:
	var stack := maxi(ItemDB.max_stack(id), 1)
	var left := count
	var at := _spawn_position()
	while left > 0:
		var n := mini(left, stack)
		left -= n
		var spawned := WorldRuntime.spawn_pickup(id, n, at, _output_velocity(at), -1, false)
		if spawned != null:
			spawned.set_meta(&"grinder_spit", true)
			_watch_landing(spawned as ItemPickup)


## Flat world direction out of the chute: the marker's +X.
func _out_dir() -> Vector3:
	var marker := get_node_or_null(output_spawn_path) as Node3D
	var aim := marker.global_basis.x if marker != null else global_basis.z
	aim.y = 0.0
	if aim.length_squared() < 0.0001:
		aim = global_basis.z
		aim.y = 0.0
	return aim.normalized()


## The chute marker, pushed out along the aim until it is [constant
## CLEAR_MARGIN] clear of the body (solid + mesh), so nothing starts inside
## or under the machine.
func _spawn_position() -> Vector3:
	var marker := get_node_or_null(output_spawn_path) as Node3D
	var at := marker.global_position if marker != null \
		else to_global(_body_box.get_center()) + Vector3.UP * 0.4
	return _walk_out(_grown(_body_box, CLEAR_MARGIN), at)


## A gentle launch out of the chute from [param at]: [member drop_impulse]
## with a small random spread, turned away from walls and furniture in the
## way (the scrap yard Recycler stands by the garage wall).
func _output_velocity(at: Vector3) -> Vector3:
	var push := drop_impulse
	var out := _out_dir()
	var space := get_world_3d().direct_space_state
	for i in 5:
		var dir := out
		if i < 4:
			dir = out.rotated(Vector3.UP, deg_to_rad(randf_range(-drop_spread_degrees, drop_spread_degrees)))
		var speed := push.x * randf_range(0.8, 1.2) if i < 4 else push.x * 0.6
		# About how far it flies and rolls, plus room for the stack itself.
		var reach := speed * 0.6 + 0.5
		if i == 4 or _path_clear(space, at, at + dir * reach):
			return dir * speed + Vector3.UP * push.y * randf_range(0.9, 1.1)
	return out * push.x * 0.6 + Vector3.UP * push.y


func _path_clear(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> bool:
	if space == null:
		return true
	var ray := PhysicsRayQueryParameters3D.create(from, to, SOLID_MASK)
	ray.exclude = [get_rid()]
	return space.intersect_ray(ray).is_empty()


## Server: who holds [param body] (an [ItemPickup] or a [WorldProp]), 0 for
## nobody.
static func _carrier_of(body: RigidBody3D) -> int:
	if body is ItemPickup:
		return (body as ItemPickup).net_carried_by
	if body is WorldProp:
		return (body as WorldProp).net_carried_by
	return 0


## Server: watch [param pickup] until it rests ([method _tick_settling]).
## Watched again (a refused one bouncing back in), its clock restarts.
func _watch_landing(pickup: RigidBody3D) -> void:
	if pickup == null:
		return
	for row: Dictionary in _settling:
		if row["pickup"] == pickup:
			row["until"] = Time.get_ticks_msec() + SETTLE_MS
			return
	_settling.append({"pickup": pickup, "until": Time.get_ticks_msec() + SETTLE_MS, "nudges": 0})
	set_physics_process(true)


## Server: output stacks that came to rest (or ran out of time) in the
## keep-out box are nudged out; ones resting clear, picked up or gone drop
## off the list.
func _tick_settling() -> void:
	if _settling.is_empty():
		return
	var now := Time.get_ticks_msec()
	for i in range(_settling.size() - 1, -1, -1):
		var row := _settling[i]
		# Freed (picked up, cleared): never cast it first.
		if not is_instance_valid(row["pickup"]):
			_settling.remove_at(i)
			continue
		var pickup := row["pickup"] as RigidBody3D
		if pickup.is_queued_for_deletion() or _carrier_of(pickup) != 0 or pickup.freeze:
			_settling.remove_at(i)
			continue
		if not pickup.sleeping and now < int(row["until"]):
			continue
		if is_clear(pickup.global_position, CLEAR_MARGIN) or int(row["nudges"]) >= NUDGES_MAX:
			_settling.remove_at(i)
			continue
		_nudge_out(pickup, int(row["nudges"]) == NUDGES_MAX - 1)
		row["nudges"] = int(row["nudges"]) + 1
		row["until"] = now + SETTLE_MS


## Server: [param pickup] came to rest under the chute or against the body.
## It hops back out in front of the chute, beside where it lay (never past a
## wall: then, or on the [param last] try, straight out of the chute).
func _nudge_out(pickup: RigidBody3D, last: bool) -> void:
	var out := _out_dir()
	var start := _spawn_position()
	var box := _grown(_keep_out, CLEAR_MARGIN * 2.0)
	# The chute's side of the box, in machine space: push across that face.
	var out_local := global_basis.inverse() * out
	var at := to_local(pickup.global_position)
	if absf(out_local.x) > absf(out_local.z):
		at.x = box.end.x if out_local.x > 0.0 else box.position.x
		at.z = clampf(at.z, box.position.z, box.end.z)
	else:
		at.z = box.end.z if out_local.z > 0.0 else box.position.z
		at.x = clampf(at.x, box.position.x, box.end.x)
	var target := to_global(at)
	target.y = start.y
	var space := get_world_3d().direct_space_state
	if last or not _path_clear(space, start, target):
		target = _walk_out(box, start)
	pickup.global_position = target
	pickup.reset_physics_interpolation()
	pickup.sleeping = false
	pickup.linear_velocity = out * 0.6 + Vector3.UP * 0.6
	PhysicsUtil.flush_pose(pickup, true, true)


func _play_grind_loop() -> void:
	Sfx.play_at(&"grind_loop", self, -11.0, randf_range(0.86, 1.12))


func _start_grind_fx() -> void:
	_play_grind_loop()
	if _chatter_timer != null:
		_chatter_timer.start()
	_start_shake()


func _start_shake() -> void:
	_cache_model()
	_shake_time = 0.0
	set_process(true)


func _stop_shake() -> void:
	set_process(false)
	if _model != null:
		_model.transform = _model_rest


func _process(delta: float) -> void:
	if not _grinding or _model == null:
		_stop_shake()
		return
	_shake_time += delta
	var t := _shake_time
	var squash := 1.0 + sin(t * 28.0) * 0.04
	var stretch := 1.0 + cos(t * 33.0) * 0.032
	var wobble := Transform3D(
		Basis.from_euler(Vector3(
			sin(t * 31.0) * 0.055,
			cos(t * 19.0) * 0.025,
			cos(t * 36.0) * 0.07))
			.scaled(Vector3(squash, stretch, squash)),
		Vector3(sin(t * 38.0) * 0.006, absf(sin(t * 44.0)) * 0.01, cos(t * 30.0) * 0.004))
	_model.transform = _model_rest * wobble


@rpc("authority", "call_remote", "reliable")
func _rpc_set_grinding(on: bool) -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	_grinding = on
	if on:
		_start_grind_fx()
	else:
		if _chatter_timer != null:
			_chatter_timer.stop()
		_stop_shake()


@rpc("authority", "call_remote", "reliable")
func _rpc_grind_done() -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	Sfx.play_at(&"grind_done", self, -8.0)


func _spit_fx() -> void:
	Sfx.play_at(&"door_hit", self, -6.0, randf_range(1.1, 1.3))


@rpc("authority", "call_remote", "reliable")
func _rpc_spit() -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	_spit_fx()
