class_name QuestListView
extends VBoxContainer

## The Quests list: every entry of [method QuestLog.tracker_quests] with its
## description, its step rows and a track pin. The character sheet's Quests
## tab and the Mission Planner's QUESTS page both show one; each owner sets
## the sizes and puts [signal hint_changed] in its own footer.
##
## Each entry is a block named `Quest_<id>` (a `Head` row: title + `TrackPin`,
## then `Rows`). An untracked entry fades to [constant UNTRACKED_ALPHA] and its
## pin leans over ([method QuestLog.set_tracked]).

## The footer keys while the cursor is on a pin ("" when it leaves).
signal hint_changed(text: String)

const TRACK_HINT := "[LMB] Track"
const UNTRACK_HINT := "[LMB] Untrack"
## An untracked quest's title and rows fade to this.
const UNTRACKED_ALPHA := 0.4

## Font sizes of a quest's title and of its description / step rows.
var title_size := UITheme.FONT_MD
var text_size := UITheme.FONT_SM
## The track pin's square, px.
var pin_size := 28.0
## Gap under each quest.
var block_gap := 8.0
## When set, each quest sits on its own card in this style.
var card_style: StyleBox
## The pin under the cursor's footer keys, or "".
var hint := ""

## A signal came in while hidden: rebuild once shown.
var _dirty := true
## True while this list's own pin is setting the flag (it restyles its row).
var _own_toggle := false


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	if QuestLog != null:
		QuestLog.quests_changed.connect(_on_changed)
		QuestLog.tracking_changed.connect(func(_id: StringName) -> void:
			if not _own_toggle:
				_on_changed())
	if Gangs != null and Gangs.has_signal("gangs_changed"):
		Gangs.gangs_changed.connect(_on_changed)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _dirty and is_visible_in_tree():
		rebuild.call_deferred()


func _on_changed() -> void:
	_dirty = true
	if is_visible_in_tree():
		rebuild()


## Builds the blocks again from [method QuestLog.tracker_quests].
func rebuild() -> void:
	_dirty = false
	for child: Node in get_children():
		# Out of the tree now, so the new blocks keep their names.
		remove_child(child)
		child.queue_free()
	_set_hint("")
	var quests := QuestLog.tracker_quests()
	if quests.is_empty():
		var empty := UITheme.make_label("Nothing on the books.", text_size, UITheme.TEXT_DIM)
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		add_child(empty)
		return
	for quest: Dictionary in quests:
		var block := _build_block(quest)
		if card_style != null:
			var card := PanelContainer.new()
			card.name = "Card_%s" % block.name
			card.mouse_filter = Control.MOUSE_FILTER_IGNORE
			card.add_theme_stylebox_override("panel", card_style)
			card.add_child(block)
			add_child(card)
		else:
			add_child(block)
		var spacer := Control.new()
		spacer.custom_minimum_size = Vector2(0, block_gap)
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(spacer)


## The block named `Quest_<id>`, or null.
func block_of(id: StringName) -> Control:
	return find_child("Quest_%s" % id, true, false) as Control


func _build_block(quest: Dictionary) -> VBoxContainer:
	var id := StringName(quest.get("id", &""))
	var tracked := bool(quest.get("tracked", true))
	# Title row: the name, then the track pin. The rows sit in their own box so
	# an untracked quest dims as one block.
	var block := VBoxContainer.new()
	block.name = "Quest_%s" % id
	block.add_theme_constant_override("separation", 6)
	var head := HBoxContainer.new()
	head.name = "Head"
	head.add_theme_constant_override("separation", 6)
	block.add_child(head)
	var title := UITheme.make_label(String(quest.get("title", "")), title_size, UITheme.ACCENT, true)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(_make_track_pin(id, tracked, block))
	var rows := VBoxContainer.new()
	rows.name = "Rows"
	rows.add_theme_constant_override("separation", 6)
	block.add_child(rows)
	var blurb := String(quest.get("description", "")).strip_edges()
	if not blurb.is_empty():
		var desc := UITheme.make_label(blurb, text_size, UITheme.TEXT_DIM)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rows.add_child(desc)
	var objectives: Array = quest.get("objectives", [])
	for entry: Variant in objectives:
		var row := entry as Dictionary
		var text := String(row.get("text", entry)) if row != null else str(entry)
		var done := bool(row.get("done", false)) if row != null else false
		var mark := "✓  %s" % text if done else "•  %s" % text
		var color := UITheme.TEXT_MUTED if done else UITheme.TEXT
		var line := UITheme.make_label(mark, text_size, color)
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rows.add_child(line)
		var detail := String(row.get("description", "")).strip_edges() if row != null else ""
		if not done and not detail.is_empty():
			var note := UITheme.make_label(detail, text_size, UITheme.TEXT_DIM)
			note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			rows.add_child(note)
	style_block(block, tracked, false)
	return block


## The track toggle for entry [param id]: the news card's push pin
## ([MenuNewsCard.GlyphButton]), pressed while tracked. A click untracks the
## quest (off the HUD tracker, its pins hidden) or tracks it again
## ([method QuestLog.set_tracked]); hovering puts the key in the owner's
## footer. The pad's virtual cursor clicks it with A like any button.
func _make_track_pin(id: StringName, tracked: bool, block: Control) -> Button:
	var pin := MenuNewsCard.GlyphButton.new()
	pin.name = "TrackPin"
	pin.glyph = &"pin"
	pin.toggle_mode = true
	pin.custom_minimum_size = Vector2(pin_size, pin_size)
	pin.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	pin.set_pressed_no_signal(tracked)
	pin.toggled.connect(func(on: bool) -> void:
		_own_toggle = true
		QuestLog.set_tracked(id, on)
		_own_toggle = false
		style_block(block, on, true)
		_set_hint(UNTRACK_HINT if on else TRACK_HINT))
	pin.mouse_entered.connect(func() -> void:
		_set_hint(UNTRACK_HINT if pin.button_pressed else TRACK_HINT))
	pin.mouse_exited.connect(func() -> void: _set_hint(""))
	Juicy.attach(pin)
	return pin


## Tracked: the pin stands up in the accent colour and the quest reads at full
## strength. Untracked: the pin leans over, dim, and the title and rows fade
## to [constant UNTRACKED_ALPHA]. The news card's pin moves the same way.
static func style_block(block: Control, tracked: bool, animate: bool) -> void:
	var pin := block.find_child("TrackPin", true, false) as MenuNewsCard.GlyphButton
	var fade := 1.0 if tracked else UNTRACKED_ALPHA
	var lean := 0.0 if tracked else deg_to_rad(MenuNewsCard.PIN_TILT)
	if pin != null:
		pin.tint = UITheme.ACCENT if tracked else Color(UITheme.TEXT, 0.5)
		pin.hot_tint = UITheme.ACCENT_BRIGHT if tracked else UITheme.TEXT
		pin.queue_redraw()
	var faded: Array[CanvasItem] = []
	var parts: Array[Node] = block.get_children()
	var head := block.get_node_or_null(^"Head")
	if head != null:
		parts.erase(head)
		parts.append_array(head.get_children())
	for part: Node in parts:
		if part != pin and part is CanvasItem:
			faded.append(part as CanvasItem)
	if animate and Juicy.enabled():
		var tween := block.create_tween().set_parallel(true)
		if pin != null:
			tween.tween_property(pin, ^"tilt", lean, 0.22) \
				.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		for item: CanvasItem in faded:
			tween.tween_property(item, ^"modulate:a", fade, 0.18)
		return
	if pin != null:
		pin.tilt = lean
	for item: CanvasItem in faded:
		item.modulate.a = fade


func _set_hint(text: String) -> void:
	if hint == text:
		return
	hint = text
	hint_changed.emit(text)
