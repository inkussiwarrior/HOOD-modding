extends RefCounted

## The few [code]ModLoaderUtils[/code] helpers Godot Mod Loader mods call
## directly ([HoodGml]).


static func file_exists(path: String) -> bool:
	return FileAccess.file_exists(path) or ResourceLoader.exists(path)


static func dir_exists(path: String) -> bool:
	return DirAccess.dir_exists_absolute(path)


static func get_json_as_dict(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	return json.data if json.parse(FileAccess.get_file_as_string(path)) == OK and json.data is Dictionary else {}


static func get_file_name_from_path(path: String, make_lower_case := true, remove_extension := false) -> String:
	var name := path.get_file()
	if remove_extension:
		name = name.get_basename()
	return name.to_lower() if make_lower_case else name


static func log_fatal(message: Variant, mod_name: Variant = "") -> void:
	HoodGml.log_line("FATAL: " + str(message), mod_name, true)  # NO_TRANSLATE


static func log_error(message: Variant, mod_name: Variant = "") -> void:
	HoodGml.log_line(message, mod_name, true)


static func log_warning(message: Variant, mod_name: Variant = "") -> void:
	HoodGml.log_line("warning: " + str(message), mod_name, false)  # NO_TRANSLATE


static func log_info(message: Variant, mod_name: Variant = "") -> void:
	HoodGml.log_line(message, mod_name, false)


static func log_success(message: Variant, mod_name: Variant = "") -> void:
	HoodGml.log_line(message, mod_name, false)


static func log_debug(message: Variant, mod_name: Variant = "") -> void:
	HoodGml.log_line(message, mod_name, false)
