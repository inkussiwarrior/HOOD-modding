extends Node

## One weather per game day: clear, fog or rain. The host rolls it when the
## day turns over ([signal GameState.day_changed]), every peer gets it
## ([method _apply_state], late joiners on [signal Net.peer_ready]) and it
## saves as `household.weather`.
##
## The look is a runtime offset on whatever the world's Environment, Sun and
## sky material hold that frame (WorldRuntime or a lighting look may rewrite
## them every frame): every value is mixed from the value found there and
## written back, never baked into a resource. Fog works in both Environment
## fog modes: exponential (density added) and distance (the band pulled in). Clear writes nothing and this
## node stops processing. Rain is one MultiMesh draw (`scenes/world/vfx/rain.tscn`,
## [constant RAIN_MAX_PARTICLES] streaks placed round the camera by
## `shaders/rain_streaks.gdshader`: no particle system, no collision, no
## lights, nothing to move per frame) that fades out under a roof or inside
## any interior ([method roofed_at]). Rain also
## plays a looping non-positional bed (`assets/Audio/SFX/Weather/rain.wav`) on
## each peer, low-passed indoors, underground and in a car (see Rain sound).
##
## Kill switch: [constant ENABLED], or `--no-weather` (this peer never touches
## the environment and the host never rolls). `--weather=clear|fog|rain`
## forces a state. Removing the system: see the note at the end of this file.

signal weather_changed(state: int)

enum State { CLEAR, FOG, RAIN }

## Master switch. False = no rolls, no sync, no visuals: today's game.
const ENABLED := true
const NO_WEATHER_ARG := "--no-weather"
const FORCE_ARG := "--weather="
const NAMES: Array[String] = ["clear", "fog", "rain"]
## Day roll weights, in [enum State] order (clear, fog, rain): rain about
## twice as likely as fog. With [constant MAX_BAD_DAYS] the long run comes to
## about 57% clear, 15% fog, 28% rain.
const WEIGHTS: Array[int] = [50, 17, 33]
## Fog and rain days in a row before the next day is clear whatever the roll.
const MAX_BAD_DAYS := 2
## Seconds a change takes to blend in.
const BLEND_SECONDS := 12.0

# ---- Look (all offsets on the base found on the world that frame) ----------
## Exponential fog (Environment.fog_mode 0): added to the base density.
## This mode has no start distance: a thinner fog is what clears the near
## street (a quarter fogged at 13 m, half at 32 m over the 0.01 base).
const FOG_DENSITY_ADD := 0.009
const RAIN_DENSITY_ADD := 0.006
## Distance fog (fog_mode 1): the base fog_depth_begin / fog_depth_end are
## multiplied by this (the end never under [constant DEPTH_MIN_END] metres, so
## the far side of a street stays in sight), and the base opacity at the end
## (fog_density) closes this share of its gap to 1. A fog day pulls the start
## of the band in less than its end ([constant FOG_DEPTH_BEGIN_PULL], never
## past [constant DEPTH_BEGIN_MAX] of the way to the end): the street round
## the player stays readable.
const FOG_DEPTH_PULL := 0.45
const FOG_DEPTH_BEGIN_PULL := 0.8
const RAIN_DEPTH_PULL := 0.75
const DEPTH_MIN_END := 40.0
const DEPTH_BEGIN_MAX := 0.6
const FOG_DEPTH_OPACITY := 0.85
const RAIN_DEPTH_OPACITY := 0.3
## Fog colour: the frame's sky cloud colour (WorldRuntime blends it by day and
## night) pulled this far toward grey, times a brightness.
const TINT_GREY := 0.6
const FOG_TINT := 1.15
const RAIN_TINT := 0.7
## The cloud colour used when the sky has none to read (night, day).
const SKY_NIGHT := Color(0.05, 0.06, 0.09)
const SKY_DAY := Color(0.45, 0.55, 0.66)
## How much of the sky the fog paints over (Environment.fog_sky_affect).
const FOG_SKY := 0.9
const RAIN_SKY := 0.55
## Sun, sky exposure and cloud colour multipliers.
const FOG_SUN := 0.4
const RAIN_SUN := 0.3
const FOG_EXPOSURE := 0.85
const RAIN_EXPOSURE := 0.6
const RAIN_CLOUD := 0.6
const RAIN_CLOUD_DENSITY := 1.5

# ---- Rain -------------------------------------------------------------------
const RAIN_SCENE := preload("res://scenes/world/vfx/rain.tscn")
## Hard cap on streaks (the MultiMesh's instance count; smoke checks it).
const RAIN_MAX_PARTICLES := 700
const RAIN_NIGHT_COLOR := Color(0.42, 0.47, 0.56, 0.34)
const RAIN_DAY_COLOR := Color(0.78, 0.83, 0.90, 0.42)
## One shelter check of the camera every this many physics ticks
## ([method roofed_at]: inside an interior, or a ray up hits the World layer).
const ROOF_CHECK_TICKS := 12
const ROOF_RAY := 40.0
const ROOF_MASK := 1
## Seconds the streaks take to fade under a roof and back.
const ROOF_FADE := 0.35
## No streaks this close to the camera (m): a near one fills the screen. Wider
## while it sits in a car, so none fall through the cabin.
const NEAR_CLEARANCE := 1.4
const CAR_CLEARANCE := 2.4

# ---- Rain sound -------------------------------------------------------------
## The rain bed: one non-positional loop per peer (each plays its own from the
## synced [member state]), looped at runtime ([method Sfx.looped_wav]; the
## import leaves the clip one-shot), on its own [constant RAIN_BUS].
const RAIN_SOUND_PATH := "res://assets/Audio/SFX/Weather/rain.wav"
## Holds the indoor low-pass; sends to [constant RAIN_BUS_SEND], so the
## Ambience slider (and the opening cinematic's duck) covers the rain too.
const RAIN_BUS := &"Rain"
const RAIN_BUS_SEND := &"Ambience"
## The bed's level on the player (dB). Measured with
## [method AudioStreamPlayback.mix_audio] (smoke `_test_rain_sound` logs it):
## rain.wav -20 dBFS RMS (A-weighted -24.4), 11-12 dB over the city bed clip
## (-31 to -32; A -37.4) and the footsteps clip (-31.5; A -39.1). Heard before
## the sliders: the city bed -26 dBFS on a street near one of its four copies
## (-39 far from them), footsteps -34, the rain at -20 dB here -40: well under
## the city bed and under the footsteps.
const RAIN_VOLUME_DB := -20.0
## Seconds the bed takes to come up from silence or go back to it (a load, a
## snapped change, a clear); a blended change follows [constant BLEND_SECONDS].
const RAIN_SOUND_FADE := 3.0
## Low-pass cutoff (Hz) and level drop (dB) on the bed: open in the street,
## closed indoors ([method PoliceChaseDirector.indoors_at]) or in the sewers
## ([method SewerChunk.holds]), half closed in a car. Checked with the roof
## ray ([constant ROOF_CHECK_TICKS]); swept over [constant RAIN_MUFFLE_SECONDS].
const RAIN_OPEN_HZ := 20000.0
const RAIN_INDOOR_HZ := 900.0
const RAIN_CAR_HZ := 1500.0
const RAIN_INDOOR_DB := -4.0
const RAIN_CAR_DB := -2.0
const RAIN_MUFFLE_SECONDS := 0.8
## The low-pass cutoff written never passes this share of the mix rate.
## Godot's filter clamps it only to Nyquist + 512 Hz, and a biquad tuned past
## Nyquist is unstable: on a 16 kHz device (a Bluetooth headset in hands-free
## mode, voice chat on) the 20 kHz -> 900 Hz sweep ran it to inf / NaN, the NaN
## stuck in the filter's history and, through Ambience, silenced Master: all
## sound gone in every building and car while it rained (0.14.12 report).
const RAIN_CUTOFF_RATE_SHARE := 0.4

## Environment properties and sky shader parameters the look writes (also the
## keys of [member _base] / [member _wrote]; the sun's is `light_energy`).
const ENV_KEYS: Array[StringName] = [
	&"fog_enabled", &"fog_density", &"fog_depth_begin", &"fog_depth_end",
	&"fog_light_color", &"fog_light_energy", &"fog_sky_affect"]
const SKY_KEYS: Array[StringName] = [&"exposure", &"cloud_color", &"cloud_density"]

## Today's weather on this peer ([enum State]).
var state: int = State.CLEAR
## False under [constant NO_WEATHER_ARG] or with [constant ENABLED] off.
var enabled := ENABLED
## Fog and rain days in a row up to today (host).
var bad_days := 0

## `--weather=`: every roll and every synced state becomes this (-1 = off).
var _forced := -1
## The day [member state] was rolled for (host).
var _day := 1
var _rng := RandomNumberGenerator.new()
## Blend weights, 0..1.
var _fog := 0.0
var _rain := 0.0
## 1 in the open, 0 under a roof.
var _open := 1.0
var _under_roof := false
var _roof_tick := 0
var _in_car := false
## What the look is written on, so a new world starts from its own base.
var _world_id := 0
var _env: Environment
var _sky_material: ShaderMaterial
## Per key: the base value found on the world and what was last written over
## it. A value that no longer matches the last write was changed by someone
## else (WorldRuntime every frame, a lighting preset): it becomes the base.
var _base: Dictionary = {}
var _wrote: Dictionary = {}
var _rain_node: MultiMeshInstance3D
var _rain_material: ShaderMaterial
## Rain shader parameters as last sent.
var _rain_set: Dictionary = {}
## The rain bed's fade, 0..1 (follows [member _rain], at most
## [constant RAIN_SOUND_FADE] s end to end).
var _rain_heard := 0.0
var _rain_player: AudioStreamPlayer
## False once the clip turned out missing (no retry every frame).
var _rain_sound_ok := true
var _rain_lowpass: AudioEffectLowPassFilter
## Muffle: where the cutoff (log Hz) and the level drop head, and where they are.
var _muffle_hz := RAIN_OPEN_HZ
var _muffle_db := 0.0
var _cutoff_log := log(RAIN_OPEN_HZ)
var _cut_db := 0.0
## The mix rate the low-pass instance was made for (a device switch changes it).
var _filter_rate := 0.0


func _ready() -> void:
	# After WorldRuntime._process, which rewrites the sun and the sky each frame.
	process_priority = 100
	_rng.randomize()
	var args := OS.get_cmdline_user_args()
	enabled = enabled_for(args)
	_forced = forced_for(args)
	if _forced >= 0:
		state = _forced
	set_process(false)
	set_physics_process(false)
	if not enabled:
		state = State.CLEAR
		return
	_snap()
	_hook_systems.call_deferred()


func _hook_systems() -> void:
	if not GameState.day_changed.is_connected(_on_day_changed):
		GameState.day_changed.connect(_on_day_changed)
	if not Net.peer_ready.is_connected(_on_peer_ready):
		Net.peer_ready.connect(_on_peer_ready)
	if not Net.session_ended.is_connected(_on_session_ended):
		Net.session_ended.connect(_on_session_ended)
	if not Net.session_started.is_connected(_warm_rain):
		Net.session_started.connect(_warm_rain)
	if not SaveGame.household_wiped.is_connected(reset):
		SaveGame.household_wiped.connect(reset)


# --------------------------------------------------------------------------
# Queries (every peer)
# --------------------------------------------------------------------------

## False under `--no-weather` (or with [constant ENABLED] off).
static func enabled_for(args: PackedStringArray) -> bool:
	return ENABLED and not args.has(NO_WEATHER_ARG)


## The state `--weather=<name>` forces, or -1. The smoke test runs forced
## clear (its other sections expect the plain look); `_test_weather` lifts it.
static func forced_for(args: PackedStringArray) -> int:
	var forced := State.CLEAR if args.has("--smoke-test") else -1
	for arg: String in args:
		if arg.begins_with(FORCE_ARG):
			forced = maxi(NAMES.find(arg.get_slice("=", 1).strip_edges().to_lower()), 0)
	return forced


func state_name() -> String:
	return NAMES[clampi(state, 0, NAMES.size() - 1)]


func is_raining() -> bool:
	return enabled and state == State.RAIN


## True while rain is on but the local camera stands under a roof.
func is_sheltered() -> bool:
	return _under_roof


# --------------------------------------------------------------------------
# Server
# --------------------------------------------------------------------------

## Weighted pick for the day after [param bad_run] fog / rain days in a row.
func roll(bad_run: int) -> int:
	if _forced >= 0:
		return _forced
	if bad_run >= MAX_BAD_DAYS:
		return State.CLEAR
	var total := 0
	for weight: int in WEIGHTS:
		total += weight
	var pick := _rng.randi_range(0, total - 1)
	for i in WEIGHTS.size():
		pick -= WEIGHTS[i]
		if pick < 0:
			return i
	return State.CLEAR


## Host, dev and smoke: today's weather, replicated. [param snap] skips the blend.
func server_set(value: int, snap: bool = false) -> void:
	if not enabled or not NetUtil.is_server(self):
		return
	_set_state(value, snap)
	bad_days = 0 if state == State.CLEAR else bad_days + 1
	_push_state(snap)


## Host, debug panel ([method Dev.set_weather]): today's weather from now on,
## blended in and replicated like a day roll. A host launched with
## `--weather=` stays forced, now to this state.
func server_force(value: int) -> void:
	if not enabled or not NetUtil.is_server(self):
		return
	if _forced >= 0:
		_forced = clampi(value, 0, State.size() - 1)
	server_set(value)


func _on_day_changed(day: int) -> void:
	if not enabled or not NetUtil.is_server(self) or day == _day:
		return
	# Day 1 and a clock that went backwards (new game, wipe) are clear.
	var fresh := day <= 1 or day < _day
	_day = day
	if fresh:
		bad_days = 0
		_set_state(State.CLEAR, true)
		_push_state(true)
		return
	server_set(roll(bad_days))


func reset() -> void:
	_day = 1
	bad_days = 0
	_set_state(State.CLEAR, true)
	_push_state(true)


func _on_session_ended(_reason: String) -> void:
	_day = 1
	bad_days = 0
	_set_state(State.CLEAR, true)
	# Back to the menu: the rain stops with the game, no tail over the title.
	_rain_heard = 0.0
	if _rain_player != null and _rain_player.playing:
		_rain_player.stop()
		_rain_filter_off()


# --------------------------------------------------------------------------
# Plumbing
# --------------------------------------------------------------------------

## `day` is the game day the weather belongs to: the day being saved.
func to_save_dict() -> Dictionary:
	return {"state": state_name(), "day": GameState.day, "bad_days": bad_days}


## Host, from [method SaveGame.load_from_disk] after GameState: keeps the
## saved weather when it was rolled for the loaded day; a save without one
## (or from another day) starts the day clear.
func from_save_dict(data: Dictionary) -> void:
	_day = GameState.day
	var saved := NAMES.find(str(data.get("state", "")))
	if not enabled or saved < 0 or int(data.get("day", -1)) != _day:
		saved = State.CLEAR
	bad_days = clampi(int(data.get("bad_days", 0)), 0, MAX_BAD_DAYS) if saved != State.CLEAR else 0
	if saved != State.CLEAR:
		bad_days = maxi(bad_days, 1)
	_set_state(saved, true)
	_push_state(true)


func _on_peer_ready(peer_id: int) -> void:
	if not enabled or not NetUtil.is_server(self) or peer_id <= 1 or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc_id(peer_id, state, true)


func _push_state(snap: bool) -> void:
	if not enabled or not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc(state, snap)


@rpc("authority", "call_remote", "reliable")
func _apply_state(value: int, snap: bool) -> void:
	if enabled:
		_set_state(value, snap)


func _set_state(value: int, snap: bool) -> void:
	if _forced >= 0:
		value = _forced
	value = clampi(value, 0, State.size() - 1)
	var changed := value != state
	state = value
	if snap:
		_snap()
	if changed:
		set_process(enabled)
		weather_changed.emit(state)


# --------------------------------------------------------------------------
# Look (every peer, local only)
# --------------------------------------------------------------------------

## Blend weights straight to [member state] (load, late join, new session).
func _snap() -> void:
	_fog = 1.0 if state == State.FOG else 0.0
	_rain = 1.0 if state == State.RAIN else 0.0
	set_process(enabled)


func _process(delta: float) -> void:
	var step := delta / BLEND_SECONDS
	_fog = move_toward(_fog, 1.0 if state == State.FOG else 0.0, step)
	_rain = move_toward(_rain, 1.0 if state == State.RAIN else 0.0, step)
	var settled := state == State.CLEAR and _fog <= 0.0 and _rain <= 0.0
	var world := WorldRuntime.current
	var has_world := world != null and is_instance_valid(world)
	_tick_rain_sound(delta, has_world)
	if settled and _world_id == 0:
		# The look is handed back already: only the rain bed's tail is left.
		set_process(_rain_heard > 0.0)
		return
	if not has_world:
		_forget_world()
		set_process(not settled or _rain_heard > 0.0)
		return
	if world.get_instance_id() != _world_id:
		_forget_world()
		_world_id = world.get_instance_id()
	_apply_look(world)
	_apply_rain(world, delta)
	# Clear and settled: the base is back in place, nothing left to do.
	if settled:
		_forget_world()
		set_process(_rain_heard > 0.0)


## Puts the base back on the shared Environment and sky material (a world
## loaded later reuses both) and drops everything held for the old world.
func _forget_world() -> void:
	_restore_env()
	_world_id = 0
	_base.clear()
	_wrote.clear()
	if _rain_node != null and is_instance_valid(_rain_node):
		_rain_node.queue_free()
	_rain_node = null
	_rain_material = null
	_under_roof = false
	_open = 1.0
	set_physics_process(false)


func _restore_env() -> void:
	# Only values still as this script wrote them: one a look preset has
	# rewritten since is already that preset's base.
	if _env != null:
		for key: StringName in ENV_KEYS:
			if _base.has(key):
				_put(_env, key, _base_of(key, _env.get(key)))
	if _sky_material != null:
		for key: StringName in SKY_KEYS:
			if _base.has(key):
				_sky_material.set_shader_parameter(key, _base_of(key, _sky_material.get_shader_parameter(key)))
	for key: StringName in ENV_KEYS + SKY_KEYS:
		_base.erase(key)
		_wrote.erase(key)
	_env = null
	_sky_material = null


## 0 at night, 1 at noon: the same curve WorldRuntime lights its sky with.
func _daylight() -> float:
	var elevation := sin(GameState.time_of_day * TAU - PI * 0.5)
	return clampf(elevation * 0.55 + 0.45, 0.08, 1.0)


func _apply_look(world: WorldRuntime) -> void:
	var weight := maxf(_fog, _rain)
	var fog_share := _fog / weight if weight > 0.0 else 0.0
	var sun := world.sun
	if sun != null:
		_put(sun, &"light_energy",
			_mul(&"light_energy", sun.light_energy, lerpf(1.0, lerpf(RAIN_SUN, FOG_SUN, fog_share), weight)))
	var env: Environment = null
	if world.world_environment != null:
		env = world.world_environment.environment
	var sky_material: ShaderMaterial = null
	if env != null and env.sky != null:
		sky_material = env.sky.sky_material as ShaderMaterial
	if env != _env or sky_material != _sky_material:
		# Another Environment or sky took over (a look preset, a new world):
		# hand the old one back as found and start from the new one's base.
		_restore_env()
		_env = env
		_sky_material = sky_material
	if env == null:
		return
	var base_on: bool = _base_of(&"fog_enabled", env.fog_enabled)
	_wrote[&"fog_enabled"] = base_on or weight > 0.0
	_put(env, &"fog_enabled", _wrote[&"fog_enabled"])
	# A base with fog off has no fog of its own to build on.
	var density: float = _base_of(&"fog_density", env.fog_density)
	var depth_begin: float = _base_of(&"fog_depth_begin", env.fog_depth_begin)
	var depth_end: float = _base_of(&"fog_depth_end", env.fog_depth_end)
	if weight > 0.0 and env.fog_mode == Environment.FOG_MODE_DEPTH:
		# Distance fog: pull the band in and close the opacity at its end.
		var pull := lerpf(1.0, FOG_DEPTH_PULL, _fog) * lerpf(1.0, RAIN_DEPTH_PULL, _rain)
		var end := depth_end if depth_end > 0.0 else GameConfig.camera_far()
		depth_end = maxf(end * pull, minf(end, DEPTH_MIN_END))
		depth_begin = minf(depth_begin * lerpf(1.0, FOG_DEPTH_BEGIN_PULL, _fog) * lerpf(1.0, RAIN_DEPTH_PULL, _rain),
			depth_end * DEPTH_BEGIN_MAX)
		density = lerpf(density if base_on else 0.0, 1.0, FOG_DEPTH_OPACITY * _fog + RAIN_DEPTH_OPACITY * _rain)
	elif weight > 0.0:
		density = (density if base_on else 0.0) + FOG_DENSITY_ADD * _fog + RAIN_DENSITY_ADD * _rain
	_wrote[&"fog_density"] = density
	_put(env, &"fog_density", density)
	_wrote[&"fog_depth_begin"] = depth_begin
	_put(env, &"fog_depth_begin", depth_begin)
	_wrote[&"fog_depth_end"] = depth_end
	_put(env, &"fog_depth_end", depth_end)
	# Colour: from the base fog colour toward the frame's sky, greyed.
	var cloud: Variant = sky_material.get_shader_parameter(&"cloud_color") if sky_material != null else null
	var sky: Color = _base_of(&"cloud_color", cloud) if cloud is Color else SKY_NIGHT.lerp(SKY_DAY, _daylight())
	var grey := sky.get_luminance()
	var tint := sky.lerp(Color(grey, grey, grey), TINT_GREY) * lerpf(RAIN_TINT, FOG_TINT, fog_share)
	var color: Color = _base_of(&"fog_light_color", env.fog_light_color)
	var energy: float = _base_of(&"fog_light_energy", env.fog_light_energy)
	var to_energy := lerpf(energy, 1.0, weight)
	var to_color := (color * energy).lerp(tint, weight) / maxf(to_energy, 0.001) if weight > 0.0 else color
	to_color.a = color.a
	_wrote[&"fog_light_color"] = to_color
	_put(env, &"fog_light_color", to_color)
	_wrote[&"fog_light_energy"] = to_energy
	_put(env, &"fog_light_energy", to_energy)
	var sky_affect: float = _base_of(&"fog_sky_affect", env.fog_sky_affect)
	_wrote[&"fog_sky_affect"] = lerpf(sky_affect, maxf(sky_affect, lerpf(RAIN_SKY, FOG_SKY, fog_share)), weight)
	_put(env, &"fog_sky_affect", _wrote[&"fog_sky_affect"])
	if sky_material == null:
		return
	var exposure: Variant = sky_material.get_shader_parameter(&"exposure")
	if exposure is float:
		sky_material.set_shader_parameter(&"exposure",
			_mul(&"exposure", exposure, lerpf(1.0, lerpf(RAIN_EXPOSURE, FOG_EXPOSURE, fog_share), weight)))
	if cloud is Color:
		var k := lerpf(1.0, RAIN_CLOUD, _rain)
		_wrote[&"cloud_color"] = Color(sky.r * k, sky.g * k, sky.b * k, sky.a)
		sky_material.set_shader_parameter(&"cloud_color", _wrote[&"cloud_color"])
	var cloud_density: Variant = sky_material.get_shader_parameter(&"cloud_density")
	if cloud_density is float:
		sky_material.set_shader_parameter(&"cloud_density",
			_mul(&"cloud_density", cloud_density, lerpf(1.0, RAIN_CLOUD_DENSITY, _rain)))


## The base behind [param current]: [param current] itself unless it is still
## what this script last wrote under [param key].
func _base_of(key: StringName, current: Variant) -> Variant:
	if _wrote.has(key):
		var last: Variant = _wrote[key]
		var same := false
		if last is float and current is float:
			same = is_equal_approx(last, current)
		elif last is Color and current is Color:
			same = (last as Color).is_equal_approx(current)
		else:
			same = last == current
		if same:
			return _base[key]
	_base[key] = current
	return current


## [param current]'s base times [param factor], remembered as written.
func _mul(key: StringName, current: float, factor: float) -> float:
	var out: float = float(_base_of(key, current)) * factor
	_wrote[key] = out
	return out


## Sets [param property] only when it changes (no render command otherwise).
func _put(target: Object, property: StringName, value: Variant) -> void:
	var now: Variant = target.get(property)
	if now is float and value is float:
		if is_equal_approx(now, value):
			return
	elif now is Color and value is Color:
		if (now as Color).is_equal_approx(value):
			return
	elif now == value:
		return
	target.set(property, value)


# --------------------------------------------------------------------------
# Rain
# --------------------------------------------------------------------------

func _apply_rain(world: WorldRuntime, delta: float) -> void:
	if _rain <= 0.0:
		if _rain_node != null and is_instance_valid(_rain_node) and _rain_node.visible:
			_rain_node.visible = false
		set_physics_process(false)
		_under_roof = false
		_open = 1.0
		return
	if _rain_node == null or not is_instance_valid(_rain_node):
		_rain_node = RAIN_SCENE.instantiate() as MultiMeshInstance3D
		_rain_node.multimesh.instance_count = RAIN_MAX_PARTICLES
		_rain_material = _rain_node.material_override as ShaderMaterial
		_rain_set.clear()
		var parent: Node = world.local_fx if world.local_fx != null else world
		parent.add_child(_rain_node)
	set_physics_process(true)
	_open = move_toward(_open, 0.0 if _under_roof else 1.0, delta / ROOF_FADE)
	var shown := _rain * _open
	if _rain_node.visible != (shown > 0.0):
		_rain_node.visible = shown > 0.0
	var tint := RAIN_NIGHT_COLOR.lerp(RAIN_DAY_COLOR, _daylight())
	tint.a *= shown
	_rain_param(&"tint", tint)
	_rain_param(&"amount", shown)
	_rain_param(&"clearance", CAR_CLEARANCE if _in_car else NEAR_CLEARANCE)


## Draws the rain once with no streaks shown as a session starts, so a cold
## shader cache compiles it under the loading card and not as a hitch at the
## first rain (75 ms on the dev PC).
func _warm_rain() -> void:
	if not enabled or DisplayServer.get_name() == "headless":
		return
	var waited := 0
	while WorldRuntime.current == null and waited < 600:
		await get_tree().process_frame
		waited += 1
	var world := WorldRuntime.current
	if world == null or (_rain_node != null and is_instance_valid(_rain_node)):
		return
	var warm := RAIN_SCENE.instantiate() as MultiMeshInstance3D
	warm.multimesh.instance_count = RAIN_MAX_PARTICLES
	(warm.material_override as ShaderMaterial).set_shader_parameter(&"amount", 0.0)
	world.add_child(warm)
	for _i: int in 3:
		await get_tree().process_frame
	if is_instance_valid(warm):
		warm.queue_free()


## One of the rain shader's parameters, sent only when it changes.
func _rain_param(key: StringName, value: Variant) -> void:
	var last: Variant = _rain_set.get(key)
	if last is Color and value is Color:
		if (last as Color).is_equal_approx(value):
			return
	elif last == value:
		return
	_rain_set[key] = value
	if _rain_material != null:
		_rain_material.set_shader_parameter(key, value)


## Rain only: is the local camera sheltered ([method roofed_at])? One check
## every [constant ROOF_CHECK_TICKS] physics ticks.
func _physics_process(_delta: float) -> void:
	_roof_tick += 1
	if _roof_tick < ROOF_CHECK_TICKS:
		return
	_roof_tick = 0
	_check_shelter()


## The roof ray, the car and the rain bed's muffle for the local camera.
func _check_shelter() -> void:
	var world := WorldRuntime.current
	var viewport := world.get_viewport() if world != null else null
	var cam := viewport.get_camera_3d() if viewport != null else null
	if cam == null:
		return
	var from := cam.global_position
	_under_roof = roofed_at(from, world.get_world_3d().direct_space_state, get_tree())
	var player := get_tree().get_first_node_in_group(&"local_player") as Player
	_in_car = player != null and player.is_in_vehicle()
	# The bed's muffle: the local player's feet (the camera's, spectating).
	var feet := player.global_position if player != null else from + Vector3.DOWN * 1.6
	var indoors := not _in_car and (PoliceChaseDirector.indoors_at(feet, get_tree())
		or SewerChunk.holds(feet, get_tree()))
	var muffle := rain_muffle_for(indoors, _in_car)
	_muffle_hz = muffle.x
	_muffle_db = muffle.y


## No rain drawn at [param eye]: it stands in an interior (a
## [BuildingInterior] hollow or an [ApartmentZone], every storey of every
## building alike) or the roof ray ([constant ROOF_RAY] up, World layer) hits
## something. The hollow comes first: generated ceilings do not collide and a
## shell's imported roof trimesh is one-sided (a ray from under it passes
## through), so on a top storey the ray alone saw open sky.
static func roofed_at(eye: Vector3, space: PhysicsDirectSpaceState3D, tree: SceneTree) -> bool:
	if tree != null and BuildingInterior.around(eye, tree) != null:
		return true
	for node: Node in tree.get_nodes_in_group(ApartmentZone.GROUP) if tree != null else []:
		var zone := node as ApartmentZone
		if zone != null and zone.contains_point(eye):
			return true
	if space == null:
		return false
	var query := PhysicsRayQueryParameters3D.create(eye, eye + Vector3.UP * ROOF_RAY, ROOF_MASK)
	return not space.intersect_ray(query).is_empty()


## The rain bed's low-pass cutoff (x, Hz) and level drop (y, dB) for where the
## listener is: [param indoors] (a building, flat or the sewers) or
## [param in_car]; else the open street.
static func rain_muffle_for(indoors: bool, in_car: bool) -> Vector2:
	if in_car:
		return Vector2(RAIN_CAR_HZ, RAIN_CAR_DB)
	if indoors:
		return Vector2(RAIN_INDOOR_HZ, RAIN_INDOOR_DB)
	return Vector2(RAIN_OPEN_HZ, 0.0)


## The cutoff (Hz) to write for [param hz] on a [param mix_rate] Hz mix:
## at most [constant RAIN_CUTOFF_RATE_SHARE] of the rate, so the filter stays
## stable on any device; 0 (leave the filter off) without a rate.
static func rain_filter_cutoff(hz: float, mix_rate: float) -> float:
	if not (mix_rate > 0.0) or not (hz > 0.0):
		return 0.0
	return minf(hz, mix_rate * RAIN_CUTOFF_RATE_SHARE)


## Puts the low-pass back on the Rain bus as a new instance (clean history,
## on): each time it switches on and after a mix rate change, so a filter
## state gone bad (inf / NaN) can never carry into the next shelter.
func _fresh_rain_filter(bus: int) -> void:
	if AudioServer.get_bus_effect_count(bus) > 0 and AudioServer.get_bus_effect(bus, 0) == _rain_lowpass:
		AudioServer.remove_bus_effect(bus, 0)
	AudioServer.add_bus_effect(bus, _rain_lowpass, 0)
	AudioServer.set_bus_effect_enabled(bus, 0, true)


## The bed stopped: the low-pass off, so the next bed (a load, a new session)
## switches on a fresh one.
func _rain_filter_off() -> void:
	var bus := AudioServer.get_bus_index(RAIN_BUS)
	if bus >= 0 and AudioServer.get_bus_effect_count(bus) > 0:
		AudioServer.set_bus_effect_enabled(bus, 0, false)


## The rain bed, every processed frame (local only): fades with [member _rain]
## (none without a world), sweeps the muffle toward the last shelter check and
## stops the player once silent. Writes the player and the filter only on a
## change.
func _tick_rain_sound(delta: float, has_world: bool) -> void:
	_rain_heard = move_toward(_rain_heard, _rain if has_world else 0.0, delta / RAIN_SOUND_FADE)
	if _rain_heard <= 0.0:
		if _rain_player != null and _rain_player.playing:
			_rain_player.stop()
			_rain_filter_off()
		return
	if not _ensure_rain_player():
		return
	var starting := not _rain_player.playing
	var target_log := log(_muffle_hz)
	if starting:
		# From silence: straight to the room it starts in, no sweep.
		_check_shelter()
		target_log = log(_muffle_hz)
		_cutoff_log = target_log
		_cut_db = _muffle_db
	else:
		var step := delta / RAIN_MUFFLE_SECONDS
		_cutoff_log = move_toward(_cutoff_log, target_log, step * (log(RAIN_OPEN_HZ) - log(RAIN_INDOOR_HZ)))
		_cut_db = move_toward(_cut_db, _muffle_db, step * absf(RAIN_INDOOR_DB))
	var bus := AudioServer.get_bus_index(RAIN_BUS)
	if _rain_lowpass != null and bus >= 0:
		var rate := AudioServer.get_mix_rate()
		var cutoff := rain_filter_cutoff(exp(_cutoff_log), rate)
		var open := cutoff <= 0.0 or _cutoff_log >= log(RAIN_OPEN_HZ * 0.99)
		if not open and absf(_rain_lowpass.cutoff_hz - cutoff) > cutoff * 0.005:
			_rain_lowpass.cutoff_hz = cutoff
		var on := AudioServer.is_bus_effect_enabled(bus, 0)
		if open:
			if on:
				AudioServer.set_bus_effect_enabled(bus, 0, false)
		elif not on or rate != _filter_rate:
			_fresh_rain_filter(bus)
			_filter_rate = rate
	var db := RAIN_VOLUME_DB + _cut_db + linear_to_db(_rain_heard)
	if absf(_rain_player.volume_db - db) > 0.05:
		_rain_player.volume_db = db
	if starting:
		_rain_player.play()


## Makes the rain bed's player (and [constant RAIN_BUS]) on first use; false
## when the clip is missing.
func _ensure_rain_player() -> bool:
	if _rain_player != null and is_instance_valid(_rain_player):
		return true
	if not _rain_sound_ok or not ResourceLoader.exists(RAIN_SOUND_PATH):
		_rain_sound_ok = false
		return false
	var clip := Sfx.looped_wav(load(RAIN_SOUND_PATH) as AudioStreamWAV)
	if clip == null:
		_rain_sound_ok = false
		return false
	_rain_player = AudioStreamPlayer.new()
	_rain_player.name = "RainBed"
	_rain_player.stream = clip
	_rain_player.bus = _ensure_rain_bus()
	_rain_player.volume_db = -80.0
	_rain_player.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_rain_player)
	return true


## [constant RAIN_BUS] with its low-pass (effect 0, off while open), made after
## the Ambience bus it sends to (a bus only sends to one before it).
func _ensure_rain_bus() -> StringName:
	var idx := AudioServer.get_bus_index(String(RAIN_BUS))
	if idx < 0:
		idx = AudioServer.bus_count
		AudioServer.add_bus()
		AudioServer.set_bus_name(idx, String(RAIN_BUS))
		var send := RAIN_BUS_SEND if AudioServer.get_bus_index(String(RAIN_BUS_SEND)) >= 0 else &"Master"
		AudioServer.set_bus_send(idx, send)
	if AudioServer.get_bus_effect_count(idx) > 0:
		_rain_lowpass = AudioServer.get_bus_effect(idx, 0) as AudioEffectLowPassFilter
	if _rain_lowpass == null:
		_rain_lowpass = AudioEffectLowPassFilter.new()
		_rain_lowpass.cutoff_hz = RAIN_OPEN_HZ
		_rain_lowpass.db = AudioEffectFilter.FILTER_12DB
		AudioServer.add_bus_effect(idx, _rain_lowpass, 0)
	AudioServer.set_bus_effect_enabled(idx, 0, false)
	return RAIN_BUS


# --------------------------------------------------------------------------
# Removing the weather system
# --------------------------------------------------------------------------
# 1. project.godot: drop the `Weather=` autoload line.
# 2. scripts/autoload/save_game.gd: drop the three `Weather.` lines (load,
#    save, _reset_household).
# 3. Delete this file, scenes/world/vfx/rain.tscn, shaders/rain_streaks.gdshader,
#    `_test_weather` in tools/smoke_test.gd (and its call) and the `weather` /
#    `weatherperf` features in tools/capture_features.gd, `_test_rain_sound`
#    and `_test_rain_shelter_mix` (and their calls, with the helpers
#    `_probe_tone`, `_bus_peak_min`, `_engine_lowpass_stable`) and
#    assets/Audio/SFX/Weather/rain.wav. The `Rain` bus is
#    made at runtime here; nothing else names it.
# Old saves keep a `household.weather` key that nothing reads.
