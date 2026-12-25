extends Control

## Mini wiring tutorial drawn inside the fuse box window.

const WIRE := Color(0.95, 0.62, 0.22, 0.95)
const BOX := Color(0.10, 0.12, 0.16, 0.96)
const BOX_HERE := Color(0.28, 0.20, 0.10, 0.96)
const FRAME := Color(0.22, 0.24, 0.28, 0.9)
const FRAME_HERE := Color(0.88, 0.64, 0.24, 0.95)
const ROWS := 3

var _tex: Dictionary = {}


func _ready() -> void:
	custom_minimum_size = Vector2(0, 300)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, Color(0.05, 0.06, 0.08, 0.95))
	draw_rect(r, FRAME, false, 1.0)
	if size.x < 8.0 or size.y < 8.0:
		return

	var fuse_out := _slot(0, 0.50, "FUSE BOX", &"control_panel", true)
	var electronics := _slot(1, 0.24, "ELECTRONICS", &"money_printer_rack_small")
	var splitter := _slot(1, 0.72, "SPLITTER", &"circuit_splitter")  # MSGCTXT: circuit
	var out_a := _slot(2, 0.56, "OUT", &"circuit_wire", false, true)
	var switch := _slot(2, 0.72, "SWITCH", &"circuit_switch", false, true)
	var out_b := _slot(2, 0.88, "OUT", &"circuit_wire", false, true)

	_fork(fuse_out, [electronics, splitter])
	_fork(splitter, [out_a, switch, out_b])

	_paint(fuse_out)
	_paint(electronics)
	_paint(splitter)
	_paint(out_a)
	_paint(switch)
	_paint(out_b)


func _row_y(index: int) -> float:
	var pad_top := 22.0
	var pad_bot := 18.0
	var t := float(index) / float(ROWS - 1)
	return pad_top + t * (size.y - pad_top - pad_bot)


func _slot(row: int, x_frac: float, label: String, icon_id: StringName,
		here: bool = false, small: bool = false) -> Dictionary:
	var icon := 26.0 if small else 38.0
	var center := Vector2(size.x * x_frac, _row_y(row))
	var box := Rect2(center.x - icon * 0.5, center.y - icon * 0.5, icon, icon)
	return {
		"label": label,
		"icon": icon_id,
		"box": box,
		"here": here,
		"small": small,
		"top": Vector2(center.x, box.position.y),
		"bottom": Vector2(center.x, box.end.y),
	}


func _stem(parent: Dictionary, child: Dictionary) -> void:
	_polyline([parent["bottom"], child["top"]], WIRE)


func _fork(parent: Dictionary, kids: Array) -> void:
	if kids.is_empty():
		return
	if kids.size() == 1:
		_stem(parent, kids[0])
		return
	var from: Vector2 = parent["bottom"]
	var first_top: Vector2 = kids[0]["top"]
	var fork_y := from.y + (first_top.y - from.y) * 0.38
	var xs: Array[float] = []
	for kid: Dictionary in kids:
		xs.append((kid["top"] as Vector2).x)
	xs.sort()
	_polyline([from, Vector2(from.x, fork_y)], WIRE)
	_polyline([Vector2(xs[0], fork_y), Vector2(xs[xs.size() - 1], fork_y)], WIRE)
	for kid: Dictionary in kids:
		var top: Vector2 = kid["top"]
		_polyline([Vector2(top.x, fork_y), top], WIRE)


func _polyline(pts: Array, color: Color) -> void:
	if pts.size() < 2:
		return
	var packed := PackedVector2Array()
	for p: Variant in pts:
		packed.append(p as Vector2)
	draw_polyline(packed, color, 2.0, true)


func _paint(slot: Dictionary) -> void:
	var box: Rect2 = slot["box"]
	var here := bool(slot["here"])
	var small := bool(slot["small"])
	draw_rect(box.grow(2.0), BOX_HERE if here else BOX)
	draw_rect(box.grow(2.0), FRAME_HERE if here else FRAME, false, 1.0)
	var tex := _icon(StringName(slot["icon"]))
	if tex != null:
		draw_texture_rect(tex, box.grow(-2.0), false)
	var font := UITheme.font_title() if here else UITheme.font_body()
	var font_size := 9 if small else 11
	# The circuit's own words ("SPLITTER" is the power splitter, not a car part).
	var text := Loc.text(String(slot["label"]), &"circuit")
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var pos := Vector2(box.get_center().x - text_size.x * 0.5, box.position.y - 5.0)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size,
		FRAME_HERE if here else UITheme.TEXT)


func _icon(id: StringName) -> Texture2D:
	if _tex.has(id):
		return _tex[id]
	var tex: Texture2D = null
	if ItemDB != null:
		tex = ItemDB.icon(id)
	_tex[id] = tex
	return tex
