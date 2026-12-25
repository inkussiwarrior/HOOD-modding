extends Node

## Autoload: HqRaid
##
## Hot Syndicate's "Fight off the Harbour Boys". Three Harbour squads appear
## on foot about a block out from the Kastel HQ yard, out of sight of the
## crew, and march in over the navmesh ([method GangNpc.march_to]). They draw
## on the first player they see and kick shut doors on the way to whoever
## they hunt. Kastel at the house (Tino, Zakaria, street crew) shoot back on
## their own through [NpcGuard].
##
## It plays like a heist: a dead player spectates the living, and if the whole
## crew goes down the HEIST FAILED card runs, every printer on the HQ racks is
## taken, the raiders vanish, and everyone wakes up at their spawn.
##
## Win = every squad is in and every raider is down.
## Nothing starts it on its own; call [method server_start] on the server.

signal raid_changed
## Server. The fight was decided.
signal raid_finished(won: bool)

const FACTION := &"harbour"
const SQUADS := 3
const CREW_PER_SQUAD := 3
const SQUAD_STAGGER := 4.0
## "A block away": the ring around the HQ point squads spawn on.
const SPAWN_RING := Vector2(42.0, 62.0)
## A spawn point this close to a player is skipped, so nobody pops in on screen.
const SPAWN_CLEAR := 26.0
## The walk in must end this close to HQ, or the spot is a dead end.
const SPAWN_REACH := 12.0
const SPAWN_TRIES := 18
## First tries stay in the squad's own slice of the ring.
const SPAWN_SECTOR_TRIES := 9
## Inside this of the yard, or of a player, a raider goes for the nearest
## player without needing to see one first.
const ENGAGE_RADIUS := 20.0
const AGGRO_RADIUS := 110.0
## Out of sight this long, a raider re-reads where the crew is.
const RAIDER_LOSE_SIGHT := 8.0
const FAIL_HOLD := 5.0
const POLL_SECONDS := 0.5

var _running := false
var _hold := false
## Bumped by every loss and by reset(): the FAIL_HOLD wait of an earlier
## loss does not release a later one's hold.
var _hold_token := 0

# Server only. Untyped: entries can be freed under us.
var _raiders: Array = [] ## GangNpc
var _squads_spawned := 0
var _poll_left := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if Net != null and Net.has_signal("peer_ready"):
		Net.peer_ready.connect(_on_peer_ready)
	if SaveGame != null and SaveGame.has_signal("household_wiped"):
		SaveGame.household_wiped.connect(reset)


func reset() -> void:
	_despawn_all()
	_running = false
	_hold = false
	_hold_token += 1
	_notify()
	_push_state()


func is_running() -> bool:
	return _running


## The HEIST FAILED card is up; dead players stay down until it ends.
func crew_on_hold() -> bool:
	return _hold


# --------------------------------------------------------------------------
# Server
# --------------------------------------------------------------------------

func server_start() -> void:
	if not NetUtil.is_server(self) or _running or _hold:
		return
	# Never on top of a heist, mission or job (the flat raid guard).
	if Turf != null and Turf.raid_blocker() != "":
		return
	var hq := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF)
	if hq == Vector3.ZERO or WorldRuntime.current == null:
		return
	_despawn_all()
	_running = true
	_squads_spawned = 0
	_toast_all("Harbour Boys are coming for HQ on foot. Hold the house!", false)
	_notify()
	_push_state()
	var used: Array[Vector3] = []
	var bias := randf() * TAU
	for i in SQUADS:
		if i > 0:
			await get_tree().create_timer(SQUAD_STAGGER).timeout
		if not _running:
			return
		_spawn_squad(i, hq, bias, used)


func on_player_down(_player: Player = null) -> void:
	if not NetUtil.is_server(self) or not _running:
		return
	_check_wipe.call_deferred()


func _spawn_squad(index: int, hq: Vector3, bias: float, used: Array[Vector3]) -> void:
	var spot := _squad_spot(index, hq, bias, used)
	used.append(spot)
	_squads_spawned += 1
	for i in CREW_PER_SQUAD:
		var offset := Vector3(randf_range(-1.8, 1.8), 0.0, randf_range(-1.8, 1.8))
		var at := NpcNav.closest_point(spot + offset) if NpcNav.is_ready() else spot + offset
		var body := WorldRuntime.spawn_npc(&"mafia", at, 2.0, "", "", NodePath(), 0.0,
			{"faction": FACTION}) as GangNpc
		if body == null:
			continue
		body.set_meta(&"hq_raider", true)
		body.lose_sight_seconds = RAIDER_LOSE_SIGHT
		body.march_to(hq + Vector3(randf_range(-3.0, 3.0), 0.0, randf_range(-3.0, 3.0)))
		_raiders.append(body)


## Placed sockets first. Otherwise a navmesh point on the ring, one sector per
## squad, out of every player's sight line range, that actually walks to HQ.
func _squad_spot(index: int, hq: Vector3, bias: float, used: Array[Vector3]) -> Vector3:
	var sockets := QuestSocket.all_of(QuestSocket.HARBOUR_RAID_SPAWN)
	if index < sockets.size():
		return sockets[index].global_position
	var sector := bias + TAU * float(index) / float(SQUADS)
	var best := Vector3.INF
	var best_gap := INF
	for attempt in SPAWN_TRIES:
		var spread := 0.55 if attempt < SPAWN_SECTOR_TRIES else PI
		var angle := sector + randf_range(-spread, spread)
		var dist := randf_range(SPAWN_RING.x, SPAWN_RING.y)
		var guess := hq + Vector3(cos(angle), 0.0, sin(angle)) * dist
		if not NpcNav.is_ready():
			return guess
		var spot := NpcNav.closest_point(guess)
		# Snapped into a building, onto a roof, or back toward the yard.
		if _flat(spot, guess) > 8.0 or absf(spot.y - hq.y) > 2.5 \
				or _flat(spot, hq) < SPAWN_RING.x * 0.75:
			continue
		if _player_within(spot, SPAWN_CLEAR) or _near_used(spot, used):
			continue
		var path := NpcNav.path_toward(spot, hq)
		if path.is_empty():
			continue
		var gap := _flat(path[path.size() - 1], hq)
		if gap <= SPAWN_REACH:
			return spot
		if gap < best_gap:
			best_gap = gap
			best = spot
	if best != Vector3.INF:
		return best
	return hq + Vector3(cos(sector), 0.0, sin(sector)) * SPAWN_RING.x


func _player_within(at: Vector3, radius: float) -> bool:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and not player.is_dead() and _flat(player.global_position, at) < radius:
			return true
	return false


func _near_used(at: Vector3, used: Array[Vector3]) -> bool:
	for other: Vector3 in used:
		if _flat(other, at) < 8.0:
			return true
	return false


func _process(delta: float) -> void:
	# The title-screen world runs offline as its own server: no household
	# ticks there (orders, spawns, polls) between sessions.
	if not NetUtil.is_server(self) or not _running or not Net.is_online():
		return
	_poll_left -= delta
	if _poll_left > 0.0:
		return
	_poll_left = POLL_SECONDS
	_tick()


func _tick() -> void:
	var hq := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF)
	var alive: Array = []
	for entry: Variant in _raiders:
		if not is_instance_valid(entry):
			continue
		var npc := entry as GangNpc
		if npc == null or npc.is_queued_for_deletion() or npc.is_dead():
			continue
		alive.append(npc)
		_engage(npc, hq)
	_raiders = alive
	if _squads_spawned >= SQUADS and _raiders.is_empty():
		_win()


## Marching raiders hunt on sight by themselves. At the yard (or right on top
## of a player) they stop waiting to see someone and go for the nearest one.
func _engage(npc: GangNpc, hq: Vector3) -> void:
	if npc.is_hunting():
		return
	var target := _nearest_living(npc.global_position)
	if target == null:
		return
	var dist := _flat(target.global_position, npc.global_position)
	var at_yard := hq != Vector3.ZERO and _flat(npc.global_position, hq) <= ENGAGE_RADIUS
	if dist <= ENGAGE_RADIUS or (at_yard and dist <= AGGRO_RADIUS):
		npc.join_chase(target)


func _check_wipe() -> void:
	if not _running or _hold:
		return
	var total := 0
	var living := 0
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not is_instance_valid(player):
			continue
		total += 1
		if not player.is_dead():
			living += 1
	if total > 0 and living == 0:
		# Nobody is left standing to revive the downed: they die with the crew.
		for node: Node in get_tree().get_nodes_in_group(&"player"):
			var downed := node as Player
			if downed != null and downed.is_downed():
				downed.bleed_out()
		_lose()


func _win() -> void:
	_running = false
	_raiders.clear()
	_toast_all("The Harbour Boys are done. HQ holds.", true)
	_respawn_dead()
	_notify()
	_push_state()
	raid_finished.emit(true)


func _lose() -> void:
	_running = false
	_hold = true
	var taken := _wipe_hq_printers()
	_despawn_all()
	var info := {
		"name": "Kastel HQ",
		"header": Loc.plural("Harbour Boys took %d printer. Lost items:",
			"Harbour Boys took %d printers. Lost items:", taken) % taken,
		"empty": "Nothing else lost.",
		"cash": 0,
	}
	if Heists != null:
		Heists._announce_wipe(info)
	raid_finished.emit(false)
	_notify()
	_push_state()
	_hold_token += 1
	var token := _hold_token
	await get_tree().create_timer(FAIL_HOLD).timeout
	if not _hold or token != _hold_token:
		return
	_hold = false
	_respawn_all()
	_notify()
	_push_state()


## Strips every printer rack inside Kastel HQ. Returns printers taken.
func _wipe_hq_printers() -> int:
	var taken := 0
	for node: Node in get_tree().get_nodes_in_group(MoneyPrinterCatalog.GROUP_RACK):
		var rack := node as MoneyPrinterRack
		if rack == null or rack.has_meta(&"build_ghost") or not _in_hq(rack):
			continue
		taken += rack.server_wipe_printers()
	return taken


## Inside Kastel HQ (its build zone or under the HQ node).
func in_hq(node: Node3D) -> bool:
	return node != null and _in_hq(node)


func _in_hq(node: Node3D) -> bool:
	for zone_node: Node in get_tree().get_nodes_in_group(ApartmentZone.GROUP):
		var zone := zone_node as ApartmentZone
		if zone == null or (StringName(zone.property_id) != GameState.HQ_PROPERTY \
				and String(zone.name) != "KastelBuildZone"):
			continue
		if zone.contains_point(node.global_position) \
				or zone.contains_point(node.global_position + Vector3.UP * 0.5):
			return true
	var walk: Node = node
	while walk != null:
		if String(walk.name) == "KASTEL_APT" or String(walk.name) == "KastelHQ":
			return true
		walk = walk.get_parent()
	return false


func _despawn_all() -> void:
	for npc: Variant in _raiders:
		if is_instance_valid(npc):
			(npc as Node).queue_free()
	_raiders.clear()
	if not is_inside_tree():
		return
	# Bodies from a raid that was cut short (save reload, household wipe).
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as GangNpc
		if npc != null and npc.faction == FACTION and npc.has_meta(&"hq_raider"):
			npc.queue_free()


func _respawn_dead() -> void:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and is_instance_valid(player) and player.is_dead():
			player.respawn_at_default()


func _respawn_all() -> void:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and is_instance_valid(player):
			player.respawn_at_default()


func _nearest_living(from: Vector3) -> Player:
	var best: Player
	var best_d := INF
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not is_instance_valid(player) or player.is_dead():
			continue
		var d := player.global_position.distance_squared_to(from)
		if d < best_d:
			best_d = d
			best = player
	return best


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# --------------------------------------------------------------------------
# Replication
# --------------------------------------------------------------------------

func _notify() -> void:
	raid_changed.emit()


func _push_state() -> void:
	if not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc(_running, _hold)


@rpc("authority", "call_remote", "reliable")
func _apply_state(running: bool, hold: bool) -> void:
	_running = running
	_hold = hold
	_notify()


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1 or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc_id(peer_id, _running, _hold)


func _toast_all(text: String, good: bool) -> void:
	var kind := UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN
	UIManager.world_event(text, kind)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_toast.rpc(text, good)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String, good: bool) -> void:
	var kind := UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN
	UIManager.world_event(text, kind)
