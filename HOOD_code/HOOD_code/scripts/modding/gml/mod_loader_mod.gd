extends RefCounted

## The Godot Mod Loader's [code]ModLoaderMod[/code], as HOOD runs it
## ([HoodGml]): the calls mods use most. The rest log a line and do nothing.


static func install_script_extension(child_script_path: String) -> void:
	HoodGml.extend(child_script_path, HoodGml.mod_of(child_script_path))


static func install_script_hooks(_vanilla_script_path: String, hook_script_path: String) -> void:
	HoodGml.unsupported("ModLoaderMod.install_script_hooks (use install_script_extension)", HoodGml.mod_of(hook_script_path))  # NO_TRANSLATE


static func add_hook(_mod_callable: Callable, script_path: String, method_name: String) -> void:
	HoodGml.unsupported("ModLoaderMod.add_hook (%s.%s)" % [script_path, method_name])  # NO_TRANSLATE


static func uninstall_script_extension(extension_script_path: String) -> void:
	HoodGml.unsupported("ModLoaderMod.uninstall_script_extension", HoodGml.mod_of(extension_script_path))  # NO_TRANSLATE


static func register_global_classes_from_array(_new_global_classes: Array) -> void:
	HoodGml.unsupported("ModLoaderMod.register_global_classes_from_array")  # NO_TRANSLATE


static func reload_mods() -> void:
	HoodGml.unsupported("ModLoaderMod.reload_mods")  # NO_TRANSLATE


static func disable_mods() -> void:
	HoodGml.unsupported("ModLoaderMod.disable_mods")  # NO_TRANSLATE


static func disable_mod(_mod_data: Variant) -> void:
	HoodGml.unsupported("ModLoaderMod.disable_mod")  # NO_TRANSLATE


static func refresh_scene(scene_path: String) -> void:
	HoodGml.unsupported("ModLoaderMod.refresh_scene (%s)" % scene_path)  # NO_TRANSLATE


## Adds a translation (a `.translation` or `.po` file of the mod).
static func add_translation(resource_path: String) -> void:
	var t := load(resource_path) as Translation if ResourceLoader.exists(resource_path) else null
	if t == null:
		HoodGml.log_line("add_translation: can't load %s" % resource_path, HoodGml.mod_of(resource_path), true)  # NO_TRANSLATE
		return
	TranslationServer.add_translation(t)


## Loads a game scene, lets [param edit_callable] change it, and makes the game
## use the changed one from now on (scenes already made stay as they are).
static func extend_scene(scene_vanilla_path: String, edit_callable: Callable) -> void:
	var packed := load(scene_vanilla_path) as PackedScene if ResourceLoader.exists(scene_vanilla_path) else null
	if packed == null or HoodMods.protected(scene_vanilla_path.trim_prefix("res://")):
		HoodGml.log_line("extend_scene: can't load %s" % scene_vanilla_path, "", true)  # NO_TRANSLATE
		return
	var root := packed.instantiate()
	edit_callable.call(root)
	var changed := PackedScene.new()
	if changed.pack(root) == OK:
		changed.take_over_path(scene_vanilla_path)
		HoodGml.keep(changed)
	else:
		HoodGml.log_line("extend_scene: can't pack %s" % scene_vanilla_path, "", true)  # NO_TRANSLATE
	root.free()


static func get_mod_data(mod_id: String) -> HoodGml.ModData:
	return HoodGml.mod_data(mod_id)


static func get_mod_data_all() -> Dictionary:
	var out := {}
	for raw: String in HoodGml.mods:
		out[raw] = HoodGml.mod_data(raw)
	return out


static func get_unpacked_dir() -> String:
	return "res://%s/" % HoodGml.UNPACKED


static func is_mod_loaded(mod_id: String) -> bool:
	if HoodGml.loader == null or not is_instance_valid(HoodGml.loader):
		return false
	var row: Dictionary = HoodGml.loader.call(&"mod", HoodMods.norm_id(mod_id))
	return bool(row.get("loaded", false)) and String(row.get("error", "")) == ""


static func is_mod_active(mod_id: String) -> bool:
	return is_mod_loaded(mod_id)
