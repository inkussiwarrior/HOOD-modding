class_name NearbyStorage
extends Object

## The inventory key next to storage: instead of the plain bag it opens the
## piece's storage window, as E on it does ([method StorageContainer.request_key_open]).
##
## Which pieces: [method StorageContainer.inventory_key_opens] (furniture
## storage: shelves, kitchen and wall cabinets, sideboards, the big cabinet,
## chests of drawers, fridges; plus the cash safe and the heist supply
## crate). Never sale shelves, trunks, van cargo, dumpsters, ATMs or the
## stashes in residents' flats.
##
## Which one: the one the crosshair is on, else the nearest; only pieces
## within [constant REACH] of the eye, in front of the player (within
## [constant FRONT_HALF_DEGREES] of the facing) and in sight (walls,
## furniture and cars block, the piece itself does not). None: the plain
## inventory. Setting [member GameConfig.inventory_opens_storage].

## Metres from the eye to the nearest point of the piece's storage boxes.
const REACH := 2.2
## Host: extra metres on [constant REACH] (its copy of a client's eye trails).
const SERVER_SLACK := 0.8
## Half the front cone, degrees, on the floor plane from the body's facing.
const FRONT_HALF_DEGREES := 50.0
## A nearest point this close (m, on the floor plane) is under or over the
## eye: in front whatever the facing.
const OVERHEAD := 0.3
## Pieces whose origin is further than this (m) from the eye are not looked at.
const SCAN_RADIUS := 6.0
## What hides a piece: World, PlacedProp and Vehicle
## ([constant InteractionController.SOLID_MASK]).
const SIGHT_MASK := 1 | 16 | 128
## The local pick counts players and NPCs in the way too, as the E aim does.
const CHARACTER_MASK := 2 | 4
## The sight ray stops this short of the nearest point (the piece's own face).
const SIGHT_SHORT := 0.03
## Groups of window containers that are not furniture volumes.
const LOOT_GROUPS: Array[StringName] = [&"cash_safe", &"heist_order_crate"]


## Local: the inventory key may open storage for [param p] at all: the
## setting is on, the bag is shut, nothing else is up, and the player is on
## foot with free hands (not in a car, seated, on a board, downed or dead).
static func key_allowed(p: Player) -> bool:
	if p == null or not p.is_inside_tree() or not GameConfig.inventory_opens_storage:
		return false
	var sheet := UIManager.find_window(&"inventory")
	if sheet == null or sheet.is_open or not UIManager.gameplay_has_focus():
		return false
	return body_free(p) and (p.carry == null or not p.carry.is_carrying())


## [param p] stands on foot, alive and up: not in a car, seated or on a board.
static func body_free(p: Player) -> bool:
	if p == null or p.is_dead() or p.is_downed() or p.is_in_vehicle() or p.is_sitting():
		return false
	return p.skate == null or not p.skate.is_riding()


## Local: the piece the inventory key opens for [param p], or null.
static func pick(p: Player) -> StorageContainer:
	if not key_allowed(p):
		return null
	return best_for(p, SIGHT_MASK | CHARACTER_MASK)


## The piece the inventory key opens for [param p] (no key or window checks):
## the aimed one within reach, else the nearest. [param mask]: what blocks sight.
static func best_for(p: Player, mask: int) -> StorageContainer:
	var eye := InteractionController.eye_of(p)
	var cam := p.aim_origin() if p.camera != null else eye
	var look := p.aim_direction() if p.camera != null else -p.global_basis.z
	var aimed: StorageContainer = null
	var aimed_t := INF
	var nearest: StorageContainer = null
	var nearest_d := INF
	for c: StorageContainer in candidates(p, eye):
		var near := nearest_point(c, eye)
		var d := eye.distance_to(near)
		if d > REACH or not in_front(p, eye, near) or not in_sight(p, c, eye, near, mask):
			continue
		var t := ray_t(c, cam, look)
		if t < aimed_t:
			aimed_t = t
			aimed = c
		if d < nearest_d:
			nearest_d = d
			nearest = c
	return aimed if aimed != null else nearest


## Host: [param p] may open [param c] with the inventory key: the piece takes
## it, the player is up and on foot, within reach (plus slack) and in sight
## (characters left out, as the server's E check does).
static func server_allows(p: Player, c: StorageContainer) -> bool:
	if p == null or c == null or not is_instance_valid(c) or not c.is_inside_tree() \
			or c.is_queued_for_deletion() or not body_free(p) or not c.inventory_key_opens(p) \
			or StorageSockets.retired(c):
		return false
	var eye := InteractionController.eye_of(p)
	var near := nearest_point(c, eye)
	return eye.distance_to(near) <= REACH + SERVER_SLACK and in_sight(p, c, eye, near, SIGHT_MASK)


## Storage pieces around [param eye] the inventory key could open for [param p].
static func candidates(p: Player, eye: Vector3) -> Array[StorageContainer]:
	var out: Array[StorageContainer] = []
	var tree := p.get_tree()
	var r2 := SCAN_RADIUS * SCAN_RADIUS
	for node: Node in tree.get_nodes_in_group(StorageVolume.GROUP):
		var vol := node as StorageVolume
		if vol == null or vol.global_position.distance_squared_to(eye) > r2:
			continue
		var c := StorageSockets.container_of(vol)
		if c != null and not out.has(c) and StorageSockets.present(c) and c.inventory_key_opens(p):
			out.append(c)
	for group: StringName in LOOT_GROUPS:
		for node: Node in tree.get_nodes_in_group(group):
			var c := node as StorageContainer
			if c == null or out.has(c) or c.global_position.distance_squared_to(eye) > r2:
				continue
			if StorageSockets.present(c) and c.inventory_key_opens(p):
				out.append(c)
	return out


## [param c]'s boxes as `[global transform, half size]`: its storage volumes
## (furniture), else its E volume's boxes (a safe, a crate), else its hull.
static func boxes_of(c: StorageContainer) -> Array:
	var out: Array = []
	if c.physical:
		for vol: StorageVolume in StorageSockets.volumes_of(c):
			if vol.is_visible_in_tree():
				out.append([vol.global_transform, vol.size * 0.5])
		if not out.is_empty():
			return out
	var holders: Array[Node] = []
	if c.interactable != null:
		holders.append(c.interactable)
	holders.append(c)
	for holder: Node in holders:
		for child: Node in holder.get_children():
			var col := child as CollisionShape3D
			if col != null and not col.disabled and col.shape is BoxShape3D:
				out.append([col.global_transform, (col.shape as BoxShape3D).size * 0.5])
		if not out.is_empty():
			return out
	out.append([c.global_transform, Vector3(0.15, 0.15, 0.15)])
	return out


## The point of [param c]'s boxes nearest [param from] (world).
static func nearest_point(c: StorageContainer, from: Vector3) -> Vector3:
	var best := c.global_position
	var best_d := INF
	for box: Array in boxes_of(c):
		var xf: Transform3D = box[0]
		var h: Vector3 = box[1]
		var local := xf.affine_inverse() * from
		var on := xf * Vector3(clampf(local.x, -h.x, h.x), clampf(local.y, -h.y, h.y),
			clampf(local.z, -h.z, h.z))
		var d := on.distance_squared_to(from)
		if d < best_d:
			best_d = d
			best = on
	return best


## Metres along the look ([param origin], unit [param dir]) to where it
## enters [param c]'s boxes; INF when it misses them.
static func ray_t(c: StorageContainer, origin: Vector3, dir: Vector3) -> float:
	var best := INF
	for box: Array in boxes_of(c):
		var xf: Transform3D = box[0]
		var h: Vector3 = box[1]
		var inv := xf.affine_inverse()
		var o := inv * origin
		var d := inv * (origin + dir) - o
		var span := StorageSockets._slab_span(o, d, -h, h)
		if span.x > span.y or span.y < 0.0:
			continue
		best = minf(best, maxf(span.x, 0.0))
	return best


## [param at] lies within [constant FRONT_HALF_DEGREES] of [param p]'s facing
## on the floor plane (or straight under or over the eye).
static func in_front(p: Player, eye: Vector3, at: Vector3) -> bool:
	var to := Vector3(at.x - eye.x, 0.0, at.z - eye.z)
	if to.length() <= OVERHEAD:
		return true
	var facing := -p.global_basis.z
	facing.y = 0.0
	if facing.length_squared() < 0.0001:
		return true
	return rad_to_deg(facing.angle_to(to)) <= FRONT_HALF_DEGREES


## Nothing in [param mask] between [param eye] and [param at] but [param c]
## itself, the player and what its hands hold.
static func in_sight(p: Player, c: StorageContainer, eye: Vector3, at: Vector3, mask: int) -> bool:
	var space := p.get_world_3d().direct_space_state
	if space == null:
		return false
	var to := at
	if eye.distance_to(at) > SIGHT_SHORT:
		to = at + (eye - at).normalized() * SIGHT_SHORT
	var exclude := StorageSockets._sight_exclude(p, c)
	exclude.append_array(InteractionController.eye_exclude(p))
	var q := PhysicsRayQueryParameters3D.create(eye, to, mask, exclude)
	return space.intersect_ray(q).is_empty()
