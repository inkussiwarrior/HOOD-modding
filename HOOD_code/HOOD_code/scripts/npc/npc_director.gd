class_name NpcDirector
extends PedestrianDirector

## Server sidewalk director. Spawns our [Npc] / [PoliceNpc] scenes onto
## [NpcPath] routes, [NpcGroupPoint] hangouts, and [NpcStationaryGroup] clusters.

const PlayerViews := preload("res://scripts/core/player_views.gd")

## Most sidewalk walkers freed per tick when the Pedestrian density setting
## drops mid-session ([method _trim_excess]), so the street thins out over a
## few seconds instead of in one frame.
const TRIM_PER_TICK := 2
## Seen (never trimmed): within this of a player, or in front of one
## ([constant TRIM_SIGHT_COS] flat cone) inside the hide range.
const TRIM_NEAR := 14.0
const TRIM_SIGHT_COS := 0.34
## A route's cull range times this covers every view distance's hide range
## (ULTRA is 1.45x HIGH): past it the body is hidden on every peer.
const TRIM_HIDE_SCALE := 1.5

var _points_cache: Array[Node] = []
var _points_frame := -1
## The NPC spawner's authored spawn_limit (density 1), kept on first use.
var _base_spawn_limit := -1


func _ready() -> void:
	super._ready()
	if Engine.is_editor_hint():
		return
	GameConfig.ped_density_changed.connect(apply_density)
	# The world's spawner is not ready yet (a parent readies after its children).
	apply_density.call_deferred()


## Pedestrian density ([member GameConfig.ped_density]). The host's (or a solo
## player's) setting is the session's: routes, caps and the NPC spawner's limit
## scale with it ([method PedestrianDirector.set_density]). A client keeps the
## HIGH limit on its spawner, so whatever the host picked always fits (a
## client's own setting does nothing to the session). [WorldRuntime] calls it
## again when the session starts, since host or client is known only then.
func apply_density() -> void:
	var host := not Net.is_online() or Net.is_server()
	set_density(GameConfig.ped_density_scale() if host else 1)
	var world := get_parent() as WorldRuntime
	var spawner := world.npc_spawner if world != null else null
	if spawner == null:
		return
	if _base_spawn_limit < 0:
		_base_spawn_limit = spawner.spawn_limit
	if _base_spawn_limit <= 0:
		return
	var top: int = GameConfig.PED_DENSITY_SCALES[GameConfig.PED_DENSITY_SCALES.size() - 1]
	spawner.spawn_limit = _base_spawn_limit * (density_scale if host else top)


func spawn_in_front_of(player: Node3D, kind: StringName) -> void:
	if player == null:
		return
	var ahead := player.global_position - player.global_basis.z * 2.4
	WorldRuntime.spawn_npc(kind, ahead, 6.0)


func target_population() -> int:
	var total := super.target_population()
	for point: Node in _group_points():
		total += int(point.get("npc_count"))
	return total


func raise_wanted_chase(target: Node3D, radius: float = 42.0, life: float = 28.0) -> PedestrianEvent:
	var ev := super.raise_wanted_chase(target, radius, life)
	if target == null:
		return ev
	for point: Node in _group_points():
		if not point.has_method("live_walkers"):
			continue
		for walker: Node in point.call("live_walkers"):
			if walker != null and walker.has_method("join_chase"):
				walker.call("join_chase", target)
	return ev


## Server: sends the ambient walker (sidewalk route or hangout) farthest from
## every player home, freeing an NPC spawner slot for something that must
## stand ([WeedDeals] buyer on a full spawner). Busy or dead bodies stay.
## False when there is none to send.
func free_farthest_walker() -> bool:
	var best: Npc = null
	var best_d := -1.0
	for node: Node in _all_walkers():
		var npc := node as Npc
		if npc == null or npc.is_queued_for_deletion() or npc.is_dead() or npc.is_busy():
			continue
		var d := npc.distance_to_nearest_player()
		if d > best_d:
			best_d = d
			best = npc
	if best == null:
		return false
	best.queue_free()
	return true


## The shared cull points ([method PlayerViews.points]): the opening
## cinematic's camera (and its next shot) stand in for the local player.
func _presence_points() -> PackedVector3Array:
	return PlayerViews.points(get_tree())


func _can_direct() -> bool:
	return WorldRuntime.current != null and Net.is_server()


## Every peer: bodies asleep here (frozen far from every player on the host,
## hidden past the cull range on a client) get a slice of visits per tick,
## which wakes them when a player comes back or something happens to them.
func _physics_process(_delta: float) -> void:
	Npc.sweep_sleepers()


func _tick() -> void:
	super._tick()
	_tick_groups()
	_trim_excess()


## Density dropped mid-session: frees up to [constant TRIM_PER_TICK] idle
## walkers no player can see from routes holding more than their
## [method PedestrianPath.target_count]. A crew or patrol leaves whole. The
## caps only stop new spawns, as before, so LOW plays exactly as it did.
func _trim_excess() -> void:
	var views: Array = []
	var freed := 0
	for node: Node in _paths():
		var path := node as PedestrianPath
		if path == null or path.live_count() <= path.target_count():
			continue
		if views.is_empty():
			views = _trim_views()
		var spare := path.live_count() - path.target_count()
		var hide := path.cull_range * TRIM_HIDE_SCALE
		for walker: Node in path.live_walkers():
			if spare <= 0:
				break
			if not is_instance_valid(walker) or walker.is_queued_for_deletion():
				continue
			var crew: Array[Node] = [walker]
			var group: Variant = walker.get("ped_group")
			if group is PedestrianGroup:
				crew = (group as PedestrianGroup).members.duplicate()
			if not _trimmable(crew, views, hide):
				continue
			for mate: Node in crew:
				if is_instance_valid(mate) and not mate.is_queued_for_deletion():
					mate.queue_free()
					freed += 1
					spare -= 1
			if freed >= TRIM_PER_TICK:
				return


## [position, flat forward] per player (forward ZERO when unknown).
func _trim_views() -> Array:
	var out: Array = []
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Node3D
		if p == null or not p.is_inside_tree():
			continue
		var ahead := -p.global_basis.z
		ahead.y = 0.0
		out.append([PlayerViews.cull_point(p), ahead.normalized() if ahead.length_squared() > 0.0001 else Vector3.ZERO])
	return out


## True when every body in [param crew] is idle and unseen: past
## [param hide] from every player, or behind each one within it (and not
## within [constant TRIM_NEAR]).
func _trimmable(crew: Array[Node], views: Array, hide: float) -> bool:
	for mate: Node in crew:
		var body := mate as Node3D
		if body == null or not body.is_inside_tree():
			continue
		if body.has_method("is_busy") and bool(body.call("is_busy")):
			return false
		if body.has_method("is_dead") and bool(body.call("is_dead")):
			return false
		for view: Array in views:
			var gap: Vector3 = body.global_position - (view[0] as Vector3)
			var dist := gap.length()
			if dist <= TRIM_NEAR:
				return false
			if dist > hide:
				continue
			var ahead: Vector3 = view[1]
			var flat := Vector3(gap.x, 0.0, gap.z)
			if ahead == Vector3.ZERO or flat.normalized().dot(ahead) >= TRIM_SIGHT_COS:
				return false
	return true


func _refresh_streaming() -> void:
	super._refresh_streaming()
	for point: Node in _group_points():
		if point.has_method("refresh_streaming"):
			point.call("refresh_streaming")
		elif point.has_method("wants_spawn"):
			point.call("wants_spawn", 1)


func _routed_count() -> int:
	var n := super._routed_count()
	for point: Node in _group_points():
		if point.has_method("live_count"):
			n += int(point.call("live_count"))
	return n


func _all_walkers() -> Array[Node]:
	var out := super._all_walkers()
	for point: Node in _group_points():
		if point.has_method("live_walkers"):
			out.append_array(point.call("live_walkers"))
	return out


func _tick_groups() -> void:
	var have := _routed_count() + _queued_count()
	# Sidewalks run first and can spend the whole tick budget. Keep one
	# hangout slot so a nearby path cannot starve a group point forever.
	var group_budget := maxi(spawn_budget - _spent, 1)
	var spent_groups := 0
	var cap := effective_cap()
	for point: Node in _rotated(_group_points()):
		var hangout := point as NpcGroupPoint
		if hangout == null or _is_queued(hangout):
			continue
		if not hangout.wants_spawn(1):
			continue
		if cap > 0 and have >= cap:
			continue
		var area := _area_of_source(hangout)
		var room := mini(hangout.open_slots(), group_budget - spent_groups)
		room = mini(room, area_room(area))
		if cap > 0:
			room = mini(room, cap - have)
		if room <= 0:
			continue
		# Built one per frame by the spawn queue (_step_source_job).
		_spawn_queue.append({"point": hangout, "left": room})
		have += room
		spent_groups += room
		_spent += room
		_area_add(area, room)


func _step_source_job(job: Dictionary) -> bool:
	var raw: Variant = job.get("point")
	if not is_instance_valid(raw) or not (raw as Node).is_inside_tree():
		return true
	var point := raw as NpcGroupPoint
	# The heist went off while this crew was queued.
	if point.heist_shut():
		return true
	var at := Vector3.INF
	# A wandering hangout's spawn spot is a navmesh pick (up to four path
	# queries, 1-2 ms each): asked on a worker thread, built a frame or two
	# later. Stationary groups stand on their slots.
	if not (point is NpcStationaryGroup) and NpcNav.async_queries and NpcNav.is_ready():
		var ask: NpcNav.PathJob = job.get("ask")
		if ask == null:
			job["ask"] = NpcNav.request_wander(point.global_position, point.wander_radius,
				point.global_position, 0.5)
			return false
		if not ask.is_done():
			return false
		job.erase("ask")
		at = point.ground_point_from(ask.path)
	var made := _fill_group(point, 1, at)
	job["left"] = int(job["left"]) - 1
	return made == 0 or int(job["left"]) <= 0


## [param spot]: where the first body stands (a pick already made), else
## each picks its own.
func _fill_group(point: NpcGroupPoint, count: int, spot: Vector3 = Vector3.INF) -> int:
	var spawned := 0
	var kind := point.crowd_kind()
	var stationary := point as NpcStationaryGroup
	var extra := point.spawn_extra()
	var faction := point.crowd_faction()
	if faction != &"":
		extra["faction"] = faction
	var shared_model := ""
	if kind == &"mafia":
		var uniform := GangCatalog.member_model(faction)
		shared_model = uniform if not uniform.is_empty() else _crew_model()
	for i in count:
		var at := spot if i == 0 else Vector3.INF
		if at == Vector3.INF and stationary == null:
			at = point.pick_ground_point()
		var payload := extra.duplicate()
		var slot: Dictionary = {}
		if stationary != null:
			slot = stationary.take_slot()
			at = slot["pos"]
			payload["stand"] = int(slot["pose"])
			payload["yaw"] = float(slot["yaw"])
			payload["cull"] = point.cull_range
			payload["group"] = String(point.get_path())
			payload["stand_index"] = int(slot["index"])
		var radius := 0.4 if stationary != null else point.wander_radius
		var npc := WorldRuntime.spawn_npc(kind, at, radius, "",
			shared_model, NodePath(), 0.0, payload)
		if npc == null:
			if stationary != null and not slot.is_empty():
				stationary.release_slot(int(slot["index"]))
			break
		if stationary == null and npc.has_method("bind_hangout"):
			npc.call("bind_hangout", point.global_position, point.wander_radius,
				point.cull_range, point.walk_speed, point)
		point.register_npc(npc)
		if stationary == null and npc.has_method("ped_resume_walk"):
			npc.call("ped_resume_walk")
		spawned += 1
	return spawned


func _create_walker(kind: StringName, at: Vector3, path: Node, offset: float,
		model_path: String = "") -> Node:
	var extra: Dictionary = {}
	if kind == &"mafia":
		var raw: Variant = path.get("gang_faction")
		if raw != null and StringName(raw) != &"":
			var faction := StringName(raw)
			extra["faction"] = faction
			var uniform := GangCatalog.member_model(faction)
			if not uniform.is_empty():
				model_path = uniform
	return WorldRuntime.spawn_npc(kind, at, 2.0, "", model_path, path.get_path(),
		offset, extra)


func _crew_model() -> String:
	return CharacterVisual.random_model_path()


func _bind_walker(npc: Node, path: Node, offset: float) -> void:
	if npc != null and npc.has_method("bind_route"):
		npc.call("bind_route", path, offset, float(path.get("cull_range")),
			float(path.get("walk_speed")), bool(path.get("loop_path")),
			bool(path.get("ping_pong")))
	if npc != null and npc.has_method("snap_to_route"):
		npc.call("snap_to_route")


## Every hangout. Built once a frame like [method _paths]; do not change it.
func _group_points() -> Array[Node]:
	if not is_inside_tree():
		return [] as Array[Node]
	var frame := Engine.get_process_frames()
	var tree := get_tree()
	if frame != _points_frame or tree.get_node_count_in_group(NpcGroupPoint.GROUP) != _points_cache.size():
		_points_frame = frame
		# A new array: a caller may still hold the last one.
		_points_cache = [] as Array[Node]
		for node: Node in tree.get_nodes_in_group(NpcGroupPoint.GROUP):
			_points_cache.append(node)
	return _points_cache
