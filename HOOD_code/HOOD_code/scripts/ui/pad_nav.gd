class_name PadNav
extends Node

## Controller focus navigation in windows. Owned by [Pad] (its child), active
## while the pad is in use and a blocking window is up that does not ask for
## the free cursor ([method JuicyWindow.pad_cursor]). The OS cursor is hidden
## meanwhile; the mouse takes over again the moment it moves ([Pad]).
##
## A [b]target[/b] is a clickable Control (any [BaseButton], a [Slider], a
## [SpinBox], an editable [LineEdit] or [TextEdit], a plain Control with a [code]gui_input[/code]
## handler or a scripted [code]_gui_input[/code], e.g. menu rows, mission cards,
## [InventorySlot]) or one rect of a hand-drawn one that lists them with
## [code]pad_targets() -> Array[Rect2][/code] (local rects, the perk trees).
## The focused target gets a hidden-mouse hover in its own viewport (so
## tooltips, item cards, setting descriptions and hover looks work as with the
## mouse) and the Juicy corner brackets ([Juicy.HoverBrackets]).
##
## - D-pad / left stick (with repeat): move to the nearest target that way
##   (or to the control's own focus_neighbor_* that way, when it names one).
## - A: a left click on it (an [OptionButton] steps to its next item; a
##   slider or a pad_step control does nothing).
## - B: [method Pad.back] (the window's own back step, else Escape).
## - LB / RB: [method JuicyWindow.pad_tab], else a row of toggle buttons with
##   meta [constant TABS_META], else a visible [TabContainer].
## - Left / right on a slider, spin box or option button change its value; a
##   control with [code]pad_step(dir: int) -> bool[/code] takes them itself.
## - Right stick: scrolls the [ScrollContainer] round the focus.
## Windows steer it with [method JuicyWindow.pad_nav_roots],
## [method JuicyWindow.pad_view_rect], [method JuicyWindow.pad_first],
## [method JuicyWindow.pad_press] and [method JuicyWindow.pad_input].

## A container of toggle buttons that LB / RB step through (one pressed).
const TABS_META := &"pad_tabs"
## Never a target (drag areas, 3D previews, forwarding catchers).
const SKIP_META := &"pad_skip"
## A target that is never the first pick (BACK, the close X).
const LAST_META := &"pad_last"
## Mouse catchers that forward to a sheet [SubViewport] (the sheet's own
## controls are the targets) and drag handles: never targets.
const SKIP_NAMES: Array[StringName] = [&"HitCatch", &"DragHandle"]
## A modal card (a confirm dim): while one shows, focus stays inside it.
const MODAL_META := &"pad_modal"
## Stick tilt that counts as a direction.
const STICK_ON := 0.55
const STICK_OFF := 0.35
## Held direction: first repeat after this, then every [constant REPEAT_EVERY].
const REPEAT_DELAY := 0.38
const REPEAT_EVERY := 0.11
## Right stick scroll speed (px per second at full tilt).
const SCROLL_SPEED := 1100.0
## Off every control: a hover sent here leaves the old one.
const AWAY := Vector2(-4000.0, -4000.0)
## How often to look for a first target while a window has none.
const RETRY_SECONDS := 0.2
const HISTORY := 12
## How long the per-frame validity check reuses the window's roots.
const ROOTS_MSEC := 100

var active := false

## Current target: {control: Control, key: int (-1 whole control, else the
## index in its pad_targets()), window: JuicyWindow}.
var _target: Dictionary = {}
var _history: Array[Dictionary] = []
var _window: JuicyWindow
var _marks: Juicy.HoverBrackets
var _hover_view: Viewport
var _hover_at := Vector2.INF
var _held := Vector2i.ZERO
var _repeat_at := 0.0
var _stick_dir := Vector2i.ZERO
## The sticks wait for the middle after a pad rebind ([member Pad.listening]).
var _sticks_held := false
var _retry := 0.0
## The window's [method JuicyWindow.pad_first] last frame: when it changes to
## a new control (dialogue replies showing up) focus jumps there.
var _first_seen: Control
## The window up when the mouse took over: back on the pad, its focus returns.
var _resume: JuicyWindow
## [method _roots] kept for [constant ROOTS_SECONDS] (the modal scan walks the
## whole window).
var _roots_cache: Array[Control] = []
var _roots_at := -1000000


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


# --------------------------------------------------------------------------
# State
# --------------------------------------------------------------------------

## The top blocking window the pad would navigate, or null.
static func nav_window() -> JuicyWindow:
	for i in range(UIManager.open_stack.size() - 1, -1, -1):
		var w := UIManager.open_stack[i]
		if is_instance_valid(w) and w.blocks_gameplay:
			return null if w.pad_cursor() else w
	return null


func set_active(on: bool) -> void:
	if on == active:
		return
	active = on
	_held = Vector2i.ZERO
	_stick_dir = Vector2i.ZERO
	if not on:
		_leave_hover()
		_unmark()
		_target = {}
		_resume = _window
		_window = null


## The focused control (null when none).
func target_control() -> Control:
	return _target.get("control") as Control if _valid(_target) else null


## The focused rect's index in the control's pad_targets() (-1: whole control).
func target_key() -> int:
	return int(_target.get("key", -1))


## Focus [param control] (a target of the window), as if the pad moved there.
func focus(control: Control, key: int = -1) -> void:
	if control == null:
		return
	_select({"control": control, "key": key, "window": nav_window()})


# --------------------------------------------------------------------------
# Input (from [method Pad._input]; true when used)
# --------------------------------------------------------------------------

func handle(event: InputEvent) -> bool:
	if not active or _window == null:
		return false
	var button := event as InputEventJoypadButton
	if button != null:
		if _window.pad_input(event):
			return true
		match button.button_index:
			JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT:
				var dir := _dpad_dir(button.button_index)
				if button.pressed:
					_held = dir
					_repeat_at = REPEAT_DELAY
					_step(dir)
				elif _held == dir:
					_held = Vector2i.ZERO
				return true
			JOY_BUTTON_A:
				if button.pressed:
					accept()
				return true
			JOY_BUTTON_B:
				if button.pressed:
					Pad.back()
				return true
			JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER:
				if not button.pressed:
					return false
				return tab(-1 if button.button_index == JOY_BUTTON_LEFT_SHOULDER else 1)
		return false
	var motion := event as InputEventJoypadMotion
	if motion != null:
		if _window.pad_input(event):
			return true
		# The sticks navigate and scroll here (read in _process).
		return motion.axis <= JOY_AXIS_RIGHT_Y
	return false


static func _dpad_dir(index: int) -> Vector2i:
	match index:
		JOY_BUTTON_DPAD_UP:
			return Vector2i.UP
		JOY_BUTTON_DPAD_DOWN:
			return Vector2i.DOWN
		JOY_BUTTON_DPAD_LEFT:
			return Vector2i.LEFT
	return Vector2i.RIGHT


## A on the focus: the window's own [method JuicyWindow.pad_press], else a
## left click there (an option button steps instead of opening its list).
func accept() -> void:
	if _window == null:
		return
	var c := target_control()
	if _window.pad_press(c, target_key()):
		return
	if c == null:
		# Nothing to focus (a timed card, the title fly-in): a click in the
		# middle, like the mouse would.
		Pad.click_at(Pad.window_size() * 0.5)
		return
	if c is OptionButton:
		_step_option(c as OptionButton, 1)
		return
	# Value controls change with left / right only.
	if c is Slider or c.has_method(&"pad_step"):
		return
	_click(_target)


## LB / RB. True when a tab changed (else the bumpers pass through).
func tab(dir: int) -> bool:
	if _window == null:
		return false
	if _window.pad_tab(dir):
		return true
	for root: Control in _roots():
		for row: Node in root.find_children("*", "Container", true, false):
			if row.has_meta(TABS_META) and (row as Control).is_visible_in_tree() \
					and step_tab_row(row as Control, dir):
				return true
		var tabs := _first_tabs(root)
		if tabs != null:
			var n := tabs.get_tab_count()
			var at := tabs.current_tab
			for i in n:
				at = posmod(at + dir, n)
				if not tabs.is_tab_hidden(at) and not tabs.is_tab_disabled(at):
					break
			if at != tabs.current_tab:
				tabs.current_tab = at
				Sfx.play_ui(&"ui_menu_click", -12.0)
				return true
	return false


static func _first_tabs(root: Node) -> TabContainer:
	for node: Node in root.find_children("*", "TabContainer", true, false):
		var tabs := node as TabContainer
		if tabs.is_visible_in_tree() and tabs.tabs_visible and tabs.get_tab_count() > 1:
			return tabs
	return null


## Presses the button after (or before) the pressed one in a tab row.
static func step_tab_row(row: Control, dir: int) -> bool:
	var buttons: Array[BaseButton] = []
	var at := -1
	for child: Node in row.get_children():
		var b := child as BaseButton
		if b == null or not b.visible or b.disabled:
			continue
		if b.button_pressed:
			at = buttons.size()
		buttons.append(b)
	if buttons.size() < 2:
		return false
	var next := buttons[posmod(at + dir, buttons.size())] if at >= 0 else buttons[0]
	if next.toggle_mode:
		next.button_pressed = true
	next.pressed.emit()
	Sfx.play_ui(&"ui_menu_click", -12.0)
	return true


# --------------------------------------------------------------------------
# Frame
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not active:
		return
	var top := nav_window()
	if top != _window:
		var back_to := (_window != null and not _window.is_open) or (top != null and top == _resume)
		_resume = null
		_window = top
		_unmark()
		_target = {}
		_first_seen = null
		# The cached roots are the old window's: read the new one's now, or
		# its first focus reads "outside" and re-picks every frame, flooding
		# the history until the window below has no focus left to go back to.
		_roots_at = -1000000
		if top != null:
			_pick(back_to)
			# Back on a window below: its old focus stands.
			if back_to:
				_first_seen = top.pad_first()
	if _window == null:
		return
	var first := _window.pad_first()
	if first == null:
		_first_seen = null
	elif first != _first_seen and is_target(first):
		_first_seen = first
		if target_control() != first:
			_select({"control": first, "key": -1, "window": _window})
	if not _valid(_target) or not _target_visible(_target):
		_retry -= delta
		if _target.is_empty() and _retry > 0.0:
			return
		_retry = RETRY_SECONDS
		_target = {}
		_unmark()
		_pick(true)
	_sticks(delta)
	if _valid(_target):
		_hover(_target)


func _sticks(delta: float) -> void:
	var stick := Vector2(Input.get_joy_axis(Pad.device, JOY_AXIS_LEFT_X),
		Input.get_joy_axis(Pad.device, JOY_AXIS_LEFT_Y))
	var scroll := Input.get_joy_axis(Pad.device, JOY_AXIS_RIGHT_Y)
	var tilt := stick.length()
	# A rebind listening for a pad input owns the sticks; the one that bound
	# moves nothing until both are back in the middle.
	if Pad.listening:
		_sticks_held = true
	if _sticks_held:
		_sticks_held = Pad.listening or tilt > STICK_OFF or absf(scroll) > 0.25
		_stick_dir = Vector2i.ZERO
		_held = Vector2i.ZERO
		return
	var dir := Vector2i.ZERO
	var limit := STICK_OFF if _stick_dir != Vector2i.ZERO else STICK_ON
	if tilt > limit:
		if absf(stick.x) > absf(stick.y):
			dir = Vector2i.RIGHT if stick.x > 0.0 else Vector2i.LEFT
		else:
			dir = Vector2i.DOWN if stick.y > 0.0 else Vector2i.UP
	if dir != _stick_dir:
		_stick_dir = dir
		if dir != Vector2i.ZERO:
			_held = dir
			_repeat_at = REPEAT_DELAY
			_step(dir)
		elif not _dpad_held():
			_held = Vector2i.ZERO
	elif _held != Vector2i.ZERO:
		if _stick_dir == Vector2i.ZERO and not _dpad_held():
			_held = Vector2i.ZERO
		else:
			_repeat_at -= delta
			if _repeat_at <= 0.0:
				_repeat_at = REPEAT_EVERY
				_step(_held)
	if absf(scroll) > 0.25:
		_scroll(scroll * SCROLL_SPEED * delta)


func _dpad_held() -> bool:
	for b: JoyButton in [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
		if Input.is_joy_button_pressed(Pad.device, b):
			return true
	return false


func _scroll(px: float) -> void:
	var c := target_control()
	var scroll: ScrollContainer = null
	var at: Node = c
	while at != null and scroll == null:
		scroll = at as ScrollContainer
		at = at.get_parent()
	if scroll == null:
		for root: Control in _roots():
			for node: Node in root.find_children("*", "ScrollContainer", true, false):
				var sc := node as ScrollContainer
				if sc.is_visible_in_tree() and sc.get_v_scroll_bar().max_value > sc.size.y:
					scroll = sc
					break
			if scroll != null:
				break
	if scroll != null:
		scroll.scroll_vertical += int(roundf(px))


# --------------------------------------------------------------------------
# Targets
# --------------------------------------------------------------------------

func _roots() -> Array[Control]:
	var out: Array[Control] = []
	if _window == null:
		return out
	for node: Variant in _window.pad_nav_roots():
		var c := node as Control
		if c != null and is_instance_valid(c) and c.is_visible_in_tree():
			out.append(c)
	for root: Control in out:
		var modal: Control = null
		for node: Node in root.find_children("*", "Control", true, false):
			if node.has_meta(MODAL_META) and (node as Control).is_visible_in_tree():
				modal = node as Control
		if modal != null:
			var only: Array[Control] = [modal]
			return only
	return out


## Every target in the window's roots, each with its rect in nav space.
func targets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for root: Control in _roots():
		var nodes: Array[Node] = [root]
		nodes.append_array(root.find_children("*", "Control", true, false))
		for node: Node in nodes:
			var c := node as Control
			if c.has_method(&"pad_targets"):
				if not c.is_visible_in_tree():
					continue
				var rects: Array = c.call(&"pad_targets")
				for i in rects.size():
					var t := {"control": c, "key": i, "window": _window}
					t["rect"] = nav_rect(t)
					out.append(t)
				continue
			if not is_target(c):
				continue
			var t := {"control": c, "key": -1, "window": _window}
			t["rect"] = nav_rect(t)
			if t["rect"].size.x > 1.0 and _on_screen(t):
				out.append(t)
	return out


## True when [param c] is something the pad can land on.
static func is_target(c: Control) -> bool:
	if c == null or not c.is_visible_in_tree() or c.has_meta(SKIP_META) or SKIP_NAMES.has(c.name):
		return false
	if c.mouse_filter == Control.MOUSE_FILTER_IGNORE or c.size.x < 2.0 or c.size.y < 2.0:
		return false
	if _faded(c):
		return false
	if c is ColorPickerButton:
		return false
	if c is BaseButton:
		return not (c as BaseButton).disabled
	if c is Slider or c is SpinBox:
		return (c as Range).editable
	if c is LineEdit:
		return (c as LineEdit).editable and not c.get_parent() is SpinBox
	if c is TextEdit:
		return (c as TextEdit).editable
	if c is ScrollContainer or c is SubViewportContainer or c is Container or c is ScrollBar:
		return false
	if c.mouse_filter != Control.MOUSE_FILTER_STOP:
		return false
	if not c.gui_input.get_connections().is_empty():
		return true
	var script := c.get_script() as Script
	return script != null and _script_has_gui_input(script)


static func _script_has_gui_input(script: Script) -> bool:
	var s := script
	while s != null:
		for m: Dictionary in s.get_script_method_list():
			if String(m.get("name", "")) == "_gui_input":
				return true
		s = s.get_base_script()
	return false


## Hidden by a fade (a part not revealed yet, a page folding away).
static func _faded(c: Control) -> bool:
	var at: Node = c
	var a := 1.0
	while at != null and at is CanvasItem:
		a *= (at as CanvasItem).modulate.a
		at = at.get_parent()
	return a * c.self_modulate.a < 0.05


func _valid(t: Dictionary) -> bool:
	if t.is_empty():
		return false
	var c: Variant = t.get("control")
	return c != null and is_instance_valid(c) and (c as Control).is_inside_tree()


func _target_visible(t: Dictionary) -> bool:
	var c := t["control"] as Control
	# A modal card came up (or went): focus belongs inside the roots.
	var now := Time.get_ticks_msec()
	if now - _roots_at > ROOTS_MSEC:
		_roots_at = now
		_roots_cache = _roots()
	var inside := false
	for root: Control in _roots_cache:
		if is_instance_valid(root) and (root == c or root.is_ancestor_of(c)):
			inside = true
			break
	if not inside:
		return false
	if int(t.get("key", -1)) >= 0:
		return c.is_visible_in_tree() and int(t["key"]) < (c.call(&"pad_targets") as Array).size()
	return is_target(c) and t.get("window") == _window


func _on_screen(t: Dictionary) -> bool:
	var c := t["control"] as Control
	# Rows scrolled out of a list still count (focus scrolls them in).
	var at: Node = c.get_parent()
	while at != null:
		if at is ScrollContainer:
			return true
		at = at.get_parent()
	var vp := c.get_viewport()
	if vp == null:
		return false
	var r := Rect2(c.get_global_transform_with_canvas().origin, c.size * c.get_global_transform_with_canvas().get_scale())
	return r.intersects(Rect2(Vector2.ZERO, view_extent(vp)))


## The target's local rect (its control's rect, or one of its pad_targets()).
static func local_rect(t: Dictionary) -> Rect2:
	var c := t["control"] as Control
	var key := int(t.get("key", -1))
	if key >= 0:
		var rects: Array = c.call(&"pad_targets")
		if key < rects.size():
			return rects[key] as Rect2
	return Rect2(Vector2.ZERO, c.size)


## A point local to [param c] in its viewport's canvas (what push_input takes
## with local coords). A [SubViewport] drawn at a multiple of its layout
## ([method ScreenOverlay.fit_view]: the phone, the ATM) stays in layout units
## here: its stretch only scales the picture, never the input.
static func view_point(c: Control, local: Vector2) -> Vector2:
	return c.get_global_transform_with_canvas() * local


## Size of [param vp]'s canvas in the units of [method view_point].
static func view_extent(vp: Viewport) -> Vector2:
	var sub := vp as SubViewport
	if sub != null and sub.size_2d_override != Vector2i.ZERO:
		return Vector2(sub.size_2d_override)
	return vp.get_visible_rect().size


## Nav-space rect (window pixels where it can be placed) of a target.
func nav_rect(t: Dictionary) -> Rect2:
	var c := t["control"] as Control
	var r := local_rect(t)
	var a := view_point(c, r.position)
	var b := view_point(c, r.end)
	var vp := c.get_viewport()
	if vp == get_tree().root:
		var fin := vp.get_final_transform()
		a = fin * a
		b = fin * b
	elif vp is SubViewport and _window != null:
		var face := _window.pad_view_rect(vp)
		if face.has_area():
			var full := view_extent(vp)
			a = face.position + a / full * face.size
			b = face.position + b / full * face.size
	return Rect2(a, b - a).abs()


# --------------------------------------------------------------------------
# Picking
# --------------------------------------------------------------------------

func _pick(from_history: bool) -> void:
	var all := targets()
	if all.is_empty():
		return
	if from_history:
		for i in range(_history.size() - 1, -1, -1):
			var h := _history[i]
			if h.get("window") != _window or not _valid(h):
				continue
			for t: Dictionary in all:
				if t["control"] == h["control"] and int(t["key"]) == int(h["key"]):
					_select(t, false)
					return
	var first := _window.pad_first()
	if first != null:
		for t: Dictionary in all:
			if t["control"] == first:
				_select(t, false)
				return
	_select(first_in_reading_order(all), false)


static func first_in_reading_order(all: Array[Dictionary]) -> Dictionary:
	var best: Dictionary = {}
	for t: Dictionary in all:
		if best.is_empty() or _reads_before(t, best):
			best = t
	return best


## BACK, the close X and text fields (typing needs the keyboard) are never
## where focus starts.
static func _picked_last(c: Control) -> bool:
	return c.has_meta(LAST_META) or c is LineEdit or c is TextEdit


static func _reads_before(a: Dictionary, b: Dictionary) -> bool:
	var a_last := _picked_last(a["control"] as Control)
	var b_last := _picked_last(b["control"] as Control)
	if a_last != b_last:
		return b_last
	var ra := a["rect"] as Rect2
	var rb := b["rect"] as Rect2
	if absf(ra.position.y - rb.position.y) > 12.0:
		return ra.position.y < rb.position.y
	return ra.position.x < rb.position.x


## Moves the focus one step [param dir]; left / right change a focused
## slider, spin box or option button instead.
func _step(dir: Vector2i) -> void:
	if _window == null:
		return
	var c := target_control()
	if c != null and dir.y == 0:
		if c.has_method(&"pad_step") and bool(c.call(&"pad_step", dir.x)):
			return
		if c is Slider or c is SpinBox:
			_step_range(c as Range, dir.x)
			return
		if c is OptionButton:
			_step_option(c as OptionButton, dir.x)
			return
	var all := targets()
	if all.is_empty():
		return
	if c == null:
		_select(first_in_reading_order(all))
		return
	# A control that names its neighbour that way (focus_neighbor_*, the pause
	# menu's key grid with its centred last row) goes there; itself: stay.
	if target_key() < 0:
		var side := SIDE_LEFT if dir.x < 0 else (SIDE_RIGHT if dir.x > 0 else (SIDE_TOP if dir.y < 0 else SIDE_BOTTOM))
		var path := c.get_focus_neighbor(side)
		var named := c.get_node_or_null(path) as Control if not path.is_empty() else null
		if named == c:
			return
		for t: Dictionary in all:
			if named != null and t["control"] == named and int(t["key"]) < 0:
				_select(t)
				return
	var next := best_toward(nav_rect(_target), Vector2(dir), all, _target)
	if not next.is_empty():
		_select(next)


## The target nearest [param from] in direction [param dir]: the distance
## that way plus three times the sideways miss (none when they line up).
static func best_toward(from: Rect2, dir: Vector2, all: Array[Dictionary], skip: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	var best_score := INF
	var c := from.get_center()
	var side := Vector2(-dir.y, dir.x)
	for t: Dictionary in all:
		if t["control"] == skip.get("control") and int(t["key"]) == int(skip.get("key", -1)):
			continue
		var r := t["rect"] as Rect2
		var along := (r.get_center() - c).dot(dir)
		# Must start past the focus' far edge (half its size) that way.
		var edge := absf(from.size.dot(dir)) * 0.25
		if along <= edge:
			continue
		var span_a := Vector2(minf(from.position.dot(side), from.end.dot(side)), maxf(from.position.dot(side), from.end.dot(side)))
		var span_b := Vector2(minf(r.position.dot(side), r.end.dot(side)), maxf(r.position.dot(side), r.end.dot(side)))
		var miss := 0.0
		if span_b.y < span_a.x:
			miss = span_a.x - span_b.y
		elif span_b.x > span_a.y:
			miss = span_b.x - span_a.y
		var score := along + miss * 3.0
		if score < best_score:
			best_score = score
			best = t
	return best


func _select(t: Dictionary, sound: bool = true) -> void:
	if t.is_empty() or not _valid(t):
		return
	var same: bool = _valid(_target) and _target["control"] == t["control"] \
		and int(_target.get("key", -1)) == int(t.get("key", -1))
	if not same:
		_unmark()
	_target = t
	_history.append(t)
	while _history.size() > HISTORY:
		_history.remove_at(0)
	_reveal(t)
	_hover_at = Vector2.INF
	if not same:
		_mark(t)
		if sound and not (t["control"] as Control).has_meta(&"_juicy_attached"):
			Sfx.play_ui(&"ui_menu_hover", -16.0)


## Scrolls every list round the target until it shows.
func _reveal(t: Dictionary) -> void:
	var c := t["control"] as Control
	var key := int(t.get("key", -1))
	if key >= 0:
		if c.has_method(&"pad_reveal"):
			c.call(&"pad_reveal", key)
		return
	var at: Node = c.get_parent()
	while at != null:
		var sc := at as ScrollContainer
		if sc != null:
			sc.ensure_control_visible(c)
		at = at.get_parent()


# --------------------------------------------------------------------------
# Hover, click and the focus brackets
# --------------------------------------------------------------------------

## Keeps a hidden-mouse hover on the target, re-sent when it moves.
func _hover(t: Dictionary) -> void:
	var c := t["control"] as Control
	var at := view_point(c, local_rect(t).get_center())
	var vp := c.get_viewport()
	if vp == _hover_view and at.distance_to(_hover_at) < 1.5:
		return
	if vp != _hover_view:
		_leave_hover()
	_hover_view = vp
	_hover_at = at
	# Never warps the OS cursor: it is hidden, and a warp's echo could read
	# as the mouse moving.
	var ev := InputEventMouseMotion.new()
	ev.device = Pad.VIRTUAL_DEVICE
	if vp == get_tree().root:
		ev.position = vp.get_final_transform() * at
		ev.global_position = ev.position
		Input.parse_input_event(ev)
	else:
		ev.position = at
		ev.global_position = at
		vp.push_input(ev, true)


func _leave_hover() -> void:
	if _hover_view == null or not is_instance_valid(_hover_view):
		_hover_view = null
		return
	var ev := InputEventMouseMotion.new()
	ev.device = Pad.VIRTUAL_DEVICE
	ev.position = AWAY
	ev.global_position = AWAY
	if _hover_view == get_tree().root:
		Input.parse_input_event(ev)
	else:
		_hover_view.push_input(ev, true)
	_hover_view = null
	_hover_at = Vector2.INF


## A left click (press and release) on the target, in its own viewport.
func _click(t: Dictionary) -> void:
	_hover(t)
	var c := t["control"] as Control
	var vp := c.get_viewport()
	if vp == get_tree().root:
		Pad.click_at(vp.get_final_transform() * view_point(c, local_rect(t).get_center()))
		return
	var at := view_point(c, local_rect(t).get_center())
	for pressed: bool in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.device = Pad.VIRTUAL_DEVICE
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = at
		ev.global_position = at
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		vp.push_input(ev, true)


func _mark(t: Dictionary) -> void:
	var c := t["control"] as Control
	var juicy := c.get_node_or_null(^"HoverBrackets") as Juicy.HoverBrackets
	if juicy != null and int(t.get("key", -1)) < 0:
		Juicy.hover_button(c, juicy)
		return
	if _marks == null or not is_instance_valid(_marks):
		_marks = Juicy.HoverBrackets.new()
		_marks.name = "PadFocus"
	if _marks.get_parent() != null:
		_marks.get_parent().remove_child(_marks)
	c.add_child(_marks, false, Node.INTERNAL_MODE_BACK)
	var r := local_rect(t)
	_marks.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_marks.position = r.position
	_marks.size = r.size
	_marks.show_at(0.0)
	_marks.animate(1.0)


func _unmark() -> void:
	if _valid(_target):
		var c := _target["control"] as Control
		var juicy := c.get_node_or_null(^"HoverBrackets") as Juicy.HoverBrackets
		if juicy != null and int(_target.get("key", -1)) < 0:
			Juicy.unhover_button(c, juicy)
	if _marks != null and is_instance_valid(_marks) and _marks.get_parent() != null:
		_marks.get_parent().remove_child(_marks)


# --------------------------------------------------------------------------
# Values
# --------------------------------------------------------------------------

func _step_range(r: Range, dir: int) -> void:
	var step := r.step if r.step > 0.0 else 0.0
	if r is Slider:
		step = maxf(step, (r.max_value - r.min_value) / 20.0)
		if r.step > 0.0:
			step = maxf(r.step, snappedf(step, r.step))
	elif step <= 0.0:
		step = 1.0
	var before := r.value
	r.value = clampf(r.value + step * float(dir), r.min_value, r.max_value)
	if r.value != before:
		Sfx.play_ui(&"ui_menu_hover", -16.0)
		if r is Slider:
			(r as Slider).drag_ended.emit(true)


func _step_option(o: OptionButton, dir: int) -> void:
	var n := o.item_count
	if n < 2:
		return
	var at := o.selected
	for i in n:
		at = posmod(at + dir, n)
		if not o.is_item_disabled(at) and not o.is_item_separator(at):
			break
	if at == o.selected:
		return
	o.select(at)
	o.item_selected.emit(at)
	Sfx.play_ui(&"ui_menu_click", -12.0)
