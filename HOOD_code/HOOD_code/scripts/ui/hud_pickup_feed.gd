class_name HudPickupFeed
extends Control

## Item pickup feed above the chat box. Every time the local player takes
## something into their inventory ([signal Inventory.item_added]: picked up,
## bought, taken out of storage, crafted) a small [HudPopup] card slides in
## from the left with the item's icon, the count ("x3") and its name. New
## cards come in at the bottom and push the older ones up; each fades after
## [constant LIFETIME], and past [constant MAX_CARDS] the oldest goes early.
## The same item again within [constant MERGE_SECONDS] bumps the count on its
## card ("x5") instead of adding one.

const MAX_CARDS := 5
const LIFETIME := 4.0
const MERGE_SECONDS := 2.5
const MARGIN_LEFT := 24.0
## Gap between the feed and the chat box under it, and between cards.
const GAP := 8.0
const CARD_GAP := 6.0
const CARD_H := 38.0
const PAD_X := 10.0
const ICON := 26.0
const ICON_GAP := 8.0
const COUNT_GAP := 6.0
const FONT_SIZE := 15
const NAME_SIZE := 14
const ENTER := 0.3
const LEAVE := 0.28
## Arm of the corner brackets (a small card).
const BRACKET_LEN := 8.0

var _player: Player
var _cards: Array[PickupCard] = []


func _ready() -> void:
	name = "PickupFeed"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	if UIManager != null:
		UIManager.local_player_changed.connect(_bind)
		_bind(UIManager.local_player)


func _bind(player: Node) -> void:
	if _player != null and is_instance_valid(_player) and _player.inventory != null \
			and _player.inventory.item_added.is_connected(_on_item_added):
		_player.inventory.item_added.disconnect(_on_item_added)
	_player = player as Player
	if _player != null and _player.inventory != null \
			and not _player.inventory.item_added.is_connected(_on_item_added):
		_player.inventory.item_added.connect(_on_item_added)


func _on_item_added(id: StringName, count: int) -> void:
	add_item(id, count)


## Shows (or bumps) a card for [param count] of [param id].
func add_item(id: StringName, count: int) -> void:
	if count <= 0 or not ItemDB.has_item(id):
		return
	var now := Time.get_ticks_msec()
	for card: PickupCard in _cards:
		if card.item_id == id and not card.leaving and now - card.touched_ms <= int(MERGE_SECONDS * 1000.0):
			card.bump(count, now)
			return
	var live := 0
	for card: PickupCard in _cards:
		if not card.leaving:
			live += 1
	# Over the cap: the oldest card still up goes now.
	for card: PickupCard in _cards:
		if live < MAX_CARDS:
			break
		if not card.leaving:
			card.leave(0.18)
			live -= 1
	position = Vector2(MARGIN_LEFT, _bottom())
	var card := PickupCard.new()
	card.setup(id, count, now)
	add_child(card)
	_cards.append(card)
	# Off the list the moment it leaves the tree (faded out, or freed).
	card.tree_exiting.connect(func() -> void: _cards.erase(card))
	card.position = Vector2(0.0, _slot_y(0))
	card.enter()
	_relayout(0.0, true)


func _process(delta: float) -> void:
	# No cards: nothing to age, follow or slide.
	if _cards.is_empty():
		return
	var now := Time.get_ticks_msec()
	for card: PickupCard in _cards:
		if not card.leaving and now - card.touched_ms >= int(LIFETIME * 1000.0):
			card.leave(LEAVE)
	position = Vector2(MARGIN_LEFT, _bottom())
	_relayout(delta, false)


## The feed's bottom edge: just above the chat box.
func _bottom() -> float:
	var chat := get_parent().get_node_or_null(^"Chat") as Control if get_parent() != null else null
	if chat != null:
		return chat.get_global_rect().position.y - GAP
	return get_viewport_rect().size.y - 300.0


## Card [param from_newest] slots up from the bottom (0 = the newest).
func _slot_y(from_newest: int) -> float:
	return -float(from_newest + 1) * CARD_H - float(from_newest) * CARD_GAP


func _relayout(delta: float, snap_new: bool) -> void:
	var k := 0
	for i in range(_cards.size() - 1, -1, -1):
		var card := _cards[i]
		if not is_instance_valid(card):
			continue
		var target := _slot_y(k)
		if snap_new and k == 0:
			card.position.y = target
		else:
			card.position.y = lerpf(card.position.y, target, 1.0 - exp(-14.0 * delta)) if delta > 0.0 \
				else card.position.y
		k += 1


## Cards up right now, oldest first (smoke).
func card_rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for card: PickupCard in _cards:
		if is_instance_valid(card) and not card.leaving:
			out.append({"id": card.item_id, "count": card.count})
	return out


## One feed card: icon, "x3", the item's name, on the HUD card face.
class PickupCard extends Control:
	var item_id: StringName = &""
	var count := 0
	var touched_ms := 0
	var leaving := false
	var _icon: Texture2D
	var _name := ""
	var _font: Font
	var _body: Font
	var _bracket := HudPopup.BRACKET_FROM
	var _sheen := -1.0
	var _slide := 0.0
	var _tween: Tween

	func setup(id: StringName, n: int, now: int) -> void:
		item_id = id
		count = n
		touched_ms = now
		_icon = ItemDB.icon(id)
		_name = ItemDB.display_name(id)
		_font = UITheme.font_title()
		_body = UITheme.font_body()
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_fit()

	func _is_cash() -> bool:
		return item_id == GameState.CASH_ID

	func _count_text() -> String:
		return GameState.format_money(count) if _is_cash() else "x%d" % count

	func _name_text() -> String:
		return "" if _is_cash() else Loc.text(_name)

	func _fit() -> void:
		var w := PAD_X * 2.0 + ICON + ICON_GAP
		if _font != null:
			w += _font.get_string_size(_count_text(), HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
		var label := _name_text()
		if _body != null and not label.is_empty():
			w += COUNT_GAP + _body.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_SIZE).x
		size = Vector2(ceilf(w), CARD_H)
		pivot_offset = Vector2(0.0, CARD_H * 0.5)

	func enter() -> void:
		modulate.a = 0.0
		_slide = -(size.x + MARGIN_LEFT + 16.0)
		_tween = create_tween()
		_tween.tween_property(self, ^"modulate:a", 1.0, 0.12)
		_tween.parallel().tween_method(_set_slide, _slide, 0.0, ENTER)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_tween.parallel().tween_method(_set_bracket, HudPopup.BRACKET_FROM, HudPopup.BRACKET_TO, 0.32)\
			.set_delay(0.08).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_tween.parallel().tween_method(_set_sheen, 0.0, 1.0, 0.6)\
			.set_delay(0.1).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

	## The same item again: add it up, pop the card, start its time over.
	func bump(n: int, now: int) -> void:
		count += n
		touched_ms = now
		_fit()
		queue_redraw()
		Juicy.punch(self, 1.08, 0.24)

	func leave(seconds: float) -> void:
		if leaving:
			return
		leaving = true
		if _tween != null and _tween.is_valid():
			_tween.kill()
		_tween = create_tween()
		_tween.tween_property(self, ^"modulate:a", 0.0, seconds)
		_tween.parallel().tween_method(_set_slide, _slide, -24.0, seconds)\
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_tween.tween_callback(queue_free)

	func _set_slide(value: float) -> void:
		_slide = value
		position.x = value

	func _set_bracket(value: float) -> void:
		_bracket = value
		queue_redraw()

	func _set_sheen(value: float) -> void:
		_sheen = value
		queue_redraw()

	func _draw() -> void:
		var w := size.x
		var h := size.y
		HudPopup.paint_card(self, w, h)
		HudPopup.paint_sheen(self, w, h, _sheen)
		HudPopup.paint_brackets(self, w, h, _bracket, Color(UITheme.TEXT, 0.9), BRACKET_LEN)
		var x := PAD_X
		if _icon != null:
			var tex := _icon.get_size()
			var fit := ICON / maxf(1.0, maxf(tex.x, tex.y))
			var box := Rect2(Vector2(x, (h - tex.y * fit) * 0.5), tex * fit)
			draw_texture_rect(_icon, box, false)
		x += ICON + ICON_GAP
		if _font == null:
			return
		var base := h * 0.5 + (_font.get_ascent(FONT_SIZE) - _font.get_descent(FONT_SIZE)) * 0.5
		var tone := UITheme.MONEY if _is_cash() else UITheme.TEXT
		var line := _count_text()
		draw_string(_font, Vector2(x, base), line, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, tone)
		x += _font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x + COUNT_GAP
		var label := _name_text()
		if _body != null and not label.is_empty():
			draw_string(_body, Vector2(x, base), label, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_SIZE,
				UITheme.TEXT_DIM)
