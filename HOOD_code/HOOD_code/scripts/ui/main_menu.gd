class_name MainMenu
extends JuicyWindow

## Title screen: the Kastel HQ boss office ([MenuOffice]) in its own
## [SubViewport], with the menu on the desk's CRT monitor. The menu is laid
## out in the `SheetView` [SubViewport] ([constant SCREEN_BASE] units: the
## rows in bare bold type with marching stripes, the globe
## ([MenuLanguageWindow]) and the bug ([BugReportWindow]) under QUIT, the HOOD
## logo bottom right) and shows twice: unlit on the monitor's
## glass in the room, and at full resolution over it (`SheetFace`,
## [code]ui_crt_quad.gdshader[/code]: the same picture through the glass's
## homography with the tube look), so the text stays sharp over the low-res
## room. The mouse reaches the rows through the camera ray to the glass
## ([method MenuOffice.screen_uv_at]); arrows / Enter and the pad ([PadNav])
## hover and click them the same way. The news card ([MenuNewsCard]) sits top
## right over the room, PATCH NOTES ([MenuPatchNotes]) under it; the pages
## (PLAY, Settings, credits, language, bug report) open over the room.
##
## The room is built when the menu opens and freed when it closes (a session
## started); [signal office_shown] lets Boot stop drawing the city under it.
##
## Push-in: Boot arms it ([method arm_fly_in]) on launch and when a game ends.
## That open keeps the monitor dark and moves the office camera from the door
## onto the menu shot over [constant FLY_IN_SECONDS] (held while the loading
## card is up), then the tube powers on and the cards come back one by one
## ([constant REVEAL_PARTS]). Any key, click or pad button lands it at once.
## Other opens (smoke, captures) show the menu as before; the menu pages sit
## over it without closing it, so coming back from them never replays it. UI
## juice off or a headless run: no push-in.

## The room went up behind the menu (true) or was taken down (false).
signal office_shown(on: bool)

const OFFICE_SCENE := "res://scenes/menu/menu_office.tscn"
const CRT_SHADER := preload("res://shaders/ui_crt_quad.gdshader")
const POST_SHADER := preload("res://shaders/psx_post.gdshader")
const LOGO_KEY_SHADER := preload("res://shaders/ui_key_black.gdshader")
const STRIPE_SHADER := preload("res://shaders/ui_stripes_panel.gdshader")
const _SUB_WINDOWS: Array[StringName] = [&"menu_play", &"menu_settings", &"menu_mods", &"menu_credits", &"menu_language", &"bug_report"]
## The rows on the monitor, top to bottom (the icons follow them in [method nav_targets]).
const ROW_PATHS: Array[NodePath] = [^"%PlayRow", ^"%SettingsRow", ^"%ModsRow", ^"%CreditsRow", ^"%QuitRow"]
const HOVER_SLIDE := 10.0
## The monitor picture's layout size (4:3); rows, input and the pad all work
## in these units whatever size it is drawn at.
const SCREEN_BASE := Vector2i(480, 360)
## The picture is rendered as tall as the glass is on screen, within these.
const SCREEN_MIN_PX := 240
const SCREEN_MAX_PX := 1440
## Re-rendered at a new size only when the glass changes by this many pixels.
const SCREEN_RESIZE_STEP := 8.0
## Tube bulge (the shader's curvature), also applied to the mouse.
const SCREEN_CURVATURE := 0.012
## The tube's power-on when the menu shows (UI juice on).
const POWER_ON_SECONDS := 0.5
## The office camera's push-in from the door to the menu shot, seconds.
const FLY_IN_SECONDS := 2.6
## After it the parts come back in this order, this far apart (s).
const REVEAL_PARTS: Array[StringName] = [&"dock", &"news", &"notes"]
const REVEAL_STAGGER := 0.12
## The globe and the bug under QUIT: side (picture px), gap between them, and
## how far in from the rows' left edge (their brackets stay inside the text's).
const ICON_SIZE := 38.0
const ICON_GAP := 12.0
const ICON_INSET := 4.0
## The hovered icon's name beside them.
const ICON_CAPTION_SIZE := 18
## A long name (Russian, Spanish) shrinks to this at most to fit.
const ICON_CAPTION_MIN := 14
## Width of the icons' row with that name (it ends short of the logo).
const ICON_ROW_W := 282.0
## Keys that walk the rows ([method _key_nav]).
const NAV_ACTIONS: Array[StringName] = [&"ui_up", &"ui_down", &"ui_left", &"ui_right", &"ui_accept"]

## Rows mods add to the monitor (`hood.ui.add_menu_button`), in order:
## {label, action: Callable, accent: bool, after: String (a row's name, such
## as "PlayRow"; "" = just above QUIT)}. Built like CREDITS ([method _add_mod_row]).
static var mod_rows: Array[Dictionary] = []
## A row's height and the gap between rows never shrink below these to fit
## mod rows on the monitor ([method _fit_rows]).
const ROW_MIN_H := 30.0
const ROW_GAP_MIN := 1

## Smoke only: the push-in runs this many times faster.
static var fly_in_speed := 1.0
## Smoke only: lets the push-in run headless.
static var fly_in_headless := false

@onready var logo: TextureRect = %Logo
@onready var quit_button: Button = %QuitButton

## What QUIT does (tests swap it).
var quit_action: Callable = func() -> void: get_tree().quit()
@onready var status_label: Label = %StatusLabel

var _stripe_mat: ShaderMaterial
var _face_mat: ShaderMaterial
var _post_mat: ShaderMaterial
var _sheet_hovering := false
var _button_tweens: Dictionary = {}
## The room, while the menu is open.
var _office: MenuOffice
## The picture shows (off while the push-in runs: the monitor is dark).
var _dock_shown := true
## Height the picture was last rendered at (px).
var _screen_px := 0.0
var _power_tween: Tween
## Row or icon the arrow keys are on (index in [method nav_targets]); -1 none.
var _key_at := -1
## The rows [method _add_mod_row] made.
var _mod_row_nodes: Array[Control] = []
## Row heights (instance id -> y) and the column gap before [method _fit_rows]
## first squeezed them (put back when the mods' rows go).
var _fit_base: Dictionary = {}
## Top-right news card ([MenuNewsCard]).
var _news: MenuNewsCard
## PATCH NOTES under the news card ([MenuPatchNotes]).
var _patch_notes: MenuPatchNotes
## The globe under QUIT; opens [MenuLanguageWindow].
var _lang_button: MenuNewsCard.CardButton
## The bug beside it; opens [BugReportWindow].
var _report_button: MenuNewsCard.CardButton
## The hovered icon's name, right of the icons.
var _icon_caption: Label
var _caption_tween: Tween
## The next open pushes in ([method arm_fly_in]).
var _fly_armed := false
## The camera is moving; the monitor is dark and the cards are away.
var _flying := false
var _fly_t := 0.0
var _shot: MenuOffice
## Seconds since the parts started coming back; below 0 when not revealing.
var _reveal_t := -1.0
## Parts back on screen this reveal (part -> true).
var _revealed := {}
## Bottom left, once: the player's own override.cfg starts scripts the game does
## not check ([method HoodClassicMods.override_notice]; the news card's look).
var _override_notice: MenuNewsCard
## The SHA-256 of the override.cfg the notice is up for ("" = none).
var _override_sha := ""
## The override.cfg the notice reads and where it remembers having shown it
## (tests point them elsewhere).
var override_cfg_path := HoodClassicMods.game_override_path()
var override_seen_path := HoodClassicMods.NOTICE_SEEN_PATH
## [signal NetManager.mods_needed]'s [join, diff], waiting for the menu.
var _mods_needed: Array = []
var _pending_join_checked := false


func _on_ready_configured() -> void:
	_setup_stripe_material()
	_wire_row(%PlayRow, %PlayButton, func() -> void: _open_sub(&"menu_play"), true)
	_wire_row(%SettingsRow, %SettingsButton, func() -> void: _open_sub(&"menu_settings"), false)
	_wire_row(%ModsRow, %ModsButton, func() -> void: _open_sub(&"menu_mods"), false)
	_wire_row(%CreditsRow, %CreditsButton, func() -> void: _open_sub(&"menu_credits"), false)
	_wire_row(%QuitRow, quit_button, func() -> void: quit_action.call(), false)
	for entry: Dictionary in mod_rows:
		_add_mod_row(entry)

	Net.session_started.connect(_on_started)
	Net.session_ended.connect(_on_ended)
	Net.mods_needed.connect(_on_mods_needed)
	if _panel != null:
		_panel.add_theme_stylebox_override("panel", _dock_frame())
	_setup_logo()
	_setup_office_view()
	_setup_screen()
	_news = MenuNewsCard.new()
	add_child(_news)
	_patch_notes = MenuPatchNotes.new()
	_patch_notes.news = _news
	add_child(_patch_notes)
	_override_notice = MenuNewsCard.new()
	_override_notice.post = {}
	_override_notice.bottom_left = true
	_override_notice.node_name = "OverrideNotice"
	add_child(_override_notice)
	_override_notice.shown.connect(func() -> void: HoodClassicMods.mark_notice_seen(_override_sha, override_seen_path))
	_build_icon_row()
	GameConfig.render_settings_changed.connect(_apply_view_settings)
	GameConfig.ui_scale_changed.connect(func(_k: float) -> void: _apply_view_settings())
	set_process(false)


func _on_before_open() -> void:
	_close_subs()
	_key_at = -1
	_build_office()
	_set_sheet_live(true)
	_apply_view_settings()
	_begin_visit()
	set_process(true)
	_place_face()
	_news.menu_opened()
	_patch_notes.menu_opened()
	_show_override_notice()
	_after_open.call_deferred()


func _on_before_close() -> void:
	_stop_fly_in()
	_close_subs()
	_news.menu_closed()
	_patch_notes.menu_closed()
	_override_notice.menu_closed()
	_show_caption("")
	set_process(false)
	_sheet_hovering = false
	_key_at = -1


func _on_after_close() -> void:
	_set_sheet_live(false)
	_free_office()


## The next [method JuicyWindow.open] pushes the office camera in (Boot: on
## launch and back from a game).
func arm_fly_in() -> void:
	_fly_armed = true


func is_flying_in() -> bool:
	return _flying


## Lands the camera and brings the parts back now (any key / click does it).
func skip_fly_in() -> void:
	if _flying:
		_land()


## The room behind the menu (null while the menu is closed).
func office() -> MenuOffice:
	return _office


## Focus starts on PLAY ([PadNav]).
func pad_first() -> Control:
	return get_node_or_null(^"%PlayRow") as Control


## The rows live in the monitor's [SubViewport]; this places them on screen
## (the glass's bounding box) beside the news card and patch notes for the
## pad ([PadNav]).
func pad_view_rect(view: Viewport) -> Rect2:
	if view == get_node_or_null(^"%SheetView"):
		return screen_rect(%SheetFace as Control)
	return Rect2()


## [param part] ([constant REVEAL_PARTS]) is waiting off screen: during the
## push-in, or until its turn in the reveal after it.
func part_held(part: StringName) -> bool:
	return _flying or (_reveal_t >= 0.0 and not _revealed.has(part))


## The monitor powers on instead of the window pop.
func play_open_animation() -> void:
	if _flying:
		return
	_power_on()


func _pop_target() -> Control:
	return _panel


# --------------------------------------------------------------------------
# The room
# --------------------------------------------------------------------------

## The office renders like Boot's game view: low-res by Pixelation, nearest,
## through the PSX post pass.
func _setup_office_view() -> void:
	var box := %OfficeView as SubViewportContainer
	var view := %OfficeViewport as SubViewport
	_post_mat = ShaderMaterial.new()
	_post_mat.shader = POST_SHADER
	box.material = _post_mat
	box.focus_mode = Control.FOCUS_NONE
	box.visible = false
	view.msaa_3d = Viewport.MSAA_DISABLED
	view.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	view.use_taa = false
	view.use_debanding = false
	view.positional_shadow_atlas_size = 1024
	view.audio_listener_enable_3d = false


## Pixelation, dithering and UI Scale as Boot applies them to the game view
## (laid out UI Scale times as big and drawn that much smaller, so the room
## renders at window / Pixelation whatever the UI scale).
func _apply_view_settings() -> void:
	var box := %OfficeView as SubViewportContainer
	box.stretch_shrink = maxi(GameConfig.pixel_shrink, 1)
	_post_mat.set_shader_parameter(&"color_levels", GameConfig.COLOR_LEVELS)
	_post_mat.set_shader_parameter(&"enable_dither", GameConfig.dither_enabled)
	var k := GameConfig.ui_scale
	box.anchor_right = k
	box.anchor_bottom = k
	box.scale = Vector2.ONE / k


func _build_office() -> void:
	var view := %OfficeViewport as SubViewport
	if _office == null:
		var packed := load(OFFICE_SCENE) as PackedScene
		if packed == null:
			push_error("MainMenu: could not load %s" % OFFICE_SCENE)
			return
		_office = packed.instantiate() as MenuOffice
		view.add_child(_office)
		_office.camera.make_current()
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	(%OfficeView as Control).visible = true
	office_shown.emit(true)


func _free_office() -> void:
	(%OfficeViewport as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
	(%OfficeView as Control).visible = false
	if _office != null:
		_office.queue_free()
		_office = null
	office_shown.emit(false)


## This window's pixels to the office viewport's (the camera's).
func _to_view(at: Vector2) -> Vector2:
	var view := %OfficeViewport as SubViewport
	if size.x < 1.0 or size.y < 1.0:
		return at
	return at * Vector2(view.size) / size


# --------------------------------------------------------------------------
# The monitor's picture
# --------------------------------------------------------------------------

func _setup_screen() -> void:
	var sheet_view := %SheetView as SubViewport
	var face := %SheetFace as TextureRect
	sheet_view.size_2d_override = SCREEN_BASE
	sheet_view.size_2d_override_stretch = true
	_face_mat = ShaderMaterial.new()
	_face_mat.shader = CRT_SHADER
	_face_mat.set_shader_parameter(&"curvature", SCREEN_CURVATURE)
	face.material = _face_mat
	face.texture = sheet_view.get_texture()
	face.visible = false
	(%HitCatch as Control).gui_input.connect(_on_sheet_gui_input)


func _set_sheet_live(live: bool) -> void:
	var sheet_view := %SheetView as SubViewport
	sheet_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if live \
		else SubViewport.UPDATE_DISABLED


## The glass's corners in this window's pixels (top left, top right, bottom
## right, bottom left); empty with no room or the glass behind the camera.
func screen_quad() -> PackedVector2Array:
	var out := PackedVector2Array()
	if _office == null:
		return out
	var view := %OfficeViewport as SubViewport
	var k := size / Vector2(view.size)
	for corner: Vector2 in _office.screen_quad():
		out.append(corner * k)
	return out


## Where on the picture ([constant SCREEN_BASE] units) the point [param at]
## of this window lands: the camera ray to the glass, then the tube's bulge.
## (-1, -1) off the glass.
func screen_point(at: Vector2) -> Vector2:
	if _office == null:
		return Vector2(-1, -1)
	var uv := _office.screen_uv_at(_to_view(at))
	if uv.x < 0.0:
		return Vector2(-1, -1)
	var c := uv - Vector2(0.5, 0.5)
	uv += c * c.length_squared() * SCREEN_CURVATURE * 6.0
	if uv.x < 0.0 or uv.x > 1.0 or uv.y < 0.0 or uv.y > 1.0:
		return Vector2(-1, -1)
	return uv * Vector2(SCREEN_BASE)


## The other way: where the picture's point [param at] ([constant
## SCREEN_BASE] units) shows in this window. (-1, -1) with no room.
func window_point(at: Vector2) -> Vector2:
	if _office == null:
		return Vector2(-1, -1)
	# Undo the bulge (a few fixed-point rounds are plenty at this curvature).
	var want := at / Vector2(SCREEN_BASE)
	var uv := want
	for i in 4:
		var c := uv - Vector2(0.5, 0.5)
		uv = want - c * c.length_squared() * SCREEN_CURVATURE * 6.0
	var view := %OfficeViewport as SubViewport
	return _office.screen_view_point(uv) * size / Vector2(view.size)


## Lays `SheetFace` over the glass: its rect is the quad's bounding box and
## the shader gets the pixel -> picture homography. Called every frame (the
## camera breathes); the picture is re-rendered only when the glass changes
## size on screen.
func _place_face() -> void:
	var face := %SheetFace as TextureRect
	var quad := screen_quad()
	if quad.size() != 4 or not _dock_shown:
		face.visible = false
		return
	var box := Rect2(quad[0], Vector2.ZERO)
	for i in range(1, 4):
		box = box.expand(quad[i])
	face.position = box.position
	face.size = box.size
	face.visible = true
	_face_mat.set_shader_parameter(&"to_uv", unit_to_quad(quad[0] - box.position, quad[1] - box.position,
		quad[2] - box.position, quad[3] - box.position).inverse())
	_face_mat.set_shader_parameter(&"rect_size", box.size)
	var tall := picture_px()
	_face_mat.set_shader_parameter(&"picture_px", tall)
	if absf(tall - _screen_px) >= SCREEN_RESIZE_STEP:
		_fit_screen(tall)


## How tall the picture is on screen, in real window pixels (the root's
## stretch and UI Scale included); 0 with no room.
func picture_px() -> float:
	var quad := screen_quad()
	if quad.size() != 4:
		return 0.0
	var tall := (quad[0].distance_to(quad[3]) + quad[1].distance_to(quad[2])) * 0.5
	return tall * get_viewport().get_final_transform().get_scale().y


## Renders the picture [param tall] pixels high (not [method
## ScreenOverlay.fit_view]: that one only does whole multiples, and the glass
## is rarely one). Layout and input stay in [constant SCREEN_BASE] units.
func _fit_screen(tall: float) -> void:
	_screen_px = tall
	var sheet_view := %SheetView as SubViewport
	var h := clampi(roundi(tall), SCREEN_MIN_PX, SCREEN_MAX_PX)
	var want := Vector2i(roundi(h * float(SCREEN_BASE.x) / float(SCREEN_BASE.y)), h)
	sheet_view.oversampling_override = float(h) / float(SCREEN_BASE.y)
	if sheet_view.size != want:
		sheet_view.size = want


## The 3x3 matrix taking the unit square (0,0) (1,0) (1,1) (0,1) to the quad
## [param a] [param b] [param c] [param d] (projective, Heckbert's
## square-to-quad); its inverse takes a pixel to the picture.
static func unit_to_quad(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> Basis:
	var d1 := b - c
	var d2 := d - c
	var s := a - b + c - d
	var det := d1.x * d2.y - d2.x * d1.y
	var g := 0.0
	var h := 0.0
	if absf(det) > 0.000001:
		g = (s.x * d2.y - d2.x * s.y) / det
		h = (d1.x * s.y - s.x * d1.y) / det
	return Basis(
		Vector3(b.x - a.x + g * b.x, b.y - a.y + g * b.y, g),
		Vector3(d.x - a.x + h * d.x, d.y - a.y + h * d.y, h),
		Vector3(a.x, a.y, 1.0))


## The tube switches on: a bright line that opens into the picture.
func _power_on() -> void:
	if _power_tween != null and _power_tween.is_valid():
		_power_tween.kill()
	if not Juicy.enabled() or not is_inside_tree():
		_set_power(1.0)
		return
	_set_power(0.0)
	_power_tween = create_tween()
	_power_tween.tween_method(_set_power, 0.0, 1.0, POWER_ON_SECONDS)


## [param k] 0..1: first the line grows sideways, then it opens up and down.
func _set_power(k: float) -> void:
	if _face_mat == null:
		return
	var wide := smoothstep(0.0, 0.35, k)
	var tall := smoothstep(0.3, 1.0, k)
	_face_mat.set_shader_parameter(&"open", Vector2(lerpf(0.02, 1.0, wide), lerpf(0.008, 1.0, tall * tall)))
	_face_mat.set_shader_parameter(&"glow", (1.0 - k) * 0.6)


# --------------------------------------------------------------------------
# Push-in
# --------------------------------------------------------------------------

## Starts the push-in when this open is armed and allowed, else shows every
## part as before.
func _begin_visit() -> void:
	var armed := _fly_armed
	_fly_armed = false
	_reveal_t = -1.0
	_revealed.clear()
	_fly_t = 0.0
	_shot = _office if armed and _fly_in_allowed() else null
	_flying = _shot != null
	_set_dock_shown(not _flying)
	if _flying:
		_shot.begin_fly_in()


func _fly_in_allowed() -> bool:
	return Juicy.enabled() and (fly_in_headless or DisplayServer.get_name() != "headless")


func _advance_fly_in(delta: float) -> void:
	if not is_instance_valid(_shot) or not _shot.is_flying():
		_land()
		return
	var screen := LoadingScreen.current
	if screen != null and screen.is_active():
		return
	_fly_t += delta * fly_in_speed
	if _fly_t >= FLY_IN_SECONDS:
		_land()
		return
	_shot.set_fly_in(_fly_t / FLY_IN_SECONDS)


## On the menu shot: the parts come back in turn.
func _land() -> void:
	_flying = false
	if is_instance_valid(_shot):
		_shot.end_fly_in()
	_shot = null
	_reveal_t = 0.0
	_revealed.clear()
	if get_viewport() != null:
		get_viewport().gui_release_focus()
	_advance_reveal(0.0)


func _advance_reveal(delta: float) -> void:
	_reveal_t += delta
	for i in REVEAL_PARTS.size():
		var part := REVEAL_PARTS[i]
		if _revealed.has(part) or _reveal_t < REVEAL_STAGGER * i:
			continue
		_revealed[part] = true
		_reveal_part(part)
	if _revealed.size() == REVEAL_PARTS.size():
		_reveal_t = -1.0


## The monitor powers on; the news card and PATCH NOTES play their own entry
## once released ([method part_held]).
func _reveal_part(part: StringName) -> void:
	if part == &"dock":
		_set_dock_shown(true)
		_place_face()
		_power_on()


## Closing mid-move (a session started): the camera back on its rest pose,
## the picture shown for the next open.
func _stop_fly_in() -> void:
	if _flying and is_instance_valid(_shot):
		_shot.end_fly_in()
	_flying = false
	_shot = null
	_reveal_t = -1.0
	_revealed.clear()
	if _power_tween != null and _power_tween.is_valid():
		_power_tween.kill()
	_set_power(1.0)
	_set_dock_shown(true)


## The picture on the monitor (dark glass without it), its full-resolution
## copy, and the full-screen catcher that clicks into it.
func _set_dock_shown(on: bool) -> void:
	_dock_shown = on
	if _office != null:
		_office.set_screen_texture((%SheetView as SubViewport).get_texture() if on else null)
	if not on:
		(%SheetFace as Control).visible = false
	var catcher := get_node_or_null(^"%HitCatch") as Control
	if catcher != null:
		catcher.mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE


## Any pad button lands the push-in before focus navigation sees it.
func pad_input(event: InputEvent) -> bool:
	if not _flying:
		return false
	if event is InputEventJoypadButton and event.is_pressed():
		skip_fly_in()
	return true


func _input(event: InputEvent) -> void:
	if not is_open:
		return
	if not _flying:
		_key_nav(event)
		return
	if not (event is InputEventKey or event is InputEventMouseButton or event is InputEventJoypadButton):
		return
	# Nothing reaches the dark monitor or the game meanwhile.
	get_viewport().set_input_as_handled()
	if event.is_pressed() and not event.is_echo():
		skip_fly_in()


# --------------------------------------------------------------------------
# Keyboard
# --------------------------------------------------------------------------

## The rows and the two icons, in the order the arrow keys walk them.
func nav_targets() -> Array[Control]:
	var out := menu_rows()
	out.append(_lang_button)
	out.append(_report_button)
	return out


## The rows top to bottom: the game's ([constant ROW_PATHS]) and the mods'.
func menu_rows() -> Array[Control]:
	var out: Array[Control] = []
	for path: NodePath in ROW_PATHS:
		out.append(get_node(path) as Control)
	for row: Control in _mod_row_nodes:
		if is_instance_valid(row):
			out.append(row)
	out.sort_custom(func(a: Control, b: Control) -> bool: return a.get_index() < b.get_index())
	return out


## Adds a row for a mod ([member mod_rows]) to the menu that is up, or to the
## next one built.
static func add_mod_row(entry: Dictionary) -> void:
	mod_rows.append(entry)
	var menu := UIManager.find_window(&"main_menu") as MainMenu if UIManager != null else null
	if menu != null and menu.is_node_ready():
		menu._add_mod_row(entry)


## Takes the rows of mod [param mod_id] off the menu (tools and tests).
static func remove_mod_rows(mod_id: String) -> void:
	for i in range(mod_rows.size() - 1, -1, -1):
		if String(mod_rows[i].get("mod", "")) == mod_id:
			mod_rows.remove_at(i)
	var menu := UIManager.find_window(&"main_menu") as MainMenu if UIManager != null else null
	if menu != null and menu.is_node_ready():
		menu._drop_mod_rows(mod_id)


func _drop_mod_rows(mod_id: String) -> void:
	for i in range(_mod_row_nodes.size() - 1, -1, -1):
		var row := _mod_row_nodes[i]
		if not is_instance_valid(row):
			_mod_row_nodes.remove_at(i)
		elif String(row.get_meta(&"mod", "")) == mod_id:
			_mod_row_nodes.remove_at(i)
			row.get_parent().remove_child(row)
			row.queue_free()
	if not _fit_base.is_empty():
		var box := (%QuitRow as Control).get_parent() as VBoxContainer
		box.add_theme_constant_override(&"separation", int(_fit_base[&"gap"]))
		for row: Control in menu_rows():
			if _fit_base.has(row.get_instance_id()):
				row.custom_minimum_size.y = float(_fit_base[row.get_instance_id()])
		_fit_base.clear()
		_fit_rows()


## A copy of the CREDITS row with the mod's label and action, above QUIT (or
## under the row [code]entry.after[/code] names).
func _add_mod_row(entry: Dictionary) -> void:
	var template := get_node_or_null(^"%CreditsRow") as Control
	var quit_row := get_node_or_null(^"%QuitRow") as Control
	if template == null or quit_row == null:
		return
	var row := template.duplicate(Node.DUPLICATE_GROUPS | Node.DUPLICATE_SCRIPTS) as Control
	_strip_copy(row)
	row.name = "ModRow_" + String(entry.get("label", "Mod")).validate_node_name()  # NO_TRANSLATE
	row.set_meta(&"mod", String(entry.get("mod", "")))
	var button: Button = null
	for child: Node in row.get_children():
		if child is Button:
			button = child
			break
	if button == null:
		row.free()
		return
	# The mod's English label: its lang files are in the game's translations,
	# so the row follows a language change like the game's own rows.
	button.text = String(entry.get("label", ""))
	var box := quit_row.get_parent()
	box.add_child(row)
	var under := get_node_or_null("%" + String(entry.get("after", ""))) as Control \
		if String(entry.get("after", "")) != "" else null
	if under != null and under.get_parent() == box:
		box.move_child(row, under.get_index() + 1)
	else:
		box.move_child(row, quit_row.get_index())
	var action: Callable = entry.get("action", Callable())
	_wire_row(row, button, func() -> void:
		if action.is_valid():
			action.call(), bool(entry.get("accent", false)))
	_mod_row_nodes.append(row)
	_fit_rows()


## A duplicated row: no unique names (they would clash with the original),
## no hover brackets (wiring adds its own).
static func _strip_copy(node: Node) -> void:
	node.unique_name_in_owner = false
	for child: Node in node.get_children(true):
		if child.name == &"HoverBrackets":
			node.remove_child(child)
			child.free()
		else:
			_strip_copy(child)


## Mod rows can make the column taller than the monitor: the gaps close
## first, then every row gives up the same height, down to [constant ROW_MIN_H].
func _fit_rows() -> void:
	var box := (%QuitRow as Control).get_parent() as VBoxContainer
	var room := float(SCREEN_BASE.y) - 16.0
	var rows := menu_rows()
	if box == null or rows.is_empty():
		return
	var gap := box.get_theme_constant(&"separation")
	var over := box.get_combined_minimum_size().y - room
	if over <= 0.0:
		return
	if _fit_base.is_empty():
		_fit_base[&"gap"] = gap
		for row: Control in rows:
			_fit_base[row.get_instance_id()] = row.custom_minimum_size.y
	var cut_gap := mini(gap - ROW_GAP_MIN, ceili(over / maxf(box.get_child_count() - 1, 1)))
	if cut_gap > 0:
		box.add_theme_constant_override(&"separation", gap - cut_gap)
		over -= cut_gap * maxi(box.get_child_count() - 1, 1)
	if over <= 0.0:
		return
	var each := ceilf(over / rows.size())
	for row: Control in rows:
		row.custom_minimum_size.y = maxf(row.custom_minimum_size.y - each, ROW_MIN_H)


## The row or icon the arrow keys are on (null: none yet, or the mouse took over).
func key_target() -> Control:
	var all := nav_targets()
	return all[_key_at] if _key_at >= 0 and _key_at < all.size() else null


## Up / down walk PLAY..QUIT and on to the icons, left / right step between
## the icons, Enter / Space clicks. The target gets a real hover in the
## monitor's viewport (as the pad's does), so it looks exactly like the mouse
## on it. Only while the menu is the top window.
func _key_nav(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or part_held(&"dock") or UIManager.open_stack.is_empty() \
			or UIManager.open_stack.back() != self:
		return
	var action := &""
	for a: StringName in NAV_ACTIONS:
		if key.is_action_pressed(a, true):
			action = a
			break
	if action == &"":
		return
	get_viewport().set_input_as_handled()
	var rows := menu_rows().size()
	var last := nav_targets().size() - 1
	match action:
		&"ui_accept":
			if key.is_echo():
				return
			if _key_at < 0:
				_key_focus(0)
			else:
				_key_click()
		&"ui_down":
			if _key_at < rows:
				_key_focus(_key_at + 1)
		&"ui_up":
			_key_focus(0 if _key_at < 0 else maxi(_key_at - 1, 0) if _key_at < rows else rows - 1)
		&"ui_right":
			if _key_at >= rows:
				_key_focus(mini(_key_at + 1, last))
		&"ui_left":
			if _key_at > rows:
				_key_focus(_key_at - 1)


func _key_focus(index: int) -> void:
	_key_at = index
	var target := key_target()
	if target == null:
		return
	_sheet_hovering = true
	var move := InputEventMouseMotion.new()
	_push_sheet_mouse(%SheetView as SubViewport, move, target.get_global_rect().get_center())


func _key_click() -> void:
	var target := key_target()
	if target == null:
		return
	var at := target.get_global_rect().get_center()
	for down: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		click.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		_push_sheet_mouse(%SheetView as SubViewport, click, at)


## The globe and the bug in a row of their own under QUIT, on the sheet, so
## they are on the monitor with the rows and the pad reaches them from QUIT.
## Their names show beside them on hover (a tooltip would not land on the
## monitor).
func _build_icon_row() -> void:
	var vbox := (%QuitRow as Control).get_parent()
	var frame := MarginContainer.new()
	frame.name = "IconRow"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_theme_constant_override("margin_left", int(ICON_INSET))
	frame.add_theme_constant_override("margin_top", 4)
	# Clear of the logo beside it.
	frame.custom_minimum_size.x = ICON_ROW_W
	frame.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	vbox.add_child(frame)
	vbox.move_child(frame, (%QuitRow as Control).get_index() + 1)
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0.0, ICON_SIZE)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", int(ICON_GAP))
	frame.add_child(row)
	_lang_button = _icon_button("LanguageButton", &"globe", 0.33, "Language", func() -> void: _open_sub(&"menu_language"))
	_lang_button.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	row.add_child(_lang_button)
	_report_button = _icon_button("ReportButton", &"bug", 0.3, "Report a Bug", func() -> void: _open_sub(&"bug_report"))
	row.add_child(_report_button)
	_icon_caption = Label.new()
	_icon_caption.name = "IconCaption"
	_icon_caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_icon_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_icon_caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	# Upper-cased after translation, like the rows above it.
	_icon_caption.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_icon_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_icon_caption.add_theme_font_override("font", UIThemeLegacy.font_title())
	_icon_caption.add_theme_font_size_override("font_size", ICON_CAPTION_SIZE)
	_icon_caption.add_theme_color_override("font_color", UIThemeLegacy.TEXT_DIM)
	_icon_caption.add_theme_color_override("font_outline_color", Color.BLACK)
	_icon_caption.add_theme_constant_override("outline_size", 6)
	_icon_caption.modulate.a = 0.0
	row.add_child(_icon_caption)


## A square [MenuNewsCard.CardButton] with [param caption] as its name (no
## tooltip).
func _icon_button(node_name: String, glyph: StringName, glyph_scale: float, caption: String,
		action: Callable) -> MenuNewsCard.CardButton:
	var b := MenuNewsCard.CardButton.new()
	b.name = node_name
	b.glyph = glyph
	b.glyph_scale = glyph_scale
	b.tint = Color(1, 1, 1, 0.85)
	b.custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.set_meta(&"caption", caption)
	b.pressed.connect(action)
	b.mouse_entered.connect(func() -> void: _show_caption(caption))
	b.mouse_exited.connect(func() -> void:
		if _icon_caption != null and _icon_caption.get_meta(&"caption", "") == caption:
			_show_caption(""))
	return b


## The hovered icon's name beside the icons ("" fades it out).
func _show_caption(caption: String) -> void:
	if _icon_caption == null:
		return
	if _caption_tween != null and _caption_tween.is_valid():
		_caption_tween.kill()
	if caption != "":
		_icon_caption.text = atr(caption).to_upper()
		_icon_caption.set_meta(&"caption", caption)
		var font := _icon_caption.get_theme_font(&"font")
		var fit := ICON_CAPTION_SIZE
		while fit > ICON_CAPTION_MIN and font.get_string_size(_icon_caption.text, HORIZONTAL_ALIGNMENT_LEFT,
				-1, fit).x > _icon_caption.size.x:
			fit -= 1
		_icon_caption.add_theme_font_size_override("font_size", fit)
	var to := 1.0 if caption != "" else 0.0
	if not Juicy.enabled() or not is_inside_tree():
		_icon_caption.modulate.a = to
		return
	_caption_tween = create_tween()
	_caption_tween.tween_property(_icon_caption, ^"modulate:a", to, 0.12 if to > 0.0 else 0.1)


func _open_sub(id: StringName) -> void:
	_show_caption("")
	for other: StringName in _SUB_WINDOWS:
		if other != id:
			UIManager.close(other)
	UIManager.open(id)


func _close_subs() -> void:
	for id: StringName in _SUB_WINDOWS:
		var sub := UIManager.find_window(id)
		if sub != null:
			sub.close_immediate()


func _on_started() -> void:
	status_label.text = ""
	if get_viewport() != null:
		get_viewport().gui_release_focus()
	close_immediate()


## A session was refused over its mods: THIS LOBBY NEEDS MODS opens over the
## menu (once the menu is back up, when the refusal came after connecting).
func _on_mods_needed(join: Dictionary, diff: Dictionary) -> void:
	_mods_needed = [join, diff]
	if is_open:
		_after_open.call_deferred()


## The menu is up: show a waiting mods card, and on the first time round go
## back into the session "Restart and rejoin" left a note about.
func _after_open() -> void:
	if not is_open:
		return
	if not _pending_join_checked:
		_pending_join_checked = true
		Net.consume_pending_join()
	# Workshop items that came in during play are looked at here, not in the world.
	var mod_loader := HoodMods.loader()
	if mod_loader != null and mod_loader.has_method(&"flush_queue"):
		mod_loader.call(&"flush_queue")
	if _mods_needed.is_empty():
		return
	var mods := UIManager.find_window(&"menu_mods") as MenuModsWindow
	var args := _mods_needed
	_mods_needed = []
	if mods == null:
		return
	_open_sub(&"menu_mods")
	mods.show_needs(args[0], args[1])


## The override.cfg notice, when that file starts scripts and this version of
## it was not shown yet: up for this menu visit, remembered as seen once it is
## on screen (its [signal MenuNewsCard.shown]).
func _show_override_notice() -> void:
	var notice := HoodClassicMods.override_notice(override_cfg_path, override_seen_path)
	_override_sha = String(notice.get("sha", ""))
	if notice.is_empty():
		_override_notice.menu_closed()
		return
	var args: Array = notice["args"]
	var body := tr(String(notice["text"]))
	_override_notice.set_post({"title": notice["title"], "body": body % args if not args.is_empty() else body, "url": ""})
	_override_notice.menu_opened()


## The override.cfg notice is up (tests).
func override_notice_showing() -> bool:
	return _override_notice != null and _override_notice.is_showing()


func _on_ended(reason: String) -> void:
	status_label.text = reason
	status_label.add_theme_color_override("font_color", UIThemeLegacy.WARN)
	if not is_open:
		open()


func _setup_logo() -> void:
	if logo == null:
		return
	var mat := ShaderMaterial.new()
	mat.shader = LOGO_KEY_SHADER
	logo.material = mat


func _setup_stripe_material() -> void:
	_stripe_mat = ShaderMaterial.new()
	_stripe_mat.shader = STRIPE_SHADER
	_stripe_mat.set_shader_parameter(&"line_width", 0.10)
	_stripe_mat.set_shader_parameter(&"spacing", 0.16)
	_stripe_mat.set_shader_parameter(&"time_per_cycle", 16.0)
	_stripe_mat.set_shader_parameter(&"stripe_tint", Color(0.75, 0.75, 0.8, 1.0))


func _process(delta: float) -> void:
	if not is_open:
		return
	if _flying:
		_advance_fly_in(delta)
	elif _reveal_t >= 0.0:
		_advance_reveal(delta)
	_place_face()


func _on_sheet_gui_input(event: InputEvent) -> void:
	if not is_open or part_held(&"dock"):
		return
	var mouse := event as InputEventMouse
	if mouse == null:
		return
	var sheet_view := %SheetView as SubViewport
	# The mouse takes over from the arrow keys.
	if mouse is InputEventMouseMotion and (mouse as InputEventMouseMotion).relative.length_squared() > 0.0:
		_key_at = -1
	var dest := screen_point(mouse.position)
	if dest.x < 0.0:
		if _sheet_hovering and _key_at < 0:
			_push_sheet_mouse(sheet_view, mouse, TOOLTIP_AWAY)
			_sheet_hovering = false
		return
	_sheet_hovering = true
	_push_sheet_mouse(sheet_view, mouse, dest)
	accept_event()


func _push_sheet_mouse(sheet_view: SubViewport, source: InputEventMouse, dest: Vector2) -> void:
	var copy := source.duplicate() as InputEventMouse
	if copy == null:
		return
	copy.position = dest
	copy.global_position = dest
	sheet_view.push_input(copy, true)


## The picture's frame: white corner brackets round it, see-through inside,
## like the game windows' corners.
func _dock_frame() -> UIFrameBox:
	var sb := UIFrameBox.new()
	sb.top_color = Color(0, 0, 0, 0)
	sb.bottom_color = Color(0, 0, 0, 0)
	sb.bracket_color = Color(1, 1, 1, 0.9)
	sb.bracket_length = 26.0
	sb.bracket_width = 3.0
	sb.bracket_offset = -4.0
	sb.content_margin_left = 26.0
	sb.content_margin_right = 26.0
	sb.content_margin_top = 20.0
	sb.content_margin_bottom = 20.0
	return sb


func _wire_row(row: Control, button: Button, action: Callable, accent: bool) -> void:
	if row == null or button == null:
		return
	UIThemeLegacy.apply_text_button(button)
	button.add_theme_font_override("font", UIThemeLegacy.font_title())
	if accent:
		button.add_theme_color_override("font_color", UIThemeLegacy.ACCENT)
		button.add_theme_color_override("font_focus_color", UIThemeLegacy.ACCENT)
	button.material = _stripe_mat
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.clip_contents = false
	button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.focus_mode = Control.FOCUS_NONE
	# The owner wants no tilt wobble on these rows: scale pop, colour and
	# sounds stay (every other Juicy.hover still tilts).
	row.set_meta(Juicy.META_NO_TILT, true)
	# Hover closes the theme's white corner brackets round the row.
	var marks := Juicy.HoverBrackets.new()
	marks.name = "HoverBrackets"
	marks.color = Color(1, 1, 1, 0.95)
	marks.arm = 16.0
	marks.thickness = 3.0
	row.add_child(marks, false, Node.INTERNAL_MODE_FRONT)
	row.mouse_entered.connect(func() -> void: _set_row_hover(row, button, marks, true))
	row.mouse_exited.connect(func() -> void: _set_row_hover(row, button, marks, false))
	row.gui_input.connect(func(event: InputEvent) -> void:
		var mouse := event as InputEventMouseButton
		if mouse == null or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT:
			return
		Juicy.press(row)
		Sfx.play_ui(&"ui_menu_click", -12.0)
		action.call())


func _set_row_hover(row: Control, button: Button, marks: Juicy.HoverBrackets, on: bool) -> void:
	if on:
		Juicy.hover(row)
		Sfx.play_ui(&"ui_menu_hover", -16.0)
	else:
		Juicy.unhover(row)
	marks.animate(1.0 if on else 0.0)
	_slide_label(button, on)


func _slide_label(button: Button, on: bool) -> void:
	var existing: Variant = _button_tweens.get(button, null)
	if existing is Tween and (existing as Tween).is_valid():
		(existing as Tween).kill()
	var dest := HOVER_SLIDE if on else 0.0
	var tw := button.create_tween()
	tw.tween_property(button, ^"offset_left", dest, 0.12)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_button_tweens[button] = tw
