class_name CarDealerCatalog
extends RefCounted

## The car dealership: what the salesman ([CarDealerNpc]) sells, where he
## stands and where a bought car is parked. The catalog window
## ([CarDealerWindow]) and the host's sale both read this file.
##
## [b]The building[/b] only carries two markers (any scene, any place; move the
## building and they move with it):
## - a Marker3D in group [constant VENDOR_GROUP] behind the desk: the salesman
##   ([constant VENDOR_SCENE]) is put there on every peer when the world loads
##   ([method place_vendors]), facing the marker's -Z;
## - a Marker3D in group [constant DELIVERY_GROUP] out front: a bought car is
##   parked on it, nose toward the marker's -Z ([method deliver]).
##
## [b]Rows[/b] ([constant ROWS]): id, the car scene, the catalog name, price,
## a one-line blurb and a picture (512 x 288, rendered by
## `tools/capture.gd --feature=carpictures`). Speed, seats and storage are
## read from the car scene itself ([method stats]), so they never drift.
## Police cruisers are not for sale (siren, cop crew and police despawn rules
## ride on that body).

const VENDOR_GROUP := &"car_dealer_vendor_spot"
const DELIVERY_GROUP := &"car_dealer_delivery"
const VENDOR_SCENE := "res://scenes/npc/car_dealer_npc.tscn"
## Name of the salesman under his marker: the same on every peer.
const VENDOR_NAME := "CarDealer"
## Seller id: the salesman's archetype ([CardSellers]: a legit counter, card OK).
const SELLER := &"car_vendor"
## A delivery marker belongs to the nearest salesman within this range (m).
const DELIVERY_RANGE := 120.0
## The parking box checked clear before a sale: across, up, along (m), lifted
## [constant SPOT_LIFT] off the ground so the kerb and floor never count.
const SPOT_BOX := Vector3(3.4, 2.0, 6.4)
const SPOT_LIFT := 0.35
## What blocks the spot: players, NPCs, placed props, loose items, cars.
const SPOT_MASK := 2 | 4 | 16 | 64 | 128
const PICTURE_DIR := "res://assets/UI/CarDealer"

## A static var so mods sell cars here too (`hood.vehicles.add_to_dealer`); a
## mod row may carry its own `picture` (Texture2D).
static var ROWS: Array[Dictionary] = [
	{"id": &"basic_car", "scene": "res://scenes/vehicles/basic_car.tscn", "name": "Basic Car", "price": 2800,
		"glyph": &"taxi",
		"blurb": "Four doors, four seats, zero hurry. Starts every morning, which is more than most."},
	{"id": &"hatchback", "scene": "res://scenes/vehicles/hatchback.tscn", "name": "Hatchback", "price": 3600,
		"glyph": &"taxi",
		"blurb": "Two seats and a hatch. Parks anywhere, turns on a coin, fits one bad decision in the back."},
	{"id": &"usps_van", "scene": "res://scenes/vehicles/usps_van.tscn", "name": "Mail Van", "price": 4400,
		"glyph": &"truck",
		"blurb": "Retired off the mail route. Slow, square and plain white. Nobody remembers a mail van."},
	{"id": &"sedan", "scene": "res://scenes/vehicles/sedan.tscn", "name": "Sedan", "price": 7200,
		"glyph": &"taxi",
		"blurb": "Big engine, four seats, a trunk you could live in. The car your landlord drives."},
	{"id": &"sedan2", "scene": "res://scenes/vehicles/sedan2.tscn", "name": "Euro Sedan", "price": 7800,
		"glyph": &"taxi",
		"blurb": "Boxy, sensible, built like a fridge. Accountants love it and cops never look twice."},
	{"id": &"base_van", "scene": "res://scenes/vehicles/base_van.tscn", "name": "Van", "price": 9500,
		"glyph": &"truck",
		"blurb": "Four seats, a cargo bay and four-wheel drive. Moves couches, moves crews."},
]

const _VEHICLE_SCRIPT := "res://scripts/vehicles/vehicle.gd"

static var _stats_cache: Dictionary = {}


static func ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for row: Dictionary in ROWS:
		out.append(StringName(row["id"]))
	return out


## The row for [param id], or {} for anything not sold here.
static func row(id: StringName) -> Dictionary:
	for entry: Dictionary in ROWS:
		if StringName(entry["id"]) == id:
			return entry
	return {}


static func price(id: StringName) -> int:
	return int(row(id).get("price", 0))


## The row's picture (null until it is rendered).
static func picture(id: StringName) -> Texture2D:
	var own: Variant = row(id).get("picture")
	if own is Texture2D:
		return own
	var path := "%s/%s.png" % [PICTURE_DIR, id]
	return load(path) as Texture2D if ResourceLoader.exists(path) else null


## What the catalog shows for [param id], read from its car scene:
## top_kmh, accel (engine power per kg), seats, storage ("trunk", "cargo"
## or ""), awd.
static func stats(id: StringName) -> Dictionary:
	if _stats_cache.has(id):
		return _stats_cache[id]
	var entry := row(id)
	var out := {"top_kmh": 0, "accel": 0.0, "seats": 0, "storage": "", "awd": false}
	var packed := load(String(entry.get("scene", ""))) as PackedScene if not entry.is_empty() else null
	if packed == null:
		return out
	var script := load(_VEHICLE_SCRIPT) as Script
	var values := {&"mass": 1000.0}
	for key: StringName in [&"max_speed", &"engine_power", &"max_occupants", &"all_wheel_drive"]:
		values[key] = script.get_property_default_value(key) if script != null else null
	# A scene made from another car (a mod's variant) stores only what it
	# changes: read the base first, then each layer over it.
	var layers: Array[SceneState] = []
	var state := packed.get_state()
	while state != null and layers.size() < 8:
		layers.push_front(state)
		var base := state.get_node_instance(0) if state.get_node_count() > 0 else null
		state = base.get_state() if base != null else null
	for layer: SceneState in layers:
		for i in layer.get_node_property_count(0):
			var key := layer.get_node_property_name(0, i)
			if values.has(key):
				values[key] = layer.get_node_property_value(0, i)
		for i in layer.get_node_count():
			var node_name := String(layer.get_node_name(i))
			if node_name == "CargoBay":
				out["storage"] = "cargo"
			elif node_name == "TrunkStorage" and out["storage"] == "":
				out["storage"] = "trunk"
	var top := float(values[&"max_speed"] if values[&"max_speed"] != null else 24.0)
	# Same rule as the car: above 90 the export is already km/h.
	out["top_kmh"] = int(round(top * 3.6 if top <= 90.0 else top))
	out["accel"] = float(values[&"engine_power"] if values[&"engine_power"] != null else 0.0) \
		/ maxf(float(values[&"mass"]), 1.0)
	out["seats"] = int(values[&"max_occupants"] if values[&"max_occupants"] != null else 2)
	out["awd"] = bool(values[&"all_wheel_drive"]) if values[&"all_wheel_drive"] != null else false
	_stats_cache[id] = out
	return out


## Highest [method stats] value of [param key] across the catalog (bar scale).
static func best(key: String) -> float:
	var top := 0.0
	for id: StringName in ids():
		top = maxf(top, float(stats(id).get(key, 0.0)))
	return top


# --------------------------------------------------------------------------
# The building's markers
# --------------------------------------------------------------------------

## Every peer, as the world loads ([method WorldRuntime._ready], before
## [method NetInterest.adopt_placed]): a salesman on each
## [constant VENDOR_GROUP] marker that has none. He is a child of the marker
## with an owner, so he is map-placed like any shopkeeper in a scene (the
## same path on every peer, NetInterest hands him out by range, the
## [VendorGuard] keeps his post). A marker already holding a
## [CarDealerNpc] (instanced into the building by hand) is left alone.
static func place_vendors(world: Node) -> Array[Npc]:
	var made: Array[Npc] = []
	if world == null or not world.is_inside_tree():
		return made
	var packed := load(VENDOR_SCENE) as PackedScene
	if packed == null:
		return made
	for node: Node in world.get_tree().get_nodes_in_group(VENDOR_GROUP):
		var spot := node as Node3D
		if spot == null or not world.is_ancestor_of(spot) or _has_vendor(spot):
			continue
		var npc := packed.instantiate() as Npc
		if npc == null:
			continue
		npc.name = VENDOR_NAME
		spot.add_child(npc)
		npc.owner = spot.owner if spot.owner != null else world
		made.append(npc)
	return made


static func _has_vendor(spot: Node3D) -> bool:
	if spot.get_node_or_null(NodePath(VENDOR_NAME)) != null:
		return true
	for node: Node in spot.get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as CarDealerNpc
		if npc != null and npc.global_position.distance_to(spot.global_position) < 3.0:
			return true
	return false


## The delivery marker nearest [param vendor] (null: none in range).
static func delivery_for(vendor: Node3D) -> Node3D:
	if vendor == null or not vendor.is_inside_tree():
		return null
	var best_spot: Node3D = null
	var best_d := DELIVERY_RANGE
	for node: Node in vendor.get_tree().get_nodes_in_group(DELIVERY_GROUP):
		var spot := node as Node3D
		if spot == null or not spot.is_inside_tree():
			continue
		var d := spot.global_position.distance_to(vendor.global_position)
		if d < best_d:
			best_d = d
			best_spot = spot
	return best_spot


## The car's heading on [param spot]: its -Z, flat.
static func spot_nose(spot: Node3D) -> Vector3:
	var nose := -spot.global_basis.z
	nose.y = 0.0
	return nose.normalized() if nose.length_squared() > 0.0001 else Vector3.FORWARD


## True when nothing stands in the parking box on [param spot] ([constant SPOT_MASK]).
static func spot_clear(spot: Node3D) -> bool:
	if spot == null or not spot.is_inside_tree():
		return false
	var box := BoxShape3D.new()
	box.size = SPOT_BOX
	var nose := spot_nose(spot)
	var basis := Basis(Vector3.UP, atan2(nose.x, nose.z))
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.transform = Transform3D(basis, spot.global_position + Vector3.UP * (SPOT_LIFT + SPOT_BOX.y * 0.5))
	query.collision_mask = SPOT_MASK
	query.collide_with_areas = false
	query.collide_with_bodies = true
	return spot.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


## Host: [param id]'s car on [param spot], the household's: owned, unlocked,
## saved with the household. Null when the world cannot spawn it.
## [param buyer] / [param buyer_name]: who paid (an account id, never a peer
## id: [member Vehicle.net_buyer]).
static func deliver(id: StringName, spot: Node3D, buyer: String = "", buyer_name: String = "") -> Vehicle:
	var entry := row(id)
	if entry.is_empty() or spot == null:
		return null
	var nose := spot_nose(spot)
	var at := spot.global_position + Vector3.UP * 0.6
	var state := {"unlocked": true, "owned": true}
	if not buyer.is_empty():
		state["buyer"] = buyer
		state["buyer_name"] = buyer_name
	var car := WorldRuntime.spawn_saved_vehicle(String(entry["scene"]), at, atan2(nose.x, nose.z), -1,
		state) as Vehicle
	if car != null:
		# Bodies whose model faces the other way turn round before they settle.
		car.call_deferred(&"_face_along", nose)
	return car
