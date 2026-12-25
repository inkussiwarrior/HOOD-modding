extends Control

## Floating objectives list. Visible while the character sheet is closed and
## at least one tracked quest is active (the Quests tab's pin untracks one:
## [method QuestLog.set_tracked]). Not a JuicyWindow — it must not steal mouse
## capture. Text only; no background panel.
##
## A window can host its own copy ([member host_window], the Mission Planner):
## that copy shows the same rows over the window while it is open; the host
## places it. Neither copy takes a click: the HUD one stays pinned top left
## (it was a drag handle once, and a stray click or a drag that lost its
## release carried it across the screen).

@onready var panel: PanelContainer = $Panel
@onready var list: VBoxContainer = %QuestList

## Set before the copy enters the tree: the window it lives in.
var host_window: StringName = &""
## The host covers it with something better for now (the planner's QUESTS
## tile and page): hidden whatever the rows. Host copies only.
var host_hidden := false:
	set(v):
		if host_hidden != v:
			host_hidden = v
			if is_node_ready():
				refresh()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if host_window == &"":
		add_to_group(&"quest_tracker")
	QuestLog.quests_changed.connect(refresh)
	QuestLog.tracking_changed.connect(func(_id: StringName) -> void: refresh())
	if Gangs != null:
		Gangs.gangs_changed.connect(refresh)
	if Turf != null:
		Turf.turf_changed.connect(refresh)
	if Stores != null:
		# Shop set-up rows follow shelves and orders, not each sale.
		Stores.stores_changed.connect(func() -> void:
			if not Stores.change_is_stock:
				refresh())
	UIManager.window_stack_changed.connect(refresh)
	UIManager.gameplay_focus_changed.connect(func(_c: bool) -> void: refresh())
	call_deferred("_hook_sheet")
	refresh()
	UIThemeClassic.apply_tree(self)
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())


func _hook_sheet() -> void:
	var sheet := UIManager.find_window(&"inventory") as InventoryWindow
	if sheet == null:
		return
	sheet.open_state_changed.connect(func(_open: bool) -> void: refresh())


func refresh() -> void:
	var sheet := UIManager.find_window(&"inventory") as InventoryWindow
	var sheet_open := sheet != null and sheet.is_open
	var map := UIManager.find_window(&"map")
	var map_open := map != null and map.is_open
	var quests: Array[Dictionary] = []
	for quest: Dictionary in QuestLog.tracker_quests():
		if bool(quest.get("tracked", true)):
			quests.append(quest)
	if host_window != &"":
		# Drawn only while the host is (it is the parent); rows stay current.
		visible = not quests.is_empty() and not host_hidden
		if visible:
			_rebuild(quests)
		return
	var planner := UIManager.find_window(&"mission_planner")
	var planner_open := planner != null and planner.is_open
	# The clothing store's card sits where the tracker does.
	var dressing := UIManager.find_window(&"clothing_shop")
	var garage := UIManager.find_window(&"car_customize")
	planner_open = planner_open or (dressing != null and dressing.is_open) or (garage != null and garage.is_open)
	visible = UIManager.gameplay_active and not sheet_open and not map_open and not planner_open \
			and not quests.is_empty()
	if not visible:
		return
	_rebuild(quests)


func _rebuild(quests: Array[Dictionary]) -> void:
	for child: Node in list.get_children():
		child.queue_free()
	for quest: Dictionary in quests:
		var title := UIThemeClassic.make_label(String(quest["title"]), UIThemeClassic.FONT_MD, UIThemeClassic.ACCENT, true)
		title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
		title.add_theme_constant_override("outline_size", 4)
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		list.add_child(title)
		var objectives: Array = shown_rows(quest)
		# Story quests stay one line tall: the open step only. The Quests tab
		# keeps the whole list with the longer descriptions.
		var compact := bool(quest.get("story", false))
		for entry: Variant in objectives:
			var text := ""
			var done := false
			var key := ""
			var row := entry as Dictionary
			if row != null:
				text = String(row.get("text", ""))
				done = bool(row.get("done", false))
				key = String(row.get("key", ""))
			else:
				text = str(entry)
			if compact and done:
				continue
			var mark := "✓  %s" % text if done else "•  %s" % text
			var color := UIThemeClassic.TEXT_MUTED if done else UIThemeClassic.TEXT
			var line := UIThemeClassic.make_label(mark, UIThemeClassic.FONT_SM, color)
			line.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
			line.add_theme_constant_override("outline_size", 3)
			line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			if key.is_empty() or done:
				list.add_child(line)
				continue
			list.add_child(_keyed_row(line, key))


## The rows of [param quest] the tracker draws. A `stepwise` entry (a phone
## job, [method Jobs.tracker_entries]) shows its open step only, plus the step
## just finished while it is `fresh`; the Quests tab keeps the whole list.
static func shown_rows(quest: Dictionary) -> Array:
	var objectives: Array = quest.get("objectives", [])
	if not bool(quest.get("stepwise", false)):
		return objectives
	var out: Array = []
	for entry: Variant in objectives:
		var row := entry as Dictionary
		var done := row != null and bool(row.get("done", false))
		if done:
			if bool(row.get("fresh", false)):
				out.append(entry)
			continue
		out.append(entry)
		break
	return out


## An objective that names an input action: its text, then the player's key
## for it as a keycap chip ([method InputHints.make_keycap]), e.g.
## "Place the pot [B]".
func _keyed_row(line: Label, action: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "Keyed"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 8)
	# Objective lines are a few words; unwrapped, the chip sits right after them.
	line.autowrap_mode = TextServer.AUTOWRAP_OFF
	row.add_child(line)
	var cap := InputHints.make_keycap(action)
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(cap)
	return row
