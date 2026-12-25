extends Node

## Autoload: Net
##
## Listen-server session management. The host is peer 1 and is also a player.
## Solo and smoke tests use local ENet. Hosting from the menu uses Steam when
## it is logged in so friends can join from the overlay with no IP or port.
## The host picks the lobby type: FRIENDS ONLY (default) or PUBLIC, which
## Steam's lobby search lists for every HOOD player ([method request_public_sessions]).

signal session_started          ## Local peer is live; the world should load.
signal session_ended(reason: String)
signal connection_failed(reason: String)
## A join is on its way (JOIN BY IP, FIND SESSIONS, a Steam invite): [Boot]
## puts the loading card up until the player is live.
signal join_started
signal peer_list_changed
signal peer_ready(peer_id: int)     ## Server-side: this peer's world is loaded.
signal peer_left(peer_id: int)
## Server-side: this ready peer says it still has no body ([method nudge_host]).
signal peer_waiting(peer_id: int)
## Lobby head-count and a one-shot ping estimate for a friend's open session.
signal friend_session_updated(lobby_id: int, players: int, ping_ms: int)
## Answer to [method request_public_sessions]: rows of
## { "lobby", "name", "players", "slots", "ping" } (ping -1 when unknown).
signal public_sessions_listed(rows: Array)
## A session was refused over its mods (before or after connecting): the Mods
## window opens on what to get, update or turn off. [param join] is how to
## get back in ({lobby} or {address, port}), [param diff] a
## [method HoodMods.compare] result.
signal mods_needed(join: Dictionary, diff: Dictionary)
## A mod's message arrived ([method send_mod_message]; `hood.net`). On the
## host [param from_id] is the sending client (from the transport, never the
## data); on a client it is always the host (1).
signal mod_message(from_id: int, mod_id: String, channel: String, data: Variant)

const DEFAULT_PORT := 27015
const MAX_PLAYERS := 8
const GAME_TAG := "debt_scrap"
## Most rows the public lobby search asks Steam for.
const PUBLIC_SEARCH_MAX := 50
## A connection only drops after this long without hearing back (Steam's own
## default is 10 s, ENet's 5-30 s). A host hitch (a save, a big load, the
## window being dragged) used to throw clients out.
const STEAM_TIMEOUT_CONNECTED_MS := 30000
const STEAM_TIMEOUT_INITIAL_MS := 20000
## Steam's reliable send queue (default 512 KB). A late joiner's catch-up
## burst (every prop pose, door, storage snapshot) could fill it.
const STEAM_SEND_BUFFER := 4 * 1024 * 1024
const ENET_TIMEOUT_LIMIT := 64
const ENET_TIMEOUT_MIN_MS := 20000
const ENET_TIMEOUT_MAX_MS := 45000

enum Mode { OFFLINE, HOST, CLIENT }
enum Transport { ENET, STEAM }

var mode: Mode = Mode.OFFLINE
var transport: Transport = Transport.ENET
## peer_id -> { "name": String, "ready": bool, "slot": int }. `slot` is the
## player's colour slot for the session ([method color_slot]).
var peers: Dictionary = {}
var local_player_name: String = "Tenant"
var last_error: String = ""
var steam_lobby_id: int = 0
## The hosted Steam lobby is PUBLIC (in every HOOD player's lobby search)
## rather than FRIENDS ONLY. Set by [method host_steam] / [method set_lobby_public].
var lobby_public := false
## This listen server is a plain SOLO game ([method play_solo], `--solo`):
## nobody else can join, so nothing asks about a crew. Cleared by [method leave].
var solo_session := false

var _ready_peers: Dictionary = {}
## Host: peer ids whose tenant came back on a newer connection
## ([method _retire_stale_account]); their late disconnect is quiet.
var _superseded: Dictionary = {}
var _steam_hosting := false
var _pending_steam_join_lobby: int = 0
## A lobby join given up before Steam answered ([method give_up_join]).
var _abandoned_lobby: int = 0
var _steam_max_players: int = MAX_PLAYERS
## Lobbies the Play window asked for a player-count / ping snapshot of.
var _watched_lobbies: Dictionary = {}
var _relay_ready := false
var _steam_tuned := false
## Why Steam last closed a connection ("" when it did not say).
var _last_drop_reason := ""
## Host setting from the PLAY window: players can hurt each other. Only the
## server reads it (it applies all damage).
var friendly_fire := true
## Seconds between the host's ping rounds.
const PING_SECONDS := 2.0
## Host: the peer table changed since the last ping round (it sends the whole
## table then; otherwise only the pings).
var _peers_dirty := false
## Host: peers whose [method _rpc_client_ready] was taken (one per link).
var _claimed: Dictionary = {}
var _ping_left := 0.0
## The host kicked this client; the next disconnect says so.
var _kicked := false
## Host: peers whose Steam version entry was missing once ([method _refuse_other_version]).
var _version_rechecked: Dictionary = {}
const VERSION_RECHECK_SECONDS := 4.0
const VERSION_MISMATCH := "Can't join: the host has version %s and you have %s. Restart Steam so you both get the latest update."


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	_bind_steam()


## Closing the window as a client says goodbye first (the pause Quit does
## too), so the host saves this tenant and drops the body at once on any
## transport, not when the link times out.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and mode == Mode.CLIENT:
		leave("")


func _process(delta: float) -> void:
	if ClassDB.class_exists("Steam"):
		Steam.run_callbacks()
	if is_server() and is_online() and multiplayer.multiplayer_peer != null:
		_ping_left -= delta
		if _ping_left <= 0.0:
			_ping_left = PING_SECONDS
			_ping_round()


# --------------------------------------------------------------------------
# Ping and kick (the pause menu's player list)
# --------------------------------------------------------------------------

## Host: times a round trip to every client, then shares the last results in
## the peer list (`peers[id]["ping"]`, ms; the host is 0).
func _ping_round() -> void:
	if peers.has(1):
		peers[1]["ping"] = 0
	var now := Time.get_ticks_msec()
	for id: int in peers:
		if id != 1:
			_rpc_ping.rpc_id(id, now)
	if peers.size() > 1:
		if _peers_dirty:
			# Someone connected or left since the last round: the whole table.
			_rpc_sync_peers.rpc(peers)
		else:
			# The usual round: only the numbers, and not on the reliable channel.
			var ids := PackedInt32Array()
			var ms := PackedInt32Array()
			for id: int in peers:
				ids.append(id)
				ms.append(int((peers[id] as Dictionary).get("ping", -1)))
			_rpc_pings.rpc(ids, ms)
	_peers_dirty = false
	peer_list_changed.emit()


@rpc("authority", "call_remote", "unreliable")
func _rpc_pings(ids: PackedInt32Array, ms: PackedInt32Array) -> void:
	if ids.size() != ms.size():
		return
	for i: int in ids.size():
		if peers.has(ids[i]):
			peers[ids[i]]["ping"] = ms[i]
	peer_list_changed.emit()


@rpc("authority", "call_remote", "unreliable")
func _rpc_ping(sent: int) -> void:
	_rpc_pong.rpc_id(1, sent)


@rpc("any_peer", "call_remote", "unreliable")
func _rpc_pong(sent: int) -> void:
	if not is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if peers.has(id):
		peers[id]["ping"] = maxi(0, Time.get_ticks_msec() - sent)


## Last measured round trip to [param id] in ms, or -1 before the first one.
func peer_ping(id: int) -> int:
	if id == 1 and is_server():
		return 0
	return int((peers.get(id, {}) as Dictionary).get("ping", -1))


## Host only: drops [param id] from the session. They are told why first.
func kick(id: int) -> void:
	if not is_server() or id == 1 or not peers.has(id) or multiplayer.multiplayer_peer == null:
		return
	print("[Net] kicking peer %d (%s)" % [id, peer_name(id)])
	_rpc_kicked.rpc_id(id)
	_drop_soon(id)


## Host: closes peer [param id]'s link once the RPC just sent has gone out.
func _drop_soon(id: int, seconds: float = 0.25) -> void:
	get_tree().create_timer(seconds).timeout.connect(func() -> void:
		if multiplayer.multiplayer_peer != null and peers.has(id):
			multiplayer.multiplayer_peer.disconnect_peer(id))


@rpc("authority", "call_remote", "reliable")
func _rpc_kicked() -> void:
	_kicked = true


func _bind_steam() -> void:
	if not ClassDB.class_exists("Steam"):
		return
	Steam.lobby_created.connect(_on_steam_lobby_created)
	Steam.lobby_joined.connect(_on_steam_lobby_joined)
	Steam.join_requested.connect(_on_steam_join_requested)
	Steam.join_game_requested.connect(_on_steam_join_game_requested)
	Steam.lobby_data_update.connect(_on_lobby_data_update)
	if Steam.has_signal(&"lobby_match_list"):
		Steam.lobby_match_list.connect(_on_lobby_match_list)
	if Steam.has_signal(&"network_connection_status_changed"):
		Steam.network_connection_status_changed.connect(_on_steam_connection_status)
	_ensure_relay_access()
	call_deferred("_consume_steam_launch_invite")


## Global Steam networking knobs; set once, before the first connection.
func _tune_steam_networking() -> void:
	if _steam_tuned or not steam_available() or not Steam.has_method("setGlobalConfigValueInt32"):
		return
	_steam_tuned = true
	_steam_config(&"NETWORKING_CONFIG_TIMEOUT_CONNECTED", STEAM_TIMEOUT_CONNECTED_MS)
	_steam_config(&"NETWORKING_CONFIG_TIMEOUT_INITIAL", STEAM_TIMEOUT_INITIAL_MS)
	_steam_config(&"NETWORKING_CONFIG_SEND_BUFFER_SIZE", STEAM_SEND_BUFFER)


func _steam_config(constant: StringName, value: int) -> void:
	if not ClassDB.class_has_integer_constant(&"Steam", constant):
		return
	var key := ClassDB.class_get_integer_constant(&"Steam", constant)
	Steam.call(&"setGlobalConfigValueInt32", key, value)


## Steam says why a connection went down (timeout, relay trouble, the far
## side closing it). Logged, and kept for the "session ended" line.
func _on_steam_connection_status(_handle: Variant, connection: Variant, _old_state: Variant) -> void:
	if typeof(connection) != TYPE_DICTIONARY:
		return
	var info: Dictionary = connection
	var state := int(info.get("connection_state", info.get("state", 0)))
	# 4 closed by the far side, 5 a problem detected here (timeout, relay).
	if state != 4 and state != 5:
		return
	var reason := int(info.get("end_reason", 0))
	print("[Net] Steam connection closed (state %d, reason %d) %s"
		% [state, reason, String(info.get("end_debug", ""))])
	if reason == 4001 or reason == 5003:
		_last_drop_reason = "the connection timed out"
	elif reason >= 3000 and reason < 4000:
		_last_drop_reason = "Steam lost its network connection"
	elif reason >= 4000 and reason < 6000:
		_last_drop_reason = "Steam networking failed (code %d)" % reason
	else:
		_last_drop_reason = ""


## ENet: give a peer that has gone quiet much longer before dropping it.
func _relax_enet_timeout(peer_id: int) -> void:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return
	var packet_peer := enet.get_peer(peer_id)
	if packet_peer != null:
		packet_peer.set_timeout(ENET_TIMEOUT_LIMIT, ENET_TIMEOUT_MIN_MS, ENET_TIMEOUT_MAX_MS)


# --------------------------------------------------------------------------
# Session lifecycle
# --------------------------------------------------------------------------

func host_game(port: int = DEFAULT_PORT, max_players: int = MAX_PLAYERS,
		player_name: String = "", emit_fail: bool = true) -> bool:
	leave("")
	local_player_name = _resolved_player_name(player_name)

	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, maxi(1, max_players))
	if err != OK:
		last_error = "Could not open port %d (error %d). Is the game already running?" % [port, err]
		if emit_fail:
			connection_failed.emit(last_error)
		return false
	_start_host(peer, "port %d, %d slot(s)" % [port, max_players], Transport.ENET)
	return true


## Steam lobby, FRIENDS ONLY or [param public] ([method lobby_type_for]).
## Returns true if the lobby request was sent; the world loads when Steam
## confirms it.
func host_steam(player_name: String = "", max_players: int = MAX_PLAYERS,
		public: bool = false) -> bool:
	if not steam_available():
		last_error = "Steam is not logged in. Open Steam and try again, or host on LAN."
		connection_failed.emit(last_error)
		return false
	leave("")
	local_player_name = _resolved_player_name(player_name)
	_ensure_relay_access()
	_tune_steam_networking()
	_steam_hosting = true
	_steam_max_players = maxi(2, max_players)
	lobby_public = public
	Steam.createLobby(lobby_type_for(public), _steam_max_players)
	print("[Net] creating %s Steam lobby for %d players"
		% ["public" if public else "friends-only", _steam_max_players])
	return true


func play_solo(player_name: String = "") -> bool:
	# Same listen-server, one slot. Try a few ports so a leftover Godot window
	# sitting on 27015 does not force you to Join as a client.
	var ports: Array[int] = [DEFAULT_PORT, 27016, 27017, 27018, 27019, 27020]
	var last := ""
	for port: int in ports:
		if host_game(port, 1, player_name, false):
			solo_session = true
			return true
		last = last_error
	last_error = last if last != "" else "Could not start a solo game."
	connection_failed.emit(last_error)
	return false


func join_game(address: String, port: int = DEFAULT_PORT, player_name: String = "") -> bool:
	leave("")
	local_player_name = _resolved_player_name(player_name)

	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address.strip_edges(), port)
	if err != OK:
		last_error = "Could not reach %s:%d (error %d)." % [address, port, err]
		connection_failed.emit(last_error)
		return false

	transport = Transport.ENET
	multiplayer.multiplayer_peer = peer
	mode = Mode.CLIENT
	peers.clear()
	_last_join = {"address": address.strip_edges(), "port": port}
	join_started.emit()
	return true


func join_steam_lobby(lobby_id: int, player_name: String = "") -> bool:
	if lobby_id == 0:
		last_error = "That friend is not in a joinable game."
		connection_failed.emit(last_error)
		return false
	if not steam_available():
		last_error = "Steam is not logged in."
		connection_failed.emit(last_error)
		return false
	if mode != Mode.OFFLINE:
		last_error = "Leave the current session before joining another."
		connection_failed.emit(last_error)
		return false
	local_player_name = _resolved_player_name(player_name)
	_tune_steam_networking()
	_abandoned_lobby = 0
	_pending_steam_join_lobby = lobby_id
	Steam.joinLobby(lobby_id)
	print("[Net] joining Steam lobby %d" % lobby_id)
	join_started.emit()
	return true


## Gives up a join that has not connected: [Boot]'s connecting card after
## JOIN_TIMEOUT_SECONDS (the menu shows the usual error), or Esc on it
## ([param reason] "": the menu just goes back to idle).
func give_up_join(reason: String = "The host refused the connection or did not answer.") -> void:
	if mode == Mode.HOST or (mode == Mode.OFFLINE and _pending_steam_join_lobby == 0):
		return
	# Steam may still answer the lobby join later: that answer is dropped.
	_abandoned_lobby = _pending_steam_join_lobby
	_pending_steam_join_lobby = 0
	if multiplayer.multiplayer_peer != null and not _peer_is_offline():
		multiplayer.multiplayer_peer.close()
	_leave_steam_lobby()
	_go_offline()
	mode = Mode.OFFLINE
	transport = Transport.ENET
	last_error = reason
	connection_failed.emit(reason)


## Steam's lobby type for the host's choice. FRIENDS ONLY: friends see it in
## FIND SESSIONS (their friend is in a lobby) and join from there, the Steam
## friends list or an invite; Steam's lobby search never returns it. PUBLIC:
## the same, plus every HOOD player's lobby search.
func lobby_type_for(public: bool) -> int:
	return Steam.LOBBY_TYPE_PUBLIC if public else Steam.LOBBY_TYPE_FRIENDS_ONLY


## Lobby data the host sets on its lobby. The public search matches on
## [method public_search_filters], a subset of this.
func lobby_advert() -> Dictionary:
	var advert := {"name": local_player_name}
	advert.merge(public_search_filters())
	advert.merge(mods_advert())
	return advert


## Same game, same build: a public lobby from another version is not listed.
func public_search_filters() -> Dictionary:
	return {"game": GAME_TAG, "version": game_version()}


## This build's version (project.godot `application/config/version`).
static func game_version() -> String:
	return String(ProjectSettings.get_setting("application/config/version", ""))


## Why a session on [param host_version] can't be joined from [param mine], or
## "" when they match. Two builds whose node methods differ send every RPC to
## the wrong function (a client's car exit landed on the host's horn).
static func version_refusal(host_version: String, mine: String) -> String:
	if host_version == mine:
		return ""
	return VERSION_MISMATCH % [host_version if host_version != "" else "?", mine]


## Host: switches the lobby between FRIENDS ONLY and PUBLIC, now and as the
## remembered choice. Players already in stay. Returns true when a live Steam
## lobby was switched.
func set_lobby_public(public: bool) -> bool:
	lobby_public = public
	GameConfig.lobby_public = public
	GameConfig.save_settings()
	if not is_server() or not using_steam() or steam_lobby_id == 0 or not steam_available():
		return false
	var ok := bool(Steam.setLobbyType(steam_lobby_id, lobby_type_for(public)))
	print("[Net] lobby is now %s%s" % ["public" if public else "friends-only", "" if ok else " (Steam refused)"])
	return ok


## Asks Steam for open PUBLIC HOOD lobbies on this build, worldwide, with a
## free slot. [signal public_sessions_listed] answers. Returns false without Steam.
func request_public_sessions() -> bool:
	if not steam_available() or not Steam.has_method("requestLobbyList"):
		return false
	_ensure_relay_access()
	var filters := public_search_filters()
	for key: String in filters:
		Steam.addRequestLobbyListStringFilter(key, filters[key], Steam.LOBBY_COMPARISON_EQUAL)
	Steam.addRequestLobbyListFilterSlotsAvailable(1)
	Steam.addRequestLobbyListDistanceFilter(Steam.LOBBY_DISTANCE_FILTER_WORLDWIDE)
	Steam.addRequestLobbyListResultCountFilter(PUBLIC_SEARCH_MAX)
	Steam.requestLobbyList()
	return true


func _on_lobby_match_list(lobbies: Array) -> void:
	var rows: Array = []
	for value: Variant in lobbies:
		var lobby_id := int(value)
		if lobby_id == 0 or lobby_id == steam_lobby_id:
			continue
		rows.append({
			"lobby": lobby_id,
			"name": String(Steam.getLobbyData(lobby_id, "name")),
			"players": int(Steam.getNumLobbyMembers(lobby_id)),
			"slots": int(Steam.getLobbyMemberLimit(lobby_id)),
			"ping": _ping_ms_to_lobby(lobby_id),
			"mods_diff": lobby_mods_diff(lobby_id),
		})
	public_sessions_listed.emit(rows)


func invite_friends() -> bool:
	if not using_steam() or steam_lobby_id == 0 or not steam_available():
		return false
	Steam.activateGameOverlayInviteDialog(steam_lobby_id)
	return true


func leave(reason: String = "Left the session") -> void:
	solo_session = false
	_steam_hosting = false
	_pending_steam_join_lobby = 0
	_leave_steam_lobby()
	mods_advertised = {}
	if mode == Mode.OFFLINE and _peer_is_offline():
		return
	if is_server() and WorldRuntime.current != null:
		SaveGame.save_now()
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	_go_offline()
	mode = Mode.OFFLINE
	transport = Transport.ENET
	peers.clear()
	_ready_peers.clear()
	_claimed.clear()
	_nudged.clear()
	_superseded.clear()
	GameState.clock_running = false
	if reason != "":
		session_ended.emit(reason)


## Back to the engine's offline peer (what a fresh boot runs the title-screen
## world on), never null. With a null peer every is_multiplayer_authority() /
## get_unique_id() in the still-ticking menu world printed an engine error with
## a GDScript backtrace (vehicles: two per car four times a second, about 600 a
## second), each one written and flushed to the log file in release builds.
func _go_offline() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func _peer_is_offline() -> bool:
	return multiplayer.multiplayer_peer == null or multiplayer.multiplayer_peer is OfflineMultiplayerPeer


func is_server() -> bool:
	return mode == Mode.HOST


func is_online() -> bool:
	return mode != Mode.OFFLINE


## A session other players can be in: Host Session (LAN or Steam) or joined
## as a client. A SOLO game is a one-slot listen server too, so this reads
## [member solo_session], not the slot count (LAN for 2 opens 1 client slot).
func is_hosted_session() -> bool:
	return mode == Mode.CLIENT or (mode == Mode.HOST and not solo_session)


func using_steam() -> bool:
	return transport == Transport.STEAM


func steam_available() -> bool:
	return ClassDB.class_exists("Steam") and Steam.isSteamRunning() and Steam.loggedOn()


func steam_persona() -> String:
	if not steam_available():
		return ""
	return String(Steam.getPersonaName())


func _resolved_player_name(player_name: String = "") -> String:
	var value := player_name.strip_edges()
	if value == "":
		value = GameConfig.player_name.strip_edges()
	if value == "" or value == "Tenant":
		var persona := steam_persona()
		if persona != "":
			value = persona
	if value == "":
		value = "Tenant"
	return value.substr(0, 24)


func steam_app_id() -> int:
	return int(ProjectSettings.get_setting("steam/initialization/app_data/app_id", 5165390))


## Friends who are in this game with an open lobby.
func steam_joinable_friends() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not steam_available():
		return out
	var app_id := steam_app_id()
	var count: int = Steam.getFriendCount(Steam.FRIEND_FLAG_IMMEDIATE)
	for i in count:
		var fid: int = Steam.getFriendByIndex(i, Steam.FRIEND_FLAG_IMMEDIATE)
		var game: Dictionary = Steam.getFriendGamePlayed(fid)
		if game.is_empty():
			continue
		var their_app := int(game.get("id", game.get("app_id", 0)))
		if their_app != 0 and their_app != app_id:
			continue
		var lobby_id := int(game.get("lobby", game.get("lobby_id", 0)))
		if lobby_id == 0:
			continue
		out.append({
			"id": fid,
			"name": String(Steam.getFriendPersonaName(fid)),
			"lobby": lobby_id,
		})
	return out


## Asks Steam for this lobby's member count and the host's relay ping location.
## [signal friend_session_updated] fires when the snapshot comes back.
func _ensure_relay_access() -> void:
	if _relay_ready or not steam_available() or not Steam.has_method("initRelayNetworkAccess"):
		return
	_relay_ready = true
	Steam.initRelayNetworkAccess()


## Asks Steam for this lobby's member count and the host's relay ping location.
## [signal friend_session_updated] fires when the snapshot comes back.
func request_friend_session(lobby_id: int) -> void:
	if not steam_available() or lobby_id == 0:
		return
	_ensure_relay_access()
	_watched_lobbies[lobby_id] = true
	Steam.requestLobbyData(lobby_id)


func _on_lobby_data_update(success: int, lobby_id: int, member_id: int) -> void:
	if not _watched_lobbies.has(lobby_id):
		return
	if success == 0:
		if member_id == 0:
			_watched_lobbies.erase(lobby_id)
			friend_session_updated.emit(lobby_id, 0, -1)
		return
	var players := int(Steam.getNumLobbyMembers(lobby_id))
	if players <= 0:
		players = String(Steam.getLobbyData(lobby_id, "players")).to_int()
	var ping := _ping_ms_to_lobby(lobby_id)
	friend_session_updated.emit(lobby_id, players, ping)
	if member_id == 0:
		_watched_lobbies.erase(lobby_id)


func _publish_lobby_snapshot() -> void:
	if not steam_available() or steam_lobby_id == 0 or not is_server():
		return
	_ensure_relay_access()
	Steam.setLobbyData(steam_lobby_id, "players", str(maxi(1, peers.size())))
	var loc := _local_ping_bytes()
	if loc.is_empty() or not Steam.has_method("convertPingLocationToString"):
		return
	var text := String(Steam.convertPingLocationToString(loc))
	if text != "":
		Steam.setLobbyData(steam_lobby_id, "ping_loc", text)


func _local_ping_bytes() -> PackedByteArray:
	if not steam_available() or not Steam.has_method("getLocalPingLocation"):
		return PackedByteArray()
	var info: Variant = Steam.getLocalPingLocation()
	if typeof(info) != TYPE_DICTIONARY:
		return PackedByteArray()
	var row: Dictionary = info
	if float(row.get("age", -1.0)) < 0.0:
		return PackedByteArray()
	var loc: Variant = row.get("location", PackedByteArray())
	return loc if loc is PackedByteArray else PackedByteArray()


func _ping_ms_to_lobby(lobby_id: int) -> int:
	if not Steam.has_method("getLobbyData") or not Steam.has_method("parsePingLocationString"):
		return -1
	var text := String(Steam.getLobbyData(lobby_id, "ping_loc"))
	if text.is_empty():
		return -1
	var parsed: Variant = Steam.parsePingLocationString(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return -1
	var row: Dictionary = parsed
	if not bool(row.get("success", false)):
		return -1
	var loc: Variant = row.get("ping_location", PackedByteArray())
	if not (loc is PackedByteArray) or (loc as PackedByteArray).is_empty():
		return -1
	var ms := int(Steam.estimatePingTimeFromLocalHost(loc))
	return ms if ms >= 0 else -1


func local_id() -> int:
	if multiplayer.multiplayer_peer == null:
		return 1
	return multiplayer.get_unique_id()


func peer_name(id: int) -> String:
	var info: Dictionary = peers.get(id, {})
	return info.get("name", "Peer %d" % id)  # NO_TRANSLATE


## The player's colour slot for this session (the host is 0, each joiner
## the lowest one free when it connected), -1 when unknown. Pings, map
## markers and the pause list's avatars take their colour from it
## ([method PingMarker.color_for]), so no two players in a session share one.
func color_slot(id: int) -> int:
	var info: Dictionary = peers.get(id, {})
	return int(info.get("slot", -1))


## Host: the lowest colour slot no connected peer holds.
func _free_slot() -> int:
	var used := {}
	for info: Variant in peers.values():
		used[int((info as Dictionary).get("slot", -1))] = true
	var slot := 0
	while used.has(slot):
		slot += 1
	return slot


func player_count() -> int:
	return peers.size()


## This machine's player has not appeared ([Boot] waits on it and calls this
## every [constant Boot.PLAYER_NUDGE_SECONDS]). A client sends its "ready"
## again (the host takes it once per link, so a repeat only counts when the
## first never landed) and says it is waiting; the host answers by spawning
## the body or asking for the character again ([signal peer_waiting]). A
## host asks its own world.
func nudge_host() -> void:
	if not is_online():
		return
	if is_server():
		if _ready_peers.has(NetUtil.SERVER_ID):
			peer_waiting.emit(NetUtil.SERVER_ID)
		else:
			_mark_ready(NetUtil.SERVER_ID)
		return
	_rpc_client_ready.rpc_id(NetUtil.SERVER_ID, _resolved_player_name(local_player_name),
		GameConfig.ensure_account_id())
	_rpc_client_waiting.rpc_id(NetUtil.SERVER_ID)


## Host: least seconds between two answers to one peer's [method nudge_host].
const NUDGE_GAP_SECONDS := 5.0
## Host: peer -> ticks (ms) of its last answered nudge.
var _nudged: Dictionary = {}


@rpc("any_peer", "call_remote", "reliable")
func _rpc_client_waiting() -> void:
	if not is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if not peers.has(id):
		return
	var now := Time.get_ticks_msec()
	if now - int(_nudged.get(id, -100000)) < int(NUDGE_GAP_SECONDS * 1000.0):
		return
	_nudged[id] = now
	if not _ready_peers.has(id):
		# Its "ready" is still being checked (the Steam version look-up) or
		# was refused: nothing to spawn yet.
		print("[Net] peer %d waits for its body, but is not ready here yet (ready taken: %s)" % [id, _claimed.has(id)])
		return
	print("[Net] peer %d says it has no body yet: asking the world again" % id)
	peer_waiting.emit(id)


## Called by the world scene once it has finished building on this peer.
func notify_world_ready() -> void:
	if is_server():
		_mark_ready(1)
	else:
		_rpc_client_ready.rpc_id(1, _resolved_player_name(local_player_name),
			GameConfig.ensure_account_id(), HoodMods.fingerprint())


func _start_host(peer: MultiplayerPeer, detail: String, kind: Transport) -> void:
	transport = kind
	multiplayer.multiplayer_peer = peer
	mode = Mode.HOST
	peers.clear()
	_ready_peers.clear()
	_claimed.clear()
	peers[1] = {"name": local_player_name, "ready": false,
		"account_id": GameConfig.ensure_account_id(), "slot": 0}
	GameState.reset()
	QuestLog.reset()
	Gangs.reset()
	GameState.clock_running = true
	SaveGame.on_host_started()
	print("[Net] hosting via %s" % detail)
	peer_list_changed.emit()
	session_started.emit()


func _leave_steam_lobby() -> void:
	if steam_lobby_id != 0 and steam_available():
		Steam.leaveLobby(steam_lobby_id)
		Steam.clearRichPresence()
	steam_lobby_id = 0


func _set_host_presence() -> void:
	if not steam_available() or steam_lobby_id == 0:
		return
	Steam.setRichPresence("status", "Hosting HOOD")
	Steam.setRichPresence("connect", str(steam_lobby_id))
	Steam.setRichPresence("steam_display", "#Status_Hosting")


# --------------------------------------------------------------------------
# Steam callbacks
# --------------------------------------------------------------------------

func _on_steam_lobby_created(result: int, lobby_id: int) -> void:
	if not _steam_hosting:
		return
	_steam_hosting = false
	if result != Steam.RESULT_OK:
		last_error = "Steam could not open a lobby (result %d)." % result
		connection_failed.emit(last_error)
		return
	steam_lobby_id = lobby_id
	Steam.setLobbyJoinable(lobby_id, true)
	var advert := lobby_advert()
	for key: String in advert:
		Steam.setLobbyData(lobby_id, key, advert[key])
	mods_advertised = mods_advert()
	var peer := SteamMultiplayerPeer.new()
	peer.set_server_relay(true)
	var err := peer.host_with_lobby(lobby_id)
	if err != OK:
		err = peer.create_host(0)
	if err != OK:
		_leave_steam_lobby()
		last_error = "Steam networking failed to host (error %d)." % err
		connection_failed.emit(last_error)
		return
	_start_host(peer, "Steam lobby %d" % lobby_id, Transport.STEAM)
	_set_host_presence()
	_publish_lobby_snapshot()
	get_tree().create_timer(2.5).timeout.connect(_publish_lobby_snapshot)


func _on_steam_lobby_joined(lobby_id: int, _permissions: int, _locked: bool, response: int) -> void:
	if response != Steam.CHAT_ROOM_ENTER_RESPONSE_SUCCESS:
		if _pending_steam_join_lobby != 0:
			last_error = "Could not join that Steam game (code %d)." % response
			_pending_steam_join_lobby = 0
			connection_failed.emit(last_error)
		return
	if lobby_id == _abandoned_lobby:
		_abandoned_lobby = 0
		Steam.leaveLobby(lobby_id)
		return
	steam_lobby_id = lobby_id
	var owner: int = Steam.getLobbyOwner(lobby_id)
	if owner == Steam.getSteamID():
		return
	if mode != Mode.OFFLINE:
		return
	_pending_steam_join_lobby = 0
	# A friend's or an invite's lobby skips the public list's version filter:
	# check it here. Every HOOD host has advertised its version since launch.
	var refusal := version_refusal(String(Steam.getLobbyData(lobby_id, "version")), game_version())
	if refusal != "":
		print("[Net] host is on version %s, this is %s: not joining" % [Steam.getLobbyData(lobby_id, "version"), game_version()])
		_leave_steam_lobby()
		last_error = refusal
		connection_failed.emit(last_error)
		return
	# Same gameplay mods as the host, or the Mods window says what to do.
	_last_join = {"lobby": lobby_id}
	var mods_diff := lobby_mods_diff(lobby_id)
	if not bool(mods_diff["match"]):
		print("[Net] host runs other mods (%s), this runs (%s): not joining" % [Steam.getLobbyData(lobby_id, "mods"), HoodMods.fingerprint()])  # NO_TRANSLATE
		_leave_steam_lobby()
		last_error = HoodMods.MODS_MISMATCH
		connection_failed.emit(last_error)
		mods_needed.emit(_last_join.duplicate(), mods_diff)
		return
	# The host checks these on [method _rpc_client_ready] (a build from before
	# 0.14.9 sets none and is turned away there). Mods first: once the host
	# sees the version, the mods are there too.
	Steam.setLobbyMemberData(lobby_id, "mods", HoodMods.fingerprint())
	Steam.setLobbyMemberData(lobby_id, "version", game_version())
	var peer := SteamMultiplayerPeer.new()
	peer.set_server_relay(true)
	var err := peer.connect_to_lobby(lobby_id)
	if err != OK:
		err = peer.create_client(owner, 0)
	if err != OK:
		_leave_steam_lobby()
		last_error = "Steam networking failed to join (error %d)." % err
		connection_failed.emit(last_error)
		return
	transport = Transport.STEAM
	multiplayer.multiplayer_peer = peer
	mode = Mode.CLIENT
	peers.clear()
	print("[Net] connected to Steam host %d" % owner)


func _on_steam_join_requested(lobby_id: int, _friend_id: int) -> void:
	if mode != Mode.OFFLINE:
		UIManager.toast("Leave this session before joining a friend.", UIManager.ToastKind.WARN)
		return
	join_steam_lobby(lobby_id, GameConfig.player_name)


func _on_steam_join_game_requested(_user: int, connect: String) -> void:
	var lobby_id := _parse_lobby_id(connect)
	if lobby_id == 0:
		return
	_on_steam_join_requested(lobby_id, _user)


func _consume_steam_launch_invite() -> void:
	# Quitting to relaunch on the saved graphics API: the new start joins.
	if GameConfig.relaunching or not steam_available() or mode != Mode.OFFLINE:
		return
	var lobby_id := _parse_lobby_id(Steam.getLaunchCommandLine())
	if lobby_id == 0:
		for arg: String in OS.get_cmdline_user_args() + OS.get_cmdline_args():
			if arg.begins_with("+connect_lobby"):
				lobby_id = _parse_lobby_id(arg)
			elif arg.begins_with("--connect-lobby="):
				lobby_id = arg.get_slice("=", 1).strip_edges().to_int()
	if lobby_id != 0:
		join_steam_lobby(lobby_id, GameConfig.player_name)


func _parse_lobby_id(text: String) -> int:
	var s := text.strip_edges()
	if s.is_valid_int():
		return s.to_int()
	var idx := s.find("connect_lobby")
	if idx >= 0:
		var tail := s.substr(idx).replace("connect_lobby", "").replace("+", " ").replace("=", " ")
		for part: String in tail.split(" ", false):
			if part.is_valid_int():
				return part.to_int()
	return 0


# --------------------------------------------------------------------------
# Multiplayer callbacks
# --------------------------------------------------------------------------

func _on_peer_connected(id: int) -> void:
	if not is_server():
		return
	peers[id] = {"name": "Peer %d" % id, "ready": false, "slot": _free_slot()}  # NO_TRANSLATE
	_peers_dirty = true
	_relax_enet_timeout(id)
	print("[Net] peer %d connected" % id)
	_publish_lobby_snapshot()
	peer_list_changed.emit()


func _on_peer_disconnected(id: int) -> void:
	_version_rechecked.erase(id)
	_peer_mods.erase(id)
	_mod_msg_rate.erase(id)
	_claimed.erase(id)
	_peers_dirty = true
	if _superseded.erase(id):
		# Saved and gone already: the tenant plays on a newer link.
		return
	if is_server():
		SaveGame.capture_peer(id)
	peers.erase(id)
	_ready_peers.erase(id)
	_nudged.erase(id)
	peer_left.emit(id)
	if is_server():
		SaveGame.save_soon()
		_publish_lobby_snapshot()
	peer_list_changed.emit()


func _on_connected_to_server() -> void:
	_last_drop_reason = ""
	_relax_enet_timeout(NetUtil.SERVER_ID)
	peers[local_id()] = {"name": local_player_name, "ready": false}
	session_started.emit()


func _on_connection_failed() -> void:
	last_error = "The host refused the connection or did not answer."
	_leave_steam_lobby()
	_go_offline()
	mode = Mode.OFFLINE
	transport = Transport.ENET
	connection_failed.emit(last_error)


func _on_server_disconnected() -> void:
	_leave_steam_lobby()
	_go_offline()
	mode = Mode.OFFLINE
	transport = Transport.ENET
	peers.clear()
	var why := _last_drop_reason
	_last_drop_reason = ""
	if not _refused_mods.is_empty():
		var diff := _refused_mods
		_refused_mods = {}
		session_ended.emit(HoodMods.MODS_MISMATCH)
		mods_needed.emit(_last_join.duplicate(), diff)
		return
	if _kicked:
		_kicked = false
		session_ended.emit("The host removed you from the session.")
		return
	if why != "":
		print("[Net] dropped from the host: %s" % why)
		session_ended.emit("Lost the connection to the host (%s)." % why)
		return
	session_ended.emit("The host closed the session.")


# --------------------------------------------------------------------------
# Handshake
# --------------------------------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func _rpc_client_ready(display_name: String, account_id: String = "", mods: String = "") -> void:
	if not is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	# Once per link: a second "ready" with another tenant's account id used to
	# retire that tenant (kick) and file this peer's body under its save.
	if _ready_peers.has(id) or _claimed.has(id):
		return
	_claimed[id] = true
	_peer_mods[id] = mods.substr(0, HoodMods.FINGERPRINT_MAX_CHARS)
	var account := account_id.strip_edges().substr(0, 64)
	# Steam knows who this is: the claimed id is not used.
	var steam_account := _steam_account_of(id)
	if steam_account != "":
		account = steam_account
	if account == "":
		account = "local:peer-%d" % id
	if _refuse_other_version(id, _accept_client.bind(id, display_name, account)):
		return
	_accept_client(id, display_name, account)


## Host, Steam transport: "steam:<id64>" of the user behind peer [param id]
## (the same string [method GameConfig.ensure_account_id] gives that client),
## "" on ENet or when Steam does not know the peer.
func _steam_account_of(id: int) -> String:
	if transport != Transport.STEAM or not steam_available():
		return ""
	var steam_peer := multiplayer.multiplayer_peer
	if steam_peer == null or not steam_peer.has_method("get_steam_id_for_peer_id"):
		return ""
	var steam_id := int(steam_peer.call("get_steam_id_for_peer_id", id))
	return "steam:%d" % steam_id if steam_id != 0 else ""


## Host: peer [param id] (same version) joins the session as ready.
func _accept_client(id: int, display_name: String, account: String) -> void:
	if not peers.has(id) or _refuse_other_mods(id):
		return
	var slot := int((peers.get(id, {}) as Dictionary).get("slot", -1))
	if slot < 0:
		slot = _free_slot()
	_retire_stale_account(id, account)
	peers[id] = {"name": display_name.substr(0, 24), "ready": true,
		"account_id": account, "slot": slot}
	_mark_ready(id)
	_rpc_sync_peers.rpc(peers)


## Host: [param account] is back on peer [param id] while an older link of
## the same tenant is still open. A client whose game died (a crash, a killed
## process, a dropped line) keeps its link and body here until the transport
## times it out (ENet: up to [constant ENET_TIMEOUT_MAX_MS]). A rejoin in that
## window loaded the last capture (the join's, or the 5-minute autosave's),
## so clothes put on since came back gone, and the old body's late capture
## then raced the new body's. Now the old body is saved first and leaves the
## session (peer_left), so the new body loads exactly what it had on; the old
## link's disconnect, when it lands, is quiet.
func _retire_stale_account(id: int, account: String) -> void:
	for key: Variant in peers.keys():
		var old := int(key)
		if old == id or old == NetUtil.SERVER_ID:
			continue
		if String((peers[old] as Dictionary).get("account_id", "")) != account:
			continue
		print("[Net] peer %d came back as peer %d: saving and dropping the old link" % [old, id])
		SaveGame.capture_peer(old)
		_superseded[old] = true
		peers.erase(old)
		_ready_peers.erase(old)
		peer_left.emit(old)
		if multiplayer.multiplayer_peer != null and multiplayer.get_peers().has(old):
			# Through SceneMultiplayer: it drops the peer at once (every other
			# peer is told now). The transport alone waited for the dead link's
			# goodbye (up to the ENet timeout) while replication kept sending
			# to it: an engine error per packet, hundreds a second on the host.
			var scene := multiplayer as SceneMultiplayer
			if scene != null:
				scene.disconnect_peer(old)
			else:
				multiplayer.multiplayer_peer.disconnect_peer(old)


## Host, Steam: a client whose lobby entry shows another version (or none: a
## build from before 0.14.9) is removed before it plays; its RPCs would land
## on the wrong functions. An entry that has not arrived yet is checked again
## after [constant VERSION_RECHECK_SECONDS]. False when it may stay.
func _refuse_other_version(id: int, accept: Callable) -> bool:
	if transport != Transport.STEAM or steam_lobby_id == 0 or not steam_available():
		return false
	var steam_peer := multiplayer.multiplayer_peer
	if steam_peer == null or not steam_peer.has_method("get_steam_id_for_peer_id"):
		return false
	var steam_id := int(steam_peer.call("get_steam_id_for_peer_id", id))
	if steam_id == 0:
		return false
	var theirs := String(Steam.getLobbyMemberData(steam_lobby_id, steam_id, "version"))
	if theirs == game_version():
		return false
	if theirs == "" and not _version_rechecked.has(id):
		_version_rechecked[id] = true
		get_tree().create_timer(VERSION_RECHECK_SECONDS).timeout.connect(func() -> void:
			if peers.has(id) and not _ready_peers.has(id) and multiplayer.multiplayer_peer != null:
				var again := String(Steam.getLobbyMemberData(steam_lobby_id, steam_id, "version"))
				if again == game_version():
					_version_rechecked.erase(id)
					accept.call()
				else:
					print("[Net] peer %d is on version %s, this is %s: removing" % [id, again if again != "" else "older than 0.14.9", game_version()])  # NO_TRANSLATE
					kick(id))
		return true
	print("[Net] peer %d is on version %s, this is %s: removing" % [id, theirs if theirs != "" else "older than 0.14.9", game_version()])  # NO_TRANSLATE
	kick(id)
	return true


# --------------------------------------------------------------------------
# Mods: same gameplay mods only (mirrors the version check above)
# --------------------------------------------------------------------------

## How the last join was made ({lobby} or {address, port}): what the Mods
## window's "Restart and rejoin" goes back to.
var _last_join: Dictionary = {}
## Host: the fingerprint each peer sent with [method _rpc_client_ready].
var _peer_mods: Dictionary = {}
## Client: the host turned this peer away over its mods (the diff to show).
var _refused_mods: Dictionary = {}
## Host: how long a refused client gets to leave by itself.
const MODS_REFUSAL_DROP_SECONDS := 10.0
## Host: the mods part of what its lobby advertises ([method mods_advert]),
## as last published: when the lobby opened, and after a live mod switch
## ([method refresh_mods_advert]).
var mods_advertised: Dictionary = {}


## What a host adds to [method lobby_advert]: its gameplay mods ("id@version",
## sorted) and their Workshop ids in the same order (0 = a folder-only mod).
## Client-only mods never count; no mods = two empty strings.
static func mods_advert() -> Dictionary:
	return {"mods": HoodMods.fingerprint(), "mods_ws": HoodMods.workshop_ids()}


## Host: nobody else is in this session or on the way in (an ENet player
## counts from its connection, a Steam player from joining the lobby). Only
## then may the host switch its gameplay mods while the game runs
## ([code]HoodModLoader.switch[/code]); the join check of anyone who comes
## later reads the new set.
func host_alone() -> bool:
	if not is_server():
		return false
	for id: int in peers:
		if id != NetUtil.SERVER_ID:
			return false
	if not multiplayer.get_peers().is_empty():
		return false
	if steam_lobby_id != 0 and steam_available() and int(Steam.getNumLobbyMembers(steam_lobby_id)) > 1:
		return false
	return true


## Host: its gameplay mods changed while it runs (a live switch with nobody
## in): the lobby's advert follows, so the lobby list and a player who joins
## from now on see the new set. The join check itself always reads the
## running mods ([method _refuse_other_mods]).
func refresh_mods_advert() -> void:
	if not is_server() or not is_hosted_session():
		return
	mods_advertised = mods_advert()
	if steam_lobby_id != 0 and steam_available():
		for key: String in mods_advertised:
			Steam.setLobbyData(steam_lobby_id, key, mods_advertised[key])
	print("[Net] lobby advert: mods \"%s\"" % mods_advertised["mods"])  # NO_TRANSLATE


## Why a session running [param host_mods] can't be joined with [param mine]
## turned on, or "" when both run the same gameplay mods (none on both sides
## included). A mod with RPCs or items on one side only breaks the session.
static func mods_refusal(host_mods: String, mine: String) -> String:
	if bool(HoodMods.compare(host_mods, "", mine)["match"]):
		return ""
	return HoodMods.MODS_MISMATCH


## What this player has to get, update or turn off for a host
## ([method HoodMods.compare], with the mods found on this PC).
static func mods_diff_for(host_mods: String, host_ws: String) -> Dictionary:
	return HoodMods.compare(host_mods, host_ws, HoodMods.fingerprint(), HoodMods.installed_versions())


## The same for a Steam lobby's advert (a match when Steam can't say).
func lobby_mods_diff(lobby_id: int) -> Dictionary:
	if lobby_id == 0 or not steam_available():
		return mods_diff_for(HoodMods.fingerprint(), "")
	return mods_diff_for(String(Steam.getLobbyData(lobby_id, "mods")), String(Steam.getLobbyData(lobby_id, "mods_ws")))


## Host: a client running other gameplay mods is told why (with this host's
## list, so its Mods window can fix it) and removed before it plays. Steam:
## the lobby member entry it set before its version; ENet: what it sent with
## [method _rpc_client_ready]. False when it may stay.
func _refuse_other_mods(id: int) -> bool:
	var theirs := String(_peer_mods.get(id, ""))
	_peer_mods.erase(id)
	if transport == Transport.STEAM and steam_lobby_id != 0 and steam_available():
		var steam_peer := multiplayer.multiplayer_peer
		if steam_peer != null and steam_peer.has_method("get_steam_id_for_peer_id"):
			var steam_id := int(steam_peer.call("get_steam_id_for_peer_id", id))
			if steam_id != 0:
				theirs = String(Steam.getLobbyMemberData(steam_lobby_id, steam_id, "mods"))
	if mods_refusal(HoodMods.fingerprint(), theirs) == "":
		return false
	print("[Net] peer %d runs other mods (%s), this runs (%s): removing" % [id, HoodMods.clean_fingerprint(theirs), HoodMods.fingerprint()])  # NO_TRANSLATE
	_rpc_refused_mods.rpc_id(id, HoodMods.fingerprint(), HoodMods.workshop_ids())
	# The client leaves by itself once it has read why. It is still loading
	# (frames of a second or more), and a link closed under it takes the
	# unread RPC with it: the drop here is only for a client that never does.
	_drop_soon(id, MODS_REFUSAL_DROP_SECONDS)
	return true


## Client: the host runs other gameplay mods. This peer leaves, which shows
## why and opens the Mods window ([signal mods_needed]).
@rpc("authority", "call_remote", "reliable")
func _rpc_refused_mods(host_mods: String, host_ws: String) -> void:
	if mode != Mode.CLIENT:
		return
	_refused_mods = mods_diff_for(host_mods.substr(0, HoodMods.FINGERPRINT_MAX_CHARS),
		host_ws.substr(0, HoodMods.FINGERPRINT_MAX_CHARS))
	print("[Net] refused by the host: other mods (%s)" % HoodMods.clean_fingerprint(host_mods))  # NO_TRANSLATE
	_leave_refused.call_deferred()


func _leave_refused() -> void:
	if mode != Mode.CLIENT or _refused_mods.is_empty():
		return
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	_on_server_disconnected()


## The title screen is up: "Restart and rejoin" left a session to go back to
## ([method HoodMods.write_pending_join]). One try; the note is gone either way.
func consume_pending_join() -> bool:
	var join := HoodMods.take_pending_join()
	if join.is_empty() or mode != Mode.OFFLINE or GameConfig.relaunching:
		return false
	if int(join.get("lobby", 0)) != 0:
		return join_steam_lobby(int(join["lobby"]), GameConfig.player_name)
	if String(join.get("address", "")) != "":
		return join_game(String(join["address"]), int(join.get("port", DEFAULT_PORT)), GameConfig.player_name)
	return false


func _mark_ready(id: int) -> void:
	if _ready_peers.has(id):
		return
	_ready_peers[id] = true
	if peers.has(id):
		peers[id]["ready"] = true
	peer_list_changed.emit()
	peer_ready.emit(id)


@rpc("authority", "call_remote", "reliable")
func _rpc_sync_peers(list: Dictionary) -> void:
	peers = list
	peer_list_changed.emit()


# --------------------------------------------------------------------------
# Mod messages (`hood.net`, [HoodApi])
# --------------------------------------------------------------------------

## Largest mod message (its [method @GlobalScope.var_to_bytes] size). The
## host's own late-join snapshot may be [constant MOD_SNAPSHOT_MAX_BYTES].
const MOD_MESSAGE_MAX_BYTES := 65536
const MOD_SNAPSHOT_MAX_BYTES := 1024 * 1024
## Messages one client may send the host per second; the rest are dropped.
const MOD_MESSAGE_RATE := 60
const MOD_ID_MAX := 40
const MOD_CHANNEL_MAX := 64
## Client id -> [second (msec / 1000), messages in it].
var _mod_msg_rate: Dictionary = {}


## Sends a mod's message. On the host [param to] is a client's peer id, or
## 0 for every client; on a client it can only be the host (1). Data must be
## plain values ([method mod_data_ok]). False when it can't go.
func send_mod_message(to: int, mod_id: String, channel: String, data: Variant) -> bool:
	if not is_online() or _peer_is_offline() or mod_id.length() > MOD_ID_MAX or channel.length() > MOD_CHANNEL_MAX:
		return false
	var cap := MOD_SNAPSHOT_MAX_BYTES if is_server() and mod_id == "_hood" else MOD_MESSAGE_MAX_BYTES
	if not mod_data_ok(data, cap):
		return false
	if is_server():
		if to == 0:
			_rpc_mod_from_host.rpc(mod_id, channel, data)
		elif to != NetUtil.SERVER_ID and multiplayer.get_peers().has(to):
			_rpc_mod_from_host.rpc_id(to, mod_id, channel, data)
		else:
			return false
		return true
	if to != NetUtil.SERVER_ID:
		return false
	_rpc_mod_to_host.rpc_id(NetUtil.SERVER_ID, mod_id, channel, data)
	return true


## Plain values only (numbers, text, vectors, colours, arrays, dictionaries,
## packed arrays; no objects or callables), [param cap] bytes at most.
static func mod_data_ok(data: Variant, cap: int = MOD_MESSAGE_MAX_BYTES) -> bool:
	return _plain_value(data, 0) and var_to_bytes(data).size() <= cap


static func _plain_value(value: Variant, depth: int) -> bool:
	if depth > 16:
		return false
	match typeof(value):
		TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			return false
		TYPE_ARRAY:
			for item: Variant in value:
				if not _plain_value(item, depth + 1):
					return false
		TYPE_DICTIONARY:
			for key: Variant in value:
				if not _plain_value(key, depth + 1) or not _plain_value((value as Dictionary)[key], depth + 1):
					return false
	return true


## Client -> host. The sender comes from the transport; the text is capped,
## the data size checked, and a client sending more than
## [constant MOD_MESSAGE_RATE] a second loses the rest.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_mod_to_host(mod_id: String, channel: String, data: Variant) -> void:
	if not is_server():
		return
	var from := multiplayer.get_remote_sender_id()
	if from == NetUtil.SERVER_ID or not peers.has(from) or mod_id.length() > MOD_ID_MAX \
			or channel.length() > MOD_CHANNEL_MAX or mod_id.begins_with("_"):
		return
	var second := int(Time.get_ticks_msec() / 1000.0)
	var rate: Array = _mod_msg_rate.get(from, [second, 0])
	if int(rate[0]) != second:
		rate = [second, 0]
	rate[1] = int(rate[1]) + 1
	_mod_msg_rate[from] = rate
	if int(rate[1]) > MOD_MESSAGE_RATE or not mod_data_ok(data):
		return
	mod_message.emit(from, mod_id, channel, data)


## Host -> client.
@rpc("authority", "call_remote", "reliable")
func _rpc_mod_from_host(mod_id: String, channel: String, data: Variant) -> void:
	if not NetUtil.from_server(self) or mod_id.length() > MOD_ID_MAX or channel.length() > MOD_CHANNEL_MAX:
		return
	mod_message.emit(NetUtil.SERVER_ID, mod_id, channel, data)
