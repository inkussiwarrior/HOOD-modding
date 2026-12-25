@tool
class_name InteriorKit
extends RefCounted

## Mesh cache for the ApartmentFurniturePSX modular kit.
##
## Kit pieces are authored on a 4 m grid: a cell is 4 x 4 x 4, its origin is
## the floor centre, and a wall piece stands 0.1 inside the cell's +Z edge.
## [BuildingInterior] places pieces in that grid ("kit space") and stretches
## the result to the shell, so every piece here is used unscaled.

const GEO_DIR := "res://assets/Furniture/ApartmentFurniturePSX/geometry/"
const PROPS_DIR := "res://assets/Furniture/ApartmentFurniturePSX/props/"
## Pieces that ship broken: piece -> [geometry from, material from].
const REPAIRS := {
	"floorHalfWood2": ["floorHalfWood", "floorWood2"],  # ships a checker placeholder
}

## How far the outside skin of a shell-side wall sits out from the wall.
const SKIN_OFFSET := 0.015

static var _parts: Dictionary = {}
static var _finished: Dictionary = {}
static var _faces: Dictionary = {}
static var _skins: Dictionary = {}
static var _arrays: Dictionary = {}
static var _skin_parts: Dictionary = {}


static func clear_cache() -> void:
	_parts.clear()
	_finished.clear()
	_faces.clear()
	_skins.clear()
	_arrays.clear()
	_skin_parts.clear()


static func has_piece(piece: String) -> bool:
	return not parts(piece).is_empty()


## Every mesh in the piece with its transform relative to the piece root.
## Pieces under props/ are found by a "props/" prefix.
static func parts(piece: String) -> Array:
	if _parts.has(piece):
		return _parts[piece]
	if REPAIRS.has(piece):
		var out_fixed := _repaired(REPAIRS[piece][0], REPAIRS[piece][1])
		_parts[piece] = out_fixed
		return out_fixed
	var out: Array = []
	var path := PROPS_DIR + piece.trim_prefix("props/") + ".glb" if piece.begins_with("props/") \
		else GEO_DIR + piece + ".glb"
	var scene := load(path) as PackedScene if ResourceLoader.exists(path) else null
	if scene == null:
		push_warning("InteriorKit: missing piece %s" % path)
	else:
		var root := scene.instantiate()
		var nodes: Array[Node] = [root]
		nodes.append_array(root.find_children("*", "MeshInstance3D", true, false))
		for node: Node in nodes:
			var mi := node as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			out.append({"name": String(mi.name), "mesh": mi.mesh, "xform": _xform_to(mi, root)})
		root.free()
	_parts[piece] = out
	return out


## Kit materials ship roughness maps and specular we never want on PSX
## surfaces. One flattened copy per source material and [param tint], which
## multiplies the albedo.
static func finish(mat: Material, tint: Color = Color.WHITE) -> Material:
	if mat == null:
		return null
	var key: Variant = mat if tint == Color.WHITE else "%d %s" % [mat.get_instance_id(), tint]
	if _finished.has(key):
		return _finished[key]
	var out := mat
	var bm := mat as BaseMaterial3D
	if bm != null:
		var flat := bm.duplicate() as BaseMaterial3D
		flat.roughness = 1.0
		flat.roughness_texture = null
		flat.metallic_texture = null
		flat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		flat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
		flat.albedo_color *= tint
		out = flat
	_finished[key] = out
	return out


## One-sided copy of [method finish] for the outside skin; null for glass and
## other see-through or unlit surfaces, which keep their one inside copy.
static func skin_material(mat: Material, tint: Color = Color.WHITE) -> Material:
	var flat := finish(mat, tint) as BaseMaterial3D
	if flat == null or flat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED 			or flat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		return null
	if _skins.has(flat):
		return _skins[flat]
	var one := flat.duplicate() as BaseMaterial3D
	one.cull_mode = BaseMaterial3D.CULL_BACK
	one.normal_enabled = false
	_skins[flat] = one
	return one


## Outside skin of one surface placed with [param basis], facing [param out]:
## [positions (basis applied, pushed out), normals, uvs, colors], shared by
## every placement with that basis. Planes facing in are turned out; pieces
## across the wall (frames, sills) keep their facing. Each face moves out
## along its normal by [constant SKIN_OFFSET], so the skin covers the inside
## copy wherever both show.
static func skin_part(mesh: Mesh, s: int, basis: Basis, out: Vector3) -> Array:
	var key := "%d %d %s %s" % [mesh.get_instance_id(), s, basis, out.snapped(Vector3.ONE * 0.001)]
	if _skin_parts.has(key):
		return _skin_parts[key]
	var tri: Array = surface_triangles(mesh, s)
	var pos: PackedVector3Array = tri[0]
	var uvs: PackedVector2Array = tri[1]
	var cols: PackedColorArray = tri[2]
	var p_out := PackedVector3Array()
	var n_out := PackedVector3Array()
	var uv_out := PackedVector2Array()
	var c_out := PackedColorArray()
	for i in range(0, pos.size() - 2, 3):
		var a := basis * pos[i]
		var b := basis * pos[i + 1]
		var c := basis * pos[i + 2]
		# Godot's front faces wind clockwise.
		var n := (c - a).cross(b - a)
		if n.length_squared() < 1e-10:
			continue
		n = n.normalized()
		var order := [i, i + 1, i + 2]
		var pts := [a, b, c]
		if n.dot(out) < -0.3:
			n = -n
			order = [i, i + 2, i + 1]
			pts = [a, c, b]
		for k in 3:
			p_out.append((pts[k] as Vector3) + n * SKIN_OFFSET)
			n_out.append(n)
			uv_out.append(uvs[order[k]])
			c_out.append(cols[order[k]] if not cols.is_empty() else Color.WHITE)
	var result := [p_out, n_out, uv_out, c_out]
	_skin_parts[key] = result
	return result


## Triangle list of one surface: [positions, uvs, colors] (colors may be empty).
static func surface_triangles(mesh: Mesh, s: int) -> Array:
	var key := "%d %d" % [mesh.get_instance_id(), s]
	if _arrays.has(key):
		return _arrays[key]
	var arrays := mesh.surface_get_arrays(s)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv_in: Variant = arrays[Mesh.ARRAY_TEX_UV]
	var col_in: Variant = arrays[Mesh.ARRAY_COLOR]
	var index: Variant = arrays[Mesh.ARRAY_INDEX]
	var pos := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var count: int = (index as PackedInt32Array).size() if index != null else verts.size()
	for i in count:
		var v: int = (index as PackedInt32Array)[i] if index != null else i
		pos.append(verts[v])
		uvs.append((uv_in as PackedVector2Array)[v] if uv_in != null else Vector2.ZERO)
		if col_in != null:
			cols.append((col_in as PackedColorArray)[v])
	var out := [pos, uvs, cols]
	_arrays[key] = out
	return out


static func _repaired(geometry: String, material: String) -> Array:
	var source := parts(material)
	var mat: Material = null
	if not source.is_empty():
		mat = (source[0]["mesh"] as Mesh).surface_get_material(0)
	var out: Array = []
	for part: Dictionary in parts(geometry):
		var mesh := (part["mesh"] as Mesh).duplicate() as ArrayMesh
		if mesh != null and mat != null:
			for s in mesh.get_surface_count():
				mesh.surface_set_material(s, mat)
		out.append({"name": part["name"], "mesh": mesh if mesh != null else part["mesh"], "xform": part["xform"]})
	return out


static func faces(mesh: Mesh) -> PackedVector3Array:
	if not _faces.has(mesh):
		_faces[mesh] = mesh.get_faces()
	return _faces[mesh]


static func _xform_to(node: Node3D, ancestor: Node) -> Transform3D:
	var xform := node.transform
	var current: Node = node.get_parent()
	while current != null and current != ancestor:
		if current is Node3D:
			xform = (current as Node3D).transform * xform
		current = current.get_parent()
	return xform


## Collects kit pieces into one mesh (a surface per material) plus one
## triangle soup for collision.
class Batch:
	var _tools: Dictionary = {}
	var _order: Array[Material] = []
	var faces := PackedVector3Array()
	var tint := Color.WHITE
	## While set (batch space, unit length), meshes added also get an outside
	## skin: a one-sided copy facing this way, [constant SKIN_OFFSET] out, for
	## walls on the building's outer edge that show from the street.
	var skin_out := Vector3.ZERO
	var _skin: Dictionary = {}
	var _skin_order: Array[Material] = []

	func add_piece(piece: String, xform: Transform3D, collide: bool = true,
			skip_parts: PackedStringArray = PackedStringArray()) -> void:
		for part: Dictionary in InteriorKit.parts(piece):
			if skip_parts.has(part["name"]):
				continue
			add_mesh(part["mesh"], xform * (part["xform"] as Transform3D), collide)

	func add_mesh(mesh: Mesh, xform: Transform3D, collide: bool = true) -> void:
		for s in mesh.get_surface_count():
			var mat := InteriorKit.finish(mesh.surface_get_material(s), tint)
			var st: SurfaceTool = _tools.get(mat)
			if st == null:
				st = SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				_tools[mat] = st
				_order.append(mat)
			st.append_from(mesh, s, xform)
			if skin_out != Vector3.ZERO:
				_add_skin(mesh, s, xform)
		if collide:
			add_collision(mesh, xform)

	func _add_skin(mesh: Mesh, s: int, xform: Transform3D) -> void:
		var mat := InteriorKit.skin_material(mesh.surface_get_material(s), tint)
		if mat == null:
			return
		var part: Array = InteriorKit.skin_part(mesh, s, xform.basis, skin_out)
		var out: Array = _skin.get(mat, [])
		if out.is_empty():
			out = [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedColorArray()]
			_skin[mat] = out
			_skin_order.append(mat)
		# Taken out while appending, so the packed arrays are not copied.
		var p_out: PackedVector3Array = out[0]
		var n_out: PackedVector3Array = out[1]
		var uv_out: PackedVector2Array = out[2]
		var c_out: PackedColorArray = out[3]
		out.fill(null)
		p_out.append_array(Transform3D(Basis.IDENTITY, xform.origin) * (part[0] as PackedVector3Array))
		n_out.append_array(part[1])
		uv_out.append_array(part[2])
		c_out.append_array(part[3])
		out[0] = p_out
		out[1] = n_out
		out[2] = uv_out
		out[3] = c_out

	## The outside skin as one mesh (a surface per material), or null.
	func commit_skin() -> ArrayMesh:
		if _skin_order.is_empty():
			return null
		var mesh := ArrayMesh.new()
		for mat: Material in _skin_order:
			var out: Array = _skin[mat]
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = out[0]
			arrays[Mesh.ARRAY_NORMAL] = out[1]
			arrays[Mesh.ARRAY_TEX_UV] = out[2]
			arrays[Mesh.ARRAY_COLOR] = out[3]
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
		return mesh

	func add_collision(mesh: Mesh, xform: Transform3D) -> void:
		faces.append_array(xform * InteriorKit.faces(mesh))

	func is_empty() -> bool:
		return _order.is_empty()

	func commit() -> ArrayMesh:
		var mesh := ArrayMesh.new()
		for mat: Material in _order:
			var st: SurfaceTool = _tools[mat]
			st.set_material(mat)
			st.commit(mesh)
		return mesh
