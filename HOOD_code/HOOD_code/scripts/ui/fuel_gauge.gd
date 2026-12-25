class_name FuelGauge
extends Control

## Radial fuel dial for the driver: a 270° arc that drains from full (right)
## to empty (left), a needle, and a pump icon in the gap. No text.

const SIZE := 92.0
const START_DEG := 135.0
const SWEEP_DEG := 270.0
const LOW := 0.15
const ARC_WIDTH := 6.0
const SEGMENTS := 48
## Pump glyph half-size, px.
const PUMP_UNIT := 8.5

## Fuel 0..1. The needle eases toward it.
var value: float = 1.0:
	set(v):
		value = clampf(v, 0.0, 1.0)

var _shown: float = 1.0
var _pulse: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(SIZE, SIZE)
	size = custom_minimum_size


## Jump the needle without easing (e.g. when entering a car).
func snap(v: float) -> void:
	value = v
	_shown = value
	queue_redraw()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	var before := _shown
	_shown = lerpf(_shown, value, 1.0 - exp(-delta * 6.0))
	if value <= LOW:
		_pulse = fmod(_pulse + delta * 3.2, TAU)
		queue_redraw()
	elif absf(before - _shown) > 0.0001 or _pulse != 0.0:
		_pulse = 0.0
		queue_redraw()


func _tone() -> Color:
	if value <= LOW:
		return UIThemeClassic.ERROR
	if value <= 0.3:
		return UIThemeClassic.WARN
	return UIThemeClassic.ACCENT


func _angle(ratio: float) -> float:
	return deg_to_rad(START_DEG + SWEEP_DEG * clampf(ratio, 0.0, 1.0))


func _draw() -> void:
	var c := size * 0.5
	var r := minf(size.x, size.y) * 0.5 - 2.0
	var bg := UIThemeClassic.PANEL
	bg.a = 0.62
	draw_circle(c, r, bg)
	draw_arc(c, r, 0.0, TAU, SEGMENTS, Color(UIThemeClassic.BORDER, 0.8), 1.5, true)

	var arc_r := r - 9.0
	var a0 := _angle(0.0)
	var a1 := _angle(1.0)
	draw_arc(c, arc_r, a0, a1, SEGMENTS, Color(UIThemeClassic.SLOT_EMPTY, 0.9), ARC_WIDTH, true)
	# Reserve band: the last stretch before empty is always tinted red.
	draw_arc(c, arc_r, a0, _angle(LOW), 10, Color(UIThemeClassic.ERROR, 0.35), ARC_WIDTH, true)
	var tone := _tone()
	if _shown > 0.005:
		draw_arc(c, arc_r, a0, _angle(_shown), SEGMENTS, tone, ARC_WIDTH, true)

	for i in 5:
		var t := float(i) / 4.0
		var dir := Vector2.from_angle(_angle(t))
		var major := i == 0 or i == 4
		var inner := arc_r - ARC_WIDTH * 0.5 - (7.0 if major else 4.0)
		draw_line(c + dir * inner, c + dir * (arc_r - ARC_WIDTH * 0.5 - 1.0),
			UIThemeClassic.TEXT_DIM if major else Color(UIThemeClassic.TEXT_MUTED, 0.9), 2.0 if major else 1.5, true)

	_draw_pump(c + Vector2(0.0, r * 0.52), tone)

	var needle := Vector2.from_angle(_angle(_shown))
	var side := needle.orthogonal()
	var tip := c + needle * (arc_r - 4.0)
	var tail := c - needle * 7.0
	draw_colored_polygon(PackedVector2Array([
		tail + side * 2.2, tip, tail - side * 2.2,
	]), UIThemeClassic.TEXT)
	draw_circle(c, 5.5, UIThemeClassic.PANEL_LIGHT)
	draw_arc(c, 5.5, 0.0, TAU, 16, UIThemeClassic.BORDER_LIT, 1.5, true)
	draw_circle(c, 2.0, tone)


## The fuel-pump glyph ([code]pump[/code] in [method HubTile.paint_glyph];
## the map and compass mark gas stations with it too).
func _draw_pump(at: Vector2, tone: Color) -> void:
	var ink := UIThemeClassic.TEXT_DIM
	if value <= LOW:
		ink = UIThemeClassic.ERROR.lerp(UIThemeClassic.TEXT, 0.5 + 0.5 * sin(_pulse))
	elif value <= 0.3:
		ink = tone
	HubTile.paint_glyph(self, &"pump", at + Vector2(0.75, 0.25), PUMP_UNIT, ink,
		Color(UIThemeClassic.PANEL, 0.95))
