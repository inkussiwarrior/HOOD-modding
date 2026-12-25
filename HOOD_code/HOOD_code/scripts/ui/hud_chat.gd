class_name HudChat
extends Control

## Bottom-left log above the quickslots: player chat and world events only
## ([method UIManager.world_event]: Harbour ambushes and raids, a shop hit or
## robbed, a shopkeeper calling for help). Toasts, pickups, banners and tips
## have their own places. Enter opens a faint box so the crew can talk.

enum Kind { CHAT, INFO, GOOD, WARN, ERROR, OBJECTIVE }

const IDLE_FADE_AFTER := 5.0
const FADE_SECONDS := 0.75
const MAX_LINES := 48
const MAX_CHARS := 140
const ACTIVE_BG_ALPHA := 0.10
const WIDTH := 400.0
const HEIGHT := 168.0
## Left dock is taller than its chrome; sit just above hotbar + vitals.
const DOCK_BOTTOM := 24.0
const DOCK_CONTENT := 82.0
const GAP := 10.0
const MARGIN_LEFT := 24.0

signal composing_changed(open: bool)

var composing: bool = false

var _panel: PanelContainer
var _log: VBoxContainer
var _scroll: ScrollContainer
var _field: LineEdit
var _input_wrap: PanelContainer
var _idle: float = 999.0
var _alpha: float = 0.0
var _box_active: bool = false
var _line_texts: PackedStringArray = PackedStringArray()
var _line_kinds: Array[int] = []


func _ready() -> void:
	name = "Chat"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	grow_horizontal = Control.GROW_DIRECTION_END
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_left = MARGIN_LEFT
	offset_right = MARGIN_LEFT + WIDTH
	offset_bottom = -(DOCK_BOTTOM + DOCK_CONTENT + GAP)
	offset_top = offset_bottom - HEIGHT
	modulate.a = 0.0
	_build()
	if UIManager != null:
		UIManager.register_chat(self)
		if not UIManager.window_stack_changed.is_connected(_on_windows):
			UIManager.window_stack_changed.connect(_on_windows)
	tree_exiting.connect(_unregister)


func _unregister() -> void:
	if UIManager != null:
		UIManager.unregister_chat(self)


func _build() -> void:
	_panel = PanelContainer.new()
	_panel.name = "Box"
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_theme_stylebox_override("panel", _box_style(0.0))
	add_child(_panel)

	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 4)
	_panel.add_child(col)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_scroll)

	_log = VBoxContainer.new()
	_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log.alignment = BoxContainer.ALIGNMENT_END
	_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_log.add_theme_constant_override("separation", 1)
	_scroll.add_child(_log)

	_input_wrap = PanelContainer.new()
	_input_wrap.visible = false
	_input_wrap.mouse_filter = Control.MOUSE_FILTER_STOP
	_input_wrap.add_theme_stylebox_override("panel",
		UIThemeClassic.flat(Color(0, 0, 0, 0.22), Color(1, 1, 1, 0.16), 1, 6, 3, false))
	col.add_child(_input_wrap)

	_field = LineEdit.new()
	_field.max_length = MAX_CHARS
	_field.placeholder_text = "Say something..."
	_field.context_menu_enabled = false
	_field.flat = true
	_field.caret_blink = true
	_field.add_theme_font_override("font", UIThemeClassic.font_body())
	_field.add_theme_font_size_override("font_size", UIThemeClassic.FONT_SM + 1)
	_field.add_theme_color_override("font_color", Color.WHITE)
	_field.add_theme_color_override("font_placeholder_color", UIThemeClassic.TEXT_MUTED)
	_field.add_theme_color_override("caret_color", Color.WHITE)
	_field.add_theme_stylebox_override("normal", _empty_input())
	_field.add_theme_stylebox_override("focus", _empty_input())
	_field.text_submitted.connect(_on_submit)
	_input_wrap.add_child(_field)


func _empty_input() -> StyleBoxEmpty:
	var sb := StyleBoxEmpty.new()
	sb.content_margin_left = 4
	sb.content_margin_right = 4
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	return sb


func _box_style(alpha: float) -> StyleBoxFlat:
	var edge := Color(1, 1, 1, 0.14 if alpha > 0.01 else 0.0)
	return UIThemeClassic.flat(Color(0, 0, 0, alpha), edge, 1 if alpha > 0.01 else 0, 8, 3, false)


func _process(delta: float) -> void:
	if composing:
		_idle = 0.0
		if _field != null and not _field.has_focus():
			_field.grab_focus()
	elif _line_texts.is_empty():
		_idle = IDLE_FADE_AFTER + 1.0
	else:
		_idle += delta

	var want := 1.0 if composing or (_idle < IDLE_FADE_AFTER and not _line_texts.is_empty()) else 0.0
	var step := delta / FADE_SECONDS if FADE_SECONDS > 0.0 else 1.0
	_alpha = move_toward(_alpha, want, step)
	modulate.a = _alpha
	if _box_active != composing:
		_box_active = composing
		if _panel != null:
			_panel.add_theme_stylebox_override("panel",
				_box_style(ACTIVE_BG_ALPHA if composing else 0.0))


func begin_compose() -> void:
	if composing:
		return
	composing = true
	_idle = 0.0
	_alpha = 1.0
	modulate.a = 1.0
	mouse_filter = Control.MOUSE_FILTER_STOP
	_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	_input_wrap.visible = true
	_field.text = ""
	_field.grab_focus()
	_panel.add_theme_stylebox_override("panel", _box_style(ACTIVE_BG_ALPHA))
	InputHints.publish(&"chat", [["toggle_chat", "Send"], ["ui_pause", "Cancel"]],
		"Chat", UIThemeClassic.TEXT, 20)
	composing_changed.emit(true)


func cancel_compose() -> void:
	if not composing:
		return
	composing = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_input_wrap.visible = false
	_field.text = ""
	_field.release_focus()
	_idle = 0.0
	InputHints.clear(&"chat")
	composing_changed.emit(false)


func _on_submit(text: String) -> void:
	if not composing:
		return
	cancel_compose()
	if UIManager != null:
		UIManager.submit_player_chat(text)


func post_toast(text: String, kind: UIManager.ToastKind) -> void:
	var mapped := Kind.INFO
	match kind:
		UIManager.ToastKind.GOOD:
			mapped = Kind.GOOD
		UIManager.ToastKind.WARN:
			mapped = Kind.WARN
		UIManager.ToastKind.ERROR:
			mapped = Kind.ERROR
	post(text, mapped)


func post_player(who: String, text: String) -> void:
	var name := who.strip_edges()
	if name.is_empty():
		name = "Tenant"
	post("%s: %s" % [name, text], Kind.CHAT)


func post(text: String, kind: Kind) -> void:
	var line := sanitize(text)
	if line.is_empty():
		return
	while _log.get_child_count() >= MAX_LINES:
		var oldest := _log.get_child(0)
		_log.remove_child(oldest)
		oldest.queue_free()
		if not _line_texts.is_empty():
			_line_texts.remove_at(0)
			_line_kinds.remove_at(0)
	var label := Label.new()
	label.text = line
	# World events translate on each screen; what players type never does.
	if kind == Kind.CHAT:
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_override("font", UIThemeClassic.font_body())
	label.add_theme_font_size_override("font_size", UIThemeClassic.FONT_SM + 1)
	label.add_theme_color_override("font_color", color_for(kind))
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	label.add_theme_constant_override("outline_size", 4)
	label.custom_minimum_size.x = WIDTH - 20.0
	_log.add_child(label)
	_line_texts.append(line)
	_line_kinds.append(int(kind))
	_idle = 0.0
	_alpha = 1.0
	modulate.a = 1.0
	_scroll_to_end()


func _scroll_to_end() -> void:
	await get_tree().process_frame
	if _scroll != null:
		_scroll.scroll_vertical = 1 << 30


func _on_windows() -> void:
	if composing and UIManager != null and UIManager.has_blocking_window():
		cancel_compose()


static func sanitize(text: String) -> String:
	var cleaned := text.replace("\n", " ").replace("\r", " ").strip_edges()
	if cleaned.length() > MAX_CHARS:
		cleaned = cleaned.substr(0, MAX_CHARS)
	return cleaned


static func color_for(kind: Kind) -> Color:
	match kind:
		Kind.CHAT:
			return Color.WHITE
		Kind.GOOD:
			return UIThemeClassic.GOOD
		Kind.WARN:
			return UIThemeClassic.WARN
		Kind.ERROR:
			return UIThemeClassic.ERROR
		Kind.OBJECTIVE:
			return UIThemeClassic.ACCENT
		_:
			return UIThemeClassic.TEXT


## Empties the log and closes the box (the session ended): the next save
## does not open on the last one's lines.
func clear() -> void:
	cancel_compose()
	for child: Node in _log.get_children():
		_log.remove_child(child)
		child.queue_free()
	_line_texts.clear()
	_line_kinds.clear()
	_alpha = 0.0
	modulate.a = 0.0


func has_text(snippet: String) -> bool:
	for line: String in _line_texts:
		if line.find(snippet) >= 0:
			return true
	return false
