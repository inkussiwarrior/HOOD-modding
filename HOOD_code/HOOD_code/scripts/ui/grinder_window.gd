extends JuicyWindow

## The Recycler's Inspect sheet: every item it takes and the materials it
## gives ([RecyclerCatalog]). Items in the bag are listed first, in gold.
## Throw items on top of the machine; this sheet is look-up only.

@onready var close_button: Button = %CloseButton
@onready var recipe_list: VBoxContainer = %RecipeList
@onready var hint_label: Label = %HintLabel
@onready var empty_hint: Label = %EmptyHint


func _on_ready_configured() -> void:
	close_button.pressed.connect(close)
	if not GameState.tier_changed.is_connected(_on_tier_changed):
		GameState.tier_changed.connect(_on_tier_changed)


func _on_tier_changed(_tier: int) -> void:
	if is_open:
		_rebuild()


func _on_before_open() -> void:
	_bind_inventory()
	_rebuild()


func _bind_inventory() -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	if not player.inventory.changed.is_connected(_rebuild):
		player.inventory.changed.connect(_rebuild)


func _rebuild() -> void:
	if not is_open:
		return
	for child: Node in recipe_list.get_children():
		child.queue_free()
	var rows := RecyclerCatalog.items(GameState.tier)
	empty_hint.visible = rows.is_empty()
	hint_label.visible = not rows.is_empty()
	var bag: Dictionary = {}
	var player := UIManager.local_player as Player
	if player != null and player.inventory != null:
		for i in player.inventory.slots.size():
			var id := player.inventory.slot_id(i)
			if id != &"":
				bag[String(id)] = true
	for in_bag: bool in [true, false]:
		for item: ItemData in rows:
			if bag.has(String(item.id)) == in_bag:
				_add_row(item, in_bag)


func _add_row(item: ItemData, in_bag: bool) -> void:
	var outputs := RecyclerCatalog.outputs_for(item.id)
	if outputs.is_empty():
		return
	var row := HBoxContainer.new()
	row.name = "Row_%s" % item.id
	row.custom_minimum_size = Vector2(0, 40)
	row.add_theme_constant_override("separation", 16)

	var left := HBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 10)
	_add_icon(left, item)
	var in_name := Label.new()
	in_name.text = item.display_name
	in_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	in_name.add_theme_font_size_override("font_size", 15)
	in_name.add_theme_color_override("font_color", UITheme.ACCENT if in_bag else UITheme.TEXT)
	left.add_child(in_name)
	row.add_child(left)

	var right := HBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.4
	right.add_theme_constant_override("separation", 10)
	var arrow := Label.new()
	arrow.text = "->"
	arrow.add_theme_font_size_override("font_size", 16)
	arrow.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
	arrow.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	right.add_child(arrow)
	# One chip per material: icon, name and "x2"; chips wrap onto a second
	# line when a row has many.
	var chips := HFlowContainer.new()
	chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chips.add_theme_constant_override("h_separation", 14)
	chips.add_theme_constant_override("v_separation", 2)
	for mat: Variant in outputs:
		var out_item := ItemDB.get_item(StringName(mat))
		if out_item == null:
			continue
		var chip := HBoxContainer.new()
		chip.add_theme_constant_override("separation", 4)
		_add_icon(chip, out_item)
		var n := int(outputs[mat])
		var label := Label.new()
		label.text = out_item.display_name if n <= 1 else "%s x%d" % [out_item.display_name, n]
		label.tooltip_text = out_item.display_name
		label.mouse_filter = Control.MOUSE_FILTER_PASS
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size", 15)
		label.add_theme_color_override("font_color", UITheme.GOOD)
		chip.add_child(label)
		chips.add_child(chip)
	right.add_child(chips)
	row.add_child(right)

	recipe_list.add_child(row)
	UITheme.apply_tree(row)


func _add_icon(row: HBoxContainer, item: ItemData) -> void:
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(32, 32)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture = Placeholder.icon_for(item)
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_PASS
	icon.tooltip_text = item.display_name
	row.add_child(icon)
