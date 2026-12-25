class_name GangFightEvent
extends Node

## The gang shootout ([WorldEventCatalog] `gang_fight`, started by
## [WorldEvents]). Two crews of street members ([GangNpc], the row's `sides`)
## walk in from the two ends of a fixed spot and shoot it out with the
## standing rival watch ([NpcGuard], [method GangNpc.join_fight]): real
## [Projectile]s, real gunfire reports, so citizens panic and officers in
## earshot come for the shooters the way they do for any crew fight.
##
## Spots come from [QuestSocket]s ([method spots]): a listed group of sockets
## is one spot (the ends are its two farthest sockets that see each other,
## else its two farthest), and every socket of a
## `points` id is one (the ends are found on the navmesh around it, on a line
## the crews can see and walk along). A spot next to a gang hangout is left
## out, so no corner crew stands and watches.
##
## It only starts with a player near a spot (and nobody close enough to see
## the crews appear), spawns one body a frame, and ends by itself: one crew
## down, the clock, a heist or turf fight starting, or every player gone
## (then everybody still standing despawns at once). Survivors walk off and
## are cleared once unseen. The dead are ordinary bodies: searchable, cleared
## by the body clear. Players are not a target unless they shoot a Harbour
## Boy first; Kastel is the household's own crew.
##
## This node is the event.

const THINK := 0.5
## No shot traded for this long once both crews stand: they close in.
const STALL_SECONDS := 8.0
const GONE_RANGE := 18.0
const GONE_FAR := 50.0
## World, props, vehicles: what a crew cannot see or shoot through.
const SIGHT_MASK := 1 | 16 | 128

enum Phase { GATHER, FIGHT, LEAVE }

## Ends found for `points` sockets, by socket instance id ([] = no clear
## line there). One navmesh search per socket per session.
static var _point_ends: Dictionary = {}
## [method spots]' whole list and the world + spec it was built for.
static var _spots_done: Array[Dictionary] = []
static var _spots_key := 0
static var _spots_ends := -1

## The catalog row's `fight` tuning (+ `forced` for the F3 trigger).
var tuning: Dictionary = {}
var spot_id: StringName = &""
var center := Vector3.ZERO
## Where each crew appears and where it stands to shoot.
var ends: Array[Vector3] = []
var posts: Array[Vector3] = []
var sides: Array[StringName] = []
## One list of bodies per side.
var crews: Array = [[], []]
var phase: int = Phase.GATHER
## How it ended (tests): &"won_<side>", &"timeout", &"called_off", &"culled", &"empty".
var outcome: StringName = &""

var _time := 0.0
var _think := 0.0
var _far_for := 0.0
var _stall := 0.0
var _closed_in := false
var _left := 0.0


## [WorldEvents] hook: a shootout at the nearest fixed spot [param player] is
## near enough to. Host only; null when no spot qualifies.
static func start_event(row: Dictionary, player: Player, _at: Vector3) -> Node:
	var spec: Dictionary = (row.get("fight", {}) as Dictionary).duplicate()
	spec["forced"] = bool(row.get("forced", false))
	# The crews walk and aim over the navmesh: not before it is baked.
	if not NpcNav.is_ready():
		return null
	var spot := pick_spot(player, spec)
	if spot.is_empty():
		return null
	var event := GangFightEvent.new()
	event.name = "GangFightEvent"
	WorldRuntime.current.add_child(event)
	event.begin(spot, spec)
	return event


## [WorldEvents] `idle_step`: one more street corner looked at
## ([method spots] searches one new socket per call), so the list is whole
## well before the first fight is due.
static func idle_step(row: Dictionary) -> void:
	if not NpcNav.is_ready() or WorldRuntime.current == null or not WorldRuntime.current.is_inside_tree():
		return
	spots(row.get("fight", {}), WorldRuntime.current.get_tree())


## Every fixed spot: {id, ends: [a, b], center}. See the class notes. Needs
## the navmesh for `points` (none of those before it is baked), and looks for
## the line of only one new `points` socket per call (a few ms each, hitch
## rule), so the list fills in over the first calls of a session; a forced
## start (F3) searches them all at once.
static func spots(spec: Dictionary, tree: SceneTree) -> Array[Dictionary]:
	# The sockets never move: once every `points` socket has its line, the
	# list is kept for this world (idle_step asked again every 2 s, with
	# O(n^2) sight rays over the `spots` pairs each time).
	var world := WorldRuntime.current
	var key := hash([world.get_instance_id() if world != null else 0, spec.get("spots", []),
		spec.get("points", []), spec.get("max_span", 60.0), spec.get("apart", 25.0)])
	# A cleared line cache (a new world, tests) builds the list again.
	if key == _spots_key and _point_ends.size() == _spots_ends:
		return _spots_done.duplicate()
	var whole := true
	var out: Array[Dictionary] = []
	var span := float(spec.get("max_span", 60.0))
	var searches := 999 if bool(spec.get("forced", false)) else 1
	for id: Variant in spec.get("spots", []):
		var marks := QuestSocket.all_of(StringName(id), tree)
		var best := -1.0
		var a := Vector3.ZERO
		var b := Vector3.ZERO
		for i in marks.size():
			for j in range(i + 1, marks.size()):
				var d := marks[i].global_position.distance_to(marks[j].global_position)
				if d > span:
					continue
				# Two ends that see each other beat a longer pair that do not.
				if _in_sight(marks[i], marks[j]):
					d += span
				if d > best:
					best = d
					a = marks[i].global_position
					b = marks[j].global_position
		if best > 0.0 and not _near_hangout((a + b) * 0.5, spec, tree):
			out.append({"id": StringName(id), "ends": [a, b], "center": (a + b) * 0.5})
	for id: Variant in spec.get("points", []):
		var index := 0
		for mark: Node3D in QuestSocket.all_of(StringName(id), tree):
			index += 1
			var at := mark.global_position
			if _near_hangout(at, spec, tree) or _near_spot(at, out, float(spec.get("apart", 25.0))):
				continue
			if not _point_ends.has(mark.get_instance_id()):
				if searches <= 0:
					whole = false
					continue
				searches -= 1
			var line := _point_line(mark, spec)
			if line.size() == 2:
				out.append({"id": StringName("%s_%d" % [id, index]), "ends": line, "center": at})
	if whole:
		_spots_key = key
		_spots_ends = _point_ends.size()
		_spots_done = out.duplicate()
	return out


static func _in_sight(a: Node3D, b: Node3D) -> bool:
	if not a.is_inside_tree():
		return false
	var space := a.get_world_3d().direct_space_state
	var none: Array[RID] = []
	return space != null and NpcCombat.segment_clear(space, a.global_position + Vector3.UP * 1.4,
		b.global_position + Vector3.UP * 1.4, none, SIGHT_MASK)


## A gang's own corner ([NpcGroupPoint] of either side) within `hangout_clear`.
static func _near_hangout(at: Vector3, spec: Dictionary, tree: SceneTree) -> bool:
	var clear := float(spec.get("hangout_clear", 35.0))
	var gangs: Array = spec.get("sides", [])
	for node: Node in tree.get_nodes_in_group(NpcGroupPoint.GROUP):
		var group := node as NpcGroupPoint
		if group != null and gangs.has(group.crowd_faction()) \
				and group.global_position.distance_to(at) < clear:
			return true
	return false


static func _near_spot(at: Vector3, found: Array[Dictionary], apart: float) -> bool:
	for spot: Dictionary in found:
		if (spot["center"] as Vector3).distance_to(at) < apart:
			return true
	return false


## The two ends for a `points` socket: `reach` metres either side of it (the
## listed reaches in turn) on the first line (six headings) that is on the
## navmesh at both ends, level, in plain sight of each other and a short walk
## apart. Cached per socket.
static func _point_line(mark: Node3D, spec: Dictionary) -> Array:
	var key := mark.get_instance_id()
	if _point_ends.has(key):
		return _point_ends[key]
	if not NpcNav.is_ready() or not mark.is_inside_tree():
		return []
	var line: Array = []
	var space := mark.get_world_3d().direct_space_state
	var at := mark.global_position
	# The longest line first; a tight corner gets a shorter one.
	for reach: Variant in spec.get("reach", [9.0]):
		for deg in range(0, 180, 30):
			var dir := Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(float(deg)))
			var a := _stand_at(at + dir * float(reach), at.y)
			var b := _stand_at(at - dir * float(reach), at.y)
			if a == Vector3.INF or b == Vector3.INF:
				continue
			var none: Array[RID] = []
			if space == null or not NpcCombat.segment_clear(space, a + Vector3.UP * 1.4,
					b + Vector3.UP * 1.4, none, SIGHT_MASK):
				continue
			# A path that stops short (a wall between them) is no walk.
			var walk := NpcNav.path_toward(a, b)
			if walk.is_empty() or walk[walk.size() - 1].distance_to(b) > 1.5 					or NpcNav.path_length(walk) > float(reach) * 3.2:
				continue
			line = [a, b]
			break
		if not line.is_empty():
			break
	_point_ends[key] = line
	return line


static func _stand_at(want: Vector3, level: float) -> Vector3:
	var at := NpcNav.closest_point(want)
	if Vector2(at.x - want.x, at.z - want.z).length() > 1.5 or absf(at.y - level) > 1.0:
		return Vector3.INF
	return at


## The nearest spot with [param player] inside the `near` band and no player
## within `clear` of either end. A forced start takes the nearest, whatever.
static func pick_spot(player: Player, spec: Dictionary) -> Dictionary:
	var tree := player.get_tree()
	var forced := bool(spec.get("forced", false))
	var near: Array = spec.get("near", [30.0, 110.0])
	var clear := float(spec.get("clear", 22.0))
	var best: Dictionary = {}
	var best_d := INF
	for spot: Dictionary in spots(spec, tree):
		var d := player.global_position.distance_to(spot["center"])
		if d >= best_d:
			continue
		if not forced:
			if d < float(near[0]) or d > float(near[1]):
				continue
			var seen := false
			for node: Node in tree.get_nodes_in_group(&"player"):
				var p := node as Player
				for end: Vector3 in spot["ends"]:
					if p != null and p.global_position.distance_to(end) < clear:
						seen = true
			if seen:
				continue
		best_d = d
		best = spot
	return best


## Host: the crews are on their way.
func begin(spot: Dictionary, spec: Dictionary) -> void:
	tuning = spec
	spot_id = StringName(spot["id"])
	center = spot["center"]
	for end: Vector3 in spot["ends"]:
		ends.append(end)
	for side: Variant in tuning.get("sides", [&"harbour", &"kastel"]):
		sides.append(StringName(side))
	# Each crew shoots from `gap` / 2 short of the middle (from its own end
	# when the spot is tighter than that).
	var half := float(tuning.get("gap", 14.0)) * 0.5
	for end: Vector3 in ends:
		var post := center + (end - center).limit_length(half)
		posts.append(NpcNav.closest_point(post) if NpcNav.is_ready() else post)
	phase = Phase.GATHER
	_spawn_crews()


## One body a frame (hitch rule), the sides in turn.
func _spawn_crews() -> void:
	var per_side := int(tuning.get("crew", 3))
	for i in per_side * 2:
		if i > 0:
			await get_tree().process_frame
			if not is_inside_tree() or phase != Phase.GATHER:
				return
		var side := i % 2
		if side >= sides.size() or side >= ends.size():
			continue
		var jitter := Vector3(randf_range(-1.6, 1.6), 0.0, randf_range(-1.6, 1.6))
		var at := ends[side] + jitter
		if NpcNav.is_ready():
			var snapped := NpcNav.closest_point(at)
			at = snapped if absf(snapped.y - ends[side].y) < 0.6 else ends[side]
		var to_mid := center - at
		var body := WorldRuntime.spawn_npc(&"mafia", at, 2.0, "", "", NodePath(), 0.0,
			{"faction": sides[side], "yaw": atan2(-to_mid.x, -to_mid.z)}) as GangNpc
		if body == null:
			continue
		body.set_meta(&"quest_no_save", true)
		body.lose_sight_seconds = 8.0
		body.join_fight(GangCatalog.gang(sides[side]).get("rivals", []))
		body.march_to(posts[side] + Vector3(randf_range(-2.0, 2.0), 0.0, randf_range(-2.0, 2.0)))
		(crews[side] as Array).append(body)
	phase = Phase.FIGHT
	if standing(0) == 0 or standing(1) == 0:
		# The spawner had no room for a fight.
		outcome = &"empty"
		_despawn_standing()
		queue_free()


## Living, still in the fight.
func standing(side: int) -> int:
	var count := 0
	for body: Variant in crews[side]:
		if is_instance_valid(body) and (body as GangNpc).health > 0.0 and not (body as GangNpc).fleeing:
			count += 1
	return count


func fighters() -> Array[GangNpc]:
	var out: Array[GangNpc] = []
	for crew: Variant in crews:
		for body: Variant in crew:
			if is_instance_valid(body) and (body as GangNpc).health > 0.0:
				out.append(body)
	return out


func _physics_process(delta: float) -> void:
	if not Net.is_server() or phase == Phase.GATHER:
		return
	_think -= delta
	if _think > 0.0:
		return
	var step := THINK - _think
	_think = THINK
	if phase == Phase.FIGHT:
		_tick_fight(step)
	else:
		_tick_leave(step)


func _tick_fight(step: float) -> void:
	_time += step
	# Nobody around to see it: everything goes at once.
	if _nearest_player() > float(tuning.get("cull", 130.0)):
		_far_for += step
		if _far_for >= float(tuning.get("cull_seconds", 6.0)):
			outcome = &"culled"
			_despawn_standing()
			queue_free()
			return
	else:
		_far_for = 0.0
	for side in sides.size():
		if standing(side) == 0:
			outcome = StringName("won_%s" % sides[1 - side])
			_start_leave()
			return
	if _time >= float(tuning.get("seconds", 75.0)):
		outcome = &"timeout"
		_start_leave()
		return
	if WorldEvents.session_blocker() != "":
		outcome = &"called_off"
		_start_leave()
		return
	_tick_stall(step)


## Both crews at their posts and nobody has a line: they walk at each other.
func _tick_stall(step: float) -> void:
	if _closed_in:
		return
	for body: GangNpc in fighters():
		if body.is_fighting_rival() or body.is_hunting():
			_stall = 0.0
			return
	_stall += step
	if _stall < STALL_SECONDS:
		return
	_closed_in = true
	for body: GangNpc in fighters():
		body.march_to(center + Vector3(randf_range(-3.0, 3.0), 0.0, randf_range(-3.0, 3.0)))


func _nearest_player() -> float:
	var best := INF
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Player
		if p != null and is_instance_valid(p):
			best = minf(best, p.global_position.distance_to(center))
	return best


## Whoever still stands walks back the way they came.
func _start_leave() -> void:
	phase = Phase.LEAVE
	_left = float(tuning.get("leave_seconds", 30.0))
	for side in crews.size():
		var away := ends[side] - center
		away.y = 0.0
		away = away.normalized() if away.length_squared() > 0.0001 else Vector3.FORWARD
		var exit := ends[side] + away * 35.0
		if NpcNav.is_ready():
			exit = NpcNav.closest_point(exit)
		for body: Variant in crews[side]:
			if is_instance_valid(body) and (body as GangNpc).health > 0.0:
				(body as GangNpc).leave_fight()
				(body as GangNpc).flee_to(exit)


func _tick_leave(step: float) -> void:
	_left -= step
	var far := _nearest_player() > float(tuning.get("cull", 130.0))
	var left := 0
	for body: GangNpc in fighters():
		if far or _left <= 0.0 or WorldEvents.unseen(body, GONE_RANGE, GONE_FAR):
			body.queue_free()
		else:
			left += 1
	if left == 0:
		queue_free()


func _despawn_standing() -> void:
	for body: GangNpc in fighters():
		body.queue_free()


## Cut short (the world unloading, a test): nobody is left standing around
## with no one running them. Bodies on the ground stay for the body clear.
func _exit_tree() -> void:
	for body: GangNpc in fighters():
		if not body.is_queued_for_deletion():
			body.queue_free()
