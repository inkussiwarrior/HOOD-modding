extends JuicyWindow

## Live watt draw and shelves in use for a printer rack. Numbers are real; the
## graph is flavour. There is no rack fuse: a live rack powers every shelf.

@onready var title_label: Label = %TitleLabel
@onready var usage_label: Label = %UsageLabel
@onready var shelf_label: Label = %ShelfLabel
@onready var status_label: Label = %StatusLabel
@onready var graph: Control = %Graph
@onready var close_button: Button = %CloseButton

## Readout refresh cadence while open ([method _process]).
const REFRESH_SECONDS := 0.25

var _refresh_left := 0.0
## Last status colour set ([method _status_color]).
var _shown_color := Color(0, 0, 0, 0)
var _rack: MoneyPrinterRack


func _on_ready_configured() -> void:
	close_button.pressed.connect(close)


func bind_rack(node: Node) -> void:
	var n := node
	while n != null and not (n is MoneyPrinterRack):
		n = n.get_parent()
	_rack = n as MoneyPrinterRack


func _on_before_open() -> void:
	_refresh_left = REFRESH_SECONDS
	_refresh()
	set_process(true)
	if graph != null:
		graph.set_process(true)


func _on_before_close() -> void:
	set_process(false)
	if graph != null:
		graph.set_process(false)
	_rack = null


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
	if _rack == null or not is_instance_valid(_rack):
		usage_label.text = "—"
		shelf_label.text = "—"
		status_label.text = "No rack."
		graph.set("live", false)
		graph.set("ratio", 0.0)
		return
	var used := _rack.watt_usage()
	var live := _rack.is_circuit_live()
	title_label.text = "RACK POWER"
	usage_label.text = "%d W" % used
	shelf_label.text = "%d / %d" % [_rack.mounted_count(), _rack.slot_count()]
	graph.set("live", live)
	graph.set("ratio", float(used) / float(maxi(_rack.watt_peak(), 1)))
	if not live:
		status_label.text = "No power. Wire the fuse box to this rack."
		_status_color(UITheme.WARN)
	else:
		status_label.text = "Powered."
		_status_color(UITheme.GOOD)
