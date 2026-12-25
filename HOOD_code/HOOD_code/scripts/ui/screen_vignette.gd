class_name ScreenVignette
extends ColorRect

## The HUD's screen-edge overlay: one full-screen rect with
## `shaders/screen_vignette.gdshader`, the first child of the [Hud] (under its
## text, over the 3D view). Local player only; nothing replicated.
## - Crouch: a soft dark rim fades in over [constant CROUCH_FADE] while the
##   local player crouches on foot ([method set_crouch], polled by the HUD).
## - Damage arcs: a red glow on the screen edge facing each hit's source, up =
##   in front, bottom = behind, sides = sides, any angle ([method add_hit]).
##   The arc keeps the hit's world bearing and turns with the view, so turning
##   toward the shooter slides it to the top. Up to [constant HIT_SLOTS] show
##   at once; a hit within [constant HIT_MERGE_DOT] of a live one feeds it.
## - A hit with no direction (source on the body) is a mild even red rim
##   ([method pulse]).
## Hidden with processing off when all of them are 0.

const SHADER := preload("res://shaders/screen_vignette.gdshader")
## Seconds for the crouch rim to fade fully in or out.
const CROUCH_FADE := 0.25
const HIT_SLOTS := 4
## A damage arc rises over HIT_RISE and fades over HIT_FADE seconds.
const HIT_RISE := 0.06
const HIT_FADE := 1.0
## Hits whose bearings are closer than this (cos 30 deg) share one arc.
const HIT_MERGE_DOT := 0.866
## Arc strength = dealt / HIT_FULL_DAMAGE, kept within [HIT_MIN, 1].
const HIT_FULL_DAMAGE := 25.0
const HIT_MIN := 0.45
## Angular falloff of an arc (shader `hit_focus`): (cos/2 + 1/2)^HIT_FOCUS, so
## 45 deg off the hit reads ~39 %, 90 deg ~2 %.
const HIT_FOCUS := 6.0
## A source nearer than this (m, on the ground plane) has no direction.
const NEAR_SOURCE := 0.25
## The even rim for a hit with no direction: peak and fade seconds.
const PULSE_PEAK := 0.3
const PULSE_FADE := 0.62
const HIT_PARAMS: Array[StringName] = [&"hit0", &"hit1", &"hit2", &"hit3"]

## Whose view the arcs follow (the HUD's local player).
var player: Player

var _mat: ShaderMaterial
var _crouch_on := false
## Linear 0..1; the shader gets it smoothstepped.
var _crouch := 0.0
var _pulse_age := -1.0
var _pulse_power := 0.0
## Per slot: world bearing on the ground plane (x, z), strength, age (s; < 0 free).
var _hit_bearing: Array[Vector2] = []
var _hit_power := PackedFloat32Array()
var _hit_age := PackedFloat32Array()
## Per slot: the last screen direction sent (x right, y up) and strength.
var _hit_screen: Array[Vector2] = []
var _hit_shown := PackedFloat32Array()
## The view's right and forward on the ground plane ([method _read_view_axes]).
var _axis_right := Vector2.RIGHT
var _axis_ahead := Vector2.UP


func _init() -> void:
	name = "ScreenVignette"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	color = Color.WHITE


func _ready() -> void:
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.set_shader_parameter(&"hit_focus", HIT_FOCUS)
	material = _mat
	_hit_bearing.resize(HIT_SLOTS)
	_hit_screen.resize(HIT_SLOTS)
	_hit_power.resize(HIT_SLOTS)
	_hit_age.resize(HIT_SLOTS)
	_hit_shown.resize(HIT_SLOTS)
	_hit_age.fill(-1.0)
	_sync_look()
	GameConfig.render_settings_changed.connect(_sync_look)
	get_viewport().size_changed.connect(_sync_look)
	visible = false
	set_process(false)


## The local player is crouched on foot and playing ([Hud] polls this).
func set_crouch(on: bool) -> void:
	if on == _crouch_on:
		return
	_crouch_on = on
	_wake()


## A hit on the local player from world point [param from] for [param dealt]
## damage. A source on the body (or no player) pulses the even rim instead.
func add_hit(from: Vector3, dealt: float) -> void:
	var power := clampf(dealt / HIT_FULL_DAMAGE, HIT_MIN, 1.0)
	var flat := Vector2.ZERO
	if player != null and is_instance_valid(player):
		flat = Vector2(from.x - player.global_position.x, from.z - player.global_position.z)
	if flat.length() < NEAR_SOURCE:
		pulse(dealt)
		return
	var bearing := flat.normalized()
	var slot := -1
	# A free slot wins; else the arc that is faintest now.
	var spare := -1
	var spare_power := INF
	for i in HIT_SLOTS:
		var now := -1.0
		if _hit_age[i] >= 0.0:
			if _hit_bearing[i].dot(bearing) >= HIT_MERGE_DOT:
				slot = i
				break
			now = _hit_power[i] * _envelope(_hit_age[i], HIT_FADE)
		if now < spare_power:
			spare = i
			spare_power = now
	if slot >= 0:
		var left := _hit_power[slot] * _envelope(_hit_age[slot], HIT_FADE)
		_hit_power[slot] = minf(1.0, maxf(power, left + power * 0.35))
		_hit_age[slot] = minf(_hit_age[slot], HIT_RISE)
		_hit_bearing[slot] = (_hit_bearing[slot] + bearing).normalized()
	else:
		slot = spare
		_hit_power[slot] = power
		_hit_age[slot] = 0.0
		_hit_bearing[slot] = bearing
	_wake()


## The even red rim, for a hit with no direction.
func pulse(dealt: float = 20.0) -> void:
	_pulse_power = PULSE_PEAK * clampf(dealt / HIT_FULL_DAMAGE, 0.6, 1.0)
	_pulse_age = 0.0
	_wake()


## Everything off at once (session end, respawn).
func clear() -> void:
	_crouch_on = false
	_crouch = 0.0
	_pulse_age = -1.0
	_hit_age.fill(-1.0)
	_hit_shown.fill(0.0)
	_push()
	visible = false
	set_process(false)


func is_idle() -> bool:
	return not visible and not is_processing()


func crouch_amount() -> float:
	return _crouch


## Summed arc strength the shader draws toward screen direction [param dir]
## (x right, y up) right now, before the edge mask and alpha. For tests.
func arc_toward(dir: Vector2) -> float:
	var n := dir.normalized()
	var total := 0.0
	for i in HIT_SLOTS:
		if _hit_shown[i] <= 0.0:
			continue
		var d := clampf(n.dot(_hit_screen[i]) * 0.5 + 0.5, 0.0, 1.0)
		total += pow(d, HIT_FOCUS) * _hit_shown[i]
	return total


func live_arcs() -> int:
	var count := 0
	for i in HIT_SLOTS:
		if _hit_shown[i] > 0.0:
			count += 1
	return count


func pulse_amount() -> float:
	return _pulse_power * _envelope(_pulse_age, PULSE_FADE) if _pulse_age >= 0.0 else 0.0


func _wake() -> void:
	visible = true
	set_process(true)
	_tick(0.0)


func _process(delta: float) -> void:
	_tick(delta)


func _tick(delta: float) -> void:
	var target := 1.0 if _crouch_on else 0.0
	_crouch = move_toward(_crouch, target, delta / CROUCH_FADE)
	var busy := _crouch != target
	if _pulse_age >= 0.0:
		_pulse_age += delta
		if _pulse_age >= HIT_RISE + PULSE_FADE:
			_pulse_age = -1.0
		else:
			busy = true
	_read_view_axes()
	for i in HIT_SLOTS:
		if _hit_age[i] < 0.0:
			_hit_shown[i] = 0.0
			continue
		_hit_age[i] += delta
		if _hit_age[i] >= HIT_RISE + HIT_FADE:
			_hit_age[i] = -1.0
			_hit_shown[i] = 0.0
			continue
		busy = true
		var b := _hit_bearing[i]
		_hit_screen[i] = Vector2(b.dot(_axis_right), b.dot(_axis_ahead)).normalized()
		_hit_shown[i] = _hit_power[i] * _envelope(_hit_age[i], HIT_FADE)
	_push()
	if not busy:
		set_process(false)
		visible = _crouch > 0.0


## 0 -> 1 over HIT_RISE, then an ease-out back to 0 over [param fade] seconds.
func _envelope(age: float, fade: float) -> float:
	if age < 0.0:
		return 0.0
	if age < HIT_RISE:
		return age / HIT_RISE
	var k := clampf(1.0 - (age - HIT_RISE) / fade, 0.0, 1.0)
	return k * k


## The view's right and forward on the ground plane (x, z), from the camera
## drawing the 3D view (first person, third person, car or death cam).
func _read_view_axes() -> void:
	if player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	var cam := player.get_viewport().get_camera_3d()
	if cam == null:
		cam = player.camera
	if cam == null:
		return
	var basis := cam.global_transform.basis
	var fwd := -basis.z
	if absf(fwd.y) > 0.98:
		# Looking straight up or down: the screen's up is the camera's up.
		fwd = basis.y * signf(-fwd.y)
	var ahead := Vector2(fwd.x, fwd.z)
	if ahead.length_squared() < 0.0001:
		return
	_axis_ahead = ahead.normalized()
	_axis_right = Vector2(-_axis_ahead.y, _axis_ahead.x)


func _push() -> void:
	var c := _crouch * _crouch * (3.0 - 2.0 * _crouch)
	_mat.set_shader_parameter(&"crouch", c)
	_mat.set_shader_parameter(&"pulse", pulse_amount())
	for i in HIT_SLOTS:
		var s := _hit_screen[i]
		_mat.set_shader_parameter(HIT_PARAMS[i], Vector4(s.x, s.y, _hit_shown[i], 0.0))


## Pixel grid of the 3D view (its shrink times the UI stretch) and the dither
## setting, so the overlay steps like the frame under it.
func _sync_look() -> void:
	if _mat == null or not is_inside_tree():
		return
	var stretch := get_viewport().get_final_transform().get_scale().y
	_mat.set_shader_parameter(&"pixel", maxf(1.0, float(GameConfig.pixel_shrink) * maxf(stretch, 0.01)))
	_mat.set_shader_parameter(&"dither", GameConfig.dither_enabled)
