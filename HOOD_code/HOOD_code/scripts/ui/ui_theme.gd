class_name UITheme
extends RefCounted

## Builds the whole UI theme in code. One file controls every colour, border,
## corner and font size in the game windows, so restyling is a single-file job.
##
## Monochrome survival-horror look: black, grey and white only. Panels sit just
## above black on a soft gradient, every corner is sharp, window cards wear a
## thin white outline, and the selected item gets white corner brackets.
## Status colours (good / warn / error / money) stay for meaning only.
##
## NPC dialogue keeps [UIThemeClassic]; the phone, ATM
## and title-screen dock keep [UIThemeLegacy].

const BG          := Color("070707")
const PANEL       := Color("121212")
const PANEL_LIGHT := Color("1c1c1c")
const PANEL_HOVER := Color("292929")
const BORDER      := Color("3a3a3a")
const BORDER_LIT  := Color("5e5e5e")
const TEXT        := Color("ececec")
const TEXT_DIM    := Color("a2a2a2")
const TEXT_MUTED  := Color("666666")
const GOOD        := Color("6fbf73")
const WARN        := Color("e6b440")
const ERROR       := Color("d1584f")
const MONEY       := Color("7fd18a")
const SLOT_EMPTY  := Color("0b0b0b")
const DISABLED_FILL   := Color("101010")
const DISABLED_BORDER := Color("242424")
const TOOLTIP_BG  := Color("0a0a0a")
## Dark type for text sitting on a light fill.
const ACCENT_INK  := Color("0e0e0e")
## Item widgets keep a solid outline; only the fill is see-through.
const ITEM_FILL_ALPHA := 0.6

## Hover / press / selection highlight. White here; the player colour setting
## only drives [UIThemeClassic].
const ACCENT        := Color("f2f2f2")
const ACCENT_DIM    := Color("4a4a4a")
const ACCENT_BRIGHT := Color("ffffff")

## Window cards: a gradient just above black and a thin white outline.
const WINDOW_TOP    := Color("171717")
const WINDOW_BOTTOM := Color("0c0c0c")
const WINDOW_EDGE   := Color("e6e6e6")
## OS-style title bar behind each game window's title row.
const TITLE_BAR_TOP    := Color("3b3b3b")
const TITLE_BAR_BOTTOM := Color("242424")
const TITLE_BAR_LINE   := Color("6a6a6a")
## Space above and below the title inside the bar.
const TITLE_BAR_PAD := 6
## Spacer under the bar when no separator follows the title row.
const TITLE_BAR_GAP := 2
## Corner brackets on the selected item slot and the HUD quickslots.
const BRACKET       := Color("ffffff")
const BRACKET_DIM   := Color("707070")

const FONT_SM := 12
const FONT_MD := 15
const FONT_LG := 20
const FONT_XL := 30
## Window header titles.
const FONT_TITLE := 18

## Every corner is sharp. Kept as constants so call sites read the same.
const RADIUS := 0
const RADIUS_WINDOW := 0
## Inner padding every window uses between its border and its content.
const PAD_X := 16
const PAD_Y := 14
const CLOSE_SIZE := Vector2(28, 28)
## Shared button padding, so every themed button is the same height.
const BUTTON_PAD_X := 12
const BUTTON_PAD_Y := 7
## Largest icon an item row button draws; keeps icons inside the padding.
const ITEM_ICON := 28

const FONT_BODY_PATH := "res://fonts/ari-w9500.ttf"
const FONT_TITLE_PATH := "res://fonts/ari-w9500-bold.ttf"

## Set on a node whose subtree keeps the legacy look.
const LEGACY_META := &"_ui_legacy"
## Set on a node whose subtree keeps the classic charcoal look.
const CLASSIC_META := &"_ui_classic"

## Colours baked into older scenes, mapped onto the current palette.
const _OLD_ACCENT := Color("e0a33e")
const _OLD_TEXT_DIM := Color("8a91a0")
const _OLD_TEXT_MUTED := Color("5f6674")
const _RETINT_COLORS: Array[StringName] = [
	&"font_color", &"font_hover_color", &"font_pressed_color",
	&"font_hover_pressed_color", &"font_focus_color", &"font_selected_color",
	&"font_outline_color", &"default_color", &"caret_color", &"selection_color",
	&"icon_normal_color", &"icon_hover_color", &"icon_pressed_color",
	&"icon_hover_pressed_color", &"icon_focus_color",
]

static var _cached: Theme
static var _font_body: Font
static var _font_title: Font
static var _icons: Dictionary = {}


static func get_theme() -> Theme:
	if _cached == null:
		_cached = build()
	return _cached


## Regular/medium face for body copy, buttons, HUD readouts.
static func font_body() -> Font:
	if _font_body == null:
		_font_body = load(FONT_BODY_PATH) as Font
	return _font_body


## Bold face for window titles, names and section headers.
static func font_title() -> Font:
	if _font_title == null:
		_font_title = load(FONT_TITLE_PATH) as Font
	return _font_title


static func icon(key: StringName) -> Texture2D:
	if _icons.is_empty():
		_paint_icons()
	return _icons.get(key) as Texture2D


static func _same_rgb(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.004 and absf(a.g - b.g) < 0.004 and absf(a.b - b.b) < 0.004


static func _keeps_own_look(node: Node) -> bool:
	return node.has_meta(LEGACY_META) or node.has_meta(CLASSIC_META)


# --------------------------------------------------------------------------
# Tree helpers
# --------------------------------------------------------------------------

static func apply_label(label: Label, title: bool = false) -> void:
	if label == null:
		return
	if title:
		label.theme_type_variation = &"Title"
		label.add_theme_font_override("font", font_title())
	else:
		label.add_theme_font_override("font", font_body())


static func apply_label3d(label: Label3D, title: bool = false) -> void:
	if label == null:
		return
	label.font = font_title() if title else font_body()


static func apply_control_font(control: Control) -> void:
	if control == null:
		return
	control.add_theme_font_override("font", font_body())


## Walks a UI tree: stamps ARI W9500 on every text control and maps colours
## baked into older scenes onto the current palette.
static func apply_tree(root: Node) -> void:
	if root == null or _keeps_own_look(root):
		return
	_apply_node(root)
	for child: Node in root.get_children():
		apply_tree(child)


static func _apply_node(node: Node) -> void:
	if node is Control:
		_remap_old_colors(node as Control, _is_heading(node))
	if node is Label:
		apply_label(node as Label, _is_title_node(node))
	elif node is Label3D:
		apply_label3d(node as Label3D, _is_title_node(node) or node.name == "NameTag")
	elif node is Button or node is LineEdit or node is ProgressBar or node is TabBar:
		apply_control_font(node as Control)
	elif node is RichTextLabel:
		var rtl := node as RichTextLabel
		rtl.add_theme_font_override("normal_font", font_body())
		rtl.add_theme_font_override("bold_font", font_title())


static func _remap_old_colors(control: Control, heading: bool) -> void:
	for key: StringName in _RETINT_COLORS:
		if not control.has_theme_color_override(key):
			continue
		var c := control.get_theme_color(key)
		var mapped := c
		if _same_rgb(c, _OLD_ACCENT):
			mapped = TEXT if heading and key == &"font_color" else ACCENT
		elif _same_rgb(c, _OLD_TEXT_DIM):
			mapped = TEXT_DIM
		elif _same_rgb(c, _OLD_TEXT_MUTED):
			mapped = TEXT_MUTED
		if mapped != c:
			control.add_theme_color_override(key, Color(mapped, c.a))


## Window and section headings: bold, bright text rather than accent.
static func _is_heading(node: Node) -> bool:
	if not (node is Label):
		return false
	var n := String(node.name)
	return n.ends_with("Title") or n == "TitleLabel"


static func _is_title_node(node: Node) -> bool:
	if _is_heading(node):
		return true
	match String(node.name):
		"InfoName", "DetailName", "BillName", "Speaker", "BagLabel", "BoxLabel":
			return true
	return false


## Themes do not cross a SubViewport, so hand the theme to UI drawn inside one.
static func theme_subviewports(root: Node) -> void:
	for node: Node in root.find_children("*", "SubViewport", true, false):
		for child: Node in node.get_children():
			var control := child as Control
			if control != null and control.theme == null:
				control.theme = get_theme()


## Standard chrome for a JuicyWindow: card panel, padding, title and close.
static func style_window_tree(window: Control, panel: Control, card: bool) -> void:
	theme_subviewports(window)
	if card and panel != null and panel != window:
		style_window(panel, panel.get_viewport() == window.get_viewport())
	for node: Node in window.find_children("CloseButton", "Button", true, false):
		style_close_button(node as Button)
	var backdrop := window.get_node_or_null(^"Backdrop") as ColorRect
	if backdrop != null:
		backdrop.color = Color(BG, backdrop.color.a)


## Window card with consistent padding and a normalised header.
static func style_window(panel: Control, shadow: bool = true) -> void:
	if panel == null:
		return
	var card := window_style(shadow)
	if panel is PanelContainer or panel is Panel:
		panel.add_theme_stylebox_override("panel", card)
	var margin := panel.get_node_or_null(^"Margin") as MarginContainer
	if margin != null:
		margin.add_theme_constant_override("margin_left", PAD_X)
		margin.add_theme_constant_override("margin_right", PAD_X)
		margin.add_theme_constant_override("margin_top", PAD_Y)
		margin.add_theme_constant_override("margin_bottom", PAD_Y)
	var header := panel.get_node_or_null(^"Margin/VBox/Header")
	var in_header := header != null
	if header == null:
		header = panel.get_node_or_null(^"Margin/VBox")
	if header == null:
		return
	for child: Node in header.get_children():
		if child is Label and _is_heading(child):
			var title := child as Label
			apply_label(title, true)
			title.add_theme_font_size_override("font_size", FONT_TITLE)
			title.add_theme_color_override("font_color", TEXT)
			title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			if margin != null:
				_add_title_bar(panel, margin, header as Control if in_header else title, card)
			break
		if not in_header:
			break


## Solid title bar behind the window's title row, like an OS window. The
## title sits centred in it; a separator right under the row is hidden
## because the bar's edge already draws that line.
static func _add_title_bar(panel: Control, margin: MarginContainer, row: Control,
		card: UIFrameBox) -> void:
	margin.add_theme_constant_override("margin_top", TITLE_BAR_PAD)
	card.header_top = TITLE_BAR_TOP
	card.header_bottom = TITLE_BAR_BOTTOM
	card.header_line = TITLE_BAR_LINE
	var parent := row.get_parent()
	var next := row.get_index() + 1
	if next < parent.get_child_count() and parent.get_child(next) is HSeparator:
		(parent.get_child(next) as CanvasItem).self_modulate.a = 0.0
	elif parent is BoxContainer and parent.get_node_or_null(^"TitleBarGap") == null:
		# Without a separator the next row would touch the bar's edge.
		var gap := Control.new()
		gap.name = "TitleBarGap"
		gap.custom_minimum_size = Vector2(0, TITLE_BAR_GAP)
		gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(gap)
		parent.move_child(gap, next)
	var refit := func() -> void:
		if not is_instance_valid(row) or not is_instance_valid(panel):
			return
		var bottom := row.position.y + row.size.y + float(TITLE_BAR_PAD)
		var node := row.get_parent() as Control
		while node != null and node != panel:
			bottom += node.position.y
			node = node.get_parent() as Control
		if not is_equal_approx(card.header_height, bottom):
			card.header_height = bottom
			panel.queue_redraw()
	row.item_rect_changed.connect(refit)
	refit.call()


## Square close button with a drawn X that sits inside the button padding.
static func style_close_button(button: Button) -> void:
	if button == null:
		return
	button.text = ""
	button.icon = icon(&"close")
	# The controller never starts on it ([PadNav]).
	button.set_meta(&"pad_last", true)
	button.expand_icon = false
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.custom_minimum_size = CLOSE_SIZE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.add_theme_stylebox_override("normal", flat(PANEL_LIGHT, BORDER, 1, 6))
	button.add_theme_stylebox_override("hover", flat(PANEL_HOVER, ACCENT, 1, 6))
	button.add_theme_stylebox_override("pressed", flat(ACCENT_DIM, ACCENT, 1, 6))
	button.add_theme_stylebox_override("hover_pressed", flat(ACCENT_DIM, ACCENT, 1, 6))
	button.add_theme_color_override("icon_normal_color", TEXT_DIM)
	button.add_theme_color_override("icon_hover_color", TEXT)
	button.add_theme_color_override("icon_pressed_color", TEXT)
	button.add_theme_color_override("icon_hover_pressed_color", TEXT)
	button.add_theme_color_override("icon_focus_color", TEXT_DIM)
	button.add_theme_constant_override("icon_max_width", 12)
	button.tooltip_text = "Close"


# --------------------------------------------------------------------------
# Styleboxes
# --------------------------------------------------------------------------

## Plain box. [param _track] is ignored (the monochrome accent never changes);
## it stays so call sites shared with [UIThemeClassic] read the same.
static func flat(bg: Color, border_color: Color = BORDER, border_width: int = 1,
		margin: int = 8, radius: int = RADIUS, _track: bool = true) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_border_width_all(border_width)
	sb.border_color = border_color
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 6
	sb.anti_aliasing = radius > 0
	sb.content_margin_left = margin
	sb.content_margin_right = margin
	sb.content_margin_top = maxi(margin - 2, 2)
	sb.content_margin_bottom = maxi(margin - 2, 2)
	return sb


## Same as [method flat], but the fill is translucent and the border stays opaque.
static func ghost(bg: Color, border_color: Color = BORDER, border_width: int = 1,
		margin: int = 8, radius: int = RADIUS) -> StyleBoxFlat:
	var fill := bg
	fill.a = ITEM_FILL_ALPHA
	var outline := border_color
	outline.a = 1.0
	return flat(fill, outline, border_width, margin, radius)


## Recessed well: text fields, lists, slots and nested panels.
static func inset(margin: int = 8, border_color: Color = BORDER) -> StyleBoxFlat:
	return flat(SLOT_EMPTY, border_color, 1, margin)


## The card every game window sits on: soft gradient just above black, thin
## white outline, sharp corners.
static func window_style(shadow: bool = true) -> UIFrameBox:
	var sb := UIFrameBox.new()
	sb.top_color = WINDOW_TOP
	sb.bottom_color = WINDOW_BOTTOM
	sb.border_color = WINDOW_EDGE
	sb.border_width = 1
	sb.set_content_margin_all(2)
	if shadow:
		sb.shadow_color = Color(0, 0, 0, 0.55)
		sb.shadow_size = 12
		sb.shadow_offset = Vector2(0, 4)
	return sb


## Item cell. Plain cells get a thin grey outline; pass a [param brackets]
## colour to add L-shaped corners (the selected item, HUD quickslots).
## A transparent [param edge] draws the brackets alone.
static func slot_box(fill: Color, edge: Color = BORDER,
		brackets: Color = Color(0, 0, 0, 0), bracket_length: float = 10.0) -> UIFrameBox:
	var sb := UIFrameBox.new()
	sb.top_color = fill
	sb.bottom_color = fill
	sb.border_color = edge
	sb.border_width = 1
	sb.bracket_color = brackets
	sb.bracket_length = bracket_length
	sb.bracket_width = 2.0
	sb.set_content_margin_all(0)
	return sb


## Hover cards: item tips, map pins, contact details.
static func tooltip_style(margin: int = 10) -> StyleBoxFlat:
	var sb := flat(TOOLTIP_BG, BORDER_LIT, 1, margin)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 6
	return sb


static func empty(margin: int = 0) -> StyleBoxEmpty:
	var sb := StyleBoxEmpty.new()
	sb.content_margin_left = margin
	sb.content_margin_right = margin
	sb.content_margin_top = margin
	sb.content_margin_bottom = margin
	return sb


static func _bar(color: Color, thickness: int) -> StyleBoxFlat:
	var sb := flat(color, color, 0, 0, RADIUS)
	sb.content_margin_left = thickness
	sb.content_margin_right = thickness
	sb.content_margin_top = thickness
	sb.content_margin_bottom = thickness
	return sb


static func _track_box(bg: Color, border_color: Color, border_width: int) -> StyleBoxFlat:
	var sb := flat(bg, border_color, border_width, 0)
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	sb.content_margin_left = 3
	sb.content_margin_right = 3
	return sb


static func _tab(bg: Color, underline: Color, underline_width: int,
		h_margin: int = 14, v_margin: int = 6) -> StyleBoxFlat:
	var sb := flat(bg, underline, 0, h_margin, 0)
	sb.border_width_bottom = underline_width
	sb.content_margin_top = v_margin
	sb.content_margin_bottom = v_margin
	return sb


## Standard button box: same padding everywhere, so buttons line up.
static func button_box(bg: Color, edge: Color) -> StyleBoxFlat:
	var sb := flat(bg, edge, 1, BUTTON_PAD_X)
	sb.content_margin_top = BUTTON_PAD_Y
	sb.content_margin_bottom = BUTTON_PAD_Y
	return sb


# --------------------------------------------------------------------------
# Button presets
# --------------------------------------------------------------------------

## Title-screen style: no chrome, bold outlined type, accent on hover.
static func apply_text_button(button: Button, size: int = FONT_XL) -> void:
	if button == null:
		return
	var clear := empty(2)
	button.add_theme_stylebox_override("normal", clear)
	button.add_theme_stylebox_override("hover", clear)
	button.add_theme_stylebox_override("pressed", clear)
	button.add_theme_stylebox_override("disabled", clear)
	button.add_theme_stylebox_override("focus", clear)
	button.add_theme_font_override("font", font_title())
	button.add_theme_font_size_override("font_size", size)
	button.add_theme_color_override("font_color", TEXT_DIM)
	button.add_theme_color_override("font_hover_color", ACCENT_BRIGHT)
	button.add_theme_color_override("font_pressed_color", ACCENT_BRIGHT)
	button.add_theme_color_override("font_hover_pressed_color", ACCENT_BRIGHT)
	button.add_theme_color_override("font_focus_color", TEXT)
	button.add_theme_color_override("font_disabled_color", TEXT_MUTED)
	button.add_theme_color_override("font_outline_color", Color.BLACK)
	button.add_theme_constant_override("outline_size", 7)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.flat = true


## Recipe / build / shop rows. Item icons are capped so they stay inside
## the row's padding.
static func apply_item_button(button: Button) -> void:
	if button == null:
		return
	button.add_theme_stylebox_override("normal", _item_box(PANEL_LIGHT, BORDER))
	button.add_theme_stylebox_override("hover", _item_box(PANEL_HOVER, ACCENT))
	button.add_theme_stylebox_override("pressed", _item_box(ACCENT_DIM, ACCENT))
	button.add_theme_stylebox_override("hover_pressed", _item_box(ACCENT_DIM, ACCENT))
	button.add_theme_stylebox_override("disabled", _item_box(DISABLED_FILL, DISABLED_BORDER))
	button.add_theme_stylebox_override("focus", empty())
	button.add_theme_constant_override("icon_max_width", ITEM_ICON)
	button.add_theme_constant_override("h_separation", 8)
	apply_control_font(button)


static func _item_box(bg: Color, border_color: Color) -> StyleBoxFlat:
	var sb := flat(bg, border_color, 1, 10)
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


## Light filled button for the one action a panel is about.
static func apply_primary_button(button: Button) -> void:
	if button == null:
		return
	button.add_theme_stylebox_override("normal", button_box(Color("d8d8d8"), Color("d8d8d8")))
	button.add_theme_stylebox_override("hover", button_box(ACCENT_BRIGHT, ACCENT_BRIGHT))
	button.add_theme_stylebox_override("pressed", button_box(ACCENT_DIM, ACCENT))
	button.add_theme_stylebox_override("hover_pressed", button_box(ACCENT_DIM, ACCENT))
	button.add_theme_stylebox_override("disabled", button_box(DISABLED_FILL, DISABLED_BORDER))
	button.add_theme_color_override("font_color", ACCENT_INK)
	button.add_theme_color_override("font_hover_color", ACCENT_INK)
	button.add_theme_color_override("font_focus_color", ACCENT_INK)
	button.add_theme_color_override("font_pressed_color", TEXT)
	button.add_theme_color_override("font_hover_pressed_color", TEXT)
	button.add_theme_color_override("font_disabled_color", TEXT_MUTED)


## Window card on a panel built in code.
static func apply_window_background(panel: Control) -> void:
	style_window(panel)


# --------------------------------------------------------------------------
# Theme
# --------------------------------------------------------------------------

static func build() -> Theme:
	var t := Theme.new()
	_fill(t)
	return t


static func _fill(t: Theme) -> void:
	_paint_icons()
	t.set_block_signals(true)
	t.clear()
	t.default_font = font_body()
	t.default_font_size = FONT_MD
	for cls: String in ["Label", "Button", "OptionButton", "MenuButton", "CheckBox",  # NO_TRANSLATE
			"CheckButton", "LineEdit", "TextEdit", "ProgressBar", "TooltipLabel",
			"TabContainer", "TabBar", "PopupMenu", "ItemList", "Tree"]:
		t.set_font("font", cls, font_body())
	t.set_font("normal_font", "RichTextLabel", font_body())
	t.set_font("bold_font", "RichTextLabel", font_title())
	t.set_type_variation("Title", "Label")
	t.set_font("font", "Title", font_title())
	t.set_color("font_color", "Title", TEXT)

	# ---- Panels -------------------------------------------------------
	t.set_stylebox("panel", "Panel", inset(8))
	t.set_stylebox("panel", "PanelContainer", inset(8))
	t.set_stylebox("panel", "ScrollContainer", empty())

	# ---- Buttons ------------------------------------------------------
	var btn_normal := button_box(PANEL_LIGHT, BORDER)
	var btn_hover := button_box(PANEL_HOVER, ACCENT)
	var btn_pressed := button_box(ACCENT_DIM, ACCENT)
	var btn_disabled := button_box(DISABLED_FILL, DISABLED_BORDER)
	for cls: String in ["Button", "OptionButton", "MenuButton"]:  # NO_TRANSLATE
		t.set_stylebox("normal", cls, btn_normal)
		t.set_stylebox("hover", cls, btn_hover)
		t.set_stylebox("pressed", cls, btn_pressed)
		t.set_stylebox("hover_pressed", cls, btn_pressed)
		t.set_stylebox("disabled", cls, btn_disabled)
		t.set_stylebox("focus", cls, empty())
		t.set_color("font_color", cls, TEXT)
		t.set_color("font_hover_color", cls, Color.WHITE)
		t.set_color("font_pressed_color", cls, Color.WHITE)
		t.set_color("font_hover_pressed_color", cls, Color.WHITE)
		t.set_color("font_focus_color", cls, TEXT)
		t.set_color("font_disabled_color", cls, TEXT_MUTED)
		t.set_font_size("font_size", cls, FONT_MD)
		t.set_constant("h_separation", cls, 8)
	t.set_icon("arrow", "OptionButton", icon(&"arrow"))
	t.set_constant("arrow_margin", "OptionButton", 10)

	for cls: String in ["CheckBox", "CheckButton"]:
		for state: String in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
			t.set_stylebox(state, cls, empty(4))
		t.set_color("font_color", cls, TEXT)
		t.set_color("font_hover_color", cls, Color.WHITE)
		t.set_color("font_pressed_color", cls, TEXT)
		t.set_color("font_hover_pressed_color", cls, Color.WHITE)
		t.set_color("font_focus_color", cls, TEXT)
		t.set_color("font_disabled_color", cls, TEXT_MUTED)
		t.set_constant("h_separation", cls, 8)
	t.set_icon("checked", "CheckBox", icon(&"check_on"))
	t.set_icon("unchecked", "CheckBox", icon(&"check_off"))
	t.set_icon("checked_disabled", "CheckBox", icon(&"check_on_disabled"))
	t.set_icon("unchecked_disabled", "CheckBox", icon(&"check_off_disabled"))
	t.set_icon("radio_checked", "CheckBox", icon(&"radio_on"))
	t.set_icon("radio_unchecked", "CheckBox", icon(&"radio_off"))
	t.set_icon("radio_checked_disabled", "CheckBox", icon(&"radio_on"))
	t.set_icon("radio_unchecked_disabled", "CheckBox", icon(&"radio_off"))
	for key: String in ["checked", "checked_mirrored"]:
		t.set_icon(key, "CheckButton", icon(&"toggle_on"))
		t.set_icon(key + "_disabled", "CheckButton", icon(&"toggle_on_disabled"))
	for key: String in ["unchecked", "unchecked_mirrored"]:
		t.set_icon(key, "CheckButton", icon(&"toggle_off"))
		t.set_icon(key + "_disabled", "CheckButton", icon(&"toggle_off_disabled"))

	# ---- Popups -------------------------------------------------------
	var popup := flat(PANEL, BORDER_LIT, 1, 6)
	popup.shadow_color = Color(0, 0, 0, 0.45)
	popup.shadow_size = 8
	t.set_stylebox("panel", "PopupMenu", popup)
	t.set_stylebox("hover", "PopupMenu", flat(PANEL_HOVER, ACCENT, 1, 6))
	var popup_sep := StyleBoxLine.new()
	popup_sep.color = BORDER
	popup_sep.thickness = 1
	t.set_stylebox("separator", "PopupMenu", popup_sep)
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	t.set_color("font_separator_color", "PopupMenu", TEXT_MUTED)
	t.set_color("font_disabled_color", "PopupMenu", TEXT_MUTED)
	t.set_font_size("font_size", "PopupMenu", FONT_SM)
	t.set_constant("v_separation", "PopupMenu", 6)
	t.set_constant("item_start_padding", "PopupMenu", 8)
	t.set_constant("item_end_padding", "PopupMenu", 8)
	t.set_icon("checked", "PopupMenu", icon(&"check_on"))
	t.set_icon("unchecked", "PopupMenu", icon(&"check_off"))
	t.set_icon("radio_checked", "PopupMenu", icon(&"radio_on"))
	t.set_icon("radio_unchecked", "PopupMenu", icon(&"radio_off"))
	t.set_stylebox("panel", "PopupPanel", popup)

	# ---- Labels -------------------------------------------------------
	t.set_color("font_color", "Label", TEXT)
	t.set_font_size("font_size", "Label", FONT_MD)
	t.set_color("default_color", "RichTextLabel", TEXT)
	t.set_font_size("normal_font_size", "RichTextLabel", FONT_MD)
	t.set_stylebox("normal", "RichTextLabel", empty())

	# ---- Inputs -------------------------------------------------------
	for cls: String in ["LineEdit", "TextEdit"]:
		t.set_stylebox("normal", cls, inset(8))
		t.set_stylebox("focus", cls, flat(Color(0, 0, 0, 0), ACCENT, 1, 8))
		t.set_stylebox("read_only", cls, flat(DISABLED_FILL, DISABLED_BORDER, 1, 8))
		t.set_color("font_color", cls, TEXT)
		t.set_color("font_placeholder_color", cls, TEXT_MUTED)
		t.set_color("font_selected_color", cls, Color.WHITE)
		t.set_color("font_readonly_color", cls, TEXT_DIM)
		t.set_color("caret_color", cls, ACCENT)
		t.set_color("selection_color", cls, Color(ACCENT, 0.25))
		t.set_font_size("font_size", cls, FONT_MD)

	# ---- Sliders ------------------------------------------------------
	for cls: String in ["HSlider", "VSlider"]:  # NO_TRANSLATE
		t.set_stylebox("slider", cls, _track_box(SLOT_EMPTY, BORDER, 1))
		t.set_stylebox("grabber_area", cls, _track_box(TEXT_DIM, TEXT_DIM, 0))
		t.set_stylebox("grabber_area_highlight", cls, _track_box(ACCENT, ACCENT, 0))
		t.set_icon("grabber", cls, icon(&"grabber"))
		t.set_icon("grabber_highlight", cls, icon(&"grabber_hover"))
		t.set_icon("grabber_disabled", cls, icon(&"grabber_disabled"))
		t.set_icon("tick", cls, icon(&"tick"))

	# ---- Progress -----------------------------------------------------
	var progress_bg := flat(SLOT_EMPTY, BORDER, 1, 0)
	var progress_fill := flat(Color("cfcfcf"), Color("cfcfcf"), 0, 0)
	t.set_stylebox("background", "ProgressBar", progress_bg)
	t.set_stylebox("fill", "ProgressBar", progress_fill)
	t.set_color("font_color", "ProgressBar", TEXT)
	t.set_color("font_outline_color", "ProgressBar", Color(0, 0, 0, 0.9))
	t.set_constant("outline_size", "ProgressBar", 3)
	t.set_font_size("font_size", "ProgressBar", FONT_SM)

	# ---- Scrolling ----------------------------------------------------
	for cls: String in ["VScrollBar", "HScrollBar"]:
		var track := _bar(Color(0, 0, 0, 0.35), 3)
		t.set_stylebox("scroll", cls, track)
		t.set_stylebox("scroll_focus", cls, track)
		t.set_stylebox("grabber", cls, _bar(BORDER_LIT, 3))
		t.set_stylebox("grabber_highlight", cls, _bar(TEXT_DIM, 3))
		t.set_stylebox("grabber_pressed", cls, _bar(ACCENT, 3))

	# ---- Tabs ---------------------------------------------------------
	var tab_selected := _tab(PANEL_LIGHT, ACCENT, 2)
	var tab_unselected := _tab(SLOT_EMPTY, BORDER, 0)
	var tab_hovered := _tab(PANEL_HOVER, BORDER_LIT, 2)
	var tab_disabled := _tab(DISABLED_FILL, BORDER, 0)
	for cls: String in ["TabContainer", "TabBar"]:
		t.set_stylebox("tab_selected", cls, tab_selected)
		t.set_stylebox("tab_unselected", cls, tab_unselected)
		t.set_stylebox("tab_hovered", cls, tab_hovered)
		t.set_stylebox("tab_disabled", cls, tab_disabled)
		t.set_stylebox("tab_focus", cls, empty())
		t.set_color("font_selected_color", cls, Color.WHITE)
		t.set_color("font_unselected_color", cls, TEXT_DIM)
		t.set_color("font_hovered_color", cls, TEXT)
		t.set_color("font_disabled_color", cls, TEXT_MUTED)
		t.set_font_size("font_size", cls, FONT_MD)
		t.set_constant("tab_separation", cls, 2)
	t.set_stylebox("panel", "TabContainer", flat(PANEL, BORDER, 1, 10))
	t.set_stylebox("tabbar_background", "TabContainer", empty())
	t.set_stylebox("button_pressed", "TabBar", tab_selected)
	t.set_stylebox("button_highlight", "TabBar", tab_hovered)

	# ---- Lists --------------------------------------------------------
	for cls: String in ["ItemList", "Tree"]:  # NO_TRANSLATE
		t.set_stylebox("panel", cls, inset(6))
		t.set_stylebox("focus", cls, empty())
		t.set_stylebox("selected", cls, flat(PANEL_HOVER, ACCENT, 1, 4))
		t.set_stylebox("selected_focus", cls, flat(PANEL_HOVER, ACCENT, 1, 4))
		t.set_stylebox("hovered", cls, flat(PANEL_LIGHT, PANEL_LIGHT, 0, 4))
		t.set_stylebox("cursor", cls, empty())
		t.set_stylebox("cursor_unfocused", cls, empty())
		t.set_color("font_color", cls, TEXT)
		t.set_color("font_selected_color", cls, Color.WHITE)
		t.set_color("font_hovered_color", cls, Color.WHITE)
		t.set_color("guide_color", cls, BORDER)

	# ---- Separators ---------------------------------------------------
	var sep := StyleBoxLine.new()
	sep.color = BORDER
	sep.thickness = 1
	t.set_stylebox("separator", "HSeparator", sep)
	t.set_constant("separation", "HSeparator", 10)
	var vsep := StyleBoxLine.new()
	vsep.color = BORDER
	vsep.thickness = 1
	vsep.vertical = true
	t.set_stylebox("separator", "VSeparator", vsep)
	t.set_constant("separation", "VSeparator", 10)

	# ---- Tooltips -----------------------------------------------------
	t.set_stylebox("panel", "TooltipPanel", flat(TOOLTIP_BG, BORDER_LIT, 1, 8))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_font_size("font_size", "TooltipLabel", FONT_SM)

	t.set_block_signals(false)
	t.emit_changed()


## Convenience label factory used by the code-built parts of the UI.
static func make_label(text: String, size: int = FONT_MD, color: Color = TEXT,
		title: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	apply_label(l, title)
	return l


# --------------------------------------------------------------------------
# Text that has to fit (a translation often runs longer than the English)
# --------------------------------------------------------------------------

## Meta on a Label / Button that [method fit_text] manages: the font size it
## was built with.
const FIT_META := &"_fit_px"
## Meta: the text and width [method fit_text] last fitted (skips the work).
const FIT_KEY_META := &"_fit_key"


## The text a Label or Button shows (a LineEdit: its placeholder while
## empty): translated, upper-cased when the Label asks.
static func shown_text(c: Control) -> String:
	var raw := String(c.get(&"text"))
	if c is LineEdit and raw.is_empty():
		raw = (c as LineEdit).placeholder_text
	var shown := c.atr(raw) if c.can_auto_translate() else raw
	if c is Label and (c as Label).uppercase:
		shown = Loc.upper(shown)
	return shown


## Width of the widest line of [param c]'s shown text at font size [param px].
static func text_width(c: Control, px: int) -> float:
	var font := c.get_theme_font(&"font")
	var ls := (c as Label).label_settings if c is Label else null
	if ls != null and ls.font != null:
		font = ls.font
	if font == null:
		return 0.0
	var w := 0.0
	for line: String in shown_text(c).split("\n"):
		w = maxf(w, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)
	return w


## The size [param c]'s text draws at (a Label's LabelSettings win).
static func font_px(c: Control) -> int:
	var ls := (c as Label).label_settings if c is Label else null
	if ls != null:
		return ls.font_size
	return c.get_theme_font_size(&"font_size")


## Room for the text inside [param c]: its width less its box margins and,
## on a Button, its icon.
static func text_room(c: Control) -> float:
	var room := c.size.x
	var box := c.get_theme_stylebox(&"normal")
	if box != null:
		room -= box.get_margin(SIDE_LEFT) + box.get_margin(SIDE_RIGHT)
	var btn := c as Button
	if btn != null and btn.icon != null:
		var icon_w := float(btn.icon.get_width())
		var cap := btn.get_theme_constant(&"icon_max_width")
		if cap > 0:
			icon_w = minf(icon_w, cap)
		room -= icon_w + btn.get_theme_constant(&"h_separation")
	return room


## Makes [param c] (a one-line Label or Button its parent sizes) show its
## whole text: the font steps down, at most to [param min_scale] of the size
## it was built with (never under [constant READABLE_PX]), and only past that
## does the text end in "…". The
## control no longer grows with its text, so a long translation can't push
## the layout wider. Call again after the text changes (cheap when nothing
## did). True when the whole text shows.
static func fit_text(c: Control, min_scale := 0.6) -> bool:
	if not c.has_meta(FIT_META):
		c.set_meta(FIT_META, c.get_theme_font_size(&"font_size"))
		c.set(&"clip_text", true)
		c.set(&"text_overrun_behavior", TextServer.OVERRUN_TRIM_ELLIPSIS)
		_refit_on_redraw(c, func() -> void: fit_text(c, min_scale))
	var room := text_room(c)
	if room <= 1.0:
		return true
	var key := "%s|%d" % [shown_text(c), roundi(room)]
	if String(c.get_meta(FIT_KEY_META, "")) == key:
		return text_width(c, c.get_theme_font_size(&"font_size")) <= room + 0.5
	c.set_meta(FIT_KEY_META, key)
	var base := int(c.get_meta(FIT_META))
	var least := maxi(READABLE_PX, roundi(base * min_scale))
	var px := base
	while px > least and text_width(c, px) > room + 0.5:
		px -= 1
	if c.get_theme_font_size(&"font_size") != px:
		c.add_theme_font_size_override(&"font_size", px)
	return text_width(c, px) <= room + 0.5


## Makes [param l] (a Label its parent sizes in width) show its whole text
## in at most [param max_lines] lines: one line at the size it was built with
## (or down to 90% of it), else it wraps, stepping the font down from
## that size (at most to [param min_scale] of it, never under [constant
## READABLE_PX]) until the lines fit; only past that does the last line end
## in "…". Measured with the font for the label's width and keyed on its
## text and width, so the height a new size gives it (its container re-sizing
## it) never refits: no resize loop. Refits on its own when resized or
## re-worded. True when the whole text shows.
static func fit_lines(l: Label, max_lines := 2, min_scale := 0.7) -> bool:
	if not l.has_meta(FIT_META):
		l.set_meta(FIT_META, l.get_theme_font_size(&"font_size"))
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.max_lines_visible = max_lines
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.resized.connect(func() -> void: fit_lines(l, max_lines, min_scale))
		_refit_on_redraw(l, func() -> void: fit_lines(l, max_lines, min_scale))
	var room := text_room(l)
	if room <= 1.0:
		return true
	var key := "%s|%d" % [shown_text(l), roundi(room)]
	if String(l.get_meta(FIT_KEY_META, "")) == key:
		return wrapped_lines(l, l.get_theme_font_size(&"font_size"), room) <= max_lines
	l.set_meta(FIT_KEY_META, key)
	var base := int(l.get_meta(FIT_META))
	var least := maxi(READABLE_PX, roundi(base * min_scale))
	# One line while a small step down keeps it there...
	var px := base
	var one_line := maxi(least, roundi(base * 0.9))
	while px > one_line and text_width(l, px) > room + 0.5:
		px -= 1
	if text_width(l, px) > room + 0.5:
		# ...else wrapped, as large as the lines allow.
		px = base
		while px > least and wrapped_lines(l, px, room) > max_lines:
			px -= 1
	if l.get_theme_font_size(&"font_size") != px:
		l.add_theme_font_size_override(&"font_size", px)
	return wrapped_lines(l, px, room) <= max_lines


## How many lines [param c]'s shown text word-wraps to at [param px] in
## [param width] (measured with its font, as a smart-wrapping Label breaks).
static func wrapped_lines(c: Control, px: int, width: float) -> int:
	var font := c.get_theme_font(&"font")
	var ls := (c as Label).label_settings if c is Label else null
	if ls != null and ls.font != null:
		font = ls.font
	if font == null:
		return 1
	var para := TextParagraph.new()
	para.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	para.width = width
	para.add_string(shown_text(c), font, px)
	return para.get_line_count()


## Runs [param refit] after each redraw of [param c] once that draw is over: a
## language change re-words a line without resizing it, and a font size set
## while the control draws would not draw until something else redraws it.
## The fit's key check makes a settled control free.
static func _refit_on_redraw(c: Control, refit: Callable) -> void:
	var later := func() -> void:
		if is_instance_valid(c) and c.is_inside_tree():
			refit.call()
	c.draw.connect(later, CONNECT_DEFERRED)


## A control this far past the canvas is parked, not overflowing.
const PARK_MARGIN := 1000.0


## What doesn't fit under [param root] (one line each, for smoke tests and
## capture walks): a one-line Label or Button whose text runs past its width
## ("cut" when it ends in "…", "spills" when it draws past its edge), and any
## visible control outside [param bounds] (global rect; only sideways inside
## a ScrollContainer, which scrolls the rest into view). [param text_only]
## skips controls that show no text (pictures and hover boxes parked off the
## edge on purpose).
static func text_overflows(root: Control, bounds: Rect2, text_only := false) -> PackedStringArray:
	var out := PackedStringArray()
	var area := bounds.grow(1.0)
	for node: Node in root.find_children("*", "Control", true, false):
		var c := node as Control
		if not c.is_visible_in_tree() or c.size.x <= 0.0:
			continue
		if text_only and not _shows_text(c):
			continue
		var r := c.get_global_rect()
		# Parked far off the canvas on purpose (a hover box between shows).
		var far := PARK_MARGIN
		if r.end.x < area.position.x - far or r.end.y < area.position.y - far:
			continue
		if r.position.x > area.end.x + far or r.position.y > area.end.y + far:
			continue
		var scrolled := false
		var up := c.get_parent()
		while up != null and up != root:
			if up is ScrollContainer:
				scrolled = true
				break
			up = up.get_parent()
		var outside := r.position.x < area.position.x or r.end.x > area.end.x
		if not scrolled:
			outside = outside or r.position.y < area.position.y or r.end.y > area.end.y
		var what := ""
		# A container that spills shows up through what it holds.
		if outside and c is Container:
			continue
		if outside:
			what = "outside the screen %s" % r  # NO_TRANSLATE
		elif c is LineEdit or ((c is Label or c is Button)
				and int(c.get(&"autowrap_mode")) == TextServer.AUTOWRAP_OFF):
			var shown := shown_text(c)
			if not shown.strip_edges().is_empty():
				var w := text_width(c, font_px(c))
				var room := text_room(c)
				if w > room + 1.0:
					var cut: bool = c is LineEdit or c.get(&"clip_text") == true \
						or int(c.get(&"text_overrun_behavior")) != TextServer.OVERRUN_NO_TRIMMING
					what = "%s (%d px in %d)" % ["cut" if cut else "spills", roundi(w), roundi(room)]  # NO_TRANSLATE
		if what.is_empty():
			continue
		var label := shown_text(c) if (c is Label or c is Button or c is LineEdit) else ""
		out.append("%s \"%s\": %s" % [c.name, label.replace("\n", " "), what])  # NO_TRANSLATE
	return out


## Smallest text size the audit ([method text_fit_issues]) passes: the
## pixel font still reads at 10 px; below that a line has to wrap or its
## panel has to grow instead.
const READABLE_PX := 10

## Method a widget that paints its own text (a HUD card, a hub tile) gives so
## [method text_fit_issues] checks it too: one line per text that runs past
## the card it is drawn on, empty when all of it fits.
const FIT_HOOK := &"text_fit_issues"


## The full overflow audit under [param root] (smoke `_test_text_fits`): what
## [method text_overflows] finds, plus a wrapped Label that drops lines (its
## rect or max_lines_visible shows fewer than it has), a RichTextLabel taller
## than its box with no scroll, a line [method fit_text] could only fit under
## [constant READABLE_PX], a Label / Button / RichTextLabel that pokes out of
## the panel it sits on ([method _text_frame]), and every [constant FIT_HOOK]
## line of a drawn widget.
static func text_fit_issues(root: Control, bounds: Rect2) -> PackedStringArray:
	var out := text_overflows(root, bounds, true)
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "", true, false))
	for node: Node in nodes:
		var ci := node as CanvasItem
		if ci == null or not ci.is_visible_in_tree():
			continue
		if node.has_method(FIT_HOOK):
			for line: String in node.call(FIT_HOOK):
				out.append("%s: %s" % [node.name, line])  # NO_TRANSLATE
		var c := node as Control
		if c == null or c.size.x <= 0.0:
			continue
		var what := ""
		var label := c as Label
		if label != null and label.autowrap_mode != TextServer.AUTOWRAP_OFF \
				and not shown_text(label).strip_edges().is_empty():
			var lines := label.get_line_count()
			var seen := label.get_visible_line_count()
			if seen < lines:
				what = "shows %d of %d lines" % [seen, lines]  # NO_TRANSLATE
		var rich := c as RichTextLabel
		if rich != null and not rich.fit_content and not rich.scroll_active \
				and float(rich.get_content_height()) > rich.size.y + 1.0:
			what = "cut (%d px tall in %d)" % [rich.get_content_height(), roundi(rich.size.y)]  # NO_TRANSLATE
		if what.is_empty() and c.has_meta(FIT_META) and font_px(c) < READABLE_PX and _shows_text(c):
			what = "only fits at %d px" % font_px(c)  # NO_TRANSLATE
		if what.is_empty() and (c is Label or c is Button or c is RichTextLabel) and c != root:
			var frame := _text_frame(c, root)
			if frame != null:
				var r := c.get_global_rect()
				var room := frame.get_global_rect().grow(1.0)
				if not room.encloses(r):
					var past := maxf(maxf(room.position.x - r.position.x, r.end.x - room.end.x),
						maxf(room.position.y - r.position.y, r.end.y - room.end.y))
					what = "spills %d px out of %s" % [ceili(past), frame.name]  # NO_TRANSLATE
		if what.is_empty():
			continue
		var shown := shown_text(c) if not (c is RichTextLabel) else (c as RichTextLabel).get_parsed_text()
		out.append("%s \"%s\": %s" % [c.name, shown.replace("\n", " ").left(60), what])  # NO_TRANSLATE
	return out


## True when [param c] is a Label, Button, LineEdit or RichTextLabel with
## something to read.
static func _shows_text(c: Control) -> bool:
	if c is RichTextLabel:
		return not (c as RichTextLabel).get_parsed_text().strip_edges().is_empty()
	if c is Label or c is Button or c is LineEdit:
		return not shown_text(c).strip_edges().is_empty()
	return false


## The panel [param c] is drawn on for [method text_fit_issues]: the nearest
## PanelContainer, Panel, Button or clipping control above it, or the nearest
## plain (non-container) control with an area, which never grows with what it
## holds (a slot, a card drawn in code), up to [param root]; null inside a
## ScrollContainer (that scrolls) or with none.
static func _text_frame(c: Control, root: Control) -> Control:
	var up := c.get_parent()
	while up != null:
		if up is ScrollContainer:
			return null
		var box := up as Control
		if box != null and (box is PanelContainer or box is Panel or box is Button or box.clip_contents
				or (not box is Container and box.size.x >= 4.0 and box.size.y >= 4.0)):
			return box if box.size.x > 0.0 else null
		if up == root:
			return null
		up = up.get_parent()
	return null


# --------------------------------------------------------------------------
# Drawn icons
# --------------------------------------------------------------------------

static func _paint_icons() -> void:
	var box := Rect2(1, 1, 14, 14)
	var tick := PackedVector2Array([Vector2(4.4, 8.2), Vector2(6.9, 10.6), Vector2(11.6, 5.4)])

	var img := _canvas(16, 16)
	_shape(img, box, 0.0, SLOT_EMPTY, BORDER_LIT, 1.0)
	_store(&"check_off", img)

	img = _canvas(16, 16)
	_shape(img, box, 0.0, ACCENT)
	_stroke(img, tick, 2.0, ACCENT_INK)
	_store(&"check_on", img)

	img = _canvas(16, 16)
	_shape(img, box, 0.0, DISABLED_FILL, DISABLED_BORDER, 1.0)
	_store(&"check_off_disabled", img)

	img = _canvas(16, 16)
	_shape(img, box, 0.0, ACCENT_DIM)
	_stroke(img, tick, 2.0, TEXT_MUTED)
	_store(&"check_on_disabled", img)

	img = _canvas(16, 16)
	_shape(img, box, 0.0, SLOT_EMPTY, BORDER_LIT, 1.0)
	_store(&"radio_off", img)

	img = _canvas(16, 16)
	_shape(img, box, 0.0, SLOT_EMPTY, ACCENT, 1.0)
	_shape(img, Rect2(4, 4, 8, 8), 0.0, ACCENT)
	_store(&"radio_on", img)

	var track := Rect2(1, 2, 30, 14)
	var knob_off := Rect2(3, 4, 12, 10)
	var knob_on := Rect2(17, 4, 12, 10)
	img = _canvas(32, 18)
	_shape(img, track, 0.0, SLOT_EMPTY, BORDER_LIT, 1.0)
	_shape(img, knob_off, 0.0, TEXT_MUTED)
	_store(&"toggle_off", img)

	img = _canvas(32, 18)
	_shape(img, track, 0.0, ACCENT_DIM, ACCENT, 1.0)
	_shape(img, knob_on, 0.0, Color.WHITE)
	_store(&"toggle_on", img)

	img = _canvas(32, 18)
	_shape(img, track, 0.0, DISABLED_FILL, DISABLED_BORDER, 1.0)
	_shape(img, knob_off, 0.0, DISABLED_BORDER)
	_store(&"toggle_off_disabled", img)

	img = _canvas(32, 18)
	_shape(img, track, 0.0, DISABLED_FILL, DISABLED_BORDER, 1.0)
	_shape(img, knob_on, 0.0, TEXT_MUTED)
	_store(&"toggle_on_disabled", img)

	var grab := Rect2(3, 2, 10, 12)
	img = _canvas(16, 16)
	_shape(img, grab, 0.0, Color("d9d9d9"), BG, 1.0)
	_store(&"grabber", img)

	img = _canvas(16, 16)
	_shape(img, grab, 0.0, Color.WHITE, BG, 1.0)
	_store(&"grabber_hover", img)

	img = _canvas(16, 16)
	_shape(img, grab, 0.0, TEXT_MUTED, BG, 1.0)
	_store(&"grabber_disabled", img)

	img = _canvas(4, 8)
	_shape(img, Rect2(1, 0, 2, 8), 0.0, BORDER_LIT)
	_store(&"tick", img)

	img = _canvas(12, 8)
	_stroke(img, PackedVector2Array([Vector2(2, 2.2), Vector2(6, 6), Vector2(10, 2.2)]), 1.6, TEXT_DIM)
	_store(&"arrow", img)

	img = _canvas(12, 12)
	_stroke(img, PackedVector2Array([Vector2(2.5, 2.5), Vector2(9.5, 9.5)]), 1.8, Color.WHITE)
	_stroke(img, PackedVector2Array([Vector2(9.5, 2.5), Vector2(2.5, 9.5)]), 1.8, Color.WHITE)
	_store(&"close", img)


static func _canvas(w: int, h: int) -> Image:
	return Image.create_empty(w, h, false, Image.FORMAT_RGBA8)


static func _store(key: StringName, img: Image) -> void:
	var tex := _icons.get(key) as ImageTexture
	if tex == null:
		_icons[key] = ImageTexture.create_from_image(img)
	else:
		tex.set_image(img)


## Anti-aliased rounded rectangle (or circle, when radius is half the size).
static func _shape(img: Image, rect: Rect2, radius: float, fill: Color,
		border: Color = Color(0, 0, 0, 0), width: float = 0.0) -> void:
	var half := rect.size * 0.5
	var center := rect.position + half
	var r := minf(radius, minf(half.x, half.y))
	for y in img.get_height():
		for x in img.get_width():
			var q := (Vector2(x + 0.5, y + 0.5) - center).abs() - half + Vector2(r, r)
			var d := Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0) - r
			var outer := clampf(0.5 - d, 0.0, 1.0)
			if outer <= 0.0:
				continue
			var col := fill
			if width > 0.0:
				var inner := clampf(0.5 - (d + width), 0.0, 1.0)
				col = border.lerp(fill, inner / outer)
			_over(img, x, y, col, outer)


## Anti-aliased polyline with round joins.
static func _stroke(img: Image, points: PackedVector2Array, width: float, color: Color) -> void:
	for y in img.get_height():
		for x in img.get_width():
			var p := Vector2(x + 0.5, y + 0.5)
			var d := INF
			for i in points.size() - 1:
				d = minf(d, _segment_distance(p, points[i], points[i + 1]))
			var cover := clampf(0.5 - (d - width * 0.5), 0.0, 1.0)
			if cover > 0.0:
				_over(img, x, y, color, cover)


static func _segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func _over(img: Image, x: int, y: int, src: Color, cover: float) -> void:
	var dst := img.get_pixel(x, y)
	var sa := src.a * cover
	var out_a := sa + dst.a * (1.0 - sa)
	if out_a <= 0.0:
		return
	var keep := dst.a * (1.0 - sa)
	img.set_pixel(x, y, Color(
		(src.r * sa + dst.r * keep) / out_a,
		(src.g * sa + dst.g * keep) / out_a,
		(src.b * sa + dst.b * keep) / out_a,
		out_a))
