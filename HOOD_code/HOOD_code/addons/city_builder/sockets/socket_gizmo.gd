@tool
extends EditorNode3DGizmoPlugin

## City Builder socket gizmo (editor only, nothing is saved in the scene): for
## every node [method SocketCatalog.classify] knows, an outline of what goes
## there (a person, a car, a van, a crate, a wall patch, a ring), an arrow for
## the way it faces, a dot, and its name plus category above it, all in the
## category colour. Labels and dots show through walls and fade out past
## [constant FADE_FAR] metres. Click an outline to select the socket.
## Toggle it in the 3D view's View > Gizmos menu ("City Builder Sockets").

const FADE_NEAR := 60.0
const FADE_FAR := 95.0
const LABEL_RISE := {
	&"person": 2.2, &"car": 1.9, &"van": 2.8, &"spot": 1.6, &"wall": 1.6,
	&"table": 1.3, &"crate": 1.5, &"zone": 1.7,
}
const UNKNOWN_COLOR := Color(0.6, 0.6, 0.6)

var _line_mats: Dictionary = {}
var _dot_mats: Dictionary = {}
var _label_mats: Dictionary = {}
var _texts: Dictionary = {}
var _dot: SphereMesh


func _init() -> void:
	_dot = SphereMesh.new()
	_dot.radius = 0.14
	_dot.height = 0.28
	_dot.radial_segments = 10
	_dot.rings = 5


func _get_gizmo_name() -> String:
	return "City Builder Sockets"


func _has_gizmo(for_node_3d: Node3D) -> bool:
	return not SocketCatalog.classify(for_node_3d).is_empty()


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var node := gizmo.get_node_3d()
	var info := SocketCatalog.classify(node)
	if info.is_empty():
		return
	var r := SocketCatalog.row_for(info["kind"], info["id"])
	var cat: StringName = r.get("category", &"")
	var color := SocketCatalog.color_of(cat) if not r.is_empty() else UNKNOWN_COLOR
	var shape: StringName = r.get("shape", SocketCatalog.SHAPE_SPOT)
	var front := Vector3(0.0, 0.0, float(r.get("front", -1)))
	var lines := outline(shape, front, float(node.get(&"size")) if shape == SocketCatalog.SHAPE_WALL else 2.0)
	gizmo.add_lines(lines, _mat(_line_mats, cat, color, false))
	gizmo.add_collision_segments(lines)
	gizmo.add_mesh(_dot, _mat(_dot_mats, cat, color, true), Transform3D(Basis(), Vector3(0.0, 0.12, 0.0)))
	var title := String(node.name)
	if r.is_empty():
		title += "\n(unknown %s \"%s\")" % [info["kind"], info["id"]]
	else:
		title += "\n" + String(SocketCatalog.category(cat).get("title", ""))
	var rise := float(LABEL_RISE.get(shape, 1.6))
	gizmo.add_mesh(_text(title), _label_mat(cat, color), Transform3D(Basis(), Vector3(0.0, rise, 0.0)))


## Line pairs, local to the socket (Y up, origin on the floor).
static func outline(shape: StringName, front: Vector3, wall_size := 2.0) -> PackedVector3Array:
	var out := PackedVector3Array()
	match shape:
		SocketCatalog.SHAPE_PERSON:
			_ring(out, 0.32, 0.02)
			_ring(out, 0.32, 1.8)
			for a: float in [0.0, PI * 0.5, PI, PI * 1.5]:
				var p := Vector3(cos(a) * 0.32, 0.0, sin(a) * 0.32)
				out.append_array([p + Vector3(0.0, 0.02, 0.0), p + Vector3(0.0, 1.8, 0.0)])
			_arrow(out, Vector3(0.0, 1.0, 0.0), front, 0.9)
		SocketCatalog.SHAPE_CAR:
			_box(out, Vector3(-0.95, 0.0, -2.2), Vector3(0.95, 1.4, 2.2))
			_arrow(out, Vector3(0.0, 0.7, 0.0), front, 3.0)
		SocketCatalog.SHAPE_VAN:
			_box(out, Vector3(-1.05, 0.0, -2.7), Vector3(1.05, 2.3, 2.7))
			_arrow(out, Vector3(0.0, 1.1, 0.0), front, 3.6)
		SocketCatalog.SHAPE_TABLE:
			_box(out, Vector3(-0.9, 0.0, -0.4), Vector3(0.9, 0.8, 0.4))
			_arrow(out, Vector3(0.0, 0.8, 0.0), front, 0.8)
		SocketCatalog.SHAPE_CRATE:
			_box(out, Vector3(-0.5, 0.0, -0.5), Vector3(0.5, 1.0, 0.5))
			out.append_array([Vector3(0.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0)])
		SocketCatalog.SHAPE_WALL:
			var h := wall_size * 0.5
			out.append_array([Vector3(-h, -h, 0.0), Vector3(h, -h, 0.0), Vector3(h, -h, 0.0), Vector3(h, h, 0.0),
				Vector3(h, h, 0.0), Vector3(-h, h, 0.0), Vector3(-h, h, 0.0), Vector3(-h, -h, 0.0),
				Vector3(-h, -h, 0.0), Vector3(h, h, 0.0), Vector3(h, -h, 0.0), Vector3(-h, h, 0.0)])
			_arrow(out, Vector3.ZERO, front, 0.8)
		SocketCatalog.SHAPE_ZONE:
			_ring(out, 1.6, 0.03)
			_ring(out, 0.8, 0.03)
			_arrow(out, Vector3(0.0, 0.05, 0.0), front, 1.6)
		_:
			_ring(out, 0.6, 0.03)
			out.append_array([Vector3(0.0, 0.0, 0.0), Vector3(0.0, 1.2, 0.0)])
			_arrow(out, Vector3(0.0, 0.05, 0.0), front, 1.0)
	return out


static func _ring(out: PackedVector3Array, radius: float, y: float, steps := 16) -> void:
	for i: int in steps:
		var a := TAU * i / steps
		var b := TAU * (i + 1) / steps
		out.append_array([Vector3(cos(a) * radius, y, sin(a) * radius), Vector3(cos(b) * radius, y, sin(b) * radius)])


static func _box(out: PackedVector3Array, lo: Vector3, hi: Vector3) -> void:
	var c: Array[Vector3] = []
	for i: int in 8:
		c.append(Vector3(hi.x if i & 1 else lo.x, hi.y if i & 2 else lo.y, hi.z if i & 4 else lo.z))
	for e: Vector2i in [Vector2i(0, 1), Vector2i(2, 3), Vector2i(4, 5), Vector2i(6, 7), Vector2i(0, 2), Vector2i(1, 3),
			Vector2i(4, 6), Vector2i(5, 7), Vector2i(0, 4), Vector2i(1, 5), Vector2i(2, 6), Vector2i(3, 7)]:
		out.append_array([c[e.x], c[e.y]])


static func _arrow(out: PackedVector3Array, from: Vector3, dir: Vector3, length: float) -> void:
	var tip := from + dir * length
	var side := dir.cross(Vector3.UP).normalized() * 0.22
	var back := -dir * 0.35
	out.append_array([from, tip, tip, tip + back + side, tip, tip + back - side])


func _mat(cache: Dictionary, cat: StringName, color: Color, on_top: bool) -> StandardMaterial3D:
	if not cache.has(cat):
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = color
		mat.no_depth_test = on_top
		mat.render_priority = 4 if on_top else 0
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_fade(mat)
		cache[cat] = mat
	return cache[cat]


func _label_mat(cat: StringName, color: Color) -> StandardMaterial3D:
	if not _label_mats.has(cat):
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = color.lightened(0.25)
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mat.no_depth_test = true
		mat.render_priority = 5
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_fade(mat)
		_label_mats[cat] = mat
	return _label_mats[cat]


static func _fade(mat: StandardMaterial3D) -> void:
	mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mat.distance_fade_min_distance = FADE_FAR
	mat.distance_fade_max_distance = FADE_NEAR


func _text(title: String) -> TextMesh:
	if not _texts.has(title):
		var mesh := TextMesh.new()
		mesh.text = title
		mesh.font_size = 40
		mesh.pixel_size = 0.008
		mesh.depth = 0.0
		mesh.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		_texts[title] = mesh
	return _texts[title]
