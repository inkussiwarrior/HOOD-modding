class_name Couch
extends StaticBody3D

## Placeable seating. Visuals come from a Furniture GLB. Sit poses are
## authored Marker3D sockets under SitPoints (Sit_* plus optional Stand).
## Players stand back up where they sat down from ([method Player.begin_sit]);
## Stand is only their fallback and where NPCs walk off to.
## Duplicate a Sit_* marker in the editor to add a seat. If SitPoints is
## missing, sockets are derived from the mesh AABB as a fallback.
##
## Beds also author a SleepSocket Marker3D. Move / rotate that gizmo to
## place the lying clip: origin at the hips, -Z toward the head.

const PropMesh := preload("res://scripts/props/prop_finish.gd")
## Every couch, chair and bed: seat pickers walk this, not the ~2,000
## placed props.
const GROUP := &"couch"

@export var model_scene: PackedScene
@export var item_id: StringName = &"couch"
@export var furniture_name: String = "Couch"
@export_range(1, 8) var seat_count: int = 2
@export var sit_height: float = 0.42
@export var seated_eye_height: float = 0.78
@export var sit_forward: Vector3 = Vector3(0.0, 0.0, 1.0)
## Apartment couch: sitting counts as the Settle Down sleep vote.
@export var can_sleep: bool = false

var _occupants: PackedInt32Array = PackedInt32Array()
## NPC sitters hold negative ids in [member _occupants]; id → node so
## [method _prune] can tell a live claim from a stale one.
var _npc_sitters: Dictionary = {}
var _sit_points: Array[Marker3D] = []
var _stand_point: Marker3D
var _sleep_point: Marker3D
var _interact: Interactable
## A stash owns the part under this bed ([method take_under_bed_zone]).
var _under_bed := false


func _ready() -> void:
	add_to_group(&"placed_prop")
	add_to_group(GROUP)
	if can_sleep:
		add_to_group(&"quest_bed")
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_occupants.resize(seat_count)
	_mount_model()
	_normalize_model_scale()
	PropMesh.flatten(self)
	var aabb := _model_aabb()
	_ensure_collision(aabb)
	_build_sit_points(aabb)
	_bind_sleep_point()
	_add_interactable(aabb)
	tree_exiting.connect(_kick_everyone)


func sit_transform(slot: int) -> Transform3D:
	if slot < 0 or slot >= _sit_points.size():
		return global_transform
	return _sit_points[slot].global_transform


func stand_position() -> Vector3:
	if _stand_point != null:
		return _stand_point.global_position
	return global_position - global_transform.basis.z * 1.0


func has_sleep_socket() -> bool:
	_ensure_sleep_point()
	return _sleep_point != null and is_instance_valid(_sleep_point)


## World transform of the lying pose. Origin at the hips, -Z toward the head
## so it matches [code]sleep_position[/code]. Empty when this seat has no bed.
func sleep_transform() -> Transform3D:
	_ensure_sleep_point()
	if _sleep_point != null and is_instance_valid(_sleep_point):
		return _sleep_point.global_transform
	return Transform3D()


func release_sitter(peer: int) -> void:
	for i in _occupants.size():
		if _occupants[i] == peer:
			_occupants[i] = 0
	if peer > 0 and can_sleep and QuestLog != null:
		QuestLog.cancel_sleep(peer)


func has_free_seat() -> bool:
	_prune()
	return _first_free_slot() >= 0


## Server: an NPC takes the first free seat. Returns the slot, or -1.
func claim_npc_seat(npc: Node) -> int:
	if npc == null:
		return -1
	_prune()
	var slot := _first_free_slot()
	if slot < 0:
		return -1
	var id := _npc_claim_id(npc)
	_occupants[slot] = id
	_npc_sitters[id] = npc
	return slot


func release_npc_seat(npc: Node) -> void:
	if npc == null:
		return
	var id := _npc_claim_id(npc)
	for i in _occupants.size():
		if _occupants[i] == id:
			_occupants[i] = 0
	_npc_sitters.erase(id)


static func _npc_claim_id(npc: Node) -> int:
	return -1 - int(npc.get_instance_id() & 0x3FFFFFFF)


func _mount_model() -> void:
	if has_node(^"Model"):
		return
	if model_scene == null:
		return
	var model := model_scene.instantiate() as Node3D
	if model == null:
		return
	model.name = "Model"
	add_child(model)


func _normalize_model_scale() -> void:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return
	var aabb := _local_aabb(model)
	if aabb.size.length() > 20.0:
		model.scale *= 0.01


func _model_aabb() -> AABB:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return AABB(Vector3(-0.8, 0.0, -0.4), Vector3(1.6, 0.8, 0.8))
	return _local_aabb(model)


func _local_aabb(root: Node3D) -> AABB:
	var aabb := AABB()
	var started := false
	var nodes: Array[Node] = []
	if root is MeshInstance3D:
		nodes.append(root)
	nodes.append_array(root.find_children("*", "MeshInstance3D", true, false))
	for node: Node in nodes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var piece := _xform_to(mi, self) * mi.mesh.get_aabb()
		if not started:
			aabb = piece
			started = true
		else:
			aabb = aabb.merge(piece)
	if not started:
		return AABB(Vector3(-0.8, 0.0, -0.4), Vector3(1.6, 0.8, 0.8))
	return aabb


func _xform_to(node: Node3D, ancestor: Node) -> Transform3D:
	var xform := node.transform
	var current: Node = node.get_parent()
	while current != null and current != ancestor:
		if current is Node3D:
			xform = (current as Node3D).transform * xform
		current = current.get_parent()
	return xform


func _ensure_collision(aabb: AABB) -> void:
	if has_node(^"Shape"):
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = aabb.size.max(Vector3(0.4, 0.3, 0.4))
	col.shape = box
	col.position = aabb.get_center()
	add_child(col)


func _build_sit_points(aabb: AABB) -> void:
	var existing := get_node_or_null(^"SitPoints") as Node3D
	if existing != null:
		_bind_sit_points(existing)
		return

	var hold := Node3D.new()
	hold.name = "SitPoints"
	add_child(hold)
	var facing := sit_forward.normalized()
	if facing.is_equal_approx(Vector3(0.0, 0.0, 1.0)):
		# Default: sit facing along the short side so seats spread across the width.
		facing = Vector3(0.0, 0.0, 1.0) if aabb.size.x >= aabb.size.z else Vector3(1.0, 0.0, 0.0)
	if facing.length_squared() < 0.01:
		facing = Vector3.FORWARD
	var side := Vector3.UP.cross(facing).normalized()
	if side.length_squared() < 0.01:
		side = Vector3.RIGHT
	var center := aabb.get_center()
	var width := absf(aabb.size.dot(side))
	if width < 0.2:
		width = aabb.size.x
	var depth := absf(aabb.size.dot(facing))
	var y := aabb.position.y + minf(aabb.size.y * 0.5, sit_height + 0.08)
	for i in seat_count:
		var t := 0.5 if seat_count == 1 else (float(i) + 0.5) / float(seat_count)
		var along := (t - 0.5) * width * 0.62
		var marker := Marker3D.new()
		marker.name = "Sit_%d" % i
		marker.position = center * Vector3(1, 0, 1) + side * along + facing * (depth * 0.04) \
			+ Vector3(0.0, y, 0.0)
		marker.basis = Basis.looking_at(facing, Vector3.UP)
		hold.add_child(marker)

	_stand_point = Marker3D.new()
	_stand_point.name = "Stand"
	_stand_point.position = Vector3(center.x, 0.0, center.z) + facing * (depth * 0.5 + 0.45)
	hold.add_child(_stand_point)
	_bind_sit_points(hold)


func _bind_sit_points(hold: Node3D) -> void:
	var found: Array[Marker3D] = []
	for child in hold.get_children():
		if child is Marker3D and child.name != &"Stand":
			found.append(child)
	found.sort_custom(_sit_marker_less)
	_sit_points = found
	_stand_point = hold.get_node_or_null(^"Stand") as Marker3D
	if _sit_points.is_empty():
		return
	seat_count = _sit_points.size()
	_occupants.resize(seat_count)


func _sit_marker_less(a: Marker3D, b: Marker3D) -> bool:
	return _sit_index(a) < _sit_index(b)


func _sit_index(node: Node) -> int:
	var text := String(node.name)
	var cut := text.rfind("_")
	if cut >= 0:
		var tail := text.substr(cut + 1)
		if tail.is_valid_int():
			return int(tail)
	return 0


func _bind_sleep_point() -> void:
	_ensure_sleep_point()


func _ensure_sleep_point() -> void:
	if _sleep_point != null and is_instance_valid(_sleep_point):
		return
	_sleep_point = get_node_or_null(^"SleepSocket") as Marker3D
	if _sleep_point != null:
		return
	var hold := get_node_or_null(^"SleepPoints") as Node3D
	if hold == null:
		return
	_sleep_point = hold.get_node_or_null(^"Sleep") as Marker3D
	if _sleep_point != null:
		return
	for child: Node in hold.get_children():
		if child is Marker3D:
			_sleep_point = child as Marker3D
			return


## A bed: the lying surface height in this node's space.
func mattress_height() -> float:
	if has_sleep_socket():
		return _xform_to(_sleep_point, self).origin.y
	var box := _model_aabb()
	return box.position.y + minf(box.size.y * 0.5, sit_height + 0.08)


## A bed with a stash under it ([BuildingInterior]): the sit / sleep volume
## shrinks to the top zone and the lower zone, in this node's space, is
## returned for the stash. Empty when this is no bed.
func take_under_bed_zone() -> AABB:
	var zone := under_bed_zone()
	if zone.size == Vector3.ZERO:
		return zone
	_under_bed = true
	_shape_interact(_model_aabb())
	return zone


## The lower bed zone in this node's space, changing nothing. Empty when
## this is no bed.
func under_bed_zone() -> AABB:
	if not has_sleep_socket():
		return AABB()
	return BedZones.zones(_model_aabb(), mattress_height())[1]


## True once a stash took this bed's lower zone.
func has_under_bed_zone() -> bool:
	return _under_bed


## The sit / sleep volume: the whole piece, or a bed's top zone once a stash
## owns the part under the mattress.
func _shape_interact(aabb: AABB) -> void:
	var col := _interact.get_node_or_null(^"Shape") as CollisionShape3D if _interact != null else null
	if col == null:
		return
	var box := col.shape as BoxShape3D
	if _under_bed:
		var top: AABB = BedZones.zones(aabb, mattress_height())[0]
		box.size = top.size
		col.position = top.get_center()
	else:
		box.size = aabb.size + Vector3(0.25, 0.2, 0.25)
		col.position = aabb.get_center()


func _add_interactable(aabb: AABB) -> void:
	_interact = Interactable.new()
	_interact.name = "Interactable"
	_interact.display_name = furniture_name
	_interact.verb = "Sit on"
	_interact.max_distance = 2.8
	_interact.visual_root_path = ^".."
	_interact.prompt_provider = _prompt
	_interact.info_provider = func(p: Node) -> bool: return _first_free_slot() < 0 or _hands_full(p)
	add_child(_interact)
	var col := CollisionShape3D.new()
	col.name = "Shape"
	col.shape = BoxShape3D.new()
	_interact.add_child(col)
	_shape_interact(aabb)
	_interact.refresh_visuals()
	_interact.interacted.connect(_on_interacted)


func _prompt(player: Node) -> String:
	if _first_free_slot() < 0:
		return "Occupied"
	if _hands_full(player):
		return Player.SEAT_HANDS_FULL_TEXT
	if _sleep_open():
		return "Sleep on %s" % furniture_name
	return "Sit on %s" % furniture_name


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null:
		return
	if p.is_sitting():
		return
	if _hands_full(p):
		_tell(p, Player.SEAT_HANDS_FULL_TEXT)
		return
	_prune()
	var slot := _first_free_slot()
	if slot < 0:
		_tell(p, "Someone's already sitting there.")
		return
	_occupants[slot] = p.peer_id
	if p.peer_id == NetUtil.SERVER_ID:
		p.begin_sit(self, sit_transform(slot), stand_position(), seated_eye_height)
	else:
		_rpc_sit.rpc_id(p.peer_id, slot)
	if _sleep_open() and QuestLog != null:
		QuestLog.request_sleep(p)


## [param player] holds something in the hands ([method Player.hands_full_for_seat]).
static func _hands_full(player: Node) -> bool:
	return player is Player and (player as Player).hands_full_for_seat()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_sit(slot: int) -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	var p := UIManager.local_player as Player
	if p == null:
		return
	p.begin_sit(self, sit_transform(slot), stand_position(), seated_eye_height)


@rpc("any_peer", "call_remote", "reliable")
func request_release(peer: int) -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		return
	# A client stands itself up only: the sender, never the id it names (it
	# could unseat anyone and cancel their sleep vote).
	var sender := multiplayer.get_remote_sender_id()
	if sender != 0:
		peer = sender
	release_sitter(peer)


func _sleep_open() -> bool:
	if not can_sleep or QuestLog == null:
		return false
	return QuestLog.is_sleep_hours()


func _first_free_slot() -> int:
	for i in _occupants.size():
		if _occupants[i] == 0:
			return i
	return -1


func _prune() -> void:
	for i in _occupants.size():
		var peer := _occupants[i]
		if peer == 0:
			continue
		if peer < 0:
			var npc: Variant = _npc_sitters.get(peer)
			if npc == null or not is_instance_valid(npc):
				_occupants[i] = 0
				_npc_sitters.erase(peer)
			continue
		var sitter := NetUtil.player_for_peer(peer)
		if sitter == null or not sitter.is_sitting():
			_occupants[i] = 0
			if can_sleep and QuestLog != null:
				QuestLog.cancel_sleep(peer)


func _kick_everyone() -> void:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Player
		if p != null and p.is_sitting() and p.current_seat() == self:
			p.force_stand()
	for i in _occupants.size():
		var peer := _occupants[i]
		if peer > 0 and can_sleep and QuestLog != null:
			QuestLog.cancel_sleep(peer)
		_occupants[i] = 0
	_npc_sitters.clear()


func _tell(player: Player, text: String) -> void:
	if player.peer_id == NetUtil.SERVER_ID:
		UIManager.toast(text, UIManager.ToastKind.INFO, 1.8)
	else:
		_rpc_toast.rpc_id(player.peer_id, text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_toast(text: String) -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	UIManager.toast(text, UIManager.ToastKind.INFO, 1.8)
