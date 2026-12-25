extends Node

## Autoload: UIManager
##
## Single owner of window state, mouse capture, pause and HUD chat. Any window
## that extends JuicyWindow registers itself here automatically, so opening one
## from anywhere is just: UIManager.open(&"inventory"). Toasts are a line
## under the crosshair during play ([HudToasts]) and a top [ToastCard] over
## windows or on the title screen. Also relays the crew's map markers
## ([method share_map_marker]).

signal window_stack_changed
signal gameplay_focus_changed(captured: bool)
signal local_player_changed(player: Node)

enum ToastKind { INFO, GOOD, WARN, ERROR }

const TOAST_LIFETIME := 3.0
const MAX_TOASTS := 6
## Top of the [ToastCard] column (px from the top of the screen).
const TOAST_TOP := 64.0
## Gap kept under the HUD's objective card while one plays.
const TOAST_UNDER_CARD_GAP := 8.0
## Green toasts kept for the crosshair line while it cannot show.
const HELD_TOASTS_MAX := 3

var windows: Dictionary = {}          ## StringName -> JuicyWindow
var open_stack: Array[JuicyWindow] = []
## True while the player is in the 3D world (as opposed to the main menu).
var gameplay_active: bool = false
var cinematic: bool = false
## The mouse mode the game set last ([method refresh_mouse_mode]); headless
## always reports a visible mouse, so tests read this.
var mouse_mode_wanted: Input.MouseMode = Input.MOUSE_MODE_VISIBLE
## The avatar this machine controls. Set by Player when it spawns.
var local_player: Node = null

var _toast_layer: CanvasLayer
var _toast_anchor: Control
var _toast_box: VBoxContainer
## Green (GOOD) toasts from play while the crosshair line could not show (a
## window up, the HUD hidden): `{text, seconds}`. They wait for the line
## ([method flush_held_toasts]) instead of a top card, which sat on the HUD's
## objective card.
var _held_toasts: Array[Dictionary] = []
## Host: every player's map marker this session, peer id -> world (the host's
## own too), for late joiners.
var _map_markers: Dictionary = {}
var _item_tip: ItemTooltip
var _map_toggle_frame := -1
var _phone_toggle_frame := -1
var _chat: HudChat
var _toasts: HudToasts
var _chat_cool_at := 0
var _cursor_reassert_queued := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_toast_layer()
	GameCursor.install(self)
	set_process(false)
	get_tree().process_frame.connect(_guard_cursor)
	get_tree().root.size_changed.connect(_on_window_resized)
	if Net != null:
		Net.peer_ready.connect(_on_peer_ready_markers)
		Net.peer_left.connect(_on_peer_left_markers)
		Net.session_started.connect(_reset_map_markers)
		Net.session_ended.connect(func(_reason: String) -> void: _reset_map_markers())


## Keeps the top cards clear of the HUD's objective card during play: while
## one plays the column sits under it. Runs only while cards are up.
func _process(delta: float) -> void:
	if _toast_box == null or _toast_box.get_child_count() == 0:
		set_process(false)
		return
	var top := toast_column_top()
	var y := lerpf(_toast_anchor.offset_top, top, clampf(delta * 14.0, 0.0, 1.0))
	if absf(y - top) < 0.5:
		y = top
	_toast_anchor.offset_top = y
	_toast_anchor.offset_bottom = y + 336.0


## Where the top cards' column should start: [constant TOAST_TOP], or under
## the HUD's objective card while one plays in a session.
func toast_column_top() -> float:
	var top := TOAST_TOP
	if gameplay_active:
		var hud := hud_node()
		if hud != null and hud.visible and hud.has_method(&"top_card_bottom"):
			var bottom := float(hud.call(&"top_card_bottom"))
			if bottom > 0.0:
				top = maxf(top, bottom + TOAST_UNDER_CARD_GAP)
	return top


func _build_toast_layer() -> void:
	_toast_layer = CanvasLayer.new()
	_toast_layer.layer = 120
	_toast_layer.name = "ToastLayer"
	add_child(_toast_layer)

	var anchor := Control.new()
	anchor.set_anchors_preset(Control.PRESET_TOP_WIDE)
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor.offset_top = TOAST_TOP
	anchor.offset_bottom = TOAST_TOP + 336.0
	_toast_layer.add_child(anchor)
	_toast_anchor = anchor

	_toast_box = VBoxContainer.new()
	_toast_box.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_toast_box.alignment = BoxContainer.ALIGNMENT_BEGIN
	_toast_box.add_theme_constant_override("separation", 6)
	_toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor.add_child(_toast_box)

	_item_tip = ItemTooltip.new()
	_item_tip.name = "ItemTooltip"
	_toast_layer.add_child(_item_tip)


# --------------------------------------------------------------------------
# Window registry
# --------------------------------------------------------------------------

func register_window(w: JuicyWindow) -> void:
	windows[w.window_id] = w
	w.tree_exiting.connect(func() -> void: unregister_window(w))


func unregister_window(w: JuicyWindow) -> void:
	open_stack.erase(w)
	if windows.get(w.window_id) == w:
		windows.erase(w.window_id)
	_refresh_focus()


func find_window(id: StringName) -> JuicyWindow:
	return windows.get(id, null)


func has_window(id: StringName) -> bool:
	return windows.has(id)


func open(id: StringName) -> void:
	if id == &"debt":
		open_character_sheet(&"quests")
		return
	var w := find_window(id)
	if w == null:
		push_warning("UIManager: no window registered as '%s'" % id)
		return
	if w.exclusive:
		for other: JuicyWindow in open_stack.duplicate():
			if other != w and other.exclusive:
				other.close()
	w.open()


func set_cinematic(on: bool) -> void:
	cinematic = on
	_refresh_focus()


## Tab is `inventory`, `skills`, `quests`, or `map`.
## `ipod` stays on the phone. `map` is the fullscreen overhead camera.
## Other tabs open the sheet with the phone underneath so RMB returns to it.
func open_character_sheet(tab: StringName = &"inventory") -> void:
	if tab == &"ipod":
		_open_phone_page(&"ipod")
		return
	if tab == &"map":
		open_map()
		return
	var phone := find_window(&"phone")
	if phone != null and not phone.is_open:
		phone.open()
	var sheet := find_window(&"inventory") as InventoryWindow
	if sheet != null:
		sheet.set_tab(tab)
	open(&"inventory")


func open_map() -> void:
	open(&"map")


func toggle_map() -> void:
	if not gameplay_active:
		return
	var frame := Engine.get_process_frames()
	if _map_toggle_frame == frame:
		return
	_map_toggle_frame = frame
	var pause := find_window(&"pause")
	if pause != null and pause.is_open:
		return
	var map := find_window(&"map")
	if map != null and map.is_open:
		map.close()
	else:
		open_map()


func _open_phone_page(page: StringName) -> void:
	var sheet := find_window(&"inventory")
	if sheet != null and sheet.is_open:
		sheet.close()
	var phone := find_window(&"phone") as PhoneWindow
	if phone == null:
		push_warning("UIManager: no window registered as 'phone'")
		return
	if not phone.is_open:
		open(&"phone")
	phone.show_page(page)


## TAB: open the inventory sheet straight away, or put it away (and the
## phone too, when the sheet was opened from it).
func toggle_inventory() -> void:
	var map := find_window(&"map")
	var phone := find_window(&"phone")
	if map != null and map.is_open:
		map.close()
		if phone != null and phone.is_open:
			phone.close()
		return
	for w: JuicyWindow in open_stack:
		if w.exclusive and w.window_id != &"inventory":
			return
	var sheet := find_window(&"inventory") as InventoryWindow
	if sheet == null:
		push_warning("UIManager: no window registered as 'inventory'")
		return
	if sheet.is_open:
		sheet.close()
		if phone != null and phone.is_open:
			phone.close()
		return
	if phone != null and phone.is_open:
		phone.close()
	sheet.set_tab(&"inventory")
	open(&"inventory")


## Q: bring the phone up, or put it away. From an open sheet it swaps to the
## phone, unless the sheet was opened from the phone (then both go away).
## Both [Player] (in the game view) and [method _unhandled_input] (the root)
## call it; the first one in a frame wins.
func toggle_phone() -> void:
	var frame := Engine.get_process_frames()
	if _phone_toggle_frame == frame:
		return
	_phone_toggle_frame = frame
	var map := find_window(&"map")
	var phone := find_window(&"phone")
	if map != null and map.is_open:
		map.close()
		if phone != null and phone.is_open:
			phone.close()
		return
	# Only a window that is really up holds the phone back, not one still
	# folding away after its X.
	for w: JuicyWindow in open_stack:
		if w.exclusive and w.is_open and w.window_id != &"inventory":
			return
	if phone == null:
		push_warning("UIManager: no window registered as 'phone'")
		return
	var sheet := find_window(&"inventory")
	if sheet != null and sheet.is_open:
		sheet.close()
		if phone.is_open:
			phone.close()
		else:
			open(&"phone")
		return
	if phone.is_open:
		phone.close()
	else:
		open(&"phone")


## What [method Player._unhandled_input] allows before it reaches the phone
## key: a live local body, not dead, downed or in a ragdoll.
func _phone_key_works() -> bool:
	if not gameplay_active or is_chat_composing() or get_tree().paused:
		return false
	var p := local_player as Player if is_instance_valid(local_player) else null
	return p != null and not p.is_dead() and not p.is_ragdolling()


func open_tutorial(sequence_id: StringName = &"intro") -> void:
	var window := find_window(&"tutorial") as TutorialWindow
	if window == null:
		push_warning("UIManager: tutorial window is not registered")
		return
	window.play(sequence_id)
	open(&"tutorial")


func close(id: StringName) -> void:
	var w := find_window(id)
	if w != null:
		w.close()


func toggle(id: StringName) -> void:
	var w := find_window(id)
	if w == null:
		push_warning("UIManager: no window registered as '%s'" % id)
		return
	if w.is_open:
		w.close()
	else:
		open(id)


func close_all() -> void:
	for w: JuicyWindow in open_stack.duplicate():
		w.close()


func has_blocking_window() -> bool:
	for w: JuicyWindow in open_stack:
		if w.blocks_gameplay:
			return true
	return false


func notify_window_opened(w: JuicyWindow) -> void:
	if not open_stack.has(w):
		open_stack.append(w)
	_refresh_focus()
	window_stack_changed.emit()


func notify_window_closed(w: JuicyWindow) -> void:
	open_stack.erase(w)
	hide_item_tip()
	_refresh_focus()
	window_stack_changed.emit()


# --------------------------------------------------------------------------
# Focus, mouse and pause
# --------------------------------------------------------------------------

func set_gameplay_active(active: bool) -> void:
	gameplay_active = active
	if not active:
		_held_toasts.clear()
		local_player = null
		local_player_changed.emit(null)
		if _chat != null:
			_chat.cancel_compose()
	_refresh_focus()


func set_local_player(player: Node) -> void:
	local_player = player
	if player != null and not player.tree_exiting.is_connected(_on_local_player_exiting):
		player.tree_exiting.connect(_on_local_player_exiting.bind(player), CONNECT_ONE_SHOT)
	local_player_changed.emit(player)


## The body is leaving (session over, host gone, world torn down): forget it
## before it is freed, so per-frame HUD reads see null, not a dead object.
func _on_local_player_exiting(player: Node) -> void:
	if local_player != player:
		return
	local_player = null
	local_player_changed.emit(null)


func _refresh_focus() -> void:
	refresh_pause()

	var capture := _wants_capture()
	refresh_mouse_mode()
	if capture:
		hide_item_tip()
	gameplay_focus_changed.emit(capture)


## Freezes the tree while an open window asks for it ([method
## JuicyWindow.wants_pause]: the character creator; the pause menu in SOLO).
func refresh_pause() -> void:
	var should_pause := false
	for w: JuicyWindow in open_stack:
		if is_instance_valid(w) and w.wants_pause():
			should_pause = true
	get_tree().paused = should_pause


func _wants_capture() -> bool:
	return gameplay_active and not has_blocking_window() \
			and not cinematic and not is_chat_composing()


## Captured in play; free in windows, but hidden while the controller moves
## focus there ([method Pad.nav_active]).
func refresh_mouse_mode() -> void:
	var wanted := Input.MOUSE_MODE_CAPTURED
	if not _wants_capture():
		wanted = Input.MOUSE_MODE_HIDDEN if Pad.nav_active() else Input.MOUSE_MODE_VISIBLE
	mouse_mode_wanted = wanted
	if Input.mouse_mode != wanted:
		Input.mouse_mode = wanted


## A cursor UI is up (a window, the title screen): the pointer must show,
## unless the controller is moving focus there ([method Pad.nav_active]).
func cursor_ui_up() -> bool:
	return not cinematic and not _wants_capture()


## Every frame: whatever set the mouse mode last (a casino table or the build
## panel letting go, a cinematic that ended under a window), a cursor UI keeps
## the mode it wants. Skipped in play, where those own the cursor.
func _guard_cursor() -> void:
	if not cursor_ui_up() or DisplayServer.get_name() == "headless":
		return
	if Input.mouse_mode != mouse_mode_wanted:
		refresh_mouse_mode()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_on_window_focus_in()


## Back from an alt-tab or a click in another window: with a cursor UI up the
## mouse takes over from the pad and the cursor is shown again.
func _on_window_focus_in() -> void:
	reassert_cursor(true)


## Fullscreen toggled, a monitor or DPI change: the cursor image is set again
## (once per frame however many resizes arrive).
func _on_window_resized() -> void:
	if _cursor_reassert_queued:
		return
	_cursor_reassert_queued = true
	(func() -> void:
		_cursor_reassert_queued = false
		reassert_cursor(false)).call_deferred()


## Shows the cursor again while a cursor UI is up: sets the cursor image anew
## and cycles the mouse mode so the OS draws it (an exclusive fullscreen
## window can come back from an alt-tab or a mode switch without it). With
## [param take_from_pad] the mouse also becomes the device in use, so the pad's
## hidden-cursor focus mode lets go ([method Pad.set_using_pad]).
func reassert_cursor(take_from_pad: bool) -> void:
	if not cursor_ui_up():
		return
	if take_from_pad and Pad.using_pad:
		Pad.set_using_pad(false)
	if DisplayServer.get_name() == "headless":
		refresh_mouse_mode()
		return
	GameCursor.sync()
	GameCursor.reapply()
	if mouse_mode_wanted == Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	refresh_mouse_mode()


## True when the player is free to look around and act in the world.
func gameplay_has_focus() -> bool:
	return gameplay_active and not has_blocking_window() and not cinematic \
			and not is_chat_composing()


## True when WASD may walk / drive: gameplay focus, or only windows that let
## movement through are open (the phone). Not while the controller is in a
## menu (the cursor or focus navigation, [method Pad.menu_active]).
func movement_has_focus() -> bool:
	if not gameplay_active or cinematic or is_chat_composing():
		return false
	if Pad.menu_active():
		return false
	for w: JuicyWindow in open_stack:
		if w.blocks_gameplay and not w.allows_movement:
			return false
	return true


## True when [param event] (E / pad X) may get a rider out of the car even
## though a window is up (phone, bag, heist summary): exiting is never locked.
## Only typing in chat, a cinematic, the car customize view (it parks and
## frames the car itself) or a controller working a menu hold it.
func vehicle_exit_has_focus(event: InputEvent) -> bool:
	if not gameplay_active or cinematic or is_chat_composing():
		return false
	if Pad.is_pad_event(event) and Pad.menu_active():
		return false
	var customize := find_window(&"car_customize")
	return customize == null or not open_stack.has(customize)


func _unhandled_input(event: InputEvent) -> void:
	# Interact is handled here on purpose: the player lives inside the low-res
	# SubViewport, and keyboard events can miss that tree. This autoload sits
	# on the root viewport, so E always arrives.
	if event.is_echo():
		return
	if event.is_action_pressed(&"interact") and not gameplay_has_focus():
		var seated := local_player as Player
		# Seated with the phone up (it lets the player walk): E still stands.
		if seated != null and seated.is_sitting() and movement_has_focus():
			seated.try_stand()
			get_viewport().set_input_as_handled()
			return
		# In a car E always gets out, over the phone, the bag or a heist card.
		if seated != null and seated.is_in_vehicle() and vehicle_exit_has_focus(event):
			seated.try_exit_vehicle()
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed(&"interact") and gameplay_has_focus():
		var p := local_player as Player
		if p != null and p.is_sitting():
			p.try_stand()
			get_viewport().set_input_as_handled()
			return
		if p != null and p.is_in_vehicle():
			p.try_exit_vehicle()
			get_viewport().set_input_as_handled()
			return
		if p != null and p.is_playing_billiards():
			p.try_leave_billiards()
			get_viewport().set_input_as_handled()
			return
		# Pushing a cart: E lets go here too, or with nothing aimed at the
		# cart stayed in the hands when the key missed the player's tree. Not
		# when the player already used this press (it just gripped the cart).
		if p != null and p.is_pushing_cart() and p.interaction != null \
				and not p.interaction.press_used() and not p.is_drawing_board() \
				and p.cart.handle_local_e(p):
			get_viewport().set_input_as_handled()
			return
		if p != null and p.interaction != null and is_instance_valid(p.interaction.focused):
			p.interaction.try_interact()
			get_viewport().set_input_as_handled()
			return

	if event.is_action_pressed(&"toggle_hud") and gameplay_active:
		toggle_hud()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed(&"toggle_map"):
		toggle_map()
		get_viewport().set_input_as_handled()
		return

	# Q here too, like E and M: a key that missed the game view still works.
	if event.is_action_pressed(&"toggle_phone") and _phone_key_works():
		toggle_phone()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed(&"toggle_chat"):
		if is_chat_composing():
			get_viewport().set_input_as_handled()
			return
		if can_open_chat():
			_chat.begin_compose()
			get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed(&"ui_pause"):
		if is_chat_composing():
			_chat.cancel_compose()
			get_viewport().set_input_as_handled()
			return
		if not open_stack.is_empty():
			var top: JuicyWindow = open_stack.back()
			if top.closable:
				top.close()
			get_viewport().set_input_as_handled()
		elif gameplay_active and _leave_build_mode():
			get_viewport().set_input_as_handled()
		elif gameplay_active and _leave_roulette():
			get_viewport().set_input_as_handled()
		elif gameplay_active and has_window(&"pause"):
			open(&"pause")
			get_viewport().set_input_as_handled()


## Controller B in a menu ([method Pad.back]): the top
## window's own back step (a window may define [code]pad_back() -> bool[/code],
## like the phone going up one page), or the store build panel closing. False
## lets Pad send Escape instead.
func pad_back() -> bool:
	if not open_stack.is_empty():
		var top: JuicyWindow = open_stack.back()
		if top.has_method(&"pad_back") and bool(top.call(&"pad_back")):
			return true
		return false
	var build: Variant = local_player.get("store_build") if is_instance_valid(local_player) else null
	if build is StoreBuildController and (build as StoreBuildController).active \
			and (build as StoreBuildController).menu_open():
		(build as StoreBuildController).set_menu(false)
		return true
	return false


## Esc leaves build mode ([StoreBuildController]) before it opens the pause menu.
func _leave_build_mode() -> bool:
	var build: Variant = local_player.get("store_build") if is_instance_valid(local_player) else null
	if build is StoreBuildController and (build as StoreBuildController).active:
		(build as StoreBuildController).cancel()
		return true
	return false


## Esc stands up from the roulette table (its raised view) before it pauses.
func _leave_roulette() -> bool:
	var p := local_player as Player if is_instance_valid(local_player) else null
	if p == null or not p.is_playing_roulette():
		return false
	p.try_stand()
	return true


func hud_node() -> CanvasItem:
	return get_tree().get_first_node_in_group(&"hud") as CanvasItem


func is_hud_visible() -> bool:
	var hud := hud_node()
	return hud != null and hud.visible


func toggle_hud() -> void:
	var hud := hud_node()
	if hud == null:
		return
	hud.visible = not hud.visible
	if not hud.visible and _chat != null:
		_chat.cancel_compose()


# --------------------------------------------------------------------------
# Toasts
# --------------------------------------------------------------------------

## Plain feedback ("Pockets full", "The lockpick snapped"). During play it is
## a short line under the crosshair ([HudToasts]). While that line cannot
## show (a window up, the HUD hidden) a green one waits for it ([method
## flush_held_toasts]) and anything else is a small card at the top, kept
## under the HUD's objective card ([method toast_column_top]); before a
## session it is that card too. It never goes to the chat log: that is for
## player chat and [method world_event] only.
func toast(text: String, kind: ToastKind = ToastKind.INFO, duration: float = TOAST_LIFETIME) -> void:
	if gameplay_active and _can_show_line():
		_toasts.show_line(text, toast_color(kind, WorldPrompt.TEXT_COLOR), duration)
		if kind == ToastKind.ERROR:
			Sfx.play_ui(&"ui_error", -14.0)
		return
	if gameplay_active and kind == ToastKind.GOOD:
		_hold_toast(text, duration)
		return
	_toast_card(text, kind, duration)


## True when the crosshair line can take a toast: HUD up, no window.
func _can_show_line() -> bool:
	return _toasts != null and is_instance_valid(_toasts) and _toasts.is_inside_tree() \
			and not has_blocking_window() and is_hud_visible()


func _hold_toast(text: String, seconds: float) -> void:
	var line := text.strip_edges()
	if line.is_empty():
		return
	for row: Dictionary in _held_toasts:
		if String(row["text"]) == line:
			_held_toasts.erase(row)
			break
	_held_toasts.append({"text": line, "seconds": seconds})
	while _held_toasts.size() > HELD_TOASTS_MAX:
		_held_toasts.remove_at(0)


func has_held_toasts() -> bool:
	return not _held_toasts.is_empty()


## Green toasts that came in while a window was up (or the HUD hidden), shown
## on the crosshair line once it can show again ([HudToasts] asks every frame
## while any wait).
func flush_held_toasts() -> void:
	if _held_toasts.is_empty() or not gameplay_active or not _can_show_line():
		return
	var rows := _held_toasts.duplicate()
	_held_toasts.clear()
	for row: Dictionary in rows:
		_toasts.show_line(String(row["text"]), toast_color(ToastKind.GOOD, WorldPrompt.TEXT_COLOR),
			float(row["seconds"]))


## A significant world event the whole crew should see in the log: Harbour
## ambushes and raids, Harbour Boys hitting a business or taking its money,
## a shopkeeper calling for help. The one gameplay path into the chat log
## (besides player chat). Turf's announcements go through here. None without
## a live session: the title-screen world ticks offline on stale state.
func world_event(text: String, kind: ToastKind = ToastKind.WARN) -> void:
	if Net != null and not Net.is_online():
		return
	if gameplay_active and _chat != null:
		_chat.post_toast(text, kind)
		if kind == ToastKind.ERROR:
			Sfx.play_ui(&"ui_error", -14.0)
		return
	_toast_card(text, kind, TOAST_LIFETIME)


static func toast_color(kind: ToastKind, info: Color = UITheme.TEXT) -> Color:
	match kind:
		ToastKind.GOOD:
			return UITheme.GOOD
		ToastKind.WARN:
			return UITheme.WARN
		ToastKind.ERROR:
			return UITheme.ERROR
	return info


func register_toasts(toasts: HudToasts) -> void:
	_toasts = toasts


func unregister_toasts(toasts: HudToasts) -> void:
	if _toasts == toasts:
		_toasts = null


func _toast_card(text: String, kind: ToastKind, duration: float) -> void:
	if _toast_box == null:
		return
	while _toast_box.get_child_count() >= MAX_TOASTS:
		var oldest := _toast_box.get_child(0)
		_toast_box.remove_child(oldest)
		oldest.queue_free()

	# The HUD card look ([ToastCard]: unfold, tone brackets, sheen), not a
	# box with a coloured outline.
	var card := ToastCard.new()
	card.name = "ToastCard"
	_toast_box.add_child(card)
	card.setup(text.strip_edges(), toast_color(kind), duration)
	if _toast_anchor != null:
		_toast_anchor.offset_top = toast_column_top()
		_toast_anchor.offset_bottom = _toast_anchor.offset_top + 336.0
	set_process(true)

	if kind == ToastKind.ERROR:
		Sfx.play_ui(&"ui_error", -14.0)


# --------------------------------------------------------------------------
# HUD chat
# --------------------------------------------------------------------------

func register_chat(chat: HudChat) -> void:
	_chat = chat
	if chat != null and not chat.composing_changed.is_connected(_on_chat_composing):
		chat.composing_changed.connect(_on_chat_composing)


func unregister_chat(chat: HudChat) -> void:
	if _chat == chat:
		_chat = null
		_refresh_focus()


func is_chat_composing() -> bool:
	return _chat != null and _chat.composing


func can_open_chat() -> bool:
	if _chat == null or not gameplay_active or cinematic or has_blocking_window():
		return false
	if not is_hud_visible():
		return false
	var tutorial := find_window(&"tutorial")
	if tutorial != null and tutorial.is_open:
		return false
	return true


func _on_chat_composing(_open: bool) -> void:
	_refresh_focus()


func submit_player_chat(text: String) -> void:
	if _chat != null and _chat.composing:
		_chat.cancel_compose()
	var clean := HudChat.sanitize(text)
	if clean.is_empty():
		return
	var now := Time.get_ticks_msec()
	if now < _chat_cool_at:
		return
	_chat_cool_at = now + 350
	var peer := 1
	if multiplayer != null and multiplayer.multiplayer_peer != null:
		peer = multiplayer.get_unique_id()
	if NetUtil.is_server(self, true):
		_server_post_chat(_chat_name(peer), clean)
	else:
		_rpc_request_chat.rpc_id(1, clean)


@rpc("any_peer", "reliable")
func _rpc_request_chat(text: String) -> void:
	if multiplayer == null or not multiplayer.is_server():
		return
	var clean := HudChat.sanitize(text)
	if clean.is_empty():
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer == 0:
		peer = 1
	# One line per peer per CHAT_GAP_MSEC: a client could flood every screen.
	var now := Time.get_ticks_msec()
	if now < int(_chat_next_msec.get(peer, 0)):
		return
	if _chat_next_msec.size() > 32:
		_chat_next_msec.clear()
	_chat_next_msec[peer] = now + CHAT_GAP_MSEC
	_server_post_chat(_chat_name(peer), clean)


const CHAT_GAP_MSEC := 400
## Host: peer -> ticks msec its next chat line is taken.
var _chat_next_msec: Dictionary = {}


func _server_post_chat(who: String, text: String) -> void:
	if multiplayer != null and multiplayer.multiplayer_peer != null:
		_rpc_receive_chat.rpc(who, text)
	else:
		_show_player_chat(who, text)


@rpc("authority", "call_local", "reliable")
func _rpc_receive_chat(who: String, text: String) -> void:
	_show_player_chat(who, text)


func _show_player_chat(who: String, text: String) -> void:
	if _chat != null:
		_chat.post_player(who, text)


## [param peer]'s display name (their body's, else the peer list's).
func player_name(peer: int) -> String:
	return _chat_name(peer)


func _chat_name(peer: int) -> String:
	if local_player != null and is_instance_valid(local_player):
		var mine := local_player as Player
		if mine != null and mine.peer_id == peer:
			var n := mine.display_name.strip_edges()
			if not n.is_empty():
				return n
	var body := NetUtil.player_for_peer(peer)
	if body != null:
		var n := body.display_name.strip_edges()
		if not n.is_empty():
			return n
	if Net != null:
		var n := String(Net.peer_name(peer)).strip_edges()
		if not n.is_empty():
			return n
	return "Tenant"


# --------------------------------------------------------------------------
# Map markers (the host relays them; drawn by MapWindow, the compass and the
# world layer)
# --------------------------------------------------------------------------

## This player's map marker moved to [param at] (ZERO: taken away). The host
## records it and sends it to everyone; a client asks the host to. With no
## session it stays local.
func share_map_marker(at: Vector3) -> void:
	if not is_inside_tree() or multiplayer.multiplayer_peer == null:
		return
	if Net != null and not Net.is_online():
		return
	if multiplayer.is_server():
		_server_map_marker(NetUtil.SERVER_ID, at)
	else:
		_rpc_map_marker_request.rpc_id(NetUtil.SERVER_ID, at)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_map_marker_request(at: Vector3) -> void:
	if not multiplayer.is_server():
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer <= 0 or not at.is_finite():
		return
	_server_map_marker(peer, at)


## Host: [param peer]'s marker is now at [param at] (ZERO: gone); tells everyone.
func _server_map_marker(peer: int, at: Vector3) -> void:
	if at == Vector3.ZERO:
		if not _map_markers.has(peer):
			return
		_map_markers.erase(peer)
	else:
		_map_markers[peer] = at
	MapWindow.set_peer_marker(peer, at)
	_rpc_map_marker.rpc(peer, at)


## Every client: [param peer]'s marker is at [param at] (ZERO: gone).
@rpc("authority", "call_remote", "reliable")
func _rpc_map_marker(peer: int, at: Vector3) -> void:
	MapWindow.set_peer_marker(peer, at)


## A late joiner: every marker already down (peer id -> world).
@rpc("authority", "call_remote", "reliable")
func _rpc_map_markers_all(markers: Dictionary) -> void:
	MapWindow.clear_peer_markers()
	for peer: Variant in markers:
		MapWindow.set_peer_marker(int(peer), markers[peer] as Vector3)


func _on_peer_ready_markers(peer: int) -> void:
	if multiplayer.multiplayer_peer == null or not multiplayer.is_server() \
			or peer == NetUtil.SERVER_ID:
		return
	if not _map_markers.is_empty():
		_rpc_map_markers_all.rpc_id(peer, _map_markers)


## A player left: their marker goes with them, on every peer.
func _on_peer_left_markers(peer: int) -> void:
	MapWindow.set_peer_marker(peer, Vector3.ZERO)
	if multiplayer.multiplayer_peer != null and multiplayer.is_server() and _map_markers.has(peer):
		_map_markers.erase(peer)
		_rpc_map_marker.rpc(peer, Vector3.ZERO)


func _reset_map_markers() -> void:
	_map_markers.clear()
	MapWindow.clear_peer_markers()


# --------------------------------------------------------------------------
# Item hover tip
# --------------------------------------------------------------------------

## [param row]: the hovered slot row (per-unit state: a drill's uses left).
func show_item_tip(item: ItemData, amount: int = 1, row: Dictionary = {}) -> void:
	if _item_tip == null:
		return
	_item_tip.present(item, amount, row)


func hide_item_tip() -> void:
	if _item_tip != null:
		_item_tip.dismiss()


func item_tip_visible() -> bool:
	return _item_tip != null and _item_tip.visible
