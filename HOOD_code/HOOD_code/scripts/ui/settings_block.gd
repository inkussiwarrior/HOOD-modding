extends VBoxContainer

## Shared settings used by pause and the title screen. GAMEPLAY / AUDIO /
## VIDEO / UI / KEYBINDS / MODS live in tabs so the same window can host remaps.
## MODS: "Ask before turning on mods that run code"
## ([member GameConfig.mods_ask_code]; the Mods window's consent prompt).
## UI holds the look of the interface: UI animations, the planner colour and
## Crosshair ([member GameConfig.show_crosshair]).
## GAMEPLAY opens with Language: every shipped language in its own name
## ([constant Loc.NATIVE_NAMES], never translated), applied at once. Then
## Difficulty, in a session only: the session's level
## ([member GameState.difficulty]), picked by the host or a solo player
## ([method GameState.server_set_difficulty]), lit but locked for a client.
## Off-session it hides: a new save's level is picked on HOST SESSION and the
## NEW SAVE prompt.
## VIDEO's Pedestrian density (LOW / MEDIUM / HIGH, [member
## GameConfig.ped_density]) is the player's own saved pick; it sets the crowd
## when they host or play solo. A client can still change it (for their next
## hosted game); the note under its description says the session uses the
## host's.
## KEYBINDS opens with the controller settings (look sensitivity, invert Y,
## vibration), then one row per action with a KEYBOARD and a CONTROLLER bind.

@onready var tabs: TabContainer = %Tabs
@onready var language_option: OptionButton = %LanguageOption
@onready var pixel_slider: HSlider = %PixelSlider
@onready var pixel_value: Label = %PixelValue
@onready var dither_check: CheckBox = %DitherCheck
@onready var juice_check: CheckBox = %JuiceCheck
@onready var crosshair_check: CheckBox = %CrosshairCheck
@onready var invert_check: CheckBox = %InvertCheck
@onready var crouch_toggle_check: CheckBox = %CrouchToggleCheck
@onready var sprint_toggle_check: CheckBox = %SprintToggleCheck
@onready var inventory_storage_check: CheckBox = %InventoryStorageCheck
@onready var dismember_check: CheckBox = %DismemberCheck
@onready var debug_tools_check: CheckBox = %DebugToolsCheck
@onready var mods_ask_check: CheckBox = %ModsAskCheck
@onready var fullscreen_check: CheckBox = %FullscreenCheck
@onready var fps_option: OptionButton = %FpsOption
@onready var vsync_check: CheckBox = %VsyncCheck
@onready var sens_slider: HSlider = %SensSlider
@onready var sens_value: Label = %SensValue
@onready var vehicle_sens_slider: HSlider = %VehicleSensSlider
@onready var vehicle_sens_value: Label = %VehicleSensValue
@onready var fov_slider: HSlider = %FovSlider
@onready var fov_value: Label = %FovValue
@onready var view_presets: HBoxContainer = %ViewDistPresets
@onready var shadow_presets: HBoxContainer = %ShadowPresets
@onready var api_option: OptionButton = %ApiOption
@onready var api_note: Label = %ApiNote
@onready var bob_slider: HSlider = %BobSlider
@onready var shake_slider: HSlider = %ShakeSlider
@onready var shake_value: Label = %ShakeValue
@onready var master_slider: HSlider = %MasterSlider
@onready var master_value: Label = %MasterValue
@onready var sfx_slider: HSlider = %SfxSlider
@onready var sfx_value: Label = %SfxValue
@onready var ui_slider: HSlider = %UiSlider
@onready var ui_value: Label = %UiValue
@onready var music_slider: HSlider = %MusicSlider
@onready var music_value: Label = %MusicValue
@onready var ambience_slider: HSlider = %AmbienceSlider
@onready var ambience_value: Label = %AmbienceValue
@onready var bind_list: VBoxContainer = %BindList
@onready var hint_label: Label = %HintLabel
@onready var accent_swatches: HBoxContainer = %AccentSwatches
@onready var accent_value: Label = %AccentValue

const ACCENT_SWATCH := Vector2(18, 18)
const DIFFICULTY_TITLE := "Difficulty"
## The Difficulty row's warning line for a client.
const HOST_ONLY := "Only the host can change it."
const DENSITY_TITLE := "Pedestrian density"
const DENSITY_TEXT := "How many people walk the streets. LOW is the classic crowd, MEDIUM doubles it, HIGH triples it.\n\nA big hit to frame rate, worst in co-op, where every player's part of the city fills up. The host's setting picks the crowd for everyone."
## The Pedestrian density row's note for a client.
const DENSITY_CLIENT := "This session uses the host's setting."
const UI_SCALE_TITLE := "UI Scale"

## Hovering a setting: its name and a short explanation, for the settings
## window's description panel.
## [param note] is a warning line under it ("" for none).
signal setting_hovered(title: String, text: String, note: String)
## The Graphics API row picked an API other than the running one: the host
## window asks whether to restart now.
signal graphics_api_picked(driver: String)
## A rebind picked an input other actions already use ([method
## GameConfig.bind_conflicts]): the host window asks, then calls
## [method accept_pending_bind] or [method cancel_pending_bind]. With nobody
## connected the bind just takes.
signal bind_conflict(body: String)

## Row or check box node name -> [title, description].
const DESCRIPTIONS := {
	"LanguageRow": ["Language", "Menus, dialogue and messages. Player names and chat stay as typed."],
	"SensRow": ["Mouse sensitivity", "How fast the camera turns when you move the mouse."],
	"VehicleSensRow": ["Vehicle camera sensitivity", "How fast the camera circles the car when you move the mouse while driving."],
	"FovRow": ["Field of view", "How wide your view is. Higher shows more around you; lower feels closer and can run a little faster."],
	"BobRow": ["Head bob", "How much the camera sways while you walk and run. Turn it down if the motion bothers you."],
	"ShakeRow": ["Camera shake", "How hard the camera shakes from gunfire, hits and explosions."],
	"InvertCheck": ["Invert look Y", "Flips up and down: moving the mouse up looks down."],
	"CrouchToggleCheck": ["Toggle crouch", "Press crouch once to stay down, again to stand. Off: hold it."],
	"SprintToggleCheck": ["Toggle sprint", "Press sprint once to keep running, again to walk. Stopping, crouching, aiming or getting in a car ends it. Off: hold it."],
	"InventoryStorageCheck": ["Open nearby storage with inventory", "The inventory key next to a shelf, cabinet, drawer, fridge or safe opens its storage beside your bag. Off: the key always opens just your inventory."],
	"DismemberCheck": ["Dismemberment", "Shotguns, rifles and blasts take limbs off bodies. Off: bodies stay whole, blood still shows."],
	"JuiceCheck": ["UI animations", "Bounces, pops and hover effects on menus and buttons. Turn off for a calmer, instant UI."],
	"AccentRow": ["Planner colour", "Accent colour for dialogue and the other classic-style panels."],
	"CrosshairCheck": ["Crosshair", "The dot in the middle of the screen."],
	"ModsAskCheck": ["Ask before turning on mods that run code", "Shows what a mod that runs its own code can do before it turns on. Off: only mods with Mod Guard findings ask."],
	"DebugToolsCheck": ["Debug Tools", "Lets the Debug menu key (F3) open the cheat menu. Cheats can wreck a save."],
	"MasterRow": ["Master", "Volume of everything. The sliders below mix within it."],
	"SfxRow": ["SFX", "Volume of gunshots, footsteps, engines and other sounds in the world."],
	"UiRow": ["UI", "Volume of menu clicks, hovers and notifications."],
	"MusicRow": ["Music", "Volume of the title music, radios, car stereos and the iPod."],
	"AmbienceRow": ["Ambience", "Volume of the city in the background: traffic, wind and crowds."],
	"FullscreenCheck": ["Fullscreen", "Fills the whole screen instead of running in a window."],
	"UiScaleRow": [UI_SCALE_TITLE, "Size of the HUD, menus and text. The world view stays the same."],
	"FpsRow": ["FPS limit", "Caps the frame rate. A lower cap keeps the game steady on weaker computers and cuts heat and fan noise.\n\nHalf refresh: half your monitor's rate (72 on a 144 Hz screen), the smoothest cap with VSync on."],
	"VsyncCheck": ["VSync", "Stops screen tearing (the horizontal cuts across the picture) by matching your monitor's refresh rate.\n\nA frame that misses a refresh waits for the next one, so below your monitor's rate it stutters. Pair it with the Half refresh limit, or turn it off."],
	"ViewDistRow": ["View distance", "How far out the city is drawn: people, cars, street clutter and the rooms behind windows. Lower runs faster; HIGH is the standard look."],
	"ShadowsRow": ["Shadows", "How far out the sun casts shadows, and how sharp. LOW skips small props. OFF runs fastest; HIGH is the standard look."],
	"ApiRow": ["Graphics API", "VULKAN: fastest on most PCs. Less work for the CPU, so it helps weaker processors most.\n\nDIRECTX 12: try it on older Intel graphics, ARM laptops, or if Vulkan stutters or crashes.\n\nRestarts the game."],
	"PixelRow": ["Pixelation", "How chunky the retro pixels are. Higher looks more retro and renders faster."],
	"PadLookRow": ["Controller look sensitivity", "How fast the right stick turns the camera. Holding it all the way speeds up a little more."],
	"PadInvertCheck": ["Invert look Y (controller)", "Flips up and down on the right stick: pushing up looks down."],
	"PadVibrationCheck": ["Vibration", "Controller rumble when you shoot and when you get hit."],
	"DitherCheck": ["Ordered dithering", "Adds a fine pattern that smooths out colour banding, like old consoles did."],
}
const BIND_HELP := "Click, then press the new key or mouse button. Esc cancels.\n\nThe CONTROLLER column takes a controller button, trigger or stick. Start cancels."
## Line under the keybind list, idle and while listening for a key.
const BIND_IDLE := "Click a bind, then press a key or a controller button."
const BIND_WAIT := "Press a key or mouse button  [ESC] Cancel"
const BIND_WAIT_PAD := "Press a controller button, trigger or stick  [ui_pause] Cancel"
## A stick or trigger past this binds while listening for a controller input.
const PAD_BIND_AXIS := 0.6
## The confirm card's body for a bind other actions use: the input, then them.
const BIND_TAKEN := "%s is already bound to %s."
## The hover note on a red (shared) bind.
const BIND_SHARED := "Also bound to %s."

## Lights the hovered row and reports it ([SettingRows]).
var _hover_rows := SettingRows.new()
## EASY / MEDIUM / HARD (GAMEPLAY > Difficulty).
var difficulty_buttons: Array[Button] = []
var _difficulty_row: HBoxContainer
var _accent_buttons: Array[Button] = []
var _accent_picker: ColorPickerButton
var _view_buttons: Array[Button] = []
var _shadow_buttons: Array[Button] = []
## LOW / MEDIUM / HIGH (VIDEO > Pedestrian density).
var _density_buttons: Array[Button] = []
var _density_row: HBoxContainer
## VIDEO > UI Scale ([member GameConfig.ui_scale]).
var _ui_scale_slider: HSlider
var _ui_scale_value: Label
## A mouse drag on the UI Scale slider: the slider's rect in window pixels
## when it began. Every step rescales the window under the mouse, so the
## value is read against this frozen rect, not the moving slider.
var _ui_scale_drag := Rect2()
var _bind_rows: Dictionary = {}
## Action -> its CONTROLLER column button.
var _pad_rows: Dictionary = {}
var _waiting_action: String = ""
## The bind being listened for is the controller one.
var _waiting_pad := false
var _listen_ready := false
## The bind waiting on the confirm card: {action, event}, or empty.
var _pending_bind: Dictionary = {}
var _pad_look_slider: HSlider
var _pad_look_value: Label
var _pad_invert_check: CheckBox
var _pad_vibration_check: CheckBox


func _ready() -> void:
	tabs.add_theme_stylebox_override("panel", UITheme.empty(8))
	pixel_slider.min_value = 1
	pixel_slider.max_value = GameConfig.PIXEL_SHRINK_MAX
	pixel_slider.step = 1
	sens_slider.min_value = 0.0004
	sens_slider.max_value = 0.008
	sens_slider.step = 0.0001
	vehicle_sens_slider.min_value = sens_slider.min_value
	vehicle_sens_slider.max_value = sens_slider.max_value
	vehicle_sens_slider.step = sens_slider.step
	fov_slider.min_value = GameConfig.FOV_MIN
	fov_slider.max_value = GameConfig.FOV_MAX
	fov_slider.step = 1
	bob_slider.min_value = 0.0
	bob_slider.max_value = 2.0
	bob_slider.step = 0.05
	shake_slider.min_value = 0.0
	shake_slider.max_value = 2.0
	shake_slider.step = 0.05
	master_slider.min_value = 0.0
	master_slider.max_value = 1.0
	master_slider.step = 0.01
	sfx_slider.min_value = 0.0
	sfx_slider.max_value = 1.0
	sfx_slider.step = 0.01
	ui_slider.min_value = 0.0
	ui_slider.max_value = 1.0
	ui_slider.step = 0.01
	music_slider.min_value = 0.0
	music_slider.max_value = 1.0
	music_slider.step = 0.01
	ambience_slider.min_value = 0.0
	ambience_slider.max_value = 1.0
	ambience_slider.step = 0.01

	pixel_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.pixel_shrink = int(v)
		pixel_value.text = _pixel_text())
	dither_check.toggled.connect(func(on: bool) -> void: GameConfig.dither_enabled = on)
	juice_check.toggled.connect(func(on: bool) -> void: GameConfig.ui_juice_enabled = on)
	crosshair_check.toggled.connect(func(on: bool) -> void: GameConfig.show_crosshair = on)
	invert_check.toggled.connect(func(on: bool) -> void: GameConfig.invert_look_y = on)
	crouch_toggle_check.toggled.connect(func(on: bool) -> void: GameConfig.crouch_toggle = on)
	sprint_toggle_check.toggled.connect(func(on: bool) -> void: GameConfig.sprint_toggle = on)
	inventory_storage_check.toggled.connect(func(on: bool) -> void: GameConfig.inventory_opens_storage = on)
	dismember_check.toggled.connect(func(on: bool) -> void: GameConfig.dismemberment = on)
	debug_tools_check.toggled.connect(func(on: bool) -> void:
		GameConfig.debug_tools = on
		_refresh_bind_rows())
	fullscreen_check.toggled.connect(func(on: bool) -> void: GameConfig.fullscreen = on)
	mods_ask_check.toggled.connect(func(on: bool) -> void: GameConfig.mods_ask_code = on)
	sens_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.mouse_sensitivity = v
		sens_value.text = "%.4f" % v)
	vehicle_sens_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.vehicle_camera_sensitivity = v
		vehicle_sens_value.text = "%.4f" % v)
	fov_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.field_of_view = v
		fov_value.text = "%d" % int(v))
	bob_slider.value_changed.connect(func(v: float) -> void: GameConfig.head_bob_scale = v)
	shake_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.camera_shake_scale = v
		shake_value.text = _pct(v))
	master_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.master_volume = v
		master_value.text = _pct(v))
	sfx_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.sfx_volume = v
		sfx_value.text = _pct(v))
	ui_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.ui_volume = v
		ui_value.text = _pct(v))
	music_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.music_volume = v
		music_value.text = _pct(v))
	ambience_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.ambience_volume = v
		ambience_value.text = _pct(v))
	_populate_fps_options()
	fps_option.item_selected.connect(_on_fps_selected)
	fps_option.focus_mode = Control.FOCUS_NONE
	Juicy.attach(fps_option)
	vsync_check.toggled.connect(func(on: bool) -> void: GameConfig.vsync_enabled = on)
	%SaveBindsButton.pressed.connect(_on_save_binds)
	%ResetBindsButton.pressed.connect(_on_reset_binds)
	tabs.tab_changed.connect(func(_i: int) -> void: _cancel_listen())
	_build_language_option()
	_build_difficulty_row()
	_build_accent_swatches()
	_build_view_presets()
	_build_shadow_presets()
	_build_density_row()
	_build_ui_scale_row()
	_build_api_option()
	_build_bind_rows()
	if not GameConfig.audio_settings_changed.is_connected(_sync_audio_sliders):
		GameConfig.audio_settings_changed.connect(_sync_audio_sliders)
	for key: String in DESCRIPTIONS:
		var node := find_child(key, true, false) as Control
		if node != null:
			var row: Array = DESCRIPTIONS[key]
			_hook_hover(node, String(row[0]), String(row[1]))
	sync_from_config()


## Hovering [param row] (or anything in it) lights its corner brackets and
## reports its description ([SettingRows]).
func _hook_hover(row: Control, title: String, text: String) -> void:
	_hover_rows.hook(row, func() -> void: setting_hovered.emit(title, text, ""))


## Hidden or gone mid-rebind: stop listening, or [member Pad.listening] would
## keep the pad out of every menu.
func _notification(what: int) -> void:
	if (what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree()) \
			or what == NOTIFICATION_EXIT_TREE:
		_cancel_listen()
		_pending_bind = {}


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _waiting_action == "" or not _listen_ready:
		return
	if _waiting_pad:
		_listen_pad(event)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE or event.keycode == KEY_ESCAPE:
			_cancel_listen()
			get_viewport().set_input_as_handled()
			return
		_commit_bind(event)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed \
			and (event as InputEventMouseButton).device != Pad.VIRTUAL_DEVICE:
		# The controller's A is no mouse button to bind.
		_commit_bind(event)
		get_viewport().set_input_as_handled()


## Listening for a controller bind: a button, a trigger or a stick past
## [constant PAD_BIND_AXIS]. Start (pause) or Escape cancels.
func _listen_pad(event: InputEvent) -> void:
	var cancel: bool = (event is InputEventKey and event.pressed and not event.echo
			and (event.physical_keycode == KEY_ESCAPE or event.keycode == KEY_ESCAPE)) \
		or (event is InputEventJoypadButton and event.pressed
			and (event as InputEventJoypadButton).button_index == JOY_BUTTON_START)
	if cancel:
		_cancel_listen()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventJoypadButton and event.pressed:
		_commit_bind(event)
		get_viewport().set_input_as_handled()
	elif event is InputEventJoypadMotion \
			and absf((event as InputEventJoypadMotion).axis_value) > PAD_BIND_AXIS:
		_commit_bind(event)
		get_viewport().set_input_as_handled()


func sync_from_config() -> void:
	_sync_language()
	_sync_difficulty()
	pixel_slider.set_value_no_signal(GameConfig.pixel_shrink)
	dither_check.set_pressed_no_signal(GameConfig.dither_enabled)
	juice_check.set_pressed_no_signal(GameConfig.ui_juice_enabled)
	crosshair_check.set_pressed_no_signal(GameConfig.show_crosshair)
	invert_check.set_pressed_no_signal(GameConfig.invert_look_y)
	crouch_toggle_check.set_pressed_no_signal(GameConfig.crouch_toggle)
	sprint_toggle_check.set_pressed_no_signal(GameConfig.sprint_toggle)
	inventory_storage_check.set_pressed_no_signal(GameConfig.inventory_opens_storage)
	dismember_check.set_pressed_no_signal(GameConfig.dismemberment)
	debug_tools_check.set_pressed_no_signal(GameConfig.debug_tools)
	mods_ask_check.set_pressed_no_signal(GameConfig.mods_ask_code)
	if _pad_look_slider != null:
		_pad_look_slider.set_value_no_signal(GameConfig.pad_look_sensitivity)
		_pad_look_value.text = _pad_look_text()
		_pad_invert_check.set_pressed_no_signal(GameConfig.pad_invert_y)
		_pad_vibration_check.set_pressed_no_signal(GameConfig.pad_vibration)
	fullscreen_check.set_pressed_no_signal(GameConfig.fullscreen)
	_sync_ui_scale()
	sens_slider.set_value_no_signal(GameConfig.mouse_sensitivity)
	vehicle_sens_slider.set_value_no_signal(GameConfig.vehicle_camera_sensitivity)
	fov_slider.set_value_no_signal(GameConfig.field_of_view)
	bob_slider.set_value_no_signal(GameConfig.head_bob_scale)
	shake_slider.set_value_no_signal(GameConfig.camera_shake_scale)
	_select_fps_option(GameConfig.max_fps)
	vsync_check.set_pressed_no_signal(GameConfig.vsync_enabled)
	pixel_value.text = _pixel_text()
	sens_value.text = "%.4f" % GameConfig.mouse_sensitivity
	vehicle_sens_value.text = "%.4f" % GameConfig.vehicle_camera_sensitivity
	fov_value.text = "%d" % int(GameConfig.field_of_view)
	shake_value.text = _pct(GameConfig.camera_shake_scale)
	_sync_accent()
	_sync_view_presets()
	_sync_shadow_presets()
	_sync_density()
	_sync_api()
	_sync_audio_sliders()
	_cancel_listen()
	_refresh_bind_rows()


func _sync_audio_sliders() -> void:
	if master_slider == null or sfx_slider == null or ui_slider == null \
			or music_slider == null or ambience_slider == null:
		return
	master_slider.set_value_no_signal(GameConfig.master_volume)
	sfx_slider.set_value_no_signal(GameConfig.sfx_volume)
	ui_slider.set_value_no_signal(GameConfig.ui_volume)
	music_slider.set_value_no_signal(GameConfig.music_volume)
	ambience_slider.set_value_no_signal(GameConfig.ambience_volume)
	master_value.text = _pct(GameConfig.master_volume)
	sfx_value.text = _pct(GameConfig.sfx_volume)
	ui_value.text = _pct(GameConfig.ui_volume)
	music_value.text = _pct(GameConfig.music_volume)
	ambience_value.text = _pct(GameConfig.ambience_volume)


func save() -> void:
	_cancel_listen()
	GameConfig.save_settings()


func _populate_fps_options() -> void:
	fps_option.clear()
	for cap: int in GameConfig.FPS_LIMITS:
		fps_option.add_item(GameConfig.fps_limit_label(cap))
		fps_option.set_item_metadata(fps_option.item_count - 1, cap)


func _select_fps_option(cap: int) -> void:
	for i in fps_option.item_count:
		if int(fps_option.get_item_metadata(i)) == cap:
			fps_option.select(i)
			return
	fps_option.select(0)


func _on_fps_selected(index: int) -> void:
	GameConfig.max_fps = int(fps_option.get_item_metadata(index))


func _pixel_text() -> String:
	# The 3D view is laid out at the UI-scaled canvas times the UI scale
	# ([method Boot._apply_ui_scale]).
	var vp := get_viewport().get_visible_rect().size * GameConfig.ui_scale
	var w := int(vp.x) / maxi(GameConfig.pixel_shrink, 1)
	var h := int(vp.y) / maxi(GameConfig.pixel_shrink, 1)
	return "1/%d  (%dx%d)" % [GameConfig.pixel_shrink, w, h]


func _pct(value: float) -> String:
	return "%d%%" % roundi(value * 100.0)


func _build_accent_swatches() -> void:
	for child: Node in accent_swatches.get_children():
		child.queue_free()
	_accent_buttons.clear()
	for preset: Dictionary in UIThemeClassic.ACCENT_PRESETS:
		var color: Color = preset["color"]
		var swatch := Button.new()
		swatch.toggle_mode = true
		swatch.focus_mode = Control.FOCUS_NONE
		swatch.custom_minimum_size = ACCENT_SWATCH
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		swatch.tooltip_text = String(preset["name"])
		swatch.set_meta(&"color", color)
		swatch.add_theme_stylebox_override("normal", _swatch_box(color, UITheme.BORDER, 1))
		swatch.add_theme_stylebox_override("hover", _swatch_box(color, UITheme.TEXT_DIM, 2))
		swatch.add_theme_stylebox_override("pressed", _swatch_box(color, Color.WHITE, 2))
		swatch.add_theme_stylebox_override("hover_pressed", _swatch_box(color, Color.WHITE, 2))
		swatch.add_theme_stylebox_override("focus", UITheme.empty())
		swatch.pressed.connect(_set_accent.bind(color))
		Juicy.attach(swatch)
		accent_swatches.add_child(swatch)
		_accent_buttons.append(swatch)
	_accent_picker = ColorPickerButton.new()
	_accent_picker.edit_alpha = false
	_accent_picker.focus_mode = Control.FOCUS_NONE
	_accent_picker.custom_minimum_size = Vector2(ACCENT_SWATCH.x * 2.0, ACCENT_SWATCH.y)
	_accent_picker.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_accent_picker.tooltip_text = "Custom colour"
	_accent_picker.popup_closed.connect(func() -> void: _set_accent(_accent_picker.color))
	accent_swatches.add_child(_accent_picker)
	_sync_accent()


## LOW / MEDIUM / HIGH / ULTRA.
func _build_view_presets() -> void:
	_view_buttons = SettingRows.presets(view_presets, GameConfig.VIEW_NAMES, "View_", _set_view)
	_sync_view_presets()


func _set_view(index: int) -> void:
	GameConfig.view_distance = GameConfig.VIEW_DISTANCES[index]
	_sync_view_presets()


func _sync_view_presets() -> void:
	SettingRows.light(_view_buttons, GameConfig.view_preset())


## OFF / LOW / MEDIUM / HIGH, like View distance.
func _build_shadow_presets() -> void:
	_shadow_buttons = SettingRows.presets(shadow_presets, ShadowQuality.NAMES, "Shadow_", _set_shadows)
	_sync_shadow_presets()


func _set_shadows(level: int) -> void:
	GameConfig.shadows = level
	_sync_shadow_presets()


func _sync_shadow_presets() -> void:
	SettingRows.light(_shadow_buttons, GameConfig.shadows)


## Pedestrian density under Shadows, built like the Difficulty row.
func _build_density_row() -> void:
	var shadows_row := shadow_presets.get_parent() as Control
	_density_row = SettingRows.row(DENSITY_TITLE, "PedDensityRow")
	# Same name column as the scene's VIDEO rows.
	var name_l := _density_row.get_node("L") as Label
	var sibling := shadows_row.get_node_or_null("L") as Label
	if sibling != null:
		name_l.custom_minimum_size = sibling.custom_minimum_size
	var box := HBoxContainer.new()
	box.name = "PedDensityPresets"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_density_row.add_child(box)
	_density_buttons = SettingRows.presets(box, GameConfig.PED_DENSITY_NAMES, "PedDensity_", _set_density)
	shadows_row.add_sibling(_density_row)
	_hover_rows.hook(_density_row, _describe_density)
	_sync_density()


func _set_density(level: int) -> void:
	GameConfig.ped_density = level
	_sync_density()


func _sync_density() -> void:
	if _density_row == null:
		return
	SettingRows.light(_density_buttons, GameConfig.ped_density)
	if _hover_rows.hovered() == _density_row:
		_hover_rows.refresh()


func _describe_density() -> void:
	var client := Net.is_online() and not Net.is_server()
	setting_hovered.emit(DENSITY_TITLE, DENSITY_TEXT, DENSITY_CLIENT if client else "")


## UI Scale under Fullscreen: a slider in the Pixelation row's look, 80% to
## 120% in 5% steps, applied while it moves.
func _build_ui_scale_row() -> void:
	var row := SettingRows.row(UI_SCALE_TITLE, "UiScaleRow")
	var name_l := row.get_node("L") as Label
	var sibling := pixel_slider.get_parent().get_node_or_null("L") as Label
	if sibling != null:
		name_l.custom_minimum_size = sibling.custom_minimum_size
	_ui_scale_slider = HSlider.new()
	_ui_scale_slider.name = "UiScaleSlider"
	_ui_scale_slider.min_value = GameConfig.UI_SCALE_MIN
	_ui_scale_slider.max_value = GameConfig.UI_SCALE_MAX
	_ui_scale_slider.step = GameConfig.UI_SCALE_STEP
	_ui_scale_slider.custom_minimum_size = pixel_slider.custom_minimum_size
	_ui_scale_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ui_scale_slider.size_flags_vertical = pixel_slider.size_flags_vertical
	_ui_scale_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.ui_scale = v
		_sync_ui_scale())
	_ui_scale_slider.gui_input.connect(_on_ui_scale_input)
	row.add_child(_ui_scale_slider)
	_ui_scale_value = pixel_value.duplicate() as Label
	_ui_scale_value.name = "UiScaleValue"
	_ui_scale_value.unique_name_in_owner = false
	row.add_child(_ui_scale_value)
	fullscreen_check.add_sibling(row)
	_sync_ui_scale()


## Mouse on the UI Scale slider: a press jumps to the value under it and a
## drag follows the mouse, both read in window pixels against
## [member _ui_scale_drag] (see there). Keys and the pad step it as usual.
func _on_ui_scale_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			var xf := _ui_scale_slider.get_viewport().get_final_transform() \
				* _ui_scale_slider.get_global_transform_with_canvas()
			_ui_scale_drag = xf * Rect2(Vector2.ZERO, _ui_scale_slider.size)
			_ui_scale_from_window(_window_point(button.global_position))
		else:
			_ui_scale_drag = Rect2()
		_ui_scale_slider.accept_event()
	elif event is InputEventMouseMotion and _ui_scale_drag.has_area():
		_ui_scale_from_window(_window_point((event as InputEventMouseMotion).global_position))
		_ui_scale_slider.accept_event()


func _window_point(canvas_point: Vector2) -> Vector2:
	return _ui_scale_slider.get_viewport().get_final_transform() * canvas_point


func _ui_scale_from_window(at: Vector2) -> void:
	if not _ui_scale_drag.has_area():
		return
	var t := clampf((at.x - _ui_scale_drag.position.x) / _ui_scale_drag.size.x, 0.0, 1.0)
	_ui_scale_slider.value = lerpf(_ui_scale_slider.min_value, _ui_scale_slider.max_value, t)


func _sync_ui_scale() -> void:
	if _ui_scale_slider == null:
		return
	_ui_scale_slider.set_value_no_signal(GameConfig.ui_scale)
	_ui_scale_value.text = _pct(GameConfig.ui_scale)
	pixel_value.text = _pixel_text()


## A dropdown in the FPS limit look: [param labels] as items, each carrying
## its [param values] entry as metadata; a pick calls [param on_pick] with it.
func _fill_option(option: OptionButton, labels: Array, values: Array, on_pick: Callable) -> void:
	option.clear()
	for i in labels.size():
		option.add_item(String(labels[i]))
		option.set_item_metadata(i, values[i])
	option.focus_mode = Control.FOCUS_NONE
	option.item_selected.connect(func(index: int) -> void: on_pick.call(option.get_item_metadata(index)))
	Juicy.attach(option)


func _select_option(option: OptionButton, value: Variant) -> void:
	for i in option.item_count:
		if option.get_item_metadata(i) == value:
			option.select(i)
			return


## Every shipped language, each in its own name and script. The list never
## translates (auto translate off in the scene); each item carries its locale
## so the font fallback draws it in that language's characters.
func _build_language_option() -> void:
	var names: Array = []
	for code: String in Loc.LOCALES:
		names.append(Loc.native_name(code))
	_fill_option(language_option, names, Loc.LOCALES, func(code: Variant) -> void:
		GameConfig.language = String(code)
		_sync_language())
	var popup := language_option.get_popup()
	popup.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	for i in Loc.LOCALES.size():
		popup.set_item_language(i, Loc.LOCALES[i])
	_sync_language()


func _sync_language() -> void:
	if language_option == null:
		return
	_select_option(language_option, Loc.current())
	language_option.language = Loc.current()


## Difficulty under Language: EASY / MEDIUM / HARD ([Difficulty]).
func _build_difficulty_row() -> void:
	var language_row := language_option.get_parent() as Control
	_difficulty_row = SettingRows.row(DIFFICULTY_TITLE, "DifficultyRow")
	var box := HBoxContainer.new()
	box.name = "DifficultyPresets"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_difficulty_row.add_child(box)
	var labels: Array = []
	var ids: Array = []
	for level in Difficulty.ROWS.size():
		labels.append(Difficulty.label_of(level))
		ids.append(Difficulty.id_of(level))
	difficulty_buttons = SettingRows.presets(box, labels, "Difficulty_", _set_difficulty, ids)
	for b: Button in difficulty_buttons:
		b.translation_context = Difficulty.CONTEXT
	language_row.add_sibling(_difficulty_row)
	_hover_rows.hook(_difficulty_row, _describe_difficulty)
	if not GameState.difficulty_changed.is_connected(_on_difficulty_changed):
		GameState.difficulty_changed.connect(_on_difficulty_changed)
	_sync_difficulty()


## Only the host (or a solo player) changes it; a client's buttons are locked.
func _set_difficulty(level: int) -> void:
	if Net.is_server():
		GameState.server_set_difficulty(level)
	_sync_difficulty()


func _on_difficulty_changed(_level: int) -> void:
	_sync_difficulty()


func _sync_difficulty() -> void:
	if _difficulty_row == null:
		return
	_difficulty_row.visible = Net.is_online()
	SettingRows.light(difficulty_buttons, GameState.difficulty, not Net.is_server())
	if _hover_rows.hovered() == _difficulty_row:
		_hover_rows.refresh()


func _describe_difficulty() -> void:
	setting_hovered.emit(DIFFICULTY_TITLE, Difficulty.hint_of(GameState.difficulty),
		"" if Net.is_server() else HOST_ONLY)


## VULKAN / DIRECTX 12, the saved choice shown. The note beside it says the
## shown API runs now (RUNNING) or, after LATER, that the next start uses it
## (ON RESTART).
func _build_api_option() -> void:
	var labels: Array = []
	for driver: String in GraphicsApi.DRIVERS:
		labels.append(GraphicsApi.label(driver))
	_fill_option(api_option, labels, GraphicsApi.DRIVERS, func(driver: Variant) -> void: _set_api(String(driver)))
	api_note.add_theme_font_override("font", UITheme.font_title())
	_sync_api()


func _set_api(driver: String) -> void:
	var changed := driver != GameConfig.render_driver
	GameConfig.render_driver = driver
	_sync_api()
	if not changed:
		return
	GameConfig.save_settings()
	if driver != GraphicsApi.running():
		graphics_api_picked.emit(driver)


func _sync_api() -> void:
	var picked := GameConfig.render_driver
	_select_option(api_option, picked)
	if picked == GraphicsApi.running():
		api_note.text = "RUNNING"
		api_note.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
	else:
		api_note.text = "ON RESTART"
		api_note.add_theme_color_override("font_color", UITheme.WARN)


## Swatch colours are fixed, so these boxes must not follow the accent.
func _swatch_box(fill: Color, border: Color, width: int) -> StyleBoxFlat:
	var box := UITheme.flat(fill, border, width, 0, UITheme.RADIUS, false)
	box.content_margin_top = 0
	box.content_margin_bottom = 0
	return box


func _set_accent(color: Color) -> void:
	GameConfig.ui_accent = color
	_sync_accent()


func _sync_accent() -> void:
	if accent_value == null:
		return
	var current := GameConfig.ui_accent
	for swatch: Button in _accent_buttons:
		swatch.set_pressed_no_signal((swatch.get_meta(&"color") as Color).is_equal_approx(current))
	if _accent_picker != null:
		_accent_picker.color = current
	accent_value.text = UIThemeClassic.preset_name(current)


func _build_bind_rows() -> void:
	for child: Node in bind_list.get_children():
		child.queue_free()
	_bind_rows.clear()
	_pad_rows.clear()
	_build_pad_settings()
	var head := HBoxContainer.new()
	head.name = "BindHeader"
	head.add_theme_constant_override("separation", 10)
	for text: String in ["ACTION", "KEYBOARD", "CONTROLLER"]:
		var l := Label.new()
		l.text = text
		l.add_theme_font_override("font", UITheme.font_title())
		l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		l.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
		if text == "ACTION":
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			l.custom_minimum_size.x = 160
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		head.add_child(l)
	bind_list.add_child(head)
	for action: String in GameConfig.BINDABLE:
		if not GameConfig.bind_shown(action):
			continue
		var row := HBoxContainer.new()
		row.name = "Bind_" + action
		row.add_theme_constant_override("separation", 10)
		var name_l := Label.new()
		name_l.text = GameConfig.bind_label(action)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_l.add_theme_font_size_override("font_size", 14)
		row.add_child(name_l)
		var button := Button.new()
		button.custom_minimum_size = Vector2(160, 36)
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_on_rebind.bind(action))
		Juicy.attach(button)
		row.add_child(button)
		var pad_button := Button.new()
		pad_button.name = "PadBind"
		pad_button.custom_minimum_size = Vector2(160, 36)
		pad_button.focus_mode = Control.FOCUS_NONE
		pad_button.pressed.connect(_on_pad_rebind.bind(action))
		Juicy.attach(pad_button)
		row.add_child(pad_button)
		bind_list.add_child(row)
		_bind_rows[action] = button
		_pad_rows[action] = pad_button
		_hover_rows.hook(row, _describe_bind.bind(action))
	UITheme.apply_tree(bind_list)
	_refresh_bind_rows()


## CONTROLLER block at the top of KEYBINDS: look sensitivity, invert Y and
## vibration (built here, like the bind rows).
func _build_pad_settings() -> void:
	var title := Label.new()
	title.name = "PadTitle"
	title.text = "CONTROLLER"
	title.add_theme_font_override("font", UITheme.font_title())
	title.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	title.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
	bind_list.add_child(title)
	var row := HBoxContainer.new()
	row.name = "PadLookRow"
	row.add_theme_constant_override("separation", 10)
	var l := Label.new()
	l.text = "Controller look sensitivity"
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", 14)
	row.add_child(l)
	_pad_look_slider = HSlider.new()
	_pad_look_slider.name = "PadLookSlider"
	_pad_look_slider.min_value = GameConfig.PAD_LOOK_MIN
	_pad_look_slider.max_value = GameConfig.PAD_LOOK_MAX
	_pad_look_slider.step = 0.05
	_pad_look_slider.custom_minimum_size = Vector2(220, 24)
	_pad_look_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_pad_look_slider.value = GameConfig.pad_look_sensitivity
	_pad_look_slider.value_changed.connect(func(v: float) -> void:
		GameConfig.pad_look_sensitivity = v
		_pad_look_value.text = _pad_look_text())
	row.add_child(_pad_look_slider)
	_pad_look_value = Label.new()
	_pad_look_value.name = "PadLookValue"
	_pad_look_value.custom_minimum_size.x = 56
	_pad_look_value.text = _pad_look_text()
	row.add_child(_pad_look_value)
	bind_list.add_child(row)
	_pad_invert_check = CheckBox.new()
	_pad_invert_check.name = "PadInvertCheck"
	_pad_invert_check.text = "Invert look Y (controller)"
	_pad_invert_check.focus_mode = Control.FOCUS_NONE
	_pad_invert_check.button_pressed = GameConfig.pad_invert_y
	_pad_invert_check.toggled.connect(func(on: bool) -> void: GameConfig.pad_invert_y = on)
	bind_list.add_child(_pad_invert_check)
	_pad_vibration_check = CheckBox.new()
	_pad_vibration_check.name = "PadVibrationCheck"
	_pad_vibration_check.text = "Vibration"
	_pad_vibration_check.focus_mode = Control.FOCUS_NONE
	_pad_vibration_check.button_pressed = GameConfig.pad_vibration
	_pad_vibration_check.toggled.connect(func(on: bool) -> void: GameConfig.pad_vibration = on)
	bind_list.add_child(_pad_vibration_check)
	var gap := Control.new()
	gap.custom_minimum_size.y = 8
	bind_list.add_child(gap)


func _pad_look_text() -> String:
	return "%.2fx" % GameConfig.pad_look_sensitivity


## The Debug menu bind shows only while Debug Tools is on. A bind another
## action also uses ([method GameConfig.bind_conflicts_of]) reads red.
func _refresh_bind_rows() -> void:
	# One pass over the input map for every row ([method GameConfig.bind_clashes]).
	var key_clash := GameConfig.bind_clashes(false)
	var pad_clash := GameConfig.bind_clashes(true)
	for action: String in _bind_rows:
		var button: Button = _bind_rows[action]
		if action == "debug_menu":
			button.get_parent().visible = GameConfig.debug_tools_on()
		if action == _waiting_action and not _waiting_pad:
			button.text = "Press a key..."
			_tint_bind(button, UITheme.ACCENT, false)
		else:
			button.text = GameConfig.format_event(GameConfig.action_event(action))
			_tint_bind(button, UITheme.ERROR, key_clash.has(action))
		var pad_button: Button = _pad_rows.get(action)
		if pad_button == null:
			continue
		if action == _waiting_action and _waiting_pad:
			pad_button.text = "Press a button..."
			_tint_bind(pad_button, UITheme.ACCENT, false)
		else:
			pad_button.text = GameConfig.format_event(GameConfig.pad_event(action))
			_tint_bind(pad_button, UITheme.ERROR, pad_clash.has(action))
	if _hover_rows.hovered() != null and String(_hover_rows.hovered().name).begins_with("Bind_"):
		_hover_rows.refresh()


const _BIND_FONT_COLORS: Array[StringName] = [&"font_color", &"font_hover_color",
	&"font_pressed_color", &"font_hover_pressed_color", &"font_focus_color"]


## A bind's text: [param color] in every state when [param all_states] (a
## shared bind stays red under the mouse), else just at rest; ACCENT is the
## listening look. Neither: the theme's own colours.
func _tint_bind(button: Button, color: Color, all_states: bool) -> void:
	# Only when the look changes: every override set or removed sends the
	# button a theme change (about 80 buttons each time Settings opens).
	var look := 1 if color == UITheme.ACCENT else (2 if all_states else 0)
	if int(button.get_meta(&"bind_tint", 0)) == look:
		return
	button.set_meta(&"bind_tint", look)
	for slot: StringName in _BIND_FONT_COLORS:
		button.remove_theme_color_override(slot)
	if color == UITheme.ACCENT:
		button.add_theme_color_override(&"font_color", color)
	elif all_states:
		for slot: StringName in _BIND_FONT_COLORS:
			button.add_theme_color_override(slot, color)


## A bind row's description; a red bind names who else uses it.
func _describe_bind(action: String) -> void:
	var others := GameConfig.bind_conflicts_of(action, false)
	for other: String in GameConfig.bind_conflicts_of(action, true):
		if not others.has(other):
			others.append(other)
	var note := BIND_SHARED % _bind_names(others) if not others.is_empty() else ""
	setting_hovered.emit(GameConfig.bind_label(action), BIND_HELP, note)


func _bind_names(actions: PackedStringArray) -> String:
	var names := PackedStringArray()
	for action: String in actions:
		names.append(GameConfig.bind_label(action))
	return ", ".join(names)


func _on_rebind(action: String) -> void:
	if _waiting_action == action and not _waiting_pad:
		_cancel_listen()
		return
	_set_pad_listen(false)
	_waiting_action = action
	_listen_ready = false
	_refresh_bind_rows()
	InputHints.show_in(hint_label, BIND_WAIT)
	get_tree().create_timer(0.12).timeout.connect(func() -> void:
		if _waiting_action == action:
			_listen_ready = true)


## The CONTROLLER column: the next controller input binds (Start cancels).
## [Pad] lets pad buttons through untouched meanwhile.
func _on_pad_rebind(action: String) -> void:
	if _waiting_action == action and _waiting_pad:
		_cancel_listen()
		return
	_waiting_action = action
	_set_pad_listen(true)
	_listen_ready = false
	_refresh_bind_rows()
	InputHints.show_in(hint_label, BIND_WAIT_PAD)
	get_tree().create_timer(0.12).timeout.connect(func() -> void:
		if _waiting_action == action and _waiting_pad:
			_listen_ready = true)


func _set_pad_listen(on: bool) -> void:
	_waiting_pad = on
	Pad.listening = on


## An input other actions already use waits on the confirm card
## ([signal bind_conflict]); the bind takes only on yes, and they keep it.
func _commit_bind(event: InputEvent) -> void:
	var action := _waiting_action
	_waiting_action = ""
	_set_pad_listen(false)
	_listen_ready = false
	InputHints.show_in(hint_label, BIND_IDLE)
	var others := GameConfig.bind_conflicts(action, event)
	if others.is_empty() or bind_conflict.get_connections().is_empty():
		_apply_bind(action, event)
		return
	_pending_bind = {"action": action, "event": event}
	_refresh_bind_rows()
	bind_conflict.emit(BIND_TAKEN % [GameConfig.format_event(event), _bind_names(others)])


## Yes on the confirm card: the waiting bind takes; the others keep it too.
func accept_pending_bind() -> void:
	if _pending_bind.is_empty():
		return
	var pending := _pending_bind
	_pending_bind = {}
	_apply_bind(String(pending["action"]), pending["event"] as InputEvent)


## No on the confirm card: nothing changes.
func cancel_pending_bind() -> void:
	_pending_bind = {}


func _apply_bind(action: String, event: InputEvent) -> void:
	GameConfig.set_action_event(action, event)
	_refresh_bind_rows()
	InputHints.rebound(get_tree())


## Controller B while a rebind waits: stop waiting. True when it was.
func pad_back() -> bool:
	if _waiting_action == "":
		return false
	_cancel_listen()
	return true


func _cancel_listen() -> void:
	if _waiting_action == "":
		return
	_waiting_action = ""
	_set_pad_listen(false)
	_listen_ready = false
	InputHints.show_in(hint_label, BIND_IDLE)
	_refresh_bind_rows()


func _on_save_binds() -> void:
	_cancel_listen()
	GameConfig.save_settings()
	UIManager.toast("Keybinds saved.", UIManager.ToastKind.GOOD, 2.0)


func _on_reset_binds() -> void:
	_cancel_listen()
	GameConfig.reset_keybinds()
	GameConfig.save_settings()
	_refresh_bind_rows()
	InputHints.rebound(get_tree())
	UIManager.toast("Keybinds reset to default.", UIManager.ToastKind.INFO, 2.0)
