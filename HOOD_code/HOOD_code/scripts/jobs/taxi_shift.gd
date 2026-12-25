class_name TaxiShift
extends RefCounted

## The Taxi Driver job's fares, for [Jobs]. A shift is the usual van-job
## frame (the Dispatcher's brief by the cab, the cab back to its spot, the
## money from the Dispatcher) with one `fare_pickup` + `fare_drop` pair of
## steps per fare in between:
##
##   fare_pickup  "Pick up <name> at <stop>": the fare ([TaxiFareNpc]) is
##                stood at the stop's kerb once a crewmate is within
##                [constant SPAWN_RANGE] (out of every player's sight when a
##                spot near the stop allows it). A crew-driven cab stopped
##                within [constant HAIL_RANGE] makes them walk over and get
##                in; the step is done once they sit in the back.
##   fare_drop    "Drive <name> to <stop>": the cab stopped within
##                [constant DROP_RANGE] of the stop lets them out; they walk
##                off and despawn out of sight. The fare's `pay` goes on the
##                shift's total (paid at the Dispatcher, like every phone job).
##
## Stops are the world's `taxi_<id>` [QuestSocket]s (the phone TAXI app's
## stops, [method Taxi.stops]), so a fare is always at a named kerb.
## The shift fails (no pay) when the cab is wrecked, a fare is hurt, or the
## crew leaves the cab for [constant ABANDON_SECONDS].
##
## Host-only apart from [method fare_of] / [method pin_fare] (pins). The live
## fare is the job's `fare` piece ([method Jobs._piece]); its node name goes
## in the job (`fare_name`) so clients can pin it.

const Catalog := preload("res://scripts/jobs/jobs_catalog.gd")

const PICKUP := "fare_pickup"
const DROP := "fare_drop"
## A crewmate this close to the stop puts the fare there.
const SPAWN_RANGE := 75.0
## A crew-driven cab stopped this close (flat) to the fare: they come over.
const HAIL_RANGE := 16.0
## Slower than this (m/s) counts as stopped.
const STOP_SPEED := 1.5
## The cab moved off this far, or faster than [constant LEAVE_SPEED]: the fare
## stops walking to it and waits again.
const UNHAIL_RANGE := 24.0
const LEAVE_SPEED := 4.0
## The cab stopped this close (flat) to the drop-off lets the fare out.
const DROP_RANGE := 16.0
## Nobody on the crew within [constant ABANDON_RANGE] of the cab for this long
## while fares are on: the shift is over.
const ABANDON_RANGE := 90.0
const ABANDON_SECONDS := 45.0
## Where an unseen fare may appear, in the stop's frame (-Z faces the street):
## along the pavement either side of the kerb spot, then a step behind it.
## A spot only counts with a clear straight walk to the stop (no wall, no
## shop interior), so the fare is at the kerb in a few seconds.
const SPAWN_OFFSETS: Array[Vector3] = [Vector3(9.0, 0.0, 1.0), Vector3(-9.0, 0.0, 1.0),
	Vector3(14.0, 0.0, 1.0), Vector3(-14.0, 0.0, 1.0), Vector3(0.0, 0.0, 4.0)]
## A candidate spot this far off the navmesh (or this far up / down) is no good.
const SPAWN_ON_MESH := 1.5
const SPAWN_RISE := 1.0
## Sight checks for "out of view": eye-to-point rays on the World layer.
const SEEN_NEAR := 10.0
const SEEN_RANGE := 70.0

const WRECK_LINE := "The cab's a wreck. Dispatch isn't paying for that."
const HURT_LINE := "You hurt a fare. Dispatch pulled you off the road."
const ABANDON_LINE := "You walked off and left the cab. Dispatch had it towed."
## The short reasons on the red JOB FAILED card ([method Jobs._fail]).
const WRECK_REASON := "Cab wrecked"
const HURT_REASON := "You hurt a fare"
const ABANDON_REASON := "You left the cab"


# --------------------------------------------------------------------------
# Rolling a shift
# --------------------------------------------------------------------------

## The world's taxi stops `{id, name, spot, yaw}` (only real `taxi_<id>`
## sockets, never [constant Taxi.STOPS]' fallback spots).
static func stops(tree: SceneTree) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if Taxi == null or tree == null:
		return out
	for row: Dictionary in Taxi.stops():
		if QuestSocket.first_of(StringName("taxi_%s" % String(row["id"])), tree) != null:
			out.append(row)
	return out


## [param count] fares as step pairs, the first pickup near [param from] (the
## cab's spot). Empty when the world has too few stops.
static func roll_fares(tree: SceneTree, count: int, from: Vector3) -> Array:
	var pool := stops(tree)
	if pool.size() < 3 or count <= 0:
		return []
	var names: Array[String] = Catalog.FARE_NAMES.duplicate()
	names.shuffle()
	var steps: Array = []
	var last := from
	var last_id := &""
	for i in count:
		var pick := _pick_stop(pool, last, 25.0, Catalog.TAXI_NEXT_PICKUP, [last_id])
		if pick.is_empty():
			return []
		var pick_at: Vector3 = pick["spot"]
		var drop := _pick_stop(pool, pick_at, Catalog.TAXI_MIN_RIDE, INF, [StringName(pick["id"])])
		if drop.is_empty():
			return []
		var drop_at: Vector3 = drop["spot"]
		var who: String = names[i % names.size()]
		var fare := Catalog.taxi_fare(_flat(pick_at, drop_at))
		var from_place := String(pick["name"])
		var to_place := String(drop["name"])
		steps.append({"kind": PICKUP, "at": [pick_at.x, pick_at.y, pick_at.z],
			"yaw": float(pick["yaw"]), "stop": String(pick["id"]), "count": 1, "name": who,
			"model": Catalog.body_for(who), "place": from_place,
			"text": "Pick up %s at %s" % [who, from_place], "mark": "Fare: %s" % who,  # TRANSLATE
			"show_van": true})
		steps.append({"kind": DROP, "at": [drop_at.x, drop_at.y, drop_at.z],
			"yaw": float(drop["yaw"]), "stop": String(drop["id"]), "count": 1, "name": who,
			"place": to_place, "pay": fare,
			"text": "Drive %s to %s" % [who, to_place], "mark": "Drop off: %s" % who})  # TRANSLATE
		last = drop_at
		last_id = StringName(drop["id"])
	return steps


## Every fare's `pay` in [param steps].
static func fares_pay(steps: Array) -> int:
	var total := 0
	for raw: Variant in steps:
		var step := raw as Dictionary
		if step != null and String(step.get("kind", "")) == DROP:
			total += int(step.get("pay", 0))
	return total


## A random stop [param near_min]..[param near_max] (flat) from [param from],
## never one of [param skip]; wider when none fits.
static func _pick_stop(pool: Array[Dictionary], from: Vector3, near_min: float, near_max: float,
		skip: Array) -> Dictionary:
	var fits: Array[Dictionary] = []
	var far: Array[Dictionary] = []
	var any: Array[Dictionary] = []
	for row: Dictionary in pool:
		if skip.has(StringName(row["id"])):
			continue
		var d := _flat(row["spot"] as Vector3, from)
		any.append(row)
		if d >= near_min:
			far.append(row)
			if d <= near_max:
				fits.append(row)
	for list: Array[Dictionary] in [fits, far, any]:
		if not list.is_empty():
			return list[randi() % list.size()]
	return {}


# --------------------------------------------------------------------------
# The shift on the host
# --------------------------------------------------------------------------

## Host, a few times a second while a taxi job runs (after the brief).
## [param delta]: seconds since the last call.
static func tick(key: String, job: Dictionary, step: Dictionary, delta: float) -> void:
	var kind := String(step.get("kind", ""))
	var cab := Jobs._piece(key, "van") as Vehicle
	var fare := Jobs._piece(key, "fare") as TaxiFareNpc
	if cab != null and cab.is_wrecked() and kind != Jobs.PAYDAY:
		if fare != null and fare.is_seated_in(cab):
			fare.server_alight()
			fare.apply_hit(ExplosionFx.LETHAL_DAMAGE, cab.global_position, 20.0, Vector3.UP)
		Jobs._set_piece(key, "fare", null)
		Jobs._fail(key, WRECK_LINE, WRECK_REASON)
		return
	if fare != null and fare.is_hurt() and not fare.is_leaving():
		# Shot, run over or knocked down: they are off; a living one runs.
		Jobs._set_piece(key, "fare", null)
		if not fare.is_dead():
			fare.server_leave()
		Jobs._fail(key, HURT_LINE, HURT_REASON)
		return
	if kind != PICKUP and kind != DROP:
		_set_away(key, 0.0)
		return
	if cab != null and not _crew_near(key, cab.global_position, ABANDON_RANGE):
		var away := _away(key) + delta
		_set_away(key, away)
		if away >= ABANDON_SECONDS:
			Jobs._fail(key, ABANDON_LINE, ABANDON_REASON)
			return
	else:
		_set_away(key, 0.0)
	if kind == PICKUP:
		_tick_pickup(key, job, step, cab, fare)
	else:
		_tick_drop(key, job, step, cab, fare)


static func _tick_pickup(key: String, job: Dictionary, step: Dictionary, cab: Vehicle,
		fare: TaxiFareNpc) -> void:
	var at := Jobs._vec(step.get("at", []))
	if fare == null or fare.is_leaving():
		if _crew_near(key, at, SPAWN_RANGE):
			_spawn_fare(key, job, step, at, null)
		return
	if fare.is_seated():
		if fare.is_seated_in(cab):
			Jobs._advance(key)
		return
	if cab == null:
		return
	var gap := _flat(cab.global_position, fare.global_position)
	var speed := cab_speed(cab)
	match fare.net_fare:
		TaxiFareNpc.Fare.WAIT, TaxiFareNpc.Fare.TO_STAND:
			# By the fare, or by their stop while they are still on the way to it.
			var near := gap <= HAIL_RANGE or _flat(cab.global_position, at) <= HAIL_RANGE
			if near and speed < STOP_SPEED and crew_drives(key, cab):
				fare.server_hail(cab)
		TaxiFareNpc.Fare.TO_CAB:
			if (gap > UNHAIL_RANGE and _flat(cab.global_position, at) > HAIL_RANGE) or speed > LEAVE_SPEED:
				fare.server_unhail()


static func _tick_drop(key: String, job: Dictionary, step: Dictionary, cab: Vehicle,
		fare: TaxiFareNpc) -> void:
	if fare == null:
		# Loaded mid-ride (or a rejoin): the fare is back in the back seat.
		if cab != null and cab.is_inside_tree():
			_spawn_fare(key, job, step, cab.global_position, cab)
		return
	if cab == null or not fare.is_seated_in(cab):
		if not fare.is_seated() and fare.net_fare != TaxiFareNpc.Fare.TO_CAB and cab != null:
			fare.server_seat(cab)  # out of the seat somehow: back in
		return
	var at := Jobs._vec(step.get("at", []))
	if _flat(cab.global_position, at) > DROP_RANGE or cab_speed(cab) >= STOP_SPEED:
		return
	fare.server_alight()
	Jobs._set_piece(key, "fare", null)
	Jobs._toast_key(key, "%s got out. %s on the meter." % [String(step.get("name", "Your fare")),
		GameState.format_money(int(step.get("pay", 0)))], true)
	Jobs._advance(key)
	announce_next(key)


## Host: the job under [param key] now waits on a pickup: tell the crew who
## is calling and from where.
static func announce_next(key: String) -> void:
	var next := Jobs._step_of(Jobs.job_of(key))
	if String(next.get("kind", "")) == PICKUP:
		var who := String(next.get("name", "Somebody"))
		var place := String(next.get("place", ""))
		Jobs._toast_key(key, "%s needs a ride from %s." % [who, place] if not place.is_empty()
			else "%s needs a ride." % who, true)


## Host: the GLB of [param step]'s fare: the pickup's `model` (a drop-off
## row has none: the pickup's before it, so a fare loaded mid-ride is the
## same person), rolled again and kept when it does not fit the fare's name
## ([method JobsCatalog.body_fits]; a save from before 0.14.7).
static func fare_model(job: Dictionary, step: Dictionary) -> String:
	var who := String(step.get("name", ""))
	var row := step
	if not row.has("model"):
		var steps: Array = job.get("steps", [])
		for i in range(steps.find(step) - 1, -1, -1):
			var prev := steps[i] as Dictionary
			if prev != null and String(prev.get("kind", "")) == PICKUP and String(prev.get("name", "")) == who:
				row = prev
				break
	var model := String(row.get("model", ""))
	if not Catalog.body_fits(model, who):
		model = Catalog.body_for(who)
		row["model"] = model
	return model


## Host: the fare for [param step], waiting at [param at] (picked out of
## sight when it can be), or straight in [param seated_in]'s back seat.
static func _spawn_fare(key: String, job: Dictionary, step: Dictionary, at: Vector3,
		seated_in: Vehicle) -> TaxiFareNpc:
	var yaw := float(step.get("yaw", 0.0))
	if seated_in == null:
		# Another cab's fare (or a giver) already waits on this stop: beside them.
		at = Jobs.stand_clear(key, at, yaw)
		step["wait"] = [at.x, at.y, at.z]
	var spot := at if seated_in != null else unseen_spot(at, yaw, Jobs.get_tree())
	var extra := {"client": String(step.get("name", "Passenger")), "yaw": yaw}
	if seated_in != null:
		extra["fare_ride"] = String(seated_in.name)
	var made := WorldRuntime.spawn_npc(&"taxi_fare", spot, 0.0, Catalog.FARE_SCENE,
		fare_model(job, step), NodePath(), 0.0, extra)
	var fare := made as TaxiFareNpc
	if fare == null:
		if made != null:
			made.queue_free()
		var world := WorldRuntime.current
		if world != null and world.director != null:
			# A full spawner: the farthest street walker goes home for this one.
			world.director.free_farthest_walker()
		return null
	fare.set_meta(&"job_key", key)
	fare.set_meta(&"quest_no_save", true)
	if seated_in != null:
		fare.server_seat(seated_in)
	else:
		fare.server_wait_at(at, yaw)
	Jobs._set_piece(key, "fare", fare)
	job["fare_name"] = String(fare.name)
	Jobs._changed()
	return fare


## Host: the job's fare walks off (job dropped, failed or done). A seated one
## gets out first.
static func clear(key: String) -> void:
	if not Jobs._live.has(key):
		return
	var fare := Jobs._piece(key, "fare") as TaxiFareNpc
	if fare != null and not fare.is_dead():
		fare.server_leave()
	Jobs._set_piece(key, "fare", null)
	_set_away(key, 0.0)


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

## The cab's speed on the host: its own while the host simulates it, the
## driver's streamed speed while a client drives (the host copy is frozen).
static func cab_speed(cab: Vehicle) -> float:
	if cab == null:
		return 0.0
	return cab.linear_velocity.length() if cab.is_multiplayer_authority() else absf(cab.net_speed)


## Somebody on the job under [param key] is driving [param cab].
static func crew_drives(key: String, cab: Vehicle) -> bool:
	if cab == null or cab.net_driver == 0:
		return false
	for player: Player in Jobs._crew_players(key):
		if player.peer_id == cab.net_driver:
			return true
	return false


static func _crew_near(key: String, at: Vector3, reach: float) -> bool:
	for player: Player in Jobs._crew_players(key):
		if _flat(player.global_position, at) <= reach:
			return true
	return false


static func _away(key: String) -> float:
	var live: Dictionary = Jobs._live
	return float((live.get(key, {}) as Dictionary).get("cab_away", 0.0))


static func _set_away(key: String, seconds: float) -> void:
	var live: Dictionary = Jobs._live
	if not live.has(key):
		if seconds <= 0.0:
			return
		live[key] = {}
	(live[key] as Dictionary)["cab_away"] = seconds


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## A walkable spot near the stop at [param at] that no player can see (the
## stop's frame: [param yaw], -Z to the street), else the stop itself.
static func unseen_spot(at: Vector3, yaw: float, tree: SceneTree) -> Vector3:
	if not NpcNav.is_ready():
		return at
	var basis := Basis(Vector3.UP, yaw)
	for off: Vector3 in [Vector3.ZERO] + SPAWN_OFFSETS:
		var want := at + basis * off
		var spot := NpcNav.closest_point(want)
		if _flat(spot, want) > SPAWN_ON_MESH or absf(spot.y - at.y) > SPAWN_RISE:
			continue
		if off != Vector3.ZERO and not _clear_walk(spot, at, tree):
			continue
		if not seen_by_players(null, spot + Vector3.UP * 1.2, SEEN_NEAR, SEEN_RANGE, tree):
			return spot
	return at


## A straight walk from [param from] to [param to]: nothing on the World or
## prop layers at knee and chest height between them.
static func _clear_walk(from: Vector3, to: Vector3, tree: SceneTree) -> bool:
	var world := WorldRuntime.current
	if world == null or not world.is_inside_tree():
		return false
	var space := world.get_world_3d().direct_space_state
	for h: float in [0.5, 1.3]:
		var ray := PhysicsRayQueryParameters3D.create(from + Vector3.UP * h, to + Vector3.UP * h, 1 | 16)
		if not space.intersect_ray(ray).is_empty():
			return false
	return tree != null


## True when a player stands within [param near] of [param point], or within
## [param reach] with a clear World-layer line from their eyes to it.
static func seen_by_players(from: Node, point: Vector3, near: float, reach: float,
		tree: SceneTree = null) -> bool:
	if tree == null and from != null and from.is_inside_tree():
		tree = from.get_tree()
	if tree == null:
		return false
	var space: PhysicsDirectSpaceState3D = null
	for node: Node in tree.get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not player.is_inside_tree() or player.is_dead():
			continue
		var eye := player.los_position() + Vector3.UP * 0.2
		var d := eye.distance_to(point)
		if d <= near:
			return true
		if d > reach:
			continue
		if space == null:
			space = player.get_world_3d().direct_space_state
		var ray := PhysicsRayQueryParameters3D.create(eye, point, 1)
		if space.intersect_ray(ray).is_empty():
			return true
	return false


## Every peer: the fare of [param job] (found by node name), or null.
static func fare_of(job: Dictionary, tree: SceneTree) -> TaxiFareNpc:
	var wanted := String(job.get("fare_name", ""))
	if wanted.is_empty() or tree == null:
		return null
	for node: Node in tree.get_nodes_in_group(Npc.GROUP):
		if String(node.name) == wanted and is_instance_valid(node):
			return node as TaxiFareNpc
	return null
