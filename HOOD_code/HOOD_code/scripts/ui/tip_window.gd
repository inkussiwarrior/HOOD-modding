class_name TipWindow
extends JuicyWindow

## One-time mechanic tips. The host is the source of truth: any peer can
## [method request] a tip, the host marks it seen on the household, then every
## connected machine shows the same card at once.
## The card is a small HUD card on the left, under the quest tracker: it
## unfolds in, stays [constant HOLD] s of free play and leaves on its own.
## It is registered as a window (lookups, RPCs) but never enters the window
## stack: no cursor, no input, nothing blocked. Tips that land while one is
## up wait their turn in the queue.

const POLL_SECONDS := 0.5
## Free play between a tip's trigger and its card (and between queued cards):
## a tip never lands on the moment that fired it (the ATM tip right on a job's
## pay-out). The clock only runs while the player is free ([method player_free]).
const SHOW_DELAY := 3.0
## Seconds a card stays up. Like the wait, it only counts while the card is
## on screen ([method on_screen]).
const HOLD := 20.0
## The quest tracker's column: same left edge and width.
const MARGIN_LEFT := 20.0
const WIDTH := 268.0
const PAD := 14
## Under the quest tracker when it sits top-left, else this far from the top.
const TOP := 20.0
const GAP := 18.0
## Tip `image`: a square thumbnail beside the title.
const PICTURE := 52.0
## Tip `banner`: a picture across the card, under the title.
const BANNER_W := WIDTH - PAD * 2.0
const SLIDE := 28.0
const BRACKET_FROM := 14.0
const BRACKET_TO := 3.0
const BRACKET_LEN := 9.0

var _queue: Array[StringName] = []
var _current: StringName = &""
var _poll: float = 0.0
var _delay: float = 0.0
## Seconds of [constant HOLD] left on the card that is up.
var _left: float = 0.0
var _leaving := false
var _card: TipCard
var _title: Label
var _body: Label
var _keys: HFlowContainer
var _picture: TextureRect
var _banner: TextureRect
var _tween: Tween


func _on_ready_configured() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	if SaveGame != null and not SaveGame.household_wiped.is_connected(_on_household_wiped):
		SaveGame.household_wiped.connect(_on_household_wiped)
	if Net != null and not Net.session_ended.is_connected(_on_session_ended):
		Net.session_ended.connect(_on_session_ended)


func _build() -> void:
	_card = TipCard.new()
	_card.name = "Card"
	_card.custom_minimum_size = Vector2(WIDTH, 0.0)
	var pad := StyleBoxEmpty.new()
	pad.content_margin_left = PAD
	pad.content_margin_right = PAD
	pad.content_margin_top = 11
	pad.content_margin_bottom = 13
	_card.add_theme_stylebox_override("panel", pad)
	add_child(_card)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 7)
	_card.add_child(col)

	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", 10)
	col.add_child(head)
	_picture = _picture_rect("Picture", Vector2(PICTURE, PICTURE))
	head.add_child(_picture)
	var titles := VBoxContainer.new()
	titles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	titles.alignment = BoxContainer.ALIGNMENT_CENTER
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.add_theme_constant_override("separation", 3)
	head.add_child(titles)
	var kicker_row := HBoxContainer.new()
	kicker_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	kicker_row.add_theme_constant_override("separation", 8)
	titles.add_child(kicker_row)
	var kicker := _label("TIP", 11, UITheme.TEXT_DIM, true)
	kicker_row.add_child(kicker)
	var rule := ColorRect.new()
	rule.color = Color(1, 1, 1, 0.22)
	rule.custom_minimum_size = Vector2(0, 1)
	rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rule.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	kicker_row.add_child(rule)
	_title = _label("", 16, UITheme.TEXT, true)
	_title.name = "TipTitle"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	titles.add_child(_title)
	_banner = _picture_rect("Banner", Vector2(BANNER_W, 0.0))
	col.add_child(_banner)
	_body = _label("", 13, Color(0.847, 0.859, 0.886), false)
	_body.name = "Body"
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.custom_minimum_size = Vector2(WIDTH - PAD * 2.0, 0.0)
	col.add_child(_body)
	_keys = HFlowContainer.new()
	_keys.name = "Keys"
	_keys.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_keys.add_theme_constant_override("h_separation", 10)
	_keys.add_theme_constant_override("v_separation", 5)
	col.add_child(_keys)


## A tip picture: nearest filter, cropped to its box, a 1 px lit frame.
func _picture_rect(node_name: String, box: Vector2) -> TextureRect:
	var rect := TextureRect.new()
	rect.name = node_name
	rect.visible = false
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	rect.custom_minimum_size = box
	rect.clip_contents = true
	rect.draw.connect(func() -> void:
		rect.draw_rect(Rect2(Vector2.ZERO, rect.size).grow(-0.5), UITheme.BORDER_LIT, false, 1.0))
	return rect


func _label(text: String, size: int, color: Color, bold: bool) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_override("font", UITheme.font_title() if bold else UITheme.font_body())
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


## Host and clients. Safe to call every frame; the host de-dupes.
func request(id: StringName) -> void:
	if id == &"" or TutorialScript.tip(id).is_empty():
		return
	if NetUtil.is_server(self):
		_server_request(id)
	else:
		_rpc_request.rpc_id(1, id)


## Call from server gameplay (wiring, mounting, quests).
static func broadcast(id: StringName) -> void:
	var window := UIManager.find_window(&"tip") as TipWindow
	if window != null:
		window.request(id)


@rpc("any_peer", "reliable")
func _rpc_request(id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	_server_request(id)


func _server_request(id: StringName) -> void:
	if id == &"" or TutorialScript.tip(id).is_empty():
		return
	var peer := multiplayer.get_remote_sender_id()
	if SaveGame != null and SaveGame.has_seen_tip(id):
		if peer > 0 and multiplayer.multiplayer_peer != null:
			_rpc_mark_seen.rpc_id(peer, id)
		return
	if SaveGame != null:
		SaveGame.mark_tip_seen(id)
	if _headless():
		return
	if multiplayer.multiplayer_peer == null:
		_present(id)
		return
	_rpc_present.rpc(id)


@rpc("authority", "call_local", "reliable")
func _rpc_present(id: StringName) -> void:
	_present(id)


@rpc("authority", "reliable")
func _rpc_mark_seen(id: StringName) -> void:
	if SaveGame != null:
		SaveGame.mark_tip_seen(id)


func _present(id: StringName) -> void:
	if id == &"" or TutorialScript.tip(id).is_empty():
		return
	if SaveGame != null:
		SaveGame.mark_tip_seen(id)
	if _queue.has(id) or _current == id:
		return
	var wait := maxf(SHOW_DELAY, float(TutorialScript.tip(id).get("delay", 0.0)))
	if _queue.is_empty() and not is_open:
		_delay = wait
	else:
		_delay = maxf(_delay, wait)
	_queue.append(id)


func _process(delta: float) -> void:
	if _headless() or not UIManager.gameplay_active:
		return
	_poll -= delta
	if _poll <= 0.0:
		_poll = POLL_SECONDS
		_watch_triggers()
	advance_queue(delta)
	advance_card(delta)


## Runs the next queued tip's wait by [param delta] and shows it once that
## is spent. The wait holds while a blocking window is up, a cinematic plays
## or the player is down, so the card comes [constant SHOW_DELAY] of free play
## later instead of being dropped or popping the moment that ends.
func advance_queue(delta: float) -> void:
	if is_open or _queue.is_empty() or not player_free(_over(_queue[0])):
		return
	_delay -= delta
	if _delay > 0.0:
		return
	_show(_queue.pop_front())


## Runs the card's [constant HOLD] clock by [param delta] while it is on
## screen; it leaves on its own when that is spent. Off screen (a window,
## a cinematic, the HUD hidden, the build panel) it fades out and holds.
func advance_card(delta: float) -> void:
	if not is_open:
		return
	var shown := on_screen()
	modulate.a = move_toward(modulate.a, 1.0 if shown else 0.0, delta * 8.0)
	_card.position.y = lerpf(_card.position.y, _top(), 1.0 - exp(-14.0 * delta))
	if not shown or _leaving:
		return
	_left -= delta
	_card.set_left(_left / HOLD)
	if _left <= 0.0:
		close()


## No blocking window, no cinematic, and the local player is up. The `over`
## window of a tip ([param over]) does not count: its card shows beside it.
func player_free(over: StringName = &"") -> bool:
	if UIManager.cinematic:
		return false
	for window: JuicyWindow in UIManager.open_stack:
		if window.blocks_gameplay and (over == &"" or window.window_id != over):
			return false
	var player := UIManager.local_player as Player
	return player == null or not is_instance_valid(player) or not player.is_dead()


## The card shows: play is free, the HUD is up and the full-height build
## panel is not covering the left side.
func on_screen() -> bool:
	if not player_free(_over(_current)) or not UIManager.is_hud_visible():
		return false
	var player := UIManager.local_player as Player
	return player == null or not is_instance_valid(player) or player.store_build == null \
		or not player.store_build.menu_open()


func _over(id: StringName) -> StringName:
	return StringName(TutorialScript.tip(id).get("over", &""))


## The tips waiting to show, next first (tests).
func queued() -> Array[StringName]:
	return _queue.duplicate()


## Seconds of free play left before the next queued tip shows (tests).
func wait_left() -> float:
	return maxf(_delay, 0.0)


## Seconds the card that is up stays on screen (tests).
func hold_left() -> float:
	return maxf(_left, 0.0) if is_open else 0.0


## The tip the card shows, or empty.
func current() -> StringName:
	return _current


func _watch_triggers() -> void:
	var player := UIManager.local_player as Player
	if player == null or not is_instance_valid(player) or player.is_dead():
		return
	if not _tip_seen(&"first_gun") and _carries_gun(player):
		request(&"first_gun")


func _tip_seen(id: StringName) -> bool:
	return SaveGame != null and SaveGame.has_seen_tip(id)


func _carries_gun(player: Player) -> bool:
	var inv := player.inventory
	if inv == null:
		return false
	for i in inv.slots.size():
		var item := ItemDB.get_item(inv.slot_id(i))
		if item != null and item.is_gun():
			return true
	return false


func _show(id: StringName) -> void:
	var tip := TutorialScript.tip(id)
	if tip.is_empty():
		return
	_current = id
	_title.text = String(tip.get("title", ""))
	_body.text = _format(String(tip.get("body", "")))
	_set_picture(_picture, String(tip.get("image", "")))
	_set_picture(_banner, String(tip.get("banner", "")))
	if _banner.texture != null:
		var px := _banner.texture.get_size()
		_banner.custom_minimum_size = Vector2(BANNER_W, roundf(BANNER_W * px.y / maxf(px.x, 1.0)))
	for child: Node in _keys.get_children():
		_keys.remove_child(child)
		child.queue_free()
	for row: Variant in tip.get("icons", []):
		if row is Array and (row as Array).size() >= 2:
			_keys.add_child(_icon_chip(StringName(row[0]), String(row[1])))
	for row: Variant in tip.get("keys", []):
		if row is Array and (row as Array).size() >= 2:
			_keys.add_child(_key_chip(String(row[0]), String(row[1])))
	_keys.visible = _keys.get_child_count() > 0
	open()


## Shows the card. It never enters [member UIManager.open_stack]: the mouse,
## Esc and every other window stay as they were.
func open() -> void:
	if is_open:
		return
	is_open = true
	_leaving = false
	_left = HOLD
	visible = true
	modulate.a = 1.0 if on_screen() else 0.0
	_card.set_left(1.0)
	_fit()
	_card.position = Vector2(MARGIN_LEFT, _top())
	_play_in()
	Sfx.play_ui(&"ui_open", -14.0)
	open_state_changed.emit(true)
	opened.emit()


## Folds the card away; the next queued tip waits [constant SHOW_DELAY].
func close() -> void:
	if not is_open or _leaving:
		return
	_leaving = true
	if _tween != null and _tween.is_valid():
		_tween.kill()
	if Juicy.enabled():
		_tween = create_tween()
		_tween.tween_property(_card, ^"modulate:a", 0.0, 0.22)
		_tween.parallel().tween_property(_card, ^"scale", Vector2(1.0, 0.08), 0.22)\
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_tween.parallel().tween_property(_card, ^"position:x", MARGIN_LEFT - SLIDE, 0.22)\
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		await _tween.finished
	if not _leaving:
		return
	_finish()


func close_immediate() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	if is_open:
		_finish()
	visible = false


func _finish() -> void:
	is_open = false
	_leaving = false
	visible = false
	_current = &""
	_card.scale = Vector2.ONE
	_card.modulate.a = 1.0
	if not _queue.is_empty():
		_delay = SHOW_DELAY
	open_state_changed.emit(false)
	closed.emit()


## HudPopup's entry, sideways: the card slides in from the edge while it
## unfolds, the brackets close in and a sheen crosses the face.
func _play_in() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_card.pivot_offset = Vector2(0.0, _card.size.y * 0.5)
	if not Juicy.enabled():
		_card.scale = Vector2.ONE
		_card.modulate.a = 1.0
		_card.set_bracket(BRACKET_TO)
		return
	_card.scale = Vector2(1.0, 0.08)
	_card.modulate.a = 0.0
	_card.position.x = MARGIN_LEFT - SLIDE
	_card.set_bracket(BRACKET_FROM)
	_card.set_sheen(-1.0)
	_tween = create_tween()
	_tween.tween_property(_card, ^"modulate:a", 1.0, 0.12)
	_tween.parallel().tween_property(_card, ^"scale", Vector2.ONE, 0.24)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.parallel().tween_property(_card, ^"position:x", MARGIN_LEFT, 0.28)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.parallel().tween_method(_card.set_bracket, BRACKET_FROM, BRACKET_TO, 0.32)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_method(_card.set_sheen, 0.0, 1.0, 0.75)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


## Shrinks the card to its content: a short tip after a tall one would
## otherwise keep the tall card.
func _fit() -> void:
	var text_w := WIDTH - PAD * 2.0
	if _picture.visible:
		text_w -= PICTURE + 10.0
	_title.custom_minimum_size = Vector2(text_w, 0.0)
	_card.size = Vector2(WIDTH, 0.0)
	_card.reset_size()
	_refit.call_deferred()


## Again after a layout pass, so the wrapping labels have their real width.
func _refit() -> void:
	await get_tree().process_frame
	if not is_open or _leaving:
		return
	_card.reset_size()
	_card.pivot_offset = Vector2(0.0, _card.size.y * 0.5)


## Top of the card: under the quest tracker while it sits in the top-left
## corner, so the two never overlap.
func _top() -> float:
	var top := TOP
	var tracker := _tracker_panel()
	if tracker != null and tracker.is_visible_in_tree():
		# The panel keeps its scene height; its rows may end well above that.
		var rect := Rect2(tracker.get_global_rect().position, tracker.get_combined_minimum_size())
		if rect.position.x < MARGIN_LEFT + WIDTH and rect.get_center().y < get_viewport_rect().size.y * 0.5:
			top = maxf(top, rect.end.y + GAP)
	return top


func _tracker_panel() -> Control:
	var hud := UIManager.hud_node()
	var tracker := hud.get(&"quest_tracker") as Control if hud != null else null
	return tracker.get(&"panel") as Control if tracker != null else null


## The body in the player's language with each {action} as that action's key
## (translated first: the braces would stop the line matching its msgid).
func _format(text: String) -> String:
	var out := Loc.text(text)
	var open_at := out.find("{")
	while open_at >= 0:
		var close_at := out.find("}", open_at)
		if close_at < 0:
			break
		var action := out.substr(open_at + 1, close_at - open_at - 1)
		var key := InputHints.key_label(action)
		out = out.substr(0, open_at) + key + out.substr(close_at + 1)
		open_at = out.find("{", open_at + key.length())
	return out


func _key_chip(key: String, text: String) -> Control:
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", 6)
	line.add_child(InputHints.make_keycap(key))
	var label := _label(text, UITheme.FONT_SM, UITheme.TEXT, true)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(label)
	return line


func _set_picture(rect: TextureRect, path: String) -> void:
	var tex: Texture2D = load(path) as Texture2D if not path.is_empty() and ResourceLoader.exists(path) else null
	rect.texture = tex
	rect.visible = tex != null


## The same eye / 911 bubble the HUD draws over NPCs (or a place's map icon),
## with a caption.
func _icon_chip(icon: StringName, text: String) -> Control:
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", 4)
	var glyph := TipIcon.new()
	glyph.kind = icon
	line.add_child(glyph)
	var label := _label(text, UITheme.FONT_SM, UITheme.TEXT_DIM, true)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(label)
	return line


## The card face: [HudPopup]'s black card, sheen and corner brackets, plus a
## thin line along the bottom that drains as the card's time runs out.
class TipCard extends PanelContainer:
	var _bracket := BRACKET_TO
	var _sheen := -1.0
	var _left := 1.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_bracket(value: float) -> void:
		_bracket = value
		queue_redraw()

	func set_sheen(value: float) -> void:
		_sheen = value
		queue_redraw()

	## Share of the card's time left, 0..1.
	func set_left(value: float) -> void:
		_left = clampf(value, 0.0, 1.0)
		queue_redraw()

	func _draw() -> void:
		var w := size.x
		var h := size.y
		if w <= 0.0 or h <= 0.0:
			return
		HudPopup.paint_card(self, w, h)
		HudPopup.paint_sheen(self, w, h, _sheen)
		draw_rect(Rect2(1.0, h - 3.0, (w - 2.0) * _left, 2.0), Color(1, 1, 1, 0.32))
		HudPopup.paint_brackets(self, w, h, _bracket, Color.WHITE, BRACKET_LEN)


class TipIcon extends Control:
	## `place:<CompassCatalog source id>` draws that place's map icon.
	const PLACE := "place:"

	var kind: StringName = &"eye":
		set(value):
			kind = value
			# The hunger chip is the HUD row itself: burger plus a half bar.
			custom_minimum_size = Vector2(120, 30) if kind == &"hunger" else Vector2(30, 30)
			queue_redraw()

	func _init() -> void:
		custom_minimum_size = Vector2(30, 30)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var at := size * 0.5
		if kind == &"hunger":
			var icon := 18.0
			var top := (size.y - icon) * 0.5
			NeedIcon.paint(self, NeedIcon.HUNGER, Vector2(0.0, top), icon)
			var bar := Rect2(icon + 8.0, size.y * 0.5 - 4.0, size.x - icon - 8.0, 8.0)
			draw_rect(bar, Color(1, 1, 1, 0.08))
			draw_rect(Rect2(bar.position, Vector2(bar.size.x * 0.5, bar.size.y)), UITheme.GOOD)
			draw_rect(bar, Color(1, 1, 1, 0.25), false, 1.0)
			return
		if String(kind).begins_with(PLACE):
			# The map's own icon for that place.
			CompassCatalog.paint_poi(self, CompassCatalog.icon_mark(StringName(String(kind).trim_prefix(PLACE))),
				at, 11.0)
		elif kind == &"call":
			WorldWaypointLayer.paint_call(self, at, Color(0.90, 0.16, 0.14, 1.0))
		else:
			WorldWaypointLayer.paint_eye(self, at, WorldWaypointLayer.EYE_CALM)


## A tip queued in the last session does not pop up in the next one.
func _on_session_ended(_reason: String) -> void:
	_queue.clear()
	close_immediate()


func _on_household_wiped() -> void:
	if GameConfig != null:
		GameConfig.reset_tips()
	_queue.clear()
	close_immediate()


## The display server never changes in a run: read its name once (asked
## every frame, and each read built a new String).
static func _headless() -> bool:
	if _headless_state < 0:
		_headless_state = 1 if DisplayServer.get_name() == "headless" else 0
	return _headless_state == 1


static var _headless_state := -1
