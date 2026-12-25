class_name StorageSockets
extends Object

## Physical furniture storage seen as slots: every [StorageVolume] socket
## (its free-cell grid, [method StorageVolume.socket_point]) of a cabinet,
## drawer, fridge or shelf is one slot. Used by the local socket aim (the
## HUD's corner box and "[E] Place Item", the in-world socket boxes) and by
## the storage window beside the inventory ([InventoryWindow] storage mode).
##
## Only furniture ([StorageContainer] with [member StorageContainer.physical]):
## never sale shelves ([StoreShelf]), trunks, van cargo or pans, the same set
## G stashes into ([method Player.stash_target]). Read-only and local; puts
## and takes go through [method Player.request_storage_put] /
## [method Player.request_storage_take].

## How far from the eye a socket can be aimed at (the G stash reach).
const REACH := 3.0
## Volumes nearer than this to the eye are re-listed every [constant SCAN_MSEC].
const SCAN_RADIUS := 4.5
const SCAN_MSEC := 250
## World ray between the eye and the socket: walls and other furniture
## block (a pot in front of the shelf), the piece itself does not.
const SIGHT_MASK := 1 | 16

static var _near: Array[StorageVolume] = []
static var _near_msec := -100000
static var _near_from := Vector3.INF


## The furniture [param vol] belongs to, or null (a van, a pan, a sale
## shelf, a build ghost, a non-physical chest).
static func container_of(vol: Node) -> StorageContainer:
	if vol == null or not is_instance_valid(vol) or vol.has_meta(&"build_ghost"):
		return null
	var up := vol.get_parent()
	var found: StorageContainer = null
	while up != null:
		if up is StoreShelf or _is_retired(up):
			return null
		if found == null and up is StorageContainer:
			found = up as StorageContainer
		up = up.get_parent()
	if found == null or not found.physical or found.has_meta(&"build_ghost") \
			or found.is_queued_for_deletion():
		return null
	return found


## [param node] or the piece it belongs to was taken down (destroy mode or
## an RMB pick-up). Map furniture is not freed then, only hidden and retired
## ([method WorldRuntime._retire_scene_prop]): its volumes stay in the tree.
static func retired(node: Node) -> bool:
	var up := node
	while up != null:
		if _is_retired(up):
			return true
		up = up.get_parent()
	return false


static func _is_retired(node: Node) -> bool:
	return node.has_meta(&"scene_prop_removed") and bool(node.get_meta(&"scene_prop_removed"))


## Local: [param c] stands in the world on this screen, so its sockets can
## be aimed at and outlined: not freed, retired or hidden (a build mode move
## hides the piece on the mover's screen while its ghost stands in).
## Untyped: [param c] may already be freed.
static func present(c: Variant) -> bool:
	if c == null or not is_instance_valid(c) or not (c is Node3D):
		return false
	var node := c as Node3D
	return node.is_inside_tree() and not node.is_queued_for_deletion() and node.is_visible_in_tree() \
		and not retired(node)


## [param c]'s volumes in window order: the highest first.
static func volumes_of(c: StorageContainer) -> Array[StorageVolume]:
	var out: Array[StorageVolume] = []
	if c == null or not is_instance_valid(c):
		return out
	for vol: StorageVolume in c.storage_volumes():
		if is_instance_valid(vol) and vol.is_inside_tree():
			out.append(vol)
	out.sort_custom(func(a: StorageVolume, b: StorageVolume) -> bool:
		var ta := a.to_global(Vector3.UP * a.size.y * 0.5).y
		var tb := b.to_global(Vector3.UP * b.size.y * 0.5).y
		if absf(ta - tb) > 0.05:
			return ta > tb
		return String(a.name) < String(b.name))
	return out


## The window's slots for [param c], in order: `[volume, socket]` pairs,
## top floor first, then rows front to back, then left to right.
static func slots_of(c: StorageContainer) -> Array:
	var out: Array = []
	for vol: StorageVolume in volumes_of(c):
		var grid := vol.socket_grid()
		var per := grid.x * grid.y
		var floors := vol.socket_floors().size()
		var front_first := vol.open_faces & StorageVolume.Face.BACK == 0
		for level in range(floors - 1, -1, -1):
			for r in grid.y:
				var row := grid.y - 1 - r if front_first else r
				for col in grid.x:
					out.append([vol, level * per + row * grid.x + col])
	return out


## Total sockets of [param c] (the window's slot count).
static func count_of(c: StorageContainer) -> int:
	var n := 0
	for vol: StorageVolume in volumes_of(c):
		n += vol.socket_count()
	return n


## Local: the furniture socket under [param p]'s crosshair, or {}.
## `{volume, socket, container, free, point}`: the open volume the aim enters
## first within [constant REACH], the socket on the floor it looks at, and
## whether that socket is empty.
static func aim(p: Player) -> Dictionary:
	if p == null or p.camera == null or not p.is_inside_tree():
		return {}
	var origin := p.aim_origin()
	var dir := p.aim_direction()
	var best: Dictionary = {}
	var best_t := INF
	for vol: StorageVolume in _nearby(p, origin):
		# The list is cached: a piece moved away (hidden on the mover's
		# screen), destroyed or picked up since is skipped here.
		if not vol.is_open() or not vol.is_visible_in_tree() or container_of(vol) == null:
			continue
		var hit := _ray_into(vol, origin, dir)
		if hit.is_empty() or float(hit["t"]) >= best_t:
			continue
		best_t = float(hit["t"])
		best = hit
		best["volume"] = vol
	if best.is_empty():
		return {}
	var vol := best["volume"] as StorageVolume
	var c := container_of(vol)
	var entry := origin + dir * maxf(best_t - 0.02, 0.0)
	var q := PhysicsRayQueryParameters3D.create(origin, entry, SIGHT_MASK)
	q.exclude = _sight_exclude(p, c)
	if not p.get_world_3d().direct_space_state.intersect_ray(q).is_empty():
		return {}
	var socket := int(best["socket"])
	best["container"] = c
	best["free"] = vol.socket_bodies()[socket] == null
	return best


## Metres along the look from [param origin] (unit [param dir]) where it
## first enters an open storage box of the piece [param front] is part of:
## the first body above it with `storage_volumes()` (a cabinet, chest of
## drawers, fridge, microwave). INF when none (shut, or the look misses).
## Read by [method InteractionController._drop_fronts_behind_storage].
static func open_entry(front: Node, origin: Vector3, dir: Vector3) -> float:
	var host := front.get_parent() if front != null else null
	while host != null and not (host is PhysicsBody3D):
		host = host.get_parent()
	if host == null or not host.has_method(&"storage_volumes"):
		return INF
	var best := INF
	for vol: StorageVolume in host.call(&"storage_volumes"):
		if not is_instance_valid(vol) or not vol.is_inside_tree() or not vol.is_open() \
				or not vol.is_visible_in_tree():
			continue
		var o := vol.to_local(origin)
		var d := vol.to_local(origin + dir) - o
		var h := vol.size * 0.5
		var span := _slab_span(o, d, -h, h)
		if span.x > span.y or span.y < 0.0:
			continue
		best = minf(best, maxf(span.x, 0.0))
	return best


## The aiming player and every body of the piece (its hull, doors, drawers).
static func _sight_exclude(p: Player, c: StorageContainer) -> Array[RID]:
	var out: Array[RID] = [p.get_rid()]
	if c == null:
		return out
	out.append(c.get_rid())
	for node: Node in c.find_children("*", "CollisionObject3D", true, false):
		out.append((node as CollisionObject3D).get_rid())
	return out


## World corners of socket [param socket]'s box on [param vol].
static func corners_of(vol: StorageVolume, socket: int) -> PackedVector3Array:
	var box := vol.socket_box(socket)
	var out := PackedVector3Array()
	for i in 8:
		out.append(vol.to_global(box.get_endpoint(i)))
	return out


## Furniture volumes around [param origin], re-listed at most every
## [constant SCAN_MSEC] (the city holds over a thousand) or after a jump.
static func _nearby(p: Player, origin: Vector3) -> Array[StorageVolume]:
	var now := Time.get_ticks_msec()
	if now - _near_msec < SCAN_MSEC and _near_from.distance_squared_to(origin) < 1.0:
		var keep: Array[StorageVolume] = []
		for vol: StorageVolume in _near:
			if is_instance_valid(vol) and vol.is_inside_tree():
				keep.append(vol)
		return keep
	_near_msec = now
	_near_from = origin
	_near.clear()
	for node: Node in p.get_tree().get_nodes_in_group(StorageVolume.GROUP):
		var vol := node as StorageVolume
		if vol == null:
			continue
		var reach := SCAN_RADIUS + vol.size.length() * 0.5
		if vol.global_position.distance_squared_to(origin) > reach * reach:
			continue
		if container_of(vol) != null:
			_near.append(vol)
	return _near.duplicate()


## The ray from [param origin] along [param dir] through [param vol]'s floors:
## the first floor's box it enters within [constant REACH], and the socket
## where it comes out of that box (the floor, back or side it looks at).
static func _ray_into(vol: StorageVolume, origin: Vector3, dir: Vector3) -> Dictionary:
	var o := vol.to_local(origin)
	var d := vol.to_local(origin + dir) - o
	if d.length_squared() < 0.000001:
		return {}
	var h := vol.size * 0.5
	var floors := vol.socket_floors()
	var best := {}
	var best_t := INF
	for i in floors.size():
		var top := h.y if i + 1 >= floors.size() else floors[i + 1]
		var span := _slab_span(o, d, Vector3(-h.x, floors[i], -h.z), Vector3(h.x, top, h.z))
		if span.x > span.y or span.y < 0.0 or span.x > REACH or span.x >= best_t:
			continue
		var t_in := maxf(span.x, 0.0)
		var out := o + d * maxf(span.y - 0.005, t_in)
		var socket := vol.socket_at(Vector3(out.x, maxf(out.y, floors[i] + 0.001), out.z))
		if socket < 0 or vol.socket_floor(socket) != i:
			continue
		best_t = t_in
		best = {"t": t_in, "socket": socket, "point": vol.to_global(out)}
	return best


## Entry and exit ray parameters of the box [param lo]..[param hi] (x > y: missed).
static func _slab_span(o: Vector3, d: Vector3, lo: Vector3, hi: Vector3) -> Vector2:
	var t0 := -INF
	var t1 := INF
	for axis in 3:
		if absf(d[axis]) < 0.000001:
			if o[axis] < lo[axis] or o[axis] > hi[axis]:
				return Vector2(1.0, 0.0)
			continue
		var a := (lo[axis] - o[axis]) / d[axis]
		var b := (hi[axis] - o[axis]) / d[axis]
		t0 = maxf(t0, minf(a, b))
		t1 = minf(t1, maxf(a, b))
	return Vector2(t0, t1)
