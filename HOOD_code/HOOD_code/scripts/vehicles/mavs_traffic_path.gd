@tool
class_name MavsTrafficPath
extends MPathManager

## Hood wrapper around MAVS [MPathManager]. Draw the curve (street points),
## hook [member roads] or drop path ends near each other to branch. Enable
## [member two_lane] for a generated oncoming lane.

const GROUP := &"vehicle_path"
const ONCOMING_NAME := &"OncomingLane"
const PlayerViews := preload("res://scripts/core/player_views.gd")

const DEFAULT_SCENES: Array[String] = [
	"res://scenes/vehicles/hatchback.tscn",
	"res://scenes/vehicles/sedan.tscn",
	"res://scenes/vehicles/sedan2.tscn",
	"res://scenes/vehicles/basic_car.tscn",
	"res://scenes/vehicles/usps_van.tscn",
	"res://scenes/vehicles/base_van.tscn",
]
const POLICE_SCENE := "res://scenes/vehicles/police_sedan.tscn"
const LOOP_SEAM := 3.0

@export_range(0, 24, 1) var vehicle_count: int = 2
@export var vehicle_scenes: Array[PackedScene] = []
@export_range(8.0, 180.0, 1.0) var activate_range: float = 70.0
@export_range(12.0, 140.0, 1.0) var cull_range: float = 55.0
@export_range(8.0, 40.0, 0.5) var cruise_speed: float = 18.0
@export_range(0.4, 8.0, 0.1) var spawn_stagger: float = 2.0
@export_range(0.0, 1.0, 0.01) var police_chance: float = 0.12
@export_range(0, 8, 1) var police_cap: int = 2

@export_group("Lanes")
@export var two_lane: bool = false:
	set(value):
		two_lane = value
		if is_inside_tree():
			_sync_oncoming_lane()
@export_range(2.4, 24.0, 0.1) var lane_width: float = 3.4
@export var allow_uturn: bool = false

@export_group("Junctions")
## Also hop onto any other road whose start sits near this path's end.
@export_range(0.0, 24.0, 0.5) var auto_link_radius: float = 10.0
## Used only when this segment has no next road. Junctions still win.
enum EndAction { DESPAWN, WRAP_START, WAIT }
@export var end_action: EndAction = EndAction.WRAP_START

@export_group("Parking")
@export var parking_spots: Array[NodePath] = []
@export_range(0.0, 1.0, 0.05) var park_chance: float = 0.22
@export_range(4.0, 28.0, 0.5) var park_search_radius: float = 14.0

var _slots: Array[Node] = []
var _oncoming: MavsTrafficPath
var _lane_sig: String = ""
var _spawn_cool: float = 0.0


func _ready() -> void:
	add_to_group(GROUP)
	_resolve_roads()
	if Engine.is_editor_hint():
		if curve == null or curve.point_count < 2:
			_ensure_default_curve()
		set_process(two_lane and not _is_generated_lane())
	else:
		# _process only keeps the editor's oncoming lane in step.
		set_process(false)
		call_deferred("refresh_links")
	_sync_oncoming_lane()


func _process(_delta: float) -> void:
	if Engine.is_editor_hint() and two_lane and not _is_generated_lane():
		_sync_oncoming_lane()


func pick_road() -> void:
	refresh_links()
	var choices := outgoing()
	if choices.is_empty():
		selected_lane = self
		return
	selected_lane = choices.pick_random()


func outgoing() -> Array[MPathManager]:
	var out: Array[MPathManager] = []
	for item: Variant in roads:
		var road := item as MPathManager
		if road == null or road == self:
			continue
		if _oncoming != null and road == _oncoming and not allow_uturn:
			continue
		if not out.has(road):
			out.append(road)
	return out


func refresh_links() -> void:
	_resolve_roads()
	if auto_link_radius < 0.5 or _is_generated_lane():
		return
	for road: MavsTrafficPath in _discover_nearby():
		if not roads.has(road):
			roads.append(road)


func start_point() -> Vector3:
	return sample_offset(0.0)


func end_point() -> Vector3:
	return sample_offset(length())


## The curve ends where it starts, so cars roll on without a wrap teleport.
func is_closed_loop() -> bool:
	return length() > LOOP_SEAM * 4.0 and end_point().distance_to(start_point()) <= LOOP_SEAM


func roll_park() -> bool:
	return park_chance > 0.001 and randf() <= park_chance


func pick_free_park() -> Node3D:
	var spots := _park_list()
	spots.shuffle()
	for spot: Node3D in spots:
		if spot is MavsTrafficPark and (spot as MavsTrafficPark).is_free():
			return spot
		if spot is VehicleParkZone:
			return spot
	return null


func register_vehicle(car: Node) -> void:
	if car == null:
		return
	_slots.append(car)
	if not car.tree_exited.is_connected(_on_car_exited):
		car.tree_exited.connect(_on_car_exited.bind(car), CONNECT_ONE_SHOT)


func unregister_vehicle(car: Node) -> void:
	_slots.erase(car)


func live_count() -> int:
	_prune()
	return _slots.size()


func live_cars() -> Array[Node]:
	_prune()
	return _slots.duplicate()


func idle_cars() -> Array[Node]:
	_prune()
	var out: Array[Node] = []
	for car: Node in _slots:
		if car.has_method("is_traffic_busy") and car.call("is_traffic_busy"):
			continue
		out.append(car)
	return out


func length() -> float:
	if curve == null:
		return 0.0
	return curve.get_baked_length()


func pick_scene_path() -> String:
	if _roll_police():
		return POLICE_SCENE
	if not vehicle_scenes.is_empty():
		var packed := vehicle_scenes[randi() % vehicle_scenes.size()]
		if packed != null:
			return packed.resource_path
	return DEFAULT_SCENES[randi() % DEFAULT_SCENES.size()]


func _roll_police() -> bool:
	if police_chance < 0.001:
		return false
	# No new police traffic while a heist or mission runs (0.14.16), or a
	# flat raid (0.14.23).
	if PoliceChaseDirector.job_running() or PoliceChaseDirector.police_held():
		return false
	if police_cap > 0 and _ambient_police_count() >= police_cap:
		return false
	return randf() < police_chance


func _ambient_police_count() -> int:
	if not is_inside_tree():
		return 0
	var n := 0
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car == null or not car.has_siren() or not car.is_ambient_traffic():
			continue
		n += 1
	return n


func sample_offset(offset: float) -> Vector3:
	if curve == null or curve.point_count < 2:
		return global_position
	var span := length()
	if span < 0.05:
		return to_global(curve.get_point_position(0))
	return to_global(curve.sample_baked(clampf(offset, 0.0, span)))


func tangent_at(offset: float) -> Vector3:
	var span := length()
	var a := sample_offset(offset)
	var b := sample_offset(minf(offset + 2.4, span))
	var delta := b - a
	delta.y = 0.0
	if delta.length_squared() < 0.01 and offset > 0.5:
		b = sample_offset(maxf(offset - 2.4, 0.0))
		delta = a - b
		delta.y = 0.0
	if delta.length_squared() < 0.01:
		return Vector3.ZERO
	return delta.normalized()


func sample_yaw(offset: float) -> float:
	var delta := tangent_at(offset)
	if delta.length_squared() < 0.01:
		return global_rotation.y
	return atan2(delta.x, delta.z)


func distance_to(world_point: Vector3) -> float:
	if curve == null or curve.point_count < 1:
		return global_position.distance_to(world_point)
	var closest := curve.get_closest_point(to_local(world_point))
	return to_global(closest).distance_to(world_point)


func nearest_player_distance() -> float:
	var best := INF
	if not is_inside_tree():
		return best
	for at: Vector3 in PlayerViews.points(get_tree()):
		best = minf(best, distance_to(at))
	return best


func has_players_in_range(radius: float) -> bool:
	return nearest_player_distance() <= radius


func wants_spawn() -> bool:
	_prune()
	if not active or _spawn_cool > 0.0:
		return false
	var reach := activate_range
	if _slots.size() > 0:
		reach += 16.0
	if not has_players_in_range(reach):
		return false
	return _slots.size() < vehicle_count and length() >= 2.0


func tick_spawn_cool(delta: float) -> void:
	if _spawn_cool > 0.0:
		_spawn_cool = maxf(_spawn_cool - delta, 0.0)


func notify_spawned() -> void:
	_spawn_cool = spawn_stagger * randf_range(0.85, 1.3)


func is_clear_at(at: Vector3, radius: float, ignore: Node = null) -> bool:
	if not is_inside_tree():
		return true
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		if node == ignore or not is_instance_valid(node):
			continue
		var other := node as Node3D
		if other == null:
			continue
		var delta := other.global_position - at
		delta.y = 0.0
		if delta.length() < radius:
			return false
	return true


func start_is_clear(ignore: Node = null) -> bool:
	return is_clear_at(start_point(), 7.5, ignore)


func next_offset() -> float:
	var span := length()
	if span < 0.05:
		return -1.0
	var inset := minf(2.4, span * 0.08)
	if _offset_free(inset, 8.0) and is_clear_at(sample_offset(inset), 7.5):
		return inset
	for extra: float in [8.0, 16.0, 24.0, 32.0]:
		var off := clampf(inset + extra, 0.0, span * 0.55)
		if _offset_free(off, 7.0) and is_clear_at(sample_offset(off), 7.5):
			return off
	return -1.0


func _resolve_roads() -> void:
	if roads.is_empty():
		return
	var resolved: Array[MPathManager] = []
	for item: Variant in roads:
		if item is MPathManager:
			resolved.append(item)
		elif item is NodePath:
			var node := get_node_or_null(item)
			if node is MPathManager:
				resolved.append(node)
	roads = resolved


func _discover_nearby() -> Array[MavsTrafficPath]:
	var found: Array[MavsTrafficPath] = []
	if not is_inside_tree() or auto_link_radius < 0.5:
		return found
	var from := end_point()
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		var other := node as MavsTrafficPath
		if other == null or other == self or other == _oncoming:
			continue
		if other._is_generated_lane() and other.get_parent() == self:
			continue
		if from.distance_to(other.start_point()) <= auto_link_radius:
			found.append(other)
	return found


func _park_list() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for path: NodePath in parking_spots:
		var node := get_node_or_null(path) as Node3D
		if node != null:
			out.append(node)
	var tip := end_point()
	if is_inside_tree():
		for node: Node in get_tree().get_nodes_in_group(MavsTrafficPark.GROUP):
			var park := node as Node3D
			if park != null and tip.distance_to(park.global_position) <= park_search_radius:
				if not out.has(park):
					out.append(park)
	return out


func _offset_free(offset: float, along: float) -> bool:
	_prune()
	for car: Node in _slots:
		var other := 0.0
		if car.has_method("traffic_route_offset"):
			other = float(car.call("traffic_route_offset"))
		elif "global_position" in car and curve != null:
			other = curve.get_closest_offset(to_local((car as Node3D).global_position))
		if absf(other - offset) < along:
			return false
	return true


func _on_car_exited(car: Node) -> void:
	_slots.erase(car)
	_prune()


func _prune() -> void:
	var living: Array[Node] = []
	for car: Node in _slots:
		if is_instance_valid(car) and not car.is_queued_for_deletion():
			if car.get("traffic_claimed") == true:
				continue
			if car.get("_settled_park") == true:
				continue
			living.append(car)
	_slots = living


func _is_generated_lane() -> bool:
	return has_meta(&"generated_oncoming")


func _sync_oncoming_lane() -> void:
	if _is_generated_lane():
		return
	if not two_lane:
		if _oncoming != null and is_instance_valid(_oncoming):
			_oncoming.queue_free()
		_oncoming = null
		_lane_sig = ""
		return
	if curve == null or curve.point_count < 2:
		return
	var sig := "%d:%.2f:%.2f:%.1f:%.1f:%.1f" % [
		curve.point_count, length(), lane_width,
		global_position.x, global_position.y, global_position.z]
	var lane := get_node_or_null(NodePath(String(ONCOMING_NAME))) as MavsTrafficPath
	if lane != null and sig == _lane_sig:
		_oncoming = lane
		return
	_lane_sig = sig
	if lane == null:
		lane = MavsTrafficPath.new()
		lane.name = String(ONCOMING_NAME)
		lane.set_meta(&"generated_oncoming", true)
		add_child(lane)
		if Engine.is_editor_hint():
			lane.owner = owner if owner != null else self
	_oncoming = lane
	lane.two_lane = false
	lane.vehicle_count = maxi(1, vehicle_count)
	lane.cruise_speed = cruise_speed
	lane.activate_range = activate_range
	lane.cull_range = cull_range
	lane.auto_link_radius = auto_link_radius
	lane.park_chance = park_chance
	lane.park_search_radius = park_search_radius
	lane.spawn_stagger = spawn_stagger
	lane.police_chance = police_chance
	lane.police_cap = police_cap
	lane.end_action = end_action
	lane.debug_custom_color = Color(0.92, 0.48, 0.18, 1)
	lane.curve = _build_oncoming_curve()
	lane.set_meta(&"generated_oncoming", true)


func _build_oncoming_curve() -> Curve3D:
	var src := curve
	var out := Curve3D.new()
	if src == null:
		return out
	var count := src.point_count
	for i in range(count - 1, -1, -1):
		var pos := src.get_point_position(i)
		var prev := src.get_point_position(maxi(i - 1, 0))
		var nxt := src.get_point_position(mini(i + 1, count - 1))
		var tangent := nxt - prev
		if tangent.length_squared() < 0.0001:
			tangent = Vector3(0.0, 0.0, -1.0)
		tangent.y = 0.0
		if tangent.length_squared() < 0.0001:
			tangent = Vector3(0.0, 0.0, -1.0)
		var side := Vector3.UP.cross(tangent.normalized())
		if side.length_squared() < 0.0001:
			side = Vector3.RIGHT
		out.add_point(pos + side.normalized() * lane_width)
	return out


func _ensure_default_curve() -> void:
	if curve == null:
		curve = Curve3D.new()
	if curve.point_count >= 2:
		return
	curve.clear_points()
	curve.add_point(Vector3(0.0, 0.0, 0.0))
	curve.add_point(Vector3(0.0, 0.0, -16.0))
	curve.add_point(Vector3(0.0, 0.0, -32.0))
