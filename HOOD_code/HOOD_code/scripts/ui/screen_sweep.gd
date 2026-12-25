class_name ScreenSweep
extends CanvasLayer

## The HUD card's outline sweep ([method HudPopup.paint_sweep]: two lights
## with fading tails chasing each other) run round the edges of the whole
## screen. The HUD plays it in heist red on every peer when a heist or mission
## goes live ([signal Heists.heist_started]): it fades in, each light runs one
## lap and it fades out, [constant SECONDS] in all.
## Sits on its own layer over the HUD and windows, ignores the mouse, and hugs
## the very edge so it covers nothing. A second play while it runs keeps the
## one sweep going instead of stacking a new one. Off with UI animations
## ([method Juicy.enabled]) and while the HUD is hidden.

const LAYER := 5
const SECONDS := 3.0
const FADE_IN := 0.25
const FADE_OUT := 0.6
## The heist timer's red.
const HEIST_RED := Color(0.96, 0.18, 0.16)
## Line width at 1080 px of screen height; it scales with the height.
const LINE_AT_1080 := 4.0
## A wider, fainter pass under the line so it reads at screen size.
const GLOW_WIDTH := 3.5
const GLOW_ALPHA := 0.28
## A play that lands while the player is still loading in waits this long
## (ms) for gameplay before it is dropped.
const HOLD_MS := 15000

var tone := HEIST_RED
var _frame: Control
var _t := -1.0
var _held_at := -1


func _ready() -> void:
	name = "ScreenSweep"
	layer = LAYER
	visible = false
	_frame = Control.new()
	_frame.name = "Frame"
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	_frame.draw.connect(_draw_frame)
	add_child(_frame)
	set_process(false)


func is_playing() -> bool:
	return _t >= 0.0


## Starts the sweep in [param color]. While one runs it carries on at full
## strength for another [constant SECONDS] (no second sweep on top).
func play(color: Color = HEIST_RED) -> void:
	if not Juicy.enabled():
		return
	if not UIManager.gameplay_active:
		_held_at = Time.get_ticks_msec()
		tone = color
		set_process(true)
		return
	_held_at = -1
	tone = color
	_t = minf(_t, FADE_IN) if is_playing() else 0.0
	visible = true
	set_process(true)
	_frame.queue_redraw()


func stop() -> void:
	_t = -1.0
	_held_at = -1
	visible = false
	set_process(false)


## 0..1 strength right now (fade in, hold, fade out).
func strength() -> float:
	if not is_playing():
		return 0.0
	return clampf(minf(_t / FADE_IN, (SECONDS - _t) / FADE_OUT), 0.0, 1.0)


func _process(delta: float) -> void:
	if _held_at >= 0:
		if Time.get_ticks_msec() - _held_at > HOLD_MS:
			stop()
		elif UIManager.gameplay_active:
			play(tone)
		return
	_t += delta
	if _t >= SECONDS:
		stop()
		return
	var hud := get_parent() as CanvasItem
	visible = hud == null or hud.is_visible_in_tree()
	_frame.queue_redraw()


func _draw_frame() -> void:
	var a := strength()
	if a <= 0.0:
		return
	var screen := _frame.size
	var w := maxf(2.0, roundf(LINE_AT_1080 * screen.y / 1080.0))
	# Inset by the line so the whole stroke and the heads stay on screen.
	var inset := w
	var lap := fmod(_t / SECONDS, 1.0)
	var size := screen - Vector2(inset, inset) * 2.0
	_frame.draw_set_transform(Vector2(inset, inset))
	HudPopup.paint_sweep(_frame, size.x, size.y, lap, tone, a * GLOW_ALPHA, w * GLOW_WIDTH)
	HudPopup.paint_sweep(_frame, size.x, size.y, lap, tone, a, w)
	_frame.draw_set_transform(Vector2.ZERO)
