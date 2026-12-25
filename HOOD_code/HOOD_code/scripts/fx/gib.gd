class_name Gib
extends RigidBody3D

## A severed limb: local juice only. Never replicated, never saved, and it
## holds nothing of the body it came off (a shared baked mesh and the body's
## materials), so a cleared corpse leaves it alone. Built from the character's
## own triangles weighted to the limb's bones, baked once per model + limb
## ([method bake]) into the cut bone's space. Collides with the world only
## (layer 0), sleeps once it lies still, fades out after [constant LIFE];
## at most [constant MAX_LIVE] at once, oldest first.

const MAX_LIVE := 24
const LIFE := 17.0
const FADE := 1.2
const WORLD_MASK := 1 | 16
## Blood puffs behind a flying limb, then one splat where it comes down.
const TRAIL_PUFFS := 5
const TRAIL_GAP := 0.13
## Main-thread time a frame may spend making queued gibs (at least one is
## made each frame).
const PUMP_BUDGET_USEC := 1200
const CAP_RADIUS := {
	Dismember.HEAD: 0.062,
	Dismember.ARM_L: 0.052, Dismember.ARM_R: 0.052,
	Dismember.LEG_L: 0.078, Dismember.LEG_R: 0.078,
	Dismember.FOREARM_L: 0.043, Dismember.FOREARM_R: 0.043,
	Dismember.SHIN_L: 0.058, Dismember.SHIN_R: 0.058,
}

static var _live: Array[Gib] = []
## Mesh -> { key (limb bit | minus bits << 16) -> {"mesh": ArrayMesh, "aabb": AABB} }.
static var _bakes: Dictionary = {}
static var _cap_mesh: SphereMesh
static var _cap_mat: StandardMaterial3D
## Bakes done since the start (smoke: a second limb of the same kind is free).
static var bake_count := 0
## Limbs waiting to be thrown: [host, body mesh, skeleton, bit, minus, pose,
## velocity]. A blast taking 18 limbs off six bodies would build them all in
## its own frame; [method _pump] makes them over the next few instead.
static var _queue: Array = []
static var _pump_tree: SceneTree
## Slowest [method _pump] frame since the start (smoke).
static var worst_pump_usec := 0
## Instance uniform names of a body material (the property list is long).
static var _look_props: Dictionary = {}

var _meshes: Array[MeshInstance3D] = []


## Shared stump look, built once (a material made per limb would compile its
## shader on the kill).
static func warm() -> void:
	if _cap_mesh != null:
		return
	_cap_mesh = SphereMesh.new()
	_cap_mesh.radius = 1.0
	_cap_mesh.height = 2.0
	_cap_mesh.radial_segments = 6
	_cap_mesh.rings = 3
	_cap_mat = StandardMaterial3D.new()
	_cap_mat.albedo_color = Color(0.36, 0.02, 0.03)
	_cap_mat.roughness = 1.0
	_cap_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	_cap_mesh.material = _cap_mat


## The red end of a stump (unit sphere scaled to the limb).
static func make_cap(bit: int) -> MeshInstance3D:
	warm()
	var cap := MeshInstance3D.new()
	cap.mesh = _cap_mesh
	cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cap.scale = Vector3.ONE * float(CAP_RADIUS.get(bit, 0.05))
	return cap


static func live_count() -> int:
	return _live.size()


static func pending_count() -> int:
	return _queue.size()


## Like [method spawn], a few frames later at most: the limb is made by
## [method _pump] within [constant PUMP_BUDGET_USEC] a frame. A body freed
## meanwhile simply throws nothing.
static func request(host: Node, body_mesh: MeshInstance3D, skeleton: Skeleton3D, bit: int,
		minus: int, pose: Transform3D, velocity: Vector3) -> void:
	if host == null or not host.is_inside_tree() or body_mesh == null:
		return
	while _queue.size() >= MAX_LIVE:
		_queue.pop_front()
	_queue.append([host, body_mesh, skeleton, bit, minus, pose, velocity])
	if _pump_tree == null:
		_pump_tree = host.get_tree()
		_pump_tree.process_frame.connect(_pump)


static func _pump() -> void:
	var began := Time.get_ticks_usec()
	while not _queue.is_empty():
		var row: Array = _queue.pop_front()
		if is_instance_valid(row[0]) and is_instance_valid(row[1]) and is_instance_valid(row[2]):
			spawn(row[0], row[1], row[2], row[3], row[4], row[5], row[6])
		if Time.get_ticks_usec() - began >= PUMP_BUDGET_USEC:
			break
	worst_pump_usec = maxi(worst_pump_usec, Time.get_ticks_usec() - began)
	if _queue.is_empty() and _pump_tree != null:
		_pump_tree.process_frame.disconnect(_pump)
		_pump_tree = null


static func clear_all() -> void:
	_queue.clear()
	for gib: Gib in _live.duplicate():
		if is_instance_valid(gib):
			gib.queue_free()
	_live.clear()


## The triangles of [param source] that hang on [param bit]'s bones (without
## those of [param minus], limbs already gone), in the cut bone's space.
## Cached per mesh; {} when the limb has no triangles.
static func bake(source: Mesh, skin: Skin, skeleton: Skeleton3D, bit: int, minus: int = 0) -> Dictionary:
	if source == null or skin == null or skeleton == null:
		return {}
	var per: Dictionary = _bakes.get(source, {})
	var key := bit | (minus << 16)
	if per.has(key):
		return per[key]
	_bakes[source] = per
	bake_count += 1
	var cut := skeleton.find_bone(String(Dismember.CUT_BONE.get(bit, "")))
	var out := {}
	per[key] = out
	if cut < 0:
		return out
	var gone := PackedByteArray()
	gone.resize(skeleton.get_bone_count())
	for other: int in Dismember.BITS:
		if minus & other:
			var idx := skeleton.find_bone(String(Dismember.CUT_BONE[other]))
			if idx >= 0:
				_mark_chain(skeleton, idx, gone, 1)
	var chain := PackedByteArray()
	chain.resize(skeleton.get_bone_count())
	_mark_chain(skeleton, cut, chain, 1)
	# Skin bind -> in the chain; the cut bone's bind takes mesh space to it.
	var bind_in := PackedByteArray()
	bind_in.resize(skin.get_bind_count())
	var to_bone := Transform3D.IDENTITY
	var found := false
	for b in skin.get_bind_count():
		var bone := skin.get_bind_bone(b)
		if bone < 0:
			bone = skeleton.find_bone(String(skin.get_bind_name(b)))
		if bone < 0:
			continue
		bind_in[b] = 1 if chain[bone] == 1 and gone[bone] == 0 else 0
		if bone == cut:
			to_bone = skin.get_bind_pose(b)
			found = true
	if not found:
		to_bone = skeleton.get_bone_global_rest(cut).affine_inverse()
	var normal_basis := to_bone.basis.orthonormalized()
	var mesh := ArrayMesh.new()
	var bounds := AABB()
	var any := false
	for s in source.get_surface_count():
		var arrays := source.surface_get_arrays(s)
		if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null or arrays[Mesh.ARRAY_BONES] == null:
			continue
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var per_vert := bones.size() / maxi(verts.size(), 1)
		var share := PackedFloat32Array()
		share.resize(verts.size())
		for v in verts.size():
			var sum := 0.0
			for k in per_vert:
				var b := bones[v * per_vert + k]
				if b < bind_in.size() and bind_in[b] == 1:
					sum += weights[v * per_vert + k]
			share[v] = sum
		var index: PackedInt32Array
		if arrays[Mesh.ARRAY_INDEX] != null:
			index = arrays[Mesh.ARRAY_INDEX]
		else:
			index.resize(verts.size())
			for v in verts.size():
				index[v] = v
		var remap := PackedInt32Array()
		remap.resize(verts.size())
		remap.fill(-1)
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		var out_v := PackedVector3Array()
		var out_n := PackedVector3Array()
		var out_uv := PackedVector2Array()
		var out_c := PackedColorArray()
		var out_i := PackedInt32Array()
		for t in range(0, index.size() - 2, 3):
			# A triangle goes with the limb when most of it hangs on the chain.
			if share[index[t]] + share[index[t + 1]] + share[index[t + 2]] <= 1.5:
				continue
			for k in 3:
				var v := index[t + k]
				if remap[v] < 0:
					remap[v] = out_v.size()
					var p := to_bone * verts[v]
					out_v.append(p)
					if any:
						bounds = bounds.expand(p)
					else:
						bounds = AABB(p, Vector3.ZERO)
						any = true
					if not normals.is_empty():
						out_n.append((normal_basis * normals[v]).normalized())
					if not uvs.is_empty():
						out_uv.append(uvs[v])
					if not colors.is_empty():
						out_c.append(colors[v])
				out_i.append(remap[v])
		if out_i.is_empty():
			continue
		var made := []
		made.resize(Mesh.ARRAY_MAX)
		made[Mesh.ARRAY_VERTEX] = out_v
		if not out_n.is_empty():
			made[Mesh.ARRAY_NORMAL] = out_n
		if not out_uv.is_empty():
			made[Mesh.ARRAY_TEX_UV] = out_uv
		if not out_c.is_empty():
			made[Mesh.ARRAY_COLOR] = out_c
		made[Mesh.ARRAY_INDEX] = out_i
		var at := mesh.get_surface_count()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, made)
		# Which source surface this came from (materials are the body's).
		mesh.surface_set_name(at, str(s))
	if not any:
		return out
	out["mesh"] = mesh
	out["aabb"] = bounds
	return out


static func _mark_chain(skeleton: Skeleton3D, root: int, into: PackedByteArray, value: int) -> void:
	into[root] = value
	for child: int in skeleton.get_bone_children(root):
		_mark_chain(skeleton, child, into, value)


## Throws the limb [param bit] of [param body_mesh] from [param pose] (the cut
## bone's world transform, scale and all) at [param velocity]. Local only.
static func spawn(host: Node, body_mesh: MeshInstance3D, skeleton: Skeleton3D, bit: int,
		minus: int, pose: Transform3D, velocity: Vector3) -> Gib:
	if host == null or not host.is_inside_tree() or body_mesh == null:
		return null
	var baked := bake(body_mesh.mesh, body_mesh.skin, skeleton, bit, minus)
	if baked.is_empty():
		return null
	while _live.size() >= MAX_LIVE:
		var oldest: Gib = _live.pop_front()
		if is_instance_valid(oldest):
			oldest.queue_free()
	var gib := Gib.new()
	gib.collision_layer = 0
	gib.collision_mask = WORLD_MASK
	gib.mass = 3.0
	gib.can_sleep = true
	gib.linear_damp = 0.15
	gib.angular_damp = 1.2
	var size := pose.basis.get_scale()
	var bounds: AABB = baked["aabb"]
	var visual := MeshInstance3D.new()
	var limb: ArrayMesh = baked["mesh"]
	visual.mesh = limb
	visual.scale = size
	for s in limb.get_surface_count():
		var from := int(limb.surface_get_name(s))
		visual.set_surface_override_material(s, body_mesh.get_active_material(from))
	# The body's look (skin, shirt, jeans...) rides on instance uniforms.
	var look_key: Variant = body_mesh.get_active_material(0)
	if not _look_props.has(look_key):
		var names := PackedStringArray()
		for prop: Dictionary in body_mesh.get_property_list():
			var prop_name := String(prop.get("name", ""))
			if prop_name.begins_with("instance_shader_parameters/"):
				names.append(prop_name)
		_look_props[look_key] = names
	for prop_name: String in _look_props[look_key]:
		var value: Variant = body_mesh.get(prop_name)
		if value != null:
			visual.set(prop_name, value)
	visual.layers = body_mesh.layers
	gib.add_child(visual)
	gib._meshes.append(visual)
	var cap := make_cap(bit)
	cap.scale *= size
	gib.add_child(cap)
	gib._meshes.append(cap)
	var extent := bounds.size * size
	var capsule := CapsuleShape3D.new()
	capsule.radius = clampf(maxf(extent.x, extent.z) * 0.5, 0.04, 0.16)
	capsule.height = maxf(extent.y, capsule.radius * 2.0 + 0.01)
	var shape := CollisionShape3D.new()
	shape.shape = capsule
	shape.position = bounds.get_center() * size
	gib.add_child(shape)
	host.add_child(gib)
	gib.global_transform = Transform3D(pose.basis.orthonormalized(), pose.origin)
	gib.reset_physics_interpolation()
	gib.linear_velocity = velocity
	gib.angular_velocity = Vector3(randf_range(-7.0, 7.0), randf_range(-4.0, 4.0), randf_range(-7.0, 7.0))
	_live.append(gib)
	gib._begin(velocity)
	return gib


func _begin(velocity: Vector3) -> void:
	BloodBurst.burst(get_parent(), global_position, velocity)
	var trail := create_tween()
	trail.set_loops(TRAIL_PUFFS)
	trail.tween_interval(TRAIL_GAP)
	trail.tween_callback(_puff)
	trail.finished.connect(_splat, CONNECT_ONE_SHOT)
	var life := create_tween()
	life.tween_interval(LIFE)
	life.tween_method(_set_fade, 0.0, 1.0, FADE)
	life.tween_callback(queue_free)


func _puff() -> void:
	if linear_velocity.length_squared() > 1.0:
		BloodBurst.burst(get_parent(), global_position, -linear_velocity, 0.6)


func _splat() -> void:
	var space := get_world_3d().direct_space_state if is_inside_tree() else null
	if space == null:
		return
	var params := PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * 0.2, global_position + Vector3.DOWN * 1.2)
	params.collision_mask = WORLD_MASK
	var hit := space.intersect_ray(params)
	if not hit.is_empty():
		BloodDecals.splat(get_parent(), hit.position, hit.normal,
			randf_range(0.45, 0.8), randi() & 0xffff)


## Instance transparency, like a cleared body: no material is built.
func _set_fade(amount: float) -> void:
	for mesh: MeshInstance3D in _meshes:
		mesh.transparency = amount


func _exit_tree() -> void:
	_live.erase(self)
