class_name ViewFocus
extends Node

## Local only: eases the first-person view onto someone you talk to and narrows
## the field of view a little while a talk is open (NPC dialogue sheets, a
## stick-up). Lives under the local [Player] (made on first use) and only
## processes while it has work.
##
## The turn is a smoothstep from where the view was to the face, over a time
## that grows with the angle (a glance for a vendor you already face, about a
## second for someone behind you), then it keeps following a moving face.
## The view aims a little below the eyes so the head sits in the upper part
## of the frame with the chest under it. Tuning: the constants at the top.
## The zoom is a scale on the player's own FOV setting ([member fov_scale],
## read by [HandHolder] / [method Player._apply_config]), eased in and out.

# --- Tuning -----------------------------------------------------------------
# The knobs for how a talk frames the speaker. Edit and run: nothing else
# needs to change (the smoke check reads these names).

## How far a talk zooms in: the field of view at full zoom, as a share of the
## player's FOV setting. 1 = no zoom, lower = closer. Useful 0.65-0.95; below
## about 0.65 a close speaker's head starts to leave the frame.
const ZOOM_SCALE := 0.78
## How far below the eyes the view aims, in metres down the body, so the face
## sits in the upper part of the frame with the shoulders and chest below it.
## 0 = eyes dead centre (the old framing). Useful 0.0-0.4.
const BODY_DROP := 0.24
## Cap on [constant BODY_DROP] as a share of the half-frame height at full
## zoom: the eyes never sit higher than this above the middle of the screen,
## so a close or tall speaker keeps the whole head in frame. 0 = eyes
## centred, 1 = eyes on the top edge. Useful 0.2-0.55.
const FACE_MAX_UP := 0.42
## Zoom ease in and out (exponential rate; 4 settles in about 0.6 s, higher
## is snappier). Useful 2-10.
const ZOOM_RATE := 4.0
## Turn time in seconds: [constant TURN_MIN] for a speaker already in front,
## [constant TURN_MAX] for one right behind (in between by angle). Useful
## 0.15-0.6 and 0.6-1.6.
const TURN_MIN := 0.3
const TURN_MAX := 1.1
## Once on the speaker, how hard the view keeps following them (exponential
## rate). Useful 4-12.
const FOLLOW_RATE := 7.0
# ------------------------------------------------------------------------------

## Eye height over the head bone's origin (the base of the skull). A model
## fact, not a taste knob.
const FACE_RISE := 0.08

## Multiplies the hip FOV (1 = the player's setting). One local player per
## process, so this is static.
static var fov_scale := 1.0

var _target: Node3D
var _turn := true
var _zoom_goal := 0.0
var _zoom := 0.0
var _t := 0.0
var _turn_time := TURN_MIN
var _from := Vector2.ZERO
## The turn's yaw sweep, signed, fixed at the start: a face right behind
## would otherwise flip between turning left and right from frame to frame.
var _span := 0.0
var _want0 := 0.0
var _turned := false


## The local player's focus node (made on first use), or null.
static func local() -> ViewFocus:
	var player := UIManager.local_player as Player
	if player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return null
	var node := player.get_node_or_null(^"ViewFocus") as ViewFocus
	if node == null:
		node = ViewFocus.new()
		node.name = "ViewFocus"
		player.add_child(node)
	return node


## Turn the local view onto [param target] (face high in the frame, see
## [constant BODY_DROP]) and zoom in. The same
## target again keeps the turn already running.
static func focus(target: Node3D, turn: bool = true, zoom: bool = true) -> void:
	var node := local()
	if node != null and target != null and is_instance_valid(target):
		node._begin(target, turn, zoom)


## Stop following and zoom back out (only when [param target] is the one in
## focus, or null for any).
static func release(target: Node3D = null) -> void:
	var player := UIManager.local_player as Player
	if player == null or not is_instance_valid(player):
		fov_scale = 1.0
		return
	var node := player.get_node_or_null(^"ViewFocus") as ViewFocus
	if node != null and (target == null or node._target == target):
		node._end()


## Something is in focus on this machine (tests, HUD).
static func is_focused() -> bool:
	var player := UIManager.local_player as Player
	var node := player.get_node_or_null(^"ViewFocus") as ViewFocus \
		if player != null and is_instance_valid(player) else null
	return node != null and node._target != null and is_instance_valid(node._target)


func _ready() -> void:
	set_process(false)


func _exit_tree() -> void:
	fov_scale = 1.0


func _begin(target: Node3D, turn: bool, zoom: bool) -> void:
	var player := get_parent() as Player
	if player == null:
		return
	if target != _target:
		_t = 0.0
		_turned = false
		var now := player.look_angles()
		_from = now
		var want := _angles_to(player, target)
		_want0 = want.x
		_span = angle_difference(now.x, want.x)
		var span := maxf(absf(_span), absf(want.y - now.y))
		_turn_time = lerpf(TURN_MIN, TURN_MAX, clampf(span / PI, 0.0, 1.0))
	_target = target
	_turn = turn
	_zoom_goal = 1.0 if zoom else 0.0
	set_process(true)


func _end() -> void:
	_target = null
	_zoom_goal = 0.0
	set_process(true)


func _process(delta: float) -> void:
	var player := get_parent() as Player
	if player == null:
		set_process(false)
		return
	if _target != null and not is_instance_valid(_target):
		_end()
	if _target != null and _turn and _can_steer(player):
		_steer(player, delta)
	_zoom = lerpf(_zoom, _zoom_goal, 1.0 - exp(-ZOOM_RATE * delta))
	if absf(_zoom - _zoom_goal) < 0.01:
		_zoom = _zoom_goal
	fov_scale = lerpf(1.0, ZOOM_SCALE, smoothstep(0.0, 1.0, _zoom))
	if _target == null and _zoom <= 0.0:
		fov_scale = 1.0
		set_process(false)


func _steer(player: Player, delta: float) -> void:
	var want := _angles_to(player, _target)
	var yaw: float
	var pitch: float
	if not _turned:
		_t += delta
		var k := smoothstep(0.0, 1.0, clampf(_t / maxf(_turn_time, 0.01), 0.0, 1.0))
		# The sweep chosen at the start, plus however far the face has moved since.
		yaw = _from.x + (_span + angle_difference(_want0, want.x)) * k
		pitch = lerpf(_from.y, want.y, k)
		_turned = _t >= _turn_time
	else:
		var now := player.look_angles()
		var w := 1.0 - exp(-FOLLOW_RATE * delta)
		yaw = lerp_angle(now.x, want.x, w)
		pitch = lerpf(now.y, want.y, w)
	player.set_look_angles(yaw, pitch)


## On foot only: seated and driving views have their own rigs.
func _can_steer(player: Player) -> bool:
	return not player.is_in_vehicle() and not player.is_sitting() and not player.is_dead()


## Body yaw and camera pitch that frame [param target]: centred left to
## right, the aim [constant BODY_DROP] below the eyes, capped by
## [constant FACE_MAX_UP] so the head stays in frame up close.
static func _angles_to(player: Player, target: Node3D) -> Vector2:
	var eye := player.camera.global_position if player.camera != null 		else player.global_position + Vector3.UP * 1.6
	var to := face_point(target) - eye
	var flat := maxf(Vector2(to.x, to.z).length(), 0.05)
	var face_pitch := atan2(to.y, flat)
	var drop := face_pitch - atan2(to.y - BODY_DROP, flat)
	drop = clampf(drop, 0.0, FACE_MAX_UP * half_view_angle())
	return Vector2(atan2(-to.x, -to.z), face_pitch - drop)


## Half the vertical view angle at full zoom, in radians (the camera keeps
## its height, so [member Camera3D.fov] is the vertical angle).
static func half_view_angle() -> float:
	return deg_to_rad(GameConfig.field_of_view * ZOOM_SCALE) * 0.5


## Where a face is: the character's head bone, else head height on the body.
static func face_point(target: Node3D) -> Vector3:
	var visual := target.get(&"character") as CharacterVisual if target is Npc else null
	if visual != null and is_instance_valid(visual) and visual.is_inside_tree():
		return visual.head_global_transform().origin + Vector3.UP * FACE_RISE
	return target.global_position + Vector3.UP * 1.6
