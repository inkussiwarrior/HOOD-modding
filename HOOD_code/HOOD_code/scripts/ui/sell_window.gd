extends JuicyWindow

## Fence counter: pick stacks from your bag and sell them one or all.
## The salvage yard scrapper ([constant Npc.SCRAPPER]) lists scrap,
## materials and valuables ([method Npc.can_sell_item]).
##
## The pawnbroker ([constant Npc.PAWN_VENDOR]) gets the pick-and-confirm
## layout instead: every bag stack he takes is a row; click one, set the
## amount with - / +, read what he pays ([method Npc.pawn_price]) and press
## SELL ([method Npc.request_pawn_sell]). No "sell all" for him.

@onready var title_label: Label = %Title
@onready var money_label: Label = %MoneyLabel
@onready var close_button: Button = %CloseButton
@onready var stock_list: VBoxContainer = %StockList
@onready var hint_label: Label = %HintLabel

var _vendor: Npc
## Pawn mode: the picked bag slot (-1 none), its item id and the amount.
var _pick := -1
var _pick_id: StringName = &""
var _qty := 1
var _footer: HBoxContainer
var _qty_label: Label
var _minus: Button
var _plus: Button
var _price_label: Label
var _sell_button: Button


func _on_ready_configured() -> void:
	close_button.pressed.connect(close)
	if not GameState.money_changed.is_connected(_on_money_changed):
		GameState.money_changed.connect(_on_money_changed)


func bind_vendor(node: Node) -> void:
	var n := node
	while n != null and not (n is Npc):
		n = n.get_parent()
	_vendor = n as Npc
	_pick = -1
	_pick_id = &""
	_qty = 1


func _on_before_open() -> void:
	_bind_inventory()
	_rebuild()


func _bind_inventory() -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	if not player.inventory.changed.is_connected(_rebuild):
		player.inventory.changed.connect(_rebuild)


func _on_money_changed(_amount: int) -> void:
	if is_open:
		_rebuild()


func _is_pawn() -> bool:
	return _vendor != null and is_instance_valid(_vendor) and _vendor.archetype == Npc.PAWN_VENDOR


func _rebuild() -> void:
	if not is_open:
		return
	if _vendor == null or not is_instance_valid(_vendor):
		return
	title_label.text = _vendor.display_name.to_upper()
	money_label.text = GameState.format_money(GameState.money)
	for child: Node in stock_list.get_children():
		child.queue_free()
	_ensure_footer()
	_footer.visible = _is_pawn()
	var player := UIManager.local_player as Player
	if player == null:
		return
	if _is_pawn():
		_rebuild_pawn(player)
		return
	var rows := 0
	for i in player.inventory.slots.size():
		if _add_row(player, i):
			rows += 1
	hint_label.visible = rows == 0
	if rows == 0:
		hint_label.text = "Nothing I want. Scrap, metal, wire, parts." if _vendor.archetype == Npc.SCRAPPER \
			else "Craft it first. I only take electric and refined work off the bench."


func _add_row(player: Player, slot_index: int) -> bool:
	var id := player.inventory.slot_id(slot_index)
	var count := player.inventory.slot_count_at(slot_index)
	if id == &"" or count <= 0:
		return false
	var item := ItemDB.get_item(id)
	if _vendor == null or not _vendor.can_sell_item(item):
		return false
	var unit := Npc.player_sell_price(item, 1)
	var all := Npc.player_sell_price(item, count)

	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 42)
	row.add_theme_constant_override("separation", 10)
	row.add_child(_icon(item))
	row.add_child(_info(item, count, "%s each" % GameState.format_money(unit)))

	var sell_one := Button.new()
	sell_one.custom_minimum_size = Vector2(88, 36)
	sell_one.text = "Sell 1"
	sell_one.focus_mode = Control.FOCUS_NONE
	Juicy.attach(sell_one)
	UITheme.apply_item_button(sell_one)
	sell_one.pressed.connect(_on_sell.bind(slot_index, 1))
	row.add_child(sell_one)

	var sell_all := Button.new()
	sell_all.custom_minimum_size = Vector2(104, 36)
	sell_all.text = "All %s" % GameState.format_money(all)
	sell_all.focus_mode = Control.FOCUS_NONE
	sell_all.add_theme_color_override("font_color", UITheme.ACCENT)
	Juicy.attach(sell_all)
	UITheme.apply_item_button(sell_all)
	sell_all.pressed.connect(_on_sell.bind(slot_index, count))
	row.add_child(sell_all)

	stock_list.add_child(row)
	UITheme.apply_tree(row)
	return true


func _icon(item: ItemData) -> TextureRect:
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(32, 32)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture = Placeholder.icon_for(item)
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return icon


func _info(item: ItemData, count: int, line: String) -> VBoxContainer:
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 0)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var name_l := Label.new()
	name_l.text = "%s  ×%d" % [item.display_name, count]
	name_l.add_theme_font_size_override("font_size", 15)
	var desc_l := Label.new()
	desc_l.text = line
	desc_l.add_theme_font_size_override("font_size", 12)
	desc_l.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	info.add_child(name_l)
	info.add_child(desc_l)
	return info


func _on_sell(slot_index: int, count: int) -> void:
	if _vendor == null or not is_instance_valid(_vendor):
		return
	_vendor.request_sell(slot_index, count)
	Sfx.play_ui(&"ui_click", -14.0)


# --------------------------------------------------------------------------
# Pawn mode
# --------------------------------------------------------------------------

## Rows the pawnbroker takes ([method Npc.pawn_row_ok]); the pick survives a
## rebuild while its slot still holds the same item.
func _rebuild_pawn(player: Player) -> void:
	var bag := player.inventory
	if _pick >= 0 and (_pick >= bag.slots.size() or bag.slot_id(_pick) != _pick_id
			or not Npc.pawn_row_ok(bag.slots[_pick])):
		_pick = -1
		_pick_id = &""
	var rows := 0
	for i in bag.slots.size():
		var row: Dictionary = bag.slots[i]
		if not Npc.pawn_row_ok(row):
			continue
		rows += 1
		stock_list.add_child(_pawn_row(row, i))
	hint_label.visible = true
	if rows == 0:
		hint_label.text = "Nothing in your bag I'd take."
	elif _pick < 0:
		hint_label.text = "Pick something to sell."
	else:
		hint_label.text = "Set how many, then sell."
	if _pick >= 0:
		_qty = clampi(_qty, 1, int(bag.slots[_pick].get("count", 1)))
	_refresh_footer(player)


func _pawn_row(row: Dictionary, slot_index: int) -> Button:
	var item := ItemDB.get_item(StringName(row["id"]))
	var count := int(row["count"])
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, 46)
	button.toggle_mode = true
	button.button_pressed = slot_index == _pick
	button.focus_mode = Control.FOCUS_NONE
	button.name = "Pick%d" % slot_index
	UITheme.apply_item_button(button)
	var box := HBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 8
	box.offset_right = -8
	box.add_theme_constant_override("separation", 10)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_icon(item))
	var each := Npc.pawn_value(row, 1)
	box.add_child(_info(item, count, "%s each" % GameState.format_money(each) if each > 0 else "Under $1 each"))
	button.add_child(box)
	Juicy.attach(button)
	button.pressed.connect(_on_pick.bind(slot_index, StringName(row["id"])))
	return button


func _on_pick(slot_index: int, id: StringName) -> void:
	if _pick != slot_index:
		_qty = 1
	_pick = slot_index
	_pick_id = id
	_rebuild()


func _ensure_footer() -> void:
	if _footer != null and is_instance_valid(_footer):
		return
	_footer = HBoxContainer.new()
	_footer.name = "PawnFooter"
	_footer.add_theme_constant_override("separation", 8)
	_minus = _small_button("-")
	_minus.pressed.connect(_step_qty.bind(-1))
	_footer.add_child(_minus)
	_qty_label = Label.new()
	_qty_label.custom_minimum_size = Vector2(44, 0)
	_qty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_qty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_qty_label.add_theme_font_size_override("font_size", 16)
	_footer.add_child(_qty_label)
	_plus = _small_button("+")
	_plus.pressed.connect(_step_qty.bind(1))
	_footer.add_child(_plus)
	_price_label = Label.new()
	_price_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_price_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_price_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_price_label.add_theme_font_size_override("font_size", 16)
	_price_label.add_theme_color_override("font_color", UITheme.MONEY)
	_footer.add_child(_price_label)
	_sell_button = Button.new()
	_sell_button.custom_minimum_size = Vector2(110, 38)
	_sell_button.text = "SELL"
	_sell_button.focus_mode = Control.FOCUS_NONE
	Juicy.attach(_sell_button)
	UITheme.apply_primary_button(_sell_button)
	_sell_button.pressed.connect(_on_pawn_sell)
	_footer.add_child(_sell_button)
	var vbox := stock_list.get_parent().get_parent()
	vbox.add_child(_footer)
	UITheme.apply_tree(_footer)


func _small_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(38, 36)
	b.focus_mode = Control.FOCUS_NONE
	Juicy.attach(b)
	UITheme.apply_item_button(b)
	return b


func _picked_row(player: Player) -> Dictionary:
	if player == null or _pick < 0 or _pick >= player.inventory.slots.size():
		return {}
	return player.inventory.slots[_pick]


func _refresh_footer(player: Player) -> void:
	var row := _picked_row(player)
	var picked := not row.is_empty()
	var have := int(row.get("count", 0))
	_qty_label.text = str(_qty) if picked else "-"
	_minus.disabled = not picked or _qty <= 1
	_plus.disabled = not picked or _qty >= have
	var price := Npc.pawn_price(row, _qty) if picked else 0
	_sell_button.disabled = price <= 0
	_price_label.text = "You get %s" % GameState.format_money(price) if picked else ""


func _step_qty(delta: int) -> void:
	var player := UIManager.local_player as Player
	var row := _picked_row(player)
	if row.is_empty():
		return
	_qty = clampi(_qty + delta, 1, int(row.get("count", 1)))
	_refresh_footer(player)


func _on_pawn_sell() -> void:
	if not _is_pawn():
		return
	var player := UIManager.local_player as Player
	if _picked_row(player).is_empty():
		return
	_vendor.request_pawn_sell(_pick, _pick_id, _qty)
	Sfx.play_ui(&"ui_click", -14.0)
	_qty = 1
