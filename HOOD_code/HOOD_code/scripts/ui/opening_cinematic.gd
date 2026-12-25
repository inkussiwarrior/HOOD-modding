class_name OpeningCinematic
extends CanvasLayer

## New-game opening ([method Boot.play_opening]): one continuous camera move
## at the kerb where a new game starts ([constant QuestSocket.INTRO_SPAWN]).
##
## A flying camera a few metres over the far side of the avenue pans from
## right to left while a taxi ([IntroTaxi]) drives in from the right in the
## kerb-side lane (traffic keeps right) and stops at the kerb beside the
## spawn. Its kerb-side door (the passenger's, the cab's right) swings open,
## the player's own body (the look they just made) stands beside it, the
## door shuts and the cab drives on; it is freed as soon as it is out of
## the camera's view. The camera then moves in on the player's face and
## closes to black; Boot fades back in on the first-person view with control
## restored. About 16.5 s plus Boot's fade. Esc skips (to black at once).
##
## The places come from the world: the spawn socket, the taxi's
## [constant QuestSocket.INTRO_TAXI_FROM] / [constant QuestSocket.INTRO_TAXI_TO]
## sockets and the camera marks under `QuestSockets/IntroCamera` (A, B, C).
## A world without them has no opening ([method plan_for] is empty) and the
## new game just starts at the spawn.
##
## Local to this machine (the host of a new household): its own camera and
## cab in [member WorldRuntime.local_fx], nothing goes over the network. The
## camera is the cull focus meanwhile ([method PlayerViews.set_focus]), with
## the cab's start pre-warmed. [constant TRACK] plays from the start with the
## ambience, effects and radios ducked; [method release] fades it out as the
## world fades in, then frees this.

signal finished

const PlayerViews := preload("res://scripts/core/player_views.gd")
const TRACK := "res://assets/Audio/Music/ogifeelthebeat-anyotherday.mp3"
## The camera marks, from the world root (A start, B taxi stopped, C leaving).
const CAMERA_MARKS := ^"QuestSockets/IntroCamera"
## The phases, in order ([member shot_index]); "seconds" is a rough length
## for tools (the real ones follow the map's distances).
enum Phase { ARRIVE, DROP, LEAVE, PUSH }
const PHASES: Array[Dictionary] = [
	{"name": "arrive", "seconds": 6.7},
	{"name": "drop", "seconds": 3.5},
	{"name": "leave", "seconds": 2.2},
	{"name": "push", "seconds": 4.2},
]

## The cab cruises in at this speed (m/s) and brakes over the last
## [constant BRAKE] metres to the kerb.
const CRUISE := 10.0
const BRAKE := 20.0
## Pulling away (m/s^2), up to [constant LEAVE_TOP] m/s.
const PULL_AWAY := 3.0
const LEAVE_TOP := 14.0
## Lane change into and out of the kerb: the turn starts this far (m along
## the road) before the stop and ends this far past it.
const SWERVE_IN := 18.0
const SWERVE_OUT := 16.0
## Stopped: the door opens after [constant DOOR_DELAY] s, stays open
## [constant DOOR_HOLD] s (the rider is out), then the cab waits
## [constant LEAVE_DELAY] s before it pulls away.
const DOOR_DELAY := 0.35
const DOOR_HOLD := 1.5
const LEAVE_DELAY := 0.7
## The rider shows once the door is this far open.
const RIDER_AT_DOOR := 0.5
## Seconds watching the cab go before the camera moves in.
const WATCH := 2.2
## The move in on the face, and the black closing over its last part.
const PUSH := 4.2
const FADE_OUT := 0.9
## Black lifting at the start.
const FADE_IN := 1.0
## A skip (Esc) closes to black this fast.
const SKIP_FADE := 0.25
## The move ends this far in front of the face, at [constant HEAD_HEIGHT]
## over the spawn, the last bend [constant NEAR_GAP] m out and
## [constant NEAR_RISE] m higher.
const FACE_GAP := 0.42
const HEAD_HEIGHT := 1.62
const NEAR_GAP := 3.2
const NEAR_RISE := 0.55
## The cab is freed after this long out of view, or this long after it
## pulled away whatever it does.
const GONE_AFTER := 0.25
const LEAVE_MAX := 10.0
## Lens.
const FOV := 58.0
const FACE_FOV := 48.0
## The look starts this far off straight across (degrees, from the camera's
## start toward the side the cab comes from), so the cab drives into the frame.
const PAN_FROM := 34.0
## Bus -> dB under its level while the cinematic plays. Radios go silent.
const DUCK := {&"Ambience": -16.0, &"Sfx": -12.0, &"Radio": -60.0}
const DUCK_SECONDS := 0.6
## Above the HUD and windows (2), under the loading card (50).
const LAYER := 3
const BAR_SHARE := 0.085
## The Esc hint: this far in from the right edge, over the bottom bar.
const HINT_MARGIN := 40.0
const HINT_TOP := -56.0
const HINT_BOTTOM := -30.0
## Lens air for the path checks ([method EstateCinematicWindow.lens_clear_at]):
## in the air, and at street level (the last metres of the move in).
const LENS_CLEARANCE := 0.8
const STREET_CLEARANCE := 0.5
## ... and this far from any pole wire (they have no collision).
const WIRE_CLEARANCE := 1.5

## Smoke only: plays this many times faster.
static var speed := 1.0
## Bench only (hitch_probe --probe-opening-bench A/B): false leaves culling on
## the player.
static var use_focus := true

## The phase on screen ([enum Phase]), -1 before the first.
var shot_index := -1
var camera: Camera3D
var music: AudioStreamPlayer
var taxi: IntroTaxi
## What [method plan_for] found ({} = no opening on this map).
var plan: Dictionary = {}
## Seconds since the start (scaled by [member speed]).
var clock := 0.0
## Where the cab stood still at the kerb (INF before), and whether it was
## still on screen when it was freed.
var taxi_stopped_at := Vector3.INF
var taxi_in_view := false
var taxi_freed := false
var skipped := false

var _black: ColorRect
var _skip_all := false
var _playing := false
var _bus_db := {}
var _player: Player
var _mouse_was := Input.MOUSE_MODE_VISIBLE
var _focus_id := 0
var _look := Vector3.ZERO
var _cam_curve: Curve3D
## [time, offset] knots of the camera along [member _cam_curve].
var _cam_knots: Array[Vector2] = []
var _cam_speeds: PackedFloat32Array = PackedFloat32Array()
var _leave_t := -1.0
var _out_of_view := 0.0


## The phases (name, rough seconds) for tools; the same on every map.
static func shots_for(_world_scene: String) -> Array:
	return PHASES


## The opening's places on the loaded world, or {} when it has none:
## `spawn` (the socket's transform), `facing` (its -Z, flat), `head`,
## `stop` (the cab at the kerb), `side` (+1 left door / -1 right),
## `arrive` / `leave` ([Curve3D] of the cab), `cams` (A, B, C), `face` and
## `near` (the end of the move in), `look0` (where the pan starts).
static func plan_for(tree: SceneTree) -> Dictionary:
	if tree == null or WorldRuntime.current == null:
		return {}
	var spawn := QuestSocket.first_of(QuestSocket.INTRO_SPAWN, tree)
	var from := QuestSocket.first_of(QuestSocket.INTRO_TAXI_FROM, tree)
	var to := QuestSocket.first_of(QuestSocket.INTRO_TAXI_TO, tree)
	var marks := WorldRuntime.current.get_node_or_null(CAMERA_MARKS)
	if spawn == null or from == null or to == null or marks == null:
		return {}
	var cams: Array[Vector3] = []
	for mark_name: String in ["A", "B", "C"]:
		var mark := marks.get_node_or_null(mark_name) as Node3D
		if mark == null:
			return {}
		cams.append(mark.global_position)
	var s := spawn.global_transform
	var facing := -s.basis.z
	facing.y = 0.0
	facing = facing.normalized() if facing.length_squared() > 0.0001 else Vector3.FORWARD
	var heading_in := _flat(from.global_basis.z)
	var heading_out := _flat(to.global_basis.z)
	var side := IntroTaxi.side_of(from.global_position, heading_in, s.origin)
	var stop := IntroTaxi.stop_for(s.origin, heading_in, side)
	stop.origin.y = from.global_position.y
	# In: down the from-line, then over to the kerb in the last SWERVE_IN m.
	var arrive := Curve3D.new()
	var in_at := from.global_position + heading_in * maxf((stop.origin - from.global_position).dot(heading_in) - SWERVE_IN, 4.0)
	arrive.add_point(from.global_position, Vector3.ZERO, heading_in * 6.0)
	arrive.add_point(in_at, -heading_in * 6.0, heading_in * 6.0)
	arrive.add_point(stop.origin, -heading_in * 7.0, Vector3.ZERO)
	# Out: back to the to-line SWERVE_OUT m on, then down it.
	var leave := Curve3D.new()
	var out_at := to.global_position + heading_out * ((stop.origin - to.global_position).dot(heading_out) + SWERVE_OUT)
	leave.add_point(stop.origin, Vector3.ZERO, heading_out * 7.0)
	leave.add_point(out_at, -heading_out * 6.0, heading_out * 6.0)
	leave.add_point(to.global_position, -heading_out * 6.0, Vector3.ZERO)
	var head := s.origin + Vector3.UP * HEAD_HEIGHT
	# The pan starts PAN_FROM degrees off the line from A to the stop, toward
	# the side the cab comes from.
	var across := _flat(stop.origin - cams[0])
	var toward := 1.0 if across.cross(_flat(from.global_position - cams[0])).y >= 0.0 else -1.0
	var look0 := cams[0] + across.rotated(Vector3.UP, deg_to_rad(PAN_FROM) * toward) \
		* cams[0].distance_to(stop.origin)
	look0.y = stop.origin.y + 1.0
	return {"spawn": s, "facing": facing, "head": head, "stop": stop, "side": side,
		"arrive": arrive, "leave": leave, "cams": cams,
		"near": head + facing * NEAR_GAP + Vector3.UP * NEAR_RISE,
		"face": head + facing * FACE_GAP, "look0": look0}


static func _flat(v: Vector3) -> Vector3:
	var f := Vector3(v.x, 0.0, v.z)
	return f.normalized() if f.length_squared() > 0.000001 else Vector3.FORWARD


## Seconds the cab takes from its start to the kerb on [param curve].
static func arrive_seconds(curve: Curve3D) -> float:
	var length := curve.get_baked_length()
	return maxf(length - BRAKE, 0.0) / CRUISE + 2.0 * minf(BRAKE, length) / CRUISE


## Metres along the arrive path at [param t] s: cruise, then an even brake.
static func arrive_offset(curve: Curve3D, t: float) -> float:
	var length := curve.get_baked_length()
	var brake := minf(BRAKE, length)
	var cruise_t := (length - brake) / CRUISE
	if t <= cruise_t:
		return CRUISE * t
	var tau := minf(t - cruise_t, 2.0 * brake / CRUISE)
	var decel := CRUISE * CRUISE / (2.0 * maxf(brake, 0.01))
	return minf(length - brake + CRUISE * tau - 0.5 * decel * tau * tau, length)


## Metres along the leave path [param t] s after pulling away.
static func leave_offset(t: float) -> float:
	var t_top := LEAVE_TOP / PULL_AWAY
	if t <= t_top:
		return 0.5 * PULL_AWAY * t * t
	return 0.5 * PULL_AWAY * t_top * t_top + LEAVE_TOP * (t - t_top)


## The cab's pose [param offset] m along [param curve] (front = +Z).
static func pose_on(curve: Curve3D, offset: float) -> Transform3D:
	var length := curve.get_baked_length()
	var o := clampf(offset, 0.0, length)
	var at := curve.sample_baked(o, true)
	var ahead := curve.sample_baked(minf(o + 0.6, length), true)
	var dir := ahead - at
	if dir.length_squared() < 0.0001:
		dir = at - curve.sample_baked(maxf(o - 0.6, 0.0), true)
	return Transform3D(Basis.looking_at(-_flat(dir), Vector3.UP), at)


## The phase start times for [param p] ([method plan_for]):
## [arrive, drop, leave, push, end].
static func timeline(p: Dictionary) -> PackedFloat32Array:
	var arrive := arrive_seconds(p["arrive"] as Curve3D)
	var drop := DOOR_DELAY + IntroTaxi.DOOR_SECONDS * 2.0 + DOOR_HOLD + LEAVE_DELAY
	return PackedFloat32Array([0.0, arrive, arrive + drop, arrive + drop + WATCH,
		arrive + drop + WATCH + PUSH])


## The camera's path for [param p]: A, B, C, the bend and the face.
static func camera_curve(p: Dictionary) -> Curve3D:
	var cams: Array = p["cams"]
	var pts: Array[Vector3] = [cams[0], cams[1], cams[2], p["near"], p["face"]]
	var curve := Curve3D.new()
	for i in pts.size():
		var prev: Vector3 = pts[maxi(i - 1, 0)]
		var next: Vector3 = pts[mini(i + 1, pts.size() - 1)]
		var tangent := (next - prev) * 0.22
		if i == pts.size() - 1:
			# Straight into the face along the facing line.
			tangent = -(p["facing"] as Vector3) * pts[i].distance_to(pts[i - 1]) * 0.35
		curve.add_point(pts[i], -tangent, tangent)
	return curve


## Camera points sampled along the whole move, for path checks:
## [{"at", "look", "street"}].
static func camera_samples(p: Dictionary, step: float = 0.5) -> Array[Dictionary]:
	var curve := camera_curve(p)
	var out: Array[Dictionary] = []
	var length := curve.get_baked_length()
	var n := maxi(8, ceili(length / step))
	var head: Vector3 = p["head"]
	var stop: Transform3D = p["stop"]
	for i in n + 1:
		var o := length * float(i) / float(n)
		var at := curve.sample_baked(o, true)
		var near_end := length - o < (p["near"] as Vector3).distance_to(p["face"]) + 0.5
		out.append({"at": at, "look": head if near_end else (stop.origin + head) * 0.5 + Vector3.UP * 0.3,
			"street": at.y - head.y < 1.2, "end": i == n})
	return out


func _init() -> void:
	name = "OpeningCinematic"
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	var frame := Control.new()
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.theme = UITheme.get_theme()
	add_child(frame)
	for top: bool in [true, false]:
		var bar := ColorRect.new()
		bar.color = Color.BLACK
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.anchor_right = 1.0
		bar.anchor_top = 0.0 if top else 1.0 - BAR_SHARE
		bar.anchor_bottom = BAR_SHARE if top else 1.0
		frame.add_child(bar)
	# Bottom right, over the bottom letterbox bar.
	var hint := InputHints.key_line("[ESC] Skip", UITheme.FONT_SM, UITheme.TEXT_MUTED)
	hint.name = "Hint"
	hint.alignment = FlowContainer.ALIGNMENT_END
	hint.anchor_left = 0.0
	hint.anchor_right = 1.0
	hint.anchor_top = 1.0
	hint.anchor_bottom = 1.0
	hint.offset_left = HINT_MARGIN
	hint.offset_right = -HINT_MARGIN
	hint.offset_top = HINT_TOP
	hint.offset_bottom = HINT_BOTTOM
	frame.add_child(hint)
	_black = ColorRect.new()
	_black.color = Color.BLACK
	_black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.add_child(_black)


## Plays the opening and returns on black with the player back in first
## person at the spawn (at once when this map has no opening).
func play() -> void:
	plan = plan_for(get_tree()) if is_inside_tree() else {}
	if plan.is_empty():
		visible = false
		finished.emit()
		return
	_playing = true
	_start_music()
	_duck(true)
	_stage_player()
	camera = Camera3D.new()
	camera.name = "OpeningCamera"
	camera.far = 900.0
	camera.fov = FOV
	camera.cull_mask = BuildingInterior.without_fp(camera.cull_mask)
	WorldRuntime.current.local_fx.add_child(camera)
	camera.make_current()
	taxi = IntroTaxi.new()
	WorldRuntime.current.local_fx.add_child(taxi)
	taxi.use_side(float(plan["side"]))
	var arrive := plan["arrive"] as Curve3D
	taxi.place(pose_on(arrive, 0.0), 0.0)
	_build_camera_path()
	_look = plan["look0"]
	_place_camera(0.0, 0.0)
	if use_focus:
		PlayerViews.set_focus(camera, PackedVector3Array([arrive.sample_baked(0.0),
			(plan["leave"] as Curve3D).sample_baked((plan["leave"] as Curve3D).get_baked_length())]))
		_focus_id = camera.get_instance_id()
	_mouse_was = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	var times := timeline(plan)
	clock = 0.0
	_set_black(1.0)
	while not _skip_all and clock < times[4]:
		var dt := get_process_delta_time() * speed
		if not _tick(dt, times):
			_skip_all = true
			break
		await get_tree().process_frame
		clock += get_process_delta_time() * speed
	if _skip_all:
		skipped = true
		# Close fast, still moving.
		while _black != null and _black.color.a < 1.0 and is_inside_tree():
			var dt := get_process_delta_time() * speed
			clock += dt
			_tick(dt, times, true)
			_set_black(_black.color.a + get_process_delta_time() * speed / SKIP_FADE)
			await get_tree().process_frame
	_set_black(1.0)
	_free_taxi()
	_playing = false
	_restore_view()
	visible = false
	finished.emit()


func _tick(dt: float, times: PackedFloat32Array, closing: bool = false) -> bool:
	if camera == null or not is_instance_valid(camera) or not camera.is_inside_tree():
		return false
	var phase: int = Phase.ARRIVE
	for i in range(3, 0, -1):
		if clock >= times[i]:
			phase = i
			break
	if phase != shot_index:
		shot_index = phase
	_tick_taxi(dt, times)
	_place_camera(clock, dt)
	if closing:
		return true
	var black := 0.0
	if clock < FADE_IN:
		black = 1.0 - clock / FADE_IN
	elif clock > times[4] - FADE_OUT:
		black = (clock - (times[4] - FADE_OUT)) / FADE_OUT
	_set_black(black)
	return true


func _tick_taxi(dt: float, times: PackedFloat32Array) -> void:
	if taxi == null or not is_instance_valid(taxi):
		return
	var stopped := times[1]
	if clock < stopped:
		taxi.place(pose_on(plan["arrive"] as Curve3D, arrive_offset(plan["arrive"] as Curve3D, clock)), dt)
		return
	var door_open := stopped + DOOR_DELAY
	var door_shut := door_open + IntroTaxi.DOOR_SECONDS + DOOR_HOLD
	var pull := door_shut + IntroTaxi.DOOR_SECONDS + LEAVE_DELAY
	if clock < pull:
		if taxi_stopped_at == Vector3.INF:
			taxi_stopped_at = taxi.global_position
		taxi.place(plan["stop"] as Transform3D, dt)
		taxi.set_door(1.0 if clock >= door_open and clock < door_shut else 0.0)
		taxi.tick_door(dt)
		if taxi.door_amount >= RIDER_AT_DOOR:
			_show_rider()
		return
	taxi.tick_door(dt)
	var leave := plan["leave"] as Curve3D
	var offset := leave_offset(clock - pull)
	taxi.place(pose_on(leave, offset), dt)
	_show_rider()
	if _leave_t < 0.0:
		_leave_t = clock
	var seen := _taxi_visible()
	_out_of_view = 0.0 if seen else _out_of_view + dt
	if _out_of_view >= GONE_AFTER or offset >= leave.get_baked_length() or clock - _leave_t > LEAVE_MAX:
		_free_taxi()


## True while any corner of the cab's box is inside the camera's view.
func _taxi_visible() -> bool:
	if taxi == null or not is_instance_valid(taxi) or camera == null or not is_instance_valid(camera):
		return false
	var box := taxi.world_box()
	for i in 8:
		if camera.is_position_in_frustum(box.get_endpoint(i)):
			return true
	return false


func _free_taxi() -> void:
	if taxi == null or not is_instance_valid(taxi):
		taxi = null
		return
	taxi_in_view = _taxi_visible()
	taxi.queue_free()
	taxi = null
	taxi_freed = true


func _build_camera_path() -> void:
	_cam_curve = camera_curve(plan)
	var times := timeline(plan)
	var cams: Array = plan["cams"]
	var knots_at: Array[Vector3] = [cams[0], cams[1], cams[2], plan["near"], plan["face"]]
	var knot_t := [0.0, times[1], times[3], times[3] + PUSH * 0.55, times[4]]
	_cam_knots.clear()
	for i in knots_at.size():
		var o := _cam_curve.get_closest_offset(knots_at[i]) if i > 0 else 0.0
		if i == knots_at.size() - 1:
			o = _cam_curve.get_baked_length()
		_cam_knots.append(Vector2(float(knot_t[i]), o))
	# Monotone speeds at the knots: drifting at the start (under the fade),
	# still at the face.
	_cam_speeds.resize(_cam_knots.size())
	for i in _cam_knots.size():
		var before := _slope(i - 1)
		var after := _slope(i)
		if i == 0:
			_cam_speeds[i] = after * 0.6
		elif i == _cam_knots.size() - 1:
			_cam_speeds[i] = 0.0
		elif before <= 0.0 or after <= 0.0:
			_cam_speeds[i] = 0.0
		else:
			_cam_speeds[i] = 2.0 * before * after / (before + after)


func _slope(i: int) -> float:
	if i < 0 or i + 1 >= _cam_knots.size():
		return 0.0
	var a := _cam_knots[i]
	var b := _cam_knots[i + 1]
	return (b.y - a.y) / maxf(b.x - a.x, 0.001)


## Offset along the camera path at [param t] (cubic Hermite through the knots).
func _cam_offset(t: float) -> float:
	if _cam_knots.is_empty():
		return 0.0
	if t <= _cam_knots[0].x:
		return _cam_knots[0].y
	for i in _cam_knots.size() - 1:
		var a := _cam_knots[i]
		var b := _cam_knots[i + 1]
		if t > b.x:
			continue
		var h := maxf(b.x - a.x, 0.001)
		var s := (t - a.x) / h
		var s2 := s * s
		var s3 := s2 * s
		return (2.0 * s3 - 3.0 * s2 + 1.0) * a.y + (s3 - 2.0 * s2 + s) * h * _cam_speeds[i] \
			+ (-2.0 * s3 + 3.0 * s2) * b.y + (s3 - s2) * h * _cam_speeds[i + 1]
	return _cam_knots[_cam_knots.size() - 1].y


func _place_camera(t: float, dt: float) -> void:
	if camera == null or not is_instance_valid(camera) or not camera.is_inside_tree():
		return
	var times := timeline(plan)
	var at := _cam_curve.sample_baked(_cam_offset(t), true)
	var stop := plan["stop"] as Transform3D
	var head: Vector3 = plan["head"]
	var target: Vector3
	if t < times[1] + 0.6:
		# The pan: from left of the kerb to the stop, easing out as the cab
		# brakes; the cab outruns it into the frame and the camera catches up.
		var k := clampf(t / (times[1] + 0.6), 0.0, 1.0)
		k = 1.0 - pow(1.0 - k, 2.2)
		target = (plan["look0"] as Vector3).lerp((stop.origin + head) * 0.5 + Vector3.UP * 0.1, k)
		_look = target
	else:
		if t < times[2]:
			target = (stop.origin + head) * 0.5 + Vector3.UP * 0.1
		elif t < times[3]:
			target = head.lerp(stop.origin, 0.15) - Vector3.UP * 0.35
		else:
			target = head
		var rate := 2.2 if t < times[3] else 4.0
		_look = _look.lerp(target, 1.0 - exp(-rate * dt))
		if t > times[4] - PUSH * 0.35:
			_look = head
	camera.global_position = at
	if at.distance_squared_to(_look) > 0.0001:
		camera.look_at(_look, Vector3.UP)
	var push_k := clampf((t - times[3]) / PUSH, 0.0, 1.0)
	camera.fov = lerpf(FOV, FACE_FOV, push_k * push_k * (3.0 - 2.0 * push_k))


## The player's own body stands at the spawn, hidden until the door opens.
func _stage_player() -> void:
	_player = UIManager.local_player as Player
	if _player == null:
		return
	var s := plan["spawn"] as Transform3D
	var facing: Vector3 = plan["facing"]
	_player.teleport(s.origin + Vector3.UP * 0.05)
	_player.set_look_angles(atan2(-facing.x, -facing.z), 0.0)
	_player.set_cinematic_body(true)
	_player.visible = false


func _show_rider() -> void:
	if _player != null and is_instance_valid(_player) and not _player.visible:
		_player.visible = true


## Back to the player's eyes (under the black).
func _restore_view() -> void:
	_drop_focus()
	if _player != null and is_instance_valid(_player):
		_player.visible = true
		_player.set_cinematic_body(false)
		if not plan.is_empty():
			var facing: Vector3 = plan["facing"]
			_player.set_look_angles(atan2(-facing.x, -facing.z), 0.0)
	if Input.mouse_mode == Input.MOUSE_MODE_HIDDEN:
		Input.mouse_mode = _mouse_was
	if camera != null and is_instance_valid(camera):
		camera.clear_current(false)
		camera.queue_free()
	camera = null
	var player := UIManager.local_player as Player
	if player != null and player.camera != null:
		player.camera.make_current()


func _drop_focus() -> void:
	if _focus_id != 0:
		PlayerViews.clear_focus(_focus_id)
	_focus_id = 0


func _set_black(alpha: float) -> void:
	if _black != null:
		_black.color.a = clampf(alpha, 0.0, 1.0)


## Esc: straight to the end.
func skip() -> void:
	if _playing:
		_skip_all = true


func _input(event: InputEvent) -> void:
	if not _playing:
		return
	# Nothing reaches the game meanwhile (map, chat, pause, HUD toggle).
	if event is InputEventKey or event is InputEventMouseButton or event is InputEventJoypadButton:
		get_viewport().set_input_as_handled()
	if not event.is_pressed() or event.is_echo():
		return
	if event.is_action_pressed(&"ui_pause"):
		_skip_all = true
	# Controller: B or Start (the pause button) skips too.
	elif Pad.is_pad_event(event) and event is InputEventJoypadButton \
			and (event as InputEventJoypadButton).button_index in [JOY_BUTTON_B, JOY_BUTTON_START]:
		_skip_all = true


func _start_music() -> void:
	if Music.is_playing():
		Music.pause()
	music = AudioStreamPlayer.new()
	music.name = "OpeningMusic"
	music.bus = &"Music"
	music.stream = Music.stream_for(TRACK)
	add_child(music)
	if music.stream != null:
		music.play(0.0)


## The ambience, effects and radios go under the music, or come back.
func _duck(on: bool, seconds: float = DUCK_SECONDS) -> void:
	for bus: StringName in DUCK:
		var idx := AudioServer.get_bus_index(String(bus))
		if idx < 0:
			continue
		if on:
			_bus_db[bus] = AudioServer.get_bus_volume_db(idx)
		elif not _bus_db.has(bus):
			continue
		var to := _bus_target(bus, on)
		var tween := create_tween()
		tween.tween_method(func(db: float) -> void: AudioServer.set_bus_volume_db(idx, db),
			AudioServer.get_bus_volume_db(idx), to, seconds)


func _bus_target(bus: StringName, on: bool) -> float:
	return float(_bus_db[bus]) + (float(DUCK[bus]) if on else 0.0)


func _unduck_now() -> void:
	for bus: StringName in _bus_db:
		var idx := AudioServer.get_bus_index(String(bus))
		if idx >= 0:
			AudioServer.set_bus_volume_db(idx, _bus_target(bus, false))
	_bus_db.clear()


func _exit_tree() -> void:
	# Freed mid-play (a session end, a quit): never leave the focus, the cab
	# or the third-person body behind.
	_drop_focus()
	_free_taxi()
	if _player != null and is_instance_valid(_player):
		_player.set_cinematic_body(false)
		_player.visible = true


## Fades the music out and the ducked buses back in over [param seconds],
## then frees this. Safe mid-play (the session ended): the opening stops and
## the view comes back first.
func release(seconds: float = 1.45) -> void:
	if _playing:
		_skip_all = true
		_set_black(1.0)
		while _playing:
			await get_tree().process_frame
	_duck(false, seconds)
	if music != null and music.playing:
		var tween := create_tween()
		tween.tween_property(music, ^"volume_db", -60.0, seconds)
	await get_tree().create_timer(seconds).timeout
	_unduck_now()
	if music != null:
		music.stop()
	queue_free()
