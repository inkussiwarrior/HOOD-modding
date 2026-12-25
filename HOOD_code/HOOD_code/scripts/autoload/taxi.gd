extends Node

## Autoload: Taxi
##
## The phone's TAXI app: call a cab to one of a few fixed stops and get
## dropped off there. The fare is a flag fall plus a rate per metre between
## where you stand and the stop, so the far side of town costs more. Paid
## from the pocket, like any street purchase.
##
## Server-authoritative: the rider asks, the host checks the fare and the
## rider's state, takes the cash, fades the rider's screen to black and moves
## them while it is dark.
##
## **Stops come from the world.** Every `taxi_<id>` [QuestSocket] in the
## loaded world is one stop, in scene order: the socket is the kerb spot (its
## -Z is where the rider faces), the text of its `label` after "Taxi stop: "
## is the name on the phone, and the area line is its node meta `taxi_area`
## or else the turf district under it ([method TurfCatalog.district_at]). A
## world with no taxi sockets falls back to [constant STOPS].

signal ride_started(stop: StringName)

const BASE_FARE := 20
const PER_METRE := 0.45
## Fares round to this many dollars.
const FARE_STEP := 5
## Closer than this to a stop and there is no ride to take.
const HERE_RADIUS := 18.0
## Seconds of black screen: fade in, hold (the move happens), fade out.
const FADE_IN := 0.55
const FADE_HOLD := 0.7
const FADE_OUT := 0.8

## Socket label prefix; the rest is the stop's name on the phone.
const LABEL_PREFIX := "Taxi stop:"
## Node meta on a taxi socket: the phone's area line (else the turf district).
const AREA_META := &"taxi_area"

## Fallback for a world without `taxi_<id>` sockets. `spot` / `yaw`: where the
## rider gets out and which way they face.
const STOPS: Array[Dictionary] = [
	{"id": &"kastel", "name": "KASTEL Parking", "area": "Kastel yard",
		"spot": Vector3(-88.86, 12.42, -110.0), "yaw": 0.0},
	{"id": &"hardware", "name": "Downtown Hardware", "area": "Downtown",
		"spot": Vector3(-30.0, 0.1, -5.5), "yaw": 0.0},
	{"id": &"trash", "name": "Trash Facility", "area": "Industrial docks",
		"spot": Vector3(-44.0, 0.1, 182.0), "yaw": PI},
	{"id": &"pizzeria", "name": "Midtown Pizzeria", "area": "Midtown",
		"spot": Vector3(199.6, 0.2, 18.0), "yaw": PI * 0.5},
]


## The loaded world's stops built once per world ([method stops]).
var _world_stops: Array[Dictionary] = []
var _stops_world_id := 0


## The loaded world's stops (`{id, name, area, spot, yaw}`), in scene order.
func stops() -> Array[Dictionary]:
	var world := WorldRuntime.current if is_inside_tree() else null
	var key := world.get_instance_id() if world != null and world.is_inside_tree() else 0
	if key != _stops_world_id or (key != 0 and _world_stops.is_empty()):
		_stops_world_id = key
		_world_stops = _sockets_as_stops() if key != 0 else []
	return _world_stops if not _world_stops.is_empty() else STOPS


func stop(id: StringName) -> Dictionary:
	for row: Dictionary in stops():
		if StringName(row["id"]) == id:
			return row
	return {}


## One stop row per `taxi_<id>` socket in the tree (the first one per id).
func _sockets_as_stops() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen := {}
	for node: Node in get_tree().get_nodes_in_group(QuestSocket.GROUP):
		var socket := node as QuestSocket
		if socket == null or not String(socket.socket_id).begins_with("taxi_"):
			continue
		var id := StringName(String(socket.socket_id).trim_prefix("taxi_"))
		if id == &"" or seen.has(id):
			continue
		seen[id] = true
		var name := socket.label.strip_edges()
		if name.begins_with(LABEL_PREFIX):
			name = name.substr(LABEL_PREFIX.length()).strip_edges()
		var at := socket.global_position
		var area := String(socket.get_meta(AREA_META, ""))
		if area.is_empty():
			area = String(TurfCatalog.district_at(at).get("name", ""))
		out.append({"id": id, "name": name if not name.is_empty() else String(id).capitalize(),
			"area": area, "spot": at, "yaw": socket.global_rotation.y})
	return out


## Where [param id] drops riders in the loaded world.
func spot_of(id: StringName) -> Vector3:
	var row := stop(id)
	return row["spot"] if not row.is_empty() else Vector3.ZERO


func yaw_of(id: StringName) -> float:
	return float(stop(id).get("yaw", 0.0))


## Ground distance from [param from] to the stop.
func distance_to(id: StringName, from: Vector3) -> float:
	var at := spot_of(id)
	return Vector2(at.x - from.x, at.z - from.z).length()


## What a ride from [param from] to [param id] costs.
func fare(id: StringName, from: Vector3) -> int:
	var raw := float(BASE_FARE) + distance_to(id, from) * PER_METRE
	return maxi(BASE_FARE, int(roundf(raw / FARE_STEP)) * FARE_STEP)


func is_here(id: StringName, from: Vector3) -> bool:
	return distance_to(id, from) < HERE_RADIUS


## Why [param player] cannot ride to [param id] right now, or "".
func blocker(id: StringName, player: Player) -> String:
	if player == null:
		return "No signal."
	if stop(id).is_empty():
		return "The dispatcher doesn't know that address."
	if player.is_dead() or player.is_ragdolling():
		return "You can't make the call right now."
	if player.is_in_vehicle():
		return "Get out of the car first."
	if _is_wanted(player):
		return "No cab stops for someone the cops are chasing."
	if Heists != null and Heists.is_running():
		return "No cabs during a job. Finish the heist first."
	if is_here(id, player.global_position):
		return "You're already here."
	if GameState.funds_for(CardSellers.TAXI, player) < fare(id, player.global_position):
		return "Not enough $ for the fare."
	return ""


# --------------------------------------------------------------------------
# Requests
# --------------------------------------------------------------------------

func request_ride(id: StringName) -> void:
	var player := UIManager.local_player as Player
	if NetUtil.is_server(self):
		var why := server_ride(id, player)
		if not why.is_empty():
			UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)
	elif multiplayer.multiplayer_peer != null:
		_rpc_ride.rpc_id(NetUtil.SERVER_ID, String(id))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_ride(id: String) -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.sender_player(self)
	var why := server_ride(StringName(id), player)
	if not why.is_empty() and player != null:
		_rpc_refused.rpc_id(player.peer_id, why)


@rpc("authority", "call_remote", "reliable")
func _rpc_refused(why: String) -> void:
	UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)


## Host: charge [param player] and drive them to [param id]. "" on success.
func server_ride(id: StringName, player: Player) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	var why := blocker(id, player)
	if not why.is_empty():
		return why
	var cost := fare(id, player.global_position)
	if not GameState.try_pay(cost, CardSellers.TAXI, player):
		return "Not enough $ for the fare."
	var at := spot_of(id)
	var yaw := yaw_of(id)
	var label := String(stop(id).get("name", "the stop"))
	if player.is_local or multiplayer.multiplayer_peer == null:
		_begin_ride(String(id), label, cost)
	else:
		_rpc_begin_ride.rpc_id(player.peer_id, String(id), label, cost)
	_arrive_later(player, at, yaw)
	return ""


func _arrive_later(player: Player, at: Vector3, yaw: float) -> void:
	await get_tree().create_timer(FADE_IN + FADE_HOLD * 0.4).timeout
	if not is_instance_valid(player) or player.is_dead():
		return
	if player.carry != null:
		player.carry.force_drop()
	player.apply_owned_teleport(_ground(at))
	if player.is_local or multiplayer.multiplayer_peer == null:
		_face(yaw)
	else:
		_rpc_face.rpc_id(player.peer_id, yaw)


@rpc("authority", "call_remote", "reliable")
func _rpc_begin_ride(id: String, label: String, cost: int) -> void:
	_begin_ride(id, label, cost)


## Rider: phone away, screen to black, "Taxi to ..." toast.
func _begin_ride(id: String, label: String, cost: int) -> void:
	UIManager.close(&"phone")
	var hud := UIManager.hud_node()
	if hud != null and hud.has_method(&"play_black_fade"):
		hud.call(&"play_black_fade", FADE_IN, FADE_HOLD, FADE_OUT)
	Sfx.play_ui(&"car_parking_brake", -8.0)
	UIManager.toast("Taxi to %s.  -%s" % [label, GameState.format_money(cost)],
		UIManager.ToastKind.INFO, 2.6)
	ride_started.emit(StringName(id))


@rpc("authority", "call_remote", "reliable")
func _rpc_face(yaw: float) -> void:
	_face(yaw)


func _face(yaw: float) -> void:
	var player := UIManager.local_player as Player
	if player != null:
		player.rotation.y = yaw


## The floor under [param at] (sockets and spots sit at street level; a ray
## settles small height errors so nobody lands inside the kerb).
func _ground(at: Vector3) -> Vector3:
	var world := WorldRuntime.current
	if world == null or not world.is_inside_tree():
		return at
	var space := world.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 2.5, at + Vector3.DOWN * 4.0, 1)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return at + Vector3.UP * 0.1
	return (hit["position"] as Vector3) + Vector3.UP * 0.05


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

func _is_wanted(player: Player) -> bool:
	for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		if node.has_method(&"is_player_wanted") and bool(node.call(&"is_player_wanted", player)):
			return true
	return false
