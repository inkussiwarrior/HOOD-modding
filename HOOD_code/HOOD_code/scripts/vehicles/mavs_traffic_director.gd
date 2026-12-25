extends Node

## Server-only traffic director. Spawns our MAVS-wired cars onto [MavsTrafficPath]
## roads and attaches a MAVS [MTrafficTarget] so they follow the addon paths.
##
## Players far apart are separate areas: each gets a fair share of the cap and
## may spawn in the same tick, so a client across the map still gets traffic.

const PlayerViews := preload("res://scripts/core/player_views.gd")

@export var enabled: bool = true
@export var tick_interval: float = 0.4
@export_range(0.4, 8.0, 0.1) var spawn_delay: float = 2.2
@export_range(0, 24, 1) var hard_cap: int = 8
## Most idle cars freed per road per tick once the player has left it.
@export_range(1, 12, 1) var despawn_budget: int = 2
@export_group("Split Players")
## Players farther apart than this count as separate traffic areas.
@export_range(30.0, 400.0, 1.0) var area_radius: float = 110.0
## Extra cars allowed for each additional separate player area.
@export_range(0, 24, 1) var extra_cap_per_area: int = 5

var _elapsed: float = 0.0
var _spawn_cool: float = 0.0
var _rotate: int = 0


func _ready() -> void:
	set_process(not Engine.is_editor_hint())
	_elapsed = tick_interval
	_spawn_cool = 0.4


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or not enabled:
		return
	if WorldRuntime.current == null or not Net.is_server():
		return
	if _spawn_cool > 0.0:
		_spawn_cool = maxf(_spawn_cool - delta, 0.0)
	_elapsed += delta
	if _elapsed < tick_interval:
		return
	_elapsed = 0.0
	_tick()


func _tick() -> void:
	var areas := PlayerViews.clusters(get_tree(), area_radius)
	var area_count := maxi(areas.size(), 1)
	var cap := hard_cap + extra_cap_per_area * (area_count - 1) if hard_cap > 0 else 0
	var per_area := ceili(float(cap) / float(area_count)) if cap > 0 else 0
	var area_have := PackedInt32Array()
	area_have.resize(areas.size())
	area_have.fill(0)
	var have := 0
	var roads: Array[MavsTrafficPath] = []
	for path: Node in _paths():
		var road := path as MavsTrafficPath
		if road == null:
			continue
		# Car-free Graph lines (police chase planner) never spawn; skip their
		# range checks unless a car got bound to one (a car leaving a park).
		if road.vehicle_count <= 0 and road.live_count() == 0:
			continue
		roads.append(road)
		for car: Node in road.live_cars():
			have += 1
			var body := car as Node3D
			if body != null and areas.size() > 1:
				var i := PlayerViews.cluster_of(areas, body.global_position)
				if i >= 0:
					area_have[i] += 1
	_rotate += 1
	if roads.size() > 1:
		var start := _rotate % roads.size()
		roads = roads.slice(start) + roads.slice(0, start)
	var spawned_in: Dictionary = {}
	var spawned_any := false
	for road: MavsTrafficPath in roads:
		road.tick_spawn_cool(tick_interval)
		if not road.has_players_in_range(road.cull_range + 8.0):
			_despawn_idle(road)
			continue
		if _spawn_cool > 0.0:
			continue
		if cap > 0 and have >= cap:
			continue
		if not road.wants_spawn():
			continue
		var area := _area_of_road(road, areas)
		if spawned_in.has(area):
			continue
		if areas.size() > 1 and area >= 0 and per_area > 0 and area_have[area] >= per_area:
			continue
		if _spawn_on(road):
			have += 1
			spawned_in[area] = true
			spawned_any = true
			if area >= 0 and area < area_have.size():
				area_have[area] += 1
	if spawned_any:
		_spawn_cool = spawn_delay * randf_range(0.8, 1.25)


func _area_of_road(road: MavsTrafficPath, areas: PackedVector3Array) -> int:
	if areas.size() < 2:
		return 0
	var best := -1
	var best_d := INF
	for i in areas.size():
		var d := road.distance_to(areas[i])
		if d < best_d:
			best_d = d
			best = i
	return best


func _spawn_on(road: MavsTrafficPath) -> bool:
	var offset := road.next_offset()
	if offset < 0.0:
		return false
	var at := road.sample_offset(offset)
	if not road.is_clear_at(at, 7.5):
		return false
	var yaw := road.sample_yaw(offset)
	var scene_path := road.pick_scene_path()
	var car := WorldRuntime.spawn_traffic(scene_path, at, yaw, road.get_path(), offset, 1.0)
	if car == null:
		return false
	if car is Vehicle:
		(car as Vehicle).call_deferred("staff_patrol_cruiser")
	road.register_vehicle(car)
	road.notify_spawned()
	return true


func _despawn_idle(road: MavsTrafficPath) -> void:
	var freed := 0
	for car: Node in road.idle_cars():
		if freed >= despawn_budget:
			break
		if is_instance_valid(car):
			car.queue_free()
			freed += 1


func _paths() -> Array[Node]:
	var out: Array[Node] = []
	if not is_inside_tree():
		return out
	for node: Node in get_tree().get_nodes_in_group(&"vehicle_path"):
		out.append(node)
	return out
