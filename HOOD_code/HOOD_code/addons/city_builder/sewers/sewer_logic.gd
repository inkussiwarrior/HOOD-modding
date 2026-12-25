@tool
extends RefCounted

## Pure placement maths for the Sewers tab (no editor calls, so
## sewers_check.gd runs it headless): the chunk catalog, the 4 m module grid,
## connector snapping, corridor runs and which openings stay capped.
##
## Grid: cell (i, j) spans x 4i..4i+4, z 4j..4j+4; its floor centre is
## (4i + 2, depth, 4j + 2). Connectors sit on cell edges, so a connector's
## coordinate along its facing is a multiple of 4 and across it is 4k + 2.

const MODULE := 4.0
const CONNECTOR_GROUP := &"cb_connector"
const DIR := "res://scenes/world/sewers/"
## Sides: 0 north (-Z), 1 east (+X), 2 south (+Z), 3 west (-X); mask bit = 1 << side.
const SIDES: Array[Vector3] = [Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(-1, 0, 0)]
## Sewer floors the depth selector offers (one stair chunk drops 4 m).
const DEPTHS: Array[float] = [-4.0, -8.0, -12.0, -16.0, -20.0, -24.0, -28.0]
## How close (m) a dragged piece's connector must come to a free one to snap.
const SNAP_REACH := 3.0

## The tab's items, in list order. kind: run (single-cell corridor piece the
## drag can lay), piece, entrance (placed at street level), venue.
const ITEMS: Array[Dictionary] = [
	{"id": &"straight", "name": "Straight", "file": "corridor_straight", "kind": &"run"},
	{"id": &"straight_lamp", "name": "Straight + lamp", "file": "corridor_straight_lamp", "kind": &"run"},
	{"id": &"corner", "name": "Corner", "file": "corridor_corner", "kind": &"run"},
	{"id": &"t", "name": "T junction", "file": "corridor_t", "kind": &"run"},
	{"id": &"cross", "name": "Crossing", "file": "corridor_cross", "kind": &"run"},
	{"id": &"dead_end", "name": "Dead end", "file": "corridor_dead_end", "kind": &"run"},
	{"id": &"room", "name": "Cistern room 12 m", "file": "sewer_room", "kind": &"piece"},
	{"id": &"stair", "name": "Stair down 4 m", "file": "sewer_stair", "kind": &"piece"},
	{"id": &"stairwell", "name": "Entrance: stairwell", "file": "entrance_stairwell", "kind": &"entrance"},
	{"id": &"kiosk", "name": "Entrance: kiosk", "file": "entrance_kiosk", "kind": &"entrance"},
	{"id": &"black_market", "name": "Old market room", "file": "venue_black_market", "kind": &"venue"},
	{"id": &"casino", "name": "Lucky 14 casino", "file": "venue_casino", "kind": &"venue"},
	{"id": &"sewer_stash", "name": "Sewer Stash (heist)", "file": "venue_sewer_stash", "kind": &"venue"},
	{"id": &"gardener", "name": "Gardener's flat", "file": "venue_gardener", "kind": &"venue"},
]
## Run pieces by their local open mask (north = 1, east = 2, south = 4, west = 8).
const RUN_BASE := {
	&"dead_end": 1, &"straight": 5, &"straight_lamp": 5, &"corner": 3, &"t": 7, &"cross": 15,
}

static var _conn_cache: Dictionary = {}
static var _aabb_cache: Dictionary = {}


static func path_of(id: StringName) -> String:
	for item: Dictionary in ITEMS:
		if item["id"] == id:
			return DIR + String(item["file"]) + ".tscn"
	return ""


static func item_for_path(path: String) -> Dictionary:
	for item: Dictionary in ITEMS:
		if DIR + String(item["file"]) + ".tscn" == path:
			return item
	return {}


static func is_run_path(path: String) -> bool:
	var item := item_for_path(path)
	return not item.is_empty() and item["kind"] == &"run"


# --- scene data -------------------------------------------------------------------


## Local transforms of a scene's connectors (Marker3D in [constant CONNECTOR_GROUP]).
static func scene_connectors(path: String) -> Array[Transform3D]:
	if not _conn_cache.has(path):
		_read_scene(path)
	return _conn_cache.get(path, [] as Array[Transform3D])


## The scene's mesh bounds in its own space (labels left out).
static func scene_aabb(path: String) -> AABB:
	if not _aabb_cache.has(path):
		_read_scene(path)
	return _aabb_cache.get(path, AABB())


static func _read_scene(path: String) -> void:
	var conns: Array[Transform3D] = []
	var box := AABB()
	var scene := load(path) as PackedScene if ResourceLoader.exists(path) else null
	if scene != null:
		var root := scene.instantiate() as Node3D
		if root != null:
			for m: Marker3D in node_connectors(root):
				conns.append(_to_root(m, root))
			var first := true
			if root.has_meta(&"cb_bounds"):
				box = root.get_meta(&"cb_bounds")
				first = false
			for mi: Node in root.find_children("*", "MeshInstance3D", true, false):
				var mesh := (mi as MeshInstance3D).mesh
				if mesh == null:
					continue
				var b := _to_root(mi as Node3D, root) * mesh.get_aabb()
				box = b if first else box.merge(b)
				first = false
			root.free()
	_conn_cache[path] = conns
	_aabb_cache[path] = box


static func _to_root(node: Node3D, root: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != root:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf


## Connector markers anywhere under [param node] (instanced chunks included).
static func node_connectors(node: Node) -> Array[Marker3D]:
	var out: Array[Marker3D] = []
	for m: Node in node.find_children("*", "Marker3D", true, false):
		if m.is_in_group(CONNECTOR_GROUP):
			out.append(m as Marker3D)
	return out


static func cap_of(marker: Node) -> Node3D:
	return marker.get_node_or_null(^"Cap") as Node3D


# --- directions and the grid ------------------------------------------------------


## The flat direction a connector opens towards (its -Z).
static func out_dir(xf: Transform3D) -> Vector3:
	var d := -xf.basis.z
	d.y = 0.0
	return d.normalized()


static func side_of(dir: Vector3) -> int:
	var best := 0
	var best_dot := -2.0
	for s in 4:
		var dot := SIDES[s].dot(dir)
		if dot > best_dot:
			best_dot = dot
			best = s
	return best


static func yaw_basis(quarter_turns: int) -> Basis:
	return Basis(Vector3.UP, wrapi(quarter_turns, 0, 4) * PI * 0.5)


## The open mask of a run piece turned by [param quarter_turns].
static func rotate_mask(mask: int, quarter_turns: int) -> int:
	var out := 0
	for s in 4:
		if mask & (1 << s):
			out |= 1 << side_of(yaw_basis(quarter_turns) * SIDES[s])
	return out


## Run piece id and quarter turns for an open mask (0 when nothing fits).
static func piece_for_mask(mask: int, lamp := false) -> Array:
	var order: Array[StringName] = [&"dead_end", &"straight_lamp" if lamp else &"straight", &"corner", &"t", &"cross"]
	for id: StringName in order:
		for k in 4:
			if rotate_mask(RUN_BASE[id], k) == mask:
				return [id, k]
	return []


static func cell_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / MODULE), floori(p.z / MODULE))


static func cell_center(cell: Vector2i, depth: float) -> Vector3:
	return Vector3(cell.x * MODULE + MODULE * 0.5, depth, cell.y * MODULE + MODULE * 0.5)


## [param xf] moved so its first connector lands on the grid (y kept).
static func grid_snap(xf: Transform3D, conns: Array[Transform3D]) -> Transform3D:
	if conns.is_empty():
		var c := cell_center(cell_of(xf.origin), xf.origin.y)
		return Transform3D(xf.basis, c)
	var conn := xf * conns[0]
	var p := conn.origin
	var o := out_dir(conn)
	var snapped := p
	if absf(o.x) > 0.5:
		snapped.x = roundf(p.x / MODULE) * MODULE
		snapped.z = floorf(p.z / MODULE) * MODULE + MODULE * 0.5
	else:
		snapped.z = roundf(p.z / MODULE) * MODULE
		snapped.x = floorf(p.x / MODULE) * MODULE + MODULE * 0.5
	return Transform3D(xf.basis, xf.origin + (snapped - p))


## Snaps a piece at [param origin] turned [param quarter_turns] onto the best
## free connector: {xform, target (Transform3D of the joined connector),
## turns}, or {} when none is within [constant SNAP_REACH]. [param free] is an
## Array of world Transform3D. Only connectors whose height matches the
## piece's (origin.y + local y) are used, and a turn close to the asked one
## wins over a slightly nearer connector.
static func snap_to_free(origin: Vector3, quarter_turns: int, conns: Array[Transform3D], free: Array) -> Dictionary:
	var best := {}
	var best_score := INF
	for t: Transform3D in free:
		var want := -out_dir(t)
		for c: Transform3D in conns:
			var local_out := out_dir(c)
			for k in 4:
				var basis := yaw_basis(k)
				if (basis * local_out).dot(want) < 0.99:
					continue
				var conn_world := origin + basis * c.origin
				if absf(conn_world.y - t.origin.y) > 0.5:
					continue
				var gap := Vector2(conn_world.x - t.origin.x, conn_world.z - t.origin.z).length()
				if gap > SNAP_REACH:
					continue
				var turn_off := absi(wrapi(k - quarter_turns + 2, 0, 4) - 2)
				var score := gap + turn_off * 0.75
				if score < best_score:
					best_score = score
					best = {"xform": Transform3D(basis, t.origin - basis * c.origin), "target": t, "turns": k}
	return best


# --- connector pairing and caps ---------------------------------------------------


static func conn_key(p: Vector3) -> Vector3i:
	return Vector3i(roundi(p.x * 10.0), roundi(p.y * 10.0), roundi(p.z * 10.0))


## [param conns]: Array of {id (owner chunk), xform (world)}. Returns the
## indices of connectors that face another chunk's connector at the same spot.
static func joined(conns: Array) -> Dictionary:
	var by_key := {}
	for i in conns.size():
		var key := conn_key((conns[i]["xform"] as Transform3D).origin)
		if not by_key.has(key):
			by_key[key] = []
		by_key[key].append(i)
	var out := {}
	for key: Vector3i in by_key:
		var list: Array = by_key[key]
		for a: int in list:
			for b: int in list:
				if a == b or conns[a]["id"] == conns[b]["id"]:
					continue
				if out_dir(conns[a]["xform"]).dot(out_dir(conns[b]["xform"])) < -0.9:
					out[a] = true
	return out


# --- corridor runs ------------------------------------------------------------------


## Cells from [param from] to [param to]: along the longer axis first, then
## the other (one bend at most).
static func run_cells(from: Vector2i, to: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = [from]
	var d := to - from
	var first_x := absi(d.x) >= absi(d.y)
	var c := from
	for leg in 2:
		var along_x := first_x == (leg == 0)
		var n := d.x if along_x else d.y
		var step := Vector2i(signi(n), 0) if along_x else Vector2i(0, signi(n))
		for i in absi(n):
			c += step
			cells.append(c)
	return cells


static func side_between(a: Vector2i, b: Vector2i) -> int:
	var d := b - a
	return side_of(Vector3(d.x, 0, d.y))


## Plans a corridor run along [param cells] at floor [param depth].
## [param occupied]: cell -> {"mask": int, "node": Variant, "id": StringName}
## for run pieces already at this depth; [param blocked]: cell -> true for
## cells other chunks cover; [param ends]: extra sides to open on the first
## and last cell (Array of two ints, -1 for none); [param lamps]: every other
## new straight gets a lamp. Returns Array of
## {cell, id, turns, xform, replaces (node or null)}; cells whose piece would
## not change are left out. Stops before the first blocked cell.
static func plan_run(cells: Array[Vector2i], depth: float, occupied: Dictionary, blocked: Dictionary,
		ends: Array = [-1, -1], lamps := true) -> Array[Dictionary]:
	var path: Array[Vector2i] = []
	for c: Vector2i in cells:
		if blocked.has(c):
			break
		path.append(c)
	var out: Array[Dictionary] = []
	for i in path.size():
		var c := path[i]
		var mask := 0
		if i > 0:
			mask |= 1 << side_between(c, path[i - 1])
		if i + 1 < path.size():
			mask |= 1 << side_between(c, path[i + 1])
		if i == 0 and ends[0] >= 0:
			mask |= 1 << int(ends[0])
		if i == path.size() - 1 and ends[1] >= 0:
			mask |= 1 << int(ends[1])
		if mask == 0:
			mask = 5
		elif mask in [1, 2, 4, 8] and not occupied.has(c):
			# Run ends are straights (sealed by their cap), so a later drag can
			# carry on from the opening.
			mask |= 1 << ((side_of_bit(mask) + 2) % 4)
		var replaces: Variant = null
		if occupied.has(c):
			var old: Dictionary = occupied[c]
			if (int(old["mask"]) | mask) == int(old["mask"]):
				continue
			mask |= int(old["mask"])
			replaces = old["node"]
		var lamp := lamps and i % 2 == 1
		var pick := piece_for_mask(mask, lamp)
		if pick.is_empty():
			continue
		out.append({
			"cell": c, "id": pick[0], "turns": pick[1], "replaces": replaces,
			"xform": Transform3D(yaw_basis(pick[1]), cell_center(c, depth)),
		})
	return out


static func side_of_bit(bit: int) -> int:
	for s in 4:
		if bit == 1 << s:
			return s
	return 0


## The world open mask of a placed run piece from its connector transforms.
static func mask_of(conns_world: Array[Transform3D]) -> int:
	var mask := 0
	for t: Transform3D in conns_world:
		mask |= 1 << side_of(out_dir(t))
	return mask
