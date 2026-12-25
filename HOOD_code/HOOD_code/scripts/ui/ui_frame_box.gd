class_name UIFrameBox
extends StyleBox

## Sharp-cornered box for the monochrome theme. One stylebox draws:
## a fill (flat, or a soft top-to-bottom gradient), a thin outline,
## optional L-shaped corner brackets and an optional soft drop shadow.
##
## Window cards use the gradient and a white outline; item slots use the
## outline or the corner brackets ([method UITheme.slot_box]).

## Fill at the top edge.
var top_color: Color = Color.BLACK
## Fill at the bottom edge. Same as [member top_color] for a flat fill.
var bottom_color: Color = Color.BLACK
var border_color: Color = Color(0, 0, 0, 0)
var border_width: int = 0
var bracket_color: Color = Color(0, 0, 0, 0)
## Length of each bracket arm in pixels.
var bracket_length: float = 8.0
var bracket_width: float = 2.0
## How far the brackets sit outside the box (negative pulls them in).
var bracket_offset: float = 0.0
var shadow_color: Color = Color(0, 0, 0, 0)
var shadow_size: int = 0
var shadow_offset: Vector2 = Vector2.ZERO
## Title bar across the top, like an OS window. 0 = none.
var header_height: float = 0.0
var header_top: Color = Color(0, 0, 0, 0)
var header_bottom: Color = Color(0, 0, 0, 0)
## One-pixel rule along the bar's bottom edge.
var header_line: Color = Color(0, 0, 0, 0)


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	var rs := RenderingServer
	if shadow_size > 0 and shadow_color.a > 0.0:
		# Stacked translucent rings read as a soft falloff without a shader.
		var steps := maxi(shadow_size / 2, 1)
		var base := Rect2(rect.position + shadow_offset, rect.size)
		for i in steps:
			var grow := float(shadow_size) * float(steps - i) / float(steps)
			var a := shadow_color.a * float(i + 1) / float(steps * steps)
			rs.canvas_item_add_rect(to_canvas_item, base.grow(grow), Color(shadow_color, a))
	if top_color.is_equal_approx(bottom_color):
		if top_color.a > 0.0:
			rs.canvas_item_add_rect(to_canvas_item, rect, top_color)
	elif top_color.a > 0.0 or bottom_color.a > 0.0:
		var p := rect.position
		var s := rect.size
		rs.canvas_item_add_polygon(to_canvas_item,
			PackedVector2Array([p, p + Vector2(s.x, 0), p + s, p + Vector2(0, s.y)]),
			PackedColorArray([top_color, top_color, bottom_color, bottom_color]))
	if header_height > 0.0:
		_header(to_canvas_item, rect)
	if border_width > 0 and border_color.a > 0.0:
		_outline(to_canvas_item, rect, float(border_width), border_color)
	if bracket_color.a > 0.0 and bracket_length > 0.0 and bracket_width > 0.0:
		_brackets(to_canvas_item, rect.grow(bracket_offset))


func _get_draw_rect(rect: Rect2) -> Rect2:
	var reach := float(shadow_size) + maxf(absf(shadow_offset.x), absf(shadow_offset.y))
	var grow := maxf(reach, maxf(bracket_offset, 0.0))
	return rect.grow(grow)


func _header(item: RID, r: Rect2) -> void:
	var h := minf(header_height, r.size.y)
	var p := r.position
	var w := r.size.x
	RenderingServer.canvas_item_add_polygon(item,
		PackedVector2Array([p, p + Vector2(w, 0), p + Vector2(w, h), p + Vector2(0, h)]),
		PackedColorArray([header_top, header_top, header_bottom, header_bottom]))
	if header_line.a > 0.0:
		RenderingServer.canvas_item_add_rect(item, Rect2(p.x, p.y + h - 1.0, w, 1.0), header_line)


func _outline(item: RID, r: Rect2, w: float, c: Color) -> void:
	var rs := RenderingServer
	rs.canvas_item_add_rect(item, Rect2(r.position, Vector2(r.size.x, w)), c)
	rs.canvas_item_add_rect(item, Rect2(r.position.x, r.end.y - w, r.size.x, w), c)
	rs.canvas_item_add_rect(item, Rect2(r.position.x, r.position.y + w, w, r.size.y - w * 2.0), c)
	rs.canvas_item_add_rect(item, Rect2(r.end.x - w, r.position.y + w, w, r.size.y - w * 2.0), c)


func _brackets(item: RID, r: Rect2) -> void:
	var rs := RenderingServer
	var w := bracket_width
	var l := minf(bracket_length, minf(r.size.x, r.size.y) * 0.5)
	var c := bracket_color
	var x0 := r.position.x
	var y0 := r.position.y
	var x1 := r.end.x
	var y1 := r.end.y
	# Top-left
	rs.canvas_item_add_rect(item, Rect2(x0, y0, l, w), c)
	rs.canvas_item_add_rect(item, Rect2(x0, y0 + w, w, l - w), c)
	# Top-right
	rs.canvas_item_add_rect(item, Rect2(x1 - l, y0, l, w), c)
	rs.canvas_item_add_rect(item, Rect2(x1 - w, y0 + w, w, l - w), c)
	# Bottom-left
	rs.canvas_item_add_rect(item, Rect2(x0, y1 - w, l, w), c)
	rs.canvas_item_add_rect(item, Rect2(x0, y1 - l, w, l - w), c)
	# Bottom-right
	rs.canvas_item_add_rect(item, Rect2(x1 - l, y1 - w, l, w), c)
	rs.canvas_item_add_rect(item, Rect2(x1 - w, y1 - l, w, l - w), c)
