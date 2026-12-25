class_name MissionRunner
extends Node

## Territory missions against the Harbour Boys: the non-heist rows of
## [HeistCatalog] (`kind` vehicle / combat / defuse). Lives under the [Heists]
## autoload as `Missions` (`Heists.missions`, same path on every peer), and
## rides on its phase machine: the planner start path, the ready check at the
## shelf, the red timer, wipe and summary all stay in [Heists]. This node only
## builds the mission's world pieces, ticks its rules and says how it ended
## ([method Heists.finish_mission]).
##
## Modes (`mission.mode` in the row):
##   wipeout  Harbour Boys stand on every `spawn` socket (`per_spot` each).
##            A squad draws on the first player within `aggro_radius` of its
##            spot. Every one dead = done. Each one standing carries a red
##            [constant TARGET_COLOR] marker on the body on every peer
##            ([method waypoints], by node name; never routed to a door).
##   vans     A base van on every `van` socket, loaded in socket order from
##            `loads` (`bags`: money bags worth the rolled profit; `items`:
##            pickups in the cargo bay), doors open, guards on `guard`
##            sockets. The money bags bank at HQ like heist bags, so
##            [Heists] finishes it (bags at HQ, `min_bags`).
##   convoy   One base van full of Harbour Boys per `routes` row ({start,
##            goal} socket ids; [method HeistCatalog.convoy_routes]). Each waits
##            at its `start` (snapped onto the MAVS traffic loop nearest its
##            start and goal, so it only ever drives real road loops, never a
##            U-turn), leaves after `depart_hours` or when a player is within
##            `depart_range` of it, and drives to its `goal`. Every van wrecked
##            ([method Vehicle.is_wrecked], Contract 1) = done; any van within
##            `arrive_radius` of its goal = failed. When a van stops with a
##            player close, `crew` Harbour Boys jump out the back.
##            `traps` ({count, along, gap, route}): `count` marked spots on
##            the van's road, `along` metres down its leg from the start and
##            `gap` apart ([method plan_trap_spots]). A trap bomb goes down on
##            the road there (the build ghost allows the floor only on a spot,
##            [method floor_trap_ok]); every spot holding one sends the van a
##            beat later ([constant TRAPS_SET_DEPART_HOURS]); a van driving
##            over an armed one sets it off and is wrecked ([method _tick_traps]).
##   bombs    A sedan on every `car` socket, `bombs` of them rigged
##            ([MissionBomb] in the trunk). Opening a trunk checks it. A rigged
##            car that is wrecked, or the clock running out, sets its bomb
##            off; one going off = failed. Every bomb defused stops the red
##            clock (the HUD reads BOMBS DEFUSED, [method clock_stopped]) and
##            adds "Get back to Kastel HQ"; the job is done once every living
##            crew member is back at the drop-off ([method Heists.count_crew_home]).
##
## Cars at the end ([method end_run]): a job pulled off takes every mission car
## away, the vans the crew drove home or sits in too (riders put out first,
## the loot they got out stays theirs), so nobody keeps a job van. A failed or
## called-off job leaves the crew the cars they took.
##
## `grant` ({item: count}) goes to every connected player at the start.
## Mission-only gear ([constant DISARM_DEVICE]) is taken back at the end.
## `lend` ({item: count}) is handed out the same way, and what is left of it
## in the bag at the end goes back (the trap bombs nobody planted).
##
## Replicated through the [Heists] state ([method to_state] /
## [method apply_state]): node names of the targets, vans and cars, so every
## peer can pin them and build the trunk bombs. Server-only node handles are
## re-found by name when lost. Nothing here is saved: a mission in flight does
## not survive a reload, like a heist.

const Catalog := preload("res://scripts/heists/heist_catalog.gd")
const VAN_SCENE := "res://scenes/vehicles/base_van.tscn"
const SEDAN_SCENE := "res://scenes/vehicles/sedan.tscn"
const FACTION := &"harbour"
const DISARM_DEVICE := &"disarm_device"
## Mission gear handed out at the start and taken back at the end.
const MISSION_ONLY: Array[StringName] = [DISARM_DEVICE]
const MONEY_BAG := &"money_bag"
## Rigged car states (replicated in `cars[i].state`). BLOWN: its bomb went off
## (wrecked, or the clock ran out); the row keeps `bomb` so the total holds.
enum Car { UNCHECKED, CLEAR, ARMED, DEFUSED, BLOWN }
## Intercept van states.
enum Convoy { WAITING, DRIVING, DONE }

## Seconds the convoy van must be stopped with a player close before its
## crew bails out.
const BAIL_STOPPED_SECONDS := 1.5
const BAIL_PLAYER_RANGE := 26.0
## Convoy trap bombs (`traps` in the spec): the item, how close (ground
## metres) a planted one must be to a marked spot to fill it (the ghost may
## also put one on the floor this close), how close a van's body must come
## to an armed one to drive over it, and how long (game hours) the van still
## waits once every spot holds a trap.
const TRAP_ITEM := &"trap_bomb"
const TRAP_SPOT_RADIUS := 1.6
const TRAP_RUN_OVER := 0.6
const TRAPS_SET_DEPART_HOURS := 0.5
## The spot beacon on the road ([method JobMarker.build_beacon]).
const TRAP_BEACON_COLOR := Color(1.0, 0.3, 0.16)
const TRAP_BEACON_RADIUS := 1.0
const TRAP_BEACON_HEIGHT := 2.4
## wipeout: the marker over every Harbour Boy the job counts (red: someone to
## kill, never the white objective / prop diamond).
const TARGET_COLOR := Color(0.93, 0.22, 0.2)
## Metres from HQ a stolen mission van counts as "brought home" (kept when the
## job fails or is called off; its cargo counts as earned when the job is done).
const KEEP_NEAR_HQ := 30.0
## Seconds between putting the riders out of a finished job's car and freeing
## it, so every peer unseats before the car goes.
const RETIRE_DELAY := 0.6
## Meta on a finished job's car while it waits to be freed.
const RETIRED_META := &"mission_retired"

# --- Replicated --------------------------------------------------------------
var _id: StringName = &""
var _mode: StringName = &""
## wipeout: every target's node name; `_down` of `_total` are dead.
var _targets: PackedStringArray = PackedStringArray()
var _total := 0
var _down := 0
## vans: the vans' node names, in socket order.
var _vans: PackedStringArray = PackedStringArray()
## convoy: one row per van, in route order: { name (node name once it
## rolls), state ([enum Convoy]), blown }.
var _convoys: Array = []
## bombs: { name, bomb, state ([enum Car]), seed } per car, in socket order.
var _cars: Array = []
## convoy traps: the marked spots on the van's road (world points) and which
## of them hold a planted trap bomb.
var _trap_spots: Array = []
var _trap_filled: Array = []
## bombs: in-game hours left on the red clock when the last bomb was defused;
## the clock stands still there while the crew heads home. -1 = still running.
var _stopped_hours := -1.0
## bombs, on the way home: [back at the drop-off, crew still standing].
var _home := Vector2i.ZERO

# --- Server only -------------------------------------------------------------
## Everything this run spawned, freed at the end.
var _npcs: Array[Node] = []
var _vehicles: Array[Node] = []
## One spawn a physics frame (the hitch rule, like [Heists] waves).
var _queue: Array[Dictionary] = []
## wipeout / vans: { at: Vector3, radius: float, members: Array[Node], drawn: bool }.
var _squads: Array[Dictionary] = []
## convoy: one leg per van, in route order: { start, goal (world points),
## route ([MavsTrafficPath]), offset (start on the loop), length (metres to
## the goal), depart_at (clock), travelled, last (van position), stopped
## (seconds stopped with a player close), crew_out }.
var _legs: Array[Dictionary] = []
## Peers that got mission gear, so it can be taken back.
var _granted: Array[int] = []
## `lend` gear handed out: peer -> {item: {lent, had (in the bag before)}}.
var _lent: Dictionary = {}
## vans: the loot pickups loaded into the cargo bays (money bags too).
var _cargo: Array[Node] = []

# --- Every peer ----------------------------------------------------------------
var _node_cache: Dictionary = {} ## name -> Node
## NPC names [method _find] saw freed this run (never looked up again).
var _node_gone: Dictionary = {}
var _bomb_refresh := 0.0
## The road beacons over the open trap spots (local look, one per spot).
var _trap_beacons: Array = []
var _beacon_refresh := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE


# --------------------------------------------------------------------------
# Queries (every peer)
# --------------------------------------------------------------------------

func active() -> bool:
	return _id != &""


func mission_id() -> StringName:
	return _id


func mode() -> StringName:
	return _mode


## Every bomb is defused: the red clock stands still ([method Heists.clock_stopped])
## and the crew heads back to Kastel HQ.
func clock_stopped() -> bool:
	return active() and _stopped_hours >= 0.0


## In-game hours the stopped clock holds ([method Heists.hours_left]).
func stopped_hours() -> float:
	return maxf(_stopped_hours, 0.0)


## What the red HUD timer reads instead of the time once it stopped.
func clock_label() -> String:
	return "BOMBS DEFUSED" if clock_stopped() else ""


## [back at Kastel HQ, crew still standing] on the way home.
func crew_home() -> Vector2i:
	return _home


## The van job banks money bags at HQ ([Heists] runs the bag rules).
func uses_bags() -> bool:
	return _mode == Catalog.MODE_VANS


## [method HeistCatalog.mission_spec] for the live (or any) mission.
static func spec_of(id: StringName) -> Dictionary:
	return Catalog.mission_spec(id)


## The sockets this mission needs exist in the world.
static func placed(id: StringName, tree: SceneTree = null) -> bool:
	var spec := spec_of(id)
	match StringName(spec.get("mode", &"")):
		Catalog.MODE_WIPEOUT:
			return not QuestSocket.all_of(StringName(spec.get("spawn", &"")), tree).is_empty()
		Catalog.MODE_VANS:
			return not QuestSocket.all_of(StringName(spec.get("van", &"")), tree).is_empty()
		Catalog.MODE_CONVOY:
			var routes := Catalog.convoy_routes(spec)
			for route: Dictionary in routes:
				if QuestSocket.first_of(StringName(route.get("start", &"")), tree) == null \
						or QuestSocket.first_of(StringName(route.get("goal", &"")), tree) == null:
					return false
			return not routes.is_empty()
		Catalog.MODE_BOMBS:
			return QuestSocket.all_of(StringName(spec.get("car", &"")), tree).size() \
				>= maxi(1, int(spec.get("bombs", 1)))
	return false


## Planner map fly-to: the middle of the mission's main sockets.
static func focus_of(id: StringName, tree: SceneTree = null) -> Vector3:
	var spec := spec_of(id)
	var keys: Array[StringName] = []
	match StringName(spec.get("mode", &"")):
		Catalog.MODE_WIPEOUT:
			keys.append(StringName(spec.get("spawn", &"")))
		Catalog.MODE_VANS:
			keys.append(StringName(spec.get("van", &"")))
		Catalog.MODE_CONVOY:
			for route: Dictionary in Catalog.convoy_routes(spec):
				keys.append(StringName(route.get("start", &"")))
		Catalog.MODE_BOMBS:
			keys.append(StringName(spec.get("car", &"")))
	var spots: Array[Node3D] = []
	for key: StringName in keys:
		spots.append_array(QuestSocket.all_of(key, tree))
	if not spots.is_empty():
		var sum := Vector3.ZERO
		for spot: Node3D in spots:
			sum += spot.global_position
		return sum / float(spots.size())
	var hint: Variant = Catalog.heist(id).get("map_hint", Vector3.ZERO)
	return hint if hint is Vector3 else Vector3.ZERO


## Wipe-out: Harbour Boys dead so far, of the total.
func targets_down() -> int:
	return _down


func targets_total() -> int:
	return _total


func bombs_total() -> int:
	var n := 0
	for row: Variant in _cars:
		if bool((row as Dictionary).get("bomb", false)):
			n += 1
	return n


func bombs_defused() -> int:
	var n := 0
	for row: Variant in _cars:
		if int((row as Dictionary).get("state", Car.UNCHECKED)) == Car.DEFUSED:
			n += 1
	return n


func cars_checked() -> int:
	var n := 0
	for row: Variant in _cars:
		if int((row as Dictionary).get("state", Car.UNCHECKED)) != Car.UNCHECKED:
			n += 1
	return n


## The intercept as a whole: DONE once every van is, DRIVING while any van
## rolls, else WAITING.
func convoy_state() -> int:
	if _convoys.is_empty():
		return Convoy.WAITING
	var done := true
	var driving := false
	for row: Variant in _convoys:
		var state := int((row as Dictionary).get("state", Convoy.WAITING))
		done = done and state == Convoy.DONE
		driving = driving or state == Convoy.DRIVING
	if done:
		return Convoy.DONE
	return Convoy.DRIVING if driving else Convoy.WAITING


## Convoy traps: marked spots on the van's road (0 when the job has none).
func trap_spot_count() -> int:
	return _trap_spots.size()


## Convoy traps: spots holding a planted trap bomb.
func trap_spots_filled() -> int:
	var n := 0
	for filled: Variant in _trap_filled:
		if bool(filled):
			n += 1
	return n


## Convoy traps: marked spot [param i] (world point; ZERO when out of range).
func trap_spot(i: int) -> Vector3:
	return _trap_spots[i] if i >= 0 and i < _trap_spots.size() else Vector3.ZERO


## Every peer: [param item] may go down on the floor at [param at] although it
## is wall-only: a trap bomb on a marked convoy road spot. The build ghost and
## the server's placement check both ask ([BuildController]).
func allows_floor_trap(item: ItemData, at: Vector3) -> bool:
	if item == null or item.id != TRAP_ITEM or _mode != Catalog.MODE_CONVOY \
			or convoy_state() == Convoy.DONE:
		return false
	return _spot_near(at) >= 0


## [method allows_floor_trap] on the live mission (false with none running).
static func floor_trap_ok(item: ItemData, at: Vector3) -> bool:
	return Heists != null and Heists.missions != null and Heists.missions.allows_floor_trap(item, at)


## The marked spot within [constant TRAP_SPOT_RADIUS] (ground metres, about
## the same height) of [param at], -1 when none.
func _spot_near(at: Vector3) -> int:
	for i in _trap_spots.size():
		var spot: Vector3 = _trap_spots[i]
		if absf(spot.y - at.y) <= 1.2 and Vector2(spot.x - at.x, spot.z - at.z).length() <= TRAP_SPOT_RADIUS:
			return i
	return -1


## Convoy vans in the job (one per route).
func convoy_count() -> int:
	return _convoys.size()


## Convoy vans wrecked so far.
func convoys_wrecked() -> int:
	var n := 0
	for row: Variant in _convoys:
		if bool((row as Dictionary).get("blown", false)):
			n += 1
	return n


## Every peer: convoy van [param i] (route order) once it rolls, else null.
func convoy_van(i: int) -> Vehicle:
	if i < 0 or i >= _convoys.size():
		return null
	return _find(String((_convoys[i] as Dictionary).get("name", "")), Vehicle.GROUP) as Vehicle


## Server: the loop convoy van [param i] drives (null before the job starts).
func convoy_route(i: int) -> MavsTrafficPath:
	if i < 0 or i >= _legs.size():
		return null
	return _legs[i].get("route") as MavsTrafficPath


## The summary's middle tile: what the job was counted in.
func stat_line() -> Dictionary:
	match _mode:
		Catalog.MODE_WIPEOUT:
			return {"label": "HARBOUR BOYS", "value": "%d / %d" % [_down, _total]}
		Catalog.MODE_CONVOY:
			if _convoys.size() > 1:
				return {"label": "VANS WRECKED", "value": "%d / %d" % [convoys_wrecked(), _convoys.size()]}
			return {"label": "THE VAN", "value": "WRECKED" if convoys_wrecked() > 0 else "GOT AWAY"}
		Catalog.MODE_BOMBS:
			return {"label": "BOMBS", "value": "%d / %d" % [bombs_defused(), bombs_total()]}
	return {}


# --------------------------------------------------------------------------
# Tracker + pins (every peer)
# --------------------------------------------------------------------------

## Objective rows for the HUD tracker ([method Heists.tracker_entries]).
func tracker_rows() -> Array:
	var rows: Array = []
	match _mode:
		Catalog.MODE_WIPEOUT:
			rows.append({"id": &"wipe", "text": "Kill every Harbour Boy  (%d/%d)" % [_down, _total],
				"done": _total > 0 and _down >= _total})
		Catalog.MODE_VANS:
			var need := Heists.min_bags()
			rows.append({"id": &"vans", "text": "Steal the Harbour vans", "done": false})
			rows.append(Heists.deliver_row(need))
			rows.append({"id": &"loot", "text": "Bring the printers and guns too",
				"done": false, "optional": true})
			rows.append(Heists.finish_row())
		Catalog.MODE_CONVOY:
			var many := _convoys.size() > 1
			var waiting := false
			for row: Variant in _convoys:
				waiting = waiting or int((row as Dictionary).get("state", 0)) == Convoy.WAITING
			var all_down := not _convoys.is_empty() and convoys_wrecked() >= _convoys.size()
			if not _trap_spots.is_empty():
				var planted := trap_spots_filled()
				rows.append({"id": &"plant", "text": "Plant trap bombs on the marked road  (%d/%d)" % [
					planted, _trap_spots.size()], "done": planted >= _trap_spots.size() or all_down,
					"key": &"use_item"})
				if planted >= _trap_spots.size() and not all_down:
					rows.append({"id": &"wait", "text": "Get clear and wait for the vans" if many
						else "Get clear and wait for the van", "done": false})
			elif waiting:
				rows.append({"id": &"wait", "text": "Get to the vans before they leave" if many
					else "Get to the van before it leaves", "done": false})
			var text := "Blow up the van before it reaches the depot"
			if _convoys.size() == 2:
				text = "Blow up both vans before they make their stops  (%d/%d)" % [
					convoys_wrecked(), _convoys.size()]
			elif many:
				text = "Blow up all %d vans before they make their stops  (%d/%d)" % [
					_convoys.size(), convoys_wrecked(), _convoys.size()]
			rows.append({"id": &"blow", "text": text,
				"done": not _convoys.is_empty() and convoys_wrecked() >= _convoys.size()})
		Catalog.MODE_BOMBS:
			rows.append({"id": &"check", "text": "Check the trunks  (%d/%d)" % [cars_checked(), _cars.size()],
				# Every bomb out: the clean trunks left shut no longer matter.
				"done": cars_checked() >= _cars.size() or clock_stopped(), "key": &"interact"})
			rows.append({"id": &"defuse", "text": "Defuse the bombs  (%d/%d)" % [bombs_defused(), bombs_total()],
				"done": bombs_total() > 0 and bombs_defused() >= bombs_total()})
			if clock_stopped():
				rows.append({"id": &"home", "text": "Get back to Kastel HQ  (%d/%d)" % [_home.x, _home.y],
					"done": _home.y > 0 and _home.x >= _home.y})
	return rows


## Yellow pins on the mission's objects ([method Heists.active_waypoints]).
func waypoints() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var yellow := QuestLog.WAYPOINT_YELLOW
	match _mode:
		Catalog.MODE_WIPEOUT:
			# A red target marker on every Harbour Boy still standing, on the
			# body even inside a building ([constant EntranceRouter.STAY]). The
			# one nearest this player is named with its distance; the rest are
			# bare diamonds.
			var from := _local_feet()
			var nearest := -1
			var best := INF
			for target: String in _targets:
				var npc := _find(target, Npc.GROUP) as Npc
				if npc == null or npc.is_dead():
					continue
				var at := WorldWaypointLayer.anchor_of(npc)
				if at == Vector3.ZERO:
					continue
				var d := from.distance_squared_to(at) if from != Vector3.ZERO else 0.0
				if d < best:
					best = d
					nearest = out.size()
				out.append({"id": &"mission_target", "label": "Harbour Boy", "bare": true,
					"world": at, "color": TARGET_COLOR, EntranceRouter.STAY: true})
			if nearest >= 0:
				out[nearest]["bare"] = false
		Catalog.MODE_VANS:
			for van_name: String in _vans:
				var van := _find(van_name, Vehicle.GROUP) as Vehicle
				if van != null and not _local_seated(van):
					out.append({"id": &"mission_van", "label": "Steal the van",
						"world": WorldWaypointLayer.anchor_of(van), "color": yellow})
		Catalog.MODE_CONVOY:
			var labelled := false
			if convoy_state() != Convoy.DONE:
				for i in mini(_trap_spots.size(), _trap_filled.size()):
					if bool(_trap_filled[i]):
						continue
					# One name over the row of spots; the others are bare diamonds.
					out.append({"id": &"mission_trap", "label": "Plant a trap bomb", "bare": labelled,
						"world": WorldWaypointLayer.anchor_spot(_trap_spots[i]), "color": yellow})
					labelled = true
			var routes := Catalog.convoy_routes(spec_of(_id))
			for i in mini(routes.size(), _convoys.size()):
				var state := int((_convoys[i] as Dictionary).get("state", Convoy.WAITING))
				if state == Convoy.WAITING and not _trap_spots.is_empty():
					# The van comes to the traps: no pin sends the crew to its start.
					pass
				elif state == Convoy.WAITING:
					var start := QuestSocket.position_of(StringName(routes[i].get("start", &"")), get_tree())
					if start != Vector3.ZERO:
						out.append({"id": &"mission_convoy", "label": "Harbour van",
							"world": WorldWaypointLayer.anchor_spot(start), "color": yellow})
				elif state == Convoy.DRIVING:
					var van := convoy_van(i)
					if van != null:
						out.append({"id": &"mission_convoy", "label": "Blow up the van",
							"world": WorldWaypointLayer.anchor_of(van), "color": yellow})
				if state != Convoy.DONE:
					var goal := QuestSocket.position_of(StringName(routes[i].get("goal", &"")), get_tree())
					if goal != Vector3.ZERO:
						out.append({"id": &"mission_goal", "label": "Their stop",
							"world": WorldWaypointLayer.anchor_spot(goal), "color": yellow})
		Catalog.MODE_BOMBS:
			if clock_stopped():
				# Every bomb is out: one pin, home.
				var hq := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, get_tree())
				if hq != Vector3.ZERO:
					out.append({"id": &"mission_home", "label": "Kastel HQ",
						"world": WorldWaypointLayer.anchor_spot(hq), "color": yellow})
				return out
			for row: Variant in _cars:
				var car_row := row as Dictionary
				var state := int(car_row.get("state", Car.UNCHECKED))
				if state == Car.CLEAR or state == Car.DEFUSED or state == Car.BLOWN:
					continue
				var car := _find(String(car_row.get("name", "")), Vehicle.GROUP) as Node3D
				if car == null:
					continue
				var label := "Defuse the bomb" if state == Car.ARMED else "Check the trunk"
				var bomb := MissionBomb.in_car(car)
				var at := WorldWaypointLayer.anchor_of(bomb) if bomb != null and state == Car.ARMED \
					else WorldWaypointLayer.anchor_of(car)
				out.append({"id": &"mission_car", "label": label, "world": at, "color": yellow})
	return out


## The local player's feet (ZERO with none, a headless server).
func _local_feet() -> Vector3:
	var me := UIManager.local_player as Player if UIManager != null else null
	return me.global_position if me != null and me.is_inside_tree() else Vector3.ZERO


func _local_seated(van: Vehicle) -> bool:
	var me := UIManager.local_player as Player
	return me != null and van.is_occupant(me.peer_id)


## A mission node by name, cached; re-found in [param group] when lost.
func _find(node_name: String, group: StringName) -> Node:
	if node_name.is_empty():
		return null
	if _node_gone.has(node_name):
		return null
	var cached: Variant = _node_cache.get(node_name)
	if cached != null and is_instance_valid(cached) and not (cached as Node).is_queued_for_deletion():
		return cached as Node
	if _node_cache.has(node_name) and group == Npc.GROUP:
		# An NPC found once and freed since (a despawned body): spawn names
		# are never reused, so no group scan for it every tick on every peer.
		_node_cache.erase(node_name)
		_node_gone[node_name] = true
		return null
	_node_cache.erase(node_name)
	if not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(group):
		if String(node.name) == node_name and not node.is_queued_for_deletion():
			_node_cache[node_name] = node
			return node
	return null


# --------------------------------------------------------------------------
# Start / end (server)
# --------------------------------------------------------------------------

## Server: build the mission's world for [param id]. False when it cannot run.
func begin(id: StringName) -> bool:
	if not NetUtil.is_server(self) or not Catalog.is_mission(id) or not placed(id, get_tree()):
		return false
	clear()
	_id = id
	var spec := spec_of(id)
	_mode = StringName(spec.get("mode", &""))
	match _mode:
		Catalog.MODE_WIPEOUT:
			_begin_wipeout(spec)
		Catalog.MODE_VANS:
			_begin_vans(spec)
		Catalog.MODE_CONVOY:
			_begin_convoy(spec)
		Catalog.MODE_BOMBS:
			_begin_bombs(spec)
		_:
			clear()
			return false
	_grant(spec)
	return true


## Server: tear down what this run spawned and take the mission gear back.
## [param success] (the job is done): every mission car goes, the ones the
## crew drove home or still sits in too, so nobody keeps a stolen job van
## ([method _retire]); the loot the crew got out of the vans stays theirs.
## Otherwise (failed, called off) vans the crew drove home or still sit in
## stay theirs.
func end_run(success: bool = false) -> void:
	if not NetUtil.is_server(self):
		return
	_queue.clear()
	for npc: Node in _npcs:
		if is_instance_valid(npc) and not npc.is_queued_for_deletion():
			npc.queue_free()
	_npcs.clear()
	var hq := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, get_tree())
	# Loot still stowed in a van the crew never took is not theirs.
	var left_behind: Dictionary = {}
	var crew_had := 0
	for node: Variant in _vehicles:
		if not is_instance_valid(node):
			continue
		var car := node as Vehicle
		if car == null or car.is_queued_for_deletion():
			continue
		if car.has_method(&"is_wrecked") and bool(car.call(&"is_wrecked")):
			continue
		var home := hq != Vector3.ZERO and car.global_position.distance_to(hq) <= KEEP_NEAR_HQ
		var taken := car.is_occupied() or (home and _mode == Catalog.MODE_VANS)
		if success:
			if taken:
				crew_had += 1
			else:
				for body: Variant in _stowed_in(car):
					left_behind[body] = true
			_retire(car)
			continue
		if taken:
			# The crew's now: a normal car that saves like any stolen one.
			car.remove_meta(&"quest_no_save")
			continue
		var bomb := MissionBomb.in_car(car)
		if bomb != null:
			bomb.queue_free()
		car.queue_free()
	_vehicles.clear()
	if success:
		_keep_earned_cargo(left_behind)
		if crew_had > 0:
			Heists.toast_all("The Family's chop shop takes the vans. Don't get attached."
				if _mode == Catalog.MODE_VANS else "The Family's chop shop takes the cars. Don't get attached.",
				true)
	_cargo.clear()
	_clear_road_traps()
	_take_back_gear()
	clear()


## Server: a finished job's car leaves for good. Riders are put out first, it
## stays off the save, and it is freed [constant RETIRE_DELAY] later so every
## peer has unseated its riders by then. Spawned cars, so freeing them on the
## server takes them off every client. What is stowed inside drops where it
## sits as the hold goes ([method StorageVolume._exit_tree] on every peer);
## money bags were banked or cleared before this.
func _retire(car: Vehicle) -> void:
	car.set_meta(&"quest_no_save", true)
	car.set_meta(RETIRED_META, true)
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and car.is_occupant(player.peer_id):
			car.request_exit(player)
	var bomb := MissionBomb.in_car(car)
	if bomb != null:
		bomb.queue_free()
	get_tree().create_timer(RETIRE_DELAY).timeout.connect(_free_retired.bind(car))


func _free_retired(car: Variant) -> void:
	if not is_instance_valid(car) or (car as Node).is_queued_for_deletion():
		return
	var vehicle := car as Vehicle
	if vehicle == null:
		return
	# Anyone who got back in during the beat goes out again (the timer
	# retries until the car is empty).
	if vehicle.is_occupied():
		_retire(vehicle)
		return
	vehicle.queue_free()


## Every prop stowed in [param car]'s cargo bay and trunk.
func _stowed_in(car: Vehicle) -> Array:
	var out: Array = []
	for volume: Node in car.find_children("*", "StorageVolume", true, false):
		out.append_array((volume as StorageVolume).stored_bodies())
	return out


## Server, a done van job: the loot the crew got out (carried off, or in a van
## they drove home or sat in) saves like anything else they own. What is still
## in a van they never took stays a job prop.
func _keep_earned_cargo(left_behind: Dictionary) -> void:
	for node: Node in _cargo:
		if not is_instance_valid(node) or node.is_queued_for_deletion() or left_behind.has(node):
			continue
		var pickup := node as ItemPickup
		if pickup == null or pickup.is_money_bag():
			continue
		pickup.remove_meta(&"quest_no_save")


## Every peer: forget the run (state only; [method end_run] frees things).
func clear() -> void:
	_node_gone.clear()
	_id = &""
	_mode = &""
	_targets = PackedStringArray()
	_total = 0
	_down = 0
	_vans = PackedStringArray()
	_convoys = []
	_legs.clear()
	_cars = []
	_trap_spots = []
	_trap_filled = []
	_stopped_hours = -1.0
	_home = Vector2i.ZERO
	_squads.clear()
	_queue.clear()
	_node_cache.clear()
	_clear_bombs()
	_sync_trap_beacons()


func _grant(spec: Dictionary) -> void:
	var raw: Dictionary = {}
	var lend: Dictionary = {}
	for key: String in ["grant", "lend"]:
		var part: Variant = spec.get(key, {})
		if typeof(part) != TYPE_DICTIONARY:
			continue
		for item: Variant in part:
			raw[StringName(item)] = int(raw.get(StringName(item), 0)) + int(part[item])
			if key == "lend":
				lend[StringName(item)] = int(lend.get(StringName(item), 0)) + int(part[item])
	if raw.is_empty():
		return
	var lines: PackedStringArray = []
	for key: Variant in raw:
		lines.append("%dx %s" % [int(raw[key]), ItemDB.display_name(StringName(key))])
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		# Lent gear: how many and how many the bag held before, so only the
		# unused lent units go back at the end, never the player's own.
		var lent_rows: Dictionary = {}
		for key: Variant in lend:
			var had := player.inventory.count_of(StringName(key)) if player.inventory != null else 0
			lent_rows[key] = {"lent": int(lend[key]), "had": had}
		for key: Variant in raw:
			var item := StringName(key)
			WorldRuntime.give_or_drop(player, item, int(raw[key]), player.global_position + Vector3.UP)
		if not lent_rows.is_empty():
			_lent[player.peer_id] = lent_rows
		if not _granted.has(player.peer_id):
			_granted.append(player.peer_id)
	Heists.toast_all("The Family fronts you %s." % ", ".join(lines), true)


func _take_back_gear() -> void:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.inventory == null:
			continue
		for item: StringName in MISSION_ONLY:
			var have := player.inventory.count_of(item)
			if have > 0:
				player.inventory.remove(item, have)
		# Lent gear: what is left of it goes back (what the bag holds over
		# what it held before, never more than was lent).
		var lent: Dictionary = _lent.get(player.peer_id, {})
		for item: Variant in lent:
			var row: Dictionary = lent[item]
			var have := player.inventory.count_of(StringName(item))
			var back := clampi(have - int(row.get("had", 0)), 0, int(row.get("lent", 0)))
			if back > 0:
				player.inventory.remove(StringName(item), back)
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var pickup := node as ItemPickup
		if pickup != null and MISSION_ONLY.has(pickup.item_id) and not pickup.is_queued_for_deletion():
			pickup.queue_free()
	_granted.clear()
	_lent.clear()


# --- Wipe-out ------------------------------------------------------------------

func _begin_wipeout(spec: Dictionary) -> void:
	var per := maxi(1, int(spec.get("per_spot", 2)))
	var radius := float(spec.get("aggro_radius", 22.0))
	for spot: Node3D in QuestSocket.all_of(StringName(spec.get("spawn", &"")), get_tree()):
		var squad := _squads.size()
		_squads.append({"at": spot.global_position, "radius": radius, "members": [], "drawn": false})
		for i in per:
			var side := spot.global_basis.x.normalized() * (float(i) - float(per - 1) * 0.5) * 1.4
			_queue.append({"kind": &"npc", "at": spot.global_position + side,
				"yaw": spot.global_rotation.y, "squad": squad, "target": true})
	_total = _queue.size()


# --- Vans -------------------------------------------------------------------

func _begin_vans(spec: Dictionary) -> void:
	var loads: Array = spec.get("loads", [])
	var spots := QuestSocket.all_of(StringName(spec.get("van", &"")), get_tree())
	# The cash goes in money bags, split like heist stacks; Heists counts them.
	var bags := 0
	for i in mini(spots.size(), loads.size()):
		bags += int((loads[i] as Dictionary).get("bags", 0))
	var values := _split_cash(bags)
	Heists.register_mission_bags(values)
	var next_bag := 0
	var middle := Vector3.ZERO
	for i in spots.size():
		var spot := spots[i]
		middle += spot.global_position
		var load_spec: Dictionary = loads[i] if i < loads.size() else {}
		var my_bags: Array = []
		for b in int(load_spec.get("bags", 0)):
			if next_bag < values.size():
				my_bags.append(values[next_bag])
				next_bag += 1
		_queue.append({"kind": &"van", "at": spot.global_position, "yaw": spot.global_rotation.y,
			"bags": my_bags, "items": load_spec.get("items", {})})
	if not spots.is_empty():
		middle /= float(spots.size())
	_squads.append({"at": middle, "radius": float(spec.get("aggro_radius", 18.0)), "members": [], "drawn": false})
	for spot: Node3D in QuestSocket.all_of(StringName(spec.get("guard", &"")), get_tree()):
		_queue.append({"kind": &"npc", "at": spot.global_position, "yaw": spot.global_rotation.y,
			"squad": 0, "target": false})


## The row's profit (with the PROFIT perk) split into [param count] round bags.
func _split_cash(count: int) -> Array[int]:
	var out: Array[int] = []
	if count <= 0:
		return out
	var range_ := Heists.profit_range_for(_id)
	var total := randi_range(mini(range_.x, range_.y), maxi(range_.x, range_.y))
	var handed := 0
	for i in count:
		var value := int(round(float(total) / float(count) * randf_range(0.8, 1.2) / 50.0)) * 50
		if i == count - 1:
			value = total - handed
		value = maxi(50, value)
		handed += value
		out.append(value)
	return out


func _load_van(van: Vehicle, bags: Array, items: Dictionary) -> void:
	await get_tree().create_timer(0.6).timeout
	if not is_instance_valid(van) or not NetUtil.is_server(self) or not active():
		return
	van.server_open_cargo(true)
	var cargo := van.get_node_or_null(^"CargoBay") as StorageVolume
	var behind := -van.global_basis.z.normalized()
	var drop := van.global_position + behind * 3.4 + Vector3.UP * 0.5
	var i := 0
	for value: Variant in bags:
		var bag := WorldRuntime.spawn_pickup(MONEY_BAG, maxi(1, int(value)), drop + Vector3.UP * 0.3 * i,
			Vector3.ZERO, -1, false)
		_stow(cargo, bag)
		i += 1
	for key: Variant in items:
		var item := StringName(key)
		var left := int(items[key])
		var stack := maxi(1, ItemDB.max_stack(item))
		while left > 0:
			var put := mini(left, stack)
			left -= put
			var pickup := WorldRuntime.spawn_pickup(item, put, drop + Vector3.UP * 0.3 * i,
				Vector3.ZERO, -1, false)
			_stow(cargo, pickup)
			i += 1


func _stow(cargo: StorageVolume, pickup: Node) -> void:
	if pickup == null:
		return
	pickup.set_meta(&"quest_no_save", true)
	_cargo.append(pickup)
	if cargo != null:
		cargo.stow_spawned(pickup)


# --- Convoy -----------------------------------------------------------------

func _begin_convoy(spec: Dictionary) -> void:
	var depart := GameState.clock() + float(spec.get("depart_hours", 3.0)) / 24.0
	for route: Dictionary in Catalog.convoy_routes(spec):
		var leg := {
			"start": QuestSocket.position_of(StringName(route.get("start", &"")), get_tree()),
			"goal": QuestSocket.position_of(StringName(route.get("goal", &"")), get_tree()),
			"route": null, "offset": 0.0, "length": 0.0,
			"depart_at": depart, "travelled": 0.0, "last": Vector3.INF, "stopped": 0.0, "crew_out": false,
		}
		_plan_leg(leg)
		_legs.append(leg)
		_convoys.append({"name": "", "state": Convoy.WAITING, "blown": false})
	_trap_spots = plan_trap_spots(spec, get_tree())
	_trap_filled = []
	for _spot: Variant in _trap_spots:
		_trap_filled.append(false)


## Snaps a convoy leg onto its traffic loop: where it joins and how far it
## drives to its goal (always forward along the loop).
func _plan_leg(leg: Dictionary) -> void:
	var plan := plan_route(leg["start"], leg["goal"], get_tree())
	leg["route"] = plan["route"]
	leg["offset"] = plan["offset"]
	leg["length"] = plan["length"]


## The leg a convoy van drives from [param start] to [param goal]: { route
## ([method nearest_loop], null when none), offset (where it joins the loop),
## length (metres forward along the loop to the goal), seconds (that at the
## loop's cruise speed) }. Smoke `_test_convoy_route` holds its floor.
static func plan_route(start: Vector3, goal: Vector3, tree: SceneTree) -> Dictionary:
	var out := {"route": null, "offset": 0.0, "length": 0.0, "seconds": 0.0}
	var route := nearest_loop(start, tree, goal)
	if route == null:
		return out
	var offset := route.curve.get_closest_offset(route.to_local(start))
	var goal_offset := route.curve.get_closest_offset(route.to_local(goal))
	var length := fposmod(goal_offset - offset, maxf(route.length(), 1.0))
	out["route"] = route
	out["offset"] = offset
	out["length"] = length
	out["seconds"] = length / maxf(route.cruise_speed, 1.0)
	return out


## The MAVS traffic loop (a road with cars on it, closed, no U-turns) nearest
## [param at], and also running past [param through] when given (several
## loops can share a street). Car-free graph lines and open paths are skipped.
static func nearest_loop(at: Vector3, tree: SceneTree, through: Vector3 = Vector3.INF) -> MavsTrafficPath:
	var best: MavsTrafficPath = null
	var best_d := INF
	if tree == null:
		return null
	for node: Node in tree.get_nodes_in_group(MavsTrafficPath.GROUP):
		var road := node as MavsTrafficPath
		if road == null or road.vehicle_count <= 0 or road.allow_uturn or not road.is_closed_loop():
			continue
		var d := road.distance_to(at)
		if through.is_finite():
			d += road.distance_to(through)
		if d < best_d:
			best_d = d
			best = road
	return best


## The marked trap spots of a convoy [param spec] (its `traps` row): `count`
## points `gap` metres apart on the road of route `route`, the first `along`
## metres down the leg from where its van joins the loop, each dropped onto
## the road. Empty when the spec has none or there is no loop.
static func plan_trap_spots(spec: Dictionary, tree: SceneTree) -> Array:
	var out: Array = []
	var raw: Variant = spec.get("traps", {})
	if typeof(raw) != TYPE_DICTIONARY or (raw as Dictionary).is_empty() or tree == null:
		return out
	var traps := raw as Dictionary
	var routes := Catalog.convoy_routes(spec)
	if routes.is_empty():
		return out
	var index := clampi(int(traps.get("route", 0)), 0, routes.size() - 1)
	var start := QuestSocket.position_of(StringName(routes[index].get("start", &"")), tree)
	var goal := QuestSocket.position_of(StringName(routes[index].get("goal", &"")), tree)
	var plan := plan_route(start, goal, tree)
	var road := plan["route"] as MavsTrafficPath
	if road == null:
		return out
	var along := float(traps.get("along", 100.0))
	var gap := float(traps.get("gap", 4.5))
	var space: PhysicsDirectSpaceState3D = null
	if road.is_inside_tree() and road.get_world_3d() != null:
		space = road.get_world_3d().direct_space_state
	for k in maxi(1, int(traps.get("count", 3))):
		var at := road.sample_offset(fposmod(float(plan["offset"]) + along + gap * float(k), road.length()))
		if space != null:
			var ray := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 2.0, at + Vector3.DOWN * 3.0, 1)
			var hit := space.intersect_ray(ray)
			if not hit.is_empty():
				at = hit["position"]
		out.append(at)
	return out


## Server: a planted trap bomb on marked spot [param i] (null when empty).
func _trap_at_spot(i: int) -> TrapBomb:
	var spot := trap_spot(i)
	if spot == Vector3.ZERO:
		return null
	for node: Node in get_tree().get_nodes_in_group(TrapBomb.GROUP):
		var trap := node as TrapBomb
		if trap == null or trap.is_spent() or trap.is_queued_for_deletion():
			continue
		var at := trap.global_position
		if absf(spot.y - at.y) <= 1.2 and Vector2(spot.x - at.x, spot.z - at.z).length() <= TRAP_SPOT_RADIUS + 0.3:
			return trap
	return null


## Server, each tick: which spots hold a trap; every spot set sends the van(s)
## a beat later.
func _tick_trap_spots() -> void:
	if _trap_spots.is_empty():
		return
	var was := trap_spots_filled()
	var dirty := false
	for i in _trap_spots.size():
		var filled := _trap_at_spot(i) != null
		if filled != bool(_trap_filled[i]):
			_trap_filled[i] = filled
			dirty = true
	if not dirty:
		return
	var now := trap_spots_filled()
	_changed()
	if now <= was or convoy_state() == Convoy.DONE:
		return
	if now < _trap_spots.size():
		Heists.announce_mission(&"mission_trap", "Trap bomb planted  (%d/%d)" % [now, _trap_spots.size()])
		return
	Heists.announce_mission(&"mission_trap", "Traps set. Get clear, the van is coming"
		if _convoys.size() <= 1 else "Traps set. Get clear, the vans are coming")
	var soon := GameState.clock() + TRAPS_SET_DEPART_HOURS / 24.0
	for leg: Dictionary in _legs:
		leg["depart_at"] = minf(float(leg["depart_at"]), soon)


## Server, every physics frame: a rolling convoy van whose body reaches an
## armed trap bomb on a marked spot drives over it. The trap goes off (its
## usual blast, owner and friendly-fire rules) and the van is wrecked.
## Ambient traffic never sets them off (no trap trigger sees cars).
func _tick_traps() -> void:
	if _trap_spots.is_empty():
		return
	for i in _convoys.size():
		if int((_convoys[i] as Dictionary).get("state", Convoy.WAITING)) != Convoy.DRIVING:
			continue
		var van := convoy_van(i)
		if van == null or van.is_wrecked():
			continue
		for k in _trap_spots.size():
			var trap := _trap_at_spot(k)
			if trap == null or not trap.is_armed():
				continue
			if van.blast_gap(trap.global_position + Vector3.UP * 0.05) > TRAP_RUN_OVER:
				continue
			_run_over(van, trap)
			break


## Server: [param van] drives over [param trap].
func _run_over(van: Vehicle, trap: TrapBomb) -> void:
	var at := trap.global_position
	trap.server_detonate()
	# Right under the car: its blast health goes in one (a trap bomb takes
	# half, Contract 1, so the car takes the second at once).
	for _blast in 2:
		van.apply_blast(Vehicle.BLAST_FULL_DAMAGE, at)


## Server, at the end: trap bombs still on the marked spots come off the road
## (no blast, nobody gets them back).
func _clear_road_traps() -> void:
	for i in _trap_spots.size():
		var trap := _trap_at_spot(i)
		while trap != null:
			if not trap.server_disarm():
				break
			trap = _trap_at_spot(i)


## Every peer: a beacon over each open trap spot while the job runs.
func _sync_trap_beacons() -> void:
	var want := _mode == Catalog.MODE_CONVOY and active() and convoy_state() != Convoy.DONE
	var host: Node3D = null
	if want and WorldRuntime.current != null:
		host = WorldRuntime.current.local_fx if WorldRuntime.current.local_fx != null \
			else WorldRuntime.current as Node3D
	for i in maxi(_trap_beacons.size(), _trap_spots.size()):
		var show := want and host != null and i < _trap_spots.size() and i < _trap_filled.size() \
			and not bool(_trap_filled[i])
		var beacon: Node3D = null
		if i < _trap_beacons.size() and _trap_beacons[i] != null and is_instance_valid(_trap_beacons[i]):
			beacon = _trap_beacons[i] as Node3D
		if show and beacon == null:
			beacon = Node3D.new()
			beacon.name = "TrapSpot%d" % i
			JobMarker.build_beacon(beacon, TRAP_BEACON_COLOR, TRAP_BEACON_RADIUS, TRAP_BEACON_HEIGHT)
			host.add_child(beacon)
			beacon.global_position = _trap_spots[i]
		elif not show and beacon != null:
			beacon.queue_free()
			beacon = null
		if i < _trap_beacons.size():
			_trap_beacons[i] = beacon
		else:
			_trap_beacons.append(beacon)
	while not _trap_beacons.is_empty() and _trap_beacons.back() == null:
		_trap_beacons.pop_back()


## Every peer: the beacon over trap spot [param i] (null when it is filled or
## there is none). Smoke and captures look at it.
func trap_beacon(i: int) -> Node3D:
	if i < 0 or i >= _trap_beacons.size() or _trap_beacons[i] == null or not is_instance_valid(_trap_beacons[i]):
		return null
	return _trap_beacons[i] as Node3D


## Server: convoy van [param i] pulls out onto its loop.
func _depart(i: int) -> void:
	var leg := _legs[i]
	var route := leg.get("route") as MavsTrafficPath
	if route == null or not is_instance_valid(route):
		_plan_leg(leg)
		route = leg.get("route") as MavsTrafficPath
	if route == null:
		return
	var offset := float(leg["offset"])
	var at := route.sample_offset(offset)
	var van := WorldRuntime.spawn_traffic(VAN_SCENE, at + Vector3.UP * 0.4, route.sample_yaw(offset),
		route.get_path(), offset, 1.0) as Vehicle
	if van == null:
		return
	van.set_meta(&"quest_no_save", true)
	van.set_meta(&"mission_convoy", true)
	NetInterest.release(van)
	_vehicles.append(van)
	_convoys[i] = {"name": String(van.name), "state": Convoy.DRIVING, "blown": false}
	leg["last"] = at
	if van.has_signal(&"wrecked"):
		van.connect(&"wrecked", _on_convoy_wrecked, CONNECT_ONE_SHOT)
	var rolling := 0
	for row: Variant in _convoys:
		if int((row as Dictionary).get("state", 0)) != Convoy.WAITING:
			rolling += 1
	if _convoys.size() == 1:
		Heists.announce_mission(&"mission_convoy", "The van is rolling")
	elif rolling == _convoys.size():
		Heists.announce_mission(&"mission_convoy", "The vans are rolling")
	_changed()


## Server: lets every waiting convoy van go on the next tick (tests, captures).
func dev_depart_now() -> void:
	for leg: Dictionary in _legs:
		leg["depart_at"] = 0.0


func _on_convoy_wrecked(vehicle: Node = null) -> void:
	if _mode != Catalog.MODE_CONVOY or vehicle == null:
		return
	for i in _convoys.size():
		if String((_convoys[i] as Dictionary).get("name", "")) == String(vehicle.name):
			server_convoy_destroyed(i)
			return


## Server: convoy van [param i] is a wreck (or gone). The last one standing
## going down completes the job. Also the smoke test's way in.
func server_convoy_destroyed(i: int = 0) -> void:
	if not NetUtil.is_server(self) or _mode != Catalog.MODE_CONVOY or i < 0 or i >= _convoys.size():
		return
	var row: Dictionary = _convoys[i]
	if int(row.get("state", 0)) == Convoy.DONE:
		return
	row["state"] = Convoy.DONE
	row["blown"] = true
	_convoys[i] = row
	_changed()
	if convoys_wrecked() >= _convoys.size():
		Heists.finish_mission(true, "")
	else:
		Heists.announce_mission(&"mission_van_down", "Van down  (%d/%d)" % [convoys_wrecked(), _convoys.size()])


func _bail_crew(i: int, van: Vehicle) -> void:
	_legs[i]["crew_out"] = true
	var count := int(spec_of(_id).get("crew", 3))
	# Cars face +Z; the van's rear doors are on -Z.
	var back := van.global_position - van.global_basis.z.normalized() * 3.4
	var side := van.global_basis.x.normalized()
	for n in count:
		_queue.append({"kind": &"npc", "at": back + side * (float(n) - float(count - 1) * 0.5) * 1.2,
			"yaw": van.global_rotation.y, "squad": -1, "target": false, "chase": true})
	Heists.announce_mission(&"mission_crew", "Harbour Boys pile out of the van")


# --- Bombs ------------------------------------------------------------------

func _begin_bombs(spec: Dictionary) -> void:
	var spots := QuestSocket.all_of(StringName(spec.get("car", &"")), get_tree())
	var order: Array = range(spots.size())
	order.shuffle()
	var rigged: Array = order.slice(0, clampi(int(spec.get("bombs", 2)), 1, spots.size()))
	for i in spots.size():
		_queue.append({"kind": &"sedan", "at": spots[i].global_position, "yaw": spots[i].global_rotation.y,
			"bomb": rigged.has(i), "seed": randi() % 1000000 + 1})


## Any peer: the defuse mini-game was solved on [param car_name]'s bomb.
func request_defuse(car_name: String) -> void:
	if NetUtil.is_server(self):
		server_defuse(car_name, UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_defuse.rpc_id(NetUtil.SERVER_ID, car_name)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_defuse(car_name: String) -> void:
	if NetUtil.is_server(self):
		server_defuse(car_name, NetUtil.sender_player(self))


## Server: disarm the bomb in [param car_name] for [param player] (close by,
## device in the bag). False when refused.
func server_defuse(car_name: String, player: Player) -> bool:
	if not NetUtil.is_server(self) or _mode != Catalog.MODE_BOMBS:
		return false
	var i := _car_index(car_name)
	if i < 0:
		return false
	var row: Dictionary = _cars[i]
	if not _armed(row):
		return false
	var car := _find(car_name, Vehicle.GROUP) as Node3D
	if player != null and car != null:
		if player.global_position.distance_to(car.global_position) > MissionBomb.REACH + 3.0:
			return false
		if player.inventory != null and player.inventory.count_of(DISARM_DEVICE) <= 0:
			return false
	row["state"] = Car.DEFUSED
	_cars[i] = row
	_sync_bombs()
	Heists.announce_mission(&"mission_defused", "Bomb defused  (%d/%d)" % [bombs_defused(), bombs_total()])
	if bombs_defused() >= bombs_total():
		# The clock stops where it stands; the job ends back at HQ ([method _tick_bombs]).
		_stopped_hours = Heists.hours_left()
		_home = Heists.count_crew_home()
		Heists.toast_all("Bombs defused. Get back to Kastel HQ.", true)
	_changed()
	return true


## A row whose bomb is still in the trunk, ticking.
static func _armed(row: Dictionary) -> bool:
	var state := int(row.get("state", Car.UNCHECKED))
	return bool(row.get("bomb", false)) and state != Car.DEFUSED and state != Car.BLOWN


## Server: a rigged car's bomb goes off (wrecked car, or the clock): the blast
## hurts whoever stands close ([method WorldRuntime.detonate]) and wrecks the car.
func _explode(i: int) -> void:
	var row: Dictionary = _cars[i]
	row["state"] = Car.BLOWN
	_cars[i] = row
	var car := _find(String(row.get("name", "")), Vehicle.GROUP) as Node3D
	if car != null:
		var trap := ItemDB.get_item(&"trap_bomb")
		var damage := trap.damage if trap != null else 90.0
		var radius := trap.blast_radius if trap != null and trap.blast_radius > 0.2 else 4.0
		# Peer 0, the environment: credited to the host, friendly fire off
		# spared every client but hurt the host.
		WorldRuntime.detonate(car.global_position + Vector3.UP * 0.8, damage, radius, 16.0, 0)
		# A car bomb wrecks its car: each blast takes half (Contract 1).
		if car.has_method(&"apply_blast"):
			for _blast in 2:
				car.call(&"apply_blast", damage * 4.0, car.global_position)
	_sync_bombs()


## Server, as the clock runs out on the bomb job: every bomb still armed goes
## up ([method Heists._tick_timer] fails the job a beat later). Returns how many
## went off; cars already defused stay as they are.
func detonate_all() -> int:
	if not NetUtil.is_server(self) or _mode != Catalog.MODE_BOMBS:
		return 0
	var blown := 0
	for i in _cars.size():
		if _armed(_cars[i]):
			_explode(i)
			blown += 1
	if blown > 0:
		_changed()
	return blown


func _car_index(car_name: String) -> int:
	for i in _cars.size():
		if String((_cars[i] as Dictionary).get("name", "")) == car_name:
			return i
	return -1


## Every peer: a [MissionBomb] in each rigged car still armed, none elsewhere.
func _sync_bombs() -> void:
	for row: Variant in _cars:
		var car_row := row as Dictionary
		var car := _find(String(car_row.get("name", "")), Vehicle.GROUP) as Vehicle
		if car == null:
			continue
		var live := _armed(car_row)
		var have := MissionBomb.in_car(car)
		if live and have == null:
			MissionBomb.ensure_in(car, int(car_row.get("seed", 0)))
		elif not live and have != null:
			have.queue_free()


func _clear_bombs() -> void:
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		var bomb := MissionBomb.in_car(node)
		if bomb != null:
			bomb.queue_free()


# --------------------------------------------------------------------------
# Tick
# --------------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if not NetUtil.is_server(self):
		return
	if _mode == Catalog.MODE_CONVOY:
		_tick_traps()
	if _queue.is_empty():
		return
	_spawn_next(_queue.pop_front())


func _process(delta: float) -> void:
	if _mode == Catalog.MODE_CONVOY or not _trap_beacons.is_empty():
		_beacon_refresh -= delta
		if _beacon_refresh <= 0.0:
			_beacon_refresh = 0.25
			_sync_trap_beacons()
	if _mode != Catalog.MODE_BOMBS:
		return
	_bomb_refresh -= delta
	if _bomb_refresh > 0.0:
		return
	_bomb_refresh = 0.5
	_sync_bombs()


func _spawn_next(job: Dictionary) -> void:
	if not active():
		return
	var at: Vector3 = job.get("at", Vector3.ZERO)
	match StringName(job.get("kind", &"")):
		&"npc":
			var spot := at
			if NpcNav.is_ready():
				var snapped := NpcNav.closest_point(at)
				if absf(snapped.y - at.y) < 1.5 and snapped.distance_to(at) < 4.0:
					spot = snapped
			var npc := WorldRuntime.spawn_npc(&"mafia", spot, 2.0, "", "", NodePath(), 0.0,
				{"faction": FACTION, "yaw": float(job.get("yaw", 0.0))}) as Npc
			if npc == null:
				if bool(job.get("target", false)):
					_total = maxi(0, _total - 1)
					_changed()
				return
			npc.set_meta(&"mission_npc", true)
			NetInterest.release(npc)
			_npcs.append(npc)
			var squad := int(job.get("squad", -1))
			if squad >= 0 and squad < _squads.size():
				(_squads[squad]["members"] as Array).append(npc)
				if bool(_squads[squad].get("drawn", false)):
					_draw_on_nearest(npc)
			if bool(job.get("target", false)):
				_targets.append(String(npc.name))
				_changed()
			if bool(job.get("chase", false)):
				_draw_on_nearest(npc)
		&"van":
			var van := WorldRuntime.spawn_saved_vehicle(VAN_SCENE, at + Vector3.UP * 0.6,
				float(job.get("yaw", 0.0)), -1, {"unlocked": true}) as Vehicle
			if van == null:
				return
			van.set_meta(&"quest_no_save", true)
			van.park_on_ground.call_deferred(at, float(job.get("yaw", 0.0)))
			_vehicles.append(van)
			_vans.append(String(van.name))
			_load_van.call_deferred(van, job.get("bags", []), job.get("items", {}))
			_changed()
		&"sedan":
			var car := WorldRuntime.spawn_saved_vehicle(SEDAN_SCENE, at + Vector3.UP * 0.6,
				float(job.get("yaw", 0.0)), -1, {"unlocked": true}) as Vehicle
			if car == null:
				return
			car.set_meta(&"quest_no_save", true)
			car.park_on_ground.call_deferred(at, float(job.get("yaw", 0.0)))
			_vehicles.append(car)
			_cars.append({"name": String(car.name), "bomb": bool(job.get("bomb", false)),
				"state": Car.UNCHECKED, "seed": int(job.get("seed", 1))})
			_sync_bombs.call_deferred()
			_changed()


## Server, every [constant Heists.TICK] while the mission runs.
func tick(dt: float) -> void:
	if not NetUtil.is_server(self) or not active():
		return
	_tick_squads()
	match _mode:
		Catalog.MODE_WIPEOUT:
			_tick_wipeout()
		Catalog.MODE_CONVOY:
			_tick_trap_spots()
			_tick_convoy(dt)
		Catalog.MODE_BOMBS:
			_tick_bombs()


## A squad draws on the nearest player once one is within its radius
## (aggro on entering their ground), or once any member is already fighting.
func _tick_squads() -> void:
	for squad: Dictionary in _squads:
		if bool(squad.get("drawn", false)):
			continue
		var members: Array = squad.get("members", [])
		var trip := false
		for npc: Variant in members:
			if is_instance_valid(npc) and npc is HostileNpc and (npc as HostileNpc).is_hunting():
				trip = true
				break
		if not trip:
			trip = _player_within(squad.get("at", Vector3.ZERO), float(squad.get("radius", 20.0)))
		if not trip:
			continue
		squad["drawn"] = true
		for npc: Variant in members:
			if is_instance_valid(npc):
				_draw_on_nearest(npc as Node3D)


func _draw_on_nearest(npc: Node3D) -> void:
	if npc == null or not npc.has_method(&"join_chase"):
		return
	var target := _nearest_player(npc.global_position)
	if target != null:
		npc.call(&"join_chase", target)


func _tick_wipeout() -> void:
	var down := 0
	for target: String in _targets:
		var npc := _find(target, Npc.GROUP) as Npc
		if npc == null or npc.is_dead():
			down += 1
	if down != _down:
		var was := _down
		_down = down
		if _down > was and _down < _total:
			Heists.announce_mission(&"mission_kill", "Harbour Boy down  (%d/%d)" % [_down, _total])
		_changed()
	if _queue.is_empty() and _total > 0 and _down >= _total:
		Heists.finish_mission(true, "")


func _tick_convoy(dt: float) -> void:
	var spec := spec_of(_id)
	# A client left holding a copied run (its host gone) has no legs.
	for i in mini(_convoys.size(), _legs.size()):
		var leg := _legs[i]
		match int((_convoys[i] as Dictionary).get("state", Convoy.WAITING)):
			Convoy.WAITING:
				if GameState.clock() >= float(leg["depart_at"]) \
						or _player_within(leg["start"], float(spec.get("depart_range", 70.0))):
					_depart(i)
			Convoy.DRIVING:
				var van := convoy_van(i)
				if van == null or (van.has_method(&"is_wrecked") and bool(van.call(&"is_wrecked"))):
					# Gone without a wreck call (despawned, freed): count it as stopped.
					server_convoy_destroyed(i)
					if not active():
						return
					continue
				if _tick_leg(i, van, spec, dt):
					return


## One rolling convoy van. True when it made its stop (the job is over).
func _tick_leg(i: int, van: Vehicle, spec: Dictionary, dt: float) -> bool:
	var leg := _legs[i]
	var pos := van.global_position
	var last: Vector3 = leg["last"]
	if last.is_finite():
		leg["travelled"] = float(leg["travelled"]) + Vector2(pos.x - last.x, pos.z - last.z).length()
	leg["last"] = pos
	var goal: Vector3 = leg["goal"]
	var arrive := float(spec.get("arrive_radius", 10.0))
	if float(leg["travelled"]) >= float(leg["length"]) * 0.6 \
			and Vector2(pos.x - goal.x, pos.z - goal.z).length() <= arrive:
		var row: Dictionary = _convoys[i]
		row["state"] = Convoy.DONE
		_convoys[i] = row
		_changed()
		Heists.finish_mission(false, "VAN GOT AWAY")
		return true
	if bool(leg["crew_out"]):
		return false
	if van.linear_velocity.length() < 0.8 and _player_within(pos, BAIL_PLAYER_RANGE):
		leg["stopped"] = float(leg["stopped"]) + dt
		if float(leg["stopped"]) >= BAIL_STOPPED_SECONDS:
			_bail_crew(i, van)
	else:
		leg["stopped"] = 0.0
	return false


func _tick_bombs() -> void:
	if clock_stopped():
		_tick_home()
		return
	var dirty := false
	for i in _cars.size():
		var row: Dictionary = _cars[i]
		var state := int(row.get("state", Car.UNCHECKED))
		if state == Car.DEFUSED or state == Car.CLEAR or state == Car.BLOWN:
			continue
		var car := _find(String(row.get("name", "")), Vehicle.GROUP) as Vehicle
		var armed := bool(row.get("bomb", false))
		var wrecked := car == null or (car.has_method(&"is_wrecked") and bool(car.call(&"is_wrecked")))
		if wrecked:
			if armed:
				_explode(i)
				_changed()
				Heists.finish_mission(false, "BOMB WENT OFF")
				return
			row["state"] = Car.CLEAR
			_cars[i] = row
			dirty = true
			continue
		if state == Car.UNCHECKED and car.net_trunk > 0.5:
			row["state"] = Car.ARMED if armed else Car.CLEAR
			_cars[i] = row
			dirty = true
			if armed:
				Heists.announce_mission(&"mission_found", "Bomb in the trunk")
			else:
				Heists.announce_mission(&"mission_clear", "Trunk's clean  (%d/%d)" % [cars_checked(), _cars.size()])
	if dirty:
		_changed()


## Server, every bomb defused: recount who is back at Kastel HQ (peers hear
## when it moves); every living crew member there finishes the job.
func _tick_home() -> void:
	var home := Heists.count_crew_home()
	if home != _home:
		_home = home
		_changed()
	if home.y > 0 and home.x >= home.y:
		Heists.finish_mission(true, "")


# --------------------------------------------------------------------------
# Replication
# --------------------------------------------------------------------------

func to_state() -> Dictionary:
	if not active():
		return {}
	return {
		"id": String(_id),
		"mode": String(_mode),
		"targets": _targets,
		"total": _total,
		"down": _down,
		"vans": _vans,
		"convoys": _convoys.duplicate(true),
		"cars": _cars.duplicate(true),
		"trap_spots": _trap_spots.duplicate(),
		"trap_filled": _trap_filled.duplicate(),
		"stopped": _stopped_hours,
		"home": [_home.x, _home.y],
	}


func apply_state(data: Dictionary) -> void:
	if NetUtil.is_server(self):
		return
	if data.is_empty():
		if active():
			clear()
		return
	var was_mode := _mode
	_id = StringName(String(data.get("id", "")))
	_mode = StringName(String(data.get("mode", "")))
	_targets = PackedStringArray(data.get("targets", PackedStringArray()))
	_total = int(data.get("total", 0))
	_down = int(data.get("down", 0))
	_vans = PackedStringArray(data.get("vans", PackedStringArray()))
	var convoys: Variant = data.get("convoys", [])
	_convoys = (convoys as Array).duplicate(true) if convoys is Array else []
	var cars: Variant = data.get("cars", [])
	_cars = (cars as Array).duplicate(true) if cars is Array else []
	var spots: Variant = data.get("trap_spots", [])
	_trap_spots = (spots as Array).duplicate() if spots is Array else []
	var filled: Variant = data.get("trap_filled", [])
	_trap_filled = (filled as Array).duplicate() if filled is Array else []
	_stopped_hours = float(data.get("stopped", -1.0))
	var home: Variant = data.get("home", [])
	_home = Vector2i.ZERO
	if home is Array and (home as Array).size() >= 2:
		_home = Vector2i(int((home as Array)[0]), int((home as Array)[1]))
	_sync_trap_beacons()
	if was_mode == Catalog.MODE_BOMBS or _mode == Catalog.MODE_BOMBS:
		_sync_bombs()


func _changed() -> void:
	if Heists != null:
		Heists.mission_changed()


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

func _player_within(at: Vector3, radius: float) -> bool:
	if at == Vector3.ZERO:
		return false
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and not player.is_dead() and player.global_position.distance_to(at) <= radius:
			return true
	return false


func _nearest_player(from: Vector3) -> Player:
	var best: Player = null
	var best_d := INF
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var d := player.global_position.distance_to(from)
		if d < best_d:
			best_d = d
			best = player
	return best
