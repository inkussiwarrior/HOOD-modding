@tool
class_name ShopSign
extends Node3D

## Box sign with a line of text, built when the node enters the tree.
## A flat sign hangs on a wall and reads from +Z. A vertical blade sticks out
## from the wall along +Z on two brackets, with the letters stacked so it reads
## from both directions along the street.
##
## The sign shows [member text] in the player's language (with
## [member text_context]) and sizes its board from that shown text; it
## rebuilds when the language changes. A language that keeps a sign English
## translates it as itself.

const FONT := preload("res://fonts/ari-w9500-condensed-bold.ttf")
const FONT_SIZE := 64
const DEPTH := 0.16
const BLADE_GAP := 0.3
const VISIBLE_RANGE := 150.0

@export var text := "SHOP":
	set(value):
		text = value
		_rebuild()
## msgctxt of [member text] when the word is also UI text ("VIDEO" is a shop
## here, the graphics tab in Settings).
@export var text_context: StringName = &"":
	set(value):
		text_context = value
		_rebuild()
@export var vertical := false:
	set(value):
		vertical = value
		_rebuild()
@export var board_color := Color(0.08, 0.08, 0.1):
	set(value):
		board_color = value
		_rebuild()
@export var text_color := Color(1.0, 0.82, 0.3):
	set(value):
		text_color = value
		_rebuild()
## Brightness of the letters; above 1 they bloom like neon tubes.
@export_range(0.5, 6.0, 0.1) var glow := 2.4:
	set(value):
		glow = value
		_rebuild()
## Lightbox: the board glows and the letters are printed on it.
@export var lit_board := false:
	set(value):
		lit_board = value
		_rebuild()
@export_range(0.15, 2.0, 0.05) var letter_height := 0.5:
	set(value):
		letter_height = value
		_rebuild()

var _parts: Array[Node] = []
## The text the board was last built for.
var _built_for := ""


func _ready() -> void:
	_rebuild()


func _notification(what: int) -> void:
	# The notification arrives while the tree walks its nodes: no adding or
	# freeing children there, so the board rebuilds after.
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready() and _shown() != _built_for:
		_built_for = _shown()
		_rebuild.call_deferred()


## [member text] as the player reads it (English in the editor).
func _shown() -> String:
	if Engine.is_editor_hint():
		return text
	return atr(text, text_context)


func _rebuild() -> void:
	if not is_inside_tree():
		return
	var shown := _shown()
	_built_for = shown
	for part: Node in _parts:
		if is_instance_valid(part):
			part.free()
	_parts.clear()
	var em := letter_height / 0.7
	var board_mat := StandardMaterial3D.new()
	board_mat.albedo_color = board_color
	board_mat.roughness = 0.8
	if lit_board:
		board_mat.emission_enabled = true
		board_mat.emission = board_color
		board_mat.emission_energy_multiplier = glow * 0.5
	var ink := text_color if lit_board else Color(text_color.r * glow, text_color.g * glow, text_color.b * glow)
	if vertical:
		var letters := shown.strip_edges().replace(" ", "")
		var count := maxi(letters.length(), 1)
		var width := em * 1.25
		var height := count * em * 0.95 + em * 0.6
		var mid := BLADE_GAP + width * 0.5
		_box(Vector3(DEPTH, height, width), Vector3(0.0, 0.0, mid), board_mat)
		var metal := StandardMaterial3D.new()
		metal.albedo_color = Color(0.12, 0.12, 0.12)
		for y: float in [height * 0.5 - em * 0.25, -height * 0.5 + em * 0.25]:
			_box(Vector3(0.05, 0.05, BLADE_GAP), Vector3(0.0, y, BLADE_GAP * 0.5), metal)
		var stacked := "\n".join(letters.split(""))
		for side: float in [1.0, -1.0]:
			var label := _label(stacked, ink)
			label.line_spacing = -10.0
			label.position = Vector3(side * (DEPTH * 0.5 + 0.012), 0.0, mid)
			label.rotation.y = side * PI * 0.5
	else:
		# A translated line also fits its measured width: wide glyphs (Chinese,
		# Japanese) take more than the half em a Latin capital gets. English
		# boards keep their size.
		var run := shown.length() * em * 0.5
		if shown != text:
			run = maxf(run, FONT.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
				* letter_height / (0.7 * FONT_SIZE))
		var width := maxf(run + em * 0.9, em * 1.6)
		var height := em * 1.45
		_box(Vector3(width, height, DEPTH), Vector3(0.0, 0.0, DEPTH * 0.5), board_mat)
		var label := _label(shown, ink)
		label.position = Vector3(0.0, 0.0, DEPTH + 0.012)


func _box(size: Vector3, pos: Vector3, mat: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.material_override = mat
	inst.position = pos
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	PropCuller.scale_range(inst, VISIBLE_RANGE)
	add_child(inst)
	_parts.append(inst)


func _label(value: String, ink: Color) -> Label3D:
	var label := Label3D.new()
	# Already in the player's language (and stacked on a blade).
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.text = value
	label.font = FONT
	label.font_size = FONT_SIZE
	label.pixel_size = letter_height / (0.7 * FONT_SIZE)
	label.modulate = ink
	label.outline_size = 0
	label.double_sided = false
	label.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	label.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	PropCuller.scale_range(label, VISIBLE_RANGE)
	add_child(label)
	_parts.append(label)
	return label
