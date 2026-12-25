class_name MenuLanguageWindow
extends JuicyWindow

## The title screen's language picker, opened by the globe under QUIT
## ([code]main_menu.gd[/code]). One row per shipped language in its own
## name and script ([constant Loc.NATIVE_NAMES], never translated); the one
## in use is amber with a check. A pick switches at once and saves
## ([member GameConfig.language], the same setting as Settings > GAMEPLAY >
## Language); the window stays up so the change shows.
##
## The card is the news card's face ([method MenuNewsCard.paint_face]). Esc,
## pad B and Back close it. Up / down (arrows, D-pad) step the rows and pull
## the pad cursor along, so A picks the row under it; Enter picks too.

const WIDTH := 300.0
const ROW_H := 34.0
## Room on the left of a row for the check.
const ROW_INDENT := 34

var _rows: Array[LanguageRow] = []
var _back: Button
var _bracket := MenuNewsCard.BRACKET_TO
var _sheen := -1.0
var _face_tween: Tween
## The pad cursor follows focus only for steps (not a hover).
var _hover_focus := false


func _on_ready_configured() -> void:
	var pad := StyleBoxEmpty.new()
	pad.content_margin_left = MenuNewsCard.PAD
	pad.content_margin_right = MenuNewsCard.PAD
	pad.content_margin_top = MenuNewsCard.PAD - 4
	pad.content_margin_bottom = MenuNewsCard.PAD
	_panel.add_theme_stylebox_override("panel", pad)
	_panel.custom_minimum_size = Vector2(WIDTH, 0.0)
	_panel.draw.connect(_paint_panel)
	_build()
	GameConfig.language_changed.connect(func(_locale: String) -> void: _sync_rows())


func _build() -> void:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(col)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(head)
	var globe := GlyphMark.new()
	globe.custom_minimum_size = Vector2(30, 30)
	head.add_child(globe)
	var title := Label.new()
	title.name = "LanguageTitle"
	title.text = "LANGUAGE"
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", UIThemeLegacy.font_title())
	title.add_theme_font_size_override("font_size", UIThemeLegacy.FONT_LG)
	title.add_theme_color_override("font_color", UIThemeLegacy.ACCENT)
	head.add_child(title)

	var rule := ColorRect.new()
	rule.color = Color(1, 1, 1, 0.16)
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(rule)

	var list := VBoxContainer.new()
	list.name = "Languages"
	list.add_theme_constant_override("separation", 2)
	list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(list)
	for code: String in Loc.LOCALES:
		var row := LanguageRow.new()
		row.name = "Lang_" + code
		row.code = code
		row.text = Loc.native_name(code)
		row.custom_minimum_size = Vector2(0, ROW_H)
		row.pressed.connect(pick.bind(code))
		row.mouse_entered.connect(_hover_row.bind(row))
		row.focus_entered.connect(_follow_focus.bind(row))
		list.add_child(row)
		_style_row(row)
		Juicy.attach(row)
		_rows.append(row)

	_back = Button.new()
	_back.name = "BackButton"
	_back.text = "Back"
	_back.custom_minimum_size = Vector2(0, ROW_H)
	_back.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_back.pressed.connect(close)
	_back.mouse_entered.connect(_hover_row.bind(_back))
	_back.focus_entered.connect(_follow_focus.bind(_back))
	UIThemeLegacy.apply_text_button(_back, UIThemeLegacy.FONT_MD)
	_back.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_back.focus_mode = Control.FOCUS_ALL
	col.add_child(_back)
	Juicy.attach(_back)
	for n: Node in _back.get_children(true):
		if n is Juicy.HoverBrackets:
			(n as Juicy.HoverBrackets).arm = 12.0
			(n as Juicy.HoverBrackets).thickness = 3.0
	_sync_rows()


func _style_row(row: LanguageRow) -> void:
	var clear := StyleBoxEmpty.new()
	clear.content_margin_left = ROW_INDENT
	clear.content_margin_right = 8
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		row.add_theme_stylebox_override(state, clear)
	row.flat = true
	row.focus_mode = Control.FOCUS_ALL
	row.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# Shaped (and its CJK fallback picked) in its own language.
	row.language = row.code
	row.add_theme_font_size_override("font_size", UIThemeLegacy.FONT_MD + 1)
	row.add_theme_color_override("font_outline_color", Color.BLACK)
	row.add_theme_constant_override("outline_size", 6)


## Picks [param code]: the game switches to it now and the choice is saved.
func pick(code: String) -> void:
	if not code in Loc.LOCALES:
		return
	if GameConfig.language != code:
		GameConfig.language = code
		GameConfig.save_settings()
	_sync_rows()


## The row of the language in use.
func current_row() -> LanguageRow:
	for row: LanguageRow in _rows:
		if row.code == Loc.current():
			return row
	return null


## The language in use is amber with a check; the rest white.
func _sync_rows() -> void:
	var now := Loc.current()
	for row: LanguageRow in _rows:
		var on := row.code == now
		row.current = on
		var tone := UIThemeLegacy.ACCENT if on else Color(1, 1, 1, 0.86)
		row.add_theme_font_override("font", UIThemeLegacy.font_title() if on else UIThemeLegacy.font_body())
		for key: String in ["font_color", "font_focus_color"]:
			row.add_theme_color_override(key, tone)
		for key: String in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			row.add_theme_color_override(key, UIThemeLegacy.ACCENT if on else Color.WHITE)
		row.queue_redraw()


func _on_before_open() -> void:
	_sync_rows()
	_hover_focus = false
	if Juicy.enabled():
		_bracket = MenuNewsCard.BRACKET_FROM
		_sheen = -1.0
		if _face_tween != null and _face_tween.is_valid():
			_face_tween.kill()
		_face_tween = create_tween()
		_face_tween.tween_method(_set_bracket, MenuNewsCard.BRACKET_FROM, MenuNewsCard.BRACKET_TO, 0.32)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_face_tween.tween_method(_set_sheen, 0.0, 1.0, 0.75)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	else:
		_set_bracket(MenuNewsCard.BRACKET_TO)
	_focus_current.call_deferred()


## The card unfolds like the game windows (no dither card: it paints the
## news card's face).
func unfolds() -> bool:
	return true


func _focus_current() -> void:
	if not is_open:
		return
	var row := current_row()
	if row != null:
		row.grab_focus()


## A hover (mouse or pad cursor) moves focus there, so the arrows carry on
## from it; the cursor is already on it.
func _hover_row(row: Button) -> void:
	if not is_open or row.has_focus():
		return
	_hover_focus = true
	row.grab_focus()
	_hover_focus = false


## A step with the arrows / D-pad: the pad cursor follows, so A clicks it.
func _follow_focus(row: Button) -> void:
	if _hover_focus or not Pad.cursor_active():
		return
	# Past the unfold, so the row sits where it rests.
	if _panel.scale.y < 0.99:
		await get_tree().create_timer(0.3).timeout
	if is_open and row.has_focus() and row.is_visible_in_tree():
		Pad.move_cursor_to(Pad.control_point(row))


func _set_bracket(v: float) -> void:
	_bracket = v
	_panel.queue_redraw()


func _set_sheen(v: float) -> void:
	_sheen = v
	_panel.queue_redraw()


func _paint_panel() -> void:
	MenuNewsCard.paint_face(_panel, _panel.size, _bracket, _sheen)


## One language: its own name, never translated; a check on the left of the
## one in use.
class LanguageRow extends Button:
	var code := ""
	var current := false

	func _draw() -> void:
		if not current:
			return
		var tone := UIThemeLegacy.ACCENT
		var at := Vector2(12.0, size.y * 0.5)
		var w := 3.0
		draw_line(at + Vector2(0, 0), at + Vector2(4, 4), tone, w)
		draw_line(at + Vector2(3, 4), at + Vector2(11, -5), tone, w)


## The globe beside the title.
class GlyphMark extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	func _draw() -> void:
		HubTile.paint_glyph(self, &"globe", size * 0.5, minf(size.x, size.y) * 0.5, UIThemeLegacy.ACCENT,
			Color(0, 0, 0, 0))
