@tool
class_name StreetPaper
extends GPUParticles3D

## Cheap floating pixels in world space. Tiny nearest-filter squares spawn
## around you and stay in the street so they drift past as you walk.
##
## Tweak in the editor: open world.tscn, click this StreetPaper node, then drag
## the Street Paper sliders while looking at the 3D view.

@export_group("Street Paper")
@export var paper_enabled: bool = true:
	set(value):
		paper_enabled = value
		_apply()
## How many pixels are alive at once. Keep this modest on weaker PCs.
@export_range(4, 96, 1) var paper_count: int = 48:
	set(value):
		paper_count = value
		_apply()
## Width/depth of the spawn box around you, in meters.
@export_range(8.0, 80.0, 0.5) var area_size: float = 48.0:
	set(value):
		area_size = value
		_apply()
## How tall the spawn box is. Lower keeps pixels near the pavement.
@export_range(0.4, 8.0, 0.1) var swirl_height: float = 2.4:
	set(value):
		swirl_height = value
		_apply()
## World Y the spawn box is centered on while following the camera.
@export_range(0.2, 4.0, 0.05) var street_height: float = 1.15:
	set(value):
		street_height = value
		_apply()
@export_range(0.0, 5.0, 0.05) var wind_strength: float = 1.1:
	set(value):
		wind_strength = value
		_apply()
@export var wind_direction: Vector2 = Vector2(1.0, 0.35):
	set(value):
		wind_direction = value
		_apply()
@export_range(6.0, 24.0, 0.5) var lifetime_seconds: float = 12.0:
	set(value):
		lifetime_seconds = value
		_apply()
@export_range(0.01, 0.12, 0.005) var paper_size: float = 0.03:
	set(value):
		paper_size = value
		_apply()
@export var paper_color: Color = Color(0.86, 0.83, 0.72):
	set(value):
		paper_color = value
		_apply()
## Move the spawn box with the camera. Pieces still live in the world.
@export var follow_camera: bool = true:
	set(value):
		follow_camera = value
		set_process(value)
		_apply()
## Hide the whole system when the camera is this far away (only used if follow is off).
@export_range(8.0, 80.0, 1.0) var cull_distance: float = 32.0:
	set(value):
		cull_distance = value
		_apply()

var _process_mat: ParticleProcessMaterial
var _paper_mat: StandardMaterial3D
var _mesh: QuadMesh


func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fixed_fps = 20
	fract_delta = true
	local_coords = false
	transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD
	explosiveness = 0.0
	randomness = 0.65
	interpolate = true
	_ensure_resources()
	_apply()
	set_process(follow_camera)


func _process(_delta: float) -> void:
	if not follow_camera:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var pos := cam.global_position
	global_position = Vector3(pos.x, street_height, pos.z)


func _ensure_resources() -> void:
	if _mesh == null:
		_mesh = QuadMesh.new()
	if _paper_mat == null:
		_paper_mat = StandardMaterial3D.new()
		_paper_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_paper_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_paper_mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		_paper_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		_paper_mat.vertex_color_use_as_albedo = true
		_paper_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_paper_mat.billboard_keep_scale = false
	if _process_mat == null:
		_process_mat = ParticleProcessMaterial.new()
		_process_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		_process_mat.particle_flag_rotate_y = false
		_process_mat.particle_flag_disable_z = false
		_process_mat.collision_mode = ParticleProcessMaterial.COLLISION_DISABLED
		_process_mat.turbulence_enabled = false
	draw_pass_1 = _mesh
	process_material = _process_mat


func _apply() -> void:
	if not is_node_ready():
		return
	_ensure_resources()
	emitting = paper_enabled
	visible = paper_enabled
	amount = clampi(paper_count, 4, 96)
	lifetime = lifetime_seconds
	preprocess = lifetime_seconds
	# World space pixels: spawn box can follow you, each speck keeps its spot.
	local_coords = false
	transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD

	_mesh.size = Vector2(paper_size, paper_size)
	_paper_mat.albedo_color = paper_color
	_paper_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_mesh.material = _paper_mat

	var wind := Vector3(wind_direction.x, 0.12, wind_direction.y)
	if wind.length_squared() < 0.0001:
		wind = Vector3.FORWARD
	wind = wind.normalized()
	_process_mat.direction = wind
	_process_mat.spread = 40.0
	_process_mat.flatness = 0.35
	_process_mat.initial_velocity_min = wind_strength * 0.2
	_process_mat.initial_velocity_max = wind_strength * 0.9
	_process_mat.gravity = Vector3(0.0, -0.06, 0.0)
	_process_mat.linear_accel_min = wind_strength * 0.04
	_process_mat.linear_accel_max = wind_strength * 0.22
	_process_mat.damping_min = 0.04
	_process_mat.damping_max = 0.18
	_process_mat.angular_velocity_min = 0.0
	_process_mat.angular_velocity_max = 0.0
	_process_mat.angle_min = 0.0
	_process_mat.angle_max = 0.0
	_process_mat.scale_min = 0.85
	_process_mat.scale_max = 1.2
	_process_mat.color = paper_color
	_process_mat.hue_variation_min = -0.02
	_process_mat.hue_variation_max = 0.03
	_process_mat.emission_box_extents = Vector3(area_size * 0.5, swirl_height * 0.5, area_size * 0.5)

	# Cover scraps left behind while walking so they do not pop out.
	var trail := 5.5 * lifetime_seconds
	var half := area_size * 0.5 + trail + wind_strength * lifetime_seconds
	var tall := swirl_height + 6.0
	visibility_aabb = AABB(Vector3(-half, -3.0, -half), Vector3(half * 2.0, tall, half * 2.0))
	visibility_range_begin = 0.0
	visibility_range_end = cull_distance if not follow_camera else 0.0
	visibility_range_end_margin = 6.0
	extra_cull_margin = 8.0

	if paper_enabled and is_inside_tree():
		restart()
