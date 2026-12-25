extends SceneTree

## Writes the sewer chunk scenes the City Builder's Sewers tab places
## (scenes/world/sewers/*.tscn) from the sewer kit in scenes/world/sewers/kit/
## (ApartmentFurniturePSX wall / floor / ceiling / stair pieces with the
## black market corridor's sw_* materials). One-off generator: run it again
## only to rebuild every chunk (hand edits to the outputs are overwritten).
##
##   godot --headless --path . --script res://addons/city_builder/sewers/chunk_builder.gd
##
## `-- --only=venue_gardener,corridor_t` writes just those outputs (file
## names without .tscn); everything else on disk is left as it is.
##
## The kit pieces sw_wall / sw_floor / sw_ceiling / sw_pillar / sw_column /
## sw_stairs.tscn are hand-written material overrides of the kit glbs
## (visibility range, shadow casting); this script writes sw_cap, sw_lamp
## and sw_ceiling_lamp and every chunk.
##
## Chunk rules (the tool and sewers_check.gd rely on them):
## - 4 m module. A cell is 4 x 4 x 4, floor surface at the cell's y, ceiling
##   at +3.95, walls on the cell edges (quad 0.1 inside, World collision
##   0.2 thick outside the quad). Single-cell chunks have their origin at the
##   cell's floor centre.
## - Every opening carries a Marker3D `Conn*` in group `cb_connector` at the
##   opening's floor midpoint, -Z pointing out of the chunk. Its child `Cap`
##   (sw_cap.tscn) seals the opening; the root's SewerChunk script hides it
##   and drops it from physics for the names in `joined` (the tool sets them
##   on both chunks when two openings meet).
## - Openings are 4 m wide and 3.95 m tall, so any two connectors fit.
## - Corners of open sides get a corner post (sw_pillar) so no slit shows
##   between a chunk's walls and its neighbour's.
## - Lamps: wall fixture + one shadowless OmniLight3D on OUTSIDE_LIGHT_MASK,
##   range 6.5, distance fade from 30 m. Meshes fade out at 60-90 m.

const OUT := "res://scenes/world/sewers/"
const KIT := "res://scenes/world/sewers/kit/"
const GEO := "res://assets/Furniture/ApartmentFurniturePSX/geometry/"
const PROPS := "res://assets/Furniture/ApartmentFurniturePSX/props/"
const CELL := 4.0
const CEIL_Y := 3.95
## BuildingInterior.OUTSIDE_LIGHT_MASK (every layer but the interior storeys).
const OUTSIDE_LIGHT_MASK := 4294706175
const CONNECTOR_GROUP := &"cb_connector"
## Root script of every chunk: hides the Caps of joined openings.
const CHUNK_SCRIPT := "res://scripts/world/sewers/sewer_chunk.gd"

## Sides: 0 north (-Z), 1 east (+X), 2 south (+Z), 3 west (-X).
const DIRS: Array[Vector3] = [Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(-1, 0, 0)]
## Yaw that turns a kit piece's +Z edge onto side d (BuildingInterior.SIDE_YAW).
const WALL_YAW: Array[float] = [PI, PI * 0.5, 0.0, -PI * 0.5]

var _root: Node3D
var _body: StaticBody3D
## Output names to write (`--only=`); empty writes every chunk.
var _only: PackedStringArray = []


func _init() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--only="):
			_only = arg.trim_prefix("--only=").split(",", false)
	_run.call_deferred()


func _run() -> void:
	_save_cap()
	_save_lamp()
	_save_ceiling_lamp()
	_straight("corridor_straight", false)
	_straight("corridor_straight_lamp", true)
	_cell_chunk("corridor_corner", [0, 1], [2, 3], 3)
	_cell_chunk("corridor_t", [0, 1, 2], [3], 3)
	_cell_chunk("corridor_cross", [0, 1, 2, 3], [], -1)
	_dead_end()
	_room()
	_stair()
	_entrance(false)
	_entrance(true)
	_venue_black_market()
	_venue_casino()
	_venue_stash()
	_venue_gardener()
	print("chunk_builder: done")
	quit()


# --- scene plumbing -----------------------------------------------------------


func _begin(name: String, note: String, chunk := true) -> void:
	_root = Node3D.new()
	if chunk:
		_root.set_script(load(CHUNK_SCRIPT))
	_root.name = name
	_root.editor_description = note
	_body = null


func _save(file: String) -> void:
	if not _only.is_empty() and not _only.has(file):
		_root.free()
		return
	var packed := PackedScene.new()
	var err := packed.pack(_root)
	if err != OK:
		push_error("chunk_builder: pack %s failed (%d)" % [file, err])
	err = ResourceSaver.save(packed, OUT + file + ".tscn")
	if err != OK:
		push_error("chunk_builder: save %s failed (%d)" % [file, err])
	else:
		print("chunk_builder: wrote ", OUT + file + ".tscn")
	_root.free()


func _own(node: Node, parent: Node) -> Node:
	parent.add_child(node, true)
	node.owner = _root
	return node


func _inst(path: String, parent: Node, name: String, xf: Transform3D) -> Node3D:
	var scene := load(path) as PackedScene
	var node := scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
	node.name = name
	node.transform = xf
	_own(node, parent)
	return node


func _group(name: String, parent: Node = null) -> Node3D:
	var node := Node3D.new()
	node.name = name
	_own(node, _root if parent == null else parent)
	return node


## The chunk's one World body (layer 1, mask 0), made on first use.
func _shell_body() -> StaticBody3D:
	if _body == null:
		_body = StaticBody3D.new()
		_body.name = "Body"
		_body.collision_layer = 1
		_body.collision_mask = 0
		_own(_body, _root)
	return _body


func _box(center: Vector3, size: Vector3, parent: Node = null) -> void:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = center
	_own(shape, _shell_body() if parent == null else parent)


func _xf(yaw: float, at: Vector3, scale := Vector3.ONE) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw).scaled_local(scale), at)


# --- kit placement ------------------------------------------------------------


## Floor quad (surface at c.y) and its 0.4 m slab.
func _floor(parent: Node, c: Vector3, collide := true) -> void:
	_inst(KIT + "sw_floor.tscn", parent, "Floor", _xf(0.0, c + Vector3(0, -0.05, 0)))
	if collide:
		_box(c + Vector3(0, -0.2, 0), Vector3(CELL, 0.4, CELL))


func _ceiling(parent: Node, c: Vector3, collide := true) -> void:
	_inst(KIT + "sw_ceiling.tscn", parent, "Ceiling", _xf(0.0, c))
	if collide:
		_box(c + Vector3(0, CEIL_Y + 0.15, 0), Vector3(CELL, 0.3, CELL))


## A wall on side [param d] of the cell at [param c] (floor centre), from c.y
## up [param height] (kit walls are 4 m; shorter ones are scaled).
func _wall(parent: Node, c: Vector3, d: int, height := CELL, collide := true) -> void:
	var s := Vector3(1, height / CELL, 1)
	_inst(KIT + "sw_wall.tscn", parent, "Wall", _xf(WALL_YAW[d], c, s))
	if collide:
		var along := Vector3(absf(DIRS[d].z), 0, absf(DIRS[d].x)) * (CELL + 0.2)
		var thick := Vector3(absf(DIRS[d].x), 0, absf(DIRS[d].z)) * 0.2
		_box(c + DIRS[d] * (CELL * 0.5) + Vector3(0, height * 0.5, 0), along + thick + Vector3(0, height, 0))


## Corner post on the cell corner (sx, sz) = (+-1, +-1).
func _post(parent: Node, c: Vector3, sx: float, sz: float) -> void:
	var target := Vector3(sx * 2.0, 0, sz * 2.0)
	for k in 4:
		var yaw := k * PI * 0.5
		if (Basis(Vector3.UP, yaw) * Vector3(-2, 0, 2)).is_equal_approx(target):
			_inst(KIT + "sw_pillar.tscn", parent, "Post", _xf(yaw, c))
			break
	_box(c + Vector3(sx * 1.92, 2.0, sz * 1.92), Vector3(0.18, 4.0, 0.18))


## Lamp on side [param d]'s wall of the cell at [param c], [param up] above the floor.
func _lamp(parent: Node, c: Vector3, d: int, up := 2.5) -> void:
	var at := c + DIRS[d] * (CELL * 0.5 - 0.1) + Vector3(0, up, 0)
	_inst(KIT + "sw_lamp.tscn", parent, "Lamp", _xf(WALL_YAW[d] + PI, at))


## Opening on side [param d] of the cell at [param c]: connector + cap.
func _connector(c: Vector3, d: int, capped := true) -> Marker3D:
	var m := Marker3D.new()
	m.name = "Conn" + "NESW"[d]
	m.transform = _xf(WALL_YAW[d] + PI, c + DIRS[d] * (CELL * 0.5))
	_own(m, _root)
	m.add_to_group(CONNECTOR_GROUP, true)
	if capped:
		_inst(KIT + "sw_cap.tscn", m, "Cap", Transform3D.IDENTITY)
	return m


## A plain corridor cell: floor, ceiling, walls on [param walls], posts on
## corners where two open sides meet.
func _cell(parent: Node, c: Vector3, walls: Array, open: Array) -> void:
	_floor(parent, c)
	_ceiling(parent, c)
	for d: int in walls:
		_wall(parent, c, d)
	for d: int in open:
		var e := (d + 1) % 4
		if open.has(e):
			var corner := DIRS[d] + DIRS[e]
			_post(parent, c, corner.x, corner.z)


# --- shared kit scenes ---------------------------------------------------------


func _save_cap() -> void:
	_root = StaticBody3D.new()
	_root.name = "Cap"
	_root.editor_description = "Seals a sewer chunk opening (child of its Conn marker, inside = +Z). The City Builder hides it and drops it from physics (process_mode disabled) when a chunk joins the opening."
	(_root as StaticBody3D).collision_layer = 1
	(_root as StaticBody3D).collision_mask = 0
	_inst(KIT + "sw_wall.tscn", _root, "Wall", _xf(PI, Vector3(0, 0, 1.91)))
	_box(Vector3(0, 2.0, 0.11), Vector3(CELL, CELL, 0.2), _root)
	_save("kit/sw_cap")


func _omni(parent: Node, at: Vector3, range_m := 6.5, energy := 0.9) -> void:
	var light := OmniLight3D.new()
	light.name = "Light"
	light.position = at
	light.light_color = Color(1, 0.84, 0.58)
	light.light_energy = energy
	light.light_volumetric_fog_energy = 0.15
	light.light_cull_mask = OUTSIDE_LIGHT_MASK
	light.shadow_enabled = false
	light.distance_fade_enabled = true
	light.distance_fade_begin = 30.0
	light.distance_fade_length = 8.0
	light.omni_range = range_m
	light.omni_attenuation = 1.2
	_own(light, parent)


func _save_lamp() -> void:
	_begin("Lamp", "Sewer wall lamp: wallLight fixture on the wall plane (z 0, room on +Z) and one shadowless omni on OUTSIDE_LIGHT_MASK.", false)
	var fixture := _inst(PROPS + "wallLight.glb", _root, "Fixture", _xf(-PI * 0.5, Vector3.ZERO))
	for mi: MeshInstance3D in fixture.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_omni(_root, Vector3(0, 0.1, 0.6))
	_save("kit/sw_lamp")


func _save_ceiling_lamp() -> void:
	_begin("CeilingLamp", "Sewer ceiling lamp: ceilingLight fixture under the ceiling (origin on the ceiling plane) and one shadowless omni on OUTSIDE_LIGHT_MASK.", false)
	_inst(PROPS + "ceilingLight.glb", _root, "Fixture", Transform3D.IDENTITY)
	_omni(_root, Vector3(0, -0.6, 0), 7.0)
	_save("kit/sw_ceiling_lamp")


# --- corridor chunks ------------------------------------------------------------


func _straight(file: String, lamp: bool) -> void:
	_begin(_pascal(file), "Sewer corridor, straight 4 m cell. Openings north / south (Conn markers, -Z out).")
	var mesh := _group("Mesh")
	_cell(mesh, Vector3.ZERO, [1, 3], [0, 2])
	if lamp:
		_lamp(_group("Lamps"), Vector3.ZERO, 3)
	_connector(Vector3.ZERO, 0)
	_connector(Vector3.ZERO, 2)
	_save(file)


func _cell_chunk(file: String, open: Array, walls: Array, lamp_side: int) -> void:
	_begin(_pascal(file), "Sewer corridor cell, open on sides %s (0 north, 1 east, 2 south, 3 west)." % [open])
	var mesh := _group("Mesh")
	_cell(mesh, Vector3.ZERO, walls, open)
	if lamp_side >= 0:
		_lamp(_group("Lamps"), Vector3.ZERO, lamp_side)
	elif open.size() == 4:
		_inst(KIT + "sw_ceiling_lamp.tscn", _group("Lamps"), "Lamp", _xf(0.0, Vector3(0, CEIL_Y, 0)))
	for d: int in open:
		_connector(Vector3.ZERO, d)
	_save(file)


func _dead_end() -> void:
	_begin("CorridorDeadEnd", "Sewer corridor end cell: open north only. A pallet and a crate against the back wall.")
	var mesh := _group("Mesh")
	_cell(mesh, Vector3.ZERO, [1, 2, 3], [0])
	var props := _group("Props")
	_inst(PROPS + "pallet.glb", props, "Pallet", _xf(0.2, Vector3(0.6, 0.0, 1.2)))
	_inst(PROPS + "box.glb", props, "Box", _xf(-0.3, Vector3(-1.1, 0.0, 1.3)))
	var body := _shell_body()
	_box(Vector3(0.6, 0.08, 1.2), Vector3(1.3, 0.16, 1.3), body)
	_box(Vector3(-1.1, 0.3, 1.3), Vector3(0.7, 0.6, 0.7), body)
	_connector(Vector3.ZERO, 0)
	_save("corridor_dead_end")


func _room() -> void:
	_begin("SewerRoom", "Sewer cistern room, 12 x 12 m (3 x 3 cells) with four brick columns. One opening in the middle of each side; origin at the floor centre.")
	var mesh := _group("Mesh")
	for i in range(-1, 2):
		for j in range(-1, 2):
			var c := Vector3(i * CELL, 0, j * CELL)
			_floor(mesh, c, false)
			_ceiling(mesh, c, false)
			var walls: Array = []
			if j == -1 and i != 0:
				walls.append(0)
			if i == 1 and j != 0:
				walls.append(1)
			if j == 1 and i != 0:
				walls.append(2)
			if i == -1 and j != 0:
				walls.append(3)
			for d: int in walls:
				_wall(mesh, c, d)
	_box(Vector3(0, -0.2, 0), Vector3(CELL * 3, 0.4, CELL * 3))
	_box(Vector3(0, CEIL_Y + 0.15, 0), Vector3(CELL * 3, 0.3, CELL * 3))
	# Posts beside each opening (the joining corridor's walls end there).
	for d in 4:
		var c := DIRS[d] * CELL
		var across := DIRS[(d + 1) % 4]
		for s: float in [-1.0, 1.0]:
			var corner := DIRS[d] + across * s
			_post(mesh, c, corner.x, corner.z)
	var cols := _group("Columns")
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var at := Vector3(sx * 2.0, 0, sz * 2.0)
			_inst(KIT + "sw_column.tscn", cols, "Column", _xf(0.0, at))
			_box(at + Vector3(0, 2.0, 0), Vector3(0.74, 4.0, 0.74))
	var lamps := _group("Lamps")
	_lamp(lamps, Vector3(-CELL, 0, -CELL), 0)
	_lamp(lamps, Vector3(CELL, 0, CELL), 2)
	_inst(KIT + "sw_ceiling_lamp.tscn", lamps, "Lamp", _xf(0.0, Vector3(0, CEIL_Y, 0)))
	for d in 4:
		_connector(DIRS[d] * CELL, d)
	_save("sewer_room")


func _stair() -> void:
	_begin("SewerStair", "Sewer stair, 8 m long, 4 m drop: top opening south at floor 0 (Conn top), bottom opening north at floor -4. Steps are stairsStone with one smooth ramp collider; the lower half has a 1.9 m ceiling with a riser to the upper ceiling.")
	var mesh := _group("Mesh")
	var top := Vector3(0, 0, 2)
	var low := Vector3(0, -CELL, -2)
	_inst(KIT + "sw_stairs.tscn", mesh, "Steps", _xf(0.0, Vector3(0, 0, CELL), Vector3(2, 1, 1)))
	for c: Vector3 in [top, low]:
		for d: int in [1, 3]:
			_wall(mesh, Vector3(c.x, -CELL, c.z), d, CELL, false)
			_wall(mesh, Vector3(c.x, 0, c.z), d, CELL, false)
	for d: int in [1, 3]:
		_box(DIRS[d] * (CELL * 0.5) + Vector3(0, 0, 0), Vector3(0.2, CELL * 2, CELL * 2 + 0.2))
	_ceiling(mesh, top)
	# Lower half: ceiling at 1.9, a riser up to the top ceiling (facing up the
	# stairs, where it is seen from), a lintel over the bottom opening down to
	# the lower corridor's ceiling (facing into the stair).
	_inst(KIT + "sw_ceiling.tscn", mesh, "Ceiling", _xf(0.0, Vector3(low.x, 1.9 - CEIL_Y, low.z)))
	_box(Vector3(low.x, 1.9 + 0.15, low.z), Vector3(CELL, 0.3, CELL))
	# (top cell's north wall pulled 0.1 down-stairs so it meets the lower ceiling's edge)
	_wall(mesh, Vector3(top.x, 1.85, top.z - 0.1), 0, CEIL_Y + 0.1 - 1.9, false)
	_box(Vector3(0, (1.9 + CEIL_Y) * 0.5, 0.0), Vector3(CELL, CEIL_Y - 1.9, 0.2))
	_wall(mesh, Vector3(low.x, -0.05, low.z), 0, 1.95, false)
	_box(Vector3(0, (1.9 - 0.05) * 0.5, -CELL), Vector3(CELL, 1.95, 0.2))
	# One smooth ramp under the steps (as BuildingInterior._stair_shapes).
	var ramp := ConvexPolygonShape3D.new()
	var lo := Vector3(0, -CELL, -CELL)
	var hi := Vector3(0, 0, CELL)
	var lip := 0.1
	var flat := (hi.z - lo.z) * lip / (hi.y - lo.y)
	var pts := PackedVector3Array()
	for sx: float in [-1.0, 1.0]:
		var o := Vector3(sx * CELL * 0.5, 0, 0)
		pts.append(lo + o)
		pts.append(lo + o + Vector3.UP * lip)
		pts.append(hi + o - Vector3(0, 0, flat))
		pts.append(hi + o)
		pts.append(Vector3(hi.x, lo.y, hi.z) + o)
	ramp.points = pts
	var shape := CollisionShape3D.new()
	shape.name = "Ramp"
	shape.shape = ramp
	_own(shape, _shell_body())
	_lamp(_group("Lamps"), Vector3(0, -2.0, -2.0), 3, 2.3)
	_connector(top, 2)
	_connector(low, 0)
	_save("sewer_stair")


# --- street entrances --------------------------------------------------------------


func _entrance(kiosk: bool) -> void:
	var file := "entrance_kiosk" if kiosk else "entrance_stairwell"
	_begin("SewerEntranceKiosk" if kiosk else "SewerEntranceStairwell",
		("Street entrance: a brick kiosk with an arch over the stairs" if kiosk
		else "Street entrance: open stairwell with railings and posts")
		+ ". Origin = street level at the top step (walk in from +Z). Flight 8 m down to a landing at -4; Conn at the landing's north end (floor -4). SurfaceHole (group cb_surface_hole, meta hole_size x/z) is the street surface the Roads tab must leave out.")
	var mesh := _group("Shaft")
	_inst(KIT + "sw_stairs.tscn", mesh, "Steps", _xf(0.0, Vector3.ZERO, Vector3(2, 1, 1)))
	for z: float in [-2.0, -6.0]:
		for d: int in [1, 3]:
			_wall(mesh, Vector3(0, -CELL, z), d, CELL, false)
	for d: int in [1, 3]:
		_box(DIRS[d] * (CELL * 0.5) + Vector3(0, -CELL * 0.5, -CELL * 1.5), Vector3(0.2, CELL, CELL * 3 + 0.2))
	var landing := Vector3(0, -CELL, -10)
	_cell(mesh, landing, [1, 3], [])
	# Lintel over the landing mouth, facing the stairs.
	_wall(mesh, Vector3(0, -0.6, -6.0), 0, 0.6, false)
	_box(Vector3(0, -0.3, -8.1), Vector3(CELL, 0.6, 0.2))
	var ramp := ConvexPolygonShape3D.new()
	var lo := Vector3(0, -CELL, -8)
	var hi := Vector3(0, 0, 0)
	var flat := 8.0 * 0.1 / CELL
	var pts := PackedVector3Array()
	for sx: float in [-1.0, 1.0]:
		var o := Vector3(sx * CELL * 0.5, 0, 0)
		pts.append(lo + o)
		pts.append(lo + o + Vector3.UP * 0.1)
		pts.append(hi + o - Vector3(0, 0, flat))
		pts.append(hi + o)
		pts.append(Vector3(hi.x, lo.y, hi.z) + o)
	ramp.points = pts
	var shape := CollisionShape3D.new()
	shape.name = "Ramp"
	shape.shape = ramp
	_own(shape, _shell_body())
	_lamp(_group("Lamps"), landing, 3, 2.3)
	_connector(landing, 0)
	var hole := Node3D.new()
	hole.name = "SurfaceHole"
	hole.position = Vector3(0, 0, -3.95)
	hole.set_meta(&"hole_size", Vector2(3.8, 7.9))
	_own(hole, _root)
	hole.add_to_group(&"cb_surface_hole", true)
	if kiosk:
		_kiosk()
	else:
		_railings()
	_save(file)


func _railings() -> void:
	var street := _group("Street")
	var fence := "res://scenes/world/city/pieces/UrbanFences/Fence_metalfence_both_sides_topbar.tscn"
	var post := "res://scenes/world/city/pieces/UrbanFences/Fence_drystone_column_capped.tscn"
	for sx: float in [-1.0, 1.0]:
		for i in 3:
			_inst(fence, street, "Rail", _xf(PI * 0.5, Vector3(sx * 2.2, 0, -1.25 - 2.7 * i)))
		_inst(post, street, "Post", _xf(0.0, Vector3(sx * 2.2, 0, 0.1)))
		_inst(post, street, "Post", _xf(0.0, Vector3(sx * 2.2, 0, -8.2)))
	_inst(fence, street, "Rail", _xf(0.0, Vector3(-1.0, 0, -8.2)))
	_inst(fence, street, "Rail", _xf(0.0, Vector3(1.0, 0, -8.25)))



func _kiosk() -> void:
	var hut := _group("Kiosk")
	var body := StaticBody3D.new()
	body.name = "KioskBody"
	body.collision_layer = 1
	body.collision_mask = 0
	_own(body, hut)
	for z: float in [-2.0, -6.0]:
		_inst(GEO + "wallBrick.glb", hut, "Wall", _xf(-PI * 0.5, Vector3(-0.1, 0, z)))
		_inst(GEO + "wallBrick.glb", hut, "Wall", _xf(PI * 0.5, Vector3(0.1, 0, z)))
		_inst(GEO + "ceilingPlaster.glb", hut, "Ceiling", _xf(0.0, Vector3(0, 0, z)))
		_inst(GEO + "floorStone.glb", hut, "Roof", _xf(0.0, Vector3(0, 3.95, z), Vector3(1.05, 1, 1.05)))
	_inst(GEO + "wallBrick.glb", hut, "Wall", _xf(PI, Vector3(0, 0, -6.1)))
	_inst(GEO + "archBrick.glb", hut, "Arch", _xf(0.0, Vector3(0, 0, -1.9)))
	for sx: float in [-1.0, 1.0]:
		_box(Vector3(sx * 2.05, 2.0, -4.0), Vector3(0.1, CELL, 8.2), body)
	_box(Vector3(0, 2.0, -8.05), Vector3(CELL + 0.2, CELL, 0.1), body)
	_box(Vector3(0, 4.05, -4.0), Vector3(CELL + 0.2, 0.1, 8.2), body)
	for sx: float in [-1.0, 1.0]:
		_box(Vector3(sx * 1.67, 2.0, 0.05), Vector3(0.66, CELL, 0.1), body)
	_box(Vector3(0, 3.32, 0.05), Vector3(2.68, 1.36, 0.1), body)
	_inst(KIT + "sw_lamp.tscn", hut, "Lamp", _xf(0.0, Vector3(1.55, 2.9, 0.1)))


# --- venues ---------------------------------------------------------------------


## A corridor cell joining a venue's doorway to the module grid: open on
## [param into] (the venue side) and [param out] (Conn).
func _adapter(c: Vector3, out: int, walls: Array) -> void:
	var mesh := _group("Adapter")
	_cell(mesh, c, walls, [])
	_connector(c, out)


## Kit wall face on side [param d] (north or south) of the cell at [param c]
## with a [param top] m tall doorway from x [param x0] to [param x1] (world x).
## [param inside] adds the same faces turned round, 5 mm further in, so the
## doorway wall also shows from the venue looking back at the door.
func _door_face(c: Vector3, d: int, x0: float, x1: float, top := 2.36, inside := false) -> void:
	var face := _group("Facade")
	var lo := c.x - CELL * 0.5
	var hi := c.x + CELL * 0.5
	var parts := [[lo, x0, 0.0, CELL], [x1, hi, 0.0, CELL], [x0, x1, top, CELL]]
	for part: Array in parts:
		var w: float = part[1] - part[0]
		var h: float = part[3] - part[2]
		_inst(KIT + "sw_wall.tscn", face, "Face", Transform3D(Basis(Vector3.UP, WALL_YAW[d]).scaled_local(Vector3(w / CELL, h / CELL, 1)),
			Vector3((part[0] + part[1]) * 0.5, part[2], c.z)))
	if not inside:
		return
	var back := c + DIRS[d] * (CELL - 0.2 + 0.005)
	for part: Array in parts:
		var w: float = part[1] - part[0]
		var h: float = part[3] - part[2]
		_inst(KIT + "sw_wall.tscn", face, "FaceInside", Transform3D(Basis(Vector3.UP, WALL_YAW[d] + PI).scaled_local(Vector3(w / CELL, h / CELL, 1)),
			Vector3((part[0] + part[1]) * 0.5, part[2], back.z)))


func _venue_black_market() -> void:
	_begin("VenueBlackMarket", "The old sewer black market room (scenes/world/underground/black_market.tscn, cleared out: the market moved to scenes/world/buildings/black_market_building.tscn) with a 4 m corridor cell on its antechamber mouth. Conn at x -4 (west). Brick fills close the 7.2 m mouth down to the 4 m corridor.")
	_inst("res://scenes/world/underground/black_market.tscn", _root, "OldMarket", Transform3D.IDENTITY)
	_root.set_meta(&"cb_bounds", AABB(Vector3(-4, -0.6, -7.2), Vector3(51.2, 4.2, 14.4)))
	var c := Vector3(-2, 0, 0)
	_adapter(c, 3, [0, 2])
	var mesh := _group("Fill")
	# Mouth fills at x 0 facing the antechamber (east), z 1.9..3.7 each side.
	for sz: float in [-1.0, 1.0]:
		var at := Vector3(1.9, 0, sz * 2.8)
		_inst(KIT + "sw_wall.tscn", mesh, "Fill", _xf(-PI * 0.5, at, Vector3(1.8 / CELL, 3.4 / CELL, 1)))
		_box(Vector3(-0.1, 1.7, sz * 2.8), Vector3(0.2, 3.4, 1.8))
	# Lintel over the mouth, facing the corridor (west): ante ceiling 3.3.
	_inst(KIT + "sw_wall.tscn", mesh, "Lintel", _xf(PI * 0.5, Vector3(-1.9, 3.3, 0), Vector3(1, 0.7 / CELL, 1)))
	_box(Vector3(0.1, 3.65, 0), Vector3(0.2, 0.7, CELL))
	_save("venue_black_market")


func _venue_casino() -> void:
	_begin("VenueCasino", "Lucky 14 (scenes/world/underground/casino.tscn, unchanged) with its service door B-14 (sewer_door.tscn, as CasinoDoor in underground.tscn) and a 4 m corridor cell in front of it. Conn at (6, 0, -4), north. The casino's shell reaches y +4.2: place it at floor -8 or deeper under a street.")
	_inst("res://scenes/world/underground/casino.tscn", _root, "Casino", Transform3D.IDENTITY)
	_root.set_meta(&"cb_bounds", AABB(Vector3(0, -0.2, -4), Vector3(28, 4.4, 36)))
	var door := _inst("res://scenes/world/underground/sewer_door.tscn", _root, "CasinoDoor", _xf(0.0, Vector3(5.38, 0, -0.1)))
	door.set("display_name", "Lucky 14")
	_adapter(Vector3(6, 0, -2), 0, [1, 3])
	# The casino's walls show only while its interior is active: a face round
	# the doorway, seen from the corridor.
	_door_face(Vector3(6, 0, -2), 2, 5.38, 6.62, 2.36, true)
	_save("venue_casino")


func _venue_stash() -> void:
	_begin("VenueSewerStash", "The Sewer Stash heist flat (scenes/world/underground/sewer_stash.tscn, unchanged) with its locked StashDoor (heist_site_id sewer_stash, lockpick only, as in underground.tscn) and a 4 m corridor cell in front. Conn at (2, 0, 4), south. One per map: the heist finds its site by id.")
	_inst("res://scenes/world/underground/sewer_stash.tscn", _root, "SewerStash", Transform3D.IDENTITY)
	_root.set_meta(&"cb_bounds", AABB(Vector3(0, -0.2, -12), Vector3(20, 4.2, 16)))
	var door := _inst("res://scenes/world/underground/sewer_door.tscn", _root, "StashDoor", _xf(0.0, Vector3(1.38, 0, 0.1)))
	door.set("start_locked", true)
	door.set("lockpick_only", true)
	door.set("heist_site_id", &"sewer_stash")
	_adapter(Vector3(2, 0, 2), 2, [1, 3])
	# The stash's kit walls only show from inside: a face round its doorway.
	_door_face(Vector3(2, 0, 2), 0, 1.38, 2.62, 2.36, true)
	_box(Vector3(2, 3.6, 0.0), Vector3(CELL, 0.8, 0.2))
	_save("venue_sewer_stash")


## The Gardener's flat, lifted out of scenes/world/underground/underground.tscn
## (the old map's sewer, left unchanged): its Flat furniture, grow room and
## lights, GardenerDoor and TheGardener (archetype gardener, pinned at his
## counter), under `Layout`, which shifts the underpass coordinates so the
## doorway's corridor face sits on the origin. The flat's walls are the
## UndergroundFlat mesh; its collision is that mesh as a trimesh (the faces the
## old shell shape had for it). A 4 m corridor cell in front, Conn at
## (0, 0, -4), north. Rebuilding picks up edits made to the flat in
## underground.tscn.
func _venue_gardener() -> void:
	const UNDERGROUND := "res://scenes/world/underground/underground.tscn"
	const FLAT_MESH := "res://assets/Neighborhood/Meshes/UndergroundFlat.res"
	## underground.tscn point that becomes the venue origin: the middle of the
	## flat's doorway (x -51.15..-49.85) on its corridor face (z 62.1), floor -4.
	const DOOR_MID := Vector3(-50.5, -4.0, 62.1)
	_begin("VenueGardener", "The Gardener's flat (built from Flat, GardenerDoor and TheGardener in scenes/world/underground/underground.tscn, which stays unchanged; rebuild with chunk_builder.gd -- --only=venue_gardener after editing those) with a 4 m corridor cell on its door. Conn at (0, 0, -4), north. Flat ceiling 3.3 m; one per map (the story's See the Gardener finds him by archetype).")
	_root.set_meta(&"cb_bounds", AABB(Vector3(-11.7, -0.2, -4), Vector3(22.4, 4.2, 20.1)))
	var source := (load(UNDERGROUND) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	var layout := _group("Layout")
	layout.position = -DOOR_MID
	var shell := MeshInstance3D.new()
	shell.name = "Shell"
	shell.mesh = load(FLAT_MESH) as Mesh
	_own(shell, layout)
	var body := StaticBody3D.new()
	body.name = "ShellBody"
	body.collision_layer = 1
	body.collision_mask = 0
	_own(body, layout)
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	shape.shape = shell.mesh.create_trimesh_shape()
	_own(shape, body)
	for path: String in ["Flat", "GardenerDoor", "TheGardener"]:
		var node := source.get_node(path)
		var owned := _owned_by(node, source)
		for n: Node in owned:
			n.owner = null
		node.get_parent().remove_child(node)
		layout.add_child(node)
		for n: Node in owned:
			n.owner = _root
		if path == "GardenerDoor":
			# Keeps its wider leaf (the Door_Zakaria override in underground.tscn).
			_root.set_editable_instance(node, true)
	source.free()
	_adapter(Vector3(0, 0, -2), 0, [1, 3])
	_door_face(Vector3(0, 0, -2), 2, -0.65, 0.65, 2.4)
	# The flat's wall stops at its 3.3 m ceiling: close the cell above it.
	_box(Vector3(0, 3.65, 0.05), Vector3(CELL, 0.7, 0.1))
	_save("venue_gardener")


## [param node] and everything under it that [param from] owns (not the
## insides of nested scene instances, which keep their own owners).
func _owned_by(node: Node, from: Node) -> Array[Node]:
	var out: Array[Node] = []
	if node.owner == from:
		out.append(node)
	for child: Node in node.get_children():
		out.append_array(_owned_by(child, from))
	return out


func _pascal(file: String) -> String:
	return file.to_pascal_case()
