extends JuicyWindow

## Readout for a fuse box (always live): total watt draw across every rack on
## its line, plus a flavour graph. No watt limit. HOW opens a wiring sketch.

const PANEL_SIMPLE := Vector4(-200.0, -110.0, 200.0, 110.0)
const PANEL_USAGE := Vector4(-220.0, -180.0, 220.0, 180.0)
const PANEL_SKETCH := Vector4(-240.0, -220.0, 240.0, 220.0)

@onready var title_label: Label = %TitleLabel
@onready var status_label: Label = %StatusLabel
@onready var hint_label: Label = %HintLabel
@onready var close_button: Button = %CloseButton
@onready var how_button: Button = %HowButton
@onready var numbers: Control = %Numbers
@onready var usage_label: Label = %UsageLabel
@onready var graph: Control = %Graph
@onready var sketch: Control = %Sketch

## Readout refresh cadence while open ([method _process]).
const REFRESH_SECONDS := 0.25

var _refresh_left := 0.0
## Last status colour set ([method _status_color]).
var _shown_color := Color(0, 0, 0, 0)
var _box: CircuitNode
var _sketch_open := false


func _on_ready_configured() -> void:
	close_button.pressed.connect(close)
	how_button.pressed.connect(_toggle_sketch)


func bind_box(node: Node) -> void:
	var n := node
	while n != null and not (n is CircuitNode):
		n = n.get_parent()
	_box = n as CircuitNode


func _on_before_open() -> void:
	_refresh_left = REFRESH_SECONDS
	_sketch_open = false
	_refresh()
	set_process(true)


func _on_before_close() -> void:
	set_process(false)
	_sketch_open = false
	if graph != null:
		graph.set_process(false)
	_box = null


func _process(delta: float) -> void:
	if not is_open:
		return
	# A few times a second: the readout walks the circuit, and every status
	# colour override re-themed the label each frame.
	_refresh_left -= delta
	if _refresh_left > 0.0:
		return
	_refresh_left = REFRESH_SECONDS
	_refresh()


## [member status_label]'s font colour, set only when it changes.
func _status_color(color: Color) -> void:
	if color == _shown_color:
		return
	_shown_color = color
	status_label.add_theme_color_override(&"font_color", color)


func _refresh() -> void:
	if _box == null or not is_instance_valid(_box):
		title_label.text = "FUSE BOX"
		status_label.text = "No box."
		hint_label.text = ""
		_show_usage(false)
		return
	title_label.text = _box.display_label().to_upper()
	var live := CircuitNet.is_powered(_box)
	var show_usage := _box.kind == &"fuse_out"
	_show_usage(show_usage)
	if show_usage:
		_refresh_usage(live)
	elif live:
		status_label.text = "Powered."
		_status_color(UITheme.GOOD)
	else:
		status_label.text = "No power."
		_status_color(UITheme.ERROR)
	if show_usage:
		InputHints.show_in(hint_label, "[use_item] Here, then a splitter or rack  [alt_use_item] Unplug")
	else:
		InputHints.show_in(hint_label, "")


func _refresh_usage(live: bool) -> void:
	var stats: Dictionary = CircuitNet.load_stats(_box)
	var used := int(stats.get("used", 0))
	var peak := int(stats.get("peak", 0))
	var racks := int(stats.get("racks", 0))
	usage_label.text = "%d W" % used
	graph.set("live", live)
	graph.set("ratio", float(used) / float(maxi(maxi(peak, used), 1)))
	if not live:
		status_label.text = "No power."
		_status_color(UITheme.WARN)
	elif racks <= 0:
		status_label.text = "Powered. Plug a rack in."
		_status_color(UITheme.GOOD)
	else:
		status_label.text = Loc.plural("%d rack powered.", "%d racks powered.", racks) % racks
		_status_color(UITheme.GOOD)


func _toggle_sketch() -> void:
	_sketch_open = not _sketch_open
	_apply_layout(_box != null and is_instance_valid(_box) and _box.kind == &"fuse_out")
	if sketch != null:
		sketch.queue_redraw()


func _show_usage(on: bool) -> void:
	_apply_layout(on)


func _apply_layout(is_out: bool) -> void:
	if how_button != null:
		how_button.visible = is_out
		how_button.text = "BACK" if _sketch_open else "HOW"
	var meters := is_out and not _sketch_open
	if numbers != null:
		numbers.visible = meters
	if graph != null:
		graph.visible = meters
		graph.set_process(meters and is_open)
	if sketch != null:
		sketch.visible = is_out and _sketch_open
	if hint_label != null:
		hint_label.visible = not _sketch_open
	if status_label != null:
		status_label.visible = not (is_out and _sketch_open)
	if _panel == null:
		return
	var box := PANEL_SIMPLE
	if is_out:
		box = PANEL_SKETCH if _sketch_open else PANEL_USAGE
	_panel.offset_left = box.x
	_panel.offset_top = box.y
	_panel.offset_right = box.z
	_panel.offset_bottom = box.w
