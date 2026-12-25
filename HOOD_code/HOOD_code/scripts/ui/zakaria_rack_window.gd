extends JuicyWindow

## Zakaria's build window: "Build me a printer" in his dialogue opens it
## ([GangContactNpc], his [ContactCatalog] `window` row). The body is a
## [ZakariaBuildView] bound to his HQ bench.

const BuildView := preload("res://scripts/ui/zakaria_build_view.gd")
const Catalog := preload("res://scripts/props/zakaria_catalog.gd")

@onready var close_button: Button = %CloseButton
@onready var title_label: Label = %TitleLabel

var _view: Control
var _rack: Node


func _on_ready_configured() -> void:
	close_button.pressed.connect(close)
	for node_name: String in ["HintLabel", "JobLabel", "Columns"]:  # NO_TRANSLATE
		var node := get_node_or_null("Panel/Margin/VBox/" + node_name)
		if node is CanvasItem:
			(node as CanvasItem).visible = false
	var host := close_button.get_parent().get_parent() as VBoxContainer
	_view = BuildView.new()
	_view.visible = false
	if host != null:
		host.add_child(_view)


func bind_container(node: Node) -> void:
	var n := node
	while n != null and not n.has_method("request_build"):
		n = n.get_parent()
	_rack = n


func _on_before_open() -> void:
	if title_label != null:
		title_label.text = "ZAKARIA"
	if _rack == null or not is_instance_valid(_rack):
		_rack = Catalog.find_rack(get_tree())
	if _view == null:
		return
	if _view.has_method("bind_rack"):
		_view.call("bind_rack", _rack)
	_view.call("set_active", true)


func _on_before_close() -> void:
	if _view != null and _view.has_method("set_active"):
		_view.call("set_active", false)
	UIManager.hide_item_tip()
