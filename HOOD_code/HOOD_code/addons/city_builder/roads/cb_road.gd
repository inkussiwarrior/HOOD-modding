@tool
class_name CBRoad
extends Node3D

## A procedural road, sidewalk or paved walking area drawn by the City
## Builder's Roads tab (`roads_tool.gd`), kept by the built map: the mesh, the
## collision and the street lights are rebuilt from these properties when the
## node enters the tree (editor and game) and whenever a property changes
## (editor). Nothing generated is saved: the children are internal and unowned.
##
## [member points] is the centreline in local space; each point's Y is its
## street height, so a segment between two heights is a ramp (its raised sides
## are walled in `g_wall` down to the lowest point, plus [member foundation]).
##
## [b]Layering[/b] (no z-fighting where pieces meet or cross): the dark road top
## is 0.02 m over its points, the regular road 0.03 (it paints over the dark
## one at a crossing), a walking area 0.05, a sidewalk 0.02 + [member kerb_height]
## behind kerb faces that reach 0.05 m under the points. Two pieces of
## one kind overlap with the same world-planar texels, so they never flicker.
##
## [b]Kerbs and rounded corners.[/b] Every sidewalk edge that faces road (an
## auto sidewalk's road side, its cut-back ends and open ends; a SIDEWALK
## piece's edges with a road beside them) carries a kerb stone band
## ([constant KERB_W] wide, `dt_kerb`, [constant KERB_LIFT] over the slabs, no
## collision of its own) and a `dt_kerb` face; the other edges stay `g_wall`. Where sidewalk meets at a corner that points into the
## road (the corners of a junction, the inside of a road's bend, the outside
## of a SIDEWALK piece's bend or of two SIDEWALK pieces making an L), the
## corner is cut back to an arc of [member corner_radius]
## ([constant CORNER_SEGMENTS] chords; see [method corner_fillets]) and the
## cut-away part is laid again at street level in the surface under it (the
## road's own asphalt at a junction; the road, dark road or walk area found
## under a SIDEWALK piece's corner, plain concrete over bare ground), with
## collision, so a rounded corner never leaves a hole. Two roads round a
## shared junction corner to the same radius (the smaller of the two).
## Road markings sit 8-10 mm over the asphalt and stop inside other roads;
## [member crosswalks] paints zebra bands where the road meets another one.
##
## [b]Roads[/b] can grow their own sidewalks ([member sidewalks]): a raised band
## each side, cut back wherever another road's carriageway crosses or tees in
## (never over road surface; the bands of two crossing roads meet at the
## corners), with street lights when [member lamps] is on. Junctions with
## other roads are found analytically ([method junctions]): their centre and
## corners are snap points, zebras sit across the mouth of each arm, and
## [member traffic_lights] puts TrafficLight.tscn on two opposite corners (one
## per corner at a T), owned by one of the two roads so none is doubled.
##
## One MeshInstance3D (one surface per material used: road 1-6, sidewalk 2-4,
## walking area 1-2) + one StaticBody3D (World layer) trimesh per piece.

enum Kind { ROAD, DARK_ROAD, SIDEWALK, WALK_AREA }
enum LampSide { RIGHT, LEFT, BOTH }

const MeshBuilder := preload("res://addons/city_builder/roads/cb_mesh.gd")
const LAMP_SCENE := "res://scenes/world/neighborhood/props/street_lamp.tscn"
const TRAFFIC_LIGHT_SCENE := "res://scenes/world/city/pieces/ShopProps/TrafficLight.tscn"
## TrafficLight.tscn: pole position (scene-local) and the heading of its
## diagonal arm (local +X / -Z, reaching over the junction from a corner).
const TRAFFIC_LIGHT_PIVOT := Vector3(-2.589, 0.0, 2.061)
const TRAFFIC_LIGHT_ARM := Vector3(1.0, 0.0, -1.0)
## Pole distance out from the kerb corner, diagonally.
const TRAFFIC_LIGHT_OUT := 1.0
## Pole distance behind a rounded corner's kerb.
const TRAFFIC_LIGHT_BACK := 0.35
## Lamps keep this far from a junction corner.
const LAMP_CORNER_CLEAR := 3.5
## Roads meeting at less than this sine are not a junction (parallel or a
## shallow merge).
const JUNCTION_SIN := 0.7
## Called with the piece after every rebuild (editor: the City Builder sets it
## to re-index picking). Never set in game.
static var on_rebuilt: Callable
## Every built road / stair piece joins this group (not saved) for snapping
## and junction markings.
const GROUP := &"cb_piece"
## Street openings (sewer entrances' `SurfaceHole`): a Node3D in this group
## with meta `hole_size` (Vector2: X and Z of a rectangle centred on it). The
## surface, collision and street lights inside one are left out.
const HOLE_GROUP := &"cb_surface_hole"
## Stair scenes placed beside the pieces (same parent): roads, sidewalks and
## walk areas leave out their footprint, like a street opening, so the steps
## stay visible and walkable. The footprint is the scene's mesh bounds.
const STAIR_SCENES: Array[String] = [
	"res://scenes/world/city/pieces/Terrain/Stairs.tscn",
	"res://scenes/world/city/pieces/Terrain/StairsUnderpass.tscn",
	"res://scenes/world/city/pieces/Interiors/Stairs_001.tscn",
	"res://scenes/world/garages/roof_stair.tscn",
]
## scene path -> AABB of its meshes (scene-local).
static var _stair_boxes := {}
const SKIRT := 0.05
## Kerb stone band on top of a sidewalk's road-facing edges. One value for
## every piece: the bands of two crossing roads lie over each other.
const KERB_W := 0.25
## The kerb stone band lies this far over the slabs (no collision, like the
## road markings).
const KERB_LIFT := 0.006
## Kerb rules of an edge, see [method _sampled_runs].
enum { RULE_ROAD, RULE_OPEN, RULE_KERB }
## Chords of a rounded sidewalk corner.
const CORNER_SEGMENTS := 5
## A corner's radius stays under this share of the sidewalk's width.
const CORNER_WIDTH_SHARE := 0.8
const MITRE_MAX := 2.5
## Side faces taller than this are retaining walls (`g_wall`) on any kind.
const WALL_MIN := 0.3
const LINE_LIFT := 0.008
const ZEBRA_LIFT := 0.01
const LINE_W := 0.12
const DASH := 3.0
const GAP := 6.0
## Zebra band: starts this far outside the other road's edge, this deep.
const CW_GAP := 0.6
const CW_DEPTH := 3.0
const SAMPLE := 0.25
const CENTRE_MIN_WIDTH := 4.5
const WIDE_WIDTH := 11.0

@export var kind := Kind.ROAD:
	set(v):
		kind = v
		_changed()
@export_range(0.5, 40.0, 0.05, "or_greater", "suffix:m") var width := 7.5:
	set(v):
		width = maxf(v, 0.1)
		_changed()
## Centreline, local space. Y is the street height at that point.
@export var points := PackedVector3Array():
	set(v):
		points = v
		_changed()
## Sidewalk kerb above the points' height (plus 0.02).
@export_range(0.0, 0.4, 0.005, "suffix:m") var kerb_height := 0.13:
	set(v):
		kerb_height = v
		_changed()
## Sidewalks: radius of the rounded corners that point into a road (junction
## corners of a road's auto sidewalks, the turns of a SIDEWALK piece). 0 keeps
## them square. A junction corner uses the smaller radius of its two roads,
## and never more than [constant CORNER_WIDTH_SHARE] of the sidewalk width.
@export_range(0.0, 6.0, 0.05, "suffix:m") var corner_radius := 2.0:
	set(v):
		corner_radius = maxf(v, 0.0)
		_changed()
## Side walls reach this far below the lowest point (an upper-level street
## walled down to the level below).
@export_range(0.0, 60.0, 0.05, "or_greater", "suffix:m") var foundation := 0.0:
	set(v):
		foundation = maxf(v, 0.0)
		_changed()

@export_group("Markings")
## Roads: yellow dashed centre line (double yellow + white lanes from 11 m).
@export var centre_line := true:
	set(v):
		centre_line = v
		_changed()
## Roads: zebra bands where this road meets or crosses another road.
@export var crosswalks := true:
	set(v):
		crosswalks = v
		_changed()

@export_group("Auto sidewalks")
## Roads: a raised sidewalk each side, cut back at junctions.
@export var sidewalks := false:
	set(v):
		sidewalks = v
		_changed()
@export_range(0.5, 12.0, 0.05, "suffix:m") var sidewalk_width := 3.0:
	set(v):
		sidewalk_width = maxf(v, 0.3)
		_changed()
## Roads: TrafficLight.tscn at the corners of every junction with another road.
@export var traffic_lights := false:
	set(v):
		traffic_lights = v
		_changed()

@export_group("Street lights")
## Sidewalks (and roads with auto sidewalks): street_lamp.tscn poles along one
## or both edges.
@export var lamps := false:
	set(v):
		lamps = v
		_changed()
@export_range(4.0, 80.0, 0.5, "suffix:m") var lamp_spacing := 16.0:
	set(v):
		lamp_spacing = maxf(v, 1.0)
		_changed()
## Edge the poles stand on (left / right of the drawing direction); the lamp
## arm reaches out over that edge.
@export var lamp_side := LampSide.RIGHT:
	set(v):
		lamp_side = v
		_changed()
@export_range(0.1, 3.0, 0.05, "suffix:m") var lamp_inset := 0.45:
	set(v):
		lamp_inset = v
		_changed()

## Set before adding to the tree: no collision, no group (the tool's ghost).
var preview := false
## {verts, surfaces, collision_faces, lamps} of the last build (checks, report).
var last_stats := {}

var _parts := {}
## Holes of the last build (piece-local): [{xf, half}].
var _holes: Array = []
var _lamp_root: Node3D
var _tl_root: Node3D
## Junctions of the last build (piece-local), see [method junctions].
var _junctions: Array = []
## Auto sidewalk pieces of the last build (piece-local 2D polygons).
var _walk_polys: Array[PackedVector2Array] = []
## Rounded corners of the last build, see [method corner_fillets].
var _fillets: Array = []
## Other pieces near this one, for the build under way.
var _near: Array[CBRoad] = []
## A SIDEWALK piece is among them.
var _near_strips := false
var _pending := false
var _quiet := false
var _last_aabb := AABB()
# Cached geometry (local): sections [[L, R]...], per-segment dirs, cumulative s.
var _geo_dirty := true
var _left: PackedVector3Array
var _right: PackedVector3Array
var _dirs: PackedVector2Array
var _cum: PackedFloat32Array
var _quads: Array[PackedVector2Array] = []


func _enter_tree() -> void:
	if not preview:
		add_to_group(GROUP)
	if Engine.is_editor_hint():
		set_notify_transform(true)
		# Back in the tree after an undo / redo: the neighbours cut and mark again.
		if is_node_ready() and not preview:
			_notify_neighbours.call_deferred(_last_aabb)


func _ready() -> void:
	rebuild()
	if Engine.is_editor_hint() and not preview:
		_notify_neighbours(_last_aabb)


func _exit_tree() -> void:
	if Engine.is_editor_hint() and not preview and is_inside_tree():
		_notify_neighbours(_last_aabb)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and Engine.is_editor_hint() and is_node_ready():
		_changed()


# ------------------------------------------------------------------ queries

## The generated mesh (internal child), for picking.
func mesh_instance() -> MeshInstance3D:
	return _parts.get("mesh")



static func is_road_kind(k: int) -> bool:
	return k == Kind.ROAD or k == Kind.DARK_ROAD


## Top surface height above the points.
func top_offset() -> float:
	match kind:
		Kind.ROAD:
			return 0.03
		Kind.DARK_ROAD:
			return 0.02
		Kind.SIDEWALK:
			return 0.02 + kerb_height
	return 0.05


func surface_material() -> StringName:
	match kind:
		Kind.ROAD:
			return &"road"
		Kind.DARK_ROAD:
			return &"dark"
		Kind.SIDEWALK:
			return &"walk"
	return &"pave"


## Horizontal centreline length.
func length() -> float:
	_ensure_geo()
	return _cum[_cum.size() - 1] if _cum.size() > 0 else 0.0


## Steepest segment grade in percent.
func max_grade() -> float:
	var g := 0.0
	for i in points.size() - 1:
		var run := Vector2(points[i + 1].x - points[i].x, points[i + 1].z - points[i].z).length()
		if run > 0.01:
			g = maxf(g, absf(points[i + 1].y - points[i].y) / run * 100.0)
	return g


func is_ramp() -> bool:
	for i in points.size() - 1:
		if absf(points[i + 1].y - points[i].y) > 0.01:
			return true
	return false


## True when [param world] lies over this piece's footprint, within
## [param tol_y] of its street height there.
func covers(world: Vector3, tol_y := 1.0) -> bool:
	return _cover_seg(world, tol_y) >= 0


## World XZ direction of the segment under [param world], or zero.
func cover_dir(world: Vector3, tol_y := 1.0) -> Vector2:
	var i := _cover_seg(world, tol_y)
	if i < 0:
		return Vector2.ZERO
	var d := global_basis * Vector3(_dirs[i].x, 0.0, _dirs[i].y)
	return Vector2(d.x, d.z).normalized()


func _cover_seg(world: Vector3, tol_y: float) -> int:
	if not is_inside_tree():
		return -1
	_ensure_geo()
	var p := to_local(world)
	var p2 := Vector2(p.x, p.z)
	for i in _quads.size():
		if Geometry2D.is_point_in_polygon(p2, _quads[i]):
			var a := Vector2(points[i].x, points[i].z)
			var b := Vector2(points[i + 1].x, points[i + 1].z)
			var t := 0.0
			if a.distance_squared_to(b) > 1e-6:
				t = clampf((p2 - a).dot(b - a) / a.distance_squared_to(b), 0.0, 1.0)
			if absf(p.y - lerpf(points[i].y, points[i + 1].y, t)) <= tol_y:
				return i
	return -1


## World AABB of the footprint (street heights, not the walls).
func world_aabb() -> AABB:
	if not is_inside_tree():
		return AABB()
	_ensure_geo()
	if _left.is_empty():
		return AABB(global_position, Vector3.ZERO)
	var box := AABB(_left[0], Vector3.ZERO)
	for i in _left.size():
		box = box.expand(_left[i]).expand(_right[i])
	return global_transform * box


## Snap lines in world space for the Roads tab and the palette tabs:
## [{pts, outs (outward per segment), kind, along, top, node}].
## Edges and ends sit at the street height (pts); the walkable top is `top` above.
func cb_snap_lines() -> Array:
	if points.size() < 2 or not is_inside_tree():
		return []
	_ensure_geo()
	var xf := global_transform
	var bs := xf.basis.orthonormalized()
	var top := top_offset()
	var centre := PackedVector3Array()
	var left := PackedVector3Array()
	var right := PackedVector3Array()
	var lo := PackedVector3Array()
	var ro := PackedVector3Array()
	var zero := PackedVector3Array()
	for i in points.size():
		centre.append(xf * points[i])
		left.append(xf * _left[i])
		right.append(xf * _right[i])
	for i in _dirs.size():
		var n := _side(_dirs[i])
		lo.append((bs * Vector3(n.x, 0.0, n.y)).normalized())
		ro.append((bs * Vector3(-n.x, 0.0, -n.y)).normalized())
		zero.append(Vector3.ZERO)
	var d0 := _dirs[0]
	var d1 := _dirs[_dirs.size() - 1]
	var extra: Array = []
	if sidewalks and is_road_kind(kind):
		# Back of the auto sidewalks (buildings line up on it).
		var ratio := (width * 0.5 + sidewalk_width) / maxf(width * 0.5, 0.01)
		var walk_top := 0.02 + kerb_height
		for side: int in [1, -1]:
			var pts := PackedVector3Array()
			for i in points.size():
				var e := _left[i] if side > 0 else _right[i]
				pts.append(xf * (points[i] + (e - points[i]) * ratio))
			extra.append({"pts": pts, "outs": lo if side > 0 else ro, "kind": &"edge", "along": true, "top": walk_top, "node": self})
	# The middle of every segment of the centreline, both edges and the backs
	# of the auto sidewalks.
	var mids_of: Array = [[centre, zero], [left, lo], [right, ro]]
	for e: Dictionary in extra:
		if e.kind == &"edge":
			mids_of.append([e.pts, e.outs])
	for pair: Array in mids_of:
		var pts: PackedVector3Array = pair[0]
		var outs: PackedVector3Array = pair[1]
		for i in pts.size() - 1:
			var m := (pts[i] + pts[i + 1]) * 0.5
			var d := pts[i + 1] - pts[i]
			d.y = 0.0
			var alts: Array = []
			if outs[i] != Vector3.ZERO:
				alts.append({"dir": d.normalized(), "outward": outs[i]})
			extra.append({"pts": PackedVector3Array([m]), "outs": PackedVector3Array([outs[i]]), "kind": &"mid",
				"along": false, "top": top, "node": self, "highlight": mid_marker(m, d.normalized()), "alts": alts})
	for j: Dictionary in _junctions:
		var corners: Dictionary = j.corners
		var loop: Array = []
		for k: Vector2i in [Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, -1), Vector2i(-1, 1)]:
			if corners.has(k):
				loop.append(xf * (corners[k] as Vector3))
		var c := xf * (j.centre as Vector3)
		var hl: Array = loop.duplicate()
		if not loop.is_empty():
			hl.append(loop[0])
		hl.append(c)
		extra.append({"pts": PackedVector3Array([c]), "outs": PackedVector3Array([Vector3.ZERO]), "kind": &"junction",
			"along": false, "top": top, "node": self, "highlight": hl})
		# Each corner carries both kerb lines meeting there, so a strip drawn
		# along either one up to the corner still lies beside it.
		var bs3 := xf.basis.orthonormalized()
		var da: Vector2 = j.da
		var db: Vector2 = j.db
		var na := _side(da)
		var nb := _side(db)
		for k: Vector2i in [Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, -1), Vector2i(-1, 1)]:
			if not corners.has(k):
				continue
			var corner := xf * (corners[k] as Vector3)
			var alts: Array = [
				{"dir": (bs3 * Vector3(da.x, 0.0, da.y)).normalized(), "outward": (bs3 * Vector3(na.x * k.x, 0.0, na.y * k.x)).normalized()},
				{"dir": (bs3 * Vector3(db.x, 0.0, db.y)).normalized(), "outward": (bs3 * Vector3(nb.x * k.y, 0.0, nb.y * k.y)).normalized()},
			]
			extra.append({"pts": PackedVector3Array([corner]), "outs": PackedVector3Array([Vector3.ZERO]), "kind": &"junction_corner",
				"along": false, "top": top, "node": self, "highlight": [corner, c], "alts": alts})
	return extra + [
		{"pts": centre, "outs": zero, "kind": &"centre", "along": true, "top": top, "node": self},
		{"pts": left, "outs": lo, "kind": &"edge", "along": true, "top": top, "node": self},
		{"pts": right, "outs": ro, "kind": &"edge", "along": true, "top": top, "node": self},
		{"pts": PackedVector3Array([left[0], right[0]]), "outs": PackedVector3Array([(bs * Vector3(-d0.x, 0.0, -d0.y)).normalized()]),
			"kind": &"end", "along": true, "top": top, "node": self},
		{"pts": PackedVector3Array([left[left.size() - 1], right[right.size() - 1]]),
			"outs": PackedVector3Array([(bs * Vector3(d1.x, 0.0, d1.y)).normalized()]),
			"kind": &"end", "along": true, "top": top, "node": self},
	]


# ------------------------------------------------------------------ build

func _changed() -> void:
	_geo_dirty = true
	if not is_inside_tree() or not is_node_ready():
		return
	if _pending:
		return
	_pending = true
	_deferred_rebuild.call_deferred()


func _deferred_rebuild() -> void:
	if not _pending or not is_inside_tree():
		_pending = false
		return
	var old := _last_aabb
	rebuild()
	if Engine.is_editor_hint() and not preview and not _quiet:
		_notify_neighbours(_last_aabb if old == AABB() else old.merge(_last_aabb))
	_quiet = false


## A neighbour changed: rebuild the markings without telling the neighbours back.
func refresh_from_neighbour() -> void:
	if _pending:
		return
	_quiet = true
	_pending = true
	_deferred_rebuild.call_deferred()


func _notify_neighbours(box: AABB) -> void:
	if not is_inside_tree():
		return
	var grown := box.grow(1.0 + _reach())
	for n: Node in get_tree().get_nodes_in_group(GROUP):
		if n == self or not (n is CBRoad):
			continue
		var r := n as CBRoad
		# Roads cut and mark against each other; a sidewalk's kerbs and corners
		# follow the roads and sidewalks beside it.
		if (is_road_kind(r.kind) or r.kind == Kind.SIDEWALK) and r.world_aabb().grow(0.5 + r._reach()).intersects(grown):
			r.refresh_from_neighbour()


## Surface triangles (and the junction / sidewalk layout) for the current
## properties, piece-local, openings cut.
func build_geometry() -> MeshBuilder:
	_geo_dirty = true
	_ensure_geo()
	var b := MeshBuilder.new()
	b.uv_origin = global_position if is_inside_tree() else position
	_junctions = _find_junctions() if is_road_kind(kind) else []
	_walk_polys.clear()
	_fillets = []
	_near = _near_pieces()
	_near_strips = false
	for r in _near:
		_near_strips = _near_strips or r.kind == Kind.SIDEWALK
	if points.size() >= 2:
		if kind == Kind.SIDEWALK:
			_build_sidewalk_piece(b)
		else:
			_build_body(b)
		if is_road_kind(kind):
			_build_sidewalks(b)
			_build_markings(b)
	_holes = surface_holes()
	b.cut_holes(_holes)
	_near = []
	return b


## For [CBRoadBake]: {builder (visual triangles by material), collision
## (trimesh faces)}, piece-local.
func bake_geometry() -> Dictionary:
	var b := build_geometry()
	return {"builder": b, "collision": PackedVector3Array(b.collision)}


## Everything the surfaces depend on, as text (CBRoadBake.signature). Lamps
## and traffic lights are left out: they are not baked.
func bake_key() -> String:
	var v: Array = [width, kerb_height, foundation, sidewalk_width, corner_radius]
	for p: Vector3 in points:
		v.append_array([p.x, p.y, p.z])
	return "road|%d|%d%d%d|%s|%s" % [kind, int(centre_line), int(crosswalks), int(sidewalks),
		CBRoadBake.key_floats(v), CBRoadBake.key_xform(global_transform)]


func rebuild() -> void:
	_pending = false
	var bake: CBRoadBake = null if preview else CBRoadBake.covering(self)
	var b: MeshBuilder = null
	# A bake also keeps where each piece's street and traffic lights stand.
	var layout: Dictionary = bake.layout_of(self) if bake != null else {}
	if bake == null or (layout.is_empty() and is_road_kind(kind) and (traffic_lights or (lamps and sidewalks))):
		b = build_geometry()
	else:
		# Surfaces and the light layout come from the bake.
		_geo_dirty = true
		_ensure_geo()
		_junctions = []
		_walk_polys.clear()
		_fillets = []
		_holes = surface_holes()
	var mesh: ArrayMesh = null
	var shapes: Array = []
	if bake == null:
		mesh = b.to_mesh()
		var shape := b.to_shape()
		if shape != null and not preview:
			shapes.append(shape)
	MeshBuilder.apply(self, _parts, mesh, shapes)
	var lamp_count := _build_lamps(layout.get("lamps"))
	var light_count := _build_traffic_lights(layout.get("lights"))
	var ends: Array[Transform3D] = []
	if not preview and points.size() >= 2 and is_ramp():
		var d0 := _dirs[0]
		var d1 := _dirs[_dirs.size() - 1]
		ends.append(Transform3D(Basis.looking_at(Vector3(-d0.x, 0.0, -d0.y)), points[0]))
		ends.append(Transform3D(Basis.looking_at(Vector3(d1.x, 0.0, d1.y)), points[points.size() - 1]))
	MeshBuilder.connectors(self, ends)
	_last_aabb = world_aabb()
	last_stats = {"verts": b.vertex_count() if b != null else 0, "surfaces": mesh.get_surface_count() if mesh != null else 0,
		"collision_faces": b.collision.size() / 3 if b != null and bake == null and not preview else 0, "lamps": lamp_count,
		"baked": bake != null,
		"traffic_lights": light_count, "junctions": _junctions.size(), "walk_pieces": _walk_polys.size(),
		"fillets": _fillets.size()}
	if on_rebuilt.is_valid() and not preview:
		on_rebuilt.call(self)


## A small diamond across a line at [param m] (the midpoint snap marker).
static func mid_marker(m: Vector3, d: Vector3) -> Array:
	var u := d * 0.45
	var n := Vector3(-d.z, 0.0, d.x) * 0.45
	var lift := Vector3.UP * 0.05
	return [m + u + lift, m + n + lift, m - u + lift, m - n + lift, m + u + lift]


## How far generated content (auto sidewalks, traffic lights) reaches past
## the carriageway.
func _reach() -> float:
	return (sidewalk_width if sidewalks else 0.0) + 2.0


static func _side(d: Vector2) -> Vector2:
	return Vector2(-d.y, d.x)


func _ensure_geo() -> void:
	if not _geo_dirty:
		return
	_geo_dirty = false
	var n := points.size()
	_left = PackedVector3Array()
	_right = PackedVector3Array()
	_dirs = PackedVector2Array()
	_cum = PackedFloat32Array()
	_quads.clear()
	if n < 2:
		return
	for i in n - 1:
		var d := Vector2(points[i + 1].x - points[i].x, points[i + 1].z - points[i].z)
		_dirs.append(d.normalized() if d.length() > 0.001 else Vector2.ZERO)
	# Degenerate segments borrow a neighbour's direction.
	for pass_i in 2:
		for i in _dirs.size():
			if _dirs[i] == Vector2.ZERO:
				if i > 0 and _dirs[i - 1] != Vector2.ZERO:
					_dirs[i] = _dirs[i - 1]
				elif i < _dirs.size() - 1 and _dirs[i + 1] != Vector2.ZERO:
					_dirs[i] = _dirs[i + 1]
	for i in _dirs.size():
		if _dirs[i] == Vector2.ZERO:
			_dirs[i] = Vector2(1, 0)
	var half := width * 0.5
	var s := 0.0
	for i in n:
		var m: Vector2
		var scale := 1.0
		if i == 0:
			m = _side(_dirs[0])
		elif i == n - 1:
			m = _side(_dirs[i - 1])
		else:
			var a := _side(_dirs[i - 1])
			var c := _side(_dirs[i])
			m = (a + c)
			if m.length() < 0.001:
				m = a
			else:
				m = m.normalized()
				scale = 1.0 / maxf(m.dot(a), 1.0 / MITRE_MAX)
		var off := Vector3(m.x, 0.0, m.y) * half * scale
		_left.append(points[i] + off)
		_right.append(points[i] - off)
		if i > 0:
			s += Vector2(points[i].x - points[i - 1].x, points[i].z - points[i - 1].z).length()
		_cum.append(s)
	for i in n - 1:
		_quads.append(PackedVector2Array([
			Vector2(_left[i].x, _left[i].z), Vector2(_left[i + 1].x, _left[i + 1].z),
			Vector2(_right[i + 1].x, _right[i + 1].z), Vector2(_right[i].x, _right[i].z)]))


func _build_body(b: MeshBuilder) -> void:
	var n := points.size()
	var top := top_offset()
	var mat := surface_material()
	var low := INF
	for p: Vector3 in points:
		low = minf(low, p.y)
	low -= foundation
	var up := Vector3.UP * top
	var tl := PackedVector3Array()
	var tr := PackedVector3Array()
	var bl := PackedVector3Array()
	var br := PackedVector3Array()
	for i in n:
		tl.append(_left[i] + up)
		tr.append(_right[i] + up)
		bl.append(Vector3(_left[i].x, minf(_left[i].y, low) - SKIRT, _left[i].z))
		br.append(Vector3(_right[i].x, minf(_right[i].y, low) - SKIRT, _right[i].z))
	for i in n - 1:
		b.quad(tl[i], tl[i + 1], tr[i + 1], tr[i], mat, Vector3.UP)
	for i in n - 1:
		var sd := _side(_dirs[i])
		var out := Vector3(sd.x, 0.0, sd.y)
		b.quad(tl[i], tl[i + 1], bl[i + 1], bl[i], _side_mat(tl[i].y - bl[i].y, tl[i + 1].y - bl[i + 1].y), out)
		b.quad(tr[i], tr[i + 1], br[i + 1], br[i], _side_mat(tr[i].y - br[i].y, tr[i + 1].y - br[i + 1].y), -out)
	var d0 := _dirs[0]
	var d1 := _dirs[n - 2]
	b.quad(tl[0], tr[0], br[0], bl[0], _side_mat(tl[0].y - bl[0].y, 0.0), -Vector3(d0.x, 0.0, d0.y))
	b.quad(tl[n - 1], tr[n - 1], br[n - 1], bl[n - 1], _side_mat(tl[n - 1].y - bl[n - 1].y, 0.0), Vector3(d1.x, 0.0, d1.y))


func _side_mat(h0: float, h1: float) -> StringName:
	if kind == Kind.SIDEWALK or maxf(h0, h1) > WALL_MIN + SKIRT:
		return &"wall"
	return surface_material()


# ------------------------------------------------------------------ markings

## Point on the centreline at distance [param s]: {pos (local, street height), dir, seg}.
func _at(s: float) -> Dictionary:
	var n := points.size()
	for i in n - 1:
		if s <= _cum[i + 1] or i == n - 2:
			var seg_len := _cum[i + 1] - _cum[i]
			var t := clampf((s - _cum[i]) / seg_len, 0.0, 1.0) if seg_len > 0.0001 else 0.0
			return {"pos": points[i].lerp(points[i + 1], t), "dir": _dirs[i], "seg": i}
	return {"pos": points[0], "dir": _dirs[0], "seg": 0}


## Junctions with other roads, piece-local, from the last build: [{other,
## centre (Vector3, street height), s (along this centreline; past an end when
## this road stops at the other's edge), sin, ha, hb (half widths), da, db
## (directions), a_arms / b_arms ([before, after]: the road carries on that
## way past the other), other_sw (the other's auto sidewalk width or 0),
## corners {Vector2i(side of this road, side of the other): Vector3}, seg
## (this road's segment), radius (of the rounded sidewalk corners, 0 = square)}].
## A corner exists where both roads carry on into that quadrant.
func junctions() -> Array:
	return _junctions


## Centreline stretches [Vector2(s0, s1)] inside another road's carriageway.
func junction_intervals() -> Array[Vector2]:
	var out: Array[Vector2] = []
	var total := length()
	for j: Dictionary in _junctions:
		var w: float = float(j.hb) / float(j.sin)
		var iv := Vector2(maxf(0.0, float(j.s) - w), minf(total, float(j.s) + w))
		if iv.y - iv.x >= 0.5:
			out.append(iv)
	return out


func _other_roads(grow: float) -> Array[CBRoad]:
	var out: Array[CBRoad] = []
	if not is_inside_tree():
		return out
	var mine := world_aabb().grow(grow)
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		if node == self or not (node is CBRoad):
			continue
		var r := node as CBRoad
		if is_road_kind(r.kind) and r.points.size() >= 2 and r.world_aabb().grow(1.0).intersects(mine):
			out.append(r)
	return out


func _find_junctions() -> Array:
	var out: Array = []
	if not is_inside_tree() or points.size() < 2:
		return out
	_ensure_geo()
	var inv := global_transform.affine_inverse()
	var total := length()
	var n := points.size()
	var ha := width * 0.5
	for r in _other_roads(width + 1.0):
		var xf := inv * r.global_transform
		var rp := PackedVector3Array()
		for p: Vector3 in r.points:
			rp.append(xf * p)
		var rn := rp.size()
		var r_total := r.length()
		var hb := r.width * 0.5
		var r_cum := r._cum
		for i in n - 1:
			var a0 := Vector2(points[i].x, points[i].z)
			var a1 := Vector2(points[i + 1].x, points[i + 1].z)
			var la := a0.distance_to(a1)
			if la < 0.01:
				continue
			var da := (a1 - a0) / la
			for j in rn - 1:
				var b0 := Vector2(rp[j].x, rp[j].z)
				var b1 := Vector2(rp[j + 1].x, rp[j + 1].z)
				var lb := b0.distance_to(b1)
				if lb < 0.01:
					continue
				var db := (b1 - b0) / lb
				var sn := absf(da.cross(db))
				if sn < JUNCTION_SIN:
					continue
				var hit: Variant = Geometry2D.line_intersects_line(a0, da, b0, db)
				if hit == null:
					continue
				var x: Vector2 = hit
				var ta := (x - a0).dot(da)
				var tb := (x - b0).dot(db)
				# A road may stop at (or short of the middle of) the other one: a T.
				var ext_a := hb / sn + 0.5
				var ext_b := ha / sn + 0.5
				if ta < (-ext_a if i == 0 else -0.01) or ta > la + (ext_a if i == n - 2 else 0.01):
					continue
				if tb < (-ext_b if j == 0 else -0.01) or tb > lb + (ext_b if j == rn - 2 else 0.01):
					continue
				var ya := lerpf(points[i].y, points[i + 1].y, clampf(ta / la, 0.0, 1.0))
				var yb := lerpf(rp[j].y, rp[j + 1].y, clampf(tb / lb, 0.0, 1.0))
				if absf(ya - yb) > 1.0:
					continue
				var centre := Vector3(x.x, ya, x.y)
				var dup := false
				for o: Dictionary in out:
					if o.other == r and (o.centre as Vector3).distance_to(centre) < 1.0:
						dup = true
						break
				if dup:
					continue
				var s := _cum[i] + ta
				var sb := r_cum[j] + tb
				var wa := hb / sn
				var wb := ha / sn
				var a_arms := [s - wa > 0.3, total - s - wa > 0.3]
				var b_arms := [sb - wb > 0.3, r_total - sb - wb > 0.3]
				if not (a_arms[0] or a_arms[1]) or not (b_arms[0] or b_arms[1]):
					continue
				var na := _side(da)
				var nb := _side(db)
				var corners := {}
				for sa: int in [1, -1]:
					for so: int in [1, -1]:
						var b_has: bool = (b_arms[1] and signf(db.dot(na)) == sa) or (b_arms[0] and -signf(db.dot(na)) == sa)
						var a_has: bool = (a_arms[1] and signf(da.dot(nb)) == so) or (a_arms[0] and -signf(da.dot(nb)) == so)
						if not (a_has and b_has):
							continue
						var c: Variant = Geometry2D.line_intersects_line(x + na * sa * ha, da, x + nb * so * hb, db)
						if c != null:
							corners[Vector2i(sa, so)] = Vector3((c as Vector2).x, ya, (c as Vector2).y)
				out.append({"other": r, "centre": centre, "s": s, "sin": sn, "ha": ha, "hb": hb, "da": da, "db": db,
					"a_arms": a_arms, "b_arms": b_arms, "other_sw": r.sidewalk_width if r.sidewalks else 0.0, "corners": corners,
					"seg": i, "radius": junction_radius(self, r)})
	return out


# ------------------------------------------------------------------ auto sidewalks

## Raised sidewalk bands each side of the road, minus every carriageway
## (this one's and the other roads'), so they never lie over road surface and
## stop at the kerb of a crossing road. Built per segment, so each piece is
## one plane on ramps.
func _build_sidewalks(b: MeshBuilder) -> void:
	if not sidewalks or points.size() < 2:
		return
	var n := points.size()
	var ha := width * 0.5
	var ratio := (ha + sidewalk_width) / maxf(ha, 0.01)
	var top := 0.02 + kerb_height
	var low := INF
	for p: Vector3 in points:
		low = minf(low, p.y)
	low -= foundation
	var cutters: Array[PackedVector2Array] = []
	cutters.append_array(_quads)
	var inv := global_transform.affine_inverse() if is_inside_tree() else Transform3D.IDENTITY
	for r in _other_roads(sidewalk_width + 1.0):
		var xf := inv * r.global_transform
		r._ensure_geo()
		for q: PackedVector2Array in r._quads:
			var poly := PackedVector2Array()
			for v: Vector2 in q:
				var p := xf * Vector3(v.x, 0.0, v.y)
				poly.append(Vector2(p.x, p.z))
			cutters.append(poly)
	var boxes: Array[Rect2] = []
	for c in cutters:
		boxes.append(_poly_rect(c))
	_fillets = _road_fillets()
	for side: int in [1, -1]:
		var edge := _left if side > 0 else _right
		for i in n - 1:
			var e0 := Vector2(edge[i].x, edge[i].z)
			var e1 := Vector2(edge[i + 1].x, edge[i + 1].z)
			var o0v := points[i] + (edge[i] - points[i]) * ratio
			var o1v := points[i + 1] + (edge[i + 1] - points[i + 1]) * ratio
			var o0 := Vector2(o0v.x, o0v.z)
			var o1 := Vector2(o1v.x, o1v.z)
			var pieces: Array[PackedVector2Array] = [PackedVector2Array([e0, e1, o1, o0])]
			var band_box := _poly_rect(pieces[0]).grow(0.01)
			for k in cutters.size():
				if not boxes[k].intersects(band_box):
					continue
				pieces = _clip_all(pieces, cutters[k])
			pieces = _round_corners(b, pieces, i)
			var seams: Array = []
			if i > 0:
				seams.append([e0, o0])
			if i < n - 2:
				seams.append([e1, o1])
			var ends: Array = []
			if i == 0:
				ends.append([e0, o0])
			if i == n - 2:
				ends.append([e1, o1])
			for poly in pieces:
				if absf(_area(poly)) < 0.01:
					continue
				_walk_polys.append(poly)
				_emit_walk(b, poly, i, top, low, seams, _band_runs.bind(i, [o0, o1], ends))


## Kerb runs of an auto sidewalk's edge: the back edge has a kerb only where
## a road runs behind it, the road's end only where no other sidewalk carries
## on from it, every other edge (the road side, a cut at a crossing road, a
## rounded corner) is kerb.
func _band_runs(p: Vector2, q: Vector2, nrm: Vector2, seg: int, back: Array, ends: Array) -> Array:
	if _on_line(p, q, back[0], back[1]):
		return _sampled_runs(p, q, nrm, seg, RULE_ROAD)
	for line: Array in ends:
		if _on_line(p, q, line[0], line[1]):
			return _sampled_runs(p, q, nrm, seg, RULE_OPEN)
	# Only a SIDEWALK piece laid over the band can take a kerb stone away.
	return _sampled_runs(p, q, nrm, seg, RULE_KERB) if _near_strips else [[0.0, 1.0, true]]


## Kerb runs of an edge by what lies beside it: [[t0, t1, kerb]] along p..q,
## sampled every 1.5 m, 0.3 m outside the edge. [constant RULE_ROAD]: kerb
## where a road (and no other sidewalk) is beside it; [constant RULE_OPEN]:
## kerb unless another sidewalk is; [constant RULE_KERB]: kerb. An auto
## sidewalk never has one where a SIDEWALK piece is laid over its kerb stone
## band ([method _overlaid]).
func _sampled_runs(p: Vector2, q: Vector2, nrm: Vector2, seg: int, rule: int) -> Array:
	var kerb_at := func(t: float) -> bool:
		var m := p.lerp(q, t)
		if rule != RULE_KERB:
			var w := _world_at(m + nrm * 0.3, seg)
			if _walk_at(w) != null or (rule == RULE_ROAD and _road_at(w) == null):
				return false
		return not _overlaid(_world_at(m - nrm * KERB_W * 0.5, seg))
	var steps := clampi(int(ceil(p.distance_to(q) / 1.5)), 1, 80)
	var last_t := 0.5 / steps
	var last: bool = kerb_at.call(last_t)
	var runs: Array = [[0.0, 1.0, last]]
	for s in range(1, steps):
		var t := (s + 0.5) / steps
		var now: bool = kerb_at.call(t)
		if now != last:
			# Where it changes, to a few centimetres.
			var lo := last_t
			var hi := t
			for k in 5:
				var mid := (lo + hi) * 0.5
				if kerb_at.call(mid) == last:
					lo = mid
				else:
					hi = mid
			runs[runs.size() - 1][1] = (lo + hi) * 0.5
			runs.append([(lo + hi) * 0.5, 1.0, now])
		last = now
		last_t = t
	return runs


## A SIDEWALK piece lies over this road's auto sidewalk at [param world]: its
## slabs (and its own kerb) show there, not the band's kerb stones.
func _overlaid(world: Vector3) -> bool:
	if not _near_strips or not is_road_kind(kind):
		return false
	for r in _near:
		if r.kind == Kind.SIDEWALK and r.covers(world, 0.5):
			return true
	return false


static func _on_line(p: Vector2, q: Vector2, a: Vector2, c: Vector2) -> bool:
	return Geometry2D.get_closest_point_to_segment(p, a, c).distance_to(p) < 0.005 \
			and Geometry2D.get_closest_point_to_segment(q, a, c).distance_to(q) < 0.005


## One sidewalk polygon (piece-local 2D, over segment [param seg]): the top
## (slabs, and a kerb stone band over them along the kerb runs) and its side
## faces.
## [param classify]: Callable(p, q, outward normal) -> [[t0, t1, kerb]] for an
## edge; edges on a seam (the joint with the next segment's polygon) get no face.
func _emit_walk(b: MeshBuilder, poly: PackedVector2Array, seg: int, top: float, low: float, seams: Array, classify: Callable) -> void:
	# [a, c, outward normal, kerb]
	var faces: Array = []
	for k in poly.size():
		var p := poly[k]
		var q := poly[(k + 1) % poly.size()]
		if p.distance_to(q) < 0.005:
			continue
		var on_seam := false
		for sm: Array in seams:
			if _on_line(p, q, sm[0], sm[1]):
				on_seam = true
				break
		if on_seam:
			continue
		var e := q - p
		var nrm := Vector2(e.y, -e.x).normalized()
		if Geometry2D.is_point_in_polygon((p + q) * 0.5 + nrm * 0.01, poly):
			nrm = -nrm
		for run: Array in classify.call(p, q, nrm):
			faces.append([p.lerp(q, run[0]), p.lerp(q, run[1]), nrm, run[2]])
	# Tops: slabs over the whole polygon (collision); the kerb stone bands lie
	# KERB_LIFT over them like road markings, so a stone never fights the
	# slabs of another piece laid at the same height.
	var slabs: Array = []
	_triangles(poly, slabs)
	var stones: Array = []
	for f: Array in faces:
		if not f[3]:
			continue
		var a: Vector2 = f[0]
		var c: Vector2 = f[1]
		var out: Vector2 = f[2]
		# From a little past the edge, so the clip never runs along it.
		var strip := PackedVector2Array([a + out * 0.02, c + out * 0.02, c - out * KERB_W, a - out * KERB_W])
		for part in Geometry2D.intersect_polygons(strip, poly):
			if absf(_area(part)) > 0.0005:
				_triangles(part, stones)
	for k in range(0, slabs.size(), 3):
		var v: Array[Vector3] = []
		for m in 3:
			var t: Vector2 = slabs[k + m]
			v.append(Vector3(t.x, _height_at(t, seg) + top, t.y))
		b.tri(v[0], v[1], v[2], &"walk", Vector3.UP)
	for k in range(0, stones.size(), 3):
		var v: Array[Vector3] = []
		for m in 3:
			var t: Vector2 = stones[k + m]
			v.append(Vector3(t.x, _height_at(t, seg) + top + KERB_LIFT, t.y))
		b.tri(v[0], v[1], v[2], &"kerb", Vector3.UP, false)
	for f: Array in faces:
		var p: Vector2 = f[0]
		var q: Vector2 = f[1]
		var n3 := Vector3((f[2] as Vector2).x, 0.0, (f[2] as Vector2).y)
		var hp := _height_at(p, seg)
		var hq := _height_at(q, seg)
		var bp := minf(hp, low) - SKIRT
		var bq := minf(hq, low) - SKIRT
		if not f[3]:
			b.quad(Vector3(p.x, hp + top, p.y), Vector3(q.x, hq + top, q.y), Vector3(q.x, bq, q.y), Vector3(p.x, bp, p.y), &"wall", n3)
			continue
		# The kerb face down to just under the street; a wall below it on a
		# raised piece.
		b.quad(Vector3(p.x, hp + top, p.y), Vector3(q.x, hq + top, q.y), Vector3(q.x, hq - SKIRT, q.y), Vector3(p.x, hp - SKIRT, p.y), &"kerb", n3)
		if hp - SKIRT - bp > 0.001 or hq - SKIRT - bq > 0.001:
			b.quad(Vector3(p.x, hp - SKIRT, p.y), Vector3(q.x, hq - SKIRT, q.y), Vector3(q.x, bq, q.y), Vector3(p.x, bp, p.y), &"wall", n3)


## Appends the triangles of [param poly] to [param out]; false when it has none.
static func _triangles(poly: PackedVector2Array, out: Array) -> bool:
	var idx := Geometry2D.triangulate_polygon(poly)
	if idx.is_empty():
		# Slivers and nearly straight corners: a fan covers a convex outline.
		var hull := Geometry2D.convex_hull(poly)
		if hull.size() < 4 or absf(absf(_area(hull)) - absf(_area(poly))) > 0.002:
			return false
		for k in range(1, hull.size() - 2):
			out.append_array([hull[0], hull[k], hull[k + 1]])
		return true
	for k in idx:
		out.append(poly[k])
	return true


## A clip that left a hole (outlines of both windings).
static func _mixed(res: Array[PackedVector2Array]) -> bool:
	var cw := 0
	for r in res:
		if Geometry2D.is_polygon_clockwise(r):
			cw += 1
	return cw != 0 and cw != res.size()


# ------------------------------------------------------------------ rounded corners

## Rounded sidewalk corners of the last build, piece-local: [{c (Vector2: the
## square corner), o (arc centre), r, arc (PackedVector2Array, CORNER_SEGMENTS
## + 1 points from one kerb line to the other), depth (corner to arc), fill
## (material laid in the cut-away), lift (its height over the points), area
## (m2 cut away and laid again)}].
func corner_fillets() -> Array:
	return _fillets


## Radius of the rounded sidewalk corners at the junction of [param a] and
## [param b] (the same from either road): the smaller of the roads that have
## sidewalks, 0 when neither has.
static func junction_radius(a: CBRoad, b: CBRoad) -> float:
	var r := INF
	for road: CBRoad in [a, b]:
		if road.sidewalks:
			r = minf(r, minf(road.corner_radius, road.sidewalk_width * CORNER_WIDTH_SHARE))
	return 0.0 if r == INF else r


## The two kerb lines leaving junction corner [param k] of [param j] into its
## block: [along this road, along the other].
static func _corner_rays(j: Dictionary, k: Vector2i) -> Array[Vector2]:
	var da: Vector2 = j.da
	var db: Vector2 = j.db
	return [da * signf(da.dot(_side(db))) * float(k.y), db * signf(db.dot(_side(da))) * float(k.x)]


## How far the rounded kerb of junction corner [param k] stands back from the
## square corner.
func _fillet_depth(k: Vector2i, j: Dictionary) -> float:
	var r: float = j.get("radius", 0.0)
	if r < 0.05:
		return 0.0
	var rays := _corner_rays(j, k)
	var half := absf(rays[0].angle_to(rays[1])) * 0.5
	if half < 0.25 or half > PI * 0.5 - 0.25:
		return 0.0
	return r / sin(half) - r


## The arc that rounds the corner at [param c] between the edges leaving it
## along [param u] and [param v] (unit; the sidewalk lies between them), or {}.
## `poly` is the part cut away, `cut` the same grown past both edges (for
## clipping without an edge running along another).
static func _fillet(c: Vector2, u: Vector2, v: Vector2, r: float) -> Dictionary:
	var cosang := clampf(u.dot(v), -1.0, 1.0)
	var half := acos(cosang) * 0.5
	if r < 0.05 or half < 0.25 or half > PI * 0.5 - 0.25:
		return {}
	var t := r / tan(half)
	var o := c + (u + v).normalized() * (r / sin(half))
	var a0 := c + u * t - o
	var sweep := a0.angle_to(c + v * t - o)
	var arc := PackedVector2Array()
	for k in CORNER_SEGMENTS + 1:
		arc.append(o + a0.rotated(sweep * float(k) / CORNER_SEGMENTS))
	var poly := PackedVector2Array([c])
	poly.append_array(arc)
	var nu := (u * cosang - v).normalized()
	var nv := (v * cosang - u).normalized()
	const GROW := 0.05
	var cut := PackedVector2Array([arc[0] + nu * GROW, c + (nu + nv) * GROW, arc[arc.size() - 1] + nv * GROW])
	for k in range(arc.size() - 1, -1, -1):
		cut.append(arc[k])
	return {"c": c, "o": o, "r": r, "arc": arc, "poly": poly, "cut": cut, "rect": _poly_rect(cut),
		"depth": r / sin(half) - r, "area": 0.0}


## Rounded corners of a road's auto sidewalks: every junction corner, and the
## inside of the road's own bends. The cut-away is laid in the road's surface.
func _road_fillets() -> Array:
	var out: Array = []
	var fill := surface_material()
	var lift := top_offset()
	for j: Dictionary in _junctions:
		var r: float = j.radius
		if r < 0.05:
			continue
		var corners: Dictionary = j.corners
		for k: Vector2i in corners:
			var c: Vector3 = corners[k]
			var rays := _corner_rays(j, k)
			var f := _fillet(Vector2(c.x, c.z), rays[0], rays[1], r)
			if not f.is_empty():
				f["fill"] = fill
				f["lift"] = lift
				out.append(f)
	var cap := minf(corner_radius, sidewalk_width * CORNER_WIDTH_SHARE)
	for i in range(1, points.size() - 1):
		var turn := _dirs[i - 1].cross(_dirs[i])
		if absf(turn) < JUNCTION_SIN or _dirs[i - 1].dot(_dirs[i]) < -0.5:
			continue
		var e := _left[i] if turn > 0.0 else _right[i]
		var u := -_dirs[i - 1]
		var v := _dirs[i]
		var tan_half := tan(absf(u.angle_to(v)) * 0.5)
		var room := (minf(_cum[i] - _cum[i - 1], _cum[i + 1] - _cum[i]) - width * 0.5 / tan_half) * 0.9
		var f := _fillet(Vector2(e.x, e.z), u, v, minf(cap, room * tan_half))
		if not f.is_empty():
			f["fill"] = fill
			f["lift"] = lift
			out.append(f)
	return out


## [param pieces] (sidewalk polygons over segment [param seg]) with the rounded
## corners cut back; what each cut takes away is laid again as street surface.
func _round_corners(b: MeshBuilder, pieces: Array[PackedVector2Array], seg: int) -> Array[PackedVector2Array]:
	for f: Dictionary in _fillets:
		var box: Rect2 = f.rect
		var next: Array[PackedVector2Array] = []
		for p in pieces:
			if not box.intersects(_poly_rect(p)):
				next.append(p)
				continue
			var gone := Geometry2D.intersect_polygons(p, f.poly)
			var area := 0.0
			for g in gone:
				area += absf(_area(g))
			if area < 0.002:
				next.append(p)
				continue
			var res := Geometry2D.clip_polygons(p, f.cut)
			if _mixed(res):
				next.append(p)
				continue
			var tris: Array = []
			var laid := true
			for g in gone:
				if absf(_area(g)) > 0.0005 and not _triangles(g, tris):
					laid = false
			if not laid:
				# Never a hole: the corner stays square.
				next.append(p)
				continue
			for k in range(0, tris.size(), 3):
				var v: Array[Vector3] = []
				for m in 3:
					var t: Vector2 = tris[k + m]
					v.append(Vector3(t.x, _height_at(t, seg) + float(f.lift), t.y))
				b.tri(v[0], v[1], v[2], f.fill, Vector3.UP)
			f["area"] = float(f.area) + area
			next.append_array(res)
		pieces = next
	return pieces


# ------------------------------------------------------------------ sidewalk pieces

## A SIDEWALK piece: per segment one polygon, corners rounded, a kerb along
## the edges a road runs beside.
func _build_sidewalk_piece(b: MeshBuilder) -> void:
	var n := points.size()
	var top := top_offset()
	var low := INF
	for p: Vector3 in points:
		low = minf(low, p.y)
	low -= foundation
	_fillets = _piece_fillets()
	for i in n - 1:
		var pieces: Array[PackedVector2Array] = [_quads[i]]
		if absf(_area(_quads[i])) < 0.01 or Geometry2D.triangulate_polygon(_quads[i]).is_empty():
			# A folded section (a mitre past a very short segment): plain faces.
			var up := Vector3.UP * top
			b.quad(_left[i] + up, _left[i + 1] + up, _right[i + 1] + up, _right[i] + up, &"walk", Vector3.UP)
			continue
		pieces = _round_corners(b, pieces, i)
		var seams: Array = []
		if i > 0:
			seams.append([Vector2(_left[i].x, _left[i].z), Vector2(_right[i].x, _right[i].z)])
		if i < n - 2:
			seams.append([Vector2(_left[i + 1].x, _left[i + 1].z), Vector2(_right[i + 1].x, _right[i + 1].z)])
		for poly in pieces:
			if absf(_area(poly)) < 0.01:
				continue
			_emit_walk(b, poly, i, top, low, seams, _sampled_runs.bind(i, RULE_ROAD))


## Rounded corners of a SIDEWALK piece: the outside of each of its own bends,
## and an end corner where another SIDEWALK piece turns away from this one's
## end (an L of two pieces, butted or overlapped). Only corners no other
## sidewalk lies against.
func _piece_fillets() -> Array:
	var out: Array = []
	var n := points.size()
	if corner_radius < 0.05 or n < 2:
		return out
	var cap := minf(corner_radius, width * CORNER_WIDTH_SHARE)
	for i in range(1, n - 1):
		var turn := _dirs[i - 1].cross(_dirs[i])
		if absf(turn) < JUNCTION_SIN or _dirs[i - 1].dot(_dirs[i]) < -0.5:
			continue
		var e := _right[i] if turn > 0.0 else _left[i]
		var c := Vector2(e.x, e.z)
		var u := -_dirs[i - 1]
		var v := _dirs[i]
		if _walk_at(_world_at(c - (u + v).normalized() * 0.15, i)) != null:
			continue
		var room := minf(_cum[i] - _cum[i - 1], _cum[i + 1] - _cum[i]) * 0.9
		var f := _fillet(c, u, v, minf(cap, room * tan(absf(u.angle_to(v)) * 0.5)))
		if not f.is_empty():
			_set_under(f, i)
			out.append(f)
	for end in 2:
		var idx := 0 if end == 0 else n - 1
		var seg := 0 if end == 0 else n - 2
		var u := _dirs[seg] if end == 0 else -_dirs[seg]
		var along := global_basis * Vector3(u.x, 0.0, u.y)
		var along2 := Vector2(along.x, along.z).normalized()
		for side: int in [1, -1]:
			var e := _left[idx] if side > 0 else _right[idx]
			var e2 := _right[idx] if side > 0 else _left[idx]
			var c := Vector2(e.x, e.z)
			var c2 := Vector2(e2.x, e2.z)
			var v := (c2 - c).normalized()
			# The other piece leaves past the far corner of this end.
			var probe := _world_at(c2 + v * 0.3 + u * 0.3, seg)
			var partner: CBRoad = null
			for r in _near:
				if r.kind == Kind.SIDEWALK and r.covers(probe, 1.0) and absf(r.cover_dir(probe, 1.0).cross(along2)) >= JUNCTION_SIN:
					partner = r
					break
			if partner == null:
				continue
			if _walk_at(_world_at(c - u * 0.15 + v * 0.3, seg)) != null or _walk_at(_world_at(c + u * 0.3 - v * 0.15, seg)) != null \
					or _walk_at(_world_at(c - (u + v) * 0.15, seg)) != null:
				continue
			var rad := minf(minf(cap, partner.corner_radius), partner.width * CORNER_WIDTH_SHARE)
			var f := _fillet(c, u, v, minf(rad, (_cum[seg + 1] - _cum[seg]) * 0.9))
			if not f.is_empty():
				_set_under(f, seg)
				out.append(f)
	return out


## What a SIDEWALK piece's rounded corner uncovers: the road, dark road or walk
## area under it at its height, plain concrete just over the street otherwise.
func _set_under(f: Dictionary, seg: int) -> void:
	f["fill"] = &"wall"
	f["lift"] = 0.02
	var c: Vector2 = f.c
	var o: Vector2 = f.o
	var w := _world_at(c + (c - o).normalized() * 0.2, seg)
	var under := _road_at(w)
	if under == null:
		for r in _near:
			if r.kind == Kind.WALK_AREA and r.covers(w, 0.6):
				under = r
				break
	if under == null:
		return
	var y := under.surface_y(w, 0.6)
	if is_nan(y):
		return
	f["fill"] = under.surface_material()
	f["lift"] = minf(to_local(Vector3(w.x, y, w.z)).y - _height_at(c, seg), top_offset() - 0.02)


# ------------------------------------------------------------------ neighbours

## Every other piece close enough to matter to this one's kerbs and corners.
func _near_pieces() -> Array[CBRoad]:
	var out: Array[CBRoad] = []
	if not is_inside_tree() or points.size() < 2:
		return out
	var mine := world_aabb().grow(_reach() + 1.0)
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		if node == self or not (node is CBRoad):
			continue
		var r := node as CBRoad
		if r.points.size() >= 2 and r.world_aabb().grow(r._reach() + 1.0).intersects(mine):
			out.append(r)
	return out


## World point over the piece-local 2D point [param p], at segment [param seg]'s street height.
func _world_at(p: Vector2, seg: int) -> Vector3:
	var l := Vector3(p.x, _height_at(p, seg), p.y)
	return global_transform * l if is_inside_tree() else l


## The other road whose carriageway lies under [param world] (a regular road
## before a dark one), or null.
func _road_at(world: Vector3) -> CBRoad:
	var found: CBRoad = null
	for r in _near:
		if is_road_kind(r.kind) and r.covers(world, 0.6):
			if r.kind == Kind.ROAD:
				return r
			found = r
	return found


## The other piece whose sidewalk (a SIDEWALK piece, or a road's auto
## sidewalk band) lies under [param world], or null.
func _walk_at(world: Vector3) -> CBRoad:
	for r in _near:
		if (r.kind == Kind.SIDEWALK and r.covers(world, 1.0)) or r.in_band(world):
			return r
	return null


## True when [param world] lies over one of this road's auto sidewalk bands
## (as laid along the road; cuts by crossing roads are not looked at).
func in_band(world: Vector3, tol_y := 1.0) -> bool:
	if not sidewalks or not is_road_kind(kind) or points.size() < 2 or not is_inside_tree():
		return false
	_ensure_geo()
	var p := to_local(world)
	var p2 := Vector2(p.x, p.z)
	for q in _quads:
		if Geometry2D.is_point_in_polygon(p2, q):
			return false
	var ratio := (width * 0.5 + sidewalk_width) / maxf(width * 0.5, 0.01)
	for i in points.size() - 1:
		var wide := PackedVector2Array()
		for pair: Array in [[_left, i], [_left, i + 1], [_right, i + 1], [_right, i]]:
			var k: int = pair[1]
			var o := points[k] + ((pair[0] as PackedVector3Array)[k] - points[k]) * ratio
			wide.append(Vector2(o.x, o.z))
		if Geometry2D.is_point_in_polygon(p2, wide) and absf(p.y - _height_at(p2, i)) <= tol_y:
			return true
	return false


## World height of this piece's surface over [param world], NAN off the piece.
func surface_y(world: Vector3, tol_y := 1.0) -> float:
	var i := _cover_seg(world, tol_y)
	if i < 0:
		return NAN
	var p := to_local(world)
	return to_global(Vector3(p.x, _height_at(Vector2(p.x, p.z), i) + top_offset(), p.z)).y


## Street height over the centreline segment [param seg] at [param p] (local 2D).
func _height_at(p: Vector2, seg: int) -> float:
	var a := Vector2(points[seg].x, points[seg].z)
	var c := Vector2(points[seg + 1].x, points[seg + 1].z)
	var t := 0.0
	if a.distance_squared_to(c) > 1e-6:
		t = clampf((p - a).dot(c - a) / a.distance_squared_to(c), 0.0, 1.0)
	return lerpf(points[seg].y, points[seg + 1].y, t)


## [param pieces] minus [param cutter]. A cut that would leave a hole (the
## cutter wholly inside a piece) is skipped: the piece stays as it was.
static func _clip_all(pieces: Array[PackedVector2Array], cutter: PackedVector2Array) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	for p in pieces:
		var res := Geometry2D.clip_polygons(p, cutter)
		var cw := 0
		for r: PackedVector2Array in res:
			if Geometry2D.is_polygon_clockwise(r):
				cw += 1
		if cw != 0 and cw != res.size():
			out.append(p)
			continue
		for r: PackedVector2Array in res:
			out.append(r)
	return out


static func _poly_rect(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p: Vector2 in poly:
		r = r.expand(p)
	return r


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		a += poly[i].cross(poly[(i + 1) % poly.size()])
	return a * 0.5


func _in_walk(p: Vector2) -> bool:
	for poly in _walk_polys:
		if Geometry2D.is_point_in_polygon(p, poly):
			return true
	return false


func _near_corner(p: Vector3, reach: float) -> bool:
	for j: Dictionary in _junctions:
		for c: Vector3 in (j.corners as Dictionary).values():
			if Vector2(c.x - p.x, c.z - p.z).length() < reach:
				return true
	return false


## Street lights on the auto sidewalks: along the kerb, [member lamp_inset]
## in, skipping cut-back ends and junction corners.
func _road_lamp_transforms() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	if not lamps or points.size() < 2:
		return out
	_ensure_geo()
	var sides: Array[int] = []
	match lamp_side:
		LampSide.LEFT:
			sides = [1]
		LampSide.RIGHT:
			sides = [-1]
		_:
			sides = [1, -1]
	var top := 0.02 + kerb_height
	var inset := minf(lamp_inset, sidewalk_width * 0.5)
	for side in sides:
		var edge := _left if side > 0 else _right
		var line := PackedVector3Array()
		for i in edge.size():
			var out_dir := Vector3(edge[i].x - points[i].x, 0.0, edge[i].z - points[i].z).normalized()
			line.append(edge[i] + out_dir * inset + Vector3.UP * top)
		var total := 0.0
		for i in line.size() - 1:
			total += Vector2(line[i + 1].x - line[i].x, line[i + 1].z - line[i].z).length()
		if total < 0.5:
			continue
		var count := maxi(1, int(round(total / lamp_spacing)))
		for k in count:
			var s := (k + 0.5) * total / count
			var acc := 0.0
			for i in line.size() - 1:
				var seg := Vector2(line[i + 1].x - line[i].x, line[i + 1].z - line[i].z).length()
				if acc + seg >= s or i == line.size() - 2:
					var t := clampf((s - acc) / maxf(seg, 0.0001), 0.0, 1.0)
					var p := line[i].lerp(line[i + 1], t)
					var d := _dirs[i]
					var p2 := Vector2(p.x, p.z)
					if _in_walk(p2) and _in_walk(p2 + d * 1.0) and _in_walk(p2 - d * 1.0) and not _near_corner(p, LAMP_CORNER_CLEAR):
						var sd := _side(d) * float(side)
						# The arm (street_lamp.tscn -X) reaches back over the road.
						var x := Vector3(sd.x, 0.0, sd.y)
						out.append(Transform3D(Basis(x, Vector3.UP, x.cross(Vector3.UP)), p))
					break
				acc += seg
	return out


# ------------------------------------------------------------------ traffic lights

## TrafficLight.tscn transforms (piece-local) for the junctions this road owns:
## a junction belongs to the road with the lower path among those with
## [member traffic_lights] on. Two opposite corners of a crossing, every corner
## of a T or a bend; the arm reaches diagonally over the junction.
func traffic_light_transforms() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	if not traffic_lights or not is_road_kind(kind) or not is_inside_tree():
		return out
	var key := String(get_path())
	var arm_heading := atan2(-TRAFFIC_LIGHT_ARM.z, TRAFFIC_LIGHT_ARM.x)
	for j: Dictionary in _junctions:
		var other := j.other as CBRoad
		if other == null or not is_instance_valid(other):
			continue
		if other.traffic_lights and String(other.get_path()) < key:
			continue
		var corners: Dictionary = j.corners
		var pick: Array = corners.keys()
		if corners.size() == 4:
			pick = [Vector2i(1, 1), Vector2i(-1, -1)]
		var x: Vector3 = j.centre
		var lift := 0.0
		if sidewalks or other.sidewalks:
			lift = 0.02 + (kerb_height if sidewalks else other.kerb_height)
		for k: Vector2i in pick:
			var c: Vector3 = corners[k]
			var out_dir := Vector3(c.x - x.x, 0.0, c.z - x.z).normalized()
			# Behind the rounded kerb, never on the road fill.
			var pole := c + out_dir * maxf(TRAFFIC_LIGHT_OUT, _fillet_depth(k, j) + TRAFFIC_LIGHT_BACK)
			pole.y = x.y + lift
			var g := -out_dir
			var basis := Basis(Vector3.UP, atan2(-g.z, g.x) - arm_heading)
			out.append(Transform3D(basis, pole - basis * TRAFFIC_LIGHT_PIVOT))
	return out


## Traffic light transforms as built (openings left out), piece-local.
func placed_traffic_light_transforms() -> Array[Transform3D]:
	var xforms: Array[Transform3D] = []
	for xf: Transform3D in traffic_light_transforms():
		if not in_hole(xf * TRAFFIC_LIGHT_PIVOT):
			xforms.append(xf)
	return xforms


func _build_traffic_lights(from_bake: Variant = null) -> int:
	var xforms: Array[Transform3D] = []
	if from_bake != null:
		xforms.assign(from_bake)
	else:
		xforms = placed_traffic_light_transforms()
	if _tl_root == null:
		_tl_root = get_node_or_null(^"TrafficLights") as Node3D
	if xforms.is_empty():
		if _tl_root != null:
			_tl_root.queue_free()
			_tl_root = null
		return 0
	if _tl_root == null:
		_tl_root = Node3D.new()
		_tl_root.name = "TrafficLights"
		add_child(_tl_root, false, Node.INTERNAL_MODE_BACK)
	var scene: PackedScene = load(TRAFFIC_LIGHT_SCENE)
	var have := _tl_root.get_child_count()
	for i in xforms.size():
		var light: Node3D
		if i < have:
			light = _tl_root.get_child(i)
		else:
			light = scene.instantiate()
			light.name = "TrafficLight%d" % i
			_tl_root.add_child(light)
		light.transform = xforms[i]
	for i in range(have - 1, xforms.size() - 1, -1):
		var extra := _tl_root.get_child(i)
		_tl_root.remove_child(extra)
		extra.free()
	return xforms.size()


# ------------------------------------------------------------------ markings

func _build_markings(b: MeshBuilder) -> void:
	var total := length()
	var top := top_offset()
	var skips: Array[Vector2] = []
	var bars := int(floor((width - 0.6 + 0.5) / 1.0))
	var span := bars * 1.0 - 0.5
	for j: Dictionary in _junctions:
		var sn: float = j.sin
		var s: float = j.s
		var w: float = float(j.hb) / sn
		var sw: float = j.other_sw
		# Zebras line up with the crossing road's sidewalks when it has them.
		var gap := 0.3 if sw > 0.0 else CW_GAP
		var depth := maxf(2.0, sw / sn - 0.6) if sw > 0.0 else CW_DEPTH
		var pad := 0.5
		if crosswalks:
			pad = gap + depth + 0.5
			for dir: float in [-1.0, 1.0]:
				if not (j.a_arms as Array)[1 if dir > 0.0 else 0]:
					continue
				var lo := minf(s + dir * (w + gap), s + dir * (w + gap + depth))
				var hi := maxf(s + dir * (w + gap), s + dir * (w + gap + depth))
				lo = maxf(lo, 0.0)
				hi = minf(hi, total)
				if hi - lo < 1.0:
					continue
				for k in bars:
					_strip(b, lo, hi, -span * 0.5 + k * 1.0 + 0.25, 0.5, top + ZEBRA_LIFT, &"line_w")
		skips.append(Vector2(s - w - pad, s + w + pad))
	if not centre_line or width < CENTRE_MIN_WIDTH:
		return
	if width >= WIDE_WIDTH:
		for o: float in [-0.18, 0.18]:
			for r in _minus(Vector2(0.0, total), skips):
				_strip(b, r.x, r.y, o, LINE_W, top + LINE_LIFT, &"line_y")
		for o: float in [-width * 0.25, width * 0.25]:
			_dashes(b, total, o, top, skips, &"line_w")
	else:
		_dashes(b, total, 0.0, top, skips, &"line_y")


func _dashes(b: MeshBuilder, total: float, off: float, top: float, skips: Array[Vector2], mat: StringName) -> void:
	var s := GAP * 0.5
	while s < total - 0.5:
		for r in _minus(Vector2(s, minf(s + DASH, total - 0.5)), skips):
			_strip(b, r.x, r.y, off, LINE_W, top + LINE_LIFT, mat)
		s += DASH + GAP


## [param r] minus [param cuts] (each Vector2(a, b)), pieces under 5 cm dropped.
static func _minus(r: Vector2, cuts: Array[Vector2]) -> Array[Vector2]:
	var parts: Array[Vector2] = [r]
	for c in cuts:
		var next: Array[Vector2] = []
		for p in parts:
			if c.y <= p.x or c.x >= p.y:
				next.append(p)
				continue
			if c.x > p.x:
				next.append(Vector2(p.x, c.x))
			if c.y < p.y:
				next.append(Vector2(c.y, p.y))
		parts = next
	var out: Array[Vector2] = []
	for p in parts:
		if p.y - p.x > 0.05:
			out.append(p)
	return out


## A painted strip from s0 to s1 along the centreline, [param off] to the
## left, [param w] wide, [param lift] over the points (split at joints).
func _strip(b: MeshBuilder, s0: float, s1: float, off: float, w: float, lift: float, mat: StringName) -> void:
	var n := points.size()
	for i in n - 1:
		var a := maxf(s0, _cum[i])
		var c := minf(s1, _cum[i + 1])
		if c - a < 0.01:
			continue
		var seg_len := maxf(_cum[i + 1] - _cum[i], 0.0001)
		var pa := points[i].lerp(points[i + 1], (a - _cum[i]) / seg_len)
		var pc := points[i].lerp(points[i + 1], (c - _cum[i]) / seg_len)
		var sd := _side(_dirs[i])
		var n3 := Vector3(sd.x, 0.0, sd.y)
		var up := Vector3.UP * lift
		b.quad(pa + n3 * (off - w * 0.5) + up, pc + n3 * (off - w * 0.5) + up,
			pc + n3 * (off + w * 0.5) + up, pa + n3 * (off + w * 0.5) + up, mat, Vector3.UP, false)


# ------------------------------------------------------------------ lamps

## Lamp transforms (local) for the current settings; empty when off.
func lamp_transforms() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	if is_road_kind(kind) and sidewalks:
		return _road_lamp_transforms()
	if not lamps or kind != Kind.SIDEWALK or points.size() < 2:
		return out
	_ensure_geo()
	var sides: Array[int] = []
	match lamp_side:
		LampSide.LEFT:
			sides = [1]
		LampSide.RIGHT:
			sides = [-1]
		_:
			sides = [1, -1]
	var top := top_offset()
	for side in sides:
		var edge := _left if side > 0 else _right
		var line := PackedVector3Array()
		for i in edge.size():
			var to_c := Vector3(points[i].x - edge[i].x, 0.0, points[i].z - edge[i].z)
			var inset := minf(lamp_inset, to_c.length())
			line.append(edge[i] + to_c.normalized() * inset + Vector3.UP * top)
		var total := 0.0
		for i in line.size() - 1:
			total += Vector2(line[i + 1].x - line[i].x, line[i + 1].z - line[i].z).length()
		if total < 0.5:
			continue
		var count := maxi(1, int(round(total / lamp_spacing)))
		for k in count:
			var s := (k + 0.5) * total / count
			var acc := 0.0
			for i in line.size() - 1:
				var seg := Vector2(line[i + 1].x - line[i].x, line[i + 1].z - line[i].z).length()
				if acc + seg >= s or i == line.size() - 2:
					var t := clampf((s - acc) / maxf(seg, 0.0001), 0.0, 1.0)
					var p := line[i].lerp(line[i + 1], t)
					var sd := _side(_dirs[i]) * float(side)
					var outward := Vector3(sd.x, 0.0, sd.y)
					# street_lamp.tscn's arm reaches along its -X: point it out over the kerb.
					var x := -outward
					var basis := Basis(x, Vector3.UP, x.cross(Vector3.UP))
					out.append(Transform3D(basis, p))
					break
				acc += seg
	return out


## Street openings over this piece, piece-local, for [method MeshBuilder.cut_holes].
func surface_holes() -> Array:
	var out: Array = []
	if not is_inside_tree() or points.size() < 2:
		return out
	var box := world_aabb().grow(0.5)
	var inv := global_transform.affine_inverse()
	for src: Dictionary in hole_sources(get_tree()):
		var size: Vector2 = src.size
		var xf: Transform3D = src.xf
		var reach := Vector3(size.x, 0.0, size.y).length() * 0.5
		var p := xf.origin
		if p.x + reach < box.position.x or p.x - reach > box.end.x or p.z + reach < box.position.z \
				or p.z - reach > box.end.z or p.y < box.position.y - 1.5 or p.y > box.end.y + 1.5:
			continue
		out.append({"xf": inv * xf, "half": size * 0.5})
	return out


## Every rectangle roads leave out, world space: [{id, xf (centre, rectangle
## in its XZ plane), size}]: street openings (group `cb_surface_hole`, meta
## `hole_size`), every [CBStairs] flight and the stair scenes in
## [constant STAIR_SCENES] placed next to road pieces.
static func hole_sources(tree: SceneTree) -> Array:
	var out: Array = []
	if tree == null:
		return out
	for n: Node in tree.get_nodes_in_group(HOLE_GROUP):
		var hole := n as Node3D
		if hole == null or not hole.has_meta(&"hole_size") or not hole.is_visible_in_tree():
			continue
		out.append({"id": hole.get_instance_id(), "xf": hole.global_transform, "size": hole.get_meta(&"hole_size")})
	var parents := {}
	for n: Node in tree.get_nodes_in_group(GROUP):
		if n is CBStairs and not (n as CBStairs).preview and (n as CBStairs).is_visible_in_tree():
			var cs := n as CBStairs
			out.append({"id": cs.get_instance_id(), "xf": cs.global_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -cs.run * 0.5)),
				"size": cs.footprint_size()})
		var parent := n.get_parent()
		if parent != null and not parents.has(parent):
			parents[parent] = true
			for c: Node in parent.get_children():
				var st := c as Node3D
				if st == null or not STAIR_SCENES.has(st.scene_file_path) or not st.is_visible_in_tree():
					continue
				var bx := stair_box(st)
				if bx.size == Vector3.ZERO:
					continue
				var centre := Vector3(bx.get_center().x, bx.position.y, bx.get_center().z)
				out.append({"id": st.get_instance_id(), "xf": st.global_transform * Transform3D(Basis.IDENTITY, centre),
					"size": Vector2(bx.size.x, bx.size.z)})
	return out


## Mesh bounds of a placed stair scene, in its own space (cached per scene).
static func stair_box(st: Node3D) -> AABB:
	if _stair_boxes.has(st.scene_file_path):
		return _stair_boxes[st.scene_file_path]
	var box := AABB()
	var first := true
	var inv := st.global_transform.affine_inverse()
	for n: Node in st.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var b := (inv * mi.global_transform) * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	_stair_boxes[st.scene_file_path] = box
	return box


## Inside one of the last build's holes (piece-local point).
func in_hole(p: Vector3) -> bool:
	for hole: Dictionary in _holes:
		var l := (hole["xf"] as Transform3D).affine_inverse() * p
		var half: Vector2 = hole["half"]
		if absf(l.x) < half.x and absf(l.z) < half.y:
			return true
	return false


## Street light transforms as built (openings left out), piece-local.
func placed_lamp_transforms() -> Array[Transform3D]:
	var xforms: Array[Transform3D] = []
	for xf: Transform3D in lamp_transforms():
		if not in_hole(xf.origin):
			xforms.append(xf)
	return xforms


func _build_lamps(from_bake: Variant = null) -> int:
	var xforms: Array[Transform3D] = []
	if from_bake != null:
		xforms.assign(from_bake)
	else:
		xforms = placed_lamp_transforms()
	if xforms.is_empty():
		if _lamp_root == null:
			_lamp_root = get_node_or_null(^"Lamps") as Node3D
		if _lamp_root != null:
			_lamp_root.queue_free()
			_lamp_root = null
		return 0
	if _lamp_root == null:
		_lamp_root = get_node_or_null(^"Lamps") as Node3D
	if _lamp_root == null:
		_lamp_root = Node3D.new()
		_lamp_root.name = "Lamps"
		add_child(_lamp_root, false, Node.INTERNAL_MODE_BACK)
	var scene: PackedScene = load(LAMP_SCENE)
	var have := _lamp_root.get_child_count()
	for i in xforms.size():
		var lamp: Node3D
		if i < have:
			lamp = _lamp_root.get_child(i)
			lamp.transform = xforms[i]
		else:
			# Placed before it enters the tree: [Knockable] files a lamp
			# where it stands on entering.
			lamp = scene.instantiate()
			lamp.name = "Lamp%d" % i
			lamp.transform = xforms[i]
			_lamp_root.add_child(lamp)
	for i in range(have - 1, xforms.size() - 1, -1):
		var extra := _lamp_root.get_child(i)
		_lamp_root.remove_child(extra)
		extra.free()
	return xforms.size()
