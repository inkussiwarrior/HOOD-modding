extends Panel

## One packaging drop cell. Accepts a bag drag of [member accept_id],
## click returns the stack to the bag. Hover / press feel matches InventorySlot.

signal item_dropped(item_id: StringName, amount: int)
signal emptied

var accept_id: StringName = &""
var amount: int = 0
var accept_drops: bool = true

var _hovered := false
var _empty_style: StyleBoxFlat
var _filled_style: StyleBoxFlat
var _hover_style: StyleBoxFlat

@onready var icon: TextureRect = $Icon
@onready var count_label: Label = $Count


func _ready() -> void:
	_empty_style = UITheme.ghost(UITheme.SLOT_EMPTY, UITheme.BORDER, 1, 0)
	_filled_style = UITheme.ghost(UITheme.PANEL_LIGHT, UITheme.BORDER_LIT, 1, 0)
	_hover_style = UITheme.ghost(UITheme.PANEL_HOVER, UITheme.ACCENT_DIM, 1, 0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	if icon != null:
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.resized.connect(func() -> void: icon.pivot_offset = icon.size * 0.5)
		icon.pivot_offset = icon.size * 0.5
	if count_label != null:
		count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		UITheme.apply_label(count_label, false)
	resized.connect(func() -> void: pivot_offset = size * 0.5)
	pivot_offset = size * 0.5
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	refresh()


func set_stack(id: StringName, count: int) -> void:
	accept_id = id
	amount = maxi(count, 0)
	refresh()


func refresh() -> void:
	var item := ItemDB.get_item(accept_id)
	if icon != null:
		icon.texture = Placeholder.icon_for(item)
		icon.modulate.a = 1.0 if amount > 0 else 0.4
	if count_label != null:
		count_label.text = str(amount) if amount > 0 else ""
	_apply_style()
	if _hovered:
		_show_tip()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_clear_hover()


func _apply_style() -> void:
	var style := _hover_style if _hovered else (_filled_style if amount > 0 else _empty_style)
	add_theme_stylebox_override("panel", style)


func _on_mouse_entered() -> void:
	_hovered = true
	add_theme_stylebox_override("panel", _hover_style)
	Juicy.hover(self)
	if amount > 0:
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


func _show_tip() -> void:
	if not is_visible_in_tree() or UIManager.gameplay_has_focus():
		return
	if amount <= 0:
		UIManager.hide_item_tip()
		return
	var item := ItemDB.get_item(accept_id)
	if item == null:
		UIManager.hide_item_tip()
		return
	UIManager.show_item_tip(item, amount)


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	if not accept_drops:
		return false
	if typeof(data) != TYPE_DICTIONARY:
		return false
	var d := data as Dictionary
	if d.get("source", "") != "inventory_slot":
		return false
	var inv := instance_from_id(int(d.get("inventory", 0))) as Inventory
	if inv == null:
		return false
	return inv.slot_id(int(d.get("index", -1))) == accept_id


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	var d := data as Dictionary
	var inv := instance_from_id(int(d.get("inventory", 0))) as Inventory
	if inv == null:
		return
	var index := int(d.get("index", -1))
	if inv.slot_id(index) != accept_id:
		return
	item_dropped.emit(accept_id, inv.slot_count_at(index))
	Juicy.punch(self, 1.14, 0.3)
	Sfx.play_ui(&"ui_menu_click", -14.0)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		Juicy.press(self)
		if (event as InputEventMouseButton).button_index != MOUSE_BUTTON_LEFT:
			return
		if amount <= 0:
			return
		emptied.emit()
		Juicy.punch(self, 1.12, 0.28)
		Sfx.play_ui(&"ui_menu_click", -14.0)
		accept_event()
