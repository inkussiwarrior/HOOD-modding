@tool
extends RefCounted

## Triangle buckets for the City Builder's procedural pieces ([CBRoad],
## [CBStairs]): one bucket per ground material, flushed into one ArrayMesh
## (one surface per used material) and one trimesh collision shape. Runtime
## safe (the built map keeps these pieces): no editor classes.
##
## Winding follows the CityV2 ground generator (`tools/cityv2_ground.gd`):
## every triangle is given the side it faces and is flipped to Godot's
## clockwise front face, so callers never think about vertex order.

## The city's ground materials (world-planar atlas shader: UVs are not needed
## for them, but surfaces still get world XZ UVs for any material swap).
const MATERIALS := {
	&"road": "res://resources/world/downtown/dt_asphalt.tres",
	&"dark": "res://resources/world/city/g_alley.tres",
	&"walk": "res://resources/world/downtown/dt_sidewalk.tres",
	&"kerb": "res://resources/world/downtown/dt_kerb.tres",
	&"pave": "res://resources/world/downtown/dt_pave.tres",
	&"wall": "res://resources/world/city/g_wall.tres",
	&"line_y": "res://resources/world/city/g_line_yellow.tres",
	&"line_w": "res://resources/world/city/g_line_white.tres",
}
## Surface order: ground first, markings last.
const ORDER: Array[StringName] = [&"road", &"dark", &"walk", &"kerb", &"pave", &"wall", &"line_y", &"line_w"]

static var _materials := {}

## mat -> [verts Array, normals Array]
var buckets := {}
var collision: Array = []
## Added to vertices for the world-space UVs (the piece's position).
var uv_origin := Vector3.ZERO


static func material(id: StringName) -> Material:
	if not _materials.has(id):
		_materials[id] = load(MATERIALS[id])
	return _materials[id]


## One triangle facing [param facing] (any vector on its front side).
func tri(v0: Vector3, v1: Vector3, v2: Vector3, mat: StringName, facing: Vector3, collide := true) -> void:
	var geo := (v1 - v0).cross(v2 - v0)
	if geo.length_squared() < 1e-10:
		return
	if (-geo).dot(facing) < 0.0:
		var t := v1
		v1 = v2
		v2 = t
		geo = -geo
	var n := (-geo).normalized()
	if not buckets.has(mat):
		buckets[mat] = [[], []]
	(buckets[mat][0] as Array).append_array([v0, v1, v2])
	(buckets[mat][1] as Array).append_array([n, n, n])
	if collide:
		collision.append_array([v0, v1, v2])


func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, mat: StringName, facing: Vector3, collide := true) -> void:
	tri(a, b, c, mat, facing, collide)
	tri(a, c, d, mat, facing, collide)


## A flat-ish polygon given in 2D and mapped to 3D by [param to3]
## (Callable(Vector2) -> Vector3).
func polygon(poly: PackedVector2Array, to3: Callable, mat: StringName, facing: Vector3, collide := true) -> void:
	var idx := Geometry2D.triangulate_polygon(poly)
	for i in range(0, idx.size(), 3):
		tri(to3.call(poly[idx[i]]), to3.call(poly[idx[i + 1]]), to3.call(poly[idx[i + 2]]), mat, facing, collide)


## Leaves out every part of the surface inside the given rectangles (street
## openings such as sewer entrances). [param holes]: Array of {xf: Transform3D
## (rectangle centre, piece-local; the rectangle lies in its XZ plane),
## half: Vector2 (half size along its X and Z)}. Flat and sloped faces are
## clipped exactly; steep faces (kerbs, walls) whose centre is inside a
## rectangle are dropped. Collision is cut the same way.
func cut_holes(holes: Array) -> void:
	if holes.is_empty():
		return
	for mat: StringName in buckets:
		var verts: Array = buckets[mat][0]
		var normals: Array = buckets[mat][1]
		var out_v: Array = []
		var out_n: Array = []
		for i in range(0, verts.size(), 3):
			for t: Array in cut_triangle([verts[i], verts[i + 1], verts[i + 2]], holes):
				out_v.append_array(t)
				out_n.append_array([normals[i], normals[i], normals[i]])
		buckets[mat] = [out_v, out_n]
	var cut: Array = []
	for i in range(0, collision.size(), 3):
		for t: Array in cut_triangle([collision[i], collision[i + 1], collision[i + 2]], holes):
			cut.append_array(t)
	collision = cut


## [param tri] (3 Vector3) minus every hole: a list of triangles with the same
## winding.
static func cut_triangle(tri: Array, holes: Array) -> Array:
	var parts: Array = [tri]
	for hole: Dictionary in holes:
		var next: Array = []
		for t: Array in parts:
			next.append_array(_cut_one(t, hole))
		parts = next
	return parts


static func _cut_one(t: Array, hole: Dictionary) -> Array:
	var inv: Transform3D = (hole["xf"] as Transform3D).affine_inverse()
	var half: Vector2 = hole["half"]
	var q: Array[Vector2] = []
	for p: Vector3 in t:
		var l := inv * p
		q.append(Vector2(l.x, l.z))
	var lo := q[0].min(q[1]).min(q[2])
	var hi := q[0].max(q[1]).max(q[2])
	if lo.x >= half.x or hi.x <= -half.x or lo.y >= half.y or hi.y <= -half.y:
		return [t]
	var a: Vector3 = t[0]
	var b: Vector3 = t[1]
	var c: Vector3 = t[2]
	var geo := (b - a).cross(c - a)
	var flat_area := (q[1] - q[0]).cross(q[2] - q[0])
	if absf(flat_area) < 1e-6 or absf(geo.normalized().dot((hole["xf"] as Transform3D).basis.y.normalized())) < 0.5:
		var mid := (q[0] + q[1] + q[2]) / 3.0
		return [] if absf(mid.x) < half.x and absf(mid.y) < half.y else [t]
	const BIG := 100000.0
	var regions: Array[PackedVector2Array] = [
		PackedVector2Array([Vector2(-BIG, -BIG), Vector2(-half.x, -BIG), Vector2(-half.x, BIG), Vector2(-BIG, BIG)]),
		PackedVector2Array([Vector2(half.x, -BIG), Vector2(BIG, -BIG), Vector2(BIG, BIG), Vector2(half.x, BIG)]),
		PackedVector2Array([Vector2(-half.x, -BIG), Vector2(half.x, -BIG), Vector2(half.x, -half.y), Vector2(-half.x, -half.y)]),
		PackedVector2Array([Vector2(-half.x, half.y), Vector2(half.x, half.y), Vector2(half.x, BIG), Vector2(-half.x, BIG)]),
	]
	var tri2 := PackedVector2Array([q[0], q[1], q[2]])
	var out: Array = []
	for region: PackedVector2Array in regions:
		for poly: PackedVector2Array in Geometry2D.intersect_polygons(tri2, region):
			for i in range(1, poly.size() - 1):
				var p0 := _lift(poly[0], q, a, b, c, flat_area)
				var p1 := _lift(poly[i], q, a, b, c, flat_area)
				var p2 := _lift(poly[i + 1], q, a, b, c, flat_area)
				var g := (p1 - p0).cross(p2 - p0)
				if g.length_squared() < 1e-12:
					continue
				out.append([p0, p1, p2] if g.dot(geo) > 0.0 else [p0, p2, p1])
	return out


## The 3D point of the triangle (a, b, c) that projects to [param p] in the
## hole frame ([param q]: the corners projected, [param area]: their cross).
static func _lift(p: Vector2, q: Array[Vector2], a: Vector3, b: Vector3, c: Vector3, area: float) -> Vector3:
	var u := (q[1] - p).cross(q[2] - p) / area
	var v := (q[2] - p).cross(q[0] - p) / area
	return a * u + b * v + c * (1.0 - u - v)


## Triangles of the solid made by sweeping the convex profile [param profile]
## (points as (z, y)) along X from [param x0] to [param x1]: the same solid as
## a ConvexPolygonShape3D of those points, for a merged trimesh.
static func prism_faces(profile: PackedVector2Array, x0: float, x1: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n := profile.size()
	for i in range(1, n - 1):
		for x: float in [x0, x1]:
			out.append_array([Vector3(x, profile[0].y, profile[0].x), Vector3(x, profile[i].y, profile[i].x),
				Vector3(x, profile[i + 1].y, profile[i + 1].x)])
	for i in n:
		var a := profile[i]
		var c := profile[(i + 1) % n]
		var p0 := Vector3(x0, a.y, a.x)
		var p1 := Vector3(x1, a.y, a.x)
		var p2 := Vector3(x1, c.y, c.x)
		var p3 := Vector3(x0, c.y, c.x)
		out.append_array([p0, p1, p2, p0, p2, p3])
	return out


func vertex_count() -> int:
	var n := 0
	for mat: StringName in buckets:
		n += (buckets[mat][0] as Array).size()
	return n


func to_mesh() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for mat: StringName in ORDER:
		if not buckets.has(mat):
			continue
		var verts := PackedVector3Array(buckets[mat][0])
		if verts.is_empty():
			continue
		var uvs := PackedVector2Array()
		uvs.resize(verts.size())
		for i in verts.size():
			var w := verts[i] + uv_origin
			uvs[i] = Vector2(w.x, w.z) * 0.5
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(buckets[mat][1])
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var surf := mesh.get_surface_count() - 1
		mesh.surface_set_material(surf, material(mat))
		mesh.surface_set_name(surf, String(mat))
	return mesh


func to_shape() -> ConcavePolygonShape3D:
	if collision.is_empty():
		return null
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(PackedVector3Array(collision))
	return shape


## Puts [param mesh] and [param shapes] on the piece's generated children
## (internal, never owned: rebuilt from the piece's properties, never saved).
## [param parts] caches them: {mesh: MeshInstance3D, body: StaticBody3D}.
## An empty [param shapes] drops the body (previews).
static func apply(piece: Node3D, parts: Dictionary, mesh: ArrayMesh, shapes: Array) -> void:
	var mi: MeshInstance3D = parts.get("mesh")
	if mi == null:
		# A duplicated piece (Ctrl+D) may carry copies: adopt them.
		mi = piece.get_node_or_null(^"Mesh") as MeshInstance3D
		parts["mesh"] = mi
	if mi == null:
		mi = MeshInstance3D.new()
		mi.name = "Mesh"
		piece.add_child(mi, false, Node.INTERNAL_MODE_BACK)
		parts["mesh"] = mi
	mi.mesh = mesh
	var body: StaticBody3D = parts.get("body")
	if body == null:
		body = piece.get_node_or_null(^"Body") as StaticBody3D
		if body != null:
			parts["body"] = body
	if shapes.is_empty():
		if body != null:
			body.queue_free()
			parts.erase("body")
		return
	if body == null:
		body = StaticBody3D.new()
		body.name = "Body"
		body.collision_layer = 1
		body.collision_mask = 0
		piece.add_child(body, false, Node.INTERNAL_MODE_BACK)
		parts["body"] = body
	var have := body.get_child_count()
	for i in shapes.size():
		var cs: CollisionShape3D
		if i < have:
			cs = body.get_child(i)
		else:
			cs = CollisionShape3D.new()
			cs.name = "Shape%d" % i
			body.add_child(cs)
		cs.shape = shapes[i]
	for i in range(have - 1, shapes.size() - 1, -1):
		var extra := body.get_child(i)
		body.remove_child(extra)
		extra.free()


## `cb_connector` Marker3D children (-Z points out of the piece) for the core's
## connector snapping. Plain children so `get_children()` finds them, but never
## owned (not saved); an owned leftover of the same name is reused.
static func connectors(piece: Node3D, xforms: Array[Transform3D]) -> void:
	for i in maxi(xforms.size(), 4):
		var marker := piece.get_node_or_null("Connector%d" % i) as Marker3D
		if i >= xforms.size():
			if marker != null:
				piece.remove_child(marker)
				marker.free()
			continue
		if marker == null:
			marker = Marker3D.new()
			marker.name = "Connector%d" % i
			marker.add_to_group(&"cb_connector", true)
			piece.add_child(marker)
		marker.transform = xforms[i]
