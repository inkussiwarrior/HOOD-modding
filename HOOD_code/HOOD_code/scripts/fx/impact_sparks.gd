class_name ImpactSparks
extends Object

## Short local spark burst at a world point. Parent under LocalFx so the
## effect outlives the bullet that spawned it.

## Built once and shared by every burst (one per bullet impact).
static var _mat: StandardMaterial3D
static var _dust_mesh: BoxMesh
static var _ramp: Gradient
static var _shard_meshes: Array[BoxMesh] = []
## Spent bursts ready for reuse ([method _acquire]), at most [constant POOL_MAX].
const POOL_MAX := 24
static var _pool: Array = []
static var _rng: RandomNumberGenerator


static func burst(host: Node, at: Vector3, normal: Vector3) -> void:
	if host == null or not host.is_inside_tree():
		return
	var n := normal
	if n.length_squared() < 0.0001:
		n = Vector3.UP
	else:
		n = n.normalized()
	var root := _acquire(host)
	root.global_position = at + n * 0.02
	var up := Vector3.UP
	if absf(n.dot(up)) > 0.92:
		up = Vector3.FORWARD
	root.look_at(root.global_position + n, up)
	root.reset_physics_interpolation()

	var dust := root.get_child(0) as CPUParticles3D
	dust.restart()
	_shards(root)
	host.get_tree().create_timer(0.35).timeout.connect(ImpactSparks._release.bind(root), CONNECT_ONE_SHOT)


## A spent burst from the pool under [param host] (its dust built), or a new one.
## Each impact used to build and free 8 nodes on every peer (a shotgun blast 64).
static func _acquire(host: Node) -> Node3D:
	while not _pool.is_empty():
		var kept: Variant = _pool.pop_back()
		if not is_instance_valid(kept):
			continue
		var old := kept as Node3D
		if old.get_parent() == host and old.is_inside_tree():
			old.visible = true
			return old
		old.queue_free()
	var root := Node3D.new()
	root.name = "BulletSparks"
	host.add_child(root)
	root.add_child(_particles(18, 0.22))
	return root


static func _release(root: Variant) -> void:
	if not is_instance_valid(root):
		return
	var node := root as Node3D
	if _pool.size() >= POOL_MAX or not node.is_inside_tree():
		node.queue_free()
		return
	node.visible = false
	_pool.append(node)


static func _material() -> StandardMaterial3D:
	if _mat != null:
		return _mat
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.vertex_color_use_as_albedo = true
	mat.disable_fog = true
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.82, 0.28)
	mat.emission_energy_multiplier = 5.2
	mat.albedo_color = Color(2.6, 1.9, 0.7, 1.0)
	_mat = mat
	return mat


static func _particles(count: int, life: float) -> CPUParticles3D:
	var fx := CPUParticles3D.new()
	fx.amount = count
	fx.lifetime = life
	fx.one_shot = true
	fx.explosiveness = 1.0
	fx.randomness = 0.55
	fx.local_coords = true
	fx.emitting = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fx.extra_cull_margin = 6.0
	if _dust_mesh == null:
		_dust_mesh = BoxMesh.new()
		_dust_mesh.size = Vector3(0.01, 0.01, 0.026)
	fx.mesh = _dust_mesh
	fx.material_override = _material()
	fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	fx.emission_sphere_radius = 0.018
	fx.direction = Vector3(0.0, 0.35, -1.0)
	fx.spread = 52.0
	fx.gravity = Vector3(0.0, -12.0, 0.0)
	fx.initial_velocity_min = 2.2
	fx.initial_velocity_max = 5.4
	fx.scale_amount_min = 0.4
	fx.scale_amount_max = 0.85
	fx.color = Color(3.0, 2.2, 0.7, 1.0)
	if _ramp == null:
		_ramp = Gradient.new()
		_ramp.offsets = PackedFloat32Array([0.0, 0.18, 0.55, 1.0])
		_ramp.colors = PackedColorArray([
			Color(4.0, 3.6, 2.0, 1.0),
			Color(3.0, 1.5, 0.15, 1.0),
			Color(1.6, 0.35, 0.0, 0.75),
			Color(0.0, 0.0, 0.0, 0.0),
		])
	fx.color_ramp = _ramp
	return fx


static func _shard_mesh(rng: RandomNumberGenerator) -> BoxMesh:
	if _shard_meshes.is_empty():
		for _i in 5:
			var box := BoxMesh.new()
			box.size = Vector3(
				rng.randf_range(0.006, 0.012),
				rng.randf_range(0.005, 0.01),
				rng.randf_range(0.016, 0.034))
			_shard_meshes.append(box)
	return _shard_meshes[rng.randi() % _shard_meshes.size()]


## A pooled burst's shards are its children after the dust: reused, put back
## to full size, sent off again.
static func _shards(root: Node3D) -> void:
	var mat := _material()
	var rng := _rng
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
		_rng = rng
	for i in 6:
		var shard := root.get_child(i + 1) as MeshInstance3D if root.get_child_count() > i + 1 else null
		if shard == null:
			shard = MeshInstance3D.new()
			shard.mesh = _shard_mesh(rng)
			shard.material_override = mat
			shard.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(shard)
		shard.scale = Vector3.ONE
		shard.position = Vector3(
			rng.randf_range(-0.03, 0.03),
			rng.randf_range(-0.015, 0.04),
			rng.randf_range(-0.02, 0.02))
		shard.rotation = Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)
		var dest := shard.position + Vector3(
			rng.randf_range(-0.16, 0.16),
			rng.randf_range(0.03, 0.2),
			rng.randf_range(-0.32, -0.06))
		var tw := root.create_tween()
		tw.set_parallel(true)
		tw.tween_property(shard, ^"position", dest, 0.22)\
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(shard, ^"scale", Vector3.ZERO, 0.22)\
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
