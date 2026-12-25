class_name ApartmentCabinet
extends StorageContainer

## Big cabinet. E swings the two front doors open or shut; props go in by hand
## onto the shelves of its `Storage` [StorageVolume] (resize it in the scene).
## Door pivots are the mesh origins (Blender hinges). Each door carries its own
## E front on its handle edge ([DoorLeaf]); either one works both doors. The
## doors shut themselves [constant DoorLeaf.AUTO_CLOSE_SECONDS] after they
## open once nobody stands at the cabinet.

const OPEN_DEGREES := 105.0
const ANIM_SECONDS := 0.35
const PropMesh := preload("res://scripts/props/prop_finish.gd")

@export var model_scene: PackedScene

var _doors: Array[Node3D] = []
var _rest: Array[Basis] = []
var _signs: Array[float] = []
var _amount := 0.0
var _target := 0.0
var _open := false
## Server: bumped on every open / shut so an older auto-close drops.
var _close_gen := 0


func _ready() -> void:
	physical = true
	super._ready()
	if interactable != null:
		interactable.punch_on_interact = false
		interactable.prompt_provider = _prompt
		interactable.verb = "Open"
		if _has_fronts():
			# The doors' own fronts take E; the body volume would only steal it.
			interactable.enabled = false
			interactable.collision_layer = 0
	for volume: StorageVolume in storage_volumes():
		volume.open_check = func() -> bool: return _open
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_ask_open.call_deferred()


func _ask_open() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_open_please.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_open_please() -> void:
	if NetUtil.is_server(self):
		_rpc_set_open.rpc_id(multiplayer.get_remote_sender_id(), _open)


func _build_visuals() -> void:
	_mount_model()
	_normalize_model_scale()
	PropMesh.flatten(self)
	_bind_doors()
	var aabb := _model_aabb()
	_ensure_collision(aabb)
	_fit_interact_shape(aabb)
	if _open:
		_amount = 1.0
		_target = 1.0
		_apply_pose()


func _physics_process(delta: float) -> void:
	# At rest: no tick until the doors are told to move ([method _set_open]).
	if _doors.is_empty() or is_equal_approx(_amount, _target):
		set_physics_process(false)
		return
	_amount = move_toward(_amount, _target, delta / ANIM_SECONDS)
	_apply_pose()


func _prompt(_player: Node) -> String:
	return Loc.verb_object("Close" if _open else "Open", storage_label)


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or not NetUtil.is_server(self) or not _in_reach(p):
		return
	_set_open(not _open)
	if multiplayer.multiplayer_peer != null:
		_rpc_set_open.rpc(_open)
	if _open:
		roll_house_loot()
	if _open and QuestLog != null:
		QuestLog.note_event(&"storage_searched", {"at": global_position})


func _set_open(open: bool) -> void:
	if _open == open:
		return
	_open = open
	SaveGame.mark_dirty(self)
	_target = 1.0 if open else 0.0
	set_physics_process(true)
	# The shelves read _open; they idle until told it changed.
	_wake_storage()
	Sfx.play_at(&"ui_open" if open else &"ui_click", self, -10.0)
	if is_inside_tree() and NetUtil.is_server(self):
		_arm_auto_close()


## Server: doors left open shut themselves once nobody stands at the cabinet.
func _arm_auto_close() -> void:
	_close_gen += 1
	if _open:
		DoorLeaf.after(self, DoorLeaf.AUTO_CLOSE_SECONDS, _auto_close.bind(_close_gen))


func _auto_close(gen: int) -> void:
	if gen != _close_gen or not _open or not is_inside_tree() or not NetUtil.is_server(self):
		return
	if has_key_viewers() or DoorLeaf.anyone_near(get_tree(), global_position, DoorLeaf.USER_RADIUS, false):
		DoorLeaf.after(self, DoorLeaf.AUTO_CLOSE_RETRY, _auto_close.bind(gen))
		return
	_set_open(false)
	if multiplayer.multiplayer_peer != null:
		_rpc_set_open.rpc(_open)


@rpc("authority", "call_remote", "reliable")
func _rpc_set_open(open: bool) -> void:
	if not NetUtil.from_server(self):
		return
	_set_open(open)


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


func _normalize_model_scale() -> void:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return
	var aabb := _local_aabb(model)
	if aabb.size.length() > 20.0:
		model.scale *= 0.01


func _bind_doors() -> void:
	_doors.clear()
	_rest.clear()
	_signs.clear()
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return
	var nodes: Array[Node] = model.find_children("*", "Node3D", true, false)
	for node: Node in nodes:
		if not _is_door_name(String(node.name)):
			continue
		var door := node as Node3D
		_doors.append(door)
		_rest.append(door.basis)
		_signs.append(_hinge_sign(door))
	# Inside the carcass (the doors are shut here): the side the fronts keep out of.
	var inside := to_global(_local_aabb(model).get_center())
	for door: Node3D in _doors:
		_add_front(door, inside)


## E front riding [param door]: its handle edge (the hint) plus the rest of
## the leaf, out of its outer face only ([method DoorLeaf.furniture_of]).
func _add_front(door: Node3D, inside: Vector3) -> void:
	if door.get_node_or_null(^"Front") != null:
		return
	var boxes := DoorLeaf.furniture_of(door, inside)
	if boxes.is_empty():
		return
	var front := Interactable.new()
	front.name = "Front"
	front.display_name = storage_label
	front.verb = "Open"
	front.punch_on_interact = false
	front.max_distance = 2.8
	front.yields_to_storage = true
	front.prompt_provider = _prompt
	var col := CollisionShape3D.new()
	front.add_child(col)
	DoorLeaf.fit_local(col, boxes[0])
	DoorLeaf.fit_local(DoorLeaf.face_shape(front), boxes[1])
	door.add_child(front)
	front.interacted.connect(_on_interacted)


func _has_fronts() -> bool:
	for door: Node3D in _doors:
		if door.get_node_or_null(^"Front") != null:
			return true
	return false


func _is_door_name(node_name: String) -> bool:
	var key := node_name.to_lower().replace(".", "_")
	return key.contains("_001") or key.contains("_002")


func _hinge_sign(door: Node3D) -> float:
	var mi := door as MeshInstance3D
	if mi == null or mi.mesh == null:
		var found := door.find_child("*", true, false)
		mi = found as MeshInstance3D
	if mi == null or mi.mesh == null:
		return 1.0 if String(door.name).contains("001") else -1.0
	var aabb := mi.mesh.get_aabb()
	var min_x := aabb.position.x
	var max_x := aabb.position.x + aabb.size.x
	# Hinge sits on the edge closest to the node's origin.
	if absf(min_x) <= absf(max_x):
		return 1.0
	return -1.0


func _apply_pose() -> void:
	# Negative: the cabinetBig doors swing out toward the front this way.
	var angle := -deg_to_rad(OPEN_DEGREES) * _amount
	for i in _doors.size():
		_doors[i].basis = _rest[i] * Basis(Vector3.UP, angle * _signs[i])


func _model_aabb() -> AABB:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return AABB(Vector3(-0.8, 0.0, -0.3), Vector3(1.6, 2.4, 0.6))
	return _local_aabb(model)


func _local_aabb(root: Node3D) -> AABB:
	var aabb := AABB()
	var started := false
	var nodes: Array[Node] = []
	if root is MeshInstance3D:
		nodes.append(root)
	nodes.append_array(root.find_children("*", "MeshInstance3D", true, false))
	for node: Node in nodes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var piece := _xform_to(mi, self) * mi.mesh.get_aabb()
		if not started:
			aabb = piece
			started = true
		else:
			aabb = aabb.merge(piece)
	if not started:
		return AABB(Vector3(-0.8, 0.0, -0.3), Vector3(1.6, 2.4, 0.6))
	return aabb


func _xform_to(node: Node3D, ancestor: Node) -> Transform3D:
	var xform := node.transform
	var current: Node = node.get_parent()
	while current != null and current != ancestor:
		if current is Node3D:
			xform = (current as Node3D).transform * xform
		current = current.get_parent()
	return xform


func _ensure_collision(aabb: AABB) -> void:
	if has_node(^"Shape"):
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = aabb.size.max(Vector3(0.4, 0.6, 0.3))
	col.shape = box
	col.position = aabb.get_center()
	add_child(col)


func _fit_interact_shape(aabb: AABB) -> void:
	if interactable == null:
		return
	var shape_node := interactable.get_node_or_null(^"Shape") as CollisionShape3D
	if shape_node == null:
		shape_node = CollisionShape3D.new()
		shape_node.name = "Shape"
		interactable.add_child(shape_node)
	var box := shape_node.shape as BoxShape3D
	if box == null:
		box = BoxShape3D.new()
		shape_node.shape = box
	box.size = aabb.size + Vector3(0.2, 0.16, 0.24)
	shape_node.position = aabb.get_center()


func to_save_state() -> Dictionary:
	var data := super.to_save_state()
	data["open"] = _open
	return data


func apply_save_state(data: Variant) -> void:
	super.apply_save_state(data)
	if typeof(data) != TYPE_DICTIONARY:
		return
	_open = bool((data as Dictionary).get("open", false))
	_target = 1.0 if _open else 0.0
	_amount = _target
	_apply_pose()
	_wake_storage()
	if is_inside_tree() and NetUtil.is_server(self):
		_arm_auto_close()


## Server: the doors the inventory key opened ([method StorageContainer._key_open_for]).
var _key_opened := false


func _key_open_parts() -> bool:
	if _open:
		return false
	_key_opened = true
	_set_open(true)
	if multiplayer.multiplayer_peer != null:
		_rpc_set_open.rpc(_open)
	if QuestLog != null:
		QuestLog.note_event(&"storage_searched", {"at": global_position})
	return true


func _key_shut_parts() -> void:
	if _key_opened and _open:
		_set_open(false)
		if multiplayer.multiplayer_peer != null:
			_rpc_set_open.rpc(_open)
	_key_opened = false
