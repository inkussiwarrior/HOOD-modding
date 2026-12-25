class_name HeadMotion
extends Node3D

## Camera feel: walking bob, idle breathing, landing punch and trauma shake.
## Sits between the pitch pivot and the Camera3D so it can move freely without
## disturbing aim.

@export_group("Walk bob")
@export var bob_frequency: float = 9.0
@export var bob_vertical: float = 0.045
@export var bob_horizontal: float = 0.032
@export var bob_roll_degrees: float = 0.55

@export_group("Idle sway")
@export var idle_frequency: float = 1.4
@export var idle_amount: float = 0.006

@export_group("Shake")
## Trauma decays linearly; displacement uses trauma squared so small hits are subtle.
@export var trauma_decay: float = 1.8
@export var shake_position: float = 0.13
@export var shake_rotation_degrees: float = 2.6
@export var kick_recover: float = 14.0

@export_group("Landing")
@export var land_dip: float = 0.14
@export var land_recover: float = 9.0

var _bob_time: float = 0.0
var _idle_time: float = 0.0
var _trauma: float = 0.0
var _dip: float = 0.0
var _kick: Vector3 = Vector3.ZERO
var _kick_rot: Vector3 = Vector3.ZERO
var _step_phase: int = 0
var _noise_seed: float = 0.0
## Extra tilt set by the player each frame: x pitches the view down, y rolls
## it (food poisoning, see [FoodSickness]).
var extra_tilt := Vector2.ZERO

signal footstep


func _ready() -> void:
	_noise_seed = randf() * 100.0


## [param speed_ratio] is current planar speed / sprint speed, 0..1.
func update_motion(delta: float, speed_ratio: float, grounded: bool) -> void:
	var scale_factor := GameConfig.head_bob_scale
	_idle_time += delta * idle_frequency

	if grounded and speed_ratio > 0.05:
		var previous := _bob_time
		_bob_time += delta * bob_frequency * maxf(speed_ratio, 0.35)
		# Two footfalls per full cycle.
		var step := int(_bob_time / PI)
		if step != _step_phase:
			_step_phase = step
			footstep.emit()
		if previous == 0.0:
			_bob_time = 0.001
	else:
		# Ease the bob back to neutral rather than snapping.
		_bob_time = lerpf(_bob_time, roundf(_bob_time / TAU) * TAU, 1.0 - exp(-8.0 * delta))

	_trauma = maxf(0.0, _trauma - trauma_decay * delta)
	_dip = lerpf(_dip, 0.0, 1.0 - exp(-land_recover * delta))
	var kick_blend := 1.0 - exp(-kick_recover * delta)
	_kick = _kick.lerp(Vector3.ZERO, kick_blend)
	_kick_rot = _kick_rot.lerp(Vector3.ZERO, kick_blend)

	var amp := speed_ratio * scale_factor
	var offset := Vector3(
		cos(_bob_time) * bob_horizontal * amp,
		absf(sin(_bob_time)) * bob_vertical * amp,
		0.0)
	offset.y += sin(_idle_time) * idle_amount * scale_factor
	offset.x += cos(_idle_time * 0.7) * idle_amount * 0.6 * scale_factor
	offset.y -= _dip
	offset += _kick

	var roll := -sin(_bob_time) * deg_to_rad(bob_roll_degrees) * amp
	var pitch := 0.0
	var yaw := 0.0

	if _trauma > 0.0:
		var t := _trauma * _trauma
		var time := float(Time.get_ticks_msec()) * 0.001 + _noise_seed
		offset.x += _wobble(time * 27.0) * shake_position * t
		offset.y += _wobble(time * 31.0 + 5.0) * shake_position * t
		var rot := deg_to_rad(shake_rotation_degrees) * t
		pitch += _wobble(time * 23.0 + 11.0) * rot
		yaw += _wobble(time * 19.0 + 17.0) * rot
		roll += _wobble(time * 29.0 + 23.0) * rot

	pitch -= extra_tilt.x
	roll += extra_tilt.y

	position = offset
	rotation = Vector3(pitch, yaw, roll) + _kick_rot


## Cheap deterministic pseudo-noise in -1..1.
func _wobble(t: float) -> float:
	return sin(t) * 0.6 + sin(t * 2.37 + 1.1) * 0.3 + sin(t * 4.11 + 2.7) * 0.1


func add_trauma(amount: float) -> void:
	_trauma = clampf(_trauma + amount * GameConfig.camera_shake_scale, 0.0, 1.0)


## Hit punch when the local player takes damage. Stronger than a land dip
## so a punch or bullet is obvious without stacking into a blur.
func add_hurt_kick(dealt: float, from: Vector3 = Vector3.ZERO) -> void:
	var strength := clampf(dealt / 20.0, 0.4, 1.15)
	Pad.rumble(0.5 * strength, 0.85 * minf(strength, 1.0), 0.22)
	var shake := GameConfig.camera_shake_scale
	if shake <= 0.001:
		return
	_trauma = clampf(_trauma + 0.72 * strength * shake, 0.0, 1.0)
	var away := Vector3(randf_range(-0.04, 0.04), 0.055, 0.0)
	if from != Vector3.ZERO:
		var to_hit := from - global_position
		to_hit.y = 0.0
		if to_hit.length_squared() > 0.01:
			var local := global_transform.basis.inverse() * to_hit.normalized()
			away.x = clampf(-local.x, -1.0, 1.0) * 0.05
	_kick = away * strength * shake
	_kick_rot = Vector3(
		deg_to_rad(-3.6 * strength),
		deg_to_rad(randf_range(-1.6, 1.6)),
		deg_to_rad(randf_range(-1.4, 1.4))) * shake


## Short fire / swing punch. Local only; call when the attack is confirmed.
## Replaces the current kick so rapid shots do not stack into a huge shake.
func add_attack_kick(gun: bool, heavy: bool = false) -> void:
	if gun:
		Pad.rumble(0.55 if heavy else 0.35, 0.7 if heavy else 0.25, 0.12 if heavy else 0.08)
	else:
		Pad.rumble(0.25, 0.1, 0.06)
	var shake := GameConfig.camera_shake_scale
	if gun:
		_trauma = clampf((0.92 if heavy else 0.62) * shake, 0.0, 1.0)
		_kick = Vector3(
			randf_range(-0.04, 0.04) if heavy else randf_range(-0.028, 0.028),
			0.056 if heavy else 0.028, 0.0) * shake
		_kick_rot = Vector3(
			deg_to_rad(-4.6 if heavy else -2.2),
			deg_to_rad(randf_range(-1.2, 1.2) if heavy else randf_range(-0.85, 0.85)),
			deg_to_rad(randf_range(-1.05, 1.05) if heavy else randf_range(-0.7, 0.7))) * shake
	else:
		_trauma = clampf(0.3 * shake, 0.0, 1.0)
		_kick = Vector3(randf_range(-0.012, 0.012), 0.008, 0.0) * shake
		_kick_rot = Vector3(
			deg_to_rad(0.45),
			deg_to_rad(randf_range(-0.2, 0.2)),
			deg_to_rad(randf_range(-0.55, 0.55))) * shake


func land(impact: float) -> void:
	_dip = clampf(impact * land_dip, 0.0, land_dip * 2.0)
	add_trauma(clampf(impact * 0.45, 0.0, 0.7))
