class_name CharacterCreatorWindow
extends JuicyWindow

## New-tenant body builder (WHO ARE YOU?). The body stands on the stage right
## of the controls; drag it to turn it, the wheel zooms.
##
## Left column, top to bottom: the body type pair (Male / Female glyphs,
## [constant CharacterLook.BODIES]; every other option carries over), the
## vertical tab rail ([constant TABS], glyph tiles) and RANDOMIZE / CONFIRM.
## A tab slides its options card out from behind the rail (the rail draws on
## top, so the tabs stay in view); another tab slides the old card back in
## first. Clicking the open tab tucks its card away. LB / RB (or the D-pad)
## step the tabs on a controller; the left stick is the cursor as in every
## window. Each tab frames the camera on its part ([code]zoom[/code]).
##
## HEAD: no hat or one of three starter hats, hair colour. FACE: skin, eyes
## (colour and five sliders), mouth. BODY / PANTS / BOOTS: the base part
## (drawn in its colour) or one of three starter pieces, and the base part's
## colour; picking a colour puts the base part back on. Starter pieces are
## [constant ClothingCatalog.STARTER]; confirm sends them with the look and
## the host wears them ([method Player.server_wear_starter]). The look itself
## is saved as before ([CharacterLook]).

const ClothingShop := preload("res://scripts/props/clothing_catalog.gd")
const CHAR_SCENE := preload("res://scenes/characters/base_character.tscn")
const BODY_CAM_POS := Vector3(0.0, 1.0, 3.9)
const BODY_CAM_LOOK := Vector3(0.0, 0.95, 0.0)
const FACE_CAM_POS := Vector3(0.0, 1.72, 0.78)
const FACE_CAM_LOOK := Vector3(0.0, 1.69, 0.0)
## Mid-zoom raises the shot this much (metres), so a hat keeps room above it.
const CAM_LIFT := 0.12
const SWATCH_SIZE := Vector2(20, 20)

## Screen margin, the rail's width, how far a card tucks under the rail, the
## card's width, a clothing tile's side and the gap between the column's parts.
const MARGIN := 24.0
const RAIL_W := 72.0
const TUCK := 4.0
const DRAWER_W := 360.0
const PIECE_TILE := 78.0
const GAP := 10.0
## A card's slide (in and out), as the build panel's.
const SLIDE := StoreBuildPanel.SLIDE

## The rail, top to bottom. [code]zoom[/code]: the camera (0 the whole body,
## 1 the face); [code]slot[/code]: the [constant ClothingCatalog.STARTER] tab
## its tiles come from; [code]part[/code]: the look key of the base part.
const TABS: Array[Dictionary] = [
	{"id": &"head", "label": "Head", "glyph": &"cap", "zoom": 0.5, "slot": &"hats"},
	{"id": &"face", "label": "Face", "glyph": &"face", "zoom": 0.85},
	{"id": &"body", "label": "Body", "glyph": &"shirt", "zoom": 0.0, "slot": &"body", "part": "shirt"},
	{"id": &"pants", "label": "Pants", "glyph": &"pants", "zoom": 0.0, "slot": &"pants", "part": "jeans"},
	{"id": &"boots", "label": "Boots", "glyph": &"shoe", "zoom": 0.0, "slot": &"boots", "part": "boots"},
]
## FACE sliders: label, look key.
const SLIDERS: Array = [
	["Spacing", "eye_spacing"], ["Size", "eye_size"], ["Tilt", "eye_pitch"],
	["Opening", "eye_open"], ["Lid", "eye_lid"],
]
## Randomize leaves a slot bare / on its base part this often.
const RANDOM_BARE := {&"hats": 0.45, &"body": 0.3, &"pants": 0.3, &"boots": 0.4}

@onready var preview_host: SubViewportContainer = %PreviewHost
@onready var preview_view: SubViewport = %PreviewView
@onready var preview_pivot: Node3D = %PreviewPivot
@onready var camera: Camera3D = %PreviewCamera
@onready var random_button: Button = %RandomButton
@onready var confirm_button: Button = %ConfirmButton
@onready var _bottom: Control = %Buttons

var _look: Dictionary = {}
## [constant ClothingCatalog.STARTER] tab -> the picked piece (&"" = none / base part).
var _outfit: Dictionary = {}
var _preview: CharacterVisual
var _zoom := 0.0
var _zoom_goal := 0.0
var _dragging := false
var _spin := 0.0
## The open tab (&"" = every card tucked away).
var _tab: StringName = &""

var _rail: PanelContainer
var _gender: HBoxContainer
var _clip: Control
var _keys: Control
var _pad_marks: Array[Control] = []
## Tab id -> its rail tile / its options card.
var _tab_tiles: Dictionary = {}
var _drawers: Dictionary = {}
var _slides: Dictionary = {}
## STARTER tab -> Array of its tiles (meta "piece": item id, &"" = none / base).
var _piece_tiles: Dictionary = {}
## Body type -> its tile.
var _body_tiles: Dictionary = {}
## Look key -> Array of swatch buttons (their colour in metadata "color").
var _swatches: Dictionary = {}
var _pickers: Dictionary = {}
var _skin_slider: HSlider
var _skin_swatches: Array[Button] = []
var _sliders: Dictionary = {}
var _mouth_tiles: Array[StoreBuildPanel.TabTile] = []
## The worn string and model the preview was last dressed for.
var _dressed_key := ""
## Labels and buttons that shrink their font to fit (long languages).
var _fitted: Array[Control] = []


func _on_ready_configured() -> void:
	_build()
	confirm_button.pressed.connect(_on_confirm)
	random_button.pressed.connect(_on_randomize)
	preview_host.gui_input.connect(_on_preview_input)
	preview_host.resized.connect(func() -> void:
		if is_open:
			_place_camera())
	resized.connect(_layout)
	_ensure_preview()
	_keycap_hint()
	set_process(false)
	_set_preview_live(false)


func _on_before_open() -> void:
	preview_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_set_preview_live(true)
	_look = CharacterLook.defaults()
	_outfit.clear()
	var player := UIManager.local_player as Player
	if player != null and CharacterLook.is_custom_model(player.body_model) \
			and not player.appearance.is_empty():
		_look = CharacterLook.from_json(player.appearance)
		_look["body"] = CharacterLook.body_of_model(player.body_model)
	# Starter pieces already worn show as picked.
	for slot: StringName in ClothingShop.STARTER:
		_outfit[slot] = &""
		if player == null:
			continue
		for id: StringName in ClothingShop.STARTER[slot]:
			var item := ItemDB.get_item(id)
			if item != null and player.worn_id(int(item.armor_slot)) == String(id):
				_outfit[slot] = id
	preview_pivot.rotation.y = PI
	_zoom = 0.0
	_zoom_goal = 0.0
	_place_camera()
	_sync_controls()
	_refresh_preview()
	set_process(true)
	_sync_pad_marks(Pad.using_pad)
	if not Pad.device_changed.is_connected(_sync_pad_marks):
		Pad.device_changed.connect(_sync_pad_marks)
	# Every card tucked, then HEAD slides out as the window unfolds.
	_tab = &""
	for id: StringName in _drawers:
		_slide(id, false, true)
	set_tab(&"head", false)
	_layout.call_deferred()
	# Confirm can go out before the body exists; the host spawns us with this look.
	confirm_button.disabled = WorldRuntime.current == null and player == null
	if confirm_button.disabled \
			and not UIManager.local_player_changed.is_connected(_on_player_ready):
		UIManager.local_player_changed.connect(_on_player_ready, CONNECT_ONE_SHOT)


func _on_before_close() -> void:
	set_process(false)
	_dragging = false
	preview_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_set_preview_live(false)
	if Pad.device_changed.is_connected(_sync_pad_marks):
		Pad.device_changed.disconnect(_sync_pad_marks)


## The preview body (its rig, face and animation tree) only ticks while the
## window is open; closed, it would animate unseen every frame.
func _set_preview_live(on: bool) -> void:
	if _preview != null:
		_preview.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED


func _on_player_ready(player: Node) -> void:
	confirm_button.disabled = WorldRuntime.current == null and player == null


func _process(delta: float) -> void:
	if not _dragging:
		_spin = lerpf(_spin, 0.0, 1.0 - exp(-4.0 * delta))
		preview_pivot.rotation.y += _spin * delta
	if not is_equal_approx(_zoom, _zoom_goal):
		_zoom = move_toward(_zoom, _zoom_goal, delta * 3.0)
		_place_camera()


func _on_preview_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button != null:
		if button.button_index == MOUSE_BUTTON_LEFT:
			_dragging = button.pressed
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_set_zoom_goal(clampf(_zoom_goal + 0.25, 0.0, 1.0))
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_set_zoom_goal(clampf(_zoom_goal - 0.25, 0.0, 1.0))
		accept_event()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _dragging:
		preview_pivot.rotation.y += motion.relative.x * 0.012
		_spin = motion.velocity.x * 0.012
		accept_event()


## LB / RB (or the D-pad up / down) step the tabs.
func _unhandled_input(event: InputEvent) -> void:
	var pad := event as InputEventJoypadButton
	if not is_open or pad == null or not pad.pressed:
		return
	match pad.button_index:
		JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_DPAD_UP:
			step_tab(-1)
		JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_DPAD_DOWN:
			step_tab(1)
		_:
			return
	get_viewport().set_input_as_handled()


## The turn / zoom hint as keycaps, in the old label's corner.
func _keycap_hint() -> void:
	var label := get_node_or_null(^"%PreviewHint") as Label
	if label == null:
		return
	var line := InputHints.key_line("[LMB] Turn  [WHEEL] Zoom", UITheme.FONT_SM, UITheme.TEXT_DIM)
	line.name = "PreviewKeys"
	line.alignment = FlowContainer.ALIGNMENT_END
	line.anchor_left = label.anchor_left
	line.anchor_top = label.anchor_top
	line.anchor_right = label.anchor_right
	line.anchor_bottom = label.anchor_bottom
	line.offset_left = label.offset_left
	line.offset_top = label.offset_top
	line.offset_right = label.offset_right
	line.offset_bottom = label.offset_bottom
	line.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	line.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(line)
	move_child(line, label.get_index())
	label.visible = false
	_keys = line


func _set_zoom_goal(goal: float) -> void:
	_zoom_goal = goal


func _place_camera() -> void:
	var t := smoothstep(0.0, 1.0, _zoom)
	var lift := Vector3.UP * CAM_LIFT * sin(PI * t)
	camera.position = BODY_CAM_POS.lerp(FACE_CAM_POS, t) + lift
	var look := BODY_CAM_LOOK.lerp(FACE_CAM_LOOK, t) + lift
	camera.look_at(look)
	camera.h_offset = _stage_shift(camera.position.distance_to(look))


## The stage fills the screen behind the controls; the lens slides sideways
## (no turn) so the body stands in the middle of the space right of them.
func _stage_shift(distance: float) -> float:
	var view := preview_host.size
	if view.x < 2.0 or view.y < 2.0:
		return 0.0
	var free_left := clampf(stage_left() - preview_host.position.x, 0.0, view.x * 0.6)
	var aim := (free_left + view.x) * 0.5 / view.x
	var half_w := distance * tan(deg_to_rad(camera.fov) * 0.5) * view.x / view.y
	return -(aim - 0.5) * 2.0 * half_w


## Left edge of the stage: the right edge of an open options card.
func stage_left() -> float:
	return MARGIN + RAIL_W - TUCK + DRAWER_W + GAP


func _ensure_preview() -> void:
	var env_node := preview_view.get_node_or_null(^"WorldEnvironment") as WorldEnvironment
	if env_node != null:
		camera.environment = env_node.environment
	if _preview != null:
		return
	_preview = CHAR_SCENE.instantiate() as CharacterVisual
	_preview.name = "PreviewModel"
	preview_pivot.add_child(_preview)
	_preview.set_model_path(CharacterLook.MODEL_PATH)
	if _preview.face() != null:
		_preview.face().look_target = camera


func _refresh_preview() -> void:
	if _preview == null:
		return
	var model := CharacterLook.model_for(_look)
	if _preview.model_path() != model:
		_preview.set_model_path(model)
	_preview.set_look(_look)
	if _preview.face() != null:
		_preview.face().look_target = camera
	# Pieces only when they (or the body) change: a colour click doesn't rebuild them.
	var worn := worn_string()
	if worn + "|" + model != _dressed_key:
		_dressed_key = worn + "|" + model
		_preview.set_worn_pieces(ClothingShop.worn_pieces(worn))


# --------------------------------------------------------------------------
# Tabs
# --------------------------------------------------------------------------

## The open tab (&"" while every card is tucked away).
func current_tab() -> StringName:
	return _tab


## Opens [param id]'s card (the open one slides back first); the open tab
## again, or &"", tucks it away.
func set_tab(id: StringName, sound: bool = true) -> void:
	if id == _tab:
		id = &""
	var was := _tab
	_tab = id
	if was != &"":
		_slide(was, false)
	if id != &"":
		_slide(id, true)
		_set_zoom_goal(float(_tab_row(id).get("zoom", 0.0)))
	for key: StringName in _tab_tiles:
		(_tab_tiles[key] as StoreBuildPanel.TabTile).set_active(key == id)
	if sound:
		Sfx.play_ui(&"ui_click", -14.0)


## Opens the tab [param step] places along the rail (wraps).
## LB / RB on a controller ([PadNav]).
func pad_tab(dir: int) -> bool:
	step_tab(dir)
	return true


func step_tab(step: int) -> void:
	var ids: Array[StringName] = []
	for row: Dictionary in TABS:
		ids.append(StringName(row["id"]))
	var at := ids.find(_tab)
	var next := ids[posmod((at if at >= 0 else (-1 if step > 0 else 0)) + step, ids.size())]
	set_tab(next)
	var tile := _tab_tiles.get(next) as Control
	if tile != null:
		Juicy.press(tile)


## True while [param id]'s card is out (or sliding out).
func drawer_shown(id: StringName) -> bool:
	var card := _drawers.get(id) as Control
	return card != null and card.visible and id == _tab


func _tab_row(id: StringName) -> Dictionary:
	for row: Dictionary in TABS:
		if StringName(row["id"]) == id:
			return row
	return {}


## Slides [param id]'s card out from behind the rail, or back behind it.
func _slide(id: StringName, out: bool, instant: bool = false) -> void:
	var card := _drawers.get(id) as Control
	if card == null:
		return
	var tween := _slides.get(id) as Tween
	if tween != null and tween.is_valid():
		tween.kill()
	var x := 0.0 if out else -DRAWER_W - 16.0
	card.visible = true
	if instant or not Juicy.enabled():
		card.position.x = x
		card.modulate.a = 1.0 if out else 0.0
		card.visible = out
		return
	var delay := 0.08 if out else 0.0
	var time := SLIDE if out else SLIDE * 0.7
	tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC)
	tween.set_ease(Tween.EASE_OUT if out else Tween.EASE_IN)
	tween.tween_property(card, ^"position:x", x, time).set_delay(delay)
	tween.tween_property(card, ^"modulate:a", 1.0 if out else 0.0, time * 0.8).set_delay(delay)
	tween.chain().tween_callback(func() -> void: card.visible = id == _tab)
	_slides[id] = tween


# --------------------------------------------------------------------------
# Outfit
# --------------------------------------------------------------------------

## Puts [param id] on [param slot] (a [constant ClothingCatalog.STARTER] tab);
## &"" takes it off (no hat, or the base part).
func pick_piece(slot: StringName, id: StringName) -> void:
	if not ClothingShop.STARTER.has(slot):
		return
	if id != &"" and not (ClothingShop.STARTER[slot] as Array).has(id):
		return
	_outfit[slot] = id
	_sync_piece_tiles()
	_refresh_preview()


## The picked starter pieces as a worn string ("1:beanie,2:hoodie").
func worn_string() -> String:
	var parts := PackedStringArray()
	for id: StringName in outfit_ids():
		var item := ItemDB.get_item(id)
		if item != null:
			parts.append("%d:%s" % [int(item.armor_slot), id])
	return ",".join(parts)


## The picked starter pieces, rail order.
func outfit_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for row: Dictionary in TABS:
		var slot := StringName(row.get("slot", &""))
		var id := StringName(_outfit.get(slot, &""))
		if id != &"":
			out.append(id)
	return out


# --------------------------------------------------------------------------
# Layout
# --------------------------------------------------------------------------

func _build() -> void:
	var root := _panel
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Cards first (under the rail), clipped at the rail's edge.
	_clip = Control.new()
	_clip.name = "Cards"
	_clip.clip_contents = true
	_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_clip)
	for row: Dictionary in TABS:
		var id := StringName(row["id"])
		var card := _drawer(row)
		_clip.add_child(card)
		_drawers[id] = card
		card.visible = false

	_rail = PanelContainer.new()
	_rail.name = "Rail"
	_rail.mouse_filter = Control.MOUSE_FILTER_STOP
	var frame := UITheme.window_style(true)
	frame.bracket_color = UITheme.BRACKET
	frame.bracket_length = 12.0
	frame.bracket_offset = 3.0
	frame.set_content_margin_all(8)
	_rail.add_theme_stylebox_override("panel", frame)
	root.add_child(_rail)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	_rail.add_child(col)
	col.add_child(_pad_mark(JOY_BUTTON_LEFT_SHOULDER))
	for row: Dictionary in TABS:
		var id := StringName(row["id"])
		var tile := StoreBuildPanel.TabTile.new()
		tile.name = "Tab_%s" % id
		tile.glyph = StringName(row["glyph"])
		tile.tooltip_text = String(row["label"])
		tile.custom_minimum_size = Vector2(RAIL_W - 16.0, 52.0)
		Juicy.attach(tile)
		tile.pressed.connect(set_tab.bind(id))
		col.add_child(tile)
		_tab_tiles[id] = tile
	col.add_child(_pad_mark(JOY_BUTTON_RIGHT_SHOULDER))

	# Body type: two glyph tiles over the rail.
	_gender = HBoxContainer.new()
	_gender.name = "Bodies"
	_gender.add_theme_constant_override("separation", 6)
	root.add_child(_gender)
	for body: String in [CharacterLook.BODY_MALE, CharacterLook.BODY_FEMALE]:
		var tile := StoreBuildPanel.TabTile.new()
		tile.name = "Body_%s" % body
		tile.glyph = StringName(body)
		tile.tooltip_text = "Male" if body == CharacterLook.BODY_MALE else "Female"
		tile.custom_minimum_size = Vector2(RAIL_W, 48.0)
		tile.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		Juicy.attach(tile)
		tile.pressed.connect(set_body.bind(body))
		_gender.add_child(tile)
		_body_tiles[body] = tile

	# RANDOMIZE / CONFIRM under the column (the scene's buttons).
	root.move_child(_bottom, -1)
	UITheme.apply_tree(root)
	random_button.text = "Randomize".to_upper()
	confirm_button.text = "CONFIRM"
	for b: Button in [random_button, confirm_button]:
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size.y = 40.0
		b.add_theme_font_override("font", UITheme.font_title())
		b.add_theme_font_size_override("font_size", UITheme.FONT_MD)
		_fitted.append(b)
	StoreBuildPanel.style_tab(random_button, false)
	random_button.add_theme_color_override("font_color", UITheme.TEXT)
	UITheme.apply_primary_button(confirm_button)


## One tab's options card: its name in the title bar, then its sections.
func _drawer(row: Dictionary) -> PanelContainer:
	var id := StringName(row["id"])
	var card := PanelContainer.new()
	card.name = "Card_%s" % id
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.custom_minimum_size.x = DRAWER_W
	card.add_theme_stylebox_override("panel", StoreBuildPanel.card_frame())
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	card.add_child(col)
	var bar := CenterContainer.new()
	bar.custom_minimum_size = Vector2(0, StoreBuildPanel.TITLE_H)
	col.add_child(bar)
	var title := StoreBuildPanel.text_label(String(row["label"]), UITheme.FONT_TITLE, UITheme.TEXT, true)
	title.uppercase = true
	bar.add_child(title)
	var body := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, 14)
	col.add_child(body)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	body.add_child(box)
	match id:
		&"head":
			box.add_child(_piece_row(row))
			box.add_child(_section("HAIR"))
			box.add_child(_color_row("hair", CharacterLook.HAIR_SWATCHES))
		&"face":
			box.add_child(_section("SKIN"))
			box.add_child(_skin_row())
			box.add_child(_section("EYES"))
			box.add_child(_color_row("eyes", CharacterLook.EYE_SWATCHES))
			for slider: Array in SLIDERS:
				box.add_child(_slider_row(String(slider[0]), String(slider[1])))
			box.add_child(_section("MOUTH"))
			box.add_child(_mouth_grid())
		_:
			box.add_child(_piece_row(row))
			box.add_child(_color_row(String(row["part"]), CharacterLook.CLOTH_SWATCHES))
	return card


func _section(text: String) -> Label:
	var l := StoreBuildPanel.text_label(text, UITheme.FONT_SM, UITheme.TEXT_DIM, true)
	_fitted.append(l)
	return l


## LB / RB over and under the tabs, shown while a controller is in use.
func _pad_mark(button: int) -> Control:
	var parts: Array[Dictionary] = [InputHints.PadGlyph.part_of_code(button)]
	var glyph := InputHints.PadGlyph.new(parts, UITheme.FONT_SM)
	glyph.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	glyph.visible = false
	_pad_marks.append(glyph)
	return glyph


func _sync_pad_marks(pad: bool) -> void:
	for mark: Control in _pad_marks:
		mark.visible = pad
	_layout.call_deferred()


## Places the column (body pair, rail, cards, the two buttons) and the keys.
func _layout() -> void:
	if _rail == null:
		return
	var view := size
	_gender.size = _gender.get_combined_minimum_size()
	_gender.position = Vector2(MARGIN, MARGIN)
	var col_w := RAIL_W - TUCK + DRAWER_W
	_bottom.size = Vector2(col_w, _bottom.get_combined_minimum_size().y)
	_bottom.position = Vector2(MARGIN, view.y - MARGIN - _bottom.size.y)
	var top := _gender.position.y + _gender.size.y + GAP
	var bottom := _bottom.position.y - GAP
	_rail.size = Vector2(RAIL_W, _rail.get_combined_minimum_size().y)
	_rail.position = Vector2(MARGIN, top)
	_clip.position = Vector2(MARGIN + RAIL_W - TUCK, 0.0)
	_clip.size = Vector2(maxf(0.0, view.x - _clip.position.x), view.y)
	for id: StringName in _drawers:
		var card := _drawers[id] as Control
		card.size = Vector2(DRAWER_W, card.get_combined_minimum_size().y)
		card.position.y = maxf(MARGIN, minf(top, bottom - card.size.y))
	if _keys != null:
		_keys.offset_top = -MARGIN - 32.0
		_keys.offset_bottom = -MARGIN - 8.0
		_keys.offset_right = -MARGIN
	for c: Control in _fitted:
		UITheme.fit_text(c)
	if is_open:
		_place_camera()


# --------------------------------------------------------------------------
# Option rows
# --------------------------------------------------------------------------

## A slot's tiles: none (HEAD) or the base part in its colour, then the three
## starter pieces as their item icons (name in the tooltip).
func _piece_row(row: Dictionary) -> Control:
	var slot := StringName(row["slot"])
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 6)
	var tiles: Array = []
	var ids: Array = [&""]
	ids.append_array(ClothingShop.STARTER[slot])
	for id: StringName in ids:
		var tile := StoreBuildPanel.TabTile.new()
		tile.name = "Piece_%s" % (String(id) if id != &"" else "none")
		tile.custom_minimum_size = Vector2(PIECE_TILE, PIECE_TILE)
		tile.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		tile.set_meta(&"piece", id)
		if id == &"":
			tile.glyph = &"none" if not row.has("part") else StringName(row["glyph"])
		else:
			var item := ItemDB.get_item(id)
			tile.picture = Placeholder.icon_for(item) if item != null else null
			tile.picture_colours = true
			# Icons carry a wide empty margin: draw just the piece, bigger.
			var img := tile.picture.get_image() if tile.picture != null else null
			if img != null:
				tile.picture_region = Rect2(img.get_used_rect())
			tile.tooltip_text = ItemDB.display_name(id)
		Juicy.attach(tile)
		tile.pressed.connect(func() -> void:
			pick_piece(slot, id)
			Sfx.play_ui(&"ui_click", -12.0))
		line.add_child(tile)
		tiles.append(tile)
	_piece_tiles[slot] = tiles
	return line


## The picked tile per slot wears the brackets; a base part tile shows its colour.
func _sync_piece_tiles() -> void:
	for row: Dictionary in TABS:
		if not row.has("slot"):
			continue
		var slot := StringName(row["slot"])
		var picked := StringName(_outfit.get(slot, &""))
		for tile: StoreBuildPanel.TabTile in _piece_tiles.get(slot, []):
			var id := StringName(tile.get_meta(&"piece"))
			tile.set_active(id == picked)
			if id == &"" and row.has("part"):
				# Dark cloth still shows on the dark plate.
				var c := CharacterLook.color_of(_look, String(row["part"]))
				tile.glyph_color = c.lerp(Color.WHITE, clampf(0.32 - c.get_luminance(), 0.0, 0.32))
				tile.queue_redraw()


func _skin_row() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 5)
	flow.add_theme_constant_override("v_separation", 5)
	box.add_child(flow)
	var group := ButtonGroup.new()
	_skin_swatches.clear()
	for tone: float in CharacterLook.SKIN_PRESETS:
		var swatch := _make_swatch(CharacterLook.skin_preview_color(tone), group)
		swatch.set_meta(&"tone", tone)
		swatch.pressed.connect(func() -> void: _set_skin(tone, true))
		flow.add_child(swatch)
		_skin_swatches.append(swatch)
	_skin_slider = _slider()
	_skin_slider.min_value = -1.0
	_skin_slider.max_value = 1.0
	_skin_slider.value_changed.connect(func(v: float) -> void: _set_skin(v, false))
	box.add_child(_skin_slider)
	return box


func _color_row(key: String, swatches: Array[Color]) -> Control:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 5)
	flow.add_theme_constant_override("v_separation", 5)
	var group := ButtonGroup.new()
	var buttons: Array[Button] = []
	for color: Color in swatches:
		var swatch := _make_swatch(color, group)
		swatch.set_meta(&"color", color)
		swatch.pressed.connect(func() -> void: _set_color(key, color))
		flow.add_child(swatch)
		buttons.append(swatch)
	_swatches[key] = buttons
	var picker := ColorPickerButton.new()
	picker.custom_minimum_size = SWATCH_SIZE
	picker.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	picker.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	picker.focus_mode = Control.FOCUS_NONE
	picker.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	for state: String in ["normal", "hover", "pressed", "hover_pressed"]:
		picker.add_theme_stylebox_override(state, _square_box(UITheme.PANEL_LIGHT, UITheme.BORDER, 1))
	picker.edit_alpha = false
	picker.tooltip_text = "Any colour"
	picker.text = "+"
	picker.color_changed.connect(func(c: Color) -> void: _set_color(key, c, false))
	picker.picker_created.connect(func() -> void:
		var cp := picker.get_picker()
		cp.presets_visible = false
		cp.can_add_swatches = false
		cp.color_modes_visible = false
		cp.sampler_visible = false)
	flow.add_child(picker)
	_pickers[key] = picker
	return flow


## An eye slider: its name, then the bar (the face shows which way is which).
func _slider_row(label: String, key: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var l := StoreBuildPanel.text_label(label, UITheme.FONT_SM, UITheme.TEXT_DIM)
	l.custom_minimum_size = Vector2(92, 0)
	l.clip_text = true
	row.add_child(l)
	_fitted.append(l)
	var slider := _slider()
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(v: float) -> void:
		_look[key] = v
		_refresh_preview())
	row.add_child(slider)
	_sliders[key] = slider
	return row


func _slider() -> HSlider:
	var slider := HSlider.new()
	slider.focus_mode = Control.FOCUS_NONE
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size = Vector2(0, 18)
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.01
	return slider


## The mouth shapes as drawn glyphs, four a row (name in the tooltip).
func _mouth_grid() -> Control:
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	_mouth_tiles.clear()
	for i in CharacterLook.MOUTHS.size():
		var tile := StoreBuildPanel.TabTile.new()
		tile.name = "Mouth_%d" % i
		tile.glyph = StringName("mouth_%d" % i)
		tile.tooltip_text = CharacterLook.MOUTHS[i]
		tile.custom_minimum_size = Vector2(0, 44)
		var idx := i
		tile.pressed.connect(func() -> void:
			_look["mouth"] = idx
			_sync_mouths()
			_refresh_preview())
		Juicy.attach(tile)
		grid.add_child(tile)
		_mouth_tiles.append(tile)
	return grid


func _sync_mouths() -> void:
	var mouth := int(_look.get("mouth", 0))
	for i in _mouth_tiles.size():
		_mouth_tiles[i].set_active(i == mouth)


## Swaps the preview to [param body] ("male" / "female"), keeping the rest.
func set_body(body: String) -> void:
	if not CharacterLook.BODIES.has(body):
		return
	_look["body"] = body
	for key: String in _body_tiles:
		(_body_tiles[key] as StoreBuildPanel.TabTile).set_active(key == body)
	_refresh_preview()


func _make_swatch(color: Color, group: ButtonGroup) -> Button:
	var swatch := Button.new()
	swatch.toggle_mode = true
	swatch.button_group = group
	swatch.custom_minimum_size = SWATCH_SIZE
	swatch.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	swatch.focus_mode = Control.FOCUS_NONE
	swatch.add_theme_stylebox_override("normal", _square_box(color, UITheme.BORDER, 1))
	swatch.add_theme_stylebox_override("hover", _square_box(color, UITheme.BORDER_LIT, 2))
	swatch.add_theme_stylebox_override("pressed", _square_box(color, UITheme.ACCENT, 2))
	swatch.add_theme_stylebox_override("hover_pressed", _square_box(color, UITheme.ACCENT, 2))
	Juicy.attach(swatch)
	return swatch


## Theme boxes keep a couple of pixels of vertical padding, which stretches
## these into tall rectangles. A swatch should be a square.
func _square_box(fill: Color, border: Color, width: int) -> StyleBoxFlat:
	var box := UITheme.flat(fill, border, width, 0, UITheme.RADIUS)
	box.content_margin_left = 0
	box.content_margin_right = 0
	box.content_margin_top = 0
	box.content_margin_bottom = 0
	return box


# --------------------------------------------------------------------------
# Edits
# --------------------------------------------------------------------------

func _set_skin(tone: float, from_swatch: bool) -> void:
	_look["skin"] = clampf(tone, -1.0, 1.0)
	if from_swatch and _skin_slider != null:
		_skin_slider.set_value_no_signal(tone)
	elif not from_swatch:
		_press_nearest_skin(tone)
	_refresh_preview()


## A base part colour puts the base part back on (its starter piece comes off).
func _set_color(key: String, color: Color, from_swatch: bool = true) -> void:
	_look[key] = color.to_html(false)
	var picker := _pickers.get(key) as ColorPickerButton
	if from_swatch and picker != null:
		picker.color = color
	if not from_swatch:
		_press_matching_swatch(key, color)
	for row: Dictionary in TABS:
		if String(row.get("part", "")) == key:
			_outfit[StringName(row["slot"])] = &""
	_sync_piece_tiles()
	_refresh_preview()


func _press_matching_swatch(key: String, color: Color) -> void:
	var buttons: Array = _swatches.get(key, [])
	var hit := false
	for b: Button in buttons:
		var on := not hit and (b.get_meta(&"color") as Color).is_equal_approx(color)
		b.set_pressed_no_signal(on)
		hit = hit or on


func _press_nearest_skin(tone: float) -> void:
	for b: Button in _skin_swatches:
		b.set_pressed_no_signal(absf(float(b.get_meta(&"tone")) - tone) < 0.04)


## Controls follow [member _look] and [member _outfit] (open / randomize).
func _sync_controls() -> void:
	if _skin_slider != null:
		_skin_slider.set_value_no_signal(float(_look["skin"]))
	_press_nearest_skin(float(_look["skin"]))
	for key: String in _pickers:
		var c := CharacterLook.color_of(_look, key)
		(_pickers[key] as ColorPickerButton).color = c
		_press_matching_swatch(key, c)
	for key: String in _sliders:
		(_sliders[key] as HSlider).set_value_no_signal(float(_look[key]))
	_sync_mouths()
	for key: String in _body_tiles:
		(_body_tiles[key] as StoreBuildPanel.TabTile).set_active(key == String(_look.get("body", "")))
	_sync_piece_tiles()


## New colours, face and starter pieces; the body type stays.
func _on_randomize() -> void:
	var body := String(_look.get("body", CharacterLook.BODY_MALE))
	_look = CharacterLook.random()
	_look["body"] = body
	for slot: StringName in ClothingShop.STARTER:
		var ids: Array = ClothingShop.STARTER[slot]
		_outfit[slot] = &"" if randf() < float(RANDOM_BARE.get(slot, 0.3)) \
			else StringName(ids[randi() % ids.size()])
	_sync_controls()
	_refresh_preview()
	Juicy.punch(random_button, 1.06, 0.16)


func _on_confirm() -> void:
	var outfit := ",".join(PackedStringArray(outfit_ids()))
	if WorldRuntime.current != null:
		WorldRuntime.current.submit_character_look(_look, outfit)
	else:
		var player := UIManager.local_player as Player
		if player == null:
			UIManager.toast("Still waking up. Try again.", UIManager.ToastKind.WARN)
			return
		player.choose_look(_look, outfit)
	Sfx.play_ui(&"ui_click", -10.0)
	close()
