class_name HoodGml
extends RefCounted

## Mods made for the Godot Mod Loader (GodotModding): a folder with a
## [code]manifest.json[/code] and a [code]mod_main.gd[/code], packed as
## [code]mods-unpacked/<Namespace-Name>/[/code]. [code]HoodModLoader[/code]
## runs them through this small compatibility layer:
##   - their files are mounted at [code]res://mods-unpacked/<Namespace-Name>/[/code],
##     where their scripts expect them;
##   - every script of theirs that names [code]ModLoaderMod[/code],
##     [code]ModLoaderLog[/code], [code]ModLoaderConfig[/code],
##     [code]ModLoaderUtils[/code] or [code]ModLoader[/code] gets a
##     [code]const[/code] line pointing at the game's stand-in for it
##     ([method rewrite], in the mod's cached pack only);
##   - [code]mod_main.gd[/code] is made in the loader's early phase, before
##     the game's own scripts are used, so
##     [code]install_script_extension[/code] works ([method extend]: the
##     extension takes over its parent script's path), and joins the tree
##     once every autoload is up.
## Calls the layer does not support log a line naming the call and do
## nothing. Uses no autoload: it runs before they exist.

const MANIFEST := "manifest.json"
const MAIN := "mod_main.gd"
const UNPACKED := "mods-unpacked"
const DIR := "res://scripts/modding/gml/"
## The Godot Mod Loader's class names -> the game's stand-ins.
const SHIMS := {
	"ModLoaderMod": DIR + "mod_loader_mod.gd",
	"ModLoaderLog": DIR + "mod_loader_log.gd",
	"ModLoaderConfig": DIR + "mod_loader_config.gd",
	"ModLoaderUtils": DIR + "mod_loader_utils.gd",
	"ModLoader": DIR + "mod_loader.gd",
}
const MAX_SCHEMA_BYTES := 64 * 1024
const CONFIG_DIR := "user://mod_configs"

const REASON_NAME := "manifest.json: \"name\" is missing or not allowed."
const NOTE_UNSUPPORTED := "%s is not supported in HOOD: nothing was done."  # NO_TRANSLATE

## The loader ([code]HoodModLoader[/code]), set before any mod_main.gd is made.
static var loader: Node
## Every Godot Mod Loader mod the loader mounted: its "Namespace-Name" ->
## {id, raw, dir, manifest, schema}.
static var mods := {}
## Scripts and scenes that took over a game path (kept alive here).
static var _keep: Array = []
## The current config name per mod ("Namespace-Name" -> name).
static var _current := {}


# --------------------------------------------------------------------------
# manifest.json
# --------------------------------------------------------------------------

## Reads a Godot Mod Loader manifest.json (JSON.parse only). Returns {ok,
## error, manifest, raw, schema}: `manifest` in the game's mod.json shape
## ([method HoodMods.blank_manifest]), `raw` "Namespace-Name" (the folder its
## files sit in), `schema` its config_schema (or {}).
static func read_manifest(text: String) -> Dictionary:
	var out := {"ok": false, "error": "", "manifest": HoodMods.blank_manifest(""), "raw": "", "schema": {}}
	if text.strip_edges() == "":
		out["error"] = HoodMods.REASON_NO_MANIFEST
		return out
	if text.to_utf8_buffer().size() > HoodMods.MANIFEST_MAX_BYTES:
		out["error"] = HoodMods.REASON_TOO_BIG
		return out
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		out["error"] = HoodMods.REASON_NOT_OBJECT
		return out
	var raw: Dictionary = json.data
	var name: Variant = raw.get("name")
	var space: Variant = raw.get("namespace", "")
	if not name is String or String(name) == "" or String(name).length() > HoodMods.NAME_MAX or not space is String:
		out["error"] = REASON_NAME
		return out
	var folder := (String(space) + "-" + String(name)) if String(space) != "" else String(name)
	var id := HoodMods.norm_id(folder)
	if not HoodMods.valid_id(id) or HoodMods.safe_rel(folder) != folder or folder.contains("/"):
		out["error"] = HoodMods.REASON_BAD_ID
		return out
	var m: Dictionary = out["manifest"]
	m["id"] = id
	m["raw_id"] = HoodMods.plain_text(folder).substr(0, 80)
	m["name"] = HoodMods.plain_text(String(name).replace("_", " ")).substr(0, HoodMods.NAME_MAX)
	var version := HoodMods.clean_version(raw.get("version_number", ""))
	m["version"] = version if version != "" else "1.0"
	if raw.get("description") is String:
		m["description"] = HoodMods.plain_text(String(raw["description"])).substr(0, HoodMods.DESCRIPTION_MAX)
	var godot: Dictionary = {}
	if raw.get("extra") is Dictionary and (raw["extra"] as Dictionary).get("godot") is Dictionary:
		godot = (raw["extra"] as Dictionary)["godot"]
	var authors := PackedStringArray()
	if godot.get("authors") is Array:
		for value: Variant in (godot["authors"] as Array).slice(0, 8):
			if value is String:
				authors.append(HoodMods.plain_text(String(value)).substr(0, 40))
	m["author"] = ", ".join(authors).substr(0, HoodMods.NAME_MAX) if not authors.is_empty() \
		else HoodMods.plain_text(String(space)).substr(0, HoodMods.NAME_MAX)
	if raw.get("dependencies") is Array:
		for value: Variant in (raw["dependencies"] as Array).slice(0, HoodMods.MAX_DEPENDENCIES):
			if value is String and HoodMods.valid_id(HoodMods.norm_id(String(value))):
				(m["dependencies"] as Array).append(HoodMods.norm_id(String(value)))
	# Godot Mod Loader mods change the game's scripts: every player needs them.
	m["kind"] = HoodMods.KIND_GAMEPLAY
	m["entry"] = MAIN
	if godot.get("config_schema") is Dictionary and JSON.stringify(godot["config_schema"]).length() <= MAX_SCHEMA_BYTES:
		out["schema"] = godot["config_schema"]
	out["raw"] = folder
	out["ok"] = true
	return out


# --------------------------------------------------------------------------
# Scripts
# --------------------------------------------------------------------------

## [param source] with a [code]const Name = preload(...)[/code] line at its end
## for each Godot Mod Loader class it names and does not declare itself.
static func rewrite(source: String) -> String:
	var tail := ""
	for name: String in SHIMS:
		if RegEx.create_from_string("\\b%s\\b" % name).search(source) == null:
			continue
		if RegEx.create_from_string("(?m)^\\s*(static\\s+)?(const|var|class_name|class|enum|signal|func)\\s+%s\\b" % name).search(source) != null:
			continue
		tail += "const %s = preload(\"%s\")\n" % [name, SHIMS[name]]  # NO_TRANSLATE
	if tail == "":
		return source
	return source.rstrip(" \t\r\n") + "\n\n\n# HOOD: the Godot Mod Loader classes this script uses (scripts/modding/gml).\n" + tail  # NO_TRANSLATE


## "res://mods-unpacked/Author-Mod/extensions/x.gd" -> "Author-Mod" ("" = none).
static func mod_of(path: String) -> String:
	var found := RegEx.create_from_string("mods-unpacked/([^/]+)/").search(path)
	return found.get_string(1) if found != null else ""


## The mod [param mod_id] ("Namespace-Name" or the game's id for it): its row
## in [member mods], {} when unknown.
static func info(mod_id: String) -> Dictionary:
	if mods.has(mod_id):
		return mods[mod_id]
	var id := HoodMods.norm_id(mod_id)
	for raw: String in mods:
		if String((mods[raw] as Dictionary).get("id", "")) == id:
			return mods[raw]
	return {}


## [code]install_script_extension[/code]: the script at [param child_path]
## extends a game script by its path; from now on that path gives the
## extension, so every object made after this uses it. The loader's own
## scripts can't be extended. False (and a log line) when it can't be done.
static func extend(child_path: String, mod_id: String = "") -> bool:
	var child := ResourceLoader.load(child_path) as Script if ResourceLoader.exists(child_path) else null
	var parent := child.get_base_script() if child != null else null
	if parent == null or parent.resource_path == "" or not parent.resource_path.begins_with("res://"):
		log_line("install_script_extension: %s does not extend a script by its path" % child_path, mod_id, true)  # NO_TRANSLATE
		return false
	var parent_path := parent.resource_path
	if HoodMods.protected(parent_path.trim_prefix("res://")) or parent_path.begins_with("res://%s/" % UNPACKED):
		log_line("install_script_extension: %s can't be extended" % parent_path, mod_id, true)  # NO_TRANSLATE
		return false
	_keep.append(child)
	child.take_over_path(parent_path)
	log_line("extended %s with %s" % [parent_path, child_path], mod_id, false)  # NO_TRANSLATE
	return true


## Keeps [param resource] alive (something that took over a path).
static func keep(resource: Resource) -> void:
	_keep.append(resource)


## A call the layer has no stand-in for: one log line, nothing else.
static func unsupported(call_name: String, mod_id: String = "") -> void:
	log_line(NOTE_UNSUPPORTED % call_name, mod_id, true)


## One line in the mods log, tagged with the mod.
static func log_line(text: Variant, mod_id: Variant = "", error: bool = false) -> void:
	var line := ("[%s] " % str(mod_id) if str(mod_id) != "" else "") + ("ERROR: " if error else "") + str(text)  # NO_TRANSLATE
	var to: Node = loader if loader != null and is_instance_valid(loader) else HoodMods.loader()
	if to != null and to.has_method(&"log_mod"):
		to.call(&"log_mod", line)
	else:
		print("[Mods] ", line)


# --------------------------------------------------------------------------
# Config (ModLoaderConfig)
# --------------------------------------------------------------------------

## The defaults of a config_schema (its "properties" with "default").
static func schema_defaults(schema: Variant) -> Dictionary:
	var out := {}
	if not schema is Dictionary or not (schema as Dictionary).get("properties") is Dictionary:
		return out
	var props: Dictionary = (schema as Dictionary)["properties"]
	for key: Variant in props:
		var prop: Variant = props[key]
		if not prop is Dictionary:
			continue
		if (prop as Dictionary).has("default"):
			out[key] = (prop as Dictionary)["default"]
		elif String((prop as Dictionary).get("type", "")) == "object":
			out[key] = schema_defaults(prop)
	return out


## Where a mod's config is saved: user://mod_configs/<Namespace-Name>/<name>.json.
static func config_path(mod_id: String, config_name: String) -> String:
	var raw := String(info(mod_id).get("raw", mod_id))
	var file := HoodMods.slug(config_name) if HoodMods.slug(config_name) != "" else "default"
	return CONFIG_DIR.path_join(raw if HoodMods.safe_rel(raw) == raw and not raw.contains("/") else "unknown").path_join(file + ".json")


static func current_config_name(mod_id: String) -> String:
	return String(_current.get(String(info(mod_id).get("raw", mod_id)), "default"))


static func set_current_config_name(mod_id: String, config_name: String) -> void:
	_current[String(info(mod_id).get("raw", mod_id))] = config_name


# --------------------------------------------------------------------------
# Mod data (ModLoaderMod.get_mod_data)
# --------------------------------------------------------------------------

## What the Godot Mod Loader calls a mod's manifest.
class ModManifest extends RefCounted:
	var name := ""
	var mod_namespace := ""
	var version_number := ""
	var description := ""
	var website_url := ""
	var dependencies: PackedStringArray = []
	var authors: PackedStringArray = []
	var config_schema := {}

	func get_mod_id() -> String:
		return mod_namespace + "-" + name if mod_namespace != "" else name


## What the Godot Mod Loader calls a mod's data.
class ModData extends RefCounted:
	var dir_name := ""
	var dir_path := ""
	var is_loadable := true
	var is_active := true
	var importance := 0
	var manifest: ModManifest
	var current_config: Variant = null

	func get_mod_id() -> String:
		return dir_name


## A [ModData] for [param mod_id], or null when it is not running here.
static func mod_data(mod_id: String) -> ModData:
	var row := info(mod_id)
	if row.is_empty():
		return null
	var data := ModData.new()
	data.dir_name = String(row["raw"])
	data.dir_path = String(row["dir"])
	data.manifest = ModManifest.new()
	var raw := String(row["raw"])
	data.manifest.mod_namespace = raw.get_slice("-", 0) if raw.contains("-") else ""
	data.manifest.name = raw.substr(raw.find("-") + 1) if raw.contains("-") else raw
	data.manifest.version_number = String((row["manifest"] as Dictionary).get("version", ""))
	data.manifest.description = String((row["manifest"] as Dictionary).get("description", ""))
	data.manifest.dependencies = PackedStringArray((row["manifest"] as Dictionary).get("dependencies", []))
	data.manifest.authors = PackedStringArray([String((row["manifest"] as Dictionary).get("author", ""))])
	data.manifest.config_schema = row.get("schema", {})
	return data
