class_name SectionalDoor
extends Node3D

## A sectional garage door: the [SwingDoor] slab (motion SECTIONAL) cut into
## horizontal panels that run as a hinged chain on a track. The track goes
## straight up the opening, bends round a rounded corner at the top and runs
## back under the ceiling into the room ([method track_point]). Every hinge
## sits on the track and each panel is the chord between two hinges, so the
## chain turns the corner like a real door.
##
## Everything here is in the slab mesh's own space ("door units"): X across
## the slab (the inside is [member in_sign]), Y up from the slab's foot, Z
## along the opening. The 2D track is (u, y): u metres into the room.
##
## Shut, the panels hide and the untouched slab draws (one draw call, the old
## look). Moving, the panels draw. Parked open, one mesh baked from the open
## chain draws. Colliders: one box per panel, moved with it; [SwingDoor]
## turns them on only at rest. Nothing ticks here: [SwingDoor] calls
## [method pose] from its own motion tick, which sleeps when the door stops.

const TRACK_MATERIAL := preload("res://resources/world/garage_door_track.tres")
## Travel (door units) over which the corner grows from the shut shape (its
## rounding all above the opening, so the shut slab stands flat) to the full
## [member radius]. Short garages have almost no room above the door.
const CORNER_GROW := 0.6
## The open chain's bottom hinge stops this far past the corner, so the bottom
## panel lies flat above the opening.
const OPEN_LIP := 0.05
## Clearance kept under the ceiling and before the back wall (door units).
const ROOF_GAP := 0.012
const BACK_GAP := 0.3
## The track runs a little past the open chain's last hinge.
const END_SPARE := 0.12
## Rail cross-section (door units) and how many steps draw its bend.
const RAIL_DEPTH := 0.07
const RAIL_WIDTH := 0.07
const ARC_STEPS := 8
## Metres from the camera past which the rails stop drawing.
const RAIL_RANGE := 45.0
const HINGE_STEPS := 18

## Section meshes shared by every door cut from the same slab the same way:
## "<mesh id>|<cuts>" -> Array[ArrayMesh].
static var _cache: Dictionary = {}

var slab: MeshInstance3D
## Hinge heights up the shut slab from its foot: 0, ..., slab height.
var cuts := PackedFloat32Array()
## +1 when the slab's +X face looks into the room, -1 when -X does.
var in_sign := 1.0
## Full corner radius, height of the overhead leg (from the slab's foot),
## the corner radius while shut, and where the overhead leg ends (u).
var radius := 0.45
var top_y := 0.0
var closed_radius := 0.0
var track_end := 0.0
## Track distance of the bottom hinge when open.
var open_travel := 0.0
## Room depth and headroom over the opening, measured from the building's
## hollow (door units); INF when this door is in no [BuildingInterior].
var depth := INF
var headroom := INF
var thickness := 0.0
var slab_height := 0.0

var _foot := Vector3.ZERO
var _sections: Array[ArrayMesh] = []
var _chain: Node3D
var _panels: Array[MeshInstance3D] = []
var _shapes: Array[CollisionShape3D] = []
var _open_mesh: MeshInstance3D
var _rails: MeshInstance3D
## Sections space -> panel body space.
var _to_body := Transform3D.IDENTITY
var _box_z := 0.0
var _box_w := 0.0


## Builds the chain beside [param mesh] (the slab under [param body]) and
## replaces the body's slab collider with one box per panel.
## [param cut_fracs]: hinge heights as fractions of the slab (empty = even
## panels about [param section_height] tall). [param corner_radius] and
## [param length] are in door units (length 0 = halfway to the back wall, at
## least enough to take the whole door).
static func attach(door: Node3D, body: CollisionObject3D, mesh: MeshInstance3D,
		cut_fracs: PackedFloat32Array, section_height: float, corner_radius: float,
		length: float, rails: bool) -> SectionalDoor:
	if mesh == null or mesh.mesh == null or body == null:
		return null
	var sd := SectionalDoor.new()
	sd.name = "Sections"
	sd.slab = mesh
	mesh.get_parent().add_child(sd)
	sd.transform = mesh.transform
	sd._build(door, body, cut_fracs, section_height, corner_radius, length, rails)
	return sd


func _build(door: Node3D, body: CollisionObject3D, cut_fracs: PackedFloat32Array,
		section_height: float, corner_radius: float, length: float, rails: bool) -> void:
	var box := slab.mesh.get_aabb()
	if box.size.z < box.size.x:
		push_warning("SectionalDoor: %s is thinner along Z than X" % door.get_path())
	thickness = box.size.x
	slab_height = box.size.y
	_foot = Vector3(box.get_center().x, box.position.y, 0.0)
	_box_z = box.get_center().z
	_box_w = box.size.z
	cuts = _cut_heights(slab_height, cut_fracs, section_height)
	_sections = _section_meshes(slab.mesh, cuts, _foot)
	_chain = Node3D.new()
	_chain.name = "Chain"
	_chain.visible = false
	add_child(_chain)
	for i in _sections.size():
		var panel := MeshInstance3D.new()
		panel.name = "Panel%d" % i
		panel.mesh = _sections[i]
		_dress(panel)
		_chain.add_child(panel)
		_panels.append(panel)
	_to_body = body.global_transform.affine_inverse() * global_transform
	for child: Node in body.get_children():
		if child is CollisionShape3D:
			body.remove_child(child)
			child.queue_free()
	for i in _sections.size():
		var shape := CollisionShape3D.new()
		shape.name = "Section%d" % i
		var cube := BoxShape3D.new()
		cube.size = Vector3(thickness, cuts[i + 1] - cuts[i], _box_w)
		shape.shape = cube
		body.add_child(shape)
		_shapes.append(shape)
	radius = maxf(corner_radius, 0.01)
	_measure(door)
	_fit_track(length)
	if rails:
		_rails = MeshInstance3D.new()
		_rails.name = "Track"
		_rails.mesh = _rail_mesh()
		_rails.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# Inside detail: nobody reads the rails from down the street.
		var far := slab.visibility_range_end
		_rails.visibility_range_end = RAIL_RANGE if far <= 0.0 else minf(far, RAIL_RANGE)
		_rails.visibility_range_end_margin = 2.0
		add_child(_rails)


func _dress(mi: MeshInstance3D) -> void:
	mi.material_override = slab.material_override
	if mi.mesh != null:
		for s in mini(mi.mesh.get_surface_count(), slab.get_surface_override_material_count()):
			var mat := slab.get_surface_override_material(s)
			if mat != null:
				mi.set_surface_override_material(s, mat)
	mi.cast_shadow = slab.cast_shadow
	mi.layers = slab.layers
	mi.visibility_range_end = slab.visibility_range_end
	mi.visibility_range_end_margin = slab.visibility_range_end_margin
	mi.visibility_range_fade_mode = slab.visibility_range_fade_mode


# --------------------------------------------------------------------------
# Track
# --------------------------------------------------------------------------

## The room behind the door from its [BuildingInterior] hollow: which face
## looks in, how deep the room runs from the door plane, how much ceiling
## there is over the opening. No building: +X is in, sizes unknown.
func _measure(door: Node3D) -> void:
	var building := _building_of(door)
	if building == null:
		return
	var xf := global_transform
	var unit := xf.basis.x.length()
	if unit < 0.0001:
		return
	var mid := xf * Vector3(_foot.x, _foot.y + slab_height * 0.5, _box_z)
	var top := xf * Vector3(_foot.x, _foot.y + slab_height, _box_z)
	var across := xf.basis.x.normalized()
	var plus := building.holds_point(mid + across * 0.8)
	var minus := building.holds_point(mid - across * 0.8)
	if plus == minus:
		return
	in_sign = 1.0 if plus else -1.0
	var inward := across * in_sign
	# The far side of the hollow along the way in, at the top of the opening.
	var o := building.to_local(top - Vector3.UP * 0.05)
	var d := building.global_basis.inverse() * inward
	var reach := INF
	for axis: int in [0, 2]:
		if absf(d[axis]) < 0.0001:
			continue
		var wall: float = building.interior_max[axis] if d[axis] > 0.0 else building.interior_min[axis]
		reach = minf(reach, (wall - o[axis]) / d[axis])
	if reach < INF:
		depth = maxf(reach, 0.0) / unit
	var at := building.to_local(top)
	var ceiling := building.to_global(Vector3(at.x, building.interior_max.y, at.z))
	headroom = (ceiling.y - top.y) / unit


static func _building_of(node: Node) -> BuildingInterior:
	var at := node
	while at != null:
		if at is BuildingInterior:
			return at as BuildingInterior
		at = at.get_parent()
	return null


## The overhead leg sits as high as the ceiling lets, at most [member radius]
## over the opening; it runs halfway to the back wall, or further when the door
## needs it, never closer than [constant BACK_GAP] to the wall.
func _fit_track(length: float) -> void:
	radius = minf(radius, slab_height * 0.4)
	var lift := radius
	if headroom < INF:
		lift = clampf(headroom - thickness * 0.5 - ROOF_GAP, 0.0, radius)
	top_y = slab_height + lift
	closed_radius = maxf(lift, 0.002)
	open_travel = _corner_end(radius) + OPEN_LIP
	var need := radius + OPEN_LIP + slab_height + END_SPARE
	track_end = length if length > 0.0 else need
	if length <= 0.0 and depth < INF:
		track_end = maxf(need, depth * 0.5)
	if depth < INF:
		track_end = minf(track_end, depth - BACK_GAP)
	if track_end < need:
		# A room too short for the whole door: it opens as far as the track goes.
		open_travel = maxf(open_travel - (need - track_end), 0.0)


## Track distance where the corner ends and the overhead leg begins.
func _corner_end(r: float) -> float:
	return (top_y - r) + PI * 0.5 * r


## The track at distance [param s] from the floor, with corner radius
## [param r]: (u into the room, y up from the slab's foot).
func track_point(s: float, r: float = radius) -> Vector2:
	var bend := top_y - r
	if s <= bend:
		return Vector2(0.0, s)
	var arc := PI * 0.5 * r
	if s <= bend + arc:
		var a := (s - bend) / r
		return Vector2(r - r * cos(a), bend + r * sin(a))
	return Vector2(r + (s - bend - arc), top_y)


## Distance from a (u, y) point to the full-radius track up to its end.
func distance_to_track(p: Vector2) -> float:
	var bend := top_y - radius
	var best := INF
	# Straight up the opening.
	best = minf(best, p.distance_to(Vector2(0.0, clampf(p.y, 0.0, bend))))
	# The corner.
	var centre := Vector2(radius, bend)
	var rel := p - centre
	var ang := atan2(rel.y, rel.x)
	if ang >= PI * 0.5 and ang <= PI:
		best = minf(best, absf(rel.length() - radius))
	else:
		best = minf(best, p.distance_to(Vector2(0.0, bend)))
		best = minf(best, p.distance_to(Vector2(radius, top_y)))
	# Back under the ceiling.
	best = minf(best, p.distance_to(Vector2(clampf(p.x, radius, track_end), top_y)))
	return best


## How far along the track the bottom hinge is, and the corner radius in use,
## at [param amount] open (0 shut, 1 open), eased at both ends like a motor.
func travel_at(amount: float) -> Vector2:
	var t := clampf(amount, 0.0, 1.0)
	var s := open_travel * t * t * (3.0 - 2.0 * t)
	var k := clampf(s / CORNER_GROW, 0.0, 1.0)
	k = k * k * (3.0 - 2.0 * k)
	return Vector2(s, lerpf(closed_radius, radius, k))


## Every hinge (bottom edge first, top edge last) in (u, y) at [param amount].
func hinges(amount: float) -> PackedVector2Array:
	var at := travel_at(amount)
	var s := at.x
	var r := at.y
	var out := PackedVector2Array([track_point(s, r)])
	for i in range(1, cuts.size()):
		var h := cuts[i] - cuts[i - 1]
		s = _next_hinge(s, h, r, out[i - 1])
		out.append(track_point(s, r))
	return out


## The track distance past [param s0] whose point lies [param h] from
## [param from] (a rigid panel). Along a straight it is s0 + h; round the
## corner the chord is shorter than the arc, so it lies a little further.
func _next_hinge(s0: float, h: float, r: float, from: Vector2) -> float:
	var lo := s0 + h
	if from.distance_to(track_point(lo, r)) >= h - 0.00001:
		return lo
	var hi := s0 + h * 1.5
	for i in HINGE_STEPS:
		var mid := (lo + hi) * 0.5
		if from.distance_to(track_point(mid, r)) < h:
			lo = mid
		else:
			hi = mid
	return (lo + hi) * 0.5


## (u, y) on the track -> this node's space.
func to_door(p: Vector2) -> Vector3:
	return Vector3(_foot.x + in_sign * p.x, _foot.y + p.y, 0.0)


## Each panel's transform in this node's space at [param amount]: origin on
## its bottom hinge, +Y along the chord to the next hinge.
func panel_transforms(amount: float) -> Array[Transform3D]:
	var pts := hinges(amount)
	var out: Array[Transform3D] = []
	for i in range(pts.size() - 1):
		var a := to_door(pts[i])
		var b := to_door(pts[i + 1])
		var up := (b - a).normalized()
		if up.length_squared() < 0.5:
			up = Vector3.UP
		var x := up.cross(Vector3.BACK)
		out.append(Transform3D(Basis(x, up, Vector3.BACK), a))
	return out


func shapes() -> Array[CollisionShape3D]:
	return _shapes


func panels() -> Array[MeshInstance3D]:
	return _panels


func open_mesh() -> MeshInstance3D:
	return _open_mesh


func rails() -> MeshInstance3D:
	return _rails


## Puts the chain at [param amount] open: the slab while shut, the panels while
## moving, the baked open chain while open. Colliders follow every pose.
func pose(amount: float) -> void:
	# Same rest test as the door's motion tick, which stops a hair short.
	var shut := amount <= 0.0 or is_equal_approx(amount, 0.0)
	var open := amount >= 1.0 or is_equal_approx(amount, 1.0)
	var xfs := panel_transforms(amount)
	for i in _shapes.size():
		var half := (cuts[i + 1] - cuts[i]) * 0.5
		_shapes[i].transform = _to_body * xfs[i] * Transform3D(Basis.IDENTITY, Vector3(0.0, half, _box_z))
	if open:
		_ensure_open_mesh(xfs)
	slab.visible = shut
	if _open_mesh != null:
		_open_mesh.visible = open
	var moving := not shut and not open
	for i in _panels.size():
		_panels[i].transform = xfs[i]
	if moving and not _chain.visible:
		_chain.visible = true
		for panel: MeshInstance3D in _panels:
			if panel.is_inside_tree():
				panel.reset_physics_interpolation()
	elif not moving:
		_chain.visible = false


func _ensure_open_mesh(xfs: Array[Transform3D]) -> void:
	if _open_mesh != null:
		return
	var tools := {}
	for i in _sections.size():
		var part := _sections[i]
		for s in part.get_surface_count():
			var mat := part.surface_get_material(s)
			var st: SurfaceTool = tools.get(mat)
			if st == null:
				st = SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				st.set_material(mat)
				tools[mat] = st
			st.append_from(part, s, xfs[i])
	var baked: ArrayMesh = null
	for mat: Variant in tools:
		baked = (tools[mat] as SurfaceTool).commit(baked)
	_open_mesh = MeshInstance3D.new()
	_open_mesh.name = "Open"
	_open_mesh.mesh = baked
	_dress(_open_mesh)
	add_child(_open_mesh)


# --------------------------------------------------------------------------
# Meshes
# --------------------------------------------------------------------------

static func _cut_heights(height: float, fracs: PackedFloat32Array, section_height: float) -> PackedFloat32Array:
	var out := PackedFloat32Array([0.0])
	var inner: Array[float] = []
	for f: float in fracs:
		if f > 0.01 and f < 0.99:
			inner.append(f)
	if inner.is_empty():
		var n := maxi(2, roundi(height / maxf(section_height, 0.05)))
		for i in range(1, n):
			inner.append(float(i) / n)
	inner.sort()
	for f: float in inner:
		out.append(f * height)
	out.append(height)
	return out


## One mesh per panel, cut out of [param source] between consecutive
## [param heights] (from the slab's foot), origin on the panel's bottom hinge.
static func _section_meshes(source: Mesh, heights: PackedFloat32Array, foot: Vector3) -> Array[ArrayMesh]:
	var key := "%d|%s" % [source.get_instance_id(), str(heights)]
	var cached: Variant = _cache.get(key)
	if cached != null:
		return cached
	var out: Array[ArrayMesh] = []
	var top := heights[heights.size() - 1]
	for i in range(heights.size() - 1):
		out.append(_cut(source, foot.y + heights[i], foot.y + heights[i + 1],
			foot + Vector3.UP * heights[i], i > 0, heights[i + 1] < top - 0.0001))
	_cache[key] = out
	return out


## [param source] clipped to y0..y1 and moved by -[param pivot]. Cut edges get
## a cap across the slab, coloured from the face texel at the cut (a seam line).
static func _cut(source: Mesh, y0: float, y1: float, pivot: Vector3, cap_low: bool, cap_high: bool) -> ArrayMesh:
	var out := ArrayMesh.new()
	var box := source.get_aabb()
	var mid_x := box.get_center().x
	for si in source.get_surface_count():
		var arr := source.surface_get_arrays(si)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var index: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if index.is_empty():
			for i in verts.size():
				index.append(i)
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var any := false
		for t in range(0, index.size() - 2, 3):
			var poly: Array = []
			for k in 3:
				var vi := index[t + k]
				poly.append([verts[vi],
					normals[vi] if vi < normals.size() else Vector3.ZERO,
					uvs[vi] if vi < uvs.size() else Vector2.ZERO])
			poly = _clip(poly, y0, true)
			poly = _clip(poly, y1, false)
			if poly.size() < 3:
				continue
			any = true
			for k in range(1, poly.size() - 1):
				for v: Array in [poly[0], poly[k], poly[k + 1]]:
					_emit(st, v[0] - pivot, v[1], v[2])
			# Caps from the broad faces only (normal across the slab): each
			# closes half the cut, out to the slab's middle plane.
			var n: Vector3 = poly[0][1]
			if absf(n.x) < 0.7:
				continue
			for k in poly.size():
				var a: Array = poly[k]
				var b: Array = poly[(k + 1) % poly.size()]
				for cut: Array in [[y0, cap_low, Vector3.DOWN], [y1, cap_high, Vector3.UP]]:
					if not cut[1]:
						continue
					var y: float = cut[0]
					if absf((a[0] as Vector3).y - y) > 0.0001 or absf((b[0] as Vector3).y - y) > 0.0001:
						continue
					var pa: Vector3 = a[0]
					var pb: Vector3 = b[0]
					var qa := Vector3(mid_x, pa.y, pa.z)
					var qb := Vector3(mid_x, pb.y, pb.z)
					_quad(st, [pa - pivot, pb - pivot, qb - pivot, qa - pivot],
						[a[2], b[2], b[2], a[2]], cut[2])
		if not any:
			continue
		st.set_material(source.surface_get_material(si))
		out = st.commit(out)
	return out


static func _emit(st: SurfaceTool, v: Vector3, n: Vector3, uv: Vector2) -> void:
	st.set_normal(n)
	st.set_uv(uv)
	st.add_vertex(v)


## Two triangles wound so their front faces [param normal] (Godot's front
## faces are clockwise).
static func _quad(st: SurfaceTool, p: Array, uv: Array, normal: Vector3) -> void:
	var p0: Vector3 = p[0]
	var flip: bool = ((p[2] as Vector3) - p0).cross((p[1] as Vector3) - p0).dot(normal) < 0.0
	for tri: Array in [[0, 1, 2], [0, 2, 3]]:
		var order: Array = [tri[0], tri[2], tri[1]] if flip else tri
		for k: int in order:
			_emit(st, p[k], normal, uv[k])


## Sutherland-Hodgman against the plane y = [param y]; keeps the side above
## it when [param keep_above].
static func _clip(poly: Array, y: float, keep_above: bool) -> Array:
	var out: Array = []
	var side := 1.0 if keep_above else -1.0
	for i in poly.size():
		var a: Array = poly[i]
		var b: Array = poly[(i + 1) % poly.size()]
		var da := ((a[0] as Vector3).y - y) * side
		var db := ((b[0] as Vector3).y - y) * side
		if da >= 0.0:
			out.append(a)
		if (da > 0.0 and db < 0.0) or (da < 0.0 and db > 0.0):
			var t := da / (da - db)
			var p := (a[0] as Vector3).lerp(b[0], t)
			p.y = y
			out.append([p, (a[1] as Vector3).lerp(b[1], t).normalized(), (a[2] as Vector2).lerp(b[2], t)])
	return out


## Two rails on the inside of the chain at the slab's ends: up the opening,
## round the bend and back under the ceiling to [member track_end].
func _rail_mesh() -> ArrayMesh:
	var off := thickness * 0.5 + RAIL_DEPTH * 0.5 + 0.004
	var bend := top_y - radius
	var path := PackedVector2Array([Vector2(off, 0.0)])
	var inner := radius - off
	if inner > 0.01:
		for i in ARC_STEPS + 1:
			var a := PI * 0.5 * float(i) / ARC_STEPS
			path.append(Vector2(radius - inner * cos(a), bend + inner * sin(a)))
	else:
		path.append(Vector2(off, top_y - off))
	path.append(Vector2(track_end, top_y - off))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(TRACK_MATERIAL)
	for z: float in [_box_z - _box_w * 0.5 + RAIL_WIDTH * 0.5, _box_z + _box_w * 0.5 - RAIL_WIDTH * 0.5]:
		var rings: Array[PackedVector3Array] = []
		for i in path.size():
			var prev := path[maxi(i - 1, 0)]
			var next := path[mini(i + 1, path.size() - 1)]
			var dir := (next - prev).normalized()
			var nrm := Vector2(-dir.y, dir.x) * RAIL_DEPTH * 0.5
			var c := path[i]
			var ring := PackedVector3Array()
			for corner: Vector2 in [Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)]:
				var q := c + nrm * corner.x
				var p := to_door(q)
				p.z = z + RAIL_WIDTH * 0.5 * corner.y
				ring.append(p)
			rings.append(ring)
		for i in range(rings.size() - 1):
			for k in 4:
				var a := rings[i][k]
				var b := rings[i][(k + 1) % 4]
				var c2 := rings[i + 1][(k + 1) % 4]
				var d := rings[i + 1][k]
				var face := ((a + b) * 0.5 - (rings[i][0] + rings[i][2]) * 0.5).normalized()
				_quad(st, [a, b, c2, d], [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], face)
	return st.commit()
