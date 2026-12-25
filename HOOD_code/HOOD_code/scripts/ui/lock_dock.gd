class_name LockDock
extends Control

## What the lock games show over their 3D lock: how many pins / zones / bars
## are set ("2 / 6", big) with one short status word right under the lock
## ([method follow] / [method place_under]), and the keys as small HUD keycap
## chips ([method InputHints.make_chip]: [D] Turn, [SPACE] Stop) low at the
## bottom centre, clear of the lock. Fills its parent; ignores the mouse.

const COUNT_SIZE := 30
const STATUS_SIZE := 16
## HUD chip size (the bottom-right InputHints stack uses the same).
const CHIP_SIZE := 12
## Gap under the lock's projected bottom, and the keys' gap off the bottom.
const LOCK_GAP := 14.0
const KEYS_MARGIN := 26.0
## The lock games a snapped pick reaches ([method pick_broke]).
const GAMES: Array[StringName] = [&"lockpick", &"atm_breach", &"car_lockpick"]
## Status when the last pick snaps; the game holds it this long, then closes.
const OUT_OF_PICKS := "Out of lockpicks"
const OUT_HOLD := 1.0

var _stack: VBoxContainer
var _count: Label
var _status: Label
var _keys: HBoxContainer
var _keys_sig := ""
var _shown_done := -1
## Bare keycap pinned on the lock ([method pin_key]).
var _pin: Control
var _pin_key := ""
## The pinned key was lit green last frame ([method pin_key]).
var _pin_lit := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stack = VBoxContainer.new()
	_stack.name = "Stack"
	_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stack.alignment = BoxContainer.ALIGNMENT_CENTER
	_stack.add_theme_constant_override("separation", 2)
	add_child(_stack)
	_count = UITheme.make_label("", COUNT_SIZE, UITheme.TEXT, true)
	_count.name = "Count"
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_count.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_count.add_theme_constant_override("outline_size", 6)
	_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stack.add_child(_count)
	_status = UITheme.make_label("", STATUS_SIZE, UITheme.TEXT, true)
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_status.add_theme_constant_override("outline_size", 4)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stack.add_child(_status)
	_keys = HBoxContainer.new()
	_keys.name = "Keys"
	_keys.alignment = BoxContainer.ALIGNMENT_CENTER
	_keys.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_keys.add_theme_constant_override("separation", 6)
	add_child(_keys)
	_keys.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE,
		int(KEYS_MARGIN))
	_keys.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_keys.grow_vertical = Control.GROW_DIRECTION_BEGIN


## "done / total"; a step up punches the number. A negative [param done]
## hides the counter.
func set_count(done: int, total: int) -> void:
	_count.visible = done >= 0
	if done < 0:
		return
	_count.text = "%d / %d" % [done, total]
	if done > _shown_done and _shown_done >= 0:
		_count.pivot_offset = _count.size * 0.5
		Juicy.punch(_count, 1.25, 0.24)
	_shown_done = done


## Freeze the counter on a word (OPEN) in [param color].
func set_count_text(text: String, color: Color = UITheme.TEXT) -> void:
	_count.visible = true
	_count.text = text
	_count.add_theme_color_override("font_color", color)
	_count.pivot_offset = _count.size * 0.5
	Juicy.punch(_count, 1.3, 0.3)


## Back to a fresh lock: white counter, no status.
func reset() -> void:
	_shown_done = -1
	_count.add_theme_color_override("font_color", UITheme.TEXT)
	set_status("")


## One short word under the counter ("Binding", "Snapped"); "" hides it.
func set_status(text: String, color: Color = UITheme.TEXT) -> void:
	_status.text = text
	_status.visible = not text.is_empty()
	_status.add_theme_color_override("font_color", color)


## [code][[action_or_key, word], ...][/code], drawn as keycap chips in a row.
func set_keys(rows: Array) -> void:
	var sig := var_to_str(rows)
	if sig == _keys_sig:
		return
	_keys_sig = sig
	for child: Node in _keys.get_children():
		_keys.remove_child(child)
		child.queue_free()
	for row: Array in rows:
		var chip := InputHints.make_chip(String(row[0]), String(row[1]), CHIP_SIZE)
		chip.modulate.a = 0.85
		_keys.add_child(chip)


## Puts the counter's top-centre at [param point] (this control's space).
func place_under(point: Vector2) -> void:
	var box := _stack.get_combined_minimum_size()
	_stack.size = box
	_stack.position = (point - Vector2(box.x * 0.5, 0.0)).round()


## A bare keycap ([param key]: an action or a literal) centred on
## [param rig]'s rig-space point [param at], at [param alpha]; 0 hides it.
## The door game pins its turn key beside the turn arrow this way.
## [param lit] (0..1) tints it [constant UITheme.GOOD] green, with a punch
## as it lights: the door game's "turn now".
func pin_key(key: String, rig: LockRig, at: Vector3, alpha: float, lit: float = 0.0) -> void:
	if _pin == null or _pin_key != key:
		if _pin != null:
			_pin.queue_free()
		_pin = InputHints.make_keycap(key, CHIP_SIZE)
		_pin.name = "PinKey"
		_pin_key = key
		add_child(_pin)
	_pin.visible = alpha > 0.01 and rig != null and is_instance_valid(rig) and rig.is_inside_tree() \
			and rig.camera() != null
	if not _pin.visible:
		_pin_lit = false
		return
	var tint := Color.WHITE.lerp(UITheme.GOOD.lightened(0.15), clampf(lit, 0.0, 1.0))
	tint.a = alpha
	_pin.modulate = tint
	if lit > 0.5 and not _pin_lit:
		Juicy.punch(_pin, 1.22, 0.24)
	_pin_lit = lit > 0.5
	var placed := WorldWaypointLayer.project(rig.camera(), rig.to_global(at), size, 0.0)
	var box := _pin.get_combined_minimum_size()
	_pin.size = box
	_pin.position = ((placed.get("point", size * 0.5) as Vector2) - box * 0.5).round()


## The server snapped one of this peer's picks, [param left] remain. The
## strip beside the lock already drops it ([method LockRig.watch_stock]); the
## last one ends the open lock game on [constant OUT_OF_PICKS].
static func pick_broke(left: int) -> void:
	if left > 0:
		return
	for id: StringName in GAMES:
		var game := UIManager.find_window(id)
		if game != null and game.is_open and game.has_method(&"out_of_picks"):
			game.call(&"out_of_picks")
			return
	UIManager.toast(OUT_OF_PICKS, UIManager.ToastKind.WARN, 2.0)


## Hangs the counter just under [param rig]'s lock, projected from the 3D
## view into this full-res layer.
func follow(rig: LockRig) -> void:
	if rig == null or not is_instance_valid(rig) or not rig.is_inside_tree():
		return
	var cam := rig.camera()
	if cam == null:
		return
	var placed := WorldWaypointLayer.project(cam, rig.dock_point(), size, 0.0)
	place_under(placed.get("point", size * 0.5) as Vector2 + Vector2(0.0, LOCK_GAP))
