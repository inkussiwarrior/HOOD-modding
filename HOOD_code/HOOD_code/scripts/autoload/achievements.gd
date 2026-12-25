extends Node

## Autoload: Achievements
##
## Steam achievements. Every row lives in [constant CATALOG]; the api names
## are the ones set up in Steamworks (app 5165390), used verbatim.
##
## Achievements belong to each player's own Steam account, while gameplay is
## server-authoritative. So the host spots the event and tells the right peer
## ([method server_count], [method server_unlock], [method server_unlock_all]);
## each peer keeps its own progress and unlocks on its own Steam.
##
## Two kinds of rows:
##   state     a household fact, a [method Story.check] condition (`when`).
##             The host polls them every [constant POLL_SECONDS]; one that
##             turns true goes to every connected player, and a peer whose
##             world loads ([signal Net.peer_ready]) gets every row that is
##             true right then. A save that already qualifies unlocks on load.
##   counter   a lifetime number (`stat`) that reaches `target`. The host
##             credits the peer who did it (kills, body searches, printer
##             cash) or every connected player (household earnings).
##
## Local state (unlocked api names, lifetime counters) is per player profile,
## not per household save: `user://achievements.cfg`, one section per
## [method GameConfig.ensure_account_id] (`steam:<id64>` when Steam is logged
## in). Unlocked rows are never locked again, and counters only move on live
## events, so a reload never counts twice.
##
## Steam is only called when Steam is running and logged on, outside headless
## runs, `--smoke-test` and editor builds (`--steam-achievements` after `--`
## allows it in an editor build for a dev check). Otherwise every call is a
## no-op that keeps the local state; anything unlocked offline is pushed to
## Steam the next time it is reachable. Tests swap Steam for a shim with
## [method use_backend].

## This peer unlocked [param api] (once per profile).
signal unlocked(api: StringName)
## A lifetime counter on this peer moved.
signal progressed(stat: StringName, value: int)

const STATE := &"state"
const COUNTER := &"counter"

## Lifetime counters.
const STAT_HARBOUR_KILLS := &"harbour_kills"
const STAT_BODIES_SEARCHED := &"bodies_searched"
const STAT_PRINTER_CASH := &"printer_cash"
const STAT_EARNED := &"earned"

const CATALOG: Array[Dictionary] = [
	{"api": &"ACH_RENT_IS_DUE", "kind": STATE, "when": {"kind": &"rent_paid"}},
	{"api": &"ACH_STASH_AND_DASH", "kind": STATE, "when": {"kind": &"heists_done", "count": 1}},
	{"api": &"ACH_PAPER_FACTORY", "kind": STATE, "when": {"kind": &"printers_running", "count": 10}},
	{"api": &"ACH_MONEY_GO_BRRR", "kind": COUNTER, "stat": STAT_PRINTER_CASH, "target": 25000},
	{"api": &"ACH_BROOKHATTEN_BELONGS_TO_US", "kind": STATE, "when": {"kind": &"turf_all"}},
	{"api": &"ACH_FIVE_FIGURES", "kind": COUNTER, "stat": STAT_EARNED, "target": 10000},
	{"api": &"ACH_PIGGY_BANK", "kind": STATE, "when": {"kind": &"bank_at_least", "amount": 100000}},
	{"api": &"ACH_LOW_TIDE", "kind": COUNTER, "stat": STAT_HARBOUR_KILLS, "target": 100},
	{"api": &"ACH_KLEPTOMANIAC", "kind": COUNTER, "stat": STAT_BODIES_SEARCHED, "target": 100},
]

const FILE := "user://achievements.cfg"
## Host re-checks the state rows this often while a session is live.
const POLL_SECONDS := 2.0
## Counters are written this long after they last moved (an unlock writes at once).
const SAVE_DELAY := 3.0
## Steam refused a set (stats not in yet): try again this often.
const STEAM_RETRY := 5.0

## Where the profile is kept; "" keeps it in memory only (smoke).
var persist_path := FILE
## Smoke: remote deliveries land here as [peer, method, args] instead of RPCs.
var test_outbox: Variant = null

var _profile := ""
var _unlocked: Dictionary = {} ## String api -> true
var _counters: Dictionary = {} ## String stat -> int
var _backend: Object = null
var _backend_set := false
var _steam_allowed := false
var _steam_pending: Dictionary = {} ## String api -> true, not on Steam yet
var _steam_retry := 0.0
var _dirty := false
var _save_left := 0.0
var _poll_left := POLL_SECONDS
var _passing: Dictionary = {} ## host: String api -> true, state rows true at the last poll


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var args := OS.get_cmdline_user_args()
	var smoke := args.has("--smoke-test")
	if smoke:
		persist_path = ""
	_steam_allowed = not smoke and DisplayServer.get_name() != "headless" \
			and (not OS.has_feature("editor") or args.has("--steam-achievements"))
	_hook.call_deferred()


func _hook() -> void:
	if Net != null:
		if not Net.peer_ready.is_connected(_on_peer_ready):
			Net.peer_ready.connect(_on_peer_ready)
		if not Net.session_started.is_connected(_on_session_started):
			Net.session_started.connect(_on_session_started)
		if not Net.session_ended.is_connected(_on_session_ended):
			Net.session_ended.connect(_on_session_ended)
	if SaveGame != null and not SaveGame.household_wiped.is_connected(server_reset):
		SaveGame.household_wiped.connect(server_reset)
	if GameState != null and not GameState.bill_paid.is_connected(_on_bill_paid):
		GameState.bill_paid.connect(_on_bill_paid)
	if _profile.is_empty():
		load_profile()


func _process(delta: float) -> void:
	if _dirty:
		_save_left -= delta
		if _save_left <= 0.0:
			_save()
	if not _steam_pending.is_empty():
		_steam_retry -= delta
		if _steam_retry <= 0.0:
			_flush_steam()
	# The title-screen world runs offline as its own server: no household
	# ticks there (orders, spawns, polls) between sessions.
	if WorldRuntime.current == null or not Net.is_online() or not NetUtil.is_server(self):
		return
	_poll_left -= delta
	if _poll_left > 0.0:
		return
	_poll_left = POLL_SECONDS
	server_check_states()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		if _dirty:
			_save()


# --------------------------------------------------------------------------
# Catalog
# --------------------------------------------------------------------------

static func row(api: StringName) -> Dictionary:
	for entry: Dictionary in CATALOG:
		if StringName(entry["api"]) == api:
			return entry
	return {}


static func ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for entry: Dictionary in CATALOG:
		out.append(StringName(entry["api"]))
	return out


## The counter an api name or stat id stands for, or &"".
static func stat_of(api_or_stat: StringName) -> StringName:
	for entry: Dictionary in CATALOG:
		if entry["kind"] != COUNTER:
			continue
		if StringName(entry["api"]) == api_or_stat or StringName(entry["stat"]) == api_or_stat:
			return StringName(entry["stat"])
	return &""


# --------------------------------------------------------------------------
# This peer (every peer)
# --------------------------------------------------------------------------

func is_unlocked(api: StringName) -> bool:
	return _unlocked.has(String(api))


func counter(api_or_stat: StringName) -> int:
	return int(_counters.get(String(stat_of(api_or_stat)), 0))


func profile() -> String:
	return _profile


## Unlocks [param api] on this peer's profile and Steam. False when it is
## unknown or already unlocked.
func unlock(api: StringName) -> bool:
	if row(api).is_empty() or _unlocked.has(String(api)):
		return false
	_unlocked[String(api)] = true
	_save()
	_steam_pending[String(api)] = true
	_flush_steam()
	unlocked.emit(api)
	return true


## Adds [param amount] to a lifetime counter (an api name or its stat id) on
## this peer and unlocks the row on reaching the target. No Steam progress
## popup on the way: Steam's overlay drew it like an unlock (every $1000
## earned popped ACH_FIVE_FIGURES), so only a real unlock shows. Returns the
## new value.
func add_progress(api_or_stat: StringName, amount: int = 1) -> int:
	var stat := stat_of(api_or_stat)
	if stat == &"" or amount <= 0:
		return counter(stat)
	var before := int(_counters.get(String(stat), 0))
	var after := before + amount
	_counters[String(stat)] = after
	_dirty = true
	_save_left = SAVE_DELAY
	for entry: Dictionary in CATALOG:
		if entry["kind"] != COUNTER or StringName(entry["stat"]) != stat:
			continue
		var api := StringName(entry["api"])
		if _unlocked.has(String(api)):
			continue
		if after >= int(entry["target"]):
			unlock(api)
	progressed.emit(stat, after)
	return after


## Loads a profile ([param key] defaults to this machine's account id). Rows
## unlocked while Steam was away are queued for Steam again.
func load_profile(key: String = "") -> void:
	if _dirty and not _profile.is_empty():
		_save()
	_profile = key if not key.is_empty() else _account_key()
	_unlocked.clear()
	_counters.clear()
	_steam_pending.clear()
	_dirty = false
	if not persist_path.is_empty():
		var cfg := ConfigFile.new()
		if cfg.load(persist_path) == OK:
			for api: Variant in cfg.get_value(_profile, "unlocked", []):
				if not row(StringName(str(api))).is_empty():
					_unlocked[str(api)] = true
			var saved: Variant = cfg.get_value(_profile, "counters", {})
			if saved is Dictionary:
				for stat: Variant in saved:
					if stat_of(StringName(str(stat))) != &"":
						_counters[str(stat)] = maxi(0, int(saved[stat]))
	var steam := _steam()
	for api: String in _unlocked:
		if steam == null or not _steam_has(steam, api):
			_steam_pending[api] = true
	_flush_steam()


## Swaps the Steam calls for [param shim] (smoke), or back to the real
## Steam with null. The shim answers the GodotSteam calls used here:
## setAchievement, storeStats, indicateAchievementProgress, getAchievement.
func use_backend(shim: Object, use_shim: bool = true) -> void:
	_backend = shim
	_backend_set = use_shim and shim != null


## Dev: clears [param api] here and on Steam (Steam.clearAchievement +
## storeStats), so a quick check does not leave it on the account.
func dev_clear(api: StringName) -> void:
	_unlocked.erase(String(api))
	_steam_pending.erase(String(api))
	_save()
	var steam := _steam()
	if steam != null:
		steam.call(&"clearAchievement", String(api))
		steam.call(&"storeStats")


# --------------------------------------------------------------------------
# Host
# --------------------------------------------------------------------------

## Host: [param amount] on a lifetime counter for player [param peer].
func server_count(peer: int, stat: StringName, amount: int = 1) -> void:
	if not NetUtil.is_server(self) or peer <= 0 or amount <= 0 or stat_of(stat) == &"":
		return
	_deliver(peer, &"_rpc_count", [stat, amount])


## Host: [param amount] on a lifetime counter for every connected player.
func server_count_all(stat: StringName, amount: int = 1) -> void:
	if not NetUtil.is_server(self) or amount <= 0:
		return
	for peer: int in player_peers():
		server_count(peer, stat, amount)


func server_unlock(peer: int, api: StringName) -> void:
	if not NetUtil.is_server(self) or peer <= 0 or row(api).is_empty():
		return
	_deliver(peer, &"_rpc_unlock", [api])


func server_unlock_all(api: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	for peer: int in player_peers():
		server_unlock(peer, api)


## Host: state rows that turned true since the last check go to everyone.
func server_check_states() -> void:
	if not NetUtil.is_server(self):
		return
	for entry: Dictionary in CATALOG:
		if entry["kind"] != STATE:
			continue
		var api := StringName(entry["api"])
		if Story.check(entry["when"], get_tree()):
			if not _passing.has(String(api)):
				_passing[String(api)] = true
				server_unlock_all(api)
		else:
			_passing.erase(String(api))


## Host: forget which state rows were true, so the next check sends them again.
func server_reset() -> void:
	_passing.clear()
	_poll_left = POLL_SECONDS


## Host: the local peer plus every connected one and every player body.
func player_peers() -> Array[int]:
	var out: Array[int] = [_local_peer()]
	if multiplayer.multiplayer_peer != null:
		for peer: int in multiplayer.get_peers():
			if not out.has(peer):
				out.append(peer)
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and player.peer_id > 0 and not out.has(player.peer_id):
			out.append(player.peer_id)
	return out


func _on_peer_ready(peer: int) -> void:
	if not NetUtil.is_server(self):
		return
	for entry: Dictionary in CATALOG:
		if entry["kind"] == STATE and Story.check(entry["when"], get_tree()):
			server_unlock(peer, StringName(entry["api"]))


## Host: the rent just went through (any payer, any path: phone, bill
## collector, F3). ACH_RENT_IS_DUE goes out now, not on the next poll.
func _on_bill_paid(_index: int, _tier: int) -> void:
	if NetUtil.is_server(self):
		server_check_states()


func _on_session_started() -> void:
	server_reset()
	# The account id is final once a session runs (Steam or --account-id).
	if _account_key() != _profile:
		load_profile()


func _on_session_ended(_reason: String) -> void:
	server_reset()
	if _dirty:
		_save()


func _deliver(peer: int, method: StringName, args: Array) -> void:
	if peer == _local_peer():
		callv(method, args)
		return
	if test_outbox is Array:
		(test_outbox as Array).append([peer, method, args])
		return
	if multiplayer.multiplayer_peer == null or not multiplayer.get_peers().has(peer):
		return
	match method:
		&"_rpc_count":
			_rpc_count.rpc_id(peer, args[0], args[1])
		&"_rpc_unlock":
			_rpc_unlock.rpc_id(peer, args[0])


@rpc("authority", "call_remote", "reliable")
func _rpc_count(stat: StringName, amount: int) -> void:
	add_progress(stat, clampi(amount, 0, 1000000))


@rpc("authority", "call_remote", "reliable")
func _rpc_unlock(api: StringName) -> void:
	unlock(api)


# --------------------------------------------------------------------------
# Steam and disk
# --------------------------------------------------------------------------

func _steam() -> Object:
	if _backend_set:
		return _backend
	if not _steam_allowed or Net == null or not Net.steam_available():
		return null
	return Engine.get_singleton(&"Steam") if Engine.has_singleton(&"Steam") else null


func _steam_has(steam: Object, api: String) -> bool:
	var got: Variant = steam.call(&"getAchievement", api)
	return got is Dictionary and bool((got as Dictionary).get("achieved", false))


func _flush_steam() -> void:
	_steam_retry = STEAM_RETRY
	if _steam_pending.is_empty():
		return
	var steam := _steam()
	if steam == null:
		return
	var set_now: Array[String] = []
	for api: String in _steam_pending.keys():
		if bool(steam.call(&"setAchievement", api)):
			set_now.append(api)
	# A set only reaches the account (and pops) once storeStats takes it: a
	# refused store keeps the rows pending, so the next retry stores again.
	if not set_now.is_empty() and bool(steam.call(&"storeStats")):
		for api: String in set_now:
			_steam_pending.erase(api)


func _save() -> void:
	_dirty = false
	if persist_path.is_empty() or _profile.is_empty():
		return
	# Re-read first: another local process (--account-id) may own a section.
	var cfg := ConfigFile.new()
	cfg.load(persist_path)
	cfg.set_value(_profile, "unlocked", _unlocked.keys())
	cfg.set_value(_profile, "counters", _counters.duplicate())
	cfg.save(persist_path)


func _account_key() -> String:
	return GameConfig.ensure_account_id() if GameConfig != null else "local"


func _local_peer() -> int:
	return Net.local_id() if Net != null else 1
