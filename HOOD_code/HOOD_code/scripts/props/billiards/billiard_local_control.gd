extends Node

## Local half of a billiards table: cue in hand, aim camera, pull-back
## stroke, aim guide and HUD. [BilliardTable] creates it while the local
## player is at the table and frees it when they leave.
##
## WALK   free movement with the cue. RMB / LMB aims, hold R re-racks, E leaves.
## AIM    table lock held. Mouse X turns the shot, mouse Y tilts the camera,
##        wheel zooms, Shift slows the aim, WASD moves the cue tip (spin).
##        Hold LMB and pull the mouse back for power, release to strike.
## STROKE cue animation, then the shot is sent.
## WATCH  camera rises over the table until the balls settle.

const CameraClip := preload("res://scripts/core/camera_clip.gd")

enum Mode { WALK, AIM, STROKE, WATCH }

const AIM_SENS := 0.5
const FINE_SENS := 0.1
const PITCH_SENS := 0.45
## Pull-back metres per radian of mouse travel (scaled by look sensitivity).
const PULL_SENS := 0.5
const MAX_PULL := 0.28
const MIN_PULL := 0.012
const MIN_SPEED := 0.3
const MAX_SPEED := 5.4
const POWER_CURVE := 1.6
const SPIN_RATE := 1.6
const SPIN_LIMIT := 0.8
const PITCH_MIN := 0.07
const PITCH_MAX := 1.25
const DIST_MIN := 0.4
const DIST_MAX := 1.8
const AIM_PITCH := 0.24
const AIM_DIST := 0.85
const WATCH_PITCH := 0.95
const WATCH_DIST := 2.1
const BLEND_RATE := 3.2
const AIM_SEND_INTERVAL := 0.05
const RACK_HOLD := 0.9
const WATCH_MIN := 0.5
const WATCH_REST_GRACE := 0.8
const BODY_GAP := 0.42
const LEAVE_DISTANCE := 5.4
const GUIDE_LENGTH := 0.3

var table: BilliardTable
var player: Player
var mode := Mode.WALK

var _angle := 0.0
var _pull := 0.0
var _pulling := false
var _spin := Vector2.ZERO
var _awaiting_lock := false
var _shot_speed := 0.0
var _stroke_left := 0.0
var _watch_t := 0.0
var _rest_t := 0.0
var _watch_pivot := Vector3.ZERO
var _rack_hold := 0.0
var _rack_sent := false
var _send_left := 0.0
var _sent := Vector4(INF, INF, INF, INF)

var _cam: Camera3D
var _cam_owned := false
var _return_cam: Camera3D
var _blend := 0.0
var _cam_angle := 0.0
var _cam_pitch := AIM_PITCH
var _cam_dist := AIM_DIST
var _cam_pivot := Vector3.ZERO
var _arm := -1.0

var _hud: BilliardHud
var _guide: MeshInstance3D
var _guide_mesh: ImmediateMesh
var _guide_mat: StandardMaterial3D


func setup(p_table: BilliardTable, p_player: Player) -> void:
	table = p_table
	player = p_player
	_hud = BilliardHud.new()
	_hud.name = "BilliardHud"
	get_tree().root.add_child(_hud)
	_guide_mesh = ImmediateMesh.new()
	_guide_mat = StandardMaterial3D.new()
	_guide_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_guide_mat.vertex_color_use_as_albedo = true
	_guide_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_guide = MeshInstance3D.new()
	_guide.name = "AimGuide"
	_guide.mesh = _guide_mesh
	_guide.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_guide.visible = false
	table.add_child(_guide)
	set_process(true)


func shutdown() -> void:
	if _valid_player():
		player.set_billiards_aim(false)
	_restore_camera()
	if _hud != null and is_instance_valid(_hud):
		_hud.queue_free()
	_hud = null
	if _guide != null and is_instance_valid(_guide):
		_guide.queue_free()
	_guide = null
	if _cam != null and is_instance_valid(_cam):
		_cam.queue_free()
	_cam = null
	set_process(false)


func on_roster(lock_peer: int) -> void:
	if mode != Mode.AIM and mode != Mode.STROKE:
		return
	if _awaiting_lock and lock_peer != table.local_peer():
		return
	if lock_peer != table.local_peer():
		_leave_aim(false)


func on_lock_reply(granted: bool, reason: String) -> void:
	_awaiting_lock = false
	if granted:
		return
	if mode == Mode.AIM or mode == Mode.STROKE:
		_leave_aim(false)
	if not reason.is_empty():
		UIManager.toast(reason, UIManager.ToastKind.WARN, 2.0)


# --------------------------------------------------------------------------
# Input hooks (called by Player through the table)
# --------------------------------------------------------------------------

## Mouse look. Returns true when the table takes the motion.
func consume_look(rel: Vector2) -> bool:
	var sens := GameConfig.mouse_sensitivity
	var look_dir := -1.0 if GameConfig.invert_look_y else 1.0
	match mode:
		Mode.WALK:
			return false
		Mode.AIM:
			if _pulling:
				_pull = clampf(_pull + rel.y * sens * PULL_SENS, 0.0, MAX_PULL)
			else:
				var k := FINE_SENS if Input.is_action_pressed(&"sprint") else AIM_SENS
				_angle = wrapf(_angle + rel.x * sens * k, -PI, PI)
				_cam_pitch = clampf(_cam_pitch + rel.y * sens * PITCH_SENS * look_dir,
					PITCH_MIN, PITCH_MAX)
		Mode.WATCH:
			_cam_angle = wrapf(_cam_angle + rel.x * sens * AIM_SENS, -PI, PI)
	return true


## Mouse buttons and wheel. The table swallows them so hotbar scrolling,
## item use and gun sights stay quiet; clicks are read by polling.
func consume_button(event: InputEventMouseButton) -> bool:
	if event.pressed and (mode == Mode.AIM or mode == Mode.WATCH):
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_cam_dist = clampf(_cam_dist - 0.08, DIST_MIN, DIST_MAX)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_cam_dist = clampf(_cam_dist + 0.08, DIST_MIN, DIST_MAX)
	return true


# --------------------------------------------------------------------------
# Tick
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if table == null or not is_instance_valid(table) or not _valid_player():
		return
	if _check_leave():
		return
	var focus := UIManager.gameplay_has_focus()
	match mode:
		Mode.WALK:
			_tick_walk(delta, focus)
		Mode.AIM:
			_tick_aim(delta, focus)
		Mode.STROKE:
			_tick_stroke(delta)
		Mode.WATCH:
			_tick_watch(delta, focus)
	_tick_camera(delta)
	_draw_guide()
	_update_hud()


func _tick_walk(delta: float, focus: bool) -> void:
	if not focus:
		_rack_hold = 0.0
		return
	if Input.is_action_just_pressed(&"alt_use_item") or Input.is_action_just_pressed(&"use_item"):
		_try_aim()
		return
	if Input.is_action_pressed(&"reload"):
		_rack_hold += delta
		if _rack_hold >= RACK_HOLD and not _rack_sent:
			_rack_sent = true
			table.request_rack()
	else:
		_rack_hold = 0.0
		_rack_sent = false


func _try_aim() -> void:
	var me := table.local_peer()
	if table.lock_peer != 0 and table.lock_peer != me:
		UIManager.toast("%s is shooting." % table.lock_holder_name(), UIManager.ToastKind.WARN, 1.8)
		return
	if table.is_moving():
		UIManager.toast("Wait for the balls to stop.", UIManager.ToastKind.INFO, 1.6)
		return
	if table.sim.is_pocketed(BilliardSim.CUE):
		return
	var ball := table.cue_ball_world()
	var to_ball := ball - player.camera.global_position
	to_ball.y = 0.0
	var look := -player.camera.global_basis.z
	look.y = 0.0
	var dir := to_ball
	if look.length() > 0.1 and (to_ball.length() < 0.05 \
			or look.normalized().dot(to_ball.normalized()) > 0.2):
		dir = look
	if dir.length() < 0.01:
		dir = -player.global_basis.z
	_angle = table.world_dir_to_angle(dir.normalized())
	_pull = 0.0
	_pulling = false
	_spin = Vector2.ZERO
	_cam_angle = _angle
	_cam_pitch = AIM_PITCH
	_cam_dist = AIM_DIST
	_sent = Vector4(INF, INF, INF, INF)
	_send_left = 0.0
	mode = Mode.AIM
	_awaiting_lock = true
	table.request_lock(true)
	table.set_local_aim(true, _angle, 0.0, _spin)
	player.set_billiards_aim(true, _body_spot(), _face_yaw())


func _tick_aim(delta: float, focus: bool) -> void:
	var me := table.local_peer()
	if table.is_moving() or table.sim.is_pocketed(BilliardSim.CUE):
		_leave_aim(true)
		return
	if focus:
		var tip := Input.get_vector(&"move_left", &"move_right", &"move_back", &"move_forward")
		if tip.length_squared() > 0.01:
			_spin = (_spin + tip * SPIN_RATE * delta).limit_length(SPIN_LIMIT)
		if Input.is_action_just_pressed(&"jump"):
			_spin = Vector2.ZERO
		if not _pulling and Input.is_action_just_pressed(&"use_item"):
			_pulling = true
			_pull = 0.0
		if _pulling:
			if Input.is_action_just_pressed(&"alt_use_item"):
				_pulling = false
				_pull = 0.0
			elif not Input.is_action_pressed(&"use_item"):
				_pulling = false
				if _pull >= MIN_PULL and table.lock_peer == me:
					_begin_stroke()
					return
				_pull = 0.0
		elif Input.is_action_just_pressed(&"alt_use_item"):
			_leave_aim(true)
			return
	elif _pulling:
		_pulling = false
		_pull = 0.0
	player.set_billiards_aim(true, _body_spot(), _face_yaw())
	table.set_local_aim(true, _angle, _pull, _spin)
	_send_left -= delta
	if _send_left <= 0.0 and table.lock_peer == me:
		var now := Vector4(_angle, _pull, _spin.x, _spin.y)
		if not now.is_equal_approx(_sent):
			_sent = now
			_send_left = AIM_SEND_INTERVAL
			table.send_aim(_angle, _pull, _spin)


func _begin_stroke() -> void:
	var power := clampf(_pull / MAX_PULL, 0.0, 1.0)
	_shot_speed = lerpf(MIN_SPEED, MAX_SPEED, pow(power, POWER_CURVE))
	mode = Mode.STROKE
	table.set_local_aim(false)
	table.play_stroke(_angle, _pull, _spin, power)
	_stroke_left = table.stroke_time()


func _tick_stroke(delta: float) -> void:
	player.set_billiards_aim(true, _body_spot(), _face_yaw())
	_stroke_left -= delta
	if _stroke_left > 0.0:
		return
	_pull = 0.0
	if not table.local_shoot(_angle, _shot_speed, _spin):
		_leave_aim(true)
		return
	mode = Mode.WATCH
	_watch_t = 0.0
	_rest_t = 0.0
	_watch_pivot = table.to_global(Vector3(0.0, table.ball_center_y(), 0.0))
	player.set_billiards_aim(true)


func _tick_watch(delta: float, focus: bool) -> void:
	_watch_t += delta
	_rest_t = 0.0 if table.is_moving() else _rest_t + delta
	player.set_billiards_aim(true)
	if _watch_t < WATCH_MIN:
		return
	var wants_aim := focus and not table.is_moving() and (Input.is_action_just_pressed(&"use_item"))
	var wants_out := focus and (Input.is_action_just_pressed(&"alt_use_item") \
		or Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back").length() > 0.3)
	if wants_aim:
		_to_walk()
		_try_aim()
	elif wants_out or _rest_t > WATCH_REST_GRACE:
		_to_walk()


func _leave_aim(release: bool) -> void:
	if release and (mode == Mode.AIM or mode == Mode.STROKE):
		table.request_lock(false)
	_awaiting_lock = false
	_pulling = false
	_pull = 0.0
	table.set_local_aim(false)
	_to_walk()


func _to_walk() -> void:
	mode = Mode.WALK
	player.set_billiards_aim(false)


## True when the player should no longer be at this table.
func _check_leave() -> bool:
	var gone := player.is_dead() or player.is_ragdolling() or player.is_in_vehicle()
	var off := player.global_position - table.global_position
	off.y = 0.0
	if not gone and off.length() > LEAVE_DISTANCE:
		gone = true
		UIManager.toast("You left the billiards table.", UIManager.ToastKind.INFO, 1.8)
	if gone:
		if mode != Mode.WALK:
			_leave_aim(true)
		table.request_leave()
		return true
	if player.is_inventory_view() and mode != Mode.WALK:
		_leave_aim(true)
	return false


func _valid_player() -> bool:
	return player != null and is_instance_valid(player) and player.is_inside_tree()


# --------------------------------------------------------------------------
# Body placement while aiming
# --------------------------------------------------------------------------

## Where the body stands: just outside the rails, behind the cue ball.
## Walks around the table's corners instead of into it.
func _body_spot() -> Vector3:
	var c := table.cue_ball_local()
	var back := -Vector2.from_angle(_angle)
	var h := table.sim.outer_half + Vector2.ONE * BODY_GAP
	var t := INF
	if absf(back.x) > 1e-4:
		t = minf(t, ((h.x if back.x > 0.0 else -h.x) - c.x) / back.x)
	if absf(back.y) > 1e-4:
		t = minf(t, ((h.y if back.y > 0.0 else -h.y) - c.y) / back.y)
	var goal := c + back * maxf(t, 0.0)
	var local := table.to_local(player.global_position)
	var waypoint := _route(Vector2(local.x, local.z), goal, h)
	return table.table_point_to_world(waypoint, 0.0)


func _route(from: Vector2, to: Vector2, h: Vector2) -> Vector2:
	var outside := Vector2(maxf(absf(from.x) - h.x, 0.0), maxf(absf(from.y) - h.y, 0.0)).length()
	if outside > 0.9:
		return to
	var total := 4.0 * (h.x + h.y)
	var s0 := _perimeter_s(from, h)
	var s1 := _perimeter_s(to, h)
	var ds := wrapf(s1 - s0, -total * 0.5, total * 0.5)
	if absf(ds) < 0.05:
		return to
	var corners := PackedFloat32Array([0.0, 2.0 * h.y, 2.0 * h.y + 2.0 * h.x, 4.0 * h.y + 2.0 * h.x])
	var best := INF
	var best_s := 0.0
	for s: float in corners:
		var ahead := wrapf((s - s0) * signf(ds), 0.0, total)
		if ahead > 0.03 and ahead < best:
			best = ahead
			best_s = s
	if best >= absf(ds):
		return to
	var corner := _perimeter_point(best_s, h)
	return corner + corner.sign() * 0.12


func _perimeter_s(p: Vector2, h: Vector2) -> float:
	var q := Vector2(clampf(p.x, -h.x, h.x), clampf(p.y, -h.y, h.y))
	var gaps := PackedFloat32Array([h.x - q.x, h.y - q.y, q.x + h.x, q.y + h.y])
	var edge := 0
	for i in range(1, 4):
		if gaps[i] < gaps[edge]:
			edge = i
	match edge:
		0:
			return q.y + h.y
		1:
			return 2.0 * h.y + (h.x - q.x)
		2:
			return 2.0 * h.y + 2.0 * h.x + (h.y - q.y)
		_:
			return 4.0 * h.y + 2.0 * h.x + (q.x + h.x)


func _perimeter_point(s: float, h: Vector2) -> Vector2:
	var total := 4.0 * (h.x + h.y)
	s = wrapf(s, 0.0, total)
	if s <= 2.0 * h.y:
		return Vector2(h.x, s - h.y)
	s -= 2.0 * h.y
	if s <= 2.0 * h.x:
		return Vector2(h.x - s, h.y)
	s -= 2.0 * h.x
	if s <= 2.0 * h.y:
		return Vector2(-h.x, h.y - s)
	s -= 2.0 * h.y
	return Vector2(-h.x + s, -h.y)


func _face_yaw() -> float:
	var d := table.local_dir_to_world(Vector2.from_angle(_angle))
	return atan2(-d.x, -d.z)


# --------------------------------------------------------------------------
# Camera
# --------------------------------------------------------------------------

func _tick_camera(delta: float) -> void:
	var want := 0.0 if mode == Mode.WALK else 1.0
	_blend = move_toward(_blend, want, delta * BLEND_RATE)
	if _blend <= 0.0:
		_restore_camera()
		return
	if _cam == null:
		_make_camera()
	if not _cam.current:
		if _cam_owned:
			return
		var cur := get_viewport().get_camera_3d()
		_return_cam = cur if cur != null and cur != _cam else player.camera
		_cam_pivot = table.cue_ball_world()
		_arm = -1.0
		_cam.make_current()
		_cam_owned = true
	var from := _return_cam if _return_cam != null and is_instance_valid(_return_cam) else player.camera
	var pose := _camera_pose(delta)
	var e := smoothstep(0.0, 1.0, _blend)
	_cam.global_transform = from.global_transform.interpolate_with(pose, e)
	_cam.fov = from.fov


func _camera_pose(delta: float) -> Transform3D:
	var k := 1.0 - exp(-2.2 * delta)
	var pivot_goal: Vector3
	if mode == Mode.WATCH:
		_cam_pitch = lerpf(_cam_pitch, WATCH_PITCH, k)
		_cam_dist = lerpf(_cam_dist, WATCH_DIST, k)
		pivot_goal = _watch_pivot
	else:
		_cam_angle = _angle
		pivot_goal = table.cue_ball_world()
	_cam_pivot = _cam_pivot.lerp(pivot_goal, 1.0 - exp(-(4.0 if mode == Mode.WATCH else 16.0) * delta))
	var d := table.local_dir_to_world(Vector2.from_angle(_cam_angle))
	var flat := 1.0 - clampf((_cam_pitch - PITCH_MIN) / (PITCH_MAX - PITCH_MIN), 0.0, 1.0)
	var target := _cam_pivot + d * (0.28 * flat)
	var desired := _cam_pivot - d * cos(_cam_pitch) * _cam_dist \
		+ Vector3.UP * (sin(_cam_pitch) * _cam_dist + 0.05)
	var anchor := _cam_pivot + Vector3.UP * 0.08
	var exclude: Array[RID] = [table.get_rid()]
	var clipped := CameraClip.clip_arm(table.get_world_3d().direct_space_state, anchor, desired,
		exclude, 0.12, 0.08)
	var full := anchor.distance_to(desired)
	var length := CameraClip.smooth_length(_arm, anchor.distance_to(clipped), delta)
	_arm = length
	var eye := anchor + (desired - anchor) / maxf(full, 0.001) * length
	return Transform3D(Basis.looking_at(target - eye, Vector3.UP), eye)


func _make_camera() -> void:
	_cam = Camera3D.new()
	_cam.name = "BilliardCamera"
	var src := player.camera
	_cam.near = 0.02
	_cam.far = src.far
	_cam.cull_mask = BuildingInterior.without_fp(src.cull_mask)
	_cam.environment = src.environment
	_cam.attributes = src.attributes
	_cam.fov = src.fov
	add_child(_cam)


func _restore_camera() -> void:
	if _cam == null or not is_instance_valid(_cam):
		_cam_owned = false
		return
	if _cam.current:
		var back := _return_cam if _return_cam != null and is_instance_valid(_return_cam) \
			and _return_cam.is_inside_tree() else null
		if back == null and _valid_player():
			back = player.camera
		if back != null:
			back.make_current()
		else:
			_cam.clear_current()
	_cam_owned = false
	_blend = 0.0


# --------------------------------------------------------------------------
# Aim guide
# --------------------------------------------------------------------------

func _draw_guide() -> void:
	if _guide == null:
		return
	_guide_mesh.clear_surfaces()
	var show := mode == Mode.AIM and not table.is_moving()
	_guide.visible = show
	if not show:
		return
	var sim := table.sim
	var y := sim.cloth_y + 0.003
	var c := table.cue_ball_local()
	var d := Vector2.from_angle(_angle)
	var hit := sim.trace_cue(d)
	var t: float = hit["t"]
	var ball: int = hit["ball"]
	var end := c + d * t
	var r := BilliardSim.BALL_RADIUS
	_guide_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _guide_mat)
	_line(c + d * r, end, y, Color(1.0, 1.0, 1.0, 0.8))
	_ring(end, r, y, Color(1.0, 1.0, 1.0, 0.8))
	if ball >= 0:
		var obj := sim.pos[ball]
		var n := (obj - end).normalized()
		var cut := clampf(d.dot(n), 0.0, 1.0)
		_line(obj + n * r, obj + n * (r + GUIDE_LENGTH * (0.35 + 0.65 * cut)), y,
			Color(1.0, 0.85, 0.3, 0.85))
		var tangent := d - n * d.dot(n)
		if tangent.length() > 0.02:
			_line(end, end + tangent.normalized() * GUIDE_LENGTH * 0.6 * tangent.length(), y,
				Color(0.6, 0.85, 1.0, 0.6))
	else:
		var wall_n: Vector2 = hit["normal"]
		if wall_n != Vector2.ZERO:
			var bounce := d - 2.0 * d.dot(wall_n) * wall_n
			_line(end, end + bounce * GUIDE_LENGTH * 0.7, y, Color(1.0, 1.0, 1.0, 0.4))
	_guide_mesh.surface_end()


func _line(a: Vector2, b: Vector2, y: float, color: Color) -> void:
	_guide_mesh.surface_set_color(color)
	_guide_mesh.surface_add_vertex(Vector3(a.x, y, a.y))
	_guide_mesh.surface_set_color(color)
	_guide_mesh.surface_add_vertex(Vector3(b.x, y, b.y))


func _ring(center: Vector2, radius: float, y: float, color: Color) -> void:
	var steps := 12
	for i in steps:
		var a0 := TAU * float(i) / float(steps)
		var a1 := TAU * float(i + 1) / float(steps)
		_line(center + Vector2.from_angle(a0) * radius, center + Vector2.from_angle(a1) * radius, y, color)


# --------------------------------------------------------------------------
# HUD
# --------------------------------------------------------------------------

func _update_hud() -> void:
	if _hud == null:
		return
	var me := table.local_peer()
	var status := "%d balls on the table" % table.sim.object_balls_left()
	if table.lock_peer != 0 and table.lock_peer != me:
		status = "%s is lining up a shot" % table.lock_holder_name()
	elif table.is_moving():
		status = "Balls rolling..."
	_hud.set_status(status)
	match mode:
		Mode.WALK:
			if _rack_hold > 0.05 and not _rack_sent:
				_hud.set_hints([["", "Re-racking... %d%%"
					% int(clampf(_rack_hold / RACK_HOLD, 0.0, 1.0) * 100.0)]])
			else:
				_hud.set_hints([["RMB", "Aim"], ["Hold R", "Re-rack"], ["E", "Leave table"]])
			_hud.show_aim(false)
		Mode.AIM:
			if _awaiting_lock:
				_hud.set_hints([["", "Taking the table..."]])
			elif _pulling:
				_hud.set_hints([["Mouse", "Pull back for power, release to shoot"], ["RMB", "Cancel"]])
			else:
				_hud.set_hints(BilliardHud.aim_rows())
			_hud.show_aim(true)
			_hud.set_power(_pull / MAX_PULL)
			_hud.set_spin(_spin / SPIN_LIMIT)
		Mode.STROKE:
			_hud.set_hints([["", "Shot away"]])
			_hud.show_aim(true)
		Mode.WATCH:
			_hud.set_hints([["LMB", "Aim again"], ["WASD / RMB", "Walk"]])
			_hud.show_aim(false)
