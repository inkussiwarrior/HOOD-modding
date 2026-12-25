@tool
extends EditorExportPlugin

var _export_path := ""


func _get_name() -> String:
	return "WindowsSteamSidecar"


func _export_begin(_features: PackedStringArray, _is_debug: bool, path: String, _flags: int) -> void:
	_export_path = path


func _export_end() -> void:
	if not _export_path.to_lower().ends_with(".exe"):
		return
	var dest_dir := _export_path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(dest_dir)
	# No steam_appid.txt next to a shipped build: Steam passes the app id when
	# the game launches from the library, and a stale file overrides it. The
	# root steam_appid.txt is for editor / dev runs only.
	var stale := dest_dir.path_join("steam_appid.txt")
	if FileAccess.file_exists(stale):
		DirAccess.remove_absolute(stale)
	_copy("res://addons/godotsteam/win64/steam_api64.dll", dest_dir.path_join("steam_api64.dll"))
	print("[Export] Steam sidecar files copied to %s" % dest_dir)


func _copy(from_res: String, dest_abs: String) -> void:
	var src := ProjectSettings.globalize_path(from_res)
	if not FileAccess.file_exists(src):
		push_warning("[Export] missing %s" % from_res)
		return
	var err := DirAccess.copy_absolute(src, dest_abs)
	if err != OK:
		push_warning("[Export] could not copy %s (%d)" % [from_res, err])
