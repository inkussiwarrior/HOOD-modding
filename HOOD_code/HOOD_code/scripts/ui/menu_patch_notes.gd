class_name MenuPatchNotes
extends Control

## The title screen's PATCH NOTES ([code]main_menu.gd[/code]), under the news
## card ([MenuNewsCard]) and in its face: the half see-through card with the
## dock's white corner brackets ([method MenuNewsCard.paint_face]). A click
## unfolds the button itself down and a little wider into a scrolling list of
## patches; its plus turns into an X, and a second click folds it back.
##
## The patches live in [constant DATA_PATH] (hand-edited, newest first):
## [code][{"version", "date" (YYYY-MM-DD), "title", "points": [..]}, ..][/code].
## It slides in with the news card and steps aside under the same windows.

const DATA_PATH := "res://data/patch_notes.json"
## Closed, it lines up under the news card.
const CLOSED_W := MenuNewsCard.WIDTH
const OPEN_W := 400.0
const HEAD_H := 46.0
const PAD := MenuNewsCard.PAD
## Gap under the news card.
const GAP := 18.0
const MAX_H := 640.0
const MIN_LIST_H := 140.0
const OPEN_SECONDS := 0.34
const CLOSE_SECONDS := 0.22
## Brackets close in this far on hover.
const HOVER_PULL := 2.5
## How fast the button follows the news card's bottom edge (exp rate).
const FOLLOW_RATE := 14.0
const MONTHS: Array[String] = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN",
	"JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]

## The menu's news card; the button sits under it while it shows.
var news: MenuNewsCard

var _patches: Array[Dictionary] = []
var _head: Button
var _title: Label
var _version: Label
var _body: Control
var _rule: ColorRect
var _scroll: ScrollContainer
var _list: VBoxContainer
var _open := false
## 0 closed button .. 1 open panel.
var _k := 0.0
var _k_tween: Tween
var _hot := 0.0
var _hot_tween: Tween
var _menu_open := false
var _showing := false
var _tween: Tween
var _bracket := MenuNewsCard.BRACKET_TO
var _sheen := -1.0
var _top := MenuNewsCard.MARGIN.y
var _laid := Vector3(-1, -1, -1)


func _ready() -> void:
	name = "PatchNotes"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 0.0
	_patches = load_patches()
	_build()
	_layout(true)
	set_process(false)


## The patches in [param path], in file order (newest first), as
## {version, date, title, points: PackedStringArray}. A broken file warns
## (with the line) and gives none.
static func load_patches(path: String = DATA_PATH) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_warning("Patch notes: %s is missing or empty." % path)
		return out
	var json := JSON.new()
	if json.parse(text) != OK:
		push_warning("Patch notes: %s line %d: %s" % [path, json.get_error_line(), json.get_error_message()])
		return out
	if not json.data is Array:
		push_warning("Patch notes: %s must be a list of patches." % path)
		return out
	for row: Variant in json.data:
		if not row is Dictionary:
			continue
		var d := row as Dictionary
		var points := PackedStringArray()
		var raw: Variant = d.get("points", [])
		if raw is Array:
			for p: Variant in raw:
				points.append(str(p))
		out.append({
			"version": str(d.get("version", "")),
			"date": str(d.get("date", "")),
			"title": str(d.get("title", "")),
			"points": points,
		})
	return out


## "2026-10-27" -> "OCT 27"; anything else as written.
static func short_date(date: String) -> String:
	var parts := date.split("-")
	if parts.size() != 3 or not parts[1].is_valid_int():
		return date
	var m := parts[1].to_int()
	if m < 1 or m > 12:
		return date
	return "%s %d" % [MONTHS[m - 1], parts[2].to_int()]


func patches() -> Array[Dictionary]:
	return _patches


func _build() -> void:
	_head = Button.new()
	_head.name = "PatchNotesButton"
	_head.flat = true
	_head.focus_mode = Control.FOCUS_NONE
	_head.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var clear := StyleBoxEmpty.new()
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		_head.add_theme_stylebox_override(state, clear)
	_head.pressed.connect(toggle)
	_head.mouse_entered.connect(_hover.bind(true))
	_head.mouse_exited.connect(_hover.bind(false))
	add_child(_head)

	_title = Label.new()
	_title.name = "PatchNotesTitle"
	_title.text = "PATCH NOTES"
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.add_theme_font_override("font", UIThemeLegacy.font_title())
	_title.add_theme_font_size_override("font_size", UIThemeLegacy.FONT_MD)
	_head.add_child(_title)

	_version = Label.new()
	_version.name = "LatestVersion"
	_version.text = "v" + String(_patches[0].version) if not _patches.is_empty() else ""
	_version.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_version.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_version.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_version.add_theme_font_override("font", UIThemeLegacy.font_title())
	_version.add_theme_font_size_override("font_size", UIThemeLegacy.FONT_SM)
	_version.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_head.add_child(_version)

	# The list unfolds inside a clip the size of the card; the scroll itself
	# keeps its open size, so nothing re-wraps while the card grows.
	_body = Control.new()
	_body.name = "Body"
	_body.clip_contents = true
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_body)
	_rule = ColorRect.new()
	_rule.color = Color(1, 1, 1, 0.16)
	_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(_rule)
	_scroll = ScrollContainer.new()
	_scroll.name = "PatchScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_style_scrollbar(_scroll.get_v_scroll_bar())
	_body.add_child(_scroll)
	# Room between the text and the scroll bar.
	var room := MarginContainer.new()
	room.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	room.mouse_filter = Control.MOUSE_FILTER_IGNORE
	room.add_theme_constant_override("margin_right", 12)
	_scroll.add_child(room)
	_list = VBoxContainer.new()
	_list.name = "PatchList"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 14)
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	room.add_child(_list)
	for i in _patches.size():
		if i > 0:
			var line := ColorRect.new()
			line.color = Color(1, 1, 1, 0.08)
			line.custom_minimum_size = Vector2(0, 1)
			line.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_list.add_child(line)
		_list.add_child(_patch_block(_patches[i]))


## One patch: the version (amber) and date, the title, then a square bullet per point.
func _patch_block(row: Dictionary) -> Control:
	var block := VBoxContainer.new()
	block.name = "Patch_" + String(row.version).replace(".", "_")
	block.add_theme_constant_override("separation", 5)
	block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	block.add_child(top)
	var ver := _text("v" + String(row.version), UIThemeLegacy.font_title(), UIThemeLegacy.FONT_MD,
		UIThemeLegacy.ACCENT)
	ver.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(ver)
	top.add_child(_text(short_date(String(row.date)), UIThemeLegacy.font_title(), UIThemeLegacy.FONT_SM,
		Color(1, 1, 1, 0.45)))
	if not String(row.title).is_empty():
		var title := _text(String(row.title).to_upper(), UIThemeLegacy.font_title(), UIThemeLegacy.FONT_MD,
			Color.WHITE)
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		block.add_child(title)
	for point: String in row.points:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 8)
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_child(Bullet.new())
		var text := _text(point, UIThemeLegacy.font_body(), UIThemeLegacy.FONT_MD, Color(1, 1, 1, 0.86))
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(text)
		block.add_child(line)
	return block


func _text(value: String, font: Font, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = value
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	return l


## A thin white bar on a clear track, in the card's see-through look.
func _style_scrollbar(bar: VScrollBar) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.05)
	track.content_margin_left = 2
	track.content_margin_right = 2
	bar.add_theme_stylebox_override("scroll", track)
	bar.add_theme_stylebox_override("scroll_focus", track)
	for state: Array in [["grabber", 0.35], ["grabber_highlight", 0.6], ["grabber_pressed", 0.9]]:
		var grab := StyleBoxFlat.new()
		grab.bg_color = Color(1, 1, 1, float(state[1]))
		bar.add_theme_stylebox_override(String(state[0]), grab)


# --------------------------------------------------------------------------
# Open / fold
# --------------------------------------------------------------------------

func is_panel_open() -> bool:
	return _open


## Settled: fully open or fully folded.
func is_settled() -> bool:
	return is_equal_approx(_k, 1.0 if _open else 0.0)


func toggle() -> void:
	set_panel_open(not _open)


func set_panel_open(on: bool, animate: bool = true) -> void:
	if _open == on:
		return
	_open = on
	if _k_tween != null and _k_tween.is_valid():
		_k_tween.kill()
	if animate:
		Sfx.play_ui(&"ui_open" if on else &"ui_close", -14.0)
	if on:
		_scroll.scroll_vertical = 0
	if not animate or not Juicy.enabled() or not visible:
		_set_k(1.0 if on else 0.0)
		return
	_k_tween = create_tween()
	if on:
		_k_tween.tween_method(_set_k, _k, 1.0, OPEN_SECONDS)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_k_tween.parallel().tween_method(_set_bracket, MenuNewsCard.BRACKET_FROM, MenuNewsCard.BRACKET_TO, 0.32)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_k_tween.tween_method(_set_sheen, 0.0, 1.0, 0.75)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	else:
		_k_tween.tween_method(_set_k, _k, 0.0, CLOSE_SECONDS)\
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)


func _set_k(v: float) -> void:
	_k = v
	_layout()
	queue_redraw()


func _hover(on: bool) -> void:
	if on:
		Sfx.play_ui(&"ui_menu_hover", -16.0)
	if _hot_tween != null and _hot_tween.is_valid():
		_hot_tween.kill()
	if not Juicy.enabled():
		_set_hot(1.0 if on else 0.0)
		return
	_hot_tween = create_tween()
	_hot_tween.tween_method(_set_hot, _hot, 1.0 if on else 0.0, 0.16 if on else 0.12)\
		.set_trans(Tween.TRANS_BACK if on else Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _set_hot(v: float) -> void:
	_hot = v
	_paint_head()
	queue_redraw()


func _set_bracket(v: float) -> void:
	_bracket = v
	queue_redraw()


func _set_sheen(v: float) -> void:
	_sheen = v
	queue_redraw()


# --------------------------------------------------------------------------
# Main menu
# --------------------------------------------------------------------------

## The main menu opened ([code]main_menu.gd[/code]).
func menu_opened() -> void:
	_menu_open = true
	set_panel_open(false, false)
	set_process(true)
	_refresh()


## The main menu closed (a session started, or quit).
func menu_closed() -> void:
	_menu_open = false
	set_process(false)
	set_panel_open(false, false)
	_hide_now()


func is_showing() -> bool:
	return _showing


func _process(delta: float) -> void:
	_refresh()
	if not _showing:
		return
	var want := _rest_top()
	if absf(want - _top) > 0.5:
		_top = lerpf(want, _top, exp(-FOLLOW_RATE * delta))
		_layout()
	elif _top != want:
		_top = want
		_layout()


func _refresh() -> void:
	var want := _menu_open and not MenuNewsCard.menu_covered(get_parent() as JuicyWindow, &"notes")
	if want and not _showing:
		_play_in()
	elif not want and _showing:
		_hide_now()


## Under the news card while it shows, else where the card would sit.
func _rest_top() -> float:
	if news != null and news.is_showing():
		return news.offset_top + news.size.y + GAP
	return MenuNewsCard.MARGIN.y


func _play_in() -> void:
	_showing = true
	visible = true
	_top = _rest_top()
	_layout(true)
	pivot_offset = size * 0.5
	if _tween != null and _tween.is_valid():
		_tween.kill()
	if not Juicy.enabled():
		modulate.a = 1.0
		scale = Vector2.ONE
		_set_bracket(MenuNewsCard.BRACKET_TO)
		return
	_sheen = -1.0
	_tween = MenuNewsCard.entry_tween(self, _set_bracket, _set_sheen)


func _hide_now() -> void:
	_showing = false
	if _tween != null and _tween.is_valid():
		_tween.kill()
	visible = false
	modulate.a = 1.0
	scale = Vector2.ONE
	_hot = 0.0
	_layout(true)


# --------------------------------------------------------------------------
# Layout and look
# --------------------------------------------------------------------------

## Open height: down to the bottom margin, within [constant MAX_H].
func _open_height() -> float:
	var view := get_viewport_rect().size.y if is_inside_tree() else 1080.0
	return clampf(view - _top - MenuNewsCard.MARGIN.y, HEAD_H + MIN_LIST_H, MAX_H)


func _layout(force: bool = false) -> void:
	var k := maxf(_k, 0.0)
	var w := lerpf(CLOSED_W, OPEN_W, minf(k, 1.0))
	var full := _open_height()
	var h := maxf(lerpf(HEAD_H, full, k), HEAD_H)
	var key := Vector3(w, h, _top)
	if not force and key.is_equal_approx(_laid):
		return
	_laid = key
	offset_right = -MenuNewsCard.MARGIN.x
	offset_left = -MenuNewsCard.MARGIN.x - w
	offset_top = _top
	offset_bottom = _top + h
	_head.position = Vector2.ZERO
	_head.size = Vector2(w, HEAD_H)
	var glyph_room := 30.0
	_title.position = Vector2(PAD, 0)
	_title.size = Vector2(w * 0.6, HEAD_H)
	_version.position = Vector2(w - PAD - glyph_room - 120.0, 0)
	_version.size = Vector2(120.0, HEAD_H)
	_body.position = Vector2(0, HEAD_H)
	_body.size = Vector2(w, h - HEAD_H)
	_body.visible = k > 0.01
	# Pinned to the right edge at the open width: the card widens to the left.
	var inner := OPEN_W - PAD * 2.0
	_rule.position = Vector2(w - PAD - inner, 0)
	_rule.size = Vector2(inner, 1)
	_scroll.position = Vector2(w - PAD - inner, 10)
	_scroll.size = Vector2(inner + PAD * 0.5, full - HEAD_H - 10.0 - PAD * 0.7)
	_body.modulate.a = smoothstep(0.35, 1.0, clampf(k, 0.0, 1.0))
	_paint_head()
	queue_redraw()


## Title amber while hovered or open; the version fades out as it opens.
func _paint_head() -> void:
	var lit := maxf(_hot, clampf(_k, 0.0, 1.0))
	_title.add_theme_color_override("font_color", Color(1, 1, 1, 0.9).lerp(UIThemeLegacy.ACCENT, lit))
	_version.modulate.a = 1.0 - clampf(_k, 0.0, 1.0)


func _draw() -> void:
	MenuNewsCard.paint_face(self, size, _bracket - HOVER_PULL * _hot, _sheen)
	# The plus turns a quarter into an X as the card opens.
	var c := Vector2(size.x - PAD - 9.0, HEAD_H * 0.5)
	var tint := Color(1, 1, 1, 0.7).lerp(Color.WHITE, _hot)
	draw_set_transform(c, clampf(_k, 0.0, 1.2) * PI * 0.25)
	HubTile.paint_glyph(self, &"plus", Vector2.ZERO, 8.0, tint, Color(0, 0, 0, 0))
	draw_set_transform(Vector2.ZERO, 0.0)


## A small square bullet on the first line of a point.
class Bullet extends Control:
	func _ready() -> void:
		custom_minimum_size = Vector2(5, 0)
		size_flags_vertical = Control.SIZE_FILL
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		draw_rect(Rect2(0, 8, 5, 5), Color(UIThemeLegacy.ACCENT, 0.85))
