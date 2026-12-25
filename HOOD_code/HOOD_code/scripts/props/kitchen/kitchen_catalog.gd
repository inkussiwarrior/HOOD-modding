class_name KitchenCatalog
extends RefCounted

## Static kitchen data: cookware interiors, the stove's burners, groups.
## Measurements are in the model's own space (from the KITCHEN GLBs).

const GROUP_STOVE := &"stove"
const GROUP_MICROWAVE := &"microwave"

## Item id -> the cooking space inside it. `center` / `size` are the free
## space of the bowl in model space; `lid` names the lid animation, if any.
const COOKWARE: Dictionary = {
	&"frying_pan": {
		"center": Vector3(0.0, 0.045, 0.0),
		"size": Vector3(0.24, 0.07, 0.24),
		"margin": 0.16,
		"label": "Pan",
	},
	&"stockpot": {
		"center": Vector3(0.0, 0.185, 0.0),
		"size": Vector3(0.32, 0.33, 0.32),
		"margin": 0.2,
		"label": "Pot",
		"lid": &"open",
	},
}

## Burner centres on the range_six grate (model space, grate top at 0.93).
const BURNERS: Array[Vector3] = [
	Vector3(-0.29, 0.93, -0.15), Vector3(0.0, 0.93, -0.15), Vector3(0.29, 0.93, -0.15),
	Vector3(-0.29, 0.93, 0.21), Vector3(0.0, 0.93, 0.21), Vector3(0.29, 0.93, 0.21),
]

## Shade a food reaches while it keeps cooking past its last stage.
const CHAR_SHADE := 1.0
## Sear colour along the browning (alpha = how much of it shows): raw,
## seared brown (a cooked steak sits near 0.42), charred (burnt near 0.86),
## charcoal. Fed to shaders/cook_browning.gdshader as `burn`.
const BROWNING: Array[Array] = [
	[0.0, Color(0.52, 0.29, 0.14, 0.0)],
	[0.42, Color(0.52, 0.29, 0.14, 0.72)],
	[0.86, Color(0.15, 0.1, 0.07, 0.92)],
	[1.0, Color(0.06, 0.05, 0.04, 1.0)],
]
const BROWNING_SHADER := preload("res://shaders/cook_browning.gdshader")


## Open or shut a door / lid / drawer with the model's own clip. Some KITCHEN
## clips are a full cycle (open at the half-way point, shut again at the end:
## microwave door, stockpot lid), [param cycle] plays just the right half.
## Others (stove flames, register drawer) open and hold: forward to open,
## backwards to shut. [param snap] jumps straight to the end pose.
static func play_toggle(anim: AnimationPlayer, clip: StringName, open: bool, cycle: bool,
		snap: bool = false, speed: float = 1.0) -> void:
	if anim == null or not anim.has_animation(clip):
		return
	var length := anim.get_animation(clip).length
	if cycle:
		var mid := length * 0.5
		if open:
			anim.play_section(clip, 0.0, mid, -1.0, speed)
		else:
			anim.play_section(clip, mid, length, -1.0, speed)
		if snap:
			anim.seek(mid if open else length, true)
		return
	if open:
		anim.play(clip, -1.0, speed)
	else:
		anim.play_backwards(clip)
	if snap:
		anim.seek(length if open else 0.0, true)


static func is_cookware(item_id: StringName) -> bool:
	return COOKWARE.has(item_id)


## Pocket food / scrap that snaps into an open microwave. Printers stay on
## racks; pans stay on the stove.
static func goes_in_microwave(item_id: StringName) -> bool:
	if is_cookware(item_id) or MoneyPrinterCatalog.is_printer(item_id):
		return false
	var item := ItemDB.get_item(item_id)
	return item != null and item.is_valid() and item.is_food()


## Microwave that owns [param node], walking up from a collider.
static func microwave_from_collider(node: Node) -> Node:
	var n := node
	while n != null:
		if n.is_in_group(GROUP_MICROWAVE):
			return n
		n = n.get_parent()
	return null


static func cookware_spec(item_id: StringName) -> Dictionary:
	return COOKWARE.get(item_id, {})


## Stove that owns [param node], walking up from a collider.
static func stove_from_collider(node: Node) -> Node:
	var n := node
	while n != null:
		if n.is_in_group(GROUP_STOVE):
			return n
		n = n.get_parent()
	return null


## Item the browning ends at for [param item]: its shade blended toward the
## next stage over [param progress] (0..1) of the cook time.
static func shade_for(item: ItemData, progress: float) -> float:
	if item == null:
		return 0.0
	var base := item.cook_shade
	var next := CHAR_SHADE
	if item.can_cook():
		var after := ItemDB.get_item(item.cook_into)
		if after != null:
			next = after.cook_shade
	return lerpf(base, maxf(base, next), clampf(progress, 0.0, 1.0))


## [param color] (straight from a texture) as the browning shader draws it.
static func browned(color: Color, shade: float) -> Color:
	var burn := shade_color(shade)
	var luma := color.r * 0.299 + color.g * 0.587 + color.b * 0.114
	var seared := Color(burn.r, burn.g, burn.b) * (0.55 + 0.9 * luma)
	var out := color.lerp(seared, burn.a)
	out.a = color.a
	return out


## Sear colour (alpha = strength) for a shade value ([constant BROWNING]).
static func shade_color(shade: float) -> Color:
	var s := clampf(shade, 0.0, 1.0)
	for i in range(1, BROWNING.size()):
		var hi: float = BROWNING[i][0]
		if s <= hi:
			var lo: float = BROWNING[i - 1][0]
			var t := (s - lo) / maxf(hi - lo, 0.0001)
			return (BROWNING[i - 1][1] as Color).lerp(BROWNING[i][1] as Color, t)
	return BROWNING[BROWNING.size() - 1][1]
