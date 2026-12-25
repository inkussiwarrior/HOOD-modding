class_name CanabisFx
extends Object

## Soil (brown) and growth (green) bursts, plus the shared placement punch.


static func punch(node: Node3D) -> void:
	PlacementFx.play(node)


static func soil(node: Node3D) -> void:
	punch(node)
	_burst(node, Color(0.42, 0.28, 0.14), Color(0.22, 0.14, 0.08), 0.22)


static func grow(node: Node3D) -> void:
	punch(node)
	_burst(node, Color(0.38, 0.86, 0.32), Color(0.12, 0.42, 0.16), 0.55)


static func _burst(node: Node3D, from: Color, to: Color, lift: float) -> void:
	if node == null or not node.is_inside_tree():
		return
	var host: Node = WorldRuntime.current.local_fx \
		if WorldRuntime.current != null and WorldRuntime.current.local_fx != null \
		else node.get_parent()
	if host == null:
		return
	var root := Node3D.new()
	root.name = "CanabisBurst"
	host.add_child(root)
	root.global_position = node.global_position + Vector3.UP * 0.18
	var fx := CPUParticles3D.new()
	fx.amount = 22
	fx.lifetime = 0.7
	fx.one_shot = true
	fx.explosiveness = 0.92
	fx.randomness = 0.4
	fx.emitting = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.028, 0.028, 0.028)
	fx.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = from
	fx.material_override = mat
	fx.direction = Vector3.UP
	fx.spread = 48.0
	fx.gravity = Vector3(0.0, 1.6, 0.0)
	fx.initial_velocity_min = 0.35
	fx.initial_velocity_max = 1.15
	fx.scale_amount_min = 0.45
	fx.scale_amount_max = 1.1
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	grad.colors = PackedColorArray([
		Color(from.r, from.g, from.b, 1.0),
		Color(to.r, to.g, to.b, 0.55),
		Color(to.r, to.g, to.b, 0.0),
	])
	fx.color_ramp = grad
	root.add_child(fx)
	fx.emitting = true
	host.get_tree().create_timer(0.85 + lift * 0.2).timeout.connect(func() -> void:
		if is_instance_valid(root):
			root.queue_free()
	)
