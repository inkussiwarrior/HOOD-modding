extends JuicyWindow

## Crafting bench UI: pick a recipe on the left, review the two inputs and the
## output on the right, then craft.
##
## The layout is deliberately generic - it reads whatever RecipeData the station
## exposes, so adding a third input later only means extending the detail pane.

@onready var recipe_list: VBoxContainer = %RecipeList
@onready var tier_label: Label = %TierLabel
@onready var title_label: Label = %Title
@onready var close_button: Button = %CloseButton
@onready var detail_name: Label = %DetailName
@onready var detail_desc: Label = %DetailDesc
@onready var input_a_icon: TextureRect = %InputAIcon
@onready var input_a_text: Label = %InputAText
@onready var input_b_icon: TextureRect = %InputBIcon
@onready var input_b_text: Label = %InputBText
@onready var output_icon: TextureRect = %OutputIcon
@onready var output_text: Label = %OutputText
@onready var progress: ProgressBar = %Progress
@onready var craft_button: Button = %CraftButton
@onready var empty_hint: Label = %EmptyHint
@onready var output_tray: Control = %OutputTray
@onready var output_ready_icon: TextureRect = %OutputReadyIcon
@onready var output_ready_text: Label = %OutputReadyText
@onready var take_button: Button = %TakeButton
@onready var status_label: Label = %StatusLabel

## Set by the CraftingTable that opened this window.
var station_path: NodePath = ^""

var _station: CraftingTable
var _selected: RecipeData
var _buttons: Dictionary = {}      ## recipe id -> Button
var _awaiting_craft: float = -1.0
## [method _process]'s tray catch-all cadence, its countdown, and the tray
## text colour last set ([method _tray_color]).
const TRAY_REFRESH_SECONDS := 0.25
var _tray_left := 0.0
var _tray_shown_color := Color(0, 0, 0, 0)
var _layout_mode := false
## Tabletop hints, the HUD focus marker look ([WorldPrompt]): on the plate
## (parts go here, with the count), on the pad ([LMB] Craft) and on the
## finished item ([LMB] Take).
var _plate_hint: WorldPrompt
var _pad_hint: WorldPrompt
var _take_hint: WorldPrompt

## Controller on the tabletop (no cursor; [method pad_input]): a focus walks
## the loose parts, the pad and the finished item (D-pad / left stick); A
## picks a part up, the left stick or D-pad carries it over the bench and A
## puts it down; A on the pad crafts, on the item bags it; B puts a held part
## down, else leaves like Escape.
const PAD_CARRY_SPEED := 0.8
const PAD_CARRY_CURVE := 1.4
## Bracket prompt on the focused or held part ([A] Grab / [A] Place [LS] Move).
var _focus_hint: WorldPrompt
## &"part", &"pad" or &"output", and its node ([method pad_focus]).
var _pad_kind: StringName = &""
var _pad_node: Node3D
var _pad_dir := Vector2i.ZERO
var _pad_stick_dir := Vector2i.ZERO
var _pad_repeat := 0.0

## Batch count (0.14.21): how many of the picked recipe CRAFT makes at once on
## the tabletop bench, per recipe while the window is open. [-] / [+] (pad
## focus walks them like any button); [+] goes dark at the most the bag covers
## and the bench fits ([method batch_max]).
var _count_row: HBoxContainer
var _count_minus: Button
var _count_plus: Button
var _count_label: Label
var _count_max_label: Label
var _counts: Dictionary = {}      ## recipe id -> count


func _on_ready_configured() -> void:
	# Only ticks while open (see _on_before_open); not from boot.
	set_process(false)
	_build_count_row()
	close_button.pressed.connect(close)
	craft_button.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	take_button.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	craft_button.pressed.connect(_on_craft_pressed)
	take_button.pressed.connect(_on_take_pressed)
	GameState.tier_changed.connect(func(_t: int) -> void:
		if is_open:
			_rebuild_list())
	progress.visible = false
	output_tray.visible = true
	_set_status("Pick a recipe.")
	_show_detail(null)


## Called by the bench before the window opens so we do not depend on a path
## surviving a scene reload. Walks up from whatever node we were handed
## (the Interactable, the table itself, ...).
func bind_station(node: Node) -> void:
	var n := node
	while n != null and not (n is CraftingTable):
		n = n.get_parent()
	_station = n as CraftingTable
	if _station != null:
		station_path = _station.get_path()
		_connect_station()


func _connect_station() -> void:
	if _station == null:
		return
	if not _station.craft_finished.is_connected(_on_craft_finished):
		_station.craft_finished.connect(_on_craft_finished)
	if not _station.craft_started.is_connected(_on_craft_started):
		_station.craft_started.connect(_on_craft_started)
	if not _station.output_changed.is_connected(_on_output_changed):
		_station.output_changed.connect(_on_output_changed)
	if not _station.craft_rejected.is_connected(_on_craft_rejected):
		_station.craft_rejected.connect(_on_craft_rejected)


func _on_before_open() -> void:
	if _station == null or not is_instance_valid(_station):
		_station = get_node_or_null(station_path) as CraftingTable
	if _station == null:
		_resolve_station()
	_connect_station()
	_bind_inventory()
	_layout_mode = false
	_counts.clear()
	_show_recipe_panel()
	_rebuild_list()
	_refresh_output_tray()
	set_process(true)


func _on_before_close() -> void:
	set_process(false)
	_layout_mode = false
	_pad_clear()
	_hide_layout_hints()
	_show_recipe_panel()
	if _station != null and is_instance_valid(_station) and _station.uses_tabletop:
		_station.end_local_session()


func _input(event: InputEvent) -> void:
	if not is_open or not _layout_mode:
		return
	if _station != null and _station.handle_craft_input(event):
		get_viewport().set_input_as_handled()


## The recipe list walks like any window; the tabletop has no controls of its
## own to walk: [method pad_input] owns the pad there.
func pad_nav_roots() -> Array:
	return [] if _layout_mode else [self]


func _is_tabletop() -> bool:
	return _station != null and _station.uses_tabletop


func _enter_layout() -> void:
	_layout_mode = true
	if _panel != null:
		_panel.visible = false
	if _backdrop != null:
		_backdrop.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	progress.visible = false


func _exit_layout() -> void:
	_layout_mode = false
	_pad_clear()
	_hide_layout_hints()
	_show_recipe_panel()
	_rebuild_list()
	_set_status("Pick a recipe.")


func _show_recipe_panel() -> void:
	if _panel != null:
		_panel.visible = true
	if _backdrop != null:
		_backdrop.visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP


func _bind_inventory() -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	if not player.inventory.changed.is_connected(_on_inventory_changed):
		player.inventory.changed.connect(_on_inventory_changed)


func _on_inventory_changed() -> void:
	if is_open:
		_refresh_availability()
		if _selected != null:
			_show_detail(_selected)


func _process(_delta: float) -> void:
	if _station == null or not is_instance_valid(_station):
		_resolve_station()
	if _layout_mode:
		progress.visible = false
		_tick_pad(_delta)
		_tick_layout_hints()
		return
	if _station != null:
		var busy := _station.is_busy()
		progress.visible = busy
		if busy:
			progress.value = _station.craft_progress() * 100.0
			_awaiting_craft = -1.0
		elif _station.has_pending_output():
			_awaiting_craft = -1.0
		elif _awaiting_craft >= 0.0:
			_awaiting_craft -= _delta
			if _awaiting_craft < 0.0:
				_set_status("The bench didn't start. Rejoin the session.", true)
				_refresh_buttons()
	# The station's craft and output signals refresh the tray at once; this
	# catch-all (bag contents for the buttons) runs a few times a second.
	_tray_left -= _delta
	if _tray_left <= 0.0:
		_tray_left = TRAY_REFRESH_SECONDS
		_refresh_output_tray()


func _resolve_station() -> CraftingTable:
	if _station != null and is_instance_valid(_station):
		return _station
	var player := UIManager.local_player as Node3D
	var best: CraftingTable = null
	var best_d := INF
	for node: Node in get_tree().get_nodes_in_group(&"crafting_station"):
		if node.has_meta(&"build_ghost"):
			continue
		var table := node as CraftingTable
		if table == null:
			continue
		var d := 0.0
		if player != null:
			d = player.global_position.distance_to(table.global_position)
		if d < best_d:
			best_d = d
			best = table
	if best != null:
		bind_station(best)
	return _station


func _refresh_buttons() -> void:
	var pending := _station != null and _station.has_pending_output()
	var busy := _station != null and _station.is_busy()
	# Never disable CRAFT/GRAB: a disabled Button swallows the click with no
	# signal, which reads as "nothing happens".
	craft_button.disabled = false
	take_button.disabled = false
	if pending:
		craft_button.text = "GRAB YOUR ITEM FIRST"
		take_button.modulate = Color.WHITE
	elif busy:
		craft_button.text = "CRAFTING..."
		take_button.modulate = Color(1, 1, 1, 0.45)
	else:
		var times := craft_count()
		craft_button.text = "CRAFT" if times <= 1 else "CRAFT x%d" % times
		take_button.modulate = Color(1, 1, 1, 0.45)
	take_button.text = "GRAB"


# --------------------------------------------------------------------------
# Tabletop hints
# --------------------------------------------------------------------------

## Where the parts go and where to click, pinned on the bench while the
## tabletop is up. Only runs while this window is open in layout mode.
func _tick_layout_hints() -> void:
	var player := UIManager.local_player as Player
	var cam := player.camera if player != null else null
	var session := _station.get_node_or_null(^"CraftSession") if _station != null else null
	if cam == null or session == null:
		_hide_layout_hints()
		return
	if _plate_hint == null:
		_plate_hint = _make_hint("PlateHint")
		_pad_hint = _make_hint("PadHint")
		_take_hint = _make_hint("TakeHint")
	_tick_focus_hint(cam, session)
	var output := session.get(&"_output") as Node3D
	if output != null and is_instance_valid(output):
		_plate_hint.hide_prompt()
		_pad_hint.hide_prompt()
		if bool(session.get(&"_taking")):
			_take_hint.hide_prompt()
		else:
			# A batch: one hint over the middle of the results, with the total.
			var at := output.global_position
			var total := ""
			var many: Array = session.call(&"output_parts")
			if _station.layout_count() > 1 and many.size() > 1:
				at = Vector3.ZERO
				for piece: Node3D in many:
					at += piece.global_position
				at /= many.size()
				total = "x%d" % _station.output_count
			_take_hint.track(cam, at, "Take", "", total,
				UITheme.GOOD if total != "" else Color.WHITE, "", _hint_key(&"output"), 3)
		return
	_take_hint.hide_prompt()
	if bool(session.get(&"_smelting")):
		_plate_hint.hide_prompt()
		_pad_hint.hide_prompt()
		return
	var plate := _station.get_node_or_null(^"Hopper") as Node3D
	var pad := _station.get_node_or_null(^"SmeltPad") as Node3D
	var ready := _selected != null and bool(session.call(&"hopper_ready", _selected))
	if plate != null:
		var count := _plate_count(session)
		_plate_hint.track(cam, plate.global_position, "Parts here", "",
			count, UITheme.GOOD if ready else WorldPrompt.TEXT_COLOR, "", "", 1)
	if pad != null:
		_pad_hint.track(cam, pad.global_position, "Craft", "", "", Color.WHITE, "", _hint_key(&"pad"), 2)
		# Dim until every part is on the plate.
		_pad_hint.modulate.a = 1.0 if ready else 0.5


## "2 / 3": parts on the plate out of what the picked recipe needs (times the
## batch laid out).
func _plate_count(session: Node) -> String:
	if _selected == null:
		return ""
	var need := 0
	var inputs := CraftingTable.batch_inputs(_selected,
		_station.layout_count() if _station != null else 1)
	for id: Variant in inputs:
		need += int(inputs[id])
	var have := 0
	var counts := session.call(&"plate_counts") as Dictionary
	for id: Variant in inputs:
		have += mini(int(counts.get(StringName(id), 0)), int(inputs[id]))
	return "%d / %d" % [have, need]


func _make_hint(node_name: String) -> WorldPrompt:
	var hint := WorldPrompt.new()
	hint.name = node_name
	add_child(hint)
	return hint


## LMB with the mouse; on a pad A, and only on the focused one.
func _hint_key(kind: StringName) -> String:
	if not Pad.nav_active():
		return "LMB"
	return "A" if _pad_kind == kind else ""


func _hide_layout_hints() -> void:
	for hint: WorldPrompt in [_plate_hint, _pad_hint, _take_hint, _focus_hint]:
		if hint != null:
			hint.hide_prompt()


## The hint pinned on the plate, pad or finished item (smoke / captures).
func layout_hint(which: StringName) -> WorldPrompt:
	match which:
		&"plate":
			return _plate_hint
		&"pad":
			return _pad_hint
		&"take":
			return _take_hint
		&"focus":
			return _focus_hint
	return null


# --------------------------------------------------------------------------
# Tabletop on a controller
# --------------------------------------------------------------------------

func _session() -> Node:
	if _station == null or not is_instance_valid(_station):
		return null
	return _station.get_node_or_null(^"CraftSession")


func _tabletop_camera() -> Camera3D:
	var player := UIManager.local_player as Player
	return player.camera if player != null else null


## Pad buttons and sticks on the tabletop, before [PadNav] sees them.
func pad_input(event: InputEvent) -> bool:
	if not _layout_mode:
		return false
	var motion := event as InputEventJoypadMotion
	if motion != null:
		# The left stick walks the focus or carries the part ([method _tick_pad]).
		return motion.axis == JOY_AXIS_LEFT_X or motion.axis == JOY_AXIS_LEFT_Y
	var button := event as InputEventJoypadButton
	if button == null:
		return false
	match button.button_index:
		JOY_BUTTON_A:
			if button.pressed:
				pad_accept()
			return true
		JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT:
			var dir := PadNav._dpad_dir(button.button_index)
			if button.pressed:
				_pad_dir = dir
				_pad_repeat = PadNav.REPEAT_DELAY
				if _held_part() == null:
					pad_step(dir)
			elif _pad_dir == dir:
				_pad_dir = Vector2i.ZERO
			return true
	return false


## B: a part in hand goes down first; else Escape (refund and leave).
func pad_back() -> bool:
	if _layout_mode and _held_part() != null:
		_session().call(&"pad_drop")
		Sfx.play_ui(&"ui_close", -16.0)
		return true
	return false


## A on the tabletop: grab / put down a part, craft on the pad, bag the item.
func pad_accept() -> void:
	var session := _session()
	if session == null or bool(session.call(&"pad_locked")):
		return
	if _held_part() != null:
		session.call(&"pad_drop")
		return
	_pad_validate()
	match _pad_kind:
		&"part":
			if bool(session.call(&"pad_grab", _pad_node)):
				Sfx.play_ui(&"ui_menu_click", -12.0)
		&"pad":
			session.call(&"pad_smelt")
		&"output":
			session.call(&"pad_take")
			_pad_clear()


## What the pad focus is on: {kind, node} ({} for nothing).
func pad_focus() -> Dictionary:
	_pad_validate()
	if _pad_kind == &"":
		return {}
	return {"kind": _pad_kind, "node": _pad_node}


## Focus [param node] (a loose part, the SmeltPad or the result).
func pad_focus_on(node: Node3D) -> void:
	for t: Dictionary in _pad_targets():
		if t["node"] == node:
			_pad_kind = t["kind"]
			_pad_node = node
			return


func _held_part() -> RigidBody3D:
	var session := _session()
	return session.call(&"held_part") as RigidBody3D if session != null else null


## Everything the pad can land on, with screen rects for [method PadNav.best_toward].
func _pad_targets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var session := _session()
	var cam := _tabletop_camera()
	if session == null or cam == null or bool(session.call(&"pad_locked")):
		return out
	var found: Array[Dictionary] = []
	var output := session.call(&"output_part") as Node3D
	if output != null:
		found.append({"kind": &"output", "node": output})
	else:
		for part: RigidBody3D in session.call(&"pad_parts"):
			found.append({"kind": &"part", "node": part})
		var pad := _station.get_node_or_null(^"SmeltPad") as Node3D
		if pad != null:
			found.append({"kind": &"pad", "node": pad})
	for t: Dictionary in found:
		var at := (t["node"] as Node3D).global_position
		if cam.is_position_behind(at):
			continue
		t["control"] = null
		t["key"] = out.size()
		t["rect"] = Rect2(cam.unproject_position(at) - Vector2(4.0, 4.0), Vector2(8.0, 8.0))
		out.append(t)
	return out


## Drops a focus that left the bench and picks a fresh one when there is
## none: the result, else the left-most part on screen, else the pad.
func _pad_validate() -> void:
	var all := _pad_targets()
	for t: Dictionary in all:
		if t["node"] == _pad_node and t["kind"] == _pad_kind:
			return
	_pad_kind = &""
	_pad_node = null
	var best: Dictionary = {}
	for t: Dictionary in all:
		if t["kind"] == &"output":
			best = t
			break
		if best.is_empty() or (t["kind"] == &"part" and (best["kind"] != &"part" \
				or (t["rect"] as Rect2).position.x < (best["rect"] as Rect2).position.x)):
			best = t
	if not best.is_empty():
		_pad_kind = best["kind"]
		_pad_node = best["node"]


## Moves the focus one step [param dir] on screen.
func pad_step(dir: Vector2i) -> void:
	_pad_validate()
	var all := _pad_targets()
	var from: Dictionary = {}
	for t: Dictionary in all:
		if t["node"] == _pad_node:
			from = t
	if from.is_empty():
		return
	var next := PadNav.best_toward(from["rect"], Vector2(dir), all, from)
	if next.is_empty():
		return
	_pad_kind = next["kind"]
	_pad_node = next["node"]
	Sfx.play_ui(&"ui_menu_hover", -16.0)


func _pad_clear() -> void:
	_pad_kind = &""
	_pad_node = null
	_pad_dir = Vector2i.ZERO
	_pad_stick_dir = Vector2i.ZERO
	if _focus_hint != null:
		_focus_hint.hide_prompt()


## Every tabletop frame: on a pad, carry the held part or walk the focus with
## the stick; back on the mouse, a part the pad held goes down.
func _tick_pad(delta: float) -> void:
	var session := _session()
	if session == null:
		return
	if not Pad.nav_active():
		if session.call(&"pad_aim") != Vector3.INF:
			session.call(&"pad_drop")
		if _pad_kind != &"":
			_pad_clear()
		return
	# Raw axes: a stick eaten by the menu has its move actions released.
	var stick := Pad._radial(Vector2(Input.get_joy_axis(Pad.device, JOY_AXIS_LEFT_X),
		Input.get_joy_axis(Pad.device, JOY_AXIS_LEFT_Y)))
	if _held_part() != null:
		stick += Vector2(_pad_dir)
		if stick.length() > 1.0:
			stick = stick.normalized()
		var cam := _tabletop_camera()
		if stick.length() > 0.0 and cam != null:
			# Stick up carries the part away from the camera, right to its right.
			var right := cam.global_basis.x
			var away := cam.global_basis.y - cam.global_basis.z
			right.y = 0.0
			away.y = 0.0
			var tilt := pow(stick.length(), PAD_CARRY_CURVE)
			var heading := (right.normalized() * stick.x - away.normalized() * stick.y).normalized()
			session.call(&"pad_carry", heading * tilt * PAD_CARRY_SPEED * delta)
		_pad_stick_dir = Vector2i.ZERO
		return
	# Walking the focus: the stick steps like the D-pad; both repeat when held.
	var dir := Vector2i.ZERO
	var limit := PadNav.STICK_OFF if _pad_stick_dir != Vector2i.ZERO else PadNav.STICK_ON
	if stick.length() > limit:
		if absf(stick.x) > absf(stick.y):
			dir = Vector2i.RIGHT if stick.x > 0.0 else Vector2i.LEFT
		else:
			dir = Vector2i.DOWN if stick.y > 0.0 else Vector2i.UP
	if dir != _pad_stick_dir:
		_pad_stick_dir = dir
		if dir != Vector2i.ZERO:
			_pad_repeat = PadNav.REPEAT_DELAY
			pad_step(dir)
		return
	var held_dir := _pad_stick_dir if _pad_stick_dir != Vector2i.ZERO else _pad_dir
	if held_dir != Vector2i.ZERO:
		_pad_repeat -= delta
		if _pad_repeat <= 0.0:
			_pad_repeat = PadNav.REPEAT_EVERY
			pad_step(held_dir)


## The bracket prompt on the focused or held part (pad only).
func _tick_focus_hint(cam: Camera3D, session: Node) -> void:
	if _focus_hint == null:
		_focus_hint = _make_hint("FocusHint")
	if not Pad.nav_active():
		_focus_hint.hide_prompt()
		return
	# Also keeps the pad / result keys honest ([method _hint_key]): nothing is
	# focused while the clip plays.
	_pad_validate()
	var held := session.call(&"held_part") as RigidBody3D
	if bool(session.call(&"pad_locked")):
		_focus_hint.hide_prompt()
		return
	if held != null:
		_focus_hint.track_box(cam, held.call(&"box_corners"), "Place  [WASD] Move", "A", 4)
		return
	if _pad_kind == &"part" and _pad_node != null:
		_focus_hint.track_box(cam, _pad_node.call(&"box_corners"), "Grab", "A",
			5 + _pad_node.get_instance_id() % 1000000)
		return
	_focus_hint.hide_prompt()


# --------------------------------------------------------------------------
# Recipe list
# --------------------------------------------------------------------------

func _rebuild_list() -> void:
	for child: Node in recipe_list.get_children():
		child.queue_free()
	_buttons.clear()

	var station_id: StringName = _station.station_id if _station != null else &"crafting_table"
	var recipes: Array[RecipeData] = []
	if _station != null and _station.has_method("visible_recipes"):
		recipes = _station.visible_recipes(GameState.tier)
	else:
		recipes = ItemDB.recipes_for_station(station_id, GameState.tier)
	if title_label != null:
		var label := _station.station_label if _station != null else "Crafting Bench"
		title_label.text = label.to_upper()
	tier_label.text = "%s  -  tier %d" % [GameState.perks()["title"], GameState.tier]
	empty_hint.visible = recipes.is_empty()

	for recipe: RecipeData in recipes:
		var button := Button.new()
		button.text = "  %s" % recipe.display_name
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.custom_minimum_size = Vector2(0, 42)
		button.focus_mode = Control.FOCUS_NONE
		button.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
		button.expand_icon = true
		button.add_theme_constant_override("icon_max_width", 28)
		button.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var item := ItemDB.get_item(recipe.output_id)
		button.icon = Placeholder.icon_for(item)
		if item != null:
			button.tooltip_text = item.description
		Juicy.attach(button)
		UITheme.apply_item_button(button)
		button.pressed.connect(_on_recipe_selected.bind(recipe))
		recipe_list.add_child(button)
		_buttons[recipe.id] = button

	_refresh_availability()
	if not recipes.is_empty():
		_on_recipe_selected(recipes[0])
	else:
		_show_detail(null)


func _refresh_availability() -> void:
	for id: Variant in _buttons:
		var recipe := ItemDB.get_recipe(StringName(id))
		var button: Button = _buttons[id]
		if recipe == null or button == null:
			continue
		var ok := _has_inputs(recipe)
		button.add_theme_color_override("font_color",
			UITheme.TEXT if ok else UITheme.TEXT_MUTED)


func _on_recipe_selected(recipe: RecipeData) -> void:
	_selected = recipe
	_show_detail(recipe)


# --------------------------------------------------------------------------
# Detail pane
# --------------------------------------------------------------------------

func _show_detail(recipe: RecipeData) -> void:
	if recipe == null:
		detail_name.text = "No recipe"
		detail_desc.text = "Pay your bills to unlock more."
		_set_chip(input_a_icon, input_a_text, &"", 0, false)
		_set_chip(input_b_icon, input_b_text, &"", 0, false)
		_set_chip(output_icon, output_text, &"", 0, true)
		_refresh_count_row()
		_refresh_buttons()
		return

	# The chips read for the whole batch: what it takes and what it makes.
	var times := craft_count()
	detail_name.text = recipe.display_name
	var extra_line := _extra_input_line(recipe, times)
	detail_desc.text = recipe.description if extra_line == "" else "%s\n%s" % [recipe.description, extra_line]
	_set_chip(input_a_icon, input_a_text, recipe.input_a_id, recipe.input_a_count * times, false)
	_set_chip(input_b_icon, input_b_text, recipe.input_b_id, recipe.input_b_count * times, false)
	_set_chip(output_icon, output_text, recipe.output_id, recipe.output_count * times, true)
	_refresh_count_row()
	_refresh_buttons()
	Juicy.punch(output_icon, 1.12, 0.28)


func _extra_input_line(recipe: RecipeData, times: int = 1) -> String:
	if recipe == null or recipe.extra_inputs.is_empty():
		return ""
	var bits: PackedStringArray = []
	for key: Variant in recipe.extra_inputs:
		var id := StringName(key)
		var need := int(recipe.extra_inputs[key]) * times
		bits.append("%d / %d %s" % [_owned(id), need, ItemDB.display_name(id)])
	return "Also: " + ", ".join(bits)


# --------------------------------------------------------------------------
# Batch count
# --------------------------------------------------------------------------

func _build_count_row() -> void:
	var detail := craft_button.get_parent()
	_count_row = HBoxContainer.new()
	_count_row.name = "CountRow"
	_count_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_count_row.add_theme_constant_override("separation", 10)
	var title := Label.new()
	title.name = "CountTitle"
	title.text = "Amount"
	title.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	_count_row.add_child(title)
	_count_minus = _count_button("CountMinus", "-", -1)
	_count_label = Label.new()
	_count_label.name = "CountValue"
	_count_label.custom_minimum_size = Vector2(44, 0)
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_count_label.add_theme_font_size_override("font_size", UITheme.FONT_LG)
	_count_label.add_theme_color_override("font_color", UITheme.TEXT)
	_count_row.add_child(_count_label)
	_count_plus = _count_button("CountPlus", "+", 1)
	_count_max_label = Label.new()
	_count_max_label.name = "CountMax"
	_count_max_label.custom_minimum_size = Vector2(72, 0)
	_count_max_label.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
	_count_row.add_child(_count_max_label)
	detail.add_child(_count_row)
	detail.move_child(_count_row, craft_button.get_index())
	_count_row.visible = false


func _count_button(node_name: String, text: String, dir: int) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text # NO_TRANSLATE
	button.custom_minimum_size = Vector2(44, 36)
	button.focus_mode = Control.FOCUS_NONE
	button.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.apply_item_button(button)
	button.add_theme_font_size_override("font_size", UITheme.FONT_LG)
	button.add_theme_color_override("font_disabled_color", UITheme.TEXT_MUTED)
	Juicy.attach(button)
	button.pressed.connect(step_count.bind(dir))
	_count_row.add_child(button)
	return button


## How many CRAFT makes of the picked recipe: 1 off the tabletop, else the
## chosen count held to [method batch_max].
func craft_count() -> int:
	if _selected == null or not _is_tabletop():
		return 1
	return clampi(int(_counts.get(_selected.id, 1)), 1, batch_max(_selected))


## The biggest count [param recipe] can take now: what the bag covers and the
## bench fits (at least 1, so a short bag still reads as one craft).
func batch_max(recipe: RecipeData) -> int:
	if recipe == null or _station == null or not is_instance_valid(_station):
		return 1
	return maxi(1, mini(_station.max_batch(recipe), _affordable(recipe)))


func _affordable(recipe: RecipeData) -> int:
	var player := UIManager.local_player as Player
	return CraftingTable.affordable(player.inventory if player != null else null, recipe)


## [-] / [+]: one less or one more of the picked recipe.
func step_count(dir: int) -> void:
	if _selected == null:
		return
	var before := craft_count()
	set_craft_count(before + dir)
	if craft_count() != before:
		Sfx.play_ui(&"ui_menu_click", -12.0)
		Juicy.punch(_count_label, 1.2, 0.2)


func set_craft_count(count: int) -> void:
	if _selected == null:
		return
	_counts[_selected.id] = clampi(count, 1, batch_max(_selected))
	_show_detail(_selected)


func _refresh_count_row() -> void:
	if _count_row == null:
		return
	_count_row.visible = _selected != null and _is_tabletop()
	if not _count_row.visible:
		return
	var count := craft_count()
	var top := batch_max(_selected)
	var fit := _station.max_batch(_selected)
	var can := _affordable(_selected)
	_count_label.text = str(count)
	_count_minus.disabled = count <= 1
	# Dark at the most the bag covers (or the bench fits).
	_count_plus.disabled = count >= top
	_count_max_label.text = "Max %d" % mini(fit, can)
	_count_plus.tooltip_text = "The bench fits %d at once." % fit if fit < can else ""


func _set_chip(icon: TextureRect, label: Label, id: StringName, needed: int, is_output: bool) -> void:
	if id == &"":
		icon.texture = null
		label.text = ""
		return
	var item := ItemDB.get_item(id)
	icon.texture = Placeholder.icon_for(item)
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.tooltip_text = item.description if item != null else ""
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE

	if is_output:
		label.text = "%s\nx%d" % [ItemDB.display_name(id), needed]
		label.add_theme_color_override("font_color", UITheme.ACCENT)
		return
	var owned := _owned(id)
	label.text = "%s\n%d / %d" % [ItemDB.display_name(id), owned, needed]
	label.add_theme_color_override("font_color",
		UITheme.TEXT if owned >= needed else UITheme.ERROR)


func _owned(id: StringName) -> int:
	var player := UIManager.local_player as Player
	if player == null:
		return 0
	return player.inventory.count_of(id)


func _has_inputs(recipe: RecipeData, times: int = 1) -> bool:
	var player := UIManager.local_player as Player
	if player == null:
		return false
	return player.inventory.has_all(CraftingTable.batch_inputs(recipe, times))


func _on_craft_pressed() -> void:
	_resolve_station()
	if _selected == null:
		_set_status("Pick a recipe on the left first.", true)
		return
	if _station == null:
		_set_status("No crafting bench nearby.", true)
		Juicy.shake(craft_button, 8.0, 0.3)
		return
	if _station.has_pending_output():
		_set_status("Grab the finished item first.", true)
		Juicy.shake(craft_button, 8.0, 0.3)
		return
	if _station.is_busy():
		_set_status("The bench is still working...", true)
		return
	var times := craft_count()
	if not _has_inputs(_selected, times):
		_set_status("Missing materials for %s." % _selected.display_name, true)
		Juicy.shake(craft_button, 8.0, 0.3)
		return
	var err := _station.request_craft(_selected.id, times)
	if err != "":
		if status_label == null or status_label.text != err:
			_set_status(err, true)
		progress.visible = false
		Juicy.shake(craft_button, 8.0, 0.3)
		_refresh_buttons()
		return
	if _is_tabletop():
		_enter_layout()
		return
	_set_status("Crafting %s..." % _selected.display_name)
	progress.visible = true
	_awaiting_craft = 2.5
	_refresh_buttons()
	Juicy.punch(craft_button, 1.15, 0.3)


func _on_take_pressed() -> void:
	_resolve_station()
	if _station == null or not _station.has_pending_output():
		_set_status("Nothing to grab yet. Craft something first.", true)
		return
	var label := ItemDB.display_name(_station.output_id)
	_station.request_take()
	_set_status("Grabbed %s." % label)
	Juicy.punch(take_button, 1.15, 0.3)


func _on_craft_rejected(reason: String) -> void:
	if not is_open:
		return
	_awaiting_craft = -1.0
	progress.visible = false
	# A client enters the tabletop on CRAFT before the host answers: a refused
	# craft (no parts were dumped) puts the recipe list back.
	if _layout_mode and _station != null and not _station.is_layout():
		_exit_layout()
	_set_status(reason, true)
	_refresh_buttons()


func _on_craft_started(recipe_id: StringName, duration: float) -> void:
	if not is_open:
		return
	_awaiting_craft = -1.0
	if _is_tabletop() or duration <= 0.0:
		_enter_layout()
		return
	progress.visible = true
	var label := _selected.display_name if _selected != null else "item"
	_set_status("Crafting %s..." % label)
	_refresh_buttons()


func _on_craft_finished(_recipe_id: StringName) -> void:
	if not is_open:
		return
	Juicy.punch(output_icon, 1.35, 0.5)
	_refresh_availability()
	_refresh_output_tray()
	if _is_tabletop():
		_set_status("Done. Click it to bag it.")
		return
	if _station != null and _station.has_pending_output():
		_set_status("Done.")


func _on_output_changed(item_id: StringName, count: int) -> void:
	_refresh_output_tray()
	if _is_tabletop():
		if count <= 0 and _layout_mode:
			_exit_layout()
		return
	if count > 0:
		Juicy.punch(output_tray, 1.08, 0.32)
		_set_status("Ready: %s x%d" % [ItemDB.display_name(item_id), count])


func _set_status(text: String, is_error: bool = false) -> void:
	if status_label == null:
		return
	status_label.text = text
	status_label.add_theme_color_override("font_color",
		UITheme.ERROR if is_error else UITheme.ACCENT)
	if is_error:
		Sfx.play_ui(&"ui_error", -12.0)


## [member output_ready_text]'s colour, set only when it changes.
func _tray_color(color: Color) -> void:
	if color == _tray_shown_color:
		return
	_tray_shown_color = color
	output_ready_text.add_theme_color_override("font_color", color)


func _refresh_output_tray() -> void:
	if _is_tabletop():
		output_tray.visible = false
		_refresh_buttons()
		return
	output_tray.visible = true
	var pending := _station != null and is_instance_valid(_station) and _station.has_pending_output()
	if not pending:
		output_ready_icon.texture = null
		output_ready_text.text = "Crafted item appears here.\nPress GRAB when it is ready."
		_tray_color(UITheme.TEXT_MUTED)
		_refresh_buttons()
		return
	var item := ItemDB.get_item(_station.output_id)
	output_ready_icon.texture = Placeholder.icon_for(item)
	output_ready_text.text = "Ready\n%s x%d" % [
		ItemDB.display_name(_station.output_id), _station.output_count]
	_tray_color(UITheme.GOOD)
	_refresh_buttons()
