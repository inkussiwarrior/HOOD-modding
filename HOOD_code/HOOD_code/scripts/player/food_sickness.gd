class_name FoodSickness
extends Node

## Food poisoning from eating raw meat ([member ItemData.makes_sick]).
## Runs on the owning client, like movement: the screen turns poisoned
## (HUD reads [method amount]), the walk slows and sways, then the head
## drops and the player vomits while still shuffling forward, then it passes.
## The vomit spray is broadcast so everyone nearby sees it.

## Seconds of queasiness before the vomit.
const QUEASY_SECONDS := 4.5
## How long the head stays down while vomiting.
const VOMIT_SECONDS := 2.8
## Seconds to get back to normal afterwards.
const RECOVER_SECONDS := 3.5
## Walk speed while sick (1 = normal).
const SICK_SPEED := 0.55
const VOMIT_SPEED := 0.3
## How far the camera tips down while vomiting.
const VOMIT_PITCH := deg_to_rad(32.0)
const SWAY_ROLL := deg_to_rad(3.0)

var _player: Player
## Seconds since it started; < 0 when not sick.
var _t: float = -1.0
var _vomited := false


func setup(player: Player) -> void:
	_player = player
	set_process(false)


func is_sick() -> bool:
	return _t >= 0.0


## Local: start (or restart) the sickness. Eating more raw meat while sick
## starts it over.
func start() -> void:
	_t = 0.0
	_vomited = false
	set_process(true)


## 0..1 strength of the poisoned screen.
func amount() -> float:
	if _t < 0.0:
		return 0.0
	var end := QUEASY_SECONDS + VOMIT_SECONDS
	if _t < 1.5:
		return _t / 1.5
	if _t < end:
		return 1.0
	return clampf(1.0 - (_t - end) / RECOVER_SECONDS, 0.0, 1.0)


func speed_multiplier() -> float:
	if _t < 0.0:
		return 1.0
	if _vomiting():
		return VOMIT_SPEED
	return lerpf(1.0, SICK_SPEED, amount())


## Extra head tilt (pitch down, roll sway) for [HeadMotion].
func head_tilt() -> Vector2:
	if _t < 0.0:
		return Vector2.ZERO
	var pitch := 0.0
	var start := QUEASY_SECONDS
	var end := QUEASY_SECONDS + VOMIT_SECONDS
	if _t >= start - 0.4 and _t < end:
		pitch = VOMIT_PITCH * smoothstep(start - 0.4, start, _t)
	elif _t >= end:
		pitch = VOMIT_PITCH * (1.0 - smoothstep(end, end + 0.9, _t))
	var roll := sin(_t * 1.7) * SWAY_ROLL * amount()
	# Heaves while the spray comes out.
	if _vomiting():
		pitch += sin(_t * 9.0) * deg_to_rad(2.5)
	return Vector2(pitch, roll)


func _vomiting() -> bool:
	return _t >= QUEASY_SECONDS and _t < QUEASY_SECONDS + VOMIT_SECONDS


func _process(delta: float) -> void:
	if _t < 0.0:
		set_process(false)
		return
	_t += delta
	if not _vomited and _t >= QUEASY_SECONDS + 0.2:
		_vomited = true
		if _player != null:
			_player.broadcast_vomit()
	if _t >= QUEASY_SECONDS + VOMIT_SECONDS + RECOVER_SECONDS:
		_t = -1.0
		set_process(false)


## Every peer: a short spray from [param mouth] along [param forward].
static func spawn_vomit(parent: Node3D, mouth: Vector3, forward: Vector3) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var fx := CPUParticles3D.new()
	fx.name = "Vomit"
	fx.one_shot = false
	fx.amount = 70
	fx.lifetime = 0.9
	fx.explosiveness = 0.0
	fx.local_coords = false
	fx.direction = forward.normalized() + Vector3.DOWN * 0.35
	fx.spread = 12.0
	fx.initial_velocity_min = 2.2
	fx.initial_velocity_max = 3.4
	fx.gravity = Vector3(0, -9.0, 0)
	fx.scale_amount_min = 0.025
	fx.scale_amount_max = 0.055
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 6
	mesh.rings = 3
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.52, 0.22)
	mat.roughness = 0.35
	mesh.material = mat
	fx.mesh = mesh
	parent.add_child(fx)
	fx.global_position = mouth
	fx.emitting = true
	var tree := parent.get_tree()
	tree.create_timer(VOMIT_SECONDS - 0.6).timeout.connect(func() -> void:
		if is_instance_valid(fx):
			fx.emitting = false)
	tree.create_timer(VOMIT_SECONDS + 1.0).timeout.connect(func() -> void:
		if is_instance_valid(fx):
			fx.queue_free())
