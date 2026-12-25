@tool
class_name WorldBlock
extends StaticBody3D

## A box of level geometry: mesh, collision and PSX material in one node.
##
## This is the level-building primitive. Drop a Block into a scene, set its
## size / tint / texture and move it around - it updates live in the editor.
## Replace any of them later with your own modelled geometry.

@export var size: Vector3 = Vector3(2.0, 2.0, 2.0):
	set(value):
		size = value.max(Vector3.ONE * 0.02)
		_rebuild()
@export var tint: Color = Color(0.55, 0.56, 0.58):
	set(value):
		tint = value
		_rebuild()
@export var texture_kind: RetroStyle.TextureKind = RetroStyle.TextureKind.CONCRETE:
	set(value):
		texture_kind = value
		_rebuild()
## Texture repeats per metre. Keeps tiling consistent across differently sized blocks.
@export var tiles_per_metre: float = 0.5:
	set(value):
		tiles_per_metre = maxf(value, 0.01)
		_rebuild()
@export var cast_shadows: bool = true:
	set(value):
		cast_shadows = value
		_rebuild()
## Turn off for purely decorative blocks the player should walk through.
@export var solid: bool = true:
	set(value):
		solid = value
		_rebuild()

## Affine texture mapping warps in proportion to how much depth a single
## triangle spans, so a 60 m floor made of two triangles swims horribly. Cutting
## big blocks into roughly metre-sized quads is how the era actually solved it.
const METRES_PER_SEGMENT := 1.25
const MAX_SEGMENTS := 12

var _mesh: MeshInstance3D
var _shape: CollisionShape3D


func _ready() -> void:
	collision_layer = 1
	collision_mask = 0
	_rebuild()


func _rebuild() -> void:
	if not is_inside_tree():
		return
	_ensure_children()

	var box := _mesh.mesh as BoxMesh
	box.size = size
	box.subdivide_width = _segments(size.x)
	box.subdivide_height = _segments(size.y)
	box.subdivide_depth = _segments(size.z)
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var tiling := Vector2(maxf(size.x, size.z), maxf(size.y, size.z)) * tiles_per_metre
	_mesh.material_override = RetroStyle.material(tint, texture_kind, tiling)

	var col := _shape.shape as BoxShape3D
	col.size = size
	_shape.disabled = not solid


static func _segments(extent: float) -> int:
	return clampi(int(extent / METRES_PER_SEGMENT) - 1, 0, MAX_SEGMENTS)


func _ensure_children() -> void:
	if _mesh == null:
		_mesh = get_node_or_null(^"Mesh") as MeshInstance3D
	if _mesh == null:
		_mesh = MeshInstance3D.new()
		_mesh.name = "Mesh"
		_mesh.mesh = BoxMesh.new()
		add_child(_mesh)
	elif _mesh.mesh == null:
		_mesh.mesh = BoxMesh.new()

	if _shape == null:
		_shape = get_node_or_null(^"Shape") as CollisionShape3D
	if _shape == null:
		_shape = CollisionShape3D.new()
		_shape.name = "Shape"
		_shape.shape = BoxShape3D.new()
		add_child(_shape)
	elif _shape.shape == null:
		_shape.shape = BoxShape3D.new()
