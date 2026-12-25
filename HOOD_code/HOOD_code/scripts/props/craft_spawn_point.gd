@tool
class_name CraftSpawnPoint
extends Marker3D

## Drop one of these on the bench and set [member item_id]. When a recipe
## needs that item, a sleeping physics piece appears here. Leave [member
## item_id] empty and tick [member is_output] for the finished-item slot.

@export var item_id: StringName = &""
@export var is_output: bool = false


func _ready() -> void:
	if Engine.is_editor_hint() and gizmo_extents < 0.12:
		gizmo_extents = 0.14
