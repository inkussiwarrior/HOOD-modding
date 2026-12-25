class_name NavObstacles
extends RefCounted

## Host-side footprints of things NPCs walk round: player-placed furniture and
## sale shelves, shop fixtures, and every car standing still. Each one is a
## box on the floor plan (an oriented rectangle plus a height band) in a
## [constant CELL] m grid, so a walker can ask "does my next leg cross
## anything?" for a few cells' worth of math instead of a navmesh rebake.
##
## Furniture footprints are also what the navmesh bakes as holes
## ([method NpcNav.bake]): the scene is never re-parsed for a piece placed,
## moved or taken down. Cars are never baked (they come and go); walkers only
## go round them with a [NavDetour].
##
## Static, server only ([NpcNav] ticks the car watch and clears it with the
## world). Clients never see any of this: they get the walkers' positions.

## Grid cell (m) of the lookup. A box is filed in every cell its padded
## rectangle touches.
const CELL := 4.0
## Body radius (0.32 m capsule) plus a hand's clearance: legs and detour cells
## keep the body centre this far off a footprint, so nobody brushes it.
const PAD := 0.42
## What a leg check asks for ([method segment_hit], [method path_hit]): a
## little under [constant PAD], so a detour's own legs (kept [constant PAD]
## off, sampled every 0.1 m) never set off another one.
const LEG_PAD := 0.34
## Height band above a walker's feet that a box must reach into to block it:
## carpets and wall pictures do not.
const LOW := 0.12
const HIGH := 1.7
enum Kind { FURNITURE, VEHICLE }
## Packed box layout: centre x / z, unit local X axis (x, z), unit local Z
## axis (x, z), half extents along them, bottom and top y.
const STRIDE := 10
## Cars: a body that moved less than this (m / rad) between two looks is
## standing; past [constant CAR_MOVE] it is moving and leaves the grid.
const CAR_STILL := 0.12
const CAR_TURN := 0.05
## Cars looked at per physics frame ([method tick_vehicles]); about every
## 0.2-0.3 s each with the city's cars spawned.
const CARS_PER_FRAME := 12
## A re-filed box has to differ by this much (m) to count as a change.
const SAME := 0.04

## Bumped on every change: walkers recheck their next legs when it moves.
static var version := 0
## Main-thread time spent filing furniture since the start (usec; probes
## and the smoke hitch budget read it).
static var file_usec := 0
## Main-thread time in the car watch ([method tick_vehicles]; usec).
static var car_usec := 0
static var _boxes: Dictionary = {}
static var _kinds: Dictionary = {}
static var _cells_of: Dictionary = {}
static var _grid: Dictionary = {}
## Furniture node per id ([method furniture]), for the rebake.
static var _props: Dictionary = {}
static var _cars: Array = []
static var _car_i := 0
static var _car_scan := 0
## id -> [position, yaw] at the last look.
static var _car_seen: Dictionary = {}
## id -> [position, yaw] the car is filed at.
static var _car_filed: Dictionary = {}
## Cars whose tree_exiting drops them ([method _car_gone]).
static var _car_hooked: Dictionary = {}
## Vehicle scene path -> local AABB of its chassis shapes.
static var _car_shapes: Dictionary = {}


static func clear() -> void:
	_boxes.clear()
	_kinds.clear()
	_cells_of.clear()
	_grid.clear()
	_props.clear()
	_cars.clear()
	_car_seen.clear()
	_car_filed.clear()
	_car_hooked.clear()
	_car_i = 0
	_car_scan = 0
	version += 1


static func count() -> int:
	return _boxes.size()


static func has(id: int) -> bool:
	return _boxes.has(id)


static func box_of(id: int) -> PackedFloat32Array:
	return _boxes.get(id, PackedFloat32Array())


static func kind_of(id: int) -> int:
	return int(_kinds.get(id, -1))


## Files (or re-files) [param id] as one or more boxes ([param boxes], a
## multiple of [constant STRIDE] floats). False when it was already there as is.
static func put(id: int, kind: Kind, boxes: PackedFloat32Array) -> bool:
	var old: PackedFloat32Array = _boxes.get(id, PackedFloat32Array())
	if old.size() == boxes.size() and _same(old, boxes):
		return false
	if boxes.is_empty():
		return remove(id)
	_unfile(id)
	_boxes[id] = boxes
	_kinds[id] = kind
	var x0 := INF
	var x1 := -INF
	var z0 := INF
	var z1 := -INF
	var i := 0
	while i < boxes.size():
		var reach := absf(boxes[i + 6] * boxes[i + 2]) + absf(boxes[i + 7] * boxes[i + 4]) + PAD
		var reach_z := absf(boxes[i + 6] * boxes[i + 3]) + absf(boxes[i + 7] * boxes[i + 5]) + PAD
		x0 = minf(x0, boxes[i] - reach)
		x1 = maxf(x1, boxes[i] + reach)
		z0 = minf(z0, boxes[i + 1] - reach_z)
		z1 = maxf(z1, boxes[i + 1] + reach_z)
		i += STRIDE
	var cells: Array[Vector2i] = []
	var lo := _cell(x0, z0)
	var hi := _cell(x1, z1)
	for cx in range(lo.x, hi.x + 1):
		for cz in range(lo.y, hi.y + 1):
			var key := Vector2i(cx, cz)
			var list: Variant = _grid.get(key)
			if list == null:
				list = []
				_grid[key] = list
			(list as Array).append(id)
			cells.append(key)
	_cells_of[id] = cells
	version += 1
	return true


static func remove(id: int) -> bool:
	if not _boxes.has(id):
		return false
	_unfile(id)
	_boxes.erase(id)
	_kinds.erase(id)
	_props.erase(id)
	version += 1
	return true


static func _unfile(id: int) -> void:
	var cells: Variant = _cells_of.get(id)
	if cells == null:
		return
	for key: Vector2i in cells:
		var list: Variant = _grid.get(key)
		if list == null:
			continue
		(list as Array).erase(id)
		if (list as Array).is_empty():
			_grid.erase(key)
	_cells_of.erase(id)


static func _same(a: PackedFloat32Array, b: PackedFloat32Array) -> bool:
	for i in a.size():
		if absf(a[i] - b[i]) > SAME:
			return false
	return true


static func _cell(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / CELL), floori(z / CELL))


## Box of the world-space AABB [param local] of a node at [param xform]
## (scale and tilt included): the rectangle round its eight corners in the
## node's yaw frame, and their height range.
static func make_box(xform: Transform3D, local: AABB) -> PackedFloat32Array:
	var ax := Vector2(xform.basis.x.x, xform.basis.x.z)
	if ax.length_squared() < 0.09:
		ax = Vector2(xform.basis.y.x, xform.basis.y.z)
	ax = ax.normalized() if ax.length_squared() > 1e-6 else Vector2.RIGHT
	var az := Vector2(-ax.y, ax.x)
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	for i in 8:
		var p := xform * local.get_endpoint(i)
		var u := ax.dot(Vector2(p.x, p.z))
		var v := az.dot(Vector2(p.x, p.z))
		lo = Vector3(minf(lo.x, u), minf(lo.y, p.y), minf(lo.z, v))
		hi = Vector3(maxf(hi.x, u), maxf(hi.y, p.y), maxf(hi.z, v))
	var mu := (lo.x + hi.x) * 0.5
	var mv := (lo.z + hi.z) * 0.5
	var c := ax * mu + az * mv
	return PackedFloat32Array([c.x, c.y, ax.x, ax.y, az.x, az.y,
		(hi.x - lo.x) * 0.5, (hi.z - lo.z) * 0.5, lo.y, hi.y])


## Box [param o] (float offset) of [param b] reaches into a walker's height
## band at feet height [param y].
static func _in_band(b: PackedFloat32Array, o: int, y: float) -> bool:
	return b[o + 8] < y + HIGH and b[o + 9] > y + LOW


static func _box_has(b: PackedFloat32Array, o: int, x: float, z: float, pad: float) -> bool:
	var dx := x - b[o]
	var dz := z - b[o + 1]
	return absf(dx * b[o + 2] + dz * b[o + 3]) <= b[o + 6] + pad \
		and absf(dx * b[o + 4] + dz * b[o + 5]) <= b[o + 7] + pad


## The segment crosses box [param o] grown by [param pad] (slab test, 2D).
static func _box_cut(b: PackedFloat32Array, o: int, a: Vector3, e: Vector3, pad: float) -> bool:
	var ax := a.x - b[o]
	var az := a.z - b[o + 1]
	var ex := e.x - b[o]
	var ez := e.z - b[o + 1]
	var p := Vector2(ax * b[o + 2] + az * b[o + 3], ax * b[o + 4] + az * b[o + 5])
	var q := Vector2(ex * b[o + 2] + ez * b[o + 3], ex * b[o + 4] + ez * b[o + 5])
	var t0 := 0.0
	var t1 := 1.0
	var d := q - p
	for axis in 2:
		var s := p[axis]
		var step := d[axis]
		var h := (b[o + 6] if axis == 0 else b[o + 7]) + pad
		if absf(step) < 1e-6:
			if absf(s) > h:
				return false
			continue
		var ta := (-h - s) / step
		var tb := (h - s) / step
		if ta > tb:
			var tmp := ta
			ta = tb
			tb = tmp
		t0 = maxf(t0, ta)
		t1 = minf(t1, tb)
		if t0 > t1:
			return false
	return true


## First box whose padded rectangle the leg [param a] - [param b] crosses
## (feet at the lower end's height): its id, or -1. A box whose bare
## rectangle the leg starts inside is skipped (the body was pushed into it;
## a detour's escape handles the pad, not this). [param ignore] is left out.
static func segment_hit(a: Vector3, b: Vector3, pad: float = LEG_PAD, ignore: int = -1) -> int:
	if _boxes.is_empty():
		return -1
	var lo := _cell(minf(a.x, b.x), minf(a.z, b.z))
	var hi := _cell(maxf(a.x, b.x), maxf(a.z, b.z))
	var y := minf(a.y, b.y)
	var seen := {}
	for cx in range(lo.x, hi.x + 1):
		for cz in range(lo.y, hi.y + 1):
			var list: Variant = _grid.get(Vector2i(cx, cz))
			if list == null:
				continue
			for id: int in list:
				if id == ignore or seen.has(id):
					continue
				seen[id] = true
				var boxes: PackedFloat32Array = _boxes[id]
				var o := 0
				while o < boxes.size():
					if _in_band(boxes, o, y) and not _box_has(boxes, o, a.x, a.z, 0.0) \
							and _box_cut(boxes, o, a, b, pad):
						return id
					o += STRIDE
	return -1


## First leg of the walk from [param from] through [param points] (from index
## [param start]) that crosses a box, within [param max_dist] m: its index in
## [param points], or -1.
static func path_hit(from: Vector3, points: PackedVector3Array, start: int, max_dist: float,
		pad: float = LEG_PAD) -> int:
	if _boxes.is_empty():
		return -1
	var prev := from
	var walked := 0.0
	for i in range(start, points.size()):
		var next := points[i]
		if segment_hit(prev, next, pad) >= 0:
			return i
		walked += Vector2(next.x - prev.x, next.z - prev.z).length()
		if walked >= max_dist:
			break
		prev = next
	return -1


## Any box filed within about [param radius] m of [param at] (cell test:
## a cheap "nothing to look at here" before sampling a path).
static func any_near(at: Vector3, radius: float) -> bool:
	if _boxes.is_empty():
		return false
	var lo := _cell(at.x - radius, at.z - radius)
	var hi := _cell(at.x + radius, at.z + radius)
	for cx in range(lo.x, hi.x + 1):
		for cz in range(lo.y, hi.y + 1):
			if _grid.has(Vector2i(cx, cz)):
				return true
	return false


## A body standing at [param at] would be inside a padded box.
static func point_blocked(at: Vector3, pad: float = PAD, ignore: int = -1) -> bool:
	var list: Variant = _grid.get(_cell(at.x, at.z))
	if list == null:
		return false
	for id: int in list:
		if id == ignore:
			continue
		var boxes: PackedFloat32Array = _boxes[id]
		var o := 0
		while o < boxes.size():
			if _in_band(boxes, o, at.y) and _box_has(boxes, o, at.x, at.z, pad):
				return true
			o += STRIDE
	return false


## Every box touching the 2D rectangle [param lo] - [param hi], packed
## ([constant STRIDE] floats each), for a worker-thread [NavDetour].
static func boxes_near(lo: Vector2, hi: Vector2) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var a := _cell(lo.x, lo.y)
	var b := _cell(hi.x, hi.y)
	var seen := {}
	for cx in range(a.x, b.x + 1):
		for cz in range(a.y, b.y + 1):
			var list: Variant = _grid.get(Vector2i(cx, cz))
			if list == null:
				continue
			for id: int in list:
				if seen.has(id):
					continue
				seen[id] = true
				out.append_array(_boxes[id])
	return out


## Every furniture box, packed (for the navmesh bake).
static func furniture() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for id: int in _boxes:
		if int(_kinds[id]) == Kind.FURNITURE:
			out.append_array(_boxes[id])
	return out


## Floor corners of box [param o] of [param b] grown by [param grow], at
## height [param y].
static func corners(b: PackedFloat32Array, o: int, grow: float, y: float) -> PackedVector3Array:
	var c := Vector2(b[o], b[o + 1])
	var ax := Vector2(b[o + 2], b[o + 3]) * (b[o + 6] + grow)
	var az := Vector2(b[o + 4], b[o + 5]) * (b[o + 7] + grow)
	var out := PackedVector3Array()
	for s: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var p := c + ax * s.x + az * s.y
		out.append(Vector3(p.x, y, p.y))
	return out


# --------------------------------------------------------------------------
# Furniture
# --------------------------------------------------------------------------

## Meta on a piece that is there but switched off for walkers (a bought
## shop's hidden stock fixtures, [method BuildingInterior.set_shop_bare]).
const OFF_META := &"nav_obstacle_off"
## Furniture-sized: any one piece past these (m) is a structure (a shed, a
## stall) and stays real geometry in the navmesh bake.
const FURNITURE_MAX := Vector3(4.5, 3.0, 4.5)


## Re-reads [param node]'s footprint (a placed prop, a sale shelf, a shop
## fixture) and files or drops it. True when the grid changed.
static func refresh_prop(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	var t0 := Time.get_ticks_usec()
	var id := node.get_instance_id()
	var n3 := node as Node3D
	var changed := false
	if n3 == null or not n3.is_inside_tree() or n3.is_queued_for_deletion():
		changed = remove(id)
	else:
		var boxes := prop_boxes(n3)
		if boxes.is_empty():
			changed = remove(id)
		else:
			_props[id] = node
			changed = put(id, Kind.FURNITURE, boxes)
	file_usec += Time.get_ticks_usec() - t0
	return changed


## One box per collision shape a walker would hit: the shapes of the piece's
## static bodies on the World / PlacedProp layers that reach into the walker
## band. Empty when there is none (a carpet, a picture on the wall) or the
## piece is switched off: taken down (its layers are stashed), or a bought
## shop's hidden fixture ([constant OFF_META]). A sleeping interior hides and
## stops its furniture too, but it is still there for the navmesh.
static func prop_boxes(node: Node3D) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if node.has_meta(&"build_ghost") or bool(node.get_meta(OFF_META, false)) \
			or bool(node.get_meta(&"scene_prop_removed", false)) \
			or node.is_in_group(&"swing_door") or node is RigidBody3D:
		return out
	if node.has_method(&"is_retired") and bool(node.call(&"is_retired")):
		return out
	var floor_y := node.global_position.y
	var fix := _rest_fix(node)
	for cs: CollisionShape3D in _shapes(node):
		var xf := fix * cs.global_transform
		var world := xf * _shape_aabb(cs.shape)
		if world.position.y > floor_y + HIGH or world.end.y < floor_y + LOW:
			continue
		var box := make_box(xf, _shape_aabb(cs.shape))
		# Nobody walks under a shelf board or a table top: the box stands on
		# the piece's floor (and bakes down to it).
		box[8] = minf(box[8], floor_y)
		out.append_array(box)
	return out


## A piece still playing its place pop ([PlacementFx]) is scaled: this puts
## its shapes back at the rest scale.
static func _rest_fix(node: Node3D) -> Transform3D:
	if not node.has_meta(PlacementFx.POP_REST_META):
		return Transform3D.IDENTITY
	var rest: Vector3 = node.get_meta(PlacementFx.POP_REST_META)
	var now := node.scale
	if now.is_equal_approx(rest) or absf(now.x * now.y * now.z) < 1e-6:
		return Transform3D.IDENTITY
	var g := node.global_transform
	return g * Transform3D(Basis.from_scale(rest / now)) * g.affine_inverse()


## Every live shape of the piece's static bodies on the World / PlacedProp
## layers (whatever the height).
static func _shapes(node: Node3D) -> Array[CollisionShape3D]:
	var out: Array[CollisionShape3D] = []
	var bodies: Array[Node] = node.find_children("*", "StaticBody3D", true, false)
	if node is StaticBody3D:
		bodies.append(node)
	for b: Node in bodies:
		var body := b as StaticBody3D
		if (body.collision_layer & (1 | 16)) == 0 or body.is_in_group(&"swing_door"):
			continue
		for child: Node in body.get_children():
			var cs := child as CollisionShape3D
			if cs != null and not cs.disabled and cs.shape != null:
				out.append(cs)
	return out


## [param node] can stand in the bake as footprint boxes: it has a shape that
## blocks a walker and none bigger than [constant FURNITURE_MAX] (a floor, a
## ramp or a whole stall stays real geometry).
static func is_furniture(node: Node3D) -> bool:
	var shapes := _shapes(node)
	if shapes.is_empty():
		return false
	var blocks := false
	var floor_y := node.global_position.y
	var fix := _rest_fix(node)
	for cs: CollisionShape3D in shapes:
		# A trimesh's box would fill in its hollows (a U counter).
		if cs.shape is ConcavePolygonShape3D or cs.shape is HeightMapShape3D:
			return false
		var world := (fix * cs.global_transform) * _shape_aabb(cs.shape)
		if world.size.x > FURNITURE_MAX.x or world.size.y > FURNITURE_MAX.y \
				or world.size.z > FURNITURE_MAX.z:
			return false
		if world.position.y <= floor_y + HIGH and world.end.y >= floor_y + LOW:
			blocks = true
	return blocks


static func _shape_aabb(shape: Shape3D) -> AABB:
	if shape is BoxShape3D:
		var size := (shape as BoxShape3D).size
		return AABB(-size * 0.5, size)
	if shape is ConvexPolygonShape3D:
		var pts := (shape as ConvexPolygonShape3D).points
		if pts.is_empty():
			return AABB()
		var box := AABB(pts[0], Vector3.ZERO)
		for p: Vector3 in pts:
			box = box.expand(p)
		return box
	if shape is CylinderShape3D:
		var cyl := shape as CylinderShape3D
		return AABB(Vector3(-cyl.radius, -cyl.height * 0.5, -cyl.radius),
			Vector3(cyl.radius * 2.0, cyl.height, cyl.radius * 2.0))
	if shape is CapsuleShape3D:
		var cap := shape as CapsuleShape3D
		return AABB(Vector3(-cap.radius, -cap.height * 0.5, -cap.radius),
			Vector3(cap.radius * 2.0, cap.height, cap.radius * 2.0))
	if shape is SphereShape3D:
		var r := (shape as SphereShape3D).radius
		return AABB(-Vector3.ONE * r, Vector3.ONE * r * 2.0)
	var mesh := shape.get_debug_mesh()
	return mesh.get_aabb() if mesh != null else AABB()


# --------------------------------------------------------------------------
# Cars
# --------------------------------------------------------------------------

## Physics frame: looks at the next [constant CARS_PER_FRAME] cars. A car that
## stood still since its last look is filed where it stands; one that moved
## is dropped until it stops again.
static func tick_vehicles(tree: SceneTree) -> void:
	if tree == null:
		return
	var t0 := Time.get_ticks_usec()
	_tick_vehicles(tree)
	car_usec += Time.get_ticks_usec() - t0


static func cars_filed() -> int:
	var n := 0
	for id: int in _kinds:
		if int(_kinds[id]) == Kind.VEHICLE:
			n += 1
	return n


static func _tick_vehicles(tree: SceneTree) -> void:
	if _car_scan <= 0 or _car_i >= _cars.size():
		if _car_scan <= 0:
			_cars = tree.get_nodes_in_group(&"vehicle")
			_car_scan = 120
			_drop_lost_cars()
		_car_i = 0
	_car_scan -= 1
	var end := mini(_car_i + CARS_PER_FRAME, _cars.size())
	while _car_i < end:
		var entry: Variant = _cars[_car_i]
		_car_i += 1
		# Freed since the scan (casting a freed object is an engine error).
		if not is_instance_valid(entry):
			continue
		var car := entry as Node3D
		if car != null:
			_look_at_car(car)


static func _drop_lost_cars() -> void:
	var live := {}
	for car: Variant in _cars:
		if is_instance_valid(car):
			live[(car as Object).get_instance_id()] = true
	for id: int in _car_seen.keys():
		if not live.has(id):
			_car_seen.erase(id)
			_car_filed.erase(id)
			remove(id)


static func _look_at_car(car: Node3D) -> void:
	var id := car.get_instance_id()
	if not car.is_inside_tree() or car.is_queued_for_deletion() or not car.is_visible_in_tree():
		_car_seen.erase(id)
		remove(id)
		return
	var at := car.global_position
	var yaw := car.global_rotation.y
	var seen: Variant = _car_seen.get(id)
	_car_seen[id] = [at, yaw]
	if seen == null:
		return
	var still := (seen[0] as Vector3).distance_to(at) <= CAR_STILL \
		and absf(angle_difference(float(seen[1]), yaw)) <= CAR_TURN
	if not still:
		_car_filed.erase(id)
		remove(id)
		return
	# Parked and already filed where it stands: nothing to rebuild (most of
	# the city's cars, every look).
	var filed: Variant = _car_filed.get(id)
	if filed != null and has(id) and (filed[0] as Vector3).distance_to(at) <= SAME \
			and absf(angle_difference(float(filed[1]), yaw)) <= 0.01:
		return
	_car_filed[id] = [at, yaw]
	var local := car_footprint(car)
	if local.size != Vector3.ZERO and put(id, Kind.VEHICLE, make_box(car.global_transform, local)) \
			and not _car_hooked.has(id):
		# Freed or taken off the map: out of the grid at once, not at the
		# next scan.
		_car_hooked[id] = true
		car.tree_exiting.connect(_car_gone.bind(id), CONNECT_ONE_SHOT)


static func _car_gone(id: int) -> void:
	_car_seen.erase(id)
	_car_filed.erase(id)
	_car_hooked.erase(id)
	remove(id)


## A car's chassis collision in its own frame, cached per scene.
static func car_footprint(car: Node3D) -> AABB:
	var key := car.scene_file_path
	if key != "" and _car_shapes.has(key):
		return _car_shapes[key]
	var out := AABB()
	var any := false
	for child: Node in car.get_children():
		var cs := child as CollisionShape3D
		if cs == null or cs.disabled or cs.shape == null:
			continue
		var box := cs.transform * _shape_aabb(cs.shape)
		out = box if not any else out.merge(box)
		any = true
	if not any:
		out = AABB()
	if key != "":
		_car_shapes[key] = out
	return out
