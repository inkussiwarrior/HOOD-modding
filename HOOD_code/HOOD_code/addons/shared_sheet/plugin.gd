@tool
extends EditorPlugin

var _import_plugin: EditorScenePostImportPlugin


func _enter_tree() -> void:
	_import_plugin = preload("res://addons/shared_sheet/import_plugin.gd").new()
	add_scene_post_import_plugin(_import_plugin)


func _exit_tree() -> void:
	if _import_plugin == null:
		return
	remove_scene_post_import_plugin(_import_plugin)
	_import_plugin = null


func _get_plugin_name() -> String:
	return "Shared Sheet Import"
