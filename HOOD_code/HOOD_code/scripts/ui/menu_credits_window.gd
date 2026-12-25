extends JuicyWindow

## Centered credits card used from the title screen. One scrolling column:
## the credit lines, SPECIAL THANKS (folded until clicked: the testers in two
## columns), the asset licensing line with JuCyCaaT's mod loader credit and
## logo under it, BUILT WITH GODOT ENGINE (a link to [constant GODOT_URL] and
## Godot's MIT license) and THIRD-PARTY LICENSES, folded until clicked (every
## engine component and add-on with its copyright lines, then each license's
## full text). An unfolded list scrolls its header to the top of the column.
##
## The engine texts are read at run time ([method Engine.get_license_text],
## [method Engine.get_copyright_info], [method Engine.get_license_info]), so an
## exported build carries the ones of the engine it runs on. The column
## scrolls on the wheel, the bar, or a left-drag anywhere on it.

const GODOT_URL := "https://godotengine.org"
const ASSETS_LINE := "Some 3D models and textures are used under the CC0 public domain license; other assets are licensed for commercial use."
## Code the game ships besides the engine, listed first under THIRD-PARTY
## LICENSES in [method Engine.get_copyright_info]'s shape.
const GAME_COMPONENTS: Array[Dictionary] = [  # NO_TRANSLATE (names and copyright lines)
	{"name": "GodotSteam", "parts": [{"copyright": [
		"2015-present, GP Garcia, Chris Ridenour, and Contributors"], "license": "Expat"}]},
	{"name": "M.A.V.S. (Millu30's Advanced Vehicle System)", "parts": [{"copyright": [
		"2025, Millu30"], "license": "Expat"}]},
	{"name": "HOOD Mod Loader (Mod Guard rules)", "parts": [{"copyright": [
		"2026, JuCyCaaT"], "license": "Expat"}]},
]
## SPECIAL THANKS, unfolded: this line, then the testers in two columns.
const THANKS_TITLE := "SPECIAL THANKS"
const THANKS_LINE := "Special thanks for these individuals who helped me test, QA and polish the game"
const THANKS_NAMES: PackedStringArray = ["Mdadm", "Gato", "Ki", "T.", "StoneBlack", "cn0ble", "Byzdelnek",  # NO_TRANSLATE
	"Goldkoins1", "aeirsl", "James", "korean", "Ian HAwk", "Whatitmustbe2", "OzzyS", "EestiPOISS"]  # NO_TRANSLATE
## Under the asset line: the mod loader's credit (the name stays as written)
## beside his logo, [constant LOGO_H] px tall.
const MODLOADER_LINE := "Special thanks to JuCyCaaT for help with the mod loader"
const MODLOADER_LOGO := "res://assets/UI/Credits/jucycaat_logo.png"
const LOGO_H := 80.0
## The widest JuCyCaaT's line gets beside the logo before it wraps.
const MODLOADER_W := 420.0
const THIRD_PARTY_TITLE := "THIRD-PARTY LICENSES"
## The two fold-outs ([method set_fold_open]).
const FOLD_THANKS := &"thanks"
const FOLD_THIRD_PARTY := &"third_party"
const HEAD_SIZE := 15
const NAME_SIZE := 13
const TEXT_SIZE := 12
## Seconds the opened list takes to scroll its header to the top.
const REVEAL_SECONDS := 0.35

var _scroll: ScrollContainer
var _body: VBoxContainer
## Fold key -> {toggle: Button, mark: FoldMark, list: VBoxContainer, open: bool}.
var _folds: Dictionary = {}
var _third_party: VBoxContainer
var _third_party_built := false
var _scroll_tween: Tween
## Left-drag scrolling: where the press was (NAN when not dragging).
var _drag_from := NAN
var _drag_start := 0


func _on_ready_configured() -> void:
	%BackButton.pressed.connect(close)
	_scroll = %Scroll
	_body = %Body
	_scroll.gui_input.connect(drag_input)
	_build()


func _on_before_open() -> void:
	for key: StringName in _folds:
		set_fold_open(key, false, false)
	_scroll.scroll_vertical = 0
	_drag_from = NAN
	_fit_modloader_line()


# --------------------------------------------------------------------------
# Build
# --------------------------------------------------------------------------

func _build() -> void:
	_body.add_child(HSeparator.new())
	_build_thanks()
	_body.add_child(HSeparator.new())
	var assets := _label(ASSETS_LINE, UITheme.font_body(), TEXT_SIZE, UITheme.TEXT_DIM)
	assets.name = "AssetsLine"
	assets.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.add_child(assets)
	_build_modloader_credit()
	_body.add_child(HSeparator.new())

	var head := _label("BUILT WITH GODOT ENGINE", UITheme.font_title(), HEAD_SIZE, UITheme.TEXT)
	head.name = "EngineHead"
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.add_child(head)
	var link := Button.new()
	link.name = "GodotLink"
	link.text = GODOT_URL.trim_prefix("https://")
	link.tooltip_text = GODOT_URL
	link.set_meta(&"url", GODOT_URL)
	link.flat = true
	link.focus_mode = Control.FOCUS_NONE
	link.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	link.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var clear := UITheme.empty(4)
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		link.add_theme_stylebox_override(state, clear)
	link.add_theme_font_override("font", UITheme.font_title())
	link.add_theme_font_size_override("font_size", NAME_SIZE)
	link.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	link.add_theme_color_override("font_hover_color", UITheme.ACCENT_BRIGHT)
	link.add_theme_color_override("font_pressed_color", UITheme.ACCENT_BRIGHT)
	link.add_theme_color_override("font_hover_pressed_color", UITheme.ACCENT_BRIGHT)
	link.pressed.connect(func() -> void: OS.shell_open(GODOT_URL))
	Juicy.attach(link)
	_body.add_child(link)
	var license := _label(reflow(Engine.get_license_text()), UITheme.font_body(), TEXT_SIZE, UITheme.TEXT_DIM)
	license.name = "GodotLicense"
	_body.add_child(license)
	_body.add_child(HSeparator.new())

	_third_party = _fold(FOLD_THIRD_PARTY, "ThirdPartyToggle", THIRD_PARTY_TITLE, "ThirdParty")


## A fold-out: a full-width title button with a plus on its right (an X when
## open) and the list under it, hidden. Returns the list to fill.
func _fold(key: StringName, toggle_name: String, title: String, list_name: String) -> VBoxContainer:
	var toggle := Button.new()
	toggle.name = toggle_name
	toggle.text = title
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	toggle.add_theme_font_override("font", UITheme.font_title())
	toggle.add_theme_font_size_override("font_size", NAME_SIZE)
	toggle.pressed.connect(func() -> void: set_fold_open(key, not is_fold_open(key)))
	Juicy.attach(toggle)
	var mark := FoldMark.new()
	mark.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	mark.offset_left = -26.0
	mark.offset_right = -10.0
	mark.offset_top = -8.0
	mark.offset_bottom = 8.0
	toggle.add_child(mark)
	_body.add_child(toggle)
	var list := VBoxContainer.new()
	list.name = list_name
	list.visible = false
	list.add_theme_constant_override("separation", 10)
	list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(list)
	_folds[key] = {"toggle": toggle, "mark": mark, "list": list, "open": false}
	return list


## SPECIAL THANKS: folded; inside, the thanks line and the testers' names
## in two centred columns (never translated).
func _build_thanks() -> void:
	var box := _fold(FOLD_THANKS, "ThanksToggle", THANKS_TITLE, "Thanks")  # NO_TRANSLATE (node names)
	var head := _label(THANKS_LINE, UITheme.font_body(), NAME_SIZE, UITheme.TEXT_DIM)
	head.name = "ThanksHead"
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(head)
	var grid := GridContainer.new()
	grid.name = "ThanksNames"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 48)
	grid.add_theme_constant_override("v_separation", 6)
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(grid)
	for who: String in THANKS_NAMES:
		var name_label := _label(who, UITheme.font_body(), NAME_SIZE, UITheme.TEXT)
		name_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		name_label.custom_minimum_size = Vector2(150, 0)
		grid.add_child(name_label)


## JuCyCaaT's credit, centred under the asset line: his logo (aspect kept,
## smoothed down from 256 px with mipmaps) beside the thanks line.
func _build_modloader_credit() -> void:
	var row := HBoxContainer.new()
	row.name = "ModLoaderCredit"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(row)
	var tex := load(MODLOADER_LOGO) as Texture2D
	var logo := TextureRect.new()
	logo.name = "ModLoaderLogo"
	logo.texture = tex
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var aspect := float(tex.get_width()) / float(tex.get_height()) if tex != null else 1.0
	logo.custom_minimum_size = Vector2(roundf(LOGO_H * aspect), LOGO_H)
	logo.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(logo)
	var line := _label(MODLOADER_LINE, UITheme.font_body(), NAME_SIZE, UITheme.TEXT_DIM)
	line.name = "ModLoaderThanks"
	line.size_flags_horizontal = Control.SIZE_FILL
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(line)
	_fit_modloader_line()


## JuCyCaaT's line as wide as its text in the current language (so the logo
## and the text sit centred together), wrapping past [constant MODLOADER_W].
func _fit_modloader_line() -> void:
	var line := _body.find_child("ModLoaderThanks", true, false) as Label if _body != null else null
	if line == null:
		return
	var font := line.get_theme_font(&"font")
	var wide := font.get_string_size(line.atr(MODLOADER_LINE), HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_SIZE).x
	line.custom_minimum_size = Vector2(minf(ceilf(wide) + 2.0, MODLOADER_W), 0)


func _label(value: String, font: Font, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = value
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	return l


## Built on the first unfold: about a hundred rows and every license text.
func _build_third_party() -> void:
	_third_party_built = true
	for row: Dictionary in component_rows():
		var block := VBoxContainer.new()
		block.add_theme_constant_override("separation", 2)
		block.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var top := HBoxContainer.new()
		top.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top.add_child(_label(String(row.name), UITheme.font_title(), NAME_SIZE, UITheme.TEXT))
		var ids := _label(" / ".join(row.licenses), UITheme.font_body(), TEXT_SIZE, UITheme.TEXT_MUTED)
		ids.autowrap_mode = TextServer.AUTOWRAP_OFF
		ids.size_flags_horizontal = Control.SIZE_SHRINK_END
		top.add_child(ids)
		block.add_child(top)
		var lines := PackedStringArray()
		for c: String in row.copyright:
			lines.append("© " + c)
		block.add_child(_label("\n".join(lines), UITheme.font_body(), TEXT_SIZE, UITheme.TEXT_DIM))
		_third_party.add_child(block)
	var info := Engine.get_license_info()
	for id: String in info:
		_third_party.add_child(HSeparator.new())
		var block := VBoxContainer.new()
		block.name = "License_" + id.validate_node_name()
		block.add_theme_constant_override("separation", 6)
		block.mouse_filter = Control.MOUSE_FILTER_IGNORE
		block.add_child(_label(id, UITheme.font_title(), NAME_SIZE, UITheme.TEXT))
		block.add_child(_label(String(info[id]).strip_edges(), UITheme.font_body(), TEXT_SIZE, UITheme.TEXT_DIM))
		_third_party.add_child(block)


## The add-ons ([constant GAME_COMPONENTS]) then every engine component but
## Godot itself (its license sits above), as {name, copyright, licenses}
## with each copyright line and license id once.
static func component_rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var all: Array = GAME_COMPONENTS.duplicate()
	all.append_array(Engine.get_copyright_info())
	for c: Dictionary in all:
		var name := String(c.get("name", ""))
		if name == "Godot Engine":
			continue
		var copyright := PackedStringArray()
		var licenses := PackedStringArray()
		for part: Dictionary in c.get("parts", []):
			for line: Variant in part.get("copyright", []):
				if not copyright.has(String(line)):
					copyright.append(String(line))
			var id := String(part.get("license", ""))
			if id != "" and not licenses.has(id):
				licenses.append(id)
		out.append({"name": name, "copyright": copyright, "licenses": licenses})
	return out


## Joins hard-wrapped lines so the label wraps to its width; paragraphs and
## the Copyright lines keep their breaks.
static func reflow(text: String) -> String:
	var paragraphs := PackedStringArray()
	for p: String in text.strip_edges().split("\n\n"):
		if p.begins_with("Copyright"):
			paragraphs.append(p)
		else:
			paragraphs.append(" ".join(p.split("\n")))
	return "\n\n".join(paragraphs)


# --------------------------------------------------------------------------
# Third-party fold
# --------------------------------------------------------------------------

func is_fold_open(key: StringName) -> bool:
	return bool((_folds.get(key, {}) as Dictionary).get("open", false))


func is_third_party_open() -> bool:
	return is_fold_open(FOLD_THIRD_PARTY)


func is_thanks_open() -> bool:
	return is_fold_open(FOLD_THANKS)


func set_third_party_open(on: bool, animate: bool = true) -> void:
	set_fold_open(FOLD_THIRD_PARTY, on, animate)


func set_thanks_open(on: bool, animate: bool = true) -> void:
	set_fold_open(FOLD_THANKS, on, animate)


## Unfolds the fold [param key] (THIRD-PARTY LICENSES is built the first
## time) and scrolls its header up to the top of the column; folding it drops
## back to the header.
func set_fold_open(key: StringName, on: bool, animate: bool = true) -> void:
	var fold: Dictionary = _folds.get(key, {})
	if fold.is_empty() or on == bool(fold["open"]):
		return
	fold["open"] = on
	if on and key == FOLD_THIRD_PARTY and not _third_party_built:
		_build_third_party()
	var list := fold["list"] as Control
	var toggle := fold["toggle"] as Control
	list.visible = on
	(fold["mark"] as FoldMark).set_open(on, animate and Juicy.enabled())
	if not animate:
		return
	Sfx.play_ui(&"ui_open" if on else &"ui_close", -14.0)
	if not on:
		return
	if Juicy.enabled():
		list.modulate.a = 0.0
		create_tween().tween_property(list, ^"modulate:a", 1.0, 0.25)
	# The container lays the list out next frame; scroll once it is sized.
	await get_tree().process_frame
	if not bool(fold["open"]):
		return
	var to := mini(int(toggle.position.y + _body.position.y), int(_scroll.get_v_scroll_bar().max_value - _scroll.size.y))
	if _scroll_tween != null and _scroll_tween.is_valid():
		_scroll_tween.kill()
	if not Juicy.enabled():
		_scroll.scroll_vertical = to
		return
	_scroll_tween = create_tween()
	_scroll_tween.tween_property(_scroll, ^"scroll_vertical", to, REVEAL_SECONDS)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


# --------------------------------------------------------------------------
# Drag scrolling
# --------------------------------------------------------------------------

## Left-drag on the column scrolls it (the wheel and the bar are the
## ScrollContainer's own). Events from the text bubble up here.
func drag_input(event: InputEvent) -> void:
	var press := event as InputEventMouseButton
	if press != null and press.button_index == MOUSE_BUTTON_LEFT:
		_drag_from = press.global_position.y if press.pressed else NAN
		_drag_start = _scroll.scroll_vertical
		if press.pressed and _scroll_tween != null and _scroll_tween.is_valid():
			_scroll_tween.kill()
		return
	var motion := event as InputEventMouseMotion
	if motion == null or is_nan(_drag_from):
		return
	if not (motion.button_mask & MOUSE_BUTTON_MASK_LEFT):
		_drag_from = NAN
		return
	_scroll.scroll_vertical = int(_drag_start - (motion.global_position.y - _drag_from))


## The plus on a fold-out's button; it turns a quarter into an X when open
## (as on the title screen's PATCH NOTES).
class FoldMark extends Control:
	var _k := 0.0
	var _tween: Tween

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_open(on: bool, animate: bool) -> void:
		if _tween != null and _tween.is_valid():
			_tween.kill()
		var to := 1.0 if on else 0.0
		if not animate:
			_set_k(to)
			return
		_tween = create_tween()
		_tween.tween_method(_set_k, _k, to, 0.3 if on else 0.2)\
			.set_trans(Tween.TRANS_BACK if on else Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	func _set_k(v: float) -> void:
		_k = v
		queue_redraw()

	func _draw() -> void:
		draw_set_transform(size * 0.5, _k * PI * 0.25)
		HubTile.paint_glyph(self, &"plus", Vector2.ZERO, 7.0, UITheme.TEXT, Color(0, 0, 0, 0))
		draw_set_transform(Vector2.ZERO, 0.0)
