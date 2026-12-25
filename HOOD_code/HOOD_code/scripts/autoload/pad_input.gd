extends Node

## Autoload: Pad
##
## Xbox-style controller support. Local only: nothing here is replicated and
## only this machine's player reads it.
##
## - [b]Device[/b]: the last device used wins ([member using_pad]). Any pad
##   button or an axis pushed out past [constant DETECT_AXIS] ([method
##   _axis_pushed]: one resting far out never counts) switches to the
##   controller; any key, mouse button or real mouse travel past [constant
##   MOUSE_SWITCH_PX] switches back, and so does the game window getting focus
##   back with a window up ([method UIManager.reassert_cursor]).
##   [signal device_changed] fires and every keycap redraws
##   ([method InputHints.set_mode]).
## - [b]Windows[/b]: focus navigation ([PadNav], [member nav]). While the pad
##   is in use and a window is up, the D-pad / left stick move between its
##   buttons, tabs and settings, A presses, B goes back ([method back]), LB / RB
##   switch tabs; the OS cursor is hidden ([method nav_active]).
## - [b]Virtual cursor[/b]: where the cursor itself is the tool (the casino
##   tables, the store build panel, the lock games, the map:
##   [method JuicyWindow.pad_cursor]) the left stick moves the real cursor, A is
##   the left click (hold to drag), X the right click, R3 the middle click, the
##   right stick scrolls and B goes back. Those events are synthesized mouse
##   events ([constant VIRTUAL_DEVICE]), so it works as with a mouse.
## - [b]Look[/b]: [method look_delta] turns the right stick (the `look_*`
##   actions) into radians with a deadzone, a response curve and a little
##   acceleration at full tilt. [Player] applies it every rendered frame.
## - [b]Rumble[/b]: [method rumble], off with Settings Vibration.

signal device_changed(pad: bool)
signal cursor_changed(on: bool)

## Synthesized mouse events carry this device id, so they never count as the
## mouse being used.
const VIRTUAL_DEVICE := 4242
## A stick or trigger pushed past this switches to the controller
## ([method _axis_pushed]).
const DETECT_AXIS := 0.5
## ...from under this (the axis was back near its middle).
const AXIS_REST := 0.3
## Real mouse travel (px) that switches back to keyboard & mouse.
const MOUSE_SWITCH_PX := 14.0
## Radial deadzone of both sticks for look and the cursor.
const STICK_DEAD := 0.14
## Full-tilt turn rate (rad/s) at look sensitivity 1.
const LOOK_YAW_SPEED := 3.4
const LOOK_PITCH_RATIO := 0.62
## Response curve exponent: small tilts turn slowly for fine aim.
const LOOK_CURVE := 1.7
## Extra yaw at full tilt after [constant LOOK_BOOST_DELAY], reached over
## [constant LOOK_BOOST_RAMP] seconds.
const LOOK_BOOST := 0.65
const LOOK_BOOST_DELAY := 0.18
const LOOK_BOOST_RAMP := 0.4
## Look rate while aiming down a gun's sights.
const AIM_SLOW := 0.55
## Cursor speed at full tilt, window px per second at 720 px tall.
const CURSOR_SPEED := 820.0
const CURSOR_CURVE := 1.8
const CURSOR_BOOST := 0.9
const CURSOR_BOOST_DELAY := 0.25
## Wheel ticks per second with the right stick at full tilt (cursor mode).
const SCROLL_RATE := 12.0
## A synthesized warp shows up as a real motion this long after.
const WARP_ECHO_MS := 300

## True while the controller is the device in use.
var using_pad := false
## Joypad device id of the last pad event.
var device := 0
## Settings is waiting for a controller bind: pad buttons pass through
## untouched (no clicks, no back).
var listening := false
## L3 tapped while walking: sprint until the stick comes back to the middle.
var sprint_latched := false
## Focus navigation in windows.
var nav: PadNav

var _cursor_on := false
var _cursor := Vector2.ZERO
var _left_down := false
var _right_down := false
var _middle_down := false
var _scroll_acc := 0.0
var _look_full_t := 0.0
var _cursor_full_t := 0.0
var _mouse_travel := 0.0
var _warp_to := Vector2.INF
var _warp_msec := -100000
## Last |value| per joypad axis (device * 256 + axis), for [method _axis_pushed].
var _axis_was: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	nav = PadNav.new()
	nav.name = "Nav"
	add_child(nav)
	# Input runs last child first: staying the last child of root lets the
	# device switch see every event and the cursor eat pad clicks before any
	# window does.
	get_tree().root.child_entered_tree.connect(_on_root_child)
	_keep_last.call_deferred()


func _on_root_child(node: Node) -> void:
	if node != self:
		_keep_last.call_deferred()


func _keep_last() -> void:
	var root := get_tree().root
	if get_parent() == root and get_index() != root.get_child_count() - 1:
		root.move_child(self, -1)


# --------------------------------------------------------------------------
# Device
# --------------------------------------------------------------------------

static func is_pad_event(event: InputEvent) -> bool:
	return event is InputEventJoypadButton or event is InputEventJoypadMotion


func _input(event: InputEvent) -> void:
	_detect(event)
	_cursor_input(event)


func _detect(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		if event.is_pressed():
			device = event.device
			set_using_pad(true)
			if not _cursor_on and not nav.active:
				if InputMap.event_is_action(event, &"sprint"):
					sprint_latched = true
				elif InputMap.event_is_action(event, &"crouch"):
					sprint_latched = false
	elif event is InputEventJoypadMotion:
		if _axis_pushed(event as InputEventJoypadMotion):
			device = event.device
			set_using_pad(true)
	elif event is InputEventKey:
		if event.is_pressed():
			set_using_pad(false)
	elif event is InputEventMouseButton:
		if event.device != VIRTUAL_DEVICE and event.is_pressed():
			set_using_pad(false)
	elif event is InputEventMouseMotion:
		if event.device == VIRTUAL_DEVICE or not using_pad:
			return
		var motion := event as InputEventMouseMotion
		if Time.get_ticks_msec() - _warp_msec < WARP_ECHO_MS \
				and motion.position.distance_to(_warp_to) < 3.0:
			return
		_mouse_travel += motion.relative.length()
		if _mouse_travel > MOUSE_SWITCH_PX:
			set_using_pad(false)


## An axis counts as the pad being used only when it is pushed out: past
## [constant DETECT_AXIS] from below [constant AXIS_REST] the event before. An
## axis that rests far out (a trigger or wheel pedal at -1, a stray HID device)
## and jitters there never takes the cursor away from the mouse.
func _axis_pushed(motion: InputEventJoypadMotion) -> bool:
	var key := motion.device * 256 + int(motion.axis)
	var was := float(_axis_was.get(key, 0.0))
	var now := absf(motion.axis_value)
	_axis_was[key] = now
	return now > DETECT_AXIS and was < AXIS_REST


## Switches the device in use. The smoke test calls it directly too.
func set_using_pad(on: bool) -> void:
	_mouse_travel = 0.0
	if on == using_pad:
		return
	using_pad = on
	if not on:
		sprint_latched = false
		_release_buttons()
	_sync_cursor()
	_push_mode()
	device_changed.emit(on)


func _push_mode() -> void:
	InputHints.set_mode(using_pad, menu_active(), get_tree(), nav_active())


# --------------------------------------------------------------------------
# Virtual cursor
# --------------------------------------------------------------------------

## The left stick drives the mouse cursor: the pad is in use and the mouse
## is free where the cursor is the tool (a casino table, the store build
## panel, a lock game, the map).
func cursor_active() -> bool:
	return _cursor_on


## The pad moves focus in a window ([PadNav]); the OS cursor is hidden.
func nav_active() -> bool:
	return nav != null and nav.active


## The pad is in a menu: the cursor or focus navigation. The sticks and
## buttons belong to it, not to walking.
func menu_active() -> bool:
	return _cursor_on or nav_active()


func _mouse_free() -> bool:
	if DisplayServer.get_name() == "headless":
		# Headless always reports a visible mouse: read the game's state
		# instead (windows and the store build panel; the smoke test).
		if UIManager.cinematic:
			return false
		var player := UIManager.local_player as Player
		return not UIManager.gameplay_has_focus() \
			or (player != null and player.store_build != null and player.store_build.is_cursor())
	return Input.mouse_mode == Input.MOUSE_MODE_VISIBLE \
		or Input.mouse_mode == Input.MOUSE_MODE_CONFINED \
		or Input.mouse_mode == Input.MOUSE_MODE_HIDDEN


func _sync_cursor() -> void:
	var menu := using_pad and _mouse_free()
	var focus := menu and PadNav.nav_window() != null
	if focus != nav.active:
		if focus:
			_release_buttons()
			_cursor = _start_point()
		nav.set_active(focus)
		UIManager.refresh_mouse_mode()
		_push_mode()
	var want := menu and not focus
	if want == _cursor_on:
		return
	_cursor_on = want
	if want:
		_cursor = _start_point()
		_cursor_full_t = 0.0
		_scroll_acc = 0.0
	else:
		_release_buttons()
	_push_mode()
	cursor_changed.emit(want)


## Window pixels where the cursor shows up: the OS cursor if it is over the
## window, else the middle.
func _start_point() -> Vector2:
	var box := window_size()
	if DisplayServer.get_name() != "headless":
		var at := Vector2(DisplayServer.mouse_get_position() - DisplayServer.window_get_position())
		if Rect2(Vector2.ZERO, box).has_point(at):
			return at
	return box * 0.5


func window_size() -> Vector2:
	var size := Vector2(get_tree().root.size)
	return size if size.x > 8.0 and size.y > 8.0 else Vector2(1280.0, 720.0)


## The cursor in window pixels (what [method Input.warp_mouse] takes).
func cursor_position() -> Vector2:
	return _cursor


## Puts the cursor at [param at] (window pixels) and hovers there.
func move_cursor_to(at: Vector2) -> void:
	var box := window_size()
	var to := Vector2(clampf(at.x, 0.0, box.x - 1.0), clampf(at.y, 0.0, box.y - 1.0))
	var rel := to - _cursor
	_cursor = to
	_send_motion(rel)


## A left click (press and release) at [param at] (window pixels), with no
## cursor warp ([PadNav]).
func click_at(at: Vector2) -> void:
	_cursor = at
	_click(MOUSE_BUTTON_LEFT, true)
	_click(MOUSE_BUTTON_LEFT, false)


## Window pixels of [param control]'s centre, for driving the cursor onto it.
static func control_point(control: Control) -> Vector2:
	var canvas := control.get_global_transform_with_canvas() * (control.size * 0.5)
	return control.get_viewport().get_final_transform() * canvas


func _cursor_input(event: InputEvent) -> void:
	# A release always lands, even after the click closed the window.
	var button := event as InputEventJoypadButton
	if button != null and not button.pressed:
		var mouse := _cursor_button(button.button_index)
		if mouse != MOUSE_BUTTON_NONE and _is_down(mouse):
			_click(mouse, false)
			get_viewport().set_input_as_handled()
			return
	if listening:
		return
	if nav.active:
		if nav.handle(event):
			if event.is_pressed():
				_quiet_actions(event)
			get_viewport().set_input_as_handled()
		return
	if not _cursor_on:
		return
	if button != null:
		var mouse := _cursor_button(button.button_index)
		if mouse != MOUSE_BUTTON_NONE:
			if button.pressed:
				_quiet_actions(event)
				_click(mouse, true)
			get_viewport().set_input_as_handled()
			return
		if button.button_index == JOY_BUTTON_B:
			if button.pressed:
				_quiet_actions(event)
				back()
			get_viewport().set_input_as_handled()
			return
	var motion := event as InputEventJoypadMotion
	if motion != null and motion.axis <= JOY_AXIS_RIGHT_Y:
		# The sticks are the cursor and the wheel now, not ui_* navigation.
		get_viewport().set_input_as_handled()


func _cursor_button(index: int) -> MouseButton:
	match index:
		JOY_BUTTON_A:
			return MOUSE_BUTTON_LEFT
		JOY_BUTTON_X:
			return MOUSE_BUTTON_RIGHT
		JOY_BUTTON_RIGHT_STICK:
			return MOUSE_BUTTON_MIDDLE
	return MOUSE_BUTTON_NONE


func _is_down(button: MouseButton) -> bool:
	match button:
		MOUSE_BUTTON_LEFT:
			return _left_down
		MOUSE_BUTTON_RIGHT:
			return _right_down
		MOUSE_BUTTON_MIDDLE:
			return _middle_down
	return false


## A pad press that became a click must not also jump / crouch / interact
## once the window it clicked closes.
func _quiet_actions(event: InputEvent) -> void:
	for action: StringName in InputMap.get_actions():
		if InputMap.event_is_action(event, action) and Input.is_action_pressed(action):
			Input.action_release(action)


func _mask() -> int:
	var mask := 0
	if _left_down:
		mask |= MOUSE_BUTTON_MASK_LEFT
	if _right_down:
		mask |= MOUSE_BUTTON_MASK_RIGHT
	if _middle_down:
		mask |= MOUSE_BUTTON_MASK_MIDDLE
	return mask


func _click(button: MouseButton, pressed: bool) -> void:
	match button:
		MOUSE_BUTTON_LEFT:
			_left_down = pressed
		MOUSE_BUTTON_RIGHT:
			_right_down = pressed
		MOUSE_BUTTON_MIDDLE:
			_middle_down = pressed
	var ev := InputEventMouseButton.new()
	ev.device = VIRTUAL_DEVICE
	ev.button_index = button
	ev.pressed = pressed
	ev.position = _cursor
	ev.global_position = _cursor
	ev.button_mask = _mask()
	Input.parse_input_event(ev)


func _release_buttons() -> void:
	for button: MouseButton in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		if _is_down(button):
			_click(button, false)


func _send_motion(rel: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.device = VIRTUAL_DEVICE
	ev.position = _cursor
	ev.global_position = _cursor
	ev.relative = rel
	ev.screen_relative = rel
	ev.button_mask = _mask()
	Input.parse_input_event(ev)
	if DisplayServer.get_name() != "headless":
		_warp_to = _cursor
		_warp_msec = Time.get_ticks_msec()
		Input.warp_mouse(_cursor)


func _wheel(button: MouseButton) -> void:
	for pressed: bool in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.device = VIRTUAL_DEVICE
		ev.button_index = button
		ev.pressed = pressed
		ev.factor = 1.0
		ev.position = _cursor
		ev.global_position = _cursor
		ev.button_mask = _mask()
		Input.parse_input_event(ev)


## Hold-mode actions the player reads as held every tick (sprint, crouch, the
## trigger and aim, [method Player._simulate_local]): checked against the keys
## and buttons really down when walking resumes ([method resync_held]). The
## move keys are left out (scripted walks press them through windows).
const HELD_ACTIONS: Array[StringName] = [
	&"sprint", &"crouch", &"use_item", &"alt_use_item",
]

## Last frame's [method _walk_focus], for its edges.
var _walking := false


## The local player walks on foot with the input: no window, chat or
## cinematic holds it ([method UIManager.movement_has_focus]), not seated, not
## in a car.
func _walk_focus() -> bool:
	if not UIManager.movement_has_focus():
		return false
	var player := UIManager.local_player as Player
	return player != null and not player.is_in_vehicle() and not player.is_sitting()


## Walking stopped (a window, a seat, a car) or came back. The L3 sprint latch
## belongs to the walk it started in and ends with it; coming back, each held
## action ([constant HELD_ACTIONS]) must match a key or button really down, so
## a release that never reached the action (it landed while a window, a seat
## or the car had the input) cannot leave the player sprinting, crouching or
## firing until the key is pressed again.
func _tick_walk_edges() -> void:
	var walking := _walk_focus()
	if walking == _walking:
		return
	_walking = walking
	sprint_latched = false
	if walking:
		resync_held()


## Releases every [constant HELD_ACTIONS] action that reads pressed while none
## of its binds is down. The smoke test calls it directly too.
func resync_held() -> void:
	for action: StringName in HELD_ACTIONS:
		if InputMap.has_action(action) and Input.is_action_pressed(action) \
				and not bind_down(action):
			Input.action_release(action)


## True when a key, mouse button, pad button or pad axis bound to
## [param action] is down now.
static func bind_down(action: StringName) -> bool:
	var dead := InputMap.action_get_deadzone(action)
	for event: InputEvent in InputMap.action_get_events(action):
		var key := event as InputEventKey
		if key != null:
			if key.physical_keycode != KEY_NONE and Input.is_physical_key_pressed(key.physical_keycode):
				return true
			if key.keycode != KEY_NONE and Input.is_key_pressed(key.keycode):
				return true
			if key.key_label != KEY_NONE and Input.is_key_label_pressed(key.key_label):
				return true
			continue
		var mouse := event as InputEventMouseButton
		if mouse != null:
			if Input.is_mouse_button_pressed(mouse.button_index):
				return true
			continue
		var button := event as InputEventJoypadButton
		if button != null:
			for pad: int in Input.get_connected_joypads():
				if Input.is_joy_button_pressed(pad, button.button_index):
					return true
			continue
		var motion := event as InputEventJoypadMotion
		if motion != null:
			for pad: int in Input.get_connected_joypads():
				var value := Input.get_joy_axis(pad, motion.axis)
				if signf(value) == signf(motion.axis_value) and absf(value) > dead:
					return true
	return false


func _process(delta: float) -> void:
	_sync_cursor()
	_tick_walk_edges()
	if not using_pad:
		return
	if sprint_latched and move_vector().length() < 0.25:
		sprint_latched = false
	if not _cursor_on:
		return
	var stick := _radial(Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back", 0.0))
	if stick.length() > 0.0:
		var tilt := stick.length()
		_cursor_full_t = _cursor_full_t + delta if tilt > 0.95 else 0.0
		var boost := 1.0 + CURSOR_BOOST * clampf((_cursor_full_t - CURSOR_BOOST_DELAY) / 0.5, 0.0, 1.0)
		var speed := CURSOR_SPEED * (window_size().y / 720.0) * pow(tilt, CURSOR_CURVE) * boost
		move_cursor_to(_cursor + stick.normalized() * speed * delta)
	else:
		_cursor_full_t = 0.0
	var scroll := Input.get_joy_axis(device, JOY_AXIS_RIGHT_Y)
	if absf(scroll) > 0.3:
		_scroll_acc += scroll * SCROLL_RATE * delta
		while absf(_scroll_acc) >= 1.0:
			_wheel(MOUSE_BUTTON_WHEEL_DOWN if _scroll_acc > 0.0 else MOUSE_BUTTON_WHEEL_UP)
			_scroll_acc -= signf(_scroll_acc)
	else:
		_scroll_acc = 0.0


## B with the cursor up: the top window's own back step ([method
## UIManager.pad_back]), else what Escape does.
func back() -> void:
	if UIManager.pad_back():
		return
	for pressed: bool in [true, false]:
		var ev := InputEventAction.new()
		ev.action = &"ui_pause"
		ev.pressed = pressed
		Input.parse_input_event(ev)


# --------------------------------------------------------------------------
# Sticks
# --------------------------------------------------------------------------

## Remaps a stick past [constant STICK_DEAD] to 0..1 (radial).
static func _radial(raw: Vector2) -> Vector2:
	var tilt := raw.length()
	if tilt <= STICK_DEAD:
		return Vector2.ZERO
	return raw / tilt * minf((tilt - STICK_DEAD) / (1.0 - STICK_DEAD), 1.0)


## The move stick (or WASD), deadzone applied.
func move_vector() -> Vector2:
	return _radial(Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back", 0.0))


## The look stick ([code]look_*[/code] actions), deadzone applied.
func look_vector() -> Vector2:
	return _radial(Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down", 0.0))


## Radians to turn this frame: x yaw (right is +), y pitch (down is +, like a
## mouse's relative). Invert Y follows the controller setting.
func look_delta(delta: float, aiming: bool = false) -> Vector2:
	var stick := look_vector()
	var tilt := stick.length()
	if tilt <= 0.0:
		_look_full_t = 0.0
		return Vector2.ZERO
	_look_full_t = _look_full_t + delta if tilt > 0.95 else 0.0
	var boost := 1.0 + LOOK_BOOST * clampf((_look_full_t - LOOK_BOOST_DELAY) / LOOK_BOOST_RAMP, 0.0, 1.0)
	var rate := LOOK_YAW_SPEED * GameConfig.pad_look_sensitivity * pow(tilt, LOOK_CURVE) / tilt
	if aiming:
		rate *= AIM_SLOW
	var out := Vector2(stick.x * rate * boost, stick.y * rate * LOOK_PITCH_RATIO) * delta
	if GameConfig.pad_invert_y:
		out.y = -out.y
	return out


# --------------------------------------------------------------------------
# Rumble
# --------------------------------------------------------------------------

## Shakes the pad in use (weak / strong motor 0..1) unless Vibration is off.
func rumble(weak: float, strong: float, seconds: float) -> void:
	if not using_pad or not GameConfig.pad_vibration:
		return
	Input.start_joy_vibration(device, clampf(weak, 0.0, 1.0), clampf(strong, 0.0, 1.0), seconds)
