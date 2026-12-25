@tool
class_name SaleCounter
extends Area3D

## The shop counter: unpaid goods ([member ItemPickup.unpaid]) set down inside
## this box are rung up when you talk to the vendor ("Buy Items [$...]").
## Size the `Shape` child over the counter top. Shops without one use a small
## zone in front of their vendor ([Stores]).

const GROUP := &"sale_counter"

## Business id, same as the shop's [StoreShelf]s.
@export var business: StringName = &""
## The shopkeeper. Empty: the Turf vendor of [member business].
@export var vendor_path: NodePath


func _ready() -> void:
	if vendor_path.is_empty():
		var claimed := BuildingInterior.claim_business(self, business)
		if claimed != business:
			business = claimed
	collision_layer = 0
	collision_mask = ItemPickup.BODY_LAYER
	monitorable = false
	monitoring = not Engine.is_editor_hint()
	if not Engine.is_editor_hint():
		add_to_group(GROUP)


func vendor() -> Node3D:
	if not vendor_path.is_empty():
		var node := get_node_or_null(vendor_path) as Node3D
		if node != null:
			return node
	return Turf.vendor_node(business) if Turf != null else null


## Unpaid pickups from [member business] lying on the counter.
func unpaid_pickups() -> Array[ItemPickup]:
	var out: Array[ItemPickup] = []
	for body: Node3D in get_overlapping_bodies():
		var pickup := body as ItemPickup
		if pickup != null and pickup.unpaid == String(business) and not pickup.is_hand_proxy():
			out.append(pickup)
	return out
