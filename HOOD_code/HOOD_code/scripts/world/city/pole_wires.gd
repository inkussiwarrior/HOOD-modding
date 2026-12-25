@tool
class_name PoleWires
extends Node3D

## Procedural power lines between street light poles. Drop one PoleWires node
## into a district, point [member poles_root] at the folder that holds its
## poles, and every peer strings black wires between neighbouring poles when
## the world loads (client-side visual only: no collision, no RPC, nothing
## saved; the same poles and the same static world give every peer the same
## wires).
##
## [b]Poles[/b] are the nodes in [member pole_group] under [member poles_root]
## (`street_lamp.tscn` carries the group), plus, when [member pole_scenes] is
## set, instances of those scenes found by walking the root. A pole's wires
## start at its `WireAttach*` Marker3D children if it has any, else at the
## insulator tops in [constant SCENE_ATTACH] for its scene, else at
## [member attach_points]. The line through those points is the crossarm; the
## wires run across it.
##
## [b]Links[/b] (greedy, shortest first, deterministic): along-street spans
## (the span runs within [member along_angle] of both poles' wire axis) up to
## [member max_span]; then short cross spans (across a street, round a corner)
## up to [member cross_span] with [member cross_wires] wires; then up to
## [member junction_spans] long straight spans across a junction (up to
## [member junction_span], between line ends only). Each pole takes at most
## [member max_degree] links, two links at one pole stay [member min_link_angle]
## apart, and a span whose sagging wire would pass through anything on
## [member blocker_mask] (World + PlacedProp: buildings, walls, fences) is
## skipped.
##
## [b]Drawing[/b]: one MultiMeshInstance3D per [member chunk_size] cell (one
## draw each), one instance per wire over a shared thin three-sided tube; the
## sag is done in the vertex shader (`shaders/pole_wire.gdshader`), so a
## build only fills one transform per wire. The shader also widens far wires
## to about a pixel so they don't break into dashes at the low resolution. Unshaded black, no shadow, a
## [member view_range] draw range through [method PropCuller.scale_range].
## In the editor, the inspector's Preview button draws the wires (not saved).
##
## [b]Knocked-over poles[/b] ([StreetLamp], local only): [method drop_pole]
## hides the wires on that pole's spans (a negative radius in the instance's
## custom data; the shader collapses it), [method restore_pole] shows them
## again unless the pole at the other end is still down. The links stay as
## they are: never [method build] again for this, it would re-link greedily.

const GROUP := &"street_pole"
## Every built PoleWires joins it ([method set_pole_down] finds the owner).
const WIRES_GROUP := &"pole_wires"
const MARKER_PREFIX := "WireAttach"
const LAMP_SCENE := "res://scenes/world/neighborhood/props/street_lamp.tscn"
const POLE_SCENE := "res://scenes/world/city/pieces/Props/StreetLightPoll_5.tscn"
## StreetLightPoll_5's four crossarm insulator tops (pole-local; the crossarm
## runs along X, so the wires run along Z).
const POLE_TOP: Array[Vector3] = [
	Vector3(-0.92, 6.76, 0.0), Vector3(-0.44, 6.76, 0.0),
	Vector3(0.44, 6.76, 0.0), Vector3(0.92, 6.76, 0.0),
]
## Attach points per pole scene, used when the pole has no `WireAttach*` markers.
const SCENE_ATTACH := {
	LAMP_SCENE: POLE_TOP,
	POLE_SCENE: POLE_TOP,
}
const DEFAULT_MATERIAL := preload("res://resources/world/pole_wire.tres")
const CONTAINER := &"Wires"

enum Kind { MAIN, CROSS, JUNCTION }

@export var build_on_ready := true

@export_group("Poles")
## Only poles under this node are wired.
@export var poles_root: NodePath = ^".."
## Poles are the nodes in this group under [member poles_root]. Empty: none.
@export var pole_group: StringName = GROUP
## Extra pole scenes matched by walking [member poles_root] (every node under
## it is visited, so keep the root a pole folder when this is set).
@export var pole_scenes: PackedStringArray = []
## Pole-local attach points for poles with no markers and no
## [constant SCENE_ATTACH] row.
@export var attach_points: PackedVector3Array = PackedVector3Array(POLE_TOP)

@export_group("Links")
## Longest along-street span, metres (horizontal).
@export_range(5.0, 60.0, 0.5, "suffix:m") var max_span := 30.0
## Longest span across a street or round a corner.
@export_range(0.0, 40.0, 0.5, "suffix:m") var cross_span := 14.0
## Links per pole.
@export_range(1, 3) var max_degree := 2
## A span counts as along the street when it is within this angle of both
## poles' wire axis (the normal of the crossarm).
@export_range(0.0, 89.0, 1.0, "suffix:°") var along_angle := 40.0
## Two links at one pole are at least this far apart (no doubled wires).
@export_range(0.0, 90.0, 1.0, "suffix:°") var min_link_angle := 35.0
## Long straight spans across a junction, added last between line ends.
@export_range(0, 8) var junction_spans := 1
@export_range(5.0, 80.0, 0.5, "suffix:m") var junction_span := 45.0
## Junction spans must be within this angle of both poles' wire axis.
@export_range(0.0, 89.0, 1.0, "suffix:°") var junction_angle := 20.0
## Largest height difference between two linked poles (street levels).
@export_range(0.0, 30.0, 0.5, "suffix:m") var max_rise := 6.0
## A span is skipped when its sagging wire would hit these layers.
@export_flags_3d_physics var blocker_mask := 1 | 16

@export_group("Wires")
## Parallel wires on an along-street or junction span.
@export_range(1, 4) var wires_per_span := 4
## Wires on a cross span (they would overlap, so keep it at 1).
@export_range(1, 4) var cross_wires := 1
## Sag at mid-span as a share of the span length.
@export_range(0.0, 0.15, 0.005) var sag_share := 0.035
## Wire diameter, metres.
@export_range(0.01, 0.3, 0.005, "suffix:m") var thickness := 0.06
## Straight pieces per wire.
@export_range(2, 24) var segments := 8
## Side of the square cells wires are merged into (one draw each).
@export_range(16.0, 256.0, 1.0, "suffix:m") var chunk_size := 64.0
## Draw range at the default View distance ([method PropCuller.scale_range]).
@export_range(20.0, 400.0, 1.0, "suffix:m") var view_range := 110.0
## Null: the shared `resources/world/pole_wire.tres`.
@export var material: Material

@export_group("Editor")
@export_tool_button("Preview wires", "Reload") var preview_button: Callable = build
@export_tool_button("Clear preview", "Remove") var clear_button: Callable = clear

## Collected poles, sorted by position (same order on every peer).
var poles: Array[Node3D] = []
## Accepted links: (pole index a, pole index b, [enum Kind]).
var links: Array[Vector3i] = []
## Spans that passed the distance, degree and angle rules but hit a blocker.
var blocked: Array[Vector2i] = []
## One per chunk cell.
var chunks: Array[MultiMeshInstance3D] = []
var wire_count := 0
## Last [method build], microseconds: total, and collect / link / mesh.
var build_usec := 0
var build_parts := Vector3i.ZERO

static var _templates := {}

var _pts: Array[PackedVector3Array] = []
var _ctr := PackedVector3Array()
var _axis := PackedVector3Array()
var _rids: Array = []
var _deg := PackedInt32Array()
var _dirs: Array[PackedVector3Array] = []
var _query: PhysicsRayQueryParameters3D
var _space: PhysicsDirectSpaceState3D
## Pole node -> its index in [member poles].
var _index := {}
## Per link: (chunk index, first instance, wire count). A link's wires sit
## next to each other in one chunk.
var _link_span := PackedInt32Array()
## Link index -> true while its wires are hidden.
var _hidden := {}
## Poles knocked over right now ([method drop_pole]) -> true.
var _down := {}


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	add_to_group(WIRES_GROUP)
	if not build_on_ready:
		return
	# Every body of the loading world entered the tree before any _ready, and
	# Jolt answers rays against bodies added this frame, so the blocker rays
	# see the buildings now (smoke _test_pole_wires).
	build()


## Collects the poles, links them and draws the wires. Safe to call again.
func build() -> void:
	var t0 := Time.get_ticks_usec()
	var down := _down.keys()
	clear()
	_collect()
	var t1 := Time.get_ticks_usec()
	_link()
	var t2 := Time.get_ticks_usec()
	_build_meshes()
	var t3 := Time.get_ticks_usec()
	build_usec = t3 - t0
	build_parts = Vector3i(t1 - t0, t2 - t1, t3 - t2)
	# Poles still knocked over keep their wires hidden.
	for pole: Variant in down:
		if is_instance_valid(pole) and _index.has(pole):
			drop_pole(int(_index[pole]))


func clear() -> void:
	for child: Node in get_children(true):
		if child.name == CONTAINER:
			remove_child(child)
			child.free()
	poles.clear()
	links.clear()
	blocked.clear()
	chunks.clear()
	wire_count = 0
	_index.clear()
	_link_span.clear()
	_hidden.clear()
	_down.clear()


## Index of [param pole] in [member poles], or -1 when it is not wired here.
func index_of(pole: Node) -> int:
	return int(_index.get(pole, -1))


## Number of wires strung to pole [param index].
func wires_at(index: int) -> int:
	var count := 0
	for l in links.size():
		if links[l].x == index or links[l].y == index:
			count += _link_span[l * 3 + 2]
	return count


## Wires hidden right now (knocked-over poles).
func hidden_wires() -> int:
	var count := 0
	for l: int in _hidden:
		count += _link_span[l * 3 + 2]
	return count


## Pole [param index] was knocked over ([StreetLamp]): hide its wires.
func drop_pole(index: int) -> void:
	if index < 0 or index >= poles.size():
		return
	_down[poles[index]] = true
	_refresh_links(index)


## Pole [param index] stands again: its wires come back, except those whose
## other pole is still down.
func restore_pole(index: int) -> void:
	if index < 0 or index >= poles.size():
		return
	_down.erase(poles[index])
	_refresh_links(index)


## Every PoleWires that wires [param pole] hides ([param down]) or shows its
## wires. Event time only (walks a group).
static func set_pole_down(pole: Node, down: bool) -> void:
	if pole == null or not pole.is_inside_tree():
		return
	for node: Node in pole.get_tree().get_nodes_in_group(WIRES_GROUP):
		var wires := node as PoleWires
		var index := wires.index_of(pole) if wires != null else -1
		if index < 0:
			continue
		if down:
			wires.drop_pole(index)
		else:
			wires.restore_pole(index)


## Shows or hides the wires of every link at pole [param index]: hidden while
## either end is down (a negative radius in the custom data; the shader
## collapses the wire).
func _refresh_links(index: int) -> void:
	var radius := thickness * 0.5
	for l in links.size():
		var link := links[l]
		if link.x != index and link.y != index:
			continue
		var hide := _down.has(poles[link.x]) or _down.has(poles[link.y])
		if hide == _hidden.has(l) or l * 3 + 2 >= _link_span.size():
			continue
		if hide:
			_hidden[l] = true
		else:
			_hidden.erase(l)
		var mm := chunks[_link_span[l * 3]].multimesh
		var first := _link_span[l * 3 + 1]
		var ends := wire_ends(link)
		for k in _link_span[l * 3 + 2]:
			var sag := sag_of(ends[k * 2], ends[k * 2 + 1])
			mm.set_instance_custom_data(first + k, Color(sag, -radius if hide else radius, 0.0, 0.0))


## World-space wire ends of one link: pairs (a0, b0, a1, b1, ...).
func wire_ends(link: Vector3i) -> PackedVector3Array:
	var i := link.x
	var j := link.y
	var dir := _ctr[j] - _ctr[i]
	dir.y = 0.0
	dir = dir.normalized()
	var pa := _pts[i]
	var pb := _pts[j]
	var out := PackedVector3Array()
	if link.z == Kind.CROSS:
		# Nearest insulator to the other pole on each side.
		var oa := _order(pa, -dir)
		var ob := _order(pb, dir)
		for k in mini(cross_wires, mini(oa.size(), ob.size())):
			out.append(pa[oa[k]])
			out.append(pb[ob[k]])
		return out
	# Pair insulators by their side of the span, so wires never cross.
	var side := dir.cross(Vector3.UP)
	var la := _order(pa, side)
	var lb := _order(pb, side)
	var n := mini(wires_per_span, mini(la.size(), lb.size()))
	for k in n:
		out.append(pa[la[_spread(la.size(), n, k)]])
		out.append(pb[lb[_spread(lb.size(), n, k)]])
	return out


## Sag of a wire from [param a] to [param b], metres.
func sag_of(a: Vector3, b: Vector3) -> float:
	return sag_share * a.distance_to(b)


## The attach centroid of pole [param index] (world space).
func pole_center(index: int) -> Vector3:
	return _ctr[index]


## Distance from [param at] (world) to the nearest wire strung here, each wire
## followed along its sag; INF with none within [param reach] of its ends'
## box. Read-only: scripted camera paths keep clear of the wires, which have
## no collision ([OpeningCinematic]).
func gap_to(at: Vector3, reach: float = 30.0) -> float:
	var best := INF
	for link: Vector3i in links:
		var ends := wire_ends(link)
		for k in range(0, ends.size() - 1, 2):
			var a := ends[k]
			var b := ends[k + 1]
			var sag := sag_of(a, b)
			var box := AABB(a, Vector3.ZERO).expand(b)
			box.position.y -= sag
			box.size.y += sag
			if not box.grow(minf(reach, best)).has_point(at):
				continue
			var prev := a
			for s in range(1, segments + 1):
				var t := float(s) / float(segments)
				var p := a.lerp(b, t) + Vector3.DOWN * sag * 4.0 * t * (1.0 - t)
				best = minf(best, at.distance_to(Geometry3D.get_closest_point_to_segment(at, prev, p)))
				prev = p
	return best


func _collect() -> void:
	_pts.clear()
	_ctr.clear()
	_axis.clear()
	_rids.clear()
	_deg.clear()
	_dirs.clear()
	var root := get_node_or_null(poles_root)
	if root == null:
		return
	var found: Array[Node3D] = []
	var seen := {}
	if pole_group != &"":
		for node: Node in get_tree().get_nodes_in_group(pole_group):
			var pole := node as Node3D
			if pole != null and (pole == root or root.is_ancestor_of(pole)):
				found.append(pole)
				seen[pole] = true
	if not pole_scenes.is_empty():
		_walk(root, found, seen)
	var keyed: Array = []
	for pole: Node3D in found:
		var p := pole.global_position
		keyed.append([p.x, p.z, p.y, pole])
	keyed.sort()
	for row: Array in keyed:
		_add_pole(row[3] as Node3D)


func _walk(node: Node, found: Array[Node3D], seen: Dictionary) -> void:
	for child: Node in node.get_children():
		if seen.has(child):
			continue
		if child is Node3D and pole_scenes.has(child.scene_file_path):
			found.append(child as Node3D)
			seen[child] = true
			continue
		_walk(child, found, seen)


func _add_pole(pole: Node3D) -> void:
	var xf := pole.global_transform
	var pts := PackedVector3Array()
	var rids: Array[RID] = []
	if pole is CollisionObject3D:
		rids.append((pole as CollisionObject3D).get_rid())
	for node: Node in pole.find_children("*", "", true, false):
		if node is CollisionObject3D:
			rids.append((node as CollisionObject3D).get_rid())
		elif node is Marker3D and node.name.begins_with(MARKER_PREFIX):
			pts.append((node as Node3D).global_position)
	if pts.is_empty():
		var local: Variant = SCENE_ATTACH.get(pole.scene_file_path, attach_points)
		for p: Vector3 in local:
			pts.append(xf * p)
	if pts.is_empty():
		return
	var center := Vector3.ZERO
	for p: Vector3 in pts:
		center += p
	center /= pts.size()
	# Crossarm: the two attach points furthest apart; one point uses the
	# pole's X axis.
	var arm := xf.basis.x
	var best := 0.0025
	for a in pts.size():
		for b in range(a + 1, pts.size()):
			var d := pts[b] - pts[a]
			d.y = 0.0
			if d.length_squared() > best:
				best = d.length_squared()
				arm = d
	arm.y = 0.0
	arm = arm.normalized() if arm.length_squared() > 1e-6 else Vector3.RIGHT
	_index[pole] = poles.size()
	poles.append(pole)
	_pts.append(pts)
	_ctr.append(center)
	_axis.append(Vector3(-arm.z, 0.0, arm.x))
	_rids.append(rids)
	_deg.append(0)
	_dirs.append(PackedVector3Array())


func _link() -> void:
	var count := poles.size()
	if count < 2:
		return
	if is_inside_tree() and blocker_mask != 0:
		_space = get_world_3d().direct_space_state
		_query = PhysicsRayQueryParameters3D.new()
		_query.collision_mask = blocker_mask
	else:
		_space = null
	var reach := maxf(max_span, cross_span)
	if junction_spans > 0:
		reach = maxf(reach, junction_span)
	var cos_along := cos(deg_to_rad(along_angle))
	var cos_junction := cos(deg_to_rad(junction_angle))
	var grid := {}
	for i in count:
		var cell := Vector2i(floori(_ctr[i].x / reach), floori(_ctr[i].z / reach))
		var bucket: PackedInt32Array = grid.get(cell, PackedInt32Array())
		bucket.append(i)
		grid[cell] = bucket
	# Candidates as sortable keys: length in mm, then a, then b.
	var main := PackedInt64Array()
	var cross := PackedInt64Array()
	var junction := PackedInt64Array()
	for i in count:
		var c := _ctr[i]
		var cell := Vector2i(floori(c.x / reach), floori(c.z / reach))
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var bucket: Variant = grid.get(cell + Vector2i(dx, dz))
				if bucket == null:
					continue
				for j: int in bucket:
					if j <= i:
						continue
					var d := _ctr[j] - c
					if absf(d.y) > max_rise:
						continue
					d.y = 0.0
					var length := d.length()
					if length < 0.5 or length > reach:
						continue
					var dir := d / length
					var align := minf(absf(_axis[i].dot(dir)), absf(_axis[j].dot(dir)))
					var key := (int(length * 1000.0) << 32) | (i << 16) | j
					if align >= cos_along and length <= max_span:
						main.append(key)
					elif length <= cross_span:
						cross.append(key)
					elif junction_spans > 0 and align >= cos_junction and length <= junction_span:
						junction.append(key)
	main.sort()
	cross.sort()
	junction.sort()
	for key: int in main:
		_try((key >> 16) & 0xFFFF, key & 0xFFFF, Kind.MAIN)
	for key: int in cross:
		_try((key >> 16) & 0xFFFF, key & 0xFFFF, Kind.CROSS)
	var added := 0
	for key: int in junction:
		if added >= junction_spans:
			break
		var i := (key >> 16) & 0xFFFF
		var j := key & 0xFFFF
		if _deg[i] <= 1 and _deg[j] <= 1 and _try(i, j, Kind.JUNCTION):
			added += 1
	_space = null
	_query = null


func _try(i: int, j: int, kind: Kind) -> bool:
	if _deg[i] >= max_degree or _deg[j] >= max_degree:
		return false
	var dir := _ctr[j] - _ctr[i]
	dir.y = 0.0
	dir = dir.normalized()
	if _crowded(i, dir) or _crowded(j, -dir):
		return false
	if not _clear(i, j):
		blocked.append(Vector2i(i, j))
		return false
	links.append(Vector3i(i, j, kind))
	_deg[i] += 1
	_deg[j] += 1
	var at_i := _dirs[i]
	at_i.append(dir)
	_dirs[i] = at_i
	var at_j := _dirs[j]
	at_j.append(-dir)
	_dirs[j] = at_j
	return true


func _crowded(i: int, dir: Vector3) -> bool:
	var limit := cos(deg_to_rad(min_link_angle))
	for other: Vector3 in _dirs[i]:
		if other.dot(dir) > limit:
			return true
	return false


## The wire's centre line, as two rays through its lowest point, meets nothing
## on [member blocker_mask] apart from the two poles.
func _clear(i: int, j: int) -> bool:
	if _space == null:
		return true
	var a := _ctr[i]
	var b := _ctr[j]
	var low := (a + b) * 0.5 + Vector3.DOWN * sag_of(a, b)
	var skip: Array[RID] = []
	skip.append_array(_rids[i])
	skip.append_array(_rids[j])
	_query.exclude = skip
	_query.from = a
	_query.to = low
	if not _space.intersect_ray(_query).is_empty():
		return false
	_query.from = low
	_query.to = b
	return _space.intersect_ray(_query).is_empty()


func _build_meshes() -> void:
	if links.is_empty():
		return
	var to_local := global_transform.affine_inverse()
	# Per chunk: flat runs of (ax, ay, az, bx, by, bz) in this node's space.
	var cells := {}
	# Per link: its cell; [member _link_span] gets the chunk index below.
	var link_cells: Array[Vector2i] = []
	_link_span.resize(links.size() * 3)
	for l in links.size():
		var link := links[l]
		var ends := wire_ends(link)
		var mid := to_local * ((_ctr[link.x] + _ctr[link.y]) * 0.5)
		var cell := Vector2i(floori(mid.x / chunk_size), floori(mid.z / chunk_size))
		var run: PackedVector3Array = cells.get(cell, PackedVector3Array())
		_link_span[l * 3 + 1] = run.size() / 2
		_link_span[l * 3 + 2] = ends.size() / 2
		link_cells.append(cell)
		for k in ends.size():
			run.append(to_local * ends[k])
		cells[cell] = run
	var container := Node3D.new()
	container.name = CONTAINER
	add_child(container, false, Node.INTERNAL_MODE_BACK)
	var mesh := _template(thickness * 0.5, segments)
	var mat := material if material != null else DEFAULT_MATERIAL
	var keys := cells.keys()
	keys.sort()
	for cell: Vector2i in keys:
		var run: PackedVector3Array = cells[cell]
		var wires := run.size() / 2
		var lo := run[0]
		var hi := run[0]
		var max_sag := 0.0
		for p: Vector3 in run:
			lo = lo.min(p)
			hi = hi.max(p)
		for w in wires:
			max_sag = maxf(max_sag, sag_of(run[w * 2], run[w * 2 + 1]))
		lo.y -= max_sag
		var origin := (lo + hi) * 0.5
		var buf := PackedFloat32Array()
		buf.resize(wires * 16)
		for w in wires:
			var a := run[w * 2] - origin
			var x := run[w * 2 + 1] - origin - a
			var n := x.normalized()
			var side := n.cross(Vector3.UP)
			side = side.normalized() if side.length_squared() > 1e-6 else Vector3.BACK
			var up := side.cross(n)
			var o := w * 16
			buf[o] = x.x
			buf[o + 1] = up.x
			buf[o + 2] = side.x
			buf[o + 3] = a.x
			buf[o + 4] = x.y
			buf[o + 5] = up.y
			buf[o + 6] = side.y
			buf[o + 7] = a.y
			buf[o + 8] = x.z
			buf[o + 9] = up.z
			buf[o + 10] = side.z
			buf[o + 11] = a.z
			buf[o + 12] = sag_of(run[w * 2], run[w * 2 + 1])
			buf[o + 13] = thickness * 0.5
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = wires
		mm.buffer = buf
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Chunk_%d_%d" % [cell.x, cell.y]
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.position = origin
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		var pad := Vector3.ONE * thickness
		mmi.custom_aabb = AABB(lo - origin - pad, hi - lo + pad * 2.0)
		mmi.visibility_range_end_margin = PropCuller.RANGE_MARGIN
		container.add_child(mmi)
		PropCuller.scale_range(mmi, view_range)
		cells[cell] = chunks.size()
		chunks.append(mmi)
		wire_count += wires
	for l in links.size():
		_link_span[l * 3] = int(cells[link_cells[l]])


## Indices of [param pts] sorted by their projection on [param axis].
static func _order(pts: PackedVector3Array, axis: Vector3) -> PackedInt32Array:
	var order := PackedInt32Array()
	var keys := PackedFloat32Array()
	for k in pts.size():
		var key := pts[k].dot(axis)
		var at := keys.size()
		while at > 0 and keys[at - 1] > key:
			at -= 1
		keys.insert(at, key)
		order.insert(at, k)
	return order


## The [param k]th of [param n] picks spread evenly over [param size] slots.
static func _spread(size: int, n: int, k: int) -> int:
	if n <= 1:
		return (size - 1) / 2
	return roundi(float(k) * float(size - 1) / float(n - 1))


## A straight three-sided tube from x 0 to 1 (UV.x = x, radial normals: the
## shader widens far wires along them), shared per size.
static func _template(radius: float, segs: int) -> ArrayMesh:
	var key := "%.4f:%d" % [radius, segs]
	if _templates.has(key):
		return _templates[key]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for s in segs + 1:
		var t := float(s) / segs
		for k in 3:
			var ang := TAU * k / 3.0 + PI * 0.5
			var out := Vector3(0.0, cos(ang), sin(ang))
			verts.append(Vector3(t, 0.0, 0.0) + out * radius)
			normals.append(out)
			uvs.append(Vector2(t, k / 3.0))
	for s in segs:
		for k in 3:
			var a := s * 3 + k
			var b := s * 3 + (k + 1) % 3
			var c := a + 3
			var d := b + 3
			idx.append_array([a, c, b, b, c, d])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_templates[key] = mesh
	return mesh
