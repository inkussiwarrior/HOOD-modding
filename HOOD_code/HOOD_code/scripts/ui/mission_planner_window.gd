class_name MissionPlannerWindow
extends HubWindow

## Mission Planner on the HQ computer. Full screen, in the game-window look
## ([HubWindow]).
##
##   hub: big tiles in a row ([HubTile]). Each shows a picture of its
##     subject masked into the top, a large glyph in the middle and the name
##     under it, no description line. Clicking one opens that page full
##     screen. No page sells gear: guns, rounds and tools come from the arms
##     dealer at the black market on Tower Row (a mission card's ORDER GEAR
##     says so, [method open_gear_for]).
##     QUESTS        the tile on the left that previews the open
##                   objectives where a picture would be; its page is the
##                   Quests list ([QuestListView]) with the track pins.
##     MISSIONS      a mission select: every mission (heists and the rest) in
##                   one scrolling list on the left, each with its kind icon,
##                   the picked one opened in place; its picture fills the
##                   screen with the name and numbers centre bottom.
##     REAL ESTATE   the same live map with property pins; listings on the right.
##     UPGRADES      the perk tree ([Heists] perks) on a full-screen card.
##   top bar: BACK (while a page is open), the page title, the family BANK,
##     the Kastel RANK, the clock and the close button. Esc steps back to the
##     hub first, then closes.
##
## All state lives in the autoloads; this window only reads and sends requests.

const Catalog := preload("res://scripts/heists/heist_catalog.gd")
const Perks := preload("res://scripts/heists/perk_catalog.gd")

const DXRK_RED := Color("e2393f")
const NEWS_BLUE := Color("8eb4e8")
const NEWS_YELLOW := Color("e9c75b")
const PIN := 12.0

const APP_PERKS := &"perks"
const APP_ESTATE := &"realestate"
const APP_NEWS := &"newzworld"
const APP_HEIST := &"heist"
const APP_QUESTS := &"quests"
## Hub tiles, left to right, all the same width (none sets a `ratio`, so the
## row's [constant Control.SIZE_EXPAND_FILL] shares it out evenly).
## No row has a `hint`: a tile shows its glyph and name only (a shut one
## still shows its [LOCKED] tag and reason), and an open page's top bar its
## title only.
## glyph: the big icon ([method HubTile.paint_glyph]);
## picture: file name under [constant HubWindow.PICTURE_PATH] ("" for none);
## unlock: the [UnlockCatalog] id that shuts the tile until the story opens it.
const APPS: Array[Dictionary] = [
	{"id": APP_QUESTS, "label": "QUESTS", "glyph": &"quests", "picture": ""},
	{"id": APP_HEIST, "label": "MISSIONS", "glyph": &"crosshair", "picture": "plan_heist",
		"unlock": UnlockCatalog.PLANNER_HEISTS},
	{"id": APP_ESTATE, "label": "REAL ESTATE", "glyph": &"buildings", "picture": "real_estate",
		"unlock": UnlockCatalog.PLANNER_REAL_ESTATE},
	{"id": APP_PERKS, "label": "UPGRADES", "glyph": &"perks", "picture": "upgrades",
		"unlock": UnlockCatalog.PLANNER_UPGRADES},
]
## Pages that fill the whole screen with a 3D view and keep their controls in
## a see-through side panel. The rest sit on a full-screen card.
const IMMERSIVE: Array[StringName] = [APP_HEIST, APP_ESTATE]
## A mission card's ORDER GEAR window: the picture of the black market
## (tools/estate_pictures.tscn `--only=black_market`).
const BLACK_MARKET_PICTURE := "res://assets/UI/Heists/black_market.png"

const ESTATE_TABS: Array[Array] = [
	[&"flats", "FLATS"], [&"buildings", "BUILDINGS"], [&"garages", "GARAGES"], [&"shops", "SHOPS"],
]
## Real Estate tab -> listing kind it shows (HQ shows on FLATS).
const ESTATE_TAB_KIND: Dictionary = {&"flats": &"flat", &"buildings": &"building", &"garages": &"garage"}


## The objectives list over the planner ([method _build_tracker]).
const TRACKER_SCENE := "res://scenes/ui/quest_tracker.tscn"
const TRACKER_W := 268.0
## QUESTS page: width of the centred list.
const QUESTS_W := 980.0
## QUESTS tile: entries its preview lists before "+N more".
const QUEST_PREVIEW_MAX := 4

var _bank_label: Label
var _rank_label: Label
var _rank_bar: ProgressBar
var _clock_label: Label
var _day_label: Label
var _confirm: Control
var _confirm_title: Label
var _confirm_body: Label
var _confirm_ok: Button
var _confirm_picture: TextureRect
## The listing the open SELL confirm is about (its quote fills the card in,
## [method _on_sale_quoted]), or &"".
var _sell_pending: StringName = &""
## Non-perk confirms (real estate BUY) run this instead of the perk unlock.
var _confirm_action: Callable
var _perk_pending: StringName = &""
var _tracker: Control

# QUESTS
var _quest_list: QuestListView
var _quest_footer: Label
## The QUESTS tile's live objectives ([method _refresh_quest_preview]).
var _quest_preview: VBoxContainer

## Subclasses ([StoreManagerWindow]) rebrand the same planner in _init().
var bank_caption := "KASTEL BANK"

# UPGRADES (perks)
var _perk_view: PerkTreeView
var _perk_summary: Label

# REAL ESTATE
var _map: HeistMapView
var _pins: Control
var _estate_list: VBoxContainer
var _estate_selected: StringName = &""
var _estate_tab: StringName = &"flats"
var _estate_tab_buttons: Dictionary = {} ## tab id -> Button
var _estate_summary: Label
var _estate_pictures: Dictionary = {} ## path -> Texture2D (null = missing)
## Pictures asked of a loader thread and not collected yet: path -> true.
var _picture_requests: Dictionary = {}
## Pictures waiting for their turn on the loader thread.
var _picture_queue: Array[String] = []
var _map_dragging := false

# MISSIONS
## Row `kind` -> the [method HubTile.paint_glyph] glyph in its card's icon box.
## A row with no `kind` is a heist; an unknown kind gets the pistol.
const KIND_HEIST := &"heist"
const KIND_GLYPHS: Dictionary = {
	&"heist": &"bag", &"vehicle": &"truck", &"combat": &"pistol", &"defuse": &"bomb",
}
## Side of the corner-outlined icon box on a mission card.
const KIND_BOX := 38.0
## Width of the mission list on the left.
const HEIST_LIST_W := 400.0
## Room round each card for its hover brackets inside the scroll clip.
const HEIST_CARD_PAD := 8.0
## Seconds a card takes to open or fold.
const HEIST_REVEAL_SECONDS := 0.24
## Seconds the picture takes to cross-fade.
const HEIST_FADE_SECONDS := 0.45
## A new picture settles from this zoom over [constant HEIST_DRIFT_SECONDS].
const HEIST_DRIFT_ZOOM := 1.05
const HEIST_DRIFT_SECONDS := 9.0

var _heist_list: VBoxContainer
var _heist_scroll: ScrollContainer
var _heist_status: Label
var _heist_selected: StringName = &""
## Mission id -> how open its card is, 0..1 ([method _tick_heist_reveal]).
var _heist_reveal: Dictionary = {}
## What the cards were last built from ([method _heist_signature]).
var _heist_sig := ""
## Seconds left to keep the opening card scrolled into view.
var _heist_follow := 0.0
## The mission picture behind the list ([PictureDrift]).
var _heist_drift: PictureDrift
var _heist_pic_id: StringName = &""
var _heist_marquee: Control
var _heist_marquee_id: StringName = &""
var _heist_m_hood: Label
var _heist_m_name: Label
var _heist_m_stats: HBoxContainer
static var _spaced_fonts: Dictionary = {} ## glyph spacing -> FontVariation
## Extra rows mixed in with the catalog's. Smoke tests and captures only
## (stand-in missions of every kind); always empty in play.
static var stub_rows: Array[Dictionary] = []
## Seed of this game session's MISSIONS order ([method mission_rows]), drawn
## on first use: the list keeps its order while the game runs.
static var list_seed := 0
static var _mixed_rows: Array[Dictionary] = []
static var _mixed_key := ""

# news (the store manager's news page)
var _news_box: VBoxContainer


# --------------------------------------------------------------------------
# Build
# --------------------------------------------------------------------------

func _init() -> void:
	hub_title = "MISSION PLANNER"
	os_tagline = "KASTEL  ·  family business, done quiet."


func _on_ready_configured() -> void:
	super._on_ready_configured()
	if window_id == &"mission_planner":
		_build_tracker()
	_build_quest_preview()
	_build_confirm()
	UITheme.apply_tree(_confirm)


## The HUD's objectives list, its own copy over the planner (`quest_tracker.gd`
## `host_window`): same rows, same look, live. Under the confirm cards.
func _build_tracker() -> void:
	_tracker = (load(TRACKER_SCENE) as PackedScene).instantiate() as Control
	_tracker.set(&"host_window", window_id)
	_tracker.name = "QuestTracker"
	_desk.add_child(_tracker)
	_tracker.visibility_changed.connect(_place_tracker)
	_place_tracker()


## Where the objectives list sits on the open page, clear of its content: a
## column on the left that card pages step aside for, top-right over the
## MISSIONS picture (its list is on the left), top-left over the REAL ESTATE
## map (its listings are on the right). Not drawn on the hub (the QUESTS tile
## previews the rows) or on the QUESTS page.
func _place_tracker() -> void:
	if _tracker == null:
		return
	# The hub's QUESTS tile and its page show the same rows already.
	_tracker.set(&"host_hidden", _current_app == &"" or _current_app == APP_QUESTS)
	var panel := _tracker.get_node(^"Panel") as Control
	var right := _current_app == APP_HEIST
	var column := not _is_immersive(_current_app)
	var top := TOP_BAR_H + (EDGE if column else EDGE * 0.6)
	panel.anchor_left = 1.0 if right else 0.0
	panel.anchor_right = panel.anchor_left
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN if right else Control.GROW_DIRECTION_END
	panel.offset_left = -EDGE - TRACKER_W if right else EDGE
	panel.offset_right = -EDGE if right else EDGE + TRACKER_W
	panel.offset_top = top
	panel.offset_bottom = top
	var reserve := int(EDGE) + (int(TRACKER_W + EDGE) if _tracker.visible else 0)
	var margins: Array[Control] = [_hub]
	for id: StringName in _apps:
		if not _is_immersive(id):
			margins.append(_apps[id] as Control)
	for margin: Control in margins:
		if margin is MarginContainer:
			margin.add_theme_constant_override("margin_left", reserve)


## The planner's objectives list (null on the store manager).
func tracker() -> Control:
	return _tracker


func _show_hub(animate: bool) -> void:
	super._show_hub(animate)
	_place_tracker()


## KASTEL BANK, RANK and the clock on the right of the top bar.
func _build_top_stats(row: HBoxContainer) -> void:
	var bank := _stat_block(row, bank_caption)
	_bank_label = _label("", 34, UITheme.MONEY, true)
	_bank_label.name = "BankAmount"
	bank.add_child(_bank_label)
	row.add_child(_bar_divider())

	var rank := _stat_block(row, "RANK")
	_rank_label = _label("", 24, UITheme.TEXT, true)
	_rank_label.name = "RankLabel"
	rank.add_child(_rank_label)
	_rank_bar = ProgressBar.new()
	_rank_bar.name = "RankBar"
	_rank_bar.custom_minimum_size = Vector2(170, 5)
	_rank_bar.show_percentage = false
	_rank_bar.max_value = 100.0
	_rank_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rank_bar.add_theme_stylebox_override("background", UITheme.flat(Color(1, 1, 1, 0.08), Color(0, 0, 0, 0), 0, 0))
	_rank_bar.add_theme_stylebox_override("fill", UITheme.flat(UITheme.ACCENT, Color(0, 0, 0, 0), 0, 0))
	rank.add_child(_rank_bar)
	row.add_child(_bar_divider())

	var clock := _stat_block(row, "DAY")
	_day_label = clock.get_child(0) as Label
	_clock_label = _label("", 24, UITheme.TEXT, true)
	clock.add_child(_clock_label)


## Hub tiles in order. Rows: {id, label, glyph, picture, unlock}.
func _app_list() -> Array[Dictionary]:
	return APPS


func _is_immersive(id: StringName) -> bool:
	return IMMERSIVE.has(id)


## The tile row's `unlock` id ([Unlocks]); rows without one never shut.
func _tile_lock_reason(id: StringName) -> String:
	var unlock := StringName(_app_row(id).get("unlock", &""))
	if unlock == &"" or Unlocks == null:
		return ""
	return Unlocks.lock_reason(unlock)


func _on_unlocks_changed() -> void:
	if is_open:
		refresh_tile_locks(true)
		# A rank just opened a job (or the dev unlock): its card and place move.
		if app_open(APP_HEIST):
			_refresh_heist()


func _build_app_body(id: StringName) -> Control:
	match id:
		APP_PERKS:
			return _build_perks()
		APP_ESTATE:
			return _build_estate()
		APP_HEIST:
			return _build_heist()
		APP_NEWS:
			return _build_news()
		APP_QUESTS:
			return _build_quests()
	return null


func _build_confirm() -> void:
	var parts := _build_confirm_card(_confirm_go, _close_confirm)
	_confirm = parts["dim"]
	_confirm_title = parts["title"]
	_confirm_body = parts["body"]
	_confirm_ok = parts["ok"]
	_confirm_picture = parts["picture"]
	_confirm_title.text = "UNLOCK PERK"
	_confirm_ok.text = "UNLOCK"


# --------------------------------------------------------------------------
# QUESTS
# --------------------------------------------------------------------------

## The character sheet's Quests list full screen: one card per entry in a
## centred column, the pin hint in the footer. Its own page, so BACK, Esc and
## the pad's B step back to the hub.
func _build_quests() -> Control:
	var page := VBoxContainer.new()
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 10)
	var scroll := ScrollContainer.new()
	scroll.name = "QuestScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(scroll)
	var column := HBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(column)
	_quest_list = QuestListView.new()
	_quest_list.name = "QuestList"
	_quest_list.custom_minimum_size = Vector2(QUESTS_W, 0)
	_quest_list.title_size = UITheme.FONT_LG
	_quest_list.text_size = UITheme.FONT_MD
	_quest_list.pin_size = 36.0
	_quest_list.block_gap = 2.0
	_quest_list.card_style = _quest_card_style()
	_quest_list.hint_changed.connect(_on_quest_hint)
	column.add_child(_quest_list)
	# Keeps its height while the hint comes and goes, so the list never jumps.
	var foot := VBoxContainer.new()
	foot.name = "QuestFooter"
	foot.custom_minimum_size = Vector2(0, 26)
	page.add_child(foot)
	_quest_footer = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM)
	_quest_footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_quest_footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(_quest_footer)
	InputHints.show_in(_quest_footer, "")
	return page


func _quest_card_style() -> UIFrameBox:
	var sb := _list_card_style(false)
	sb.content_margin_left = 18
	sb.content_margin_right = 14
	sb.content_margin_top = 14
	sb.content_margin_bottom = 16
	return sb


func _on_quest_hint(text: String) -> void:
	if _quest_footer != null:
		InputHints.show_in(_quest_footer, text)


## The QUESTS page's list (null on the store manager).
func quest_list() -> QuestListView:
	return _quest_list


## The QUESTS page's footer label (its keys draw beside it, [method InputHints.show_in]).
func quest_footer() -> Label:
	return _quest_footer


func _build_quest_preview() -> void:
	var button := tile(APP_QUESTS) as HubTile
	if button == null:
		return
	_quest_preview = VBoxContainer.new()
	_quest_preview.name = "QuestPreview"
	_quest_preview.add_theme_constant_override("separation", 12)
	button.preview = _quest_preview
	var refresh := func(_a: Variant = null) -> void:
		if is_open:
			_refresh_quest_preview()
	QuestLog.quests_changed.connect(refresh)
	QuestLog.tracking_changed.connect(refresh)
	for pair: Array in [[Gangs, "gangs_changed"], [Turf, "turf_changed"], [Stores, "stores_changed"]]:
		var obj: Object = pair[0]
		if obj != null and obj.has_signal(pair[1]):
			obj.connect(pair[1], refresh)
	_refresh_quest_preview()


## The tile's short copy of the HUD tracker: each entry's title and its open
## step, tracked ones first, untracked ones faded like on the page.
func _refresh_quest_preview() -> void:
	if _quest_preview == null:
		return
	for child: Node in _quest_preview.get_children():
		_quest_preview.remove_child(child)
		child.queue_free()
	var quests := QuestLog.tracker_quests()
	if quests.is_empty():
		var none := _label("Nothing on the books.", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
		_quest_preview.add_child(none)
		return
	var ordered: Array[Dictionary] = []
	for tracked: bool in [true, false]:
		for quest: Dictionary in quests:
			if bool(quest.get("tracked", true)) == tracked:
				ordered.append(quest)
	for i in mini(ordered.size(), QUEST_PREVIEW_MAX):
		var quest := ordered[i]
		var entry := VBoxContainer.new()
		entry.add_theme_constant_override("separation", 2)
		entry.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if not bool(quest.get("tracked", true)):
			entry.modulate.a = QuestListView.UNTRACKED_ALPHA
		var title := _label(String(quest.get("title", "")), UITheme.FONT_MD, UITheme.ACCENT, true)
		title.name = "Title"
		# A long name wraps to a second line (a size smaller if it must), never "…".
		UITheme.fit_lines(title, 2)
		entry.add_child(title)
		var step := _open_step(quest)
		if not step.is_empty():
			var line := _label("•  %s" % step, UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
			line.max_lines_visible = 2
			entry.add_child(line)
		_quest_preview.add_child(entry)
	var more := ordered.size() - QUEST_PREVIEW_MAX
	if more > 0:
		_quest_preview.add_child(_label("+%d more" % more, UITheme.FONT_SM, UITheme.TEXT_MUTED, true))


## The first step still open in [param quest], as the HUD tracker words it.
static func _open_step(quest: Dictionary) -> String:
	for entry: Variant in quest.get("objectives", []):
		var row := entry as Dictionary
		if row == null:
			return str(entry)
		if not bool(row.get("done", false)):
			return String(row.get("text", ""))
	return ""


## The QUESTS tile's preview box (null on the store manager).
func quest_preview() -> Control:
	return _quest_preview


# --------------------------------------------------------------------------
# UPGRADES (perks)
# --------------------------------------------------------------------------

func _build_perks() -> Control:
	var page := VBoxContainer.new()
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 10)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	page.add_child(head)
	var titles := VBoxContainer.new()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.add_theme_constant_override("separation", -2)
	titles.add_child(_label("PERKS", UITheme.FONT_LG, UITheme.TEXT, true))
	titles.add_child(_label("Pay from the family bank to unlock gear and bonuses.", UITheme.FONT_SM, UITheme.TEXT_DIM))
	head.add_child(titles)
	_perk_summary = _label("", UITheme.FONT_MD, UITheme.TEXT, true)
	_perk_summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_perk_summary.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_perk_summary)
	var frame := PanelContainer.new()
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.add_theme_stylebox_override("panel", UITheme.flat(UITheme.BG, UITheme.BORDER, 1, 1, UITheme.RADIUS_WINDOW, false))
	page.add_child(frame)
	_perk_view = PerkTreeView.new()
	_perk_view.name = "PerkTree"
	_perk_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_perk_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_perk_view.perk_pressed.connect(_on_perk_pressed)
	frame.add_child(_perk_view)
	page.add_child(InputHints.key_line("[DRAG] Pan  [WHEEL] Zoom  [LMB] Buy", UITheme.FONT_SM, UITheme.TEXT_MUTED))
	return page


func _refresh_perks() -> void:
	if _perk_view != null:
		_perk_view.refresh()
	if _perk_summary != null and Heists != null:
		var time_pct := roundi(Heists.perk_bonus(Perks.KIND_TIME) * 100.0)
		var profit_pct := roundi(Heists.perk_bonus(Perks.KIND_PROFIT) * 100.0)
		_perk_summary.text = "Heist time  +%d%%     Profit  +%d%%" % [time_pct, profit_pct]


func _on_perk_pressed(id: StringName) -> void:
	if Heists == null:
		return
	if Heists.perk_unlocked(id):
		Sfx.play_ui(&"ui_click", -14.0)
		return
	var why := Heists.perk_blocker(id)
	if not why.is_empty():
		UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)
		Sfx.play_ui(&"ui_click", -14.0)
		return
	var row := Perks.perk(id)
	_perk_pending = id
	_confirm_action = Callable()
	_confirm_ok.text = "UNLOCK"
	_confirm_title.text = "UNLOCK PERK"
	_confirm_body.text = "Unlock %s for %s?\n%s" % [
		String(row.get("name", "this perk")), GameState.format_money(Perks.price(id)), String(row.get("blurb", ""))]
	_show_confirm()


func _confirm_perk() -> void:
	var id := _perk_pending
	_close_confirm()
	if id == &"" or Heists == null:
		return
	var why := Heists.perk_blocker(id)
	if not why.is_empty():
		UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)
		return
	Heists.request_unlock_perk(id)
	Sfx.play_ui(&"money", -12.0)


func _confirm_go() -> void:
	if not _confirm_action.is_valid():
		_confirm_perk()
		return
	var action := _confirm_action
	_close_confirm()
	action.call()
	Sfx.play_ui(&"money", -12.0)


func _show_confirm() -> void:
	_show_confirm_card(_confirm)


func _close_confirm() -> void:
	_perk_pending = &""
	_sell_pending = &""
	_confirm_action = Callable()
	if _confirm_ok != null:
		_confirm_ok.disabled = false
	if _confirm_picture != null:
		_confirm_picture.visible = false
	if _confirm != null:
		_confirm.visible = false


# --------------------------------------------------------------------------
# REAL ESTATE
# --------------------------------------------------------------------------

## The live map fills the screen; the tabs and listings sit in the side panel.
func _build_estate() -> Control:
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var stack := Control.new()
	stack.clip_contents = true
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.add_child(stack)
	_map = HeistMapView.new()
	_map.name = "MapView"
	_map.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_map.gui_input.connect(_on_map_gui_input)
	stack.add_child(_map)
	_pins = Control.new()
	_pins.name = "Pins"
	_pins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pins.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pins.draw.connect(_draw_pins)
	stack.add_child(_pins)
	_view_hint(page, "[DRAG] Pan  [WHEEL] Zoom  [LMB] Pick")

	var side := _side_panel(page)
	side.add_child(_label("PROPERTIES", UITheme.FONT_LG, UITheme.TEXT, true))
	side.add_child(_tab_row(ESTATE_TABS, _set_estate_tab, _estate_tab_buttons))
	_estate_summary = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
	side.add_child(_estate_summary)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.add_child(scroll)
	_estate_list = VBoxContainer.new()
	_estate_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_estate_list.add_theme_constant_override("separation", 8)
	scroll.add_child(_estate_list)
	return page


func _refresh_estate() -> void:
	if _estate_list == null:
		return
	_light_tabs(_estate_tab_buttons, _estate_tab)
	if _estate_summary != null:
		_estate_summary.text = "Turf %d / %d districts  ·  Protection %s / hour" % [
			Turf.held_districts(), TurfCatalog.districts().size(),
			GameState.format_money(Turf.hourly_income())]
	for child: Node in _estate_list.get_children():
		_estate_list.remove_child(child)
		child.queue_free()
	for row: Dictionary in _estate_rows():
		_estate_list.add_child(_estate_card(row))
	UITheme.apply_tree(_estate_list)
	if _pins != null:
		_pins.queue_redraw()


func _set_estate_tab(tab: StringName) -> void:
	if _estate_tab == tab:
		_light_tabs(_estate_tab_buttons, _estate_tab)
		return
	_estate_tab = tab
	_estate_selected = _first_estate()
	Sfx.play_ui(&"ui_click", -14.0)
	_refresh_estate()
	if _estate_selected != &"" and _map != null and _map.is_active():
		_map.fly_to(_estate_focus_of(_estate_selected))


## Rows for the current tab, one shape for every kind:
## { id, kind, name, price, owned, blurb, picture, status, status_color, blocker }.
func _estate_rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	match _estate_tab:
		&"flats", &"buildings", &"garages":
			for row: Dictionary in Catalog.real_estate():
				var kind := StringName(row.get("kind", &"flat"))
				if ESTATE_TAB_KIND.get(_estate_tab, &"") != (&"flat" if kind == &"hq" else kind):
					continue
				var id := StringName(row["id"])
				if not RealEstate.on_map(id):
					continue
				var entry := row.duplicate()
				var owned := bool(row.get("owned", false))
				entry["status"] = "OWNED" if owned else GameState.format_money(int(row.get("price", 0)))
				entry["status_color"] = UITheme.GOOD if owned else UITheme.ACCENT
				entry["blocker"] = "" if owned else RealEstate.purchase_blocker(id)
				out.append(entry)
		&"shops":
			for row: Dictionary in TurfCatalog.businesses():
				var id := StringName(row["id"])
				if not Turf.on_map(id):
					continue
				# Not for sale (the pizzerias): only listed once already owned.
				if not TurfCatalog.for_sale(id) and not Turf.shop_bought(id):
					continue
				var owner := Turf.shop_owner(id)
				var entry := row.duplicate()
				entry["kind"] = &"shop"
				entry["owned"] = Turf.shop_bought(id)
				entry["picture"] = TurfCatalog.picture(id)
				var status := TurfCatalog.control_label(owner)
				if owner == TurfCatalog.NEUTRAL:
					status = "NOBODY'S"
				if owner == TurfCatalog.KASTEL:
					status = "KASTEL  ·  %s / hour" % GameState.format_money(int(Turf.shop_rate(id)))
					if Turf.shop_bought(id):
						status = "OWNED  ·  %s / hour" % GameState.format_money(int(Turf.shop_rate(id)))
				entry["status"] = status
				entry["status_color"] = TurfCatalog.control_color(owner) if owner != TurfCatalog.NEUTRAL \
					else UITheme.TEXT_DIM
				entry["blocker"] = Turf.buy_blocker(id)
				# Waiting on a Kastel rank or the story (Spin Cycle): drawn like a locked job.
				entry["locked"] = not Turf.shop_bought(id) \
					and (not Unlocks.is_unlocked(TurfCatalog.unlock_of(id)) or Turf.story_blocker(id) != "")
				out.append(entry)
	return out


func _estate_card(row: Dictionary) -> Control:
	var id := StringName(row.get("id", &""))
	var kind := StringName(row.get("kind", &""))
	var owned := bool(row.get("owned", false))
	var price := int(row.get("price", 0))
	var picked := id == _estate_selected
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.add_theme_stylebox_override("panel", _list_card_style(picked))
	card.gui_input.connect(_on_estate_card_input.bind(id))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	card.add_child(box)
	var picture := _estate_picture(String(row.get("picture", "")))
	if picture != null:
		var frame := TextureRect.new()
		frame.texture = picture
		frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		frame.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		frame.custom_minimum_size = Vector2(0, 170 if picked else 70)
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(frame)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	box.add_child(head)
	# Rank-gated (Spin Cycle): the locked jobs' dim name, red [LOCKED] tag and
	# reason line, the reason shown even while the card is not picked.
	var locked := bool(row.get("locked", false)) and not owned
	card.set_meta(&"locked", locked)
	var title := _label(String(row.get("name", "")).to_upper(), UITheme.FONT_MD,
		UITheme.TEXT_DIM if locked else UITheme.TEXT, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(title)
	if locked:
		var tag := _caps_label("[%s]" % Loc.text("LOCKED"), 11, UITheme.ERROR, 2)
		tag.name = "LockedTag"
		tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(tag)
	else:
		head.add_child(_label(String(row.get("status", "")), UITheme.FONT_SM,
			row.get("status_color", UITheme.ACCENT), true))
	var blurb := String(row.get("blurb", ""))
	if not blurb.is_empty() and picked:
		box.add_child(_label(blurb, UITheme.FONT_SM, UITheme.TEXT_DIM, false, true))
	if kind == &"hq":
		return card
	if owned:
		if kind == &"flat" or kind == &"building" or kind == &"garage":
			var on := RealEstate.tracked() == id
			var gps := _button("GPS ON" if on else "SET GPS", UITheme.FONT_SM, not on)
			gps.custom_minimum_size = Vector2(0, 34)
			gps.tooltip_text = "Pin the way to this place on the map and compass."
			gps.pressed.connect(RealEstate.track.bind(id))
			gps.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var actions := HBoxContainer.new()
			actions.add_theme_constant_override("separation", 6)
			actions.add_child(gps)
			if not HeistCatalog.starter_properties().has(id):
				# What the bank gets back for the place itself (the confirm adds
				# whatever is left inside).
				var sell := _button("SELL  %s" % GameState.format_money(HeistCatalog.resale_price(id)),
					UITheme.FONT_SM)
				sell.name = "Sell"
				sell.custom_minimum_size = Vector2(0, 34)
				sell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				sell.pressed.connect(_ask_sell.bind(id))
				actions.add_child(sell)
			box.add_child(actions)
		return card
	var blocker := String(row.get("blocker", ""))
	var buy := _button("BUY  %s" % GameState.format_money(price), UITheme.FONT_SM, true)
	buy.custom_minimum_size = Vector2(0, 34)
	var broke := GameState.bank_balance() < price
	buy.disabled = broke or not blocker.is_empty()
	if not blocker.is_empty():
		buy.tooltip_text = blocker
		if picked or locked:
			var why := _label(blocker, UITheme.FONT_SM, UITheme.ERROR if locked else UITheme.WARN, false, true)
			why.name = "LockReason"
			box.add_child(why)
	elif broke:
		buy.tooltip_text = "Need %s in the family bank." % GameState.format_money(price)
	buy.pressed.connect(_ask_buy.bind(id, kind))
	box.add_child(buy)
	return card


func _ask_buy(id: StringName, kind: StringName) -> void:
	var shop := kind == &"shop"
	var row := TurfCatalog.business(id) if shop else Catalog.property(id)
	var price := int(row.get("price", 0))
	_perk_pending = &""
	_confirm_title.text = "BUY BUSINESS" if shop else "BUY PROPERTY"
	var what := "The shop pays double protection once it's ours." if shop \
		else "The furniture goes out with the old tenants. A fuse box is waiting by the door."
	if kind == RealEstate.GARAGE:
		what = "The keys open the roller door and the side door. A fuse box is waiting inside."
	_confirm_body.text = "Buy %s for %s from the family bank?\n%s" % [
		String(row.get("name", "it")), GameState.format_money(price), what]
	_confirm_ok.text = "BUY"
	if shop:
		_confirm_action = Turf.request_buy_business.bind(id)
	else:
		_confirm_action = GameState.request_buy_property.bind(id)
	_show_confirm()


## SELL on an owned card: the confirm shows the place and what the family
## bank gets back. The host's quote ([method RealEstate.request_sale_quote])
## adds what everything left inside fetches.
func _ask_sell(id: StringName) -> void:
	var row := Catalog.property(id)
	_perk_pending = &""
	_confirm_title.text = "SELL PROPERTY"
	var picture := _estate_picture(String(row.get("picture", "")))
	_confirm_picture.texture = picture
	_confirm_picture.visible = picture != null
	_sell_pending = id
	_confirm_action = GameState.request_sell_property.bind(id)
	_fill_sell_confirm(id, {})
	_show_confirm()
	RealEstate.request_sale_quote(id)


## [param quote] is the host's [method RealEstate.sale_quote], {} while it
## is on its way.
func _fill_sell_confirm(id: StringName, quote: Dictionary) -> void:
	var row := Catalog.property(id)
	var refund := int(quote.get("refund", HeistCatalog.resale_price(id)))
	var lines := PackedStringArray()
	lines.append("Sell %s for %s? The money goes to the family bank." % [
		String(row.get("name", "it")), GameState.format_money(refund)])
	var total := refund
	var blocker := String(quote.get("blocker", ""))
	if quote.is_empty():
		lines.append("Counting what's left inside...")
	elif not blocker.is_empty():
		# "Clear your apartment first (N left inside).", a car inside, a raid.
		pass
	elif int(quote.get("count", 0)) <= 0:
		lines.append("Nothing of ours is left inside.")
	else:
		var value := int(quote.get("value", 0))
		total += value
		lines.append("Everything left inside is sold with it: %s." % GameState.format_money(value))
	if not blocker.is_empty():
		lines.append(blocker)
	_confirm_body.text = "
".join(lines)
	_confirm_ok.text = "SELL  %s" % GameState.format_money(total)
	_confirm_ok.disabled = quote.is_empty() or not blocker.is_empty()


func _on_sale_quoted(id: StringName, quote: Dictionary) -> void:
	if id != _sell_pending or _confirm == null or not _confirm.visible:
		return
	_fill_sell_confirm(id, quote)


func _on_property_sold(id: StringName, _total: int, _count: int) -> void:
	if id == _sell_pending:
		_close_confirm()


func _estate_picture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if not _estate_pictures.has(path):
		if _picture_requests.has(path):
			# Started on a loader thread when the planner opened; usually done.
			_picture_requests.erase(path)
			_estate_pictures[path] = ResourceLoader.load_threaded_get(path) as Texture2D
		else:
			_estate_pictures[path] = load(path) as Texture2D if ResourceLoader.exists(path) else null
	return _estate_pictures[path]


## Queues the MISSIONS pictures for a loader thread: each is a full-screen
## image (~25 ms to load on the main thread, a hitch on the first switch).
func _prefetch_heist_pictures() -> void:
	for row: Dictionary in mission_rows():
		_queue_picture(String(row.get("picture", "")))


## The other REAL ESTATE tabs' listing pictures, while the first tab shows
## (a SHOPS tab loaded on the click froze the planner for ~0.3 s).
func _prefetch_estate_pictures() -> void:
	# Headless (dummy renderer): texture RIDs are not thread safe there, so
	# no loader thread; [method _estate_picture] loads on demand instead.
	if DisplayServer.get_name() == "headless":
		return
	for row: Dictionary in Catalog.real_estate():
		_queue_picture(String(row.get("picture", "")))
	for row: Dictionary in TurfCatalog.businesses():
		_queue_picture(TurfCatalog.picture(StringName(row.get("id", &""))))


func _queue_picture(path: String) -> void:
	if path.is_empty() or _estate_pictures.has(path) or _picture_requests.has(path) \
			or _picture_queue.has(path) or not ResourceLoader.exists(path):
		return
	_picture_queue.append(path)


## One queued picture on the loader thread at a time: all eight at once land
## their GPU uploads on the main thread in one ~25 ms frame.
func _pump_picture_prefetch() -> void:
	for path: String in _picture_requests.keys():
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return
	while not _picture_queue.is_empty():
		var path: String = _picture_queue.pop_front()
		if _estate_pictures.has(path) or _picture_requests.has(path):
			continue
		if ResourceLoader.load_threaded_request(path, "Texture2D") == OK:
			_picture_requests[path] = true
		return


func _on_estate_card_input(event: InputEvent, id: StringName) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		_select_estate(id)


func _select_estate(id: StringName) -> void:
	_estate_selected = id
	Sfx.play_ui(&"ui_click", -14.0)
	if _map != null and _map.is_active():
		_map.fly_to(_estate_focus_of(id))
	_refresh_estate()


func _estate_focus_of(id: StringName) -> Vector3:
	match _estate_tab:
		&"shops":
			return Turf.shop_position(id)
	return Catalog.property_focus(id, get_tree())


func _estate_focus() -> Vector3:
	if _estate_selected != &"":
		var at := _estate_focus_of(_estate_selected)
		if at != Vector3.ZERO:
			return at
	var hq := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, get_tree())
	if hq != Vector3.ZERO:
		return hq
	var player := UIManager.local_player as Node3D
	return player.global_position if player != null else Vector3.ZERO


func _estate_pins() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _map == null or not _map.is_active():
		return out
	for row: Dictionary in _estate_rows():
		var id := StringName(row.get("id", &""))
		var world := _estate_focus_of(id)
		if world == Vector3.ZERO:
			continue
		var screen := _map.world_to_local(world + Vector3.UP * 2.0)
		if screen.x < 0.0 or not _map.is_inside(screen, 30.0):
			continue
		out.append({"id": id, "screen": screen, "row": row})
	return out


func _draw_pins() -> void:
	if _map == null or not _map.is_active():
		return
	var font := UITheme.font_title()
	_draw_player_dots(_map, _pins)
	for pin: Dictionary in _estate_pins():
		var id := StringName(pin["id"])
		var row: Dictionary = pin["row"]
		var color := UITheme.ACCENT
		if row.has("status_color") and StringName(row.get("kind", &"")) == &"shop":
			color = row["status_color"]
		elif bool(row.get("owned", false)):
			color = UITheme.GOOD
		_draw_pin(_pins, font, pin["screen"], String(row.get("name", "")), color, id == _estate_selected)


func _draw_player_dots(view: HeistMapView, canvas: Control) -> void:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null:
			continue
		var at := view.world_to_local(player.global_position + Vector3.UP * 1.5)
		if at.x < 0.0 or not view.is_inside(at, 20.0):
			continue
		canvas.draw_circle(at, 6.0, Color(0, 0, 0, 0.9))
		canvas.draw_circle(at, 4.4, NEWS_BLUE if not player.is_local else UITheme.ACCENT)


## Diamond pin with an outlined caption; the picked one pulses a ring.
func _draw_pin(canvas: Control, font: Font, at: Vector2, caption: String, color: Color, picked: bool) -> void:
	caption = Loc.text(caption)
	if picked:
		var r := 18.0 + 4.0 * sin(_pulse * 4.0)
		canvas.draw_arc(at, r, 0.0, TAU, 40, Color(color.r, color.g, color.b, 0.7), 2.0, true)
	var h := PIN * 0.5 * (1.25 if picked else 1.0)
	canvas.draw_colored_polygon(PackedVector2Array([
		at + Vector2(0, -h - 1.6), at + Vector2(h + 1.6, 0), at + Vector2(0, h + 1.6), at + Vector2(-h - 1.6, 0),
	]), Color(0.02, 0.03, 0.03, 0.95))
	canvas.draw_colored_polygon(PackedVector2Array([
		at + Vector2(0, -h), at + Vector2(h, 0), at + Vector2(0, h), at + Vector2(-h, 0),
	]), color)
	var fs := 14 if picked else 13
	var sz := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := Vector2(at.x - sz.x * 0.5, at.y + PIN + 4.0 + sz.y)
	canvas.draw_string_outline(font, pos, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(0, 0, 0, 0.95))
	canvas.draw_string(font, pos, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)


func _on_map_gui_input(event: InputEvent) -> void:
	if _map == null or not _map.is_active():
		return
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed:
		return
	match mouse.button_index:
		MOUSE_BUTTON_LEFT:
			var hit := _pin_under_mouse()
			if hit != &"":
				_select_estate(hit)
			else:
				_map_dragging = true
			_map.accept_event()
		MOUSE_BUTTON_WHEEL_UP:
			_map.zoom_step(true)
			_map.accept_event()
		MOUSE_BUTTON_WHEEL_DOWN:
			_map.zoom_step(false)
			_map.accept_event()


func _pin_under_mouse() -> StringName:
	var local := _map.get_local_mouse_position()
	var best := &""
	var best_d := 18.0
	for pin: Dictionary in _estate_pins():
		var d := (pin["screen"] as Vector2).distance_to(local)
		if d < best_d:
			best_d = d
			best = StringName(pin["id"])
	return best


# --------------------------------------------------------------------------
# MISSIONS
# --------------------------------------------------------------------------

## A mission select: the picked mission's picture fills the screen
## (cross-faded on a switch); every mission, heists included, is a card in one
## scrolling list on the left (its kind icon in a corner-outlined box, then the
## name; the picked card opens in place with the blurb, gear, crew and START /
## ORDER GEAR); the name and numbers sit centre bottom over the picture.
func _build_heist() -> Control:
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var stack := PictureDrift.new()
	stack.name = "HeistBackdrop"
	stack.fade_seconds = HEIST_FADE_SECONDS
	stack.drift_zoom = HEIST_DRIFT_ZOOM
	stack.drift_seconds = HEIST_DRIFT_SECONDS
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.add_child(stack)
	_heist_drift = stack
	var shade := Control.new()
	shade.name = "Shade"
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.draw.connect(_draw_heist_shade.bind(shade))
	shade.resized.connect(shade.queue_redraw)
	stack.add_child(shade)
	_build_heist_marquee(page)

	var column := _edge_margin(TOP_BAR_H + EDGE * 0.6)
	column.name = "HeistColumn"
	column.add_theme_constant_override("margin_left", int(EDGE - HEIST_CARD_PAD))
	column.add_theme_constant_override("margin_bottom", int(EDGE + 30.0))
	page.add_child(column)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(HEIST_LIST_W, 0)
	box.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_theme_constant_override("separation", 6)
	column.add_child(box)
	_heist_status = _label("", UITheme.FONT_SM, NEWS_YELLOW, true, true)
	_heist_status.name = "HeistStatus"
	box.add_child(_heist_status)
	_heist_scroll = ScrollContainer.new()
	_heist_scroll.name = "HeistScroll"
	_heist_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_heist_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_style_list_scroll(_heist_scroll)
	box.add_child(_heist_scroll)
	# Room round the cards for their hover brackets, and a gutter before the bar.
	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: String in ["margin_left", "margin_top", "margin_bottom"]:
		pad.add_theme_constant_override(side, int(HEIST_CARD_PAD))
	pad.add_theme_constant_override("margin_right", 16)
	_heist_scroll.add_child(pad)
	_heist_list = VBoxContainer.new()
	_heist_list.name = "HeistList"
	_heist_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_heist_list.add_theme_constant_override("separation", 6)
	pad.add_child(_heist_list)
	_view_hint(page, "[W] [S] Browse")
	return page


## Every mission in this session's list order: heists and the other kinds
## ([HeistCatalog] rows, a row with no `kind` is a heist, plus any
## [member stub_rows]) shuffled and spread by kind ([method mix_kinds]) with
## [member list_seed], so the order holds for the whole run. While the guided
## first heist was never pulled off it sits on top, where the story sends a
## fresh crew (it drops into the mix once, after the job). A job whose site or
## sockets the loaded world lacks is left out ([method Heists.site_placed]).
## Jobs still waiting on a Kastel rank ([method mission_locked]) go under the
## open ones, lowest rank first (the mixed order holds inside a rank), so the
## list reads as what the crew can run now, then what comes next.
static func mission_rows() -> Array[Dictionary]:
	if list_seed == 0:
		list_seed = randi() | 1
	var rows: Array[Dictionary] = []
	for row: Dictionary in Catalog.heists():
		if WorldRuntime.current == null or Heists.site_placed(StringName(row.get("id", &""))):
			rows.append(row)
	rows.append_array(stub_rows)
	var first := Catalog.FIRST_HEIST if Heists.times_completed(Catalog.FIRST_HEIST) <= 0 else &""
	var ids: PackedStringArray = [str(list_seed), String(first)]
	for row: Dictionary in rows:
		var id := StringName(row.get("id", &""))
		ids.append("%s%s" % [id, "*" if mission_locked(id) else ""])
	var key := ",".join(ids)
	if key != _mixed_key:
		_mixed_key = key
		_mixed_rows = locked_last(mix_kinds(rows, list_seed, first))
	return _mixed_rows


## A catalog job the household's Kastel rank has not opened yet
## ([method Heists.heist_lock_reason]). Stand-in rows are never locked.
static func mission_locked(id: StringName) -> bool:
	return Catalog.has_heist(id) and not Heists.heist_lock_reason(id).is_empty()


## [param rows] with the locked jobs moved under the open ones, by the rank
## they need (lowest first); each group keeps its order.
static func locked_last(rows: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var by_rank: Array = []
	by_rank.resize(FamilyRanks.RANKS.size())
	for i in by_rank.size():
		by_rank[i] = []
	for row: Dictionary in rows:
		var id := StringName(row.get("id", &""))
		if mission_locked(id):
			(by_rank[FamilyRanks.rank_index(Catalog.required_rank(id))] as Array).append(row)
		else:
			out.append(row)
	for group: Array in by_rank:
		for row: Dictionary in group:
			out.append(row)
	return out


## [param rows] shuffled by [param order_seed], then dealt so a row rarely
## follows one of its own kind: each slot takes the next shuffled row of
## another kind, unless one kind holds more than half of what is left (it
## would pile up at the end), which then goes now. [param first] (an id) is
## dealt first.
static func mix_kinds(rows: Array[Dictionary], order_seed: int, first: StringName = &"") -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = order_seed
	var rest: Array[Dictionary] = rows.duplicate()
	for i in range(rest.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var swap := rest[i]
		rest[i] = rest[j]
		rest[j] = swap
	var out: Array[Dictionary] = []
	if first != &"":
		for i in rest.size():
			if StringName(rest[i].get("id", &"")) == first:
				out.append(rest.pop_at(i))
				break
	while not rest.is_empty():
		var prev := StringName(out.back().get("kind", KIND_HEIST)) if not out.is_empty() else &""
		var counts: Dictionary = {}
		for row: Dictionary in rest:
			var kind := StringName(row.get("kind", KIND_HEIST))
			counts[kind] = int(counts.get(kind, 0)) + 1
		var top := &""
		for kind: StringName in counts:
			if top == &"" or int(counts[kind]) > int(counts[top]):
				top = kind
		var want := top if top != prev and int(counts[top]) * 2 > rest.size() else &""
		var pick := 0
		for i in rest.size():
			var kind := StringName(rest[i].get("kind", KIND_HEIST))
			if (want != &"" and kind == want) or (want == &"" and kind != prev):
				pick = i
				break
		out.append(rest.pop_at(pick))
	return out


static func mission_row(id: StringName) -> Dictionary:
	var row := Catalog.heist(id)
	if row.is_empty():
		for stub: Dictionary in stub_rows:
			if StringName(stub.get("id", &"")) == id:
				return stub
	return row


## The glyph for a mission row's `kind` ([constant KIND_GLYPHS]; pistol for
## anything unknown).
static func kind_glyph(row: Dictionary) -> StringName:
	var kind := StringName(row.get("kind", KIND_HEIST))
	return StringName(KIND_GLYPHS.get(kind, &"pistol"))


## Slim scroll bar for a see-through list: a faint track and a white grabber.
func _style_list_scroll(scroll: ScrollContainer) -> void:
	var bar := scroll.get_v_scroll_bar()
	bar.custom_minimum_size.x = 3
	var track := UITheme.flat(Color(1, 1, 1, 0.07), Color(0, 0, 0, 0), 0, 0)
	track.content_margin_left = 1
	track.content_margin_right = 1
	bar.add_theme_stylebox_override("scroll", track)
	bar.add_theme_stylebox_override("scroll_focus", track)
	bar.add_theme_stylebox_override("grabber", UITheme.flat(Color(1, 1, 1, 0.45), Color(0, 0, 0, 0), 0, 0))
	bar.add_theme_stylebox_override("grabber_highlight", UITheme.flat(Color(1, 1, 1, 0.8), Color(0, 0, 0, 0), 0, 0))
	bar.add_theme_stylebox_override("grabber_pressed", UITheme.flat(UITheme.ACCENT_BRIGHT, Color(0, 0, 0, 0), 0, 0))


## Darkens the picture where text sits: down the left behind the list, along
## the bottom under the mission name, and a little under the top bar.
func _draw_heist_shade(c: Control) -> void:
	var w := c.size.x
	var h := c.size.y
	c.draw_rect(Rect2(Vector2.ZERO, c.size), Color(0, 0, 0, 0.12))
	var left := minf(w * 0.55, HEIST_LIST_W + EDGE * 2.0 + 240.0)
	PictureDrift.shade_band(c, Rect2(0, 0, left, h), 0.82, 0.0, true)
	var low := h * 0.45
	PictureDrift.shade_band(c, Rect2(0, h - low, w, low), 0.0, 0.88, false)
	PictureDrift.shade_band(c, Rect2(0, 0, w, TOP_BAR_H + 110.0), 0.6, 0.0, false)


## Centre bottom over the picture: what sort of job it is between two short
## red rules ([method HeistCatalog.kind_label]), the name in big spaced caps, then the numbers
## the row has (profit, clock, difficulty).
func _build_heist_marquee(page: Control) -> void:
	var margin := _edge_margin(TOP_BAR_H + EDGE)
	margin.name = "HeistMarqueeArea"
	margin.add_theme_constant_override("margin_left", int(EDGE * 2.0 + HEIST_LIST_W))
	margin.add_theme_constant_override("margin_bottom", int(EDGE + 6.0))
	page.add_child(margin)
	var box := VBoxContainer.new()
	box.name = "HeistMarquee"
	box.size_flags_horizontal = Control.SIZE_FILL
	box.size_flags_vertical = Control.SIZE_SHRINK_END
	box.add_theme_constant_override("separation", 4)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(box)
	_heist_marquee = box
	var kicker := HBoxContainer.new()
	kicker.name = "MarqueeKicker"
	kicker.alignment = BoxContainer.ALIGNMENT_CENTER
	kicker.add_theme_constant_override("separation", 12)
	kicker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(kicker)
	kicker.add_child(_accent_rule(28.0))
	_heist_m_hood = _caps_label("", 13, DXRK_RED, 4, true)
	_heist_m_hood.name = "MarqueeHood"
	kicker.add_child(_heist_m_hood)
	kicker.add_child(_accent_rule(28.0))
	_heist_m_name = _caps_label("", 46, UITheme.TEXT, 6, true)
	_heist_m_name.name = "MarqueeName"
	_heist_m_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_heist_m_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_heist_m_name)
	_heist_m_stats = HBoxContainer.new()
	_heist_m_stats.name = "MarqueeStats"
	_heist_m_stats.alignment = BoxContainer.ALIGNMENT_CENTER
	_heist_m_stats.add_theme_constant_override("separation", 26)
	_heist_m_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_heist_m_stats)


func _accent_rule(width: float) -> ColorRect:
	var rule := ColorRect.new()
	rule.color = DXRK_RED
	rule.custom_minimum_size = Vector2(width, 2)
	rule.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rule


## Spaced text in the bold face (pass caps). A [LabelSettings] carries the font, so
## [method UITheme.apply_tree] leaves it alone.
func _caps_label(text: String, size: int, color: Color, spacing: int, shadow: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ls := LabelSettings.new()
	ls.font = _spaced_font(spacing)
	ls.font_size = size
	ls.font_color = color
	if shadow:
		ls.shadow_color = Color(0, 0, 0, 0.7)
		ls.shadow_size = 8
		ls.shadow_offset = Vector2(0, 2)
	l.label_settings = ls
	return l


static func _spaced_font(spacing: int) -> FontVariation:
	if not _spaced_fonts.has(spacing):
		var f := FontVariation.new()
		f.base_font = UITheme.font_title()
		f.spacing_glyph = spacing
		_spaced_fonts[spacing] = f
	return _spaced_fonts[spacing]


func _open_heist() -> void:
	if Heists.active_heist() != &"" and not Heists.is_idle():
		_heist_selected = Heists.active_heist()
	elif _heist_selected == &"" or mission_row(_heist_selected).is_empty():
		_heist_selected = _default_heist()
	_heist_reveal = {_heist_selected: 1.0}
	_heist_sig = ""
	_heist_pic_id = &""
	_heist_marquee_id = &""
	_refresh_heist()
	_heist_follow = HEIST_REVEAL_SECONDS + 0.2
	if _heist_scroll != null:
		_heist_scroll.scroll_vertical = 0


## The first open mission the crew has not pulled off yet, else the first
## row (open ones come first, [method locked_last]).
func _default_heist() -> StringName:
	var rows := mission_rows()
	for row: Dictionary in rows:
		var id := StringName(row.get("id", &""))
		if Heists.times_completed(id) <= 0 and not mission_locked(id):
			return id
	return StringName(rows[0].get("id", &"")) if not rows.is_empty() else &""


func _refresh_heist() -> void:
	if _heist_list == null:
		return
	var line := ""
	# The running job's own card says it all; this line is for browsing others.
	if not Heists.is_idle() and Heists.active_heist() != _heist_selected:
		line = "%s  ·  %s" % [Heists.phase_label(), Heists.active_heist_name()]
	elif Heists.has_order() and not Heists.order_collected():
		line = "Gear order waiting at the drop."
	_heist_status.text = line
	_heist_status.visible = not line.is_empty()
	var sig := _heist_signature()
	if sig != _heist_sig:
		var old_sig := _heist_sig
		_heist_sig = sig
		# Only the pick moved (the signature's first line): rebuild just the
		# card it left and the one it lands on. All of them cost ~22 ms, a
		# hitch on every W / S.
		if not old_sig.is_empty() and old_sig.substr(old_sig.find("\n")) == sig.substr(sig.find("\n")) \
				and _heist_card_node(_heist_selected) != null:
			for id: StringName in [StringName(old_sig.get_slice("\n", 0)), _heist_selected]:
				var old_card := _heist_card_node(id)
				if old_card == null:
					continue
				var at := old_card.get_index()
				_heist_list.remove_child(old_card)
				old_card.queue_free()
				var card := _heist_card(mission_row(id))
				_heist_list.add_child(card)
				_heist_list.move_child(card, at)
				UITheme.apply_tree(card)
		else:
			for child: Node in _heist_list.get_children():
				_heist_list.remove_child(child)
				child.queue_free()
			for row: Dictionary in mission_rows():
				_heist_list.add_child(_heist_card(row))
			UITheme.apply_tree(_heist_list)
		_tick_heist_reveal(0.0)
		_refresh_heist_marquee()
	_show_heist_backdrop(_heist_selected)


## Everything the cards show, so a refresh only rebuilds them when it changed
## (the run ticks [signal Heists.heists_changed] several times a second).
func _heist_signature() -> String:
	var parts: PackedStringArray = [String(_heist_selected), str(GameState.bank_balance()),
		str(Heists.has_order() and not Heists.order_collected())]
	for row: Dictionary in mission_rows():
		var id := StringName(row.get("id", &""))
		parts.append("%s|%s|%s|%d|%d|%s" % [id, Heists.start_blocker(id), _heist_state(id),
			Heists.profit_range_for(id).y, int(Heists.hours_for(id)), str(Heists.gear_rows(id))])
	if not Heists.is_idle():
		for crew: Dictionary in Heists.ready_rows():
			parts.append("%s:%s" % [crew.get("name", ""), crew.get("ready", false)])
	return "\n".join(parts)


## Card look: dark see-through; the picked one brighter with white brackets.
func _heist_card_style(picked: bool) -> UIFrameBox:
	var sb := _list_card_style(picked)
	var fill := Color(0.11, 0.11, 0.11, 0.9) if picked else Color(0.03, 0.03, 0.03, 0.72)
	sb.top_color = fill
	sb.bottom_color = fill.darkened(0.3)
	sb.border_color = Color(1, 1, 1, 0.55) if picked else Color(1, 1, 1, 0.1)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 12
	return sb


## One mission in the list: its kind icon in a corner-outlined box, the spaced
## name, the difficulty (or LIVE) on the right. Clicking picks it; the picked
## card opens in place ([method _heist_card_details], [method _tick_heist_reveal]).
func _heist_card(row: Dictionary) -> Control:
	var id := StringName(row.get("id", &""))
	var picked := id == _heist_selected
	var running := Heists.active_heist() == id and not Heists.is_idle()
	# Waiting on a Kastel rank: padlock on the kind icon, dim name, [LOCKED].
	var locked := not running and mission_locked(id)
	var card := PanelContainer.new()
	card.name = "HeistCard_" + String(id)
	card.set_meta(&"heist", id)
	card.set_meta(&"locked", locked)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.add_theme_stylebox_override("panel", _heist_card_style(picked))
	card.gui_input.connect(_on_heist_card_input.bind(id))
	var marks := Juicy.HoverBrackets.new()
	marks.name = "HoverBrackets"
	card.add_child(marks, false, Node.INTERNAL_MODE_FRONT)
	card.mouse_entered.connect(func() -> void:
		if id != _heist_selected:
			marks.animate(1.0)
			Sfx.play_ui(&"ui_menu_hover", -16.0))
	card.mouse_exited.connect(func() -> void: marks.animate(0.0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(head)
	head.add_child(_kind_icon(row, picked, locked))
	var name_col := UITheme.TEXT if picked else Color(UITheme.TEXT, 0.86)
	if locked:
		name_col = UITheme.TEXT_DIM if picked else UITheme.TEXT_MUTED
	var title := _caps_label(String(row.get("name", "")).to_upper(), 19, name_col, 2)
	title.name = "HeistName"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(title)
	if running:
		var live := _caps_label("LIVE", 11, NEWS_YELLOW, 2)
		live.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(live)
	elif locked:
		# The perk tree's and hub tiles' red [LOCKED] tag.
		var tag := _caps_label("[%s]" % Loc.text("LOCKED"), 11, UITheme.ERROR, 2)
		tag.name = "LockedTag"
		tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(tag)
	elif row.has("difficulty"):
		var diff := _label(Catalog.difficulty_label(int(row.get("difficulty", 1))), UITheme.FONT_SM,
			DXRK_RED if picked else UITheme.TEXT_MUTED, true)
		diff.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(diff)
	var reveal := Control.new()
	reveal.name = "Reveal"
	reveal.clip_contents = true
	reveal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(reveal)
	var details := _heist_card_details(row)
	details.name = "Details"
	reveal.add_child(details)
	details.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	return card


## The kind glyph ([method kind_glyph]) in a small box with white L corners;
## lit while its card is picked. [param locked] draws the hub tiles' padlock
## over a ghost of the glyph ([method HubTile.paint_lock_reveal] at 0).
func _kind_icon(row: Dictionary, picked: bool, locked: bool = false) -> Control:
	var glyph := kind_glyph(row)
	var icon := Control.new()
	icon.name = "KindIcon"
	icon.set_meta(&"glyph", glyph)
	icon.set_meta(&"locked", locked)
	icon.custom_minimum_size = Vector2(KIND_BOX, KIND_BOX)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.draw.connect(func() -> void:
		var r := Rect2(Vector2.ZERO, icon.size)
		icon.draw_rect(r, Color(1, 1, 1, 0.07) if picked else Color(0, 0, 0, 0.35))
		icon.draw_rect(r, Color(1, 1, 1, 0.12), false, 1.0)
		HubTile.brackets(icon, r, 8.0, Color(1, 1, 1, 0.95 if picked else 0.5), 2.0)
		if locked:
			HubTile.paint_lock_reveal(icon, glyph, r.get_center(), KIND_BOX * 0.3, 0.0,
				UITheme.TEXT_DIM if picked else UITheme.TEXT_MUTED, Color(0.05, 0.05, 0.05))
			return
		HubTile.paint_glyph(icon, glyph, r.get_center(), KIND_BOX * 0.3,
			UITheme.TEXT if picked else UITheme.TEXT_DIM, Color(0.05, 0.05, 0.05)))
	return icon


## What an open card shows: the blurb, the minimum gear (what the crew's bags
## hold against it), the crew during the ready check, why it cannot run, and
## the actions (START and ORDER GEAR; CALL OFF while it runs).
func _heist_card_details(row: Dictionary) -> VBoxContainer:
	var id := StringName(row.get("id", &""))
	var picked := id == _heist_selected
	var running := Heists.active_heist() == id and not Heists.is_idle()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 2)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(gap)
	box.add_child(_hline())
	var blurb := String(row.get("blurb", ""))
	if not blurb.is_empty():
		var text := _label(blurb, 13, UITheme.TEXT_DIM, false, true)
		text.name = "Blurb"
		box.add_child(text)
	var gear := HFlowContainer.new()
	gear.name = "Gear"
	gear.add_theme_constant_override("h_separation", 6)
	gear.add_theme_constant_override("v_separation", 6)
	gear.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for req: Dictionary in Heists.gear_rows(id):
		gear.add_child(_gear_chip(StringName(req["id"]), int(req["need"]), int(req["have"]),
			String(req.get("label", ""))))
	if gear.get_child_count() > 0:
		box.add_child(_field("GEAR", gear))
	if running and Heists.phase() == Heists.Phase.READY_CHECK:
		var crew := VBoxContainer.new()
		crew.name = "Crew"
		crew.add_theme_constant_override("separation", 2)
		crew.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for mate: Dictionary in Heists.ready_rows():
			var line := HBoxContainer.new()
			line.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var who := _label(String(mate.get("name", "")), UITheme.FONT_SM, UITheme.TEXT, true)
			who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			line.add_child(who)
			var ready := bool(mate.get("ready", false))
			line.add_child(_label("READY" if ready else "WAITING", UITheme.FONT_SM,
				UITheme.GOOD if ready else UITheme.TEXT_MUTED, true))
			crew.add_child(line)
		box.add_child(_field("CREW", crew))
	var state := _heist_state(id)
	if not state.is_empty():
		var locked := not running and mission_locked(id)
		var state_label := _label(state, UITheme.FONT_SM,
			NEWS_YELLOW if running else (UITheme.ERROR if locked else UITheme.WARN), false, true)
		if locked:
			state_label.name = "LockReason"
		box.add_child(state_label)
	if running:
		var stop := _button("CALL OFF", UITheme.FONT_SM, false, DXRK_RED)
		stop.custom_minimum_size = Vector2(0, 40)
		stop.pressed.connect(_ask_confirm.bind("CALL OFF", "Call off %s?" % String(row.get("name", "")),
			"CALL OFF", Heists.request_abort))
		box.add_child(stop)
		return box
	var start := _button("START", UITheme.FONT_MD, true)
	# Tests look the picked card's button up by this name.
	start.name = "StartHeist" if picked else "StartHeist_" + String(id)
	start.custom_minimum_size = Vector2(0, 42)
	var why := Heists.start_blocker(id)
	start.disabled = not why.is_empty()
	start.tooltip_text = why
	start.pressed.connect(func() -> void:
		Heists.request_start(id)
		Sfx.play_ui(&"ui_click", -10.0))
	box.add_child(start)
	if Catalog.requirements(id).is_empty():
		return box
	# Nothing ships from here: says where the gear is bought.
	var order := _button("ORDER GEAR", UITheme.FONT_SM)
	order.name = "OrderGear"
	order.custom_minimum_size = Vector2(0, 34)
	order.pressed.connect(open_gear_for.bind(id))
	box.add_child(order)
	return box


## A mission's ORDER GEAR: the planner sells nothing, so a card says where
## the gear is bought (the arms dealer upstairs in the black market on
## Tower Row) over a
## picture of the place. [param _id] is the mission (its GEAR chips list
## what to bring).
func open_gear_for(_id: StringName) -> void:
	ask("BLACK MARKET ONLY", "Gear isn't sold here. The arms dealer at the black market, "
		+ "upstairs behind the old motel on Tower Row, sells guns, rounds and tools. Cash on the counter.",
		"GOT IT", Callable(), "", Callable(), _picture_at(BLACK_MARKET_PICTURE))


func _picture_at(path: String) -> Texture2D:
	return load(path) as Texture2D if ResourceLoader.exists(path) else null


## A small caps caption over [param body], for the open card.
func _field(caption: String, body: Control) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_caps_label(caption, 10, UITheme.TEXT_MUTED, 2))
	box.add_child(body)
	return box


## Item icon with the crew's count against the minimum ("1/3", every player's
## bag together), for the GEAR row; red while short. The name is the tooltip.
## [param label] names a row any gun or any rounds fill ([method Heists.gear_label]);
## it shows after the count when it is not the item's own name.
func _gear_chip(item: StringName, need: int, have: int, label: String = "") -> Control:
	var short := have < need
	var named := ItemDB.display_name(item)
	if label.is_empty():
		label = named
	var chip := PanelContainer.new()
	chip.name = "Gear_" + String(item)
	chip.tooltip_text = "%s: the crew carries %d of %d" % [label, have, need]
	chip.mouse_filter = Control.MOUSE_FILTER_PASS
	chip.set_meta(&"short", short)
	var sb := UITheme.flat(Color(1, 1, 1, 0.05),
		Color(DXRK_RED, 0.8) if short else Color(1, 1, 1, 0.14), 1, 0)
	sb.content_margin_left = 4
	sb.content_margin_right = 8
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	chip.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(row)
	var icon := TextureRect.new()
	icon.texture = ItemDB.icon(item)
	icon.custom_minimum_size = Vector2(26, 26)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if Heists.item_locked(item):
		icon.modulate = Color(1, 1, 1, 0.35)
	row.add_child(icon)
	var n := _label("%d/%d" % [mini(have, need), need], UITheme.FONT_SM,
		UITheme.ERROR if short else UITheme.TEXT, true)
	n.name = "Count"
	n.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(n)
	if label != named:
		var kind := _caps_label(Loc.upper(tr(label)), 10, UITheme.TEXT_MUTED, 1)
		kind.name = "Kind"
		kind.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(kind)
	return chip


## Opens the picked card and folds the rest, eased, a little each frame.
func _tick_heist_reveal(delta: float) -> void:
	if _heist_list == null:
		return
	var step := delta / HEIST_REVEAL_SECONDS if Juicy.enabled() else 1.0
	for node: Node in _heist_list.get_children():
		var card := node as Control
		if card == null or card.is_queued_for_deletion():
			continue
		var id := StringName(card.get_meta(&"heist", &""))
		var k := float(_heist_reveal.get(id, 0.0))
		if delta > 0.0:
			k = move_toward(k, 1.0 if id == _heist_selected else 0.0, step)
		_heist_reveal[id] = k
		var reveal := card.find_child("Reveal", true, false) as Control
		var details := reveal.get_node_or_null(^"Details") as Control if reveal != null else null
		if details == null:
			continue
		var e := k * k * (3.0 - 2.0 * k)
		reveal.visible = e > 0.001
		reveal.custom_minimum_size.y = floorf(details.get_combined_minimum_size().y * e)
		details.modulate.a = e


func _on_heist_card_input(event: InputEvent, id: StringName) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		_select_heist(id)


func _select_heist(id: StringName) -> void:
	if id == _heist_selected or mission_row(id).is_empty():
		return
	_heist_selected = id
	Sfx.play_ui(&"ui_click", -14.0)
	_refresh_heist()
	_heist_follow = HEIST_REVEAL_SECONDS + 0.2


## W / S (or the arrows) step through the list.
func _step_heist(dir: int) -> void:
	var rows := mission_rows()
	if rows.is_empty():
		return
	var at := 0
	for i in rows.size():
		if StringName(rows[i].get("id", &"")) == _heist_selected:
			at = i
	_select_heist(StringName(rows[clampi(at + dir, 0, rows.size() - 1)].get("id", &"")))


## While a card opens, scrolls the list just enough to keep it in view.
func _follow_heist(delta: float) -> void:
	if _heist_follow <= 0.0 or _heist_scroll == null or _heist_list == null:
		return
	_heist_follow -= delta
	var card := _heist_card_node(_heist_selected)
	if card == null:
		return
	var top := _heist_list.position.y + card.position.y - HEIST_CARD_PAD
	var bottom := _heist_list.position.y + card.position.y + card.size.y + HEIST_CARD_PAD
	var view := _heist_scroll.size.y
	var at := float(_heist_scroll.scroll_vertical)
	if bottom > at + view:
		at = bottom - view
	if top < at:
		at = top
	_heist_scroll.scroll_vertical = int(at)


## The mission's picture fades in over the old one and settles from a slight
## zoom (the MISSIONS tile picture when a row has none).
func _show_heist_backdrop(id: StringName) -> void:
	if id == _heist_pic_id or _heist_drift == null:
		return
	_heist_pic_id = id
	var tex := _estate_picture(String(mission_row(id).get("picture", "")))
	if tex == null:
		tex = _picture(String(_app_row(APP_HEIST).get("picture", "")))
	_heist_drift.show_texture(tex, false)


## The mission name and its numbers over the picture; unfolds on a switch.
func _refresh_heist_marquee() -> void:
	if _heist_marquee == null:
		return
	var id := _heist_selected
	var row := mission_row(id)
	_heist_marquee.visible = not row.is_empty()
	if row.is_empty():
		return
	# What sort of job it is (HEIST / MISSION / RIVALS), not where.
	_heist_m_hood.text = Catalog.kind_label(id, row)
	var kicker := _heist_m_hood.get_parent() as Control
	kicker.visible = not _heist_m_hood.text.is_empty()
	_heist_m_name.text = String(row.get("name", "")).to_upper()
	for child: Node in _heist_m_stats.get_children():
		_heist_m_stats.remove_child(child)
		child.queue_free()
	var stats: Array[Control] = []
	var profit := Heists.profit_range_for(id)
	if profit.y > 0:
		stats.append(_marquee_stat("POTENTIAL PROFIT", "%s – %s" % [
			GameState.format_money(profit.x), GameState.format_money(profit.y)], UITheme.MONEY))
	if row.has("hours"):
		var hours := Heists.hours_for(id) if Catalog.has_heist(id) else float(row["hours"])
		# Real minutes:seconds, what the red HUD timer starts at.
		stats.append(_marquee_stat("TIME", Heists.clock_text(hours), UITheme.TEXT))
	if row.has("difficulty"):
		stats.append(_marquee_stat("DIFFICULTY", Catalog.difficulty_label(int(row.get("difficulty", 1))),
			DXRK_RED))
	# The Kastel rank a job asks for: red while the household is under it.
	var rank := Catalog.required_rank(id) if Catalog.has_heist(id) else FamilyRanks.RANK_ON_TRIAL
	if FamilyRanks.rank_index(rank) > 0:
		var rank_stat := _marquee_stat("RANK", FamilyRanks.label_of(rank).to_upper(),
			UITheme.ERROR if mission_locked(id) else UITheme.TEXT)
		rank_stat.name = "MarqueeRank"
		stats.append(rank_stat)
	for i in stats.size():
		if i > 0:
			_heist_m_stats.add_child(_marquee_divider())
		_heist_m_stats.add_child(stats[i])
	if id != _heist_marquee_id:
		_heist_marquee_id = id
		Juicy.unfold_in(_heist_marquee)


func _marquee_stat(caption: String, value: String, color: Color) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var top := _caps_label(caption, 11, UITheme.TEXT_DIM, 2, true)
	top.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(top)
	var big := _caps_label(value, 24, color, 1, true)
	big.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(big)
	return box


func _marquee_divider() -> Control:
	var line := ColorRect.new()
	line.color = Color(1, 1, 1, 0.25)
	line.custom_minimum_size = Vector2(1, 34)
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


## One line on why this mission cannot run right now, or "".
func _heist_state(id: StringName) -> String:
	if Heists.active_heist() == id and not Heists.is_idle():
		# The ready check lists the crew instead.
		if Heists.phase() == Heists.Phase.READY_CHECK:
			return ""
		if Catalog.is_mission(id) and Heists.missions != null:
			# The first open objective, as the HUD tracker words it.
			for row: Dictionary in Heists.missions.tracker_rows():
				if not bool(row.get("done", false)):
					return "%s  ·  %s" % [Heists.phase_label(), String(row.get("text", ""))]
			return Heists.phase_label()
		return "%s  ·  bags %d / %d" % [Heists.phase_label(), Heists.delivered_bags(), Heists.stacks_total()]
	# Waiting on a Kastel rank: "Unlocked when you reach Enforcer rank." first.
	if mission_locked(id):
		return Heists.heist_lock_reason(id)
	if mission_row(id).has("site") and not Heists.site_placed(id):
		return "Not in this city."
	if Heists.cooldown_hours(id) > 0.0:
		return "Too hot. Cools down in %dh." % ceili(Heists.cooldown_hours(id))
	# Short on gear: what is missing, every player's bag counted together.
	return Heists.gear_blocker(id) if Heists.is_idle() else ""


func heist_selected() -> StringName:
	return _heist_selected


## The texture the MISSIONS backdrop shows now (smoke tests, captures).
func heist_backdrop() -> Texture2D:
	return null if _heist_drift == null else _heist_drift.texture()


func _heist_card_node(id: StringName) -> Control:
	if _heist_list == null:
		return null
	return _heist_list.find_child("HeistCard_" + String(id), true, false) as Control


func _start_button_node() -> Control:
	if _heist_list == null:
		return null
	return _heist_list.find_child("StartHeist", true, false) as Control


# --------------------------------------------------------------------------
# News (the store manager's news page)
# --------------------------------------------------------------------------

const STREETS: PackedStringArray = [
	"Kanaalstraat", "Harbour Row", "Charleston Ave", "Dockside Lane", "Fish Market Sq",
	"Old Mill Rd", "Ketelplein", "Vos Street", "Linden Court", "Brankweg", "Pier 9",
	"Tram Depot Rd", "Zuidkade", "Rope Walk",
]
const CRIME_NEWS := [
	["Man robbed at knifepoint on {street}", "Suspect fled with a phone, a wallet and, witnesses say, \"most of a kebab.\""],
	["Shots fired near {street}", "Police found {n} casings and zero witnesses. \"Nobody saw nothing,\" said nobody."],
	["Corner store on {street} hit for {cash}", "Owner says the robbers were \"very polite\" and \"took the good crisps.\""],
	["Mugging on {street}: victim chases thief {n} blocks in slippers", "Thief escaped. Slippers did not survive."],
	["Car torched behind the {street} garages", "Fire crews blame \"an electrical fault named Dennis.\""],
	["ATM ripped open on {street}", "The bank is \"deeply annoyed\" and has replaced it with a sign saying NO."],
	["Harbour Boys deny everything, again", "\"We sell fish,\" a spokesman said, standing next to no fish."],
	["Police raid on {street} finds {n} kg of oregano", "\"We were so sure,\" admitted one officer."],
	["Stolen van found on {street} with a fresh paint job", "Owner \"actually likes the new colour.\""],
	["Break-in wave hits {street} flats", "Residents told to lock doors, windows and \"maybe the fridge.\""],
]
const WEIRD_NEWS := [
	["Grandma, {age}, falls into canal off {street}", "Climbed out, finished her cigarette, called the canal \"a disgrace.\""],
	["Weirdo breaks into {street} flat, poops, leaves", "Nothing was stolen. Residents say that is \"somehow worse.\""],
	["Seagull steals whole pizza from tourist on {street}", "Witnesses describe the bird as \"organised.\""],
	["Man stuck in a {street} dumpster for {n} hours", "\"I was looking for my dignity,\" he said. It was not found."],
	["Pigeon declared unofficial mayor of {street}", "First act in office: the statue. Again."],
	["Local tries to pay rent with scratch cards", "Landlord won {cash}. Tenant evicted anyway."],
	["Goat spotted riding the tram past {street}", "Refused to show a ticket. Got off at the market."],
	["Neighbour's karaoke on {street} enters day {n}", "Still on the same song. Nobody knows which one."],
	["Man arrested for walking a shopping trolley like a dog", "\"His name is Gerald,\" the man told police."],
	["{street} bakery robbed of only the croissants", "Police are looking for \"someone flaky.\""],
]
const LOCAL_NEWS := [
	["Rent up again on {street}", "Landlords cite \"vibes.\""],
	["Night bus late, sources say \"always\"", "Transit office could not be reached. They were on the night bus."],
	["Pothole on {street} now big enough to have a name", "Locals call it \"Big Tony.\""],
	["Council promises new streetlights for {street}", "Again. For the {n}th year."],
]

func _build_news() -> Control:
	var page := VBoxContainer.new()
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 8)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	page.add_child(head)
	var titles := VBoxContainer.new()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.add_theme_constant_override("separation", -2)
	titles.add_child(_label("NEWZWORLD", UITheme.FONT_LG, NEWS_BLUE, true))
	titles.add_child(_label("the news nobody asked for", UITheme.FONT_SM, UITheme.TEXT_MUTED))
	head.add_child(titles)
	var refresh := _button("REFRESH", UITheme.FONT_SM)
	refresh.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	refresh.pressed.connect(_refresh_news.bind(true))
	head.add_child(refresh)
	page.add_child(_hline())
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	page.add_child(scroll)
	_news_box = VBoxContainer.new()
	_news_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_news_box.add_theme_constant_override("separation", 8)
	scroll.add_child(_news_box)
	return page


func _refresh_news(play_sound: bool = false) -> void:
	if _news_box == null:
		return
	for child: Node in _news_box.get_children():
		_news_box.remove_child(child)
		child.queue_free()
	for story: Dictionary in generate_news(7):
		_news_box.add_child(_news_card(story))
	UITheme.apply_tree(_news_box)
	if play_sound:
		Sfx.play_ui(&"ui_click", -12.0)


## Random headlines: mostly crime, a few weird ones, one boring one.
static func generate_news(count: int) -> Array[Dictionary]:
	var pool: Array[Dictionary] = []
	for row: Array in CRIME_NEWS:
		# TRANSLATORS: NEWS page, the category chip on a headline (crime story). One short word.
		pool.append({"kind": "CRIME", "head": row[0], "body": row[1]}) # TRANSLATE
	for row: Array in WEIRD_NEWS:
		# TRANSLATORS: NEWS page, the category chip on a headline (odd news). One short word.
		pool.append({"kind": "WEIRD", "head": row[0], "body": row[1]}) # TRANSLATE
	for row: Array in LOCAL_NEWS:
		# TRANSLATORS: NEWS page, the category chip on a headline (local news). One short word.
		pool.append({"kind": "LOCAL", "head": row[0], "body": row[1]}) # TRANSLATE
	pool.shuffle()
	var out: Array[Dictionary] = []
	var minutes := randi_range(3, 12)
	var streets := STREETS
	if PlannerWorld.current != null and not PlannerWorld.current.news_streets.is_empty():
		streets = PlannerWorld.current.news_streets
	for story: Dictionary in pool.slice(0, mini(count, pool.size())):
		var fill := {
			"street": streets[randi() % streets.size()],
			"n": str(randi_range(3, 14)),
			"age": str(randi_range(78, 96)),
			"cash": "$%d" % (randi_range(4, 60) * 50),
		}
		var ago := "%d min ago" % minutes if minutes < 60 else "%dh ago" % int(minutes / 60.0)
		out.append({
			"kind": story["kind"],
			"head": String(story["head"]).format(fill),
			"body": String(story["body"]).format(fill),
			"ago": ago,
		})
		minutes += randi_range(6, 55)
	return out


func _news_card(story: Dictionary) -> Control:
	var kind := String(story["kind"])
	var color := DXRK_RED if kind == "CRIME" else (NEWS_YELLOW if kind == "WEIRD" else NEWS_BLUE)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UITheme.flat(UITheme.PANEL, UITheme.BORDER, 1, 10, UITheme.RADIUS, false))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	card.add_child(box)
	var meta := HBoxContainer.new()
	meta.add_theme_constant_override("separation", 8)
	box.add_child(meta)
	var chip := PanelContainer.new()
	chip.add_theme_stylebox_override("panel", UITheme.flat(Color(color.r, color.g, color.b, 0.14), color, 1, 4, UITheme.RADIUS, false))
	chip.add_child(_label(kind, UITheme.FONT_SM, color, true))
	meta.add_child(chip)
	meta.add_child(_label(String(story["ago"]), UITheme.FONT_SM, UITheme.TEXT_MUTED))
	box.add_child(_label(String(story["head"]), UITheme.FONT_MD, UITheme.TEXT, true, true))
	box.add_child(_label(String(story["body"]), UITheme.FONT_SM, UITheme.TEXT_DIM, false, true))
	return card


func _ask_confirm(title: String, body: String, ok: String, action: Callable) -> void:
	_perk_pending = &""
	_confirm_title.text = title
	_confirm_body.text = body
	_confirm_ok.text = ok
	_confirm_action = action
	_show_confirm()


# --------------------------------------------------------------------------
# Pages
# --------------------------------------------------------------------------

func _on_app_shown(id: StringName) -> void:
	_place_tracker()
	if id == APP_QUESTS and _quest_list != null:
		_quest_list.rebuild()
		_on_quest_hint("")
	# Story `ui_opened` rows wait on a page too (Open REAL ESTATE: `realestate`).
	if window_id == &"mission_planner" and QuestLog != null:
		QuestLog.report_ui(id)
	match id:
		APP_PERKS:
			_refresh_perks()
			if _perk_view != null:
				_perk_view.fit_view.call_deferred()
		APP_ESTATE:
			if _estate_selected == &"":
				_estate_selected = _first_estate()
			_refresh_estate()
			_prefetch_estate_pictures()
			_activate_map.call_deferred()
		APP_NEWS:
			_refresh_news()
		APP_HEIST:
			_open_heist()


func _on_app_hidden(id: StringName) -> void:
	match id:
		APP_ESTATE:
			_map_dragging = false
			if _map != null:
				_map.deactivate()
		APP_HEIST:
			if _heist_drift != null:
				_heist_drift.stop()


func _activate_map() -> void:
	if _map != null and app_open(APP_ESTATE):
		_map.activate(_estate_focus())


func _first_estate() -> StringName:
	var rows := _estate_rows()
	for row: Dictionary in rows:
		if not bool(row.get("owned", false)) and StringName(row.get("kind", &"")) != &"hq":
			return StringName(row.get("id", &""))
	return StringName(rows[0].get("id", &"")) if not rows.is_empty() else &""


# --------------------------------------------------------------------------
# Open / close
# --------------------------------------------------------------------------

func _on_before_open() -> void:
	if _tracker != null:
		_tracker.call(&"refresh")
	_refresh_quest_preview()
	if window_id == &"mission_planner" and QuestLog != null:
		QuestLog.report_ui(window_id)
	_close_confirm()
	_hook(true)
	if _apps.has(APP_HEIST):
		_prefetch_heist_pictures()
	if _apps.has(APP_ESTATE):
		# The tab REAL ESTATE opens on; the rest wait for the app itself.
		for row: Dictionary in _estate_rows():
			_queue_picture(String(row.get("picture", "")))
	super._on_before_open()


func _on_before_close() -> void:
	_close_confirm()
	super._on_before_close()
	_hook(false)


# --------------------------------------------------------------------------
# Signals
# --------------------------------------------------------------------------

func _hook(on: bool) -> void:
	var pairs: Array = [
		[Heists, "heists_changed", _refresh_all],
		[GameState, "bank_changed", _refresh_all],
		[GameState, "state_synced", _refresh_all],
		[Turf, "turf_changed", _refresh_all],
		[RealEstate, "tracking_changed", _refresh_all],
		[RealEstate, "sale_quoted", _on_sale_quoted],
		[RealEstate, "sold", _on_property_sold],
		[Gangs, "gangs_changed", _refresh_top_bar],
		[Unlocks, "unlocks_changed", _on_unlocks_changed],
	]
	for pair: Array in pairs:
		var obj: Object = pair[0]
		if obj == null or not obj.has_signal(pair[1]):
			continue
		var sig: Signal = Signal(obj, pair[1])
		var cb: Callable = pair[2]
		if on and not sig.is_connected(cb):
			sig.connect(cb)
		elif not on and sig.is_connected(cb):
			sig.disconnect(cb)


func _refresh_all() -> void:
	if not is_open:
		return
	if _perk_pending != &"" and Heists != null and Heists.perk_unlocked(_perk_pending):
		_close_confirm()
	_refresh_top_bar()
	if app_open(APP_PERKS):
		_refresh_perks()
	if app_open(APP_ESTATE):
		_refresh_estate()
	if app_open(APP_HEIST):
		_refresh_heist()


## A page has no hint line, so its title centres in the bar alone.
func _refresh_top_bar() -> void:
	super._refresh_top_bar()
	if _top_hint != null:
		_top_hint.visible = not _top_hint.text.is_empty()


## KASTEL BANK, RANK and the clock.
func _refresh_top_stats() -> void:
	if _bank_label == null:
		return
	if GameState != null:
		_bank_label.text = GameState.format_money(GameState.bank_balance())
		var t := clampf(GameState.time_of_day, 0.0, 0.999999) * 24.0
		var h := int(t)
		var m := int((t - float(h)) * 60.0)
		_day_label.text = "DAY %d" % GameState.day
		_clock_label.text = "%02d:%02d" % [h, m]
	if Gangs != null:
		_rank_label.text = Gangs.family_rank_label().to_upper()
		_rank_bar.value = Gangs.rank_percent()
		_rank_bar.tooltip_text = "%d%% to %s" % [Gangs.rank_percent(), Gangs.next_rank_label()]


# --------------------------------------------------------------------------
# Per-frame / input
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	super._process(delta)
	if not is_open:
		return
	if not _picture_queue.is_empty():
		_pump_picture_prefetch()
	if _map != null and _map.is_active():
		_map.tick(delta, Vector2.ZERO)
		_pins.queue_redraw()
	if app_open(APP_HEIST):
		_tick_heist_reveal(delta)
		_follow_heist(delta)


func _input(event: InputEvent) -> void:
	if not is_open:
		return
	if _confirm != null and _confirm.visible:
		var key := event as InputEventKey
		if key != null and key.pressed and not key.echo and key.physical_keycode == KEY_ESCAPE:
			_close_confirm()
			get_viewport().set_input_as_handled()
		return
	# Esc on a page steps back to the hub; on the hub UIManager closes us.
	if _handle_back(event):
		return
	var key_event := event as InputEventKey
	if key_event != null and key_event.pressed and app_open(APP_HEIST):
		match key_event.physical_keycode:
			KEY_W, KEY_UP:
				_step_heist(-1)
				get_viewport().set_input_as_handled()
			KEY_S, KEY_DOWN:
				_step_heist(1)
				get_viewport().set_input_as_handled()
	var mouse := event as InputEventMouseButton
	if mouse != null and mouse.button_index == MOUSE_BUTTON_LEFT and not mouse.pressed:
		_map_dragging = false
	var motion := event as InputEventMouseMotion
	if motion == null:
		return
	if _map_dragging and _map != null:
		_map.pan_world(-_map.screen_delta_to_world(motion.relative), true)
		get_viewport().set_input_as_handled()
