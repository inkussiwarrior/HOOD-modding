class_name HubWindow
extends JuicyWindow

## Full-screen window in the game-window look, shared by the Mission Planner,
## the store manager, the title screen's PLAY / save slots, and Settings.
##
##   hub: big picture tiles in a row ([HubTile]), each opening a full-screen
##     page in place of the hub ([method open_app]).
##   top bar: BACK (while a page is open), the page title and hint, optional
##     stats on the right ([method _build_top_stats]), the close button.
##   Esc steps back from a page to the hub first, then closes.
##
## A window with [member direct_page] set skips the hub: it opens straight on
## that page and BACK closes it (save slots, settings).
##
## Subclasses list their tiles in [method _app_list] and build each page in
## [method _build_app_body]. Pages are either a full-screen card or, for
## [method _is_immersive] ones, lay out their own see-through panels over a 3D
## view or a picture ([method _side_panel], [method _main_panel],
## [method _page_backdrop]).

## Height of the top bar.
const TOP_BAR_H := 84.0
## Gap round the hub and the page cards.
const EDGE := 28.0
## Width of the see-through side panel over full-screen pages.
const SIDE_W := 440.0
## Tile pictures, rendered by tools/planner_tiles.tscn.
const PICTURE_PATH := "res://assets/UI/Planner/%s.png"
## Delay after opening before the tiles have unfolded.
const INTRO_SECONDS := 0.35

## Palette and branding. Subclasses set these in _init().
var accent := UITheme.ACCENT
var desk_top := Color("141414")
var desk_bottom := Color("050505")
## Below 1 the world behind shows through faintly (title screen).
var desk_alpha := 1.0
var hub_title := ""
var os_tagline := ""
## Opens straight on this page with no hub; BACK and Esc close the window.
var direct_page: StringName = &""

var _desk: Control
var _pages: Control
var _hub: Control
var _tiles: Dictionary = {} ## app id -> HubTile
var _top_title: Label
var _top_hint: Label
var _back_button: Button
var _current_app: StringName = &""
var _apps: Dictionary = {} ## app id -> full-screen page
var _pictures: Dictionary = {} ## path -> Texture2D (null = missing)
var _intro_tween: Tween
var _clock_left := 0.0
var _pulse := 0.0
## [method ask]'s card ({dim, title, body, cancel, ok}), built on first use.
var _ask: Dictionary = {}
var _ask_ok: Callable
var _ask_cancel: Callable
## The page's ABOUT THIS SETTING labels ([method _about_panel]).
var _about_box: Dictionary = {}


# --------------------------------------------------------------------------
# Hooks
# --------------------------------------------------------------------------

## Hub tiles, left to right: {id, label, glyph, picture, hint}, optional
## `ratio` (width against the other tiles, default 1). Pages that are not
## tiles (opened from a page) go in [method _extra_pages].
func _app_list() -> Array[Dictionary]:
	return []


## Pages with no tile: {id, label, hint}.
func _extra_pages() -> Array[Dictionary]:
	return []


func _build_app_body(_id: StringName) -> Control:
	return null


## Full-screen page that lays out its own panels (a 3D view or a backdrop
## picture behind see-through panels) instead of sitting on a card.
func _is_immersive(_id: StringName) -> bool:
	return false


## Called on a tile press. Return true when the subclass handled it itself
## (SOLO jumps straight to the save slots).
func _on_tile_pressed(_id: StringName) -> bool:
	return false


## Extra widgets on the right of the top bar, before the close button.
func _build_top_stats(_row: HBoxContainer) -> void:
	pass


func _refresh_top_stats() -> void:
	pass


func _on_app_shown(_id: StringName) -> void:
	pass


func _on_app_hidden(_id: StringName) -> void:
	pass


## False blocks Esc from stepping back (a tour is running).
func _can_go_back() -> bool:
	return true


## Why the tile [param _id] is shut, or "" when it opens ([method refresh_tile_locks]).
func _tile_lock_reason(_id: StringName) -> String:
	return ""


# --------------------------------------------------------------------------
# Build
# --------------------------------------------------------------------------

func _on_ready_configured() -> void:
	if _panel != null:
		_panel.add_theme_stylebox_override("panel", UITheme.empty())
		theme = UITheme.get_theme()
		_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_desk = Control.new()
	_desk.name = "Desktop"
	_desk.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_desk.mouse_filter = Control.MOUSE_FILTER_PASS
	_desk.draw.connect(_draw_backdrop)
	_panel.add_child(_desk)
	_pages = Control.new()
	_pages.name = "Pages"
	_pages.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pages.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_desk.add_child(_pages)
	_build_hub()
	_build_apps()
	_build_top_bar()
	UITheme.apply_tree(_desk)
	set_process(false)
	set_process_input(false)


## Soft gradient just above black with a faint grid, like a game-window card.
func _draw_backdrop() -> void:
	var sz := _desk.size
	var bands := 24
	for i in bands:
		var t := float(i) / float(bands - 1)
		var y0 := sz.y * float(i) / float(bands)
		_desk.draw_rect(Rect2(0, y0, sz.x, sz.y / float(bands) + 1.0),
			Color(desk_top.lerp(desk_bottom, t), desk_alpha))
	var grid := Color(accent.r, accent.g, accent.b, 0.03)
	var step := 48.0
	var x := 0.0
	while x < sz.x:
		_desk.draw_line(Vector2(x, 0), Vector2(x, sz.y), grid, 1.0)
		x += step
	var y := 0.0
	while y < sz.y:
		_desk.draw_line(Vector2(0, y), Vector2(sz.x, y), grid, 1.0)
		y += step


func _build_hub() -> void:
	var margin := _edge_margin(TOP_BAR_H + EDGE)
	margin.name = "Hub"
	_desk.add_child(margin)
	_hub = margin
	var row := HBoxContainer.new()
	row.name = "Tiles"
	row.add_theme_constant_override("separation", 28)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(row)
	for app: Dictionary in _app_list():
		var id := StringName(app["id"])
		var button := HubTile.new()
		button.name = "Tile_" + String(id)
		button.caption = String(app.get("label", id)).to_upper()
		button.hint = String(app.get("hint", ""))
		button.glyph = StringName(app.get("glyph", &""))
		button.picture = _picture(String(app.get("picture", "")))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.size_flags_vertical = Control.SIZE_EXPAND_FILL
		button.size_flags_stretch_ratio = float(app.get("ratio", 1.0))
		button.pressed.connect(_tile_pressed.bind(id))
		row.add_child(button)
		_tiles[id] = button
	# Narrower tiles line their plate and name up with a full one.
	var full: HubTile = null
	for id: StringName in _tiles:
		if (_tiles[id] as HubTile).size_flags_stretch_ratio >= 1.0:
			full = _tiles[id]
			break
	for id: StringName in _tiles:
		var tile := _tiles[id] as HubTile
		if tile.size_flags_stretch_ratio < 1.0 and full != null:
			tile.span_ref = full


func _tile_pressed(id: StringName) -> void:
	var button := _tiles.get(id, null) as HubTile
	if button != null and button.locked:
		_on_locked_tile_pressed(id)
		return
	if not _on_tile_pressed(id):
		open_app(id)


## A press on a shut tile: it shakes, flashes its reason and buzzes.
func _on_locked_tile_pressed(id: StringName) -> void:
	var button := _tiles.get(id, null) as HubTile
	if button != null:
		button.deny()


## Re-reads [method _tile_lock_reason] for every tile. [param animate] plays
## the unlock juice on tiles that open while the hub is on screen. A page
## whose tile shuts goes back to the hub.
func refresh_tile_locks(animate: bool = false) -> void:
	for id: StringName in _tiles:
		var button := _tiles[id] as HubTile
		var reason := _tile_lock_reason(id)
		var shut := not reason.is_empty()
		button.lock_reason = reason
		if button.locked and not shut and animate and is_open and _hub.visible:
			button.play_unlock()
		elif button.locked != shut:
			button.locked = shut
		else:
			button.queue_redraw()
		if shut and _current_app == id:
			_close_app(id)


func _picture(file: String) -> Texture2D:
	if file.is_empty():
		return null
	# A map with its own tile shots ([PlannerWorld]) shows those.
	var path: String = PlannerWorld.picture(PICTURE_PATH % file)
	if not ResourceLoader.exists(path):
		path = PICTURE_PATH % file
	if not _pictures.has(path):
		_pictures[path] = load(path) as Texture2D if ResourceLoader.exists(path) else null
	return _pictures[path]


## Full-rect margin that leaves room for the top bar and the screen edges.
func _edge_margin(top: float) -> MarginContainer:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", int(EDGE))
	margin.add_theme_constant_override("margin_right", int(EDGE))
	margin.add_theme_constant_override("margin_top", int(top))
	margin.add_theme_constant_override("margin_bottom", int(EDGE))
	return margin


func _build_top_bar() -> void:
	var bar := PanelContainer.new()
	bar.name = "TopBar"
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	bar.offset_bottom = TOP_BAR_H
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := UITheme.flat(Color(0.015, 0.015, 0.015, 0.88), UITheme.BORDER_LIT, 0, int(EDGE))
	style.border_width_bottom = 1
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	bar.add_theme_stylebox_override("panel", style)
	_desk.add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 22)
	bar.add_child(row)

	_back_button = _button("<  BACK", UITheme.FONT_MD)
	_back_button.name = "BackButton"
	_back_button.custom_minimum_size = Vector2(124, 46)
	_back_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_back_button.tooltip_text = "Back (Esc)"
	_back_button.set_meta(PadNav.LAST_META, true)
	_back_button.visible = false
	_back_button.pressed.connect(_go_back)
	row.add_child(_back_button)

	var titles := VBoxContainer.new()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.alignment = BoxContainer.ALIGNMENT_CENTER
	titles.add_theme_constant_override("separation", 0)
	row.add_child(titles)
	_top_title = _label(hub_title, UITheme.FONT_XL, UITheme.TEXT, true)
	_top_title.name = "PageTitle"
	titles.add_child(_top_title)
	_top_hint = _label(os_tagline, UITheme.FONT_SM, UITheme.TEXT_MUTED)
	titles.add_child(_top_hint)

	_build_top_stats(row)

	var x := Button.new()
	x.name = "CloseButton"
	x.focus_mode = Control.FOCUS_NONE
	UITheme.style_close_button(x)
	x.custom_minimum_size = Vector2(46, 46)
	x.add_theme_constant_override("icon_max_width", 16)
	x.tooltip_text = "Close"
	x.pressed.connect(close)
	row.add_child(x)


## Caption over a big value in the top bar. Returns the column to fill.
func _stat_block(row: Control, caption: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 0)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(box)
	box.add_child(_label(caption, UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
	return box


func _bar_divider() -> Control:
	var line := ColorRect.new()
	line.color = UITheme.BORDER
	line.custom_minimum_size = Vector2(1, 46)
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


func _build_apps() -> void:
	var rows: Array[Dictionary] = []
	rows.append_array(_app_list())
	rows.append_array(_extra_pages())
	for app: Dictionary in rows:
		var id := StringName(app["id"])
		var body := _build_app_body(id)
		if body == null:
			continue
		var page: Control
		if _is_immersive(id):
			page = body
			page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		else:
			page = _edge_margin(TOP_BAR_H + EDGE)
			var card := PanelContainer.new()
			card.mouse_filter = Control.MOUSE_FILTER_STOP
			card.add_theme_stylebox_override("panel", _page_card_style())
			card.add_child(body)
			page.add_child(card)
		page.name = "App_" + String(id)
		page.visible = false
		_pages.add_child(page)
		_apps[id] = page


func _app_row(id: StringName) -> Dictionary:
	for app: Dictionary in _app_list():
		if StringName(app["id"]) == id:
			return app
	for app: Dictionary in _extra_pages():
		if StringName(app["id"]) == id:
			return app
	return {}


# --------------------------------------------------------------------------
# Styles and layout helpers
# --------------------------------------------------------------------------

## The full-screen card a non-immersive page sits on: the game-window card
## with white corner brackets.
func _page_card_style() -> UIFrameBox:
	var card := UITheme.window_style(false)
	card.set_content_margin_all(18)
	card.bracket_color = UITheme.BRACKET
	card.bracket_length = 16.0
	card.bracket_width = 2.0
	card.bracket_offset = 3.0
	return card


## Half-see-through panel over a full-screen view, with corner brackets.
func _overlay_style() -> UIFrameBox:
	var sb := UIFrameBox.new()
	sb.top_color = Color(0.03, 0.03, 0.03, 0.72)
	sb.bottom_color = Color(0.01, 0.01, 0.01, 0.80)
	sb.border_color = Color(1, 1, 1, 0.22)
	sb.border_width = 1
	sb.bracket_color = UITheme.BRACKET
	sb.bracket_length = 16.0
	sb.bracket_width = 2.0
	sb.bracket_offset = 3.0
	sb.set_content_margin_all(16)
	return sb


## The see-through column on the right of a full-screen page. Returns the
## box to fill.
func _side_panel(page: Control) -> VBoxContainer:
	var margin := _edge_margin(TOP_BAR_H + EDGE * 0.6)
	page.add_child(margin)
	var panel := PanelContainer.new()
	panel.name = "SidePanel"
	panel.custom_minimum_size = Vector2(SIDE_W, 0)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_END
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", _overlay_style())
	margin.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	return box


## The ABOUT THIS SETTING column of a settings-style page (Settings, HOST
## SESSION) in its [method _side_panel]: caption, line, the setting's name,
## what it does and a warning line under it (hidden while empty). Returns
## {title, text, note} Labels for [method _about], kept in [member _about_box].
func _about_panel(page: Control, title: String, text: String) -> Dictionary:
	var side := _side_panel(page)
	side.name = "About"
	side.add_theme_constant_override("separation", 14)
	side.add_child(_label("ABOUT THIS SETTING", UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
	side.add_child(_hline())
	var title_l := _label(title.to_upper(), UITheme.FONT_XL, UITheme.TEXT, true)
	title_l.name = "AboutTitle"
	title_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	side.add_child(title_l)
	var text_l := _label(text, UITheme.FONT_MD, UITheme.TEXT_DIM, false, true)
	text_l.name = "AboutText"
	side.add_child(text_l)
	var note_l := _label("", UITheme.FONT_MD, UITheme.WARN, false, true)
	note_l.name = "AboutNote"
	note_l.visible = false
	side.add_child(note_l)
	_about_box = {"title": title_l, "text": text_l, "note": note_l}
	return _about_box


## Fills an [method _about_panel]; the name pops when it changes.
func _about(about: Dictionary, title: String, text: String, note: String = "") -> void:
	var title_l := about.get("title") as Label
	if title_l == null:
		return
	(about["text"] as Label).text = text
	var note_l := about["note"] as Label
	note_l.text = note
	note_l.visible = note != ""
	if title_l.text != title.to_upper():
		title_l.text = title.to_upper()
		Juicy.punch(title_l, 1.06, 0.2)


## What the ABOUT panel says about the hovered setting.
func setting_about() -> String:
	var text := _about_box.get("text") as Label
	return text.text if text != null else ""


## The ABOUT panel's warning line ("" when hidden).
func setting_note() -> String:
	var note := _about_box.get("note") as Label
	return note.text if note != null and note.visible else ""


## The see-through panel that fills the rest of a full-screen page, left of
## its [method _side_panel]. Returns the box to fill.
func _main_panel(page: Control) -> VBoxContainer:
	var margin := _edge_margin(TOP_BAR_H + EDGE * 0.6)
	margin.add_theme_constant_override("margin_right", int(SIDE_W + EDGE * 1.6))
	page.add_child(margin)
	var panel := PanelContainer.new()
	panel.name = "MainPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", _overlay_style())
	margin.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	return box


## A see-through panel [param width] wide, centred on a full-screen page.
## Returns the box to fill.
func _center_panel(page: Control, width: float) -> VBoxContainer:
	var margin := _edge_margin(TOP_BAR_H + EDGE)
	page.add_child(margin)
	var panel := PanelContainer.new()
	panel.name = "CenterPanel"
	panel.custom_minimum_size = Vector2(width, 0)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := _overlay_style()
	style.set_content_margin_all(26)
	panel.add_theme_stylebox_override("panel", style)
	margin.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	panel.add_child(box)
	return box


## A picture filling the page behind its panels, darkened so text reads.
## Returns it so the page can swap the texture.
func _page_backdrop(page: Control, texture: Texture2D = null) -> TextureRect:
	var pic := TextureRect.new()
	pic.name = "Backdrop"
	pic.texture = texture
	pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	pic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	pic.modulate = Color(0.5, 0.5, 0.5)
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(pic)
	var shade := ColorRect.new()
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0, 0, 0, 0.35)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(shade)
	return pic


## Small outlined hint in the bottom-left corner of a full-screen view.
## Mouse keys under a 3D view as keycaps ([method InputHints.key_line]).
func _view_hint(page: Control, text: String) -> void:
	var hint := InputHints.key_line(text, UITheme.FONT_SM, UITheme.TEXT_DIM)
	hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hint.offset_left = EDGE
	hint.offset_right = EDGE + 720.0
	hint.offset_top = -EDGE - 18.0
	hint.offset_bottom = -EDGE
	page.add_child(hint)


## Card in a panel list. The picked one is lit with corner brackets.
func _list_card_style(picked: bool, edge: Color = UITheme.BORDER) -> UIFrameBox:
	var sb := UIFrameBox.new()
	var fill := Color(0.15, 0.15, 0.15, 0.92) if picked else Color(0.07, 0.07, 0.07, 0.82)
	sb.top_color = fill
	sb.bottom_color = fill.darkened(0.25)
	sb.border_color = UITheme.ACCENT if picked else edge
	sb.border_width = 1
	if picked:
		sb.bracket_color = UITheme.BRACKET
		sb.bracket_length = 12.0
		sb.bracket_width = 2.0
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


## Row of equal-width tab buttons; the open one is lit. [param tabs] rows are
## [id, label] or [id, label, icon].
func _tab_row(tabs: Array, on_pick: Callable, into: Dictionary, prefix: String = "") -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	# LB / RB step through it on a controller ([PadNav]).
	row.set_meta(PadNav.TABS_META, true)
	for tab: Array in tabs:
		var id := StringName(tab[0])
		var b := _button(String(tab[1]), UITheme.FONT_SM)
		if not prefix.is_empty():
			b.name = prefix + String(id)
		if tab.size() > 2 and tab[2] is Texture2D:
			b.icon = tab[2]
			b.expand_icon = false
			b.add_theme_constant_override("icon_max_width", 20)
			b.add_theme_constant_override("h_separation", 10)
		b.toggle_mode = true
		b.custom_minimum_size = Vector2(0, 34)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(on_pick.bind(id))
		row.add_child(b)
		into[id] = b
	return row


func _light_tabs(buttons: Dictionary, open: StringName) -> void:
	for tab: StringName in buttons:
		var b := buttons[tab] as Button
		b.set_pressed_no_signal(tab == open)
		b.add_theme_color_override("font_color", UITheme.ACCENT_BRIGHT if tab == open else UITheme.TEXT_DIM)


## Small caption over a value.
func _stat_pair(caption: String, value: String, color: Color) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", -2)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_label(caption, UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
	box.add_child(_label(value, UITheme.FONT_LG, color, true))
	return box


func _label(text: String, size: int, color: Color, title: bool = false, wrap: bool = false) -> Label:
	var l := UITheme.make_label(text, size, color, title)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _button(text: String, size: int, primary: bool = false, tint: Color = Color(0, 0, 0, 0)) -> Button:
	var b := JuicyButton.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 32)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", UITheme.font_title())
	b.add_theme_font_size_override("font_size", size)
	# Game-window buttons: the one action a panel is about is the light filled
	# primary; everything else is the dark outlined box. [param tint] marks a
	# call to action too (it no longer colours the button).
	if primary or tint.a > 0.01:
		UITheme.apply_primary_button(b)
	else:
		b.add_theme_stylebox_override("normal", UITheme.button_box(UITheme.PANEL_LIGHT, UITheme.BORDER))
		b.add_theme_stylebox_override("hover", UITheme.button_box(UITheme.PANEL_HOVER, UITheme.ACCENT))
		b.add_theme_stylebox_override("pressed", UITheme.button_box(UITheme.ACCENT_DIM, UITheme.ACCENT))
		b.add_theme_stylebox_override("hover_pressed", UITheme.button_box(UITheme.ACCENT_DIM, UITheme.ACCENT))
		b.add_theme_stylebox_override("disabled", UITheme.button_box(UITheme.DISABLED_FILL, UITheme.DISABLED_BORDER))
		b.add_theme_color_override("font_color", UITheme.TEXT)
		b.add_theme_color_override("font_hover_color", UITheme.ACCENT_BRIGHT)
		b.add_theme_color_override("font_pressed_color", UITheme.ACCENT_BRIGHT)
		b.add_theme_color_override("font_hover_pressed_color", UITheme.ACCENT_BRIGHT)
		b.add_theme_color_override("font_disabled_color", UITheme.TEXT_MUTED)
	b.add_theme_stylebox_override("focus", UITheme.empty())
	return b


func _hline() -> Control:
	var line := ColorRect.new()
	line.color = UITheme.BORDER
	line.custom_minimum_size = Vector2(0, 1)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


## Text field in the game-window look.
func _line_edit(placeholder: String) -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.custom_minimum_size = Vector2(0, 40)
	edit.add_theme_font_override("font", UITheme.font_body())
	edit.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	edit.add_theme_stylebox_override("normal", UITheme.flat(Color(0.02, 0.02, 0.02, 0.9), UITheme.BORDER_LIT, 1, 10))
	edit.add_theme_stylebox_override("focus", UITheme.flat(Color(0.02, 0.02, 0.02, 0.9), UITheme.ACCENT, 1, 10))
	return edit


# --------------------------------------------------------------------------
# Confirm card
# --------------------------------------------------------------------------

## A card centred over the dimmed desk (hidden; [method _show_confirm_card]
## unfolds it): the game-window frame with white corner brackets,
## [param width] wide at least, focus kept inside on a pad. A click on the
## dim calls [param on_dim]. Returns {dim, card, box}; fill the box.
func _modal_card(node_name: String, width: float, on_dim: Callable) -> Dictionary:
	var dim := ColorRect.new()
	dim.name = node_name
	dim.color = Color(0, 0, 0, 0.62)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.visible = false
	dim.set_meta(PadNav.MODAL_META, true)
	dim.set_meta(PadNav.SKIP_META, true)
	dim.gui_input.connect(func(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			on_dim.call())
	_desk.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.add_child(center)
	var card := PanelContainer.new()
	card.name = "Card"
	card.custom_minimum_size = Vector2(width, 0)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	var frame := UITheme.window_style(true)
	frame.set_content_margin_all(20)
	frame.bracket_color = UITheme.BRACKET
	frame.bracket_length = 14.0
	frame.bracket_offset = 3.0
	card.add_theme_stylebox_override("panel", frame)
	center.add_child(card)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	card.add_child(box)
	return {"dim": dim, "card": card, "box": box}


## The confirm card: centred over the dimmed desk, a bracketed card with the
## title, a wrapped body and the buttons on the right (the cancel one, then
## the primary OK). A click on the dim presses cancel. Built hidden;
## [method _show_confirm_card] unfolds it. Returns {dim, title, picture, body,
## cancel, ok}; the picture (between the title and the body) stays hidden
## until [method ask] gets one.
func _build_confirm_card(on_ok: Callable, on_cancel: Callable) -> Dictionary:
	var modal := _modal_card("Confirm", 460.0, on_cancel)  # NO_TRANSLATE
	var dim := modal["dim"] as Control
	var box := modal["box"] as VBoxContainer
	var title := _label("", UITheme.FONT_LG, UITheme.TEXT, true)
	title.name = "Title"
	box.add_child(title)
	var picture := TextureRect.new()
	picture.name = "Picture"
	picture.custom_minimum_size = Vector2(420, 236)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.visible = false
	box.add_child(picture)
	var body := _label("", UITheme.FONT_MD, UITheme.TEXT_DIM, false, true)
	body.name = "Body"
	body.custom_minimum_size = Vector2(420, 0)
	box.add_child(body)
	# An optional tick box under the body ([method ask_check]), with one muted
	# line under it; hidden until a caller asks for it.
	var check_box := VBoxContainer.new()
	check_box.name = "CheckRow"
	check_box.add_theme_constant_override("separation", 2)
	check_box.visible = false
	box.add_child(check_box)
	var check := CheckBox.new()
	check.name = "Check"
	check.focus_mode = Control.FOCUS_NONE
	check_box.add_child(check)
	var check_note := _label("", UITheme.FONT_SM, UITheme.TEXT_MUTED, false, true)
	check_note.name = "CheckNote"
	check_note.custom_minimum_size = Vector2(420, 0)
	check_box.add_child(check_note)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var cancel := _button("CANCEL", UITheme.FONT_SM)
	cancel.name = "Cancel"
	cancel.custom_minimum_size = Vector2(130, 40)
	cancel.pressed.connect(on_cancel)
	row.add_child(cancel)
	var ok := _button("OK", UITheme.FONT_SM, true)
	ok.name = "Ok"
	ok.custom_minimum_size = Vector2(130, 40)
	ok.pressed.connect(on_ok)
	row.add_child(ok)
	UITheme.apply_tree(dim)
	return {"dim": dim, "title": title, "picture": picture, "body": body, "cancel": cancel, "ok": ok,
		"check_row": check_box, "check": check, "check_note": check_note}


func _show_confirm_card(dim: Control) -> void:
	dim.visible = true
	var card := dim.find_child("Card", true, false) as Control
	if card != null:
		Juicy.unfold_in(card)
	Sfx.play_ui(&"ui_open", -14.0)


## Asks on the confirm card. [param on_ok] / [param on_cancel] run once it
## has closed; an empty [param body] leaves just the title, an empty
## [param cancel] just the OK button (a notice), and [param picture] shows
## above the body.
func ask(title: String, body: String, ok: String, on_ok: Callable,
		cancel: String = "CANCEL", on_cancel: Callable = Callable(), picture: Texture2D = null) -> void:
	if _ask.is_empty():
		_ask = _build_confirm_card(_answer.bind(true), _answer.bind(false))
	(_ask["title"] as Label).text = title
	(_ask["body"] as Label).text = body
	(_ask["body"] as Label).visible = body != ""
	(_ask["picture"] as TextureRect).texture = picture
	(_ask["picture"] as TextureRect).visible = picture != null
	(_ask["ok"] as Button).text = ok
	(_ask["cancel"] as Button).text = cancel
	(_ask["cancel"] as Button).visible = cancel != ""
	(_ask["check_row"] as Control).visible = false
	(_ask["check"] as CheckBox).set_pressed_no_signal(false)
	_ask_ok = on_ok
	_ask_cancel = on_cancel
	_show_confirm_card(_ask["dim"])


## Adds a tick box under the body of the card [method ask] just put up,
## unticked, with [param note] (one short line, "" for none) under it. Read it
## with [method ask_checked] from the OK callable.
func ask_check(text: String, note: String = "") -> void:
	if _ask.is_empty():
		return
	(_ask["check"] as CheckBox).text = text
	(_ask["check"] as CheckBox).set_pressed_no_signal(false)
	(_ask["check_note"] as Label).text = note
	(_ask["check_note"] as Label).visible = note != ""
	(_ask["check_row"] as Control).visible = true


## The [method ask_check] box is showing and ticked.
func ask_checked() -> bool:
	return not _ask.is_empty() and (_ask["check_row"] as Control).visible and (_ask["check"] as CheckBox).button_pressed


func asking() -> bool:
	return not _ask.is_empty() and (_ask["dim"] as Control).visible


## Controller B: the confirm card answers no (a notice: OK).
func pad_back() -> bool:
	if not asking():
		return false
	_answer(not (_ask["cancel"] as Button).visible)
	return true


## The card's buttons, by name ("Ok" / "Cancel", or "Check" for the
## [method ask_check] box), for tests and captures.
func ask_button(which: String) -> Button:
	return null if _ask.is_empty() else _ask.get(which.to_lower()) as Button


func _answer(ok: bool) -> void:
	var action := _ask_ok if ok else _ask_cancel
	_ask_ok = Callable()
	_ask_cancel = Callable()
	if not _ask.is_empty():
		(_ask["dim"] as Control).visible = false
	if action.is_valid():
		action.call()


# --------------------------------------------------------------------------
# Hub and pages
# --------------------------------------------------------------------------

## Opens a page full screen in place of the hub.
func open_app(id: StringName) -> void:
	var page := _apps.get(id, null) as Control
	if page == null or _current_app == id:
		return
	if _current_app != &"":
		_hide_page(_current_app)
	_current_app = id
	Sfx.play_ui(&"ui_open", -14.0)
	_hub.visible = false
	page.visible = true
	Juicy.unfold_in(page)
	_refresh_top_bar()
	_on_app_shown(id)


func _hide_page(id: StringName) -> void:
	var page := _apps.get(id, null) as Control
	if page == null:
		return
	if page.visible:
		page.visible = false
		Juicy.reset(page)
		page.modulate.a = 1.0
	_on_app_hidden(id)


## Back to the hub (or, with no hub, closes the window).
func _close_app(id: StringName) -> void:
	if _current_app != id or id == &"":
		return
	if direct_page != &"":
		close()
		return
	_hide_page(id)
	_current_app = &""
	Sfx.play_ui(&"ui_close", -14.0)
	_show_hub(true)


func _go_back() -> void:
	if _current_app == &"" or direct_page != &"":
		close()
		return
	_close_app(_current_app)


func app_open(id: StringName) -> bool:
	var page := _apps.get(id, null) as Control
	return page != null and _current_app == id and page.visible


func current_app() -> StringName:
	return _current_app


func tile(id: StringName) -> Control:
	return _tiles.get(id, null) as Control


## Shows the tiles; [param animate] unfolds them one after another.
func _show_hub(animate: bool) -> void:
	_hub.visible = true
	_refresh_top_bar()
	if not animate:
		return
	if _intro_tween != null and _intro_tween.is_valid():
		_intro_tween.kill()
	_intro_tween = create_tween()
	for id: StringName in _tiles:
		var card := _tiles[id] as Control
		card.modulate.a = 0.0
		_intro_tween.tween_callback(Juicy.unfold_in.bind(card))
		_intro_tween.tween_interval(0.06)


func _refresh_top_bar() -> void:
	if _top_title == null:
		return
	var app := _app_row(_current_app)
	_back_button.visible = _current_app != &"" or direct_page != &""
	_top_title.text = hub_title if app.is_empty() else String(app.get("label", ""))
	_top_hint.text = os_tagline if app.is_empty() else String(app.get("hint", ""))
	_refresh_top_stats()


# --------------------------------------------------------------------------
# Open / close
# --------------------------------------------------------------------------

## Full screen: the card fades in and the tiles unfold one by one.
func play_open_animation() -> void:
	_panel.visible = true
	_panel.scale = Vector2.ONE
	_panel.rotation = 0.0
	if not Juicy.enabled():
		_panel.modulate.a = 1.0
		return
	_panel.modulate.a = 0.0
	create_tween().tween_property(_panel, ^"modulate:a", 1.0, 0.14)


func _on_before_open() -> void:
	if not _ask.is_empty():
		(_ask["dim"] as Control).visible = false
	for id: StringName in _apps:
		_hide_page(id)
	_current_app = &""
	refresh_tile_locks()
	if direct_page != &"":
		_hub.visible = false
		var page := _apps.get(direct_page, null) as Control
		if page != null:
			_current_app = direct_page
			page.visible = true
			_refresh_top_bar()
			_on_app_shown(direct_page)
	else:
		_show_hub(true)
	set_process(true)
	set_process_input(true)


func _on_before_close() -> void:
	set_process(false)
	set_process_input(false)
	if _intro_tween != null and _intro_tween.is_valid():
		_intro_tween.kill()
	for id: StringName in _apps:
		_on_app_hidden(id)
	UIManager.hide_item_tip()


func _process(delta: float) -> void:
	if not is_open:
		return
	_pulse += delta
	_clock_left -= delta
	if _clock_left <= 0.0:
		_clock_left = 0.5
		_refresh_top_bar()


## Esc on a page steps back to the hub. True when the event was used.
func _handle_back(event: InputEvent) -> bool:
	if direct_page != &"" or _current_app == &"" or not _can_go_back():
		return false
	if not event.is_action_pressed(&"ui_pause"):
		return false
	_go_back()
	get_viewport().set_input_as_handled()
	return true


func _input(event: InputEvent) -> void:
	if not is_open:
		return
	_handle_back(event)
