@tool
extends CBTool

## City Builder tab 1, Roads: draws [CBRoad] pieces (road, dark road, sidewalk,
## walking area; a segment between two heights is a ramp) and [CBStairs]
## flights, and places the project's stair scenes and the traffic light.
## Pieces go under `ctx.category(&"Terrain")` (the traffic light under
## `Props`), every add / remove through `ctx` (undoable).
##
## Controls (3D viewport, while this tab is shown):
## - LMB drag: one straight segment. LMB click, click...: a polyline; finish
##   with Enter, a double click or a click on the last point. Stairs: foot to
##   top (drag or two clicks). Walk area (Boxes on, the default): drag a box, or
##   click two corners. Scene items: LMB places, the item stays armed.
## - Shift: lock the segment to exact world headings (45 degrees, or the
##   rotation step when finer); snaps and the grid land on that line.
## - Starting on the end of a piece drawn with the same settings extends it
##   (straight on moves its end, a turn adds a vertex, back along it shortens).
## - End grips (nothing armed, or a walk area box with Boxes on): hover a road
##   end (or a box edge), LMB-drag along the road: out lengthens, back shortens.
## - Wheel: always the editor zoom. Ctrl+Wheel: width (Shift: fine).
##   Alt+Wheel: raise / lower the next point (0.5 m, Shift 0.1).
## - E / Q: rotate a scene item clockwise / counter-clockwise seen from above
##   by the rotation step (Shift: 5 degrees); consumed only while armed.
## - RMB tap: while drawing, drop the last point; otherwise remove the hovered
##   road / stair piece (or the placed item under the mouse). RMB hold still
##   flies the camera. Backspace drops the last point. Esc cancels, then disarms.
## Snapping (when `ctx.snap_enabled`): ends and corners first, then any point
## along another piece's centreline or edges (on screen, so other street
## levels snap where they are drawn), else the grid. The target is
## highlighted. Junction centres and corners are snap points too. A strip that
## runs along the edge it snapped to is moved beside it. Ending on another
## level makes a ramp (grade shown, steep over 25 %). New roads can grow auto
## sidewalks and junction traffic lights (CBRoad.sidewalks / traffic_lights).

const Snap := preload("res://addons/city_builder/roads/road_snap.gd")

enum Mode { NONE, STRIP, STAIRS, SCENE }
enum LampPick { ROAD_SIDE, LEFT, RIGHT, BOTH }

const KINDS := [
	{"label": "Road", "kind": CBRoad.Kind.ROAD, "name": "Road", "tip": "Regular asphalt (dt_asphalt) with a yellow centre line and zebra crossings at junctions."},
	{"label": "Dark road", "kind": CBRoad.Kind.DARK_ROAD, "name": "DarkRoad", "tip": "Dark asphalt (g_alley): back streets, alleys, yards."},
	{"label": "Sidewalk", "kind": CBRoad.Kind.SIDEWALK, "name": "Sidewalk", "tip": "Raised pavement (dt_sidewalk) behind a 0.13 m kerb, optional street lights."},
	{"label": "Walk area", "kind": CBRoad.Kind.WALK_AREA, "name": "WalkArea", "tip": "Plain paving (dt_pave) at street level, no kerb: plazas, yards, paths. Drag a box (or a path with Boxes off)."},
]
const PRESET_NAMES := ["Alley", "Narrow", "Street", "Wide avenue"]
const WIDTHS := {
	&"road": [3.5, 5.5, 7.5, 12.0],
	&"walk": [1.5, 2.5, 3.5, 6.0],
	&"stairs": [1.2, 2.4, 4.0, 8.0],
}
## Placeable scenes: every stair scene in the project and the traffic light.
## pivot: scene-local point that lands on the cursor. align: turn +Z away
## from the edge it snaps to (stair scenes run down along +Z).
const SCENES := [
	{"label": "Street stairs", "path": "res://scenes/world/city/pieces/Terrain/Stairs.tscn",
		"category": &"Terrain", "pivot": Vector3.ZERO, "align": true, "tip": "8 x 12 m flight, 6.15 m rise. Origin on the top edge; the flight runs down along +Z."},
	{"label": "Stairs + underpass", "path": "res://scenes/world/city/pieces/Terrain/StairsUnderpass.tscn",
		"category": &"Terrain", "pivot": Vector3.ZERO, "align": true, "tip": "Same flight with a 3 m walk-through under its top."},
	{"label": "Indoor stairs", "path": "res://scenes/world/city/pieces/Interiors/Stairs_001.tscn",
		"category": &"Terrain", "pivot": Vector3.ZERO, "align": false, "tip": "The city kit's indoor flight."},
	{"label": "Roof stair", "path": "res://scenes/world/garages/roof_stair.tscn",
		"category": &"Terrain", "pivot": Vector3.ZERO, "align": false, "tip": "Outside stair to a 4.2 m flat roof: landing at the origin, flight down to z 8."},
	{"label": "Traffic light", "path": "res://scenes/world/city/pieces/ShopProps/TrafficLight.tscn",
		"category": &"Props", "pivot": Vector3(-2.589, 0.0, 2.061), "align": false, "tip": "Pole lands on the cursor."},
]
const DRAG_PX := 6.0
const SNAP_PX := 14.0
const TAP_MS := 300
const STEEP := 25.0
const PROVIDER_RADIUS := 1.5
const MIN_LENGTH := 0.3

var _mode := Mode.NONE
var _kind: int = CBRoad.Kind.ROAD
var _scene := -1
var _widths := {&"road": 7.5, &"walk": 3.0, &"stairs": 2.4}
var _centre_line := true
var _crosswalks := true
var _walls_down := true
var _lamps_on := true
var _lamp_spacing := 16.0
var _lamp_pick := LampPick.ROAD_SIDE
var _stair_walls := true
var _auto_sidewalks := false
var _sidewalk_w := 3.0
var _traffic_lights := false
var _walk_box := true
var _yaw := 0.0
var _lift := 0.0

var _camera: Camera3D
var _mouse := Vector2()
var _cursor := {}
var _raw: Array = []
var _drawing := false
var _lmb_down := false
var _dragging := false
var _press_at := Vector2()
var _rmb_ms := 0
var _rmb_at := Vector2()
var _preview: Node3D
var _ghost: Node3D
var _ghost_path := ""
var _scene_snap := {}
## Drawing from the end of a matching piece: {piece, at_end}.
var _extend := {}
## Grip under the mouse / being dragged: {piece, type (end | side), index,
## sign, origin, axis, old_points, old_width}.
var _grip := {}
var _grip_drag := false
## Heading the Shift lock holds, degrees (-1: no lock).
var _lock_deg := -1.0

const GRIP_PX := 12.0
const MIN_END_SEGMENT := 0.5

var _group := ButtonGroup.new()
var _mode_buttons: Array[Button] = []
var _width_spin: SpinBox
var _status: Label
var _registered := false
var _bake_status: Label
var _bake_status_queued := false
## Last bake / unbake message (shown under the status).
var _bake_note := ""

## Bake cell, metres. 128 m measured best on a 34-44 piece test map: 64 m
## chunks drew more than the live pieces (201 vs 178-228 draw calls), 128 m
## about half (94).
const BAKE_CHUNK := 128.0


func get_title() -> String:
	return "Roads"


# ------------------------------------------------------------------ panel

func build_panel(parent: Control) -> void:
	_group.allow_unpress = true
	# One narrow column: nothing here may ask for more than ~200 px.
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	# The page is a VBoxContainer: anchors do nothing there, the flag fills it.
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)

	box.add_child(_header("Draw"))
	for i in KINDS.size():
		var row: Dictionary = KINDS[i]
		var b := _mode_button(row.label, row.tip)
		b.toggled.connect(func(on: bool) -> void: _on_mode(on, Mode.STRIP, int(row.kind), -1))
		box.add_child(b)
	var stairs := _mode_button("Stairs", "Procedural flight: drag from the foot to the top. The top snaps to an upper edge; with no target it climbs to the next street level.")
	stairs.toggled.connect(func(on: bool) -> void: _on_mode(on, Mode.STAIRS, 0, -1))
	box.add_child(stairs)

	box.add_child(_header("Width"))
	var presets := OptionButton.new()
	presets.fit_to_longest_item = false
	presets.clip_text = true
	presets.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	presets.tooltip_text = "Road 3.5 / 5.5 / 7.5 / 12 m, sidewalk 1.5 / 2.5 / 3.5 / 6 m, stairs 1.2 / 2.4 / 4 / 8 m"
	presets.add_item("Preset...")
	for n: String in PRESET_NAMES:
		presets.add_item(n)
	presets.item_selected.connect(func(i: int) -> void:
		if i > 0:
			_set_width(WIDTHS[_width_group()][i - 1])
			presets.select(0))
	box.add_child(presets)
	_width_spin = _spin(0.5, 60.0, 0.1, _widths[&"road"], "Width (Ctrl+Wheel while armed).", func(v: float) -> void:
		_widths[_width_group()] = v
		_refresh_preview())
	box.add_child(_row("Width", _width_spin))

	box.add_child(_header("Roads"))
	box.add_child(_check("Centre line", _centre_line, "Dashed yellow centre line (double yellow and white lanes from 11 m).",
		func(on: bool) -> void: _centre_line = on))
	box.add_child(_check("Zebras", _crosswalks, "Zebra crossings across each road where it meets another.",
		func(on: bool) -> void: _crosswalks = on))
	box.add_child(_check("Sidewalks", _auto_sidewalks, "New roads grow a raised sidewalk on both sides, cut back at junctions (never over road surface). Each road keeps its own toggle in the inspector.",
		func(on: bool) -> void: _auto_sidewalks = on))
	box.add_child(_row("Side", _spin(0.5, 12.0, 0.1, _sidewalk_w, "Auto sidewalk width.", func(v: float) -> void:
		_sidewalk_w = v
		_refresh_preview())))
	box.add_child(_check("Traffic lights", _traffic_lights, "New roads put TrafficLight.tscn on the corners of their junctions (two opposite corners of a crossing, both corners of a T).",
		func(on: bool) -> void: _traffic_lights = on))
	box.add_child(_check("Base walls", _walls_down, "A piece on an upper street level gets g_wall sides down to the level under it.",
		func(on: bool) -> void: _walls_down = on))

	box.add_child(_header("Street lights"))
	box.add_child(_check("Lights", _lamps_on, "New sidewalks (and auto sidewalks) get street_lamp.tscn poles. Each piece keeps its own toggle in the inspector.",
		func(on: bool) -> void: _lamps_on = on))
	box.add_child(_row("Every", _spin(4.0, 80.0, 0.5, _lamp_spacing, "Street light spacing.", func(v: float) -> void:
		_lamp_spacing = v
		_refresh_preview())))
	var side := OptionButton.new()
	for t: String in ["Road side", "Left", "Right", "Both"]:
		side.add_item(t)
	side.fit_to_longest_item = false
	side.clip_text = true
	side.tooltip_text = "Which edge the poles stand on. Road side: a sidewalk's edge facing a road; both sides of a road."
	side.item_selected.connect(func(i: int) -> void:
		_lamp_pick = i as LampPick
		_refresh_preview())
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(side)

	box.add_child(_header("Walk area, stairs"))
	box.add_child(_check("Boxes", _walk_box, "Walk area: drag a box on the grid (off: draw it as a path like a road).",
		func(on: bool) -> void:
			_walk_box = on
			_cancel_draw()
			_update_status()))
	box.add_child(_check("Stair walls", _stair_walls, "Procedural stairs: g_wall cheek walls 0.9 m above the noses.",
		func(on: bool) -> void: _stair_walls = on))

	box.add_child(_header("Place"))
	for i in SCENES.size():
		var row: Dictionary = SCENES[i]
		var b := _mode_button(row.label, "%s\n%s" % [row.tip, row.path])
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.toggled.connect(func(on: bool) -> void: _on_mode(on, Mode.SCENE, 0, i))
		box.add_child(b)

	box.add_child(_header("Bake"))
	var bake := Button.new()
	bake.text = "Bake roads"
	bake.tooltip_text = "Merge every road, sidewalk, walk area, ramp and stairs surface into one mesh and one collision per %d m chunk (files next to the map). The pieces stay editable: bake again after changes. In game an out-of-date bake is ignored and the pieces draw themselves." % int(BAKE_CHUNK)
	bake.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bake.clip_text = true
	bake.pressed.connect(bake_roads)
	box.add_child(bake)
	var unbake := Button.new()
	unbake.text = "Unbake"
	unbake.tooltip_text = "Remove the baked chunks and their files (undo brings them back)."
	unbake.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	unbake.clip_text = true
	unbake.pressed.connect(unbake_roads)
	box.add_child(unbake)
	_bake_status = Label.new()
	_bake_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bake_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_bake_status)

	box.add_child(HSeparator.new())
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_status)
	_update_status()

	if ctx != null and not _registered:
		ctx.add_snap_provider(_provide_snap)
		_registered = true
		if ctx.has_method(&"notify_changed"):
			# Neighbours rebuilt by a junction change: keep the picker current.
			CBRoad.on_rebuilt = _on_piece_rebuilt
		var tree := _tree()
		tree.node_added.connect(_on_node_moved_in_out)
		tree.node_removed.connect(_on_node_moved_in_out)
		if ctx.undo != null:
			ctx.undo.version_changed.connect(_queue_hole_check)
			ctx.undo.version_changed.connect(_queue_bake_status)


func _header(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override(&"font_color", Color(0.75, 0.82, 0.95))
	return l


func _mode_button(text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.toggle_mode = true
	b.button_group = _group
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.clip_text = true
	_mode_buttons.append(b)
	return b


func _check(text: String, on: bool, tip: String, cb: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.button_pressed = on
	c.tooltip_text = tip
	c.clip_text = true
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.toggled.connect(func(v: bool) -> void:
		cb.call(v)
		_refresh_preview())
	return c


func _spin(lo: float, hi: float, step: float, value: float, tip: String, cb: Callable) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	s.suffix = "m"
	s.tooltip_text = tip
	s.custom_arrow_step = step
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.get_line_edit().expand_to_text_length = false
	s.get_line_edit().custom_minimum_size.x = 0
	s.value_changed.connect(cb)
	return s


## A short label and a control on one line.
func _row(text: String, control: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	var l := Label.new()
	l.text = text
	l.custom_minimum_size.x = 44
	h.add_child(l)
	h.add_child(control)
	return h


func _width_group() -> StringName:
	if _mode == Mode.STAIRS:
		return &"stairs"
	if _kind == CBRoad.Kind.SIDEWALK or _kind == CBRoad.Kind.WALK_AREA:
		return &"walk"
	return &"road"


func _width() -> float:
	return float(_widths[_width_group()])


func _set_width(w: float) -> void:
	w = clampf(w, 0.5, 60.0)
	_widths[_width_group()] = w
	if _width_spin != null:
		_width_spin.set_value_no_signal(w)
	_refresh_preview()
	_redraw()


func _on_mode(on: bool, mode: Mode, kind: int, scene: int) -> void:
	_cancel_draw()
	_drop_ghost()
	if not on:
		if _group.get_pressed_button() == null:
			_mode = Mode.NONE
		_update_status()
		return
	_mode = mode
	_kind = kind
	_scene = scene
	_yaw = 0.0
	if _width_spin != null:
		_width_spin.set_value_no_signal(_width())
	_update_status()


func _disarm() -> void:
	_cancel_draw()
	_drop_ghost()
	var pressed := _group.get_pressed_button()
	if pressed != null:
		pressed.set_pressed_no_signal(false)
	_mode = Mode.NONE
	_update_status()


## Walk area drawn as a box (the default for that kind).
func _is_box() -> bool:
	return _mode == Mode.STRIP and _kind == CBRoad.Kind.WALK_AREA and _walk_box


func _update_status() -> void:
	if _status == null:
		return
	var lines: PackedStringArray = []
	match _mode:
		Mode.NONE:
			lines.append("Pick a kind to draw or an item to place. RMB tap removes a road piece.")
		Mode.STRIP:
			if _is_box():
				lines.append("Drag a box (or click two corners). Alt+Wheel: height. Esc: cancel.")
			else:
				lines.append("Drag: straight piece. Click, click: path (Enter or double click ends). Shift: 45 deg. Ctrl+Wheel: width. Alt+Wheel: height. Esc: cancel.")
		Mode.STAIRS:
			lines.append("Drag or click from the foot to the top. Ctrl+Wheel: width. Esc: cancel.")
		Mode.SCENE:
			lines.append("Click to place. E / Q: rotate (Shift: fine). Alt+Wheel: height. Esc: done.")
	if ctx != null:
		lines.append("Level %.2f m. Snap %s." % [ctx.level_height, "on" if ctx.snap_enabled else "off"])
	_status.text = "\n".join(lines)


# ------------------------------------------------------------------ CBTool

func activate() -> void:
	_queue_bake_status()
	_update_status()


func deactivate() -> void:
	_disarm()
	if ctx != null:
		ctx.highlight(null)


func cleanup() -> void:
	deactivate()
	_free_preview()
	CBRoad.on_rebuilt = Callable()
	var tree := _tree()
	if tree != null and tree.node_added.is_connected(_on_node_moved_in_out):
		tree.node_added.disconnect(_on_node_moved_in_out)
		tree.node_removed.disconnect(_on_node_moved_in_out)
	if ctx != null and ctx.undo != null and ctx.undo.version_changed.is_connected(_queue_hole_check):
		ctx.undo.version_changed.disconnect(_queue_hole_check)
	if ctx != null and ctx.undo != null and ctx.undo.version_changed.is_connected(_queue_bake_status):
		ctx.undo.version_changed.disconnect(_queue_bake_status)
	if ctx != null:
		ctx.remove_snap_provider(_provide_snap)


# ------------------------------------------------------------------ holes

## Street openings (CBRoad.HOLE_GROUP) seen at the last check:
## instance id -> [world Transform3D, hole_size].
var _holes_seen := {}
var _hole_check_queued := false


func _on_node_moved_in_out(node: Node) -> void:
	if node.is_in_group(CBRoad.HOLE_GROUP) or node is CBStairs or CBRoad.STAIR_SCENES.has(node.scene_file_path):
		_queue_hole_check()
		CBRoadBake.mark_all_dirty(_tree())


func _queue_hole_check() -> void:
	if _hole_check_queued:
		return
	_hole_check_queued = true
	_check_holes.call_deferred()


## An opening was placed, moved or removed (any tab, undo / redo included):
## rebuild the road pieces under its old and new rectangle.
func _check_holes() -> void:
	_hole_check_queued = false
	var tree := _tree()
	if tree == null:
		return
	var now := {}
	# Street openings, procedural stairs and placed stair scenes.
	for src: Dictionary in CBRoad.hole_sources(tree):
		now[src.id] = [src.xf, src.size]
	var touched: Array[AABB] = []
	for id: int in now:
		var old: Variant = _holes_seen.get(id)
		if old == null or (old as Array)[0] != now[id][0] or (old as Array)[1] != now[id][1]:
			touched.append(_hole_box(now[id]))
			if old != null:
				touched.append(_hole_box(old))
	for id: int in _holes_seen:
		if not now.has(id):
			touched.append(_hole_box(_holes_seen[id]))
	_holes_seen = now
	if touched.is_empty():
		return
	for n: Node in tree.get_nodes_in_group(CBRoad.GROUP):
		var road := n as CBRoad
		if road == null or not road.is_inside_tree():
			continue
		var box := road.world_aabb().grow(1.5)
		for t: AABB in touched:
			if box.intersects(t):
				road.refresh_from_neighbour()
				if ctx != null:
					ctx.notify_changed.call_deferred(road)
				break


static func _hole_box(entry: Array) -> AABB:
	var xf: Transform3D = entry[0]
	var size: Vector2 = entry[1]
	var r := Vector3(size.x, 0.0, size.y).length() * 0.5
	return AABB(xf.origin - Vector3(r, 2.0, r), Vector3(r * 2.0, 4.0, r * 2.0))


func forward_input(camera: Camera3D, event: InputEvent) -> int:
	_camera = camera
	if event is InputEventMouseMotion:
		_mouse = (event as InputEventMouseMotion).position
		if _grip_drag:
			_drag_grip()
			_redraw()
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		if _mode == Mode.NONE or (_is_box() and not _drawing):
			_hover_grip()
			if _mode == Mode.NONE:
				return EditorPlugin.AFTER_GUI_INPUT_PASS
		if _lmb_down and _mouse.distance_to(_press_at) > DRAG_PX:
			_dragging = true
		_update_cursor(event.shift_pressed)
		_redraw()
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventMouseButton:
		return _mouse_button(event as InputEventMouseButton)
	if event is InputEventKey and event.pressed:
		return _key(event as InputEventKey)
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _mouse_button(e: InputEventMouseButton) -> int:
	_mouse = e.position
	match e.button_index:
		MOUSE_BUTTON_RIGHT:
			if e.pressed:
				_rmb_ms = Time.get_ticks_msec()
				_rmb_at = e.position
			elif Time.get_ticks_msec() - _rmb_ms < TAP_MS and e.position.distance_to(_rmb_at) < DRAG_PX:
				_rmb_tap()
			# The editor's fly camera gets both halves either way.
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			# Plain wheel is always the editor zoom.
			if _mode == Mode.NONE or not (e.ctrl_pressed or e.alt_pressed):
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			if e.pressed:
				_wheel(1.0 if e.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0, e.shift_pressed, e.alt_pressed)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		MOUSE_BUTTON_LEFT:
			if _grip_drag and not e.pressed:
				_end_grip_drag()
				_redraw()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if e.pressed and not _drawing and (_mode == Mode.NONE or _is_box()) and ctx != null:
				_hover_grip()
				if not _grip.is_empty():
					_grip_drag = true
					_redraw()
					return EditorPlugin.AFTER_GUI_INPUT_STOP
			if _mode == Mode.NONE:
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			if ctx == null or ctx.edited_root() == null:
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			_update_cursor(e.shift_pressed)
			if e.pressed:
				_lmb_press(e.double_click)
			else:
				_lmb_release()
			_redraw()
			return EditorPlugin.AFTER_GUI_INPUT_STOP
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _key(e: InputEventKey) -> int:
	if e.echo and e.keycode != KEY_E and e.keycode != KEY_Q:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	match e.keycode:
		KEY_E, KEY_Q:
			if _mode == Mode.NONE or e.ctrl_pressed or e.alt_pressed or e.meta_pressed:
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			if _mode == Mode.SCENE:
				# E clockwise seen from above (negative yaw), Q counter-clockwise.
				var step := deg_to_rad(5.0 if e.shift_pressed else ctx.rotate_step_deg)
				_yaw += -step if e.keycode == KEY_E else step
				_update_cursor(false)
				_redraw()
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		KEY_ESCAPE:
			if _grip_drag:
				_cancel_grip()
			elif _drawing:
				_cancel_draw()
			elif _mode != Mode.NONE:
				_disarm()
			else:
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			_redraw()
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		KEY_ENTER, KEY_KP_ENTER:
			if _drawing and _mode == Mode.STRIP and not _is_box():
				_commit_strip(false)
				_redraw()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
		KEY_BACKSPACE:
			if _drawing:
				_drop_last_point()
				_redraw()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func draw_overlay(overlay: Control) -> void:
	if _camera == null:
		return
	if not _grip.is_empty() and is_instance_valid(_grip.piece):
		_grip_overlay(overlay)
		if _mode == Mode.NONE or _grip_drag:
			return
	if _mode == Mode.NONE:
		return
	var font := ThemeDB.fallback_font
	var size := ThemeDB.fallback_font_size
	var text := ""
	var warn := false
	match _mode:
		Mode.STRIP when _is_box():
			text = "Walk area box"
			var bx := _box_spec()
			if not bx.is_empty():
				text += "   %.1f x %.1f m" % [(bx.size as Vector2).x, (bx.size as Vector2).y]
		Mode.STRIP:
			text = "%s %.1f m" % [KINDS[_kind].label, _width()]
			if _drawing and _raw.size() > 0 and not _cursor.is_empty():
				var pts := _strip_points(true)
				var total := 0.0
				var g := 0.0
				for i in pts.size() - 1:
					total += Vector2(pts[i + 1].x - pts[i].x, pts[i + 1].z - pts[i].z).length()
					g = maxf(g, Snap.grade(pts[i], pts[i + 1]))
				text += "   %.1f m" % total
				if g > 0.05:
					text += "   ramp %.0f %%" % g
					warn = g > STEEP
		Mode.STAIRS:
			text = "Stairs %.1f m" % _width()
			var st := _stairs_spec()
			if not st.is_empty():
				text += "   rise %.2f m over %.1f m, %d steps" % [st.rise, st.run, st.steps]
				warn = st.rise / maxf(st.run, 0.01) > 0.9
		Mode.SCENE:
			text = "%s   %d deg" % [SCENES[_scene].label, int(round(rad_to_deg(_yaw)))]
	if not _extend.is_empty() and is_instance_valid(_extend.piece):
		text += "   extending %s" % (_extend.piece as Node).name
	if _lock_deg >= 0.0:
		text += "   Shift: %d°" % int(round(_lock_deg))
	if absf(_lift) > 0.001:
		text += "   height %+.1f m" % _lift
	if not _cursor.is_empty() and not (_cursor.snap as Dictionary).is_empty():
		text += "   snap: %s" % _cursor.snap.kind
	if warn:
		text += "   STEEP"
	var at := _mouse + Vector2(18, 30)
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	overlay.draw_rect(Rect2(at + Vector2(-6, -size - 4), Vector2(w + 12, size + 10)), Color(0, 0, 0, 0.6))
	overlay.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1.0, 0.55, 0.3) if warn else Color(0.92, 0.94, 1.0))


func _redraw() -> void:
	if ctx != null and ctx.plugin != null:
		ctx.plugin.update_overlays()


# ------------------------------------------------------------------ cursor

func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


## Mouse ray on the horizontal plane at [param y], or null.
func _plane_point(y: float) -> Variant:
	if _camera == null:
		return null
	var from := _camera.project_ray_origin(_mouse)
	var dir := _camera.project_ray_normal(_mouse)
	return Plane(Vector3.UP, y).intersects_ray(from, dir)


func _update_cursor(shift: bool) -> void:
	_cursor = {}
	if ctx == null or _camera == null:
		return
	var y := ctx.level_height + _lift
	var hit: Variant = _plane_point(y)
	if hit == null:
		return
	var pos: Vector3 = hit
	var snap := {}
	if _mode == Mode.SCENE:
		_update_ghost(pos)
		return
	_lock_deg = -1.0
	var lit: Variant = null
	if shift and _drawing and _raw.size() > 0:
		# Strict: an exact world heading; a snap or the grid lands on that line.
		var from: Vector3 = _raw[_raw.size() - 1].position
		var dir := Snap.locked_dir(from, pos, _lock_step())
		_lock_deg = Snap.heading_deg(dir)
		var hit_snap := Snap.nearest_screen(Snap.lines(_tree()), _camera, _mouse, SNAP_PX) if ctx.snap_enabled else {}
		if not hit_snap.is_empty():
			pos = Snap.on_locked_line(from, dir, hit_snap)
			lit = hit_snap.highlight
		else:
			pos = Snap.grid_on_line(from, dir, pos, ctx.grid_size if ctx.snap_enabled else 0.0)
			pos.y = y
	elif ctx.snap_enabled:
		snap = Snap.nearest_screen(Snap.lines(_tree()), _camera, _mouse, SNAP_PX)
		if not snap.is_empty():
			pos = Snap.grid_along(snap, ctx.grid_size)
			lit = snap.highlight
		elif ctx.grid_size > 0.0:
			pos.x = snappedf(pos.x, ctx.grid_size)
			pos.z = snappedf(pos.z, ctx.grid_size)
	_cursor = {"position": pos, "snap": snap}
	ctx.highlight(lit)
	_refresh_preview()


# ------------------------------------------------------------------ drawing

func _lmb_press(double: bool) -> void:
	if _cursor.is_empty() and _mode != Mode.SCENE:
		return
	_lmb_down = true
	_dragging = false
	_press_at = _mouse
	match _mode:
		Mode.SCENE:
			_place_scene()
		Mode.STAIRS:
			if not _drawing:
				_drawing = true
				_raw = [_cursor.duplicate()]
			else:
				_commit_stairs()
		Mode.STRIP when _is_box():
			if not _drawing:
				_drawing = true
				_raw = [_cursor.duplicate()]
			else:
				_commit_box()
		Mode.STRIP:
			if not _drawing:
				_drawing = true
				_raw = [_cursor.duplicate()]
				_begin_extend()
				return
			var last: Vector3 = _raw[_raw.size() - 1].position
			if double or (_cursor.position as Vector3).distance_to(last) < MIN_LENGTH:
				_commit_strip(false)
			else:
				_raw.append(_cursor.duplicate())


func _lmb_release() -> void:
	var was_drag := _dragging
	_lmb_down = false
	_dragging = false
	if not _drawing or not was_drag or _raw.size() != 1:
		return
	# Drag: one straight segment (or a box) from the press to here.
	if _is_box():
		_commit_box()
	elif _mode == Mode.STRIP:
		_commit_strip(true)
	elif _mode == Mode.STAIRS:
		_commit_stairs()


func _cancel_draw() -> void:
	_extend = {}
	_drawing = false
	_lmb_down = false
	_dragging = false
	_raw.clear()
	_free_preview()
	if ctx != null:
		ctx.highlight(null)


func _drop_last_point() -> void:
	_raw.pop_back()
	if _raw.is_empty():
		_cancel_draw()
	else:
		_refresh_preview()


## The strip's final centreline (world), with the cursor as the last point.
func _strip_points(with_cursor: bool) -> PackedVector3Array:
	var raw := _raw.duplicate()
	if with_cursor and not _cursor.is_empty():
		raw.append(_cursor)
	var pts := Snap.resolve_offsets(raw, _width() * 0.5)
	var out := PackedVector3Array()
	for p: Vector3 in pts:
		if out.is_empty() or p.distance_to(out[out.size() - 1]) > 0.05:
			out.append(p)
	return out


## {foot, top, rise, run, steps, yaw_basis} for the stairs being drawn, or {}.
func _stairs_spec() -> Dictionary:
	if not _drawing or _raw.is_empty() or _cursor.is_empty():
		return {}
	var a: Dictionary = _raw[0]
	var b: Dictionary = _cursor
	var fa: Vector3 = a.position
	var fb: Vector3 = b.position
	var ya: float = a.snap.surface_y if not (a.snap as Dictionary).is_empty() else fa.y
	var yb: float
	if not (b.snap as Dictionary).is_empty():
		yb = b.snap.surface_y
	else:
		yb = ya + 3.0
		var best := INF
		for l: float in ctx.levels():
			if l + CBStairs.WALK_TOP > ya + 0.5 and l < best:
				best = l
		if best < INF:
			yb = best + CBStairs.WALK_TOP
	if yb < ya:
		var t := fa
		fa = fb
		fb = t
		var ty := ya
		ya = yb
		yb = ty
	var d := Vector3(fb.x - fa.x, 0.0, fb.z - fa.z)
	if d.length() < MIN_LENGTH or yb - ya < 0.05:
		return {}
	return {"foot": Vector3(fa.x, ya, fa.z), "rise": yb - ya, "run": d.length(),
		"steps": maxi(1, int(round((yb - ya) / CBStairs.RISER))), "basis": Basis.looking_at(d.normalized())}


func _refresh_preview() -> void:
	if ctx == null:
		return
	if not _drawing or _cursor.is_empty() or (_mode != Mode.STRIP and _mode != Mode.STAIRS):
		_free_preview()
		return
	var root := ctx.edited_root()
	if root == null or not (root is Node3D):
		return
	if _mode == Mode.STRIP:
		var pts := _strip_points(true)
		var w := _width()
		if _is_box():
			var bx := _box_spec()
			pts = bx.get("pts", PackedVector3Array())
			w = bx.get("width", w)
		if pts.size() < 2:
			_free_preview()
			return
		if not (_preview is CBRoad):
			_free_preview()
			var r := CBRoad.new()
			r.preview = true
			_preview = r
			_preview_host(root).add_child(r)
		_configure_road(_preview as CBRoad, pts, _preview.get_parent() as Node3D, w)
	else:
		var st := _stairs_spec()
		if st.is_empty():
			_free_preview()
			return
		if not (_preview is CBStairs):
			_free_preview()
			var s := CBStairs.new()
			s.preview = true
			_preview = s
			_preview_host(root).add_child(s)
		_configure_stairs(_preview as CBStairs, st, _preview.get_parent() as Node3D)


## Previews and ghosts live under the core's helper node: never saved, never
## picked by ctx.raycast (an internal child of the root would be).
func _preview_host(root: Node) -> Node:
	var host: Node = ctx.preview_parent() if ctx != null and ctx.has_method(&"preview_parent") else null
	if host == null:
		host = root.get_node_or_null(^"_RoadsPreview")
	if host == null:
		host = Node3D.new()
		host.name = "_RoadsPreview"
		root.add_child(host, false, Node.INTERNAL_MODE_BACK)
	return host


func _free_preview() -> void:
	if _preview != null and is_instance_valid(_preview):
		if _preview.get_parent() != null:
			_preview.get_parent().remove_child(_preview)
		_preview.queue_free()
	_preview = null


func _configure_road(r: CBRoad, pts: PackedVector3Array, parent: Node3D, w := -1.0) -> void:
	if w <= 0.0:
		w = _width()
	var world := Transform3D(Basis.IDENTITY, pts[0])
	var local_xf := parent.global_transform.affine_inverse() * world
	r.transform = local_xf
	var inv := (parent.global_transform * local_xf).affine_inverse()
	var local := PackedVector3Array()
	var min_y := INF
	for p: Vector3 in pts:
		local.append(inv * p)
		min_y = minf(min_y, p.y)
	r.kind = _kind as CBRoad.Kind
	r.width = w
	var road := CBRoad.is_road_kind(_kind)
	r.sidewalks = road and _auto_sidewalks
	r.sidewalk_width = _sidewalk_w
	r.traffic_lights = road and _traffic_lights
	r.centre_line = _centre_line
	r.crosswalks = _crosswalks
	r.foundation = Snap.foundation_for(min_y, ctx.levels()) if _walls_down else 0.0
	r.lamps = _lamps_on and (_kind == CBRoad.Kind.SIDEWALK or r.sidewalks)
	r.lamp_spacing = _lamp_spacing
	match _lamp_pick:
		LampPick.LEFT:
			r.lamp_side = CBRoad.LampSide.LEFT
		LampPick.RIGHT:
			r.lamp_side = CBRoad.LampSide.RIGHT
		LampPick.BOTH:
			r.lamp_side = CBRoad.LampSide.BOTH
		_:
			if road:
				r.lamp_side = CBRoad.LampSide.BOTH
			else:
				r.lamp_side = Snap.lamp_side_for(_tree(), pts, w * 0.5) as CBRoad.LampSide
	r.points = local


func _configure_stairs(s: CBStairs, st: Dictionary, parent: Node3D) -> void:
	s.transform = parent.global_transform.affine_inverse() * Transform3D(st.basis, st.foot)
	s.width = _width()
	s.rise = st.rise
	s.run = st.run
	s.side_walls = _stair_walls


func _commit_strip(drag: bool) -> void:
	var pts := _strip_points(drag)
	var extend := _extend
	_extend = {}
	_drawing = false
	_raw.clear()
	_free_preview()
	ctx.highlight(null)
	if not extend.is_empty() and is_instance_valid(extend.piece):
		_apply_extend(extend.piece, extend.at_end, pts)
		return
	var total := 0.0
	for i in pts.size() - 1:
		total += Vector2(pts[i + 1].x - pts[i].x, pts[i + 1].z - pts[i].z).length()
	if pts.size() < 2 or total < MIN_LENGTH:
		return
	var parent := ctx.category(&"Terrain")
	if parent == null:
		return
	var r := CBRoad.new()
	_configure_road(r, pts, parent)
	r.name = _unique_name(parent, KINDS[_kind].name)
	ctx.add_node(r, parent, "Draw %s" % String(KINDS[_kind].label).to_lower())


## {pts, width, size} of the walk area box being drawn (grid / snapped
## corners, axis aligned), or {}.
func _box_spec() -> Dictionary:
	if not _drawing or _raw.is_empty() or _cursor.is_empty():
		return {}
	var a: Vector3 = _raw[0].position
	var c: Vector3 = _cursor.position
	return box_from_corners(a, c)


## A walking area strip covering the box with corners [param a] and [param c]
## (XZ, at a's height): two points along the long side through the middle,
## width = the short side. {} under 0.5 m.
static func box_from_corners(a: Vector3, c: Vector3) -> Dictionary:
	var x0 := minf(a.x, c.x)
	var x1 := maxf(a.x, c.x)
	var z0 := minf(a.z, c.z)
	var z1 := maxf(a.z, c.z)
	var dx := x1 - x0
	var dz := z1 - z0
	if dx < 0.5 or dz < 0.5:
		return {}
	var pts: PackedVector3Array
	if dx >= dz:
		pts = PackedVector3Array([Vector3(x0, a.y, (z0 + z1) * 0.5), Vector3(x1, a.y, (z0 + z1) * 0.5)])
	else:
		pts = PackedVector3Array([Vector3((x0 + x1) * 0.5, a.y, z0), Vector3((x0 + x1) * 0.5, a.y, z1)])
	return {"pts": pts, "width": minf(dx, dz), "size": Vector2(dx, dz)}


func _commit_box() -> void:
	var bx := _box_spec()
	_drawing = false
	_raw.clear()
	_free_preview()
	ctx.highlight(null)
	if bx.is_empty():
		return
	var parent := ctx.category(&"Terrain")
	if parent == null:
		return
	var r := CBRoad.new()
	_configure_road(r, bx.pts, parent, bx.width)
	r.name = _unique_name(parent, KINDS[_kind].name)
	ctx.add_node(r, parent, "Draw walk area")


func _commit_stairs() -> void:
	var st := _stairs_spec()
	_drawing = false
	_raw.clear()
	_free_preview()
	ctx.highlight(null)
	if st.is_empty():
		return
	var parent := ctx.category(&"Terrain")
	if parent == null:
		return
	var s := CBStairs.new()
	_configure_stairs(s, st, parent)
	s.name = _unique_name(parent, "Stairs")
	ctx.add_node(s, parent, "Draw stairs")


static func _unique_name(parent: Node, base: String) -> String:
	if not parent.has_node(NodePath(base)):
		return base
	var i := 2
	while parent.has_node(NodePath("%s%d" % [base, i])):
		i += 1
	return "%s%d" % [base, i]


func _wheel(dir: float, shift: bool, alt: bool) -> void:
	if alt:
		_lift += dir * (0.1 if shift else 0.5)
		_update_cursor(false)
	elif _mode != Mode.SCENE and not _is_box():
		_set_width(_width() + dir * (0.1 if shift else 0.5))
	_redraw()


# ------------------------------------------------------------------ scenes

func _update_ghost(plane_pos: Vector3) -> void:
	var row: Dictionary = SCENES[_scene]
	var root := ctx.edited_root()
	if root == null or not (root is Node3D):
		return
	if _ghost == null or _ghost_path != row.path:
		_drop_ghost()
		var packed := load(row.path) as PackedScene
		if packed == null:
			return
		_ghost = packed.instantiate() as Node3D
		_ghost_path = row.path
		_ghost.scene_file_path = ""
		_preview_host(root).add_child(_ghost)
	var pos := plane_pos
	var basis := Basis(Vector3.UP, _yaw)
	_scene_snap = {}
	if ctx.snap_enabled:
		var snap := Snap.nearest_screen(Snap.lines(_tree()), _camera, _mouse, SNAP_PX)
		if not snap.is_empty():
			pos = Vector3(snap.position.x, snap.surface_y, snap.position.z)
			var out: Vector3 = snap.outward
			if row.align and out != Vector3.ZERO:
				basis = Basis(Vector3.UP, _yaw) * Basis.looking_at(-out)
			_scene_snap = snap
			ctx.highlight(snap.highlight)
		else:
			var core := ctx.snap_point(pos, _ghost)
			if not core.is_empty():
				pos = core.get("position", pos)
				if core.get("basis") is Basis:
					basis = (core.basis as Basis) * Basis(Vector3.UP, _yaw)
				ctx.highlight(core.get("highlight", core.get("target")))
	var pivot: Vector3 = row.pivot
	var xf := Transform3D(basis, pos - basis * pivot)
	_ghost.global_transform = xf
	_cursor = {"position": pos, "snap": _scene_snap, "xform": xf}


func _drop_ghost() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		if _ghost.get_parent() != null:
			_ghost.get_parent().remove_child(_ghost)
		_ghost.queue_free()
	_ghost = null
	_ghost_path = ""


func _place_scene() -> void:
	if _cursor.is_empty() or not _cursor.has("xform"):
		return
	var row: Dictionary = SCENES[_scene]
	var parent := ctx.category(row.category)
	if parent == null:
		return
	ctx.place_scene(row.path, _cursor.xform, row.category)


# ------------------------------------------------------------------ removal

func _rmb_tap() -> void:
	if _drawing:
		_drop_last_point()
		_redraw()
		return
	if ctx == null or _camera == null:
		return
	var from := _camera.project_ray_origin(_mouse)
	var dir := _camera.project_ray_normal(_mouse)
	var best: Node3D = null
	var best_d := INF
	for n: Node in _tree().get_nodes_in_group(CBRoad.GROUP):
		if not n.has_method(&"mesh_instance"):
			continue
		var mi := n.call(&"mesh_instance") as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var d := _ray_mesh(mi, from, dir)
		if d < best_d:
			best_d = d
			best = n as Node3D
	var hit := ctx.raycast(_camera, _mouse)
	if not hit.is_empty() and hit.get("collider") != null:
		var d2 := from.distance_to(hit.position)
		var placed := ctx.placed_root_of(hit.collider)
		if placed != null and d2 < best_d - 0.05:
			best = placed
	if best != null:
		ctx.highlight(null)
		ctx.remove(best)


## Distance along the ray to [param mi]'s triangles, INF on a miss.
static func _ray_mesh(mi: MeshInstance3D, from: Vector3, dir: Vector3) -> float:
	var xf := mi.global_transform
	var inv := xf.affine_inverse()
	var lf := inv * from
	var ld := (inv.basis * dir).normalized()
	var box := mi.get_aabb().grow(0.1)
	if box.intersects_ray(lf, ld) == null:
		return INF
	var faces := mi.mesh.get_faces()
	var best := INF
	for i in range(0, faces.size(), 3):
		var h: Variant = Geometry3D.ray_intersects_triangle(lf, ld, faces[i], faces[i + 1], faces[i + 2])
		if h != null:
			best = minf(best, from.distance_to(xf * (h as Vector3)))
	return best


# ------------------------------------------------------------------ provider

## Snap provider for the palette tabs: ends, corners and any point along road,
## sidewalk and stair edges within 1.5 m. The basis looks into the piece
## (-Z toward it), so an item snapped to the back of a sidewalk can face the street.
func _provide_snap(p: Vector3, exclude: Node) -> Dictionary:
	if ctx == null or not ctx.snap_enabled:
		return {}
	var r := Snap.nearest_world(Snap.lines(_tree(), exclude), p, PROVIDER_RADIUS)
	if r.is_empty():
		return {}
	var out: Vector3 = r.outward
	if out != Vector3.ZERO:
		r["basis"] = Basis.looking_at(-out)
	return r


# ------------------------------------------------------------------ bake

func _on_piece_rebuilt(piece: Node) -> void:
	if ctx != null and ctx.has_method(&"notify_changed"):
		ctx.notify_changed(piece)
	_queue_bake_status()


func _terrain() -> Node3D:
	var city: Node3D = ctx.find_map_root() if ctx != null and ctx.has_method(&"find_map_root") else (ctx.map_root() if ctx != null else null)
	return city.get_node_or_null(^"Terrain") as Node3D if city != null else null


func _bake_node() -> CBRoadBake:
	var terrain := _terrain()
	return terrain.get_node_or_null(NodePath(CBRoadBake.NODE_NAME)) as CBRoadBake if terrain != null else null


## Folder for the chunk files: next to the map scene, `<map>_bake/`.
static func bake_folder(scene_path: String) -> String:
	return scene_path.get_base_dir().path_join(scene_path.get_file().get_basename() + "_bake")


func _queue_bake_status() -> void:
	if _bake_status_queued:
		return
	_bake_status_queued = true
	_update_bake_status.call_deferred()


## "Baked: N chunks, up to date / out of date" (or not baked).
func bake_status() -> String:
	var node := _bake_node()
	if node == null:
		return "Not baked."
	if node.is_current():
		return "Baked: %d chunks, %d pieces, up to date." % [node.chunk_count, node.piece_count]
	return "Baked: %d chunks, OUT OF DATE. Pieces changed: bake again (the game draws the live pieces until then)." % node.chunk_count


func _update_bake_status() -> void:
	_bake_status_queued = false
	if _bake_status == null or ctx == null:
		return
	_bake_status.text = bake_status() + ("\n" + _bake_note if _bake_note != "" else "")


## Bakes every road / stair piece under City/Terrain (one undo step).
func bake_roads() -> void:
	_bake_note = ""
	var root := ctx.edited_root()
	var terrain := _terrain()
	if root == null or terrain == null:
		_bake_note = "Nothing to bake: no City/Terrain in this scene."
	elif root.scene_file_path == "":
		_bake_note = "Save the map first (the chunks are written next to it)."
	elif CBRoadBake.pieces_under(terrain).is_empty():
		_bake_note = "No road or stair pieces under City/Terrain."
	if _bake_note != "":
		_update_bake_status()
		return
	var t0 := Time.get_ticks_msec()
	var dir := bake_folder(root.scene_file_path)
	var old := _bake_node()
	var before := _dir_files(dir)
	var node := CBRoadBake.bake(terrain, dir, BAKE_CHUNK)
	if ctx.undo != null:
		var ur := ctx.undo
		ur.create_action("Bake roads", UndoRedo.MERGE_DISABLE, root)
		if old != null:
			ur.add_do_method(terrain, &"remove_child", old)
		ur.add_do_method(terrain, &"add_child", node)
		ur.add_do_method(self, &"_own_and_write", node, root)
		ur.add_do_reference(node)
		ur.add_undo_method(terrain, &"remove_child", node)
		ur.add_undo_method(self, &"_remove_files", dir)
		if old != null:
			ur.add_undo_method(terrain, &"add_child", old)
			ur.add_undo_method(self, &"_own_and_write", old, root)
			ur.add_undo_reference(old)
		ur.add_undo_method(self, &"_queue_bake_status")
		ur.add_do_method(self, &"_queue_bake_status")
		ur.commit_action()
	else:
		if old != null:
			terrain.remove_child(old)
			old.queue_free()
		terrain.add_child(node)
		_own_and_write(node, root)
	_bake_note = "Baked %d pieces into %d chunks in %d ms." % [node.piece_count, node.chunk_count, Time.get_ticks_msec() - t0]
	before.append_array(_dir_files(dir))
	_fs_update(before)
	_update_bake_status()


## Removes the baked chunks and their files (undo puts both back).
func unbake_roads() -> void:
	var node := _bake_node()
	_bake_note = ""
	if node == null:
		_update_bake_status()
		return
	var terrain := node.get_parent()
	var root := ctx.edited_root()
	if ctx.undo != null:
		var ur := ctx.undo
		ur.create_action("Unbake roads", UndoRedo.MERGE_DISABLE, root)
		ur.add_do_method(terrain, &"remove_child", node)
		ur.add_do_method(self, &"_remove_files", node.folder)
		ur.add_do_method(self, &"_queue_bake_status")
		ur.add_undo_method(terrain, &"add_child", node)
		ur.add_undo_method(self, &"_own_and_write", node, root)
		ur.add_undo_method(self, &"_queue_bake_status")
		ur.add_undo_reference(node)
		ur.commit_action()
	else:
		terrain.remove_child(node)
		_remove_files(node.folder)
		node.queue_free()
	_bake_note = "Unbaked."
	_update_bake_status()


## Owns the bake node's tree under [param root] and (re)writes its chunk files
## from the resources it holds (redo of a bake, undo of an unbake).
func _own_and_write(node: CBRoadBake, root: Node) -> void:
	CBRoadBake.own(node, root)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(node.folder))
	var written := PackedStringArray()
	for chunk: Node in node.get_children():
		for c: Node in chunk.get_children():
			var res: Resource = null
			if c is MeshInstance3D:
				res = (c as MeshInstance3D).mesh
			elif c is StaticBody3D and c.get_child_count() > 0:
				res = (c.get_child(0) as CollisionShape3D).shape
			if res != null and res.resource_path != "" and not FileAccess.file_exists(res.resource_path):
				ResourceSaver.save(res, res.resource_path, ResourceSaver.FLAG_COMPRESS)
				written.append(res.resource_path)
	_fs_update(written)


## Tells the editor's FileSystem about written / deleted chunk files one by
## one (a full rescan racing a delete reads files that are gone).
func _fs_update(paths: PackedStringArray) -> void:
	if not Engine.is_editor_hint() or not ClassDB.class_exists(&"EditorInterface"):
		return
	var fs := EditorInterface.get_resource_filesystem()
	if fs == null:
		return
	for path: String in paths:
		fs.update_file(path)


static func _dir_files(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for f: String in DirAccess.get_files_at(dir):
		if f.begins_with("roads_"):
			out.append(dir.path_join(f))
	return out


func _remove_files(dir: String) -> void:
	var gone := _dir_files(dir)
	CBRoadBake.remove_files(dir)
	_fs_update(gone)


# ------------------------------------------------------------------ extend

func _lock_step() -> float:
	var step := 45.0
	if ctx != null and ctx.rotate_step_deg > 0.0:
		step = minf(step, ctx.rotate_step_deg)
	return deg_to_rad(step)


## The end (0 or the last index) of [param r] that [param world] sits on: its
## centre or either end corner. -1 when it is not an end.
static func end_index(r: CBRoad, world: Vector3) -> int:
	if r.points.size() < 2:
		return -1
	r._ensure_geo()
	for i: int in [0, r.points.size() - 1]:
		for q: Vector3 in [r.points[i], r._left[i], r._right[i]]:
			if r.to_global(q).distance_to(world) < 0.05:
				return i
	return -1


## [param r] was drawn with the tab's current settings (so a draw from its end
## extends it instead of starting a new piece).
func matches(r: CBRoad, end_y: float) -> bool:
	if r.kind != _kind or absf(r.width - _width()) > 0.01:
		return false
	if absf(end_y - (ctx.level_height + _lift)) > 0.05:
		return false
	var road := CBRoad.is_road_kind(_kind)
	if road:
		if r.sidewalks != _auto_sidewalks or r.traffic_lights != _traffic_lights:
			return false
		if r.centre_line != _centre_line or r.crosswalks != _crosswalks:
			return false
		if r.sidewalks and absf(r.sidewalk_width - _sidewalk_w) > 0.01:
			return false
	var want_lamps := _lamps_on and (_kind == CBRoad.Kind.SIDEWALK or (road and _auto_sidewalks))
	if r.lamps != want_lamps or (want_lamps and absf(r.lamp_spacing - _lamp_spacing) > 0.01):
		return false
	return true


func _begin_extend() -> void:
	_extend = {}
	var snap: Dictionary = _raw[0].snap
	if snap.is_empty() or not (snap.get("target") is CBRoad):
		return
	var r := snap.target as CBRoad
	var at := end_index(r, _raw[0].position)
	if at < 0:
		return
	var endp := r.to_global(r.points[at])
	if not matches(r, endp.y):
		return
	_raw[0] = {"position": endp, "snap": {}}
	_extend = {"piece": r, "at_end": at > 0}


## New centreline for [param r] after a draw from one of its ends through
## [param pts] (world; pts[0] is that end): straight on moves the end, back
## along it shortens (never under MIN_END_SEGMENT), a turn adds a vertex.
static func extended_points(r: CBRoad, at_end: bool, pts: PackedVector3Array) -> PackedVector3Array:
	var arr := r.points.duplicate()
	if not at_end:
		arr.reverse()
	for i in range(1, pts.size()):
		var q := r.to_local(pts[i])
		var n := arr.size()
		var last := arr[n - 1]
		var prev := arr[n - 2]
		var d_old := (last - prev).normalized()
		var d_new := (q - last).normalized()
		if (q - last).length() < 0.01:
			continue
		var dot := d_old.dot(d_new)
		if dot > 0.99999:
			arr[n - 1] = q
		elif dot < -0.99999:
			var along := (q - prev).dot(d_old)
			arr[n - 1] = prev + d_old * maxf(along, MIN_END_SEGMENT)
		else:
			arr.append(q)
	if not at_end:
		arr.reverse()
	return arr


func _apply_extend(r: CBRoad, at_end: bool, pts: PackedVector3Array) -> void:
	if pts.size() < 2:
		return
	var new_pts := extended_points(r, at_end, pts)
	_commit_props(r, {"points": new_pts}, {"points": r.points}, "Extend %s" % r.name)


## One undo step setting [param props] on [param node] (old values in [param old]).
func _commit_props(node: Object, props: Dictionary, old: Dictionary, action: String) -> void:
	if ctx != null and ctx.undo != null:
		ctx.undo.create_action(action, UndoRedo.MERGE_DISABLE, node)
		for k: String in props:
			ctx.undo.add_do_property(node, k, props[k])
			ctx.undo.add_undo_property(node, k, old[k])
		ctx.undo.commit_action()
	else:
		for k: String in props:
			node.set(k, props[k])


# ------------------------------------------------------------------ grips

## Grips of every road piece (world): both ends of a strip; a walk area box
## (two points) also its two side edges.
func _grips() -> Array:
	var out: Array = []
	for n: Node in _tree().get_nodes_in_group(CBRoad.GROUP):
		var r := n as CBRoad
		if r == null or r.preview or r.points.size() < 2:
			continue
		var last := r.points.size() - 1
		var bs := r.global_basis.orthonormalized()
		for i: int in [0, last]:
			var j := 1 if i == 0 else last - 1
			var d := r.points[i] - r.points[j]
			d.y = 0.0
			out.append({"piece": r, "type": &"end", "index": i, "origin": r.to_global(r.points[i]), "axis": (bs * d.normalized()).normalized()})
		if r.kind == CBRoad.Kind.WALK_AREA and r.points.size() == 2:
			var d := r.points[1] - r.points[0]
			d.y = 0.0
			var side := Vector3(-d.z, 0.0, d.x).normalized()
			var mid := (r.points[0] + r.points[1]) * 0.5
			for sg: float in [1.0, -1.0]:
				out.append({"piece": r, "type": &"side", "sign": sg, "origin": r.to_global(mid + side * sg * r.width * 0.5),
					"axis": (bs * side * sg).normalized()})
	return out


func _hover_grip() -> void:
	_grip = {}
	if ctx == null or _camera == null:
		return
	var best := GRIP_PX
	for g: Dictionary in _grips():
		var o: Vector3 = g.origin
		if _camera.is_position_behind(o):
			continue
		var dist := _camera.unproject_position(o).distance_to(_mouse)
		if dist < best and (_mode == Mode.NONE or (g.piece as CBRoad).kind == CBRoad.Kind.WALK_AREA):
			best = dist
			_grip = g
	if not _grip.is_empty():
		var r := _grip.piece as CBRoad
		_grip["old_points"] = r.points
		_grip["old_width"] = r.width
		_grip["value"] = 0.0
		ctx.highlight(_grip_marker(_grip.origin, _grip.axis))
	elif _mode == Mode.NONE:
		ctx.highlight(null)


static func _grip_marker(o: Vector3, axis: Vector3) -> Array:
	var u := axis * 0.6
	var n := Vector3(-axis.z, 0.0, axis.x) * 0.6
	var l := Vector3.UP * 0.08
	return [o + u + n + l, o - u + n + l, o - u - n + l, o + u - n + l, o + u + n + l, o + u * 2.2 + l]


## Signed distance the grip moved along its axis (snapped: another piece's
## snap target projected on the axis, else the grid).
func _grip_offset() -> float:
	var o: Vector3 = _grip.origin
	var axis: Vector3 = _grip.axis
	var from := _camera.project_ray_origin(_mouse)
	var to := from + _camera.project_ray_normal(_mouse) * 4000.0
	var cl := Geometry3D.get_closest_points_between_segments(from, to, o - axis * 2000.0, o + axis * 2000.0)
	var q: Vector3 = cl[1]
	if ctx.snap_enabled:
		var sn := Snap.nearest_screen(Snap.lines(_tree(), _grip.piece), _camera, _mouse, SNAP_PX)
		if not sn.is_empty():
			q = Snap.on_locked_line(o, axis, sn)
		else:
			q = Snap.grid_on_line(o, axis, q, ctx.grid_size)
	return (q - o).dot(axis)


## Applies the grip offset [param t] to the piece (live while dragging).
static func apply_grip(g: Dictionary, t: float) -> void:
	var r := g.piece as CBRoad
	var old: PackedVector3Array = g.old_points
	var inv := r.global_basis.orthonormalized().inverse()
	var axis_l: Vector3 = inv * (g.axis as Vector3)
	if g.type == &"end":
		var i: int = g.index
		var j := 1 if i == 0 else old.size() - 2
		var seg := Vector2(old[i].x - old[j].x, old[i].z - old[j].z).length()
		t = maxf(t, MIN_END_SEGMENT - seg)
		var pts := old.duplicate()
		pts[i] = old[i] + axis_l * t
		r.points = pts
	else:
		t = maxf(t, 0.5 - float(g.old_width))
		var pts := PackedVector3Array()
		for p: Vector3 in old:
			pts.append(p + axis_l * t * 0.5)
		r.width = float(g.old_width) + t
		r.points = pts
	g["value"] = t


func _drag_grip() -> void:
	if _grip.is_empty() or not is_instance_valid(_grip.piece):
		_grip_drag = false
		return
	apply_grip(_grip, _grip_offset())
	var o: Vector3 = _grip.origin
	ctx.highlight(_grip_marker(o + (_grip.axis as Vector3) * float(_grip.value), _grip.axis))


func _end_grip_drag() -> void:
	_grip_drag = false
	if _grip.is_empty() or not is_instance_valid(_grip.piece):
		_grip = {}
		return
	var r := _grip.piece as CBRoad
	var new_props := {"points": r.points, "width": r.width}
	var old_props := {"points": _grip.old_points, "width": _grip.old_width}
	r.width = _grip.old_width
	r.points = _grip.old_points
	if absf(float(_grip.value)) > 0.001:
		_commit_props(r, new_props, old_props, "Resize %s" % r.name)
	_grip = {}
	ctx.highlight(null)


func _cancel_grip() -> void:
	if not _grip.is_empty() and is_instance_valid(_grip.piece):
		var r := _grip.piece as CBRoad
		r.width = _grip.old_width
		r.points = _grip.old_points
	_grip_drag = false
	_grip = {}
	ctx.highlight(null)


func _grip_overlay(overlay: Control) -> void:
	var r := _grip.piece as CBRoad
	var text := ""
	if r.kind == CBRoad.Kind.WALK_AREA and r.points.size() == 2:
		text = "%s %.1f x %.1f m" % [r.name, r.length(), r.width]
	else:
		text = "%s %.1f m" % [r.name, r.length()]
	if _grip_drag:
		text += "   (%+.1f m)" % float(_grip.value)
	else:
		text += "   drag: out longer, back shorter" if _grip.type == &"end" else "   drag: wider / narrower"
	var font := ThemeDB.fallback_font
	var size := ThemeDB.fallback_font_size
	var at := _mouse + Vector2(18, 30)
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	overlay.draw_rect(Rect2(at + Vector2(-6, -size - 4), Vector2(w + 12, size + 10)), Color(0, 0, 0, 0.6))
	overlay.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(0.92, 0.94, 1.0))
