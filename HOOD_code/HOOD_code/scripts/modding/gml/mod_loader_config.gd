extends RefCounted

## The Godot Mod Loader's [code]ModLoaderConfig[/code], as HOOD runs it
## ([HoodGml]): a mod's configs are the defaults of the config_schema in its
## manifest.json laid under what was saved in
## [code]user://mod_configs/<Namespace-Name>/<name>.json[/code].


class ModConfig extends RefCounted:
	var name := "default"
	var mod_id := ""
	var schema := {}
	var data := {}
	var save_path := ""

	func is_valid() -> bool:
		return true

	func save_to_file() -> bool:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(save_path.get_base_dir()))
		var f := FileAccess.open(save_path, FileAccess.WRITE)
		if f == null:
			return false
		f.store_string(JSON.stringify(data, "\t"))
		return true


static func get_config(mod_id: String, config_name: String = "default") -> ModConfig:
	var c := ModConfig.new()
	c.mod_id = mod_id
	c.name = config_name
	c.schema = get_config_schema(mod_id)
	c.data = HoodGml.schema_defaults(c.schema)
	c.save_path = HoodGml.config_path(mod_id, config_name)
	if FileAccess.file_exists(c.save_path):
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(c.save_path)) == OK and json.data is Dictionary:
			c.data.merge(json.data, true)
	return c


static func get_current_config(mod_id: String) -> ModConfig:
	return get_config(mod_id, HoodGml.current_config_name(mod_id))


static func get_default_config(mod_id: String) -> ModConfig:
	return get_config(mod_id, "default")


static func get_current_config_name(mod_id: String) -> String:
	return HoodGml.current_config_name(mod_id)


static func get_configs(mod_id: String) -> Dictionary:
	return {"default": get_default_config(mod_id)}


static func get_config_schema(mod_id: String) -> Dictionary:
	return (HoodGml.info(mod_id).get("schema", {}) as Dictionary).duplicate(true)


static func get_schema_for_prop(config: ModConfig, prop: String) -> Dictionary:
	var props: Variant = config.schema.get("properties", {}) if config != null else {}
	return (props as Dictionary).get(prop, {}) if props is Dictionary and (props as Dictionary).get(prop) is Dictionary else {}


static func create_config(mod_id: String, config_name: String, config_data: Dictionary) -> ModConfig:
	var c := get_config(mod_id, config_name)
	c.data.merge(config_data, true)
	c.save_to_file()
	return c


static func update_config(config: ModConfig) -> ModConfig:
	if config != null:
		config.save_to_file()
	return config


static func set_current_config(config: ModConfig) -> void:
	if config != null:
		HoodGml.set_current_config_name(config.mod_id, config.name)


static func is_config_default(config: ModConfig) -> bool:
	return config != null and config.name == "default"


static func delete_config(_config: ModConfig) -> bool:
	HoodGml.unsupported("ModLoaderConfig.delete_config")  # NO_TRANSLATE
	return false


## The Godot Mod Loader 5.x name for the current config's data.
static func get_mod_config(mod_id: String = "", key: String = "") -> Variant:
	var data := get_current_config(mod_id).data
	return data.get(key) if key != "" else data
