class_name HoodMods
extends RefCounted

## Mod support, the parts with no state: reading a mod's manifest against its
## schema, path checks, finding mods in a folder, the co-op fingerprint and
## its comparison, and the safe way to reach the loader. The loader itself is
## the autoload [code]HoodModLoader[/code]
## ([code]scripts/autoload/mod_loader.gd[/code]); the contract modders build
## on is in [code]docs/modding/MODDING.md[/code].
##
## Every mod is untrusted input, whatever its source: nothing here uses
## [code]str_to_var[/code] or [code]bytes_to_var_with_objects[/code], and all
## mod text is cleaned by [method plain_text] before it is shown.
##
## Game code never calls the [code]HoodModLoader[/code] global directly: a
## player may run a community loader through an [code]override.cfg[/code] that
## registers its own autoload under that name, and that node has none of our
## functions. [method loader] returns ours or null, and every helper here
## answers "no mods" when it is not ours ([method foreign_loader]).

const LOADER_PATH := ^"/root/HoodModLoader"
const MANIFEST := "mod.json"
const KIND_CLIENT := "client"
const KIND_GAMEPLAY := "gameplay"
const MANIFEST_MAX_BYTES := 64 * 1024
const NAME_MAX := 64
const DESCRIPTION_MAX := 2000
const VERSION_MAX := 32
const MOD_API_MAX := 1000
## Most mods in a fingerprint, and its longest text (lobby data is capped).
const MAX_FINGERPRINT_MODS := 64
const FINGERPRINT_MAX_CHARS := 4096

const REASON_NO_MANIFEST := "No mod.json in the mod."
const REASON_TOO_BIG := "mod.json is over 64 KB."
const REASON_BAD_JSON := "mod.json is not valid JSON (line %d)."
const REASON_NOT_OBJECT := "mod.json must be a JSON object."
const REASON_BAD_ID := "The mod id must be 2 to 40 characters of a-z, 0-9 and _."
const REASON_FIELD := "mod.json: \"%s\" is missing or not allowed."
const REASON_ENTRY := "mod.json: \"entry\" must be a .gd file inside the mod."
## The loader's own files: no mod may replace or patch them (paths with no
## res://; a trailing slash is a whole folder).
const PROTECTED_FILES: PackedStringArray = ["scripts/autoload/mod_loader.gd", "scripts/core/hood_mods.gd",
	"scripts/core/mod_pack.gd", "scripts/core/mod_workshop.gd", "scripts/core/mod_guard.gd",
	"scripts/core/mod_patcher.gd", "scripts/ui/menu_mods_window.gd", "scripts/modding/", "data/mod_blocklist.json"]
## Folders a download drags along that are never part of a mod.
const SKIP_DIRS: PackedStringArray = [".git", ".github", "__MACOSX", ".vscode", ".idea", ".import"]
## How far below a download folder a mod.json is looked for.
const NESTED_DEPTH := 2
## The subfolder of a mod whose files go over the game's, at the same paths.
const REPLACE_DIR := "replace"
const MULTIPLAYER_LOCAL := "local"
const MAX_PATCHES := 500
const MAX_DEPENDENCIES := 32
const MODS_MISMATCH := "Can't join: this session uses other mods than you have turned on."


## Our loader, or null when there is none or another loader took the name.
static func loader() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	var node := tree.root.get_node_or_null(LOADER_PATH)
	if node == null or not node.has_method(&"is_hood_loader"):
		return null
	return node


## A node sits at /root/HoodModLoader that is not ours (a community loader
## registered through override.cfg).
static func foreign_loader() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return false
	var node := tree.root.get_node_or_null(LOADER_PATH)
	return node != null and not node.has_method(&"is_hood_loader")


## The gameplay mods this process runs, "id@version" sorted by id and joined
## with commas ("" = none). Client-only mods never count.
static func fingerprint() -> String:
	var node := loader()
	return String(node.call(&"fingerprint")) if node != null else ""


## Workshop ids in [method fingerprint] order, comma separated (0 = none).
static func workshop_ids() -> String:
	var node := loader()
	return String(node.call(&"workshop_ids")) if node != null else ""


## "id@version" of each running gameplay mod (what a save records).
static func gameplay_list() -> PackedStringArray:
	return split_list(fingerprint())


## id -> version of every usable mod found on this PC, loaded or not.
static func installed_versions() -> Dictionary:
	var out := {}
	var node := loader()
	if node == null:
		return out
	for row: Dictionary in node.call(&"list"):
		if not bool(row.get("duplicate", false)) and String(row.get("error", "")) == "":
			out[String(row.get("id", ""))] = String(row.get("version", ""))
	return out


# --------------------------------------------------------------------------
# Manifest
# --------------------------------------------------------------------------

## Parses a mod.json against the fixed schema ([code]JSON.parse[/code] only).
## Returns {ok, error, manifest, dropped_tags}. Unknown fields are ignored; a
## missing or out-of-range required field (id, name, version), or any known
## field of the wrong type or size, refuses the mod (`tags` excepted: see
## below).
static func read_manifest(text: String) -> Dictionary:
	var out := {"ok": false, "error": "", "manifest": blank_manifest(""), "dropped_tags": PackedStringArray()}
	if text.strip_edges() == "":
		out["error"] = REASON_NO_MANIFEST
		return out
	if text.to_utf8_buffer().size() > MANIFEST_MAX_BYTES:
		out["error"] = REASON_TOO_BIG
		return out
	var json := JSON.new()
	if json.parse(text) != OK:
		out["error"] = REASON_BAD_JSON % json.get_error_line()
		return out
	if typeof(json.data) != TYPE_DICTIONARY:
		out["error"] = REASON_NOT_OBJECT
		return out
	var raw: Dictionary = json.data
	var m: Dictionary = out["manifest"]
	if not raw.get("id") is String or not valid_id(norm_id(String(raw["id"]))):
		out["error"] = REASON_BAD_ID
		return out
	# Mods made for the community loader may write their id as "My-Mod".
	m["id"] = norm_id(String(raw["id"]))
	m["raw_id"] = plain_text(String(raw["id"])).substr(0, 40)
	m["name"] = m["raw_id"] if String(m["raw_id"]) != "" else m["id"]
	# A missing name or version gets a default (the community loader's mods may
	# leave them out); one of the wrong type is still refused.
	if raw.has("name"):
		if not raw["name"] is String or String(raw["name"]).length() > NAME_MAX or plain_text(String(raw["name"])) == "":
			out["error"] = REASON_FIELD % "name"
			return out
		m["name"] = plain_text(String(raw["name"]))
	if raw.has("version"):
		var version := clean_version(raw["version"])
		if version == "":
			out["error"] = REASON_FIELD % "version"
			return out
		m["version"] = version
	var caps := {"author": NAME_MAX, "description": DESCRIPTION_MAX, "entry": 200, "game_version": VERSION_MAX}
	for key: String in caps:
		if not raw.has(key):
			continue
		if not raw[key] is String or String(raw[key]).length() > int(caps[key]):
			out["error"] = REASON_FIELD % key
			return out
		m[key] = plain_text(String(raw[key]))
	if m["game_version"] != "" and not valid_version(m["game_version"]):
		out["error"] = REASON_FIELD % "game_version"
		return out
	if m["entry"] != "":
		var entry := safe_rel(String(m["entry"]))
		if entry == "" or entry.get_extension() != "gd":
			out["error"] = REASON_ENTRY
			return out
		m["entry"] = entry
	if raw.has("permissions"):
		if not raw["permissions"] is Array or (raw["permissions"] as Array).size() > 16:
			out["error"] = REASON_FIELD % "permissions"
			return out
		for p: Variant in raw["permissions"]:
			if not p is String or String(p).length() > 40:
				out["error"] = REASON_FIELD % "permissions"
				return out
			(m["permissions"] as Array).append(plain_text(String(p)))
	if raw.has("kind"):
		if not raw["kind"] is String or not String(raw["kind"]) in [KIND_CLIENT, KIND_GAMEPLAY]:
			out["error"] = REASON_FIELD % "kind"
			return out
		m["kind"] = String(raw["kind"])
	# The community loader's fields. `multiplayer`: "local" is our client kind,
	# anything else counts in the co-op check there, so it is gameplay here.
	if raw.get("multiplayer") is String:
		m["multiplayer"] = plain_text(String(raw["multiplayer"])).substr(0, 40)
		if not raw.has("kind") and String(m["multiplayer"]) != "":
			m["kind"] = KIND_CLIENT if String(m["multiplayer"]) == MULTIPLAYER_LOCAL else KIND_GAMEPLAY
	var priority: Variant = raw.get("priority")
	if priority is float or priority is int:
		m["priority"] = clampi(int(priority), -100000, 100000)
	if raw.get("dependencies") is Array:
		for value: Variant in (raw["dependencies"] as Array).slice(0, MAX_DEPENDENCIES):
			if value is String and not (m["dependencies"] as Array).has(norm_id(String(value))):
				(m["dependencies"] as Array).append(norm_id(String(value)).substr(0, 40))
	if raw.get("requires_features") is Array:
		for value: Variant in (raw["requires_features"] as Array).slice(0, MAX_DEPENDENCIES):
			if value is String:
				(m["requires_features"] as Array).append(plain_text(String(value)).substr(0, 40))
	# `patches`: a list of patches, or the name of a .json file in the mod that
	# holds the list. Anything else refuses the mod: patches are code.
	if raw.has("patches"):
		var patches: Variant = raw["patches"]
		if patches is String:
			var file := safe_rel(String(patches))
			if file == "" or file.get_extension().to_lower() != "json":
				out["error"] = REASON_FIELD % "patches"
				return out
			m["patches"] = file
		elif patches is Array and (patches as Array).size() <= MAX_PATCHES:
			m["patches"] = (patches as Array).filter(func(p: Variant) -> bool: return p is Dictionary)
		else:
			out["error"] = REASON_FIELD % "patches"
			return out
	out["entry_given"] = raw.has("entry")
	out["kind_given"] = raw.has("kind") or String(m["multiplayer"]) != ""
	if raw.has("mod_api"):
		var api: Variant = raw["mod_api"]
		if not (api is float or api is int) or float(api) != floorf(float(api)) \
				or float(api) < 0.0 or float(api) > MOD_API_MAX:
			out["error"] = REASON_FIELD % "mod_api"
			return out
		m["mod_api"] = int(api)
	if raw.has("workshop_id"):
		var ws := parse_uint(raw["workshop_id"])
		if ws < 0:
			out["error"] = REASON_FIELD % "workshop_id"
			return out
		m["workshop_id"] = ws
	# Content tags (PUBLISH TO WORKSHOP writes them): never refuse a mod. Only
	# known ones are kept, each once; the rest are listed in `dropped_tags`
	# (the loader logs them), a list of the wrong type is ignored.
	var dropped := PackedStringArray()
	if raw.get("tags") is Array:
		m["tags"] = HoodWorkshop.known_tags(raw["tags"])
		for value: Variant in raw["tags"]:
			if not (value is String and HoodWorkshop.CONTENT_TAGS.has(String(value))) and dropped.size() < 8:
				dropped.append(plain_text(str(value)).substr(0, 32))
	elif raw.has("tags"):
		dropped.append(plain_text(str(raw["tags"])).substr(0, 32))
	out["dropped_tags"] = dropped
	out["ok"] = true
	return out


static func blank_manifest(id: String) -> Dictionary:
	return {"id": id, "name": id, "version": "1.0", "author": "", "description": "", "entry": "",
		"permissions": [], "kind": KIND_CLIENT, "mod_api": 0, "workshop_id": 0, "game_version": "", "tags": [],
		"raw_id": id, "priority": 0, "dependencies": [], "requires_features": [], "multiplayer": "", "patches": []}


## An id as the game keeps it: lower case, with spaces, dashes and dots as
## `_` ("My-Mod" -> "my_mod"). Check the result with [method valid_id].
static func norm_id(id: String) -> String:
	var out := ""
	for i in mini(id.length(), 80):
		var c := id.unicode_at(i)
		if c >= 65 and c <= 90:
			out += char(c + 32)
		elif c == 32 or c == 45 or c == 46:
			out += "_"
		else:
			out += char(c)
	return out


## An id made from a folder or file name (a mod with no mod.json): what
## [method norm_id] keeps, everything else as `_`; "" when nothing is left.
static func slug(name: String) -> String:
	var out := ""
	for i in mini(name.length(), 40):
		var c := name.unicode_at(i)
		if c >= 65 and c <= 90:
			c += 32
		out += char(c) if (c >= 48 and c <= 57) or (c >= 97 and c <= 122) else "_"
	while out.contains("__"):
		out = out.replace("__", "_")
	out = out.trim_prefix("_").trim_suffix("_")
	return out if valid_id(out) else ""


## A mod.json `version` as the game keeps it: text, with anything that is not
## a digit, a dot or an ASCII letter as a dot ("1.0-beta" -> "1.0.beta"); ""
## when it is not text, empty or too long.
static func clean_version(value: Variant) -> String:
	if not value is String:
		return ""
	var out := ""
	var text := String(value).strip_edges()
	for i in mini(text.length(), VERSION_MAX + 1):
		var c := text.unicode_at(i)
		out += char(c) if (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) else "."
	return out if valid_version(out) else ""


## [param path] (no res://) is one of the mod loader's own files, as itself or
## as the `.remap` / `.import` / `.uid` / compiled copy the engine reads for it.
static func protected(path: String) -> bool:
	var clean := path.to_lower()
	for suffix: String in [".remap", ".import", ".uid"]:
		clean = clean.trim_suffix(suffix)
	if clean.ends_with(".gdc"):
		clean = clean.trim_suffix("c")
	for file: String in PROTECTED_FILES:
		if clean == file or (file.ends_with("/") and (clean + "/").begins_with(file)):
			return true
	return false


## ^[a-z0-9_]{2,40}$: an id is a folder name, a node-path part and a part of
## the co-op fingerprint.
static func valid_id(id: String) -> bool:
	if id.length() < 2 or id.length() > 40:
		return false
	for i in id.length():
		var c := id.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 122) or c == 95):
			return false
	return true


## 1 to 32 digits, dots and ASCII letters.
static func valid_version(version: String) -> bool:
	if version == "" or version.length() > VERSION_MAX:
		return false
	for i in version.length():
		var c := version.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 46):
			return false
	return true


## A Workshop id from JSON (a whole number >= 0, or a string of digits) or
## from lobby data; -1 when it is neither.
static func parse_uint(value: Variant) -> int:
	if value is int:
		return int(value) if int(value) >= 0 else -1
	if value is float:
		var f := float(value)
		return int(f) if f >= 0.0 and f == floorf(f) and f < 9.0e18 else -1
	if value is String:
		var s := String(value)
		if s == "" or s.length() > 19:
			return -1
		for i in s.length():
			var c := s.unicode_at(i)
			if c < 48 or c > 57:
				return -1
		return s.to_int()
	return -1


## Mod text as the game shows it: control and direction-override characters
## gone, line breaks as spaces. It only ever goes into a plain Label.
static func plain_text(text: String) -> String:
	var out := ""
	for i in text.length():
		var c := text.unicode_at(i)
		if c == 10 or c == 9:
			out += " "
		elif c >= 32 and c != 127 and not (c >= 0x80 and c <= 0x9f) and not (c >= 0x200b and c <= 0x200f) \
				and not (c >= 0x202a and c <= 0x202e) and not (c >= 0x2066 and c <= 0x2069):
			out += char(c)
	return out.strip_edges()


## -1 / 0 / 1: dotted versions compared number by number ("0.14.9" < "0.14.35").
static func compare_versions(a: String, b: String) -> int:
	var pa := a.split(".")
	var pb := b.split(".")
	for i in maxi(pa.size(), pb.size()):
		var na := pa[i].to_int() if i < pa.size() else 0
		var nb := pb[i].to_int() if i < pb.size() else 0
		if na != nb:
			return -1 if na < nb else 1
	return 0


# --------------------------------------------------------------------------
# Paths
# --------------------------------------------------------------------------

## [param path] (a file inside a mod, or a pack entry) normalised, or "" when
## it could leave its root: a `..` or `.` part, a rooted or drive path, a
## backslash, a NUL or control character, an empty part, or anything the
## engine's own normaliser would rewrite. Forward slashes only.
static func safe_rel(path: String) -> String:
	if path == "" or path.length() > 400:
		return ""
	for i in path.length():
		var c := path.unicode_at(i)
		if c < 32 or c == 127 or c == 92 or c == 58:
			return ""
	if path.begins_with("/") or path.ends_with("/"):
		return ""
	for part: String in path.split("/"):
		if part == "" or part == "." or part == ".." or part != part.strip_edges() or part.ends_with("."):
			return ""
	if path.simplify_path() != path:
		return ""
	return path


## [param path] resolved under [param root] really stays inside it.
static func inside(root: String, path: String) -> bool:
	var base := root.simplify_path().trim_suffix("/") + "/"
	return root.path_join(path).simplify_path().begins_with(base)


## [param name] in [param dir] is a symlink or a junction.
static func is_link(dir: String, name: String) -> bool:
	var d := DirAccess.open(dir)
	return d != null and d.is_link(name)


# --------------------------------------------------------------------------
# Finding mods on disk
# --------------------------------------------------------------------------

## Mods under [param dir] (absolute or user://): each row is {type, path}.
##   folder  a folder with a mod.json: [code]dir/mod.json[/code] (the folder
##           is one mod: a Workshop item), or up to [constant NESTED_DEPTH]
##           folders down inside each folder of [param dir] (a download folder
##           may hold the mod deeper, or several mods);
##   gml     the same for a Godot Mod Loader mod: a folder with a
##           manifest.json and a mod_main.gd ([HoodGml]);
##   classic the same for a classic mod: a folder with its own override.cfg
##           ([HoodClassicMods]);
##   loose   a folder of [param dir] with no mod anywhere in it (the loader
##           looks for replacement files in it);
##   zip / pck  files beside the folders (and in [code]dir/mods[/code]).
## [param whole]: [param dir] is one download (a Workshop item, an unpacked
## zip), so when nothing else is found in it, it is itself a `loose` row.
## Links and junctions are never followed.
static func scan_folder(dir: String, whole: bool = false) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if dir == "" or not DirAccess.dir_exists_absolute(dir):
		return out
	var kind := mod_kind_at(dir)
	if kind != "":
		out.append({"type": kind, "path": dir})
		return out
	_scan_level(dir, out, not whole)
	var nested := dir.path_join("mods")
	if DirAccess.dir_exists_absolute(nested) and not is_link(dir, "mods"):
		_scan_files(nested, out)
	if whole and out.is_empty():
		out.append({"type": "loose", "path": dir})
	return out


static func _scan_level(dir: String, out: Array[Dictionary], loose: bool) -> void:
	var names := DirAccess.get_directories_at(dir)
	names.sort()
	for sub: String in names:
		if sub.begins_with(".") or SKIP_DIRS.has(sub) or is_link(dir, sub):
			continue
		var found := find_mod_roots(dir.path_join(sub), NESTED_DEPTH)
		out.append_array(found)
		if found.is_empty() and loose:
			out.append({"type": "loose", "path": dir.path_join(sub)})
	_scan_files(dir, out)


static func _scan_files(dir: String, out: Array[Dictionary]) -> void:
	var files := DirAccess.get_files_at(dir)
	files.sort()
	for file: String in files:
		var ext := file.get_extension().to_lower()
		if (ext == "zip" or ext == "pck") and not is_link(dir, file):
			out.append({"type": ext, "path": dir.path_join(file)})


## The folders at or below [param dir] (at most [param depth] levels down)
## that hold a mod.json, sorted. A folder that has one is not looked into.
static func find_mods(dir: String, depth: int) -> PackedStringArray:
	var out := PackedStringArray()
	for row: Dictionary in find_mod_roots(dir, depth):
		if String(row["type"]) == "folder":
			out.append(String(row["path"]))
	return out


## What kind of mod the folder [param dir] itself is: "folder" (mod.json),
## "gml" (manifest.json + mod_main.gd), "classic" (override.cfg) or "".
static func mod_kind_at(dir: String) -> String:
	if FileAccess.file_exists(dir.path_join(MANIFEST)):
		return "folder"
	if FileAccess.file_exists(dir.path_join(HoodGml.MANIFEST)) and FileAccess.file_exists(dir.path_join(HoodGml.MAIN)):
		return "gml"
	if FileAccess.file_exists(dir.path_join(HoodClassicMods.CFG)):
		return "classic"
	return ""


## The mods at or below [param dir] (at most [param depth] levels down), as
## {type, path} rows ([method mod_kind_at]), sorted. A folder that is a mod
## is not looked into.
static func find_mod_roots(dir: String, depth: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var kind := mod_kind_at(dir)
	if kind != "":
		out.append({"type": kind, "path": dir})
		return out
	if depth <= 0:
		return out
	var names := DirAccess.get_directories_at(dir)
	names.sort()
	for sub: String in names:
		if not sub.begins_with(".") and not SKIP_DIRS.has(sub) and not is_link(dir, sub):
			out.append_array(find_mod_roots(dir.path_join(sub), depth - 1))
	return out


## Where the game's file tree starts inside the files [param rels] of a
## folder with no mod.json (a "replacement mod": pictures, sounds, scripts at
## the game's own paths, maybe a folder or two down). Returns the prefix
## ("" = the folder itself, else "Some Folder/") under which the most files
## match a file the game has, or "-" when none does.
static func replace_root(rels: PackedStringArray) -> String:
	var top := {}
	for name: String in DirAccess.get_directories_at("res://"):
		if name != "mods" and not name.begins_with("."):
			top[name] = true
	var candidates := {}
	for rel: String in rels:
		var parts := rel.split("/")
		for i in mini(parts.size() - 1, NESTED_DEPTH + 1):
			if top.has(parts[i]):
				candidates["/".join(parts.slice(0, i))] = true
				break
	var best := "-"
	var best_hits := 0
	for candidate: String in candidates:
		var prefix := "" if candidate == "" else candidate + "/"
		var hits := 0
		for rel: String in rels:
			if rel.begins_with(prefix) and game_has(rel.trim_prefix(prefix)):
				hits += 1
		if hits > best_hits:
			best_hits = hits
			best = prefix
	return best


## The game has a file at [param path] (no res://), as itself or imported.
static func game_has(path: String) -> bool:
	return FileAccess.file_exists("res://" + path) or FileAccess.file_exists("res://" + path + ".import") \
		or FileAccess.file_exists("res://" + path + ".remap")


# --------------------------------------------------------------------------
# Co-op comparison
# --------------------------------------------------------------------------

## "id@version" rows sorted by id and joined with commas. [param rows] are
## loader rows; only gameplay ones count.
static func fingerprint_of(rows: Array) -> String:
	return ",".join(_fingerprint_rows(rows).map(func(r: Dictionary) -> String:
		return "%s@%s" % [r["id"], r["version"]]))


## The Workshop ids matching [method fingerprint_of], entry by entry.
static func workshop_ids_of(rows: Array) -> String:
	return ",".join(_fingerprint_rows(rows).map(func(r: Dictionary) -> String:
		return str(int(r.get("workshop_id", 0)))))


static func _fingerprint_rows(rows: Array) -> Array:
	var picked: Array = []
	for row: Variant in rows:
		if row is Dictionary and String((row as Dictionary).get("kind", "")) == KIND_GAMEPLAY:
			picked.append(row)
	picked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["id"]) < String(b["id"]))
	return picked.slice(0, MAX_FINGERPRINT_MODS)


static func split_list(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	for part: String in text.substr(0, FINGERPRINT_MAX_CHARS).split(",", false):
		if part.strip_edges() != "":
			out.append(part.strip_edges())
	return out


## A fingerprint as rows {id, version, workshop_id}; [param ws] is the
## matching Workshop id list ("" = none known). The text comes from another
## player (lobby data, an RPC): it is length-capped, and anything that is not
## `id@version` or a number is dropped, never shown.
static func parse_fingerprint(text: String, ws: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var ids := ws.substr(0, FINGERPRINT_MAX_CHARS).split(",", true)
	var parts := text.substr(0, FINGERPRINT_MAX_CHARS).split(",", true)
	for i in mini(parts.size(), MAX_FINGERPRINT_MODS):
		var id := parts[i].get_slice("@", 0)
		var version := parts[i].get_slice("@", 1) if parts[i].count("@") == 1 else ""
		if not valid_id(id) or not valid_version(version):
			continue
		out.append({"id": id, "version": version,
			"workshop_id": maxi(parse_uint(ids[i]), 0) if i < ids.size() else 0})
	return out


## [param text] as a host would have written it (what [method parse_fingerprint]
## keeps): two peers compare these, so junk never makes a match.
static func clean_fingerprint(text: String) -> String:
	return ",".join(parse_fingerprint(text).map(func(r: Dictionary) -> String:
		return "%s@%s" % [r["id"], r["version"]]))


## What stands between this player and a host. [param host] / [param host_ws]
## are the host's fingerprint and Workshop ids, [param mine] this process's
## fingerprint, [param installed] id -> version of every mod on this PC
## (loaded or not). Returns {match, missing, wrong_version, turn_on, extra}:
##   missing        host mods not on this PC: {id, version, workshop_id}
##   wrong_version  on this PC in another version: {id, version (host's), mine, workshop_id}
##   turn_on        on this PC, right version, not running: {id, version, workshop_id}
##   extra          gameplay mods running here that the host does not run: {id, version}
static func compare(host: String, host_ws: String, mine: String, installed: Dictionary = {}) -> Dictionary:
	var out := {"match": false, "missing": [], "wrong_version": [], "turn_on": [], "extra": []}
	var running := {}
	for row: Dictionary in parse_fingerprint(mine):
		running[row["id"]] = row["version"]
	var wanted := {}
	for row: Dictionary in parse_fingerprint(host, host_ws):
		var id := String(row["id"])
		wanted[id] = true
		if running.has(id) and String(running[id]) == String(row["version"]):
			continue
		var have := String(installed.get(id, running.get(id, "")))
		if not installed.has(id) and not running.has(id):
			(out["missing"] as Array).append(row)
		elif have != String(row["version"]):
			var wrong := row.duplicate()
			wrong["mine"] = have
			(out["wrong_version"] as Array).append(wrong)
		else:
			(out["turn_on"] as Array).append(row)
	for id: String in running:
		if not wanted.has(id):
			(out["extra"] as Array).append({"id": id, "version": running[id]})
	out["match"] = diff_count(out) == 0
	return out


## How many mods of [param diff] this player still has to sort out.
static func diff_count(diff: Dictionary) -> int:
	var n := 0
	for key: String in ["missing", "wrong_version", "turn_on", "extra"]:
		n += (diff.get(key, []) as Array).size()
	return n


## Mods a save was made with ([param saved], "id@version" rows) that are not
## running now.
static func missing_from(saved: Variant, mine: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not saved is Array and not saved is PackedStringArray:
		return out
	var running := {}
	for row: Dictionary in parse_fingerprint(mine):
		running[row["id"]] = true
	for value: Variant in saved:
		if not value is String:
			continue
		for row: Dictionary in parse_fingerprint(String(value)):
			if not running.has(row["id"]):
				out.append("%s %s" % [row["id"], row["version"]])
	return out


# --------------------------------------------------------------------------
# Restart and rejoin
# --------------------------------------------------------------------------

const PENDING_JOIN_PATH := "user://pending_join.cfg"
## A note older than this is not acted on (the restart never came).
const PENDING_JOIN_SECONDS := 600


## Leaves a note for the next start: join this session once the title screen
## is up ({lobby} or {address, port}).
static func write_pending_join(join: Dictionary) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("join", "lobby", int(join.get("lobby", 0)))
	cfg.set_value("join", "address", String(join.get("address", "")))
	cfg.set_value("join", "port", int(join.get("port", 0)))
	cfg.set_value("join", "at", int(Time.get_unix_time_from_system()))
	cfg.save(PENDING_JOIN_PATH)


## Reads and removes the note: one try. {} when there is none, it is stale or
## it does not hold a lobby id or a plain address.
static func take_pending_join() -> Dictionary:
	if not FileAccess.file_exists(PENDING_JOIN_PATH):
		return {}
	var cfg := ConfigFile.new()
	var err := cfg.load(PENDING_JOIN_PATH)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PENDING_JOIN_PATH))
	if err != OK:
		return {}
	var at: Variant = cfg.get_value("join", "at", 0)
	var lobby: Variant = cfg.get_value("join", "lobby", 0)
	var address: Variant = cfg.get_value("join", "address", "")
	var port: Variant = cfg.get_value("join", "port", 0)
	if not at is int or absi(int(Time.get_unix_time_from_system()) - int(at)) > PENDING_JOIN_SECONDS:
		return {}
	if lobby is int and int(lobby) > 0:
		return {"lobby": int(lobby)}
	if address is String and port is int and int(port) > 0 and int(port) < 65536 \
			and String(address).length() <= 253 and safe_host(String(address)):
		return {"address": String(address), "port": int(port)}
	return {}


## Letters, digits, dots, dashes and colons only (an IP or a host name).
static func safe_host(address: String) -> bool:
	if address == "":
		return false
	for i in address.length():
		var c := address.unicode_at(i)
		if not ((c >= 48 and c <= 58) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 46 or c == 45):
			return false
	return true
