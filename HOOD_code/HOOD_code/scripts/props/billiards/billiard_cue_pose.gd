@tool
extends Node3D

## Poses the cue model child so its tip points along [member tip_direction]
## and the grip point sits on this node's origin. Used by the held cue scenes.

## Cue.glb runs along +X: butt at -0.503, tip at +0.992.
const BUTT_X := -0.503

@export var tip_direction := Vector3(0.0, 0.0, -1.0):
	set(value):
		tip_direction = value
		_pose()
## Grip point, in metres from the butt.
@export_range(0.0, 1.4, 0.01) var grip_from_butt := 0.3:
	set(value):
		grip_from_butt = value
		_pose()
@export var model_path: NodePath = ^"Model"


func _ready() -> void:
	_pose()
	if not Engine.is_editor_hint():
		var model := get_node_or_null(model_path)
		if model != null:
			PropFinish.flatten(model)
			for node: Node in model.find_children("*", "MeshInstance3D", true, false):
				(node as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _pose() -> void:
	if not is_inside_tree():
		return
	var model := get_node_or_null(model_path) as Node3D
	if model == null or tip_direction.length_squared() < 1e-6:
		return
	var x := tip_direction.normalized()
	var helper := Vector3.RIGHT if absf(x.x) < 0.9 else Vector3.UP
	var z := x.cross(helper).normalized()
	var y := z.cross(x)
	var b := Basis(x, y, z)
	model.transform = Transform3D(b, -(b * Vector3(BUTT_X + grip_from_butt, 0.0, 0.0)))
