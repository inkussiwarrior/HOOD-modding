class_name HudToasts
extends VBoxContainer

## Short gameplay feedback ("Pockets full", "The lockpick snapped") as a line
## under the crosshair, in the [PayGuide] / [WorldPrompt] black box, where the
## eyes already are. [method UIManager.toast] lands here during play, and a
## green one that came in while a window was up lands here once it closes; the
## chat log is for player chat and world events only ([method UIManager.world_event]).
## Up to [constant MAX_LINES] stack, newest at the bottom; a line that is
## still up is refreshed instead of stacked twice.

const MAX_LINES := 3
## Below the crosshair, in pixels (under the [PayGuide] line).
const DROP := 96.0
const FADE_IN := 0.12
const FADE_OUT := 0.3
const FONT_SIZE := 15
## Longer lines wrap at this width.
const MAX_WIDTH := 520.0
const META_TEXT := &"_toast_text"
const META_TWEEN := &"_toast_tween"


func _ready() -> void:
	name = "Toasts"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	alignment = BoxContainer.ALIGNMENT_BEGIN
	add_theme_constant_override(&"separation", 4)
	if UIManager != null:
		UIManager.register_toasts(self)
	tree_exiting.connect(func() -> void:
		if UIManager != null:
			UIManager.unregister_toasts(self))


func _process(_delta: float) -> void:
	if UIManager != null and UIManager.has_held_toasts():
		UIManager.flush_held_toasts()
	visible = get_child_count() > 0
	if not visible:
		return
	size = get_combined_minimum_size()
	var screen := get_viewport_rect().size
	position = (screen * 0.5 + Vector2(-size.x * 0.5, DROP)).round()


## Shows [param text] in [param color] for [param seconds], then fades it.
func show_line(text: String, color: Color, seconds: float) -> void:
	var line := text.strip_edges()
	if line.is_empty():
		return
	for child: Node in get_children():
		if String(child.get_meta(META_TEXT, "")) == line and not child.is_queued_for_deletion():
			move_child(child, -1)
			(child as Control).modulate.a = 1.0
			Juicy.punch(child as Control, 1.06, 0.2)
			_expire(child as Control, seconds)
			return
	while get_child_count() >= MAX_LINES:
		var oldest := get_child(0)
		remove_child(oldest)
		oldest.queue_free()
	var box := PanelContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.set_meta(META_TEXT, line)
	var style := StyleBoxFlat.new()
	style.bg_color = WorldPrompt.BOX_COLOR
	style.content_margin_left = 10.0
	style.content_margin_right = 10.0
	style.content_margin_top = 4.0
	style.content_margin_bottom = 5.0
	style.anti_aliasing = false
	box.add_theme_stylebox_override(&"panel", style)
	var label := Label.new()
	label.text = line
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.apply_label(label, true)
	label.add_theme_font_size_override(&"font_size", FONT_SIZE)
	label.add_theme_color_override(&"font_color", color)
	label.add_theme_constant_override(&"outline_size", 0)
	var font := label.get_theme_font(&"font")
	if font != null and font.get_string_size(Loc.text(line), HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x > MAX_WIDTH:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size.x = MAX_WIDTH
	box.add_child(label)
	add_child(box)
	box.modulate.a = 0.0
	box.resized.connect(func() -> void: box.pivot_offset = box.size * 0.5)
	var t := box.create_tween()
	t.tween_property(box, ^"modulate:a", 1.0, FADE_IN)
	Juicy.punch(box, 1.06, 0.24)
	_expire(box, seconds)


func _expire(box: Control, seconds: float) -> void:
	if box.has_meta(META_TWEEN):
		var old := box.get_meta(META_TWEEN) as Tween
		if old != null and old.is_valid():
			old.kill()
	var t := box.create_tween()
	t.tween_interval(maxf(0.6, seconds))
	t.tween_property(box, ^"modulate:a", 0.0, FADE_OUT)
	t.tween_callback(box.queue_free)
	box.set_meta(META_TWEEN, t)


## Drops every line at once (the session ended: the HUD's clear_session).
func clear() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	visible = false


## Text on screen right now (smoke).
func has_text(snippet: String) -> bool:
	for child: Node in get_children():
		if not child.is_queued_for_deletion() and String(child.get_meta(META_TEXT, "")).find(snippet) >= 0:
			return true
	return false
