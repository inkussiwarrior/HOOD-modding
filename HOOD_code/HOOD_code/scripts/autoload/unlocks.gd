extends Node

## Autoload: Unlocks
##
## The household's reward sequence: features the crew earns as it plays
## ([UnlockCatalog]). The host checks every row's `when` ([method Story.check])
## whenever quests, gangs, heists, money or turf change, stores the ones that
## passed (an unlock is sticky), saves them under `household.unlocks`, and
## replicates them to every peer and late joiner. A household wipe clears them.
##
## [signal feature_unlocked] fires on every peer exactly once, at the moment
## the host unlocks a feature live. Unlocks that are only discovered are stored
## silently and fire [signal unlocks_changed] alone: loading a save (and the
## first [constant SETTLE_MS] after a load or reset), a late-join sync, and
## [method QuestLog.dev_finish_story] (dev / smoke), which calls
## [method refresh] with `announce = false`.
##
## This layer gates the Mission Planner tiles, which had no lock of their
## own, and every ranked MISSIONS job (the `mission_<id>` rows,
## [method UnlockCatalog.mission_row]: open once the household reaches the
## job's Kastel rank); the server paths behind them read [method lock_reason]
## ([method Heists.heist_lock_reason], [method Heists.perk_blocker],
## [method RealEstate.purchase_blocker],
## [method Turf.buy_blocker]). Every other row only announces a gate that
## another system already owns.
##
## A live unlock waits while [Gangs] still holds a respect popup back
## ([method Gangs.respect_toast_pending]) and runs once it settled
## ([signal Gangs.respect_toast_settled]: after the popup, or when the burst
## nets to nothing or a wipe drops it), so the
## HUD plays KASTEL RESPECT and PROMOTED before the UNLOCKED cards that rank
## opened.

## Every peer, once per feature, when the host unlocks it live.
signal feature_unlocked(id: StringName, row: Dictionary)
## Every peer, on any change (live unlock, load, sync, reset).
signal unlocks_changed

const Catalog := preload("res://scripts/unlocks/unlock_catalog.gd")
## After a reset or a load, newly passing rows are stored without a card for
## this long (msec), so state that settles a frame late does not announce.
const SETTLE_MS := 2000
## Seconds between host re-checks while a session is live, for conditions no
## signal covers (a jar landing in a pocket).
const POLL_SECONDS := 2.0

var _unlocked: Dictionary = {} ## String id -> true
var _queued := false
var _quiet_until_ms := 0
var _poll_left := POLL_SECONDS


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_hook_systems.call_deferred()


func _process(delta: float) -> void:
	# The title-screen world runs offline as its own server: no household
	# ticks there (orders, spawns, polls) between sessions.
	if WorldRuntime.current == null or not Net.is_online() or not NetUtil.is_server(self):
		return
	_poll_left -= delta
	if _poll_left > 0.0:
		return
	_poll_left = POLL_SECONDS
	if _unlocked.size() < Catalog.ids().size():
		refresh()


func _hook_systems() -> void:
	if Net != null and Net.has_signal("peer_ready") and not Net.peer_ready.is_connected(_on_peer_ready):
		Net.peer_ready.connect(_on_peer_ready)
	if SaveGame != null and SaveGame.has_signal("household_wiped") \
			and not SaveGame.household_wiped.is_connected(reset):
		SaveGame.household_wiped.connect(reset)
	var sources: Array[Signal] = [QuestLog.quests_changed, GameState.state_synced]
	if Gangs != null:
		sources.append(Gangs.gangs_changed)
	if Heists != null:
		sources.append(Heists.heists_changed)
	if Turf != null:
		sources.append(Turf.turf_changed)
	if Stores != null:
		sources.append(Stores.stores_changed)
	for source: Signal in sources:
		if not source.is_connected(_queue_refresh):
			source.connect(_queue_refresh)
	if Gangs != null and not Gangs.respect_toast_settled.is_connected(_queue_refresh):
		Gangs.respect_toast_settled.connect(_queue_refresh)


# --------------------------------------------------------------------------
# Queries (every peer)
# --------------------------------------------------------------------------

## Ids the catalog does not know are never gated.
func is_unlocked(id: StringName) -> bool:
	return not Catalog.has_row(id) or _unlocked.has(String(id))


func row(id: StringName) -> Dictionary:
	return Catalog.row(id).duplicate(true)


## The locked hint, or "" once unlocked.
func lock_reason(id: StringName) -> String:
	if is_unlocked(id):
		return ""
	var why := String(Catalog.row(id).get("reason", ""))
	# TRANSLATORS: a feature not unlocked yet. The same line is a locked door's toast, so pick a word that fits both.
	return why if not why.is_empty() else "Locked."


## Every id in reward order.
func ids() -> Array[StringName]:
	return Catalog.ids()


## Every ranked MISSIONS job is open (rank reached or the dev unlock).
func all_missions_unlocked() -> bool:
	for id: StringName in Catalog.mission_ids():
		if not _unlocked.has(String(id)):
			return false
	return true


## Unlocked ids in reward order.
func unlocked_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in Catalog.ids():
		if _unlocked.has(String(id)):
			out.append(id)
	return out


# --------------------------------------------------------------------------
# Server
# --------------------------------------------------------------------------

func _queue_refresh() -> void:
	if _queued or not NetUtil.is_server(self):
		return
	_queued = true
	refresh.call_deferred()


## Host: store every row whose `when` passes now. [param announce] false
## stores them silently (no [signal feature_unlocked]).
func refresh(announce: bool = true) -> void:
	_queued = false
	if not NetUtil.is_server(self):
		return
	if Time.get_ticks_msec() < _quiet_until_ms:
		announce = false
	elif announce and Gangs != null and Gangs.respect_toast_pending():
		# The respect card goes first; respect_toast_settled comes back.
		return
	var fresh: Array[StringName] = []
	for id: StringName in Catalog.ids():
		if _unlocked.has(String(id)):
			continue
		var when: Dictionary = Catalog.row(id).get("when", {})
		if when.is_empty() or not Story.check(when, get_tree()):
			continue
		_unlocked[String(id)] = true
		fresh.append(id)
	if fresh.is_empty():
		return
	if not announce:
		unlocks_changed.emit()
		_push_state()
		return
	for id: StringName in fresh:
		_announce(id)


## Host (Debug > Unlock All Missions, smoke, captures): every ranked MISSIONS
## job opens silently, whatever the rank. Saved and replicated like a rank
## unlock; the other rows are left alone.
func dev_unlock_missions() -> void:
	if not NetUtil.is_server(self):
		return
	for id: StringName in Catalog.mission_ids():
		_unlocked[String(id)] = true
	unlocks_changed.emit()
	_push_state()


## Host, dev and smoke: every row unlocked silently.
func dev_unlock_all() -> void:
	if not NetUtil.is_server(self):
		return
	for id: StringName in Catalog.ids():
		_unlocked[String(id)] = true
	unlocks_changed.emit()
	_push_state()


func reset() -> void:
	_unlocked.clear()
	_quiet_until_ms = Time.get_ticks_msec() + SETTLE_MS
	unlocks_changed.emit()
	_push_state()


func _announce(id: StringName) -> void:
	_on_unlocked(String(id))
	if multiplayer.multiplayer_peer != null:
		_rpc_unlocked.rpc(String(id))


@rpc("authority", "call_remote", "reliable")
func _rpc_unlocked(id: String) -> void:
	_on_unlocked(id)


func _on_unlocked(id: String) -> void:
	if not Catalog.has_row(StringName(id)):
		return
	_unlocked[id] = true
	unlocks_changed.emit()
	feature_unlocked.emit(StringName(id), row(StringName(id)))


# --------------------------------------------------------------------------
# Plumbing
# --------------------------------------------------------------------------

func to_save_dict() -> Dictionary:
	var out: Array = []
	for id: StringName in unlocked_ids():
		out.append(String(id))
	return {"ids": out}


## Ids the catalog no longer knows are dropped. On the host, rows that already
## pass (an older save from before a row existed) are added silently.
func from_save_dict(data: Dictionary) -> void:
	_unlocked.clear()
	var raw: Variant = data.get("ids", [])
	if raw is Array:
		for value: Variant in raw:
			var id := str(value).strip_edges()
			if Catalog.has_row(StringName(id)):
				_unlocked[id] = true
	unlocks_changed.emit()


## Host, from [method SaveGame.load_from_disk] once every other household
## system has loaded.
func load_household(data: Dictionary) -> void:
	from_save_dict(data)
	_quiet_until_ms = Time.get_ticks_msec() + SETTLE_MS
	refresh(false)
	_push_state()


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1 or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc_id(peer_id, to_save_dict())


func _push_state() -> void:
	if not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc(to_save_dict())


@rpc("authority", "call_remote", "reliable")
func _apply_state(data: Dictionary) -> void:
	from_save_dict(data)
