class_name StorageContainer
extends StaticBody3D

## Shared chest/fridge/drawer. Holds a small inventory anyone in reach can use.
##
## [member physical] containers (drawers, cabinets, fridges) hold real props in
## [StorageVolume] children instead: E opens the doors and you put things in
## by hand. Their Inventory node only survives to migrate old saves.

const REACH := 4.0

@export var slot_count: int = 12
@export var refund_item_id: StringName = &"fridge"
@export var storage_label: String = "Storage"
## Real props inside [StorageVolume] children instead of the slot window.
@export var physical: bool = false
## Map-placed physical storage rolls [HouseLoot] of this kind the first time
## it is opened in a save (&"house", &"kitchen", &"fridge"; empty: never).
@export var house_loot: StringName = &"house"
## Map-placed physical storage: fixed items put inside, one pickup per entry
## (repeat an id for more), the first time it is opened in a save, instead of
## the [member house_loot] roll (the PlayersGarage fridge's food).
@export var first_open_stock: PackedStringArray = PackedStringArray()

@onready var inventory: Inventory = $Inventory
@onready var interactable: Interactable = $Interactable

## Server: item rows waiting for the volumes to exist (save, migration, stock).
var _pending_rows: Array = []
## Server: per-volume saved props waiting for the volumes to exist.
var _pending_volumes: Array = []
## Server: this save has already rolled the house loot.
var _loot_rolled := false
## [method storage_volumes], rebuilt after [method volumes_changed].
var _volumes: Array[StorageVolume] = []
var _volumes_dirty := true


func _ready() -> void:
	add_to_group(&"placed_prop")
	if not physical:
		add_to_group(&"storage")
	set_meta(&"prop_item_id", refund_item_id)
	collision_layer = 16
	collision_mask = 0
	if inventory != null:
		inventory.shared = true
		inventory.slot_count = slot_count
		inventory._ensure_size(slot_count)
		if has_meta(&"save_state"):
			apply_save_state(get_meta(&"save_state"))
		else:
			_fill_starter()
	_build_visuals()
	if interactable != null:
		interactable.display_name = storage_label
		interactable.verb = "Open"
		interactable.opens_window = &"" if physical else &"inventory"
		interactable.visual_root_path = ^".."
		interactable.max_distance = 2.8
		if not interactable.interacted.is_connected(_on_interacted):
			interactable.interacted.connect(_on_interacted)
	if physical:
		_flush_pending.call_deferred()
	elif inventory != null and not inventory.changed.is_connected(_on_slots_changed):
		inventory.changed.connect(_on_slots_changed)
	SaveGame.mark_dirty(self)


## Save state ([SavePropCache]): gone from the tree, gone from the save.
## Subclasses that override this call super.
func _exit_tree() -> void:
	SaveGame.mark_dirty(self)


func _on_slots_changed() -> void:
	SaveGame.mark_dirty(self)


# --------------------------------------------------------------------------
# Physical storage
# --------------------------------------------------------------------------

func storage_volumes() -> Array[StorageVolume]:
	# Cached: the autosave asks every container (300+ on the map) and a tree
	# scan each was ~15 us, a third of the save's scene-prop capture.
	if _volumes_dirty:
		_volumes_dirty = false
		_volumes.clear()
		for node: Node in find_children("*", "Area3D", true, false):
			if node is StorageVolume:
				_volumes.append(node as StorageVolume)
	return _volumes.duplicate()


## A [StorageVolume] entered or left somewhere under this node.
func volumes_changed() -> void:
	_volumes_dirty = true


## Volumes idle while shut; a moving door or drawer wakes them for this tick.
func _wake_storage() -> void:
	for volume: StorageVolume in storage_volumes():
		volume.wake()


## Server: put [param rows] (`{id|item, count}`) in as real pickups, first
## volume with a free cell first.
func stow_rows(rows: Array) -> void:
	if not NetUtil.is_server(self):
		return
	var volumes := storage_volumes()
	if volumes.is_empty():
		return
	for row: Variant in rows:
		var target: StorageVolume = volumes[0]
		for volume: StorageVolume in volumes:
			if volume.has_space():
				target = volume
				break
		target.restore_from_save([row])


## Server: the first time map-placed furniture is opened in a save, a few
## random [HouseLoot] items turn up inside (money, food, materials), or its
## [member first_open_stock]. Call it right after a door or drawer opens.
## Player-built furniture stays empty. The `loot` save flag keeps it to once.
func roll_house_loot() -> void:
	if not NetUtil.is_server(self) or not physical or _loot_rolled:
		return
	_loot_rolled = true
	SaveGame.mark_dirty(self)
	if has_meta(&"build_ghost"):
		return
	if WorldRuntime.current != null and get_parent() == WorldRuntime.current.props_root:
		return
	if not first_open_stock.is_empty():
		var rows: Array = []
		for id: String in first_open_stock:
			rows.append({"id": id, "count": 1})
		stow_rows(rows)
		return
	if house_loot == &"":
		return
	var volumes := storage_volumes()
	if volumes.is_empty():
		return
	for row: Variant in HouseLoot.roll(house_loot, clampi(volumes.size() + 1, 2, 4)):
		var open: Array[StorageVolume] = []
		for volume: StorageVolume in volumes:
			if volume.has_space():
				open.append(volume)
		if open.is_empty():
			return
		open.pick_random().restore_from_save([row])


func _flush_pending() -> void:
	if not NetUtil.is_server(self) or not is_inside_tree():
		_pending_rows.clear()
		_pending_volumes.clear()
		return
	var volumes := storage_volumes()
	if not _pending_volumes.is_empty():
		for volume: StorageVolume in volumes:
			volume.clear_stowed()
		for i in mini(_pending_volumes.size(), volumes.size()):
			volumes[i].restore_from_save(_pending_volumes[i])
		_pending_volumes.clear()
	if not _pending_rows.is_empty():
		var rows := _pending_rows.duplicate()
		_pending_rows.clear()
		stow_rows(rows)
	for volume: StorageVolume in volumes:
		volume.catch_overlaps()


func _physical_save() -> Dictionary:
	var volumes: Array = []
	for volume: StorageVolume in storage_volumes():
		volumes.append(volume.to_save_array())
	return {"volumes": volumes, "loot": _loot_rolled}


func _physical_load(row: Dictionary) -> void:
	if not NetUtil.is_server(self):
		return
	var saved: Variant = row.get("volumes", null)
	_loot_rolled = bool(row.get("loot", false))
	if typeof(saved) == TYPE_ARRAY:
		_pending_volumes = (saved as Array).duplicate(true)
	if inventory != null and row.has("slots"):
		# Saved before storage went physical: the slot list becomes props.
		for slot: Variant in row.get("slots", []):
			if typeof(slot) == TYPE_DICTIONARY and not (slot as Dictionary).is_empty():
				_pending_rows.append(slot)
	if is_node_ready():
		_flush_pending.call_deferred()


## Starting contents for a fresh container. Map storage starts empty;
## [Dumpster] overrides this with scrap.
func _fill_starter() -> void:
	pass


func reset_for_new_game() -> void:
	SaveGame.mark_dirty(self)
	if not NetUtil.is_server(self) or inventory == null:
		return
	_loot_rolled = false
	inventory.clear()
	if physical:
		for volume: StorageVolume in storage_volumes():
			volume.clear_stowed()
	_fill_starter()
	if physical:
		_flush_pending.call_deferred()


func _build_visuals() -> void:
	pass


func _add_box(node_name: String, size: Vector3, pos: Vector3, color: Color,
		kind: RetroStyle.TextureKind) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = RetroStyle.material(color, kind)
	add_child(mi)
	return mi


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null:
		return
	if NetUtil.is_server(self) and QuestLog != null:
		QuestLog.note_event(&"storage_searched", {"at": global_position})
	if p.is_local:
		_open_ui_local()
	else:
		_open_ui.rpc_id(p.peer_id)


@rpc("any_peer", "call_remote", "reliable")
func _open_ui() -> void:
	if not NetUtil.from_server(self):
		return
	_open_ui_local()


func _open_ui_local() -> void:
	InventoryWindow.open_loot(self)


func open_for_local_player() -> void:
	_open_ui_local()


func spill_contents() -> void:
	if not NetUtil.is_server(self) or inventory == null:
		return
	for volume: StorageVolume in storage_volumes():
		volume.spill_contents()
	for i in inventory.slots.size():
		if inventory.is_slot_empty(i):
			continue
		WorldRuntime.spawn_pickup(inventory.slot_id(i), inventory.slot_count_at(i),
			global_position + Vector3.UP * 0.9)
		inventory.set_slot(i, &"", 0)


func request_exchange(from_container: bool, from_index: int, to_container: bool,
		to_index: int) -> void:
	if NetUtil.is_server(self):
		_server_exchange(_local_peer(), from_container, from_index, to_container, to_index)
	else:
		_rpc_exchange.rpc_id(1, from_container, from_index, to_container, to_index)


func request_move(from_container: bool, index: int) -> void:
	if NetUtil.is_server(self):
		_server_move(_local_peer(), from_container, index)
	else:
		_rpc_move.rpc_id(1, from_container, index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_exchange(from_container: bool, from_index: int, to_container: bool,
		to_index: int) -> void:
	if multiplayer.is_server():
		_server_exchange(multiplayer.get_remote_sender_id(), from_container,
			from_index, to_container, to_index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_move(from_container: bool, index: int) -> void:
	if multiplayer.is_server():
		_server_move(multiplayer.get_remote_sender_id(), from_container, index)


## Server: [param peer] may split a stack in this chest's window (MMB,
## [method Inventory.request_split]): the same reach as moving one.
func allows_split(peer: int) -> bool:
	return _in_reach(_find_player(peer))


func _server_exchange(peer: int, from_container: bool, from_index: int,
		to_container: bool, to_index: int) -> void:
	var player := _find_player(peer)
	if player == null:
		return
	if not _in_reach(player):
		_reject(peer, "Too far.")
		return
	var src := inventory if from_container else player.inventory
	var dst := inventory if to_container else player.inventory
	# Across the panes (either way): on top of the same item first
	# ([method Inventory.drop_across]); a swap or a move inside one pane as before.
	if from_container != to_container:
		if not Inventory.drop_across(src, from_index, dst, to_index, from_container):
			_reject(peer, "No space left.")
		return
	Inventory.exchange_slots(src, from_index, dst, to_index)


func _server_move(peer: int, from_container: bool, index: int) -> void:
	var player := _find_player(peer)
	if player == null:
		return
	if not _in_reach(player):
		_reject(peer, "Too far.")
		return
	var src := inventory if from_container else player.inventory
	var dst := player.inventory if from_container else inventory
	if src.is_slot_empty(index):
		return
	# Either way: on top of the same item first, then a free slot (into the
	# bag: the pockets before the quick slots).
	if Inventory.quick_move(src, index, dst, from_container) == 0:
		_reject(peer, "No space left.")


func _in_reach(player: Player) -> bool:
	if player == null:
		return false
	var limit := REACH
	if interactable != null:
		limit = maxf(limit, interactable.max_distance)
	# Dumpsters are long: origin-to-player distance fails at the ends even
	# though you can still open the lid. Measure to the hull instead.
	return _surface_distance(player.global_position) <= limit + 0.75


func _surface_distance(world: Vector3) -> float:
	var shape_node := get_node_or_null(^"Shape") as CollisionShape3D
	if shape_node == null or shape_node.shape == null:
		return global_position.distance_to(world)
	var local := shape_node.to_local(world)
	var closest := _closest_in_shape(shape_node.shape, local)
	return shape_node.to_global(closest).distance_to(world)


func _closest_in_shape(shape: Shape3D, local: Vector3) -> Vector3:
	if shape is BoxShape3D:
		var half := (shape as BoxShape3D).size * 0.5
		return Vector3(
			clampf(local.x, -half.x, half.x),
			clampf(local.y, -half.y, half.y),
			clampf(local.z, -half.z, half.z))
	if shape is SphereShape3D:
		var r := (shape as SphereShape3D).radius
		if local.length_squared() <= r * r:
			return local
		return local.normalized() * r
	return Vector3.ZERO


func _local_peer() -> int:
	var local := UIManager.local_player as Player
	if local != null:
		return local.peer_id
	return 1


func _find_player(peer: int) -> Player:
	var local := UIManager.local_player as Player
	var found := NetUtil.player_for_peer(peer)
	if found != null:
		return found
	if local != null and (local.peer_id == peer or peer <= 1):
		return local
	return null


func _reject(peer: int, reason: String) -> void:
	if peer <= 1:
		UIManager.toast(reason, UIManager.ToastKind.ERROR)
	else:
		_notify_rejected.rpc_id(peer, reason)


@rpc("any_peer", "call_remote", "reliable")
func _notify_rejected(reason: String) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(reason, UIManager.ToastKind.ERROR)


func to_save_state() -> Dictionary:
	if physical:
		return _physical_save()
	if inventory == null:
		return {}
	return {"slots": inventory.to_save_array()}


func apply_save_state(data: Variant) -> void:
	SaveGame.mark_dirty(self)
	if inventory == null or typeof(data) != TYPE_DICTIONARY:
		return
	if physical:
		_physical_load(data as Dictionary)
		return
	inventory.from_save_array((data as Dictionary).get("slots", []))


# --------------------------------------------------------------------------
# Inventory key ([NearbyStorage]): the storage window of the piece the player
# stands at, opened as E opens it
# --------------------------------------------------------------------------

## Server: how often key viewers who left, died, got in a car or walked off
## are dropped (their window close never came).
const KEY_VIEWER_CHECK_SECONDS := 0.5

## Server: peers whose window here the inventory key opened -> true.
var _key_viewers: Dictionary = {}
var _key_check_armed := false
## Local: this peer's storage window on this piece came from the inventory key.
var _key_window := false


## The inventory key opens this piece's window when [param _player] stands at
## it ([NearbyStorage]): furniture storage. Loot-window pieces that should
## (the cash safe, the heist crate) override it.
func inventory_key_opens(_player: Node) -> bool:
	return physical and not has_meta(&"build_ghost")


## Local: the inventory key asks the host to open this piece for the local
## player ([method server_key_open]); a refusal opens the plain inventory.
func request_key_open() -> void:
	if NetUtil.is_server(self):
		if not server_key_open(UIManager.local_player as Player):
			_key_refused_local()
	else:
		_rpc_key_open.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_key_open() -> void:
	if not NetUtil.is_server(self):
		return
	var p := NetUtil.sender_player(self)
	if p == null:
		return
	if not server_key_open(p):
		_rpc_key_refused.rpc_id(p.peer_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_key_refused() -> void:
	if not NetUtil.from_server(self):
		return
	_key_refused_local()


## The host said no (walked off, a door in the way): the plain bag instead.
func _key_refused_local() -> void:
	var sheet := UIManager.find_window(&"inventory")
	if sheet != null and not sheet.is_open:
		UIManager.toggle_inventory()


## Server: [param p] pressed the inventory key at this piece. Same rules as
## E ([method NearbyStorage.server_allows]); false when refused.
func server_key_open(p: Player) -> bool:
	if not NetUtil.is_server(self) or not NearbyStorage.server_allows(p, self):
		return false
	_key_open_for(p)
	return true


## Server: open for [param p] as E does. Furniture: shut doors and drawers
## open ([method _key_open_parts]) and its window comes up beside the bag;
## they shut again with the last key window ([method _key_shut_parts]). A
## loot-window piece runs its E ([method _on_interacted]).
func _key_open_for(p: Player) -> void:
	if not physical:
		_on_interacted(p)
		return
	_key_viewers[p.peer_id] = true
	if _key_open_parts():
		roll_house_loot()
	_arm_key_check()
	if p.is_local:
		_key_window_local()
	else:
		_rpc_key_window.rpc_id(p.peer_id)


## Server, overridden: opens what is shut, as E would; true when it opened
## anything. Shelves with nothing to open return false.
func _key_open_parts() -> bool:
	return false


## Server, overridden: shuts what [method _key_open_parts] opened.
func _key_shut_parts() -> void:
	pass


## Server: a key window is up here (doors it opened do not shut themselves).
func has_key_viewers() -> bool:
	return not _key_viewers.is_empty()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_key_window() -> void:
	if not NetUtil.from_server(self):
		return
	_key_window_local()


## Local: the storage window on this piece beside the bag.
func _key_window_local() -> void:
	var sheet := UIManager.find_window(&"inventory") as InventoryWindow
	if sheet != null:
		sheet.open_storage(self)
	_key_window = true
	if sheet == null or not sheet.is_open or sheet.storage_container() != self:
		# The window could not come up here: do not hold the doors open.
		storage_window_closed()


## Local: this piece's storage window closed on this peer, any way
## ([method InventoryWindow._on_before_close]). Only a key window tells the host.
func storage_window_closed() -> void:
	if not _key_window:
		return
	_key_window = false
	if NetUtil.is_server(self):
		_key_drop_viewer(_local_peer())
	else:
		_rpc_key_window_closed.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_key_window_closed() -> void:
	if NetUtil.is_server(self):
		_key_drop_viewer(multiplayer.get_remote_sender_id())


## Server: [param peer]'s key window closed; the last one out shuts what the
## key opened.
func _key_drop_viewer(peer: int) -> void:
	if _key_viewers.erase(peer) and _key_viewers.is_empty():
		_key_shut_parts()


func _arm_key_check() -> void:
	if _key_check_armed or not is_inside_tree():
		return
	_key_check_armed = true
	get_tree().create_timer(KEY_VIEWER_CHECK_SECONDS, false, true).timeout.connect(_key_check_viewers)


## Server: drops key viewers who are gone, dead, in a car or out of reach.
func _key_check_viewers() -> void:
	_key_check_armed = false
	if _key_viewers.is_empty() or not is_inside_tree():
		return
	for peer: Variant in _key_viewers.keys():
		var p := _find_player(int(peer))
		if p == null or not NearbyStorage.body_free(p) or not _in_reach(p):
			_key_viewers.erase(peer)
	if _key_viewers.is_empty():
		_key_shut_parts()
	else:
		_arm_key_check()
