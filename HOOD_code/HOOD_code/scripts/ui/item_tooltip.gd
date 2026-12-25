class_name ItemTooltip
extends PanelContainer

## Instant hover card for inventory slots. Lives on the toast layer so it sits
## above every window and never steals the mouse.

const OFFSET := Vector2(18, 20)
const EDGE := 8.0
const WIDTH := 220.0

var _title: Label
var _body: Label
## Drills: "Uses left: 1 / 2" for the one hovered ([method ItemData.uses_line]).
var _uses: Label
## Food and drinks: what one unit restores ([method ItemData.restore_line]).
var _effect: Label
var _worth: Label
var _item_id: StringName = &""


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 80
	visible = false
	custom_minimum_size.x = WIDTH
	add_theme_stylebox_override("panel", UITheme.tooltip_style())

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 4)
	add_child(box)

	_title = UITheme.make_label("", UITheme.FONT_MD, UITheme.ACCENT, true)
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_title)

	_body = UITheme.make_label("", UITheme.FONT_SM, UITheme.TEXT)
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_body)

	_uses = UITheme.make_label("", UITheme.FONT_SM, UITheme.TEXT)
	_uses.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_uses)

	_effect = UITheme.make_label("", UITheme.FONT_SM, UITheme.GOOD)
	_effect.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_effect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_effect)

	_worth = UITheme.make_label("", UITheme.FONT_SM, UITheme.TEXT_DIM)
	_worth.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_worth)

	set_process(false)


## [param row]: the slot row hovered (bag, storage), for per-unit state such
## as a drill's uses left; empty = a fresh one.
func present(item: ItemData, amount: int = 1, row: Dictionary = {}) -> void:
	if item == null:
		dismiss()
		return
	var same := visible and _item_id == item.id
	_item_id = item.id
	_title.text = item.display_name
	_body.text = item.description
	_body.visible = not item.description.is_empty()
	_uses.text = item.uses_line(row)
	_uses.visible = not _uses.text.is_empty()
	_effect.text = item.restore_line()
	_effect.visible = not _effect.text.is_empty()
	_worth.text = ""
	_worth.visible = false
	if item.is_armor():
		var pct := int(round(item.damage_reduction * 100.0))
		if pct > 0:
			_worth.text = "-%d%% damage. Frees a pocket." % pct
		else:
			_worth.text = "Frees a pocket."
		_worth.visible = true
	elif item.is_weapon():
		var extra := "%d dmg  ·  %.1fm" % [int(item.damage), item.attack_range]
		if item.is_gun() and item.ammo_item_id != &"":
			extra += "  ·  ammo %s" % ItemDB.display_name(item.ammo_item_id)
		_worth.text = extra
		_worth.visible = true
	elif not FoodBuffs.of_item(item.id).is_empty():
		_worth.text = "  ·  ".join(FoodBuffs.describe(item.id))
		_worth.visible = true
	_fit()
	_follow_mouse()
	if same:
		return
	set_process(true)
	Juicy.pop_tip(self)


## Sizes the card to its lines. A wrapped Label measures its height at its
## own current width, and one never laid out (the first hover, a line hidden
## until now) is 0 wide: every word on its own line, a screen-tall card that
## [method Control.reset_size] then keeps. Every line gets the card's inner
## width first, so the measure is the drawn layout and the card shrinks back
## after a longer item. The one-line stats (uses, damage) may widen the card.
func _fit() -> void:
	var inner := WIDTH - get_theme_stylebox(&"panel").get_minimum_size().x
	for line: Label in [_uses, _worth]:
		if line.visible:
			inner = maxf(inner, line.get_minimum_size().x)
	for line: Label in [_title, _body, _effect]:
		line.size = Vector2(inner, 0.0)
		line.update_minimum_size()
	reset_size()


func dismiss() -> void:
	_item_id = &""
	visible = false
	set_process(false)
	Juicy.reset(self)


func _process(_delta: float) -> void:
	_follow_mouse()


func _follow_mouse() -> void:
	var mouse := get_global_mouse_position()
	var pos := mouse + OFFSET
	var vp := get_viewport_rect().size
	var tip := size
	if tip.x < 8.0:
		tip.x = WIDTH
	if pos.x + tip.x > vp.x - EDGE:
		pos.x = mouse.x - tip.x - 12.0
	if pos.y + tip.y > vp.y - EDGE:
		pos.y = vp.y - tip.y - EDGE
	pos.x = maxf(pos.x, EDGE)
	pos.y = maxf(pos.y, EDGE)
	global_position = pos
