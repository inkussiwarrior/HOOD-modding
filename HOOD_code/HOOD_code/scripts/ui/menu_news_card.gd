class_name MenuNewsCard
extends PanelContainer

## The title screen's news card ([code]main_menu.gd[/code]), top right: a half
## see-through [HudPopup] face with the title dock's white corner brackets, the
## post's title, its text and a Discord button. It unfolds and slides in like
## the game windows.
##
## It shows every time the main menu opens (launch and back from a game). X
## closes it until the menu opens again. It steps aside while a menu page
## (PLAY, Settings, save slots, credits, language) or the loading card covers
## the menu.
##
## A second one, bottom left (clear of the monitor), is the one-time notice about the player's own
## override.cfg ([method HoodClassicMods.override_notice]): set [member post],
## [member bottom_left] and [member node_name] before it enters the tree; no link
## button when the post has no `url`.

## The first time it comes on screen in a menu visit.
signal shown

## The post on show. The next one is an edit here.
const POST := {
	"title": "Early Access Build",
	"body": "Thank you so much for getting the game as Early Access! It helps me keep building and developing the game. Keep in mind the game is still in active development so you might encounter bugs and unfinished features. If you have any issues or ideas feel free to share them on the discord server!",
	"url": "https://discord.gg/kVk83KhUQq",
}
const WIDTH := 340.0
## Gap to the top-right corner of the screen.
const MARGIN := Vector2(36.0, 44.0)
const PAD := 22
const FILL_ALPHA := 0.5
const BRACKET_LEN := 24.0
const BRACKET_W := 3.0
## Brackets close in from this far outside the card to their rest.
const BRACKET_FROM := 16.0
const BRACKET_TO := 4.0
## How far right of its rest the card starts its slide in.
const SLIDE := 48.0
const DISCORD_BLURPLE := Color("5865f2")
## Lean of an off pin glyph, degrees (the Quests tab's track pins).
const PIN_TILT := 40.0
## [CardButton] brackets close in this far on hover (as on PATCH NOTES).
const HOVER_PULL := 2.5

## Opens [param url]. Smoke swaps it so no browser opens.
var url_opener: Callable = func(url: String) -> void: OS.shell_open(url)
## {title, body, url} (`url` "" = no link button). Set before it is in the tree.
var post: Dictionary = POST
## Bottom left instead of top right.
var bottom_left := false
var node_name := "NewsCard"

var _title: Label
var _body: Label
var _close: GlyphButton
var _discord: GlyphButton
var _menu_open := false
## Closed with X this menu visit.
var _closed := false
## On screen (or unfolding in).
var _showing := false
## Played its intro this menu visit (later returns skip the sound and typing).
var _played := false
var _tween: Tween
var _bracket := BRACKET_TO
## Sheen across the face, 0..1; below 0 not drawn.
var _sheen := -1.0


func _ready() -> void:
	name = node_name
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	var pad := StyleBoxEmpty.new()
	pad.content_margin_left = PAD
	pad.content_margin_right = PAD
	pad.content_margin_top = PAD - 4
	pad.content_margin_bottom = PAD
	add_theme_stylebox_override("panel", pad)
	anchor_left = 0.0 if bottom_left else 1.0
	anchor_right = anchor_left
	anchor_top = 1.0 if bottom_left else 0.0
	anchor_bottom = anchor_top
	grow_horizontal = Control.GROW_DIRECTION_END if bottom_left else Control.GROW_DIRECTION_BEGIN
	# Bottom left: it grows up from its margin.
	grow_vertical = Control.GROW_DIRECTION_BEGIN if bottom_left else Control.GROW_DIRECTION_END
	_place()
	_build()
	set_process(false)


func _build() -> void:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(col)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(head)
	_title = Label.new()
	_title.name = "NewsTitle"
	_title.text = String(post.get("title", ""))
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.add_theme_font_override("font", UIThemeLegacy.font_title())
	_title.add_theme_font_size_override("font_size", UIThemeLegacy.FONT_LG)
	_title.add_theme_color_override("font_color", UIThemeLegacy.ACCENT)
	head.add_child(_title)

	_close = GlyphButton.new()
	_close.name = "CloseButton"
	_close.glyph = &"close"
	_close.glyph_scale = 0.24
	_close.custom_minimum_size = Vector2(30, 30)
	_close.tooltip_text = "Close"
	_close.pressed.connect(close_card)
	head.add_child(_close)

	var rule := ColorRect.new()
	rule.color = Color(1, 1, 1, 0.16)
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(rule)

	_body = Label.new()
	_body.name = "NewsBody"
	_body.text = String(post.get("body", ""))
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	_body.add_theme_font_override("font", UIThemeLegacy.font_body())
	_body.add_theme_font_size_override("font_size", UIThemeLegacy.FONT_MD)
	_body.add_theme_color_override("font_color", Color(1, 1, 1, 0.86))
	_body.add_theme_constant_override("line_spacing", 3)
	col.add_child(_body)

	_discord = GlyphButton.new()
	_discord.name = "DiscordButton"
	_discord.glyph = &"discord"
	_discord.glyph_scale = 0.4
	_discord.tint = Color.WHITE
	_discord.hot_tint = Color.WHITE
	_discord.plate = DISCORD_BLURPLE
	_discord.plate_hot = DISCORD_BLURPLE.lightened(0.14)
	_discord.custom_minimum_size = Vector2(92, 42)
	_discord.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_discord.tooltip_text = url().trim_prefix("https://")
	_discord.pressed.connect(open_link)
	_discord.visible = url() != ""
	col.add_child(_discord)

	for b: GlyphButton in [_close, _discord]:
		Juicy.attach(b)
	# The title dock's chunkier hover corners on the big button.
	for n: Node in _discord.get_children(true):
		if n is Juicy.HoverBrackets:
			(n as Juicy.HoverBrackets).arm = 12.0
			(n as Juicy.HoverBrackets).thickness = 3.0


## Shows [param new_post] ({title, body, url}) from now on.
func set_post(new_post: Dictionary) -> void:
	post = new_post
	if _title == null:
		return
	_title.text = String(post.get("title", ""))
	_body.text = String(post.get("body", ""))
	_discord.tooltip_text = url().trim_prefix("https://")
	_discord.visible = url() != ""


## The post's link.
func url() -> String:
	return String(post.get("url", ""))


## The main menu opened ([code]main_menu.gd[/code]): the card is back, even
## if X closed it last visit.
func menu_opened() -> void:
	_menu_open = true
	_played = false
	_closed = false
	set_process(true)
	_refresh()


## The main menu closed (a session started, or quit).
func menu_closed() -> void:
	_menu_open = false
	set_process(false)
	_hide_now()


## X: gone until the main menu opens again.
func close_card() -> void:
	_closed = true
	_refresh()


func open_link() -> void:
	if url_opener.is_valid():
		url_opener.call(url())


## On screen now (or unfolding in).
func is_showing() -> bool:
	return _showing


## Whether the card belongs on screen this moment.
func wants_show() -> bool:
	return _menu_open and not _closed and not _covered()


func _process(_delta: float) -> void:
	_refresh()


func _refresh() -> void:
	var want := wants_show()
	if want and not _showing:
		_play_in()
	elif not want and _showing:
		if _covered() or not _menu_open:
			_hide_now()
		else:
			_play_out()


## Another window over the menu (PLAY, Settings, save slots, credits), the
## loading card, or the title fly-in holding the card back.
func _covered() -> bool:
	return menu_covered(get_parent() as JuicyWindow, &"news")


## Another window over [param menu] or the loading card (the news card and the
## patch notes step aside), or [param part] still waiting out the menu's
## fly-in and its turn after it ([method MainMenu.part_held]).
static func menu_covered(menu: JuicyWindow, part: StringName = &"") -> bool:
	var main := menu as MainMenu
	if main != null and part != &"" and main.part_held(part):
		return true
	var screen := LoadingScreen.current
	if screen != null and screen.is_active():
		return true
	for w: JuicyWindow in UIManager.open_stack:
		if w != menu and w.visible:
			return true
	return false


func _place() -> void:
	offset_right = MARGIN.x + WIDTH if bottom_left else -MARGIN.x
	offset_left = MARGIN.x if bottom_left else -MARGIN.x - WIDTH
	offset_top = -MARGIN.y if bottom_left else MARGIN.y
	offset_bottom = offset_top


## Shrinks to the content height: a free-floating panel never shrinks back on
## its own after a tall layout pass (the body wraps once it has its width).
func _fit() -> void:
	_body.size = Vector2(WIDTH - PAD * 2.0, 0.0)
	if bottom_left:
		# Zero height at its bottom margin: the minimum size grows it upwards.
		offset_top = -MARGIN.y
		offset_bottom = -MARGIN.y
	else:
		offset_bottom = offset_top
		size = Vector2(WIDTH, 0.0)
	pivot_offset = size * 0.5


func _play_in() -> void:
	_showing = true
	visible = true
	_place()
	_fit()
	_fit.call_deferred()
	var first := not _played
	_played = true
	if first:
		shown.emit()
	if _tween != null and _tween.is_valid():
		_tween.kill()
	if not Juicy.enabled():
		modulate.a = 1.0
		scale = Vector2.ONE
		_body.visible_ratio = 1.0
		_set_bracket(BRACKET_TO)
		return
	_sheen = -1.0
	if first:
		_body.visible_ratio = 0.0
		Sfx.play_ui(&"ui_open", -14.0)
	_tween = entry_tween(self, _set_bracket, _set_sheen)
	if first:
		_tween.parallel().tween_property(_body, ^"visible_ratio", 1.0, 0.55)


func _play_out() -> void:
	_showing = false
	JuicyWindow.drop_tooltips(self)
	if _tween != null and _tween.is_valid():
		_tween.kill()
	Sfx.play_ui(&"ui_close", -14.0)
	if not Juicy.enabled():
		_hide_now()
		return
	_tween = exit_tween(self)
	_tween.tween_callback(_hide_now)


## The card's entry, shared with [MenuPatchNotes]: it unfolds from its middle
## line and slides in from the right while [param set_bracket] closes the
## brackets in, then [param set_sheen] runs a sheen across the face. Callers
## may add [method Tween.parallel] steps to the sheen.
static func entry_tween(card: Control, set_bracket: Callable, set_sheen: Callable) -> Tween:
	var rest := card.position
	card.position.x = rest.x + SLIDE
	card.modulate.a = 0.0
	card.scale = Vector2(1.0, 0.08)
	set_bracket.call(BRACKET_FROM)
	var t := card.create_tween()
	t.tween_property(card, ^"modulate:a", 1.0, 0.12)
	t.parallel().tween_property(card, ^"scale", Vector2.ONE, 0.24)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.parallel().tween_property(card, ^"position:x", rest.x, 0.3)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.parallel().tween_method(set_bracket, BRACKET_FROM, BRACKET_TO, 0.32)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_method(set_sheen, 0.0, 1.0, 0.75)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return t


## The card folds back to its middle line. Chain the hide onto it.
static func exit_tween(card: Control) -> Tween:
	card.pivot_offset = card.size * 0.5
	var t := card.create_tween()
	t.tween_property(card, ^"modulate:a", 0.0, 0.22)
	t.parallel().tween_property(card, ^"scale", Vector2(1.0, 0.08), 0.22)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	return t


func _hide_now() -> void:
	_showing = false
	if _tween != null and _tween.is_valid():
		_tween.kill()
	visible = false
	modulate.a = 1.0
	scale = Vector2.ONE
	_body.visible_ratio = 1.0
	_place()


func _set_bracket(v: float) -> void:
	_bracket = v
	queue_redraw()


func _set_sheen(v: float) -> void:
	_sheen = v
	queue_redraw()


func _draw() -> void:
	paint_face(self, size, _bracket, _sheen)


## The card face, shared with [MenuPatchNotes]: the half see-through [HudPopup]
## card, its sheen and the title dock's white corner brackets
## [param bracket] px outside.
static func paint_face(ci: CanvasItem, at_size: Vector2, bracket: float, sheen: float) -> void:
	var w := at_size.x
	var h := at_size.y
	if w <= 0.0 or h <= 0.0:
		return
	HudPopup.paint_card(ci, w, h, FILL_ALPHA)
	HudPopup.paint_sheen(ci, w, h, sheen)
	HudPopup.paint_brackets(ci, w, h, bracket, Color(1, 1, 1, 0.9), BRACKET_LEN, BRACKET_W)


## A flat button that is just a [method HubTile.paint_glyph] glyph, on an
## optional plate. Hover brightens it; [method Juicy.attach] adds the rest.
class GlyphButton extends Button:
	var glyph: StringName = &""
	## Glyph half-size as a share of the button's short side.
	var glyph_scale := 0.32
	var tint := Color(1, 1, 1, 0.7)
	var hot_tint := Color.WHITE
	var plate := Color(0, 0, 0, 0)
	var plate_hot := Color(0, 0, 0, 0)
	## Glyph lean, radians (the pin).
	var tilt := 0.0:
		set(v):
			tilt = v
			queue_redraw()

	func _ready() -> void:
		focus_mode = Control.FOCUS_NONE
		flat = true
		var clear := StyleBoxEmpty.new()
		for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			add_theme_stylebox_override(state, clear)
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)

	func _draw() -> void:
		var hot := is_hovered()
		var back := plate_hot if hot else plate
		if back.a > 0.0:
			draw_rect(Rect2(Vector2.ZERO, size), back)
		var u := minf(size.x, size.y) * glyph_scale
		draw_set_transform(size * 0.5, tilt)
		HubTile.paint_glyph(self, glyph, Vector2.ZERO, u, hot_tint if hot else tint,
			back if back.a > 0.0 else Color(0, 0, 0, 0))
		draw_set_transform(Vector2.ZERO, 0.0)


## A [GlyphButton] in the card's own face: the half see-through card and the
## white corner brackets, which close in on hover like PATCH NOTES (the title
## dock's language globe and bug).
class CardButton extends GlyphButton:
	const BRACKET_LEN := 12.0
	var _hot := 0.0
	var _hot_tween: Tween

	func _ready() -> void:
		super()
		mouse_entered.connect(_hover.bind(true))
		mouse_exited.connect(_hover.bind(false))
		button_down.connect(func() -> void:
			Juicy.press(self)
			Sfx.play_ui(&"ui_menu_click", -12.0))

	func _hover(on: bool) -> void:
		if on:
			Sfx.play_ui(&"ui_menu_hover", -16.0)
		if _hot_tween != null and _hot_tween.is_valid():
			_hot_tween.kill()
		if not Juicy.enabled():
			_set_hot(1.0 if on else 0.0)
			return
		_hot_tween = create_tween()
		_hot_tween.tween_method(_set_hot, _hot, 1.0 if on else 0.0, 0.16 if on else 0.12)\
			.set_trans(Tween.TRANS_BACK if on else Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	func _set_hot(v: float) -> void:
		_hot = v
		queue_redraw()

	func _draw() -> void:
		HudPopup.paint_card(self, size.x, size.y, FILL_ALPHA)
		HudPopup.paint_brackets(self, size.x, size.y, BRACKET_TO - HOVER_PULL * _hot,
			Color(1, 1, 1, 0.9), BRACKET_LEN, BRACKET_W)
		var u := minf(size.x, size.y) * glyph_scale
		HubTile.paint_glyph(self, glyph, size * 0.5, u, tint.lerp(hot_tint, _hot), Color(0, 0, 0, 0))
