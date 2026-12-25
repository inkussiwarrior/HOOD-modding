@tool
class_name NpcStationaryGroup
extends NpcGroupPoint

## Planted cluster. Same activate range, cull range, and streaming as a
## hangout, but the members stay on a ring. Each one plays idle, talk, or
## smoke, then picks a different one when that clip ends.

enum GroupType {
	PEDESTRIANS,
	HARBOUR,
	KASTEL,
	## Posted officers ([PoliceNpc]): a door or stair guard. See
	## [member NpcGroupPoint.post_zone] and [member NpcGroupPoint.uniform].
	COPS,
}

@export var group_type: GroupType = GroupType.PEDESTRIANS
## Radius of the ring the members stand on, in metres.
@export_range(0.6, 8.0, 0.1) var spread: float = 1.6:
	set(value):
		spread = value
		_refresh_editor_rings()

var _reserved: Array[int] = []


func _validate_property(property: Dictionary) -> void:
	if property.name in ["crowd", "wander_radius", "walk_speed", "spawn_once"]:
		property.usage = PROPERTY_USAGE_STORAGE | PROPERTY_USAGE_SCRIPT_VARIABLE


func crowd_kind() -> StringName:
	match group_type:
		GroupType.HARBOUR, GroupType.KASTEL:
			return &"mafia"
		GroupType.COPS:
			return &"base_cop"
		_:
			return &"wanderer"


func crowd_faction() -> StringName:
	match group_type:
		GroupType.HARBOUR:
			return &"harbour"
		GroupType.KASTEL:
			return &"kastel"
		_:
			return &""


func shares_alert() -> bool:
	return group_type == GroupType.HARBOUR or group_type == GroupType.KASTEL \
		or group_type == GroupType.COPS


## Next free spot on the ring. [param pose] forces idle / talk / smoke;
## leave it negative to pick at random.
func take_slot(pose: int = -1) -> Dictionary:
	_prune()
	var used: Dictionary = {}
	for npc: Node in _slots:
		if npc != null and npc.has_meta(&"stand_index"):
			used[int(npc.get_meta(&"stand_index"))] = true
	for reserved: int in _reserved:
		used[reserved] = true
	var index := 0
	while used.has(index):
		index += 1
	_reserved.append(index)
	var picked := pose if pose >= 0 else randi() % 3
	var slot := _slot_for(index, picked)
	return slot


func release_slot(index: int) -> void:
	_reserved.erase(index)


func register_npc(npc: Node) -> void:
	super.register_npc(npc)
	if npc != null and npc.has_meta(&"stand_index"):
		_reserved.erase(int(npc.get_meta(&"stand_index")))


func _slot_for(index: int, pose: int) -> Dictionary:
	var count := maxi(npc_count, 1)
	var at := global_position
	var yaw := global_rotation.y
	if count > 1:
		var angle := global_rotation.y + TAU * float(index % count) / float(count)
		var offset := Vector3(sin(angle), 0.0, cos(angle)) * spread
		var guess := global_position + offset
		var space := get_world_3d().direct_space_state if is_inside_tree() else null
		var snapped := _snap_floor(space, guess)
		at = snapped if snapped != Vector3.INF else guess
		var face := global_position - at
		face.y = 0.0
		if face.length_squared() > 0.04:
			yaw = atan2(-face.x, -face.z)
	return {
		"pos": at,
		"yaw": yaw,
		"pose": clampi(pose, 0, 2),
		"index": index,
	}


func _refresh_editor_rings() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	var wander := get_node_or_null(^"WanderRing")
	if wander != null:
		wander.queue_free()
	_editor_ring(&"SpreadRing", spread, Color(0.28, 0.86, 0.42, 0.22))
	_editor_ring(&"ActivateRing", activate_range, Color(0.95, 0.78, 0.18, 0.10))
	_editor_ring(&"CullRing", cull_range, Color(0.85, 0.28, 0.22, 0.07))


func _clear_editor_rings() -> void:
	super._clear_editor_rings()
	var ring := get_node_or_null(^"SpreadRing")
	if ring != null:
		ring.queue_free()
