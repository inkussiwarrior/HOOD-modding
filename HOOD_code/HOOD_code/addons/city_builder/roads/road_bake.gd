@tool
class_name CBRoadBake
extends Node3D

## Baked road surfaces of a City Builder map (`City/Terrain/RoadsBaked`, made
## by the Roads tab's Bake button). Every [CBRoad] / [CBStairs] under the same
## parent is merged per [member chunk_size] XZ cell (by triangle centre): one
## MeshInstance3D per chunk (one surface per material) and one StaticBody3D
## per chunk (World layer, one trimesh, backface collision on, like the
## pieces), both from `.res` files written next to the map. Street lights and
## traffic lights are scenes and stay on their pieces.
##
## [b]Current or stale.[/b] [member signature] hashes everything the surfaces
## depend on: each piece's shape properties and transform, every street
## opening (`cb_surface_hole`) and [constant VERSION]. In game, when it still
## matches, the chunks are switched on and the pieces skip their own mesh and
## collision (they still spawn lamps and traffic lights). When anything
## changed since the bake, the chunks stay off and every piece builds live, so
## a piece is never drawn twice. In the editor the pieces are always live
## (picking, snapping, RMB) and the chunks stay off; the Roads tab shows
## whether the bake is current.

## Bump when the piece mesh code changes: older bakes then count as stale.
const VERSION := 3
const GROUP := &"cb_road_bake"
const NODE_NAME := "RoadsBaked"
const PIECE_GROUP := &"cb_piece"
const HOLE_GROUP := &"cb_surface_hole"
const MeshBuilder := preload("res://addons/city_builder/roads/cb_mesh.gd")

## Hash of the pieces and openings this bake was made from.
@export var signature := ""
@export var chunk_size := 128.0
## Pieces merged and chunks written (status line, checks).
@export var piece_count := 0
@export var chunk_count := 0
## Folder of the chunk `.res` files.
@export_dir var folder := ""
## Road path (from the parent) -> {lamps, lights}: piece-local transforms of
## its street lights and traffic lights at bake time, so a baked road in game
## skips its junction and sidewalk layout.
@export var layouts := {}

var _current := -1


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_apply()


## The pieces' surfaces come from this bake right now (game, and unchanged).
func active() -> bool:
	return not Engine.is_editor_hint() and is_current()


func is_current() -> bool:
	if _current < 0 or Engine.is_editor_hint():
		_current = 1 if signature != "" and compute_signature() == signature else 0
	return _current == 1


## Forget the cached answer (a piece or an opening changed).
func mark_dirty() -> void:
	_current = -1
	if is_inside_tree():
		_apply()


func _apply() -> void:
	var on := active()
	for chunk: Node in get_children():
		for c: Node in chunk.get_children():
			if c is MeshInstance3D:
				(c as MeshInstance3D).visible = on
			elif c is StaticBody3D:
				(c as StaticBody3D).process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED


## {lamps, lights} saved for [param piece], or {}.
func layout_of(piece: Node) -> Dictionary:
	return layouts.get(String(get_parent().get_path_to(piece)), {})


## The bake covering [param piece] when its surfaces come from the bake, else null.
static func covering(piece: Node) -> CBRoadBake:
	if Engine.is_editor_hint() or not piece.is_inside_tree():
		return null
	for n: Node in piece.get_tree().get_nodes_in_group(GROUP):
		var bake := n as CBRoadBake
		if bake != null and bake.get_parent() != null and bake.get_parent().is_ancestor_of(piece) and bake.active():
			return bake
	return null


## Every bake in the tree forgets its cached state (an opening moved, a piece
## was added or removed).
static func mark_all_dirty(tree: SceneTree) -> void:
	if tree == null:
		return
	for n: Node in tree.get_nodes_in_group(GROUP):
		(n as CBRoadBake).mark_dirty()


## Pieces this bake merges: every road / stair piece under its parent.
func pieces() -> Array[Node3D]:
	return pieces_under(get_parent())


static func pieces_under(root: Node) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if root == null or not root.is_inside_tree():
		return out
	for n: Node in root.get_tree().get_nodes_in_group(PIECE_GROUP):
		if root.is_ancestor_of(n) and n.has_method(&"bake_key") and not n.get(&"preview"):
			out.append(n as Node3D)
	out.sort_custom(func(a: Node, b: Node) -> bool: return String(root.get_path_to(a)) < String(root.get_path_to(b)))
	return out


func compute_signature() -> String:
	return signature_of(get_parent())


static func signature_of(root: Node) -> String:
	if root == null or not root.is_inside_tree():
		return ""
	var parts := PackedStringArray(["v%d" % VERSION])
	for p in pieces_under(root):
		parts.append("%s|%s" % [root.get_path_to(p), p.call(&"bake_key")])
	var holes: Array[String] = []
	for src: Dictionary in CBRoad.hole_sources(root.get_tree()):
		holes.append("hole|%s|%s" % [key_xform(src.xf), key_floats([(src.size as Vector2).x, (src.size as Vector2).y])])
	holes.sort()
	parts.append_array(holes)
	return "|".join(parts).sha256_text()


## Transform as text rounded to 0.1 mm (a saved and reloaded map gives the
## same key).
static func key_xform(xf: Transform3D) -> String:
	var v: Array = []
	for c: Vector3 in [xf.basis.x, xf.basis.y, xf.basis.z, xf.origin]:
		v.append_array([c.x, c.y, c.z])
	return key_floats(v)


static func key_floats(values: Array) -> String:
	var s := PackedStringArray()
	for f: float in values:
		s.append("%.4f" % (0.0 if absf(f) < 0.00005 else f))
	return ",".join(s)


# ------------------------------------------------------------------ baking

## Merges every piece under [param root] into chunks and writes them to
## [param dir] (created; old `roads_*.res` there removed first). Returns the new
## node, not in the tree: its chunks reference the saved files. [param root]
## must be in the tree and every piece rebuilt (live).
static func bake(root: Node3D, dir: String, chunk := 128.0) -> CBRoadBake:
	var list := pieces_under(root)
	var to_root := root.global_transform.affine_inverse()
	var cells := {}
	var layouts := {}
	for p in list:
		var geo: Dictionary = p.call(&"bake_geometry")
		if p is CBRoad:
			layouts[String(root.get_path_to(p))] = {"lamps": (p as CBRoad).placed_lamp_transforms(),
				"lights": (p as CBRoad).placed_traffic_light_transforms()}
		var xf: Transform3D = to_root * p.global_transform
		var b: MeshBuilder = geo.builder
		for mat: StringName in b.buckets:
			var verts: Array = b.buckets[mat][0]
			var normals: Array = b.buckets[mat][1]
			var nb := xf.basis.inverse().transposed()
			for i in range(0, verts.size(), 3):
				var v0: Vector3 = xf * (verts[i] as Vector3)
				var v1: Vector3 = xf * (verts[i + 1] as Vector3)
				var v2: Vector3 = xf * (verts[i + 2] as Vector3)
				var n: Vector3 = (nb * (normals[i] as Vector3)).normalized()
				var cell := _cell(v0, v1, v2, chunk)
				var cb := _cell_builder(cells, cell)
				if not cb.buckets.has(mat):
					cb.buckets[mat] = [[], []]
				(cb.buckets[mat][0] as Array).append_array([v0, v1, v2])
				(cb.buckets[mat][1] as Array).append_array([n, n, n])
		var faces: PackedVector3Array = geo.collision
		for i in range(0, faces.size(), 3):
			var v0: Vector3 = xf * faces[i]
			var v1: Vector3 = xf * faces[i + 1]
			var v2: Vector3 = xf * faces[i + 2]
			_cell_builder(cells, _cell(v0, v1, v2, chunk)).collision.append_array([v0, v1, v2])
	remove_files(dir)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var node := CBRoadBake.new()
	node.name = NODE_NAME
	node.chunk_size = chunk
	node.folder = dir
	node.piece_count = list.size()
	node.signature = signature_of(root)
	node.layouts = layouts
	var keys: Array = cells.keys()
	keys.sort()
	for cell: Vector2i in keys:
		var cb: MeshBuilder = cells[cell]
		var tag := "roads_%d_%d" % [cell.x, cell.y]
		var chunk_node := Node3D.new()
		chunk_node.name = "Chunk_%d_%d" % [cell.x, cell.y]
		node.add_child(chunk_node)
		var mesh := cb.to_mesh()
		if mesh.get_surface_count() > 0:
			var path := dir.path_join(tag + ".res")
			ResourceSaver.save(mesh, path, ResourceSaver.FLAG_COMPRESS)
			mesh.take_over_path(path)
			var mi := MeshInstance3D.new()
			mi.name = "Mesh"
			mi.mesh = mesh
			mi.visible = false
			chunk_node.add_child(mi)
		var shape := cb.to_shape()
		if shape != null:
			var path := dir.path_join(tag + "_col.res")
			ResourceSaver.save(shape, path, ResourceSaver.FLAG_COMPRESS)
			shape.take_over_path(path)
			var body := StaticBody3D.new()
			body.name = "Body"
			body.collision_layer = 1
			body.collision_mask = 0
			body.process_mode = Node.PROCESS_MODE_DISABLED
			var cs := CollisionShape3D.new()
			cs.name = "Shape"
			cs.shape = shape
			body.add_child(cs)
			chunk_node.add_child(body)
		node.chunk_count += 1
	return node


static func _cell(v0: Vector3, v1: Vector3, v2: Vector3, chunk: float) -> Vector2i:
	var c := (v0 + v1 + v2) / 3.0
	return Vector2i(int(floor(c.x / chunk)), int(floor(c.z / chunk)))


static func _cell_builder(cells: Dictionary, cell: Vector2i) -> MeshBuilder:
	if not cells.has(cell):
		cells[cell] = MeshBuilder.new()
	return cells[cell]


## Deletes the chunk files in [param dir] (and the folder when it ends up empty).
static func remove_files(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f: String in d.get_files():
		if f.begins_with("roads_") and (f.ends_with(".res") or f.ends_with(".res.uid")):
			d.remove(f)
	if d.get_files().is_empty() and d.get_directories().is_empty():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(dir))


## Owner for a new bake node and its chunks (so they save with the map).
static func own(node: Node, owner_node: Node) -> void:
	node.owner = owner_node
	for c: Node in node.get_children():
		own(c, owner_node)
