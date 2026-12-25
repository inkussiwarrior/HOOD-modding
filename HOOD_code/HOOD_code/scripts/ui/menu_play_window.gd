class_name MenuPlayWindow
extends HubWindow

## PLAY from the title screen, in the Mission Planner's full-screen look
## ([HubWindow]): four picture tiles.
##
##   SOLO          straight to the save slots, then a one-slot listen server
##   HOST SESSION  a page in the Settings look: the host-machine note over
##                 setting rows (connection STEAM / LAN, port, lobby FRIENDS
##                 ONLY / PUBLIC, players 2-6, friendly fire, difficulty for a
##                 new save, [member GameState.new_game_difficulty]) and HOST
##                 (then the save slots); the hovered row is explained in the
##                 ABOUT panel on the right ([SettingRows])
##   FIND SESSIONS FRIENDS: Steam friends in a session; PUBLIC: every open
##                 public HOOD lobby on this build. Each row has JOIN
##   JOIN BY IP    LAN address and port, CONNECT
##
## The player name sits in the top bar.

const TILE_SOLO := &"solo"
const TILE_HOST := &"host"
const TILE_FRIENDS := &"friends"
const TILE_LAN := &"lan"
const PLAY_TILES: Array[Dictionary] = [
	{"id": TILE_SOLO, "label": "SOLO", "glyph": &"person", "picture": "play_solo",
		"hint": "Play on your own. Pick a save and go."},
	{"id": TILE_HOST, "label": "HOST SESSION", "glyph": &"crew", "picture": "play_host",
		"hint": "Open your game to friends on Steam or your network."},
	{"id": TILE_FRIENDS, "label": "FIND SESSIONS", "glyph": &"friends", "picture": "play_friends",
		"hint": "Join a Steam friend or a public session."},
	{"id": TILE_LAN, "label": "JOIN BY IP", "glyph": &"network", "picture": "play_lan",
		"hint": "Connect straight to a host's address."},
]
const HOST_NOTE := "For the best experience, the host should be the player with the most powerful " \
	+ "computer and the most stable internet connection."
const CONNECTIONS: Array[StringName] = [&"steam", &"lan"]
const PLAYERS_MIN := 2
const PLAYERS_MAX := 6
## Past this many the host gets a network warning.
const PLAYERS_COMFORT := 4
const FRIEND_SLOTS := PLAYERS_MAX

var _name_edit: LineEdit
var _status: Label
var _pending_mode := ""

# HOST SESSION
var _connection: StringName = &"steam"
var _players := 4
## Lights the hovered row and explains it in the ABOUT panel.
var _host_rows := SettingRows.new()
var _connection_row: HBoxContainer
var _connection_buttons: Array[Button] = [] ## STEAM, LAN
var _host_port: LineEdit
var _players_slider: HSlider
var _players_value: Label
var _lobby_buttons: Array[Button] = [] ## FRIENDS ONLY, PUBLIC
var _ff_buttons: Array[Button] = [] ## OFF, ON
var _difficulty_buttons: Array[Button] = [] ## EASY, MEDIUM, HARD
var _host_button: Button

# FIND SESSIONS
## &"friends" or &"public": which list the page shows.
var _find_tab: StringName = &"friends"
var _find_buttons: Dictionary = {} ## friends / public -> Button
var _friends_list: VBoxContainer
var _friends_note: Label
var _refresh_button: Button
var _friend_rows: Dictionary = {} ## lobby id -> {join, count, ping, slots}

# JOIN BY IP
var _address_edit: LineEdit
var _join_port: LineEdit
var _connect_button: Button


func _init() -> void:
	hub_title = "PLAY"
	os_tagline = "Pick how you want to play."
	desk_alpha = 0.94


func _app_list() -> Array[Dictionary]:
	return PLAY_TILES


func _is_immersive(_id: StringName) -> bool:
	return true


func _on_ready_configured() -> void:
	super._on_ready_configured()
	_status = _label("", UITheme.FONT_MD, UITheme.TEXT_DIM, true)
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_status.add_theme_constant_override("outline_size", 6)
	_status.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_status.offset_top = -EDGE - 4.0
	_status.offset_bottom = -6.0
	_desk.add_child(_status)
	if not Net.friend_session_updated.is_connected(_on_friend_session):
		Net.friend_session_updated.connect(_on_friend_session)
	if not Net.public_sessions_listed.is_connected(_on_public_sessions):
		Net.public_sessions_listed.connect(_on_public_sessions)
	Net.connection_failed.connect(_on_failed)
	Net.session_started.connect(_on_started)


## PLAYER NAME in the top bar.
func _build_top_stats(row: HBoxContainer) -> void:
	var box := _stat_block(row, "PLAYER NAME")
	_name_edit = _line_edit("Tenant")
	_name_edit.name = "NameEdit"
	_name_edit.custom_minimum_size = Vector2(260, 38)
	_name_edit.max_length = 24
	_name_edit.text = GameConfig.player_name
	if _name_edit.text.strip_edges() == "Tenant" and Net.steam_persona() != "":
		_name_edit.text = Net.steam_persona()
	_name_edit.text_submitted.connect(func(_t: String) -> void:
		_commit_name()
		_name_edit.release_focus())
	box.add_child(_name_edit)


func _on_tile_pressed(id: StringName) -> bool:
	if id == TILE_SOLO:
		_ask_for_slot("solo")
		return true
	return false


func _build_app_body(id: StringName) -> Control:
	match id:
		TILE_HOST:
			return _build_host()
		TILE_FRIENDS:
			return _build_friends()
		TILE_LAN:
			return _build_lan()
	return null


func _on_before_open() -> void:
	super._on_before_open()
	_set_status("")
	_busy(false)


func _on_app_shown(id: StringName) -> void:
	match id:
		TILE_HOST:
			if not Net.steam_available() and _connection == &"steam":
				_connection = &"lan"
			_refresh_host()
			# The first row starts explained, as if focused.
			_host_rows.select(_connection_row)
		TILE_FRIENDS:
			_refresh_sessions()


# --------------------------------------------------------------------------
# HOST SESSION
# --------------------------------------------------------------------------

func _build_host() -> Control:
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page_backdrop(page, _picture("play_host"))
	var main := _main_panel(page)
	main.add_theme_constant_override("separation", SettingRows.GAP)
	main.add_child(_note_box(HOST_NOTE))
	var list := VBoxContainer.new()
	list.name = "List"
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", SettingRows.GAP)
	main.add_child(list)

	var conn := HBoxContainer.new()
	_connection_buttons = SettingRows.presets(conn, ["STEAM", "LAN"], "Connection_",
		func(i: int) -> void: _set_connection(CONNECTIONS[i]), CONNECTIONS)
	for i in _connection_buttons.size():
		var b := _connection_buttons[i]
		b.icon = HubTile.icon_texture(CONNECTIONS[i])
		b.expand_icon = false
		b.add_theme_constant_override("icon_max_width", 18)
		b.add_theme_constant_override("h_separation", 10)
	# LB / RB step STEAM / LAN on a controller ([PadNav]).
	conn.set_meta(PadNav.TABS_META, true)
	_connection_row = _host_row(list, "Connection", "ConnectionRow", conn, _describe_connection)

	_host_port = _line_edit(str(Net.DEFAULT_PORT))
	_host_port.name = "HostPortEdit"
	_host_port.text = str(Net.DEFAULT_PORT)
	_host_port.custom_minimum_size = Vector2(0, SettingRows.PRESET_H)
	_host_row(list, "Port", "PortRow", _host_port, func() -> void:
		_about(_about_box, "Port", "The port LAN players join on. Change it only if another program uses it."))

	var lobby := HBoxContainer.new()
	_lobby_buttons = SettingRows.presets(lobby, ["FRIENDS ONLY", "PUBLIC"], "Lobby_",
		func(i: int) -> void: _set_lobby_public(i == 1), ["friends", "public"])
	_host_row(list, "Lobby", "LobbyRow", lobby, _describe_lobby)

	var players := HBoxContainer.new()
	# As tall as the button rows, so every row keeps the same rhythm.
	players.custom_minimum_size.y = SettingRows.PRESET_H
	_players_slider = HSlider.new()
	_players_slider.name = "PlayersSlider"
	_players_slider.min_value = PLAYERS_MIN
	_players_slider.max_value = PLAYERS_MAX
	_players_slider.step = 1.0
	_players_slider.tick_count = PLAYERS_MAX - PLAYERS_MIN + 1
	_players_slider.ticks_on_borders = true
	_players_slider.custom_minimum_size = Vector2(0, 22)
	_players_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_players_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_players_slider.focus_mode = Control.FOCUS_NONE
	_players_slider.value = _players
	_players_slider.value_changed.connect(func(v: float) -> void: _set_players(int(v)))
	players.add_child(_players_slider)
	_players_value = _label("", UITheme.FONT_MD, UITheme.TEXT, true)
	_players_value.name = "PlayersValue"
	_players_value.custom_minimum_size = Vector2(56, 0)
	_players_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_players_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	players.add_child(_players_value)
	_host_row(list, "Players", "PlayersRow", players, func() -> void:
		_about(_about_box, "Players", "Most players in the session, you included.",
			"More than 4 players might cause network performance issues." if _players > PLAYERS_COMFORT else ""))

	var ff := HBoxContainer.new()
	_ff_buttons = SettingRows.presets(ff, ["OFF", "ON"], "FriendlyFire_",
		func(i: int) -> void: _set_friendly_fire(i == 1), ["off", "on"])
	_host_row(list, "Friendly fire", "FriendlyFireRow", ff, func() -> void:
		_about(_about_box, "Friendly fire", "Whether players can hurt each other."))

	var diff := HBoxContainer.new()
	var labels: Array = []
	var ids: Array = []
	for level in Difficulty.ROWS.size():
		labels.append(Difficulty.label_of(level))
		ids.append(Difficulty.id_of(level))
	_difficulty_buttons = SettingRows.presets(diff, labels, "Difficulty_", _set_difficulty, ids)
	for b: Button in _difficulty_buttons:
		b.translation_context = Difficulty.CONTEXT
	_host_row(list, "Difficulty", "DifficultyRow", diff, func() -> void:
		_about(_about_box, "Difficulty", Difficulty.hint_of(GameState.new_game_difficulty)))

	_host_button = _button("HOST SESSION", UITheme.FONT_LG, true)
	_host_button.name = "HostButton"
	_host_button.custom_minimum_size = Vector2(0, 52)
	_host_button.pressed.connect(_on_host)
	main.add_child(_host_button)

	_about_panel(page, "Connection", "")
	return page


## One row of the host list: [param title] on the left, [param fill] taking
## the rest; hovering it runs [param describe].
func _host_row(list: Control, title: String, node_name: String, fill: Control, describe: Callable) -> HBoxContainer:
	var row := SettingRows.row(title, node_name)
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(fill)
	list.add_child(row)
	_host_rows.hook(row, describe)
	return row


## Red "!" badge beside a short note, on a dark red-edged strip.
func _note_box(text: String) -> Control:
	var strip := PanelContainer.new()
	strip.name = "HostNote"
	var style := UITheme.flat(Color(0.25, 0.04, 0.04, 0.55), UITheme.ERROR, 1, 12)
	strip.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	strip.add_child(row)
	var badge := WarnBadge.new()
	badge.custom_minimum_size = Vector2(36, 36)
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(badge)
	var note := _label(text, UITheme.FONT_MD, Color("ff8c84"), false, true)
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.custom_minimum_size = Vector2(400, 0)
	row.add_child(note)
	return strip


func _field_caption(text: String) -> Label:
	return _label(text, UITheme.FONT_SM, UITheme.TEXT_MUTED, true)


func _describe_connection() -> void:
	_about(_about_box, "Connection",
		"Friends join through Steam. Invite them from the pause menu or the Steam overlay." if _connection == &"steam"
			else "Players on the same network join with your IP address and this port.",
		"" if Net.steam_available() else "Steam is not running, so only LAN is available.")


func _describe_lobby() -> void:
	var text := "Only your Steam friends see it and can join."
	if _connection != &"steam":
		text = "LAN sessions are never listed."
	elif GameConfig.lobby_public:
		text = "Every HOOD player sees it in FIND SESSIONS."
	_about(_about_box, "Lobby", text)


func _set_connection(id: StringName) -> void:
	if id == &"steam" and not Net.steam_available():
		Sfx.play_ui(&"ui_error", -10.0)
		_refresh_host()
		return
	_connection = id
	_refresh_host()


func _set_players(count: int) -> void:
	count = clampi(count, PLAYERS_MIN, PLAYERS_MAX)
	if count == _players:
		return
	_players = count
	Sfx.play_ui(&"ui_click", -12.0)
	_refresh_host()


## Remembered right away: the next HOST SESSION opens on the same choice.
func _set_lobby_public(public: bool) -> void:
	if _connection != &"steam":
		_refresh_host()
		return
	GameConfig.lobby_public = public
	GameConfig.save_settings()
	_refresh_host()


func _set_friendly_fire(on: bool) -> void:
	Net.friendly_fire = on
	_refresh_host()


## The level a new save starts on (the NEW SAVE prompt opens on it too).
func _set_difficulty(level: int) -> void:
	GameState.new_game_difficulty = Difficulty.clamp_level(level)
	_refresh_host()


func _refresh_host() -> void:
	if _host_button == null:
		return
	var lan := _connection == &"lan"
	SettingRows.light(_connection_buttons, CONNECTIONS.find(_connection))
	var steam := _connection_buttons[0]
	steam.disabled = not Net.steam_available()
	steam.tooltip_text = "" if Net.steam_available() else "Steam is not running."
	# The port only matters on LAN; on STEAM it stays in place, greyed.
	_host_port.editable = lan
	_host_port.focus_mode = Control.FOCUS_ALL if lan else Control.FOCUS_NONE
	_host_port.modulate.a = 1.0 if lan else 0.4
	SettingRows.light(_lobby_buttons, -1 if lan else (1 if GameConfig.lobby_public else 0), lan)
	_players_slider.set_value_no_signal(_players)
	_players_value.text = str(_players)
	_players_value.add_theme_color_override("font_color", UITheme.WARN if _players > PLAYERS_COMFORT else UITheme.TEXT)
	SettingRows.light(_ff_buttons, 1 if Net.friendly_fire else 0)
	SettingRows.light(_difficulty_buttons, GameState.new_game_difficulty)
	_host_button.text = "HOST ON STEAM" if _connection == &"steam" else "HOST ON LAN"
	_host_rows.refresh()


func _on_host() -> void:
	_ask_for_slot("host" if _connection == &"steam" else "host_lan")


func players() -> int:
	return _players


func connection() -> StringName:
	return _connection


## "PUBLIC" or "FRIENDS ONLY": what a Steam host from this page opens.
func lobby_label() -> String:
	return "PUBLIC" if GameConfig.lobby_public else "FRIENDS ONLY"


# --------------------------------------------------------------------------
# FIND SESSIONS
# --------------------------------------------------------------------------

func _build_friends() -> Control:
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page_backdrop(page, _picture("play_friends"))
	var box := _center_panel(page, 760.0)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	box.add_child(head)
	var tabs: Array = [[&"friends", "FRIENDS"], [&"public", "PUBLIC"]]
	var tab_row := _tab_row(tabs, _set_find_tab, _find_buttons, "Find_")
	tab_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(tab_row)
	_refresh_button = _button("REFRESH", UITheme.FONT_SM)
	_refresh_button.custom_minimum_size = Vector2(120, 36)
	_refresh_button.pressed.connect(_refresh_sessions)
	head.add_child(_refresh_button)
	_friends_note = _label("", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true)
	box.add_child(_friends_note)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 360)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_friends_list = VBoxContainer.new()
	_friends_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_friends_list.add_theme_constant_override("separation", 8)
	scroll.add_child(_friends_list)
	return page


func _set_find_tab(id: StringName) -> void:
	if id != _find_tab:
		Sfx.play_ui(&"ui_click", -12.0)
	_find_tab = id
	_refresh_sessions()


## Which list FIND SESSIONS shows: &"friends" or &"public".
func find_tab() -> StringName:
	return _find_tab


func _refresh_sessions() -> void:
	if _friends_list == null:
		return
	_light_tabs(_find_buttons, _find_tab)
	if _find_tab == &"public":
		_refresh_public()
	else:
		_refresh_friends()


func _clear_session_rows() -> void:
	_friend_rows.clear()
	for child: Node in _friends_list.get_children():
		_friends_list.remove_child(child)
		child.queue_free()


func _refresh_friends() -> void:
	_clear_session_rows()
	if not Net.steam_available():
		_friends_note.text = "Steam is not running. Open Steam to see friends who are hosting, or use JOIN BY IP."
		return
	var lobbies := Net.steam_joinable_friends()
	if lobbies.is_empty():
		_friends_note.text = "None of your friends are hosting right now. Ask one to host, or accept an invite from the Steam overlay."
		return
	_friends_note.text = "Signed in as %s." % Net.steam_persona()
	for row: Dictionary in lobbies:
		_friends_list.add_child(_friend_row(row))
		Net.request_friend_session(int(row.get("lobby", 0)))
	UITheme.apply_tree(_friends_list)


## Public lobbies come back from Steam's search ([method _on_public_sessions]).
func _refresh_public() -> void:
	_clear_session_rows()
	if not Net.steam_available():
		_friends_note.text = "Steam is not running. Open Steam to see public sessions, or use JOIN BY IP."
		return
	if not Net.request_public_sessions():
		_friends_note.text = "Steam could not search for sessions."
		return
	_friends_note.text = "Looking for public sessions..."


func _on_public_sessions(rows: Array) -> void:
	if _friends_list == null or _find_tab != &"public":
		return
	_clear_session_rows()
	if rows.is_empty():
		_friends_note.text = "No public sessions right now. Host one with LOBBY set to PUBLIC."
		return
	_friends_note.text = "Signed in as %s." % Net.steam_persona()
	for row: Dictionary in rows:
		if String(row.get("name", "")).strip_edges() == "":
			row["name"] = "HOOD session"
		_friends_list.add_child(_friend_row(row))
		_on_friend_session(int(row.get("lobby", 0)), int(row.get("players", 0)), int(row.get("ping", -1)))
	UITheme.apply_tree(_friends_list)


func _friend_row(row: Dictionary) -> Control:
	var lobby_id := int(row.get("lobby", 0))
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _list_card_style(false))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 14)
	card.add_child(line)
	var name_label := _label(String(row.get("name", "Friend")), UITheme.FONT_LG, UITheme.TEXT, true)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(name_label)
	# "Needs 2 mods" / "Mods differ": JOIN then opens the Mods window on them.
	var mods := _label("", UITheme.FONT_SM, UITheme.WARN, true)
	mods.name = "ModsNote"
	mods.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mods.visible = false
	line.add_child(mods)
	var slots := int(row.get("slots", FRIEND_SLOTS))
	if slots <= 0:
		slots = FRIEND_SLOTS
	var count := _stat_pair("PLAYERS", "—/%d" % slots, UITheme.TEXT)
	line.add_child(count)
	var ping := _stat_pair("PING", "— ms", UITheme.TEXT)
	line.add_child(ping)
	var join := _button("JOIN", UITheme.FONT_MD, true)
	join.custom_minimum_size = Vector2(120, 44)
	join.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	join.pressed.connect(_join_friend.bind(row))
	line.add_child(join)
	_friend_rows[lobby_id] = {"join": join, "count": count.get_child(1), "ping": ping.get_child(1), "slots": slots,
		"mods": mods}
	return card


## What a session row says about its mods: "Needs N mods" when this player
## has some to get, update or turn on, "Mods differ" when they only run
## extra ones, "" when both sides match ([param diff]: [method HoodMods.compare]).
static func mods_note(diff: Dictionary) -> String:
	var extra := (diff.get("extra", []) as Array).size()
	var needed := HoodMods.diff_count(diff) - extra
	if needed > 0:
		return Loc.plural("Needs %d mod", "Needs %d mods", needed) % needed
	return "Mods differ" if extra > 0 else ""


func _on_friend_session(lobby_id: int, players_in: int, ping_ms: int) -> void:
	var entry: Dictionary = _friend_rows.get(lobby_id, {})
	if entry.is_empty():
		return
	var count := entry.get("count") as Label
	var ping := entry.get("ping") as Label
	var slots := int(entry.get("slots", FRIEND_SLOTS))
	if count != null:
		count.text = ("%d/%d" % [players_in, slots]) if players_in > 0 else ("—/%d" % slots)
	if ping != null:
		ping.text = ("%d ms" % ping_ms) if ping_ms >= 0 else "— ms"
	var mods := entry.get("mods") as Label
	if mods != null:
		mods.text = mods_note(Net.lobby_mods_diff(lobby_id))
		mods.visible = mods.text != ""


func _join_friend(row: Dictionary) -> void:
	var lobby_id := int(row.get("lobby", 0))
	if lobby_id == 0:
		_set_status("That friend's session is no longer open.", UITheme.WARN)
		return
	# Other mods than the host's: straight to what to get or turn off.
	var mods_diff := Net.lobby_mods_diff(lobby_id)
	if not bool(mods_diff["match"]):
		Net.mods_needed.emit({"lobby": lobby_id}, mods_diff)
		return
	_busy(true)
	_set_status("Joining %s..." % String(row.get("name", "friend")))
	if not Net.join_steam_lobby(lobby_id, _commit_name()):
		_busy(false)


# --------------------------------------------------------------------------
# JOIN BY IP
# --------------------------------------------------------------------------

func _build_lan() -> Control:
	var page := Control.new()
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page_backdrop(page, _picture("play_lan"))
	var box := _center_panel(page, 620.0)
	box.add_child(_label("CONNECT TO A HOST", UITheme.FONT_LG, UITheme.TEXT, true))
	box.add_child(_label("Ask the host for their IP address. On the same network that is their local "
		+ "address; over the internet the host has to forward the port.", UITheme.FONT_SM, UITheme.TEXT_DIM, false, true))
	box.add_child(_field_caption("ADDRESS"))
	_address_edit = _line_edit("127.0.0.1")
	_address_edit.name = "AddressEdit"
	_address_edit.text = "127.0.0.1"
	_address_edit.custom_minimum_size = Vector2(0, 46)
	box.add_child(_address_edit)
	box.add_child(_field_caption("PORT"))
	_join_port = _line_edit(str(Net.DEFAULT_PORT))
	_join_port.name = "PortEdit"
	_join_port.text = str(Net.DEFAULT_PORT)
	_join_port.custom_minimum_size = Vector2(0, 46)
	box.add_child(_join_port)
	_connect_button = _button("CONNECT", UITheme.FONT_LG, true)
	_connect_button.name = "ConnectButton"
	_connect_button.custom_minimum_size = Vector2(0, 58)
	_connect_button.pressed.connect(_on_join)
	box.add_child(_connect_button)
	_address_edit.text_submitted.connect(func(_t: String) -> void: _on_join())
	return page


func _on_join() -> void:
	_busy(true)
	var address := _address_edit.text.strip_edges()
	_set_status("Connecting to %s..." % address)
	if not Net.join_game(address, _port(_join_port), _commit_name()):
		_busy(false)


# --------------------------------------------------------------------------
# Starting
# --------------------------------------------------------------------------

func _commit_name() -> String:
	var value := _name_edit.text.strip_edges() if _name_edit != null else ""
	if value == "":
		value = "Tenant"
	GameConfig.player_name = value
	GameConfig.save_settings()
	return value


func _port(edit: LineEdit) -> int:
	var p := edit.text.strip_edges().to_int() if edit != null else 0
	return p if p > 0 and p < 65536 else Net.DEFAULT_PORT


func _set_status(text: String, color: Color = UITheme.TEXT_DIM) -> void:
	if _status == null:
		return
	_status.text = text
	_status.add_theme_color_override("font_color", color)


func _busy(active: bool) -> void:
	for t: Control in _tiles.values():
		(t as BaseButton).disabled = active
	for b: Button in [_host_button, _connect_button, _refresh_button]:
		if b != null:
			b.disabled = active
	for entry: Dictionary in _friend_rows.values():
		var join := entry.get("join") as Button
		if join != null:
			join.disabled = active


func _ask_for_slot(mode: String) -> void:
	_pending_mode = mode
	var slots := UIManager.find_window(&"menu_save_slots") as MenuSaveSlotsWindow
	if slots == null:
		_start_pending()
		return
	if not slots.slot_chosen.is_connected(_on_slot_chosen):
		slots.slot_chosen.connect(_on_slot_chosen)
	slots.subtitle = {
		"solo": "SOLO  ·  pick a save slot.",
		"host": ("HOST ON STEAM  ·  %s  ·  %d players  ·  friendly fire on" if Net.friendly_fire
			else "HOST ON STEAM  ·  %s  ·  %d players  ·  friendly fire off") % [lobby_label(), _players],
		"host_lan": ("HOST ON LAN  ·  %d players  ·  friendly fire on" if Net.friendly_fire
			else "HOST ON LAN  ·  %d players  ·  friendly fire off") % _players,
	}.get(mode, "")
	UIManager.open(&"menu_save_slots")


func _on_slot_chosen() -> void:
	_start_pending()


func _start_pending() -> void:
	var mode := _pending_mode
	_pending_mode = ""
	match mode:
		"solo":
			_busy(true)
			_set_status("Starting...")
			Net.friendly_fire = true
			if not Net.play_solo(_commit_name()):
				_busy(false)
		"host":
			_busy(true)
			_set_status(("Opening a public Steam lobby for %d players..." if GameConfig.lobby_public
				else "Opening a friends only Steam lobby for %d players...") % _players)
			if not Net.host_steam(_commit_name(), _players, GameConfig.lobby_public):
				_busy(false)
		"host_lan":
			_busy(true)
			_set_status("Opening LAN port %d..." % _port(_host_port))
			# The host is a player too: the rest join as clients.
			if not Net.host_game(_port(_host_port), maxi(1, _players - 1), _commit_name()):
				_busy(false)


func _on_started() -> void:
	_set_status("")
	_busy(false)
	if _name_edit != null:
		_name_edit.release_focus()
	if get_viewport() != null:
		get_viewport().gui_release_focus()
	if is_open:
		close_immediate()


func _on_failed(reason: String) -> void:
	_busy(false)
	if reason == "":
		# The player gave up waiting on the connecting card (Esc).
		_set_status("")
		return
	_set_status(reason, UITheme.ERROR)
	Sfx.play_ui(&"ui_error", -8.0)


## Red square with a white "!".
class WarnBadge extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, UITheme.ERROR)
		var w := size.x
		draw_rect(Rect2(w * 0.42, size.y * 0.16, w * 0.16, size.y * 0.46), Color.WHITE)
		draw_rect(Rect2(w * 0.42, size.y * 0.7, w * 0.16, size.y * 0.14), Color.WHITE)
