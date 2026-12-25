class_name WallPaintCard
extends Button

## Build mode PAINT tab card ([StoreBuildPanel], [WallTint]): a patch of the
## kit's plaster times the colour, its name and the price (FREE for the
## original look). Same card look and selection brackets as the piece cards;
## [method StoreBuildPanel._restyle_cards] moves the brackets (meta `piece` /
## `source`).

const SWATCH := preload("res://assets/Furniture/ApartmentFurniturePSX/geometry/textures/Plaster_albedo.png")

var colour_id: StringName = &""


## One card per [constant WallTint.PALETTE] row, then the original look.
static func cards(controller: StoreBuildController) -> Array[Button]:
	var out: Array[Button] = []
	var ids: Array[StringName] = []
	for row: Dictionary in WallTint.PALETTE:
		ids.append(StringName(row["id"]))
	ids.append(WallTint.ORIGINAL)
	for id: StringName in ids:
		out.append(make(id, controller))
	return out


static func make(id: StringName, controller: StoreBuildController) -> WallPaintCard:
	var b := WallPaintCard.new()
	b.colour_id = id
	b.name = "Paint_%s" % id
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(StoreBuildPanel.PIECE_W, StoreBuildPanel.PIECE_ICON + 52.0)
	var on := controller != null and controller.paint_colour() == id
	StoreBuildPanel.select_card(b, on)
	b.set_meta(&"piece", id)
	b.set_meta(&"source", StoreBuildController.SECTION_PAINT)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	col.offset_left = 4.0
	col.offset_right = -4.0
	col.offset_top = 6.0
	col.offset_bottom = -6.0
	col.add_theme_constant_override("separation", 2)
	b.add_child(col)
	var swatch := TextureRect.new()
	swatch.name = "Swatch"
	swatch.texture = SWATCH
	swatch.self_modulate = WallTint.colour_of(id)
	swatch.custom_minimum_size = Vector2(StoreBuildPanel.PIECE_ICON, StoreBuildPanel.PIECE_ICON)
	swatch.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	swatch.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	swatch.stretch_mode = TextureRect.STRETCH_SCALE
	swatch.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(swatch)
	var name_l := StoreBuildPanel.text_label(WallTint.colour_name(id), UITheme.FONT_SM, UITheme.TEXT, true, true)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(name_l)
	var price := "FREE" if id == WallTint.ORIGINAL else GameState.format_money(WallTint.PRICE)
	var tag := StoreBuildPanel.text_label(price, UITheme.FONT_SM, UITheme.MONEY, true)
	tag.name = "Caption"
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(tag)
	b.pressed.connect(func() -> void:
		if controller != null:
			controller.pick_paint(id)
			Sfx.play_ui(&"ui_click", -14.0))
	return b
