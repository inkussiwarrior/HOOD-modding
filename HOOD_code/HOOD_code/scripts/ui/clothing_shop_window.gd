class_name ClothingShopWindow
extends JuicyWindow

## Clothing store ("Buy clothes" at a clothing vendor). The buyer stands on the
## store's fitting spot ([constant QuestSocket.CLOTHING_FITTING]) and the camera
## flies round to face them ([method Player.enter_dressing_view]). The card on
## the left has one row of tab tiles ([constant ClothingCatalog.TABS]) and the
## pieces as icon cards. A click puts the piece in the basket (one per worn
## slot) and tries it on at once; a second click takes it back out. Every piece
## comes as modelled (its photo texture is its colour; no colour picker). The
## try-on is local only ([method Player.preview_worn]); PURCHASE pays the
## vendor ([method Npc.request_outfit], checked on the host) and the pieces go
## on for real, the old ones back in the bag. Leaving puts the real outfit back.
## Dragging off the cards (or [code]move_left[/code] / [code]move_right[/code])
## turns the body on the spot ([method Player.set_dressing_turn]); the wheel
## off the cards moves the camera in on the body
## ([method Player.set_dressing_zoom]); the shoulder buttons step the tabs.
##
## The cards are built once per tab (about 120 on ALL); basket changes restyle
## them in place.

const ClothingShop := preload("res://scripts/props/clothing_catalog.gd")
## A fitting spot further than this from the vendor belongs to another store.
const SPOT_RANGE := 14.0
## A crewmate already on the spot: stand this far to the side.
const SPOT_SIDESTEP := 0.9
## PURCHASE stays locked this long while the host answers.
const PENDING_SECONDS := 3.0
## Body turn: radians per dragged pixel, per second on the keys, and the ease
## rate toward the goal (exp, frame-rate independent).
const TURN_DRAG := 0.012
const TURN_KEYS := 3.0
const TURN_EASE := 14.0
## Zoom: 0 (the whole body) to 1 (upper body). One wheel notch moves the goal
## this much; the camera eases after it.
const ZOOM_STEP := 0.25
const ZOOM_EASE := 10.0
## Basket chip (a picked piece's icon; click to put it back).
const CHIP := 44.0

var _vendor: Npc
var _player: Player
var _tab: StringName = &"all"
## Worn slot (int) -> item id (StringName): the pieces to buy, worn meanwhile.
var _basket: Dictionary = {}
var _fitting := false
var _pending := 0.0
var _preview_queued := false
var _turn := 0.0
var _turn_goal := 0.0
var _zoom := 0.0
var _zoom_goal := 0.0
var _dragging := false
## The tab and stock the cards were built for (rebuilt only when it changes).
var _list_key: Array = []

var _title: Label
var _cash: Label
var _tabs: HBoxContainer
var _tab_name: Label
var _scroll: ScrollContainer
var _list: HFlowContainer
var _chips: HFlowContainer
var _total: Label
## The card glyph and the cash / card split under the total ([PayLine]).
var _pay_line: PayLine
var _clear: Button
var _purchase: Button


func _on_ready_configured() -> void:
	_build()
	set_process(false)


func unfolds() -> bool:
	return true


func bind_vendor(node: Node) -> void:
	var n := node
	while n != null and not (n is Npc):
		n = n.get_parent()
	_vendor = n as Npc


## The pieces to buy as vendor basket keys (item id -> 1).
func basket_keys() -> Dictionary:
	var out: Dictionary = {}
	for slot: Variant in _basket.keys():
		out[StringName(_basket[slot])] = 1
	return out


func basket_total() -> int:
	var total := 0
	for slot: Variant in _basket.keys():
		total += _price(ItemDB.get_item(StringName(_basket[slot])))
	return total


## The worn string the body shows: what is worn with the basket over it.
func outfit() -> String:
	var parts := PackedStringArray()
	for slot: int in ItemData.WORN_SLOTS:
		var id := _player.worn_id(slot) if _player != null else ""
		if _basket.has(slot):
			id = String(_basket[slot])
		if id != "":
			parts.append("%d:%s" % [slot, id])
	return ",".join(parts)


## A card's click: [param id] into the basket on its slot (and on the body),
## or back out when it is already there. A worn piece clears its slot's pick.
func pick(id: StringName) -> void:
	var item := ItemDB.get_item(id)
	if item == null or not item.is_armor():
		return
	var slot := int(item.armor_slot)
	if StringName(_basket.get(slot, &"")) == id or _worn_as(id):
		_basket.erase(slot)
	else:
		_basket[slot] = id
	Sfx.play_ui(&"ui_click", -12.0)
	_refresh()


func purchase() -> void:
	if _basket.is_empty() or _pending > 0.0 or _vendor == null or not is_instance_valid(_vendor):
		return
	var total := basket_total()
	if GameState.funds_for(_seller()) < total:
		UIManager.toast(GameState.pay_refusal(total, _seller()), UIManager.ToastKind.WARN, 1.6)
		Juicy.shake(_purchase, 8.0, 0.3)
		return
	_pending = PENDING_SECONDS
	_vendor.request_outfit(basket_keys())
	_refresh_basket()


## The open tab ([constant ClothingCatalog.TABS] id).
func current_tab() -> StringName:
	return _tab


func set_tab(id: StringName) -> void:
	if _tab == id:
		return
	_tab = id
	Sfx.play_ui(&"ui_click", -14.0)
	_refresh()
	_scroll.scroll_vertical = 0


## Picks the tab [param step] places along (wraps).
## LB / RB on a controller ([PadNav]).
func pad_tab(dir: int) -> bool:
	step_tab(dir)
	return true


func step_tab(step: int) -> void:
	var ids: Array[StringName] = []
	for tab: Dictionary in ClothingShop.TABS:
		ids.append(StringName(tab["id"]))
	var next := ids[posmod(maxi(ids.find(_tab), 0) + step, ids.size())]
	set_tab(next)
	var tile := _tabs.get_node_or_null(NodePath("Tab_%s" % next)) as Control
	if tile != null:
		Juicy.press(tile)


## Ids of the cards on the open tab, in order (tests).
func card_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for child: Node in _list.get_children():
		if child.has_meta(&"piece") and not child.is_queued_for_deletion():
			out.append(StringName(child.get_meta(&"piece")))
	return out


# --------------------------------------------------------------------------
# Open / close
# --------------------------------------------------------------------------

func _on_before_open() -> void:
	_basket.clear()
	_pending = 0.0
	_tab = &"all"
	_list_key = []
	_turn = 0.0
	_turn_goal = 0.0
	_zoom = 0.0
	_zoom_goal = 0.0
	_dragging = false
	_player = UIManager.local_player as Player
	_title.text = _vendor.display_name.to_upper() if _vendor != null and is_instance_valid(_vendor) else "CLOTHES"
	if _player != null:
		if not _player.armor_changed.is_connected(_on_armor_changed):
			_player.armor_changed.connect(_on_armor_changed)
		_player.enter_dressing_view(_fitting_spot())
		_fitting = _player.is_dressing_view()
	if not GameState.money_changed.is_connected(_on_money_changed):
		GameState.money_changed.connect(_on_money_changed)
	if not GameState.bank_changed.is_connected(_on_bank_changed):
		GameState.bank_changed.connect(_on_bank_changed)
	_refresh()
	_scroll.scroll_vertical = 0
	set_process(true)


func _on_before_close() -> void:
	set_process(false)
	_basket.clear()
	if _player != null and is_instance_valid(_player):
		if _player.armor_changed.is_connected(_on_armor_changed):
			_player.armor_changed.disconnect(_on_armor_changed)
		_player.exit_dressing_view()
	_player = null
	_fitting = false
	if GameState.money_changed.is_connected(_on_money_changed):
		GameState.money_changed.disconnect(_on_money_changed)
	if GameState.bank_changed.is_connected(_on_bank_changed):
		GameState.bank_changed.disconnect(_on_bank_changed)


func _process(delta: float) -> void:
	# Death, a knock-down or a car pulled the camera away: the fitting is over.
	if _player == null or not is_instance_valid(_player) or (_fitting and not _player.is_dressing_view()):
		close()
		return
	if _pending > 0.0:
		_pending -= delta
		if _pending <= 0.0:
			_refresh_basket()
	_tick_turn(delta)


## The body turn and the zoom: keys push the turn goal, the body and the
## camera ease after their goals.
func _tick_turn(delta: float) -> void:
	if not _fitting:
		return
	# On a controller the left stick moves focus ([PadNav]); the right stick turns.
	if Pad.menu_active():
		_turn_goal += Pad.look_vector().x * TURN_KEYS * delta
	else:
		_turn_goal += Input.get_axis(&"move_left", &"move_right") * TURN_KEYS * delta
	if GameConfig.ui_juice_enabled:
		_turn = lerpf(_turn, _turn_goal, 1.0 - exp(-TURN_EASE * delta))
		_zoom = lerpf(_zoom, _zoom_goal, 1.0 - exp(-ZOOM_EASE * delta))
	else:
		_turn = _turn_goal
		_zoom = _zoom_goal
	_player.set_dressing_turn(_turn)
	_player.set_dressing_zoom(_zoom)


## A left drag that starts off the card turns the body; the wheel off the
## card zooms (on the card it scrolls the pieces).
func _input(event: InputEvent) -> void:
	if not is_open or not _fitting:
		return
	var click := event as InputEventMouseButton
	if click != null and click.button_index == MOUSE_BUTTON_LEFT:
		_dragging = click.pressed and not _panel.get_global_rect().has_point(get_global_mouse_position())
		return
	if click != null and (click.button_index == MOUSE_BUTTON_WHEEL_UP
			or click.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		if _panel.get_global_rect().has_point(click.position):
			return
		if click.pressed:
			zoom_by(1.0 if click.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0)
		get_viewport().set_input_as_handled()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _dragging:
		_turn_goal += motion.relative.x * TURN_DRAG


## The shoulder buttons step the tabs (A / D and the arrows turn the body).
func _unhandled_input(event: InputEvent) -> void:
	var pad := event as InputEventJoypadButton
	if not is_open or pad == null or not pad.pressed:
		return
	if pad.button_index == JOY_BUTTON_LEFT_SHOULDER:
		step_tab(-1)
	elif pad.button_index == JOY_BUTTON_RIGHT_SHOULDER:
		step_tab(1)
	else:
		return
	get_viewport().set_input_as_handled()


## Turns the body as a drag by [param pixels] would (tests, look checks).
func turn_by(pixels: float) -> void:
	_turn_goal += pixels * TURN_DRAG


## Zooms as [param notches] of the wheel would (up is in), clamped to the
## whole body .. upper body range.
func zoom_by(notches: float) -> void:
	_zoom_goal = clampf(_zoom_goal + notches * ZOOM_STEP, 0.0, 1.0)


## Where the zoom is heading, 0 (the whole body) to 1 (upper body).
func zoom_goal() -> float:
	return _zoom_goal


## The store's fitting spot nearest the vendor; without one, where the buyer stands.
func _fitting_spot() -> Transform3D:
	var from := _vendor.global_position if _vendor != null and is_instance_valid(_vendor) \
		else _player.global_position
	var best: Node3D = null
	var best_d := SPOT_RANGE
	for socket: Node3D in QuestSocket.all_of(QuestSocket.CLOTHING_FITTING, get_tree()):
		var d := socket.global_position.distance_to(from)
		if d < best_d:
			best = socket
			best_d = d
	if best == null:
		return _player.global_transform
	var spot := best.global_transform
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var other := node as Player
		if other != null and other != _player and other.global_position.distance_to(spot.origin) < SPOT_SIDESTEP * 0.8:
			spot.origin += spot.basis.x.normalized() * SPOT_SIDESTEP
			break
	return spot


func _on_armor_changed() -> void:
	# A bought piece is worn now: it leaves the basket.
	for slot: Variant in _basket.keys():
		if _worn_as(StringName(_basket[slot])):
			_basket.erase(slot)
			_pending = 0.0
	_refresh()


func _on_money_changed(_amount: int) -> void:
	if is_open:
		_refresh_basket()


func _on_bank_changed() -> void:
	_on_money_changed(GameState.money)


## The clothing vendor's seller id for paying ([CardSellers]).
func _seller() -> StringName:
	return _vendor.archetype if _vendor != null and is_instance_valid(_vendor) else &"clothing_vendor"


func _worn_as(id: StringName) -> bool:
	var item := ItemDB.get_item(id)
	return _player != null and item != null and _player.worn_id(int(item.armor_slot)) == String(id)


## What this vendor charges (the host's checkout charges the same).
func _price(item: ItemData) -> int:
	if _vendor != null and is_instance_valid(_vendor):
		return _vendor.price_of(item)
	return Npc.shop_price(item)


## Dresses the body once at the end of the frame, however many clicks led here.
func _apply_preview() -> void:
	if _preview_queued:
		return
	_preview_queued = true
	_dress_now.call_deferred()


func _dress_now() -> void:
	_preview_queued = false
	if is_open and _player != null and is_instance_valid(_player):
		_player.preview_worn(outfit())


# --------------------------------------------------------------------------
# Card
# --------------------------------------------------------------------------

func _build() -> void:
	var card := _panel as PanelContainer
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.add_theme_stylebox_override("panel", StoreBuildPanel.card_frame())
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	card.add_child(col)
	var bar := CenterContainer.new()
	bar.custom_minimum_size = Vector2(0, StoreBuildPanel.TITLE_H)
	col.add_child(bar)
	_title = StoreBuildPanel.text_label("CLOTHES", UITheme.FONT_TITLE, UITheme.TEXT, true)
	bar.add_child(_title)
	var body := MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, 14)
	col.add_child(body)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	body.add_child(box)

	_cash = StoreBuildPanel.text_label("", UITheme.FONT_SM, UITheme.TEXT_DIM)
	box.add_child(_cash)

	# One row of glyph tiles, the open tab's name and count under it.
	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	box.add_child(head)
	_tabs = HBoxContainer.new()
	_tabs.name = "Tabs"
	_tabs.add_theme_constant_override("separation", 3)
	head.add_child(_tabs)
	for tab: Dictionary in ClothingShop.TABS:
		var id := StringName(tab["id"])
		var tile := StoreBuildPanel.TabTile.new()
		tile.name = "Tab_%s" % id
		tile.glyph = StringName(tab["glyph"])
		tile.tooltip_text = String(tab["label"])
		tile.set_meta(&"tab", id)
		tile.set_meta(&"label", String(tab["label"]).to_upper())
		Juicy.attach(tile)
		tile.pressed.connect(set_tab.bind(id))
		_tabs.add_child(tile)
	_tab_name = StoreBuildPanel.text_label("", UITheme.FONT_SM, UITheme.TEXT_DIM, true)
	head.add_child(_tab_name)

	_scroll = ScrollContainer.new()
	_scroll.name = "Stock"
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(_scroll)
	_list = HFlowContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("h_separation", 6)
	_list.add_theme_constant_override("v_separation", 6)
	_scroll.add_child(_list)

	# Basket: the picked pieces as icon chips (one per slot, click to put
	# back), the total, CLEAR and PURCHASE.
	var basket := VBoxContainer.new()
	basket.add_theme_constant_override("separation", 6)
	box.add_child(basket)
	basket.add_child(StoreBuildPanel.rule())
	_chips = HFlowContainer.new()
	_chips.name = "Basket"
	_chips.add_theme_constant_override("h_separation", 4)
	_chips.add_theme_constant_override("v_separation", 4)
	_chips.custom_minimum_size = Vector2(0, CHIP)
	basket.add_child(_chips)
	_total = StoreBuildPanel.text_label("", UITheme.FONT_MD, UITheme.TEXT, true)
	basket.add_child(_total)
	_pay_line = PayLine.new(UITheme.FONT_SM)
	_pay_line.name = "PayLine"
	_pay_line.alignment = BoxContainer.ALIGNMENT_BEGIN
	basket.add_child(_pay_line)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	basket.add_child(buttons)
	_clear = StoreBuildPanel.panel_button("CLEAR", false)
	_clear.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_clear.pressed.connect(func() -> void:
		_basket.clear()
		_refresh())
	buttons.add_child(_clear)
	_purchase = StoreBuildPanel.panel_button("PURCHASE", true)
	_purchase.name = "Purchase"
	_purchase.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_purchase.pressed.connect(purchase)
	buttons.add_child(_purchase)

	box.add_child(StoreBuildPanel.rule())
	box.add_child(InputHints.key_line("[DRAG] Turn  [WHEEL] Zoom  [ui_pause] Leave", UITheme.FONT_SM, UITheme.TEXT_MUTED))


func _refresh() -> void:
	if _list == null:
		return
	var stock: Array[StringName] = []
	if _vendor != null and is_instance_valid(_vendor):
		stock = ClothingShop.narrow(_vendor.shop_catalog(), _tab)
	for tile: Node in _tabs.get_children():
		var on := StringName(tile.get_meta(&"tab")) == _tab
		(tile as StoreBuildPanel.TabTile).set_active(on)
		if on:
			_tab_name.text = "%s  %d" % [String(tile.get_meta(&"label")), stock.size()]
	var key: Array = [_tab, stock]
	if key != _list_key:
		_list_key = key
		# Out of the list at once, so the new cards keep their names.
		for child: Node in _list.get_children():
			_list.remove_child(child)
			child.queue_free()
		for id: StringName in stock:
			_list.add_child(_card(id))
	else:
		_restyle_cards()
	_refresh_basket()
	_apply_preview()


## One piece: price, or EQUIPPED on the worn one; white brackets in the basket.
func _card(id: StringName) -> Button:
	var b := StoreBuildPanel.piece_card(id, "", UITheme.MONEY, false)
	b.name = "Card_%s" % id
	b.set_meta(&"piece", id)
	b.pressed.connect(pick.bind(id))
	_style_card(b)
	return b


func _restyle_cards() -> void:
	for child: Node in _list.get_children():
		if child.has_meta(&"piece"):
			_style_card(child as Button)


func _style_card(b: Button) -> void:
	var id := StringName(b.get_meta(&"piece"))
	var item := ItemDB.get_item(id)
	var slot := int(item.armor_slot) if item != null else -1
	var chosen := StringName(_basket.get(slot, &"")) == id
	var worn := not chosen and _worn_as(id)
	if chosen != bool(b.get_meta(&"selected", false)):
		StoreBuildPanel.select_card(b, chosen)
	var caption := b.find_child("Caption", true, false) as Label
	if caption != null:
		caption.text = "EQUIPPED" if worn else GameState.format_money(_price(item))
		caption.add_theme_color_override("font_color", UITheme.GOOD if worn else UITheme.MONEY)


func _refresh_basket() -> void:
	if _chips == null:
		return
	_cash.text = "CASH  %s" % GameState.format_money(GameState.money)
	for child: Node in _chips.get_children():
		_chips.remove_child(child)
		child.queue_free()
	for slot: int in ItemData.WORN_SLOTS:
		if _basket.has(slot):
			_chips.add_child(_chip(slot, StringName(_basket[slot])))
	var total := basket_total()
	_total.text = "TOTAL  %s" % GameState.format_money(total)
	var short := GameState.funds_for(_seller()) < total
	_total.add_theme_color_override("font_color", UITheme.ERROR if short else UITheme.TEXT)
	_pay_line.show_for(total, _seller())
	_clear.disabled = _basket.is_empty()
	_purchase.disabled = _basket.is_empty() or _pending > 0.0 or short


## A picked piece: its icon on an item plate; name and price in the tooltip.
func _chip(slot: int, id: StringName) -> Button:
	var item := ItemDB.get_item(id)
	var chip := Button.new()
	chip.name = "Chip_%s" % id
	chip.focus_mode = Control.FOCUS_NONE
	chip.custom_minimum_size = Vector2(CHIP, CHIP)
	chip.tooltip_text = "%s  %s" % [ItemDB.display_name(id), GameState.format_money(_price(item))]
	UITheme.apply_item_button(chip)
	Juicy.attach(chip)
	var icon := TextureRect.new()
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.offset_left = 5.0
	icon.offset_top = 5.0
	icon.offset_right = -5.0
	icon.offset_bottom = -5.0
	icon.texture = Placeholder.icon_for(item)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(icon)
	chip.pressed.connect(func() -> void:
		_basket.erase(slot)
		Sfx.play_ui(&"ui_click", -14.0)
		_refresh.call_deferred())
	return chip
