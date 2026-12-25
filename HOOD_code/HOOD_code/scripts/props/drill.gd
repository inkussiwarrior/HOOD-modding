extends Node3D

## Planted drill visual. The Cylinder spins on local X, the body shakes,
## and exhaust smoke comes from the [member exhaust_path] socket. While it
## works, Drill_Working loops from the rig ([constant WORK_SOUND]); the player
## is a child, so a rig that is pocketed, burns out or is freed takes it along.

@export var exhaust_path: NodePath = ^"Exhaust"
@export var meter_path: NodePath = ^"Meter"
@export var spin_axis: Vector3 = Vector3.RIGHT
@export var spin_degrees_per_sec: float = 720.0
@export var shake_amount: float = 0.005
@export var shake_hz: float = 26.0

var working := false

var _bit: Node3D
var _body: Node3D
var _body_rest: Vector3 = Vector3.ZERO
var _smoke: GPUParticles3D
var _shake_t := 0.0
var _meter: Node3D
var _meter_fill: MeshInstance3D
var _meter_mesh: QuadMesh
var _meter_mat: StandardMaterial3D
var _meter_label: Label3D

const METER_W := 0.52
const METER_H := 0.055
## Looped Sfx id while the drill works, and how it carries.
const WORK_SOUND := &"drill_working"
const WORK_SOUND_DB := -4.0
const WORK_SOUND_RANGE := 30.0
const WORK_SOUND_UNIT := 5.0

var _work_sound: AudioStreamPlayer3D


func _ready() -> void:
	_bind_meshes()
	_ensure_smoke()
	_ensure_meter()
	set_working(working)


func set_working(on: bool) -> void:
	working = on
	set_physics_process(true)
	if not on:
		_reset_pose()
	if _smoke != null:
		_smoke.emitting = on
		if on:
			_smoke.restart()
	if not on:
		set_job(0.0, 1.0, false)
	_set_work_sound(on)


## Starts or stops the drilling loop on this peer.
func _set_work_sound(on: bool) -> void:
	if not on:
		if _work_sound != null:
			_work_sound.stop()
		return
	if not is_inside_tree() or not Sfx.master_enabled or not Sfx.has_sound(WORK_SOUND):
		return
	if _work_sound == null:
		_work_sound = AudioStreamPlayer3D.new()
		_work_sound.name = "WorkSound"
		_work_sound.stream = Sfx.stream(WORK_SOUND)
		_work_sound.bus = &"Sfx"
		_work_sound.volume_db = WORK_SOUND_DB
		_work_sound.unit_size = WORK_SOUND_UNIT
		_work_sound.max_distance = WORK_SOUND_RANGE
		_work_sound.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		# The stream loops itself; this only covers a clip that does not.
		_work_sound.finished.connect(func() -> void:
			if working and _work_sound.is_inside_tree():
				_work_sound.play())
		add_child(_work_sound)
	if not _work_sound.playing:
		_work_sound.play()


func set_idle_jobs(left: int) -> void:
	set_physics_process(true)
	_ensure_meter()
	if _meter == null:
		return
	if left <= 0:
		_meter.visible = false
		return
	if _meter_mesh != null:
		_meter_mesh.size = Vector2(METER_W, METER_H)
		_meter_mesh.center_offset = Vector3.ZERO
	if _meter_mat != null:
		_meter_mat.albedo_color = UIThemeClassic.GOOD
	if _meter_label != null:
		_meter_label.text = "1 job left" if left == 1 else "%d jobs left" % left
	_meter.visible = true
	_face_meter()


func set_job(left: float, total: float, running: bool) -> void:
	set_physics_process(true)
	_ensure_meter()
	if _meter == null:
		return
	if not running:
		_meter.visible = false
		return
	var cap := maxf(total, 0.05)
	var ratio := clampf(1.0 - left / cap, 0.0, 1.0)
	var w := maxf(METER_W * ratio, 0.001)
	if _meter_mesh != null:
		_meter_mesh.size = Vector2(w, METER_H)
		_meter_mesh.center_offset = Vector3((w - METER_W) * 0.5, 0.0, 0.0)
	if _meter_mat != null:
		_meter_mat.albedo_color = UIThemeClassic.ACCENT.lerp(UIThemeClassic.GOOD, ratio)
	if _meter_label != null:
		_meter_label.text = _format_time(left)
	_meter.visible = true
	_face_meter()


func _physics_process(delta: float) -> void:
	if _meter != null and _meter.visible:
		_face_meter()
	if not working:
		# Idle with no meter up: nothing to turn or face until a setter wakes it.
		if _meter == null or not _meter.visible:
			set_physics_process(false)
		return
	if _bit != null:
		var axis := spin_axis.normalized()
		if axis.length_squared() > 0.01:
			_bit.rotate(axis, deg_to_rad(spin_degrees_per_sec) * delta)
	if _body != null:
		_shake_t += delta * shake_hz * TAU
		var wobble := Vector3(
			sin(_shake_t * 1.17),
			cos(_shake_t * 0.83),
			sin(_shake_t * 1.41)) * shake_amount
		_body.position = _body_rest + wobble


func _bind_meshes() -> void:
	_bit = _find_named("cylinder")
	_body = _find_named("drill")
	if _body == _bit:
		_body = null
	if _body == null:
		_body = _first_mesh_except(_bit)
	if _body != null:
		_body_rest = _body.position


func _reset_pose() -> void:
	if _body != null:
		_body.position = _body_rest


func _find_named(needle: String) -> Node3D:
	var want := needle.to_lower()
	for node: Node in find_children("*", "Node3D", true, false):
		if String(node.name).to_lower().replace(" ", "") == want:
			return node as Node3D
	for node: Node in find_children("*", "Node3D", true, false):
		if String(node.name).to_lower().contains(want):
			return node as Node3D
	return null


func _first_mesh_except(skip: Node) -> Node3D:
	for node: Node in find_children("*", "MeshInstance3D", true, false):
		if node == skip:
			continue
		return node as Node3D
	return null


func _ensure_smoke() -> void:
	var socket := get_node_or_null(exhaust_path) as Node3D
	if socket == null:
		socket = Marker3D.new()
		socket.name = "Exhaust"
		add_child(socket)
		socket.position = Vector3(-0.28, 1.12, 0.12)
	_smoke = socket.get_node_or_null(^"Smoke") as GPUParticles3D
	if _smoke != null:
		_smoke.emitting = false
		return
	_smoke = GPUParticles3D.new()
	_smoke.name = "Smoke"
	_smoke.amount = 22
	_smoke.lifetime = 1.35
	_smoke.explosiveness = 0.02
	_smoke.randomness = 0.5
	_smoke.fixed_fps = 18
	_smoke.interpolate = true
	_smoke.local_coords = false
	_smoke.emitting = false
	_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_smoke.visibility_aabb = AABB(Vector3(-0.6, -0.2, -0.6), Vector3(1.2, 1.6, 1.2))
	_smoke.extra_cull_margin = 1.8
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.07, 0.07)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = Color(0.72, 0.72, 0.70, 0.42)
	mesh.material = mat
	_smoke.draw_pass_1 = mesh
	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.02
	proc.direction = Vector3(0.0, 1.0, 0.15)
	proc.spread = 16.0
	proc.initial_velocity_min = 0.18
	proc.initial_velocity_max = 0.42
	proc.gravity = Vector3(0.0, 0.55, 0.0)
	proc.damping_min = 0.3
	proc.damping_max = 0.8
	proc.scale_min = 0.45
	proc.scale_max = 1.15
	proc.color = Color(0.78, 0.78, 0.76, 0.5)
	_smoke.process_material = proc
	socket.add_child(_smoke)


func _ensure_meter() -> void:
	if _meter != null and is_instance_valid(_meter):
		return
	var socket := get_node_or_null(meter_path) as Node3D
	if socket == null:
		socket = Marker3D.new()
		socket.name = "Meter"
		add_child(socket)
		socket.position = Vector3(0.0, 1.55, 0.0)
	_meter = Node3D.new()
	_meter.name = "Tooltip"
	socket.add_child(_meter)

	var bg := _meter_quad(Vector2(METER_W + 0.04, METER_H + 0.03), Color(0.05, 0.06, 0.08, 0.92), 0.0)
	bg.name = "Track"
	_meter.add_child(bg)

	_meter_mat = _meter_unshaded(UIThemeClassic.ACCENT)
	_meter_fill = _meter_quad(Vector2(0.001, METER_H), UIThemeClassic.ACCENT, 0.002)
	_meter_fill.name = "Fill"
	_meter_fill.material_override = _meter_mat
	_meter_mesh = _meter_fill.mesh as QuadMesh
	_meter.add_child(_meter_fill)

	_meter_label = Label3D.new()
	_meter_label.name = "Time"
	_meter_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_meter_label.pixel_size = 0.0022
	_meter_label.font_size = 28
	_meter_label.outline_size = 8
	_meter_label.position = Vector3(0.0, 0.09, 0.003)
	_meter_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UIThemeClassic.apply_label3d(_meter_label, true)
	_meter_label.modulate = Color(0.95, 0.96, 0.92)
	_meter.add_child(_meter_label)
	_meter.visible = false


func _face_meter() -> void:
	if _meter == null:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var away := _meter.global_position - cam.global_position
	if away.length_squared() < 0.0001:
		return
	var up := Vector3.UP
	if absf(away.normalized().dot(up)) > 0.95:
		up = Vector3.RIGHT
	_meter.look_at(_meter.global_position + away, up)


func _format_time(seconds: float) -> String:
	var whole := maxi(0, int(ceil(seconds)))
	return "%d:%02d" % [whole / 60, whole % 60]


func _meter_quad(size: Vector2, color: Color, z: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.position.z = z
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.material_override = _meter_unshaded(color)
	return mi


func _meter_unshaded(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	return mat
