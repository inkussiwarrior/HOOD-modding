class_name DefuseWindow
extends TimingLockWindow

## Trap bomb defuse ([code]defuse_rig.gd[/code] on the camera, the lock games'
## framework: [LockRig], [LockDock], the crouched lock view).
##
## Four coloured wires run from a left terminal column to the matching colour
## in a shuffled right column. One is the detonator. Each row has a CHECK
## button on its left: it opens a small card with a draining timer and three
## round buttons, 1 2 3, at random spots. Click them in order before the bar
## runs out and the row says SAFE (green) or DETONATOR (red); run out and the
## card folds away for another try; a wrong number restarts the order. A
## checked row's CHECK stays off. Three SAFE rows give the last one away.
##
## Once the detonator is known it glows and the cut starts: a blade sweeps its
## lead, stop it on the green sleeve (SPACE or LMB). A hit snips the wire and
## calls [code]target.request_defuse()[/code]; a miss lets you go again with a
## slightly faster blade. Esc just closes.
##
## Contract: [code]bind(target)[/code], then [code]UIManager.open(&"defuse")[/code].
## The wiring and the detonator come from [code]target.defuse_seed()[/code],
## so every peer sees the same bomb.

enum Phase { CHECK, CUT }

const DefuseRig := preload("res://scripts/ui/defuse_rig.gd")

const WIRES := 4
## Wire colours the seed picks from (no green: the cut sleeve is green).
const PALETTE: Array[Color] = [
	Color(0.88, 0.14, 0.1),
	Color(0.16, 0.38, 0.96),
	Color(0.96, 0.84, 0.14),
	Color(0.62, 0.26, 0.9),
	Color(0.98, 0.42, 0.7),
	Color(0.97, 0.5, 0.1),
]
## Seconds to click 1, 2, 3 on a CHECK card.
const CHECK_SECONDS := 2.6
## Cut: sleeve width (share of the lead), blade sweeps per second, and how
## much faster each miss makes it.
const ZONE_WIDTH := 0.2
const CUT_SPEED := 0.55
const MISS_SPEEDUP := 1.15
## Pause between a DETONATOR verdict and the blade showing up.
const CUT_DELAY := 0.45
## Seconds the DISARMED word stays up before the window closes.
const DISARM_HOLD := 1.1
const ROW_GAP := 10.0

enum Verdict { UNKNOWN, SAFE, LIVE }

var phase: int = Phase.CHECK
## Per wire (left row): colour, the right row it lands on, and what CHECK said.
var colors: Array[Color] = []
var right_rows: Array[int] = []
var verdicts: Array[int] = []
## Blade position (0..1 along the lead), sleeve start, current speed.
var tick := 0.0
var zone_start := 0.4
var speed := CUT_SPEED
var _detonator := 0
var _dir := 1.0
var _cut_wait := 0.0
var _rows_ui: Array[HBoxContainer] = []
var _checks: Array[Button] = []
var _verdict_labels: Array[Label] = []
var _card: CheckCard
var _check_row := -1


## Contract 3: the node that owns the bomb ([code]defuse_seed()[/code],
## [code]request_defuse()[/code]).
func bind(node: Node) -> void:
	bind_target(node)


## The detonator wire's row.
func detonator() -> int:
	return _detonator


func check_card() -> CheckCard:
	return _card


func check_button(row: int) -> Button:
	return _checks[row] if row >= 0 and row < _checks.size() else null


func _build() -> void:
	super()
	for i in WIRES:
		var row := HBoxContainer.new()
		row.name = "Row%d" % i
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 8)
		_body.add_child(row)
		var verdict := UITheme.make_label("", 16, UITheme.TEXT, true)
		verdict.name = "Verdict"
		verdict.visible = false
		verdict.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		verdict.add_theme_color_override("font_outline_color", Color.BLACK)
		verdict.add_theme_constant_override("outline_size", 4)
		row.add_child(verdict)
		var check := Button.new()
		check.name = "Check"
		check.text = "CHECK"
		check.focus_mode = Control.FOCUS_NONE
		check.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
		check.add_theme_stylebox_override("normal", UITheme.button_box(Color(0.0, 0.0, 0.0, 0.82), UITheme.BORDER_LIT))
		check.add_theme_stylebox_override("hover", UITheme.button_box(UITheme.PANEL_HOVER, UITheme.ACCENT))
		check.add_theme_stylebox_override("pressed", UITheme.button_box(UITheme.ACCENT_DIM, UITheme.ACCENT))
		check.add_theme_stylebox_override("hover_pressed", UITheme.button_box(UITheme.ACCENT_DIM, UITheme.ACCENT))
		check.add_theme_stylebox_override("disabled", UITheme.button_box(Color(0.0, 0.0, 0.0, 0.5), UITheme.DISABLED_BORDER))
		check.add_theme_stylebox_override("focus", UITheme.empty())
		check.add_theme_font_override("font", UITheme.font_title())
		check.add_theme_font_size_override("font_size", 13)
		check.add_theme_color_override("font_color", UITheme.TEXT)
		check.add_theme_color_override("font_disabled_color", UITheme.TEXT_MUTED)
		Juicy.attach(check)
		check.pressed.connect(open_check.bind(i))
		row.add_child(check)
		_rows_ui.append(row)
		_checks.append(check)
		_verdict_labels.append(verdict)
	_card = CheckCard.new()
	_card.name = "CheckCard"
	_body.add_child(_card)
	_card.solved.connect(_on_check_solved)
	_card.timed_out.connect(_on_check_timed_out)


func _make_rig() -> LockRig:
	return DefuseRig.new()


func _action_word() -> String:
	return "Cut"


func _too_far_text() -> String:
	return "Too far from the bomb."


# --------------------------------------------------------------------------
# Puzzle
# --------------------------------------------------------------------------

## A fresh bomb from the target's seed: same seed, same wiring and detonator.
func _reset_game() -> void:
	_stages = 1
	_stage = 0
	phase = Phase.CHECK
	_check_row = -1
	_cut_wait = 0.0
	speed = CUT_SPEED
	tick = 0.0
	_dir = 1.0
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed()
	var pool: Array[int] = []
	for k in PALETTE.size():
		pool.append(k)
	_shuffle(pool, rng)
	colors.clear()
	verdicts.clear()
	right_rows.clear()
	for i in WIRES:
		colors.append(PALETTE[pool[i]])
		verdicts.append(Verdict.UNKNOWN)
		right_rows.append(i)
	_shuffle(right_rows, rng)
	# Never straight across: the wires have to cross.
	var straight := true
	for i in WIRES:
		straight = straight and right_rows[i] == i
	if straight:
		right_rows.push_back(right_rows.pop_front())
	_detonator = rng.randi_range(0, WIRES - 1)
	for i in WIRES:
		_checks[i].disabled = false
		_checks[i].visible = true
		_verdict_labels[i].visible = false
		_rows_ui[i].visible = true
	if _card != null:
		_card.close_now()
	if _rig != null:
		_rig.call(&"build_puzzle", colors, right_rows)
	_dock.set_keys([["LMB", "Check"], ["ESC", "Leave"]])
	_say("")


func _seed() -> int:
	if _target != null and is_instance_valid(_target) and _target.has_method("defuse_seed"):
		return int(_target.call("defuse_seed"))
	return 0


static func _shuffle(list: Array, rng: RandomNumberGenerator) -> void:
	for i in range(list.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var swap: Variant = list[i]
		list[i] = list[j]
		list[j] = swap


func _refresh_copy() -> void:
	if not _done:
		_dock.set_count(-1, 0)


## Opens the 1-2-3 card for [param row] (its CHECK button).
func open_check(row: int) -> void:
	if not is_open or _done or phase != Phase.CHECK or _card.is_open():
		return
	if row < 0 or row >= WIRES or verdicts[row] != Verdict.UNKNOWN:
		return
	_check_row = row
	for check: Button in _checks:
		check.disabled = true
	_say("")
	_card.open_for(colors[row], CHECK_SECONDS)
	_place_card()


func _on_check_solved() -> void:
	var row := _check_row
	_check_row = -1
	if row < 0:
		return
	_set_verdict(row, Verdict.LIVE if row == _detonator else Verdict.SAFE)
	if row == _detonator:
		_found_detonator()
		return
	# Three safe rows give the last one away.
	var unknown: Array[int] = []
	for i in WIRES:
		if verdicts[i] == Verdict.UNKNOWN:
			unknown.append(i)
	if unknown.size() == 1:
		_set_verdict(unknown[0], Verdict.LIVE)
		_found_detonator()
		return
	_enable_checks()


func _on_check_timed_out() -> void:
	var row := _check_row
	_check_row = -1
	_enable_checks()
	Sfx.play_ui(&"ui_error", -8.0, 0.9)
	_say("Too slow", UITheme.ERROR)
	if row >= 0:
		Juicy.shake(_checks[row], 6.0, 0.3)


func _enable_checks() -> void:
	for i in WIRES:
		_checks[i].disabled = verdicts[i] != Verdict.UNKNOWN


func _set_verdict(row: int, verdict: int) -> void:
	verdicts[row] = verdict
	var label := _verdict_labels[row]
	var live := verdict == Verdict.LIVE
	label.text = "DETONATOR" if live else "SAFE"
	label.add_theme_color_override("font_color", UITheme.ERROR if live else UITheme.GOOD)
	label.visible = true
	label.pivot_offset = label.get_combined_minimum_size() * 0.5
	Juicy.punch(label, 1.3, 0.3)
	_checks[row].disabled = true
	if live:
		Sfx.play_ui(&"ui_error", -10.0, 0.7)
	else:
		Sfx.play_ui(&"ui_click", -8.0, 1.2)
		if _rig != null:
			_rig.call(&"mark_safe", row)


## The detonator is known: the rest of the CHECK buttons go, the wire glows
## and the blade starts after a beat.
func _found_detonator() -> void:
	phase = Phase.CUT
	for i in WIRES:
		_checks[i].disabled = true
		_checks[i].visible = false
	_cut_wait = CUT_DELAY
	zone_start = randf_range(0.12, 0.88 - ZONE_WIDTH)
	tick = 0.0
	_dir = 1.0
	if _rig != null:
		_rig.call(&"arm_cut", _detonator, zone_start, ZONE_WIDTH)
	_dock.set_keys([["SPACE", "Cut"], ["ESC", "Leave"]])
	_say("")


# --------------------------------------------------------------------------
# Cut (the timing game's press)
# --------------------------------------------------------------------------

func _tick_game(delta: float) -> void:
	if phase != Phase.CUT:
		return
	if _cut_wait > 0.0:
		_cut_wait -= delta
		return
	tick += _dir * speed * delta
	if tick >= 1.0:
		tick = 2.0 - tick
		_dir = -1.0
	elif tick <= 0.0:
		tick = -tick
		_dir = 1.0


func _in_zone() -> bool:
	return phase == Phase.CUT and _cut_wait <= 0.0 \
		and tick >= zone_start and tick <= zone_start + ZONE_WIDTH


func _on_cracked() -> void:
	_success_left = DISARM_HOLD
	_dock.set_count_text("DISARMED", UITheme.GOOD)
	if _rig != null:
		_rig.call(&"cut", tick)
	Sfx.play_ui(&"ui_click", -4.0, 0.6)


## A miss: same wire, a new sleeve, a slightly faster blade.
func _on_miss() -> void:
	speed *= MISS_SPEEDUP
	zone_start = randf_range(0.12, 0.88 - ZONE_WIDTH)
	if _rig != null:
		_rig.call(&"set_zone", zone_start, ZONE_WIDTH)
	_say("Missed", UITheme.ERROR)


func _input(event: InputEvent) -> void:
	if not is_open or _done or phase != Phase.CUT or _cut_wait > 0.0:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_SPACE:
		press()
		get_viewport().set_input_as_handled()
		return
	var mouse := event as InputEventMouseButton
	if mouse != null and mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT:
		press()
		get_viewport().set_input_as_handled()


# --------------------------------------------------------------------------
# Layout
# --------------------------------------------------------------------------

func _pose_rig(rig: LockRig) -> void:
	var shake := _flash * 2.0 if _flash_color == UITheme.ERROR else 0.0
	rig.call(&"set_tick", tick, shake)
	rig.call(&"set_flash", _flash_color, _flash * 2.6)
	_place_rows(rig)
	_place_card()


## Each row's CHECK (and verdict) hangs just left of its terminal.
func _place_rows(rig: LockRig) -> void:
	var cam := rig.camera()
	if cam == null:
		return
	for i in WIRES:
		var row := _rows_ui[i]
		# x from the box's front edge, y from the terminal (deeper, so the
		# perspective would otherwise hang the button off its row).
		var edge := WorldWaypointLayer.project(cam, rig.call(&"row_anchor", i) as Vector3, _body.size, 0.0)
		var term := WorldWaypointLayer.project(cam, rig.call(&"row_point", i) as Vector3, _body.size, 0.0)
		var at := Vector2((edge.get("point", _body.size * 0.5) as Vector2).x,
			(term.get("point", _body.size * 0.5) as Vector2).y)
		var box := row.get_combined_minimum_size()
		row.size = box
		row.position = (at - Vector2(box.x + ROW_GAP, box.y * 0.5)).round()


func _place_card() -> void:
	if _card == null or not _card.is_open():
		return
	var at := _body.size * 0.5
	if _rig != null and is_instance_valid(_rig) and _rig.camera() != null:
		var placed := WorldWaypointLayer.project(_rig.camera(), _rig.call(&"face_center") as Vector3, _body.size, 0.0)
		at = placed.get("point", at) as Vector2
	_card.position = (at - _card.size * 0.5).round()


func _still_in_reach() -> bool:
	if _target == null or not is_instance_valid(_target):
		return false
	if _target is Node3D or _target.has_method("lockpick_in_reach") or _target.has_method("_in_reach"):
		return super()
	return true


func _on_before_close() -> void:
	if _card != null:
		_card.close_now()
	super()


## Success hands the bomb back to its owner; Esc only closes.
func _on_after_close() -> void:
	_drop_rig()
	var bomb := _cracked
	_cracked = null
	if bomb != null and is_instance_valid(bomb) and bomb.has_method("request_defuse"):
		bomb.call("request_defuse")


# --------------------------------------------------------------------------
# CHECK card
# --------------------------------------------------------------------------

## The small timed card: a [HudPopup] face (unfold, brackets, sheen), the
## wire's colour beside CHECK, a draining bar, and three round buttons 1 2 3
## at random spots. Emits [signal solved] or [signal timed_out] and folds away.
class CheckCard extends Control:
	signal solved
	signal timed_out

	const SIZE := Vector2(300.0, 196.0)
	const PAD := 16.0
	const BAR_Y := 40.0
	const BAR_H := 6.0
	const BUTTON := 48.0
	const BUTTON_GAP := 18.0
	const KICKER_SIZE := 13

	var _buttons: Array[Button] = []
	var _next := 1
	var _seconds := 2.6
	var _left := 0.0
	var _open := false
	var _color := Color.WHITE
	var _bracket := HudPopup.BRACKET_FROM
	var _sheen := -1.0
	var _tween: Tween
	var _font: Font

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		visible = false
		custom_minimum_size = SIZE
		size = SIZE
		pivot_offset = SIZE * 0.5
		_font = UITheme.font_title()
		for n in 3:
			var b := Button.new()
			b.name = "N%d" % (n + 1)
			b.text = str(n + 1)
			b.focus_mode = Control.FOCUS_NONE
			b.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
			b.size = Vector2(BUTTON, BUTTON)
			b.custom_minimum_size = Vector2(BUTTON, BUTTON)
			b.add_theme_font_override("font", UITheme.font_title())
			b.add_theme_font_size_override("font_size", 22)
			b.pressed.connect(press_number.bind(n + 1))
			Juicy.attach(b)
			add_child(b)
			_buttons.append(b)
		set_process(false)

	func is_open() -> bool:
		return _open

	func time_left() -> float:
		return _left

	func open_for(color: Color, seconds: float) -> void:
		_color = color
		_seconds = seconds
		_left = seconds
		_next = 1
		_open = true
		_scatter()
		for b: Button in _buttons:
			_style(b, false)
			b.disabled = false
		visible = true
		modulate.a = 0.0
		scale = Vector2(1.0, 0.08)
		_bracket = HudPopup.BRACKET_FROM
		_sheen = -1.0
		if _tween != null and _tween.is_valid():
			_tween.kill()
		_tween = create_tween()
		_tween.tween_property(self, ^"modulate:a", 1.0, 0.12)
		_tween.parallel().tween_property(self, ^"scale", Vector2.ONE, 0.24) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_tween.parallel().tween_method(_set_bracket, HudPopup.BRACKET_FROM, HudPopup.BRACKET_TO, 0.32) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_tween.parallel().tween_method(_set_sheen, 0.0, 1.0, 0.75) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		Sfx.play_ui(&"ui_open", -12.0)
		set_process(true)

	## Folds away now, no signal.
	func close_now() -> void:
		_open = false
		set_process(false)
		if _tween != null and _tween.is_valid():
			_tween.kill()
		visible = false

	func _fold() -> void:
		_open = false
		set_process(false)
		for b: Button in _buttons:
			b.disabled = true
		if _tween != null and _tween.is_valid():
			_tween.kill()
		_tween = create_tween()
		_tween.tween_property(self, ^"modulate:a", 0.0, 0.22)
		_tween.parallel().tween_property(self, ^"scale", Vector2(1.0, 0.08), 0.22) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_tween.tween_callback(func() -> void: visible = false)

	## Click [param number]: the next one in order lights, a wrong one shakes
	## the card and the order starts over.
	func press_number(number: int) -> void:
		if not _open:
			return
		if number != _next:
			for b: Button in _buttons:
				_style(b, false)
			_next = 1
			Sfx.play_ui(&"ui_error", -10.0)
			_shake()
			return
		_style(_buttons[number - 1], true)
		Juicy.punch(_buttons[number - 1], 1.2, 0.24)
		Sfx.play_ui(&"ui_click", -8.0, 1.0 + float(number) * 0.12)
		_next += 1
		if _next > 3:
			_fold()
			solved.emit()

	func _process(delta: float) -> void:
		if not _open:
			return
		_left = maxf(0.0, _left - delta)
		queue_redraw()
		if _left <= 0.0:
			_fold()
			timed_out.emit()

	## Three spots in the play area below the bar, never touching.
	func _scatter() -> void:
		var area := Rect2(PAD, BAR_Y + BAR_H + 14.0, SIZE.x - PAD * 2.0 - BUTTON,
			SIZE.y - (BAR_Y + BAR_H + 14.0) - PAD - BUTTON)
		var spots: Array[Vector2] = []
		for b: Button in _buttons:
			var pick := area.position
			for attempt in 40:
				pick = area.position + Vector2(randf() * area.size.x, randf() * area.size.y)
				var clear := true
				for other: Vector2 in spots:
					if other.distance_to(pick) < BUTTON + BUTTON_GAP:
						clear = false
						break
				if clear:
					break
			spots.append(pick)
			b.position = pick.round()
			b.pivot_offset = Vector2(BUTTON, BUTTON) * 0.5

	func _style(b: Button, lit: bool) -> void:
		var r := int(BUTTON * 0.5)
		var face := UITheme.flat(UITheme.ACCENT if lit else Color(0.04, 0.04, 0.04, 0.95),
			UITheme.ACCENT if lit else Color(1, 1, 1, 0.75), 2, 0, r)
		var hover := UITheme.flat(UITheme.ACCENT if lit else UITheme.PANEL_HOVER, UITheme.ACCENT_BRIGHT, 2, 0, r)
		for state: String in ["normal", "disabled"]:
			b.add_theme_stylebox_override(state, face)
		for state: String in ["hover", "pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(state, hover)
		b.add_theme_stylebox_override("focus", UITheme.empty())
		var ink := UITheme.ACCENT_INK if lit else UITheme.TEXT
		for c: String in ["font_color", "font_hover_color", "font_pressed_color",
				"font_hover_pressed_color", "font_disabled_color"]:
			b.add_theme_color_override(c, ink)

	func _shake() -> void:
		var base := position
		var t := create_tween()
		for i in 5:
			var dir := 1.0 if i % 2 == 0 else -1.0
			t.tween_property(self, ^"position:x", base.x + dir * 7.0 * (1.0 - float(i) / 5.0), 0.04)
		t.tween_property(self, ^"position:x", base.x, 0.04)

	func _set_bracket(value: float) -> void:
		_bracket = value
		queue_redraw()

	func _set_sheen(value: float) -> void:
		_sheen = value
		queue_redraw()

	func _draw() -> void:
		var w := size.x
		var h := size.y
		HudPopup.paint_card(self, w, h)
		HudPopup.paint_sheen(self, w, h, _sheen)
		HudPopup.paint_brackets(self, w, h, _bracket, UITheme.TEXT)
		# Kicker: the wire's colour, then CHECK.
		var y := 24.0
		draw_rect(Rect2(PAD, y - 6.0, 26.0, 6.0), _color)
		if _font != null:
			draw_string(_font, Vector2(PAD + 36.0, y), Loc.text("CHECK"), HORIZONTAL_ALIGNMENT_LEFT, -1,
				KICKER_SIZE, UITheme.TEXT_DIM)
		# Timer bar, draining; red near the end.
		var bar := Rect2(PAD, BAR_Y, w - PAD * 2.0, BAR_H)
		draw_rect(bar, Color(1, 1, 1, 0.08))
		var k := clampf(_left / maxf(_seconds, 0.01), 0.0, 1.0)
		var fill := UITheme.ERROR if k < 0.35 else UITheme.TEXT
		draw_rect(Rect2(bar.position, Vector2(bar.size.x * k, bar.size.y)), fill)
