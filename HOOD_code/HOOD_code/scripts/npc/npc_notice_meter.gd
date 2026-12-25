extends Node3D

## Vertical world-space NOTICE mark. The fill grows from the bottom, black
## to full red, over the notice window.

const BAR_W := 0.08
const BAR_H := 0.26

var _bg: MeshInstance3D
var _fill: MeshInstance3D
var _fill_mat: StandardMaterial3D
var _fill_mesh: QuadMesh
var _mark: Label3D


func _ready() -> void:
	# Turned to the camera every rendered frame: drawn as set, riding the
	# body's interpolated pose (see PhysicsUtil).
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_bg = _quad(Vector2(BAR_W + 0.03, BAR_H + 0.03), Color(0.04, 0.04, 0.05, 0.94), 0.0)
	_bg.name = "Track"
	add_child(_bg)

	_fill_mat = _unshaded(Color(0.06, 0.06, 0.07, 0.96))
	_fill = _quad(Vector2(BAR_W, 0.001), Color(0.06, 0.06, 0.07, 0.96), 0.003)
	_fill.name = "Fill"
	_fill.material_override = _fill_mat
	_fill_mesh = _fill.mesh as QuadMesh
	add_child(_fill)

	_mark = Label3D.new()
	_mark.name = "Mark"
	_mark.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_mark.pixel_size = 0.0034
	_mark.font_size = 42
	_mark.outline_size = 10
	_mark.text = "!"
	_mark.position = Vector3(0.0, 0.0, 0.006)
	_mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_mark.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	UITheme.apply_label3d(_mark, true)
	_mark.modulate = Color(0.12, 0.12, 0.13)
	_mark.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
	add_child(_mark)

	visible = false
	set_process(false)


func set_mark_text(text: String) -> void:
	if _mark != null:
		_mark.text = text


func set_ratio(ratio: float) -> void:
	var amount := clampf(ratio, 0.0, 1.0)
	if amount <= 0.01:
		visible = false
		set_process(false)
		return
	var h := maxf(BAR_H * amount, 0.001)
	_fill_mesh.size = Vector2(BAR_W, h)
	# Pin the bottom edge; grow toward the top of the track.
	_fill_mesh.center_offset = Vector3(0.0, (h - BAR_H) * 0.5, 0.0)
	var color := Color(0.07, 0.07, 0.08).lerp(Color(0.86, 0.12, 0.10), amount)
	_fill_mat.albedo_color = color
	_mark.modulate = Color(0.14, 0.14, 0.15).lerp(Color(0.95, 0.16, 0.12), amount)
	visible = true
	set_process(true)
	_face_camera()


func _process(_delta: float) -> void:
	_face_camera()


func _face_camera() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var away := global_position - cam.global_position
	if away.length_squared() < 0.0001:
		return
	var up := Vector3.UP
	if absf(away.normalized().dot(up)) > 0.95:
		up = Vector3.RIGHT
	look_at(global_position + away, up)


func _quad(size: Vector2, color: Color, z: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.position.z = z
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.material_override = _unshaded(color)
	return mi


func _unshaded(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	return mat
