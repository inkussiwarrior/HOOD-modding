class_name ElectricBurst
extends Node3D

## Short local electric burst where a knocked-over street lamp's wires snap
## ([method StreetLamp.knock_over]): blue-white and yellow sparks, jagged
## arcs flickering along the crossarm, a flicker light and the `pole_zap`
## sound, which carries a long way ([constant SOUND_RANGE]). Visual juice,
## like [ImpactSparks]: never replicated (every peer knocks its own copy of
## the lamp and plays its own burst), nothing saved. It rides its host (the
## falling pole) and frees itself after [constant LIFETIME]; the arc meshes
## and materials are built once and shared. Per-frame cost only while it
## lives (one per knocked pole).

const GROUP := &"pole_zap_fx"
const SOUND := &"pole_zap"
## Half the first loudness (-6 dB): the user found the zap too loud.
const SOUND_DB := -6.0
## Arcs, sparks and light (s).
const FLASH_SECONDS := 0.75
## The node, and the sound on it, are freed after this (s).
const LIFETIME := 1.6
const SOUND_RANGE := 140.0
const SOUND_UNIT := 16.0
const ARCS := 3
const BLUE := Color(0.35, 0.65, 1.0)
const YELLOW := Color(1.0, 0.8, 0.15)
const CORE := Color(0.85, 0.92, 1.0)
const LIGHT_RANGE := 9.0
## Same as every outdoor light ([constant BuildingInterior.OUTSIDE_LIGHT_MASK]).
const LIGHT_MASK := 4294706175

static var _arc_meshes: Array[ArrayMesh] = []
static var _mats := {}
static var _spark_mesh: BoxMesh
static var _core_ball: SphereMesh
static var _ramps := {}

var _age := 0.0
var _next_flick := 0.0
var _arcs: Array[MeshInstance3D] = []
var _core: MeshInstance3D
var _light: OmniLight3D
var _rng := RandomNumberGenerator.new()


## A burst on [param host] at [param local_at] (host-local). Null when the
## host is gone.
static func spawn(host: Node3D, local_at: Vector3) -> ElectricBurst:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return null
	var fx := ElectricBurst.new()
	fx.name = "ElectricBurst"
	fx.position = local_at
	host.add_child(fx)
	return fx


## Builds the shared looks now ([WorldRuntime] during the load), so the first
## pole of the session does not make its materials mid-drive.
static func warm_looks() -> void:
	for color: Color in [BLUE, YELLOW, CORE]:
		_material(color).get_rid()
	for i in ARCS:
		_arc_mesh(i).get_rid()
	_core_mesh().get_rid()


func _ready() -> void:
	add_to_group(GROUP)
	_rng.randomize()
	for color: Color in [BLUE, YELLOW]:
		var sparks := _sparks(color)
		add_child(sparks)
		sparks.emitting = true
	for i in ARCS:
		var arc := MeshInstance3D.new()
		arc.mesh = _arc_mesh(i)
		arc.material_override = _material(BLUE if i % 2 == 0 else YELLOW)
		arc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arc.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		add_child(arc)
		_arcs.append(arc)
	_core = MeshInstance3D.new()
	_core.mesh = _core_mesh()
	_core.material_override = _material(CORE)
	_core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_core.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_core)
	_light = OmniLight3D.new()
	_light.light_color = BLUE
	_light.light_energy = 3.0
	_light.omni_range = LIGHT_RANGE
	_light.light_cull_mask = LIGHT_MASK
	_light.shadow_enabled = false
	add_child(_light)
	Sfx.play_at(SOUND, self, SOUND_DB, _rng.randf_range(0.92, 1.08), SOUND_RANGE, SOUND_UNIT, SOUND_DB + 4.0)
	_flicker()


func _process(delta: float) -> void:
	_age += delta
	if _age >= LIFETIME:
		queue_free()
		return
	if _age >= FLASH_SECONDS:
		if _light.visible:
			_light.visible = false
			_core.visible = false
			for arc: MeshInstance3D in _arcs:
				arc.visible = false
		return
	_next_flick -= delta
	if _next_flick <= 0.0:
		_flicker()


## New arc poses, light colour and level, every few frames.
func _flicker() -> void:
	_next_flick = _rng.randf_range(0.03, 0.07)
	var fade := 1.0 - clampf(_age / FLASH_SECONDS, 0.0, 1.0)
	for arc: MeshInstance3D in _arcs:
		arc.visible = _rng.randf() < 0.35 + 0.55 * fade
		# Twisted about the crossarm (X), tilted a little off it.
		arc.rotation = Vector3(_rng.randf() * TAU, _rng.randf_range(-0.35, 0.35), _rng.randf_range(-0.35, 0.35))
		arc.scale = Vector3.ONE * _rng.randf_range(0.6, 1.2)
	var blue := _rng.randf() < 0.6
	var on := _rng.randf() < 0.8
	_light.light_color = BLUE if blue else YELLOW
	_light.light_energy = _rng.randf_range(0.8, 4.0) * fade if on else 0.0
	_core.visible = on and _rng.randf() < 0.3 + 0.7 * fade
	_core.scale = Vector3.ONE * _rng.randf_range(0.5, 1.0) * (0.4 + 0.6 * fade)
	_core.position = Vector3(_rng.randf_range(-0.9, 0.9), 0.0, 0.0)


func _sparks(color: Color) -> CPUParticles3D:
	var fx := CPUParticles3D.new()
	fx.amount = 40
	fx.lifetime = 0.55
	fx.one_shot = true
	fx.explosiveness = 0.75
	fx.randomness = 0.6
	fx.local_coords = false
	fx.emitting = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fx.extra_cull_margin = 8.0
	if _spark_mesh == null:
		_spark_mesh = BoxMesh.new()
		_spark_mesh.size = Vector3(0.035, 0.035, 0.09)
	fx.mesh = _spark_mesh
	fx.material_override = _material(color)
	fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	fx.emission_box_extents = Vector3(0.9, 0.05, 0.05)
	fx.direction = Vector3(0.0, 1.0, 0.0)
	fx.spread = 80.0
	fx.gravity = Vector3(0.0, -9.8, 0.0)
	fx.initial_velocity_min = 2.0
	fx.initial_velocity_max = 6.5
	fx.scale_amount_min = 0.5
	fx.scale_amount_max = 1.2
	fx.color_ramp = _ramp(color)
	return fx


static func _material(color: Color) -> StandardMaterial3D:
	var key := color.to_html()
	var mat: StandardMaterial3D = _mats.get(key)
	if mat != null:
		return mat
	mat = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.vertex_color_use_as_albedo = true
	mat.disable_fog = true
	# A little over 1 so it glows, not so far that blue and yellow blow out
	# to white.
	mat.albedo_color = Color(color.r * 1.3, color.g * 1.3, color.b * 1.3, 1.0)
	_mats[key] = mat
	return mat


static func _ramp(color: Color) -> Gradient:
	var key := color.to_html()
	var ramp: Gradient = _ramps.get(key)
	if ramp != null:
		return ramp
	ramp = Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.25, 1.0])
	var hot := color.lerp(Color.WHITE, 0.35)
	ramp.colors = PackedColorArray([hot, color, Color(color.r, color.g, color.b, 0.0)])
	_ramps[key] = ramp
	return ramp


## A jagged bolt about 2.2 m long across the crossarm, as two crossed ribbons
## so it reads from any side. Built once per [param index] and shared.
static func _arc_mesh(index: int) -> ArrayMesh:
	while _arc_meshes.size() <= index:
		var rng := RandomNumberGenerator.new()
		rng.seed = 7919 + _arc_meshes.size() * 104729
		var pts := PackedVector3Array()
		var steps := 9
		for k in steps + 1:
			var t := float(k) / steps
			var jitter := 0.0 if k == 0 or k == steps else 0.18
			pts.append(Vector3(lerpf(-1.1, 1.1, t), rng.randf_range(-jitter, jitter), rng.randf_range(-jitter, jitter)))
		var verts := PackedVector3Array()
		var colors := PackedColorArray()
		var width := 0.06
		for side: Vector3 in [Vector3.UP * width, Vector3.BACK * width]:
			for k in steps:
				var a := pts[k]
				var b := pts[k + 1]
				verts.append_array([a - side, a + side, b + side, a - side, b + side, b - side])
				for _v in 6:
					colors.append(Color.WHITE)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_COLOR] = colors
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_arc_meshes.append(mesh)
	return _arc_meshes[index]



## The arc's hot spot: a small blocky white-hot ball.
static func _core_mesh() -> SphereMesh:
	if _core_ball == null:
		_core_ball = SphereMesh.new()
		_core_ball.radius = 0.22
		_core_ball.height = 0.44
		_core_ball.radial_segments = 8
		_core_ball.rings = 4
	return _core_ball
