@tool
class_name StoreSpot
extends Marker3D

## Hand-placed anchor for an owned store ([Stores]). Drop one under a shop
## scene and move it in the editor to tweak where things happen:
##   VAN       the stock van parks here with its rear doors toward this
##             marker's -Z. Keep a 3 x 6 m clear patch on the street level,
##             off the traffic lanes. A map can override a shop scene's VAN
##             spot with its own (outside every shop scene, e.g. Brookhatten's
##             QuestSockets/StoreVans): [method find] lists map spots first,
##             and [Stores] parks on the first one nothing stands on.
##   ENTRANCE  customers appear and leave here (outside the door)
##   BROWSE    customers stop and look here (in front of a shelf)
##   EMPLOYEE  a hired employee waits here between deliveries, facing -Z
##             (optional: without one he stands by the store computer or
##             the shopkeeper, [method Stores.employee_stand])

const GROUP := &"store_spot"
## The stock van's body round its origin on the floor: the base van's
## measured bounds ([method CarMods.bounds], mirrors included), nose +Z.
const VAN_BODY := AABB(Vector3(-1.36, 0.0, -2.1), Vector3(2.72, 2.3, 5.1))
## [method van_blocker] starts this far over the floor: a 0.13 m kerb passes.
const VAN_LIFT := 0.3
## World, placed props, cars.
const VAN_BLOCKERS := 1 | 16 | 128

enum Kind { VAN, ENTRANCE, BROWSE, EMPLOYEE }

@export var business: StringName = &""
@export var kind: Kind = Kind.VAN:
	set(value):
		kind = value
		update_gizmos()


func _ready() -> void:
	var claimed := BuildingInterior.claim_business(self, business)
	if claimed != business:
		business = claimed
	add_to_group(GROUP)
	gizmo_extents = 1.4 if kind == Kind.VAN else 0.4


## [param business_id]'s spots of [param spot_kind], the map's own
## ([method is_map_spot]) before the shop scene's.
static func find(business_id: StringName, spot_kind: Kind, tree: SceneTree) -> Array[StoreSpot]:
	var out: Array[StoreSpot] = []
	if tree == null:
		return out
	var scene_spots: Array[StoreSpot] = []
	for node: Node in tree.get_nodes_in_group(GROUP):
		var spot := node as StoreSpot
		if spot != null and spot.business == business_id and spot.kind == spot_kind:
			if spot.is_map_spot():
				out.append(spot)
			else:
				scene_spots.append(spot)
	out.append_array(scene_spots)
	return out


## Placed by the map itself, outside every shop scene ([BuildingInterior]).
func is_map_spot() -> bool:
	var at := get_parent()
	while at != null:
		if at is BuildingInterior:
			return false
		at = at.get_parent()
	return true


## The first solid thing (world, prop, car) a stock van parked on [param xf]
## would stand in, else null. The box is [constant VAN_BODY] grown by
## [param room] all round, from [constant VAN_LIFT] over the floor under the
## spot. [param exclude]: bodies that do not count (the van itself).
static func van_blocker(space: PhysicsDirectSpaceState3D, xf: Transform3D, room: float = 0.0,
		exclude: Array[RID] = []) -> Object:
	if space == null:
		return null
	var floor_y := xf.origin.y
	var down := PhysicsRayQueryParameters3D.create(xf.origin + Vector3.UP * 1.5, xf.origin + Vector3.DOWN * 3.0, 1, exclude)
	var hit := space.intersect_ray(down)
	if not hit.is_empty():
		floor_y = (hit.position as Vector3).y
	var basis := Basis(Vector3.UP, xf.basis.get_euler().y)
	var box := BoxShape3D.new()
	box.size = VAN_BODY.size + Vector3(room * 2.0, -VAN_LIFT, room * 2.0)
	var probe := PhysicsShapeQueryParameters3D.new()
	probe.shape = box
	probe.collision_mask = VAN_BLOCKERS
	probe.exclude = exclude
	probe.transform = Transform3D(basis, Vector3(xf.origin.x, floor_y + VAN_LIFT + box.size.y * 0.5, xf.origin.z)
		+ basis * Vector3(VAN_BODY.get_center().x, 0.0, VAN_BODY.get_center().z))
	var hits := space.intersect_shape(probe, 1)
	return null if hits.is_empty() else (hits[0] as Dictionary).get("collider") as Object
