extends JuicyWindow

## Load empty jars and dried buds, then PACK: the station fills a jar every
## few seconds on its own and the window gets out of the way. Finished jars
## sit on the table (taken with E there); the Packed cell only counts them.

const SLOT_SCENE := "res://scenes/ui/inventory_slot.tscn"

@onready var close_button: Button = %CloseButton
@onready var title_label: Label = %Title
@onready var hint_label: Label = %HintLabel
@onready var bag_grid: GridContainer = %BagGrid
@onready var jar_slot: Panel = %JarSlot
@onready var dry_slot: Panel = %DrySlot
@onready var packed_slot: Panel = %PackedSlot
@onready var all_button: Button = %AllButton
@onready var pack_button: Button = %PackButton
@onready var filled_label: Label = %FilledLabel

var _station: CanabisPackagingStation
var _bag_slots: Array[InventorySlot] = []
var _slot_scene: PackedScene


func _on_ready_configured() -> void:
	_slot_scene = load(SLOT_SCENE)
	close_button.pressed.connect(close)
	all_button.pressed.connect(_on_all_pressed)
	pack_button.pressed.connect(_on_pack_pressed)
	if jar_slot.has_signal("item_dropped"):
		jar_slot.item_dropped.connect(_on_jar_dropped)
		jar_slot.emptied.connect(_on_jar_emptied)
	if dry_slot.has_signal("item_dropped"):
		dry_slot.item_dropped.connect(_on_dry_dropped)
		dry_slot.emptied.connect(_on_dry_emptied)
	if packed_slot.has_method("set_stack"):
		packed_slot.set("accept_drops", false)


func bind_station(node: Node) -> void:
	var n := node
	while n != null and not (n is CanabisPackagingStation):
		n = n.get_parent()
	_station = n as CanabisPackagingStation
	_connect_station()


func _connect_station() -> void:
	if _station == null:
		return
	if not _station.jars_changed.is_connected(_refresh):
		_station.jars_changed.connect(_refresh)
	if not _station.session_started.is_connected(_on_started):
		_station.session_started.connect(_on_started)
	if not _station.pack_rejected.is_connected(_on_rejected):
		_station.pack_rejected.connect(_on_rejected)


func _on_before_open() -> void:
	_bind_inventory()
	_connect_station()
	_rebuild_bag()
	_refresh()


func _on_before_close() -> void:
	if _station != null and is_instance_valid(_station):
		_station.end_local_session()


func _bind_inventory() -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	if not player.inventory.changed.is_connected(_refresh):
		player.inventory.changed.connect(_refresh)


func _rebuild_bag() -> void:
	var player := UIManager.local_player as Player
	if player == null or _slot_scene == null:
		return
	var inv := player.inventory
	while _bag_slots.size() < inv.slot_count:
		var slot := _slot_scene.instantiate() as InventorySlot
		slot.interactive = true
		slot.show_hotkey = false
		bag_grid.add_child(slot)
		_bag_slots.append(slot)
	while _bag_slots.size() > inv.slot_count:
		var last: InventorySlot = _bag_slots.pop_back()
		last.queue_free()
	for i in _bag_slots.size():
		_bag_slots[i].bind(inv, i)
		if not _bag_slots[i].clicked.is_connected(_on_bag_clicked):
			_bag_slots[i].clicked.connect(_on_bag_clicked)


func _refresh() -> void:
	if not is_open:
		return
	for slot: InventorySlot in _bag_slots:
		slot.refresh()
	var jars := 0
	var dry := 0
	var packed := 0
	var working := false
	if _station != null and is_instance_valid(_station):
		jars = _station.empty_jars
		dry = _station.loaded_dry
		packed = _station.filled_count()
		working = _station.working
	if jar_slot.has_method("set_stack"):
		jar_slot.call("set_stack", CanabisIds.JAR_EMPTY, jars)
	if dry_slot.has_method("set_stack"):
		dry_slot.call("set_stack", CanabisIds.DRY, dry)
	if packed_slot.has_method("set_stack"):
		packed_slot.call("set_stack", CanabisIds.JAR_FULL, packed)
	filled_label.text = "%d / %d on the table" % [packed, CanabisIds.JAR_LIMIT]
	pack_button.text = "PACKING" if working else "PACK"
	pack_button.disabled = working
	if title_label != null and _station != null:
		title_label.text = _station.station_label.to_upper()


func _on_bag_clicked(index: int, button: int) -> void:
	if button != MOUSE_BUTTON_LEFT or _station == null:
		return
	var player := UIManager.local_player as Player
	if player == null:
		return
	var id := player.inventory.slot_id(index)
	var count := player.inventory.slot_count_at(index)
	if id == CanabisIds.JAR_EMPTY:
		_station.request_deposit_jars(count)
	elif id == CanabisIds.DRY:
		_station.request_deposit_dry(count)


func _on_jar_dropped(_id: StringName, count: int) -> void:
	if _station != null:
		_station.request_deposit_jars(count)


func _on_dry_dropped(_id: StringName, count: int) -> void:
	if _station != null:
		_station.request_deposit_dry(count)


func _on_jar_emptied() -> void:
	if _station != null:
		_station.request_withdraw_jars(_station.empty_jars)


func _on_dry_emptied() -> void:
	if _station != null:
		_station.request_withdraw_dry(_station.loaded_dry)


func _on_all_pressed() -> void:
	if _station != null:
		_station.request_fill_all()


func _on_pack_pressed() -> void:
	if _station != null:
		_station.request_start()


## Packing started: get out of the way so the table can be watched.
func _on_started() -> void:
	if is_open:
		close()


func _on_rejected(reason: String) -> void:
	UIManager.toast(reason, UIManager.ToastKind.WARN, 1.6)
