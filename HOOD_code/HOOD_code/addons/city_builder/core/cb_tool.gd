@tool
class_name CBTool
extends RefCounted

## One City Builder tab. The plugin sets [member ctx], calls [method build_panel]
## once, then [method activate] / [method deactivate] as the tab is shown or hidden
## and routes 3D viewport input to [method forward_input] while it is active.
## Contract: .claude/team/CITY_BUILDER.md.

var ctx: CBContext


func get_title() -> String:
	return "Tab"


func build_panel(_parent: Control) -> void:
	pass


func activate() -> void:
	pass


## Drops any armed item and clears previews.
func deactivate() -> void:
	pass


## Return EditorPlugin.AFTER_GUI_INPUT_STOP to consume the event. Consume only
## while armed or dragging so editor navigation keeps working.
func forward_input(_camera: Camera3D, _event: InputEvent) -> int:
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func draw_overlay(_overlay: Control) -> void:
	pass


## The plugin is being disabled: drop gizmo plugins, previews and signals.
func cleanup() -> void:
	pass
