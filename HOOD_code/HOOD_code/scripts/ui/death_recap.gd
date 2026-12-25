class_name DeathRecap
extends Control

## Full-screen recap: huge title, then an item list fades in. Defaults to the
## death flavour ("YOU'RE COOKED" / lost items); `configure()` re-skins it for
## other moments such as the green "HEIST COMPLETED" delivery recap or the red
## "HEIST FAILED" card.

## The card has been dismissed (auto-hide ran out, or `hide_now()` was called).
signal finished

const TITLE_TEXT := "YOU'RE COOKED"
const WASH_ALPHA := 0.3
const HEADER_TEXT := "Lost items:"
const TITLE_COLOR := Color(0.96, 0.18, 0.16)
const TITLE_SECONDS := 0.95
const HEADER_SECONDS := 0.32
const ROW_STAGGER := 0.2
const HOLD_SECONDS := 2.4
const EMPTY_HOLD := 2.0

var _wash: ColorRect
var _stack: VBoxContainer
var _title: Label
var _header: Label
var _scroller: ScrollContainer
var _list: VBoxContainer
var _tween: Tween
var _playing: bool = false
var _title_text: String = TITLE_TEXT
var _header_text: String = HEADER_TEXT
var _title_color: Color = TITLE_COLOR
var _auto_hide: bool = false
var _wash_alpha: float = WASH_ALPHA
var _empty_text: String = "Nothing."


## Re-skin the recap. Call before `play()`. `auto_hide` makes the overlay
## dismiss itself once the list has finished fading in (used for success
## recaps where nobody else will call `hide_now()`). `wash_alpha` darkens the
## backdrop for cards that should own the whole screen.
func configure(title: String, header: String, color: Color, auto_hide: bool = false,
		wash_alpha: float = WASH_ALPHA) -> void:
	_title_text = title
	_header_text = header
	_title_color = color
	_auto_hide = auto_hide
	_wash_alpha = wash_alpha
	if _title != null:
		_title.text = _title_text
		_title.add_theme_color_override("font_color", _title_color)
	if _header != null:
		_header.text = _header_text
	if _wash != null:
		_wash.color = Color(0.0, 0.0, 0.0, _wash_alpha)


static func duration_for(lost_count: int) -> float:
	if lost_count <= 0:
		return TITLE_SECONDS + HEADER_SECONDS + EMPTY_HOLD
	return TITLE_SECONDS + HEADER_SECONDS + ROW_STAGGER * float(lost_count) + HOLD_SECONDS


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	visible = false
	_build()


func _build() -> void:
	_wash = ColorRect.new()
	_wash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wash.color = Color(0.0, 0.0, 0.0, _wash_alpha)
	add_child(_wash)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	_stack = VBoxContainer.new()
	_stack.alignment = BoxContainer.ALIGNMENT_CENTER
	_stack.add_theme_constant_override("separation", 14)
	_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stack.custom_minimum_size = Vector2(920, 0)
	center.add_child(_stack)

	var title_host := Control.new()
	title_host.custom_minimum_size = Vector2(920, 96)
	title_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stack.add_child(title_host)

	_title = Label.new()
	_title.name = "DeathTitle"
	_title.text = _title_text
	_title.set_anchors_preset(Control.PRESET_FULL_RECT)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.add_theme_font_override("font", UIThemeClassic.font_title())
	_title.add_theme_font_size_override("font_size", 78)
	_title.add_theme_color_override("font_color", _title_color)
	_title.add_theme_color_override("font_outline_color", Color(0.02, 0.0, 0.0, 1.0))
	_title.add_theme_constant_override("outline_size", 14)
	_title.resized.connect(_center_title_pivot)
	title_host.add_child(_title)

	_header = Label.new()
	_header.text = _header_text
	_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header.add_theme_font_override("font", UIThemeClassic.font_title())
	_header.add_theme_font_size_override("font_size", 22)
	_header.add_theme_color_override("font_color", UIThemeClassic.TEXT)
	_header.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_header.add_theme_constant_override("outline_size", 6)
	_stack.add_child(_header)

	_scroller = ScrollContainer.new()
	_scroller.custom_minimum_size = Vector2(920, 48)
	_scroller.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroller.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stack.add_child(_scroller)

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroller.add_child(_list)


func is_playing() -> bool:
	return _playing


## `header` and `empty_text` override the configured wording for this one play
## (e.g. "Your gear is safe." when nothing was taken).
func play(lost: Array, header: String = "", empty_text: String = "") -> void:
	_playing = true
	visible = true
	modulate.a = 1.0
	_clear_rows()
	_header.text = header if not header.is_empty() else _header_text
	_empty_text = empty_text if not empty_text.is_empty() else "Nothing."
	_header.modulate.a = 0.0
	_title.modulate.a = 0.0
	_title.scale = Vector2(0.22, 0.22)
	_center_title_pivot()

	var rows: Array[Control] = []
	var stacks := _normalize(lost)
	if stacks.is_empty():
		rows.append(_make_empty_row())
	else:
		for entry: Dictionary in stacks:
			rows.append(_make_item_row(
				StringName(str(entry.get("id", ""))),
				int(entry.get("count", 0))))
	for row: Control in rows:
		row.modulate.a = 0.0
		_list.add_child(row)
	if _scroller != null:
		_scroller.custom_minimum_size = Vector2(920.0, clampf(float(rows.size()) * 46.0, 40.0, 360.0))

	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.set_parallel(true)
	_tween.tween_property(_title, ^"modulate:a", 1.0, 0.22)
	_tween.tween_property(_title, ^"scale", Vector2(1.08, 1.08), TITLE_SECONDS * 0.72)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.set_parallel(false)
	_tween.tween_property(_title, ^"scale", Vector2.ONE, 0.18)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_property(_header, ^"modulate:a", 1.0, HEADER_SECONDS)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	for row: Control in rows:
		_tween.tween_property(row, ^"modulate:a", 1.0, ROW_STAGGER)\
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if _auto_hide:
		_tween.tween_interval(HOLD_SECONDS if not stacks.is_empty() else EMPTY_HOLD)
		_tween.tween_property(self, ^"modulate:a", 0.0, 0.4)
		_tween.tween_callback(func() -> void:
			hide_now()
			modulate.a = 1.0)


func hide_now() -> void:
	var was_playing := _playing
	_playing = false
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null
	visible = false
	_clear_rows()
	if was_playing:
		finished.emit()


func _center_title_pivot() -> void:
	var sz := _title.size
	if sz.x < 4.0:
		sz = _title.custom_minimum_size
	_title.pivot_offset = sz * 0.5


func _clear_rows() -> void:
	if _list == null:
		return
	for child: Node in _list.get_children():
		child.queue_free()


func _normalize(lost: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry: Variant in lost:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = entry
		var id := StringName(str(row.get("id", "")))
		var amount := int(row.get("count", 0))
		if id == &"" or amount <= 0:
			continue
		out.append({"id": id, "count": amount})
	return out


func _make_empty_row() -> Control:
	var label := Label.new()
	label.text = _empty_text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_override("font", UIThemeClassic.font_body())
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", UIThemeClassic.TEXT_DIM)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	label.add_theme_constant_override("outline_size", 4)
	return label


func _make_item_row(id: StringName, count: int) -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(36, 36)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture = ItemDB.icon(id)
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)

	var name_l := Label.new()
	name_l.text = ItemDB.display_name(id)
	name_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_l.add_theme_font_override("font", UIThemeClassic.font_body())
	name_l.add_theme_font_size_override("font_size", 20)
	name_l.add_theme_color_override("font_color", UIThemeClassic.TEXT)
	name_l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	name_l.add_theme_constant_override("outline_size", 5)
	row.add_child(name_l)

	var amount := Label.new()
	var cash_like := GameState.is_cash(id) or id == &"money_bag"
	amount.text = GameState.format_money(count) if cash_like else "x%d" % count
	amount.mouse_filter = Control.MOUSE_FILTER_IGNORE
	amount.add_theme_font_override("font", UIThemeClassic.font_title())
	amount.add_theme_font_size_override("font_size", 20)
	amount.add_theme_color_override("font_color",
		UIThemeClassic.MONEY if cash_like else UIThemeClassic.ACCENT)
	amount.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	amount.add_theme_constant_override("outline_size", 5)
	row.add_child(amount)
	return row
