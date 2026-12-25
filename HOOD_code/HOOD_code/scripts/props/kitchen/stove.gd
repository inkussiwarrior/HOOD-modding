class_name Stove
extends StaticBody3D

## Six-burner range (`range_six.glb`). E on the front turns it on or off: on
## plays the model's `light` clip once and holds it, off plays it backwards.
##
## Pans and pots ([Cookware] pickups) sit on the burners the way printers sit
## on a rack: hold one (quick slot or hands), aim at the stove, RMB snaps it
## onto the nearest free burner (`Burners/Burner*` markers; move them in the
## scene). LMB lifts it off again. While the stove is on every pan on it is
## hot: empty it simmers, with food it fries, browns and cooks the food.

const COOK_STEP := 0.25
const REACH := 3.6

@export var model_scene: PackedScene
@export var item_id: StringName = &"stove"
@export var light_clip: StringName = &"light"

var is_on := false

var _burners: Array[Marker3D] = []
var _mounted: Array = []
var _anim: AnimationPlayer
var _glow: OmniLight3D
var _interact: Interactable
var _cook_timer: Timer
var _pending_pans: Array = []


func _ready() -> void:
	add_to_group(&"placed_prop")
	add_to_group(KitchenCatalog.GROUP_STOVE)
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_mount_model()
	_bind_burners()
	_bind_interact()
	_build_glow()
	_cook_timer = Timer.new()
	_cook_timer.name = "CookTimer"
	_cook_timer.wait_time = COOK_STEP
	_cook_timer.timeout.connect(_cook_tick)
	add_child(_cook_timer)
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	_apply_on(is_on, true)
	if NetUtil.is_server(self):
		_cook_timer.start()
	elif multiplayer.multiplayer_peer != null:
		_ask_sync.call_deferred()


# --------------------------------------------------------------------------
# On / off
# --------------------------------------------------------------------------

func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or not NetUtil.is_server(self) or not _in_reach(p):
		return
	_set_on(not is_on)


func _set_on(on: bool) -> void:
	_apply_on(on, false)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_on.rpc(on)


@rpc("authority", "call_remote", "reliable")
func _rpc_on(on: bool) -> void:
	_apply_on(on, false)


func _apply_on(on: bool, snap: bool) -> void:
	var changed := on != is_on
	is_on = on
	if _anim != null and _anim.has_animation(light_clip):
		if on:
			_anim.play(light_clip)
		else:
			_anim.play_backwards(light_clip)
		if snap:
			_anim.seek(_anim.current_animation_length if on else 0.0, true)
	if _glow != null:
		var t := create_tween()
		t.tween_property(_glow, ^"light_energy", 0.9 if on else 0.0, 0.0 if snap else 0.5)
	for i in _mounted.size():
		_heat_pan(_mounted[i], on)
	if changed and not snap:
		Sfx.play_at(&"ui_click", self, -8.0, 0.8)
		if on:
			Sfx.play_at(&"switch_click", self, -16.0, 0.5)


func _prompt(_player: Node) -> String:
	return "Turn off Stove" if is_on else "Turn on Stove"


# --------------------------------------------------------------------------
# Burner sockets (same calls BuildController uses for printer racks)
# --------------------------------------------------------------------------

func slot_count() -> int:
	return _burners.size()


func is_slot_empty(index: int) -> bool:
	return index >= 0 and index < _mounted.size() and not is_instance_valid(_mounted[index])


func can_mount(index: int, id: StringName) -> bool:
	return KitchenCatalog.is_cookware(id) and is_slot_empty(index)


func nearest_mount_slot(id: StringName, point: Vector3) -> int:
	if not KitchenCatalog.is_cookware(id):
		return -1
	var best := -1
	var best_d := INF
	for i in _burners.size():
		if not can_mount(i, id):
			continue
		var d := slot_global_transform(i).origin.distance_squared_to(point)
		if d < best_d:
			best_d = d
			best = i
	return best


## Burner pose with the pan's handle pointing away from the middle.
func slot_global_transform(index: int) -> Transform3D:
	if index < 0 or index >= _burners.size():
		return global_transform
	var marker := _burners[index]
	var local_x := marker.position.x
	var yaw := 0.0
	if local_x < -0.1:
		yaw = PI
	elif local_x <= 0.1:
		yaw = -PI * 0.5
	var basis := global_basis.orthonormalized() * Basis(Vector3.UP, yaw)
	return Transform3D(basis, marker.global_position)


func mounted_at(index: int) -> ItemPickup:
	if is_slot_empty(index):
		return null
	return _mounted[index] as ItemPickup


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
	var player := NetUtil.player_for_peer(peer)
	if player == null or player.carry == null \
			or not BuildController.in_mount_reach(player, slot_global_transform(index).origin):
		return
	if not can_mount(index, id):
		return
	var held := player.carry.holding as ItemPickup
	if held == null or held.item_id != id:
		return
	if held.is_hand_proxy() and not player.release_slot_proxy(held):
		return
	var body := player.carry.take_holding() as ItemPickup
	if body == null:
		return
	_attach(index, body)
	Sfx.play_at(&"place", self, -10.0, 0.8)


## Server: pin [param body] on burner [param index].
func _attach(index: int, body: ItemPickup) -> void:
	if body == null or index < 0 or index >= _mounted.size():
		return
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	body.freeze = true
	_pin(index, body)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_attach.rpc(index, body.get_path())


@rpc("authority", "call_remote", "reliable")
func _rpc_attach(index: int, path: NodePath) -> void:
	var body := get_node_or_null(path) as ItemPickup
	if body != null:
		_pin(index, body)


func _pin(index: int, body: ItemPickup) -> void:
	_mounted[index] = body
	body.set_meta(&"cargo_hold", self)
	body.set_meta(&"burner", index)
	body.set_cargo_stored(true)
	body.refresh_keys()
	var slot := slot_global_transform(index)
	body.global_transform = Transform3D(slot.basis, slot.origin - slot.basis * body.model_offset())
	body.reset_physics_interpolation()
	body.set("net_position", body.global_position)
	body.set("net_rotation", body.rotation)
	if not body.tree_exiting.is_connected(_on_pan_gone):
		body.tree_exiting.connect(_on_pan_gone.bind(body), CONNECT_ONE_SHOT)
	_heat_pan(body, is_on)


## The carry controller calls this when a pan is lifted off (cargo_hold).
func release(body: Node) -> void:
	var index := _mounted.find(body)
	if index < 0:
		return
	_unpin(index)
	if NetUtil.is_server(self):
		var rb := body as RigidBody3D
		var carried := body.has_meta(&"carrier_peer") and int(body.get_meta(&"carrier_peer")) != 0
		if rb != null and not carried and rb.is_inside_tree():
			rb.freeze = false
			rb.sleeping = false
		if multiplayer.multiplayer_peer != null and is_inside_tree():
			_rpc_detach.rpc(index)


@rpc("authority", "call_remote", "reliable")
func _rpc_detach(index: int) -> void:
	_unpin(index)


func _unpin(index: int) -> void:
	if index < 0 or index >= _mounted.size():
		return
	var body: Variant = _mounted[index]
	_mounted[index] = null
	if not is_instance_valid(body):
		return
	var pan := body as ItemPickup
	_heat_pan(pan, false)
	pan.set_cargo_stored(false)
	if pan.has_meta(&"cargo_hold") and pan.get_meta(&"cargo_hold") == self:
		pan.remove_meta(&"cargo_hold")
	if pan.has_meta(&"burner"):
		pan.remove_meta(&"burner")
	pan.refresh_keys()
	if pan.tree_exiting.is_connected(_on_pan_gone):
		pan.tree_exiting.disconnect(_on_pan_gone)


func _on_pan_gone(body: Node) -> void:
	var index := _mounted.find(body)
	if index >= 0:
		_mounted[index] = null


func _heat_pan(body: Variant, on: bool) -> void:
	if not is_instance_valid(body):
		return
	var pan := body as ItemPickup
	if pan != null and pan.is_cookware():
		pan.cookware.set_heat(on)


func _cook_tick() -> void:
	if not is_on:
		return
	for body: Variant in _mounted:
		var pan := body as ItemPickup if is_instance_valid(body) else null
		if pan != null and pan.is_cookware():
			pan.cookware.cook_tick(COOK_STEP)


# --------------------------------------------------------------------------
# Save / sync
# --------------------------------------------------------------------------

func to_save_state() -> Dictionary:
	var pans: Array = []
	for i in _mounted.size():
		var pan := mounted_at(i)
		if pan == null:
			continue
		pans.append({"slot": i, "item": String(pan.item_id), "contents": pan.to_save_contents()})
	return {"on": is_on, "pans": pans}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row := data as Dictionary
	is_on = bool(row.get("on", false))
	var pans: Variant = row.get("pans", [])
	_pending_pans = (pans as Array).duplicate(true) if typeof(pans) == TYPE_ARRAY else []
	if NetUtil.is_server(self):
		_restore_pans.call_deferred()


func _restore_pans() -> void:
	if not is_inside_tree():
		return
	for entry: Variant in _pending_pans:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var data: Dictionary = entry
		var index := int(data.get("slot", -1))
		var id := StringName(str(data.get("item", "")))
		if not is_slot_empty(index) or not KitchenCatalog.is_cookware(id):
			continue
		var pan := WorldRuntime.spawn_pickup(id, 1, _burners[index].global_position + Vector3.UP * 0.1,
			Vector3.ZERO, -1, false) as ItemPickup
		if pan == null:
			continue
		_attach(index, pan)
		pan.restore_contents(data.get("contents", []))
	_pending_pans.clear()


func spill_contents() -> void:
	if not NetUtil.is_server(self):
		return
	for i in _mounted.size():
		var pan := mounted_at(i)
		if pan != null:
			release(pan)


func _ask_sync() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_sync_please.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_sync_please() -> void:
	if not NetUtil.is_server(self):
		return
	var pans: Array = []
	for i in _mounted.size():
		var pan := mounted_at(i)
		if pan != null:
			pans.append([i, pan.get_path()])
	_rpc_sync.rpc_id(multiplayer.get_remote_sender_id(), is_on, pans)


@rpc("authority", "call_remote", "reliable")
func _rpc_sync(on: bool, pans: Array) -> void:
	_apply_on(on, true)
	for entry: Variant in pans:
		var pair: Array = entry
		_rpc_attach(int(pair[0]), pair[1] as NodePath)


# --------------------------------------------------------------------------
# Build
# --------------------------------------------------------------------------

func _mount_model() -> void:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null and model_scene != null:
		model = model_scene.instantiate() as Node3D
		model.name = "Model"
		add_child(model)
	if model == null:
		return
	for node: Node in model.find_children("*", "AnimationPlayer", true, false):
		_anim = node as AnimationPlayer
		break


func _bind_burners() -> void:
	_burners.clear()
	var folder := get_node_or_null(^"Burners")
	if folder == null:
		folder = Node3D.new()
		folder.name = "Burners"
		add_child(folder)
		for i in KitchenCatalog.BURNERS.size():
			var marker := Marker3D.new()
			marker.name = "Burner%d" % (i + 1)
			marker.position = KitchenCatalog.BURNERS[i]
			folder.add_child(marker)
	for child: Node in folder.get_children():
		if child is Marker3D:
			_burners.append(child as Marker3D)
	_mounted.resize(_burners.size())
	for i in _burners.size():
		_ensure_pad(_burners[i], i)


## Invisible grate pad. Same [code]printer_slot[/code] meta the rack shelves
## use, so the shared mount ray snaps the ghost onto this burner.
func _ensure_pad(marker: Marker3D, index: int) -> void:
	var pad := marker.get_node_or_null("Pad") as StaticBody3D
	if pad == null:
		pad = StaticBody3D.new()
		pad.name = "Pad"
		marker.add_child(pad)
		var col := CollisionShape3D.new()
		col.name = "Shape"
		var box := BoxShape3D.new()
		box.size = Vector3(0.22, 0.05, 0.22)
		col.shape = box
		col.position.y = 0.03
		pad.add_child(col)
	pad.collision_layer = 16
	pad.collision_mask = 0
	pad.set_meta(&"printer_slot", index)


func _bind_interact() -> void:
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact == null:
		return
	_interact.display_name = "Stove"
	_interact.verb = "Use"
	_interact.punch_on_interact = false
	_interact.prompt_provider = _prompt
	if not _interact.interacted.is_connected(_on_interacted):
		_interact.interacted.connect(_on_interacted)


func _build_glow() -> void:
	_glow = OmniLight3D.new()
	_glow.name = "FlameGlow"
	_glow.position = Vector3(0.0, 1.0, 0.03)
	_glow.light_color = Color(1.0, 0.55, 0.22)
	_glow.light_energy = 0.0
	_glow.omni_range = 1.6
	_glow.shadow_enabled = false
	_glow.distance_fade_enabled = true
	_glow.distance_fade_begin = 20.0
	_glow.distance_fade_length = 6.0
	add_child(_glow)


func _in_reach(player: Player) -> bool:
	return player != null and player.global_position.distance_to(global_position) <= REACH


func _local_peer() -> int:
	var local := UIManager.local_player as Player
	return local.peer_id if local != null else NetUtil.SERVER_ID
