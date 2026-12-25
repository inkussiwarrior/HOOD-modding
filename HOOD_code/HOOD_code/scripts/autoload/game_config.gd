extends Node

## Autoload: GameConfig
##
## Owns user-facing settings and the retro render pipeline knobs. Also acts as a
## safety net that re-registers input actions at runtime, so the game still
## works if project.godot's input map is ever cleared.

signal render_settings_changed
signal gameplay_settings_changed
signal audio_settings_changed
signal ui_settings_changed
signal shadow_settings_changed
## [member ui_scale] changed: the root window's content scale is already set.
signal ui_scale_changed(scale: float)
## [member ped_density] changed (Settings > VIDEO). The world's [NpcDirector]
## rescales its caps and fills up or thins out the sidewalks.
signal ped_density_changed
## [member debug_tools] flipped (the Settings toggle). [Dev] closes an open
## debug menu when it goes off.
signal debug_tools_changed(on: bool)
## The language changed ([member language]). Labels re-translate by themselves;
## text built once in code listens to rebuild.
signal language_changed(locale: String)

const SETTINGS_PATH := "user://settings.cfg"
## Bus every [RadioSpeaker] (world radios, shop radios, car stereos) plays on:
## the Music bus itself, so the Music slider moves them exactly as it moves the
## soundtrack. (Until 0.14.23 a Radio bus sent into Music with a gain that
## undid most of the slider, music_volume ^ 0.25: radios stayed loud.)
const RADIO_BUS := &"Music"
## The car stereo as heard from inside the car (driver and passengers,
## [method RadioSpeaker.set_flat]) plays on this bus instead. It sends into
## Music with the gain that keeps it at [code]music_volume ^ CAR_RADIO_CURVE[/code]
## (the level every radio had before 0.14.23: about -5 dB at the 0.1 default,
## 0 dB at 1.0, silent at 0), and the stereo skips [constant RadioSpeaker.VOLUME_TRIM_DB]
## there. On the plain Music bus a cabin stereo sat at -30 dB under the engine
## (Hot Fixes 0.14.27). World, shop and outside car radios stay on [constant RADIO_BUS].
const CAR_RADIO_BUS := &"CarRadio"
const CAR_RADIO_CURVE := 0.25

@export_group("Retro rendering")
## The coarsest Pixelation (Settings offers 1/1 .. 1/PIXEL_SHRINK_MAX). An
## older settings.cfg with a coarser value loads as this.
const PIXEL_SHRINK_MAX := 3
## The 3D view renders at window_size / pixel_shrink. 1 = native.
var pixel_shrink: int = 2:
	set(value):
		pixel_shrink = clampi(value, 1, PIXEL_SHRINK_MAX)
		render_settings_changed.emit()
## Colour shades per channel the retro filter keeps. Fixed (no setting); an
## old settings.cfg's `video/color_levels` is ignored.
const COLOR_LEVELS := 32
var dither_enabled: bool = true:
	set(value):
		dither_enabled = value
		render_settings_changed.emit()
## 0 = unlimited. Only the listed steps are stored.
## [constant HALF_REFRESH] caps at half the display's refresh rate (72 on a
## 144 Hz screen): with VSync on, every frame then stays up exactly two
## refreshes. A fixed cap that does not divide the refresh rate (60 or 90 on
## 144 Hz) holds frames 2-3-2-3 refreshes, a steady judder.
const HALF_REFRESH := -2
const FPS_LIMITS: Array[int] = [0, HALF_REFRESH, 30, 60, 90, 120, 144, 220]
var max_fps: int = 0:
	set(value):
		max_fps = _sanitize_fps(value)
		_apply_frame_pacing()
var vsync_enabled: bool = vsync_by_default():
	set(value):
		vsync_enabled = value
		_apply_frame_pacing()
## Sun shadow preset, a [ShadowQuality] level (OFF / LOW / MEDIUM / HIGH).
## Client render only; the world applies it live.
var shadows: int = ShadowQuality.DEFAULT:
	set(value):
		value = ShadowQuality.sanitize(value)
		if value == shadows:
			return
		shadows = value
		shadow_settings_changed.emit()
## Pedestrian density preset (Settings > VIDEO): how many people walk the
## sidewalks. LOW is the street as authored, MEDIUM twice it, HIGH three times
## ([method ped_density_scale]): every [NpcPath]'s count, the director's caps
## and the NPC spawner's limit. Only the host's (or a solo player's) setting
## decides a session's crowd; a client's is kept for when they host.
const PED_DENSITY_NAMES: Array[String] = ["LOW", "MEDIUM", "HIGH"]
const PED_DENSITY_SCALES: Array[int] = [1, 2, 3]
const PED_LOW := 0
const PED_MEDIUM := 1
const PED_HIGH := 2
const PED_DENSITY_DEFAULT := PED_MEDIUM
var ped_density: int = PED_DENSITY_DEFAULT:
	set(value):
		value = clampi(value, 0, PED_DENSITY_NAMES.size() - 1)
		if value == ped_density:
			return
		ped_density = value
		ped_density_changed.emit()
## Graphics API the player picked: "vulkan" or "d3d12". It applies at the
## next start ([GraphicsApi]); [method GraphicsApi.running] is the live one.
var render_driver: String = GraphicsApi.VULKAN:
	set(value):
		render_driver = GraphicsApi.sanitize(value)
## One-time title-screen line after the API was switched for the player
## ([method take_graphics_notice]).
var graphics_notice := ""
## The game is quitting to start again on [member render_driver].
var relaunching := false

@export_group("Gameplay")
var mouse_sensitivity: float = 0.0022:
	set(value):
		mouse_sensitivity = clampf(value, 0.0002, 0.02)
		gameplay_settings_changed.emit()
## Mouse turn rate of the third-person orbit camera while driving. A
## settings.cfg from before this setting starts it at [member mouse_sensitivity].
var vehicle_camera_sensitivity: float = 0.0022:
	set(value):
		vehicle_camera_sensitivity = clampf(value, 0.0002, 0.02)
		gameplay_settings_changed.emit()
## Crouch key toggles (press to crouch, press again to stand) instead of hold.
var crouch_toggle: bool = false:
	set(value):
		crouch_toggle = value
		gameplay_settings_changed.emit()
## Sprint key toggles (press to run, press again to walk) instead of hold.
## The latch lets go on stopping, crouching, aiming, a car or a seat
## ([method Player._tick_sprint_latch]).
var sprint_toggle: bool = false:
	set(value):
		sprint_toggle = value
		gameplay_settings_changed.emit()
## The inventory key next to a shelf, cabinet, drawer, fridge or safe opens
## its storage window beside the bag ([NearbyStorage]). Off: the plain bag.
var inventory_opens_storage: bool = true:
	set(value):
		inventory_opens_storage = value
		gameplay_settings_changed.emit()
## Settings > Gameplay "Dismemberment": this peer sees limbs come off dead
## bodies ([method CharacterVisual.dismember]). Local only.
var dismemberment: bool = true:
	set(value):
		dismemberment = value
		gameplay_settings_changed.emit()
## Settings range for [member field_of_view]; a saved value outside it
## (older builds allowed 55-105) is clamped on load.
const FOV_MIN := 60.0
const FOV_MAX := 90.0
var field_of_view: float = 75.0:
	set(value):
		field_of_view = clampf(value, FOV_MIN, FOV_MAX)
		gameplay_settings_changed.emit()
## View distance presets in metres: LOW / MEDIUM / HIGH / ULTRA. Every
## client-side draw range (props, street dressing, interiors, NPCs, cars)
## scales by [method view_scale]; the camera's far plane is [method camera_far].
## Only these steps are stored.
const VIEW_DISTANCES: Array[float] = [140.0, 180.0, 220.0, 320.0]
const VIEW_NAMES: Array[String] = ["LOW", "MEDIUM", "HIGH", "ULTRA"]
## HIGH: the look every authored range was tuned at.
const DEFAULT_VIEW_DISTANCE := 220.0
var view_distance: float = DEFAULT_VIEW_DISTANCE:
	set(value):
		view_distance = _sanitize_view(value)
		gameplay_settings_changed.emit()
var head_bob_scale: float = 2.0:
	set(value):
		head_bob_scale = clampf(value, 0.0, 2.0)
		gameplay_settings_changed.emit()
## Scales gun / swing camera kick only. Head bob uses [member head_bob_scale].
var camera_shake_scale: float = 1.0:
	set(value):
		camera_shake_scale = clampf(value, 0.0, 2.0)
		gameplay_settings_changed.emit()
var invert_look_y: bool = false
@export_group("Controller")
## Right stick turn rate, a multiplier on [constant Pad.LOOK_YAW_SPEED].
const PAD_LOOK_MIN := 0.3
const PAD_LOOK_MAX := 3.0
var pad_look_sensitivity: float = 1.0:
	set(value):
		pad_look_sensitivity = clampf(value, PAD_LOOK_MIN, PAD_LOOK_MAX)
		gameplay_settings_changed.emit()
## Right stick up looks down. Separate from the mouse's [member invert_look_y].
var pad_invert_y: bool = false:
	set(value):
		pad_invert_y = value
		gameplay_settings_changed.emit()
## Controller rumble on shots and hits ([method Pad.rumble]).
var pad_vibration: bool = true:
	set(value):
		pad_vibration = value
		gameplay_settings_changed.emit()
var ui_juice_enabled: bool = true
## Settings > UI > Crosshair: off hides the HUD's aim dot ([method
## Hud._crosshair_allowed]); hit markers still show. Saved as
## `game/show_crosshair` (a settings.cfg without the key shows it).
var show_crosshair: bool = true:
	set(value):
		if value == show_crosshair:
			return
		show_crosshair = value
		ui_settings_changed.emit()
## Settings > VIDEO > UI Scale: the whole 2D UI (HUD, windows, menus, cards,
## chat, the loading card) grows or shrinks as one, through the root window's
## [member Window.content_scale_factor] on top of the canvas_items stretch
## (the UI already follows the window's height from its 1280x720 base, so 1.0
## looks the same at 720p, 1080p and 1440p). [Boot] keeps the 3D view's
## resolution off it. Clamped to [constant UI_SCALE_MIN] .. [constant
## UI_SCALE_MAX] in [constant UI_SCALE_STEP] steps: past them the HUD corners
## and the windows start to meet on a 16:9 screen. Saved as `game/ui_scale`.
const UI_SCALE_MIN := 0.8
const UI_SCALE_MAX := 1.2
const UI_SCALE_STEP := 0.05
var ui_scale: float = 1.0:
	set(value):
		var clamped := clamp_ui_scale(value)
		if is_equal_approx(clamped, ui_scale):
			return
		ui_scale = clamped
		_apply_ui_scale()
		ui_scale_changed.emit(ui_scale)
## Settings "Debug Tools": the Debug menu key (F3) opens the debug window.
## Off by default and for a settings.cfg without the key. Smoke tests, probes
## and scripts open the window and call [Dev] directly, without it.
var debug_tools: bool = false:
	set(value):
		if value == debug_tools:
			return
		debug_tools = value
		debug_tools_changed.emit(value)
## Settings > MODS "Ask before turning on mods that run code" (on by
## default). Off: a mod that runs code and that Mod Guard found nothing in
## turns on without the consent prompt (the prompt's "Don't show this again"
## turns it off). Mods with Mod Guard findings always ask; blocked ones stay
## off ([method MenuModsWindow.asks_first]). Saved as `mods/ask_code`.
var mods_ask_code: bool = true
## Highlight colour for the classic-look UI (Mission Planner, dialogue,
## objective chat lines, key-hint titles). Game windows stay monochrome.
var ui_accent: Color = UIThemeClassic.DEFAULT_ACCENT:
	set(value):
		ui_accent = Color(value, 1.0)
		UIThemeClassic.set_accent(ui_accent)
		ui_settings_changed.emit()
## Master bus: scales every other volume.
var master_volume: float = 1.0:
	set(value):
		master_volume = clampf(value, 0.0, 1.0)
		_apply_audio()
		audio_settings_changed.emit()
var sfx_volume: float = 0.5:
	set(value):
		sfx_volume = clampf(value, 0.0, 1.0)
		_apply_audio()
		audio_settings_changed.emit()
var ui_volume: float = 1.0:
	set(value):
		ui_volume = clampf(value, 0.0, 1.0)
		_apply_audio()
		audio_settings_changed.emit()
## Music bus: title, heist / WANTED tracks and the iPod; radios, shop radios
## and car stereos play on it too ([constant RADIO_BUS]).
var music_volume: float = 0.1:
	set(value):
		music_volume = clampf(value, 0.0, 1.0)
		_apply_audio()
		audio_settings_changed.emit()
var ambience_volume: float = 0.8:
	set(value):
		ambience_volume = clampf(value, 0.0, 1.0)
		_apply_audio()
		audio_settings_changed.emit()
## True for a player's launch ([method fullscreen_by_default]); a fresh
## settings.cfg, and one saved before 0.14.8 (which stored windowed for
## everyone), start fullscreen.
var fullscreen: bool = fullscreen_by_default():
	set(value):
		fullscreen = value
		_apply_window_mode()
var player_name: String = "Tenant"
## Settings > GAMEPLAY > Language: a [constant Loc.LOCALES] code, or "" to
## follow the OS language (English when the game doesn't ship it). Saved as
## `game/language`; applies at once ([Loc.apply]). `--locale=<code>` picks one
## for a run without saving it, `--pseudo-locale` shows every extracted string
## as «Ŝtríñg» (finding untranslated text).
var language: String = "":
	set(value):
		language = value if value in Loc.LOCALES else ""
		_apply_language()
var _locale_override := false
var _saved_language := ""
## HOST SESSION's LOBBY choice, remembered: false is FRIENDS ONLY (a fresh
## install), true is PUBLIC (listed in FIND SESSIONS for every HOOD player).
var lobby_public := false
## Last household slot the host picked (1-4). 0 means none yet.
var save_slot: int = 0
var seen_tips: PackedStringArray = PackedStringArray()
## Quests the player untracked on the Quests tab (tracker entry ids): off the
## HUD tracker and the pins, still running. Local only ([method QuestLog.set_tracked]).
var untracked_quests: PackedStringArray = PackedStringArray()
## Places the player marked on the map: {key, kind, id, title, at}. Local only
## ([PlaceMarks]).
var place_marks: Array = []
## Stable id written into the host's household save. Format `local:<uuid>` now;
## Steam sessions will switch this to `steam:<id64>` without changing the save
## layout. Do not persist a command-line override.
var account_id: String = ""
var _account_override := false
## `--view-distance=` on the command line: used for this run, never saved.
var _view_override := false
var _saved_view_distance := DEFAULT_VIEW_DISTANCE
## `--shadows=` on the command line: used for this run, never saved.
var _shadows_override := false
var _saved_shadows := ShadowQuality.DEFAULT
## `--ped-density=` on the command line: used for this run, never saved.
var _ped_density_override := false
var _saved_ped_density := PED_DENSITY_DEFAULT
## `--debug-tools` on the command line: F3 works this run, never saved.
var _debug_tools_override := false

## Default bindings, mirrored from project.godot. Used only to repair a missing
## action at runtime.
const DEFAULT_KEYS := {
	"move_forward": [KEY_W],
	"move_back": [KEY_S],
	"move_left": [KEY_A],
	"move_right": [KEY_D],
	"jump": [KEY_SPACE],
	"sprint": [KEY_SHIFT],
	"crouch": [KEY_CTRL],
	"interact": [KEY_E],
	"reload": [KEY_R],
	"toggle_inventory": [KEY_TAB],
	"toggle_phone": [KEY_Q],
	"holster_weapon": [KEY_X],
	"drag_body": [KEY_F],
	"customize_store": [KEY_F],
	"car_radio": [KEY_R],
	"car_flip": [KEY_T],
	"car_unstuck": [KEY_P],
	"drop_item": [KEY_G],
	"toggle_build": [KEY_B],
	"build_rotate": [KEY_R],
	"build_destroy_mode": [KEY_X],
	"ui_pause": [KEY_ESCAPE],
	"debug_menu": [KEY_F3],
	"toggle_hud": [KEY_F4],
	"toggle_map": [KEY_M],
	"toggle_camera": [KEY_F1],
	"toggle_chat": [KEY_ENTER, KEY_KP_ENTER],
	"hotbar_1": [KEY_1],
	"hotbar_2": [KEY_2],
	"hotbar_3": [KEY_3],
	"hotbar_4": [KEY_4],
	"hotbar_5": [KEY_5],
	"hotbar_6": [KEY_6],
}

const DEFAULT_MOUSE := {
	"use_item": [MOUSE_BUTTON_LEFT],
	"alt_use_item": [MOUSE_BUTTON_RIGHT],
	# On a skateboard only (SkateController.handle_input): no aiming there.
	"skate_flip": [MOUSE_BUTTON_RIGHT],
	"ping": [MOUSE_BUTTON_MIDDLE],
	"hotbar_next": [MOUSE_BUTTON_WHEEL_DOWN],
	"hotbar_prev": [MOUSE_BUTTON_WHEEL_UP],
	"car_radio_next": [MOUSE_BUTTON_WHEEL_UP],
	"car_radio_prev": [MOUSE_BUTTON_WHEEL_DOWN],
}

## Keyboard / mouse binds a driver-only action may share with an on-foot one
## (the wheel changes the song behind the wheel and the quick slot on foot):
## binding either never takes the input off the other.
const DRIVER_SHARES: Array[String] = ["car_radio_next", "car_radio_prev"]
const FOOT_SHARES: Array[String] = ["hotbar_next", "hotbar_prev"]

## Xbox layout, mirrored from project.godot. A row is `[JOY_BUTTON_*]` or
## `[JOY_AXIS_*, direction]`. Several actions share a button where their
## contexts never meet (D-pad up: ping on foot, radio in a car, rotate in
## build mode; LB / RB: quick slots, or the song for the driver; B: crouch, or
## flip a car upright from inside; D-pad left: drop on foot, I'm stuck in a
## car); X is interact and, with nothing to interact with, reload.
## Menus use a virtual cursor ([Pad]), not these.
const DEFAULT_PAD := {
	"move_forward": [[JOY_AXIS_LEFT_Y, -1.0]],
	"move_back": [[JOY_AXIS_LEFT_Y, 1.0]],
	"move_left": [[JOY_AXIS_LEFT_X, -1.0]],
	"move_right": [[JOY_AXIS_LEFT_X, 1.0]],
	"look_up": [[JOY_AXIS_RIGHT_Y, -1.0]],
	"look_down": [[JOY_AXIS_RIGHT_Y, 1.0]],
	"look_left": [[JOY_AXIS_RIGHT_X, -1.0]],
	"look_right": [[JOY_AXIS_RIGHT_X, 1.0]],
	"jump": [[JOY_BUTTON_A]],
	"crouch": [[JOY_BUTTON_B]],
	"interact": [[JOY_BUTTON_X]],
	"reload": [[JOY_BUTTON_X]],
	"toggle_inventory": [[JOY_BUTTON_Y]],
	"hotbar_prev": [[JOY_BUTTON_LEFT_SHOULDER]],
	"hotbar_next": [[JOY_BUTTON_RIGHT_SHOULDER]],
	"alt_use_item": [[JOY_AXIS_TRIGGER_LEFT, 1.0]],
	"skate_flip": [[JOY_AXIS_TRIGGER_LEFT, 1.0]],
	"use_item": [[JOY_AXIS_TRIGGER_RIGHT, 1.0]],
	"drive_brake": [[JOY_AXIS_TRIGGER_LEFT, 1.0]],
	"drive_gas": [[JOY_AXIS_TRIGGER_RIGHT, 1.0]],
	"sprint": [[JOY_BUTTON_LEFT_STICK]],
	"car_horn": [[JOY_BUTTON_LEFT_STICK]],
	"toggle_camera": [[JOY_BUTTON_RIGHT_STICK]],
	"ping": [[JOY_BUTTON_DPAD_UP]],
	"car_radio": [[JOY_BUTTON_DPAD_UP]],
	"car_radio_next": [[JOY_BUTTON_RIGHT_SHOULDER]],
	"car_radio_prev": [[JOY_BUTTON_LEFT_SHOULDER]],
	"build_rotate": [[JOY_BUTTON_DPAD_UP]],
	"holster_weapon": [[JOY_BUTTON_DPAD_DOWN]],
	"build_destroy_mode": [[JOY_BUTTON_DPAD_DOWN]],
	"car_siren": [[JOY_BUTTON_DPAD_DOWN]],
	"car_flip": [[JOY_BUTTON_B]],
	"car_unstuck": [[JOY_BUTTON_DPAD_LEFT]],
	"drop_item": [[JOY_BUTTON_DPAD_LEFT]],
	"drag_body": [[JOY_BUTTON_DPAD_RIGHT]],
	"customize_store": [[JOY_BUTTON_DPAD_RIGHT]],
	"toggle_build": [[JOY_BUTTON_DPAD_RIGHT]],
	"toggle_phone": [[JOY_BUTTON_BACK]],
	"ui_pause": [[JOY_BUTTON_START]],
	"toggle_map": [[JOY_BUTTON_MISC1]],
}

## Actions with no controller default: number keys (LB / RB cycle the
## slots), chat (needs a keyboard), the HUD toggle and the debug menu.
const PAD_EXEMPT: Array[String] = [
	"hotbar_1", "hotbar_2", "hotbar_3", "hotbar_4", "hotbar_5", "hotbar_6",
	"toggle_chat", "toggle_hud", "debug_menu",
]

## Actions the keybind window can remaps. `ui_pause` stays Escape / Start.
const BINDABLE: Array[String] = [
	"move_forward", "move_back", "move_left", "move_right",
	"look_up", "look_down", "look_left", "look_right",
	"jump", "sprint", "crouch",
	"interact", "reload", "toggle_inventory", "toggle_phone", "drop_item",
	"use_item", "alt_use_item", "ping", "holster_weapon", "drag_body", "customize_store",
	"drive_gas", "drive_brake", "car_horn", "car_siren", "car_radio",
	"car_radio_next", "car_radio_prev", "car_flip", "car_unstuck", "skate_flip",
	"toggle_build", "build_rotate", "build_destroy_mode",
	"hotbar_1", "hotbar_2", "hotbar_3", "hotbar_4", "hotbar_5", "hotbar_6",
	"hotbar_next", "hotbar_prev",
	"debug_menu", "toggle_hud", "toggle_map", "toggle_camera", "toggle_chat",
]

const BIND_LABELS := {
	"move_forward": "Move forward",
	"move_back": "Move back",
	"move_left": "Move left",
	"move_right": "Move right",
	"look_up": "Look up",
	"look_down": "Look down",
	"look_left": "Look left",
	"look_right": "Look right",
	"jump": "Jump / brake",
	"sprint": "Sprint",
	"crouch": "Crouch",
	"interact": "Interact",
	"reload": "Reload",
	"toggle_inventory": "Inventory",
	"toggle_phone": "Phone",
	"drop_item": "Drop item",
	"use_item": "Use / fire",
	"alt_use_item": "Aim / alt use",
	"ping": "Ping",
	"holster_weapon": "Holster / put away",
	"drag_body": "Drag body",
	"customize_store": "Customize store",
	"drive_gas": "Gas",
	"drive_brake": "Brake / reverse",
	"car_horn": "Horn",
	"car_siren": "Siren",
	"car_radio": "Car radio",
	"car_radio_next": "Next song",
	"car_radio_prev": "Previous song",
	"car_flip": "Flip car upright",
	"car_unstuck": "I'm stuck (in a car)",
	"skate_flip": "Kickflip (skateboard)",
	"toggle_build": "Build mode",
	"build_rotate": "Rotate ghost",
	"build_destroy_mode": "Destroy mode",
	"hotbar_1": "Hotbar 1",
	"hotbar_2": "Hotbar 2",
	"hotbar_3": "Hotbar 3",
	"hotbar_4": "Hotbar 4",
	"hotbar_5": "Hotbar 5",
	"hotbar_6": "Hotbar 6",
	"hotbar_next": "Hotbar next",
	"hotbar_prev": "Hotbar previous",
	"debug_menu": "Debug menu",
	"toggle_hud": "Toggle HUD",
	"toggle_map": "Map",
	"toggle_camera": "Camera view",
	"toggle_chat": "Chat",
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_input_actions()
	_ensure_audio_buses()
	Loc.install()
	load_settings()
	_apply_locale_override()
	_apply_account_override()
	_apply_view_override()
	_apply_shadows_override()
	_apply_ped_density_override()
	_debug_tools_override = OS.get_cmdline_user_args().has("--debug-tools")
	ensure_account_id()
	_apply_frame_pacing()
	_apply_audio()
	_apply_window_mode()
	_apply_ui_scale()


func _ensure_input_actions() -> void:
	for action: String in DEFAULT_KEYS:
		_fill_key_action(action, DEFAULT_KEYS[action], false)
	for action: String in DEFAULT_MOUSE:
		_fill_mouse_action(action, DEFAULT_MOUSE[action], false)
	for action: String in DEFAULT_PAD:
		_fill_pad_action(action, DEFAULT_PAD[action], false)


## A controller event from a [constant DEFAULT_PAD] row, for any pad
## (device -1, like project.godot's; a new event is device 0, the first pad only).
static func pad_event_from(row: Array) -> InputEvent:
	if row.size() >= 2:
		var motion := InputEventJoypadMotion.new()
		motion.device = -1
		motion.axis = int(row[0]) as JoyAxis
		motion.axis_value = 1.0 if float(row[1]) > 0.0 else -1.0
		return motion
	var button := InputEventJoypadButton.new()
	button.device = -1
	button.button_index = int(row[0]) as JoyButton
	return button


static func is_pad_event(event: InputEvent) -> bool:
	return event is InputEventJoypadButton or event is InputEventJoypadMotion


## Fills [param action]'s controller events (only those; keys and mouse stay).
func _fill_pad_action(action: String, rows: Array, replace: bool) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	if replace:
		for event: InputEvent in InputMap.action_get_events(action):
			if is_pad_event(event):
				InputMap.action_erase_event(action, event)
	if pad_event(action) == null:
		for row: Array in rows:
			InputMap.action_add_event(action, pad_event_from(row))


func _fill_key_action(action: String, keycodes: Array, replace: bool) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	if replace:
		InputMap.action_erase_events(action)
	if InputMap.action_get_events(action).is_empty():
		for keycode: int in keycodes:
			var ev := InputEventKey.new()
			ev.physical_keycode = keycode
			InputMap.action_add_event(action, ev)


func _fill_mouse_action(action: String, buttons: Array, replace: bool) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	if replace:
		InputMap.action_erase_events(action)
	if InputMap.action_get_events(action).is_empty():
		for button: int in buttons:
			var ev := InputEventMouseButton.new()
			ev.button_index = button
			InputMap.action_add_event(action, ev)


func _write_keybinds(cfg: ConfigFile) -> void:
	for action: String in BINDABLE:
		var packed: Array = []
		if InputMap.has_action(action):
			for event: InputEvent in InputMap.action_get_events(action):
				var row := _encode_event(event)
				if not row.is_empty():
					packed.append(row)
		cfg.set_value("binds", action, packed)
	# A controller bind taken by another action stays unbound after a restart.
	var pad_unbound := PackedStringArray()
	for action: String in DEFAULT_PAD:
		if BINDABLE.has(action) and pad_event(action) == null:
			pad_unbound.append(action)
	cfg.set_value("binds", "pad_unbound", pad_unbound)


func _read_keybinds(cfg: ConfigFile) -> void:
	if not cfg.has_section("binds"):
		return
	for action: String in BINDABLE:
		if not cfg.has_section_key("binds", action):
			continue
		var packed: Variant = cfg.get_value("binds", action, [])
		if typeof(packed) != TYPE_ARRAY:
			continue
		if not InputMap.has_action(action):
			InputMap.add_action(action, 0.2)
		InputMap.action_erase_events(action)
		for row: Variant in packed:
			var event := _decode_event(row)
			if event != null:
				InputMap.action_add_event(action, event)
	# A settings.cfg from before controller support saved keys only: the
	# controller defaults stay.
	var pad_unbound: Variant = cfg.get_value("binds", "pad_unbound", PackedStringArray())
	for action: String in DEFAULT_PAD:
		if not (pad_unbound is PackedStringArray and (pad_unbound as PackedStringArray).has(action)):
			_fill_pad_action(action, DEFAULT_PAD[action], false)


func _encode_event(event: InputEvent) -> Dictionary:
	if event is InputEventKey:
		var key := event as InputEventKey
		var code := key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
		return {"t": "key", "k": code}
	if event is InputEventMouseButton:
		return {"t": "mouse", "b": (event as InputEventMouseButton).button_index}
	if event is InputEventJoypadButton:
		return {"t": "pad", "b": (event as InputEventJoypadButton).button_index}
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		return {"t": "axis", "a": motion.axis, "v": 1 if motion.axis_value > 0.0 else -1}
	return {}


func _decode_event(row: Variant) -> InputEvent:
	if typeof(row) != TYPE_DICTIONARY:
		return null
	var data: Dictionary = row
	match String(data.get("t", "")):
		"key":
			var ev := InputEventKey.new()
			ev.physical_keycode = int(data.get("k", 0))
			return ev
		"mouse":
			var ev := InputEventMouseButton.new()
			ev.button_index = int(data.get("b", 0)) as MouseButton
			return ev
		"pad":
			return pad_event_from([int(data.get("b", 0))])
		"axis":
			return pad_event_from([int(data.get("a", 0)), float(data.get("v", 1))])
	return null


# --------------------------------------------------------------------------
# Persistence
# --------------------------------------------------------------------------

## [param path] is for tests; the game always uses [constant SETTINGS_PATH].
func save_settings(path: String = SETTINGS_PATH) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("video", "pixel_shrink", pixel_shrink)
	cfg.set_value("video", "dither_enabled", dither_enabled)
	cfg.set_value("video", "max_fps", max_fps)
	cfg.set_value("video", "vsync_enabled", vsync_enabled)
	cfg.set_value("video", VSYNC_CHOSEN_KEY, true)
	cfg.set_value("video", "fullscreen", fullscreen)
	cfg.set_value("video", FULLSCREEN_CHOSEN_KEY, true)
	cfg.set_value("video", "render_driver", render_driver)
	cfg.set_value("video", "shadows", ShadowQuality.NAMES[_saved_shadows if _shadows_override else shadows])
	cfg.set_value("video", "ped_density", PED_DENSITY_NAMES[_saved_ped_density if _ped_density_override else ped_density])
	cfg.set_value("game", "mouse_sensitivity", mouse_sensitivity)
	cfg.set_value("game", "vehicle_camera_sensitivity", vehicle_camera_sensitivity)
	cfg.set_value("game", "crouch_toggle", crouch_toggle)
	cfg.set_value("game", "sprint_toggle", sprint_toggle)
	cfg.set_value("game", "inventory_opens_storage", inventory_opens_storage)
	cfg.set_value("game", "dismemberment", dismemberment)
	cfg.set_value("game", "field_of_view", field_of_view)
	cfg.set_value("game", "view_distance", _saved_view_distance if _view_override else view_distance)
	cfg.set_value("game", "head_bob_scale", head_bob_scale)
	cfg.set_value("game", "camera_shake_scale", camera_shake_scale)
	cfg.set_value("game", "invert_look_y", invert_look_y)
	cfg.set_value("controller", "look_sensitivity", pad_look_sensitivity)
	cfg.set_value("controller", "invert_y", pad_invert_y)
	cfg.set_value("controller", "vibration", pad_vibration)
	cfg.set_value("game", "ui_juice_enabled", ui_juice_enabled)
	cfg.set_value("game", "show_crosshair", show_crosshair)
	cfg.set_value("game", "ui_scale", ui_scale)
	cfg.set_value("game", "debug_tools", debug_tools)
	cfg.set_value("mods", "ask_code", mods_ask_code)
	cfg.set_value("game", "ui_accent", ui_accent.to_html(false))
	cfg.set_value("game", "master_volume", master_volume)
	cfg.set_value("game", "sfx_volume", sfx_volume)
	cfg.set_value("game", "ui_volume", ui_volume)
	cfg.set_value("game", "music_volume", music_volume)
	cfg.set_value("game", "ambience_volume", ambience_volume)
	cfg.set_value("game", "player_name", player_name)
	cfg.set_value("game", "language", _saved_language if _locale_override else language)
	cfg.set_value("game", "lobby_public", lobby_public)
	cfg.set_value("game", "save_slot", save_slot)
	cfg.set_value("game", "seen_tips", seen_tips)
	cfg.set_value("game", "untracked_quests", untracked_quests)
	cfg.set_value("game", "place_marks", place_marks)
	if not _account_override and account_id != "":
		cfg.set_value("game", "account_id", account_id)
	_write_keybinds(cfg)
	cfg.save(path)


func load_settings(path: String = SETTINGS_PATH) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	var shrink: Variant = cfg.get_value("video", "pixel_shrink", pixel_shrink)
	# The setter clamps (1/1 .. 1/PIXEL_SHRINK_MAX); a non-number keeps the default.
	pixel_shrink = int(shrink) if shrink is int or shrink is float else pixel_shrink
	dither_enabled = cfg.get_value("video", "dither_enabled", dither_enabled)
	max_fps = int(cfg.get_value("video", "max_fps", max_fps))
	# Before 0.14.15 every file saved VSync off (the old default): such a file
	# starts with VSync on once, then the player's own choice is kept.
	vsync_enabled = vsync_from(cfg)
	# Before 0.14.8 every first launch saved windowed: such a file starts
	# fullscreen once, then the player's own choice is kept.
	fullscreen = fullscreen_from(cfg)
	render_driver = String(cfg.get_value("video", "render_driver", render_driver))
	shadows = ShadowQuality.parse(str(cfg.get_value("video", "shadows", ShadowQuality.NAMES[shadows])))
	ped_density = parse_ped_density(str(cfg.get_value("video", "ped_density", PED_DENSITY_NAMES[ped_density])))
	mouse_sensitivity = cfg.get_value("game", "mouse_sensitivity", mouse_sensitivity)
	vehicle_camera_sensitivity = float(cfg.get_value("game", "vehicle_camera_sensitivity", mouse_sensitivity))
	crouch_toggle = bool(cfg.get_value("game", "crouch_toggle", crouch_toggle))
	sprint_toggle = bool(cfg.get_value("game", "sprint_toggle", sprint_toggle))
	inventory_opens_storage = bool(cfg.get_value("game", "inventory_opens_storage", inventory_opens_storage))
	dismemberment = bool(cfg.get_value("game", "dismemberment", dismemberment))
	field_of_view = cfg.get_value("game", "field_of_view", field_of_view)
	view_distance = cfg.get_value("game", "view_distance", view_distance)
	head_bob_scale = cfg.get_value("game", "head_bob_scale", head_bob_scale)
	camera_shake_scale = cfg.get_value("game", "camera_shake_scale", camera_shake_scale)
	invert_look_y = cfg.get_value("game", "invert_look_y", invert_look_y)
	pad_look_sensitivity = float(cfg.get_value("controller", "look_sensitivity", pad_look_sensitivity))
	pad_invert_y = bool(cfg.get_value("controller", "invert_y", pad_invert_y))
	pad_vibration = bool(cfg.get_value("controller", "vibration", pad_vibration))
	ui_juice_enabled = cfg.get_value("game", "ui_juice_enabled", ui_juice_enabled)
	show_crosshair = bool(cfg.get_value("game", "show_crosshair", true))
	ui_scale = float(cfg.get_value("game", "ui_scale", ui_scale))
	debug_tools = bool(cfg.get_value("game", "debug_tools", false))
	mods_ask_code = bool(cfg.get_value("mods", "ask_code", true))
	var accent_html := String(cfg.get_value("game", "ui_accent", ""))
	if Color.html_is_valid(accent_html):
		ui_accent = Color.html(accent_html)
	master_volume = float(cfg.get_value("game", "master_volume", master_volume))
	sfx_volume = float(cfg.get_value("game", "sfx_volume", sfx_volume))
	ui_volume = float(cfg.get_value("game", "ui_volume", ui_volume))
	music_volume = float(cfg.get_value("game", "music_volume", music_volume))
	ambience_volume = float(cfg.get_value("game", "ambience_volume", ambience_volume))
	player_name = cfg.get_value("game", "player_name", player_name)
	language = String(cfg.get_value("game", "language", ""))
	lobby_public = bool(cfg.get_value("game", "lobby_public", lobby_public))
	save_slot = clampi(int(cfg.get_value("game", "save_slot", save_slot)), 0, 4)
	var tips: Variant = cfg.get_value("game", "seen_tips", PackedStringArray())
	if tips is PackedStringArray:
		seen_tips = tips
	var untracked: Variant = cfg.get_value("game", "untracked_quests", PackedStringArray())
	untracked_quests = untracked if untracked is PackedStringArray else PackedStringArray()
	var marks: Variant = cfg.get_value("game", "place_marks", [])
	place_marks = marks if marks is Array else []
	if not _account_override:
		account_id = String(cfg.get_value("game", "account_id", account_id))
	_read_keybinds(cfg)


## The title screen's one-time line about a forced API switch ([Boot] shows
## it as a toast card once the menu is up), then "".
func take_graphics_notice() -> String:
	var text := graphics_notice
	graphics_notice = ""
	return text


## A clean quit: the start did not crash ([GraphicsApi] crash guard).
func _exit_tree() -> void:
	GraphicsApi.clear_flag()
	Loc.uninstall()


## One-time tutorial cards this machine already showed ([TipWindow]).
func has_seen_tip(id: StringName) -> bool:
	return seen_tips.has(String(id))


func mark_tip_seen(id: StringName) -> void:
	if has_seen_tip(id):
		return
	seen_tips.append(String(id))
	save_settings()


func reset_tips() -> void:
	if seen_tips.is_empty():
		return
	seen_tips = PackedStringArray()
	save_settings()


## Steam-ready identity. Always `provider:value` so a later Steam session can
## swap `local:` for `steam:` without rewriting how the host indexes tenants.
func ensure_account_id() -> String:
	if not _account_override:
		var steam_id := _steam_account_id()
		if steam_id != "" and account_id != steam_id:
			account_id = steam_id
			save_settings()
			return account_id
	if account_id.strip_edges() != "":
		return account_id
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	account_id = "local:%d-%08x" % [int(Time.get_unix_time_from_system()), rng.randi()]
	save_settings()
	return account_id


func _steam_account_id() -> String:
	if not ClassDB.class_exists("Steam"):
		return ""
	if not Steam.isSteamRunning() or not Steam.loggedOn():
		return ""
	var sid: int = Steam.getSteamID()
	if sid == 0:
		return ""
	return "steam:%d" % sid


## False for a bindable action whose mechanic is switched off for now (its
## row stays out of Settings > Keybinds; the binding itself is kept).
static func bind_shown(action: String) -> bool:
	if action == "drag_body":
		return CarryController.BODY_DRAG_ENABLED
	return true


func bind_label(action: String) -> String:
	return String(BIND_LABELS.get(action, action.replace("_", " ").capitalize()))


## The first keyboard / mouse event of [param action], or null.
func action_event(action: String) -> InputEvent:
	if not InputMap.has_action(action):
		return null
	for event: InputEvent in InputMap.action_get_events(action):
		if not is_pad_event(event):
			return event
	return null


## The first controller event of [param action], or null.
func pad_event(action: String) -> InputEvent:
	if not InputMap.has_action(action):
		return null
	for event: InputEvent in InputMap.action_get_events(action):
		if is_pad_event(event):
			return event
	return null


## Both actions answer the same controller input (a shared button like X for
## interact and reload).
func pad_shared(a: String, b: String) -> bool:
	return events_match(pad_event(a), pad_event(b))


const PAD_BUTTON_NAMES := {
	JOY_BUTTON_A: "A", JOY_BUTTON_B: "B", JOY_BUTTON_X: "X", JOY_BUTTON_Y: "Y",
	JOY_BUTTON_BACK: "View", JOY_BUTTON_GUIDE: "Guide", JOY_BUTTON_START: "Start",
	JOY_BUTTON_LEFT_STICK: "LS click", JOY_BUTTON_RIGHT_STICK: "RS click",
	JOY_BUTTON_LEFT_SHOULDER: "LB", JOY_BUTTON_RIGHT_SHOULDER: "RB",
	JOY_BUTTON_DPAD_UP: "D-pad up", JOY_BUTTON_DPAD_DOWN: "D-pad down",
	JOY_BUTTON_DPAD_LEFT: "D-pad left", JOY_BUTTON_DPAD_RIGHT: "D-pad right",
	JOY_BUTTON_MISC1: "Share",
}


## Keys are bound by position. A letter reads as the letter printed there on
## this keyboard: on AZERTY the phone key (QWERTY Q) shows A, the key that
## really opens it, not Q (which walks left there).
static func layout_letter(physical: Key) -> Key:
	if physical < KEY_A or physical > KEY_Z or DisplayServer.get_name() == "headless":
		return physical
	var printed := DisplayServer.keyboard_get_keycode_from_physical(physical)
	return printed if printed >= KEY_A and printed <= KEY_Z else physical


func format_event(event: InputEvent) -> String:
	if event == null:
		return "Unbound"
	if event is InputEventJoypadButton:
		var index := (event as InputEventJoypadButton).button_index
		return String(PAD_BUTTON_NAMES.get(index, "Button %d" % index))
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		var up := motion.axis_value < 0.0
		match motion.axis:
			JOY_AXIS_LEFT_X:
				return "LS left" if up else "LS right"
			JOY_AXIS_LEFT_Y:
				return "LS up" if up else "LS down"
			JOY_AXIS_RIGHT_X:
				return "RS left" if up else "RS right"
			JOY_AXIS_RIGHT_Y:
				return "RS up" if up else "RS down"
			JOY_AXIS_TRIGGER_LEFT:
				return "LT"
			JOY_AXIS_TRIGGER_RIGHT:
				return "RT"
		return "Axis %d" % motion.axis
	if event is InputEventKey:
		var key := event as InputEventKey
		var code := key.keycode
		if key.physical_keycode != KEY_NONE:
			code = layout_letter(key.physical_keycode)
		var text := OS.get_keycode_string(code)
		return text if text != "" else "Key"
	if event is InputEventMouseButton:
		match (event as InputEventMouseButton).button_index:
			MOUSE_BUTTON_LEFT:
				return "Left Mouse"
			MOUSE_BUTTON_RIGHT:
				return "Right Mouse"
			MOUSE_BUTTON_MIDDLE:
				return "Middle Mouse"
			MOUSE_BUTTON_WHEEL_UP:
				return "Wheel Up"
			MOUSE_BUTTON_WHEEL_DOWN:
				return "Wheel Down"
			MOUSE_BUTTON_XBUTTON1:
				return "Mouse 4"
			MOUSE_BUTTON_XBUTTON2:
				return "Mouse 5"
	return "Unknown"


## Binds [param event] to [param action], replacing only the same kind of
## input (a key or mouse button replaces the keyboard bind, a controller input
## the controller bind). Other actions on that input keep it: both answer it
## ([method bind_conflicts] lists them first, Settings asks).
func set_action_event(action: String, event: InputEvent) -> void:
	if action.is_empty() or event == null or action == "ui_pause":
		return
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	var pad := is_pad_event(event)
	for existing: InputEvent in InputMap.action_get_events(action):
		if is_pad_event(existing) == pad:
			InputMap.action_erase_event(action, existing)
	InputMap.action_add_event(action, _bind_copy(event))


## [param event] as stored in the input map: any device, full axis, released.
static func _bind_copy(event: InputEvent) -> InputEvent:
	var copy := event.duplicate() as InputEvent
	copy.device = -1
	if copy is InputEventJoypadMotion:
		var motion := copy as InputEventJoypadMotion
		motion.axis_value = 1.0 if motion.axis_value > 0.0 else -1.0
	if copy is InputEventJoypadButton:
		(copy as InputEventJoypadButton).pressed = false
	return copy


## Bindable actions other than [param action] already on [param event] (same
## kind of input) that may not share it ([method may_share]).
func bind_conflicts(action: String, event: InputEvent) -> PackedStringArray:
	var out := PackedStringArray()
	if event == null:
		return out
	var pad := is_pad_event(event)
	for other: String in BINDABLE:
		if other == action or not InputMap.has_action(other) or may_share(action, other, pad):
			continue
		for existing: InputEvent in InputMap.action_get_events(other):
			if is_pad_event(existing) == pad and events_match(existing, event):
				out.append(other)
				break
	return out


## The actions [param action]'s keyboard / mouse ([param pad] false) or
## controller binds clash with ([method bind_conflicts]); Settings reads them red.
func bind_conflicts_of(action: String, pad: bool) -> PackedStringArray:
	var out := PackedStringArray()
	if not InputMap.has_action(action):
		return out
	for event: InputEvent in InputMap.action_get_events(action):
		if is_pad_event(event) != pad:
			continue
		for other: String in bind_conflicts(action, event):
			if not out.has(other):
				out.append(other)
	return out


## Every bindable action whose keyboard / mouse ([param pad] false) or
## controller bind clashes with another's (action -> true): the actions
## [method bind_conflicts_of] gives a non-empty answer for, found in one pass
## over the input map. Settings tints every bind row from it when it opens;
## asking per row read the whole input map once per pair of actions (27 ms a
## time on the dev PC).
func bind_clashes(pad: bool) -> Dictionary:
	var names: Array[String] = []
	var events: Array[Array] = []
	for action: String in BINDABLE:
		if not InputMap.has_action(action):
			continue
		var mine: Array[InputEvent] = []
		for event: InputEvent in InputMap.action_get_events(action):
			if is_pad_event(event) == pad:
				mine.append(event)
		if not mine.is_empty():
			names.append(action)
			events.append(mine)
	var out := {}
	for i in names.size():
		for j in range(i + 1, names.size()):
			var hit := false
			for a: InputEvent in events[i]:
				for b: InputEvent in events[j]:
					if events_match(a, b):
						hit = true
						break
				if hit:
					break
			if hit and not may_share(names[i], names[j], pad):
				out[names[i]] = true
				out[names[j]] = true
	return out


## [param a] and [param b] may keep the same input without a clash: their
## defaults share it (contexts never meet), or [method shares_input].
static func may_share(a: String, b: String, pad: bool) -> bool:
	if pad:
		return pad_shares(a, b)
	if shares_input(a, b):
		return true
	for table: Dictionary in [DEFAULT_KEYS, DEFAULT_MOUSE]:
		for value: int in table.get(a, []):
			if (table.get(b, []) as Array).has(value):
				return true
	return false


## [param a] and [param b] may keep the same controller input: their defaults
## share one (contexts never meet), or [method shares_input].
static func pad_shares(a: String, b: String) -> bool:
	if shares_input(a, b):
		return true
	var ra: Array = DEFAULT_PAD.get(a, [])
	var rb: Array = DEFAULT_PAD.get(b, [])
	return not ra.is_empty() and not rb.is_empty() and ra[0] == rb[0]


func reset_keybinds() -> void:
	for action: String in BINDABLE:
		if InputMap.has_action(action):
			InputMap.action_erase_events(action)
	for action: String in DEFAULT_KEYS:
		_fill_key_action(action, DEFAULT_KEYS[action], true)
	for action: String in DEFAULT_MOUSE:
		_fill_mouse_action(action, DEFAULT_MOUSE[action], true)
	for action: String in DEFAULT_PAD:
		_fill_pad_action(action, DEFAULT_PAD[action], true)


## [param a] and [param b] may keep the same keyboard / mouse input
## ([constant DRIVER_SHARES], [constant FOOT_SHARES]).
static func shares_input(a: String, b: String) -> bool:
	return (DRIVER_SHARES.has(a) and FOOT_SHARES.has(b)) \
		or (DRIVER_SHARES.has(b) and FOOT_SHARES.has(a))


func events_match(a: InputEvent, b: InputEvent) -> bool:
	if a is InputEventKey and b is InputEventKey:
		var ak := a as InputEventKey
		var bk := b as InputEventKey
		var ac := ak.physical_keycode if ak.physical_keycode != KEY_NONE else ak.keycode
		var bc := bk.physical_keycode if bk.physical_keycode != KEY_NONE else bk.keycode
		return ac != KEY_NONE and ac == bc
	if a is InputEventMouseButton and b is InputEventMouseButton:
		return (a as InputEventMouseButton).button_index \
			== (b as InputEventMouseButton).button_index
	if a is InputEventJoypadButton and b is InputEventJoypadButton:
		return (a as InputEventJoypadButton).button_index \
			== (b as InputEventJoypadButton).button_index
	if a is InputEventJoypadMotion and b is InputEventJoypadMotion:
		var am := a as InputEventJoypadMotion
		var bm := b as InputEventJoypadMotion
		return am.axis == bm.axis and signf(am.axis_value) == signf(bm.axis_value)
	return false


func fps_limit_label(cap: int) -> String:
	if cap == HALF_REFRESH:
		return "Half refresh (%d FPS)" % effective_fps_cap(cap)
	return "Unlimited" if cap <= 0 else "%d FPS" % cap


## What the frame cap [param cap] (a [constant FPS_LIMITS] step) puts on
## Engine.max_fps: [constant HALF_REFRESH] is half the window's screen refresh
## rate (30 when the rate is unknown, as headless).
func effective_fps_cap(cap: int) -> int:
	if cap != HALF_REFRESH:
		return maxi(cap, 0)
	var hz := -1.0
	if DisplayServer.get_name() != "headless":
		hz = DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen())
	return roundi((hz if hz > 1.0 else 60.0) * 0.5)


## Multiplier for client-side draw ranges: 1.0 at HIGH (the default), below 1
## on LOW / MEDIUM, above on ULTRA. Changes fire [signal gameplay_settings_changed].
func view_scale() -> float:
	return view_distance / DEFAULT_VIEW_DISTANCE


## The player camera's far plane. Never under HIGH's: a nearer far plane
## clipped whole buildings against the sky and saved few draw calls (the
## buildings are a handful of big meshes; the clutter is what costs).
func camera_far() -> float:
	return maxf(view_distance, DEFAULT_VIEW_DISTANCE)


## The Debug menu key may open the debug window: the Settings toggle, or
## `--debug-tools` for this run.
func debug_tools_on() -> bool:
	return debug_tools or _debug_tools_override


## Index into [constant VIEW_NAMES] of the current view distance.
func view_preset() -> int:
	return maxi(VIEW_DISTANCES.find(view_distance), 0)


func _sanitize_view(value: float) -> float:
	var best := DEFAULT_VIEW_DISTANCE
	for step: float in VIEW_DISTANCES:
		if absf(value - step) < absf(value - best):
			best = step
	return best


## `--view-distance=low|medium|high|ultra` (or metres) for benches and look
## checks: applies to this run only, settings.cfg keeps the player's choice.
func _apply_view_override() -> void:
	for arg: String in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if not arg.begins_with("--view-distance="):
			continue
		var value := arg.get_slice("=", 1).strip_edges()
		var index := VIEW_NAMES.find(value.to_upper())
		_saved_view_distance = view_distance
		_view_override = true
		view_distance = VIEW_DISTANCES[index] if index >= 0 else value.to_float()
		return


## `--shadows=off|low|medium|high` for benches and look checks: this run
## only, settings.cfg keeps the player's choice.
func _apply_shadows_override() -> void:
	for arg: String in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if not arg.begins_with("--shadows="):
			continue
		_saved_shadows = shadows
		_shadows_override = true
		shadows = ShadowQuality.parse(arg.get_slice("=", 1))
		return


## Spawn multiplier of [member ped_density]: 1 / 2 / 3.
func ped_density_scale() -> int:
	return PED_DENSITY_SCALES[ped_density]


## LOW / MEDIUM / HIGH (any case) to a [member ped_density] level; anything
## else is the default.
static func parse_ped_density(value: String) -> int:
	var index := PED_DENSITY_NAMES.find(value.strip_edges().to_upper())
	return index if index >= 0 else PED_DENSITY_DEFAULT


## `--ped-density=low|medium|high` for benches and look checks: this run only,
## settings.cfg keeps the player's choice.
func _apply_ped_density_override() -> void:
	for arg: String in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if not arg.begins_with("--ped-density="):
			continue
		_saved_ped_density = ped_density
		_ped_density_override = true
		ped_density = parse_ped_density(arg.get_slice("=", 1))
		return


func _ensure_audio_buses() -> void:
	_ensure_bus(&"Sfx")
	_ensure_bus(&"UI")
	_ensure_bus(&"Music")
	_ensure_bus(&"Ambience")
	# After Music: a bus only sends to one before it.
	_ensure_bus(CAR_RADIO_BUS, &"Music")


func _ensure_bus(bus_name: StringName, send: StringName = &"Master") -> int:
	var idx := AudioServer.get_bus_index(String(bus_name))
	if idx >= 0:
		return idx
	idx = AudioServer.bus_count
	AudioServer.add_bus()
	AudioServer.set_bus_name(idx, String(bus_name))
	AudioServer.set_bus_send(idx, send)
	return idx


func _apply_audio() -> void:
	if Engine.is_editor_hint():
		return
	_ensure_audio_buses()
	_set_bus_linear(&"Master", master_volume)
	_set_bus_linear(&"Sfx", sfx_volume)
	_set_bus_linear(&"UI", ui_volume)
	_set_bus_linear(&"Music", music_volume)
	_set_bus_linear(&"Ambience", ambience_volume)
	# CarRadio sends into Music, so the cabin stereo ends at music_volume ^ CAR_RADIO_CURVE.
	var car_radio := AudioServer.get_bus_index(String(CAR_RADIO_BUS))
	if car_radio >= 0:
		AudioServer.set_bus_volume_db(car_radio, car_radio_gain_db(music_volume))


## Gain of [constant CAR_RADIO_BUS] on top of the Music bus at [param music]
## (the Music slider): [code](CAR_RADIO_CURVE - 1) * linear_to_db(music)[/code],
## +15 dB at the 0.1 default, 0 at 1.0 (Music muted at 0 silences it anyway).
static func car_radio_gain_db(music: float) -> float:
	return 0.0 if music <= 0.001 else (CAR_RADIO_CURVE - 1.0) * linear_to_db(clampf(music, 0.0, 1.0))


func _set_bus_linear(bus_name: StringName, linear: float) -> void:
	var idx := AudioServer.get_bus_index(String(bus_name))
	if idx < 0:
		return
	var level := clampf(linear, 0.0, 1.0)
	AudioServer.set_bus_volume_db(idx, -80.0 if level <= 0.001 else linear_to_db(level))
	AudioServer.set_bus_mute(idx, level <= 0.001)


## Fullscreen is Godot's exclusive mode: the window covers the screen exactly,
## so Windows can flip it straight to the display (no desktop compositor in
## between: less latency, steadier VSync, and G-SYNC / FreeSync with the
## drivers' default "full screen only"). WINDOW_MODE_FULLSCREEN keeps a 1 px
## border on Windows so it stays composited. Popups are embedded, so nothing
## opens a second OS window over it.
## [param value] snapped to [constant UI_SCALE_STEP] inside the safe range
## (a hand-edited or old settings.cfg cannot push the UI past it).
static func clamp_ui_scale(value: float) -> float:
	if is_nan(value):
		return 1.0
	return clampf(snappedf(value, UI_SCALE_STEP), UI_SCALE_MIN, UI_SCALE_MAX)


func _apply_ui_scale() -> void:
	if Engine.is_editor_hint() or not is_inside_tree():
		return
	get_tree().root.content_scale_factor = ui_scale


## settings.cfg marker: its `fullscreen` is the player's (written since 0.14.8).
const FULLSCREEN_CHOSEN_KEY := "fullscreen_kept"


## The game starts fullscreen, except for tool runs (smoke, capture, probes:
## `--script` or arguments after `--`) and headless, which stay windowed.
static func fullscreen_by_default() -> bool:
	return DisplayServer.get_name() != "headless" and not OS.get_cmdline_args().has("--script") 		and OS.get_cmdline_user_args().is_empty()


## The fullscreen a loaded [param cfg] asks for: the player's saved choice
## once the file has [constant FULLSCREEN_CHOSEN_KEY], else the default.
static func fullscreen_from(cfg: ConfigFile) -> bool:
	if cfg.has_section_key("video", FULLSCREEN_CHOSEN_KEY):
		return bool(cfg.get_value("video", "fullscreen", fullscreen_by_default()))
	return fullscreen_by_default()


## settings.cfg marker: its `vsync_enabled` is the player's (written since 0.14.15).
const VSYNC_CHOSEN_KEY := "vsync_kept"
## VSync for players: on. Uncapped frames on NVIDIA + Vulkan let process RAM
## climb (Godot #95661 / #99269, unfixed upstream); VSync is the workaround.
const VSYNC_DEFAULT := true


## VSync on for players; tool runs and headless stay uncapped like
## [method fullscreen_by_default] (smoke frame waits assume that pace).
static func vsync_by_default() -> bool:
	return VSYNC_DEFAULT and fullscreen_by_default()


## The VSync a loaded [param cfg] asks for: the player's saved choice once the
## file has [constant VSYNC_CHOSEN_KEY], else the default.
static func vsync_from(cfg: ConfigFile) -> bool:
	if cfg.has_section_key("video", VSYNC_CHOSEN_KEY):
		return bool(cfg.get_value("video", "vsync_enabled", vsync_by_default()))
	return vsync_by_default()


func _apply_window_mode() -> void:
	if Engine.is_editor_hint():
		return
	var wanted := DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN if fullscreen \
		else DisplayServer.WINDOW_MODE_WINDOWED
	if DisplayServer.window_get_mode() != wanted:
		DisplayServer.window_set_mode(wanted)


## VSync would keep a 60 Hz monitor at 60 even when max_fps is 0. VSync on is
## plain FIFO (VSYNC_ENABLED): the engine's delta smoothing only runs in that
## mode, and adaptive measured worse at 60 Hz (frames with 0 then 2 physics
## ticks, 4x the camera wobble; 2026-10-27). The mode is only set when it
## changes: every set rebuilds the swapchain.
func _apply_frame_pacing() -> void:
	if Engine.is_editor_hint():
		return
	var hz := 0.0
	if DisplayServer.get_name() != "headless":
		hz = DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen())
	Engine.max_fps = paced_fps_cap(max_fps, vsync_enabled, player_pacing(), hz)
	var mode := DisplayServer.VSYNC_ENABLED if vsync_enabled else DisplayServer.VSYNC_DISABLED
	if DisplayServer.window_get_vsync_mode() != mode:
		DisplayServer.window_set_vsync_mode(mode)


## With VSync off, "Unlimited" still stops here (or at the screen's refresh
## rate when that is higher). Nothing paces a frame then: the title screen
## and the loading card ran at 600-2000 fps, and in play at 300-400 fps a
## frame waited 27-43 ms in the present two to four times per lap of the
## Brookhatten drive benchmark (`hitch_probe --probe-route=brook`, Vulkan,
## RTX 4060 Ti: 15 such frames over five laps). Held to 240 or 144 fps the
## same laps had no frame over 16 ms; headless had none either.
const UNLIMITED_CEILING := 240


## What goes on Engine.max_fps for the saved cap [param cap] ([method
## effective_fps_cap]): "Unlimited" with VSync off is held to [constant
## UNLIMITED_CEILING], or the screen's refresh rate [param refresh_hz] when
## that is higher, in a player's run ([param for_player]); tool runs and
## headless stay truly uncapped (benchmarks, smoke frame waits).
func paced_fps_cap(cap: int, vsync: bool, for_player: bool, refresh_hz: float = 0.0) -> int:
	var fps := effective_fps_cap(cap)
	if fps <= 0 and not vsync and for_player:
		return maxi(UNLIMITED_CEILING, roundi(refresh_hz))
	return fps


## A player's run (not a tool run or headless, see [method
## fullscreen_by_default]); `--player-pacing` after `--` makes a tool run pace
## like one, to measure it.
static func player_pacing() -> bool:
	return fullscreen_by_default() or (DisplayServer.get_name() != "headless"
		and OS.get_cmdline_user_args().has("--player-pacing"))


func _sanitize_fps(value: int) -> int:
	if value == HALF_REFRESH:
		return HALF_REFRESH
	if value <= 0:
		return 0
	var best := 30
	var best_dist := absi(value - best)
	for cap: int in FPS_LIMITS:
		if cap <= 0:
			continue
		var dist := absi(value - cap)
		if dist < best_dist:
			best = cap
			best_dist = dist
	return best


## The running locale for [member language] ([method Loc.resolve]).
func locale() -> String:
	return Loc.current()


func _apply_language() -> void:
	var before := Loc.current()
	Loc.apply(language)
	if Loc.current() != before:
		_relocalize()


## `--locale=<code>` / `--pseudo-locale[=<code>]` on the command line: used
## for this run, never saved (`=<code>` also shows that language's script and
## fonts on every line).
func _apply_locale_override() -> void:
	var wanted := ""
	var pseudo := false
	var script := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--locale="):
			wanted = arg.get_slice("=", 1)
		elif arg == "--pseudo-locale":
			pseudo = true
		elif arg.begins_with("--pseudo-locale="):
			pseudo = true
			script = arg.get_slice("=", 1)
	if not pseudo and wanted.is_empty():
		return
	_saved_language = language
	_locale_override = true
	if pseudo:
		Loc.use_pseudo(script)
		_relocalize()
	else:
		language = wanted


## Text built once in code follows a new language: custom-drawn text redraws,
## key-hint lines and the hint box rebuild, open windows hear
## [signal language_changed].
func _relocalize() -> void:
	if is_inside_tree():
		get_tree().root.propagate_call(&"queue_redraw")
		InputHints.relocalize(get_tree())
	language_changed.emit(Loc.current())


func _apply_account_override() -> void:
	for arg: String in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if arg.begins_with("--account-id="):
			account_id = arg.get_slice("=", 1).strip_edges()
			_account_override = account_id != ""
			return
