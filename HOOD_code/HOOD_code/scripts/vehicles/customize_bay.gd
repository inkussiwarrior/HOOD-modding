class_name CustomizeBay
extends Marker3D

## A Car Pimp garage's customize bay (round contract A): a Marker3D in group
## [constant GROUP] where the car parks while it is customized, origin on the
## floor, the car's nose toward the marker's -Z. A child Area3D named
## `Trigger` (mask = vehicles) is the box a driven car enters; metadata
## `shop_name` is the UI title. Garage scenes may use a plain Marker3D with
## the group, the metadata and the Trigger; this script only adds the group.
## Everything that reads bays goes through the static helpers below.

const GROUP := &"car_customize_bay"
## Bay box when the bay has no Trigger shape: across, up, along (m).
const DEFAULT_BOX := Vector3(3.0, 2.0, 5.5)
## The host's purchase check allows this much more room round the box.
const SERVER_MARGIN := 1.5
const SHOP_NAME := "CAR PIMP"
## A car the household did not buy ([method Vehicle.is_owned]) drives onto a
## bay: this card shows instead of the customize view, and the host refuses
## its purchases ([method CarMods._server_buy]).
const NOT_OWNED_TEXT := "Only owned cars can be modified"


func _enter_tree() -> void:
	add_to_group(GROUP)


static func all(tree: SceneTree) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if tree == null:
		return out
	for node: Node in tree.get_nodes_in_group(GROUP):
		var bay := node as Node3D
		if bay != null and bay.is_inside_tree():
			out.append(bay)
	return out


## The bay whose box holds [param car]'s centre, or null. [param margin]
## grows the box on every side (the host's purchase check).
static func bay_holding(car: Node3D, margin: float = 0.0) -> Node3D:
	if car == null or not car.is_inside_tree():
		return null
	var at := car.global_position
	for bay: Node3D in all(car.get_tree()):
		if bay.global_position.distance_squared_to(at) > 100.0:
			continue
		if _box_holds(bay, at, margin):
			return bay
	return null


## UI title for [param bay].
static func shop_name(bay: Node) -> String:
	if bay != null and bay.has_meta(&"shop_name"):
		var text := String(bay.get_meta(&"shop_name")).strip_edges()
		if not text.is_empty():
			return text.to_upper()
	return SHOP_NAME


## Where [param car] stands in [param bay]: on the floor under the marker,
## nose toward the marker's -Z. Returns {pos, yaw} for [method Vehicle._apply_saved_pose].
static func park_pose(bay: Node3D, car: Vehicle) -> Dictionary:
	var at := bay.global_position
	var floor_y := at.y
	var space := bay.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 1.0, at + Vector3.DOWN * 2.0, 1)
	query.exclude = [car.get_rid()]
	var hit := space.intersect_ray(query)
	if not hit.is_empty():
		floor_y = (hit["position"] as Vector3).y
	var nose := -bay.global_basis.z
	nose.y = 0.0
	nose = nose.normalized() if nose.length_squared() > 0.0001 else Vector3.FORWARD
	var local_fwd: Vector3 = car.get(&"_forward")
	var yaw := atan2(nose.x, nose.z) - atan2(local_fwd.x, local_fwd.z)
	# The body's footprint (not the car's origin, which sits off-centre on
	# most models) is centred on the marker, so every size frames the same.
	var mid := Vector3.ZERO
	var mods := car.mods()
	if mods != null and mods.bounds().size.length() > 0.5:
		mid = mods.bounds().get_center()
		mid.y = 0.0
	var flat := Vector3(at.x, 0.0, at.z) - Basis(Vector3.UP, yaw) * mid
	return {"pos": Vector3(flat.x, floor_y + car.ground_clearance() + 0.02, flat.z), "yaw": wrapf(yaw, -PI, PI)}


## Smoke / capture stand-in until the garage scenes merge: a bay at
## [param xform] under [param parent], built the way contract A describes.
static func make(parent: Node, xform: Transform3D, title: String = "") -> Marker3D:
	var bay := Marker3D.new()
	bay.name = "CustomizeBay"
	bay.add_to_group(GROUP)
	if not title.is_empty():
		bay.set_meta(&"shop_name", title)
	var trigger := Area3D.new()
	trigger.name = "Trigger"
	trigger.collision_layer = 0
	trigger.collision_mask = 128
	trigger.monitorable = false
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = DEFAULT_BOX
	shape.shape = box
	shape.position = Vector3(0.0, DEFAULT_BOX.y * 0.5, 0.0)
	trigger.add_child(shape)
	bay.add_child(trigger)
	parent.add_child(bay)
	bay.global_transform = xform
	return bay


static func _box_holds(bay: Node3D, at: Vector3, margin: float) -> bool:
	var center := bay.global_transform
	var half := DEFAULT_BOX * 0.5
	var lift := half.y
	var trigger := bay.get_node_or_null(^"Trigger") as Node3D
	if trigger != null:
		for child: Node in trigger.get_children():
			var col := child as CollisionShape3D
			if col != null and col.shape is BoxShape3D:
				center = col.global_transform
				half = (col.shape as BoxShape3D).size * 0.5
				lift = 0.0
				break
	var local := center.affine_inverse() * at
	local.y -= lift
	return absf(local.x) <= half.x + margin and absf(local.z) <= half.z + margin \
		and local.y >= -half.y - 0.6 - margin and local.y <= half.y + margin
