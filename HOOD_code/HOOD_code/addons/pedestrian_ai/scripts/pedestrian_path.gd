@tool
class_name PedestrianPath
extends Path3D

## Sidewalk spline. The director fills it when a player is close.
##
## [member spawn_group] picks the wave type:
## - `crowd` — solo walkers using [member archetype]
## - `mafia` — 3–4 crew walking together
## - `patrol` — two cops walking together
##
## On a crowd path, [member mafia_chance] / [member patrol_chance] can
## mix those waves in.

const GROUP := &"npc_path"

## Every route holds [member npc_count] times this many walkers
## ([method target_count]). The game's density setting sets it (1 = as authored).
static var count_scale: int = 1
## Game hook: while true no route spawns a patrol wave ([member patrol_chance]
## mixes none in, a `patrol` route sends a plain walker); the game sets it
## while a heist or mission runs.
static var hold_patrols: bool = false

@export_range(0, 24, 1) var npc_count: int = 2
@export var archetype: StringName = &"wanderer"
@export var spawn_group: StringName = &"crowd"
@export_range(0.0, 1.0, 0.01) var mafia_chance: float = 0.0
@export_range(0.0, 1.0, 0.01) var patrol_chance: float = 0.0
@export_range(8.0, 120.0, 1.0) var activate_range: float = 42.0
@export_range(8.0, 80.0, 1.0) var cull_range: float = 28.0
@export var loop_path: bool = true
@export var ping_pong: bool = false
@export_range(0.4, 3.0, 0.05) var walk_speed: float = 1.35
@export_range(0.4, 5.0, 0.1) var path_width: float = 2.6
## Most idle walkers freed per director tick once every player has left, so
## a full route drains over a few ticks instead of one frame.
@export_range(1, 24, 1) var despawn_per_tick: int = 4

var _slots: Array[Node] = []
var _spawn_cursor: int = 0
var _free_frame: int = -1
var _freed_this_frame: int = 0
## World box around the baked curve ([method _world_bounds]) and the transform
## it was built for. A player outside it grown by a radius is out of range
## without the baked-point scan of [method distance_to].
var _bounds := AABB()
var _bounds_xform := Transform3D()
var _bounds_curve: Curve3D


func _ready() -> void:
	add_to_group(GROUP)
	if Engine.is_editor_hint():
		set_process(false)
		if curve == null or curve.point_count < 2:
			_ensure_default_curve()


func length() -> float:
	if curve == null:
		return 0.0
	return curve.get_baked_length()


func sample_offset(offset: float) -> Vector3:
	if curve == null or curve.point_count < 2:
		return global_position
	var span := length()
	if span < 0.05:
		return to_global(curve.get_point_position(0))
	var t := fposmod(offset, span) if loop_path else clampf(offset, 0.0, span)
	return to_global(curve.sample_baked(t))


func distance_to(world_point: Vector3) -> float:
	if curve == null or curve.point_count < 1:
		return global_position.distance_to(world_point)
	var closest := curve.get_closest_point(to_local(world_point))
	return to_global(closest).distance_to(world_point)


func nearest_player_distance() -> float:
	var best := INF
	if not is_inside_tree():
		return best
	for at: Vector3 in _presence_points():
		best = minf(best, distance_to(at))
	return best


func _player_presence(player: Node) -> Vector3:
	if player != null and player.has_method("view_position"):
		return player.call("view_position")
	if player is Node3D:
		return (player as Node3D).global_position
	return Vector3.INF


## Where the players count from for streaming. A game can override it (the
## game's routes use their shared cull points, which a cinematic can move).
func _presence_points() -> PackedVector3Array:
	var out := PackedVector3Array()
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var at := _player_presence(node)
		if at != Vector3.INF:
			out.append(at)
	return out


## Same answer as [code]nearest_player_distance() <= radius[/code]. The
## director asks every route a few times per tick; a player clear of the
## route's box (grown by [param radius]) skips the curve scan.
func has_players_in_range(radius: float) -> bool:
	if not is_inside_tree():
		return false
	var box := _world_bounds()
	for at: Vector3 in _presence_points():
		if box.has_volume() and not box.grow(radius).has_point(at):
			continue
		if distance_to(at) <= radius:
			return true
	return false


## The baked curve's world box, rebuilt when the route moves or its curve
## changes (routes are static in play). Empty without a curve.
func _world_bounds() -> AABB:
	if curve == null or curve.point_count < 1:
		return AABB()
	if _bounds_curve == curve and _bounds_xform == global_transform and _bounds.has_volume():
		return _bounds
	var points := curve.get_baked_points()
	if points.is_empty():
		return AABB()
	var xf := global_transform
	var box := AABB(xf * points[0], Vector3.ZERO)
	for p: Vector3 in points:
		box = box.expand(xf * p)
	# A flat route still needs a volume for has_point.
	_bounds = box.grow(0.5)
	_bounds_xform = xf
	_bounds_curve = curve
	return _bounds


## Drop idle walkers when every player has left. The director calls this on
## every route before it looks at the population cap, otherwise a full plaza
## would block downtown from ever spawning.
func refresh_streaming() -> void:
	# An empty route (most of the map, most of the time) has nothing to drop:
	# skip the range test the director would pay on every route every tick.
	if _slots.is_empty():
		return
	_prune()
	var reach := activate_range
	if _slots.size() > 0:
		reach += 10.0
	if not has_players_in_range(reach):
		_despawn_idle()


func wants_spawn(wave_size: int = 1) -> bool:
	refresh_streaming()
	if not has_players_in_range(activate_range):
		return false
	return _slots.size() + maxi(wave_size, 1) <= target_count() and length() >= 0.5


## Walkers this route holds: [member npc_count] times [member count_scale].
func target_count() -> int:
	return npc_count * maxi(count_scale, 1)


func next_offset() -> float:
	var span := length()
	if span < 0.05:
		return 0.0
	var slots := maxi(target_count(), 1)
	_spawn_cursor = (_spawn_cursor + 1) % slots
	return (float(_spawn_cursor) + 0.37) / float(slots) * span


func pick_wave() -> Dictionary:
	if spawn_group != &"crowd" and PedestrianCatalog.has_group(spawn_group):
		if hold_patrols and spawn_group == &"patrol":
			return PedestrianCatalog.make_wave(&"crowd", &"wanderer")
		return PedestrianCatalog.make_wave(spawn_group, archetype)
	if patrol_chance > 0.0 and not hold_patrols and randf() < patrol_chance:
		return PedestrianCatalog.make_wave(&"patrol", archetype)
	if mafia_chance > 0.0 and randf() < mafia_chance:
		return PedestrianCatalog.make_wave(&"mafia", archetype)
	return PedestrianCatalog.make_wave(&"crowd", archetype)


func register_npc(npc: Node) -> void:
	if npc != null:
		_slots.append(npc)


func live_count() -> int:
	_prune()
	return _slots.size()


func live_walkers() -> Array[Node]:
	_prune()
	return _slots.duplicate()


func clear_spawned() -> void:
	_prune()
	for npc: Node in _slots:
		if is_instance_valid(npc):
			npc.queue_free()
	_slots.clear()


func _prune() -> void:
	if _slots.is_empty():
		return
	var living: Array[Node] = []
	for npc: Node in _slots:
		if is_instance_valid(npc) and not npc.is_queued_for_deletion():
			living.append(npc)
	_slots = living


func _despawn_idle() -> void:
	_prune()
	var keep: Array[Node] = []
	var protected: Dictionary = {}
	for npc: Node in _slots:
		if _should_keep(npc):
			protected[npc] = true
			var group: Variant = npc.get("ped_group") if npc != null else null
			if group is PedestrianGroup:
				for mate: Node in (group as PedestrianGroup).members:
					protected[mate] = true
	# The director and every wants_spawn() call refresh in the same tick;
	# one shared budget per frame keeps despawn_per_tick honest.
	var frame := Engine.get_process_frames()
	if frame != _free_frame:
		_free_frame = frame
		_freed_this_frame = 0
	for npc: Node in _slots:
		if protected.has(npc) or _freed_this_frame >= despawn_per_tick:
			keep.append(npc)
			continue
		npc.queue_free()
		_freed_this_frame += 1
	_slots = keep


func _should_keep(npc: Node) -> bool:
	if npc != null and npc.has_method("is_busy") and bool(npc.call("is_busy")):
		return true
	var group: Variant = npc.get("ped_group") if npc != null else null
	if group is PedestrianGroup and (group as PedestrianGroup).any_busy():
		return true
	return false


func _ensure_default_curve() -> void:
	if curve == null:
		curve = Curve3D.new()
	if curve.point_count >= 2:
		return
	curve.clear_points()
	curve.add_point(Vector3(-6.0, 0.0, 0.0))
	curve.add_point(Vector3(0.0, 0.0, 4.0))
	curve.add_point(Vector3(6.0, 0.0, 0.0))
	curve.add_point(Vector3(0.0, 0.0, -4.0))
	curve.add_point(Vector3(-6.0, 0.0, 0.0))
