extends JuicyWindow

## Developer tools (F3). Everything here routes through the Dev autoload, which
## executes on the server and refuses requests when cheats are off.

const _DEBUG_VEHICLES: Array[Array] = [
	["Hatchback", "res://scenes/vehicles/hatchback.tscn"],
	["Sedan", "res://scenes/vehicles/sedan.tscn"],
	["Sedan 2", "res://scenes/vehicles/sedan2.tscn"],
	["Basic Car", "res://scenes/vehicles/basic_car.tscn"],
	["USPS Van", "res://scenes/vehicles/usps_van.tscn"],
	["Base Van", "res://scenes/vehicles/base_van.tscn"],
	["Police Sedan", "res://scenes/vehicles/police_sedan.tscn"],
]

@onready var perf_label: Label = %PerfLabel
@onready var close_button: Button = %CloseButton

@onready var money_amount: SpinBox = %MoneyAmount
@onready var money_button: Button = %MoneyButton
@onready var bank_amount: SpinBox = %BankAmount
@onready var bank_button: Button = %BankButton
@onready var item_picker: OptionButton = %ItemPicker
@onready var item_filter: LineEdit = %ItemFilter
@onready var item_amount: SpinBox = %ItemAmount
@onready var item_button: Button = %ItemButton
@onready var npc_picker: OptionButton = %NpcPicker
@onready var npc_amount: SpinBox = %NpcAmount
@onready var npc_button: Button = %NpcButton
@onready var vehicle_picker: OptionButton = %VehiclePicker
@onready var vehicle_button: Button = %VehicleButton
@onready var clear_npc_button: Button = %ClearNpcButton
@onready var clear_pickup_button: Button = %ClearPickupButton
@onready var clear_traffic_button: Button = %ClearTrafficButton
@onready var director_button: Button = %DirectorButton

@onready var speed_slider: HSlider = %SpeedSlider
@onready var speed_value: Label = %SpeedValue
@onready var time_slider: HSlider = %TimeSlider
@onready var time_value: Label = %TimeValue
@onready var noclip_button: Button = %NoclipButton
@onready var teleport_button: Button = %TeleportButton
@onready var day_button: Button = %DayButton
@onready var tier_amount: SpinBox = %TierAmount
@onready var tier_button: Button = %TierButton
@onready var recapture_map_button: Button = %RecaptureMapButton
@onready var reload_button: Button = %ReloadButton
@onready var wipe_save_button: Button = %WipeSaveButton
@onready var fill_button: Button = %FillButton
@onready var heal_button: Button = %HealButton
@onready var gang_picker: OptionButton = %GangPicker
@onready var respect_amount: SpinBox = %RespectAmount
@onready var respect_button: Button = %RespectButton
@onready var quest_picker: OptionButton = %QuestPicker
@onready var quest_button: Button = %QuestButton
@onready var scroll: ScrollContainer = %Scroll

var _time_dragging := false
var _suppress_time := false
var _immortal_button: Button
var _ammo_button: Button
## Opens every ranked Mission Planner job (host / solo; [method Dev.unlock_missions]).
var _missions_button: Button


func _on_ready_configured() -> void:
	close_button.pressed.connect(close)

	money_amount.min_value = 1
	money_amount.max_value = 100000
	money_amount.value = 500
	bank_amount.min_value = 1
	bank_amount.max_value = 1000000
	bank_amount.value = 15000
	item_amount.min_value = 1
	item_amount.max_value = 999
	item_amount.value = 10
	npc_amount.min_value = 1
	npc_amount.max_value = 10
	npc_amount.value = 1
	tier_amount.min_value = 0
	tier_amount.max_value = GameState.PERKS.size() - 1
	respect_amount.min_value = GangCatalog.RESPECT_MIN
	respect_amount.max_value = GangCatalog.RESPECT_MAX
	respect_amount.value = 100
	speed_slider.min_value = 0.25
	speed_slider.max_value = 6.0
	speed_slider.step = 0.25
	speed_slider.value = 1.0
	time_slider.min_value = 0
	time_slider.max_value = 1439
	time_slider.step = 1
	time_slider.allow_greater = false
	time_slider.allow_lesser = false

	money_button.pressed.connect(func() -> void: Dev.give_money(int(money_amount.value)))
	bank_button.pressed.connect(func() -> void: Dev.give_bank(int(bank_amount.value)))
	item_button.pressed.connect(_on_give_item)
	item_filter.text_changed.connect(func(_t: String) -> void: _populate_item_picker())
	npc_button.pressed.connect(_on_spawn_npc)
	vehicle_button.pressed.connect(_on_spawn_vehicle)
	clear_npc_button.pressed.connect(Dev.clear_npcs)
	clear_pickup_button.pressed.connect(Dev.clear_pickups)
	clear_traffic_button.pressed.connect(Dev.clear_traffic)
	director_button.pressed.connect(Dev.toggle_director)
	noclip_button.pressed.connect(Dev.toggle_noclip)
	teleport_button.pressed.connect(Dev.teleport_to_spawn)
	day_button.pressed.connect(Dev.advance_day)
	tier_button.pressed.connect(func() -> void: Dev.set_tier(int(tier_amount.value)))
	respect_button.pressed.connect(_on_give_respect)
	quest_button.pressed.connect(_on_start_quest)
	recapture_map_button.visible = false
	reload_button.pressed.connect(_on_reload)
	wipe_save_button.pressed.connect(Dev.wipe_save)
	fill_button.pressed.connect(Dev.fill_needs)
	heal_button.pressed.connect(Dev.heal)
	speed_slider.value_changed.connect(func(v: float) -> void:
		Dev.set_speed_multiplier(v)
		speed_value.text = "x%.2f" % v)
	time_slider.value_changed.connect(_on_time_slider)
	time_slider.drag_started.connect(func() -> void: _time_dragging = true)
	time_slider.drag_ended.connect(func(_changed: bool) -> void: _time_dragging = false)

	_build_cheat_row()

	_populate_pickers()
	ItemDB.database_loaded.connect(_populate_pickers)
	set_process(false)


## Immortal / unlimited ammo, under the noclip row.
func _build_cheat_row() -> void:
	var move_row := noclip_button.get_parent()
	var row := HBoxContainer.new()
	row.name = "CheatRow"
	move_row.get_parent().add_child(row)
	move_row.get_parent().move_child(row, move_row.get_index() + 1)
	_immortal_button = _cheat_button(row, Dev.toggle_immortal)
	_ammo_button = _cheat_button(row, Dev.toggle_unlimited_ammo)
	Dev.cheat_flags_changed.connect(_sync_cheat_buttons)
	_sync_cheat_buttons()
	var preview_row := HBoxContainer.new()
	preview_row.name = "UiPreviewRow"
	move_row.get_parent().add_child(preview_row)
	move_row.get_parent().move_child(preview_row, row.get_index() + 1)
	_cheat_button(preview_row, _preview_unlock_cards).text = "Preview UNLOCKED cards"
	_missions_button = _cheat_button(preview_row, Dev.unlock_missions)
	_missions_button.name = "UnlockMissionsButton"
	Unlocks.unlocks_changed.connect(_sync_missions_button)
	_sync_missions_button()
	# World events ([WorldEventCatalog]): start one on yourself now.
	_cheat_button(preview_row, Dev.trigger_world_event.bind(WorldEventCatalog.ROBBER)).text = "Trigger robber"
	_cheat_button(preview_row, Dev.trigger_world_event.bind(WorldEventCatalog.COP_STOP)).text = "Trigger cop stop"
	var event_row := HBoxContainer.new()
	event_row.name = "WorldEventRow"
	move_row.get_parent().add_child(event_row)
	move_row.get_parent().move_child(event_row, preview_row.get_index() + 1)
	_cheat_button(event_row, Dev.trigger_world_event.bind(WorldEventCatalog.BORROWER)).text = "Trigger borrower"
	_cheat_button(event_row, Dev.trigger_world_event.bind(WorldEventCatalog.POLICE_VISIT)).text = "Trigger police visit"
	_cheat_button(event_row, Dev.trigger_world_event.bind(WorldEventCatalog.GANG_FIGHT)).text = "Trigger gang fight"
	# Weather: one button per kind the [Weather] autoload knows (the host sets it).
	var weather_row := HBoxContainer.new()
	weather_row.name = "WeatherRow"
	move_row.get_parent().add_child(weather_row)
	move_row.get_parent().move_child(weather_row, event_row.get_index() + 1)
	for state: int in Weather.NAMES.size():
		_cheat_button(weather_row, Dev.set_weather.bind(state)).text = "Weather: %s" % Weather.NAMES[state].capitalize()


## Local only: queues every [UnlockCatalog] row as a HUD card (nothing unlocks).
func _preview_unlock_cards() -> void:
	var hud := UIManager.hud_node()
	if hud == null or not hud.has_method(&"queue_unlock"):
		return
	for id: StringName in UnlockCatalog.ids():
		hud.call(&"queue_unlock", UnlockCatalog.row(id))


## "Unlock All Missions" for the host or a solo game; greyed once every ranked
## job is open, and on a client (the host owns the household's unlocks).
func _sync_missions_button() -> void:
	if _missions_button == null:
		return
	var host := NetUtil.is_server(self)
	var done := Unlocks.all_missions_unlocked()
	_missions_button.text = "All Missions Unlocked" if done else "Unlock All Missions"
	_missions_button.disabled = done or not host
	_missions_button.tooltip_text = "" if host else "Host only."


func _cheat_button(row: HBoxContainer, action: Callable) -> Button:
	var button := Button.new()
	button.set_script(load("res://scripts/ui/juicy_button.gd"))
	button.custom_minimum_size = Vector2(0, 36)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(action)
	row.add_child(button)
	UITheme.apply_tree(button)
	return button


func _sync_cheat_buttons() -> void:
	var p := UIManager.local_player as Player
	var immortal := p != null and p.dev_immortal
	var ammo := p != null and p.dev_unlimited_ammo
	if _immortal_button != null:
		_immortal_button.text = "Immortal: %s" % ("ON" if immortal else "off")
	if _ammo_button != null:
		_ammo_button.text = "Unlimited ammo: %s" % ("ON" if ammo else "off")


func _populate_pickers() -> void:
	_populate_item_picker()

	npc_picker.clear()
	for id: Variant in DialogueBank.archetype_ids():
		npc_picker.add_item(str(DialogueBank.archetype(StringName(id))["display_name"]))
		npc_picker.set_item_metadata(npc_picker.item_count - 1, id)

	vehicle_picker.clear()
	for row: Array in _DEBUG_VEHICLES:
		vehicle_picker.add_item(str(row[0]))
		vehicle_picker.set_item_metadata(vehicle_picker.item_count - 1, str(row[1]))

	gang_picker.clear()
	for id: StringName in GangCatalog.gang_ids():
		if not GangCatalog.tracks_respect(id):
			continue
		gang_picker.add_item(GangCatalog.display_name(id))
		gang_picker.set_item_metadata(gang_picker.item_count - 1, id)

	quest_picker.clear()
	for quest: Dictionary in QuestCatalog.all_quests():
		var title := String(quest.get("title", ""))
		if title.is_empty():
			title = String(quest.get("id", &""))
		quest_picker.add_item(title)
		quest_picker.set_item_metadata(quest_picker.item_count - 1, quest.get("id", &""))


func _populate_item_picker() -> void:
	var query := item_filter.text.strip_edges().to_lower() if item_filter != null else ""
	var previous: StringName = &""
	if item_picker.item_count > 0 and item_picker.selected >= 0:
		previous = item_picker.get_item_metadata(item_picker.selected)
	item_picker.clear()
	for item: ItemData in ItemDB.unlocked_items(99):
		if not query.is_empty():
			var hay := "%s %s" % [item.display_name, String(item.id)]
			if not hay.to_lower().contains(query):
				continue
		item_picker.add_icon_item(Placeholder.icon_for(item), item.display_name)
		item_picker.set_item_metadata(item_picker.item_count - 1, item.id)
		if item.id == previous:
			item_picker.selected = item_picker.item_count - 1
	if item_picker.item_count > 0 and item_picker.selected < 0:
		item_picker.selected = 0


func _on_before_open() -> void:
	tier_amount.value = GameState.tier
	speed_value.text = "x%.2f" % speed_slider.value
	_sync_cheat_buttons()
	_sync_missions_button()
	_sync_time_slider()
	set_process(true)


func _on_before_close() -> void:
	set_process(false)


func _process(_delta: float) -> void:
	perf_label.text = Dev.performance_report()
	if not _time_dragging:
		_sync_time_slider()


func _on_give_item() -> void:
	if item_picker.item_count == 0:
		return
	var id: StringName = item_picker.get_item_metadata(item_picker.selected)
	Dev.give_item(id, int(item_amount.value))


func _on_spawn_npc() -> void:
	if npc_picker.item_count == 0:
		return
	var kind: StringName = StringName(npc_picker.get_item_metadata(npc_picker.selected))
	Dev.spawn_npcs(kind, int(npc_amount.value))


func _on_give_respect() -> void:
	if gang_picker.item_count == 0:
		return
	var gang := StringName(gang_picker.get_item_metadata(gang_picker.selected))
	Dev.give_respect(gang, int(respect_amount.value))


func _on_start_quest() -> void:
	if quest_picker.item_count == 0:
		return
	Dev.start_quest(StringName(quest_picker.get_item_metadata(quest_picker.selected)))


func _on_spawn_vehicle() -> void:
	if vehicle_picker.item_count == 0:
		return
	Dev.spawn_vehicle(str(vehicle_picker.get_item_metadata(vehicle_picker.selected)))


func _on_reload() -> void:
	Dev.reload_content()
	_populate_pickers()


func _on_time_slider(value: float) -> void:
	var minutes := clampi(int(value), 0, 1439)
	time_value.text = _ampm_label(minutes)
	if _suppress_time:
		return
	Dev.set_time_of_day(float(minutes) / 1440.0)


func _sync_time_slider() -> void:
	if time_slider == null:
		return
	var minutes := clampi(int(GameState.time_of_day * 1440.0), 0, 1439)
	_suppress_time = true
	time_slider.value = minutes
	_suppress_time = false
	time_value.text = _ampm_label(minutes)


func _ampm_label(minutes: int) -> String:
	var hour24 := minutes / 60
	var mins := minutes % 60
	var suffix := "AM" if hour24 < 12 else "PM"
	var hour12 := hour24 % 12
	if hour12 == 0:
		hour12 = 12
	return "%d:%02d %s" % [hour12, mins, suffix]
