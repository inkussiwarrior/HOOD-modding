class_name DurabilityBar
extends Control

## Thin wear bar along the bottom of an item cell ([InventorySlot],
## [HudHotIcon]) for armor that wears ([method ItemData.wears]). Green when
## new, through yellow to red as it runs out ([method color_for]). Drawn, no
## nodes or textures; hidden for everything else.

## Bar height and how far it sits in from the cell's sides and bottom.
const HEIGHT := 4.0
const TRACK := Color(0, 0, 0, 0.72)

var _share := 1.0


## Lays the bar along the bottom of [param cell], [param inset] px in.
static func make(cell: Control, inset: float) -> DurabilityBar:
	var bar := DurabilityBar.new()
	bar.name = "Wear"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bar.offset_left = inset
	bar.offset_right = -inset
	bar.offset_bottom = -inset + 2.0
	bar.offset_top = bar.offset_bottom - HEIGHT
	bar.visible = false
	cell.add_child(bar)
	return bar


## Green at 1, [constant UITheme.WARN] at half, [constant UITheme.ERROR] near 0.
static func color_for(share: float) -> Color:
	var s := clampf(share, 0.0, 1.0)
	if s >= 0.5:
		return UITheme.WARN.lerp(UITheme.GOOD, (s - 0.5) * 2.0)
	return UITheme.ERROR.lerp(UITheme.WARN, s * 2.0)


## Shows [param share] (0-1) for [param item], or hides when it does not wear.
func show_for(item: ItemData, share: float) -> void:
	var on := item != null and item.wears()
	visible = on
	if on and not is_equal_approx(share, _share):
		_share = clampf(share, 0.0, 1.0)
		queue_redraw()


func share() -> float:
	return _share if visible else 1.0


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), TRACK)
	var w := roundf(maxf(size.x - 2.0, 0.0) * _share)
	if w >= 1.0:
		draw_rect(Rect2(Vector2(1, 1), Vector2(w, maxf(size.y - 2.0, 1.0))), color_for(_share))
