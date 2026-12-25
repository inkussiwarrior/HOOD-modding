class_name Juicy
extends RefCounted

## Shared UI animation vocabulary. Every button, window and slot in the game
## routes through here so the feel stays consistent and is tunable from one
## place.
##
## Hover  -> buttons ([method attach]): a small scale-up with corner brackets.
##           Menu rows and slots ([method hover]): a 5 degree wobble, elastic settle.
## Press  -> a short downward bounce with a squash, springing back up.
## Open   -> pop in from small with a slight overshoot.
## Close  -> pop out downwards, then hide.

const HOVER_DEGREES := 5.0
const HOVER_SCALE := 1.045
## Window buttons on hover (with corner brackets, no wobble).
const BUTTON_HOVER_SCALE := 1.035
const ICON_HOVER_SCALE := 1.18
const PRESS_SQUASH := 0.92

const META_TWEEN := &"_juicy_tween"
## Entry and exit fades run on their own tween, apart from [constant META_TWEEN]:
## a hover or press that lands mid-unfold replaces only the scale tween, so the
## fade still reaches full (it used to strand the tile under the mouse half
## see-through, e.g. SOLO and the first save slot after a click on the left).
const META_FADE := &"_juicy_fade"
## Set true on an attached button to skip its press squash and click (a locked
## [HubTile] answers the press with its own deny shake instead).
const META_NO_PRESS := &"_juicy_no_press"
## Set true on a control to keep [method hover]'s scale pop but drop its tilt
## wobble (the title screen's PLAY..QUIT rows). Everything else still tilts.
const META_NO_TILT := &"_juicy_no_tilt"


static func enabled() -> bool:
	# GameConfig may not exist yet while the editor loads scripts.
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null or loop.root == null:
		return true
	var cfg := loop.root.get_node_or_null(^"GameConfig")
	return cfg == null or cfg.ui_juice_enabled


static func _center_pivot(c: Control) -> void:
	c.pivot_offset = c.size * 0.5


static func _kill(c: Control, meta: StringName = META_TWEEN) -> void:
	if not c.has_meta(meta):
		return
	var t := c.get_meta(meta) as Tween
	if t != null and t.is_valid():
		t.kill()


static func _fresh(c: Control) -> Tween:
	_kill(c)
	var t := c.create_tween()
	t.set_parallel(false)
	c.set_meta(META_TWEEN, t)
	return t


## Kills both tweens and starts a fresh entry / exit one under [constant META_FADE].
static func _fresh_fade(c: Control) -> Tween:
	_kill(c)
	_kill(c, META_FADE)
	var t := c.create_tween()
	t.set_parallel(true)
	c.set_meta(META_FADE, t)
	return t


static func reset(c: Control) -> void:
	_kill(c)
	_kill(c, META_FADE)
	c.rotation = 0.0
	c.scale = Vector2.ONE


# --------------------------------------------------------------------------
# Building blocks
# --------------------------------------------------------------------------

## The signature hover wobble: right 5 degrees, left 5 degrees, elastic to zero.
## A control with [constant META_NO_TILT] only gets the scale pop.
static func hover(c: Control) -> void:
	if not enabled():
		return
	_center_pivot(c)
	var t := _fresh(c)
	t.set_parallel(true)
	t.tween_property(c, ^"scale", Vector2.ONE * HOVER_SCALE, 0.12)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if c.get_meta(META_NO_TILT, false):
		c.rotation = 0.0
		return
	var rad := deg_to_rad(HOVER_DEGREES)
	t.tween_property(c, ^"rotation", rad, 0.08).set_trans(Tween.TRANS_SINE)
	t.set_parallel(false)
	t.tween_property(c, ^"rotation", -rad, 0.11).set_trans(Tween.TRANS_SINE)
	t.tween_property(c, ^"rotation", 0.0, 0.30)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


static func unhover(c: Control) -> void:
	if not enabled():
		c.rotation = 0.0
		c.scale = Vector2.ONE
		return
	_center_pivot(c)
	var t := _fresh(c)
	t.set_parallel(true)
	t.tween_property(c, ^"scale", Vector2.ONE, 0.16)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(c, ^"rotation", 0.0, 0.16)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


## Item icon pop used by inventory slots. Stays scaled until [method unhover_icon].
static func hover_icon(c: Control) -> void:
	if c == null:
		return
	_center_pivot(c)
	if not enabled():
		c.scale = Vector2.ONE * ICON_HOVER_SCALE
		return
	var t := _fresh(c)
	t.tween_property(c, ^"scale", Vector2.ONE * ICON_HOVER_SCALE, 0.14)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


static func unhover_icon(c: Control) -> void:
	if c == null:
		return
	_center_pivot(c)
	if not enabled():
		c.scale = Vector2.ONE
		return
	var t := _fresh(c)
	t.tween_property(c, ^"scale", Vector2.ONE, 0.12)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Downward bounce used on click. Scale only - moving `position` inside a
## container shifts the hit rect, so a mouse-up can miss and never emit pressed.
static func press(c: Control) -> void:
	if not enabled():
		return
	_center_pivot(c)
	var t := _fresh(c)
	t.tween_property(c, ^"scale", Vector2(1.04, PRESS_SQUASH), 0.06)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(c, ^"scale", Vector2.ONE, 0.28)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


## Quick attention pop, e.g. when a counter changes.
static func punch(c: Control, amount: float = 1.18, duration: float = 0.26) -> void:
	if not enabled():
		return
	_center_pivot(c)
	var t := _fresh(c)
	t.tween_property(c, ^"scale", Vector2.ONE * amount, duration * 0.28)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(c, ^"scale", Vector2.ONE, duration * 0.72)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


static func shake(c: Control, pixels: float = 6.0, duration: float = 0.3) -> void:
	if not enabled():
		return
	var base: Vector2 = c.position
	var t := _fresh(c)
	var steps := 6
	for i in steps:
		var falloff := 1.0 - float(i) / float(steps)
		var dir := 1.0 if i % 2 == 0 else -1.0
		t.tween_property(c, ^"position", base + Vector2(pixels * dir * falloff, 0.0),
			duration / steps).set_trans(Tween.TRANS_SINE)
	t.tween_property(c, ^"position", base, duration / steps).set_trans(Tween.TRANS_SINE)


# --------------------------------------------------------------------------
# Windows
# --------------------------------------------------------------------------

## Instant tooltip pop: small to full with a short overshoot. No delay.
static func pop_tip(c: Control) -> void:
	c.visible = true
	c.pivot_offset = Vector2.ZERO
	if not enabled():
		c.scale = Vector2.ONE
		c.modulate.a = 1.0
		return
	c.scale = Vector2(0.72, 0.72)
	c.modulate.a = 0.0
	_fresh_fade(c).tween_property(c, ^"modulate:a", 1.0, 0.06)
	_fresh(c).tween_property(c, ^"scale", Vector2.ONE, 0.14)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


static func pop_in(c: Control, rest_rotation: float = 0.0) -> void:
	c.visible = true
	_center_pivot(c)
	if not enabled():
		c.scale = Vector2.ONE
		c.modulate.a = 1.0
		c.rotation = rest_rotation
		return
	c.scale = Vector2(0.82, 0.82)
	c.modulate.a = 0.0
	c.rotation = rest_rotation + deg_to_rad(-1.6)
	_fresh_fade(c).tween_property(c, ^"modulate:a", 1.0, 0.12)
	var t := _fresh(c)
	t.set_parallel(true)
	t.tween_property(c, ^"scale", Vector2.ONE, 0.34)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(c, ^"rotation", rest_rotation, 0.34)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Unfolds vertically from the middle line, same motion as the HUD objective
## card ([HudPopup]). Game windows open with this.
static func unfold_in(c: Control) -> void:
	c.visible = true
	_center_pivot(c)
	c.rotation = 0.0
	if not enabled():
		c.scale = Vector2.ONE
		c.modulate.a = 1.0
		return
	c.scale = Vector2(1.0, 0.08)
	c.modulate.a = 0.0
	_fresh_fade(c).tween_property(c, ^"modulate:a", 1.0, 0.12)
	_fresh(c).tween_property(c, ^"scale", Vector2.ONE, 0.24)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Folds back to the middle line. Returns the tween so callers can await it.
static func unfold_out(c: Control) -> Tween:
	_center_pivot(c)
	if not enabled():
		return null
	var t := _fresh_fade(c)
	t.tween_property(c, ^"modulate:a", 0.0, 0.22)
	t.tween_property(c, ^"scale", Vector2(1.0, 0.08), 0.22)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	return t


## Returns the tween so callers can await it before freeing the control.
static func pop_out(c: Control, hide_after: bool = true) -> Tween:
	_center_pivot(c)
	if not enabled():
		if hide_after:
			c.visible = false
		return null
	var t := _fresh_fade(c)
	t.tween_property(c, ^"scale", Vector2(0.86, 0.86), 0.16)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	t.tween_property(c, ^"modulate:a", 0.0, 0.16)
	t.tween_property(c, ^"rotation", deg_to_rad(2.0), 0.16)
	if hide_after:
		t.set_parallel(false)
		t.tween_callback(func() -> void:
			c.visible = false
			c.scale = Vector2.ONE
			c.rotation = 0.0
			c.modulate.a = 1.0)
	return t


# --------------------------------------------------------------------------
# Auto-wiring
# --------------------------------------------------------------------------

## Window buttons: hovering scales the button up a touch and closes white
## corner brackets in around it (no wobble). Press keeps the squash bounce.
static func attach(button: BaseButton, sound: bool = true) -> void:
	if button.has_meta(&"_juicy_attached"):
		return
	button.set_meta(&"_juicy_attached", true)
	var marks := HoverBrackets.new()
	marks.name = "HoverBrackets"
	button.add_child(marks, false, Node.INTERNAL_MODE_FRONT)
	button.mouse_entered.connect(func() -> void:
		if button.disabled:
			return
		hover_button(button, marks)
		if sound:
			_play(&"ui_menu_hover", -16.0))
	button.mouse_exited.connect(func() -> void: unhover_button(button, marks))
	button.button_down.connect(func() -> void:
		if button.get_meta(META_NO_PRESS, false):
			return
		press(button)
		if sound:
			_play(&"ui_menu_click", -12.0))
	button.focus_entered.connect(func() -> void:
		if not button.disabled:
			hover_button(button, marks))
	button.focus_exited.connect(func() -> void: unhover_button(button, marks))
	button.tree_exiting.connect(func() -> void:
		_kill(button)
		_kill(button, META_FADE))


static func hover_button(c: Control, marks: HoverBrackets) -> void:
	_center_pivot(c)
	if not enabled():
		marks.show_at(1.0)
		return
	c.rotation = 0.0
	var t := _fresh(c)
	t.tween_property(c, ^"scale", Vector2.ONE * BUTTON_HOVER_SCALE, 0.12)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	marks.animate(1.0)


static func unhover_button(c: Control, marks: HoverBrackets) -> void:
	_center_pivot(c)
	if not enabled():
		c.scale = Vector2.ONE
		marks.show_at(0.0)
		return
	var t := _fresh(c)
	t.tween_property(c, ^"scale", Vector2.ONE, 0.14)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	marks.animate(0.0)


## White L corners drawn round a hovered button; they slide in from a little
## outside and fade up, and pull back out on leave.
class HoverBrackets extends Control:
	const LENGTH := 8.0
	const WIDTH := 2.0
	const FROM := 7.0
	const TO := 2.0
	## Bracket tint (window buttons: white; the HUD WANTED meter: red).
	var color := Color(1, 1, 1)
	## Arm length and thickness (the title menu uses chunkier corners).
	var arm := LENGTH
	var thickness := WIDTH
	var _k := 0.0
	var _tween: Tween

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		visible = false

	func animate(to: float) -> void:
		if _tween != null and _tween.is_valid():
			_tween.kill()
		visible = true
		_tween = create_tween()
		_tween.tween_method(show_at, _k, to, 0.16 if to > _k else 0.12)\
			.set_trans(Tween.TRANS_BACK if to > _k else Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	func show_at(k: float) -> void:
		_k = k
		visible = k > 0.01
		queue_redraw()

	func _draw() -> void:
		paint(self, Rect2(Vector2.ZERO, size), _k, color, arm, thickness)

	## The corners round [param r] on [param ci] at closing [param k] (0..1).
	## A Container cannot hold one as a child (it would lay it out as a cell),
	## so [SettingRows] paints its rows' corners with this from their draw.
	static func paint(ci: CanvasItem, r: Rect2, k: float, tint := Color(1, 1, 1),
			arm_len := LENGTH, width := WIDTH) -> void:
		if k <= 0.01:
			return
		var o := lerpf(FROM, TO, k)
		var c := Color(tint, tint.a * clampf(k, 0.0, 1.0))
		var l := arm_len * lerpf(0.6, 1.0, k)
		var x0 := r.position.x - o
		var y0 := r.position.y - o
		var x1 := r.end.x + o
		var y1 := r.end.y + o
		ci.draw_rect(Rect2(x0, y0, l, width), c)
		ci.draw_rect(Rect2(x0, y0, width, l), c)
		ci.draw_rect(Rect2(x1 - l, y0, l, width), c)
		ci.draw_rect(Rect2(x1 - width, y0, width, l), c)
		ci.draw_rect(Rect2(x0, y1 - width, l, width), c)
		ci.draw_rect(Rect2(x0, y1 - l, width, l), c)
		ci.draw_rect(Rect2(x1 - l, y1 - width, l, width), c)
		ci.draw_rect(Rect2(x1 - width, y1 - l, width, l), c)


static func _play(id: StringName, volume: float) -> void:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null or loop.root == null:
		return
	var sfx := loop.root.get_node_or_null(^"Sfx")
	if sfx != null:
		sfx.play_ui(id, volume)
