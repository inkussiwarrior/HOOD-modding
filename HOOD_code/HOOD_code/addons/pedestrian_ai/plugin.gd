@tool
extends EditorPlugin

const PATH_SCRIPT := preload("res://addons/pedestrian_ai/scripts/pedestrian_path.gd")


func _enter_tree() -> void:
	add_custom_type("PedestrianPath", "Path3D", PATH_SCRIPT, null)


func _exit_tree() -> void:
	remove_custom_type("PedestrianPath")
