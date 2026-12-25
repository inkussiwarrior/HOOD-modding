class_name City
extends Node3D

## The static city, built from piece scenes under [constant PIECE_DIR]. In the
## editor every piece is an ordinary scene instance: move, duplicate or delete
## it like any other node, or drop new pieces in from the FileSystem dock.
##
## Every copy of a piece shares one mesh and material resource. In game, small
## and medium meshes get a visibility range so street clutter drops out with
## distance; the ranges follow the View distance setting ([method
## PropCuller.scale_range]).
##
## [member batching] optionally merges identical meshes into one
## MultiMeshInstance3D per [member chunk_size] cell. It cuts draw calls but
## loses per-object culling, and on this map measured slower (more triangles
## drawn, shadow passes included), so it is off by default.

const PIECE_DIR := "res://scenes/world/city/pieces/"

@export var batching := false
## Side of the square cells batches are split into. Smaller cells cull
## tighter but cost more draw calls.
@export var chunk_size := 160.0

@export_group("Distance Culling")
## Meshes whose largest side, after scale, is under this many metres...
@export var small_size := 1.2
## ...stop rendering past this distance.
@export var small_range := 60.0
@export var medium_size := 4.0
@export var medium_range := 140.0
## Child nodes (categories) whose meshes are never distance culled.
@export var never_cull: Array[StringName] = [&"Terrain", &"Buildings", &"Skyline", &"Water"]
## Subtrees inside a [member never_cull] category that are culled by size all
## the same: a yard of small clutter placed as a plot under `Buildings`
## (a salvage yard, say).
@export var cull_inside: Array[NodePath] = []

var batched: Node3D


func _ready() -> void:
	if batching:
		_batch()
	else:
		_apply_ranges()


func _apply_ranges() -> void:
	var to_local := global_transform.affine_inverse()
	var roots: Array[Node] = []
	for child: Node in get_children():
		if not never_cull.has(child.name):
			roots.append(child)
	for path: NodePath in cull_inside:
		var node := get_node_or_null(path)
		if node != null:
			roots.append(node)
	for root: Node in roots:
		var found: Array[MeshInstance3D] = []
		_collect(root, found)
		for mi: MeshInstance3D in found:
			_set_range(mi, _range_for(mi.mesh.get_aabb(), (to_local * mi.global_transform).basis))


func _batch() -> void:
	var t0 := Time.get_ticks_usec()
	var found: Array[MeshInstance3D] = []
	var keep_range: Array[bool] = []
	for child: Node in get_children():
		var count := found.size()
		_collect(child, found)
		var exempt := never_cull.has(child.name)
		for i in found.size() - count:
			keep_range.append(exempt and not _culled_inside(found[count + i]))
	var to_local := global_transform.affine_inverse()
	var groups := {}
	for i in found.size():
		var mi := found[i]
		var xf := to_local * mi.global_transform
		var reach := 0.0 if keep_range[i] else _range_for(mi.mesh.get_aabb(), xf.basis)
		var cell := Vector2i(floori(xf.origin.x / chunk_size), floori(xf.origin.z / chunk_size))
		var key := [mi.mesh.get_instance_id(), mi.material_override, mi.cast_shadow, mi.layers, reach, cell]
		var group: Dictionary = groups.get(key, {})
		if group.is_empty():
			group = {"source": mi, "reach": reach, "xforms": [], "nodes": []}
			groups[key] = group
		group["xforms"].append(xf)
		group["nodes"].append(mi)
	batched = Node3D.new()
	batched.name = "Batched"
	add_child(batched)
	var merged := 0
	for key: Array in groups:
		var group: Dictionary = groups[key]
		var nodes: Array = group["nodes"]
		if nodes.size() == 1:
			_set_range(nodes[0], group["reach"])
			continue
		batched.add_child(_multimesh(group))
		merged += nodes.size()
		for mi: MeshInstance3D in nodes:
			mi.queue_free()
	print("[City] %d meshes -> %d batches (%d merged) in %.1f ms" % [found.size(),
		batched.get_child_count(), merged, (Time.get_ticks_usec() - t0) / 1000.0])


func _culled_inside(mi: MeshInstance3D) -> bool:
	for path: NodePath in cull_inside:
		var node := get_node_or_null(path)
		if node != null and node.is_ancestor_of(mi):
			return true
	return false


func _collect(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is Node3D and not (node as Node3D).visible:
		return
	if node is BuildingInterior:
		var shell := node.get_node_or_null(^"Shell")
		if shell != null:
			for mi: Node in shell.find_children("*", "MeshInstance3D", true, false):
				_add(mi as MeshInstance3D, out)
		return
	if node.scene_file_path.begins_with(PIECE_DIR):
		if node is MeshInstance3D:
			_add(node as MeshInstance3D, out)
		else:
			_add(node.get_node_or_null(^"Mesh") as MeshInstance3D, out)
		return
	for child: Node in node.get_children():
		_collect(child, out)


func _add(mi: MeshInstance3D, out: Array[MeshInstance3D]) -> void:
	if mi != null and mi.mesh != null and mi.visible and mi.get_child_count() == 0:
		out.append(mi)


func _range_for(box: AABB, basis: Basis) -> float:
	var size := (box.size * basis.get_scale().abs()).length()
	if size < small_size:
		return small_range
	if size < medium_size:
		return medium_range
	return 0.0


func _set_range(gi: GeometryInstance3D, reach: float) -> void:
	if reach <= 0.0:
		return
	gi.visibility_range_end_margin = 5.0
	PropCuller.scale_range(gi, reach)


func _multimesh(group: Dictionary) -> MultiMeshInstance3D:
	var source: MeshInstance3D = group["source"]
	var xforms: Array = group["xforms"]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = source.mesh
	mm.instance_count = xforms.size()
	var local := source.mesh.get_aabb()
	var bounds := AABB()
	for i in xforms.size():
		var xf: Transform3D = xforms[i]
		mm.set_instance_transform(i, xf)
		bounds = xf * local if i == 0 else bounds.merge(xf * local)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = String(source.mesh.resource_name).validate_node_name()
	mmi.multimesh = mm
	mmi.custom_aabb = bounds
	mmi.cast_shadow = source.cast_shadow
	mmi.layers = source.layers
	mmi.material_override = source.material_override
	_set_range(mmi, group["reach"])
	return mmi
