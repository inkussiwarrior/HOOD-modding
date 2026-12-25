class_name StorageFurniture
extends StorageContainer

## Kitchen cabinets, wall cabinets and sideboards with working doors and
## drawers. Every model mesh named `*_001`, `*_002`... is a moving part with
## its own E front that rides on it ("Open Door" / "Open Drawer"):
##
## - Thin parts (a door panel) swing [constant DOOR_DEGREES] around their mesh
##   origin, which is the hinge in the Blender file, always outward.
## - Deep parts (a tray deeper than [constant DRAWER_DEPTH] along [member front])
##   slide out toward [member front] and carry their own [StorageVolume].
##
## A door's E front covers its handle edge, away from the hinge ([DoorLeaf]),
## and a door shuts itself [constant DoorLeaf.AUTO_CLOSE_SECONDS] after it
## opens once nobody stands at the piece. Drawers keep the whole tray front
## and stay out until pushed back.
##
## The space behind the doors is authored as `StorageVolume` children in the
## scene (orange boxes, resize them freely). Each volume opens with the doors
## listed in its `parts` metadata (mesh name suffixes like "001"); an empty
## list means always open (an open shelf); no metadata means any door.

const DOOR_DEGREES := 100.0
const ANIM_SECONDS := 0.35
## Drawers slide out this share of their depth.
const DRAWER_RATIO := 0.72
## Parts deeper than this along [member front] slide; thinner ones swing.
const DRAWER_DEPTH := 0.15
## Wall / floor allowance inside a tray mesh.
const TRAY_WALL := 0.04
const TRAY_FLOOR := 0.03
const PropMesh := preload("res://scripts/props/prop_finish.gd")
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

@export var model_scene: PackedScene
## Direction the doors and drawer fronts face, in this node's space.
@export var front := Vector3(0.0, 0.0, 1.0)
## A [WaterTap] over the top (the sink): E drinks like a water cooler, or
## refills a held water can that is not full ("Refill Jerrycan").
@export var water_tap := false

var _parts: Array[Node3D] = []
var _suffixes: PackedStringArray = []
var _is_drawer: Array[bool] = []
var _rest: Array[Transform3D] = []
## Doors: +1 / -1 so the panel swings toward the front.
var _swing: Array[float] = []
## Drawers: fully-open offset in the part's parent space.
var _slide: Array[Vector3] = []
## Doors: hinge point in the part's own space (outer back edge of the panel).
var _hinge: Array[Vector3] = []
var _amounts: Array[float] = []
var _open: Array[bool] = []
var _saved_parts: Array = []
## Server, per part: bumped on every open / shut so an older auto-close drops.
var _close_gen: Array[int] = []


func _ready() -> void:
	physical = true
	super._ready()
	if interactable != null:
		# Doors and drawers have their own fronts; the body volume only blocks them.
		interactable.punch_on_interact = false
		interactable.enabled = false
		interactable.collision_layer = 0
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_ask_parts.call_deferred()


func _build_visuals() -> void:
	_mount_model()
	PropMesh.flatten(self)
	var aabb := _model_aabb()
	_ensure_collision(aabb)
	if water_tap:
		_add_tap(aabb)
	_bind_parts()
	_gate_volumes()
	_apply_pose()
	set_physics_process(not _parts.is_empty())


func _physics_process(delta: float) -> void:
	var moved := false
	for i in _parts.size():
		var target := 1.0 if _open[i] else 0.0
		if is_equal_approx(_amounts[i], target):
			continue
		_amounts[i] = move_toward(_amounts[i], target, delta / ANIM_SECONDS)
		moved = true
	if moved:
		_apply_pose()
	else:
		# Every part at rest: idle until an open state changes.
		set_physics_process(false)


func part_count() -> int:
	return _parts.size()


func is_part_open(index: int) -> bool:
	return index >= 0 and index < _open.size() and _open[index]


func is_part_drawer(index: int) -> bool:
	return index >= 0 and index < _is_drawer.size() and _is_drawer[index]


## True while any of [param indices] is open (all parts when empty).
func _any_open(indices: Array) -> bool:
	if indices.is_empty():
		return _open.has(true)
	for i: int in indices:
		if is_part_open(i):
			return true
	return false


func _on_interacted(_player: Node) -> void:
	pass


func _on_part_interacted(player: Node, index: int) -> void:
	var p := player as Player
	if p == null or not NetUtil.is_server(self) or not _in_reach(p):
		return
	if index < 0 or index >= _open.size():
		return
	var open := not _open[index]
	if multiplayer.multiplayer_peer == null:
		_set_part(index, open)
	else:
		_rpc_part.rpc(index, open)
	if open:
		roll_house_loot()
		if QuestLog != null:
			QuestLog.note_event(&"storage_searched", {"at": global_position})


## Server or tests: open or shut part [param index] for everyone.
func server_set_part(index: int, open: bool) -> void:
	if not NetUtil.is_server(self) or index < 0 or index >= _open.size():
		return
	if multiplayer.multiplayer_peer == null:
		_set_part(index, open)
	else:
		_rpc_part.rpc(index, open)
	if open:
		roll_house_loot()


func _set_part(index: int, open: bool) -> void:
	if index < 0 or index >= _open.size() or _open[index] == open:
		return
	_open[index] = open
	SaveGame.mark_dirty(self)
	set_physics_process(true)
	Sfx.play_at(&"ui_open" if open else &"ui_click", self, -12.0, 1.1 if open else 0.9)
	if is_inside_tree() and NetUtil.is_server(self):
		_arm_auto_close(index)


## Server: a door left open shuts itself once nobody stands at the piece.
## Drawers stay where they were left.
func _arm_auto_close(index: int) -> void:
	if index >= _close_gen.size():
		_close_gen.resize(_parts.size())
	_close_gen[index] += 1
	if _open[index] and not _is_drawer[index]:
		DoorLeaf.after(self, DoorLeaf.AUTO_CLOSE_SECONDS,
			_auto_close.bind(index, _close_gen[index]))


func _auto_close(index: int, gen: int) -> void:
	if index >= _close_gen.size() or gen != _close_gen[index] or not is_part_open(index) \
			or not is_inside_tree() or not NetUtil.is_server(self):
		return
	if has_key_viewers() or DoorLeaf.anyone_near(get_tree(), global_position, DoorLeaf.USER_RADIUS, false):
		DoorLeaf.after(self, DoorLeaf.AUTO_CLOSE_RETRY, _auto_close.bind(index, gen))
		return
	server_set_part(index, false)


@rpc("authority", "call_local", "reliable")
func _rpc_part(index: int, open: bool) -> void:
	_set_part(index, open)


func _ask_parts() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_request_parts.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_parts() -> void:
	if NetUtil.is_server(self):
		_rpc_parts.rpc_id(multiplayer.get_remote_sender_id(), _open.duplicate())


@rpc("authority", "call_remote", "reliable")
func _rpc_parts(states: Array) -> void:
	_load_part_states(states)


func _load_part_states(states: Array) -> void:
	for i in mini(states.size(), _open.size()):
		_open[i] = bool(states[i])
		_amounts[i] = 1.0 if _open[i] else 0.0
		if _open[i] and is_inside_tree() and NetUtil.is_server(self):
			_arm_auto_close(i)
	_apply_pose()


func _part_prompt(_player: Node, index: int) -> String:
	var noun := Loc.text("Drawer", &"furniture part") if is_part_drawer(index) else "Door"
	return Loc.verb_object("Close" if is_part_open(index) else "Open", noun)


# --------------------------------------------------------------------------
# Water tap
# --------------------------------------------------------------------------

## [WaterTap] over the top of the model, inset so it never reaches a wall
## behind: "Drink from Sink" like a water cooler, or "Refill Jerrycan" while
## the player holds out a can that is not full. The doors keep their fronts.
func _add_tap(aabb: AABB) -> void:
	if has_node(^"Tap"):
		return
	var tap := WaterTap.new()
	tap.name = "Tap"
	tap.display_name = "Sink"
	tap.max_distance = 2.6
	# The cabinet stays put (its doors and stored goods ride on it).
	tap.punch_on_sip = false
	tap.sip_toast = "You drink from the tap."
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(aabb.size.x * 0.8, 0.3, aabb.size.z * 0.8)
	col.shape = box
	col.position = Vector3(aabb.get_center().x, aabb.end.y + 0.1, aabb.get_center().z)
	tap.add_child(col)
	add_child(tap)


# --------------------------------------------------------------------------
# Parts
# --------------------------------------------------------------------------

func _bind_parts() -> void:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return
	var dir := front.normalized() if front.length_squared() > 0.0001 else Vector3.BACK
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var suffix := _part_suffix(String(mi.name))
		if suffix == "" or mi.mesh == null:
			continue
		var to_self := _xform_to(mi, self)
		var box := to_self * mi.mesh.get_aabb()
		var depth := absf(box.size.x * dir.x) + absf(box.size.y * dir.y) + absf(box.size.z * dir.z)
		var drawer := depth > DRAWER_DEPTH
		var i := _parts.size()
		# Swung and slid in physics ticks: drawn interpolated (see PhysicsUtil).
		PhysicsUtil.interpolate(mi)
		_parts.append(mi)
		_suffixes.append(suffix)
		_is_drawer.append(drawer)
		_rest.append(mi.transform)
		var parent_basis := _xform_to(mi.get_parent() as Node3D, self).basis \
			if mi.get_parent() is Node3D else Basis.IDENTITY
		_slide.append(parent_basis.inverse() * (dir * depth * DRAWER_RATIO) if drawer else Vector3.ZERO)
		_hinge.append(Vector3.ZERO if drawer else _hinge_point(mi, dir))
		_swing.append(1.0 if drawer else _swing_sign(mi, dir, _hinge[i]))
		var open := i < _saved_parts.size() and bool(_saved_parts[i])
		_open.append(open)
		_amounts.append(1.0 if open else 0.0)
		_add_front(mi, i)
		if drawer:
			_add_tray(mi, i)


## "cabinetHigh_001" / "sideboard.002" -> "001"; "" for the body.
func _part_suffix(node_name: String) -> String:
	var key := node_name.replace(".", "_")
	var cut := key.rfind("_")
	if cut < 0:
		return ""
	var tail := key.substr(cut + 1)
	return tail if tail.length() == 3 and tail.is_valid_int() else ""


## +1 or -1: whichever way around the hinge moves the panel toward [param dir].
func _swing_sign(door: MeshInstance3D, dir: Vector3, hinge: Vector3) -> float:
	var parent_xf := _xform_to(door.get_parent() as Node3D, self) \
		if door.get_parent() is Node3D else Transform3D.IDENTITY
	var center := door.mesh.get_aabb().get_center()
	var rest := door.transform
	var before := parent_xf * (rest * center)
	var turned := _door_pose(rest, hinge, 0.3)
	var after := parent_xf * (turned * center)
	return 1.0 if (after - before).dot(dir) >= 0.0 else -1.0


## Where a door turns, in its own space: the panel's back face, on the side
## edge nearest the mesh origin (the Blender hinge side). Some kit doors keep
## their origin a little inside the cabinet, which would drag the panel
## through the side wall.
func _hinge_point(door: MeshInstance3D, dir: Vector3) -> Vector3:
	var parent_basis := _xform_to(door.get_parent() as Node3D, self).basis \
		if door.get_parent() is Node3D else Basis.IDENTITY
	var out := ((parent_basis * door.transform.basis).inverse() * dir)
	out.y = 0.0
	out = out.normalized() if out.length_squared() > 0.0001 else Vector3.BACK
	var side := Vector3.UP.cross(out).normalized()
	var box := door.mesh.get_aabb()
	var lo_side := INF
	var hi_side := -INF
	var back := INF
	for i in 8:
		var corner := box.get_endpoint(i)
		lo_side = minf(lo_side, corner.dot(side))
		hi_side = maxf(hi_side, corner.dot(side))
		back = minf(back, corner.dot(out))
	var edge := lo_side if absf(lo_side) <= absf(hi_side) else hi_side
	return side * edge + out * back


## [param rest] turned [param angle] around the vertical line through [param hinge].
func _door_pose(rest: Transform3D, hinge: Vector3, angle: float) -> Transform3D:
	var turn := Basis(Vector3.UP, angle)
	return Transform3D(rest.basis * turn, rest.origin + rest.basis * (hinge - turn * hinge))


## E front riding on the part, never reaching into the carcass or the tray
## ([DoorLeaf]): a drawer's front panel ([method DoorLeaf.drawer_front]); a
## door's handle edge (the side away from its hinge, where the hint sits)
## plus the rest of the leaf ([method DoorLeaf.face_box]).
func _add_front(part: MeshInstance3D, index: int) -> void:
	if part.get_node_or_null(^"Front") != null:
		return
	var box := part.mesh.get_aabb()
	var front_area := Interactable.new()
	front_area.name = "Front"
	front_area.display_name = storage_label
	front_area.verb = "Open"
	front_area.punch_on_interact = false
	front_area.sound_on_interact = &""
	front_area.max_distance = 2.6
	front_area.interact_priority = 1
	front_area.yields_to_storage = true
	front_area.prompt_provider = _part_prompt.bind(index)
	# Out of the piece, in the part's own space (parts are at rest here).
	var dir := front.normalized() if front.length_squared() > 0.0001 else Vector3.BACK
	var outward := _xform_to(part, self).basis.inverse() * dir
	var metres := part.global_basis.get_scale() if part.is_inside_tree() else Vector3.ONE
	var col := CollisionShape3D.new()
	front_area.add_child(col)
	if is_part_drawer(index):
		DoorLeaf.fit_local(col, DoorLeaf.drawer_front(box, outward, metres))
	else:
		DoorLeaf.fit_local(col, DoorLeaf.furniture_knob(box, _hinge[index], outward, Vector3.AXIS_Y, metres))
		DoorLeaf.fit_local(DoorLeaf.face_shape(front_area),
			DoorLeaf.face_box(box, outward, Vector3.AXIS_Y, metres))
	part.add_child(front_area)
	front_area.interacted.connect(_on_part_interacted.bind(index))


## A drawer's own [StorageVolume], so whatever sits in it slides with it.
func _add_tray(part: MeshInstance3D, index: int) -> void:
	if part.get_node_or_null(^"TrayStorage") != null:
		return
	var box := part.mesh.get_aabb()
	var volume := StorageVolume.new()
	volume.name = "TrayStorage"
	volume.size = Vector3(
		maxf(box.size.x - TRAY_WALL * 2.0, 0.1),
		maxf(box.size.y - TRAY_FLOOR, 0.06),
		maxf(box.size.z - TRAY_WALL * 2.0, 0.1))
	volume.open_faces = StorageVolume.Face.TOP
	volume.entry_margin = 0.12
	volume.position = box.get_center() + Vector3.UP * TRAY_FLOOR * 0.5
	volume.open_check = is_part_open.bind(index)
	# Jerry cans, kits and boxes go on shelves and in cabinets instead.
	volume.drawer = true
	part.add_child(volume)


## Authored volumes open with the doors named in their `parts` metadata.
func _gate_volumes() -> void:
	for child: Node in get_children():
		var volume := child as StorageVolume
		if volume == null:
			continue
		if not volume.has_meta(&"parts"):
			volume.open_check = _any_open.bind([]) if not _parts.is_empty() else Callable()
			continue
		var indices: Array = []
		for suffix: String in PackedStringArray(volume.get_meta(&"parts")):
			var at := _suffixes.find(suffix)
			if at >= 0:
				indices.append(at)
		if indices.is_empty():
			volume.open_check = Callable()
		else:
			volume.open_check = _any_open.bind(indices)


func _apply_pose() -> void:
	for i in _parts.size():
		var xf := _rest[i]
		var amount := _amounts[i]
		if amount > 0.0001:
			if _is_drawer[i]:
				xf.origin += _slide[i] * amount
			else:
				xf = _door_pose(xf, _hinge[i], deg_to_rad(DOOR_DEGREES) * amount * _swing[i])
		_parts[i].transform = xf
	# Stowed props ride the parts: their volumes must see this move now.
	_wake_storage()


# --------------------------------------------------------------------------
# Save / reset
# --------------------------------------------------------------------------

func to_save_state() -> Dictionary:
	var data := super.to_save_state()
	data["parts"] = _open.duplicate()
	if ORIGIN_MOVES.has(refund_item_id):
		data[ORIGIN_KEY] = 1
	return data


## Hot Fixes 0.14.23: pieces whose scene root moved to the bottom centre of
## the model (the build ghost's attach point, as the kitchen cabinet has it):
## item id -> where the new root sits in the old root's space. The sink
## cabinet's root was the back edge of its model, 5 cm under it, so its ghost
## hung off the aim point and its footprint reached half a metre behind it.
## Map instances were moved with the scene; saved poses from before carry no
## [constant ORIGIN_KEY] and are shifted on load, so nothing moves.
const ORIGIN_MOVES := {&"cabinet_sink": Vector3(0.5076, 0.05, 0.0)}
## In a save row's state: the pose is of the centred root.
const ORIGIN_KEY := "origin_v"


## Load: a placed [param item_id]'s saved root pose, moved onto the centred
## root when the row ([param state]) predates it ([constant ORIGIN_MOVES]).
static func restored_xform(item_id: StringName, xform: Transform3D, state: Variant) -> Transform3D:
	if not ORIGIN_MOVES.has(item_id):
		return xform
	if state is Dictionary and int((state as Dictionary).get(ORIGIN_KEY, 0)) >= 1:
		return xform
	return xform.translated_local(ORIGIN_MOVES[item_id])


## Load: a map piece's moved pose saved before 0.14.23 (no format mark on
## the row, [method WorldRuntime.moved_scene_prop_rows]), onto the centred root.
static func restored_scene_xform(node: Node, xform: Transform3D) -> Transform3D:
	var piece := node as StorageFurniture
	if piece == null or not ORIGIN_MOVES.has(piece.refund_item_id):
		return xform
	return xform.translated_local(ORIGIN_MOVES[piece.refund_item_id])


func apply_save_state(data: Variant) -> void:
	super.apply_save_state(data)
	if typeof(data) != TYPE_DICTIONARY:
		return
	var parts: Variant = (data as Dictionary).get("parts", [])
	if typeof(parts) != TYPE_ARRAY:
		return
	_saved_parts = (parts as Array).duplicate()
	if not _parts.is_empty():
		_load_part_states(_saved_parts)


func reset_for_new_game() -> void:
	super.reset_for_new_game()
	for i in _open.size():
		_open[i] = false
		_amounts[i] = 0.0
	_apply_pose()


# --------------------------------------------------------------------------
# Model
# --------------------------------------------------------------------------

func _mount_model() -> void:
	if has_node(^"Model") or model_scene == null:
		return
	var model := model_scene.instantiate() as Node3D
	if model == null:
		return
	model.name = "Model"
	add_child(model)


func _model_aabb() -> AABB:
	var model := get_node_or_null(^"Model") as Node3D
	var aabb := AABB()
	var started := false
	if model == null:
		return AABB(Vector3(-0.5, 0.0, -0.3), Vector3(1.0, 0.9, 0.6))
	var nodes: Array[Node] = [model]
	nodes.append_array(model.find_children("*", "MeshInstance3D", true, false))
	for node: Node in nodes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or _part_suffix(String(mi.name)) != "":
			continue
		var piece := _xform_to(mi, self) * mi.mesh.get_aabb()
		aabb = piece if not started else aabb.merge(piece)
		started = true
	if not started:
		return AABB(Vector3(-0.5, 0.0, -0.3), Vector3(1.0, 0.9, 0.6))
	return aabb


func _xform_to(node: Node3D, ancestor: Node) -> Transform3D:
	var xform := node.transform
	var current: Node = node.get_parent()
	while current != null and current != ancestor:
		if current is Node3D:
			xform = (current as Node3D).transform * xform
		current = current.get_parent()
	return xform


## The body's box (doors and drawers excluded). Authored `Shape` wins.
func _ensure_collision(aabb: AABB) -> void:
	if has_node(^"Shape"):
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = aabb.size.max(Vector3(0.3, 0.3, 0.3))
	col.shape = box
	col.position = aabb.get_center()
	add_child(col)


## Server: parts the inventory key opened ([method StorageContainer._key_open_for]).
var _key_parts: Array[int] = []


## Every shut door and drawer opens, so the window shows all the sockets.
func _key_open_parts() -> bool:
	var opened := false
	for i in _open.size():
		if _open[i]:
			continue
		server_set_part(i, true)
		if not _key_parts.has(i):
			_key_parts.append(i)
		opened = true
	if opened and QuestLog != null:
		QuestLog.note_event(&"storage_searched", {"at": global_position})
	return opened


func _key_shut_parts() -> void:
	for i: int in _key_parts:
		if is_part_open(i):
			server_set_part(i, false)
	_key_parts.clear()
