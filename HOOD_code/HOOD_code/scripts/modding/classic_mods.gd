class_name HoodClassicMods
extends RefCounted

## Classic mods: mods made to sit next to HOOD.exe with their own
## [code]override.cfg[/code] (WAF Core and the like). [code]HoodModLoader[/code]
## finds one by its override.cfg (up to two folders down in a download) and
## runs it without ever writing into the game folder or the player's own
## override.cfg:
##   - its files are mounted at their [code]res://[/code] paths (the loader's
##     overlay pack, like any replacement files);
##   - files under a [code]user://[/code] folder its autoloads load from are
##     placed there while the mod is on ([method place]) and exactly those
##     files are taken back when it is off, stopped or gone ([method sync]);
##     a file the loader did not place is never overwritten or removed;
##   - the autoloads its override.cfg lists are started by the loader as
##     [code]/root/<Name>[/code] (`[autoload_prepend]` ones early);
##   - only harmless settings are applied ([method judge_setting]).
##
## Also reads the player's real override.cfg beside the game
## ([method foreign_override]): scripts it registers run outside Mod Guard;
## the title screen says so once per version of that file ([method override_notice]).
##
## The override.cfg of a mod is untrusted text: it is read by a small parser
## here ([method parse_cfg]), never by ConfigFile (whose values can build
## objects and load resources). Uses no autoload and no game class.

const CFG := "override.cfg"
const SECTION_PREPEND := "autoload_prepend"
const SECTION_AUTOLOAD := "autoload"
## Sections that are not settings.
const NOT_SETTINGS: PackedStringArray = ["autoload_prepend", "autoload", "editor_plugins", "editor"]
## Settings owned by the engine or the game: a classic mod never sets these
## (rendering drivers, paths, the main scene, application/run/*, ...).
const ENGINE_SECTIONS: PackedStringArray = ["application", "audio", "accessibility", "animation", "autoload",
	"autoload_prepend", "debug", "display", "dotnet", "editor", "editor_plugins", "filesystem", "gui",
	"importer_defaults", "input_devices", "internationalization", "layer_names", "memory", "navigation",
	"navigation_2d", "navigation_3d", "network", "physics", "rendering", "threading", "xr", "steam", "collada",
	"shader_globals", "global_group", "compression", "text_server"]
## user:// folders a classic mod may not put files in (the game's own).
const USER_RESERVED: PackedStringArray = ["mod_cache", "mod_publish", "hood_mods", "saves", "logs", "shader_cache",
	"vulkan", "mod_configs"]
## Input events an override.cfg key binding may hold.
const INPUT_EVENTS: PackedStringArray = ["InputEventKey", "InputEventMouseButton", "InputEventJoypadButton",
	"InputEventJoypadMotion"]
## Constructors a setting's value may use (with [constant INPUT_EVENTS] for Object).
const VALUE_CALLS: PackedStringArray = [  # NO_TRANSLATE
	"Object", "Vector2", "Vector2i", "Vector3", "Vector3i", "Color",
	"PackedStringArray", "PackedInt32Array", "PackedInt64Array", "PackedFloat32Array", "PackedFloat64Array"]
const VALUE_WORDS: PackedStringArray = ["true", "false", "null", "inf", "nan"]
const MAX_ENTRIES := 400
const MAX_VALUE := 16 * 1024
const MAX_CFG_BYTES := 256 * 1024
## Which files this loader placed under user://: {mod id: {"user://...": sha256}}.
const PLACED_PATH := "user://hood_mods/classic_placed.json"

const REASON_CFG := "Its override.cfg can't be read: %s"
const REASON_AUTOLOAD_NAME := "Its override.cfg starts \"%s\", a name the game already uses."
const REASON_AUTOLOAD_PATH := "Its override.cfg starts a script that is not in the mod: %s"
const REASON_USER_DIR := "Its files would go into the game's own data folder %s."
## The one-time title-screen notice about the player's own override.cfg
## ([method override_notice]): the SHA-256 of the file it was last shown for.
const NOTICE_SEEN_PATH := "user://hood_mods/override_notice.cfg"
const NOTICE_TITLE := "Unchecked scripts"
const NOTICE_SCRIPTS := "The override.cfg next to the game starts scripts the game does not check: %s. They run without Mod Guard. Delete that override.cfg unless you put it there on purpose."
const NOTICE_LOADER_TITLE := "Old mod loader found"
const NOTICE_LOADER := "The community mod loader is still installed next to the game. Remove its override.cfg: the game runs those mods itself now."
## How many of its scripts the notice names before "…".
const NOTICE_NAMES := 3


# --------------------------------------------------------------------------
# override.cfg, read as text
# --------------------------------------------------------------------------

## Reads an override.cfg (or any Godot .cfg) as text. Returns {ok, error,
## entries}: each entry {section, key, value} with `value` the raw text of the
## value (a value may span lines while its brackets are open). Comments,
## blank lines and lines without `=` are skipped.
static func parse_cfg(text: String) -> Dictionary:
	var out := {"ok": true, "error": "", "entries": []}
	if text.length() > MAX_CFG_BYTES:
		out["ok"] = false
		out["error"] = "too big"  # NO_TRANSLATE
		return out
	var section := ""
	var lines := text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var i := 0
	while i < lines.size():
		var line := lines[i].strip_edges()
		i += 1
		if line == "" or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2).strip_edges()
			continue
		var eq := line.find("=")
		if eq <= 0:
			continue
		var key := line.substr(0, eq).strip_edges().trim_prefix("\"").trim_suffix("\"")
		var value := line.substr(eq + 1).strip_edges()
		while not _closed(value) and i < lines.size() and value.length() < MAX_VALUE:
			value += "\n" + lines[i]
			i += 1
		if not _closed(value):
			out["ok"] = false
			out["error"] = "unclosed value for %s" % key  # NO_TRANSLATE
			return out
		(out["entries"] as Array).append({"section": section, "key": key, "value": value})
		if (out["entries"] as Array).size() >= MAX_ENTRIES:
			break
	return out


## Brackets balanced and no string left open.
static func _closed(text: String) -> bool:
	var depth := 0
	var in_string := false
	var escaped := false
	for i in text.length():
		var c := text[i]
		if in_string:
			if escaped:
				escaped = false
			elif c == "\\":
				escaped = true
			elif c == "\"":
				in_string = false
		elif c == "\"":
			in_string = true
		elif c in ["(", "[", "{"]:
			depth += 1
		elif c in [")", "]", "}"]:
			depth -= 1
	return depth <= 0 and not in_string


## A plain value: a quoted string, a whole or decimal number, true / false.
## Returns [ok, value].
static func plain_value(text: String) -> Array:
	var t := text.strip_edges()
	if t.length() >= 2 and t.begins_with("\"") and t.ends_with("\""):
		var parsed: Variant = JSON.parse_string(t)
		return [parsed is String, parsed]
	if t == "true" or t == "false":
		return [true, t == "true"]
	if t.is_valid_int():
		return [true, t.to_int()]
	if t.is_valid_float():
		return [true, t.to_float()]
	return [false, null]


## A setting's value, built only when it is made of plain values, arrays,
## dictionaries, vectors and colours, and (for key bindings) input events:
## every constructor in it is checked against [constant VALUE_CALLS] /
## [constant INPUT_EVENTS] before the engine reads it, so it can't load a
## resource or make any other object. Returns [ok, value].
static func safe_value(text: String) -> Array:
	var plain := plain_value(text)
	if bool(plain[0]):
		return plain
	if text.length() > MAX_VALUE:
		return [false, null]
	var bare := RegEx.create_from_string("\"(?:[^\"\\\\]|\\\\.)*\"").sub(text, "\"\"", true)
	for found: RegExMatch in RegEx.create_from_string("[A-Za-z_][A-Za-z0-9_]*").search_all(bare):
		var word := found.get_string()
		if not (VALUE_CALLS.has(word) or VALUE_WORDS.has(word) or INPUT_EVENTS.has(word)):
			return [false, null]
	for found: RegExMatch in RegEx.create_from_string("Object\\s*\\(\\s*([A-Za-z_][A-Za-z0-9_]*)").search_all(bare):
		if not INPUT_EVENTS.has(found.get_string(1)):
			return [false, null]
	for found: RegExMatch in RegEx.create_from_string("([A-Za-z_][A-Za-z0-9_]*)").search_all(bare):
		# An input class may only follow "Object(".
		if INPUT_EVENTS.has(found.get_string(1)) and not bare.substr(0, found.get_start()).strip_edges().ends_with("("):
			return [false, null]
	return [true, str_to_var(text)]


## What a classic mod's override.cfg asks for. [param files]: the mod's own
## files (relative to the folder of its override.cfg). [param game_names]:
## names the game already uses (its autoloads, engine singletons, global
## classes). Returns {error, autoloads, user_dirs, settings}: `autoloads`
## rows {name, path, prepend, singleton}, `user_dirs` the top user:// folders
## its files go to, `settings` rows {key, value} (value: raw text).
static func read(text: String, files: PackedStringArray, game_names: Dictionary) -> Dictionary:
	var out := {"error": "", "autoloads": [], "user_dirs": PackedStringArray(), "settings": []}
	var parsed := parse_cfg(text)
	if not bool(parsed["ok"]):
		out["error"] = REASON_CFG % parsed["error"]
		return out
	# A packed array cast out of a Dictionary is a copy: filled here, stored at the end.
	var user_dirs := PackedStringArray()
	var own := {}
	for rel: String in files:
		own[rel] = true
	var names := {}
	for entry: Dictionary in parsed["entries"]:
		var section := String(entry["section"])
		if NOT_SETTINGS.has(section) and section != SECTION_PREPEND and section != SECTION_AUTOLOAD:
			continue
		if section != SECTION_PREPEND and section != SECTION_AUTOLOAD:
			(out["settings"] as Array).append({"key": "%s/%s" % [section, entry["key"]] if section != "" else String(entry["key"]),
				"value": entry["value"]})
			continue
		var name := String(entry["key"])
		var value := plain_value(String(entry["value"]))
		var path := String(value[1]).trim_prefix("*") if bool(value[0]) and value[1] is String else ""
		if not RegEx.create_from_string("^[A-Za-z_][A-Za-z0-9_]{0,63}$").search(name) or names.has(name):
			out["error"] = REASON_AUTOLOAD_NAME % HoodMods.plain_text(name).substr(0, 64)
			return out
		if game_names.has(name):
			out["error"] = REASON_AUTOLOAD_NAME % name
			return out
		names[name] = true
		var rel := ""
		if path.begins_with("res://"):
			rel = path.trim_prefix("res://")
		elif path.begins_with("user://"):
			rel = path.trim_prefix("user://")
			var top := rel.get_slice("/", 0)
			if rel.contains("/") and not user_dirs.has(top):
				if USER_RESERVED.has(top.to_lower()):
					out["error"] = REASON_USER_DIR % ("user://" + top)
					return out
				user_dirs.append(top)
		if rel == "" or HoodMods.safe_rel(rel) != rel or not own.has(rel) \
				or not rel.get_extension().to_lower() in ["gd", "tscn", "scn"]:
			out["error"] = REASON_AUTOLOAD_PATH % HoodMods.plain_text(path if path != "" else String(entry["value"])).substr(0, 120)
			return out
		(out["autoloads"] as Array).append({"name": name, "path": path, "prepend": section == SECTION_PREPEND,
			"singleton": String(value[1]).begins_with("*")})
	out["user_dirs"] = user_dirs
	return out


## Whether a classic mod's setting [param key] ("section/name") with the raw
## [param value] is applied: only a key binding for an action the game does
## not have, or a setting of the mod's own (a key the game and the engine do
## not have, outside [constant ENGINE_SECTIONS]) whose value is plain.
## Returns {ok, value, input}.
static func judge_setting(key: String, value: String) -> Dictionary:
	var out := {"ok": false, "value": null, "input": false}
	var section := key.get_slice("/", 0)
	if section == "input":
		var action := key.trim_prefix("input/")
		var parsed := safe_value(value)
		if action == "" or action.contains("/") or InputMap.has_action(action) or not bool(parsed[0]) \
				or not parsed[1] is Dictionary or not (parsed[1] as Dictionary).get("events", null) is Array:
			return out
		out.merge({"ok": true, "value": parsed[1], "input": true}, true)
		return out
	if not key.contains("/") or ENGINE_SECTIONS.has(section.to_lower()) or ProjectSettings.has_setting(key):
		return out
	var built := safe_value(value)
	if not bool(built[0]) or built[1] is Object:
		return out
	out.merge({"ok": true, "value": built[1]}, true)
	return out


## Applies one judged setting. Input actions are added to the InputMap
## (only their input events); anything else goes to ProjectSettings.
static func apply_setting(key: String, judged: Dictionary) -> void:
	if bool(judged["input"]):
		var action := key.trim_prefix("input/")
		var data: Dictionary = judged["value"]
		InputMap.add_action(action, float(data.get("deadzone", 0.5)) if (data.get("deadzone") is float or data.get("deadzone") is int) else 0.5)
		for event: Variant in data.get("events", []):
			if event is InputEvent:
				InputMap.action_add_event(action, event)
		return
	ProjectSettings.set_setting(key, judged["value"])


## Names the game already uses: its autoloads (read before any mod adds one),
## the engine's singletons and every global class.
static func game_names() -> Dictionary:
	var out := {}
	for prop: Dictionary in ProjectSettings.get_property_list():
		var name := String(prop.get("name", ""))
		if name.begins_with("autoload/"):
			out[name.trim_prefix("autoload/")] = true
	for name: String in Engine.get_singleton_list():
		out[name] = true
	for row: Dictionary in ProjectSettings.get_global_class_list():
		out[String(row.get("class", ""))] = true
	return out


# --------------------------------------------------------------------------
# Names
# --------------------------------------------------------------------------

## "Hood-Gib-Mod-v0.1.1-beta" -> "Hood-Gib-Mod", "My-Mod-main" -> "My-Mod":
## the version stays out of the id, so an update keeps the player's switch.
static func clean_name(name: String) -> String:
	var out := RegEx.create_from_string("(?i)[\\s._-]+v?\\d+(\\.\\d+)+.*$").sub(name, "")
	out = RegEx.create_from_string("(?i)-(main|master)$").sub(out, "")
	return out if out.strip_edges() != "" else name


## The version in a folder name ("WAF Core v1.0.2" -> "1.0.2"), or "".
static func version_in(name: String) -> String:
	var found := RegEx.create_from_string("(\\d+\\.\\d+(?:\\.\\d+)?)").search(name)
	return found.get_string(1) if found != null else ""


# --------------------------------------------------------------------------
# Files placed under user://
# --------------------------------------------------------------------------

## Every placed file: {mod id: {"user://...": sha256}}.
static func placed() -> Dictionary:
	if not FileAccess.file_exists(PLACED_PATH):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(PLACED_PATH)) != OK or not json.data is Dictionary:
		return {}
	var out := {}
	for id: Variant in json.data:
		var files: Variant = (json.data as Dictionary)[id]
		if id is String and files is Dictionary:
			var clean := {}
			for dest: Variant in files:
				if dest is String and String(dest).begins_with("user://") and (files as Dictionary)[dest] is String:
					clean[dest] = (files as Dictionary)[dest]
			out[id] = clean
	return out


static func _save_placed(data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PLACED_PATH.get_base_dir()))
	var f := FileAccess.open(PLACED_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))


static func sha_of(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	while f.get_position() < f.get_length():
		hc.update(f.get_buffer(mini(4 * 1024 * 1024, f.get_length() - f.get_position())))
	return hc.finish().hex_encode()


## Puts [param files] ({dest: "user://...", path: the mod's file}) in place for
## the mod [param id]. A file already there that this loader did not place
## for this mod is left as it is. Returns {written, kept, skipped}: `skipped`
## the destinations left alone.
static func place(id: String, files: Array) -> Dictionary:
	var out := {"written": 0, "kept": 0, "skipped": PackedStringArray()}
	var skipped := PackedStringArray()
	var data := placed()
	var mine: Dictionary = data.get(id, {})
	var owner := {}
	for other: String in data:
		if other != id:
			for dest: String in data[other]:
				owner[dest] = other
	var now := {}
	for file: Dictionary in files:
		var dest := String(file["dest"])
		var sha := sha_of(String(file["path"]))
		if sha == "" or owner.has(dest):
			skipped.append(dest)
			continue
		if FileAccess.file_exists(dest):
			var current := sha_of(dest)
			if mine.has(dest) and current == String(mine[dest]) and current == sha:
				now[dest] = sha
				out["kept"] = int(out["kept"]) + 1
				continue
			if not mine.has(dest) or current != String(mine[dest]):
				# Not ours, or changed since: never overwritten.
				skipped.append(dest)
				continue
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dest.get_base_dir()))
		var f := FileAccess.open(dest, FileAccess.WRITE)
		if f == null:
			skipped.append(dest)
			continue
		f.store_buffer(FileAccess.get_file_as_bytes(String(file["path"])))
		f.close()
		now[dest] = sha
		out["written"] = int(out["written"]) + 1
	# Files of an older version this one no longer has.
	var gone := {}
	for dest: String in mine:
		if not now.has(dest):
			gone[dest] = mine[dest]
	_remove(gone)
	data[id] = now
	_save_placed(data)
	out["skipped"] = skipped
	return out


## Takes back the placed files of every mod not in [param keep] (id -> true).
## Returns how many files were removed.
static func sync(keep: Dictionary) -> int:
	var data := placed()
	var removed := 0
	var changed := false
	for id: String in data.keys():
		if keep.has(id):
			continue
		removed += _remove(data[id])
		data.erase(id)
		changed = true
	if changed:
		_save_placed(data)
	return removed


## Removes the files of [param files] (dest -> sha) that are still exactly
## what was placed, then the folders that are left empty. Returns the count.
static func _remove(files: Dictionary) -> int:
	var removed := 0
	var dirs := {}
	for dest: String in files:
		if not FileAccess.file_exists(dest) or sha_of(dest) != String(files[dest]):
			continue
		if DirAccess.remove_absolute(ProjectSettings.globalize_path(dest)) == OK:
			removed += 1
			var dir := dest.get_base_dir()
			# Folders below the top one (user://mods itself stays).
			while dir.begins_with("user://") and dir.count("/") > 2:
				dirs[dir] = true
				dir = dir.get_base_dir()
	var ordered: Array = dirs.keys()
	ordered.sort_custom(func(a: String, b: String) -> bool: return a.length() > b.length())
	for dir: String in ordered:
		var full := ProjectSettings.globalize_path(dir)
		if DirAccess.dir_exists_absolute(full) and DirAccess.get_files_at(full).is_empty() \
				and DirAccess.get_directories_at(full).is_empty():
			DirAccess.remove_absolute(full)
	return removed


# --------------------------------------------------------------------------
# The player's own override.cfg
# --------------------------------------------------------------------------

## Where the engine reads an override.cfg from: beside the exe in an exported
## game, the project folder in a source run.
static func game_override_path() -> String:
	if OS.has_feature("template"):
		return OS.get_executable_path().get_base_dir().path_join(CFG)
	return ProjectSettings.globalize_path("res://" + CFG)


## What the override.cfg at [param path] registers: {autoloads, replaces_loader}.
## `autoloads` "Name = path" lines (every one of them runs outside Mod Guard:
## the game itself never writes that file); `replaces_loader` it puts another
## script under HoodModLoader (the community HOOD Mod Loader).
static func foreign_override(path: String) -> Dictionary:
	var out := {"autoloads": PackedStringArray(), "replaces_loader": false}
	if path == "" or not FileAccess.file_exists(path):
		return out
	var parsed := parse_cfg(FileAccess.get_file_as_string(path))
	var autoloads := PackedStringArray()
	for entry: Dictionary in parsed["entries"]:
		var section := String(entry["section"])
		if section != SECTION_AUTOLOAD and section != SECTION_PREPEND:
			continue
		var key := HoodMods.plain_text(String(entry["key"])).substr(0, 64)
		var value := plain_value(String(entry["value"]))
		var where := HoodMods.plain_text(String(value[1]).trim_prefix("*") if bool(value[0]) else String(entry["value"])).substr(0, 120)
		autoloads.append("%s = %s" % [key, where])
		if key == "HoodModLoader":
			out["replaces_loader"] = true
	out["autoloads"] = autoloads
	return out


## The notice the title screen shows once about the override.cfg at
## [param path] (the player's own, beside the game: [method game_override_path])
## when it starts scripts ([method foreign_override]): {title, text, args,
## sha}, `text` English with a `%s` for each of `args` (translate it first).
## {} when the file starts nothing or this content was shown already
## ([method mark_notice_seen]): a changed file shows it again. When it puts
## another loader under HoodModLoader (the community HOOD Mod Loader) the
## notice says to remove it: the game runs those mods itself now.
static func override_notice(path: String, seen_path: String = NOTICE_SEEN_PATH) -> Dictionary:
	var foreign := foreign_override(path)
	var autoloads: PackedStringArray = foreign["autoloads"]
	if autoloads.is_empty():
		return {}
	var sha := sha_of(path)
	var seen := ConfigFile.new()
	if sha == "" or (seen.load(seen_path) == OK and String(seen.get_value("notice", "sha", "")) == sha):
		return {}
	if bool(foreign["replaces_loader"]):
		return {"title": NOTICE_LOADER_TITLE, "text": NOTICE_LOADER, "args": [], "sha": sha}
	var names := ", ".join(autoloads.slice(0, NOTICE_NAMES)) + (", …" if autoloads.size() > NOTICE_NAMES else "")
	return {"title": NOTICE_TITLE, "text": NOTICE_SCRIPTS, "args": [names], "sha": sha}


## The notice for the file with this [param sha] was shown: not again until
## the file changes.
static func mark_notice_seen(sha: String, seen_path: String = NOTICE_SEEN_PATH) -> void:
	if sha == "":
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(seen_path.get_base_dir()))
	var seen := ConfigFile.new()
	seen.set_value("notice", "sha", sha)
	seen.save(seen_path)
