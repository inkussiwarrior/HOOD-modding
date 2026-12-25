class_name TutorialWindow
extends JuicyWindow

## Centered story crawl. Right click finishes the current line, or advances
## when the line is already fully printed. Escape closes the rest.

@onready var text_label: Label = %TutorialText
@onready var hint_label: Label = %HintLabel

var _type := Typewriter.new()
var _lines: Array[Dictionary] = []
var _index: int = 0


func _on_ready_configured() -> void:
	set_process(false)
	set_process_input(false)
	if _panel != null:
		_panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())


func play(sequence_id: StringName = &"intro") -> void:
	_lines = TutorialScript.lines_for(sequence_id)
	_index = 0
	if is_open:
		_show_current()


func _on_before_open() -> void:
	if _lines.is_empty():
		_lines = TutorialScript.lines_for(&"intro")
		_index = 0
	set_process_input(true)
	_show_current()


func _on_before_close() -> void:
	set_process(false)
	set_process_input(false)
	_type.skip()
	SaveGame.mark_intro_seen()


func _show_current() -> void:
	if _index >= _lines.size():
		close()
		return
	var entry: Dictionary = _lines[_index]
	_type.start(String(entry.get("text", "")))
	text_label.text = ""
	InputHints.show_in(hint_label, "[RMB] Continue")
	set_process(true)
	Juicy.punch(text_label, 1.02, 0.22)


func _process(delta: float) -> void:
	text_label.text = _type.tick(delta)
	if _type.is_done():
		set_process(false)


func _input(event: InputEvent) -> void:
	if not is_open or event.is_echo():
		return
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_RIGHT:
		return
	_advance()
	get_viewport().set_input_as_handled()


func _advance() -> void:
	if not _type.is_done():
		_type.skip()
		text_label.text = _type.full_text
		set_process(false)
		return
	_index += 1
	_show_current()
