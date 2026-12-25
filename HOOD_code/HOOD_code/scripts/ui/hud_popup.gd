class_name HudPopup
extends PanelContainer

## Top-center HUD card for OBJECTIVE COMPLETE, MISSION / JOB COMPLETE, gang
## respect and promotions. OBJECTIVE COMPLETE plays plain (text and brackets
## only) so a finished mission or job feels bigger than one step.
## A black card unfolds from its middle line, white corner brackets close in,
## a light sweeps round the outline and a sheen crosses the face. Respect rows
## add a rank bar that fills from the old value to the new one.
## UNLOCKED rows (kind "unlock") swap the big line for a framed icon plate
## (the hub tiles' glyph plate, [method HubTile.paint_lock_reveal]: a padlock
## that opens into the feature's glyph or icon) beside the feature name and
## where to find it.
## The HUD owns the queue; this plays one row at a time and emits [signal finished].

signal finished

const WIDTH := 440.0
const HOLD := 2.2
## Outline sweep speed in laps per second, and the tail length as a share of
## the perimeter.
const SWEEP_SPEED := 0.38
const TAIL := 0.2
const TAIL_STEPS := 30
const BRACKET_LEN := 12.0
const BRACKET_W := 2.0
const BRACKET_FROM := 16.0
const BRACKET_TO := 3.0
const FILL_TOP := Color(0.085, 0.085, 0.085, 0.92)
const FILL_BOTTOM := Color(0.0, 0.0, 0.0, 0.92)
const EDGE := Color(1.0, 1.0, 1.0, 0.16)
## Side padding of the card; the title wraps inside WIDTH minus both sides.
const PAD_X := 22
## UNLOCKED card: icon plate side and the gap to the text.
const PLATE := 76.0
const PLATE_GAP := 18
## Padlock-to-glyph reveal on the plate, seconds.
const REVEAL_SECONDS := 1.0
## A "slam" row (HEIST / MISSION STARTED): the card comes in this much wider
## while it unfolds, and the big line shows whole instead of typing in.
const SLAM_FROM_X := 1.35
const SLAM_SECONDS := 0.34

var _kicker: Label
var _kicker_row: HBoxContainer
var _title: Label
var _rule_left: ColorRect
var _rule_right: ColorRect
var _prog: VBoxContainer
var _prog_left: Label
var _prog_right: Label
var _prog_bar: ProgressBar
var _tone: Color = Color.WHITE
var _sweep: float = 0.0
## Sheen position across the face, 0..1; below 0 it is not drawn.
var _sheen: float = -1.0
var _bracket: float = BRACKET_TO
var _tween: Tween
var _playing: bool = false
## OBJECTIVE COMPLETE: text and brackets only, no backdrop, sheen or sweep.
var _plain := false
## Set before the card enters the tree (the HUD uses the defaults; the
## purchase cinematic makes it bigger).
var width := WIDTH
var title_size := 20
var kicker_size := 13
var _sub: Label
# UNLOCKED layout
var _unlock_row: HBoxContainer
var _plate: Control
var _unlock_name: Label
var _unlock_where: Label
var _unlock_blurb: Label
var _glyph: StringName = &""
var _icon: Texture2D
## Plate reveal 0..1 ([method HubTile.paint_lock_reveal]).
var _reveal := 1.0
var _plate_bracket := BRACKET_TO


func _ready() -> void:
	name = "ObjectiveBanner"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_CENTER_TOP)
	offset_left = -width * 0.5
	offset_right = width * 0.5
	offset_top = 64.0
	offset_bottom = 64.0
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_END
	# Fixed width: an autowrapped title would otherwise shrink the card to a
	# narrow, tall column.
	custom_minimum_size = Vector2(width, 0)
	var pad := StyleBoxEmpty.new()
	pad.content_margin_left = PAD_X
	pad.content_margin_right = PAD_X
	pad.content_margin_top = 12
	pad.content_margin_bottom = 14
	add_theme_stylebox_override("panel", pad)
	resized.connect(func() -> void: pivot_offset = size * 0.5)
	_build()


func _build() -> void:
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 6)
	add_child(col)

	var kicker_row := HBoxContainer.new()
	kicker_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	kicker_row.add_theme_constant_override("separation", 10)
	col.add_child(kicker_row)
	_kicker_row = kicker_row
	_rule_left = _rule()
	kicker_row.add_child(_rule_left)
	_kicker = Label.new()
	_kicker.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_kicker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_kicker.add_theme_font_override("font", UITheme.font_title())
	_kicker.add_theme_font_size_override("font_size", kicker_size)
	_kicker.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	# Readable on the plain (backdrop-less) OBJECTIVE COMPLETE card too.
	_kicker.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_kicker.add_theme_constant_override("outline_size", 3)
	kicker_row.add_child(_kicker)
	_rule_right = _rule()
	kicker_row.add_child(_rule_right)

	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# A wrapping label with no width yet measures one word per line, so the very
	# first card came out screen-tall. Give it its width from the start.
	_title.custom_minimum_size = Vector2(width - PAD_X * 2.0, 0.0)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.add_theme_font_override("font", UITheme.font_title())
	_title.add_theme_font_size_override("font_size", title_size)
	_title.add_theme_color_override("font_color", UITheme.TEXT)
	_title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_title.add_theme_constant_override("outline_size", 4)
	col.add_child(_title)

	_sub = Label.new()
	_sub.name = "Sub"
	_sub.visible = false
	_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sub.custom_minimum_size = Vector2(width - PAD_X * 2.0, 0.0)
	_sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sub.add_theme_font_override("font", UITheme.font_title())
	_sub.add_theme_font_size_override("font_size", maxi(12, kicker_size))
	_sub.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	_sub.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_sub.add_theme_constant_override("outline_size", 3)
	col.add_child(_sub)

	_build_unlock(col)

	_prog = VBoxContainer.new()
	_prog.name = "RespectProgress"
	_prog.visible = false
	_prog.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prog.add_theme_constant_override("separation", 4)
	col.add_child(_prog)
	var labels := HBoxContainer.new()
	labels.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prog_left = _rank_label(HORIZONTAL_ALIGNMENT_LEFT, UITheme.TEXT)
	_prog_right = _rank_label(HORIZONTAL_ALIGNMENT_RIGHT, UITheme.TEXT_MUTED)
	labels.add_child(_prog_left)
	labels.add_child(_prog_right)
	_prog.add_child(labels)
	_prog_bar = ProgressBar.new()
	_prog_bar.min_value = 0.0
	_prog_bar.max_value = 1.0
	_prog_bar.step = 0.0
	_prog_bar.show_percentage = false
	_prog_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prog_bar.custom_minimum_size = Vector2(0.0, 8.0)
	_prog_bar.add_theme_stylebox_override("background",
		UITheme.flat(Color(1, 1, 1, 0.06), Color(1, 1, 1, 0.18), 1, 0))
	_prog.add_child(_prog_bar)


## Plate on the left, the feature name and where to find it on the right.
func _build_unlock(col: VBoxContainer) -> void:
	_unlock_row = HBoxContainer.new()
	_unlock_row.name = "Unlock"
	_unlock_row.visible = false
	_unlock_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_unlock_row.add_theme_constant_override("separation", PLATE_GAP)
	col.add_child(_unlock_row)
	_plate = Control.new()
	_plate.name = "Plate"
	_plate.custom_minimum_size = Vector2(PLATE, PLATE)
	_plate.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_plate.draw.connect(_draw_plate)
	_unlock_row.add_child(_plate)
	var text := VBoxContainer.new()
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_theme_constant_override("separation", 4)
	_unlock_row.add_child(text)
	var text_w := width - PAD_X * 2.0 - PLATE - float(PLATE_GAP)
	_unlock_name = Label.new()
	_unlock_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_unlock_name.custom_minimum_size = Vector2(text_w, 0.0)
	_unlock_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_unlock_name.add_theme_font_override("font", UITheme.font_title())
	_unlock_name.add_theme_font_size_override("font_size", title_size + 4)
	_unlock_name.add_theme_color_override("font_color", UITheme.TEXT)
	_unlock_name.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_unlock_name.add_theme_constant_override("outline_size", 4)
	text.add_child(_unlock_name)
	_unlock_blurb = Label.new()
	_unlock_blurb.name = "Blurb"
	_unlock_blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_unlock_blurb.custom_minimum_size = Vector2(text_w, 0.0)
	_unlock_blurb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_unlock_blurb.add_theme_font_override("font", UITheme.font_body())
	_unlock_blurb.add_theme_font_size_override("font_size", maxi(12, kicker_size))
	_unlock_blurb.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	_unlock_blurb.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_unlock_blurb.add_theme_constant_override("outline_size", 3)
	text.add_child(_unlock_blurb)
	_unlock_where = Label.new()
	_unlock_where.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_unlock_where.custom_minimum_size = Vector2(text_w, 0.0)
	_unlock_where.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_unlock_where.add_theme_font_override("font", UITheme.font_title())
	_unlock_where.add_theme_font_size_override("font_size", maxi(12, kicker_size - 1))
	_unlock_where.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
	_unlock_where.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_unlock_where.add_theme_constant_override("outline_size", 3)
	text.add_child(_unlock_where)


## The hub tiles' glyph plate, small: dark face, thin edge, corner brackets
## that close in, and the padlock opening into the glyph (or the row's icon).
func _draw_plate() -> void:
	var r := Rect2(Vector2.ZERO, _plate.size)
	_plate.draw_rect(r, Color(0.02, 0.02, 0.02, 0.85))
	_plate.draw_rect(r.grow(-0.5), UITheme.BORDER_LIT.lerp(UITheme.WINDOW_EDGE, _reveal), false, 1.0)
	HubTile.brackets(_plate, r.grow(_plate_bracket), 9.0, _tone)
	var c := r.get_center()
	var u := _plate.size.x / 3.2
	var ink := Color(0.07, 0.07, 0.07)
	if _icon == null:
		HubTile.paint_lock_reveal(_plate, _glyph, c, u, _reveal, UITheme.TEXT, ink)
		return
	# A picture icon: the padlock opens over a ghost of it, then it fades up.
	HubTile.paint_lock_reveal(_plate, &"", c, u, minf(_reveal, 0.62), UITheme.TEXT, ink)
	var a := clampf((_reveal - 0.4) / 0.4, 0.0, 1.0)
	var side := u * 2.4 * lerpf(0.7, 1.0, HubTile.ease_back(a))
	var tex := _icon.get_size()
	var fit := side / maxf(tex.x, tex.y)
	var box := Rect2(c - tex * fit * 0.5, tex * fit)
	_plate.draw_texture_rect(_icon, box, false, Color(1, 1, 1, maxf(0.13, a)))


func _rule() -> ColorRect:
	var line := ColorRect.new()
	line.custom_minimum_size = Vector2(0, 1)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


func _rank_label(align: HorizontalAlignment, color: Color) -> Label:
	var label := Label.new()
	label.horizontal_alignment = align
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_override("font", UITheme.font_title())
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", color)
	return label


func is_playing() -> bool:
	return _playing


## Plays one card. [param row]: title (kicker line), body (big line), tone
## (Color), optional sub (small line under the body), hold (seconds), plain
## (no card or sweep) and optional respect steps ({left, right, from, to}).
## kind "unlock": body is the feature name, sub where it lives, and glyph
## ([method HubTile.paint_glyph]) or icon (texture path) fills the plate.
## An empty title drops the kicker row; slam (the HEIST / MISSION STARTED
## card) brings the card in wide ([constant SLAM_FROM_X]) with the big line
## already whole.
func play(row: Dictionary) -> void:
	_playing = true
	var tone: Color = row.get("tone", Color.WHITE)
	_tone = tone
	_plain = bool(row.get("plain", false))
	var unlock := StringName(row.get("kind", &"")) == &"unlock"
	var slam := bool(row.get("slam", false))
	_kicker.text = String(row.get("title", "OBJECTIVE COMPLETE"))
	_kicker_row.visible = not _kicker.text.is_empty()
	_kicker.add_theme_color_override("font_color", _tone.lerp(UITheme.TEXT_DIM, 0.35))
	_rule_left.color = Color(_tone, 0.35)
	_rule_right.color = Color(_tone, 0.35)
	_title.text = String(row.get("body", ""))
	var sub := String(row.get("sub", "")).strip_edges()
	_sub.text = sub
	_sub.visible = not sub.is_empty() and not unlock
	_title.visible = not unlock
	_unlock_row.visible = unlock
	var typed := _title
	if unlock:
		typed = _unlock_name
		_unlock_name.text = _title.text
		_unlock_where.text = where_line(sub)
		_unlock_where.visible = not sub.is_empty()
		var blurb := String(row.get("blurb", "")).strip_edges()
		_unlock_blurb.text = blurb
		_unlock_blurb.visible = not blurb.is_empty()
		_glyph = StringName(row.get("glyph", &""))
		_icon = null
		var icon_path := String(row.get("icon", ""))
		if not icon_path.is_empty() and ResourceLoader.exists(icon_path):
			_icon = load(icon_path) as Texture2D
		_set_reveal(0.0)
		_set_plate_bracket(BRACKET_FROM)
	var steps: Array = row.get("steps", [])
	_prog.visible = not steps.is_empty()
	if not steps.is_empty():
		_show_step(steps[0] as Dictionary)
		_prog_bar.add_theme_stylebox_override("fill", UITheme.flat(_tone, _tone, 0, 0))
	_title.size = Vector2(width - PAD_X * 2.0, 0.0)
	_fit()
	_fit.call_deferred()

	visible = true
	modulate.a = 0.0
	scale = Vector2(SLAM_FROM_X if slam else 1.0, 0.08)
	typed.visible_ratio = 1.0 if slam else 0.0
	_sheen = -1.0
	_sweep = 0.0
	_set_bracket(BRACKET_FROM)

	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, ^"modulate:a", 1.0, 0.12)
	_tween.parallel().tween_property(self, ^"scale", Vector2.ONE, SLAM_SECONDS if slam else 0.24)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.parallel().tween_method(_set_bracket, BRACKET_FROM, BRACKET_TO, 0.32)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var type_time := clampf(float(typed.text.length()) * 0.02, 0.18, 0.55)
	_tween.tween_property(typed, ^"visible_ratio", 1.0, type_time)
	_tween.parallel().tween_method(_set_sheen, 0.0, 1.0, 0.75)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	if unlock:
		# The plate's padlock opens into the icon while the name types in; its
		# brackets close a beat after the card's.
		_tween.parallel().tween_method(_set_reveal, 0.0, 1.0, REVEAL_SECONDS)
		_tween.parallel().tween_method(_set_plate_bracket, BRACKET_FROM, BRACKET_TO, 0.4)\
			.set_delay(0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if steps.is_empty():
		_tween.tween_interval(float(row.get("hold", HOLD)))
	else:
		var fill_seconds := 1.0 if steps.size() == 1 else 0.7
		for raw: Variant in steps:
			var step := raw as Dictionary
			_tween.tween_callback(_show_step.bind(step))
			_tween.tween_property(_prog_bar, ^"value", float(step.get("to", 0.0)),
				fill_seconds).from(float(step.get("from", 0.0)))\
				.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			_tween.tween_interval(0.15)
		_tween.tween_interval(1.3)
	_tween.tween_property(self, ^"modulate:a", 0.0, 0.22)
	_tween.parallel().tween_property(self, ^"scale", Vector2(1.0, 0.08), 0.22)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.tween_callback(_done)


## Shrinks the card to its content: a free-floating panel never shrinks back
## on its own after a tall layout pass.
func _fit() -> void:
	size = Vector2(width, 0)
	pivot_offset = size * 0.5


## Drops the current card and anything it was waiting on.
func stop() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_playing = false
	visible = false


func _done() -> void:
	_playing = false
	visible = false
	finished.emit()


func _show_step(step: Dictionary) -> void:
	_prog_left.text = String(step.get("left", ""))
	_prog_right.text = String(step.get("right", ""))
	_prog_bar.value = float(step.get("from", 0.0))


func _set_bracket(value: float) -> void:
	_bracket = value
	queue_redraw()


func _set_reveal(value: float) -> void:
	_reveal = value
	_plate.queue_redraw()


func _set_plate_bracket(value: float) -> void:
	_plate_bracket = value
	_plate.queue_redraw()


## "Mission Planner > PLAN A HEIST" -> "MISSION PLANNER  >  PLAN A HEIST".
static func where_line(where: String) -> String:
	var parts := PackedStringArray()
	for part: String in where.split(">", false):
		if not part.strip_edges().is_empty():
			parts.append(Loc.upper(Loc.text(part.strip_edges())))
	return "  >  ".join(parts)


func _set_sheen(value: float) -> void:
	_sheen = value
	queue_redraw()


func _process(delta: float) -> void:
	if not _playing or _plain or not is_visible_in_tree():
		return
	_sweep = fmod(_sweep + delta * SWEEP_SPEED, 1.0)
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w <= 0.0 or h <= 0.0:
		return
	if _plain:
		paint_brackets(self, w, h, _bracket, _tone)
		return
	paint_card(self, w, h)
	paint_sheen(self, w, h, _sheen)
	paint_sweep(self, w, h, _sweep, _tone)
	paint_brackets(self, w, h, _bracket, _tone)


## The card face: black gradient and a faint edge. The heist summary uses
## the same look, scaled up; the title screen's news card passes a lower
## [param alpha] (half see-through).
static func paint_card(canvas: CanvasItem, w: float, h: float, alpha: float = FILL_TOP.a) -> void:
	var top := Color(FILL_TOP, alpha)
	var bottom := Color(FILL_BOTTOM, alpha)
	canvas.draw_polygon(
		PackedVector2Array([Vector2.ZERO, Vector2(w, 0), Vector2(w, h), Vector2(0, h)]),
		PackedColorArray([top, top, bottom, bottom]))
	canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), EDGE, false, 1.0)


## A soft diagonal band that crosses the face once as the card opens
## ([param sheen] 0..1; outside that it is not drawn).
static func paint_sheen(canvas: CanvasItem, w: float, h: float, sheen: float) -> void:
	if sheen < 0.0 or sheen > 1.0:
		return
	var band := clampf(w * 0.12, 56.0, 220.0)
	var lean := band * 0.43
	if w < band + lean + 2.0:
		return
	# Stays inside the card the whole way; the fade hides both ends.
	var x := lerpf(0.0, w - band - lean, sheen)
	var glow := Color(1, 1, 1, 0.1 * sin(PI * sheen))
	var clear := Color(1, 1, 1, 0.0)
	var half := band * 0.5
	canvas.draw_polygon(
		PackedVector2Array([Vector2(x + lean, 0), Vector2(x + lean + half, 0),
			Vector2(x + half, h), Vector2(x, h)]),
		PackedColorArray([clear, glow, glow, clear]))
	canvas.draw_polygon(
		PackedVector2Array([Vector2(x + lean + half, 0), Vector2(x + lean + band, 0),
			Vector2(x + band, h), Vector2(x + half, h)]),
		PackedColorArray([glow, clear, clear, glow]))


## Two bright heads chase each other round the outline with fading tails
## ([param sweep] 0..1 is the lap position). [param alpha] fades the whole
## sweep (the slot machine screen fades its win / lose sweep out) and
## [param width] sets the line.
static func paint_sweep(canvas: CanvasItem, w: float, h: float, sweep: float, tone: Color,
		alpha: float = 1.0, width: float = 2.0) -> void:
	var perimeter := 2.0 * (w + h)
	var step := perimeter * TAIL / float(TAIL_STEPS)
	for lap: float in [0.0, 0.5]:
		var head := fmod(sweep + lap, 1.0) * perimeter
		for k in TAIL_STEPS:
			var a := pow(1.0 - float(k) / float(TAIL_STEPS), 1.6)
			var p0 := _edge_point(head - float(k) * step, w, h)
			var p1 := _edge_point(head - float(k + 1) * step, w, h)
			canvas.draw_line(p0, p1, Color(tone, a * 0.95 * alpha), width)
		var tip := _edge_point(head, w, h)
		canvas.draw_circle(tip, 1.75 * width, Color(tone, 0.22 * alpha))
		canvas.draw_circle(tip, 0.8 * width, Color(tone, 0.95 * alpha))


## Point at distance [param d] clockwise round the card from the top-left corner.
static func _edge_point(d: float, w: float, h: float) -> Vector2:
	var perimeter := 2.0 * (w + h)
	d = fposmod(d, perimeter)
	if d < w:
		return Vector2(d, 0.0)
	d -= w
	if d < h:
		return Vector2(w, d)
	d -= h
	if d < w:
		return Vector2(w - d, h)
	d -= w
	return Vector2(0.0, h - d)


## Corner brackets [param offset] px outside the card. Small cards (the save
## note, pickup cards) pass a shorter [param length]; the title screen's news
## card a longer, [param thickness] 3 one (the title dock's corners).
static func paint_brackets(canvas: CanvasItem, w: float, h: float, offset: float, tone: Color,
		length: float = BRACKET_LEN, thickness: float = BRACKET_W) -> void:
	var o := offset
	var l := length
	var t := thickness
	var x0 := -o
	var y0 := -o
	var x1 := w + o
	var y1 := h + o
	canvas.draw_rect(Rect2(x0, y0, l, t), tone)
	canvas.draw_rect(Rect2(x0, y0, t, l), tone)
	canvas.draw_rect(Rect2(x1 - l, y0, l, t), tone)
	canvas.draw_rect(Rect2(x1 - t, y0, t, l), tone)
	canvas.draw_rect(Rect2(x0, y1 - t, l, t), tone)
	canvas.draw_rect(Rect2(x0, y1 - l, t, l), tone)
	canvas.draw_rect(Rect2(x1 - l, y1 - t, l, t), tone)
	canvas.draw_rect(Rect2(x1 - t, y1 - l, t, l), tone)
