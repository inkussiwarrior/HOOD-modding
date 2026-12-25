class_name Drawer
extends StorageContainer

## Apartment chest of drawers. One E for the whole piece: it opens the
## storage window ([method InventoryWindow.open_storage]) on every tray's
## sockets at once, and the trays slide out while anyone has that window up
## (by [constant SLIDE_SHARES]: the bottom one fully, the middle 70%, the top
## 50%); the last window to close slides them back. Every tray carries a
## [StorageVolume], so whatever is stored inside slides in and out with it.

## One open or close slide, seconds (eased in and out).
const ANIM_SECONDS := 0.3
const OPEN_RATIO := 0.72
## Share of the full slide ([constant OPEN_RATIO] of the tray depth) each tray
## opens, from the bottom tray up; trays past the list use the last share.
const SLIDE_SHARES: Array[float] = [1.0, 0.7, 0.5]
## Server: how often viewers who left, died or walked off are dropped.
const VIEWER_CHECK_SECONDS := 0.5
## Wall / floor allowance inside a tray mesh.
const TRAY_WALL := 0.04
const TRAY_FLOOR := 0.03
const PropMesh := preload("res://scripts/props/prop_finish.gd")
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

@export var model_scene: PackedScene

var _shelves: Array[Node3D] = []
var _rest: Array[Transform3D] = []
var _distances: Array[float] = []
## Per tray: its share of the full slide ([constant SLIDE_SHARES] by height).
var _shares: Array[float] = []
## Per tray: linear slide progress 0..1 (eased when posed).
var _amounts: Array[float] = []
var _tray_open: Array[bool] = []
## Every tray is out (someone has the storage window up).
var _open := false
## Server: peers with this chest's storage window up.
var _viewers: Dictionary = {}
var _viewer_check := 0.0


func _ready() -> void:
	refund_item_id = &"drawer"
	storage_label = "Drawer"
	slot_count = 12
	physical = true
	super._ready()
	if interactable != null:
		# One E for the whole chest opens the storage window; the trays have
		# no fronts of their own.
		interactable.enabled = true
		interactable.collision_layer = 8
		interactable.punch_on_interact = false
		interactable.sound_on_interact = &""
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_ask_open.call_deferred()


func _ask_open() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_open_please.rpc_id(NetUtil.SERVER_ID)


func _build_visuals() -> void:
	_mount_model()
	_normalize_model_scale()
	PropMesh.flatten(self)
	_bind_shelves()
	var aabb := _model_aabb()
	_ensure_collision(aabb)
	_fit_interact_shape(aabb)
	_build_trays()
	_apply_pose()


func _physics_process(delta: float) -> void:
	var moved := false
	for i in _shelves.size():
		var target := 1.0 if _tray_open[i] else 0.0
		if is_equal_approx(_amounts[i], target):
			continue
		_amounts[i] = move_toward(_amounts[i], target, delta / ANIM_SECONDS)
		moved = true
	if moved:
		_apply_pose()
	if NetUtil.is_server(self) and not _viewers.is_empty():
		_check_viewers(delta)
	elif not moved:
		# Every part at rest and nobody looking: idle until it opens again.
		set_physics_process(false)


## Server: drops viewers who left the session, died, got in a car or walked
## off with the window still up (their close never came), and shuts the
## trays once nobody is left.
func _check_viewers(delta: float) -> void:
	_viewer_check -= delta
	if _viewer_check > 0.0:
		return
	_viewer_check = VIEWER_CHECK_SECONDS
	for peer: Variant in _viewers.keys():
		var p := NetUtil.player_for_peer(int(peer))
		if p == null or p.is_dead() or p.is_in_vehicle() or not _in_reach(p):
			_viewers.erase(peer)
	if _viewers.is_empty():
		server_set_open(false)


func is_tray_open(index: int) -> bool:
	return index >= 0 and index < _tray_open.size() and _tray_open[index]


## Every tray is out (someone has the storage window up).
func is_open() -> bool:
	return _open


## Server: peers with the storage window up (for tests).
func viewer_count() -> int:
	return _viewers.size()


## Share of the full slide tray [param index] opens (1.0 bottom ... 0.5 top).
func tray_share(index: int) -> float:
	return _shares[index] if index >= 0 and index < _shares.size() else 1.0


## Metres tray [param index] stands out of the body right now.
func tray_offset(index: int) -> float:
	if index < 0 or index >= _shelves.size():
		return 0.0
	return _shelves[index].transform.origin.distance_to(_rest[index].origin)


## Metres tray [param index] stands out once fully open.
func tray_full_offset(index: int) -> float:
	if index < 0 or index >= _distances.size():
		return 0.0
	return _distances[index] * tray_share(index)


## Server: E on the chest. That player gets the storage window on every
## tray's sockets, and the trays slide out for everyone while it is up.
func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or not NetUtil.is_server(self) or not _in_reach(p):
		return
	_viewers[p.peer_id] = true
	_viewer_check = VIEWER_CHECK_SECONDS
	server_set_open(true)
	roll_house_loot()
	if QuestLog != null:
		QuestLog.note_event(&"storage_searched", {"at": global_position})
	if p.is_local:
		_open_ui_local()
	else:
		_open_ui.rpc_id(p.peer_id)


func _open_ui_local() -> void:
	var sheet := UIManager.find_window(&"inventory") as InventoryWindow
	if sheet != null and sheet.is_open and sheet.storage_container() == self:
		return
	if sheet != null:
		sheet.open_storage(self)
	if sheet == null or not sheet.is_open or sheet.storage_container() != self:
		# The window could not come up here: do not hold the trays open.
		storage_window_closed()


## Local: open this chest's storage window as E on it does (the crosshair
## was on a socket of an already open tray, [method Player.open_storage_at_aim]).
## The host decides.
func request_window() -> void:
	if NetUtil.is_server(self):
		_on_interacted(UIManager.local_player)
	else:
		_rpc_request_window.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_window() -> void:
	if NetUtil.is_server(self):
		_on_interacted(_find_player(multiplayer.get_remote_sender_id()))


## Local: this chest's storage window closed on this peer, any way (Esc, RMB,
## walking off, death, a car; [method InventoryWindow._on_before_close]).
func storage_window_closed() -> void:
	if NetUtil.is_server(self):
		_drop_viewer(_local_peer())
	else:
		_rpc_window_closed.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_window_closed() -> void:
	if NetUtil.is_server(self):
		_drop_viewer(multiplayer.get_remote_sender_id())


## Server: [param peer] closed the window; the last one out shuts the trays.
## A peer that never opened it through this chest changes nothing.
func _drop_viewer(peer: int) -> void:
	if _viewers.erase(peer) and _viewers.is_empty():
		server_set_open(false)


## Server: slide every tray out ([param open]) or back, on every peer.
func server_set_open(open: bool) -> void:
	if not NetUtil.is_server(self):
		return
	if multiplayer.multiplayer_peer == null or not is_inside_tree():
		_set_open(open)
	else:
		_rpc_open.rpc(open)


## [param snap]: jump to the end pose (a late joiner's first state).
func _set_open(open: bool, snap: bool = false) -> void:
	var changed := open != _open
	_open = open
	for i in _tray_open.size():
		_tray_open[i] = open
		if snap:
			_amounts[i] = 1.0 if open else 0.0
	if snap:
		_apply_pose()
	set_physics_process(true)
	if changed and not snap and is_inside_tree():
		Sfx.play_at(&"ui_open" if open else &"ui_click", self, -12.0, 1.1 if open else 0.9)


@rpc("any_peer", "call_local", "reliable")
func _rpc_open(open: bool) -> void:
	if NetUtil.from_server(self):
		_set_open(open)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_open_please() -> void:
	if NetUtil.is_server(self):
		_rpc_open_state.rpc_id(multiplayer.get_remote_sender_id(), _open)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_open_state(open: bool) -> void:
	if NetUtil.from_server(self):
		_set_open(open, true)


## One [StorageVolume] per tray, riding the tray mesh.
func _build_trays() -> void:
	_amounts.resize(_shelves.size())
	_tray_open.resize(_shelves.size())
	for i in _shelves.size():
		_tray_open[i] = _open
		_amounts[i] = 1.0 if _open else 0.0
		var shelf := _shelves[i]
		var box := _tray_box(shelf)
		if shelf.get_node_or_null(^"TrayStorage") == null:
			var volume := StorageVolume.new()
			volume.name = "TrayStorage"
			volume.size = Vector3(
				maxf(box.size.x - TRAY_WALL * 2.0, 0.1),
				maxf(box.size.y - TRAY_FLOOR, 0.06),
				maxf(box.size.z - TRAY_WALL * 2.0, 0.1))
			volume.open_faces = StorageVolume.Face.TOP
			volume.entry_margin = 0.12
			volume.position = box.get_center() + Vector3.UP * TRAY_FLOOR * 0.5
			volume.open_check = is_tray_open.bind(i)
			# Jerry cans, kits and boxes go on shelves and in cabinets instead.
			volume.drawer = true
			shelf.add_child(volume)


## Tray mesh box in the tray node's own space.
func _tray_box(shelf: Node3D) -> AABB:
	var mi := shelf as MeshInstance3D
	if mi == null or mi.mesh == null:
		mi = shelf.find_child("*", true, false) as MeshInstance3D
	if mi == null or mi.mesh == null:
		return AABB(Vector3(-0.6, -0.1, -0.3), Vector3(1.2, 0.2, 0.6))
	if mi == shelf:
		return mi.mesh.get_aabb()
	return _xform_to(mi, shelf) * mi.mesh.get_aabb()


# Saves: the trays only stand open while a window is up, so the open state is
# not saved. Saves from before 0.14.18 carry a `trays` list (each tray opened
# on its own): it is ignored, the chest loads shut, and every tray's props
# come back in that tray's volume ([method StorageContainer._physical_load]),
# all of them in the one storage window.


func reset_for_new_game() -> void:
	super.reset_for_new_game()
	_viewers.clear()
	_open = false
	for i in _tray_open.size():
		_tray_open[i] = false
		_amounts[i] = 0.0
	_apply_pose()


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


func _bind_shelves() -> void:
	_shelves.clear()
	_rest.clear()
	_distances.clear()
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return
	var named: Array[Node3D] = []
	var meshes: Array[MeshInstance3D] = []
	var nodes: Array[Node] = model.find_children("*", "Node3D", true, false)
	for node: Node in nodes:
		var piece := node as Node3D
		if piece == null:
			continue
		if piece is MeshInstance3D and (piece as MeshInstance3D).mesh != null:
			meshes.append(piece as MeshInstance3D)
		if _is_shelf_name(String(piece.name)):
			named.append(piece)
	var chosen: Array[Node3D] = named
	if chosen.is_empty():
		chosen = _shelves_from_meshes(meshes)
	for shelf: Node3D in chosen:
		# Slid in physics ticks: drawn interpolated (see PhysicsUtil).
		PhysicsUtil.interpolate(shelf)
		_shelves.append(shelf)
		_rest.append(shelf.transform)
		_distances.append(_open_distance(shelf))
	_bind_shares()


## [member _shares] by tray height: the lowest tray the first of
## [constant SLIDE_SHARES], the next one up the second...
func _bind_shares() -> void:
	var order: Array[int] = []
	var heights: Array[float] = []
	for i in _shelves.size():
		order.append(i)
		heights.append((_xform_to(_shelves[i], self) * _tray_box(_shelves[i])).get_center().y)
	order.sort_custom(func(a: int, b: int) -> bool: return heights[a] < heights[b])
	_shares.resize(_shelves.size())
	for rank in order.size():
		_shares[order[rank]] = SLIDE_SHARES[mini(rank, SLIDE_SHARES.size() - 1)]


func _is_shelf_name(node_name: String) -> bool:
	var key := node_name.to_lower().replace(".", "_")
	return key.ends_with("_001") or key.ends_with("_002") or key.ends_with("_003")


func _shelves_from_meshes(meshes: Array[MeshInstance3D]) -> Array[Node3D]:
	var found: Array[Node3D] = []
	if meshes.size() < 2:
		return found
	var body: MeshInstance3D = meshes[0]
	var best := -1.0
	for mi: MeshInstance3D in meshes:
		var vol := mi.mesh.get_aabb().get_volume()
		if vol > best:
			best = vol
			body = mi
	for mi: MeshInstance3D in meshes:
		if mi == body:
			continue
		found.append(mi)
	return found


func _open_distance(shelf: Node3D) -> float:
	var mi := shelf as MeshInstance3D
	if mi == null or mi.mesh == null:
		var nested := shelf.find_child("*", true, false)
		mi = nested as MeshInstance3D
	if mi == null or mi.mesh == null:
		return 0.42
	return maxf(mi.mesh.get_aabb().size.z, 0.12) * OPEN_RATIO


func _apply_pose() -> void:
	for i in _shelves.size():
		var xf := _rest[i]
		var amount := _amounts[i] if i < _amounts.size() else 0.0
		if amount > 0.0001:
			# Eased in and out: a quick, smooth slide that settles softly.
			var eased := amount * amount * (3.0 - 2.0 * amount)
			xf.origin += Vector3(0.0, 0.0, 1.0) * _distances[i] * tray_share(i) * eased
		_shelves[i].transform = xf
	# Stowed props ride the parts: their volumes must see this move now.
	_wake_storage()


func _model_aabb() -> AABB:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return AABB(Vector3(-0.7, 0.0, -0.33), Vector3(1.4, 0.8, 0.66))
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
		return AABB(Vector3(-0.7, 0.0, -0.33), Vector3(1.4, 0.8, 0.66))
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
	box.size = aabb.size.max(Vector3(0.4, 0.5, 0.3))
	col.shape = box
	col.position = aabb.get_center()
	add_child(col)


func _fit_interact_shape(aabb: AABB) -> void:
	if interactable == null:
		return
	var shape_node := interactable.get_node_or_null(^"Shape") as CollisionShape3D
	if shape_node == null:
		shape_node = CollisionShape3D.new()
		shape_node.name = "Shape"
		interactable.add_child(shape_node)
	var box := shape_node.shape as BoxShape3D
	if box == null:
		box = BoxShape3D.new()
		shape_node.shape = box
	box.size = aabb.size + Vector3(0.2, 0.16, 0.24)
	shape_node.position = aabb.get_center()


## Server: the inventory key at the chest runs its one E ([NearbyStorage]).
func _key_open_for(p: Player) -> void:
	_on_interacted(p)
