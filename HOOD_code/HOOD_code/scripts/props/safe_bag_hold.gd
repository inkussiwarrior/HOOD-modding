class_name SafeBagHold
extends StorageVolume

## The cash shelf inside a [BankSafe] (its `BagHold` child). When the drill
## pops the door, every heist stack inside turns into its money bag pinned
## here ([method BankSafe.server_stow_bag]): frozen, no physics, the same
## attach / snapshot replication as a van's cargo bay, and taken out with
## the normal E / LMB grab. A bag dropped back in while the door is open
## settles onto it again.
##
## A money bag is a 1.13 x 0.64 x 0.55 m duffel and the safe is 0.62 m
## inside, so like on a van socket ([VehicleCargo]) a stored bag is drawn
## and boxed smaller ([method bag_scale], every peer, from the hold's size)
## and is full size again once taken out.
##
## Money bags only: the safe saves nothing (stored contents save with a
## container that has a save state), and a bag never outlives its run.
## Anything else put in lies loose on the safe's floor as before.

## Room left round a stored bag inside the hold (m, per side).
const FIT_GAP := 0.02
## Metres between the hold's open front and a lifted-out bag's back, tried in
## turn ([method out_pose]); the safe's side walls stand 0.06 m proud of it.
const OUT_GAPS: Array[float] = [0.1, 0.3, 0.55]
## What a lifted-out bag may not be set into: walls, the open door, props,
## cars, other storage ([constant PhysicsUtil.HOLD_SWEEP_MASK]; people are
## left out, the carry passes through them anyway).
const OUT_MASK := 1 | 16 | 128 | 512


func _storable(body: Node) -> bool:
	return body is ItemPickup and (body as ItemPickup).is_money_bag() and super(body)


## A stored bag lifted out (the E / LMB grab: [CarryController] releases it
## here, or one under it was lifted) is full size again, 1.13 m long in a
## 0.62 m safe: left where it was it sat wedged in the safe's walls and the
## hands could not pull it free. Server: it comes out in front of the open
## door first, clear of everything ([method out_pose]), and the hands take it
## from there.
func release(body: Node) -> void:
	var lifted := holds(body) and body is ItemPickup and (body as ItemPickup).is_money_bag()
	super(body)
	if not lifted or not is_instance_valid(body) or not NetUtil.is_server(self, true) or not is_inside_tree():
		return
	var bag := body as ItemPickup
	bag.global_transform = out_pose(bag)
	bag.reset_physics_interpolation()
	bag.linear_velocity = Vector3.ZERO
	bag.angular_velocity = Vector3.ZERO
	PhysicsUtil.flush_pose(bag, true, true)


## Where a full-size [param bag] lifted out of this safe goes: just outside
## the open front, on the hold's floor height, pointing straight out (else
## across the front), [constant OUT_GAPS] out, the first pose whose box hits
## nothing in [constant OUT_MASK]; the nearest one when all are blocked.
func out_pose(bag: ItemPickup) -> Transform3D:
	var box := bag.full_box().size
	var h := size * 0.5
	var basis := global_basis.orthonormalized()
	var shape := BoxShape3D.new()
	shape.size = box
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = OUT_MASK
	query.collide_with_areas = false
	query.exclude = [bag.get_rid()]
	var space := get_world_3d().direct_space_state
	var first := Transform3D()
	for turn: float in [PI * 0.5, 0.0]:
		var turned := basis * Basis(Vector3.UP, turn)
		# Depth out of the front: the box side that lies along the hold's Z.
		var depth := box.x if turn != 0.0 else box.z
		for gap: float in OUT_GAPS:
			var local := Vector3(0.0, -h.y + box.y * 0.5 + FIT_GAP, h.z + gap + depth * 0.5)
			var xf := Transform3D(turned, global_transform * local)
			if first == Transform3D():
				first = xf
			query.transform = xf
			if space.intersect_shape(query, 1).is_empty():
				return xf
	return first


## Size [param bag] is drawn at in here: the most that fits the hold lying
## square to the safe, never above a van socket's
## ([constant VehicleCargo.BAG_SOCKET_SCALE]).
func bag_scale(bag: ItemPickup) -> float:
	var box := bag.full_box().size
	var room := size * global_basis.get_scale() - Vector3.ONE * FIT_GAP * 2.0
	var k := VehicleCargo.BAG_SOCKET_SCALE
	for axis in 3:
		if box[axis] > 0.001:
			k = minf(k, room[axis] / box[axis])
	return maxf(k, 0.1)


## [param bag]'s box at its stored size.
func stored_box(bag: ItemPickup) -> Vector3:
	return bag.full_box().size * bag_scale(bag)


func _mark(body: Node, local: Transform3D) -> void:
	super._mark(body, local)
	if body is ItemPickup:
		(body as ItemPickup).set_stored_scale(bag_scale(body as ItemPickup))


func _unmark(body: Node) -> void:
	super._unmark(body)
	if body is ItemPickup:
		(body as ItemPickup).set_stored_scale(1.0)
