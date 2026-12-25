@tool
class_name CBPaletteTool
extends CBTool

## One catalog tab ([CBCatalog] row): a searchable vertical list (thumbnail +
## label per row); click a row to arm it, then in the 3D viewport:
## LMB place (LMB drag lays a chain for chainable pieces, auto-attached to a
## free end of a placed piece of the same category), RMB tap removes the
## hovered placed scene (RMB hold still flies the camera), E / Q rotate
## clockwise / counter-clockwise (Shift fine), Ctrl+Wheel scale, Alt+Wheel
## height (plain Wheel stays the editor's zoom), M picks the hovered placed
## scene up to move it, G snapping, PageUp / PageDown street level, Esc disarms.
##
## [b]Corner pillars[/b]: a chain item with a `corner` pillar scene puts one
## where its run turns against another run of the same kind (attached to a
## free end at an angle, or ending on one), in the same undo step, never twice
## on one corner; removing a wall piece removes a corner pillar left with
## fewer than two walls. Free ends get none.
## [b]Stacks[/b] (fire escapes): an item with `stack` {bottom, middle, top,
## height} hangs its back on the building wall under the mouse (Buildings /
## Interiors; E / Q turn it off a wall); LMB places one storey, LMB drag up /
## down adds or removes storeys; pressing on a placed stack of that item
## grows or shrinks it. A stack is one owned Node3D (meta `cb_stack`,
## `cb_stack_count`) holding the storey instances.

const POLE_WIRES := "res://scripts/world/city/pole_wires.gd"
const POLE_GROUP := &"street_pole"
## A right click shorter than this (ms) and moving less than TAP_MOVE px is a tap.
const TAP_MS := 300
const TAP_MOVE := 6.0
## How close the cursor must be to a chain end to attach to it, metres.
const END_REACH := 1.2
## Runs shorter than this are posts / pillars: nothing attaches to their ends.
const MIN_RUN := 0.6
## Hover picking while nothing is armed runs at most this often (ms).
const HOVER_MS := 25
## Rendered thumbnail size (cache) and the list row's icon size.
const THUMB := 72
const ROW_THUMB := 40

## The catalog row: {title, category, chain, items}.
var tab: Dictionary

var _list: ItemList
var _search: LineEdit
var _status: Label
var _icons := {}
var _fallbacks: Array[String] = []
var _active := false

var _armed := {}
var _ghost: Node3D
var _yaw := 0.0
var _scale := 1.0
var _lift := 0.0
var _snap := {}
var _overlap: Node3D
var _camera: Camera3D
var _mouse := Vector2.ZERO
var _hit := {}

var _dragging := false
var _chain_start := Vector3.ZERO
var _chain_yaw0 := 0.0
var _chain_ghosts: Array[Node3D] = []
var _chain_xforms: Array[Transform3D] = []
var _end := {}

var _carry: Node3D
var _carry_from := Transform3D.IDENTITY

## Stack mode: storeys shown, the drag, the stack being grown (or null).
var _stack_count := 1
var _stack_base := Transform3D.IDENTITY
var _stack_ok := false
var _stack_drag := false
var _stack_press_y := 0.0
var _stack_start := 1
var _stack_target: Node3D
var _stack_wall: Node3D

var _hover: Node3D
var _rmb_down := false
var _rmb_time := 0
var _rmb_moved := 0.0
var _rmb_target: Node3D
var _last_hover := 0


func _init(row: Dictionary = {}) -> void:
	tab = row


func get_title() -> String:
	return String(tab.get("title", "Palette"))


func category_name() -> StringName:
	return tab.get("category", &"Props")


# --- panel -------------------------------------------------------------------

func build_panel(parent: Control) -> void:
	var scale := EditorInterface.get_editor_scale()
	var box := VBoxContainer.new()
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	_search = LineEdit.new()
	_search.placeholder_text = "Search %s" % get_title()
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String) -> void: _refill())
	box.add_child(_search)
	if category_name() == &"Lamps":
		var wires := Button.new()
		wires.text = "Link wires"
		wires.tooltip_text = "Add or refresh the PoleWires node under City/Lamps and preview the wires between the placed poles."
		wires.pressed.connect(_link_wires)
		box.add_child(wires)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(0, 160 * scale)
	_list.icon_mode = ItemList.ICON_MODE_LEFT
	_list.fixed_icon_size = Vector2i(Vector2(ROW_THUMB, ROW_THUMB) * scale)
	_list.max_columns = 1
	_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_list.item_selected.connect(_on_item_selected)
	box.add_child(_list)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.text = "Click an item to arm it."
	box.add_child(_status)
	_refill()
	var previewer := EditorInterface.get_resource_previewer()
	for item: Dictionary in tab.get("items", []):
		previewer.queue_resource_preview(item["path"], self, &"_on_preview", item["path"])


func _refill() -> void:
	if _list == null:
		return
	var needle := _search.text.strip_edges().to_lower()
	var fallback_icon := EditorInterface.get_editor_theme().get_icon(&"PackedScene", &"EditorIcons")
	_list.clear()
	for item: Dictionary in tab.get("items", []):
		var label: String = item["label"]
		if not needle.is_empty() and not label.to_lower().contains(needle) \
				and not String(item["path"]).to_lower().contains(needle):
			continue
		var i := _list.add_item(label, _icons.get(item["path"], fallback_icon))
		_list.set_item_tooltip(i, "%s\n%s" % [label, item["path"]])
		_list.set_item_metadata(i, item)
		if not _armed.is_empty() and _armed["path"] == item["path"]:
			_list.select(i)


func _on_preview(path: String, preview: Texture2D, _thumb: Texture2D, _userdata: Variant) -> void:
	if preview != null:
		_set_icon(path, preview)
		return
	if not _fallbacks.has(path):
		_fallbacks.append(path)
	if _active:
		_kick_fallbacks()


## Scenes with no editor thumbnail are rendered by [CBThumbnailer] (cached on
## disk), only while this tab is shown.
func _kick_fallbacks() -> void:
	if ctx == null or ctx.thumbs == null:
		return
	var pending := _fallbacks.duplicate()
	_fallbacks.clear()
	for path: String in pending:
		ctx.thumbs.request(path, _on_thumb)


func _on_thumb(path: String, tex: Texture2D) -> void:
	_set_icon(path, tex)


func _set_icon(path: String, tex: Texture2D) -> void:
	_icons[path] = tex
	if _list == null:
		return
	for i in _list.item_count:
		var item: Dictionary = _list.get_item_metadata(i)
		if item["path"] == path:
			_list.set_item_icon(i, tex)


func _on_item_selected(index: int) -> void:
	arm(_list.get_item_metadata(index))


# --- arming ------------------------------------------------------------------

## Arms a catalog item ({path, label, chain}): a ghost follows the mouse.
func arm(item: Dictionary) -> void:
	_cancel_chain()
	_cancel_carry()
	_free_ghosts()
	_armed = item
	_scale = 1.0
	_lift = 0.0
	_stack_count = 1
	_stack_drag = false
	_stack_target = null
	_ghost = _make_stack_ghost() if _is_stack() else _make_ghost(item["path"])
	if _status != null:
		_status.text = "Armed: %s. LMB %s, E / Q rotate, Esc disarms." % [item["label"],
			"drag lays a run" if _is_chain() else ("places a storey, drag up / down for more" if _is_stack() else "places")]
	_update()


func disarm() -> void:
	_cancel_chain()
	_stack_drag = false
	if _stack_target != null and is_instance_valid(_stack_target):
		_stack_target.visible = true
	_stack_target = null
	_free_ghosts()
	_armed = {}
	_snap = {}
	_overlap = null
	if _list != null:
		_list.deselect_all()
	if _status != null:
		_status.text = "Click an item to arm it."
	_clear_helpers()
	_redraw()


func _make_ghost(path: String) -> Node3D:
	var parent := ctx.preview_parent()
	var packed := load(path) as PackedScene
	if parent == null or packed == null:
		return null
	var ghost := packed.instantiate() as Node3D
	if ghost == null:
		return null
	# A preview, not a placed instance: @tool scripts that act on placed
	# instances (vehicle paint rolls) skip nodes without a scene file.
	ghost.scene_file_path = ""
	ghost.process_mode = Node.PROCESS_MODE_DISABLED
	ghost.visible = false
	parent.add_child(ghost)
	CBHighlight.tint(ghost, CBHighlight.GHOST_OK)
	return ghost


func _free_ghosts() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.queue_free()
	_ghost = null
	for g: Node3D in _chain_ghosts:
		if is_instance_valid(g):
			g.queue_free()
	_chain_ghosts.clear()


func _is_chain() -> bool:
	return bool(_armed.get("chain", false)) and not _is_stack()


func _is_stack() -> bool:
	return _armed.get("stack") is Dictionary


func _stack_height() -> float:
	var spec: Dictionary = _armed["stack"]
	return float(spec.get("height", ctx.scene_meta(String(spec.get("bottom", "")), "cb_stack_height", 3.0)))


## How far the bottom piece's origin sits above the ground the stack starts on
## (a fire escape's drop ladder hangs below its first platform): the item's
## `lift`, else meta `cb_stack_lift` on the bottom scene, else 0.
func _stack_lift() -> float:
	var spec: Dictionary = _armed["stack"]
	return float(spec.get("lift", ctx.scene_meta(String(spec.get("bottom", "")), "cb_stack_lift", 0.0)))


## The storey pieces of a stack of [param count] as {path, transform} at base [param base].
func _stack_items(base: Transform3D, count: int) -> Array:
	var spec: Dictionary = _armed["stack"]
	var out: Array = []
	var parts := CBSnap.stack_parts(count)
	for i in parts.size():
		out.append({"path": String(spec.get(parts[i], spec.get("middle", ""))),
			"transform": base * Transform3D(Basis(), Vector3(0.0, _stack_height() * i, 0.0))})
	return out


## A ghost holding one preview per storey (rebuilt when the count changes).
func _make_stack_ghost() -> Node3D:
	var parent := ctx.preview_parent()
	if parent == null:
		return null
	var holder := Node3D.new()
	holder.name = "StackGhost"
	holder.visible = false
	parent.add_child(holder)
	return holder


func _fill_stack_ghost(count: int) -> void:
	if _ghost == null or not is_instance_valid(_ghost):
		_ghost = _make_stack_ghost()
		if _ghost == null:
			return
	if int(_ghost.get_meta(&"count", -1)) == count:
		return
	for child: Node in _ghost.get_children():
		_ghost.remove_child(child)
		child.queue_free()
	for item: Dictionary in _stack_items(Transform3D.IDENTITY, count):
		var packed := load(item["path"]) as PackedScene
		if packed == null:
			continue
		var piece := packed.instantiate() as Node3D
		piece.scene_file_path = ""
		piece.process_mode = Node.PROCESS_MODE_DISABLED
		piece.transform = item["transform"]
		_ghost.add_child(piece)
	_ghost.set_meta(&"count", count)
	CBHighlight.tint(_ghost, CBHighlight.GHOST_OK)


func _run() -> Dictionary:
	return CBSnap.run_of(ctx.piece_info(_ghost)["box"])


# --- tool hooks --------------------------------------------------------------

func activate() -> void:
	_active = true
	_kick_fallbacks()
	_redraw()


func deactivate() -> void:
	if _active and ctx != null and ctx.thumbs != null:
		ctx.thumbs.cancel(self)
		for item: Dictionary in tab.get("items", []):
			if not _icons.has(item["path"]) and not _fallbacks.has(item["path"]):
				_fallbacks.append(item["path"])
	_active = false
	_cancel_chain()
	_cancel_carry()
	disarm()
	_hover = null
	_rmb_down = false


func cleanup() -> void:
	deactivate()
	_fallbacks.clear()


func forward_input(camera: Camera3D, event: InputEvent) -> int:
	_camera = camera
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _rmb_down:
			_rmb_moved += motion.relative.length()
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		_mouse = motion.position
		var now := Time.get_ticks_msec()
		if _armed.is_empty() and _carry == null and now - _last_hover < HOVER_MS:
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		_last_hover = now
		_update()
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventMouseButton:
		return _mouse_button(event as InputEventMouseButton)
	if event is InputEventKey:
		return _key(event as InputEventKey)
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _mouse_button(e: InputEventMouseButton) -> int:
	var stop := EditorPlugin.AFTER_GUI_INPUT_STOP
	var pass_on := EditorPlugin.AFTER_GUI_INPUT_PASS
	match e.button_index:
		MOUSE_BUTTON_LEFT:
			if _carry != null:
				if e.pressed:
					_mouse = e.position
					_update()
					_drop()
				return stop
			if _armed.is_empty():
				return pass_on
			_mouse = e.position
			_update()
			if _is_stack():
				if e.pressed:
					_start_stack()
				elif _stack_drag:
					_commit_stack()
				return stop
			if e.pressed:
				if _is_chain():
					_start_chain()
				else:
					_place_one()
			elif _dragging:
				_commit_chain()
			return stop
		MOUSE_BUTTON_RIGHT:
			if e.pressed:
				if _dragging:
					_cancel_chain()
					return stop
				if _stack_drag:
					_stack_drag = false
					_stack_target = null
					_update()
					return stop
				_mouse = e.position
				_update()
				_rmb_down = true
				_rmb_moved = 0.0
				_rmb_time = Time.get_ticks_msec()
				_rmb_target = null if _carry != null else _root_under_mouse()
				return pass_on
			var tap := _rmb_down and Time.get_ticks_msec() - _rmb_time < TAP_MS and _rmb_moved <= TAP_MOVE
			_rmb_down = false
			if tap:
				if _carry != null:
					_cancel_carry()
				elif _rmb_target != null and is_instance_valid(_rmb_target):
					_remove_with_pillars(_rmb_target)
					_hover = null
					_rmb_target = null
					_update()
			return pass_on
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			# Plain wheel is always the editor's zoom; Ctrl / Alt only while armed.
			if (_armed.is_empty() and _carry == null) or not (e.ctrl_pressed or e.alt_pressed):
				return pass_on
			if e.pressed:
				var dir := 1.0 if e.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
				if e.ctrl_pressed:
					_scale = clampf(_scale * (1.05 if dir > 0.0 else 1.0 / 1.05), 0.1, 10.0)
				else:
					_lift += dir * (0.25 if ctx.snap_enabled else 0.05)
				_update()
			return stop
	return pass_on


func _key(e: InputEventKey) -> int:
	var stop := EditorPlugin.AFTER_GUI_INPUT_STOP
	var pass_on := EditorPlugin.AFTER_GUI_INPUT_PASS
	if not e.pressed:
		return pass_on
	var plain := not (e.ctrl_pressed or e.alt_pressed or e.shift_pressed or e.meta_pressed)
	# G and PageUp / PageDown are handled by the plugin for every tab.
	match e.keycode:
		KEY_E, KEY_Q:
			# E clockwise seen from above (negative yaw), Q counter-clockwise.
			if (_armed.is_empty() and _carry == null) or e.ctrl_pressed or e.alt_pressed or e.meta_pressed:
				return pass_on
			var step := 1.0 if e.shift_pressed else ctx.rotate_step_deg
			_yaw = fposmod(_yaw + (step if e.keycode == KEY_Q else -step), 360.0)
			_update()
			return stop
		KEY_M:
			if not plain or e.echo or _dragging:
				return pass_on
			if _carry != null:
				_drop()
				return stop
			_update()
			var root := _root_under_mouse()
			if root == null:
				return pass_on
			_pick_up(root)
			return stop
		KEY_ESCAPE:
			if _stack_drag:
				_stack_drag = false
				_stack_target = null
				_update()
			elif _dragging:
				_cancel_chain()
			elif _carry != null:
				_cancel_carry()
			elif not _armed.is_empty():
				disarm()
			else:
				return pass_on
			return stop
	return pass_on


# --- per-move update ---------------------------------------------------------

func _update() -> void:
	if _camera == null or ctx == null or ctx.helpers() == null:
		return
	_hit = ctx.raycast(_camera, _mouse, _carry)
	if _carry != null:
		if not is_instance_valid(_carry):
			_carry = null
		else:
			_place_piece(_carry, true)
	elif not _armed.is_empty():
		if _ghost == null or not is_instance_valid(_ghost):
			_ghost = _make_stack_ghost() if _is_stack() else _make_ghost(_armed["path"])
		if _ghost != null:
			if _is_stack():
				_update_stack()
			elif _dragging:
				_update_chain()
			else:
				_place_piece(_ghost, false)
	else:
		_update_hover()
	_redraw()


func _update_hover() -> void:
	_hover = _root_under_mouse()
	var h := ctx.helpers()
	h.set_lines(&"hover", ctx.highlight_lines(_hover), CBHighlight.HOVER_COLOR)
	h.clear(&"grid")
	h.clear(&"end")
	ctx.highlight(null)


func _root_under_mouse() -> Node3D:
	if _hit.is_empty() or _hit.get("collider") == null:
		return null
	var root := ctx.placed_root_of(_hit["collider"])
	if root != null and root.has_meta(&"cb_stack"):
		return root
	# Through a stack's grating onto the wall behind: the stack wins.
	var stack := _stack_at_hit("")
	return stack if stack != null else root


## A placed stack (of [param path], or any when empty) whose bounds, grown
## 0.3 m, hold the hit point; null if none.
func _stack_at_hit(path: String) -> Node3D:
	if _hit.is_empty():
		return null
	var p: Vector3 = _hit["position"]
	for near: Node3D in ctx.roots_near(AABB(p - Vector3.ONE * 2.0, Vector3.ONE * 4.0)):
		if not near.has_meta(&"cb_stack") or (not path.is_empty() and String(near.get_meta(&"cb_stack")) != path):
			continue
		var box: AABB = ctx.piece_info(near)["box"]
		if box.grow(0.3).has_point(near.global_transform.affine_inverse() * p):
			return near
	return null


## Puts a ghost (or the carried node) under the mouse: chain end, then the
## context snap (connector, edge, module, grid), then the Alt lift.
func _place_piece(piece: Node3D, carrying: bool) -> void:
	var h := ctx.helpers()
	h.clear(&"hover")
	if _hit.is_empty():
		piece.visible = carrying
		_snap = {}
		ctx.highlight(null)
		h.clear(&"grid")
		return
	var basis := Basis(Vector3.UP, deg_to_rad(_yaw)).scaled(Vector3.ONE * _scale)
	var xf := Transform3D(basis, _hit["position"])
	_end = {} if carrying or not _is_chain() or not ctx.snap_enabled else _find_end(_hit["position"])
	if not _end.is_empty():
		xf = CBSnap.piece_xform(_run(), _end["yaw"], _end["point"], _scale)
		_snap = {"transform": xf, "target": _end["root"], "kind": "end", "label": "end of %s" % _end["root"].name}
	else:
		_snap = ctx.snap_piece(piece, xf, piece if carrying else null)
		xf = _snap["transform"]
	xf.origin.y += _lift
	piece.global_transform = xf
	piece.visible = true
	_overlap = ctx.overlapping(piece, xf, piece if carrying else null)
	if not carrying:
		CBHighlight.tint(piece, CBHighlight.GHOST_BAD if _overlap != null else CBHighlight.GHOST_OK)
	_draw_snap(xf)


func _draw_snap(xf: Transform3D) -> void:
	var h := ctx.helpers()
	var kind: String = _snap.get("kind", "")
	# Only this tab's own chain end; a road / stairs snap provider names its
	# end points "end" too, with no [member _end] behind them.
	if kind == "end" and not _end.is_empty():
		ctx.highlight(null)
		var lines := CBHighlight.cross_lines(_end["point"], 0.5)
		lines.append_array(ctx.highlight_lines(_end["root"]))
		h.set_lines(&"end", lines, CBHighlight.END_COLOR)
	else:
		h.clear(&"end")
		if kind == "grid":
			ctx.highlight(xf.origin)
		else:
			ctx.highlight(_snap.get("highlight", _snap.get("target")))
	if ctx.snap_enabled:
		var cells := clampi(ceili(6.0 / maxf(ctx.grid_size, 0.01)), 4, 24)
		h.set_lines(&"grid", CBHighlight.grid_lines(xf.origin, ctx.grid_size, cells), CBHighlight.GRID_COLOR)
	else:
		h.clear(&"grid")


## A free end of a placed chainable piece of this tab's category near
## [param p]: {point, yaw (run direction leaving that end), root} or {}.
func _find_end(p: Vector3) -> Dictionary:
	var best := {}
	var best_d := END_REACH
	var reach := AABB(p - Vector3(6, 4, 6), Vector3(12, 8, 12))
	for root: Node3D in ctx.roots_near(reach):
		if ctx.category_of(root) != category_name():
			continue
		var run := CBSnap.run_of(ctx.piece_info(root)["box"])
		if float(run["length"]) * root.global_basis.get_scale().x < MIN_RUN:
			continue
		var ends := CBSnap.run_ends(run, root.global_transform)
		var d := ends[1] - ends[0]
		var yaw := atan2(-d.z, d.x)
		for i in 2:
			var dist := Vector2(ends[i].x - p.x, ends[i].z - p.z).length()
			if dist < best_d and absf(ends[i].y - p.y) < 2.0 and not _end_taken(ends[i], root):
				best_d = dist
				best = {"point": ends[i], "yaw": yaw if i == 1 else yaw + PI, "root": root}
	return best


## Another piece already starts or ends at this point.
func _end_taken(point: Vector3, owner_root: Node3D) -> bool:
	for root: Node3D in ctx.roots_near(AABB(point - Vector3.ONE * 0.5, Vector3.ONE)):
		if root == owner_root or ctx.category_of(root) != category_name():
			continue
		var run := CBSnap.run_of(ctx.piece_info(root)["box"])
		for e: Vector3 in CBSnap.run_ends(run, root.global_transform):
			if e.distance_to(point) < 0.15:
				return true
	return false


# --- placing -----------------------------------------------------------------

func _place_one() -> void:
	if _ghost == null or not is_instance_valid(_ghost) or not _ghost.visible:
		return
	ctx.place_scene(_armed["path"], _ghost.global_transform, category_name())
	_update()


func _start_chain() -> void:
	if _ghost == null or not is_instance_valid(_ghost) or not _ghost.visible:
		return
	var run := _run()
	_dragging = true
	if not _end.is_empty():
		_chain_start = _end["point"]
		_chain_yaw0 = _end["yaw"]
	else:
		_chain_start = _ghost.global_transform * (run["start"] as Vector3)
		var axis_dir: Vector3 = _ghost.global_basis.x if int(run["axis"]) == 0 else _ghost.global_basis.z
		_chain_yaw0 = atan2(-axis_dir.z, axis_dir.x)
	_update_chain()


func _update_chain() -> void:
	var run := _run()
	var length := float(run["length"]) * _scale
	var target: Vector3 = _chain_start if _hit.is_empty() else _hit["position"]
	var step := ctx.rotate_step_deg if ctx.snap_enabled else 0.0
	var lay := CBSnap.chain(_chain_start, target, length, step, _chain_yaw0)
	var dir: Vector3 = lay["dir"]
	_chain_xforms.clear()
	var starts: PackedVector3Array = lay["starts"]
	for i in starts.size():
		var s := starts[i]
		if i > 0:
			s.y = ctx.ground_y(s + dir * length * 0.5, _chain_start.y)
		var xf := CBSnap.piece_xform(run, lay["yaw"], s, _scale)
		xf.origin.y += _lift
		_chain_xforms.append(xf)
	# Ghost per piece: the armed ghost is piece 0.
	while _chain_ghosts.size() < _chain_xforms.size() - 1:
		var g := _make_ghost(_armed["path"])
		if g == null:
			break
		_chain_ghosts.append(g)
	_overlap = null
	for i in _chain_xforms.size():
		var g: Node3D = _ghost if i == 0 else (_chain_ghosts[i - 1] if i - 1 < _chain_ghosts.size() else null)
		if g == null:
			continue
		g.global_transform = _chain_xforms[i]
		g.visible = true
		var hit := ctx.overlapping(_ghost, _chain_xforms[i])
		if hit != null and _overlap == null:
			_overlap = hit
		CBHighlight.tint(g, CBHighlight.GHOST_BAD if hit != null else CBHighlight.GHOST_OK)
	for i in range(_chain_xforms.size() - 1, _chain_ghosts.size()):
		_chain_ghosts[i].visible = false
	_snap = {"kind": "chain", "target": null, "label": "%d x %s" % [_chain_xforms.size(), _armed["label"]]}
	var h := ctx.helpers()
	var end_point := _chain_start + dir * length * _chain_xforms.size()
	h.set_lines(&"end", CBHighlight.points_lines([_chain_start, end_point]), CBHighlight.END_COLOR)
	ctx.highlight(null)
	if ctx.snap_enabled:
		var cells := clampi(ceili(6.0 / maxf(ctx.grid_size, 0.01)), 4, 24)
		h.set_lines(&"grid", CBHighlight.grid_lines(target, ctx.grid_size, cells), CBHighlight.GRID_COLOR)


func _commit_chain() -> void:
	var items: Array = []
	for xf: Transform3D in _chain_xforms:
		items.append({"path": _armed["path"], "transform": xf})
	var count := items.size()
	items.append_array(_corner_pillars(_chain_xforms))
	_end_chain()
	if count > 0:
		ctx.place_scenes(items, category_name(), "City Builder: chain %d x %s" % [count, _armed["label"]])
	_update()


# --- corner pillars ----------------------------------------------------------

## Pillars for the corners a new run of [param xforms] makes (with itself or
## with placed runs of the same kind), skipping corners that already have one.
func _corner_pillars(xforms: Array[Transform3D]) -> Array:
	var pillar: String = _armed.get("corner", "")
	if pillar.is_empty() or xforms.is_empty():
		return []
	var run := _run()
	var ends: Array = []
	var area := AABB(xforms[0].origin, Vector3.ZERO)
	for i in xforms.size():
		var e := CBSnap.run_ends(run, xforms[i])
		var d := e[1] - e[0]
		d.y = 0.0
		d = d.normalized()
		ends.append([e[0], d, -1 - i])
		ends.append([e[1], -d, -1 - i])
		area = area.expand(e[0]).expand(e[1])
	var mine := ends.duplicate()
	ends.append_array(_wall_ends(area.grow(1.0), pillar))
	var yaw := CBSnap.yaw_of(xforms[0].basis)
	var out: Array = []
	for p: Vector3 in CBSnap.corners(ends):
		var new_corner := false
		for e: Array in mine:
			if (e[0] as Vector3).distance_to(p) < 0.3:
				new_corner = true
				break
		if new_corner and _pillar_at(p, pillar) == null:
			out.append({"path": pillar, "transform": _pillar_xform(pillar, p, yaw)})
	return out


## Ends of placed runs near [param box] that build corners with [param pillar]:
## [point, dir into the piece, id].
func _wall_ends(box: AABB, pillar: String, skip: Array = []) -> Array:
	var out: Array = []
	for root: Node3D in ctx.roots_near(box):
		if skip.has(root) or CBCatalog.corner_of(root.scene_file_path) != pillar:
			continue
		var e := CBSnap.run_ends(CBSnap.run_of(ctx.piece_info(root)["box"]), root.global_transform)
		var d := e[1] - e[0]
		d.y = 0.0
		d = d.normalized()
		out.append([e[0], d, root.get_instance_id()])
		out.append([e[1], -d, root.get_instance_id()])
	return out


## The placed [param pillar] standing on [param p], or null.
func _pillar_at(p: Vector3, pillar: String) -> Node3D:
	var c := ctx.scene_bounds(pillar).get_center()
	for root: Node3D in ctx.roots_near(AABB(p - Vector3(0.6, 1.0, 0.6), Vector3(1.2, 3.0, 1.2))):
		if root.scene_file_path != pillar:
			continue
		var at := root.global_transform * Vector3(c.x, 0.0, c.z)
		if Vector2(at.x - p.x, at.z - p.z).length() < 0.3:
			return root
	return null


## A pillar centred on [param p] (its bounds' centre, origin height at p.y).
func _pillar_xform(pillar: String, p: Vector3, yaw: float) -> Transform3D:
	var c := ctx.scene_bounds(pillar).get_center()
	var basis := Basis(Vector3.UP, yaw)
	return Transform3D(basis, p - basis * Vector3(c.x, 0.0, c.z))


## RMB removal: a wall piece takes along any corner pillar it leaves with
## fewer than two walls (one undo step).
func _remove_with_pillars(target: Node3D) -> void:
	var gone: Array = [target]
	var pillar := CBCatalog.corner_of(target.scene_file_path)
	if not pillar.is_empty():
		var ends := CBSnap.run_ends(CBSnap.run_of(ctx.piece_info(target)["box"]), target.global_transform)
		for p: Vector3 in ends:
			var post := _pillar_at(p, pillar)
			if post == null or gone.has(post):
				continue
			var walls := 0
			for e: Array in _wall_ends(AABB(p - Vector3.ONE, Vector3.ONE * 2.0), pillar, [target]):
				if Vector2((e[0] as Vector3).x - p.x, (e[0] as Vector3).z - p.z).length() < 0.3:
					walls += 1
			if walls < 2:
				gone.append(post)
	ctx.remove_many(gone)


# --- stacks ------------------------------------------------------------------

## A placed stack of the armed item under the mouse (to grow / shrink), or null.
## The ray may slip through a fire escape's grating to the wall behind, so a
## hit inside (or 0.3 m round) a stack's bounds counts as the stack.
func _stack_under_mouse() -> Node3D:
	var root := _root_under_mouse()
	if root != null and String(root.get_meta(&"cb_stack", "")) == String(_armed["path"]):
		return root
	return _stack_at_hit(String(_armed["path"]))


func _update_stack() -> void:
	var h := ctx.helpers()
	h.clear(&"hover")
	_stack_ok = false
	if _stack_drag:
		var px := _storey_px(_stack_base)
		_stack_count = CBSnap.stack_count(_stack_start, _stack_press_y, _mouse.y, px)
		_fill_stack_ghost(_stack_count)
		_ghost.global_transform = _stack_base
		_ghost.visible = true
		if _stack_target != null and is_instance_valid(_stack_target):
			_stack_target.visible = false
		_stack_ok = true
		var spec_box := ctx.scene_bounds(String((_armed["stack"] as Dictionary).get("bottom", _armed["path"])))
		spec_box.size.y = maxf(spec_box.size.y, _stack_height() * _stack_count - spec_box.position.y)
		h.set_lines(&"end", CBHighlight.box_lines(_stack_base, spec_box), CBHighlight.END_COLOR)
		return
	var grow := _stack_under_mouse()
	_stack_target = grow
	if grow != null:
		_ghost.visible = false
		_snap = {"kind": "stack", "target": grow, "label": "grow %s (%d storeys)" % [grow.name, int(grow.get_meta(&"cb_stack_count", 1))]}
		h.set_lines(&"end", ctx.highlight_lines(grow), CBHighlight.END_COLOR)
		ctx.highlight(null)
		return
	h.clear(&"end")
	if _hit.is_empty():
		_ghost.visible = false
		return
	_stack_count = 1
	_fill_stack_ghost(1)
	var box := ctx.scene_bounds(String((_armed["stack"] as Dictionary).get("bottom", _armed["path"])))
	var p: Vector3 = _hit["position"]
	var normal: Vector3 = _hit.get("normal", Vector3.UP)
	var wall := ctx.placed_root_of(_hit.get("collider"))
	var on_wall := wall != null and ctx.category_of(wall) in [&"Buildings", &"Interiors"] and CBSnap.is_wall(normal)
	var xf: Transform3D
	if on_wall:
		xf = CBSnap.wall_attach(p, normal, box)
		if ctx.snap_enabled:
			xf.origin.y = CBSnap.storey_y(p.y, ctx.level_height, _stack_height()) + _stack_lift()
		_snap = {"kind": "wall", "target": wall, "label": String(wall.name)}
		_stack_wall = wall
	else:
		xf = Transform3D(Basis(Vector3.UP, deg_to_rad(_yaw)), p)
		if ctx.snap_enabled:
			var q := CBSnap.grid(p, ctx.grid_size)
			q.y = ctx.ground_y(q, p.y)
			xf.origin = q
		xf.origin.y += _stack_lift()
		_snap = {"kind": "grid" if ctx.snap_enabled else "", "target": null, "label": ""}
		_stack_wall = null
	xf.origin.y += _lift
	_stack_base = xf
	_ghost.global_transform = xf
	_ghost.visible = true
	_stack_ok = true
	ctx.highlight(wall if on_wall else null)


## Screen pixels one storey spans at [param base] (min 6).
func _storey_px(base: Transform3D) -> float:
	if _camera == null:
		return 40.0
	var a := _camera.unproject_position(base.origin)
	var b := _camera.unproject_position(base.origin + Vector3.UP * _stack_height())
	return maxf(absf(a.y - b.y), 6.0)


func _start_stack() -> void:
	var grow := _stack_under_mouse()
	if grow != null:
		_stack_target = grow
		_stack_base = grow.global_transform
		_stack_start = int(grow.get_meta(&"cb_stack_count", 1))
	elif _stack_ok:
		_stack_target = null
		_stack_start = 1
	else:
		return
	_stack_drag = true
	_stack_press_y = _mouse.y
	_stack_count = _stack_start
	_update_stack()


func _commit_stack() -> void:
	_stack_drag = false
	var target := _stack_target
	_stack_target = null
	if target != null and is_instance_valid(target):
		target.visible = true
		if _stack_count == _stack_start:
			_update()
			return
	var label: String = _armed["label"]
	var group_name := label.get_slice(",", 0).to_pascal_case() if target == null else String(target.name)
	ctx.place_group(group_name, _stack_base, _stack_items(_stack_base, _stack_count), category_name(),
		{"cb_stack": String(_armed["path"]), "cb_stack_count": _stack_count}, target,
		"City Builder: %s, %d storeys" % [label, _stack_count])
	_stack_count = 1
	_update()


func _cancel_chain() -> void:
	if _dragging:
		_end_chain()
		_redraw()


func _end_chain() -> void:
	_dragging = false
	_chain_xforms.clear()
	for g: Node3D in _chain_ghosts:
		if is_instance_valid(g):
			g.queue_free()
	_chain_ghosts.clear()
	if ctx != null and ctx.helpers() != null:
		ctx.helpers().clear(&"end")


# --- carrying (M) ------------------------------------------------------------

func _pick_up(root: Node3D) -> void:
	_cancel_chain()
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.visible = false
	_carry = root
	_carry_from = root.global_transform
	_yaw = fposmod(rad_to_deg(CBSnap.yaw_of(root.global_basis)), 360.0)
	_scale = root.global_basis.get_scale().x
	_lift = 0.0
	_hover = null
	_update()


func _drop() -> void:
	if _carry == null or not is_instance_valid(_carry):
		_carry = null
		return
	var node := _carry
	_carry = null
	ctx.set_transform(node, node.global_transform, _carry_from)
	_scale = 1.0
	_lift = 0.0
	_clear_helpers()
	_update()


func _cancel_carry() -> void:
	if _carry == null:
		return
	if is_instance_valid(_carry):
		_carry.global_transform = _carry_from
		ctx.notify_changed(_carry)
	_carry = null
	_scale = 1.0
	_lift = 0.0
	_clear_helpers()
	_redraw()


# --- light poles -------------------------------------------------------------

## Adds (once) a PoleWires node as the LAST child of the City, covering every
## pole in the City (placed lamps and the sidewalk lamps roads generate), and
## draws its editor preview. Last, so in game it builds after every category
## (roads make their lamps in _ready).
func _link_wires() -> void:
	var lamps := ctx.category(&"Lamps")
	var city := ctx.find_map_root()
	if lamps == null or city == null:
		_status.text = "Open a 3D scene first."
		return
	for child: Node in lamps.get_children():
		if child is Node3D and not child.is_in_group(POLE_GROUP):
			child.add_to_group(POLE_GROUP, true)
	var wires := ctx.pole_wires()
	if wires == null:
		wires = Node3D.new()
		wires.set_script(load(POLE_WIRES))
		wires.name = "PoleWires"
		wires.set(&"poles_root", ^"..")
		ctx.add_node(wires, city, "City Builder: add pole wires")
	ctx.keep_pole_wires_last()
	wires.call(&"build")
	var poles: Array = wires.get(&"poles")
	var links: Array = wires.get(&"links")
	_status.text = "PoleWires: %d poles, %d spans (editor preview; built for real when the map loads)." % [poles.size(), links.size()]


# --- drawing -----------------------------------------------------------------

func _clear_helpers() -> void:
	var h := ctx.helpers() if ctx != null else null
	if h != null:
		h.clear_all()


func _redraw() -> void:
	if ctx != null and ctx.plugin != null:
		ctx.plugin.update_overlays()


func draw_overlay(overlay: Control) -> void:
	var lines := PackedStringArray()
	var level := "Level %d (%.1f m)" % [ctx.level_index, ctx.level_height]
	var snap := "Snap ON, grid %s m, step %d deg" % [str(ctx.grid_size), int(ctx.rotate_step_deg)] if ctx.snap_enabled else "Snap OFF"
	if _carry != null and is_instance_valid(_carry):
		lines.append("Moving %s  (LMB / M drop, Esc or RMB cancel)" % _carry.name)
	elif not _armed.is_empty():
		lines.append("%s: %s" % [get_title(), _armed["label"]])
	else:
		lines.append("%s: pick an item in the dock" % get_title())
		if _hover != null and is_instance_valid(_hover):
			lines.append("Hover %s  (RMB tap removes, M moves)" % _hover.name)
	if _carry != null or not _armed.is_empty():
		lines.append("Rot %d deg   Scale %.2f   Lift %+.2f m" % [roundi(_yaw), _scale, _lift])
	lines.append("%s   %s" % [snap, level])
	if _is_stack() and not _armed.is_empty():
		lines.append("Stack: %d storey%s%s  (drag up / down)" % [_stack_count, "" if _stack_count == 1 else "s",
			", on %s" % _stack_wall.name if _stack_wall != null and is_instance_valid(_stack_wall) and not _stack_drag else ""])
	if _dragging:
		var length := float(_run()["length"]) * _scale if _ghost != null and is_instance_valid(_ghost) else 0.0
		lines.append("Chain: %d pieces, %.1f m" % [_chain_xforms.size(), length * _chain_xforms.size()])
	elif not String(_snap.get("kind", "")).is_empty() and (_carry != null or not _armed.is_empty()):
		var label: String = _snap.get("label", "")
		if label.is_empty() and _snap.get("kind") == "grid":
			var surface := ctx.placed_root_of(_hit.get("collider")) if not _hit.is_empty() else null
			label = "grid on %s" % (surface.name if surface != null else "the level")
		lines.append("Snap: %s (%s)" % [label, _snap["kind"]])
	if _overlap != null and is_instance_valid(_overlap) and (_carry != null or not _armed.is_empty()):
		lines.append("Overlaps %s" % _overlap.name)
	draw_lines(overlay, lines)


## Text block at the overlay's bottom-left over a dark panel (modules may reuse).
static func draw_lines(overlay: Control, lines: PackedStringArray) -> void:
	if lines.is_empty():
		return
	var font := overlay.get_theme_default_font()
	var size := int(14 * EditorInterface.get_editor_scale())
	var line_h := font.get_height(size) + 2.0
	var width := 0.0
	for line: String in lines:
		width = maxf(width, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
	var origin := Vector2(12, overlay.size.y - 16 - line_h * lines.size())
	overlay.draw_rect(Rect2(origin - Vector2(8, 6), Vector2(width + 16, line_h * lines.size() + 12)), Color(0, 0, 0, 0.6))
	for i in lines.size():
		var color := Color(1, 0.85, 0.3) if i == 0 else Color(0.92, 0.92, 0.92)
		overlay.draw_string(font, origin + Vector2(0, line_h * i + font.get_ascent(size)), lines[i],
			HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
