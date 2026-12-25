@tool
extends EditorPlugin

## City Builder: an editor dock for building a map from the game-ready scenes.
## Toolbar (snap, grid, rotation step, street level) over one tab per tool;
## the active tab gets the 3D viewport input and draws the overlay.
## Contract and file layout: .claude/team/CITY_BUILDER.md.

const CORE := "res://addons/city_builder/core/"
## Tabs in the owner's order. "@path" is a module tool script (skipped when its
## file is missing); anything else is a palette tab title from the catalog.
const TAB_ORDER := [
	"@res://addons/city_builder/roads/roads_tool.gd",
	"Walls", "Buildings", "Uptown Buildings", "Bridges & River", "Interior", "Fences", "Street Props", "Light Poles",
	"Corner Scenes", "Stores", "Heists",
	"@res://addons/city_builder/sewers/sewers_tool.gd",
	"Cars", "VFX",
	"@res://addons/city_builder/sockets/sockets_tool.gd",
]
const GRID_SIZES := [0.25, 0.5, 1.0, 2.0, 4.0]
const ROTATE_STEPS := [5.0, 15.0, 45.0, 90.0]
const META_SECTION := "city_builder"
const PROBE := "res://tools/city_builder_probe.gd"
const HINT := "LMB place / drag a run. RMB tap remove. E / Q rotate (Shift fine). Ctrl+Wheel scale, Alt+Wheel height. M move. G snap. PgUp/PgDn level. Esc cancel."
## The dock's minimum width stays under this (probe check), unscaled px.
const MAX_MIN_WIDTH := 300
const TAB_ICONS := {
	"Roads": "Path3D", "Walls": "CSGBox3D", "Buildings": "MeshInstance3D", "Interior": "Room",
	"Fences": "GridMap", "Street Props": "RigidBody3D", "Light Poles": "OmniLight3D",
	"Corner Scenes": "Node3D", "Stores": "AssetLib", "Heists": "KeyValue", "Sewers": "Tunnel",
	"Cars": "VehicleBody3D", "VFX": "GPUParticles3D", "Quest Sockets": "Marker3D",
	"Bridges & River": "StaticBody3D",
	"Uptown Buildings": "MeshInstance3D",
}

var ctx: CBContext
var dock: EditorDock
var tabs: TabContainer
var tools: Array[CBTool] = []
var active: CBTool

var _snap: CheckButton
var _grid: OptionButton
var _rotate: OptionButton
var _level: OptionButton
var _level_height: SpinBox
var _level_count := -1
var _new_map: Button
var _category: OptionButton
var _last_mouse := Vector2.ZERO


func _enter_tree() -> void:
	ctx = CBContext.new()
	ctx.plugin = self
	ctx.undo = get_undo_redo()
	ctx.snap_enabled = bool(_meta("snap", true))
	ctx.grid_size = float(_meta("grid", 1.0))
	ctx.rotate_step_deg = float(_meta("rotate", 45.0))
	ctx.setup()
	_build_dock()
	ctx.changed.connect(_sync_toolbar)
	scene_changed.connect(_on_scene_changed)
	set_input_event_forwarding_always_enabled()
	set_force_draw_over_forwarding_enabled()
	_sync_toolbar()


## `-- --cb-probe` on the editor command line runs the windowed probe
## (tools/city_builder_probe.gd): scripted placement checks and a screenshot.
func _ready() -> void:
	if OS.get_cmdline_user_args().has("--cb-probe") and ResourceLoader.exists(PROBE):
		var probe: Node = load(PROBE).new()
		probe.set(&"plugin", self)
		add_child(probe)


func _exit_tree() -> void:
	if active != null:
		active.deactivate()
	active = null
	for tool: CBTool in tools:
		tool.cleanup()
	tools.clear()
	if ctx != null:
		ctx.cleanup()
		ctx = null
	if dock != null:
		remove_dock(dock)
		dock.queue_free()
		dock = null


func _build_dock() -> void:
	var scale := EditorInterface.get_editor_scale()
	dock = EditorDock.new()
	dock.name = "CityBuilder"
	dock.title = "City Builder"
	dock.default_slot = EditorDock.DOCK_SLOT_RIGHT_UL
	dock.icon_name = &"GridMap"
	dock.layout_key = "city_builder"
	# Narrow by design: every row wraps or clips, nothing sets a minimum width
	# (the probe asserts the dock's minimum stays under MAX_MIN_WIDTH).
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.visibility_changed.connect(func() -> void:
		if not root.is_visible_in_tree() and active != null:
			active.deactivate())
	dock.add_child(root)

	var bar := HFlowContainer.new()
	root.add_child(bar)
	_snap = CheckButton.new()
	_snap.text = "Snap"
	_snap.tooltip_text = "Snapping on / off (G in the viewport): grid, surfaces, building edges, connectors."
	_snap.toggled.connect(func(on: bool) -> void:
		ctx.set_snap(on)
		_set_meta("snap", on))
	bar.add_child(_snap)
	_grid = OptionButton.new()
	_grid.tooltip_text = "Grid size, metres."
	for size: float in GRID_SIZES:
		_grid.add_item("%s m" % str(size))
	_grid.item_selected.connect(func(i: int) -> void:
		ctx.set_grid(GRID_SIZES[i])
		_set_meta("grid", GRID_SIZES[i]))
	bar.add_child(_grid)
	_rotate = OptionButton.new()
	_rotate.tooltip_text = "Rotation step of E / Q, degrees (Shift+E / Q turn 1 degree)."
	for step: float in ROTATE_STEPS:
		_rotate.add_item("%d°" % int(step))
	_rotate.item_selected.connect(func(i: int) -> void:
		ctx.set_rotate_step(ROTATE_STEPS[i])
		_set_meta("rotate", ROTATE_STEPS[i]))
	bar.add_child(_rotate)
	_new_map = Button.new()
	_new_map.text = "New map"
	_new_map.tooltip_text = "Start a new map from the template (Quest Sockets tab)."
	_new_map.visible = false
	_new_map.pressed.connect(func() -> void:
		for tool: CBTool in tools:
			if tool.has_method(&"open_new_map_dialog"):
				tool.call(&"open_new_map_dialog")
				return)
	bar.add_child(_new_map)

	var levels := HBoxContainer.new()
	root.add_child(levels)
	_level = OptionButton.new()
	_level.tooltip_text = "Active street level: the plane things land on when nothing is under the mouse (PageUp / PageDown)."
	_level.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_level.fit_to_longest_item = false
	_level.clip_text = true
	_level.custom_minimum_size.x = 60 * scale
	_level.item_selected.connect(func(i: int) -> void: ctx.set_level(i))
	levels.add_child(_level)
	_level_height = SpinBox.new()
	_level_height.min_value = -100.0
	_level_height.max_value = 500.0
	_level_height.step = 0.05
	_level_height.value = 6.0
	_level_height.suffix = "m"
	_level_height.custom_arrow_step = 1.0
	_level_height.tooltip_text = "Height of the street level + adds."
	levels.add_child(_level_height)
	var add := Button.new()
	add.text = "+"
	add.tooltip_text = "Add a street level at the typed height (saved on the City node)."
	add.pressed.connect(func() -> void: ctx.add_level(snappedf(_level_height.value, 0.05)))
	levels.add_child(add)

	var hint := Label.new()
	hint.text = HINT
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override(&"font_size", int(11 * scale))
	hint.modulate = Color(1, 1, 1, 0.7)
	root.add_child(hint)

	# The tabs: one compact selector (icon + name) over a TabContainer whose
	# own tab bar is hidden (a 13-tab bar was what made the dock wide).
	_category = OptionButton.new()
	_category.tooltip_text = "Tool: Roads, the palettes (Walls ... Cars), Sewers, Quest Sockets."
	_category.fit_to_longest_item = false
	_category.clip_text = true
	_category.item_selected.connect(func(i: int) -> void: tabs.current_tab = i)
	root.add_child(_category)
	tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.tabs_visible = false
	root.add_child(tabs)
	_build_tabs()
	tabs.tab_changed.connect(_on_tab_changed)
	_new_map.visible = tools.any(func(t: CBTool) -> bool: return t.has_method(&"open_new_map_dialog"))
	add_dock(dock)


## Editor icon per tab title (fallback PackedScene).
func _tab_icon(title: String) -> Texture2D:
	var theme := EditorInterface.get_editor_theme()
	for icon: String in [TAB_ICONS.get(title, ""), "PackedScene"]:
		if not icon.is_empty() and theme.has_icon(icon, &"EditorIcons"):
			return theme.get_icon(icon, &"EditorIcons")
	return null


func _build_tabs() -> void:
	var catalog := {}
	for row: Dictionary in CBCatalog.load_tabs():
		catalog[row["title"]] = row
	var order: Array = TAB_ORDER.duplicate()
	for title: String in catalog:
		if not order.has(title):
			order.append(title)
	for entry: String in order:
		var tool: CBTool = null
		if entry.begins_with("@"):
			tool = _load_module(entry.substr(1))
		elif catalog.has(entry):
			tool = CBPaletteTool.new(catalog[entry])
		if tool == null:
			continue
		tool.ctx = ctx
		var page := VBoxContainer.new()
		page.name = tool.get_title().validate_node_name()
		page.size_flags_vertical = Control.SIZE_EXPAND_FILL
		tabs.add_child(page)
		tabs.set_tab_title(tabs.get_tab_count() - 1, tool.get_title())
		_category.add_icon_item(_tab_icon(tool.get_title()), tool.get_title())
		tool.build_panel(page)
		tools.append(tool)


func _load_module(path: String) -> CBTool:
	if not ResourceLoader.exists(path):
		return null
	var script := load(path) as Script
	if script == null or not script.can_instantiate():
		push_warning("City Builder: cannot load %s" % path)
		return null
	var tool: Variant = script.new()
	if not (tool is CBTool):
		push_warning("City Builder: %s does not extend CBTool" % path)
		return null
	return tool


func _sync_toolbar() -> void:
	if _snap == null or ctx == null:
		return
	_snap.set_pressed_no_signal(ctx.snap_enabled)
	_grid.select(maxi(GRID_SIZES.find(ctx.grid_size), 0))
	_rotate.select(maxi(ROTATE_STEPS.find(ctx.rotate_step_deg), 0))
	var all := ctx.levels()
	if ctx.level_index >= all.size():
		ctx.level_index = 0
	ctx.level_height = all[ctx.level_index]
	_level.clear()
	for i in all.size():
		_level.add_item("%d: %.2f m" % [i, all[i]])
	_level.select(ctx.level_index)
	if all.size() != _level_count:
		_level_count = all.size()
		_level_height.value = all[all.size() - 1] + 6.0
	update_overlays()


func _on_tab_changed(index: int) -> void:
	if _category != null and _category.selected != index:
		_category.select(index)
	if active != null:
		active.deactivate()
	active = tools[index] if index >= 0 and index < tools.size() else null
	if active != null:
		active.activate()
	update_overlays()


func _on_scene_changed(_root: Node) -> void:
	if active != null:
		active.deactivate()
	ctx.level_index = 0
	_sync_toolbar()
	if active != null:
		active.activate()


func _dock_shown() -> bool:
	return dock != null and dock.is_visible_in_tree()


func _current() -> CBTool:
	if not _dock_shown() or EditorInterface.get_edited_scene_root() == null:
		return null
	if active == null and tabs.current_tab >= 0 and tabs.current_tab < tools.size():
		active = tools[tabs.current_tab]
		active.activate()
	return active


func _forward_3d_gui_input(camera: Camera3D, event: InputEvent) -> int:
	var tool := _current()
	if tool == null:
		return AFTER_GUI_INPUT_PASS
	if event is InputEventMouseMotion:
		_last_mouse = (event as InputEventMouseMotion).position
	if event is InputEventKey and _global_key(event as InputEventKey):
		# Let the tab re-aim its cursor / ghost at the new level or snapping.
		var refresh := InputEventMouseMotion.new()
		refresh.position = _last_mouse
		tool.forward_input(camera, refresh)
		update_overlays()
		return AFTER_GUI_INPUT_STOP
	return tool.forward_input(camera, event)


## G (snapping) and PageUp / PageDown (street level) work the same in every
## tab, mid-draw included. True when handled.
func _global_key(e: InputEventKey) -> bool:
	if not e.pressed or e.ctrl_pressed or e.alt_pressed or e.shift_pressed or e.meta_pressed:
		return false
	match e.keycode:
		KEY_G:
			if not e.echo:
				ctx.set_snap(not ctx.snap_enabled)
			return true
		KEY_PAGEUP, KEY_PAGEDOWN:
			ctx.step_level(1 if e.keycode == KEY_PAGEUP else -1)
			return true
	return false


func _forward_3d_draw_over_viewport(overlay: Control) -> void:
	var tool := _current()
	if tool != null:
		tool.draw_overlay(overlay)


func _forward_3d_force_draw_over_viewport(overlay: Control) -> void:
	_forward_3d_draw_over_viewport(overlay)


func _meta(key: String, default: Variant) -> Variant:
	return EditorInterface.get_editor_settings().get_project_metadata(META_SECTION, key, default)


func _set_meta(key: String, value: Variant) -> void:
	EditorInterface.get_editor_settings().set_project_metadata(META_SECTION, key, value)
