extends SceneTree

## Checks the Sewers tab without the editor: every chunk's connectors (count,
## facing, on the 4 m grid, capped), then lays a small layout through the
## real tool code with a stand-in CBContext (entrance -> straight -> run with
## a corner -> a run that meets it as a T -> a crossing run -> room -> stair
## down -> straight on the lower floor) and asserts the openings line up,
## joined caps are open, free ones sealed, the floors and ceilings are solid
## and the cap state survives a save.
##
##   godot --headless --path . --script res://addons/city_builder/sewers/sewers_check.gd
##
## Windowed with `-- --stills=<abs dir>` it also renders the layout under a
## test street (0.3 m slabs; the sewer ceilings sit lower, so nothing is
## hidden from below; magenta
## background: any magenta pixel in an inside shot is a hole to the sky) to
## <dir>/sewers_*.png and prints the magenta pixel count of each inside shot.

const Logic := preload("res://addons/city_builder/sewers/sewer_logic.gd")
const Tool := preload("res://addons/city_builder/sewers/sewers_tool.gd")
const EXPECTED := {
	&"straight": 2, &"straight_lamp": 2, &"corner": 2, &"t": 3, &"cross": 4, &"dead_end": 1,
	&"room": 4, &"stair": 2, &"stairwell": 1, &"kiosk": 1,
	&"black_market": 1, &"casino": 1, &"sewer_stash": 1, &"gardener": 1,
}


class FakeCtx extends CBContext:
	var root: Node3D
	var cat: Node3D
	var last_highlight: Variant = null

	func edited_root() -> Node:
		return root

	func map_root() -> Node3D:
		return root

	func category(_name: StringName) -> Node3D:
		return cat

	func raycast(_camera: Camera3D, _mouse: Vector2, _exclude = null) -> Dictionary:
		return {}

	func highlight(target) -> void:
		last_highlight = target

	func placed_root_of(_node: Node) -> Node3D:
		return null


var _fails := 0
var _checks := 0
var _stills := ""
var _tool: Tool
var _venues: Array = []
var _ctx: FakeCtx


func _init() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--stills="):
			_stills = arg.trim_prefix("--stills=")
	_run.call_deferred()


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("FAIL ", what)


func _run() -> void:
	_check_chunks()
	_check_run_logic()
	await _check_layout()
	print("sewers_check: %d checks, %d failed" % [_checks, _fails])
	quit(1 if _fails > 0 else 0)


# --- chunks ---------------------------------------------------------------------------


func _check_chunks() -> void:
	for item: Dictionary in Logic.ITEMS:
		var path := Logic.path_of(item["id"])
		var scene := load(path) as PackedScene
		_ok(scene != null, "%s loads" % path)
		if scene == null:
			continue
		var conns := Logic.scene_connectors(path)
		_ok(conns.size() == EXPECTED[item["id"]], "%s has %d connectors (%d)" % [item["id"], EXPECTED[item["id"]], conns.size()])
		var node := scene.instantiate() as Node3D
		var markers := Logic.node_connectors(node)
		var box := Logic.scene_aabb(path)
		for m: Marker3D in markers:
			var xf := Logic._to_root(m, node)
			var out := -xf.basis.z
			_ok(absf(out.y) < 0.001 and (absf(absf(out.x) - 1.0) < 0.001 or absf(absf(out.z) - 1.0) < 0.001),
				"%s %s faces along a grid axis" % [item["id"], m.name])
			_ok(xf.basis.y.is_equal_approx(Vector3.UP), "%s %s is upright" % [item["id"], m.name])
			_ok(Logic.cap_of(m) != null and Logic.cap_of(m).visible, "%s %s carries a sealed Cap" % [item["id"], m.name])
			var from_centre := xf.origin - box.get_center()
			from_centre.y = 0.0
			_ok(from_centre.dot(Logic.out_dir(xf)) > 0.5, "%s %s points out of the piece" % [item["id"], m.name])
		node.free()
		# On the grid at every turn, from an off-grid drop point.
		for k in 4:
			var xf := Logic.grid_snap(Transform3D(Logic.yaw_basis(k), Vector3(7.3, -8.0, -5.1)), conns)
			for c: Transform3D in conns:
				var w := xf * c
				var o := Logic.out_dir(w)
				var along := w.origin.x if absf(o.x) > 0.5 else w.origin.z
				var across := w.origin.z if absf(o.x) > 0.5 else w.origin.x
				_ok(is_zero_approx(fposmod(along + 0.001, 4.0) - 0.001), "%s turn %d connector along-axis %.2f on a 4 m line" % [item["id"], k, along])
				_ok(absf(fposmod(across, 4.0) - 2.0) < 0.001, "%s turn %d connector across-axis %.2f mid-cell" % [item["id"], k, across])
				_ok(absf(fposmod(w.origin.y, 4.0)) < 0.001 or absf(fposmod(w.origin.y, 4.0) - 4.0) < 0.001,
					"%s turn %d connector height %.2f on a 4 m floor" % [item["id"], k, w.origin.y])


func _check_run_logic() -> void:
	for id: StringName in Logic.RUN_BASE:
		for k in 4:
			var mask := Logic.rotate_mask(Logic.RUN_BASE[id], k)
			var pick := Logic.piece_for_mask(mask, id == &"straight_lamp")
			_ok(not pick.is_empty() and Logic.RUN_BASE[pick[0]] == Logic.RUN_BASE[id], "mask %d picks a %s" % [mask, id])
			# The scene's connectors agree with the table.
			var world: Array[Transform3D] = []
			for c: Transform3D in Logic.scene_connectors(Logic.path_of(id)):
				world.append(Transform3D(Logic.yaw_basis(k), Vector3.ZERO) * c)
			_ok(Logic.mask_of(world) == mask, "%s turned %d opens mask %d (%d)" % [id, k, mask, Logic.mask_of(world)])
	var cells := Logic.run_cells(Vector2i(0, 0), Vector2i(2, -3))
	_ok(cells.size() == 6 and cells[3] == Vector2i(0, -3) and cells[5] == Vector2i(2, -3), "run goes the long way first: %s" % [cells])


# --- layout -----------------------------------------------------------------------------


func _arm(id: StringName) -> void:
	for i in Logic.ITEMS.size():
		if Logic.ITEMS[i]["id"] == id:
			_tool._arm(i)
			return


func _place(id: StringName, aim: Vector3, turns := 0, expect_snap := true) -> Node3D:
	_arm(id)
	_tool._turns = turns
	_tool._place_ghost(aim)
	_ok(_tool._snap.is_empty() != expect_snap, "%s at %s %s" % [id, aim, "snaps to an opening" if expect_snap else "lands on the grid"])
	var before := _ctx.cat.get_child_count()
	_tool._place_one()
	_ok(_ctx.cat.get_child_count() == before + 1, "%s placed" % id)
	return _ctx.cat.get_child(_ctx.cat.get_child_count() - 1) as Node3D


## A drag from the free opening nearest [param grab] (or the cell under it)
## to the cell under [param to].
func _drag(grab: Vector3, to: Vector3, depth: float) -> int:
	_arm(&"straight")
	_tool._depth_index = Logic.DEPTHS.find(depth)
	_tool._place_ghost(grab)
	_tool._on_press(null, Vector2.ZERO)
	_tool._drag_moved = true
	_tool._update_run(Logic.cell_of(to))
	var n := _tool._plan.size()
	_tool._on_release(null)
	return n


func _piece_at(cell: Vector2i, depth: float) -> Node3D:
	for p: Node3D in _tool._pieces():
		if Logic.is_run_path(p.scene_file_path) and Logic.cell_of(p.global_position) == cell \
				and absf(p.global_position.y - depth) < 0.1:
			return p
	return null


func _mask(piece: Node3D) -> int:
	var world: Array[Transform3D] = []
	for m: Marker3D in Logic.node_connectors(piece):
		world.append(m.global_transform)
	return Logic.mask_of(world)


func _check_layout() -> void:
	var scene_root := Node3D.new()
	scene_root.name = "Map"
	root.add_child(scene_root)
	var cat := Node3D.new()
	cat.name = "Sewers"
	scene_root.add_child(cat)
	cat.owner = scene_root
	_ctx = FakeCtx.new()
	_ctx.root = scene_root
	_ctx.cat = cat
	_ctx.undo = null
	_tool = Tool.new()
	_tool.ctx = _ctx

	# Entrance from the street, a straight on its landing.
	var gate := _place(&"stairwell", Vector3(2.4, 0, 0.7), 0, false)
	_ok(gate.global_position.is_equal_approx(Vector3(2, 0, 0)), "stairwell on the grid at %s" % gate.global_position)
	var first := _place(&"straight", Vector3(2.5, -4, -13.5))
	_ok(first.global_position.is_equal_approx(Vector3(2, -4, -14)), "straight joins the landing at %s" % first.global_position)
	_ok(_ctx.last_highlight is Array and (_ctx.last_highlight as Array).size() == 5 and (_ctx.last_highlight as Array)[0] == (_ctx.last_highlight as Array)[4], "the snapped opening is highlighted (closed outline)")
	# Run north 3 cells then east 2: a corner at (0, -8).
	var n := _drag(Vector3(2.2, -4, -16.6), Vector3(10, -4, -30), -4.0)
	_ok(n == 6, "first run lays 6 pieces (%d)" % n)
	var corner := _piece_at(Vector2i(0, -8), -4.0)
	_ok(corner != null and corner.scene_file_path == Logic.path_of(&"corner") and _mask(corner) == 6,
		"corner at (0,-8) opens south + east (%s)" % [_mask(corner) if corner else -1])
	# A run from the east that ends on the corridor's side: a T.
	n = _drag(Vector3(14, -4, -22), Vector3(2, -4, -22), -4.0)
	var tee := _piece_at(Vector2i(0, -6), -4.0)
	_ok(tee != null and tee.scene_file_path == Logic.path_of(&"t") and _mask(tee) == 7, "T at (0,-6) opens N S E (%s)" % [_mask(tee) if tee else -1])
	# A run straight across the corridor: a crossing.
	n = _drag(Vector3(-6, -4, -26), Vector3(6, -4, -26), -4.0)
	var cross := _piece_at(Vector2i(0, -7), -4.0)
	_ok(cross != null and cross.scene_file_path == Logic.path_of(&"cross"), "crossing at (0,-7)")
	# The cistern room on the T run's east end, a stair down off the first
	# run's east end and a straight on the lower floor.
	var room := _place(&"room", Vector3(22.4, -4, -22.4))
	_ok(room.global_position.is_equal_approx(Vector3(22, -4, -22)), "room joins the T run at %s" % room.global_position)
	var stair := _place(&"stair", Vector3(17, -4, -30), 1)
	_ok(absf(stair.global_position.y + 4.0) < 0.01, "stair top on floor -4 at %s" % stair.global_position)
	var low := _place(&"straight_lamp", Vector3(23, -8, -30), 1)
	_ok(absf(low.global_position.y + 8.0) < 0.01, "straight below the stair on floor -8 at %s" % low.global_position)

	# Venues on floor -8 away from the rest, each with a straight on its door.
	for v: Array in [[&"black_market", Vector3(102, -8, 60), Vector3(-6, 0, 0), 1],
			[&"casino", Vector3(100, -8, 100), Vector3(6, 0, -6), 0],
			[&"sewer_stash", Vector3(100, -8, 150), Vector3(2, 0, 6), 0],
			[&"gardener", Vector3(102, -8, 200), Vector3(0, 0, -6), 0]]:
		var venue := _place(v[0], v[1], 0, false)
		var joint := _place(&"straight", venue.global_transform * (v[2] as Vector3) + Vector3(0.3, 0, 0.3), v[3])
		_venues.append([venue, joint])
		_ok(venue.get(&"joined") == PackedStringArray(Logic.node_connectors(venue).map(func(m: Node) -> String: return String(m.name))),
			"%s door joined to its corridor (%s)" % [v[0], venue.get(&"joined")])

	# Every opening: joined ones line up and are open, the rest sealed.
	var conns: Array = []
	var caps: Array = []
	for piece: Node3D in _tool._pieces():
		for m: Marker3D in Logic.node_connectors(piece):
			conns.append({"id": piece.get_instance_id(), "xform": m.global_transform})
			caps.append(Logic.cap_of(m))
	var joined := Logic.joined(conns)
	var open_count := 0
	for i in conns.size():
		var cap: Node3D = caps[i]
		var is_joined := joined.has(i)
		open_count += 1 if is_joined else 0
		_ok(cap.visible != is_joined and (cap.process_mode == Node.PROCESS_MODE_DISABLED) == is_joined,
			"cap at %s %s" % [(conns[i]["xform"] as Transform3D).origin, "open (joined)" if is_joined else "sealed (free)"])
	print("layout: %d pieces, %d openings, %d joined" % [_tool._pieces().size(), conns.size(), open_count])
	for piece: Node3D in _tool._pieces():
		print("  %s at %s turn %d joined %s" % [piece.name, piece.global_position,
			roundi(rad_to_deg(piece.global_basis.get_euler().y)), piece.get(&"joined")])
	_ok(_tool._pieces().size() == 25, "layout has its 25 pieces (%d)" % _tool._pieces().size())

	# Remove a straight: both neighbours seal again; removing the gate's
	# straight seals the landing.
	var before := _tool._pieces().size()
	_tool._commit("Remove", [], [first])
	_ok(_tool._pieces().size() == before - 1, "RMB removal takes the piece out")
	var gate_cap := Logic.cap_of(Logic.node_connectors(gate)[0])
	_ok(gate_cap.visible and gate_cap.process_mode != Node.PROCESS_MODE_DISABLED, "landing sealed again after its straight went")
	first = _place(&"straight", Vector3(2.5, -4, -13.5))
	_ok(not Logic.cap_of(Logic.node_connectors(gate)[0]).visible, "landing open again")

	# Physics: floors under every run cell, ceilings over them, joined
	# openings walkable, free ones sealed.
	await physics_frame
	await physics_frame
	var space := scene_root.get_world_3d().direct_space_state
	for piece: Node3D in _tool._pieces():
		if not Logic.is_run_path(piece.scene_file_path):
			continue
		var c := piece.global_position
		var down := _ray(space, c + Vector3(0.7, 1.5, 0.7), c + Vector3(0.7, -1.0, 0.7))
		_ok(not down.is_empty() and absf((down["position"] as Vector3).y - c.y) < 0.05, "floor under %s" % piece.name)
		var up := _ray(space, c + Vector3(0.7, 1.5, 0.7), c + Vector3(0.7, 6.0, 0.7))
		_ok(not up.is_empty() and (up["position"] as Vector3).y < c.y + 4.3, "ceiling over %s" % piece.name)
	for i in conns.size():
		var t: Transform3D = conns[i]["xform"]
		if not is_instance_valid(caps[i]):
			continue
		var o := Logic.out_dir(t)
		var hit := _ray(space, t.origin + Vector3.UP * 1.5 - o * 1.0, t.origin + Vector3.UP * 1.5 + o * 1.0)
		var is_open := not (caps[i] as Node3D).visible
		_ok(hit.is_empty() == is_open, "opening at %s is %s" % [t.origin, "walkable" if is_open else "sealed"])
	# Head room on the stair and down the stairwell.
	for z: float in [3.5, 1.0, -1.0, -3.5]:
		var p := stair.global_transform * Vector3(0, 0, z)
		var floor_hit := _ray(space, p + Vector3.UP * 1.5, p + Vector3.DOWN * 6.0)
		var at: Vector3 = floor_hit.get("position", p)
		var roof := _ray(space, at + Vector3.UP * 0.2, at + Vector3.UP * 3.0)
		_ok(roof.is_empty(), "stair head room 2.8 m at local z %.1f" % z)

	# The Gardener's flat: him pinned on its floor, the doorway framed by its
	# wall, the cell closed above the flat's 3.3 m wall, floor and ceiling inside.
	for v: Array in _venues:
		var venue := v[0] as Node3D
		if not venue.scene_file_path.ends_with("venue_gardener.tscn"):
			continue
		var gardener: Node3D = null
		for node: Node in venue.find_children("*", "", true, false):
			if node.get(&"archetype") == &"gardener":
				gardener = node as Node3D
		_ok(gardener != null and bool(gardener.get(&"pinned")), "the gardener venue carries the pinned Gardener")
		if gardener != null:
			var stand := _ray(space, gardener.global_position + Vector3.UP * 1.5, gardener.global_position + Vector3.DOWN * 1.5)
			_ok(not stand.is_empty() and absf((stand["position"] as Vector3).y - venue.global_position.y) < 0.1,
				"the Gardener stands on the flat's floor")
		_ok(venue.get_node_or_null(^"Layout/GardenerDoor") != null, "the gardener venue has its door")
		var at := func(x: float, y: float, z: float) -> Vector3: return venue.global_transform * Vector3(x, y, z)
		for x: float in [-1.2, 1.2]:
			_ok(not _ray(space, at.call(x, 1.2, -1.0), at.call(x, 1.2, 1.0)).is_empty(), "gardener doorway framed at x %.1f" % x)
		for y: float in [2.9, 3.7]:
			_ok(not _ray(space, at.call(0.0, y, -1.0), at.call(0.0, y, 1.0)).is_empty(), "gardener wall closed above the door at %.1f m" % y)
		var inside := _ray(space, at.call(0.0, 1.5, 3.0), at.call(0.0, -1.0, 3.0))
		var roof := _ray(space, at.call(0.0, 1.5, 3.0), at.call(0.0, 6.0, 3.0))
		_ok(not inside.is_empty() and not roof.is_empty() and (roof["position"] as Vector3).y < venue.global_position.y + 3.5,
			"floor and ceiling inside the gardener's flat")

	# Save: the opened caps survive packing.
	var packed := PackedScene.new()
	_ok(packed.pack(scene_root) == OK, "layout packs")
	var copy := packed.instantiate() as Node3D
	copy.position = Vector3(0, -200, 0)
	root.add_child(copy)
	var opened := 0
	for m: Marker3D in Logic.node_connectors(copy):
		if Logic.cap_of(m) != null and not Logic.cap_of(m).visible:
			opened += 1
	_ok(opened == open_count, "packed layout keeps %d open caps (%d)" % [open_count, opened])
	copy.free()

	if not _stills.is_empty():
		await _render(scene_root, gate)


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	return space.intersect_ray(q)


# --- stills ---------------------------------------------------------------------------------


func _render(scene_root: Node3D, gate: Node3D) -> void:
	DirAccess.make_dir_recursive_absolute(_stills)
	root.size = Vector2i(1600, 900)
	_tool._disarm()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(1, 0, 1)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.45, 0.5, 0.6)
	env.ambient_light_energy = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	scene_root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 35, 0)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	scene_root.add_child(sun)
	# Test street (not part of the tool): slabs round the stairwell hole.
	var street := Node3D.new()
	scene_root.add_child(street)
	var hole: Node3D = gate.get_node("SurfaceHole")
	var hs: Vector2 = hole.get_meta(&"hole_size")
	var hc := hole.global_position
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.32, 0.32, 0.34)
	for r: Rect2 in [Rect2(-60, -80, 60 + hc.x - hs.x * 0.5, 300), Rect2(hc.x + hs.x * 0.5, -80, 200, 300),
			Rect2(hc.x - hs.x * 0.5, -80, hs.x, 80 + hc.z - hs.y * 0.5), Rect2(hc.x - hs.x * 0.5, hc.z + hs.y * 0.5, hs.x, 200)]:
		var slab := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(r.size.x, 0.3, r.size.y)
		pm.material = mat
		slab.mesh = pm
		slab.position = Vector3(r.position.x + r.size.x * 0.5, -0.15, r.position.y + r.size.y * 0.5)
		street.add_child(slab)
	var cam := Camera3D.new()
	cam.fov = 70.0
	cam.near = 0.05
	cam.far = 500.0
	scene_root.add_child(cam)
	cam.make_current()
	await _shoot(cam, "sewers_landing", Vector3(2, -2.3, -11.5), Vector3(2, -2.0, -2), false)
	var inside := [
		["sewers_landing_back", Vector3(2, -2.3, -8.5), Vector3(2, -2.0, -20)],
		["sewers_corridor", Vector3(2, -2.3, -15), Vector3(2, -1.5, -40)],
		["sewers_corner", Vector3(2.5, -2.3, -26), Vector3(9, -2.4, -31)],
		["sewers_tee", Vector3(10, -2.3, -22), Vector3(0, -1.6, -22)],
		["sewers_cross", Vector3(-6, -2.3, -26), Vector3(4, -1.4, -26)],
		["sewers_room", Vector3(17, -2.3, -22), Vector3(26, -1.2, -22)],
		["sewers_stair", Vector3(12.8, -2.3, -30), Vector3(22, -6.5, -30)],
		["sewers_stair_up", Vector3(23, -6.3, -30), Vector3(13, -2.0, -30)],
	]
	for v: Array in _venues:
		var at: Transform3D = (v[1] as Node3D).global_transform
		var door := (v[0] as Node3D).global_transform * Logic.scene_connectors((v[0] as Node3D).scene_file_path)[0]
		var into := -Logic.out_dir(door)
		inside.append(["sewers_venue_" + String((v[0] as Node3D).name).to_snake_case(),
			door.origin - into * 3.5 + Vector3.UP * 1.7, door.origin + into * 4.0 + Vector3.UP * 1.4])
		inside.append(["sewers_venue_" + String((v[0] as Node3D).name).to_snake_case() + "_back",
			door.origin + into * 2.5 + Vector3.UP * 1.7, door.origin - into * 6.0 + Vector3.UP * 1.6])
		if (v[0] as Node3D).scene_file_path.ends_with("venue_gardener.tscn"):
			# Inside the flat, just past the door, toward the Gardener's counter.
			var xf := (v[0] as Node3D).global_transform
			inside.append(["sewers_venue_gardener_inside", xf * Vector3(1.6, 1.6, 0.8), xf * Vector3(-2.7, 1.1, 3.6)])
	for shot: Array in inside:
		var count := await _shoot(cam, shot[0], shot[1], shot[2], true)
		print("still %s magenta pixels: %d" % [shot[0], count])
		_ok(count < 40, "no sky in %s (%d magenta pixels)" % [shot[0], count])
	street.visible = true
	await _shoot(cam, "sewers_street", Vector3(7.5, 3.2, 5.5), Vector3(2, -0.8, -4), false)
	await _shoot(cam, "sewers_street_kiosk", Vector3(7.5, 3.2, 5.5), Vector3(2, -0.8, -4), false, &"kiosk", gate)
	# From above with the street and the sun's shadows off: the ceilings are
	# one-sided, so this looks down into every piece.
	street.visible = false
	sun.shadow_enabled = false
	await _shoot(cam, "sewers_above", Vector3(9, 26, -8), Vector3(9, -4, -22), false)


func _shoot(cam: Camera3D, name: String, eye: Vector3, aim: Vector3, count_magenta: bool,
		swap: StringName = &"", gate: Node3D = null) -> int:
	var kiosk: Node3D = null
	if swap == &"kiosk":
		kiosk = (load(Logic.path_of(&"kiosk")) as PackedScene).instantiate() as Node3D
		gate.add_sibling(kiosk)
		kiosk.global_transform = gate.global_transform
		gate.visible = false
	cam.global_position = eye
	cam.look_at(aim, Vector3.UP)
	for i in 20:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(_stills.path_join(name + ".png"))
	print("still ", _stills.path_join(name + ".png"))
	if kiosk != null:
		kiosk.queue_free()
		gate.visible = true
	if not count_magenta:
		return 0
	var n := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			var c := img.get_pixel(x, y)
			if c.r > 0.85 and c.b > 0.85 and c.g < 0.25:
				n += 1
	return n
