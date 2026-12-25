class_name DialogueBubble
extends Node3D

## A short line of speech floating above a character's head.
##
## Uses Label3D rather than a screen-space Control: it costs one draw call, it
## occludes correctly against geometry, and every player in the session sees it
## in the right place without any extra networking.

const FADE_DISTANCE := 16.0

@export var line_duration: float = 3.2
@export var text_size: float = 28
@export var max_width: float = 340.0

var _label: Label3D
var _timer: float = 0.0
var _visible_line: bool = false
## This line stays hidden on this machine: the local player is in the
## dialogue sheet with this NPC (the sheet already shows the words).
var _muted_line: bool = false


func _ready() -> void:
	# Pops in and out with an idle tween: drawn as set, riding the body's
	# interpolated pose (see PhysicsUtil).
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_label = Label3D.new()
	_label.name = "Label"
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.double_sided = true
	_label.no_depth_test = false
	_label.fixed_size = false
	_label.pixel_size = 0.0022
	_label.font_size = int(text_size)
	UITheme.apply_label3d(_label, false)
	_label.outline_size = 10
	_label.outline_modulate = Color(0.03, 0.04, 0.06, 0.95)
	_label.modulate = Color(0.94, 0.95, 0.98)
	_label.width = max_width
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_label.text = ""
	_label.visible = false
	add_child(_label)
	set_process(false)


func say(text: String, duration: float = -1.0) -> void:
	if _label == null:
		return
	_label.text = text
	_muted_line = _local_in_dialogue()
	_label.visible = not _muted_line
	_visible_line = true
	_timer = duration if duration > 0.0 else line_duration
	set_process(true)

	# Pop in.
	_label.scale = Vector3(0.6, 0.6, 0.6)
	_label.modulate.a = 0.0
	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(_label, ^"scale", Vector3.ONE, 0.32)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(_label, ^"modulate:a", 1.0, 0.14)

	Sfx.play_at(&"talk_blip", self, -18.0, randf_range(0.9, 1.15))


func clear() -> void:
	if not _visible_line or _label == null:
		return
	_visible_line = false
	set_process(false)
	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(_label, ^"scale", Vector3(0.7, 0.7, 0.7), 0.18)
	t.tween_property(_label, ^"modulate:a", 0.0, 0.18)
	t.set_parallel(false)
	t.tween_callback(func() -> void:
		if is_instance_valid(_label):
			_label.visible = false)


func _process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		clear()
		return
	# Hide distant chatter so a busy street stays readable and cheap.
	# Muted for the rest of the line once the sheet shows it (the greeting
	# lands a moment before the sheet opens).
	if not _muted_line and _local_in_dialogue():
		_muted_line = true
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		var d := cam.global_position.distance_to(global_position)
		_label.visible = d < FADE_DISTANCE and not _muted_line
	elif _muted_line:
		_label.visible = false


## True while this machine's dialogue sheet is open on the character this
## bubble floats over.
func _local_in_dialogue() -> bool:
	var window := UIManager.find_window(&"dialogue")
	if window == null or not window.has_method(&"talking_npc"):
		return false
	var npc := window.call(&"talking_npc") as Node
	return npc != null and npc.is_ancestor_of(self)


## True while the current line is up and drawn on this machine.
func is_line_shown() -> bool:
	return _visible_line and _label != null and _label.visible
