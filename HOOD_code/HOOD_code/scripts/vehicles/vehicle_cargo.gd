@tool
class_name VehicleCargo
extends StorageVolume

## Van cargo bay: a [StorageVolume] behind the rear doors. Throw or set props
## in through the open doors; once they stop moving they ride with the van.
## Heist bags, Stock.gom boxes and anything else carryable all count. Resize
## the box in the van scene (the orange gizmo is the free floor space). The
## rear and sliding doors are walls while shut, and the floor runs out to the
## doors ([method StorageVolume.add_doors]).
##
## Van sockets: a money bag or money printer let go inside the bay (thrown,
## set down, spawned by a job) goes straight onto the lowest free socket
## ([method socket_pose]): square to the van, packed from the cab back to the
## doors, layer on layer, never past the bay box. Socket props have no
## collision layer ([method stored_layer]), so the next one thrown in falls
## through to its own socket instead of bouncing off the stack; they stay
## aimable through their E volumes. A full bay turns the next one back out of
## the door ("Full.").

## Space left between socket props (m).
const SOCKET_GAP := 0.02
## Turned-away props land this far outside the door's catch strip (m).
const REFUSE_CLEAR := 0.15
## Toast when a bag or printer finds no free socket.
const FULL_TEXT := "Full."
## Money bags ride a van socket at this size (a full one is 1.13 x 0.64 x
## 0.55 m: 12 to a BaseVan; at 0.73, 30, two by five, three high).
const BAG_SOCKET_SCALE := 0.73

var _vehicle: Vehicle


func setup(vehicle: Vehicle) -> void:
	_vehicle = vehicle
	open_check = _doors_open
	face_check = _face_open_now
	add_doors(_door_sills())


## Rear and side door sills: from the box face out to the hull's edge (the
## BaseVan's floor runs 0.33 m past the bay to its rear doors).
func _door_sills() -> Dictionary:
	var hull := transform.affine_inverse() * _vehicle._exit_body_box()
	var h := size * 0.5
	return {
		Face.BACK: clampf(-h.z - hull.position.z, 0.0, entry_margin),
		Face.RIGHT: clampf(hull.end.x - h.x, 0.0, entry_margin),
	}


## Rear doors (either leaf) or the sliding side door.
func _doors_open() -> bool:
	if _vehicle == null:
		return true
	return _rear_open() or _vehicle.net_van_door_left > 0.5


func _rear_open() -> bool:
	return _vehicle.net_trunk_l > 0.5 or _vehicle.net_trunk_r > 0.5


## Props only come in through a door that is actually open.
func _face_open_now(face: int) -> bool:
	if _vehicle == null:
		return true
	if face == Face.BACK:
		return _rear_open()
	if face == Face.RIGHT:
		return _vehicle.net_van_door_left > 0.5
	return false


# --------------------------------------------------------------------------
# Van sockets
# --------------------------------------------------------------------------

## Money bags and money printers (every size) go on van sockets.
static func snaps(body: Node) -> bool:
	var pickup := body as ItemPickup
	return pickup != null and is_instance_valid(pickup) \
		and (pickup.is_money_bag() or MoneyPrinterCatalog.is_printer(pickup.item_id))


## Socket props ride with no collision layer: loose props pass through the
## stack. Every peer decides it the same way from the item.
func stored_layer(body: Node) -> int:
	return 0 if snaps(body) else LAYER


## Size a socket prop rides at ([constant BAG_SOCKET_SCALE] for money bags).
static func socket_scale(body: Node) -> float:
	var pickup := body as ItemPickup
	return BAG_SOCKET_SCALE if pickup != null and pickup.is_money_bag() else 1.0


## [param body]'s shape box at its socket size, whatever size it is now.
func _socket_box(body: Node) -> AABB:
	if not snaps(body):
		return CarryController.body_box(body)
	var full := (body as ItemPickup).full_box()
	var k := socket_scale(body)
	return AABB(full.position * k, full.size * k)


## Every peer: a socket prop shrinks to its socket size while it rides.
func _mark(body: Node, local: Transform3D) -> void:
	super._mark(body, local)
	if snaps(body):
		(body as ItemPickup).set_stored_scale(socket_scale(body))


func _unmark(body: Node) -> void:
	super._unmark(body)
	if snaps(body):
		(body as ItemPickup).set_stored_scale(1.0)


func _snap_loose(body: RigidBody3D) -> bool:
	if not snaps(body) or not _inside_core(body):
		return false
	var pose := socket_pose(body)
	if pose.origin.is_finite():
		_pin_socket(body, pose)
		return true
	return _refuse_full(body)


## Server: a spawned bag or printer (a heist van's load) takes a socket
## (false once the bay is full); the rest keeps the free-cell grid.
func stow_spawned(body: Node) -> bool:
	if not snaps(body):
		return super.stow_spawned(body)
	if not NetUtil.is_server(self, true) or not _storable(body):
		return false
	var pose := socket_pose(body)
	if not pose.origin.is_finite():
		return false
	_pin_socket(body, pose)
	return true


## The lowest free socket for [param body], as its pose in the bay's space
## (origin INF when the bay is full). The body is turned square to the van,
## the way that fits most per layer (the long side along the van on a tie).
## Spots are its own grid (columns centred across the bay, rows from the cab)
## plus spots flush against every stored box, so bags and printers pack
## together. Lowest first, then the preferred turn (a layer of one kind stays
## one way round), then nearest the cab, then leftmost; a spot rests on the
## highest stored box under it and needs half its footprint held up.
func socket_pose(body: Node) -> Transform3D:
	var none := Transform3D(Basis.IDENTITY, Vector3.INF)
	var box := _socket_box(body)
	if not box.has_volume() or box.size.y > size.y:
		return none
	var h := size * 0.5
	var taken := _stored_boxes(body)
	var best := none
	var best_key := Vector4(INF, INF, INF, INF)
	var turns := _socket_turns(box)
	for turn in turns.size():
		var yaw := turns[turn]
		var foot := Vector2(box.size.x, box.size.z) if yaw == 0.0 else Vector2(box.size.z, box.size.x)
		if foot.x > size.x + 0.001 or foot.y > size.z + 0.001:
			continue
		var turned := Basis(Vector3.UP, yaw)
		for x_lo: float in _spots_x(foot.x, taken):
			for z_hi: float in _spots_z(foot.y, taken):
				var lo := Vector2(x_lo, z_hi - foot.y)
				var hi := Vector2(x_lo + foot.x, z_hi)
				var base := _rest_height(lo, hi, taken)
				if base + box.size.y > h.y + 0.001:
					continue
				# Lowest, preferred turn, nearest the cab (+Z), leftmost.
				var key := Vector4(snappedf(base, 0.001), turn, snappedf(-z_hi, 0.001), snappedf(x_lo, 0.001))
				if not _before(key, best_key):
					continue
				best_key = key
				var centre := Vector3(x_lo + foot.x * 0.5, base + box.size.y * 0.5 + 0.002, z_hi - foot.y * 0.5)
				best = Transform3D(turned, centre - turned * box.get_center())
	return best


## [param a] sorts before [param b], field by field.
static func _before(a: Vector4, b: Vector4) -> bool:
	for i in 4:
		if a[i] != b[i]:
			return a[i] < b[i]
	return false


## Left edges to try for a footprint [param width] wide: its own columns,
## centred across the bay, and flush beside every stored box.
func _spots_x(width: float, taken: Array[AABB]) -> PackedFloat32Array:
	var h := size.x * 0.5
	var cols := maxi(1, int((size.x + 0.001) / (width + SOCKET_GAP)))
	var block := cols * (width + SOCKET_GAP) - SOCKET_GAP
	var out := PackedFloat32Array()
	for c in cols:
		out.append(-minf(block, size.x) * 0.5 + c * (width + SOCKET_GAP))
	for other: AABB in taken:
		out.append(other.end.x + SOCKET_GAP)
		out.append(other.position.x - SOCKET_GAP - width)
	var fit := PackedFloat32Array()
	for x: float in out:
		var at := clampf(x, -h, h - width) if absf(x - clampf(x, -h, h - width)) < 0.005 else x
		if at >= -h - 0.001 and at + width <= h + 0.001 and not _listed(fit, at):
			fit.append(at)
	return fit


## Cab-side (+Z) edges to try for a footprint [param depth] long: its own rows
## from the cab, and flush in front of / behind every stored box.
func _spots_z(depth: float, taken: Array[AABB]) -> PackedFloat32Array:
	var h := size.z * 0.5
	var rows := maxi(1, int((size.z + 0.001) / (depth + SOCKET_GAP)))
	var out := PackedFloat32Array()
	for r in rows:
		out.append(h - r * (depth + SOCKET_GAP))
	for other: AABB in taken:
		out.append(other.position.z - SOCKET_GAP)
		out.append(other.end.z + SOCKET_GAP + depth)
	var fit := PackedFloat32Array()
	for z: float in out:
		var at := clampf(z, -h + depth, h) if absf(z - clampf(z, -h + depth, h)) < 0.005 else z
		if at <= h + 0.001 and at - depth >= -h - 0.001 and not _listed(fit, at):
			fit.append(at)
	return fit


## [param at] is already in [param spots], give or take 5 mm (a load of one
## kind puts every flush edge on its own grid lines).
static func _listed(spots: PackedFloat32Array, at: float) -> bool:
	for x: float in spots:
		if absf(x - at) < 0.005:
			return true
	return false


## Floor height under the footprint [param lo]..[param hi] (x, z): the top of
## the highest stored box under it, or INF when less than half of it would
## rest on something (a bag bridging a printer and thin air).
func _rest_height(lo: Vector2, hi: Vector2, taken: Array[AABB]) -> float:
	var base := -size.y * 0.5
	for other: AABB in taken:
		if _overlap(lo, hi, other) > 0.0001:
			base = maxf(base, other.end.y)
	if base <= -size.y * 0.5 + 0.001:
		return base
	var held := 0.0
	for other: AABB in taken:
		if absf(other.end.y - base) < 0.02:
			held += _overlap(lo, hi, other)
	return base if held >= (hi.x - lo.x) * (hi.y - lo.y) * 0.5 else INF


## Area of the footprint [param lo]..[param hi] (x, z) over [param other].
static func _overlap(lo: Vector2, hi: Vector2, other: AABB) -> float:
	var w := minf(hi.x, other.end.x) - maxf(lo.x, other.position.x)
	var d := minf(hi.y, other.end.z) - maxf(lo.y, other.position.z)
	return w * d if w > 0.01 and d > 0.01 else 0.0


## Yaw (0 or a quarter turn in the bay) that packs most of [param box] per
## layer first; the long side along the van (Z) on a tie.
func _socket_turns(box: AABB) -> Array[float]:
	var flat := func(foot: Vector2) -> int:
		return int((size.x + 0.001) / (foot.x + SOCKET_GAP)) * int((size.z + 0.001) / (foot.y + SOCKET_GAP))
	var along: int = flat.call(Vector2(box.size.x, box.size.z))
	var across: int = flat.call(Vector2(box.size.z, box.size.x))
	var long_on_z := box.size.z >= box.size.x
	if across > along or (across == along and not long_on_z):
		return [PI * 0.5, 0.0]
	return [0.0, PI * 0.5]


## Every stored prop's box in the bay's space, [param skip] left out.
func _stored_boxes(skip: Node) -> Array[AABB]:
	var out: Array[AABB] = []
	var to_bay := _bay_frame().affine_inverse() * _anchor_xform()
	for body: Variant in _held.keys():
		if body == skip or not is_instance_valid(body):
			continue
		var box := _socket_box(body as Node)
		if box.has_volume():
			out.append(to_bay * (_held[body] as Transform3D) * box)
	return out


func _bay_frame() -> Transform3D:
	return Transform3D(global_basis.orthonormalized(), global_position)


## Server: put [param body] on its socket ([param pose], bay space) and pin it.
func _pin_socket(body: Node, pose: Transform3D) -> void:
	var rb := body as RigidBody3D
	rb.global_transform = _bay_frame() * pose
	rb.reset_physics_interpolation()
	_attach(rb)


## Server: no socket left. The prop goes back out of an open door, level
## with the floor, with a nudge, and whoever threw it hears "Full.". False
## with every door shut (it settles where it is).
func _refuse_full(body: RigidBody3D) -> bool:
	var h := size * 0.5
	var box := CarryController.body_box(body)
	var reach := box.size.length() * 0.5 + entry_margin + REFUSE_CLEAR
	var out := Vector3.ZERO
	var at := to_local(body.global_position)
	if _face_open_now(Face.BACK):
		out = Vector3.FORWARD
		at = Vector3(clampf(at.x, -h.x * 0.5, h.x * 0.5), -h.y + box.size.y * 0.5 + 0.05,
			-h.z - float(_sills.get(Face.BACK, 0.0)) - reach)
	elif _face_open_now(Face.RIGHT):
		out = Vector3.RIGHT
		at = Vector3(h.x + float(_sills.get(Face.RIGHT, 0.0)) + reach, -h.y + box.size.y * 0.5 + 0.05,
			clampf(at.z, -h.z * 0.5, h.z * 0.5))
	else:
		return false
	_tracked.erase(body)
	_set_except(body, false)
	body.global_position = to_global(at)
	body.reset_physics_interpolation()
	body.freeze = false
	body.sleeping = false
	body.angular_velocity = Vector3.ZERO
	body.linear_velocity = global_basis * out * 1.2 + Vector3.UP * 0.5
	PhysicsUtil.flush_pose(body, true, true)
	var now := Time.get_ticks_msec()
	if now - int(body.get_meta(&"van_full_told", -REFUSE_TOAST_MSEC)) >= REFUSE_TOAST_MSEC:
		body.set_meta(&"van_full_told", now)
		refuse_toast(body, global_position, FULL_TEXT)
	return true


## A socket prop lifted out lets every prop whose box rests on it drop back
## to physics; they fall through the stack onto the lowest free socket.
func _loosen_above(below: Transform3D, body: Node = null) -> void:
	var box := _socket_box(body) if body != null and is_instance_valid(body) else AABB()
	if not box.has_volume():
		super._loosen_above(below, body)
		return
	var to_bay := _bay_frame().affine_inverse() * _anchor_xform()
	var lifted := to_bay * below * box
	for other: Variant in _held.keys():
		if not _held.has(other) or not is_instance_valid(other):
			continue
		var other_box := _socket_box(other as Node)
		if not other_box.has_volume():
			continue
		var sits := to_bay * (_held[other] as Transform3D) * other_box
		if sits.position.y < lifted.end.y - 0.05:
			continue
		if sits.position.x >= lifted.end.x - 0.01 or sits.end.x <= lifted.position.x + 0.01 \
				or sits.position.z >= lifted.end.z - 0.01 or sits.end.z <= lifted.position.z + 0.01:
			continue
		release(other)
