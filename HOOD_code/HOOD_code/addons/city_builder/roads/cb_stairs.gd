@tool
class_name CBStairs
extends Node3D

## A procedural flight of steps drawn by the City Builder's Roads tab, kept by
## the built map (rebuilt on enter tree and on property change; generated
## children are internal and never saved).
##
## The foot edge is centred on the origin at local Y 0; the flight climbs
## [member rise] over [member run] toward local -Z. Treads are `dt_pave`,
## risers, cheeks and the optional side walls `g_wall` (two surfaces, one
## MeshInstance3D). Collision is one smooth convex ramp through the step noses
## (it starts one tread in front of the first riser on the ground and ends
## flush with the top tread), so players, NPCs and cameras glide instead of
## catching every step, plus one convex block per side wall.
## `cb_connector` markers sit on the foot (out +Z) and the top edge (out -Z).

const MeshBuilder := preload("res://addons/city_builder/roads/cb_mesh.gd")
const GROUP := &"cb_piece"
## Comfortable riser for the automatic step count.
const RISER := 0.17
const SKIRT := 0.05
## Stair edges snap as if they joined sidewalk tops: the reported street
## height is this far under the stair surface (CBRoad sidewalk top, kerb 0.13).
const WALK_TOP := 0.15

@export_range(0.5, 20.0, 0.05, "or_greater", "suffix:m") var width := 2.4:
	set(v):
		width = maxf(v, 0.3)
		_changed()
## Height from the foot to the top tread.
@export_range(0.1, 30.0, 0.01, "or_greater", "suffix:m") var rise := 3.0:
	set(v):
		rise = maxf(v, 0.05)
		_changed()
## Horizontal length from the first riser to the back of the top tread.
@export_range(0.3, 60.0, 0.01, "or_greater", "suffix:m") var run := 5.0:
	set(v):
		run = maxf(v, 0.2)
		_changed()
## 0: automatic (risers about 0.17 m).
@export_range(0, 200) var step_count := 0:
	set(v):
		step_count = maxi(v, 0)
		_changed()
@export var side_walls := true:
	set(v):
		side_walls = v
		_changed()
## Side wall height above the step noses.
@export_range(0.0, 3.0, 0.05, "suffix:m") var wall_height := 0.9:
	set(v):
		wall_height = v
		_changed()
@export_range(0.05, 1.0, 0.01, "suffix:m") var wall_thickness := 0.2:
	set(v):
		wall_thickness = v
		_changed()

var preview := false
var last_stats := {}

var _parts := {}
var _pending := false


func _enter_tree() -> void:
	if not preview:
		add_to_group(GROUP)


func _ready() -> void:
	rebuild()


## The generated mesh (internal child), for picking.
func mesh_instance() -> MeshInstance3D:
	return _parts.get("mesh")


func steps() -> int:
	return step_count if step_count > 0 else maxi(1, int(round(rise / RISER)))


func _changed() -> void:
	if not is_inside_tree() or not is_node_ready() or _pending:
		return
	_pending = true
	rebuild.call_deferred()


## Profile (z, y) of the walkable line: the foot of the collision ramp, the top
## nose, the back of the top tread.
func ramp_profile() -> PackedVector2Array:
	var n := steps()
	var t := run / n
	return PackedVector2Array([Vector2(t, 0.0), Vector2(-(n - 1) * t, rise), Vector2(-run, rise), Vector2(-run, 0.0)])


func rebuild() -> void:
	_pending = false
	var bake: CBRoadBake = null if preview else CBRoadBake.covering(self)
	var built := {}
	if bake == null:
		built = _build()
	var b: MeshBuilder = built.get("builder")
	var shapes: Array = built.get("shapes", [])
	var mesh: ArrayMesh = b.to_mesh() if b != null else null
	MeshBuilder.apply(self, _parts, mesh, [] if preview else shapes)
	var ends: Array[Transform3D] = []
	if not preview:
		ends.append(Transform3D(Basis.looking_at(Vector3.BACK), Vector3.ZERO))
		ends.append(Transform3D(Basis.IDENTITY, Vector3(0.0, rise, -run)))
	MeshBuilder.connectors(self, ends)
	last_stats = {"verts": b.vertex_count() if b != null else 0, "surfaces": mesh.get_surface_count() if mesh != null else 0,
		"shapes": 0 if preview else shapes.size(), "steps": steps(), "baked": bake != null}


## Footprint (flight + side walls), centred at (0, 0, -run / 2): roads,
## sidewalks and walk areas at the foot leave it out like a street opening
## ([method CBRoad.hole_sources]), so the steps stay visible.
func footprint_size() -> Vector2:
	return Vector2(width + (wall_thickness * 2.0 if side_walls else 0.0), run)


## For [CBRoadBake]: {builder, collision (the convex shapes as closed prism
## faces)}, piece-local.
func bake_geometry() -> Dictionary:
	var built := _build()
	return {"builder": built.builder, "collision": built.faces}


func bake_key() -> String:
	return "stairs|%d|%d|%s|%s" % [step_count, int(side_walls),
		CBRoadBake.key_floats([width, rise, run, wall_height, wall_thickness]), CBRoadBake.key_xform(global_transform)]


## {builder (visual), shapes (ConvexPolygonShape3D), faces (the same solids
## as triangles)}.
func _build() -> Dictionary:
	var faces := PackedVector3Array()
	var n := steps()
	var r := rise / n
	var t := run / n
	var hw := width * 0.5
	var b := MeshBuilder.new()
	b.uv_origin = global_position if is_inside_tree() else position
	for k in n:
		var y := (k + 1) * r
		var z0 := -k * t
		var z1 := -(k + 1) * t
		b.quad(Vector3(-hw, y, z0), Vector3(hw, y, z0), Vector3(hw, y, z1), Vector3(-hw, y, z1), &"pave", Vector3.UP, false)
		b.quad(Vector3(-hw, k * r, z0), Vector3(hw, k * r, z0), Vector3(hw, y, z0), Vector3(-hw, y, z0), &"wall", Vector3.BACK, false)
	# Back face (hidden against the upper level, closes the block otherwise).
	b.quad(Vector3(-hw, -SKIRT, -run), Vector3(hw, -SKIRT, -run), Vector3(hw, rise, -run), Vector3(-hw, rise, -run), &"wall", Vector3.FORWARD, false)
	var shapes: Array = []
	var ramp := ConvexPolygonShape3D.new()
	var pts := PackedVector3Array()
	for p: Vector2 in ramp_profile():
		pts.append(Vector3(-hw, p.y, p.x))
		pts.append(Vector3(hw, p.y, p.x))
	ramp.points = pts
	shapes.append(ramp)
	faces.append_array(MeshBuilder.prism_faces(ramp_profile(), -hw, hw))
	if side_walls:
		var wall := PackedVector2Array([Vector2(0.0, -SKIRT), Vector2(0.0, r + wall_height),
			Vector2(-(n - 1) * t, rise + wall_height), Vector2(-run, rise + wall_height), Vector2(-run, -SKIRT)])
		for side: float in [-1.0, 1.0]:
			var x_in := hw * side
			var x_out := (hw + wall_thickness) * side
			b.polygon(wall, func(p: Vector2) -> Vector3: return Vector3(x_out, p.y, p.x), &"wall", Vector3(side, 0, 0), false)
			b.polygon(wall, func(p: Vector2) -> Vector3: return Vector3(x_in, p.y, p.x), &"wall", Vector3(-side, 0, 0), false)
			for i in wall.size():
				var a := wall[i]
				var c := wall[(i + 1) % wall.size()]
				if a.y < 0.0 and c.y < 0.0:
					continue
				var edge := Vector2(c.x - a.x, c.y - a.y)
				# Outward normal of the CCW-or-CW profile edge, picked away from its centre.
				var nrm := Vector2(-edge.y, edge.x).normalized()
				var mid := (a + c) * 0.5
				if (mid + nrm * 0.01 - Vector2(-run * 0.5, rise * 0.5)).length() < (mid - Vector2(-run * 0.5, rise * 0.5)).length():
					nrm = -nrm
				b.quad(Vector3(x_in, a.y, a.x), Vector3(x_out, a.y, a.x), Vector3(x_out, c.y, c.x), Vector3(x_in, c.y, c.x),
					&"wall", Vector3(0.0, nrm.y, nrm.x), false)
			var block := ConvexPolygonShape3D.new()
			var wp := PackedVector3Array()
			for p: Vector2 in wall:
				wp.append(Vector3(x_in, p.y, p.x))
				wp.append(Vector3(x_out, p.y, p.x))
			block.points = wp
			shapes.append(block)
			faces.append_array(MeshBuilder.prism_faces(wall, minf(x_in, x_out), maxf(x_in, x_out)))
	else:
		var cheek := PackedVector2Array([Vector2(0.0, -SKIRT)])
		for k in n:
			cheek.append(Vector2(-k * t, (k + 1) * r))
			cheek.append(Vector2(-(k + 1) * t, (k + 1) * r))
		cheek.append(Vector2(-run, -SKIRT))
		for side: float in [-1.0, 1.0]:
			var x := hw * side
			b.polygon(cheek, func(p: Vector2) -> Vector3: return Vector3(x, p.y, p.x), &"wall", Vector3(side, 0, 0), false)
	return {"builder": b, "shapes": shapes, "faces": faces}


## Snap lines in world space (same shape as [method CBRoad.cb_snap_lines]):
## foot edge, top edge, both sides at the foot height, and the axis (ends only).
func cb_snap_lines() -> Array:
	if not is_inside_tree():
		return []
	var xf := global_transform
	var bs := xf.basis.orthonormalized()
	var hw := width * 0.5
	var down := Vector3.DOWN * WALK_TOP
	var fl := xf * Vector3(-hw, 0.0, 0.0) + down
	var fr := xf * Vector3(hw, 0.0, 0.0) + down
	var tl := xf * Vector3(-hw, rise, -run) + down
	var tr := xf * Vector3(hw, rise, -run) + down
	var back := xf * Vector3(-hw, 0.0, -run) + down
	var back_r := xf * Vector3(hw, 0.0, -run) + down
	var fwd := (bs * Vector3.FORWARD).normalized()
	var right := (bs * Vector3.RIGHT).normalized()
	return [
		{"pts": PackedVector3Array([fl, fr]), "outs": PackedVector3Array([-fwd]), "kind": &"end", "along": true, "top": WALK_TOP, "node": self},
		{"pts": PackedVector3Array([tl, tr]), "outs": PackedVector3Array([fwd]), "kind": &"end", "along": true, "top": WALK_TOP, "node": self},
		{"pts": PackedVector3Array([fl, back]), "outs": PackedVector3Array([-right]), "kind": &"edge", "along": true, "top": WALK_TOP, "node": self},
		{"pts": PackedVector3Array([fr, back_r]), "outs": PackedVector3Array([right]), "kind": &"edge", "along": true, "top": WALK_TOP, "node": self},
		{"pts": PackedVector3Array([(fl + fr) * 0.5, (tl + tr) * 0.5]), "outs": PackedVector3Array([Vector3.ZERO]),
			"kind": &"centre", "along": false, "top": WALK_TOP, "node": self},
	]
