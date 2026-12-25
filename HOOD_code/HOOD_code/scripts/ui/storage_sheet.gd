class_name StorageSheet
extends Control

## The storage half of the storage window: a cabinet's, drawer's, fridge's
## or shelf's sockets as slots ([StorageSockets]), on the same perspective
## sheet as the inventory, mirrored on the right of the screen. The
## [InventoryWindow] owns it, routes the mouse to it and does the transfers
## (storage mode, [method InventoryWindow.open_storage]).
##
## The slots are [InventorySlot]s bound to a local mirror [Inventory] (never
## in the tree, never networked) filled from the volumes' stored bodies every
## [constant POLL_SECONDS], so they show what every peer put in or took out.
## Sockets of a shut drawer or door show dimmed and take nothing.
##
## The grid follows the piece: as many columns as its widest floor has
## sockets (up to [constant COLUMNS]) and every floor starts a new row, top
## floor first, so a 4-wide cabinet reads 4 x 4 and a fridge 2 x 5.
##
## Loot mode ([method bind_inventory], [method InventoryWindow.bind_container]):
## the slots are bound straight to a container's shared [Inventory] (a
## dumpster, ATM guts, a stash, a body's pockets, the heist crate),
## [constant LOOT_COLUMNS] wide, and refresh on its `changed`.

const SLOT_SCENE := "res://scenes/ui/inventory_slot.tscn"
const SHEET_SHADER := preload("res://shaders/ui_perspective_rect.gdshader")
const POLL_SECONDS := 0.15
## Most columns the grid gets (the bag's width).
const COLUMNS := 5
## Alpha of a slot whose drawer or door is shut, or that holds clutter.
const SHUT_ALPHA := 0.35
const FOOTER := "[LMB] Take  [MMB] Split  [RMB] Close"
## Loot mode grid width.
const LOOT_COLUMNS := 4

var face: TextureRect
var view: SubViewport
var container: StorageContainer
## Same order as [method StorageSockets.slots_of]: `[volume, socket]`.
var slots: Array = []
var slot_nodes: Array[InventorySlot] = []
var mirror: Inventory
## Loot mode: the container's shared inventory the slots show, or null.
var loot: Inventory

var _title: Label
var _grid: GridContainer
var _footer: Label
var _mat: ShaderMaterial
var _pixel_size := Vector2i(408, 504)
var _rest := Rect2()
var _y_rot := -15.0
var _x_rot := -8.0
var _fov := 70.0
var _inset := 0.22
var _shift := Vector2(-120.0, 40.0)
var _tilt := Vector2.ZERO
var _tilt_target := Vector2.ZERO
var _hover_tilt := 11.0
var _hover_speed := 10.0
var _poll := 0.0
var _signature := ""
var _shut: Array[bool] = []
## Grid layout the slots were laid out for (floor sizes), see [method _sync_slots].
var _layout_key := ""
## Slots holding something that is no item (scene clutter set inside).
var _blocked_slots: Array[bool] = []
## The window's drop handler for the box slots (same-sheet drops).
var _slot_scene_transfer: Callable
var _on_click: Callable


## Mirrors the inventory sheet's pose ([param y_rot] flipped, shift mirrored).
func setup(pixel_size: Vector2i, y_rot: float, x_rot: float, fov: float, inset: float,
		shift: Vector2, hover_tilt: float, hover_speed: float, on_transfer: Callable,
		on_click: Callable) -> void:
	_pixel_size = pixel_size
	_y_rot = -y_rot
	_x_rot = x_rot
	_fov = fov
	_inset = inset
	_shift = Vector2(-shift.x, shift.y)
	_hover_tilt = hover_tilt
	_hover_speed = hover_speed
	name = "StorageSheet"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	mirror = Inventory.new()
	mirror.shared = true
	mirror.name = "StorageMirror"
	_on_click = on_click
	_build(on_transfer)


func _exit_tree() -> void:
	if mirror != null and not mirror.is_inside_tree():
		mirror.free()
		mirror = null


func _build(on_transfer: Callable) -> void:
	view = SubViewport.new()
	view.name = "BoxView"
	view.disable_3d = true
	view.transparent_bg = true
	view.size = _pixel_size
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(view)

	var card := PanelContainer.new()
	card.name = "Panel"
	card.set_anchors_preset(Control.PRESET_FULL_RECT)
	card.offset_left = 28.0
	card.offset_top = 28.0
	card.offset_right = -28.0
	card.offset_bottom = -28.0
	var style := UITheme.window_style(false)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	card.add_theme_stylebox_override("panel", style)
	view.add_child(card)
	var margin := MarginContainer.new()
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	for side: String in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	card.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	margin.add_child(column)
	var header := HBoxContainer.new()
	header.custom_minimum_size = Vector2(0, 32)
	column.add_child(header)
	_title = Label.new()
	_title.name = "BoxTitle"
	_title.add_theme_font_size_override("font_size", 18)
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_title)
	column.add_child(HSeparator.new())
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var middle := CenterContainer.new()
	middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	middle.use_top_left = false
	scroll.add_child(middle)
	_grid = GridContainer.new()
	_grid.name = "BoxGrid"
	_grid.columns = COLUMNS
	_grid.add_theme_constant_override("h_separation", 6)
	_grid.add_theme_constant_override("v_separation", 6)
	middle.add_child(_grid)
	_footer = Label.new()
	_footer.add_theme_font_size_override("font_size", 12)
	column.add_child(_footer)
	UITheme.apply_tree(view)
	InputHints.show_in(_footer, FOOTER)
	_slot_scene_transfer = on_transfer

	face = TextureRect.new()
	face.name = "BoxFace"
	face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	face.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	face.anchor_left = 1.0
	face.anchor_right = 1.0
	face.anchor_top = 0.5
	face.anchor_bottom = 0.5
	face.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	face.grow_vertical = Control.GROW_DIRECTION_BOTH
	_rest = Rect2(-28.0 - float(_pixel_size.x), -float(_pixel_size.y) * 0.5,
		float(_pixel_size.x), float(_pixel_size.y))
	_mat = ShaderMaterial.new()
	_mat.shader = SHEET_SHADER
	face.material = _mat
	face.texture = view.get_texture()
	add_child(face)
	_apply_perspective()


## Shows [param c]'s sockets (call before the window opens).
func bind_container(c: StorageContainer) -> void:
	_unbind_loot()
	container = c
	_layout_key = ""
	_title.text = _label_of(c)
	_signature = ""
	_poll = 0.0
	refresh(true)


## Loot mode: shows [param inv]'s slots as they are, titled [param label].
func bind_inventory(inv: Inventory, label: String) -> void:
	_unbind_loot()
	container = null
	loot = inv
	slots = []
	_shut = []
	_blocked_slots = []
	_signature = ""
	_layout_key = ""
	_title.text = label if label.strip_edges() != "" else "Storage"
	if loot != null and not loot.changed.is_connected(_on_loot_changed):
		loot.changed.connect(_on_loot_changed)
	_sync_loot()


## The inventory the slots are bound to: the loot container's, else the
## socket mirror.
func shown() -> Inventory:
	return loot if loot != null and is_instance_valid(loot) else mirror


func is_loot() -> bool:
	return loot != null


func _unbind_loot() -> void:
	if loot != null and is_instance_valid(loot) and loot.changed.is_connected(_on_loot_changed):
		loot.changed.disconnect(_on_loot_changed)
	loot = null


func _on_loot_changed() -> void:
	_sync_loot()


## Loot mode: one slot per inventory slot, rebuilt only when the count moves.
func _sync_loot() -> void:
	if loot == null or not is_instance_valid(loot):
		return
	var layout := "loot:%d" % loot.slot_count
	if layout != _layout_key:
		_layout_key = layout
		_clear_grid()
		_grid.columns = LOOT_COLUMNS
		var scene := load(SLOT_SCENE) as PackedScene
		for i in loot.slot_count:
			_grid.add_child(_new_slot(scene))
	for i in slot_nodes.size():
		slot_nodes[i].bind(loot, i)
		slot_nodes[i].modulate.a = 1.0


func open_sheet() -> void:
	visible = true
	view.size = _pixel_size
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_tilt = Vector2.ZERO
	_tilt_target = Vector2.ZERO
	_apply_perspective()
	Juicy.pop_in(face)


func close_sheet() -> void:
	if not visible:
		return
	Juicy.pop_out(face, false)


func set_live(live: bool) -> void:
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if live \
		else SubViewport.UPDATE_DISABLED
	if not live:
		visible = false
		container = null
		_unbind_loot()


## Every frame while open: cursor tilt and the socket poll.
func tick(delta: float) -> void:
	_tick_tilt(delta)
	_poll -= delta
	if _poll <= 0.0:
		_poll = POLL_SECONDS
		refresh()


## Re-reads every socket; restyles the slots only when something changed.
func refresh(force: bool = false) -> void:
	if loot != null:
		return
	if container == null or not is_instance_valid(container):
		return
	var pairs := StorageSockets.slots_of(container)
	var bodies: Dictionary = {}
	var rows: Array[Dictionary] = []
	var shut: Array[bool] = []
	var blocked: Array[bool] = []
	var sig := PackedStringArray()
	for pair: Array in pairs:
		var vol := pair[0] as StorageVolume
		if not bodies.has(vol):
			bodies[vol] = vol.socket_bodies()
		var body: Variant = (bodies[vol] as Array)[int(pair[1])]
		var row: Dictionary = {}
		var pickup := body as ItemPickup
		if pickup != null and pickup.item_id != &"":
			row = {"id": pickup.item_id, "count": maxi(1, pickup.count)}
			if pickup.unpaid != "":
				row["unpaid"] = pickup.unpaid
			# The piece's own wear and per-unit state, as in the bag: a worn
			# vest's bar reads what is left, not full.
			row.merge(Inventory.wear_extra(pickup.wear))
			row.merge(pickup.instance_state)
		var open := vol.is_open()
		rows.append(row)
		shut.append(not open)
		blocked.append(body != null and row.is_empty())
		sig.append("%s:%d:%s:%.3f:%s" % [row.get("id", "-" if body == null else "#"), int(row.get("count", 0)), open,
			Inventory.wear_of(row), Inventory.instance_extra(row)])
	var key := "|".join(sig)
	if not force and key == _signature and pairs.size() == slots.size():
		return
	_signature = key
	slots = pairs
	_shut = shut
	_blocked_slots = blocked
	mirror.slots.assign(rows)
	mirror.slot_count = rows.size()
	_sync_slots()


func _sync_slots() -> void:
	# Floors in slot order: [count] per (volume, floor) run.
	var floors: Array[int] = []
	var last_key := ""
	for pair: Array in slots:
		var vol := pair[0] as StorageVolume
		var key := "%d:%d" % [vol.get_instance_id(), vol.socket_floor(int(pair[1]))]
		if key != last_key:
			floors.append(0)
			last_key = key
		floors[floors.size() - 1] += 1
	var layout := str(floors)
	if layout != _layout_key:
		_layout_key = layout
		_lay_out(floors)
	for i in slot_nodes.size():
		var slot := slot_nodes[i]
		slot.bind(mirror, i)
		slot.modulate.a = SHUT_ALPHA if _shut[i] or _blocked(i) else 1.0


## Rebuilds the grid: one row (or more) per floor, short floors padded so
## the next floor starts a new row.
func _lay_out(floors: Array[int]) -> void:
	_clear_grid()
	var widest := 1
	for n: int in floors:
		widest = maxi(widest, n)
	_grid.columns = clampi(widest, 1, COLUMNS)
	var scene := load(SLOT_SCENE) as PackedScene
	for n: int in floors:
		for k in n:
			_grid.add_child(_new_slot(scene))
		var pad := (_grid.columns - n % _grid.columns) % _grid.columns
		for k in pad:
			var gap := Control.new()
			gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
			gap.custom_minimum_size = slot_nodes[0].custom_minimum_size if not slot_nodes.is_empty() \
				else Vector2(58, 58)
			_grid.add_child(gap)


func _clear_grid() -> void:
	for child: Node in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	slot_nodes.clear()


## A box slot wired to the window (added to [member slot_nodes]; the caller
## puts it in the grid).
func _new_slot(scene: PackedScene) -> InventorySlot:
	var slot := scene.instantiate() as InventorySlot
	slot.interactive = true
	slot.show_hotkey = false
	slot.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slot.transfer_handler = _slot_scene_transfer
	if _on_click.is_valid():
		slot.clicked.connect(_on_click)
	slot_nodes.append(slot)
	return slot


## Slot [param index] is behind a shut door or drawer.
func is_shut(index: int) -> bool:
	return index >= 0 and index < _shut.size() and _shut[index]


## The empty slot of an open volume whose socket is nearest [param at]
## (world; INF: the first one), or -1 when every open socket is taken.
func nearest_free(at: Vector3) -> int:
	var best := -1
	var best_d := INF
	for i in slots.size():
		if not is_free(i):
			continue
		if not at.is_finite():
			return i
		var vol := slots[i][0] as StorageVolume
		var d := vol.to_global(vol.socket_point(int(slots[i][1]))).distance_squared_to(at)
		if d < best_d:
			best_d = d
			best = i
	return best


## Slot [param index] can take a stack: an empty socket of an open volume.
func is_free(index: int) -> bool:
	if loot != null:
		return index >= 0 and index < loot.slot_count and loot.is_slot_empty(index)
	return index >= 0 and index < slots.size() and not is_shut(index) 		and mirror.is_slot_empty(index) and not _blocked(index)


func _blocked(index: int) -> bool:
	return index < _blocked_slots.size() and _blocked_slots[index]


## Slot [param index] holds clutter that is no item (it never moves).
func is_blocked(index: int) -> bool:
	return index >= 0 and _blocked(index)


## `[volume, socket]` of slot [param index], or [].
func slot_at(index: int) -> Array:
	return slots[index] if index >= 0 and index < slots.size() else []


## Slot under [param view_pos] (pixels in [member view]), or -1.
func slot_under(view_pos: Vector2) -> int:
	for i in slot_nodes.size():
		var slot := slot_nodes[i]
		if slot.is_visible_in_tree() and slot.get_global_rect().has_point(view_pos):
			return i
	return -1


## Sheet pixels under the mouse, or (-1, -1) off the sheet.
func mouse_view_point() -> Vector2:
	if not visible or face == null:
		return Vector2(-1, -1)
	var uv := InventoryWindow.sheet_uv_for(face.get_local_mouse_position(), face.size,
		Vector2(_pixel_size), _fov, _inset, _y_rot + _tilt.y, _x_rot + _tilt.x)
	if uv.x < 0.0:
		return Vector2(-1, -1)
	return Vector2(uv.x * float(view.size.x), uv.y * float(view.size.y))


func _tick_tilt(delta: float) -> void:
	if face == null or face.size.x < 2.0 or face.size.y < 2.0:
		_tilt_target = Vector2.ZERO
	else:
		var n := (face.get_local_mouse_position() / face.size - Vector2(0.5, 0.5)) * 2.0
		if n.length() > 1.7:
			_tilt_target = Vector2.ZERO
		else:
			n.x = clampf(n.x, -1.0, 1.0)
			n.y = clampf(n.y, -1.0, 1.0)
			_tilt_target = Vector2(n.y, -n.x) * _hover_tilt
	var before := _tilt
	_tilt = _tilt.lerp(_tilt_target, clampf(_hover_speed * delta, 0.0, 1.0))
	if before.distance_squared_to(_tilt) > 0.00005 or _tilt_target.length_squared() > 0.00005:
		_apply_perspective()


func _apply_perspective() -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter(&"y_rot", _y_rot + _tilt.y)
	_mat.set_shader_parameter(&"x_rot", _x_rot + _tilt.x)
	_mat.set_shader_parameter(&"fov", _fov)
	_mat.set_shader_parameter(&"inset", _inset)
	_mat.set_shader_parameter(&"cull_back", true)
	face.offset_left = _rest.position.x + _shift.x
	face.offset_top = _rest.position.y + _shift.y
	face.offset_right = _rest.end.x + _shift.x
	face.offset_bottom = _rest.end.y + _shift.y


static func _label_of(c: StorageContainer) -> String:
	if c == null:
		return "Storage"
	var label := String(c.storage_label).strip_edges()
	if label == "" or label == "Storage":
		var named := c.interactable.display_name if c.interactable != null else ""
		label = named if named.strip_edges() != "" else "Storage"
	return label
