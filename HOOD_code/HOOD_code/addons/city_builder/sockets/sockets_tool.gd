@tool
extends CBTool

## City Builder tab 13, Quest Sockets (editor only). Lists every socket in
## [SocketCatalog] by category with a placed / missing tick for the open scene
## (hover a row for what the game does there). Click a row to arm it, then in
## the 3D view: LMB places it with its exact name, parent folder, script and
## properties (an already placed one moves instead), E / Q rotate
## (Shift = fine), RMB tap removes the socket under the mouse, Esc stops.
## Every change is one undo step. "Check map" lists missing, duplicated,
## underground, in-wall and floating sockets and graffiti over the cap
## ([SocketCheck]); "New map" makes a world from [MapTemplate].
## Registers the socket gizmo ([code]socket_gizmo.gd[/code]) while the plugin
## is on.

const GizmoPlugin := preload("res://addons/city_builder/sockets/socket_gizmo.gd")
## Engine meta: QuestSocket / PlayerSpawnSocket / ContactPost hide their own
## label gizmo while it is set.
const GIZMO_META := &"city_builder_socket_gizmos"
const HOVER_PX := 22.0
const TAP_MSEC := 300
const TAP_PX := 6.0
const FINE_STEP_DEG := 5.0
const STATUS_ICONS := {&"placed": "StatusSuccess", &"missing": "StatusError", &"scene": "StatusWarning",
	&"duplicate": "StatusWarning", &"optional": "StatusSuccess"}

var _gizmo: EditorNode3DGizmoPlugin
var _tree: Tree
var _items: Dictionary = {} ## row key -> TreeItem
var _cat_items: Dictionary = {} ## category id -> TreeItem
var _status: Label
var _report: RichTextLabel
var _dialog: ConfirmationDialog
var _name_edit: LineEdit
var _name_note: Label
var _scan: Dictionary = {}
var _armed: Dictionary = {}
var _yaw := 0.0
var _preview_ok := false
var _preview_xf := Transform3D()
var _camera: Camera3D
var _mouse := Vector2.ZERO
var _hover: Node3D
var _rmb_at := Vector2.ZERO
var _rmb_msec := 0
var _queued := false
var _syncing := false


func get_title() -> String:
	return "Quest Sockets"


func build_panel(parent: Control) -> void:
	var box := VBoxContainer.new()
	box.name = "QuestSockets"
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	var buttons := HFlowContainer.new()
	box.add_child(buttons)
	buttons.add_child(_button("New map", "New", "Make scenes/world/<name>_world.tscn from the world template and open it.", _open_new_map))
	buttons.add_child(_button("Check map", "Search", "List missing, duplicated, underground, in-wall and floating sockets, and graffiti over 11.", _run_check))
	buttons.add_child(_button("", "Reload", "Re-read the open scene.", _refresh))
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.text = "Click a socket to arm it, then LMB in the 3D view. Hover a row for what it does."
	box.add_child(_status)
	_tree = Tree.new()
	_tree.hide_root = true
	_tree.columns = 2
	_tree.set_column_expand(1, false)
	_tree.set_column_custom_minimum_width(1, 56)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.custom_minimum_size = Vector2(0, 260)
	_tree.item_selected.connect(_on_pick)
	_tree.item_activated.connect(_on_focus)
	box.add_child(_tree)
	_report = RichTextLabel.new()
	_report.bbcode_enabled = true
	_report.selection_enabled = true
	_report.custom_minimum_size = Vector2(0, 120)
	_report.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_report.size_flags_stretch_ratio = 0.45
	_report.meta_clicked.connect(_on_report_link)
	_report.text = "[color=#999]Check map lists problems here; click one to select the socket.[/color]"
	box.add_child(_report)
	var help := Label.new()
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.add_theme_color_override(&"font_color", Color(0.7, 0.7, 0.7))
	help.text = "LMB place / move. E / Q rotate (Shift fine). RMB tap remove. Esc stop. Double-click a row: select it."
	box.add_child(help)
	_build_tree()
	_build_dialog()
	_gizmo = GizmoPlugin.new()
	Engine.set_meta(GIZMO_META, true)
	if ctx != null and ctx.plugin != null:
		ctx.plugin.add_node_3d_gizmo_plugin(_gizmo)
		ctx.plugin.scene_changed.connect(_on_scene_changed)
		ctx.plugin.get_tree().node_added.connect(_on_tree_node)
		ctx.plugin.get_tree().node_removed.connect(_on_tree_node)
	_touch_builtin_gizmos()
	_queue_refresh()


func activate() -> void:
	_refresh()


func deactivate() -> void:
	_disarm()
	_hover = null


func cleanup() -> void:
	_disarm()
	if ctx != null and ctx.plugin != null:
		if _gizmo != null:
			ctx.plugin.remove_node_3d_gizmo_plugin(_gizmo)
		if ctx.plugin.scene_changed.is_connected(_on_scene_changed):
			ctx.plugin.scene_changed.disconnect(_on_scene_changed)
		var tree := ctx.plugin.get_tree()
		if tree != null:
			if tree.node_added.is_connected(_on_tree_node):
				tree.node_added.disconnect(_on_tree_node)
			if tree.node_removed.is_connected(_on_tree_node):
				tree.node_removed.disconnect(_on_tree_node)
	_gizmo = null
	if Engine.has_meta(GIZMO_META):
		Engine.remove_meta(GIZMO_META)
	_touch_builtin_gizmos()
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.queue_free()


# --- List --------------------------------------------------------------------

func _build_tree() -> void:
	_tree.clear()
	_items.clear()
	_cat_items.clear()
	var root := _tree.create_item()
	for cat: Dictionary in SocketCatalog.CATEGORIES:
		var head := _tree.create_item(root)
		head.set_text(0, cat["title"])
		head.set_icon(0, _icon(cat["icon"]))
		head.set_custom_color(0, cat["color"])
		head.set_tooltip_text(0, cat["blurb"])
		head.set_selectable(0, false)
		head.set_selectable(1, false)
		head.collapsed = true
		_cat_items[cat["id"]] = head
		for r: Dictionary in SocketCatalog.rows_in(cat["id"]):
			var item := _tree.create_item(head)
			item.set_text(0, r["name"])
			item.set_icon(0, _icon(r["icon"]))
			item.set_icon_modulate(0, cat["color"])
			item.set_metadata(0, r["key"])
			item.set_selectable(1, false)
			item.set_tooltip_text(0, _tooltip(r))
			_items[r["key"]] = item


func _tooltip(r: Dictionary) -> String:
	var lines := [r["desc"], ""]
	if r["placeable"]:
		lines.append("Goes under: %s" % r["parent"])
	else:
		lines.append("Comes with: %s (place that scene)" % r["with_scene"])
	var found := {SocketCatalog.KIND_SOCKET: "QuestSocket, socket_id = %s", SocketCatalog.KIND_SPAWN: "PlayerSpawnSocket, slot %s",
		SocketCatalog.KIND_POST: "ContactPost, contact_id = %s", SocketCatalog.KIND_ZONE: "GangZone, zone_id = %s",
		SocketCatalog.KIND_VENDOR: "Npc named %s under a Vendors folder", SocketCatalog.KIND_GRAFFITI: "GraffitiSpot%s",
		SocketCatalog.KIND_BUILDING: "a building named %s (any Buildings folder)"}
	lines.append("Found by: " + String(found.get(r["kind"], "%s")) % [r["id"]])
	if int(r["max"]) > 0:
		lines.append("At most %d in the map." % r["max"])
	if r["new_map_only"]:
		lines.append("The default map uses a built-in fallback instead.")
	return "\n".join(lines)


func _on_tree_node(node: Node) -> void:
	if _queued or ctx == null:
		return
	var root := ctx.edited_root()
	if root == null or not (node == root or root.is_ancestor_of(node)):
		return
	if not SocketCatalog.classify(node).is_empty() or node.name in [&"QuestSockets", &"Vendors", &"SpawnPoints"]:
		_queue_refresh()


func _on_scene_changed(_root: Node) -> void:
	_disarm()
	_queue_refresh()


func _queue_refresh() -> void:
	if _queued:
		return
	_queued = true
	_refresh.call_deferred()


func _refresh() -> void:
	_queued = false
	if _tree == null or not is_instance_valid(_tree):
		return
	var root: Node = ctx.edited_root() if ctx != null else null
	_scan = SocketCatalog.scan(root)
	var nodes: Dictionary = _scan["nodes"]
	var pools: Dictionary = _scan["pools"]
	var totals: Dictionary = {}
	for r: Dictionary in SocketCatalog.rows():
		var item: TreeItem = _items.get(r["key"])
		if item == null:
			continue
		var state := &"placed" if nodes.has(r["key"]) else (&"scene" if not r["placeable"] else &"missing")
		var pool: Array = pools.get(SocketCatalog.pool_key(r["kind"], r["id"]), [])
		if int(r["max"]) > 0 and pool.size() > int(r["max"]) and r["kind"] != SocketCatalog.KIND_GRAFFITI:
			state = &"duplicate"
		var note := ""
		if r["kind"] == SocketCatalog.KIND_GRAFFITI:
			var spots: int = (_scan["graffiti"] as Array).size()
			state = &"duplicate" if spots > SocketCatalog.GRAFFITI_MAX else &"optional"
			note = "%d/%d" % [spots, SocketCatalog.GRAFFITI_MAX]
		elif state == &"duplicate":
			note = "x%d" % pool.size()
		item.set_text(1, note)
		item.set_icon(1, _icon(STATUS_ICONS[state]))
		item.set_tooltip_text(1, {&"placed": "Placed", &"missing": "Missing", &"scene": "Missing: comes with its scene",
			&"duplicate": "Too many", &"optional": "Optional"}[state])
		var t: Vector2i = totals.get(r["category"], Vector2i.ZERO)
		if not r["optional"]:
			t += Vector2i(1 if state == &"placed" or state == &"duplicate" else 0, 1)
		totals[r["category"]] = t
	for cat: Dictionary in SocketCatalog.CATEGORIES:
		var head: TreeItem = _cat_items[cat["id"]]
		var t: Vector2i = totals.get(cat["id"], Vector2i.ZERO)
		head.set_text(1, "%d/%d" % [t.x, t.y] if t.y > 0 else "")
		head.set_icon(1, _icon(STATUS_ICONS[&"placed" if t.x >= t.y else &"missing"]))


func _on_pick() -> void:
	if _syncing:
		return
	var item := _tree.get_selected()
	var key: Variant = item.get_metadata(0) if item != null else null
	if key == null:
		return
	_arm(SocketCatalog.row(String(key)))


func _on_focus() -> void:
	var item := _tree.get_selected()
	var key: Variant = item.get_metadata(0) if item != null else null
	if key == null:
		return
	var node := _node_for(String(key))
	if node == null and String(key) == SocketCatalog.graffiti_row()["key"]:
		for spot: Variant in _scan.get("graffiti", []):
			if is_instance_valid(spot):
				node = spot as Node3D
				break
	if node != null:
		_select(node)


func _select(node: Node) -> void:
	var selection := EditorInterface.get_selection()
	selection.clear()
	selection.add_node(node)
	EditorInterface.edit_node(node)


# --- Placing -----------------------------------------------------------------

func _arm(r: Dictionary) -> void:
	_armed = {}
	_preview_ok = false
	if r.is_empty():
		return
	var root: Node = ctx.edited_root() if ctx != null else null
	if root == null:
		_status.text = "Open a world scene first (or make one with New map)."
		return
	if not r["placeable"]:
		_status.text = "%s comes inside %s: place that scene (its tab), and the socket comes with it." % [r["name"], String(r["with_scene"]).get_file()]
		return
	_armed = r
	var placed := _node_for(r["key"])
	_yaw = placed.global_rotation.y if placed != null and placed.is_inside_tree() else 0.0
	var where := "moves it" if placed != null else "places it under %s" % r["parent"]
	if r["kind"] == SocketCatalog.KIND_GRAFFITI:
		where = "puts a spot on the wall under the mouse"
	_status.text = "%s armed: LMB %s. E / Q rotate, Esc stops.%s" % [r["name"], where,
		"" if root.get_node_or_null(^"QuestSockets") != null else "\nThis scene has no QuestSockets: is it a world?"]
	_sync_selection()
	_update_overlays()


func _disarm() -> void:
	_armed = {}
	_preview_ok = false
	if _tree != null and is_instance_valid(_tree):
		_syncing = true
		_tree.deselect_all()
		_syncing = false
	if ctx != null:
		ctx.highlight(null)
	_update_overlays()


func _sync_selection() -> void:
	var item: TreeItem = _items.get(_armed.get("key", ""))
	if item == null:
		return
	_syncing = true
	var head := item.get_parent()
	if head != null:
		head.collapsed = false
	item.select(0)
	_tree.scroll_to_item(item)
	_syncing = false


func forward_input(camera: Camera3D, event: InputEvent) -> int:
	if ctx == null or ctx.edited_root() == null:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	_camera = camera
	if event is InputEventMouseMotion:
		_mouse = (event as InputEventMouseMotion).position
		_update_hover(camera)
		if not _armed.is_empty():
			_update_preview(camera)
		_update_overlays()
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and key.keycode == KEY_ESCAPE and not _armed.is_empty():
			_disarm()
			_status.text = "Stopped. Click a socket to arm it."
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		if key.pressed and (key.keycode == KEY_E or key.keycode == KEY_Q) and not _armed.is_empty() \
				and not (key.ctrl_pressed or key.alt_pressed or key.meta_pressed):
			# E clockwise seen from above, Q counter-clockwise; Shift fine.
			var step := FINE_STEP_DEG if key.shift_pressed else ctx.rotate_step_deg
			_yaw = wrapf(_yaw + deg_to_rad(step) * (1.0 if key.keycode == KEY_Q else -1.0), -PI, PI)
			_update_preview(camera)
			_update_overlays()
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	var mb := event as InputEventMouseButton
	if mb == null:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	_mouse = mb.position
	match mb.button_index:
		MOUSE_BUTTON_LEFT:
			if _armed.is_empty():
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			if mb.pressed:
				_update_preview(camera)
				_commit()
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			# The wheel is the editor's zoom (rotation is E / Q).
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_rmb_at = mb.position
				_rmb_msec = Time.get_ticks_msec()
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			var tap := Time.get_ticks_msec() - _rmb_msec <= TAP_MSEC and mb.position.distance_to(_rmb_at) <= TAP_PX
			_update_hover(camera)
			if tap and _hover != null:
				_remove(_hover)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _update_preview(camera: Camera3D) -> void:
	_preview_ok = false
	var hit := ctx.raycast(camera, _mouse)
	var p := Vector3.ZERO
	var normal := Vector3.UP
	var graffiti: bool = _armed["kind"] == SocketCatalog.KIND_GRAFFITI
	if hit.has("position"):
		p = hit["position"]
		normal = hit.get("normal", Vector3.UP)
	elif graffiti:
		ctx.highlight(null)
		return # graffiti needs a wall under the mouse
	else:
		var at: Variant = Plane(Vector3.UP, ctx.level_height).intersects_ray(
			camera.project_ray_origin(_mouse), camera.project_ray_normal(_mouse))
		if at == null:
			ctx.highlight(null)
			return
		p = at
	var target: Variant = null
	if ctx.snap_enabled and not graffiti:
		var snapped := ctx.snap_point(p, _node_for(_armed["key"]))
		p = snapped.get("position", p)
		target = snapped.get("target")
	ctx.highlight(target)
	var basis := Basis(Vector3.UP, _yaw)
	if graffiti:
		basis = _wall_basis(normal)
	_preview_xf = Transform3D(basis, p)
	_preview_ok = true


## +Z out of the wall, Y up (as GraffitiSpot wants).
static func _wall_basis(normal: Vector3) -> Basis:
	var z := Vector3(normal.x, 0.0, normal.z)
	if z.length() < 0.2:
		z = Vector3.BACK
	z = z.normalized()
	var x := Vector3.UP.cross(z).normalized()
	return Basis(x, Vector3.UP, z)


func _commit() -> void:
	if not _preview_ok or _armed.is_empty():
		return
	var root := ctx.edited_root()
	var r := _armed
	_scan = SocketCatalog.scan(root)
	var existing: Node3D = null
	if r["kind"] == SocketCatalog.KIND_GRAFFITI:
		if (_scan["graffiti"] as Array).size() >= SocketCatalog.GRAFFITI_MAX:
			_status.text = "Already %d graffiti spots (the cap). RMB tap one to remove it first." % SocketCatalog.GRAFFITI_MAX
			return
	else:
		existing = _node_for(r["key"])
	if existing != null:
		if existing.owner != root:
			_status.text = "%s sits inside %s: move that scene instead." % [existing.name, existing.owner.scene_file_path.get_file() if existing.owner != null else "another scene"]
			return
		ctx.undo.create_action("Move socket %s" % existing.name, UndoRedo.MERGE_DISABLE, root)
		ctx.undo.add_do_property(existing, &"global_transform", _preview_xf)
		ctx.undo.add_undo_property(existing, &"global_transform", existing.global_transform)
		ctx.undo.commit_action()
		_status.text = "Moved %s." % existing.name
	else:
		_add(root, r)
	_refresh()
	if r["kind"] != SocketCatalog.KIND_GRAFFITI and existing == null:
		var next := _next_missing(r)
		if not next.is_empty():
			_arm(next)
			_status.text = "Placed %s. Next: %s (LMB), Esc to stop." % [r["name"], next["name"]]
			return
		_disarm()
		_status.text = "Placed %s; that set is complete." % r["name"]


func _add(root: Node, r: Dictionary) -> void:
	var plan := SocketPlace.parent_plan(root, r["parent"])
	var chain: Array[Node] = plan["chain"]
	var parent: Node = plan["parent"]
	var leaf: Node = plan["leaf"]
	var node_name := SocketPlace.graffiti_name(leaf) if r["kind"] == SocketCatalog.KIND_GRAFFITI else ""
	var node := SocketPlace.make_node(r, node_name)
	# New folders are identity transforms, so the socket's parent frame is `parent`'s.
	node.transform = SocketPlace.global_of(parent).affine_inverse() * _preview_xf
	if not chain.is_empty():
		leaf.add_child(node)
	var top: Node = chain[0] if not chain.is_empty() else node
	var ur := ctx.undo
	ur.create_action("Place socket %s" % node.name, UndoRedo.MERGE_DISABLE, root)
	ur.add_do_method(parent, &"add_child", top, true)
	for folder: Node in chain:
		ur.add_do_method(folder, &"set_owner", root)
	ur.add_do_method(node, &"set_owner", root)
	ur.add_do_reference(top)
	ur.add_undo_method(parent, &"remove_child", top)
	ur.commit_action()
	_status.text = "Placed %s." % node.name


## The next missing row of the same set (same parent and category).
func _next_missing(done: Dictionary) -> Dictionary:
	var nodes: Dictionary = _scan["nodes"]
	for r: Dictionary in SocketCatalog.rows():
		if r["parent"] == done["parent"] and r["category"] == done["category"] and r["placeable"] \
				and r["kind"] == done["kind"] and r["key"] != done["key"] and not nodes.has(r["key"]):
			return r
	return {}


func _remove(node: Node3D) -> void:
	var root := ctx.edited_root()
	if node.owner != root:
		_status.text = "%s comes inside %s: remove or move that scene." % [node.name, node.owner.scene_file_path.get_file() if node.owner != null else "another scene"]
		return
	var removed := String(node.name)
	_hover = null
	ctx.remove(node)
	_status.text = "Removed %s (Ctrl+Z brings it back)." % removed
	_queue_refresh()


func _update_hover(camera: Camera3D) -> void:
	_hover = null
	var best := HOVER_PX
	for pool: Array in (_scan.get("pools", {}) as Dictionary).values():
		for node: Variant in pool:
			if not is_instance_valid(node) or not node is Node3D or not (node as Node3D).is_inside_tree():
				continue
			var n3 := node as Node3D
			for lift: float in [0.12, 1.0]:
				var p := n3.global_position + Vector3(0.0, lift, 0.0)
				if camera.is_position_behind(p):
					continue
				var d := camera.unproject_position(p).distance_to(_mouse)
				if d < best:
					best = d
					_hover = n3


func draw_overlay(overlay: Control) -> void:
	if _camera == null or not is_instance_valid(_camera):
		return
	var font := overlay.get_theme_default_font()
	var size := 14
	if not _armed.is_empty() and _preview_ok:
		var color := SocketCatalog.color_of(_armed["category"])
		var at := _preview_xf.origin
		if not _camera.is_position_behind(at):
			var front := _preview_xf.basis.z * float(_armed["front"]) * 1.6
			var a := _camera.unproject_position(at)
			var b := _camera.unproject_position(at + front) if not _camera.is_position_behind(at + front) else a
			overlay.draw_circle(a, 7.0, color)
			overlay.draw_line(a, b, color, 3.0)
			_draw_tag(overlay, font, size, a + Vector2(12, -10), "%s  (%d deg)" % [_armed["name"], roundi(rad_to_deg(_yaw))], color)
	if _hover != null and is_instance_valid(_hover) and _hover.is_inside_tree() \
			and not _camera.is_position_behind(_hover.global_position):
		var p := _camera.unproject_position(_hover.global_position)
		var info := SocketCatalog.classify(_hover)
		var r := SocketCatalog.row_for(info.get("kind", &""), info.get("id", &""))
		var color := SocketCatalog.color_of(r.get("category", &"")) if not r.is_empty() else Color(0.7, 0.7, 0.7)
		overlay.draw_arc(p, 12.0, 0.0, TAU, 24, color, 2.0)
		_draw_tag(overlay, font, size, p + Vector2(14, 18), "%s   RMB tap: remove" % _hover.name, color)


func _draw_tag(overlay: Control, font: Font, size: int, at: Vector2, text: String, color: Color) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
	overlay.draw_rect(Rect2(at + Vector2(-4, -w.y + 2), w + Vector2(8, 6)), Color(0, 0, 0, 0.6))
	overlay.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


# --- Check map ---------------------------------------------------------------

func _run_check() -> void:
	var root: Node = ctx.edited_root() if ctx != null else null
	var check := SocketCheck.run(root)
	_refresh()
	if check.passed():
		_report.text = "[color=#6c6]Check map: every socket is placed, none duplicated, none underground or in a wall, graffiti %d/%d.[/color]" \
			% [(check.scanned.get("graffiti", []) as Array).size(), SocketCatalog.GRAFFITI_MAX]
		return
	var titles := {&"missing": "Missing", &"duplicate": "Duplicated", &"underground": "Underground",
		&"inside_wall": "Inside a wall", &"floating": "Floating (no floor)", &"graffiti": "Graffiti over the cap",
		&"rule": "Too far apart", &"unknown": "Unknown sockets"}
	var lines := PackedStringArray(["[b]Check map: %d problem(s)[/b]" % check.problems.size()])
	for kind: StringName in titles:
		var n := check.count(kind)
		if n == 0:
			continue
		lines.append("[color=#fc6]%s (%d)[/color]" % [titles[kind], n])
		for p: Dictionary in check.problems:
			if p["kind"] != kind:
				continue
			var text := String(p["text"]).replace("[", "[lb]")
			lines.append("  [url=%s]%s[/url]" % [p["path"], text] if not String(p["path"]).is_empty() else "  " + text)
	_report.text = "\n".join(lines)


func _on_report_link(meta: Variant) -> void:
	var root: Node = ctx.edited_root() if ctx != null else null
	var node: Node = root.get_node_or_null(NodePath(str(meta))) if root != null else null
	if node != null:
		_select(node)


# --- New map -----------------------------------------------------------------

func _build_dialog() -> void:
	_dialog = ConfirmationDialog.new()
	_dialog.title = "New map"
	_dialog.ok_button_text = "Create"
	var box := VBoxContainer.new()
	_dialog.add_child(box)
	var label := Label.new()
	label.text = "Map name (lower case, like harbour_city):"
	box.add_child(label)
	_name_edit = LineEdit.new()
	_name_edit.custom_minimum_size = Vector2(320, 0)
	_name_edit.text_changed.connect(_on_name_changed)
	box.add_child(_name_edit)
	_name_note = Label.new()
	_name_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_name_note.custom_minimum_size = Vector2(320, 0)
	box.add_child(_name_note)
	_dialog.register_text_enter(_name_edit)
	_dialog.confirmed.connect(_create_map)
	EditorInterface.get_base_control().add_child(_dialog)


func _open_new_map() -> void:
	_name_edit.text = ""
	_on_name_changed("")
	_dialog.popup_centered()
	_name_edit.grab_focus()


func _on_name_changed(text: String) -> void:
	var map_name := text.strip_edges().to_lower()
	var why := MapTemplate.validate(map_name)
	_name_note.text = why if not why.is_empty() else "Creates %s and opens it. Play it with --world=%s." % [MapTemplate.world_path(map_name), map_name]
	_dialog.get_ok_button().disabled = not why.is_empty()


## Public, so the core toolbar can offer New map too.
func open_new_map_dialog() -> void:
	_open_new_map()


func _create_map() -> void:
	var map_name := _name_edit.text.strip_edges().to_lower()
	var made := MapTemplate.create(map_name)
	if made.has("error"):
		_status.text = "New map: %s" % made["error"]
		return
	var path := String(made["path"])
	EditorInterface.get_resource_filesystem().update_file(path)
	EditorInterface.open_scene_from_path(path)
	_status.text = "Made %s. Build under City, place the sockets below, then play with --world=%s." % [path, map_name]


# --- Helpers -----------------------------------------------------------------

## The live node matched to row [param key] in the last scan, or null.
func _node_for(key: String) -> Node3D:
	var node: Variant = (_scan.get("nodes", {}) as Dictionary).get(key)
	return node as Node3D if is_instance_valid(node) else null


func _button(text: String, icon: String, tip: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.icon = _icon(icon)
	button.tooltip_text = tip
	button.pressed.connect(action)
	return button


func _icon(icon_name: String) -> Texture2D:
	var theme := EditorInterface.get_editor_theme()
	if theme != null and theme.has_icon(icon_name, &"EditorIcons"):
		return theme.get_icon(icon_name, &"EditorIcons")
	return theme.get_icon(&"Marker3D", &"EditorIcons") if theme != null else null


func _update_overlays() -> void:
	if ctx != null and ctx.plugin != null:
		ctx.plugin.update_overlays()


## QuestSocket / PlayerSpawnSocket / ContactPost re-read [constant GIZMO_META].
func _touch_builtin_gizmos() -> void:
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return
	for pool: Array in (SocketCatalog.scan(root)["pools"] as Dictionary).values():
		for node: Node in pool:
			if node.has_method(&"_refresh_gizmo"):
				node.call(&"_refresh_gizmo")
