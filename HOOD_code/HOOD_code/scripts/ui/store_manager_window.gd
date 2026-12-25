class_name StoreManagerWindow
extends MissionPlannerWindow

## Back-office computer of a business the crew owns: the Mission Planner
## rebranded as TILL OS, bound to one shop ([member business]). The same
## full-screen hub of picture tiles, each opening a full-screen page:
##
##   STOCK      the shop's picture fills the screen; product cards in a big
##              see-through panel, the basket (or the running delivery) in the
##              side panel. ORDER pays from the family bank; a countdown runs
##              until the van parks out back ([Stores])
##   EARNINGS   the same layout: the till in big type with COLLECT and the
##              shop's numbers, recent sales in the side panel
##   UPGRADES   shop perks (margins, freight, customers) and the sale shelf count;
##              the laundromat's laundering perks (limit, speed) instead
##   LAUNDER    a slider of pocket cash (up to the shop's batch limit) into the
##              wash; a running batch shows its countdown ([Stores] laundering)
##
## A laundering front ([method TurfCatalog.is_launder]) shuts STOCK.

const APP_STOCK := &"stock"
const APP_EARN := &"earnings"
const APP_UPGRADES := &"upgrades"
const APP_LAUNDER := &"launder"
const STORE_APPS: Array[Dictionary] = [
	{"id": APP_STOCK, "label": "STOCK", "glyph": &"box", "picture": "store_stock",
		"hint": "Order boxes for the shelves, delivered out back."},
	{"id": APP_EARN, "label": "EARNINGS", "glyph": &"cash", "picture": "store_earnings",
		"hint": "The till and recent sales. Collect to the bank."},
	{"id": APP_UPGRADES, "label": "UPGRADES", "glyph": &"perks", "picture": "store_upgrades",
		"hint": "Better margins, cheaper freight, more customers."},
	{"id": APP_LAUNDER, "label": "LAUNDER", "glyph": &"washer", "picture": "store_launder",
		"hint": "Wash pocket cash into the family bank."},
]
## STOCK on a laundering front (red, no [LOCKED] tag).
const NO_STOCK_TEXT := "Not available for this business"
## UPGRADES' hint on a laundering front.
const LAUNDER_PERKS_HINT := "Bigger batches, shorter cycles."

## Monochrome like the game windows; green stays for money only.
const HEAD := UITheme.ACCENT
const TILL_GREEN := UITheme.MONEY
## STOCK product card width; the grid wraps as many as fit per row.
const PRODUCT_CARD_W := 196.0
## A stock bar under this share (one box of [constant StoreCatalog.FULL_BOXES])
## is drawn red: running out. Yellow is the boxes on their way.
const LOW_STOCK := 1.0 / StoreCatalog.FULL_BOXES

var business: StringName = &""

var _basket: Dictionary = {} ## product (String) -> boxes
## product (String) -> stepper value, only once the player moved it (it then
## shows on the card's stock bar until ADD).
var _picks: Dictionary = {}
## Full-screen pictures of the bound shop behind STOCK and EARNINGS.
var _backdrops: Array[TextureRect] = []

# STOCK
var _stock_title: Label
var _stock_list: HFlowContainer
var _basket_panel: VBoxContainer
var _stock_order_panel: VBoxContainer
var _basket_rows: VBoxContainer
var _basket_total: Label
var _basket_boxes: Label
var _stock_order_button: Button
var _eta_label: Label
var _eta_note: Label
var _stock_order_rows: VBoxContainer
var _tick_left := 0.0
## Shop and delivery state the product cards were built for: a refresh with
## the same only updates their numbers ([method _update_card]). Building the
## furniture store's 66 cards again on every sale cost 100 ms on the dev PC.
var _cards_for := ""
## Cards (re)built so far: smoke counts them while the manager sits open.
var cards_built := 0

# EARNINGS
var _till_label: Label
var _collect_button: Button
var _stat_values: Dictionary = {} ## stat key -> value Label
var _log_box: VBoxContainer
var _shelf_rows: VBoxContainer
## Shop the SHELVES rows were built for; product (String) -> its row. A
## refresh reorders and updates them ([method _update_shelf_row]).
var _shelf_for: StringName = &""
var _shelf_by: Dictionary = {}
## Hash of the sales log on RECENT SALES (-1: not drawn yet).
var _log_hash := -1
## SHELVES rows (re)built so far (smoke).
var shelf_rows_built := 0

# UPGRADES
var _upgrade_title: Label
var _upgrade_shelves: Label
var _upgrade_tree: ShopPerkTreeView
## Hire Employee: the name card after the confirm ([method _ask_employee_name]).
var _hire_card: Dictionary = {}

# LAUNDER
var _launder_title: Label
var _launder_amount: Label
var _launder_slider: HSlider
var _launder_max: Label
var _launder_note: Label
var _launder_button: Button
var _launder_all: Button
var _launder_clock_box: VBoxContainer
var _launder_clock: Label
var _launder_clock_note: Label
var _launder_stats: Dictionary = {} ## stat key -> value Label


func _init() -> void:
	hub_title = "TILL OS"
	os_tagline = "open for business."


## Interactable on a [code]store_computer[/code] (or the computer itself).
func bind_station(station: Node) -> void:
	var host: Node = station.get_parent() if station is Interactable else station
	var id := StringName(host.get("business")) if host != null else &""
	if id != business:
		_basket.clear()
		_picks.clear()
	business = id


func _app_list() -> Array[Dictionary]:
	return STORE_APPS


func _is_immersive(id: StringName) -> bool:
	return id == APP_STOCK or id == APP_EARN or id == APP_LAUNDER or super._is_immersive(id)


## A laundering front's UPGRADES tile and page title speak of its own perks.
func _app_row(id: StringName) -> Dictionary:
	var row := super._app_row(id)
	if id == APP_UPGRADES and TurfCatalog.is_launder(business):
		row = row.duplicate()
		row["hint"] = LAUNDER_PERKS_HINT
	return row


## A laundering front has nothing to stock.
func _tile_lock_reason(id: StringName) -> String:
	if id == APP_STOCK and TurfCatalog.is_launder(business):
		return NO_STOCK_TEXT
	return ""


func _build_app_body(id: StringName) -> Control:
	match id:
		APP_STOCK:
			return _build_stock()
		APP_EARN:
			return _build_earnings()
		APP_UPGRADES:
			return _build_upgrades()
		APP_LAUNDER:
			return _build_launder()
	return super._build_app_body(id)


func _on_before_open() -> void:
	os_tagline = "%s  ·  open for business." % Turf.shop_name(business)
	# The bound shop's street picture (same as its REAL ESTATE card).
	var shop_picture := _estate_picture(TurfCatalog.picture(business))
	for pic: TextureRect in _backdrops:
		pic.texture = shop_picture
	var stock := tile(APP_STOCK) as HubTile
	if stock != null:
		stock.lock_plain = true
	var perks := tile(APP_UPGRADES) as HubTile
	if perks != null:
		perks.hint = String(_app_row(APP_UPGRADES).get("hint", ""))
	super._on_before_open()


func _on_app_shown(id: StringName) -> void:
	super._on_app_shown(id)
	match id:
		APP_STOCK:
			_refresh_stock()
		APP_EARN:
			_refresh_earnings()
		APP_UPGRADES:
			_refresh_upgrades()
		APP_LAUNDER:
			# Starts on everything this batch can take.
			if _launder_slider != null:
				_launder_slider.max_value = Stores.launder_cap(business)
				_launder_slider.value = _launder_slider.max_value
			_refresh_launder()


func _hook(on: bool) -> void:
	super._hook(on)
	if Stores == null:
		return
	if on and not Stores.stores_changed.is_connected(_on_stores_changed):
		Stores.stores_changed.connect(_on_stores_changed)
	elif not on and Stores.stores_changed.is_connected(_on_stores_changed):
		Stores.stores_changed.disconnect(_on_stores_changed)


## Another shop's sale or order ([member Stores.change_of]) shows nothing here.
func _on_stores_changed() -> void:
	if Stores.change_of != &"" and Stores.change_of != business:
		return
	_refresh_all()


func _refresh_all() -> void:
	if not is_open:
		return
	super._refresh_all()
	if not Stores.owned(business):
		close()
		return
	if app_open(APP_STOCK):
		_refresh_stock()
	if app_open(APP_EARN):
		_refresh_earnings()
	if app_open(APP_UPGRADES):
		_refresh_upgrades()
	if app_open(APP_LAUNDER):
		_refresh_launder()


func _process(delta: float) -> void:
	super._process(delta)
	if not is_open or not (app_open(APP_STOCK) or app_open(APP_LAUNDER)):
		return
	_tick_left -= delta
	if _tick_left <= 0.0:
		_tick_left = 0.25
		if app_open(APP_STOCK):
			_refresh_eta()
		else:
			# The countdown, and the slider's top as pocket cash comes and goes.
			_refresh_launder()


# --------------------------------------------------------------------------
# STOCK
# --------------------------------------------------------------------------

func _build_stock() -> Control:
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrops.append(_page_backdrop(page))

	var main := _main_panel(page)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	main.add_child(head)
	var title := _label("SHELF STOCK", UITheme.FONT_LG, HEAD, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	_stock_title = _label("", UITheme.FONT_SM, UITheme.TEXT_MUTED)
	_stock_title.size_flags_vertical = Control.SIZE_SHRINK_END
	head.add_child(_stock_title)
	main.add_child(_hline())
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	main.add_child(scroll)
	# Wrapping grid of product cards, like the furniture store.
	_stock_list = HFlowContainer.new()
	_stock_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stock_list.add_theme_constant_override("h_separation", 10)
	_stock_list.add_theme_constant_override("v_separation", 10)
	_stock_list.resized.connect(_fit_cards)
	scroll.add_child(_stock_list)

	var side := _side_panel(page)
	_basket_panel = VBoxContainer.new()
	_basket_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_basket_panel.add_theme_constant_override("separation", 8)
	side.add_child(_basket_panel)
	_basket_panel.add_child(_label("BASKET", UITheme.FONT_LG, HEAD, true))
	var basket_scroll := ScrollContainer.new()
	basket_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	basket_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_basket_panel.add_child(basket_scroll)
	_basket_rows = VBoxContainer.new()
	_basket_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_basket_rows.add_theme_constant_override("separation", 4)
	basket_scroll.add_child(_basket_rows)
	_basket_panel.add_child(_hline())
	_basket_boxes = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
	_basket_panel.add_child(_basket_boxes)
	_basket_total = _label("", UITheme.FONT_XL, UITheme.TEXT, true)
	_basket_panel.add_child(_basket_total)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	_basket_panel.add_child(buttons)
	var clear := _button("CLEAR", UITheme.FONT_SM)
	clear.custom_minimum_size = Vector2(110, 44)
	clear.pressed.connect(func() -> void:
		_basket.clear()
		Sfx.play_ui(&"ui_click", -12.0)
		_refresh_stock())
	buttons.add_child(clear)
	_stock_order_button = _button("ORDER", UITheme.FONT_MD, true, HEAD)
	_stock_order_button.custom_minimum_size = Vector2(0, 44)
	_stock_order_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stock_order_button.pressed.connect(_on_order_stock)
	buttons.add_child(_stock_order_button)

	_stock_order_panel = VBoxContainer.new()
	_stock_order_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stock_order_panel.add_theme_constant_override("separation", 8)
	side.add_child(_stock_order_panel)
	_stock_order_panel.add_child(_label("DELIVERY", UITheme.FONT_LG, HEAD, true))
	_eta_label = _label("", 56, UITheme.TEXT, true)
	_eta_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stock_order_panel.add_child(_eta_label)
	_eta_note = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
	_eta_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stock_order_panel.add_child(_eta_note)
	_stock_order_panel.add_child(_hline())
	_stock_order_rows = VBoxContainer.new()
	_stock_order_rows.add_theme_constant_override("separation", 4)
	_stock_order_panel.add_child(_stock_order_rows)
	return page


func _refresh_stock() -> void:
	if _stock_list == null:
		return
	_stock_title.text = "%s  ·  %d units on the shelves" % [Turf.shop_name(business),
		Stores.total_stock(business)]
	var busy := Stores.has_order(business)
	var cards_for := "%s|%s" % [business, busy]
	var rebuild := cards_for != _cards_for or _stock_list.get_child_count() == 0
	_cards_for = cards_for
	var boxes: Array[Control] = [_basket_rows, _stock_order_rows]
	if rebuild:
		boxes.append(_stock_list)
	for box: Control in boxes:
		for child: Node in box.get_children():
			box.remove_child(child)
			child.queue_free()
	if rebuild:
		for row: Dictionary in StoreCatalog.products(business):
			_stock_list.add_child(_product_card(row, busy))
		UITheme.apply_tree(_stock_list)
		_fit_cards.call_deferred()
	else:
		for card: Node in _stock_list.get_children():
			_update_card(card as Control, busy)
	_basket_panel.visible = not busy
	_stock_order_panel.visible = busy
	if busy:
		_fill_stock_order_rows()
	else:
		_fill_basket_rows()
	_refresh_eta()
	UITheme.apply_tree(_basket_rows)
	UITheme.apply_tree(_stock_order_rows)


## A built card's stock bar, shelf count, stepper and preview, from the
## shop's numbers now. A card whose stock crossed the red line or sold out
## (or came back) is built again in its place, colours and all.
func _update_card(card: Control, busy: bool) -> void:
	if card == null or not card.has_meta(&"refs"):
		return
	var refs: Dictionary = card.get_meta(&"refs")
	var id := String(refs["id"])
	var have := Stores.stock(business, StringName(id))
	var ratio := Stores.fill_ratio(business, StringName(id))
	if (have <= 0) != bool(refs["sold_out"]) or (ratio < LOW_STOCK) != bool(refs["low"]):
		var row := StoreCatalog.product(business, StringName(id))
		if row.is_empty():
			return
		var at := card.get_index()
		var width := card.custom_minimum_size.x
		_stock_list.remove_child(card)
		card.queue_free()
		var fresh := _product_card(row, busy)
		fresh.custom_minimum_size.x = width
		_stock_list.add_child(fresh)
		_stock_list.move_child(fresh, at)
		UITheme.apply_tree(fresh)
		return
	var bar := refs["bar"] as ProgressBar
	bar.value = ratio
	(refs["have"] as Label).text = "%d on the shelf" % have if have > 0 else "SOLD OUT"
	(refs["pick"] as Label).text = str(int(_picks.get(id, 1)))
	_show_incoming(bar, refs["gain"] as Label, _incoming_boxes(id, busy), StringName(id))


## Widens the product cards so every row of the grid fills the panel.
func _fit_cards() -> void:
	if _stock_list == null or _stock_list.size.x <= 0.0:
		return
	var gap := float(_stock_list.get_theme_constant("h_separation"))
	var cols := maxi(1, int((_stock_list.size.x + gap) / (PRODUCT_CARD_W + gap)))
	var width := floorf((_stock_list.size.x - gap * float(cols - 1)) / float(cols)) - 1.0
	for card: Node in _stock_list.get_children():
		var c := card as Control
		if c != null and not is_equal_approx(c.custom_minimum_size.x, width):
			c.custom_minimum_size.x = width


func _product_card(row: Dictionary, busy: bool) -> Control:
	var id := String(row["id"])
	var item := ItemDB.get_item(StringName(id))
	var card := PanelContainer.new()
	card.name = "Card_%s" % id
	card.custom_minimum_size = Vector2(PRODUCT_CARD_W, 0)
	card.tooltip_text = item.info_text() if item != null else ""
	card.add_theme_stylebox_override("panel", _list_card_style(false))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	card.add_child(v)
	var icon_box := CenterContainer.new()
	icon_box.custom_minimum_size = Vector2(0, 96)
	v.add_child(icon_box)
	var icon := TextureRect.new()
	icon.texture = Placeholder.icon_for(item)
	icon.custom_minimum_size = Vector2(88, 88)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_box.add_child(icon)
	var name_l := _label(String(row["name"]), UITheme.FONT_MD, UITheme.TEXT, true)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(name_l)
	# TRANSLATORS: Stock.gom product card: units in one box ordered, then what one unit sells for on the shelf.
	var terms := _label("Box of %d  ·  sells %s" % [int(row["units"]),
		GameState.format_money(int(row["price"]))], UITheme.FONT_SM, UITheme.TEXT_DIM)
	terms.name = "BoxTerms"
	terms.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(terms)
	var have := Stores.stock(business, StringName(id))
	var ratio := Stores.fill_ratio(business, StringName(id))
	var bar := _fill_bar(ratio)
	bar.name = "StockBar"
	bar.custom_minimum_size.x = 0.0
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(bar)
	# "36 on the shelf  +48": the yellow count is what the boxes bring.
	var shelf_line := HBoxContainer.new()
	shelf_line.alignment = BoxContainer.ALIGNMENT_CENTER
	shelf_line.add_theme_constant_override("separation", 6)
	v.add_child(shelf_line)
	var color := DXRK_RED if ratio < LOW_STOCK else TILL_GREEN
	var on_shelf := _label("%d on the shelf" % have if have > 0 else "SOLD OUT", UITheme.FONT_SM, color, have <= 0)
	on_shelf.name = "OnShelf"
	shelf_line.add_child(on_shelf)
	var gain := _label("", UITheme.FONT_SM, NEWS_YELLOW, true)
	gain.name = "Incoming"
	shelf_line.add_child(gain)
	var show_preview := func() -> void:
		_show_incoming(bar, gain, _incoming_boxes(id, busy), StringName(id))
	show_preview.call()
	var cost := _label("%s / box" % GameState.format_money(int(row["cost"])), UITheme.FONT_SM, HEAD, true)
	cost.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(cost)
	var stepper := HBoxContainer.new()
	stepper.alignment = BoxContainer.ALIGNMENT_CENTER
	stepper.add_theme_constant_override("separation", 4)
	v.add_child(stepper)
	var pick := int(_picks.get(id, 1))
	var minus := _button("-", UITheme.FONT_SM)
	minus.name = "Minus"
	minus.custom_minimum_size = Vector2(34, 30)
	minus.disabled = busy
	stepper.add_child(minus)
	var count := _label(str(pick), UITheme.FONT_MD, UITheme.TEXT, true)
	count.custom_minimum_size = Vector2(28, 0)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stepper.add_child(count)
	var plus := _button("+", UITheme.FONT_SM)
	plus.name = "Plus"
	plus.custom_minimum_size = Vector2(34, 30)
	plus.disabled = busy
	stepper.add_child(plus)
	var add := _button("ADD", UITheme.FONT_SM, true, HEAD)
	add.name = "Add"
	add.custom_minimum_size = Vector2(0, 34)
	add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add.disabled = busy
	v.add_child(add)
	minus.pressed.connect(func() -> void:
		_picks[id] = maxi(1, int(_picks.get(id, 1)) - 1)
		count.text = str(_picks[id])
		show_preview.call()
		Sfx.play_ui(&"ui_click", -16.0))
	plus.pressed.connect(func() -> void:
		_picks[id] = mini(StoreCatalog.MAX_BOXES, int(_picks.get(id, 1)) + 1)
		count.text = str(_picks[id])
		show_preview.call()
		Sfx.play_ui(&"ui_click", -16.0))
	add.pressed.connect(_add_to_basket.bind(id))
	card.set_meta(&"refs", {"id": id, "bar": bar, "have": on_shelf, "gain": gain, "pick": count,
		"sold_out": have <= 0, "low": ratio < LOW_STOCK})
	cards_built += 1
	return card


## Boxes of [param id] the card's bar previews: the delivery's while one runs,
## else the basket's plus the stepper once the player moved it.
func _incoming_boxes(id: String, busy: bool) -> int:
	if busy:
		return (Stores.order(business).get("left", []) as Array).count(id)
	return int(_basket.get(id, 0)) + int(_picks.get(id, 0))


## Units [param boxes] boxes of [param product] bring: the running delivery's
## box size when one is on its way, else today's.
func _box_gain(product: StringName, boxes: int) -> int:
	if boxes <= 0:
		return 0
	if Stores.has_order(business):
		return Stores.order_box_units(business, product) * boxes
	return StoreCatalog.box_units(product) * boxes


## The yellow part of a stock bar and the "+N" under it: how far [param boxes]
## boxes of [param product] fill the bar (never past full).
func _show_incoming(bar: ProgressBar, gain: Label, boxes: int, product: StringName) -> void:
	var units := _box_gain(product, boxes)
	var add := float(units) / float(maxi(1, StoreCatalog.full_units(product)))
	_set_preview(bar, add)
	gain.text = "+%d" % units if units > 0 else ""
	gain.visible = units > 0


## Width of the yellow preview segment on [param bar] (share of the bar
## after its fill, capped at the end of the bar).
static func preview_share(bar: ProgressBar) -> float:
	var seg := bar.get_node_or_null(^"Preview") as Control
	if seg == null or not seg.visible:
		return 0.0
	return seg.anchor_right - seg.anchor_left


static func _set_preview(bar: ProgressBar, add: float) -> void:
	var seg := bar.get_node_or_null(^"Preview") as Control
	if seg == null:
		return
	var from := clampf(bar.value, 0.0, 1.0)
	var to := clampf(from + maxf(add, 0.0), 0.0, 1.0)
	seg.visible = to > from
	seg.anchor_left = from
	seg.anchor_right = to


## Stock bar: green, red under [constant LOW_STOCK] (less than a box), with a
## hidden yellow "Preview" segment for boxes on the way ([method _set_preview]).
func _fill_bar(ratio: float) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(150, 10)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.show_percentage = false
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = ratio
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fill := DXRK_RED if ratio < LOW_STOCK else TILL_GREEN
	bar.add_theme_stylebox_override("background", UITheme.flat(Color(0, 0, 0, 0.45), UITheme.BORDER, 1, 0, UITheme.RADIUS, false))
	bar.add_theme_stylebox_override("fill", UITheme.flat(fill, fill, 0, 0, UITheme.RADIUS, false))
	var seg := Panel.new()
	seg.name = "Preview"
	seg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	seg.anchor_top = 0.0
	seg.anchor_bottom = 1.0
	seg.add_theme_stylebox_override("panel", UITheme.flat(NEWS_YELLOW, NEWS_YELLOW, 0, 0, UITheme.RADIUS, false))
	seg.visible = false
	bar.add_child(seg)
	return bar


func _add_to_basket(id: String) -> void:
	var want := int(_picks.get(id, 1))
	var room := StoreCatalog.MAX_BOXES - StoreCatalog.basket_boxes(_basket)
	if room <= 0:
		UIManager.toast("The van takes %d boxes at most." % StoreCatalog.MAX_BOXES, UIManager.ToastKind.WARN, 2.2)
		return
	_basket[id] = int(_basket.get(id, 0)) + mini(want, room)
	# Back to one box; the bar keeps showing the basket.
	_picks.erase(id)
	Sfx.play_ui(&"ui_confirm", -12.0)
	_refresh_stock()


## Rows with a count ("2x Gear") keep the English name: the label
## translates it on screen ([HoodTranslation] counted names), also after a
## language switch.
func _fill_basket_rows() -> void:
	var boxes := StoreCatalog.basket_boxes(_basket)
	var units := 0
	if _basket.is_empty():
		_basket_rows.add_child(_label("Empty. Add boxes from the shelf stock.", UITheme.FONT_SM, UITheme.TEXT_MUTED, false, true))
	for key: Variant in _basket:
		var info := StoreCatalog.product(business, StringName(key))
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 6)
		units += int(info.get("units", 0)) * int(_basket[key])
		var name_label := _label("%dx %s" % [int(_basket[key]), String(info.get("name", key))],
			UITheme.FONT_SM, UITheme.TEXT)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name_label)
		line.add_child(_label(GameState.format_money(int(info.get("cost", 0)) * int(_basket[key])), UITheme.FONT_SM, HEAD, true))
		var drop := _button("x", UITheme.FONT_SM)
		drop.custom_minimum_size = Vector2(26, 24)
		drop.pressed.connect(func() -> void:
			_basket.erase(key)
			Sfx.play_ui(&"ui_click", -14.0)
			_refresh_stock())
		line.add_child(drop)
		_basket_rows.add_child(line)
	var cost := StoreCatalog.basket_cost(business, _basket)
	_basket_boxes.text = "%d / %d boxes  ·  %d units" % [boxes, StoreCatalog.MAX_BOXES, units]
	_basket_total.text = "TOTAL  %s" % GameState.format_money(cost)
	_stock_order_button.disabled = boxes <= 0 or cost > GameState.bank_balance()
	_stock_order_button.tooltip_text = "Not enough in the family bank." if cost > GameState.bank_balance() else ""


func _fill_stock_order_rows() -> void:
	var job := Stores.order(business)
	var counts := {}
	for key: Variant in job.get("left", []):
		counts[String(key)] = int(counts.get(String(key), 0)) + 1
	for key: Variant in counts:
		var info := StoreCatalog.product(business, StringName(key))
		_stock_order_rows.add_child(_label("%dx %s" % [int(counts[key]), String(info.get("name", key))],
			UITheme.FONT_SM, UITheme.TEXT))


func _refresh_eta() -> void:
	if _eta_label == null or not Stores.has_order(business):
		return
	if Stores.order_arrived(business):
		_eta_label.text = "OUT BACK"
		_eta_label.add_theme_color_override("font_color", TILL_GREEN)
		var left := Stores.boxes_left(business)
		if Stores.van_emptied(business):
			# The van left once its bay was empty; the boxes wait outside.
			_eta_note.text = Loc.plural(
				"The van is unloaded and gone. Throw the boxes onto the shelves. %d box left.",
				"The van is unloaded and gone. Throw the boxes onto the shelves. %d boxes left.",
				left) % left
			return
		_eta_note.text = Loc.plural(
			"The van is open behind the store. Carry the boxes in and throw them onto the shelves. %d box left.",
			"The van is open behind the store. Carry the boxes in and throw them onto the shelves. %d boxes left.",
			left) % left
		return
	if Stores.order_waiting(business):
		# Its timer ran out mid-heist or mission: it comes once the job ends.
		_eta_label.text = "WAITING"
		_eta_label.add_theme_color_override("font_color", UITheme.TEXT)
		_eta_note.text = "The van is waiting for you to finish the job. It parks behind the store right after."
		return
	var secs := int(ceilf(Stores.order_eta(business)))
	_eta_label.text = "%d:%02d" % [secs / 60, secs % 60]
	_eta_label.add_theme_color_override("font_color", UITheme.TEXT)
	_eta_note.text = "Van on its way. It parks behind the store and opens up."


func _on_order_stock() -> void:
	if _basket.is_empty():
		return
	var cost := StoreCatalog.basket_cost(business, _basket)
	var boxes := StoreCatalog.basket_boxes(_basket)
	var basket := _basket.duplicate()
	_ask_confirm("ORDER STOCK",
		Loc.plural("Order %d box for %s from the family bank? The van takes one to two minutes.",
			"Order %d boxes for %s from the family bank? The van takes one to two minutes.", boxes)
			% [boxes, GameState.format_money(cost)],
		"ORDER", func() -> void:
			Stores.request_order(business, basket)
			_basket.clear())


# --------------------------------------------------------------------------
# EARNINGS
# --------------------------------------------------------------------------

func _build_earnings() -> Control:
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrops.append(_page_backdrop(page))

	var main := _main_panel(page)
	main.add_theme_constant_override("separation", 14)
	main.add_child(_label("IN THE TILL", UITheme.FONT_MD, UITheme.TEXT_MUTED, true))
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 24)
	main.add_child(top)
	_till_label = _label("", 72, TILL_GREEN, true)
	_till_label.name = "TillAmount"
	_till_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_till_label)
	_collect_button = _button("COLLECT TO BANK", UITheme.FONT_MD, true, TILL_GREEN)
	_collect_button.custom_minimum_size = Vector2(260, 56)
	_collect_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_collect_button.pressed.connect(func() -> void:
		Stores.request_collect(business))
	top.add_child(_collect_button)
	main.add_child(_hline())
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 16)
	main.add_child(grid)
	for stat: Array in [[&"sold", "UNITS SOLD"], [&"taken", "TAKEN AT THE TILL"],
			[&"banked", "BANKED"], [&"stock", "UNITS ON THE SHELVES"]]:
		var tile := PanelContainer.new()
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tile.add_theme_stylebox_override("panel", _list_card_style(false))
		var pair := _stat_pair(String(stat[1]), "", UITheme.TEXT)
		pair.add_theme_constant_override("separation", 4)
		var value := pair.get_child(1) as Label
		value.add_theme_font_size_override("font_size", UITheme.FONT_XL)
		_stat_values[stat[0]] = value
		tile.add_child(pair)
		grid.add_child(tile)
	main.add_child(_label("SHELVES", UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
	var shelf_scroll := ScrollContainer.new()
	shelf_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	shelf_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	main.add_child(shelf_scroll)
	_shelf_rows = VBoxContainer.new()
	_shelf_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_shelf_rows.add_theme_constant_override("separation", 6)
	shelf_scroll.add_child(_shelf_rows)

	var side := _side_panel(page)
	side.add_child(_label("RECENT SALES", UITheme.FONT_LG, HEAD, true))
	side.add_child(_hline())
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.add_child(scroll)
	_log_box = VBoxContainer.new()
	_log_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_box.add_theme_constant_override("separation", 12)
	scroll.add_child(_log_box)
	return page


func _refresh_earnings() -> void:
	if _till_label == null:
		return
	var row := Stores.store_row(business)
	var cash := Stores.till(business)
	_till_label.text = GameState.format_money(cash)
	_collect_button.disabled = cash <= 0
	(_stat_values[&"sold"] as Label).text = str(int(row.get("sold", 0)))
	(_stat_values[&"taken"] as Label).text = GameState.format_money(int(row.get("revenue", 0)))
	(_stat_values[&"banked"] as Label).text = GameState.format_money(int(row.get("collected", 0)))
	(_stat_values[&"stock"] as Label).text = str(Stores.total_stock(business))
	var history := Stores.sales_log(business)
	if history.hash() != _log_hash or _log_box.get_child_count() == 0:
		_log_hash = history.hash()
		_fill_sales_log(history)
	# How full each product's shelf is, emptiest first. The rows are built
	# once per shop, then updated and put in order.
	var products := StoreCatalog.products(business)
	var ratios := {}
	for product: Dictionary in products:
		ratios[product["id"]] = Stores.fill_ratio(business, StringName(product["id"]))
	products.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(ratios[a["id"]]) < float(ratios[b["id"]]))
	if _shelf_for != business or _shelf_by.size() != products.size():
		_shelf_for = business
		_shelf_by.clear()
		for child: Node in _shelf_rows.get_children():
			_shelf_rows.remove_child(child)
			child.queue_free()
	for i: int in products.size():
		var product: Dictionary = products[i]
		var key := String(product["id"])
		var line := _update_shelf_row(_shelf_by.get(key) as Control, product)
		_shelf_by[key] = line
		if line.get_index() != i:
			_shelf_rows.move_child(line, i)


## RECENT SALES from the sales log (only when it changed).
func _fill_sales_log(history: Array) -> void:
	for child: Node in _log_box.get_children():
		_log_box.remove_child(child)
		child.queue_free()
	if history.is_empty():
		_log_box.add_child(_label("No sales yet. Keep the shelves stocked.", UITheme.FONT_SM, UITheme.TEXT_MUTED, false, true))
	for sale: Variant in history:
		if typeof(sale) != TYPE_DICTIONARY:
			continue
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 10)
		var what := VBoxContainer.new()
		what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		what.add_theme_constant_override("separation", 2)
		what.add_child(_label("%dx %s" % [int(sale.get("n", 1)), String(sale.get("p", "?"))],
			UITheme.FONT_MD, UITheme.TEXT))
		what.add_child(_label(String(sale.get("at", "")), UITheme.FONT_SM, UITheme.TEXT_MUTED))
		line.add_child(what)
		var paid := _label("+" + GameState.format_money(int(sale.get("cash", 0))), UITheme.FONT_MD, TILL_GREEN, true)
		paid.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(paid)
		_log_box.add_child(line)
	UITheme.apply_tree(_log_box)


## A SHELVES row of [param product] with its numbers now: [param line]
## updated in place, or a new row in its stead (none yet, or the stock went
## red / sold out / came back, which changes its colours).
func _update_shelf_row(line: Control, product: Dictionary) -> Control:
	var id := StringName(product["id"])
	var have := Stores.stock(business, id)
	var ratio := Stores.fill_ratio(business, id)
	if line != null and line.has_meta(&"refs"):
		var refs: Dictionary = line.get_meta(&"refs")
		if (have <= 0) == bool(refs["sold_out"]) and (ratio < LOW_STOCK) == bool(refs["low"]):
			(refs["bar"] as ProgressBar).value = ratio
			(refs["count"] as Label).text = "%d" % have if have > 0 else "SOLD OUT"
			return line
	var at := _shelf_rows.get_child_count()
	if line != null:
		at = line.get_index()
		_shelf_rows.remove_child(line)
		line.queue_free()
	var shelf := HBoxContainer.new()
	shelf.add_theme_constant_override("separation", 12)
	var name_label := _label(String(product["name"]), UITheme.FONT_MD, UITheme.TEXT)
	name_label.custom_minimum_size = Vector2(220, 0)
	shelf.add_child(name_label)
	var bar := _fill_bar(ratio)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shelf.add_child(bar)
	var count := _label("%d" % have if have > 0 else "SOLD OUT", UITheme.FONT_SM,
		UITheme.TEXT_DIM if have > 0 else DXRK_RED, true)
	count.custom_minimum_size = Vector2(80, 0)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	shelf.add_child(count)
	# Room for the scrollbar.
	var pad := Control.new()
	pad.custom_minimum_size = Vector2(12, 0)
	shelf.add_child(pad)
	shelf.set_meta(&"refs", {"bar": bar, "count": count, "sold_out": have <= 0, "low": ratio < LOW_STOCK})
	_shelf_rows.add_child(shelf)
	_shelf_rows.move_child(shelf, at)
	UITheme.apply_tree(shelf)
	shelf_rows_built += 1
	return shelf


# --------------------------------------------------------------------------
# UPGRADES
# --------------------------------------------------------------------------

func _build_upgrades() -> Control:
	var page := VBoxContainer.new()
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 8)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	page.add_child(head)
	var titles := VBoxContainer.new()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.add_theme_constant_override("separation", -2)
	titles.add_child(_label("SHOP PERKS", UITheme.FONT_LG, HEAD, true))
	_upgrade_title = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM)
	titles.add_child(_upgrade_title)
	head.add_child(titles)
	_upgrade_shelves = _label("", UITheme.FONT_MD, UITheme.TEXT, true)
	_upgrade_shelves.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_upgrade_shelves.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_upgrade_shelves)
	# The same draggable skill tree as the planner's UPGRADES: one column per upgrade,
	# one card per level.
	var frame := PanelContainer.new()
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.add_theme_stylebox_override("panel", UITheme.flat(UITheme.BG, UITheme.BORDER, 1, 1, UITheme.RADIUS_WINDOW, false))
	page.add_child(frame)
	_upgrade_tree = ShopPerkTreeView.new()
	_upgrade_tree.name = "ShopPerkTree"
	_upgrade_tree.business = business
	_upgrade_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_upgrade_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_upgrade_tree.perk_pressed.connect(_on_upgrade_pressed)
	frame.add_child(_upgrade_tree)
	# A laundering front has no sale shelves to place.
	var keys := "[DRAG] Pan  [WHEEL] Zoom  [LMB] Buy" if TurfCatalog.is_launder(business) \
		else "[DRAG] Pan  [WHEEL] Zoom  [LMB] Buy  [toggle_build] More shelves"
	page.add_child(InputHints.key_line(keys, UITheme.FONT_SM, UITheme.TEXT_MUTED))
	return page


func _refresh_upgrades() -> void:
	if _upgrade_tree == null:
		return
	_upgrade_tree.business = business
	_upgrade_tree.refresh()
	_upgrade_title.text = "%s  ·  bank %s" % [Turf.shop_name(business),
		GameState.format_money(GameState.bank_balance())]
	if TurfCatalog.is_launder(business):
		_upgrade_shelves.text = "%s a batch   ·   %d min" % [GameState.format_money(Stores.launder_limit(business)),
			roundi(Stores.launder_seconds(business) / 60.0)]
		_upgrade_shelves.add_theme_color_override("font_color", UITheme.TEXT)
		return
	var shelves := Stores.shelf_count(business)
	var boost := roundi((StoreCatalog.shelf_mult(shelves) - 1.0) * 100.0) if shelves > 0 else 0
	_upgrade_shelves.text = "Sale shelves  %d / %d   ·   %s" % [mini(shelves, StoreCatalog.MAX_SHELVES), StoreCatalog.MAX_SHELVES,
		"no sales" if shelves <= 0 else "sales +%d%%" % boost]
	_upgrade_shelves.add_theme_color_override("font_color", UITheme.ERROR if shelves <= 0 else UITheme.TEXT)


func _on_upgrade_pressed(id: StringName) -> void:
	var parts := ShopPerkTreeView.split(id)
	var perk: StringName = parts[0]
	var level: int = parts[1]
	var have := Stores.perk_level(business, perk)
	if level <= have:
		Sfx.play_ui(&"ui_click", -14.0)
		return
	if perk == StoreCatalog.PERK_EMPLOYEE:
		_ask_hire()
		return
	var spec := StoreCatalog.perk(perk)
	if level > have + 1:
		UIManager.toast("Buy %s level %d first." % [String(spec.get("name", "")), have + 1],
			UIManager.ToastKind.WARN, 2.0)
		Sfx.play_ui(&"ui_error", -14.0)
		return
	# The card above it in the column (Hire Employee over Stocking Speed) first.
	var need := StoreCatalog.perk_requires(perk)
	if need != &"" and Stores.perk_level(business, need) < int(StoreCatalog.perk(need).get("levels", 1)):
		UIManager.toast("Buy %s first." % String(StoreCatalog.perk(need).get("name", "")),
			UIManager.ToastKind.WARN, 2.0)
		Sfx.play_ui(&"ui_error", -14.0)
		return
	var cost := StoreCatalog.perk_cost(perk, have)
	var ask := "Buy %s level %d for %s from the family bank?" % [String(spec.get("name", "")),
		level, GameState.format_money(cost)]
	if int(spec.get("levels", 0)) == 1:
		ask = "Buy %s for %s from the family bank?" % [String(spec.get("name", "")), GameState.format_money(cost)]
	_ask_confirm("UPGRADE", ask, "UPGRADE", func() -> void: Stores.request_perk(business, perk))


## Hire Employee, step one: are you sure? Then the name card.
func _ask_hire() -> void:
	_ask_confirm("HIRE EMPLOYEE", "%s\n%s" % [Loc.text("Are you sure you want to hire an employee?"),
		Loc.text("%s from the family bank.") % GameState.format_money(StoreCatalog.EMPLOYEE_COST)],
		"HIRE", _ask_employee_name)


## Hire Employee, step two: a text box for the employee's name; HIRE sends
## it ([method Stores.request_hire]; the host cleans and caps it again).
func _ask_employee_name() -> void:
	if _hire_card.is_empty():
		_hire_card = _build_hire_card()
	var edit := _hire_card["edit"] as LineEdit
	edit.text = ""
	_hire_card["by_hand"] = false
	_hire_card["female"] = false
	_sync_hire_ok()
	_show_confirm_card(_hire_card["dim"])
	edit.grab_focus.call_deferred()


func _build_hire_card() -> Dictionary:
	var modal := _modal_card("HireName", 460.0, _close_hire_card)
	var box := modal["box"] as VBoxContainer
	box.add_child(_label("NAME YOUR EMPLOYEE", UITheme.FONT_LG, UITheme.TEXT, true))
	box.add_child(_label("What's your employee's name?", UITheme.FONT_MD, UITheme.TEXT_DIM, false, true))
	var edit := _line_edit("Employee name")
	edit.name = "EmployeeName"
	edit.max_length = StoreCatalog.EMPLOYEE_NAME_MAX
	edit.custom_minimum_size = Vector2(0, 46)
	edit.text_changed.connect(func(_t: String) -> void: _sync_hire_ok())
	edit.text_submitted.connect(func(_t: String) -> void: _confirm_hire())
	box.add_child(edit)
	# Man / Woman: picks the body. Guessed from the name as it is typed
	# ([method StoreCatalog.guess_female]) until the player picks one.
	var sexes: Dictionary = {}
	var sex_row := _tab_row([[&"man", "MAN"], [&"woman", "WOMAN"]], _pick_hire_sex, sexes, "Sex_")
	sex_row.name = "EmployeeSex"
	box.add_child(sex_row)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var cancel := _button("CANCEL", UITheme.FONT_SM)
	cancel.custom_minimum_size = Vector2(130, 40)
	cancel.pressed.connect(_close_hire_card)
	row.add_child(cancel)
	var ok := _button("HIRE", UITheme.FONT_SM, true)
	ok.name = "Ok"
	ok.custom_minimum_size = Vector2(130, 40)
	ok.pressed.connect(_confirm_hire)
	row.add_child(ok)
	UITheme.apply_tree(modal["dim"])
	return {"dim": modal["dim"], "edit": edit, "ok": ok, "sexes": sexes, "female": false, "by_hand": false}


## MAN / WOMAN pressed: the player's pick stands, whatever is typed after.
func _pick_hire_sex(sex: StringName) -> void:
	if _hire_card.is_empty():
		return
	_hire_card["female"] = sex == &"woman"
	_hire_card["by_hand"] = true
	_sync_hire_ok()


## The woman picked on the open name card (guessed until the player picks).
func hire_card_female() -> bool:
	return not _hire_card.is_empty() and bool(_hire_card.get("female", false))


func _sync_hire_ok() -> void:
	if _hire_card.is_empty():
		return
	var name := StoreCatalog.clean_employee_name((_hire_card["edit"] as LineEdit).text)
	(_hire_card["ok"] as Button).disabled = name.is_empty()
	if not bool(_hire_card.get("by_hand", false)):
		_hire_card["female"] = StoreCatalog.guess_female(name)
	_light_tabs(_hire_card["sexes"], &"woman" if hire_card_female() else &"man")


func _confirm_hire() -> void:
	if not hire_card_open():
		return
	var name := StoreCatalog.clean_employee_name((_hire_card["edit"] as LineEdit).text)
	if name.is_empty():
		Sfx.play_ui(&"ui_error", -14.0)
		return
	var sex := Stores.EMPLOYEE_WOMAN if hire_card_female() else Stores.EMPLOYEE_MAN
	_close_hire_card()
	Stores.request_hire(business, name, sex)


func _close_hire_card() -> void:
	if _hire_card.is_empty():
		return
	(_hire_card["edit"] as LineEdit).release_focus()
	(_hire_card["dim"] as Control).visible = false


func hire_card_open() -> bool:
	return not _hire_card.is_empty() and (_hire_card["dim"] as Control).visible


func _on_before_close() -> void:
	_close_hire_card()
	super._on_before_close()


func _input(event: InputEvent) -> void:
	# Esc on the name card shuts it (and only it); typed keys stay in the box.
	if is_open and hire_card_open():
		var key := event as InputEventKey
		if key != null and key.pressed and not key.echo and key.physical_keycode == KEY_ESCAPE:
			_close_hire_card()
			get_viewport().set_input_as_handled()
		return
	super._input(event)


# --------------------------------------------------------------------------
# LAUNDER
# --------------------------------------------------------------------------

## The shop's picture behind a big panel: the amount in big type over a
## slider (pocket cash up to the batch limit) and LAUNDER; a running batch
## shows its countdown under it with the slider shut. The side panel holds
## the batch terms.
func _build_launder() -> Control:
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrops.append(_page_backdrop(page))

	var main := _main_panel(page)
	main.add_theme_constant_override("separation", 14)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	main.add_child(head)
	var title := _label("LAUNDER", UITheme.FONT_LG, HEAD, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	_launder_title = _label("", UITheme.FONT_SM, UITheme.TEXT_MUTED)
	_launder_title.size_flags_vertical = Control.SIZE_SHRINK_END
	head.add_child(_launder_title)
	main.add_child(_hline())
	main.add_child(_label("INTO THE WASH", UITheme.FONT_MD, UITheme.TEXT_MUTED, true))
	_launder_amount = _label("", 72, TILL_GREEN, true)
	_launder_amount.name = "LaunderAmount"
	main.add_child(_launder_amount)
	_launder_slider = HSlider.new()
	_launder_slider.name = "LaunderSlider"
	_launder_slider.min_value = 0.0
	_launder_slider.step = 1.0
	_launder_slider.custom_minimum_size = Vector2(0, 36)
	_launder_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_launder_slider.value_changed.connect(func(_v: float) -> void: _show_launder_amount())
	main.add_child(_launder_slider)
	var ends := HBoxContainer.new()
	main.add_child(ends)
	var low := _label(GameState.format_money(0), UITheme.FONT_SM, UITheme.TEXT_DIM)
	low.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ends.add_child(low)
	_launder_max = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM)
	ends.add_child(_launder_max)
	_launder_note = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
	_launder_note.name = "LaunderNote"
	main.add_child(_launder_note)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	main.add_child(buttons)
	_launder_all = _button("ALL", UITheme.FONT_SM)
	_launder_all.custom_minimum_size = Vector2(110, 52)
	_launder_all.pressed.connect(func() -> void:
		_launder_slider.value = _launder_slider.max_value
		Sfx.play_ui(&"ui_click", -12.0))
	buttons.add_child(_launder_all)
	_launder_button = _button("LAUNDER", UITheme.FONT_MD, true, TILL_GREEN)
	_launder_button.name = "LaunderButton"
	_launder_button.custom_minimum_size = Vector2(0, 52)
	_launder_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_launder_button.pressed.connect(_on_launder)
	buttons.add_child(_launder_button)
	# A batch in the wash: the countdown under the shut slider.
	_launder_clock_box = VBoxContainer.new()
	_launder_clock_box.name = "LaunderRunning"
	_launder_clock_box.add_theme_constant_override("separation", 4)
	main.add_child(_launder_clock_box)
	_launder_clock_box.add_child(_hline())
	_launder_clock_box.add_child(_label("IN THE WASH", UITheme.FONT_MD, UITheme.TEXT_MUTED, true))
	_launder_clock = _label("", 56, UITheme.TEXT, true)
	_launder_clock.name = "LaunderClock"
	_launder_clock_box.add_child(_launder_clock)
	_launder_clock_note = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
	_launder_clock_box.add_child(_launder_clock_note)

	var side := _side_panel(page)
	side.add_child(_label("THE WASH", UITheme.FONT_LG, HEAD, true))
	side.add_child(_hline())
	for stat: Array in [[&"limit", "PER BATCH"], [&"cycle", "CYCLE"], [&"pocket", "ON YOU"],
			[&"total", "LAUNDERED HERE"]]:
		var tile := PanelContainer.new()
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tile.add_theme_stylebox_override("panel", _list_card_style(false))
		var pair := _stat_pair(String(stat[1]), "", UITheme.TEXT)
		var value := pair.get_child(1) as Label
		value.add_theme_font_size_override("font_size", UITheme.FONT_XL)
		_launder_stats[stat[0]] = value
		tile.add_child(pair)
		side.add_child(tile)
	var fill := Control.new()
	fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(fill)
	side.add_child(_label("Clean money lands in the family bank when the cycle ends. One batch at a time.",
		UITheme.FONT_SM, UITheme.TEXT_DIM, false, true))
	return page


func _refresh_launder() -> void:
	if _launder_slider == null:
		return
	var limit := Stores.launder_limit(business)
	var minutes := roundi(Stores.launder_seconds(business) / 60.0)
	var cash := GameState.cash_count()
	var batch := Stores.launder_batch(business)
	var running := not batch.is_empty()
	_launder_title.text = "%s  ·  %s a batch  ·  %d min" % [Turf.shop_name(business),
		GameState.format_money(limit), minutes]
	if running:
		var amount := int(batch.get("amount", 0))
		_launder_slider.max_value = maxi(amount, 1)
		_launder_slider.set_value_no_signal(amount)
	else:
		_launder_slider.max_value = Stores.launder_cap(business)
		if _launder_slider.value > _launder_slider.max_value:
			_launder_slider.set_value_no_signal(_launder_slider.max_value)
	_launder_slider.editable = not running and _launder_slider.max_value > 0.0
	_launder_max.text = GameState.format_money(int(_launder_slider.max_value))
	_launder_clock_box.visible = running
	_launder_all.disabled = running
	if running:
		var secs := int(ceilf(Stores.launder_left(business)))
		_launder_clock.text = "%d:%02d" % [secs / 60, secs % 60]
		_launder_clock_note.text = "%s comes out clean and goes into the family bank." \
			% GameState.format_money(int(batch.get("amount", 0)))
		_launder_note.text = "The machines are full. Wait for this batch to finish."
	elif cash <= 0:
		_launder_note.text = "No cash on you."
	elif cash < limit:
		_launder_note.text = "You carry %s. This place takes up to %s a batch." % [GameState.format_money(cash),
			GameState.format_money(limit)]
	else:
		_launder_note.text = "This place takes up to %s a batch." % GameState.format_money(limit)
	(_launder_stats[&"limit"] as Label).text = GameState.format_money(limit)
	(_launder_stats[&"cycle"] as Label).text = "%d min" % minutes
	(_launder_stats[&"pocket"] as Label).text = GameState.format_money(cash)
	(_launder_stats[&"total"] as Label).text = GameState.format_money(int(Stores.store_row(business).get("laundered", 0)))
	_show_launder_amount()


func _show_launder_amount() -> void:
	if _launder_slider == null:
		return
	var amount := int(_launder_slider.value)
	_launder_amount.text = GameState.format_money(amount)
	_launder_button.disabled = amount <= 0 or Stores.is_laundering(business)


## The slider's amount, or 0.
func launder_pick() -> int:
	return int(_launder_slider.value) if _launder_slider != null else 0


func _on_launder() -> void:
	var amount := launder_pick()
	if amount <= 0 or Stores.is_laundering(business):
		return
	var minutes := roundi(Stores.launder_seconds(business) / 60.0)
	_ask_confirm("LAUNDER",
		"Put %s from your pocket in the wash? It lands in the family bank in %d min." \
			% [GameState.format_money(amount), minutes],
		"LAUNDER", func() -> void:
			Stores.request_launder(business, amount))
