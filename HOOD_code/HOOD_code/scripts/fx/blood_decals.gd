class_name BloodDecals
extends Object

## Blood left on floors and walls by hits, and the pool a body bleeds out
## into. Noise-edged chunky-pixel splats (the same look as the drops of
## [BloodBurst]: dark red to near black, a dithered rim, wet glints) projected
## with [Decal]s, pooled and capped. A splat lands small and snaps out to its
## size, a pool spreads over [constant POOL_SPREAD] seconds; both dry darker
## over [constant DRY] and fade out after [constant LIFE]. Each is driven by
## one [Tween] (no script runs per frame). Purely cosmetic and local: the
## server picks the spot and broadcasts it.

const LIFE := 180.0
const FADE := 15.0
const MAX_LIVE := 48
const VARIANTS := 6
const POOL_VARIANTS := 3
const PIXELS := 32
const UPSCALE := 4
const DEPTH := 0.5
## A splat lands at this share of its size and reaches it in [constant GROW] s.
const GROW_FROM := 0.45
const GROW := 0.22
## A pool starts at this share and spreads for this long.
const POOL_FROM := 0.28
const POOL_SPREAD := 9.0
## Seconds to dry, and the tint it dries to.
const DRY := 50.0
const DRY_TINT := Color(0.5, 0.4, 0.4)
const FRESH := Color(0.44, 0.022, 0.032)
const DEEP := Color(0.1, 0.004, 0.01)
const GLINT := Color(0.7, 0.25, 0.24)
const _BAYER: PackedByteArray = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

static var _textures: Array[ImageTexture] = []
static var _pool_textures: Array[ImageTexture] = []
static var _live: Array = []
static var _pool: Array = []
## Splats and pools asked for since the start, drawn or not (smoke: headless
## draws none).
static var requested: int = 0
static var pools_requested: int = 0


## [param seed] picks the shape and spin so every peer draws the same splat.
## [param pool]: the slow-spreading pool under a body.
static func splat(host: Node, at: Vector3, normal: Vector3, size: float, seed: int,
		pool: bool = false) -> void:
	if host == null or not host.is_inside_tree():
		return
	requested += 1
	if pool:
		pools_requested += 1
	if DisplayServer.get_name() == "headless":
		return
	warm()
	var decal := _acquire(host)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	decal.texture_albedo = _pool_textures[seed % POOL_VARIANTS] if pool else _textures[seed % VARIANTS]
	var full := Vector3(size, DEPTH, size)
	var from := POOL_FROM if pool else GROW_FROM
	decal.size = Vector3(size * from, DEPTH, size * from)
	decal.global_transform = Transform3D(_basis_for(normal, rng.randf() * TAU), at)
	var alpha := rng.randf_range(0.86, 1.0)
	decal.modulate = Color(1, 1, 1, alpha)
	decal.visible = true
	var tween := decal.create_tween()
	decal.set_meta(&"fade", tween)
	tween.set_parallel(true)
	tween.tween_property(decal, "size", full, POOL_SPREAD if pool else GROW) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(decal, "modulate", Color(DRY_TINT.r, DRY_TINT.g, DRY_TINT.b, alpha), DRY)
	tween.chain().tween_interval(LIFE - FADE - DRY)
	tween.chain().tween_property(decal, "modulate:a", 0.0, FADE)
	tween.chain().tween_callback(_release.bind(decal))


static func clear_all() -> void:
	for decal: Variant in _live.duplicate():
		_release(decal)


static func live_count() -> int:
	return _live.size()


static func _basis_for(normal: Vector3, spin: float) -> Basis:
	var y := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	var ref := Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x := ref.cross(y).normalized()
	var z := x.cross(y)
	return Basis(x, y, z).rotated(y, spin)


static func _acquire(host: Node) -> Decal:
	_live.assign(_live.filter(func(d: Variant) -> bool: return is_instance_valid(d)))
	var decal: Decal = null
	while decal == null and not _pool.is_empty():
		var pooled: Variant = _pool.pop_back()
		if is_instance_valid(pooled):
			decal = pooled as Decal
	if decal == null and _live.size() >= MAX_LIVE:
		decal = _live[0]
		_stop(decal)
		_live.remove_at(0)
	if decal == null or not is_instance_valid(decal):
		decal = Decal.new()
		decal.name = "BloodDecal"
		decal.cull_mask = 1 | BuildingInterior.INTERIOR_MASK
		decal.upper_fade = 0.25
		decal.lower_fade = 0.25
		decal.normal_fade = 0.35
		decal.distance_fade_enabled = true
		decal.distance_fade_begin = 28.0
		decal.distance_fade_length = 8.0
	if decal.get_parent() != host:
		if decal.get_parent() != null:
			decal.get_parent().remove_child(decal)
		host.add_child(decal)
	_live.append(decal)
	return decal


static func _release(decal: Variant) -> void:
	_live.assign(_live.filter(func(d: Variant) -> bool: return is_instance_valid(d) and d != decal))
	if not is_instance_valid(decal):
		return
	_stop(decal as Decal)
	(decal as Decal).visible = false
	_pool.append(decal as Decal)


static func _stop(decal: Decal) -> void:
	var tween: Variant = decal.get_meta(&"fade") if decal.has_meta(&"fade") else null
	if tween is Tween and (tween as Tween).is_valid():
		(tween as Tween).kill()
	decal.remove_meta(&"fade")


## The textures, drawn once ([method WorldRuntime._prewarm_streaming_assets];
## nothing to draw them on headless).
static func warm() -> void:
	if not _textures.is_empty() or DisplayServer.get_name() == "headless":
		return
	for v in VARIANTS:
		_textures.append(_draw(7919 * (v + 1), false))
	for v in POOL_VARIANTS:
		_pool_textures.append(_draw(104729 * (v + 1), true))


## One splat (a lobed blob with streaks thrown out of it and a ring of
## droplets) or one pool (rounder, fuller, more shine), drawn small and
## scaled up with nearest so the pixels stay hard.
static func _draw(seed: int, pool: bool) -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	noise.seed = seed
	noise.frequency = 1.0
	var img := Image.create_empty(PIXELS, PIXELS, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var mid := Vector2(PIXELS, PIXELS) * 0.5
	_blob(img, noise, mid, PIXELS * (0.36 if pool else rng.randf_range(0.2, 0.27)),
		1.1 if pool else 2.2, 0.2 if pool else 0.42, 0.34 if pool else 0.12)
	if not pool:
		# Streaks thrown out of the middle.
		for i in rng.randi_range(3, 6):
			var dir := Vector2.from_angle(rng.randf() * TAU)
			var reach := rng.randf_range(0.26, 0.47) * PIXELS
			var step := 0.0
			while step < reach:
				var p := mid + dir * step
				if step > reach * 0.35 and rng.randf() < 0.75:
					_blob(img, noise, p, lerpf(1.7, 0.7, step / reach), 3.0, 0.3, 0.0)
				step += 1.0
	# Droplets around it.
	for i in rng.randi_range(2, 4) if pool else rng.randi_range(5, 10):
		var at := mid + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.3, 0.47) * PIXELS
		_blob(img, noise, at, rng.randf_range(0.7, 2.0), 3.0, 0.3, 0.0)
	img.resize(PIXELS * UPSCALE, PIXELS * UPSCALE, Image.INTERPOLATE_NEAREST)
	return ImageTexture.create_from_image(img)


## A noise-edged blob: [param lobes] noise cells around its rim of depth
## [param wobble], dithered at the edge, dark in the thick middle and along
## the drying rim, with wet glints on [param shine] of the middle.
static func _blob(img: Image, noise: FastNoiseLite, centre: Vector2, radius: float,
		lobes: float, wobble: float, shine: float) -> void:
	var r := int(ceil(radius * (1.0 + wobble))) + 1
	for y in range(-r, r + 1):
		for x in range(-r, r + 1):
			var p := Vector2i(int(centre.x) + x, int(centre.y) + y)
			if p.x < 0 or p.y < 0 or p.x >= PIXELS or p.y >= PIXELS:
				continue
			var d := Vector2(x, y)
			var dist := d.length()
			var around := d / maxf(dist, 0.001) * lobes
			var rim := radius * (1.0 + wobble * noise.get_noise_2d(around.x + centre.x, around.y + centre.y))
			var body := dist / maxf(rim, 0.3) + 0.16 * noise.get_noise_2d(p.x * 0.31, p.y * 0.31)
			if body >= 1.0:
				continue
			# The outermost ring is every other pixel.
			if body > 0.86 and radius > 2.0 and _BAYER[(p.x & 3) + (p.y & 3) * 4] < 8:
				continue
			var grain := noise.get_noise_2d(p.x * 0.83 + 91.0, p.y * 0.83 + 17.0)
			var t := 0.2 + 0.55 * (1.0 - body) + 0.3 * grain
			if body > 0.74:
				t += 0.3
			t = roundf(clampf(t, 0.0, 1.0) * 5.0) / 5.0
			var c := FRESH.lerp(DEEP, t)
			if shine > 0.0 and body < 0.6 and noise.get_noise_2d(p.x * 0.47 + 300.0, p.y * 0.47) > 1.0 - shine * 2.0:
				c = c.lerp(GLINT, 0.4)
			c.a = 0.96
			img.set_pixelv(p, c)
