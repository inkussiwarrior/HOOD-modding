class_name Fridge
extends StorageContainer

## Placeable icebox. E opens or shuts the door. Food and drinks go in by hand
## (G pulls a stack out of the pockets, RMB sets it down) and sit on the real
## shelves of its `Storage` [StorageVolume]; they stay put when the door shuts.
## The E volume is the door's handle edge and swings with it, so the open
## shelves stay free to aim at. The door shuts itself
## [constant DoorLeaf.AUTO_CLOSE_SECONDS] after it opens once nobody stands
## at the fridge.

const ANIM_SECONDS := 0.35

@export var model_scene: PackedScene
@export var door_open_degrees: float = 100.0

var is_open := false

var _door: Node3D
var _door_rest: Basis = Basis.IDENTITY
var _door_amount := 0.0
var _door_target := 0.0
## The E volume's box on the door's handle edge, in door space.
var _knob := AABB()
## The rest of the door, in door space ([method DoorLeaf.face_box]).
var _face := AABB()
## Server: bumped on every open / shut so an older auto-close drops.
var _close_gen := 0


func _ready() -> void:
	refund_item_id = &"fridge"
	storage_label = "Fridge"
	house_loot = &"fridge"
	slot_count = 12
	physical = true
	super._ready()
	add_to_group(&"fridge")
	if interactable != null:
		interactable.opens_window = &""
		interactable.punch_on_interact = false
		interactable.prompt_provider = _prompt
		interactable.verb = "Open"
		interactable.yields_to_storage = true
	for volume: StorageVolume in storage_volumes():
		volume.open_check = func() -> bool: return is_open
	_fit_knob()
	if NetUtil.is_server(self):
		_arm_auto_close()
	elif multiplayer.multiplayer_peer != null:
		_ask_sync.call_deferred()


func _ask_sync() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_request_sync.rpc_id(NetUtil.SERVER_ID)


func _build_visuals() -> void:
	_mount_model()
	_bind_door()


## Sleeps while the door rests; [method _apply_open] wakes it.
func _physics_process(delta: float) -> void:
	if _door == null or is_equal_approx(_door_amount, _door_target):
		set_physics_process(false)
		return
	_door_amount = move_toward(_door_amount, _door_target, delta / ANIM_SECONDS)
	_pose_door()


func _pose_door() -> void:
	if _door == null:
		return
	_door.basis = _door_rest * Basis(Vector3.UP, deg_to_rad(door_open_degrees) * _door_amount)
	if interactable != null:
		DoorLeaf.ride(interactable.get_node_or_null(^"Shape") as CollisionShape3D, _door, _knob)
		if _face.has_volume():
			DoorLeaf.ride(DoorLeaf.face_shape(interactable), _door, _face)


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or not NetUtil.is_server(self):
		return
	if not _in_reach(p):
		return
	_server_set_open(not is_open)
	if is_open:
		roll_house_loot()


func open_for_local_player() -> void:
	if NetUtil.is_server(self):
		_server_set_open(true)
	else:
		_rpc_set_open.rpc_id(1, true)


func request_loot_closed() -> void:
	pass


func _prompt(_player: Node) -> String:
	return "Close Fridge" if is_open else "Open Fridge"


func _mount_model() -> void:
	if has_node(^"Model"):
		return
	if model_scene == null:
		return
	var model := model_scene.instantiate() as Node3D
	if model == null:
		return
	model.name = "Model"
	add_child(model)


func _bind_door() -> void:
	_door = _find_door()
	if _door == null:
		push_warning("Fridge: no Fridge_Door mesh under %s" % get_path())
		return
	_door_rest = _door.basis
	_door_amount = 1.0 if is_open else 0.0
	_door_target = _door_amount
	_door.basis = _door_rest * Basis(Vector3.UP, deg_to_rad(door_open_degrees) * _door_amount)
	# The door mesh's origin is its hinge (Blender), so the handle is the far
	# edge; the boxes keep out of the cabinet ([method _fit_knob]).
	_knob = DoorLeaf.knob_of(_door)


func _find_door() -> Node3D:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		model = self
	var nodes: Array[Node] = [model]
	nodes.append_array(model.find_children("*", "", true, false))
	for node: Node in nodes:
		if not (node is Node3D):
			continue
		if String(node.name).to_lower().replace(" ", "").contains("door"):
			return node as Node3D
	return null


func _server_set_open(open: bool) -> void:
	if multiplayer.multiplayer_peer == null:
		_apply_open(open)
	else:
		_sync_door.rpc(open)


func _apply_open(open: bool) -> void:
	if is_open != open and is_node_ready():
		Sfx.play_at(&"ui_open" if open else &"ui_click", self, -10.0)
	is_open = open
	SaveGame.mark_dirty(self)
	# The shelves read is_open; they idle until told it changed.
	_wake_storage()
	_door_target = 1.0 if open else 0.0
	set_physics_process(true)
	if interactable != null:
		interactable.verb = "Close" if open else "Open"
	if is_inside_tree() and NetUtil.is_server(self):
		_arm_auto_close()


## The E volume on the door's handle edge (the hint) plus the rest of the
## door, both out of its outer face only (see [DoorLeaf]).
func _fit_knob() -> void:
	if interactable == null or _door == null or not _knob.has_volume():
		return
	var volumes := storage_volumes()
	var inside := volumes[0].global_position if not volumes.is_empty() else to_global(Vector3.UP)
	# Measured with the door shut, from its rest pose.
	var posed := _door.basis
	_door.basis = _door_rest
	var boxes := DoorLeaf.furniture_of(_door, inside)
	_door.basis = posed
	if boxes.size() == 2:
		_knob = boxes[0]
		_face = boxes[1]
		DoorLeaf.fit(DoorLeaf.face_shape(interactable), _door, _face)
	DoorLeaf.fit(interactable.get_node_or_null(^"Shape") as CollisionShape3D, _door, _knob)


## Server: a fridge left open shuts itself once nobody stands at it.
func _arm_auto_close() -> void:
	_close_gen += 1
	if is_open:
		DoorLeaf.after(self, DoorLeaf.AUTO_CLOSE_SECONDS, _auto_close.bind(_close_gen))


func _auto_close(gen: int) -> void:
	if gen != _close_gen or not is_open or not is_inside_tree() or not NetUtil.is_server(self):
		return
	if has_key_viewers() or DoorLeaf.anyone_near(get_tree(), global_position, DoorLeaf.USER_RADIUS, false):
		DoorLeaf.after(self, DoorLeaf.AUTO_CLOSE_RETRY, _auto_close.bind(gen))
		return
	_server_set_open(false)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_set_open(open: bool) -> void:
	if not multiplayer.is_server():
		return
	var player := _find_player(multiplayer.get_remote_sender_id())
	if player == null or not _in_reach(player):
		return
	_server_set_open(open)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_sync() -> void:
	if not multiplayer.is_server():
		return
	_sync_full.rpc_id(multiplayer.get_remote_sender_id(), is_open)


@rpc("authority", "call_local", "reliable")
func _sync_door(open: bool) -> void:
	_apply_open(open)


@rpc("authority", "call_local", "reliable")
func _sync_full(open: bool) -> void:
	_apply_open(open)
	_door_amount = _door_target
	_pose_door()


func reset_for_new_game() -> void:
	super.reset_for_new_game()
	if not NetUtil.is_server(self):
		return
	if multiplayer.multiplayer_peer == null:
		_apply_open(false)
	else:
		_sync_full.rpc(false)


func to_save_state() -> Dictionary:
	var data := super.to_save_state()
	data["door_open"] = is_open
	return data


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row := data as Dictionary
	_apply_open(bool(row.get("door_open", false)))
	super.apply_save_state(row)
	# Saves from the socket fridge: one item per filled shelf / door socket.
	if NetUtil.is_server(self) and row.has("sockets") and not row.has("volumes"):
		for socket: Variant in row.get("sockets", []):
			if typeof(socket) != TYPE_DICTIONARY:
				continue
			var id := str((socket as Dictionary).get("id", ""))
			if id != "":
				_pending_rows.append({"id": id, "count": 1})
		if is_node_ready():
			_flush_pending.call_deferred()


## Server: the door the inventory key opened ([method StorageContainer._key_open_for]).
var _key_opened := false


func _key_open_parts() -> bool:
	if is_open:
		return false
	_key_opened = true
	_server_set_open(true)
	return true


func _key_shut_parts() -> void:
	if _key_opened and is_open:
		_server_set_open(false)
	_key_opened = false
