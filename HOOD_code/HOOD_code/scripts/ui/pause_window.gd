extends HubWindow

## Pause menu, full screen in the Settings / PLAY look ([HubWindow]): the top
## bar says PAUSED and the session, and the middle holds a row with every
## player in the session (each card shows the player's own face,
## [method ContactPortrait.bake_player]) over a grid of square icon keys ([HubTile]
## [member HubTile.icon_only]): Resume, Settings, Difficulty, Save Game,
## Invite friends, Lobby, I'm Stuck, Report a Bug, Leave session, Quit Game. Each key
## names itself in caps under its glyph ([member HubTile.caption]; Lobby and
## Difficulty add their state as a smaller line, [member HubTile.hint]). The
## key under the mouse, the keyboard or the pad is lit; the menu opens on
## Resume. Up to five keys make one row; more split into rows of equal length
## ([method grid_columns]), a real grid: every key sits in a column of the row
## above, a shorter last row left-aligned, the whole block centred. The keys
## unfold one after another as the menu opens, like the Mission Planner's
## tiles.
##
## Difficulty (host) opens a picker card over the dimmed menu: a tile per
## level ([Difficulty]: its pips, name and what a death costs), the level in
## force picked; a pick applies it ([method GameState.server_set_difficulty])
## and the key's pips and state line follow. Lobby flips a Steam host's lobby between
## FRIENDS ONLY and PUBLIC. Settings and Report a Bug stack their window on top; this page
## steps aside until it closes. I'm Stuck asks the host to put the local
## player back at the crib, in a car with the car ([method Player.request_unstuck]); on foot
## during a heist or mission onto open ground nearby instead. The world keeps
## running; player input stays locked because the window is on the UI stack.

const PAGE := &"pause"
## Player card width in the row (the height fits the card): the host's kick
## X in the corner clears the face.
const PLAYER_CARD := Vector2(152, 0)
## The face (or, until it is baked or with no body to read, the person
## glyph); [constant ContactPortrait.FACE_SIZE] pixels shown at this size.
const AVATAR := Vector2(64, 64)
## Key side, UI units: as large as the page allows within these. The page is
## never under 1280 x 720 / 1.2 UI scale, where nine keys get about 146; the
## floor keeps every key's caption readable ([member HubTile.icon_only]).
const TILE_MAX := 148.0
const TILE_MIN := 120.0
const TILE_GAP := 18.0
## Keys in one row before the grid splits into two (or more) rows.
const ROW_MAX := 5
## Between two keys unfolding as the menu opens (the planner hub's beat).
const STAGGER := 0.06
## The keys, in grid order. `node` keeps the old button names for tools and
## tests (%ResumeButton...).
const KEYS: Array[Dictionary] = [
	{"id": &"resume", "node": "ResumeButton", "label": "Resume", "glyph": &"play"},
	{"id": &"settings", "node": "SettingsButton", "label": "Settings", "glyph": &"gear"},
	{"id": &"difficulty", "node": "DifficultyButton", "label": "Difficulty", "glyph": &"difficulty_2"},
	{"id": &"save", "node": "SaveButton", "label": "Save Game", "glyph": &"save"},
	{"id": &"invite", "node": "InviteButton", "label": "Invite friends", "glyph": &"friends"},
	{"id": &"lobby", "node": "LobbyButton", "label": "Lobby", "glyph": &"crew"},
	{"id": &"stuck", "node": "StuckButton", "label": "I'm Stuck", "glyph": &"stuck_runner"},
	{"id": &"report", "node": "ReportButton", "label": "Report a Bug", "glyph": &"bug"},
	{"id": &"leave", "node": "DisconnectButton", "label": "Leave session", "glyph": &"leave"},
	{"id": &"quit", "node": "QuitButton", "label": "Quit Game", "glyph": &"power"},
]

var resume_button: HubTile
var settings_button: HubTile
var difficulty_button: HubTile
var save_button: HubTile
var invite_button: HubTile
var lobby_button: HubTile
var stuck_button: HubTile
var report_button: HubTile
var disconnect_button: HubTile
var quit_button: HubTile

## Every connected player, above the keys: a framed avatar in their ping
## colour, the name, then HOST or the ping; yours is lit. The host gets an X
## on the others' cards to kick them.
var _players_bar: Control
var _players_row: HBoxContainer
var _column: VBoxContainer
## The keys ([constant KEYS] order) in [method columns] columns; hidden keys
## take no cell.
var _actions: GridContainer
## Key id -> [HubTile].
var _keys: Dictionary = {}
var _page: Control
## Peer ids the cards were built for.
var _card_ids: Array = []
var _unfold: Tween
## Set while the menu itself moves focus (no hover tick).
var _quiet_focus := false
## The key that opened Settings / Report a Bug: focus goes back to it.
var _return_key: HubTile
## Picker tiles: their size, the plate high to leave the description room,
## the description's size.
const DIFF_TILE := Vector2(232, 316)
const DIFF_PLATE_Y := 0.33
const DIFF_HINT_PX := 14
## After a pick, before the card closes (the light moves over first).
const DIFF_PICK_HOLD := 0.24
## The difficulty picker, built on first use: {dim, card, tiles (EASY,
## MEDIUM, HARD), back}.
var _diff: Dictionary = {}
var _diff_tween: Tween
## Bakes the crew's faces ([ContactPortrait]); made when one is missing,
## freed once every bake is in.
var _studio: ContactPortrait
## Look keys being baked.
var _baking: Dictionary = {}
## Peer id -> the look key ([method ContactPortrait.player_key]) its card shows.
var _face_keys: Dictionary = {}


func _init() -> void:
	direct_page = PAGE
	desk_alpha = 0.86


func _extra_pages() -> Array[Dictionary]:
	return [{"id": PAGE, "label": "PAUSED", "hint": ""}]


func _is_immersive(_id: StringName) -> bool:
	return true


func _build_app_body(id: StringName) -> Control:
	if id != PAGE:
		return null
	_page = Control.new()
	_page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.offset_top = TOP_BAR_H
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page.add_child(center)
	_column = VBoxContainer.new()
	_column.name = "Column"
	_column.alignment = BoxContainer.ALIGNMENT_CENTER
	_column.add_theme_constant_override("separation", 30)
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(_column)

	_players_row = HBoxContainer.new()
	_players_row.name = "PlayersBar"
	_players_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_players_row.add_theme_constant_override("separation", 12)
	_players_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(_players_row)
	_players_bar = _players_row

	_actions = GridContainer.new()
	_actions.name = "Actions"
	_actions.columns = grid_columns(KEYS.size())
	_actions.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_actions.add_theme_constant_override("h_separation", int(TILE_GAP))
	_actions.add_theme_constant_override("v_separation", int(TILE_GAP))
	_actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(_actions)
	for row: Dictionary in KEYS:
		var k := HubTile.new()
		k.name = String(row["node"])
		k.icon_only = true
		k.caption = String(row["label"])
		k.glyph = StringName(row["glyph"])
		k.custom_minimum_size = Vector2(TILE_MAX, TILE_MAX)
		_actions.add_child(k)
		# Keys take focus (keyboard); the mouse or the pad's hover moves it.
		k.mouse_entered.connect(_on_key_hovered.bind(k))
		k.focus_entered.connect(_on_key_focused.bind(k))
		_keys[StringName(row["id"])] = k
	resume_button = _keys[&"resume"]
	settings_button = _keys[&"settings"]
	difficulty_button = _keys[&"difficulty"]
	save_button = _keys[&"save"]
	invite_button = _keys[&"invite"]
	lobby_button = _keys[&"lobby"]
	stuck_button = _keys[&"stuck"]
	report_button = _keys[&"report"]
	disconnect_button = _keys[&"leave"]
	quit_button = _keys[&"quit"]
	_page.resized.connect(_fit_grid)
	return _page


func _on_ready_configured() -> void:
	super._on_ready_configured()
	# %ResumeButton etc. keep working for tests and tools.
	for key: HubTile in _keys.values():
		key.owner = self
		key.unique_name_in_owner = true
	resume_button.pressed.connect(close)
	settings_button.pressed.connect(_on_settings)
	difficulty_button.pressed.connect(_on_difficulty)
	save_button.pressed.connect(_on_save)
	invite_button.pressed.connect(_on_invite)
	lobby_button.pressed.connect(_on_lobby)
	stuck_button.pressed.connect(_on_stuck)
	report_button.pressed.connect(_on_report)
	disconnect_button.pressed.connect(_on_disconnect)
	quit_button.pressed.connect(_on_quit)
	Net.peer_list_changed.connect(func() -> void:
		if is_open:
			_refresh_players()
			# Someone got in (a SOLO port still takes one LAN link): run again.
			UIManager.refresh_pause())
	GameState.difficulty_changed.connect(func(_level: int) -> void:
		_refresh_key_looks()
		_light_difficulty())


## BACK would only say Resume again; the X stays.
func _refresh_top_stats() -> void:
	if _back_button != null:
		_back_button.visible = false
	if _top_hint != null:
		_top_hint.text = _session_text()
	# Twice a second: a look that changed (or a body that showed up) redraws.
	if is_open:
		_check_faces()


func _session_text() -> String:
	if not Net.is_online():
		return ""
	return "%s  ·  %s" % [Loc.text("HOST" if Net.is_server() else "CLIENT"), "STEAM" if Net.using_steam() else "LAN"]


# --------------------------------------------------------------------------
# Grid
# --------------------------------------------------------------------------

## Columns for [param count] keys: as few rows of at most [constant ROW_MAX]
## as fit them, the keys shared out evenly so the last row is at most one key
## short (3 + 3 for a client's six, 4 + 4 for a solo / LAN host's eight, 5 + 5 for
## a Steam host's ten, 4 + 3 for seven), never a near-empty last row.
static func grid_columns(count: int) -> int:
	var rows := maxi(1, ceili(float(count) / float(ROW_MAX)))
	return maxi(1, ceili(float(count) / float(rows)))


## The keys on screen, in grid order.
func keys_shown() -> Array[HubTile]:
	var out: Array[HubTile] = []
	for row: Dictionary in KEYS:
		var key := _keys[StringName(row["id"])] as HubTile
		if key.visible:
			out.append(key)
	return out


func key_tile(id: StringName) -> HubTile:
	return _keys.get(id, null) as HubTile


func columns() -> int:
	return grid_columns(keys_shown().size())


## Sizes the keys to the page (window size and UI scale) and sets the grid's
## [method columns]; then links the keys for keyboard focus.
func _fit_grid() -> void:
	if _actions == null:
		return
	var shown := keys_shown()
	var cols := grid_columns(shown.size())
	var rows := ceili(float(shown.size()) / float(cols))
	var view := _page.size if _page.size.x > 1.0 else get_viewport_rect().size
	var avail_w := view.x - EDGE * 4.0
	var above := _players_row.get_combined_minimum_size().y
	var avail_h := view.y - TOP_BAR_H - EDGE * 2.0 - above - 30.0
	var side := minf((avail_w - TILE_GAP * (cols - 1)) / float(cols),
		(avail_h - TILE_GAP * (rows - 1)) / float(maxi(rows, 1)))
	side = floorf(clampf(side, TILE_MIN, TILE_MAX))
	for k: HubTile in _keys.values():
		k.custom_minimum_size = Vector2(side, side)
	_actions.columns = cols
	_link_focus(shown, cols)


## Keyboard focus moves across the grid like the eye does: left / right in
## reading order (wrapping), up / down along the column (past the end of a
## shorter last row, to its last key), and stops at the edges.
func _link_focus(shown: Array[HubTile], cols: int) -> void:
	var n := shown.size()
	for i in n:
		var k := shown[i]
		var r := i / cols
		k.focus_neighbor_left = k.get_path_to(shown[posmod(i - 1, n)])
		k.focus_neighbor_right = k.get_path_to(shown[posmod(i + 1, n)])
		k.focus_previous = k.focus_neighbor_left
		k.focus_next = k.focus_neighbor_right
		k.focus_neighbor_top = k.get_path_to(_nearest_in_row(shown, cols, r - 1, i))
		k.focus_neighbor_bottom = k.get_path_to(_nearest_in_row(shown, cols, r + 1, i))


## The key of row [param row] in key [param from]'s column (the row's last
## key when it is shorter); the key itself when there is no such row.
func _nearest_in_row(shown: Array[HubTile], cols: int, row: int, from: int) -> HubTile:
	var n := shown.size()
	var rows := ceili(float(n) / float(cols))
	if row < 0 or row >= rows:
		return shown[from]
	return shown[mini(row * cols + from % cols, n - 1)]


# --------------------------------------------------------------------------
# Focus
# --------------------------------------------------------------------------

func _on_key_hovered(k: HubTile) -> void:
	if not k.has_focus():
		_quiet_focus = true
		k.grab_focus()
		_quiet_focus = false


func _on_key_focused(k: HubTile) -> void:
	# The mouse's hover already ticked; keyboard steps tick here.
	if not _quiet_focus and not k.is_hovered():
		Sfx.play_ui(&"ui_menu_hover", -16.0)


## The focused key, or null.
func focused_key() -> HubTile:
	var owner_now := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	return owner_now as HubTile if owner_now != null and _keys.values().has(owner_now) else null


## [param k]'s caption as the key shows it, for tools and tests: the caps
## name, then " · " and the state line when it has one ("LOBBY · PUBLIC").
func key_name(k: HubTile) -> String:
	var state := k.hint_text()
	return k.caption_text() + ("" if state.is_empty() else " · " + state)


## The focused key's [method key_name], "" when none.
func focused_name() -> String:
	var k := focused_key()
	return key_name(k) if k != null else ""


## Lobby and difficulty keys show their state in the glyph and the state line.
func _refresh_key_looks() -> void:
	lobby_button.glyph = &"globe" if Net.lobby_public else &"crew"
	lobby_button.hint = "PUBLIC" if Net.lobby_public else "FRIENDS ONLY"
	difficulty_button.glyph = StringName("difficulty_%d" % Difficulty.clamp_level(GameState.difficulty))
	difficulty_button.hint = Difficulty.label_of(GameState.difficulty)
	difficulty_button.hint_context = Difficulty.CONTEXT
	lobby_button.queue_redraw()
	difficulty_button.queue_redraw()


## After the keys unfolded: focus Resume (back from Settings / Report a Bug,
## the key that opened it), unless the mouse got to a key first. On the pad
## its focus moves there too.
func _settle_focus() -> void:
	if not is_open or not _panel.visible:
		return
	var pick := _return_key if _return_key != null and _return_key.visible else resume_button
	_return_key = null
	if Pad.nav_active():
		if Pad.nav.target_control() != pick:
			Pad.nav.focus(pick)
	elif focused_key() != null:
		return
	_quiet_focus = true
	pick.grab_focus()
	_quiet_focus = false


## The pad starts on the focused key (Resume on open); on the difficulty
## picker, the level in force.
func pad_first() -> Control:
	if difficulty_open():
		return difficulty_tile(GameState.difficulty)
	var k := focused_key()
	return k if k != null else resume_button


func _input(event: InputEvent) -> void:
	super._input(event)
	if not is_open or not _panel.visible:
		return
	# Esc on the Quit Game card answers no, not the menu.
	if asking():
		if event.is_action_pressed(&"ui_pause"):
			_answer(false)
			get_viewport().set_input_as_handled()
		return
	# Esc on the picker closes the picker, not the menu.
	if difficulty_open():
		if event.is_action_pressed(&"ui_pause"):
			_close_difficulty()
			get_viewport().set_input_as_handled()
		return
	if not event is InputEventKey or not event.is_pressed():
		return
	# Arrows with no key focused (the keys still unfolding) start on Resume.
	if focused_key() == null and (event.is_action(&"ui_left") or event.is_action(&"ui_right")
			or event.is_action(&"ui_up") or event.is_action(&"ui_down")):
		resume_button.grab_focus()
		get_viewport().set_input_as_handled()


# --------------------------------------------------------------------------
# Players
# --------------------------------------------------------------------------

## Rebuilds the cards when someone joins or leaves; a ping round (every
## [constant Net.PING_SECONDS]) only rewrites the ping lines.
func _refresh_players() -> void:
	if _players_row == null:
		return
	var ids: Array = Net.peers.keys()
	ids.sort()
	if ids.is_empty():
		ids = [Net.local_id()]
	if ids == _card_ids and _players_row.get_child_count() == ids.size():
		for id: Variant in ids:
			var ping := _players_row.get_node_or_null(NodePath("Player_%d/Box/Ping" % int(id))) as Label
			if ping != null:
				_show_ping(ping, int(id))
		return
	_card_ids = ids
	for child: Node in _players_row.get_children():
		_players_row.remove_child(child)
		child.queue_free()
	for id: Variant in ids:
		_players_row.add_child(_player_card(int(id), ids.size() > 1))


func _show_ping(label: Label, id: int) -> void:
	var ping := Net.peer_ping(id)
	label.text = "— ms" if ping < 0 else "%d ms" % ping
	label.add_theme_color_override("font_color", UITheme.TEXT_MUTED if ping < 0
		else (UITheme.GOOD if ping < 80 else (UITheme.WARN if ping < 160 else UITheme.ERROR)))


func _player_card(id: int, crew: bool) -> Control:
	var you := id == Net.local_id()
	var card := PanelContainer.new()
	card.name = "Player_%d" % id
	card.custom_minimum_size = PLAYER_CARD
	card.mouse_filter = Control.MOUSE_FILTER_PASS
	card.add_theme_stylebox_override("panel", _list_card_style(you))
	var box := VBoxContainer.new()
	box.name = "Box"
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 4)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	var avatar := PlayerAvatar.new()
	avatar.name = "Avatar"
	avatar.color = PingMarker.color_for(id)
	avatar.custom_minimum_size = AVATAR
	avatar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(avatar)
	_show_face(avatar, id)
	var name_text := Net.peer_name(id) if Net.peers.has(id) else GameConfig.player_name
	var name_label := _label(name_text, UITheme.FONT_MD, UITheme.TEXT, true)
	name_label.name = "Name"
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.custom_minimum_size = Vector2(PLAYER_CARD.x - 24.0, 0)
	box.add_child(name_label)
	# One small line: HOST on the host, the ping on everyone else. Alone,
	# nothing.
	var note := _label("", UITheme.FONT_SM, UITheme.TEXT_MUTED, true)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.custom_minimum_size = Vector2(0, 16)
	if crew and id == 1:
		note.name = "Host"
		note.text = "HOST"
	elif crew:
		note.name = "Ping"
		_show_ping(note, id)
	note.visible = crew
	box.add_child(note)
	if Net.is_server() and id != 1:
		var kick := Button.new()
		kick.name = "Kick"
		kick.focus_mode = Control.FOCUS_NONE
		UITheme.style_close_button(kick)
		kick.tooltip_text = "Kick %s" % name_text
		kick.size_flags_horizontal = Control.SIZE_SHRINK_END
		kick.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		kick.custom_minimum_size = Vector2(24, 24)
		kick.pressed.connect(func() -> void:
			Net.kick(id)
			UIManager.toast("%s was kicked." % name_text, UIManager.ToastKind.WARN, 2.0))
		Juicy.attach(kick)
		card.add_child(kick)
	return card


## The player's face ([member portrait]) framed in their colour; the person
## glyph while there is none.
class PlayerAvatar extends Control:
	var color := Color.WHITE
	var portrait: Texture2D:
		set(value):
			portrait = value
			queue_redraw()

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.03, 0.03, 0.03))
		if portrait != null:
			draw_texture_rect(portrait, r, false)
		else:
			HubTile.paint_glyph(self, &"person", size * 0.5 + Vector2(0, 2), size.x * 0.34, color, Color.BLACK)
		draw_rect(r, Color(color, 0.6), false, 1.0)
		HubTile.brackets(self, r.grow(-3.0), 10.0, color)


# --------------------------------------------------------------------------
# Faces
# --------------------------------------------------------------------------

## [param id]'s body, or null (not spawned yet).
func _player_of(id: int) -> Player:
	var player := NetUtil.player_for_peer(id)
	if player != null and not player.is_queued_for_deletion():
		return player
	if id == Net.local_id():
		return UIManager.local_player as Player
	return null


## The card's face for [param id]'s look now: the baked picture, else the
## glyph while it bakes (or for good, with no body to read).
func _show_face(avatar: PlayerAvatar, id: int) -> void:
	var player := _player_of(id)
	var key := ContactPortrait.player_key(player) if player != null else ""
	var old := String(_face_keys.get(id, ""))
	_face_keys[id] = key
	if not old.is_empty() and old != key and not _face_keys.values().has(old):
		ContactPortrait.forget(old)
	avatar.portrait = ContactPortrait.cached(key) if not key.is_empty() else null
	if player != null and avatar.portrait == null:
		_bake_face(player, key)


## Re-reads every card's look; a changed one (a new outfit, a body that just
## spawned) gets its new face.
func _check_faces() -> void:
	if _players_row == null:
		return
	for card: Node in _players_row.get_children():
		var id := String(card.name).trim_prefix("Player_").to_int()
		var avatar := card.get_node_or_null(^"Box/Avatar") as PlayerAvatar
		if avatar == null:
			continue
		var player := _player_of(id)
		var key := ContactPortrait.player_key(player) if player != null else ""
		if key != String(_face_keys.get(id, "")) \
				or (avatar.portrait == null and not key.is_empty() and ContactPortrait.cached(key) != null):
			_show_face(avatar, id)


func _bake_face(player: Player, key: String) -> void:
	if _baking.has(key):
		return
	_baking[key] = true
	if _studio == null:
		_studio = ContactPortrait.new()
		_studio.name = "FaceStudio"
		_studio.faces = true
		add_child(_studio)
	var studio := _studio
	await studio.bake_player(player)
	_baking.erase(key)
	if _baking.is_empty() and _studio == studio:
		# Every face is in: the studio (its viewport and World3D) goes.
		_studio = null
		studio.queue_free()
	_check_faces()


## The cards' pictures, for tests and captures: peer id -> Texture2D or null.
func player_faces() -> Dictionary:
	var out := {}
	if _players_row == null:
		return out
	for card: Node in _players_row.get_children():
		var avatar := card.get_node_or_null(^"Box/Avatar") as PlayerAvatar
		if avatar != null:
			out[String(card.name).trim_prefix("Player_").to_int()] = avatar.portrait
	return out


## True while a face is still being drawn.
func faces_baking() -> bool:
	return not _baking.is_empty()


# --------------------------------------------------------------------------
# Open / close
# --------------------------------------------------------------------------

## SOLO only: the world stops while the menu is up (NPCs, cars, physics, the
## day clock, heist timers, hunger). A hosted session keeps running, even with
## the host alone in a lobby somebody may join; so does a client.
func wants_pause() -> bool:
	return Net.solo_session and Net.is_server() and multiplayer.get_peers().is_empty()


func _on_before_open() -> void:
	_hide_difficulty()
	if asking():
		_answer(false)
	# Which keys show, before the page unfolds them.
	save_button.visible = Net.is_server()
	difficulty_button.visible = Net.is_server()
	invite_button.visible = Net.is_server() and Net.using_steam()
	lobby_button.visible = invite_button.visible
	stuck_button.visible = UIManager.local_player != null
	_refresh_key_looks()
	super._on_before_open()
	_panel.visible = true
	_card_ids = []
	_refresh_players()
	_fit_grid()


func _on_app_shown(_id: StringName) -> void:
	_unfold_column()


## The players row unfolds, then the keys one after another
## (the planner hub's [constant HubWindow.INTRO_SECONDS] beat), then focus
## settles on Resume.
func _unfold_column() -> void:
	if _column == null:
		return
	if _unfold != null and _unfold.is_valid():
		_unfold.kill()
	_fit_grid()
	Juicy.unfold_in(_players_row)
	var shown := keys_shown()
	for k: HubTile in shown:
		k.modulate.a = 0.0
	_unfold = create_tween()
	_unfold.tween_interval(0.06)
	for k: HubTile in shown:
		_unfold.tween_callback(_unfold_key.bind(k))
		_unfold.tween_interval(STAGGER)
	_unfold.tween_callback(_settle_focus)


## A key hidden since the entry started stays hidden.
func _unfold_key(k: HubTile) -> void:
	if k.visible:
		Juicy.unfold_in(k)


func _on_before_close() -> void:
	_hide_difficulty()
	super._on_before_close()
	if _unfold != null and _unfold.is_valid():
		_unfold.kill()
	var settings := UIManager.find_window(&"menu_settings")
	if settings != null and settings.is_open:
		settings.close()


# --------------------------------------------------------------------------
# Actions
# --------------------------------------------------------------------------

## The settings window is not exclusive, so it stacks on the pause menu and
## Escape / Back drop straight back here.
func _on_settings() -> void:
	var settings := UIManager.find_window(&"menu_settings")
	if settings == null:
		return
	if not settings.closed.is_connected(_on_settings_closed):
		settings.closed.connect(_on_settings_closed)
	_return_key = focused_key()
	_panel.visible = false
	UIManager.open(&"menu_settings")


func _on_settings_closed() -> void:
	if not is_open:
		return
	_panel.visible = true
	play_open_animation()
	_unfold_column()


## The host's picker: EASY, MEDIUM and HARD side by side.
func _on_difficulty() -> void:
	if not Net.is_server():
		return
	_open_difficulty()


# --------------------------------------------------------------------------
# Difficulty picker
# --------------------------------------------------------------------------

## The picker card over the dimmed menu ([method HubWindow._modal_card]):
## DIFFICULTY, a tile per level (its pips, its name, what a death costs) and
## BACK. A click on the dim, Esc or B closes it.
func _build_difficulty_card() -> void:
	var modal := _modal_card("DifficultyPicker", 0.0, _close_difficulty)  # NO_TRANSLATE
	var box := modal["box"] as VBoxContainer
	box.add_theme_constant_override("separation", 18)
	var title := _label("DIFFICULTY", UITheme.FONT_LG, UITheme.TEXT, true)
	title.name = "Title"
	box.add_child(title)
	var row := HBoxContainer.new()
	row.name = "Levels"
	row.add_theme_constant_override("separation", int(TILE_GAP))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(row)
	var tiles: Array[HubTile] = []
	for level in Difficulty.ROWS.size():
		var t := HubTile.new()
		t.name = "Level_" + Difficulty.id_of(level)
		t.caption = Difficulty.label_of(level)
		t.caption_context = Difficulty.CONTEXT
		t.hint = Difficulty.hint_of(level)
		t.hint_lines = 4
		t.hint_px = DIFF_HINT_PX
		t.plate_y = DIFF_PLATE_Y
		t.glyph = StringName("difficulty_%d" % level)
		row.add_child(t)
		# After its _ready (picture tiles take no keyboard focus there).
		t.custom_minimum_size = DIFF_TILE
		t.focus_mode = Control.FOCUS_ALL
		t.pressed.connect(_pick_difficulty.bind(level))
		t.mouse_entered.connect(_on_key_hovered.bind(t))
		t.focus_entered.connect(_on_key_focused.bind(t))
		tiles.append(t)
	for i in tiles.size():
		var t := tiles[i]
		t.focus_neighbor_left = t.get_path_to(tiles[posmod(i - 1, tiles.size())])
		t.focus_neighbor_right = t.get_path_to(tiles[posmod(i + 1, tiles.size())])
		t.focus_neighbor_top = t.get_path_to(t)
		t.focus_neighbor_bottom = t.get_path_to(t)
		t.focus_previous = t.focus_neighbor_left
		t.focus_next = t.focus_neighbor_right
	var foot := HBoxContainer.new()
	foot.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(foot)
	var back := _button("BACK", UITheme.FONT_SM)
	back.name = "Back"
	back.custom_minimum_size = Vector2(130, 40)
	back.set_meta(PadNav.LAST_META, true)
	back.pressed.connect(_close_difficulty)
	foot.add_child(back)
	UITheme.apply_tree(modal["dim"])
	_diff = {"dim": modal["dim"], "card": modal["card"], "tiles": tiles, "back": back}


func difficulty_open() -> bool:
	return not _diff.is_empty() and (_diff["dim"] as Control).visible


## The picker's tile for [param level], or null before it is built.
func difficulty_tile(level: int) -> HubTile:
	if _diff.is_empty():
		return null
	var tiles: Array = _diff["tiles"]
	return tiles[Difficulty.clamp_level(level)] as HubTile


## The picker card (null before it is built), for tests and captures.
func difficulty_card() -> Control:
	return _diff.get("card", null) as Control


## The card unfolds, then the tiles one after another; focus lands on the
## level in force.
func _open_difficulty() -> void:
	if _diff.is_empty():
		_build_difficulty_card()
	_light_difficulty()
	if _diff_tween != null and _diff_tween.is_valid():
		_diff_tween.kill()
	var tiles: Array = _diff["tiles"]
	for t: HubTile in tiles:
		t.modulate.a = 0.0
	_show_confirm_card(_diff["dim"])
	_diff_tween = create_tween()
	_diff_tween.tween_interval(0.08)
	for t: HubTile in tiles:
		_diff_tween.tween_callback(Juicy.unfold_in.bind(t))
		_diff_tween.tween_interval(STAGGER)
	_diff_tween.tween_callback(_settle_difficulty_focus)


func _settle_difficulty_focus() -> void:
	var pick := difficulty_tile(GameState.difficulty)
	var tiles: Array = _diff["tiles"]
	if difficulty_open() and pick != null and not tiles.has(get_viewport().gui_get_focus_owner()):
		_quiet_focus = true
		pick.grab_focus()
		_quiet_focus = false


## Back to the grid, focus on the Difficulty key.
func _close_difficulty() -> void:
	if not difficulty_open():
		return
	_hide_difficulty()
	Sfx.play_ui(&"ui_close", -14.0)
	if difficulty_button.visible:
		_quiet_focus = true
		difficulty_button.grab_focus()
		_quiet_focus = false


func _hide_difficulty() -> void:
	if _diff_tween != null and _diff_tween.is_valid():
		_diff_tween.kill()
	if not _diff.is_empty():
		(_diff["dim"] as Control).visible = false


## The level in force wears the picked look.
func _light_difficulty() -> void:
	if _diff.is_empty():
		return
	var tiles: Array = _diff["tiles"]
	for i in tiles.size():
		(tiles[i] as HubTile).picked = i == Difficulty.clamp_level(GameState.difficulty)


## The host applies the level (every peer hears it,
## [method GameState.server_set_difficulty]); the light moves, then the card
## closes.
func _pick_difficulty(level: int) -> void:
	if not Net.is_server() or not difficulty_open():
		return
	if level != GameState.difficulty:
		GameState.server_set_difficulty(level)
	_refresh_key_looks()
	_light_difficulty()
	var tile := difficulty_tile(level)
	if tile != null:
		Juicy.punch(tile, 1.04, 0.24)
	if _diff_tween != null and _diff_tween.is_valid():
		_diff_tween.kill()
	_diff_tween = create_tween()
	_diff_tween.tween_interval(DIFF_PICK_HOLD)
	_diff_tween.tween_callback(_close_difficulty)


## Controller B: the picker closes first, then the confirm card answers no.
func pad_back() -> bool:
	if difficulty_open():
		_close_difficulty()
		return true
	return super()


func _on_save() -> void:
	if not Net.is_server():
		UIManager.toast("Only the host can save the game.", UIManager.ToastKind.WARN)
		return
	if SaveGame.save_now():
		# The HUD's Game saved note ([HudSaveNote]) says it.
		Juicy.punch(save_button, 1.08, 0.28)
	else:
		UIManager.toast("Could not save.", UIManager.ToastKind.ERROR)


func _on_invite() -> void:
	if Net.invite_friends():
		UIManager.toast("Steam overlay: pick a friend to invite.", UIManager.ToastKind.INFO, 2.2)
	else:
		UIManager.toast("Invite is only available in a Steam session.", UIManager.ToastKind.WARN)


## The glyph and the state line say the new state; no toast.
func _on_lobby() -> void:
	Net.set_lobby_public(not Net.lobby_public)
	_refresh_key_looks()


## Back to the crib (during a heist or mission: open ground nearby): refused
## here with a toast when the local rules already say no (the host checks
## again), else the menu closes and the host moves us.
func _on_stuck() -> void:
	var player := UIManager.local_player as Player
	if player == null:
		return
	var why := player.unstuck_blocker()
	if not why.is_empty():
		UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)
		return
	close()
	player.request_unstuck()


func _on_disconnect() -> void:
	close()
	# Saving and rebuilding the title world stalls a moment: card up first.
	var screen := LoadingScreen.current
	if screen != null and DisplayServer.get_name() != "headless":
		screen.begin()
		screen.set_status("Saving" if Net.is_server() and SaveGame.enabled else "Leaving")
		await get_tree().process_frame
		await get_tree().process_frame
	Net.leave("You left the session.")


## Quit Game asks first on the confirm card ([method HubWindow.ask]); Esc,
## B or a click on the dim says no.
func _on_quit() -> void:
	ask("QUIT GAME?", "Unsaved progress may be lost.", "QUIT", _quit_now)


## Leaves the way Leave session does ([method NetManager.leave]: a host saves
## the game, a client's host saves its tenant), keeps the settings, then
## closes the game.
func _quit_now() -> void:
	close()
	var screen := LoadingScreen.current
	if Net.is_online() and screen != null and DisplayServer.get_name() != "headless":
		screen.begin()
		screen.set_status("Saving" if Net.is_server() and SaveGame.enabled else "Leaving")
		await get_tree().process_frame
		await get_tree().process_frame
	Net.leave("")
	GameConfig.save_settings()
	get_tree().quit()


## Report a Bug stacks like Settings: this page steps aside until it closes.
## The screenshot it offers was taken as this menu opened ([BugReportWindow]).
func _on_report() -> void:
	var report := UIManager.find_window(&"bug_report")
	if report == null:
		return
	if not report.closed.is_connected(_on_settings_closed):
		report.closed.connect(_on_settings_closed)
	_return_key = focused_key()
	_panel.visible = false
	UIManager.open(&"bug_report")
