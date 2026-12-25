class_name BootIntro
extends CanvasLayer

## Studio card before the first loading screen. [Boot] builds it in code (like
## [LoadingScreen]) on a normal start: a CRT tube powers on, "made by" pops in,
## AOZ slams in letter by letter (shake, colour fringe, flash), the corner
## brackets close round it and the sweep runs the outline, then the tube
## switches off into the loading screen ([member loading] fades in).
## Any key, click or pad button skips (a fast switch-off); a join cuts it at
## once ([method skip] with [code]instant[/code]).
##
##   var intro := BootIntro.new()
##   intro.loading = LoadingScreen.current
##   add_child(intro)
##   await intro.finished
##
## [method wanted] decides when it plays (never headless, in tool scripts,
## Movie Maker, autostart / probe runs, Steam invites or [constant SKIP_ARG]).

signal finished

## Over the loading card (50).
const LAYER := 60
## User arg that keeps the intro off (a Settings graphics API restart adds it,
## [method GraphicsApi.restart_args]).
const SKIP_ARG := GraphicsApi.NO_INTRO_ARG
## User args that start straight into something else.
const NO_INTRO_ARGS: PackedStringArray = [
	SKIP_ARG, "--smoke-test", "--solo", "--host", "--join=", "--join-during-load",
	"--menu-join=", "--probe-menu", "--net-probe=", "--hitch-probe", "--perf-bench",
]
const KICKER := "made by"
const NAME := "AOZ"
const NAME_SIZE := 196
const KICKER_SIZE := 28
## Timeline, seconds from the start.
const POWER_ON_AT := 0.1
const KICKER_AT := 0.62
const LETTER_AT := 1.12
const LETTER_GAP := 0.24
const FRAME_AT := 1.98
const POWER_OFF_AT := 3.1
const POWER_OFF_SECONDS := 0.34
## A skip switches the tube off this fast.
const SKIP_OFF_SECONDS := 0.16
## The whole run, unskipped.
const TOTAL := POWER_OFF_AT + POWER_OFF_SECONDS
## Letter slam: in from this scale, the impact squash, then settle.
const SLAM_FROM := 3.0
const SLAM_SQUASH := 0.86
const SLAM_IN := 0.12
## Corner brackets close from / to this far outside the name.
const BRACKET_FROM := 46.0
const BRACKET_TO := 10.0
const BRACKET_LEN := 22.0
const BRACKET_W := 3.0
## Shown when it finishes, faded in over [constant LoadingScreen.FADE_SECONDS].
var loading: LoadingScreen

var _root: Control
var _stage: Control
var _kicker_row: HBoxContainer
var _kicker: Label
var _rules: Array[ColorRect] = []
var _word: HBoxContainer
var _letters: Array[Label] = []
var _frame: Control
var _crt: ColorRect
var _mat: ShaderMaterial
var _timeline: Tween
var _off: Tween
var _bracket := BRACKET_FROM
var _frame_alpha := 0.0
var _sheen := -1.0
var _sweep := 0.0
var _done := false
var _skipping := false
var _elapsed := 0.0
## Longest frame while it played, ms (Boot logs it: the world loads meanwhile).
var worst_frame_ms := 0.0


## Plays on this start? [param args] are the user args plus engine args.
static func wanted(args: PackedStringArray, headless: bool, tool_script: bool, movie: bool) -> bool:
	if headless or tool_script or movie:
		return false
	for arg: String in args:
		if arg.begins_with(GraphicsApi.INVITE_ARG) or arg.begins_with("--connect-lobby="):
			return false
		for no: String in NO_INTRO_ARGS:
			if arg == no or (no.ends_with("=") and arg.begins_with(no)) \
					or (not no.ends_with("=") and arg.begins_with(no + "=")):
				return false
	return true


## [method wanted] for this process.
static func should_play(tree: SceneTree) -> bool:
	return wanted(OS.get_cmdline_user_args() + OS.get_cmdline_args(),
		DisplayServer.get_name() == "headless", tree.get_script() != null,
		Engine.get_write_movie_path() != "")


func _ready() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	_play()


func is_done() -> bool:
	return _done


## Ends it: a fast switch-off, or with [param instant] at once (a join's
## card has to show).
func skip(instant: bool = false) -> void:
	if _done:
		return
	if instant:
		_finish()
		return
	if _skipping:
		return
	_skipping = true
	if _timeline != null and _timeline.is_valid():
		_timeline.kill()
	_power_off(SKIP_OFF_SECONDS)


func _input(event: InputEvent) -> void:
	if _done or _elapsed < 0.15:
		return
	var press := (event is InputEventKey and event.is_pressed() and not event.is_echo()) \
		or (event is InputEventMouseButton and event.is_pressed()) \
		or (event is InputEventJoypadButton and event.is_pressed())
	if not press:
		return
	get_viewport().set_input_as_handled()
	skip()


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed > 0.25:
		worst_frame_ms = maxf(worst_frame_ms, delta * 1000.0)
	if _frame_alpha > 0.0:
		_sweep = fmod(_sweep + delta * HudPopup.SWEEP_SPEED * 1.4, 1.0)
		_frame.queue_redraw()


# --------------------------------------------------------------------------
# Layout
# --------------------------------------------------------------------------

func _build() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Nothing under it takes clicks while it plays.
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var black := ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(black)

	# Shaken as a whole on each letter.
	_stage = Control.new()
	_stage.name = "Stage"
	_stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_stage)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.add_child(center)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 30)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(column)

	# "made by" between two rules, the HUD card's kicker line.
	_kicker_row = HBoxContainer.new()
	_kicker_row.name = "Kicker"
	_kicker_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_kicker_row.add_theme_constant_override("separation", 14)
	_kicker_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_kicker_row.modulate.a = 0.0
	column.add_child(_kicker_row)
	for i in 2:
		var rule := ColorRect.new()
		rule.color = Color(UITheme.TEXT_DIM, 0.45)
		rule.custom_minimum_size = Vector2(0, 2)
		rule.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_rules.append(rule)
	_kicker = Label.new()
	_kicker.text = KICKER
	_kicker.add_theme_font_override("font", UITheme.font_title())
	_kicker.add_theme_font_size_override("font_size", KICKER_SIZE)
	_kicker.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	_kicker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_kicker_row.add_child(_rules[0])
	_kicker_row.add_child(_kicker)
	_kicker_row.add_child(_rules[1])

	_word = HBoxContainer.new()
	_word.name = "Name"
	_word.alignment = BoxContainer.ALIGNMENT_CENTER
	_word.add_theme_constant_override("separation", 10)
	_word.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_word)
	for ch: String in NAME:
		var letter := Label.new()
		letter.text = ch
		letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		letter.add_theme_font_override("font", UITheme.font_title())
		letter.add_theme_font_size_override("font_size", NAME_SIZE)
		letter.add_theme_color_override("font_color", UITheme.ACCENT_BRIGHT)
		# The keycap's depth: a dark copy dropped under each letter.
		letter.add_theme_color_override("font_shadow_color", Color(UITheme.BORDER, 1.0))
		letter.add_theme_constant_override("shadow_offset_x", 0)
		letter.add_theme_constant_override("shadow_offset_y", 9)
		letter.mouse_filter = Control.MOUSE_FILTER_IGNORE
		letter.modulate.a = 0.0
		_word.add_child(letter)
		_letters.append(letter)

	# Brackets, sheen and sweep round the name (not in a container).
	_frame = Control.new()
	_frame.name = "Frame"
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.draw.connect(_draw_frame)
	_stage.add_child(_frame)
	_word.resized.connect(_place_frame)
	_word.item_rect_changed.connect(_place_frame)

	# The tube over everything.
	_crt = ColorRect.new()
	_crt.name = "CRT"
	_crt.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_crt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/ui_crt.gdshader") as Shader
	_mat.set_shader_parameter(&"scoped", true)
	_mat.set_shader_parameter(&"view_rect", Vector4(0, 0, 1, 1))
	_mat.set_shader_parameter(&"curvature", 0.03)
	_mat.set_shader_parameter(&"scanline_count", 300.0)
	_mat.set_shader_parameter(&"scanline_strength", 0.3)
	_mat.set_shader_parameter(&"mask_strength", 0.12)
	_mat.set_shader_parameter(&"flicker", 0.04)
	_mat.set_shader_parameter(&"brightness", 1.12)
	_mat.set_shader_parameter(&"tint", Color(0.94, 1.0, 0.96))
	_mat.set_shader_parameter(&"tube", Color.BLACK)
	_mat.set_shader_parameter(&"roll_speed", 0.28)
	_mat.set_shader_parameter(&"roll_strength", 0.06)
	_mat.set_shader_parameter(&"vignette", 0.55)
	_mat.set_shader_parameter(&"noise", 0.05)
	_mat.set_shader_parameter(&"aberration", 1.2)
	_mat.set_shader_parameter(&"open", Vector2(0.0, 0.004))
	_mat.set_shader_parameter(&"glow", 0.0)
	_crt.material = _mat
	_root.add_child(_crt)


func _place_frame() -> void:
	var r := _word.get_global_rect()
	_frame.position = r.position - _stage.get_global_rect().position
	_frame.size = r.size
	_frame.queue_redraw()


func _draw_frame() -> void:
	if _frame_alpha <= 0.0:
		return
	var w := _frame.size.x
	var h := _frame.size.y
	var tone := Color(UITheme.BRACKET, _frame_alpha)
	HudPopup.paint_sheen(_frame, w, h, _sheen)
	_paint_sweep_around(w, h)
	HudPopup.paint_brackets(_frame, w, h, _bracket, tone, BRACKET_LEN, BRACKET_W)


## The HUD card's sweep, run round the bracket line instead of the face.
func _paint_sweep_around(w: float, h: float) -> void:
	_frame.draw_set_transform(Vector2(-_bracket, -_bracket))
	HudPopup.paint_sweep(_frame, w + _bracket * 2.0, h + _bracket * 2.0, _sweep, UITheme.BRACKET,
		_frame_alpha * 0.55, 2.0)
	_frame.draw_set_transform(Vector2.ZERO)


# --------------------------------------------------------------------------
# Timeline
# --------------------------------------------------------------------------

func _play() -> void:
	_timeline = create_tween()
	_timeline.tween_interval(POWER_ON_AT)
	_timeline.tween_callback(_power_on)
	_timeline.tween_interval(KICKER_AT - POWER_ON_AT)
	_timeline.tween_callback(_show_kicker)
	_timeline.tween_interval(LETTER_AT - KICKER_AT)
	for i in _letters.size():
		_timeline.tween_callback(_slam.bind(i))
		if i < _letters.size() - 1:
			_timeline.tween_interval(LETTER_GAP)
	_timeline.tween_interval(FRAME_AT - LETTER_AT - LETTER_GAP * float(_letters.size() - 1))
	_timeline.tween_callback(_show_frame)
	_timeline.tween_interval(POWER_OFF_AT - FRAME_AT)
	_timeline.tween_callback(_power_off.bind(POWER_OFF_SECONDS))


## A bright line opens across the tube, then the picture opens out of it.
func _power_on() -> void:
	Sfx.play_ui(&"intro_on", -8.0)
	var t := create_tween()
	t.tween_method(_set_open, Vector2(0.0, 0.004), Vector2(1.0, 0.004), 0.13)\
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	t.parallel().tween_method(_set_glow, 0.0, 1.6, 0.08)
	t.tween_method(_set_open, Vector2(1.0, 0.004), Vector2.ONE, 0.24)\
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	# The line is bright; the picture it opens into only flashes.
	t.parallel().tween_method(_set_glow, 0.7, 0.0, 0.16)\
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)


## The kicker unfolds like a HUD card and types in; the rules grow out of it.
func _show_kicker() -> void:
	Sfx.play_ui(&"ui_open", -10.0)
	_kicker.visible_ratio = 0.0
	Juicy.pop_in(_kicker_row)
	var t := create_tween()
	t.tween_property(_kicker, ^"visible_ratio", 1.0, 0.3)
	for rule: ColorRect in _rules:
		t.parallel().tween_property(rule, ^"custom_minimum_size:x", 56.0, 0.42)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## One letter slams in from big: squash on impact, elastic settle, the whole
## card shakes, the fringe spikes and the tube flashes.
func _slam(i: int) -> void:
	var letter := _letters[i]
	letter.pivot_offset = letter.size * 0.5
	letter.scale = Vector2.ONE * SLAM_FROM
	letter.rotation = deg_to_rad(-7.0 if i % 2 == 0 else 6.0)
	letter.modulate.a = 0.0
	var t := create_tween()
	t.tween_property(letter, ^"modulate:a", 1.0, SLAM_IN * 0.6)
	t.parallel().tween_property(letter, ^"scale", Vector2(1.08, SLAM_SQUASH), SLAM_IN)\
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	t.parallel().tween_property(letter, ^"rotation", 0.0, SLAM_IN)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_callback(_impact.bind(i))
	t.tween_property(letter, ^"scale", Vector2.ONE, 0.42)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


func _impact(i: int) -> void:
	Sfx.play_ui(&"intro_hit", -4.0, 0.92 + 0.1 * float(i))
	_stage.position = Vector2.ZERO
	Juicy.shake(_stage, 7.0 + 3.0 * float(i), 0.26)
	var t := create_tween()
	t.tween_method(_set_aberration, 9.0 + 3.0 * float(i), 1.2, 0.38)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.parallel().tween_method(_set_glow, 0.1, 0.0, 0.18)


## Brackets close in round the name with the HUD card's overshoot, the sheen
## crosses it and the sweep starts round the brackets.
func _show_frame() -> void:
	Sfx.play_ui(&"ui_click", -12.0)
	_place_frame()
	var t := create_tween()
	t.tween_method(_set_frame_alpha, 0.0, 1.0, 0.12)
	t.parallel().tween_method(_set_bracket, BRACKET_FROM, BRACKET_TO, 0.34)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.parallel().tween_method(_set_sheen, 0.0, 1.0, 0.75)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


## The picture folds into a bright line, the line into a dot, then black.
func _power_off(seconds: float) -> void:
	if _done or (_off != null and _off.is_valid()):
		return
	Sfx.play_ui(&"intro_off", -8.0)
	var open := _mat.get_shader_parameter(&"open") as Vector2
	_off = create_tween()
	_off.tween_method(_set_open, open, Vector2(1.0, 0.004), seconds * 0.5)\
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	# Brightens only as it gets thin: a line, never a white slab.
	_off.parallel().tween_method(_set_glow, 0.0, 1.8, seconds * 0.5)\
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	_off.tween_method(_set_open, Vector2(1.0, 0.004), Vector2(0.0, 0.004), seconds * 0.35)\
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	_off.tween_method(_set_glow, 1.8, 0.0, seconds * 0.15)
	_off.tween_callback(_finish)


func _finish() -> void:
	if _done:
		return
	_done = true
	if _timeline != null and _timeline.is_valid():
		_timeline.kill()
	if _off != null and _off.is_valid():
		_off.kill()
	set_process(false)
	set_process_input(false)
	visible = false
	if loading != null and is_instance_valid(loading):
		loading.begin(LoadingScreen.FADE_SECONDS)
	finished.emit()
	queue_free()


func _set_open(value: Vector2) -> void:
	_mat.set_shader_parameter(&"open", value)


func _set_glow(value: float) -> void:
	_mat.set_shader_parameter(&"glow", value)


func _set_aberration(value: float) -> void:
	_mat.set_shader_parameter(&"aberration", value)


func _set_bracket(value: float) -> void:
	_bracket = value
	_frame.queue_redraw()


func _set_frame_alpha(value: float) -> void:
	_frame_alpha = value
	_frame.queue_redraw()


func _set_sheen(value: float) -> void:
	_sheen = value
	_frame.queue_redraw()
