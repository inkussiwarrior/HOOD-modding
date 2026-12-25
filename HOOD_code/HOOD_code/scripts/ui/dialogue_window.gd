extends JuicyWindow

## Conversation panel drawn on the same perspective sheet as inventory.
## The NPC drives it by sending a payload:
##   { "speaker": String, "speaker_context": String (the name's msgctxt),
##     "text": String, "options": Array, "path": NodePath }
## Options are [{ "id": StringName, "label": String }].

const SHEET_SHADER := preload("res://shaders/ui_perspective_rect.gdshader")
const STRIPE_SHADER := preload("res://shaders/ui_stripes_panel.gdshader")
## Same feel as the title-screen rows ([code]main_menu.gd[/code]).
const HOVER_SLIDE := 10.0
const HOVER_BOX_SECONDS := 0.16
const HOVER_BOX_COLOR := Color(0.20, 0.23, 0.30, 0.50)
const OPTION_HEIGHT := 34.0
## Smallest share of its size a reply steps down to ([method UITheme.fit_text]):
## 20 px -> 14 px.
const OPTION_FIT_MIN := 0.7
## The speech box grows with the typed line up to this width, then wraps.
const SPEECH_MAX_WIDTH := 420.0
const SPEECH_MIN_WIDTH := 36.0

@export_group("Perspective")
@export var sheet_pixel_size := Vector2i(460, 280)
@export var sheet_y_rot := 8.0
@export var sheet_x_rot := -6.0
@export var sheet_fov := 70.0
@export var sheet_inset := 0.18
@export var hover_tilt_degrees := 9.0
@export var hover_tilt_speed := 10.0
@export var sheet_screen_shift := Vector2.ZERO

@onready var speaker_label: Label = %Speaker
@onready var text_label: Label = %DialogueText
@onready var speech_bubble: PanelContainer = %SpeechBubble
@onready var options_box: VBoxContainer = %Options

var _npc_path: NodePath = ^""
var _type := Typewriter.new(Typewriter.DIALOGUE_CLICK)
var _sheet_mat: ShaderMaterial
var _sheet_hovering := false
var _cursor_tilt := Vector2.ZERO
var _cursor_tilt_target := Vector2.ZERO
var _face_rest := Rect2()
var _stripe_mat: ShaderMaterial
var _tweens: Dictionary = {}
var _pending_options: Array = []
var _options_shown := true
## The replies on screen now (SPACE looks for Continue here).
var _shown_options: Array = []


func _on_ready_configured() -> void:
	dither_background = false
	if _panel != null:
		_panel.add_theme_stylebox_override("panel", UIThemeClassic.empty(0))
	if speaker_label != null:
		speaker_label.add_theme_color_override("font_outline_color", Color.BLACK)
		speaker_label.add_theme_constant_override("outline_size", 8)
	_stripe_mat = ShaderMaterial.new()
	_stripe_mat.shader = STRIPE_SHADER
	_stripe_mat.set_shader_parameter(&"line_width", 0.10)
	_stripe_mat.set_shader_parameter(&"spacing", 0.16)
	_stripe_mat.set_shader_parameter(&"time_per_cycle", 16.0)
	_stripe_mat.set_shader_parameter(&"stripe_tint", Color(0.75, 0.75, 0.8, 1.0))
	_style_speech_bubble()
	_setup_world_sheet()
	set_process(false)


## Plain black box hugging the typed line; long lines wrap at
## [constant SPEECH_MAX_WIDTH] and the box grows downward.
func _style_speech_bubble() -> void:
	if speech_bubble == null:
		return
	speech_bubble.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	speech_bubble.add_theme_stylebox_override("panel",
		UIThemeClassic.flat(Color(0, 0, 0, 0.9), Color(0, 0, 0, 0), 0, 10, 0, false))
	speech_bubble.mouse_filter = Control.MOUSE_FILTER_STOP
	speech_bubble.gui_input.connect(_on_bubble_input)
	var margin := speech_bubble.get_node_or_null(^"BubbleMargin") as MarginContainer
	if margin != null:
		for side: String in ["left", "right", "top", "bottom"]:
			margin.add_theme_constant_override("margin_" + side, 0)
	if text_label != null:
		text_label.custom_minimum_size = Vector2(SPEECH_MIN_WIDTH, 0)
		text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text_label.add_theme_color_override("font_color", Color(0.93, 0.93, 0.95))


func _fit_speech() -> void:
	if text_label == null:
		return
	var font := text_label.get_theme_font(&"font")
	var size := text_label.get_theme_font_size(&"font_size")
	var width := 0.0
	if font != null and not text_label.text.is_empty():
		width = font.get_multiline_string_size(text_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	text_label.custom_minimum_size.x = clampf(ceilf(width) + 2.0, SPEECH_MIN_WIDTH, SPEECH_MAX_WIDTH)


func _on_bubble_input(event: InputEvent) -> void:
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT:
		return
	_finish_typing()


## Controller ([PadNav]): focus starts on the first reply once they show.
func pad_first() -> Control:
	for row: Node in options_box.get_children():
		if row is Control and (row as Control).is_visible_in_tree():
			return row as Control
	return null


## A on the speech bubble finishes the line, then focus moves to the replies.
func pad_press(control: Control, _key: int) -> bool:
	if control != speech_bubble:
		return false
	if not _finish_typing():
		var next := _continue_id()
		if next != &"":
			_shown_options = []
			_on_option(next)
	return true


## Shows the whole line at once (and its replies). False if it was already up.
func _finish_typing() -> bool:
	if _type.is_done():
		return false
	_type.skip()
	text_label.text = _type.full_text
	_fit_speech()
	_show_pending_options()
	return true


## SPACE: finish the typing, else pick Continue when the line offers it. The
## talker is in a window that blocks gameplay, so this never also jumps.
func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.keycode != KEY_SPACE:
		return
	if not is_open or UIManager.is_chat_composing() \
			or UIManager.open_stack.is_empty() or UIManager.open_stack.back() != self:
		return
	get_viewport().set_input_as_handled()
	if _finish_typing():
		return
	var next := _continue_id()
	if next != &"":
		_shown_options = []
		_on_option(next)


## The Continue reply on screen (quest or gang talk), or none.
func _continue_id() -> StringName:
	for entry: Variant in _shown_options:
		var data := entry as Dictionary
		if data == null:
			continue
		var id := StringName(data.get("id", &""))
		if id == QuestDialogue.CONTINUE or id == GangDialogue.CONTINUE:
			return id
	return &""


func _is_marked_option(data: Dictionary) -> bool:
	if bool(data.get("mark", false)):
		return true
	var id := StringName(data.get("id", &""))
	if id == &"ask_contact":
		return true
	var label := String(data.get("label", "")).to_lower()
	return label.find("new contact") >= 0


func _quest_mark() -> Control:
	var wrap := Control.new()
	wrap.custom_minimum_size = Vector2(16, 16)
	wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var outline := ColorRect.new()
	outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outline.color = Color(0.04, 0.04, 0.05, 0.95)
	outline.size = Vector2(11, 11)
	outline.position = Vector2(2.5, 2.5)
	outline.pivot_offset = outline.size * 0.5
	outline.rotation = deg_to_rad(45.0)
	var fill := ColorRect.new()
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.color = Color(0.96, 0.82, 0.18, 1.0)
	fill.size = Vector2(8, 8)
	fill.position = Vector2(4, 4)
	fill.pivot_offset = fill.size * 0.5
	fill.rotation = deg_to_rad(45.0)
	wrap.add_child(outline)
	wrap.add_child(fill)
	return wrap


func present(payload: Dictionary) -> void:
	_npc_path = payload.get("path", ^"")
	speaker_label.translation_context = StringName(payload.get("speaker_context", ""))
	# A name a player typed (a shop employee) stays as written.
	speaker_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED \
		if bool(payload.get("speaker_raw", false)) else Node.AUTO_TRANSLATE_MODE_INHERIT
	speaker_label.text = payload.get("speaker", "?")
	_start_typing(payload.get("text", "..."))
	_clear_options()
	_pending_options = payload.get("options", [])
	_options_shown = false
	if _type.is_done():
		_show_pending_options()
	Juicy.punch(speaker_label, 1.1, 0.3)
	# The view eases onto the speaker's face and zooms in a little.
	var speaker := get_node_or_null(_npc_path) as Node3D
	if speaker != null:
		ViewFocus.focus(speaker)


func _start_typing(text: String) -> void:
	_type.start(text)
	text_label.text = ""
	_fit_speech()


func _clear_options() -> void:
	_shown_options = []
	for child: Node in options_box.get_children():
		child.queue_free()
	_tweens.clear()


## Choices come in once the line has finished typing, so the box can grow
## without shoving them around.
func _show_pending_options() -> void:
	if _options_shown:
		return
	_options_shown = true
	_build_options(_pending_options)
	_pending_options = []


func _build_options(options: Array) -> void:
	_clear_options()
	_shown_options = options.duplicate()
	for entry: Variant in options:
		var data := entry as Dictionary
		if data == null:
			continue
		var id := StringName(data.get("id", &"leave"))
		var row := Control.new()
		row.custom_minimum_size = Vector2(0, OPTION_HEIGHT)
		row.mouse_filter = Control.MOUSE_FILTER_STOP
		row.clip_contents = true
		var box := ColorRect.new()
		box.name = "HoverBox"
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.color = HOVER_BOX_COLOR
		box.set_anchors_preset(Control.PRESET_FULL_RECT)
		row.add_child(box)
		var hold := HBoxContainer.new()
		hold.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hold.add_theme_constant_override("separation", 8)
		hold.set_anchors_preset(Control.PRESET_FULL_RECT)
		hold.offset_left = 6.0
		hold.offset_right = -6.0
		if _is_marked_option(data):
			hold.add_child(_quest_mark())
		var label_slot := Control.new()
		label_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var button := Button.new()
		button.text = str(data.get("label", "..."))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.focus_mode = Control.FOCUS_NONE
		button.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.set_anchors_preset(Control.PRESET_FULL_RECT)
		UIThemeLegacy.apply_text_button(button, UIThemeClassic.FONT_LG)
		button.material = _stripe_mat
		# A long translation steps its size down before it ends in "…".
		button.resized.connect(func() -> void: UITheme.fit_text(button, OPTION_FIT_MIN))
		label_slot.add_child(button)
		hold.add_child(label_slot)
		row.add_child(hold)
		_slide_hover_box.call_deferred(row, box, false, true)
		row.resized.connect(func() -> void:
			if not bool(box.get_meta(&"hovered", false)):
				_slide_hover_box(row, box, false, true))
		row.mouse_entered.connect(_set_row_hover.bind(row, button, box, true))
		row.mouse_exited.connect(_set_row_hover.bind(row, button, box, false))
		row.gui_input.connect(_on_option_row_input.bind(row, id))
		options_box.add_child(row)
		row.modulate.a = 0.0
		var t := row.create_tween()
		t.tween_interval(0.05 * options_box.get_child_count())
		t.tween_property(row, ^"modulate:a", 1.0, 0.18)


func _set_row_hover(row: Control, button: Button, box: ColorRect, on: bool) -> void:
	if not is_instance_valid(row) or not is_instance_valid(button):
		return
	box.set_meta(&"hovered", on)
	if on:
		Juicy.hover(row)
		Sfx.play_ui(&"ui_menu_hover", -16.0)
	else:
		Juicy.unhover(row)
	button.add_theme_color_override("font_color", UIThemeLegacy.ACCENT if on else UIThemeLegacy.TEXT)
	_kill_tween(button)
	var slide := button.create_tween()
	slide.tween_property(button, ^"offset_left", HOVER_SLIDE if on else 0.0, 0.12)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_tweens[button] = slide
	_slide_hover_box(row, box, on, false)


## The hover box sweeps in from the left edge and back out again.
func _slide_hover_box(row: Control, box: ColorRect, on: bool, snap: bool) -> void:
	if not is_instance_valid(row) or not is_instance_valid(box):
		return
	var dest := 0.0 if on else -maxf(row.size.x, 1.0)
	_kill_tween(box)
	if snap:
		box.offset_left = dest
		box.offset_right = dest
		return
	var tw := box.create_tween()
	tw.set_parallel(true)
	tw.tween_property(box, ^"offset_left", dest, HOVER_BOX_SECONDS)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(box, ^"offset_right", dest, HOVER_BOX_SECONDS)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tweens[box] = tw


func _kill_tween(key: Object) -> void:
	var existing: Variant = _tweens.get(key, null)
	if existing is Tween and (existing as Tween).is_valid():
		(existing as Tween).kill()


func _on_option_row_input(event: InputEvent, row: Control, option_id: StringName) -> void:
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT:
		return
	Juicy.press(row)
	Sfx.play_ui(&"ui_menu_click", -12.0)
	_on_option(option_id)


func _on_option(option_id: StringName) -> void:
	if option_id == &"leave":
		_notify_npc(option_id)
		close()
		return
	_notify_npc(option_id)


func _notify_npc(option_id: StringName) -> void:
	var npc := get_node_or_null(_npc_path) as Npc
	if npc != null:
		npc.choose_option(option_id)


func _pop_target() -> Control:
	var face := get_node_or_null(^"%SheetFace") as Control
	return face if face != null else _panel


func _on_before_open() -> void:
	_set_sheet_live(true)
	_apply_sheet_perspective()
	set_process(true)


func _on_before_close() -> void:
	_type.skip()
	ViewFocus.release(get_node_or_null(_npc_path) as Node3D)
	if not _npc_path.is_empty():
		call_deferred(&"_leave_if_back_in_game", _npc_path)


## ESC / walking off never picked "Leave", so the NPC stayed locked in talk.
## Skip it when another window (shop, sell, pockets) replaced this one; the
## NPC must stay put for that, and releases itself once the player walks away.
func _leave_if_back_in_game(path: NodePath) -> void:
	if is_open:
		return
	for w: JuicyWindow in UIManager.open_stack:
		if w.exclusive:
			return
	var npc := get_node_or_null(path) as Npc
	if npc != null and is_instance_valid(npc):
		npc.choose_option(&"leave")


func _on_after_close() -> void:
	_set_sheet_live(false)
	_sheet_hovering = false
	_cursor_tilt = Vector2.ZERO
	_cursor_tilt_target = Vector2.ZERO
	set_process(false)


func _setup_world_sheet() -> void:
	var sheet_view := %SheetView as SubViewport
	var face := %SheetFace as TextureRect
	if sheet_view == null or face == null:
		return
	sheet_view.size = sheet_pixel_size
	_face_rest = Rect2(face.offset_left, face.offset_top,
		face.offset_right - face.offset_left, face.offset_bottom - face.offset_top)
	_sheet_mat = ShaderMaterial.new()
	_sheet_mat.shader = SHEET_SHADER
	face.material = _sheet_mat
	face.texture = sheet_view.get_texture()
	var catcher := %HitCatch as Control
	if catcher != null:
		catcher.gui_input.connect(_on_sheet_gui_input)
	_apply_sheet_perspective()


func _set_sheet_live(live: bool) -> void:
	var sheet_view := %SheetView as SubViewport
	if sheet_view == null:
		return
	sheet_view.size = sheet_pixel_size
	sheet_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if live \
		else SubViewport.UPDATE_DISABLED


func _process(delta: float) -> void:
	if not _type.is_done():
		text_label.text = _type.tick(delta)
		_fit_speech()
		if _type.is_done():
			_show_pending_options()
	elif not _options_shown:
		_show_pending_options()
	if not is_open:
		return
	var before := _cursor_tilt
	_tick_cursor_tilt(delta)
	if before.distance_squared_to(_cursor_tilt) < 0.00005 \
			and _cursor_tilt_target.length_squared() < 0.00005:
		return
	_apply_sheet_perspective()


func _live_y_rot() -> float:
	return sheet_y_rot + _cursor_tilt.y


func _live_x_rot() -> float:
	return sheet_x_rot + _cursor_tilt.x


func _tick_cursor_tilt(delta: float) -> void:
	var face := %SheetFace as TextureRect
	if face == null or face.size.x < 2.0 or face.size.y < 2.0:
		_cursor_tilt_target = Vector2.ZERO
	else:
		var n := (face.get_local_mouse_position() / face.size - Vector2(0.5, 0.5)) * 2.0
		if n.length() > 1.7:
			_cursor_tilt_target = Vector2.ZERO
		else:
			n.x = clampf(n.x, -1.0, 1.0)
			n.y = clampf(n.y, -1.0, 1.0)
			_cursor_tilt_target = Vector2(n.y, -n.x) * hover_tilt_degrees
	var w := clampf(hover_tilt_speed * delta, 0.0, 1.0)
	_cursor_tilt = _cursor_tilt.lerp(_cursor_tilt_target, w)


func _apply_sheet_perspective() -> void:
	if _sheet_mat == null:
		return
	_sheet_mat.set_shader_parameter(&"y_rot", _live_y_rot())
	_sheet_mat.set_shader_parameter(&"x_rot", _live_x_rot())
	_sheet_mat.set_shader_parameter(&"fov", sheet_fov)
	_sheet_mat.set_shader_parameter(&"inset", sheet_inset)
	_sheet_mat.set_shader_parameter(&"cull_back", true)
	var face := %SheetFace as TextureRect
	if face != null:
		face.offset_left = _face_rest.position.x + sheet_screen_shift.x
		face.offset_top = _face_rest.position.y + sheet_screen_shift.y
		face.offset_right = _face_rest.end.x + sheet_screen_shift.x
		face.offset_bottom = _face_rest.end.y + sheet_screen_shift.y


func _on_sheet_gui_input(event: InputEvent) -> void:
	if not is_open:
		return
	var mouse := event as InputEventMouse
	if mouse == null:
		return
	var face := %SheetFace as TextureRect
	var sheet_view := %SheetView as SubViewport
	if face == null or sheet_view == null:
		return
	var uv := _sheet_uv(face.get_local_mouse_position(), face.size)
	if uv.x < 0.0:
		if _sheet_hovering:
			_push_sheet_mouse(sheet_view, mouse, Vector2(-8, -8))
			_sheet_hovering = false
		return
	_sheet_hovering = true
	var dest := Vector2(uv.x * float(sheet_view.size.x), uv.y * float(sheet_view.size.y))
	_push_sheet_mouse(sheet_view, mouse, dest)
	accept_event()


func _push_sheet_mouse(sheet_view: SubViewport, source: InputEventMouse, dest: Vector2) -> void:
	var copy := source.duplicate() as InputEventMouse
	if copy == null:
		return
	copy.position = dest
	copy.global_position = dest
	sheet_view.push_input(copy, true)


func _sheet_uv(local_pos: Vector2, rect_size: Vector2) -> Vector2:
	if rect_size.x < 2.0 or rect_size.y < 2.0:
		return Vector2(-1, -1)
	var t := tan(deg_to_rad(sheet_fov) * 0.5)
	if absf(t) < 0.001:
		return Vector2(-1, -1)
	var tex := Vector2(sheet_pixel_size)
	var grow := t * (1.0 - sheet_inset)
	var denom := rect_size + tex * grow
	if denom.x < 0.001 or denom.y < 0.001:
		return Vector2(-1, -1)
	var mesh_uv := (local_pos + tex * grow * 0.5) / denom
	if mesh_uv.x < -0.001 or mesh_uv.x > 1.001 or mesh_uv.y < -0.001 or mesh_uv.y > 1.001:
		return Vector2(-1, -1)
	var y_rot := _live_y_rot()
	var x_rot := _live_x_rot()
	var sin_b := sin(deg_to_rad(y_rot))
	var cos_b := cos(deg_to_rad(y_rot))
	var sin_c := sin(deg_to_rad(x_rot))
	var cos_c := cos(deg_to_rad(x_rot))
	var basis := Basis(
		Vector3(cos_b, 0.0, -sin_b),
		Vector3(sin_b * sin_c, cos_c, cos_b * sin_c),
		Vector3(sin_b * cos_c, -sin_c, cos_b * cos_c))
	var p := basis * Vector3(mesh_uv.x - 0.5, mesh_uv.y - 0.5, 0.5 / t)
	var v := (0.5 / t) + 0.5
	p.x *= v * basis.z.z
	p.y *= v * basis.z.z
	if p.z <= 0.0:
		return Vector2(-1, -1)
	var mapped := Vector2(p.x / p.z, p.y / p.z) - Vector2(v * basis.z.x, v * basis.z.y)
	if maxf(absf(mapped.x), absf(mapped.y)) > 0.5:
		return Vector2(-1, -1)
	var tex_uv := mapped + Vector2(0.5, 0.5)
	if tex_uv.x < 0.0 or tex_uv.x > 1.0 or tex_uv.y < 0.0 or tex_uv.y > 1.0:
		return Vector2(-1, -1)
	return tex_uv


## The NPC this machine's dialogue sheet is talking to while it is open, else
## null. Its overhead line hides here only ([DialogueBubble]); everyone else
## still reads it.
func talking_npc() -> Node:
	if not is_open or _npc_path.is_empty():
		return null
	return get_node_or_null(_npc_path)
