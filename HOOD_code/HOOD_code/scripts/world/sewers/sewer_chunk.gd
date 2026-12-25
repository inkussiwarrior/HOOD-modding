@tool
class_name SewerChunk
extends Node3D

## Root of a sewer chunk scene (scenes/world/sewers/). Each opening is a
## Marker3D in group `cb_connector` with a `Cap` child that seals it. The
## openings named in [member joined] meet another chunk: their Caps are
## hidden and out of physics. City Builder > Sewers keeps the list in step as
## pieces are placed and removed; edit it by hand in the inspector if needed.
## No processing: the caps are set once in _ready and on change.
##
## [method holds] answers "is this spot down in the sewers?" by the chunks'
## own collision boxes, not by height alone: Brookhatten has lower streets
## (about -3 and -4 m) that sit as deep as the top sewer floor.

## Every chunk in a running world joins this group ([method holds]).
const GROUP := &"sewer_chunk"
## [method holds] tests a point this far over the feet / floor spot, so a
## street lying right on top of a deeper chunk never counts as inside it.
const PROBE_LIFT := 1.0

## Connector names (e.g. "ConnN") whose opening is joined to a neighbour.
@export var joined: PackedStringArray = []:
	set(value):
		joined = value
		if is_inside_tree():
			apply_caps()


var _bounds := AABB()
var _bounds_ready := false


func _ready() -> void:
	if not Engine.is_editor_hint():
		add_to_group(GROUP)
	apply_caps()


## True when [param at] (a person's feet, a floor spot or socket) is down in
## a sewer chunk of [param tree]: below [constant JobsCatalog.UNDERGROUND_Y]
## and, lifted [constant PROBE_LIFT], inside a chunk's collision box. A
## street spot at any height is never in the sewers.
static func holds(at: Vector3, tree: SceneTree) -> bool:
	if tree == null or at == Vector3.ZERO or at.y >= JobsCatalog.UNDERGROUND_Y:
		return false
	var probe := at + Vector3.UP * PROBE_LIFT
	for node: Node in tree.get_nodes_in_group(GROUP):
		var chunk := node as SewerChunk
		if chunk != null and chunk.bounds().has_point(probe):
			return true
	return false


## World box around this chunk's static collision (floors, walls, ceilings,
## stairs; triggers and props aside). Chunks never move in a running game,
## so it is measured once.
func bounds() -> AABB:
	if _bounds_ready:
		return _bounds
	var box := AABB()
	var first := true
	for node: Node in find_children("*", "CollisionShape3D", true, false):
		var shape_node := node as CollisionShape3D
		if shape_node.shape == null or not shape_node.get_parent() is StaticBody3D:
			continue
		var mesh := shape_node.shape.get_debug_mesh()
		if mesh == null:
			continue
		var part := shape_node.global_transform * mesh.get_aabb()
		box = part if first else box.merge(part)
		first = false
	_bounds = box
	_bounds_ready = is_inside_tree()
	return box


func apply_caps() -> void:
	for child: Node in get_children():
		var cap := child.get_node_or_null(^"Cap") as Node3D
		if cap == null or not child.is_in_group(&"cb_connector"):
			continue
		var open := joined.has(String(child.name))
		cap.visible = not open
		cap.process_mode = Node.PROCESS_MODE_DISABLED if open else Node.PROCESS_MODE_INHERIT
