class_name HudSaveNote
extends Control

## "Game saved" note at the bottom right whenever the host writes the
## household ([signal SaveGame.saved]: autosave or manual, on every peer).
## A small [HudPopup] card: it unfolds from its middle line, the white corner
## brackets close in, a sheen crosses it, then it fades on its own. Sits just
## above the [InputHints] chips and the [HudArmorWear] stack when they show.
## Runs while the game is paused, so a save from the pause menu shows at once.

const TEXT := "Game saved"
const MARGIN := Vector2(24.0, 24.0)
## Gap above the input hint chips.
const HINT_GAP := 10.0
const PAD := Vector2(14.0, 9.0)
const ICON := 22.0
const ICON_GAP := 10.0
const FONT_SIZE := 15
const HOLD := 1.8
## Bursts (a join save right after an autosave) restart the hold instead of
## replaying the card.
const REPLAY_AFTER := 0.6

var _font: Font
var _bracket := HudPopup.BRACKET_TO
var _sheen := -1.0
var _tween: Tween
var _shown_at := -100000


func _ready() -> void:
	name = "SaveNote"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_font = UITheme.font_title()
	_fit_card()
	if SaveGame != null and not SaveGame.saved.is_connected(play):
		SaveGame.saved.connect(play)


## Sizes the card to the line in the language running now. The HUD is built
## once at boot and outlives sessions, so a language picked later (title
## screen, Settings) would otherwise draw past a card measured for the old one.
func _fit_card() -> void:
	custom_minimum_size = _card_size()
	size = custom_minimum_size
	pivot_offset = size * 0.5


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _font != null:
		_fit_card()
		queue_redraw()


func _card_size() -> Vector2:
	var text_w := 90.0
	if _font != null:
		text_w = _font.get_string_size(Loc.text(TEXT), HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	return Vector2(ceilf(PAD.x * 2.0 + ICON + ICON_GAP + text_w), PAD.y * 2.0 + ICON)


func _process(_delta: float) -> void:
	if not visible:
		return
	var screen := get_viewport_rect().size
	var bottom := screen.y - MARGIN.y
	var hints := get_parent().get_node_or_null(^"InputHints") as Control if get_parent() != null else null
	if hints == null and get_parent() != null:
		for child: Node in get_parent().get_children():
			if child is InputHints:
				hints = child as Control
				break
	if hints != null and hints.is_visible_in_tree() and hints.get_combined_minimum_size().y > 1.0:
		bottom = minf(bottom, hints.get_global_rect().position.y - HINT_GAP)
	# And above the worn-armor stack in the corner.
	var armor := get_parent().get_node_or_null(^"ArmorWear") as Control if get_parent() != null else null
	if armor != null and armor.is_visible_in_tree():
		bottom = minf(bottom, armor.get_global_rect().position.y - HINT_GAP)
	position = Vector2(screen.x - MARGIN.x - size.x, bottom - size.y).round()


## Shows the note (again). Called on [signal SaveGame.saved].
func play() -> void:
	var now := Time.get_ticks_msec()
	var burst := visible and now - _shown_at < int((HOLD + REPLAY_AFTER) * 1000.0)
	_shown_at = now
	_fit_card()
	if _tween != null and _tween.is_valid():
		_tween.kill()
	visible = true
	_tween = create_tween()
	if burst:
		modulate.a = 1.0
		scale = Vector2.ONE
	else:
		modulate.a = 0.0
		scale = Vector2(1.0, 0.08)
		_bracket = HudPopup.BRACKET_FROM
		_sheen = -1.0
		_tween.tween_property(self, ^"modulate:a", 1.0, 0.12)
		_tween.parallel().tween_property(self, ^"scale", Vector2.ONE, 0.24)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_tween.parallel().tween_method(_set_bracket, HudPopup.BRACKET_FROM, HudPopup.BRACKET_TO, 0.32)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_tween.parallel().tween_method(_set_sheen, 0.0, 1.0, 0.75)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_interval(HOLD)
	_tween.tween_property(self, ^"modulate:a", 0.0, 0.3)
	_tween.tween_callback(func() -> void: visible = false)


func is_showing() -> bool:
	return visible


## [constant UITheme.FIT_HOOK]: the line against the card it is drawn on.
func text_fit_issues() -> PackedStringArray:
	var out := PackedStringArray()
	if _font == null:
		return out
	var text := Loc.text(TEXT)
	var room := size.x - PAD.x * 2.0 - ICON - ICON_GAP
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	if w > room + 0.5:
		out.append("\"%s\" is %d px in %d" % [text, ceili(w), floori(room)])  # NO_TRANSLATE
	return out


func _set_bracket(value: float) -> void:
	_bracket = value
	queue_redraw()


func _set_sheen(value: float) -> void:
	_sheen = value
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	HudPopup.paint_card(self, w, h)
	HudPopup.paint_sheen(self, w, h, _sheen)
	var tone := UITheme.TEXT
	HudPopup.paint_brackets(self, w, h, _bracket, Color(tone, 0.9), HudPopup.BRACKET_LEN * 0.67)
	var c := Vector2(PAD.x + ICON * 0.5, h * 0.5)
	HubTile.paint_glyph(self, &"save", c, ICON * 0.5, tone, Color(0.07, 0.07, 0.07))
	if _font != null:
		var asc := _font.get_ascent(FONT_SIZE)
		var desc := _font.get_descent(FONT_SIZE)
		var base := h * 0.5 + (asc - desc) * 0.5
		draw_string(_font, Vector2(PAD.x + ICON + ICON_GAP, base), Loc.text(TEXT),
			HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, tone)
