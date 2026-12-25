class_name BilliardHud
extends CanvasLayer

## Overlay for the local billiards player: table status, the shot power meter
## and the cue tip (spin) dial. Control hints go to the HUD's [InputHints] box.
## Owned by the billiards local control and freed with it.
##
## The dial and the bar stand in one column on the right, dial on top, with
## the bar's foot over the room the aiming hint rows take ([method _layout]),
## so neither covers a key at any UI Scale or in a long locale.

const DIAL_SIZE := 58.0
const HINT_SOURCE := &"billiards"
const HINT_PRIORITY := 10
## Column top (under the compass row) and the gaps between dial, bar, POWER
## and the hint rows.
const COLUMN_TOP := 52.0
const GAP := 10.0
## Height of the POWER label hung under the bar, plus its 4 px drop.
const LABEL_H := 26.0
## Bar height: this share of the screen, shrunk when the column is short.
const BAR_SHARE := 0.3
const BAR_MIN := 80.0
## Row pitch used before the hint box has laid out a row.
const ROW_PITCH_GUESS := 30.0

var _root: Control
var _status: Label
var _power: Control
var _power_fill: ColorRect
var _power_label: Label
var _dial: Control
var _spin := Vector2.ZERO
var _aim_row_count := aim_rows().size()


func _ready() -> void:
	layer = 6
	var root := Control.new()
	_root = root
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_status = _make_label(root, UIThemeClassic.FONT_MD, 0.1)
	_status.add_theme_color_override("font_color", UIThemeClassic.TEXT_DIM)

	_power = Control.new()
	_power.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power.anchor_left = 0.9
	_power.anchor_right = 0.9
	_power.offset_left = -9.0
	_power.offset_right = 9.0
	root.add_child(_power)
	var frame := Panel.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := StyleBoxFlat.new()
	box.bg_color = Color(UIThemeClassic.BG, 0.72)
	box.border_color = UIThemeClassic.PANEL_HOVER
	box.set_border_width_all(2)
	frame.add_theme_stylebox_override("panel", box)
	_power.add_child(frame)
	_power_fill = ColorRect.new()
	_power_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_fill.anchor_left = 0.0
	_power_fill.anchor_right = 1.0
	_power_fill.anchor_top = 1.0
	_power_fill.anchor_bottom = 1.0
	_power_fill.offset_left = 3.0
	_power_fill.offset_right = -3.0
	_power_fill.offset_bottom = -3.0
	_power.add_child(_power_fill)
	_power_label = Label.new()
	UIThemeClassic.apply_label(_power_label, true)
	_power_label.add_theme_font_size_override("font_size", UIThemeClassic.FONT_SM)
	_power_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_power_label.anchor_left = 0.5
	_power_label.anchor_right = 0.5
	_power_label.anchor_top = 1.0
	_power_label.anchor_bottom = 1.0
	_power_label.offset_left = -30.0
	_power_label.offset_right = 30.0
	_power_label.offset_top = 4.0
	_power_label.offset_bottom = 22.0
	_power_label.text = "POWER"
	_power.add_child(_power_label)

	_dial = Control.new()
	_dial.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dial.anchor_left = 0.9
	_dial.anchor_right = 0.9
	_dial.offset_left = -DIAL_SIZE * 0.5
	_dial.offset_right = DIAL_SIZE * 0.5
	_dial.draw.connect(_draw_dial)
	root.add_child(_dial)

	show_aim(false)


func _exit_tree() -> void:
	InputHints.clear(HINT_SOURCE)


func _process(_delta: float) -> void:
	if _power.visible:
		_layout()


## Stacks dial, bar and POWER up from the top of the aiming hint rows. The
## rows kept clear are the tallest set ([method aim_rows] plus the title)
## measured from the box's bottom, so the bar holds still while the rows
## change mid-aim (pulling shows two).
func _layout() -> void:
	var screen := _root.size
	var floor_y := _hints_top(screen.y) - GAP
	var bar_bottom := floor_y - LABEL_H
	var bar_h := clampf(bar_bottom - COLUMN_TOP - DIAL_SIZE - GAP, BAR_MIN, screen.y * BAR_SHARE)
	var bar_top := bar_bottom - bar_h
	_power.offset_top = bar_top
	_power.offset_bottom = bar_bottom
	_dial.offset_top = bar_top - GAP - DIAL_SIZE
	_dial.offset_bottom = bar_top - GAP


## Top of the room the aiming rows take in the HUD's hint box: its bottom less
## the title and [method aim_rows] at the shown rows' height, or the shown top
## when that is higher.
func _hints_top(screen_h: float) -> float:
	var rows := _aim_row_count
	var box := get_tree().get_first_node_in_group(InputHints.BOX_GROUP) as InputHints
	var chips := box.chips_rect() if box != null else Rect2()
	if not chips.has_area() or box.get_child_count() < 2:
		return screen_h - InputHints.MARGIN.y - (rows + 1) * ROW_PITCH_GUESS
	var sep := float(box.get_theme_constant(&"separation"))
	var title_h := (box.get_child(0) as Control).size.y
	var row_h := (box.get_child(box.get_child_count() - 1) as Control).size.y
	return minf(chips.position.y, chips.end.y - title_h - rows * (row_h + sep))


## The hint rows while lining up a shot: the tallest set the table shows.
static func aim_rows() -> Array:
	return [
		["Mouse", "Aim"], ["Shift", "Fine aim"], ["Hold LMB", Loc.text("Shoot", &"billiards")],
		["WASD", Loc.text("Spin", &"billiards")], ["Space", "Center tip"], ["Wheel", "Zoom"],
		["RMB", "Stop aiming"],
	]


## Rows of `[key, action]` for the bottom-right hint box (see [InputHints]).
func set_hints(rows: Array, title: String = "Billiards") -> void:
	InputHints.publish(HINT_SOURCE, rows, title, UIThemeClassic.ACCENT, HINT_PRIORITY)


func set_status(text: String) -> void:
	if _status.text != text:
		_status.text = text


## Shows or hides the power meter and spin dial.
func show_aim(on: bool) -> void:
	_power.visible = on
	_dial.visible = on
	if on:
		_layout()


func set_power(ratio: float) -> void:
	ratio = clampf(ratio, 0.0, 1.0)
	var inner := maxf(_power.size.y - 6.0, 0.0)
	_power_fill.offset_top = -3.0 - inner * ratio
	_power_fill.color = Color(0.35, 0.85, 0.35).lerp(Color(0.95, 0.25, 0.2), ratio)


func set_spin(spin: Vector2) -> void:
	if spin.is_equal_approx(_spin):
		return
	_spin = spin
	_dial.queue_redraw()


func _draw_dial() -> void:
	var r := DIAL_SIZE * 0.5
	var c := Vector2(r, r)
	_dial.draw_circle(c, r, Color(UIThemeClassic.BG, 0.72))
	_dial.draw_circle(c, r - 3.0, Color(0.93, 0.91, 0.84))
	_dial.draw_line(c - Vector2(r - 8.0, 0.0), c + Vector2(r - 8.0, 0.0), Color(0, 0, 0, 0.18), 1.0)
	_dial.draw_line(c - Vector2(0.0, r - 8.0), c + Vector2(0.0, r - 8.0), Color(0, 0, 0, 0.18), 1.0)
	var tip := c + Vector2(_spin.x, -_spin.y) * (r - 9.0)
	_dial.draw_circle(tip, 5.0, Color(0.85, 0.12, 0.1))
	_dial.draw_arc(c, r - 1.0, 0.0, TAU, 32, UIThemeClassic.PANEL_HOVER, 2.0)


func _make_label(parent: Control, font_size: int, at_y: float) -> Label:
	var label := Label.new()
	UIThemeClassic.apply_label(label)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	label.add_theme_constant_override("outline_size", 4)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.anchor_left = 0.0
	label.anchor_right = 1.0
	label.anchor_top = at_y
	label.anchor_bottom = at_y
	label.offset_top = -14.0
	label.offset_bottom = 30.0
	parent.add_child(label)
	return label
