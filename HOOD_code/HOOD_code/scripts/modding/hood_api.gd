class_name HoodApi
extends Node

## `hood`: what every mod's [code]_mod_init(hood, mod)[/code] and
## [code]_mod_settings(box, hood)[/code] get. The names and behaviour match the
## community HOOD Mod Loader's API, so mods written for it run unchanged; the
## game systems it reaches are extended natively (registries and hooks in
## [PhoneWindow], [QuestCatalog] / [Story], [CarDealerCatalog], [JobsCatalog],
## [WorldRuntime], [Player], [MainMenu], [ItemDB], [Net]), never text-patched.
##
##   hood.items     items (ItemData) and recipes: derive, create, give, ...
##   hood.vehicles  car variants ("*1.5" multipliers), the car dealer, spawns
##   hood.phone     phone apps: add, override, remove, edit built pages
##   hood.quests    quests, custom objective conditions, flags (saved)
##   hood.jobs      phone job templates
##   hood.world     map additions (blocks, scenes), world-ready callbacks
##   hood.ui        any game UI node or window, main menu rows, mod windows, HUD, toasts
##   hood.assets    .glb / .gltf / .fbx / .png / .ogg / .wav / .mp3 / .pcm at run time
##   hood.weapons   guns with their own first-person model and clips
##   hood.net       messages between players' copies of a mod, host-shared values
##   hood.t(text)   text in the player's language (the mod's lang/<locale>.json)
##
## The mod loader ([code]HoodModLoader[/code]) makes one of these at boot and
## keeps it as its child named [code]Hood[/code]. Every call is documented in
## [code]docs/modding/API.md[/code].
##
## Co-op: things a mod adds are registered on every peer that runs the mod
## (gameplay mods run everywhere in a session: the lobby checks it). Actions
## only the host may take (spawning, giving, completing objectives) do nothing
## on a client.

const VERSION := "1.0.0"
const ItemsApi := preload("res://scripts/modding/api/items.gd")
const VehiclesApi := preload("res://scripts/modding/api/vehicles.gd")
const PhoneApi := preload("res://scripts/modding/api/phone.gd")
const QuestsApi := preload("res://scripts/modding/api/quests.gd")
const JobsApi := preload("res://scripts/modding/api/jobs.gd")
const WorldApi := preload("res://scripts/modding/api/world.gd")
const UiApi := preload("res://scripts/modding/api/ui.gd")
const AssetsApi := preload("res://scripts/modding/api/assets.gd")
const WeaponsApi := preload("res://scripts/modding/api/weapons.gd")
const NetApi := preload("res://scripts/modding/api/net.gd")

## What [method has_feature] answers true for: every feature the community
## loader's own game patches provide that the game now has natively, plus the
## API areas themselves. Their other features (splash, settings_fps,
## far_detail, fast_fade, fast_join, dedicated_server, ped_spawn,
## traffic_unstick, traffic_hold, traffic_view, printer_net, pot_net,
## pump_net, sprinkler_fx, idle_throttle, no_steam) are that loader's own
## extras, not mod support: false here.
const FEATURES: PackedStringArray = ["phone", "phone_glyph", "quests", "conditions", "vehicles", "jobs",
	"world", "guns", "items", "ui", "assets", "weapons", "net", "translations", "menu_buttons", "hud"]
## A mod's lang file: at most this big, this many lines.
const LANG_MAX_BYTES := 1024 * 1024
const LANG_MAX_LINES := 20000

## The world of a play session is up (every peer that runs the mod).
signal world_ready(world: Node)
## The local player's body is in the world.
signal player_ready(player: Node)

var items: ItemsApi
var vehicles: VehiclesApi
var phone: PhoneApi
var quests: QuestsApi
var jobs: JobsApi
var world: WorldApi
var ui: UiApi
var assets: AssetsApi
var weapons: WeaponsApi
var net: NetApi

## locale -> {English text: translation}, every mod's lang files together.
var _tables: Dictionary = {}
## mod id -> locale -> {English text: translation}.
var _mod_tables: Dictionary = {}
## mod id -> the Translation objects its lang files added (taken back by [method forget_mod]).
var _lang_objects: Dictionary = {}
## Resources [method replace_resource] took a path for (kept alive).
var _keep: Array[Resource] = []
var _wired := false
## Mods started without the loader's rows (tools, tests): [method note_running].
var _also_running: Dictionary = {}

## The community loader's mods reach it as [code]hood.loader[/code]; here
## the same calls (is_mod_loaded, log_info, log_error, has_feature,
## get_autoload, extend_script, tr_text, game_source) are on this object.
var loader: Node:
	get:
		return self


func _init() -> void:
	name = "Hood"
	process_mode = Node.PROCESS_MODE_ALWAYS
	items = ItemsApi.new(self)
	vehicles = VehiclesApi.new(self)
	phone = PhoneApi.new(self)
	quests = QuestsApi.new(self)
	jobs = JobsApi.new(self)
	world = WorldApi.new(self)
	ui = UiApi.new(self)
	assets = AssetsApi.new(self)
	weapons = WeaponsApi.new(self)
	net = NetApi.new(self)


func _ready() -> void:
	# Made before the other autoloads exist (the loader is the first one):
	# the hooks into them go in once they are all up.
	if get_node_or_null(^"/root/UIManager") != null:
		_wire()
	else:
		_wire.call_deferred()


## Quitting: the game's registries are static and may hold mods' lambdas;
## they are emptied while every script is still alive (a lambda outliving
## its script crashes the engine's shutdown).
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		Story.custom_conditions.clear()
		PhoneWindow.mod_apps.clear()
		PhoneWindow.app_overrides.clear()
		PhoneWindow.built_hooks.clear()
		MainMenu.mod_rows.clear()
		Player.ready_hooks.clear()
		WorldRuntime.ready_hooks.clear()


## Connects the game hooks (once every autoload is in the tree).
func _wire() -> void:
	if _wired or not is_inside_tree():
		return
	_wired = true
	world.attach()
	ui.attach(get_tree())
	net.attach()
	UIManager.local_player_changed.connect(func(p: Node) -> void:
		if p != null:
			player_ready.emit(p))


# --------------------------------------------------------------------------
# What the loader calls
# --------------------------------------------------------------------------

## Is [param feature] there? `requires_features` in a mod.json is checked
## with this ([constant FEATURES]).
func has_feature(feature: String) -> bool:
	return FEATURES.has(feature)


## A line in the mods log (`user://mods_log.txt`), tagged with the mod.
func log_info(msg: Variant, mod_id: Variant = "") -> void:
	_log(str(msg), str(mod_id), false)


## An error line in the mods log, tagged with the mod.
func log_error(msg: Variant, mod_id: Variant = "") -> void:
	_log(str(msg), str(mod_id), true)


func _log(msg: String, mod_id: String, error: bool) -> void:
	var line := ("[%s] " % mod_id if mod_id != "" else "") + ("ERROR: " if error else "") + msg  # NO_TRANSLATE
	var mods := get_parent()
	if mods != null and mods.has_method(&"log_mod"):
		mods.call(&"log_mod", line)
	elif mods != null and mods.has_method(&"_log"):
		mods.call(&"_log", line)
	else:
		print("[Mods] ", line)


## Reads [param dir]/lang/<locale>.json ({"English text": "translation"}) of
## the mod [param mod_id] and hands it to the game's translations, so the
## mod's labels follow the language picked in SETTINGS. Returns how many
## languages it read. Keys starting with "_" are notes, empty values are
## skipped. JSON only (nothing in it can run).
func load_translations(dir: String, mod_id: String) -> int:
	var lang_dir := dir.path_join("lang")
	if not DirAccess.dir_exists_absolute(lang_dir):
		return 0
	var count := 0
	for file: String in DirAccess.get_files_at(lang_dir):
		if file.get_extension().to_lower() != "json":
			continue
		var locale := file.get_basename()
		if not _locale_name_ok(locale):
			log_error("lang/%s: not a language code" % file, mod_id)
			continue
		var f := FileAccess.open(lang_dir.path_join(file), FileAccess.READ)
		if f == null or f.get_length() > LANG_MAX_BYTES:
			log_error("lang/%s: unreadable or over 1 MB" % file, mod_id)
			continue
		var json := JSON.new()
		if json.parse(f.get_buffer(f.get_length()).get_string_from_utf8()) != OK or not json.data is Dictionary:
			log_error("lang/%s is not a JSON object" % file, mod_id)
			continue
		var data: Dictionary = json.data
		var t := Translation.new()
		t.locale = locale
		var table: Dictionary = _tables.get_or_add(locale, {})
		var own: Dictionary = (_mod_tables.get_or_add(mod_id, {}) as Dictionary).get_or_add(locale, {})
		var lines := 0
		for key: Variant in data:
			if lines >= LANG_MAX_LINES:
				break
			if not key is String or not data[key] is String or String(key).begins_with("_") or String(data[key]) == "":
				continue
			t.add_message(String(key), String(data[key]))
			table[String(key)] = String(data[key])
			own[String(key)] = String(data[key])
			lines += 1
		Loc.add_mod_translation(t)
		(_lang_objects.get_or_add(mod_id, []) as Array).append(t)
		count += 1
	if count > 0:
		log_info("%d language(s) loaded" % count, mod_id)
	return count


## [param text] (a mod's name or description, as its mod.json has it) in the
## player's language, from that mod's own lang files only (exact lines: the
## game never guesses at a mod's text). Unchanged when there is none.
func translate_mod(mod_id: String, text: String) -> String:
	var own: Dictionary = _mod_tables.get(mod_id, {})
	for locale: String in _locales():
		var table: Dictionary = own.get(locale, {})
		if table.has(text):
			return String(table[text])
	return text


## Text in the player's language: every mod's lang files first (exact), then
## the game's own translations. Use English as the key:
## [code]hood.t("Street SMG")[/code], [code]hood.t("%d racks") % n[/code].
func t(text: String) -> String:
	return tr_text(text)


## [method t]; [param game_fallback] false: mods' own lines only.
func tr_text(text: String, game_fallback: bool = true) -> String:
	for locale: String in _locales():
		var table: Dictionary = _tables.get(locale, {})
		if table.has(text):
			return String(table[text])
	if game_fallback:
		return String(TranslationServer.translate(text))
	return text


## The running locale, then its language alone ("pt_BR", "pt").
static func _locales() -> PackedStringArray:
	var locale := TranslationServer.get_locale()
	return PackedStringArray([locale, locale.get_slice("_", 0)])


## "de", "pt_BR", "zh_CN": two lowercase letters, optionally _ and two
## or more letters.
static func _locale_name_ok(locale: String) -> bool:
	return RegEx.create_from_string("^[a-z]{2,3}(_[A-Za-z]{2,4})?$").search(locale) != null


# --------------------------------------------------------------------------
# Helpers mods use
# --------------------------------------------------------------------------

## A game autoload by name: GameState, ItemDB, QuestLog, Net, UIManager, ...
func autoload(autoload_name: String) -> Node:
	return get_tree().root.get_node_or_null(NodePath(autoload_name)) if is_inside_tree() else null


## [method autoload] under the community loader's name.
func get_autoload(autoload_name: String) -> Node:
	return autoload(autoload_name)


## Is the mod [param mod_id] running in this game (its code started)?
func is_mod_loaded(mod_id: String) -> bool:
	if _also_running.has(mod_id):
		return true
	var mods := get_parent()
	if mods == null or not mods.has_method(&"mod"):
		return false
	var row: Dictionary = mods.call(&"mod", mod_id)
	return bool(row.get("loaded", false)) and String(row.get("error", "")) == ""


## Every running mod's id.
func loaded_mod_ids() -> Array:
	var out: Array = _also_running.keys()
	var mods := get_parent()
	if mods != null and mods.has_method(&"list"):
		for row: Dictionary in mods.call(&"list"):
			var id := String(row.get("id", ""))
			if not out.has(id) and bool(row.get("loaded", false)) and String(row.get("error", "")) == "":
				out.append(id)
	return out


## Takes back what [param mod_id] registered through this API (items,
## recipes, dealer cars, phone apps, quests, job templates, world additions,
## menu rows, HUD parts, net handlers and shared values). For tools and
## tests: the loader itself never unloads a running mod (that takes a restart).
func forget_mod(mod_id: String) -> void:
	items.forget_mod(mod_id)
	vehicles.forget_mod(mod_id)
	phone.forget_mod(mod_id)
	quests.forget_mod(mod_id)
	jobs.forget_mod(mod_id)
	world.forget_mod(mod_id)
	ui.forget_mod(mod_id)
	net.forget_mod(mod_id)
	_also_running.erase(mod_id)
	for t: Variant in _lang_objects.get(mod_id, []):
		Loc.remove_mod_translation(t as Translation)
	_lang_objects.erase(mod_id)
	if _mod_tables.erase(mod_id):
		_tables.clear()
		for other: Variant in _mod_tables:
			var own: Dictionary = _mod_tables[other]
			for locale: Variant in own:
				(_tables.get_or_add(locale, {}) as Dictionary).merge(own[locale] as Dictionary, true)


## For tools and tests that start a mod's entry script themselves: counts
## [param mod_id] as running ([method is_mod_loaded]).
func note_running(mod_id: String) -> void:
	_also_running[mod_id] = true


## The local player's body (null in menus).
func player() -> Node:
	return UIManager.local_player if UIManager != null else null


## Makes every later [code]load(res_path)[/code] return [param resource]
## (a texture, a sound, a scene); kept alive here.
func replace_resource(res_path: String, resource: Resource, mod_id: String = "") -> void:
	if resource == null or not res_path.begins_with("res://"):
		log_error("replace_resource: needs a resource and a res:// path", mod_id)
		return
	_keep.append(resource)
	resource.take_over_path(res_path)
	log_info("replaced " + res_path, mod_id)


## Godot Mod Loader style script extension: the script at
## [param child_script_path] extends a game script by its path and overrides
## some methods (call super() to keep the game's). Objects made after this use it.
func extend_script(child_script_path: String, mod_id: String = "") -> bool:
	var child := load(child_script_path) as Script
	var parent := child.get_base_script() if child != null else null
	if parent == null or parent.resource_path == "":
		log_error("extend_script: %s does not extend a game script by path" % child_script_path, mod_id)
		return false
	var parent_path := parent.resource_path
	_keep.append(child)
	child.take_over_path(parent_path)
	log_info("extended %s with %s" % [parent_path, child_script_path], mod_id)
	return true


## A game script's source text, to write patches against ("" when the build
## has none).
func game_source(script_path: String) -> String:
	if not script_path.begins_with("res://") or not script_path.ends_with(".gd"):
		return ""
	return FileAccess.get_file_as_string(script_path)
