class_name PictureDrift
extends Control

## A full-rect picture that cross-fades to the next one, which settles from a
## slight zoom (and an optional pan) while it shows. The PLAN A HEIST backdrop
## and the loading screens use it.
##
##   var drift := PictureDrift.new()
##   drift.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
##   add_child(drift)
##   drift.show_texture(tex)                 # fades in over the old one
##   drift.show_texture(tex, true)           # greyed (a locked job)
##   drift.show_texture(tex, false, Vector2(1, -0.5))  # drifts in from a side
##
## Children added after the two pictures (a shade) stay on top of them.

const GREY_SHADER := preload("res://shaders/ui_grey.gdshader")

## Seconds the new picture takes to fade in.
var fade_seconds := 0.45
## A new picture starts this much zoomed in and settles to 1 over
## [member drift_seconds].
var drift_zoom := 1.05
var drift_seconds := 9.0
var drift_trans := Tween.TRANS_QUART
var drift_ease := Tween.EASE_OUT

## The two pictures that swap; [member front] is on top.
var pictures: Array[TextureRect] = []
var front := 0
var _tween: Tween


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in 2:
		var pic := TextureRect.new()
		pic.name = "Picture%d" % i
		pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pic.modulate.a = 0.0
		# Greyed on the GPU: a CPU grey copy of a full-screen picture cost
		# ~27 ms on the first look.
		var grey := ShaderMaterial.new()
		grey.shader = GREY_SHADER
		pic.material = grey
		pic.resized.connect(func() -> void: pic.pivot_offset = pic.size * 0.5)
		add_child(pic)
		pictures.append(pic)


## The texture on top now.
func texture() -> Texture2D:
	return pictures[front].texture


## Fades [param tex] in over the current picture. [param pan] (-1..1 per
## axis) starts it shifted toward that side; it drifts back to the middle
## while the zoom settles, so the edges stay covered.
func show_texture(tex: Texture2D, grey: bool = false, pan: Vector2 = Vector2.ZERO) -> void:
	var old := pictures[front]
	front = 1 - front
	var pic := pictures[front]
	pic.texture = tex
	(pic.material as ShaderMaterial).set_shader_parameter(&"grey", 1.0 if grey else 0.0)
	move_child(pic, 1)
	stop()
	pic.pivot_offset = pic.size * 0.5
	if not Juicy.enabled():
		pic.modulate.a = 1.0
		pic.scale = Vector2.ONE
		pic.position = Vector2.ZERO
		old.modulate.a = 0.0
		return
	pic.modulate.a = 0.0
	pic.scale = Vector2.ONE * drift_zoom
	var shift := pan.clampf(-1.0, 1.0) * pic.size * (drift_zoom - 1.0) * 0.5
	pic.position = shift
	_tween = create_tween()
	_tween.set_parallel(true)
	_tween.tween_property(pic, ^"modulate:a", 1.0, fade_seconds)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_tween.tween_property(pic, ^"scale", Vector2.ONE, drift_seconds)\
		.set_trans(drift_trans).set_ease(drift_ease)
	if shift != Vector2.ZERO:
		_tween.tween_property(pic, ^"position", Vector2.ZERO, drift_seconds)\
			.set_trans(drift_trans).set_ease(drift_ease)
	_tween.tween_property(old, ^"modulate:a", 0.0, fade_seconds * 0.6)\
		.set_delay(fade_seconds * 0.4)


## Freezes the drift where it stands.
func stop() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()


## A black band fading from [param from] to [param to] alpha over [param r],
## left to right ([param across]) or top to bottom. Shades over pictures.
static func shade_band(c: CanvasItem, r: Rect2, from: float, to: float, across: bool) -> void:
	var a := Color(0, 0, 0, from)
	var b := Color(0, 0, 0, to)
	var colors := PackedColorArray([a, b, b, a]) if across else PackedColorArray([a, a, b, b])
	c.draw_polygon(PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end,
		Vector2(r.position.x, r.end.y)]), colors)
