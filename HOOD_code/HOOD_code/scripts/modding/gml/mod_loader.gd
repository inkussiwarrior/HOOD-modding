extends RefCounted

## The old (5.x) Godot Mod Loader calls that lived on its [code]ModLoader[/code]
## autoload, as HOOD runs them ([HoodGml]).

const Mod := preload("res://scripts/modding/gml/mod_loader_mod.gd")
const Config := preload("res://scripts/modding/gml/mod_loader_config.gd")


static func install_script_extension(child_script_path: String) -> void:
	Mod.install_script_extension(child_script_path)


static func add_translation_from_resource(resource_path: String) -> void:
	Mod.add_translation(resource_path)


static func mod_log(text: Variant, mod_name: Variant = "", _pretty := false) -> void:
	HoodGml.log_line(text, mod_name, false)


static func get_mod_config(mod_id: String = "", key: String = "") -> Variant:
	return Config.get_mod_config(mod_id, key)


static func append_node_in_scene(_modified_scene: Node, _node_name := "", _node_parent: Variant = null,
		_instance_path := "", _is_visible := true) -> void:
	HoodGml.unsupported("ModLoader.append_node_in_scene")  # NO_TRANSLATE


static func save_scene(_modified_scene: Node, scene_path: String) -> void:
	HoodGml.unsupported("ModLoader.save_scene (%s)" % scene_path)  # NO_TRANSLATE
