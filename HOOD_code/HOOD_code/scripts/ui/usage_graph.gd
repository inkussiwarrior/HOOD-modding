class_name UsageGraph
extends Control

## Fake oscilloscope that jitters around a real 0–1 usage ratio (0 idle,
## 1 the line's full scale). Flavour only: nothing trips.

const SAMPLES := 56

var ratio: float = 0.0
var live: bool = true

var _samples: PackedFloat32Array = PackedFloat32Array()
var _clock := 0.0


func _ready() -> void:
	_samples.resize(SAMPLES)
	for i in SAMPLES:
		_samples[i] = 0.0
	custom_minimum_size = Vector2(0, 96)
	set_process(false)


func _process(delta: float) -> void:
	_clock += delta
	if _clock < 0.08:
		return
	_clock = 0.0
	var target := clampf(ratio, 0.0, 1.35)
	var jitter := 0.0
	if live:
		jitter = randf_range(-0.04, 0.05)
	var next := clampf(target + jitter, 0.0, 1.4)
	for i in SAMPLES - 1:
		_samples[i] = _samples[i + 1]
	_samples[SAMPLES - 1] = next
	queue_redraw()


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, Color(0.05, 0.06, 0.08, 0.95))
	draw_rect(r, Color(0.22, 0.24, 0.28, 0.9), false, 1.0)
	if _samples.size() < 2:
		return
	var color := Color(0.38, 0.82, 0.48) if live else Color(0.42, 0.44, 0.48)
	var pts := PackedVector2Array()
	for i in _samples.size():
		var t := float(i) / float(_samples.size() - 1)
		var x := r.position.x + 4.0 + t * (r.size.x - 8.0)
		var y := r.end.y - 4.0 - clampf(_samples[i], 0.0, 1.35) / 1.35 * (r.size.y - 8.0)
		pts.append(Vector2(x, y))
	if pts.size() >= 2:
		draw_polyline(pts, color, 2.0, true)
