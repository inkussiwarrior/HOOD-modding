class_name CarDealerWindow
extends JuicyWindow

## The car dealership catalog ([CarDealerCatalog], opened by the salesman,
## [CarDealerNpc]): every car on sale down the left (glyph plate, name,
## price), the picked one on the right (its picture, a line about it, top
## speed and acceleration bars, seats, storage, drive) and BUY with the
## cash / card split ([PayLine]). BUY asks the host ([method
## CarDealerNpc.request_buy]) and stays locked until it answers
## ([method sale_answered]); a sale parks the car on the lot out front and
## ends the visit. W / S (or the arrows) pick, Esc or LEAVE closes.

## Fallback title when the salesman's marker has no `shop_name` meta.
const TITLE := "CAR DEALERSHIP"
const LIST_W := 300.0
const PICTURE_SIZE := Vector2(512, 288)
## BUY stays locked this long while the host answers.
const PENDING_SECONDS := 3.0

var _vendor: Npc
var _picked := 0
var _pending := 0.0

var _title: Label
var _cash: Label
var _list: VBoxContainer
var _picture: TextureRect
var _no_picture: Label
var _name: Label
var _blurb: Label
var _speed_bar: StatBar
var _speed_value: Label
var _accel_bar: StatBar
var _seats: Label
var _storage: Label
var _drive: Label
var _price: Label
var _pay_line: PayLine
var _buy: Button
var _leave: Button


func _on_ready_configured() -> void:
	_build()
	set_process(false)


## The salesman this window sells for (null when shut).
func vendor() -> Npc:
	return _vendor


func bind_vendor(node: Node) -> void:
	var n := node
	while n != null and not (n is Npc):
		n = n.get_parent()
	_vendor = n as Npc


## Catalog row index on show.
func picked() -> int:
	return _picked


func picked_id() -> StringName:
	return StringName(CarDealerCatalog.ROWS[_picked]["id"])


func _on_before_open() -> void:
	_pending = 0.0
	_title.text = _shop_title()
	if not GameState.money_changed.is_connected(_on_money_changed):
		GameState.money_changed.connect(_on_money_changed)
	if not GameState.bank_changed.is_connected(_refresh_buy):
		GameState.bank_changed.connect(_refresh_buy)
	if not _list_matches():
		_fill_list()
	pick(clampi(_picked, 0, CarDealerCatalog.ROWS.size() - 1))
	set_process(true)


func _on_before_close() -> void:
	set_process(false)
	if GameState.money_changed.is_connected(_on_money_changed):
		GameState.money_changed.disconnect(_on_money_changed)
	if GameState.bank_changed.is_connected(_refresh_buy):
		GameState.bank_changed.disconnect(_refresh_buy)


func _on_after_close() -> void:
	_vendor = null


func _process(delta: float) -> void:
	var p := UIManager.local_player as Player
	if _vendor == null or not is_instance_valid(_vendor) or _vendor.is_dead() or p == null \
			or p.global_position.distance_to(_vendor.global_position) > CarDealerNpc.REACH + 1.5:
		close()
		return
	if _pending > 0.0:
		_pending -= delta
		if _pending <= 0.0:
			_refresh_buy()


## Shows catalog row [param index].
func pick(index: int) -> void:
	_picked = wrapi(index, 0, CarDealerCatalog.ROWS.size())
	var row: Dictionary = CarDealerCatalog.ROWS[_picked]
	var id := StringName(row["id"])
	var tex := CarDealerCatalog.picture(id)
	_picture.texture = tex
	_no_picture.visible = tex == null
	_name.text = Loc.text(String(row["name"])).to_upper()
	_blurb.text = String(row["blurb"])
	var stats := CarDealerCatalog.stats(id)
	_speed_bar.ratio = float(stats["top_kmh"]) / maxf(CarDealerCatalog.best("top_kmh"), 1.0)
	_speed_value.text = "%d km/h" % int(stats["top_kmh"])
	_accel_bar.ratio = float(stats["accel"]) / maxf(CarDealerCatalog.best("accel"), 0.001)
	_seats.text = str(int(stats["seats"]))
	match String(stats["storage"]):
		"cargo":
			_storage.text = "Cargo bay"
		"trunk":
			_storage.text = "Trunk"
		_:
			_storage.text = "None"
	_drive.text = "4WD" if bool(stats["awd"]) else "2WD"
	_price.text = GameState.format_money(int(row["price"]))
	for i in _list.get_child_count():
		var b := _list.get_child(i) as CarRow
		if b != null:
			b.active = i == _picked
			StoreBuildPanel.select_card(b, b.active)
			b.queue_redraw()
	_refresh_buy()


## BUY on the picked car.
func buy() -> void:
	if _vendor == null or _pending > 0.0:
		return
	var id := picked_id()
	var cost := CarDealerCatalog.price(id)
	if GameState.funds_for(CarDealerCatalog.SELLER) < cost:
		UIManager.toast(GameState.pay_refusal(cost, CarDealerCatalog.SELLER), UIManager.ToastKind.WARN, 1.6)
		Juicy.shake(_buy, 8.0, 0.3)
		return
	_pending = PENDING_SECONDS
	_refresh_buy()
	(_vendor as CarDealerNpc).request_buy(id)


## The host answered BUY ([method CarDealerNpc._show_answer]).
func sale_answered(ok: bool) -> void:
	_pending = 0.0
	_refresh_buy()
	if not ok and _buy != null:
		Juicy.shake(_buy, 8.0, 0.3)


func _refresh_buy(_x: Variant = null) -> void:
	if _buy == null:
		return
	var cost := CarDealerCatalog.price(picked_id())
	var short := GameState.funds_for(CarDealerCatalog.SELLER) < cost
	_price.add_theme_color_override("font_color", UITheme.ERROR if short else UITheme.MONEY)
	_pay_line.show_for(cost, CarDealerCatalog.SELLER)
	_buy.disabled = short or _pending > 0.0
	_buy.text = "BUY  %s" % GameState.format_money(cost)
	_cash.text = "CASH %s   ·   BANK %s" % [GameState.format_money(GameState.money),
		GameState.format_money(GameState.bank_balance())]


func _on_money_changed(_amount: int) -> void:
	_refresh_buy()


func _shop_title() -> String:
	var spot := _vendor.get_parent() if _vendor != null else null
	if spot != null and spot.has_meta(&"shop_name"):
		var text := String(spot.get_meta(&"shop_name")).strip_edges()
		if not text.is_empty():
			return text.to_upper()
	return TITLE


func _unhandled_input(event: InputEvent) -> void:
	if not is_open:
		return
	if event.is_action_pressed(&"ui_up") or event.is_action_pressed(&"move_forward"):
		pick(_picked - 1)
	elif event.is_action_pressed(&"ui_down") or event.is_action_pressed(&"move_back"):
		pick(_picked + 1)
	else:
		return
	Sfx.play_ui(&"ui_click", -14.0)
	get_viewport().set_input_as_handled()


## One row per car on sale ([member CarDealerCatalog.ROWS]; mods add some).
func _fill_list() -> void:
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	for i in CarDealerCatalog.ROWS.size():
		var row: Dictionary = CarDealerCatalog.ROWS[i]
		var b := CarRow.new()
		b.name = "Car_%s" % row["id"]
		b.glyph = StringName(row.get("glyph", &"taxi"))
		b.title = String(row["name"])
		b.price = GameState.format_money(int(row["price"]))
		UITheme.apply_item_button(b)
		Juicy.attach(b)
		var index := i
		b.pressed.connect(func() -> void:
			pick(index)
			Sfx.play_ui(&"ui_click", -14.0))
		_list.add_child(b)


## Does the list still show exactly the catalog's rows (a mod may have added one)?
func _list_matches() -> bool:
	var rows := CarDealerCatalog.ROWS
	if _list.get_child_count() != rows.size():
		return false
	for i in rows.size():
		if String(_list.get_child(i).name) != "Car_%s" % rows[i]["id"]:
			return false
	return true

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
	_title = StoreBuildPanel.text_label(TITLE, UITheme.FONT_TITLE, UITheme.TEXT, true)
	bar.add_child(_title)
	var body := MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, 16)
	col.add_child(body)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	body.add_child(outer)
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 16)
	outer.add_child(split)

	# Left: the floor.
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(LIST_W, 0)
	left.add_theme_constant_override("separation", 8)
	split.add_child(left)
	left.add_child(StoreBuildPanel.text_label("ON THE FLOOR", UITheme.FONT_SM, UITheme.TEXT_DIM, true))
	_list = VBoxContainer.new()
	_list.name = "Cars"
	_list.add_theme_constant_override("separation", 6)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(_list)
	_fill_list()
	left.add_child(StoreBuildPanel.rule())
	_cash = StoreBuildPanel.text_label("", UITheme.FONT_SM, UITheme.TEXT_DIM)
	left.add_child(_cash)

	# Right: the picked car.
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	split.add_child(right)
	var frame := PanelContainer.new()
	frame.name = "Picture"
	frame.custom_minimum_size = PICTURE_SIZE
	frame.add_theme_stylebox_override("panel", UITheme.slot_box(UITheme.PANEL, UITheme.BORDER, UITheme.BRACKET, 9.0))
	right.add_child(frame)
	_picture = TextureRect.new()
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_picture.custom_minimum_size = PICTURE_SIZE
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(_picture)
	_no_picture = StoreBuildPanel.text_label("NO PHOTO", UITheme.FONT_SM, UITheme.TEXT_MUTED, true)
	_no_picture.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_no_picture.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	frame.add_child(_no_picture)
	_name = StoreBuildPanel.text_label("", UITheme.FONT_LG, UITheme.TEXT, true)
	right.add_child(_name)
	_blurb = StoreBuildPanel.text_label("", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
	_blurb.custom_minimum_size = Vector2(PICTURE_SIZE.x, 0)
	right.add_child(_blurb)

	var grid := GridContainer.new()
	grid.name = "Stats"
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 6)
	right.add_child(grid)
	_speed_bar = StatBar.new()
	_speed_value = StoreBuildPanel.text_label("", UITheme.FONT_SM, UITheme.TEXT)
	_stat_row(grid, "TOP SPEED", _speed_bar, _speed_value)
	_accel_bar = StatBar.new()
	_stat_row(grid, "ACCELERATION", _accel_bar, StoreBuildPanel.text_label("", UITheme.FONT_SM, UITheme.TEXT))
	var facts := HBoxContainer.new()
	facts.add_theme_constant_override("separation", 22)
	right.add_child(facts)
	_seats = _fact(facts, "SEATS")
	_storage = _fact(facts, "CARGO")
	_drive = _fact(facts, "DRIVE")

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(spacer)
	right.add_child(StoreBuildPanel.rule())
	var price_row := HBoxContainer.new()
	price_row.add_theme_constant_override("separation", 10)
	right.add_child(price_row)
	var price_word := StoreBuildPanel.text_label("PRICE", UITheme.FONT_SM, UITheme.TEXT_DIM, true)
	price_word.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	price_row.add_child(price_word)
	_price = StoreBuildPanel.text_label("", UITheme.FONT_XL, UITheme.MONEY, true)
	price_row.add_child(_price)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	price_row.add_child(gap)
	_pay_line = PayLine.new(UITheme.FONT_SM)
	_pay_line.name = "PayLine"
	_pay_line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	price_row.add_child(_pay_line)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 6)
	right.add_child(buttons)
	_leave = StoreBuildPanel.panel_button("LEAVE", false)
	_leave.name = "Leave"
	_leave.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_leave.pressed.connect(close)
	buttons.add_child(_leave)
	_buy = StoreBuildPanel.panel_button("BUY", true)
	_buy.name = "Buy"
	_buy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_buy.size_flags_stretch_ratio = 2.0
	_buy.custom_minimum_size.y = 36
	_buy.pressed.connect(buy)
	buttons.add_child(_buy)
	for b: Button in [_leave, _buy]:
		Juicy.attach(b)

	outer.add_child(StoreBuildPanel.rule())
	outer.add_child(InputHints.key_line("[move_forward] [move_back] Pick  [ui_pause] Leave",
		UITheme.FONT_SM, UITheme.TEXT_MUTED))


func _stat_row(grid: GridContainer, caption: String, bar: StatBar, value: Label) -> void:
	var name_label := StoreBuildPanel.text_label(caption, UITheme.FONT_SM, UITheme.TEXT_DIM, true)
	name_label.custom_minimum_size = Vector2(120, 0)
	grid.add_child(name_label)
	bar.custom_minimum_size = Vector2(260, 14)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	grid.add_child(bar)
	grid.add_child(value)


func _fact(row: HBoxContainer, caption: String) -> Label:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	row.add_child(box)
	box.add_child(StoreBuildPanel.text_label(caption, UITheme.FONT_SM, UITheme.TEXT_DIM, true))
	var value := StoreBuildPanel.text_label("", UITheme.FONT_MD, UITheme.TEXT, true)
	box.add_child(value)
	return value


# --------------------------------------------------------------------------
# Widgets
# --------------------------------------------------------------------------

## One car on the floor: the glyph on a framed plate, the name, the price.
class CarRow extends Button:
	const PLATE := 30.0
	var glyph: StringName = &"taxi"
	var title := ""
	var price := ""
	var active := false

	func _init() -> void:
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(0, 46)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL

	func _draw() -> void:
		var h := size.y
		var plate := Rect2(8.0, (h - PLATE) * 0.5, PLATE, PLATE)
		var fill := UITheme.PANEL_HOVER if active else UITheme.PANEL
		draw_rect(plate, fill)
		draw_rect(plate, UITheme.BORDER_LIT if active else UITheme.BORDER, false, 1.0)
		HubTile.paint_glyph(self, glyph, plate.get_center(), PLATE * 0.36,
			UITheme.TEXT if active else UITheme.TEXT_DIM, fill)
		var text_x := plate.end.x + 10.0
		var base := h * 0.5 + 5.0
		draw_string(UITheme.font_title(), Vector2(text_x, base), Loc.text(title).to_upper(), HORIZONTAL_ALIGNMENT_LEFT,
			size.x - text_x - 90.0, UITheme.FONT_MD, UITheme.TEXT if active else UITheme.TEXT_DIM)
		draw_string(UITheme.font_title(), Vector2(size.x - 96.0, base), price, HORIZONTAL_ALIGNMENT_RIGHT,
			86.0, UITheme.FONT_MD, UITheme.MONEY)


## A ten-segment bar for a stat, filled to [member ratio].
class StatBar extends Control:
	const SEGMENTS := 10
	var ratio := 0.0:
		set(value):
			ratio = clampf(value, 0.0, 1.0)
			queue_redraw()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var gap := 3.0
		var w := (size.x - gap * (SEGMENTS - 1)) / SEGMENTS
		var lit := int(ceil(ratio * SEGMENTS - 0.001))
		for i in SEGMENTS:
			var r := Rect2(i * (w + gap), 0.0, w, size.y)
			draw_rect(r, UITheme.TEXT if i < lit else UITheme.PANEL_LIGHT)
			draw_rect(r, UITheme.BORDER, false, 1.0)
