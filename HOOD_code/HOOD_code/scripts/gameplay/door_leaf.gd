class_name DoorLeaf
extends RefCounted

## Rules every opening leaf shares (room doors, fridges, cabinets, microwaves,
## car doors):
##
## - The E volume sits on the handle edge of the leaf, the edge away from the
##   hinge, and rides the leaf as it swings ([method knob_box], [method ride]).
##   The focus diamond is the middle of that volume, so the hint sits at the
##   knob too.
## - Furniture doors also take E on the rest of the leaf, and drawers on their
##   front panel; none of these reaches into the carcass or the tray, so a
##   look into open storage is never a door or drawer ([method face_box],
##   [method drawer_front]).
## - An opened door shuts itself after [constant AUTO_CLOSE_SECONDS], never on
##   someone standing in the way ([method anyone_near]).

## Seconds an opened door (room door or furniture door) stays open before it
## shuts itself. The one knob for every auto-closing door.
const AUTO_CLOSE_SECONDS := 6.0
## Someone was in the way: look again this much later.
const AUTO_CLOSE_RETRY := 1.0
## Furniture doors (fridges, cabinets) stay open while a player stands within
## this many metres (flat) of the piece: they are still using it.
const USER_RADIUS := 1.8

## Metres of leaf the E volume covers, in from the handle edge.
const KNOB_WIDTH := 0.4
## Metres tall. A shorter leaf is covered top to bottom.
const KNOB_HEIGHT := 0.9
## Handle height above the bottom of a tall leaf (a room door, a fridge).
const KNOB_RISE := 1.0
## Leaves at least this tall (metres) put the volume at [constant KNOB_RISE];
## shorter ones (cabinet doors, car doors) centre it on the leaf.
const TALL_LEAF := 1.4
## Metres added to each face, so the volume is aimable from both sides.
const KNOB_PAD := 0.08

## Room doors that take E on the whole leaf (SwingDoor `whole_leaf_e`,
## [method door_box]): metres the box stands out of each face. Only the faces
## grow, never the edges, so a switch or shelf beside the frame stays clear.
const LEAF_PAD := 0.04

## Furniture leaves (cabinet, wardrobe, fridge and microwave doors) take E on
## the whole leaf, not just the knob strip: a second shape after the knob
## ([method face_box]). Both stand this far (m) out of the leaf's outer face
## and stop at its inner face, so neither reaches into the carcass: a look
## into the open shelves beside or past an open door never lands on them.
const FACE_OUT := 0.08
## Node name of that second shape on the front's Interactable.
const FACE_SHAPE := &"Face"

## Drawer fronts (sideboards, kitchen drawers, the chest of drawers) take E on
## the front panel only ([method drawer_front]): from this far (m) in front of
## the panel...
const DRAWER_OUT := 0.01
## ...to this far behind it, short of the tray's own box (inset
## `TRAY_WALL` 0.04 m), so a look into the open tray is the storage's.
const DRAWER_IN := 0.03


## The handle-side box in the leaf's own space.
## [param box]: the leaf mesh's box in leaf space. [param hinge]: a point on
## the hinge line in leaf space (the origin for every door model in the game).
## [param up_axis]: the leaf-space axis the hinge turns about
## ([constant Vector3.AXIS_Y], or Z for Blender-space car doors).
## [param metres]: metres per leaf unit on each axis (the leaf's global scale).
static func knob_box(box: AABB, hinge: Vector3 = Vector3.ZERO,
		up_axis: int = Vector3.AXIS_Y, metres: Vector3 = Vector3.ONE) -> AABB:
	var axes := leaf_axes(box, up_axis, metres)
	var across := axes.x
	var up := axes.y
	var thick := axes.z
	var m := metres.abs().max(Vector3.ONE * 0.0001)
	var lo := box.position[across]
	var hi := box.end[across]
	var knob_hi := knob_on_high_side(box, hinge, across)
	var width := minf(box.size[across] * 0.5, KNOB_WIDTH / m[across])
	var height := minf(box.size[up], KNOB_HEIGHT / m[up])
	var mid := knob_rise(box, up, m)
	mid = clampf(mid, box.position[up] + height * 0.5, box.end[up] - height * 0.5)
	var pad := KNOB_PAD / m[thick]
	var pos := Vector3.ZERO
	var size := Vector3.ZERO
	pos[across] = hi - width if knob_hi else lo
	size[across] = width
	pos[up] = mid - height * 0.5
	size[up] = height
	pos[thick] = box.position[thick] - pad
	size[thick] = box.size[thick] + pad * 2.0
	return AABB(pos, size)


## A plain room door's whole leaf as an E box in leaf space: the leaf across
## and up exactly, [constant LEAF_PAD] out of both faces. Its middle (the
## hint) is the middle of the leaf.
static func door_box(box: AABB, up_axis: int = Vector3.AXIS_Y,
		metres: Vector3 = Vector3.ONE) -> AABB:
	var thick := leaf_axes(box, up_axis, metres).z
	var m := metres.abs().max(Vector3.ONE * 0.0001)
	var pad := LEAF_PAD / m[thick]
	var out := box
	out.position[thick] -= pad
	out.size[thick] += pad * 2.0
	return out


## The whole furniture leaf as an E box in leaf space: the leaf across and
## up, from its inner face to [constant FACE_OUT] out of its outer face.
## Nothing past its edges or its inner face: an open door's top edge and
## inner face stand right beside the shelves. [param outward]: leaf-space
## direction out of the furniture with the leaf shut (only its
## thickness-axis sign is read).
static func face_box(box: AABB, outward: Vector3, up_axis: int = Vector3.AXIS_Y,
		metres: Vector3 = Vector3.ONE) -> AABB:
	var thick := leaf_axes(box, up_axis, metres).z
	return _pad_out(box, thick, outward, metres.abs().max(Vector3.ONE * 0.0001))


## [method knob_box] for a furniture leaf: the same handle-edge strip, padded
## like [method face_box] (out of the outer face only).
static func furniture_knob(box: AABB, hinge: Vector3, outward: Vector3,
		up_axis: int = Vector3.AXIS_Y, metres: Vector3 = Vector3.ONE) -> AABB:
	var knob := knob_box(box, hinge, up_axis, metres)
	var thick := leaf_axes(box, up_axis, metres).z
	var m := metres.abs().max(Vector3.ONE * 0.0001)
	var face := _pad_out(box, thick, outward, m)
	knob.position[thick] = face.position[thick]
	knob.size[thick] = face.size[thick]
	return knob


## [param box] grown [constant FACE_OUT] on [param thick], on the side
## [param outward] points to.
static func _pad_out(box: AABB, thick: int, outward: Vector3, m: Vector3) -> AABB:
	var pad := FACE_OUT / m[thick]
	var out := box
	if outward[thick] < 0.0:
		out.position[thick] -= pad
	out.size[thick] += pad
	return out


## `[knob, face]` E boxes for a furniture leaf that turns about its own
## origin ([method knob_of]), padded out of the side away from
## [param inside] (a global point inside the carcass; call with the leaf
## shut). Empty when the leaf has no mesh.
static func furniture_of(leaf: Node3D, inside: Vector3, up_axis: int = Vector3.AXIS_Y) -> Array[AABB]:
	var box := leaf_box(leaf)
	if not box.has_volume():
		return []
	var metres := leaf.global_basis.get_scale() if leaf.is_inside_tree() else Vector3.ONE
	var local := leaf.global_transform.affine_inverse() * inside if leaf.is_inside_tree() else inside
	var outward := box.get_center() - local
	return [furniture_knob(box, Vector3.ZERO, outward, up_axis, metres),
		face_box(box, outward, up_axis, metres)]


## The [constant FACE_SHAPE] shape under [param area] (made on first call).
## Sits after the knob shape, so the hint diamond stays on the knob
## ([method Interactable.marker_point] reads the first shape).
static func face_shape(area: Node) -> CollisionShape3D:
	var col := area.get_node_or_null(NodePath(String(FACE_SHAPE))) as CollisionShape3D
	if col == null:
		col = CollisionShape3D.new()
		col.name = FACE_SHAPE
		area.add_child(col)
	return col


## A drawer's E box in its own space: the front panel ([param box]'s face
## [param outward] points to) across and up, from [constant DRAWER_IN] behind
## that face to [constant DRAWER_OUT] in front of it. It stops short of the
## tray: with the drawer out, a look into the tray is the storage's, and the
## panel (where the handle is) still shuts it.
static func drawer_front(box: AABB, outward: Vector3, metres: Vector3 = Vector3.ONE) -> AABB:
	var axis := axis_index(outward)
	var m := absf(metres[axis]) if absf(metres[axis]) > 0.0001 else 1.0
	var out := box
	if outward[axis] >= 0.0:
		out.position[axis] = box.end[axis] - DRAWER_IN / m
	else:
		out.position[axis] = box.position[axis] - DRAWER_OUT / m
	out.size[axis] = (DRAWER_IN + DRAWER_OUT) / m
	return out


## The leaf box's axes as (across, up, thick): up is [param up_axis], across
## the wider of the other two in metres, thick the last.
static func leaf_axes(box: AABB, up_axis: int = Vector3.AXIS_Y,
		metres: Vector3 = Vector3.ONE) -> Vector3i:
	var up := clampi(up_axis, 0, 2)
	var side_a := (up + 1) % 3
	var side_b := (up + 2) % 3
	var across := side_a if box.size[side_a] * absf(metres[side_a]) \
		>= box.size[side_b] * absf(metres[side_b]) else side_b
	return Vector3i(across, up, 3 - up - across)


## True when the handle edge is the box's high end on [param across] (the end
## farther from [param hinge]).
static func knob_on_high_side(box: AABB, hinge: Vector3, across: int) -> bool:
	return absf(box.end[across] - hinge[across]) >= absf(box.position[across] - hinge[across])


## Handle height on [param up] in leaf units: [constant KNOB_RISE] up a tall
## leaf, the middle of a short one.
static func knob_rise(box: AABB, up: int, metres: Vector3 = Vector3.ONE) -> float:
	var m := absf(metres[up]) if absf(metres[up]) > 0.0001 else 1.0
	if box.size[up] * m >= TALL_LEAF:
		return box.position[up] + KNOB_RISE / m
	return box.position[up] + box.size[up] * 0.5


## [method knob_box] for a leaf node that turns about its own origin (every
## Blender door here: the origin is the hinge): its mesh box in its own space,
## in metres from its global scale. Empty when the leaf has no mesh.
static func knob_of(leaf: Node3D, up_axis: int = Vector3.AXIS_Y) -> AABB:
	var box := leaf_box(leaf)
	if not box.has_volume():
		return AABB()
	var metres := leaf.global_basis.get_scale() if leaf.is_inside_tree() else Vector3.ONE
	return knob_box(box, Vector3.ZERO, up_axis, metres)


## [param leaf]'s mesh box in its own space (its first mesh), or an empty box.
static func leaf_box(leaf: Node3D) -> AABB:
	if leaf == null:
		return AABB()
	var mesh := leaf as MeshInstance3D
	if mesh == null:
		for node: Node in leaf.find_children("*", "MeshInstance3D", true, false):
			mesh = node as MeshInstance3D
			break
	if mesh == null or mesh.mesh == null:
		return AABB()
	var in_leaf := Transform3D.IDENTITY
	if mesh != leaf:
		var walk: Node = mesh
		while walk != null and walk != leaf:
			if walk is Node3D:
				in_leaf = (walk as Node3D).transform * in_leaf
			walk = walk.get_parent()
	return in_leaf * mesh.mesh.get_aabb()


## Index of the largest component of [param axis] (a hinge axis).
static func axis_index(axis: Vector3) -> int:
	var a := axis.abs()
	if a.x >= a.y and a.x >= a.z:
		return Vector3.AXIS_X
	return Vector3.AXIS_Y if a.y >= a.z else Vector3.AXIS_Z


## [param col] is a child of an Interactable that rides on the leaf itself:
## size and place it once, in leaf units.
static func fit_local(col: CollisionShape3D, knob: AABB) -> void:
	if col == null:
		return
	var shape := BoxShape3D.new()
	shape.size = knob.size
	col.shape = shape
	col.position = knob.get_center()


## [param col] belongs to an Interactable that does not move with the leaf (a
## door node, a fridge body): size it once in metres, then [method ride].
static func fit(col: CollisionShape3D, leaf: Node3D, knob: AABB) -> void:
	if col == null or leaf == null:
		return
	var shape := BoxShape3D.new()
	var scale := leaf.global_basis.get_scale().abs() if leaf.is_inside_tree() else Vector3.ONE
	shape.size = knob.size * scale
	col.shape = shape
	ride(col, leaf, knob)


## Puts [param col] on the leaf's handle edge where the leaf is now. Call it
## whenever the leaf moves (each animation tick).
static func ride(col: CollisionShape3D, leaf: Node3D, knob: AABB) -> void:
	if col == null or leaf == null or not col.is_inside_tree() or not leaf.is_inside_tree():
		return
	var xf := leaf.global_transform
	col.global_transform = Transform3D(xf.basis.orthonormalized(), xf * knob.get_center())


## Server: a player (or, with [param npcs], an NPC) stands within
## [param radius] metres (flat) of [param at] and about level with it.
static func anyone_near(tree: SceneTree, at: Vector3, radius: float, npcs: bool = true) -> bool:
	if tree == null:
		return false
	var groups: Array[StringName] = [&"player"]
	if npcs:
		groups.append(&"npc")
	var r2 := radius * radius
	for group: StringName in groups:
		for node: Node in tree.get_nodes_in_group(group):
			var body := node as Node3D
			if body == null or not body.is_inside_tree():
				continue
			var p := body.global_position
			if absf(p.y - at.y) > 2.2:
				continue
			if Vector2(p.x - at.x, p.z - at.z).length_squared() < r2:
				return true
	return false


## Server: calls [param callback] after [param seconds] of physics time.
static func after(node: Node, seconds: float, callback: Callable) -> void:
	if node == null or not node.is_inside_tree():
		return
	node.get_tree().create_timer(seconds, false, true).timeout.connect(callback)
