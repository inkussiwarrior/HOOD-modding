class_name SkateTrail
extends MeshInstance3D

## Two faint ribbons on the street behind a rolling skateboard's rear wheels
## ([SkateController], one per player body, on every peer). It reads the board
## the body shows ([method SkateController.trail_board]): rolling on the
## street at [constant MIN_SPEED] or more it drops a point per wheel every
## [constant STEP] m (the newest always at the wheels), brighter the faster the
## board rolls; in the air or standing still it drops none. Points fade over
## [constant LIFE] s. One small ImmediateMesh (vertex colour, unshaded, no
## texture) rebuilt per rendered frame while any point lives; then the node
## hides and stops processing until the next ride ([method wake]).

const LIFE := 0.55
const STEP := 0.2
const MAX_POINTS := 32
## m/s: no trail below, full strength at [constant FULL_SPEED].
const MIN_SPEED := 1.0
const FULL_SPEED := 9.0
const WIDTH := 0.035
## Above the street, so it never flickers into it.
const LIFT := 0.012
const ALPHA := 0.3
const COLOR := Color(0.93, 0.92, 0.86)

static var _material: StandardMaterial3D

var _controller: SkateController
var _mesh := ImmediateMesh.new()
var _clock := 0.0
## Per point: {l, r (wheel contacts, world), side (board right), up (street
## up), born (s), a (strength 0..1)}.
var _points: Array[Dictionary] = []
## The live head at the wheels this frame (not stored), or {} when not rolling.
var _head: Dictionary = {}


func setup(controller: SkateController) -> void:
	_controller = controller
	top_level = true
	mesh = _mesh
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	material_override = _shared_material()
	visible = false
	wake()


## A ride started: sample again.
func wake() -> void:
	set_process(true)


## Points alive now (smoke).
func point_count() -> int:
	return _points.size()


## Dropping points this frame (rolling on the street).
func is_emitting() -> bool:
	return not _head.is_empty()


static func _shared_material() -> StandardMaterial3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.vertex_color_use_as_albedo = true
		_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_material.albedo_color = Color.WHITE
	return _material


func _process(delta: float) -> void:
	_clock += delta
	while not _points.is_empty() and _clock - float(_points[0]["born"]) > LIFE:
		_points.pop_front()
	_head = {}
	var board := _controller.trail_board() if _controller != null else null
	if board != null and board.is_visible_in_tree():
		_head = _sample(board)
		var last: Dictionary = _points.back() if not _points.is_empty() else {}
		if last.is_empty() or (last["l"] as Vector3).distance_to(_head["l"]) >= STEP:
			_points.append(_head.duplicate())
			if _points.size() > MAX_POINTS:
				_points.pop_front()
	_draw()
	if _points.is_empty() and _head.is_empty() and (_controller == null or not _controller.trail_board_possible()):
		set_process(false)


## Both rear wheel contacts of [param board] now.
func _sample(board: Node3D) -> Dictionary:
	var xf := board.global_transform
	var travel := _controller.travel_dir()
	var nose := xf.basis.z.normalized()
	# This board's wheels (a longboard's sit further out).
	var stats := _controller.board_stats()
	var rear_z := -stats.wheel_z if nose.dot(travel) >= 0.0 else stats.wheel_z
	var up := xf.basis.y.normalized()
	var strength := clampf((absf(_controller.trail_speed()) - MIN_SPEED) / (FULL_SPEED - MIN_SPEED), 0.15, 1.0)
	return {
		"l": xf * Vector3(-stats.wheel_x, 0.0, rear_z),
		"r": xf * Vector3(stats.wheel_x, 0.0, rear_z),
		"side": xf.basis.x.normalized(),
		"up": up,
		"born": _clock,
		"a": strength,
	}


func _draw() -> void:
	_mesh.clear_surfaces()
	var rows: Array[Dictionary] = _points.duplicate()
	if not _head.is_empty():
		rows.append(_head)
	if rows.size() < 2:
		visible = false
		return
	visible = true
	for key: String in ["l", "r"]:
		_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		var n := rows.size()
		for i in n:
			var row := rows[i]
			var age := clampf((_clock - float(row["born"])) / LIFE, 0.0, 1.0)
			# Thin out to nothing at the tail.
			var tail := float(i) / float(n - 1)
			var a := ALPHA * float(row["a"]) * (1.0 - age) * smoothstep(0.0, 0.35, tail)
			var c := Color(COLOR, a)
			var at: Vector3 = row[key] + (row["up"] as Vector3) * LIFT
			var half: Vector3 = (row["side"] as Vector3) * (WIDTH * 0.5)
			_mesh.surface_set_color(c)
			_mesh.surface_add_vertex(at - half)
			_mesh.surface_set_color(c)
			_mesh.surface_add_vertex(at + half)
		_mesh.surface_end()
