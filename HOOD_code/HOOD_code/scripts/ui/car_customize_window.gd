class_name CarCustomizeWindow
extends JuicyWindow

## Car Pimp garage ([CustomizeBay]). Driving into a bay fades the screen to
## black, parks the car on the bay and opens this view: an orbit camera on
## the whole car (drag to turn round it, wheel to zoom), the category card on
## the left (icons per part group from [CarModCatalog], then PAINT, UNDERGLOW,
## PERFORMANCE; picking one flies the camera to that part), and the selector
## at the bottom (arrows and dots, DEFAULT first). Every pick previews live on
## this peer's copy ([method CarMods.preview]); the basket totals the changes,
## PURCHASE asks the host ([method CarMods.request_buy], pocket cash first,
## the rest by card), RESET drops the previews. Esc or LEAVE fades back to the chase
## camera with the player still at the wheel.
## Only a car the household bought ([method Vehicle.is_owned]) opens the view;
## any other gets the shop's "Only owned cars can be modified" card ([method refuse]).

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

const ENTER_FADE := 0.35
const ENTER_HOLD := 0.2
const FADE_OUT := 0.45
const LEAVE_FADE := 0.3
const LEAVE_HOLD := 0.12
## Bay check while the local player drives (s).
const POLL_SECONDS := 0.25
## PURCHASE stays locked this long while the host answers.
const PENDING_SECONDS := 3.0
const CARD_W := 400.0
const MARGIN := 24.0
const TOP := 72.0
const SELECT_W := 560.0
const SELECT_BOTTOM := 36.0
## Camera follow rate (exp) and orbit limits.
const CAM_RATE := 6.0
const PITCH_MIN := -2.0
const PITCH_MAX := 68.0
const ZOOM_MIN := 0.55
const ZOOM_MAX := 1.75
const DRAG_YAW := 0.32
const DRAG_PITCH := 0.22

var _car: Vehicle
var _bay: Node3D
var _player: Player
var _categories: Array = []
var _cat := 0
## Camera preset in [constant CarModCatalog.FOCUS] (the whole car until a category is picked).
var _focus := "overview"
## Slot of the open category the arrow keys step.
var _slot := 0
var _owned: Dictionary = {}
var _sel: Dictionary = {}
var _pending := 0.0
var _armed := true
var _entering := false
var _camera: Camera3D
var _cam_ready := false
var _cam_target := Vector3.ZERO
var _cam_yaw := 0.0
var _cam_pitch := 0.0
var _cam_dist := 5.0
var _user_yaw := 0.0
var _user_pitch := 0.0
var _zoom := 1.0
var _dragging := false
var _poll: Timer
## Times a car that is not owned was turned away at a bay ([method refuse]).
var refusals := 0

var _orbit: Control
var _title: Label
var _sub: Label
var _cat_list: GridContainer
var _lines: VBoxContainer
var _total: Label
## The card glyph and the cash / card split under the total ([PayLine]).
var _pay_line: PayLine
var _reset: Button
var _purchase: Button
var _leave: Button
var _selector: SelectorCard
var _rows: VBoxContainer


func _on_ready_configured() -> void:
	_build()
	set_process(false)
	_poll = Timer.new()
	_poll.name = "BayPoll"
	_poll.wait_time = POLL_SECONDS
	_poll.autostart = true
	_poll.timeout.connect(_poll_bay)
	add_child(_poll)


func unfolds() -> bool:
	return true


## The car being customized (null when shut).
func car() -> Vehicle:
	return _car


func camera() -> Camera3D:
	return _camera


func selection() -> Dictionary:
	return _sel.duplicate()


func category_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for category: Dictionary in _categories:
		out.append(String(category["id"]))
	return out


func basket_lines() -> Array:
	return CarModCatalog.changes(_car, _owned, _sel) if _car != null else []


func basket_total() -> int:
	return CarModCatalog.cost(_car, _owned, _sel) if _car != null else 0


# --------------------------------------------------------------------------
# Entering and leaving
# --------------------------------------------------------------------------

## Opens the view on [param car] parked in [param bay]: fades through black
## unless [param instant] (tests).
func begin(car_node: Vehicle, bay: Node3D, instant: bool = false) -> void:
	if is_open or _entering or car_node == null or bay == null:
		return
	_armed = false
	# Stolen cars stay as they are: only a bought one opens the view.
	if not car_node.is_owned():
		refuse(bay)
		return
	_car = car_node
	_bay = bay
	if instant:
		_enter_now()
		return
	_entering = true
	_fade(ENTER_FADE, ENTER_HOLD, FADE_OUT)
	get_tree().create_timer(ENTER_FADE, true).timeout.connect(_enter_now)


func _enter_now() -> void:
	_entering = false
	_player = UIManager.local_player as Player
	if not _still_valid():
		_car = null
		return
	_park()
	_car.set_headlights_dimmed(true)
	# The phone may ride along while driving; it does not sit over the garage.
	var phone := UIManager.find_window(&"phone")
	if phone != null and phone.is_open:
		phone.close()
	UIManager.open(window_id)


## Driving into a bay: checked a few times a second while the local player drives.
func _poll_bay() -> void:
	if is_open or _entering:
		return
	var p := UIManager.local_player as Player
	if p == null or not p.is_driving():
		_armed = true
		return
	var car_node := p.current_vehicle()
	if car_node == null or car_node.is_wrecked():
		return
	var bay := CustomizeBay.bay_holding(car_node)
	if bay == null:
		_armed = true
		return
	# The phone lets you drive, so it does not stop the bay either.
	if _armed and UIManager.movement_has_focus():
		begin(car_node, bay)


## Out through black (Esc closes the window the same way).
func leave() -> void:
	close()


## A car that is not the household's rolled onto [param bay]: the shop's card
## ([constant CustomizeBay.NOT_OWNED_TEXT]) at the top of the HUD, once per
## drive onto the bay (the poll re-arms when the car leaves the box).
func refuse(bay: Node3D) -> void:
	refusals += 1
	var hud := UIManager.hud_node()
	if hud != null and hud.has_method(&"queue_notice"):
		hud.call(&"queue_notice", CustomizeBay.shop_name(bay), CustomizeBay.NOT_OWNED_TEXT)
	else:
		UIManager.toast(CustomizeBay.NOT_OWNED_TEXT, UIManager.ToastKind.WARN)


func _on_before_open() -> void:
	_player = UIManager.local_player as Player
	_categories = CarModCatalog.categories(_car)
	_cat = 0
	_slot = 0
	_owned = _car.mods().owned()
	_sel = _owned.duplicate()
	_pending = 0.0
	_user_yaw = 0.0
	_user_pitch = 0.0
	_zoom = 1.0
	_cam_ready = false
	_title.text = CustomizeBay.shop_name(_bay)
	var mods := _car.mods()
	if not mods.look_changed.is_connected(_on_look_changed):
		mods.look_changed.connect(_on_look_changed)
	if not GameState.money_changed.is_connected(_on_money_changed):
		GameState.money_changed.connect(_on_money_changed)
	if not GameState.bank_changed.is_connected(_on_bank_changed):
		GameState.bank_changed.connect(_on_bank_changed)
	_focus = "overview"
	_make_camera()
	_build_categories()
	_select(0, false)
	_refresh_basket()
	_preview()
	set_process(true)


func _on_before_close() -> void:
	set_process(false)
	_dragging = false
	if GameState.money_changed.is_connected(_on_money_changed):
		GameState.money_changed.disconnect(_on_money_changed)
	if GameState.bank_changed.is_connected(_on_bank_changed):
		GameState.bank_changed.disconnect(_on_bank_changed)
	if _car != null and is_instance_valid(_car):
		_car.set_headlights_dimmed(false)
	if _car != null and is_instance_valid(_car) and _car.mods() != null:
		if _car.mods().look_changed.is_connected(_on_look_changed):
			_car.mods().look_changed.disconnect(_on_look_changed)
	if is_inside_tree() and DisplayServer.get_name() != "headless":
		_fade(LEAVE_FADE, LEAVE_HOLD, FADE_OUT)
		get_tree().create_timer(LEAVE_FADE, true).timeout.connect(_restore_view.bind(_car, _camera))
	else:
		_restore_view(_car, _camera)
	_camera = null
	_car = null
	_bay = null


## Back in the driver's seat: the owned look, the chase camera.
func _restore_view(car_node: Vehicle, cam: Camera3D) -> void:
	if car_node != null and is_instance_valid(car_node) and car_node.mods() != null:
		car_node.mods().end_preview()
		car_node.reset_chase_arm()
	var p := UIManager.local_player as Player
	if p != null and is_instance_valid(p) and p.camera != null and cam != null and is_instance_valid(cam) \
			and cam.current:
		p.camera.make_current()
	if cam != null and is_instance_valid(cam):
		cam.queue_free()


func _still_valid() -> bool:
	return _car != null and is_instance_valid(_car) and not _car.is_wrecked() and _player != null \
		and is_instance_valid(_player) and _player.current_vehicle() == _car and _player.is_driving()


## The car stands on the bay, nose to its -Z (the driver owns the body).
func _park() -> void:
	if not _car.is_multiplayer_authority():
		return
	var pose := CustomizeBay.park_pose(_bay, _car)
	_car._apply_saved_pose(pose["pos"], float(pose["yaw"]))
	_car._wake()


func _fade(fade_in: float, hold: float, fade_out: float) -> void:
	var hud := UIManager.hud_node()
	if hud != null and hud.has_method(&"play_black_fade"):
		hud.call(&"play_black_fade", fade_in, hold, fade_out)


func _process(delta: float) -> void:
	if not _still_valid():
		close()
		return
	if _pending > 0.0:
		_pending -= delta
		if _pending <= 0.0:
			_refresh_basket()
	_tick_camera(delta)


# --------------------------------------------------------------------------
# Picking
# --------------------------------------------------------------------------

func select_category(id: String) -> void:
	for i in _categories.size():
		if String(_categories[i]["id"]) == id:
			_select(i)
			return


## Picks [param option_id] for [param slot_id] and shows it on the car.
func pick(slot_id: String, option_id: String) -> void:
	if option_id == CarModCatalog.DEFAULT:
		_sel.erase(slot_id)
	else:
		_sel[slot_id] = option_id
	_preview()
	_refresh_rows(slot_id)
	_refresh_basket()
	_refresh_category_rows()


## Next (+1) or previous (-1) option of [param slot_id], wrapping.
func step(slot_id: String, dir: int) -> void:
	var slot := _slot_row(slot_id)
	var options: Array = slot.get("options", [])
	if options.is_empty():
		return
	var at := _option_index(slot, CarModCatalog.chosen(_sel, slot_id))
	at = wrapi(at + dir, 0, options.size())
	pick(slot_id, String(options[at]["id"]))
	Sfx.play_ui(&"ui_click", -14.0)


func reset() -> void:
	_sel = _owned.duplicate()
	_preview()
	_refresh_rows()
	_refresh_basket()
	_refresh_category_rows()


func purchase() -> void:
	if _car == null or _pending > 0.0:
		return
	var lines := basket_lines()
	if lines.is_empty():
		return
	var total := basket_total()
	if GameState.funds_for(CardSellers.CAR_MODS) < total:
		UIManager.toast(GameState.pay_refusal(total, CardSellers.CAR_MODS), UIManager.ToastKind.WARN, 1.6)
		Juicy.shake(_purchase, 8.0, 0.3)
		return
	_pending = PENDING_SECONDS
	_car.mods().request_buy(_sel)
	_refresh_basket()


func _preview() -> void:
	if _car != null and is_instance_valid(_car) and _car.mods() != null:
		_car.mods().preview(_sel)


## Opens category [param index]; [param fly] takes the camera to its part.
func _select(index: int, fly: bool = true) -> void:
	if _categories.is_empty():
		return
	_cat = clampi(index, 0, _categories.size() - 1)
	_slot = 0
	if fly:
		_focus = String(_categories[_cat].get("focus", "overview"))
		# The camera goes to the part: drop the user's orbit.
		_user_yaw = 0.0
		_user_pitch = 0.0
		_zoom = 1.0
	_refresh_category_rows()
	_build_rows()
	Juicy.unfold_in(_selector)


func _on_look_changed() -> void:
	if _car == null:
		return
	_owned = _car.mods().owned()
	_pending = 0.0
	# Still previewing: the owned look under the picks.
	_preview()
	_refresh_rows()
	_refresh_basket()
	_refresh_category_rows()


func _on_money_changed(_amount: int) -> void:
	if is_open:
		_refresh_basket()


func _on_bank_changed() -> void:
	_on_money_changed(GameState.money)


func _unhandled_input(event: InputEvent) -> void:
	if not is_open or _car == null:
		return
	if event.is_action_pressed(&"ui_left") or event.is_action_pressed(&"move_left"):
		step(_active_slot_id(), -1)
	elif event.is_action_pressed(&"ui_right") or event.is_action_pressed(&"move_right"):
		step(_active_slot_id(), 1)
	elif event.is_action_pressed(&"ui_up") or event.is_action_pressed(&"move_forward"):
		_select(wrapi(_cat - 1, 0, _categories.size()))
	elif event.is_action_pressed(&"ui_down") or event.is_action_pressed(&"move_back"):
		_select(wrapi(_cat + 1, 0, _categories.size()))
	else:
		return
	get_viewport().set_input_as_handled()


func _active_slot_id() -> String:
	var slots: Array = _categories[_cat]["slots"]
	return String(slots[clampi(_slot, 0, slots.size() - 1)]["id"])


func _slot_row(slot_id: String) -> Dictionary:
	for category: Dictionary in _categories:
		for slot: Dictionary in category["slots"]:
			if String(slot["id"]) == slot_id:
				return slot
	return {}


func _option_index(slot: Dictionary, option_id: String) -> int:
	var options: Array = slot.get("options", [])
	for i in options.size():
		if String(options[i]["id"]) == option_id:
			return i
	return 0


# --------------------------------------------------------------------------
# Camera
# --------------------------------------------------------------------------

func _make_camera() -> void:
	var host: Node = WorldRuntime.current if WorldRuntime.current != null else _car.get_parent()
	_camera = Camera3D.new()
	_camera.name = "CarCustomizeCamera"
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var from := _player.camera if _player != null else null
	if from != null:
		_camera.fov = from.fov
		_camera.near = from.near
		_camera.far = from.far
		_camera.cull_mask = BuildingInterior.without_fp(from.cull_mask)
		_camera.environment = from.environment
		_camera.attributes = from.attributes
		_camera.keep_aspect = from.keep_aspect
	host.add_child(_camera)
	_tick_camera(1.0)
	_camera.make_current()


## Follows the open category's preset ([constant CarModCatalog.FOCUS]) plus
## the user's orbit, in the car's own frame.
func _tick_camera(delta: float) -> void:
	if _camera == null or _car == null:
		return
	var focus: Dictionary = CarModCatalog.focus(_car, _focus)
	var box := _car.mods().bounds()
	if box.size.length() < 0.5:
		box = AABB(Vector3(-0.9, 0.0, -2.3), Vector3(1.8, 1.4, 4.6))
	var fwd: Vector3 = _car.get(&"_forward")
	fwd = Vector3(fwd.x, 0.0, fwd.z).normalized() if Vector3(fwd.x, 0.0, fwd.z).length_squared() > 0.01 else Vector3.BACK
	var right := fwd.cross(Vector3.UP)
	var half_len := absf(box.size.dot(fwd.abs())) * 0.5
	var half_wide := absf(box.size.dot(right.abs())) * 0.5
	var center := box.get_center()
	var at: Vector3 = focus["at"]
	var target := center + right * at.x * half_wide + fwd * at.z * half_len
	target.y = box.position.y + at.y * box.size.y
	var yaw := deg_to_rad(float(focus["yaw"])) + _user_yaw
	var pitch := clampf(deg_to_rad(float(focus["pitch"])) + _user_pitch, deg_to_rad(PITCH_MIN), deg_to_rad(PITCH_MAX))
	var dist := float(focus["dist"]) * half_len * 2.0 * _zoom
	var k := 1.0 if not _cam_ready else 1.0 - exp(-CAM_RATE * delta)
	_cam_target = _cam_target.lerp(target, k)
	_cam_yaw = lerp_angle(_cam_yaw, yaw, k)
	_cam_pitch = lerpf(_cam_pitch, pitch, k)
	_cam_dist = lerpf(_cam_dist, dist, k)
	_cam_ready = true
	var flat := fwd * cos(_cam_yaw) + right * sin(_cam_yaw)
	var eye := _cam_target + (flat * cos(_cam_pitch) + Vector3.UP * sin(_cam_pitch)) * _cam_dist
	eye.y = maxf(eye.y, box.position.y + 0.25)
	var drawn := PhysicsUtil.drawn_transform(_car)
	var car_xf := Transform3D(Basis(Vector3.UP, drawn.basis.get_euler().y), drawn.origin)
	var eye_w := car_xf * eye
	var look_w := car_xf * _cam_target
	if eye_w.distance_squared_to(look_w) < 0.0001:
		return
	# A wall or post between the part and the lens: the lens comes in front of it.
	var ray := PhysicsRayQueryParameters3D.create(look_w, eye_w, 1 | 16)
	ray.exclude = [_car.get_rid()]
	var hit := _car.get_world_3d().direct_space_state.intersect_ray(ray)
	if not hit.is_empty():
		var back := (look_w - eye_w).normalized()
		eye_w = (hit["position"] as Vector3) + back * 0.25
	_camera.global_transform = Transform3D(Basis.IDENTITY, eye_w).looking_at(look_w, Vector3.UP)
	# The car sits in the view right of the card and above the selector.
	var view := get_viewport_rect().size
	if view.x > 1.0 and view.y > 1.0:
		var tall := 2.0 * _cam_dist * tan(deg_to_rad(_camera.fov) * 0.5)
		_camera.h_offset = -(CARD_W + MARGIN) * 0.5 / view.x * tall * (view.x / view.y)
		var lift := (_selector.size.y + SELECT_BOTTOM) * 0.5 if _selector != null else 0.0
		# Never shifted down through the floor (the low underglow view).
		var floor_y := (car_xf * Vector3(0.0, box.position.y, 0.0)).y
		_camera.v_offset = maxf(-lift / view.y * tall, -maxf(eye_w.y - floor_y - 0.3, 0.0))


func _on_orbit_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button != null:
		if button.button_index == MOUSE_BUTTON_LEFT or button.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = button.pressed
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom = clampf(_zoom * 0.9, ZOOM_MIN, ZOOM_MAX)
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom = clampf(_zoom * 1.1, ZOOM_MIN, ZOOM_MAX)
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _dragging:
		# The car turns the way the mouse goes (the lens orbits the other way).
		_user_yaw += deg_to_rad(motion.relative.x * DRAG_YAW)
		_user_pitch += deg_to_rad(motion.relative.y * DRAG_PITCH)
		var focus: Dictionary = CarModCatalog.focus(_car, _focus)
		var base := deg_to_rad(float(focus["pitch"]))
		_user_pitch = clampf(_user_pitch, deg_to_rad(PITCH_MIN) - base, deg_to_rad(PITCH_MAX) - base)


# --------------------------------------------------------------------------
# Card
# --------------------------------------------------------------------------

func _build() -> void:
	# Drags and the wheel on the open view turn and zoom the camera.
	_orbit = Control.new()
	_orbit.name = "Orbit"
	_orbit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_orbit.mouse_filter = Control.MOUSE_FILTER_STOP
	_orbit.set_meta(PadNav.SKIP_META, true)
	_orbit.gui_input.connect(_on_orbit_input)
	add_child(_orbit)
	move_child(_orbit, 0)

	var card := _panel as PanelContainer
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.add_theme_stylebox_override("panel", StoreBuildPanel.card_frame())
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	card.add_child(col)
	var bar := CenterContainer.new()
	bar.custom_minimum_size = Vector2(0, StoreBuildPanel.TITLE_H)
	col.add_child(bar)
	_title = StoreBuildPanel.text_label(CustomizeBay.SHOP_NAME, UITheme.FONT_TITLE, UITheme.TEXT, true)
	bar.add_child(_title)
	var body := MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, 14)
	col.add_child(body)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	body.add_child(box)

	_sub = StoreBuildPanel.text_label("", UITheme.FONT_SM, UITheme.TEXT_DIM)
	box.add_child(_sub)

	# One icon tile per category, three to a row.
	_cat_list = GridContainer.new()
	_cat_list.name = "Categories"
	_cat_list.columns = 3
	_cat_list.add_theme_constant_override("h_separation", 6)
	_cat_list.add_theme_constant_override("v_separation", 6)
	box.add_child(_cat_list)

	box.add_child(StoreBuildPanel.rule())
	box.add_child(StoreBuildPanel.text_label("BASKET", UITheme.FONT_SM, UITheme.TEXT_DIM, true))
	var lines_scroll := ScrollContainer.new()
	lines_scroll.name = "Basket"
	lines_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lines_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(lines_scroll)
	_lines = VBoxContainer.new()
	_lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lines.add_theme_constant_override("separation", 2)
	lines_scroll.add_child(_lines)
	_total = StoreBuildPanel.text_label("", UITheme.FONT_MD, UITheme.TEXT, true)
	box.add_child(_total)
	_pay_line = PayLine.new(UITheme.FONT_SM)
	_pay_line.name = "PayLine"
	_pay_line.alignment = BoxContainer.ALIGNMENT_BEGIN
	box.add_child(_pay_line)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 6)
	box.add_child(buttons)
	_leave = StoreBuildPanel.panel_button("LEAVE", false)
	_leave.name = "Leave"
	_leave.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_leave.pressed.connect(leave)
	buttons.add_child(_leave)
	_reset = StoreBuildPanel.panel_button("RESET", false)
	_reset.name = "Reset"
	_reset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reset.pressed.connect(reset)
	buttons.add_child(_reset)
	_purchase = StoreBuildPanel.panel_button("PURCHASE", true)
	_purchase.name = "Purchase"
	_purchase.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_purchase.size_flags_stretch_ratio = 2.0
	_purchase.pressed.connect(purchase)
	buttons.add_child(_purchase)
	for b: Button in [_reset, _purchase, _leave]:
		Juicy.attach(b)

	box.add_child(StoreBuildPanel.rule())
	box.add_child(InputHints.key_line("[LMB] Rotate  [WHEEL] Zoom  [move_left] [move_right] Pick  [ui_pause] Leave",
		UITheme.FONT_SM, UITheme.TEXT_MUTED))

	# The selector under the car, centred in the view right of the card.
	_selector = SelectorCard.new()
	_selector.name = "Selector"
	_selector.anchor_left = 0.5
	_selector.anchor_right = 0.5
	_selector.anchor_top = 1.0
	_selector.anchor_bottom = 1.0
	var shift := (CARD_W + MARGIN) * 0.5
	_selector.offset_left = shift - SELECT_W * 0.5
	_selector.offset_right = shift + SELECT_W * 0.5
	_selector.offset_top = -SELECT_BOTTOM
	_selector.offset_bottom = -SELECT_BOTTOM
	_selector.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_selector.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_selector.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_selector)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 8)
	_selector.add_child(_rows)


func _build_categories() -> void:
	for child: Node in _cat_list.get_children():
		_cat_list.remove_child(child)
		child.queue_free()
	for i in _categories.size():
		var category: Dictionary = _categories[i]
		var b := CategoryButton.new()
		b.name = "Cat_%s" % category["id"]
		b.glyph = category["glyph"]
		b.title = String(category["label"])
		UITheme.apply_item_button(b)
		Juicy.attach(b)
		b.pressed.connect(func() -> void:
			_select(i)
			Sfx.play_ui(&"ui_click", -14.0))
		_cat_list.add_child(b)


func _refresh_category_rows() -> void:
	if _cat_list == null or _car == null:
		return
	for i in _cat_list.get_child_count():
		var b := _cat_list.get_child(i) as CategoryButton
		if b == null or i >= _categories.size():
			continue
		var category: Dictionary = _categories[i]
		var slots: Array = category["slots"]
		var changed := false
		var upgraded := 0
		for slot: Dictionary in slots:
			var slot_id := String(slot["id"])
			if CarModCatalog.chosen(_sel, slot_id) != CarModCatalog.DEFAULT:
				upgraded += 1
			changed = changed or CarModCatalog.chosen(_sel, slot_id) != CarModCatalog.chosen(_owned, slot_id)
		if slots.size() == 1:
			var only: Dictionary = slots[0]
			b.detail = String(CarModCatalog.option_in(only, CarModCatalog.chosen(_sel, String(only["id"]))).get(
				"label", CarModCatalog.DEFAULT_LABEL))
		else:
			b.detail = CarModCatalog.DEFAULT_LABEL if upgraded == 0 else "%d / %d TUNED" % [upgraded, slots.size()]
		b.changed = changed
		b.active = i == _cat
		if b.active:
			var sel := UITheme.slot_box(UITheme.PANEL_HOVER, UITheme.ACCENT, UITheme.BRACKET, 9.0)
			b.add_theme_stylebox_override("normal", sel)
			b.add_theme_stylebox_override("hover", sel)
		else:
			UITheme.apply_item_button(b)
		b.queue_redraw()
	_sub.text = "%s   ·   CASH %s" % [_car.display_name.to_upper(), GameState.format_money(GameState.money)]


## The open category's selectors: one per slot (PERFORMANCE has three).
func _build_rows() -> void:
	for child: Node in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	var category: Dictionary = _categories[_cat]
	var kicker := StoreBuildPanel.text_label(String(category["label"]), UITheme.FONT_SM, UITheme.TEXT_DIM, true)
	kicker.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_rows.add_child(kicker)
	var slots: Array = category["slots"]
	for i in slots.size():
		var slot: Dictionary = slots[i]
		var row := SlotRow.new()
		row.name = "Slot_%s" % slot["id"]
		row.build(slot, slots.size() > 1)
		var slot_id := String(slot["id"])
		var index := i
		row.stepped.connect(func(dir: int) -> void:
			_slot = index
			step(slot_id, dir))
		row.picked.connect(func(option_id: String) -> void:
			_slot = index
			pick(slot_id, option_id)
			Sfx.play_ui(&"ui_click", -14.0))
		_rows.add_child(row)
	_refresh_rows()


func _refresh_rows(changed_slot: String = "") -> void:
	if _rows == null:
		return
	for child: Node in _rows.get_children():
		var row := child as SlotRow
		if row == null:
			continue
		var slot_id := String(row.slot["id"])
		row.show_state(CarModCatalog.chosen(_sel, slot_id), CarModCatalog.chosen(_owned, slot_id),
			slot_id == changed_slot)


func _refresh_basket() -> void:
	if _lines == null or _car == null:
		return
	for child: Node in _lines.get_children():
		_lines.remove_child(child)
		child.queue_free()
	var lines := basket_lines()
	if lines.is_empty():
		_lines.add_child(StoreBuildPanel.text_label("Pick parts to preview them on the car.", UITheme.FONT_SM,
			UITheme.TEXT_MUTED, false, true))
	for line: Dictionary in lines:
		_lines.add_child(_basket_row(line))
	var total := basket_total()
	_total.text = "TOTAL  %s" % GameState.format_money(total)
	var short := GameState.funds_for(CardSellers.CAR_MODS) < total
	_total.add_theme_color_override("font_color", UITheme.ERROR if short else UITheme.TEXT)
	_pay_line.show_for(total, CardSellers.CAR_MODS)
	_reset.disabled = lines.is_empty()
	_purchase.disabled = lines.is_empty() or _pending > 0.0 or short
	_purchase.text = "PURCHASE  %s" % GameState.format_money(total) if not lines.is_empty() else "PURCHASE"
	_sub.text = "%s   ·   CASH %s" % [_car.display_name.to_upper(), GameState.format_money(GameState.money)]


func _basket_row(line: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var what := StoreBuildPanel.text_label("%s  %s" % [line["slot_label"], line["label"]], UITheme.FONT_SM, UITheme.TEXT)
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	what.clip_text = true
	row.add_child(what)
	var price := int(line["price"])
	row.add_child(StoreBuildPanel.text_label(GameState.format_money(price) if price > 0 else "FREE",
		UITheme.FONT_SM, UITheme.MONEY, true))
	var drop := Button.new()
	drop.custom_minimum_size = Vector2(22, 22)
	drop.text = "X"
	drop.focus_mode = Control.FOCUS_NONE
	Juicy.attach(drop)
	UITheme.apply_item_button(drop)
	var slot_id := String(line["slot"])
	drop.pressed.connect(func() -> void:
		pick.call_deferred(slot_id, CarModCatalog.chosen(_owned, slot_id)))
	row.add_child(drop)
	return row


# --------------------------------------------------------------------------
# Widgets
# --------------------------------------------------------------------------

## A category tile on the card: the glyph on a framed plate, the name under
## it, and what is picked; a green dot while it differs from what the car has.
class CategoryButton extends Button:
	const PLATE := 30.0
	var glyph: StringName = &""
	var title := ""
	var detail := ""
	var changed := false
	var active := false

	func _init() -> void:
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(0, 74)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL

	func _draw() -> void:
		var w := size.x
		var plate := Rect2((w - PLATE) * 0.5, 7.0, PLATE, PLATE)
		var fill := UITheme.PANEL_HOVER if active else UITheme.PANEL
		draw_rect(plate, fill)
		draw_rect(plate, UITheme.BORDER_LIT if active else UITheme.BORDER, false, 1.0)
		HubTile.paint_glyph(self, glyph, plate.get_center(), PLATE * 0.36,
			UITheme.TEXT if active else UITheme.TEXT_DIM, fill)
		draw_string(UITheme.font_title(), Vector2(4.0, plate.end.y + 14.0), Loc.text(title), HORIZONTAL_ALIGNMENT_CENTER,
			w - 8.0, UITheme.FONT_SM, UITheme.TEXT if active else UITheme.TEXT_DIM)
		draw_string(UITheme.font_body(), Vector2(4.0, plate.end.y + 27.0), Loc.text(detail), HORIZONTAL_ALIGNMENT_CENTER,
			w - 8.0, 10, UITheme.MONEY if changed else UITheme.TEXT_MUTED)
		if changed:
			draw_circle(Vector2(w - 9.0, 9.0), 3.5, UITheme.MONEY)


## The bottom card: HUD card fill and white corner brackets.
class SelectorCard extends PanelContainer:
	func _init() -> void:
		var pad := StyleBoxEmpty.new()
		pad.content_margin_left = 22
		pad.content_margin_right = 22
		pad.content_margin_top = 14
		pad.content_margin_bottom = 16
		add_theme_stylebox_override("panel", pad)

	func _draw() -> void:
		HudPopup.paint_card(self, size.x, size.y)
		HudPopup.paint_brackets(self, size.x, size.y, 3.0, Color(UITheme.TEXT, 0.9))


## One slot: ◀ the option ▶ with its price, and a dot per option.
class SlotRow extends VBoxContainer:
	signal stepped(dir: int)
	signal picked(option_id: String)

	var slot: Dictionary = {}
	var _name: Label
	var _price: Label
	var _caption: Label
	var _dots: Dots

	## [param compact]: one line with the slot's name on the left (the
	## PERFORMANCE stats stack three of these).
	func build(row: Dictionary, compact: bool) -> void:
		slot = row
		add_theme_constant_override("separation", 2 if compact else 4)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 8 if compact else 10)
		add_child(line)
		if compact:
			_caption = StoreBuildPanel.text_label(String(row["label"]), UITheme.FONT_SM, UITheme.TEXT_DIM, true)
			_caption.custom_minimum_size = Vector2(124, 0)
			_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			_caption.size_flags_vertical = Control.SIZE_FILL
			line.add_child(_caption)
		line.add_child(_arrow(-1, compact))
		var mid := VBoxContainer.new()
		mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mid.add_theme_constant_override("separation", 0)
		line.add_child(mid)
		_name = StoreBuildPanel.text_label("", UITheme.FONT_MD if compact else UITheme.FONT_LG, UITheme.TEXT, true)
		_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		mid.add_child(_name)
		_price = StoreBuildPanel.text_label("", UITheme.FONT_SM, UITheme.MONEY, true)
		_price.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		mid.add_child(_price)
		line.add_child(_arrow(1, compact))
		_dots = Dots.new()
		_dots.count = (row["options"] as Array).size()
		_dots.picked.connect(func(index: int) -> void:
			picked.emit(String((slot["options"] as Array)[index]["id"])))
		if compact:
			mid.add_child(_dots)
		else:
			add_child(_dots)

	func _arrow(dir: int, small: bool) -> Button:
		var b := ArrowButton.new()
		b.dir = dir
		if small:
			b.custom_minimum_size = Vector2(32, 32)
			b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.name = "Next" if dir > 0 else "Prev"
		UITheme.apply_item_button(b)
		Juicy.attach(b)
		b.pressed.connect(func() -> void: stepped.emit(dir))
		return b

	func show_state(chosen: String, owned: String, punch: bool) -> void:
		var options: Array = slot["options"]
		var at := 0
		var owned_at := 0
		for i in options.size():
			if String(options[i]["id"]) == chosen:
				at = i
			if String(options[i]["id"]) == owned:
				owned_at = i
		var option: Dictionary = options[at]
		_name.text = String(option["label"])
		var price := int(option.get("price", 0))
		if at == owned_at:
			_price.text = "INSTALLED"
			_price.add_theme_color_override("font_color", UITheme.GOOD)
		else:
			_price.text = GameState.format_money(price) if price > 0 else "FREE"
			_price.add_theme_color_override("font_color", UITheme.MONEY)
		_dots.current = at
		_dots.owned = owned_at
		_dots.queue_redraw()
		if punch:
			Juicy.punch(_name, 1.12, 0.2)


class ArrowButton extends Button:
	var dir := 1

	func _init() -> void:
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(44, 44)

	func _draw() -> void:
		var c := size * 0.5
		var s := 9.0
		var col := UITheme.TEXT if not disabled else UITheme.TEXT_MUTED
		draw_colored_polygon(PackedVector2Array([c + Vector2(s * 0.8 * dir, 0.0),
			c + Vector2(-s * 0.6 * dir, -s), c + Vector2(-s * 0.6 * dir, s)]), col)


## A dot per option: the pick filled white, the installed one a green ring.
class Dots extends Control:
	signal picked(index: int)
	const GAP := 18.0
	const R := 4.0
	var count := 0
	var current := 0
	var owned := 0

	func _init() -> void:
		custom_minimum_size = Vector2(0, 16)
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func _x(i: int) -> float:
		return size.x * 0.5 + (float(i) - float(count - 1) * 0.5) * GAP

	func _draw() -> void:
		var y := size.y * 0.5
		for i in count:
			var at := Vector2(_x(i), y)
			if i == current:
				draw_circle(at, R + 1.0, UITheme.TEXT)
			else:
				draw_arc(at, R, 0.0, TAU, 16, UITheme.TEXT_MUTED, 1.5)
			if i == owned and i != current:
				draw_circle(at, 1.8, UITheme.GOOD)

	## Left / right on a controller ([PadNav]): the next dot.
	func pad_step(dir: int) -> bool:
		if count > 0:
			picked.emit(posmod(current + dir, count))
		return true

	func _gui_input(event: InputEvent) -> void:
		var button := event as InputEventMouseButton
		if button == null or not button.pressed or button.button_index != MOUSE_BUTTON_LEFT:
			return
		var best := -1
		var best_d := GAP * 0.6
		for i in count:
			var d := absf(button.position.x - _x(i))
			if d < best_d:
				best = i
				best_d = d
		if best >= 0:
			picked.emit(best)
			accept_event()
