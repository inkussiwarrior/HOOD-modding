extends Node

## Autoload: WorldEvents
##
## Random things that happen to a player (a stick-up, a citizen asking for a
## loan, two officers at the door, a gang shootout). The host owns everything:
## per-player clocks that only run while a row's conditions pass, a
## session-wide gap, the spawn search, and the list of events running. Rows
## and their hooks live in [WorldEventCatalog]. One event runs at a time and
## the rows share a quiet gap ([method start_blocker]).
##
## Clocks are per account (a rejoin does not reset them) and per session (not
## saved): a fresh session rolls a fresh wait, which is never shorter than the
## row's `every_minutes` low end of free-roam time.
##
## What outlives a session is saved under `household.events`
## ([method to_save_dict]): loans out ([member loans]), a police visit still
## waiting at the door ([member visit]), the grudge from the last visit,
## when the household was last WANTED, each player's latest crime
## ([member crimes], for the cop stop) and the play-time gaps of rows that
## happen at most once per so much play ([member play_wait]).
##
## Clients only report whether they sit in a blocking window or a cinematic
## ([method _rpc_busy], on change), since the host cannot see their screens.

signal event_started(id: StringName, peer: int, node: Node)
signal event_ended(id: StringName, peer: int)

## Seconds between two looks at the rows (clocks step by this much).
const TICK := 2.0
## Kastel HQ's room box is grown by this much for the yard and ramp.
const HQ_MARGIN := 6.0
## A failed spawn search tries again after this many seconds of eligible time.
const RETRY_SECONDS := 90.0
## World, props, vehicles: what hides a body from a player ([method unseen]).
const SIGHT_MASK := 1 | 16 | 128
## Candidate spots around the player per search ([method spawn_candidates]).
const SEARCH_ANGLES: Array[float] = [0.0, 35.0, -35.0, 70.0, -70.0, 110.0, -110.0, 180.0]

## Off: no clock runs (smoke and probes turn it off; `--no-world-events`).
var enabled := not OS.get_cmdline_user_args().has("--no-world-events")
var rng := RandomNumberGenerator.new()

## "<account>|<event>" -> {have: float, need: float} (seconds).
var _clocks: Dictionary = {}
## event id -> Time.get_ticks_msec() of its last start (session gap).
var _last_start: Dictionary = {}
## Running events: {id, peer, key, node}.
var _active: Array[Dictionary] = []
## peer -> true while that client has a blocking window or a cinematic up.
var _busy: Dictionary = {}
## The one spawn search in flight, else empty.
var _search: Dictionary = {}
var _tick_left := TICK
var _sent_busy := false
var _busy_left := 0.0

## Household (saved). Money lent to borrowers and not settled yet:
## {amount, back, due (GameState.clock), returns, name, model, account}.
## A non-returner's row is dropped on its due day and nothing says so.
var loans: Array[Dictionary] = []
## Household (saved). The police visit waiting on someone to come home:
## {property, apt, left (real seconds)}; empty = none. The running
## [PoliceVisitEvent] keeps it current and clears it when it resolves.
var visit: Dictionary = {}
## Household (saved). The last visit ended on a shut door or "got a warrant?":
## the next one starts more suspicious.
var visit_grudge := false
## Household (saved). [method GameState.clock] when anyone was last WANTED; -1 = never.
var last_wanted := -1.0
## Household (saved). Each account's latest crime ([method note_crime]):
## account id -> {kind (String, a [constant WorldEventCatalog.CRIMES] key),
## at ([method GameState.clock])}. The cop stop asks about it and clears it.
var crimes: Dictionary = {}
## Household (saved). Rows with `play_gap_minutes`: event id (String) ->
## seconds of host play time left before the row may start again
## ([method play_left]). A missing id is a full gap (a new household waits).
var play_wait: Dictionary = {}

## `--event=<id>` (debug builds): forced once on the host's own player.
var _cli_event := &""
var _cli_wait := 6.0


func _ready() -> void:
	rng.randomize()
	call_deferred(&"_connect_net")
	if OS.is_debug_build():
		for arg: String in OS.get_cmdline_user_args():
			if arg.begins_with("--event="):
				_cli_event = StringName(arg.trim_prefix("--event="))


func _connect_net() -> void:
	Net.session_started.connect(reset)
	Net.session_ended.connect(func(_reason: String) -> void: reset())
	Net.peer_left.connect(func(peer: int) -> void: _busy.erase(peer))
	if Gangs != null:
		Gangs.reported.connect(_on_gang_report)


## Host start / leave: every clock and running event forgotten. The saved
## household part ([method reset_household]) is SaveGame's to clear.
func reset() -> void:
	_clocks.clear()
	_last_start.clear()
	_busy.clear()
	_search = {}
	_active.clear()
	_sent_busy = false
	_tick_left = TICK


func _process(delta: float) -> void:
	if not Net.is_online() or WorldRuntime.current == null:
		return
	if not Net.is_server():
		_report_busy(delta)
		return
	if not _search.is_empty():
		_step_search()
	if _cli_event != &"":
		_tick_cli_event(delta)
	_tick_left -= delta
	if _tick_left > 0.0:
		return
	_tick_left = TICK
	_tick(TICK)


# --------------------------------------------------------------------------
# Clocks
# --------------------------------------------------------------------------

func _tick(step: float) -> void:
	_prune()
	_note_wanted()
	if not enabled:
		return
	_tick_saved()
	_tick_play(step)
	for id: Variant in WorldEventCatalog.ids():
		var row := WorldEventCatalog.row(id)
		if not household_ok(row) or play_left(id) > 0.0:
			continue
		if bool(row.get("idle_step", false)):
			_idle_step(row)
		for player: Player in _players():
			if player_blocker(player, row) != "":
				continue
			var clock := clock_of(player, id)
			clock["have"] = float(clock["have"]) + step
			if float(clock["have"]) >= float(clock["need"]) and start_blocker(id) == "" \
					and _search.is_empty():
				if row.has("spawn"):
					begin_search(id, player)
				else:
					_start_placed(id, player)


## A row with `idle_step` gets its hook's static `idle_step(row)` every tick
## while it is live: a small step of preparation (the gang shootout looks
## for its street corners one at a time), never anything heavy.
func _idle_step(row: Dictionary) -> void:
	# Kept per path: load() goes through the resource cache's lock and path
	# lookup every tick.
	var path := String(row.get("handler", ""))
	var script: GDScript = _idle_scripts.get(path)
	if script == null and not _idle_scripts.has(path):
		script = load(path) as GDScript
		_idle_scripts[path] = script
	if script != null:
		script.call(&"idle_step", row)


## [method _idle_step]'s handler scripts by path (null = failed to load).
var _idle_scripts := {}


## The row's household condition ([method Story.check]); empty = always.
func household_ok(row: Dictionary) -> bool:
	var cond: Dictionary = row.get("when", {})
	return cond.is_empty() or Story.check(cond, get_tree())


## Seconds of host play time before [param id] may start again (rows with
## `play_gap_minutes`, saved in [member play_wait]); 0 = it may, or the row
## has no such gap.
func play_left(id: StringName) -> float:
	var gap := float(WorldEventCatalog.row(id).get("play_gap_minutes", 0.0)) * 60.0
	if gap <= 0.0:
		return 0.0
	return float(play_wait.get(String(id), gap))


## Host: [param id] waits [param seconds] of play time (a start sets the full
## gap; a stop that never reached its talk gives most of it back).
func set_play_left(id: StringName, seconds: float) -> void:
	play_wait[String(id)] = maxf(0.0, seconds)


## The play-time gaps run down while anyone is in the session (host clock).
func _tick_play(step: float) -> void:
	if _players().is_empty():
		return
	for id: Variant in WorldEventCatalog.ids():
		var left := play_left(id)
		if left > 0.0:
			play_wait[String(id)] = maxf(0.0, left - step)


## Why [param id] cannot start anywhere right now ("" = it can): running
## events, the session gap.
func start_blocker(id: StringName) -> String:
	var row := WorldEventCatalog.row(id)
	if row.is_empty():
		return "no such event"
	if active_count(id) >= int(row.get("max_active", 1)):
		return "already running"
	if any_active():
		return "another event is running"
	var now := Time.get_ticks_msec()
	var gap := float(row.get("session_gap_minutes", 0.0)) * 60000.0
	if _last_start.has(id) and now - int(_last_start[id]) < gap:
		return "too soon after the last one"
	var shared := WorldEventCatalog.SHARED_GAP_MINUTES * 60000.0
	for other: Variant in _last_start:
		if now - int(_last_start[other]) < shared:
			return "too soon after another event"
	return ""


## {have, need} seconds for this player's account and [param id]; a new one
## rolls its wait from the row's `every_minutes`.
func clock_of(player: Player, id: StringName) -> Dictionary:
	var key := "%s|%s" % [Jobs.key_of(player), id]
	if not _clocks.has(key):
		_clocks[key] = {"have": 0.0, "need": roll_wait(id)}
	return _clocks[key]


func roll_wait(id: StringName) -> float:
	var span: Array = WorldEventCatalog.row(id).get("every_minutes", [60.0, 60.0])
	var low := float(span[0]) if span.size() > 0 else 60.0
	var high := float(span[1]) if span.size() > 1 else low
	return rng.randf_range(low, maxf(low, high)) * 60.0


func _players() -> Array[Player]:
	var out: Array[Player] = []
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Player
		if p != null and is_instance_valid(p) and p.is_inside_tree():
			out.append(p)
	return out


# --------------------------------------------------------------------------
# Who can it happen to
# --------------------------------------------------------------------------

## Host: why [param row] cannot happen to [param player] now ("" = it can).
## The `player` conditions of the row; see [WorldEventCatalog].
func player_blocker(player: Player, row: Dictionary) -> String:
	if player == null or not is_instance_valid(player):
		return "no player"
	if player.is_dead() or player.is_downed() or player.is_ragdolling():
		return "down"
	var cond: Dictionary = row.get("player", {})
	if bool(cond.get("on_foot", false)) and player.net_skate.x > 0.5:
		return "on a board"
	if bool(cond.get("crime", false)) and last_crime(player).is_empty():
		return "no crime on record"
	var free_roam := bool(cond.get("free_roam", false))
	if not free_roam and not bool(cond.get("calm", false)):
		return ""
	if free_roam:
		if player.is_in_vehicle():
			return "in a vehicle"
		if player.is_sitting():
			return "seated"
	var why := session_blocker()
	if why != "":
		return why
	if free_roam:
		if peer_busy(player.peer_id):
			return "in a window or cinematic"
		if _talking(player):
			return "talking to someone"
	if _wanted(player):
		return "wanted"
	return place_blocker(player.global_position) if free_roam else ""


## Why nothing random should start for anyone right now ("" = it may): a
## heist or mission (or its summary), the HQ raid, a turf fight or flat raid.
func session_blocker() -> String:
	if Heists != null and (not Heists.is_idle() or Heists.summary_playing()):
		return "heist or mission running"
	if HqRaid != null and HqRaid.is_running():
		return "HQ raid"
	if Turf != null and Turf.is_busy():
		return "turf fight"
	return ""


## Host: why an event's talk cannot open on [param player]'s screen now
## ("" = it can): down, driving, seated, a window or cinematic up (a phone
## call is a window), already talking to someone, a heist or fight running.
func talk_blocker(player: Player) -> String:
	if player == null or not is_instance_valid(player):
		return "no player"
	if player.is_dead() or player.is_downed() or player.is_ragdolling():
		return "down"
	if player.is_in_vehicle():
		return "in a vehicle"
	if player.is_sitting():
		return "seated"
	if peer_busy(player.peer_id):
		return "in a window or cinematic"
	if _talking(player):
		return "talking to someone"
	return session_blocker()


## Why a spot is not "outside on the street" ("" = it is): the sewers and
## the venues in them ([method SewerChunk.holds]; a low street at -3 / -4 m
## is still the street), any building interior (the crib, flats, shops),
## an owned place, Kastel HQ and its yard, a heist site.
func place_blocker(at: Vector3) -> String:
	var tree := get_tree()
	if SewerChunk.holds(at, tree):
		return "underground"
	if BuildingInterior.around(at + Vector3.UP * 0.5, tree) != null:
		return "indoors"
	if Story.in_owned_place(at):
		return "owned place"
	if RealEstate != null:
		var hq := RealEstate.property_bounds(GameState.HQ_PROPERTY)
		if hq.size != Vector3.ZERO and hq.grow(HQ_MARGIN).has_point(at):
			return "Kastel HQ"
	for node: Node in tree.get_nodes_in_group(HeistSite.GROUP):
		var site := node as HeistSite
		if site != null and site.contains_point(at, 2.0):
			return "heist site"
	return ""


## A client's blocking window / cinematic, as last reported; the host's own
## screen is read directly.
func peer_busy(peer: int) -> bool:
	if peer == multiplayer.get_unique_id():
		return _local_busy()
	return bool(_busy.get(peer, false))


func _local_busy() -> bool:
	return UIManager.has_blocking_window() or UIManager.cinematic


func _talking(player: Player) -> bool:
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc != null and npc._talking_to == player.peer_id:
			return true
	return false


func _wanted(player: Player) -> bool:
	for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		if node.has_method(&"is_player_wanted") and bool(node.call(&"is_player_wanted", player)):
			return true
	return false


func _report_busy(delta: float) -> void:
	_busy_left -= delta
	if _busy_left > 0.0:
		return
	_busy_left = 0.5
	# A join still connecting is "online" with no link yet: an RPC then is an
	# engine error (one in every join's log). The state is sent once it is up.
	var link := multiplayer.multiplayer_peer
	if link == null or link.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	var busy := _local_busy()
	if busy == _sent_busy:
		return
	_sent_busy = busy
	_rpc_busy.rpc_id(1, busy)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_busy(on: bool) -> void:
	if Net.is_server():
		_busy[multiplayer.get_remote_sender_id()] = on


# --------------------------------------------------------------------------
# Spawn search
# --------------------------------------------------------------------------

## Host: look for a spot to start [param id] near [param player]. The navmesh
## work runs on a worker thread ([method NpcNav.request_flat_walk]); the
## result lands a frame or two later in [method _step_search].
func begin_search(id: StringName, player: Player, forced: bool = false,
		extra: Dictionary = {}) -> void:
	var row := WorldEventCatalog.row(id)
	_search = {
		"id": id,
		"player": player,
		"forced": forced,
		"extra": extra,
		"spots": spawn_candidates(player, row.get("spawn", {})),
		"job": null,
		"started": Time.get_ticks_msec(),
	}


## Spots around [param player] at the row's distances, in preference order:
## with `behind`, the arc behind their facing first (out of view), the front last.
func spawn_candidates(player: Player, spec: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	var low := float(spec.get("min", 20.0))
	var high := float(spec.get("max", 30.0))
	var forward := -player.global_basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.0001 else Vector3.FORWARD
	var base := -forward if bool(spec.get("behind", true)) else forward
	var at := player.global_position
	for dist: float in [lerpf(low, high, 0.6), low, high]:
		for deg: float in SEARCH_ANGLES:
			var dir := base.rotated(Vector3.UP, deg_to_rad(deg))
			out.append(at + dir * dist)
	return out


func _step_search() -> void:
	var player := _search_player()
	var id := StringName(_search.get("id", &""))
	var row := WorldEventCatalog.row(id)
	var forced := bool(_search.get("forced", false))
	if player == null or not is_instance_valid(player) or row.is_empty() \
			or (not forced and player_blocker(player, row) != ""):
		_search = {}
		return
	var spots: PackedVector3Array = _search["spots"]
	if not NpcNav.is_ready():
		_finish_search(_ground_spot(spots, player.global_position, forced))
		return
	var job := _search.get("job") as NpcNav.PathJob
	if job == null:
		job = NpcNav.request_flat_walk(player.global_position, spots, 8.0)
		_search["job"] = job
		return
	if not job.is_done():
		return
	var spec: Dictionary = row.get("spawn", {})
	var cap := float(spec.get("max_path", 60.0))
	for i in job.found_at.size():
		var at := job.found_at[i]
		if place_blocker(at) != "":
			continue
		if NpcNav.path_length(job.found_paths[i]) > cap:
			continue
		_finish_search(at)
		return
	# Nothing walkable outside: a forced start still goes, on plain ground.
	_finish_search(_ground_spot(spots, player.global_position, forced))


## No navmesh (or nothing reachable): the first spot with floor under it that
## is outside. [param forced] falls back to 6 m behind the player.
func _ground_spot(spots: PackedVector3Array, near: Vector3, forced: bool) -> Vector3:
	var space: PhysicsDirectSpaceState3D = null
	if WorldRuntime.current != null and WorldRuntime.current.is_inside_tree():
		space = WorldRuntime.current.get_world_3d().direct_space_state
	for spot: Vector3 in spots:
		var ground := _floor_under(space, spot, near.y)
		if ground != Vector3.INF and place_blocker(ground) == "":
			return ground
	if forced:
		var player := _search_player()
		if player != null:
			var back := player.global_basis.z
			back.y = 0.0
			back = back.normalized() if back.length_squared() > 0.0001 else Vector3.BACK
			var spot := _floor_under(space, near + back * 6.0, near.y)
			return spot if spot != Vector3.INF else near + back * 6.0
	return Vector3.INF


static func _floor_under(space: PhysicsDirectSpaceState3D, spot: Vector3, ref_y: float) -> Vector3:
	if space == null:
		return Vector3.INF
	var query := PhysicsRayQueryParameters3D.create(
		Vector3(spot.x, ref_y + 2.5, spot.z), Vector3(spot.x, ref_y - 4.0, spot.z), 1)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return Vector3.INF
	return hit["position"]


## The searched-for player, or null once they left (never a freed cast).
func _search_player() -> Player:
	var raw: Variant = _search.get("player")
	return raw as Player if is_instance_valid(raw) else null


func _finish_search(at: Vector3) -> void:
	var player := _search_player()
	var id := StringName(_search.get("id", &""))
	var forced := bool(_search.get("forced", false))
	var extra: Dictionary = _search.get("extra", {})
	_search = {}
	if player == null or not is_instance_valid(player):
		return
	# A borrower coming back with the money is not this player's next event.
	if extra.has("loan"):
		if at == Vector3.INF or start_event(id, player, at, forced, extra) == null:
			postpone_loan(extra["loan"])
		return
	var clock := clock_of(player, id)
	if at == Vector3.INF:
		clock["have"] = maxf(0.0, float(clock["need"]) - RETRY_SECONDS)
		return
	_after_start(player, id, start_event(id, player, at, forced, extra), forced)


## A row with no `spawn` (the hook picks the place): no search, it starts or
## declines on the spot.
func _start_placed(id: StringName, player: Player, forced: bool = false) -> Node:
	var node := start_event(id, player, player.global_position, forced)
	_after_start(player, id, node, forced)
	return node


## The player's clock for [param id]: a start rolls the next wait, a decline
## looks again in [constant RETRY_SECONDS] of eligible time.
func _after_start(player: Player, id: StringName, node: Node, forced: bool) -> void:
	var clock := clock_of(player, id)
	if node == null:
		if not forced:
			clock["have"] = maxf(0.0, float(clock["need"]) - RETRY_SECONDS)
		return
	clock["have"] = 0.0
	clock["need"] = roll_wait(id)


## Host: runs the row's hook at [param at] for [param player] and tracks the
## node it returns until it leaves the tree. Null when the hook declined.
## [param forced] (F3) reaches the hook as the row's `forced` key; [param extra]
## keys are added to the row (a `loan` being paid back).
func start_event(id: StringName, player: Player, at: Vector3, forced: bool = false,
		extra: Dictionary = {}) -> Node:
	var row := WorldEventCatalog.row(id).duplicate()
	row["forced"] = forced
	for key: Variant in extra:
		row[key] = extra[key]
	var script := load(String(row.get("handler", ""))) as GDScript
	if script == null:
		push_warning("WorldEvents: %s has no handler script" % id)
		return null
	var node := script.call(&"start_event", row, player, at) as Node
	if node == null:
		return null
	_track(id, node, player.peer_id, Jobs.key_of(player))
	return node


func _track(id: StringName, node: Node, peer: int, key: String) -> void:
	var entry := {"id": id, "peer": peer, "key": key, "node": node}
	_active.append(entry)
	_last_start[id] = Time.get_ticks_msec()
	var gap := float(WorldEventCatalog.row(id).get("play_gap_minutes", 0.0)) * 60.0
	if gap > 0.0:
		set_play_left(id, gap)
	node.tree_exiting.connect(_on_event_node_gone.bind(entry), CONNECT_ONE_SHOT)
	event_started.emit(id, peer, node)


func _on_event_node_gone(entry: Dictionary) -> void:
	if _active.has(entry):
		_active.erase(entry)
		event_ended.emit(StringName(entry["id"]), int(entry["peer"]))


func _prune() -> void:
	for entry: Dictionary in _active.duplicate():
		if not is_instance_valid(entry.get("node")):
			_active.erase(entry)


func active_count(id: StringName) -> int:
	var count := 0
	for entry: Dictionary in _active:
		if StringName(entry["id"]) == id and is_instance_valid(entry.get("node")):
			count += 1
	return count


## The running event nodes of [param id] (tests, debug).
func active_nodes(id: StringName) -> Array[Node]:
	var out: Array[Node] = []
	for entry: Dictionary in _active:
		if StringName(entry["id"]) == id and is_instance_valid(entry.get("node")):
			out.append(entry["node"])
	return out


## Host: nobody would see [param body] go: no player within [param near],
## and none within [param far] with a clear line to it (the robber's rule).
func unseen(body: Node3D, near: float, far: float) -> bool:
	if body == null or not is_instance_valid(body) or not body.is_inside_tree():
		return true
	var skip := (body as CollisionObject3D).get_rid() if body is CollisionObject3D else RID()
	return _unseen_from(body.get_world_3d().direct_space_state, body.global_position, skip, near, far)


## [method unseen] for a bare world point (no node to make and free for it).
func unseen_at(point: Vector3, near: float, far: float) -> bool:
	var world := WorldRuntime.current
	if world == null or not world.is_inside_tree():
		return true
	return _unseen_from(world.get_world_3d().direct_space_state, point, RID(), near, far)


func _unseen_from(space: PhysicsDirectSpaceState3D, at: Vector3, skip: RID, near: float,
		far: float) -> bool:
	var chest := at + Vector3.UP * 1.3
	for player: Player in _players():
		var dist := at.distance_to(player.global_position)
		if dist < near:
			return false
		if dist < far and not player.is_dead() and space != null:
			var exclude: Array[RID] = [player.get_rid()]
			if skip.is_valid():
				exclude.append(skip)
			var eye := player.global_position + Vector3.UP * 1.6
			if NpcCombat.segment_clear(space, eye, chest, exclude, SIGHT_MASK):
				return false
	return true


## Any event of any row running right now.
func any_active() -> bool:
	for entry: Dictionary in _active:
		if is_instance_valid(entry.get("node")):
			return true
	return false


func is_searching() -> bool:
	return not _search.is_empty()


# --------------------------------------------------------------------------
# Household state (saved)
# --------------------------------------------------------------------------

## SaveGame (host start, wipe): nothing lent, nobody at the door.
func reset_household() -> void:
	loans.clear()
	visit = {}
	visit_grudge = false
	last_wanted = -1.0
	crimes.clear()
	play_wait.clear()


func to_save_dict() -> Dictionary:
	return {
		"loans": loans.duplicate(true),
		"visit": visit.duplicate(true),
		"visit_grudge": visit_grudge,
		"last_wanted": last_wanted,
		"crimes": crimes.duplicate(true),
		"play_wait": play_wait.duplicate(),
	}


func from_save_dict(data: Dictionary) -> void:
	reset_household()
	var raw: Variant = data.get("loans", [])
	if raw is Array:
		for entry: Variant in raw:
			if entry is Dictionary and int((entry as Dictionary).get("amount", 0)) > 0:
				var loan: Dictionary = entry
				loans.append({
					"amount": int(loan.get("amount", 0)),
					"back": int(loan.get("back", 0)),
					"due": float(loan.get("due", 0.0)),
					"returns": bool(loan.get("returns", false)),
					"name": String(loan.get("name", "")),
					"model": String(loan.get("model", "")),
					"account": String(loan.get("account", "")),
				})
	var saved: Variant = data.get("visit", {})
	if saved is Dictionary and not String((saved as Dictionary).get("property", "")).is_empty():
		visit = {
			"property": String((saved as Dictionary).get("property", "")),
			"apt": int((saved as Dictionary).get("apt", -1)),
			"left": float((saved as Dictionary).get("left", 0.0)),
		}
	visit_grudge = bool(data.get("visit_grudge", false))
	last_wanted = float(data.get("last_wanted", -1.0))
	var saved_crimes: Variant = data.get("crimes", {})
	if saved_crimes is Dictionary:
		for account: Variant in saved_crimes:
			var row: Variant = (saved_crimes as Dictionary)[account]
			if row is Dictionary and WorldEventCatalog.CRIMES.has(String((row as Dictionary).get("kind", ""))):
				crimes[String(account)] = {
					"kind": String((row as Dictionary).get("kind", "")),
					"at": float((row as Dictionary).get("at", 0.0)),
				}
	var saved_wait: Variant = data.get("play_wait", {})
	if saved_wait is Dictionary:
		for id: Variant in saved_wait:
			play_wait[String(id)] = maxf(0.0, float((saved_wait as Dictionary)[id]))


# --------------------------------------------------------------------------
# Crime memory (saved): what the cop stop asks about
# --------------------------------------------------------------------------

## Host: [param player] just did a [param kind] crime (a
## [constant WorldEventCatalog.CRIMES] key). Only the latest one is kept, per
## account.
func note_crime(player: Player, kind: StringName) -> void:
	if player == null or not is_instance_valid(player) or not Net.is_server() \
			or not WorldEventCatalog.CRIMES.has(String(kind)):
		return
	crimes[Jobs.key_of(player)] = {"kind": String(kind), "at": GameState.clock()}


func note_crime_by_peer(peer: int, kind: StringName) -> void:
	for player: Player in _players():
		if player.peer_id == peer:
			note_crime(player, kind)
			return


## {kind, at} of [param player]'s latest crime; empty when there is none.
func last_crime(player: Player) -> Dictionary:
	if player == null or not is_instance_valid(player):
		return {}
	return crimes.get(Jobs.key_of(player), {})


## The cops asked about it (whatever the answer): it is off the record.
func clear_crime(player: Player) -> void:
	if player != null and is_instance_valid(player):
		crimes.erase(Jobs.key_of(player))


## Host ([method Npc.apply_hit]): player [param peer] hurt or killed [param npc].
## A kill is murder (a citizen), a dead officer or a gang killing; a hit
## that does not kill is assault.
func note_npc_hit(npc: Npc, peer: int, killed: bool) -> void:
	if npc == null or peer == 0:
		return
	var kind := &"assault"
	if killed:
		if npc is PoliceNpc:
			kind = &"cop"
		elif npc is HostileNpc:
			kind = &"gang"
		else:
			kind = &"murder"
	note_crime_by_peer(peer, kind)


## [signal Gangs.reported]: a cracked ATM, a picked flat or lock-up door (not
## on a locksmith job or a heist, where picking doors is the work).
func _on_gang_report(event: StringName, data: Dictionary) -> void:
	var peer := int(data.get("peer", 0))
	if peer == 0 or not Net.is_server():
		return
	match event:
		&"atm_cracked":
			note_crime_by_peer(peer, &"atm")
		&"door_picked":
			if Heists != null and not Heists.is_idle():
				return
			for player: Player in _players():
				if player.peer_id == peer and Jobs.job_for(player).is_empty():
					note_crime(player, &"break_in")


## Host: a loan is out. [param loan] as in [member loans].
func add_loan(loan: Dictionary) -> void:
	loans.append(loan)
	SaveGame.save_soon()


## Host: [param loan] is settled (paid back) or written off.
func close_loan(loan: Dictionary) -> void:
	loans.erase(loan)
	SaveGame.save_soon()


## Host: the borrower could not deliver now (no spot, the player went
## indoors): he tries again a little later.
func postpone_loan(loan: Dictionary) -> void:
	if not loans.has(loan):
		return
	var tuning: Dictionary = WorldEventCatalog.row(WorldEventCatalog.BORROWER).get("borrower", {})
	loan["due"] = GameState.clock() + float(tuning.get("retry_days", 0.15))


## The household's WANTED history, for the police visit's suspicion.
func _note_wanted() -> void:
	for player: Player in _players():
		if _wanted(player):
			last_wanted = GameState.clock()
			return


## Loans that came due and the police visit a save left waiting.
func _tick_saved() -> void:
	if not visit.is_empty() and not any_active() and not _players().is_empty():
		_restore_visit()
	if loans.is_empty():
		return
	var now := GameState.clock()
	var due: Dictionary = {}
	for loan: Dictionary in loans.duplicate():
		if now < float(loan.get("due", 0.0)):
			continue
		if not bool(loan.get("returns", false)):
			# He was never coming back. Nobody is told.
			close_loan(loan)
		elif due.is_empty():
			due = loan
	if due.is_empty() or any_active() or not _search.is_empty():
		return
	var row := WorldEventCatalog.row(WorldEventCatalog.BORROWER)
	var pick: Player = null
	for player: Player in _players():
		if player_blocker(player, row) != "":
			continue
		# Whoever of the household is out on the street; the lender first.
		if pick == null or Jobs.key_of(player) == String(due.get("account", "")):
			pick = player
	if pick != null:
		begin_search(WorldEventCatalog.BORROWER, pick, false, {"loan": due})


## A visit that was waiting at the door when the game was saved waits again.
func _restore_visit() -> Node:
	var row := WorldEventCatalog.row(WorldEventCatalog.POLICE_VISIT).duplicate()
	var script := load(String(row.get("handler", ""))) as GDScript
	var node: Node = null
	if script != null:
		node = script.call(&"restore_event", row, visit) as Node
	if node == null:
		visit = {}
		return null
	_track(WorldEventCatalog.POLICE_VISIT, node, 0, "")
	return node


# --------------------------------------------------------------------------
# Debug (F3)
# --------------------------------------------------------------------------

## Host: start [param id] on [param player] now, skipping the story gate, the
## clocks and the gap. Says why when the player is somewhere it would not
## normally happen (it still runs).
func dev_trigger(id: StringName, player: Player) -> void:
	var row := WorldEventCatalog.row(id)
	if row.is_empty() or player == null:
		return
	if player.is_dead() or player.is_in_vehicle():
		_toast_to(player.peer_id, "Not while dead or in a car.", false)
		return
	if active_count(id) >= int(row.get("max_active", 1)) or not _search.is_empty():
		_toast_to(player.peer_id, "%s is already running." % String(row.get("title", id)), false)
		return
	var why := player_blocker(player, row)
	if not row.has("spawn"):
		if _start_placed(id, player, true) == null:
			_toast_to(player.peer_id, "%s has nowhere to happen." % String(row.get("title", id)), false)
			return
	else:
		begin_search(id, player, true)
	_toast_to(player.peer_id, "%s on its way%s." % [String(row.get("title", id)),
		"" if why == "" else " (normally blocked: %s)" % why], true)


## `--event=<id>`: once the host's own player has been in the world a few
## seconds, the row is forced on them ([method dev_trigger]).
func _tick_cli_event(delta: float) -> void:
	var local := UIManager.local_player as Player
	if local == null or not is_instance_valid(local) or not UIManager.gameplay_has_focus():
		return
	_cli_wait -= delta
	if _cli_wait > 0.0:
		return
	var id := _cli_event
	_cli_event = &""
	if WorldEventCatalog.row(id).is_empty():
		push_warning("WorldEvents: --event=%s is not a catalog row" % id)
		return
	dev_trigger(id, local)


## Host: a line for the whole household (an event's result). A toast on every
## peer; the chat log is for attacks.
func toast_all(text: String, good: bool) -> void:
	_rpc_toast(text, good)
	if multiplayer.multiplayer_peer != null and Net.is_server():
		_rpc_toast.rpc(text, good)


## Host: a line for one player.
func toast_one(peer: int, text: String, good: bool) -> void:
	_toast_to(peer, text, good)


func _toast_to(peer: int, text: String, good: bool) -> void:
	if peer == multiplayer.get_unique_id():
		_rpc_toast(text, good)
	else:
		_rpc_toast.rpc_id(peer, text, good)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String, good: bool) -> void:
	UIManager.toast(text, UIManager.ToastKind.GOOD if good else UIManager.ToastKind.ERROR)
