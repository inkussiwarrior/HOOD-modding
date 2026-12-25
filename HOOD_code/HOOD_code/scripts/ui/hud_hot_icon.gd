class_name HudHotIcon
extends Panel

## Square HUD quick-slot framed by corner brackets. Idle cells wear dim grey
## brackets; the held cell scales up and its white brackets snap in from
## outside, like a lock-on.

const SLOT_SIZE := Vector2(38, 38)
const HELD_SCALE := 1.14
const ICON_PAD := 5.0
## How far out the held brackets start before they snap onto the cell.
const SNAP_FROM := 7.0
const SNAP_TO := 1.0
## Put-away badge ([method set_holstered]): a struck-through eye on a small
## plate just above the cell, and the holster key beside it on the held cell.
const BADGE_PLATE := Vector2(18, 14)
const BADGE_GAP := 3.0
const BADGE_KEY_SIZE := 10
const BADGE_ACTION := "holster_weapon" # NO_TRANSLATE
## How often a shown badge key re-reads the binding (rebinds in Settings).
const BADGE_KEY_POLL := 0.5

var _held: bool = false
var _icon: TextureRect
var _count: Label
var _key: Label
var _empty_style: UIFrameBox
var _filled_style: UIFrameBox
var _held_style: UIFrameBox
var _scale_tween: Tween
var _snap_tween: Tween
## Armor durability along the bottom ([method ItemData.wears] items only).
var _wear_bar: DurabilityBar
## Worn-armor cell ([method show_worn]): brackets in the wear colour.
var _worn_style: UIFrameBox
var _badge: HBoxContainer
var _badge_eye: Panel
var _badge_key: PanelContainer
## [method InputHints.key_label] the badge key was last drawn for.
var _badge_key_text := ""
var _badge_poll := 0.0
var _holstered := false
var _badge_lit := false


func setup() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = SLOT_SIZE
	size = SLOT_SIZE
	pivot_offset = SLOT_SIZE * 0.5
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_empty_style = UITheme.slot_box(Color(0, 0, 0, 0.42), Color(1, 1, 1, 0.05),
		Color(UITheme.BRACKET_DIM, 0.55), 7.0)
	_filled_style = UITheme.slot_box(Color(0, 0, 0, 0.62), Color(1, 1, 1, 0.08),
		UITheme.BRACKET_DIM, 8.0)
	_held_style = UITheme.slot_box(Color(UITheme.PANEL_HOVER, 0.88), Color(1, 1, 1, 0.12),
		UITheme.BRACKET, 11.0)
	_held_style.bracket_offset = SNAP_TO
	add_theme_stylebox_override("panel", _empty_style)
	resized.connect(func() -> void: pivot_offset = size * 0.5)
	_build()


func _build() -> void:
	_icon = TextureRect.new()
	_icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_icon.offset_left = ICON_PAD
	_icon.offset_top = ICON_PAD
	_icon.offset_right = -ICON_PAD
	_icon.offset_bottom = -ICON_PAD
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_icon)

	_key = Label.new()
	_key.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_key.offset_left = 4.0
	_key.offset_top = 1.0
	_key.offset_right = 18.0
	_key.offset_bottom = 14.0
	_key.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_key.add_theme_font_override("font", UITheme.font_body())
	_key.add_theme_font_size_override("font_size", 10)
	_key.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
	_key.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_key.add_theme_constant_override("outline_size", 3)
	add_child(_key)

	_count = Label.new()
	_count.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_count.offset_left = -36.0
	_count.offset_top = -16.0
	_count.offset_right = -4.0
	_count.offset_bottom = -1.0
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_count.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_count.add_theme_font_override("font", UITheme.font_title())
	_count.add_theme_font_size_override("font_size", 11)
	_count.add_theme_color_override("font_color", UITheme.TEXT)
	_count.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_count.add_theme_constant_override("outline_size", 4)
	add_child(_count)
	_wear_bar = DurabilityBar.make(self, 4.0)
	set_process(false)


func show_slot(inventory: Inventory, index: int, held: bool = false) -> void:
	_key.text = str(index + 1)
	if inventory == null or inventory.is_slot_empty(index):
		_icon.texture = null
		_count.text = ""
		_wear_bar.visible = false
	else:
		var id := inventory.slot_id(index)
		var amount := inventory.slot_count_at(index)
		var item := ItemDB.get_item(id)
		_icon.texture = Placeholder.icon_for(item)
		_wear_bar.show_for(item, Inventory.wear_of(inventory.get_slot(index)))
		if GameState.is_cash(id):
			_count.text = GameState.format_money(amount)
		elif item != null and item.is_gun() and item.ammo_item_id != &"":
			var player := UIManager.local_player as Player
			_count.text = player.ammo_hud_text(item) if player != null else str(inventory.count_of(item.ammo_item_id))
		elif amount > 1:
			_count.text = str(amount)
		else:
			_count.text = ""
	set_held(held)


## A worn armor piece in the low-durability stack ([HudArmorWear]): its icon,
## its wear bar, and corner brackets in the bar's colour. No hotkey or count.
func show_worn(id: StringName, wear: float) -> void:
	var item := ItemDB.get_item(id)
	_key.text = ""
	_count.text = ""
	_icon.texture = Placeholder.icon_for(item)
	_icon.self_modulate = Color.WHITE
	_wear_bar.show_for(item, wear)
	if _worn_style == null:
		_worn_style = UITheme.slot_box(Color(0, 0, 0, 0.62), Color(1, 1, 1, 0.08),
			UITheme.BRACKET, 10.0)
		_worn_style.bracket_offset = SNAP_TO
	_worn_style.bracket_color = DurabilityBar.color_for(wear)
	add_theme_stylebox_override("panel", _worn_style)
	queue_redraw()


## Worn cell arriving: pops in and its brackets close onto it from outside.
func snap_in() -> void:
	Juicy.pop_in(self)
	_snap_brackets(_worn_style)


## The slot's item is put away (X): the crossed-out eye shows above the
## cell; [param with_key] adds the holster key (the held cell, when X works).
func set_holstered(on: bool, with_key: bool = false) -> void:
	if not on and _badge == null:
		return
	if _badge == null:
		_build_badge()
	_badge_key.visible = on and with_key
	if _badge_key.visible:
		_sync_badge_key()
	set_process(_badge_key.visible)
	if _badge_lit != with_key:
		_badge_lit = with_key
		_badge_eye.queue_redraw()
	if on == _holstered:
		return
	_holstered = on
	if on:
		Juicy.pop_in(_badge)
	else:
		Juicy.pop_out(_badge)


func is_badge_shown() -> bool:
	return _holstered and _badge != null and _badge.visible


func is_badge_key_shown() -> bool:
	return is_badge_shown() and _badge_key.visible


## The badge keycap's text right now (its binding, or the pad button).
func badge_key_text() -> String:
	return _badge_key_text


func _build_badge() -> void:
	_badge = HBoxContainer.new()
	_badge.name = "HolsterBadge"
	_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge.add_theme_constant_override("separation", 2)
	_badge.alignment = BoxContainer.ALIGNMENT_CENTER
	# Sits centred on the cell's top edge and grows upward from it.
	_badge.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_badge.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_badge.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_badge.offset_top = -BADGE_GAP
	_badge.offset_bottom = -BADGE_GAP
	_badge.visible = false
	add_child(_badge)
	_badge_eye = Panel.new()
	_badge_eye.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge_eye.custom_minimum_size = BADGE_PLATE
	_badge_eye.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var plate := UITheme.slot_box(Color(0.03, 0.03, 0.03, 0.86), Color(1, 1, 1, 0.1),
		UITheme.BRACKET_DIM, 4.0)
	plate.bracket_width = 1.0
	_badge_eye.add_theme_stylebox_override("panel", plate)
	_badge_eye.draw.connect(_draw_badge_eye)
	_badge.add_child(_badge_eye)
	_badge_key = InputHints.make_keycap(BADGE_ACTION, BADGE_KEY_SIZE, true)
	_badge_key.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_badge.add_child(_badge_key)
	_badge_key_text = InputHints.key_label(BADGE_ACTION)


func _draw_badge_eye() -> void:
	var col := UITheme.TEXT if _badge_lit else UITheme.TEXT_DIM
	HubTile.paint_glyph(_badge_eye, &"eye_off", (_badge_eye.size * 0.5).floor(),
		floorf(minf(_badge_eye.size.x, _badge_eye.size.y * 1.4) * 0.4), col, Color(0.03, 0.03, 0.03, 1.0))


## A rebind (or a device switch) redraws the badge key.
func _sync_badge_key() -> void:
	var now := InputHints.key_label(BADGE_ACTION)
	if now != _badge_key_text:
		_badge_key_text = now
		InputHints.reskin_keycap(_badge_key)


func _process(delta: float) -> void:
	_badge_poll -= delta
	if _badge_poll > 0.0:
		return
	_badge_poll = BADGE_KEY_POLL
	if _badge_key != null and _badge_key.visible:
		_sync_badge_key()


func set_held(held: bool) -> void:
	var changed := _held != held
	_held = held
	_apply_style()
	if changed:
		_tween_scale(_rest_scale(), 0.16)
		if held:
			_snap_brackets()


func punch() -> void:
	pivot_offset = size * 0.5
	if _scale_tween != null and _scale_tween.is_valid():
		_scale_tween.kill()
	_scale_tween = create_tween()
	_scale_tween.tween_property(self, ^"scale", _rest_scale() * 1.12, 0.08)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_scale_tween.tween_property(self, ^"scale", _rest_scale(), 0.20)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	_snap_brackets()



func _rest_scale() -> Vector2:
	return Vector2.ONE * (HELD_SCALE if _held else 1.0)


func _tween_scale(target: Vector2, duration: float) -> void:
	pivot_offset = size * 0.5
	if _scale_tween != null and _scale_tween.is_valid():
		_scale_tween.kill()
	_scale_tween = create_tween()
	_scale_tween.tween_property(self, ^"scale", target, duration)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


## Held brackets (or [param style]'s) start wide and close onto the cell.
func _snap_brackets(style: UIFrameBox = null) -> void:
	if _snap_tween != null and _snap_tween.is_valid():
		_snap_tween.kill()
	var box := style if style != null else _held_style
	if box == null:
		return
	var set_offset := func(value: float) -> void:
		box.bracket_offset = value
		queue_redraw()
	set_offset.call(SNAP_FROM)
	_snap_tween = create_tween()
	_snap_tween.tween_method(set_offset, SNAP_FROM, SNAP_TO, 0.22)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _apply_style() -> void:
	if _held:
		add_theme_stylebox_override("panel", _held_style)
	elif _icon != null and _icon.texture != null:
		add_theme_stylebox_override("panel", _filled_style)
	else:
		add_theme_stylebox_override("panel", _empty_style)
	if _key != null:
		_key.add_theme_color_override("font_color", UITheme.TEXT if _held else UITheme.TEXT_MUTED)
