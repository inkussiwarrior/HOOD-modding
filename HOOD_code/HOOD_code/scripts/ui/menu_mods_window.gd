class_name MenuModsWindow
extends HubWindow

## The title screen's MODS page, full screen in the game-window look
## ([HubWindow], one page). Left: every mod the loader found
## ([code]HoodModLoader[/code], reached through [HoodMods]) as a row: on / off,
## name, version, author (the description is on the right only), badges (Folder / Workshop,
## Client only / Gameplay, Runs code), a note or the reason it was refused,
## up / down for the load order, SETTINGS when the running mod has a
## [code]_mod_settings[/code]. Right: the picked mod in full and what can be
## done with it (publish, view on the Workshop, unsubscribe). Under the list:
## the RESTART bar while the switches differ from what is loaded, OPEN MODS
## FOLDER and BROWSE WORKSHOP.
##
## Three cards open over it ([method HubWindow._modal_card]): a mod's own
## settings, PUBLISH TO WORKSHOP ([HoodWorkshop.publish]) and THIS LOBBY
## NEEDS MODS ([method show_needs], from [signal NetManager.mods_needed]).
##
## Above the list, TURN ON ALL / TURN OFF ALL ([method turn_on_all],
## [method turn_off_all]); hovering a row (or the pad's focus inside it) closes
## the theme's corner brackets round it ([Juicy.HoverBrackets]).
##
## Mods are untrusted: their text only ever goes into plain, untranslated
## Labels; the first switch-on of a mod that runs code asks first (and again
## for each new version; [method asks_first]: with "Don't show this again"
## ticked only mods with Mod Guard findings still ask); every page opened in
## the Steam overlay is built
## from a number. With another loader under the HoodModLoader name
## ([method HoodMods.foreign_loader]) the page only says so.

const PAGE := &"mods"
const ROW_H := 86.0
const POLL_SECONDS := 0.25
## A mod row's hover corners ([method _hook_row_hover]): hovered, how far
## closed in (0..1), the tween, and the arm length (the picked frame's).
const LIT_META := &"hover_lit"
const HOVER_K := &"hover_k"
const HOVER_TWEEN := &"hover_tween"
const HOVER_ARM := 12.0
## How long "Restarting to load the mods…" shows before the restart.
const RESTART_NOTE_SECONDS := 1.2

const EMPTY := "No mods yet. Put a mod's folder in the mods folder, or subscribe to one on the Steam Workshop."
const FOREIGN := "Another mod loader is still installed: its override.cfg next to the game replaces the game's own. Remove that override.cfg to use the MODS page."
## The player's override.cfg starts scripts of its own (the game keeps working).
const FOREIGN_SCRIPTS := "The override.cfg next to the game starts scripts the game does not check: %s. Remove that file unless you put it there on purpose."
const BADGE_CLASSIC := "Classic mod"
const BADGE_GML := "Godot Mod Loader"
const LIVE_ON := "%s is on."
const LIVE_OFF := "%s is off."
const RESTART_NOTE_LOADING := "Restarting to load the mods…"
## THIS LOBBY NEEDS MODS' button: what it does, with or without a restart
## ([method rejoin_needs_restart]).
const REJOIN_LIVE := "TURN ON AND REJOIN"
const REJOIN_RESTART := "TURN ON, RESTART AND REJOIN"
## Set on the start the game makes to rejoin after loading a host's mods:
## that start never restarts by itself again ([method auto_restart_allowed]).
const REJOIN_ARG := "--mods-rejoin"
## "main.gd, line 12": where Mod Guard found something.
const FINDING_AT := "%s, line %d"
const SAFE_FLAG := "Started with --no-mods: no mod is running."
const SAFE_CRASH := "The last start did not finish, so these mods were turned off: %s"
const SCAN_CUT := "Too many mods to check at once: some are not listed."
const RESTART_NOTE := "Restart to apply your changes."
const CONSENT_TITLE := "THIS MOD RUNS CODE"
const CONSENT_TEXT := "This mod runs its own code on your PC with the same access as the game. Only enable mods from authors you trust."
const CONSENT_PATCHES := "It patches the game's own scripts."
const CONSENT_REPLACES := "It replaces scripts or scenes of the game."
const CONSENT_FOUND := "Mod Guard found:"
const CONSENT_MORE := "... and %d more (see ABOUT THIS MOD)."
## How many findings the consent prompt lists before it says "and N more".
const CONSENT_LINES := 8
## The consent prompt's tick box ([member GameConfig.mods_ask_code]) and the
## line under it.
const CONSENT_SKIP := "Don't show this again"
const CONSENT_SKIP_NOTE := "Mods with Mod Guard findings still ask."
## TURN ON ALL's one prompt for several mods that need the player's yes.
const CONSENT_ALL_TITLE := "THESE MODS RUN CODE"
## How many mods the combined prompt names before "and N more".
const CONSENT_ALL_LINES := 8
const CONSENT_ALL_MORE := "... and %d more."
const ALL_ON := "TURN ON ALL"
const ALL_OFF := "TURN OFF ALL"
## After TURN ON ALL / TURN OFF ALL: the mods that switched right away, and
## the ones that could not be turned on (refused, blocked, broken).
const ALL_LIVE_ON := "Turned on: %s"
const ALL_LIVE_OFF := "Turned off: %s"
const ALL_SKIPPED := "Left off: %s"
const BADGE_PATCHES := "Patches the game"
const BADGE_REPLACES := "Replaces game files"
const BADGE_SCAN_OK := "Scan: OK"
const BADGE_SCAN_ASK := "Scan: needs your OK"
const BADGE_SCAN_ALLOWED := "Scan: allowed by you"
const BADGE_SCAN_BLOCKED := "Scan: blocked"
const SCAN_OK := "Mod Guard: nothing found that needs your OK."
const SCAN_ASK := "Mod Guard stopped these until you allow them:"
const SCAN_ALLOWED := "Mod Guard: you allowed these:"
const SCAN_BLOCKED := "Mod Guard blocked this mod:"
const FINDING_DECLARED := "declared by the mod"
const FINDING_UNDECLARED := "not declared"
const PUBLISH_SCAN_ASK := "Mod Guard: players will be asked to allow this before the mod runs:"
const PUBLISH_SCAN_BLOCKED := "Mod Guard: this mod can't be uploaded."
## "Replaces game files" is yellow on a mod's card.
const REPLACES_COLOR := Color("f2dc4d")
const PICK_NONE := "Pick a mod to see what it does."
const NEEDS_CODE_NOTE := "Mods marked Runs code run their own code on your PC with the same access as the game. Only get them from authors you trust."
const BY_HAND := "Not on the Workshop: install it by hand."
const VERSION_LINE := "You have %s, the host has %s."
const UPDATE_WORKSHOP := "Update it on the Workshop."
const REPLACE_FOLDER := "Replace the folder with the host's version."
const NOT_ON_WORKSHOP := "Not available on the Workshop yet (awaiting approval or removed)"
const LEGAL_NOTE := "Accept the Steam Workshop agreement, or the mod stays hidden."

## What RESTART does (tests and captures swap it out): gets the launch
## arguments ([method restart_args]).
var restart_action: Callable = _restart_process
## Goes back into a session without a restart ({lobby} or {address, port}):
## the host's mods all turned on while the game runs. Tests swap it.
var rejoin_action: Callable = _rejoin_now
## SUBSCRIBE & DOWNLOAD ALL was pressed: once every download is in, the
## host's mods are turned on and the game rejoins (restarting when needed).
var _needs_auto := false
## This start's own arguments ([method auto_restart_allowed]; tests swap them).
var start_args: PackedStringArray = OS.get_cmdline_user_args()

var _selected := ""
var _list: VBoxContainer
var _notice: Label
var _restart_bar: Control
var _foot: Control
## TURN ON ALL / TURN OFF ALL above the list.
var _bulk_row: Control
var _all_on: Button
var _all_off: Button
## A TURN ON ALL / TURN OFF ALL is switching mods: the list is rebuilt once
## at the end, not after every mod.
var _bulk := false
var _browse_button: Button
var _about_title: Label
var _about_meta: Label
var _about_tags: HFlowContainer
var _about_text: Label
var _about_state: Label
var _about_scan: Label
var _about_findings: VBoxContainer
var _about_buttons: Dictionary = {}
var _rows: Dictionary = {} ## id -> {card, toggle, bar}
var _settings: Dictionary = {}
var _publish: Dictionary = {}
var _publish_row: Dictionary = {}
var _visibility := "public"
var _published_id := 0
var _visibility_buttons: Dictionary = {}
var _tag_buttons: Dictionary = {} ## content tag -> its chip on the publish card
var _needs: Dictionary = {}
var _needs_join: Dictionary = {}
var _needs_wanted: Array = []
var _needs_extra: Array = []
var _needs_bars: Dictionary = {} ## workshop id -> ProgressBar
var _poll := 0.0


func _init() -> void:
	direct_page = PAGE
	desk_alpha = 0.94


func _extra_pages() -> Array[Dictionary]:
	return [{"id": PAGE, "label": "MODS", "hint": "Made by players. Most turn on and off right away; some need a restart."}]


func _is_immersive(_id: StringName) -> bool:
	return true


func _on_ready_configured() -> void:
	super._on_ready_configured()
	var loader := HoodMods.loader()
	if loader == null:
		return
	loader.connect(&"mods_changed", _on_mods_changed)
	var shop := _workshop()
	if shop != null:
		shop.items_changed.connect(_on_mods_changed)
		shop.details_changed.connect(_fill_needs)
		shop.publish_progress.connect(_on_publish_progress)
		shop.publish_done.connect(_on_publish_done)


func _workshop() -> HoodWorkshop:
	var loader := HoodMods.loader()
	return loader.get(&"workshop") as HoodWorkshop if loader != null else null


func _steam() -> bool:
	var shop := _workshop()
	return shop != null and shop.available()


# --------------------------------------------------------------------------
# The page
# --------------------------------------------------------------------------

func _build_app_body(id: StringName) -> Control:
	if id != PAGE:
		return null
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var main := _main_panel(page)
	_notice = _label("", UITheme.FONT_MD, UITheme.WARN, false, true)
	_notice.name = "Notice"
	_notice.visible = false
	main.add_child(_notice)
	var bulk := HBoxContainer.new()
	bulk.name = "BulkRow"
	bulk.alignment = BoxContainer.ALIGNMENT_END
	bulk.add_theme_constant_override("separation", 8)
	main.add_child(bulk)
	_bulk_row = bulk
	_all_on = _button(ALL_ON, UITheme.FONT_SM)
	_all_on.name = "AllOn"
	_all_on.custom_minimum_size = Vector2(150, 34)
	_all_on.pressed.connect(turn_on_all)
	bulk.add_child(_all_on)
	_all_off = _button(ALL_OFF, UITheme.FONT_SM)
	_all_off.name = "AllOff"
	_all_off.custom_minimum_size = Vector2(150, 34)
	_all_off.pressed.connect(turn_off_all)
	bulk.add_child(_all_off)
	var scroll := ScrollContainer.new()
	scroll.name = "ModScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	main.add_child(scroll)
	# Room round the rows for their hover corners (the scroll clips).
	var room := MarginContainer.new()
	room.name = "ModRoom"
	room.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: String in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		room.add_theme_constant_override(side, 4)
	scroll.add_child(room)
	_list = VBoxContainer.new()
	_list.name = "ModList"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	room.add_child(_list)

	var bar := PanelContainer.new()
	bar.name = "RestartBar"
	bar.add_theme_stylebox_override("panel", _list_card_style(true, UITheme.WARN))
	var bar_row := HBoxContainer.new()
	bar_row.add_theme_constant_override("separation", 14)
	bar.add_child(bar_row)
	var bar_text := _label(RESTART_NOTE, UITheme.FONT_MD, UITheme.TEXT, true)
	bar_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar_text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar_row.add_child(bar_text)
	var restart := _button("RESTART", UITheme.FONT_MD, true)
	restart.name = "RestartButton"
	restart.custom_minimum_size = Vector2(150, 40)
	restart.pressed.connect(func() -> void: restart_action.call({}))
	bar_row.add_child(restart)
	bar.visible = false
	main.add_child(bar)
	_restart_bar = bar

	var foot := HBoxContainer.new()
	foot.name = "Foot"
	foot.add_theme_constant_override("separation", 10)
	main.add_child(foot)
	_foot = foot
	var open_folder := _button("OPEN MODS FOLDER", UITheme.FONT_SM)
	open_folder.name = "OpenFolder"
	open_folder.custom_minimum_size = Vector2(190, 38)
	open_folder.pressed.connect(_open_folder)
	foot.add_child(open_folder)
	_browse_button = _button("BROWSE WORKSHOP", UITheme.FONT_SM)
	_browse_button.name = "BrowseWorkshop"
	_browse_button.custom_minimum_size = Vector2(190, 38)
	_browse_button.pressed.connect(func() -> void:
		if _workshop() != null:
			_workshop().open_workshop())
	foot.add_child(_browse_button)

	var side := _side_panel(page)
	side.name = "About"
	side.add_theme_constant_override("separation", 12)
	side.add_child(_label("ABOUT THIS MOD", UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
	side.add_child(_hline())
	_about_title = _mod_label("", UITheme.FONT_XL, UITheme.TEXT, true)
	_about_title.name = "AboutTitle"
	_about_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	side.add_child(_about_title)
	_about_meta = _mod_label("", UITheme.FONT_MD, UITheme.TEXT_DIM)
	_about_meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	side.add_child(_about_meta)
	# Its content tags (only names from HoodWorkshop.CONTENT_TAGS get here).
	_about_tags = HFlowContainer.new()
	_about_tags.name = "AboutTags"
	_about_tags.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_about_tags.add_theme_constant_override("h_separation", 6)
	_about_tags.add_theme_constant_override("v_separation", 6)
	side.add_child(_about_tags)
	_about_text = _mod_label("", UITheme.FONT_MD, UITheme.TEXT_DIM)
	_about_text.name = "AboutText"
	_about_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about_text.max_lines_visible = 14
	side.add_child(_about_text)
	_about_state = _label("", UITheme.FONT_MD, UITheme.WARN, false, true)
	_about_state.name = "AboutState"
	side.add_child(_about_state)
	# What Mod Guard found in it: the verdict, then one line per finding.
	_about_scan = _label("", UITheme.FONT_MD, UITheme.GOOD, false, true)
	_about_scan.name = "ScanVerdict"
	side.add_child(_about_scan)
	var scan_scroll := ScrollContainer.new()
	scan_scroll.name = "ScanScroll"
	scan_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scan_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.add_child(scan_scroll)
	_about_findings = VBoxContainer.new()
	_about_findings.name = "ScanReport"
	_about_findings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_about_findings.add_theme_constant_override("separation", 4)
	scan_scroll.add_child(_about_findings)
	for entry: Array in [["settings", "SETTINGS", _open_settings], ["publish", "PUBLISH TO WORKSHOP", _open_publish],
			["view", "VIEW ON WORKSHOP / REPORT", _view_selected], ["unsubscribe", "UNSUBSCRIBE", _unsubscribe_selected]]:
		var b := _button(String(entry[1]), UITheme.FONT_SM)
		b.name = String(entry[0]).capitalize().replace(" ", "") + "Button"  # NO_TRANSLATE
		b.custom_minimum_size = Vector2(0, 38)
		b.pressed.connect(entry[2])
		side.add_child(b)
		_about_buttons[entry[0]] = b
	return page


## A label for text that comes from a mod: plain, never translated.
func _mod_label(text: String, size: int, color: Color, title: bool = false) -> Label:
	var l := _label(text, size, color, title)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


func _on_before_open() -> void:
	super._on_before_open()
	for card: Dictionary in [_settings, _publish, _needs]:
		if not card.is_empty():
			(card["dim"] as Control).visible = false
	var loader := HoodMods.loader()
	if loader != null:
		loader.call(&"refresh", false)
	_rebuild()


func _on_mods_changed() -> void:
	if not is_open or _bulk:
		return
	# A Workshop item came in while the page is up: looked at now.
	var loader := HoodMods.loader()
	if loader != null and loader.has_method(&"flush_queue") and int(loader.call(&"flush_queue")) > 0:
		return  # flush_queue announced the change itself.
	_rebuild()
	_fill_needs()


func mod_rows() -> Array[Dictionary]:
	var loader := HoodMods.loader()
	var out: Array[Dictionary] = []
	if loader != null:
		out.assign(loader.call(&"list"))
	return out


func _rebuild() -> void:
	if _list == null:
		return
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_rows.clear()
	var loader := HoodMods.loader()
	var notice := ""
	var foreign: Dictionary = loader.get(&"foreign") if loader != null and loader.get(&"foreign") is Dictionary else {}
	# Scripts the player's own override.cfg starts: said above anything else.
	var foreign_line := ""
	if not (foreign.get("autoloads", PackedStringArray()) as PackedStringArray).is_empty():
		foreign_line = atr(FOREIGN_SCRIPTS) % ", ".join(foreign["autoloads"] as PackedStringArray)
	if loader == null:
		notice = FOREIGN
	elif String(loader.get(&"safe_mode")) == "flag":
		notice = SAFE_FLAG
	elif String(loader.get(&"safe_mode")) == "crash":
		notice = SAFE_CRASH % ", ".join(loader.get(&"crashed_mods") as PackedStringArray)
	elif bool(loader.get(&"scan_cut")):
		notice = SCAN_CUT
	if foreign_line != "":
		notice = foreign_line if notice == "" else foreign_line + "\n" + atr(notice)
	_notice.text = notice
	_notice.visible = notice != ""
	var rows := mod_rows()
	_foot.visible = loader != null
	_browse_button.visible = _steam()
	if rows.is_empty() and loader != null:
		var empty := _label(EMPTY, UITheme.FONT_MD, UITheme.TEXT_DIM, false, true)
		empty.name = "Empty"
		_list.add_child(empty)
	var known := false
	for i in rows.size():
		_list.add_child(_mod_row(rows[i], i, rows.size()))
		known = known or (String(rows[i]["id"]) == _selected and not bool(rows[i]["duplicate"]))
	if not known:
		_selected = ""
	UITheme.apply_tree(_list)
	_restart_bar.visible = loader != null and bool(loader.call(&"needs_restart"))
	var can_on := false
	var can_off := false
	for row: Dictionary in rows:
		can_on = can_on or _can_turn_on(row)
		can_off = can_off or (_usable(row) and bool(row["enabled"]))
	_bulk_row.visible = loader != null and rows.any(_usable)
	_all_on.disabled = not can_on
	_all_off.disabled = not can_off
	_fill_about()


## A mod's own row (not a refused folder with no id, not a second copy).
static func _usable(row: Dictionary) -> bool:
	return String(row["id"]) != "" and not bool(row["duplicate"])


## Refused by the checks (or blocked by Mod Guard), so it can't be turned on.
static func _refused(row: Dictionary) -> bool:
	return String(row["error"]) != "" and not bool(row["mounted"])


## Off, and TURN ON ALL may turn it on.
static func _can_turn_on(row: Dictionary) -> bool:
	return _usable(row) and not bool(row["enabled"]) and not _refused(row) and not bool(row.get("removing", false))


func _badge(text: String, color: Color) -> Control:
	var box := PanelContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var style := UITheme.flat(Color(0, 0, 0, 0.35), color.darkened(0.25), 1, 6)
	style.content_margin_top = 1
	style.content_margin_bottom = 1
	box.add_theme_stylebox_override("panel", style)
	box.add_child(_label(text, UITheme.FONT_SM, color))
	return box


func _mod_row(row: Dictionary, index: int, total: int) -> Control:
	var id := String(row["id"])
	var usable := id != "" and not bool(row["duplicate"])
	var card := PanelContainer.new()
	card.name = ("Mod_" + id) if usable else "ModRefused_%d" % index
	card.custom_minimum_size = Vector2(0, ROW_H)
	card.add_theme_stylebox_override("panel", _list_card_style(usable and id == _selected))
	card.set_meta(PadNav.SKIP_META, true)
	if usable:
		card.gui_input.connect(func(event: InputEvent) -> void:
			var mb := event as InputEventMouseButton
			if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
				select(id))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 12)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(line)

	var refused := String(row["error"]) != "" and not bool(row["mounted"])
	var toggle := CheckButton.new()
	toggle.name = "Toggle"
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toggle.set_pressed_no_signal(bool(row["enabled"]))
	toggle.disabled = not usable or refused or bool(row["removing"])
	toggle.toggled.connect(func(on: bool) -> void: _on_toggle(id, on, toggle))
	line.add_child(toggle)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_theme_constant_override("separation", 2)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(head)
	var name_label := _mod_label(_mod_text(id, String(row["label"])), UITheme.FONT_LG, UITheme.TEXT if not refused else UITheme.TEXT_DIM, true)
	name_label.name = "Name"
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.clip_text = true
	name_label.custom_minimum_size = Vector2(120, 0)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_label)
	if id != "":
		var meta := _mod_label(_meta_line(row), UITheme.FONT_MD, UITheme.TEXT_DIM)
		meta.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(meta)
	var badges := HFlowContainer.new()
	badges.name = "Badges"
	badges.add_theme_constant_override("h_separation", 6)
	badges.add_theme_constant_override("v_separation", 4)
	badges.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(badges)
	badges.add_child(_badge("Workshop" if String(row["source"]) == "workshop" else "Folder", UITheme.TEXT_DIM))
	if String(row.get("type", "")) == "classic":
		badges.add_child(_badge(BADGE_CLASSIC, UITheme.TEXT))
	elif String(row.get("type", "")) == "gml":
		badges.add_child(_badge(BADGE_GML, UITheme.TEXT))
	if id != "" and not refused:
		if String(row["kind"]) == HoodMods.KIND_GAMEPLAY:
			badges.add_child(_badge("GAMEPLAY", UITheme.WARN))
		else:
			badges.add_child(_badge("Client only", UITheme.TEXT_DIM))
		if bool(row["runs_code"]):
			badges.add_child(_badge("Runs code", UITheme.WARN))
		if bool(row.get("has_patches", false)):
			badges.add_child(_badge(BADGE_PATCHES, UITheme.WARN))
		if not (row.get("replaces", PackedStringArray()) as PackedStringArray).is_empty():
			badges.add_child(_badge(BADGE_REPLACES, REPLACES_COLOR))
		var scan := scan_badge(row)
		badges.add_child(_badge(String(scan[0]), scan[1]))
		if bool(row["slow"]):
			badges.add_child(_badge("Slow to start", UITheme.WARN))
		if bool(row["removing"]):
			badges.add_child(_badge("Removed after restart", UITheme.WARN))
	elif String((row.get("guard", {}) as Dictionary).get("verdict", "")) == HoodModGuard.VERDICT_BLOCKED:
		badges.add_child(_badge(BADGE_SCAN_BLOCKED, UITheme.ERROR))
	if String(row["error"]) != "":
		var error := _label(String(row["error"]), UITheme.FONT_MD, UITheme.ERROR, false, true)
		error.name = "Error"
		col.add_child(error)
	elif String(row.get("patch_error", "")) != "":
		# The mod runs, but one of its patches or replacement files did not go in.
		var patch_error := _label(String(row["patch_error"]), UITheme.FONT_MD, UITheme.ERROR, false, true)
		patch_error.name = "PatchError"
		col.add_child(patch_error)
	# Why its switch waits for a restart, and what it could not do (classic mods).
	var notes: Array = [["Pending", String(row.get("restart_reason", ""))]]  # NO_TRANSLATE
	for warn: String in String(row.get("warn", "")).split("\n", false):
		notes.append(["Warn", warn])  # NO_TRANSLATE
	for entry: Array in notes:
		if String(entry[1]) != "" and String(row["error"]) == "":
			var note := _label(String(entry[1]), UITheme.FONT_SM, UITheme.WARN, false, true)
			note.name = String(entry[0])
			col.add_child(note)

	var bar := ProgressBar.new()
	bar.name = "Download"
	bar.custom_minimum_size = Vector2(110, 14)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.max_value = 1.0
	bar.show_percentage = false
	bar.visible = false
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(bar)
	if usable and bool(row["has_settings"]):
		var settings := _button("SETTINGS", UITheme.FONT_SM)
		settings.name = "Settings"
		settings.custom_minimum_size = Vector2(110, 36)
		settings.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		settings.pressed.connect(func() -> void:
			select(id)
			_open_settings())
		line.add_child(settings)
	if usable:
		var order := VBoxContainer.new()
		order.add_theme_constant_override("separation", 4)
		order.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(order)
		for delta: int in [-1, 1]:
			var arrow := ArrowButton.new()
			arrow.name = "MoveUp" if delta < 0 else "MoveDown"
			arrow.down = delta > 0
			arrow.custom_minimum_size = Vector2(34, 26)
			arrow.disabled = index + delta < 0 or index + delta >= total
			arrow.tooltip_text = "Load earlier" if delta < 0 else "Load later"
			arrow.pressed.connect(func() -> void:
				var loader := HoodMods.loader()
				if loader != null:
					loader.call(&"move", id, delta))
			order.add_child(arrow)
		_rows[id] = {"card": card, "toggle": toggle, "bar": bar, "workshop_id": int(row["workshop_id"]),
			"source": String(row["source"])}
		_hook_row_hover(card, id)
	return card


## Hovering a mod's row (the pad's hidden hover on its switch or buttons
## too) closes the theme's corner brackets round it ([Juicy.HoverBrackets]
## look and timing, the picked frame's 12 px arms); the picked row keeps its
## own lit frame instead. Painted from the card's draw, as [SettingRows] does:
## a child of the card (a Container) would be laid out inside its margins.
func _hook_row_hover(card: Control, id: String) -> void:
	card.set_meta(HOVER_K, 0.0)
	card.draw.connect(func() -> void:
		Juicy.HoverBrackets.paint(card, Rect2(Vector2.ZERO, card.size), float(card.get_meta(HOVER_K, 0.0)),
			Color(1, 1, 1), HOVER_ARM))
	var show := func() -> void:
		if id != _selected and not card.get_meta(LIT_META, false):
			_row_mark(card, true)
			Sfx.play_ui(&"ui_menu_hover", -16.0)
	# Leaving one part of the row for another (the switch stops the pointer,
	# so the card never hears about it) keeps the corners.
	var hide := func() -> void:
		if not card.get_global_rect().has_point(card.get_global_mouse_position()):
			_row_mark(card, false)
	card.mouse_entered.connect(show)
	card.mouse_exited.connect(hide)
	# The switch, SETTINGS and the order arrows take the pointer themselves;
	# keyboard focus on them counts too.
	for child: Node in card.find_children("*", "Control", true, false):
		var part := child as Control
		if part.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			part.mouse_entered.connect(show)
			part.mouse_exited.connect(hide)
		part.focus_entered.connect(show)
		part.focus_exited.connect(_row_mark.bind(card, false))


## Closes a row's corners in ([param on]) or lets them go, with the
## [Juicy.HoverBrackets] timing (instant with UI animations off).
func _row_mark(card: Control, on: bool) -> void:
	if bool(card.get_meta(LIT_META, false)) == on:
		return
	card.set_meta(LIT_META, on)
	var old := card.get_meta(HOVER_TWEEN, null) as Tween
	if old != null and old.is_valid():
		old.kill()
	var from := float(card.get_meta(HOVER_K, 0.0))
	var to := 1.0 if on else 0.0
	if not Juicy.enabled():
		card.set_meta(HOVER_K, to)
		card.queue_redraw()
		return
	var tween := card.create_tween()
	tween.tween_method(func(k: float) -> void:
		card.set_meta(HOVER_K, k)
		card.queue_redraw(), from, to, 0.16 if on else 0.12)\
		.set_trans(Tween.TRANS_BACK if on else Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	card.set_meta(HOVER_TWEEN, tween)


## How far a row's hover corners are closed in (0..1; -1 for no such row),
## for tests and captures.
func row_hover(id: String) -> float:
	var card := (_rows.get(id, {}) as Dictionary).get("card") as Control
	return float(card.get_meta(HOVER_K, 0.0)) if card != null else -1.0


## A mod's name or description in the player's language when the mod ships a
## translation for it (its lang/<locale>.json, through the modding API).
func _mod_text(id: String, text: String) -> String:
	var loader := HoodMods.loader()
	if loader == null or id == "" or not loader.has_method(&"translate_mod"):
		return text
	return String(loader.call(&"translate_mod", id, text))


## The Mod Guard badge of a mod that is not refused: [text, color].
func scan_badge(row: Dictionary) -> Array:
	match String((row.get("guard", {}) as Dictionary).get("verdict", HoodModGuard.VERDICT_OK)):
		HoodModGuard.VERDICT_BLOCKED:
			return [BADGE_SCAN_BLOCKED, UITheme.ERROR]
		HoodModGuard.VERDICT_ASK:
			return [BADGE_SCAN_ASK, UITheme.WARN] if bool(row.get("needs_consent", true)) else [BADGE_SCAN_ALLOWED, UITheme.TEXT_DIM]
	return [BADGE_SCAN_OK, UITheme.GOOD]


## One Mod Guard finding as a line: "main.gd:12 - Runs programs... (not
## declared)", with what was matched after it when [param detail] is on.
func finding_line(finding: Dictionary, detail: bool) -> String:
	var where := HoodMods.plain_text(String(finding.get("file", "")))
	if int(finding.get("line", 0)) > 0:
		# Not "main.gd:5": the small font's colon all but vanishes between letters.
		where = atr(FINDING_AT) % [where, int(finding["line"])]
	var line := "%s - %s (%s)" % [where, atr(HoodModGuard.permission_text(String(finding.get("perm", "")))),
		atr(FINDING_DECLARED if bool(finding.get("declared", false)) else FINDING_UNDECLARED)]
	if detail and String(finding.get("text", "")) != "":
		line += "\n    " + HoodMods.plain_text(String(finding["text"])).substr(0, 80)
	return line


## What the player reads before a mod that needs their say-so is turned on:
## the warning, that it patches or replaces game code, and what Mod Guard found
## (file:line, what it is, declared by the mod or not).
func consent_body(row: Dictionary) -> String:
	var parts: PackedStringArray = [atr(CONSENT_TEXT)]
	if bool(row.get("has_patches", false)):
		parts.append(atr(CONSENT_PATCHES))
	if bool(row.get("replaces_code", false)):
		parts.append(atr(CONSENT_REPLACES))
	var findings: Array = (row.get("guard", {}) as Dictionary).get("findings", [])
	if not findings.is_empty():
		var lines: PackedStringArray = [atr(CONSENT_FOUND)]
		for i in mini(findings.size(), CONSENT_LINES):
			lines.append(finding_line(findings[i], false))
		if findings.size() > CONSENT_LINES:
			lines.append(atr(CONSENT_MORE) % (findings.size() - CONSENT_LINES))
		parts.append("\n".join(lines))
	return "\n\n".join(parts)


## One mod on a prompt for several: its name, then what Mod Guard stopped in
## it and that it patches the game, in words ("Name: Runs programs; Patches
## the game").
func consent_line(row: Dictionary) -> String:
	var id := String(row.get("id", ""))
	var what := _mod_text(id, String(row.get("name", id)))
	var perms: PackedStringArray = []
	for perm: Variant in (row.get("guard", {}) as Dictionary).get("perms", []):
		perms.append(atr(HoodModGuard.permission_text(String(perm))))
	if bool(row.get("has_patches", false)):
		perms.append(atr(BADGE_PATCHES))
	return what if perms.is_empty() else "%s: %s" % [what, "; ".join(perms)]


func _meta_line(row: Dictionary) -> String:
	# A version made from the files' hash (no mod.json) means nothing to a player.
	var meta := String(row["version"]) if not bool(row.get("version_auto", false)) else ""
	if String(row["author"]) != "":
		meta += ("  ·  " if meta != "" else "") + String(row["author"])
	return meta


## The first switch-on of a mod that runs code, or that Mod Guard stopped
## something in, asks first and lists what was found ([method asks_first]);
## the answer is kept for exactly these files (their SHA-256), so a changed
## mod asks again.
func _on_toggle(id: String, on: bool, toggle: CheckButton) -> void:
	var loader := HoodMods.loader()
	if loader == null:
		return
	select(id)
	if on and bool(loader.call(&"needs_consent", id)):
		var row: Dictionary = loader.call(&"mod", id)
		if asks_first(row):
			toggle.set_pressed_no_signal(false)
			_ask_consent(CONSENT_TITLE, consent_body(row), func() -> void:
				loader.call(&"grant_consent", id)
				switch_mod(id, true))
			return
		# A code mod Mod Guard found nothing in, and the player said not to ask.
		loader.call(&"grant_consent", id)
	if not bool(switch_mod(id, on)["ok"]):
		toggle.set_pressed_no_signal(not on)


## Turning the mod [param row] on puts up the consent prompt: it needs the
## player's yes ([code]needs_consent[/code]) and Mod Guard found something in
## it (always asked), or it runs code and [member GameConfig.mods_ask_code] is
## on (the prompt's "Don't show this again" turns that off).
func asks_first(row: Dictionary) -> bool:
	if not bool(row.get("needs_consent", false)):
		return false
	var guard: Dictionary = row.get("guard", {})
	if String(guard.get("verdict", HoodModGuard.VERDICT_OK)) != HoodModGuard.VERDICT_OK \
			or not (guard.get("findings", []) as Array).is_empty():
		return true
	return GameConfig.mods_ask_code


## The consent prompt ([method HubWindow.ask], ENABLE / CANCEL) with the
## "Don't show this again" box: ticked and confirmed, mods that run code with
## nothing found by Mod Guard stop asking ([member GameConfig.mods_ask_code]).
func _ask_consent(title: String, body: String, on_ok: Callable) -> void:
	_ask_on_top(title, body, "ENABLE", func() -> void:
		if ask_checked():
			GameConfig.mods_ask_code = false
			GameConfig.save_settings()
		on_ok.call())
	ask_check(CONSENT_SKIP, CONSENT_SKIP_NOTE)


## Turns a mod on or off: right away when it can be (a toast says so, unless
## [param toast] is off), else for the next start (its card says why).
## Returns the loader's [code]switch[/code] result {ok, live, reason}.
func switch_mod(id: String, on: bool, toast: bool = true) -> Dictionary:
	var loader := HoodMods.loader()
	if loader == null:
		return {"ok": false, "live": false, "reason": ""}
	if not loader.has_method(&"switch"):
		return {"ok": bool(loader.call(&"set_enabled", id, on)), "live": false, "reason": ""}
	var out: Dictionary = loader.call(&"switch", id, on)
	if toast and bool(out.get("live", false)):
		var name := _mod_text(id, String((loader.call(&"mod", id) as Dictionary).get("name", id)))
		UIManager.toast(atr(LIVE_ON if on else LIVE_OFF) % name, UIManager.ToastKind.GOOD if on else UIManager.ToastKind.INFO)
	return out


## TURN ON ALL: every mod that is off and may be turned on, in load order,
## through the same consent rules as its own switch: the ones that ask
## ([method asks_first]) are listed on one prompt and nothing turns on
## unless it is confirmed. Refused, blocked and broken mods are left off and
## named. Mods that can switch while the game runs do; the rest wait for the
## restart (the bar shows).
func turn_on_all() -> void:
	var loader := HoodMods.loader()
	if loader == null:
		return
	var ids: Array[String] = []
	var asking: Array[Dictionary] = []
	var left_off: PackedStringArray = []
	for row: Dictionary in mod_rows():
		if _can_turn_on(row):
			ids.append(String(row["id"]))
			if asks_first(row):
				asking.append(row)
		elif _refused(row) and not bool(row["duplicate"]):
			left_off.append(_mod_text(String(row["id"]), String(row["label"])))
	var go := func() -> void:
		for row: Dictionary in asking:
			loader.call(&"grant_consent", String(row["id"]))
		_switch_all(ids, true, left_off)
	if asking.is_empty():
		if not ids.is_empty() or not left_off.is_empty():
			go.call()
		return
	var lines: PackedStringArray = []
	for i in mini(asking.size(), CONSENT_ALL_LINES):
		lines.append(consent_line(asking[i]))
	if asking.size() > CONSENT_ALL_LINES:
		lines.append(atr(CONSENT_ALL_MORE) % (asking.size() - CONSENT_ALL_LINES))
	var body := atr(CONSENT_TEXT) + "\n\n" + "\n".join(lines)
	if not left_off.is_empty():
		body += "\n\n" + atr(ALL_SKIPPED) % ", ".join(left_off)
	_ask_consent(CONSENT_ALL_TITLE if asking.size() > 1 else CONSENT_TITLE, body, go)


## TURN OFF ALL: every mod that is on, last in the load order first (a mod
## goes before the ones it needs); live where it can be, else at the restart.
func turn_off_all() -> void:
	var ids: Array[String] = []
	for row: Dictionary in mod_rows():
		if _usable(row) and bool(row["enabled"]):
			ids.push_front(String(row["id"]))
	if not ids.is_empty():
		_switch_all(ids, false, PackedStringArray())


## Switches [param ids] [param on] / off, then rebuilds the list once and
## says in one toast which switched right away, and in another which were
## left off ([param left_off] plus any the loader would not turn on).
func _switch_all(ids: Array[String], on: bool, left_off: PackedStringArray) -> void:
	var loader := HoodMods.loader()
	if loader == null:
		return
	var live: PackedStringArray = []
	_bulk = true
	for id: String in ids:
		var out := switch_mod(id, on, false)
		var row: Dictionary = loader.call(&"mod", id)
		var name := _mod_text(id, String(row.get("name", id)))
		if not bool(out["ok"]) or bool(row.get("enabled", false)) != on:
			left_off.append(name)
		elif bool(out["live"]):
			live.append(name)
	_bulk = false
	_rebuild()
	if not live.is_empty():
		UIManager.toast(atr(ALL_LIVE_ON if on else ALL_LIVE_OFF) % ", ".join(live),
			UIManager.ToastKind.GOOD if on else UIManager.ToastKind.INFO)
	if not left_off.is_empty():
		UIManager.toast(atr(ALL_SKIPPED) % ", ".join(left_off), UIManager.ToastKind.WARN)


## [method HubWindow.ask], over whatever card is up.
func _ask_on_top(title: String, body: String, ok: String, on_ok: Callable) -> void:
	ask(title, body, ok, on_ok)
	(_ask["dim"] as Control).move_to_front()


## Picks the mod the right-hand panel is about.
func select(id: String) -> void:
	if _selected == id:
		return
	_selected = id
	for other: String in _rows:
		((_rows[other] as Dictionary)["card"] as Control).add_theme_stylebox_override("panel", _list_card_style(other == id))
	# The picked row's own frame takes over from its hover corners.
	var card := (_rows.get(id, {}) as Dictionary).get("card") as Control
	if card != null:
		_row_mark(card, false)
	_fill_about()


func selected() -> String:
	return _selected


func _fill_about() -> void:
	var loader := HoodMods.loader()
	var row: Dictionary = loader.call(&"mod", _selected) if loader != null and _selected != "" else {}
	_about_title.text = _mod_text(_selected, String(row.get("name", "")))
	_about_title.visible = not row.is_empty()
	_about_meta.text = _meta_line(row) if not row.is_empty() else ""
	_about_meta.visible = not row.is_empty()
	for child: Node in _about_tags.get_children():
		_about_tags.remove_child(child)
		child.queue_free()
	for tag: String in HoodWorkshop.known_tags(row.get("tags", [])):
		_about_tags.add_child(_badge(tag, UITheme.TEXT_DIM))
	_about_tags.visible = _about_tags.get_child_count() > 0
	_about_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED if not row.is_empty() else Node.AUTO_TRANSLATE_MODE_INHERIT
	_about_text.text = _mod_text(_selected, String(row.get("description", ""))) if not row.is_empty() else (PICK_NONE if loader != null else "")
	var state := String(row.get("error", ""))
	if state == "":
		state = String(row.get("patch_error", ""))
	var failed := state != ""
	if state == "":
		state = String(row.get("note", ""))
	_about_state.text = state
	_about_state.add_theme_color_override("font_color", UITheme.ERROR if failed else UITheme.WARN)
	_about_state.visible = state != ""
	# The Mod Guard report.
	for child: Node in _about_findings.get_children():
		_about_findings.remove_child(child)
		child.queue_free()
	var guard: Dictionary = row.get("guard", {})
	var findings: Array = guard.get("findings", [])
	_about_scan.visible = not row.is_empty()
	match String(guard.get("verdict", HoodModGuard.VERDICT_OK)):
		HoodModGuard.VERDICT_BLOCKED:
			_about_scan.text = SCAN_BLOCKED
			_about_scan.add_theme_color_override("font_color", UITheme.ERROR)
		HoodModGuard.VERDICT_ASK:
			_about_scan.text = SCAN_ASK if bool(row.get("needs_consent", true)) else SCAN_ALLOWED
			_about_scan.add_theme_color_override("font_color", UITheme.WARN)
		_:
			_about_scan.text = SCAN_OK
			_about_scan.add_theme_color_override("font_color", UITheme.GOOD)
	for finding: Variant in findings:
		if finding is Dictionary:
			var line := _mod_label(finding_line(finding, true), UITheme.FONT_SM,
				UITheme.TEXT_DIM if bool((finding as Dictionary).get("declared", false)) else UITheme.TEXT)
			line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			_about_findings.add_child(line)
	_about_text.max_lines_visible = 14 if findings.is_empty() else 6
	UITheme.apply_tree(_about_findings)
	var steam := _steam()
	var from_workshop := String(row.get("source", "")) == "workshop"
	(_about_buttons["settings"] as Control).visible = bool(row.get("has_settings", false))
	(_about_buttons["publish"] as Control).visible = steam and not row.is_empty() and not from_workshop \
		and String(row.get("type", "")) == "folder" and String(row.get("error", "")) == ""
	(_about_buttons["publish"] as Button).text = "UPDATE ON WORKSHOP" if int(row.get("workshop_id", 0)) > 0 else "PUBLISH TO WORKSHOP"
	(_about_buttons["view"] as Control).visible = steam and int(row.get("workshop_id", 0)) > 0
	(_about_buttons["unsubscribe"] as Control).visible = steam and from_workshop and not bool(row.get("removing", false))


func _open_folder() -> void:
	var loader := HoodMods.loader()
	if loader != null:
		OS.shell_show_in_file_manager(String(loader.call(&"folder_to_open")), true)


func _view_selected() -> void:
	var loader := HoodMods.loader()
	if loader != null and _workshop() != null:
		_workshop().open_item(int((loader.call(&"mod", _selected) as Dictionary).get("workshop_id", 0)))


func _unsubscribe_selected() -> void:
	var loader := HoodMods.loader()
	if loader != null:
		loader.call(&"unsubscribe", _selected)


# --------------------------------------------------------------------------
# Restart
# --------------------------------------------------------------------------

## The arguments the game starts again with: the same ones, minus `--no-mods`
## (the player just asked for mods) and Steam's launch invite.
static func restart_args(engine_args: PackedStringArray, user_args: PackedStringArray, driver: String,
		path: String) -> PackedStringArray:
	var keep_engine := PackedStringArray()
	for arg: String in engine_args:
		if arg != "--no-mods":
			keep_engine.append(arg)
	var keep_user := PackedStringArray()
	for arg: String in user_args:
		if arg != "--no-mods":
			keep_user.append(arg)
	return GraphicsApi.restart_args(driver, keep_engine, keep_user, path, 0)


## [method restart_args] for a start that goes straight back into the session
## [param join] ({lobby} or {address, port}; {} = none): the player's other
## arguments stay, a session they were told to start or join is swapped for
## this one (`--connect-lobby=<id>`, or `--join=<address> --port=<port>`), and
## [constant REJOIN_ARG] marks the start so it never restarts by itself again.
static func rejoin_args(engine_args: PackedStringArray, user_args: PackedStringArray, driver: String,
		path: String, join: Dictionary) -> PackedStringArray:
	var user := PackedStringArray()
	for arg: String in user_args:
		if arg == REJOIN_ARG:
			continue
		if not join.is_empty() and (arg in ["--host", "--solo"] or arg.begins_with("--join=") \
				or arg.begins_with("--port=") or arg.begins_with("--connect-lobby=")):
			continue
		user.append(arg)
	var engine := GraphicsApi.strip_invite(engine_args) if not join.is_empty() else engine_args
	if int(join.get("lobby", 0)) > 0:
		user.append("--connect-lobby=%d" % int(join["lobby"]))
	elif HoodMods.safe_host(String(join.get("address", ""))):
		user.append("--join=" + String(join["address"]))
		user.append("--port=%d" % clampi(int(join.get("port", Net.DEFAULT_PORT)), 1, 65535))
	if not join.is_empty():
		user.append(REJOIN_ARG)
	return restart_args(engine, user, driver, path)


## This start may restart by itself to load a host's mods: not when it is
## such a restart already (a rejoin that still does not match shows THIS
## LOBBY NEEDS MODS instead of restarting again).
static func auto_restart_allowed(user_args: PackedStringArray) -> bool:
	return not user_args.has(REJOIN_ARG)


## Goes back into [param join] right away (its mods all run now).
func _rejoin_now(join: Dictionary) -> void:
	_close_needs()
	if int(join.get("lobby", 0)) != 0:
		Net.join_steam_lobby(int(join["lobby"]), GameConfig.player_name)
	elif String(join.get("address", "")) != "":
		Net.join_game(String(join["address"]), int(join.get("port", Net.DEFAULT_PORT)), GameConfig.player_name)


## Saves and leaves a live session, then starts the game again. [param join]:
## the session to go back to on the next start ({} = none), passed on its
## command line ([method rejoin_args]).
func _restart_process(join: Dictionary) -> void:
	if Net.is_online():
		Net.leave("")
	GameConfig.save_settings()
	var args := rejoin_args(OS.get_cmdline_args(), OS.get_cmdline_user_args(), GameConfig.render_driver,
		"" if OS.has_feature("template") else ProjectSettings.globalize_path("res://"), join)
	print("[Mods] restarting: %s" % " ".join(args))  # NO_TRANSLATE
	GameConfig.relaunching = true
	OS.set_restart_on_exit(true, args)
	get_tree().quit()


# --------------------------------------------------------------------------
# A mod's own settings
# --------------------------------------------------------------------------

func _open_settings() -> void:
	var loader := HoodMods.loader()
	if loader == null or _selected == "":
		return
	if _settings.is_empty():
		_settings = _modal_card("ModSettings", 520.0, _close_settings)  # NO_TRANSLATE
		var box := _settings["box"] as VBoxContainer
		var title := _mod_label("", UITheme.FONT_LG, UITheme.TEXT, true)
		title.name = "Title"
		box.add_child(title)
		box.add_child(_hline())
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(480, 360)
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		box.add_child(scroll)
		var holder := MarginContainer.new()
		holder.name = "Holder"
		holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(holder)
		var close_button := _button("CLOSE", UITheme.FONT_SM, true)
		close_button.name = "Close"
		close_button.custom_minimum_size = Vector2(130, 40)
		close_button.size_flags_horizontal = Control.SIZE_SHRINK_END
		close_button.pressed.connect(_close_settings)
		box.add_child(close_button)
		UITheme.apply_tree(_settings["dim"])
	var card := _settings["dim"] as Control
	var holder := card.find_child("Holder", true, false) as Control
	for child: Node in holder.get_children():
		holder.remove_child(child)
		child.queue_free()
	# A fresh box each time: the mod fills it from scratch.
	var mod_box := VBoxContainer.new()
	mod_box.name = "SettingsBox"
	mod_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.add_child(mod_box)
	if not bool(loader.call(&"open_settings", _selected, mod_box)):
		return
	(card.find_child("Title", true, false) as Label).text = String((loader.call(&"mod", _selected) as Dictionary).get("name", ""))
	card.move_to_front()
	_show_confirm_card(card)


## The box a mod's _mod_settings filled (null while the card is shut).
func settings_box() -> VBoxContainer:
	if _settings.is_empty() or not (_settings["dim"] as Control).visible:
		return null
	return (_settings["dim"] as Control).find_child("SettingsBox", true, false) as VBoxContainer


func _close_settings() -> void:
	if not _settings.is_empty():
		(_settings["dim"] as Control).visible = false


# --------------------------------------------------------------------------
# Publish to Workshop
# --------------------------------------------------------------------------

func _field(box: VBoxContainer, caption: String, control: Control, node_name: String) -> void:
	box.add_child(_label(caption, UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
	control.name = node_name
	box.add_child(control)


func _build_publish() -> void:
	_publish = _modal_card("Publish", 640.0, func() -> void: pass)  # NO_TRANSLATE
	var box := _publish["box"] as VBoxContainer
	box.add_theme_constant_override("separation", 8)
	var title := _label("PUBLISH TO WORKSHOP", UITheme.FONT_LG, UITheme.TEXT, true)
	title.name = "Title"
	box.add_child(title)
	box.add_child(_hline())
	_field(box, "TITLE", _line_edit(""), "TitleEdit")
	var description := TextEdit.new()
	description.custom_minimum_size = Vector2(0, 72)
	description.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_field(box, "DESCRIPTION", description, "DescriptionEdit")
	var chips := HFlowContainer.new()
	chips.add_theme_constant_override("h_separation", 6)
	chips.add_theme_constant_override("v_separation", 6)
	_tag_buttons.clear()
	for tag: String in HoodWorkshop.CONTENT_TAGS:
		var chip := _tag_chip(tag)
		chips.add_child(chip)
		_tag_buttons[tag] = chip
	_field(box, "TAGS", chips, "TagChips")
	_field(box, "PREVIEW IMAGE", _line_edit("preview.png"), "PreviewEdit")
	box.add_child(_label(atr("A .png or .jpg in the mod's folder, 1 MB at most."), UITheme.FONT_SM, UITheme.TEXT_DIM, false, true))
	box.add_child(_label("VISIBILITY", UITheme.FONT_SM, UITheme.TEXT_MUTED, true))
	var tabs: Array = [[&"public", "PUBLIC"], [&"friends", "FRIENDS"], [&"private", "ONLY ME"], [&"unlisted", "UNLISTED"]]
	box.add_child(_tab_row(tabs, func(id: StringName) -> void:
		_visibility = String(id)
		_light_tabs(_visibility_buttons, id), _visibility_buttons, "Visibility_"))
	_field(box, "WHAT CHANGED", _line_edit(""), "NoteEdit")
	# What Mod Guard says about the folder as it is now (only "blocked" stops an upload).
	var scan := _mod_label("", UITheme.FONT_SM, UITheme.TEXT_DIM)
	scan.name = "ScanLine"
	scan.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scan.custom_minimum_size = Vector2(580, 0)
	scan.max_lines_visible = 7
	box.add_child(scan)
	var status := _label("", UITheme.FONT_MD, UITheme.TEXT_DIM, false, true)
	status.name = "StatusLine"
	status.custom_minimum_size = Vector2(580, 0)
	box.add_child(status)
	var bar := ProgressBar.new()
	bar.name = "UploadBar"
	bar.max_value = 1.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 12)
	bar.visible = false
	box.add_child(bar)
	var legal := HBoxContainer.new()
	legal.name = "LegalRow"
	legal.add_theme_constant_override("separation", 10)
	legal.visible = false
	box.add_child(legal)
	var legal_text := _label(LEGAL_NOTE, UITheme.FONT_SM, UITheme.WARN, false, true)
	legal_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	legal.add_child(legal_text)
	var legal_button := _button("OPEN AGREEMENT", UITheme.FONT_SM)
	legal_button.custom_minimum_size = Vector2(170, 36)
	legal_button.pressed.connect(func() -> void:
		if _workshop() != null:
			_workshop().open_legal())
	legal.add_child(legal_button)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	# After an upload: the item's page, where the author sees its status.
	var view := _button("VIEW ON WORKSHOP", UITheme.FONT_SM)
	view.name = "ViewButton"
	view.custom_minimum_size = Vector2(190, 40)
	view.visible = false
	view.pressed.connect(func() -> void:
		if _workshop() != null:
			_workshop().open_item(_published_id))
	row.add_child(view)
	var close_button := _button("CLOSE", UITheme.FONT_SM)
	close_button.name = "Close"
	close_button.custom_minimum_size = Vector2(130, 40)
	close_button.pressed.connect(_close_publish)
	row.add_child(close_button)
	var go := _button("PUBLISH", UITheme.FONT_SM, true)
	go.name = "GoButton"
	go.custom_minimum_size = Vector2(150, 40)
	go.pressed.connect(_do_publish)
	row.add_child(go)
	UITheme.apply_tree(_publish["dim"])


## One content tag on the publish card: the game-window button as a toggle,
## with a box on its left that is ticked while it is on. Any number can be
## on. A click or the pad's A toggles it; with the keyboard, Tab / the arrows
## reach it and Space / Enter toggle it.
func _tag_chip(tag: String) -> Button:
	var chip := _button(tag, UITheme.FONT_SM)
	chip.name = "Tag_" + tag.replace(" ", "")  # NO_TRANSLATE
	chip.toggle_mode = true
	chip.custom_minimum_size = Vector2(0, 30)
	# Off reads dim; on, the button's pressed colour (bright) takes over.
	chip.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed"]:
		var style := chip.get_theme_stylebox(state).duplicate() as StyleBox
		style.content_margin_left = TagTick.ROOM
		style.content_margin_right = 14
		chip.add_theme_stylebox_override(state, style)
	var ring := UITheme.flat(Color(0, 0, 0, 0), UITheme.ACCENT_BRIGHT, 1, 0)
	ring.draw_center = false
	chip.add_theme_stylebox_override("focus", ring)
	# JuicyButton turns keyboard focus off as it enters the tree.
	chip.ready.connect(func() -> void: chip.focus_mode = Control.FOCUS_ALL)
	var tick := TagTick.new()
	tick.chip = chip
	tick.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(tick)
	chip.toggled.connect(func(_on: bool) -> void: tick.queue_redraw())
	return chip


## The content tags ticked on the publish card, in list order.
func picked_tags() -> Array:
	var out: Array = []
	for tag: String in HoodWorkshop.CONTENT_TAGS:
		if _tag_buttons.has(tag) and (_tag_buttons[tag] as Button).button_pressed:
			out.append(tag)
	return out


## Ticks exactly [param tags] (unknown names tick nothing).
func set_picked_tags(tags: Variant) -> void:
	var on := HoodWorkshop.known_tags(tags)
	for tag: String in _tag_buttons:
		var chip := _tag_buttons[tag] as Button
		chip.set_pressed_no_signal(on.has(tag))
		for child: Node in chip.get_children():
			if child is TagTick:
				(child as Control).queue_redraw()


func _publish_node(node_name: String) -> Control:
	return (_publish["dim"] as Control).find_child(node_name, true, false) as Control


## Opens the publish card for the picked mod ([param row]: a row to show
## instead, for captures).
func _open_publish(row: Dictionary = {}) -> void:
	var loader := HoodMods.loader()
	if row.is_empty() and loader != null:
		row = loader.call(&"mod", _selected)
	if row.is_empty():
		return
	if _publish.is_empty():
		_build_publish()
	_publish_row = row
	(_publish_node("TitleEdit") as LineEdit).text = String(row["name"])
	(_publish_node("DescriptionEdit") as TextEdit).text = String(row["description"])
	# The picture's place inside the mod's folder ("preview.png").
	(_publish_node("PreviewEdit") as LineEdit).text = HoodWorkshop.default_preview(String(row["path"])).get_file()
	(_publish_node("NoteEdit") as LineEdit).text = ""
	(_publish_node("GoButton") as Button).text = "UPDATE" if int(row.get("workshop_id", 0)) > 0 else "PUBLISH"
	(_publish_node("GoButton") as Button).disabled = false
	(_publish_node("StatusLine") as Label).text = ""
	_fill_publish_scan(row)
	_publish_node("LegalRow").visible = false
	_publish_node("UploadBar").visible = false
	_published_id = int(row.get("workshop_id", 0))
	_publish_node("ViewButton").visible = _published_id > 0
	_visibility = "public"
	_light_tabs(_visibility_buttons, &"public")
	# The tags it was last published with (mod.json `tags`).
	set_picked_tags(row.get("tags", []))
	(_publish["dim"] as Control).move_to_front()
	_show_confirm_card(_publish["dim"])


## Scans the mod's folder as it is on disk now and shows the report on the
## publish card. A mod Mod Guard blocks can't be uploaded; anything a player
## would be asked about is only listed.
func _fill_publish_scan(row: Dictionary) -> void:
	var line := _publish_node("ScanLine") as Label
	var loader := HoodMods.loader()
	var guard: Dictionary = row.get("guard", {})
	if loader != null and String(row.get("type", "")) == "folder" and DirAccess.dir_exists_absolute(String(row.get("path", ""))):
		var tree: Dictionary = loader.call(&"check_tree", String(row["path"]))
		if String(tree["error"]) == "":
			guard = HoodModGuard.scan_dir(String(row["path"]), tree["files"], row.get("permissions", []))
	var findings: Array = guard.get("findings", [])
	var lines: PackedStringArray = []
	var blocked := String(guard.get("verdict", HoodModGuard.VERDICT_OK)) == HoodModGuard.VERDICT_BLOCKED
	if blocked:
		lines.append(atr(PUBLISH_SCAN_BLOCKED))
	elif findings.is_empty():
		lines.append(atr(SCAN_OK))
	else:
		lines.append(atr(PUBLISH_SCAN_ASK))
	for i in mini(findings.size(), 5):
		lines.append(finding_line(findings[i], false))
	if findings.size() > 5:
		lines.append(atr(CONSENT_MORE) % (findings.size() - 5))
	line.text = "\n".join(lines)
	line.add_theme_color_override("font_color", UITheme.ERROR if blocked else (UITheme.GOOD if findings.is_empty() else UITheme.WARN))
	(_publish_node("GoButton") as Button).disabled = blocked


func _do_publish() -> void:
	var shop := _workshop()
	if shop == null or _publish_row.is_empty():
		return
	(_publish_node("GoButton") as Button).disabled = true
	_publish_node("LegalRow").visible = false
	shop.publish(_publish_row, (_publish_node("TitleEdit") as LineEdit).text,
		(_publish_node("DescriptionEdit") as TextEdit).text, preview_path(), _visibility,
		(_publish_node("NoteEdit") as LineEdit).text, picked_tags())


## The preview field as a full path: what the author typed is a place inside
## the mod's folder ([method HoodWorkshop.preview_problem] refuses anything
## that is not).
func preview_path() -> String:
	var typed := (_publish_node("PreviewEdit") as LineEdit).text.strip_edges().replace("\\", "/")
	if typed == "" or _publish_row.is_empty():
		return ""
	return typed if typed.is_absolute_path() else String(_publish_row["path"]).path_join(typed)


func _on_publish_progress(stage: String) -> void:
	if _publish.is_empty():
		return
	var status := _publish_node("StatusLine") as Label
	status.text = stage
	status.add_theme_color_override("font_color", UITheme.TEXT_DIM)
	_publish_node("UploadBar").visible = stage == HoodWorkshop.STAGE_UPLOAD


func _on_publish_done(ok: bool, text: String, workshop_id: int, needs_legal: bool) -> void:
	if _publish.is_empty():
		return
	if workshop_id > 0:
		_published_id = workshop_id
	_publish_node("ViewButton").visible = _published_id > 0
	var status := _publish_node("StatusLine") as Label
	status.text = text
	status.add_theme_color_override("font_color", UITheme.GOOD if ok else UITheme.ERROR)
	_publish_node("UploadBar").visible = false
	_publish_node("LegalRow").visible = needs_legal
	(_publish_node("GoButton") as Button).disabled = false
	if ok:
		(_publish_node("GoButton") as Button).text = "UPDATE"
	Sfx.play_ui(&"ui_open" if ok else &"ui_error", -10.0)


func _close_publish() -> void:
	var shop := _workshop()
	if not _publish.is_empty() and (shop == null or not shop.publishing()):
		(_publish["dim"] as Control).visible = false


# --------------------------------------------------------------------------
# This lobby needs mods
# --------------------------------------------------------------------------

## Opens THIS LOBBY NEEDS MODS on a [method HoodMods.compare] result.
## [param join]: how to get back into the session ({lobby} or {address, port}).
func show_needs(join: Dictionary, diff: Dictionary) -> void:
	_needs_join = join.duplicate()
	_needs_wanted = []
	for key: String in ["missing", "wrong_version", "turn_on"]:
		_needs_wanted.append_array(diff.get(key, []) as Array)
	_needs_extra = (diff.get("extra", []) as Array).duplicate()
	var ids: Array = []
	for row: Dictionary in _needs_wanted:
		ids.append(int(row.get("workshop_id", 0)))
	if _workshop() != null:
		_workshop().request_details(ids)
	if _needs.is_empty():
		_build_needs()
	_needs_auto = false
	((_needs["dim"] as Control).find_child("RestartNote", true, false) as Control).visible = false
	for button: String in ["Close", "DropExtra", "SubscribeAll", "RejoinButton"]:
		((_needs["dim"] as Control).find_child(button, true, false) as Button).disabled = false
	print("[Mods] this lobby needs mods: %d to sort out, %d extra" % [_needs_wanted.size(), _needs_extra.size()])  # NO_TRANSLATE
	_fill_needs()
	(_needs["dim"] as Control).move_to_front()
	_show_confirm_card(_needs["dim"])


func needs_showing() -> bool:
	return not _needs.is_empty() and (_needs["dim"] as Control).visible


func _build_needs() -> void:
	_needs = _modal_card("NeedsMods", 700.0, func() -> void: pass)  # NO_TRANSLATE
	var box := _needs["box"] as VBoxContainer
	box.add_theme_constant_override("separation", 10)
	var title := _label("THIS LOBBY NEEDS MODS", UITheme.FONT_LG, UITheme.TEXT, true)
	title.name = "Title"
	box.add_child(title)
	box.add_child(_hline())
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(660, 400)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var list := VBoxContainer.new()
	list.name = "NeedsList"
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	scroll.add_child(list)
	var warn := _label(NEEDS_CODE_NOTE, UITheme.FONT_SM, UITheme.WARN, false, true)
	warn.name = "CodeNote"
	warn.custom_minimum_size = Vector2(640, 0)
	box.add_child(warn)
	var restarting := _label(RESTART_NOTE_LOADING, UITheme.FONT_MD, UITheme.TEXT, true)
	restarting.name = "RestartNote"
	restarting.visible = false
	box.add_child(restarting)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	for entry: Array in [["Close", "CLOSE", _close_needs, false], ["DropExtra", "TURN OFF THESE AND RESTART", _needs_drop_extra, false],
			["SubscribeAll", "SUBSCRIBE & DOWNLOAD ALL", _needs_subscribe, true], ["RejoinButton", REJOIN_LIVE, _needs_rejoin, true]]:
		var b := _button(String(entry[1]), UITheme.FONT_SM, bool(entry[3]))
		b.name = String(entry[0])
		b.custom_minimum_size = Vector2(120, 40)
		b.pressed.connect(entry[2])
		row.add_child(b)
	UITheme.apply_tree(_needs["dim"])


## Where each mod the host runs stands on this PC right now:
## {missing, wrong_version, turn_on}, rows as [method HoodMods.compare] gives.
func needs_state() -> Dictionary:
	var out := {"missing": [], "wrong_version": [], "turn_on": []}
	var loader := HoodMods.loader()
	var running := {}
	for row: Dictionary in HoodMods.parse_fingerprint(HoodMods.fingerprint()):
		running[row["id"]] = row["version"]
	for want: Dictionary in _needs_wanted:
		var id := String(want["id"])
		if String(running.get(id, "")) == String(want["version"]):
			continue
		var have: Dictionary = loader.call(&"mod", id) if loader != null else {}
		var row := want.duplicate()
		row.erase("mine")
		if have.is_empty() or (String(have.get("error", "")) != "" and not bool(have.get("mounted", false))):
			(out["missing"] as Array).append(row)
		elif String(have["version"]) != String(want["version"]):
			row["mine"] = String(have["version"])
			row["folder_copy"] = String(have.get("source", "")) != "workshop"
			(out["wrong_version"] as Array).append(row)
		else:
			row["runs_code"] = bool(have.get("runs_code", false))
			(out["turn_on"] as Array).append(row)
	return out


func _needs_caption(list: Control, text: String) -> void:
	list.add_child(_label(text, UITheme.FONT_SM, UITheme.TEXT_MUTED, true))


## One row: what Steam calls the item, else the name of this PC's own copy
## of the mod, else its id (never a name the host sent), a line under it, the
## Runs code mark, and a download bar for Workshop items.
func _needs_row(list: Control, row: Dictionary, line: String, color: Color, with_bar: bool) -> void:
	var shop := _workshop()
	var ws := int(row.get("workshop_id", 0))
	var info: Dictionary = shop.details(ws) if shop != null and ws > 0 else {}
	var card := PanelContainer.new()
	card.name = "Need_" + String(row["id"])
	card.add_theme_stylebox_override("panel", _list_card_style(false))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	card.add_child(h)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 0)
	h.add_child(col)
	var title := String(info.get("title", ""))
	var loader := HoodMods.loader()
	if title == "" and loader != null:
		title = String((loader.call(&"mod", String(row["id"])) as Dictionary).get("name", ""))
	var head := "%s  %s" % [title if title != "" else String(row["id"]), String(row["version"])]
	if String(info.get("author", "")) != "":
		head += "  ·  " + String(info["author"])
	var name_label := _mod_label(head, UITheme.FONT_MD, UITheme.TEXT, true)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(name_label)
	if line != "":
		col.add_child(_label(line, UITheme.FONT_SM, color, false, true))
	var code := bool(row.get("runs_code", bool(info.get("runs_code", true)) if ws > 0 else true))
	if code and row.has("version"):
		h.add_child(_badge("Runs code", UITheme.WARN))
	# A host's mod that patches the game or replaces its scripts: this PC's own
	# copy says so, else the Workshop item's tag.
	var mine: Dictionary = loader.call(&"mod", String(row["id"])) if loader != null else {}
	var patches := bool(mine.get("has_patches", false)) or bool(mine.get("replaces_code", false)) if not mine.is_empty() \
		else bool(info.get("patches", false))
	if patches and row.has("version") and bool(row.get("runs_code", true)):
		h.add_child(_badge(BADGE_PATCHES, UITheme.WARN))
	if with_bar and ws > 0:
		var bar := ProgressBar.new()
		bar.custom_minimum_size = Vector2(120, 14)
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.max_value = 1.0
		bar.show_percentage = false
		bar.value = maxf(shop.progress(ws), 0.0) if shop != null else 0.0
		h.add_child(bar)
		_needs_bars[ws] = bar
	list.add_child(card)


func _fill_needs() -> void:
	if _needs.is_empty() or _needs_wanted.is_empty() and _needs_extra.is_empty():
		return
	var list := (_needs["dim"] as Control).find_child("NeedsList", true, false) as Control
	for child: Node in list.get_children():
		list.remove_child(child)
		child.queue_free()
	_needs_bars.clear()
	var loader := HoodMods.loader()
	var state := needs_state()
	var get_ws: Array = []
	var by_hand: Array = []
	for row: Dictionary in state["missing"]:
		if int(row.get("workshop_id", 0)) > 0:
			get_ws.append(row)
		else:
			by_hand.append(row)
	var can_subscribe := false
	if not get_ws.is_empty():
		_needs_caption(list, "GET THESE")
		for row: Dictionary in get_ws:
			var blocked := String(loader.call(&"blocked_reason", String(row["id"]), int(row["workshop_id"]))) if loader != null else ""
			if blocked != "":
				_needs_row(list, row, "Blocked by the game: %s" % blocked.strip_edges(), UITheme.ERROR, false)
			elif _workshop() != null and _workshop().unavailable(int(row["workshop_id"])):
				_needs_row(list, row, NOT_ON_WORKSHOP, UITheme.WARN, false)
			else:
				can_subscribe = can_subscribe or _steam()
				_needs_row(list, row, "", UITheme.TEXT_DIM, true)
	if not by_hand.is_empty():
		_needs_caption(list, "INSTALL BY HAND")
		for row: Dictionary in by_hand:
			_needs_row(list, row, BY_HAND, UITheme.TEXT_DIM, false)
	if not (state["wrong_version"] as Array).is_empty():
		_needs_caption(list, "WRONG VERSION")
		for row: Dictionary in state["wrong_version"]:
			var on_workshop := int(row.get("workshop_id", 0)) > 0 and not bool(row.get("folder_copy", false)) \
				and not (_workshop() != null and _workshop().unavailable(int(row.get("workshop_id", 0))))
			can_subscribe = can_subscribe or (on_workshop and _steam())
			_needs_row(list, row, (atr(VERSION_LINE) % [String(row["mine"]), String(row["version"])]) + " "
				+ atr(UPDATE_WORKSHOP if on_workshop else REPLACE_FOLDER), UITheme.WARN, on_workshop)
	if not (state["turn_on"] as Array).is_empty():
		_needs_caption(list, "TURNED ON FOR YOU")
		for row: Dictionary in state["turn_on"]:
			_needs_row(list, row, "", UITheme.TEXT_DIM, false)
	if not _needs_extra.is_empty():
		_needs_caption(list, "THE HOST DOES NOT RUN THESE")
		for row: Dictionary in _needs_extra:
			_needs_row(list, {"id": row["id"], "version": row["version"], "runs_code": false}, "", UITheme.TEXT_DIM, false)
	UITheme.apply_tree(list)
	var ready := (state["missing"] as Array).is_empty() and (state["wrong_version"] as Array).is_empty()
	((_needs["dim"] as Control).find_child("SubscribeAll", true, false) as Control).visible = can_subscribe
	var rejoin := (_needs["dim"] as Control).find_child("RejoinButton", true, false) as Button
	rejoin.disabled = not ready
	rejoin.text = REJOIN_RESTART if rejoin_needs_restart(state) else REJOIN_LIVE
	((_needs["dim"] as Control).find_child("DropExtra", true, false) as Control).visible = not _needs_extra.is_empty() and not ready
	((_needs["dim"] as Control).find_child("CodeNote", true, false) as Control).visible = \
		not get_ws.is_empty() or not (state["turn_on"] as Array).is_empty() or not (state["wrong_version"] as Array).is_empty()
	if _needs_auto and ready and needs_showing():
		# Every download is in: on with them, and back into the session.
		_needs_auto = false
		_needs_rejoin.call_deferred(true)


## The player's click: subscribe to and download every Workshop item listed.
func _needs_subscribe() -> void:
	var shop := _workshop()
	var loader := HoodMods.loader()
	if shop == null or loader == null:
		return
	var state := needs_state()
	for row: Dictionary in (state["missing"] as Array) + (state["wrong_version"] as Array):
		var ws := int(row.get("workshop_id", 0))
		if ws > 0 and String(loader.call(&"blocked_reason", String(row["id"]), ws)) == "" and not shop.unavailable(ws):
			shop.subscribe(ws)
	# Once they are all in: on, and back into the session ([method _fill_needs]).
	_needs_auto = true
	_fill_needs()


## Turns the host's mods on and this player's extra ones off, then goes back
## into the session: right away when every one of them could switch while the
## game runs, else with a restart (the note first). [param auto]: after the
## downloads, not a click; a start that is such a restart already does not
## restart again ([method auto_restart_allowed]). Mods that run code are
## confirmed first: they never turn on by themselves.
func _needs_rejoin(auto: bool = false) -> void:
	var loader := HoodMods.loader()
	if loader == null:
		return
	var state := needs_state()
	if not (state["missing"] as Array).is_empty() or not (state["wrong_version"] as Array).is_empty():
		return
	var unconfirmed: PackedStringArray = []
	for row: Dictionary in state["turn_on"]:
		var own: Dictionary = loader.call(&"mod", String(row["id"]))
		if asks_first(own):
			unconfirmed.append(consent_line(own))
	var go := func() -> void:
		for row: Dictionary in state["turn_on"]:
			loader.call(&"grant_consent", String(row["id"]))
			switch_mod(String(row["id"]), true)
		for row: Dictionary in _needs_extra:
			switch_mod(String(row["id"]), false)
		if running_matches():
			print("[Mods] the host's mods are on: rejoining without a restart")  # NO_TRANSLATE
			rejoin_action.call(_needs_join)
		elif auto and not auto_restart_allowed(start_args):
			# This start came from such a restart and still does not match: no loop.
			print("[Mods] still not matching after a restart: not restarting again")  # NO_TRANSLATE
			_fill_needs()
		else:
			_restart_with_note(_needs_join)
	if unconfirmed.is_empty():
		go.call()
	else:
		_ask_consent(CONSENT_TITLE, atr(CONSENT_TEXT) + "\n\n" + "\n".join(unconfirmed), go)


## Turning on the host's mods in [param state] ([method needs_state]) and
## off this player's extra ones takes a restart: one of them can't switch
## while the game runs ([code]HoodModLoader.restart_reason[/code]). Mods
## still to download are not known yet: the button is set again once they are in.
func rejoin_needs_restart(state: Dictionary) -> bool:
	var loader := HoodMods.loader()
	if loader == null:
		return false
	for row: Dictionary in state.get("turn_on", []):
		if String(loader.call(&"restart_reason", String(row["id"]), true)) != "":
			return true
	for row: Dictionary in _needs_extra:
		if String(loader.call(&"restart_reason", String(row["id"]), false)) != "":
			return true
	return false


## The gameplay mods running now are exactly the host's ([method show_needs]):
## the join can go on without a restart.
func running_matches() -> bool:
	var state := needs_state()
	if not ((state["missing"] as Array).is_empty() and (state["wrong_version"] as Array).is_empty()
			and (state["turn_on"] as Array).is_empty()):
		return false
	var running := {}
	for row: Dictionary in HoodMods.parse_fingerprint(HoodMods.fingerprint()):
		running[row["id"]] = true
	for row: Dictionary in _needs_extra:
		if running.has(String(row["id"])):
			return false
	return true


## "Restarting to load the mods…" on the card, then the restart.
func _restart_with_note(join: Dictionary) -> void:
	if not _needs.is_empty():
		var note := (_needs["dim"] as Control).find_child("RestartNote", true, false) as Label
		if note != null:
			note.visible = true
		for button: String in ["Close", "DropExtra", "SubscribeAll", "RejoinButton"]:
			var b := (_needs["dim"] as Control).find_child(button, true, false) as Button
			if b != null:
				b.disabled = true
	print("[Mods] restarting to load the host's mods")  # NO_TRANSLATE
	# Counted from the first frame that shows the note: a slow frame right
	# after the click must not eat into the time to read it.
	await get_tree().process_frame
	get_tree().create_timer(RESTART_NOTE_SECONDS, true, false, true).timeout.connect(func() -> void:
		restart_action.call(join))


func _needs_drop_extra() -> void:
	var loader := HoodMods.loader()
	if loader == null:
		return
	for row: Dictionary in _needs_extra:
		switch_mod(String(row["id"]), false)
	if bool(loader.call(&"needs_restart")):
		restart_action.call({})
	else:
		_needs_extra = []
		_fill_needs()


func _close_needs() -> void:
	if not _needs.is_empty():
		(_needs["dim"] as Control).visible = false


## Controller B closes the card on top first.
func pad_back() -> bool:
	if super():
		return true
	for card: Dictionary in [_needs, _publish, _settings]:
		if not card.is_empty() and (card["dim"] as Control).visible:
			if is_same(card, _publish):
				_close_publish()
			else:
				(card["dim"] as Control).visible = false
			return true
	return false


func _process(delta: float) -> void:
	super._process(delta)
	if not is_open:
		return
	_poll -= delta
	if _poll > 0.0:
		return
	_poll = POLL_SECONDS
	var shop := _workshop()
	if shop == null or not shop.available():
		return
	for id: String in _rows:
		var entry: Dictionary = _rows[id]
		var bar := entry["bar"] as ProgressBar
		var p := shop.progress(int(entry["workshop_id"])) if String(entry["source"]) == "workshop" else -1.0
		bar.visible = p >= 0.0 and p < 1.0
		bar.value = maxf(p, 0.0)
	for ws: int in _needs_bars:
		var bar := _needs_bars[ws] as ProgressBar
		if is_instance_valid(bar):
			bar.value = maxf(shop.progress(ws), 0.0)
	if not _publish.is_empty() and shop.publishing():
		(_publish_node("UploadBar") as ProgressBar).value = maxf(shop.upload_progress(), 0.0)


## The box on a tag chip's left: an outline while off, filled with a tick
## while on.
class TagTick extends Control:
	## Left padding of the chip's text: room for the box.
	const ROOM := 32
	var chip: Button

	func _draw() -> void:
		var u := 12.0
		var at := Vector2(12.0, (size.y - u) * 0.5).round()
		var box := Rect2(at, Vector2(u, u))
		if chip != null and chip.button_pressed:
			draw_rect(box, UITheme.ACCENT_BRIGHT)
			draw_polyline(PackedVector2Array([at + Vector2(2.5, 6.2), at + Vector2(5.0, 8.8), at + Vector2(9.6, 3.2)]),
				UITheme.ACCENT_INK, 2.0, true)
		else:
			draw_rect(box, UITheme.TEXT_MUTED, false, 1.0)


## Up / down for the load order: a small drawn triangle.
class ArrowButton extends JuicyButton:
	var down := false

	func _draw() -> void:
		var c := size * 0.5
		var u := minf(size.x, size.y) * 0.26
		var s := 1.0 if down else -1.0
		var tone := UITheme.TEXT_MUTED if disabled else UITheme.TEXT
		draw_colored_polygon(PackedVector2Array([c + Vector2(-u, -u * 0.7 * s), c + Vector2(u, -u * 0.7 * s),
			c + Vector2(0, u * 0.8 * s)]), tone)
