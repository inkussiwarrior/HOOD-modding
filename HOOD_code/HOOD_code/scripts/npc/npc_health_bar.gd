class_name NpcHealthBar
extends Node3D

## Tiny world-space HP bar. Hidden until the NPC is hurt, then fades out.
##
## The track and fill are child quads on one node that faces the camera.
## Per-mesh billboard would spin them around different origins and look like
## two bars (a black one and a red one).

const SHOW_SECONDS := 4.2
const BAR_W := 0.46
const BAR_H := 0.05

var _bg: MeshInstance3D
var _fill: MeshInstance3D
var _fill_mat: StandardMaterial3D
var _fill_mesh: QuadMesh
var _label: Label3D
var _timer := 0.0


func _ready() -> void:
	# Turned to the camera every rendered frame: drawn as set, riding the
	# body's interpolated pose (see PhysicsUtil).
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_bg = _quad(Vector2(BAR_W + 0.03, BAR_H + 0.02), Color(0.05, 0.06, 0.08, 0.92), 0.0)
	_bg.name = "Bg"
	add_child(_bg)

	_fill_mat = _unshaded(Color(0.72, 0.28, 0.24))
	_fill = _quad(Vector2(BAR_W, BAR_H), Color(0.72, 0.28, 0.24), 0.002)
	_fill.name = "Fill"
	_fill.material_override = _fill_mat
	_fill_mesh = _fill.mesh as QuadMesh
	add_child(_fill)

	_label = Label3D.new()
	_label.name = "Value"
	_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_label.pixel_size = 0.0018
	_label.font_size = 22
	_label.outline_size = 8
	_label.position = Vector3(0.0, 0.07, 0.002)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.apply_label3d(_label, false)
	_label.modulate = Color(0.92, 0.93, 0.96)
	add_child(_label)

	visible = false
	set_process(false)


func show_health(current: float, maximum: float) -> void:
	var cap := maxf(maximum, 1.0)
	var ratio := clampf(current / cap, 0.0, 1.0)
	var w := BAR_W * ratio if current > 0.05 else 0.001
	_fill_mesh.size = Vector2(maxf(w, 0.001), BAR_H)
	# Keep the left edge pinned; MeshInstance stays at the shared origin.
	_fill_mesh.center_offset = Vector3((w - BAR_W) * 0.5, 0.0, 0.0)
	_fill_mat.albedo_color = _fill_color(ratio)
	_label.text = "%d/%d" % [maxi(0, int(round(current))), int(round(cap))]
	visible = true
	_timer = SHOW_SECONDS
	set_process(true)
	_face_camera()
	scale = Vector3(0.82, 0.82, 0.82)
	var t := create_tween()
	t.tween_property(self, ^"scale", Vector3.ONE, 0.16)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _process(delta: float) -> void:
	_face_camera()
	_timer -= delta
	if _timer <= 0.0:
		visible = false
		set_process(false)


func _face_camera() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	# QuadMesh faces +Z. look_at() aims -Z, so look away from the camera.
	var away := global_position - cam.global_position
	if away.length_squared() < 0.0001:
		return
	var up := Vector3.UP
	if absf(away.normalized().dot(up)) > 0.95:
		up = Vector3.RIGHT
	look_at(global_position + away, up)


func _fill_color(ratio: float) -> Color:
	if ratio > 0.5:
		return UITheme.GOOD.lerp(UITheme.WARN, 1.0 - (ratio - 0.5) * 2.0)
	return UITheme.WARN.lerp(UITheme.ERROR, 1.0 - ratio * 2.0)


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
