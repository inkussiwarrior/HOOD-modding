class_name StoreBuildPanel
extends Control

## Build mode's UI ([StoreBuildController]: Customize store in a shop, BUILD
## MODE at home). A full-height side card on the left: the funds line,
## INVENTORY / SHOP / DESTROY, one row of SHOP category glyphs
## ([constant TAB_GLYPHS]), the shop's sale shelf count and the pieces as a
## wrapping grid of icon cards. Picking a piece slides the card off to the
## left; B brings it back. The basket sits on the HUD instead ([BasketBar],
## bottom centre: a tile per piece, the total, CLEAR and PURCHASE), and the
## keys are HUD hint chips ([method StoreBuildController.hint_rows]).

const WIDTH := 420.0
const TITLE_H := 38.0
const MARGIN := 24.0
const SLIDE := 0.26
## Piece card width in the wrapping grid (three to a row in the card).
const PIECE_W := 118.0
const PIECE_ICON := 56.0
## SHOP category tile height (one row; the tiles share the width).
const TAB_H := 34.0
## HubTile glyph per shop fit-out category id. Home tabs carry their own
## ([constant FurnitureCatalog.TABS] `glyph`, third entry of a sub-tab row).
const TAB_GLYPHS: Dictionary = {
	&"shelves": &"shelf", &"furniture": &"table", &"decor": &"vase", &"paintings": &"painting",
	&"carpets": &"rug",
}

var controller: StoreBuildController

var shelf_node: Control
## The HUD basket ([BasketBar]).
var basket_node: Control

var _card: PanelContainer
var _open := true
var _slide: Tween
var _bank: Label
var _shelf_label: Label
var _shelf_bar: HBoxContainer
var _sections: HBoxContainer
## SHOP categories: one row of [TabTile]s.
var _tabs: HBoxContainer
var _tab_name: Label
var _list: HFlowContainer
var _basket: BasketBar
var _tick := 0.0
## What [member _list] shows (section, tab, rows). The cards are rebuilt only
## when it changes; a click (the selection, the panel tucking away) restyles
## them in place. A rebuild of ~45 cards cost ~15 ms, and a click sent two.
var _list_key: Array = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	z_index = 6
	_card = PanelContainer.new()
	_card.name = "Card"
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	# Full height, flush with the left edge.
	_card.anchor_top = 0.0
	_card.anchor_bottom = 1.0
	_card.offset_left = 0.0
	_card.offset_right = WIDTH
	_card.offset_top = 0.0
	_card.offset_bottom = 0.0
	_card.add_theme_stylebox_override("panel", card_frame())
	add_child(_card)
	_build()
	_basket = BasketBar.new()
	_basket.name = "Basket"
	_basket.controller = controller
	_basket.panel = self
	add_child(_basket)
	basket_node = _basket
	if controller != null:
		controller.changed.connect(_refresh)
	_refresh()
	set_open(controller == null or controller.menu_open(), true)
	if _open:
		Juicy.unfold_in(_card)


func is_open() -> bool:
	return _open


## Slide the card in (the mouse is free) or off the left edge while aiming.
func set_open(on: bool, instant: bool = false) -> void:
	if on == _open and not instant:
		return
	_open = on
	if _slide != null and _slide.is_valid():
		_slide.kill()
	var card_x := 0.0 if on else -WIDTH - 40.0
	_card.visible = true
	if instant:
		_card.position.x = card_x
		_card.modulate.a = 1.0 if on else 0.0
		_settle()
		return
	_slide = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_slide.tween_property(_card, ^"position:x", card_x, SLIDE).set_delay(0.08 if on else 0.0)
	_slide.tween_property(_card, ^"modulate:a", 1.0 if on else 0.0, SLIDE * 0.8).set_delay(0.08 if on else 0.0)
	_slide.chain().tween_callback(_settle)


func _settle() -> void:
	_card.visible = _open


## Right edge of the open card in screen pixels (0 while tucked away).
func card_right() -> float:
	if _card == null or not _card.visible:
		return 0.0
	return maxf(0.0, _card.position.x + _card.size.x)


## The side card: window gradient, title bar and corner brackets.
static func card_frame() -> UIFrameBox:
	var card := UITheme.window_style(true)
	card.header_top = UITheme.TITLE_BAR_TOP
	card.header_bottom = UITheme.TITLE_BAR_BOTTOM
	card.header_line = UITheme.TITLE_BAR_LINE
	card.header_height = TITLE_H
	card.bracket_color = UITheme.BRACKET
	card.bracket_length = 14.0
	card.bracket_offset = 3.0
	card.set_content_margin_all(0)
	return card


func _build() -> void:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	_card.add_child(col)
	var bar := CenterContainer.new()
	bar.custom_minimum_size = Vector2(0, TITLE_H)
	col.add_child(bar)
	var home := controller != null and controller.is_home()
	bar.add_child(text_label("BUILD MODE" if home else "CUSTOMIZE STORE", UITheme.FONT_TITLE, UITheme.TEXT, true))
	var body := MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, 14)
	col.add_child(body)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	body.add_child(box)

	_bank = text_label("", UITheme.FONT_SM, UITheme.TEXT_DIM)
	box.add_child(_bank)

	# INVENTORY / SHOP / DESTROY (/ PAINT in an owned flat or garage).
	_sections = HBoxContainer.new()
	_sections.add_theme_constant_override("separation", 4)
	box.add_child(_sections)
	for row: Array in (controller.sections() if controller != null else StoreBuildController.SECTIONS):
		var s := panel_button(String(row[1]), false)
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s.set_meta(&"section", row[0])
		if row[0] == StoreBuildController.SECTION_PAINT:
			s.translation_context = StoreBuildController.PAINT_CONTEXT
		s.pressed.connect(func() -> void:
			if controller != null:
				controller.set_section(StringName(row[0]))
				Sfx.play_ui(&"ui_click", -14.0))
		_sections.add_child(s)

	# SHOP categories: one row of glyph tiles, the picked one's name under it.
	_tabs = HBoxContainer.new()
	_tabs.name = "Categories"
	_tabs.add_theme_constant_override("separation", 3)
	box.add_child(_tabs)
	for row: Array in (controller.sub_tabs() if controller != null else StoreCatalog.FITOUT_TABS):
		var id := StringName(row[0])
		var b := TabTile.new()
		b.name = "Tab_%s" % id
		b.glyph = StringName(row[2]) if row.size() > 2 else StringName(TAB_GLYPHS.get(id, &"box"))
		b.tooltip_text = String(row[1]).capitalize()
		b.set_meta(&"tab", id)
		b.set_meta(&"label", String(row[1]).to_upper())
		Juicy.attach(b)
		b.pressed.connect(func() -> void:
			if controller != null:
				controller.set_tab(id)
				Sfx.play_ui(&"ui_click", -14.0))
		_tabs.add_child(b)
	_tab_name = text_label("", UITheme.FONT_SM, UITheme.TEXT_DIM, true)
	box.add_child(_tab_name)

	var shelf := PanelContainer.new()
	shelf.add_theme_stylebox_override("panel", UITheme.inset(10))
	shelf.visible = not home
	box.add_child(shelf)
	shelf_node = shelf
	var shelf_box := VBoxContainer.new()
	shelf_box.add_theme_constant_override("separation", 6)
	shelf.add_child(shelf_box)
	_shelf_label = text_label("", UITheme.FONT_SM, UITheme.TEXT, true)
	shelf_box.add_child(_shelf_label)
	_shelf_bar = HBoxContainer.new()
	_shelf_bar.add_theme_constant_override("separation", 4)
	shelf_box.add_child(_shelf_bar)
	for i in StoreCatalog.MAX_SHELVES:
		var cell := Panel.new()
		cell.custom_minimum_size = Vector2(0, 10)
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_shelf_bar.add_child(cell)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	# Wrapping grid of piece cards, like the furniture store.
	_list = HFlowContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("h_separation", 6)
	_list.add_theme_constant_override("v_separation", 6)
	scroll.add_child(_list)


func _process(delta: float) -> void:
	_tick -= delta
	if _tick > 0.0 or controller == null:
		return
	_tick = 0.2
	if controller.is_home():
		_bank.text = "CASH  %s" % GameState.format_money(GameState.cash_count())
	else:
		_bank.text = "%s  ·  BANK  %s" % [Turf.shop_name(controller.business).to_upper(),
			GameState.format_money(GameState.bank_balance())]
	_refresh_shelves()


func _refresh() -> void:
	if controller == null or _list == null:
		return
	for b: Node in _sections.get_children():
		var id := StringName(b.get_meta(&"section"))
		style_tab(b as Button, id == controller.section)
		if id == StoreBuildController.SECTION_DESTROY and id == controller.section:
			(b as Button).add_theme_stylebox_override("normal", UITheme.button_box(UITheme.ERROR, UITheme.ERROR))
			(b as Button).add_theme_stylebox_override("hover", UITheme.button_box(UITheme.ERROR, UITheme.ACCENT))
	var shop := controller.section == StoreBuildController.SECTION_SHOP
	_tabs.visible = shop
	_tab_name.visible = shop
	for b: Node in _tabs.get_children():
		var on := StringName(b.get_meta(&"tab")) == controller.tab
		(b as TabTile).set_active(on)
		if on:
			_tab_name.text = String(b.get_meta(&"label"))
	var rows: Array[Dictionary] = []
	match controller.section:
		StoreBuildController.SECTION_BAG:
			rows = controller.bag_rows()
		StoreBuildController.SECTION_DESTROY, StoreBuildController.SECTION_PAINT:
			pass
		_:
			rows = controller.shop_rows()
	var key: Array = [controller.section, controller.tab if shop else &"", rows]
	if key != _list_key:
		_list_key = key
		_fill_list(rows)
	else:
		_restyle_cards()
	_basket.refresh()
	_refresh_shelves()
	if controller.menu_open() != _open:
		set_open(controller.menu_open())


func _fill_list(rows: Array[Dictionary]) -> void:
	for child: Node in _list.get_children():
		child.queue_free()
	match controller.section:
		StoreBuildController.SECTION_BAG:
			if rows.is_empty():
				_list.add_child(_note("Nothing to place.", UITheme.TEXT_MUTED))
			for row: Dictionary in rows:
				_list.add_child(_bag_row(row))
		StoreBuildController.SECTION_DESTROY:
			_list.add_child(DestroyMark.new())
		StoreBuildController.SECTION_PAINT:
			for card: Button in WallPaintCard.cards(controller):
				_list.add_child(card)
		_:
			for row: Dictionary in rows:
				_list.add_child(_item_row(row))


## The white brackets move to the selected card; nothing is rebuilt.
func _restyle_cards() -> void:
	for child: Node in _list.get_children():
		if not child.has_meta(&"piece"):
			continue
		var on := StringName(child.get_meta(&"piece")) == controller.selected \
			and controller.source == StringName(child.get_meta(&"source"))
		if on != bool(child.get_meta(&"selected", false)):
			select_card(child as Button, on)


func _refresh_shelves() -> void:
	if controller == null or _shelf_label == null or controller.is_home():
		return
	var now := Stores.shelf_count(controller.business)
	var after := controller.shelves_after()
	var boost := roundi((StoreCatalog.shelf_mult(after) - 1.0) * 100.0) if after > 0 else 0
	_shelf_label.text = "SALE SHELVES  %d / %d   ·   %s" % [after, StoreCatalog.MAX_SHELVES,
		"no sales" if after <= 0 else "sales +%d%%" % boost]
	for i in _shelf_bar.get_child_count():
		var cell := _shelf_bar.get_child(i) as Panel
		var fill := UITheme.PANEL_LIGHT
		if i < mini(now, after):
			fill = UITheme.ACCENT
		elif i < after:
			fill = UITheme.GOOD
		elif i < now:
			fill = UITheme.ERROR
		# Restyled only when its colour changes (this runs every 0.2 s).
		if cell.get_meta(&"fill", Color(0, 0, 0, 0)) != fill:
			cell.set_meta(&"fill", fill)
			cell.add_theme_stylebox_override("panel", UITheme.flat(fill, UITheme.BORDER, 1, 0))


## One piece: a card button with a big icon, the name and the price.
func _item_row(row: Dictionary) -> Control:
	var id := StringName(row["item"])
	var b := piece_card(id, GameState.format_money(int(row["price"])), UITheme.MONEY,
		id == controller.selected and controller.source == StoreBuildController.SECTION_SHOP)
	b.set_meta(&"piece", id)
	b.set_meta(&"source", StoreBuildController.SECTION_SHOP)
	b.pressed.connect(func() -> void:
		controller.select(id, false)
		Sfx.play_ui(&"ui_click", -14.0))
	return b


## A wrapped line of text across the card grid (a flow container gives a
## bare label no width).
func _note(text: String, color: Color) -> Label:
	var l := text_label(text, UITheme.FONT_SM, color, false, true)
	l.custom_minimum_size = Vector2(WIDTH - 52.0, 0)
	return l


## One bag kit: icon, name and how many (unpaid ones are locked).
func _bag_row(row: Dictionary) -> Control:
	var id := StringName(row["item"])
	var paid := int(row["paid"])
	var caption := "IN HANDS" if bool(row["held"]) else "x%d" % paid
	if paid <= 0:
		caption = "UNPAID"
	var b := piece_card(id, caption, UITheme.TEXT_DIM if paid > 0 else UITheme.ERROR,
		id == controller.selected and controller.source == StoreBuildController.SECTION_BAG,
		Color.WHITE if paid > 0 else Color(1, 1, 1, 0.45))
	b.set_meta(&"piece", id)
	b.set_meta(&"source", StoreBuildController.SECTION_BAG)
	if paid <= 0:
		b.tooltip_text = "%s\nPay for it at the shop first." % ItemDB.display_name(id)
	b.pressed.connect(func() -> void:
		controller.select(id, true)
		Sfx.play_ui(&"ui_click", -14.0))
	return b


## The shop card: [param item]'s icon (times [param tint]) over its name and
## [param caption] (the price, or a tag like EQUIPPED). [param selected]
## closes white brackets round it. Customize store and the clothing store.
static func piece_card(id: StringName, caption: String, caption_color: Color,
		selected: bool, tint: Color = Color.WHITE) -> Button:
	var item := ItemDB.get_item(id)
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(PIECE_W, 0)
	b.tooltip_text = item.info_text() if item != null else ""
	select_card(b, selected)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	col.offset_left = 4.0
	col.offset_right = -4.0
	col.offset_top = 6.0
	col.offset_bottom = -6.0
	col.add_theme_constant_override("separation", 2)
	b.add_child(col)
	var icon := TextureRect.new()
	icon.name = "Icon"
	icon.texture = Placeholder.icon_for(item) if item != null else null
	icon.self_modulate = tint
	icon.custom_minimum_size = Vector2(PIECE_ICON, PIECE_ICON)
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(icon)
	var name_l := text_label(item.display_name if item != null else String(id), UITheme.FONT_SM, UITheme.TEXT, true, true)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(name_l)
	var tag := text_label(caption, UITheme.FONT_SM, caption_color, true)
	tag.name = "Caption"
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(tag)
	# The button sizes to its column (free-floating children don't count).
	b.custom_minimum_size.y = PIECE_ICON + 52.0
	return b


## [method piece_card]'s look, with the white brackets when [param on].
static func select_card(b: Button, on: bool) -> void:
	UITheme.apply_item_button(b)
	b.set_meta(&"selected", on)
	if on:
		var sel := UITheme.slot_box(UITheme.PANEL_HOVER, UITheme.ACCENT, UITheme.BRACKET, 9.0)
		sel.set_content_margin_all(6)
		b.add_theme_stylebox_override("normal", sel)
		b.add_theme_stylebox_override("hover", sel)


static func style_tab(b: Button, on: bool) -> void:
	if on:
		UITheme.apply_primary_button(b)
	else:
		b.add_theme_stylebox_override("normal", UITheme.button_box(UITheme.PANEL_LIGHT, UITheme.BORDER))
		b.add_theme_stylebox_override("hover", UITheme.button_box(UITheme.PANEL_HOVER, UITheme.ACCENT))
		b.add_theme_stylebox_override("pressed", UITheme.button_box(UITheme.ACCENT_DIM, UITheme.ACCENT))
		b.add_theme_color_override("font_color", UITheme.TEXT_DIM)
		b.add_theme_color_override("font_hover_color", UITheme.TEXT)


static func panel_button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 30)
	b.add_theme_font_override("font", UITheme.font_title())
	b.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	if primary:
		UITheme.apply_primary_button(b)
	else:
		style_tab(b, false)
		b.add_theme_color_override("font_color", UITheme.TEXT)
	return b


static func text_label(text: String, size: int, color: Color, title: bool = false, wrap: bool = false) -> Label:
	var l := UITheme.make_label(text, size, color, title)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


static func rule() -> Control:
	var line := ColorRect.new()
	line.color = UITheme.BORDER
	line.custom_minimum_size = Vector2(0, 1)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


# --------------------------------------------------------------------------
# Widgets
# --------------------------------------------------------------------------

## A SHOP category in the one-row strip: its [HubTile] glyph on a plate
## (name in the tooltip and under the row). The picked one lights up and
## wears white corner brackets.
class TabTile extends Button:
	const PICTURE_PLATE := Color("2a2a2a")
	const PICTURE_PLATE_LIT := Color("3a3a3a")
	var glyph: StringName = &""
	## Pixel-art picture drawn instead of [member glyph] (whole-pixel scale,
	## nearest filter), tinted like the glyph.
	var picture: Texture2D
	## The picture in its own colours (item icons) on a lighter plate, so dark
	## pieces still read; a touch darker while idle.
	var picture_colours := false
	## Part of [member picture] to draw (an icon's used rect); empty = all of it.
	var picture_region := Rect2()
	## Glyph colour in place of the text tints (alpha 0 = the text tints).
	var glyph_color := Color(0, 0, 0, 0)
	var _active := false

	func _init() -> void:
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(0, StoreBuildPanel.TAB_H)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		flat = true

	func set_active(on: bool) -> void:
		if on != _active:
			_active = on
			queue_redraw()

	func is_active() -> bool:
		return _active

	func _draw() -> void:
		var hover := is_hovered()
		var fill := UITheme.PANEL_HOVER if _active or hover else UITheme.PANEL_LIGHT
		if picture != null and picture_colours:
			fill = PICTURE_PLATE_LIT if _active or hover else PICTURE_PLATE
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, fill)
		draw_rect(r.grow(-0.5), UITheme.BORDER_LIT if _active else UITheme.BORDER, false, 1.0)
		var tint := UITheme.TEXT if _active or hover else UITheme.TEXT_DIM
		if glyph_color.a > 0.0:
			tint = glyph_color
		if picture != null and picture_colours:
			tint = Color.WHITE if _active or hover else Color(0.82, 0.82, 0.82)
		if picture != null:
			texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			var src := picture_region if picture_region.has_area() else Rect2(Vector2.ZERO, picture.get_size())
			var ps := src.size
			var k := maxf(1.0, floorf(minf((size.x - 12.0) / ps.x, (size.y - 10.0) / ps.y)))
			var at := ((size - ps * k) * 0.5).floor()
			draw_texture_rect_region(picture, Rect2(at, ps * k), src, tint)
		else:
			var u := minf(size.x, size.y) * 0.3
			HubTile.paint_glyph(self, glyph, size * 0.5, u, tint, fill)
		if _active:
			HudPopup.paint_brackets(self, size.x, size.y, 2.0, UITheme.BRACKET, 7.0, 2.0)


## DESTROY tab body: the trash glyph in WANTED red, nothing to read (the HUD
## keys and the red trim frame say the rest).
class DestroyMark extends Control:
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(StoreBuildPanel.WIDTH - 52.0, 140.0)

	func _draw() -> void:
		var c := size * 0.5
		HubTile.paint_glyph(self, &"trash", c, 34.0, Color(BuildModeFrame.DESTROY_COLOR, 0.8), UITheme.WINDOW_TOP)


## The basket on the HUD, bottom centre: a dock-style tile per piece (icon,
## count, price; removals in red), the total, CLEAR and PURCHASE. HudPopup
## card face with white corner brackets; it unfolds in with a sheen when the
## first piece lands and hides again once empty.
class BasketBar extends Control:
	const TILE := 52.0
	const BOTTOM := 28.0
	const GAP := 24.0
	## The action [member purchase_key] shows, and its inset from the
	## button's left edge (the button widens so the centred word clears it).
	const PURCHASE_KEY := "toggle_build"
	const KEY_INSET := 6.0
	const PURCHASE_W := 124.0
	## Tiles shown before the rest fold into "+N".
	const MAX_TILES := 8

	var controller: StoreBuildController
	var panel: StoreBuildPanel
	var tiles_node: HBoxContainer
	var total_label: Label
	## Home SHOP: the card glyph and the cash / card split under the total.
	var pay_line: PayLine
	var purchase_button: Button
	## On PURCHASE while the panel is tucked away (the mouse aims, so the
	## button can't be clicked): the key that brings the mouse back
	## ([code]toggle_build[/code], B / the pad's button), drawn as a HUD keycap.
	var purchase_key: PanelContainer
	var clear_button: Button
	var _kicker: Label
	var _box: MarginContainer
	var _counts := {}
	var _shown := false
	var _bracket := HudPopup.BRACKET_TO
	var _sheen := -1.0
	var _anim: Tween

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		visible = false
		_box = MarginContainer.new()
		_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for side: String in ["left", "right"]:
			_box.add_theme_constant_override("margin_" + side, 16)
		for side: String in ["top", "bottom"]:
			_box.add_theme_constant_override("margin_" + side, 12)
		add_child(_box)
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 16)
		_box.add_child(row)
		tiles_node = HBoxContainer.new()
		tiles_node.name = "Tiles"
		tiles_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tiles_node.add_theme_constant_override("separation", 10)
		row.add_child(tiles_node)
		var sep := ColorRect.new()
		sep.color = Color(1, 1, 1, 0.16)
		sep.custom_minimum_size = Vector2(1, 0)
		sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(sep)
		var sum := VBoxContainer.new()
		sum.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sum.alignment = BoxContainer.ALIGNMENT_CENTER
		sum.add_theme_constant_override("separation", 0)
		row.add_child(sum)
		_kicker = StoreBuildPanel.text_label("TOTAL", UITheme.FONT_SM, UITheme.TEXT_DIM, true)
		sum.add_child(_kicker)
		total_label = StoreBuildPanel.text_label("", UITheme.FONT_LG, UITheme.TEXT, true)
		total_label.name = "Total"
		sum.add_child(total_label)
		pay_line = PayLine.new(11)
		pay_line.name = "PayLine"
		pay_line.alignment = BoxContainer.ALIGNMENT_BEGIN
		sum.add_child(pay_line)
		var buttons := VBoxContainer.new()
		buttons.alignment = BoxContainer.ALIGNMENT_CENTER
		buttons.add_theme_constant_override("separation", 6)
		row.add_child(buttons)
		purchase_button = StoreBuildPanel.panel_button("PURCHASE", true)
		purchase_button.name = "Purchase"
		purchase_button.custom_minimum_size = Vector2(124, 30)
		Juicy.attach(purchase_button)
		purchase_button.pressed.connect(func() -> void:
			if controller != null:
				controller.purchase())
		buttons.add_child(purchase_button)
		purchase_key = InputHints.make_keycap(PURCHASE_KEY, UITheme.FONT_SM - 1, true)
		purchase_key.name = "Key"
		purchase_key.set_anchors_preset(Control.PRESET_CENTER_LEFT)
		purchase_key.grow_vertical = Control.GROW_DIRECTION_BOTH
		purchase_key.offset_left = KEY_INSET
		purchase_key.visible = false
		purchase_button.add_child(purchase_key)
		clear_button = StoreBuildPanel.panel_button("CLEAR", false)
		clear_button.name = "Clear"
		clear_button.custom_minimum_size = Vector2(124, 24)
		clear_button.add_theme_font_size_override("font_size", 10)
		Juicy.attach(clear_button)
		clear_button.pressed.connect(func() -> void:
			if controller != null:
				controller.clear_basket())
		buttons.add_child(clear_button)

	## Rebuild from [method StoreBuildController.basket_lines].
	func refresh() -> void:
		if controller == null or tiles_node == null:
			return
		var lines := controller.basket_lines()
		var show := not lines.is_empty()
		var grew: Array[String] = []
		var counts := {}
		for line: Dictionary in lines:
			var key := "%s|%s" % [line["item"], line["remove"]]
			counts[key] = int(line["count"])
			if int(line["count"]) > int(_counts.get(key, 0)):
				grew.append(key)
		_counts = counts
		for child: Node in tiles_node.get_children():
			tiles_node.remove_child(child)
			child.queue_free()
		for i in mini(lines.size(), MAX_TILES):
			var line: Dictionary = lines[i]
			var tile := _tile(line)
			tiles_node.add_child(tile)
			if grew.has("%s|%s" % [line["item"], line["remove"]]) and _shown:
				# After the row has laid it out, so it punches round its centre.
				(func() -> void:
					if is_instance_valid(tile):
						Juicy.punch(tile, 1.16)).call_deferred()
		if lines.size() > MAX_TILES:
			var more := StoreBuildPanel.text_label("+%d" % (lines.size() - MAX_TILES), UITheme.FONT_MD,
				UITheme.TEXT_DIM, true)
			more.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			tiles_node.add_child(more)
		if lines.is_empty():
			tiles_node.add_child(StoreBuildPanel.text_label("BASKET", UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
		var due := controller.basket_due()
		var short := due > controller.funds()
		_kicker.text = "TOTAL" if due >= 0 else "REFUND"
		total_label.text = GameState.format_money(absi(due))
		total_label.add_theme_color_override("font_color",
			UITheme.ERROR if short else (UITheme.MONEY if due < 0 else UITheme.TEXT))
		purchase_button.disabled = lines.is_empty() or short
		clear_button.disabled = lines.is_empty()
		purchase_key.visible = not purchase_button.disabled and not controller.menu_open()
		if controller.is_home() and due > 0:
			pay_line.show_for(due, CardSellers.BUILD_SHOP)
		else:
			pay_line.visible = false
		_set_shown(show)
		_fit.call_deferred()

	func _tile(line: Dictionary) -> Control:
		var id := StringName(line["item"])
		var remove := bool(line["remove"])
		var item := ItemDB.get_item(id)
		var col := VBoxContainer.new()
		col.name = "Tile_%s%s" % [id, "_remove" if remove else ""]
		col.mouse_filter = Control.MOUSE_FILTER_PASS
		col.tooltip_text = String(line["name"])
		col.add_theme_constant_override("separation", 3)
		var cell := Panel.new()
		cell.name = "Cell"
		cell.custom_minimum_size = Vector2(TILE, TILE)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# The quick-slot dock's look: dark cell, corner brackets.
		cell.add_theme_stylebox_override("panel", UITheme.slot_box(Color(0, 0, 0, 0.62),
			Color(1, 1, 1, 0.08), UITheme.ERROR if remove else UITheme.BRACKET, 9.0))
		col.add_child(cell)
		var icon := TextureRect.new()
		icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		icon.offset_left = 6.0
		icon.offset_top = 6.0
		icon.offset_right = -6.0
		icon.offset_bottom = -6.0
		icon.texture = Placeholder.icon_for(item) if item != null else null
		icon.self_modulate = Color(1, 1, 1, 0.45) if remove else Color.WHITE
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(icon)
		var count := int(line["count"])
		if count > 1:
			var n := StoreBuildPanel.text_label("x%d" % count, 11, UITheme.TEXT, true)
			n.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
			n.offset_left = -36.0
			n.offset_top = -16.0
			n.offset_right = -4.0
			n.offset_bottom = -1.0
			n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			n.add_theme_color_override("font_outline_color", Color.BLACK)
			n.add_theme_constant_override("outline_size", 4)
			cell.add_child(n)
		var total := int(line["total"])
		var price := StoreBuildPanel.text_label(("+" if total < 0 else "") + GameState.format_money(absi(total)),
			10, UITheme.MONEY if total < 0 else UITheme.TEXT_DIM, true)
		price.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(price)
		return col

	func _set_shown(on: bool) -> void:
		if on == _shown:
			return
		_shown = on
		if _anim != null and _anim.is_valid():
			_anim.kill()
		if not on:
			visible = false
			return
		visible = true
		_fit()
		Juicy.unfold_in(self)
		_bracket = HudPopup.BRACKET_FROM
		_sheen = 0.0
		_anim = create_tween().set_parallel(true)
		_anim.tween_property(self, ^"_bracket", HudPopup.BRACKET_TO, 0.32) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT).set_delay(0.08)
		_anim.tween_property(self, ^"_sheen", 1.0, 0.6).set_delay(0.12)
		_anim.chain().tween_callback(func() -> void: _sheen = -1.0)

	func shown() -> bool:
		return _shown

	## Size to the content, centred along the bottom of the screen in the space
	## the open panel leaves free.
	func _fit() -> void:
		if _box == null or get_parent() == null:
			return
		_fit_purchase()
		var want := _box.get_combined_minimum_size()
		if size != want:
			size = want
			_box.size = want
			queue_redraw()
		var screen := (get_parent() as Control).size
		var left := (panel.card_right() + GAP) if panel != null and panel.is_open() else 0.0
		var x := (screen.x - want.x) * 0.5
		x = maxf(x, left)
		position = Vector2(roundf(x), roundf(screen.y - BOTTOM - want.y))
		pivot_offset = size * 0.5

	## PURCHASE widens while its key shows so the centred word clears the key
	## (a keyboard key, a rebind, or the pad's button: their widths differ).
	func _fit_purchase() -> void:
		if purchase_button == null or purchase_key == null:
			return
		# A pad button is drawn bare ([InputHints.PadGlyph]); on the light
		# button its pale arms vanish, so it sits on the keycap's dark face.
		if InputHints.pad_mode and purchase_key.get_theme_stylebox(&"panel") is StyleBoxEmpty:
			var face := UITheme.PANEL_HOVER
			face.a = InputHints.KEY_ALPHA
			var plate := UITheme.flat(face, UITheme.BORDER_LIT, 1, 2, 0, false)
			plate.border_width_bottom = 2
			purchase_key.add_theme_stylebox_override(&"panel", plate)
		var w := PURCHASE_W
		if purchase_key.visible:
			var font := purchase_button.get_theme_font(&"font")
			var text_w := font.get_string_size(purchase_button.atr(purchase_button.text), HORIZONTAL_ALIGNMENT_LEFT, -1,
				purchase_button.get_theme_font_size(&"font_size")).x if font != null else 64.0
			var key_w := purchase_key.get_combined_minimum_size().x
			w = maxf(w, text_w + (KEY_INSET + key_w + 8.0) * 2.0)
		if not is_equal_approx(purchase_button.custom_minimum_size.x, w):
			purchase_button.custom_minimum_size.x = w

	func _process(_delta: float) -> void:
		if not visible:
			return
		_fit()
		if _anim != null and _anim.is_valid():
			queue_redraw()

	func _draw() -> void:
		HudPopup.paint_card(self, size.x, size.y, 0.82)
		HudPopup.paint_sheen(self, size.x, size.y, _sheen)
		HudPopup.paint_brackets(self, size.x, size.y, _bracket, UITheme.BRACKET, 14.0, 2.0)
