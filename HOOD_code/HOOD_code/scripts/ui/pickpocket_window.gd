class_name PickpocketWindow
extends JuicyWindow

## A civilian's pockets ([NpcPickpocket]): one "?" card per pocket (the host
## only says how many), and under them the timing bar. Click a card: a tile
## runs back and forth over the bar; LMB, E, Space or A stops it. On the green
## the card turns over and what was in the pocket goes into the bag (a card
## that keeps its icon lit did not fit: click it again once there is room).
## Off the green he feels it and the host shuts the sheet.
##
## The tile is drawn from this machine's clock; the host is sent how long it
## ran and judges that ([method NpcPickpocket.server_stop]).
##
## Made on first use next to the sell window (no boot scene change).

const SCENE := "res://scenes/ui/pickpocket_window.tscn"
const WINDOW_ID := &"pickpocket"
const CARD := Vector2(76.0, 76.0)
const BAR_SIZE := Vector2(460.0, 30.0)
## The tile's width as a share of the bar.
const TILE := 0.04
## A stop this soon after the tile starts is a stray second click.
const MIN_RUN := 0.15
## Every pocket turned out: the sheet shuts by itself after this.
const DONE_HOLD := 0.9
## Caught: the red tile stays up this long before the sheet shuts.
const CAUGHT_HOLD := 0.35
const CHIP_SIZE := 14

enum Card { SHUT, HELD, TAKEN }

@onready var who_label: Label = %Who
@onready var cards_row: HBoxContainer = %Cards
@onready var bar_holder: CenterContainer = %BarHolder
@onready var status_label: Label = %Status
@onready var keys_row: HBoxContainer = %Keys

var _pick: NpcPickpocket
var _count := 0
var _cards: Array[Button] = []
var _card_state: Array[int] = []
## Item on each turned card, for the hover tip.
var _card_item: Array[StringName] = []
var _card_left: Array[int] = []
var _bar: TimingBar
## The go on the bar: its pocket, and when the tile set off (msec).
var _running := false
var _stopped := false
var _slot := -1
var _began_msec := 0
var _sweep := 1.0
## The host shut it (or is being told): closing sends nothing.
var _host_closed := false
## Bumped on every open, so a delayed close never shuts a later sheet.
var _serial := 0
var _keys_pad := false


## The bar the tile runs on: a dark track, the green, the tile.
class TimingBar extends Control:
	var green := 0.5
	var zone := 0.2
	var at := 0.0
	## Nothing is running and nothing was judged: an empty track.
	var idle := true
	## -1 running, 0 stopped off the green, 1 stopped on it.
	var verdict := -1

	func _draw() -> void:
		var box := Rect2(Vector2.ZERO, size)
		draw_rect(box, UITheme.SLOT_EMPTY)
		draw_rect(box, UITheme.BORDER if idle else UITheme.BORDER_LIT, false, 1.0)
		if idle:
			return
		var inner := box.grow(-3.0)
		var zone_px := zone * inner.size.x
		var zone_rect := Rect2(inner.position.x + green * inner.size.x - zone_px * 0.5,
			inner.position.y, zone_px, inner.size.y)
		draw_rect(zone_rect, Color(UITheme.GOOD, 0.85))
		var tile_px := maxf(6.0, PickpocketWindow.TILE * inner.size.x)
		var tile := Rect2(inner.position.x + at * inner.size.x - tile_px * 0.5,
			box.position.y - 4.0, tile_px, box.size.y + 8.0)
		var ink := UITheme.ACCENT_BRIGHT
		if verdict == 0:
			ink = UITheme.ERROR
		elif verdict == 1:
			ink = UITheme.MONEY
		draw_rect(tile, ink)
		draw_rect(tile, UITheme.ACCENT_INK, false, 1.0)


## This machine's sheet, made under the UI root the first time.
static func ensure() -> PickpocketWindow:
	var w := UIManager.find_window(WINDOW_ID) as PickpocketWindow
	if w != null:
		return w
	var anchor := UIManager.find_window(&"sell")
	if anchor == null or anchor.get_parent() == null:
		return null
	var packed := load(SCENE) as PackedScene
	if packed == null:
		return null
	w = packed.instantiate() as PickpocketWindow
	anchor.get_parent().add_child(w)
	return w


## The host let this player into [param pick]'s pockets: [param count] cards.
static func open_for(pick: NpcPickpocket, count: int) -> void:
	var w := ensure()
	if w == null or pick == null:
		return
	if w.is_open:
		w.close_immediate()
	w._pick = pick
	w._count = count
	UIManager.open(WINDOW_ID)


## The open sheet when it is [param pick]'s, else null.
static func showing(pick: NpcPickpocket) -> PickpocketWindow:
	var w := UIManager.find_window(WINDOW_ID) as PickpocketWindow
	return w if w != null and w.is_open and w._pick == pick else null


func _on_ready_configured() -> void:
	_bar = TimingBar.new()
	_bar.name = "TimingBar"
	_bar.custom_minimum_size = BAR_SIZE
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_holder.add_child(_bar)
	who_label.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	if not Pad.device_changed.is_connected(_build_keys):
		Pad.device_changed.connect(_build_keys)
	_build_keys()
	set_process(false)


func _build_keys(_arg: Variant = null) -> void:
	_keys_pad = Pad.using_pad
	for child: Node in keys_row.get_children():
		keys_row.remove_child(child)
		child.queue_free()
	keys_row.add_child(InputHints.make_chip("LMB", "Stop", CHIP_SIZE, &"", JOY_BUTTON_A))
	keys_row.add_child(InputHints.make_chip("ESC", "Leave", CHIP_SIZE, &"", JOY_BUTTON_B))
	_sync_keys()


## The Stop chip is lit only while the tile runs.
func _sync_keys() -> void:
	if keys_row.get_child_count() > 0:
		(keys_row.get_child(0) as CanvasItem).modulate.a = 1.0 if _running and not _stopped else 0.35


func _on_before_open() -> void:
	_serial += 1
	_host_closed = false
	_running = false
	_stopped = false
	_slot = -1
	_bar.idle = true
	_bar.verdict = -1
	_bar.queue_redraw()
	var npc := _pick.get_parent() as Npc if _pick != null and is_instance_valid(_pick) else null
	who_label.text = npc.display_name if npc != null else ""
	_set_status("Pick a pocket.", UITheme.TEXT_DIM)
	_build_cards()
	_sync_keys()
	var player := UIManager.local_player as Player
	if player != null:
		player.crouch_hold = true
	set_process(true)


func _on_before_close() -> void:
	set_process(false)
	UIManager.hide_item_tip()
	var player := UIManager.local_player as Player
	if player != null:
		player.crouch_hold = false
	if not _host_closed and _pick != null and is_instance_valid(_pick):
		_host_closed = true
		_pick.request_leave()
	_running = false


func _build_cards() -> void:
	for card: Button in _cards:
		cards_row.remove_child(card)
		card.queue_free()
	_cards.clear()
	_card_state.clear()
	_card_item.clear()
	_card_left.clear()
	for i in _count:
		var card := _make_card(i)
		cards_row.add_child(card)
		_cards.append(card)
		_card_state.append(Card.SHUT)
		_card_item.append(&"")
		_card_left.append(0)
		_paint_card(i)


func _make_card(index: int) -> Button:
	var card := Button.new()
	card.name = "Pocket%d" % (index + 1)
	card.custom_minimum_size = CARD
	card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	card.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	card.pivot_offset = CARD * 0.5
	var mark := UITheme.make_label("?", UITheme.FONT_XL + 8, UITheme.TEXT, true) # NO_TRANSLATE
	mark.name = "Mark"
	mark.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mark.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(mark)
	var icon := TextureRect.new()
	icon.name = "Icon"
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 8)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.visible = false
	card.add_child(icon)
	var amount := UITheme.make_label("", UITheme.FONT_MD, UITheme.TEXT, true)
	amount.name = "Amount"
	amount.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, 3)
	amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	amount.mouse_filter = Control.MOUSE_FILTER_IGNORE
	amount.add_theme_color_override("font_outline_color", UITheme.ACCENT_INK)
	amount.add_theme_constant_override("outline_size", 4)
	amount.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	card.add_child(amount)
	Juicy.attach(card)
	card.pressed.connect(_on_card_pressed.bind(index))
	card.mouse_entered.connect(_on_card_hover.bind(index, true))
	card.mouse_exited.connect(_on_card_hover.bind(index, false))
	return card


## Shut: a "?" on a plain cell. On the bar: white brackets. Turned and in the
## bag: the icon, dimmed. Turned and still in the pocket (bag full): lit, with
## a warning edge.
func _paint_card(index: int) -> void:
	var card := _cards[index]
	var state := _card_state[index]
	var live := _running and _slot == index
	var edge := UITheme.BORDER_LIT
	var brackets := Color(0, 0, 0, 0)
	if live:
		brackets = UITheme.BRACKET
	elif state == Card.HELD:
		edge = UITheme.WARN
	elif state == Card.TAKEN:
		edge = UITheme.BORDER
	var fill := UITheme.PANEL_LIGHT if state == Card.SHUT else UITheme.SLOT_EMPTY
	for style: String in ["normal", "pressed", "focus", "disabled"]:
		card.add_theme_stylebox_override(style, UITheme.slot_box(fill, edge, brackets))
	card.add_theme_stylebox_override("hover",
		UITheme.slot_box(UITheme.PANEL_HOVER if state != Card.TAKEN else fill, edge, brackets))
	(card.get_node(^"Mark") as Label).visible = state == Card.SHUT
	var icon := card.get_node(^"Icon") as TextureRect
	icon.visible = state != Card.SHUT
	icon.modulate.a = 0.45 if state == Card.TAKEN else 1.0
	card.disabled = state == Card.TAKEN
	card.focus_mode = Control.FOCUS_NONE if state == Card.TAKEN else Control.FOCUS_ALL


func _set_status(text: String, color: Color, translate: bool = true) -> void:
	status_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_INHERIT if translate \
		else Node.AUTO_TRANSLATE_MODE_DISABLED
	status_label.text = text
	status_label.add_theme_color_override("font_color", color)


func _on_card_pressed(index: int) -> void:
	if _running or _host_closed or _pick == null or not is_instance_valid(_pick):
		return
	if index < 0 or index >= _cards.size() or _card_state[index] == Card.TAKEN:
		return
	_pick.request_pick(index)


func _on_card_hover(index: int, on: bool) -> void:
	if not on or index >= _card_item.size() or _card_item[index] == &"":
		UIManager.hide_item_tip()
		return
	var item := ItemDB.get_item(_card_item[index])
	if item != null and not GameState.is_cash(_card_item[index]):
		UIManager.show_item_tip(item, maxi(1, _card_left[index]))


# --------------------------------------------------------------------------
# The bar
# --------------------------------------------------------------------------

## Host: the go on pocket [param slot] is on. The tile sets off from the left.
func start_run(slot: int, green: float, zone: float, sweep: float) -> void:
	if slot < 0 or slot >= _cards.size():
		return
	_slot = slot
	_running = true
	_stopped = false
	_sweep = clampf(sweep, 0.2, 5.0)
	_began_msec = Time.get_ticks_msec()
	_bar.idle = false
	_bar.verdict = -1
	_bar.green = clampf(green, 0.0, 1.0)
	_bar.zone = clampf(zone, 0.02, 1.0)
	_bar.at = 0.0
	_bar.queue_redraw()
	_set_status("", UITheme.TEXT_DIM)
	for i in _cards.size():
		_paint_card(i)
	_sync_keys()


func _process(_delta: float) -> void:
	if not is_open:
		return
	if _pick == null or not is_instance_valid(_pick):
		_host_closed = true
		close()
		return
	if _keys_pad != Pad.using_pad:
		_build_keys()
	if _running and not _stopped:
		_bar.at = NpcPickpocket.tile_at(_ran(), _sweep)
		_bar.queue_redraw()


func _ran() -> float:
	return float(Time.get_ticks_msec() - _began_msec) * 0.001


func _input(event: InputEvent) -> void:
	if not is_open or not _running or _stopped:
		return
	var mouse := event as InputEventMouseButton
	var stop := mouse != null and mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT
	if not stop and event is InputEventKey and event.is_pressed() and not event.is_echo():
		for action: StringName in [&"interact", &"jump", &"ui_accept"]:
			if InputMap.has_action(action) and event.is_action(action):
				stop = true
	if stop:
		get_viewport().set_input_as_handled()
		stop_tile()


## A on the pad stops the tile; the rest of the pad waits for the result.
func pad_input(event: InputEvent) -> bool:
	if not _running or _stopped:
		return false
	var button := event as InputEventJoypadButton
	if button != null and button.button_index == JOY_BUTTON_A:
		if button.pressed:
			stop_tile()
		return true
	return false


func pad_first() -> Control:
	for i in _cards.size():
		if _card_state[i] != Card.TAKEN:
			return _cards[i]
	return null


## Freezes the tile where it is and asks the host.
func stop_tile() -> void:
	if not _running or _stopped or _pick == null or not is_instance_valid(_pick):
		return
	var ran := _ran()
	if ran < MIN_RUN:
		return
	_stopped = true
	_bar.at = NpcPickpocket.tile_at(ran, _sweep)
	_bar.verdict = 1 if NpcPickpocket.on_green(_bar.at, _bar.green, _bar.zone) else 0
	_bar.queue_redraw()
	_sync_keys()
	Sfx.play_ui(&"ui_click", -10.0)
	_pick.request_stop(_slot, ran)


## Host: pocket [param slot] is open. [param took] of [param id] went into
## the bag; [param left] did not fit and stay in the pocket.
func show_result(slot: int, id: StringName, took: int, left: int) -> void:
	if slot < 0 or slot >= _cards.size():
		return
	_running = false
	_stopped = false
	_bar.verdict = 1
	_bar.queue_redraw()
	var first := _card_state[slot] == Card.SHUT
	_card_state[slot] = Card.HELD if left > 0 else Card.TAKEN
	_card_item[slot] = id
	_card_left[slot] = left
	var card := _cards[slot]
	var item := ItemDB.get_item(id)
	(card.get_node(^"Icon") as TextureRect).texture = Placeholder.icon_for(item)
	var cash := GameState.is_cash(id)
	var shown := left if left > 0 else took
	var amount := card.get_node(^"Amount") as Label
	amount.text = GameState.format_money(shown) if cash else ("x%d" % shown if shown > 1 else "")
	amount.add_theme_color_override("font_color", UITheme.MONEY if cash else UITheme.TEXT)
	for i in _cards.size():
		_paint_card(i)
	if first:
		Juicy.punch(card)
	if left > 0 and took <= 0:
		_set_status("Inventory full.", UITheme.WARN)
		Sfx.play_ui(&"ui_error", -10.0)
	elif cash:
		_set_status("+" + GameState.format_money(took), UITheme.MONEY, false)
		Sfx.play_ui(&"money", -8.0)
	else:
		var item_name := Loc.text(item.display_name) if item != null else String(id)
		_set_status("+ %s" % item_name if took <= 1 else "+ %s x%d" % [item_name, took], UITheme.GOOD, false)
	_sync_keys()
	if not _card_state.has(Card.SHUT) and not _card_state.has(Card.HELD):
		_close_later(DONE_HOLD)


## Host: the sheet is over. [param caught]: he felt the hand.
func host_closed(caught: bool) -> void:
	_host_closed = true
	_running = false
	if not caught:
		close()
		return
	_bar.verdict = 0
	_bar.queue_redraw()
	_set_status("Caught!", UITheme.ERROR)
	Juicy.shake(_panel, 8.0, 0.3)
	Sfx.play_ui(&"ui_error", -6.0)
	_close_later(CAUGHT_HOLD)


func _close_later(seconds: float) -> void:
	var serial := _serial
	get_tree().create_timer(seconds).timeout.connect(func() -> void:
		if is_open and _serial == serial:
			close())


## Cards as the sheet shows them (tests): [enum Card] per pocket.
func card_states() -> Array[int]:
	return _card_state.duplicate()
