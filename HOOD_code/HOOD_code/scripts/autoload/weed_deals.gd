extends Node

## Autoload: WeedDeals
##
## The selling half of Bones's product line. The phone's Messages app lists
## [WeedClients] with today's price per jar; picking one schedules a meet.
##
## The host owns the live deal, spawns the buyer on a random `weed_client`
## [QuestSocket], and replicates the row so every peer draws the same yellow
## "Complete Deal" marker and the same countdown. Prices themselves are not
## replicated — they are seeded off client id and in-game day, so every peer
## rolls the same number on its own.
##
## The phone picks how many jars the meet is for (1 to the buyer's daily
## cap, [method jar_cap]); the buyer takes them all at once and pays for each.
##
## One deal at a time, household-wide. Miss the window and it lapses; the
## client goes home and the player can text someone else.
##
## The buyer is kept standing for the whole window ([method _keep_client]):
## a spawn the full NPC spawner refused, a loaded save, or a body freed by
## anything else is put back on the deal spot within a second (the farthest
## ambient walker makes room when the spawner is full). A buyer who gets
## killed calls the deal off.

signal deals_changed

## In-game hours the buyer waits. The clock runs at one hour per real minute.
const DEAL_HOURS := 5.0
## Household respect for a clean hand-off.
const DEAL_RESPECT := 10
const JAR_ITEM := &"canabis_jar_full"
const CLIENT_SCENE := "res://scenes/npc/weed_client_npc.tscn"
## Seconds between checks that the buyer still stands on the deal spot.
const KEEP_EVERY := 1.0
## A meet spot with another NPC this close is taken ([method _pick_spot]).
const SPOT_CLEAR := 3.0

var _deal: Dictionary = {} ## client / price / jars / world / yaw / ends_at, or empty
var _sold: int = 0
var _npc: Node3D
## Server: seconds to the next [method _keep_client] look.
var _keep_left := 0.0
## Smoke: when set, every deal meets here instead of a random socket.
var force_spot: Node3D


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	set_physics_process(true)
	_hook_singletons.call_deferred()


func _hook_singletons() -> void:
	if Net != null and Net.has_signal("peer_ready") \
			and not Net.peer_ready.is_connected(_on_peer_ready):
		Net.peer_ready.connect(_on_peer_ready)
	if SaveGame != null and SaveGame.has_signal("household_wiped") \
			and not SaveGame.household_wiped.is_connected(reset):
		SaveGame.household_wiped.connect(reset)


func reset() -> void:
	_release_client(false)
	_deal.clear()
	_sold = 0
	_notify()
	_push_state()


# --------------------------------------------------------------------------
# Queries
# --------------------------------------------------------------------------

## Messages is always on the phone. Kept as a hook so a later mission can gate it.
func unlocked() -> bool:
	return true


func price_of(client_id: StringName) -> int:
	var day := GameState.day if GameState != null else 1
	return WeedClients.roll_price(client_id, day)


## Most jars [param client_id] takes today ([method WeedClients.roll_jars]).
func jar_cap(client_id: StringName) -> int:
	var day := GameState.day if GameState != null else 1
	return WeedClients.roll_jars(client_id, day)


## [param jars] held to 1 .. [method jar_cap].
func clamp_jars(client_id: StringName, jars: int) -> int:
	return clampi(jars, 1, jar_cap(client_id))


## Phone rows: id, name, handle, blurb, price, cap.
func client_rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not unlocked():
		return out
	for id: StringName in WeedClients.client_ids():
		out.append({
			"id": id,
			"name": WeedClients.display_name(id),
			"handle": WeedClients.handle(id),
			"blurb": WeedClients.blurb(id),
			"price": price_of(id),
			"cap": jar_cap(id),
		})
	return out


func has_deal() -> bool:
	return not _deal.is_empty()


## Jars the household has sold, ever (saved). Any peer.
func sold_count() -> int:
	return _sold


func deal_client() -> StringName:
	return StringName(_deal.get("client", &""))


## Price per jar.
func deal_price() -> int:
	return int(_deal.get("price", 0))


## Jars the open deal is for (1 on saves from before the picker).
func deal_jars() -> int:
	return maxi(1, int(_deal.get("jars", 1))) if has_deal() else 0


## What the whole hand-over pays.
func deal_total() -> int:
	return deal_price() * deal_jars()


func deal_position() -> Vector3:
	return _as_vector(_deal.get("world", Vector3.ZERO))


## In-game hours before the buyer gives up. Zero when nothing is scheduled.
func hours_left() -> float:
	if not has_deal() or GameState == null:
		return 0.0
	var days := float(_deal.get("ends_at", 0.0)) - GameState.clock()
	return maxf(0.0, days * 24.0)


## Yellow HUD / map pin, merged into QuestLog.active_waypoints().
func waypoint() -> Dictionary:
	if not has_deal():
		return {}
	var at := deal_position()
	if at == Vector3.ZERO:
		return {}
	return {
		"id": &"weed_deal",
		"label": "Complete Deal  ·  %dh" % ceili(hours_left()),
		"world": WorldWaypointLayer.anchor_person(at),
		"color": QuestLog.WAYPOINT_YELLOW,
	}


# --------------------------------------------------------------------------
# Scheduling
# --------------------------------------------------------------------------

func request_schedule(client_id: StringName, jars: int = 1) -> void:
	if NetUtil.is_server(self):
		server_schedule(client_id, UIManager.local_player as Player, jars)
		return
	if multiplayer.multiplayer_peer != null:
		_rpc_schedule.rpc_id(NetUtil.SERVER_ID, client_id, jars)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_schedule(client_id: StringName, jars: int) -> void:
	server_schedule(client_id, _sender_player(), jars)


## [param jars] is held to the buyer's cap; the player must carry that many.
func server_schedule(client_id: StringName, player: Player = null, jars: int = 1) -> bool:
	if not NetUtil.is_server(self) or not unlocked():
		return false
	if not WeedClients.has_client(client_id) or has_deal():
		return false
	if player == null:
		player = _sender_player()
	jars = clamp_jars(client_id, jars)
	if player == null or player.inventory == null \
			or player.inventory.count_of(JAR_ITEM) < jars:
		return false
	var spot := _pick_spot()
	if spot == null:
		_toast_all("No safe corner free right now.", false)
		return false
	_deal = {
		"client": String(client_id),
		"price": price_of(client_id),
		"jars": jars,
		"world": spot.global_position,
		"yaw": spot.global_rotation.y,
		"ends_at": GameState.clock() + DEAL_HOURS / 24.0,
	}
	_spawn_client()
	_toast_all("%s will wait %d hours. Don't be seen."
		% [WeedClients.display_name(client_id), int(DEAL_HOURS)], true)
	_notify()
	_push_state()
	return true


## Hands the deal's jars over and pays for each. Short of jars, nothing
## moves. Called by [WeedClientNpc] on the host.
func server_complete(player: Player) -> bool:
	if not NetUtil.is_server(self) or not has_deal() or player == null:
		return false
	var jars := deal_jars()
	if player.inventory == null or player.inventory.count_of(JAR_ITEM) < jars:
		return false
	if not player.inventory.remove(JAR_ITEM, jars):
		return false
	var paid := deal_total()
	GameState.add_money(paid, player)
	_sold += jars
	_clear_deal(true)
	if QuestLog != null:
		QuestLog.note_event(&"weed_deal_done", {"paid": paid, "jars": jars})
	if Gangs != null:
		Gangs.add_respect(Gangs.family_id(), DEAL_RESPECT)
	return true


func _physics_process(delta: float) -> void:
	# The title-screen world runs offline as its own server: no household
	# ticks there (orders, spawns, polls) between sessions.
	if not NetUtil.is_server(self) or not has_deal() or not Net.is_online():
		return
	if GameState.clock() < float(_deal.get("ends_at", 0.0)):
		_keep_left -= delta
		if _keep_left <= 0.0:
			_keep_left = KEEP_EVERY
			_keep_client()
		return
	var who := WeedClients.display_name(deal_client())
	_clear_deal(true)
	_toast_all("%s got tired of waiting." % who, false)
	if QuestLog != null:
		QuestLog.note_event(&"weed_deal_lapsed")


func _clear_deal(walk_off: bool = false) -> void:
	_release_client(walk_off)
	_deal.clear()
	_notify()
	_push_state()


# --------------------------------------------------------------------------
# The buyer
# --------------------------------------------------------------------------

func _pick_spot() -> Node3D:
	if force_spot != null and is_instance_valid(force_spot):
		return force_spot
	var spots := QuestSocket.all_of(QuestSocket.WEED_CLIENT, get_tree())
	if spots.is_empty():
		return null
	# Other systems borrow these corners (a hit mark, a gang fight crew):
	# a buyer never shares his spot with somebody already standing on it.
	var free: Array[Node3D] = []
	for spot: Node3D in spots:
		if not _spot_taken(spot.global_position):
			free.append(spot)
	var pool := free if not free.is_empty() else spots
	return pool[randi() % pool.size()]


## Another spawned NPC within [constant SPOT_CLEAR] m of [param at].
func _spot_taken(at: Vector3) -> bool:
	var world := WorldRuntime.current
	if world == null or world.npc_spawner == null:
		return false
	var host := world.npc_spawner.get_node_or_null(world.npc_spawner.spawn_path)
	if host == null:
		return false
	for child: Node in host.get_children():
		var npc := child as Npc
		if npc != null and not npc.is_dead() and not npc.is_queued_for_deletion() \
				and npc.global_position.distance_squared_to(at) < SPOT_CLEAR * SPOT_CLEAR:
			return true
	return false


## Server: the buyer's body while it stands (null before it spawned, once it
## was freed, or on a client).
func client_npc() -> Npc:
	if _npc == null or not is_instance_valid(_npc) or _npc.is_queued_for_deletion():
		return null
	return _npc as Npc


## Server. Puts the deal's buyer on the deal spot. False while the world is
## not up or the NPC spawner is full; a full spawner sends the farthest
## ambient walker home so the next look ([method _keep_client]) gets the slot.
func _spawn_client() -> bool:
	_release_client(false)
	var client_id := deal_client()
	var world := WorldRuntime.current
	if not has_deal() or world == null or not WeedClients.has_client(client_id):
		return false
	var made := WorldRuntime.spawn_npc(&"weed_client", deal_position(), 0.0, CLIENT_SCENE,
		WeedClients.model_path(client_id), NodePath(), 0.0,
		{"client": client_id, "yaw": float(_deal.get("yaw", 0.0))})
	_npc = made as Node3D
	if _npc == null and world.director != null and world.director.free_farthest_walker():
		# The walker leaves the spawner at the end of this frame: look again
		# on the next one, before the street director refills the slot.
		_keep_left = 0.0
	return _npc != null


## Server, every [constant KEEP_EVERY] s while a deal is open: the buyer is
## there, or is put back. A killed buyer calls the deal off.
func _keep_client() -> void:
	var npc := client_npc()
	if npc == null:
		_spawn_client()
		return
	if not npc.is_dead():
		return
	var who := WeedClients.display_name(deal_client())
	_npc = null  # the corpse stays; the body rules clear it
	_clear_deal(false)
	_toast_all("%s got hurt. Deal's off." % who, false)
	if QuestLog != null:
		QuestLog.note_event(&"weed_deal_lapsed")


func _release_client(walk_off: bool) -> void:
	if client_npc() != null:
		if walk_off and _npc.has_method("begin_leave"):
			_npc.call("begin_leave")
		else:
			_npc.queue_free()
	_npc = null


func _sender_player() -> Player:
	if multiplayer.multiplayer_peer == null:
		return UIManager.local_player as Player
	var peer := multiplayer.get_remote_sender_id()
	if peer <= 0:
		return UIManager.local_player as Player
	return NetUtil.player_for_peer(peer)


# --------------------------------------------------------------------------
# Plumbing
# --------------------------------------------------------------------------

## `world` names the world scene the pending deal's `world` spot belongs to;
## a save loaded in another world drops the deal quietly (the tally stays).
## Untagged saves come from the old map ([constant SaveGame.LEGACY_WORLD]).
## The deal spot goes out as [x, y, z] (JSON writes a Vector3 as a string).
func to_save_dict() -> Dictionary:
	var out := _serialize()
	out["world"] = SaveGame.world_scene
	var deal: Dictionary = out["deal"]
	if deal.has("world"):
		var at := deal_position()
		deal["world"] = [at.x, at.y, at.z]
	return out


## Server. [method _keep_client] stands a loaded deal's buyer back on its
## spot once the world is up.
func from_save_dict(data: Dictionary) -> void:
	var row := data.duplicate()
	if String(data.get("world", SaveGame.LEGACY_WORLD)) != SaveGame.world_scene:
		row["deal"] = {}
	_release_client(false)
	_keep_left = 0.0
	_load_state(row)


func _load_state(data: Dictionary) -> void:
	_sold = maxi(0, int(data.get("sold", 0)))
	var row: Variant = data.get("deal", {})
	_deal = (row as Dictionary).duplicate() if typeof(row) == TYPE_DICTIONARY else {}
	if not _deal.is_empty():
		_deal["world"] = _as_vector(_deal.get("world"))
		if _deal["world"] == Vector3.ZERO:
			_deal.clear()  # no spot to meet at
	_notify()


## A deal spot as saved: [x, y, z], the "(x, y, z)" string older saves wrote,
## or a Vector3 (replication).
static func _as_vector(raw: Variant) -> Vector3:
	if raw is Vector3:
		return raw
	if raw is Array and (raw as Array).size() >= 3:
		var a: Array = raw
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	if raw is String:
		var parts := (raw as String).trim_prefix("(").trim_suffix(")").split(",")
		if parts.size() >= 3:
			return Vector3(parts[0].to_float(), parts[1].to_float(), parts[2].to_float())
	return Vector3.ZERO


func _serialize() -> Dictionary:
	return {"deal": _deal.duplicate(), "sold": _sold}


func _notify() -> void:
	deals_changed.emit()


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1 or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc_id(peer_id, _serialize())


func _push_state() -> void:
	if not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc(_serialize())


@rpc("authority", "call_remote", "reliable")
func _apply_state(data: Dictionary) -> void:
	_load_state(data)


func _toast_all(text: String, good: bool) -> void:
	var kind := UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN
	UIManager.toast(text, kind, 2.6)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_toast.rpc(text, good)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String, good: bool) -> void:
	var kind := UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN
	UIManager.toast(text, kind, 2.6)
