@tool
class_name GraffitiSpot
extends Node3D

## A wall spot for community graffiti ([Graffiti] picks what it shows when
## the world loads). Put the node on the wall face with +Z pointing out of the
## wall; the image is centred on it, flat, [member size] metres along its
## longest side and [constant OFFSET] off the wall. In the editor it previews
## the first image of its pool (or of the folder).

const GROUP := &"graffiti_spot"
const OFFSET := 0.015
## Draw range at the default View distance (scaled by the setting).
const DRAW_RANGE := 70.0

## Longest side of the image, in metres.
@export_range(0.5, 6.0, 0.05, "suffix:m") var size := 2.0:
	set(value):
		size = value
		_preview()
## Image file names from the folder this spot may show ("pig.png"). Empty,
## or none of them in the folder: any image.
@export var pool := PackedStringArray():
	set(value):
		pool = value
		_preview()

## The image shown now ("" when blank).
var image := ""
var _paint: MeshInstance3D


func _ready() -> void:
	add_to_group(GROUP)
	_preview()


## The images of [param images] this spot may show.
func allowed(images: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for file: String in pool:
		if file in images:
			out.append(file)
	return out if not out.is_empty() else images


## Shows one image from the folder; "" or a missing image leaves it blank.
func show_image(file: String) -> void:
	var mat := Graffiti.material_for(file)
	image = file if mat != null else ""
	if mat == null:
		if _paint != null:
			_paint.visible = false
		return
	if _paint == null:
		_paint = MeshInstance3D.new()
		_paint.name = "Paint"
		_paint.mesh = Graffiti.quad()
		_paint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if not Engine.is_editor_hint():
			PropCuller.scale_range(_paint, DRAW_RANGE)
		add_child(_paint)
	_paint.material_override = mat
	var extent := extents()
	_paint.transform = Transform3D(Basis.from_scale(Vector3(extent.x, extent.y, 1.0)), Vector3(0.0, 0.0, OFFSET))
	_paint.visible = true


## Width and height of the image shown (or [member size] square when blank).
func extents() -> Vector2:
	var mat := Graffiti.material_for(image)
	var tex := mat.albedo_texture if mat != null else null
	if tex == null or tex.get_height() <= 0:
		return Vector2(size, size)
	var aspect := float(tex.get_width()) / float(tex.get_height())
	return Vector2(size, size / aspect) if aspect >= 1.0 else Vector2(size * aspect, size)


func paint() -> MeshInstance3D:
	return _paint


func _preview() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	var all := Graffiti.images()
	var choices := allowed(all)
	show_image(choices[0] if not choices.is_empty() else "")
