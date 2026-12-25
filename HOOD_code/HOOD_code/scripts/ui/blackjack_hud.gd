class_name BlackjackHud
extends Control

## Seated blackjack controls, bottom centre of the HUD. Built by the table
## ([code]blackjack_table.gd[/code]) when the local player sits and freed on
## stand. The cursor is free while it is up (hold RMB to look around);
## Space is the main button, the wheel steps the bet, E leaves.

const BUTTON_SIZE := Vector2(118, 46)
const REFRESH_SECONDS := 0.2

## The table this panel drives.
var table: Node

var _panel: PanelContainer
var _status: Label
var _bet_row: HBoxContainer
var _play_row: HBoxContainer
var _bet_label: Label
var _less: Button
var _more: Button
var _deal: Button
var _hit: Button
var _pass: Button
var _double: Button
var _leave: Button
var _tick := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	refresh()
	_free_cursor()


func _exit_tree() -> void:
	if UIManager.gameplay_has_focus():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(delta: float) -> void:
	# Stood up some other way (knocked out, teleported): the panel goes too.
	var p := UIManager.local_player as Player
	if table == null or not is_instance_valid(table) or p == null or not p.is_sitting() \
			or p.current_seat() != table:
		queue_free()
		return
	_free_cursor()
	_tick -= delta
	if _tick <= 0.0:
		_tick = REFRESH_SECONDS
		refresh()


## A window closing (pause, phone) captures the mouse again: let it go.
func _free_cursor() -> void:
	if not UIManager.gameplay_has_focus():
		return
	var look := Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	var wanted := Input.MOUSE_MODE_CAPTURED if look else Input.MOUSE_MODE_VISIBLE
	if Input.mouse_mode != wanted:
		Input.mouse_mode = wanted


# --------------------------------------------------------------------------
# Layout
# --------------------------------------------------------------------------

func _build() -> void:
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var frame := UITheme.window_style(true)
	frame.set_content_margin_all(14)
	_panel.add_theme_stylebox_override("panel", frame)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_panel.offset_bottom = -26.0
	add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_panel.add_child(box)
	_status = UITheme.make_label("", UITheme.FONT_LG, UITheme.TEXT, true)
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_status)

	_bet_row = HBoxContainer.new()
	_bet_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_bet_row.add_theme_constant_override("separation", 8)
	box.add_child(_bet_row)
	_less = _button("-", false, Vector2(52, BUTTON_SIZE.y))
	_less.pressed.connect(func() -> void: table.call(&"client_bet_step", -1))
	_bet_row.add_child(_less)
	_bet_label = UITheme.make_label("", UITheme.FONT_LG, UITheme.MONEY, true)
	_bet_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bet_label.custom_minimum_size = Vector2(96, 0)
	_bet_row.add_child(_bet_label)
	_more = _button("+", false, Vector2(52, BUTTON_SIZE.y))
	_more.pressed.connect(func() -> void: table.call(&"client_bet_step", 1))
	_bet_row.add_child(_more)
	_deal = _button("DEAL", true)  # MSGCTXT: blackjack
	_deal.name = "Deal"
	# DEAL / HIT here are the card moves, not a weed deal or a hit contract.
	_deal.translation_context = &"blackjack"
	_deal.pressed.connect(func() -> void: table.call(&"client_deal"))
	_bet_row.add_child(_deal)

	_play_row = HBoxContainer.new()
	_play_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_play_row.add_theme_constant_override("separation", 8)
	box.add_child(_play_row)
	_hit = _button("HIT", true)  # MSGCTXT: blackjack
	_hit.name = "Hit"
	_hit.translation_context = &"blackjack"
	_hit.pressed.connect(func() -> void: table.call(&"client_hit"))
	_play_row.add_child(_hit)
	_pass = _button("PASS", false)
	_pass.name = "Pass"
	_pass.pressed.connect(func() -> void: table.call(&"client_stand"))
	_play_row.add_child(_pass)
	_double = _button("DOUBLE", false)
	_double.name = "Double"
	_double.pressed.connect(func() -> void: table.call(&"client_double"))
	_play_row.add_child(_double)

	var foot := HBoxContainer.new()
	foot.alignment = BoxContainer.ALIGNMENT_CENTER
	foot.add_theme_constant_override("separation", 14)
	box.add_child(foot)
	var keys := InputHints.key_line("[SPACE] Deal / hit  [WHEEL] Bet  [Hold RMB] Look",
		UITheme.FONT_SM, UITheme.TEXT_DIM)
	keys.custom_minimum_size.x = 400.0
	keys.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	foot.add_child(keys)
	_leave = _button("LEAVE", false, Vector2(110, 32))
	_leave.name = "Leave"
	_leave.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_leave.pressed.connect(_on_leave)
	foot.add_child(_leave)


func _button(text: String, primary: bool, min_size: Vector2 = BUTTON_SIZE) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = min_size
	if primary:
		UITheme.apply_primary_button(b)
	else:
		UITheme.apply_item_button(b)
	b.add_theme_font_override("font", UITheme.font_title())
	b.add_theme_font_size_override("font_size", UITheme.FONT_LG)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	Juicy.attach(b)
	return b


func _on_leave() -> void:
	var p := UIManager.local_player as Player
	if p != null and p.is_sitting():
		p.try_stand()


# --------------------------------------------------------------------------
# State
# --------------------------------------------------------------------------

func refresh() -> void:
	if table == null or not is_instance_valid(table) or _status == null:
		return
	var v: Dictionary = table.call(&"view")
	var seat: int = table.call(&"local_seat")
	var betting: bool = table.call(&"can_bet")
	var mine: bool = table.call(&"my_turn")
	_bet_row.visible = betting
	_play_row.visible = not betting
	_hit.disabled = not mine
	_pass.disabled = not mine
	_double.disabled = not bool(table.call(&"can_double"))
	var wager := int(table.get(&"wager"))
	_bet_label.text = GameState.format_money(wager)
	var bets: Array = table.call(&"allowed_bets")
	_less.disabled = wager <= int(bets.front())
	_more.disabled = wager >= int(bets.back())
	var deal := "DEAL"  # MSGCTXT: blackjack
	_deal.text = deal if int(v.get("phase", 0)) != 2 else "BET AGAIN"
	_status.text = _status_text(v, seat, mine)
	_status.add_theme_color_override("font_color", _status_color(v, seat))


func _status_text(v: Dictionary, seat: int, mine: bool) -> String:
	var phase := int(v.get("phase", 0))
	var status: PackedInt32Array = v.get("status", PackedInt32Array())
	var values: PackedInt32Array = v.get("values", PackedInt32Array())
	var bets: PackedInt32Array = v.get("bets", PackedInt32Array())
	var paid: PackedInt32Array = v.get("paid", PackedInt32Array())
	var in_round := seat >= 0 and seat < status.size() and status[seat] != 0
	var deal_in := float(v.get("deal_in", 0.0))
	match phase:
		0:
			if not in_round:
				if deal_in > 0.0:
					return "Place your bet · dealing in %ds" % ceili(deal_in)
				return "Place your bet"
			if deal_in > 0.0:
				return "Bet %s down · waiting for the table (%ds)" % [GameState.format_money(bets[seat]),
					ceili(deal_in)]
			return "Bet %s down · waiting for the table" % GameState.format_money(bets[seat])
		1:
			if not in_round:
				return "Hand in progress · bet on the next one"
			if mine:
				return "Your turn · %d · %ds" % [values[seat], ceili(float(v.get("turn_left", 0.0)))]
			if values[seat] > 21:
				return "Bust with %d" % values[seat]
			var turn := int(v.get("turn", -1))
			var seats: PackedInt32Array = v.get("seats", PackedInt32Array())
			if turn >= 0 and turn < seats.size() and seats[turn] != 0:
				return "%s is playing" % Net.peer_name(seats[turn])
			return "Dealer's turn"
		_:
			if not in_round:
				return "Place your bet for the next hand"
			var won := paid[seat] if seat < paid.size() else 0
			var bet := bets[seat]
			if status[seat] == 5 and won > bet:
				return "Blackjack!  +%s" % GameState.format_money(won)
			if won > bet:
				return "You win  +%s" % GameState.format_money(won)
			if won == bet and bet > 0:
				return "Push · %s back" % GameState.format_money(won)
			if values[seat] > 21:
				return "Bust · dealer takes %s" % GameState.format_money(bet)
			return "Dealer wins · -%s" % GameState.format_money(bet)


func _status_color(v: Dictionary, seat: int) -> Color:
	if int(v.get("phase", 0)) != 2 or seat < 0:
		return UITheme.TEXT
	var paid: PackedInt32Array = v.get("paid", PackedInt32Array())
	var bets: PackedInt32Array = v.get("bets", PackedInt32Array())
	if seat >= paid.size() or bets[seat] == 0:
		return UITheme.TEXT
	if paid[seat] > bets[seat]:
		return UITheme.GOOD
	if paid[seat] == bets[seat]:
		return UITheme.WARN
	return UITheme.ERROR
