class_name HudBuffs
extends Control

## Row of running snack / drink buffs over the health bar: a tag per buff
## ([constant FoodBuffs.KINDS] label and colour) with the seconds left and a
## bar that drains. Hidden while nothing runs.

const CHIP_H := 16.0
const CHIP_GAP := 6.0
const PAD_X := 6.0

var _font: Font


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(0.0, CHIP_H)
	_font = UITheme.font_title()
	visible = false


func _process(_delta: float) -> void:
	var on := not _buffs().is_empty()
	if on != visible:
		visible = on
	if on:
		queue_redraw()


func _buffs() -> Dictionary:
	var player := UIManager.local_player as Player
	if player == null or player.buffs == null:
		return {}
	return player.buffs.active()


func _draw() -> void:
	var x := 0.0
	var size_px := 11
	var buffs := _buffs()
	for kind: StringName in buffs:
		var row: Dictionary = buffs[kind]
		var look: Dictionary = FoodBuffs.KINDS.get(kind, {})
		var color: Color = look.get("color", UITheme.ACCENT)
		var text := "%s %ds" % [Loc.text(String(look.get("label", String(kind).to_upper()))), ceili(float(row["left"]))]
		var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x + PAD_X * 2.0
		var box := Rect2(x, 0.0, w, CHIP_H)
		draw_rect(box, Color(0.0, 0.0, 0.0, 0.55))
		var left := clampf(float(row["left"]) / maxf(float(row["seconds"]), 0.01), 0.0, 1.0)
		draw_rect(Rect2(x, CHIP_H - 3.0, w * left, 3.0), color)
		draw_rect(box, Color(color, 0.7), false, 1.0)
		draw_string(_font, Vector2(x + PAD_X, CHIP_H - 5.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, color)
		x += w + CHIP_GAP
