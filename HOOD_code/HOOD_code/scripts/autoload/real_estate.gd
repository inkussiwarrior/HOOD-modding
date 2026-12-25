extends Node

## Autoload: RealEstate
##
## Puts the household's flats and buildings ([HeistCatalog.REAL_ESTATE]) into
## the city. Every peer runs this off [member GameState.owned_properties]:
##   - the flat (or the whole building) loses its furniture
##     ([BuildingInterior.set_flat_owned]) so the crew can decorate it,
##   - [ApartmentZone] boxes cover its rooms so build mode works there,
##   - a fuse box sits by each bought flat's entry door, live on its own
##     ([CircuitNet] floods power out of it),
##   - a name plate with the buyer's name sits by each entry door, hall side.
##   - wall paint the crew bought shows on their walls ([WallTint]).
## Garages (kind `garage`) are cleared the same way (the starter crib keeps
## its fit-out): their doors open for the owners, and the zone, fuse box and
## plate go where the scene's markers say.
## Shops the crew bought ([method Turf.shop_bought]) get the garage's fuse box
## at their scene's `PowerSpot` marker ([method _sync_shops]).
## Node names are fixed (`Owned_<id>/Power<n>/OutputFuseBox`) so wires saved
## against the fuse boxes find them again on load. A purchase plays the REAL ESTATE PURCHASED
## card for everyone ([EstateCinematicWindow]) and sets a GPS pin to the new
## place ([method track]); the pin clears once you step inside.

signal purchased(id: StringName)
## Owned properties were (re)applied to the city.
signal applied
signal tracking_changed
## Every peer: the household sold [param id] for [param total] (listing refund
## plus what was left inside, [param count] things).
signal sold(id: StringName, total: int, count: int)
## Local: the host's answer to [method request_sale_quote].
signal sale_quoted(id: StringName, quote: Dictionary)

const HOLDER_PREFIX := "Owned_"
## Listing kind of a hand-built garage (no flats: bought whole).
const GARAGE := &"garage"
const SIGN_COLOR := Color(0.36, 0.86, 0.56)
## Owner name plate by a flat's door: face size (m), centre height, the
## doorway's half width in kit units and the gap past it, wall piece inset
## (kit units), and the largest letter size.
const PLATE_SIZE := Vector2(0.42, 0.13)
const PLATE_GARAGE_SIZE := Vector2(1.1, 0.3)
const PLATE_HEIGHT := 1.62
const PLATE_DOOR_HALF := 0.92
const PLATE_DOOR_GAP := 0.24
const PLATE_WALL_INSET := 0.1
const PLATE_PIXEL := 0.0022
const PLATE_BRASS := Color(0.66, 0.53, 0.28)
const PLATE_RIM := Color(0.16, 0.12, 0.08)
const PLATE_INK := Color(0.1, 0.07, 0.04)
const BREAKER_SCENE := "res://assets/Furniture/ApartmentFurniturePSX/props/breakerBox.glb"
## Wall-side offset of the fuse box from the door's centre line.
const KIT_SIDE_INSET := 0.34
const KIT_WALL_GAP := 0.1

var _queued := false
var _shops_queued := false
var _port_mat: StandardMaterial3D
## Property id -> the building its doors carry ([method _door_building]).
var _by_door: Dictionary = {}
## Local only: the owned property the GPS pin points at, or &"".
var _tracked: StringName = &""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	GameState.state_synced.connect(queue_apply)
	# A new world asks for the sync itself (WorldRuntime._enter_tree): a
	# node_added hook ran script for every node added anywhere, all session.
	# Turf is a later autoload.
	_hook_turf.call_deferred()


## Owned shops' fuse boxes follow every Turf change (a purchase, a load, a
## wiped household), on every peer.
func _hook_turf() -> void:
	if Turf != null and not Turf.turf_changed.is_connected(_queue_shops):
		Turf.turf_changed.connect(_queue_shops)


func _queue_shops() -> void:
	if _shops_queued:
		return
	_shops_queued = true
	_shops_deferred.call_deferred()


func _shops_deferred() -> void:
	_shops_queued = false
	_sync_shops()


func queue_apply() -> void:
	if _queued:
		return
	_queued = true
	_apply_deferred.call_deferred()


func _apply_deferred() -> void:
	_queued = false
	apply_now()


# --------------------------------------------------------------------------
# Catalog
# --------------------------------------------------------------------------

## Flats, buildings and garages with a place in the city (no HQ): the live
## world's rows ([method HeistCatalog.real_estate_rows]).
func listings() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Dictionary in HeistCatalog.real_estate_rows():
		if not String(row.get("building", "")).is_empty():
			out.append(row)
	return out


## [param id] is a listing of the live world whose place resolves: its
## building (or, for Kastel HQ, the drop-off yard) is on this map. The planner
## hides the rest and [method GameState.try_buy_property] refuses them.
func on_map(id: StringName) -> bool:
	var entry := row(id)
	if entry.is_empty():
		return false
	if String(entry.get("building", "")).is_empty():
		var socket := StringName(entry.get("socket", &""))
		return socket == &"" or QuestSocket.first_of(socket, get_tree()) != null
	return property_building(id) != null


## The garage listing whose building holds [param node] (a door of a copy of
## a garage scene listed under its own id on this world), or &"". Garage
## scenes give their doors their first copy's id; [SwingDoor] asks here when
## that listing lives in another building.
func listing_holding(node: Node) -> StringName:
	for entry: Dictionary in listings():
		if StringName(entry.get("kind", &"")) != GARAGE:
			continue
		var id := StringName(entry.get("id", &""))
		var b := property_building(id)
		if b != null and b.is_ancestor_of(node):
			return id
	return &""


func row(id: StringName) -> Dictionary:
	return HeistCatalog.property(id)


func kind_of(id: StringName) -> StringName:
	return StringName(row(id).get("kind", &""))


## "" when [param id] may be bought, else why not.
func purchase_blocker(id: StringName) -> String:
	var gate := Unlocks.lock_reason(UnlockCatalog.PLANNER_REAL_ESTATE)
	if not gate.is_empty():
		return gate
	var entry := row(id)
	if entry.is_empty() or kind_of(id) != &"flat":
		return ""
	for other: Dictionary in listings():
		if StringName(other.get("kind", &"")) == &"building" \
				and String(other.get("building", "")) == String(entry.get("building", "")) \
				and GameState.owns_property(StringName(other.get("id", &""))):
			return "The family already owns that whole building."
	return ""


## Owned flat count and whole buildings, for territory weight.
func owned_listings() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry: Dictionary in listings():
		if GameState.owns_property(StringName(entry.get("id", &""))):
			out.append(entry)
	return out


## [param building_name] under the city's `Buildings` folders (every one, in
## tree order: districts may each have their own). A name holding `/` is
## tried first as a path from the world root, then by its last part. When
## several buildings share the name, the one whose doors carry
## [param property_id] wins. Then any [BuildingInterior] by that name. Last
## resort for the always-owned starter rows (the crib) on a map whose building
## has another node name (a City Builder map places `players_garage.tscn` as
## `players_garage`): the one building whose doors carry [param property_id]
## ([method _door_building]). Buyable listings never take that path, so copies
## of a listing's scene keep the default map's rules.
func building_node(building_name: String, property_id: StringName = &"") -> BuildingInterior:
	var world := WorldRuntime.current
	if world == null or building_name.is_empty():
		return null
	var found := _named_building(world, building_name, property_id)
	if found == null and property_id != &"" and bool(row(property_id).get("owned", false)):
		found = _door_building(world, property_id)
	return found


func _named_building(world: WorldRuntime, building_name: String, property_id: StringName) -> BuildingInterior:
	if building_name.contains("/"):
		var at := world.get_node_or_null(NodePath(building_name)) as BuildingInterior
		if at != null:
			return at
		building_name = building_name.get_file()
	var hits: Array[BuildingInterior] = []
	for holder: Node in world.nodes_named("Buildings"):
		var b := holder.get_node_or_null(building_name) as BuildingInterior
		if b != null:
			hits.append(b)
	if hits.is_empty() and world.is_inside_tree():
		for node: Node in world.get_tree().get_nodes_in_group(BuildingInterior.GROUP):
			if node.name == StringName(building_name) and world.is_ancestor_of(node):
				hits.append(node as BuildingInterior)
	if hits.is_empty():
		return null
	if property_id != &"" and hits.size() > 1:
		for b: BuildingInterior in hits:
			if _doors_carry(b, property_id):
				return b
	return hits[0]


## The one [BuildingInterior] holding doors that carry [param property_id]
## (cached per id while it stays in the world). Null when no building or
## several do (a listing id shared by copies of one scene stays unresolved).
func _door_building(world: WorldRuntime, property_id: StringName) -> BuildingInterior:
	var cached: Variant = _by_door.get(property_id)
	if is_instance_valid(cached) and (cached as Node).is_inside_tree() and world.is_ancestor_of(cached):
		return cached as BuildingInterior
	_by_door.erase(property_id)
	if not world.is_inside_tree():
		return null
	var found: BuildingInterior = null
	for door: Node in world.get_tree().get_nodes_in_group(&"swing_door"):
		if StringName(door.get(&"property_id")) != property_id or not world.is_ancestor_of(door):
			continue
		var up := door.get_parent()
		while up != null and up != world and not (up is BuildingInterior):
			up = up.get_parent()
		if not (up is BuildingInterior) or up == found:
			continue
		if found != null:
			return null
		found = up as BuildingInterior
	if found != null:
		_by_door[property_id] = found
	return found


## True when a door inside [param b] belongs to [param property_id].
func _doors_carry(b: BuildingInterior, property_id: StringName) -> bool:
	if not b.is_inside_tree():
		return false
	for door: Node in b.get_tree().get_nodes_in_group(&"swing_door"):
		if b.is_ancestor_of(door) and StringName(door.get(&"property_id")) == property_id:
			return true
	return false


func property_building(id: StringName) -> BuildingInterior:
	return building_node(String(row(id).get("building", "")), id)


## Middle of the flat (or building), world space. ZERO when not loaded.
func property_center(id: StringName) -> Vector3:
	var b := property_building(id)
	if b == null:
		return Vector3.ZERO
	if kind_of(id) == &"flat":
		var pts := b.apartment_points(int(row(id).get("apt", 0)))
		if not pts.is_empty():
			var sum := Vector3.ZERO
			for p: Vector3 in pts:
				sum += p
			return sum / pts.size() + Vector3.UP * 1.2
	return b.to_global((b.interior_min + b.interior_max) * 0.5)


## World AABB of the building that holds [param id], for the cinematic.
func property_bounds(id: StringName) -> AABB:
	var b := property_building(id)
	if b == null:
		return AABB()
	var box := AABB(b.interior_min, b.interior_max - b.interior_min)
	return b.global_transform * box


# --------------------------------------------------------------------------
# Purchase card
# --------------------------------------------------------------------------

## Server, after [method GameState.try_buy_property] took the money.
func announce_purchase(id: StringName) -> void:
	if multiplayer.multiplayer_peer != null and multiplayer.is_server():
		_rpc_purchased.rpc(id)
	_on_purchased(id)


@rpc("authority", "call_remote", "reliable")
func _rpc_purchased(id: StringName) -> void:
	_on_purchased(id)


func _on_purchased(id: StringName) -> void:
	apply_now()
	track(id)
	purchased.emit(id)
	if Turf != null:
		Turf.refresh_control()


# --------------------------------------------------------------------------
# Selling (planner SELL, [method GameState.try_sell_property])
# --------------------------------------------------------------------------

## "" when the household may sell [param id], else why not. Kastel HQ and the
## crib (`owned` rows) are never for sale: the crew wakes up, respawns and
## plans there. Shops are bought through [Turf] and are not sold here.
func sale_blocker(id: StringName) -> String:
	var gate := Unlocks.lock_reason(UnlockCatalog.PLANNER_REAL_ESTATE)
	if not gate.is_empty():
		return gate
	var entry := row(id)
	if entry.is_empty():
		return "Unknown property."
	if id == GameState.HQ_PROPERTY or HeistCatalog.starter_properties().has(id):
		# TRANSLATORS: SELL refused on Kastel HQ or the crib.
		return "The Family's place. Not for sale."
	if not GameState.owns_property(id):
		return "That place isn't ours."
	if Turf != null and Turf.event_kind() == &"raid" and Turf.event_shop() == id:
		return "Not while it's being raided."
	if _vehicle_inside(id):
		return "Get the car out first."
	return clear_blocker(id)


## A loose stack worth this much at the fence ([method item_value]) counts as
## a valuable and keeps the place off the market.
const VALUABLE_LOOSE_VALUE := 100


## Host: "" when nothing of the crew's that matters is still inside [param id],
## else "Clear your apartment first (N left inside)." (building / garage
## wording for those). Blocks on every placed piece (anything put up in build
## mode, with whatever it holds) and every loose valuable ([method
## is_valuable_pickup]); cheap loose junk doesn't block and is still sold
## with the place ([method server_clear_for_sale]). [param stuff] is a
## [method _contents] already taken.
func clear_blocker(id: StringName, stuff: Dictionary = {}) -> String:
	if stuff.is_empty():
		stuff = _contents(id)
	var left := (stuff["props"] as Array).size()
	for pickup: ItemPickup in stuff["pickups"]:
		if is_valuable_pickup(pickup):
			left += 1
	if left <= 0:
		return ""
	match kind_of(id):
		&"building":
			# TRANSLATORS: SELL refused on an owned building; %d = placed pieces and valuables still in it.
			return "Clear your building first (%d left inside)." % left
		GARAGE:
			# TRANSLATORS: SELL refused on an owned garage; %d = placed pieces and valuables still in it.
			return "Clear your garage first (%d left inside)." % left
	# TRANSLATORS: SELL refused on an owned flat; %d = placed pieces and valuables still in it.
	return "Clear your apartment first (%d left inside)." % left


## A loose item that keeps a place from selling: cash and money bags,
## VALUABLE goods (product, weed, parcels), anything illegal, a buildable or
## carry-only piece lying about (a printer, a pot), or a stack worth
## [constant VALUABLE_LOOSE_VALUE] or more.
static func is_valuable_pickup(pickup: ItemPickup) -> bool:
	if pickup == null:
		return false
	if pickup.is_money_bag() or pickup.item_id == GameState.CASH_ID:
		return true
	var item := ItemDB.get_item(pickup.item_id)
	if item == null:
		return false
	if item.category == ItemData.Category.VALUABLE or item.illegal or item.is_placeable() \
			or item.is_carry_only():
		return true
	return item_value(pickup.item_id, pickup.count) >= VALUABLE_LOOSE_VALUE


## [param at] (world) lies inside [param id]: its flat's rooms, or anywhere
## in the building / garage hollow.
func holds(id: StringName, at: Vector3) -> bool:
	var b := property_building(id)
	if b == null:
		return false
	if kind_of(id) == &"flat":
		return b.apartment_at(at) == int(row(id).get("apt", 0))
	return b.holds_point(at)


func _vehicle_inside(id: StringName) -> bool:
	if not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car != null and car.is_inside_tree() and holds(id, car.global_position + Vector3.UP * 0.5):
			return true
	return false


## Host: what the sale would pay on top of the listing refund:
## `{refund, value, count, blocker}` (count: pieces and loose items left
## inside; blocker: [method sale_blocker]).
func sale_quote(id: StringName) -> Dictionary:
	var stuff := _contents(id)
	var blocker := sale_blocker(id)
	return {"refund": HeistCatalog.resale_price(id), "value": int(stuff["value"]),
		"count": (stuff["props"] as Array).size() + (stuff["pickups"] as Array).size(),
		"blocker": blocker}


## Host: takes everything the crew left in [param id] off the map before it
## goes back on the market and returns `{value, count}`, paid into the family
## bank by the caller. [method clear_blocker] already refused the sale while
## placed pieces or valuables were inside, so this normally sweeps cheap
## loose items only; whatever it takes fetches its fence price ([method
## item_value]; cash at face value); cables come back to [param seller].
func server_clear_for_sale(id: StringName, seller: int = 0) -> Dictionary:
	var stuff := _contents(id)
	if not multiplayer.is_server():
		return {"value": 0, "count": 0}
	for node: Node3D in stuff["props"]:
		if not is_instance_valid(node):
			continue
		CircuitNet.server_refund_links_of(node, seller)
		WorldRuntime.despawn_placed(node)
	for pickup: ItemPickup in stuff["pickups"]:
		if not is_instance_valid(pickup):
			continue
		if pickup.has_meta(&"cargo_hold"):
			var hold: Variant = pickup.get_meta(&"cargo_hold")
			if is_instance_valid(hold) and hold is Node and (hold as Node).has_method(&"release"):
				(hold as Node).call(&"release", pickup)
		pickup.set(&"_collected", true)
		pickup.queue_free()
	var b := property_building(id)
	var holder := b.get_node_or_null(NodePath(HOLDER_PREFIX + String(id))) if b != null else null
	if holder != null:
		# Cables into the fuse box by the door.
		CircuitNet.server_refund_links_of(holder, seller)
	return {"value": int(stuff["value"]),
		"count": (stuff["props"] as Array).size() + (stuff["pickups"] as Array).size()}


## Everything the crew left in [param id]: `{props, pickups, value}`. Spawned
## placed pieces only (a map's own props stay with the building), loose
## items not in anyone's hands and not shop goods.
func _contents(id: StringName) -> Dictionary:
	var props: Array[Node3D] = []
	var pickups: Array[ItemPickup] = []
	var value := 0
	var world := WorldRuntime.current
	if world == null or property_building(id) == null or not is_inside_tree():
		return {"props": props, "pickups": pickups, "value": 0}
	for node: Node in get_tree().get_nodes_in_group(PlacedProp.GROUP):
		var prop := node as Node3D
		if prop == null or not prop.is_inside_tree() or prop.is_queued_for_deletion() or world.props_root == null \
				or not world.props_root.is_ancestor_of(prop) or prop.has_meta(&"build_ghost"):
			continue
		if not holds(id, BuildController.zone_point(prop) + Vector3.UP * 0.1):
			continue
		props.append(prop)
		value += item_value(StringName(prop.get_meta(&"prop_item_id", &"")), 1)
		value += _held_value(prop)
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var pickup := node as ItemPickup
		if pickup == null or not pickup.is_inside_tree() or pickup.is_queued_for_deletion() \
				or pickup.net_carried_by != 0 or pickup.unpaid != "" or pickup.item_id == &"" \
				or pickup.count <= 0 or bool(pickup.get(&"_collected")):
			continue
		if not holds(id, pickup.global_position + Vector3.UP * 0.1):
			continue
		pickups.append(pickup)
		value += pickup.money_value() if pickup.is_money_bag() \
			else item_value(pickup.item_id, pickup.count)
	return {"props": props, "pickups": pickups, "value": value}


## What a placed piece holds that is not a loose item in the room: a
## container's bag slots, a printer's plates and cash, a pot's soil.
func _held_value(prop: Node3D) -> int:
	var value := 0
	var container := prop as StorageContainer
	if container != null and container.inventory != null:
		var bag := container.inventory
		for i in bag.slots.size():
			if not bag.is_slot_empty(i):
				value += item_value(bag.slot_id(i), bag.slot_count_at(i))
	var rack := prop as MoneyPrinterRack
	if rack != null:
		for i in rack.slot_count():
			value += item_value(rack.item_at(i), 1) + int(floor(rack.pocket_at(i)))
	if prop.has_method(&"quick_pickup_refund"):
		var extra: Dictionary = prop.call(&"quick_pickup_refund")
		for key: Variant in extra:
			value += item_value(StringName(key), int(extra[key]))
	return value


## What [param count] of [param item_id] fetch when the crew sells a place
## with them inside: cash at face value, anything else its fence price (the
## item's sell value times the household's sell bonus).
static func item_value(item_id: StringName, count: int) -> int:
	if item_id == &"" or count <= 0:
		return 0
	if item_id == GameState.CASH_ID:
		return count
	var item := ItemDB.get_item(item_id)
	if item == null:
		return 0
	return roundi(float(item.sell_value) * GameState.sell_multiplier() * count)


## Host: every peer drops the place from the city and hears the sale.
func announce_sale(id: StringName, total: int, count: int) -> void:
	if multiplayer.multiplayer_peer != null and multiplayer.is_server():
		_rpc_sold.rpc(id, total, count)
	_on_sold(id, total, count)


@rpc("authority", "call_remote", "reliable")
func _rpc_sold(id: StringName, total: int, count: int) -> void:
	_on_sold(id, total, count)


func _on_sold(id: StringName, total: int, count: int) -> void:
	apply_now()
	if _tracked == id:
		_tracked = &""
		tracking_changed.emit()
	sold.emit(id, total, count)
	if Turf != null:
		Turf.refresh_control()
	if UIManager != null:
		UIManager.toast("Sold %s: %s to the family bank." % [String(row(id).get("name", "it")),
			GameState.format_money(total)], UIManager.ToastKind.GOOD)


## Local: ask the host what selling [param id] pays; [signal sale_quoted]
## answers (at once on the host).
func request_sale_quote(id: StringName) -> void:
	if NetUtil.is_server(self):
		sale_quoted.emit(id, sale_quote(id))
		return
	_rpc_quote_please.rpc_id(1, id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_quote_please(id: StringName) -> void:
	if not multiplayer.is_server():
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer > 0:
		_rpc_quote.rpc_id(peer, id, sale_quote(id))


@rpc("authority", "call_remote", "reliable")
func _rpc_quote(id: StringName, quote: Dictionary) -> void:
	sale_quoted.emit(id, quote)


# --------------------------------------------------------------------------
# GPS pin (local)
# --------------------------------------------------------------------------

func tracked() -> StringName:
	return _tracked


## Points the GPS pin at an owned property; &"" (or the same id) clears it.
func track(id: StringName) -> void:
	var next := &"" if id == _tracked or not GameState.owns_property(id) else id
	if next == _tracked:
		return
	_tracked = next
	tracking_changed.emit()


## The flat's entry door, where its GPS pin sits (the building's middle for a whole
## building), world space. ZERO when the building isn't loaded.
func entrance_position(id: StringName) -> Vector3:
	var b := property_building(id)
	if b == null:
		return Vector3.ZERO
	if kind_of(id) != &"flat":
		return property_center(id)
	var apt := int(row(id).get("apt", 0))
	var doors := b.apartment_doors(apt)
	if doors.is_empty():
		return property_center(id)
	# On the flat's door panel (a generated door's origin is its cell's centre).
	return WorldWaypointLayer.anchor_of(doors[0])


## Flat [param apt]'s entry: `door` (the swing door), `hall` (standing spot
## outside it), `inside` (the flat's cell behind it), world space. Empty when
## the flat has no door.
func flat_entry(b: BuildingInterior, apt: int) -> Dictionary:
	if b == null:
		return {}
	var doors := b.apartment_doors(apt)
	if doors.is_empty():
		return {}
	var inward := _door_inward(b, apt, doors[0])
	if inward == Vector3.ZERO:
		return {}
	# Generated doors share their cell's centre: stand off the doorway itself.
	var gap: Vector3 = doors[0].call(&"passage_center") if doors[0].has_method(&"passage_center") \
		else doors[0].global_position
	var inside := b.apartment_door_inside(apt, doors[0])
	var hall := gap - (b.global_basis * inward).normalized() * 1.1
	hall.y = inside.y
	return {"door": doors[0], "hall": hall, "inside": inside}


## A bought garage's way in, same shape as [method flat_entry]: its side
## door (the narrowest door carrying [param id]), `hall` outside it.
func garage_entry(b: BuildingInterior, id: StringName) -> Dictionary:
	if b == null:
		return {}
	var best: Node3D = null
	for node: Node in b.find_children("*", "Node3D", true, false):
		if not node.has_method(&"passage_center") or StringName(node.get("property_id")) != id:
			continue
		if best == null or float(node.call(&"passage_half_width")) < float(best.call(&"passage_half_width")):
			best = node as Node3D
	if best == null:
		return {}
	var gap: Vector3 = best.call(&"passage_center")
	var normal: Vector3 = best.call(&"passage_normal")
	normal.y = 0.0
	normal = normal.normalized()
	# Outside is the side that is not in the hall.
	var out := normal if not b.holds_point(gap + normal * 1.1) else -normal
	var hall := gap + out * 1.1
	hall.y = b.to_global(Vector3(0.0, b.interior_min.y, 0.0)).y
	return {"door": best, "hall": hall, "inside": gap - out * 1.5}


## Merged into [method QuestLog.active_waypoints].
func active_waypoints() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _tracked == &"":
		return out
	if not GameState.owns_property(_tracked):
		_tracked = &""
		tracking_changed.emit()
		return out
	if _local_inside(_tracked):
		_tracked = &""
		tracking_changed.emit()
		UIManager.toast("You're home.", UIManager.ToastKind.GOOD, 2.2)
		return out
	var at := entrance_position(_tracked)
	if at == Vector3.ZERO:
		return out
	out.append({"id": &"estate_gps", "label": "Yours: %s" % String(row(_tracked).get("name", "Property")),
		"world": at, "color": SIGN_COLOR})
	return out


func _local_inside(id: StringName) -> bool:
	if not is_instance_valid(UIManager.local_player):
		return false
	var player := UIManager.local_player as Node3D
	var b := property_building(id)
	if player == null or b == null:
		return false
	if kind_of(id) != &"flat":
		var local := b.to_local(player.global_position)
		return local == local.clamp(b.interior_min, b.interior_max)
	return b.apartment_at(player.global_position + Vector3.UP * 0.5) == int(row(id).get("apt", 0))


# --------------------------------------------------------------------------
# City sync
# --------------------------------------------------------------------------

func apply_now() -> void:
	if WorldRuntime.current == null or not WorldRuntime.current.is_inside_tree():
		return
	var want: Dictionary = {}   ## BuildingInterior -> { apt: property id }
	for entry: Dictionary in listings():
		var id := StringName(entry.get("id", &""))
		var b := building_node(String(entry.get("building", "")), id)
		if b == null:
			continue
		if StringName(entry.get("kind", &"")) == GARAGE:
			_sync_garage(b, id)
			continue
		if not want.has(b):
			want[b] = {}
		if GameState.owns_property(id):
			var apt := -1 if StringName(entry.get("kind", &"")) == &"building" else int(entry.get("apt", 0))
			(want[b] as Dictionary)[apt] = id
	for b: BuildingInterior in want:
		_sync_building(b, want[b])
	_sync_shops()
	WallTint.apply_all()
	applied.emit()


func _sync_building(b: BuildingInterior, owned: Dictionary) -> void:
	for apt: int in b.owned_flats():
		if not owned.has(apt):
			b.set_flat_owned(apt, false)
	for apt: int in owned:
		if not b.owned_flats().has(apt):
			b.set_flat_owned(apt, true)
	var keep: Dictionary = {}
	for apt: int in owned:
		keep[HOLDER_PREFIX + String(owned[apt])] = true
	for child: Node in b.get_children():
		if String(child.name).begins_with(HOLDER_PREFIX) and not keep.has(String(child.name)):
			b.remove_child(child)
			child.queue_free()
	if b.apartment_count() == 0:
		return
	for apt: int in owned:
		var holder_name := HOLDER_PREFIX + String(owned[apt])
		var holder := b.get_node_or_null(NodePath(holder_name))
		if holder == null:
			_build_holder(b, holder_name, StringName(owned[apt]), apt)
		else:
			_refresh_plates(holder, StringName(owned[apt]))


func _build_holder(b: BuildingInterior, holder_name: String, id: StringName, apt: int) -> void:
	var holder := Node3D.new()
	holder.name = holder_name
	var flats: Array[int] = []
	if apt < 0:
		for i in b.apartment_count():
			flats.append(i)
		holder.add_child(_zone("Building", id,  # NO_TRANSLATE
			(b.interior_min + b.interior_max) * 0.5, b.interior_max - b.interior_min))
	else:
		flats.append(apt)
	var storey_h := b.storey_floor_y(1) - b.storey_floor_y(0) if b.storey_count() > 1 \
		else b.interior_max.y - b.interior_min.y
	var cell := b.cell_size()
	for i: int in flats:
		if apt >= 0:
			var n := 0
			for p: Vector3 in b.apartment_local_cells(i):
				holder.add_child(_zone("Room%d" % n, id,
					p + Vector3.UP * storey_h * 0.5, Vector3(cell.x, storey_h - 0.1, cell.z)))
				n += 1
		var kit := _fuse_kit(b, i)
		if kit != null:
			holder.add_child(kit)
		var plate := _door_plate(b, i, id)
		if plate != null:
			holder.add_child(plate)
	b.add_child(holder)


## Owning a garage opens its doors (they carry the property id), clears its
## fit-out like a bought flat's ([method BuildingInterior.set_flat_owned] -1:
## furniture, clutter, rugs and paintings go; walls, doors, lights, lot lines
## stay), adds a build zone over the hall, the fuse box at its `PowerSpot`
## marker and a name plate at `SignSpot`. A starter garage (the crib, `owned`
## in the catalog) keeps its fit-out: the crew wakes up and sleeps there.
func _sync_garage(b: BuildingInterior, id: StringName) -> void:
	var holder_name := HOLDER_PREFIX + String(id)
	var holder := b.get_node_or_null(NodePath(holder_name))
	b.set_flat_owned(-1, GameState.owns_property(id) and not bool(row(id).get("owned", false)))
	if not GameState.owns_property(id):
		if holder != null:
			b.remove_child(holder)
			holder.queue_free()
		return
	if holder != null:
		_refresh_plates(holder, id)
		return
	holder = Node3D.new()
	holder.name = holder_name
	holder.add_child(_zone("Garage", id,
		(b.interior_min + b.interior_max) * 0.5, b.interior_max - b.interior_min))
	var inner := b.get_node_or_null(^"PowerSpot") as Node3D
	if inner != null:
		holder.add_child(_garage_kit(inner.transform))
	var spot := b.get_node_or_null(^"SignSpot") as Node3D
	if spot != null:
		holder.add_child(_name_plate("PlateGarage", GameState.property_owner(id),
			spot.transform, PLATE_GARAGE_SIZE))
	b.add_child(holder)


## Bought shops: the garage's fuse box ([method _garage_kit]) at the shop
## scene's `PowerSpot` marker, as `Owned_<shop id>/Power0/OutputFuseBox` in the
## shop's interior ([method Stores.interior_of]: a scene placed twice, like the
## gas station, gets it only in the copy whose shopkeeper is that shop's).
## A shop that is not the crew's has none: a wiped household's goes, and its
## links with it ([method CircuitNet.drop_node]). Every peer; also from
## [method apply_now], so a loaded save's wires find the box.
func _sync_shops() -> void:
	if WorldRuntime.current == null or not WorldRuntime.current.is_inside_tree() or Turf == null:
		return
	for entry: Dictionary in TurfCatalog.businesses():
		var id := StringName(entry["id"])
		var b := Stores.interior_of(id)
		if b == null:
			continue
		var holder_name := HOLDER_PREFIX + String(id)
		var holder := b.get_node_or_null(NodePath(holder_name))
		var spot := b.get_node_or_null(^"PowerSpot") as Node3D
		if not Stores.owned(id) or spot == null:
			if holder != null:
				b.remove_child(holder)
				holder.queue_free()
			continue
		if holder != null:
			continue
		holder = Node3D.new()
		holder.name = holder_name
		holder.add_child(_garage_kit(spot.transform))
		b.add_child(holder)


func _zone(zone_name: String, id: StringName, center: Vector3, size: Vector3) -> ApartmentZone:
	var zone := ApartmentZone.new()
	zone.name = zone_name
	zone.property_id = id
	zone.position = center
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box := BoxShape3D.new()
	box.size = size.abs()
	shape.shape = box
	zone.add_child(shape)
	return zone


# --------------------------------------------------------------------------
# Fuse kit
# --------------------------------------------------------------------------

## A flat's fuse box against the wall inside, beside its entry door, live on
## its own. Building-local.
func _fuse_kit(b: BuildingInterior, apt: int) -> Node3D:
	var doors := b.apartment_doors(apt)
	if doors.is_empty():
		return null
	var door := doors[0]
	var inside := b.to_local(b.apartment_door_inside(apt, door))
	var cell := b.cell_size()
	var inward := _door_inward(b, apt, door)
	if inward == Vector3.ZERO:
		return null
	var x_axis := absf(inward.x) > absf(inward.z)
	var half_depth := (cell.x if x_axis else cell.z) * 0.5
	var half_width := (cell.z if x_axis else cell.x) * 0.5
	var wall := inside - inward * half_depth
	var basis := Basis(Vector3.UP.cross(inward), Vector3.UP, inward)
	var kit := Node3D.new()
	kit.name = "Power%d" % apt
	kit.transform = Transform3D(basis, Vector3(wall.x, inside.y, wall.z))
	var side := maxf(half_width - KIT_SIDE_INSET, 0.75)
	kit.add_child(_fixture("OutputFuseBox", &"fuse_out", BREAKER_SCENE,
		Vector3(-side, 1.25, KIT_WALL_GAP), Basis(Vector3.UP, -PI * 0.5), Vector3(-0.06, 0.0, 0.2)))
	return kit


## Garage fuse box on the inside wall at [param inner] (+Z into the hall,
## origin at the wall's foot). Building-local.
func _garage_kit(inner: Transform3D) -> Node3D:
	var kit := Node3D.new()
	kit.name = "Power0"
	kit.transform = inner
	kit.add_child(_fixture("OutputFuseBox", &"fuse_out", BREAKER_SCENE,
		Vector3(0.0, 1.25, KIT_WALL_GAP), Basis(Vector3.UP, -PI * 0.5), Vector3(-0.06, 0.0, 0.2)))
	return kit


## Flat-ward horizontal unit vector through [param door], building-local.
## ZERO when it can't be told.
func _door_inward(b: BuildingInterior, apt: int, door: Node3D) -> Vector3:
	var inside := b.to_local(b.apartment_door_inside(apt, door))
	var door_l := b.to_local(door.global_position)
	# The door sits on a cell centre, inside the flat or in the hall outside.
	var to_in := Vector3(inside.x - door_l.x, 0.0, inside.z - door_l.z)
	if to_in.length() > 0.5:
		return to_in.normalized()
	var fwd := b.global_basis.inverse() * (-door.global_basis.z)
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return Vector3.ZERO
	fwd = fwd.normalized()
	var cell := b.cell_size()
	var reach := cell.x if absf(fwd.x) > absf(fwd.z) else cell.z
	var probe := b.to_global(door_l + fwd * reach + Vector3.UP * 0.5)
	return -fwd if b.apartment_at(probe) != apt else fwd


## Name plate on the hall wall beside a flat's entry door: a small brass
## plate with the owner's name ([method GameState.property_owner]) cut in
## dark letters, at eye height on the side of the door toward the hall
## cell's middle. Building-local.
func _door_plate(b: BuildingInterior, apt: int, id: StringName) -> Node3D:
	var doors := b.apartment_doors(apt)
	if doors.is_empty():
		return null
	var door := doors[0]
	var inward := _door_inward(b, apt, door)
	if inward == Vector3.ZERO:
		return null
	var inside := b.to_local(b.apartment_door_inside(apt, door))
	var cell := b.cell_size()
	var x_axis := absf(inward.x) > absf(inward.z)
	var depth := cell.x if x_axis else cell.z
	var width := cell.z if x_axis else cell.x
	# The shared wall's line, then out to the hall-side wall piece's face
	# (kit pieces stand 0.1 inside their cell, light switches 0.012 off it).
	var edge := inside - inward * depth * 0.5
	var face := edge - inward * (PLATE_WALL_INSET * depth / BuildingInterior.CELL + 0.012)
	var along := Vector3.UP.cross(inward)
	var door_l := b.to_local(door.global_position)
	var off := (door_l - edge).dot(along)
	var side := -signf(off) if absf(off) > 0.05 else 1.0
	var reach := PLATE_DOOR_HALF * width / BuildingInterior.CELL + PLATE_DOOR_GAP
	var at := face + along * (off + side * reach)
	at.y = inside.y + PLATE_HEIGHT
	return _name_plate("Plate%d" % apt, GameState.property_owner(id),
		Transform3D(Basis(along * -1.0, Vector3.UP, -inward), at))


## Brass plate, dark rim and the name, facing +Z of [param xf].
func _name_plate(node_name: String, owner_name: String, xf: Transform3D,
		size: Vector2 = PLATE_SIZE) -> Node3D:
	var plate := Node3D.new()
	plate.name = node_name
	plate.transform = xf
	var rim := MeshInstance3D.new()
	rim.name = "Rim"
	var rim_box := BoxMesh.new()
	rim_box.size = Vector3(size.x + 0.04, size.y + 0.04, 0.012)
	rim.mesh = rim_box
	rim.material_override = RetroStyle.material(PLATE_RIM, RetroStyle.TextureKind.METAL)
	rim.position.z = 0.006
	plate.add_child(rim)
	var face := MeshInstance3D.new()
	face.name = "Face"
	var face_box := BoxMesh.new()
	face_box.size = Vector3(size.x, size.y, 0.008)
	face.mesh = face_box
	face.material_override = RetroStyle.material(PLATE_BRASS, RetroStyle.TextureKind.METAL)
	face.position.z = 0.016
	plate.add_child(face)
	var label := Label3D.new()
	label.name = "Name"
	label.font = UITheme.font_title()
	label.font_size = 32
	label.outline_size = 0
	label.modulate = PLATE_INK
	label.shaded = true
	label.double_sided = false
	label.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	label.position.z = 0.0215
	plate.add_child(label)
	_set_plate_name(plate, owner_name, size)
	return plate


## Writes [param owner_name] on [param plate], shrunk to fit its face.
func _set_plate_name(plate: Node3D, owner_name: String, size: Vector2 = PLATE_SIZE) -> void:
	var label := plate.get_node_or_null(^"Name") as Label3D
	if label == null:
		return
	var text := owner_name.strip_edges().to_upper()
	if text.is_empty():
		text = "KASTEL"
	label.text = text
	var font := label.font if label.font != null else ThemeDB.fallback_font
	var px := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size)
	var fit := minf((size.x - 0.06) / maxf(px.x, 1.0), (size.y * 0.62) / maxf(px.y, 1.0))
	label.pixel_size = minf(fit, PLATE_PIXEL)


## Owner names can arrive after the plate (a save load, a late join).
func _refresh_plates(holder: Node, id: StringName) -> void:
	var who := GameState.property_owner(id)
	for child: Node in holder.get_children():
		if child is Node3D and String(child.name).begins_with("Plate"):
			var label := child.get_node_or_null(^"Name") as Label3D
			if label != null and label.text != who.to_upper():
				var size := PLATE_GARAGE_SIZE if String(child.name) == "PlateGarage" else PLATE_SIZE
				_set_plate_name(child as Node3D, who, size)



func _fixture(node_name: String, kind: StringName, scene_path: String, at: Vector3,
		model_basis: Basis, port_at: Vector3) -> CircuitNode:
	var node := CircuitNode.new()
	node.name = node_name
	node.kind = kind
	node.port_count = 1
	node.item_id = &""
	node.world_fixture = true
	node.position = at
	var res := load(scene_path) as PackedScene
	var model: Node3D = res.instantiate() as Node3D if res != null else null
	if model != null:
		model.name = "Model"
		model.transform = Transform3D(model_basis, Vector3.ZERO)
		node.add_child(model)
	var port := Marker3D.new()
	port.name = "Port"
	port.position = port_at
	var lamp := MeshInstance3D.new()
	lamp.name = "Lamp"
	var cube := BoxMesh.new()
	cube.size = Vector3(0.09, 0.09, 0.09)
	cube.material = _lamp_material()
	lamp.mesh = cube
	port.add_child(lamp)
	node.add_child(port)
	return node


func _lamp_material() -> StandardMaterial3D:
	if _port_mat == null:
		_port_mat = StandardMaterial3D.new()
		_port_mat.albedo_color = Color(0.95, 0.62, 0.22)
		_port_mat.emission_enabled = true
		_port_mat.emission = Color(0.95, 0.5, 0.15)
		_port_mat.emission_energy_multiplier = 0.9
	return _port_mat
