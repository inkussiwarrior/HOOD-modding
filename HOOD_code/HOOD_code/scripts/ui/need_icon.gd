class_name NeedIcon
extends Control

## Small glyph that labels a HUD need bar: a red plus for health, a
## cheeseburger for hunger. Drawn, not a texture, so it stays crisp at any size.

const HEALTH := &"health"
const HUNGER := &"hunger"

const PLUS_RED := Color(0.90, 0.16, 0.14)
const BUN := Color(0.88, 0.56, 0.22)
const BUN_DARK := Color(0.70, 0.40, 0.14)
const SESAME := Color(1.0, 0.93, 0.74)
const CHEESE := Color(1.0, 0.80, 0.14)
const PATTY := Color(0.40, 0.20, 0.10)
const LETTUCE := Color(0.42, 0.74, 0.22)
const INK := Color(0, 0, 0, 0.85)

## Peak scale of the low-need throb, and its beat (seconds per cycle).
const THROB_SCALE := 1.45
const THROB_SECONDS := 0.9

@export var kind: StringName = HEALTH:
	set(value):
		kind = value
		queue_redraw()

var _low := false
var _throb: Tween


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if custom_minimum_size == Vector2.ZERO:
		custom_minimum_size = Vector2(16, 16)


## Low need: the glyph throbs (health beats twice like a pulse, hunger swells
## once). Only a looping tween while low; nothing runs otherwise.
func set_low(on: bool) -> void:
	if on == _low:
		return
	_low = on
	if _throb != null and _throb.is_valid():
		_throb.kill()
	_throb = null
	pivot_offset = size * 0.5
	if not on:
		scale = Vector2.ONE
		return
	if not Juicy.enabled():
		return
	_throb = create_tween().set_loops()
	var up := Vector2.ONE * THROB_SCALE
	if kind == HUNGER:
		_throb.tween_property(self, ^"scale", up, THROB_SECONDS * 0.4) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_throb.tween_property(self, ^"scale", Vector2.ONE, THROB_SECONDS * 0.6) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		return
	var t := THROB_SECONDS
	_throb.tween_property(self, ^"scale", up, t * 0.1).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_throb.tween_property(self, ^"scale", Vector2.ONE, t * 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_throb.tween_property(self, ^"scale", Vector2.ONE.lerp(up, 0.6), t * 0.09) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_throb.tween_property(self, ^"scale", Vector2.ONE, t * 0.17).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_throb.tween_interval(t * 0.5)


func is_low() -> bool:
	return _low


func _draw() -> void:
	var s := minf(size.x, size.y)
	if s <= 1.0:
		return
	paint(self, kind, (size - Vector2(s, s)) * 0.5, s)


## Draws the [param need] glyph into [param canvas] in the square at [param at].
static func paint(canvas: CanvasItem, need: StringName, at: Vector2, s: float) -> void:
	if need == HUNGER:
		_draw_burger(canvas, at, s)
	else:
		_draw_plus(canvas, at, s)


static func _draw_plus(canvas: CanvasItem, at: Vector2, s: float) -> void:
	var arm := s * 0.36
	var pad := s * 0.04
	var o := maxf(1.0, s * 0.08)
	var mid := (s - arm) * 0.5
	# Dark rim first so the plus reads over bright scenery.
	canvas.draw_rect(Rect2(at + Vector2(mid - o, pad - o), Vector2(arm + o * 2.0, s - pad * 2.0 + o * 2.0)), INK)
	canvas.draw_rect(Rect2(at + Vector2(pad - o, mid - o), Vector2(s - pad * 2.0 + o * 2.0, arm + o * 2.0)), INK)
	canvas.draw_rect(Rect2(at + Vector2(mid, pad), Vector2(arm, s - pad * 2.0)), PLUS_RED)
	canvas.draw_rect(Rect2(at + Vector2(pad, mid), Vector2(s - pad * 2.0, arm)), PLUS_RED)


static func _draw_burger(canvas: CanvasItem, at: Vector2, s: float) -> void:
	var u := s / 16.0
	var p := func(x: float, y: float) -> Vector2: return at + Vector2(x, y) * u
	# Outline: one dark silhouette a touch larger than the burger.
	var dome := PackedVector2Array()
	for i in 13:
		var a := PI + PI * float(i) / 12.0
		dome.append(p.call(8.0 + cos(a) * 7.6, 7.4 + sin(a) * 6.2))
	var rim := dome.duplicate()
	rim.append(p.call(15.6, 14.9))
	rim.append(p.call(0.4, 14.9))
	canvas.draw_colored_polygon(rim, INK)
	# Top bun.
	var top := PackedVector2Array()
	for i in 13:
		var a := PI + PI * float(i) / 12.0
		top.append(p.call(8.0 + cos(a) * 6.8, 7.0 + sin(a) * 5.4))
	canvas.draw_colored_polygon(top, BUN)
	for dot: Vector2 in [Vector2(5.0, 4.0), Vector2(8.5, 3.0), Vector2(11.0, 4.6), Vector2(7.0, 5.6)]:
		canvas.draw_rect(Rect2(p.call(dot.x, dot.y), Vector2(1.2, 0.8) * u), SESAME)
	# Lettuce, cheese with a drip, patty, bottom bun.
	canvas.draw_rect(Rect2(p.call(1.2, 7.0), Vector2(13.6, 1.0) * u), LETTUCE)
	canvas.draw_rect(Rect2(p.call(1.0, 8.0), Vector2(14.0, 1.4) * u), CHEESE)
	canvas.draw_rect(Rect2(p.call(1.4, 9.4), Vector2(13.2, 2.2) * u), PATTY)
	canvas.draw_colored_polygon(PackedVector2Array([p.call(9.0, 9.4), p.call(12.0, 9.4), p.call(10.5, 11.2)]), CHEESE)
	canvas.draw_rect(Rect2(p.call(1.4, 11.6), Vector2(13.2, 2.6) * u), BUN_DARK)
	canvas.draw_rect(Rect2(p.call(1.4, 11.6), Vector2(13.2, 1.0) * u), BUN)
