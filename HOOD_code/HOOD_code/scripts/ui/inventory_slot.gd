class_name InventorySlot
extends Panel

## One inventory cell. Used by both the inventory grid and the HUD hotbar.
##
## Drag and drop is handled with Godot's built-in Control drag API, so slots
## work between any two InventorySlots bound to the same Inventory.

signal clicked(index: int, mouse_button: int)
## The second press of an LMB double-click (it also sends [signal clicked]).
signal double_clicked(index: int)

## The MMB split's line when the sheet has no empty slot ([method deny_split]).
const NO_ROOM := "No free slot."

@export var slot_index: int = 0
@export var interactive: bool = true
@export var show_hotkey: bool = false

var inventory: Inventory
## Optional: func(from_inv, from_index, to_inv, to_index)
var transfer_handler: Callable

var _selected: bool = false
var _equipped: bool = false
var _hovered: bool = false
var _previewing := false
var _preview_filled := false
var _display_id: StringName = &""
var _empty_style: StyleBox
var _filled_style: StyleBox
var _selected_style: StyleBox
var _hover_style: StyleBox
var _equipped_style: StyleBox
var _worn_mark: Label
## Armor durability along the bottom ([method ItemData.wears] items only).
var _wear_bar: DurabilityBar

@onready var icon: TextureRect = $Icon
@onready var count_label: Label = $Count
@onready var hotkey_label: Label = $Hotkey


func _ready() -> void:
	# Plain boxes with a thin grey outline; only the selected cell gets the
	# white corner brackets.
	var alpha := UITheme.ITEM_FILL_ALPHA
	_empty_style = UITheme.slot_box(Color(UITheme.SLOT_EMPTY, alpha), UITheme.BORDER)
	_filled_style = UITheme.slot_box(Color(UITheme.PANEL_LIGHT, alpha), UITheme.BORDER)
	_selected_style = UITheme.slot_box(Color(UITheme.PANEL_HOVER, alpha + 0.15),
		Color(0, 0, 0, 0), UITheme.BRACKET, 12.0)
	_hover_style = UITheme.slot_box(Color(UITheme.PANEL_HOVER, alpha), UITheme.BORDER_LIT)
	_equipped_style = UITheme.slot_box(Color(UITheme.PANEL_LIGHT, alpha), UITheme.GOOD)
	_worn_mark = Label.new()
	_worn_mark.name = "Worn"
	_worn_mark.text = "ON"
	_worn_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_worn_mark.position = Vector2(28, 1)
	_worn_mark.add_theme_font_size_override("font_size", 10)
	_worn_mark.add_theme_color_override("font_color", UITheme.GOOD)
	_worn_mark.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_worn_mark.add_theme_constant_override("outline_size", 3)
	_worn_mark.visible = false
	add_child(_worn_mark)
	_wear_bar = DurabilityBar.make(self, 6.0)

	mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hotkey_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hotkey_label.visible = show_hotkey
	hotkey_label.text = str(slot_index + 1)
	UITheme.apply_label(count_label, false)
	UITheme.apply_label(hotkey_label, false)

	resized.connect(func() -> void: pivot_offset = size * 0.5)
	pivot_offset = size * 0.5
	icon.resized.connect(func() -> void: icon.pivot_offset = icon.size * 0.5)
	icon.pivot_offset = icon.size * 0.5

	if interactive:
		mouse_entered.connect(_on_mouse_entered)
		mouse_exited.connect(_on_mouse_exited)
	refresh()


func bind(inv: Inventory, index: int) -> void:
	_previewing = false
	_preview_filled = false
	if icon != null:
		icon.modulate.a = 1.0
	inventory = inv
	slot_index = index
	if hotkey_label != null:
		hotkey_label.text = str(index + 1)
	refresh()


## Display-only cell for a counted item that is not a bag slot.
func set_preview(id: StringName, amount: int) -> void:
	_previewing = true
	_preview_filled = amount > 0
	inventory = null
	interactive = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if icon == null:
		return
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.texture = Placeholder.icon_for(ItemDB.get_item(id))
	icon.modulate.a = 1.0 if amount > 0 else 0.38
	if count_label != null:
		count_label.text = str(maxi(amount, 0))
		count_label.modulate.a = 1.0 if amount > 0 else 0.55
	if hotkey_label != null:
		hotkey_label.visible = false
	if _wear_bar != null:
		_wear_bar.visible = false
	_apply_style()


## Interactive cell that shows one item id and is not a bag slot.
## [param color] is a clothing preset id ("" = as modelled); [param wear] the
## piece's remaining durability (worn armor, [method Player.worn_wear]).
func show_item(id: StringName, wear: float = 1.0) -> void:
	_previewing = true
	_display_id = id
	_preview_filled = id != &""
	inventory = null
	interactive = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	if icon == null:
		return
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.texture = null if id == &"" else Placeholder.icon_for(ItemDB.get_item(id))
	icon.self_modulate = Color.WHITE
	icon.modulate.a = 1.0
	if count_label != null:
		count_label.text = ""
	if hotkey_label != null:
		hotkey_label.visible = false
	if _wear_bar != null:
		_wear_bar.show_for(ItemDB.get_item(id) if id != &"" else null, wear)
	_apply_style()
	if _hovered:
		_show_tip()


func refresh() -> void:
	if _previewing:
		return
	if icon == null:
		return
	var id: StringName = inventory.slot_id(slot_index) if inventory != null else &""
	var amount: int = inventory.slot_count_at(slot_index) if inventory != null else 0

	tooltip_text = ""
	icon.self_modulate = Color.WHITE
	if id == &"":
		icon.texture = null
		count_label.text = ""
		_wear_bar.visible = false
	else:
		var item := ItemDB.get_item(id)
		icon.texture = Placeholder.icon_for(item)
		_wear_bar.show_for(item, Inventory.wear_of(inventory.get_slot(slot_index)))
		if GameState.is_cash(id):
			count_label.text = GameState.format_money(amount)
		else:
			count_label.text = str(amount) if amount > 1 else ""
	_apply_style()
	if _hovered:
		_show_tip()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_clear_hover()


func is_hovered() -> bool:
	return _hovered


## MMB split refused, the sheet is full: the slot shakes and the line shows.
func deny_split() -> void:
	Juicy.shake(self, 5.0, 0.28)
	UIManager.toast(NO_ROOM, UIManager.ToastKind.WARN)
	Sfx.play_ui(&"ui_error", -16.0)


func set_selected(value: bool) -> void:
	if _selected == value:
		return
	_selected = value
	_apply_style()
	if value:
		Juicy.punch(self, 1.12, 0.28)


func set_equipped(value: bool) -> void:
	if _equipped == value:
		return
	_equipped = value
	if _worn_mark != null:
		_worn_mark.visible = value
	_apply_style()


func _apply_style() -> void:
	var has_item: bool = _preview_filled if _previewing \
			else (inventory != null and not inventory.is_slot_empty(slot_index))
	var style := _empty_style
	if _selected:
		style = _selected_style
	elif _equipped and has_item:
		style = _equipped_style
	elif has_item:
		style = _filled_style
	add_theme_stylebox_override("panel", style)
	if _worn_mark != null:
		_worn_mark.visible = _equipped and has_item


func _on_mouse_entered() -> void:
	_hovered = true
	if not _selected:
		add_theme_stylebox_override("panel", _equipped_style if _equipped else _hover_style)
	Juicy.hover(self)
	if inventory != null and not inventory.is_slot_empty(slot_index):
		Juicy.hover_icon(icon)
	Sfx.play_ui(&"ui_menu_hover", -18.0)
	_show_tip()


func _on_mouse_exited() -> void:
	_clear_hover()
	UIManager.hide_item_tip()


func _clear_hover() -> void:
	if not _hovered:
		return
	_hovered = false
	if is_inside_tree():
		_apply_style()
		Juicy.unhover(self)
		Juicy.unhover_icon(icon)


func _can_show_tip() -> bool:
	return is_visible_in_tree() and not UIManager.gameplay_has_focus()


func _show_tip() -> void:
	if not _can_show_tip():
		return
	if _previewing:
		var worn := ItemDB.get_item(_display_id)
		if worn == null:
			UIManager.hide_item_tip()
			return
		UIManager.show_item_tip(worn, 1)
		return
	if inventory == null or inventory.is_slot_empty(slot_index):
		UIManager.hide_item_tip()
		return
	var item := ItemDB.get_item(inventory.slot_id(slot_index))
	if item == null:
		UIManager.hide_item_tip()
		return
	UIManager.show_item_tip(item, inventory.slot_count_at(slot_index), inventory.get_slot(slot_index))


static func is_wheel(button: MouseButton) -> bool:
	return button == MOUSE_BUTTON_WHEEL_UP or button == MOUSE_BUTTON_WHEEL_DOWN \
		or button == MOUSE_BUTTON_WHEEL_LEFT or button == MOUSE_BUTTON_WHEEL_RIGHT


func _gui_input(event: InputEvent) -> void:
	if not interactive:
		return
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		# The wheel is left unhandled so it bubbles up to the ScrollContainer
		# the grid sits in (tall storage, bag): scrolling works over slots.
		if is_wheel(mb.button_index):
			return
		Juicy.press(self)
		clicked.emit(slot_index, mb.button_index)
		if mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT:
			double_clicked.emit(slot_index)
		accept_event()


# --------------------------------------------------------------------------
# Drag and drop
# --------------------------------------------------------------------------

func _get_drag_data(_at_position: Vector2) -> Variant:
	if not interactive or inventory == null or inventory.is_slot_empty(slot_index):
		return null
	UIManager.hide_item_tip()
	var id := inventory.slot_id(slot_index)

	var preview := TextureRect.new()
	preview.texture = ItemDB.icon(id)
	preview.custom_minimum_size = Vector2(48, 48)
	preview.size = Vector2(48, 48)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.modulate.a = 0.85
	var wrapper := Control.new()
	wrapper.add_child(preview)
	preview.position = Vector2(-24, -24)
	set_drag_preview(wrapper)

	return {"source": "inventory_slot", "index": slot_index,
		"inventory": inventory.get_instance_id()}


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	if not interactive or inventory == null:
		return false
	if typeof(data) != TYPE_DICTIONARY:
		return false
	var d := data as Dictionary
	if d.get("source", "") != "inventory_slot":
		return false
	if transfer_handler.is_valid():
		return true
	return int(d.get("inventory", 0)) == inventory.get_instance_id()


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	var d := data as Dictionary
	var from: int = int(d["index"])
	var from_inv := instance_from_id(int(d.get("inventory", 0))) as Inventory
	if from_inv == null:
		return
	if transfer_handler.is_valid():
		transfer_handler.call(from_inv, from, inventory, slot_index)
	elif from_inv == inventory:
		if from == slot_index:
			return
		inventory.request_swap(from, slot_index)
	Juicy.punch(self, 1.14, 0.3)
	Sfx.play_ui(&"ui_menu_click", -14.0)
