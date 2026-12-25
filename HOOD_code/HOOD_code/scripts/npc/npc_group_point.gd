@tool
class_name NpcGroupPoint
extends Marker3D

## Hangout marker. When a player is inside [member activate_range], the
## director fills this point with [member npc_count] NPCs of [member crowd].
## They mill to random ground points inside [member wander_radius]. Far
## players despawn idle members unless [member spawn_once] is on;
## [member cull_range] hides their meshes. Harbour Boys and cops share
## alert: one draw pulls the rest.

const GROUP := &"npc_group"
## [method _snap_floor]: a floor this far under the marker is a storey down,
## not this point's floor (kit storeys are about 3.4 m apart).
const SNAP_DROP := 2.0
const PlayerViews := preload("res://scripts/core/player_views.gd")

enum Crowd {
	PEDESTRIANS,
	HARBOUR_BOYS,
	COPS,
}

@export var crowd: Crowd = Crowd.PEDESTRIANS
@export_range(1, 12, 1) var npc_count: int = 3
## Off (default): refill this hangout whenever it is short. On: spawn
## [member npc_count] bodies once this session and never again.
@export var spawn_once: bool = false
@export_range(2.0, 40.0, 0.5) var wander_radius: float = 8.0:
	set(value):
		wander_radius = value
		_refresh_editor_rings()
@export_range(8.0, 120.0, 1.0) var activate_range: float = 42.0:
	set(value):
		activate_range = value
		_refresh_editor_rings()
@export_range(8.0, 80.0, 1.0) var cull_range: float = 28.0:
	set(value):
		cull_range = value
		_refresh_editor_rings()
@export_range(0.4, 3.0, 0.05) var walk_speed: float = 1.35
## Most idle members freed per director tick once every player has left.
@export_range(1, 24, 1) var despawn_per_tick: int = 4
## Members killed here are not replaced until every player has been out of
## range this long (seconds). Ignored by [member spawn_once], which never refills.
@export_range(0.0, 900.0, 5.0) var refill_after_away: float = 120.0
@export_group("Cops")
## Cops only: worn string for the uniform ([member PoliceNpc.uniform]), e.g.
## "1:police_hat,5:body_vest_medium". Empty keeps the street uniform.
@export var uniform: String = ""
## Cops only: a CollisionShape3D with a BoxShape3D. A player inside it is a
## suspect for this hangout's cops (staff-only stairs, a back corridor): the
## eye fills on sight, from any side, and a full eye draws and calls it in.
@export_node_path("CollisionShape3D") var post_zone: NodePath
## Cops only: seconds for the eye to fill on a player in [member post_zone]
## ([member PoliceNpc.post_notice_seconds]).
@export_range(0.5, 10.0, 0.1) var post_notice_seconds: float = 1.6
## Cops only: vest colour ([member PoliceNpc.vest_tint]); white keeps it as is.
@export var vest_tint: Color = Color.WHITE
## Cops only: the name on the prompt instead of "Officer" for a post that is
## not police ([constant PoliceNpc.GUARD_TITLE] for a bank's own security).
@export var guard_title: String = ""

## Set at runtime by the [HeistSite] in this hangout's building scene
## ([method HeistSite.claim_crews]) when the hangout is a gang crew: it only
## fills while that site's heist runs ([method Heists.site_open]) and empties
## when the run is off. Empty: an ordinary hangout.
var heist_site_id: StringName = &""

var _slots: Array[Node] = []
## Every body this point created, including ones that have since died.
## [method reset_roster] frees them so a failed heist can fill the hangout again.
var _owned: Array[Node] = []
var _alert_target: Node
var _raising := false
var _free_frame: int = -1
var _freed_this_frame: int = 0
## Bodies this point has created. Used by [member spawn_once] so a later
## death or prune does not request a replacement wave.
var _spawned_total: int = 0
## Members that died here and still hold their slot (see [member refill_after_away]).
var _fallen: int = 0
var _away_since_ms: int = -1


func _ready() -> void:
	add_to_group(GROUP)
	set_notify_transform(Engine.is_editor_hint())
	if Engine.is_editor_hint():
		_refresh_editor_rings()
	else:
		_clear_editor_rings()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and Engine.is_editor_hint():
		_refresh_editor_rings()


func crowd_kind() -> StringName:
	match crowd:
		Crowd.HARBOUR_BOYS:
			return &"mafia"
		Crowd.COPS:
			return &"base_cop"
		_:
			return &"wanderer"


func crowd_faction() -> StringName:
	return &"harbour" if crowd == Crowd.HARBOUR_BOYS else &""


func shares_alert() -> bool:
	return crowd == Crowd.HARBOUR_BOYS or crowd == Crowd.COPS


## Spawn payload keys for each member ([method WorldRuntime.spawn_npc]
## `extra`), the same on every peer: a cop's uniform and guard post.
func spawn_extra() -> Dictionary:
	var out := {}
	if crowd_kind() != &"base_cop":
		return out
	if not uniform.is_empty():
		out["uniform"] = uniform
	if not vest_tint.is_equal_approx(Color.WHITE):
		out["vest_tint"] = vest_tint
	if not guard_title.is_empty():
		out["title"] = guard_title
	var zone := get_node_or_null(post_zone)
	if zone != null and zone.is_inside_tree():
		out["post_zone"] = String(zone.get_path())
		out["post_notice"] = post_notice_seconds
	return out


## One Harbour Boy or cop clocks a target — the rest of this hangout
## draw on the same one. Pedestrian hangouts stay civil. Cops can also
## be pulled onto a crew member who is already shooting.
func raise_alert(target: Node) -> void:
	if _raising or not shares_alert():
		return
	if target == null or not is_instance_valid(target):
		return
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		return
	if not (target is Player or target is Npc):
		return
	_alert_target = target
	_raising = true
	_prune()
	for npc: Node in _slots:
		if npc != null and npc.has_method("join_chase"):
			npc.call("join_chase", target)
	_raising = false


## Server: the alert on [param target] is over (their WANTED cleared,
## [method PoliceChaseDirector.stand_down_on]): new members of a cop hangout
## spawn calm. Gang hangouts keep their grudge.
func forget_alert(target: Node) -> void:
	if crowd == Crowd.COPS and _alert_target == target:
		_alert_target = null


## A civilian member was hit or saw a weapon: the rest roll their own answer
## (swing back, call it in, run). See [method Npc.react_to_attack].
func alarm_civilians(attacker: Node, source: Node) -> void:
	if shares_alert() or not (attacker is Player):
		return
	_prune()
	for npc: Node in _slots.duplicate():
		if npc != source and is_instance_valid(npc) and npc.has_method("react_to_attack"):
			npc.call("react_to_attack", attacker, false)


## Drop idle hangout members when every player has left. Called before the
## director applies [member NpcDirector.hard_cap] so a full plaza can empty.
func refresh_streaming() -> void:
	if heist_shut():
		if not _owned.is_empty():
			reset_roster()
		return
	_prune()
	# A one-shot pack stays in the world until it dies. Streaming it out
	# would spend the only wave the moment the player walked away.
	if spawn_once:
		return
	var reach := activate_range
	if _slots.size() > 0:
		reach += 10.0
	var present := has_players_in_range(reach)
	_track_away(present)
	if not present:
		_despawn_idle()


func _track_away(present: bool) -> void:
	if present:
		_away_since_ms = -1
		return
	var now := Time.get_ticks_msec()
	if _away_since_ms < 0:
		_away_since_ms = now
	elif _fallen > 0 and now - _away_since_ms >= int(refill_after_away * 1000.0):
		_fallen = 0


func wants_spawn(wave_size: int = 1) -> bool:
	refresh_streaming()
	if heist_shut():
		return false
	if not has_players_in_range(activate_range):
		return false
	return _room() >= maxi(wave_size, 1)


func open_slots() -> int:
	if heist_shut():
		return 0
	_prune()
	return _room()


## A heist site's crew ([member heist_site_id]) while that heist is not
## running: nobody stands here, nothing spawns, nothing watches the street.
func heist_shut() -> bool:
	return heist_site_id != &"" and (Heists == null or not Heists.site_open(heist_site_id))


func _room() -> int:
	if spawn_once:
		return maxi(0, npc_count - _spawned_total)
	return maxi(0, npc_count - _slots.size() - _fallen)


func register_npc(npc: Node) -> void:
	if npc == null:
		return
	_slots.append(npc)
	_owned.append(npc)
	_spawned_total += 1
	if shares_alert() and _alert_target != null and is_instance_valid(_alert_target) \
			and npc.has_method("join_chase"):
		if _alert_target.has_method("is_dead") and bool(_alert_target.call("is_dead")):
			return
		npc.call("join_chase", _alert_target)


## Drop every body this hangout created and allow a fresh wave.
## Used when a heist fails and the apartment should look unraided.
func reset_roster() -> void:
	for npc: Node in _owned:
		if is_instance_valid(npc) and not npc.is_queued_for_deletion():
			npc.queue_free()
	_owned.clear()
	_slots.clear()
	_spawned_total = 0
	_fallen = 0
	_away_since_ms = -1
	_alert_target = null
	_raising = false


func live_count() -> int:
	_prune()
	return _slots.size()


func live_walkers() -> Array[Node]:
	_prune()
	return _slots.duplicate()


func nearest_player_distance() -> float:
	var best := INF
	if not is_inside_tree():
		return best
	# Cull points (the opening cinematic's camera stands in for the local player).
	for at: Vector3 in PlayerViews.points(get_tree()):
		best = minf(best, global_position.distance_to(at))
	return best


func has_players_in_range(radius: float) -> bool:
	return nearest_player_distance() <= radius


func pick_ground_point() -> Vector3:
	return ground_point_from(NpcNav.random_reachable_path(global_position, wander_radius,
		global_position, 0.5))


## The spawn spot from a navmesh wander pick ([param path], its end), or a
## ray-snapped one when the pick found nothing.
func ground_point_from(path: PackedVector3Array) -> Vector3:
	if not path.is_empty():
		return path[path.size() - 1]
	var space := get_world_3d().direct_space_state if is_inside_tree() else null
	for _try in 8:
		var angle := randf() * TAU
		var dist := wander_radius * sqrt(randf())
		var guess := global_position + Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)
		var snapped := _snap_floor(space, guess)
		if snapped != Vector3.INF:
			return snapped
	return global_position


func _snap_floor(space: PhysicsDirectSpaceState3D, at: Vector3) -> Vector3:
	if space == null:
		return Vector3(at.x, global_position.y, at.z)
	# From just above the marker's floor: from higher up the ray lands on the
	# storey above or on the roof, and the body spawns up there.
	var q := PhysicsRayQueryParameters3D.create(
		at + Vector3.UP * 2.0, at + Vector3.DOWN * 6.0, 1)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return Vector3.INF
	# A storey down is not this point's floor: in a sleeping interior the
	# storey floors are out of the physics space and the ray reached the one
	# below (or the street), so an upstairs crew stood on the ground floor.
	# None here: the body spawns at the point's height and holds until the
	# interior wakes ([method Npc._guard_floor]).
	var spot: Vector3 = hit["position"]
	if spot.y < global_position.y - SNAP_DROP:
		return Vector3.INF
	return spot


func _prune() -> void:
	var living: Array[Node] = []
	for npc: Variant in _slots:
		if is_instance_valid(npc) and not (npc as Node).is_queued_for_deletion():
			if (npc as Node).has_method("is_dead") and bool((npc as Node).call("is_dead")):
				_fallen = mini(_fallen + 1, npc_count)
				continue
			living.append(npc)
	_slots = living
	# Freed bodies (streamed out, corpses gone) leave _owned too, or it lists
	# every body this point ever made (~4,500 an hour over the city's points).
	for i in range(_owned.size() - 1, -1, -1):
		if not is_instance_valid(_owned[i]):
			_owned.remove_at(i)
	_clear_alert_if_idle()


func _despawn_idle() -> void:
	_prune()
	var keep: Array[Node] = []
	var frame := Engine.get_process_frames()
	if frame != _free_frame:
		_free_frame = frame
		_freed_this_frame = 0
	for npc: Node in _slots:
		if _freed_this_frame >= despawn_per_tick \
				or (npc != null and npc.has_method("is_busy") and bool(npc.call("is_busy"))):
			keep.append(npc)
			continue
		npc.queue_free()
		_freed_this_frame += 1
	_slots = keep
	_clear_alert_if_idle()


func _clear_alert_if_idle() -> void:
	if _raising or _alert_target == null:
		return
	if _alert_target.has_method("is_dead") and bool(_alert_target.call("is_dead")):
		_alert_target = null
		return
	for npc: Node in _slots:
		if npc != null and npc.has_method("is_busy") and bool(npc.call("is_busy")):
			return
	_alert_target = null


func _refresh_editor_rings() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	_editor_ring(&"WanderRing", wander_radius, Color(0.28, 0.86, 0.42, 0.22))
	_editor_ring(&"ActivateRing", activate_range, Color(0.95, 0.78, 0.18, 0.10))
	_editor_ring(&"CullRing", cull_range, Color(0.85, 0.28, 0.22, 0.07))


func _clear_editor_rings() -> void:
	for node_name: StringName in [&"WanderRing", &"ActivateRing", &"CullRing"]:
		var ring := get_node_or_null(NodePath(String(node_name)))
		if ring != null:
			ring.queue_free()


func _editor_ring(node_name: StringName, radius: float, color: Color) -> void:
	var mesh_node := get_node_or_null(NodePath(String(node_name))) as MeshInstance3D
	if mesh_node == null:
		mesh_node = MeshInstance3D.new()
		mesh_node.name = String(node_name)
		add_child(mesh_node)
	var torus := mesh_node.mesh as TorusMesh
	if torus == null:
		torus = TorusMesh.new()
		mesh_node.mesh = torus
	torus.inner_radius = maxf(radius - 0.12, 0.05)
	torus.outer_radius = maxf(radius, 0.2)
	torus.rings = 24
	torus.ring_segments = 8
	mesh_node.position = Vector3.ZERO
	mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := mesh_node.material_override as StandardMaterial3D
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mesh_node.material_override = mat
	mat.albedo_color = color
