class_name DoorHandle
extends RefCounted

## Lever handles on a room door's leaf (SwingDoor SWING doors only: never
## fridges, cabinets, drawers or car doors). One lever on each face, on the
## handle edge ([method DoorLeaf.knob_box]'s side, away from the hinge) at
## [constant DoorLeaf.KNOB_RISE] (or the door's own height), sitting on each
## face of the leaf at that spot, so the E hint and the handle agree.
##
## Built as panel -> [code]DoorHandle[/code] (pivot on the spindle, metres, +X
## toward the hinge, +Z out of the front face) -> [code]Turn[/code] -> two
## meshes. Turning [code]Turn[/code] about its Z turns both levers together.
## Every handle shares one mesh and one material, casts no shadow and draws
## within [constant DRAW_RANGE]. Nothing ticks: a tween runs only while a
## handle moves ([method play_turn] as a door opens, [method play_jiggle]
## when it is locked).
##
## Kit leaves (doorWood*) model a fixed knob or lever: with `strip` the leaf
## gets a copy of its mesh without it (one copy per mesh, shared).

const NODE_NAME := &"DoorHandle"
## Mesh names start with this; [method SwingDoor._first_mesh] skips them.
const MESH_PREFIX := "DoorHandle"
const MATERIAL := preload("res://resources/world/door_handle_metal.tres")
## Metres at the default view distance ([method PropCuller.scale_range]).
const DRAW_RANGE := 25.0
## Metres in from the handle edge to the spindle.
const EDGE_INSET := 0.065
## Metres: half the rose plate's width and height (see [method shared_mesh]).
const ROSE_HALF := Vector2(0.0225, 0.0375)

## A modeled handle to strip lies within this share of the leaf's width from
## its handle edge, between these shares of its height, and stands out past
## this share of the leaf's half thickness. The slab face and panel
## mouldings are long strips, so they leave the band anyway.
const STRIP_EDGE := 0.25
const STRIP_LOW := 0.25
const STRIP_HIGH := 0.65
const STRIP_DEPTH := 0.45
## A triangle in the band whose normal is this close to the leaf's thickness
## axis lies flat on the leaf (see [method _is_handle]).
const PLATE_FLAT := 0.95
## Coplanar faces closer than this many metres z-fight ([method flush_overlaps]).
const FLUSH_METRES := 0.001

## Opening: the lever goes down this far, waits, and comes back up.
const TURN_DEGREES := 35.0
const TURN_DOWN_SECONDS := 0.18
const TURN_HOLD_SECONDS := 0.12
const TURN_UP_SECONDS := 0.4
## Locked: quick small dips, each down and back.
const JIGGLE_DEGREES: Array[float] = [7.0, 4.0]
const JIGGLE_DOWN_SECONDS := 0.05
const JIGGLE_UP_SECONDS := 0.08

static var _mesh: ArrayMesh
## [method _fit_for] per leaf mesh and pose: doors of one kind share one.
static var _fits: Dictionary = {}
## Microseconds spent working out fits (probes and captures read it).
static var fit_usec := 0


## Puts a lever on both faces of [param leaf] (the door's leaf mesh, under
## [param panel], which swings about [param up_axis] through its origin).
## [param rise]: height up the leaf in the leaf model's own units, to match a
## lever painted on its texture (0 = [constant DoorLeaf.KNOB_RISE] metres).
## [param strip]: take the leaf's own modeled handle off first.
## Returns the [code]Turn[/code] node to animate, or null.
static func attach(panel: Node3D, leaf: MeshInstance3D, up_axis: int = Vector3.AXIS_Y,
		rise: float = 0.0, strip: bool = false) -> Node3D:
	if panel == null or leaf == null or leaf.mesh == null or not panel.is_inside_tree():
		return null
	var gb := panel.global_basis
	if absf(gb.determinant()) < 0.000001:
		return null
	var in_panel := panel.global_transform.affine_inverse() * leaf.global_transform
	var metres := gb.get_scale().abs().max(Vector3.ONE * 0.0001)
	var fit := _fit_for(leaf.mesh, in_panel, up_axis, metres, rise, strip)
	if fit.is_empty():
		return null
	if fit["mesh"] != leaf.mesh:
		leaf.mesh = fit["mesh"]
	var axes: Vector3i = fit["axes"]
	var spindle: Vector3 = fit["spindle"]
	var to_hinge: float = fit["to_hinge"]
	# Pivot axes in world space (metres, never sheared by the leaf's scale).
	var x := (gb * (_unit(axes.x) * to_hinge)).normalized()
	var y := (gb * _unit(axes.y)).normalized()
	var z := x.cross(y).normalized()
	y = z.cross(x).normalized()
	# Metres from the spindle out to the leaf's face on +Z and on -Z.
	var m_thick := metres[axes.z]
	var front := (float(fit["hi"]) - spindle[axes.z]) * m_thick
	var back := (spindle[axes.z] - float(fit["lo"])) * m_thick
	if z.dot(gb * _unit(axes.z)) < 0.0:
		var swap := front
		front = back
		back = swap
	var pivot := Node3D.new()
	pivot.name = NODE_NAME
	pivot.transform = Transform3D(gb.inverse() * Basis(x, y, z), spindle)
	panel.add_child(pivot)
	var turn := Node3D.new()
	turn.name = &"Turn"
	pivot.add_child(turn)
	for side: float in [1.0, -1.0]:
		var mesh := MeshInstance3D.new()
		mesh.name = MESH_PREFIX + ("Front" if side > 0.0 else "Back")  # NO_TRANSLATE
		mesh.mesh = shared_mesh()
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mesh.layers = leaf.layers
		# The back lever is the front one turned about its own length.
		mesh.transform = Transform3D(Basis.IDENTITY if side > 0.0 else Basis(Vector3.RIGHT, PI),
			Vector3(0.0, 0.0, front if side > 0.0 else -back))
		turn.add_child(mesh)
		PropCuller.scale_range(mesh, DRAW_RANGE)
	return turn


## Where the handle goes on this leaf, in panel units: {mesh (the leaf mesh,
## or its copy without the modeled handle), axes (across, up, thick),
## to_hinge (sign along across), spindle, hi / lo (the leaf's outer surface
## at the spindle on each side, along thick), dropped (triangles stripped)}.
## The faces come from rays in at the spindle, so a lever sits on the slab
## even where the box is deeper (panel mouldings, a stripped knob).
static func _fit_for(mesh: Mesh, in_panel: Transform3D, up_axis: int, metres: Vector3,
		rise: float, strip: bool) -> Dictionary:
	var key := "%d|%s|%d|%s|%.3f|%s" % [mesh.get_instance_id(), in_panel, up_axis,
		metres.snapped(Vector3.ONE * 0.0001), rise, strip]
	if _fits.has(key):
		return _fits[key]
	var started := Time.get_ticks_usec()
	var box := in_panel * mesh.get_aabb()
	var axes := DoorLeaf.leaf_axes(box, up_axis, metres)
	var high := DoorLeaf.knob_on_high_side(box, Vector3.ZERO, axes.x)
	var edge := box.end[axes.x] if high else box.position[axes.x]
	# Every triangle in panel units, per surface, flagged 1 when it belongs to
	# a modeled handle.
	var tris: Array[PackedVector3Array] = []
	var drop: Array[PackedInt32Array] = []
	var dropped := 0
	var to_normal := in_panel.basis.inverse().transposed()
	for i in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(i)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals := PackedVector3Array()
		if arrays[Mesh.ARRAY_NORMAL] != null:
			normals = arrays[Mesh.ARRAY_NORMAL]
		var index := PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			index = arrays[Mesh.ARRAY_INDEX]
		var corners := PackedVector3Array()
		var flags := PackedInt32Array()
		var count := index.size() if not index.is_empty() else verts.size()
		for t in range(0, count - 2, 3):
			var tri := PackedVector3Array()
			var normal := Vector3.ZERO
			for k in 3:
				var at := index[t + k] if not index.is_empty() else t + k
				tri.append(in_panel * verts[at])
				if at < normals.size():
					normal += to_normal * normals[at]
			var cut := strip and not index.is_empty() and _is_handle(tri, normal, box, axes, edge)
			flags.append(1 if cut else 0)
			if cut:
				dropped += 1
			corners.append_array(tri)
		tris.append(corners)
		drop.append(flags)
	var spindle := box.get_center()
	spindle[axes.x] = edge + (-1.0 if high else 1.0) \
		* minf(EDGE_INSET / metres[axes.x], box.size[axes.x] * 0.25)
	if rise > 0.0:
		spindle[axes.y] = box.position[axes.y] + rise
	else:
		spindle[axes.y] = DoorLeaf.knob_rise(box, axes.y, metres)
	# The rose rests on the outermost surface under any of its corners. Only
	# kept triangles under the rose are tried.
	var reach := Vector2(ROSE_HALF.x / metres[axes.x], ROSE_HALF.y / metres[axes.y]) * 1.01
	var near := PackedVector3Array()
	for s in tris.size():
		var corners := tris[s]
		var flags := drop[s]
		for t in flags.size():
			if flags[t] == 1:
				continue
			var a := corners[t * 3]
			var b := corners[t * 3 + 1]
			var c := corners[t * 3 + 2]
			if minf(a[axes.x], minf(b[axes.x], c[axes.x])) > spindle[axes.x] + reach.x \
					or maxf(a[axes.x], maxf(b[axes.x], c[axes.x])) < spindle[axes.x] - reach.x \
					or minf(a[axes.y], minf(b[axes.y], c[axes.y])) > spindle[axes.y] + reach.y \
					or maxf(a[axes.y], maxf(b[axes.y], c[axes.y])) < spindle[axes.y] - reach.y:
				continue
			near.append(a)
			near.append(b)
			near.append(c)
	var hi := -INF
	var lo := INF
	for corner: Vector2 in [Vector2.ZERO, Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
		var at := spindle
		at[axes.x] += corner.x * ROSE_HALF.x / metres[axes.x]
		at[axes.y] += corner.y * ROSE_HALF.y / metres[axes.y]
		var a := _face(near, at, axes.z, 1.0, box)
		var b := _face(near, at, axes.z, -1.0, box)
		if not is_nan(a):
			hi = maxf(hi, a)
		if not is_nan(b):
			lo = minf(lo, b)
	if hi == -INF:
		hi = box.end[axes.z]
	if lo == INF:
		lo = box.position[axes.z]
	spindle[axes.z] = (hi + lo) * 0.5
	var fit := {"mesh": _without(mesh, drop) if dropped > 0 else mesh, "axes": axes,
		"to_hinge": -1.0 if high else 1.0, "spindle": spindle, "hi": hi, "lo": lo,
		"dropped": dropped}
	_fits[key] = fit
	fit_usec += Time.get_ticks_usec() - started
	return fit


## All three corners within the handle band by the handle edge, and either
## at least one standing well out of the leaf, or the triangle lying flat on
## the leaf facing into it ([param normal], panel space): the back of a
## knob's plate or rose, flush with the slab face. With culling off it
## z-fights the face (flickering dark rectangles), so it goes with the knob.
static func _is_handle(tri: PackedVector3Array, normal: Vector3, box: AABB, axes: Vector3i,
		edge: float) -> bool:
	var half := box.size[axes.z] * 0.5
	var mid := box.position[axes.z] + half
	var out := false
	for v: Vector3 in tri:
		if absf(v[axes.x] - edge) > box.size[axes.x] * STRIP_EDGE:
			return false
		var h := (v[axes.y] - box.position[axes.y]) / maxf(box.size[axes.y], 0.0001)
		if h < STRIP_LOW or h > STRIP_HIGH:
			return false
		if absf(v[axes.z] - mid) > half * STRIP_DEPTH:
			out = true
	if out:
		return true
	var centre := (tri[0][axes.z] + tri[1][axes.z] + tri[2][axes.z]) / 3.0 - mid
	return normal.length() > 0.0001 and absf(normal.normalized()[axes.z]) > PLATE_FLAT 		and absf(centre) > half * 0.2 and signf(normal[axes.z]) != signf(centre)


## The leaf's outermost kept surface at [param at] on the [param side] of
## [param thick] (a ray in from outside), NAN when it misses the leaf.
static func _face(near: PackedVector3Array, at: Vector3, thick: int, side: float,
		box: AABB) -> float:
	var face := box.end[thick] if side > 0.0 else box.position[thick]
	var from := at
	from[thick] = face + side * 0.5
	var dir := _unit(thick) * -side
	var best := INF
	for t in range(0, near.size(), 3):
		var hit: Variant = Geometry3D.ray_intersects_triangle(from, dir,
			near[t], near[t + 1], near[t + 2])
		if hit != null:
			best = minf(best, from.distance_to(hit as Vector3))
	if best == INF:
		return NAN
	return from[thick] - side * best


## [param mesh] without the flagged triangles (indexed surfaces only).
static func _without(mesh: Mesh, drop: Array[PackedInt32Array]) -> ArrayMesh:
	var out := ArrayMesh.new()
	out.resource_name = "%s_no_handle" % mesh.resource_name
	for i in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(i)
		if arrays[Mesh.ARRAY_INDEX] != null:
			var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			var kept := PackedInt32Array()
			var flags := drop[i]
			for t in flags.size():
				if flags[t] == 0:
					kept.append_array(index.slice(t * 3, t * 3 + 3))
			if not kept.is_empty():
				arrays[Mesh.ARRAY_INDEX] = kept
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(i, mesh.surface_get_material(i))
	return out


## Checks (smoke, captures): pairs of faces lying flat on [param leaf] in its
## handle band (the strip band, a little wider) that share a plane within
## [constant FLUSH_METRES] and overlap: a plate, rose or decal flush with the
## slab, which z-fights. One of the pair lies inside the band (a piece by the
## handle, not the slab or a glass pane running the whole leaf). Each entry:
## "plane m: area cm2". Empty = clean.
static func flush_overlaps(panel: Node3D, leaf: MeshInstance3D,
		up_axis: int = Vector3.AXIS_Y) -> PackedStringArray:
	var found := PackedStringArray()
	if panel == null or leaf == null or leaf.mesh == null:
		return found
	var in_panel := panel.global_transform.affine_inverse() * leaf.global_transform
	var metres := panel.global_basis.get_scale().abs().max(Vector3.ONE * 0.0001)
	var box := in_panel * leaf.mesh.get_aabb()
	var axes := DoorLeaf.leaf_axes(box, up_axis, metres)
	var high := DoorLeaf.knob_on_high_side(box, Vector3.ZERO, axes.x)
	var edge := box.end[axes.x] if high else box.position[axes.x]
	var band := Rect2(
		Vector2(edge - box.size[axes.x] * (STRIP_EDGE + 0.05) if high else edge,
			box.position[axes.y] + box.size[axes.y] * (STRIP_LOW - 0.05)),
		Vector2(box.size[axes.x] * (STRIP_EDGE + 0.05),
			box.size[axes.y] * (STRIP_HIGH - STRIP_LOW + 0.1)))
	var flats: Array[Array] = []  # [plane (metres), corners across / up (metres), inside]
	for i in leaf.mesh.get_surface_count():
		var arrays := leaf.mesh.surface_get_arrays(i)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var index := PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			index = arrays[Mesh.ARRAY_INDEX]
		var count := index.size() if not index.is_empty() else verts.size()
		for t in range(0, count - 2, 3):
			var tri: Array[Vector3] = []
			for k in 3:
				tri.append(in_panel * verts[index[t + k] if not index.is_empty() else t + k])
			var lo := minf(tri[0][axes.z], minf(tri[1][axes.z], tri[2][axes.z]))
			var hi := maxf(tri[0][axes.z], maxf(tri[1][axes.z], tri[2][axes.z]))
			if (hi - lo) * metres[axes.z] > FLUSH_METRES * 0.5:
				continue
			var flat := PackedVector2Array()
			var rect := Rect2(Vector2(tri[0][axes.x], tri[0][axes.y]), Vector2.ZERO)
			for v: Vector3 in tri:
				flat.append(Vector2(v[axes.x] * metres[axes.x], v[axes.y] * metres[axes.y]))
				rect = rect.expand(Vector2(v[axes.x], v[axes.y]))
			if not rect.intersects(band, true):
				continue
			flats.append([(lo + hi) * 0.5 * metres[axes.z], flat, band.encloses(rect)])
	for a in flats.size():
		for b in range(a + 1, flats.size()):
			if absf(float(flats[a][0]) - float(flats[b][0])) > FLUSH_METRES 					or not (bool(flats[a][2]) or bool(flats[b][2])):
				continue
			var area := 0.0
			for poly: PackedVector2Array in Geometry2D.intersect_polygons(flats[a][1], flats[b][1]):
				area += absf(_area(poly))
			if area > 0.000001:
				found.append("%.4f m: %.1f cm2" % [float(flats[a][0]), area * 10000.0])
	return found


static func _area(poly: PackedVector2Array) -> float:
	var sum := 0.0
	for i in poly.size():
		sum += poly[i].cross(poly[(i + 1) % poly.size()])
	return sum * 0.5


## The one lever mesh every door shares, built once: a rose on the face, a
## neck and the lever pointing toward the hinge (+X), out along +Z.
static func shared_mesh() -> ArrayMesh:
	if _mesh != null:
		return _mesh
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for part: Array in [
			[Vector3(0.045, 0.075, 0.008), Vector3(0.0, 0.0, 0.004)],
			[Vector3(0.018, 0.018, 0.045), Vector3(0.0, 0.0, 0.0265)],
			[Vector3(0.125, 0.02, 0.016), Vector3(0.0525, 0.0, 0.049)]]:
		var box := BoxMesh.new()
		box.size = part[0]
		st.append_from(box, 0, Transform3D(Basis.IDENTITY, part[1]))
	st.set_material(MATERIAL)
	_mesh = st.commit()
	_mesh.resource_name = "door_handle"
	return _mesh


## Every peer, a door opening: the lever goes down and back up.
static func play_turn(turn: Node3D) -> void:
	var tween := _restart(turn)
	if tween == null:
		return
	tween.tween_property(turn, ^"rotation:z", -deg_to_rad(TURN_DEGREES), TURN_DOWN_SECONDS) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_interval(TURN_HOLD_SECONDS)
	tween.tween_property(turn, ^"rotation:z", 0.0, TURN_UP_SECONDS) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


## Every peer, someone tried a locked door: a small quick bounce.
static func play_jiggle(turn: Node3D) -> void:
	var tween := _restart(turn)
	if tween == null:
		return
	for degrees: float in JIGGLE_DEGREES:
		tween.tween_property(turn, ^"rotation:z", -deg_to_rad(degrees), JIGGLE_DOWN_SECONDS) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(turn, ^"rotation:z", 0.0, JIGGLE_UP_SECONDS) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)


## Degrees the lever is down right now (0 at rest).
static func angle(turn: Node3D) -> float:
	if turn == null or not is_instance_valid(turn):
		return 0.0
	return -rad_to_deg(turn.rotation.z)


## A turn or a bounce is playing.
static func is_moving(turn: Node3D) -> bool:
	if turn == null or not is_instance_valid(turn):
		return false
	var tween := _tween_of(turn)
	return tween != null and tween.is_running()


static func _restart(turn: Node3D) -> Tween:
	if turn == null or not is_instance_valid(turn) or not turn.is_inside_tree():
		return null
	var old := _tween_of(turn)
	if old != null:
		old.kill()
	var tween := turn.create_tween()
	# Runs to rest even when the building around it falls asleep (process
	# disabled); otherwise the lever would stay down until it woke.
	tween.set_pause_mode(Tween.TWEEN_PAUSE_STOP)
	if turn.is_physics_interpolated_and_enabled():
		# The leaf is drawn interpolated: move on the physics tick with it.
		tween.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	turn.set_meta(&"tween", tween)
	return tween


## The handle's live tween, if any (a finished one is no longer valid).
static func _tween_of(turn: Node3D) -> Tween:
	if not turn.has_meta(&"tween"):
		return null
	var tween := turn.get_meta(&"tween") as Tween
	return tween if tween != null and tween.is_valid() else null


static func _unit(axis: int) -> Vector3:
	var v := Vector3.ZERO
	v[axis] = 1.0
	return v
