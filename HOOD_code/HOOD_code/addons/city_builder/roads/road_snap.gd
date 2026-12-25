@tool
extends RefCounted

## Snapping maths for the Roads tab (editor only, but free of editor classes so
## `tools/city_builder_roads_check.gd` can run it headless). Works on the snap
## lines every [CBRoad] / [CBStairs] publishes ([method CBRoad.cb_snap_lines]):
## centrelines, both edges, the end edges, stair foot / top / sides.
##
## A result is {position, target, kind, outward, dir, surface_y, highlight,
## distance}: [code]position[/code] is on the line at its street height (where a
## new road point or a palette item's base goes), [code]surface_y[/code] the
## walkable top there, [code]target[/code] the piece node, [code]highlight[/code]
## the snapped line as world points (for `CBContext.highlight`), and
## [code]outward[/code] / [code]dir[/code] the line's horizontal outward normal
## and direction (zero on centrelines). Line ends ([code]kind[/code] `end` /
## `corner`) win over any point along a line inside the radius.

const GROUP := &"cb_piece"
## A new strip drawn within this angle of the edge it starts or ends on lies
## alongside it (offset by its half width) instead of straddling it.
const PARALLEL_DEG := 30.0


static func lines(tree: SceneTree, exclude: Node = null) -> Array:
	var out: Array = []
	if tree == null:
		return out
	for n: Node in tree.get_nodes_in_group(GROUP):
		if exclude != null and (n == exclude or exclude.is_ancestor_of(n)):
			continue
		if n.has_method(&"cb_snap_lines"):
			out.append_array(n.call(&"cb_snap_lines"))
	return out


static func _result(line: Dictionary, seg: int, q: Vector3, kind: StringName, dist: float) -> Dictionary:
	var pts: PackedVector3Array = line.pts
	var outs: PackedVector3Array = line.outs
	var d := Vector3.ZERO
	var a := q
	var b := q
	if pts.size() >= 2:
		a = pts[seg]
		b = pts[seg + 1]
		d = Vector3(b.x - a.x, 0.0, b.z - a.z)
		d = d.normalized() if d.length() > 0.0001 else Vector3.ZERO
	var hl: Array = []
	if line.has("highlight"):
		hl = (line.highlight as Array).duplicate()
	else:
		for p: Vector3 in pts:
			hl.append(p)
	return {
		"position": q, "target": line.node, "kind": kind, "line_kind": line.kind,
		"outward": outs[seg] if seg < outs.size() else Vector3.ZERO, "dir": d,
		"surface_y": q.y + float(line.top), "highlight": hl, "distance": dist,
		"alts": line.get("alts", []), "a": a, "b": b,
	}


## Kind of a snap on a line's end point: `end` (centreline end), `corner`
## (edge end), or the line's own kind for single points (`junction`,
## `junction_corner`).
static func _point_kind(line: Dictionary) -> StringName:
	if (line.pts as PackedVector3Array).size() == 1:
		return line.kind
	return &"end" if line.kind == &"centre" else &"corner"


## Nearest snap within [param radius] metres of [param p] (3D distance).
static func nearest_world(all: Array, p: Vector3, radius: float) -> Dictionary:
	var best_pt := {}
	var best_line := {}
	for line: Dictionary in all:
		var pts: PackedVector3Array = line.pts
		if pts.is_empty():
			continue
		var last := pts.size() - 1
		for e: int in [0, last]:
			var dist := pts[e].distance_to(p)
			if dist <= radius and (best_pt.is_empty() or dist < float(best_pt.distance)):
				best_pt = _result(line, maxi(mini(e, last - 1), 0), pts[e], _point_kind(line), dist)
		if not line.along:
			continue
		for i in last:
			var q := Geometry3D.get_closest_point_to_segment(p, pts[i], pts[i + 1])
			var dist := q.distance_to(p)
			if dist <= radius and (best_line.is_empty() or dist < float(best_line.distance)):
				best_line = _result(line, i, q, line.kind, dist)
	return best_pt if not best_pt.is_empty() else best_line


## Nearest snap within [param px] pixels of the mouse, measured on screen, so
## pieces on other street levels snap where they are drawn.
static func nearest_screen(all: Array, camera: Camera3D, mouse: Vector2, px: float) -> Dictionary:
	var best_pt := {}
	var best_line := {}
	var from := camera.project_ray_origin(mouse)
	var to := from + camera.project_ray_normal(mouse) * 4000.0
	for line: Dictionary in all:
		var pts: PackedVector3Array = line.pts
		if pts.is_empty():
			continue
		var last := pts.size() - 1
		for e: int in [0, last]:
			if camera.is_position_behind(pts[e]):
				continue
			var dist := camera.unproject_position(pts[e]).distance_to(mouse)
			if dist <= px and (best_pt.is_empty() or dist < float(best_pt.distance)):
				best_pt = _result(line, maxi(mini(e, last - 1), 0), pts[e], _point_kind(line), dist)
		if not line.along:
			continue
		for i in last:
			var cl := Geometry3D.get_closest_points_between_segments(from, to, pts[i], pts[i + 1])
			var q: Vector3 = cl[1]
			if camera.is_position_behind(q):
				continue
			var dist := camera.unproject_position(q).distance_to(mouse)
			if dist <= px and (best_line.is_empty() or dist < float(best_line.distance)):
				best_line = _result(line, i, q, line.kind, dist)
	return best_pt if not best_pt.is_empty() else best_line


## Final centreline points for a new strip [param half] wide: a point snapped
## to an edge (or an end edge) whose neighbouring segment runs along that edge
## moves out by [param half], so the new strip lies beside the piece (a
## sidewalk along a road) instead of straddling its edge. Points that meet an
## edge head on (a T junction) stay put.
## [param raw]: [{position: Vector3, snap: Dictionary}].
static func resolve_offsets(raw: Array, half: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var cos_max := cos(deg_to_rad(PARALLEL_DEG))
	for k in raw.size():
		var pos: Vector3 = raw[k].position
		var snap: Dictionary = raw[k].get("snap", {})
		if not snap.is_empty() and snap.get("line_kind", &"") != &"centre":
			# The snapped line, or at a junction corner either kerb meeting there.
			var cands: Array = [{"dir": snap.get("dir", Vector3.ZERO), "outward": snap.get("outward", Vector3.ZERO)}]
			cands.append_array(snap.get("alts", []))
			for cand: Dictionary in cands:
				var outward: Vector3 = cand.outward
				var dir: Vector3 = cand.dir
				if outward == Vector3.ZERO or dir == Vector3.ZERO:
					continue
				var along := false
				for j: int in [k - 1, k + 1]:
					if j < 0 or j >= raw.size():
						continue
					var other: Vector3 = raw[j].position
					var seg := Vector3(other.x - pos.x, 0.0, other.z - pos.z)
					if seg.length() > 0.05 and absf(seg.normalized().dot(dir)) >= cos_max:
						along = true
				if along:
					pos += outward * half
					break
		out.append(pos)
	return out


## Snaps that are points (ends, corners, midpoints, junctions), not "any
## point along a line".
const POINT_KINDS: Array[StringName] = [&"end", &"corner", &"mid", &"junction", &"junction_corner"]


## Horizontal unit direction from [param from] toward [param to], turned to
## the nearest world heading that is a multiple of [param step] (radians; 0
## along +X). Never relative to any road: a grid of streets stays exact.
static func locked_dir(from: Vector3, to: Vector3, step: float) -> Vector3:
	var d := Vector2(to.x - from.x, to.z - from.z)
	if d.length() < 0.001:
		return Vector3.RIGHT
	var ang := snappedf(d.angle(), step)
	var u := Vector2.from_angle(ang)
	# Exact zeros on the axes (cos(PI / 2) is not 0.0 in floats).
	if absf(u.x) < 1e-6:
		u.x = 0.0
	if absf(u.y) < 1e-6:
		u.y = 0.0
	return Vector3(u.x, 0.0, u.y).normalized()


## Compass-style heading of a locked direction for the overlay: +X = 0,
## -Z (north in the top view) = 90.
static func heading_deg(dir: Vector3) -> float:
	return fposmod(rad_to_deg(atan2(-dir.z, dir.x)), 360.0)


## The point of the locked line (from + dir * t) a snap lands on: where it
## crosses the snapped line (any point along an edge or centreline), else the
## snapped point projected onto it. The lock always wins.
static func on_locked_line(from: Vector3, dir: Vector3, snap: Dictionary) -> Vector3:
	var q: Vector3 = snap.position
	var sd: Vector3 = snap.get("dir", Vector3.ZERO)
	var d2 := Vector2(dir.x, dir.z)
	if not POINT_KINDS.has(snap.get("kind", &"")) and sd != Vector3.ZERO and absf(d2.cross(Vector2(sd.x, sd.z))) > 0.05:
		var hit: Variant = Geometry2D.line_intersects_line(Vector2(from.x, from.z), d2, Vector2(q.x, q.z), Vector2(sd.x, sd.z))
		if hit != null:
			var h: Vector2 = hit
			return Vector3(h.x, q.y, h.y)
	var t := Vector2(q.x - from.x, q.z - from.z).dot(d2)
	return Vector3(from.x + d2.x * t, q.y, from.z + d2.y * t)


## [param p] moved onto the line through [param origin] along [param dir]
## (horizontal unit), then along it so its main-axis coordinate is a multiple
## of [param g]: axis lines from a grid point stay on the grid exactly.
static func grid_on_line(origin: Vector3, dir: Vector3, p: Vector3, g: float) -> Vector3:
	var t := Vector2(p.x - origin.x, p.z - origin.z).dot(Vector2(dir.x, dir.z))
	var q := Vector3(origin.x + dir.x * t, p.y, origin.z + dir.z * t)
	if g <= 0.0:
		return q
	if absf(dir.x) >= absf(dir.z) and absf(dir.x) > 1e-6:
		var x := snappedf(q.x, g)
		t = (x - origin.x) / dir.x
		return Vector3(x, p.y, origin.z + dir.z * t if absf(dir.z) > 1e-6 else origin.z)
	if absf(dir.z) > 1e-6:
		var z := snappedf(q.z, g)
		t = (z - origin.z) / dir.z
		return Vector3(origin.x + dir.x * t if absf(dir.x) > 1e-6 else origin.x, p.y, z)
	return q


## A snap on "any point along" a straight, level line moved along it so its
## main-axis coordinate lands on the grid (T junctions start on the grid).
static func grid_along(snap: Dictionary, g: float) -> Vector3:
	var q: Vector3 = snap.position
	if g <= 0.0 or POINT_KINDS.has(snap.get("kind", &"")):
		return q
	var a: Vector3 = snap.get("a", q)
	var b: Vector3 = snap.get("b", q)
	var d := Vector3(b.x - a.x, 0.0, b.z - a.z)
	if d.length() < 0.01 or absf(b.y - a.y) > 0.001:
		return q
	var r := grid_on_line(a, d.normalized(), q, g)
	# Stay on the segment.
	var t := Vector2(r.x - a.x, r.z - a.z).dot(Vector2(d.x, d.z)) / d.length_squared()
	return r if t >= -0.0001 and t <= 1.0001 else q


## [param to] turned to the nearest 45 degree heading from [param from] (XZ),
## keeping its height.
static func lock_45(from: Vector3, to: Vector3) -> Vector3:
	var d := Vector2(to.x - from.x, to.z - from.z)
	if d.length() < 0.001:
		return to
	var ang := snappedf(d.angle(), PI / 4.0)
	var u := Vector2.from_angle(ang)
	var dist := d.dot(u)
	return Vector3(from.x + u.x * dist, to.y, from.z + u.y * dist)


## Grade between two points in percent (rise over horizontal run).
static func grade(a: Vector3, b: Vector3) -> float:
	var run := Vector2(b.x - a.x, b.z - a.z).length()
	if run < 0.01:
		return 0.0 if absf(b.y - a.y) < 0.01 else INF
	return absf(b.y - a.y) / run * 100.0


## Depth of the walls under a piece whose lowest point is [param min_y]: down
## to the highest street level below it (0 when none).
static func foundation_for(min_y: float, levels: PackedFloat32Array) -> float:
	var below := -INF
	for l: float in levels:
		if l < min_y - 0.01:
			below = maxf(below, l)
	return 0.0 if below == -INF else min_y - below


## Which edge of a new sidewalk (world centreline [param pts], half width
## [param half]) faces a road: CBRoad.LampSide RIGHT / LEFT, RIGHT when neither
## or both do.
static func lamp_side_for(tree: SceneTree, pts: PackedVector3Array, half: float) -> int:
	var hits := [0, 0]
	if tree == null:
		return CBRoad.LampSide.RIGHT
	var roads: Array[CBRoad] = []
	for n: Node in tree.get_nodes_in_group(GROUP):
		if n is CBRoad and CBRoad.is_road_kind((n as CBRoad).kind):
			roads.append(n)
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var d := Vector2(b.x - a.x, b.z - a.z)
		if d.length() < 0.01:
			continue
		d = d.normalized()
		var left := Vector3(-d.y, 0.0, d.x)
		for f: float in [0.25, 0.5, 0.75]:
			var m := a.lerp(b, f)
			for side in 2:
				var probe := m + left * (half + 1.0) * (1.0 if side == 0 else -1.0)
				for r in roads:
					if r.covers(probe):
						hits[side] += 1
						break
	if hits[0] > hits[1]:
		return CBRoad.LampSide.LEFT
	return CBRoad.LampSide.RIGHT
