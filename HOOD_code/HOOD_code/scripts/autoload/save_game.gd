extends Node

## Autoload: SaveGame
##
## The host owns the household files. Every tenant is stored under a stable
## account id, never the ENet peer id (those change every session).
##
## Account ids look like:
##   local:<uuid>   generated once per install, kept in settings.cfg
##   steam:<id64>   drop-in replacement once Steam sessions land
##
## Clients send their account id during the ready handshake. The host writes
## one JSON file per save slot covering household economy, spawned world props,
## and every tenant who has ever joined. Joiners never pick a slot.

signal household_wiped
## The host wrote the household (autosave or a manual save). Fires on every peer.
signal saved

const VERSION := 1
const SLOT_COUNT := 4
const SAVES_DIR := "user://saves"
const DEFAULT_PATH := "user://saves/household.json"
const LEGACY_PATH := "user://saves/household.json"
## Five minutes between autosaves. Leaving, quitting (the pause menu or the
## window's close button), the manual Save Game and joins still save at once.
const AUTOSAVE_SECONDS := 300.0
const ACCOUNT_LOCAL := "local"
const DEFAULT_WORLD := "res://scenes/world/brookhatten_world.tscn"
## The map saves were made on before they tagged their world: untagged
## household rows (jobs, weed deal) belong to it.
const LEGACY_WORLD := "res://scenes/world/neighborhood_world.tscn"
## Node meta: [parent, path from the world] ([method _scene_path]).
const SAVE_PATH_META := &"_save_path"
## A save is written to `<path>.tmp`, then renamed over the old file.
const TEMP_SUFFIX := ".tmp"
## A loose pickup row saved on purpose ([method _keeps_loose]). Thrown or
## dropped goods lying in the world are not saved, so a reload wipes them;
## rows without it (old saves) go through [method _kept_pickup_rows].
const KEEP_KEY := "keep"
## Background pass over the scene props ([method SavePropCache.step]): the
## first walk after a load gets this much main thread per frame, later
## re-check walks [constant PROP_SCRUB_USEC] every [constant PROP_SCRUB_SECONDS]
## (one walk takes about half a minute).
const PROP_SEED_USEC := 1000
## The autosave pre-pass over untracked scene props, per frame.
const PROP_PREPASS_USEC := 500
const PROP_SCRUB_USEC := 150
const PROP_SCRUB_SECONDS := 0.25
## Map printer racks this build no longer has (Kastel HQ's two live racks,
## taken out in 0.14.9), by the end of their saved scene path. An old save's
## printers on them join Zakaria's finished stock (they land on the HQ
## printer table) and their cash goes to the family bank
## ([method _settle_removed_rack]).
const REMOVED_RACKS: PackedStringArray = [
	"/Gameplay/MoneyPrinterRackLarge",
	"/Gameplay/MoneyPrinterRackMedium2",
]
const _MONTHS: PackedStringArray = [
	"Jan", "Feb", "Mar", "Apr", "May", "Jun",
	"Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
]

## Set false for smoke tests so they cannot clobber a real household.
var enabled: bool = true
var path: String = DEFAULT_PATH
## Active slot 1-4. 0 means no slot is selected (tests / joiners).
var slot_index: int = 0
## Display name written into the slot file. Empty until the host names one.
var slot_name: String = ""
## Scene the session plays in. Props and positions from other worlds are kept
## under "worlds" / "world_poses" so a test map never overwrites the main one.
var world_scene: String = DEFAULT_WORLD

var _snapshot: Dictionary = {}
var _autosave_acc := 0.0
## Scene-prop save states kept between autosaves (see [SavePropCache]).
var _props := SavePropCache.new()
## The world [member _props] belongs to.
var _props_world: Node = null
var _scrub_acc := 0.0
## Autosave due, untracked scene props being re-captured ([method _process]).
var _prepass := false
## Tools (hitch probe): autosaves go to this file instead of [member path],
## and run even with [member enabled] off. Empty: the real autosave.
var autosave_target: String = ""
## Main-thread time of the last autosave's capture and hand-off (usec).
var last_autosave_usec := 0
## WorkerThreadPool task writing the last autosave, -1 when none is pending.
var _write_task := -1
## WorkerThreadPool task freeing a full capture ([method _release_scene_props]).
var _free_task := -1
var _loaded_from_disk := false
## False until the host finishes or skips the new-game crawl. Old saves without
## this key are treated as already seen so existing households are not replayed.
var intro_seen: bool = false
## One-time tip cards the crew already saw. Household-wide so host and clients
## pop the same card together.
var seen_tips: PackedStringArray = PackedStringArray()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_migrate_legacy_save()
	_restore_last_slot()


func set_path(next: String) -> void:
	path = next if next != "" else DEFAULT_PATH


func slot_path(index: int) -> String:
	return "%s/slot_%d.json" % [SAVES_DIR, index]


func is_slot_index(index: int) -> bool:
	return index >= 1 and index <= SLOT_COUNT


## Point the host at a slot. [param new_name] is kept for a brand-new slot so
## the first write can stamp it. Existing files keep the name stored on disk.
func select_slot(index: int, new_name: String = "", persist: bool = true) -> bool:
	if not is_slot_index(index):
		return false
	path = slot_path(index)
	slot_index = index
	var trimmed := new_name.strip_edges()
	if trimmed != "":
		slot_name = trimmed.substr(0, 24)
	else:
		var info := peek_slot(index)
		slot_name = String(info.get("name", ""))
	if persist and GameConfig != null:
		GameConfig.save_slot = index
		GameConfig.save_settings()
	return true


func delete_slot(index: int) -> bool:
	if not is_slot_index(index):
		return false
	_finish_pending_write()
	var slot := slot_path(index)
	if FileAccess.file_exists(slot):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(slot))
	if path == slot:
		slot_name = ""
		slot_index = 0
		path = DEFAULT_PATH
		_snapshot.clear()
		_loaded_from_disk = false
	if GameConfig != null and GameConfig.save_slot == index:
		GameConfig.save_slot = 0
		GameConfig.save_settings()
	print("[Save] deleted slot %d" % index)
	return true


func peek_slot(index: int) -> Dictionary:
	var info := {
		"index": index,
		"occupied": false,
		"path": slot_path(index) if is_slot_index(index) else "",
		"name": "",
		"cash": 0,
		"bank": 0,
		"saved_at": 0,
		"difficulty": Difficulty.DEFAULT,
		# Gameplay mods the save was made with that are not running now.
		"missing_mods": PackedStringArray(),
	}
	if not is_slot_index(index):
		return info
	var parsed := _read_json_dict(String(info["path"]))
	if parsed.is_empty():
		return info
	info["occupied"] = true
	info["saved_at"] = int(parsed.get("saved_at", 0))
	info["missing_mods"] = HoodMods.missing_from(parsed.get("mods", []), HoodMods.fingerprint())
	var stored_name := String(parsed.get("slot_name", "")).strip_edges()
	if stored_name == "":
		stored_name = _first_display_name(parsed)
	if stored_name == "":
		stored_name = "Save %d" % index
	info["name"] = stored_name
	var money := _money_from_snapshot(parsed)
	info["cash"] = int(money.get("cash", 0))
	info["bank"] = int(money.get("bank", 0))
	var house: Variant = parsed.get("household", {})
	info["difficulty"] = Difficulty.from_id(
		(house as Dictionary).get("difficulty", "") if house is Dictionary else "", Difficulty.DEFAULT)
	return info


func list_slots() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(1, SLOT_COUNT + 1):
		out.append(peek_slot(i))
	return out


## CLI / smoke-adjacent host start: reuse the last slot, else the first
## occupied one, else a fresh slot 1. Does not invent a file on disk.
func ensure_autostart_slot() -> void:
	_migrate_legacy_save()
	if is_slot_index(slot_index) and FileAccess.file_exists(path):
		return
	if GameConfig != null and is_slot_index(GameConfig.save_slot) \
			and FileAccess.file_exists(slot_path(GameConfig.save_slot)):
		select_slot(GameConfig.save_slot, "", false)
		return
	for i in range(1, SLOT_COUNT + 1):
		if FileAccess.file_exists(slot_path(i)):
			select_slot(i, "", false)
			return
	var label := "Household"
	if GameConfig != null and GameConfig.player_name.strip_edges() != "":
		label = GameConfig.player_name.strip_edges()
	select_slot(1, label, false)


func format_saved_at(unix: int) -> String:
	if unix <= 0:
		return "Never"
	var bias := 0
	var zone := Time.get_time_zone_from_system()
	if typeof(zone) == TYPE_DICTIONARY:
		bias = int((zone as Dictionary).get("bias", 0))
	var local := unix + bias * 60
	var d := Time.get_datetime_dict_from_unix_time(local)
	var month_i := clampi(int(d.get("month", 1)), 1, 12)
	var hour := int(d.get("hour", 0))
	var minute := int(d.get("minute", 0))
	# English shows a 12-hour clock; every other shipped language a 24-hour one.
	var time := "%d:%02d" % [hour, minute]
	if Loc.is_english():
		var h12 := hour % 12
		time = "%d:%02d %s" % [12 if h12 == 0 else h12, minute, "AM" if hour < 12 else "PM"]
	# TRANSLATORS: the save slot's date and time, e.g. "Nov 19, 2026  3:05 PM". Reorder the tokens freely ({month} is the short month name, {time} the clock).
	return Loc.text("{month} {day}, {year}  {time}").format({
		"month": Loc.text(_MONTHS[month_i - 1]), "day": int(d.get("day", 1)),
		"year": int(d.get("year", 0)), "time": time,
	})


func mark_intro_seen() -> void:
	intro_seen = true


func has_seen_tip(id: StringName) -> bool:
	return seen_tips.has(String(id))


func mark_tip_seen(id: StringName) -> void:
	if id == &"" or has_seen_tip(id):
		return
	seen_tips.append(String(id))


func reset_tips() -> void:
	seen_tips = PackedStringArray()


func has_world_data() -> bool:
	if not enabled or not _loaded_from_disk:
		return false
	return (_snapshot.get("worlds", {}) as Dictionary).has(world_scene)


func _world_blob() -> Dictionary:
	return (_snapshot.get("worlds", {}) as Dictionary).get(world_scene, {})


## Position / yaw / pitch for the current world, or empty when this tenant has
## never stood in it.
func _pose_of(blob: Dictionary) -> Dictionary:
	var poses: Variant = blob.get("world_poses", {})
	if typeof(poses) != TYPE_DICTIONARY:
		return {}
	return (poses as Dictionary).get(world_scene, {})


## Saves the live pose under the current world and keeps the stored pose of
## every other world untouched.
func _with_world_pose(account: String, fresh: Dictionary) -> Dictionary:
	if fresh.is_empty():
		return fresh
	var old: Dictionary = _snapshot.get("players", {}).get(account, {})
	var poses: Dictionary = {}
	if typeof(old.get("world_poses")) == TYPE_DICTIONARY:
		poses = (old["world_poses"] as Dictionary).duplicate()
	poses[world_scene] = {"position": fresh.get("position"), "yaw": fresh.get("yaw"), "pitch": fresh.get("pitch")}
	fresh["world_poses"] = poses
	for key: String in ["position", "yaw", "pitch"]:
		if old.has(key):
			fresh[key] = old[key]
		else:
			fresh.erase(key)
	return fresh


func account_id_for(peer_id: int) -> String:
	if Net != null and Net.peers.has(peer_id):
		return String(Net.peers[peer_id].get("account_id", ""))
	if peer_id == NetUtil.SERVER_ID:
		return GameConfig.ensure_account_id()
	return ""


# --------------------------------------------------------------------------
# Session hooks
# --------------------------------------------------------------------------

## Called by the host right after GameState.reset(). Overwrites the fresh
## household with the disk file when one exists.
func on_host_started() -> void:
	# A brand-new or deleted slot has no file to load over the last session,
	# so every household system starts from scratch first.
	_reset_household()
	# A new save starts on the level picked in HOST SESSION / NEW SAVE; a save
	# file loaded below keeps its own (old ones the default).
	GameState._set_difficulty(GameState.new_game_difficulty)
	_snapshot.clear()
	_loaded_from_disk = false
	intro_seen = false
	seen_tips = PackedStringArray()
	_autosave_acc = 0.0
	_props.reset()
	if not enabled:
		return
	load_from_disk()


## Manual Save Game, leaving, quitting: a full capture (every scene prop
## asked again, no cache) written right here.
func save_now() -> bool:
	if not enabled or not NetUtil.is_host():
		return false
	_finish_pending_write()
	_capture_live(true)
	var ok := _write_disk()
	_release_scene_props()
	if ok:
		_announce_saved()
	return ok


## After a full capture: its scene-prop dict (2,000+ small dicts) would be
## freed by the next autosave's capture, several ms of main thread. Free it
## on a worker instead; the snapshot points at the cache's dict until then
## (the next capture replaces that entry before anything reads it).
func _release_scene_props() -> void:
	var worlds: Variant = _snapshot.get("worlds")
	var blob: Variant = (worlds as Dictionary).get(world_scene) if worlds is Dictionary else null
	if not (blob is Dictionary) or not (blob as Dictionary).has("scene_props"):
		return
	if is_same(blob["scene_props"], _props.out):
		return
	var box: Array = [blob["scene_props"]]
	blob["scene_props"] = _props.out
	_finish_free_task()
	_free_task = WorkerThreadPool.add_task(box.clear, false, "save free")


func _finish_free_task() -> void:
	if _free_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_free_task)
		_free_task = -1


## Join, leave, a new body: the autosave path on the next frame (cached scene
## props, writer thread) instead of a blocking [method save_now].
func save_soon() -> void:
	if enabled and NetUtil.is_host():
		_autosave_acc = AUTOSAVE_SECONDS


## Scripts in [constant SavePropCache.TRACKED] call this on every change to
## their saved state, so the autosave re-captures them (and only them).
func mark_dirty(node: Object) -> void:
	if _props.live:
		_props._dirty[node] = true


## The 5-minute autosave. The capture runs here (it reads the live world): scene
## props come from [member _props], so only marked and untracked ones are
## asked. The JSON encode and the file write run on a worker thread from a
## private copy. Done on the main thread, those two were ~9 ms of a ~25 ms
## frame for a 440 KB household, every [constant AUTOSAVE_SECONDS] while
## playing; the full scene-prop capture was another 13-21 ms.
func _autosave() -> void:
	if _write_busy():
		return
	_finish_pending_write()
	var t0 := Time.get_ticks_usec()
	_capture_live()
	if _snapshot.is_empty():
		return
	_write_task = WorkerThreadPool.add_task(
		_write_copy.bind(_writer_copy(), _autosave_path()), false, "autosave")
	last_autosave_usec = Time.get_ticks_usec() - t0
	_probe_time(&"autosave_frame", last_autosave_usec)
	_announce_saved()


func _autosave_path() -> String:
	return autosave_target if autosave_target != "" else path


func _autosaving() -> bool:
	return (enabled or autosave_target != "") and NetUtil.is_host() and WorldRuntime.current != null


func _write_busy() -> bool:
	return _write_task >= 0 and not WorkerThreadPool.is_task_completed(_write_task)


## What the writer thread gets: a deep copy of the snapshot (the household
## dicts can share containers with live state), except the scene props, which
## are [member SavePropCache.out] itself (private states, never edited in
## place; the cache does not touch that dict while a write is running).
func _writer_copy() -> Dictionary:
	var worlds: Variant = _snapshot.get("worlds")
	var blob: Variant = (worlds as Dictionary).get(world_scene) if worlds is Dictionary else null
	if not (blob is Dictionary) or not (blob as Dictionary).has("scene_props"):
		return _snapshot.duplicate(true)
	var props: Variant = blob["scene_props"]
	(blob as Dictionary).erase("scene_props")
	var copy := _snapshot.duplicate(true)
	blob["scene_props"] = props
	copy["worlds"][world_scene]["scene_props"] = props
	return copy


## Hitch probe timings (debug tools only).
func _probe_time(key: StringName, usec: int) -> void:
	if Engine.has_meta(&"hitch_probe"):
		Engine.get_meta(&"hitch_probe").add_time(key, usec)


## [signal saved] here and on every client, so the whole crew sees the
## "Game saved" note.
func _announce_saved() -> void:
	saved.emit()
	if multiplayer.multiplayer_peer != null and multiplayer.is_server():
		_rpc_saved.rpc()


@rpc("authority", "call_remote", "reliable")
func _rpc_saved() -> void:
	saved.emit()


## Worker thread: encode and write one autosave copy.
func _write_copy(data: Dictionary, target: String) -> void:
	_write_whole(target, JSON.stringify(data, "\t"))


## Waits for an autosave still being written, so a newer save, a slot change
## or a delete never races it.
func _finish_pending_write() -> void:
	if _write_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_write_task)
	_write_task = -1


func _exit_tree() -> void:
	_finish_pending_write()
	_finish_free_task()


## Delete the household file and reset the live session to a new game.
## Host-only. Works even when [member enabled] is false so debug / smoke
## can wipe without writing a replacement file.
func wipe() -> bool:
	if multiplayer.multiplayer_peer != null and not NetUtil.is_host():
		return false
	_snapshot.clear()
	_loaded_from_disk = false
	intro_seen = false
	seen_tips = PackedStringArray()
	_autosave_acc = 0.0
	_delete_disk()
	if WorldRuntime.current != null:
		_reset_live_session()
	print("[Save] wiped household")
	household_wiped.emit()
	if NetUtil.is_host() and multiplayer.multiplayer_peer != null:
		_rpc_household_wiped.rpc()
	return true


@rpc("authority", "call_remote", "reliable")
func _rpc_household_wiped() -> void:
	intro_seen = false
	seen_tips = PackedStringArray()
	var player := UIManager.local_player as Player
	if player != null:
		player.body_model = ""
		player.appearance = ""
	household_wiped.emit()


func load_from_disk() -> bool:
	_finish_pending_write()
	_snapshot.clear()
	_loaded_from_disk = false
	if not enabled or not FileAccess.file_exists(path):
		return false
	var parsed: Variant = _read_json(path)
	if typeof(parsed) != TYPE_DICTIONARY:
		# An unreadable or cut-off file: keep it aside, so the first save of
		# this session (a join, a body pick) cannot write over the only copy.
		# A whole `.tmp` left by a write killed before its rename is newer.
		push_warning("SaveGame: %s is unreadable or not a JSON object; kept as %s"
			% [path, _set_aside(path, "corrupt")])
		parsed = _read_json(path + TEMP_SUFFIX)
		if typeof(parsed) != TYPE_DICTIONARY:
			return false
		push_warning("SaveGame: loaded the unfinished write %s%s" % [path, TEMP_SUFFIX])
	_snapshot = parsed as Dictionary
	# A save from a newer build (a Steam beta rolled back) loses the keys this
	# build does not know on its next write: keep a copy of it first.
	var saved_build := str(_snapshot.get("build", ""))
	if saved_build != "" and _newer_build(saved_build, _build()):
		push_warning("SaveGame: %s is from build %s (this is %s); kept a copy as %s"
			% [path, saved_build, _build(), _set_aside(path, "build-" + saved_build, true)])
	# Wrong-typed top-level rows load as empty instead of erroring halfway.
	for key: String in ["players", "worlds"]:
		if _snapshot.has(key) and typeof(_snapshot[key]) != TYPE_DICTIONARY:
			_snapshot.erase(key)
	# Retired items (the Power Cord) load as what replaced them, everywhere.
	ItemDB.retire_saved(_snapshot)
	# Made with gameplay mods that are not running now: what they added is not
	# in ItemDB, so bags, shelves and floors drop those items as they load.
	var gone_mods := HoodMods.missing_from(_snapshot.get("mods", []), HoodMods.fingerprint())
	if not gone_mods.is_empty():
		print("[Save] %s was made with mods that are not running (%s): their items are dropped" % [path, ", ".join(gone_mods)])  # NO_TRANSLATE
	_loaded_from_disk = true
	var loaded_name := String(_snapshot.get("slot_name", "")).strip_edges()
	if loaded_name != "":
		slot_name = loaded_name
	var household: Variant = _snapshot.get("household", {})
	if typeof(household) == TYPE_DICTIONARY:
		var house: Dictionary = household
		GameState.from_save_dict(house)
		GameState._push_state()
		var quests: Variant = house.get("quests", {})
		if typeof(quests) == TYPE_DICTIONARY:
			QuestLog.from_save_dict(quests)
			QuestLog._push_state()
		var gangs: Variant = house.get("gangs", {})
		if typeof(gangs) == TYPE_DICTIONARY:
			Gangs.from_save_dict(gangs)
			Gangs._push_state()
		var deals: Variant = house.get("weed_deals", {})
		if typeof(deals) == TYPE_DICTIONARY:
			WeedDeals.from_save_dict(deals)
			WeedDeals._push_state()
		var heists: Variant = house.get("heists", {})
		if typeof(heists) == TYPE_DICTIONARY and Heists != null:
			Heists.from_save_dict(heists)
			Heists._push_state()
		_refund_gear_order(house.get("dark_market", {}))
		var turf: Variant = house.get("turf", {})
		Turf.from_save_dict(turf if typeof(turf) == TYPE_DICTIONARY else {})
		Turf._push_state()
		var jobs: Variant = house.get("jobs", {})
		Jobs.from_save_dict(jobs if typeof(jobs) == TYPE_DICTIONARY else {})
		var stores: Variant = house.get("stores", {})
		Stores.from_save_dict(stores if typeof(stores) == TYPE_DICTIONARY else {})
		var events: Variant = house.get("events", {})
		WorldEvents.from_save_dict(events if typeof(events) == TYPE_DICTIONARY else {})
		var weather: Variant = house.get("weather", {})
		Weather.from_save_dict(weather if typeof(weather) == TYPE_DICTIONARY else {})
		# Last: it reads every system above to add rows that already pass.
		var unlocks: Variant = house.get("unlocks", {})
		Unlocks.load_household(unlocks if typeof(unlocks) == TYPE_DICTIONARY else {})
		# Missing key = household from before the crawl existed.
		intro_seen = bool(house.get("intro_seen", true))
		seen_tips = PackedStringArray()
		var raw_tips: Variant = house.get("seen_tips", [])
		if raw_tips is PackedStringArray:
			seen_tips = raw_tips
		elif raw_tips is Array:
			for row: Variant in raw_tips:
				seen_tips.append(String(row))
	else:
		intro_seen = true
		seen_tips = PackedStringArray()
	print("[Save] loaded household from %s" % path)
	return true


func restore_world() -> void:
	if not has_world_data() or WorldRuntime.current == null:
		return
	# Bought flats' fuse kits must exist before saved wires look them up.
	RealEstate.apply_now()
	var world := _world_blob()
	_forget_loose(world)
	# Every state below changes: the cache walks the restored world afresh.
	_props.reset()
	_restore_spawned(world)
	_restore_scene_props(world.get("scene_props", {}))
	WorldRuntime.current.apply_removed_scene_props(world.get("removed_scene_props", []))
	# Map furniture moved in build mode stands where it was left.
	WorldRuntime.current.apply_moved_scene_props(world.get("moved_scene_props", {}))
	_restore_claimed_vehicles(world.get("vehicles", []))
	var circuits: Dictionary = world.get("circuits", {}) if typeof(world.get("circuits")) == TYPE_DICTIONARY else {}
	CircuitNet.restore_named_links(circuits.get("links", []),
		circuits.get("switches", {}), circuits.get("pins", []))
	# A save taken mid-heist: its bags and picked site wind down like a call-off.
	if Heists != null:
		Heists.settle_interrupted_run()
	# After the site reset above: a drill left on a plate stays, jobs and all.
	DrillSocket.restore_saved(WorldRuntime.current, world.get("drills", []))


func apply_to_player(player: Player) -> bool:
	if player == null or not enabled:
		return false
	var account := account_id_for(player.peer_id)
	if account == "":
		return false
	var players: Dictionary = _snapshot.get("players", {})
	if not players.has(account):
		return false
	apply_player_dict(player, players[account])
	return true


## Read the household file without applying it. Used by the title shot so
## the menu can show the saved body before a session starts.
func peek_local_body_model() -> String:
	return String(_peek_local_player().get("body_model", ""))


## Worn string ("slot:item[@color],...") of the local tenant on disk. Understands
## the older armor_head / armor_body keys too. Empty when nothing is worn.
func peek_local_worn() -> String:
	var blob := _peek_local_player()
	if blob.has("worn"):
		return String(blob.get("worn", ""))
	var parts := PackedStringArray()
	for key: String in ["armor_head", "armor_body"]:
		var item := ItemDB.get_item(StringName(String(blob.get(key, ""))))
		if item != null and item.is_armor():
			parts.append("%d:%s" % [int(item.armor_slot), item.id])
	return ",".join(parts)


## CharacterLook JSON of the local tenant on disk. Empty when none is saved.
func peek_local_appearance() -> String:
	return _appearance_json(_peek_local_player())


func _peek_local_player() -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	var players: Variant = (parsed as Dictionary).get("players", {})
	if typeof(players) != TYPE_DICTIONARY:
		return {}
	var book: Dictionary = players
	var account := GameConfig.account_id
	if account != "" and book.has(account):
		var blob: Variant = book[account]
		if typeof(blob) == TYPE_DICTIONARY:
			return blob
	if book.size() == 1:
		var only: Variant = book.values()[0]
		if typeof(only) == TYPE_DICTIONARY:
			return only
	return {}


func player_body_model(account_id: String) -> String:
	var players: Dictionary = _snapshot.get("players", {})
	if not players.has(account_id):
		return ""
	var blob: Dictionary = players[account_id]
	return String(blob.get("body_model", ""))


func player_appearance(account_id: String) -> String:
	var players: Dictionary = _snapshot.get("players", {})
	if not players.has(account_id):
		return ""
	return _appearance_json(players[account_id])


static func _appearance_json(blob: Variant) -> String:
	if typeof(blob) != TYPE_DICTIONARY:
		return ""
	var look: Variant = (blob as Dictionary).get("appearance", {})
	if typeof(look) != TYPE_DICTIONARY or (look as Dictionary).is_empty():
		return ""
	return CharacterLook.to_json(look)


func player_display_name(account_id: String) -> String:
	var players: Dictionary = _snapshot.get("players", {})
	if not players.has(account_id):
		return ""
	var blob: Dictionary = players[account_id]
	return String(blob.get("display_name", "")).strip_edges()


## Where [param account_id] (on [param peer_id], for the home spawn slot)
## comes back in this world, as [method loaded_pose] gives it. Empty when
## they never stood here.
func player_spawn_pose(account_id: String, peer_id: int = 0) -> Dictionary:
	var players: Dictionary = _snapshot.get("players", {})
	if not players.has(account_id):
		return {}
	return loaded_pose(players[account_id], peer_id)


## The pose a tenant's saved [param blob] puts them at in this world, as
## `{pos, yaw, pitch}`: the saved spot, or their starting home (the
## PlayersGarage, [method WorldRuntime.home_spawn_for_peer] for
## [param peer_id]) when that spot is inside a heist site whose heist is not
## live ([method Heists.shut_site_at]): its doors only open during that heist,
## so a host who quit mid-heist, or a client rejoining after the run ended,
## would wake up locked in. Then `moved_from` names the site. A client
## rejoining while the run still goes keeps the spot. Empty when they never
## stood here.
func loaded_pose(blob: Dictionary, peer_id: int) -> Dictionary:
	var pose := _pose_of(blob)
	if not pose.has("position"):
		return {}
	var out := {
		"pos": _vec3(pose.get("position", [])),
		"yaw": float(pose.get("yaw", 0.0)),
		"pitch": float(pose.get("pitch", 0.0)),
	}
	if Heists == null or WorldRuntime.current == null:
		return out
	var site := Heists.shut_site_at(out["pos"])
	if site == &"":
		return out
	var home := WorldRuntime.current.home_spawn_for_peer(peer_id)
	out["pos"] = (home["pos"] as Vector3) + Vector3.UP * 0.3
	out["yaw"] = float(home["yaw"])
	out["pitch"] = 0.0
	out["moved_from"] = site
	print("[Save] peer %d was saved inside heist site %s with no heist on: back to the garage"
		% [peer_id, site])
	return out


func capture_player_dict(player: Player) -> Dictionary:
	if player == null or player.inventory == null:
		return {}
	return {
		"display_name": player.display_name,
		"inventory": _slots_to_json(player.inventory.to_save_array()),
		"selected": player.inventory.selected_index,
		"hunger": player.hunger,
		"position": _vec3_to_json(player.standing_position()),
		"yaw": player.rotation.y,
		"pitch": player.net_pitch,
		"body_model": player.body_model,
		"appearance": {} if player.appearance.is_empty() \
			else CharacterLook.from_json(player.appearance),
		"worn": player.equipped_worn,
		"worn_wear": player.net_worn_wear,
		"atm_week": player.atm_week_index,
		"atm_deposited": player.atm_week_deposited,
		"mag_ammo": player.mag_ammo.duplicate(),
	}


func apply_player_dict(player: Player, data: Dictionary) -> void:
	if player == null or data.is_empty():
		return
	var name := String(data.get("display_name", "")).strip_edges()
	var live := ""
	if Net != null:
		live = String(Net.peers.get(player.peer_id, {}).get("name", "")).strip_edges()
	if live != "" and not live.begins_with("Peer "):
		name = live
	if name != "":
		player.set_display_name(name.substr(0, 24))
	if player.inventory != null:
		player.inventory.from_save_array(data.get("inventory", []))
		player.inventory.set_selected(int(data.get("selected", 0)))
		GameState.grant_pending_cash(player)
		if Heists != null:
			Heists.strip_stale_run_gear(player)
	player.hunger = clampf(float(data.get("hunger", player.hunger)), 0.0, 100.0)
	var pose := loaded_pose(data, player.peer_id)
	if pose.has("pos"):
		player.teleport(pose["pos"])
	player.rotation.y = float(pose.get("yaw", player.rotation.y))
	player.net_yaw = player.rotation.y
	player.net_pitch = float(pose.get("pitch", player.net_pitch))
	var model := String(data.get("body_model", ""))
	if not model.is_empty():
		player.body_model = model
	var look := _appearance_json(data)
	if not look.is_empty():
		player.appearance = look
	if data.has("worn"):
		player.equipped_worn = String(data.get("worn", ""))
	else:
		player.adopt_saved_worn(String(data.get("armor_head", "")), true)
		player.adopt_saved_worn(String(data.get("armor_body", "")), true)
	player._sanitize_armor()
	player.restore_worn_wear(String(data.get("worn_wear", "")))
	# Saves from before the shared BRANK account kept a balance per tenant.
	# Fold it into the household once; the key is not written any more.
	var legacy_bank := maxi(0, int(data.get("bank", 0)))
	if legacy_bank > 0:
		GameState.bank_add(legacy_bank, false)
		data.erase("bank")
	player.bank_balance = 0
	player.atm_week_index = int(data.get("atm_week", -1))
	player.atm_week_deposited = maxi(0, int(data.get("atm_deposited", 0)))
	if data.has("mag_ammo") and data.get("mag_ammo") is Dictionary:
		player.mag_ammo = (data.get("mag_ammo") as Dictionary).duplicate()
	player._push_stats()
	player.sync_bank()


func capture_peer(peer_id: int) -> void:
	if not NetUtil.is_host() or WorldRuntime.current == null:
		return
	var node := WorldRuntime.current.players_root.get_node_or_null(str(peer_id)) as Player
	if node == null:
		return
	var account := account_id_for(peer_id)
	if account == "":
		return
	if not _snapshot.has("players"):
		_snapshot["players"] = {}
	var players: Dictionary = _snapshot["players"]
	players[account] = _with_world_pose(account, capture_player_dict(node))


## Look lands before the body exists, so the spawn packet can carry it.
func stash_player_look(account_id: String, model: String, json: String) -> void:
	if not NetUtil.is_host() or account_id.strip_edges() == "":
		return
	if not _snapshot.has("players"):
		_snapshot["players"] = {}
	var players: Dictionary = _snapshot["players"]
	var blob: Dictionary = players.get(account_id, {})
	blob["body_model"] = model
	blob["appearance"] = {} if json.is_empty() else CharacterLook.from_json(json)
	players[account_id] = blob


# --------------------------------------------------------------------------
# Internals
# --------------------------------------------------------------------------

## The window's close button quits without the pause menu: write the
## household first, the same full save as Quit.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and enabled and NetUtil.is_host() 			and WorldRuntime.current != null:
		save_now()


func _process(delta: float) -> void:
	if _free_task >= 0 and WorkerThreadPool.is_task_completed(_free_task):
		_finish_free_task()
	if not _autosaving():
		if _props.live:
			_props.live = false
			_props.reset()
			_props_world = null
		return
	_keep_props(delta)
	_autosave_acc += delta
	if _autosave_acc < AUTOSAVE_SECONDS or not _props.seeded:
		return
	# Untracked scene props first, a slice a frame, then the save itself.
	if not _prepass:
		if _write_busy():
			return
		_props.begin_prepass()
		_prepass = true
	var t0 := Time.get_ticks_usec()
	var done := _props.prepass_step(WorldRuntime.current, PROP_PREPASS_USEC)
	_probe_time(&"autosave_prepass", Time.get_ticks_usec() - t0)
	if not done:
		return
	_prepass = false
	_autosave_acc = 0.0
	_autosave()


## The scene-prop cache: started for this world, filled over the first frames
## after a load, then re-checked a few props at a time. It leaves
## [member SavePropCache.out] alone while a writer thread reads it.
func _keep_props(delta: float) -> void:
	var world := WorldRuntime.current
	if not _props.live or _props_world != world:
		_props.reset()
		_props.live = true
		_props_world = world
		_prepass = false
	if _write_busy() or _prepass:
		return
	var budget := 0
	if not _props.seeded:
		budget = PROP_SEED_USEC
	else:
		_scrub_acc += delta
		if _scrub_acc < PROP_SCRUB_SECONDS:
			return
		_scrub_acc = 0.0
		budget = PROP_SCRUB_USEC
	var t0 := Time.get_ticks_usec()
	_props.step(world, budget)
	_probe_time(&"autosave_scan", Time.get_ticks_usec() - t0)


## [param full]: every scene prop asked again ([method save_now]) instead of
## the cache's changed ones.
func _capture_live(full: bool = false) -> void:
	if WorldRuntime.current == null:
		return
	var players: Dictionary = _snapshot.get("players", {})
	for node: Node in WorldRuntime.current.players_root.get_children():
		var player := node as Player
		if player == null:
			continue
		var account := account_id_for(player.peer_id)
		if account == "":
			continue
		players[account] = _with_world_pose(account, capture_player_dict(player))
	var house := GameState.to_save_dict()
	house["intro_seen"] = intro_seen
	house["seen_tips"] = seen_tips
	house["quests"] = QuestLog.to_save_dict()
	house["gangs"] = Gangs.to_save_dict()
	house["weed_deals"] = WeedDeals.to_save_dict()
	if Heists != null:
		house["heists"] = Heists.to_save_dict()
	house["turf"] = Turf.to_save_dict()
	house["jobs"] = Jobs.to_save_dict()
	house["stores"] = Stores.to_save_dict()
	house["events"] = WorldEvents.to_save_dict()
	house["unlocks"] = Unlocks.to_save_dict()
	house["weather"] = Weather.to_save_dict()
	var worlds: Dictionary = {}
	if typeof(_snapshot.get("worlds")) == TYPE_DICTIONARY:
		worlds = _snapshot["worlds"]
	worlds[world_scene] = _drop_loose(_capture_world(full))
	_snapshot = {
		"version": VERSION,
		"build": _build(),
		"saved_at": int(Time.get_unix_time_from_system()),
		"account_provider": ACCOUNT_LOCAL,
		"household": house,
		"players": players,
	}
	if not worlds.is_empty():
		_snapshot["worlds"] = worlds
	# The gameplay mods running now ("id@version"); no key = none.
	var mods := HoodMods.gameplay_list()
	if not mods.is_empty():
		_snapshot["mods"] = Array(mods)
	if slot_name.strip_edges() != "":
		_snapshot["slot_name"] = slot_name.strip_edges().substr(0, 24)


func _capture_world(full: bool = false) -> Dictionary:
	var world := WorldRuntime.current
	var scene_props := _scene_props(full)
	var spawned: Array = []
	var pickups: Array = []
	# Built on the first pickup that needs it (571 volumes on Brookhatten, ~0.4 ms).
	var settling: Dictionary = {}
	var settling_built := false
	var homes := _owned_home_zones()
	for node: Node in world.props_root.get_children():
		if node.has_meta(&"build_ghost") or node.has_meta(&"quest_no_save"):
			continue
		if node is Projectile:
			continue
		if node is ItemPickup:
			if node.has_meta(&"quest_no_save"):
				continue
			if node.has_meta(&"cargo_hold") and is_instance_valid(node.get_meta(&"cargo_hold")):
				continue
			var pickup := node as ItemPickup
			var row_pk := {
				"id": _id_from_name(node.name, "pk_"),
				"item": String(pickup.item_id),
				"count": pickup.count,
				"pos": _vec3_to_json(pickup.global_position),
				"rot": _vec3_to_json(pickup.rotation),
			}
			# A pan or pot keeps the food sitting in it.
			var inside := pickup.to_save_contents()
			if not inside.is_empty():
				row_pk["contents"] = inside
			# A worn-in vest on the floor keeps its wear.
			row_pk.merge(Inventory.wear_extra(pickup.wear))
			# An emptied water can stays empty.
			row_pk.merge(pickup.instance_state)
			# A pile off a shop shelf keeps showing one copy per grab.
			if pickup.stack_per > 0:
				row_pk["stack_per"] = pickup.stack_per
			# Written to disk only when kept ([method _drop_loose]).
			var keep := _keeps_loose(pickup, homes)
			if not keep:
				if not settling_built:
					settling = _settling_bodies()
					settling_built = true
				keep = settling.has(pickup)
			if keep:
				row_pk[KEEP_KEY] = true
			pickups.append(row_pk)
			continue
		var item_id := String(node.get_meta(&"prop_item_id", &""))
		if item_id == "":
			continue
		var row := {
			"id": _id_from_name(node.name, "pp_"),
			"item": item_id,
			"xform": _xform_to_json(node.transform),
		}
		if node.has_method("to_save_state"):
			row["state"] = node.call("to_save_state") if full else _props.spawned_state(node)
		spawned.append(row)

	return {
		"next_id": world._next_id,
		"props": spawned,
		"pickups": pickups,
		"scene_props": scene_props,
		"removed_scene_props": Array(world.removed_scene_prop_paths()),
		"moved_scene_props": world.moved_scene_prop_rows(),
		"vehicles": _capture_claimed_vehicles(),
		"circuits": CircuitNet.to_save_dict(),
		# Drills left on lock plates with jobs to go ([DrillSocket]).
		"drills": DrillSocket.capture_saved(world),
	}


## A loose pickup that outlives a reload, the same ones the 15-minute timer
## never takes ([constant ItemPickup.LIFETIME]): hands-only props (money
## printers, money bags), quest-kept items (the printer table), anything in
## someone's hands, and paid goods left in a place the household owns (Kastel
## HQ, the crib, bought flats). Thrown or dropped goods anywhere else are
## wiped. [method _capture_world] also keeps one still settling into an open
## container ([method _settling_bodies]); stored props (`cargo_hold`) save
## with their container.
func _keeps_loose(pickup: ItemPickup, homes: Array[ApartmentZone]) -> bool:
	if pickup.is_bulky() or pickup.has_meta(&"quest_keep") or pickup.net_carried_by != 0:
		return true
	return pickup.unpaid == "" and _in_zones(pickup.global_position + Vector3.UP * 0.1, homes)


## Only the kept rows go to disk: the file drops loose goods instead of
## carrying them from save to save.
func _drop_loose(world: Dictionary) -> Dictionary:
	var kept: Array = []
	for row: Variant in world.get("pickups", []):
		if row is Dictionary and bool((row as Dictionary).get(KEEP_KEY, false)):
			kept.append(row)
	world["pickups"] = kept
	return world


## Load: thrown and dropped goods do not come back (an old save's too), and
## the loaded snapshot forgets them as well.
func _forget_loose(world: Dictionary) -> void:
	if world.has("pickups"):
		world["pickups"] = _kept_pickup_rows(world["pickups"])


## Load: the saved pickup rows to respawn. Rows saved with [constant KEEP_KEY]
## all come back; an older save's rows (every loose item it had) only when
## hands-only, on a printer table, or inside a place the household owns.
func _kept_pickup_rows(rows: Variant) -> Array:
	var out: Array = []
	if typeof(rows) != TYPE_ARRAY:
		return out
	var homes := _owned_home_zones()
	var tables: Array[Node] = get_tree().get_nodes_in_group(PrinterTable.GROUP)
	for row: Variant in rows:
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var data: Dictionary = row
		if bool(data.get(KEEP_KEY, false)):
			out.append(data)
			continue
		var item := ItemDB.get_item(StringName(str(data.get("item", ""))))
		if item == null:
			continue
		var at := _vec3(data.get("pos", []))
		var kept := item.is_carry_only() or _in_zones(at + Vector3.UP * 0.1, homes)
		for table: Node in tables:
			if kept:
				break
			kept = table is PrinterTable and (table as PrinterTable).lies_on(at)
		if kept:
			out.append(data)
	return out


## Server: bodies inside an open container that have not settled yet.
func _settling_bodies() -> Dictionary:
	var out := {}
	for node: Node in get_tree().get_nodes_in_group(StorageVolume.GROUP):
		var volume := node as StorageVolume
		if volume == null:
			continue
		for body: Variant in volume.settling_bodies():
			out[body] = true
	return out


## Build zones of the places the household owns ([method ApartmentZone.owned_home_at]).
func _owned_home_zones() -> Array[ApartmentZone]:
	var out: Array[ApartmentZone] = []
	for node: Node in get_tree().get_nodes_in_group(ApartmentZone.GROUP):
		var zone := node as ApartmentZone
		if zone != null and zone.property_id != &"" and GameState.owns_property(zone.property_id):
			out.append(zone)
	return out


static func _in_zones(point: Vector3, zones: Array[ApartmentZone]) -> bool:
	for zone: ApartmentZone in zones:
		if is_instance_valid(zone) and zone.contains_point(point):
			return true
	return false


## The cache's scene props, brought up to date (see [SavePropCache]).
## [param full] ([method save_now]), or without a live cache (saving off,
## tools): a plain full capture, which leaves the cache alone.
func _scene_props(full: bool) -> Dictionary:
	var world := WorldRuntime.current
	if full or not _props.live or _props_world != world:
		return _capture_scene_props()
	var players := PackedVector3Array()
	for node: Node in world.players_root.get_children():
		if node is Node3D:
			players.append((node as Node3D).global_position)
	_props.refresh(world, players)
	return _props.out


## Full scene-prop capture (no cache): the reference the cache must match.
func _capture_scene_props() -> Dictionary:
	var out := {}
	var world := WorldRuntime.current
	for node: Node in world.get_tree().get_nodes_in_group(&"placed_prop"):
		if node.get_parent() == world.props_root:
			continue
		if node.has_meta(&"scene_prop_removed") and bool(node.get_meta(&"scene_prop_removed")):
			continue
		if not node.has_method("to_save_state"):
			continue
		out[_scene_path(world, node)] = node.call("to_save_state")
	for node: Node in world.get_tree().get_nodes_in_group(&"world_prop"):
		if not node.has_method("to_save_state"):
			continue
		out[_scene_path(world, node)] = node.call("to_save_state")
	for node: Node in world.get_tree().get_nodes_in_group(Vehicle.GROUP):
		if node.get_parent() == world.props_root:
			continue
		if node.has_method("is_ambient_traffic") and bool(node.call("is_ambient_traffic")):
			continue
		if not node.has_method("to_save_state"):
			continue
		out[_scene_path(world, node)] = node.call("to_save_state")
	return out


## [param node]'s path from the world, kept on the node: building ~1,500 of
## them on every autosave was ~5 ms. Rebuilt if the node changed parent.
func _scene_path(world: Node, node: Node) -> String:
	var parent := node.get_parent()
	if node.has_meta(SAVE_PATH_META):
		var cached: Array = node.get_meta(SAVE_PATH_META)
		if cached[0] == parent:
			return cached[1]
	var text := String(world.get_path_to(node))
	node.set_meta(SAVE_PATH_META, [parent, text])
	return text


func _capture_claimed_vehicles() -> Array:
	var out: Array = []
	var world := WorldRuntime.current
	if world == null or world.props_root == null:
		return out
	for node: Node in world.get_tree().get_nodes_in_group(Vehicle.GROUP):
		if node.get_parent() != world.props_root:
			continue
		if node.has_method("is_ambient_traffic") and bool(node.call("is_ambient_traffic")):
			continue
		if node.has_meta(&"quest_no_save"):
			continue
		var scene := String(node.scene_file_path)
		if scene.is_empty():
			continue
		var row := {
			"id": _id_from_name(node.name, "tv_"),
			"scene": scene,
		}
		if node.has_method("to_save_state"):
			row["state"] = node.call("to_save_state")
		out.append(row)
	return out


func _restore_spawned(world: Dictionary) -> void:
	var runtime := WorldRuntime.current
	runtime._next_id = maxi(int(world.get("next_id", runtime._next_id)), runtime._next_id)
	for row: Variant in world.get("props", []):
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var data: Dictionary = row
		var item_id := StringName(str(data.get("item", "")))
		# A piece this build no longer has (the old AI posters) is not respawned.
		if not ItemDB.has_item(item_id):
			print("[Save] a placed piece this game does not have (a mod that is not running?): %s, left out" % item_id)  # NO_TRANSLATE
			continue
		var spawn_id := int(data.get("id", -1))
		var xform := _xform(data.get("xform", []))
		var state: Variant = data.get("state", {})
		# Grow lights saved before the floor stand are the old wall lamp.
		if item_id == CanabisIds.LIGHT:
			state = CanabisLight.restored_state(state)
		# The sink cabinet's root moved to its middle in 0.14.23.
		xform = StorageFurniture.restored_xform(item_id, xform, state)
		WorldRuntime.spawn_placed(item_id, xform, NetUtil.SERVER_ID, spawn_id,
			state, false)
	for row: Variant in world.get("pickups", []):
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var data: Dictionary = row
		# An item this build no longer has is not respawned.
		if not ItemDB.has_item(StringName(str(data.get("item", "")))):
			print("[Save] a dropped item this game does not have (a mod that is not running?): %s, left out" % data.get("item", ""))  # NO_TRANSLATE
			continue
		var extra := {}
		if int(data.get("stack_per", 0)) > 0:
			extra["stack_per"] = int(data["stack_per"])
		var node := WorldRuntime.spawn_pickup(
			StringName(str(data.get("item", ""))),
			int(data.get("count", 1)),
			_vec3(data.get("pos", [])),
			Vector3.ZERO,
			int(data.get("id", -1)),
			false, Vector3.INF, extra)
		if node is Node3D:
			var rot := _vec3(data.get("rot", []))
			(node as Node3D).rotation = rot
		if node is ItemPickup and data.has("contents"):
			(node as ItemPickup).restore_contents(data["contents"])
		if node is ItemPickup:
			(node as ItemPickup).wear = Inventory.wear_of(data)
			(node as ItemPickup).instance_state = Inventory.instance_extra(data)
			# Saved at rest: asleep, so one in a flat that sleeps at load stays
			# on its floor instead of dropping to the storey below.
			(node as ItemPickup).start_asleep()


func _restore_claimed_vehicles(rows: Variant) -> void:
	if typeof(rows) != TYPE_ARRAY or WorldRuntime.current == null:
		return
	for row: Variant in rows:
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var data: Dictionary = row
		var scene := String(data.get("scene", ""))
		if scene.is_empty():
			continue
		# A mod's car whose mod is not running now: left out, never a crash.
		if not ResourceLoader.exists(scene):
			print("[Save] a saved car's scene is gone (a mod that is not running?): %s, left out" % scene)  # NO_TRANSLATE
			continue
		var state: Variant = data.get("state", {})
		var pos := Vector3.ZERO
		var yaw := 0.0
		if typeof(state) == TYPE_DICTIONARY:
			var blob: Dictionary = state
			pos = _vec3(blob.get("pos", []))
			yaw = float(blob.get("yaw", 0.0))
		WorldRuntime.spawn_saved_vehicle(scene, pos, yaw, int(data.get("id", -1)), state)


func _restore_scene_props(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY or WorldRuntime.current == null:
		return
	var world := WorldRuntime.current
	var gone_racks: Array = []
	for key: Variant in data:
		var node := world.get_node_or_null(NodePath(str(key)))
		if node == null:
			# Saved before its building lifted it out of the decor.
			node = BuildingInterior.loose_prop_was("%s/%s" % [world.get_path(), key])
		if node == null and _is_removed_rack(str(key)):
			gone_racks.append(data[key])
			continue
		if node != null and node.has_method("apply_save_state"):
			node.call("apply_save_state", data[key])
	# After the loop: Zakaria's bench has its own saved stock by now.
	for state: Variant in gone_racks:
		_settle_removed_rack(state)


static func _is_removed_rack(key: String) -> bool:
	for tail: String in REMOVED_RACKS:
		if key.ends_with(tail):
			return true
	return false


## Host, on load: an old save's removed map rack ([constant REMOVED_RACKS]).
## Its printers join Zakaria's finished stock, so they land on the HQ
## [PrinterTable] like any printer he built; its uncollected cash goes to the
## family bank. Without his bench (never in a world that had these racks:
## both are in kastel_hq.tscn) the printers drop loose at the world origin.
func _settle_removed_rack(state: Variant) -> void:
	if typeof(state) != TYPE_DICTIONARY:
		return
	var rows: Variant = (state as Dictionary).get("slots", [])
	if typeof(rows) != TYPE_ARRAY:
		return
	var bench := ZakariaCatalog.find_rack(get_tree()) as ZakariaRack
	var printers := 0
	var cash := 0
	for row: Variant in rows:
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var id := StringName(str((row as Dictionary).get("item_id", "")))
		if MoneyPrinterCatalog.is_printer(id):
			# Cash in a slot without a printer was already cleared by the rack.
			cash += maxi(0, int(floor(float((row as Dictionary).get("pocket", 0.0)))))
			printers += 1
			if bench != null:
				bench.server_add_stock(id)
			else:
				WorldRuntime.spawn_pickup(id, 1, WorldRuntime.current.global_position + Vector3.UP)
	if cash > 0:
		GameState.bank_add(cash, false)
	if printers > 0 or cash > 0:
		print("[Save] old save: %d printer(s) off a removed HQ rack to Zakaria's table, $%d to the bank" % [printers, cash])


## [param at] parsed as JSON, or null when it is missing or unreadable.
static func _read_json(at: String) -> Variant:
	if not FileAccess.file_exists(at):
		return null
	var file := FileAccess.open(at, FileAccess.READ)
	if file == null:
		return null
	return JSON.parse_string(file.get_as_text())


## Moves (or with [param copy], copies) [param at] to `<at>.<tag>-<unix>` and
## returns that name ("" when it failed).
static func _set_aside(at: String, tag: String, copy: bool = false) -> String:
	if not FileAccess.file_exists(at):
		return ""
	var aside := "%s.%s-%d" % [at, tag.validate_filename(), int(Time.get_unix_time_from_system())]
	var from := ProjectSettings.globalize_path(at)
	var to := ProjectSettings.globalize_path(aside)
	var err := DirAccess.copy_absolute(from, to) if copy else DirAccess.rename_absolute(from, to)
	if err != OK and not copy:
		err = DirAccess.copy_absolute(from, to)
	return aside if err == OK else ""


## This build's version (project `config/version`).
static func _build() -> String:
	return str(ProjectSettings.get_setting("application/config/version", ""))


## [param a] is a later dotted version than [param b] ("0.14.30" > "0.14.29").
static func _newer_build(a: String, b: String) -> bool:
	var pa := a.split(".")
	var pb := b.split(".")
	for i in maxi(pa.size(), pb.size()):
		var x := int(pa[i]) if i < pa.size() else 0
		var y := int(pb[i]) if i < pb.size() else 0
		if x != y:
			return x > y
	return false


func _write_disk() -> bool:
	if _snapshot.is_empty():
		return false
	return _write_whole(path, JSON.stringify(_snapshot, "\t"))


## Writes [param text] next to [param target] first, then renames it over
## the old file, so a crash or a kill mid-write leaves the last whole save
## instead of a cut-off one that loads as a new game. Writes in place when
## the rename fails (a file locked by another program).
static func _write_whole(target: String, text: String) -> bool:
	DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	var temp := target + TEMP_SUFFIX
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file != null:
		var stored := file.store_string(text)
		file.close()
		if stored and DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),
				ProjectSettings.globalize_path(target)) == OK:
			return true
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
	file = FileAccess.open(target, FileAccess.WRITE)
	if file == null:
		push_warning("SaveGame: could not write %s" % target)
		return false
	return file.store_string(text)


func _delete_disk() -> void:
	_finish_pending_write()
	if not FileAccess.file_exists(path):
		return
	var abs_path := ProjectSettings.globalize_path(path)
	DirAccess.remove_absolute(abs_path)


## Host, loading: an old save's undelivered dxrknet order (`household.dark_market`,
## {"pending": {item: count}}; the planner's ORDER GEAR is gone, gear is bought
## at the black market) goes back to the family bank at the planner's
## price ([method HeistCatalog.price_of]). The key is not written any more.
func _refund_gear_order(market: Variant) -> int:
	if typeof(market) != TYPE_DICTIONARY:
		return 0
	var pending: Variant = (market as Dictionary).get("pending", {})
	if typeof(pending) != TYPE_DICTIONARY:
		return 0
	var refund := 0
	for item: Variant in pending:
		refund += HeistCatalog.price_of(StringName(str(item))) * maxi(int(pending[item]), 0)
	if refund > 0:
		GameState.bank_add(refund, false)
	return refund


## Household state that outlives a session in the autoloads: taken jobs,
## owned businesses, heists, deals, turf. [Net] resets GameState, QuestLog
## and Gangs itself on host start.
func _reset_household() -> void:
	WeedDeals.reset()
	if Heists != null:
		Heists.reset()
	if HqRaid != null:
		HqRaid.reset()
	Turf.reset()
	Jobs.reset()
	Stores.reset()
	WorldEvents.reset_household()
	Unlocks.reset()
	Weather.reset()


func _reset_live_session() -> void:
	GameState.reset()
	QuestLog.reset()
	Gangs.reset()
	_reset_household()
	GameState._push_state()
	QuestLog._push_state()
	Gangs._push_state()
	CircuitNet.clear()
	RealEstate.apply_now()
	WorldRuntime.current.clear_spawned()
	WorldRuntime.current.reset_removed_scene_props()
	WorldRuntime.current.reset_moved_scene_props()
	_reset_scene_props()
	_reset_live_players()
	_props.reset()


func _reset_scene_props() -> void:
	var world := WorldRuntime.current
	if world == null:
		return
	for node: Node in world.get_tree().get_nodes_in_group(&"placed_prop"):
		if node.get_parent() == world.props_root:
			continue
		if node.has_method("reset_for_new_game"):
			node.call("reset_for_new_game")
	for node: Node in world.get_tree().get_nodes_in_group(&"world_prop"):
		if node.has_method("reset_for_new_game"):
			node.call("reset_for_new_game")
	for node: Node in world.get_tree().get_nodes_in_group(Vehicle.GROUP):
		if node.has_method("reset_for_new_game"):
			node.call("reset_for_new_game")


func _reset_live_players() -> void:
	var world := WorldRuntime.current
	if world == null:
		return
	for node: Node in world.players_root.get_children():
		var player := node as Player
		if player != null:
			player.reset_for_new_game()


func _migrate_legacy_save() -> void:
	if not FileAccess.file_exists(LEGACY_PATH):
		return
	if FileAccess.file_exists(slot_path(1)):
		return
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(SAVES_DIR))
	var from_abs := ProjectSettings.globalize_path(LEGACY_PATH)
	var to_abs := ProjectSettings.globalize_path(slot_path(1))
	var err := DirAccess.rename_absolute(from_abs, to_abs)
	if err != OK:
		var src := FileAccess.open(LEGACY_PATH, FileAccess.READ)
		if src == null:
			return
		var dst := FileAccess.open(slot_path(1), FileAccess.WRITE)
		if dst == null:
			return
		dst.store_string(src.get_as_text())
		DirAccess.remove_absolute(from_abs)
	_inject_slot_name(slot_path(1), _legacy_slot_name(slot_path(1)))
	print("[Save] migrated household.json to slot 1")


func _restore_last_slot() -> void:
	if GameConfig != null and is_slot_index(GameConfig.save_slot) \
			and FileAccess.file_exists(slot_path(GameConfig.save_slot)):
		select_slot(GameConfig.save_slot, "", false)
		return
	for i in range(1, SLOT_COUNT + 1):
		if FileAccess.file_exists(slot_path(i)):
			select_slot(i, "", false)
			return


func _legacy_slot_name(slot: String) -> String:
	var parsed := _read_json_dict(slot)
	var named := String(parsed.get("slot_name", "")).strip_edges()
	if named != "":
		return named
	named = _first_display_name(parsed)
	return named if named != "" else "Household"


func _inject_slot_name(slot: String, name: String) -> void:
	var parsed := _read_json_dict(slot)
	if parsed.is_empty():
		return
	if String(parsed.get("slot_name", "")).strip_edges() != "":
		return
	parsed["slot_name"] = name
	var file := FileAccess.open(slot, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(parsed, "\t"))


func _read_json_dict(file_path: String) -> Dictionary:
	if not FileAccess.file_exists(file_path):
		return {}
	var file := FileAccess.open(file_path, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return parsed as Dictionary


func _first_display_name(parsed: Dictionary) -> String:
	var blob := _local_or_first_player(parsed)
	return String(blob.get("display_name", "")).strip_edges()


func _local_or_first_player(parsed: Dictionary) -> Dictionary:
	var players: Variant = parsed.get("players", {})
	if typeof(players) != TYPE_DICTIONARY:
		return {}
	var book: Dictionary = players
	var account := ""
	if GameConfig != null:
		account = GameConfig.account_id
	if account != "" and book.has(account) and typeof(book[account]) == TYPE_DICTIONARY:
		return book[account]
	if book.size() >= 1:
		var only: Variant = book.values()[0]
		if typeof(only) == TYPE_DICTIONARY:
			return only
	return {}


func _money_from_snapshot(parsed: Dictionary) -> Dictionary:
	var cash := 0
	var bank := 0
	var household: Variant = parsed.get("household", {})
	if typeof(household) == TYPE_DICTIONARY:
		bank += maxi(0, int((household as Dictionary).get("bank", 0)))
	var players: Variant = parsed.get("players", {})
	if typeof(players) != TYPE_DICTIONARY:
		return {"cash": cash, "bank": bank}
	for key: Variant in players:
		var blob: Variant = players[key]
		if typeof(blob) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = blob
		bank += maxi(0, int(row.get("bank", 0)))
		var inv: Variant = row.get("inventory", [])
		if typeof(inv) != TYPE_ARRAY:
			continue
		for slot: Variant in inv:
			if typeof(slot) != TYPE_DICTIONARY:
				continue
			var item: Dictionary = slot
			if String(item.get("id", "")) == String(GameState.CASH_ID):
				cash += maxi(0, int(item.get("count", 0)))
	return {"cash": cash, "bank": bank}


func _id_from_name(node_name: String, prefix: String) -> int:
	if node_name.begins_with(prefix):
		return node_name.substr(prefix.length()).to_int()
	return -1


func _slots_to_json(slots: Array) -> Array:
	var out: Array = []
	for slot: Variant in slots:
		if typeof(slot) != TYPE_DICTIONARY or (slot as Dictionary).is_empty():
			out.append({})
			continue
		var s: Dictionary = slot
		var row := {"id": String(s.get("id", "")), "count": int(s.get("count", 0))}
		# Per-unit fields [method Inventory.from_save_array] reads back: armor
		# wear, pan contents, water can level / drill jobs (an unpaid tag is
		# not kept).
		for key: String in [Inventory.WEAR_KEY, "contents"] + Inventory.INSTANCE_KEYS:
			if s.has(key):
				row[key] = s[key]
		out.append(row)
	return out


func _vec3_to_json(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


func _vec3(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	if typeof(value) != TYPE_ARRAY:
		return Vector3.ZERO
	var a: Array = value
	if a.size() < 3:
		return Vector3.ZERO
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


func _xform_to_json(t: Transform3D) -> Array:
	return [
		t.origin.x, t.origin.y, t.origin.z,
		t.basis.x.x, t.basis.x.y, t.basis.x.z,
		t.basis.y.x, t.basis.y.y, t.basis.y.z,
		t.basis.z.x, t.basis.z.y, t.basis.z.z,
	]


func _xform(value: Variant) -> Transform3D:
	if value is Transform3D:
		return value
	if typeof(value) != TYPE_ARRAY:
		return Transform3D.IDENTITY
	var a: Array = value
	if a.size() < 12:
		return Transform3D.IDENTITY
	var origin := Vector3(float(a[0]), float(a[1]), float(a[2]))
	var basis := Basis(
		Vector3(float(a[3]), float(a[4]), float(a[5])),
		Vector3(float(a[6]), float(a[7]), float(a[8])),
		Vector3(float(a[9]), float(a[10]), float(a[11])))
	return Transform3D(basis, origin)
