extends HubWindow

## Settings, full screen in the Mission Planner's look ([HubWindow]). Opened
## from the title screen and the pause menu. The tabs (GAMEPLAY / AUDIO /
## VIDEO / UI / KEYBINDS, [code]settings_block.tscn[/code]) sit in the big
## see-through panel; hovering a setting explains it in the panel on the right.

const SETTINGS_BLOCK := preload("res://scenes/ui/settings_block.tscn")
const PAGE := &"settings"
const IDLE_TITLE := "SETTINGS"
const IDLE_TEXT := "Point at a setting to see what it does."

var settings_block: Node


func _init() -> void:
	direct_page = PAGE
	desk_alpha = 0.94


func _extra_pages() -> Array[Dictionary]:
	return [{"id": PAGE, "label": "SETTINGS", "hint": "Changes apply right away and save when you leave."}]


func _is_immersive(_id: StringName) -> bool:
	return true


func _build_app_body(id: StringName) -> Control:
	if id != PAGE:
		return null
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var main := _main_panel(page)
	settings_block = SETTINGS_BLOCK.instantiate()
	settings_block.name = "SettingsBlock"
	(settings_block as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Room between rows for each row's hover corners.
	for list: Node in settings_block.find_children("List", "VBoxContainer", true, false):
		(list as Control).add_theme_constant_override("separation", SettingRows.GAP)
	main.add_child(settings_block)
	settings_block.connect(&"setting_hovered", _on_setting_hovered)
	settings_block.connect(&"graphics_api_picked", _on_graphics_api_picked)
	settings_block.connect(&"bind_conflict", _on_bind_conflict)

	_about_panel(page, IDLE_TITLE, IDLE_TEXT)
	return page


func _on_setting_hovered(title: String, text: String, note: String) -> void:
	_about(_about_box, title, text, note)


## Controller B: a rebind waiting for its key stops first.
func pad_back() -> bool:
	if settings_block != null and bool(settings_block.call(&"pad_back")):
		return true
	return super()


## A rebind onto an input other actions use: BIND ANYWAY keeps it on all of
## them (their binds read red), CANCEL changes nothing.
func _on_bind_conflict(body: String) -> void:
	ask("ALREADY BOUND", body, "BIND ANYWAY", Callable(settings_block, &"accept_pending_bind"),
		"CANCEL", Callable(settings_block, &"cancel_pending_bind"))


## The API switch needs a restart. LATER keeps the choice for the next start.
func _on_graphics_api_picked(_driver: String) -> void:
	ask("RESTART TO SWITCH?", _restart_note(), "RESTART NOW", _restart_now, "LATER")


## What a restart does to a live session; nothing to say off-session.
func _restart_note() -> String:
	if not Net.is_online():
		return ""
	if Net.is_server():
		return "Saves and ends the session for everyone." if Net.player_count() > 1 else "Saves first."
	return "Rejoins the session after the restart." if Net.using_steam() else "Leaves the session."


func _restart_now() -> void:
	GraphicsApi.restart(get_tree())


func _on_before_open() -> void:
	super._on_before_open()
	_about(_about_box, IDLE_TITLE, IDLE_TEXT)
	if settings_block != null and settings_block.has_method(&"sync_from_config"):
		settings_block.call(&"sync_from_config")


func _on_before_close() -> void:
	super._on_before_close()
	if settings_block != null and settings_block.has_method(&"save"):
		settings_block.call(&"save")
