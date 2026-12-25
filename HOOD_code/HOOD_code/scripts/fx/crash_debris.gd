class_name CrashDebris
extends Node3D

## Bits of car flying off in a crash: chunks of body panel in the car's paint
## and dark plastic, a few glass glints, and a short puff of dust and smoke.
## Local juice only: nothing detaches, nothing is replicated or saved, no
## physics bodies. Every machine spawns it from its own dent hit
## ([method VehicleDents.strike]: the simulating machine's contact, or a
## remote car's streamed speed drop), so every peer sees the crashes it sees
## dents for.
##
## The same burst in another [enum Look] serves the things a car knocks over
## ([method burst_at]): wire bits off a metal fence ([constant Look.METAL]),
## concrete and metal rubble where a fallen pole strikes the road
## ([constant Look.RUBBLE]). Same pool, meshes and materials: only the chunk
## colours and sizes and the glint / dust share differ.
##
## One burst is three MultiMesh layers (chunks, glints, puffs) on a single
## node, simulated in [method _process] (gravity, a bounce or two on the
## floor under the hit, shrink out) and asleep (hidden, no process) once spent.
## At most [constant POOL_MAX] bursts ever exist: a new crash takes an idle one
## or the oldest. Meshes and materials are shared statics, built and drawn
## once during the load ([method warm_instance]).

const DUST_SHADER_PATH := "res://shaders/crash_dust.gdshader"
## Bursts that may exist at once; the oldest live one is reused past that.
const POOL_MAX := 6
## Per-burst instance caps (a full-strength crash).
const CHUNKS_MAX := 40
const GLINTS_MAX := 16
const PUFFS_MAX := 10
## Counts at the weakest dent ([constant VehicleDents.MIN_DV]) and the hardest.
const CHUNKS_MIN := 10
const GLINTS_MIN := 3
const PUFFS_MIN := 4
## At most one burst per car this often (a crash's rebound touches again).
const COOL_MSEC := 450
## Nothing is spawned this far from the camera (m).
const FAR := 70.0
const GRAVITY := 13.0
## Share of the vertical speed a chunk keeps on a bounce, and of its slide.
const BOUNCE := 0.32
const SLIDE := 0.55
## Seconds a chunk shrinks away at the end of its life.
const SHRINK := 0.35
## Share of chunks in the car's paint (the rest dark plastic and trim).
const PAINT_SHARE := 0.62
const PLASTIC := Color(0.07, 0.07, 0.08)
const TRIM := Color(0.55, 0.56, 0.58)
const CHARRED := Color(0.1, 0.085, 0.075)
## Fallback paint when a livery has no readable pixels.
const PAINT_FALLBACK := Color(0.45, 0.45, 0.47)
const DUST := Color(0.56, 0.52, 0.46)
const SMOKE := Color(0.24, 0.23, 0.22)
## Galvanised wire and tube (metal fences), and the road a pole lands on.
const STEEL := Color(0.5, 0.52, 0.54)
const STEEL_DARK := Color(0.2, 0.21, 0.22)
const CONCRETE := Color(0.47, 0.46, 0.43)
## Share of a car burst's glints and puffs each [enum Look] keeps.
const GLINT_SHARE: Array[float] = [1.0, 0.4, 0.3]
const PUFF_SHARE: Array[float] = [1.0, 0.8, 1.0]

## What the chunks are: bits of the car, wire and tube off a metal fence, or
## concrete and metal off the road and a fallen pole.
enum Look { CAR, METAL, RUBBLE }

static var _chunk_mesh: BoxMesh
static var _glint_mesh: BoxMesh
static var _puff_mesh: QuadMesh
static var _chunk_mat: StandardMaterial3D
static var _glint_mat: StandardMaterial3D
static var _puff_mat: ShaderMaterial
## Every burst node made (idle and live), at most [constant POOL_MAX].
static var _bursts: Array[CrashDebris] = []
## Paint texture path -> its body colour ([method paint_tone]).
static var _tones: Dictionary = {}
static var _rng: RandomNumberGenerator
## Bursts started since launch (smoke).
static var started := 0

var _chunks: MultiMeshInstance3D
var _glints: MultiMeshInstance3D
var _puffs: MultiMeshInstance3D
var _live := false
## Where the burst started (world).
var origin := Vector3.ZERO
var look := Look.CAR
var _began_msec := 0
var _floor := 0.0
var _age := 0.0
var _end := 0.0
## Per instance: position, velocity, spin axis, size; spin speed, angle, life.
var _c_pos := PackedVector3Array()
var _c_vel := PackedVector3Array()
var _c_axis := PackedVector3Array()
var _c_size := PackedVector3Array()
var _c_spin := PackedFloat32Array()
var _c_ang := PackedFloat32Array()
var _c_life := PackedFloat32Array()
var _c_tint := PackedColorArray()
var _g_pos := PackedVector3Array()
var _g_vel := PackedVector3Array()
var _g_axis := PackedVector3Array()
var _g_spin := PackedFloat32Array()
var _g_ang := PackedFloat32Array()
var _g_life := PackedFloat32Array()
var _p_pos := PackedVector3Array()
var _p_vel := PackedVector3Array()
var _p_from := PackedFloat32Array()
var _p_to := PackedFloat32Array()
var _p_life := PackedFloat32Array()
var _p_tint := PackedColorArray()
var _p_seed := PackedFloat32Array()
## Scratch piece for [method _fall] (packed arrays pass by value).
var _sp := Vector3.ZERO
var _sv := Vector3.ZERO


## A crash at [param at] (world) on [param car], the body pushed along
## [param dir]; [param strength] 0..1 (the dent's depth share) scales the
## count, size and speed. Off camera range or with the car hidden: nothing.
## [param through]: the car goes on at speed (it knocked something over), so
## the pieces carry more of its speed and stay in the driver's view.
static func burst(car: Vehicle, at: Vector3, dir: Vector3, strength: float, through: bool = false) -> CrashDebris:
	if car == null or not car.is_inside_tree() or not at.is_finite() or not dir.is_finite():
		return null
	if not car._mesh_shown or not car.is_visible_in_tree():
		return null
	var cam := car.get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_to(at) > FAR:
		return null
	var host := _host_for(car)
	if host == null:
		return null
	var fx := _acquire(host)
	if fx == null:
		return null
	var tone := CHARRED if car.is_wrecked() else paint_tone(car.paint_path)
	var carry := car.linear_velocity if car.is_multiplayer_authority() else Vector3.ZERO
	fx._start(at, dir, clampf(strength, 0.0, 1.0), tone, _carry(carry, through))
	started += 1
	return fx


## A burst with no car in it, at [param at] (world) near [param ctx] (any
## node in the world: the thing struck), thrown along [param dir];
## [param strength] 0..1. [param carry] is the velocity of what struck it
## (a car driving on through), zero for something that just fell there.
## Nothing beyond camera range.
static func burst_at(ctx: Node3D, at: Vector3, dir: Vector3, strength: float, how: Look = Look.RUBBLE,
		carry: Vector3 = Vector3.ZERO) -> CrashDebris:
	if ctx == null or not ctx.is_inside_tree() or not at.is_finite() or not dir.is_finite():
		return null
	var cam := ctx.get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_to(at) > FAR:
		return null
	var host := _host_for(ctx)
	if host == null:
		return null
	var fx := _acquire(host)
	if fx == null:
		return null
	fx._start(at, dir, clampf(strength, 0.0, 1.0), PAINT_FALLBACK, _carry(carry, true), how)
	started += 1
	return fx


## The speed the pieces inherit from a car going [param vel]: a crash's
## leftover, or most of it when the car drives on [param through] what it
## knocked over, so the pieces travel with it for a moment.
static func _carry(vel: Vector3, through: bool) -> Vector3:
	if not vel.is_finite():
		return Vector3.ZERO
	vel.y = 0.0
	return vel.limit_length(14.0) * 0.6 if through else vel.limit_length(6.0) * 0.35


## A burst drawn once with every shared look, for the load's compile-ahead
## ([method BuildController.warm_ghost_looks]); the first crash otherwise
## compiled the dust shader and both instanced pipelines in its frame.
static func warm_instance() -> Node3D:
	var fx := CrashDebris.new()
	fx.name = "CrashDebrisWarm"
	fx._build()
	# Drawn where the warm holder is, not at the world origin.
	fx.top_level = false
	for layer: MultiMeshInstance3D in [fx._chunks, fx._glints, fx._puffs]:
		layer.multimesh.visible_instance_count = 1
		layer.multimesh.set_instance_transform(0, Transform3D(Basis.IDENTITY * 0.5, Vector3.ZERO))
		layer.multimesh.set_instance_color(0, Color(1.0, 1.0, 1.0, 0.8))
		if layer.multimesh.use_custom_data:
			layer.multimesh.set_instance_custom_data(0, Color(0.3, 0.2, 0.0, 0.0))
	fx.visible = true
	return fx


## The body colour of a car livery: the most common colour of the texture
## (cars are mostly paint), averaged within its bucket. Cached per path.
static func paint_tone(path: String) -> Color:
	if path.is_empty():
		return PAINT_FALLBACK
	if _tones.has(path):
		return _tones[path]
	var tone := PAINT_FALLBACK
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	var img: Image = tex.get_image() if tex != null else null
	if img != null and not img.is_empty():
		if img.is_compressed():
			img.decompress()
		if not img.is_compressed():
			img.convert(Image.FORMAT_RGB8)
			img.resize(32, 32, Image.INTERPOLATE_NEAREST)
			var data := img.get_data()
			var counts := PackedInt32Array()
			counts.resize(512)
			var sums := PackedInt32Array()
			sums.resize(512 * 3)
			for i in range(0, data.size() - 2, 3):
				var key := ((data[i] >> 5) << 6) | ((data[i + 1] >> 5) << 3) | (data[i + 2] >> 5)
				counts[key] += 1
				sums[key * 3] += data[i]
				sums[key * 3 + 1] += data[i + 1]
				sums[key * 3 + 2] += data[i + 2]
			var best := 0
			for key in 512:
				if counts[key] > counts[best]:
					best = key
			var n := float(maxi(counts[best], 1)) * 255.0
			if counts[best] > 0:
				tone = Color(sums[best * 3] / n, sums[best * 3 + 1] / n, sums[best * 3 + 2] / n)
	_tones[path] = tone
	return tone


## Live bursts right now (smoke).
static func live_count() -> int:
	var n := 0
	for fx: CrashDebris in _bursts:
		if is_instance_valid(fx) and fx._live:
			n += 1
	return n


static func pool_size() -> int:
	return _bursts.size()


static func _host_for(car: Node) -> Node:
	var world := WorldRuntime.current
	if world != null and is_instance_valid(world) and world.is_inside_tree():
		return world.local_fx if world.local_fx != null else world
	return car.get_parent()


## An idle burst under [param host], a new one while under the cap, else the
## oldest live one (restarted).
static func _acquire(host: Node) -> CrashDebris:
	var oldest: CrashDebris = null
	for i in range(_bursts.size() - 1, -1, -1):
		var fx := _bursts[i]
		if not is_instance_valid(fx) or not fx.is_inside_tree() or fx.get_parent() != host:
			if is_instance_valid(fx):
				fx.queue_free()
			_bursts.remove_at(i)
			continue
		if not fx._live:
			return fx
		if oldest == null or fx._began_msec < oldest._began_msec:
			oldest = fx
	if _bursts.size() < POOL_MAX:
		var made := CrashDebris.new()
		made.name = "CrashDebris"
		made._build()
		host.add_child(made)
		_bursts.append(made)
		return made
	return oldest


static func _assets() -> void:
	if _chunk_mat != null:
		return
	_chunk_mesh = BoxMesh.new()
	_chunk_mesh.size = Vector3.ONE
	_glint_mesh = BoxMesh.new()
	_glint_mesh.size = Vector3(0.07, 0.008, 0.05)
	_puff_mesh = QuadMesh.new()
	_puff_mesh.size = Vector2.ONE
	_chunk_mat = StandardMaterial3D.new()
	_chunk_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	_chunk_mat.vertex_color_use_as_albedo = true
	_chunk_mat.vertex_color_is_srgb = true
	_chunk_mat.roughness = 0.55
	_chunk_mat.metallic = 0.15
	_chunk_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_chunk_mesh.material = _chunk_mat
	_glint_mat = StandardMaterial3D.new()
	_glint_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glint_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_glint_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glint_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_glint_mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	_glint_mat.vertex_color_use_as_albedo = true
	_glint_mat.disable_fog = true
	_glint_mesh.material = _glint_mat
	_puff_mat = ShaderMaterial.new()
	_puff_mat.shader = load(DUST_SHADER_PATH) as Shader
	_puff_mesh.material = _puff_mat
	_rng = RandomNumberGenerator.new()
	_rng.randomize()


func _build() -> void:
	_assets()
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	visible = false
	set_process(false)
	_chunks = _layer(&"Chunks", _chunk_mesh, CHUNKS_MAX, false, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
	_glints = _layer(&"Glints", _glint_mesh, GLINTS_MAX, false, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	_puffs = _layer(&"Puffs", _puff_mesh, PUFFS_MAX, true, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	_c_pos.resize(CHUNKS_MAX)
	_c_vel.resize(CHUNKS_MAX)
	_c_axis.resize(CHUNKS_MAX)
	_c_size.resize(CHUNKS_MAX)
	_c_spin.resize(CHUNKS_MAX)
	_c_ang.resize(CHUNKS_MAX)
	_c_life.resize(CHUNKS_MAX)
	_c_tint.resize(CHUNKS_MAX)
	_g_pos.resize(GLINTS_MAX)
	_g_vel.resize(GLINTS_MAX)
	_g_axis.resize(GLINTS_MAX)
	_g_spin.resize(GLINTS_MAX)
	_g_ang.resize(GLINTS_MAX)
	_g_life.resize(GLINTS_MAX)
	_p_pos.resize(PUFFS_MAX)
	_p_vel.resize(PUFFS_MAX)
	_p_from.resize(PUFFS_MAX)
	_p_to.resize(PUFFS_MAX)
	_p_life.resize(PUFFS_MAX)
	_p_tint.resize(PUFFS_MAX)
	_p_seed.resize(PUFFS_MAX)


func _layer(layer_name: StringName, mesh: Mesh, count: int, custom: bool,
		shadow: GeometryInstance3D.ShadowCastingSetting) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = custom
	mm.mesh = mesh
	mm.instance_count = count
	mm.visible_instance_count = 0
	var node := MultiMeshInstance3D.new()
	node.name = layer_name
	node.multimesh = mm
	node.cast_shadow = shadow
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(node)
	return node


func _start(at: Vector3, dir: Vector3, t: float, paint: Color, carry: Vector3, how: Look = Look.CAR) -> void:
	var rng := _rng
	look = how
	var push := dir
	push.y = 0.0
	push = push.normalized() if push.length_squared() > 0.0001 else Vector3.FORWARD
	var side := push.cross(Vector3.UP).normalized()
	_floor = _floor_under(at)
	_age = 0.0
	_end = 0.0
	_live = true
	origin = at
	_began_msec = Time.get_ticks_msec()
	global_transform = Transform3D.IDENTITY
	var reach := lerpf(3.5, 7.5, t)
	# Where any piece can get to (instances are in world space): the cull box.
	var box := AABB(Vector3(at.x - reach, _floor - 0.5, at.z - reach),
		Vector3(reach * 2.0, maxf(at.y - _floor, 0.0) + reach + 1.0, reach * 2.0))

	var speed := lerpf(3.2, 8.5, t)
	var n := roundi(lerpf(CHUNKS_MIN, CHUNKS_MAX, t))
	var mm := _chunks.multimesh
	mm.visible_instance_count = n
	for i in n:
		_c_pos[i] = at + push * 0.15 + _jitter(rng, 0.22)
		_c_vel[i] = _spray(rng, push, side, speed) + carry
		_c_axis[i] = _jitter(rng, 1.0).normalized() if i % 7 else Vector3.UP
		_c_spin[i] = rng.randf_range(6.0, 18.0)
		_c_ang[i] = rng.randf() * TAU
		_c_life[i] = rng.randf_range(1.1, 2.1)
		var roll := rng.randf()
		var tint: Color
		if how == Look.METAL:
			if roll < 0.7:
				# A length of wire or tube.
				_c_size[i] = Vector3(rng.randf_range(0.16, lerpf(0.36, 0.6, t)), rng.randf_range(0.02, 0.032),
					rng.randf_range(0.02, 0.04))
				tint = STEEL.lightened(rng.randf_range(0.0, 0.3))
			else:
				# A scrap of mesh.
				var bit := rng.randf_range(0.09, lerpf(0.16, 0.24, t))
				_c_size[i] = Vector3(bit, 0.014, bit * rng.randf_range(0.6, 1.3))
				tint = STEEL_DARK.lightened(rng.randf_range(0.0, 0.25))
		elif how == Look.RUBBLE:
			if roll < 0.72:
				# A lump of road or kerb.
				var stone := rng.randf_range(0.04, lerpf(0.09, 0.17, t))
				_c_size[i] = Vector3(stone * rng.randf_range(0.8, 1.5), stone * rng.randf_range(0.5, 1.0),
					stone * rng.randf_range(0.7, 1.3))
				tint = CONCRETE.lightened(rng.randf_range(0.0, 0.18)) if rng.randf() < 0.6 					else CONCRETE.darkened(rng.randf_range(0.1, 0.4))
			else:
				# A sliver off the pole.
				_c_size[i] = Vector3(rng.randf_range(0.1, 0.26), 0.016, rng.randf_range(0.02, 0.045))
				tint = STEEL_DARK.lightened(rng.randf_range(0.0, 0.3))
		elif roll < PAINT_SHARE:
			# Body panel: flat and wide, the car's paint, a touch of shade.
			var big := rng.randf_range(0.08, lerpf(0.18, 0.34, t))
			_c_size[i] = Vector3(big, rng.randf_range(0.012, 0.024), big * rng.randf_range(0.5, 0.95))
			tint = paint.lightened(rng.randf_range(0.08, 0.28)) if rng.randf() < 0.7 \
				else paint.darkened(rng.randf_range(0.0, 0.1))
		elif roll < 0.92:
			# Bumper / trim plastic: chunkier, dark.
			var lump := rng.randf_range(0.05, lerpf(0.1, 0.16, t))
			_c_size[i] = Vector3(lump * rng.randf_range(0.8, 1.6), lump, lump * rng.randf_range(0.6, 1.2))
			tint = PLASTIC.lightened(rng.randf_range(0.0, 0.1))
		else:
			# A strip of chrome / light trim.
			_c_size[i] = Vector3(rng.randf_range(0.14, 0.28), 0.016, 0.035)
			tint = TRIM
		_c_tint[i] = tint
		mm.set_instance_color(i, tint)
		_end = maxf(_end, _c_life[i])
	mm.custom_aabb = box

	n = roundi(lerpf(GLINTS_MIN, GLINTS_MAX, t) * GLINT_SHARE[how])
	mm = _glints.multimesh
	mm.visible_instance_count = n
	for i in n:
		_g_pos[i] = at + push * 0.15 + _jitter(rng, 0.18) + Vector3.UP * 0.15
		_g_vel[i] = _spray(rng, push, side, speed * 1.15) + carry
		_g_axis[i] = _jitter(rng, 1.0).normalized()
		_g_spin[i] = rng.randf_range(10.0, 26.0)
		_g_ang[i] = rng.randf() * TAU
		_g_life[i] = rng.randf_range(0.6, 1.2)
		_end = maxf(_end, _g_life[i])
	mm.custom_aabb = box

	n = roundi(lerpf(PUFFS_MIN, PUFFS_MAX, t) * PUFF_SHARE[how])
	mm = _puffs.multimesh
	mm.visible_instance_count = n
	for i in n:
		# Off the struck face, so a wall does not cut the puff in half.
		_p_pos[i] = at + push * rng.randf_range(0.5, 0.9) + _jitter(rng, 0.3)
		var out := _spray(rng, push, side, rng.randf_range(0.8, 2.2)) * 0.6
		out.y = absf(out.y) * 0.4 + 0.25
		out += push * 0.6
		_p_vel[i] = out + carry * 0.5
		_p_from[i] = rng.randf_range(0.5, 0.85) * lerpf(0.8, 1.2, t)
		_p_to[i] = rng.randf_range(1.7, 2.8) * lerpf(0.7, 1.3, t)
		_p_life[i] = rng.randf_range(1.0, 1.7) * lerpf(0.8, 1.2, t)
		# Smoke is the car's; a fence or the road only raises dust.
		var tone := DUST.lerp(SMOKE, rng.randf_range(0.0, 1.0) if how == Look.CAR and rng.randf() < 0.45 else 0.0)
		tone.a = rng.randf_range(0.75, 0.95) * lerpf(0.8, 1.0, t)
		_p_tint[i] = tone
		_p_seed[i] = rng.randf()
		_end = maxf(_end, _p_life[i])
	mm.custom_aabb = box

	visible = true
	set_process(true)
	_draw(0.0)


func _process(delta: float) -> void:
	_age += delta
	if _age >= _end:
		_sleep()
		return
	_draw(delta)


func _draw(delta: float) -> void:
	var mm := _chunks.multimesh
	var gone := Transform3D(Basis().scaled(Vector3.ZERO), Vector3(0.0, _floor - 1.0, 0.0))
	for i in mm.visible_instance_count:
		if _age >= _c_life[i]:
			mm.set_instance_transform(i, gone)
			continue
		var size := _c_size[i]
		_sp = _c_pos[i]
		_sv = _c_vel[i]
		var resting := _fall(delta, size.y * 0.5)
		_c_pos[i] = _sp
		_c_vel[i] = _sv
		if not resting:
			_c_ang[i] += _c_spin[i] * delta
		else:
			_c_spin[i] *= 0.9
		var shrink := clampf((_c_life[i] - _age) / SHRINK, 0.0, 1.0)
		mm.set_instance_transform(i, Transform3D(
			Basis(_c_axis[i], _c_ang[i]).scaled_local(size * shrink), _c_pos[i]))
	mm = _glints.multimesh
	for i in mm.visible_instance_count:
		if _age >= _g_life[i]:
			mm.set_instance_transform(i, gone)
			continue
		_sp = _g_pos[i]
		_sv = _g_vel[i]
		_fall(delta, 0.005)
		_g_pos[i] = _sp
		_g_vel[i] = _sv
		_g_ang[i] += _g_spin[i] * delta
		var left := clampf((_g_life[i] - _age) / 0.25, 0.0, 1.0)
		# Glass catches the light as it tumbles.
		var flash := 0.35 + 0.65 * absf(sin(_g_ang[i] * 1.7))
		mm.set_instance_transform(i, Transform3D(Basis(_g_axis[i], _g_ang[i]), _g_pos[i]))
		mm.set_instance_color(i, Color(1.5 * flash, 1.75 * flash, 2.0 * flash, left))
	mm = _puffs.multimesh
	for i in mm.visible_instance_count:
		var k := _age / _p_life[i]
		if k >= 1.0:
			mm.set_instance_transform(i, gone)
			continue
		var drift := _p_vel[i] * maxf(1.0 - 2.4 * delta, 0.0)
		drift.y += 0.5 * delta
		_p_vel[i] = drift
		_p_pos[i] += drift * delta
		var grow := lerpf(_p_from[i], _p_to[i], 1.0 - (1.0 - k) * (1.0 - k))
		var tint := _p_tint[i]
		tint.a *= (1.0 - k) * minf(k * 8.0 + 0.3, 1.0)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * grow), _p_pos[i]))
		mm.set_instance_color(i, tint)
		mm.set_instance_custom_data(i, Color(_p_seed[i], k, 0.0, 0.0))


## Gravity and the floor for the piece in [member _sp] / [member _sv]; true
## once it lies on the floor.
func _fall(delta: float, half: float) -> bool:
	var v := _sv
	var p := _sp
	var ground := _floor + half
	if p.y <= ground + 0.001 and absf(v.y) < 0.05:
		v.x *= maxf(1.0 - 6.0 * delta, 0.0)
		v.z *= maxf(1.0 - 6.0 * delta, 0.0)
		p += Vector3(v.x, 0.0, v.z) * delta
		_sp = p
		_sv = v
		return true
	v.y -= GRAVITY * delta
	p += v * delta
	if p.y < ground:
		p.y = ground
		if v.y < -1.2:
			v.y = -v.y * BOUNCE
			v.x *= SLIDE
			v.z *= SLIDE
		else:
			v.y = 0.0
	_sp = p
	_sv = v
	return false


func _sleep() -> void:
	_live = false
	visible = false
	set_process(false)
	for layer: MultiMeshInstance3D in [_chunks, _glints, _puffs]:
		layer.multimesh.visible_instance_count = 0


## The floor under the hit (world, layer 1), or half a metre below it.
func _floor_under(at: Vector3) -> float:
	var world := get_world_3d()
	var space := world.direct_space_state if world != null else null
	if space != null:
		var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.2, at + Vector3.DOWN * 3.0, 1)
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			return (hit["position"] as Vector3).y
	return at.y - 0.5


static func _spray(rng: RandomNumberGenerator, push: Vector3, side: Vector3, speed: float) -> Vector3:
	var v := push * rng.randf_range(0.3, 1.1) + side * rng.randf_range(-1.0, 1.0) \
		+ Vector3.UP * rng.randf_range(0.6, 1.5)
	return v.normalized() * speed * rng.randf_range(0.45, 1.0)


static func _jitter(rng: RandomNumberGenerator, r: float) -> Vector3:
	return Vector3(rng.randf_range(-r, r), rng.randf_range(-r, r), rng.randf_range(-r, r))

