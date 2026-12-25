class_name GiveItemsWindow
extends JuicyWindow

## The stick-up's hand-over ([RobberNpc]): the player's own bag as inventory
## cells ([InventorySlot]); click cells to pick up to the robber's limit
## (a third click drops the oldest pick), HAND OVER sends the slot indexes to
## the host. BACK, Esc or the window going away any other way backs out
## (an empty hand-over), which puts the talk back on its options.
##
## Made on first use next to the sell window (no boot scene change).

const SCENE := "res://scenes/ui/give_items_window.tscn"
const SLOT_SCENE := "res://scenes/ui/inventory_slot.tscn"
const WINDOW_ID := &"give_items"

@onready var title_label: Label = %Title
@onready var picked_label: Label = %PickedLabel
@onready var hint_label: Label = %HintLabel
@onready var bag_grid: GridContainer = %BagGrid
@onready var back_button: Button = %BackButton
@onready var give_button: Button = %GiveButton

var _robber: Node
var _picked: Array[int] = []
var _cells: Array[InventorySlot] = []
var _slot_scene: PackedScene
## The answer went to the host (a hand-over or a back-out): closing sends nothing.
var _answered := false


## This machine's picker, made under the UI root the first time.
static func ensure() -> GiveItemsWindow:
	var w := UIManager.find_window(WINDOW_ID) as GiveItemsWindow
	if w != null:
		return w
	var anchor := UIManager.find_window(&"sell")
	if anchor == null or anchor.get_parent() == null:
		return null
	var packed := load(SCENE) as PackedScene
	if packed == null:
		return null
	w = packed.instantiate() as GiveItemsWindow
	anchor.get_parent().add_child(w)
	return w


## Opens the picker for [param robber] (a node with `request_give(slots)` and
## `give_limit()`).
static func open_for(robber: Node) -> void:
	var w := ensure()
	if w == null or robber == null:
		return
	w.bind(robber)
	UIManager.open(WINDOW_ID)


## The host ended the talk: shut without answering.
static func close_for(robber: Node) -> void:
	var w := UIManager.find_window(WINDOW_ID) as GiveItemsWindow
	if w == null or not w.is_open or (robber != null and w._robber != robber):
		return
	w._answered = true
	w.close()


func bind(robber: Node) -> void:
	_robber = robber
	_picked.clear()
	_answered = false


func limit() -> int:
	if _robber != null and is_instance_valid(_robber) and _robber.has_method(&"give_limit"):
		return int(_robber.call(&"give_limit"))
	return 2


## Slot indexes picked so far, oldest first (tests).
func picked() -> Array[int]:
	return _picked.duplicate()


func _on_ready_configured() -> void:
	_slot_scene = load(SLOT_SCENE)
	back_button.pressed.connect(_on_back)
	give_button.pressed.connect(_on_give)


func _on_before_open() -> void:
	var player := UIManager.local_player as Player
	if player != null and not player.inventory.changed.is_connected(_refresh):
		player.inventory.changed.connect(_refresh)
	_build_cells()
	_refresh()
	# Still eye to eye with him while picking (the talk's zoom stays).
	if _robber is Node3D and is_instance_valid(_robber):
		ViewFocus.focus(_robber as Node3D)


func _on_before_close() -> void:
	UIManager.hide_item_tip()
	if not _answered:
		_answered = true
		_send([])
	call_deferred(&"_release_view")


## The talk sheet coming back keeps the zoom; otherwise the view lets go.
func _release_view() -> void:
	if is_open:
		return
	var talk := UIManager.find_window(&"dialogue")
	if talk != null and talk.is_open:
		return
	if _robber is Node3D and is_instance_valid(_robber):
		ViewFocus.release(_robber as Node3D)


func _build_cells() -> void:
	var player := UIManager.local_player as Player
	if player == null or _slot_scene == null:
		return
	var inv := player.inventory
	while _cells.size() < inv.slot_count:
		var cell := _slot_scene.instantiate() as InventorySlot
		cell.interactive = true
		cell.show_hotkey = false
		# Drops land nowhere: the picker never rearranges the bag.
		cell.transfer_handler = func(_a: Inventory, _ai: int, _b: Inventory, _bi: int) -> void: pass
		bag_grid.add_child(cell)
		cell.clicked.connect(_on_cell_clicked)
		_cells.append(cell)
	while _cells.size() > inv.slot_count:
		var last: InventorySlot = _cells.pop_back()
		last.queue_free()
	for i in _cells.size():
		_cells[i].bind(inv, i)


## Toggle a pick. Drag and drop stay off here: a press only picks.
func _on_cell_clicked(index: int, button: int) -> void:
	if button != MOUSE_BUTTON_LEFT:
		return
	var player := UIManager.local_player as Player
	if player == null or player.inventory.is_slot_empty(index):
		return
	if _picked.has(index):
		_picked.erase(index)
	else:
		_picked.append(index)
		while _picked.size() > limit():
			_picked.pop_front()
	Sfx.play_ui(&"ui_menu_click", -14.0)
	_refresh()


func _refresh() -> void:
	if not is_open:
		return
	var player := UIManager.local_player as Player
	if player == null:
		return
	# A stack that left the bag meanwhile is no longer a pick.
	for index: int in _picked.duplicate():
		if player.inventory.is_slot_empty(index):
			_picked.erase(index)
	var any := false
	for i in _cells.size():
		_cells[i].refresh()
		_cells[i].set_selected(_picked.has(i))
		any = any or not player.inventory.is_slot_empty(i)
	var cap := limit()
	picked_label.text = "%d / %d" % [_picked.size(), cap]
	hint_label.text = ("Pick up to %d things for him." % cap) if any \
		else "Your pockets are empty. Tell him."
	give_button.disabled = _picked.is_empty()


func _on_give() -> void:
	if _picked.is_empty():
		return
	_answered = true
	_send(_picked.duplicate())
	close()


func _on_back() -> void:
	close()


func _send(slots: Array) -> void:
	if _robber != null and is_instance_valid(_robber) and _robber.has_method(&"request_give"):
		_robber.call(&"request_give", slots)
