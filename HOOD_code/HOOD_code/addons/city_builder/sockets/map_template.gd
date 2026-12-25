@tool
class_name MapTemplate
extends RefCounted

## New Map: copies [constant TEMPLATE] (the playable world shell: WorldRuntime
## root, environment, sun, spawners, directors, an empty `City`, `Graffiti`,
## `QuestSockets` folders, `SpawnPoints`, `WorldMapRig`, `MenuShot`, ...) to
## `scenes/world/<name>_world.tscn`, which boots with `--world=<name>`
## (Boot._resolve_world_scene). Editor only; the copy needs nothing from
## addons/ at runtime.

const TEMPLATE := "res://addons/city_builder/sockets/world_template.tscn"
const WORLD_DIR := "res://scenes/world/"
const TEMPLATE_ROOT := "[node name=\"TemplateWorld\" type=\"Node3D\""


## "" when [param world_name] can be a new map, else why not.
static func validate(world_name: String, dir := WORLD_DIR) -> String:
	if world_name.is_empty():
		return "Type a name."
	var ok := RegEx.create_from_string("^[a-z][a-z0-9_]*$")
	if ok.search(world_name) == null:
		return "Use lower case letters, digits and _ (like harbour_city)."
	if FileAccess.file_exists(world_path(world_name, dir)) or ResourceLoader.exists(world_path(world_name, dir)):
		return "%s already exists." % world_path(world_name, dir)
	return ""


static func world_path(world_name: String, dir := WORLD_DIR) -> String:
	return dir.path_join("%s_world.tscn" % world_name)


## Root node name: harbour_city -> HarbourCityWorld.
static func root_name(world_name: String) -> String:
	return world_name.to_pascal_case() + "World"


## The template's text for [param world_name]: a fresh uid, the root renamed.
static func build_text(world_name: String) -> String:
	var text := FileAccess.get_file_as_string(TEMPLATE)
	if text.is_empty():
		return ""
	var uid := ResourceUID.id_to_text(ResourceUID.create_id())
	var lines := text.split("\n")
	lines[0] = "[gd_scene format=3 uid=\"%s\"]" % uid
	text = "\n".join(lines)
	text = text.replace(TEMPLATE_ROOT, "[node name=\"%s\" type=\"Node3D\"" % root_name(world_name))
	text = text.replace("--world=<name>", "--world=%s" % world_name)
	return text


## Writes the new world. Returns {path} or {error}.
static func create(world_name: String, dir := WORLD_DIR) -> Dictionary:
	var why := validate(world_name, dir)
	if not why.is_empty():
		return {"error": why}
	var text := build_text(world_name)
	if text.is_empty():
		return {"error": "Cannot read the template %s." % TEMPLATE}
	var path := world_path(world_name, dir)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return {"error": "Cannot write %s (%s)." % [path, error_string(FileAccess.get_open_error())]}
	file.store_string(text)
	file.close()
	return {"path": path}
