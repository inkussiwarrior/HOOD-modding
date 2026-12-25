class_name GangEmblem
extends RefCounted

## Vector crests for the two crews, drawn straight into any [CanvasItem]:
## Kastel is a shield with a castle tower, the Harbour Boys an anchor in a
## ring. Used by the map's territory overlay.

const BACK := Color(0.02, 0.02, 0.02, 0.82)


## Draws [param gang] ([constant TurfCatalog.KASTEL] or
## [constant TurfCatalog.HARBOUR]) centred on [param at], [param s] pixels tall.
static func paint(canvas: CanvasItem, gang: StringName, at: Vector2, s: float, color: Color) -> void:
	if gang == TurfCatalog.HARBOUR:
		_anchor(canvas, at, s, color)
	elif gang == TurfCatalog.KASTEL:
		_castle(canvas, at, s, color)


static func _castle(canvas: CanvasItem, at: Vector2, s: float, color: Color) -> void:
	var p := func(x: float, y: float) -> Vector2: return at + Vector2(x, y) * s
	var shield := PackedVector2Array([p.call(-0.42, -0.5), p.call(0.42, -0.5), p.call(0.42, 0.06)])
	for i in range(1, 8):
		var t := float(i) / 8.0
		shield.append(p.call(0.42 * cos(t * PI * 0.5), 0.06 + 0.46 * sin(t * PI * 0.5)))
	shield.append(p.call(0.0, 0.52))
	for i in range(1, 8):
		var t := 1.0 - float(i) / 8.0
		shield.append(p.call(-0.42 * cos(t * PI * 0.5), 0.06 + 0.46 * sin(t * PI * 0.5)))
	shield.append(p.call(-0.42, 0.06))
	canvas.draw_colored_polygon(shield, BACK)
	var rim := shield.duplicate()
	rim.append(shield[0])
	canvas.draw_polyline(rim, color, maxf(1.5, s * 0.05), true)
	# Tower with three merlons and a dark gate.
	var w := s * 0.4
	canvas.draw_rect(Rect2(p.call(-0.2, -0.12), Vector2(w, s * 0.44)), color)
	for x: float in [-0.2, -0.04, 0.12]:
		canvas.draw_rect(Rect2(p.call(x, -0.27), Vector2(s * 0.08, s * 0.16)), color)
	canvas.draw_rect(Rect2(p.call(-0.065, 0.1), Vector2(s * 0.13, s * 0.22)), BACK)
	canvas.draw_circle(p.call(0.0, 0.1), s * 0.065, BACK)


static func _anchor(canvas: CanvasItem, at: Vector2, s: float, color: Color) -> void:
	var p := func(x: float, y: float) -> Vector2: return at + Vector2(x, y) * s
	var r := s * 0.5
	canvas.draw_circle(at, r, BACK)
	canvas.draw_arc(at, r, 0.0, TAU, 40, color, maxf(1.5, s * 0.05), true)
	var w := maxf(1.5, s * 0.075)
	canvas.draw_arc(p.call(0.0, -0.27), s * 0.07, 0.0, TAU, 16, color, w * 0.8, true)
	canvas.draw_line(p.call(0.0, -0.2), p.call(0.0, 0.32), color, w)
	canvas.draw_line(p.call(-0.17, -0.1), p.call(0.17, -0.1), color, w)
	canvas.draw_arc(p.call(0.0, 0.04), s * 0.28, deg_to_rad(15.0), deg_to_rad(165.0), 20, color, w, true)
	# Flukes.
	for side: float in [-1.0, 1.0]:
		var tip: Vector2 = p.call(side * 0.27, 0.11)
		canvas.draw_colored_polygon(PackedVector2Array([
			tip + Vector2(side * s * 0.07, -s * 0.07),
			tip - Vector2(side * s * 0.09, s * 0.02),
			tip + Vector2(side * s * 0.02, s * 0.06)]), color)
