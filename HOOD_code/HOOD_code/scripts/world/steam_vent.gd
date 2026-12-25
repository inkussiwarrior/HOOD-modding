extends Node3D

## Street steam vent (scenes/world/vfx/steam_vent.tscn): a manhole cover decal
## and a small GPUParticles3D steam plume. Cosmetic and local only.
## The plume emits only while its VisibleOnScreenNotifier3D is on screen and
## the camera is within [member emit_distance]; while on screen the distance
## is checked every [constant CHECK_SECONDS], off screen nothing runs. No
## camera (headless server) means no steam.

const CHECK_SECONDS := 0.5

## Camera distance (m) past which the plume stops emitting. The plume's
## visibility range fades it out a little further.
@export var emit_distance := 45.0

var _steam: GPUParticles3D
var _wait := 0.0


func _ready() -> void:
	_steam = $Steam as GPUParticles3D
	_steam.emitting = false
	set_process(false)
	var notifier := $OnScreen as VisibleOnScreenNotifier3D
	notifier.screen_entered.connect(_on_screen.bind(true))
	notifier.screen_exited.connect(_on_screen.bind(false))


func _on_screen(on: bool) -> void:
	set_process(on)
	_wait = 0.0
	if not on:
		_steam.emitting = false


func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = CHECK_SECONDS
	var cam := get_viewport().get_camera_3d()
	var near := cam != null and cam.global_position.distance_to(global_position) < emit_distance
	if _steam.emitting != near:
		_steam.emitting = near
