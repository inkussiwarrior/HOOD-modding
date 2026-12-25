class_name InventoryWindow
extends JuicyWindow

## Character sheet drawn on a perspective TextureRect. Tab opens it on
## Inventory; other pages are opened from the phone. RMB closes it.
## Inventory has two icon tabs: Pockets (grid) keeps the first-person
## view; Character (person) flies the camera off first-person so the body
## stands on the right, and Pockets flies it back. The Skills and Quests
## pages open on the body shot too.
##
## Storage mode ([method open_storage], E on an empty socket of open
## furniture storage): the same sheet on the left, a mirrored [StorageSheet]
## with one slot per socket on the right, and the camera stays in first
## person on the cabinet. LMB on a slot moves the stack across, a drag drops
## it on the slot under the mouse (both sheets live in their own
## SubViewports, so drags between them are routed here). Every transfer is a
## server request ([method Player.request_storage_put] / take); closing the
## window flies the moved stacks between the player and the sockets.
##
## Loot mode ([method bind_container], then `UIManager.open(&"inventory")`):
## the same two sheets for a container with a shared [Inventory] (dumpsters,
## lockpicked ATM guts, apartment stashes, body search, the heist crate). The
## right sheet shows its slots as they are; LMB moves a stack across
## (`request_move`), a drag places it (`request_exchange`), and closing tells
## the container (`request_loot_closed`). The server keeps every loot rule.
##
## MMB on a stack of 2 or more splits it on either sheet: the larger half
## stays, the smaller goes to the nearest empty slot ([method split_stack]),
## or, held and let go on an empty slot of the same sheet, there.

const SLOT_SCENE := "res://scenes/ui/inventory_slot.tscn"
const SHEET_SHADER := preload("res://shaders/ui_perspective_rect.gdshader")

@export_group("Perspective")
## Pixel size of the offscreen sheet.
@export var sheet_pixel_size := Vector2i(408, 504)
## Yaw in degrees. Positive turns the right edge away, toward the character.
@export var sheet_y_rot := 22.0
## Pitch in degrees. Negative tips the top slightly toward the camera.
@export var sheet_x_rot := -8.0
@export var sheet_fov := 70.0
## 0 = more 3D pop (mesh grows). 1 = stays inside the TextureRect.
@export var sheet_inset := 0.22
## Extra Balatro-style lean toward the cursor, in degrees.
@export var hover_tilt_degrees := 11.0
@export var hover_tilt_speed := 10.0
## Pixels from the scene pose. +X is right, +Y is down.
@export var sheet_screen_shift := Vector2(80.0, 40.0)

enum Tab { INVENTORY, SKILLS, QUESTS }

@onready var tab_bar: TabBar = %TabBar
@onready var sheet_title: Label = %SheetTitle
@onready var inventory_body: Control = %InventoryBody
@onready var skills_body: Control = %SkillsBody
@onready var quests_body: Control = %QuestsBody
@onready var sheet_tabs: TabContainer = %SheetTabs
@onready var worn_grid: GridContainer = %WornGrid
@onready var quickbar: HBoxContainer = %Quickbar
@onready var grid: GridContainer = %Grid
@onready var close_button: Button = %CloseButton
@onready var footer: Label = %Footer
@onready var active_quests: VBoxContainer = %ActiveQuests
@onready var active_quests_title: Label = %ActiveQuestsTitle

const POCKETS_FOOTER := "[2x LMB] Wear  [MMB] Split  [RMB] Close"
const STORAGE_FOOTER := "[LMB] Store  [MMB] Split  [RMB] Close"
## The same on a controller ([PadNav]): A picks a stack up and puts it down.
const POCKETS_FOOTER_PAD := "[A] Move  [Y] Wear / hold  [X] Split  [B] Close"
const STORAGE_FOOTER_PAD := "[A] Move  [Y] Store  [X] Split  [B] Close"
const DROP_FOOTER_PAD := "[RT] Drop"
## The drop key, on its own row under the footer keys: it shows while a
## stack is under the cursor ([method _sync_drop_key]) and keeps its row when
## hidden, so nothing moves as the cursor crosses the bag.
const DROP_FOOTER := "[drop_item] Drop"
const DROP_ACTION := "drop_item"
const CHARACTER_FOOTER := "[LMB] Take off"
## Quests tab footer while the cursor is on a quest's track pin.
const TRACK_FOOTER := QuestListView.TRACK_HINT
const UNTRACK_FOOTER := QuestListView.UNTRACK_HINT
## Quests tab: the track pin's square, px.
const TRACK_PIN_SIZE := 28.0
## Inventory tabs as glyph tiles over the TabContainer's (hidden) tab row,
## in [member sheet_tabs] order: pixel-art icon (nearest filter), tooltip.
const SHEET_TAB_GLYPHS: Array = [
	["res://assets/UI/Glyphs/grid.png", "Pockets"],
	["res://assets/UI/Glyphs/person.png", "Character"],
]
const SHEET_TAB_SIZE := Vector2(50, 40)
## [member sheet_tabs] index of the Character tab.
const CHARACTER_TAB := 1
## Storage mode: the window closes past this distance (metres) from the furniture.
const STORAGE_LEAVE := 3.6
## Loot mode: the window closes past this distance (metres) from the container
## (a teleport or a shove; the server checks the real reach on every move).
const LOOT_LEAVE := 8.0
## Pixels the mouse may travel between press and release for a click.
const CLICK_SLOP := 6.0

var _player: Player
var _slots: Array[InventorySlot] = []
var _worn_slots: Array[InventorySlot] = []
var _slot_scene: PackedScene
var _tab_tiles: Array[StoreBuildPanel.TabTile] = []
var _focus_index: int = -1
var _tab: Tab = Tab.INVENTORY
var _sheet_mat: ShaderMaterial
var _sheet_hovering := false
var _cursor_tilt := Vector2.ZERO
var _cursor_tilt_target := Vector2.ZERO
var _face_rest := Rect2()
## Quests tab footer keys: the hovered track pin's hint, or "".
var _quest_hint := ""
## The Quests tab's list ([method _build_quest_list]).
var _quest_list: QuestListView
## Controller pick and place ([method pad_press]): the face (1 bag, 2 storage)
## and slot of the stack in hand, the slot node and its bracket mark.
var _pad_held_face := 0
var _pad_held_index := -1
var _pad_held_slot: InventorySlot
var _pad_held_mark: Juicy.HoverBrackets
var _pad_rt := false
## The footer's drop key row ([constant DROP_FOOTER]).
var _drop_hint: HFlowContainer
var _drop_overlay: Control
var _drop_panel: Control
var _drop_title: Label
var _drop_edit: LineEdit
var _drop_slot: int = -1
var _drop_max: int = 0
## Storage mode: the furniture shown on the right, or null.
var _storage: StorageContainer
## Storage mode: where the crosshair was when it opened (world). LMB on a
## bag slot fills the free socket nearest to it.
var _storage_anchor := Vector3.INF
## Loot mode: the container on the right (has `inventory`, `request_move`,
## `request_exchange`), or null.
var _loot: Node
var _box: StorageSheet
## Sheet under the mouse: 0 none, 1 the bag, 2 the storage sheet.
var _hover_face := 0
## LMB press for a click: face, slot index, where, and whether it dragged.
var _press_face := 0
var _press_index := -1
var _press_at := Vector2.ZERO
var _press_dragged := false
## Icon that follows the mouse while a slot is dragged over the other sheet,
## or while an MMB split is carried.
var _drag_ghost: TextureRect
## MMB press for a split: face (0 none), slot index and where.
var _split_face := 0
var _split_index := -1
var _split_at := Vector2.ZERO


func _on_ready_configured() -> void:
	_slot_scene = load(SLOT_SCENE)
	_setup_world_sheet()
	# The card lives inside SheetView, so the generic window chrome never sees
	# it. Same padding as before so the sheet keeps its exact layout.
	var card := get_node_or_null(^"SheetView/Panel") as PanelContainer
	if card != null:
		var style := UITheme.window_style(false)
		style.content_margin_left = 8
		style.content_margin_right = 8
		style.content_margin_top = 6
		style.content_margin_bottom = 6
		card.add_theme_stylebox_override("panel", style)
	if sheet_tabs != null:
		sheet_tabs.add_theme_stylebox_override("panel", UITheme.empty(0))
		if not sheet_tabs.tab_changed.is_connected(_on_sheet_tab_changed):
			sheet_tabs.tab_changed.connect(_on_sheet_tab_changed)
	_build_worn_slots()
	_build_sheet_tab_tiles()
	if tab_bar != null:
		tab_bar.visible = false
	close_button.pressed.connect(close)
	UIManager.local_player_changed.connect(_bind_player)
	# The list follows QuestLog / Gangs itself.
	_build_quest_list()
	if UIManager.local_player != null:
		_bind_player(UIManager.local_player)
	_focus_index = -1
	_apply_tab()
	_ensure_ghost()
	_build_drop_prompt()
	set_process(false)
	Pad.device_changed.connect(_on_pad_device)


func set_tab(id: StringName) -> void:
	var next := Tab.INVENTORY
	match id:
		&"skills":
			next = Tab.SKILLS
		&"quests":
			next = Tab.QUESTS
		_:
			next = Tab.INVENTORY
	_tab = next
	_apply_tab()
	_sync_world_view()


func current_tab_id() -> StringName:
	match _tab:
		Tab.SKILLS:
			return &"skills"
		Tab.QUESTS:
			return &"quests"
		_:
			return &"inventory"


func _apply_tab() -> void:
	if inventory_body == null:
		return
	if sheet_title != null:
		sheet_title.text = _tab_title()
	inventory_body.visible = _tab == Tab.INVENTORY
	skills_body.visible = _tab == Tab.SKILLS
	quests_body.visible = _tab == Tab.QUESTS
	# The keys draw in their own row next to the (hidden) footer label, so the
	# label's visibility alone would leave them up on Skills and Quests.
	_sync_footer()
	if _tab == Tab.QUESTS:
		_refresh_quests()
	if not is_open:
		return
	var body := inventory_body
	if _tab == Tab.SKILLS:
		body = skills_body
	elif _tab == Tab.QUESTS:
		body = quests_body
	Juicy.punch(body, 1.02, 0.22)


func _tab_title() -> String:
	match _tab:
		Tab.SKILLS:
			return "Skills"
		Tab.QUESTS:
			return "Quests"
		_:
			return "Inventory"


func _bind_player(player: Node) -> void:
	if _player != null and _player.inventory != null:
		if _player.inventory.changed.is_connected(_rebuild):
			_player.inventory.changed.disconnect(_rebuild)
		if _player.inventory.selected_changed.is_connected(_on_selected_changed):
			_player.inventory.selected_changed.disconnect(_on_selected_changed)
		if _player.armor_changed.is_connected(_refresh_worn_slots):
			_player.armor_changed.disconnect(_refresh_worn_slots)
		if _player.armor_wear_changed.is_connected(_refresh_worn_slots):
			_player.armor_wear_changed.disconnect(_refresh_worn_slots)
	_player = player as Player
	if _player == null:
		return
	if not _player.inventory.changed.is_connected(_rebuild):
		_player.inventory.changed.connect(_rebuild)
	if not _player.inventory.selected_changed.is_connected(_on_selected_changed):
		_player.inventory.selected_changed.connect(_on_selected_changed)
	if not _player.armor_changed.is_connected(_refresh_worn_slots):
		_player.armor_changed.connect(_refresh_worn_slots)
	if not _player.armor_wear_changed.is_connected(_refresh_worn_slots):
		_player.armor_wear_changed.connect(_refresh_worn_slots)
	_rebuild()


func _on_selected_changed(_index: int) -> void:
	_refresh_selection()


## Storage mode: the bag on the left, [param c]'s sockets on the right.
## [param anchor]: the socket point the crosshair was on (world).
func open_storage(c: StorageContainer, anchor: Vector3 = Vector3.INF) -> void:
	if c == null or not is_instance_valid(c):
		return
	if is_open:
		close_immediate()
	_loot = null
	_storage = c
	_storage_anchor = anchor
	_ensure_box()
	_box.bind_container(c)
	set_tab(&"inventory")
	if sheet_tabs != null:
		sheet_tabs.current_tab = 0
	UIManager.open(&"inventory")


## Loot mode: [param node] (or the first parent that is a loot container)
## on the right. Call before `UIManager.open(&"inventory")`. Rebinding the
## container already up does nothing.
func bind_container(node: Node) -> void:
	var c := node
	while c != null and not is_loot_container(c):
		c = c.get_parent()
	if c == null:
		return
	if is_open and c == loot_container():
		return
	if is_open:
		close_immediate()
	_storage = null
	_loot = c
	_ensure_box()
	_box.bind_inventory(c.get("inventory") as Inventory, loot_title(c))
	set_tab(&"inventory")
	if sheet_tabs != null:
		sheet_tabs.current_tab = 0


## [param node] holds a shared inventory the loot mode can show.
static func is_loot_container(node: Node) -> bool:
	return node != null and node.has_method(&"request_move") and node.has_method(&"request_exchange") \
		and node.get("inventory") is Inventory


## The right sheet's title for loot container [param node].
static func loot_title(node: Node) -> String:
	var label: Variant = node.get("storage_label") if node != null else null
	if typeof(label) == TYPE_STRING and String(label).strip_edges() != "":
		return String(label)
	return "Storage"


## Opens the bag beside loot container [param node] (see [method bind_container]).
static func open_loot(node: Node) -> void:
	var sheet := UIManager.find_window(&"inventory") as InventoryWindow
	if sheet == null:
		push_warning("InventoryWindow: no inventory window to loot %s" % node)
		return
	sheet.bind_container(node)
	if sheet.loot_container() != null:
		UIManager.open(&"inventory")


## The furniture storage mode is showing, or null.
func storage_container() -> StorageContainer:
	return _storage if is_instance_valid(_storage) else null


## The loot container on the right, or null.
func loot_container() -> Node:
	return _loot if _loot != null and is_instance_valid(_loot) else null


## The storage sheet (for tests).
func storage_sheet() -> StorageSheet:
	return _box


## Two sheets up: furniture sockets or a loot container.
func _storage_mode() -> bool:
	return (_storage != null and is_instance_valid(_storage)) or _loot_mode()


func _loot_mode() -> bool:
	return _loot != null and is_instance_valid(_loot)


func _ensure_box() -> void:
	if _box != null:
		return
	_box = StorageSheet.new()
	add_child(_box)
	move_child(_box, (%HitCatch as Control).get_index())
	_box.setup(sheet_pixel_size, sheet_y_rot, sheet_x_rot, sheet_fov, sheet_inset,
		sheet_screen_shift, hover_tilt_degrees, hover_tilt_speed, _on_box_transfer, _on_box_clicked)


func _ensure_ghost() -> void:
	if _drag_ghost != null:
		return
	_drag_ghost = TextureRect.new()
	_drag_ghost.name = "DragGhost"
	_drag_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_ghost.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_drag_ghost.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_drag_ghost.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_drag_ghost.size = Vector2(48, 48)
	_drag_ghost.modulate.a = 0.85
	_drag_ghost.visible = false
	add_child(_drag_ghost)


func _on_before_open() -> void:
	_rebuild()
	_refresh_quests()
	_apply_tab()
	if _storage_mode():
		_box.open_sheet()
	elif wants_body_view():
		_enter_world_view()
	_sync_footer()
	_set_sheet_live(true)
	_apply_sheet_perspective()
	set_process(true)


func _pop_target() -> Control:
	var face := get_node_or_null(^"%SheetFace") as Control
	return face if face != null else _panel


func close() -> void:
	if _drop_prompt_open():
		_hide_drop_prompt()
		return
	super.close()


func _on_before_close() -> void:
	_pad_drop_hold()
	_hide_drop_prompt()
	if _loot != null:
		_box.close_sheet()
		_end_drags()
		if is_instance_valid(_loot) and _loot.has_method(&"request_loot_closed"):
			_loot.call(&"request_loot_closed")
	elif _storage != null:
		_box.close_sheet()
		_end_drags()
		var player := UIManager.local_player as Player
		if player != null:
			player.request_storage_closed()
		# A chest of drawers slides its trays back once the last window shuts.
		if is_instance_valid(_storage) and _storage.has_method(&"storage_window_closed"):
			_storage.call(&"storage_window_closed")
	else:
		_exit_world_view()
	set_process(false)
	_sheet_hovering = false
	_cursor_tilt = Vector2.ZERO
	_cursor_tilt_target = Vector2.ZERO


func _on_after_close() -> void:
	_set_sheet_live(false)
	if _box != null:
		_box.set_live(false)
	_storage = null
	_loot = null
	_hover_face = 0
	_sync_footer()


func _enter_world_view() -> void:
	var player := UIManager.local_player as Player
	if player != null:
		player.enter_inventory_view()


func _exit_world_view() -> void:
	var player := UIManager.local_player as Player
	if player != null:
		player.exit_inventory_view()


func _setup_world_sheet() -> void:
	var sheet_view := %SheetView as SubViewport
	var face := %SheetFace as TextureRect
	if sheet_view == null or face == null:
		return
	sheet_view.size = sheet_pixel_size
	_face_rest = Rect2(face.offset_left, face.offset_top,
		face.offset_right - face.offset_left, face.offset_bottom - face.offset_top)
	_sheet_mat = ShaderMaterial.new()
	_sheet_mat.shader = SHEET_SHADER
	face.material = _sheet_mat
	face.texture = sheet_view.get_texture()
	var catcher := %HitCatch as Control
	if catcher != null:
		catcher.gui_input.connect(_on_sheet_gui_input)
	_apply_sheet_perspective()


func _set_sheet_live(live: bool) -> void:
	var sheet_view := %SheetView as SubViewport
	if sheet_view == null:
		return
	sheet_view.size = sheet_pixel_size
	sheet_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if live \
		else SubViewport.UPDATE_DISABLED


func _process(delta: float) -> void:
	if not is_open:
		return
	if _storage != null or _loot != null:
		if not _storage_still_usable():
			close()
			return
		_box.tick(delta)
	_update_drag_ghost()
	var before := _cursor_tilt
	_tick_cursor_tilt(delta)
	if before.distance_squared_to(_cursor_tilt) < 0.00005 \
			and _cursor_tilt_target.length_squared() < 0.00005:
		return
	_apply_sheet_perspective()


func _live_y_rot() -> float:
	return sheet_y_rot + _cursor_tilt.y


func _live_x_rot() -> float:
	return sheet_x_rot + _cursor_tilt.x


func _tick_cursor_tilt(delta: float) -> void:
	var face := %SheetFace as TextureRect
	if face == null or face.size.x < 2.0 or face.size.y < 2.0:
		_cursor_tilt_target = Vector2.ZERO
	else:
		var n := (face.get_local_mouse_position() / face.size - Vector2(0.5, 0.5)) * 2.0
		if n.length() > 1.7:
			_cursor_tilt_target = Vector2.ZERO
		else:
			n.x = clampf(n.x, -1.0, 1.0)
			n.y = clampf(n.y, -1.0, 1.0)
			_cursor_tilt_target = Vector2(n.y, -n.x) * hover_tilt_degrees
	var w := clampf(hover_tilt_speed * delta, 0.0, 1.0)
	_cursor_tilt = _cursor_tilt.lerp(_cursor_tilt_target, w)


func _apply_sheet_perspective() -> void:
	if _sheet_mat == null:
		return
	_sheet_mat.set_shader_parameter(&"y_rot", _live_y_rot())
	_sheet_mat.set_shader_parameter(&"x_rot", _live_x_rot())
	_sheet_mat.set_shader_parameter(&"fov", sheet_fov)
	_sheet_mat.set_shader_parameter(&"inset", sheet_inset)
	_sheet_mat.set_shader_parameter(&"cull_back", true)
	var face := %SheetFace as TextureRect
	if face != null:
		face.offset_left = _face_rest.position.x + sheet_screen_shift.x
		face.offset_top = _face_rest.position.y + sheet_screen_shift.y
		face.offset_right = _face_rest.end.x + sheet_screen_shift.x
		face.offset_bottom = _face_rest.end.y + sheet_screen_shift.y


func _on_sheet_gui_input(event: InputEvent) -> void:
	if not is_open:
		return
	var mouse := event as InputEventMouse
	if mouse == null:
		return
	if mouse is InputEventMouseButton:
		var mb := mouse as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			close()
			accept_event()
			return
	var face := %SheetFace as TextureRect
	var sheet_view := %SheetView as SubViewport
	if face == null or sheet_view == null:
		return
	var bag_at := Vector2(-1, -1)
	var uv := _sheet_uv(face.get_local_mouse_position(), face.size)
	if uv.x >= 0.0:
		bag_at = Vector2(uv.x * float(sheet_view.size.x), uv.y * float(sheet_view.size.y))
	var box_at := _box.mouse_view_point() if _storage_mode() and _box != null else Vector2(-1, -1)
	var over := 2 if box_at.x >= 0.0 else (1 if bag_at.x >= 0.0 else 0)
	if over != _hover_face:
		# Leaving a sheet: its hovers (and a drag preview) go off it.
		var left := _face_view(_hover_face)
		if left != null:
			_push_sheet_mouse(left, mouse, Vector2(-8, -8))
		_hover_face = over
	_sheet_hovering = over == 1
	if _storage_mode():
		_storage_mouse(mouse, over, bag_at if over == 1 else box_at)
	var middle := mouse as InputEventMouseButton
	if middle != null and middle.button_index == MOUSE_BUTTON_MIDDLE:
		_split_mouse(middle, over, bag_at if over == 1 else box_at)
	if over == 0:
		_end_stray_drag(mouse)
		return
	_push_sheet_mouse(_face_view(over), mouse, bag_at if over == 1 else box_at)
	accept_event()


func _face_view(which: int) -> SubViewport:
	if which == 1:
		return %SheetView as SubViewport
	if which == 2 and _box != null:
		return _box.view
	return null


## A drag let go of off both sheets: the viewport it started in still
## thinks it is dragging. End it there.
func _end_stray_drag(mouse: InputEventMouse) -> void:
	var mb := mouse as InputEventMouseButton
	if mb == null or mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	for which: int in [1, 2]:
		var vp := _face_view(which)
		if vp != null and vp.gui_is_dragging():
			_push_sheet_mouse(vp, mouse, Vector2(-8, -8))


## Storage mode clicks and drags between the sheets. A click is a press and
## release on the same slot without a drag; a drop on the other sheet is
## read from the viewport the drag started in.
func _storage_mouse(mouse: InputEventMouse, over: int, at: Vector2) -> void:
	for which: int in [1, 2]:
		var vp := _face_view(which)
		if vp != null and vp.gui_is_dragging():
			_press_dragged = true
	var mb := mouse as InputEventMouseButton
	if mb == null or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	if mb.pressed:
		_press_face = over
		_press_index = _slot_index_at(over, at)
		_press_at = mb.position
		_press_dragged = false
		return
	var source := 0
	for which: int in [1, 2]:
		var vp := _face_view(which)
		if vp != null and vp.gui_is_dragging():
			source = which
	if source != 0 and over != source:
		var data: Variant = _face_view(source).gui_get_drag_data()
		_push_sheet_mouse(_face_view(source), mouse, Vector2(-8, -8))
		if over != 0:
			_drop_across(source, data, _slot_index_at(over, at))
	elif source == 0 and not _press_dragged and over != 0 and over == _press_face \
			and mb.position.distance_to(_press_at) <= CLICK_SLOP:
		var index := _slot_index_at(over, at)
		if index >= 0 and index == _press_index:
			_storage_click(over, index)
	_press_face = 0
	_press_index = -1


func _slot_index_at(which: int, at: Vector2) -> int:
	if which == 2 and _box != null:
		return _box.slot_under(at)
	if which == 1:
		for slot: InventorySlot in _slots:
			if slot != null and slot.is_visible_in_tree() and slot.get_global_rect().has_point(at):
				return slot.slot_index
	return -1


## LMB on a bag slot stores the stack, on a socket takes it.
func _storage_click(which: int, index: int) -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	if _loot_mode():
		_loot_move(which, index)
		return
	if which == 1:
		_put_from_bag(player, index, -1)
	elif which == 2:
		_take_to_bag(player, index, -1)


## A drag from [param source] let go on slot [param index] of the other sheet.
func _drop_across(source: int, data: Variant, index: int) -> void:
	var player := UIManager.local_player as Player
	if player == null or typeof(data) != TYPE_DICTIONARY:
		return
	var from := int((data as Dictionary).get("index", -1))
	if _loot_mode():
		if index < 0:
			_loot_move(source, from)
		else:
			_loot_exchange(source, from, 2 if source == 1 else 1, index)
		return
	if source == 1:
		_put_from_bag(player, from, index)
	else:
		_take_to_bag(player, from, index)


## Bag slot [param bag_index] onto storage slot [param box_index] (-1: the
## first free one).
func _put_from_bag(player: Player, bag_index: int, box_index: int) -> void:
	if bag_index < 0 or player.inventory.is_slot_empty(bag_index) or _box == null:
		return
	var vol: StorageVolume = null
	var socket := -1
	var pair := _box.slot_at(box_index)
	if not pair.is_empty() and not _box.is_shut(box_index) 			and not (pair[0] as StorageVolume).takes(player.inventory.slot_id(bag_index)):
		# Dragged onto a drawer slot: a jerry can or kit does not go in
		# (a click still finds it a shelf or cabinet slot, on the server).
		UIManager.toast(StorageVolume.TOO_BIG_TEXT, UIManager.ToastKind.WARN)
		return
	if pair.is_empty() or _box.is_shut(box_index):
		pair = _box.slot_at(_box.nearest_free(_storage_anchor))
	if not pair.is_empty():
		vol = pair[0]
		socket = int(pair[1])
	if vol == null:
		for v: StorageVolume in StorageSockets.volumes_of(_storage):
			if v.is_open():
				vol = v
				break
	if vol == null:
		return
	player.request_storage_put(vol, socket, bag_index)
	Sfx.play_ui(&"ui_click", -14.0)
	_punch_slot(1, bag_index)


## Storage slot [param box_index] into bag slot [param bag_index] (-1: the
## first slot with room).
func _take_to_bag(player: Player, box_index: int, bag_index: int) -> void:
	if _box == null or _box.is_shut(box_index):
		return
	var pair := _box.slot_at(box_index)
	var id := _box.mirror.slot_id(box_index) if _box.mirror != null else &""
	if pair.is_empty() or id == &"":
		return
	player.request_storage_take(pair[0] as StorageVolume, int(pair[1]), id, bag_index)
	Sfx.play_ui(&"ui_click", -14.0)
	_punch_slot(2, box_index)


## Loot mode: the stack on slot [param index] of sheet [param which] goes to
## the other side, first slot with room (the container's `request_move`).
func _loot_move(which: int, index: int) -> void:
	var inv := _sheet_inventory(which)
	if inv == null or index < 0 or inv.is_slot_empty(index):
		return
	_loot.call(&"request_move", which == 2, index)
	Sfx.play_ui(&"ui_click", -14.0)
	_punch_slot(which, index)


## Loot mode: slot [param from] of sheet [param source] onto slot [param to]
## of sheet [param dest] (the container's `request_exchange`).
func _loot_exchange(source: int, from: int, dest: int, to: int) -> void:
	if from < 0 or to < 0 or (source == dest and from == to):
		return
	_loot.call(&"request_exchange", source == 2, from, dest == 2, to)
	Sfx.play_ui(&"ui_click", -14.0)
	_punch_slot(dest, to)


## The inventory shown on sheet [param which] (1 the bag, 2 the right sheet).
func _sheet_inventory(which: int) -> Inventory:
	if which == 1:
		return _player.inventory if _player != null else null
	if which == 2 and _box != null:
		return _box.shown()
	return null


func _punch_slot(which: int, index: int) -> void:
	var slot: InventorySlot = null
	if which == 1 and index >= 0 and index < _slots.size():
		slot = _slots[index]
	elif which == 2 and _box != null and index >= 0 and index < _box.slot_nodes.size():
		slot = _box.slot_nodes[index]
	if slot != null:
		Juicy.punch(slot, 1.14, 0.3)


## MMB: a press picks the stack, the release splits it. Let go on the same
## slot (or without moving): the half goes to the nearest empty slot; on an
## empty slot of the same sheet: there. Anywhere else nothing happens.
func _split_mouse(mb: InputEventMouseButton, over: int, at: Vector2) -> void:
	if mb.pressed:
		_split_face = over
		_split_index = _slot_index_at(over, at)
		_split_at = mb.position
		return
	var face := _split_face
	var from := _split_index
	_split_face = 0
	_split_index = -1
	if face == 0 or from < 0 or over != face:
		return
	var to := _slot_index_at(over, at)
	if to == from or mb.position.distance_to(_split_at) <= CLICK_SLOP:
		to = -1
	elif to < 0:
		return
	split_stack(face, from, to)


## Splits the stack on slot [param index] of sheet [param which] (1 the bag,
## 2 the storage sheet): the smaller half goes to empty slot [param to], or
## the nearest free one when -1. A stack of one does nothing; a full sheet
## shakes the slot and says so. True when the request went out.
func split_stack(which: int, index: int, to: int = -1) -> bool:
	var player := UIManager.local_player as Player
	if player == null:
		return false
	if which == 1:
		return _split_bag(player, index, to)
	if which == 2:
		return _split_socket(player, index, to)
	return false


## The bag's grid width for [method Inventory.nearest_empty]: the quick
## slots are its first row when the grid is as wide as they are.
func _bag_columns() -> int:
	return grid.columns if grid != null and grid.columns == Inventory.HOTBAR_SIZE else 0


func _split_bag(player: Player, index: int, to: int) -> bool:
	var inv := player.inventory
	if not Inventory.can_split(inv.get_slot(index)):
		return false
	if to >= 0 and not inv.is_slot_empty(to):
		return false
	var dest := to if to >= 0 else inv.nearest_empty(index, _bag_columns())
	if dest < 0:
		if index < _slots.size():
			_slots[index].deny_split()
		return false
	inv.request_split(index, dest, inv.slot_id(index), _bag_columns())
	Sfx.play_ui(&"ui_click", -14.0)
	_punch_slot(1, index)
	_punch_slot(1, dest)
	return true


func _split_socket(player: Player, index: int, to: int) -> bool:
	if _loot_mode():
		return _split_loot(index, to)
	if _box == null or _box.mirror == null or _box.is_shut(index):
		return false
	var pair := _box.slot_at(index)
	if pair.is_empty() or not Inventory.can_split(_box.mirror.get_slot(index)):
		return false
	if to >= 0 and not _box.is_free(to):
		return false
	var vol := pair[0] as StorageVolume
	var dest := to if to >= 0 else _box.nearest_free(vol.to_global(vol.socket_point(int(pair[1]))))
	if dest < 0:
		if index < _box.slot_nodes.size():
			_box.slot_nodes[index].deny_split()
		return false
	var target := _box.slot_at(dest)
	player.request_storage_split(vol, int(pair[1]), _box.mirror.slot_id(index),
		target[0] as StorageVolume, int(target[1]))
	Sfx.play_ui(&"ui_click", -14.0)
	_punch_slot(2, index)
	_punch_slot(2, dest)
	return true


## Loot mode MMB: the shared inventory splits like the bag (the container's
## `allows_split` is the server's reach check).
func _split_loot(index: int, to: int) -> bool:
	var inv := _box.shown() if _box != null else null
	if inv == null or not Inventory.can_split(inv.get_slot(index)):
		return false
	if to >= 0 and not inv.is_slot_empty(to):
		return false
	var dest := to if to >= 0 else inv.nearest_empty(index, StorageSheet.LOOT_COLUMNS)
	if dest < 0:
		if index < _box.slot_nodes.size():
			_box.slot_nodes[index].deny_split()
		return false
	inv.request_split(index, dest, inv.slot_id(index), StorageSheet.LOOT_COLUMNS)
	Sfx.play_ui(&"ui_click", -14.0)
	_punch_slot(2, index)
	_punch_slot(2, dest)
	return true


## Box slots: RMB closes (LMB is a release click, [method _storage_mouse]).
func _on_box_clicked(_index: int, button: int) -> void:
	if button == MOUSE_BUTTON_RIGHT:
		close()


## A drop inside the storage sheet (slot onto slot of the same sheet): the
## stack moves there, stacks onto the same item or swaps. Loot slots swap or
## merge on the server; sockets through [method Player.request_storage_move].
func _on_box_transfer(from_inv: Inventory, from_index: int, to_inv: Inventory,
		to_index: int) -> void:
	if _box == null or from_inv != _box.shown() or to_inv != from_inv or from_index == to_index:
		return
	if _loot_mode():
		_loot_exchange(2, from_index, 2, to_index)
		return
	_move_socket(from_index, to_index)


## Storage slot [param from] onto storage slot [param to] (sockets of the
## same piece). A shut drawer or door, or clutter on either end, refuses.
func _move_socket(from: int, to: int) -> void:
	var player := UIManager.local_player as Player
	if player == null or _box == null or _box.mirror == null:
		return
	var id := _box.mirror.slot_id(from)
	var a := _box.slot_at(from)
	var b := _box.slot_at(to)
	if id == &"" or a.is_empty() or b.is_empty() or _box.is_shut(from) or _box.is_shut(to) \
			or _box.is_blocked(to):
		return
	player.request_storage_move(a[0] as StorageVolume, int(a[1]), id, b[0] as StorageVolume, int(b[1]))
	Sfx.play_ui(&"ui_click", -14.0)
	_punch_slot(2, to)


func _end_drags() -> void:
	for which: int in [1, 2]:
		var vp := _face_view(which)
		if vp != null and vp.gui_is_dragging():
			vp.gui_cancel_drag()
	_split_face = 0
	_split_index = -1
	if _drag_ghost != null:
		_drag_ghost.visible = false


## Over the other sheet mid-drag, the slot's icon follows the mouse here
## (the drag preview lives in, and is clipped to, the sheet it left). A
## carried MMB split shows its stack's icon the same way.
func _update_drag_ghost() -> void:
	if _drag_ghost == null:
		return
	if _split_face != 0 and _split_index >= 0:
		var mouse := get_local_mouse_position()
		var inv := _sheet_inventory(_split_face)
		var row := inv.get_slot(_split_index) if inv != null else {}
		if Inventory.can_split(row) and mouse.distance_to(_split_at) > CLICK_SLOP:
			_drag_ghost.texture = ItemDB.icon(StringName(row.get("id", &"")))
			_drag_ghost.position = mouse - _drag_ghost.size * 0.5
			_drag_ghost.visible = true
		else:
			_drag_ghost.visible = false
		return
	if not _storage_mode():
		_drag_ghost.visible = false
		return
	var source := 0
	for which: int in [1, 2]:
		var vp := _face_view(which)
		if vp != null and vp.gui_is_dragging():
			source = which
	if source == 0 or source == _hover_face:
		_drag_ghost.visible = false
		return
	var data: Variant = _face_view(source).gui_get_drag_data()
	var inv := instance_from_id(int((data as Dictionary).get("inventory", 0))) as Inventory \
		if typeof(data) == TYPE_DICTIONARY else null
	if inv == null:
		_drag_ghost.visible = false
		return
	_drag_ghost.texture = ItemDB.icon(inv.slot_id(int((data as Dictionary).get("index", -1))))
	_drag_ghost.position = get_local_mouse_position() - _drag_ghost.size * 0.5
	_drag_ghost.visible = true


## Storage mode: the furniture is still there (not moved away, destroyed or
## picked up), open and in reach.
func _storage_still_usable() -> bool:
	var player := UIManager.local_player as Player
	if player == null or player.is_dead() or player.is_in_vehicle():
		return false
	if _loot != null:
		# Validity first: casting a freed loot bag or body errors.
		if not is_instance_valid(_loot):
			return false
		var at := _loot as Node3D
		return _loot.is_inside_tree() and at != null \
			and player.global_position.distance_to(at.global_position) <= LOOT_LEAVE
	if not StorageSockets.present(_storage):
		return false
	for vol: StorageVolume in StorageSockets.volumes_of(_storage):
		var reach := STORAGE_LEAVE + vol.size.length() * 0.5
		if vol.is_open() and player.aim_origin().distance_to(vol.global_position) <= reach:
			return true
	return false


func _push_sheet_mouse(sheet_view: SubViewport, source: InputEventMouse, dest: Vector2) -> void:
	var copy := source.duplicate() as InputEventMouse
	if copy == null:
		return
	copy.position = dest
	copy.global_position = dest
	sheet_view.push_input(copy, true)


func _sheet_uv(local_pos: Vector2, rect_size: Vector2) -> Vector2:
	return sheet_uv_for(local_pos, rect_size, Vector2(sheet_pixel_size), sheet_fov, sheet_inset,
		_live_y_rot(), _live_x_rot())


## Texture UV under [param local_pos] on a sheet face of [param rect_size]
## drawn by ui_perspective_rect with these settings, or (-1, -1) off it.
static func sheet_uv_for(local_pos: Vector2, rect_size: Vector2, tex: Vector2, fov: float,
		inset: float, y_rot: float, x_rot: float) -> Vector2:
	if rect_size.x < 2.0 or rect_size.y < 2.0:
		return Vector2(-1, -1)
	var t := tan(deg_to_rad(fov) * 0.5)
	if absf(t) < 0.001:
		return Vector2(-1, -1)
	var grow := t * (1.0 - inset)
	var denom := rect_size + tex * grow
	if denom.x < 0.001 or denom.y < 0.001:
		return Vector2(-1, -1)
	var mesh_uv := (local_pos + tex * grow * 0.5) / denom
	if mesh_uv.x < -0.001 or mesh_uv.x > 1.001 or mesh_uv.y < -0.001 or mesh_uv.y > 1.001:
		return Vector2(-1, -1)
	var sin_b := sin(deg_to_rad(y_rot))
	var cos_b := cos(deg_to_rad(y_rot))
	var sin_c := sin(deg_to_rad(x_rot))
	var cos_c := cos(deg_to_rad(x_rot))
	var basis := Basis(
		Vector3(cos_b, 0.0, -sin_b),
		Vector3(sin_b * sin_c, cos_c, cos_b * sin_c),
		Vector3(sin_b * cos_c, -sin_c, cos_b * cos_c))
	var p := basis * Vector3(mesh_uv.x - 0.5, mesh_uv.y - 0.5, 0.5 / t)
	var v := (0.5 / t) + 0.5
	p.x *= v * basis.z.z
	p.y *= v * basis.z.z
	if p.z <= 0.0:
		return Vector2(-1, -1)
	var mapped := Vector2(p.x / p.z, p.y / p.z) - Vector2(v * basis.z.x, v * basis.z.y)
	if maxf(absf(mapped.x), absf(mapped.y)) > 0.5:
		return Vector2(-1, -1)
	var tex_uv := mapped + Vector2(0.5, 0.5)
	if tex_uv.x < 0.0 or tex_uv.x > 1.0 or tex_uv.y < 0.0 or tex_uv.y > 1.0:
		return Vector2(-1, -1)
	return tex_uv


func _rebuild() -> void:
	if _player == null:
		return
	var inv := _player.inventory
	var wanted := inv.slot_count

	while _slots.size() < wanted:
		var index := _slots.size()
		var slot := _slot_scene.instantiate() as InventorySlot
		slot.interactive = true
		slot.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slot.show_hotkey = index < Inventory.HOTBAR_SIZE
		_slot_host(index).add_child(slot)
		slot.bind(inv, index)
		slot.clicked.connect(_on_slot_clicked)
		slot.double_clicked.connect(_on_slot_double_clicked)
		slot.mouse_entered.connect(_on_slot_hovered.bind(index))
		slot.mouse_exited.connect(_on_slot_unhovered.bind(index))
		_slots.append(slot)

	while _slots.size() > wanted:
		var last: InventorySlot = _slots.pop_back()
		last.queue_free()

	for i in _slots.size():
		_slots[i].bind(inv, i)
	_refresh_selection()
	_refresh_worn_slots()
	# A dropped last stack takes the drop key with it.
	_sync_footer()


func _slot_host(index: int) -> Control:
	if index < Inventory.HOTBAR_SIZE and quickbar != null:
		return quickbar
	return grid


func _refresh_selection() -> void:
	if _player == null:
		return
	for i in _slots.size():
		_slots[i].set_selected(i == _player.inventory.selected_index
			and i < Inventory.HOTBAR_SIZE)


func _on_slot_hovered(index: int) -> void:
	_focus_index = index
	_sync_footer()


func _on_slot_unhovered(index: int) -> void:
	if _focus_index == index:
		_focus_index = -1
	_sync_footer()


## The drop key works now: a stack in the bag is under the cursor on
## Pockets and no drop amount is being asked ([method _drop_hovered_item]).
func _can_drop_hovered() -> bool:
	if _player == null or _player.inventory == null or _drop_prompt_open() or _tab != Tab.INVENTORY:
		return false
	if sheet_tabs != null and sheet_tabs.current_tab == CHARACTER_TAB:
		return false
	var index := _hovered_slot_index()
	return index >= 0 and not _player.inventory.is_slot_empty(index)


func _input(event: InputEvent) -> void:
	if not is_open or _tab != Tab.INVENTORY:
		return
	if _drop_prompt_open():
		if event.is_action_pressed(&"ui_accept"):
			_confirm_drop_prompt()
			get_viewport().set_input_as_handled()
		return
	if event.is_echo() or not event.is_action_pressed(&"drop_item"):
		return
	if _drop_hovered_item():
		get_viewport().set_input_as_handled()


func _hovered_slot_index() -> int:
	for slot: InventorySlot in _slots:
		if slot != null and is_instance_valid(slot) and slot.is_hovered():
			return slot.slot_index
	return _focus_index


func _drop_hovered_item() -> bool:
	if _player == null or _player.inventory == null or _drop_prompt_open():
		return false
	var index := _hovered_slot_index()
	if index < 0 or _player.inventory.is_slot_empty(index):
		return false
	var have := _player.inventory.slot_count_at(index)
	if have <= 1:
		_player.inventory.request_drop(index, 1)
		Sfx.play_ui(&"ui_click", -14.0)
		return true
	_show_drop_prompt(index, have)
	return true


func _drop_prompt_open() -> bool:
	return _drop_overlay != null and _drop_overlay.visible


func _show_drop_prompt(index: int, have: int) -> void:
	_build_drop_prompt()
	_drop_slot = index
	_drop_max = have
	var id := _player.inventory.slot_id(index)
	var item := ItemDB.get_item(id)
	var label := item.display_name if item != null else String(id)
	_drop_title.text = "Drop %s  (1–%d)" % [label, have]
	_drop_edit.text = "1"
	_drop_overlay.visible = true
	UIManager.hide_item_tip()
	_drop_edit.grab_focus()
	_drop_edit.select_all()
	if _drop_panel != null:
		Juicy.pop_in(_drop_panel)
	Sfx.play_ui(&"ui_open", -16.0)
	_sync_footer()


func _hide_drop_prompt() -> void:
	if _drop_overlay != null:
		_drop_overlay.visible = false
	if _drop_edit != null:
		_drop_edit.release_focus()
	_drop_slot = -1
	_drop_max = 0
	_sync_footer()


func _set_drop_amount(amount: int) -> void:
	if _drop_edit == null:
		return
	_drop_edit.text = str(clampi(amount, 1, maxi(_drop_max, 1)))
	_drop_edit.caret_column = _drop_edit.text.length()


func _parsed_drop_amount() -> int:
	if _drop_edit == null:
		return 1
	return clampi(_drop_edit.text.to_int(), 1, maxi(_drop_max, 1))


func _confirm_drop_prompt() -> void:
	if not _drop_prompt_open() or _player == null or _player.inventory == null:
		return
	var index := _drop_slot
	var amount := _parsed_drop_amount()
	_hide_drop_prompt()
	if index < 0 or _player.inventory.is_slot_empty(index):
		return
	_player.inventory.request_drop(index, amount)
	Sfx.play_ui(&"ui_click", -14.0)


func _build_drop_prompt() -> void:
	if _drop_overlay != null:
		return
	_drop_overlay = Control.new()
	_drop_overlay.name = "DropPrompt"
	_drop_overlay.visible = false
	_drop_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_drop_overlay.set_meta(PadNav.MODAL_META, true)
	_drop_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_drop_overlay.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_drop_overlay.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(_drop_overlay)
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.5)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_meta(PadNav.SKIP_META, true)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.grow_horizontal = Control.GROW_DIRECTION_BOTH
	dim.grow_vertical = Control.GROW_DIRECTION_BOTH
	dim.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			_hide_drop_prompt()
			accept_event())
	_drop_overlay.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.grow_horizontal = Control.GROW_DIRECTION_BOTH
	center.grow_vertical = Control.GROW_DIRECTION_BOTH
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drop_overlay.add_child(center)
	_drop_panel = PanelContainer.new()
	_drop_panel.name = "Panel"
	_drop_panel.custom_minimum_size = Vector2(280, 0)
	center.add_child(_drop_panel)
	UITheme.apply_window_background(_drop_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_drop_panel.add_child(box)
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 16)
	pad.add_theme_constant_override("margin_top", 14)
	pad.add_theme_constant_override("margin_right", 16)
	pad.add_theme_constant_override("margin_bottom", 14)
	box.add_child(pad)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 10)
	pad.add_child(inner)
	_drop_title = UITheme.make_label("Drop item", UITheme.FONT_MD, UITheme.ACCENT, true)
	_drop_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	inner.add_child(_drop_title)
	_drop_edit = LineEdit.new()
	_drop_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_drop_edit.max_length = 4
	_drop_edit.placeholder_text = "1"
	_drop_edit.text_changed.connect(_on_drop_amount_changed)
	_drop_edit.text_submitted.connect(func(_t: String) -> void: _confirm_drop_prompt())
	inner.add_child(_drop_edit)
	var quick := HBoxContainer.new()
	quick.add_theme_constant_override("separation", 8)
	quick.alignment = BoxContainer.ALIGNMENT_CENTER
	inner.add_child(quick)
	quick.add_child(_drop_chip("1", func() -> void: _set_drop_amount(1)))
	quick.add_child(_drop_chip("Half", func() -> void: _set_drop_amount(maxi(_drop_max / 2, 1))))
	quick.add_child(_drop_chip("All", func() -> void: _set_drop_amount(_drop_max)))
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	inner.add_child(actions)
	actions.add_child(_drop_chip("Cancel", _hide_drop_prompt))
	actions.add_child(_drop_chip("Drop", _confirm_drop_prompt))
	UITheme.apply_tree(_drop_overlay)


func _drop_chip(caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	Juicy.attach(button)
	return button


func _on_drop_amount_changed(text: String) -> void:
	var digits := ""
	for i in text.length():
		var ch := text.substr(i, 1)
		if ch >= "0" and ch <= "9":
			digits += ch
	if digits != text:
		_drop_edit.text = digits
		_drop_edit.caret_column = digits.length()


func _on_sheet_tab_changed(_tab: int) -> void:
	_sync_footer()
	_sync_tab_tiles()
	_sync_world_view()


## The body shot is up: the Character tab, or the Skills / Quests pages.
## Pockets and storage stay in first person.
func wants_body_view() -> bool:
	if _storage_mode():
		return false
	return _tab != Tab.INVENTORY or sheet_tabs == null or sheet_tabs.current_tab == CHARACTER_TAB


## Blends the camera to the body shot or back to first person to match the
## open page (switching Pockets / Character while the sheet is up).
func _sync_world_view() -> void:
	if not is_open:
		return
	if wants_body_view():
		_enter_world_view()
	elif not _storage_mode():
		_exit_world_view()


func _build_sheet_tab_tiles() -> void:
	if sheet_tabs == null or inventory_body == null or not _tab_tiles.is_empty():
		return
	sheet_tabs.tabs_visible = false
	var row := HBoxContainer.new()
	row.name = "TabTiles"
	row.add_theme_constant_override("separation", 4)
	inventory_body.add_child(row)
	inventory_body.move_child(row, sheet_tabs.get_index())
	for i in SHEET_TAB_GLYPHS.size():
		var tile := StoreBuildPanel.TabTile.new()
		tile.name = "Tab_%s" % SHEET_TAB_GLYPHS[i][1]
		tile.picture = load(String(SHEET_TAB_GLYPHS[i][0])) as Texture2D
		tile.tooltip_text = String(SHEET_TAB_GLYPHS[i][1])
		tile.custom_minimum_size = SHEET_TAB_SIZE
		tile.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		Juicy.attach(tile)
		var index := i
		tile.pressed.connect(func() -> void:
			if sheet_tabs.current_tab != index:
				sheet_tabs.current_tab = index
				Sfx.play_ui(&"ui_click", -14.0))
		row.add_child(tile)
		_tab_tiles.append(tile)
	_sync_tab_tiles()


func _sync_tab_tiles() -> void:
	for i in _tab_tiles.size():
		_tab_tiles[i].set_active(sheet_tabs != null and sheet_tabs.current_tab == i)


func _sync_footer() -> void:
	if footer == null:
		return
	if _tab != Tab.INVENTORY:
		InputHints.show_in(footer, _quest_hint if _tab == Tab.QUESTS else "")
		return
	var character := sheet_tabs != null and sheet_tabs.current_tab == CHARACTER_TAB
	var pockets := STORAGE_FOOTER if _storage_mode() else POCKETS_FOOTER
	if Pad.using_pad:
		pockets = STORAGE_FOOTER_PAD if _storage_mode() else POCKETS_FOOTER_PAD
	InputHints.show_in(footer, CHARACTER_FOOTER if character else pockets)
	_sync_drop_key()


## The drop key row: there on Pockets (empty space while nothing can drop),
## lit while a stack is under the cursor ([method _can_drop_hovered]). True
## when it shows.
func _sync_drop_key() -> bool:
	if footer == null:
		return false
	var keys := footer.get_meta(&"key_line") as Control if footer.has_meta(&"key_line") else null
	if _drop_hint == null and keys != null:
		_drop_hint = InputHints.key_line(DROP_FOOTER_PAD if Pad.using_pad else DROP_FOOTER, footer.get_theme_font_size(&"font_size"),
			footer.get_theme_color(&"font_color"))
		_drop_hint.name = "DropHint"
		_drop_hint.alignment = FlowContainer.ALIGNMENT_CENTER
		_drop_hint.size_flags_horizontal = footer.size_flags_horizontal
		keys.get_parent().add_child(_drop_hint)
		keys.get_parent().move_child(_drop_hint, keys.get_index() + 1)
	if _drop_hint == null:
		return false
	var pockets := _tab == Tab.INVENTORY and (sheet_tabs == null or sheet_tabs.current_tab != CHARACTER_TAB)
	var on := pockets and _can_drop_hovered()
	_drop_hint.visible = pockets
	_drop_hint.modulate.a = 1.0 if on else 0.0
	return on


## The footer's drop key row (null until the footer first shows).
func drop_hint() -> Control:
	return _drop_hint


# --------------------------------------------------------------------------
# Controller ([PadNav]): A picks a stack up and puts it down (across the
# sheets too), B lets go, Y is the left click (wear / hold, store / take), X
# splits, RT drops, LB / RB switch Pockets / Character.
# --------------------------------------------------------------------------

func _on_pad_device(_pad: bool) -> void:
	_pad_drop_hold()
	if _drop_hint != null:
		_drop_hint.queue_free()
		_drop_hint = null
	if is_open:
		_sync_footer()


func pad_nav_roots() -> Array:
	var roots: Array = []
	if _drop_prompt_open():
		return [_drop_overlay]
	roots.append(get_node(^"SheetView/Panel"))
	if _storage_mode() and _box != null and _box.view != null:
		roots.append_array(_box.view.get_children())
	return roots


func pad_view_rect(view: Viewport) -> Rect2:
	if view == get_node(^"SheetView"):
		return screen_rect(%SheetFace as Control)
	if _box != null and view == _box.view and _box.face != null:
		return screen_rect(_box.face)
	return Rect2()


func pad_tab(dir: int) -> bool:
	if _tab != Tab.INVENTORY or sheet_tabs == null or _storage_mode() or _tab_tiles.size() < 2:
		return false
	var next := posmod(sheet_tabs.current_tab + dir, _tab_tiles.size())
	_tab_tiles[next].pressed.emit()
	return true


func pad_press(control: Control, _key: int) -> bool:
	var slot := control as InventorySlot
	var which := _pad_face(slot)
	if which == 0:
		return false
	if _pad_held_face == 0:
		if slot.inventory == null or slot.inventory.is_slot_empty(slot.slot_index) \
				or (which == 2 and _box.is_shut(slot.slot_index)):
			Sfx.play_ui(&"ui_error", -16.0)
			return true
		_pad_hold(which, slot)
		return true
	_pad_place(which, slot.slot_index)
	return true


func pad_input(event: InputEvent) -> bool:
	var trigger := event as InputEventJoypadMotion
	if trigger != null and trigger.axis == JOY_AXIS_TRIGGER_RIGHT:
		var down := trigger.axis_value > 0.6
		if down and not _pad_rt and _tab == Tab.INVENTORY and not _storage_mode():
			_drop_hovered_item()
		_pad_rt = down
		return true
	var button := event as InputEventJoypadButton
	if button == null or not button.pressed:
		return false
	var slot := Pad.nav.target_control() as InventorySlot
	var which := _pad_face(slot)
	match button.button_index:
		JOY_BUTTON_Y:
			if which == 0:
				return false
			if _storage_mode():
				_storage_click(which, slot.slot_index)
			# Y is its own button (no drag starts with it): clothes go on.
			elif not _wear_slot(slot.slot_index):
				_on_slot_clicked(slot.slot_index, MOUSE_BUTTON_LEFT)
			return true
		JOY_BUTTON_X:
			if which != 0:
				split_stack(which, slot.slot_index)
			return true
	return false


## Controller B: a stack in hand goes back first.
func pad_back() -> bool:
	if _pad_held_face == 0:
		return false
	_pad_drop_hold()
	Sfx.play_ui(&"ui_close", -16.0)
	return true


## The stack picked up with A: (1 the bag, 2 the storage sheet; 0 none).
func pad_held() -> Vector2i:
	return Vector2i(_pad_held_face, _pad_held_index)


## 1 for a bag slot, 2 for a storage / loot slot, 0 for anything else.
func _pad_face(slot: InventorySlot) -> int:
	if slot == null:
		return 0
	if _slots.has(slot):
		return 1
	if _box != null and _storage_mode() and _box.slot_nodes.has(slot):
		return 2
	return 0


func _pad_hold(which: int, slot: InventorySlot) -> void:
	_pad_held_face = which
	_pad_held_index = slot.slot_index
	_pad_held_slot = slot
	_pad_fade_held(0.4)
	if _pad_held_mark == null:
		_pad_held_mark = Juicy.HoverBrackets.new()
		_pad_held_mark.name = "PadHeld"
		_pad_held_mark.color = UITheme.WARN
	slot.add_child(_pad_held_mark, false, Node.INTERNAL_MODE_BACK)
	_pad_held_mark.animate(1.0)
	Juicy.punch(slot, 1.1, 0.24)
	Sfx.play_ui(&"ui_menu_click", -12.0)


## The held slot's icon and count fade out (its brackets stay bright).
func _pad_fade_held(alpha: float) -> void:
	if _pad_held_slot == null or not is_instance_valid(_pad_held_slot):
		return
	for child: Node in _pad_held_slot.get_children():
		if child is CanvasItem:
			(child as CanvasItem).modulate.a = alpha


func _pad_drop_hold() -> void:
	_pad_fade_held(1.0)
	if _pad_held_mark != null and _pad_held_mark.get_parent() != null:
		_pad_held_mark.get_parent().remove_child(_pad_held_mark)
	_pad_held_face = 0
	_pad_held_index = -1
	_pad_held_slot = null


## Puts the stack in hand on slot [param index] of sheet [param which], the
## way a mouse drag there would.
func _pad_place(which: int, index: int) -> void:
	var from_face := _pad_held_face
	var from := _pad_held_index
	_pad_drop_hold()
	if from_face == which and from == index:
		return
	if from_face != which:
		_drop_across(from_face, {"index": from}, index)
	elif which == 1:
		if _player != null:
			_player.inventory.request_swap(from, index)
	elif _box != null:
		_on_box_transfer(_box.shown(), from, _box.shown(), index)
	_punch_slot(which, index)
	Sfx.play_ui(&"ui_menu_click", -12.0)


func _build_worn_slots() -> void:
	if worn_grid == null or _slot_scene == null or not _worn_slots.is_empty():
		return
	for slot_id: int in ItemData.WORN_SLOTS:
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 4)
		column.alignment = BoxContainer.ALIGNMENT_CENTER
		var label := UITheme.make_label(ItemData.armor_slot_name(slot_id), UITheme.FONT_SM, UITheme.TEXT_DIM)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size = Vector2(72, 0)
		column.add_child(label)
		var slot := _slot_scene.instantiate() as InventorySlot
		slot.slot_index = slot_id
		slot.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		column.add_child(slot)
		worn_grid.add_child(column)
		slot.show_item(&"")
		slot.clicked.connect(_on_worn_clicked)
		_worn_slots.append(slot)


func _refresh_worn_slots() -> void:
	if _player == null:
		return
	for slot: InventorySlot in _worn_slots:
		slot.show_item(StringName(_player.worn_id(slot.slot_index)), _player.worn_wear(slot.slot_index))


func _on_worn_clicked(index: int, button: int) -> void:
	if _player == null:
		return
	if button == MOUSE_BUTTON_RIGHT:
		close()
		return
	if button != MOUSE_BUTTON_LEFT:
		return
	_player.request_unequip_armor(index)


func _on_slot_clicked(index: int, button: int) -> void:
	if _player == null:
		return
	_focus_index = index
	if button == MOUSE_BUTTON_RIGHT:
		close()
		return
	# Storage mode: LMB moves the stack across on release ([method _storage_mouse]).
	if button != MOUSE_BUTTON_LEFT or _storage_mode():
		return
	# Clothes: a click (or the press a drag starts with) never wears them;
	# a double-click does ([method _on_slot_double_clicked]).
	var item := ItemDB.get_item(_player.inventory.slot_id(index))
	if item != null and item.is_armor():
		return
	if index < Inventory.HOTBAR_SIZE:
		_player.inventory.request_select(index)


## LMB double-click on a bag slot: clothes go on (quick wear).
func _on_slot_double_clicked(index: int) -> void:
	if _player == null or _storage_mode():
		return
	_wear_slot(index)


## Wears the clothes on bag slot [param index]; false when it holds none.
func _wear_slot(index: int) -> bool:
	var item := ItemDB.get_item(_player.inventory.slot_id(index)) if _player != null else null
	if item == null or not item.is_armor():
		return false
	_player.request_toggle_armor(item.id, index)
	return true


# --------------------------------------------------------------------------
# Quests
# --------------------------------------------------------------------------

## The list itself ([QuestListView], shared with the Mission Planner's QUESTS
## page), inside [member active_quests].
func _build_quest_list() -> void:
	if _quest_list != null or active_quests == null:
		return
	_quest_list = QuestListView.new()
	_quest_list.name = "QuestList"
	_quest_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_quest_list.pin_size = TRACK_PIN_SIZE
	_quest_list.hint_changed.connect(_set_quest_hint)
	active_quests.add_child(_quest_list)


func _refresh_quests() -> void:
	if _quest_list != null:
		_quest_list.rebuild()


func _set_quest_hint(text: String) -> void:
	if _quest_hint == text:
		return
	_quest_hint = text
	if _tab == Tab.QUESTS:
		_sync_footer()
