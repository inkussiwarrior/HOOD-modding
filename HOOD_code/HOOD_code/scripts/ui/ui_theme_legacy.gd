class_name UIThemeLegacy
extends RefCounted

## The pre-redesign look (blue-grey panels, amber accent, dithered fills).
## Only the phone, ATM and title-screen dock use this; every other window
## follows [UITheme]. Windows opt in with [member JuicyWindow.legacy_style].

const BG          := Color("0d0f14")
const PANEL       := Color("161a22")
const PANEL_LIGHT := Color("222835")
const PANEL_HOVER := Color("2c3444")
const BORDER      := Color("3a4353")
const BORDER_LIT  := Color("5b6779")
const ACCENT      := Color("e0a33e")
const ACCENT_DIM  := Color("7a5a24")
const TEXT        := Color("ffffff")
const TEXT_DIM    := Color("8a91a0")
const TEXT_MUTED  := Color("5f6674")
const GOOD        := Color("6fbf73")
const WARN        := Color("e0a33e")
const ERROR       := Color("d1584f")
const MONEY       := Color("7fd18a")
const SLOT_EMPTY  := Color("11141b")
## Item widgets keep a solid outline; only the fill is see-through.
const ITEM_FILL_ALPHA := 0.42

const FONT_SM := 12
const FONT_MD := 15
const FONT_LG := 20
const FONT_XL := 30

const FONT_BODY_PATH := "res://fonts/ari-w9500.ttf"
const FONT_TITLE_PATH := "res://fonts/ari-w9500-bold.ttf"

static var _cached: Theme
static var _font_body: Font
static var _font_title: Font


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


static func apply_label(label: Label, title: bool = false) -> void:
	if label == null:
		return
	if title:
		label.theme_type_variation = &"Title"
		label.add_theme_font_override("font", font_title())
		if not label.has_theme_color_override("font_color"):
			label.add_theme_color_override("font_color", ACCENT)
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


## Walks a UI tree and stamps ARI W9500 on every text control.
static func apply_tree(root: Node) -> void:
	if root == null:
		return
	_apply_node(root)
	for child: Node in root.get_children():
		apply_tree(child)


static func _apply_node(node: Node) -> void:
	if node is Label:
		apply_label(node as Label, _is_title_node(node))
	elif node is Label3D:
		apply_label3d(node as Label3D, _is_title_node(node) or node.name == "NameTag")
	elif node is Button or node is LineEdit or node is CheckBox or node is ProgressBar or node is TabBar:
		apply_control_font(node as Control)
	elif node is RichTextLabel:
		var rtl := node as RichTextLabel
		rtl.add_theme_font_override("normal_font", font_body())
		rtl.add_theme_font_override("bold_font", font_title())


static func _is_title_node(node: Node) -> bool:
	var n := String(node.name)
	if n.ends_with("Title") or n == "TitleLabel":
		return true
	match n:
		"InfoName", "DetailName", "BillName", "Speaker", "BagLabel", "BoxLabel":
			return true
	return false


static func flat(bg: Color, border_color: Color = BORDER, border_width: int = 1,
		margin: int = 8, radius: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_border_width_all(border_width)
	sb.border_color = border_color
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = margin
	sb.content_margin_right = margin
	sb.content_margin_top = maxi(margin - 2, 2)
	sb.content_margin_bottom = maxi(margin - 2, 2)
	return sb


## Same as [method flat], but the fill is translucent and the border stays opaque.
static func ghost(bg: Color, border_color: Color = BORDER, border_width: int = 1,
		margin: int = 8, radius: int = 0) -> StyleBoxFlat:
	var fill := bg
	fill.a = ITEM_FILL_ALPHA
	var outline := border_color
	outline.a = 1.0
	return flat(fill, outline, border_width, margin, radius)


## Title-screen dock: no chrome, bold outlined type, orange on hover.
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


## Recipe / build / shop rows: translucent fill, solid outline.
static func apply_item_button(button: Button) -> void:
	if button == null:
		return
	button.add_theme_stylebox_override("normal", ghost(PANEL_LIGHT, BORDER, 1, 14))
	button.add_theme_stylebox_override("hover", ghost(PANEL_HOVER, ACCENT, 1, 14))
	button.add_theme_stylebox_override("pressed", ghost(ACCENT_DIM, ACCENT, 1, 14))
	button.add_theme_stylebox_override("disabled", ghost(Color("14171e"), Color("242a34"), 1, 14))
	button.add_theme_stylebox_override("focus", empty())
	apply_control_font(button)


## Dithered black → panel-blue fill used behind every window.
static func apply_dither_background(panel: Control) -> void:
	if panel == null or panel.get_node_or_null(^"DitherBg") != null:
		return
	var bg := ColorRect.new()
	bg.name = "DitherBg"
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bg.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.offset_left = 1.0
	bg.offset_top = 1.0
	bg.offset_right = -1.0
	bg.offset_bottom = -1.0
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/ui_dither_panel.gdshader") as Shader
	mat.set_shader_parameter(&"color_top", Color(0.0, 0.0, 0.0, 0.96))
	mat.set_shader_parameter(&"color_bottom", Color(PANEL, 0.96))
	mat.set_shader_parameter(&"pixel_size", 2.0)
	bg.material = mat
	panel.add_child(bg)
	panel.move_child(bg, 0)


static func empty(margin: int = 0) -> StyleBoxEmpty:
	var sb := StyleBoxEmpty.new()
	sb.content_margin_left = margin
	sb.content_margin_right = margin
	sb.content_margin_top = margin
	sb.content_margin_bottom = margin
	return sb


static func build() -> Theme:
	var t := Theme.new()
	t.default_font = font_body()
	t.default_font_size = FONT_MD
	t.set_font("font", "Label", font_body())
	t.set_font("font", "Button", font_body())
	t.set_font("font", "OptionButton", font_body())
	t.set_font("font", "MenuButton", font_body())
	t.set_font("font", "CheckBox", font_body())
	t.set_font("font", "LineEdit", font_body())
	t.set_font("font", "TextEdit", font_body())
	t.set_font("font", "ProgressBar", font_body())
	t.set_font("font", "TooltipLabel", font_body())
	t.set_font("font", "TabContainer", font_body())
	t.set_font("normal_font", "RichTextLabel", font_body())
	t.set_font("bold_font", "RichTextLabel", font_title())
	t.set_type_variation("Title", "Label")
	t.set_font("font", "Title", font_title())
	t.set_color("font_color", "Title", ACCENT)

	# ---- Panels -------------------------------------------------------
	t.set_stylebox("panel", "Panel", flat(PANEL, BORDER, 1, 10))
	t.set_stylebox("panel", "PanelContainer", flat(PANEL, BORDER, 1, 10))

	# ---- Buttons ------------------------------------------------------
	var btn_normal := flat(PANEL_LIGHT, BORDER, 1, 14)
	var btn_hover := flat(PANEL_HOVER, ACCENT, 1, 14)
	var btn_pressed := flat(ACCENT_DIM, ACCENT, 1, 14)
	var btn_disabled := flat(Color("14171e"), Color("242a34"), 1, 14)
	for cls: String in ["Button", "OptionButton", "MenuButton"]:  # NO_TRANSLATE
		t.set_stylebox("normal", cls, btn_normal)
		t.set_stylebox("hover", cls, btn_hover)
		t.set_stylebox("pressed", cls, btn_pressed)
		t.set_stylebox("disabled", cls, btn_disabled)
		t.set_stylebox("focus", cls, empty())
		t.set_color("font_color", cls, TEXT)
		t.set_color("font_hover_color", cls, Color.WHITE)
		t.set_color("font_pressed_color", cls, Color("2a1f0c"))
		t.set_color("font_disabled_color", cls, TEXT_MUTED)
		t.set_font_size("font_size", cls, FONT_MD)

	t.set_stylebox("panel", "PopupMenu", flat(PANEL, ACCENT, 1, 6))
	t.set_stylebox("hover", "PopupMenu", flat(PANEL_HOVER, ACCENT, 1, 4))
	t.set_stylebox("separator", "PopupMenu", flat(BORDER, BORDER, 0, 0))
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", ACCENT)
	t.set_color("font_separator_color", "PopupMenu", TEXT_MUTED)
	t.set_color("font_disabled_color", "PopupMenu", TEXT_MUTED)
	t.set_font("font", "PopupMenu", font_body())
	t.set_font_size("font_size", "PopupMenu", FONT_SM)

	t.set_stylebox("normal", "CheckBox", empty(4))
	t.set_stylebox("hover", "CheckBox", empty(4))
	t.set_stylebox("pressed", "CheckBox", empty(4))
	t.set_stylebox("focus", "CheckBox", empty(4))
	t.set_color("font_color", "CheckBox", TEXT)
	t.set_color("font_hover_color", "CheckBox", Color.WHITE)

	# ---- Labels -------------------------------------------------------
	t.set_color("font_color", "Label", TEXT)
	t.set_font_size("font_size", "Label", FONT_MD)
	t.set_color("default_color", "RichTextLabel", TEXT)
	t.set_font_size("normal_font_size", "RichTextLabel", FONT_MD)
	t.set_stylebox("normal", "RichTextLabel", empty())

	# ---- Inputs -------------------------------------------------------
	t.set_stylebox("normal", "LineEdit", flat(SLOT_EMPTY, BORDER, 1, 8))
	t.set_stylebox("focus", "LineEdit", flat(SLOT_EMPTY, ACCENT, 1, 8))
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_placeholder_color", "LineEdit", TEXT_MUTED)
	t.set_color("caret_color", "LineEdit", ACCENT)

	t.set_stylebox("slider", "HSlider", flat(SLOT_EMPTY, BORDER, 1, 0))
	t.set_stylebox("grabber_area", "HSlider", flat(ACCENT_DIM, ACCENT_DIM, 0, 0))
	t.set_stylebox("grabber_area_highlight", "HSlider", flat(ACCENT, ACCENT, 0, 0))

	# ---- Progress -----------------------------------------------------
	t.set_stylebox("background", "ProgressBar", flat(SLOT_EMPTY, BORDER, 1, 0))
	t.set_stylebox("fill", "ProgressBar", flat(ACCENT, ACCENT, 0, 0))
	t.set_color("font_color", "ProgressBar", TEXT)
	t.set_font_size("font_size", "ProgressBar", FONT_SM)

	# ---- Scrolling ----------------------------------------------------
	t.set_stylebox("panel", "ScrollContainer", empty())
	t.set_stylebox("scroll", "VScrollBar", flat(SLOT_EMPTY, Color(0, 0, 0, 0), 0, 0))
	t.set_stylebox("grabber", "VScrollBar", flat(BORDER, BORDER, 0, 0))
	t.set_stylebox("grabber_highlight", "VScrollBar", flat(BORDER_LIT, BORDER_LIT, 0, 0))
	t.set_stylebox("grabber_pressed", "VScrollBar", flat(ACCENT, ACCENT, 0, 0))

	# ---- Tabs ---------------------------------------------------------
	var tab_selected := flat(PANEL_HOVER, ACCENT, 1, 12)
	var tab_unselected := flat(Color("12151c"), BORDER, 1, 12)
	var tab_hovered := flat(PANEL_LIGHT, BORDER_LIT, 1, 12)
	t.set_stylebox("panel", "TabContainer", flat(PANEL, BORDER, 1, 8))
	t.set_stylebox("tab_selected", "TabContainer", tab_selected)
	t.set_stylebox("tab_unselected", "TabContainer", tab_unselected)
	t.set_stylebox("tab_hovered", "TabContainer", tab_hovered)
	t.set_color("font_selected_color", "TabContainer", ACCENT)
	t.set_color("font_unselected_color", "TabContainer", TEXT_DIM)
	t.set_stylebox("tab_selected", "TabBar", tab_selected)
	t.set_stylebox("tab_unselected", "TabBar", tab_unselected)
	t.set_stylebox("tab_hovered", "TabBar", tab_hovered)
	t.set_stylebox("button_pressed", "TabBar", tab_selected)
	t.set_stylebox("button_highlight", "TabBar", tab_hovered)
	t.set_color("font_selected_color", "TabBar", ACCENT)
	t.set_color("font_unselected_color", "TabBar", TEXT_DIM)
	t.set_color("font_hovered_color", "TabBar", Color.WHITE)
	t.set_font("font", "TabBar", font_body())
	t.set_font_size("font_size", "TabBar", FONT_MD)

	# ---- Separators ---------------------------------------------------
	var sep := StyleBoxLine.new()
	sep.color = BORDER
	sep.thickness = 1
	t.set_stylebox("separator", "HSeparator", sep)
	t.set_constant("separation", "HSeparator", 8)

	# ---- Tooltips -----------------------------------------------------
	t.set_stylebox("panel", "TooltipPanel", flat(Color("0a0c11"), ACCENT_DIM, 1, 8))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_font_size("font_size", "TooltipLabel", FONT_SM)

	return t


## Convenience label factory used by the code-built parts of the UI.
static func make_label(text: String, size: int = FONT_MD, color: Color = TEXT,
		title: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	apply_label(l, title)
	return l
