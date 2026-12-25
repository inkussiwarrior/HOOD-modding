@tool
class_name CBPickIndex
extends RefCounted

## Mouse picking without physics (editor physics is unreliable): every visible
## MeshInstance3D under [member root] (internal children included: road pieces
## keep their generated meshes internal) is binned by its world AABB into square
## XZ cells; a ray walks the cells it crosses (nearest first), tests the
## AABBs, then the mesh triangles ([TriangleMesh], cached per mesh resource).
## Stays fast with thousands of placed scenes: a ray only touches the cells
## under it and stops once the nearest hit is closer than the next cell.
##
## The index is incremental: [method queue_add] / [method remove] as nodes
## enter and leave, [method refresh_tree] when something moved.

## Side of a cell, metres.
const CELL := 16.0
## Meshes spanning more cells than this sit in one list every ray tests.
const BIG := 64
## Most cells one ray walks.
const MAX_STEPS := 1024

## The indexed subtree (the edited scene root).
var root: Node
## Never indexed (the City Builder's own previews and helpers).
var skip: Node

## id -> [MeshInstance3D, AABB (world), Array[Vector2i] cells]
var _entries := {}
## Vector2i -> {id: true}
var _cells := {}
## {id: true}: meshes too big for cells.
var _big := {}
## Mesh instance id -> TriangleMesh (null when the mesh has no triangles).
var _tris := {}
## id -> MeshInstance3D waiting to be indexed (it may get its mesh in _ready).
var _pending := {}

var _best := INF
var _hit := {}
var _tested := {}


func clear() -> void:
	_entries.clear()
	_cells.clear()
	_big.clear()
	_pending.clear()


func rebuild(new_root: Node) -> void:
	clear()
	root = new_root
	if root != null and root.is_inside_tree():
		_add_tree(root)


func size() -> int:
	_flush()
	return _entries.size()


## A mesh entered the tree: indexed on the next query.
func queue_add(mi: MeshInstance3D) -> void:
	_pending[mi.get_instance_id()] = mi


func remove(node: Node) -> void:
	var id := node.get_instance_id()
	_pending.erase(id)
	_drop(id)


## Re-index a subtree (moved, rebuilt or shown).
func refresh_tree(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	_remove_tree(node)
	if node.is_inside_tree():
		_add_tree(node)


func _remove_tree(node: Node) -> void:
	remove(node)
	for child: Node in node.get_children(true):
		_remove_tree(child)


func _add_tree(node: Node) -> void:
	if node == skip:
		return
	if node is Node3D and not (node as Node3D).visible:
		return
	if node is MeshInstance3D:
		_add(node as MeshInstance3D)
	for child: Node in node.get_children(true):
		_add_tree(child)


func _flush() -> void:
	if _pending.is_empty():
		return
	var queued := _pending.values()
	_pending.clear()
	for mi: Object in queued:
		if is_instance_valid(mi):
			_drop(mi.get_instance_id())
			_add(mi as MeshInstance3D)


func _add(mi: MeshInstance3D) -> void:
	if mi.mesh == null or not mi.is_inside_tree() or not mi.is_visible_in_tree():
		return
	if skip != null and is_instance_valid(skip) and skip.is_ancestor_of(mi):
		return
	var box := mi.global_transform * mi.mesh.get_aabb()
	var id := mi.get_instance_id()
	var c0 := _cell_of(box.position)
	var c1 := _cell_of(box.end)
	var cells: Array[Vector2i] = []
	if (c1.x - c0.x + 1) * (c1.y - c0.y + 1) > BIG:
		_big[id] = true
	else:
		for x in range(c0.x, c1.x + 1):
			for z in range(c0.y, c1.y + 1):
				var key := Vector2i(x, z)
				cells.append(key)
				var bucket: Dictionary = _cells.get_or_add(key, {})
				bucket[id] = true
	_entries[id] = [mi, box, cells]


func _drop(id: int) -> void:
	var entry: Array = _entries.get(id, [])
	if entry.is_empty():
		return
	for key: Vector2i in entry[2]:
		var bucket: Dictionary = _cells.get(key, {})
		bucket.erase(id)
		if bucket.is_empty():
			_cells.erase(key)
	_big.erase(id)
	_entries.erase(id)


static func _cell_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.z / CELL))


## Nearest mesh hit along the ray: {position, normal, collider
## (MeshInstance3D), distance}, or {}. Meshes under any node of
## [param exclude] are skipped.
func raycast(from: Vector3, dir: Vector3, max_dist := 3000.0, exclude: Array = []) -> Dictionary:
	_flush()
	dir = dir.normalized()
	_best = max_dist
	_hit = {}
	_tested = {}
	for id: int in _big:
		_test(id, from, dir, exclude)
	var a := Vector2(from.x, from.z) / CELL
	var d := Vector2(dir.x, dir.z) * max_dist / CELL
	var cx := floori(a.x)
	var cz := floori(a.y)
	var sx := 1 if d.x > 0.0 else -1
	var sz := 1 if d.y > 0.0 else -1
	var tdx := INF if is_zero_approx(d.x) else absf(1.0 / d.x)
	var tdz := INF if is_zero_approx(d.y) else absf(1.0 / d.y)
	var tmx := INF if is_zero_approx(d.x) else (float(cx + (1 if d.x > 0.0 else 0)) - a.x) / d.x
	var tmz := INF if is_zero_approx(d.y) else (float(cz + (1 if d.y > 0.0 else 0)) - a.y) / d.y
	var t := 0.0
	for _step in MAX_STEPS:
		if t * max_dist > _best:
			break
		var bucket: Dictionary = _cells.get(Vector2i(cx, cz), {})
		for id: int in bucket:
			_test(id, from, dir, exclude)
		if tmx < tmz:
			t = tmx
			tmx += tdx
			cx += sx
		else:
			t = tmz
			tmz += tdz
			cz += sz
		if t > 1.0:
			break
	return _hit


## Ground under [param p]: the first surface a ray straight down from
## [param up] metres above it meets within [param reach] metres. NAN if none.
func ground_y(p: Vector3, up := 1.5, reach := 6.0, exclude: Array = []) -> float:
	var hit := raycast(p + Vector3.UP * up, Vector3.DOWN, up + reach, exclude)
	return NAN if hit.is_empty() else (hit["position"] as Vector3).y


func _test(id: int, from: Vector3, dir: Vector3, exclude: Array) -> void:
	if _tested.has(id):
		return
	_tested[id] = true
	var entry: Array = _entries.get(id, [])
	if entry.is_empty():
		return
	var mi: MeshInstance3D = entry[0]
	if not is_instance_valid(mi) or mi.mesh == null:
		return
	var box: AABB = (entry[1] as AABB).grow(0.02)
	if not box.has_point(from):
		var at: Variant = box.intersects_ray(from, dir)
		if at == null or from.distance_to(at) >= _best:
			return
	for ex: Node in exclude:
		if ex != null and is_instance_valid(ex) and (ex == mi or ex.is_ancestor_of(mi)):
			return
	var tm := _tri_mesh(mi.mesh)
	if tm == null:
		return
	var xf := mi.global_transform
	var inv := xf.affine_inverse()
	var r := tm.intersect_ray(inv * from, inv.basis * dir)
	if r.is_empty():
		return
	var at_world: Vector3 = xf * (r["position"] as Vector3)
	var dist := from.distance_to(at_world)
	if dist >= _best:
		return
	var normal := (xf.basis.inverse().transposed() * (r["normal"] as Vector3)).normalized()
	if normal.dot(dir) > 0.0:
		normal = -normal
	_best = dist
	_hit = {"position": at_world, "normal": normal, "collider": mi, "distance": dist}


func _tri_mesh(mesh: Mesh) -> TriangleMesh:
	var key := mesh.get_instance_id()
	if _tris.has(key):
		return _tris[key]
	var tm := mesh.generate_triangle_mesh()
	_tris[key] = tm
	return tm


## Meshes whose world AABB overlaps [param box].
func query_box(box: AABB) -> Array[MeshInstance3D]:
	_flush()
	var out: Array[MeshInstance3D] = []
	var seen := {}
	var c0 := _cell_of(box.position)
	var c1 := _cell_of(box.end)
	var ids: Array = _big.keys()
	if (c1.x - c0.x + 1) * (c1.y - c0.y + 1) <= 4096:
		for x in range(c0.x, c1.x + 1):
			for z in range(c0.y, c1.y + 1):
				ids.append_array((_cells.get(Vector2i(x, z), {}) as Dictionary).keys())
	for id: int in ids:
		if seen.has(id):
			continue
		seen[id] = true
		var entry: Array = _entries.get(id, [])
		if entry.is_empty() or not is_instance_valid(entry[0]):
			continue
		if (entry[1] as AABB).intersects(box):
			out.append(entry[0])
	return out


## World AABB the index holds for [param mi] (empty AABB when not indexed).
func box_of(mi: MeshInstance3D) -> AABB:
	var entry: Array = _entries.get(mi.get_instance_id(), [])
	return AABB() if entry.is_empty() else entry[1]
