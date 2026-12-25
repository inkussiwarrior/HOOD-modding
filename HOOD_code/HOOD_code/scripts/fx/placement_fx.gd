class_name PlacementFx
extends Object

## Juice played when a buildable lands. Scale pop on the prop, smoke ring
## at its origin. Parent particles under LocalFx so they outlive nothing.
##
## Every scale pop on a prop (this one and [method Interactable.pop]) goes
## through [method pop_rest] / [method start_pop]: a pop still running is killed
## and the node snapped back to the rest scale it started from, so spamming a
## pop never compounds the size.

const POP_REST_META := &"_pop_rest_scale"
const POP_TWEEN_META := &"_pop_tween"


static func play(node: Node3D) -> void:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return
	_pop_scale(node)
	_smoke_ring(node, node.global_position)
	Sfx.play_ui(&"place", -12.0)


## The smoke ring alone at [param node]'s origin: something leaving the world
## (a burned-out drill, [DrillSocket]).
static func puff(node: Node3D) -> void:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return
	_smoke_ring(node, node.global_position)


## Rest scale for a new pop on [param node]. Kills a pop still running on it
## and puts the node back at that pop's rest first.
static func pop_rest(node: Node3D) -> Vector3:
	var running: Variant = node.get_meta(POP_TWEEN_META) if node.has_meta(POP_TWEEN_META) else null
	if running is Tween and (running as Tween).is_valid():
		(running as Tween).kill()
		node.scale = node.get_meta(POP_REST_META, node.scale)
	var rest := node.scale
	node.set_meta(POP_REST_META, rest)
	return rest


## The tween for a new pop on [param node], bound to it and remembered so the
## next pop can replace it.
static func start_pop(node: Node3D) -> Tween:
	var t := node.create_tween()
	node.set_meta(POP_TWEEN_META, t)
	return t


static func _pop_scale(node: Node3D) -> void:
	var rest := pop_rest(node)
	if rest.length_squared() < 0.0001:
		rest = Vector3.ONE
		node.set_meta(POP_REST_META, rest)
	node.scale = rest * Vector3(0.28, 0.08, 0.28)
	var t := start_pop(node)
	t.set_parallel(false)
	t.tween_property(node, ^"scale", rest * Vector3(1.18, 0.62, 1.18), 0.07)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(node, ^"scale", rest * Vector3(0.86, 1.22, 0.86), 0.09)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(node, ^"scale", rest, 0.32)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


static func _smoke_ring(node: Node3D, at: Vector3) -> void:
	var host := _fx_host(node)
	if host == null:
		return
	var root := Node3D.new()
	root.name = "PlaceSmoke"
	host.add_child(root)
	root.global_position = at + Vector3(0.0, 0.04, 0.0)
	var fx := _make_ring()
	root.add_child(fx)
	fx.emitting = true
	fx.restart()
	var life := fx.lifetime + 0.15
	host.get_tree().create_timer(life).timeout.connect(func() -> void:
		if is_instance_valid(root):
			root.queue_free()
	)


static func _fx_host(node: Node3D) -> Node:
	if WorldRuntime.current != null and WorldRuntime.current.local_fx != null:
		return WorldRuntime.current.local_fx
	return node.get_parent()


static func _make_ring() -> GPUParticles3D:
	var fx := GPUParticles3D.new()
	fx.name = "Ring"
	fx.amount = 36
	fx.lifetime = 0.85
	fx.one_shot = true
	fx.explosiveness = 1.0
	fx.randomness = 0.35
	fx.fixed_fps = 20
	fx.interpolate = true
	fx.local_coords = true
	fx.emitting = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fx.visibility_aabb = AABB(Vector3(-1.4, -0.2, -1.4), Vector3(2.8, 1.6, 2.8))
	fx.extra_cull_margin = 2.0

	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.11, 0.11)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = Color(0.82, 0.8, 0.76, 0.7)
	mesh.material = mat
	fx.draw_pass_1 = mesh

	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	proc.emission_ring_axis = Vector3.UP
	proc.emission_ring_height = 0.03
	proc.emission_ring_radius = 0.22
	proc.emission_ring_inner_radius = 0.16
	proc.direction = Vector3(0.0, 0.55, 0.0)
	proc.spread = 55.0
	proc.initial_velocity_min = 0.28
	proc.initial_velocity_max = 0.7
	proc.radial_accel_min = 1.6
	proc.radial_accel_max = 2.8
	proc.gravity = Vector3(0.0, 0.55, 0.0)
	proc.damping_min = 0.8
	proc.damping_max = 1.6
	proc.scale_min = 0.7
	proc.scale_max = 1.35
	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 0.35))
	scale_curve.add_point(Vector2(0.25, 1.0))
	scale_curve.add_point(Vector2(1.0, 1.55))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve
	proc.scale_curve = scale_tex
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.2, 0.6, 1.0])
	grad.colors = PackedColorArray([
		Color(0.88, 0.86, 0.8, 0.55),
		Color(0.76, 0.74, 0.7, 0.32),
		Color(0.66, 0.66, 0.64, 0.12),
		Color(0.58, 0.58, 0.56, 0.0),
	])
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	proc.color_ramp = ramp
	fx.process_material = proc
	return fx
