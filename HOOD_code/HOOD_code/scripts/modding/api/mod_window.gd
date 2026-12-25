extends JuicyWindow

## A game window built by a mod (`hood.ui.window`): registers with
## [UIManager] like every [JuicyWindow], so it gets the theme, the open /
## close animation, the sounds and Esc / BACK. A title, a rule, the mod's
## content, BACK.

var title_text := ""
var width := 440.0
## The title screen's look (amber title font); false = the in-game look.
var legacy := true
## build(content: VBoxContainer, window)
var build: Callable
var on_open: Callable
var on_close: Callable
var content: VBoxContainer
var hood


func setup(id: StringName, title: String, builder: Callable, opts: Dictionary, api: Variant) -> void:
	window_id = id
	name = "ModWindow_" + String(id).validate_node_name()
	title_text = title
	build = builder
	hood = api
	width = clampf(float(opts.get("width", width)), 240.0, 1600.0)
	legacy = bool(opts.get("legacy", legacy))
	pauses_game = bool(opts.get("pauses_game", false))
	blocks_gameplay = bool(opts.get("blocks_gameplay", true))
	on_open = opts.get("on_open", Callable()) if opts.get("on_open") is Callable else Callable()
	on_close = opts.get("on_close", Callable()) if opts.get("on_close") is Callable else Callable()
	exclusive = false
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var backdrop := ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.color = Color(0, 0, 0, 0.55)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(width, 0)
	center.add_child(panel)
	panel_path = ^"Center/Panel"


func uses_legacy_style() -> bool:
	return legacy


func _on_ready_configured() -> void:
	var pad := MarginContainer.new()
	pad.name = "Pad"
	for side: String in ["left", "right", "top", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, 18 if side != "top" else 14)
	_panel.add_child(pad)
	var col := VBoxContainer.new()
	col.name = "Column"
	col.add_theme_constant_override("separation", 10)
	pad.add_child(col)
	var title := Label.new()
	title.name = "Title"
	title.text = title_text.to_upper()
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.add_theme_font_override("font", UIThemeLegacy.font_title())
	title.add_theme_font_size_override("font_size", UIThemeLegacy.FONT_LG)
	title.add_theme_color_override("font_color", UIThemeLegacy.ACCENT)
	col.add_child(title)
	var line := ColorRect.new()
	line.color = Color(1, 1, 1, 0.16)
	line.custom_minimum_size = Vector2(0, 1)
	col.add_child(line)
	content = VBoxContainer.new()
	content.name = "Content"
	content.add_theme_constant_override("separation", 8)
	col.add_child(content)
	if build.is_valid():
		build.call(content, self)
	var back := Button.new()
	back.name = "BackButton"
	back.text = "BACK"
	UIThemeLegacy.apply_text_button(back, UIThemeLegacy.FONT_LG)
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	back.pressed.connect(close)
	col.add_child(back)


func _on_before_open() -> void:
	if on_open.is_valid():
		on_open.call(self)


func _on_before_close() -> void:
	if on_close.is_valid():
		on_close.call(self)
