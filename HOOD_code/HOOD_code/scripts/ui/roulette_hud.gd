class_name RouletteHud
extends Control

## Seated roulette, local player only. Built by the table
## ([code]roulette_table.gd[/code]) when the local player sits, it raises the
## view over the felt (its own camera, eased in from the player's and back
## out on leaving), frees the cursor, and turns clicks on the felt into chips:
## LMB lays a chip of the picked value, RMB takes one back, the wheel picks
## the chip value, Space is READY, E / Esc leave. The bet under the cursor
## gets the storage-socket corner brackets and tooltip ([WorldPrompt] box
## mode). Bottom centre: the result line, the chip picker, READY and LEAVE.
## Keys go to the HUD's [InputHints] box.

const BUTTON_SIZE := Vector2(132, 46)
const REFRESH_SECONDS := 0.2
const HINT_SOURCE := &"roulette"
const HINT_PRIORITY := 10
## Raised view: field of view (degrees) and how fast it eases in / out.
const VIEW_FOV := 62.0
const BLEND_RATE := 2.6
const WHEEL_RATE := 1.4

## The table this panel drives.
var table: Node3D

var _panel: PanelContainer
var _status: Label
var _sub: Label
var _less: Button
var _more: Button
var _chip_label: Label
var _swatch: Control
var _ready_button: Button
var _leave: Button
var _prompt: WorldPrompt
var _cam: Camera3D
var _blend := 0.0
var _wheel_k := 0.0
var _closing := false
var _hover := -1
var _tick := 0.0
## The table's pendant lamp, hidden on this screen while the view is raised.
var _lamp: Node3D


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Clicks anywhere off the panel land on the felt, never in the world.
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	_prompt = WorldPrompt.new()
	_prompt.name = "ZonePrompt"
	add_child(_prompt)
	var p := UIManager.local_player as Player
	if p != null:
		p.set_table_view(true)
	InputHints.publish(HINT_SOURCE, [["LMB", "Bet"], ["RMB", "Take"], ["WHEEL", "Chip"],
		["jump", "Ready"], ["interact", "Leave"]], "Roulette", UITheme.MONEY, HINT_PRIORITY)
	refresh()
	_free_cursor()


func _exit_tree() -> void:
	_show_lamp(true)
	InputHints.clear(HINT_SOURCE)
	_restore_camera()
	var p := UIManager.local_player as Player
	if p != null and is_instance_valid(p):
		p.set_table_view(false)
	if UIManager.gameplay_has_focus():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Leaves: the panel goes at once, the view eases back to the player's.
func close() -> void:
	if _closing:
		return
	_closing = true
	_panel.visible = false
	_prompt.hide_prompt()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	InputHints.clear(HINT_SOURCE)
	if UIManager.gameplay_has_focus():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var p := UIManager.local_player as Player
	if p != null:
		p.set_table_view(false)


func _process(delta: float) -> void:
	var p := UIManager.local_player as Player
	if table == null or not is_instance_valid(table) or p == null or not is_instance_valid(p):
		queue_free()
		return
	if not _closing and (not p.is_sitting() or p.current_seat() != table):
		close()
	_tick_camera(delta, p)
	if _closing:
		return
	_free_cursor()
	_update_hover()
	_tick -= delta
	if _tick <= 0.0:
		_tick = REFRESH_SECONDS
		refresh()


## A window closing (pause, phone) captures the mouse again: let it go.
func _free_cursor() -> void:
	if UIManager.gameplay_has_focus() and Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _gui_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed or _closing:
		return
	match button.button_index:
		MOUSE_BUTTON_LEFT:
			table.call(&"client_place", _hover)
		MOUSE_BUTTON_RIGHT:
			table.call(&"client_take", _hover)
		MOUSE_BUTTON_WHEEL_UP:
			table.call(&"client_chip_step", 1)
		MOUSE_BUTTON_WHEEL_DOWN:
			table.call(&"client_chip_step", -1)
		_:
			return
	accept_event()


# --------------------------------------------------------------------------
# Camera
# --------------------------------------------------------------------------

func _tick_camera(delta: float, p: Player) -> void:
	_blend = move_toward(_blend, 0.0 if _closing else 1.0, delta * BLEND_RATE)
	# The pendant would fill the top of the raised view: off on this screen
	# once the camera is on its way up, back as it comes down.
	_show_lamp(_blend < 0.25)
	if _closing and _blend <= 0.0:
		queue_free()
		return
	if _cam == null or not is_instance_valid(_cam):
		_make_camera(p)
	var current := _cam.get_viewport().get_camera_3d()
	if current != _cam and (current == null or current == p.camera):
		_cam.make_current()
	var size := _cam.get_viewport().get_visible_rect().size
	var aspect := size.x / maxf(size.y, 1.0)
	# During a spin the view moves in over the wheel, then back to the felt.
	var to_wheel := 1.0 if bool(table.call(&"watching_wheel")) and not _closing else 0.0
	_wheel_k = move_toward(_wheel_k, to_wheel, delta * WHEEL_RATE)
	var pose: Transform3D = table.call(&"betting_view")
	var fov: float = table.call(&"betting_fov", aspect)
	if _wheel_k > 0.0:
		var w := smoothstep(0.0, 1.0, _wheel_k)
		pose = pose.interpolate_with(table.call(&"wheel_view", VIEW_FOV), w)
		fov = lerpf(fov, VIEW_FOV, w)
	var e := smoothstep(0.0, 1.0, _blend)
	_cam.global_transform = p.camera.global_transform.interpolate_with(pose, e)
	_cam.fov = lerpf(p.camera.fov, fov, e)


func _make_camera(p: Player) -> void:
	_cam = Camera3D.new()
	_cam.name = "RouletteCamera"
	var src := p.camera
	_cam.near = 0.05
	_cam.far = src.far
	_cam.cull_mask = BuildingInterior.without_fp(src.cull_mask)
	_cam.environment = src.environment
	_cam.attributes = src.attributes
	_cam.fov = src.fov
	_cam.top_level = true
	_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	table.add_child(_cam)
	_cam.global_transform = src.global_transform


func _restore_camera() -> void:
	if _cam == null or not is_instance_valid(_cam):
		return
	if _cam.current:
		var p := UIManager.local_player as Player
		if p != null and is_instance_valid(p) and p.camera != null and p.camera.is_inside_tree():
			p.camera.make_current()
		else:
			_cam.clear_current()
	_cam.queue_free()
	_cam = null


## Shows or hides the table's pendant lamp model on this peer only.
func _show_lamp(on: bool) -> void:
	if _lamp == null and not on and table != null and is_instance_valid(table):
		_lamp = table.call(&"pendant_lamp")
	if _lamp == null or not is_instance_valid(_lamp) or _lamp.visible == on:
		return
	_lamp.visible = on


## The raised view is up and the camera is the one drawing (for tests).
func is_raised() -> bool:
	return _blend >= 1.0 and _cam != null and is_instance_valid(_cam) and _cam.current


# --------------------------------------------------------------------------
# Hover
# --------------------------------------------------------------------------

func _update_hover() -> void:
	_hover = -1
	if _cam != null and is_instance_valid(_cam) and _blend > 0.6 and _wheel_k < 0.05 \
			and int(table.call(&"phase")) == 0 \
			and UIManager.gameplay_has_focus() \
			and _panel.get_global_rect().has_point(get_global_mouse_position()) == false:
		var view_size := _cam.get_viewport().get_visible_rect().size
		if view_size.x > 0.0 and view_size.y > 0.0:
			var ratio := get_viewport_rect().size / view_size
			var at := get_global_mouse_position() / ratio
			_hover = int(table.call(&"zone_from_ray", _cam.project_ray_origin(at),
				_cam.project_ray_normal(at)))
	if _hover < 0:
		_prompt.hide_prompt()
		return
	var text := "%s · %d:1" % [table.call(&"zone_name", _hover), int(table.call(&"zone_pays", _hover))]
	var mine := int(table.call(&"my_stake_on", _hover))
	var detail := GameState.format_money(mine) if mine > 0 else ""
	var key := "LMB" if bool(table.call(&"can_bet")) else ""
	_prompt.track_box(_cam, table.call(&"zone_corners", _hover), text, key, _hover + 1, detail)


## The bet under the cursor (for tests), or -1.
func hovered() -> int:
	return _hover


# --------------------------------------------------------------------------
# Layout
# --------------------------------------------------------------------------

func _build() -> void:
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var frame := UITheme.window_style(true)
	frame.set_content_margin_all(14)
	_panel.add_theme_stylebox_override("panel", frame)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_panel.offset_bottom = -26.0
	add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_panel.add_child(box)
	_status = UITheme.make_label("", UITheme.FONT_LG, UITheme.TEXT, true)
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_status)
	_sub = UITheme.make_label("", UITheme.FONT_SM, UITheme.TEXT_DIM, true)
	_sub.name = "Sub"
	_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_sub)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	_less = _button("-", false, Vector2(52, BUTTON_SIZE.y))
	_less.pressed.connect(func() -> void: table.call(&"client_chip_step", -1))
	row.add_child(_less)
	_swatch = Control.new()
	_swatch.name = "Chip"
	_swatch.custom_minimum_size = Vector2(36, 36)
	_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_swatch.draw.connect(_draw_swatch)
	row.add_child(_swatch)
	_chip_label = UITheme.make_label("", UITheme.FONT_LG, UITheme.MONEY, true)
	_chip_label.custom_minimum_size = Vector2(80, 0)
	row.add_child(_chip_label)
	_more = _button("+", false, Vector2(52, BUTTON_SIZE.y))
	_more.pressed.connect(func() -> void: table.call(&"client_chip_step", 1))
	row.add_child(_more)
	_ready_button = _button("READY", true)
	_ready_button.name = "Ready"
	_ready_button.pressed.connect(func() -> void: table.call(&"client_ready"))
	row.add_child(_ready_button)
	_leave = _button("LEAVE", false, Vector2(110, BUTTON_SIZE.y))
	_leave.name = "Leave"
	_leave.pressed.connect(_on_leave)
	row.add_child(_leave)


func _button(text: String, primary: bool, min_size: Vector2 = BUTTON_SIZE) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = min_size
	if primary:
		UITheme.apply_primary_button(b)
	else:
		UITheme.apply_item_button(b)
	b.add_theme_font_override("font", UITheme.font_title())
	b.add_theme_font_size_override("font_size", UITheme.FONT_LG)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	Juicy.attach(b)
	return b


## Your chip: seat colour, white edge spots.
func _draw_swatch() -> void:
	var c := _swatch.size * 0.5
	var r := minf(c.x, c.y) - 1.0
	var color: Color = table.call(&"my_color") if table != null and is_instance_valid(table) else Color.WHITE
	_swatch.draw_circle(c, r + 1.0, Color(0, 0, 0, 0.8))
	_swatch.draw_circle(c, r, color)
	for k in 6:
		var a := TAU * float(k) / 6.0
		var dir := Vector2.from_angle(a)
		_swatch.draw_line(c + dir * r * 0.72, c + dir * r * 0.98, Color(0.95, 0.94, 0.9), 4.0)
	_swatch.draw_arc(c, r * 0.6, 0.0, TAU, 24, Color(0.95, 0.94, 0.9), 1.5)


func _on_leave() -> void:
	var p := UIManager.local_player as Player
	if p != null and p.is_sitting():
		p.try_stand()


# --------------------------------------------------------------------------
# State
# --------------------------------------------------------------------------

func refresh() -> void:
	if table == null or not is_instance_valid(table) or _status == null:
		return
	var betting: bool = table.call(&"can_bet")
	var ready_now: bool = table.call(&"is_ready")
	var phase: int = table.call(&"phase")
	var stake: int = table.call(&"my_stake")
	var chip := int(table.get(&"chip_value"))
	var values: Array = table.call(&"chip_values")
	_chip_label.text = GameState.format_money(chip)
	_less.disabled = chip <= int(values.front())
	_more.disabled = chip >= int(values.back())
	_ready_button.text = "CANCEL" if ready_now else "READY"
	_ready_button.disabled = phase != 0 or (stake <= 0 and not ready_now)
	_swatch.queue_redraw()
	var result: int = table.call(&"shown_result")
	var spin_in: float = table.call(&"spin_in")
	var sub := ""
	var sub_color := UITheme.TEXT_DIM
	var text := ""
	var color := UITheme.TEXT
	if result >= 0:
		text = _result_name(result)
		color = Color(1.0, 0.36, 0.32) if RouletteSim.is_red(result) else (
			UITheme.GOOD if result == 0 else UITheme.TEXT)
		var staked: int = table.call(&"my_staked")
		var paid: int = table.call(&"my_payout")
		if staked > 0:
			var net := paid - staked
			sub = ("+%s" if net >= 0 else "-%s") % GameState.format_money(absi(net))
			sub_color = UITheme.GOOD if net > 0 else (UITheme.WARN if net == 0 else UITheme.ERROR)
	elif phase != 0:
		text = "No more bets"
		var staked: int = table.call(&"my_staked")
		if staked > 0:
			sub = "%s riding" % GameState.format_money(staked)
	elif ready_now:
		text = "Ready"
		sub = "Waiting for the table · %ds" % ceili(spin_in) if spin_in > 0.0 else "Waiting for the table"
	elif betting:
		text = "Place your chips"
		if spin_in > 0.0:
			sub = "Spinning in %ds" % ceili(spin_in)
	if phase == 0 and stake > 0 and not ready_now:
		var down := GameState.format_money(stake)
		sub = "%s down  ·  %ds" % [down, ceili(spin_in)] if spin_in > 0.0 else "%s down" % down
	_status.text = text
	_status.add_theme_color_override("font_color", color)
	_sub.text = sub
	_sub.visible = sub != ""
	_sub.add_theme_color_override("font_color", sub_color)


static func _result_name(n: int) -> String:
	if n == 0:
		return "0  Green"
	return "%d  %s" % [n, "Red" if RouletteSim.is_red(n) else "Black"]
