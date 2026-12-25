class_name NpcNav
extends Node3D

## Server-side navigation mesh for NPCs that walk off the sidewalk splines
## (hangout wanderers, fleeing citizens, cops and crews closing on a player).
##
## The world scene has no baked NavigationRegion3D, so this bakes one at
## runtime from every StaticBody3D on the World and PlacedProp layers
## (buildings, kerbs, WorldBlocks, couches, chairs, desks) once the session
## starts. Baking runs on a worker thread; until it lands, [method is_ready] is
## false and callers fall back to the old ray-probe steering in [Npc].
## Vehicles and loose rigid bodies are not part of the mesh; they move.
## Standing cars are [NavObstacles] boxes that walkers go round with a short
## [NavDetour] instead.
##
## Furniture (player-placed pieces, sale shelves, shop fixtures) is not
## parsed from the scene either: each piece is filed as footprint boxes in
## [NavObstacles] the moment it lands, moves or goes, walkers detour round
## those boxes at once, and the boxes are baked in as projected obstructions
## on the next rebake ([method request_rebake], debounced). The world
## geometry parse is cached and never repeated for furniture; merging the
## sources and the bake itself run on worker threads.
##
## Doorways are narrower than twice [constant AGENT_RADIUS], so the bake
## always closes them. Every swing door gets a NavigationLink3D across its
## frame instead, and its panel is baked as the shut slab whatever pose it is
## in. A shut door's link is only on [constant DOOR_LAYER]: cops and crews who
## breach ask for that layer and route through it, everyone else walks around.
## An open door is on [constant WALK_LAYER] as well.
##
## Everything is static so gameplay code can ask `NpcNav.find_path(a, b)`
## without holding a reference.
##
## A path query costs 1-3.5 ms on the city mesh (two closest-polygon scans
## and the A* search). NPC planning asks with [method request_path] /
## [method request_wander] instead: the query runs on a WorkerThreadPool
## thread (map queries are thread-safe) and the NPC picks the answer up a
## tick or two later ([method PathJob.is_done]).

## Multiple of the cell so the baker does not round it up with a warning. Just
## under the 0.32 m NPC capsule: the stair flights and 2.3 m rooms of the
## small apartment blocks vanish under a wider erosion.
const AGENT_RADIUS := 0.3
const AGENT_HEIGHT := 1.8
## The baker floors this to whole CELL_HEIGHT rows: 0.4 / 0.1 = 4 rows, the
## same step the NPC StepMover can climb. Building stairs have 0.31–0.34 m
## risers, so CELL_HEIGHT must stay well under that or every staircase bakes
## as a wall (0.25 m cells gave a 1-row climb and no stairs at all).
const MAX_CLIMB := 0.4
## Both cells are ours and are pushed onto the map so the region does not warn
## about a mismatch.
const CELL_SIZE := 0.15
const CELL_HEIGHT := 0.1
## The bake covers this box only (Brookhatten plus Uptown's whole collider
## envelope, x 170..840, z -110..330 in UPTOWN.md; 20.4 M grid cells). Without it the grid spans every
## parsed collider, and one body far off the map (a test pad, a prop out on
## the edge) pushes it past the engine's crash-prevention limit (30 M cells):
## the bake is refused and the NPCs are left without a navmesh. The corner is
## the two maps' own corner moved out by whole cells (80 / 320 across, 200 down), so
## the grid, and with it the mesh, is the one an unboxed bake gave. Each bake
## moves the corner in by under a cell to sit on the grid of the source it
## is given ([method bake_box_for]): a map whose colliders start elsewhere
## (Early-Access has no Uptown) still gets its own unboxed mesh, door links
## included (329 of 339 doors on Brookhatten; 327 with the corner 0.11 m off).
## `--smoke-only=nav_bake_box` fails when the map outgrows it.
const BAKE_BOX := AABB(Vector3(-180.4341, -28.263049, -113.0), Vector3(1026.0, 290.0, 448.0))
## A path whose end lands farther than this from the requested goal means the
## goal is off-mesh (inside a building, on a roof): callers treat it as no path.
const GOAL_SLACK := 1.6
## World (1) + PlacedProp (16). Furniture is a StaticBody3D box on layer 16.
const BAKE_MASK := 1 | 16
## Group tags used to split the parse into cached world + live props.
const BASE_GROUP := &"npc_nav_base"
const PROPS_GROUP := &"npc_nav_props"
## A flat's baked furniture body ([BuildingInterior]): buying the flat strips
## it (collision layer 0). Kept out of the cached world parse and parsed on
## its own (cached too): a strip calls [method request_flat_rebake].
const FLAT_FURNITURE_GROUP := &"npc_nav_flat_furniture"
## Shop fixtures that can be taken down or hidden ([BuildingInterior]
## tags them): kept out of the cached world parse like movable furniture.
const MOVABLE_GROUP := &"npc_nav_movable"
## Meta on a furniture-sized scene piece that is part of the building (a
## shop's counter desk and the till on it, [BuildingInterior]): left to the
## cached world parse like a wall, not filed as a box. A box is grown by
## [constant AGENT_RADIUS] on top of the bake's own margin, which shuts the
## keeper's gap behind a deep counter. Moved later, it becomes a movable
## ([method prop_changed]).
const WORLD_META := &"npc_nav_world"
## Placing a room of furniture triggers one rebake, not one per item.
const REBAKE_DELAY_MSEC := 2500
## The world parse runs in pieces (subtrees down to [constant PARSE_SPLIT_DEPTH]
## levels under the world root), as many per rendered frame as fit in
## [constant PARSE_BUDGET_USEC]. One parse of the whole map was a ~140 ms
## frame about 2 s into every session (the laptop pays ~2x).
const PARSE_BUDGET_USEC := 2000
const PARSE_SPLIT_DEPTH := 4
## Furniture boxes bake as holes from just under their floor up.
const FURNITURE_SINK := 0.35
## Navigation layers. The baked region is on WALK_LAYER only.
const WALK_LAYER := 1
const DOOR_LAYER := 2
## Path cost of crossing a shut door, about what the three breach ticks take
## at chase pace, so an open way round of similar length wins.
const SHUT_DOOR_COST := 6.0
## Distances out from the slab tried for each end of a door link, nearest
## first. The end has to land on the mesh on that side of the frame.
const LINK_REACH: Array[float] = [0.9, 1.3, 1.8, 2.4]
const LINKS_PER_FRAME := 3
const DOOR_HEIGHT := 2.4
## Worker-thread path queries in flight at once; past this a request waits.
const JOBS_MAX := 16

static var instance: NpcNav
## [PathJob]s whose worker task has not been waited for yet.
static var _jobs: Array[PathJob] = []
## Kill switch for the worker-thread queries (NPCs then ask on the main
## thread as before). Debug: --sync-nav.
static var async_queries := not OS.get_cmdline_user_args().has("--sync-nav")
## [method closest_point_cached]: spot -> point, for the mesh in [member _closest_mesh].
static var _closest_cache: Dictionary = {}
static var _closest_mesh: NavigationMesh
## Walkable cells of the served mesh for [NavDetour] (built per bake on a
## worker thread; null until the first one lands).
static var _index: NavDetour.MeshIndex


## One path query on a worker thread ([method NpcNav.request_path]).
## Everything but [member path] is set before the task starts; read
## [member path] only once [method is_done] is true.
class PathJob extends RefCounted:
	var map: RID
	var from: Vector3
	var to: Vector3
	var layers: int = WALK_LAYER
	## Wander pick ([method NpcNav.request_wander]): guesses tried in order.
	var guesses := PackedVector3Array()
	var center := Vector3.ZERO
	var reach := 0.0
	## Walk inside a flat ([method NpcNav.request_flat_walk]): points snapped
	## onto the mesh and tried in order. Every one that is reachable lands in
	## [member found_at] / [member found_paths].
	var raw := PackedVector3Array()
	var min_away := 0.0
	var found_at := PackedVector3Array()
	var found_paths: Array[PackedVector3Array] = []
	## The answer: a corner path, empty when there is none.
	var path := PackedVector3Array()
	var task := -1
	var done := false

	func is_done() -> bool:
		if not done and task >= 0 and WorkerThreadPool.is_task_completed(task):
			NpcNav._finish_job(self)
		return done

	## Worker thread: only the map and this job's own fields.
	func run() -> void:
		if not raw.is_empty():
			for p: Vector3 in raw:
				var at := NavigationServer3D.map_get_closest_point(map, p + Vector3.UP * 0.3)
				# The mesh also has scraps on top of beds and wardrobes.
				if absf(at.y - p.y) > 0.5 or at.distance_to(from) < min_away:
					continue
				var found := NpcNav._query(map, from, at, layers)
				if NpcNav.reaches(found, at):
					found_at.append(at)
					found_paths.append(found)
			return
		if guesses.is_empty():
			path = NpcNav._query(map, from, to, layers)
			return
		for guess: Vector3 in guesses:
			var found := NpcNav._query(map, from, guess, layers)
			if NpcNav._wander_ok(found, guess, center, reach, from):
				path = found
				return

var _map: RID
var _region: NavigationRegion3D
var _mesh: NavigationMesh
var _baking := false
var _mesh_ready := false
## A vertex of the freshly baked mesh. The map only counts as ready once a
## query there lands on our region.
var _probe_point := Vector3.INF
var _bake_started_msec: int = 0
var _parse_msec: int = 0
var _bake_msec: int = 0
var _root: Node
## Everything except the runtime props folder. Re-parsed only when an
## editor-placed prop is removed or restored.
var _base_source: NavigationMeshSourceGeometryData3D
var _base_dirty := true
## Bought flats' furniture, parsed apart from the world ([constant
## FLAT_FURNITURE_GROUP]) and again only when a flat is stripped or restored.
var _flat_source: NavigationMeshSourceGeometryData3D
var _flats_dirty := true
var _props_root: Node
## Scene furniture kept out of the cached world parse (id -> node): baked
## from its [NavObstacles] boxes, so moving or retiring it never re-parses
## the world.
var _movables: Dictionary = {}
## Runtime props that are not furniture-sized ([method NavObstacles.is_furniture]):
## still parsed as geometry (id -> node). Usually empty.
var _prop_geometry: Dictionary = {}
## The world parse changed: door links and closest-point answers are placed
## again on the new mesh. A furniture-only rebake keeps both.
var _relink := true
## Worker task merging the bake source, and its result.
var _merge_task := -1
## [method _shut_door_slabs] as of the last world parse.
var _door_slabs: Array = []
var _merge_source: NavigationMeshSourceGeometryData3D
## The world parse in pieces ([method _parse_step]): subtrees left to parse,
## parts parsed so far, and the bodies kept out of each piece's parse (piece
## -> {body: true}), switched off only for the frame that parses it.
var _parse_running := false
var _parse_queue: Array = []
var _parse_parts: Array[NavigationMeshSourceGeometryData3D] = []
var _parse_hide: Dictionary = {}
## The parse settings of a piece (one mesh for the whole parse).
var _parse_mesh: NavigationMesh
## The world parse's first frames: the scene furniture nodes to look at, how
## far along, and what they gave (see [method _collect_movable]); the pieces
## (node -> true) the kept-out bodies are filed under.
var _collect_nodes: Array = []
var _collect_i := 0
var _collect_seen: Dictionary = {}
var _collect_hidden: Dictionary = {}
var _new_movables: Dictionary = {}
var _pieces: Dictionary = {}
## Main-thread cost of the parse's last steps (the ready line prints them).
var _map_usec := 0
var _finish_usec := 0
## After the pieces: which step of the bake's end ran last, and the parsed
## loose props it hands on.
var _finish_stage := 0
## Doors left to measure for [member _door_slabs], and the slabs so far.
var _door_queue: Array = []
var _door_slabs_next: Array = []
var _finish_props: NavigationMeshSourceGeometryData3D
var _parse_frames := 0
var _parse_worst_usec := 0
var _parse_main_usec := 0
## The parts merged into one world source on the merge worker.
var _merged_base: NavigationMeshSourceGeometryData3D
var _index_task := -1
var _index_next: NavDetour.MeshIndex
var _index_stale := false
## Main-thread cost of the last [method bake] call (usec) and the worker merge.
var last_bake_call_usec := 0
var last_merge_usec := 0
var _rebake_due_msec: int = 0
## One entry per linked door: door, rid, center, normal, across, half_w, floor.
var _links: Array[Dictionary] = []
var _links_dirty := false
## Door centres, same order as [member _links]. [method shut_door_on] tests
## distance on this packed copy before touching the dictionaries.
var _link_centers := PackedVector3Array()
## Furthest a crossing point can sit from each centre (see [method _crosses]).
var _link_radii := PackedFloat32Array()
## Link indices by [constant LINK_CELL] cell (x, z) of their centre, so
## [method shut_door_on] tests the doors near a leg, not all ~550 every tick
## (a door-opening walker paid ~0.1 ms a tick for the full scan).
var _link_grid: Dictionary = {}
var _link_radius_max := 0.0
var _link_sync: int = 0
const LINK_CELL := 8.0
## Past this many cells for one leg, [method shut_door_on] scans every door.
const LINK_CELLS_MAX := 64


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null
	# Their map goes with this node.
	for job: PathJob in _jobs.duplicate():
		_finish_job(job)
	_link_sync += 1
	for entry: Dictionary in _links:
		NavigationServer3D.free_rid(entry["rid"])
	_clear_link_lists()
	if NavigationServer3D.map_changed.is_connected(_on_map_changed):
		NavigationServer3D.map_changed.disconnect(_on_map_changed)
	for task: int in [_merge_task, _index_task]:
		if task >= 0:
			WorkerThreadPool.wait_for_task_completion(task)
	_merge_task = -1
	_index_task = -1
	_index = null
	NavObstacles.clear()


func _ready() -> void:
	_map = get_world_3d().navigation_map
	# Nothing else uses the world map, so it can take our finer cells.
	NavigationServer3D.map_set_cell_size(_map, CELL_SIZE)
	NavigationServer3D.map_set_cell_height(_map, CELL_HEIGHT)
	# Edge connections stitch separate regions together; there is one region.
	# Left on, every map rebuild (each door link opening or shutting) matches
	# its ~20k free edges against each other and takes seconds to land.
	NavigationServer3D.map_set_use_edge_connections(_map, false)
	NavigationServer3D.map_changed.connect(_on_map_changed)
	set_process(false)
	NavObstacles.clear()


## The box the merged source bakes in ([method bake_box_for]); set by the
## merge worker before [member _merge_source].
var _merge_box := BAKE_BOX


func _physics_process(_delta: float) -> void:
	NavObstacles.tick_vehicles(get_tree())
	if _merge_task >= 0 and WorkerThreadPool.is_task_completed(_merge_task):
		WorkerThreadPool.wait_for_task_completion(_merge_task)
		_merge_task = -1
		if _merged_base != null:
			_base_source = _merged_base
			_merged_base = null
		var source := _merge_source
		_merge_source = null
		if source == null or not source.has_data():
			push_warning("NpcNav: no static World geometry found to bake a navmesh from.")
			_baking = false
		else:
			_mesh.filter_baking_aabb = _merge_box
			NavigationServer3D.bake_from_source_geometry_data_async(_mesh, source, _on_baked)
	if _index_task >= 0 and WorkerThreadPool.is_task_completed(_index_task):
		WorkerThreadPool.wait_for_task_completion(_index_task)
		_index_task = -1
		_index = _index_next
		_index_next = null
		if _index_stale:
			_build_index()


## Walkable cells for detours, off the main thread. The old index serves
## until the new one is done; a bake landing meanwhile builds again after.
func _build_index() -> void:
	if _index_task >= 0:
		_index_stale = true
		return
	_index_stale = false
	if _region == null or _region.navigation_mesh == null:
		return
	var next := NavDetour.MeshIndex.new()
	_index_next = next
	_index_task = WorkerThreadPool.add_task(next.build.bind(_region.navigation_mesh), false, "npc nav index")


func _process(_delta: float) -> void:
	if _parse_running:
		_parse_step()
		return
	if _rebake_due_msec == 0:
		set_process(false)
		return
	if Time.get_ticks_msec() < _rebake_due_msec:
		return
	if _baking:
		return
	_rebake_due_msec = 0
	set_process(false)
	if _root != null and is_instance_valid(_root):
		bake(_root, _props_root)


## Parse [param root] and bake. [param props_root] holds runtime-placed props;
## they are baked from their [NavObstacles] boxes, not parsed, so a rebake
## after placing furniture reuses the cached world geometry. The previous
## region stays live until the new mesh lands. A world parse runs over the
## next frames ([method _parse_step]); the rest is one call.
func bake(root: Node, props_root: Node = null) -> void:
	if _baking or root == null or not is_inside_tree():
		return
	var t0 := Time.get_ticks_usec()
	_root = root
	_watch_props(props_root)
	_baking = true
	_bake_started_msec = Time.get_ticks_msec()
	_mesh = _make_mesh()
	# Scene parsing has to happen on the main thread; merging and the bake do
	# not. A furniture-only rebake parses nothing at all.
	_prune_prop_geometry()
	_parse_frames = 0
	_parse_worst_usec = 0
	_parse_main_usec = 0
	_finish_usec = 0
	_finish_stage = 0
	if _base_source == null or _base_dirty:
		_begin_base_parse(root)
		last_bake_call_usec = Time.get_ticks_usec() - t0
		_note_parse_frame(last_bake_call_usec)
		set_process(true)
		return
	_finish_bake(root)
	last_bake_call_usec = Time.get_ticks_usec() - t0


## Starts the world parse (run by [method _parse_step] over the next frames):
## the pieces, then the scene furniture to keep out of it (filed as movables,
## a budget's worth a frame), then the pieces themselves.
func _begin_base_parse(root: Node) -> void:
	# A change while the pieces are parsed sets this again: the next bake
	# parses the world once more.
	_base_dirty = false
	_flats_dirty = true
	_relink = true
	_parse_queue.clear()
	_parse_parts.clear()
	_parse_hide.clear()
	_parse_mesh = null
	_pieces = {}
	for node: Node in _base_nodes(root):
		_split_piece(node, 1, _pieces)
	# Taken from the back: tree order, so the geometry comes out in the order
	# one whole parse gave (the same mesh).
	_parse_queue.reverse()
	_collect_nodes = []
	for group: StringName in [PlacedProp.GROUP, &"store_shelf", MOVABLE_GROUP]:
		_collect_nodes.append_array(get_tree().get_nodes_in_group(group))
	_collect_i = 0
	_collect_seen = {}
	_collect_hidden = {}
	_new_movables = {}
	_parse_running = true


## A StaticBody3D parses its own shapes, so it stays whole; any other node is
## opened down to [constant PARSE_SPLIT_DEPTH]. Internal children count: the
## City Builder's roads keep their bodies and lamps there.
func _split_piece(node: Node, depth: int, pieces: Dictionary) -> void:
	if depth < PARSE_SPLIT_DEPTH and node.get_child_count(true) > 0 and not node is StaticBody3D:
		for child: Node in node.get_children(true):
			_split_piece(child, depth + 1, pieces)
		return
	_parse_queue.append(node)
	pieces[node] = true


## One frame of the world parse, inside [constant PARSE_BUDGET_USEC]: first
## the scene furniture ([method _collect_movable]), then pieces in small
## batches. Each piece's kept-out bodies (flat furniture, movables, door
## panels) are off only while it is parsed, so nothing loses collision for a
## frame.
func _parse_step() -> void:
	var t0 := Time.get_ticks_usec()
	var deadline := t0 + PARSE_BUDGET_USEC
	if _collect_i < _collect_nodes.size():
		while _collect_i < _collect_nodes.size() and Time.get_ticks_usec() < deadline:
			var entry: Variant = _collect_nodes[_collect_i]
			_collect_i += 1
			if is_instance_valid(entry):
				_collect_movable(entry as Node, _collect_seen, _collect_hidden, _new_movables)
		if _collect_i >= _collect_nodes.size():
			_movables = _new_movables
			for node: Node in get_tree().get_nodes_in_group(FLAT_FURNITURE_GROUP):
				if node is CollisionObject3D:
					_collect_hidden[node] = true
			for panel: CollisionObject3D in _door_panels():
				_collect_hidden[panel] = true
			for body: Variant in _collect_hidden:
				var n := body as Node if is_instance_valid(body) else null
				while n != null and not _pieces.has(n):
					n = n.get_parent()
				if n != null:
					if not _parse_hide.has(n):
						_parse_hide[n] = {}
					_parse_hide[n][body] = true
			_collect_nodes = []
			_collect_seen = {}
			_collect_hidden = {}
			_new_movables = {}
			_pieces = {}
			_map_usec = Time.get_ticks_usec() - t0
		_note_parse_frame(Time.get_ticks_usec() - t0)
		return
	if _parse_queue.is_empty():
		# The last pieces went last frame: the rest of the bake takes one
		# frame per step (flats, doors, merge).
		if _root == null or not is_instance_valid(_root) or not is_inside_tree():
			_parse_running = false
			_parse_hide.clear()
			_parse_parts.clear()
			_baking = false
			set_process(_rebake_due_msec != 0)
			return
		_parse_hide.clear()
		_finish_stage += 1
		match _finish_stage:
			1:
				_finish_props = _finish_parse(_root)
				_door_queue = _doors() if _door_slabs.is_empty() or _relink else []
				_door_queue.reverse()
				_door_slabs_next = []
			2:
				# ~550 doors, two floor rays each (~8 ms here): a budget a frame.
				while not _door_queue.is_empty() and Time.get_ticks_usec() < deadline:
					var door: Variant = _door_queue.pop_back()
					if is_instance_valid(door) and (door as Node).is_inside_tree():
						var slab := _door_slab(door as Node)
						if not slab.is_empty():
							_door_slabs_next.append(slab)
				if not _door_queue.is_empty():
					_finish_stage -= 1
				elif _door_slabs.is_empty() or _relink:
					_door_slabs = _door_slabs_next
					_door_slabs_next = []
			_:
				_finish_merge(_finish_props)
				_finish_props = null
				_finish_stage = 0
				_parse_running = false
				set_process(_rebake_due_msec != 0)
		_finish_usec = maxi(_finish_usec, Time.get_ticks_usec() - t0)
		_note_parse_frame(Time.get_ticks_usec() - t0)
		return
	# One piece per parse call (the biggest is ~2 ms here): a batch sized from
	# small pieces ran 15-20 ms when it reached the big interiors.
	if _parse_mesh == null:
		_parse_mesh = _make_mesh()
		_parse_mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
		_parse_mesh.geometry_source_group_name = BASE_GROUP
	while not _parse_queue.is_empty() and Time.get_ticks_usec() < deadline:
		var entry: Variant = _parse_queue.pop_back()
		if not is_instance_valid(entry) or not (entry as Node).is_inside_tree():
			continue
		var node := entry as Node
		var restore := {}
		for body: Variant in _parse_hide.get(node, {}):
			var co := body as CollisionObject3D if is_instance_valid(body) else null
			if co != null and not restore.has(co) and (co.collision_layer & BAKE_MASK) != 0:
				restore[co] = co.collision_layer
				co.collision_layer = 0
		node.add_to_group(BASE_GROUP)
		var part := NavigationMeshSourceGeometryData3D.new()
		NavigationServer3D.parse_source_geometry_data(_parse_mesh, part, _root)
		node.remove_from_group(BASE_GROUP)
		for co: CollisionObject3D in restore:
			co.collision_layer = restore[co]
		if part.has_data():
			_parse_parts.append(part)
	_note_parse_frame(Time.get_ticks_usec() - t0)


func _note_parse_frame(usec: int) -> void:
	_parse_frames += 1
	_parse_main_usec += usec
	_parse_worst_usec = maxi(_parse_worst_usec, usec)


## After the world parse (or without one): the flats' furniture and loose
## runtime geometry, door and furniture slabs, then the worker merge.
func _finish_bake(root: Node) -> void:
	var props := _finish_parse(root)
	_finish_doors()
	_finish_merge(props)


## The flats' furniture (when it changed) and loose runtime geometry.
func _finish_parse(root: Node) -> NavigationMeshSourceGeometryData3D:
	var parsing := _flat_source == null or _flats_dirty or not _prop_geometry.is_empty()
	var panels := _hide_door_panels() if parsing else {}
	var props := NavigationMeshSourceGeometryData3D.new()
	if not _prop_geometry.is_empty():
		props = _parse_tagged_nodes(root, _prop_geometry.values(), PROPS_GROUP)
	if _flat_source == null or _flats_dirty:
		_flat_source = _parse_tagged(root, FLAT_FURNITURE_GROUP)
		_flats_dirty = false
	for panel: CollisionObject3D in panels:
		panel.collision_layer = panels[panel]
	return props


func _finish_doors() -> void:
	# Doors do not move: their slabs are measured again only with the world.
	if _door_slabs.is_empty() or _relink:
		_door_slabs = _shut_door_slabs()


## Furniture slabs, then the source merged and baked off the main thread.
func _finish_merge(props: NavigationMeshSourceGeometryData3D) -> void:
	if props == null:
		props = NavigationMeshSourceGeometryData3D.new()
	var slabs := _door_slabs.duplicate()
	slabs.append_array(_furniture_slabs())
	_parse_msec = Time.get_ticks_msec() - _bake_started_msec
	_merge_source = null
	# A fresh world parse hands over its parts instead of the cached source.
	var parts := _parse_parts
	_parse_parts = []
	var base: NavigationMeshSourceGeometryData3D = null if _parse_frames > 0 else _base_source
	_merge_task = WorkerThreadPool.add_task(
		_merge.bind(base, parts, _flat_source, props, slabs), false, "npc nav merge")


## Worker thread: one source from the cached parts plus the slabs
## ([corners, elevation, height] each). [param base_parts]: a fresh world
## parse in pieces, merged into the new cached world source first (picked up
## in [method _physics_process]).
func _merge(base: NavigationMeshSourceGeometryData3D, base_parts: Array[NavigationMeshSourceGeometryData3D],
		flats: NavigationMeshSourceGeometryData3D, props: NavigationMeshSourceGeometryData3D,
		slabs: Array) -> void:
	var t0 := Time.get_ticks_usec()
	if base == null:
		base = NavigationMeshSourceGeometryData3D.new()
		for part: NavigationMeshSourceGeometryData3D in base_parts:
			base.merge(part)
		# Freed here: thousands of parts let go on the main thread (when the
		# task is collected) are a long frame.
		base_parts.clear()
		_merged_base = base
	var source := NavigationMeshSourceGeometryData3D.new()
	source.merge(base)
	if props.has_data():
		source.merge(props)
	if flats != null:
		source.merge(flats)
	# Before the slabs: the baker's own grid starts at the corner of the
	# vertices alone, and a slab can reach under them.
	_merge_box = bake_box_for(source.get_bounds())
	for slab: Array in slabs:
		source.add_projected_obstruction(slab[0], slab[1], slab[2], false)
	last_merge_usec = Time.get_ticks_usec() - t0
	_merge_source = source


## Scene furniture ([PlacedProp] group, sale shelves, tagged shop fixtures,
## not under the runtime props folder, not [constant WORLD_META]) that is
## furniture-sized: filed in [NavObstacles] and [param movables], its bodies
## added to [param hidden] (kept out of the world parse). One node of those
## groups; [param seen] skips repeats.
func _collect_movable(node: Node, seen: Dictionary, hidden: Dictionary, movables: Dictionary) -> void:
	var n3 := node as Node3D
	if n3 == null or seen.has(n3) or n3.has_meta(WORLD_META) \
			or (_props_root != null and _props_root.is_ancestor_of(n3)):
		return
	seen[n3] = true
	if not NavObstacles.is_furniture(n3):
		return
	movables[n3.get_instance_id()] = n3
	NavObstacles.refresh_prop(n3)
	# Out of the tree (a bought flat's stripped furniture) is gone.
	# Back in, it is filed once its shapes are in the tree too
	# (tree_entered fires before the children enter).
	if not n3.tree_exiting.is_connected(_on_movable_exiting):
		n3.tree_exiting.connect(_on_movable_exiting.bind(n3))
		n3.tree_entered.connect(prop_changed.bind(n3), CONNECT_DEFERRED)
	var bodies: Array[Node] = n3.find_children("*", "CollisionObject3D", true, false)
	bodies.append(n3)
	for b: Node in bodies:
		var body := b as CollisionObject3D
		if body != null and (body.collision_layer & BAKE_MASK) != 0:
			hidden[body] = true


## Placed props changed. Debounced; [param world_changed] also re-parses the
## cached world geometry (a map structure that is not furniture changed).
func request_rebake(world_changed: bool = false) -> void:
	if _root == null:
		return
	if world_changed:
		_base_dirty = true
	_rebake_due_msec = Time.get_ticks_msec() + REBAKE_DELAY_MSEC
	set_process(true)


## A flat's furniture was stripped (bought) or put back: re-parse just the
## [constant FLAT_FURNITURE_GROUP] bodies and rebake.
func request_flat_rebake() -> void:
	_flats_dirty = true
	request_rebake()


## The world root's children the world parse covers: not this node, not the
## runtime props folder (its parent's other children are).
func _base_nodes(root: Node) -> Array[Node]:
	var nodes: Array[Node] = []
	for child: Node in root.get_children():
		if child == self or child == _props_root:
			continue
		if _props_root != null and child.is_ancestor_of(_props_root):
			# Entities: parse its other children (players / NPCs are skipped
			# by the static-collider filter anyway), not the props folder.
			for sub: Node in child.get_children():
				if sub != _props_root:
					nodes.append(sub)
			continue
		nodes.append(child)
	return nodes


## Every node already in [param group] (and its children).
func _parse_tagged(root: Node, group: StringName) -> NavigationMeshSourceGeometryData3D:
	var source := NavigationMeshSourceGeometryData3D.new()
	var parse_mesh := _make_mesh()
	parse_mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
	parse_mesh.geometry_source_group_name = group
	NavigationServer3D.parse_source_geometry_data(parse_mesh, source, root)
	return source


## [param nodes] (and their children), tagged with [param group] for the parse.
func _parse_tagged_nodes(root: Node, nodes: Array, group: StringName) -> NavigationMeshSourceGeometryData3D:
	for node: Node in nodes:
		node.add_to_group(group)
	var source := _parse_tagged(root, group)
	for node: Node in nodes:
		if is_instance_valid(node):
			node.remove_from_group(group)
	return source


func _prune_prop_geometry() -> void:
	for id: int in _prop_geometry.keys():
		var node: Variant = _prop_geometry[id]
		if not is_instance_valid(node) or not (node as Node).is_inside_tree():
			_prop_geometry.erase(id)


func _watch_props(props_root: Node) -> void:
	if props_root == null or props_root == _props_root:
		return
	_props_root = props_root
	_base_dirty = true
	if not props_root.child_entered_tree.is_connected(_on_prop_entered):
		props_root.child_entered_tree.connect(_on_prop_entered)
	if not props_root.child_exiting_tree.is_connected(_on_prop_exiting):
		props_root.child_exiting_tree.connect(_on_prop_exiting)


func _on_prop_entered(node: Node) -> void:
	# Groups and collision are set up in _ready, after this signal.
	if not node.is_node_ready():
		node.ready.connect(_on_prop_ready.bind(node), CONNECT_ONE_SHOT)
	else:
		_on_prop_ready(node)


func _on_prop_ready(node: Node) -> void:
	if not is_instance_valid(node) or not node.is_in_group(PlacedProp.GROUP):
		return
	var n3 := node as Node3D
	if n3 == null:
		return
	if NavObstacles.is_furniture(n3):
		if NavObstacles.refresh_prop(n3):
			request_rebake()
	elif not NavObstacles._shapes(n3).is_empty():
		_prop_geometry[n3.get_instance_id()] = n3
		request_rebake()


func _on_prop_exiting(node: Node) -> void:
	var id := node.get_instance_id()
	if NavObstacles.remove(id) or _prop_geometry.erase(id):
		request_rebake()


func _on_movable_exiting(node: Node) -> void:
	if NavObstacles.remove(node.get_instance_id()):
		request_rebake()


## Server: furniture [param node] moved, was taken down or put back, or was
## shown / hidden (a shop's stock fixtures). Its boxes are filed again at
## once (walkers detour round them from their next leg check) and the navmesh
## rebakes a little later. A map piece that is not furniture still re-parses
## the world.
static func prop_changed(node: Node) -> void:
	if instance == null or node == null or not is_instance_valid(node):
		return
	var nav := instance
	var id := node.get_instance_id()
	var n3 := node as Node3D
	var runtime := nav._props_root != null and is_instance_valid(nav._props_root) \
		and nav._props_root.is_ancestor_of(node)
	if nav._movables.has(id) or NavObstacles.has(id) \
			or (runtime and n3 != null and NavObstacles.is_furniture(n3)):
		NavObstacles.refresh_prop(node)
		nav.request_rebake()
		return
	if runtime:
		nav.request_rebake()
		return
	# A map piece the world parse still holds: from now on it is a movable.
	if n3 != null and NavObstacles.is_furniture(n3):
		nav._movables[id] = n3
		NavObstacles.refresh_prop(n3)
	nav.request_rebake(true)


## The baked furniture: one projected obstruction per [NavObstacles] box.
func _furniture_slabs() -> Array:
	var out: Array = []
	var boxes := NavObstacles.furniture()
	var o := 0
	while o < boxes.size():
		var bottom := boxes[o + 8] - FURNITURE_SINK
		# Obstructions are not eroded by the agent radius like geometry is:
		# grown by it here, the hole keeps walkers' centres as far off as a
		# wall does.
		out.append([NavObstacles.corners(boxes, o, AGENT_RADIUS, bottom), bottom, boxes[o + 9] - bottom])
		o += NavObstacles.STRIDE
	return out


## [constant BAKE_BOX] with its corner on the voxel grid an unboxed bake of
## [param bounds] (the source's own box) would use: whole cells out from the
## source's corner on every axis where that corner is inside the box. A
## source that reaches past the box (a far body) keeps the box's corner there.
static func bake_box_for(bounds: AABB) -> AABB:
	var corner := BAKE_BOX.position
	var cell := Vector3(CELL_SIZE, CELL_HEIGHT, CELL_SIZE)
	for axis in 3:
		var gap := bounds.position[axis] - BAKE_BOX.position[axis]
		if gap >= 0.0 and is_finite(gap):
			corner[axis] = bounds.position[axis] - floorf(gap / cell[axis] + 0.001) * cell[axis]
	return AABB(corner, BAKE_BOX.end - corner)


func _make_mesh() -> NavigationMesh:
	var mesh := NavigationMesh.new()
	mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	mesh.geometry_collision_mask = BAKE_MASK
	mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_ROOT_NODE_CHILDREN
	# Match the map so the server does not warn about a cell size mismatch.
	mesh.cell_size = CELL_SIZE
	mesh.cell_height = CELL_HEIGHT
	mesh.agent_radius = AGENT_RADIUS
	mesh.agent_height = AGENT_HEIGHT
	mesh.agent_max_climb = MAX_CLIMB
	mesh.agent_max_slope = 46.0
	mesh.region_min_size = 4.0
	mesh.region_merge_size = 40.0
	mesh.edge_max_length = 12.0
	mesh.edge_max_error = 2.5
	mesh.filter_low_hanging_obstacles = true
	# The ledge filter strips the open side of stairs that have a drop next to
	# them (one staircase lost its whole run to it). Agents stay on polygons
	# anyway, so an edge that reaches the drop-off is harmless.
	mesh.filter_ledge_spans = false
	mesh.filter_walkable_low_height_spans = true
	mesh.filter_baking_aabb = BAKE_BOX
	return mesh


func _doors() -> Array[Node]:
	var found: Array[Node] = []
	for node: Node in get_tree().get_nodes_in_group(&"swing_door"):
		if node is Node3D and node.has_method("nav_panel"):
			found.append(node)
	return found


## Panels out of the parse: an open swing door or a raised shutter would
## otherwise bake in that pose. Restored right after the parse.
func _hide_door_panels() -> Dictionary:
	var hidden := {}
	for panel: CollisionObject3D in _door_panels():
		hidden[panel] = panel.collision_layer
		panel.collision_layer = 0
	return hidden


func _door_panels() -> Array[CollisionObject3D]:
	var out: Array[CollisionObject3D] = []
	for door: Node in _doors():
		var panel := door.call("nav_panel") as CollisionObject3D
		if panel != null and (panel.collision_layer & BAKE_MASK) != 0:
			out.append(panel)
	return out


## The shut slab of every door as a baked obstruction ([corners, elevation,
## height] each), so the doorway is cut the same way whether the door was open
## or shut at bake time.
func _shut_door_slabs() -> Array:
	var out: Array = []
	for door: Node in _doors():
		var slab := _door_slab(door)
		if not slab.is_empty():
			out.append(slab)
	return out


## One door's shut slab, or empty before its panel is bound.
func _door_slab(door: Node) -> Array:
	var frame := _door_frame(door)
	if frame.is_empty():
		return []
	var c: Vector3 = frame["center"]
	# Wider than a 0.25 m cell, or the slab can fall between cell centres
	# and mark nothing.
	var n: Vector3 = frame["normal"] * 0.2
	var w: Vector3 = frame["across"] * float(frame["half_w"])
	var corners := PackedVector3Array([c - w - n, c + w - n, c + w + n, c - w + n])
	var floor_y: float = frame["floor"]
	return [corners, floor_y - 0.3, float(frame["rise"]) + DOOR_HEIGHT + 0.3]


## Doorway geometry in world space, or empty before the panel is bound.
func _door_frame(door: Node) -> Dictionary:
	var half_w := float(door.call("passage_half_width"))
	var normal: Vector3 = door.call("passage_normal")
	if half_w <= 0.0 or normal.length_squared() < 0.5:
		return {}
	var center: Vector3 = door.call("passage_center")
	# Sampled either side of the frame: some thresholds have no floor collider,
	# and a ray down the middle lands on the storey below. The two sides can
	# sit at different heights (a step at the threshold).
	var floors := PackedFloat32Array([NAN, NAN])
	var space := get_world_3d().direct_space_state
	for i in 2:
		var at := center + normal * (1.0 if i == 0 else -1.0) * 0.6
		var hit := space.intersect_ray(
			PhysicsRayQueryParameters3D.create(at, at + Vector3.DOWN * 4.0, 1))
		if not hit.is_empty():
			floors[i] = (hit["position"] as Vector3).y
	if is_nan(floors[0]) and is_nan(floors[1]):
		floors = PackedFloat32Array([center.y - 1.0, center.y - 1.0])
	elif is_nan(floors[0]):
		floors[0] = floors[1]
	elif is_nan(floors[1]):
		floors[1] = floors[0]
	return {"center": center, "normal": normal, "across": normal.cross(Vector3.UP).normalized(),
		"half_w": half_w, "floor_front": floors[0], "floor_back": floors[1],
		"floor": minf(floors[0], floors[1]), "rise": absf(floors[0] - floors[1])}


## (Re)builds one link per door against the live mesh. A door whose either
## side has no mesh (unbaked interior) gets no link. Each end costs up to
## four polygon scans, so a few doors are placed per frame.
func _sync_door_links() -> void:
	_link_sync += 1
	var sync := _link_sync
	for entry: Dictionary in _links:
		NavigationServer3D.free_rid(entry["rid"])
	_clear_link_lists()
	var placed := 0
	for door: Node in _doors():
		if placed > 0 and placed % LINKS_PER_FRAME == 0:
			await get_tree().process_frame
			if sync != _link_sync or not is_inside_tree():
				return
		placed += 1
		if not is_instance_valid(door):
			continue
		var frame := _door_frame(door)
		if frame.is_empty():
			continue
		var a := _link_end(frame, 1.0)
		var b := _link_end(frame, -1.0)
		if a == Vector3.INF or b == Vector3.INF:
			continue
		var rid := NavigationServer3D.link_create()
		NavigationServer3D.link_set_bidirectional(rid, true)
		NavigationServer3D.link_set_start_position(rid, a)
		NavigationServer3D.link_set_end_position(rid, b)
		NavigationServer3D.link_set_owner_id(rid, door.get_instance_id())
		NavigationServer3D.link_set_map(rid, _map)
		frame["door"] = door
		frame["rid"] = rid
		_links.append(frame)
		_link_centers.append(frame["center"])
		_link_radii.append(_crossing_radius(frame))
		_link_radius_max = maxf(_link_radius_max, _link_radii[_link_radii.size() - 1])
		var cell := _link_cell(frame["center"])
		var in_cell: PackedInt32Array = _link_grid.get(cell, PackedInt32Array())
		in_cell.append(_links.size() - 1)
		_link_grid[cell] = in_cell
		_apply_door(frame)
	print("NpcNav: %d of %d doors linked" % [_links.size(), placed])


func _clear_link_lists() -> void:
	_links.clear()
	_link_centers.clear()
	_link_radii.clear()
	_link_grid.clear()
	_link_radius_max = 0.0


static func _link_cell(at: Vector3) -> Vector2i:
	return Vector2i(floori(at.x / LINK_CELL), floori(at.z / LINK_CELL))


func _link_end(frame: Dictionary, side: float) -> Vector3:
	var c: Vector3 = frame["center"]
	var n: Vector3 = frame["normal"]
	var floor_y: float = frame["floor_front"] if side > 0.0 else frame["floor_back"]
	for reach: float in LINK_REACH:
		var at := c + n * side * reach
		at.y = floor_y
		var near := NavigationServer3D.map_get_closest_point(_map, at)
		if Vector2(near.x - at.x, near.z - at.z).length() <= 0.5 \
				and absf(near.y - floor_y) < 0.6 and n.dot(near - c) * side > 0.4:
			return near
	return Vector3.INF


func _apply_door(entry: Dictionary) -> void:
	var door: Node = entry["door"]
	var open := is_instance_valid(door) and bool(door.get("is_open"))
	entry["shut"] = not open
	var rid: RID = entry["rid"]
	NavigationServer3D.link_set_navigation_layers(rid,
		(WALK_LAYER | DOOR_LAYER) if open else DOOR_LAYER)
	NavigationServer3D.link_set_enter_cost(rid, 0.0 if open else SHUT_DOOR_COST)


## A door opened or shut: everyone may use it now, or only breachers.
static func door_changed(door: Node) -> void:
	if instance == null:
		return
	for entry: Dictionary in instance._links:
		if entry["door"] == door:
			instance._apply_door(entry)
			return


## First shut door crossed walking from [param from] along [param points]
## (starting at index [param start]), within [param max_dist] metres of
## walking. null when the way is open.
static func shut_door_on(from: Vector3, points: PackedVector3Array, start: int,
		max_dist: float) -> Node:
	if instance == null or instance._links.is_empty():
		return null
	var links := instance._links
	var centers := instance._link_centers
	var grid := instance._link_grid
	var prev := from
	var walked := 0.0
	for i in range(start, points.size()):
		var next := points[i]
		# A leg only crosses doors whose frame is within reach of its midpoint:
		# only the grid cells that reach covers are looked at, the rest of the
		# ~550 doors are never touched. The lowest index that crosses wins, as
		# in a full scan.
		var mid := (prev + next) * 0.5
		var half := prev.distance_to(next) * 0.5
		var pad := half + instance._link_radius_max
		var lo := _link_cell(mid - Vector3(pad, 0.0, pad))
		var hi := _link_cell(mid + Vector3(pad, 0.0, pad))
		var found := -1
		if (hi.x - lo.x + 1) * (hi.y - lo.y + 1) > LINK_CELLS_MAX:
			# A very long leg: one pass over every door is cheaper.
			for k in centers.size():
				if _leg_crosses(k, prev, next, mid, half):
					found = k
					break
		else:
			for cx in range(lo.x, hi.x + 1):
				for cz in range(lo.y, hi.y + 1):
					var cell: Variant = grid.get(Vector2i(cx, cz))
					if cell == null:
						continue
					for k: int in cell as PackedInt32Array:
						if (found < 0 or k < found) and _leg_crosses(k, prev, next, mid, half):
							found = k
		if found >= 0:
			return links[found]["door"]
		walked += prev.distance_to(next)
		if walked > max_dist:
			break
		prev = next
	return null


## Link [param k] is a shut door the leg [param p]-[param q] walks through
## (the centre test on the packed arrays first, then the frame).
static func _leg_crosses(k: int, p: Vector3, q: Vector3, mid: Vector3, half: float) -> bool:
	var reach := half + instance._link_radii[k]
	if instance._link_centers[k].distance_squared_to(mid) > reach * reach:
		return false
	var entry := instance._links[k]
	return entry["shut"] and is_instance_valid(entry["door"]) and _crosses(entry, p, q)


## Bound on |hit - center| for any hit [method _crosses] accepts: across the
## frame by half_w + 0.3, up or down by the floor band plus the centre's height.
static func _crossing_radius(entry: Dictionary) -> float:
	var c: Vector3 = entry["center"]
	var up := 1.5 + float(entry["rise"]) + absf(c.y - float(entry["floor"]))
	return Vector2(float(entry["half_w"]) + 0.3, up).length() + 0.05


static func _crosses(entry: Dictionary, p: Vector3, q: Vector3) -> bool:
	var c: Vector3 = entry["center"]
	var n: Vector3 = entry["normal"]
	var side_p := n.dot(p - c)
	var side_q := n.dot(q - c)
	if side_p * side_q > 0.0 or is_equal_approx(side_p, side_q):
		return false
	var hit := p.lerp(q, side_p / (side_p - side_q))
	var across: Vector3 = entry["across"]
	return absf(across.dot(hit - c)) <= float(entry["half_w"]) + 0.3 \
		and absf(hit.y - float(entry["floor"])) < 1.5 + float(entry["rise"])


func _on_baked() -> void:
	_baking = false
	if not is_inside_tree():
		return
	_bake_msec = Time.get_ticks_msec() - _bake_started_msec
	if _mesh.get_polygon_count() == 0 and _region != null and _region.navigation_mesh != null \
			and _region.navigation_mesh.get_polygon_count() > 0:
		# A refused or empty bake: the served mesh stays, the walkers keep
		# their paths.
		push_warning("NpcNav: the rebake gave no polygons, keeping the previous navmesh")
		_mesh = _region.navigation_mesh
		return
	if _region == null:
		_region = NavigationRegion3D.new()
		_region.name = "NpcNavRegion"
		add_child(_region)
	_region.navigation_mesh = _mesh
	var verts := _mesh.get_vertices()
	_probe_point = verts[0] if verts.size() > 0 else Vector3.INF
	_links_dirty = true
	_build_index()
	# Regions build asynchronously: the first map_changed after this can still
	# be an iteration without our polygons, where every query returns the
	# origin. _on_map_changed waits until the probe vertex is really served.


func _on_map_changed(map: RID) -> void:
	if map != _map or _region == null or _probe_point == Vector3.INF:
		return
	if _mesh_ready and not _links_dirty:
		return
	if NavigationServer3D.map_get_closest_point_owner(_map, _probe_point) != _region.get_rid():
		return
	var polys := _region.navigation_mesh.get_polygon_count() if _region.navigation_mesh != null else 0
	if polys <= 0:
		return
	_links_dirty = false
	# Link ends snap onto the mesh, so they are placed once it is served. A
	# furniture-only rebake leaves doorways as they were: the links (and the
	# fixed spots' closest points) stay, which spares ~120 frames of polygon
	# scans on the main thread.
	if _relink or not _mesh_ready:
		_relink = false
		_closest_cache.clear()
		_closest_mesh = _region.navigation_mesh
		_sync_door_links()
	if not _mesh_ready:
		_mesh_ready = true
		print("NpcNav: navmesh ready, %d polygons (scene parse %d ms over %d frames, main thread %.1f ms, worst frame %.1f ms, furniture filed %.1f ms, rest %.1f ms; bake %d ms)" % [
			polys, _parse_msec, _parse_frames, _parse_main_usec / 1000.0, _parse_worst_usec / 1000.0,
			_map_usec / 1000.0, _finish_usec / 1000.0, _bake_msec - _parse_msec])


static func is_ready() -> bool:
	return instance != null and instance._mesh_ready


static func polygon_count() -> int:
	if instance == null or instance._region == null or instance._region.navigation_mesh == null:
		return 0
	return instance._region.navigation_mesh.get_polygon_count()


## Corner points from [param from] to [param to]. Empty when the mesh is not
## ready, when either end is off-mesh (a car roof, an unbaked slab; see
## [constant GOAL_SLACK]), or when the goal is not reachable.
## Each query scans every polygon twice (start and end lookup), about 0.7 ms
## on the full city mesh, so callers cache the result instead of re-asking.
## Add [constant DOOR_LAYER] to [param layers] to route through shut doors.
static func find_path(from: Vector3, to: Vector3, layers: int = WALK_LAYER) -> PackedVector3Array:
	var path := _raw_path(from, to, layers)
	if path.is_empty() or not _near(path[path.size() - 1], to, GOAL_SLACK):
		return PackedVector3Array()
	return path


## map_get_path snaps both ends onto the closest polygon anywhere, so a start
## off the mesh (car roof, inside a wall) comes back as a path from somewhere
## else. Reject those instead of pre-checking with two more polygon scans.
static func _raw_path(from: Vector3, to: Vector3, layers: int = WALK_LAYER) -> PackedVector3Array:
	if not is_ready():
		return PackedVector3Array()
	var t0 := Time.get_ticks_usec()
	var path := _query(instance._map, from, to, layers)
	_probe_time(&"nav_path", Time.get_ticks_usec() - t0)
	return path


## [method _raw_path] on [param map]. Safe on a worker thread.
static func _query(map: RID, from: Vector3, to: Vector3, layers: int) -> PackedVector3Array:
	var path := NavigationServer3D.map_get_path(map, from, to, true, layers)
	if path.size() < 2 or not _near(path[0], from, 1.2):
		return PackedVector3Array()
	return path


## [method _raw_path] on a worker thread. Null when the mesh is not ready or
## [constant JOBS_MAX] queries are already running (ask again later).
static func request_path(from: Vector3, to: Vector3, layers: int = WALK_LAYER) -> PathJob:
	var job := _new_job()
	if job == null:
		return null
	job.from = from
	job.to = to
	job.layers = layers
	return _start_job(job)


## [method random_reachable_path] on a worker thread: the same guesses and
## checks, the first path that passes (empty when none did).
static func request_wander(center: Vector3, radius: float, from: Vector3,
		min_dist: float = 1.5, tries: int = 4) -> PathJob:
	var job := _new_job()
	if job == null:
		return null
	job.from = from
	job.to = center
	job.center = center
	job.reach = maxf(radius, min_dist + 0.5)
	for _try in tries:
		job.guesses.append(_wander_guess(center, min_dist, job.reach))
	return _start_job(job)


## A walk to one of [param points] (snapped onto the mesh) on a worker thread;
## see [member PathJob.raw]. Points nearer than [param min_away] are skipped.
static func request_flat_walk(from: Vector3, points: PackedVector3Array, min_away: float,
		layers: int = WALK_LAYER) -> PathJob:
	var job := _new_job()
	if job == null:
		return null
	job.from = from
	job.raw = points
	job.min_away = min_away
	job.layers = layers
	return _start_job(job)


## A walk from [param from] to [param to] round the [NavObstacles] boxes
## near them, on a worker thread ([NavDetour]). Null when the mesh or its
## detour index is not ready, or too many queries are running (ask again
## later).
static func request_detour(from: Vector3, to: Vector3, pad: float = NavObstacles.PAD) -> NavDetour:
	# Without the walkable cells a detour could cut through a wall.
	if not is_ready() or _index == null:
		return null
	for job: PathJob in _jobs.duplicate():
		job.is_done()
	if _jobs.size() >= JOBS_MAX:
		return null
	var job := NavDetour.new()
	job.map = instance._map
	job.from = from
	job.to = to
	job.pad = pad
	job.index = _index
	var m := Vector2.ONE * NavDetour.MARGIN
	job.boxes = NavObstacles.boxes_near(Vector2(minf(from.x, to.x), minf(from.z, to.z)) - m,
		Vector2(maxf(from.x, to.x), maxf(from.z, to.z)) + m)
	_start_job(job)
	return job


## A rebake is due, baking, or its detour index is still being built: the
## mesh may not show the latest furniture yet.
static func rebake_pending() -> bool:
	return instance != null and (instance._rebake_due_msec != 0 or instance._baking
		or instance._merge_task >= 0 or instance._index_task >= 0)


## The detour mesh index is built for the served mesh.
static func detour_index_ready() -> bool:
	return _index != null and instance != null and instance._index_task < 0


## Path queries waiting on worker threads (probe / tests).
static func jobs_running() -> int:
	return _jobs.size()


static func _new_job() -> PathJob:
	if not is_ready():
		return null
	for job: PathJob in _jobs.duplicate():
		job.is_done()
	if _jobs.size() >= JOBS_MAX:
		return null
	var job := PathJob.new()
	job.map = instance._map
	return job


static func _start_job(job: PathJob) -> PathJob:
	# The job stays referenced in _jobs until it is waited for: the task's
	# callable does not keep it alive on its own.
	_jobs.append(job)
	job.task = WorkerThreadPool.add_task(job.run, false, "npc path")
	return job


static func _finish_job(job: PathJob) -> void:
	if job.task >= 0:
		WorkerThreadPool.wait_for_task_completion(job.task)
		job.task = -1
	job.done = true
	_jobs.erase(job)


## Path toward [param to] even when it is unreachable or off the mesh: the
## end is the nearest point connected to [param from]. Empty when not ready
## or [param from] is off the mesh.
static func path_toward(from: Vector3, to: Vector3, layers: int = WALK_LAYER) -> PackedVector3Array:
	return _raw_path(from, to, layers)


## [param path] (from [method path_toward]) ends at [param to], not short of it.
static func reaches(path: PackedVector3Array, to: Vector3) -> bool:
	return not path.is_empty() and _near(path[path.size() - 1], to, GOAL_SLACK)


static func _near(point: Vector3, at: Vector3, slack: float) -> bool:
	return Vector2(point.x, point.z).distance_to(Vector2(at.x, at.z)) <= slack \
		and absf(point.y - at.y) <= 1.5


## Nearest walkable point. Returns [param at] unchanged when not ready.
static func closest_point(at: Vector3) -> Vector3:
	if not is_ready():
		return at
	var t0 := Time.get_ticks_usec()
	var out := NavigationServer3D.map_get_closest_point(instance._map, at)
	_probe_time(&"nav_closest", Time.get_ticks_usec() - t0)
	return out


## [method closest_point] for fixed spots asked again and again (flat beds,
## seats, room cells, lobby points): one query on the city mesh scans every
## polygon (0.6-2.4 ms main thread on the dev PC, 2x on the laptop), and a
## resident spawn asked one to three of them every 0.5 s near apartments.
## Kept until a new mesh is served ([method _on_map_changed]).
static func closest_point_cached(at: Vector3) -> Vector3:
	if not is_ready():
		return at
	var hit: Variant = _closest_cache.get(at)
	if hit != null:
		return hit
	var out := closest_point(at)
	_closest_cache[at] = out
	return out


## Hitch probe timings (debug tools only).
static func _probe_time(key: StringName, usec: int) -> void:
	if Engine.has_meta(&"hitch_probe"):
		Engine.get_meta(&"hitch_probe").add_time(key, usec)


## Length of a corner path, or INF when empty.
static func path_length(points: PackedVector3Array, from: Vector3 = Vector3.INF) -> float:
	if points.is_empty():
		return INF
	var total := 0.0
	if from != Vector3.INF:
		total += from.distance_to(points[0])
	for i in range(1, points.size()):
		total += points[i - 1].distance_to(points[i])
	return total


## Random walkable point around [param center] that an NPC standing at
## [param from] can actually reach without a silly detour. Vector3.INF when
## nothing qualified after a few tries (caller keeps its old behaviour).
static func random_reachable_point(center: Vector3, radius: float, from: Vector3,
		min_dist: float = 1.5, tries: int = 4) -> Vector3:
	var path := random_reachable_path(center, radius, from, min_dist, tries)
	return path[path.size() - 1] if not path.is_empty() else Vector3.INF


## Same pick as [method random_reachable_point], but returns the corner path
## (last point is the destination) so the walker can follow it without a
## second query. One path query per try: the path end is already the nearest
## point of the guess that is connected to [param from].
static func random_reachable_path(center: Vector3, radius: float, from: Vector3,
		min_dist: float = 1.5, tries: int = 4) -> PackedVector3Array:
	if not is_ready():
		return PackedVector3Array()
	var reach := maxf(radius, min_dist + 0.5)
	for _try in tries:
		var guess := _wander_guess(center, min_dist, reach)
		var path := _raw_path(from, guess)
		if _wander_ok(path, guess, center, reach, from):
			return path
	return PackedVector3Array()


static func _wander_guess(center: Vector3, min_dist: float, reach: float) -> Vector3:
	var angle := randf() * TAU
	var dist := randf_range(min_dist, reach)
	return center + Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)


## A wander pick's path is usable. Safe on a worker thread.
static func _wander_ok(path: PackedVector3Array, guess: Vector3, center: Vector3,
		reach: float, from: Vector3) -> bool:
	if path.is_empty():
		return false
	var end := path[path.size() - 1]
	# Guess fell inside a building or another floor: the path stops at the
	# wall instead, and a walk to stare at a wall reads as broken.
	if not _near(end, guess, 1.5):
		return false
	if Vector2(end.x, end.z).distance_to(Vector2(center.x, center.z)) > reach + 1.0 \
			or Vector2(end.x, end.z).distance_to(Vector2(from.x, from.z)) < 0.8:
		return false
	var straight := maxf(from.distance_to(end), 0.5)
	return path_length(path, from) <= straight * 2.6 + 4.0
