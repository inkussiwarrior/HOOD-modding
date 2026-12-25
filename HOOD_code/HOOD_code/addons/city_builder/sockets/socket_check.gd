@tool
class_name SocketCheck
extends RefCounted

## "Check map" for the Quest Sockets tab (editor only, also run headless by
## tools/city_builder_sockets_check.gd). Works on any world root, in the
## editor or freshly instantiated (transforms are chained by hand, no physics):
## - missing: a catalog row with no node (scene-carried rows name their scene);
##   a shop's rows only when the map has that shop ([method SocketCatalog.shop_on_map]);
## - duplicate: more nodes of one id than the code uses (first one wins);
## - underground: a solid surface right above it and no floor under it;
## - inside_wall: chest height sits inside solid geometry;
## - floating: no floor within [constant FLOOR_REACH] under it, open sky above;
## - graffiti: more than [constant SocketCatalog.GRAFFITI_MAX] spots;
## - rule: linked spots too far apart (none at the moment: [method _rules]);
## - unknown: a socket the catalog has no row for (typo in socket_id?).
## Geometry is every visible MeshInstance3D except NPCs, cars and the sockets'
## own previews, ray-tested through [TriangleMesh] (cached per mesh).

const FLOOR_REACH := 1.5
const CHEST := 1.0
const WALL_REACH := 3.0
const CEILING_REACH := 30.0
## Scene paths whose meshes are not walls (they move or stand on sockets).
const SKIP_SCENES: Array[String] = ["res://scenes/npc/", "res://scenes/vehicles/", "res://scenes/player/"]

## {kind, text, path}; path is relative to the world root ("" for none).
var problems: Array[Dictionary] = []
var scanned: Dictionary = {}

var _root: Node
var _meshes: Array[Dictionary] = []
static var _tris: Dictionary = {} ## Mesh -> {tm: TriangleMesh, faces}


static func run(root: Node) -> SocketCheck:
	var check := SocketCheck.new()
	check._run(root)
	return check


func count(kind: StringName) -> int:
	var n := 0
	for p: Dictionary in problems:
		n += 1 if p["kind"] == kind else 0
	return n


func passed() -> bool:
	return problems.is_empty()


func _run(root: Node) -> void:
	_root = root
	problems.clear()
	if root == null:
		_add(&"missing", "No scene is open.", null)
		return
	scanned = SocketCatalog.scan(root)
	var nodes: Dictionary = scanned["nodes"]
	var pools: Dictionary = scanned["pools"]
	for r: Dictionary in SocketCatalog.rows():
		if r["optional"] or nodes.has(r["key"]) or not SocketCatalog.shop_on_map(r, root):
			continue
		if not r["placeable"]:
			_add(&"missing", "%s missing: it comes with %s, place that scene." % [r["name"], String(r["with_scene"]).get_file()], null)
		else:
			_add(&"missing", "%s missing (%s, under %s)." % [r["name"], SocketCatalog.category(r["category"])["title"], r["parent"]], null)
	var seen: Dictionary = {}
	for r: Dictionary in SocketCatalog.rows():
		var key := SocketCatalog.pool_key(r["kind"], r["id"])
		if int(r["max"]) <= 0 or seen.has(key) or r["kind"] == SocketCatalog.KIND_GRAFFITI:
			continue
		seen[key] = true
		var pool: Array = pools.get(key, [])
		if pool.size() > int(r["max"]):
			var paths := pool.map(func(n: Node) -> String: return _path(n))
			_add(&"duplicate", "%s: %d placed, the game uses %d (first one wins): %s" % [r["id"], pool.size(), r["max"], ", ".join(paths)], pool[1])
	var graffiti: Array = scanned["graffiti"]
	if graffiti.size() > SocketCatalog.GRAFFITI_MAX:
		_add(&"graffiti", "%d graffiti spots, the cap is %d: remove %d." % [graffiti.size(), SocketCatalog.GRAFFITI_MAX,
			graffiti.size() - SocketCatalog.GRAFFITI_MAX], graffiti[SocketCatalog.GRAFFITI_MAX])
	for node: Node in scanned["extra"]:
		var info := SocketCatalog.classify(node)
		_add(&"unknown", "%s: %s \"%s\" is not a socket the game knows." % [_path(node), info["kind"], info["id"]], node)
	_rules(pools)
	_tris.clear()
	_collect_meshes(root)
	for pool: Array in pools.values():
		for node: Node in pool:
			_geometry(node)


## Linked spots that must sit near each other (`rule` problems). The only one
## was the dxrknet gear drop by the HQ drop-off, retired with ORDER GEAR; a
## new pair adds its distance check here.
func _rules(_pools: Dictionary) -> void:
	pass


func _geometry(node: Node) -> void:
	var info := SocketCatalog.classify(node)
	if info.is_empty() or info["kind"] in [SocketCatalog.KIND_GRAFFITI, SocketCatalog.KIND_ZONE, SocketCatalog.KIND_BUILDING]:
		return
	var p := _pos(node)
	var near := _near(p, WALL_REACH + 1.0)
	var below := _hit(near, p + Vector3(0.0, 0.25, 0.0), Vector3.DOWN, FLOOR_REACH + 0.25)
	var floor_ok: bool = not below.is_empty() and not below["back"]
	var above := _hit(_near(p, CEILING_REACH), p + Vector3(0.0, 0.05, 0.0), Vector3.UP, CEILING_REACH)
	if not above.is_empty() and above["back"] and not floor_ok:
		_add(&"underground", "%s is under a surface (%.1f m below it): raise it onto the floor." % [_path(node), above["dist"]], node)
		return
	var chest := p + Vector3(0.0, CHEST, 0.0)
	var inside := 0
	for dir: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
		var h := _hit(near, chest, dir, WALL_REACH)
		if not h.is_empty() and h["back"]:
			inside += 1
	if inside >= 2:
		_add(&"inside_wall", "%s is inside a wall or a closed building: move it into open space." % _path(node), node)
	elif below.is_empty() and above.is_empty():
		# Open sky and no floor. Under a roof it may be a generated interior
		# floor (BuildingInterior builds those in game), so that is let pass.
		_add(&"floating", "%s has no floor within %.1f m under it." % [_path(node), FLOOR_REACH], node)


# --- Geometry ----------------------------------------------------------------

func _collect_meshes(node: Node) -> void:
	var info := SocketCatalog.classify(node)
	if not info.is_empty() and info["kind"] != SocketCatalog.KIND_BUILDING:
		return # sockets, vendors: their own meshes are not the map
	var scene := node.scene_file_path
	if scene != "" and node != _root:
		for skip: String in SKIP_SCENES:
			if scene.begins_with(skip):
				return
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null and mi.visible and mi.skeleton == NodePath(""):
		var xf := _xform(mi)
		var box := xf * mi.mesh.get_aabb()
		if box.size.length() > 0.001:
			_meshes.append({"mesh": mi.mesh, "xf": xf, "inv": xf.affine_inverse(), "box": box})
	# Internal children too: City Builder roads and walk areas build their
	# meshes as internal nodes, and on a builder map they are the ground.
	for child: Node in node.get_children(true):
		_collect_meshes(child)


func _near(p: Vector3, reach: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var probe := AABB(p - Vector3(reach, reach, reach), Vector3(reach, reach, reach) * 2.0)
	for m: Dictionary in _meshes:
		if (m["box"] as AABB).intersects(probe):
			out.append(m)
	return out


## Nearest hit along a ray: {dist, back} (back = the ray hit the back of a
## face, so the start point is behind / inside that surface), or {}.
func _hit(meshes: Array[Dictionary], from: Vector3, dir: Vector3, reach: float) -> Dictionary:
	var best := {}
	for m: Dictionary in meshes:
		var tri := _tri(m["mesh"])
		if tri.is_empty():
			continue
		var tm: TriangleMesh = tri["tm"]
		var inv: Transform3D = m["inv"]
		var local_from := inv * from
		var local_to := inv * (from + dir * reach)
		var hit := tm.intersect_segment(local_from, local_to)
		if hit.is_empty():
			continue
		var at: Vector3 = (m["xf"] as Transform3D) * (hit["position"] as Vector3)
		var dist := from.distance_to(at)
		if not best.is_empty() and dist >= float(best["dist"]):
			continue
		var faces: PackedVector3Array = tri["faces"]
		var i := int(hit["face_index"]) * 3
		var n_local := (faces[i + 2] - faces[i]).cross(faces[i + 1] - faces[i])
		var n := ((m["xf"] as Transform3D).basis.inverse().transposed() * n_local).normalized()
		best = {"dist": dist, "back": n.dot(dir) > 0.2}
	return best


static func _tri(mesh: Mesh) -> Dictionary:
	if not _tris.has(mesh):
		var tm := mesh.generate_triangle_mesh()
		_tris[mesh] = {"tm": tm, "faces": tm.get_faces()} if tm != null else {}
	return _tris[mesh]


## World transform without needing the tree (a Node3D under a plain Node
## starts over, like the engine does).
func _xform(node: Node3D) -> Transform3D:
	if node.is_inside_tree():
		return node.global_transform
	var xf := node.transform
	var parent := node.get_parent()
	while parent != null and parent != _root.get_parent():
		if parent is Node3D:
			xf = (parent as Node3D).transform * xf
		else:
			break
		parent = parent.get_parent()
	return xf


func _pos(node: Node) -> Vector3:
	return _xform(node as Node3D).origin if node is Node3D else Vector3.ZERO


func _first(pools: Dictionary, kind: StringName, id: StringName) -> Node:
	var pool: Array = pools.get(SocketCatalog.pool_key(kind, id), [])
	return pool[0] if not pool.is_empty() else null


func _path(node: Node) -> String:
	return String(_root.get_path_to(node)) if node != null and _root != null else ""


func _add(kind: StringName, text: String, node: Node) -> void:
	problems.append({"kind": kind, "text": text, "path": _path(node)})
