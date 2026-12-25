class_name Microwave
extends StaticBody3D

## Countertop microwave (`microwave.glb`). E on the door mesh opens / shuts
## it (the model's `open` clip, backwards to shut). Held food snaps onto the plate
## the way a printer snaps onto a rack (aim + RMB). Shutting the door on
## something starts a run: the plate turns, it hums for [member run_seconds],
## then dings and food turns into its [member ItemData.microwave_into].
##
## Raw food (`makes_sick` with a `cook_into`: steaks, patties) cooks one stage
## on the stove's own chain ([method ItemPickup.add_cook_time]) at
## [constant COOK_RATE] of a pan's heat, so the run stretches until it is done
## (a raw steak: 16 s / 0.8 = 20 s). Cooked food only heats: a microwave never
## burns a steak.
##
## Anything that is not food (scrap, components, a can of beans is fine)
## sparks for a moment and then the microwave blows: boom, a small blast,
## the case punches out and the door bursts open. The offending items are
## destroyed and the food inside is thrown out.

const REACH := 3.0
const SPARK_AT := 0.8
const BOOM_AT := 2.6
const BLAST_DAMAGE := 12.0
const BLAST_RADIUS := 1.6
## Heat against a hot pan: raw food takes cook_seconds / COOK_RATE in here.
const COOK_RATE := 0.8
## Server cook tick, the stove's step.
const COOK_STEP := 0.25

@export var model_scene: PackedScene
@export var item_id: StringName = &"microwave"
@export var run_seconds: float = 10.0
@export var door_clip: StringName = &"open"
@export var run_clip: StringName = &"run"

var door_open := false
var running := false
## This run is cooking raw food (prompt reads Cooking instead of Heating).
var cooking := false

var _run_left := 0.0
var _run_time := 0.0
var _bad_load := false
var _sparking := false
var _cook_clock := 0.0
## Server: process frame the plate last gained or lost something.
var _contents_frame := -1
var _model: Node3D
var _anim: AnimationPlayer
var _storage: StorageVolume
var _interact: Interactable
var _hum: AudioStreamPlayer3D
var _spark_sound: AudioStreamPlayer3D
var _sparks: CPUParticles3D
var _lamp: OmniLight3D


func _ready() -> void:
	add_to_group(&"placed_prop")
	add_to_group(KitchenCatalog.GROUP_MICROWAVE)
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_mount_model()
	_storage = get_node_or_null(^"Storage") as StorageVolume
	if _storage != null:
		_storage.open_check = func() -> bool: return door_open and not running
		_storage.contents_changed.connect(_on_contents_changed)
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact != null:
		_interact.display_name = "Door"
		_interact.punch_on_interact = false
		_interact.prompt_provider = _prompt
		if not _interact.interacted.is_connected(_on_interacted):
			_interact.interacted.connect(_on_interacted)
		_bind_door_interact()
	_build_fx()
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	_pose_door(true)
	set_process(false)
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_ask_sync.call_deferred()


func _prompt(_player: Node) -> String:
	if running:
		if cooking and not _sparking:
			return "Cooking...  %ds" % ceili(_run_left)
		return "Heating...  %ds" % ceili(_run_left)
	return "Close Door" if door_open else "Open Door"


# --------------------------------------------------------------------------
# Plate socket (same calls BuildController uses for printer racks)
# --------------------------------------------------------------------------

func slot_count() -> int:
	return 1


func can_mount(index: int, id: StringName) -> bool:
	return index == 0 and door_open and not running \
			and KitchenCatalog.goes_in_microwave(id) \
			and _storage != null and _storage.has_space()


func nearest_mount_slot(id: StringName, _point: Vector3) -> int:
	return 0 if can_mount(0, id) else -1


func slot_global_transform(_index: int) -> Transform3D:
	if _storage == null:
		return global_transform
	return Transform3D(global_basis.orthonormalized(), _storage.free_slot_position())


func request_mount(index: int, id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_mount(_local_peer(), index, id)
	else:
		_rpc_request_mount.rpc_id(NetUtil.SERVER_ID, index, id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_mount(index: int, id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_mount(multiplayer.get_remote_sender_id(), index, id)


func _server_mount(peer: int, index: int, id: StringName) -> void:
	# One thing in or out per frame: a take and a put in the same frame (one
	# key press seen twice, or both requests in one packet) would hand the
	# steak out and put the next one straight back.
	if _contents_frame == Engine.get_process_frames():
		return
	var player := NetUtil.player_for_peer(peer)
	if player == null or player.carry == null \
			or not BuildController.in_mount_reach(player, slot_global_transform(index).origin):
		return
	if not can_mount(index, id):
		return
	var held := player.carry.holding as ItemPickup
	var body: ItemPickup = null
	if held != null and held.item_id == id:
		body = player.carry.take_holding() as ItemPickup
	elif held == null:
		# Food in the hand out of the quick slot: one unit leaves the bag.
		body = player.server_take_slot_food(id)
	if body == null:
		return
	if not _storage.stow_spawned(body):
		player.carry.server_hand(body, true)
		return
	Sfx.play_at(&"place", self, -10.0, 0.8)


func _on_contents_changed() -> void:
	if NetUtil.is_server(self):
		_contents_frame = Engine.get_process_frames()


func _in_reach(player: Player) -> bool:
	return player != null and player.global_position.distance_to(global_position) <= REACH


func _local_peer() -> int:
	var local := UIManager.local_player as Player
	return local.peer_id if local != null else NetUtil.SERVER_ID


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or not NetUtil.is_server(self) or running:
		return
	if p.global_position.distance_to(global_position) > REACH:
		return
	_server_door(not door_open)
	if not door_open:
		# Let anything still settling get pinned before deciding.
		get_tree().create_timer(0.15).timeout.connect(_try_start)


func _server_door(open: bool) -> void:
	door_open = open
	_pose_door(false)
	if multiplayer.multiplayer_peer != null:
		_rpc_door.rpc(open)


@rpc("authority", "call_remote", "reliable")
func _rpc_door(open: bool) -> void:
	door_open = open
	_pose_door(false)


func _pose_door(snap: bool, speed: float = 1.0) -> void:
	# The shelf reads door_open; it idles until told something changed.
	if _storage != null:
		_storage.wake()
	if _anim == null or not _anim.has_animation(door_clip):
		return
	# The door clip is a full open-and-shut cycle.
	KitchenCatalog.play_toggle(_anim, door_clip, door_open, true, snap, speed)
	if not snap:
		Sfx.play_at(&"ui_open" if door_open else &"ui_close", self, -12.0, 0.7)


# --------------------------------------------------------------------------
# Heating
# --------------------------------------------------------------------------

func contents() -> Array:
	return _storage.stored_bodies() if _storage != null else []


func _try_start() -> void:
	if door_open or running or not is_inside_tree():
		return
	var inside := contents()
	if inside.is_empty():
		return
	_bad_load = false
	for body: Variant in inside:
		if not _is_food(body as Node):
			_bad_load = true
	_run_left = maxf(run_seconds, _cook_seconds_left())
	_run_time = 0.0
	_cook_clock = 0.0
	cooking = not _bad_load and not _raw_foods().is_empty()
	_set_running(true, false)


func _set_running(on: bool, sparking: bool) -> void:
	_apply_running(on, sparking)
	if NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_rpc_running.rpc(on, sparking, _run_left, cooking)


@rpc("authority", "call_remote", "reliable")
func _rpc_running(on: bool, sparking: bool, left: float, is_cooking: bool) -> void:
	_run_left = left
	cooking = is_cooking
	_apply_running(on, sparking)


func _apply_running(on: bool, sparking: bool) -> void:
	running = on
	if not on:
		cooking = false
	if _storage != null:
		_storage.wake()
	_sparking = sparking and on
	set_process(on)
	if on:
		if _anim != null and _anim.has_animation(run_clip) and _anim.current_animation != run_clip:
			_anim.get_animation(run_clip).loop_mode = Animation.LOOP_LINEAR
			_anim.play(run_clip)
		if not _hum.playing:
			_hum.play()
	else:
		_hum.stop()
		if _anim != null and _anim.current_animation == run_clip:
			_anim.stop(true)
			_pose_door(true)
	_lamp.visible = on
	_sparks.emitting = _sparking
	if _sparking and not _spark_sound.playing:
		_spark_sound.play()
	elif not _sparking:
		_spark_sound.stop()


func _process(delta: float) -> void:
	_run_left = maxf(0.0, _run_left - delta)
	_run_time += delta
	if _sparking:
		_lamp.light_energy = randf_range(0.2, 2.4)
	if not NetUtil.is_server(self):
		return
	if _bad_load:
		if not _sparking and _run_time >= SPARK_AT:
			_set_running(true, true)
		if _run_time >= BOOM_AT:
			_server_boom()
		return
	if cooking:
		_cook_clock += delta
		while _cook_clock >= COOK_STEP:
			_cook_clock -= COOK_STEP
			for food: ItemPickup in _raw_foods():
				food.add_cook_time(COOK_STEP * COOK_RATE)
	if _run_left <= 0.0:
		_server_finish()


## Server: food inside that this microwave cooks: raw ([member ItemData.makes_sick])
## with a next stage on the cook chain.
func _raw_foods() -> Array[ItemPickup]:
	var out: Array[ItemPickup] = []
	for body: Variant in contents():
		var food := body as ItemPickup
		if food == null or not is_instance_valid(food):
			continue
		var item := ItemDB.get_item(food.item_id)
		if item != null and item.is_food() and item.makes_sick and item.can_cook() 				and ItemDB.has_item(item.cook_into):
			out.append(food)
	return out


## Server: run time the slowest raw food inside still needs to cook.
func _cook_seconds_left() -> float:
	var most := 0.0
	for food: ItemPickup in _raw_foods():
		var item := ItemDB.get_item(food.item_id)
		most = maxf(most, (item.cook_seconds - food.cook_time) / COOK_RATE)
	return most


func _server_finish() -> void:
	# Ticks round down: whatever raw food is left gets its last bit of heat.
	if cooking:
		for food: ItemPickup in _raw_foods():
			var item := ItemDB.get_item(food.item_id)
			food.add_cook_time(maxf(item.cook_seconds - food.cook_time, 0.0) + 0.01)
	for body: Variant in contents():
		var food := body as ItemPickup
		if food == null:
			continue
		var item := ItemDB.get_item(food.item_id)
		if item != null and item.microwave_into != &"":
			food.server_become(item.microwave_into)
	_set_running(false, false)
	_ding()
	if multiplayer.multiplayer_peer != null:
		_rpc_ding.rpc()


@rpc("authority", "call_remote", "reliable")
func _rpc_ding() -> void:
	_ding()


func _ding() -> void:
	var player := AudioStreamPlayer3D.new()
	player.stream = KitchenAudio.stream(&"ding")
	player.volume_db = -6.0
	player.bus = &"Sfx"
	add_child(player)
	player.global_position = _center()
	player.play()
	player.finished.connect(player.queue_free)


## Server: something metal was in there.
func _server_boom() -> void:
	var at := _center()
	var out := global_basis.z.normalized()
	for body: Variant in contents():
		var node := body as Node
		if node == null:
			continue
		_storage.release(node)
		if _is_food(node):
			var rb := node as RigidBody3D
			if rb != null:
				rb.freeze = false
				rb.linear_velocity = out * randf_range(3.0, 5.0) + Vector3.UP * randf_range(1.5, 3.0)
		else:
			node.queue_free()
	_set_running(false, false)
	door_open = true
	_singe(at)
	_boom()
	if multiplayer.multiplayer_peer != null:
		_rpc_boom.rpc()


## Server: a small hit on anyone standing right at it. Not a grenade: the
## shared blast helper kills outright at this range.
func _singe(at: Vector3) -> void:
	for group: StringName in [&"player", &"npc"]:
		for node: Node in get_tree().get_nodes_in_group(group):
			var body := node as Node3D
			if body == null or not body.has_method("apply_hit"):
				continue
			if body.global_position.distance_to(at) > BLAST_RADIUS:
				continue
			body.call("apply_hit", BLAST_DAMAGE, at, 3.0)


@rpc("authority", "call_remote", "reliable")
func _rpc_boom() -> void:
	_apply_running(false, false)
	door_open = true
	_boom()


func _boom() -> void:
	var host := get_parent()
	if host != null:
		var fx := ExplosionFx.new()
		host.add_child(fx)
		fx.global_position = _center()
		fx.scale = Vector3.ONE * 0.35
		fx.shake_nearby(1.2)
	_pose_door(false, 4.0)
	if _model != null:
		var base := _model.scale
		var t := create_tween()
		t.tween_property(_model, ^"scale", base * Vector3(1.35, 1.5, 1.35), 0.07)\
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		t.tween_property(_model, ^"scale", base, 0.6)\
			.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	var smoke := _sparks.duplicate() as CPUParticles3D
	add_child(smoke)
	smoke.amount = 26
	smoke.one_shot = true
	smoke.explosiveness = 0.9
	smoke.initial_velocity_min = 1.5
	smoke.initial_velocity_max = 3.5
	smoke.emitting = true
	get_tree().create_timer(2.0).timeout.connect(smoke.queue_free)


func _is_food(node: Node) -> bool:
	var pickup := node as ItemPickup
	if pickup == null:
		return false
	var item := ItemDB.get_item(pickup.item_id)
	return item != null and item.is_food()


func _center() -> Vector3:
	return _storage.global_position if _storage != null else global_position + Vector3.UP * 0.15


# --------------------------------------------------------------------------
# Save / sync / build
# --------------------------------------------------------------------------

func to_save_state() -> Dictionary:
	var data := {"door_open": door_open}
	if _storage != null:
		data["items"] = _storage.to_save_array()
	return data


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row := data as Dictionary
	door_open = bool(row.get("door_open", false))
	if _storage != null:
		_storage.wake()
	if _storage != null and NetUtil.is_server(self) and row.has("items"):
		_storage.restore_from_save(row.get("items", []))


func spill_contents() -> void:
	if _storage != null:
		_storage.spill_contents()


func _ask_sync() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_sync_please.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_sync_please() -> void:
	if NetUtil.is_server(self):
		_rpc_sync.rpc_id(multiplayer.get_remote_sender_id(), door_open, running, _sparking, _run_left,
			cooking)


@rpc("authority", "call_remote", "reliable")
func _rpc_sync(open: bool, on: bool, sparking: bool, left: float, is_cooking: bool) -> void:
	door_open = open
	_pose_door(true)
	_run_left = left
	cooking = is_cooking
	_apply_running(on, sparking)


func _mount_model() -> void:
	_model = get_node_or_null(^"Model") as Node3D
	if _model == null and model_scene != null:
		_model = model_scene.instantiate() as Node3D
		_model.name = "Model"
		add_child(_model)
	if _model == null:
		return
	for node: Node in _model.find_children("*", "AnimationPlayer", true, false):
		_anim = node as AnimationPlayer
		break


func _find_door() -> MeshInstance3D:
	if _model == null:
		return null
	for node: Node in _model.find_children("*", "MeshInstance3D", true, false):
		if String(node.name).to_lower().contains("door"):
			return node as MeshInstance3D
	return null


## E only hits the door's handle edge, and rides it when the door swings open.
func _bind_door_interact() -> void:
	if _interact == null:
		return
	var door := _find_door()
	if door == null:
		return
	if _interact.get_parent() != door:
		_interact.reparent(door)
	_interact.transform = Transform3D.IDENTITY
	_interact.visual_root_path = _interact.get_path_to(door)
	var reach := _interact.get_node_or_null(^"Shape") as CollisionShape3D
	if reach == null:
		return
	# The door turns about its mesh origin: the hint sits on its handle edge,
	# away from the hinge, and E takes the whole door, out of its outer face
	# only, so a look into the open oven is not the door ([DoorLeaf]).
	_interact.yields_to_storage = true
	var inside := _storage.global_position if _storage != null else to_global(Vector3.UP * 0.15)
	var boxes := DoorLeaf.furniture_of(door, inside)
	if boxes.size() == 2:
		DoorLeaf.fit_local(reach, boxes[0])
		DoorLeaf.fit_local(DoorLeaf.face_shape(_interact), boxes[1])
	else:
		DoorLeaf.fit_local(reach, AABB(Vector3(0.0, 0.0, -0.04), Vector3(0.37, 0.3, 0.14)))
	_interact.refresh_visuals()


func _build_fx() -> void:
	_hum = KitchenAudio.make_player(&"hum", -10.0, 10.0)
	_hum.name = "Hum"
	add_child(_hum)
	_spark_sound = KitchenAudio.make_player(&"spark", -2.0, 14.0)
	_spark_sound.name = "SparkSound"
	add_child(_spark_sound)
	var inside := _storage.position if _storage != null else Vector3.UP * 0.15
	_lamp = OmniLight3D.new()
	_lamp.name = "Lamp"
	_lamp.position = inside
	_lamp.light_color = Color(1.0, 0.86, 0.55)
	_lamp.light_energy = 0.7
	_lamp.omni_range = 0.7
	_lamp.shadow_enabled = false
	_lamp.visible = false
	add_child(_lamp)
	_sparks = CPUParticles3D.new()
	_sparks.name = "Sparks"
	_sparks.position = inside
	_sparks.emitting = false
	_sparks.amount = 24
	_sparks.lifetime = 0.35
	_sparks.explosiveness = 0.3
	_sparks.direction = Vector3.UP
	_sparks.spread = 180.0
	_sparks.gravity = Vector3(0.0, -4.0, 0.0)
	_sparks.initial_velocity_min = 0.6
	_sparks.initial_velocity_max = 1.6
	_sparks.scale_amount_min = 0.5
	_sparks.scale_amount_max = 1.0
	var dot := QuadMesh.new()
	dot.size = Vector2(0.025, 0.025)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = Color(0.75, 0.9, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(0.6, 0.85, 1.0)
	mat.emission_energy_multiplier = 3.0
	dot.material = mat
	_sparks.mesh = dot
	add_child(_sparks)


## The plate's volume, like [method StorageContainer.storage_volumes] (read
## by [method StorageSockets.open_entry]: a look into the open oven is not
## the door).
func storage_volumes() -> Array[StorageVolume]:
	var out: Array[StorageVolume] = []
	if _storage != null:
		out.append(_storage)
	return out
