@tool
class_name CBContext
extends RefCounted

## Services shared by every City Builder tab: the edited map, undoable scene
## edits, picking, snapping and the snap highlight. Contract:
## .claude/team/CITY_BUILDER.md.
##
## Picking is [CBPickIndex] (mesh AABB + triangle tests, kept in sync with
## the scene tree), with the active street level as a fallback plane. Street
## levels are saved on the City node (meta `cb_levels`).

## Snap settings, street level or levels changed (the dock refreshes).
signal changed

const CITY_SCRIPT := "res://scripts/world/city/city.gd"
const CONNECTOR_GROUP := &"cb_connector"
## Module pieces (roads, stairs, ...) whose meshes are internal children.
const PIECE_GROUP := &"cb_piece"
const LEVELS_META := &"cb_levels"
## Categories City never distance-culls when the builder creates the City
## (vehicles and interiors run their own culling).
const NEVER_CULL: Array[StringName] = [&"Terrain", &"Buildings", &"Interiors", &"Cars", &"Sewers", &"Skyline", &"Water"]
## How close a face must be to snap flush to a neighbour's footprint, metres.
const EDGE_REACH := 0.75
## How close a piece's connector must be to a free placed connector, metres.
const CONNECTOR_REACH := 2.5

## The City Builder EditorPlugin (for gizmo plugins, overlays, update_overlays).
var plugin: EditorPlugin
var undo: EditorUndoRedoManager
var snap_enabled := true
var grid_size := 1.0
var rotate_step_deg := 45.0
var level_height := 0.0
## Index into [method levels] of the active street level.
var level_index := 0
var picker := CBPickIndex.new()
## Renders palette thumbnails the editor has no preview for (child of the plugin).
var thumbs: CBThumbnailer

var _providers: Array[Callable] = []
var _helpers: CBHighlight
var _root: Node
var _selection_dirty := false
## Nodes moved through [method set_transform]: re-indexed after undo / redo.
var _moved: Array[Node] = []
## Node instance id -> {box: AABB, connectors: Array[Transform3D]} (local).
var _piece_cache := {}


func setup() -> void:
	thumbs = CBThumbnailer.new()
	thumbs.name = "Thumbnailer"
	plugin.add_child(thumbs)
	var tree := plugin.get_tree()
	tree.node_added.connect(_on_node_added)
	tree.node_removed.connect(_on_node_removed)
	if undo != null:
		undo.version_changed.connect(_on_version_changed)


func cleanup() -> void:
	var tree := plugin.get_tree()
	if tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)
		tree.node_removed.disconnect(_on_node_removed)
	if undo != null and undo.version_changed.is_connected(_on_version_changed):
		undo.version_changed.disconnect(_on_version_changed)
	if _helpers != null and is_instance_valid(_helpers):
		_helpers.queue_free()
	_helpers = null
	_providers.clear()
	picker.clear()
	if thumbs != null and is_instance_valid(thumbs):
		thumbs.queue_free()
	thumbs = null


func edited_root() -> Node:
	return EditorInterface.get_edited_scene_root()


# --- map structure -----------------------------------------------------------

## The edited map's City node, or null without creating it.
func find_map_root() -> Node3D:
	var root := edited_root()
	if root == null:
		return null
	# By script path, not `is City`: naming the class would compile the game's
	# scripts (and their autoload references) into every module check.
	var script := root.get_script() as Script
	if script != null and script.resource_path == CITY_SCRIPT:
		return root as Node3D
	return root.get_node_or_null(^"City") as Node3D


func map_root() -> Node3D:
	var city := find_map_root()
	if city != null:
		return city
	var root := edited_root()
	if root == null:
		return null
	city = Node3D.new()
	city.set_script(load(CITY_SCRIPT))
	city.name = "City"
	city.set(&"never_cull", NEVER_CULL.duplicate())
	root.add_child(city, true)
	city.owner = root
	EditorInterface.mark_scene_as_unsaved()
	return city


func category(name: StringName) -> Node3D:
	var city := map_root()
	if city == null:
		return null
	var node := city.get_node_or_null(NodePath(String(name))) as Node3D
	if node != null:
		return node
	node = Node3D.new()
	node.name = String(name)
	city.add_child(node, true)
	node.owner = edited_root()
	keep_pole_wires_last()
	EditorInterface.mark_scene_as_unsaved()
	return node


## The City's PoleWires node (Light Poles tab, Link wires), or null.
func pole_wires() -> Node3D:
	var city := find_map_root()
	return null if city == null else city.get_node_or_null(^"PoleWires") as Node3D


## PoleWires builds in _ready: keep it after every category so the poles
## (sidewalk lamps included) exist by then.
func keep_pole_wires_last() -> void:
	var wires := pole_wires()
	if wires != null and wires.get_index() != wires.get_parent().get_child_count() - 1:
		wires.get_parent().move_child(wires, -1)


## Street levels (heights), lowest first. 0 by default.
func levels() -> PackedFloat32Array:
	var city := find_map_root()
	if city != null and city.has_meta(LEVELS_META):
		var saved: PackedFloat32Array = city.get_meta(LEVELS_META)
		if not saved.is_empty():
			return saved
	return PackedFloat32Array([0.0])


func set_level(index: int) -> void:
	var all := levels()
	level_index = clampi(index, 0, all.size() - 1)
	level_height = all[level_index]
	changed.emit()


func step_level(delta: int) -> void:
	set_level(level_index + delta)


## Adds a street level at [param height] (saved on the City) and makes it active.
func add_level(height: float) -> void:
	var all := levels()
	if not all.has(height):
		all.append(height)
		all.sort()
		var city := map_root()
		if city == null:
			return
		city.set_meta(LEVELS_META, all)
		EditorInterface.mark_scene_as_unsaved()
	set_level(all.find(height))


func set_snap(on: bool) -> void:
	snap_enabled = on
	changed.emit()


func set_grid(size: float) -> void:
	grid_size = size
	changed.emit()


func set_rotate_step(deg: float) -> void:
	rotate_step_deg = deg
	changed.emit()


# --- helpers / previews ------------------------------------------------------

## The editor-only helper node (highlight layers, ghosts) of the edited scene.
## Never saved, never picked. Null without an edited scene.
func helpers() -> CBHighlight:
	var root := edited_root()
	if root == null:
		return null
	if _helpers != null and is_instance_valid(_helpers) and _helpers.get_parent() == root:
		return _helpers
	if _helpers != null and is_instance_valid(_helpers):
		_helpers.queue_free()
	_helpers = CBHighlight.new()
	root.add_child(_helpers, false, Node.INTERNAL_MODE_BACK)
	picker.skip = _helpers
	return _helpers


## Parent for module preview nodes (not saved, not picked).
func preview_parent() -> Node3D:
	var h := helpers()
	return null if h == null else h.ghosts


## Node3D, AABB or Array of Vector3 points; null clears.
func highlight(target) -> void:
	var h := helpers()
	if h == null:
		return
	h.set_lines(&"snap", highlight_lines(target), CBHighlight.SNAP_COLOR)


## Line segments [method highlight] draws for a target (other layers reuse it).
func highlight_lines(target) -> PackedVector3Array:
	if target == null:
		return PackedVector3Array()
	if target is Node3D:
		if not is_instance_valid(target) or not (target as Node3D).is_inside_tree():
			return PackedVector3Array()
		var node := target as Node3D
		if node.is_in_group(CONNECTOR_GROUP):
			return CBHighlight.connector_lines(node.global_transform)
		return CBHighlight.box_lines(node.global_transform, piece_info(node)["box"])
	if target is AABB:
		return CBHighlight.box_lines(Transform3D.IDENTITY, target)
	if target is Vector3:
		return CBHighlight.cross_lines(target)
	if target is Array or target is PackedVector3Array:
		return CBHighlight.points_lines(Array(target))
	return PackedVector3Array()


# --- picking -----------------------------------------------------------------

func _sync() -> void:
	var root := edited_root()
	if root != _root or picker.root != root:
		_root = root
		_piece_cache.clear()
		helpers()
		picker.rebuild(root)
		_selection_dirty = false
	if _selection_dirty:
		_selection_dirty = false
		_piece_cache.clear()
		for node: Node in EditorInterface.get_selection().get_top_selected_nodes():
			picker.refresh_tree(node)
		for node: Node in _moved:
			picker.refresh_tree(node)


## Re-index a subtree after a module rebuilt or moved its meshes.
func notify_changed(node: Node) -> void:
	_piece_cache.erase(node.get_instance_id())
	picker.refresh_tree(node)
	_moved.erase(node)
	_moved.append(node)
	if _moved.size() > 32:
		_moved.remove_at(0)


func _on_node_added(node: Node) -> void:
	if node is MeshInstance3D and _root != null and is_instance_valid(_root) and _root.is_ancestor_of(node):
		picker.queue_add(node as MeshInstance3D)


func _on_node_removed(node: Node) -> void:
	if node is MeshInstance3D:
		picker.remove(node)
	elif node is Node3D:
		_piece_cache.erase(node.get_instance_id())


func _on_version_changed() -> void:
	_selection_dirty = true


## {position, normal, collider, distance, plane} under the mouse, or {}.
## collider is the MeshInstance3D hit (null on the level plane fallback).
## Meshes under [param exclude] (a Node or an Array of Nodes) are skipped.
func raycast(camera: Camera3D, mouse: Vector2, exclude = null) -> Dictionary:
	_sync()
	var from := camera.project_ray_origin(mouse)
	var dir := camera.project_ray_normal(mouse)
	var hit := picker.raycast(from, dir, minf(camera.far, 4000.0), _exclude_list(exclude))
	if not is_zero_approx(dir.y):
		var t := (level_height - from.y) / dir.y
		if t > 0.0 and (hit.is_empty() or t < float(hit["distance"]) - 0.01):
			return {"position": from + dir * t, "normal": Vector3.UP, "collider": null, "distance": t, "plane": true}
	if not hit.is_empty():
		hit["plane"] = false
	return hit


## Surface height under [param p] (within a few metres), or [param fallback].
func ground_y(p: Vector3, fallback: float, exclude = null) -> float:
	_sync()
	var y := picker.ground_y(p, 1.5, 6.0, _exclude_list(exclude))
	return fallback if is_nan(y) else y


func _exclude_list(exclude) -> Array:
	var out: Array = []
	if exclude is Node:
		out.append(exclude)
	elif exclude is Array:
		out.append_array(exclude)
	if _helpers != null and is_instance_valid(_helpers):
		out.append(_helpers)
	return out


## The placed piece a hit node belongs to: the nearest ancestor-or-self in
## group `cb_piece`, else the child of a category. Climbs through internal
## children. Null outside the City.
func placed_root_of(node: Node) -> Node3D:
	var city := find_map_root()
	if city == null or node == null or not city.is_ancestor_of(node):
		return null
	var n := node
	while n != null and n != city:
		if n.is_in_group(PIECE_GROUP) and n is Node3D:
			return n as Node3D
		var parent := n.get_parent()
		if parent != null and parent.get_parent() == city:
			return n as Node3D
		n = parent
	return null


## Name of the City category [param node] sits under (&"" outside the City).
func category_of(node: Node) -> StringName:
	var city := find_map_root()
	var n := node
	while n != null and n.get_parent() != null:
		if n.get_parent() == city:
			return n.name
		n = n.get_parent()
	return &""


## Placed roots (children of a category) whose meshes overlap [param box].
func roots_near(box: AABB, exclude = null) -> Array[Node3D]:
	_sync()
	var out: Array[Node3D] = []
	var skip := _exclude_list(exclude)
	for mi: MeshInstance3D in picker.query_box(box):
		var excluded := false
		for ex: Node in skip:
			if ex == mi or ex.is_ancestor_of(mi):
				excluded = true
				break
		if excluded:
			continue
		var root := placed_root_of(mi)
		if root != null and not out.has(root):
			out.append(root)
	return out


## Local merged mesh bounds and connector transforms of a piece (cached).
## {box: AABB, connectors: Array[Transform3D]}, both in the piece's space.
func piece_info(piece: Node3D) -> Dictionary:
	var id := piece.get_instance_id()
	if _piece_cache.has(id):
		return _piece_cache[id]
	var connectors: Array[Transform3D] = []
	var inv := piece.global_transform.affine_inverse() if piece.is_inside_tree() else Transform3D.IDENTITY
	for m: Node in piece.find_children("*", "Marker3D", true, false):
		if m.is_in_group(CONNECTOR_GROUP):
			connectors.append(inv * (m as Node3D).global_transform if piece.is_inside_tree() else _local_to(piece, m as Node3D))
	var info := {"box": CBSnap.local_bounds(piece), "connectors": connectors}
	_piece_cache[id] = info
	return info


static func _local_to(root: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != root:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf


# --- snapping ----------------------------------------------------------------

## Callable(p: Vector3, exclude: Node) -> Dictionary, same shape as snap_point.
func add_snap_provider(provider: Callable) -> void:
	if not _providers.has(provider):
		_providers.append(provider)


func remove_snap_provider(provider: Callable) -> void:
	_providers.erase(provider)


## {position, basis?, target}; target is what it snapped to, or null.
## Order: module providers, a free placed connector within reach (basis is the
## connector's, -Z outward), then the grid. Nothing snaps while snapping is off.
func snap_point(p: Vector3, exclude: Node = null) -> Dictionary:
	if not snap_enabled:
		return {"position": p, "target": null}
	for provider: Callable in _providers:
		if not provider.is_valid():
			continue
		var r: Dictionary = provider.call(p, exclude)
		if not r.is_empty() and r.get("target") != null:
			return r
	var c := nearest_connector(p, CONNECTOR_REACH, exclude)
	if c != null:
		return {"position": c.global_position, "basis": c.global_basis.orthonormalized(), "target": c}
	var q := CBSnap.grid(p, grid_size)
	q.y = ground_y(q, p.y, exclude)
	return {"position": q, "target": null}


## Free placed connectors (Marker3D in group `cb_connector` under the edited
## scene, not under [param exclude], with no other piece's connector on it).
## With [param near], only those within [param reach] of it.
func free_connectors(exclude: Node = null, near := Vector3.INF, reach := INF) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var root := edited_root()
	if root == null:
		return out
	var all: Array[Node3D] = []
	var buckets := {}
	for node: Node in plugin.get_tree().get_nodes_in_group(CONNECTOR_GROUP):
		if not (node is Node3D) or not root.is_ancestor_of(node):
			continue
		if _helpers != null and is_instance_valid(_helpers) and _helpers.is_ancestor_of(node):
			continue
		if exclude != null and (exclude == node or exclude.is_ancestor_of(node)):
			continue
		var c := node as Node3D
		all.append(c)
		var key := Vector3i((c.global_position * 5.0).round())
		(buckets.get_or_add(key, []) as Array).append(c)
	var check_near := near.is_finite()
	for c: Node3D in all:
		var p := c.global_position
		if check_near and p.distance_to(near) > reach:
			continue
		var key := Vector3i((p * 5.0).round())
		var owner_root := placed_root_of(c)
		var taken := false
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				for dz in range(-1, 2):
					for other: Node3D in buckets.get(key + Vector3i(dx, dy, dz), []):
						if other != c and other.global_position.distance_squared_to(p) < 0.0225 								and placed_root_of(other) != owner_root:
							taken = true
		if not taken:
			out.append(c)
	return out


func nearest_connector(p: Vector3, reach: float, exclude: Node = null) -> Node3D:
	var best: Node3D = null
	var best_d := reach * reach
	for c: Node3D in free_connectors(exclude, p, reach):
		var d := c.global_position.distance_squared_to(p)
		if d < best_d:
			best_d = d
			best = c
	return best


## Snaps a whole piece (a ghost preview or a carried node) placed at
## [param xform]: its own connectors onto free placed connectors, then flush
## against a neighbour footprint, then module providers, then the grid (the
## height follows the surface under the snapped point).
## {transform, target, kind ("connector", "edge", "module", "grid", "surface"
## or "" when nothing snapped), label}.
func snap_piece(piece: Node3D, xform: Transform3D, exclude: Node = null) -> Dictionary:
	var out := {"transform": xform, "target": null, "kind": "", "label": ""}
	if not snap_enabled:
		return out
	var info := piece_info(piece)
	var skip: Array = [piece] if exclude == null else [piece, exclude]
	# Connectors.
	var mine: Array[Transform3D] = info["connectors"]
	if not mine.is_empty():
		var want_yaw := CBSnap.yaw_of(xform.basis)
		var best := INF
		var radius := (info["box"] as AABB).size.length() * maxf(xform.basis.get_scale().x, 1.0) + CONNECTOR_REACH
		for c: Node3D in free_connectors(exclude, xform.origin, radius):
			if piece.is_ancestor_of(c):
				continue
			for gc: Transform3D in mine:
				var d := (xform * gc.origin).distance_to(c.global_position)
				if d > CONNECTOR_REACH:
					continue
				var seated := CBSnap.seat(gc, c.global_transform)
				var score := d + absf(angle_difference(CBSnap.yaw_of(seated.basis), want_yaw)) * 2.0
				if score < best:
					best = score
					out = {"transform": seated, "target": c, "kind": "connector", "label": _label(c)}
		if out["target"] != null:
			return out
	# Footprint edge to edge.
	var box: AABB = info["box"]
	var reach := (xform * box).grow(EDGE_REACH)
	var best_edge := INF
	for nb: Node3D in roots_near(reach, skip):
		if category_of(nb) == &"Terrain":
			continue
		var nb_box: AABB = piece_info(nb)["box"]
		if nb_box.size.y < 0.3:
			continue
		var r := CBSnap.footprint(box, xform, nb_box, nb.global_transform, EDGE_REACH)
		if not r.is_empty() and float(r["distance"]) < best_edge:
			best_edge = r["distance"]
			out = {"transform": r["transform"], "target": nb, "kind": "edge", "label": String(nb.name)}
	if out["target"] != null:
		return out
	# Module providers.
	for provider: Callable in _providers:
		if not provider.is_valid():
			continue
		var r: Dictionary = provider.call(xform.origin, exclude)
		if not r.is_empty() and r.get("target") != null:
			var xf := Transform3D(xform.basis, r["position"])
			if r.get("basis") is Basis:
				# The provider's facing, turned by the user's own E / Q rotation.
				xf.basis = (r["basis"] as Basis).orthonormalized() * xform.basis
			if r.has("surface_y"):
				xf.origin.y = float(r["surface_y"])
			var away: Vector3 = r.get("outward", Vector3.ZERO)
			if away.length() > 0.5:
				xf.origin += away.normalized() * CBSnap.push_out(box, xf, away.normalized())
			return {"transform": xf, "target": r["target"], "highlight": r.get("highlight", r["target"]),
				"kind": String(r.get("kind", "module")), "label": _label(r["target"])}
	# Grid, height from the surface under the snapped point.
	var p := CBSnap.grid(xform.origin, grid_size)
	p.y = ground_y(p, xform.origin.y, skip)
	out["transform"] = Transform3D(xform.basis, p)
	out["kind"] = "grid"
	return out


func _label(target) -> String:
	if target is Node:
		var root := placed_root_of(target)
		if root != null and root != target:
			return "%s / %s" % [root.name, (target as Node).name]
		return String((target as Node).name)
	return str(target)


## The first placed root whose meshes overlap the piece at [param xform]
## (its bounds shrunk a little and lifted off the ground so flush neighbours
## and the floor it stands on don't count), or null. Flat meshes and the
## Terrain category are ignored.
func overlapping(piece: Node3D, xform: Transform3D, exclude = null) -> Node3D:
	var box: AABB = piece_info(piece)["box"]
	box = box.grow(-0.06)
	box.position.y += 0.15
	box.size.y = maxf(box.size.y - 0.15, 0.01)
	if box.size.x <= 0.0 or box.size.z <= 0.0:
		return null
	var inv := xform.affine_inverse()
	var skip := _exclude_list(exclude)
	skip.append(piece)
	_sync()
	for mi: MeshInstance3D in picker.query_box(xform * box):
		var excluded := false
		for ex: Node in skip:
			if ex == mi or ex.is_ancestor_of(mi):
				excluded = true
				break
		if excluded:
			continue
		var world := picker.box_of(mi)
		if world.size.y < 0.3:
			continue
		var root := placed_root_of(mi)
		if root != null and category_of(root) == &"Terrain":
			continue
		var local := (inv * mi.global_transform) * mi.mesh.get_aabb()
		if local.intersects(box):
			return root if root != null else mi
	return null


# --- undoable edits ----------------------------------------------------------

func place_scene(path: String, xform: Transform3D, category_name: StringName) -> Node3D:
	var placed := place_scenes([{"path": path, "transform": xform}], category_name)
	return null if placed.is_empty() else placed[0]


## Places several scene instances as ONE undo step. [param items]: Array of
## {path, transform}. Returns the new instances (already in the scene).
## Anything placed under `Lamps` joins group `street_pole` (saved) so
## [PoleWires] finds it.
func place_scenes(items: Array, category_name: StringName, action := "") -> Array[Node3D]:
	var out: Array[Node3D] = []
	var root := edited_root()
	var parent := category(category_name)
	if root == null or parent == null or items.is_empty():
		return out
	for item: Dictionary in items:
		var packed := load(item["path"]) as PackedScene
		if packed == null:
			push_warning("City Builder: cannot load %s" % item["path"])
			continue
		var node := packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
		if node == null:
			continue
		node.name = String(item["path"]).get_file().get_basename().validate_node_name()
		node.transform = parent.global_transform.affine_inverse() * (item["transform"] as Transform3D)
		if category_name == &"Lamps":
			node.add_to_group(&"street_pole", true)
		out.append(node)
	if out.is_empty():
		return out
	if action.is_empty():
		action = "City Builder: place %s" % out[0].name if out.size() == 1 else "City Builder: place %d pieces" % out.size()
	undo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	for node: Node3D in out:
		undo.add_do_method(parent, &"add_child", node, true)
		undo.add_do_method(node, &"set_owner", root)
		undo.add_do_reference(node)
		undo.add_undo_method(parent, &"remove_child", node)
	undo.commit_action()
	return out


## One owned Node3D named [param group_name] under the category, at
## [param xform] (world), holding scene instances ([param items]: {path,
## transform (world)}), in one undo step. [param meta] goes on the group
## (saved). [param replace], when given, is removed in the same step (a stack
## grown or shrunk). The group is the placed root: RMB removes it whole, M
## moves it.
func place_group(group_name: String, xform: Transform3D, items: Array, category_name: StringName,
		meta := {}, replace: Node = null, action := "") -> Node3D:
	var root := edited_root()
	var parent := category(category_name)
	if root == null or parent == null or items.is_empty():
		return null
	var group := Node3D.new()
	group.name = group_name.validate_node_name()
	group.transform = parent.global_transform.affine_inverse() * xform
	for key: String in meta:
		group.set_meta(key, meta[key])
	var inv := xform.affine_inverse()
	var children: Array[Node3D] = []
	for item: Dictionary in items:
		var packed := load(item["path"]) as PackedScene
		if packed == null:
			continue
		var node := packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
		if node == null:
			continue
		node.name = String(item["path"]).get_file().get_basename().validate_node_name()
		node.transform = inv * (item["transform"] as Transform3D)
		group.add_child(node, true)
		children.append(node)
	undo.create_action(action if not action.is_empty() else "City Builder: place %s" % group.name, UndoRedo.MERGE_DISABLE, root)
	if replace != null and is_instance_valid(replace) and replace.get_parent() != null:
		EditorInterface.get_selection().remove_node(replace)
		var old_parent := replace.get_parent()
		undo.add_do_method(old_parent, &"remove_child", replace)
		undo.add_undo_method(old_parent, &"add_child", replace, true)
		undo.add_undo_method(old_parent, &"move_child", replace, replace.get_index())
		undo.add_undo_method(replace, &"set_owner", root)
		undo.add_undo_reference(replace)
	undo.add_do_method(parent, &"add_child", group, true)
	undo.add_do_method(group, &"set_owner", root)
	for node: Node3D in children:
		undo.add_do_method(node, &"set_owner", root)
	undo.add_do_reference(group)
	undo.add_undo_method(parent, &"remove_child", group)
	undo.commit_action()
	return group


var _scene_bounds := {}
var _scene_meta := {}


## Meta [param key] on the root of scene file [param path] (read from the
## packed state, no instance), or [param default].
func scene_meta(path: String, key: String, default: Variant = null) -> Variant:
	var cache_key := path + "|" + key
	if _scene_meta.has(cache_key):
		return _scene_meta[cache_key]
	var value: Variant = default
	var packed := load(path) as PackedScene
	if packed != null:
		var state := packed.get_state()
		for i in state.get_node_property_count(0):
			if state.get_node_property_name(0, i) == StringName("metadata/" + key):
				value = state.get_node_property_value(0, i)
	_scene_meta[cache_key] = value
	return value


## Merged mesh bounds of a scene file in its root's space (cached).
func scene_bounds(path: String) -> AABB:
	if _scene_bounds.has(path):
		return _scene_bounds[path]
	var box := AABB(Vector3(-0.5, 0.0, -0.5), Vector3.ONE)
	var packed := load(path) as PackedScene
	if packed != null:
		var node := packed.instantiate() as Node3D
		if node != null:
			box = CBSnap.local_bounds(node)
			node.free()
	_scene_bounds[path] = box
	return box


## Undoable add of a node built in code. Only [param node] gets the edited
## root as owner: a module owns (or keeps internal) its own children.
func add_node(node: Node, parent: Node, action: String) -> void:
	var root := edited_root()
	if root == null or parent == null:
		return
	undo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	undo.add_do_method(parent, &"add_child", node, true)
	undo.add_do_method(node, &"set_owner", root)
	undo.add_do_reference(node)
	undo.add_undo_method(parent, &"remove_child", node)
	undo.commit_action()


func remove(node: Node) -> void:
	remove_many([node])


## Removes several nodes as one undo step.
func remove_many(nodes: Array, action := "") -> void:
	var root := edited_root()
	if root == null:
		return
	var valid: Array[Node] = []
	for n: Node in nodes:
		if n != null and is_instance_valid(n) and n != root and n.get_parent() != null:
			valid.append(n)
	if valid.is_empty():
		return
	var selection := EditorInterface.get_selection()
	for n: Node in valid:
		selection.remove_node(n)
	if action.is_empty():
		action = "City Builder: remove %s" % valid[0].name if valid.size() == 1 else "City Builder: remove %d" % valid.size()
	undo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	for n: Node in valid:
		var parent := n.get_parent()
		undo.add_do_method(parent, &"remove_child", n)
		undo.add_undo_method(parent, &"add_child", n, true)
		undo.add_undo_method(parent, &"move_child", n, n.get_index())
		undo.add_undo_method(n, &"set_owner", n.owner)
		undo.add_undo_reference(n)
	undo.commit_action()


## Undoable move: [param from] is the transform to restore on undo (the node
## may already sit at the new one while it was being carried).
func set_transform(node: Node3D, xform: Transform3D, from: Transform3D, action := "") -> void:
	var root := edited_root()
	if root == null:
		return
	undo.create_action(action if not action.is_empty() else "City Builder: move %s" % node.name, UndoRedo.MERGE_DISABLE, root)
	undo.add_do_property(node, &"global_transform", xform)
	undo.add_undo_property(node, &"global_transform", from)
	undo.commit_action()
	_piece_cache.erase(node.get_instance_id())
	picker.refresh_tree(node)
	_moved.erase(node)
	_moved.append(node)
	if _moved.size() > 32:
		_moved.remove_at(0)
