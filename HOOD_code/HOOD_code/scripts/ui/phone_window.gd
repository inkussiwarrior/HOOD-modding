class_name PhoneWindow
extends JuicyWindow

## Invisible 2D owner of the phone screen UI. The 3D phone on the camera
## shows this SubViewport. Clicks are raycast onto the screen mesh.

const SCREEN_SIZE := Vector2i(320, 426)
const FG := Color(0.92, 0.92, 0.86)
const DIM := Color(0.55, 0.55, 0.48)
const BG := Color(0.0, 0.0, 0.0)

const OUTLINE := Color(1.0, 1.0, 1.0, 0.72)
const FONT_APP := 24
const FONT_STATUS := 14
const FONT_CLOCK := 22
const FONT_HOME_CLOCK := 52
const BTN_HEIGHT := 68
const BTN_BORDER := 4
const ICON_SIZE := 28
## How long DIAL rings before the job is taken.
const JOB_DIAL_SECONDS := 2.0
## Payout chip on job rows and cards: green box, black amount.
const PAY_GREEN := Color(0.36, 0.86, 0.46)
## Cab yellow: the TAXI app's fare chips.
const TAXI_YELLOW := Color(0.98, 0.8, 0.16)
const TAXI_DIAL_SECONDS := 1.6
const JOB_ICON_SIZE := 56
const PAINT_SHADER := preload("res://shaders/ui_balatro_panel.gdshader")
## Menu grid: app icon side and the gap between icons.
const APP_ICON := 86
const APP_GAP := 12
## Bottom label of the menu while no icon is hovered.
const MENU_IDLE := "APPS"
## Seconds between [method _fit_page] passes while the phone is up.
const FIT_EVERY := 0.25
## Seconds between status bar (clock, name) refreshes while open.
const STATUS_EVERY := 0.25
## Smallest share of its built size a line's font shrinks to before "…".
const FIT_MIN_SCALE := 0.65

## Controller button that picks a ringing call up. Not A / B / the D-pad /
## LB / RB (focus navigation on the screen) nor View (the phone key).
const PAD_ANSWER := JOY_BUTTON_Y
## The dossier's jar keys on a pad (D-pad left / right on DEAL).
const JARS_KEYS := "ui_left / ui_right" # NO_TRANSLATE

## The app grid, in order: {id, label, icon, glyph?, texture?}. A static var
## so mods add, replace and remove apps ([method add_mod_app], `hood.phone`):
## `glyph` picks the drawn icon ([method HubTile.paint_glyph], default the id),
## `texture` draws a picture instead.
static var APPS: Array[Dictionary] = [
	{"id": &"jobs", "label": "Jobs", "icon": null},
	{"id": &"bank", "label": "Bank", "icon": null},
	{"id": &"quests", "label": "Quests", "icon": null},
	{"id": &"map", "label": "Map", "icon": null},
	{"id": &"messages", "label": "Messages", "icon": null},
	{"id": &"taxi", "label": "Taxi", "icon": null},
]
## Mod apps: id (String) -> {build: func(page: VBoxContainer, phone), on_open,
## on_close: func(page, phone), on_back: func(page, phone) -> bool (true =
## handled)}. Each gets a page ([constant MOD_PAGE_PREFIX] + id) on every
## phone screen built ([method _build_mod_pages]).
static var mod_apps: Dictionary = {}
## App id (String) -> func(phone): pressing that app (the game's own too)
## calls it instead of opening its page.
static var app_overrides: Dictionary = {}
## func(phone, screen_root: Control), run each time a phone screen is built
## (mods edit the game's own pages there).
static var built_hooks: Array[Callable] = []
## Page id prefix of a mod app's page.
const MOD_PAGE_PREFIX := "mod:"

@onready var hit_catch: Control = %HitCatch
@onready var screen_view: SubViewport = %ScreenView

## The screen at window resolution over the phone ([ScreenOverlay]).
var screen_overlay: ScreenOverlay

var _home: Control
var _home_paint: ColorRect
var _menu: Control
var _bank: Control
var _ipod: Control
var _messages: Control
var _messages_status: Label
var _messages_list: VBoxContainer
var _messages_button: Button
var _messages_mode: StringName = &"list" ## list / dossier / calling
var _messages_client: StringName = &""
var _messages_error := ""
## Jars picked on the dossier (1 .. the buyer's cap), sent with the call.
var _messages_jars := 1
## The dossier's jar picker and price, updated in place by [method step_jars].
var _jar_count: Label
var _jar_cap: Label
var _jar_minus: Button
var _jar_plus: Button
var _jar_deal: Button
## [<>] Jars chip beside Back on a pad ([method _sync_jars_hint]).
var _jars_hint: Control
var _deal_price: Label
var _deal_per: Label
var _call_left: float = 0.0
var _jobs: Control
var _jobs_status: Label
var _jobs_list: VBoxContainer
var _jobs_mode: StringName = &"list" ## list / detail / calling / crew
var _jobs_uid: int = 0
var _jobs_title := ""
var _job_call_left: float = 0.0
var _taxi: Control
var _taxi_status: Label
var _taxi_list: VBoxContainer
var _taxi_mode: StringName = &"list" ## list / detail / calling
var _taxi_stop: StringName = &""
var _taxi_call_left: float = 0.0
var _taxi_fare_tick: float = 0.0
## Stop id -> fare label on screen, refreshed as the player walks.
var _taxi_fares: Dictionary = {}
var _apps_box: HFlowContainer
var _app_name: Label
## Green PAY RENT row on top of the menu. Gone for good once rent is paid.
var _rent_button: Button
var _name_labels: Array[Label] = []
var _clock_labels: Array[Label] = []
var _home_clock: Label
var _home_cash: Label
var _home_bank: Label
var _bank_cash: Label
var _bank_bank: Label
var _ipod_title: Label
var _ipod_status: Label
var _ipod_play: Button
var _ipod_pause: Button
var _ipod_prev: Button
var _ipod_next: Button
var _ipod_vol: Label
var _hovering_screen := false
var _page := &"home"
var _money_player: Player
var _icon_cache: Dictionary = {}
var _screen_fx: Control
var _screen_tween: Tween
var _app_buttons: Array[Button] = []
var _menu_tweens: Array[Tween] = []
## Seconds until the next [method _fit_page] (0 = next frame).
var _fit_left := 0.0
var _status_left := 0.0
## Incoming shop call ([Turf]). Rings while the phone is down too.
var _incoming: Control
var _incoming_name: Label
var _incoming_status: Label
var _incoming_body: Label
var _incoming_buttons: Control
var _ring_shop: StringName = &""
var _ring_kind: StringName = &""
var _ring_left := 0.0
var _ring_beep := 0.0
var _ring_opened := false
## A new ring still wants the pad's focus on PICK UP / ANSWER
## ([method _focus_answer]).
var _ring_pad_focus := false
var _answer_button: Button
var _hang_button: Button
## [RMB] Back chip, and the [LMB] Pick up chip a story call shows instead.
var _incoming_hint: Control
var _pickup_hint: Control
## Story call ([QuestLog.story_call]) ringing: PICK UP only, no time-out.
var _ring_story: StringName = &""
## The caller's words type out once you pick up (the dialogue's [Typewriter]).
var _call_type := Typewriter.new(Typewriter.DIALOGUE_CLICK)
## Controller: name of the list row (job, stop, contact) focus goes back to
## after a rebuild or a detail page's back step ([method pad_first]).
var _pad_return := ""
var _pad_return_node: Control


func _on_ready_configured() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _panel != null:
		_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_panel.modulate.a = 0.0
	if hit_catch != null:
		hit_catch.gui_input.connect(_on_hit_gui_input)
	_setup_screen()
	UIManager.local_player_changed.connect(_on_player_changed)
	UIManager.window_stack_changed.connect(_refresh_presence)
	if GameState != null:
		if not GameState.money_changed.is_connected(_refresh_bank):
			GameState.money_changed.connect(_refresh_bank)
		if not GameState.bank_changed.is_connected(_refresh_bank):
			GameState.bank_changed.connect(_refresh_bank)
		if not GameState.state_synced.is_connected(_refresh_rent):
			GameState.state_synced.connect(_refresh_rent)
		if not GameState.bill_paid.is_connected(_on_bill_paid):
			GameState.bill_paid.connect(_on_bill_paid)
	if Music != null:
		if not Music.track_changed.is_connected(_refresh_ipod):
			Music.track_changed.connect(_refresh_ipod)
		if not Music.play_state_changed.is_connected(_refresh_ipod):
			Music.play_state_changed.connect(_refresh_ipod)
	if GameConfig != null and not GameConfig.audio_settings_changed.is_connected(_refresh_ipod):
		GameConfig.audio_settings_changed.connect(_refresh_ipod)
	if Jobs != null and not Jobs.jobs_changed.is_connected(_on_jobs_changed):
		Jobs.jobs_changed.connect(_on_jobs_changed)
	if WeedDeals != null and not WeedDeals.deals_changed.is_connected(_on_deals_changed):
		WeedDeals.deals_changed.connect(_on_deals_changed)
	if Turf != null and not Turf.incoming_call.is_connected(_on_incoming_call):
		Turf.incoming_call.connect(_on_incoming_call)
	if QuestLog != null and not QuestLog.story_call.is_connected(_on_story_call):
		QuestLog.story_call.connect(_on_story_call)
		QuestLog.quests_changed.connect(_on_story_call_check)
	if Net != null and not Net.session_ended.is_connected(_on_session_ended):
		Net.session_ended.connect(_on_session_ended)
	if not Pad.device_changed.is_connected(_sync_jars_hint):
		Pad.device_changed.connect(_sync_jars_hint)
	if UIManager.local_player != null:
		_on_player_changed(UIManager.local_player)
	set_process(false)


## Any way out of the session hangs everything up: the ring (a story call
## rings forever), and a dial still running is dropped, not placed after.
func _on_session_ended(_reason: String) -> void:
	_hang_up_all()
	Sfx.stop_ui(&"phone_ring")
	if is_open:
		close_immediate()
	set_process(false)


func _hang_up_all() -> void:
	_ring_left = 0.0
	_ring_beep = 0.0
	_ring_story = &""
	_ring_shop = &""
	_ring_kind = &""
	_ring_opened = false
	_call_type.start("")
	_show_pickup_hint(false)
	_call_left = 0.0
	_messages_mode = &"list"
	_messages_client = &""
	_job_call_left = 0.0
	_jobs_mode = &"list"
	_jobs_uid = 0
	_taxi_call_left = 0.0
	_taxi_mode = &"list"
	_taxi_stop = &""


## A ring only means something in a live session: the title-screen world
## runs offline as its own server, so stale call state there stays silent.
func _can_ring() -> bool:
	return Net == null or Net.is_online()


func _pop_target() -> Control:
	return _panel if _panel != null else self


func _on_before_open() -> void:
	if _ring_left > 0.0:
		_set_page(&"incoming")
	else:
		_show_home()
	_refresh_bank()
	_refresh_status()
	_set_screen_live(true)
	set_process(true)
	_refresh_presence()
	_play_screen_intro()


func _on_before_close() -> void:
	# Closed by the session ending (UIManager.close_all): nothing gets placed.
	if not _can_ring():
		_hang_up_all()
	if _call_left > 0.0:
		_commit_call()
	# Put away mid-dial, or on the crew question: the job is taken solo.
	if _job_call_left > 0.0:
		_commit_job_call(false)
	elif _jobs_mode == &"crew":
		_take_job(false)
	# Hanging up on the dispatcher cancels the cab.
	_taxi_call_left = 0.0
	if _taxi_mode == &"calling":
		_taxi_mode = &"list"
		_taxi_stop = &""
	_kill_screen_tween()
	_reset_screen_fx()
	_reset_menu_buttons()
	set_process(_ring_left > 0.0)
	_ring_opened = false
	_hovering_screen = false
	_set_screen_live(false)
	_refresh_presence()
	_sync_focus()


func _on_after_close() -> void:
	_refresh_presence()


func _process(delta: float) -> void:
	if _ring_left > 0.0:
		_tick_ring(delta)
	if not is_open:
		if _ring_left <= 0.0:
			set_process(false)
		return
	# The clock reads in minutes: a few times a second is enough.
	_status_left -= delta
	if _status_left <= 0.0:
		_status_left = STATUS_EVERY
		_refresh_status()
	_fit_left -= delta
	if _fit_left <= 0.0:
		_fit_left = FIT_EVERY
		_fit_page()
	if _page == &"incoming":
		_tick_call_text(delta)
		_focus_answer()
	if _page == &"messages" and _messages_status != null and _messages_mode != &"calling":
		_messages_status.text = _messages_status_text()
	if _call_left > 0.0:
		_call_left -= delta
		if _call_left <= 0.0:
			_finish_call()
	if _job_call_left > 0.0:
		_job_call_left -= delta
		if _job_call_left <= 0.0 and not _commit_job_call():
			close()
	if _taxi_call_left > 0.0:
		_taxi_call_left -= delta
		if _taxi_call_left <= 0.0:
			_commit_taxi_call()
	if _page == &"taxi" and _taxi_mode != &"calling":
		_taxi_fare_tick -= delta
		if _taxi_fare_tick <= 0.0:
			_taxi_fare_tick = 0.4
			_tick_taxi_fares()


func _on_player_changed(player: Node) -> void:
	if _money_player != null and _money_player.bank_changed.is_connected(_refresh_bank):
		_money_player.bank_changed.disconnect(_refresh_bank)
	_money_player = player as Player
	if _money_player != null and not _money_player.bank_changed.is_connected(_refresh_bank):
		_money_player.bank_changed.connect(_refresh_bank)
	_refresh_bank()
	_refresh_status()
	if _money_player == null or _money_player.phone == null:
		return
	_bind_phone(_money_player.phone)
	_refresh_presence()


func _refresh_presence() -> void:
	var player := UIManager.local_player as Player
	if player == null or player.phone == null:
		return
	var top := _is_top()
	if hit_catch != null:
		hit_catch.mouse_filter = Control.MOUSE_FILTER_STOP if top \
			else Control.MOUSE_FILTER_IGNORE
	player.phone.set_wanted(top)
	_bind_phone(player.phone)


func _bind_phone(phone: PhoneHolder) -> void:
	phone.bind_screen(screen_view)
	if screen_overlay != null:
		screen_overlay.bind(phone.screen_info(), screen_view)


## Share of the view's height the close-up phone screen fills.
func _screen_fill() -> float:
	var player := UIManager.local_player as Player
	if player != null and player.phone != null:
		return player.phone.focus_fill
	return 0.82


func _is_top() -> bool:
	if not is_open:
		return false
	if UIManager.open_stack.is_empty():
		return true
	return UIManager.open_stack.back() == self


func _setup_screen() -> void:
	if screen_view == null:
		return
	ScreenOverlay.fit_view(screen_view, SCREEN_SIZE, _screen_fill())
	screen_overlay = ScreenOverlay.new()
	add_child(screen_overlay)
	screen_view.disable_3d = true
	screen_view.transparent_bg = false
	screen_view.handle_input_locally = true
	screen_view.gui_disable_input = false
	screen_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var root := screen_view.get_node_or_null(^"Root") as Control
	if root == null:
		root = Control.new()
		root.name = "Root"
		root.set_anchors_preset(Control.PRESET_FULL_RECT)
		root.grow_horizontal = Control.GROW_DIRECTION_BOTH
		root.grow_vertical = Control.GROW_DIRECTION_BOTH
		screen_view.add_child(root)
	var bg := ColorRect.new()
	bg.name = "Bg"
	bg.color = BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bg)
	_screen_fx = Control.new()
	_screen_fx.name = "Fx"
	_screen_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fill_parent(_screen_fx)
	_screen_fx.pivot_offset = Vector2(SCREEN_SIZE) * 0.5
	root.add_child(_screen_fx)
	_home_paint = ColorRect.new()
	_home_paint.name = "HomePaint"
	_home_paint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_home_paint.set_anchors_preset(Control.PRESET_FULL_RECT)
	_home_paint.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_home_paint.grow_vertical = Control.GROW_DIRECTION_BOTH
	_apply_home_paint(_home_paint)
	_screen_fx.add_child(_home_paint)
	_build_home(_screen_fx)
	_build_menu(_screen_fx)
	_build_bank(_screen_fx)
	_build_ipod(_screen_fx)
	_build_messages(_screen_fx)
	_build_jobs(_screen_fx)
	_build_taxi(_screen_fx)
	_build_incoming(_screen_fx)
	_build_mod_pages(_screen_fx)
	for hook: Callable in built_hooks:
		if hook.is_valid():
			hook.call(self, _screen_fx)
	_show_home()


func _build_home(root: Control) -> void:
	_home = VBoxContainer.new()
	_home.name = "Home"
	_home.add_theme_constant_override("separation", 0)
	root.add_child(_home)
	_fill_parent(_home)

	_home.add_child(_make_status_bar(false))

	var rule := ColorRect.new()
	rule.color = OUTLINE
	rule.custom_minimum_size = Vector2(0, 1)
	_home.add_child(rule)

	var body := VBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	body.alignment = BoxContainer.ALIGNMENT_CENTER
	var body_pad := _padded(body, 16, 18, 16, 10)
	body_pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_home.add_child(body_pad)

	_home_clock = _mono_label("00:00", FONT_HOME_CLOCK, FG)
	_home_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_child(_home_clock)

	_home_cash = _mono_label("CASH  $0", 20, FG)
	_home_cash.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_child(_home_cash)
	_home_bank = _mono_label("BANK  $0", 20, FG)
	_home_bank.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_child(_home_bank)

	var menu_btn := _make_text_button("MENU")
	menu_btn.name = "MenuButton"
	menu_btn.icon = _icon_for(&"menu", "MENU")
	menu_btn.expand_icon = false
	menu_btn.add_theme_constant_override("icon_max_width", ICON_SIZE)
	menu_btn.custom_minimum_size = Vector2(0, BTN_HEIGHT)
	menu_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	menu_btn.pressed.connect(_show_menu)
	body.add_child(_padded(menu_btn, 8, 16, 8, 0))
	_refresh_status()
	_refresh_bank()


func _apply_home_paint(rect: ColorRect) -> void:
	var mat := ShaderMaterial.new()
	mat.shader = PAINT_SHADER
	mat.set_shader_parameter(&"colour_1", Color(0.07, 0.07, 0.065, 1.0))
	mat.set_shader_parameter(&"colour_2", Color(0.028, 0.028, 0.026, 1.0))
	mat.set_shader_parameter(&"colour_3", Color(0.006, 0.006, 0.006, 1.0))
	mat.set_shader_parameter(&"spin_rotation_speed", 0.14)
	mat.set_shader_parameter(&"move_speed", 0.55)
	mat.set_shader_parameter(&"contrast", 2.15)
	mat.set_shader_parameter(&"lighting", 0.015)
	mat.set_shader_parameter(&"spin_amount", 0.10)
	mat.set_shader_parameter(&"panel_size", Vector2(SCREEN_SIZE))
	rect.material = mat


func _build_menu(root: Control) -> void:
	_menu = VBoxContainer.new()
	_menu.name = "Menu"
	_menu.visible = false
	_menu.add_theme_constant_override("separation", 0)
	root.add_child(_menu)
	_fill_parent(_menu)

	_menu.add_child(_make_status_bar(true))

	var rule := ColorRect.new()
	rule.color = OUTLINE
	rule.custom_minimum_size = Vector2(0, 1)
	_menu.add_child(rule)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_style_scroll(scroll)
	_menu.add_child(scroll)

	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 10)
	var apps_pad := _padded(column, 10, 10, 8, 10)
	apps_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(apps_pad)

	_rent_button = _make_rent_button()
	column.add_child(_rent_button)
	_refresh_rent()

	# App icons wrap in rows; the name shows at the bottom on hover.
	_apps_box = HFlowContainer.new()
	_apps_box.name = "AppGrid"
	_apps_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apps_box.alignment = FlowContainer.ALIGNMENT_CENTER
	_apps_box.add_theme_constant_override("h_separation", APP_GAP)
	_apps_box.add_theme_constant_override("v_separation", APP_GAP)
	column.add_child(_apps_box)

	_app_buttons.clear()
	for app: Dictionary in APPS:
		var btn := _make_app_icon(app)
		_app_buttons.append(btn)
		_apps_box.add_child(btn)
		if StringName(app["id"]) == &"messages":
			_messages_button = btn

	var rule2 := ColorRect.new()
	rule2.color = OUTLINE
	rule2.custom_minimum_size = Vector2(0, 1)
	_menu.add_child(rule2)
	_app_name = _mono_label(MENU_IDLE, 26, FG)
	_app_name.name = "AppName"
	_app_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_menu.add_child(_padded(_app_name, 8, 8, 8, 0))
	_menu.add_child(_padded(_back_hint(), 8, 2, 8, 7))


func _make_rent_button() -> Button:
	var btn := Button.new()
	btn.name = "PayRent"
	btn.focus_mode = Control.FOCUS_NONE
	btn.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	btn.custom_minimum_size = Vector2(0, BTN_HEIGHT)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.add_theme_font_override("font", UIThemeLegacy.font_title())
	btn.add_theme_font_size_override("font_size", FONT_APP)
	var rest := _phone_box(PAY_GREEN, PAY_GREEN)
	var hot := _phone_box(Color.WHITE, Color.WHITE)
	btn.add_theme_stylebox_override("normal", rest)
	btn.add_theme_stylebox_override("focus", rest)
	btn.add_theme_stylebox_override("hover", hot)
	btn.add_theme_stylebox_override("pressed", hot)
	for key: String in ["font_color", "font_hover_color", "font_pressed_color",
			"font_hover_pressed_color", "font_focus_color"]:
		btn.add_theme_color_override(key, Color.BLACK)
	btn.mouse_entered.connect(func() -> void: Sfx.play_ui(&"ui_phone_hover", -16.0))
	btn.pressed.connect(_on_pay_rent)
	return btn


func _refresh_rent(_a: Variant = null) -> void:
	if _rent_button == null or GameState == null:
		return
	_rent_button.visible = not GameState.is_debt_cleared()
	_rent_button.text = "PAY RENT  %s" % GameState.format_money(GameState.current_bill_amount())
	UITheme.fit_text(_rent_button, FIT_MIN_SCALE)


func _on_bill_paid(_index: int, _tier: int) -> void:
	_refresh_rent()


func _on_pay_rent() -> void:
	if GameState == null or GameState.is_debt_cleared():
		return
	var player := UIManager.local_player as Player
	var short := GameState.current_bill_amount() - GameState.rent_funds(player)
	if short > 0:
		Sfx.play_ui(&"ui_phone_click", -12.0)
		UIManager.toast("%s short for the rent." % GameState.format_money(short),
			UIManager.ToastKind.WARN, 2.4)
		return
	Sfx.play_ui(&"money", -10.0)
	GameState.request_pay_bill()


func _make_status_bar(include_clock: bool) -> MarginContainer:
	var status := HBoxContainer.new()
	status.add_theme_constant_override("separation", 8)
	status.alignment = BoxContainer.ALIGNMENT_CENTER
	var name_l := _mono_label("Tenant", FONT_STATUS, FG)
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_l.clip_text = true
	name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_name_labels.append(name_l)
	status.add_child(name_l)
	status.add_child(_make_signal_bars())
	if include_clock:
		var clock := _mono_label("00:00", FONT_CLOCK, FG)
		clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_clock_labels.append(clock)
		status.add_child(clock)
	return _padded(status, 8, 8, 8, 6)


func _build_bank(root: Control) -> void:
	_bank = VBoxContainer.new()
	_bank.name = "Bank"
	_bank.visible = false
	_bank.add_theme_constant_override("separation", 8)
	root.add_child(_bank)
	_fill_parent(_bank)

	var title := _mono_label("BANK", FONT_STATUS, DIM)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bank.add_child(_padded(title, 8, 10, 8, 2))

	var cash_cap := _mono_label("CASH", FONT_STATUS, DIM)
	cash_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bank.add_child(_padded(cash_cap, 8, 12, 8, 0))
	_bank_cash = _mono_label("$0", 28, FG)
	_bank_cash.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bank.add_child(_padded(_bank_cash, 8, 0, 8, 8))

	var bank_cap := _mono_label("BANK", FONT_STATUS, DIM)
	bank_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bank.add_child(_padded(bank_cap, 8, 8, 8, 0))
	_bank_bank = _mono_label("$0", 28, FG)
	_bank_bank.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bank.add_child(_padded(_bank_bank, 8, 0, 8, 8))

	var hint_pad := _padded(_back_hint(true), 8, 8, 8, 10)
	hint_pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_bank.add_child(hint_pad)
	_refresh_bank()


func _build_ipod(root: Control) -> void:
	_ipod = VBoxContainer.new()
	_ipod.name = "Ipod"
	_ipod.visible = false
	_ipod.add_theme_constant_override("separation", 8)
	root.add_child(_ipod)
	_fill_parent(_ipod)

	var title := _mono_label("IPOD", FONT_STATUS, DIM)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ipod.add_child(_padded(title, 8, 10, 8, 2))

	_ipod_title = _mono_label("No tracks", 20, FG)
	_ipod_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ipod_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ipod_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ipod.add_child(_padded(_ipod_title, 10, 8, 10, 0))

	_ipod_status = _mono_label("Stopped", FONT_STATUS, DIM)
	_ipod_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ipod.add_child(_padded(_ipod_status, 8, 0, 8, 8))

	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 6)
	row1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ipod_prev = _make_text_button("<<")
	_ipod_play = _make_text_button("PLAY")  # MSGCTXT: music player
	_ipod_play.translation_context = &"music player"
	for btn: Button in [_ipod_prev, _ipod_play]:
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 52)
		row1.add_child(btn)
	_ipod.add_child(_padded(row1, 10, 4, 10, 0))

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 6)
	row2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ipod_pause = _make_text_button("PAUSE")
	_ipod_next = _make_text_button(">>")
	for btn: Button in [_ipod_pause, _ipod_next]:
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 52)
		row2.add_child(btn)
	_ipod.add_child(_padded(row2, 10, 0, 10, 8))

	var vol := HBoxContainer.new()
	vol.add_theme_constant_override("separation", 6)
	vol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var vol_down := _make_text_button("-")
	var vol_up := _make_text_button("+")
	vol_down.custom_minimum_size = Vector2(56, 52)
	vol_up.custom_minimum_size = Vector2(56, 52)
	_ipod_vol = _mono_label("VOL  100%", FONT_STATUS, FG)
	_ipod_vol.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ipod_vol.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_ipod_vol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vol.add_child(vol_down)
	vol.add_child(_ipod_vol)
	vol.add_child(vol_up)
	_ipod.add_child(_padded(vol, 10, 0, 10, 8))

	_ipod_prev.pressed.connect(func() -> void: Music.previous())
	_ipod_play.pressed.connect(func() -> void: Music.play())
	_ipod_pause.pressed.connect(func() -> void: Music.pause())
	_ipod_next.pressed.connect(func() -> void: Music.next())
	vol_down.pressed.connect(_nudge_ipod_volume.bind(-0.1))
	vol_up.pressed.connect(_nudge_ipod_volume.bind(0.1))

	var hint_pad := _padded(_back_hint(true), 8, 8, 8, 10)
	hint_pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_ipod.add_child(hint_pad)
	_refresh_ipod()


## Bones's book. Names only on the list. Open a contact for the dossier,
## today's price, and DEAL. DEAL rings for two seconds, then the phone
## drops and [WeedDeals] arms the meet.
func _build_messages(root: Control) -> void:
	_messages = VBoxContainer.new()
	_messages.name = "Messages"
	_messages.visible = false
	_messages.add_theme_constant_override("separation", 0)
	root.add_child(_messages)
	_fill_parent(_messages)

	var title := _mono_label("MESSAGES", FONT_STATUS, DIM)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_messages.add_child(_padded(title, 8, 10, 8, 2))

	_messages_status = _mono_label("", 13, FG)
	_messages_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_messages_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_messages.add_child(_padded(_messages_status, 10, 0, 10, 6))

	# The bar only when the contacts run past the screen, never on a dossier.
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_style_scroll(scroll)
	_messages.add_child(scroll)

	_messages_list = VBoxContainer.new()
	_messages_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_messages_list.add_theme_constant_override("separation", 6)
	var list_pad := _padded(_messages_list, 6, 2, 4, 8)
	list_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list_pad)

	# On a pad the dossier's jar count is left / right on DEAL: [<>] Jars.
	var hints := _back_hint()
	hints.add_theme_constant_override("separation", 8)
	_jars_hint = InputHints.make_chip(JARS_KEYS, "Jars", UIThemeClassic.FONT_SM + 1)
	_jars_hint.name = "JarsHint"
	_jars_hint.visible = false
	hints.add_child(_jars_hint)
	hints.move_child(_jars_hint, 0)
	_messages.add_child(_padded(hints, 8, 4, 8, 7))


## [<>] Jars shows on a pad while a dossier's DEAL is up.
func _sync_jars_hint(_pad: Variant = null) -> void:
	if _jars_hint == null:
		return
	_jars_hint.visible = Pad.using_pad and _page == &"messages" and _messages_mode == &"dossier" \
		and is_instance_valid(_jar_deal) and _jar_deal.is_inside_tree()


## Jobs: the same jobs.n3t board the Mission Planner lists. Pick a job, read
## the pay and summary, DIAL; after a short "Dialing..." it is taken.
func _build_jobs(root: Control) -> void:
	_jobs = VBoxContainer.new()
	_jobs.name = "Jobs"
	_jobs.visible = false
	_jobs.add_theme_constant_override("separation", 0)
	root.add_child(_jobs)
	_fill_parent(_jobs)

	var title := _mono_label("JOBS", FONT_STATUS, DIM)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_jobs.add_child(_padded(title, 8, 10, 8, 2))

	_jobs_status = _mono_label("", 13, FG)
	_jobs_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_jobs_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_jobs.add_child(_padded(_jobs_status, 10, 0, 10, 6))

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	_style_scroll(scroll)
	_jobs.add_child(scroll)

	_jobs_list = VBoxContainer.new()
	_jobs_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_jobs_list.add_theme_constant_override("separation", 6)
	var list_pad := _padded(_jobs_list, 6, 2, 4, 8)
	list_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list_pad)

	_jobs.add_child(_padded(_back_hint(), 8, 4, 8, 7))


func _show_jobs() -> void:
	if _jobs_mode != &"calling" and _jobs_mode != &"crew":
		_jobs_mode = &"list"
		_jobs_uid = 0
	_refresh_jobs()
	_set_page(&"jobs")


func _jobs_offer(uid: int) -> Dictionary:
	if Jobs == null:
		return {}
	for offer: Dictionary in Jobs.offers():
		if int(offer.get("uid", 0)) == uid:
			return offer
	return {}


func _refresh_jobs() -> void:
	if _jobs_list == null:
		return
	_keep_pad_row(_jobs_list)
	# Out of the list now, so the new rows keep their names (Job_<uid>).
	for child: Node in _jobs_list.get_children():
		_jobs_list.remove_child(child)
		child.queue_free()
	if _jobs_mode == &"calling":
		_jobs_status.text = ""
		_jobs_list.add_child(_make_job_dialing())
		return
	if _jobs_mode == &"crew":
		_jobs_status.text = ""
		_jobs_list.add_child(_make_job_crew_choice())
		return
	if Jobs == null:
		_jobs_status.text = "No signal."
		return
	if Jobs.has_active():
		_jobs_status.text = ""
		_jobs_list.add_child(_make_active_job(Jobs.active()))
	if _jobs_mode == &"detail":
		var offer := _jobs_offer(_jobs_uid)
		if not offer.is_empty():
			if not Jobs.has_active():
				_jobs_status.text = ""
			_jobs_list.add_child(_make_job_detail(offer))
			return
	_jobs_mode = &"list"
	var offers := Jobs.offers()
	if not Jobs.has_active():
		_jobs_status.text = "Pick a job." if not offers.is_empty() else "No work posted right now."
	for offer: Dictionary in offers:
		_jobs_list.add_child(_make_job_row(offer))


## Job board row: the job's icon, its name and the pay chip. Hover turns the
## row white with the icon and name in black, like every phone button.
func _make_job_row(offer: Dictionary) -> Control:
	var btn := _make_text_button("")
	btn.name = "Job_%d" % int(offer.get("uid", 0))
	btn.custom_minimum_size = Vector2(0, 58)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.pressed.connect(_on_job_pressed.bind(int(offer.get("uid", 0))))
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 10
	row.offset_right = -10
	row.add_theme_constant_override("separation", 10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(row)
	var glyph := GlyphIcon.new()
	glyph.name = "JobIcon"
	glyph.glyph = StringName(JobsCatalog.template(StringName(String(offer.get("template", "")))).get("glyph", &"jobs"))
	glyph.custom_minimum_size = Vector2(34, 34)
	glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(glyph)
	var title := _mono_label(String(offer.get("title", "Job")), 16, FG)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(title)
	var chip := _make_pay_chip(int(offer.get("pay", 0)), 15)
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(chip)
	btn.mouse_entered.connect(func() -> void:
		glyph.ink = Color.BLACK
		glyph.queue_redraw()
		title.add_theme_color_override("font_color", Color.BLACK))
	btn.mouse_exited.connect(func() -> void:
		glyph.ink = FG
		glyph.queue_redraw()
		title.add_theme_color_override("font_color", FG))
	return btn


## Payout in a green box with black figures.
func _make_pay_chip(amount: int, size: int) -> Control:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = PAY_GREEN
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	panel.add_theme_stylebox_override("panel", sb)
	var l := _mono_label(GameState.format_money(amount), size, Color.BLACK)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(l)
	return panel


## The job's two pictures side by side, each in a corner-bracket frame.
func _make_job_icons(ids: Array) -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 14)
	for id: Variant in ids.slice(0, 2):
		var frame := JobIconFrame.new()
		frame.custom_minimum_size = Vector2(JOB_ICON_SIZE, JOB_ICON_SIZE)
		frame.color = OUTLINE
		var tex := TextureRect.new()
		tex.texture = JobsCatalog.icon(StringName(id))
		tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tex.set_anchors_preset(Control.PRESET_FULL_RECT)
		tex.offset_left = 8
		tex.offset_top = 8
		tex.offset_right = -8
		tex.offset_bottom = -8
		frame.add_child(tex)
		row.add_child(frame)
	return row


## The job on now: where it stands, its pay, and CANCEL JOB.
func _make_active_job(job: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var step := Jobs.current_step()
	# Work done, the money waits with the giver (the payday row reads "Go see ... to get paid").
	var cap := _mono_label("WORK DONE" if String(step.get("kind", "")) == Jobs.PAYDAY else "ON THE JOB", 11, DIM)
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(cap)
	box.add_child(_make_job_icons(job.get("icons", [])))
	var name_l := _mono_label(String(job.get("title", "Job")).to_upper(), 16, FG)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(name_l)
	var now := _mono_label(Jobs.step_text(step, int(job.get("have", 0))), 13, FG)
	now.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	now.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(now)
	var chip_row := CenterContainer.new()
	chip_row.add_child(_make_pay_chip(int(job.get("pay", 0)), 18))
	box.add_child(chip_row)
	box.add_child(_padded(_make_job_steps(), 4, 4, 4, 0))
	# A crewmate pulled in on somebody else's job can only walk off it.
	var crewmate := Jobs.is_crew_job() and not Jobs.leads_job()
	var cancel := _make_text_button("LEAVE THE JOB" if crewmate else "CANCEL JOB")
	cancel.custom_minimum_size = Vector2(0, 46)
	cancel.add_theme_font_size_override("font_size", 18)
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.pressed.connect(_on_job_cancel)
	box.add_child(_padded(cancel, 0, 4, 0, 10))
	return box


## Every step of the job on now, in order: done ones ticked and dim, the open
## one bright, the rest dim (the HUD tracker shows only the open step).
func _make_job_steps() -> Control:
	var list := VBoxContainer.new()
	list.name = "JobSteps"
	list.add_theme_constant_override("separation", 2)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var open_seen := false
	for entry: Dictionary in Jobs.tracker_entries():
		for row: Dictionary in entry.get("objectives", []):
			var done := bool(row.get("done", false))
			var current := not done and not open_seen
			open_seen = open_seen or current
			var mark := "✓" if done else ("•" if current else " ")
			var line := _mono_label("%s  %s" % [mark, String(row.get("text", ""))], 11, FG if current else DIM)
			line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			list.add_child(line)
	return list


func _on_job_cancel() -> void:
	if Jobs != null and Jobs.has_active():
		Jobs.request_cancel()


func _make_job_detail(offer: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var name_l := _mono_label(String(offer.get("title", "Job")).to_upper(), 16, FG)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(name_l)

	box.add_child(_padded(_make_job_icons(offer.get("icons", [])), 0, 4, 0, 2))

	var summary := _mono_label(String(offer.get("summary", "")), 13, FG)
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_padded(summary, 0, 2, 0, 0))

	var chip_row := CenterContainer.new()
	chip_row.add_child(_make_pay_chip(int(offer.get("pay", 0)), 22))
	box.add_child(_padded(chip_row, 0, 6, 0, 4))

	if Jobs.has_active():
		var busy := _mono_label("Finish your current job first.", 13, DIM)
		busy.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		busy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(_padded(busy, 4, 8, 4, 4))
	else:
		var dial := _make_text_button("DIAL")
		dial.custom_minimum_size = Vector2(0, 54)
		dial.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		dial.pressed.connect(_on_job_dial)
		box.add_child(dial)
	return box


func _make_job_dialing() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 48)
	box.add_child(gap)
	var line := _mono_label("Dialing %s..." % _jobs_title, 18, FG)
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(line)
	var dots := _mono_label("·  ·  ·", 16, DIM)
	dots.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(dots)
	return box


func _on_job_pressed(uid: int) -> void:
	if _jobs_mode == &"calling":
		return
	_jobs_uid = uid
	_jobs_mode = &"detail"
	_refresh_jobs()


func _on_job_dial() -> void:
	if _jobs_mode == &"calling" or Jobs == null or Jobs.has_active():
		return
	var offer := _jobs_offer(_jobs_uid)
	if offer.is_empty():
		_jobs_mode = &"list"
		_refresh_jobs()
		return
	_jobs_title = String(offer.get("title", "Job"))
	_jobs_mode = &"calling"
	_job_call_left = JOB_DIAL_SECONDS
	Sfx.play_ui(&"phone_dial", -6.0)
	_refresh_jobs()


## The call connects. In a hosted session (`Net.is_hosted_session`)
## the phone stays up and asks crew or solo (true); otherwise the job is
## taken solo (the server re-checks) and the caller puts the phone away.
## [param ask] false (the phone is closing) takes it solo straight away.
func _commit_job_call(ask: bool = true) -> bool:
	_job_call_left = 0.0
	if ask and _jobs_uid != 0 and Net != null and Net.is_hosted_session() \
			and Jobs != null and not Jobs.has_active():
		_jobs_mode = &"crew"
		_refresh_jobs()
		return true
	_take_job(false)
	return false


## Takes the dialled job, as a crew job ([param crew]) or solo.
func _take_job(crew: bool) -> void:
	var uid := _jobs_uid
	_jobs_mode = &"list"
	_jobs_uid = 0
	if uid != 0 and Jobs != null and not Jobs.has_active():
		Jobs.request_take(uid, crew)


## After the call in a hosted session: "Start job as a crew or solo?" Crew
## puts every player on no job on it with you; Solo is yours alone.
func _make_job_crew_choice() -> Control:
	var box := VBoxContainer.new()
	box.name = "CrewChoice"
	box.add_theme_constant_override("separation", 8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 28)
	box.add_child(gap)
	var title := _mono_label(_jobs_title.to_upper(), 13, DIM)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)
	var ask := _mono_label("Start job as a crew or solo?", 18, FG)
	ask.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ask.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_padded(ask, 0, 4, 0, 8))
	var picks := [
		["Crew", true],  # MSGCTXT: job mode
		["Solo", false],
	]
	for pick: Array in picks:
		var btn := _make_text_button(String(pick[0]))
		btn.name = String(pick[0])
		# "Crew" here is the way to run the job, not the gang member's name tag.
		btn.translation_context = &"job mode"
		btn.custom_minimum_size = Vector2(0, 54)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(_on_job_crew_pick.bind(bool(pick[1])))
		box.add_child(btn)
	return box


func _on_job_crew_pick(crew: bool) -> void:
	if _jobs_mode != &"crew":
		return
	_take_job(crew)
	close()


# --------------------------------------------------------------------------
# Taxi: a few fixed stops, the fare grows with the distance
# --------------------------------------------------------------------------

func _build_taxi(root: Control) -> void:
	_taxi = VBoxContainer.new()
	_taxi.name = "Taxi"
	_taxi.visible = false
	_taxi.add_theme_constant_override("separation", 0)
	root.add_child(_taxi)
	_fill_parent(_taxi)

	var title := _mono_label("TAXI", FONT_STATUS, DIM)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_taxi.add_child(_padded(title, 8, 10, 8, 2))

	_taxi_status = _mono_label("", 13, FG)
	_taxi_status.name = "TaxiStatus"
	_taxi_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_taxi_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_taxi.add_child(_padded(_taxi_status, 10, 0, 10, 6))

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_style_scroll(scroll)
	_taxi.add_child(scroll)

	_taxi_list = VBoxContainer.new()
	_taxi_list.name = "TaxiStops"
	_taxi_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_taxi_list.add_theme_constant_override("separation", 6)
	var list_pad := _padded(_taxi_list, 6, 2, 4, 8)
	list_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list_pad)

	_taxi.add_child(_padded(_back_hint(), 8, 4, 8, 7))


func _show_taxi() -> void:
	if _taxi_mode != &"calling":
		_taxi_mode = &"list"
		_taxi_stop = &""
	_refresh_taxi()
	_set_page(&"taxi")


func _refresh_taxi() -> void:
	if _taxi_list == null:
		return
	_keep_pad_row(_taxi_list)
	for child: Node in _taxi_list.get_children():
		_taxi_list.remove_child(child)
		child.queue_free()
	_taxi_fares.clear()
	if _taxi_mode == &"calling":
		_taxi_status.text = ""
		_taxi_list.add_child(_make_taxi_calling())
		return
	if _taxi_mode == &"detail" and not Taxi.stop(_taxi_stop).is_empty():
		_taxi_status.text = ""
		_taxi_list.add_child(_make_taxi_detail(_taxi_stop))
		return
	_taxi_mode = &"list"
	_taxi_status.text = "Where to?"
	for row: Dictionary in Taxi.stops():
		_taxi_list.add_child(_make_taxi_row(row))
	_tick_taxi_fares()


## Stop row: cab glyph, the stop's name and area, the fare from here.
func _make_taxi_row(row: Dictionary) -> Control:
	var id := StringName(row["id"])
	var btn := _make_text_button("")
	btn.name = "TaxiStop_%s" % String(id)
	btn.custom_minimum_size = Vector2(0, 62)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.pressed.connect(_on_taxi_stop_pressed.bind(id))
	var line := HBoxContainer.new()
	line.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	line.offset_left = 10
	line.offset_right = -10
	line.add_theme_constant_override("separation", 10)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(line)
	var glyph := GlyphIcon.new()
	glyph.glyph = &"taxi"
	glyph.custom_minimum_size = Vector2(34, 34)
	glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(glyph)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	words.add_theme_constant_override("separation", 0)
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(words)
	var title := _mono_label(String(row["name"]), 15, FG)
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	words.add_child(title)
	var area := _mono_label(String(row.get("area", "")), 11, DIM)
	words.add_child(area)
	var chip := _make_fare_chip(15)
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(chip)
	_taxi_fares[id] = chip.get_child(0)
	btn.mouse_entered.connect(func() -> void:
		glyph.ink = Color.BLACK
		glyph.queue_redraw()
		title.add_theme_color_override("font_color", Color.BLACK)
		area.add_theme_color_override("font_color", Color(0.25, 0.25, 0.22)))
	btn.mouse_exited.connect(func() -> void:
		glyph.ink = FG
		glyph.queue_redraw()
		title.add_theme_color_override("font_color", FG)
		area.add_theme_color_override("font_color", DIM))
	return btn


## Cab-yellow box with black figures; the text is filled in by
## [method _tick_taxi_fares] as the player walks.
func _make_fare_chip(size: int) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = TAXI_YELLOW
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	panel.add_theme_stylebox_override("panel", sb)
	var l := _mono_label("", size, Color.BLACK)
	l.name = "Fare"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(l)
	return panel


## Fares follow the player (the phone is up while walking).
func _tick_taxi_fares() -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	for id: Variant in _taxi_fares:
		var label := _taxi_fares[id] as Label
		if label == null or not is_instance_valid(label):
			continue
		label.text = "HERE" if Taxi.is_here(StringName(id), player.global_position) \
			else GameState.format_money(Taxi.fare(StringName(id), player.global_position))


## The stop picked: how far, the fare, and CALL CAB (or why not).
func _make_taxi_detail(id: StringName) -> Control:
	var row := Taxi.stop(id)
	var player := UIManager.local_player as Player
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var art := GlyphIcon.new()
	art.glyph = &"taxi"
	art.ink = TAXI_YELLOW
	art.custom_minimum_size = Vector2(0, 64)
	box.add_child(_padded(art, 0, 6, 0, 2))
	var name_l := _mono_label(String(row["name"]).to_upper(), 17, FG)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(name_l)
	var area := _mono_label(String(row.get("area", "")), 12, DIM)
	area.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(area)
	var from := player.global_position if player != null else Vector3.ZERO
	var metres := Taxi.distance_to(id, from)
	var far := "%d m away" % roundi(metres) if metres < 1000.0 else "%.1f km away" % (metres / 1000.0)
	var dist := _mono_label(far, 13, FG)
	dist.name = "TaxiDistance"
	dist.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_padded(dist, 0, 4, 0, 0))
	var chip_row := CenterContainer.new()
	var chip := _make_fare_chip(22)
	chip_row.add_child(chip)
	_taxi_fares[id] = chip.get_child(0)
	box.add_child(_padded(chip_row, 0, 4, 0, 4))
	_tick_taxi_fares()
	var why := Taxi.blocker(id, player)
	if not why.is_empty():
		var busy := _mono_label(why, 13, DIM)
		busy.name = "TaxiBlocker"
		busy.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		busy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(_padded(busy, 4, 8, 4, 4))
	else:
		var call := _make_text_button("CALL CAB")
		call.name = "TaxiCall"
		call.custom_minimum_size = Vector2(0, 54)
		call.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		call.pressed.connect(_on_taxi_call)
		box.add_child(call)
	return box


func _make_taxi_calling() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 48)
	box.add_child(gap)
	var line := _mono_label("Calling a cab...", 18, FG)
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(line)
	var dest := _mono_label(String(Taxi.stop(_taxi_stop).get("name", "")), 13, DIM)
	dest.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(dest)
	var dots := _mono_label("·  ·  ·", 16, DIM)
	dots.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(dots)
	return box


func _on_taxi_stop_pressed(id: StringName) -> void:
	if _taxi_mode == &"calling":
		return
	_taxi_stop = id
	_taxi_mode = &"detail"
	_refresh_taxi()


func _on_taxi_call() -> void:
	if _taxi_mode == &"calling" or _taxi_stop == &"":
		return
	_taxi_mode = &"calling"
	_taxi_call_left = TAXI_DIAL_SECONDS
	Sfx.play_ui(&"phone_dial", -6.0)
	_refresh_taxi()


## The dispatcher picks up: ask for the ride (the server re-checks the fare).
## On success the ride closes the phone and fades the screen.
func _commit_taxi_call() -> void:
	var id := _taxi_stop
	_taxi_call_left = 0.0
	_taxi_mode = &"list"
	_taxi_stop = &""
	if id != &"":
		Taxi.request_ride(id)
	if is_open and _page == &"taxi":
		_refresh_taxi()


func _on_jobs_changed() -> void:
	if _page == &"jobs" and _jobs_mode != &"calling" and _jobs_mode != &"crew":
		_refresh_jobs()


## "<Shop> Calling..." with ANSWER / HANG UP. After answering, the
## shopkeeper's warning sits here until RMB.
func _build_incoming(root: Control) -> void:
	_incoming = VBoxContainer.new()
	_incoming.name = "Incoming"
	_incoming.visible = false
	_incoming.add_theme_constant_override("separation", 10)
	root.add_child(_incoming)
	_fill_parent(_incoming)
	_incoming.add_child(_make_status_bar(true))

	var cap := _mono_label("INCOMING CALL", FONT_STATUS, DIM)
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_incoming.add_child(_padded(cap, 8, 30, 8, 0))
	_incoming_name = _mono_label("", 28, FG)
	_incoming_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_incoming_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_incoming.add_child(_padded(_incoming_name, 10, 6, 10, 0))
	_incoming_status = _mono_label("Calling...", 18, DIM)
	_incoming_status.translation_context = &"phone call"
	_incoming_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_incoming.add_child(_padded(_incoming_status, 10, 0, 10, 0))
	_incoming_body = _mono_label("", 15, FG)
	_incoming_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_incoming_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_incoming_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# A click on the words finishes the line, like dialogue.
	_incoming_body.mouse_filter = Control.MOUSE_FILTER_STOP
	_incoming_body.gui_input.connect(_on_call_body_input)
	_incoming.add_child(_padded(_incoming_body, 14, 8, 14, 0))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_answer_button = _make_text_button("ANSWER")
	_answer_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_answer_button.pressed.connect(_on_answer)
	_hang_button = _make_text_button("HANG UP")
	_hang_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hang_button.pressed.connect(_on_hang_up)
	row.add_child(_answer_button)
	row.add_child(_hang_button)
	_incoming_buttons = _padded(row, 10, 4, 10, 4)
	_incoming.add_child(_incoming_buttons)

	var hint := HBoxContainer.new()
	hint.alignment = BoxContainer.ALIGNMENT_CENTER
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.add_child(InputHints.make_chip("RMB", "Back", UIThemeClassic.FONT_SM + 1, &"", JOY_BUTTON_B))
	_incoming_hint = _padded(hint, 8, 4, 8, 10)
	_incoming.add_child(_incoming_hint)
	# A ringing story call can only be picked up: one keycap chip instead
	# (Y on a pad, [method pad_input]).
	var pick_row := HBoxContainer.new()
	pick_row.alignment = BoxContainer.ALIGNMENT_CENTER
	pick_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pick_row.add_child(InputHints.make_chip("LMB", "Pick up",  # MSGCTXT: phone call
		UIThemeClassic.FONT_SM + 1, &"phone call", PAD_ANSWER))
	_pickup_hint = _padded(pick_row, 8, 4, 8, 10)
	_pickup_hint.visible = false
	_incoming.add_child(_pickup_hint)


func _on_incoming_call(shop: StringName, kind: StringName) -> void:
	if not _can_ring():
		return
	# A keeper calling for help is a world event: the crew sees it in the log.
	if kind == &"retake" or kind == &"steal":
		UIManager.world_event("%s is calling: Harbour Boys on the way." % Turf.shop_name(shop))
	_ring_story = &""
	_ring_shop = shop
	_ring_kind = kind
	_start_ring(Turf.shop_name(shop), Turf.RING_SECONDS)


## A story call ([QuestDialogue] `CALLS`): the same page with PICK UP only.
## It rings until somebody in the crew answers.
func _on_story_call(call_id: StringName) -> void:
	var data := QuestDialogue.call_data(call_id)
	if data.is_empty() or not _can_ring():
		return
	_ring_story = call_id
	_ring_shop = &""
	_ring_kind = &""
	_start_ring(String(data.get("caller", "Unknown")), INF)


## Somebody else picked the story call up: stop ringing here.
func _on_story_call_check() -> void:
	if _ring_story == &"" or _ring_left <= 0.0 or QuestLog.ringing_call() == _ring_story:
		return
	_ring_story = &""
	_ring_left = 0.0
	_show_pickup_hint(false)
	_end_ring()


func _show_pickup_hint(story: bool) -> void:
	if _incoming_hint != null:
		_incoming_hint.visible = not story
	if _pickup_hint != null:
		_pickup_hint.visible = story


func _start_ring(caller: String, seconds: float) -> void:
	_ring_left = seconds
	_ring_beep = 0.0
	_incoming_name.text = caller
	_incoming_status.text = "Calling..."
	_incoming_body.text = ""
	_call_type.start("")
	_incoming_buttons.visible = true
	_answer_button.text = "PICK UP" if _ring_story != &"" else "ANSWER"
	_hang_button.visible = _ring_story == &""
	_show_pickup_hint(_ring_story != &"")
	_ring_pad_focus = true
	set_process(true)
	if is_open:
		_set_page(&"incoming")
	elif UIManager.gameplay_active and not UIManager.has_blocking_window():
		UIManager.open(&"phone")
		_ring_opened = true
	else:
		UIManager.toast("%s is calling. Grab your phone." % caller,
			UIManager.ToastKind.INFO, 3.0)


func _tick_ring(delta: float) -> void:
	_ring_left -= delta
	_ring_beep -= delta
	if _ring_beep <= 0.0:
		_ring_beep = 1.6
		Sfx.play_ui(&"phone_ring", -8.0)
	if _ring_left > 0.0:
		return
	_ring_left = 0.0
	UIManager.toast("Missed call from %s." % Turf.shop_name(_ring_shop),
		UIManager.ToastKind.INFO, 2.6)
	_end_ring()


func _on_answer() -> void:
	if _ring_left <= 0.0:
		return
	_ring_left = 0.0
	_incoming_status.text = "Connected"  # MSGCTXT: phone call
	var words := ""
	if _ring_story != &"":
		words = QuestLog.answer_call(_ring_story)
		_ring_story = &""
		_show_pickup_hint(false)
	else:
		words = Turf.answer_call(_ring_shop, _ring_kind)
	_call_type.start(words)
	_incoming_body.text = ""
	_incoming_buttons.visible = false
	set_process(true)


## Types the caller's words out while the call page is up.
func _tick_call_text(delta: float) -> void:
	if _call_type.is_done() or _incoming_body == null:
		return
	_incoming_body.text = _call_type.tick(delta)


func _on_call_body_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT \
			and not _call_type.is_done():
		_call_type.skip()
		_incoming_body.text = _call_type.full_text
		_incoming_body.accept_event()


func _on_hang_up() -> void:
	_ring_left = 0.0
	_end_ring()


func _end_ring() -> void:
	if not is_open or _page != &"incoming":
		return
	if _ring_opened:
		close()
	else:
		_show_home()


func _refresh_messages() -> void:
	_fill_messages()
	_sync_jars_hint()


func _fill_messages() -> void:
	if _messages_list == null:
		return
	_keep_pad_row(_messages_list)
	for child: Node in _messages_list.get_children():
		_messages_list.remove_child(child)
		child.queue_free()
	_messages_status.text = _messages_status_text()
	if _messages_mode == &"calling":
		_messages_list.add_child(_make_calling_card())
		return
	if WeedDeals == null or not WeedDeals.unlocked():
		return
	if WeedDeals.has_deal():
		var note := _mono_label("Follow the yellow mark.", 12, DIM)
		note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_messages_list.add_child(note)
		return
	if _messages_mode == &"dossier" and WeedClients.has_client(_messages_client):
		_messages_list.add_child(_make_dossier(_messages_client))
		return
	_messages_mode = &"list"
	for row: Dictionary in WeedDeals.client_rows():
		_messages_list.add_child(_make_client_row(row))


func _messages_status_text() -> String:
	if _messages_mode == &"calling":
		return ""
	if WeedDeals == null or not WeedDeals.unlocked():
		return "No contacts saved."
	if WeedDeals.has_deal():
		var jars := WeedDeals.deal_jars()
		return Loc.plural("Bring %d jar to %s. %dh left.", "Bring %d jars to %s. %dh left.", jars) % [
			jars, WeedClients.display_name(WeedDeals.deal_client()),
			ceili(WeedDeals.hours_left())]
	if _messages_mode == &"dossier":
		return "File."
	return "Pick a contact."


## Rebuild on state changes; the countdown ticks on its own in _process.
func _on_deals_changed() -> void:
	if _page == &"messages" and _messages_mode != &"calling":
		_refresh_messages()
	_sync_locked_apps()


func _make_client_row(row: Dictionary) -> Control:
	var id := StringName(row.get("id", &""))
	var btn := _make_text_button(WeedClients.full_name(id))
	btn.name = "Client_%s" % String(id)
	btn.custom_minimum_size = Vector2(0, 54)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.add_theme_font_size_override("font_size", 18)
	btn.pressed.connect(_on_client_pressed.bind(id))
	return btn


func _make_dossier(id: StringName) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var name_l := _mono_label(WeedClients.full_name(id).to_upper(), 16, FG)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(name_l)

	var rule := ColorRect.new()
	rule.color = OUTLINE
	rule.custom_minimum_size = Vector2(0, 1)
	box.add_child(rule)

	box.add_child(_make_id_line("Given name", WeedClients.display_name(id)))
	box.add_child(_make_id_line("Surname", WeedClients.surname(id)))
	var born := WeedClients.born_year(id)
	box.add_child(_make_id_line("Year of birth", str(born) if born > 0 else "—"))
	box.add_child(_make_id_line("Occupation", WeedClients.job(id)))
	box.add_child(_make_id_line("Address", WeedClients.address(id)))

	_deal_price = _mono_label("", 22, FG)
	_deal_price.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_padded(_deal_price, 0, 8, 0, 0))
	_deal_per = _mono_label("", 11, DIM)
	_deal_per.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_deal_per)

	_jar_count = null
	if _local_jars() > 0:
		box.add_child(_make_deal_row())
	else:
		var empty := _mono_label("There is nothing to sell", 14, DIM)
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(_padded(empty, 4, 8, 4, 4))
	if not _messages_error.is_empty():
		var err := _mono_label(_messages_error, 13, Color(0.92, 0.55, 0.42))
		err.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		err.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(err)
	_refresh_jar_picker()
	return box


## [-] count/cap [+] beside DEAL: the jars this meet is for. Left / right
## (arrows, D-pad) step it too ([method _input]).
func _make_deal_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_jar_minus = _make_step_button("-", -1)
	_jar_plus = _make_step_button("+", 1)

	var count := HBoxContainer.new()
	count.alignment = BoxContainer.ALIGNMENT_CENTER
	count.add_theme_constant_override("separation", 1)
	count.custom_minimum_size = Vector2(50, 0)
	count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_jar_count = _mono_label("1", 24, FG)
	_jar_count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_jar_count.size_flags_vertical = Control.SIZE_FILL
	_jar_cap = _mono_label("", 13, DIM)
	_jar_cap.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_jar_cap.size_flags_vertical = Control.SIZE_FILL
	_jar_cap.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_jar_count.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	count.add_child(_jar_count)
	count.add_child(_jar_cap)

	# On a pad focus sits on DEAL and left / right step the count there; the
	# [-] / [+] keys are for the mouse.
	var deal := PadStepButton.new()
	deal.name = "Deal"
	deal.on_step = _pad_step_jars
	_style_text_button(deal, "DEAL")
	_jar_deal = deal
	_jar_minus.set_meta(PadNav.SKIP_META, true)
	_jar_plus.set_meta(PadNav.SKIP_META, true)
	deal.custom_minimum_size = Vector2(0, 54)
	deal.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	deal.pressed.connect(_on_deal_pressed)
	row.add_child(_jar_minus)
	row.add_child(count)
	row.add_child(_jar_plus)
	row.add_child(deal)
	return row


## A square [-] / [+] in the phone's button look; dimmed at the end of the range.
func _make_step_button(text: String, step: int) -> Button:
	var btn := _make_text_button(text)
	btn.custom_minimum_size = Vector2(46, 54)
	var off := _phone_box(BG, Color(OUTLINE, 0.25))
	btn.add_theme_stylebox_override("disabled", off)
	btn.add_theme_color_override("font_disabled_color", Color(DIM, 0.6))
	btn.pressed.connect(step_jars.bind(step))
	return btn


## Steps the dossier's jar count by [param step], held to 1 .. the buyer's
## cap. False when it is already at that end (or no picker is up).
func step_jars(step: int) -> bool:
	if _messages_mode != &"dossier" or not WeedClients.has_client(_messages_client) \
			or WeedDeals == null:
		return false
	var next := WeedDeals.clamp_jars(_messages_client, _messages_jars + step)
	if next == _messages_jars:
		return false
	_messages_jars = next
	_messages_error = ""
	_refresh_jar_picker()
	return true


## The picker's count, cap and end states, and the price line (one jar: its
## price "per jar"; more: the total over "3 x $650").
func _refresh_jar_picker() -> void:
	if WeedDeals == null or not WeedClients.has_client(_messages_client):
		return
	var id := _messages_client
	_messages_jars = WeedDeals.clamp_jars(id, _messages_jars)
	var cap := WeedDeals.jar_cap(id)
	var each := WeedDeals.price_of(id)
	if is_instance_valid(_deal_price):
		_deal_price.text = GameState.format_money(each * _messages_jars)
	if is_instance_valid(_deal_per):
		var per := "per jar"
		if _messages_jars > 1:
			per = "%d x %s" % [_messages_jars, GameState.format_money(each)]  # NO_TRANSLATE
		_deal_per.text = per
	if not is_instance_valid(_jar_count):
		return
	_jar_count.text = str(_messages_jars)
	_jar_cap.text = "/%d" % cap
	_jar_minus.disabled = _messages_jars <= 1
	_jar_plus.disabled = _messages_jars >= cap
	for btn: Button in [_jar_minus, _jar_plus]:
		if btn.disabled:
			_apply_btn_look(btn, false)


func _make_id_line(key: String, value: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var k := _mono_label(key, 12, DIM)
	row.add_child(k)
	var v := _mono_label(value if value != "" else "—", 13, FG)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.autowrap_mode = TextServer.AUTOWRAP_OFF
	v.clip_text = true
	# Room inside the clip for the bold glyphs' last pixels (right-aligned
	# text otherwise loses them at the screen edge).
	var inset := StyleBoxEmpty.new()
	inset.content_margin_right = 3
	v.add_theme_stylebox_override("normal", inset)
	row.add_child(v)
	return row


func _make_calling_card() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 48)
	box.add_child(gap)
	var line := _mono_label("Calling %s" % WeedClients.display_name(_messages_client), 18, FG)
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(line)
	var dots := _mono_label("·  ·  ·", 16, DIM)
	dots.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(dots)
	return box


func _on_client_pressed(id: StringName) -> void:
	if WeedDeals == null or WeedDeals.has_deal() or _messages_mode == &"calling":
		return
	_messages_client = id
	_messages_mode = &"dossier"
	_messages_error = ""
	_messages_jars = 1
	_refresh_messages()


## Arrows / D-pad left and right step the dossier's jar count (A / D walk:
## the phone lets you move).
func _input(event: InputEvent) -> void:
	if not is_open or _page != &"messages" or _messages_mode != &"dossier" \
			or not is_instance_valid(_jar_count):
		return
	var step := 0
	if event.is_action_pressed(&"ui_left", true):
		step = -1
	elif event.is_action_pressed(&"ui_right", true):
		step = 1
	if step == 0:
		return
	if step_jars(step):
		Sfx.play_ui(&"ui_phone_click", -12.0)
	get_viewport().set_input_as_handled()


## Pad left / right on DEAL: the count steps and its [-] / [+] key flashes.
func _pad_step_jars(dir: int) -> void:
	if not step_jars(dir):
		return
	Sfx.play_ui(&"ui_phone_click", -12.0)
	var key := _jar_plus if dir > 0 else _jar_minus
	if not is_instance_valid(key):
		return
	_apply_btn_look(key, true)
	key.create_tween().tween_callback(func() -> void:
		if is_instance_valid(key):
			_apply_btn_look(key, false)).set_delay(0.12)


func _on_deal_pressed() -> void:
	if WeedDeals == null or WeedDeals.has_deal() or _messages_mode == &"calling":
		return
	var have := _local_jars()
	if have < _messages_jars:
		_messages_error = _short_text(have)
		_refresh_messages()
		return
	_messages_error = ""
	_messages_mode = &"calling"
	_call_left = 2.0
	_refresh_messages()


## Full jars in the local player's bag.
func _local_jars() -> int:
	var player := UIManager.local_player as Player
	if player == null or player.inventory == null or WeedDeals == null:
		return 0
	return player.inventory.count_of(WeedDeals.JAR_ITEM)


## Fewer jars than picked: the same refusal as an empty bag, with the count.
func _short_text(have: int) -> String:
	if have <= 0:
		return "There is nothing to sell"
	return Loc.plural("You have %d jar", "You have %d jars", have) % have


func _commit_call() -> void:
	var id := _messages_client
	var jars := _messages_jars
	_call_left = 0.0
	_messages_mode = &"list"
	_messages_client = &""
	_messages_jars = 1
	if id == &"" or WeedDeals == null or WeedDeals.has_deal():
		return
	var have := _local_jars()
	if have < jars:
		UIManager.toast(_short_text(have), UIManager.ToastKind.WARN, 2.0)
		return
	WeedDeals.request_schedule(id, jars)


func _finish_call() -> void:
	_commit_call()
	close()


func _nudge_ipod_volume(delta: float) -> void:
	if GameConfig == null:
		return
	GameConfig.music_volume = GameConfig.music_volume + delta
	GameConfig.save_settings()


func _refresh_ipod(_a: Variant = null) -> void:
	if _ipod_title == null:
		return
	_ipod_title.text = Music.current_title() if Music != null else "No tracks"
	if Music == null or Music.track_count() <= 0:
		_ipod_status.text = "No tracks"
	elif Music.is_playing():
		_ipod_status.text = "Now playing"
	elif Music.is_paused():
		_ipod_status.text = "Paused"
	else:
		_ipod_status.text = "Stopped"
	var empty := Music == null or Music.track_count() <= 0
	if _ipod_play != null:
		_ipod_play.disabled = empty or Music.is_playing()
	if _ipod_pause != null:
		_ipod_pause.disabled = Music == null or not Music.is_playing()
	if _ipod_prev != null:
		_ipod_prev.disabled = empty
	if _ipod_next != null:
		_ipod_next.disabled = empty
	if _ipod_vol != null and GameConfig != null:
		_ipod_vol.text = "VOL  %d%%" % roundi(GameConfig.music_volume * 100.0)


## Square app icon: black box with a thick white edge and a big drawn glyph,
## white on hover with the glyph in black. Its name goes to the bottom label.
func _make_app_icon(app: Dictionary) -> Button:
	var id := app["id"] as StringName
	var label := String(app["label"])
	var btn := AppIcon.new()
	btn.name = "App_" + String(id)
	btn.glyph = StringName(app.get("glyph", id))
	if app.get("texture") is Texture2D:
		btn.picture = app["texture"]
	btn.tooltip_text = ""
	btn.custom_minimum_size = Vector2(APP_ICON, APP_ICON)
	btn.focus_mode = Control.FOCUS_NONE
	btn.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	btn.set_meta(&"label", label)
	btn.mouse_entered.connect(func() -> void:
		_app_name.text = label.to_upper()
		UITheme.fit_text(_app_name, FIT_MIN_SCALE)
		Sfx.play_ui(&"ui_phone_hover", -16.0))
	btn.mouse_exited.connect(func() -> void:
		if _app_name.text == label.to_upper():
			_app_name.text = MENU_IDLE
			UITheme.fit_text(_app_name, FIT_MIN_SCALE))
	btn.pressed.connect(_on_phone_btn_click)
	btn.pressed.connect(_on_app_pressed.bind(id))
	return btn


func app_label() -> String:
	return _app_name.text if _app_name != null else ""


func _icon_for(id: StringName, label: String, custom: Variant = null) -> Texture2D:
	if custom is Texture2D:
		return custom
	if custom is String and not String(custom).is_empty():
		var loaded := load(String(custom)) as Texture2D
		if loaded != null:
			return loaded
	if _icon_cache.has(id):
		return _icon_cache[id]
	var tex := _draw_placeholder_icon(id, label)
	_icon_cache[id] = tex
	return tex


func _draw_placeholder_icon(id: StringName, _label: String) -> Texture2D:
	var n := ICON_SIZE
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var ink := Color.WHITE
	for x in n:
		img.set_pixel(x, 0, ink)
		img.set_pixel(x, n - 1, ink)
	for y in n:
		img.set_pixel(0, y, ink)
		img.set_pixel(n - 1, y, ink)
	match id:
		&"bank":
			_icon_rect(img, 12, 6, 4, 16, ink)
			_icon_rect(img, 8, 6, 12, 3, ink)
			_icon_rect(img, 8, 13, 12, 3, ink)
			_icon_rect(img, 8, 19, 12, 3, ink)
		&"quests":
			_icon_rect(img, 7, 5, 3, 18, ink)
			_icon_rect(img, 10, 6, 11, 8, ink)
		&"skills":
			_icon_rect(img, 12, 5, 4, 4, ink)
			_icon_rect(img, 6, 12, 16, 4, ink)
			_icon_rect(img, 12, 19, 4, 4, ink)
		&"map":
			_icon_rect(img, 6, 6, 16, 16, ink)
			_icon_rect(img, 12, 9, 4, 10, Color.BLACK)
			_icon_rect(img, 9, 12, 10, 4, Color.BLACK)
		&"jobs":
			_icon_rect(img, 5, 10, 18, 12, ink)
			_icon_rect(img, 10, 6, 8, 5, ink)
			_icon_rect(img, 12, 8, 4, 2, Color.BLACK)
			_icon_rect(img, 5, 14, 18, 2, Color.BLACK)
		&"messages":
			_icon_rect(img, 5, 7, 18, 12, ink)
			_icon_rect(img, 7, 9, 14, 8, Color.BLACK)
			_icon_rect(img, 8, 19, 4, 4, ink)
		&"menu":
			_icon_rect(img, 6, 8, 16, 3, ink)
			_icon_rect(img, 6, 13, 16, 3, ink)
			_icon_rect(img, 6, 18, 16, 3, ink)
		_:
			_icon_rect(img, 7, 7, 14, 14, ink)
	return ImageTexture.create_from_image(img)


func _icon_rect(img: Image, x: int, y: int, w: int, h: int, color: Color) -> void:
	var max_x := mini(x + w, img.get_width())
	var max_y := mini(y + h, img.get_height())
	for py in range(maxi(y, 0), max_y):
		for px in range(maxi(x, 0), max_x):
			img.set_pixel(px, py, color)


func _make_text_button(text: String) -> Button:
	return _style_text_button(Button.new(), text)


## The phone's button look and sounds on [param btn] (a [PadStepButton] too).
func _style_text_button(btn: Button, text: String) -> Button:
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	btn.flat = false
	btn.add_theme_font_override("font", UIThemeLegacy.font_title())
	btn.add_theme_font_size_override("font_size", FONT_APP)
	_apply_btn_look(btn, false)
	btn.mouse_entered.connect(_on_phone_btn_hover.bind(btn, true))
	btn.mouse_exited.connect(_on_phone_btn_hover.bind(btn, false))
	btn.pressed.connect(_on_phone_btn_click)
	return btn


func _on_phone_btn_hover(btn: Button, on: bool) -> void:
	_apply_btn_look(btn, on)
	if on and not btn.disabled:
		Sfx.play_ui(&"ui_phone_hover", -16.0)


func _on_phone_btn_click() -> void:
	Sfx.play_ui(&"ui_phone_click", -12.0)


func _apply_btn_look(btn: Button, hovered: bool) -> void:
	if hovered:
		btn.add_theme_color_override("font_color", Color.BLACK)
		btn.add_theme_color_override("font_hover_color", Color.BLACK)
		btn.add_theme_color_override("font_pressed_color", Color.BLACK)
		btn.add_theme_color_override("font_hover_pressed_color", Color.BLACK)
		btn.add_theme_color_override("font_focus_color", Color.BLACK)
		btn.add_theme_color_override("icon_normal_color", Color.BLACK)
		btn.add_theme_color_override("icon_hover_color", Color.BLACK)
		btn.add_theme_color_override("icon_pressed_color", Color.BLACK)
		var white := _phone_box(Color.WHITE, Color.WHITE)
		btn.add_theme_stylebox_override("normal", white)
		btn.add_theme_stylebox_override("hover", white)
		btn.add_theme_stylebox_override("pressed", white)
		btn.add_theme_stylebox_override("focus", white)
	else:
		btn.add_theme_color_override("font_color", FG)
		btn.add_theme_color_override("font_hover_color", Color.BLACK)
		btn.add_theme_color_override("font_pressed_color", Color.BLACK)
		btn.add_theme_color_override("font_hover_pressed_color", Color.BLACK)
		btn.add_theme_color_override("font_focus_color", FG)
		btn.add_theme_color_override("icon_normal_color", FG)
		btn.add_theme_color_override("icon_hover_color", Color.BLACK)
		btn.add_theme_color_override("icon_pressed_color", Color.BLACK)
		var rest := _phone_box(BG, OUTLINE)
		var hot := _phone_box(Color.WHITE, Color.WHITE)
		btn.add_theme_stylebox_override("normal", rest)
		btn.add_theme_stylebox_override("hover", hot)
		btn.add_theme_stylebox_override("pressed", hot)
		btn.add_theme_stylebox_override("focus", rest)


func _phone_box(fill: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_border_width_all(BTN_BORDER)
	sb.border_color = border
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	return sb


func _style_scroll(scroll: ScrollContainer) -> void:
	var bar := scroll.get_v_scroll_bar()
	if bar == null:
		return
	bar.custom_minimum_size.x = 4
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1.0, 1.0, 1.0, 0.08)
	track.set_corner_radius_all(0)
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(1.0, 1.0, 1.0, 0.55)
	grab.set_corner_radius_all(0)
	var grab_lit := StyleBoxFlat.new()
	grab_lit.bg_color = Color(1.0, 1.0, 1.0, 0.85)
	grab_lit.set_corner_radius_all(0)
	bar.add_theme_stylebox_override("scroll", track)
	bar.add_theme_stylebox_override("grabber", grab)
	bar.add_theme_stylebox_override("grabber_highlight", grab_lit)
	bar.add_theme_stylebox_override("grabber_pressed", grab_lit)


func _make_signal_bars() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.size_flags_vertical = Control.SIZE_SHRINK_END
	row.custom_minimum_size = Vector2(16, 18)
	for height: int in [6, 11, 17]:
		var bar := ColorRect.new()
		bar.color = FG
		bar.custom_minimum_size = Vector2(4, height)
		bar.size_flags_vertical = Control.SIZE_SHRINK_END
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(bar)
	return row


func _refresh_status() -> void:
	var time := GameState.clock_string() if GameState != null else "00:00"
	if _home_clock != null:
		_home_clock.text = time
	for clock: Label in _clock_labels:
		clock.text = time
	var player := UIManager.local_player as Player
	var name := ""
	if player != null:
		name = player.display_name.strip_edges()
	if name == "":
		name = "Tenant"
	for label: Label in _name_labels:
		label.text = name


## Every phone label is bold so the small screen reads easily.
func _mono_label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", UIThemeLegacy.font_title())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


## RMB Back as a keycap chip ([method InputHints.make_chip]), centred; with
## [param bottom] it sits at the foot of the space the page leaves.
func _back_hint(bottom: bool = false) -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var chip := InputHints.make_chip("RMB", "Back", UIThemeClassic.FONT_SM + 1, &"", JOY_BUTTON_B)
	chip.size_flags_vertical = Control.SIZE_SHRINK_END if bottom else Control.SIZE_SHRINK_CENTER
	row.add_child(chip)
	return row


func _fill_parent(c: Control) -> void:
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.offset_left = 0
	c.offset_top = 0
	c.offset_right = 0
	c.offset_bottom = 0


func _padded(child: Control, left: int, top: int, right: int, bottom: int) -> MarginContainer:
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", left)
	pad.add_theme_constant_override("margin_top", top)
	pad.add_theme_constant_override("margin_right", right)
	pad.add_theme_constant_override("margin_bottom", bottom)
	pad.add_child(child)
	return pad


func _show_home() -> void:
	_set_page(&"home")


func _show_menu() -> void:
	_set_page(&"menu")


func _show_bank() -> void:
	_refresh_bank()
	_set_page(&"bank")


func _show_ipod() -> void:
	_refresh_ipod()
	_set_page(&"ipod")


func _show_messages() -> void:
	if _messages_mode != &"calling":
		_messages_mode = &"list"
		_messages_client = &""
		_messages_error = ""
	_refresh_messages()
	_set_page(&"messages")


func _set_page(id: StringName) -> void:
	_page = id
	if _home != null:
		_home.visible = id == &"home"
	if _menu != null:
		_menu.visible = id == &"menu"
		if id == &"menu":
			_refresh_rent()
	if _bank != null:
		_bank.visible = id == &"bank"
	if _ipod != null:
		_ipod.visible = id == &"ipod"
	if _jobs != null:
		_jobs.visible = id == &"jobs"
	if _taxi != null:
		_taxi.visible = id == &"taxi"
	if _messages != null:
		_messages.visible = id == &"messages"
	if _incoming != null:
		_incoming.visible = id == &"incoming"
	if _home_paint != null:
		_home_paint.visible = id == &"home"
	_show_mod_page(id)
	if id == &"menu":
		if _app_name != null:
			_app_name.text = MENU_IDLE
		_sync_locked_apps()
		_play_menu_intro()
	else:
		_reset_menu_buttons()
	_fit_left = 0.0
	_sync_jars_hint()
	_sync_focus()


## Inside an app the phone comes up close and centred so the whole screen
## reads; the home screen and the app grid stay in the hand.
func _sync_focus() -> void:
	var player := UIManager.local_player as Player
	if player == null or player.phone == null:
		return
	player.phone.set_focused(is_open and _page != &"home" and _page != &"menu")


## Messages only appears once Bones has handed the book over.
func _sync_locked_apps() -> void:
	if _messages_button == null:
		return
	_messages_button.visible = WeedDeals != null and WeedDeals.unlocked()


func _play_screen_intro() -> void:
	if _screen_fx == null:
		return
	_screen_fx.pivot_offset = Vector2(SCREEN_SIZE) * 0.5
	_kill_screen_tween()
	if not Juicy.enabled():
		_reset_screen_fx()
		return
	_screen_fx.scale = Vector2(0.72, 0.72)
	_screen_fx.modulate.a = 0.0
	_screen_tween = _screen_fx.create_tween()
	_screen_tween.set_parallel(true)
	_screen_tween.tween_property(_screen_fx, ^"modulate:a", 1.0, 0.24)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_screen_tween.tween_property(_screen_fx, ^"scale", Vector2.ONE, 0.38)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _reset_screen_fx() -> void:
	if _screen_fx == null:
		return
	_screen_fx.scale = Vector2.ONE
	_screen_fx.modulate.a = 1.0


func _kill_screen_tween() -> void:
	if _screen_tween != null and _screen_tween.is_valid():
		_screen_tween.kill()
	_screen_tween = null


func _play_menu_intro() -> void:
	_kill_menu_tweens()
	if _app_buttons.is_empty():
		return
	if not Juicy.enabled():
		_reset_menu_buttons()
		return
	for i in _app_buttons.size():
		var btn := _app_buttons[i]
		if btn == null:
			continue
		btn.modulate.a = 0.0
		var t := btn.create_tween()
		t.tween_interval(0.05 * float(i + 1))
		t.tween_property(btn, ^"modulate:a", 1.0, 0.18)
		_menu_tweens.append(t)


func _reset_menu_buttons() -> void:
	_kill_menu_tweens()
	for btn: Button in _app_buttons:
		if btn != null:
			btn.modulate.a = 1.0


func _kill_menu_tweens() -> void:
	for t: Tween in _menu_tweens:
		if t != null and t.is_valid():
			t.kill()
	_menu_tweens.clear()


func current_page() -> StringName:
	return _page


## Every one-line Label and Button on the page shown now steps its font down
## (then ends in "…") until its translated text fits the width the layout
## gives it ([method UITheme.fit_text]), so a long language never pushes the
## page past the screen. Runs every [constant FIT_EVERY] s while the phone is
## up (cheap when nothing changed) and right after a page change.
func _fit_page() -> void:
	var page := _page_root()
	if page == null:
		return
	for node: Node in page.find_children("*", "", true, false):
		var c := node as Control
		if c == null or not (c is Label or c is Button) or not c.is_visible_in_tree():
			continue
		if int(c.get(&"autowrap_mode")) != TextServer.AUTOWRAP_OFF or String(c.get(&"text")).is_empty():
			continue
		if _width_given(c, page):
			# A line fitted the first time stops sizing the layout: fit it
			# again next frame, at the width the layout then gives it.
			if not c.has_meta(UITheme.FIT_META):
				_fit_left = 0.0
			UITheme.fit_text(c, FIT_MIN_SCALE)


## True when [param c]'s width comes from its parents down from [param page]
## (filled or expanded all the way), not from its own text: only those can
## shrink their text to fit; a chip or a clock sized by its text can't.
func _width_given(c: Control, page: Control) -> bool:
	var node := c
	while node != page:
		var parent := node.get_parent() as Control
		if parent == null:
			return false
		var flags := node.size_flags_horizontal
		if parent is HBoxContainer or parent is FlowContainer:
			if flags & Control.SIZE_EXPAND == 0:
				return false
		elif parent is Container:
			if parent is CenterContainer or flags & Control.SIZE_FILL == 0:
				return false
		elif not (is_equal_approx(node.anchor_left, 0.0) and is_equal_approx(node.anchor_right, 1.0)):
			return false
		node = parent
	return true


## The page shown now (home, menu, an app or the call screen).
func _page_root() -> Control:
	for page: Control in [_home, _menu, _bank, _ipod, _jobs, _taxi, _messages, _incoming]:
		if page != null and page.visible:
			return page
	return null


## What doesn't fit the screen on the page shown now ([method
## UITheme.text_overflows]); empty when everything does.
func text_overflows() -> PackedStringArray:
	var root := screen_view.get_node_or_null(^"Root") as Control if screen_view != null else null
	if root == null:
		return PackedStringArray()
	return UITheme.text_overflows(root, Rect2(Vector2.ZERO, Vector2(SCREEN_SIZE)))


func show_page(id: StringName) -> void:
	if _mod_app_pressed(id):
		return
	match id:
		&"menu":
			_set_page(&"menu")
		&"bank":
			_show_bank()
		&"ipod":
			_show_ipod()
		&"jobs":
			_show_jobs()
		&"taxi":
			_show_taxi()
		&"messages":
			_show_messages()
		_:
			_show_home()


func _on_app_pressed(id: StringName) -> void:
	if _mod_app_pressed(id):
		return
	if id == &"bank":
		_show_bank()
		return
	if id == &"jobs":
		_show_jobs()
		return
	if id == &"messages":
		_show_messages()
		return
	if id == &"taxi":
		_show_taxi()
		return
	UIManager.open_character_sheet(id)


func _refresh_bank(_a: Variant = null, _b: Variant = null) -> void:
	var player := UIManager.local_player as Player
	var cash := GameState.cash_count(player) if GameState != null else 0
	var bank := GameState.bank_balance() if GameState != null else 0
	var cash_s := GameState.format_money(cash) if GameState != null else str(cash)
	var bank_s := GameState.format_money(bank) if GameState != null else str(bank)
	if _bank_cash != null:
		_bank_cash.text = cash_s
	if _bank_bank != null:
		_bank_bank.text = bank_s
	if _home_cash != null:
		_home_cash.text = "CASH  %s" % cash_s
	if _home_bank != null:
		_home_bank.text = "BANK  %s" % bank_s


func _set_screen_live(live: bool) -> void:
	if screen_view == null:
		return
	if live:
		ScreenOverlay.fit_view(screen_view, SCREEN_SIZE, _screen_fill())
	screen_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if live \
		else SubViewport.UPDATE_DISABLED
	if screen_overlay != null:
		if live:
			screen_overlay.set_active(true)
		else:
			# Drawn on while the phone lowers, then off.
			screen_overlay.release()


func _on_hit_gui_input(event: InputEvent) -> void:
	if not is_open:
		return
	var mouse := event as InputEventMouse
	if mouse == null:
		return
	if mouse is InputEventMouseButton:
		var mb := mouse as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			_back_step()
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


## RMB / controller B: one page back (home closes the phone; calls in
## progress stay).
func _back_step() -> void:
	if String(_page).begins_with(MOD_PAGE_PREFIX):
		_mod_back()
		return
	if _page == &"home":
		close()
	elif _page == &"menu":
		_pad_back_to("MenuButton")
		_show_home()
	elif _page == &"incoming":
		if _ring_left > 0.0:
			if _ring_story == &"":
				_on_hang_up()
		else:
			_show_home()
	elif _page == &"messages" and _messages_mode == &"calling":
		pass
	elif _page == &"jobs" and (_jobs_mode == &"calling" or _jobs_mode == &"crew"):
		pass
	elif _page == &"taxi" and _taxi_mode == &"calling":
		pass
	elif _page == &"taxi" and _taxi_mode == &"detail":
		_pad_back_to("TaxiStop_%s" % String(_taxi_stop))
		_taxi_mode = &"list"
		_taxi_stop = &""
		_refresh_taxi()
	elif _page == &"jobs" and _jobs_mode == &"detail":
		_pad_back_to("Job_%d" % _jobs_uid)
		_jobs_mode = &"list"
		_jobs_uid = 0
		_refresh_jobs()
	elif _page == &"messages" and _messages_mode == &"dossier":
		_pad_back_to("Client_%s" % String(_messages_client))
		_messages_mode = &"list"
		_messages_client = &""
		_messages_error = ""
		_refresh_messages()
	else:
		_pad_back_to("App_%s" % String(_page))
		_set_page(&"menu")


# --------------------------------------------------------------------------
# Mod apps ([member mod_apps], [member app_overrides]; `hood.phone`)
# --------------------------------------------------------------------------

## Adds (or replaces, same id) an app at the end of the grid. [param def]:
## {id, label, glyph?, texture?: Texture2D, build?, on_open?, on_close?,
## on_back?} (see [member mod_apps]). A phone already built picks it up.
static func add_mod_app(def: Dictionary) -> bool:
	var id := String(def.get("id", ""))
	if id == "" or id.length() > 64:
		return false
	remove_app(StringName(id))
	mod_apps[id] = def
	var row := {"id": StringName(id), "label": String(def.get("label", id)), "icon": null,
		"glyph": StringName(def.get("glyph", &"phone"))}
	if def.get("texture") is Texture2D:
		row["texture"] = def["texture"]
	APPS.append(row)
	_refresh_live_phone()
	return true


## Takes an app (the game's own or a mod's) off the grid.
static func remove_app(id: StringName) -> void:
	for i in range(APPS.size() - 1, -1, -1):
		if StringName(APPS[i]["id"]) == id:
			APPS.remove_at(i)
	mod_apps.erase(String(id))
	_refresh_live_phone()


## The phone window, rebuilt for a changed app list (mods registering after
## the screen was built).
static func _refresh_live_phone() -> void:
	var phone := UIManager.find_window(&"phone") as PhoneWindow if UIManager != null else null
	if phone != null and phone._apps_box != null:
		phone.rebuild_app_grid()


## Rebuilds the app icons and the mod pages from [member APPS] / [member mod_apps].
func rebuild_app_grid() -> void:
	if _apps_box == null:
		return
	for btn: Button in _app_buttons:
		if is_instance_valid(btn):
			btn.queue_free()
	_app_buttons.clear()
	_messages_button = null
	for app: Dictionary in APPS:
		var btn := _make_app_icon(app)
		_app_buttons.append(btn)
		_apps_box.add_child(btn)
		if StringName(app["id"]) == &"messages":
			_messages_button = btn
	if _screen_fx != null:
		_build_mod_pages(_screen_fx)
	_sync_locked_apps()


## One page per mod app, under the screen root, hidden until its app opens.
## Rebuilt from scratch: a page keeps nothing between builds.
func _build_mod_pages(root: Control) -> void:
	for old: Node in root.get_children():
		if String(old.name).begins_with("ModApp_"):
			root.remove_child(old)
			old.queue_free()
	for id: String in mod_apps:
		var def: Dictionary = mod_apps[id]
		var page := VBoxContainer.new()
		page.name = "ModApp_" + id.validate_node_name()
		page.visible = false
		page.add_theme_constant_override("separation", 8)
		page.set_meta(&"mod_app", id)
		root.add_child(page)
		_fill_parent(page)
		var build: Callable = def.get("build", Callable())
		if build.is_valid():
			build.call(page, self)
		else:
			var title := _mono_label(String(def.get("label", id)).to_upper(), FONT_STATUS, DIM)
			title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			page.add_child(_padded(title, 8, 10, 8, 2))
	if String(_page).begins_with(MOD_PAGE_PREFIX):
		_show_mod_page(_page)


## The page of mod app [param id] on this screen (null when none).
func mod_page(id: String) -> Control:
	if _screen_fx == null:
		return null
	return _screen_fx.get_node_or_null(NodePath("ModApp_" + id.validate_node_name())) as Control


## An override or a mod app took the press: true.
func _mod_app_pressed(id: StringName) -> bool:
	var key := String(id)
	var override: Variant = app_overrides.get(key)
	if override is Callable and (override as Callable).is_valid():
		(override as Callable).call(self)
		return true
	if not mod_apps.has(key):
		return false
	_set_page(StringName(MOD_PAGE_PREFIX + key))
	var on_open: Variant = (mod_apps[key] as Dictionary).get("on_open")
	var page := mod_page(key)
	if on_open is Callable and (on_open as Callable).is_valid() and page != null:
		(on_open as Callable).call(page, self)
	return true


## Shows the mod page [param id] names (none for any other page); a page
## that goes away hears on_close.
func _show_mod_page(id: StringName) -> void:
	if _screen_fx == null or mod_apps.is_empty():
		return
	for key: String in mod_apps:
		var page := mod_page(key)
		if page == null:
			continue
		var show := String(id) == MOD_PAGE_PREFIX + key
		if page.visible and not show:
			var on_close: Variant = (mod_apps[key] as Dictionary).get("on_close")
			if on_close is Callable and (on_close as Callable).is_valid():
				(on_close as Callable).call(page, self)
		page.visible = show


## Back on a mod page: its on_back may keep it; else the app grid.
func _mod_back() -> void:
	var key := String(_page).trim_prefix(MOD_PAGE_PREFIX)
	var on_back: Variant = (mod_apps.get(key, {}) as Dictionary).get("on_back")
	if on_back is Callable and (on_back as Callable).is_valid() and bool((on_back as Callable).call(mod_page(key), self)):
		return
	_pad_back_to("App_%s" % key)
	_set_page(&"menu")


## Controller B with the cursor up ([method UIManager.pad_back]).
func pad_back() -> bool:
	_back_step()
	return true


## True while a call rings on the page that is up.
func is_ringing() -> bool:
	return is_open and _page == &"incoming" and _ring_left > 0.0


## A ringing call: focus starts on PICK UP / ANSWER, so A takes it too. A
## dossier starts on DEAL; back on a list, on the row the page came from.
func pad_first() -> Control:
	if is_ringing():
		return _answer_button
	if _page == &"messages" and _messages_mode == &"dossier" and is_instance_valid(_jar_deal) \
			and _jar_deal.is_visible_in_tree():
		return _jar_deal
	return _pad_return_row()


## The list row named [member _pad_return] on the page shown now, once: the
## name clears when the pad's focus is on it or the row is gone.
func _pad_return_row() -> Control:
	if _pad_return.is_empty():
		return null
	var row := _pad_return_node
	if not is_instance_valid(row) or row.is_queued_for_deletion() or not row.is_inside_tree():
		var page := _page_root()
		row = page.find_child(_pad_return, true, false) as Control if page != null else null
		_pad_return_node = row
	if row == null or not row.is_visible_in_tree() \
			or (Pad.nav != null and Pad.nav.target_control() == row):
		_pad_return = ""
		_pad_return_node = null
	return row


## A detail page's back step on a pad: focus goes back to its row [param row].
func _pad_back_to(row: String) -> void:
	if Pad.nav_active():
		_pad_return = row
		_pad_return_node = null


## Before a list is rebuilt: the row the pad's focus is on comes back
## ([method pad_first]) once the new rows are in.
func _keep_pad_row(list: Control) -> void:
	if not Pad.nav_active() or PadNav.nav_window() != self:
		return
	var at := Pad.nav.target_control()
	if at != null and at.get_parent() == list:
		_pad_return = String(at.name)
		_pad_return_node = null


## A with nothing focused (a dial ringing out) clicks nothing; A on DEAL deals
## (left / right step its count, [PadStepButton]).
func pad_press(control: Control, _key: int) -> bool:
	if control == null:
		return true
	if control == _jar_deal and is_instance_valid(_jar_deal):
		_jar_deal.pressed.emit()
		return true
	return false


## A ring puts the pad's focus on PICK UP / ANSWER once, also when the phone
## comes back up with older focus remembered ([PadNav] history).
func _focus_answer() -> void:
	if not _ring_pad_focus:
		return
	if not is_ringing():
		_ring_pad_focus = false
		return
	if not Pad.nav_active() or PadNav.nav_window() != self or not PadNav.is_target(_answer_button):
		return
	if Pad.nav.target_control() == _answer_button:
		_ring_pad_focus = false
	else:
		Pad.nav.focus(_answer_button)


## [constant PAD_ANSWER] picks a ringing call up wherever focus is (B hangs a
## shop call up through [method pad_back]).
func pad_input(event: InputEvent) -> bool:
	var button := event as InputEventJoypadButton
	if button == null or button.button_index != PAD_ANSWER or not is_ringing():
		return false
	if button.pressed:
		_on_answer()
		Sfx.play_ui(&"ui_phone_click", -12.0)
	return true


func _pick_uv(mouse: InputEventMouse) -> Vector2:
	var player := UIManager.local_player as Player
	if player == null or player.phone == null or player.camera == null:
		return Vector2(-1, -1)
	if not player.phone.is_raised():
		return Vector2(-1, -1)
	var vp_mouse := _to_game_mouse(player.camera, mouse.global_position)
	if vp_mouse.x < 0.0:
		return Vector2(-1, -1)
	return player.phone.pick_screen_uv(player.camera, vp_mouse)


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


## Square with white corner brackets (job card icons).
class JobIconFrame extends Control:
	var color := Color.WHITE
	const ARM := 10.0
	const W := 2.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(1, 1, 1, 0.06))
		for c: Vector2 in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
			var sx := 1.0 if c.x <= r.position.x else -1.0
			var sy := 1.0 if c.y <= r.position.y else -1.0
			draw_rect(Rect2(Vector2(minf(c.x, c.x + sx * ARM), minf(c.y, c.y + sy * W)), Vector2(ARM, W)), color)
			draw_rect(Rect2(Vector2(minf(c.x, c.x + sx * W), minf(c.y, c.y + sy * ARM)), Vector2(W, ARM)), color)


## One app in the phone menu's icon grid.
class AppIcon extends Button:
	var glyph: StringName = &""
	## A mod app's own picture, drawn instead of [member glyph].
	var picture: Texture2D
	var _hot := false

	func _ready() -> void:
		for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			add_theme_stylebox_override(state, StyleBoxEmpty.new())
		mouse_entered.connect(func() -> void:
			_hot = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			_hot = false
			queue_redraw())

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		var fill := Color.WHITE if _hot else PhoneWindow.BG
		var ink := PhoneWindow.BG if _hot else PhoneWindow.FG
		draw_rect(r, fill)
		if not _hot:
			var b := float(PhoneWindow.BTN_BORDER)
			draw_rect(r.grow(-b * 0.5), PhoneWindow.OUTLINE, false, b)
		if picture != null:
			draw_texture_rect(picture, r.grow(-14.0), false)
			return
		HubTile.paint_glyph(self, glyph, size * 0.5, minf(size.x, size.y) * 0.3, ink, fill)


## A phone button that takes the pad's left / right itself ([PadNav]
## [code]pad_step[/code]): DEAL steps the dossier's jar count.
class PadStepButton extends Button:
	## [code]func(dir: int) -> void[/code].
	var on_step: Callable

	func pad_step(dir: int) -> bool:
		if on_step.is_valid():
			on_step.call(dir)
		return true


## A drawn glyph ([method HubTile.paint_glyph]) in [member ink].
class GlyphIcon extends Control:
	var glyph: StringName = &""
	var ink := PhoneWindow.FG

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var back := Color.WHITE if ink == Color.BLACK else PhoneWindow.BG
		HubTile.paint_glyph(self, glyph, size * 0.5, minf(size.x, size.y) * 0.46, ink, back)
