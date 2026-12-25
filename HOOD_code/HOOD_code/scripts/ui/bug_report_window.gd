class_name BugReportWindow
extends HubWindow

## Report a Bug / Feedback, full screen in the Settings look ([HubWindow],
## direct page). Opened from the pause menu (Report a Bug) and the title
## screen (the bug beside the language globe, under QUIT).
##
## One centred panel: BUG / FEEDBACK tabs, TYPE (a dropdown), HOW BAD (bug
## only), the description (at most [constant BugReport.MAX_TEXT] characters,
## the counter under it), ATTACH A FILE with the attached files as chips, the
## game log and screenshot toggles, then the privacy line with its Privacy
## Policy link, CLOSE and SEND. SEND needs an
## endpoint ([constant BugReport.ENDPOINT_SETTING]) and
## [constant BugReport.MIN_TEXT] real characters, and rests
## [constant BugReport.COOLDOWN_SECONDS] after a sent report.
##
## The screenshot is the game frame from just before the pause menu opened:
## grabbed when the pause window starts to open (its menu not drawn yet) and
## kept in memory until the session ends. From the title screen there is none
## and the toggle hides. A failed send keeps everything for a retry; a sent
## one clears the draft and closes.

const PAGE := &"report"
const PANEL_W := 780.0
## Description box height range; it takes what the screen leaves.
const TEXT_MIN_H := 96.0
const TEXT_MAX_H := 260.0
const TYPE_W := 250.0
const THUMB := Vector2(96, 54)
## The SENT state holds this long before the window closes.
const SENT_HOLD := 0.9
## Recent frame rate: one sample a second, this many kept.
const FPS_SAMPLES := 10
const CATEGORY_LABELS: Array[String] = ["Gameplay", "UI", "Settings", "Performance", "Audio", "Online", "Other"]
const NOT_SET_UP := "Reports aren't set up in this build."
const RATE_LIMITED := "You're sending reports too fast. Try again in a minute."
const SENT_TOAST := "Report sent. Thanks!"
## The Privacy Policy link under the privacy line.
const PRIVACY_URL := "https://steamcommunity.com/app/5165390/discussions/0/564800414277651285/"  # NO_TRANSLATE

## The frame from before the pause menu ([method grab_frame]).
static var _capture: Image
static var _capture_fps := 0.0
## Ticks (ms) a successful send leaves SEND resting until.
static var _cooldown_until := 0

var kind: StringName = &"bug"
var severity: StringName = &"minor"
var kind_buttons: Dictionary = {}
var severity_buttons: Dictionary = {}
var category_option: OptionButton
var text_box: TextEdit
var counter: Label
var attach_button: Button
var log_toggle: CheckButton
var shot_toggle: CheckButton
var send_button: Button
var close_button: Button
var status_label: Label
## {path, name, size} per attached file, in order (file0..).
var attachments: Array[Dictionary] = []

var _severity_box: Control
var _chips: HFlowContainer
var _shot_row: Control
var _thumb: TextureRect
var _privacy: Label
var _panel_box: Control
var _http: HTTPRequest
var _dialog: FileDialog
var _sending := false
var _sent := false
var _sweep := 0.0
var _clamping := false
var _fps: PackedFloat32Array = []
var _fps_timer: Timer
## The pause menu was up when this opened: the screenshot can go.
var _from_pause := false
## The capture the toggle last saw (a new one turns it back on).
var _seen_capture: Image


func _init() -> void:
	direct_page = PAGE
	desk_alpha = 0.94


func _extra_pages() -> Array[Dictionary]:
	return [{"id": PAGE, "label": "FEEDBACK & BUG REPORTS", "hint": ""}]


func _is_immersive(_id: StringName) -> bool:
	return true


# --------------------------------------------------------------------------
# Build
# --------------------------------------------------------------------------

func _build_app_body(id: StringName) -> Control:
	if id != PAGE:
		return null
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := _center_panel(page, PANEL_W)
	box.add_theme_constant_override("separation", 14)
	_panel_box = box.get_parent() as Control

	var tabs := _tab_row([[&"bug", "BUG"], [&"feedback", "FEEDBACK"]], set_kind, kind_buttons, "Kind_")
	tabs.name = "KindTabs"
	for b: Button in kind_buttons.values():
		b.custom_minimum_size.y = 38
		b.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	box.add_child(tabs)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	box.add_child(row)
	var type_col := _column("TYPE")
	type_col.custom_minimum_size.x = TYPE_W
	row.add_child(type_col)
	category_option = OptionButton.new()
	category_option.name = "CategoryOption"
	category_option.custom_minimum_size = Vector2(0, 34)
	category_option.focus_mode = Control.FOCUS_NONE
	category_option.add_theme_font_override("font", UITheme.font_title())
	category_option.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	for label: String in CATEGORY_LABELS:
		category_option.add_item(label)
	category_option.get_popup().add_theme_font_size_override("font_size", UITheme.FONT_MD)
	Juicy.attach(category_option)
	type_col.add_child(category_option)
	var sev_col := _column("HOW BAD")
	sev_col.name = "Severity"
	sev_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_severity_box = sev_col
	var sev_tabs := _tab_row([[&"minor", "MINOR"], [&"moderate", "MODERATE"], [&"urgent", "URGENT"]],
		set_severity, severity_buttons, "Severity_")
	# Not an LB / RB row: those switch BUG / FEEDBACK.
	sev_tabs.remove_meta(PadNav.TABS_META)
	sev_col.add_child(sev_tabs)
	row.add_child(sev_col)

	var text_col := VBoxContainer.new()
	text_col.add_theme_constant_override("separation", 4)
	box.add_child(text_col)
	text_box = TextEdit.new()
	text_box.name = "Description"
	text_box.placeholder_text = "Describe the bug or feedback in detail"
	text_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	text_box.custom_minimum_size = Vector2(0, TEXT_MAX_H)
	text_box.add_theme_font_override("font", UITheme.font_body())
	text_box.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	var field := UITheme.flat(Color(0.02, 0.02, 0.02, 0.9), UITheme.BORDER_LIT, 1, 12)
	text_box.add_theme_stylebox_override("normal", field)
	text_box.add_theme_stylebox_override("focus", UITheme.flat(Color(0.02, 0.02, 0.02, 0.9), UITheme.ACCENT, 1, 12))
	text_box.add_theme_stylebox_override("read_only", UITheme.flat(Color(0.02, 0.02, 0.02, 0.9), UITheme.BORDER, 1, 12))
	text_box.text_changed.connect(_on_text_changed)
	text_col.add_child(text_box)
	counter = _label("0 / %d" % BugReport.MAX_TEXT, UITheme.FONT_SM, UITheme.TEXT_MUTED, true)
	counter.name = "Counter"
	counter.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	text_col.add_child(counter)

	var files_col := _column("ATTACHMENTS")
	box.add_child(files_col)
	var attach_row := HBoxContainer.new()
	attach_row.add_theme_constant_override("separation", 14)
	files_col.add_child(attach_row)
	attach_button = _button("ATTACH A FILE", UITheme.FONT_SM)
	attach_button.name = "AttachButton"
	attach_button.custom_minimum_size = Vector2(176, 34)
	attach_button.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	attach_button.add_theme_constant_override("h_separation", 0)
	var clip := GlyphMark.new()
	clip.glyph = &"clip"
	clip.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	clip.offset_left = 10.0
	clip.offset_right = 28.0
	clip.offset_top = -9.0
	clip.offset_bottom = 9.0
	attach_button.add_child(clip)
	attach_button.pressed.connect(_on_attach)
	attach_row.add_child(attach_button)
	var hint := _label("Up to 5 screenshots or clips, 10 MB each", UITheme.FONT_SM, UITheme.TEXT_MUTED)
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	attach_row.add_child(hint)
	_chips = HFlowContainer.new()
	_chips.name = "Chips"
	_chips.add_theme_constant_override("h_separation", 8)
	_chips.add_theme_constant_override("v_separation", 8)
	_chips.visible = false
	files_col.add_child(_chips)

	box.add_child(_hline())
	var toggles := HBoxContainer.new()
	toggles.add_theme_constant_override("separation", 28)
	box.add_child(toggles)
	log_toggle = _toggle("LogToggle", "Include game log")
	toggles.add_child(log_toggle)
	var shot_row := HBoxContainer.new()
	shot_row.name = "ShotRow"
	shot_row.add_theme_constant_override("separation", 10)
	_shot_row = shot_row
	shot_toggle = _toggle("ShotToggle", "Include a screenshot of the game")
	shot_row.add_child(shot_toggle)
	_thumb = TextureRect.new()
	_thumb.name = "Thumb"
	_thumb.custom_minimum_size = THUMB
	_thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_thumb.draw.connect(func() -> void:
		_thumb.draw_rect(Rect2(Vector2.ZERO, _thumb.size), UITheme.BORDER_LIT, false, 1.0))
	shot_row.add_child(_thumb)
	toggles.add_child(shot_row)
	log_toggle.toggled.connect(func(_on: bool) -> void: _refresh())
	shot_toggle.toggled.connect(func(on: bool) -> void:
		_thumb.modulate.a = 1.0 if on else 0.35
		_refresh())

	status_label = _label("", UITheme.FONT_SM, UITheme.ERROR, false, true)
	status_label.name = "Status"
	status_label.visible = false
	box.add_child(status_label)

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 10)
	box.add_child(bottom)
	var privacy_col := VBoxContainer.new()
	privacy_col.name = "PrivacyColumn"
	privacy_col.add_theme_constant_override("separation", 2)
	privacy_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	privacy_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bottom.add_child(privacy_col)
	_privacy = _label("", UITheme.FONT_SM, UITheme.TEXT_MUTED, false, true)
	_privacy.name = "Privacy"
	privacy_col.add_child(_privacy)
	privacy_col.add_child(_privacy_link())
	close_button = _button("CLOSE", UITheme.FONT_SM)
	close_button.name = "CloseReport"
	close_button.custom_minimum_size = Vector2(130, 40)
	close_button.set_meta(PadNav.LAST_META, true)
	close_button.pressed.connect(close)
	bottom.add_child(close_button)
	send_button = _button("SEND", UITheme.FONT_SM, true)
	send_button.name = "SendButton"
	send_button.custom_minimum_size = Vector2(150, 40)
	send_button.pressed.connect(send)
	send_button.draw.connect(_draw_send)
	bottom.add_child(send_button)
	return page


## "Privacy Policy" under the privacy line: opens [constant PRIVACY_URL].
func _privacy_link() -> LinkButton:
	var link := LinkButton.new()
	link.name = "PrivacyLink"
	link.text = "Privacy Policy"
	link.tooltip_text = PRIVACY_URL
	link.uri = PRIVACY_URL
	link.underline = LinkButton.UNDERLINE_MODE_ON_HOVER
	link.focus_mode = Control.FOCUS_NONE
	link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	link.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	link.add_theme_font_override("font", UITheme.font_title())
	link.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	link.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	link.add_theme_color_override("font_hover_color", UITheme.ACCENT_BRIGHT)
	link.add_theme_color_override("font_pressed_color", UITheme.ACCENT_BRIGHT)
	return link


func _column(caption: String) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	col.add_child(_label(caption, UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
	return col


func _toggle(node_name: String, text: String) -> CheckButton:
	var t := CheckButton.new()
	t.name = node_name
	t.text = text
	t.button_pressed = true
	t.focus_mode = Control.FOCUS_NONE
	t.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	Juicy.attach(t)
	return t


func _on_ready_configured() -> void:
	super._on_ready_configured()
	_http = HTTPRequest.new()
	_http.name = "Http"
	_http.timeout = BugReport.TIMEOUT_SECONDS
	_http.request_completed.connect(_on_request_completed)
	add_child(_http)
	_fps_timer = Timer.new()
	_fps_timer.wait_time = 1.0
	_fps_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_fps_timer.timeout.connect(_sample_fps)
	add_child(_fps_timer)
	_fps_timer.start()
	Net.session_ended.connect(func(_reason: String) -> void: _capture = null)
	_hook_pause.call_deferred()
	set_kind(&"bug", false)
	set_severity(&"minor", false)


## The pause window starts opening before it draws: the last frame is the game.
func _hook_pause() -> void:
	var pause := UIManager.find_window(&"pause")
	if pause != null and not pause.open_state_changed.is_connected(_on_pause_state):
		pause.open_state_changed.connect(_on_pause_state)


func _on_pause_state(open: bool) -> void:
	if open:
		grab_frame(get_tree().root)


## Keeps [param view]'s last drawn frame as the report screenshot. Headless
## draws nothing: no screenshot.
func grab_frame(view: Viewport) -> void:
	if DisplayServer.get_name() == "headless" or view == null:
		return
	var img := view.get_texture().get_image()
	if img == null or img.is_empty():
		return
	if img.get_width() > 1920:
		img.resize(1920, int(img.get_height() * 1920.0 / img.get_width()), Image.INTERPOLATE_BILINEAR)
	set_capture(img, recent_fps())


## The screenshot to offer (tests hand one in; null drops it).
static func set_capture(img: Image, fps: float = 0.0) -> void:
	_capture = img
	_capture_fps = fps


static func capture() -> Image:
	return _capture


static func cooldown_left() -> float:
	return maxf(0.0, (_cooldown_until - Time.get_ticks_msec()) / 1000.0)


## Tests: SEND rests no longer.
static func reset_cooldown() -> void:
	_cooldown_until = 0


func _sample_fps() -> void:
	if is_open:
		return
	_fps.append(Engine.get_frames_per_second())
	if _fps.size() > FPS_SAMPLES:
		_fps.remove_at(0)


## Average of the last seconds of play (the menus' own frames left out).
func recent_fps() -> float:
	if _fps.is_empty():
		return Engine.get_frames_per_second()
	var sum := 0.0
	for f: float in _fps:
		sum += f
	return sum / _fps.size()


# --------------------------------------------------------------------------
# Open / close
# --------------------------------------------------------------------------

func _on_before_open() -> void:
	super._on_before_open()
	var pause := UIManager.find_window(&"pause")
	_from_pause = pause != null and pause.is_open
	desk_alpha = 0.86 if _from_pause else 0.94
	_sent = false
	# Room for the clip left of the text in any language.
	attach_button.custom_minimum_size.x = maxf(176.0, UITheme.text_width(attach_button, UITheme.FONT_SM) + 56.0)
	var shot := _capture if _from_pause else null
	_shot_row.visible = shot != null
	if shot != null and shot != _seen_capture:
		_seen_capture = shot
		_thumb.texture = ImageTexture.create_from_image(_thumbnail(shot))
		shot_toggle.set_pressed_no_signal(true)
		_thumb.modulate.a = 1.0
	if not _sending:
		send_button.text = "SEND"
		_show_status("", UITheme.ERROR)
	_refresh()
	set_process(true)


func _on_after_close() -> void:
	super._on_after_close()
	if _sent:
		clear_draft()


func _thumbnail(img: Image) -> Image:
	var small := img.duplicate() as Image
	var h := int(THUMB.y * 2.0)
	small.resize(int(img.get_width() * float(h) / img.get_height()), h, Image.INTERPOLATE_BILINEAR)
	return small


## The description box takes the height the screen leaves (1280x720 too).
func _fit_height() -> void:
	if _panel_box == null or text_box == null:
		return
	var rest := _panel_box.get_combined_minimum_size().y - text_box.custom_minimum_size.y
	var room := get_viewport_rect().size.y - TOP_BAR_H - EDGE * 2.0 - rest
	var h := roundf(clampf(room, TEXT_MIN_H, TEXT_MAX_H))
	if absf(h - text_box.custom_minimum_size.y) >= 1.0:
		text_box.custom_minimum_size.y = h


func pad_first() -> Control:
	return category_option


## Controller LB / RB: BUG / FEEDBACK.
func pad_tab(dir: int) -> bool:
	var i := BugReport.KINDS.find(kind)
	set_kind(BugReport.KINDS[posmod(i + dir, BugReport.KINDS.size())])
	return true


# --------------------------------------------------------------------------
# Form
# --------------------------------------------------------------------------

func set_kind(id: StringName, sound: bool = true) -> void:
	if _locked():
		_light_tabs(kind_buttons, kind)
		return
	kind = id
	_light_tabs(kind_buttons, kind)
	if _severity_box != null:
		_severity_box.visible = kind == &"bug"
	if sound:
		Sfx.play_ui(&"ui_click", -12.0)
	_refresh()


func set_severity(id: StringName, sound: bool = true) -> void:
	if _locked():
		_light_tabs(severity_buttons, severity)
		return
	severity = id
	_light_tabs(severity_buttons, severity)
	var urgent := severity_buttons.get(&"urgent") as Button
	if urgent != null and severity == &"urgent":
		urgent.add_theme_color_override("font_color", UITheme.ERROR)
	if sound:
		Sfx.play_ui(&"ui_click", -12.0)


## Sending or sent: the form holds still.
func _locked() -> bool:
	return _sending or _sent


func category() -> StringName:
	return BugReport.CATEGORIES[clampi(category_option.selected, 0, BugReport.CATEGORIES.size() - 1)]


func set_category(id: StringName) -> void:
	category_option.select(maxi(0, BugReport.CATEGORIES.find(id)))


## The cap is hard: anything past it (typed or pasted) is cut.
func _on_text_changed() -> void:
	if _clamping:
		return
	if text_box.text.length() > BugReport.MAX_TEXT:
		_clamping = true
		var line := text_box.get_caret_line()
		var col := text_box.get_caret_column()
		text_box.text = text_box.text.left(BugReport.MAX_TEXT)
		text_box.set_caret_line(mini(line, text_box.get_line_count() - 1))
		text_box.set_caret_column(col)
		_clamping = false
		Juicy.shake(counter, 4.0, 0.2)
	_refresh()


func description() -> String:
	return text_box.text


func set_description(value: String) -> void:
	text_box.text = value
	_on_text_changed()


## Counter, SEND, the privacy line.
func _refresh() -> void:
	if text_box == null:
		return
	var n := text_box.text.length()
	counter.text = "%d / %d" % [n, BugReport.MAX_TEXT]
	counter.add_theme_color_override("font_color", UITheme.WARN if n >= BugReport.MAX_TEXT
		else (UITheme.TEXT_DIM if BugReport.text_ok(text_box.text) else UITheme.TEXT_MUTED))
	attach_button.disabled = attachments.size() >= BugReport.MAX_FILES or _sending
	_privacy.text = "Includes your player name, the game log and system info." if log_toggle.button_pressed \
		else "Includes your player name and system info."
	send_button.disabled = not can_send()
	if BugReport.endpoint().is_empty():
		_show_status(NOT_SET_UP, UITheme.TEXT_MUTED)
	elif cooldown_left() > 0.0 and not _sending and not _sent:
		_show_status("Next report in %d s." % ceili(cooldown_left()), UITheme.TEXT_MUTED)
	elif status_label.get_meta(&"auto", false):
		_show_status("", UITheme.ERROR)


func can_send() -> bool:
	return not _sending and not _sent and not BugReport.endpoint().is_empty() \
		and cooldown_left() <= 0.0 and BugReport.text_ok(text_box.text)


## [param auto] lines ([method _refresh]'s) clear themselves; send errors stay
## until the next try.
func _show_status(text: String, color: Color, auto: bool = true) -> void:
	status_label.text = text
	status_label.visible = text != ""
	status_label.set_meta(&"auto", auto and text != "")
	status_label.add_theme_color_override("font_color", color)


func _process(delta: float) -> void:
	super._process(delta)
	if not is_open:
		return
	_fit_height()
	if _sending:
		_sweep = fmod(_sweep + delta * HudPopup.SWEEP_SPEED * 1.6, 1.0)
		send_button.queue_redraw()
	elif cooldown_left() > 0.0 and not _sent:
		_refresh()


func _draw_send() -> void:
	if _sending:
		HudPopup.paint_sweep(send_button, send_button.size.x, send_button.size.y, _sweep, Color.WHITE, 1.0, 2.0)
	elif _sent:
		HudPopup.paint_brackets(send_button, send_button.size.x, send_button.size.y, 3.0, UITheme.GOOD, 10.0, 2.0)


# --------------------------------------------------------------------------
# Attachments
# --------------------------------------------------------------------------

func _on_attach() -> void:
	if attachments.size() >= BugReport.MAX_FILES:
		return
	if _dialog == null:
		_dialog = FileDialog.new()
		_dialog.name = "AttachDialog"
		_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
		_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_dialog.use_native_dialog = true
		_dialog.title = "Attach a file"
		var exts := PackedStringArray()
		for ext: String in BugReport.MIME:
			exts.append("*." + ext)
		_dialog.filters = PackedStringArray(["%s ; %s" % [", ".join(exts), Loc.text("Screenshots, clips and logs")]])
		_dialog.files_selected.connect(add_files)
		_dialog.file_selected.connect(func(path: String) -> void: add_files(PackedStringArray([path])))
		add_child(_dialog)
	var pics := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if not pics.is_empty() and _dialog.current_dir.is_empty():
		_dialog.current_dir = pics
	_dialog.popup_centered_ratio(0.6)


## Adds what fits: allowed types, at most 10 MB, up to five in all. The rest
## get a toast.
func add_files(paths: PackedStringArray) -> void:
	var refused := ""
	for path: String in paths:
		var name := path.get_file()
		if attachments.size() >= BugReport.MAX_FILES:
			refused = Loc.plural("Up to %d file.", "Up to %d files.", BugReport.MAX_FILES) % BugReport.MAX_FILES
			break
		if _has_file(path):
			continue
		if not BugReport.allowed_file(path):
			refused = "Can't attach %s." % name
			continue
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			refused = "Can't open %s." % name
			continue
		var bytes := f.get_length()
		f.close()
		if bytes > BugReport.MAX_FILE_BYTES:
			refused = "%s is over 10 MB." % name
			continue
		attachments.append({"path": path, "name": name, "size": bytes})
	if refused != "":
		UIManager.toast(refused, UIManager.ToastKind.WARN, 2.6)
		Sfx.play_ui(&"ui_error", -14.0)
	_rebuild_chips()
	_refresh()


func remove_file(index: int) -> void:
	if index < 0 or index >= attachments.size() or _sending:
		return
	attachments.remove_at(index)
	Sfx.play_ui(&"ui_close", -14.0)
	_rebuild_chips()
	_refresh()


func _has_file(path: String) -> bool:
	for a: Dictionary in attachments:
		if String(a.path) == path:
			return true
	return false


func _rebuild_chips() -> void:
	for child: Node in _chips.get_children():
		_chips.remove_child(child)
		child.queue_free()
	for i in attachments.size():
		_chips.add_child(_chip(i, attachments[i]))
	_chips.visible = not attachments.is_empty()


## Name, size and an X.
func _chip(index: int, file: Dictionary) -> Control:
	var chip := PanelContainer.new()
	chip.name = "Chip_%d" % index
	var style := _list_card_style(false, UITheme.BORDER_LIT)
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	style.content_margin_right = 4
	chip.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	chip.add_child(row)
	var name_label := _label(String(file.name), UITheme.FONT_SM, UITheme.TEXT, true)
	name_label.name = "Name"
	name_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.custom_minimum_size.x = minf(200.0, UITheme.text_width(name_label, UITheme.FONT_SM) + 2.0)
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(name_label)
	var size_label := _label(BugReport.size_text(int(file.size)), UITheme.FONT_SM, UITheme.TEXT_MUTED)
	size_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(size_label)
	var x := Button.new()
	x.name = "Remove"
	x.focus_mode = Control.FOCUS_NONE
	UITheme.style_close_button(x)
	x.custom_minimum_size = Vector2(24, 24)
	x.add_theme_constant_override("icon_max_width", 10)
	x.tooltip_text = "Remove"
	x.pressed.connect(remove_file.bind(index))
	Juicy.attach(x)
	row.add_child(x)
	chip.tooltip_text = String(file.path)
	return chip


# --------------------------------------------------------------------------
# Send
# --------------------------------------------------------------------------

## The fields and file parts of this report ({fields, files}); empty with a
## status line when a file can't be read.
func build_parts() -> Dictionary:
	var fields: Array = [
		["kind", String(kind)],
		["category", String(category())],
		["severity", String(severity) if kind == &"bug" else "minor"],
		["description", text_box.text.left(BugReport.MAX_TEXT)],
		["meta", JSON.stringify(BugReport.meta(_capture_fps if _from_pause and _capture_fps > 0.0
			else recent_fps(), get_tree()))],
	]
	var files: Array = []
	for i in attachments.size():
		var a := attachments[i]
		var data := FileAccess.get_file_as_bytes(String(a.path))
		if data.is_empty() and int(a.size) > 0:
			_show_status("Can't open %s." % String(a.name), UITheme.ERROR, false)
			return {}
		files.append({"name": "file%d" % i, "filename": String(a.name),
			"type": BugReport.mime_for(String(a.path)), "data": data})
	if _shot_row.visible and shot_toggle.button_pressed and _capture != null:
		files.append({"name": "screenshot", "filename": "screenshot.png", "type": "image/png",
			"data": _capture.save_png_to_buffer()})
	if log_toggle.button_pressed:
		files.append({"name": "log", "filename": "godot.log", "type": "text/plain",
			"data": BugReport.log_tail()})
	return {"fields": fields, "files": files}


func send() -> void:
	if not can_send():
		return
	var parts := build_parts()
	if parts.is_empty():
		Sfx.play_ui(&"ui_error", -14.0)
		return
	var boundary := BugReport.new_boundary()
	var body := BugReport.multipart(boundary, parts.fields, parts.files)
	_http.timeout = BugReport.TIMEOUT_SECONDS
	var err := _http.request_raw(BugReport.endpoint(), BugReport.headers(boundary), HTTPClient.METHOD_POST, body)
	if err != OK:
		_failed("Couldn't reach the server. Try again.")
		return
	_set_sending(true)


func is_sending() -> bool:
	return _sending


func _set_sending(on: bool) -> void:
	_sending = on
	_sweep = 0.0
	send_button.text = "SENDING" if on else ("SENT" if _sent else "SEND")
	send_button.add_theme_color_override("font_disabled_color", UITheme.TEXT if on
		else (UITheme.GOOD if _sent else UITheme.TEXT_MUTED))
	category_option.disabled = on or _sent
	text_box.editable = not (on or _sent)
	log_toggle.disabled = on or _sent
	shot_toggle.disabled = on or _sent
	for x: Node in _chips.find_children("Remove", "Button", true, false):
		(x as Button).disabled = on or _sent
	if on:
		_show_status("", UITheme.ERROR)
	_refresh()
	send_button.queue_redraw()


func _on_request_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_sending = false
	if result == HTTPRequest.RESULT_SUCCESS and BugReport.accepted(code, body):
		_on_sent()
		return
	if result == HTTPRequest.RESULT_TIMEOUT:
		_failed("The server didn't answer. Try again.")
	elif result != HTTPRequest.RESULT_SUCCESS:
		_failed("Couldn't reach the server. Try again.")
	elif code == 429:
		_failed(RATE_LIMITED)
	else:
		print("[BugReport] refused %d: %s" % [code, body.get_string_from_utf8().left(300)])  # NO_TRANSLATE
		_failed("Couldn't send the report (%d). Try again." % code)


func _on_sent() -> void:
	_sent = true
	_cooldown_until = Time.get_ticks_msec() + int(BugReport.COOLDOWN_SECONDS * 1000.0)
	_set_sending(false)
	Sfx.play_ui(&"objective_done", -10.0)
	Juicy.punch(send_button, 1.08, 0.26)
	UIManager.toast(SENT_TOAST, UIManager.ToastKind.INFO, 2.6)
	if not is_open:
		clear_draft()
		return
	get_tree().create_timer(SENT_HOLD, true, false, true).timeout.connect(func() -> void:
		if is_open and _sent:
			close())


## Everything stays for a retry.
func _failed(text: String) -> void:
	_set_sending(false)
	_show_status(text, UITheme.ERROR, false)
	Sfx.play_ui(&"ui_error", -14.0)
	if is_open:
		Juicy.shake(send_button, 5.0, 0.25)
	else:
		UIManager.toast(text, UIManager.ToastKind.ERROR, 3.0)


## After a sent report: a blank form for the next one.
func clear_draft() -> void:
	_sent = false
	text_box.text = ""
	attachments.clear()
	_rebuild_chips()
	set_kind(&"bug", false)
	set_severity(&"minor", false)
	category_option.select(0)
	log_toggle.set_pressed_no_signal(true)
	_set_sending(false)


## The clip on ATTACH A FILE ([method HubTile.paint_glyph]).
class GlyphMark extends Control:
	var glyph: StringName = &""
	var color := UITheme.TEXT

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		HubTile.paint_glyph(self, glyph, size * 0.5, minf(size.x, size.y) * 0.5, color, Color(0, 0, 0, 0))
