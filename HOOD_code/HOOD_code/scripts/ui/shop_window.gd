extends JuicyWindow

## Vendor counter: pick amounts, fill a basket, pay once.

const FurnitureShop := preload("res://scripts/props/furniture_catalog.gd")
const ClothingShop := preload("res://scripts/props/clothing_catalog.gd")
const GasSlider := preload("res://scripts/ui/gas_fill_slider.gd")
const BuildView := preload("res://scripts/ui/zakaria_build_view.gd")
const UNLIMITED_MAX := 99
## The tag on a card the shop has not unlocked yet ("[LOCKED]"); the word
## translates on its own ([method HoodTranslation._tagged]).
# TRANSLATORS: tag in brackets on a shop card you can't buy yet: "[LOCKED]".
const LOCKED_TAG := "LOCKED"  # MSGCTXT: bracket tag
## Black market shelf tabs: [HubTile] glyph tiles, the name in the tooltip.
## [method blackmarket_tab] sorts the stock; a tab with nothing in it is left out.
const BLACKMARKET_TABS: Array[Dictionary] = [
	{"id": &"guns", "label": "Guns", "glyph": &"pistol"},
	{"id": &"armor", "label": "Armor", "glyph": &"vest"},
	{"id": &"tools", "label": "Tools", "glyph": &"wrench"},
]
## Glyph tab tile size (a [StoreBuildPanel.TabTile]).
const GLYPH_TAB := Vector2(64, 40)
## A locked row's button ([method Npc.shop_locked]); the [LOCKED] tag sits above it.
const LOCKED_HINT := "UNLOCK IN UPGRADES"
## The furniture vendor's SELL tab ([member _mode_bar]): the shelf lists the
## furniture in the bag at [method Npc.player_sell_price], the basket sells it
## ([method Npc.request_sell_furniture]). LB / RB and the arrows reach it after
## the last aisle.
const SELL_TAB := &"sell"

@onready var title_label: Label = %Title
@onready var money_label: Label = %MoneyLabel
@onready var close_button: Button = %CloseButton
@onready var stock_list: GridContainer = %StockList
@onready var hint_label: Label = %HintLabel
@onready var basket_list: VBoxContainer = %BasketList
@onready var basket_empty: Label = %BasketEmpty
@onready var basket_total: Label = %BasketTotal
@onready var clear_button: Button = %ClearBasketButton
@onready var checkout_button: Button = %CheckoutButton

var _vendor: Npc
var _basket: Dictionary = {}
var _qty_edits: Dictionary = {}
var _qty_values: Dictionary = {}
var _tabs_owner: StringName = &""
var _fuel_panel: VBoxContainer
var _fuel_hint: Label
var _fuel_slider
var _fuel_price: Label
var _fuel_pay: Button
var _fuel_car_id: int = 0
## Under the basket total: the card glyph and the cash / card split, or
## "Cash only" ([PayLine], [CardSellers]).
var _pay_line: PayLine

var _tabs: HFlowContainer
var _tab_buttons: Dictionary = {}
var _zakaria_tabs: TabContainer
var _shop_page: MarginContainer
var _build_page: MarginContainer
var _gas_tabs: TabContainer
var _gas_store_page: MarginContainer
var _gas_fill_page: MarginContainer
var _fuel_home: Node
var _body_home: Node
var _syncing_tab := false
var _build_view: Control
var _shop_body: HBoxContainer
var _shop_panel: Control
var _panel_offsets := Vector4(-420, -290, 420, 280)
var _shop_tab: StringName = &"all"
var _requested_tab: StringName = &""
var _stock_min_w := 0.0
## SHOP / SELL over the furniture vendor's aisles.
var _mode_bar: TabBar
## The other mode's basket and amounts, kept while the SELL tab is open
## (or the shop's while it is not).
var _stash_basket: Dictionary = {}
var _stash_qty: Dictionary = {}


func _on_ready_configured() -> void:
	close_button.pressed.connect(close)
	clear_button.pressed.connect(_on_clear_basket)
	checkout_button.pressed.connect(_on_checkout)
	_shop_body = get_node_or_null(^"Panel/Margin/VBox/Body") as HBoxContainer
	_shop_panel = get_node_or_null(panel_path) as Control
	if _shop_panel != null:
		_panel_offsets = Vector4(_shop_panel.offset_left, _shop_panel.offset_top,
			_shop_panel.offset_right, _shop_panel.offset_bottom)
	hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if not GameState.money_changed.is_connected(_on_money_changed):
		GameState.money_changed.connect(_on_money_changed)
	if not GameState.bank_changed.is_connected(_on_bank_changed):
		GameState.bank_changed.connect(_on_bank_changed)
	_pay_line = PayLine.new()
	_pay_line.name = "PayLine"
	basket_total.get_parent().add_child(_pay_line)
	basket_total.get_parent().move_child(_pay_line, basket_total.get_index() + 1)
	if Heists != null and not Heists.heists_changed.is_connected(_on_heists_changed):
		Heists.heists_changed.connect(_on_heists_changed)
	_ensure_fuel_panel()


func bind_vendor(node: Node, tab: StringName = &"") -> void:
	var n := node
	while n != null and not (n is Npc):
		n = n.get_parent()
	_vendor = n as Npc
	_requested_tab = tab


func _on_before_open() -> void:
	_basket.clear()
	_qty_values.clear()
	_stash_basket.clear()
	_stash_qty.clear()
	if _is_furniture() and _requested_tab == SELL_TAB:
		_shop_tab = SELL_TAB
	elif _is_zakaria():
		_shop_tab = &"build" if _requested_tab == &"build" else &"shop"
	elif _is_gas():
		_shop_tab = &"gas" if _requested_tab == &"gas" else &"shop"
	else:
		_shop_tab = &"all"
		var defs := _tab_defs() if _has_tabs() else ([] as Array[Dictionary])
		if not defs.is_empty() and StringName(defs[0]["id"]) != &"all":
			_shop_tab = StringName(defs[0]["id"])
	_requested_tab = &""
	_stock_min_w = 0.0
	_bind_inventory()
	_rebuild()


func _on_before_close() -> void:
	_basket.clear()
	_qty_values.clear()
	_stash_basket.clear()
	_stash_qty.clear()
	if _build_view != null and _build_view.has_method("set_active"):
		_build_view.call("set_active", false)
	UIManager.hide_item_tip()


func _bind_inventory() -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	if not player.inventory.changed.is_connected(_rebuild):
		player.inventory.changed.connect(_rebuild)


func _on_money_changed(_amount: int) -> void:
	if is_open:
		_refresh_money()
		_refresh_basket()


func _on_bank_changed() -> void:
	_on_money_changed(GameState.money)


## A perk bought (or a save loaded) while the dealer's window is open: the
## shelf re-reads its locks, and rows that just opened get a punch.
func _on_heists_changed() -> void:
	if not is_open or _vendor == null or not is_instance_valid(_vendor) \
			or not Npc.PERK_GATED_VENDORS.has(_vendor.archetype):
		return
	var was_locked: Dictionary = {}
	var flipped := false
	for card: Node in stock_list.get_children():
		if card.is_queued_for_deletion():
			continue
		var id := StringName(card.get_meta(&"item", &""))
		var locked := bool(card.get_meta(&"locked", false))
		if locked:
			was_locked[id] = true
		flipped = flipped or locked != _vendor.shop_locked(id)
	if not flipped:
		return
	_rebuild()
	for card: Node in stock_list.get_children():
		if card.is_queued_for_deletion() or bool(card.get_meta(&"locked", false)):
			continue
		if was_locked.has(StringName(card.get_meta(&"item", &""))):
			Juicy.punch(card as Control, 1.06, 0.3)


func _rebuild() -> void:
	if not is_open:
		return
	if _vendor == null or not is_instance_valid(_vendor):
		return
	_capture_qty()
	title_label.text = _vendor.display_name.to_upper()
	_refresh_money()
	_refresh_fuel_panel()
	_refresh_tabs()
	_apply_panel_size()
	_apply_zakaria_page()
	_apply_gas_page()
	if _is_build_tab() or _is_gas_tab():
		return
	for child: Node in stock_list.get_children():
		stock_list.remove_child(child)
		child.queue_free()
	_qty_edits.clear()
	var stock := _vendor.shop_catalog()
	if _is_sell_tab():
		stock = _sell_stock()
	elif _vendor.archetype == &"furniture_vendor":
		stock = FurnitureShop.narrow(stock, _shop_tab)
	elif _vendor.archetype == &"clothing_vendor":
		stock = ClothingShop.narrow(stock, _shop_tab)
	elif _is_black_market():
		stock = blackmarket_narrow(stock, _shop_tab)
	if stock.is_empty() and _is_sell_tab():
		hint_label.text = "No furniture in your bag."
		hint_label.visible = true
	elif stock.is_empty():
		hint_label.text = "Nothing in this aisle." if _has_tabs() \
			else "Nothing on the shelf right now."
		hint_label.visible = true
	elif _is_zakaria():
		hint_label.text = "Racks for sale. Printers are on the Build tab."
		hint_label.visible = true
	elif _is_gas():
		hint_label.text = "Snacks and drinks. Fill the tank on the Gas tab."
		hint_label.visible = true
	else:
		hint_label.visible = false
	stock_list.columns = 4
	for id: StringName in stock:
		var card := _item_card(id)
		if card != null:
			stock_list.add_child(card)
	_hold_stock_width()
	_refresh_basket()


## Tabbed shelves keep the widest tab's width while open, so the window
## does not jump when a tab has fewer cards.
func _hold_stock_width() -> void:
	var scroll := stock_list.get_parent() as Control
	if scroll == null:
		return
	_stock_min_w = maxf(_stock_min_w, stock_list.get_combined_minimum_size().x) if _has_tabs() else 0.0
	scroll.custom_minimum_size.x = _stock_min_w


## Vendors whose shelf is split into filter tabs.
func _has_tabs() -> bool:
	return _vendor != null and (_vendor.archetype == &"furniture_vendor"
		or _vendor.archetype == &"clothing_vendor" or _vendor.archetype == &"blackmarket_vendor")


func _is_furniture() -> bool:
	return _vendor != null and is_instance_valid(_vendor) \
		and _vendor.archetype == Npc.FURNITURE_VENDOR


func _is_sell_tab() -> bool:
	return _is_furniture() and _shop_tab == SELL_TAB


## SELL tab cards: the furniture in the bag ([method Npc.furniture_sellable]),
## in shelf order.
func _sell_stock() -> Array[StringName]:
	var out: Array[StringName] = []
	var have := _sellable()
	for id: StringName in FurnitureShop.all_ids():
		if int(have.get(id, 0)) > 0:
			out.append(id)
	return out


func _sellable() -> Dictionary:
	var player := UIManager.local_player as Player
	return Npc.furniture_sellable(player.inventory if player != null else null)


func _is_black_market() -> bool:
	return _vendor != null and is_instance_valid(_vendor) \
		and _vendor.archetype == &"blackmarket_vendor"


func _tab_defs() -> Array[Dictionary]:
	if _vendor != null and _vendor.archetype == &"clothing_vendor":
		return ClothingShop.TABS
	if _is_black_market():
		return blackmarket_tabs(_vendor.shop_catalog())
	return FurnitureShop.TABS


## The black market tab [param item] sits on: guns, other weapons and their
## rounds; anything worn; everything else (lockpicks) is Tools.
static func blackmarket_tab(item: ItemData) -> StringName:
	if item == null:
		return &"tools"
	if item.is_weapon() or _is_round(item.id):
		return &"guns"
	if item.is_armor() or item.category == ItemData.Category.ARMOR:
		return &"armor"
	return &"tools"


## [constant BLACKMARKET_TABS] that hold at least one of [param stock].
static func blackmarket_tabs(stock: Array[StringName]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for tab: Dictionary in BLACKMARKET_TABS:
		if not blackmarket_narrow(stock, StringName(tab["id"])).is_empty():
			out.append(tab)
	return out


static func blackmarket_narrow(stock: Array[StringName], tab: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in stock:
		if blackmarket_tab(ItemDB.get_item(id)) == tab:
			out.append(id)
	return out


static func _is_round(item_id: StringName) -> bool:
	for entry: Variant in ItemDB.items.values():
		var gun := entry as ItemData
		if gun != null and gun.ammo_item_id == item_id:
			return true
	return false


func _refresh_tabs() -> void:
	_ensure_tabs()
	_refresh_mode_bar()
	var show := _has_tabs()
	_tabs.visible = show and not _is_sell_tab()
	if not show:
		return
	# Each vendor has its own tab set; rebuild the buttons when it changes.
	var defs := _tab_defs()
	var tab_key := "%s:%s" % [_vendor.archetype, defs.map(func(t: Dictionary) -> String: return String(t["id"]))]
	if _tabs_owner != StringName(tab_key):
		for button: Node in _tab_buttons.values():
			_tabs.remove_child(button)
			button.queue_free()
		_tab_buttons.clear()
		_tabs_owner = StringName(tab_key)
	if _tab_buttons.is_empty():
		for tab: Dictionary in defs:
			var id := StringName(tab["id"])
			var button: Button
			if tab.has("glyph"):
				# Icon tile, like the build card's SHOP categories.
				var tile := StoreBuildPanel.TabTile.new()
				tile.glyph = StringName(tab["glyph"])
				tile.custom_minimum_size = GLYPH_TAB
				tile.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
				tile.tooltip_text = String(tab["label"])
				Juicy.attach(tile)
				button = tile
			else:
				button = Button.new()
				button.text = String(tab["label"])
				button.focus_mode = Control.FOCUS_NONE
				button.custom_minimum_size = Vector2(0, 26)
				button.add_theme_font_size_override("font_size", 12)
			button.name = "Tab_%s" % id
			button.pressed.connect(_on_tab.bind(id))
			_tabs.add_child(button)
			_tab_buttons[id] = button
		UITheme.apply_tree(_tabs)
	for id: StringName in _tab_buttons:
		var button := _tab_buttons[id] as Button
		if button == null:
			continue
		var on := id == _shop_tab
		if button is StoreBuildPanel.TabTile:
			(button as StoreBuildPanel.TabTile).set_active(on)
			continue
		var fill := UITheme.ACCENT_DIM if on else UITheme.PANEL_LIGHT
		var border := UITheme.ACCENT if on else UITheme.BORDER
		button.add_theme_stylebox_override("normal", UITheme.flat(fill, border, 1, 8, UITheme.RADIUS))
		button.add_theme_stylebox_override("hover", UITheme.flat(UITheme.PANEL_HOVER, UITheme.ACCENT, 1, 8, UITheme.RADIUS))
		button.add_theme_stylebox_override("pressed", UITheme.flat(UITheme.ACCENT_DIM, UITheme.ACCENT, 1, 8, UITheme.RADIUS))
		button.add_theme_color_override("font_color", UITheme.ACCENT if on else UITheme.TEXT)


func _ensure_tabs() -> void:
	if _tabs != null:
		return
	var host := hint_label.get_parent() as VBoxContainer
	_tabs = HFlowContainer.new()
	_tabs.name = "CategoryTabs"
	_tabs.visible = false
	_tabs.add_theme_constant_override("h_separation", 4)
	_tabs.add_theme_constant_override("v_separation", 4)
	host.add_child(_tabs)
	host.move_child(_tabs, hint_label.get_index() + 1)


func _on_tab(id: StringName) -> void:
	if _shop_tab == id:
		return
	var was_sell := _is_sell_tab()
	_shop_tab = id
	if was_sell != _is_sell_tab():
		_swap_baskets()
	Sfx.play_ui(&"ui_click", -14.0)
	_rebuild()


## SHOP and SELL keep their own basket and amounts.
func _swap_baskets() -> void:
	_capture_qty()
	var basket := _basket
	_basket = _stash_basket
	_stash_basket = basket
	var qty := _qty_values
	_qty_values = _stash_qty
	_stash_qty = qty
	# The old mode's amount boxes are on their way out: the rebuild must not
	# read them into this mode's amounts.
	_qty_edits.clear()


## The furniture vendor's SHOP / SELL bar, over the aisle tiles.
func _refresh_mode_bar() -> void:
	var show := _is_furniture()
	if _mode_bar == null:
		if not show:
			return
		_mode_bar = TabBar.new()
		_mode_bar.name = "ModeTabs"
		_mode_bar.focus_mode = Control.FOCUS_NONE
		_mode_bar.add_tab("SHOP")
		_mode_bar.add_tab("SELL")
		_tabs.get_parent().add_child(_mode_bar)
		_tabs.get_parent().move_child(_mode_bar, _tabs.get_index())
		_mode_bar.tab_changed.connect(_on_mode_tab)
		UITheme.apply_tree(_mode_bar)
	_mode_bar.visible = show
	if not show:
		return
	var index := 1 if _is_sell_tab() else 0
	if _mode_bar.current_tab != index:
		_syncing_tab = true
		_mode_bar.current_tab = index
		_syncing_tab = false


func _on_mode_tab(index: int) -> void:
	if _syncing_tab or not _is_furniture():
		return
	if index == 1:
		_on_tab(SELL_TAB)
	elif _is_sell_tab():
		_on_tab(StringName(_tab_defs()[0]["id"]))


## Left / right (arrows, d-pad) or the shoulder buttons step through the
## shelf tabs. A focused amount box keeps its arrows.
func _unhandled_input(event: InputEvent) -> void:
	if not is_open or not _has_tabs() or _tab_buttons.is_empty() or event.is_echo():
		return
	var step := 0
	var pad := event as InputEventJoypadButton
	if pad != null and pad.pressed:
		if pad.button_index == JOY_BUTTON_LEFT_SHOULDER:
			step = -1
		elif pad.button_index == JOY_BUTTON_RIGHT_SHOULDER:
			step = 1
	if step == 0 and event.is_action_pressed(&"ui_left"):
		step = -1
	elif step == 0 and event.is_action_pressed(&"ui_right"):
		step = 1
	if step == 0:
		return
	step_tab(step)
	get_viewport().set_input_as_handled()


## Picks the shelf tab [param step] places along (wraps).
## LB / RB on a controller ([PadNav]): the shelf tabs.
func pad_tab(dir: int) -> bool:
	if not _has_tabs() or _tab_buttons.is_empty():
		return false
	step_tab(dir)
	return true


func step_tab(step: int) -> void:
	var ids: Array = _tab_buttons.keys()
	if ids.is_empty():
		return
	if _is_furniture():
		ids.append(SELL_TAB)
	var at := maxi(ids.find(_shop_tab), 0)
	var next := StringName(ids[posmod(at + step, ids.size())])
	_on_tab(next)
	var button := _tab_buttons.get(next) as Control
	if next == SELL_TAB:
		button = _mode_bar
	if button != null:
		Juicy.press(button)


## The open shelf tab id (tests).
func current_tab() -> StringName:
	return _shop_tab


func _is_zakaria() -> bool:
	return _vendor != null and is_instance_valid(_vendor) \
		and _vendor.archetype == &"gaimania_zakaria"


func _is_gas() -> bool:
	return _vendor != null and is_instance_valid(_vendor) \
		and _vendor.archetype == &"gas_vendor"


func _is_build_tab() -> bool:
	return _is_zakaria() and _shop_tab == &"build"


func _is_gas_tab() -> bool:
	return _is_gas() and _shop_tab == &"gas"


func _ensure_zakaria_tabs() -> void:
	if _zakaria_tabs != null:
		return
	var host := hint_label.get_parent() as VBoxContainer
	if host == null or _shop_body == null:
		return
	if _body_home == null:
		_body_home = _shop_body.get_parent()
	_zakaria_tabs = TabContainer.new()
	_zakaria_tabs.name = "ZakariaTabs"
	_zakaria_tabs.visible = false
	_zakaria_tabs.clip_contents = true
	_zakaria_tabs.tabs_visible = true
	_zakaria_tabs.use_hidden_tabs_for_min_size = true
	_zakaria_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_zakaria_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_zakaria_tabs.add_theme_stylebox_override("panel", UITheme.empty(8))
	host.add_child(_zakaria_tabs)
	host.move_child(_zakaria_tabs, hint_label.get_index() + 1)
	_syncing_tab = true
	_shop_page = _zakaria_page("SHOP")
	_build_page = _zakaria_page("BUILD")
	_zakaria_tabs.add_child(_shop_page)
	_zakaria_tabs.add_child(_build_page)
	_zakaria_tabs.tab_changed.connect(_on_zakaria_tab)
	_syncing_tab = false
	UITheme.apply_tree(_zakaria_tabs)


func _zakaria_page(title: String) -> MarginContainer:
	var page := MarginContainer.new()
	page.name = title
	page.clip_contents = true
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return page


func _on_zakaria_tab(index: int) -> void:
	if _syncing_tab or not _is_zakaria():
		return
	var next := &"build" if index == 1 else &"shop"
	if _shop_tab == next:
		return
	_shop_tab = next
	_rebuild()


func _ensure_build_view() -> void:
	if _build_view != null:
		return
	_ensure_zakaria_tabs()
	if _build_page == null:
		return
	_build_view = BuildView.new()
	_build_page.add_child(_build_view)


## Moves [param node] under the container [param parent]. Its position is the
## container's to set: writing it here (as this once did on every rebuild) put
## the shelf at the top of the window, over the tabs, until something re-sorted
## the column, so a tab switch at the black market after a gas station or
## Zakaria visit drew the cards over the tab strip.
func _move_control(node: Control, parent: Node) -> void:
	if node == null or parent == null:
		return
	if node.get_parent() != parent:
		node.reparent(parent, false)
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	node.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_resort(parent)


func _restore_shop_body() -> void:
	if _shop_body == null or _body_home == null:
		return
	if _shop_body.get_parent() != _body_home:
		_shop_body.reparent(_body_home, false)
	_shop_body.size_flags_horizontal = Control.SIZE_FILL
	_shop_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_shop_body.visible = true
	_resort(_body_home)


## Lays [param parent]'s children out again on the next pass.
func _resort(parent: Node) -> void:
	var box := parent as Container
	if box != null:
		box.queue_sort()


func _apply_zakaria_page() -> void:
	var zakaria := _is_zakaria()
	if zakaria:
		_ensure_zakaria_tabs()
		_ensure_build_view()
	if _zakaria_tabs == null:
		return
	_zakaria_tabs.visible = zakaria
	if not zakaria:
		_restore_shop_body()
		if _build_view != null and _build_view.has_method("set_active"):
			_build_view.call("set_active", false)
		return
	_move_control(_shop_body, _shop_page)
	_move_control(_build_view, _build_page)
	_shop_body.visible = true
	var index := 1 if _is_build_tab() else 0
	_syncing_tab = true
	_zakaria_tabs.current_tab = index
	_syncing_tab = false
	if _is_build_tab():
		hint_label.text = "Click parts in your bag to fill a printer."
		hint_label.visible = true
		if _build_view.has_method("set_active"):
			_build_view.call("set_active", true)
	elif _build_view.has_method("set_active"):
		_build_view.call("set_active", false)


func _ensure_gas_tabs() -> void:
	if _gas_tabs != null:
		return
	var host := hint_label.get_parent() as VBoxContainer
	if host == null or _shop_body == null:
		return
	if _body_home == null:
		_body_home = _shop_body.get_parent()
	_gas_tabs = TabContainer.new()
	_gas_tabs.name = "GasTabs"
	_gas_tabs.visible = false
	_gas_tabs.clip_contents = true
	_gas_tabs.tabs_visible = true
	_gas_tabs.use_hidden_tabs_for_min_size = true
	_gas_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gas_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_gas_tabs.add_theme_stylebox_override("panel", UITheme.empty(8))
	host.add_child(_gas_tabs)
	host.move_child(_gas_tabs, hint_label.get_index() + 1)
	_syncing_tab = true
	_gas_store_page = _zakaria_page("STORE")
	_gas_fill_page = _zakaria_page("GAS")
	_gas_tabs.add_child(_gas_store_page)
	_gas_tabs.add_child(_gas_fill_page)
	_gas_tabs.tab_changed.connect(_on_gas_tab)
	_syncing_tab = false
	UITheme.apply_tree(_gas_tabs)


func _on_gas_tab(index: int) -> void:
	if _syncing_tab or not _is_gas():
		return
	var next := &"gas" if index == 1 else &"shop"
	if _shop_tab == next:
		return
	_shop_tab = next
	_rebuild()


func _apply_gas_page() -> void:
	var gas := _is_gas()
	if gas:
		_ensure_gas_tabs()
		_ensure_fuel_panel()
	if _gas_tabs == null:
		return
	_gas_tabs.visible = gas
	if not gas:
		if _fuel_panel != null and _fuel_home != null and _fuel_panel.get_parent() != _fuel_home:
			_fuel_panel.reparent(_fuel_home, false)
			_fuel_panel.visible = false
		# The shelf went into the hidden STORE page at a gas station: bring it
		# back, or the next vendor's window opens with no items.
		if not _is_zakaria():
			_restore_shop_body()
		return
	_move_control(_shop_body, _gas_store_page)
	_move_control(_fuel_panel, _gas_fill_page)
	_shop_body.visible = true
	_fuel_panel.visible = true
	var index := 1 if _is_gas_tab() else 0
	_syncing_tab = true
	_gas_tabs.current_tab = index
	_syncing_tab = false
	if _is_gas_tab():
		hint_label.text = "Park in the pump bay, then drag the needle and pay."
		hint_label.visible = true
	_refresh_fuel_panel()


func _apply_panel_size() -> void:
	if _shop_panel == null:
		return
	_shop_panel.offset_left = _panel_offsets.x
	_shop_panel.offset_top = _panel_offsets.y
	_shop_panel.offset_right = _panel_offsets.z
	_shop_panel.offset_bottom = _panel_offsets.w
	_shop_panel.clip_contents = true


func _refresh_money() -> void:
	money_label.text = GameState.format_money(GameState.money)
	if is_open:
		_refresh_fuel_price()


func _ensure_fuel_panel() -> void:
	if _fuel_panel != null:
		return
	var host := hint_label.get_parent() as VBoxContainer
	if host == null:
		return
	_fuel_panel = VBoxContainer.new()
	_fuel_panel.name = "FuelPanel"
	_fuel_panel.add_theme_constant_override("separation", 4)
	_fuel_panel.visible = false
	host.add_child(_fuel_panel)
	host.move_child(_fuel_panel, hint_label.get_index() + 1)
	_fuel_home = host

	var title := Label.new()
	title.text = "GAS"
	title.add_theme_font_override("font", UITheme.font_title())
	title.add_theme_color_override("font_color", UITheme.ACCENT)
	_fuel_panel.add_child(title)

	_fuel_hint = Label.new()
	_fuel_hint.name = "FuelHint"
	_fuel_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_fuel_hint.add_theme_font_size_override("font_size", 12)
	_fuel_hint.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	_fuel_panel.add_child(_fuel_hint)

	_fuel_slider = GasSlider.new()
	_fuel_slider.name = "FuelSlider"
	_fuel_slider.value_changed.connect(_on_fuel_slider)
	_fuel_panel.add_child(_fuel_slider)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_fuel_panel.add_child(row)
	_fuel_price = Label.new()
	_fuel_price.name = "FuelPrice"
	_fuel_price.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fuel_price.add_theme_color_override("font_color", UITheme.MONEY)
	_fuel_price.add_theme_font_override("font", UITheme.font_title())
	row.add_child(_fuel_price)
	_fuel_pay = Button.new()
	_fuel_pay.name = "FuelPay"
	_fuel_pay.custom_minimum_size = Vector2(120, 36)
	_fuel_pay.focus_mode = Control.FOCUS_NONE
	_fuel_pay.pressed.connect(_on_buy_fuel)
	row.add_child(_fuel_pay)
	UITheme.apply_tree(_fuel_panel)


func _refresh_fuel_panel() -> void:
	if _fuel_panel == null:
		return
	var selling := _is_gas()
	if _fuel_panel.get_parent() == _fuel_home:
		_fuel_panel.visible = false
	if not selling:
		return
	var player := UIManager.local_player as Player
	var car := Vehicle.pump_car_for(player)
	if car == null:
		_fuel_car_id = 0
		_fuel_hint.text = "Park the car in the pump bay, then come back."
		_fuel_slider.set_ratio(0.0)
		_fuel_slider.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_fuel_price.text = GameState.format_money(0)
		_fuel_pay.text = "Fill"
		_fuel_pay.disabled = true
		return
	if car.fuel_changed.is_connected(_refresh_fuel_panel) == false:
		car.fuel_changed.connect(_refresh_fuel_panel)
	_fuel_slider.mouse_filter = Control.MOUSE_FILTER_STOP
	if car.get_instance_id() != _fuel_car_id:
		_fuel_car_id = car.get_instance_id()
		_fuel_slider.set_ratio(1.0)
	_fuel_hint.text = "Tank %d%%  ·  a full tank is %s" % [
		int(round(car.net_fuel * 100.0)),
		GameState.format_money(Vehicle.FUEL_TANK_PRICE),
	]
	_refresh_fuel_price()


func _on_fuel_slider(_ratio: float) -> void:
	_refresh_fuel_price()


func _refresh_fuel_price() -> void:
	if _fuel_price == null or _fuel_panel == null or not _fuel_panel.visible:
		return
	var player := UIManager.local_player as Player
	var car := Vehicle.pump_car_for(player)
	if car == null:
		_fuel_price.text = GameState.format_money(0)
		_fuel_pay.disabled = true
		return
	var cost := Vehicle.fuel_price(car.net_fuel, _fuel_slider.ratio)
	_fuel_price.text = GameState.format_money(cost)
	_fuel_pay.text = "Fill  %s" % GameState.format_money(cost)
	_fuel_pay.disabled = cost <= 0 or GameState.funds_for(&"gas_vendor") < cost
	var split := GameState.pay_split_text(cost, &"gas_vendor")
	if split != "":
		_fuel_price.text = "%s  (%s)" % [GameState.format_money(cost), split]


func _on_buy_fuel() -> void:
	var player := UIManager.local_player as Player
	var car := Vehicle.pump_car_for(player)
	if car == null:
		UIManager.toast("Park the car in the pump bay.", UIManager.ToastKind.WARN)
		return
	car.request_refuel(_fuel_slider.ratio)
	_refresh_fuel_panel()


func _item_card(item_id: StringName) -> Control:
	var item := ItemDB.get_item(item_id)
	if item == null:
		return null
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(0, 0)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.tooltip_text = item.info_text() if item != null else ""
	card.add_theme_stylebox_override("panel", UITheme.inset(6))
	var selling := _is_sell_tab()
	var price := _price(item)
	var stock := _vendor.shop_quantity(item_id)
	var locked := _vendor.shop_locked(item_id) and not selling
	var in_stock := (stock != 0 or selling) and not locked
	card.set_meta(&"item", item_id)
	card.set_meta(&"locked", locked)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	card.add_child(v)

	var icon_box := CenterContainer.new()
	icon_box.custom_minimum_size = Vector2(0, 56)
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(48, 48)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture = Placeholder.icon_for(item)
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_box.add_child(icon)
	if locked:
		# The item greyed out, the perk tree's padlock on its corner.
		icon.modulate = Color(0.6, 0.6, 0.6, 0.85)
		var badge := LockBadge.new()
		badge.name = "LockBadge"
		icon_box.add_child(badge)
	v.add_child(icon_box)

	var name_l := Label.new()
	name_l.text = item.display_name
	if selling:
		name_l.text = "%s  ×%d" % [item.display_name, _max_qty(item_id)]
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_l.add_theme_font_size_override("font_size", 12)
	v.add_child(name_l)

	var price_l := Label.new()
	price_l.name = "PriceTitle"
	price_l.text = GameState.format_money(price)
	price_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	price_l.add_theme_font_override("font", UITheme.font_title())
	price_l.add_theme_font_size_override("font_size", 13)
	price_l.add_theme_color_override("font_color", UITheme.TEXT_MUTED if locked else UITheme.MONEY)
	v.add_child(price_l)

	if locked:
		name_l.add_theme_color_override("font_color", UITheme.TEXT_DIM)
		# Where the amount box would be, so the card keeps its height.
		var tag := Label.new()
		tag.name = "LockedTag"
		tag.text = "[%s]" % LOCKED_TAG
		tag.custom_minimum_size = Vector2(0, 24)
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		tag.add_theme_font_override("font", UITheme.font_title())
		tag.add_theme_font_size_override("font_size", 12)
		tag.add_theme_color_override("font_color", UITheme.ERROR)
		v.add_child(tag)
	elif in_stock:
		var count_row := CenterContainer.new()
		count_row.add_child(_make_qty_box(item_id, _max_qty(item_id)))
		v.add_child(count_row)
	var add := Button.new()
	add.name = "AddButton"
	add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add.custom_minimum_size = Vector2(0, 24)
	add.text = LOCKED_HINT if locked else ("Add to Cart" if in_stock else "Sold out")
	if selling:
		add.text = "Add"
	add.focus_mode = Control.FOCUS_NONE
	add.disabled = not in_stock
	add.add_theme_font_size_override("font_size", 10 if locked else 11)
	_style_add_button(add)
	add.pressed.connect(_on_add.bind(item_id))
	v.add_child(add)
	if not in_stock and not locked:
		card.modulate = Color(1, 1, 1, 0.45)
	UITheme.apply_tree(card)
	if locked:
		add.add_theme_color_override("font_disabled_color", UITheme.TEXT_DIM)
	return card


## [HubTile]'s padlock on the lower right of a locked row's item icon.
class LockBadge extends Control:
	func _init() -> void:
		custom_minimum_size = Vector2(48, 48)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		HubTile.paint_lock_reveal(self, &"", size * Vector2(0.78, 0.7), minf(size.x, size.y) * 0.3, 0.0,
			UITheme.TEXT, Color(0.07, 0.07, 0.07))


func _make_qty_box(item_id: StringName, max_n: int) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var minus := Button.new()
	minus.custom_minimum_size = Vector2(18, 24)
	minus.text = "−"
	minus.focus_mode = Control.FOCUS_NONE
	_style_count_button(minus)
	var edit := LineEdit.new()
	edit.custom_minimum_size = Vector2(26, 24)
	edit.add_theme_font_size_override("font_size", 12)
	edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	edit.max_length = 3
	edit.caret_blink = true
	var start := int(_qty_values.get(item_id, 1))
	start = clampi(start, 1, maxi(max_n, 1))
	edit.text = str(start)
	edit.text_changed.connect(_on_qty_typed.bind(item_id, edit, max_n))
	edit.text_submitted.connect(func(_t: String) -> void:
		_clamp_qty_edit(item_id, edit, max_n))
	edit.focus_exited.connect(func() -> void:
		_clamp_qty_edit(item_id, edit, max_n))
	var plus := Button.new()
	plus.custom_minimum_size = Vector2(18, 24)
	plus.text = "+"
	plus.focus_mode = Control.FOCUS_NONE
	_style_count_button(plus)
	minus.pressed.connect(func() -> void:
		_nudge_qty(item_id, edit, max_n, -1))
	plus.pressed.connect(func() -> void:
		_nudge_qty(item_id, edit, max_n, 1))
	box.add_child(minus)
	box.add_child(edit)
	box.add_child(plus)
	_qty_edits[item_id] = edit
	_qty_values[item_id] = start
	return box


func _style_add_button(button: Button) -> void:
	Juicy.attach(button)
	_style_compact(button, 4)


func _style_count_button(button: Button) -> void:
	Juicy.attach(button)
	_style_compact(button, 2)
	button.add_theme_font_size_override("font_size", 13)


func _style_compact(button: Button, margin: int) -> void:
	button.add_theme_stylebox_override("normal", UITheme.flat(UITheme.PANEL_LIGHT, UITheme.BORDER, 1, margin, UITheme.RADIUS))
	button.add_theme_stylebox_override("hover", UITheme.flat(UITheme.PANEL_HOVER, UITheme.ACCENT, 1, margin, UITheme.RADIUS))
	button.add_theme_stylebox_override("pressed", UITheme.flat(UITheme.ACCENT_DIM, UITheme.ACCENT, 1, margin, UITheme.RADIUS))
	button.add_theme_stylebox_override("disabled",
		UITheme.flat(UITheme.DISABLED_FILL, UITheme.DISABLED_BORDER, 1, margin, UITheme.RADIUS))
	button.add_theme_stylebox_override("focus", UITheme.empty())


func _on_qty_typed(text: String, item_id: StringName, edit: LineEdit, max_n: int) -> void:
	if text.is_empty():
		_qty_values[item_id] = 1
		return
	if not text.is_valid_int():
		edit.text = str(maxi(int(_qty_values.get(item_id, 1)), 1))
		edit.caret_column = edit.text.length()
		return
	_qty_values[item_id] = clampi(int(text), 0, maxi(max_n, 1))


func _nudge_qty(item_id: StringName, edit: LineEdit, max_n: int, delta: int) -> void:
	var n := clampi(_read_qty(item_id) + delta, 1, maxi(max_n, 1))
	edit.text = str(n)
	_qty_values[item_id] = n
	Juicy.press(edit)


func _clamp_qty_edit(item_id: StringName, edit: LineEdit, max_n: int) -> void:
	var n := clampi(maxi(int(edit.text), 1), 1, maxi(max_n, 1))
	edit.text = str(n)
	_qty_values[item_id] = n


func _read_qty(item_id: StringName) -> int:
	var edit := _qty_edits.get(item_id) as LineEdit
	if edit != null and is_instance_valid(edit):
		return maxi(int(edit.text), 1)
	return maxi(int(_qty_values.get(item_id, 1)), 1)


func _capture_qty() -> void:
	for key: Variant in _qty_edits.keys():
		var edit := _qty_edits[key] as LineEdit
		if edit != null and is_instance_valid(edit):
			_qty_values[key] = maxi(int(edit.text), 1)


func _max_qty(item_id: StringName) -> int:
	if _vendor == null:
		return UNLIMITED_MAX
	if _is_sell_tab():
		return int(_sellable().get(item_id, 0))
	if _vendor.shop_locked(item_id):
		return 0
	var stock := _vendor.shop_quantity(item_id)
	if stock == 0:
		return 0
	if stock > 0:
		return stock
	return UNLIMITED_MAX


func _on_add(item_id: StringName) -> void:
	_add_to_basket(item_id)


func _add_to_basket(item_id: StringName) -> void:
	if _vendor == null or not is_instance_valid(_vendor):
		return
	var want := _read_qty(item_id)
	var cap := _max_qty(item_id)
	if cap <= 0 or want <= 0:
		return
	var key := item_id
	var have := int(_basket.get(key, 0))
	var next := mini(have + want, cap)
	if next <= have:
		UIManager.toast("That's all you have." if _is_sell_tab() else "That's all they have.",
			UIManager.ToastKind.WARN, 1.4)
		return
	_basket[key] = next
	Sfx.play_ui(&"ui_click", -14.0)
	_refresh_basket()


func _on_clear_basket() -> void:
	_basket.clear()
	_refresh_basket()


func _on_checkout() -> void:
	if _vendor == null or not is_instance_valid(_vendor):
		return
	if _basket.is_empty():
		return
	if _is_sell_tab():
		# The host pays (Npc._server_sell_furniture) and ends the visit.
		_vendor.request_sell_furniture(_basket.duplicate())
		_basket.clear()
		_refresh_basket()
		return
	var total := _basket_total()
	var split := GameState.pay_split(total, _seller())
	if not bool(split["ok"]):
		UIManager.toast(GameState.pay_refusal(total, _seller()), UIManager.ToastKind.WARN, 1.6)
		Juicy.shake(checkout_button, 8.0, 0.3)
		return
	# The host refuses it too (Npc._server_checkout); here the basket stays.
	var player := UIManager.local_player as Player
	if player != null and player.inventory != null \
			and not player.inventory.can_fit_all(_basket, {GameState.CASH_ID: int(split["cash"])}):
		UIManager.toast(Inventory.NO_ROOM_TEXT, UIManager.ToastKind.WARN, 1.6)
		Juicy.shake(checkout_button, 8.0, 0.3)
		return
	_vendor.request_checkout(_basket.duplicate())
	_basket.clear()
	_refresh_basket()


func _refresh_basket() -> void:
	for child: Node in basket_list.get_children():
		child.queue_free()
	var keys: Array = _basket.keys()
	keys.sort()
	var keep: Dictionary = {}
	for key: Variant in keys:
		var item_id := StringName(str(key))
		var count := int(_basket[key])
		if count <= 0:
			continue
		var cap := _max_qty(item_id)
		if cap <= 0:
			continue
		count = mini(count, cap)
		keep[key] = count
		basket_list.add_child(_basket_row(StringName(str(key)), count))
	_basket = keep
	var empty := _basket.is_empty()
	var selling := _is_sell_tab()
	basket_empty.visible = empty
	basket_empty.text = "Add furniture from your bag." if selling else "Add items from the shelf."
	var basket_title := basket_empty.get_parent().get_node_or_null(^"BasketTitle") as Label
	if basket_title != null:
		basket_title.text = "SELLING" if selling else "CART"
	var total := _basket_total()
	basket_total.text = "Total %s" % GameState.format_money(total)
	var short := GameState.funds_for(_seller()) < total and not selling
	if short:
		basket_total.add_theme_color_override("font_color", UITheme.ERROR)
	else:
		basket_total.add_theme_color_override("font_color", UITheme.MONEY)
	if _pay_line != null:
		_pay_line.show_for(total, _seller())
		if selling:
			_pay_line.visible = false
	clear_button.disabled = empty
	checkout_button.disabled = empty or short
	if selling:
		checkout_button.text = "Sell" if empty else "Sell  %s" % GameState.format_money(total)
		return
	checkout_button.text = "Purchase"
	if not empty:
		checkout_button.text = "Purchase  %s" % GameState.format_money(total)


func _basket_row(key: StringName, count: int) -> Control:
	var item_id := key
	var item := ItemDB.get_item(item_id)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(24, 24)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture = Placeholder.icon_for(item)
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	var name_l := Label.new()
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_l.text = "%s  x%d" % [ItemDB.display_name(item_id), count]
	name_l.add_theme_font_size_override("font_size", 13)
	row.add_child(name_l)
	var cost := Label.new()
	cost.text = GameState.format_money(_line_price(item, count))
	cost.add_theme_font_size_override("font_size", 13)
	cost.add_theme_color_override("font_color", UITheme.MONEY)
	row.add_child(cost)
	var drop := Button.new()
	drop.custom_minimum_size = Vector2(28, 28)
	drop.text = "X"
	drop.focus_mode = Control.FOCUS_NONE
	Juicy.attach(drop)
	UITheme.apply_item_button(drop)
	drop.pressed.connect(func() -> void:
		_basket.erase(key)
		_refresh_basket())
	row.add_child(drop)
	UITheme.apply_tree(row)
	return row


func _basket_total() -> int:
	var total := 0
	for key: Variant in _basket.keys():
		var item := ItemDB.get_item(StringName(str(key)))
		total += _line_price(item, int(_basket[key]))
	return total


## [param count] of [param item] in the basket: the shelf price each, or on
## the SELL tab what the vendor pays for the lot (the host's sum).
func _line_price(item: ItemData, count: int) -> int:
	if _is_sell_tab():
		return Npc.player_sell_price(item, count)
	return _price(item) * count


## This vendor's seller id for paying ([CardSellers]): its archetype.
func _seller() -> StringName:
	return _vendor.archetype if _vendor != null and is_instance_valid(_vendor) else &""


## What this vendor charges for [param item] ([method Npc.price_of]; the
## server's checkout charges the same).
func _price(item: ItemData) -> int:
	if _is_sell_tab():
		return Npc.player_sell_price(item, 1)
	if _vendor != null and is_instance_valid(_vendor):
		return _vendor.price_of(item)
	return Npc.shop_price(item)
