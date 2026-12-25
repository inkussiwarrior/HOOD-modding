@tool
class_name CBSnap
extends RefCounted

## Pure snapping maths for the City Builder (no editor, no scene tree): grid,
## angle steps, chain layout, footprint edge-to-edge and connector seating.
## Headless-tested by `tools/city_builder_check.gd`.

## Half turn around Y: turns a connector's outward -Z into the facing +Z.
const FLIP := Basis(Vector3(0, 1, 0), PI)
## Yaw difference (degrees) under which two footprints count as aligned.
const ALIGN_DEG := 10.0
## Most pieces one chain drag lays.
const MAX_CHAIN := 200


## [param p] with X and Z rounded to [param size]; Y untouched.
static func grid(p: Vector3, size: float) -> Vector3:
	if size <= 0.0:
		return p
	return Vector3(snappedf(p.x, size), p.y, snappedf(p.z, size))


static func angle(deg: float, step: float) -> float:
	return snappedf(deg, step) if step > 0.0 else deg


## Yaw (radians) of a basis around Y, from where it sends local +X.
static func yaw_of(basis: Basis) -> float:
	var x := basis.x
	return atan2(-x.z, x.x)


## Merged AABB of every visible mesh under [param root] (internal children
## included), in [param root]'s local space. Works out of the tree (walks local
## transforms). A unit box at the origin when the node has no mesh.
static func local_bounds(root: Node3D) -> AABB:
	var out := [false, AABB()]
	for child: Node in root.get_children(true):
		_merge_bounds(child, Transform3D.IDENTITY, out)
	if root is MeshInstance3D:
		_merge_bounds(root, Transform3D.IDENTITY, out, true)
	if not out[0]:
		return AABB(Vector3(-0.5, 0.0, -0.5), Vector3.ONE)
	return out[1]


static func _merge_bounds(node: Node, parent_xf: Transform3D, out: Array, self_only := false) -> void:
	var xf := parent_xf
	if node is Node3D:
		if not (node as Node3D).visible:
			return
		if not self_only:
			xf = parent_xf * (node as Node3D).transform
	var box := AABB()
	var has := false
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		box = xf * (node as MeshInstance3D).mesh.get_aabb()
		has = true
	elif node is MultiMeshInstance3D and (node as MultiMeshInstance3D).multimesh != null:
		box = xf * (node as MultiMeshInstance3D).multimesh.get_aabb()
		has = true
	if has and box.size.length() > 0.001:
		out[1] = box if not out[0] else (out[1] as AABB).merge(box)
		out[0] = true
	if self_only:
		return
	for child: Node in node.get_children(true):
		_merge_bounds(child, xf, out)


## How a chainable piece runs: along its longer horizontal side.
## {axis (0 = X, 2 = Z), length, start (local point where the run starts:
## the box's low end on that axis, mid thickness, origin height)}.
static func run_of(box: AABB) -> Dictionary:
	var axis := 0 if box.size.x >= box.size.z else 2
	var start := box.get_center()
	start.y = 0.0
	start[axis] = box.position[axis]
	return {"axis": axis, "length": maxf(box.size[axis], 0.05), "start": start}


## Unit vector a yaw sends local +X to.
static func dir_of(yaw: float) -> Vector3:
	return Vector3(cos(yaw), 0.0, -sin(yaw))


## Basis that lays a piece's run axis along [param yaw].
static func run_basis(run: Dictionary, yaw: float, scale := 1.0) -> Basis:
	var turn := yaw + (PI * 0.5 if int(run["axis"]) == 2 else 0.0)
	return Basis(Vector3.UP, turn).scaled(Vector3.ONE * scale)


## Root transform that puts the piece's run start on [param start_world],
## running along [param yaw].
static func piece_xform(run: Dictionary, yaw: float, start_world: Vector3, scale := 1.0) -> Transform3D:
	var basis := run_basis(run, yaw, scale)
	return Transform3D(basis, start_world - basis * (run["start"] as Vector3))


## The two world end points of a placed chain piece (run start, run end).
static func run_ends(run: Dictionary, xform: Transform3D) -> PackedVector3Array:
	var a: Vector3 = run["start"]
	var b := a
	b[int(run["axis"])] += float(run["length"])
	return PackedVector3Array([xform * a, xform * b])


## Pieces laid end to end from [param a] towards [param b], each
## [param length] long. The run direction snaps to [param step_deg] when > 0;
## a drag shorter than 1 cm keeps [param fallback_yaw].
## {yaw, dir, count, starts: PackedVector3Array (start point of each piece,
## at [param a]'s height)}.
static func chain(a: Vector3, b: Vector3, length: float, step_deg := 0.0, fallback_yaw := 0.0) -> Dictionary:
	var d := Vector3(b.x - a.x, 0.0, b.z - a.z)
	var yaw := fallback_yaw
	if d.length() > 0.01:
		yaw = atan2(-d.z, d.x)
		if step_deg > 0.0:
			yaw = deg_to_rad(angle(rad_to_deg(yaw), step_deg))
	var dir := dir_of(yaw)
	var along := maxf(d.dot(dir), 0.0)
	var count := clampi(roundi(along / maxf(length, 0.05)), 1, MAX_CHAIN)
	var starts := PackedVector3Array()
	for i in count:
		starts.append(a + dir * length * i)
	return {"yaw": yaw, "dir": dir, "count": count, "starts": starts}


## Moves a ghost flush against a neighbour's footprint when one of its faces
## is within [param threshold] of a neighbour face, then lines up the side
## edges when they are close too. Both boxes are local (merged mesh) AABBs;
## the ghost's yaw relative to the neighbour must be within [constant
## ALIGN_DEG] of a quarter turn (it is squared up). Returns
## {transform, distance} or {} when nothing is in reach.
static func footprint(g_box: AABB, g_xf: Transform3D, n_box: AABB, n_xf: Transform3D, threshold: float) -> Dictionary:
	var rel := n_xf.affine_inverse() * g_xf
	var rel_yaw := yaw_of(rel.basis)
	var square := snappedf(rel_yaw, PI * 0.5)
	if absf(angle_difference(rel_yaw, square)) > deg_to_rad(ALIGN_DEG):
		return {}
	rel.basis = Basis(Vector3.UP, square) * Basis.from_scale(rel.basis.get_scale())
	var gb := rel * g_box
	if gb.position.y >= n_box.end.y - 0.05 or gb.end.y <= n_box.position.y + 0.05:
		return {}
	var best_axis := -1
	var best := INF
	for axis: int in [0, 2]:
		var other := 2 - axis
		if gb.position[other] >= n_box.end[other] + threshold or gb.end[other] <= n_box.position[other] - threshold:
			continue
		for d: float in [n_box.end[axis] - gb.position[axis], n_box.position[axis] - gb.end[axis]]:
			if absf(d) <= threshold and absf(d) < absf(best):
				best = d
				best_axis = axis
	if best_axis < 0:
		return {}
	var offset := Vector3.ZERO
	offset[best_axis] = best
	var side := 2 - best_axis
	var e1: float = n_box.position[side] - gb.position[side]
	var e2: float = n_box.end[side] - gb.end[side]
	var e := e1 if absf(e1) <= absf(e2) else e2
	if absf(e) <= threshold:
		offset[side] = e
	rel.origin += offset
	return {"transform": n_xf * rel, "distance": absf(best)}


## How far a piece at [param xform] must move along [param outward] (unit,
## horizontal) so its bounds sit entirely on the outward side of the line
## through [code]xform.origin[/code] (a building flush behind a sidewalk edge).
static func push_out(box: AABB, xform: Transform3D, outward: Vector3) -> float:
	var low := INF
	for i in 8:
		low = minf(low, (xform.basis * box.get_endpoint(i)).dot(outward))
	return maxf(-low, 0.0)


## The pieces of a stack [param count] storeys tall, bottom first: one storey
## is the bottom piece alone; two are bottom + top; more put middles between.
static func stack_parts(count: int) -> PackedStringArray:
	var out := PackedStringArray()
	count = maxi(count, 1)
	for i in count:
		out.append("bottom" if i == 0 else ("top" if i == count - 1 else "middle"))
	return out


## Storeys after an up / down drag: [param start] plus one per
## [param px_per_storey] the mouse moved up from [param press_y] (screen Y
## grows downward), clamped to 1..[param most].
static func stack_count(start: int, press_y: float, mouse_y: float, px_per_storey: float, most := 60) -> int:
	return clampi(start + roundi((press_y - mouse_y) / maxf(px_per_storey, 4.0)), 1, most)


## [param y] dropped to the storey grid that starts at [param base].
static func storey_y(y: float, base: float, height: float) -> float:
	if height <= 0.0:
		return y
	return base + floorf((y - base) / height + 0.001) * height


## A wall under the mouse: the hit normal is mostly horizontal.
static func is_wall(normal: Vector3) -> bool:
	return absf(normal.normalized().y) < 0.5


## Root transform that hangs a piece on a wall: its local +Z points out along
## the wall's (horizontal) [param normal] and the back of its bounds (local
## min Z) lies on the wall at [param hit].
static func wall_attach(hit: Vector3, normal: Vector3, box: AABB) -> Transform3D:
	var n := Vector3(normal.x, 0.0, normal.z)
	n = n.normalized() if n.length() > 0.001 else Vector3.BACK
	var basis := Basis.looking_at(-n, Vector3.UP)
	return Transform3D(basis, hit - n * box.position.z)


## Corners where runs meet: [param ends] holds [point, dir (unit, from the end
## into its piece), piece id]. Two ends of different pieces within [param tol]
## (XZ; 0.5 m in Y) whose pieces do not carry straight on (they turn by more
## than [param min_turn_deg]) make a corner at their midpoint. Deduplicated.
static func corners(ends: Array, tol := 0.25, min_turn_deg := 15.0) -> PackedVector3Array:
	var out := PackedVector3Array()
	var straight := -cos(deg_to_rad(min_turn_deg))
	for i in ends.size():
		for j in range(i + 1, ends.size()):
			var a: Array = ends[i]
			var b: Array = ends[j]
			if a[2] == b[2]:
				continue
			var pa: Vector3 = a[0]
			var pb: Vector3 = b[0]
			if Vector2(pa.x - pb.x, pa.z - pb.z).length() > tol or absf(pa.y - pb.y) > 0.5:
				continue
			if (a[1] as Vector3).dot(b[1]) <= straight:
				continue
			var p := (pa + pb) * 0.5
			var dup := false
			for q: Vector3 in out:
				if q.distance_to(p) < tol:
					dup = true
					break
			if not dup:
				out.append(p)
	return out


## Root transform that seats a piece's connector (its local transform
## [param ghost_connector]) onto a placed connector ([param target], global),
## the two facing each other.
static func seat(ghost_connector: Transform3D, target: Transform3D) -> Transform3D:
	var facing := Transform3D(target.basis.orthonormalized() * FLIP, target.origin)
	var local := Transform3D(ghost_connector.basis.orthonormalized(), ghost_connector.origin)
	return facing * local.affine_inverse()
