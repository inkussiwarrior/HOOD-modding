class_name LoadingScreen
extends CanvasLayer

## Full-screen loading card: the location shots in [constant SHOTS] drift
## behind it one after another ([PictureDrift], the PLAN A HEIST backdrop's
## cross-fade and settle), with the step line and progress bar in the bottom-left
## corner and [ESC] Cancel at the bottom centre. [Boot] shows it while the
## world loads at start-up, while it rebuilds the title world after a session
## ends, and from a JOIN click until the joined player is live
## ("CONNECTING..." first).
##
##   LoadingScreen.current.begin()          # black, 0 %
##   LoadingScreen.current.set_progress(0.5)
##   LoadingScreen.current.creep_to(0.9)    # drifts there while nothing reports
##   await LoadingScreen.current.finish()   # fills to 100 %, fades out
##   LoadingScreen.current.cancel()         # fades out where it stands


## Shown in turn under the bar while the world loads, instead of the dry step
## names. "Saving" / "Leaving" / "Connecting" still say what they do
## ([constant PLAIN_STEPS]).
const QUIPS: PackedStringArray = [
	"Cooking up hotdogs", "Boiling some eggs", "Preparing the cash", "Counting the rent money",
	"Ironing the money", "Feeding the pigeons", "Teaching the cops to drive", "Bribing the landlord",
	"Hiding the oregano", "Waking up the night bus", "Filling the potholes, badly", "Polishing the getaway van",
	"Stacking the money printers", "Tuning the car radios", "Rolling up the newspapers",
	"Sweeping the Harbour Boys off the corner", "Putting the kebab back together", "Finding Gerald's trolley",
]
const PLAIN_STEPS: PackedStringArray = ["Saving", "Leaving", "Connecting"]
## Seconds each quip stays.
const QUIP_SECONDS := 1.6
## Bar fraction per second while it creeps ([method creep_to]).
const CREEP_RATE := 0.05
## Fade of [method cancel].
const CANCEL_SECONDS := 0.2
## Gap from the screen edges to the corner stack and the [ESC] Cancel chip.
const EDGE := 56.0
## The corner stack's widest, and the room it leaves clear either side of
## the bottom centre (where [ESC] Cancel sits).
const CORNER_W := 620.0
const CENTER_CLEAR := 150.0
## Seconds each shot holds before the next fades in; it keeps drifting the
## whole time ([constant SHOT_ZOOM], toward a random side).
const SHOT_SECONDS := 6.0
const SHOT_FADE := 0.8
const SHOT_ZOOM := 1.1
const FADE_SECONDS := 0.35
## How quickly the bar catches up to the reported progress.
const BAR_EASE := 6.0
## Longest [method finish] waits for the bar to fill before it fades anyway.
const FILL_WAIT_SECONDS := 3.0
## The shots behind the card, in turn (day, dusk and night mixed): Brookhatten
## (the avenue by day, by neon and in traffic, The Square, Kastel HQ, the
## harbour basin / warehouse / sunk yard, the bank plaza, the Midtown tower,
## the parking garage, Car Pimp, the mini mart row, the gas station, the
## scrap yard and its salvage garage, the black market's Tower Row front and
## armory, the casino, Tower Row from above, a rooftop, the Second Gear Motors
## forecourt), 1920x1080, rendered in
## game at max settings (View distance ULTRA, Shadows HIGH, Pixelation 1/1,
## dither off) with the HUD hidden. Re-render with the git-ignored
## `tools/video/loading_shots.gd`. Smoke `_test_loading_shots`.
const SHOTS: PackedStringArray = [
	"res://assets/UI/Loading/avenue_billboards_day.png",
	"res://assets/UI/Loading/black_market_armory.png",
	"res://assets/UI/Loading/kastel_hq_dusk.png",
	"res://assets/UI/Loading/avenue_neon_night.png",
	"res://assets/UI/Loading/scrap_yard_wrecks_day.png",
	"res://assets/UI/Loading/sewer_casino.png",
	"res://assets/UI/Loading/tower_row_aerial_dusk.png",
	"res://assets/UI/Loading/carpimp_night.png",
	"res://assets/UI/Loading/harbour_basin_morning.png",
	"res://assets/UI/Loading/black_market_tower_row_night.png",
	"res://assets/UI/Loading/harbour_warehouse_dusk.png",
	"res://assets/UI/Loading/the_square_noon.png",
	"res://assets/UI/Loading/gas_station_night.png",
	"res://assets/UI/Loading/scrap_yard_salvage.png",
	"res://assets/UI/Loading/midtown_tower_day.png",
	"res://assets/UI/Loading/mart_row_night.png",
	"res://assets/UI/Loading/harbour_sunk_yard.png",
	"res://assets/UI/Loading/avenue_traffic_night.png",
	"res://assets/UI/Loading/bank_plaza_day.png",
	"res://assets/UI/Loading/second_gear_motors_night.png",
	"res://assets/UI/Loading/rooftop_avenue_dusk.png",
	"res://assets/UI/Loading/parking_garage_night.png",
]

static var current: LoadingScreen

var _root: Control
var _bar_fill: ColorRect
var _bar_back: ColorRect
var _percent: Label
var _status: Label

var _target := 0.0
var _shown := 0.0
var _active := false
var _quips := false
var _quip_time := 0.0
var _quip_index := -1
var _creep_limit := 0.0
var _fade: Tween
## [ESC] Cancel under the step line ([method offer_cancel]).
var _cancel_slot: Control
var _cancel_action: Callable
var _corner: Control
## Location shots behind the card ([method _shot_paths]).
var _drift: PictureDrift
var _shots: PackedStringArray = []
var _shot_index := -1
## The shot loading on a thread, "" when none.
var _shot_loading := ""
## Headless: [member _shot_loading] loaded on the main thread (the dummy
## renderer's texture RIDs are not thread safe).
var _shot_sync: Texture2D
var _shot_time := 0.0


func _enter_tree() -> void:
	current = self


func _exit_tree() -> void:
	if current == self:
		current = null


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	visible = false
	set_process(false)


func is_active() -> bool:
	return _active


## Shows the card with an empty bar: at once, fully opaque, or
## fading in over [param fade_in] seconds (after the [BootIntro]).
## Already showing: keeps the current bar.
func begin(fade_in: float = 0.0) -> void:
	if _fade != null and _fade.is_valid():
		# Fading out: stay up instead.
		_fade.kill()
		_root.modulate.a = 1.0
	if _active:
		return
	_active = true
	_target = 0.0
	_shown = 0.0
	_creep_limit = 0.0
	_root.modulate.a = 1.0
	if fade_in > 0.0:
		# Its own tween: a second begin() while it fades in leaves it be.
		_root.modulate.a = 0.0
		create_tween().tween_property(_root, "modulate:a", 1.0, fade_in)
	_status.text = ""
	_quips = false
	_quip_index = -1
	offer_cancel(Callable())
	visible = true
	_apply_bar()
	_shot_time = SHOT_SECONDS
	_queue_shot()
	set_process(true)


## [param value] is 0..1. The bar never moves backwards.
func set_progress(value: float) -> void:
	_target = maxf(_target, clampf(value, 0.0, 1.0))


## While nothing reports progress (waiting on the host), the bar drifts up
## to [param limit] at [constant CREEP_RATE].
func creep_to(limit: float) -> void:
	_creep_limit = clampf(limit, 0.0, 1.0)


## A keycap chip ([ESC] Cancel) under the step line; Esc runs [param action].
## An empty Callable takes it away.
func offer_cancel(action: Callable) -> void:
	_cancel_action = action
	if _cancel_slot != null:
		_cancel_slot.modulate.a = 1.0 if action.is_valid() else 0.0


func cancel_offered() -> bool:
	return _cancel_action.is_valid()


func _input(event: InputEvent) -> void:
	if not _active or not _cancel_action.is_valid() or not event.is_action_pressed(&"ui_pause"):
		return
	get_viewport().set_input_as_handled()
	var action := _cancel_action
	offer_cancel(Callable())
	action.call()


## Small line under the bar. [constant PLAIN_STEPS] show as they are; any
## other step turns on the rotating jokes ([constant QUIPS]).
func set_status(text: String) -> void:
	var was_quips := _quips
	_quips = text != "" and not PLAIN_STEPS.has(text)
	if _quips:
		# A plain step ("CONNECTING...") or an empty line gives way at once.
		if not was_quips or _quip_index < 0:
			_next_quip()
		return
	_status.text = Loc.upper(Loc.text(text)) + "..." if text != "" else ""


func status_text() -> String:
	return _status.text


func _next_quip() -> void:
	_quip_time = 0.0
	var pick := randi() % QUIPS.size()
	if QUIPS.size() > 1 and pick == _quip_index:
		pick = (pick + 1) % QUIPS.size()
	_quip_index = pick
	_status.text = Loc.upper(Loc.text(QUIPS[pick])) + "..."


## Waits until the bar has caught up (at most half a second), so it reads
## right before a step that blocks the main thread.
func settle() -> void:
	var waited := 0.0
	while _target - _shown > 0.01 and waited < 0.5 and is_inside_tree():
		await get_tree().process_frame
		waited += get_process_delta_time()
	# One more frame so that state is what is on screen.
	await get_tree().process_frame


## Fills the bar, holds a beat, then fades out and hides.
func finish() -> void:
	if not _active:
		return
	set_progress(1.0)
	# Bounded: the card never stays up because its own bar did not move.
	var waited := 0.0
	while _shown < 0.995 and is_inside_tree() and waited < FILL_WAIT_SECONDS:
		await get_tree().process_frame
		waited += get_process_delta_time()
	_shown = 1.0
	_apply_bar()
	_status.text = ""
	_quips = false
	await get_tree().create_timer(0.15).timeout
	if not _active:
		return
	await _fade_out(FADE_SECONDS)


## Takes the card down where it stands, no fill (a join that failed).
func cancel() -> void:
	if not _active:
		return
	_status.text = ""
	_quips = false
	await _fade_out(CANCEL_SECONDS)


func _fade_out(seconds: float) -> void:
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_fade = create_tween()
	_fade.tween_property(_root, "modulate:a", 0.0, seconds)
	await _fade.finished
	_active = false
	visible = false
	set_process(false)
	_drift.stop()


func _process(delta: float) -> void:
	_shot_time += delta
	_pump_shot()
	if _target < _creep_limit:
		_target = minf(_creep_limit, _target + CREEP_RATE * delta)
	_shown = lerpf(_shown, _target, 1.0 - exp(-BAR_EASE * delta))
	if _target - _shown < 0.002:
		_shown = _target
	_apply_bar()
	if _quips:
		_quip_time += delta
		if _quip_time >= QUIP_SECONDS:
			_next_quip()


func _apply_bar() -> void:
	if _bar_fill == null:
		return
	_bar_fill.size = Vector2(_bar_back.size.x * _shown, _bar_back.size.y)
	_percent.text = "%d%%" % roundi(_shown * 100.0)


# --------------------------------------------------------------------------
# Layout
# --------------------------------------------------------------------------

func _build() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var black := ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(black)

	_drift = PictureDrift.new()
	_drift.name = "Shots"
	_drift.fade_seconds = SHOT_FADE
	_drift.drift_zoom = SHOT_ZOOM
	_drift.drift_seconds = SHOT_SECONDS + SHOT_FADE * 2.0
	_drift.drift_trans = Tween.TRANS_SINE
	_drift.drift_ease = Tween.EASE_IN_OUT
	_drift.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(_drift)
	var shade := Control.new()
	shade.name = "Shade"
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.draw.connect(_draw_shade.bind(shade))
	shade.resized.connect(shade.queue_redraw)
	_drift.add_child(shade)

	# Bottom left, top down: the step line and the bar.
	_corner = VBoxContainer.new()
	_corner.name = "Corner"
	_corner.anchor_top = 1.0
	_corner.anchor_bottom = 1.0
	_corner.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_corner.alignment = BoxContainer.ALIGNMENT_END
	_corner.add_theme_constant_override("separation", 6)
	_corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_corner)
	_root.resized.connect(_layout_corner)

	_status = Label.new()
	_status.add_theme_font_override("font", UITheme.font_title())
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", UITheme.TEXT)
	_corner.add_child(_status)

	var bar_row := HBoxContainer.new()
	bar_row.add_theme_constant_override("separation", 12)
	_corner.add_child(bar_row)

	var frame := PanelContainer.new()
	var frame_style := StyleBoxFlat.new()
	frame_style.bg_color = Color(0, 0, 0, 0.6)
	frame_style.border_color = UITheme.ACCENT_DIM
	frame_style.set_border_width_all(1)
	frame_style.set_content_margin_all(3)
	frame.add_theme_stylebox_override("panel", frame_style)
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar_row.add_child(frame)

	_bar_back = ColorRect.new()
	_bar_back.color = Color(1, 1, 1, 0.06)
	_bar_back.custom_minimum_size = Vector2(0, 8)
	frame.add_child(_bar_back)
	_bar_fill = ColorRect.new()
	_bar_fill.color = UITheme.ACCENT
	_bar_back.add_child(_bar_fill)
	_bar_back.resized.connect(_apply_bar)

	_percent = Label.new()
	_percent.custom_minimum_size = Vector2(48, 0)
	_percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_percent.add_theme_font_override("font", UITheme.font_title())
	_percent.add_theme_font_size_override("font_size", 16)
	_percent.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	bar_row.add_child(_percent)

	# Bottom centre, level with the bar.
	_cancel_slot = CenterContainer.new()
	_cancel_slot.name = "Cancel"
	_cancel_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cancel_slot.anchor_left = 0.5
	_cancel_slot.anchor_right = 0.5
	_cancel_slot.anchor_top = 1.0
	_cancel_slot.anchor_bottom = 1.0
	_cancel_slot.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_cancel_slot.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_cancel_slot.offset_top = -EDGE - 30.0
	_cancel_slot.offset_bottom = -EDGE + 8.0
	_cancel_slot.modulate.a = 0.0
	# ui_pause stays Escape (not rebindable).
	_cancel_slot.add_child(InputHints.make_chip("ESC", "Cancel"))
	_root.add_child(_cancel_slot)
	_layout_corner()


## The corner stack: [constant EDGE] from the left and bottom, at most
## [constant CORNER_W] wide and never into the bottom centre.
func _layout_corner() -> void:
	var w := minf(CORNER_W, _root.size.x * 0.5 - CENTER_CLEAR - EDGE)
	_corner.offset_left = EDGE
	_corner.offset_right = EDGE + maxf(w, 200.0)
	_corner.offset_bottom = -EDGE
	_corner.offset_top = -EDGE


## Darkens the shots so the corner reads: a light dim all over, then the
## PLAN A HEIST bands from the left and the bottom.
func _draw_shade(c: Control) -> void:
	var w := c.size.x
	var h := c.size.y
	c.draw_rect(Rect2(Vector2.ZERO, c.size), Color(0, 0, 0, 0.18))
	PictureDrift.shade_band(c, Rect2(0, 0, w * 0.6, h), 0.7, 0.0, true)
	var low := h * 0.5
	PictureDrift.shade_band(c, Rect2(0, h - low, w, low), 0.0, 0.9, false)


# --------------------------------------------------------------------------
# Shots
# --------------------------------------------------------------------------

## The [constant SHOTS] that exist. The catalogs' heist and listing pictures
## stay on the MISSIONS and REAL ESTATE pages, not here.
static func _shot_paths() -> PackedStringArray:
	var out: PackedStringArray = []
	for path: String in SHOTS:
		if ResourceLoader.exists(path):
			out.append(path)
	return out


## Starts the next shot loading on a thread (one at a time).
func _queue_shot() -> void:
	if _shot_loading != "":
		return
	if _shots.is_empty():
		_shots = _shot_paths()
		if _shots.is_empty():
			return
		_shot_index = randi() % _shots.size()
	_shot_index = (_shot_index + 1) % _shots.size()
	var path := _shots[_shot_index]
	if DisplayServer.get_name() == "headless":
		_shot_sync = load(path) as Texture2D
		_shot_loading = path
	elif ResourceLoader.load_threaded_request(path, "Texture2D") == OK:
		_shot_loading = path


## Shows the loaded shot once the current one has had its time, then queues
## the one after.
func _pump_shot() -> void:
	if _shot_loading == "" or _shot_time < SHOT_SECONDS:
		return
	var state := ResourceLoader.THREAD_LOAD_LOADED
	if _shot_sync == null:
		state = ResourceLoader.load_threaded_get_status(_shot_loading)
	if state == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return
	var path := _shot_loading
	_shot_loading = ""
	var tex: Texture2D = _shot_sync
	_shot_sync = null
	if tex == null and state == ResourceLoader.THREAD_LOAD_LOADED:
		tex = ResourceLoader.load_threaded_get(path) as Texture2D
	if tex != null:
		_shot_time = 0.0
		var pan := Vector2(randf_range(-1.0, 1.0), randf_range(-0.6, 0.6))
		_drift.show_texture(tex, false, pan)
	_queue_shot()


## The shot on screen now (tests, captures).
func shot() -> Texture2D:
	return _drift.texture() if _drift != null else null
