@tool
class_name JuicyButton
extends Button

## Button with the project's standard hover wobble and click bounce.
## Drop this script on any Button, or use the JuicyButton scene.

@export var play_sound: bool = true
@export var punch_on_press: bool = false


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	mouse_filter = Control.MOUSE_FILTER_STOP
	# Fire on mouse-down. Hover/press tweens used to slide the hit rect so the
	# mouse-up missed the button and `pressed` never came through.
	action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	focus_mode = Control.FOCUS_NONE
	Juicy.attach(self, play_sound)
	if punch_on_press:
		pressed.connect(func() -> void: Juicy.punch(self))
	resized.connect(func() -> void: pivot_offset = size * 0.5)
	pivot_offset = size * 0.5
