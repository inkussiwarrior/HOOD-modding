class_name ToastCard
extends Control

## The top toast over windows and on the title screen ([method UIManager.toast]
## when the crosshair line can't show): a small [HudPopup] card. It unfolds
## from its middle line, white corner brackets close in, a sheen crosses it,
## it holds, then folds away and frees itself. Only the text carries the tone
## (good / warn / error); the card has no coloured outline. In a session a
## green one never comes here (it waits for the crosshair line) and the rest
## keep under the HUD's objective card.

const FONT_SIZE := 15
const PAD := Vector2(16.0, 9.0)
## Longer lines wrap at this width.
const MAX_WIDTH := 520.0
const FOLD_SECONDS := 0.22

var _label: Label
var _tone := Color.WHITE
var _bracket := HudPopup.BRACKET_FROM
var _sheen := -1.0


## [param text] in [param tone], up for [param seconds] after it opens.
func setup(text: String, tone: Color, seconds: float) -> void:
	_tone = tone
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label = Label.new()
	_label.text = text
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.apply_label(_label, true)
	_label.add_theme_font_size_override(&"font_size", FONT_SIZE)
	_label.add_theme_color_override(&"font_color", tone)
	_label.add_theme_constant_override(&"outline_size", 0)
	var font := _label.get_theme_font(&"font")
	var text_w := 120.0
	if font != null:
		text_w = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	if text_w > MAX_WIDTH:
		_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text_w = MAX_WIDTH
	_label.custom_minimum_size.x = ceilf(text_w) + 2.0
	_label.position = PAD
	add_child(_label)
	var box := _label.get_combined_minimum_size()
	_label.size = box
	custom_minimum_size = (box + PAD * 2.0).round()
	size = custom_minimum_size
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	resized.connect(func() -> void: pivot_offset = size * 0.5)
	pivot_offset = size * 0.5
	_play(seconds)


func _play(seconds: float) -> void:
	modulate.a = 0.0
	scale = Vector2(1.0, 0.08)
	var t := create_tween()
	t.tween_property(self, ^"modulate:a", 1.0, 0.12)
	t.parallel().tween_property(self, ^"scale", Vector2.ONE, 0.24) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.parallel().tween_method(_set_bracket, HudPopup.BRACKET_FROM, HudPopup.BRACKET_TO, 0.32) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.parallel().tween_method(_set_sheen, 0.0, 1.0, 0.75) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.tween_interval(maxf(0.6, seconds))
	t.tween_property(self, ^"modulate:a", 0.0, FOLD_SECONDS)
	t.parallel().tween_property(self, ^"scale", Vector2(1.0, 0.08), FOLD_SECONDS) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	t.tween_callback(queue_free)


## The line it shows (smoke).
func text() -> String:
	return _label.text if _label != null else ""


func _set_bracket(value: float) -> void:
	_bracket = value
	queue_redraw()


func _set_sheen(value: float) -> void:
	_sheen = value
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	HudPopup.paint_card(self, w, h)
	HudPopup.paint_sheen(self, w, h, _sheen)
	HudPopup.paint_brackets(self, w, h, _bracket, Color(UITheme.TEXT, 0.9), HudPopup.BRACKET_LEN * 0.67)
