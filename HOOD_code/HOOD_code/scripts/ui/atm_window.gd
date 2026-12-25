extends JuicyWindow

## BRANK terminal drawn on the ATM glass, in the game-window look on a very
## dark grey screen. The top bar (title, greeting, balance, cash, the X) stays
## put; the body swaps between the choice (two [HubTile]s, DEPOSIT and
## WITHDRAW, with the weekly deposit limit and the days to its reset under
## them), the amount (a well
## with the typed amount between red minus and green plus keys, a row of
## presets and ALL, then BACK and the action) and the result.

const SIDE_STEPS: Array[int] = [1, 10, 100]
const PRESETS: Array[int] = [10, 25, 50, 100]
## Matches the glass quad (about 0.75 wide by 0.59 tall) so the picture is not pulled taller.
const SCREEN_SIZE := Vector2i(800, 636)
## Share of the view's height the glass fills from the screen camera.
const SCREEN_FILL := 0.75
const WORKING_MS := 800
const SUCCESS_MS := 700

## DEPOSIT is the theme's white, WITHDRAW the money green.
const DEPOSIT_FILL := UITheme.ACCENT
const WITHDRAW_FILL := UITheme.MONEY
const BUTTON_TEXT := UITheme.TEXT
## Step key tints: minus red, plus green.
const MINUS_TINT := UITheme.ERROR
const PLUS_TINT := UITheme.GOOD
## The screen behind everything: very dark grey, a shade lighter than the
## game windows so the machine reads as its own screen.
const SCREEN_TOP := Color("1b1b1b")
const SCREEN_BOTTOM := Color("111111")
const EXIT_SIZE := 46.0
## The choice tiles and the amount keys (layout px of the 800x636 screen).
const TILE_SIZE := Vector2(260, 270)
const TILE_PLATE_Y := 0.38
const KEY_SIZE := Vector2(112, 48)
const KEY_FONT := 20
## Unfold stagger of the choice tiles and the amount rows (as the hub's tiles).
const STAGGER := 0.06

@onready var screen_view: SubViewport = %ScreenView
@onready var name_label: Label = %NameLabel
@onready var cash_label: Label = %CashLabel
@onready var bank_label: Label = %BankLabel
@onready var limit_label: Label = %LimitLabel
@onready var limit_bar: ProgressBar = %LimitBar
@onready var limit_strip: Control = %LimitStrip
## Under the limit bar: the in-game days until the week's limit resets.
@onready var limit_reset: Label = %LimitReset
@onready var amount_field: LineEdit = %AmountField
@onready var action_label: Label = %ActionLabel
@onready var action_glyph: Control = %ActionGlyph
@onready var home_page: Control = %Home
@onready var amount_page: Control = %AmountPage
@onready var minus_col: VBoxContainer = %MinusCol
@onready var plus_col: VBoxContainer = %PlusCol
@onready var preset_row: HBoxContainer = %PresetRow
@onready var deposit_button: HubTile = %DepositButton
@onready var withdraw_button: HubTile = %WithdrawButton
@onready var all_button: Button = %AllButton
@onready var confirm_button: Button = %ConfirmButton
@onready var back_button: Button = %BackButton
@onready var status_layer: Control = %Status
@onready var throbber: TextureRect = %Throbber
@onready var status_label: Label = %StatusLabel

var _station: Node
var _bound_player: Player
var _amount: int = 0
var _phase := &"home"
var _phase_until: int = 0
var _job := &""
var _hovering_screen := false
var _intro: Tween
var _intro_parts: Array[Control] = []
## Label -> bold, as [method _type] set them ([method _refont]).
var _bold: Dictionary = {}
## The glass at window resolution over the machine ([ScreenOverlay]).
var screen_overlay: ScreenOverlay
## Top-right X: closes the ATM like Esc and pad B.
var exit_button: Button
## Every amount key (minus, plus, presets, ALL), for tests and the pad.
var step_buttons: Array[Button] = []


func _on_ready_configured() -> void:
	dither_background = false
	_style_screen()
	_style_tiles()
	_style_amount_field()
	amount_field.text_changed.connect(_on_amount_text)
	amount_field.text_submitted.connect(func(_t: String) -> void: _confirm_amount())
	deposit_button.pressed.connect(_pick_deposit)
	withdraw_button.pressed.connect(_pick_withdraw)
	confirm_button.pressed.connect(_confirm_amount)
	all_button.pressed.connect(_set_all)
	back_button.pressed.connect(_back_home)
	_build_step_buttons()
	paint_key(all_button, Color(0, 0, 0, 0))
	paint_key(back_button, Color(0, 0, 0, 0))
	back_button.set_meta(PadNav.LAST_META, true)
	_build_exit_button()
	_make_throbber()
	screen_overlay = ScreenOverlay.new()
	add_child(screen_overlay)
	if not GameState.money_changed.is_connected(_on_money_changed):
		GameState.money_changed.connect(_on_money_changed)
	if not GameState.bank_changed.is_connected(_on_bank_changed):
		GameState.bank_changed.connect(_on_bank_changed)
	if not GameState.day_changed.is_connected(_on_day_changed):
		GameState.day_changed.connect(_on_day_changed)
	# The tiles draw their names themselves: redraw them in a new language.
	if not GameConfig.language_changed.is_connected(_on_language_changed):
		GameConfig.language_changed.connect(_on_language_changed)
	var catcher := %HitCatch as Control
	if catcher != null and not catcher.gui_input.is_connected(_on_hit_gui_input):
		catcher.gui_input.connect(_on_hit_gui_input)
	_fit_screen_roots()
	_show_home()
	set_process(false)


func _on_language_changed(_locale: String) -> void:
	deposit_button.queue_redraw()
	withdraw_button.queue_redraw()


func bind_station(node: Node) -> void:
	var n := node
	while n != null and not n.has_method("request_deposit"):
		n = n.get_parent()
	_station = n


func _pop_target() -> Control:
	var face := get_node_or_null(^"Panel") as Control
	return face if face != null else _panel


func _on_before_open() -> void:
	_amount = 0
	_phase = &"home"
	_job = &""
	_bind_player()
	_show_home()
	_rebuild()
	_refont()
	_set_screen_live(true)
	_enter_world_view()
	set_process(true)
	_play_intro([deposit_button, withdraw_button, limit_strip])


func _on_before_close() -> void:
	_exit_world_view()
	_phase = &"home"
	_job = &""
	_amount = 0
	_hovering_screen = false
	set_process(false)


func _on_after_close() -> void:
	if screen_overlay != null:
		screen_overlay.set_active(false)
	_release_screen()
	_station = null
	_set_screen_live(false)


func _enter_world_view() -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	if _station != null and _station.has_method("has_screen") and bool(_station.call("has_screen")):
		_station.call("bind_screen", screen_view)
		if screen_overlay != null and _station.has_method("screen_info"):
			screen_overlay.bind(_station.call("screen_info"), screen_view)
			screen_overlay.set_active(true)
		var aspect := 16.0 / 9.0
		var fov := 75.0
		if player.camera != null:
			fov = player.camera.fov
			var vp := player.camera.get_viewport()
			if vp != null and vp.size.y > 0:
				aspect = float(vp.size.x) / float(vp.size.y)
		var pose: Transform3D = _station.call(
			"screen_camera_transform", fov, aspect, player.global_position)
		player.enter_screen_view(pose)
		return
	player.enter_atm_view()


func _exit_world_view() -> void:
	var player := UIManager.local_player as Player
	if player != null:
		player.exit_inventory_view()


func _release_screen() -> void:
	if _station != null and is_instance_valid(_station) and _station.has_method("unbind_screen"):
		_station.call("unbind_screen")


func _bind_player() -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	if _bound_player != player:
		if _bound_player != null and is_instance_valid(_bound_player) \
				and _bound_player.bank_changed.is_connected(_on_bank_changed):
			_bound_player.bank_changed.disconnect(_on_bank_changed)
		_bound_player = player
		if not player.bank_changed.is_connected(_on_bank_changed):
			player.bank_changed.connect(_on_bank_changed)


func _on_money_changed(_amount_now: int) -> void:
	if is_open:
		_rebuild()


func _on_bank_changed(_a: Variant = null, _b: Variant = null, _c: Variant = null) -> void:
	if is_open:
		_rebuild()


func _on_day_changed(_day: int) -> void:
	if is_open:
		_rebuild()


func _build_step_buttons() -> void:
	for step: int in SIDE_STEPS:
		_add_step_button(minus_col, -step, MINUS_TINT)
	for step: int in SIDE_STEPS:
		_add_step_button(plus_col, step, PLUS_TINT)
	for amount: int in PRESETS:
		var button := _make_key(str(amount), Color(0, 0, 0, 0))
		button.name = "Preset%d" % amount
		# The presets and ALL share the row in equal widths.
		button.custom_minimum_size = Vector2(0, KEY_SIZE.y)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(_set_amount.bind(amount))
		preset_row.add_child(button)
		preset_row.move_child(button, preset_row.get_child_count() - 2)
	all_button.custom_minimum_size = Vector2(0, KEY_SIZE.y)
	step_buttons.append(all_button)


## The X at the right end of the top bar (the game windows' close key). Every
## page keeps it.
func _build_exit_button() -> void:
	var row := screen_view.get_node_or_null(^"Panel/VBox/TopBar/TopRow") as HBoxContainer
	if row == null:
		return
	var button := ExitButton.new()
	button.name = "ExitButton"
	button.custom_minimum_size = Vector2(EXIT_SIZE, EXIT_SIZE)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.add_theme_stylebox_override("normal", UITheme.flat(UITheme.PANEL_LIGHT, UITheme.BORDER, 1, 6))
	button.add_theme_stylebox_override("hover", UITheme.flat(UITheme.PANEL_HOVER, UITheme.ACCENT, 1, 6))
	button.add_theme_stylebox_override("pressed", UITheme.flat(UITheme.ACCENT_DIM, UITheme.ACCENT, 1, 6))
	button.add_theme_stylebox_override("hover_pressed", UITheme.flat(UITheme.ACCENT_DIM, UITheme.ACCENT, 1, 6))
	button.add_theme_stylebox_override("focus", UITheme.empty())
	button.set_meta(PadNav.LAST_META, true)
	button.pressed.connect(close)
	row.add_child(button)
	exit_button = button


func _add_step_button(column: VBoxContainer, delta: int, tint: Color) -> void:
	var button := _make_key("%+d" % delta if delta > 0 else str(delta), tint)
	button.name = ("Plus%d" if delta > 0 else "Minus%d") % absi(delta)
	button.pressed.connect(_add_amount.bind(delta))
	column.add_child(button)


## One amount key: [constant KEY_SIZE], bold, in [method paint_key]'s look.
func _make_key(text: String, tint: Color) -> Button:
	var button := JuicyButton.new()
	button.text = text
	button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	button.custom_minimum_size = KEY_SIZE
	paint_key(button, tint)
	step_buttons.append(button)
	return button


func _set_amount(value: int) -> void:
	if _phase != &"amount":
		return
	_amount = maxi(value, 0)
	_rebuild()


func _set_all() -> void:
	if _phase != &"amount":
		return
	var player := UIManager.local_player as Player
	if _job == &"deposit":
		var room := GameState.atm_week_remaining(player) if player != null else 0
		_amount = mini(GameState.cash_count(player), room)
	else:
		_amount = GameState.bank_balance()
	_rebuild()


func _add_amount(delta: int) -> void:
	if _phase != &"amount":
		return
	_amount = maxi(_amount + delta, 0)
	_rebuild()


func _rebuild() -> void:
	if not is_open:
		return
	var player := UIManager.local_player as Player
	var cash: int = GameState.cash_count(player)
	var bank: int = GameState.bank_balance()
	var room: int = GameState.atm_week_remaining(player) if player != null else 0
	var deposited: int = maxi(0, GameState.ATM_WEEK_CAP - room)
	# On the amount page it never runs past what the job can move.
	var top := _job_cap() if _phase == &"amount" else maxi(cash, bank)
	_amount = clampi(_amount, 0, maxi(top, 0))
	var who := "Tenant"
	if player != null and not player.display_name.strip_edges().is_empty():
		who = player.display_name.strip_edges()
	name_label.text = "Hello, %s" % who
	cash_label.text = GameState.format_money(cash)
	bank_label.text = GameState.format_money(bank)
	limit_label.text = "%s / %s" % [
		GameState.format_money(deposited),
		GameState.format_money(GameState.ATM_WEEK_CAP),
	]
	limit_bar.max_value = float(GameState.ATM_WEEK_CAP)
	limit_bar.value = float(deposited)
	# The limit warms up as the week's room runs out.
	var full := float(deposited) / float(maxi(1, GameState.ATM_WEEK_CAP))
	var warn := UITheme.ERROR if room <= 0 else (UITheme.WARN if full >= 0.8 else UITheme.TEXT)
	limit_label.add_theme_color_override("font_color", warn)
	var fill := limit_bar.get_theme_stylebox(&"fill") as StyleBoxFlat
	if fill != null:
		fill.bg_color = UITheme.ACCENT if warn == UITheme.TEXT else warn
	limit_reset.text = reset_text(GameState.days_to_next_week())
	# A full week's limit: the reset is the line that matters.
	limit_reset.add_theme_color_override("font_color", UITheme.TEXT if room <= 0 else UITheme.TEXT_DIM)
	_sync_amount_field()
	_refresh_keys()


## The reset line for [param days] day changes to go
## ([method GameState.days_to_next_week]).
static func reset_text(days: int) -> String:
	if days <= 1:
		# TRANSLATORS: ATM screen, under the weekly deposit limit: the limit starts over tomorrow (in-game day).
		return "Resets tomorrow"
	# TRANSLATORS: ATM screen, under the weekly deposit limit: in-game days until the limit starts over (2 to 7).
	return Loc.plural("Resets in %d day", "Resets in %d days", days) % days


func _pick_deposit() -> void:
	_open_amount(&"deposit")


func _pick_withdraw() -> void:
	_open_amount(&"withdraw")


func _open_amount(kind: StringName) -> void:
	if _phase != &"home":
		return
	_job = kind
	_amount = 0
	_phase = &"amount"
	var depositing := kind == &"deposit"
	var tint := DEPOSIT_FILL if depositing else WITHDRAW_FILL
	action_label.text = "DEPOSIT" if depositing else "WITHDRAW"
	action_label.add_theme_color_override("font_color", tint)
	action_glyph.set_meta(&"glyph", &"cash_in" if depositing else &"cash_out")
	action_glyph.set_meta(&"tint", tint)
	action_glyph.queue_redraw()
	confirm_button.text = action_label.text
	paint_action(confirm_button, tint)
	# The weekly limit only matters to a deposit: it moves up under the title.
	_place_limit(%AmountBox as Control if depositing else null)
	_show_page(&"amount")
	_rebuild()
	amount_field.grab_focus()
	_play_intro([%Header as Control, limit_strip if depositing else null, %AmountPad as Control,
		preset_row, %ActionRow as Control])


func _confirm_amount() -> void:
	if _phase != &"amount" or _amount <= 0:
		return
	if not _job_ready(_job):
		if _job == &"deposit":
			_request_deposit(_amount)
		else:
			_request_withdraw(_amount)
		return
	_phase = &"working"
	_phase_until = Time.get_ticks_msec() + WORKING_MS
	_show_status(true, "Working...")


func _job_ready(kind: StringName) -> bool:
	var player := UIManager.local_player as Player
	if player == null or _station == null or _amount <= 0:
		return false
	if _station.has_method("is_broken") and bool(_station.call("is_broken")):
		return false
	if kind == &"deposit":
		return GameState.cash_count(player) > 0 and GameState.atm_week_remaining(player) > 0
	return GameState.bank_balance() > 0


func _finish_job() -> void:
	var player := UIManager.local_player as Player
	var before_cash := GameState.cash_count(player)
	var before_bank := GameState.bank_balance()
	if _job == &"deposit":
		_request_deposit(_amount)
	else:
		_request_withdraw(_amount)
	var changed := GameState.cash_count(player) != before_cash \
		or GameState.bank_balance() != before_bank
	var server := NetUtil.is_server(self)
	if server and not changed:
		_show_home()
		return
	_phase = &"success"
	_phase_until = Time.get_ticks_msec() + SUCCESS_MS
	_show_status(false, "Success")


func _request_deposit(amount: int) -> void:
	if amount <= 0 or _station == null or not is_instance_valid(_station):
		return
	if _station.has_method("request_deposit"):
		_station.call("request_deposit", amount)


func _request_withdraw(amount: int) -> void:
	if amount <= 0 or _station == null or not is_instance_valid(_station):
		return
	if _station.has_method("request_withdraw"):
		_station.call("request_withdraw", amount)


func _show_home() -> void:
	_phase = &"home"
	_job = &""
	_place_limit(%HomeBox as Control)
	_show_page(&"home")
	_rebuild()


## BACK from the amount page: the choice unfolds back in.
func _back_home() -> void:
	if _phase != &"amount":
		return
	_show_home()
	_play_intro([deposit_button, withdraw_button, limit_strip])


## Puts the weekly limit strip on [param box] (the home column under the
## tiles, or the deposit page under its title); null hides it.
func _place_limit(box: Control) -> void:
	limit_strip.visible = box != null
	if box == null or limit_strip.get_parent() == box:
		return
	limit_strip.get_parent().remove_child(limit_strip)
	box.add_child(limit_strip)
	box.move_child(limit_strip, 1 if box != %HomeBox else box.get_child_count() - 1)


## Unfolds [param parts] one after another from their middle line (the hub
## tiles' entry); nulls are skipped.
func _play_intro(parts: Array) -> void:
	if _intro != null and _intro.is_valid():
		_intro.kill()
	# Cut short: whatever had not unfolded yet shows at once.
	for part: Control in _intro_parts:
		if is_instance_valid(part):
			Juicy.reset(part)
			part.modulate.a = 1.0
	_intro_parts.clear()
	if not Juicy.enabled():
		return
	_intro = create_tween()
	for part: Variant in parts:
		var c := part as Control
		if c == null or not c.visible:
			continue
		c.modulate.a = 0.0
		_intro_parts.append(c)
		_intro.tween_callback(Juicy.unfold_in.bind(c))
		_intro.tween_interval(STAGGER)


## Greys out the keys that cannot move the amount: minus at nothing, plus and
## ALL at the most this job can move, every key with nothing to move.
func _refresh_keys() -> void:
	if _phase != &"amount":
		return
	var most := _job_cap()
	for button: Button in step_buttons:
		if button == null:
			continue
		if button.get_parent() == minus_col:
			button.disabled = _amount <= 0
		elif button.get_parent() == plus_col or button == all_button:
			button.disabled = most <= 0 or _amount >= most
		else:
			button.disabled = most <= 0
	confirm_button.disabled = _amount <= 0


func _show_page(which: StringName) -> void:
	home_page.visible = which == &"home"
	amount_page.visible = which == &"amount"
	status_layer.visible = which == &"status"


func _show_status(spin: bool, text: String) -> void:
	_show_page(&"status")
	throbber.visible = spin
	status_label.text = text
	status_label.add_theme_color_override("font_color",
		UITheme.GOOD if text == "Success" else BUTTON_TEXT)
	if not spin:
		Juicy.punch(status_label, 1.12, 0.3)


## The very dark grey screen, the top bar, the labels' sizes and colours.
func _style_screen() -> void:
	var panel := screen_view.get_node_or_null(^"Panel") as PanelContainer
	if panel != null:
		panel.theme = UITheme.get_theme()
		panel.add_theme_stylebox_override("panel", UITheme.empty())
	var back := %Backdrop as Control
	back.draw.connect(_draw_screen.bind(back))
	var bar := %TopBar as PanelContainer
	var style := UITheme.flat(Color(0.03, 0.03, 0.03), UITheme.BORDER_LIT, 0, 22)
	style.border_width_bottom = 1
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	bar.add_theme_stylebox_override("panel", style)
	_type(bar.find_child("AtmTitle", true, false) as Label, UITheme.FONT_XL, UITheme.TEXT, true)
	_type(name_label, 14, UITheme.TEXT_MUTED)
	for caption: String in ["BalanceCaption", "CashCaption"]:
		_type(bar.find_child(caption, true, false) as Label, 13, UITheme.TEXT_MUTED, true)
	_type(bank_label, 28, UITheme.MONEY, true)
	_type(cash_label, 28, UITheme.TEXT, true)
	(bar.find_child("Divider", true, false) as ColorRect).color = UITheme.BORDER
	var limit_caption := %LimitCaption as Label
	_type(limit_caption, 13, UITheme.TEXT_MUTED, true)
	_type(limit_label, 16, UITheme.TEXT, true)
	_type(limit_reset, 14, UITheme.TEXT_DIM)
	limit_reset.clip_text = false
	UITheme.fit_text(limit_caption)
	# A clipped line would shave the dots off capitals like Ö (the ellipsis
	# still trims a line that runs long).
	limit_caption.clip_text = false
	name_label.clip_text = false
	limit_bar.add_theme_stylebox_override("background",
		UITheme.flat(Color(1, 1, 1, 0.08), Color(0, 0, 0, 0), 0, 0))
	limit_bar.add_theme_stylebox_override("fill", UITheme.flat(UITheme.ACCENT, Color(0, 0, 0, 0), 0, 0))
	_type(action_label, 26, DEPOSIT_FILL, true)
	action_glyph.draw.connect(_draw_action_glyph)
	(%Well as PanelContainer).add_theme_stylebox_override("panel",
		UITheme.flat(UITheme.SLOT_EMPTY, UITheme.BORDER_LIT, 1, 14))
	_type(%AmountUnit as Label, 52, UITheme.TEXT_DIM, true)
	_type(status_label, 32, BUTTON_TEXT, true)


## The screen's backdrop: a soft very dark grey gradient, a faint grid and
## the game windows' inner corner brackets.
func _draw_screen(c: Control) -> void:
	var sz := c.size
	var bands := 16
	for i in bands:
		var t := float(i) / float(bands - 1)
		c.draw_rect(Rect2(0, sz.y * float(i) / float(bands), sz.x, sz.y / float(bands) + 1.0),
			SCREEN_TOP.lerp(SCREEN_BOTTOM, t))
	var grid := Color(1, 1, 1, 0.025)
	var x := 40.0
	while x < sz.x:
		c.draw_line(Vector2(x, 0), Vector2(x, sz.y), grid, 1.0)
		x += 40.0
	var y := 40.0
	while y < sz.y:
		c.draw_line(Vector2(0, y), Vector2(sz.x, y), grid, 1.0)
		y += 40.0
	HubTile.brackets(c, Rect2(Vector2.ONE * 8.0, sz - Vector2.ONE * 16.0), 22.0, UITheme.BRACKET_DIM)


## The amount page's glyph beside its title (DEPOSIT / WITHDRAW).
func _draw_action_glyph() -> void:
	var kind := StringName(action_glyph.get_meta(&"glyph", &"cash_in"))
	var col := action_glyph.get_meta(&"tint", DEPOSIT_FILL) as Color
	var c := action_glyph.size * 0.5
	var u := minf(action_glyph.size.x, action_glyph.size.y) * 0.5
	HubTile.paint_glyph(action_glyph, kind, c + Vector2(0, u * 0.08), u, Color(0, 0, 0, 0.55), Color(0, 0, 0, 0.55))
	HubTile.paint_glyph(action_glyph, kind, c, u, col, SCREEN_TOP)


## DEPOSIT and WITHDRAW: the Mission Planner's tiles with no picture, the
## plate and name in the middle; WITHDRAW in the money green.
func _style_tiles() -> void:
	for tile: HubTile in [deposit_button, withdraw_button]:
		tile.custom_minimum_size = TILE_SIZE
		tile.plate_y = TILE_PLATE_Y
	deposit_button.caption = "DEPOSIT"
	deposit_button.glyph = &"cash_in"
	withdraw_button.caption = "WITHDRAW"
	withdraw_button.glyph = &"cash_out"
	withdraw_button.tint = WITHDRAW_FILL


func _type(label: Label, px: int, color: Color, bold: bool = false) -> void:
	if label == null:
		return
	_bold[label] = bold
	label.add_theme_font_override("font", UITheme.font_title() if bold else UITheme.font_body())
	label.add_theme_font_size_override("font_size", px)
	label.add_theme_color_override("font_color", color)


## The screen's faces again: the boot's theme pass ([method UITheme.apply_tree]
## on the whole UI, after this window is built) puts the body face on every
## label and key.
func _refont() -> void:
	for label: Variant in _bold:
		if is_instance_valid(label):
			(label as Label).add_theme_font_override("font",
				UITheme.font_title() if bool(_bold[label]) else UITheme.font_body())
	var keys: Array[Button] = step_buttons.duplicate()
	keys.append_array([back_button, confirm_button])
	for button: Button in keys:
		button.add_theme_font_override("font", UITheme.font_title())
	amount_field.add_theme_font_override("font", UITheme.font_title())


func _style_amount_field() -> void:
	amount_field.add_theme_font_override("font", UITheme.font_title())
	amount_field.add_theme_font_size_override("font_size", 52)
	# As wide as the typed digits: the $ sits right after them, centred.
	amount_field.add_theme_constant_override("minimum_character_width", 0)
	amount_field.add_theme_color_override("font_color", UITheme.ACCENT_BRIGHT)
	amount_field.add_theme_color_override("font_placeholder_color", UITheme.TEXT_MUTED)
	amount_field.add_theme_color_override("caret_color", UITheme.ACCENT)
	amount_field.add_theme_color_override("selection_color", Color(UITheme.ACCENT, 0.25))
	var box := UITheme.empty(2)
	amount_field.add_theme_stylebox_override("normal", box)
	amount_field.add_theme_stylebox_override("focus", box)
	amount_field.add_theme_stylebox_override("read_only", box)
	amount_field.context_menu_enabled = false


var _editing_amount := false


func _sync_amount_field() -> void:
	if amount_field == null:
		return
	var shown := str(_amount) if _amount > 0 else ""
	if amount_field.text == shown:
		return
	_editing_amount = true
	amount_field.text = shown
	amount_field.caret_column = shown.length()
	_editing_amount = false


func _on_amount_text(new_text: String) -> void:
	if _editing_amount or _phase != &"amount":
		return
	var digits := ""
	for i in new_text.length():
		var ch := new_text.substr(i, 1)
		if ch >= "0" and ch <= "9":
			digits += ch
	if digits != new_text:
		_editing_amount = true
		amount_field.text = digits
		amount_field.caret_column = digits.length()
		_editing_amount = false
	var value := int(digits) if not digits.is_empty() else 0
	var cap := _amount_cap()
	if cap >= 0 and value > cap:
		value = cap
		var capped := str(value) if value > 0 else ""
		if amount_field.text != capped:
			_editing_amount = true
			amount_field.text = capped
			amount_field.caret_column = capped.length()
			_editing_amount = false
	_amount = value
	_refresh_keys()


func _amount_cap() -> int:
	if _phase == &"amount":
		return _job_cap()
	var player := UIManager.local_player as Player
	return maxi(GameState.cash_count(player), GameState.bank_balance())


## The most this page's job can move: cash on you within the week's room for
## a deposit, the balance for a withdraw.
func _job_cap() -> int:
	var player := UIManager.local_player as Player
	if _job == &"deposit":
		var room := GameState.atm_week_remaining(player) if player != null else 0
		return mini(GameState.cash_count(player), room)
	return GameState.bank_balance()


## The pad starts on DEPOSIT at home and on +10 on the amount page.
func pad_first() -> Control:
	if _phase == &"amount":
		return plus_col.get_node_or_null(^"Plus10") as Control
	if _phase == &"home":
		return deposit_button
	return null


## Pad B on the amount page steps back to the choice; at home it closes.
func pad_back() -> bool:
	if not is_open or _phase != &"amount":
		return false
	_back_home()
	return true


func _input(event: InputEvent) -> void:
	if not is_open or _phase != &"amount":
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.keycode == KEY_ESCAPE:
		return
	if key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER:
		if not key.echo:
			_confirm_amount()
		get_viewport().set_input_as_handled()
		return
	if key.keycode == KEY_BACKSPACE:
		_amount = int(_amount / 10)
		_rebuild()
		get_viewport().set_input_as_handled()
		return
	if key.unicode < 48 or key.unicode > 57:
		return
	var cap := _amount_cap()
	if cap <= 0:
		get_viewport().set_input_as_handled()
		return
	_amount = mini(_amount * 10 + int(key.unicode) - 48, cap)
	_rebuild()
	get_viewport().set_input_as_handled()


func _set_screen_live(live: bool) -> void:
	if screen_view == null:
		return
	if live:
		ScreenOverlay.fit_view(screen_view, SCREEN_SIZE, SCREEN_FILL)
	_fit_screen_roots()
	screen_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if live \
		else SubViewport.UPDATE_DISABLED


func _fit_screen_roots() -> void:
	if screen_view == null:
		return
	var panel := screen_view.get_node_or_null(^"Panel") as Control
	if panel == null:
		return
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _process(delta: float) -> void:
	if not is_open:
		return
	if _phase == &"working":
		throbber.pivot_offset = throbber.size * 0.5
		throbber.rotation += delta * 5.5
		if Time.get_ticks_msec() >= _phase_until:
			_finish_job()
	elif _phase == &"success" and Time.get_ticks_msec() >= _phase_until:
		_show_home()


func _on_hit_gui_input(event: InputEvent) -> void:
	if not is_open:
		return
	var mouse := event as InputEventMouse
	if mouse == null:
		return
	if mouse is InputEventMouseButton:
		var mb := mouse as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			close()
			accept_event()
			return
	var uv := _pick_uv(mouse)
	if uv.x < 0.0:
		if _hovering_screen:
			_push_screen_mouse(mouse, Vector2(-8, -8))
			_hovering_screen = false
		return
	_hovering_screen = true
	var dest := Vector2(uv.x * float(SCREEN_SIZE.x), uv.y * float(SCREEN_SIZE.y))
	_push_screen_mouse(mouse, dest)
	accept_event()


func _pick_uv(mouse: InputEventMouse) -> Vector2:
	var player := UIManager.local_player as Player
	if player == null or player.camera == null or _station == null:
		return Vector2(-1, -1)
	if not _station.has_method("pick_screen_uv"):
		return Vector2(-1, -1)
	var vp_mouse := _to_game_mouse(player.camera, mouse.global_position)
	if vp_mouse.x < 0.0:
		return Vector2(-1, -1)
	return _station.call("pick_screen_uv", player.camera, vp_mouse)


func _to_game_mouse(cam: Camera3D, screen_pos: Vector2) -> Vector2:
	var vp := cam.get_viewport()
	if vp == null:
		return Vector2(-1, -1)
	var host := vp.get_parent() as SubViewportContainer
	if host == null:
		return screen_pos
	if host.size.x < 1.0 or host.size.y < 1.0:
		return Vector2(-1, -1)
	var local := host.get_global_transform_with_canvas().affine_inverse() * screen_pos
	return local * Vector2(vp.size) / host.size


func _push_screen_mouse(source: InputEventMouse, dest: Vector2) -> void:
	if screen_view == null:
		return
	var copy := source.duplicate() as InputEventMouse
	if copy == null:
		return
	copy.position = dest
	copy.global_position = dest
	screen_view.push_input(copy, true)


func _make_throbber() -> void:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var center := Vector2(31.5, 31.5)
	for y in 64:
		for x in 64:
			var p := Vector2(x + 0.5, y + 0.5)
			var d := p.distance_to(center)
			if d < 20.0 or d > 28.0:
				continue
			var ang := atan2(p.y - center.y, p.x - center.x)
			if ang < -0.35:
				continue
			var t := clampf((ang + PI) / TAU, 0.15, 1.0)
			img.set_pixel(x, y, Color(0.92, 0.95, 1.0, t))
	throbber.texture = ImageTexture.create_from_image(img)
	throbber.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	throbber.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED


## An amount key: the game's square button with the keycap's thicker bottom
## edge for depth ([method InputHints.make_keycap]); [param tint] (alpha 0:
## the plain grey key) colours its fill, edge and type. Pressed, the face
## sinks onto that edge.
static func paint_key(button: Button, tint: Color) -> void:
	if button == null:
		return
	var plain := tint.a <= 0.0
	var base := UITheme.PANEL_LIGHT if plain else UITheme.PANEL_LIGHT.lerp(tint, 0.14)
	var lit := UITheme.PANEL_HOVER if plain else UITheme.PANEL_HOVER.lerp(tint, 0.26)
	var edge := UITheme.BORDER_LIT if plain else tint.darkened(0.25)
	var hot := UITheme.ACCENT if plain else tint
	var ink := UITheme.TEXT if plain else tint.lightened(0.2)
	button.add_theme_stylebox_override("normal", _key_box(base, edge, false))
	button.add_theme_stylebox_override("hover", _key_box(lit, hot, false))
	button.add_theme_stylebox_override("pressed", _key_box(lit, hot, true))
	button.add_theme_stylebox_override("hover_pressed", _key_box(lit, hot, true))
	button.add_theme_stylebox_override("disabled", _key_box(UITheme.DISABLED_FILL, UITheme.DISABLED_BORDER, false))
	button.add_theme_stylebox_override("focus", UITheme.empty())
	button.add_theme_font_override("font", UITheme.font_title())
	button.add_theme_font_size_override("font_size", KEY_FONT)
	button.add_theme_color_override("font_color", ink)
	button.add_theme_color_override("font_hover_color", UITheme.ACCENT_BRIGHT)
	button.add_theme_color_override("font_pressed_color", UITheme.ACCENT_BRIGHT)
	button.add_theme_color_override("font_hover_pressed_color", UITheme.ACCENT_BRIGHT)
	button.add_theme_color_override("font_focus_color", ink)
	button.add_theme_color_override("font_disabled_color", UITheme.TEXT_MUTED)
	button.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS


## The page's one action (DEPOSIT / WITHDRAW): the game's light filled
## primary in [param fill] with dark type, the keys' depth edge under it.
static func paint_action(button: Button, fill: Color) -> void:
	if button == null:
		return
	button.add_theme_stylebox_override("normal", _key_box(fill.darkened(0.08), fill.darkened(0.45), false))
	button.add_theme_stylebox_override("hover", _key_box(fill.lightened(0.12), fill.darkened(0.35), false))
	button.add_theme_stylebox_override("pressed", _key_box(fill.darkened(0.18), fill.darkened(0.45), true))
	button.add_theme_stylebox_override("hover_pressed", _key_box(fill.darkened(0.18), fill.darkened(0.45), true))
	button.add_theme_stylebox_override("disabled", _key_box(UITheme.DISABLED_FILL, UITheme.DISABLED_BORDER, false))
	button.add_theme_stylebox_override("focus", UITheme.empty())
	button.add_theme_font_override("font", UITheme.font_title())
	button.add_theme_font_size_override("font_size", 22)
	for key: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color",
			&"font_hover_pressed_color", &"font_focus_color"]:
		button.add_theme_color_override(key, UITheme.ACCENT_INK)
	button.add_theme_color_override("font_disabled_color", UITheme.TEXT_MUTED)
	button.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS


## A key face: square, thin edge, a 3 px bottom edge for depth; [param down]
## sinks the face (1 px bottom edge, the text 2 px lower).
static func _key_box(fill: Color, edge: Color, down: bool) -> StyleBoxFlat:
	var sb := UITheme.flat(fill, edge, 1, UITheme.BUTTON_PAD_X)
	sb.border_width_bottom = 1 if down else 3
	sb.content_margin_top = UITheme.BUTTON_PAD_Y + (2 if down else 0)
	sb.content_margin_bottom = UITheme.BUTTON_PAD_Y
	return sb


## The top bar's close key: a drawn X ([method HubTile.paint_glyph]), dim
## until hovered, like the game windows' close button.
class ExitButton extends JuicyButton:
	func _draw() -> void:
		var hot := get_draw_mode() != DRAW_NORMAL and get_draw_mode() != DRAW_DISABLED
		HubTile.paint_glyph(self, &"close", size * 0.5, minf(size.x, size.y) * 0.22,
			UITheme.TEXT if hot else UITheme.TEXT_DIM, Color(0, 0, 0, 0))
