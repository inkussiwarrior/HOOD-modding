class_name PrinterTable
extends StaticBody3D

## A table that shows finished money printers, one on each `Sockets/PrinterSlot*`
## Marker3D. A marker's origin is where the printer's bottom rests and its
## -Z / +Z is the printer's long side; slots fill in name order, so list the
## ones on the table top before the stacked ones. Move, add or delete markers
## freely in the scene.
##
## Server: while its source bench ([ZakariaRack]; empty [member source_path]
## = Zakaria's own, [method ZakariaCatalog.find_rack]) holds finished printers
## and a slot is free, one leaves the bench's stock and lands on that slot as
## a real pickup (no despawn timer) for the crew to carry off. Pickups save
## like any other, so the table needs no save state of its own. The story's
## `printer_table` pin sits on whatever printer is still here
## ([method Story.printer_table_pin]).

const GROUP := &"printer_table"
const SOCKETS := ^"Sockets"
## Seconds between server checks (bench stock to slots).
const CHECK_SECONDS := 0.5
## A printer pickup's centre this close (m) to a slot's resting centre holds it.
const SLOT_RADIUS := 0.4
## Dropped this far over its resting height so it settles, not snaps in.
const DROP_GAP := 0.02
## Where Zakaria sets down the rack kit a full bag could not take
## ([method server_set_down]): a Marker3D at the table's root, outside
## [constant SOCKETS] so it is never a printer slot. Items go one after the
## other along its +X, each on whatever is under it (a printer still lying
## here, else the table top). Missing: over the first printer slot.
const KIT_SPOT := ^"KitSpot"
## Gap between set-down items along the kit spot's X (m).
const KIT_GAP := 0.32
## A loose pickup whose centre is this close to the table's origin along its
## local X and Z (m), and between the floor and [constant ON_TABLE_TOP] over
## it, lies on the table.
const ON_TABLE_HALF := Vector2(1.05, 0.75)
const ON_TABLE_TOP := 1.9

## The bench whose finished printers land here. Empty: Zakaria's.
@export var source_path: NodePath

var _wait := 0.0


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 16
	collision_mask = 0
	_wait = randf() * CHECK_SECONDS
	set_process(NetUtil.is_server(self))


func _process(delta: float) -> void:
	if not NetUtil.is_server(self):
		return
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = CHECK_SECONDS
	_keep_printers()
	_take_from_source(occupied_slots())


## The slot markers, in scene order.
func slots() -> Array[Marker3D]:
	var out: Array[Marker3D] = []
	var holder := get_node_or_null(SOCKETS)
	if holder == null:
		return out
	for child: Node in holder.get_children():
		if child is Marker3D:
			out.append(child as Marker3D)
	return out


## One bool per slot: a printer pickup rests on it.
func occupied_slots() -> Array[bool]:
	var markers := slots()
	var out: Array[bool] = []
	out.resize(markers.size())
	out.fill(false)
	for pickup: ItemPickup in printers_here():
		var i := _slot_of(pickup, markers)
		if i >= 0:
			out[i] = true
	return out


## Printer pickups resting on a slot, nobody holding them.
func printers_here() -> Array[ItemPickup]:
	var out: Array[ItemPickup] = []
	if not is_inside_tree():
		return out
	var markers := slots()
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var pickup := node as ItemPickup
		if pickup == null or pickup.is_queued_for_deletion() or pickup.net_carried_by != 0:
			continue
		if not MoneyPrinterCatalog.is_printer(pickup.item_id):
			continue
		if _slot_of(pickup, markers) >= 0:
			out.append(pickup)
	return out


func source() -> ZakariaRack:
	if not source_path.is_empty():
		return get_node_or_null(source_path) as ZakariaRack
	return ZakariaCatalog.find_rack(get_tree()) as ZakariaRack


func _slot_of(pickup: ItemPickup, markers: Array[Marker3D]) -> int:
	for i in markers.size():
		var rest := markers[i].global_position + markers[i].global_basis.y * pickup.drop_extent_y()
		if pickup.global_position.distance_to(rest) <= SLOT_RADIUS:
			return i
	return -1


## Server: finished printers on the bench move onto free slots.
func _take_from_source(taken: Array[bool]) -> void:
	if WorldRuntime.current == null or not taken.has(false):
		return
	var bench := source()
	if bench == null:
		return
	var markers := slots()
	for id: StringName in MoneyPrinterCatalog.printer_ids():
		while bench.stock_of(id) > 0:
			var free := taken.find(false)
			if free < 0:
				return
			var pickup := _spawn_on(markers[free], id)
			if pickup == null:
				return
			if not bench.take_stock(id, 1):
				pickup.queue_free()
				break
			taken[free] = true


func _spawn_on(marker: Marker3D, id: StringName) -> ItemPickup:
	var pickup := WorldRuntime.spawn_pickup(id, 1, marker.global_position + Vector3.UP * 0.3,
		Vector3.ZERO, -1, false) as ItemPickup
	if pickup == null:
		return null
	pickup.set_meta(&"quest_keep", true)
	pickup.global_basis = marker.global_basis.orthonormalized()
	pickup.global_position = marker.global_position \
		+ marker.global_basis.y * (pickup.drop_extent_y() + DROP_GAP)
	pickup.linear_velocity = Vector3.ZERO
	return pickup


## Server: printers waiting here never time out (a load drops the meta), nor
## does Zakaria's rack kit set down here ([method Story.zakaria_kit_ids]).
func _keep_printers() -> void:
	for pickup: ItemPickup in printers_here():
		if not pickup.has_meta(&"quest_keep"):
			pickup.set_meta(&"quest_keep", true)
	for pickup: ItemPickup in loose_here(Story.zakaria_kit_ids()):
		if not pickup.has_meta(&"quest_keep"):
			pickup.set_meta(&"quest_keep", true)


## Server: [param count] of [param item_id] set down on the table at the
## [param index]-th place along [constant KIT_SPOT] (on a printer lying there,
## else the table top), kept from timing out. Zakaria's rack talk uses it
## when the talker's bag is full ([method QuestLog.finish_talk] `overflow`).
## Null when the prop spawner is full.
func server_set_down(item_id: StringName, count: int, index: int = 0) -> ItemPickup:
	if not is_inside_tree():
		return null
	var marker := get_node_or_null(KIT_SPOT) as Node3D
	var base := marker.global_position if marker != null else global_position + global_basis.y * 0.832
	var along := (marker.global_basis.x if marker != null else global_basis.x).normalized()
	var spot := base + along * KIT_GAP * float(index)
	# World, placed props (this table) and loose items (a printer box here).
	var params := PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 1.0, spot - Vector3.UP * 0.5,
		1 | 16 | 64)
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	var rest: Vector3 = hit["position"] if not hit.is_empty() else spot
	var pickup := WorldRuntime.spawn_pickup(item_id, count, rest + Vector3.UP * 0.3,
		Vector3.ZERO, -1, false) as ItemPickup
	if pickup == null:
		return null
	pickup.set_meta(&"quest_keep", true)
	pickup.global_position = rest + Vector3.UP * (pickup.drop_extent_y() + DROP_GAP)
	pickup.linear_velocity = Vector3.ZERO
	pickup.reset_physics_interpolation()
	return pickup


## Loose pickups of [param ids] lying on the table (nobody holding them), in
## the order of [param ids]. Any peer.
func loose_here(ids: Array) -> Array[ItemPickup]:
	var out: Array[ItemPickup] = []
	if not is_inside_tree() or ids.is_empty():
		return out
	var found: Array[ItemPickup] = []
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var pickup := node as ItemPickup
		if pickup == null or pickup.is_queued_for_deletion() or pickup.net_carried_by != 0 \
				or pickup.is_hand_proxy() or not ids.has(pickup.item_id):
			continue
		if lies_on(pickup.global_position):
			found.append(pickup)
	for id: Variant in ids:
		for pickup: ItemPickup in found:
			if pickup.item_id == id:
				out.append(pickup)
	return out


## [param point] (a pickup's centre) lies on this table. Any peer.
func lies_on(point: Vector3) -> bool:
	var local := to_local(point)
	return absf(local.x) <= ON_TABLE_HALF.x and absf(local.z) <= ON_TABLE_HALF.y \
			and local.y >= 0.0 and local.y <= ON_TABLE_TOP
