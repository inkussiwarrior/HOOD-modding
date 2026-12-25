class_name UIThemeClassic
extends RefCounted

## The charcoal look from before the monochrome rework: neutral panels,
## slightly rounded corners, one accent colour for hover / press / selection.
## The accent is player-configurable ([member GameConfig.ui_accent]) and can
## change while windows are open.
##
## Frozen on purpose. The Mission Planner and NPC dialogue keep it
## ([member JuicyWindow.CLASSIC_WINDOWS]), and so do the bits that are not
## game windows (input hints, chat lines, world meters). Every other window
## follows [UITheme].

const BG          := Color("0e0f11")
const PANEL       := Color("1b1c20")
const PANEL_LIGHT := Color("27292e")
const PANEL_HOVER := Color("32343a")
const BORDER      := Color("383a41")
const BORDER_LIT  := Color("55585f")
const TEXT        := Color("ececee")
const TEXT_DIM    := Color("9fa2a9")
const TEXT_MUTED  := Color("666970")
const GOOD        := Color("6fbf73")
const WARN        := Color("e6b440")
const ERROR       := Color("d1584f")
const MONEY       := Color("7fd18a")
const SLOT_EMPTY  := Color("131417")
const DISABLED_FILL   := Color("18191c")
const DISABLED_BORDER := Color("26282c")
const TOOLTIP_BG  := Color("111215")
## Dark type for text sitting on an accent fill.
const ACCENT_INK  := Color("1c1206")
## Item widgets keep a solid outline; only the fill is see-through.
const ITEM_FILL_ALPHA := 0.6

const DEFAULT_ACCENT := Color("f28c28")
const ACCENT_PRESETS: Array[Dictionary] = [
	{"name": "Orange", "color": Color("f28c28")},
	{"name": "Amber", "color": Color("e8b23a")},
	{"name": "Red", "color": Color("e5484d")},
	{"name": "Pink", "color": Color("e0569b")},
	{"name": "Purple", "color": Color("9b6bef")},
	{"name": "Blue", "color": Color("3f8cf0")},
	{"name": "Cyan", "color": Color("2fb8c9")},
	{"name": "Green", "color": Color("4fbf6a")},
	{"name": "White", "color": Color("d9dadf")},
]
const _DIM_MIX := 0.38
const _BRIGHT_MIX := 0.18

static var ACCENT: Color = DEFAULT_ACCENT
static var ACCENT_DIM: Color = PANEL_LIGHT.lerp(DEFAULT_ACCENT, _DIM_MIX)
static var ACCENT_BRIGHT: Color = DEFAULT_ACCENT.lightened(_BRIGHT_MIX)

const FONT_SM := 12
const FONT_MD := 15
const FONT_LG := 20
const FONT_XL := 30
## Window header titles.
const FONT_TITLE := 18

const RADIUS := 4
const RADIUS_WINDOW := 6
## Inner padding every window uses between its border and its content.
const PAD_X := 16
const PAD_Y := 14
const CLOSE_SIZE := Vector2(28, 28)
## Largest icon an item row button draws; keeps icons inside the padding.
const ITEM_ICON := 28

const FONT_BODY_PATH := "res://fonts/ari-w9500.ttf"
const FONT_TITLE_PATH := "res://fonts/ari-w9500-bold.ttf"

## Set on a node whose subtree keeps the legacy look.
const LEGACY_META := &"_ui_legacy"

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
static var _accent_boxes: Array[WeakRef] = []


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


# --------------------------------------------------------------------------
# Accent
# --------------------------------------------------------------------------

## Recolours every accent-coloured theme item, tracked stylebox and colour
## override in the running game.
static func set_accent(color: Color) -> void:
	color.a = 1.0
	if color.is_equal_approx(ACCENT):
		return
	var old: Array[Color] = [ACCENT, ACCENT_DIM, ACCENT_BRIGHT]
	ACCENT = color
	ACCENT_DIM = PANEL_LIGHT.lerp(color, _DIM_MIX)
	ACCENT_BRIGHT = color.lightened(_BRIGHT_MIX)
	var fresh: Array[Color] = [ACCENT, ACCENT_DIM, ACCENT_BRIGHT]
	for ref: WeakRef in _accent_boxes:
		var sb := ref.get_ref() as StyleBoxFlat
		if sb == null:
			continue
		sb.bg_color = _swap(sb.bg_color, old, fresh)
		sb.border_color = _swap(sb.border_color, old, fresh)
		sb.shadow_color = _swap(sb.shadow_color, old, fresh)
	_prune_boxes()
	if _cached != null:
		_fill(_cached)
	else:
		_paint_icons()
	var loop := Engine.get_main_loop() as SceneTree
	if loop != null and loop.root != null:
		_retint(loop.root, old, fresh)


static func preset_name(color: Color) -> String:
	for preset: Dictionary in ACCENT_PRESETS:
		if (preset["color"] as Color).is_equal_approx(Color(color, 1.0)):
			return String(preset["name"])
	return "Custom"


static func _same_rgb(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.004 and absf(a.g - b.g) < 0.004 and absf(a.b - b.b) < 0.004


static func _swap(c: Color, old: Array[Color], fresh: Array[Color]) -> Color:
	for i in old.size():
		if _same_rgb(c, old[i]):
			return Color(fresh[i], c.a)
	return c


static func _is_accentish(c: Color) -> bool:
	return _same_rgb(c, ACCENT) or _same_rgb(c, ACCENT_DIM) or _same_rgb(c, ACCENT_BRIGHT)


static func _track(sb: StyleBoxFlat) -> void:
	if _is_accentish(sb.bg_color) or _is_accentish(sb.border_color):
		_accent_boxes.append(weakref(sb))
		if _accent_boxes.size() > 1024:
			_prune_boxes()


static func _prune_boxes() -> void:
	var alive: Array[WeakRef] = []
	for ref: WeakRef in _accent_boxes:
		if ref.get_ref() != null:
			alive.append(ref)
	_accent_boxes = alive


static func _retint(node: Node, old: Array[Color], fresh: Array[Color]) -> void:
	if node.has_meta(LEGACY_META):
		return
	var control := node as Control
	if control != null:
		for key: StringName in _RETINT_COLORS:
			if control.has_theme_color_override(key):
				var was := control.get_theme_color(key)
				var now := _swap(was, old, fresh)
				if now != was:
					control.add_theme_color_override(key, now)
		control.queue_redraw()
	for child: Node in node.get_children():
		_retint(child, old, fresh)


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
	if root == null or root.has_meta(LEGACY_META):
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


## Opaque window card with consistent padding and a normalised header.
static func style_window(panel: Control, shadow: bool = true) -> void:
	if panel == null:
		return
	if panel is PanelContainer or panel is Panel:
		panel.add_theme_stylebox_override("panel", window_style(shadow))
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
			break
		if not in_header:
			break


## Square close button with a drawn X that sits inside the button padding.
static func style_close_button(button: Button) -> void:
	if button == null:
		return
	button.text = ""
	button.icon = icon(&"close")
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

static func flat(bg: Color, border_color: Color = BORDER, border_width: int = 1,
		margin: int = 8, radius: int = RADIUS, track: bool = true) -> StyleBoxFlat:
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
	if track:
		_track(sb)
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


## The card every window sits on.
static func window_style(shadow: bool = true) -> StyleBoxFlat:
	var sb := flat(PANEL, BORDER, 1, 2, RADIUS_WINDOW)
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	if shadow:
		sb.shadow_color = Color(0, 0, 0, 0.45)
		sb.shadow_size = 12
		sb.shadow_offset = Vector2(0, 4)
	return sb


## Hover cards: item tips, map pins, contact details.
static func tooltip_style(margin: int = 10) -> StyleBoxFlat:
	var sb := flat(TOOLTIP_BG, BORDER_LIT, 1, margin)
	sb.shadow_color = Color(0, 0, 0, 0.4)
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
	var sb := flat(bg, border_color, border_width, 0, 3)
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	sb.content_margin_left = 3
	sb.content_margin_right = 3
	return sb


static func _tab(bg: Color, underline: Color, underline_width: int,
		h_margin: int = 14, v_margin: int = 6, track: bool = true) -> StyleBoxFlat:
	var sb := flat(bg, underline, 0, h_margin, 0, track)
	sb.border_width_bottom = underline_width
	sb.corner_radius_top_left = RADIUS
	sb.corner_radius_top_right = RADIUS
	sb.content_margin_top = v_margin
	sb.content_margin_bottom = v_margin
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
	button.add_theme_color_override("font_color", TEXT)
	button.add_theme_color_override("font_hover_color", ACCENT)
	button.add_theme_color_override("font_pressed_color", ACCENT)
	button.add_theme_color_override("font_hover_pressed_color", ACCENT)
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


## Filled accent button for the one action a panel is about.
static func apply_primary_button(button: Button) -> void:
	if button == null:
		return
	button.add_theme_stylebox_override("normal", flat(ACCENT, ACCENT, 1, 12))
	button.add_theme_stylebox_override("hover", flat(ACCENT_BRIGHT, ACCENT_BRIGHT, 1, 12))
	button.add_theme_stylebox_override("pressed", flat(ACCENT_DIM, ACCENT, 1, 12))
	button.add_theme_stylebox_override("hover_pressed", flat(ACCENT_DIM, ACCENT, 1, 12))
	button.add_theme_stylebox_override("disabled", flat(DISABLED_FILL, DISABLED_BORDER, 1, 12))
	button.add_theme_color_override("font_color", ACCENT_INK)
	button.add_theme_color_override("font_hover_color", ACCENT_INK)
	button.add_theme_color_override("font_focus_color", ACCENT_INK)
	button.add_theme_color_override("font_pressed_color", TEXT)
	button.add_theme_color_override("font_hover_pressed_color", TEXT)
	button.add_theme_color_override("font_disabled_color", TEXT_MUTED)


## Opaque window card on a panel built in code.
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
	var btn_normal := flat(PANEL_LIGHT, BORDER, 1, 12)
	var btn_hover := flat(PANEL_HOVER, ACCENT, 1, 12)
	var btn_pressed := flat(ACCENT_DIM, ACCENT, 1, 12)
	var btn_disabled := flat(DISABLED_FILL, DISABLED_BORDER, 1, 12)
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
	popup.shadow_color = Color(0, 0, 0, 0.4)
	popup.shadow_size = 8
	t.set_stylebox("panel", "PopupMenu", popup)
	t.set_stylebox("hover", "PopupMenu", flat(ACCENT_DIM, ACCENT, 0, 6, 3))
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
		t.set_color("selection_color", cls, Color(ACCENT, 0.35))
		t.set_font_size("font_size", cls, FONT_MD)

	# ---- Sliders ------------------------------------------------------
	for cls: String in ["HSlider", "VSlider"]:  # NO_TRANSLATE
		t.set_stylebox("slider", cls, _track_box(SLOT_EMPTY, BORDER, 1))
		t.set_stylebox("grabber_area", cls, _track_box(ACCENT_DIM, ACCENT_DIM, 0))
		t.set_stylebox("grabber_area_highlight", cls, _track_box(ACCENT, ACCENT, 0))
		t.set_icon("grabber", cls, icon(&"grabber"))
		t.set_icon("grabber_highlight", cls, icon(&"grabber_hover"))
		t.set_icon("grabber_disabled", cls, icon(&"grabber_disabled"))
		t.set_icon("tick", cls, icon(&"tick"))

	# ---- Progress -----------------------------------------------------
	var progress_bg := flat(SLOT_EMPTY, BORDER, 1, 0)
	var progress_fill := flat(ACCENT, ACCENT, 0, 0)
	t.set_stylebox("background", "ProgressBar", progress_bg)
	t.set_stylebox("fill", "ProgressBar", progress_fill)
	t.set_color("font_color", "ProgressBar", TEXT)
	t.set_color("font_outline_color", "ProgressBar", Color(0, 0, 0, 0.9))
	t.set_constant("outline_size", "ProgressBar", 3)
	t.set_font_size("font_size", "ProgressBar", FONT_SM)

	# ---- Scrolling ----------------------------------------------------
	for cls: String in ["VScrollBar", "HScrollBar"]:
		var track := _bar(Color(0, 0, 0, 0.28), 3)
		t.set_stylebox("scroll", cls, track)
		t.set_stylebox("scroll_focus", cls, track)
		t.set_stylebox("grabber", cls, _bar(BORDER_LIT, 3))
		t.set_stylebox("grabber_highlight", cls, _bar(TEXT_MUTED.lightened(0.15), 3))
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
		t.set_stylebox("selected", cls, flat(ACCENT_DIM, ACCENT, 0, 4, 3))
		t.set_stylebox("selected_focus", cls, flat(ACCENT_DIM, ACCENT, 0, 4, 3))
		t.set_stylebox("hovered", cls, flat(PANEL_HOVER, PANEL_HOVER, 0, 4, 3))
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
# Drawn icons
# --------------------------------------------------------------------------

static func _paint_icons() -> void:
	var box := Rect2(1, 1, 14, 14)

	var img := _canvas(16, 16)
	_shape(img, box, 3.0, SLOT_EMPTY, BORDER_LIT, 1.0)
	_store(&"check_off", img)

	img = _canvas(16, 16)
	_shape(img, box, 3.0, ACCENT)
	_stroke(img, PackedVector2Array([Vector2(4.4, 8.2), Vector2(6.9, 10.6), Vector2(11.6, 5.4)]), 2.0, ACCENT_INK)
	_store(&"check_on", img)

	img = _canvas(16, 16)
	_shape(img, box, 3.0, DISABLED_FILL, DISABLED_BORDER, 1.0)
	_store(&"check_off_disabled", img)

	img = _canvas(16, 16)
	_shape(img, box, 3.0, ACCENT_DIM)
	_stroke(img, PackedVector2Array([Vector2(4.4, 8.2), Vector2(6.9, 10.6), Vector2(11.6, 5.4)]), 2.0, TEXT_MUTED)
	_store(&"check_on_disabled", img)

	img = _canvas(16, 16)
	_shape(img, box, 7.0, SLOT_EMPTY, BORDER_LIT, 1.0)
	_store(&"radio_off", img)

	img = _canvas(16, 16)
	_shape(img, box, 7.0, SLOT_EMPTY, ACCENT, 1.0)
	_shape(img, Rect2(4.5, 4.5, 7, 7), 3.5, ACCENT)
	_store(&"radio_on", img)

	var pill := Rect2(1, 1, 30, 16)
	var knob_off := Rect2(3, 3, 12, 12)
	var knob_on := Rect2(17, 3, 12, 12)
	img = _canvas(32, 18)
	_shape(img, pill, 8.0, SLOT_EMPTY, BORDER_LIT, 1.0)
	_shape(img, knob_off, 6.0, TEXT_DIM)
	_store(&"toggle_off", img)

	img = _canvas(32, 18)
	_shape(img, pill, 8.0, ACCENT)
	_shape(img, knob_on, 6.0, Color.WHITE)
	_store(&"toggle_on", img)

	img = _canvas(32, 18)
	_shape(img, pill, 8.0, DISABLED_FILL, DISABLED_BORDER, 1.0)
	_shape(img, knob_off, 6.0, TEXT_MUTED)
	_store(&"toggle_off_disabled", img)

	img = _canvas(32, 18)
	_shape(img, pill, 8.0, ACCENT_DIM)
	_shape(img, knob_on, 6.0, TEXT_MUTED)
	_store(&"toggle_on_disabled", img)

	var grab := Rect2(2, 2, 12, 12)
	img = _canvas(16, 16)
	_shape(img, grab, 6.0, Color("d9dade"), PANEL, 1.0)
	_store(&"grabber", img)

	img = _canvas(16, 16)
	_shape(img, grab, 6.0, ACCENT, Color.WHITE, 1.5)
	_store(&"grabber_hover", img)

	img = _canvas(16, 16)
	_shape(img, grab, 6.0, TEXT_MUTED, PANEL, 1.0)
	_store(&"grabber_disabled", img)

	img = _canvas(4, 8)
	_shape(img, Rect2(1, 0, 2, 8), 1.0, BORDER_LIT)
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
