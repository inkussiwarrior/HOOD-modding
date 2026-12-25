class_name GasFillSlider
extends Control

## 0–100% fill slider. White ticks sit on each quarter of a full tank.

signal value_changed(ratio: float)

const MARKS: Array[float] = [0.25, 0.5, 0.75, 1.0]

var ratio: float = 1.0
var _dragging := false


func _ready() -> void:
	custom_minimum_size = Vector2(220, 28)
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func set_ratio(next: float) -> void:
	var snapped := clampf(snappedf(next, 0.01), 0.0, 1.0)
	if is_equal_approx(snapped, ratio):
		queue_redraw()
		return
	ratio = snapped
	queue_redraw()
	value_changed.emit(ratio)


func _gui_input(event: InputEvent) -> void:
	var press := event as InputEventMouseButton
	if press != null and press.button_index == MOUSE_BUTTON_LEFT:
		_dragging = press.pressed
		if press.pressed:
			_set_from_local(press.position.x)
		accept_event()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _dragging:
		_set_from_local(motion.position.x)
		accept_event()


## Left / right on a controller ([PadNav]): a tenth of a tank.
func pad_step(dir: int) -> bool:
	set_ratio(ratio + 0.1 * float(dir))
	return true


func _set_from_local(x: float) -> void:
	var span := _track_right() - _track_left()
	if span <= 1.0:
		return
	set_ratio(clampf((x - _track_left()) / span, 0.0, 1.0))


func _draw() -> void:
	var y := size.y * 0.5
	var left := _track_left()
	var right := _track_right()
	draw_rect(Rect2(left, y - 4.0, right - left, 8.0), UITheme.SLOT_EMPTY)
	var fill_w := (right - left) * ratio
	if fill_w > 0.5:
		draw_rect(Rect2(left, y - 4.0, fill_w, 8.0), UITheme.ACCENT_DIM)
	for mark: float in MARKS:
		var x := lerpf(left, right, mark)
		draw_rect(Rect2(x - 1.0, y - 8.0, 2.0, 16.0), Color.WHITE)
	var grab_x := lerpf(left, right, ratio)
	draw_rect(Rect2(grab_x - 4.0, y - 9.0, 8.0, 18.0), Color.WHITE)


func _track_left() -> float:
	return 6.0


func _track_right() -> float:
	return maxf(size.x - 6.0, _track_left() + 8.0)
