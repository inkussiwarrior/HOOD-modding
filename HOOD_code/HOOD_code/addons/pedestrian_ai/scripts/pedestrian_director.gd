class_name PedestrianDirector
extends Node

## Server tick: fill nearby [PedestrianPath] routes, start talk meetups,
## and expose a WANTED chase hook for later.

@export var enabled: bool = true
@export var tick_interval: float = 0.45
@export_range(0, 80, 1) var hard_cap: int = 36
## Most walkers built in one tick. Each one is a scene instance plus rig and
## animation setup, so a whole route arriving in one frame is a visible hitch.
## A group wave larger than this still spawns when it is the first of the tick.
@export_range(1, 12, 1) var spawn_budget: int = 2
@export_group("Split Players")
## Players farther apart than this are separate areas. Each area gets its own
## share of [member hard_cap], so one busy block cannot take every slot.
@export_range(20.0, 300.0, 1.0) var area_radius: float = 70.0
## Extra walkers allowed for each additional separate player area.
@export_range(0, 60, 1) var extra_cap_per_area: int = 14
@export_group("")
@export_range(0.0, 1.0, 0.01) var talk_chance: float = 0.055
@export_range(0.0, 1.0, 0.01) var crew_talk_chance: float = 0.04
@export var talk_range: float = 6.5
@export var talk_seconds: Vector2 = Vector2(8.0, 14.0)

var _elapsed: float = 0.0
var _talk_elapsed: float = 0.0
## Walkers built during the current tick (shared with subclasses).
var _spent: int = 0
## Round-robin start so the first route in the tree never starves the rest.
var _rotate: int = 0
## Player areas for this tick: centroid and live walkers in each.
var _areas: PackedVector3Array = PackedVector3Array()
var _area_have: PackedInt32Array = PackedInt32Array()
## Walkers the tick decided on, built at most one per frame
## ([method _step_spawn_queue]): each is a scene instance plus rig and
## animation tree (~2 ms), and a tick used to build three or four at once.
## Rows: {"path", "wave", ...} for a route wave, or {"point", "left"} for a
## subclass source (see [method _step_source_job]).
var _spawn_queue: Array[Dictionary] = []
var _paths_cache: Array[Node] = []
var _paths_frame := -1
## The authored [member hard_cap], [member extra_cap_per_area] and
## [member spawn_budget] (density 1), kept the first time
## [method set_density] runs.
var _base_caps := PackedInt32Array()
## Current crowd multiplier ([method set_density]).
var density_scale: int = 1


func _ready() -> void:
	set_process(not Engine.is_editor_hint())
	_elapsed = tick_interval


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or not _can_direct():
		return
	# Queued walkers still arrive while ticks are paused (tests fill by hand).
	_step_spawn_queue()
	if not enabled:
		return
	_elapsed += delta
	_talk_elapsed += delta
	if _elapsed >= tick_interval:
		_elapsed = 0.0
		_tick()
	if _talk_elapsed >= 1.4:
		_talk_elapsed = 0.0
		_tick_talks()
		_tick_crew_huddles()


func target_population() -> int:
	var total := 0
	for path: Node in _paths():
		total += int(path.call("target_count")) if path.has_method("target_count") \
			else int(path.get("npc_count"))
	return total


## Crowd multiplier: every route holds [member PedestrianPath.npc_count] times
## [param scale] walkers, and [member hard_cap], [member extra_cap_per_area]
## and [member spawn_budget] scale with it (the street fills just as fast).
## A drop thins out over the next ticks (the game's director frees unseen
## walkers); a rise fills the routes like any spawn.
func set_density(scale: int) -> void:
	scale = maxi(scale, 1)
	if _base_caps.is_empty():
		_base_caps = PackedInt32Array([hard_cap, extra_cap_per_area, spawn_budget])
	density_scale = scale
	PedestrianPath.count_scale = scale
	hard_cap = _base_caps[0] * scale
	extra_cap_per_area = _base_caps[1] * scale
	spawn_budget = _base_caps[2] * scale


func raise_wanted_chase(target: Node3D, radius: float = 42.0, life: float = 28.0) -> PedestrianEvent:
	if target == null or not is_inside_tree():
		return null
	var ev := PedestrianEvent.new()
	ev.event_type = PedestrianEvent.EventType.CHASE
	ev.event_radius = radius
	ev.event_lifetime = life
	ev.event_owner = target
	_event_host().add_child(ev)
	ev.global_position = target.global_position
	for path: Node in _paths():
		if not path.has_method("live_walkers"):
			continue
		for walker: Node in path.call("live_walkers"):
			if walker != null and walker.has_method("join_chase"):
				walker.call("join_chase", target)
	return ev


func _can_direct() -> bool:
	return true


func _tick() -> void:
	# Despawn far routes first. If we skip this while at the cap, plaza
	# walkers stay reserved forever and downtown never gets a slot.
	_refresh_streaming()
	_spent = 0
	_rotate += 1
	_refresh_areas()
	var have := _routed_count() + _queued_count()
	var cap := effective_cap()
	for path: Node in _rotated(_paths()):
		if cap > 0 and have >= cap:
			break
		if _spent >= spawn_budget:
			break
		if _is_queued(path):
			continue
		# Most routes have nobody near: say no before building a wave.
		if path.has_method("wants_spawn") and not path.wants_spawn(1):
			continue
		var preview := {}
		if path.has_method("pick_wave"):
			preview = path.call("pick_wave")
		var wave_size := int(preview.get("size", 1))
		if not path.has_method("wants_spawn") or not path.wants_spawn(wave_size):
			if wave_size <= 1 or not path.wants_spawn(1):
				continue
			preview = PedestrianCatalog.make_wave(&"crowd",
				StringName(path.get("archetype")))
			wave_size = 1
		if cap > 0 and have + wave_size > cap:
			continue
		var area := _area_of_source(path)
		if area_room(area) < wave_size:
			continue
		# Waves stay whole (a trio must arrive together) but only the first
		# wave of a tick may exceed the budget.
		if _spent > 0 and _spent + wave_size > spawn_budget:
			continue
		var spawned := _queue_wave(path, preview)
		have += spawned
		_spent += spawned
		_area_add(area, spawned)


## Splits players into areas and counts live walkers per area. Players who
## stand together share one area and the plain [member hard_cap].
func _refresh_areas() -> void:
	_areas = PackedVector3Array()
	var r2 := area_radius * area_radius
	var weights := PackedInt32Array()
	if is_inside_tree():
		for at: Vector3 in _presence_points():
			var joined := false
			for i in _areas.size():
				var c := _areas[i]
				if Vector2(c.x - at.x, c.z - at.z).length_squared() <= r2:
					var n := weights[i]
					_areas[i] = (c * float(n) + at) / float(n + 1)
					weights[i] = n + 1
					joined = true
					break
			if not joined:
				_areas.append(at)
				weights.append(1)
	_area_have = PackedInt32Array()
	_area_have.resize(_areas.size())
	_area_have.fill(0)
	if _areas.size() < 2:
		return
	for walker: Node in _all_walkers():
		var body := walker as Node3D
		if body != null and body.is_inside_tree():
			_area_add(_area_of_point(body.global_position), 1)


## Where the players count from for the areas. A game can override it (the
## game's director uses its shared cull points, which a cinematic can move).
func _presence_points() -> PackedVector3Array:
	var out := PackedVector3Array()
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Node3D
		if p == null or not p.is_inside_tree():
			continue
		out.append(p.call("view_position") if p.has_method("view_position") else p.global_position)
	return out


## Every walker the director owns. Subclasses add their own sources.
func _all_walkers() -> Array[Node]:
	var out: Array[Node] = []
	for path: Node in _paths():
		if path.has_method("live_walkers"):
			out.append_array(path.call("live_walkers"))
	return out


## [member hard_cap] plus [member extra_cap_per_area] for each extra area.
## 0 means unlimited.
func effective_cap() -> int:
	if hard_cap <= 0:
		return 0
	return hard_cap + extra_cap_per_area * maxi(_areas.size() - 1, 0)


## Free slots left for [param area] this tick. Unlimited with one area.
func area_room(area: int) -> int:
	var cap := effective_cap()
	if cap <= 0 or area < 0 or _areas.size() < 2 or area >= _area_have.size():
		return 1 << 20
	return ceili(float(cap) / float(_areas.size())) - _area_have[area]


func _area_add(area: int, amount: int) -> void:
	if area >= 0 and area < _area_have.size():
		_area_have[area] += amount


func _area_of_point(at: Vector3) -> int:
	var best := -1
	var best_d := INF
	for i in _areas.size():
		var c := _areas[i]
		var d := Vector2(c.x - at.x, c.z - at.z).length_squared()
		if d < best_d:
			best_d = d
			best = i
	return best


## Area closest to a route (by its nearest curve point) or a spawn point.
func _area_of_source(source: Node) -> int:
	if _areas.size() < 2:
		return 0 if _areas.size() == 1 else -1
	if not source.has_method("distance_to"):
		var spot := source as Node3D
		return _area_of_point(spot.global_position) if spot != null else -1
	var best := -1
	var best_d := INF
	for i in _areas.size():
		var d := float(source.call("distance_to", _areas[i]))
		if d < best_d:
			best_d = d
			best = i
	return best


func _rotated(nodes: Array[Node]) -> Array[Node]:
	if nodes.size() < 2:
		return nodes
	var start := _rotate % nodes.size()
	return nodes.slice(start) + nodes.slice(0, start)


func _refresh_streaming() -> void:
	for path: Node in _paths():
		if path.has_method("refresh_streaming"):
			path.call("refresh_streaming")
		elif path.has_method("wants_spawn"):
			path.call("wants_spawn", 1)


func _spawn_wave(path: Node, wave: Dictionary) -> int:
	var size := int(wave.get("size", 1))
	var kind := StringName(wave.get("archetype", path.get("archetype")))
	var role := int(wave.get("role", PedestrianCatalog.Role.SOLO))
	var shared_model := ""
	if role == PedestrianCatalog.Role.GROUP:
		shared_model = _crew_model()
	var base := float(path.call("next_offset")) if path.has_method("next_offset") else 0.0
	var walkers: Array[Node] = []
	for i in size:
		var offset := base + float(i) * 0.95
		var at: Vector3 = path.call("sample_offset", offset) if path.has_method("sample_offset") \
			else path.global_position
		var npc := _create_walker(kind, at, path, offset, shared_model)
		if npc == null:
			break
		if path.has_method("register_npc"):
			path.call("register_npc", npc)
		_bind_walker(npc, path, offset)
		walkers.append(npc)
	if walkers.size() >= 2:
		_form_group(StringName(wave.get("id", &"crowd")), int(wave.get("role", 0)), walkers, path)
	elif walkers.size() == 1:
		_start_wander(walkers[0])
	return walkers.size()


## Queues [param wave] on [param path]; returns how many walkers it will bring.
func _queue_wave(path: Node, wave: Dictionary) -> int:
	var size := int(wave.get("size", 1))
	var role := int(wave.get("role", PedestrianCatalog.Role.SOLO))
	_spawn_queue.append({
		"path": path,
		"wave": wave,
		"size": size,
		"kind": StringName(wave.get("archetype", path.get("archetype"))),
		"model": _crew_model() if role == PedestrianCatalog.Role.GROUP else "",
		"base": float(path.call("next_offset")) if path.has_method("next_offset") else 0.0,
		"walkers": [],
	})
	return size


func _queued_count() -> int:
	var n := 0
	for job: Dictionary in _spawn_queue:
		n += int(job["size"]) - (job["walkers"] as Array).size() if job.has("path") \
			else int(job.get("left", 0))
	return n


func _is_queued(source: Node) -> bool:
	for job: Dictionary in _spawn_queue:
		if job.get("path") == source or job.get("point") == source:
			return true
	return false


## Builds the next queued walker (one per frame). A wave forms its group or
## starts wandering once its last member is in.
func _step_spawn_queue() -> void:
	while not _spawn_queue.is_empty():
		var job: Dictionary = _spawn_queue[0]
		if not job.has("path"):
			if _step_source_job(job):
				_spawn_queue.pop_front()
			return
		var path: Node = job["path"]
		if not is_instance_valid(path) or not path.is_inside_tree():
			_spawn_queue.pop_front()
			continue
		var walkers: Array = job["walkers"]
		var i := walkers.size()
		var offset := float(job["base"]) + float(i) * 0.95
		var at: Vector3 = path.call("sample_offset", offset) if path.has_method("sample_offset") \
			else (path as Node3D).global_position
		var npc := _create_walker(job["kind"], at, path, offset, String(job["model"]))
		if npc != null:
			if path.has_method("register_npc"):
				path.call("register_npc", npc)
			_bind_walker(npc, path, offset)
			walkers.append(npc)
		if npc != null and walkers.size() < int(job["size"]):
			return
		_spawn_queue.pop_front()
		_finish_wave(path, job["wave"], walkers)
		return


func _finish_wave(path: Node, wave: Dictionary, walkers: Array) -> void:
	var live: Array[Node] = []
	for walker: Variant in walkers:
		if is_instance_valid(walker):
			live.append(walker)
	if live.size() >= 2:
		_form_group(StringName(wave.get("id", &"crowd")), int(wave.get("role", 0)), live, path)
	elif live.size() == 1:
		_start_wander(live[0])


## Subclass queue rows without a "path" (hangouts). Build one walker; return
## true when the row is done.
func _step_source_job(_job: Dictionary) -> bool:
	return true


func _create_walker(_kind: StringName, _at: Vector3, _path: Node, _offset: float,
		_model_path: String = "") -> Node:
	return null


func _crew_model() -> String:
	return ""


func _bind_walker(_npc: Node, _path: Node, _offset: float) -> void:
	pass


func _form_group(group_id: StringName, role: int, walkers: Array[Node], path: Node) -> void:
	var group := PedestrianGroup.new()
	group.setup(group_id, role, walkers, path)
	for walker: Node in walkers:
		if walker.has_method("ped_join_group"):
			walker.call("ped_join_group", group)


func _start_wander(npc: Node) -> void:
	if npc != null and npc.has_method("ped_resume_walk"):
		npc.call("ped_resume_walk")


func _tick_talks() -> void:
	if talk_chance <= 0.0:
		return
	var candidates: Array[Node] = []
	for path: Node in _paths():
		if not path.has_method("live_walkers"):
			continue
		for walker: Node in path.call("live_walkers"):
			if walker != null and walker.has_method("ped_can_socialize") \
					and bool(walker.call("ped_can_socialize")):
				candidates.append(walker)
	candidates.shuffle()
	for i in candidates.size():
		var a := candidates[i] as Node3D
		if a == null or not bool(a.call("ped_can_socialize")):
			continue
		for j in range(i + 1, candidates.size()):
			var b := candidates[j] as Node3D
			if b == null or not bool(b.call("ped_can_socialize")):
				continue
			if a.global_position.distance_to(b.global_position) > talk_range:
				continue
			if randf() > talk_chance:
				continue
			_start_talk(a, b)
			return


func _start_talk(a: Node3D, b: Node3D) -> void:
	var ev := PedestrianEvent.new()
	ev.event_type = PedestrianEvent.EventType.TALK
	ev.event_lifetime = randf_range(talk_seconds.x, talk_seconds.y)
	ev.event_max_slots = 2
	ev.inner_radius = 0.85
	_event_host().add_child(ev)
	var mid := (a.global_position + b.global_position) * 0.5
	mid.y = a.global_position.y
	ev.global_position = mid
	_assign_event(a, ev)
	_assign_event(b, ev)
	if a.has_method("say_line") and a.has_method("get"):
		var kind := StringName(a.get("archetype"))
		a.call("say_line", DialogueBank.random_line(kind, "ambient"))


func _tick_crew_huddles() -> void:
	if crew_talk_chance <= 0.0:
		return
	var seen: Dictionary = {}
	for path: Node in _paths():
		if not path.has_method("live_walkers"):
			continue
		for walker: Node in path.call("live_walkers"):
			var group: PedestrianGroup = walker.get("ped_group") as PedestrianGroup \
				if walker != null else null
			if group == null or seen.has(group):
				continue
			seen[group] = true
			if not group.can_huddle():
				continue
			if randf() > crew_talk_chance:
				continue
			group.begin_huddle(randf_range(talk_seconds.x, talk_seconds.y))
			return


func _assign_event(actor: Node, event: PedestrianEvent) -> void:
	if actor.has_method("ped_join_event"):
		actor.call("ped_join_event", event)


## Every route. Built once a frame (a tick asks several times); callers
## must not change the array.
func _paths() -> Array[Node]:
	if not is_inside_tree():
		return [] as Array[Node]
	var frame := Engine.get_process_frames()
	var tree := get_tree()
	if frame != _paths_frame or tree.get_node_count_in_group(PedestrianPath.GROUP) != _paths_cache.size():
		_paths_frame = frame
		# A new array: a caller may still hold the last one.
		_paths_cache = [] as Array[Node]
		for node: Node in tree.get_nodes_in_group(PedestrianPath.GROUP):
			_paths_cache.append(node)
	return _paths_cache


func _event_host() -> Node:
	if WorldRuntime.current != null:
		return WorldRuntime.current
	return self


func _routed_count() -> int:
	var n := 0
	for path: Node in _paths():
		if path.has_method("live_count"):
			n += int(path.call("live_count"))
	return n
