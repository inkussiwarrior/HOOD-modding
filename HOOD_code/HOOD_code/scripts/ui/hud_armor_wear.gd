class_name HudArmorWear
extends VBoxContainer

## Bottom-right stack of the local player's worn armor that is wearing out:
## every equipped piece under [constant LOW_SHARE] durability shows as a
## [HudHotIcon] (its icon, wear bar and corner brackets in the bar's colour).
## A piece that turns low pops in above the ones already shown; taking it off
## or breaking it drops its cell at once. Only worn pieces ever show.
## The [InputHints] chips step left while it shows, and it hides whenever they
## are suppressed (a window, the death card). Rebuilt on the player's armor
## signals only; no per-frame work while empty.

const LOW_SHARE := 0.4
const MARGIN := Vector2(24.0, 24.0)
const GAP := 8
## Space between the stack and the hint chips to its left.
const HINT_GAP := 10.0

var _player: Player
## Worn slot -> its cell, and the item id the cell shows.
var _cells: Dictionary = {}
var _cell_ids: Dictionary = {}
var _hints: InputHints
var _hints_inset := -1.0


func _ready() -> void:
	name = "ArmorWear"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_left = -MARGIN.x - HudHotIcon.SLOT_SIZE.x
	offset_right = -MARGIN.x
	offset_top = -MARGIN.y
	offset_bottom = -MARGIN.y
	alignment = BoxContainer.ALIGNMENT_END
	add_theme_constant_override("separation", GAP)
	visible = false
	set_process(false)
	if not UIManager.local_player_changed.is_connected(_bind):
		UIManager.local_player_changed.connect(_bind)
	if UIManager.local_player != null:
		_bind(UIManager.local_player)


func _bind(player: Node) -> void:
	if _player != null and is_instance_valid(_player):
		if _player.armor_changed.is_connected(refresh):
			_player.armor_changed.disconnect(refresh)
		if _player.armor_wear_changed.is_connected(refresh):
			_player.armor_wear_changed.disconnect(refresh)
	_player = player as Player
	if _player != null:
		_player.armor_changed.connect(refresh)
		_player.armor_wear_changed.connect(refresh)
	refresh()


## Worn slots shown, top first (the newest low piece on top).
func shown_slots() -> Array[int]:
	var out: Array[int] = []
	for child: Node in get_children():
		if child.is_queued_for_deletion():
			continue
		for slot: Variant in _cells:
			if _cells[slot] == child:
				out.append(int(slot))
	return out


func refresh() -> void:
	var low: Dictionary = {}
	if _player != null and not is_instance_valid(_player):
		_player = null
	if _player != null:
		for slot: int in ItemData.WORN_SLOTS:
			var id := _player.worn_id(slot)
			var item := ItemDB.get_item(StringName(id)) if id != "" else null
			if item == null or not item.wears():
				continue
			var wear := _player.worn_wear(slot)
			if wear < LOW_SHARE:
				low[slot] = wear
	for slot: Variant in _cells.keys():
		if not low.has(slot) or _cell_ids[slot] != _player.worn_id(int(slot)):
			# A different piece in the slot that is low too comes back in below.
			var gone := _cells[slot] as HudHotIcon
			_cells.erase(slot)
			_cell_ids.erase(slot)
			remove_child(gone)
			gone.queue_free()
	for slot: int in ItemData.WORN_SLOTS:
		if not low.has(slot):
			continue
		var id := _player.worn_id(slot)
		var cell := _cells.get(slot) as HudHotIcon
		if cell != null:
			cell.show_worn(StringName(id), float(low[slot]))
			continue
		cell = HudHotIcon.new()
		cell.name = "Worn%d" % slot
		cell.setup()
		add_child(cell)
		move_child(cell, 0)
		_cells[slot] = cell
		_cell_ids[slot] = id
		cell.show_worn(StringName(id), float(low[slot]))
		cell.snap_in()
	# Grow-begin keeps the tallest size after cells go: collapse to re-pin.
	offset_top = -MARGIN.y
	offset_bottom = -MARGIN.y
	set_process(not _cells.is_empty())
	_sync()


func _process(_delta: float) -> void:
	_sync()


func _sync() -> void:
	if _hints == null or not is_instance_valid(_hints):
		_hints = _find_hints()
	var hidden := _hints != null and _hints.suppressed
	visible = not _cells.is_empty() and not hidden
	var inset := (HudHotIcon.SLOT_SIZE.x + HINT_GAP) if visible else 0.0
	if _hints != null and not is_equal_approx(inset, _hints_inset):
		_hints_inset = inset
		_hints.offset_right = -InputHints.MARGIN.x - inset
		_hints.offset_left = _hints.offset_right - InputHints.WIDTH


func _find_hints() -> InputHints:
	if get_parent() == null:
		return null
	for child: Node in get_parent().get_children():
		if child is InputHints:
			return child as InputHints
	return null
