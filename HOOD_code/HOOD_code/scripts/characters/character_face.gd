class_name CharacterFace
extends Node

## Blinks, glances and follows nearby players with the painted eyes of a
## customizable head. CharacterVisual adds this when the rig has a HEAD
## surface. The shader draws; this only writes `look_anim` each frame.

## Players farther than this are ignored.
@export var look_range: float = 6.0
## Half-angle of the cone in front of the face that can catch the eyes.
@export var look_cone_degrees: float = 65.0
## Eye travel in head yaw / pitch (radians) that maps to a full iris shift.
@export var gaze_yaw_range: float = 0.6
@export var gaze_pitch_range: float = 0.45
@export var gaze_speed: float = 14.0
## Skip the work when the active camera is farther than this.
@export var active_distance: float = 30.0

const SCAN_SECONDS := 0.2
const BLINK_SECONDS := 0.16

var host: CharacterVisual
## When set (creator preview), the eyes follow this instead of players.
var look_target: Node3D

var _gaze := Vector2.ZERO
var _gaze_goal := Vector2.ZERO
var _glance_left := 1.0
var _blink_left := 2.0
var _blink_t := -1.0
var _double_blink := false
var _scan_left := 0.0
var _target: Node3D
var _talk_t := 0.0


func _ready() -> void:
	_blink_left = randf_range(1.0, 4.0)
	_scan_left = randf() * SCAN_SECONDS


func _process(delta: float) -> void:
	if host == null or host.mesh == null or not host.is_visible_in_tree():
		return
	if look_target == null and not _near_camera():
		return
	var lid := _update_blink(delta)
	if host.is_ragdolling():
		lid = 1.0
	_update_gaze_goal(delta)
	_gaze = _gaze.lerp(_gaze_goal, 1.0 - exp(-gaze_speed * delta))
	var mouth := 0.0
	if host.is_talking():
		_talk_t += delta
		mouth = clampf(0.55 + 0.45 * sin(_talk_t * 15.0) * sin(_talk_t * 4.3 + 1.0), 0.0, 1.0)
	else:
		_talk_t = 0.0
	CharacterLook.write_anim(host.mesh, _gaze, lid, mouth)


func _near_camera() -> bool:
	var viewport := host.get_viewport()
	var cam := viewport.get_camera_3d() if viewport != null else null
	if cam == null:
		return true
	return cam.global_position.distance_squared_to(host.global_position) \
		< active_distance * active_distance


func _update_blink(delta: float) -> float:
	if _blink_t >= 0.0:
		_blink_t += delta
		if _blink_t >= BLINK_SECONDS:
			_blink_t = -1.0
			if _double_blink:
				_double_blink = false
				_blink_left = 0.09
			else:
				_blink_left = randf_range(2.2, 5.5)
				_double_blink = randf() < 0.18
		else:
			# Shut fast, open a little slower.
			var k := _blink_t / BLINK_SECONDS
			return clampf(k / 0.35, 0.0, 1.0) if k < 0.35 else clampf(1.0 - (k - 0.45) / 0.55, 0.0, 1.0)
		return 0.0
	_blink_left -= delta
	if _blink_left <= 0.0:
		_blink_t = 0.0
	return 0.0


func _update_gaze_goal(delta: float) -> void:
	_scan_left -= delta
	if look_target == null and _scan_left <= 0.0:
		_scan_left = SCAN_SECONDS
		_target = _nearest_player_head()
	var target := look_target if look_target != null else _target
	if target != null and is_instance_valid(target):
		var aim: Variant = _gaze_toward(_target_point(target))
		if aim != null:
			_gaze_goal = aim
			return
	_glance_left -= delta
	if _glance_left <= 0.0:
		_glance_left = randf_range(1.2, 3.6)
		_gaze_goal = Vector2.ZERO if randf() < 0.45 \
			else Vector2(randf_range(-0.7, 0.7), randf_range(-0.3, 0.25))


## Iris offset (-1..1) toward a world point, or null when it is behind the face.
func _gaze_toward(world: Vector3) -> Variant:
	var head := host.head_global_transform()
	var local := head.affine_inverse() * world - CharacterLook.EYE_ORIGIN
	if local.length_squared() < 0.0001:
		return null
	var dir := local.normalized()
	if dir.z < cos(deg_to_rad(look_cone_degrees)):
		return null
	var yaw := atan2(dir.x, dir.z)
	var pitch := atan2(dir.y, Vector2(dir.x, dir.z).length())
	return Vector2(
		clampf(yaw / gaze_yaw_range, -1.0, 1.0),
		clampf(pitch / gaze_pitch_range, -1.0, 1.0))


func _nearest_player_head() -> Node3D:
	var best: Node3D = null
	var best_d := look_range * look_range
	var head := host.head_global_transform()
	var eye := head * CharacterLook.EYE_ORIGIN
	for node: Node in host.get_tree().get_nodes_in_group(&"player"):
		var other := node as Node3D
		if other == null or other.is_ancestor_of(host):
			continue
		var point := _target_point(other)
		var d := eye.distance_squared_to(point)
		if d > best_d:
			continue
		if _gaze_toward(point) == null:
			continue
		best_d = d
		best = other
	return best


func _target_point(target: Node3D) -> Vector3:
	var cam := target.get(&"camera") as Camera3D if &"camera" in target else null
	if cam != null and cam.is_inside_tree():
		return cam.global_position
	var vis := target.get(&"character") as CharacterVisual if &"character" in target else null
	if vis != null and vis.skeleton != null:
		return vis.head_global_transform() * CharacterLook.EYE_ORIGIN
	if target is Camera3D:
		return target.global_position
	return target.global_position + Vector3.UP * 1.6
