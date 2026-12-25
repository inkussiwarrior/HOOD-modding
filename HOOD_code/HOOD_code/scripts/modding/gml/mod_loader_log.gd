extends RefCounted

## The Godot Mod Loader's [code]ModLoaderLog[/code], as HOOD runs it
## ([HoodGml]): every line goes to the mods log (user://mods_log.txt).


static func fatal(message: Variant, mod_name: Variant = "", _only_once := false) -> void:
	HoodGml.log_line("FATAL: " + str(message), mod_name, true)  # NO_TRANSLATE


static func error(message: Variant, mod_name: Variant = "", _only_once := false) -> void:
	HoodGml.log_line(message, mod_name, true)


static func warning(message: Variant, mod_name: Variant = "", _only_once := false) -> void:
	HoodGml.log_line("warning: " + str(message), mod_name, false)  # NO_TRANSLATE


static func info(message: Variant, mod_name: Variant = "", _only_once := false) -> void:
	HoodGml.log_line(message, mod_name, false)


static func success(message: Variant, mod_name: Variant = "", _only_once := false) -> void:
	HoodGml.log_line(message, mod_name, false)


static func hint(message: Variant, mod_name: Variant = "", _only_once := false) -> void:
	HoodGml.log_line(message, mod_name, false)


static func debug(message: Variant, mod_name: Variant = "", _only_once := false) -> void:
	HoodGml.log_line(message, mod_name, false)


static func debug_json_print(message: Variant, json_printable: Variant, mod_name: Variant = "", _only_once := false) -> void:
	HoodGml.log_line("%s %s" % [message, JSON.stringify(json_printable)], mod_name, false)


static func get_all_as_string() -> Array:
	HoodGml.unsupported("ModLoaderLog.get_all_as_string")  # NO_TRANSLATE
	return []


static func get_by_mod_as_string(_mod_name: String) -> Array:
	HoodGml.unsupported("ModLoaderLog.get_by_mod_as_string")  # NO_TRANSLATE
	return []


static func get_all_as_resource() -> Array:
	HoodGml.unsupported("ModLoaderLog.get_all_as_resource")  # NO_TRANSLATE
	return []


static func get_by_mod_as_resource(_mod_name: String) -> Array:
	HoodGml.unsupported("ModLoaderLog.get_by_mod_as_resource")  # NO_TRANSLATE
	return []
