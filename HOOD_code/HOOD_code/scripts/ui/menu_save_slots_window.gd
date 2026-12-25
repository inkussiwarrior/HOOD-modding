class_name MenuSaveSlotsWindow
extends HubWindow

## Host-only household picker, full screen in the Mission Planner's look
## ([HubWindow]). Opened from SOLO / HOST before a session starts. Joiners
## never see this — the host file already has their tenant.
##
## One big tile per slot ([HubTile]): a saved household shows its name, cash,
## bank, last save and difficulty, with a DELETE corner button; an empty slot
## is + NEW SAVE and asks for a save name and the difficulty ([Difficulty],
## [member GameState.new_game_difficulty]). BACK returns to PLAY.

signal slot_chosen

const PAGE := &"slots"

## Line under the title, set by PLAY ("HOST ON STEAM · 4 players ...").
var subtitle := ""

var _row: HBoxContainer
var _overlay: Control
var _overlay_title: Label
var _overlay_body: Label
var _overlay_ok: Button
var _name_edit: LineEdit
var _name_status: Label
## NEW SAVE only: DIFFICULTY caption, EASY / MEDIUM / HARD, the level's line.
var _difficulty_box: VBoxContainer
var _difficulty_buttons: Dictionary = {} ## &"easy" / &"medium" / &"hard" -> Button
var _difficulty_hint: Label
var _pending_create := 0
var _pending_delete := 0


func _init() -> void:
	direct_page = PAGE
	desk_alpha = 0.94


func _extra_pages() -> Array[Dictionary]:
	return [{"id": PAGE, "label": "SAVE SLOTS", "hint": "Pick a save slot."}]


func _is_immersive(_id: StringName) -> bool:
	return true


func _on_ready_configured() -> void:
	super._on_ready_configured()
	_build_overlay()
	Net.session_started.connect(_on_session_started)


func _build_app_body(id: StringName) -> Control:
	if id != PAGE:
		return null
	var page := _edge_margin(TOP_BAR_H + EDGE)
	_row = HBoxContainer.new()
	_row.name = "SlotRow"
	_row.add_theme_constant_override("separation", 28)
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(_row)
	return page


func _refresh_top_bar() -> void:
	super._refresh_top_bar()
	if _top_hint != null and not subtitle.is_empty():
		_top_hint.text = subtitle


func _on_before_open() -> void:
	_hide_overlay()
	_rebuild()
	super._on_before_open()
	var i := 0
	for card: Node in _row.get_children():
		(card as Control).modulate.a = 0.0
		var t := create_tween()
		t.tween_interval(0.06 * i)
		t.tween_callback(Juicy.unfold_in.bind(card))
		i += 1


func close() -> void:
	if _overlay != null and _overlay.visible:
		_hide_overlay()
		return
	super.close()


func _on_session_started() -> void:
	if is_open:
		close_immediate()


func _rebuild() -> void:
	for child: Node in _row.get_children():
		_row.remove_child(child)
		child.free()
	for info: Dictionary in SaveGame.list_slots():
		_row.add_child(_slot_tile(info))


func _slot_tile(info: Dictionary) -> Control:
	var index := int(info.get("index", 0))
	var occupied := bool(info.get("occupied", false))
	var card := HubTile.new()
	card.name = "Slot_%d" % index
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	card.hint_lines = 3
	if occupied:
		card.glyph = &"house"
		card.picture = _picture("play_solo")
		card.caption = String(info.get("name", "Save")).to_upper()
		card.hint = "Cash %s  ·  Bank %s\nLast saved %s\n%s difficulty" % [
			GameState.format_money(int(info.get("cash", 0))),
			GameState.format_money(int(info.get("bank", 0))),
			SaveGame.format_saved_at(int(info.get("saved_at", 0))),
			Difficulty.name_of(int(info.get("difficulty", Difficulty.DEFAULT)))]
		card.pressed.connect(_on_pick.bind(index, info.get("missing_mods", PackedStringArray())))
		var wipe := _button("DELETE", UITheme.FONT_SM)
		wipe.name = "Delete"
		wipe.add_theme_color_override("font_color", UITheme.ERROR)
		wipe.add_theme_color_override("font_hover_color", UITheme.ERROR)
		wipe.custom_minimum_size = Vector2(96, 32)
		wipe.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
		wipe.offset_left = -96.0 - 18.0
		wipe.offset_right = -18.0
		wipe.offset_top = 18.0
		wipe.offset_bottom = 50.0
		wipe.tooltip_text = "Delete this save."
		wipe.pressed.connect(_prompt_delete.bind(index, String(info.get("name", ""))))
		card.add_child(wipe)
	else:
		card.glyph = &"plus"
		card.caption = "NEW SAVE"
		card.hint = "Slot %d is empty. Start a new save here." % index
		card.pressed.connect(_prompt_create.bind(index))
	return card


## [param missing_mods]: gameplay mods the save was made with that are not
## running now; the player is asked before it loads without them.
func _on_pick(index: int, missing_mods: PackedStringArray = PackedStringArray()) -> void:
	if not missing_mods.is_empty():
		ask("MODS MISSING", "This save was made with mods that are not running now. Their items will be gone.\n\n%s"
			% ", ".join(missing_mods), "CONTINUE", _on_pick.bind(index))
		return
	if not SaveGame.select_slot(index):
		UIManager.toast("Could not open that save.", UIManager.ToastKind.ERROR)
		return
	Sfx.play_ui(&"ui_click", -10.0)
	_finish_choice()


func _finish_choice() -> void:
	slot_chosen.emit()
	_hide_overlay()
	super.close()


# --------------------------------------------------------------------------
# Name / delete prompt
# --------------------------------------------------------------------------

func _build_overlay() -> void:
	var dim := ColorRect.new()
	dim.name = "Prompt"
	dim.color = Color(0, 0, 0, 0.62)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.visible = false
	dim.set_meta(PadNav.MODAL_META, true)
	dim.set_meta(PadNav.SKIP_META, true)
	dim.gui_input.connect(func(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_hide_overlay())
	_desk.add_child(dim)
	_overlay = dim
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.add_child(center)
	var card := PanelContainer.new()
	card.name = "Card"
	card.custom_minimum_size = Vector2(500, 0)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	var frame := UITheme.window_style(true)
	frame.set_content_margin_all(22)
	frame.bracket_color = UITheme.BRACKET
	frame.bracket_length = 14.0
	frame.bracket_offset = 3.0
	card.add_theme_stylebox_override("panel", frame)
	center.add_child(card)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	card.add_child(box)
	_overlay_title = _label("", UITheme.FONT_LG, UITheme.TEXT, true)
	box.add_child(_overlay_title)
	_overlay_body = _label("", UITheme.FONT_MD, UITheme.TEXT_DIM, false, true)
	_overlay_body.custom_minimum_size = Vector2(456, 0)
	box.add_child(_overlay_body)
	_name_edit = _line_edit("Save name")
	_name_edit.name = "SlotNameEdit"
	_name_edit.max_length = 24
	_name_edit.custom_minimum_size = Vector2(0, 46)
	_name_edit.text_submitted.connect(func(_t: String) -> void: _on_overlay_ok())
	box.add_child(_name_edit)
	_name_status = _label("", UITheme.FONT_SM, UITheme.ERROR)
	box.add_child(_name_status)
	_build_difficulty(box)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 8)
	box.add_child(buttons)
	var cancel := _button("CANCEL", UITheme.FONT_SM)
	cancel.custom_minimum_size = Vector2(130, 42)
	cancel.pressed.connect(_hide_overlay)
	buttons.add_child(cancel)
	_overlay_ok = _button("CREATE", UITheme.FONT_SM, true)
	_overlay_ok.name = "OverlayOk"
	_overlay_ok.custom_minimum_size = Vector2(130, 42)
	_overlay_ok.pressed.connect(_on_overlay_ok)
	buttons.add_child(_overlay_ok)
	UITheme.apply_tree(dim)


func _build_difficulty(parent: Control) -> void:
	_difficulty_box = VBoxContainer.new()
	_difficulty_box.name = "Difficulty"
	_difficulty_box.add_theme_constant_override("separation", 6)
	parent.add_child(_difficulty_box)
	_difficulty_box.add_child(_label("DIFFICULTY", UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
	var tabs: Array = []
	for level in Difficulty.ROWS.size():
		tabs.append([Difficulty.id_of(level), Difficulty.label_of(level)])
	var row := _tab_row(tabs, _pick_difficulty, _difficulty_buttons, "Difficulty_")
	# Not an LB / RB tab row: a pad press there would change the level.
	row.remove_meta(PadNav.TABS_META)
	for b: Button in _difficulty_buttons.values():
		b.custom_minimum_size = Vector2(0, 40)
		b.translation_context = Difficulty.CONTEXT
	_difficulty_box.add_child(row)
	_difficulty_hint = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
	_difficulty_hint.name = "DifficultyHint"
	_difficulty_hint.custom_minimum_size = Vector2(456, 0)
	_difficulty_box.add_child(_difficulty_hint)


func _pick_difficulty(id: StringName) -> void:
	GameState.new_game_difficulty = Difficulty.from_id(id, GameState.new_game_difficulty)
	Sfx.play_ui(&"ui_click", -12.0)
	_refresh_difficulty()


func _refresh_difficulty() -> void:
	if _difficulty_hint == null:
		return
	var level := GameState.new_game_difficulty
	_light_tabs(_difficulty_buttons, StringName(Difficulty.id_of(level)))
	_difficulty_hint.text = Difficulty.hint_of(level)


func _show_overlay() -> void:
	_overlay.visible = true
	var card := _overlay.find_child("Card", true, false) as Control
	if card != null:
		Juicy.unfold_in(card)
	Sfx.play_ui(&"ui_open", -14.0)


func _hide_overlay() -> void:
	_pending_create = 0
	_pending_delete = 0
	if _overlay == null:
		return
	_overlay.visible = false
	_name_status.text = ""
	_name_edit.release_focus()


func _prompt_create(index: int) -> void:
	_pending_create = index
	_pending_delete = 0
	_overlay_title.text = "NEW SAVE"
	_overlay_body.text = "Name your save slot:"
	_name_edit.visible = true
	_name_edit.text = ""
	_name_status.text = ""
	_difficulty_box.visible = true
	_refresh_difficulty()
	_overlay_ok.text = "CREATE"
	_show_overlay()
	_name_edit.grab_focus()


func _prompt_delete(index: int, named: String) -> void:
	_pending_delete = index
	_pending_create = 0
	_overlay_title.text = "DELETE SAVE"
	_overlay_body.text = "Delete %s? This cannot be undone." % (named if named != "" else "this save")
	_name_edit.visible = false
	_name_status.text = ""
	_difficulty_box.visible = false
	_overlay_ok.text = "DELETE"
	_show_overlay()


func _on_overlay_ok() -> void:
	if _pending_delete > 0:
		SaveGame.delete_slot(_pending_delete)
		Sfx.play_ui(&"ui_click", -10.0)
		_hide_overlay()
		_rebuild()
		UIManager.toast("Save deleted.", UIManager.ToastKind.WARN, 2.0)
		return
	var named := _name_edit.text.strip_edges()
	if named == "":
		_name_status.text = "Give your save slot a name."
		Juicy.shake(_overlay.find_child("Card", true, false) as Control, 10.0, 0.3)
		Sfx.play_ui(&"ui_error", -8.0)
		return
	if not SaveGame.select_slot(_pending_create, named):
		_name_status.text = "Could not create that slot."
		return
	Sfx.play_ui(&"ui_click", -10.0)
	_finish_choice()


func _input(event: InputEvent) -> void:
	if not is_open or _overlay == null or not _overlay.visible:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.physical_keycode == KEY_ESCAPE:
		_hide_overlay()
		get_viewport().set_input_as_handled()
