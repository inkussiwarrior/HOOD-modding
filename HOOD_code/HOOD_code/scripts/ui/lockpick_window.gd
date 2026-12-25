extends JuicyWindow

## First-person lockpick. Mouse (or A) rolls the awl in the keyhole; hold D
## to turn the screwdriver. A wide sweet spot lets the lock rotate; a miss
## binds, and forcing it fails the turn: the pins drop, and now and then
## ([constant PICK_BREAK_CHANCE]) the pick snaps. No time limit. The sweet
## spot shows as a green band on the lock; with the awl in it the turn arrow
## and the pinned turn key go green ([method _tick_hints]).
##
## Aim: [member _pick_angle] is the cursor's screen angle round the keyhole
## as it is drawn ([method LockpickRig.hole_on_screen]), kept unwrapped; the
## sweet spot is judged on it. The drawn awl ([member _pick_shown]) chases it
## on a critically damped spring ([constant PICK_SPRING]).

const REACH := 7.2
const STAGE_TURN := 1.12
const TURN_SPEED := 1.55
const SPRING_SPEED := 3.4
const KEY_SWEEP := 2.15
## A cursor this close (px) to the drawn keyhole leaves the aim alone.
const PICK_AIM_DEAD := 22.0
## Stiffness (1/s) of the spring the drawn awl rides toward the aim: about
## 65 ms behind a sweeping cursor, settled in 0.2 s, the same at any frame rate.
const PICK_SPRING := 30.0
const STRESS_FAR := 0.34
const STRESS_NEAR := 0.12
const STRESS_RECOVER := 0.42
## Keys shown under the lock.
const KEYS := [["MOUSE", "Aim"], ["move_right", "Turn"], ["ESC", "Leave"]]
## On a controller the left stick aims (it is the cursor) and RT turns.
const PAD_KEYS := [["MOUSE", "Aim"], ["use_item", "Turn"], ["ESC", "Leave"]]
const LockpickRig := preload("res://scripts/ui/lockpick_rig.gd")
## Hints on the lock (LockpickRig.set_hints): the keyway glow, roll ring, awl
## notch, turn arrow and its pinned key stay up for the whole attempt and only
## fade (eased at [constant HINT_FADE]) once the lock is open.
const HINT_FADE := 6.0
## The green sweet band ([method LockpickRig.set_sweet]) glides to a new spot
## at this rate (1/s) after a pin sets or slips; the "ready" green (awl in
## the spot: turn now) eases in and out at [constant READY_FADE].
const SWEET_GLIDE := 12.0
const READY_FADE := 16.0
## Band brightness ramps up over this much (radians) outside the spot.
const NEAR_SPAN := PI * 0.5
## Odds that a failed turn snaps the pick; otherwise it slips.
const PICK_BREAK_CHANCE := 0.1

## Rolls [constant PICK_BREAK_CHANCE] (seed it in tests).
var break_rng := RandomNumberGenerator.new()

var _target: Node
var _stages: int = 6
var _stage: int = 0
var _pick_angle: float = -PI * 0.5
## The awl as drawn, and how fast it turns (rad/s), easing toward the aim.
var _pick_shown: float = -PI * 0.5
var _pick_spin: float = 0.0
var _sweet_angle: float = 0.0
var _lock_angle: float = 0.0
var _stage_base: float = 0.0
var _tension := false
var _was_binding := false
var _stress: float = 0.0
var _shake: float = 0.0
var _bind_flash: float = 0.0
var _tick_accum: float = 0.0
var _done: bool = false
var _closing: bool = false
var _success_hold: float = 0.0
var _cracked_lock: Node
var _reach_grace: float = 0.0
var _rig: LockRig
var _advanced := false
## Counter and status word under the 3D lock; keycaps low at the bottom.
var _dock: LockDock
## Eased hint strengths, 0..1.
var _hint_roll := 0.0
var _hint_turn := 0.0
## The awl sits in the sweet spot (eased 0..1) and how close it is (0..1).
var _hint_ready := 0.0
var _hint_near := 0.0
## The sweet band as drawn, gliding toward [member _sweet_angle].
var _sweet_shown := 0.0
## The last pick snapped: frozen on "Out of lockpicks" until it closes.
var _out := false
var _out_left := 0.0


## The pad aims the pick with the cursor ([PadNav] stays off).
func pad_cursor() -> bool:
	return true


func _on_ready_configured() -> void:
	dither_background = false
	_dock = LockDock.new()
	_dock.name = "LockDock"
	_pop_target().add_child(_dock)
	_dock.set_keys(PAD_KEYS if Pad.using_pad else KEYS)
	if not Pad.device_changed.is_connected(_on_pad_changed):
		Pad.device_changed.connect(_on_pad_changed)
	break_rng.randomize()
	set_process(false)


func bind_vehicle(node: Node) -> void:
	bind_target(node)


func bind_target(node: Node) -> void:
	_target = node


func _pop_target() -> Control:
	var body := get_node_or_null(^"%Body") as Control
	return body if body != null else _panel


func _on_before_open() -> void:
	_done = false
	_closing = false
	_cracked_lock = null
	_stage = 0
	_lock_angle = 0.0
	_stage_base = 0.0
	_pick_angle = -PI * 0.5
	settle_pick()
	_tension = false
	_was_binding = false
	_stress = 0.0
	_dock.reset()
	_shake = 0.0
	_bind_flash = 0.0
	_tick_accum = 0.0
	_success_hold = 0.0
	_out = false
	_out_left = 0.0
	_stages = _read_stages()
	_advanced = _holding_advanced()
	_roll_sweet()
	_refresh_copy()
	_hint_roll = 0.0
	_hint_turn = 0.0
	_hint_ready = 0.0
	_hint_near = 0.0
	_sweet_shown = _sweet_angle
	_enter_world_view()
	_mount_rig()
	_pose_rig()
	_reach_grace = 0.45
	set_process(true)


func _on_before_close() -> void:
	_dismount_rig()
	_exit_world_view()
	if _cracked_lock == null and _target != null and is_instance_valid(_target) \
			and _target.has_method("cancel_lockpick"):
		_target.call("cancel_lockpick")
	_target = null
	_done = false
	_tension = false
	_reach_grace = 0.0
	set_process(false)


func _on_after_close() -> void:
	_dismount_rig()
	var lock := _cracked_lock
	_cracked_lock = null
	if lock != null and is_instance_valid(lock) and lock.has_method("request_unlock"):
		lock.call("request_unlock", UIManager.local_player)


func _enter_world_view() -> void:
	var player := UIManager.local_player as Player
	if player != null:
		player.enter_lockpick_view()


func _exit_world_view() -> void:
	var player := UIManager.local_player as Player
	if player != null:
		player.exit_lockpick_view()


func _read_stages() -> int:
	var player := UIManager.local_player as Player
	if _target != null and is_instance_valid(_target) \
			and _target.has_method("lockpick_stages"):
		return maxi(1, int(_target.call("lockpick_stages", player)))
	var pick := _held_pick()
	if pick != null:
		return pick.lockpick_hits_for(&"car")
	return 6


func _held_pick() -> ItemData:
	var player := UIManager.local_player as Player
	var pick := ItemDB.held_lockpick(player)
	if pick == null:
		pick = ItemDB.best_lockpick(player)
	return pick


func _holding_advanced() -> bool:
	var pick := _held_pick()
	return pick != null and pick.lockpick_tier >= 2


func _process(delta: float) -> void:
	if not is_open:
		return
	if _reach_grace > 0.0:
		_reach_grace = maxf(0.0, _reach_grace - delta)
	elif not _still_in_reach():
		UIManager.toast("Too far from the lock.", UIManager.ToastKind.WARN, 1.6)
		close()
		return
	_ease_pick(delta)
	if _out:
		_out_left -= delta
		_shake = maxf(0.0, _shake - delta * 3.0)
		_bind_flash = maxf(0.0, _bind_flash - delta)
		_tick_hints(delta)
		_pose_rig()
		if _out_left <= 0.0 and not _closing:
			_closing = true
			close()
		return
	if _done:
		_success_hold = maxf(0.0, _success_hold - delta)
		_bind_flash = maxf(0.0, _bind_flash - delta)
		_tick_hints(delta)
		_pose_rig()
		if _success_hold <= 0.0:
			_finish()
		return
	_tick_pick(delta)
	_tick_tension(delta)
	_tick_hints(delta)
	_pose_rig()


func _input(event: InputEvent) -> void:
	if not is_open or _done or _out:
		return
	if event is InputEventMouseMotion and not _tension:
		_aim_pick_at_mouse()
		return
	if _tension:
		return
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed:
		return
	if mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
		_pick_angle -= 0.14
	elif mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_pick_angle += 0.14


## The turn key: D (move_right) on the keyboard, RT (use_item) on a pad.
func _turn_key() -> String:
	return "use_item" if Pad.using_pad else "move_right"


func _on_pad_changed(pad: bool) -> void:
	if _dock != null:
		_dock.set_keys(PAD_KEYS if pad else KEYS)


func _tick_pick(delta: float) -> void:
	if _tension or Pad.cursor_active():
		return
	if Input.is_action_pressed(&"move_left"):
		_pick_angle -= KEY_SWEEP * delta


## Aims at the cursor round the keyhole as drawn (it sits below and right of
## the view centre, and drifts with the rig's cursor lean). Unwrapped: the
## aim never jumps a turn where atan2 wraps on the left.
func _aim_pick_at_mouse() -> void:
	var view := get_viewport()
	if view == null:
		return
	var size := view.get_visible_rect().size
	if size.x < 8.0:
		return
	var hole := size * 0.5
	if _rig != null and _rig.has_method(&"hole_on_screen"):
		hole = _rig.call(&"hole_on_screen", size)
	var delta := view.get_mouse_position() - hole
	if delta.length() < PICK_AIM_DEAD:
		return
	_pick_angle += angle_difference(_pick_angle, delta.angle())


## Moves the drawn awl one frame along its spring toward the aim.
func _ease_pick(delta: float) -> void:
	var next := spring_angle(_pick_shown, _pick_spin, _pick_angle, delta)
	_pick_shown = next.x
	_pick_spin = next.y


## Puts the drawn awl straight onto the aim (open, captures, tests).
func settle_pick() -> void:
	_pick_shown = _pick_angle
	_pick_spin = 0.0


## One step of a critically damped spring ([constant PICK_SPRING]) from
## [param shown], turning at [param spin], toward [param target]; returns
## (shown, spin). Exact for a target that holds over [param delta], so it
## eases the same at 30 or 240 fps. Takes the short way round.
static func spring_angle(shown: float, spin: float, target: float, delta: float) -> Vector2:
	var off := angle_difference(target, shown)
	var decay := exp(-PICK_SPRING * delta)
	var push := (spin + PICK_SPRING * off) * delta
	return Vector2(target + (off + push) * decay, (spin - PICK_SPRING * push) * decay)


func _tick_tension(delta: float) -> void:
	_tension = Input.is_action_pressed(&"use_item") if Pad.cursor_active() \
		else Input.is_action_pressed(&"move_right")
	var error := _angle_error()
	var sweet := _sweet_half()
	var near := sweet * 2.15
	var binding := false
	if _tension:
		var limit := _turn_limit(error, sweet, near)
		if error <= sweet:
			_lock_angle = move_toward(_lock_angle, _stage_base + STAGE_TURN, TURN_SPEED * delta)
			_stress = maxf(0.0, _stress - STRESS_RECOVER * delta)
			_shake = maxf(0.0, _shake - delta * 4.0)
			_tick_turn_sfx(delta)
			if _lock_angle >= _stage_base + STAGE_TURN - 0.012:
				_hit()
				return
		else:
			binding = true
			var cap := _stage_base + STAGE_TURN * limit
			_lock_angle = move_toward(_lock_angle, cap, TURN_SPEED * 0.7 * delta)
			if _lock_angle >= cap - 0.01:
				_lock_angle = cap
				_shake = 1.0
				_bind_flash = 0.55
				_stress += delta * (STRESS_NEAR if error <= near else STRESS_FAR)
			if not _was_binding:
				Sfx.play_ui(&"ui_error", -16.0, 0.92)
		_was_binding = binding
		if _stress >= 1.0:
			_miss()
			return
	else:
		_was_binding = false
		_lock_angle = move_toward(_lock_angle, _stage_base, SPRING_SPEED * delta)
		_stress = maxf(0.0, _stress - STRESS_RECOVER * delta)
		_shake = maxf(0.0, _shake - delta * 3.0)
	_bind_flash = maxf(0.0, _bind_flash - delta)
	if binding:
		_dock.set_status("Binding", UITheme.ERROR)
	elif _tension:
		_dock.set_status("")


func _turn_limit(error: float, sweet: float, near: float) -> float:
	if error <= sweet:
		return 1.0
	if error >= near:
		return 0.08
	var t := 1.0 - (error - sweet) / maxf(near - sweet, 0.001)
	return lerpf(0.16, 0.55, t)


func _angle_error() -> float:
	return absf(angle_difference(_pick_angle, _sweet_angle))


func _sweet_half() -> float:
	var t := float(_stage) / float(maxi(_stages - 1, 1))
	var half := lerpf(deg_to_rad(40.0), deg_to_rad(22.0), t)
	if _advanced:
		half *= 1.28
	return half


func _hit() -> void:
	Sfx.play_ui(&"ui_click", -10.0, 1.12 + float(_stage) * 0.06)
	_stage += 1
	_stage_base = _lock_angle
	_stress = 0.0
	_shake = 0.0
	if _stage >= _stages:
		_done = true
		_cracked_lock = _target
		_success_hold = 0.38
		_dock.set_status("")
		_dock.set_count_text("OPEN", UITheme.GOOD)
		return
	_roll_sweet()
	_refresh_copy()


func _miss() -> void:
	Sfx.play_ui(&"ui_error", -12.0, 0.8)
	_stage = 0
	_stage_base = 0.0
	_lock_angle = 0.0
	_stress = 0.0
	_shake = 1.0
	_bind_flash = 0.7
	_tension = false
	_was_binding = false
	_roll_sweet()
	_refresh_copy()
	if not rolls_break():
		_dock.set_status("Slipped", UITheme.WARN)
		return
	_dock.set_status("Snapped", UITheme.ERROR)
	if _target != null and is_instance_valid(_target) \
			and _target.has_method("request_break_lockpick"):
		_target.call("request_break_lockpick", UIManager.local_player)


## Whether this failed turn snaps the pick ([constant PICK_BREAK_CHANCE]).
func rolls_break() -> bool:
	return break_rng.randf() < PICK_BREAK_CHANCE


## True once the last pick snapped (the game closes shortly).
func is_out() -> bool:
	return _out


## The server says the last pick snapped: freeze on "Out of lockpicks", then
## close after [constant LockDock.OUT_HOLD].
func out_of_picks() -> void:
	if not is_open or _done or _out:
		return
	_out = true
	_out_left = LockDock.OUT_HOLD
	_tension = false
	_dock.set_status(LockDock.OUT_OF_PICKS, UITheme.ERROR)


func _finish() -> void:
	if _closing:
		return
	_closing = true
	_done = true
	Sfx.play_ui(&"craft_done", -8.0)
	close()


func _still_in_reach() -> bool:
	if _target == null or not is_instance_valid(_target):
		return false
	var player := UIManager.local_player as Player
	if player == null:
		return false
	if _target.has_method("lockpick_in_reach"):
		return bool(_target.call("lockpick_in_reach", player))
	if _target.has_method("_in_reach"):
		return bool(_target.call("_in_reach", player))
	return player.global_position.distance_to((_target as Node3D).global_position) <= REACH


func _tick_hints(delta: float) -> void:
	var roll_want := 0.0 if _done or _out else 1.0
	var turn_want := roll_want
	var k := 1.0 - exp(-HINT_FADE * delta)
	_hint_roll = lerpf(_hint_roll, roll_want, k)
	_hint_turn = lerpf(_hint_turn, turn_want, k)
	if _hint_roll < 0.004 and roll_want == 0.0:
		_hint_roll = 0.0
	if _hint_turn < 0.004 and turn_want == 0.0:
		_hint_turn = 0.0
	var error := _angle_error()
	var sweet := _sweet_half()
	var in_spot := roll_want > 0.0 and error <= sweet
	_hint_ready = lerpf(_hint_ready, 1.0 if in_spot else 0.0, 1.0 - exp(-READY_FADE * delta))
	_hint_near = clampf(1.0 - (error - sweet) / NEAR_SPAN, 0.0, 1.0)
	_sweet_shown = lerp_angle(_sweet_shown, _sweet_angle, 1.0 - exp(-SWEET_GLIDE * delta))


## True while the awl sits in the sweet spot (the turn cue is lit).
func in_sweet_spot() -> bool:
	return not _done and not _out and _angle_error() <= _sweet_half()


func _roll_sweet() -> void:
	_sweet_angle = randf() * TAU


func _refresh_copy() -> void:
	_dock.set_count(_stage, _stages)


func _tick_turn_sfx(delta: float) -> void:
	_tick_accum += delta
	if _tick_accum < 0.16:
		return
	_tick_accum = 0.0
	Sfx.play_ui(&"ui_click", -22.0, 0.7 + _lock_angle * 0.12)


func _mount_rig() -> void:
	_dismount_rig()
	var player := UIManager.local_player as Player
	if player == null or player.camera == null:
		return
	_rig = LockpickRig.new()
	_rig.name = "LockpickRig"
	_rig.mount_on(player.camera)
	_rig.watch_stock(player.inventory)


func _dismount_rig() -> void:
	if _rig != null and is_instance_valid(_rig):
		_rig.dismount()
		_rig.queue_free()
	_rig = null


func _pose_rig() -> void:
	if _rig == null:
		return
	if _rig.has_method("set_lock_angle"):
		_rig.call("set_lock_angle", _lock_angle)
	if _rig.has_method("set_pick_angle"):
		_rig.call("set_pick_angle", _pick_shown, _shake)
	if _rig.has_method("set_bind_flash"):
		_rig.call("set_bind_flash", _bind_flash)
	if _rig.has_method("set_hints"):
		_rig.call("set_sweet", _sweet_shown, _sweet_half())
		_rig.call("set_hints", _hint_roll, _hint_turn, _pick_shown, _hint_ready, _hint_near)
		_dock.pin_key(_turn_key(), _rig, _rig.call("turn_key_point"), _hint_turn, _hint_ready)
	_dock.follow(_rig)
