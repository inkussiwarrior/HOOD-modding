extends Node

## Autoload: HoodModLoader (first in the list, before GameConfig and ItemDB)
##
## Finds, checks, mounts and starts mods. The contract is the community HOOD
## Mod Loader's, which players' mods were written for (see
## [code]docs/modding/MODDING.md[/code]):
##   - a mod is a folder with a [code]mod.json[/code]; its files are reachable
##     at [code]res://mods/<id>/...[/code];
##   - for each enabled mod the `entry` script is instantiated as a child of
##     this node (named [code]Entry_<id>[/code], never [code]<id>[/code]: mods
##     add their own child under that name) and
##     [code]_mod_init(hood, mod)[/code] is called, once every autoload is in
##     the tree. `hood` is the modding API node ([member api], this node's
##     child [code]Hood[/code]) when the game has one, else this node;
##   - an optional [code]_mod_settings(box, hood)[/code] fills the Mods
##     window's settings card;
##   - `patches` in mod.json change game scripts as text, and a mod may ship
##     files at the game's own paths that are used instead of the game's.
##
## Sources, in this order (the first one to name an id wins, later ones show
## as duplicates): the `mods` folder beside the game ([method game_mods_dir];
## `res://mods` in a source run), [code]user://mods[/code], `--mods-dir=`
## folders, then every subscribed and installed Steam Workshop item, read
## straight from the folder Steam installed it to ([HoodWorkshop]). In each: a
## folder with a mod.json (up to two folders down inside a download folder), a
## folder of replacement files with no mod.json, a `.pck` / `.zip` pack, and a
## `.zip` as downloaded (checked, then unpacked once into the cache).
##
## Every mod is untrusted, whatever its source. Before anything is mounted:
## the manifest is checked against its schema ([method HoodMods.read_manifest]),
## every file and pack entry against the path rules ([method HoodMods.safe_rel];
## links and junctions refuse the mod), the refused names and types
## ([method check_name], [method check_game_path]) and the size limits, the id
## against [code]data/mod_blocklist.json[/code], and every file is read by Mod
## Guard ([HoodModGuard]): programs and native code are never loaded, and a
## mod that runs code, patches the game or does something Mod Guard stops needs
## the player's say-so, kept with a SHA-256 of its files ([method grant_consent]).
## A mod that fails a check is refused whole, with the reason in the Mods
## window and [constant LOG_PATH]; the game and the other mods carry on.
##
## Early phase ([method _mount_enabled], in [method _init], before any other
## game script is loaded): each enabled mod's own files are mounted (never over
## a game file), then one overlay pack with every replacement file and one
## pack with the patched game scripts are built into the cache
## ([HoodModPatcher]) and mounted over the game. After the start every patched
## script is compiled ([method _verify_patches]); one that fails has its
## patches turned off for the next start.
##
## Two older kinds of mod run too ([HoodClassicMods], [HoodGml]): a classic
## mod (a folder with its own override.cfg: its files are mounted at their
## res:// paths through the overlay, files under a user:// folder its
## autoloads load from are placed there while it is on, and the autoloads it
## lists start as /root/<Name>, `[autoload_prepend]` ones in the early phase)
## and a Godot Mod Loader mod (manifest.json + mod_main.gd, mounted at
## res://mods-unpacked/<Namespace-Name>/, its pictures and sounds usable there
## through the overlay ([method _gml_media]), its mod_main.gd made in the early
## phase so its script extensions are in before the game uses its scripts).
## A classic mod of only pictures, sounds and fonts that starts nothing is
## client only ([method classic_client_only]); any other is gameplay.
##
## Mounted packs can't be taken out again: a mod that patches the game,
## replaces its files, is a classic or a Godot Mod Loader mod, or is moved in
## the order applies on the next start ([method needs_restart]). Any other mod
## (one that only adds things) turns on and off at once from the Mods window
## ([method switch], [method restart_reason]); a gameplay mod not while in a
## co-op session, unless this game hosts it and no other player is in or
## joining it ([method _session_lock]; the lobby's advert follows the
## switch). A Workshop item that changes while the game runs is queued
## ([method queue_item]) and rescanned on its own when the Mods window opens
## or the title screen is up ([method flush_queue]).
##
## Safe mode: `--no-mods` loads none. A crash guard ([constant SENTINEL_PATH],
## written before anything is mounted, removed [constant SENTINEL_SECONDS]
## after the entries started) turns the mods of a start that never got that
## far off, and says which.
##
## This script uses no other autoload: it runs before they exist, and names
## no game class but the loader's own ([HoodMods], [HoodModPack],
## [HoodModGuard], [HoodModPatcher], [HoodWorkshop], [HoodClassicMods],
## [HoodGml]), so every other game script can be patched. Other code reaches it through [HoodMods] (a
## community loader registered through override.cfg may sit under this name
## instead).

signal mods_changed

## The modding API version. A mod built for an older one loads with a note;
## one built for a newer one is refused.
const MOD_API := 1
## At most one of these at a folder mod's top level is its pack (the loader
## mounts it); any other one in a mod is data with a Mod Guard finding.
const PACK_EXTENSIONS: PackedStringArray = ["pck", "zip"]
## Never allowed, whatever their type.
const REFUSED_NAMES: PackedStringArray = ["override.cfg", "project.godot", "project.binary", "extension_list.cfg"]
## The only parts of a `.godot` folder a mod may ship, and only at the game's
## own paths: imported and exported data an editor export carries.
const GODOT_DATA_DIRS: PackedStringArray = [".godot/imported/", ".godot/exported/"]
## Replacing one of these makes a mod gameplay: it changes code or scenes.
const CODE_EXTENSIONS: PackedStringArray = ["gd", "gdc", "tscn", "scn", "tres", "res"]
## Files a replacement folder drags along that are not game files.
const DOC_EXTENSIONS: PackedStringArray = ["md", "txt", "pdf", "url", "log", "rtf", "docx"]
## Pictures, sounds and fonts: a classic mod of nothing else, that starts no
## script, only changes how the game looks and sounds on this PC (client only).
const MEDIA_EXTENSIONS: PackedStringArray = ["png", "jpg", "jpeg", "webp", "svg", "tga", "bmp", "ogg", "wav", "mp3",
	"ttf", "otf", "woff", "woff2"]
## The modding API ([code]scripts/modding/hood_api.gd[/code]), when the game has it.
const API_PATH := "res://scripts/modding/hood_api.gd"
const MAX_MOD_BYTES := 1024 * 1024 * 1024
const MAX_MOD_FILES := 5000
const MAX_FILE_BYTES := 256 * 1024 * 1024
## Steam's cap on a Workshop preview image.
const PREVIEW_MAX_BYTES := 1024 * 1024
## The boot scan stops after this many mods or this long.
const MAX_MODS := 200
const SCAN_BUDGET_MSEC := 6000
## A text scene or resource larger than this counts as code unread.
const SCAN_TEXT_MAX := 2 * 1024 * 1024
const SLOW_INIT_MSEC := 500
const SENTINEL_SECONDS := 6.0

const CFG_PATH := "user://mods.cfg"
const LOG_PATH := "user://mods_log.txt"
const SENTINEL_PATH := "user://mods_booting"
const CACHE_DIR := "user://mod_cache"
const USER_MODS_DIR := "user://mods"
const BLOCKLIST_PATH := "res://data/mod_blocklist.json"
const NO_MODS_ARG := "--no-mods"
const MODS_DIR_ARG := "--mods-dir="
## The real Steam Workshop is left alone ([member HoodWorkshop.offline]): the
## smoke test always, tools on request.
const NO_WORKSHOP_ARGS: PackedStringArray = ["--smoke-test", "--no-workshop"]
## Debug builds: pretend to run these gameplay mods (the two-process join check).
const FAKE_FINGERPRINT_ARG := "--mods-fingerprint="

const SOURCE_GAME := "game"
const SOURCE_USER := "user"
const SOURCE_EXTRA := "extra"
const SOURCE_WORKSHOP := "workshop"

const REASON_PATH := "A file path in the mod is not allowed: %s"
const REASON_LINK := "The mod holds a link or junction: %s"
const REASON_FILE_TYPE := "This file type is not allowed in a mod: %s"
const REASON_TWO_PACKS := "A mod may hold one .pck or .zip, at its top level."
const REASON_TOO_MANY := "The mod has more than 5000 files."
const REASON_TOO_BIG := "The mod is over 1 GB."
const REASON_FILE_TOO_BIG := "A file in the mod is over 256 MB: %s"
const REASON_PREVIEW_BIG := "The preview image is over 1 MB."
const REASON_PACK_PLACE := "The pack holds a file outside mods/%s/: %s"
const REASON_PROTECTED := "A mod can't replace the mod loader's own files: %s"
const REASON_GUARD := "Blocked by Mod Guard: %s"
const REASON_DEP_MISSING := "Needs the mod \"%s\", which is not installed."
const REASON_DEP_CYCLE := "This mod and \"%s\" need each other."
const REASON_FEATURE := "Needs a part of the game this version does not have: %s"
const REASON_PATCH_FILE := "The patches file %s is missing or is not a list."
const REASON_PATCH_FAILED := "A patch could not be applied to %s (%s)."
const REASON_PATCH_BROKE := "A patch from this mod broke %s. Its patches for that script are off."
const REASON_PATCH_LATE := "A patch for %s came too late: the game had already loaded that script."
const REASON_REPLACE_FAILED := "A replacement file could not be used: %s"
const NOTE_DEP_OFF := "Needs the mod \"%s\": turn it on too."
const NOTE_CODE_GAMEPLAY := "Changes the game's code or scenes: joining players will have to enable it before joining your session."
const REPLACE_DESCRIPTION := "Replaces game files: its files are used instead of the game's while it is on."
const REASON_PACK_NO_MOD := "The pack must hold one mod, at mods/<id>/mod.json."
const REASON_ID_FOLDER := "The pack is for the mod \"%s\", not \"%s\"."
const REASON_BLOCKED := "Blocked by the game: %s"
const REASON_NEWER_API := "Made for a newer version of the game (mod API %d, this is %d)."
const REASON_GAME_VERSION := "Needs HOOD %s or newer."
const REASON_DUPLICATE := "Another copy of this mod comes first."
const REASON_ENTRY_MISSING := "The entry script %s is not in the mod."
const REASON_SCRIPT := "The script %s has an error (see mods_log.txt)."
const REASON_NOT_NODE := "The entry script %s must extend Node."
const REASON_MOUNT := "The game could not open the mod's files."
const NOTE_OLD_API := "Made for an older version of the game."
const NOTE_NET_GAMEPLAY := "Supports Co-op, joining players will have to enable it before joining your session."
const NOTE_CONSENT := "Runs code: turn it on to confirm."
const NOTE_SLOW := "Slow to start."
const CLASSIC_DESCRIPTION := "A classic mod (it came with its own override.cfg): the game loads its files and starts its scripts while it is on."
const NOTE_CLASSIC_SETTINGS := "Settings from its override.cfg that are not used: %s"
const NOTE_CLASSIC_KEPT := "Files already there that it did not put in were left as they are: %s"
const NOTE_AUTOLOAD_TWICE := "Another mod already started \"%s\": not started again."
const NOTE_AUTOLOAD_FAILED := "Its script %s could not be started (see mods_log.txt)."
const NOTE_FOREIGN := "The override.cfg next to the game starts scripts the mod loader does not check: %s"  # NO_TRANSLATE (log only)
## Why switching a mod on or off waits for a restart ([method restart_reason]).
const RESTART_PATCHES := "Patches the game: applies after a restart."
const RESTART_REPLACES := "Replaces game files: applies after a restart."
const RESTART_CLASSIC := "A classic mod (override.cfg): applies after a restart."
const RESTART_GML := "A Godot Mod Loader mod: applies after a restart."
const RESTART_SESSION := "Gameplay mod in a co-op session: applies after a restart."
const RESTART_PLAYERS := "Other players are in or joining your session: applies after a restart."
const RESTART_UPDATED := "Updated: the new version runs after a restart."
const RESTART_STICKY := "It changes game files while it runs: turning it off applies after a restart."
const RESTART_NEEDED_BY := "\"%s\" needs it: turning it off applies after a restart."
const RESTART_DEP := "Needs \"%s\" running first: applies after a restart."
const RESTART_NO_UNDO := "The game can't take back what it added: turning it off applies after a restart."
const RESTART_SAFE := "The game started without mods: applies after a restart."
## A mod's own scripts that change game files while running (can't be undone live).
const STICKY_CALLS: PackedStringArray = ["take_over_path(", "replace_resource(", "extend_script(", "install_script_extension(", "set_script("]
## A write straight into a game registry ([code]ItemDB.items[id] = item[/code]),
## past the API that would take it back.
const STICKY_WRITES := "\\bitems\\s*\\[[^\\]\\n]+\\]\\s*=[^=]"
## Bumped when the code / net / api / sticky flags read more: cached scans are redone.
const FLAGS_VERSION := 2

## Where the settings live (a test points this elsewhere).
var cfg_path := CFG_PATH
## More source folders ([constant MODS_DIR_ARG], tests).
var extra_sources: PackedStringArray = []
## No mod was loaded on this start: "" (normal), "flag" or "crash".
var safe_mode := ""
## The mods that were on when the last start died.
var crashed_mods: PackedStringArray = []
## The boot scan ran out of [constant SCAN_BUDGET_MSEC] or [constant MAX_MODS].
var scan_cut := false
var workshop: HoodWorkshop

var _rows: Array[Dictionary] = []
## The ids this start set out to load, in order.
var _boot_enabled: PackedStringArray = []
var _cfg := ConfigFile.new()
var _scan_cache := ConfigFile.new()
var _scan_cache_dirty := false
var _log_lines: PackedStringArray = []
var _blocked_ids := {}
var _blocked_workshop := {}
var _fake_fingerprint := ""
var _workshop_scanned := false
var _started := false
var _scan_began := 0
## The modding API node (child `Hood`), or null when the game has none.
var api: Node
## Game script -> the ids of the mods whose patches are in it, this start.
var _patched := {}
## The cache packs and unpacked zips this start uses (file / folder names).
var _cache_in_use := {}
## Names the game already uses (its autoloads, engine singletons, global
## classes), read at boot before any classic mod starts one.
var _game_names := {}
## Workshop items that changed while the game ran (id -> true), rescanned
## by [method flush_queue].
var _queued := {}
## How many full scans ran ([method refresh]; tests).
var refresh_count := 0
## Tests: 1 / 0 pretends a co-op session that locks gameplay mods is / is not
## live, 2 hosting one alone ([method _session_lock]; -1: ask the engine).
var session_override := -1
## What the player's own override.cfg beside the game registers
## ([method HoodClassicMods.foreign_override]).
var foreign := {"autoloads": PackedStringArray(), "replaces_loader": false}


## Marks this node as the game's own loader ([method HoodMods.loader]).
func is_hood_loader() -> bool:
	return true


func _init() -> void:
	_boot()


func _enter_tree() -> void:
	# Steam may only answer once the engine is fully up.
	if not _workshop_scanned and workshop != null and workshop.available():
		refresh(false)
		_mount_enabled()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if workshop != null:
		workshop.bind(self)
	# Classic mods' [autoload_prepend] scripts made after the boot's early phase
	# (a Workshop item Steam only named in _enter_tree): they join now.
	for row: Dictionary in _rows:
		for node: Node in (row.get("classic_nodes", []) as Array).duplicate():
			if is_instance_valid(node) and not node.is_inside_tree():
				_add_autoload(row, node)
	_start.call_deferred()


func _exit_tree() -> void:
	if workshop != null:
		workshop.unbind()
	# A game that quits on its own got through: a mod turned on a moment ago
	# must not make the next start a safe one.
	if _started:
		_clear_sentinel()


# --------------------------------------------------------------------------
# Boot
# --------------------------------------------------------------------------

func _boot() -> void:
	_log("HOOD mod loader, API %d, game %s" % [MOD_API, _game_version()])  # NO_TRANSLATE
	HoodGml.loader = self
	_game_names = HoodClassicMods.game_names()
	foreign = HoodClassicMods.foreign_override(HoodClassicMods.game_override_path())
	if not (foreign["autoloads"] as PackedStringArray).is_empty():
		# Never written by the game: whatever it starts runs outside Mod Guard.
		_log("WARNING: %s" % (NOTE_FOREIGN % ", ".join(foreign["autoloads"])))  # NO_TRANSLATE
	for arg: String in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if arg == NO_MODS_ARG:
			safe_mode = "flag"
		elif arg.begins_with(MODS_DIR_ARG):
			extra_sources.append(arg.trim_prefix(MODS_DIR_ARG))
		elif arg.begins_with(FAKE_FINGERPRINT_ARG) and OS.is_debug_build():
			_fake_fingerprint = HoodMods.clean_fingerprint(arg.trim_prefix(FAKE_FINGERPRINT_ARG))
		elif arg in NO_WORKSHOP_ARGS:
			# Tests never see, subscribe to or download the account's real items.
			HoodWorkshop.offline = true
	_load_blocklist()
	_cfg.load(cfg_path)
	_scan_cache.load(CACHE_DIR.path_join("scan.cfg"))
	workshop = HoodWorkshop.new()
	_check_sentinel()
	refresh(false)
	if safe_mode == "flag":
		_log("--no-mods: no mod is loaded")  # NO_TRANSLATE
	_mount_enabled()


## Mounts every enabled mod that is not mounted yet, then the overlay and the
## patches (boot only: the early phase).
func _mount_enabled() -> void:
	if safe_mode != "" or _started:
		return
	var wanted: PackedStringArray = []
	for row: Dictionary in _rows:
		if bool(row["enabled"]) and not bool(row["mounted"]) and String(row["error"]) == "":
			wanted.append(row["id"])
	if wanted.is_empty():
		_save_scan_cache()
		return
	# Anything from here on can take the game down with it: leave the note first.
	_write_sentinel(wanted + _boot_enabled)
	for row: Dictionary in _rows:
		if wanted.has(row["id"]) and not bool(row["duplicate"]):
			if not _boot_enabled.has(row["id"]):
				_boot_enabled.append(row["id"])
			_mount(row)
	_save_scan_cache()
	_apply_game_changes()
	# What has to run before the game's own scripts are used.
	for row: Dictionary in _rows:
		if wanted.has(row["id"]) and bool(row["mounted"]) and not bool(row["loaded"]):
			if String(row["type"]) == "classic":
				_classic_early(row)
			elif String(row["type"]) == "gml":
				_gml_early(row)


## Instantiates the entries, once every autoload is in the tree.
func _start() -> void:
	if _started:
		return
	_started = true
	var mounted: PackedStringArray = []
	for row: Dictionary in _rows:
		if bool(row["mounted"]):
			mounted.append(row["id"])
	if not mounted.is_empty():
		_write_sentinel(mounted)
	_verify_patches()
	_make_api()
	for row: Dictionary in _rows:
		if bool(row["mounted"]) and not bool(row["loaded"]):
			_init_entry(row)
	if not mounted.is_empty():
		get_tree().create_timer(SENTINEL_SECONDS, true, false, true).timeout.connect(_clear_sentinel)
	_clean_cache()
	_sync_placed()
	mods_changed.emit()


## Takes back the user:// files of classic mods that are not running this start.
func _sync_placed() -> void:
	var keep := {}
	for row: Dictionary in _rows:
		if String(row["type"]) == "classic" and bool(row["mounted"]):
			keep[String(row["id"])] = true
	var removed := HoodClassicMods.sync(keep)
	if removed > 0:
		_log("classic mods: %d placed files taken back" % removed)  # NO_TRANSLATE


## A classic mod in the early phase: the harmless settings of its
## override.cfg, its files in the user:// folders it starts scripts from, and
## its [code][autoload_prepend][/code] scripts (made now, in the tree before
## the game's own autoloads: [method _ready]).
func _classic_early(row: Dictionary) -> void:
	var id := String(row["id"])
	var classic: Dictionary = row["classic"]
	var applied := 0
	for setting: Dictionary in classic.get("settings", []):
		var key := String(setting["key"])
		var judged := HoodClassicMods.judge_setting(key, String(setting["value"]))
		if bool(judged["ok"]):
			HoodClassicMods.apply_setting(key, judged)
			applied += 1
	# The card already lists the ones not used ([method _describe_classic]).
	var unused := _classic_unused(classic)
	if not unused.is_empty():
		_log("%s: override.cfg settings not used: %s" % [id, ", ".join(unused)])  # NO_TRANSLATE
	var placed := HoodClassicMods.place(id, classic.get("user_files", []))
	var skipped: PackedStringArray = placed["skipped"]
	if not skipped.is_empty():
		_add_warn(row, NOTE_CLASSIC_KEPT % (", ".join(skipped.slice(0, 4)) + (", …" if skipped.size() > 4 else "")))
		_log("%s: files already there, left as they are: %s" % [id, ", ".join(skipped)])  # NO_TRANSLATE
	_log("%s: classic mod, %d settings applied, %d files placed, %d kept" % [id, applied, placed["written"], placed["kept"]])  # NO_TRANSLATE
	var tree := Engine.get_main_loop() as SceneTree
	var root := tree.root if tree != null else null
	for autoload: Dictionary in classic.get("autoloads", []):
		if bool(autoload["prepend"]):
			var node := _make_autoload(row, autoload)
			if node == null:
				continue
			(row["classic_nodes"] as Array).append(node)
			# At boot the root is not in the tree yet and the game's autoloads are
			# not in it: added now, it comes first, as Godot itself puts an
			# [autoload_prepend] one ([method _ready] adds it otherwise).
			if root != null and not root.is_inside_tree() and not root.has_node(NodePath(String(node.name))):
				root.add_child(node)
				_log("%s: started /root/%s (before the game's autoloads)" % [id, node.name])  # NO_TRANSLATE


## A Godot Mod Loader mod in the early phase: it is registered with the
## compatibility layer and its mod_main.gd is made now, so the script
## extensions it installs in [code]_init[/code] come before the game's
## scripts are used. It joins the tree in [method _init_entry].
func _gml_early(row: Dictionary) -> void:
	var id := String(row["id"])
	var raw := String(row["gml_raw"])
	HoodGml.loader = self
	HoodGml.mods[raw] ={"id": id, "raw": raw, "dir": row["folder"], "manifest": mod_info(row), "schema": row["gml_schema"]}
	var path := String(row["folder"]).path_join(HoodGml.MAIN)
	var script := load(path) as GDScript if ResourceLoader.exists(path) else null
	if script == null or not script.can_instantiate():
		row["error"] = REASON_SCRIPT % HoodGml.MAIN
		_log("%s: %s" % [id, row["error"]])  # NO_TRANSLATE
		return
	if not ClassDB.is_parent_class(script.get_instance_base_type(), &"Node"):
		row["error"] = REASON_NOT_NODE % HoodGml.MAIN
		_log("%s: %s" % [id, row["error"]])  # NO_TRANSLATE
		return
	# The 5.x loader handed its ModLoader to _init(modLoader = ModLoader).
	var needed := 0
	for method: Dictionary in script.get_script_method_list():
		if String(method["name"]) == "_init":
			needed = (method["args"] as Array).size() - (method["default_args"] as Array).size()
	var node: Node = null
	if needed == 0:
		node = script.new() as Node
	elif needed == 1:
		node = script.callv(&"new", [load(HoodGml.SHIMS["ModLoader"])]) as Node
	if node == null:
		row["error"] = REASON_SCRIPT % HoodGml.MAIN
		_log("%s: %s could not be made" % [id, HoodGml.MAIN])  # NO_TRANSLATE
		return
	node.name = raw.validate_node_name()
	row["gml_node"] = node
	_log("%s: Godot Mod Loader mod %s made" % [id, raw])  # NO_TRANSLATE


## One of a classic mod's autoloads, as a node named after it (not in the
## tree yet), or null with a note on its card.
func _make_autoload(row: Dictionary, autoload: Dictionary) -> Node:
	var path := String(autoload["path"])
	var res: Resource = load(path) if ResourceLoader.exists(path) else null
	var node: Node = null
	if res is PackedScene:
		node = (res as PackedScene).instantiate()
	elif res is Script and (res as Script).can_instantiate() \
			and ClassDB.is_parent_class((res as Script).get_instance_base_type(), &"Node"):
		node = (res as Script).new() as Node
	if node == null:
		_add_warn(row, NOTE_AUTOLOAD_FAILED % path)
		_log("%s: autoload %s (%s) could not be made" % [row["id"], autoload["name"], path])  # NO_TRANSLATE
		return null
	node.name = String(autoload["name"])
	node.set_meta(&"hood_mod", String(row["id"]))
	node.set_meta(&"hood_autoload", String(autoload["name"]))
	return node


## Puts a classic mod's autoload at /root/<Name>. Another node already there
## under that name (another mod's) wins: this one is dropped, with a note.
func _add_autoload(row: Dictionary, node: Node) -> void:
	var tree := get_tree() if is_inside_tree() else Engine.get_main_loop() as SceneTree
	var root := tree.root if tree != null else null
	if root == null:
		return
	if root.has_node(NodePath(String(node.name))):
		_add_warn(row, NOTE_AUTOLOAD_TWICE % node.name)
		_log("%s: /root/%s is already there, not started again" % [row["id"], node.name])  # NO_TRANSLATE
		(row["classic_nodes"] as Array).erase(node)
		node.free()
		return
	root.add_child(node)
	if not node.is_inside_tree() and node.get_parent() == null:
		# The root was busy adding its children: right after.
		root.add_child.call_deferred(node)
	_log("%s: started /root/%s" % [row["id"], node.name])  # NO_TRANSLATE


## Starts a classic mod's autoloads that are not running yet (the
## [code][autoload][/code] ones: after the game's own).
func _start_classic(row: Dictionary) -> void:
	var made := {}
	for node: Variant in row["classic_nodes"]:
		if is_instance_valid(node):
			made[String((node as Node).get_meta(&"hood_autoload", ""))] = true
	for autoload: Dictionary in (row["classic"] as Dictionary).get("autoloads", []):
		if made.has(String(autoload["name"])):
			continue
		var node := _make_autoload(row, autoload)
		if node != null:
			(row["classic_nodes"] as Array).append(node)
	for node: Variant in (row["classic_nodes"] as Array).duplicate():
		if is_instance_valid(node) and not (node as Node).is_inside_tree() and (node as Node).get_parent() == null:
			_add_autoload(row, node)
	_log("%s %s started (classic mod)" % [row["id"], row["version"]])  # NO_TRANSLATE


## Adds a line to what the mod's card shows in its warning colour.
func _add_warn(row: Dictionary, text: String) -> void:
	if not String(row["warn"]).contains(text):
		row["warn"] = text if String(row["warn"]) == "" else String(row["warn"]) + "\n" + text


## Makes the modding API node, when the game ships one: the script at
## [constant API_PATH], instanced once as this node's child `Hood`. It is
## loaded by path, never named as a class, so this script compiles without it.
func _make_api() -> void:
	if api != null or not ResourceLoader.exists(API_PATH):
		return
	var script := load(API_PATH) as GDScript
	if script == null or not script.can_instantiate() or not ClassDB.is_parent_class(script.get_instance_base_type(), &"Node"):
		_log("the modding API did not load: mods get the loader itself")  # NO_TRANSLATE
		return
	api = script.new() as Node
	api.name = "Hood"
	if &"loader" in api:
		api.set(&"loader", self)
	add_child(api)


## A start that got its mods going and then never reached
## [constant SENTINEL_SECONDS] left the sentinel behind: this start runs
## without mods and turns the ones it named off.
func _check_sentinel() -> void:
	if not FileAccess.file_exists(SENTINEL_PATH):
		return
	var json := JSON.new()
	var data: Dictionary = {}
	if json.parse(FileAccess.get_file_as_string(SENTINEL_PATH)) == OK and json.data is Dictionary:
		data = json.data
	var pid := int(data.get("pid", 0)) if (data.get("pid") is float or data.get("pid") is int) else 0
	# Another copy of the game is starting right now (two windows on one PC).
	if pid > 0 and pid != OS.get_process_id() and OS.is_process_running(pid):
		return
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SENTINEL_PATH))
	if safe_mode == "flag":
		return
	safe_mode = "crash"
	if data.get("mods") is Array:
		for value: Variant in data["mods"]:
			if value is String and HoodMods.valid_id(String(value)):
				crashed_mods.append(String(value))
				_cfg.set_value("mods", String(value), false)
	_cfg.save(cfg_path)
	_log("the last start did not finish: mods off this time (%s)" % ", ".join(crashed_mods))  # NO_TRANSLATE


func _write_sentinel(ids: PackedStringArray) -> void:
	var f := FileAccess.open(SENTINEL_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"pid": OS.get_process_id(), "mods": Array(ids)}))


func _clear_sentinel() -> void:
	if FileAccess.file_exists(SENTINEL_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SENTINEL_PATH))


func _load_blocklist() -> void:
	_blocked_ids.clear()
	_blocked_workshop.clear()
	if not FileAccess.file_exists(BLOCKLIST_PATH):
		return
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(BLOCKLIST_PATH)) != OK or not json.data is Dictionary:
		return
	var rows: Variant = (json.data as Dictionary).get("blocked", [])
	if rows is Array:
		for row: Variant in rows:
			if row is Dictionary:
				block((row as Dictionary).get("id", ""), (row as Dictionary).get("workshop_id", 0),
					(row as Dictionary).get("reason", ""))


## Adds one blocklist row (the shipped list, and tests): a mod id and / or a
## Workshop id, with the reason players read.
func block(id: Variant, workshop_id: Variant, reason: Variant) -> void:
	var why := HoodMods.plain_text(String(reason)).substr(0, 200) if reason is String else ""
	if id is String and HoodMods.valid_id(String(id)):
		_blocked_ids[String(id)] = why
	var ws := HoodMods.parse_uint(workshop_id)
	if ws > 0:
		_blocked_workshop[ws] = why


## Why this mod is blocked ("" when it is not; " " when blocked with no reason given).
func blocked_reason(id: String, workshop_id: int) -> String:
	if _blocked_ids.has(id):
		return String(_blocked_ids[id]) if String(_blocked_ids[id]) != "" else " "
	if workshop_id > 0 and _blocked_workshop.has(workshop_id):
		return String(_blocked_workshop[workshop_id]) if String(_blocked_workshop[workshop_id]) != "" else " "
	return ""


# --------------------------------------------------------------------------
# Scan
# --------------------------------------------------------------------------

## The `mods` folder beside the game: next to the exe in an exported build,
## the project's own (git-ignored) `mods` in a source run.
func game_mods_dir() -> String:
	if OS.has_feature("template"):
		return OS.get_executable_path().get_base_dir().path_join("mods")
	return ProjectSettings.globalize_path("res://mods")


## The folder OPEN MODS FOLDER shows: the one beside the game when the player
## made it, else [constant USER_MODS_DIR] (the game never writes into its own
## install folder, so that one is created instead).
func folder_to_open() -> String:
	if DirAccess.dir_exists_absolute(game_mods_dir()):
		return game_mods_dir()
	var user := ProjectSettings.globalize_path(USER_MODS_DIR)
	DirAccess.make_dir_recursive_absolute(user)
	return user


## Looks at every source again. Mods already running keep running as they
## are; new ones show up turned off. [param announce]: emit [signal mods_changed].
func refresh(announce: bool = true) -> void:
	_scan_began = Time.get_ticks_msec()
	refresh_count += 1
	scan_cut = false
	# A full scan covers every queued Workshop item too.
	_queued.clear()
	var found: Array[Dictionary] = []
	var sources: Array = [[game_mods_dir(), SOURCE_GAME], [ProjectSettings.globalize_path(USER_MODS_DIR), SOURCE_USER]]
	for dir: String in extra_sources:
		sources.append([ProjectSettings.globalize_path(dir) if dir.begins_with("user://") else dir, SOURCE_EXTRA])
	for source: Array in sources:
		_collect(String(source[0]), String(source[1]), 0, false, found)
	if workshop != null and workshop.available():
		_workshop_scanned = true
		# Only what Steam says this player subscribed to, from the folder Steam
		# names for it; anything else in the Workshop content folder is ignored.
		# An item is looked through like a download folder: a mod.json at its
		# top or up to two folders down, several mods, a zip, replacement files.
		for item: Dictionary in workshop.installed_items():
			_collect(String(item.get("folder", "")), SOURCE_WORKSHOP, int(item.get("id", 0)), true, found)
	_adopt(found)
	_save_scan_cache()
	if announce:
		mods_changed.emit()


## Describes every mod under [param dir] into [param found]. [param whole]:
## the folder is one download (a Workshop item, an unpacked zip).
func _collect(dir: String, source: String, workshop_item: int, whole: bool, found: Array[Dictionary],
		from_zip: String = "") -> void:
	var placed := _placed_dirs() if source == SOURCE_USER else {}
	for candidate: Dictionary in HoodMods.scan_folder(dir, whole):
		if not _scan_room(found):
			return
		# Files a classic mod put under user://mods are that mod's, not a mod.
		if placed.has(String(candidate["path"]).simplify_path()):
			continue
		candidate["base"] = dir
		if String(candidate["type"]) == "zip" and from_zip == "" and not _is_pack_zip(String(candidate["path"])):
			# A zip as it was downloaded: checked, unpacked once, then read like a folder.
			var unpacked := _unpack(String(candidate["path"]))
			if String(unpacked["error"]) != "":
				var refused := _blank_row(String(candidate["path"]), "zip", source)
				refused["error"] = unpacked["error"]
				_log("%s refused: %s" % [candidate["path"], refused["error"]])  # NO_TRANSLATE
				found.append(refused)
			else:
				_collect(String(unpacked["dir"]), source, workshop_item, true, found, String(candidate["path"]))
			continue
		var row := _describe(candidate, source, workshop_item)
		if row.is_empty():
			continue
		if from_zip != "":
			row["from_zip"] = from_zip
		found.append(row)


## The folders under user://mods that hold files a classic mod placed
## (absolute paths), and those files.
func _placed_dirs() -> Dictionary:
	var out := {}
	var root := ProjectSettings.globalize_path(USER_MODS_DIR).simplify_path()
	var data := HoodClassicMods.placed()
	for id: String in data:
		for dest: String in data[id]:
			var at := ProjectSettings.globalize_path(dest).simplify_path()
			out[at] = true
			var dir := at.get_base_dir()
			while dir.begins_with(root + "/"):
				out[dir] = true
				dir = dir.get_base_dir()
	return out


## A zip the loader mounts as it is: it holds [code]mods/<id>/mod.json[/code].
static func _is_pack_zip(path: String) -> bool:
	var table := HoodModPack.list(path)
	if not bool(table["ok"]):
		return true
	for entry: Dictionary in table["entries"]:
		var parts := String(entry["path"]).split("/")
		if parts.size() == 3 and parts[0] == "mods" and parts[2] == HoodMods.MANIFEST:
			return true
	return false


## Unpacks a downloaded zip into [constant CACHE_DIR]/unpacked, once per
## stamp of the zip. Nothing in it is run or mounted here. Its file table is
## checked first (paths, links, sizes, refused names and types) and Mod Guard
## reads it: a zip with a program inside is never unpacked. Returns {error, dir}.
func _unpack(zip_path: String) -> Dictionary:
	var out := {"error": "", "dir": ""}
	var base := HoodMods.slug(zip_path.get_file().get_basename())
	var name := "%s-%s" % [base if base != "" else "mod",
		("%s|%d|%d" % [zip_path, FileAccess.get_modified_time(zip_path), _file_size(zip_path)]).md5_text().substr(0, 12)]
	var dest := ProjectSettings.globalize_path(CACHE_DIR).path_join("unpacked").path_join(name)
	_cache_in_use[name] = true
	if FileAccess.file_exists(dest.path_join(".unpacked")):
		out["dir"] = dest
		return out
	if _file_size(zip_path) > MAX_MOD_BYTES:
		out["error"] = REASON_TOO_BIG
		return out
	var table := HoodModPack.list(zip_path)
	if not bool(table["ok"]):
		out["error"] = table["error"]
		return out
	var entries: Array = table["entries"]
	if entries.size() > MAX_MOD_FILES:
		out["error"] = REASON_TOO_MANY
		return out
	var total := 0
	for entry: Dictionary in entries:
		var clean := HoodMods.safe_rel(String(entry["path"]))
		if clean == "":
			out["error"] = REASON_PATH % HoodMods.plain_text(String(entry["path"])).substr(0, 80)
		elif bool(entry["link"]):
			out["error"] = REASON_LINK % clean
		elif int(entry["size"]) > MAX_FILE_BYTES:
			out["error"] = REASON_FILE_TOO_BIG % clean
		elif not _skipped(clean):
			out["error"] = check_name(clean, true, true)
		total += int(entry["size"])
		if total > MAX_MOD_BYTES:
			out["error"] = REASON_TOO_BIG
		if String(out["error"]) != "":
			return out
	var guard := HoodModGuard.scan_pack(zip_path, [], entries)
	for finding: Dictionary in guard["findings"]:
		if String(finding["perm"]) == HoodModGuard.PERM_NATIVE:
			out["error"] = REASON_GUARD % ("%s: %s" % [finding["file"], finding["text"]])
			return out
	_wipe(dest)
	var zip := HoodModPack.open_zip(zip_path)
	if zip == null:
		out["error"] = HoodModPack.REASON_UNREADABLE
		return out
	for entry: Dictionary in entries:
		var rel := String(entry["path"])
		if _skipped(rel):
			continue
		DirAccess.make_dir_recursive_absolute(dest.path_join(rel).get_base_dir())
		var f := FileAccess.open(dest.path_join(rel), FileAccess.WRITE)
		if f != null:
			f.store_buffer(HoodModPack.read(zip_path, entry, MAX_FILE_BYTES, zip))
	zip.close()
	var mark := FileAccess.open(dest.path_join(".unpacked"), FileAccess.WRITE)
	if mark != null:
		mark.store_string(zip_path)
	_log("unpacked %s (%d files)" % [zip_path, entries.size()])  # NO_TRANSLATE
	out["dir"] = dest
	return out


## [param rel] sits in a folder a download drags along ([constant HoodMods.SKIP_DIRS]).
static func _skipped(rel: String) -> bool:
	for part: String in rel.split("/"):
		if HoodMods.SKIP_DIRS.has(part):
			return true
	return false


## Deletes a folder under [constant CACHE_DIR] with everything in it.
static func _wipe(dir: String) -> void:
	var cache := ProjectSettings.globalize_path(CACHE_DIR).simplify_path() + "/"
	if not dir.simplify_path().begins_with(cache) or not DirAccess.dir_exists_absolute(dir):
		return
	for file: String in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	for sub: String in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(sub))
	DirAccess.remove_absolute(dir)


func _scan_room(found: Array[Dictionary]) -> bool:
	if found.size() >= MAX_MODS or Time.get_ticks_msec() - _scan_began > SCAN_BUDGET_MSEC:
		if not scan_cut:
			_log("the mod scan stopped early (%d mods, %d ms)" % [found.size(), Time.get_ticks_msec() - _scan_began])  # NO_TRANSLATE
		scan_cut = true
		return false
	return true


## Merges a fresh scan into [member _rows]: running mods keep their state,
## duplicates are marked, the saved order and switches apply.
func _adopt(found: Array[Dictionary]) -> void:
	var live := {}
	for row: Dictionary in _rows:
		if bool(row["mounted"]):
			live[row["id"]] = row
	var seen := {}
	var next: Array[Dictionary] = []
	for row: Dictionary in found:
		var id := String(row["id"])
		if id != "" and seen.has(id):
			row["duplicate"] = true
			row["error"] = REASON_DUPLICATE
		elif id != "":
			seen[id] = true
			if live.has(id) and String((live[id] as Dictionary)["path"]) == String(row["path"]):
				for key: String in ["mounted", "loaded", "node", "has_settings", "slow", "loaded_version", "folder",
						"cache_zip", "patch_error", "replaced", "stopped", "live", "warn", "classic_nodes", "gml_node", "owned"]:
					row[key] = (live[id] as Dictionary)[key]
				if String(row["error"]) == "":
					row["error"] = String((live[id] as Dictionary)["error"])
		row["enabled"] = _wants(row)
		next.append(row)
	# A running mod whose files went away stays listed until the restart.
	for id: String in live:
		if not seen.has(id):
			next.append(live[id])
	# The order: the player's own (once they moved a mod), else `priority`
	# (lower first), then where it was found. Dependencies go before the mods
	# that need them either way.
	var manual := bool(_cfg.get_value("order", "manual", true)) if _cfg.has_section_key("order", "ids") else false
	var order: Array = _cfg.get_value("order", "ids", []) if _cfg.get_value("order", "ids", []) is Array else []
	var rank := {}
	if manual:
		for i in order.size():
			rank[String(order[i])] = i
	for i in next.size():
		next[i]["found_at"] = i
	next.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ra := int(rank.get(a["id"], 100000)) if not bool(a["duplicate"]) else 200000
		var rb := int(rank.get(b["id"], 100000)) if not bool(b["duplicate"]) else 200000
		if ra != rb:
			return ra < rb
		if int(a["priority"]) != int(b["priority"]):
			return int(a["priority"]) < int(b["priority"])
		return int(a["found_at"]) < int(b["found_at"]))
	_rows = _with_dependencies(next)


## [param rows] with every mod's `dependencies` placed before it. A mod that
## needs one that is not installed (or was refused), or that sits in a circle
## of mods needing each other, gets the reason as its error.
func _with_dependencies(rows: Array[Dictionary]) -> Array[Dictionary]:
	var by_id := {}
	for row: Dictionary in rows:
		if String(row["id"]) != "" and not bool(row["duplicate"]):
			by_id[row["id"]] = row
	var out: Array[Dictionary] = []
	var state := {}
	for row: Dictionary in rows:
		_place(row, by_id, state, out)
	return out


func _place(row: Dictionary, by_id: Dictionary, state: Dictionary, out: Array[Dictionary]) -> void:
	var id := String(row["id"])
	if id == "" or bool(row["duplicate"]):
		out.append(row)
		return
	if state.has(id):
		return
	state[id] = "open"
	for dep: String in row["dependencies"]:
		var needed: Dictionary = by_id.get(dep, {})
		var usable := not needed.is_empty() and (String(needed["error"]) == "" or bool(needed["mounted"]))
		if usable and String(state.get(dep, "")) == "open":
			_refuse(row, REASON_DEP_CYCLE % dep)
			_refuse(needed, REASON_DEP_CYCLE % id)
		elif usable:
			_place(needed, by_id, state, out)
			usable = String(needed["error"]) == "" or bool(needed["mounted"])
		if not usable and String(row["error"]) == "":
			_refuse(row, REASON_DEP_MISSING % dep)
	state[id] = "done"
	out.append(row)


func _refuse(row: Dictionary, why: String) -> void:
	if String(row["error"]) != "" or bool(row["mounted"]):
		return
	row["error"] = why
	row["enabled"] = false
	_log("%s refused: %s" % [row["id"], why])  # NO_TRANSLATE


## The saved switch: a new mod is off, a refused one is never on.
func _wants(row: Dictionary) -> bool:
	if String(row["id"]) == "" or bool(row["duplicate"]) or (String(row["error"]) != "" and not bool(row["mounted"])):
		return false
	return bool(_cfg.get_value("mods", String(row["id"]), false))


func _blank_row(path: String, type: String, source: String) -> Dictionary:
	var row := HoodMods.blank_manifest("")
	row.merge({"path": path, "type": type, "source": source, "pack": "",
		"files": PackedStringArray(), "bytes": 0, "stamp": "", "error": "", "note": "", "runs_code": false,
		"net_code": false, "kind_auto": false, "cache_zip": "", "sha": "", "from_zip": "",
		"guard": {"verdict": HoodModGuard.VERDICT_OK, "findings": [], "perms": [], "undeclared": []},
		"has_patches": false, "replaces": PackedStringArray(), "replaces_code": false, "replace_files": [],
		"patch_error": "", "replaced": 0,
		"enabled": false, "mounted": false, "loaded": false, "node": null, "has_settings": false,
		"slow": false, "duplicate": false, "removing": false, "loaded_version": "",
		"folder": "", "label": path.get_file(),
		# Phase 2: a version made from the files' hash (no mod.json), what can't
		# be undone while running, live switching, classic and Godot Mod Loader mods.
		"version_auto": false, "sticky": false, "stopped": false, "live": false, "warn": "",
		"classic": {}, "classic_nodes": [], "gml_raw": "", "gml_schema": {}, "gml_node": null, "owned": []})
	return row


## One mod as the game sees it. Every check that needs no mounting happens
## here; a failed one leaves `error` set and the mod can't be turned on.
## Empty for a `loose` folder that holds nothing the loader can use.
func _describe(candidate: Dictionary, source: String, workshop_item: int) -> Dictionary:
	var path := String(candidate["path"])
	var type := String(candidate["type"])
	var row := _blank_row(path, "folder" if type == "loose" else type, source)
	var parsed := {}
	var pack_check := {}
	# Game path -> where its replacement is: {dest, path} (a file) or {dest, entry} (in the pack).
	var replace_files: Array = []
	var loose_id := ""
	if type == "classic":
		_describe_classic(row, candidate, replace_files)
		loose_id = String(row["id"])
	elif type == "gml":
		var tree := check_tree(path, false, 0)
		row["files"] = tree["files"]
		row["bytes"] = tree["bytes"]
		row["error"] = tree["error"]
		var manifest_text := _read_text(path.path_join(HoodGml.MANIFEST), HoodMods.MANIFEST_MAX_BYTES + 1)
		row["stamp"] = String(tree["stamp"]) + manifest_text.md5_text().substr(0, 8)
		var gml := HoodGml.read_manifest(manifest_text)
		parsed = {"ok": gml["ok"], "error": gml["error"], "manifest": gml["manifest"], "entry_given": true,
			"kind_given": true}
		row["gml_raw"] = gml["raw"]
		row["gml_schema"] = gml["schema"]
	elif type == "folder" or type == "loose":
		var tree := check_tree(path, type == "folder")
		row["files"] = tree["files"]
		row["bytes"] = tree["bytes"]
		row["error"] = tree["error"]
		row["pack"] = path.path_join(String(tree["pack"])) if String(tree["pack"]) != "" else ""
		row["stamp"] = String(tree["stamp"])
		if type == "loose":
			var prefix := HoodMods.replace_root(tree["files"]) if String(tree["error"]) == "" else "-"
			if prefix == "-" and String(tree["error"]) == "":
				_log("%s: no mod.json and no game file to replace, ignored" % path)  # NO_TRANSLATE
				return {}
			row["type"] = "replace"
			row["pack"] = ""
			loose_id = HoodMods.slug(path.get_file())
			for rel: String in tree["files"]:
				var inner := rel.trim_prefix(prefix)
				if not rel.begins_with(prefix) or not inner.contains("/") or DOC_EXTENSIONS.has(inner.get_extension().to_lower()):
					continue
				var why := check_game_path(inner)
				if why != "" and String(row["error"]) == "":
					row["error"] = why
				replace_files.append({"dest": inner, "path": path.path_join(rel)})
		else:
			var manifest_text := _read_text(path.path_join(HoodMods.MANIFEST), HoodMods.MANIFEST_MAX_BYTES + 1)
			parsed = HoodMods.read_manifest(manifest_text)
			# A file's time only counts seconds: mod.json itself is part of the stamp.
			row["stamp"] = String(row["stamp"]) + manifest_text.md5_text().substr(0, 8)
			for rel: String in tree["files"]:
				if rel.begins_with(HoodMods.REPLACE_DIR + "/"):
					replace_files.append({"dest": rel.trim_prefix(HoodMods.REPLACE_DIR + "/"), "path": path.path_join(rel)})
	else:
		row["pack"] = path
		row["stamp"] = "%d|%d" % [FileAccess.get_modified_time(path), _file_size(path)]
		loose_id = HoodMods.slug(path.get_file().get_basename())
	# Code and the Mod Guard scan: cached by the files' stamp, reading every file is the slow part.
	var key := path.md5_text()
	var cached := String(_scan_cache.get_value(key, "stamp", "")) == String(row["stamp"]) and String(row["stamp"]) != "" \
		and _scan_cache.has_section_key(key, "guard") and _scan_cache.has_section_key(key, "sticky") \
		and int(_scan_cache.get_value(key, "guard_rules", 0)) == HoodModGuard.RULES_VERSION \
		and int(_scan_cache.get_value(key, "flags_rules", 0)) == FLAGS_VERSION
	if String(row["pack"]) != "" and String(row["error"]) == "":
		pack_check = check_pack(String(row["pack"]), String((parsed.get("manifest", {}) as Dictionary).get("id", "")),
			not cached, type != "folder")
		if String(pack_check["error"]) != "":
			row["error"] = pack_check["error"]
		else:
			replace_files.append_array(pack_check["replaces"])
			if type != "folder":
				row["bytes"] = pack_check["bytes"]
				if String(pack_check["manifest"]) != "":
					parsed = HoodMods.read_manifest(String(pack_check["manifest"]))
				else:
					row["type"] = "replace"
	if not parsed.is_empty():
		var manifest: Dictionary = parsed["manifest"]
		for field: String in manifest:
			row[field] = manifest[field]
		if not bool(parsed["ok"]) and String(row["error"]) == "":
			row["error"] = parsed["error"]
		elif not (parsed.get("dropped_tags", PackedStringArray()) as PackedStringArray).is_empty():
			_log("%s: mod.json tags not on the list, dropped: %s" % [row["id"], ", ".join(parsed["dropped_tags"])])  # NO_TRANSLATE
		# The community loader starts main.gd when mod.json names no entry.
		if bool(parsed["ok"]) and not bool(parsed.get("entry_given", true)) and _has_own_file(row, pack_check, "main.gd"):
			row["entry"] = "main.gd"
	elif String(row["type"]) == "replace":
		# No mod.json: a replacement mod, named after its folder or file.
		if loose_id == "" and String(row["error"]) == "":
			row["error"] = HoodMods.REASON_BAD_ID
		row["id"] = loose_id
		row["raw_id"] = loose_id
		row["name"] = HoodMods.plain_text(path.get_file().get_basename() if type != "loose" else path.get_file()).substr(0, HoodMods.NAME_MAX)
		row["description"] = REPLACE_DESCRIPTION
	if String(row["id"]) != "":
		row["label"] = row["name"]
	if workshop_item > 0:
		row["workshop_id"] = workshop_item
	row["has_patches"] = row["patches"] is String or not (row["patches"] as Array).is_empty()
	row["replace_files"] = replace_files
	var dests := PackedStringArray()
	for file: Dictionary in replace_files:
		dests.append(String(file["dest"]))
		if CODE_EXTENSIONS.has(String(file["dest"]).trim_suffix(".remap").get_extension().to_lower()) \
				or String(file["dest"]).begins_with(".godot/exported/"):
			row["replaces_code"] = true
	row["replaces"] = dests
	if String(row["error"]) != "":
		_log("%s refused: %s" % [path, row["error"]])  # NO_TRANSLATE
		return row
	var api_code := false
	if cached:
		row["runs_code"] = bool(_scan_cache.get_value(key, "runs_code", true))
		row["net_code"] = bool(_scan_cache.get_value(key, "net_code", false))
		api_code = bool(_scan_cache.get_value(key, "api_code", false))
		row["sticky"] = bool(_scan_cache.get_value(key, "sticky", true))
		row["sha"] = String(_scan_cache.get_value(key, "sha", ""))
		var kept: Variant = JSON.parse_string(String(_scan_cache.get_value(key, "guard", "")))
		if kept is Dictionary and (kept as Dictionary).get("findings") is Array:
			row["guard"] = kept
		else:
			cached = false
	if not cached:
		var flags := {"code": false, "net": false, "api": false, "sticky": false}
		var guards: Array = []
		if type != "zip" and type != "pck":
			_folder_flags(path, row["files"], flags)
			var loose_files := PackedStringArray()
			for rel: String in row["files"]:
				if path.path_join(rel) != String(row["pack"]):
					loose_files.append(rel)
			guards.append(HoodModGuard.scan_dir(path, loose_files, row["permissions"]))
		if not pack_check.is_empty():
			for flag: String in flags:
				flags[flag] = bool(flags[flag]) or bool(pack_check.get(flag, false))
			guards.append(HoodModGuard.scan_pack(String(row["pack"]), row["permissions"], pack_check["entries"]))
		var guard := combine_guards(guards, row["permissions"])
		row["runs_code"] = flags["code"]
		row["net_code"] = flags["net"]
		api_code = flags["api"]
		row["sticky"] = flags["sticky"]
		row["sha"] = String(guard["hash"])
		guard.erase("hash")
		row["guard"] = guard
		_scan_cache.set_value(key, "stamp", row["stamp"])
		_scan_cache.set_value(key, "runs_code", row["runs_code"])
		_scan_cache.set_value(key, "net_code", row["net_code"])
		_scan_cache.set_value(key, "api_code", api_code)
		_scan_cache.set_value(key, "sticky", row["sticky"])
		_scan_cache.set_value(key, "sha", row["sha"])
		_scan_cache.set_value(key, "guard", JSON.stringify(guard))
		_scan_cache.set_value(key, "guard_rules", HoodModGuard.RULES_VERSION)
		_scan_cache.set_value(key, "flags_rules", FLAGS_VERSION)
		_scan_cache_dirty = true
	# Patches and replaced scripts are code too, wherever they sit.
	row["runs_code"] = bool(row["runs_code"]) or bool(row["has_patches"]) or bool(row["replaces_code"])
	if parsed.is_empty() and (String(row["type"]) != "classic" or String(row["version"]) == ""):
		# No mod.json to carry a version: the files' own fingerprint is one.
		row["version"] = "r" + String(row["sha"]).substr(0, 8)
		row["version_auto"] = true
	# A mod with network code of its own, patches, replaced scripts or scenes, or
	# calls into the gameplay side of the modding API only works when every
	# player runs it, whatever its mod.json says: the co-op check has to count it.
	var why_gameplay := "net" if bool(row["net_code"]) else ("code" if bool(row["has_patches"]) or bool(row["replaces_code"]) \
		or (api_code and not parsed.is_empty() and not bool(parsed.get("kind_given", false))) else "")
	if why_gameplay != "" and String(row["kind"]) != HoodMods.KIND_GAMEPLAY:
		row["kind"] = HoodMods.KIND_GAMEPLAY
		row["kind_auto"] = true
		_log("%s has %s: counted as gameplay" % [row["id"], "network code" if why_gameplay == "net" else "patches, replaced code or gameplay API calls"])  # NO_TRANSLATE
	var blocked := blocked_reason(String(row["id"]), int(row["workshop_id"]))
	if blocked != "":
		row["error"] = REASON_BLOCKED % blocked.strip_edges()
	elif String((row["guard"] as Dictionary)["verdict"]) == HoodModGuard.VERDICT_BLOCKED:
		row["error"] = REASON_GUARD % _first_block(row["guard"])
	elif int(row["mod_api"]) > MOD_API:
		row["error"] = REASON_NEWER_API % [int(row["mod_api"]), MOD_API]
	elif String(row["game_version"]) != "" and HoodMods.compare_versions(_game_version(), String(row["game_version"])) < 0:
		row["error"] = REASON_GAME_VERSION % row["game_version"]
	elif int(row["mod_api"]) > 0 and int(row["mod_api"]) < MOD_API:
		row["note"] = NOTE_OLD_API
	if bool(row["kind_auto"]) and String(row["note"]) == "":
		row["note"] = NOTE_NET_GAMEPLAY if why_gameplay == "net" else NOTE_CODE_GAMEPLAY
	if String(row["error"]) != "":
		_log("%s (%s) refused: %s" % [row["id"], path, row["error"]])  # NO_TRANSLATE
	return row


## A classic mod: the folder that holds its own override.cfg. Its files go to
## their res:// paths through the overlay, or to the user:// folders its
## override.cfg starts scripts from; the loader starts its autoloads itself.
## Fills [param row] and [param replace_files].
func _describe_classic(row: Dictionary, candidate: Dictionary, replace_files: Array) -> void:
	var path := String(row["path"])
	var tree := check_tree(path, false, 1)
	row["files"] = tree["files"]
	row["bytes"] = tree["bytes"]
	row["error"] = tree["error"]
	row["pack"] = ""
	var cfg_text := _read_text(path.path_join(HoodClassicMods.CFG), HoodClassicMods.MAX_CFG_BYTES + 1)
	row["stamp"] = String(tree["stamp"]) + cfg_text.md5_text().substr(0, 8)
	var own := PackedStringArray()
	for rel: String in tree["files"]:
		# override.cfg itself, the read-me and the Workshop picture stay in the folder.
		if rel == HoodClassicMods.CFG or is_preview(rel) \
				or (not rel.contains("/") and DOC_EXTENSIONS.has(rel.get_extension().to_lower())):
			continue
		own.append(rel)
	var read := {"error": HoodClassicMods.REASON_CFG % "too big", "autoloads": [], "user_dirs": PackedStringArray(), "settings": []}
	if cfg_text.to_utf8_buffer().size() <= HoodClassicMods.MAX_CFG_BYTES:
		read = HoodClassicMods.read(cfg_text, own, _game_names)
	if String(row["error"]) == "" and String(read["error"]) != "":
		row["error"] = read["error"]
	var user_dirs: PackedStringArray = read["user_dirs"]
	var user_files: Array = []
	for rel: String in own:
		if rel.contains("/") and user_dirs.has(rel.get_slice("/", 0)):
			user_files.append({"dest": "user://" + rel, "path": path.path_join(rel)})
			continue
		var why := check_classic_path(rel)
		if why != "" and String(row["error"]) == "":
			row["error"] = why
		replace_files.append({"dest": rel, "path": path.path_join(rel)})
	row["classic"] = {"autoloads": read["autoloads"], "settings": read["settings"], "user_files": user_files,
		"user_dirs": user_dirs}
	# Named after its folder ("WAF Core v1.0.2" -> "WAF Core"); a Workshop item's
	# folder is a number, so its first autoload names it there.
	var folder := path.get_file()
	var name := HoodClassicMods.clean_name(folder)
	if name.is_valid_int() and not (read["autoloads"] as Array).is_empty():
		name = String((read["autoloads"] as Array)[0]["name"])
	row["id"] = HoodMods.slug(name)
	row["raw_id"] = row["id"]
	row["name"] = HoodMods.plain_text(name).substr(0, HoodMods.NAME_MAX)
	if String(row["id"]) == "" and String(row["error"]) == "":
		row["error"] = HoodMods.REASON_BAD_ID
	var version := HoodClassicMods.version_in(folder)
	var parent := path.get_base_dir()
	if version == "" and parent.simplify_path() != String(candidate.get("base", "")).simplify_path():
		version = HoodClassicMods.version_in(parent.get_file())
	row["version"] = version
	row["description"] = CLASSIC_DESCRIPTION
	row["entry"] = ""
	# Pictures, sounds and fonts only, starting nothing: this PC alone (the rule
	# replacement mods follow). Anything else changes the game the way it likes:
	# every player in a session needs it.
	row["kind"] = HoodMods.KIND_CLIENT if classic_client_only(read["autoloads"], user_files, replace_files) \
		else HoodMods.KIND_GAMEPLAY
	# The settings it would like but does not get, on its card before it is on.
	var unused := _classic_unused(row["classic"])
	if not unused.is_empty():
		_add_warn(row, NOTE_CLASSIC_SETTINGS % (", ".join(unused.slice(0, 6)) + (", …" if unused.size() > 6 else "")))


## A classic mod is client only: it starts no script (no autoloads, nothing
## placed in user://) and every file it puts at a game path is a picture, a
## sound or a font ([constant MEDIA_EXTENSIONS]: no script, scene or resource,
## so nothing that can carry code).
static func classic_client_only(autoloads: Array, user_files: Array, replace_files: Array) -> bool:
	if not autoloads.is_empty() or not user_files.is_empty() or replace_files.is_empty():
		return false
	for file: Dictionary in replace_files:
		if not MEDIA_EXTENSIONS.has(String(file["dest"]).get_extension().to_lower()):
			return false
	return true


## The keys of a classic mod's override.cfg settings the game does not use.
static func _classic_unused(classic: Dictionary) -> PackedStringArray:
	var unused := PackedStringArray()
	for setting: Dictionary in classic.get("settings", []):
		if not bool(HoodClassicMods.judge_setting(String(setting["key"]), String(setting["value"]))["ok"]):
			unused.append(HoodMods.plain_text(String(setting["key"])).substr(0, 80))
	return unused


## Why a classic mod may not put a file at the game path [param dest], or "":
## [method check_game_path], except that its own folders under
## [code]mods/[/code] are fine (the community's classic mods keep their files
## there), as long as it does not pass itself off as a HOOD mod (mod.json).
static func check_classic_path(dest: String) -> String:
	var clean := HoodMods.safe_rel(dest)
	if clean.to_lower().begins_with("mods/") and clean.count("/") >= 2:
		if clean.get_file().to_lower() == HoodMods.MANIFEST:
			return REASON_PATH % clean
		return check_game_path(clean.substr(5))
	return check_game_path(dest)


## The mod has [param rel] among its own files (in its folder or its pack).
func _has_own_file(row: Dictionary, pack_check: Dictionary, rel: String) -> bool:
	if (row["files"] as PackedStringArray).has(rel):
		return true
	return not pack_check.is_empty() and (pack_check["own"] as Array).has(rel)


## The first thing in a Mod Guard result that blocks the mod, as "file: what".
static func _first_block(guard: Dictionary) -> String:
	for finding: Dictionary in guard["findings"]:
		if not HoodModGuard.ASK_PERMISSIONS.has(String(finding["perm"])):
			var at := String(finding["file"]) + (":%d" % int(finding["line"]) if int(finding["line"]) > 0 else "")
			return "%s: %s" % [at, finding["text"]]
	return ""


## Several Mod Guard results (a folder's loose files and its pack) as one.
static func combine_guards(results: Array, declared: Array) -> Dictionary:
	if results.size() == 1:
		return (results[0] as Dictionary).duplicate()
	var findings: Array = []
	var hashes := PackedStringArray()
	for result: Dictionary in results:
		findings.append_array(result["findings"])
		hashes.append(String(result["hash"]))
	var out: Dictionary = HoodModGuard._result(findings.slice(0, HoodModGuard.MAX_FINDINGS), declared, "|".join(hashes).sha256_text())
	return out


func _save_scan_cache() -> void:
	if not _scan_cache_dirty:
		return
	_scan_cache_dirty = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
	_scan_cache.save(CACHE_DIR.path_join("scan.cfg"))


# --------------------------------------------------------------------------
# File checks (the loader and the publish tool share these)
# --------------------------------------------------------------------------

## Why the file [param rel] (relative to its mod's root, forward slashes) may
## not be in a mod, or "": a path that could leave the mod, a `.godot` folder,
## one of [constant REFUSED_NAMES], or a program / native code
## ([constant HoodModGuard.NATIVE_EXTENSIONS]). Any other file is carried.
## [param _packs_ok] is kept for older callers. [param game_area]: the file
## may yet turn out to sit at a game path ([method check_game_path] decides
## about `.godot` and the refused names there).
static func check_name(rel: String, _packs_ok: bool, game_area: bool = false) -> String:
	var clean := HoodMods.safe_rel(rel)
	if clean == "":
		return REASON_PATH % HoodMods.plain_text(rel).substr(0, 80)
	var file := clean.get_file().to_lower()
	if not game_area:
		for part: String in clean.split("/"):
			if part.to_lower() == ".godot":
				return REASON_FILE_TYPE % clean
		if REFUSED_NAMES.has(file):
			return REASON_FILE_TYPE % clean
	if HoodModGuard.NATIVE_EXTENSIONS.has(file.get_extension()):
		return REASON_FILE_TYPE % clean
	return ""


## Why a mod may not put a file at the game path [param dest] (no res://), or
## "". Refused: a path that leaves res://, [code]mods/[/code] (a mod's own
## files go through its mod.json), [constant REFUSED_NAMES], `.godot` outside
## [constant GODOT_DATA_DIRS], the mod loader's own files
## ([method HoodMods.protected]) and programs / native code.
static func check_game_path(dest: String) -> String:
	var clean := HoodMods.safe_rel(dest)
	if clean == "":
		return REASON_PATH % HoodMods.plain_text(dest).substr(0, 80)
	var lower := clean.to_lower()
	if REFUSED_NAMES.has(lower.get_file()) or HoodModGuard.NATIVE_EXTENSIONS.has(lower.get_extension()):
		return REASON_FILE_TYPE % clean
	if lower.begins_with("mods/"):
		return REASON_PATH % clean
	if lower.begins_with(".godot/") or lower.contains("/.godot/"):
		var data := false
		for dir: String in GODOT_DATA_DIRS:
			data = data or lower.begins_with(dir)
		if not data:
			return REASON_FILE_TYPE % clean
	if HoodMods.protected(lower):
		return REASON_PROTECTED % clean
	return ""


## The mod's Workshop picture: `preview.png` / `.jpg` at its top level.
static func is_preview(rel: String) -> bool:
	return rel.to_lower() in ["preview.png", "preview.jpg", "preview.jpeg"]


## Walks a mod folder. Returns {error, files, bytes, pack, stamp}: `files`
## relative and sorted, `pack` the one root pack ("" = none), `stamp` changes
## when any file does. Links and junctions, a refused file, a path that would
## leave the folder or a broken limit set `error`. Files under `replace/` are
## checked as game paths. [param need_manifest] false: a folder with no
## mod.json (replacement files; the caller checks their game paths).
## [param loose]: 1 / 0 checks the files as game paths / as the mod's own
## (-1: game paths exactly when no mod.json is needed).
static func check_tree(dir: String, need_manifest: bool = true, loose: int = -1) -> Dictionary:
	var out := {"error": "", "files": PackedStringArray(), "bytes": 0, "pack": "", "stamp": ""}
	# Plain arrays while walking: a packed array held in a Dictionary is copied
	# when it is cast, so appending to it there would be lost.
	var files: Array[String] = []
	var stamp: Array[String] = []
	_walk(dir, "", out, files, stamp, not need_manifest if loose < 0 else loose > 0)
	files.sort()
	stamp.sort()
	out["files"] = PackedStringArray(files)
	out["stamp"] = "\n".join(PackedStringArray(stamp)).md5_text()
	if String(out["error"]) == "" and need_manifest and not files.has(HoodMods.MANIFEST):
		out["error"] = HoodMods.REASON_NO_MANIFEST
	return out


static func _walk(root: String, rel: String, out: Dictionary, files: Array[String], stamp: Array[String], loose: bool) -> void:
	if String(out["error"]) != "":
		return
	var at := root if rel == "" else root.path_join(rel)
	var dir := DirAccess.open(at)
	if dir == null:
		out["error"] = REASON_PATH % rel
		return
	dir.include_hidden = true
	var replace_prefix := HoodMods.REPLACE_DIR + "/"
	for file: String in dir.get_files():
		var path := file if rel == "" else rel.path_join(file)
		if file == ".unpacked" and rel == "":
			continue
		if dir.is_link(file):
			out["error"] = REASON_LINK % path
			return
		var why := check_name(path, true, loose or path.begins_with(replace_prefix))
		if why == "" and not loose and path.begins_with(replace_prefix):
			why = check_game_path(path.trim_prefix(replace_prefix))
		elif why == "" and not HoodMods.inside(root, path):
			why = REASON_PATH % path
		if why != "":
			out["error"] = why
			return
		if PACK_EXTENSIONS.has(file.get_extension().to_lower()) and rel == "" and not loose:
			if String(out["pack"]) != "":
				out["error"] = REASON_TWO_PACKS
				return
			out["pack"] = path
		var size := _file_size(at.path_join(file))
		if size > MAX_FILE_BYTES:
			out["error"] = REASON_FILE_TOO_BIG % path
			return
		if is_preview(path) and size > PREVIEW_MAX_BYTES:
			out["error"] = REASON_PREVIEW_BIG
			return
		out["bytes"] = int(out["bytes"]) + size
		files.append(path)
		stamp.append("%s|%d|%d" % [path, FileAccess.get_modified_time(at.path_join(file)), size])
		if files.size() > MAX_MOD_FILES:
			out["error"] = REASON_TOO_MANY
			return
		if int(out["bytes"]) > MAX_MOD_BYTES:
			out["error"] = REASON_TOO_BIG
			return
	for sub: String in dir.get_directories():
		var path := sub if rel == "" else rel.path_join(sub)
		if HoodMods.SKIP_DIRS.has(sub):
			continue
		if dir.is_link(sub):
			out["error"] = REASON_LINK % path
			return
		# A `.godot` folder only at game paths (its files are checked there).
		var game_area := loose or (path + "/").begins_with(replace_prefix)
		if (sub.to_lower() == ".godot" and not game_area) or HoodMods.safe_rel(path) == "":
			out["error"] = REASON_FILE_TYPE % path if sub.to_lower() == ".godot" else REASON_PATH % path
			return
		_walk(root, path, out, files, stamp, loose)
		if String(out["error"]) != "":
			return


## Checks a pack's file table before it is mounted. [param id]: the mod it
## must be for ("" = whatever single mod it holds). Every entry is normalised
## and is either one of the mod's own files, under [code]mods/<id>/[/code]
## ([method check_name]), or a file at a game path ([method check_game_path]);
## links, a second mod or a broken limit refuse it. [param deep]: also read
## the scripts and scenes for {code, net, api}. [param bare_ok]: a pack with
## no [code]mods/<id>/[/code] at all is fine (replacement files only).
## Returns {error, id, bytes, code, net, api, runs_code, net_code, manifest,
## entries, own, replaces}: `own` the mod's files relative to its folder,
## `replaces` rows {dest, entry} for [method HoodModPatcher.build_overlay].
static func check_pack(path: String, id: String, deep: bool = true, bare_ok: bool = true) -> Dictionary:
	var out := {"error": "", "id": id, "bytes": 0, "code": false, "net": false, "api": false, "sticky": false, "runs_code": false,
		"net_code": false, "manifest": "", "entries": [], "own": [], "replaces": []}
	if _file_size(path) > MAX_MOD_BYTES:
		out["error"] = REASON_TOO_BIG
		return out
	var table := HoodModPack.list(path)
	if not bool(table["ok"]):
		out["error"] = table["error"]
		return out
	var entries: Array = table["entries"]
	out["entries"] = entries
	if entries.size() > MAX_MOD_FILES:
		out["error"] = REASON_TOO_MANY
		return out
	var manifest_entry := {}
	var zip := HoodModPack.open_zip(path) if deep else null
	for entry: Dictionary in entries:
		var raw := String(entry["path"])
		var clean := HoodMods.safe_rel(raw)
		if clean == "":
			out["error"] = REASON_PATH % HoodMods.plain_text(raw).substr(0, 80)
			break
		if bool(entry["link"]):
			out["error"] = REASON_LINK % clean
			break
		var size := int(entry["size"])
		if size > MAX_FILE_BYTES:
			out["error"] = REASON_FILE_TOO_BIG % clean
			break
		out["bytes"] = int(out["bytes"]) + size
		if int(out["bytes"]) > MAX_MOD_BYTES:
			out["error"] = REASON_TOO_BIG
			break
		var inner := clean
		if clean.begins_with("mods/"):
			var owner := clean.get_slice("/", 1)
			if String(out["id"]) == "":
				out["id"] = owner
			if owner != String(out["id"]) or clean.count("/") < 2 or not HoodMods.valid_id(owner):
				out["error"] = REASON_PACK_PLACE % [out["id"], clean]
				break
			inner = clean.trim_prefix("mods/%s/" % owner)
			if inner == HoodMods.MANIFEST:
				manifest_entry = entry
			(out["own"] as Array).append(inner)
			var why := check_name(inner, false)
			if why != "":
				out["error"] = why
				break
			if is_preview(inner) and size > PREVIEW_MAX_BYTES:
				out["error"] = REASON_PREVIEW_BIG
				break
		else:
			var why := check_game_path(clean)
			if why != "":
				out["error"] = why
				break
			(out["replaces"] as Array).append({"dest": clean, "entry": entry, "pack": path})
		if deep and not (bool(out["code"]) and bool(out["net"]) and bool(out["api"]) and bool(out["sticky"])):
			_entry_flags(inner, func() -> PackedByteArray: return HoodModPack.read(path, entry, SCAN_TEXT_MAX, zip), size, out)
	if zip != null:
		zip.close()
	out["runs_code"] = out["code"]
	out["net_code"] = out["net"]
	if String(out["error"]) != "":
		return out
	if String(out["id"]) == "":
		if bare_ok and not (out["replaces"] as Array).is_empty():
			return out
		out["error"] = REASON_PACK_NO_MOD
		return out
	if id != "" and String(out["id"]) != id:
		out["error"] = REASON_ID_FOLDER % [out["id"], id]
		return out
	if not manifest_entry.is_empty():
		out["manifest"] = HoodModPack.read(path, manifest_entry, HoodMods.MANIFEST_MAX_BYTES).get_string_from_utf8()
	elif id == "":
		out["error"] = REASON_PACK_NO_MOD
	return out


## Sets [param flags] {code, net, api} from one file ([method _entry_is_code],
## [method text_has_net], [method text_has_api]), reading it once at most.
static func _entry_flags(rel: String, read: Callable, size: int, flags: Dictionary) -> void:
	var ext := rel.get_extension().to_lower()
	if ext in ["gd", "gdc", "res", "scn"]:
		flags["code"] = true
	if not ext in ["gd", "tscn", "tres"]:
		return
	if size > SCAN_TEXT_MAX:
		flags["code"] = true
		return
	var text := (read.call() as PackedByteArray).get_string_from_utf8()
	if ext != "gd" and not bool(flags["code"]) and text_has_script(text):
		flags["code"] = true
	if not bool(flags["net"]) and text_has_net(text):
		flags["net"] = true
	if ext == "gd" and not bool(flags["api"]) and text_has_api(text):
		flags["api"] = true
	if ext == "gd" and not bool(flags.get("sticky", true)):
		for call: String in STICKY_CALLS:
			if text.contains(call):
				flags["sticky"] = true
		if not bool(flags["sticky"]) and RegEx.create_from_string(STICKY_WRITES).search(text) != null:
			flags["sticky"] = true


func _folder_flags(dir: String, files: PackedStringArray, flags: Dictionary) -> void:
	for rel: String in files:
		var at := dir.path_join(rel)
		_entry_flags(rel, func() -> PackedByteArray: return _read_head(at, SCAN_TEXT_MAX), _file_size(at), flags)


## A script that calls into the gameplay side of the modding API
## ([code]hood.items.derive(...)[/code], vehicles, quests, jobs, world, weapons,
## net): what it adds has to exist on every player's game.
static func text_has_api(text: String) -> bool:
	return RegEx.create_from_string("\\b\\w+\\s*\\.\\s*(items|vehicles|quests|jobs|world|weapons|net)\\s*\\.\\s*\\w+\\s*\\(").search(text) != null


## A mod "runs code" when it holds a script, a scene or resource with a script
## in it, or a binary scene / resource (those are not read, so they count).
static func _entry_is_code(rel: String, read: Callable, size: int) -> bool:
	match rel.get_extension().to_lower():
		"gd", "gdc", "res", "scn":
			return true
		"tscn", "tres":
			if size > SCAN_TEXT_MAX:
				return true
			return text_has_script((read.call() as PackedByteArray).get_string_from_utf8())
	return false


## A text scene or resource that carries code: a built-in GDScript, script
## source, or a script file other than the game's own ([code]res://scripts/[/code]).
static func text_has_script(text: String) -> bool:
	if text.contains("GDScript\"") or text.contains("script/source") or text.contains("CSharpScript"):
		return true
	for line: String in text.split("\n"):
		if line.begins_with("[ext_resource") and line.contains("type=\"Script\"") \
				and not line.contains("path=\"res://scripts/"):
			return true
	return false


## A mod has "network code" when a script of its own declares an [code]@rpc[/code]
## or sets one up with [code]rpc_config[/code], or a scene of its own replicates
## nodes: those calls go to the same mod on the other players' games, so it
## only works when everyone in the session runs it. Binary scenes are not read.
static func _entry_has_net(rel: String, read: Callable) -> bool:
	match rel.get_extension().to_lower():
		"gd", "tscn", "tres":
			return text_has_net((read.call() as PackedByteArray).get_string_from_utf8())
	return false


static func text_has_net(text: String) -> bool:
	for word: String in ["rpc_config(", "MultiplayerSynchronizer", "MultiplayerSpawner", "SceneReplicationConfig"]:
		if text.contains(word):
			return true
	return RegEx.create_from_string("(?m)^[ \\t]*@rpc\\b").search(text) != null


static func _read_head(path: String, max_bytes: int) -> PackedByteArray:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_buffer(mini(f.get_length(), max_bytes)) if f != null else PackedByteArray()


static func _file_size(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f != null else 0


static func _read_text(path: String, max_bytes: int) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	return f.get_buffer(mini(f.get_length(), max_bytes)).get_string_from_utf8()


# --------------------------------------------------------------------------
# Mount and start
# --------------------------------------------------------------------------

## Puts the mod's files at res://mods/<id>/. False (and `error` or `note`
## set) when it may not or can not be mounted.
func _mount(row: Dictionary) -> bool:
	var id := String(row["id"])
	if String(row["error"]) != "" or bool(row["mounted"]) or id == "":
		return false
	if needs_consent(id):
		# A code mod the player never confirmed in this version stays off.
		row["note"] = NOTE_CONSENT
		row["enabled"] = false
		_cfg.set_value("mods", id, false)
		_cfg.save(cfg_path)
		_log("%s %s runs code and was not confirmed: left off" % [id, row["version"]])  # NO_TRANSLATE
		return false
	for dep: String in row["dependencies"]:
		if not bool(_row(dep).get("mounted", false)):
			row["note"] = NOTE_DEP_OFF % dep
			_log("%s needs %s, which is not on: not loaded" % [id, dep])  # NO_TRANSLATE
			return false
	var type := String(row["type"])
	var folder := "res://mods/%s" % id
	if type == "gml":
		# Where a Godot Mod Loader mod's scripts look for their files.
		folder = "res://%s/%s" % [HoodGml.UNPACKED, row["gml_raw"]]
	var in_project := not OS.has_feature("template") and type != "gml" \
		and String(row["path"]).simplify_path() == ProjectSettings.globalize_path(folder).simplify_path()
	# A mod with no mod.json only replaces game files, and a classic mod's files
	# all sit at game paths: nothing of their own to mount.
	if not in_project and type != "replace" and type != "classic":
		var pack := String(row["pack"]) if String(row["pack"]) != "" else _cache_zip(row)
		# replace_files = false: the mod's own pack only ever adds files. What it
		# replaces goes through the overlay ([method _apply_game_changes]).
		if pack == "" or not ProjectSettings.load_resource_pack(ProjectSettings.globalize_path(pack) \
				if pack.begins_with("user://") else pack, false):
			row["error"] = REASON_MOUNT
			_log("%s: could not mount %s" % [id, pack])  # NO_TRANSLATE
			return false
		if String(row["pack"]) == "":
			row["cache_zip"] = pack.get_file()
	row["mounted"] = true
	row["folder"] = folder if type != "replace" and type != "classic" else ""
	row["loaded_version"] = row["version"]
	_log("%s %s mounted from %s" % [id, row["version"], row["path"]])  # NO_TRANSLATE
	return true


## The file name of [param row]'s zip in [constant CACHE_DIR].
static func _cache_name(row: Dictionary) -> String:
	var key := "2|%s|%s" % [row["stamp"], _alias(row)]
	if String(row.get("type", "")) == "gml":
		# Rewritten scripts: built again when the game (and its stand-ins) changes.
		key += "|gml|%s|%s" % [row.get("gml_raw", ""), _game_version()]  # NO_TRANSLATE
	return "%s-%s.zip" % [String(row["id"]), key.md5_text().substr(0, 12)]


## A second folder name the mod's files are mounted under: its folder's own
## name when that is not its id (mods made for the community loader read their
## files from [code]res://mods/<folder>/[/code]). "" = none.
static func _alias(row: Dictionary) -> String:
	var name := String(row["path"]).get_file()
	if String(row.get("type", "")) != "folder" or name == String(row["id"]) or String(row.get("from_zip", "")) != "" \
			or HoodMods.safe_rel(name) == "" or name.to_lower() == String(row["id"]):
		return ""
	return name


## Once the mods are mounted: deletes every zip in [constant CACHE_DIR] that no
## mounted mod uses (mods turned off, removed or unsubscribed, half-written
## ones), so the cache never grows past what this start runs. The scan cache
## drops mods that are gone, but only after a full scan that included the
## Workshop, so a start without Steam keeps the Workshop mods' rows.
func _clean_cache() -> void:
	if safe_mode != "":
		return
	var cache := ProjectSettings.globalize_path(CACHE_DIR)
	var keep := {}
	for row: Dictionary in _rows:
		if bool(row["mounted"]) and String(row.get("cache_zip", "")) != "":
			keep[String(row["cache_zip"])] = true
	if not DirAccess.dir_exists_absolute(cache):
		return
	for file: String in DirAccess.get_files_at(cache):
		if (file.ends_with(".zip") or file.ends_with(".zip.tmp") or ((file.begins_with("overlay-") or file.begins_with("patches-"))
				and file.ends_with(".json"))) and not keep.has(file) and not _cache_in_use.has(file):
			if DirAccess.remove_absolute(cache.path_join(file)) == OK:
				_log("mod cache: removed %s" % file)  # NO_TRANSLATE
	if not scan_cut:
		for sub: String in (DirAccess.get_directories_at(cache.path_join("unpacked"))
				if DirAccess.dir_exists_absolute(cache.path_join("unpacked")) else PackedStringArray()):
			if not _cache_in_use.has(sub):
				_wipe(cache.path_join("unpacked").path_join(sub))
	if scan_cut or not _workshop_scanned:
		return
	var known := {}
	for row: Dictionary in _rows:
		known[String(row["path"]).md5_text()] = true
	for key: String in _scan_cache.get_sections():
		if not known.has(key):
			_scan_cache.erase_section(key)
			_scan_cache_dirty = true
	_save_scan_cache()


## A loose folder as a zip under [constant CACHE_DIR], built once per stamp:
## the files that passed [method check_tree], under mods/<id>/.
func _cache_zip(row: Dictionary) -> String:
	var id := String(row["id"])
	var cache := ProjectSettings.globalize_path(CACHE_DIR)
	DirAccess.make_dir_recursive_absolute(cache)
	var target := cache.path_join(_cache_name(row))
	if FileAccess.file_exists(target):
		return target
	for old: String in DirAccess.get_files_at(cache):
		if old.begins_with(id + "-") and old.ends_with(".zip") and old.trim_prefix(id + "-").length() == 16:
			DirAccess.remove_absolute(cache.path_join(old))
	var zip := ZIPPacker.new()
	# Stored, not deflated: mod files are mostly PNG / OGG / imported data that
	# are compressed already, and deflating 200 MB held the first start by 3 s.
	zip.compression_level = ZIPPacker.COMPRESSION_NONE
	if zip.open(target + ".tmp") != OK:
		return ""
	# The mod's own files; what sits under replace/ goes through the overlay.
	var roots: PackedStringArray = ["mods/" + id]
	var gml := String(row.get("type", "")) == "gml"
	if gml:
		# A Godot Mod Loader mod: under mods-unpacked/<Namespace-Name>/, every
		# script of it pointed at the game's stand-ins ([method HoodGml.rewrite]).
		roots = ["%s/%s" % [HoodGml.UNPACKED, row["gml_raw"]]]
	elif _alias(row) != "" and _row(_alias(row)).is_empty():
		roots.append("mods/" + _alias(row))
	for rel: String in row["files"]:
		if rel.begins_with(HoodMods.REPLACE_DIR + "/") and not gml:
			continue
		var bytes := FileAccess.get_file_as_bytes(String(row["path"]).path_join(rel))
		if gml and rel.get_extension().to_lower() == "gd":
			bytes = HoodGml.rewrite(bytes.get_string_from_utf8()).to_utf8_buffer()
		for root: String in roots:
			zip.start_file("%s/%s" % [root, rel])
			zip.write_file(bytes)
			zip.close_file()
	zip.close()
	if DirAccess.rename_absolute(target + ".tmp", target) != OK:
		return ""
	return target


# --------------------------------------------------------------------------
# Replacement files and patches (the early phase)
# --------------------------------------------------------------------------

## What this build of the game is, for the cache keys: its version and, in an
## exported game, its pack's stamp.
static func _game_stamp() -> String:
	var pck := OS.get_executable_path().get_basename() + ".pck"
	if OS.has_feature("template") and FileAccess.file_exists(pck):
		return "%s|%d|%d" % [_game_version(), FileAccess.get_modified_time(pck), _file_size(pck)]
	return _game_version()


## Builds and mounts, over the game's files, the overlay (every mounted mod's
## replacement files) and then the patched game scripts, each from the cache
## when nothing changed. Runs in the early phase, before any game script the
## mods touch is loaded; what could not be used is put on the mod's card.
func _apply_game_changes() -> void:
	var cache := ProjectSettings.globalize_path(CACHE_DIR)
	DirAccess.make_dir_recursive_absolute(cache)
	var began := Time.get_ticks_msec()
	# The overlay.
	var entries: Array = []
	var overlay_key := "%d|%s" % [HoodModPatcher.FORMAT, _game_stamp()]
	for row: Dictionary in _rows:
		if not bool(row["mounted"]):
			continue
		var media := _gml_media(row) if String(row["type"]) == "gml" else []
		if (row["replace_files"] as Array).is_empty() and media.is_empty():
			continue
		var files: Array = media.duplicate()
		for file: Dictionary in media:
			overlay_key += "|" + String(file["dest"])
		for file: Dictionary in row["replace_files"]:
			if file.has("path"):
				var at := String(file["path"])
				files.append({"dest": file["dest"], "path": at, "read": func() -> PackedByteArray: return FileAccess.get_file_as_bytes(at)})
			else:
				var pack := String(file["pack"])
				var entry: Dictionary = file["entry"]
				files.append({"dest": file["dest"], "path": "", "read": func() -> PackedByteArray:
					return HoodModPack.read(pack, entry, MAX_FILE_BYTES)})
		entries.append({"mod": row["id"], "files": files})
		overlay_key += "|%s@%s:%s" % [row["id"], row["sha"], ",".join(row["replaces"])]
	if entries.is_empty():
		overlay_key = ""
	else:
		overlay_key = overlay_key.sha256_text()
		var overlay := HoodModPatcher.build_overlay(entries, cache, overlay_key)
		_use_pack(String(overlay["pack"]), bool(overlay["ok"]), "overlay")  # NO_TRANSLATE
		for row: Dictionary in _rows:
			row["replaced"] = (overlay["files"] as Dictionary).values().count(row["id"]) if bool(row["mounted"]) else int(row["replaced"])
		for error: Dictionary in overlay["errors"]:
			var row := _row(String(error["mod"]))
			_log("%s: replacement %s: %s" % [error["mod"], error["file"], error["error"]])  # NO_TRANSLATE
			if not row.is_empty() and String(row["patch_error"]) == "" and String(error["error"]) == HoodModPatcher.ERROR_READ:
				row["patch_error"] = REASON_REPLACE_FAILED % error["file"]
		_log("overlay: %d files from %d mods (%s, %d ms)" % [(overlay["files"] as Dictionary).size(), entries.size(),
			"cache" if bool(overlay["hit"]) else "built", Time.get_ticks_msec() - began])  # NO_TRANSLATE
	# The patches, in mod order.
	began = Time.get_ticks_msec()
	var patches: Array = []
	var shas := {}
	for row: Dictionary in _rows:
		if bool(row["mounted"]) and bool(row["has_patches"]):
			patches.append_array(_mod_patches(row))
			shas[row["id"]] = row["sha"]
	if patches.is_empty():
		return
	var off := _patches_off(shas)
	var patch_key := "%d|%s|%s|%s|%s" % [HoodModPatcher.FORMAT, _game_stamp(), overlay_key, JSON.stringify(patches), JSON.stringify(off)]
	var seen := {}
	for patch: Dictionary in patches:
		var script := HoodModPatcher.script_path(patch.get("script"))
		if script != "" and not seen.has(script):
			seen[script] = true
			patch_key += "|%s:%d" % [script, FileAccess.get_modified_time(script)]
	var built := HoodModPatcher.build_patches(patches, off, cache, patch_key.sha256_text())
	# A script the engine already holds keeps running as it was loaded.
	var late: PackedStringArray = []
	for script: String in built["scripts"]:
		if ResourceLoader.has_cached(script):
			late.append(script)
	_use_pack(String(built["pack"]), bool(built["ok"]), "patches")  # NO_TRANSLATE
	for script: String in built["mods"]:
		_patched[script] = built["mods"][script]
	for script: String in late:
		_log("%s was loaded before its patches: they take no effect this start" % script)  # NO_TRANSLATE
		for id: String in (built["mods"] as Dictionary).get(script, []):
			var row := _row(id)
			if not row.is_empty() and String(row["patch_error"]) == "":
				row["patch_error"] = REASON_PATCH_LATE % script
	for failed: Dictionary in built["failed"]:
		var row := _row(String(failed["mod"]))
		_log("%s: patch on %s%s: %s (%s)" % [failed["mod"], failed["script"], " (optional)" if bool(failed["optional"]) else "",
			failed["error"], failed["desc"]])  # NO_TRANSLATE
		if row.is_empty() or bool(failed["optional"]) or String(row["patch_error"]) != "":
			continue
		row["patch_error"] = (REASON_PATCH_BROKE % failed["script"]) if String(failed["error"]) == HoodModPatcher.ERROR_OFF \
			else (REASON_PATCH_FAILED % [failed["script"], failed["error"]])
	_log("patches: %d applied to %d scripts, %d failed (%s, %d ms)" % [(built["applied"] as Array).size(),
		(built["scripts"] as Array).size(), (built["failed"] as Array).size(), "cache" if bool(built["hit"]) else "built",
		Time.get_ticks_msec() - began])  # NO_TRANSLATE


## A Godot Mod Loader mod's own pictures, sounds, fonts and models, as overlay
## files at the res://mods-unpacked/<Namespace-Name>/ paths its scripts load
## them from: a bare file there has no `.import`, so load() would find
## nothing. The overlay turns each into the resource the engine would have
## imported, as it does replacement files ([method HoodModPatcher.build_overlay]).
## A file that came with its own `.import` is left as it is.
func _gml_media(row: Dictionary) -> Array:
	var out: Array = []
	var files: PackedStringArray = row["files"]
	var root := "%s/%s/" % [HoodGml.UNPACKED, row["gml_raw"]]
	for rel: String in files:
		var ext := rel.get_extension().to_lower()
		if files.has(rel + ".import") or not (HoodModPatcher.TEXTURES.has(ext) or HoodModPatcher.SOUNDS.has(ext)
				or HoodModPatcher.FONTS.has(ext) or HoodModPatcher.MODELS.has(ext)):
			continue
		var at := String(row["path"]).path_join(rel)
		out.append({"dest": root + rel, "path": at, "read": func() -> PackedByteArray: return FileAccess.get_file_as_bytes(at)})
	return out


## Mounts a cache pack over the game (replace_files on) and keeps it from the
## cache clean-up.
func _use_pack(pack: String, ok: bool, what: String) -> void:
	if pack == "":
		if not ok:
			_log("the %s pack could not be written" % what)  # NO_TRANSLATE
		return
	_cache_in_use[pack.get_file()] = true
	_cache_in_use[pack.get_file().get_basename() + ".json"] = true
	if not ProjectSettings.load_resource_pack(pack, true):
		_log("the %s pack could not be mounted: %s" % [what, pack])  # NO_TRANSLATE


## One mod's patches as rows for [method HoodModPatcher.build_patches]: the
## list in its mod.json, or in the `.json` file mod.json names; `prepend_file`
## / `append_file` are read from the mod into `prepend` / `append`.
func _mod_patches(row: Dictionary) -> Array:
	var id := String(row["id"])
	var raw: Variant = row["patches"]
	if raw is String:
		var json := JSON.new()
		raw = json.data if json.parse(_mod_text(row, String(raw))) == OK else null
		if not raw is Array or (raw as Array).size() > HoodMods.MAX_PATCHES:
			row["patch_error"] = REASON_PATCH_FILE % row["patches"]
			_log("%s: %s" % [id, row["patch_error"]])  # NO_TRANSLATE
			return []
	var out: Array = []
	for value: Variant in raw:
		if not value is Dictionary:
			continue
		var patch: Dictionary = (value as Dictionary).duplicate()
		patch["mod"] = id
		for pair: Array in [["prepend_file", "prepend"], ["append_file", "append"]]:
			if patch.get(pair[0]) is String:
				patch[pair[1]] = _mod_text(row, String(patch[pair[0]]))
		out.append(patch)
	return out


## The text of one of the mod's own files (mounted at its folder), "" when it
## is not there or the path leaves the mod.
func _mod_text(row: Dictionary, rel: String) -> String:
	var clean := HoodMods.safe_rel(rel)
	if clean == "" or String(row["folder"]) == "":
		return ""
	return _read_text(String(row["folder"]).path_join(clean), SCAN_TEXT_MAX)


## The game scripts whose patches are off (script -> "id@sha,..." of the mods
## that patched them when they failed to compile). An entry is dropped, and
## the patches tried again, once one of those mods has changed or is gone.
func _patches_off(shas: Dictionary) -> Dictionary:
	var off := {}
	var kept: Variant = _cfg.get_value("patches", "off", {})
	if not kept is Dictionary:
		return off
	for script: Variant in (kept as Dictionary).keys():
		var same := true
		for part: String in String((kept as Dictionary)[script]).split(",", false):
			same = same and String(shas.get(part.get_slice("@", 0), "")) == part.get_slice("@", 1)
		if same:
			off[String(script)] = true
		else:
			(kept as Dictionary).erase(script)
	_cfg.set_value("patches", "off", kept)
	return off


## After the start: every patched script has to load and compile. One that
## does not gets its patches turned off for the next start; the mods that
## patched it say so on their cards, and the log has the detail.
func _verify_patches() -> void:
	var broken: PackedStringArray = []
	for script: String in _patched:
		var loaded := load(script) as Script
		if loaded != null and (loaded.can_instantiate() or (loaded.has_method(&"is_abstract") and bool(loaded.call(&"is_abstract")))):
			continue
		broken.append(script)
		var stamps: PackedStringArray = []
		for id: String in _patched[script]:
			var row := _row(id)
			if row.is_empty():
				continue
			stamps.append("%s@%s" % [id, row["sha"]])
			row["patch_error"] = REASON_PATCH_BROKE % script
		var kept: Variant = _cfg.get_value("patches", "off", {})
		var off: Dictionary = kept if kept is Dictionary else {}
		off[script] = ",".join(stamps)
		_cfg.set_value("patches", "off", off)
		_log("PATCHED SCRIPT DID NOT COMPILE: %s (patched by %s). Its patches are off from the next start." % [script, ", ".join(_patched[script])])  # NO_TRANSLATE
	if not broken.is_empty():
		_cfg.save(cfg_path)
	elif not _patched.is_empty():
		_log("verified %d patched scripts" % _patched.size())  # NO_TRANSLATE


## The game scripts this start patched: script path -> the mods' ids.
func patched_scripts() -> Dictionary:
	return _patched.duplicate(true)


# --------------------------------------------------------------------------
# Entries
# --------------------------------------------------------------------------

## What mods get as `hood`: the modding API node, or this node without one.
func hood() -> Node:
	return api if api != null and is_instance_valid(api) else self


## Instantiates the entry script under this node and calls its _mod_init.
## A broken script is reported and skipped; the rest carry on.
func _init_entry(row: Dictionary) -> void:
	var id := String(row["id"])
	var entry := String(row["entry"])
	row["loaded"] = true
	if String(row["type"]) == "classic":
		_start_classic(row)
		return
	if String(row["type"]) == "gml":
		var made := row.get("gml_node") as Node
		if made == null or not is_instance_valid(made) or String(row["error"]) != "":
			return
		add_child(made)
		row["node"] = made
		_log("%s %s started (Godot Mod Loader mod)" % [id, row["version"]])  # NO_TRANSLATE
		return
	if api != null:
		for feature: String in row["requires_features"]:
			if not api.has_method(&"has_feature") or not bool(api.call(&"has_feature", feature)):
				row["error"] = REASON_FEATURE % feature
				_log("%s: %s" % [id, row["error"]])  # NO_TRANSLATE
				return
		# lang/<locale>.json, before the entry asks for a text.
		if api.has_method(&"load_translations"):
			api.call(&"load_translations", String(row["folder"]), id)
	elif not (row["requires_features"] as Array).is_empty():
		row["error"] = REASON_FEATURE % (row["requires_features"] as Array)[0]
		_log("%s: %s" % [id, row["error"]])  # NO_TRANSLATE
		return
	if entry == "":
		return
	var path := String(row["folder"]).path_join(entry)
	if not HoodMods.inside(String(row["folder"]), entry) or not FileAccess.file_exists(path):
		row["error"] = REASON_ENTRY_MISSING % entry
		_log("%s: %s" % [id, row["error"]])  # NO_TRANSLATE
		return
	var script := load(path) as GDScript
	if script == null or not script.can_instantiate():
		row["error"] = REASON_SCRIPT % entry
		_log("%s: %s" % [id, row["error"]])  # NO_TRANSLATE
		return
	if not ClassDB.is_parent_class(script.get_instance_base_type(), &"Node"):
		row["error"] = REASON_NOT_NODE % entry
		_log("%s: %s" % [id, row["error"]])  # NO_TRANSLATE
		return
	var node := script.new() as Node
	node.name = "Entry_" + id
	add_child(node)
	row["node"] = node
	# What the entry puts straight into the tree is the mod's: freed when it
	# is turned off while the game runs.
	var before := _top_nodes()
	var began := Time.get_ticks_msec()
	if node.has_method(&"_mod_init"):
		node.call(&"_mod_init", hood(), mod_info(row))
	var took := Time.get_ticks_msec() - began
	var owned: Array = []
	for other: Node in _top_nodes().values():
		if not before.has(other.get_instance_id()) and other != node:
			owned.append(other)
	row["owned"] = owned
	row["has_settings"] = node.has_method(&"_mod_settings")
	if took > SLOW_INIT_MSEC:
		row["slow"] = true
		_log("%s: _mod_init took %d ms" % [id, took])  # NO_TRANSLATE
	_log("%s %s started" % [id, row["version"]])  # NO_TRANSLATE


## The children of the root and of this node (instance id -> node): where a
## mod's _mod_init puts what it makes (what it adds through the API, the API
## takes back itself).
func _top_nodes() -> Dictionary:
	var out := {}
	var parents: Array[Node] = [self]
	if is_inside_tree():
		parents.append(get_tree().root)
	for parent: Node in parents:
		for child: Node in parent.get_children():
			out[child.get_instance_id()] = child
	return out


## The nodes under the root and this loader that run a script from the mod's
## own folder and are not yet freed (a game autoload never counts).
func _mod_top_nodes(row: Dictionary) -> Array[Node]:
	var out: Array[Node] = []
	var folder := String(row.get("folder", ""))
	if folder == "":
		return out
	for other: Node in _top_nodes().values():
		var script := other.get_script() as Script
		if script == null or other.is_queued_for_deletion() or not script.resource_path.begins_with(folder + "/"):
			continue
		if other.get_parent() != self and ProjectSettings.has_setting("autoload/" + String(other.name)):
			continue
		out.append(other)
	return out


## What a mod's _mod_init gets: its manifest plus where its files are.
func mod_info(row: Dictionary) -> Dictionary:
	var info := {}
	for key: String in HoodMods.blank_manifest(""):
		info[key] = row[key]
	info["permissions"] = (row["permissions"] as Array).duplicate()
	info["tags"] = (row["tags"] as Array).duplicate()
	info["dependencies"] = (row["dependencies"] as Array).duplicate()
	info["requires_features"] = (row["requires_features"] as Array).duplicate()
	info["patches"] = (row["patches"] as Array).duplicate(true) if row["patches"] is Array else row["patches"]
	# `_dir` / `_source`: the community loader's names for the same two.
	info["_dir"] = row["folder"]
	info["_source"] = row["path"]
	info["folder"] = row["folder"]
	info["dir"] = row["folder"]
	info["path"] = row["folder"]
	info["source_path"] = row["path"]
	info["mod_api_game"] = MOD_API
	return info


# --------------------------------------------------------------------------
# Public API (the Mods window, Net, saves)
# --------------------------------------------------------------------------

## Every mod found, in load order: copies of the rows ({id, name, version,
## author, description, kind, workshop_id, source, path, enabled, mounted,
## loaded, error, note, runs_code, slow, duplicate, has_settings, ...}).
func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Dictionary in _rows:
		out.append(_public(row))
	return out


## One mod's row (a copy; empty when unknown). Duplicates never answer.
func mod(id: String) -> Dictionary:
	var row := _row(id)
	if row.is_empty():
		return {}
	return _public(row)


## A row as other code gets it: a copy without the node and the file lists.
func _public(row: Dictionary) -> Dictionary:
	var copy := row.duplicate()
	for key: String in ["node", "files", "replace_files", "patches", "classic_nodes", "gml_node", "owned"]:
		copy.erase(key)
	copy["guard"] = (row["guard"] as Dictionary).duplicate(true)
	copy["classic"] = (row["classic"] as Dictionary).duplicate(true)
	copy["running"] = bool(row["mounted"]) and bool(row["loaded"]) and not bool(row["stopped"])
	copy["restart_reason"] = pending_reason(row)
	copy["needs_consent"] = needs_consent(String(row["id"])) if not bool(row["duplicate"]) else false
	return copy


func _row(id: String) -> Dictionary:
	for row: Dictionary in _rows:
		if String(row["id"]) == id and not bool(row["duplicate"]):
			return row
	return {}


## The gameplay mods running in this process.
func enabled_gameplay_mods() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Dictionary in _rows:
		if bool(row["mounted"]) and not bool(row["stopped"]) and String(row["kind"]) == HoodMods.KIND_GAMEPLAY:
			var copy := _public(row)
			copy["version"] = row["loaded_version"]
			out.append(copy)
	return out


## "id@version" of the running gameplay mods, sorted by id ("" = none).
## Client-only mods never count.
func fingerprint() -> String:
	if _fake_fingerprint != "":
		return _fake_fingerprint
	return HoodMods.fingerprint_of(enabled_gameplay_mods())


## Workshop ids in [method fingerprint] order (0 = not on the Workshop).
func workshop_ids() -> String:
	if _fake_fingerprint != "":
		return ""
	return HoodMods.workshop_ids_of(enabled_gameplay_mods())


## The switches or the order differ from what this start loaded.
func needs_restart() -> bool:
	var wanted: PackedStringArray = []
	for row: Dictionary in _rows:
		if bool(row["enabled"]):
			wanted.append(row["id"])
		if bool(row["mounted"]) and not bool(row["stopped"]) and String(row["loaded_version"]) != String(row["version"]):
			return true
	return wanted != _boot_enabled


## This mod needs the player's say-so and does not have it for the files it
## holds now: it runs code (scripts, patches, replaced scripts or scenes) or
## Mod Guard stopped something in it. The answer is kept with the SHA-256 of
## all its files, so any change asks again.
func needs_consent(id: String) -> bool:
	var row := _row(id)
	if row.is_empty():
		return false
	if not bool(row["runs_code"]) and String((row["guard"] as Dictionary)["verdict"]) != HoodModGuard.VERDICT_ASK:
		return false
	return String(row["sha"]) == "" or String(_cfg.get_value("consent", id, "")) != String(row["sha"])


## The player read what Mod Guard found and said yes, for these exact files.
func grant_consent(id: String) -> void:
	var row := _row(id)
	if row.is_empty() or String((row["guard"] as Dictionary)["verdict"]) == HoodModGuard.VERDICT_BLOCKED:
		return
	_cfg.set_value("consent", id, String(row["sha"]))
	_cfg.save(cfg_path)
	if String(row["note"]) == NOTE_CONSENT:
		row["note"] = ""
	_log("%s %s allowed by the player (%s)" % [id, row["version"], ", ".join((row["guard"] as Dictionary)["perms"])])  # NO_TRANSLATE


## Turns a mod on or off for the next start. False when it can't be: an
## unknown, refused or duplicate mod, or a code mod not confirmed yet
## ([method needs_consent]; code mods never turn on by themselves).
func set_enabled(id: String, on: bool) -> bool:
	var row := _row(id)
	if row.is_empty():
		return false
	if on and ((String(row["error"]) != "" and not bool(row["mounted"])) or needs_consent(id)):
		return false
	row["enabled"] = on
	_cfg.set_value("mods", id, on)
	_save_order()
	if not on and String(row["type"]) == "classic" and not bool(row["mounted"]):
		# Not running: the files it placed before go right away.
		_sync_placed()
	mods_changed.emit()
	return true


## The mod runs in this process now (turned off while the game runs: no).
static func _running(row: Dictionary) -> bool:
	return bool(row["mounted"]) and not bool(row["stopped"])


## A co-op session is open: hosting one (not SOLO) or joined to one. Other
## players' games check this one's gameplay mods when they join, so those
## can't change under them.
func in_session() -> bool:
	if session_override >= 0:
		return session_override >= 1
	if not is_inside_tree():
		return false
	# The loader is the first autoload: the net manager is reached by path.
	var net := get_node_or_null(^"/root/Net")
	if net != null and net.has_method(&"is_hosted_session"):
		return bool(net.call(&"is_hosted_session"))
	var peer := multiplayer.multiplayer_peer
	return peer != null and not peer is OfflineMultiplayerPeer


## Why a gameplay mod can't switch while the game runs because of the co-op
## session ("" = it can): never on a client (the host checked its mods when it
## joined); on the host only while nobody else is in or joining the session
## ([code]NetManager.host_alone[/code]): a player who joins afterwards is
## checked against the new set ([method _advertise]).
## [member session_override]: 1 a session that locks them, 0 none, 2 hosting
## alone.
func _session_lock() -> String:
	if session_override >= 0:
		return RESTART_SESSION if session_override == 1 else ""
	if not in_session():
		return ""
	var net := get_node_or_null(^"/root/Net")
	if net != null and net.has_method(&"host_alone") and bool(net.call(&"is_server")):
		return "" if bool(net.call(&"host_alone")) else RESTART_PLAYERS
	return RESTART_SESSION


## The gameplay mods this game runs changed while it hosts: the lobby's
## advert follows ([code]NetManager.refresh_mods_advert[/code]).
func _advertise() -> void:
	var net := get_node_or_null(^"/root/Net") if is_inside_tree() else null
	if net != null and net.has_method(&"refresh_mods_advert"):
		net.call(&"refresh_mods_advert")


## Why switching the mod [param id] [param on] / off only applies after a
## restart ("" = it can happen right now, [method switch]).
func restart_reason(id: String, on: bool) -> String:
	var row := _row(id)
	return _reason_for(row, on) if not row.is_empty() else ""


func _reason_for(row: Dictionary, on: bool) -> String:
	var type := String(row["type"])
	if on == _running(row):
		# Nothing to change, unless its files changed under it.
		return RESTART_UPDATED if on and String(row["loaded_version"]) != String(row["version"]) else ""
	if not on and not bool(row["mounted"]):
		return ""
	if safe_mode != "":
		return RESTART_SAFE
	if bool(row["has_patches"]):
		return RESTART_PATCHES
	if type == "classic":
		return RESTART_CLASSIC
	if type == "gml":
		return RESTART_GML
	if type == "replace" or not (row["replace_files"] as Array).is_empty():
		return RESTART_REPLACES
	if String(row["kind"]) == HoodMods.KIND_GAMEPLAY and _session_lock() != "":
		return _session_lock()
	if on and bool(row["mounted"]) and String(row["loaded_version"]) != String(row["version"]):
		# Its old files are what is mounted: the new ones need a start.
		return RESTART_UPDATED
	if on:
		for dep: String in row["dependencies"]:
			var needed := _row(dep)
			if needed.is_empty() or not _running(needed):
				return RESTART_DEP % (String(needed.get("name", dep)) if not needed.is_empty() else dep)
		return ""
	if bool(row["sticky"]):
		return RESTART_STICKY
	for other: Dictionary in _rows:
		if _running(other) and String(other["id"]) != String(row["id"]) and (other["dependencies"] as Array).has(row["id"]):
			return RESTART_NEEDED_BY % other["name"]
	if api != null and is_instance_valid(api) and not api.has_method(&"forget_mod"):
		return RESTART_NO_UNDO
	return ""


## What the mod's card says while its switch waits for a restart ("" = none).
func pending_reason(row: Dictionary) -> String:
	if String(row["id"]) == "" or bool(row["duplicate"]):
		return ""
	return _reason_for(row, bool(row["enabled"]))


## Turns a mod on or off, right now when it can be ([method restart_reason]
## is ""), else for the next start. Returns {ok, live, reason}: `ok` false
## when the switch can't move at all ([method set_enabled]), `live` it took
## effect now, `reason` why it waits for a restart (or why it failed to start).
func switch(id: String, on: bool) -> Dictionary:
	var out := {"ok": false, "live": false, "reason": ""}
	var row := _row(id)
	if row.is_empty():
		return out
	var why := _reason_for(row, on)
	var change := on != _running(row)
	if not set_enabled(id, on):
		return out
	out["ok"] = true
	if why != "":
		out["reason"] = why
		return out
	# Before the mods started (the boot itself), the start picks it up.
	if not change or not _started:
		return out
	out["live"] = _live_on(row) if on else _live_off(row)
	if not bool(out["live"]):
		out["reason"] = String(row["error"]) if String(row["error"]) != "" else String(row["note"])
	elif String(row["kind"]) == HoodMods.KIND_GAMEPLAY:
		_advertise()
	mods_changed.emit()
	return out


## Starts a mod while the game runs: mounts it if this start has not yet,
## then its entry's _mod_init, as at a start.
func _live_on(row: Dictionary) -> bool:
	var id := String(row["id"])
	var running: PackedStringArray = []
	for other: Dictionary in _rows:
		if _running(other):
			running.append(other["id"])
	running.append(id)
	# A crash in its _mod_init: the next start runs without mods, this one off.
	_write_sentinel(running)
	if not bool(row["mounted"]) and not _mount(row):
		_clear_sentinel()
		row["enabled"] = false
		_cfg.set_value("mods", id, false)
		_cfg.save(cfg_path)
		return false
	row["stopped"] = false
	row["loaded"] = false
	_init_entry(row)
	get_tree().create_timer(SENTINEL_SECONDS, true, false, true).timeout.connect(_clear_sentinel)
	if String(row["error"]) != "":
		return false
	row["live"] = true
	# This start now runs it, where the order puts it.
	var at := 0
	for other: Dictionary in _rows:
		if String(other["id"]) == id:
			break
		if _boot_enabled.has(String(other["id"])):
			at = _boot_enabled.find(String(other["id"])) + 1
	if not _boot_enabled.has(id):
		_boot_enabled.insert(at, id)
	_log("%s %s turned on while the game runs" % [id, row["version"]])  # NO_TRANSLATE
	return true


## Stops a running mod while the game runs: its entry's _mod_disable and
## _mod_unload, then what it added through the API is taken back
## (forget_mod) and its entry and the nodes its _mod_init put in the tree are
## freed. Its files stay mounted until the restart (nothing uses them).
func _live_off(row: Dictionary) -> bool:
	var id := String(row["id"])
	var node := row.get("node") as Node
	if node != null and is_instance_valid(node):
		for method: StringName in [&"_mod_disable", &"_mod_unload"]:
			if node.has_method(method):
				if node.get_method_argument_count(method) > 0:
					node.call(method, hood())
				else:
					node.call(method)
	if api != null and is_instance_valid(api) and api.has_method(&"forget_mod"):
		api.call(&"forget_mod", id)
	var freed := 0
	for other: Variant in row["owned"]:
		if is_instance_valid(other) and not (other as Node).is_queued_for_deletion():
			(other as Node).queue_free()
			freed += 1
	# What it added later (call_deferred, its nodes' _ready): the top nodes
	# that run one of its own scripts. Never a game autoload.
	for other: Node in _mod_top_nodes(row):
		if other != node:
			other.queue_free()
			freed += 1
	if node != null and is_instance_valid(node):
		node.queue_free()
	row["node"] = null
	row["owned"] = []
	row["loaded"] = false
	row["stopped"] = true
	row["live"] = false
	row["has_settings"] = false
	var at := _boot_enabled.find(id)
	if at >= 0:
		_boot_enabled.remove_at(at)
	_log("%s turned off while the game runs: entry and %d nodes freed, API additions taken back" % [id, freed])  # NO_TRANSLATE
	return true


## A Workshop item changed (subscribed, downloaded, updated). It is looked at
## again by [method flush_queue] (the Mods window opening, the title screen),
## never with a full scan in the middle of the world.
func queue_item(workshop_id: int) -> void:
	if workshop_id > 0:
		_queued[workshop_id] = true


## The Workshop items waiting for [method flush_queue].
func queued_items() -> Array:
	return _queued.keys()


## Looks again at the queued Workshop items only. Returns how many there were.
func flush_queue() -> int:
	if _queued.is_empty():
		return 0
	var ids := _queued.keys()
	_queued.clear()
	_rescan_items(ids)
	return ids.size()


## [method refresh] for a few Workshop items: every other mod keeps its row as
## it is. A running mod that was updated keeps running until the restart.
func _rescan_items(ids: Array) -> void:
	_scan_began = Time.get_ticks_msec()
	scan_cut = false
	var want := {}
	for ws: Variant in ids:
		want[int(ws)] = true
	var found: Array[Dictionary] = []
	for row: Dictionary in _rows:
		if String(row["source"]) == SOURCE_WORKSHOP and want.has(int(row["workshop_id"])):
			continue
		if bool(row["duplicate"]):
			row["duplicate"] = false
			if String(row["error"]) == REASON_DUPLICATE:
				row["error"] = ""
		found.append(row)
	if workshop != null and workshop.available():
		for item: Dictionary in workshop.installed_items():
			if want.has(int(item.get("id", 0))):
				_collect(String(item.get("folder", "")), SOURCE_WORKSHOP, int(item.get("id", 0)), true, found)
	_adopt(found)
	_save_scan_cache()
	_log("Workshop items looked at again: %s" % ", ".join(PackedStringArray(ids.map(func(v: Variant) -> String: return str(v)))))  # NO_TRANSLATE
	mods_changed.emit()


## Moves a mod up (-1) or down (+1) in the load order.
func move(id: String, delta: int) -> bool:
	var at := -1
	for i in _rows.size():
		if String(_rows[i]["id"]) == id and not bool(_rows[i]["duplicate"]):
			at = i
	var to := at + signi(delta)
	if at < 0 or to < 0 or to >= _rows.size() or bool(_rows[to]["duplicate"]):
		return false
	var row := _rows[at]
	_rows[at] = _rows[to]
	_rows[to] = row
	# The player's order still keeps every mod after the ones it needs.
	_rows = _with_dependencies(_rows)
	_save_order(true)
	mods_changed.emit()
	return true


## Saves the order. [param moved]: the player moved a mod, so from now on
## their order wins over the mods' `priority`.
func _save_order(moved: bool = false) -> void:
	var ids: Array = []
	for row: Dictionary in _rows:
		if not bool(row["duplicate"]) and String(row["id"]) != "":
			ids.append(row["id"])
	if moved:
		_cfg.set_value("order", "manual", true)
	elif not _cfg.has_section_key("order", "manual"):
		# A list saved before `priority` existed was the player's order.
		_cfg.set_value("order", "manual", _cfg.has_section_key("order", "ids"))
	_cfg.set_value("order", "ids", ids)
	_cfg.save(cfg_path)


## Fills [param box] with a running mod's own settings. False when it has none.
func open_settings(id: String, box: VBoxContainer) -> bool:
	var row := _row(id)
	var node := row.get("node") as Node
	if node == null or not is_instance_valid(node) or not node.has_method(&"_mod_settings"):
		return false
	node.call(&"_mod_settings", box, hood())
	return true


## Unsubscribes a Workshop mod: off now, gone after the restart (Steam
## removes its files; the game never deletes them itself).
func unsubscribe(id: String) -> bool:
	var row := _row(id)
	if row.is_empty() or String(row["source"]) != SOURCE_WORKSHOP or workshop == null:
		return false
	if not workshop.unsubscribe(int(row["workshop_id"])):
		return false
	row["removing"] = true
	set_enabled(id, false)
	return true


## A mod's name or description in the player's language, when the modding API
## has one for it (its lang/<locale>.json); the text itself otherwise.
func translate_mod(id: String, text: String) -> String:
	if api == null or not is_instance_valid(api) or not api.has_method(&"translate_mod") or text == "":
		return text
	var out: Variant = api.call(&"translate_mod", id, text)
	return HoodMods.plain_text(String(out)) if out is String and String(out) != "" else text


## The lines of [constant LOG_PATH] from this start.
func log_lines() -> PackedStringArray:
	return _log_lines


## One line in the mods log from a mod, the modding API or the Godot Mod
## Loader layer (one line, at most 400 characters).
func log_mod(text: String) -> void:
	_log(text.replace("\r", " ").replace("\n", " ").substr(0, 400))


func _log(text: String) -> void:
	_log_lines.append(text)
	print("[Mods] ", text)
	var f := FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(_log_lines) + "\n")


static func _game_version() -> String:
	return String(ProjectSettings.get_setting("application/config/version", ""))

