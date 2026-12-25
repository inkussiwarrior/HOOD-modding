class_name InputHints
extends VBoxContainer

## Bottom-right stack of key prompts: vehicle exit, build keys, billiards,
## wiring, carry, held-item actions. Every system publishes its rows under its
## own source id; the box shows the highest-priority source so prompts never
## overlap and always look the same.
##
## A row is `[key, action]`. `key` is an input action name (drawn as the
## player's current binding), a literal such as "LMB", "Hold LMB" or "WASD",
## or "" for a plain status line.
##
## On a controller ([member pad_mode], set by [Pad]) every keycap draws the
## Xbox button for its action instead ([PadGlyph]); literals map through
## [constant PAD_LITERALS] (gameplay) or [constant CURSOR_LITERALS] (while the
## pad drives the mouse cursor, where LMB is A). Every keycap made by
## [method make_keycap] redraws in place when the device changes.

const CHIP_ALPHA := 0.55
const KEY_ALPHA := 0.88
const MARGIN := Vector2(24.0, 24.0)
const WIDTH := 460.0
## A row whose action text is this prefix plus a [method HubTile.paint_glyph]
## name shows the glyph instead of words ([method make_chip]).
const GLYPH_PREFIX := "glyph:"
## The build mode key's row: [B] and a little excavator, no "Build Menu".
const BUILD_GLYPH := "glyph:excavator"
## Every keycap from [method make_keycap] is in this group, to redraw on a
## device switch ([method set_mode]).
const KEYCAP_GROUP := &"input_keycap"
## Every [method key_line], to rebuild in a new language ([method relocalize]).
const KEY_LINE_GROUP := &"input_key_line"
## Literal keys in prompts -> the action whose controller button they mean
## during play. "WHEEL" is the bumper pair, "MOUSE" / "WASD" whole sticks.
const PAD_LITERALS := {
	"LMB": "use_item", "RMB": "alt_use_item", "MMB": "ping", "SPACE": "jump",
	"SHIFT": "sprint", "CTRL": "crouch", "E": "interact", "F": "drag_body", "R": "reload",
	"G": "drop_item", "Q": "toggle_phone", "TAB": "toggle_inventory", "B": "toggle_build",
	"X": "holster_weapon", "M": "toggle_map", "ESC": "ui_pause", "ESCAPE": "ui_pause",
	"ENTER": "toggle_chat", "D": "use_item",
	"WHEEL": [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER],
	"MOUSE": [-JOY_AXIS_RIGHT_X - 1], "WASD": [-JOY_AXIS_LEFT_X - 1],
}
## Literal keys while the pad is in a menu (focus navigation in windows, the
## cursor at tables): the mouse buttons are A / X / R3, the wheel the right
## stick, Escape B. A / B / X / Y / RT name the pad's own buttons (pad-only
## lines such as the inventory footer).
const CURSOR_LITERALS := {
	"LMB": [JOY_BUTTON_A], "RMB": [JOY_BUTTON_X], "MMB": [JOY_BUTTON_RIGHT_STICK],
	"SPACE": [JOY_BUTTON_A], "ENTER": [JOY_BUTTON_A], "DRAG": [JOY_BUTTON_A],
	"ESC": [JOY_BUTTON_B], "ESCAPE": [JOY_BUTTON_B],
	"WHEEL": [-JOY_AXIS_RIGHT_X - 1], "MOUSE": [-JOY_AXIS_LEFT_X - 1], "WASD": [-JOY_AXIS_LEFT_X - 1],
	"A": [JOY_BUTTON_A], "B": [JOY_BUTTON_B], "X": [JOY_BUTTON_X], "Y": [JOY_BUTTON_Y],
	"RT": [{"axis": JOY_AXIS_TRIGGER_RIGHT, "dir": 1}],
	# The whole D-pad, no way lit (the map's pin hop).
	"DPAD": [{"dpad": true, "button": JOY_BUTTON_INVALID}],
}
## Mouse-only keys: their key line pair ("[DRAG] Pan") hides under focus
## navigation, where focus moves and lists scroll by themselves.
const NAV_HIDDEN: Array[String] = ["DRAG", "WHEEL"] # NO_TRANSLATE

## The controller is the device in use ([Pad]).
static var pad_mode := false
## The pad is in a menu right now ([method Pad.menu_active]).
static var cursor_mode := false
## The pad moves focus in a window ([method Pad.nav_active]): no drag, no
## wheel, so key line pairs for [constant NAV_HIDDEN] keys hide.
static var nav_mode := false

static var _sources: Dictionary = {}
## Bumped whenever a source really changes; each box rebuilds only then.
static var _revision := 0
## Bumped by [method relocalize]: boxes rebuild their rows once.
static var _locale_rev := 0

## Hidden by the HUD while the death recap or a full-screen window is up.
var suppressed: bool = false:
	set(value):
		suppressed = value
		_sync_visible()

var _shown_rev := -1
var _shown: Dictionary = {}
var _locale_seen := 0
var _has_rows: bool = false


## Replace [param id]'s rows. Higher [param priority] wins the box.
static func publish(id: StringName, rows: Array, title: String = "",
		tone: Color = UIThemeClassic.TEXT, priority: int = 0) -> void:
	if rows.is_empty() and title.is_empty():
		clear(id)
		return
	var entry := {"rows": rows, "title": title, "tone": tone, "priority": priority}
	# Sources republish every frame; the same rows again change nothing.
	if _sources.get(id, {}) == entry:
		return
	_sources[id] = entry
	_revision += 1


static func clear(id: StringName) -> void:
	if _sources.erase(id):
		_revision += 1


## Every source dropped (the session ended): a prop freed with the world
## while it was focused never got to clear its rows.
static func clear_all() -> void:
	if not _sources.is_empty():
		_sources.clear()
		_revision += 1


## Device switch from [Pad]: every keycap redraws for keys or buttons.
static func set_mode(pad: bool, cursor: bool, tree: SceneTree, nav: bool = false) -> void:
	if pad == pad_mode and cursor == cursor_mode and nav == nav_mode:
		return
	pad_mode = pad
	cursor_mode = cursor
	nav_mode = nav
	rebound(tree)


## Every keycap redraws for the current binds (a device switch, a rebind).
static func rebound(tree: SceneTree) -> void:
	_revision += 1
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group(KEYCAP_GROUP):
		if node is PanelContainer and not node.is_queued_for_deletion():
			_skin_keycap(node as PanelContainer)


## Short keycap text for an action's first binding, or [param key] itself
## when it is not an action name.
static func key_label(key: String) -> String:
	if pad_mode:
		var parts := pad_parts(key)
		if not parts.is_empty():
			var names := PackedStringArray()
			for part: Dictionary in parts:
				names.append(PadGlyph.part_name(part))
			var text := "/".join(names)
			return ("HOLD " + text) if _is_hold(key) else text
	if key.is_empty() or not InputMap.has_action(key):
		return key.to_upper()
	var event := GameConfig.action_event(key)
	var mouse := event as InputEventMouseButton
	if mouse != null:
		match mouse.button_index:
			MOUSE_BUTTON_LEFT:
				return "LMB"
			MOUSE_BUTTON_RIGHT:
				return "RMB"
			MOUSE_BUTTON_MIDDLE:
				return "MMB"
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				return "WHEEL"
	return GameConfig.format_event(event).to_upper()


static func _is_hold(key: String) -> bool:
	return key.to_upper().begins_with("HOLD ")


## The controller inputs [param key] stands for (an action, or a literal like
## "LMB" / "WHEEL"), as [PadGlyph] parts; empty when it has none.
static func pad_parts(key: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var k := key.strip_edges()
	if _is_hold(k):
		k = k.substr(5).strip_edges()
	if k.contains(" / "):
		for piece: String in k.split(" / ", false):
			out.append_array(pad_parts(piece))
		return out
	var rows: Variant = null
	if InputMap.has_action(k):
		var event := GameConfig.pad_event(k)
		if event != null:
			var part := PadGlyph.part_of(event)
			# The left stick is the cursor in menus; the D-pad steps lists
			# there (ui_left / ui_right ...), so a move key reads as the D-pad.
			var axis := int(part.get("axis", -1))
			if cursor_mode and (axis == JOY_AXIS_LEFT_X or axis == JOY_AXIS_LEFT_Y):
				var back := int(part["dir"]) < 0
				if axis == JOY_AXIS_LEFT_X:
					part = {"button": JOY_BUTTON_DPAD_LEFT if back else JOY_BUTTON_DPAD_RIGHT}
				else:
					part = {"button": JOY_BUTTON_DPAD_UP if back else JOY_BUTTON_DPAD_DOWN}
			out.append(part)
		return out
	var upper := k.to_upper()
	if cursor_mode and CURSOR_LITERALS.has(upper):
		rows = CURSOR_LITERALS[upper]
	elif PAD_LITERALS.has(upper):
		rows = PAD_LITERALS[upper]
	if rows is String:
		return pad_parts(String(rows))
	if rows is Array:
		for code: Variant in rows:
			out.append(code if code is Dictionary else PadGlyph.part_of_code(int(code)))
	return out


## Square, half-transparent keycap with bold type and a thicker bottom edge
## for depth (the game theme has no rounded corners). Shared with tip popups.
## On a controller it shows the Xbox button instead, and it redraws when the
## device changes ([constant KEYCAP_GROUP]). [param tight] trims the side
## padding to a near-square cap for small spots (the HUD quick-slot badge).
## [param pad_button] names the controller button outright when the window
## takes it itself ([LMB] Pick up on the phone is Y on a pad).
static func make_keycap(text: String, font_size: int = UIThemeClassic.FONT_SM,
		tight: bool = false, pad_button: JoyButton = JOY_BUTTON_INVALID) -> PanelContainer:
	var cap := PanelContainer.new()
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap.set_meta(&"key_src", text)
	cap.set_meta(&"key_size", font_size)
	if tight:
		cap.set_meta(&"key_tight", true)
	if pad_button != JOY_BUTTON_INVALID:
		cap.set_meta(&"key_pad", pad_button)
	cap.add_to_group(KEYCAP_GROUP)
	_skin_keycap(cap)
	return cap


## Redraws a [method make_keycap] for its key's current binding (after a
## rebind; device switches already redraw every keycap).
static func reskin_keycap(cap: PanelContainer) -> void:
	if cap != null and is_instance_valid(cap):
		_skin_keycap(cap)


static func _skin_keycap(cap: PanelContainer) -> void:
	var text := String(cap.get_meta(&"key_src", ""))
	var font_size := int(cap.get_meta(&"key_size", UIThemeClassic.FONT_SM))
	for child: Node in cap.get_children():
		cap.remove_child(child)
		child.queue_free()
	var parts: Array[Dictionary] = []
	if pad_mode and cap.has_meta(&"key_pad"):
		parts = [PadGlyph.part_of_code(int(cap.get_meta(&"key_pad")))]
	elif pad_mode:
		parts = pad_parts(text)
	if not parts.is_empty():
		var bare := StyleBoxEmpty.new()
		cap.add_theme_stylebox_override("panel", bare)
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 4)
		cap.add_child(row)
		if _is_hold(text):
			row.add_child(_bold_label("HOLD", font_size, UIThemeClassic.TEXT))
		row.add_child(PadGlyph.new(parts, font_size))
		_sync_nav_hidden(cap)
		return
	var fill := UIThemeClassic.PANEL_HOVER
	fill.a = KEY_ALPHA
	# Bigger caps (the lock games) keep the same proportions.
	var grow := maxf(1.0, float(font_size) / float(UIThemeClassic.FONT_SM))
	var sb := UIThemeClassic.flat(fill, UIThemeClassic.BORDER_LIT, 1, roundi(7 * grow), 0, false)
	sb.content_margin_top = roundi(2 * grow)
	sb.content_margin_bottom = roundi(2 * grow)
	sb.border_width_bottom = roundi(2 * grow)
	var tight := bool(cap.get_meta(&"key_tight", false))
	if tight:
		sb.content_margin_left = roundi(3 * grow)
		sb.content_margin_right = roundi(3 * grow)
	cap.add_theme_stylebox_override("panel", sb)
	var label := _bold_label(_key_text(text), font_size, UIThemeClassic.TEXT)
	# Key names (E, TAB, MOUSE) read as on the keyboard in every language.
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.custom_minimum_size.x = (7.0 if tight else 14.0) * grow
	cap.add_child(label)
	_sync_nav_hidden(cap)


## A [constant NAV_HIDDEN] keycap and the word after it hide under focus
## navigation ([member nav_mode]).
static func _sync_nav_hidden(cap: PanelContainer) -> void:
	if not NAV_HIDDEN.has(String(cap.get_meta(&"key_src", "")).to_upper()):
		return
	var hide := nav_mode
	cap.visible = not hide
	var word: Variant = cap.get_meta(&"key_word") if cap.has_meta(&"key_word") else null
	if word is Control and is_instance_valid(word):
		(word as Control).visible = not hide


## [method key_label] for keys and mouse (the keycap's own text).
static func _key_text(key: String) -> String:
	var keep := pad_mode
	pad_mode = false
	var text := key_label(key)
	pad_mode = keep
	return text


static func _bold_label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_override("font", UIThemeClassic.font_title())
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label


static func _chip_style() -> StyleBoxFlat:
	var fill := UIThemeClassic.PANEL
	fill.a = CHIP_ALPHA
	var edge := UIThemeClassic.BORDER
	edge.a = 0.7
	var sb := UIThemeClassic.flat(fill, edge, 1, 6, 0, false)
	sb.content_margin_left = 5
	sb.content_margin_right = 10
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb


## The HUD's box ([method chips_rect] for prompts that must stay clear of it).
const BOX_GROUP := &"input_hints_box"


func _ready() -> void:
	name = "InputHints"
	add_to_group(BOX_GROUP)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_left = -MARGIN.x - WIDTH
	offset_right = -MARGIN.x
	offset_top = -MARGIN.y
	offset_bottom = -MARGIN.y
	alignment = BoxContainer.ALIGNMENT_END
	add_theme_constant_override("separation", 5)
	visible = false


func _process(_delta: float) -> void:
	if _shown_rev == _revision:
		return
	_shown_rev = _revision
	var top := _top_source()
	if top == _shown and _locale_seen == _locale_rev:
		return
	_locale_seen = _locale_rev
	_shown = top
	_rebuild(top)


func _top_source() -> Dictionary:
	var best: Dictionary = {}
	var best_priority := -2147483648
	for id: Variant in _sources:
		var entry: Dictionary = _sources[id]
		var p := int(entry.get("priority", 0))
		if p > best_priority:
			best_priority = p
			best = entry
	return best


func _rebuild(entry: Dictionary) -> void:
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	var title := String(entry.get("title", ""))
	var tone: Color = entry.get("tone", UIThemeClassic.TEXT)
	if not title.is_empty():
		add_child(_row(_title_chip(title, tone)))
	for raw: Variant in entry.get("rows", []):
		var row: Array = raw if raw is Array else [String(raw)]
		var key := String(row[0]) if row.size() > 1 else ""
		var text := String(row[row.size() - 1])
		add_child(_row(_hint_chip(key, text)))
	_has_rows = get_child_count() > 0
	_sync_visible()
	_repin.call_deferred()


## Screen rect of the chips shown (rows are right-aligned in a wider box),
## empty when hidden.
func chips_rect() -> Rect2:
	var out := Rect2()
	if not is_visible_in_tree():
		return out
	for row: Node in get_children():
		if row.get_child_count() == 0 or not row.get_child(0) is Control:
			continue
		var r := (row.get_child(0) as Control).get_global_rect()
		out = r if out.has_area() == false else out.merge(r)
	return out


## Collapse to zero height so grow-begin re-expands upward from the bottom
## margin; otherwise the box keeps its tallest size after rows go away.
func _repin() -> void:
	offset_top = -MARGIN.y
	offset_bottom = -MARGIN.y


func _sync_visible() -> void:
	visible = _has_rows and not suppressed


func _row(chip: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(chip)
	return row


func _hint_chip(key: String, text: String) -> PanelContainer:
	return make_chip(key, text)


## One hint chip on its own (a keycap plus a bold action, e.g. [D] Turn), for
## prompts that belong next to the thing they work, like the lock games.
## [param font_size] scales the keycap and the text together. [param context]
## is the text's msgctxt (the phone's "Pick up" a call, not an item).
static func make_chip(key: String, text: String,
		font_size: int = UIThemeClassic.FONT_SM + 1, context: StringName = &"",
		pad_button: JoyButton = JOY_BUTTON_INVALID) -> PanelContainer:
	var chip := PanelContainer.new()
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := _chip_style()
	var grow := maxf(1.0, float(font_size) / float(UIThemeClassic.FONT_SM + 1))
	sb.content_margin_left = (10 if key.is_empty() else 5) * grow
	sb.content_margin_right = 10 * grow
	sb.content_margin_top = 4 * grow
	sb.content_margin_bottom = 4 * grow
	chip.add_theme_stylebox_override("panel", sb)
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", int(8 * grow))
	chip.add_child(line)
	if not key.is_empty():
		line.add_child(make_keycap(key, font_size - 1, false, pad_button))
	if text.begins_with(GLYPH_PREFIX):
		line.add_child(GlyphMark.new(StringName(text.substr(GLYPH_PREFIX.length())), font_size))
	else:
		var label := _bold_label(text, font_size, UIThemeClassic.TEXT)
		label.translation_context = context
		line.add_child(label)
	return chip


## Xbox controller buttons drawn in code (no textures): coloured A / B / X / Y
## discs, LB / RB / LT / RT, sticks (L / R, with a direction tick or a click
## ring), the D-pad with the pressed arm lit, View, Start and Share. A part is
## [code]{"button": JoyButton}[/code], [code]{"axis": JoyAxis, "dir": -1 | 1}[/code]
## or [code]{"stick": "L" | "R"}[/code]; several draw side by side.
class PadGlyph extends Control:
	const FACE := {
		JOY_BUTTON_A: Color(0.42, 0.75, 0.23), JOY_BUTTON_B: Color(0.88, 0.27, 0.23),
		JOY_BUTTON_X: Color(0.23, 0.53, 0.88), JOY_BUTTON_Y: Color(0.95, 0.75, 0.18),
	}
	const INK := Color(0.07, 0.07, 0.08)
	const BODY := Color(0.16, 0.16, 0.18)
	const EDGE := Color(0.82, 0.82, 0.86)

	var parts: Array[Dictionary] = []
	var unit := 12.0

	func _init(what: Array[Dictionary], font_size: int) -> void:
		name = "PadGlyph"
		parts = what
		unit = float(font_size)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var w := 0.0
		for i in parts.size():
			w += _width(parts[i]) + (unit * 0.25 if i > 0 else 0.0)
		custom_minimum_size = Vector2(w, _height())

	func _height() -> float:
		return roundf(unit * 1.6)

	func _width(part: Dictionary) -> float:
		var h := _height()
		match _shape(part):
			"bumper", "trigger":
				return roundf(h * 1.45)
		return h

	## [param event] (a joypad button or axis) as a part.
	static func part_of(event: InputEvent) -> Dictionary:
		if event is InputEventJoypadButton:
			return {"button": (event as InputEventJoypadButton).button_index}
		var motion := event as InputEventJoypadMotion
		if motion != null:
			return {"axis": motion.axis, "dir": -1 if motion.axis_value < 0.0 else 1}
		return {}

	## A [constant PAD_LITERALS] code: a JoyButton, or -axis - 1 for a whole
	## stick (left / right by the axis).
	static func part_of_code(code: int) -> Dictionary:
		if code < 0:
			var axis := -code - 1
			return {"stick": "L" if axis <= JOY_AXIS_LEFT_Y else "R"}
		return {"button": code}

	static func _shape(part: Dictionary) -> String:
		if part.has("stick"):
			return "stick"
		if part.has("dpad"):
			return "dpad"
		if part.has("axis"):
			var axis := int(part["axis"])
			return "trigger" if axis >= JOY_AXIS_TRIGGER_LEFT else "stick"
		match int(part.get("button", -1)):
			JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y:
				return "face"
			JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER:
				return "bumper"
			JOY_BUTTON_LEFT_STICK, JOY_BUTTON_RIGHT_STICK:
				return "stick"
			JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT:
				return "dpad"
		return "small"

	## Short name for text (keycap fallback, toasts): A, LB, RT, LS, R3, UP...
	static func part_name(part: Dictionary) -> String:
		if part.has("stick"):
			return String(part["stick"]) + "S"
		if part.has("dpad"):
			return "D-PAD"
		if part.has("axis"):
			match int(part["axis"]):
				JOY_AXIS_TRIGGER_LEFT:
					return "LT"
				JOY_AXIS_TRIGGER_RIGHT:
					return "RT"
				JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y:
					return "LS"
			return "RS"
		match int(part.get("button", -1)):
			JOY_BUTTON_LEFT_STICK:
				return "L3"
			JOY_BUTTON_RIGHT_STICK:
				return "R3"
			JOY_BUTTON_DPAD_UP:
				return "D-PAD UP"
			JOY_BUTTON_DPAD_DOWN:
				return "D-PAD DOWN"
			JOY_BUTTON_DPAD_LEFT:
				return "D-PAD LEFT"
			JOY_BUTTON_DPAD_RIGHT:
				return "D-PAD RIGHT"
		return String(GameConfig.PAD_BUTTON_NAMES.get(int(part.get("button", -1)), "?")).to_upper()

	func _draw() -> void:
		var x := 0.0
		var h := _height()
		for i in parts.size():
			if i > 0:
				x += unit * 0.25
			var w := _width(parts[i])
			_draw_part(parts[i], Rect2(x, (size.y - h) * 0.5, w, h))
			x += w

	func _font() -> Font:
		return UIThemeClassic.font_title()

	func _text(at: Vector2, text: String, px: float, color: Color) -> void:
		var font := _font()
		var fs := int(px)
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var asc := font.get_ascent(fs)
		var desc := font.get_descent(fs)
		draw_string(font, Vector2(at.x - w * 0.5, at.y + (asc - desc) * 0.5), text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)

	func _draw_part(part: Dictionary, r: Rect2) -> void:
		var c := r.get_center()
		var rad := r.size.y * 0.5
		match _shape(part):
			"face":
				var button := int(part["button"])
				draw_circle(c, rad, INK)
				draw_circle(c, rad - 1.0, FACE.get(button, EDGE))
				_text(c, part_name(part), rad * 1.15, INK)
			"bumper":
				var pts := PackedVector2Array([
					r.position + Vector2(r.size.x * 0.12, r.size.y * 0.18),
					r.position + Vector2(r.size.x * 0.88, r.size.y * 0.18),
					r.position + Vector2(r.size.x, r.size.y * 0.82),
					r.position + Vector2(0.0, r.size.y * 0.82)])
				draw_colored_polygon(pts, BODY)
				draw_polyline(pts + PackedVector2Array([pts[0]]), EDGE, 1.0)
				_text(c, part_name(part), rad * 0.95, EDGE)
			"trigger":
				var pts := PackedVector2Array([
					r.position + Vector2(r.size.x * 0.22, 0.0),
					r.position + Vector2(r.size.x * 0.78, 0.0),
					r.position + Vector2(r.size.x * 0.92, r.size.y * 0.35),
					r.position + Vector2(r.size.x * 0.92, r.size.y),
					r.position + Vector2(r.size.x * 0.08, r.size.y),
					r.position + Vector2(r.size.x * 0.08, r.size.y * 0.35)])
				draw_colored_polygon(pts, BODY)
				draw_polyline(pts + PackedVector2Array([pts[0]]), EDGE, 1.0)
				_text(c + Vector2(0.0, rad * 0.12), part_name(part), rad * 0.95, EDGE)
			"stick":
				_draw_stick(part, c, rad)
			"dpad":
				_draw_dpad(int(part["button"]), c, rad)
			_:
				_draw_small(int(part.get("button", -1)), c, rad)

	func _draw_stick(part: Dictionary, c: Vector2, rad: float) -> void:
		var side := "L"
		var dir := Vector2.ZERO
		var click := false
		if part.has("stick"):
			side = String(part["stick"])
		elif part.has("axis"):
			var axis := int(part["axis"])
			side = "L" if axis <= JOY_AXIS_LEFT_Y else "R"
			var way := float(part["dir"])
			dir = Vector2(way, 0.0) if axis == JOY_AXIS_LEFT_X or axis == JOY_AXIS_RIGHT_X else Vector2(0.0, way)
		else:
			click = true
			side = "L" if int(part["button"]) == JOY_BUTTON_LEFT_STICK else "R"
		var body := rad * (0.78 if dir != Vector2.ZERO else 1.0)
		draw_circle(c, body, BODY)
		draw_arc(c, body - 0.5, 0.0, TAU, 24, EDGE, 1.0)
		if click:
			draw_arc(c, body * 0.62, 0.0, TAU, 20, EDGE, 1.0)
		_text(c, side + ("3" if click else ""), body * (0.9 if click else 1.1), EDGE)
		if dir != Vector2.ZERO:
			var tip := c + dir * rad
			var base := c + dir * body * 0.98
			var side_v := Vector2(-dir.y, dir.x) * rad * 0.3
			draw_colored_polygon(PackedVector2Array([tip, base + side_v, base - side_v]), EDGE)

	func _draw_dpad(button: int, c: Vector2, rad: float) -> void:
		var arm := rad * 0.36
		var bar_h := Rect2(c.x - rad, c.y - arm, rad * 2.0, arm * 2.0)
		var bar_v := Rect2(c.x - arm, c.y - rad, arm * 2.0, rad * 2.0)
		draw_rect(bar_h, BODY)
		draw_rect(bar_v, BODY)
		var lit := Rect2()
		match button:
			JOY_BUTTON_DPAD_UP:
				lit = Rect2(c.x - arm, c.y - rad, arm * 2.0, rad - arm)
			JOY_BUTTON_DPAD_DOWN:
				lit = Rect2(c.x - arm, c.y + arm, arm * 2.0, rad - arm)
			JOY_BUTTON_DPAD_LEFT:
				lit = Rect2(c.x - rad, c.y - arm, rad - arm, arm * 2.0)
			JOY_BUTTON_DPAD_RIGHT:
				lit = Rect2(c.x + arm, c.y - arm, rad - arm, arm * 2.0)
		draw_rect(lit, EDGE)
		var outline := PackedVector2Array([
			Vector2(c.x - arm, c.y - rad), Vector2(c.x + arm, c.y - rad), Vector2(c.x + arm, c.y - arm),
			Vector2(c.x + rad, c.y - arm), Vector2(c.x + rad, c.y + arm), Vector2(c.x + arm, c.y + arm),
			Vector2(c.x + arm, c.y + rad), Vector2(c.x - arm, c.y + rad), Vector2(c.x - arm, c.y + arm),
			Vector2(c.x - rad, c.y + arm), Vector2(c.x - rad, c.y - arm), Vector2(c.x - arm, c.y - arm),
			Vector2(c.x - arm, c.y - rad)])
		draw_polyline(outline, EDGE, 1.0)

	func _draw_small(button: int, c: Vector2, rad: float) -> void:
		draw_circle(c, rad * 0.86, BODY)
		draw_arc(c, rad * 0.86 - 0.5, 0.0, TAU, 24, EDGE, 1.0)
		var u := rad * 0.36
		match button:
			JOY_BUTTON_START:
				for i in 3:
					var y := c.y + (i - 1) * u * 0.75
					draw_line(Vector2(c.x - u, y), Vector2(c.x + u, y), EDGE, maxf(1.0, rad * 0.12))
			JOY_BUTTON_BACK:
				draw_rect(Rect2(c + Vector2(-u, -u * 0.9), Vector2(u * 1.3, u * 1.2)), EDGE, false, 1.0)
				draw_rect(Rect2(c + Vector2(-u * 0.3, -u * 0.3), Vector2(u * 1.3, u * 1.2)), EDGE, true)
			JOY_BUTTON_MISC1:
				draw_rect(Rect2(c + Vector2(-u, -u * 0.2), Vector2(u * 2.0, u * 1.2)), EDGE, false, 1.0)
				draw_line(c + Vector2(0.0, u * 0.6), c + Vector2(0.0, -u * 1.0), EDGE, 1.0)
				draw_line(c + Vector2(0.0, -u * 1.0), c + Vector2(-u * 0.45, -u * 0.55), EDGE, 1.0)
				draw_line(c + Vector2(0.0, -u * 1.0), c + Vector2(u * 0.45, -u * 0.55), EDGE, 1.0)
			_:
				_text(c, part_name({"button": button}).left(1), rad, EDGE)


## A [HubTile] glyph standing in for a chip's words ([constant GLYPH_PREFIX]).
class GlyphMark extends Control:
	var glyph: StringName

	func _init(kind: StringName, font_size: int) -> void:
		name = "Glyph"
		glyph = kind
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		custom_minimum_size = Vector2(font_size * 2.8, font_size * 1.9)

	func _draw() -> void:
		var u := minf(size.x, size.y) * 0.46
		var ink := UIThemeClassic.PANEL
		ink.a = 1.0
		HubTile.paint_glyph(self, glyph, size * 0.5, u, UIThemeClassic.TEXT, ink)


func _title_chip(title: String, tone: Color) -> PanelContainer:
	var chip := PanelContainer.new()
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := _chip_style()
	sb.content_margin_left = 10
	sb.border_color = Color(tone, 0.85)
	sb.border_width_left = 3
	chip.add_theme_stylebox_override("panel", sb)
	chip.add_child(_bold_label(title.to_upper(), UIThemeClassic.FONT_SM + 1, tone))
	return chip


## Splits [param text] into { "text" } and { "key" } pieces at each "[KEY]"
## (an action name or a literal like LMB). "|" separators and runs of spaces
## go. The world tooltip and [method key_line] both read prompts this way.
static func split_keys(text: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var rx := RegEx.create_from_string("\\[([^\\]]+)\\]")
	var at := 0
	for m: RegExMatch in rx.search_all(text):
		_add_text_piece(out, text.substr(at, m.get_start() - at))
		out.append({"key": m.get_string(1).strip_edges()})
		at = m.get_end()
	_add_text_piece(out, text.substr(at))
	return out


static func _add_text_piece(out: Array[Dictionary], raw: String) -> void:
	var clean := raw.replace("|", " ").strip_edges()
	while clean.contains("  "):
		clean = clean.replace("  ", " ")
	if not clean.is_empty():
		out.append({"text": clean})


## A line of text whose "[KEY]" tokens are keycaps, e.g.
## "[use_item] Place  [alt_use_item] Cancel". Wraps like text.
static func key_line(text: String, font_size: int = UIThemeClassic.FONT_SM,
		color: Color = UIThemeClassic.TEXT_DIM) -> HFlowContainer:
	var line := HFlowContainer.new()
	line.name = "KeyLine"
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("h_separation", 6)
	line.add_theme_constant_override("v_separation", 4)
	line.add_to_group(KEY_LINE_GROUP)
	_fill_key_line(line, text, font_size, color)
	return line


## The hint box and every key line again in the new language (the whole
## line translates before it splits into keycaps and words).
static func relocalize(tree: SceneTree) -> void:
	_locale_rev += 1
	_revision += 1
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group(KEY_LINE_GROUP):
		var line := node as HFlowContainer
		if line == null or line.is_queued_for_deletion():
			continue
		_fill_key_line(line, String(line.get_meta(&"key_text", "")),
			int(line.get_meta(&"key_size", UIThemeClassic.FONT_SM)),
			line.get_meta(&"key_color", UIThemeClassic.TEXT_DIM))


static func _fill_key_line(line: HFlowContainer, text: String, font_size: int, color: Color) -> void:
	for child: Node in line.get_children():
		line.remove_child(child)
		child.queue_free()
	line.set_meta(&"key_text", text)
	line.set_meta(&"key_size", font_size)
	line.set_meta(&"key_color", color)
	var pieces := split_keys(Loc.text(text))
	var last_cap: PanelContainer = null
	for i in pieces.size():
		var piece := pieces[i]
		if piece.has("key"):
			var cap := make_keycap(String(piece["key"]), font_size)
			cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			line.add_child(cap)
			last_cap = cap
			continue
		var label := _bold_label(String(piece["text"]), font_size, color)
		# A gap before the next keycap so "Place [RMB] Cancel" reads as pairs.
		if i + 1 < pieces.size():
			label.text += "  "
		line.add_child(label)
		if last_cap != null:
			last_cap.set_meta(&"key_word", label)
			_sync_nav_hidden(last_cap)
			last_cap = null


## Shows [param text] in place of [param label] as a [method key_line] right
## after it (the label hides). Call again to change the text.
static func show_in(label: Label, text: String) -> void:
	if label == null:
		return
	var parent := label.get_parent()
	# get_meta with a null default still errors when the key is missing.
	var line: HFlowContainer = label.get_meta(&"key_line") as HFlowContainer if label.has_meta(&"key_line") else null
	var font_size := label.get_theme_font_size(&"font_size")
	var color := label.get_theme_color(&"font_color")
	if line == null or not is_instance_valid(line):
		line = key_line(text, font_size, color)
		line.size_flags_horizontal = label.size_flags_horizontal
		line.alignment = FlowContainer.ALIGNMENT_CENTER \
			if label.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER else FlowContainer.ALIGNMENT_BEGIN
		parent.add_child(line)
		parent.move_child(line, label.get_index() + 1)
		label.set_meta(&"key_line", line)
	elif String(line.get_meta(&"key_text", "")) != text:
		_fill_key_line(line, text, font_size, color)
	label.text = text
	label.visible = false
	line.visible = not text.is_empty()
