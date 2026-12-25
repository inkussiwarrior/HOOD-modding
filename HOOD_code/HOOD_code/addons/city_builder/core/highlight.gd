@tool
class_name CBHighlight
extends Node3D

## Editor-only helper geometry for the City Builder: snap highlight, hover box,
## grid patch, chain ends, plus the parent of ghost previews. Added as an
## INTERNAL child of the edited scene root with no owner, so it is never saved,
## never shown in the Scene dock and never picked ([CBPickIndex] skips it).
##
## Each named layer is one MeshInstance3D holding an [ImmediateMesh] of line
## segments drawn on top of the scene.

const NAME := "_CityBuilderHelpers"

const SNAP_COLOR := Color(1.0, 0.85, 0.1)
const HOVER_COLOR := Color(1.0, 0.3, 0.2)
const END_COLOR := Color(0.2, 0.9, 1.0)
const GRID_COLOR := Color(1.0, 1.0, 1.0, 0.35)
const GHOST_OK := Color(0.2, 1.0, 0.35, 0.35)
const GHOST_BAD := Color(1.0, 0.15, 0.1, 0.45)

static var _line_mats := {}
static var _tint_mats := {}

var _layers := {}
## Parent for ghost previews (not saved, not picked).
var ghosts: Node3D


func _init() -> void:
	name = NAME
	top_level = true
	ghosts = Node3D.new()
	ghosts.name = "Ghosts"
	add_child(ghosts)


## Replaces a layer's lines (pairs of points). Empty clears it.
func set_lines(layer: StringName, segments: PackedVector3Array, color: Color) -> void:
	var mi: MeshInstance3D = _layers.get(layer)
	if mi == null:
		if segments.size() < 2:
			return
		mi = MeshInstance3D.new()
		mi.name = String(layer)
		mi.mesh = ImmediateMesh.new()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = _line_mat()
		add_child(mi)
		_layers[layer] = mi
	var im := mi.mesh as ImmediateMesh
	im.clear_surfaces()
	if segments.size() < 2:
		mi.visible = false
		return
	mi.visible = true
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	im.surface_set_color(color)
	for i in segments.size() - segments.size() % 2:
		im.surface_add_vertex(segments[i])
	im.surface_end()


func clear(layer: StringName) -> void:
	set_lines(layer, PackedVector3Array(), Color.WHITE)


func clear_all() -> void:
	for layer: StringName in _layers:
		clear(layer)


static func _line_mat() -> StandardMaterial3D:
	if _line_mats.has(0):
		return _line_mats[0]
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.render_priority = 100
	_line_mats[0] = mat
	return mat


## Overlays every mesh under [param node] with a see-through colour (ghosts).
static func tint(node: Node, color: Color) -> void:
	var key := color.to_rgba32()
	var mat: StandardMaterial3D = _tint_mats.get(key)
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = color
		mat.render_priority = 50
		_tint_mats[key] = mat
	for gi: Node in node.find_children("*", "GeometryInstance3D", true, false):
		(gi as GeometryInstance3D).material_overlay = mat
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).material_overlay = mat


# --- segment builders -------------------------------------------------------

## The 12 edges of [param box] under [param xform].
static func box_lines(xform: Transform3D, box: AABB) -> PackedVector3Array:
	var c: Array[Vector3] = []
	for i in 8:
		c.append(xform * box.get_endpoint(i))
	var out := PackedVector3Array()
	for pair: Vector2i in [Vector2i(0, 1), Vector2i(2, 3), Vector2i(4, 5), Vector2i(6, 7),
			Vector2i(0, 2), Vector2i(1, 3), Vector2i(4, 6), Vector2i(5, 7),
			Vector2i(0, 4), Vector2i(1, 5), Vector2i(2, 6), Vector2i(3, 7)]:
		out.append(c[pair.x])
		out.append(c[pair.y])
	return out


static func cross_lines(p: Vector3, s := 0.4) -> PackedVector3Array:
	return PackedVector3Array([
		p - Vector3(s, 0, 0), p + Vector3(s, 0, 0),
		p - Vector3(0, 0, s), p + Vector3(0, 0, s),
		p, p + Vector3(0, s * 2.0, 0),
	])


## A connector marker: a cross plus an arrow along its outward -Z.
static func connector_lines(xform: Transform3D, s := 0.6) -> PackedVector3Array:
	var out := cross_lines(xform.origin, s * 0.5)
	var fwd := -xform.basis.z.normalized() * s * 2.0
	var side := xform.basis.x.normalized() * s * 0.4
	var tip := xform.origin + fwd
	out.append_array([xform.origin, tip, tip, tip - fwd * 0.3 + side, tip, tip - fwd * 0.3 - side])
	return out


## Polyline through points, with a cross on each.
static func points_lines(points: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in points.size():
		out.append_array(cross_lines(points[i], 0.25))
		if i > 0:
			out.append(points[i - 1])
			out.append(points[i])
	return out


## A square patch of grid lines around [param center] at its height.
static func grid_lines(center: Vector3, step: float, cells: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	if step <= 0.0:
		return out
	var c := Vector3(snappedf(center.x, step), center.y + 0.02, snappedf(center.z, step))
	var r := step * cells
	for i in range(-cells, cells + 1):
		var o := step * i
		out.append_array([c + Vector3(o, 0, -r), c + Vector3(o, 0, r), c + Vector3(-r, 0, o), c + Vector3(r, 0, o)])
	return out
