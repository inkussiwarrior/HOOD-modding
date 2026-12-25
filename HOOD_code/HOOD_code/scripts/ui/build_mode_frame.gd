class_name BuildModeFrame
extends Control

## Build mode indicator on the HUD: a dashed trim line marching round the
## screen edge, heavy corner brackets and a small BUILD MODE tag, so it is
## always clear the clicks place furniture instead of shooting. In destroy
## mode ([method destroying]) the whole frame eases to [constant DESTROY_COLOR]
## and the tag reads DESTROY MODE.

const INSET := 10.0
const DASH := 18.0
const GAP := 12.0
const SPEED := 40.0
const BRACKET := 34.0
const COLOR := Color(1, 1, 1, 0.85)
## The WANTED red ([code]Hud.WANTED_RED[/code]).
const DESTROY_COLOR := Color(0.92, 0.18, 0.15, 0.9)
const DESTROY_LABEL := "DESTROY MODE"
## White to red and back.
const TINT_SECONDS := 0.22

var label := "BUILD MODE"
## Polled each frame: true while destroy mode is on ([method StoreBuildController.destroying]).
var destroy_source: Callable
var _t := 0.0
## 0 = build white, 1 = destroy red; tweened.
var _danger := 0.0
var _destroying := false
var _tint: Tween


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	z_index = 5


func _process(delta: float) -> void:
	_t += delta
	if destroy_source.is_valid():
		set_destroying(bool(destroy_source.call()))
	queue_redraw()


## Eases the frame to red (on) or back to white (off).
func set_destroying(on: bool) -> void:
	if on == _destroying:
		return
	_destroying = on
	if _tint != null:
		_tint.kill()
	_tint = create_tween()
	_tint.tween_property(self, ^"_danger", 1.0 if on else 0.0, TINT_SECONDS) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func destroying() -> bool:
	return _destroying


## The frame's colour right now (white, red, or on the way).
func tint() -> Color:
	return COLOR.lerp(DESTROY_COLOR, _danger)


func _draw() -> void:
	var r := Rect2(Vector2.ONE * INSET, size - Vector2.ONE * INSET * 2.0)
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	var color := tint()
	var corners := PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end,
		Vector2(r.position.x, r.end.y), r.position])
	draw_polyline(corners, Color(color, 0.18), 1.0)
	var period := DASH + GAP
	var walked := 0.0
	var phase := _t * SPEED
	for i in 4:
		var a := corners[i]
		var b := corners[i + 1]
		var length := a.distance_to(b)
		var dir := (b - a) / length
		var d := fposmod(phase - walked, period) - period
		while d < length:
			var d0 := maxf(d, 0.0)
			var d1 := minf(d + DASH, length)
			if d1 > d0:
				draw_line(a + dir * d0, a + dir * d1, Color(color, 0.55), 2.0)
			d += period
		walked += length
	var pulse := 0.75 + 0.25 * sin(_t * 3.0)
	var c := Color(color, color.a * pulse)
	var w := 3.0
	for corner: Array in [[r.position, 1.0, 1.0], [Vector2(r.end.x, r.position.y), -1.0, 1.0],
			[r.end, -1.0, -1.0], [Vector2(r.position.x, r.end.y), 1.0, -1.0]]:
		var at: Vector2 = corner[0]
		var sx: float = corner[1]
		var sy: float = corner[2]
		draw_line(at, at + Vector2(BRACKET * sx, 0.0), c, w)
		draw_line(at, at + Vector2(0.0, BRACKET * sy), c, w)
	var font := UITheme.font_title()
	var fs := 14
	var text := Loc.text(DESTROY_LABEL if _destroying else label)
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := Vector2((size.x - sz.x) * 0.5, INSET + 22.0)
	draw_rect(Rect2(pos - Vector2(10.0, sz.y - 2.0), Vector2(sz.x + 20.0, sz.y + 6.0)), Color(0, 0, 0, 0.6))
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c)
