class_name SettingRows
extends RefCounted

## The Settings window's row kit ([code]settings_block.gd[/code]), shared with
## the other settings-style pages (HOST SESSION). A row is its name on the
## left and its control filling the rest; hovering a row (the mouse, or the
## pad focus's hidden hover, [PadNav]) lights its corner brackets
## ([Juicy.HoverBrackets]) and calls the row's describe callable, so the page's
## ABOUT panel ([method HubWindow._about_panel]) explains it. One instance per
## list of rows: it remembers which row is lit.

## Width of the name column.
const NAME_W := 164.0
const NAME_SIZE := 13
## Room between rows for each row's hover corners.
const GAP := 16
const PRESET_H := 34.0

var _hovered: Control
var _describe: Dictionary = {} ## row -> Callable
## A Container row's corner closing (0..1) and its tween: painted from the
## row's own draw, since a child [Juicy.HoverBrackets] would be laid out as a
## cell of the row (it pushed the row's name aside).
var _k: Dictionary = {} ## row -> float
var _tweens: Dictionary = {} ## row -> Tween


## An empty row named [param node_name] with its [param title] on the left
## (the look of the rows in [code]settings_block.tscn[/code]). Add the
## control after it.
static func row(title: String, node_name: String) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.name = node_name
	var l := Label.new()
	l.name = "L"
	l.text = title
	l.custom_minimum_size = Vector2(NAME_W, 0)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", NAME_SIZE)
	r.add_child(l)
	return r


## [param labels] as one row of equal toggle buttons in [param box], the
## picked one lit by [method light] (the look of [method HubWindow._tab_row]).
## Button i is named [param prefix] + ids[i] (labels[i] when [param ids] is
## empty) and calls [param on_pick] with i.
static func presets(box: HBoxContainer, labels: Array, prefix: String, on_pick: Callable,
		ids: Array = []) -> Array[Button]:
	for child: Node in box.get_children():
		box.remove_child(child)
		child.queue_free()
	box.add_theme_constant_override("separation", 4)
	var buttons: Array[Button] = []
	for i in labels.size():
		var b := Button.new()
		b.name = prefix + String(ids[i] if i < ids.size() else labels[i])
		b.text = String(labels[i])
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(0, PRESET_H)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_override("font", UITheme.font_title())
		b.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		b.pressed.connect(on_pick.bind(i))
		Juicy.attach(b)
		box.add_child(b)
		buttons.append(b)
	return buttons


## Lights button [param picked] (-1: none). [param locked] disables them all
## and the picked one still reads lit (a client sees the host's choice).
static func light(buttons: Array[Button], picked: int, locked: bool = false) -> void:
	for i in buttons.size():
		var b := buttons[i]
		var lit := i == picked
		b.set_pressed_no_signal(lit)
		b.disabled = locked
		b.add_theme_color_override("font_color", UITheme.ACCENT_BRIGHT if lit else UITheme.TEXT_DIM)
		if lit:
			b.add_theme_stylebox_override("disabled", UITheme.button_box(UITheme.ACCENT_DIM, UITheme.ACCENT))
			b.add_theme_color_override("font_disabled_color", UITheme.ACCENT_BRIGHT)
		else:
			b.remove_theme_stylebox_override("disabled")
			b.remove_theme_color_override("font_disabled_color")


## Hovering [param target] (or anything in it) lights its corner brackets and
## calls [param describe].
func hook(target: Control, describe: Callable) -> void:
	if target is Container:
		if not _k.has(target):
			_k[target] = 0.0
			target.draw.connect(func() -> void:
				Juicy.HoverBrackets.paint(target, Rect2(Vector2.ZERO, target.size), float(_k.get(target, 0.0))))
	elif target.get_node_or_null(^"HoverBrackets") == null:
		var marks := Juicy.HoverBrackets.new()
		marks.name = "HoverBrackets"
		target.add_child(marks, false, Node.INTERNAL_MODE_FRONT)
	target.mouse_filter = Control.MOUSE_FILTER_PASS
	_describe[target] = describe
	var show := select.bind(target)
	target.mouse_entered.connect(show)
	for child: Node in target.find_children("*", "Control", true, false):
		(child as Control).mouse_entered.connect(show)


## Lights [param target] (a hooked row) as if hovered and describes it.
func select(target: Control) -> void:
	if _hovered != null and is_instance_valid(_hovered) and _hovered != target:
		_mark(_hovered, 0.0)
	if _hovered != target:
		_mark(target, 1.0)
	_hovered = target
	refresh()


## Closes [param target]'s corners in (1) or lets them go (0), with the
## [Juicy.HoverBrackets] timing.
func _mark(target: Control, to: float) -> void:
	if not _k.has(target):
		var marks := target.get_node_or_null(^"HoverBrackets") as Juicy.HoverBrackets
		if marks != null:
			marks.animate(to)
		return
	var old: Tween = _tweens.get(target)
	if old != null and old.is_valid():
		old.kill()
	var from := float(_k[target])
	var tween := target.create_tween()
	var step := tween.tween_method(func(k: float) -> void:
		_k[target] = k
		target.queue_redraw(), from, to, 0.16 if to > from else 0.12)
	step.set_trans(Tween.TRANS_BACK if to > from else Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tweens[target] = tween


## Describes the lit row again (its text follows a choice).
func refresh() -> void:
	if _hovered == null or not is_instance_valid(_hovered):
		return
	var describe: Callable = _describe.get(_hovered, Callable())
	if describe.is_valid():
		describe.call()


func hovered() -> Control:
	return _hovered if _hovered != null and is_instance_valid(_hovered) else null
