class_name ZakariaBuildView
extends VBoxContainer

## Zakaria's build list: every printer he can build ([ZakariaCatalog] recipes),
## what each takes with have / need read from your bag, what it prints, how
## long the bench runs, and BUILD (lit only once the bag covers it). BUILD asks
## the bench ([ZakariaRack]); the server takes the materials and queues the
## job. Lives in his window ([code]zakaria_rack[/code]) and on the old
## vendor's BUILD tab.

const SLOT_SCENE := "res://scenes/ui/inventory_slot.tscn"
const Catalog := preload("res://scripts/props/zakaria_catalog.gd")
const NEED_DIM := Color(0.42, 0.42, 0.42, 1.0)

var _rack: ZakariaRack
var _slot_scene: PackedScene
var _recipe_list: VBoxContainer
var _hint_label: Label
var _build_buttons: Dictionary = {}
var _take_buttons: Dictionary = {}
var _progress_bars: Dictionary = {}
var _eta_labels: Dictionary = {}
var _need_slots: Dictionary = {}
var _recipes_built := false
var _bag: Inventory


func _ready() -> void:
	name = "ZakariaBuild"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 8)
	_slot_scene = load(SLOT_SCENE)
	_recipe_list = VBoxContainer.new()
	_recipe_list.name = "Printers"
	_recipe_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_recipe_list.add_theme_constant_override("separation", 8)
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.add_child(_recipe_list)
	add_child(scroll)
	_hint_label = UITheme.make_label("Done printers go on the table.", UITheme.FONT_SM, UITheme.TEXT_MUTED)
	_hint_label.name = "TableHint"
	add_child(_hint_label)
	UITheme.apply_tree(self)


func set_active(on: bool) -> void:
	set_process(on)
	if not on:
		_watch_bag(null)
		return
	visible = true
	if _rack == null or not is_instance_valid(_rack):
		bind_rack(Catalog.find_rack(get_tree()))
	var player := UIManager.local_player as Player
	_watch_bag(player.inventory if player != null else null)
	refresh()


func bind_rack(node: Node) -> void:
	var next := node as ZakariaRack
	if next == _rack and _rack != null:
		return
	_disconnect_rack()
	_rack = next
	_connect_rack()


func _process(delta: float) -> void:
	if not visible:
		return
	# Build jobs run for minutes: ten refreshes a second move the bars and
	# ETAs as smoothly as every frame did, without the per-frame rebuild.
	_jobs_left -= delta
	if _jobs_left <= 0.0:
		_jobs_left = 0.1
		_refresh_jobs()


var _jobs_left := 0.0


func refresh() -> void:
	if not is_node_ready():
		return
	if _rack == null or not is_instance_valid(_rack):
		bind_rack(Catalog.find_rack(get_tree()))
	_ensure_recipes()
	_refresh_recipe_state()
	_refresh_jobs()
	if _hint_label != null:
		_hint_label.visible = get_tree().get_first_node_in_group(PrinterTable.GROUP) != null


## The BUILD button for [param recipe_id] (smoke and captures read it).
func build_button(recipe_id: StringName) -> Button:
	return _build_buttons.get(recipe_id) as Button


## Recipe ids listed, top to bottom.
func listed_recipes() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: Variant in _build_buttons.keys():
		out.append(StringName(id))
	return out


func _ensure_recipes() -> void:
	if _recipes_built or _recipe_list == null:
		return
	if Catalog.recipes().is_empty():
		return
	_recipes_built = true
	for recipe: RecipeData in Catalog.recipes():
		if recipe != null:
			_recipe_list.add_child(_make_recipe_row(recipe))


func _make_recipe_row(recipe: RecipeData) -> Control:
	var card := PanelContainer.new()
	card.name = "Printer_%s" % String(recipe.id)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", UITheme.inset(8))
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 6)
	card.add_child(wrap)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	wrap.add_child(row)

	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(52, 52)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture = Placeholder.icon_for(ItemDB.get_item(recipe.output_id))
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 2)
	var name_l := UITheme.make_label(recipe.display_name, UITheme.FONT_MD, UITheme.TEXT, true)
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_child(name_l)
	var facts := "%s a day    %s" % [
		GameState.format_money(MoneyPrinterCatalog.daily_cap(recipe.output_id)),
		Catalog.format_eta(Catalog.job_days())]
	info.add_child(UITheme.make_label(facts, UITheme.FONT_SM, UITheme.TEXT_DIM))
	row.add_child(info)

	var parts := HBoxContainer.new()
	parts.add_theme_constant_override("separation", 6)
	var inputs := recipe.get_all_inputs()
	var slots: Array[InventorySlot] = []
	for id: Variant in inputs:
		var slot := _make_need_slot(StringName(id), int(inputs[id]))
		parts.add_child(slot)
		slots.append(slot)
	_need_slots[recipe.id] = slots
	row.add_child(parts)

	var actions := VBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 4)
	var build := Button.new()
	build.name = "Build"
	build.custom_minimum_size = Vector2(92, 36)
	build.text = "BUILD"
	build.focus_mode = Control.FOCUS_NONE
	Juicy.attach(build)
	UITheme.apply_primary_button(build)
	build.pressed.connect(_on_build.bind(recipe.id))
	actions.add_child(build)
	_build_buttons[recipe.id] = build
	var take := Button.new()
	take.custom_minimum_size = Vector2(92, 36)
	take.text = "TAKE"
	take.focus_mode = Control.FOCUS_NONE
	take.visible = false
	Juicy.attach(take)
	UITheme.apply_item_button(take)
	take.pressed.connect(_on_take.bind(recipe.output_id))
	actions.add_child(take)
	_take_buttons[recipe.output_id] = take
	row.add_child(actions)

	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.step = 0.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 8)
	bar.visible = false
	wrap.add_child(bar)
	_progress_bars[recipe.output_id] = bar

	var eta := UITheme.make_label("", UITheme.FONT_SM, UITheme.ACCENT)
	eta.name = "Eta"
	eta.visible = false
	wrap.add_child(eta)
	_eta_labels[recipe.output_id] = eta
	UITheme.apply_tree(card)
	return card


func _make_need_slot(id: StringName, need: int) -> InventorySlot:
	var slot := _slot_scene.instantiate() as InventorySlot
	slot.name = "Need_%s" % String(id)
	slot.custom_minimum_size = Vector2(52, 52)
	slot.interactive = true
	slot.show_hotkey = false
	slot.set_meta(&"need_id", id)
	slot.set_meta(&"need_count", need)
	_paint_need_slot(slot, id, need, 0)
	return slot


func _paint_need_slot(slot: InventorySlot, id: StringName, need: int, have: int) -> void:
	var enough := have >= need
	slot.show_item(id)
	if slot.count_label != null:
		slot.count_label.text = "%d/%d" % [mini(maxi(have, 0), need), need]
		slot.count_label.visible = true
		slot.count_label.add_theme_color_override("font_color",
			UITheme.TEXT if enough else UITheme.ERROR)
	if slot.icon != null:
		slot.icon.modulate = Color.WHITE if enough else NEED_DIM


func _refresh_recipe_state() -> void:
	for recipe: RecipeData in Catalog.recipes():
		var btn: Button = _build_buttons.get(recipe.id)
		if btn != null:
			btn.disabled = not Catalog.can_pay(_bag, recipe)
		var ready := 0
		if _rack != null and is_instance_valid(_rack):
			ready = _rack.stock_of(recipe.output_id)
		var take: Button = _take_buttons.get(recipe.output_id)
		if take != null:
			# The HQ table carries finished printers off; only a bench
			# without one keeps them for TAKE.
			take.visible = ready > 0
			take.text = "TAKE" if ready <= 1 else "TAKE  x%d" % ready
		for slot: Variant in _need_slots.get(recipe.id, []):
			var cell := slot as InventorySlot
			if cell == null:
				continue
			var id := StringName(cell.get_meta(&"need_id", &""))
			_paint_need_slot(cell, id, int(cell.get_meta(&"need_count", 0)), Catalog.have(_bag, id))


func _refresh_jobs() -> void:
	var jobs: Array = []
	if _rack != null and is_instance_valid(_rack):
		jobs = _rack.jobs()
	var current: Dictionary = {} if jobs.is_empty() else jobs[0]
	var current_id := StringName(str(current.get("id", "")))
	var queued: Dictionary = {}
	for row: Variant in jobs:
		var queued_id := StringName(str((row as Dictionary).get("id", "")))
		queued[queued_id] = int(queued.get(queued_id, 0)) + 1
	for output_id: Variant in _progress_bars.keys():
		var id := StringName(output_id)
		var bar: ProgressBar = _progress_bars.get(id)
		var eta: Label = _eta_labels.get(id)
		var count := int(queued.get(id, 0))
		bar.visible = count > 0
		eta.visible = count > 0
		if count <= 0:
			bar.value = 0.0
			continue
		if id == current_id:
			bar.value = Catalog.job_progress(
				float(current.get("done_at", 0.0)), float(current.get("started_at", -1.0)))
			eta.text = "Building    %s" % Catalog.format_eta(
				float(current.get("done_at", 0.0)) - GameState.clock())
			if count > 1:
				eta.text += "    +%d queued" % (count - 1)
			eta.add_theme_color_override("font_color", UITheme.ACCENT)
		else:
			bar.value = 0.0
			eta.text = "Queued    %d" % count
			eta.add_theme_color_override("font_color", UITheme.TEXT_DIM)


func _on_build(recipe_id: StringName) -> void:
	if _rack == null or not is_instance_valid(_rack):
		return
	_rack.request_build(recipe_id)
	Sfx.play_ui(&"ui_click", -14.0)


func _on_take(item_id: StringName) -> void:
	if _rack == null or not is_instance_valid(_rack):
		return
	_rack.request_take(item_id)
	Sfx.play_ui(&"ui_click", -14.0)


func _watch_bag(bag: Inventory) -> void:
	if bag == _bag:
		return
	if is_instance_valid(_bag) and _bag.changed.is_connected(_on_changed):
		_bag.changed.disconnect(_on_changed)
	_bag = bag
	if _bag != null:
		_bag.changed.connect(_on_changed)


func _connect_rack() -> void:
	if _rack == null:
		return
	if not _rack.stock_changed.is_connected(_on_changed):
		_rack.stock_changed.connect(_on_changed)
	if not _rack.jobs_changed.is_connected(_on_changed):
		_rack.jobs_changed.connect(_on_changed)


func _disconnect_rack() -> void:
	if _rack == null or not is_instance_valid(_rack):
		_rack = null
		return
	if _rack.stock_changed.is_connected(_on_changed):
		_rack.stock_changed.disconnect(_on_changed)
	if _rack.jobs_changed.is_connected(_on_changed):
		_rack.jobs_changed.disconnect(_on_changed)
	_rack = null


func _on_changed() -> void:
	if visible:
		refresh()
