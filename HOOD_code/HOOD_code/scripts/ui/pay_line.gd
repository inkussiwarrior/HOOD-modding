class_name PayLine
extends HBoxContainer

## How a checkout gets paid, right under its total. At a card seller
## ([CardSellers]) a small card glyph and the split ("$12 cash + $88 card",
## or "Card OK" while the pocket covers it); at a cash-only seller
## "Cash only" while the pocket is short. [method show_for] with the total.
## The host splits the same way ([method GameState.try_pay]).

const GLYPH_SIZE := Vector2(18, 12)
const INK := Color(0.07, 0.07, 0.07)

var _glyph: _CardGlyph
var _label: Label


func _init(font_size: int = 13) -> void:
	alignment = BoxContainer.ALIGNMENT_END
	add_theme_constant_override("separation", 6)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glyph = _CardGlyph.new()
	_glyph.custom_minimum_size = GLYPH_SIZE
	_glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_glyph)
	_label = UITheme.make_label("", font_size, UITheme.TEXT_DIM)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_label)
	visible = false


## Shows how [param amount] gets paid at [param seller] by [param player]
## (the local player when null). Hidden at a cash-only seller the pocket covers.
func show_for(amount: int, seller: StringName, player: Player = null) -> void:
	if CardSellers.takes_card(seller):
		var split := GameState.pay_split_text(amount, seller, player)
		_show(true, split if split != "" else "Card OK", UITheme.MONEY if split != "" else UITheme.TEXT_MUTED)
	elif amount > 0 and GameState.cash_count(player) < amount:
		_show(false, "Cash only", UITheme.ERROR)
	else:
		visible = false


func text() -> String:
	return _label.text if visible else ""


func _show(card: bool, words: String, color: Color) -> void:
	_glyph.visible = card
	_glyph.tint = color if color != UITheme.TEXT_MUTED else UITheme.TEXT_DIM
	_glyph.queue_redraw()
	_label.text = words
	_label.add_theme_color_override("font_color", color)
	visible = true


class _CardGlyph extends Control:
	var tint := UITheme.TEXT_DIM

	func _draw() -> void:
		HubTile.paint_glyph(self, &"card", size * 0.5, size.x * 0.5, tint, PayLine.INK)
