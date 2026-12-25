class_name Cigarette
extends Node3D

## Thin stick + ember. [member tip] is the glow / trickle smoke.
## Two looks: [code]cigarette.tscn[/code] (third person, NPCs) and
## [code]cigarette_fp.tscn[/code] (the textured stick in the first-person
## arms, [method ArmsViewmodel.play_cig_smoke]).
## Pass a mouth node to [method set_emitting] so exhale VFX can be placed
## independently (first-person Head/Mouth or third-person MouthSocket/Mouth).

@onready var tip: Node3D = $Tip

## Smoke look per kind (tip / mouth): [draw mesh with its material, process
## material], built once and shared by every cigarette. Materials made per
## cigarette took their shaders with them when the last smoker in range put
## one out, so the next one lit recompiled them (~5 ms on the dev PC).
static var _smoke_looks: Dictionary = {}

var _tip_smoke: GPUParticles3D
var _mouth_smoke: GPUParticles3D
var _ember: MeshInstance3D


func _ready() -> void:
	_ember = get_node_or_null(^"Ember") as MeshInstance3D
	if _ember == null:
		# The first-person cigarette (cigarette_fp.tscn) keeps its ember
		# inside the imported model (Cigarette_Ember).
		_ember = find_child("*Ember*", true, false) as MeshInstance3D
	if _ember != null:
		_ember.visible = false


## Ember size while drawing on it: 1 at rest, larger while the smoker pulls
## (the first-person smoke clip brightens it to [code]1.45[/code]).
func set_ember_glow(amount: float) -> void:
	if _ember != null:
		_ember.scale = Vector3.ONE * amount


func set_emitting(on: bool, mouth: Node3D = null) -> void:
	set_tip_emitting(on)
	set_mouth_emitting(on, mouth)


func set_tip_emitting(on: bool) -> void:
	_ensure_tip_smoke()
	if _ember != null:
		_ember.visible = on
	if _tip_smoke != null:
		_tip_smoke.emitting = on
		if on:
			_tip_smoke.restart()


func set_mouth_emitting(on: bool, mouth: Node3D = null) -> void:
	if not on:
		if _mouth_smoke != null:
			_mouth_smoke.emitting = false
		return
	if mouth == null:
		return
	_ensure_mouth_smoke(mouth)
	if _mouth_smoke != null:
		_mouth_smoke.emitting = true
		_mouth_smoke.restart()


func _ensure_tip_smoke() -> void:
	if _tip_smoke != null and is_instance_valid(_tip_smoke):
		return
	if tip == null:
		tip = get_node_or_null(^"Tip") as Node3D
	if tip == null:
		return
	_tip_smoke = _make_smoke(&"tip")
	tip.add_child(_tip_smoke)


func _ensure_mouth_smoke(mouth: Node3D) -> void:
	if _mouth_smoke != null and is_instance_valid(_mouth_smoke):
		if _mouth_smoke.get_parent() != mouth:
			_mouth_smoke.reparent(mouth, false)
			_mouth_smoke.position = Vector3.ZERO
		return
	_mouth_smoke = mouth.get_node_or_null(^"MouthSmoke") as GPUParticles3D
	if _mouth_smoke == null:
		_mouth_smoke = _make_smoke(&"mouth")
		_mouth_smoke.name = "MouthSmoke"
		mouth.add_child(_mouth_smoke)


func _make_smoke(kind: StringName) -> GPUParticles3D:
	var fx := GPUParticles3D.new()
	fx.name = "TipSmoke" if kind == &"tip" else "MouthSmoke"
	var mouth := kind == &"mouth"
	fx.amount = 28 if mouth else 18
	fx.lifetime = 1.35 if mouth else 1.1
	fx.explosiveness = 0.04
	fx.randomness = 0.5
	fx.fixed_fps = 18
	fx.interpolate = true
	fx.local_coords = false
	fx.emitting = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fx.visibility_aabb = AABB(Vector3(-0.5, -0.2, -0.5), Vector3(1.0, 1.2, 1.0))
	fx.extra_cull_margin = 1.6
	var look: Array = _smoke_look(kind)
	fx.draw_pass_1 = look[0]
	fx.process_material = look[1]
	return fx


## Builds both smoke looks now, during the load ([WorldRuntime]), so the
## first cigarette lit does not compile their shaders mid-play.
static func warm_smoke_looks() -> void:
	for kind: StringName in [&"tip", &"mouth"]:
		var look := _smoke_look(kind)
		(look[0] as QuadMesh).material.get_rid()
		(look[1] as ParticleProcessMaterial).get_rid()


static func _smoke_look(kind: StringName) -> Array:
	if _smoke_looks.has(kind):
		return _smoke_looks[kind]
	var mouth := kind == &"mouth"
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.028, 0.028) if mouth else Vector2(0.012, 0.012)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = Color(0.88, 0.86, 0.82, 0.55)
	mesh.material = mat

	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.012 if mouth else 0.003
	proc.direction = Vector3(0.0, 0.55, -0.65) if mouth else Vector3(0.0, 1.0, 0.15)
	proc.spread = 18.0 if mouth else 14.0
	proc.initial_velocity_min = 0.12 if mouth else 0.08
	proc.initial_velocity_max = 0.32 if mouth else 0.2
	proc.gravity = Vector3(0.0, 0.42, 0.0)
	proc.damping_min = 0.4
	proc.damping_max = 0.95
	proc.tangential_accel_min = -0.08
	proc.tangential_accel_max = 0.08
	proc.scale_min = 0.45 if mouth else 0.3
	proc.scale_max = 1.1 if mouth else 0.7
	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 0.4))
	scale_curve.add_point(Vector2(0.4, 1.0))
	scale_curve.add_point(Vector2(1.0, 1.45))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve
	proc.scale_curve = scale_tex
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.18, 0.65, 1.0])
	if mouth:
		grad.colors = PackedColorArray([
			Color(0.86, 0.84, 0.8, 0.5),
			Color(0.78, 0.76, 0.72, 0.32),
			Color(0.68, 0.68, 0.66, 0.12),
			Color(0.6, 0.6, 0.58, 0.0),
		])
	else:
		grad.colors = PackedColorArray([
			Color(1.0, 0.78, 0.48, 0.42),
			Color(0.84, 0.82, 0.78, 0.28),
			Color(0.7, 0.7, 0.68, 0.1),
			Color(0.6, 0.6, 0.58, 0.0),
		])
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	proc.color_ramp = ramp
	_smoke_looks[kind] = [mesh, proc]
	return _smoke_looks[kind]
