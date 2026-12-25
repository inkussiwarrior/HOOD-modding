@tool
extends CBTool

## City Builder > Sewers: corridor chunks, rooms, stairs, street entrances and
## the underground venues (scenes/world/sewers/). Pieces snap opening to
## opening through their `cb_connector` markers; a drag lays a corridor run
## (straights, corners, and a T or crossing where it meets a corridor).
## Openings nobody joins stay sealed by their `Cap`; the tab lists the joined
## openings in each chunk's SewerChunk.joined (both sides) when two openings
## meet and takes them out again when a piece goes.
##
## LMB place / drag a run (corridor pieces), RMB tap remove, E / Q turn 90
## (clockwise / counter-clockwise), Alt+Wheel depth, Esc drop (plain Wheel
## stays the editor's zoom). Placement maths: sewer_logic.gd.

const Logic := preload("res://addons/city_builder/sewers/sewer_logic.gd")
const CATEGORY := &"Sewers"
const TAP_PIXELS := 6.0
const GHOST_ALPHA := 0.45

var _list: ItemList
var _depth_pick: OptionButton
var _lamps_box: CheckBox
var _status: Label
var _armed := -1
var _turns := 0
var _depth_index := 0
var _ghost: Node3D
var _ghost_xf := Transform3D.IDENTITY
var _snap := {}
var _free: Array = []
var _free_dirty := true
## Sewers child count the free-connector cache was built for (hand deletes in
## the scene tree change it).
var _free_count := -1
var _drag := false
var _drag_from := Vector2i.ZERO
var _drag_depth := 0.0
var _drag_moved := false
var _drag_press := Vector2.ZERO
var _plan: Array[Dictionary] = []
var _plan_ghosts: Array[Node3D] = []
var _rmb_at := Vector2(-1, -1)
var _mouse := Vector2.ZERO


func get_title() -> String:
	return "Sewers"


func build_panel(parent: Control) -> void:
	var box := VBoxContainer.new()
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	var row := HBoxContainer.new()
	box.add_child(row)
	var label := Label.new()
	label.text = "Sewer floor"
	row.add_child(label)
	_depth_pick = OptionButton.new()
	for d: float in Logic.DEPTHS:
		_depth_pick.add_item("y %d" % int(d))
	_depth_pick.item_selected.connect(func(i: int) -> void: _set_depth(i))
	_depth_pick.tooltip_text = "Floor height new corridors go in at (Alt+Wheel). A stair piece links two floors 4 m apart. Pieces that snap to an opening take its height."
	row.add_child(_depth_pick)
	_lamps_box = CheckBox.new()
	_lamps_box.text = "Lamps in runs"
	_lamps_box.button_pressed = true
	_lamps_box.tooltip_text = "Dragged corridor runs put a wall lamp on every other straight."
	box.add_child(_lamps_box)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# A vertical list (icon + name per row): keeps the dock narrow.
	var scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	_list.custom_minimum_size = Vector2(0, 160 * scale)
	_list.max_columns = 1
	_list.icon_mode = ItemList.ICON_MODE_LEFT
	_list.fixed_icon_size = Vector2i(Vector2(40, 40) * scale)
	_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	box.add_child(_list)
	for item: Dictionary in Logic.ITEMS:
		var i := _list.add_item(String(item["name"]))
		_list.set_item_tooltip(i, "%s\n%s" % [item["name"], Logic.DIR + String(item["file"]) + ".tscn"])
	_list.item_selected.connect(_arm)
	var seal := Button.new()
	seal.text = "Reseal openings"
	seal.tooltip_text = "Recheck every sewer piece: openings that meet another piece open, the rest get their cap back (after hand edits in the scene tree)."
	seal.pressed.connect(func() -> void: _commit("Reseal sewer openings", [], []))
	box.add_child(seal)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.text = "LMB place, drag a corridor piece to lay a run. RMB tap removes. E / Q turn 90. Alt+Wheel floor. Esc drops the piece."
	box.add_child(_status)
	_queue_thumbnails()


func activate() -> void:
	_free_dirty = true


func deactivate() -> void:
	_disarm()


func cleanup() -> void:
	_disarm()


func _queue_thumbnails() -> void:
	if not Engine.is_editor_hint():
		return
	var previewer := EditorInterface.get_resource_previewer()
	for i in Logic.ITEMS.size():
		var path := Logic.DIR + String(Logic.ITEMS[i]["file"]) + ".tscn"
		previewer.queue_resource_preview(path, self, &"_on_thumbnail", i)


func _on_thumbnail(path: String, preview: Texture2D, _small: Texture2D, index: Variant) -> void:
	if preview == null:
		# No editor thumbnail: the core renders one (and caches it).
		if ctx != null and ctx.get(&"thumbs") != null:
			ctx.thumbs.request(path, func(_p: String, tex: Texture2D) -> void:
				_on_thumbnail(path, tex, null, index))
		return
	if _list != null and int(index) < _list.item_count:
		_list.set_item_icon(int(index), preview)


# --- arming and the ghost ----------------------------------------------------------


func _arm(index: int) -> void:
	_clear_ghost()
	_armed = index
	_free_dirty = true
	var path := _armed_path()
	var scene := load(path) as PackedScene if path != "" else null
	if scene == null:
		_armed = -1
		return
	_ghost = _make_ghost(path)


func _disarm() -> void:
	_armed = -1
	_drag = false
	_clear_ghost()
	_clear_plan_ghosts()
	if _list != null:
		_list.deselect_all()
	_highlight(null)
	_redraw()


func _armed_item() -> Dictionary:
	return Logic.ITEMS[_armed] if _armed >= 0 else {}


func _armed_path() -> String:
	return Logic.path_of(_armed_item()["id"]) if _armed >= 0 else ""


func _make_ghost(path: String) -> Node3D:
	var root := ctx.edited_root() if ctx != null else null
	var scene := load(path) as PackedScene
	if root == null or scene == null:
		return null
	var ghost := scene.instantiate() as Node3D
	ghost.name = "_SewerGhost"
	ghost.process_mode = Node.PROCESS_MODE_DISABLED
	# A preview: no street opening for the roads, no free connector for the
	# core, not saved, not picked (the core's preview parent).
	for n: Node in ghost.find_children("*", "", true, false):
		n.remove_from_group(&"cb_surface_hole")
		n.remove_from_group(Logic.CONNECTOR_GROUP)
	var host: Node = ctx.preview_parent() if ctx.has_method(&"preview_parent") else null
	if host == null:
		host = root
	host.add_child(ghost)
	for gi: Node in ghost.find_children("*", "GeometryInstance3D", true, false):
		(gi as GeometryInstance3D).transparency = GHOST_ALPHA
	for light: Node in ghost.find_children("*", "Light3D", true, false):
		(light as Light3D).visible = false
	return ghost


func _clear_ghost() -> void:
	if is_instance_valid(_ghost):
		_ghost.queue_free()
	_ghost = null


func _clear_plan_ghosts() -> void:
	for g: Node3D in _plan_ghosts:
		if is_instance_valid(g):
			g.queue_free()
	_plan_ghosts.clear()
	_plan.clear()


func _set_depth(i: int) -> void:
	_depth_index = clampi(i, 0, Logic.DEPTHS.size() - 1)
	if _depth_pick != null and _depth_pick.selected != _depth_index:
		_depth_pick.select(_depth_index)
	_redraw()


func _depth() -> float:
	return Logic.DEPTHS[_depth_index]


## The floor the armed piece's origin goes on: street level for entrances,
## the sewer floor for everything else.
func _plane_y() -> float:
	if _armed >= 0 and _armed_item()["kind"] == &"entrance":
		return ctx.level_height if ctx != null else 0.0
	return _depth()


# --- input ----------------------------------------------------------------------------


func forward_input(camera: Camera3D, event: InputEvent) -> int:
	if ctx == null or ctx.edited_root() == null:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventMouseMotion:
		_mouse = (event as InputEventMouseMotion).position
		_on_motion(camera)
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and key.keycode == KEY_ESCAPE and _armed >= 0:
			_disarm()
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		if key.pressed and (key.keycode == KEY_E or key.keycode == KEY_Q) and _armed >= 0 \
				and not (key.ctrl_pressed or key.alt_pressed or key.meta_pressed):
			# E clockwise seen from above (a quarter turn back), Q counter-clockwise.
			_turns = wrapi(_turns + (1 if key.keycode == KEY_Q else -1), 0, 4)
			_on_motion(camera)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if not event is InputEventMouseButton:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	var mb := event as InputEventMouseButton
	_mouse = mb.position
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			# Plain wheel is the editor's zoom; Alt+Wheel changes the floor.
			if _armed < 0 or not mb.alt_pressed or mb.ctrl_pressed:
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			if mb.pressed:
				_set_depth(_depth_index - (1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1))
				_on_motion(camera)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		MOUSE_BUTTON_LEFT:
			if _armed < 0:
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			if mb.pressed:
				_on_press(camera, mb.position)
			else:
				_on_release(camera)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_rmb_at = mb.position
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			var tap := _rmb_at.x >= 0.0 and _rmb_at.distance_to(mb.position) <= TAP_PIXELS
			_rmb_at = Vector2(-1, -1)
			if tap:
				var hit := _hovered_piece(camera, mb.position)
				if hit != null:
					_commit("Remove sewer piece", [], [hit])
					return EditorPlugin.AFTER_GUI_INPUT_STOP
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _mouse_on_plane(camera: Camera3D, mouse: Vector2, y: float) -> Variant:
	var from := camera.project_ray_origin(mouse)
	var dir := camera.project_ray_normal(mouse)
	if absf(dir.y) < 0.0001:
		return null
	var t := (y - from.y) / dir.y
	if t < 0.0:
		return null
	return from + dir * t


## Where the armed piece goes: the street surface under the mouse for an
## entrance (ctx.raycast, falling back to the street level plane), else the
## sewer floor plane.
func _aim_point(camera: Camera3D, mouse: Vector2) -> Variant:
	var y := _plane_y()
	if _armed >= 0 and _armed_item()["kind"] == &"entrance":
		if is_instance_valid(_ghost):
			_ghost.visible = false
		var hit: Dictionary = ctx.raycast(camera, mouse)
		if is_instance_valid(_ghost):
			_ghost.visible = true
		if hit.has("position") and (hit["position"] as Vector3).y > y - 1.0:
			return hit["position"]
	return _mouse_on_plane(camera, mouse, y)


func _on_motion(camera: Camera3D) -> void:
	if _armed < 0:
		return
	var aim: Variant = _aim_point(camera, _mouse)
	if aim == null:
		return
	if _drag:
		var p: Variant = _mouse_on_plane(camera, _mouse, _drag_depth)
		if p != null:
			var cell := Logic.cell_of(p)
			if cell != _drag_from or _drag_moved:
				_drag_moved = _drag_moved or _mouse.distance_to(_drag_press) > TAP_PIXELS
				_update_run(cell)
		return
	_place_ghost(aim)


func _place_ghost(aim: Vector3) -> void:
	var path := _armed_path()
	var conns := Logic.scene_connectors(path)
	var xf := Transform3D(Logic.yaw_basis(_turns), aim)
	_snap = {}
	if ctx.snap_enabled:
		_snap = Logic.snap_to_free(aim, _turns, conns, _free_connectors())
		if _snap.is_empty():
			xf = Logic.grid_snap(xf, conns)
		else:
			xf = _snap["xform"]
	_ghost_xf = xf
	if is_instance_valid(_ghost):
		_ghost.global_transform = xf
	_highlight(_snap.get("target"))
	_redraw()


func _on_press(camera: Camera3D, at: Vector2) -> void:
	_drag_press = at
	_drag_moved = false
	if _armed_item()["kind"] != &"run":
		_place_one()
		return
	_drag = true
	if not _snap.is_empty():
		var t: Transform3D = _snap["target"]
		_drag_depth = t.origin.y
		_drag_from = Logic.cell_of(t.origin + Logic.out_dir(t) * (Logic.MODULE * 0.5))
	else:
		_drag_depth = _ghost_xf.origin.y
		_drag_from = Logic.cell_of(_ghost_xf.origin)


func _on_release(_camera: Camera3D) -> void:
	if not _drag:
		return
	_drag = false
	if not _drag_moved or _plan.is_empty():
		_clear_plan_ghosts()
		if is_instance_valid(_ghost):
			_ghost.visible = true
		if not _drag_moved:
			_place_one()
		return
	var adds: Array[Node3D] = []
	var removes: Array[Node] = []
	for step: Dictionary in _plan:
		var node := _instance(Logic.path_of(step["id"]), step["xform"])
		if node != null:
			adds.append(node)
		if step["replaces"] != null:
			removes.append(step["replaces"])
	_clear_plan_ghosts()
	if is_instance_valid(_ghost):
		_ghost.visible = true
	_commit("Lay sewer corridor (%d)" % adds.size(), adds, removes)


func _place_one() -> void:
	var node := _instance(_armed_path(), _ghost_xf)
	if node != null:
		_commit("Place sewer %s" % _armed_item()["name"], [node], [])


## Re-plans the dragged run from the press cell to [param to].
func _update_run(to: Vector2i) -> void:
	var cells := Logic.run_cells(_drag_from, to)
	var scan := _scan_depth(_drag_depth)
	var ends := [_end_side(cells[0], scan, cells[1] if cells.size() > 1 else Vector2i(9999, 9999)),
		_end_side(cells[-1], scan, cells[-2] if cells.size() > 1 else Vector2i(9999, 9999))]
	if not _snap.is_empty():
		var t: Transform3D = _snap["target"]
		ends[0] = Logic.side_of(-Logic.out_dir(t))
	var plan := Logic.plan_run(cells, _drag_depth, scan["occupied"], scan["blocked"], ends,
		_lamps_box == null or _lamps_box.button_pressed)
	_clear_plan_ghosts()
	_plan = plan
	if is_instance_valid(_ghost):
		_ghost.visible = false
	for step: Dictionary in plan:
		var g := _make_ghost(Logic.path_of(step["id"]))
		if g != null:
			g.global_transform = step["xform"]
			_plan_ghosts.append(g)
	_highlight(null)
	_redraw()


## A side of [param cell] that faces a free connector (and is not the run's
## own next cell), or -1.
func _end_side(cell: Vector2i, scan: Dictionary, next: Vector2i) -> int:
	var centre := Logic.cell_center(cell, _drag_depth)
	for t: Transform3D in _free_connectors():
		if absf(t.origin.y - _drag_depth) > 0.5:
			continue
		var edge := t.origin - centre
		edge.y = 0.0
		if edge.length() > Logic.MODULE * 0.5 + 0.05 or edge.length() < Logic.MODULE * 0.5 - 0.05:
			continue
		var side := Logic.side_of(edge)
		if Logic.out_dir(t).dot(-edge.normalized()) < 0.9:
			continue
		if cell + Vector2i(roundi(Logic.SIDES[side].x), roundi(Logic.SIDES[side].z)) == next:
			continue
		if scan["occupied"].has(cell):
			continue
		return side
	return -1


# --- the placed sewer --------------------------------------------------------------


func _pieces() -> Array[Node3D]:
	var out: Array[Node3D] = []
	var cat := ctx.category(CATEGORY) if ctx != null else null
	if cat == null:
		return out
	for child: Node in cat.get_children():
		if child is Node3D and not Logic.node_connectors(child).is_empty():
			out.append(child as Node3D)
	return out


func _free_connectors() -> Array:
	var cat := ctx.category(CATEGORY) if ctx != null else null
	var count := cat.get_child_count() if cat != null else 0
	if not _free_dirty and count == _free_count:
		return _free
	_free_dirty = false
	_free_count = count
	var conns: Array = []
	for piece: Node3D in _pieces():
		for m: Marker3D in Logic.node_connectors(piece):
			conns.append({"id": piece.get_instance_id(), "xform": m.global_transform})
	var joined := Logic.joined(conns)
	_free = []
	for i in conns.size():
		if not joined.has(i):
			_free.append(conns[i]["xform"])
	return _free


## Run pieces and blocked cells at floor [param depth].
func _scan_depth(depth: float) -> Dictionary:
	var occupied := {}
	var blocked := {}
	for piece: Node3D in _pieces():
		var path := piece.scene_file_path
		var xf := piece.global_transform
		if Logic.is_run_path(path) and absf(xf.origin.y - depth) < 0.5:
			var world: Array[Transform3D] = []
			for m: Marker3D in Logic.node_connectors(piece):
				world.append(m.global_transform)
			occupied[Logic.cell_of(xf.origin)] = {"mask": Logic.mask_of(world), "node": piece}
			continue
		var box := xf * Logic.scene_aabb(path)
		if box.position.y > depth + 3.0 or box.end.y < depth + 0.5:
			continue
		var lo := Logic.cell_of(box.position + Vector3(0.3, 0, 0.3))
		var hi := Logic.cell_of(box.end - Vector3(0.3, 0, 0.3))
		for i in range(lo.x, hi.x + 1):
			for j in range(lo.y, hi.y + 1):
				blocked[Vector2i(i, j)] = true
	return {"occupied": occupied, "blocked": blocked}


## The placed sewer piece under the mouse: the one whose bounds hold the
## mouse ray's point on the sewer floor (they sit under the street, so a
## plain pick would hit the road), else whatever ctx.raycast hits.
func _hovered_piece(camera: Camera3D, mouse: Vector2) -> Node3D:
	for y: float in [_depth(), ctx.level_height if ctx != null else 0.0]:
		var p: Variant = _mouse_on_plane(camera, mouse, y + 0.5)
		if p == null:
			continue
		for piece: Node3D in _pieces():
			var box := piece.global_transform * Logic.scene_aabb(piece.scene_file_path)
			if box.grow(0.05).has_point(p):
				return piece
	var hit: Dictionary = ctx.raycast(camera, mouse)
	if hit.get("collider") is Node:
		var placed := ctx.placed_root_of(hit["collider"])
		var cat := ctx.category(CATEGORY)
		if placed != null and cat != null and placed.get_parent() == cat:
			return placed
	return null


func _instance(path: String, xf: Transform3D) -> Node3D:
	var scene := load(path) as PackedScene if path != "" else null
	if scene == null:
		return null
	var node := scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
	node.name = path.get_file().get_basename().to_pascal_case()
	node.transform = xf
	return node


## One undo step: add [param adds] (their transforms given in world space)
## under the Sewers category, remove [param removes], and update every
## chunk's `joined` list so openings that meet are open and the rest sealed.
func _commit(action: String, adds: Array[Node3D], removes: Array[Node]) -> void:
	var cat := ctx.category(CATEGORY)
	var root := ctx.edited_root()
	if cat == null or root == null:
		push_warning("City Builder Sewers: no map (ctx.category returned null)")
		return
	var to_cat := cat.global_transform.affine_inverse()
	for node: Node3D in adds:
		node.transform = to_cat * node.transform
	# Every connector the result will have, and the chunk it belongs to.
	var conns: Array = []
	var owners: Array = []
	var pieces: Array[Node3D] = []
	for piece: Node3D in _pieces():
		if not removes.has(piece):
			pieces.append(piece)
	pieces.append_array(adds)
	for piece: Node3D in pieces:
		var world := piece.global_transform if piece.is_inside_tree() else cat.global_transform * piece.transform
		for m: Marker3D in Logic.node_connectors(piece):
			conns.append({"id": piece.get_instance_id(), "xform": world * Logic._to_root(m, piece)})
			owners.append([piece, String(m.name)])
	var joined := Logic.joined(conns)
	var want := {}
	for piece: Node3D in pieces:
		want[piece] = []
	for i in conns.size():
		if joined.has(i):
			(want[owners[i][0]] as Array).append(owners[i][1])
	var ur := ctx.undo
	if ur != null:
		ur.create_action(action, UndoRedo.MERGE_DISABLE, root)
	for piece: Node3D in pieces:
		if not &"joined" in piece:
			continue
		var names := PackedStringArray(want[piece])
		names.sort()
		var old: PackedStringArray = piece.get(&"joined")
		if old == names:
			continue
		if not piece.is_inside_tree() or ur == null:
			piece.set(&"joined", names)
			continue
		ur.add_do_property(piece, &"joined", names)
		ur.add_undo_property(piece, &"joined", old)
	for node: Node3D in adds:
		if ur == null:
			cat.add_child(node, true)
			node.owner = root
			continue
		ur.add_do_method(cat, &"add_child", node, true)
		ur.add_do_method(node, &"set_owner", root)
		ur.add_do_reference(node)
		ur.add_undo_method(cat, &"remove_child", node)
	for node: Node in removes:
		var parent := node.get_parent()
		if ur == null:
			parent.remove_child(node)
			node.queue_free()
			continue
		ur.add_do_method(parent, &"remove_child", node)
		ur.add_undo_method(parent, &"add_child", node, true)
		ur.add_undo_method(parent, &"move_child", node, node.get_index())
		ur.add_undo_method(node, &"set_owner", root)
		ur.add_undo_reference(node)
	if ur != null:
		ur.add_do_method(self, &"_mark_dirty")
		ur.add_undo_method(self, &"_mark_dirty")
		ur.commit_action()
	_mark_dirty()


func _mark_dirty() -> void:
	_free_dirty = true


# --- feedback ------------------------------------------------------------------------


func _highlight(target: Variant) -> void:
	if ctx == null:
		return
	if target is Transform3D:
		var t: Transform3D = target
		var across := t.basis.x.normalized() * Logic.MODULE * 0.5
		var up := Vector3.UP * 3.95
		ctx.highlight([t.origin - across, t.origin + across, t.origin + across + up, t.origin - across + up, t.origin - across])
	else:
		ctx.highlight(null)


func _redraw() -> void:
	if ctx != null and ctx.plugin != null:
		ctx.plugin.update_overlays()


func draw_overlay(overlay: Control) -> void:
	var font := ThemeDB.fallback_font
	var lines: Array[String] = []
	if _armed >= 0:
		var item := _armed_item()
		var where := "street level %.1f" % _plane_y() if item["kind"] == &"entrance" else "floor y %d" % int(_depth())
		lines.append("SEWERS  %s  %s  turn %d" % [item["name"], where, _turns * 90])
		if _drag:
			lines.append("Run: %d pieces (release to lay)" % _plan.size())
		elif not _snap.is_empty():
			lines.append("Snapped to an opening")
		if item["kind"] != &"entrance" and ctx != null:
			var top := (_ghost_xf * Logic.scene_aabb(_armed_path())).end.y
			if top > ctx.level_height + 0.05:
				lines.append("Sticks out %.1f m above the street here: go deeper (Alt+Wheel)" % (top - ctx.level_height))
		lines.append("[LMB] place%s  [RMB tap] remove  [E/Q] turn  [Alt+Wheel] floor  [Esc] drop" %
			("  [drag] lay a run" if item["kind"] == &"run" else ""))
	else:
		lines.append("SEWERS  pick a piece  [RMB tap] remove a sewer piece")
	var y := overlay.size.y - 12.0 - 18.0 * (lines.size() - 1)
	for line: String in lines:
		overlay.draw_string_outline(font, Vector2(12, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 4, Color(0, 0, 0, 0.8))
		overlay.draw_string(font, Vector2(12, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.95, 0.9, 0.75))
		y += 18.0
