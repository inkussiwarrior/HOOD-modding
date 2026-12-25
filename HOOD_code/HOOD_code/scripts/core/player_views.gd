@tool
extends Object

## Player view points cached once per physics frame. NPCs, cars and the street
## directors ask "how far is the nearest player?" hundreds of times a tick;
## walking the `player` group for each of them was a steady cost that grew with
## population. Use via `const PlayerViews := preload(...)`.
##
## [b]Cull focus[/b]: every distance cull and streamer reads a player's point
## through [method cull_point] (or [method points]). While a focus node is set
## ([method set_focus]: the opening cinematic's camera), the local player's
## point is that node instead of the body, so NPCs, cars, walkers and traffic
## stream round what is on screen, and [method points] also carries the
## focus's pre-warm points (the next shot) so they fill before the cut. Remote
## players keep their own points, and [NetInterest] never reads this (it uses
## each client's own body), so a host's focus never changes what clients get.
## The focus is held by instance id: once its node is freed or leaves the tree
## it is gone, so it cannot outlive a world unload or a quit to the menu.

static var _frame: int = -1
static var _process_frame: int = -1
static var _points: PackedVector3Array = PackedVector3Array()
static var _local_frame: int = -1
static var _local: Node3D = null
## Instance id of the cull focus node, 0 with none.
static var _focus_id: int = 0
static var _focus_extra: PackedVector3Array = PackedVector3Array()


## Makes [param node] the local player's cull point, with [param extra] world
## points streamed round as well (pre-warm). Call again to move the extras.
static func set_focus(node: Node3D, extra: PackedVector3Array = PackedVector3Array()) -> void:
	_focus_id = node.get_instance_id() if node != null else 0
	_focus_extra = extra if node != null else PackedVector3Array()
	_frame = -1


## Back to the player's own point. With [param owner_id], only when that node
## is still the focus (a late cleanup never drops a newer focus).
static func clear_focus(owner_id: int = 0) -> void:
	if owner_id != 0 and owner_id != _focus_id:
		return
	_focus_id = 0
	_focus_extra = PackedVector3Array()
	_frame = -1


## The cull focus node, or null (none, freed, or out of the tree: cleared).
static func focus() -> Node3D:
	if _focus_id == 0:
		return null
	var node := instance_from_id(_focus_id) as Node3D
	if node == null or not node.is_inside_tree():
		clear_focus()
		return null
	return node


## Where [param node] (a player) counts for distance culls and streaming: the
## cull focus for the local player while one is set, else its
## [method Player.view_position] (its car while driving).
static func cull_point(node: Node3D) -> Vector3:
	if _focus_id != 0 and node.is_in_group(&"local_player"):
		var f := focus()
		if f != null:
			return f.global_position
	if node.has_method("view_position"):
		return node.call("view_position")
	return node.global_position


## Every player's [method cull_point], plus the focus's pre-warm points. Cached
## per physics step and per drawn frame (a body moved this frame counts now).
static func points(tree: SceneTree) -> PackedVector3Array:
	var frame := Engine.get_physics_frames()
	var drawn := Engine.get_process_frames()
	if frame != _frame or drawn != _process_frame or tree == null:
		_frame = frame
		_process_frame = drawn
		_points.clear()
		if tree != null:
			for node: Node in tree.get_nodes_in_group(&"player"):
				var p := node as Node3D
				if p == null or not p.is_inside_tree():
					continue
				_points.append(cull_point(p))
			if _focus_id != 0 and focus() != null:
				_points.append_array(_focus_extra)
	return _points


static func nearest_distance(tree: SceneTree, at: Vector3) -> float:
	var best := INF
	for point: Vector3 in points(tree):
		best = minf(best, point.distance_to(at))
	return best


static func local_player(tree: SceneTree) -> Node3D:
	var frame := Engine.get_physics_frames()
	if frame != _local_frame or (_local != null and not is_instance_valid(_local)):
		_local_frame = frame
		_local = null
		if tree != null:
			var nodes := tree.get_nodes_in_group(&"local_player")
			if not nodes.is_empty():
				_local = nodes.front() as Node3D
	return _local


## Groups player view points that are within [param radius] of each other.
## Returns one centroid per cluster, so the street directors can share their
## population caps fairly between players who are far apart.
static func clusters(tree: SceneTree, radius: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var counts := PackedInt32Array()
	var r2 := radius * radius
	for point: Vector3 in points(tree):
		var joined := false
		for i in out.size():
			if Vector2(out[i].x - point.x, out[i].z - point.z).length_squared() <= r2:
				var n := counts[i]
				out[i] = (out[i] * float(n) + point) / float(n + 1)
				counts[i] = n + 1
				joined = true
				break
		if not joined:
			out.append(point)
			counts.append(1)
	return out


## Index of the cluster closest to [param at] (flat distance), or -1.
static func cluster_of(cluster_points: PackedVector3Array, at: Vector3) -> int:
	var best := -1
	var best_d := INF
	for i in cluster_points.size():
		var c := cluster_points[i]
		var d := Vector2(c.x - at.x, c.z - at.z).length_squared()
		if d < best_d:
			best_d = d
			best = i
	return best
