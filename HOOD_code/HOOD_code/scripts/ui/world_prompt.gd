class_name WorldPrompt
extends Control

## Focus marker for whatever the local player is aiming at: a small white
## diamond (a square turned 45 degrees) on the object, and a sharp black
## tooltip just above it that types itself out, e.g. [E] Crafting Table.
## Keys are HUD keycaps ([method InputHints.make_keycap]): the target's
## key first, and any "[KEY]" inside the prompt text becomes a keycap too
## ("Socket  [RMB] Unplug"), so every key in a prompt reads the same.
##
## It lives on the full-resolution UI layer rather than in the world, because
## the 3D view renders at a fraction of the window size and a Label3D there
## comes out as mush. The target's world point is projected every frame, so
## it still reads as stuck to the object. This node's position is that point;
## the diamond is centred on it and the tooltip sits above.
##
## Box mode ([method track_box], an empty storage socket): instead of the
## diamond, white corner brackets close in round the socket's projected box
## (the HUD card's bracket painter, [method HudPopup.paint_brackets]), and the
## tooltip sits above the box.

const KEY_COLOR := Color(1.0, 0.82, 0.16)
## Font size of the keycaps in the tooltip.
const KEYCAP_SIZE := 13
const TEXT_COLOR := Color(1.0, 1.0, 1.0)
const BOX_COLOR := Color(0.0, 0.0, 0.0, 0.9)
const DIAMOND_COLOR := Color(1.0, 1.0, 1.0)
## Half the diamond's diagonal, in pixels.
const DIAMOND_RADIUS := 7.0
## Black rim around the diamond, in pixels.
const DIAMOND_RIM := 2.0
## Width of the white ring on a hollow (hands-only) diamond, in pixels.
const HOLLOW_RING := 2.5
## Pixels between the diamond's top tip and the tooltip.
const DIAMOND_GAP := 9.0
## Typewriter speed, characters per second.
const TYPE_RATE := 75.0
## Keeps the tooltip from sliding under the window edge on wide props.
const SCREEN_MARGIN := 12.0
## Room kept between a cornered tooltip and the key hint chips.
const HINTS_GAP := 6.0
## Looking from one prop to a neighbor blanks the ray for a frame. Wait this
## long before playing the hide animation so the badge can retarget instead.
const HIDE_DELAY := 0.08
## Box mode: the brackets start this far out (pixels) and close to [constant BOX_TO].
const BOX_FROM := 12.0
const BOX_TO := 2.0
const BOX_THICK := 2.0
## Box mode: smallest box drawn, in pixels (a far socket still reads).
const BOX_MIN := 18.0
const BOX_IN_SECONDS := 0.22

@export var key_label: String = "E"

var _marker: Control
var _panel: PanelContainer
var _column: VBoxContainer
var _detail: Label
var _status: Label
var _extra: Label
var _row: HBoxContainer
## Row pieces in order: { "key": String } keycaps and { "text": String }
## labels, with their nodes; rebuilt when the prompt changes.
var _pieces: Array[Dictionary] = []
var _typed_total := 0
var _time := 0.0
var _shown := false
var _hide_wait := 0.0
var _tween: Tween
## Typewriter state: the full strings and how many characters are showing.
var _full_key := ""
var _full_text := ""
var _typed := 0.0
var _target_id := 0
## Hands-only target: the diamond is drawn as a ring instead of solid.
var _hollow := false
## Box mode ([method track_box]): brackets round a screen box, no diamond.
var _box_mode := false
var _brackets: Control
## 0 = brackets out and clear, 1 = closed on the box.
var _box_k := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	size = Vector2.ZERO
	_build()
	visible = false
	set_process(false)


func _build() -> void:
	_marker = Control.new()
	_marker.name = "Diamond"
	_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_marker.size = Vector2.ONE * (DIAMOND_RADIUS + DIAMOND_RIM) * 2.0
	_marker.position = -_marker.size * 0.5
	_marker.pivot_offset = _marker.size * 0.5
	_marker.draw.connect(_draw_diamond)
	add_child(_marker)

	_brackets = Control.new()
	_brackets.name = "Brackets"
	_brackets.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_brackets.visible = false
	_brackets.draw.connect(_draw_brackets)
	add_child(_brackets)

	_panel = PanelContainer.new()
	_panel.name = "Tooltip"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_theme_stylebox_override(&"panel", _panel_style())
	add_child(_panel)

	_column = VBoxContainer.new()
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_theme_constant_override(&"separation", 2)
	_panel.add_child(_column)

	_detail = _make_label(15, UITheme.MONEY, true)
	_detail.visible = false
	_column.add_child(_detail)

	_status = _make_label(14, UITheme.GOOD, true)
	_status.visible = false
	_column.add_child(_status)

	_extra = _make_label(13, UITheme.MONEY, false)
	_extra.visible = false
	_column.add_child(_extra)

	_row = HBoxContainer.new()
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_theme_constant_override(&"separation", 6)
	_column.add_child(_row)



func _make_label(font_size: int, color: Color, title: bool = false) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	UITheme.apply_label(label, title)
	label.add_theme_font_size_override(&"font_size", font_size)
	label.add_theme_color_override(&"font_color", color)
	label.add_theme_constant_override(&"outline_size", 0)
	return label


## Sharp black box: no rounding, no border.
func _panel_style() -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = BOX_COLOR
	box.set_corner_radius_all(0)
	box.set_border_width_all(0)
	box.content_margin_left = 8.0
	box.content_margin_right = 8.0
	box.content_margin_top = 3.0
	box.content_margin_bottom = 4.0
	box.anti_aliasing = false
	return box


## White diamond on a slightly bigger black one, so it reads on pale floors.
## Hollow (a white ring with a black middle) for things that can only be held
## in the hands, solid for things that also go in the pockets.
func _draw_diamond() -> void:
	var c := _marker.size * 0.5
	_marker.draw_colored_polygon(_diamond(c, DIAMOND_RADIUS + DIAMOND_RIM), BOX_COLOR)
	_marker.draw_colored_polygon(_diamond(c, DIAMOND_RADIUS), DIAMOND_COLOR)
	if _hollow:
		_marker.draw_colored_polygon(_diamond(c, DIAMOND_RADIUS - HOLLOW_RING), BOX_COLOR)


## Solid diamond for pocketable targets, a ring for hands-only ones.
func set_hollow(on: bool) -> void:
	if _hollow == on:
		return
	_hollow = on
	if _marker != null:
		_marker.queue_redraw()


func _set_box_k(k: float) -> void:
	_box_k = k
	if _brackets != null:
		_brackets.queue_redraw()


## Box mode: white corner brackets on a black rim, closing in from
## [constant BOX_FROM] to [constant BOX_TO] as [member _box_k] goes to 1.
func _draw_brackets() -> void:
	var k := clampf(_box_k, 0.0, 1.2)
	if k <= 0.01:
		return
	var w := _brackets.size.x
	var h := _brackets.size.y
	var arm := clampf(minf(w, h) * 0.32, 6.0, 16.0) * lerpf(0.6, 1.0, minf(k, 1.0))
	var gap := lerpf(BOX_FROM, BOX_TO, k)
	var alpha := clampf(k, 0.0, 1.0)
	HudPopup.paint_brackets(_brackets, w, h, gap + 1.0, Color(BOX_COLOR, BOX_COLOR.a * alpha),
		arm + 2.0, BOX_THICK + 2.0)
	HudPopup.paint_brackets(_brackets, w, h, gap, Color(DIAMOND_COLOR, alpha), arm, BOX_THICK)


## Box mode is on (for tests).
func is_box_mode() -> bool:
	return _box_mode and _shown


func _diamond(c: Vector2, r: float) -> PackedVector2Array:
	return PackedVector2Array([
		c + Vector2(0.0, -r), c + Vector2(r, 0.0), c + Vector2(0.0, r), c + Vector2(-r, 0.0)])


## Points the badge at [param world_pos], seen through [param camera]. Safe to
## call every frame; the pop-in and the typing only restart when the target
## ([param target_id]) or the prompt itself changes.
func track(camera: Camera3D, world_pos: Vector3, text: String, detail: String = "",
		status: String = "", status_color: Color = Color.WHITE, extra: String = "",
		key: String = "E", target_id: int = 0) -> void:
	if camera == null or camera.is_position_behind(world_pos):
		hide_prompt()
		return
	_set_box_mode(false)
	_show_row(camera, world_pos, text, detail, status, status_color, extra, key, target_id)


## Box mode: corner brackets round the screen box of [param corners] (world
## points, a socket's eight corners), the tooltip above it. Same typing,
## pop-in and retarget punch as [method track]. [param detail] is the gold
## line over the row (a roulette bet's stake).
func track_box(camera: Camera3D, corners: PackedVector3Array, text: String,
		key: String = "E", target_id: int = 0, detail: String = "") -> void:
	if camera == null or corners.is_empty():
		hide_prompt()
		return
	var source := camera.get_viewport()
	if source == null:
		return
	var view_size := source.get_visible_rect().size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		return
	var ratio := get_viewport_rect().size / view_size
	var lo := Vector2.INF
	var hi := -Vector2.INF
	var middle := Vector3.ZERO
	for at: Vector3 in corners:
		if camera.is_position_behind(at):
			hide_prompt()
			return
		var p := camera.unproject_position(at) * ratio
		lo = lo.min(p)
		hi = hi.max(p)
		middle += at
	middle /= float(corners.size())
	var grow := (Vector2.ONE * BOX_MIN - (hi - lo)).max(Vector2.ZERO) * 0.5
	lo -= grow
	hi += grow
	_set_box_mode(true)
	_brackets.size = (hi - lo).round()
	_show_row(camera, middle, text, detail, "", Color.WHITE, "", key, target_id)
	_brackets.position = ((lo + hi) * 0.5 - position - _brackets.size * 0.5).round()
	_brackets.queue_redraw()


func _set_box_mode(on: bool) -> void:
	if _box_mode == on:
		return
	_box_mode = on
	_marker.visible = not on
	_brackets.visible = on
	_shown = false
	_hide_wait = 0.0


func _show_row(camera: Camera3D, world_pos: Vector3, text: String, detail: String,
		status: String, status_color: Color, extra: String, key: String, target_id: int) -> void:
	_hide_wait = 0.0
	var full_key := key.strip_edges()
	var retarget := target_id != _target_id
	if retarget or full_key != _full_key or text != _full_text:
		_full_key = full_key
		_full_text = text
		_typed = 0.0
		_build_row()
	_target_id = target_id
	_detail.text = detail
	_detail.visible = detail != ""
	_status.text = status
	_status.visible = status != ""
	# An override re-themes the label, so only when the colour changes.
	if status != "" and _status.get_theme_color(&"font_color") != status_color:
		_status.add_theme_color_override(&"font_color", status_color)
	_extra.text = extra
	_extra.visible = extra != ""
	_apply_typed()
	_place(camera, world_pos)

	if _shown and visible:
		if retarget:
			_pulse()
		return
	_shown = true
	visible = true
	set_process(true)
	_pop_in()


func hide_prompt() -> void:
	if not _shown:
		return
	if _hide_wait <= 0.0:
		_hide_wait = 0.0001
	set_process(true)


## Rebuilds the row for [member _full_key] + [member _full_text]: the key's
## keycap, then the text with its inline keys as keycaps.
func _build_row() -> void:
	for child: Node in _row.get_children():
		_row.remove_child(child)
		child.queue_free()
	_pieces.clear()
	var parts: Array[Dictionary] = []
	if not _full_key.is_empty():
		parts.append({"key": _full_key})
	# The whole prompt translates before it splits into keycaps and words.
	parts.append_array(InputHints.split_keys(Loc.text(_full_text)))
	_typed_total = 0
	for part: Dictionary in parts:
		var node: Control
		if part.has("key"):
			var key := String(part["key"])
			# A literal E follows the player's interact binding.
			node = InputHints.make_keycap("interact" if key == "E" else key, KEYCAP_SIZE)
			node.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			if _row.get_child_count() > 0:
				# A gap so "Socket  [RMB] Unplug" reads as two pairs.
				var gap := Control.new()
				gap.custom_minimum_size.x = 8.0
				gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
				_row.add_child(gap)
			_typed_total += 1
		else:
			node = _make_label(15, TEXT_COLOR, false)
			_typed_total += String(part["text"]).length()
		node.visible = false
		_row.add_child(node)
		part["node"] = node
		_pieces.append(part)


## Shows the first [member _typed] steps: a keycap counts as one, text one
## per character, with a yellow underscore riding the end while it types.
func _apply_typed() -> void:
	var left := int(_typed)
	var typing := left < _typed_total
	var last: Label = null
	for part: Dictionary in _pieces:
		var node := part["node"] as Control
		if part.has("key"):
			node.visible = left > 0
			left -= 1
			continue
		var full := String(part["text"])
		var label := node as Label
		var n := clampi(left, 0, full.length())
		label.text = full.substr(0, n)
		label.visible = n > 0
		if n > 0:
			last = label
		left -= full.length()
	if typing and last != null:
		last.text += "_"


## The key on the target's keycap ("" for none), for tests.
func shown_key() -> String:
	return _full_key


## The prompt as typed so far, inline keys back in brackets, for tests.
func shown_text() -> String:
	var bits := PackedStringArray()
	for i in _pieces.size():
		var part := _pieces[i]
		if part.has("key"):
			if i > 0 or _full_key.is_empty():
				bits.append("[%s]" % part["key"])
		elif (part["node"] as Label).visible:
			bits.append((part["node"] as Label).text)
	return " ".join(bits)



func _place(camera: Camera3D, world_pos: Vector3) -> void:
	# unproject_position works in the 3D SubViewport's pixels, which is smaller
	# than the window by the retro downscale factor.
	var source := camera.get_viewport()
	if source == null:
		return
	var view_size := source.get_visible_rect().size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		return
	var screen := get_viewport_rect().size
	var ratio := screen / view_size
	var point := camera.unproject_position(world_pos) * ratio
	point = point.clamp(Vector2.ONE * SCREEN_MARGIN, (screen - Vector2.ONE * SCREEN_MARGIN).max(Vector2.ONE))
	position = point.round()

	var box := _panel.get_combined_minimum_size()
	_panel.size = box
	var reach := DIAMOND_RADIUS
	if _box_mode and _brackets != null:
		reach = _brackets.size.y * 0.5 + BOX_TO
	var above := Vector2(-box.x * 0.5, -reach - DIAMOND_GAP - box.y)
	# Keep the whole tooltip on screen even when the diamond is at an edge.
	var top_left := (position + above).clamp(Vector2.ONE * SCREEN_MARGIN,
		(screen - box - Vector2.ONE * SCREEN_MARGIN).max(Vector2.ZERO))
	# A tooltip pushed into the bottom-right corner (its target below the
	# screen) sits above the key hint chips, never under them.
	var hints := get_tree().get_first_node_in_group(InputHints.BOX_GROUP) as InputHints
	if hints != null:
		var chips := hints.chips_rect()
		if chips.has_area() and Rect2(top_left, box).intersects(chips.grow(HINTS_GAP)):
			top_left.y = maxf(SCREEN_MARGIN, chips.position.y - HINTS_GAP - box.y)
	_panel.position = (top_left - position).round()
	_panel.pivot_offset = Vector2(box.x * 0.5, box.y)


func _pop_in() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_marker.scale = Vector2.ZERO
	_marker.rotation = -PI * 0.5
	_panel.modulate.a = 0.0
	_panel.scale = Vector2(1.0, 0.6)
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(_marker, ^"scale", Vector2.ONE, 0.22)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_marker, ^"rotation", 0.0, 0.22)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_panel, ^"modulate:a", 1.0, 0.1)
	_tween.tween_property(_panel, ^"scale", Vector2.ONE, 0.16)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if _box_mode:
		_set_box_k(0.0)
		_tween.tween_method(_set_box_k, 0.0, 1.0, BOX_IN_SECONDS)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Retarget kick: the diamond punches and the box re-types. In box mode the
## brackets snap open a little and close on the new socket.
func _pulse() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_panel.modulate.a = 1.0
	_panel.scale = Vector2.ONE
	_marker.rotation = 0.0
	_marker.scale = Vector2.ONE * 1.45
	_tween = create_tween()
	_tween.tween_property(_marker, ^"scale", Vector2.ONE, 0.18)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if _box_mode:
		_tween.parallel().tween_method(_set_box_k, 0.55, 1.0, 0.18)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _commit_hide() -> void:
	if not _shown:
		return
	_shown = false
	_hide_wait = 0.0
	_target_id = 0
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(_marker, ^"scale", Vector2.ZERO, 0.1)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_tween.tween_property(_marker, ^"rotation", PI * 0.5, 0.1)
	_tween.tween_property(_panel, ^"modulate:a", 0.0, 0.08)
	if _box_mode:
		_tween.tween_method(_set_box_k, _box_k, 0.0, 0.1)
	_tween.chain().tween_callback(_finish_hide)


func _finish_hide() -> void:
	if _shown:
		return
	visible = false
	set_process(false)


func _process(delta: float) -> void:
	_time += delta
	var total := float(_typed_total)
	if _shown and _typed < total:
		_typed = minf(_typed + TYPE_RATE * delta, total)
		_apply_typed()
	if _hide_wait > 0.0 and _shown:
		_hide_wait += delta
		if _hide_wait >= HIDE_DELAY:
			_commit_hide()


## [param text] the way the tooltip lays it out: pieces joined by one space,
## inline keys in brackets (compare with [method shown_text]).
static func flatten(text: String) -> String:
	var bits := PackedStringArray()
	for part: Dictionary in InputHints.split_keys(text):
		bits.append("[%s]" % part["key"] if part.has("key") else String(part["text"]))
	return " ".join(bits)
