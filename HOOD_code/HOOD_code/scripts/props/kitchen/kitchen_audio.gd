class_name KitchenAudio
extends RefCounted

## Synthesized kitchen loops, built once and cached. There are no recorded
## cooking clips in the project; drop real ones in with [method set_stream]
## (e.g. from an autoload) and every stove / microwave picks them up.

const MIX_RATE := 22050
const LOOP_SECONDS := 2.0

static var _cache: Dictionary = {}


## Swap a generated sound for a recorded one: &"fry", &"simmer", &"hum",
## &"spark", &"ding".
static func set_stream(id: StringName, stream: AudioStream) -> void:
	_cache[id] = stream


static func stream(id: StringName) -> AudioStream:
	if _cache.has(id):
		return _cache[id]
	var made: AudioStream = null
	match id:
		&"fry":
			made = _loop(_fry)
		&"simmer":
			made = _loop(_simmer)
		&"hum":
			made = _loop(_hum)
		&"spark":
			made = _loop(_spark)
		&"ding":
			made = _ding()
	_cache[id] = made
	return made


## A positional looping player for [param id], not yet playing.
static func make_player(id: StringName, volume_db: float = -6.0, reach: float = 16.0) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = stream(id)
	player.volume_db = volume_db
	player.max_distance = reach
	player.unit_size = 2.0
	player.bus = &"Sfx"
	return player


static func _loop(maker: Callable) -> AudioStreamWAV:
	var count := int(MIX_RATE * LOOP_SECONDS)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337
	var samples: PackedFloat32Array = maker.call(count, rng)
	var wav := _wrap(samples)
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = count
	return wav


## Frying: bright hiss under a dense rain of little pops.
static func _fry(count: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(count)
	var prev := 0.0
	var pop := 0.0
	var pop_decay := 0.0
	for i in count:
		var white := rng.randf_range(-1.0, 1.0)
		var hiss := (white - prev) * 0.5
		prev = white
		if rng.randf() < 55.0 / MIX_RATE:
			pop = rng.randf_range(0.5, 1.0)
			pop_decay = rng.randf_range(0.82, 0.93)
		pop *= pop_decay
		var crackle := rng.randf_range(-1.0, 1.0) * pop
		var swell := 0.75 + 0.25 * sin(TAU * float(i) / float(count) * 3.0)
		out[i] = (hiss * 0.22 * swell + crackle * 0.55)
	return out


## Hot oil on its own: a soft, low hiss with lazy pops.
static func _simmer(count: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(count)
	var low := 0.0
	var pop := 0.0
	for i in count:
		low = lerpf(low, rng.randf_range(-1.0, 1.0), 0.18)
		if rng.randf() < 9.0 / MIX_RATE:
			pop = rng.randf_range(0.25, 0.5)
		pop *= 0.9
		out[i] = low * 0.3 + rng.randf_range(-1.0, 1.0) * pop * 0.4
	return out


## Microwave: mains hum with a little fan noise.
static func _hum(count: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(count)
	var fan := 0.0
	for i in count:
		var t := float(i) / MIX_RATE
		var tone := sin(TAU * 120.0 * t) * 0.32 + sin(TAU * 240.0 * t) * 0.14 \
			+ sin(TAU * 360.0 * t) * 0.06
		fan = lerpf(fan, rng.randf_range(-1.0, 1.0), 0.08)
		out[i] = tone * 0.6 + fan * 0.18
	return out


## Metal in a microwave: buzz plus loud electrical snaps.
static func _spark(count: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(count)
	var snap := 0.0
	for i in count:
		var t := float(i) / MIX_RATE
		var buzz := signf(sin(TAU * 60.0 * t)) * 0.12
		if rng.randf() < 22.0 / MIX_RATE:
			snap = rng.randf_range(0.7, 1.0)
		snap *= 0.94
		out[i] = buzz + rng.randf_range(-1.0, 1.0) * snap * 0.8
	return out


static func _ding() -> AudioStreamWAV:
	var notes := [1318.5, 1046.5]
	var step := int(MIX_RATE * 0.32)
	var out := PackedFloat32Array()
	out.resize(step * notes.size())
	for n in notes.size():
		for i in step:
			var t := float(i) / MIX_RATE
			var env := exp(-t * 6.0)
			out[n * step + i] = sin(TAU * float(notes[n]) * t) * env * 0.45
	return _wrap(out)


static func _wrap(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.data = data
	return wav
