class_name HubTile
extends Button

## One of the big hub buttons ([HubWindow]). The subject's picture is masked
## into the top and fades into the tile; a large glyph sits in the middle in a
## framed plate, the name under it. Sharp edges, a thin outline, inner corner
## brackets; hover lights it up and closes the theme's white hover brackets
## round it ([method Juicy.attach]).
##
## The glyphs are flat drawn shapes ([method paint_glyph]) so the phone's app
## grid can use the same ones.
##
## A [member locked] tile greys its picture out, puts a padlock on the plate
## (the real glyph ghosted behind it), a red [LOCKED] tag under the name and
## [member lock_reason] as the hint. Hover still lights it, but only a little;
## [HubWindow] plays [method deny] on a press instead of opening the page, and
## [method play_unlock] when it opens while on screen.
##
## An [member icon_only] tile is a square key of the same build (the pause
## menu's grid): one frame (the thin outline, and the theme's hover brackets
## while lit) round a bare glyph with its name in caps under it, and
## [member hint] as a smaller state line under that; no plate and no inner
## corners. A long name steps its font down or wraps to two lines, never past
## the key ([method fit_lines]).

## Every glyph [method paint_glyph] draws; anything else falls back to a square.
const GLYPHS: Array[StringName] = [
	&"gun", &"bag", &"buildings", &"perks", &"box", &"cash", &"news", &"person", &"crew",
	&"friends", &"network", &"house", &"plus", &"jobs", &"bank", &"quests", &"map", &"messages",
	&"music", &"truck", &"leaf", &"atm", &"wrench", &"trash", &"taxi", &"key", &"crosshair",
	&"cash_in", &"cash_out",
	&"lock", &"lock_open", &"star", &"rank", &"phone", &"contact", &"shop", &"save", &"cap", &"pizza",
	&"workbench", &"player", &"pump", &"pistol", &"bomb", &"vest", &"washer",
	&"spoiler", &"roof", &"front_lip", &"rear_lip", &"side_skirt", &"wheel", &"paint", &"underglow", &"engine", &"gear",
	&"discord", &"pin", &"close", &"globe",
	&"grid", &"couch", &"bed", &"chair", &"table", &"cabinet", &"lamp", &"stove", &"gamepad",
	&"shelf", &"painting", &"rug", &"vase",
	&"excavator", &"backpack", &"body",
	&"bug", &"clip", &"block", &"garage", &"eye_off",
	&"play", &"lifebuoy", &"leave", &"skull", &"difficulty_0", &"difficulty_1", &"difficulty_2",
	&"stuck_runner", &"power", &"car",
]
## The [code]discord[/code] glyph: the Discord mark's outline, x -1..1 (its
## eyes are [constant DISCORD_EYES]).
const DISCORD_OUTLINE: Array[Vector2] = [
	Vector2(0.694, -0.631), Vector2(0.628, -0.660), Vector2(0.561, -0.685), Vector2(0.492, -0.708),
	Vector2(0.423, -0.728), Vector2(0.352, -0.744), Vector2(0.282, -0.758), Vector2(0.229, -0.650),
	Vector2(0.164, -0.659), Vector2(0.098, -0.664), Vector2(0.033, -0.667), Vector2(-0.033, -0.667),
	Vector2(-0.099, -0.664), Vector2(-0.164, -0.659), Vector2(-0.229, -0.650), Vector2(-0.282, -0.758),
	Vector2(-0.353, -0.744), Vector2(-0.423, -0.727), Vector2(-0.493, -0.708), Vector2(-0.561, -0.685),
	Vector2(-0.629, -0.659), Vector2(-0.695, -0.631), Vector2(-0.756, -0.534), Vector2(-0.810, -0.438),
	Vector2(-0.856, -0.343), Vector2(-0.896, -0.247), Vector2(-0.928, -0.152), Vector2(-0.954, -0.058),
	Vector2(-0.974, 0.037), Vector2(-0.988, 0.131), Vector2(-0.997, 0.224), Vector2(-1.000, 0.318),
	Vector2(-0.998, 0.411), Vector2(-0.992, 0.504), Vector2(-0.933, 0.545), Vector2(-0.874, 0.583),
	Vector2(-0.812, 0.619), Vector2(-0.749, 0.653), Vector2(-0.685, 0.683), Vector2(-0.620, 0.711),
	Vector2(-0.553, 0.736), Vector2(-0.485, 0.758), Vector2(-0.446, 0.702), Vector2(-0.410, 0.643),
	Vector2(-0.377, 0.583), Vector2(-0.436, 0.559), Vector2(-0.492, 0.532), Vector2(-0.548, 0.502),
	Vector2(-0.506, 0.470), Vector2(-0.409, 0.510), Vector2(-0.310, 0.542), Vector2(-0.208, 0.565),
	Vector2(-0.104, 0.579), Vector2(0.000, 0.583), Vector2(0.104, 0.579), Vector2(0.208, 0.565),
	Vector2(0.310, 0.542), Vector2(0.409, 0.510), Vector2(0.506, 0.470), Vector2(0.548, 0.502),
	Vector2(0.492, 0.532), Vector2(0.435, 0.559), Vector2(0.377, 0.583), Vector2(0.410, 0.644),
	Vector2(0.446, 0.702), Vector2(0.485, 0.758), Vector2(0.545, 0.738), Vector2(0.605, 0.717),
	Vector2(0.663, 0.693), Vector2(0.721, 0.667), Vector2(0.777, 0.638), Vector2(0.833, 0.608),
	Vector2(0.887, 0.575), Vector2(0.940, 0.541), Vector2(0.992, 0.504), Vector2(0.999, 0.398),
	Vector2(1.000, 0.293), Vector2(0.994, 0.192), Vector2(0.983, 0.092), Vector2(0.966, -0.006),
	Vector2(0.943, -0.101), Vector2(0.915, -0.194), Vector2(0.881, -0.285), Vector2(0.842, -0.375),
	Vector2(0.798, -0.462), Vector2(0.748, -0.547),
]
## Eye centres of the Discord mark (x, y) and their radii (z, w).
const DISCORD_EYES: Array[Vector4] = [Vector4(-0.332, 0.076, 0.18, 0.2), Vector4(0.332, 0.076, 0.18, 0.2)]
## The [code]pistol[/code] glyph: the pistol model side on, a white
## silhouette baked by [code]tools/generate_item_icons.gd -- --silhouette=pistol[/code].
const PISTOL_PICTURE := "res://assets/UI/Glyphs/pistol.png"
## The [code]globe[/code] glyph (languages): hand-drawn pixel art in the
## Glyphs set's 2 px grid, scaled by whole art pixels so it stays crisp.
const GLOBE_PICTURE := "res://assets/UI/Glyphs/globe.png"
## Height share of the plate's centre ([method plate_rect]). A tile with no
## [member hint] (the Mission Planner's) sits its plate and name lower, so the
## pair stays centred where plate, name and hint sat.
const PLATE_Y := 0.56
const PLATE_Y_NAME_ONLY := 0.58
## Unlock juice length ([method play_unlock]).
const UNLOCK_SECONDS := 1.0
## Hover glow cap while locked.
const LOCKED_LIT := 0.4
## [member icon_only]: the glyph's unit (half its size) against the tile's
## short side, so the glyph fills about 0.4 of the key; [method plate_rect]
## is 3.2 of them, its box, never drawn.
const ICON_U := 0.2
## [member icon_only]: height share of the glyph's centre, high enough that
## the name fits between it and the bottom bar.
const ICON_Y := 0.35
## [member icon_only]: the name's font size against the key's side; it steps
## down (to [constant KEY_FS_MIN]) or wraps to two lines to fit.
const KEY_FS := 0.1
const KEY_FS_MIN := 8
## [member icon_only]: the state line ([member hint]) against the name's size.
const KEY_HINT_FS := 0.8
## [member icon_only]: line pitch against the font size (caps only).
const KEY_LINE := 1.18
## [member icon_only]: the name's side margin, px.
const KEY_PAD := 8.0
## [member icon_only]: the bottom bar's height over the key's foot against
## its side ([method key_bar_y]).
const KEY_BAR := 0.085
## Smallest size a tile's name steps down to for a long translation.
const CAPTION_MIN_PX := 14

var picture: Texture2D
var glyph: StringName = &""
var caption := ""
## The short line under the name; "" for none.
var hint := ""
## Translation context of [member hint] on an [member icon_only] key (the
## difficulty level's).
var hint_context: StringName = &""
## Translation context of [member caption] (a difficulty level's name).
var caption_context: StringName = &""
## Height share of the plate's centre; below 0 it is [constant PLATE_Y] (or
## [constant PLATE_Y_NAME_ONLY]). A picker card ([PauseWindow]'s difficulty)
## sits it higher to leave the description room; a tile with no picture (the
## ATM's DEPOSIT / WITHDRAW) sits its plate and name in the middle.
var plate_y := -1.0
## Picture tile: the hint's font size, 0 to size it off the name.
var hint_px := 0
## The pick in force on a picker card: a bright 2 px outline, the inner
## corners and the bottom bar lit whether or not it is hovered.
var picked := false:
	set(value):
		picked = value
		queue_redraw()
## Square icon key: no picture or plate, a large glyph over the name in caps
## and [member hint] as a state line (set before it enters the tree). Focus lights it like hover, and it stays
## lit while focused after the mouse leaves (keyboard and pad focus).
var icon_only := false
## Lines the hint may wrap to (save slots show three).
var hint_lines := 2
## Colour of the glyph, the name and the bottom bar (the ATM's green
## WITHDRAW); alpha 0 keeps the theme's white.
var tint := Color(0, 0, 0, 0)
## Shut: the press is refused ([method deny]) and the tile draws its locked look.
var locked := false:
	set = set_locked
## Why it is shut; shown as the hint while [member locked].
var lock_reason := ""
## Shut for good rather than not yet: no [LOCKED] tag, the reason in red
## (a TILL OS tile the business has no use for).
var lock_plain := false
## Live content in place of a picture, laid out over the area above the
## glyph plate ([method preview_rect]); it takes no clicks. The planner's
## QUESTS tile lists the open objectives in it.
var preview: Control:
	set = set_preview
## A narrower tile sizes its plate and name off this full tile of its row
## ([HubWindow] sets it for a row's `ratio` under 1), so they line up.
var span_ref: Control:
	set = set_span_ref
var _lit := 0.0
var _lit_tween: Tween
## 0..1 padlock-to-glyph reveal while [method play_unlock] runs; -1 when idle.
var _reveal := -1.0
## Red flash after a refused press, 1 -> 0.
var _deny := 0.0
## Sideways shake of the whole face after a refused press, px.
var _shake := 0.0
var _fx_tween: Tween
## [method key_caption_fit]'s last answer and what it was for.
var _fit_for := ""
var _fit: Dictionary = {}

static var _grey: Dictionary = {} ## Texture2D -> its greyed-out copy
static var _pistol: Texture2D
static var _globe: Texture2D


func _ready() -> void:
	# Icon keys take keyboard focus; picture tiles are pointed at.
	focus_mode = Control.FOCUS_ALL if icon_only else Control.FOCUS_NONE
	action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if not icon_only:
		custom_minimum_size = Vector2(200, 300)
	tooltip_text = ""
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		add_theme_stylebox_override(state, UITheme.empty())
	Juicy.attach(self)
	mouse_entered.connect(_light.bind(1.0))
	mouse_exited.connect(_on_mouse_exited)
	focus_entered.connect(_light.bind(1.0))
	focus_exited.connect(_light.bind(0.0))
	resized.connect(func() -> void: pivot_offset = size * 0.5)
	resized.connect(_layout_preview)
	set_locked(locked)


func set_locked(on: bool) -> void:
	locked = on
	# No press squash or click on a shut tile; deny() answers instead.
	set_meta(Juicy.META_NO_PRESS, on)
	for child: Node in get_children(true):
		if child is Juicy.HoverBrackets:
			(child as Juicy.HoverBrackets).color = Color(1, 1, 1, 0.4) if on else Color(1, 1, 1)
	if on:
		_reveal = -1.0
	queue_redraw()


## Refused press: a short shake, the tag and the reason flash, the deny buzz.
func deny() -> void:
	_play_sfx(&"ui_error", -12.0)
	if _fx_tween != null and _fx_tween.is_valid():
		_fx_tween.kill()
	_fx_tween = create_tween()
	_fx_tween.set_parallel(true)
	_fx_tween.tween_method(_set_deny, 1.0, 0.0, 0.8).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	if Juicy.enabled():
		_fx_tween.tween_method(_set_shake, 0.0, 1.0, 0.34)


## The tile opens on screen: the shackle lifts, the padlock flies off, the
## glyph pops in and the plate brackets close, the picture colours back in.
func play_unlock() -> void:
	set_locked(false)
	if not Juicy.enabled() or not is_visible_in_tree():
		return
	_reveal = 0.0
	if _fx_tween != null and _fx_tween.is_valid():
		_fx_tween.kill()
	_fx_tween = create_tween()
	_fx_tween.tween_method(_set_reveal, 0.0, 1.0, UNLOCK_SECONDS)
	_fx_tween.tween_callback(func() -> void: _set_reveal(-1.0))
	_play_sfx(&"objective_done", -10.0)
	Juicy.punch(self, 1.035, 0.4)


func _set_reveal(v: float) -> void:
	_reveal = v
	queue_redraw()


func _set_deny(v: float) -> void:
	_deny = v
	queue_redraw()


func _set_shake(k: float) -> void:
	_shake = sin(k * TAU * 3.0) * 7.0 * (1.0 - k)
	queue_redraw()


## The mouse left: a focused tile keeps its light and hover corners (the
## theme's [method Juicy.attach] just dropped them).
func _on_mouse_exited() -> void:
	if has_focus():
		var marks := get_node_or_null(^"HoverBrackets") as Juicy.HoverBrackets
		if marks != null and not disabled:
			Juicy.hover_button(self, marks)
		return
	_light(0.0)


func _light(to: float) -> void:
	if disabled and to > 0.0:
		return
	if locked:
		to *= LOCKED_LIT
	if _lit_tween != null and _lit_tween.is_valid():
		_lit_tween.kill()
	_lit_tween = create_tween()
	_lit_tween.tween_method(_set_lit, _lit, to, 0.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _set_lit(v: float) -> void:
	_lit = v
	if preview != null:
		var k := lerpf(0.82, 1.0, v)
		preview.modulate = Color(k, k, k, preview.modulate.a)
	queue_redraw()


func set_preview(c: Control) -> void:
	if preview != null and preview != c and preview.get_parent() == self:
		remove_child(preview)
	preview = c
	if c == null:
		return
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.clip_contents = true
	if c.get_parent() == null:
		add_child(c)
	_set_lit(_lit)
	_layout_preview()


## The glyph's framed plate ([method _draw]); an [member icon_only] key's
## glyph box (no plate drawn).
func plate_rect() -> Rect2:
	if icon_only:
		var k := minf(size.x, size.y) * ICON_U
		return Rect2(Vector2(size.x * 0.5, size.y * ICON_Y) - Vector2.ONE * k * 1.6, Vector2.ONE * k * 3.2)
	var share := plate_y if plate_y >= 0.0 else (PLATE_Y if not hint.is_empty() else PLATE_Y_NAME_ONLY)
	var c := Vector2(size.x * 0.5, size.y * share)
	var u := clampf(minf(_span(), size.y) * 0.13, 30.0, 78.0)
	return Rect2(c - Vector2.ONE * u * 1.6, Vector2.ONE * u * 3.2)


## Half the glyph's size, px ([method paint_glyph]'s unit).
func glyph_unit() -> float:
	return plate_rect().size.x / 3.2


## Draws the glyph plate, its brackets and the inner corner brackets: every
## tile but an [member icon_only] key.
func framed() -> bool:
	return not icon_only


## The width the plate and the name are sized for: [member span_ref]'s when
## set, else this tile's.
func _span() -> float:
	if span_ref != null and is_instance_valid(span_ref) and span_ref.size.x > 0.0:
		return span_ref.size.x
	return size.x


func set_span_ref(tile: Control) -> void:
	span_ref = tile
	if tile != null and not tile.resized.is_connected(_on_span_ref_resized):
		tile.resized.connect(_on_span_ref_resized)
	_on_span_ref_resized()


func _on_span_ref_resized() -> void:
	_layout_preview()
	queue_redraw()


## Where [member preview] sits: inside the corner brackets, above the plate.
func preview_rect() -> Rect2:
	var pad := 22.0
	return Rect2(pad, pad, maxf(0.0, size.x - pad * 2.0), maxf(0.0, plate_rect().position.y - 22.0 - pad))


func _layout_preview() -> void:
	if preview == null:
		return
	var box := preview_rect()
	preview.position = box.position
	preview.size = box.size


## How shut the tile looks, 1 locked .. 0 open (fades out during the reveal).
func _lock_look() -> float:
	if _reveal >= 0.0:
		return 1.0 - smoothstep(0.25, 0.85, _reveal)
	return 1.0 if locked else 0.0


func _draw() -> void:
	var w := size.x
	var h := size.y
	var fade := 0.45 if disabled else 1.0
	var shut := _lock_look()
	draw_set_transform(Vector2(_shake, 0.0))
	# Slightly brighter than the window behind it.
	var top := Color("1d1d1d").lerp(Color("2a2a2a"), _lit)
	var bottom := Color("101010").lerp(Color("171717"), _lit)
	draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(w, 0), Vector2(w, h), Vector2(0, h)]),
		PackedColorArray([top, top, bottom, bottom]))
	var pic_h := h * 0.62
	if picture != null and not icon_only:
		# Cover crop into the top, a slow push-in on hover.
		var tex := picture.get_size()
		var fit := maxf(w / tex.x, pic_h / tex.y) * (1.0 + 0.05 * _lit)
		var src_size := Vector2(w, pic_h) / fit
		var src := Rect2((tex - src_size) * 0.5, src_size)
		var shade := lerpf(0.55, 0.95, _lit) * fade
		draw_texture_rect_region(picture, Rect2(0, 0, w, pic_h), src, Color(shade, shade, shade))
		if shut > 0.0:
			# Shut: the same crop in grey and darker, faded over the colour one.
			var dim := lerpf(0.34, 0.46, _lit)
			draw_texture_rect_region(_grey_of(picture), Rect2(0, 0, w, pic_h), src, Color(dim, dim, dim, shut))
		var mid := top.lerp(bottom, pic_h / maxf(h, 1.0))
		var clear := Color(mid, 0.0)
		var y0 := pic_h * 0.35
		draw_polygon(PackedVector2Array([Vector2(0, y0), Vector2(w, y0), Vector2(w, pic_h), Vector2(0, pic_h)]),
			PackedColorArray([clear, clear, mid, mid]))
		var dark := Color(0, 0, 0, 0.35)
		var none := Color(0, 0, 0, 0)
		draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(w, 0), Vector2(w, pic_h * 0.25), Vector2(0, pic_h * 0.25)]),
			PackedColorArray([dark, dark, none, none]))
	elif preview != null and not icon_only:
		# A recessed screen behind the live preview, where a picture would be.
		var well := preview_rect().grow(8.0)
		draw_rect(well, Color(0, 0, 0, lerpf(0.3, 0.42, _lit)))
		draw_rect(well, Color(UITheme.BORDER.lerp(UITheme.BORDER_LIT, _lit), 0.8), false, 1.0)
	# Glyph on a framed plate in the middle (an icon key's glyph stands bare).
	var plate := plate_rect()
	var c := plate.get_center()
	var u := plate.size.x / 3.2
	var deny_red := Color(UITheme.ERROR, _deny)
	var framed := framed()
	if framed:
		draw_rect(plate, Color(0.02, 0.02, 0.02, lerpf(0.72, 0.85, _lit)))
		draw_rect(plate, UITheme.BORDER_LIT.lerp(UITheme.WINDOW_EDGE, _lit).blend(deny_red), false, 1.0)
	var ink := Color(0.07, 0.07, 0.07)
	var glyph_col := Color(_ink_text().lerp(_ink_lit(), _lit), fade)
	if _reveal >= 0.0:
		# Unlocking: the plate brackets close in from outside, bright.
		var k := ease_back(clampf((_reveal - 0.35) / 0.45, 0.0, 1.0))
		if framed:
			brackets(self, plate.grow(lerpf(16.0, 4.0, k)), 10.0,
				Color(UITheme.BRACKET, minf(1.0, _reveal * 3.0)))
		paint_lock_reveal(self, glyph, c, u, _reveal, glyph_col, ink)
	elif locked:
		if framed:
			brackets(self, plate.grow(4.0), 10.0, UITheme.BRACKET_DIM.lerp(UITheme.BRACKET, _lit).blend(deny_red))
		paint_lock_reveal(self, glyph, c, u, 0.0, Color(UITheme.TEXT_DIM.lerp(UITheme.TEXT, _lit), fade), ink)
	else:
		if framed:
			brackets(self, plate.grow(4.0), 10.0, UITheme.BRACKET_DIM.lerp(UITheme.BRACKET, _lit))
		paint_glyph(self, glyph, c + Vector2(0, u * 0.08), u, Color(0, 0, 0, 0.55), Color(0, 0, 0, 0.55))
		paint_glyph(self, glyph, c, u, glyph_col, ink)
	if not icon_only:
		_draw_caption(w, plate, fade, shut)
	else:
		_draw_key_caption(w, fade)
	# A bar along the bottom that stretches on hover.
	var bar_inset := 56.0 if not icon_only else 36.0
	var bar_w := lerpf(minf(40.0, w * 0.26), w - bar_inset, _lit)
	var bar_y := h - 20.0 if not icon_only else key_bar_y()
	var bar_col := Color(1, 1, 1) if tint.a <= 0.0 else Color(tint, 1.0)
	draw_rect(Rect2((w - bar_w) * 0.5, bar_y, bar_w, 2.0),
		Color(bar_col, lerpf(0.3, 0.95, _lit)).lerp(Color(UITheme.ERROR, 0.9), _deny))
	# Thin outline and inner corner brackets, like the game windows. An icon
	# key keeps the outline alone: the theme's hover brackets are its corners.
	draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0),
		UITheme.BORDER_LIT.lerp(UITheme.WINDOW_EDGE, _lit).blend(deny_red), false, 1.0)
	if framed:
		brackets(self, Rect2(Vector2.ONE * 7.0, size - Vector2.ONE * 14.0), 18.0,
			UITheme.BRACKET_DIM.lerp(UITheme.BRACKET, maxf(_lit, 1.0 if picked else 0.0)))
	if picked:
		draw_rect(Rect2(1.0, 1.0, w - 2.0, h - 2.0), UITheme.ACCENT_BRIGHT, false, 2.0)
		draw_rect(Rect2(28.0, bar_y, w - 56.0, 2.0), UITheme.ACCENT_BRIGHT)
	draw_set_transform(Vector2.ZERO)


## The name under the plate, then the [LOCKED] tag and the hint.
func _draw_caption(w: float, plate: Rect2, fade: float, shut: float) -> void:
	var font := UITheme.font_title()
	var fs := clampi(int(_span() * 0.085), 20, 40)
	var y := plate.end.y + 22.0 + float(fs)
	var name_col := Color(_ink_text().lerp(_ink_lit(), _lit), fade)
	name_col = name_col.lerp(UITheme.TEXT_MUTED.lerp(UITheme.TEXT_DIM, _lit), shut)
	var shown := Loc.text(caption, caption_context)
	var cap_fs := caption_size(font, shown, fs, w)
	draw_string_outline(font, Vector2(0, y), shown, HORIZONTAL_ALIGNMENT_CENTER, w, cap_fs, 6, Color(0, 0, 0, 0.9))
	draw_string(font, Vector2(0, y), shown, HORIZONTAL_ALIGNMENT_CENTER, w, cap_fs, name_col)
	var body := UITheme.font_body()
	var hs := _hint_size(fs)
	var hint_y := y + 14.0 + float(hs)
	if shut > 0.0 and not lock_plain:
		# The perk tree's red [LOCKED] tag, then why.
		var ts := hs + 1
		var tag_col := Color(UITheme.ERROR.lerp(Color("ff7a70"), _deny), shut)
		var tag := "[%s]" % Loc.text("LOCKED")
		draw_string_outline(font, Vector2(0, hint_y), tag, HORIZONTAL_ALIGNMENT_CENTER, w, ts, 4,
			Color(0, 0, 0, 0.9 * shut))
		draw_string(font, Vector2(0, hint_y), tag, HORIZONTAL_ALIGNMENT_CENTER, w, ts, tag_col)
		hint_y += 10.0 + float(hs)
	var line := Loc.text(lock_reason if shut > 0.5 and not lock_reason.is_empty() else hint)
	if not line.is_empty():
		var hint_col := UITheme.TEXT_MUTED.lerp(UITheme.TEXT_DIM, _lit)
		if shut > 0.5:
			hint_col = UITheme.TEXT_DIM.lerp(UITheme.TEXT, _deny)
			if lock_plain:
				hint_col = UITheme.ERROR.lerp(Color("ff7a70"), _deny)
		draw_multiline_string(body, Vector2(16, hint_y), line, HORIZONTAL_ALIGNMENT_CENTER,
			w - 32.0, hs, hint_lines, hint_col)


## Glyph and name colour at rest: [member tint] when set, else the theme's text.
func _ink_text() -> Color:
	return UITheme.TEXT if tint.a <= 0.0 else Color(tint, 1.0)


## Glyph and name colour lit (hover / focus): a touch brighter than at rest.
func _ink_lit() -> Color:
	return UITheme.ACCENT_BRIGHT if tint.a <= 0.0 else Color(tint, 1.0).lerp(Color.WHITE, 0.35)


## Picture tile: the hint's font size under a name of [param fs].
func _hint_size(fs: int) -> int:
	return hint_px if hint_px > 0 else clampi(int(fs * 0.42), 12, 16)


## [member icon_only]: the name as the key shows it (caps, the running
## language's own capitals).
func caption_text() -> String:
	return Loc.upper(Loc.text(caption, caption_context), "", caption)


## [member icon_only]: the state line as the key shows it, "" for none.
func hint_text() -> String:
	return "" if hint.is_empty() else Loc.upper(Loc.text(hint, hint_context), "", hint)


## [member icon_only]: the name's lines and font size for this key's width
## ([method fit_lines]); with a state line under it the name keeps one line.
func key_caption_fit() -> Dictionary:
	var shown := caption_text()
	var lines := 1 if not hint.is_empty() else 2
	var fs := maxi(KEY_FS_MIN, roundi(minf(size.x, size.y) * KEY_FS))
	var width := size.x - KEY_PAD * 2.0
	var want := "%s|%d|%d|%.1f" % [shown, lines, fs, width]
	if want != _fit_for:
		_fit_for = want
		_fit = fit_lines(UITheme.font_title(), shown, width, fs, KEY_FS_MIN, lines)
	return _fit


## [member icon_only]: the bottom bar's y.
func key_bar_y() -> float:
	return size.y - minf(size.x, size.y) * KEY_BAR


## [member icon_only]: the state line's font size under a name of
## [param fs], stepped down to fit [param width].
func key_hint_size(fs: int, width: float) -> int:
	var hs := maxi(KEY_FS_MIN, roundi(fs * KEY_HINT_FS))
	var state := hint_text()
	if state.is_empty():
		return hs
	return int(fit_lines(UITheme.font_title(), state, width, hs, KEY_FS_MIN, 1)["fs"])


## [member icon_only]: where the name and the state line go, centred between
## the glyph and the bottom bar: {"lines", "fs", "state", "hs", "box"}; "box"
## is the text's bounds in the key.
func key_caption_layout() -> Dictionary:
	var fit := key_caption_fit()
	var lines: PackedStringArray = fit["lines"]
	var fs := int(fit["fs"])
	var state := hint_text()
	var hs := key_hint_size(fs, size.x - KEY_PAD * 2.0)
	var font := UITheme.font_title()
	var plate := plate_rect()
	var top := plate.get_center().y + plate.size.y / 3.2 * 1.15
	var bottom := key_bar_y() - minf(size.x, size.y) * 0.05
	var block := fs * KEY_LINE * lines.size() + (hs * KEY_LINE if not state.is_empty() else 0.0)
	var wide := _widest(font, lines, fs)
	if not state.is_empty():
		wide = maxf(wide, font.get_string_size(state, HORIZONTAL_ALIGNMENT_LEFT, -1, hs).x)
	var box := Rect2((size.x - wide) * 0.5, (top + bottom - block) * 0.5, wide, block)
	return {"lines": lines, "fs": fs, "state": state, "hs": hs, "box": box}


## [member icon_only]: the name (one or two lines) and the state line
## ([method key_caption_layout]).
func _draw_key_caption(w: float, fade: float) -> void:
	var lay := key_caption_layout()
	var lines: PackedStringArray = lay["lines"]
	var fs := int(lay["fs"])
	var state := String(lay["state"])
	var hs := int(lay["hs"])
	var font := UITheme.font_title()
	var y := (lay["box"] as Rect2).position.y
	var name_col := Color(UITheme.TEXT_DIM.lerp(UITheme.ACCENT_BRIGHT, _lit), fade)
	var outline := Color(0, 0, 0, 0.9)
	for line: String in lines:
		# Caps sit centred in their line: the baseline under about 0.72 of the size.
		var base := y + (fs * KEY_LINE + fs * 0.72) * 0.5
		draw_string_outline(font, Vector2(0, base), line, HORIZONTAL_ALIGNMENT_CENTER, w, fs, 4, outline)
		draw_string(font, Vector2(0, base), line, HORIZONTAL_ALIGNMENT_CENTER, w, fs, name_col)
		y += fs * KEY_LINE
	if not state.is_empty():
		var base := y + (hs * KEY_LINE + hs * 0.72) * 0.5
		var state_col := Color(UITheme.TEXT_MUTED.lerp(UITheme.TEXT_DIM, _lit), fade)
		draw_string_outline(font, Vector2(0, base), state, HORIZONTAL_ALIGNMENT_CENTER, w, hs, 4, outline)
		draw_string(font, Vector2(0, base), state, HORIZONTAL_ALIGNMENT_CENTER, w, hs, state_col)


## How [param text] fits [param width] in [param font]: one line at
## [param fs], stepping down to 0.85 of it; else (with [param max_lines] 2) two
## lines split where they balance best (at a space; a CJK name with none at
## any character), from [param fs] down to [param fs_min]; else one line
## stepping on down to [param fs_min]. Returns {"fs": int, "lines":
## PackedStringArray}.
static func fit_lines(font: Font, text: String, width: float, fs: int, fs_min: int, max_lines: int) -> Dictionary:
	var one_min := maxi(fs_min, ceili(fs * 0.85))
	for at in range(fs, one_min - 1, -1):
		if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, at).x <= width:
			return {"fs": at, "lines": PackedStringArray([text])}
	if max_lines >= 2:
		for at in range(fs, fs_min - 1, -1):
			var two := _split_two(font, text, at)
			if two.size() == 2 and _widest(font, two, at) <= width:
				return {"fs": at, "lines": two}
	for at in range(one_min - 1, fs_min - 1, -1):
		if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, at).x <= width:
			return {"fs": at, "lines": PackedStringArray([text])}
	return {"fs": fs_min, "lines": _split_two(font, text, fs_min) if max_lines >= 2 else PackedStringArray([text])}


## [param text] in two lines split where the wider one is narrowest; one line
## when it has nowhere to split.
static func _split_two(font: Font, text: String, fs: int) -> PackedStringArray:
	var cuts: Array[int] = []
	for i in text.length():
		if text[i] == " ":
			cuts.append(i)
	if cuts.is_empty() and text.length() > 1 and text.unicode_at(0) >= 0x2E80:
		for i in range(1, text.length()):
			cuts.append(i)
	var best := PackedStringArray([text])
	var best_w := INF
	for i: int in cuts:
		var a := text.substr(0, i).strip_edges()
		var b := text.substr(i).strip_edges()
		if a.is_empty() or b.is_empty():
			continue
		var pair := PackedStringArray([a, b])
		var wide := _widest(font, pair, fs)
		if wide < best_w:
			best_w = wide
			best = pair
	return best


static func _widest(font: Font, lines: PackedStringArray, fs: int) -> float:
	var out := 0.0
	for line: String in lines:
		out = maxf(out, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	return out


## A longer translation shrinks to fit the tile instead of running off it,
## down to [constant CAPTION_MIN_PX].
static func caption_size(font: Font, shown: String, fs: int, w: float) -> int:
	var cap_fs := fs
	while cap_fs > CAPTION_MIN_PX and font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, cap_fs).x > w - 16.0:
		cap_fs -= 1
	return cap_fs


## [constant UITheme.FIT_HOOK]: the name past the tile at its smallest size,
## a hint that wraps to more lines than [member hint_lines] shows, or text
## that runs into the bottom bar.
func text_fit_issues() -> PackedStringArray:
	var out := PackedStringArray()
	if icon_only or size.x <= 0.0:
		return out
	var w := size.x
	var font := UITheme.font_title()
	var fs := clampi(int(_span() * 0.085), 20, 40)
	var shown := Loc.text(caption, caption_context)
	var cap_fs := caption_size(font, shown, fs, w)
	var cap_w := font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, cap_fs).x
	if cap_w > w - 16.0 + 0.5:
		out.append("name \"%s\" is %d px at %d in %d" % [shown, ceili(cap_w), cap_fs, roundi(w - 16.0)])  # NO_TRANSLATE
	var y := plate_rect().end.y + 22.0 + float(fs)
	var hs := _hint_size(fs)
	var hint_y := y + 14.0 + float(hs)
	var shut := _lock_look()
	if shut > 0.0 and not lock_plain:
		hint_y += 10.0 + float(hs)
	var line := Loc.text(lock_reason if shut > 0.5 and not lock_reason.is_empty() else hint)
	var bottom := y
	if not line.is_empty():
		var body := UITheme.font_body()
		var lines := ceili(body.get_multiline_string_size(line, HORIZONTAL_ALIGNMENT_CENTER, w - 32.0, hs).y
			/ maxf(1.0, body.get_height(hs)) - 0.01)
		if lines > hint_lines:
			out.append("hint \"%s\" needs %d lines, shows %d" % [line.left(40), lines, hint_lines])  # NO_TRANSLATE
		bottom = hint_y + body.get_height(hs) * float(mini(lines, hint_lines) - 1) + body.get_descent(hs)
	if bottom > size.y - 20.0 + 0.5:
		out.append("caption runs %d px into the bottom bar" % ceili(bottom - (size.y - 20.0)))  # NO_TRANSLATE
	return out


## A greyed-out, darker copy of [param tex] for locked tiles (made once).
static func _grey_of(tex: Texture2D) -> Texture2D:
	if _grey.has(tex):
		return _grey[tex]
	var img := tex.get_image()
	if img == null:
		return tex
	if img.is_compressed():
		img.decompress()
	img.adjust_bcs(1.0, 0.85, 0.0)
	var out := ImageTexture.create_from_image(img)
	_grey[tex] = out
	return out


## Sfx without a hard dependency (the editor and tools draw tiles too).
func _play_sfx(id: StringName, volume: float) -> void:
	var sfx := get_node_or_null(^"/root/Sfx")
	if sfx != null:
		sfx.play_ui(id, volume)


static func ease_back(k: float) -> float:
	var c1 := 1.70158
	return 1.0 + (c1 + 1.0) * pow(k - 1.0, 3.0) + c1 * pow(k - 1.0, 2.0)


## Padlock over a ghost of [param kind] that opens into the real glyph as
## [param t] runs 0..1: the shackle lifts, the padlock rises and fades, the
## glyph pops in. 0 is the locked plate; 1 is the plain glyph. The locked hub
## tile and the HUD's UNLOCKED card both draw it. An empty [param kind] draws
## the padlock alone (the card lays a picture icon under it itself).
static func paint_lock_reveal(ci: CanvasItem, kind: StringName, c: Vector2, u: float, t: float,
		col: Color, ink: Color) -> void:
	var pop := clampf((t - 0.4) / 0.5, 0.0, 1.0)
	if kind != &"" and pop < 1.0:
		paint_glyph(ci, kind, c, u, Color(col, col.a * 0.1), Color(0, 0, 0, 0))
	# Below a few px the glyph's polygons are too thin to triangulate.
	var s := u * ease_back(pop)
	if kind != &"" and pop > 0.0 and s >= 4.0:
		var a := minf(1.0, pop * 2.5) * col.a
		paint_glyph(ci, kind, c + Vector2(0, s * 0.08), s, Color(0, 0, 0, 0.55 * a), Color(0, 0, 0, 0.55 * a))
		paint_glyph(ci, kind, c, s, Color(col, a), ink)
	var lift := smoothstep(0.0, 0.25, t) * 0.32
	var off := clampf((t - 0.28) / 0.34, 0.0, 1.0)
	if off >= 1.0:
		return
	var jiggle := sin(t * 70.0) * 0.04 * (1.0 - smoothstep(0.0, 0.25, t)) if t > 0.0 else 0.0
	var lu := u * 0.72 * (1.0 + 0.3 * off)
	var at := c + Vector2(jiggle * u, -off * u * 0.9)
	var lock_col := Color(col, col.a * (1.0 - off))
	_padlock(ci, at + Vector2(0, lu * 0.08), lu, Color(0, 0, 0, 0.55 * lock_col.a), Color(0, 0, 0, 0), lift)
	_padlock(ci, at, lu, lock_col, Color(ink, ink.a * (1.0 - off)), lift)


## L-shaped corners round [param r], [param l] long.
static func brackets(ci: CanvasItem, r: Rect2, l: float, col: Color, t: float = 2.0) -> void:
	var x0 := r.position.x
	var y0 := r.position.y
	var x1 := r.end.x
	var y1 := r.end.y
	ci.draw_rect(Rect2(x0, y0, l, t), col)
	ci.draw_rect(Rect2(x0, y0, t, l), col)
	ci.draw_rect(Rect2(x1 - l, y0, l, t), col)
	ci.draw_rect(Rect2(x1 - t, y0, t, l), col)
	ci.draw_rect(Rect2(x0, y1 - t, l, t), col)
	ci.draw_rect(Rect2(x0, y1 - l, t, l), col)
	ci.draw_rect(Rect2(x1 - l, y1 - t, l, t), col)
	ci.draw_rect(Rect2(x1 - t, y1 - l, t, l), col)


## Big flat icon centred on [param c], [param u] is half its size. [param ink]
## fills the cut-outs (windows, the $).
static func paint_glyph(ci: CanvasItem, kind: StringName, c: Vector2, u: float, col: Color, ink: Color) -> void:
	match kind:
		&"gun":
			_poly(ci, c, u, [Vector2(-0.95, -0.42), Vector2(0.95, -0.42), Vector2(0.95, -0.02), Vector2(-0.95, -0.02)], col)
			_poly(ci, c, u, [Vector2(0.72, -0.54), Vector2(0.84, -0.54), Vector2(0.84, -0.42), Vector2(0.72, -0.42)], col)
			_poly(ci, c, u, [Vector2(-0.88, -0.02), Vector2(-0.36, -0.02), Vector2(-0.46, 0.86), Vector2(-0.98, 0.80)], col)
			ci.draw_arc(c + Vector2(-0.1, 0.0) * u, 0.24 * u, 0.0, PI, 16, col, 0.09 * u)
			_poly(ci, c, u, [Vector2(-0.16, -0.02), Vector2(-0.06, -0.02), Vector2(-0.1, 0.16), Vector2(-0.18, 0.16)], col)
			for i in 4:
				var x := -0.12 + 0.2 * i
				_poly(ci, c, u, [Vector2(x, -0.36), Vector2(x + 0.08, -0.36), Vector2(x + 0.08, -0.08), Vector2(x, -0.08)], ink)
		&"bag":
			ci.draw_circle(c + Vector2(0.0, 0.24) * u, 0.68 * u, col)
			_poly(ci, c, u, [Vector2(-0.28, -0.5), Vector2(0.28, -0.5), Vector2(0.2, -0.3), Vector2(-0.2, -0.3)], col)
			_poly(ci, c, u, [Vector2(-0.5, -0.9), Vector2(0.5, -0.9), Vector2(0.24, -0.5), Vector2(-0.24, -0.5)], col)
			_poly(ci, c, u, [Vector2(-0.32, -0.58), Vector2(0.32, -0.58), Vector2(0.32, -0.46), Vector2(-0.32, -0.46)], ink)
			_dollar(ci, c + Vector2(0.0, 0.24) * u, u, ink)
		&"buildings":
			var blocks := [
				Rect2(-0.98, -0.18, 0.6, 1.08), Rect2(-0.3, -0.92, 0.62, 1.82), Rect2(0.4, -0.5, 0.58, 1.4),
			]
			for b: Rect2 in blocks:
				_rect(ci, c, u, b, col)
				var y := b.position.y + 0.14
				while y < b.end.y - 0.2:
					var x := b.position.x + 0.1
					while x < b.end.x - 0.16:
						_rect(ci, c, u, Rect2(x, y, 0.12, 0.12), ink)
						x += 0.2
					y += 0.24
			_rect(ci, c, u, Rect2(-1.08, 0.9, 2.16, 0.08), col)
		&"perks":
			var ys := [-0.6, -0.1, 0.4]
			for i in ys.size():
				var y: float = ys[i]
				var fade := Color(col, col.a * (1.0 - 0.28 * i))
				_poly(ci, c, u, [Vector2(-0.82, y + 0.36), Vector2(0.0, y - 0.42), Vector2(0.82, y + 0.36),
					Vector2(0.82, y + 0.64), Vector2(0.0, y - 0.14), Vector2(-0.82, y + 0.64)], fade)
		&"box":
			_rect(ci, c, u, Rect2(-0.82, -0.36, 1.64, 1.22), col)
			_rect(ci, c, u, Rect2(-0.94, -0.7, 1.88, 0.28), col)
			_rect(ci, c, u, Rect2(-0.12, -0.7, 0.24, 0.9), ink)
		&"cash":
			_rect(ci, c, u, Rect2(-0.98, -0.52, 1.96, 1.04), col)
			ci.draw_rect(Rect2(c + Vector2(-0.82, -0.36) * u, Vector2(1.64, 0.72) * u), ink, false, maxf(2.0, 0.06 * u))
			ci.draw_circle(c, 0.24 * u, ink)
		&"cash_in", &"cash_out":
			# ATM DEPOSIT / WITHDRAW: a note over the machine's slot, an
			# arrow down into it or up out of it.
			_rect(ci, c, u, Rect2(-0.78, -0.2, 1.56, 0.72), col)
			ci.draw_rect(Rect2(c + Vector2(-0.64, -0.08) * u, Vector2(1.28, 0.48) * u), ink, false, maxf(2.0, 0.06 * u))
			ci.draw_circle(c + Vector2(0.0, 0.16) * u, 0.15 * u, ink)
			_rect(ci, c, u, Rect2(-0.98, 0.62, 1.96, 0.16), col)
			_rect(ci, c, u, Rect2(-0.11, -0.98 if kind == &"cash_in" else -0.62, 0.22, 0.38), col)
			if kind == &"cash_in":
				_poly(ci, c, u, [Vector2(-0.36, -0.62), Vector2(0.36, -0.62), Vector2(0.0, -0.28)], col)
			else:
				_poly(ci, c, u, [Vector2(-0.36, -0.6), Vector2(0.0, -0.96), Vector2(0.36, -0.6)], col)
		&"washer":
			# A front-loading washer: control strip with knobs, round door, cash inside.
			_rect(ci, c, u, Rect2(-0.82, -0.94, 1.64, 1.88), col)
			_rect(ci, c, u, Rect2(-0.82, -0.58, 1.64, 0.08), ink)
			ci.draw_circle(c + Vector2(-0.56, -0.76) * u, 0.08 * u, ink)
			_rect(ci, c, u, Rect2(0.12, -0.8, 0.5, 0.1), ink)
			ci.draw_circle(c + Vector2(0.0, 0.2) * u, 0.56 * u, ink)
			ci.draw_circle(c + Vector2(0.0, 0.2) * u, 0.44 * u, col)
			_dollar(ci, c + Vector2(0.0, 0.2) * u, u * 0.8, ink)
		&"card":
			# A bank card: magnetic stripe across the top, a chip under it.
			_rect(ci, c, u, Rect2(-0.98, -0.62, 1.96, 1.24), col)
			_rect(ci, c, u, Rect2(-0.98, -0.4, 1.96, 0.24), ink)
			_rect(ci, c, u, Rect2(-0.74, 0.02, 0.4, 0.3), ink)
			_rect(ci, c, u, Rect2(0.1, 0.34, 0.64, 0.1), ink)
		&"news":
			_rect(ci, c, u, Rect2(-0.74, -0.92, 1.48, 1.84), col)
			_rect(ci, c, u, Rect2(-0.58, -0.76, 1.16, 0.26), ink)
			_rect(ci, c, u, Rect2(-0.58, -0.36, 0.52, 0.52), ink)
			for y: float in [-0.34, -0.14, 0.06, 0.32, 0.52, 0.72]:
				var x0 := 0.06 if y < 0.2 else -0.58
				_rect(ci, c, u, Rect2(x0, y, 0.58 - x0, 0.08), ink)
		&"person":
			_person(ci, c, u, 1.0, col)
		# Character sheet tabs ([InventoryWindow]): the bag, then the body.
		&"backpack":
			# Front on: carry loop, rounded shoulders, a flap seam, a front pocket.
			ci.draw_arc(c + Vector2(0.0, -0.72) * u, 0.2 * u, PI, TAU, 12, col, 0.1 * u)
			_poly(ci, c, u, [Vector2(-0.42, -0.74), Vector2(0.42, -0.74), Vector2(0.66, -0.5),
				Vector2(0.66, 0.94), Vector2(-0.66, 0.94), Vector2(-0.66, -0.5)], col)
			_rect(ci, c, u, Rect2(-0.66, -0.2, 1.32, 0.09), ink)
			_rect(ci, c, u, Rect2(-0.42, 0.14, 0.84, 0.6), ink)
			_rect(ci, c, u, Rect2(-0.32, 0.32, 0.64, 0.32), col)
		&"body":
			# A standing figure, head to feet.
			ci.draw_circle(c + Vector2(0.0, -0.74) * u, 0.21 * u, col)
			_poly(ci, c, u, [Vector2(-0.36, -0.46), Vector2(0.36, -0.46), Vector2(0.28, 0.14),
				Vector2(-0.28, 0.14)], col)
			_poly(ci, c, u, [Vector2(-0.48, -0.44), Vector2(-0.36, -0.46), Vector2(-0.4, 0.16),
				Vector2(-0.54, 0.14)], col)
			_poly(ci, c, u, [Vector2(0.36, -0.46), Vector2(0.48, -0.44), Vector2(0.54, 0.14),
				Vector2(0.4, 0.16)], col)
			_poly(ci, c, u, [Vector2(-0.28, 0.14), Vector2(-0.03, 0.14), Vector2(-0.06, 0.96),
				Vector2(-0.27, 0.96)], col)
			_poly(ci, c, u, [Vector2(0.03, 0.14), Vector2(0.28, 0.14), Vector2(0.27, 0.96),
				Vector2(0.06, 0.96)], col)
		&"crew":
			var back := Color(col, col.a * 0.55)
			_person(ci, c + Vector2(-0.62, 0.14) * u, u, 0.72, back)
			_person(ci, c + Vector2(0.62, 0.14) * u, u, 0.72, back)
			_person(ci, c + Vector2(0.0, 0.04) * u, u, 0.9, ink)
			_person(ci, c, u, 0.86, col)
		&"friends":
			_person(ci, c + Vector2(-0.36, 0.06) * u, u, 0.8, Color(col, col.a * 0.6))
			_person(ci, c + Vector2(0.34, 0.08) * u, u, 0.84, ink)
			_person(ci, c + Vector2(0.34, 0.04) * u, u, 0.8, col)
			_rect(ci, c, u, Rect2(0.58, -0.98, 0.12, 0.44), col)
			_rect(ci, c, u, Rect2(0.42, -0.82, 0.44, 0.12), col)
		&"network":
			_rect(ci, c, u, Rect2(-0.92, -0.82, 1.84, 1.18), col)
			_rect(ci, c, u, Rect2(-0.78, -0.68, 1.56, 0.9), ink)
			_rect(ci, c, u, Rect2(-0.1, 0.36, 0.2, 0.26), col)
			_rect(ci, c, u, Rect2(-0.48, 0.62, 0.96, 0.12), col)
			for i in 3:
				_rect(ci, c, u, Rect2(-0.5 + i * 0.36, -0.12 - i * 0.16, 0.2, 0.22 + i * 0.16), col)
		&"house":
			_poly(ci, c, u, [Vector2(0.0, -0.98), Vector2(0.98, -0.1), Vector2(-0.98, -0.1)], col)
			_rect(ci, c, u, Rect2(-0.72, -0.12, 1.44, 1.0), col)
			_rect(ci, c, u, Rect2(-0.16, 0.34, 0.32, 0.54), ink)
			_rect(ci, c, u, Rect2(-0.56, 0.06, 0.26, 0.24), ink)
			_rect(ci, c, u, Rect2(0.3, 0.06, 0.26, 0.24), ink)
		&"block":
			# One walk-up under a flat cornice: big windows and a street door,
			# bold enough to read on a map pin beside the house.
			_rect(ci, c, u, Rect2(-0.66, -0.84, 1.32, 1.72), col)
			_rect(ci, c, u, Rect2(-0.8, -0.98, 1.6, 0.2), col)
			for row in 3:
				for side in 2:
					_rect(ci, c, u, Rect2(-0.46 + side * 0.6, -0.6 + row * 0.38, 0.32, 0.22), ink)
			_rect(ci, c, u, Rect2(-0.16, 0.5, 0.32, 0.38), ink)
		&"garage":
			# Low lock-up under a shallow roof, a roll-up door with slats.
			_poly(ci, c, u, [Vector2(-1.0, -0.3), Vector2(-0.62, -0.8), Vector2(0.62, -0.8),
				Vector2(1.0, -0.3)], col)
			_rect(ci, c, u, Rect2(-0.92, -0.32, 1.84, 1.2), col)
			_rect(ci, c, u, Rect2(-0.66, -0.06, 1.32, 0.94), ink)
			for i in 2:
				_rect(ci, c, u, Rect2(-0.66, 0.2 + i * 0.32, 1.32, 0.15), col)
		&"plus":
			_rect(ci, c, u, Rect2(-0.14, -0.8, 0.28, 1.6), col)
			_rect(ci, c, u, Rect2(-0.8, -0.14, 1.6, 0.28), col)
		&"jobs":
			_rect(ci, c, u, Rect2(-0.92, -0.42, 1.84, 1.24), col)
			_rect(ci, c, u, Rect2(-0.36, -0.74, 0.72, 0.36), col)
			_rect(ci, c, u, Rect2(-0.22, -0.62, 0.44, 0.22), ink)
			_rect(ci, c, u, Rect2(-0.92, 0.04, 1.84, 0.1), ink)
			_rect(ci, c, u, Rect2(-0.12, -0.04, 0.24, 0.26), col)
		&"bank":
			_poly(ci, c, u, [Vector2(0.0, -0.98), Vector2(0.98, -0.5), Vector2(-0.98, -0.5)], col)
			_rect(ci, c, u, Rect2(-0.92, -0.44, 1.84, 0.12), col)
			for i in 4:
				_rect(ci, c, u, Rect2(-0.78 + i * 0.44, -0.26, 0.24, 0.92), col)
			_rect(ci, c, u, Rect2(-0.98, 0.72, 1.96, 0.18), col)
			ci.draw_circle(c + Vector2(0.0, -0.66) * u, 0.1 * u, ink)
		&"quests":
			_rect(ci, c, u, Rect2(-0.72, -0.82, 1.44, 1.76), col)
			_rect(ci, c, u, Rect2(-0.3, -0.96, 0.6, 0.26), col)
			_rect(ci, c, u, Rect2(-0.18, -0.9, 0.36, 0.12), ink)
			for i in 3:
				var y := -0.42 + i * 0.42
				_poly(ci, c, u, [Vector2(-0.52, y), Vector2(-0.42, y - 0.08), Vector2(-0.32, y + 0.02),
					Vector2(-0.12, y - 0.2), Vector2(-0.04, y - 0.12), Vector2(-0.32, y + 0.18)], ink)
				_rect(ci, c, u, Rect2(0.04, y - 0.08, 0.5, 0.1), ink)
		&"map":
			_poly(ci, c, u, [Vector2(-0.98, -0.66), Vector2(-0.34, -0.86), Vector2(-0.34, 0.86), Vector2(-0.98, 0.66)], col)
			_poly(ci, c, u, [Vector2(-0.3, -0.86), Vector2(0.3, -0.66), Vector2(0.3, 0.86), Vector2(-0.3, 0.66)], Color(col, col.a * 0.7))
			_poly(ci, c, u, [Vector2(0.34, -0.66), Vector2(0.98, -0.86), Vector2(0.98, 0.66), Vector2(0.34, 0.86)], col)
			ci.draw_circle(c + Vector2(0.0, -0.18) * u, 0.24 * u, ink)
			_poly(ci, c, u, [Vector2(-0.2, -0.06), Vector2(0.2, -0.06), Vector2(0.0, 0.34)], ink)
			ci.draw_circle(c + Vector2(0.0, -0.18) * u, 0.09 * u, col)
		&"messages":
			_rect(ci, c, u, Rect2(-0.94, -0.76, 1.88, 1.2), col)
			_poly(ci, c, u, [Vector2(-0.5, 0.42), Vector2(-0.1, 0.42), Vector2(-0.56, 0.9)], col)
			for i in 3:
				_rect(ci, c, u, Rect2(-0.7, -0.54 + i * 0.3, 1.4 - i * 0.4, 0.12), ink)
		&"music":
			ci.draw_circle(c + Vector2(-0.4, 0.56) * u, 0.3 * u, col)
			ci.draw_circle(c + Vector2(0.52, 0.4) * u, 0.3 * u, col)
			_rect(ci, c, u, Rect2(-0.18, -0.86, 0.14, 1.42), col)
			_rect(ci, c, u, Rect2(0.74, -1.02, 0.14, 1.42), col)
			_poly(ci, c, u, [Vector2(-0.18, -0.86), Vector2(0.88, -1.02), Vector2(0.88, -0.74), Vector2(-0.18, -0.58)], col)
		&"truck":
			_rect(ci, c, u, Rect2(-1.0, -0.62, 1.22, 1.0), col)
			_poly(ci, c, u, [Vector2(0.26, -0.3), Vector2(0.7, -0.3), Vector2(1.0, 0.06), Vector2(1.0, 0.38),
				Vector2(0.26, 0.38)], col)
			_poly(ci, c, u, [Vector2(0.38, -0.2), Vector2(0.64, -0.2), Vector2(0.84, 0.04), Vector2(0.38, 0.04)], ink)
			for x: float in [-0.6, 0.6]:
				ci.draw_circle(c + Vector2(x, 0.5) * u, 0.24 * u, col)
				ci.draw_circle(c + Vector2(x, 0.5) * u, 0.1 * u, ink)
		&"leaf":
			# Five-fingered leaf on a stem.
			for i in 5:
				var a := deg_to_rad(-90.0 + (float(i) - 2.0) * 34.0)
				var tip := Vector2(cos(a), sin(a)) * (0.95 - absf(float(i) - 2.0) * 0.18)
				var side := Vector2(-tip.y, tip.x).normalized() * 0.15
				var base := Vector2(0.0, 0.25)
				_poly(ci, c, u, [base, base + (tip - base) * 0.5 + side, tip, base + (tip - base) * 0.5 - side], col)
			_rect(ci, c, u, Rect2(-0.05, 0.2, 0.1, 0.75), col)
		&"atm":
			_rect(ci, c, u, Rect2(-0.72, -0.95, 1.44, 1.9), col)
			_rect(ci, c, u, Rect2(-0.52, -0.75, 1.04, 0.56), ink)
			for i in 3:
				for j in 3:
					_rect(ci, c, u, Rect2(-0.48 + j * 0.26, -0.04 + i * 0.22, 0.18, 0.14), ink)
			_rect(ci, c, u, Rect2(-0.4, 0.74, 0.8, 0.08), ink)
		&"wrench":
			var dir := Vector2(1.0, -1.0).normalized()
			var n := Vector2(-dir.y, dir.x)
			var a0 := -dir * 0.62
			var a1 := dir * 0.42
			_poly(ci, c, u, [a0 + n * 0.13, a1 + n * 0.13, a1 - n * 0.13, a0 - n * 0.13], col)
			ci.draw_circle(c + (dir * 0.62) * u, 0.36 * u, col)
			_poly(ci, c, u, [dir * 0.62 + n * 0.1, dir * 1.05 + n * 0.12, dir * 1.05 - n * 0.12, dir * 0.62 - n * 0.1], ink)
			ci.draw_circle(c + a0 * u, 0.22 * u, col)
		&"trash":
			_rect(ci, c, u, Rect2(-0.62, -0.5, 1.24, 1.42), col)
			_rect(ci, c, u, Rect2(-0.82, -0.72, 1.64, 0.16), col)
			_rect(ci, c, u, Rect2(-0.2, -0.92, 0.4, 0.16), col)
			for x: float in [-0.34, -0.06, 0.22]:
				_rect(ci, c, u, Rect2(x, -0.3, 0.12, 1.02), ink)
		&"taxi":
			# Side-on cab with the roof sign.
			_rect(ci, c, u, Rect2(-0.18, -0.86, 0.36, 0.18), col)
			_poly(ci, c, u, [Vector2(-0.56, -0.6), Vector2(0.46, -0.6), Vector2(0.72, -0.12),
				Vector2(-0.8, -0.12)], col)
			_poly(ci, c, u, [Vector2(-0.46, -0.48), Vector2(-0.08, -0.48), Vector2(-0.08, -0.2),
				Vector2(-0.62, -0.2)], ink)
			_poly(ci, c, u, [Vector2(0.04, -0.48), Vector2(0.38, -0.48), Vector2(0.56, -0.2),
				Vector2(0.04, -0.2)], ink)
			_rect(ci, c, u, Rect2(-1.0, -0.14, 2.0, 0.5), col)
			for i in 5:
				_rect(ci, c, u, Rect2(-0.9 + i * 0.4, 0.02, 0.2, 0.14), ink)
			for x: float in [-0.56, 0.56]:
				ci.draw_circle(c + Vector2(x, 0.42) * u, 0.24 * u, col)
				ci.draw_circle(c + Vector2(x, 0.42) * u, 0.1 * u, ink)
		&"car":
			# Side-on hatch, nose right: a low cabin over a long body, two
			# windows, two wheels (an owned car's map pin).
			_poly(ci, c, u, [Vector2(-0.62, -0.62), Vector2(0.3, -0.62), Vector2(0.66, -0.16),
				Vector2(-0.84, -0.16)], col)
			_poly(ci, c, u, [Vector2(-0.52, -0.5), Vector2(-0.12, -0.5), Vector2(-0.12, -0.24),
				Vector2(-0.68, -0.24)], ink)
			_poly(ci, c, u, [Vector2(0.0, -0.5), Vector2(0.24, -0.5), Vector2(0.48, -0.24),
				Vector2(0.0, -0.24)], ink)
			_poly(ci, c, u, [Vector2(-1.0, -0.18), Vector2(0.72, -0.18), Vector2(1.0, 0.04),
				Vector2(1.0, 0.34), Vector2(-1.0, 0.34)], col)
			_rect(ci, c, u, Rect2(0.82, -0.04, 0.14, 0.1), ink)
			for x: float in [-0.56, 0.56]:
				ci.draw_circle(c + Vector2(x, 0.4) * u, 0.26 * u, ink)
				ci.draw_circle(c + Vector2(x, 0.4) * u, 0.2 * u, col)
				ci.draw_circle(c + Vector2(x, 0.4) * u, 0.08 * u, ink)
		&"key":
			ci.draw_circle(c + Vector2(-0.5, 0.0) * u, 0.42 * u, col)
			ci.draw_circle(c + Vector2(-0.5, 0.0) * u, 0.17 * u, ink)
			_rect(ci, c, u, Rect2(-0.14, -0.09, 1.1, 0.18), col)
			_rect(ci, c, u, Rect2(0.56, 0.09, 0.14, 0.26), col)
			_rect(ci, c, u, Rect2(0.8, 0.09, 0.14, 0.34), col)
		&"crosshair":
			ci.draw_arc(c, 0.66 * u, 0.0, TAU, 32, col, 0.14 * u)
			for d: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
				var side := Vector2(-d.y, d.x) * 0.06
				_poly(ci, c, u, [d * 0.26 + side, d * 1.0 + side, d * 1.0 - side, d * 0.26 - side], col)
			ci.draw_circle(c, 0.1 * u, col)
		&"lock":
			_padlock(ci, c, u, col, ink, 0.0)
		&"lock_open":
			_padlock(ci, c, u, col, ink, 0.32)
		&"star":
			_star(ci, c, u, 1.0, 0.42, col)
		&"rank":
			# Family rank: a shield with a star cut out of it.
			_poly(ci, c, u, [Vector2(-0.8, -0.92), Vector2(0.8, -0.92), Vector2(0.8, 0.12),
				Vector2(0.0, 0.98), Vector2(-0.8, 0.12)], col)
			_star(ci, c + Vector2(0.0, -0.06) * u, u, 0.5, 0.21, ink)
		&"phone":
			_rect(ci, c, u, Rect2(-0.52, -0.98, 1.04, 1.96), col)
			_rect(ci, c, u, Rect2(-0.4, -0.76, 0.8, 1.4), ink)
			_rect(ci, c, u, Rect2(-0.14, -0.9, 0.28, 0.06), ink)
			ci.draw_circle(c + Vector2(0.0, 0.81) * u, 0.08 * u, ink)
			for i in 3:
				_rect(ci, c, u, Rect2(-0.28 + (i % 2) * 0.2, -0.6 + i * 0.36, 0.36, 0.22), col)
		&"contact":
			# A contact card: portrait on the left, lines on the right.
			_rect(ci, c, u, Rect2(-0.98, -0.66, 1.96, 1.32), col)
			_person(ci, c + Vector2(-0.46, 0.06) * u, u, 0.56, ink)
			_rect(ci, c, u, Rect2(0.06, -0.34, 0.7, 0.13), ink)
			_rect(ci, c, u, Rect2(0.06, -0.06, 0.54, 0.1), ink)
			_rect(ci, c, u, Rect2(0.06, 0.16, 0.62, 0.1), ink)
			_rect(ci, c, u, Rect2(-0.98, -0.66, 1.96, 0.1), ink)
		&"shop":
			# Storefront under a striped awning.
			_rect(ci, c, u, Rect2(-0.82, -0.36, 1.64, 1.26), col)
			_poly(ci, c, u, [Vector2(-0.86, -0.92), Vector2(0.86, -0.92), Vector2(1.0, -0.46),
				Vector2(-1.0, -0.46)], col)
			for i in 5:
				var x := -0.8 + i * 0.4
				_poly(ci, c, u, [Vector2(x * 0.86 + 0.02, -0.9), Vector2(x * 0.86 + 0.16, -0.9),
					Vector2(x + 0.2, -0.48), Vector2(x + 0.04, -0.48)], ink)
			for i in 5:
				ci.draw_circle(c + Vector2(-0.8 + i * 0.4, -0.44) * u, 0.2 * u, col)
			_rect(ci, c, u, Rect2(-0.66, -0.08, 0.66, 0.5), ink)
			_rect(ci, c, u, Rect2(0.18, -0.08, 0.46, 0.98), ink)
			_rect(ci, c, u, Rect2(-1.0, 0.88, 2.0, 0.1), col)
		&"save":
			# Floppy disk: clipped corner, metal shutter with its slot, label.
			_poly(ci, c, u, [Vector2(-0.9, -0.9), Vector2(0.6, -0.9), Vector2(0.9, -0.6),
				Vector2(0.9, 0.9), Vector2(-0.9, 0.9)], col)
			_rect(ci, c, u, Rect2(-0.52, -0.9, 0.96, 0.6), ink)
			_rect(ci, c, u, Rect2(0.12, -0.8, 0.2, 0.4), col)
			_rect(ci, c, u, Rect2(-0.62, 0.06, 1.24, 0.72), ink)
			_rect(ci, c, u, Rect2(-0.46, 0.24, 0.92, 0.08), col)
			_rect(ci, c, u, Rect2(-0.46, 0.46, 0.7, 0.08), col)
		&"cap":
			# Baseball cap from the side: domed crown, band, peak to the right.
			var dome: Array = []
			for i in 13:
				var a := PI + PI * float(i) / 12.0
				dome.append(Vector2(-0.16, 0.22) + Vector2(cos(a) * 0.74, sin(a) * 0.82))
			_poly(ci, c, u, dome, col)
			_rect(ci, c, u, Rect2(-0.9, 0.14, 1.48, 0.26), col)
			_poly(ci, c, u, [Vector2(0.5, 0.16), Vector2(1.0, 0.3), Vector2(0.98, 0.46),
				Vector2(0.44, 0.4)], col)
			_rect(ci, c, u, Rect2(-0.9, 0.12, 1.48, 0.06), ink)
			_poly(ci, c, u, [Vector2(-0.2, -0.56), Vector2(-0.12, -0.56), Vector2(0.02, 0.12),
				Vector2(-0.06, 0.12)], ink)
			ci.draw_circle(c + Vector2(-0.16, -0.62) * u, 0.1 * u, col)
		&"pizza":
			# Whole pie from above: crust disc, cut into six, pepperoni.
			ci.draw_circle(c, 0.94 * u, col)
			ci.draw_arc(c, 0.78 * u, 0.0, TAU, 32, ink, 0.06 * u)
			for i in 3:
				var a := PI / 6.0 + PI * float(i) / 3.0
				var d := Vector2(cos(a), sin(a)) * 0.78 * u
				ci.draw_line(c - d, c + d, ink, maxf(1.5, 0.07 * u))
			for p: Vector2 in [Vector2(0.0, -0.46), Vector2(0.42, -0.1), Vector2(0.22, 0.42),
					Vector2(-0.3, 0.36), Vector2(-0.44, -0.18)]:
				ci.draw_circle(c + p * u, 0.13 * u, ink)
		&"workbench":
			# Crafting table: thick top with a vise and a hammer, legs, low shelf.
			_rect(ci, c, u, Rect2(-1.0, -0.26, 2.0, 0.26), col)
			_rect(ci, c, u, Rect2(-0.88, 0.0, 0.2, 0.92), col)
			_rect(ci, c, u, Rect2(0.68, 0.0, 0.2, 0.92), col)
			_rect(ci, c, u, Rect2(-0.88, 0.5, 1.76, 0.14), col)
			_rect(ci, c, u, Rect2(0.36, -0.62, 0.42, 0.3), col)
			_rect(ci, c, u, Rect2(0.46, -0.54, 0.22, 0.12), ink)
			_rect(ci, c, u, Rect2(-0.72, -0.78, 0.26, 0.34), col)
			_rect(ci, c, u, Rect2(-0.46, -0.66, 0.66, 0.12), col)
		&"player":
			# You: an arrowhead pointing the way you look (up = ahead).
			_poly(ci, c, u, [Vector2(0.0, -0.96), Vector2(0.74, 0.82), Vector2(0.0, 0.4),
				Vector2(-0.74, 0.82)], col)
		&"pump":
			# Fuel pump (the driver's gas gauge draws this one): body with a
			# window, base, hose arm and nozzle.
			_rect(ci, c, u, Rect2(-0.794, -0.853, 1.059, 1.529), col)
			_rect(ci, c, u, Rect2(-0.559, -0.618, 0.588, 0.412), ink)
			_rect(ci, c, u, Rect2(-0.971, 0.618, 1.412, 0.235), col)
			var hose := PackedVector2Array()
			for p: Vector2 in [Vector2(0.265, -0.5), Vector2(0.618, -0.5), Vector2(0.794, -0.265),
					Vector2(0.794, 0.382), Vector2(0.971, 0.5)]:
				hose.append(c + p * u)
			ci.draw_polyline(hose, col, maxf(1.0, 0.188 * u), true)
			ci.draw_line(c + Vector2(0.618, -0.5) * u, c + Vector2(0.676, -0.853) * u, col,
				maxf(1.2, 0.235 * u), true)
		&"pistol":
			# The game's pistol, side on: a baked white silhouette
			# ([constant PISTOL_PICTURE]) tinted like a drawn glyph.
			var tex := _pistol_picture()
			if tex == null:
				paint_glyph(ci, &"gun", c, u, col, ink)
				return
			var px := tex.get_size()
			var fit := 1.96 * u / maxf(px.x, px.y)
			ci.draw_texture_rect(tex, Rect2(c - px * fit * 0.5, px * fit), false, col)
		&"globe":
			var globe := _globe_picture()
			if globe == null:
				ci.draw_arc(c, 0.9 * u, 0.0, TAU, 32, col, maxf(1.0, 0.14 * u))
				return
			var gpx := globe.get_size()
			var gfit := maxf(0.5, roundf(1.96 * u / maxf(gpx.x, gpx.y) * 2.0) * 0.5)
			ci.draw_texture_rect(globe, Rect2((c - gpx * gfit * 0.5).round(), gpx * gfit), false, col)
		&"bomb":
			# Round bomb: body with a highlight, the fuse cap, a curled fuse
			# and a spark at its tip.
			ci.draw_circle(c + Vector2(-0.12, 0.2) * u, 0.7 * u, col)
			ci.draw_arc(c + Vector2(-0.12, 0.2) * u, 0.44 * u, deg_to_rad(200.0), deg_to_rad(250.0), 10, ink,
				maxf(1.5, 0.12 * u))
			_poly(ci, c, u, [Vector2(0.18, -0.6), Vector2(0.5, -0.32), Vector2(0.34, -0.14), Vector2(0.02, -0.42)], col)
			var fuse := PackedVector2Array()
			for p: Vector2 in [Vector2(0.36, -0.44), Vector2(0.5, -0.66), Vector2(0.66, -0.72), Vector2(0.72, -0.86)]:
				fuse.append(c + p * u)
			ci.draw_polyline(fuse, col, maxf(1.2, 0.09 * u), true)
			_star(ci, c + Vector2(0.78, -0.94) * u, u, 0.22, 0.07, col)
		&"vest":
			# Body armour from the front: shoulder straps round a scooped neck,
			# cut-in arm holes, a chest plate patch and the waist strap.
			var body: Array = [Vector2(-0.52, -0.96)]
			for i in 9:
				var a := PI - PI * float(i) / 8.0
				body.append(Vector2(cos(a) * 0.26, -0.96 + sin(a) * 0.42))
			body.append_array([Vector2(0.52, -0.96), Vector2(0.58, -0.62), Vector2(0.68, -0.42),
				Vector2(0.84, -0.32), Vector2(0.84, 0.86), Vector2(-0.84, 0.86), Vector2(-0.84, -0.32),
				Vector2(-0.68, -0.42), Vector2(-0.58, -0.62)])
			_poly(ci, c, u, body, col)
			_rect(ci, c, u, Rect2(-0.3, -0.32, 0.6, 0.3), ink)
			_rect(ci, c, u, Rect2(-0.84, 0.3, 1.68, 0.14), ink)
		# Clothing store tabs ([ClothingShopWindow], [constant ClothingCatalog.TABS]).
		&"shirt":
			# T-shirt from the front: short sleeves out, a notch at the neck.
			_poly(ci, c, u, [Vector2(-0.3, -0.88), Vector2(-0.12, -0.88), Vector2(0.0, -0.72),
				Vector2(0.12, -0.88), Vector2(0.3, -0.88), Vector2(0.98, -0.5), Vector2(0.74, -0.06),
				Vector2(0.5, -0.22), Vector2(0.5, 0.9), Vector2(-0.5, 0.9), Vector2(-0.5, -0.22),
				Vector2(-0.74, -0.06), Vector2(-0.98, -0.5)], col)
			_rect(ci, c, u, Rect2(-0.5, 0.66, 1.0, 0.07), ink)
		&"pants":
			# Trousers from the front: waistband, fly, two legs.
			_poly(ci, c, u, [Vector2(-0.6, -0.92), Vector2(0.6, -0.92), Vector2(0.68, 0.92),
				Vector2(0.16, 0.92), Vector2(0.0, -0.24), Vector2(-0.16, 0.92), Vector2(-0.68, 0.92)], col)
			_rect(ci, c, u, Rect2(-0.6, -0.72, 1.2, 0.08), ink)
			_rect(ci, c, u, Rect2(-0.03, -0.64, 0.06, 0.34), ink)
		&"glove":
			# Open glove, palm on: four fingers, the thumb out right, a cuff.
			var tops: Array[float] = [-0.72, -0.9, -0.86, -0.66]
			for i in 4:
				var x := -0.46 + 0.21 * i
				_rect(ci, c, u, Rect2(x, tops[i], 0.18, 0.6), col)
				ci.draw_circle(c + Vector2(x + 0.09, tops[i]) * u, 0.09 * u, col)
			_rect(ci, c, u, Rect2(-0.46, -0.24, 0.81, 0.76), col)
			_poly(ci, c, u, [Vector2(0.3, 0.24), Vector2(0.3, -0.1), Vector2(0.8, -0.44),
				Vector2(0.96, -0.3), Vector2(0.5, 0.3)], col)
			_rect(ci, c, u, Rect2(-0.5, 0.5, 0.89, 0.44), col)
			_rect(ci, c, u, Rect2(-0.5, 0.5, 0.89, 0.07), ink)
		&"shoe":
			# Sneaker side on, toe right: the upper, a lace row, the sole.
			_poly(ci, c, u, [Vector2(-0.92, -0.42), Vector2(-0.44, -0.46), Vector2(-0.3, -0.12),
				Vector2(0.38, 0.0), Vector2(0.84, 0.16), Vector2(0.96, 0.4), Vector2(-0.92, 0.4)], col)
			for i in 3:
				_rect(ci, c, u, Rect2(-0.18 + 0.2 * i, -0.08 + 0.04 * i, 0.12, 0.06), ink)
			_rect(ci, c, u, Rect2(-0.98, 0.46, 1.96, 0.2), col)
			_rect(ci, c, u, Rect2(-0.98, 0.4, 1.96, 0.06), ink)
		&"glasses":
			# Shades from the front: two lenses, the bridge, the arms' stubs.
			_poly(ci, c, u, [Vector2(-0.98, -0.3), Vector2(-0.12, -0.3), Vector2(-0.2, 0.18),
				Vector2(-0.4, 0.32), Vector2(-0.8, 0.32), Vector2(-0.94, 0.16)], col)
			_poly(ci, c, u, [Vector2(0.98, -0.3), Vector2(0.12, -0.3), Vector2(0.2, 0.18),
				Vector2(0.4, 0.32), Vector2(0.8, 0.32), Vector2(0.94, 0.16)], col)
			_rect(ci, c, u, Rect2(-0.16, -0.28, 0.32, 0.1), col)
			_rect(ci, c, u, Rect2(-0.78, -0.18, 0.2, 0.08), ink)
			_rect(ci, c, u, Rect2(0.38, -0.18, 0.2, 0.08), ink)
		# Character creator ([CharacterCreatorWindow]): the FACE tab, the body
		# type pair, the empty slot and the mouth shapes (CharacterLook.MOUTHS order).
		&"face":
			# A head front on: hair cap, two eyes, a mouth.
			var head: Array = []
			for i in 20:
				var a := TAU * float(i) / 20.0
				head.append(Vector2(cos(a) * 0.74, 0.06 + sin(a) * 0.9))
			_poly(ci, c, u, head, col)
			_poly(ci, c, u, [Vector2(-0.74, -0.06), Vector2(-0.6, -0.6), Vector2(-0.2, -0.86),
				Vector2(0.3, -0.84), Vector2(0.66, -0.56), Vector2(0.74, -0.06), Vector2(0.5, -0.36),
				Vector2(-0.1, -0.44), Vector2(-0.56, -0.3)], ink)
			ci.draw_circle(c + Vector2(-0.3, 0.06) * u, 0.12 * u, ink)
			ci.draw_circle(c + Vector2(0.3, 0.06) * u, 0.12 * u, ink)
			_rect(ci, c, u, Rect2(-0.3, 0.46, 0.6, 0.1), ink)
		&"male":
			# Mars sign: a ring, the arrow out to the top right.
			var w := maxf(2.0, 0.17 * u)
			ci.draw_arc(c + Vector2(-0.24, 0.24) * u, 0.5 * u, 0.0, TAU, 28, col, w)
			ci.draw_line(c + Vector2(0.1, -0.1) * u, c + Vector2(0.72, -0.72) * u, col, w)
			_poly(ci, c, u, [Vector2(0.94, -0.94), Vector2(0.94, -0.3), Vector2(0.3, -0.94)], col)
		&"female":
			# Venus sign: a ring, the cross below.
			var w := maxf(2.0, 0.17 * u)
			ci.draw_arc(c + Vector2(0.0, -0.32) * u, 0.5 * u, 0.0, TAU, 28, col, w)
			_rect(ci, c, u, Rect2(-0.085, 0.16, 0.17, 0.82), col)
			_rect(ci, c, u, Rect2(-0.36, 0.5, 0.72, 0.17), col)
		&"none":
			# Nothing on this slot: a ring with a slash.
			var w := maxf(2.0, 0.15 * u)
			ci.draw_arc(c, 0.78 * u, 0.0, TAU, 32, col, w)
			ci.draw_line(c + Vector2(-0.55, 0.55) * u, c + Vector2(0.55, -0.55) * u, col, w)
		&"mouth_0", &"mouth_1", &"mouth_2", &"mouth_3", &"mouth_4", &"mouth_5", &"mouth_6", &"mouth_7":
			_mouth(ci, c, u, int(String(kind).right(1)), col, ink)
		# Car Pimp categories ([CarCustomizeWindow]).
		&"spoiler":
			# GT wing seen from behind: blade on endplates and struts over the deck.
			_poly(ci, c, u, [Vector2(-0.96, 0.2), Vector2(0.96, 0.2), Vector2(1.0, 0.86), Vector2(-1.0, 0.86)], col)
			_rect(ci, c, u, Rect2(-0.82, 0.36, 0.42, 0.16), ink)
			_rect(ci, c, u, Rect2(0.4, 0.36, 0.42, 0.16), ink)
			_rect(ci, c, u, Rect2(-0.56, -0.36, 0.14, 0.58), col)
			_rect(ci, c, u, Rect2(0.42, -0.36, 0.14, 0.58), col)
			_poly(ci, c, u, [Vector2(-1.0, -0.66), Vector2(1.0, -0.66), Vector2(0.92, -0.36), Vector2(-0.92, -0.36)], col)
			_rect(ci, c, u, Rect2(-1.04, -0.86, 0.14, 0.56), col)
			_rect(ci, c, u, Rect2(0.9, -0.86, 0.14, 0.56), col)
		&"roof":
			_car_side(ci, c, u, col, ink)
			_poly(ci, c, u, [Vector2(-0.58, -0.74), Vector2(-0.14, -0.66), Vector2(-0.14, -0.56),
				Vector2(-0.5, -0.5)], col)
		&"side_skirt":
			_car_side(ci, c, u, col, ink)
			_rect(ci, c, u, Rect2(-0.32, 0.46, 0.66, 0.18), col)
			_rect(ci, c, u, Rect2(-0.32, 0.4, 0.66, 0.06), ink)
		&"front_lip", &"rear_lip":
			# The car head on: body, lamps, then the lip (or diffuser and pipes).
			_poly(ci, c, u, [Vector2(-0.62, -0.86), Vector2(0.62, -0.86), Vector2(0.84, -0.3),
				Vector2(-0.84, -0.3)], col)
			_poly(ci, c, u, [Vector2(-0.5, -0.74), Vector2(0.5, -0.74), Vector2(0.66, -0.36),
				Vector2(-0.66, -0.36)], ink)
			_rect(ci, c, u, Rect2(-1.0, -0.3, 2.0, 0.66), col)
			_rect(ci, c, u, Rect2(-0.86, -0.18, 0.4, 0.16), ink)
			_rect(ci, c, u, Rect2(0.46, -0.18, 0.4, 0.16), ink)
			if kind == &"front_lip":
				_rect(ci, c, u, Rect2(-0.32, -0.16, 0.64, 0.3), ink)
				_poly(ci, c, u, [Vector2(-1.06, 0.48), Vector2(1.06, 0.48), Vector2(0.9, 0.7), Vector2(-0.9, 0.7)], col)
			else:
				_rect(ci, c, u, Rect2(-0.86, 0.48, 1.72, 0.3), col)
				for i in 5:
					_rect(ci, c, u, Rect2(-0.3 + i * 0.13, 0.48, 0.05, 0.3), ink)
				for x: float in [-0.62, 0.62]:
					ci.draw_circle(c + Vector2(x, 0.63) * u, 0.13 * u, ink)
			_rect(ci, c, u, Rect2(-0.92, 0.36, 0.26, 0.12), col)
			_rect(ci, c, u, Rect2(0.66, 0.36, 0.26, 0.12), col)
		&"wheel":
			ci.draw_circle(c, 0.96 * u, col)
			ci.draw_circle(c, 0.62 * u, ink)
			ci.draw_circle(c, 0.52 * u, col)
			for i in 5:
				var a := -PI * 0.5 + TAU * float(i) / 5.0
				var d := Vector2(cos(a), sin(a))
				var side := Vector2(-d.y, d.x) * 0.07
				_poly(ci, c, u, [d * 0.2 + side, d * 0.48 + side * 1.6, d * 0.48 - side * 1.6, d * 0.2 - side], ink)
			ci.draw_circle(c, 0.12 * u, ink)
		&"gear":
			# Cog: eight square teeth round a ring with a hole.
			for i in 8:
				var a := TAU * float(i) / 8.0
				var d := Vector2(cos(a), sin(a))
				var side := Vector2(-d.y, d.x)
				_poly(ci, c, u, [d * 0.6 + side * 0.2, d * 0.98 + side * 0.15, d * 0.98 - side * 0.15,
					d * 0.6 - side * 0.2], col)
			ci.draw_circle(c, 0.72 * u, col)
			ci.draw_circle(c, 0.3 * u, ink)
		&"paint":
			# Spray can with a mist of dots off the nozzle.
			_rect(ci, c, u, Rect2(-0.62, -0.3, 0.74, 1.22), col)
			_poly(ci, c, u, [Vector2(-0.62, -0.3), Vector2(-0.48, -0.5), Vector2(-0.02, -0.5), Vector2(0.12, -0.3)], col)
			_rect(ci, c, u, Rect2(-0.4, -0.72, 0.3, 0.2), col)
			_rect(ci, c, u, Rect2(-0.62, 0.1, 0.74, 0.32), ink)
			for p: Vector3 in [Vector3(0.24, -0.66, 0.08), Vector3(0.48, -0.78, 0.1), Vector3(0.46, -0.5, 0.09),
					Vector3(0.74, -0.92, 0.09), Vector3(0.76, -0.62, 0.11), Vector3(0.72, -0.34, 0.08),
					Vector3(0.98, -0.78, 0.07), Vector3(0.98, -0.48, 0.07)]:
				ci.draw_circle(c + Vector2(p.x, p.y) * u, p.z * u, col)
		&"underglow":
			_car_side(ci, c + Vector2(0.0, -0.22) * u, u, col, ink)
			for i in 3:
				var y := 0.6 + i * 0.14
				var half := 0.9 - i * 0.22
				_rect(ci, c, u, Rect2(-half, y, half * 2.0, 0.07), Color(col, col.a * (0.9 - i * 0.28)))
		&"engine":
			# Rev gauge: arc, ticks, needle in the red.
			ci.draw_arc(c + Vector2(0.0, 0.18) * u, 0.86 * u, deg_to_rad(150.0), deg_to_rad(390.0), 32, col,
				maxf(2.0, 0.16 * u))
			for i in 7:
				var a := deg_to_rad(150.0 + 40.0 * i)
				var d := Vector2(cos(a), sin(a))
				ci.draw_line(c + (Vector2(0.0, 0.18) + d * 0.48) * u, c + (Vector2(0.0, 0.18) + d * 0.64) * u, col,
					maxf(1.5, 0.08 * u))
			var tip := Vector2(cos(deg_to_rad(330.0)), sin(deg_to_rad(330.0))) * 0.7
			var n := Vector2(-tip.y, tip.x).normalized() * 0.08
			_poly(ci, c + Vector2(0.0, 0.18) * u, u, [n, tip, -n], col)
			ci.draw_circle(c + Vector2(0.0, 0.18) * u, 0.16 * u, col)
			_rect(ci, c, u, Rect2(-0.34, 0.62, 0.68, 0.14), col)
		&"discord":
			_poly(ci, c, u, DISCORD_OUTLINE, col)
			for eye: Vector4 in DISCORD_EYES:
				var ring: Array = []
				for i in 20:
					var a := TAU * float(i) / 20.0
					ring.append(Vector2(eye.x + cos(a) * eye.z, eye.y + sin(a) * eye.w))
				_poly(ci, c, u, ring, ink)
		&"pin":
			# Push pin, needle down (the news card tilts it while unpinned).
			_rect(ci, c, u, Rect2(-0.5, -0.96, 1.0, 0.24), col)
			_poly(ci, c, u, [Vector2(-0.3, -0.72), Vector2(0.3, -0.72), Vector2(0.38, -0.16), Vector2(-0.38, -0.16)], col)
			_rect(ci, c, u, Rect2(-0.66, -0.18, 1.32, 0.22), col)
			_poly(ci, c, u, [Vector2(-0.08, 0.04), Vector2(0.08, 0.04), Vector2(0.0, 0.98)], col)
		&"close":
			for d: Vector2 in [Vector2(0.72, 0.72), Vector2(0.72, -0.72)]:
				ci.draw_line(c - d * u, c + d * u, col, maxf(2.0, 0.26 * u))
		# Build mode categories ([StoreBuildPanel] SHOP tabs).
		&"grid":
			for p: Vector2 in [Vector2(-0.88, -0.88), Vector2(0.08, -0.88), Vector2(-0.88, 0.08), Vector2(0.08, 0.08)]:
				_rect(ci, c, u, Rect2(p.x, p.y, 0.8, 0.8), col)
		&"couch":
			_rect(ci, c, u, Rect2(-0.78, -0.62, 1.56, 0.64), col)
			_rect(ci, c, u, Rect2(-0.78, 0.04, 1.56, 0.42), col)
			_rect(ci, c, u, Rect2(-0.04, 0.04, 0.08, 0.3), ink)
			_rect(ci, c, u, Rect2(-1.0, -0.22, 0.3, 0.78), col)
			_rect(ci, c, u, Rect2(0.7, -0.22, 0.3, 0.78), col)
			_rect(ci, c, u, Rect2(-0.9, 0.56, 0.16, 0.26), col)
			_rect(ci, c, u, Rect2(0.74, 0.56, 0.16, 0.26), col)
		&"bed":
			_rect(ci, c, u, Rect2(-1.0, -0.76, 0.2, 1.56), col)
			_rect(ci, c, u, Rect2(-0.74, -0.32, 0.5, 0.24), col)
			_rect(ci, c, u, Rect2(-0.8, -0.04, 1.8, 0.38), col)
			_rect(ci, c, u, Rect2(-0.8, 0.34, 1.8, 0.06), ink)
			_rect(ci, c, u, Rect2(-0.8, 0.4, 1.8, 0.2), col)
			_rect(ci, c, u, Rect2(0.82, 0.6, 0.18, 0.22), col)
		&"chair":
			_rect(ci, c, u, Rect2(-0.52, -0.98, 0.2, 1.06), col)
			_rect(ci, c, u, Rect2(-0.52, -0.02, 1.04, 0.22), col)
			_rect(ci, c, u, Rect2(-0.52, 0.2, 0.16, 0.78), col)
			_rect(ci, c, u, Rect2(0.36, 0.2, 0.16, 0.78), col)
		&"table":
			_rect(ci, c, u, Rect2(-1.0, -0.46, 2.0, 0.22), col)
			_rect(ci, c, u, Rect2(-0.78, -0.24, 1.56, 0.12), col)
			_rect(ci, c, u, Rect2(-0.86, -0.24, 0.18, 1.08), col)
			_rect(ci, c, u, Rect2(0.68, -0.24, 0.18, 1.08), col)
		&"cabinet":
			_rect(ci, c, u, Rect2(-0.76, -0.94, 1.52, 1.74), col)
			_rect(ci, c, u, Rect2(-0.04, -0.82, 0.08, 1.5), ink)
			_rect(ci, c, u, Rect2(-0.26, -0.22, 0.1, 0.32), ink)
			_rect(ci, c, u, Rect2(0.16, -0.22, 0.1, 0.32), ink)
			_rect(ci, c, u, Rect2(-0.7, 0.8, 0.18, 0.16), col)
			_rect(ci, c, u, Rect2(0.52, 0.8, 0.18, 0.16), col)
		&"lamp":
			_poly(ci, c, u, [Vector2(-0.34, -0.96), Vector2(0.34, -0.96), Vector2(0.62, -0.28), Vector2(-0.62, -0.28)], col)
			_rect(ci, c, u, Rect2(-0.07, -0.28, 0.14, 1.06), col)
			_rect(ci, c, u, Rect2(-0.5, 0.76, 1.0, 0.18), col)
		&"stove":
			_rect(ci, c, u, Rect2(-0.84, -0.94, 1.68, 0.2), col)
			_rect(ci, c, u, Rect2(-0.84, -0.66, 1.68, 1.6), col)
			for x: float in [-0.48, -0.16, 0.16, 0.48]:
				ci.draw_circle(c + Vector2(x, -0.44) * u, 0.09 * u, ink)
			_rect(ci, c, u, Rect2(-0.62, -0.16, 1.24, 0.84), ink)
			_rect(ci, c, u, Rect2(-0.5, -0.04, 1.0, 0.1), col)
		&"gamepad":
			ci.draw_circle(c + Vector2(-0.56, 0.12) * u, 0.44 * u, col)
			ci.draw_circle(c + Vector2(0.56, 0.12) * u, 0.44 * u, col)
			_rect(ci, c, u, Rect2(-0.56, -0.32, 1.12, 0.74), col)
			_rect(ci, c, u, Rect2(-0.68, -0.02, 0.36, 0.1), ink)
			_rect(ci, c, u, Rect2(-0.55, -0.15, 0.1, 0.36), ink)
			ci.draw_circle(c + Vector2(0.42, -0.04) * u, 0.09 * u, ink)
			ci.draw_circle(c + Vector2(0.64, 0.16) * u, 0.09 * u, ink)
		&"shelf":
			_rect(ci, c, u, Rect2(-0.92, -0.96, 0.14, 1.92), col)
			_rect(ci, c, u, Rect2(0.78, -0.96, 0.14, 1.92), col)
			for y: float in [-0.96, -0.3, 0.36]:
				_rect(ci, c, u, Rect2(-0.92, y, 1.84, 0.12), col)
			_rect(ci, c, u, Rect2(-0.92, 0.84, 1.84, 0.12), col)
			_rect(ci, c, u, Rect2(-0.6, -0.68, 0.34, 0.38), col)
			_rect(ci, c, u, Rect2(0.04, -0.74, 0.46, 0.44), col)
			_rect(ci, c, u, Rect2(-0.5, -0.02, 0.56, 0.38), col)
			_rect(ci, c, u, Rect2(0.26, 0.04, 0.28, 0.32), col)
		&"painting":
			_rect(ci, c, u, Rect2(-0.96, -0.76, 1.92, 1.52), col)
			_rect(ci, c, u, Rect2(-0.78, -0.58, 1.56, 1.16), ink)
			_poly(ci, c, u, [Vector2(-0.78, 0.58), Vector2(-0.24, -0.14), Vector2(0.12, 0.28), Vector2(0.38, 0.02),
				Vector2(0.78, 0.58)], col)
			ci.draw_circle(c + Vector2(0.44, -0.3) * u, 0.13 * u, col)
		&"rug":
			_rect(ci, c, u, Rect2(-0.8, -0.62, 1.6, 1.24), col)
			ci.draw_rect(Rect2(c + Vector2(-0.62, -0.44) * u, Vector2(1.24, 0.88) * u), ink, false, maxf(1.5, 0.08 * u))
			_poly(ci, c, u, [Vector2(0.0, -0.26), Vector2(0.3, 0.0), Vector2(0.0, 0.26), Vector2(-0.3, 0.0)], ink)
			for y: float in [-0.52, -0.26, 0.0, 0.26, 0.52]:
				_rect(ci, c, u, Rect2(-1.0, y - 0.04, 0.2, 0.08), col)
				_rect(ci, c, u, Rect2(0.8, y - 0.04, 0.2, 0.08), col)
		&"vase":
			ci.draw_circle(c + Vector2(0.0, 0.26) * u, 0.6 * u, col)
			_rect(ci, c, u, Rect2(-0.22, -0.62, 0.44, 0.5), col)
			_rect(ci, c, u, Rect2(-0.38, -0.76, 0.76, 0.16), col)
			_rect(ci, c, u, Rect2(-0.36, 0.78, 0.72, 0.16), col)
			_rect(ci, c, u, Rect2(-0.6, 0.16, 1.2, 0.08), ink)
		&"excavator":
			# Side view, facing right: tracks, body and cab, boom, arm, bucket
			# (build mode's key, [constant InputHints.BUILD_GLYPH]).
			_rect(ci, c, u, Rect2(-0.98, 0.54, 1.2, 0.34), col)
			ci.draw_circle(c + Vector2(-0.98, 0.71) * u, 0.17 * u, col)
			ci.draw_circle(c + Vector2(0.22, 0.71) * u, 0.17 * u, col)
			for x: float in [-0.74, -0.38, -0.02]:
				ci.draw_circle(c + Vector2(x, 0.71) * u, 0.08 * u, ink)
			_rect(ci, c, u, Rect2(-0.92, 0.1, 1.06, 0.36), col)
			_rect(ci, c, u, Rect2(-0.92, -0.44, 0.52, 0.56), col)
			_rect(ci, c, u, Rect2(-0.82, -0.34, 0.32, 0.26), ink)
			_poly(ci, c, u, [Vector2(-0.12, 0.14), Vector2(0.36, -0.8), Vector2(0.54, -0.7), Vector2(0.04, 0.26)], col)
			_poly(ci, c, u, [Vector2(0.36, -0.8), Vector2(0.54, -0.88), Vector2(0.92, -0.1), Vector2(0.76, -0.02)], col)
			_poly(ci, c, u, [Vector2(0.62, -0.06), Vector2(1.0, -0.14), Vector2(0.98, 0.3), Vector2(0.7, 0.22)], col)
		# Report a Bug ([BugReportWindow], the title screen's button under the globe).
		&"bug":
			# A beetle from above: head, antennae, a split shell, three legs a side.
			var w := maxf(1.5, 0.12 * u)
			for side: float in [-1.0, 1.0]:
				ci.draw_line(c + Vector2(0.1 * side, -0.68) * u, c + Vector2(0.44 * side, -0.98) * u, col, w)
				for leg: Vector3 in [Vector3(-0.12, -0.26, -0.3), Vector3(0.22, 0.2, 0.0), Vector3(0.52, 0.64, 0.4)]:
					var hip := Vector2(0.4 * side, leg.x)
					var knee := Vector2(0.72 * side, leg.y)
					ci.draw_line(c + hip * u, c + knee * u, col, w)
					ci.draw_line(c + knee * u, c + Vector2(0.96 * side, leg.y + leg.z * 0.5) * u, col, w)
			ci.draw_circle(c + Vector2(0.0, -0.56) * u, 0.24 * u, col)
			var shell: Array = []
			for i in 24:
				var a := TAU * float(i) / 24.0
				shell.append(Vector2(cos(a) * 0.5, 0.2 + sin(a) * 0.66))
			_poly(ci, c, u, shell, col)
			_rect(ci, c, u, Rect2(-0.035, -0.4, 0.07, 1.2), ink)
		&"clip":
			# A paperclip, leaning: two nested loops of one wire.
			var path := PackedVector2Array()
			var bends: Array = [[Vector2(0.0, -0.5), 0.36, 0.0], [Vector2(0.08, 0.56), 0.28, PI],
				[Vector2(0.0, -0.34), 0.2, 0.0]]
			path.append(Vector2(-0.36, 0.56))
			for i in bends.size():
				var bend: Array = bends[i]
				var mid: Vector2 = bend[0]
				var r: float = bend[1]
				var from: float = bend[2]
				for k in 13:
					var a := PI + from + PI * float(k) / 12.0
					path.append(mid + Vector2(cos(a), sin(a)) * r)
			path.append(Vector2(0.2, 0.36))
			var lean := Transform2D(deg_to_rad(35.0), c)
			var drawn := PackedVector2Array()
			for p: Vector2 in path:
				drawn.append(lean * (p * u))
			ci.draw_polyline(drawn, col, maxf(1.5, 0.13 * u), true)
		&"eye_off":
			# An eye struck through: a quick-slot item put away (HUD badge).
			_almond(ci, c, u, 1.0, 0.64, col)
			_almond(ci, c, u, 0.7, 0.34, ink)
			ci.draw_circle(c, 0.26 * u, col)
			var from := c + Vector2(-0.84, -0.84) * u
			var to := c + Vector2(0.84, 0.84) * u
			ci.draw_line(from, to, ink, maxf(3.0, roundf(0.4 * u)))
			ci.draw_line(from, to, col, maxf(1.0, roundf(0.18 * u)))
		# The pause menu's keys ([PauseWindow]).
		&"play":
			# Resume: a play triangle, point to the right.
			_poly(ci, c, u, [Vector2(-0.6, -0.86), Vector2(0.88, 0.0), Vector2(-0.6, 0.86)], col)
		&"lifebuoy":
			# I'm Stuck: a ring buoy, four hollow bands round it.
			var mid := 0.69 * u
			var band := 0.46 * u
			ci.draw_arc(c, mid, 0.0, TAU, 48, col, band)
			for i in 4:
				var a := PI * 0.25 + PI * 0.5 * float(i)
				ci.draw_arc(c, mid, a - 0.3, a + 0.3, 8, ink, band * 0.52)
		&"leave":
			# Leave Session: a door frame open to the right, an arrow out of it.
			_rect(ci, c, u, Rect2(-0.92, -0.9, 0.86, 0.18), col)
			_rect(ci, c, u, Rect2(-0.92, -0.9, 0.18, 1.8), col)
			_rect(ci, c, u, Rect2(-0.92, 0.72, 0.86, 0.18), col)
			_rect(ci, c, u, Rect2(-0.42, -0.1, 0.9, 0.2), col)
			_poly(ci, c, u, [Vector2(0.36, -0.48), Vector2(0.98, 0.0), Vector2(0.36, 0.48)], col)
		&"skull":
			_skull(ci, c, u, col, ink)
		&"difficulty_0", &"difficulty_1", &"difficulty_2":
			# Difficulty: the skull over three pips, one lit per level
			# ([Difficulty], EASY / MEDIUM / HARD).
			var level := String(kind).right(1).to_int()
			_skull(ci, c + Vector2(0.0, -0.2) * u, u * 0.8, col, ink)
			for i in 3:
				var pip := col if i <= level else Color(col, col.a * 0.25)
				_rect(ci, c, u, Rect2(-0.62 + 0.46 * i, 0.74, 0.32, 0.2), pip)
		&"stuck_runner":
			# I'm Stuck: a stick man running to the right, a warning sign
			# over his back leg, cut out of him by an ink rim.
			_stick_runner(ci, c + Vector2(-0.14, -0.12) * u, u * 0.84, col)
			_warning_sign(ci, c + Vector2(0.5, 0.5) * u, u * 0.5, col, ink)
		&"power":
			# Quit Game: the power sign, a ring open at the top with a bar
			# down into the gap.
			ci.draw_arc(c + Vector2(0.0, 0.08) * u, 0.7 * u, -PI * 0.5 + 0.62, PI * 1.5 - 0.62, 40, col,
				0.2 * u)
			_rect(ci, c, u, Rect2(-0.1, -0.96, 0.2, 0.92), col)
		_:
			_rect(ci, c, u, Rect2(-0.7, -0.7, 1.4, 1.4), col)


## A lens shape [param w] wide and [param h] tall each side of centre (the
## eye glyph's lids), no repeated points so it always triangulates.
static func _almond(ci: CanvasItem, c: Vector2, u: float, w: float, h: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for k in 17:
		var t := -1.0 + 2.0 * float(k) / 16.0
		pts.append(c + Vector2(t * w, -h * (1.0 - t * t)) * u)
	for k in range(15, 0, -1):
		var t := -1.0 + 2.0 * float(k) / 16.0
		pts.append(c + Vector2(t * w, h * (1.0 - t * t)) * u)
	ci.draw_colored_polygon(pts, col)


## A skull face on: round crown, cheeks into a jaw, hollow eyes, a nose
## notch and teeth.
static func _skull(ci: CanvasItem, c: Vector2, u: float, col: Color, ink: Color) -> void:
	ci.draw_circle(c + Vector2(0.0, -0.18) * u, 0.74 * u, col)
	_poly(ci, c, u, [Vector2(-0.56, 0.1), Vector2(0.56, 0.1), Vector2(0.42, 0.62), Vector2(0.34, 0.92),
		Vector2(-0.34, 0.92), Vector2(-0.42, 0.62)], col)
	for side: float in [-1.0, 1.0]:
		ci.draw_circle(c + Vector2(0.3 * side, -0.1) * u, 0.21 * u, ink)
	_poly(ci, c, u, [Vector2(0.0, 0.2), Vector2(0.12, 0.42), Vector2(-0.12, 0.42)], ink)
	for x: float in [-0.2, -0.03, 0.14]:
		_rect(ci, c, u, Rect2(x, 0.6, 0.06, 0.32), ink)
	_rect(ci, c, u, Rect2(-0.3, 0.6, 0.6, 0.05), ink)


## A stick man mid-stride, facing right: head, a forward-leaning trunk, arms
## pumping (front one up, back one down), front knee up, back leg kicked out.
static func _stick_runner(ci: CanvasItem, c: Vector2, u: float, col: Color) -> void:
	var t := 0.17
	ci.draw_circle(c + Vector2(0.3, -0.78) * u, 0.21 * u, col)
	var neck := Vector2(0.18, -0.48)
	var hip := Vector2(-0.06, 0.12)
	_limb(ci, c, u, [neck, hip], t, col)
	_limb(ci, c, u, [neck + Vector2(-0.02, 0.06), Vector2(0.44, -0.2), Vector2(0.66, -0.46)], t, col)
	_limb(ci, c, u, [neck + Vector2(-0.02, 0.06), Vector2(-0.22, -0.28), Vector2(-0.44, -0.04)], t, col)
	_limb(ci, c, u, [hip, Vector2(0.36, 0.34), Vector2(0.24, 0.8)], t, col)
	_limb(ci, c, u, [hip, Vector2(-0.24, 0.52), Vector2(-0.66, 0.66)], t, col)


## Joined strokes [param t] wide (units) through [param pts], round at every
## joint and end.
static func _limb(ci: CanvasItem, c: Vector2, u: float, pts: Array, t: float, col: Color) -> void:
	for i in pts.size():
		var p := c + (pts[i] as Vector2) * u
		ci.draw_circle(p, t * 0.5 * u, col)
		if i > 0:
			ci.draw_line(c + (pts[i - 1] as Vector2) * u, p, col, t * u)


## A warning triangle with "!" round [param c] ([param u] = half its width),
## on an ink rim that cuts it out of whatever it overlaps.
static func _warning_sign(ci: CanvasItem, c: Vector2, u: float, col: Color, ink: Color) -> void:
	var tri := [Vector2(0.0, -0.92), Vector2(1.0, 0.8), Vector2(-1.0, 0.8)]
	# The rim grows round the centroid, so it is as thick on every side.
	var mid := Vector2(0.0, 0.227)
	var rim: Array = []
	for p: Vector2 in tri:
		rim.append(mid + (p - mid) * 1.3)
	_poly(ci, c, u, rim, ink)
	_poly(ci, c, u, tri, col)
	_poly(ci, c, u, [Vector2(-0.13, -0.38), Vector2(0.13, -0.38), Vector2(0.08, 0.28), Vector2(-0.08, 0.28)], ink)
	ci.draw_circle(c + Vector2(0.0, 0.52) * u, 0.12 * u, ink)


static func has_glyph(kind: StringName) -> bool:
	return GLYPHS.has(kind)


static func _globe_picture() -> Texture2D:
	if _globe == null and ResourceLoader.exists(GLOBE_PICTURE):
		_globe = load(GLOBE_PICTURE) as Texture2D
	return _globe


static func _pistol_picture() -> Texture2D:
	if _pistol == null and ResourceLoader.exists(PISTOL_PICTURE):
		_pistol = load(PISTOL_PICTURE) as Texture2D
	return _pistol


## Padlock: body with a keyhole, the shackle arched over it. [param lift]
## raises the shackle; above ~0.2 its right leg clears the body (open).
static func _padlock(ci: CanvasItem, c: Vector2, u: float, col: Color, ink: Color, lift: float) -> void:
	var r := 0.42
	var w := 0.18
	var top := -0.36 - lift
	var body_y := -0.1
	ci.draw_arc(c + Vector2(0.0, top) * u, r * u, PI, TAU, 24, col, w * u)
	_rect(ci, c, u, Rect2(-r - w * 0.5, top, w, body_y - top + 0.04), col)
	_rect(ci, c, u, Rect2(r - w * 0.5, top, w, maxf(0.06, body_y - lift - top + 0.04)), col)
	_rect(ci, c, u, Rect2(-0.72, body_y, 1.44, 1.04), col)
	ci.draw_circle(c + Vector2(0.0, 0.32) * u, 0.15 * u, ink)
	_poly(ci, c, u, [Vector2(-0.07, 0.36), Vector2(0.07, 0.36), Vector2(0.11, 0.7), Vector2(-0.11, 0.7)], ink)


## Five-point star, [param outer] / [param inner] radii in units of [param u].
static func _star(ci: CanvasItem, c: Vector2, u: float, outer: float, inner: float, col: Color) -> void:
	var pts: Array = []
	for i in 10:
		var a := -PI * 0.5 + float(i) * PI / 5.0
		var r := outer if i % 2 == 0 else inner
		pts.append(Vector2(cos(a), sin(a)) * r)
	_poly(ci, c, u, pts, col)


static func _person(ci: CanvasItem, c: Vector2, u: float, s: float, col: Color) -> void:
	ci.draw_circle(c + Vector2(0.0, -0.5) * u * s, 0.3 * u * s, col)
	var body := PackedVector2Array()
	for p: Vector2 in [Vector2(-0.62, 0.95), Vector2(-0.56, 0.2), Vector2(-0.36, -0.06), Vector2(0.36, -0.06),
			Vector2(0.56, 0.2), Vector2(0.62, 0.95)]:
		body.append(c + p * u * s)
	ci.draw_colored_polygon(body, col)


static func _dollar(ci: CanvasItem, at: Vector2, u: float, col: Color) -> void:
	var font := UITheme.font_title()
	var fs := int(u * 1.0)
	ci.draw_string(font, at + Vector2(-u, fs * 0.36), "$", HORIZONTAL_ALIGNMENT_CENTER, u * 2.0, fs, col)


## A saloon side on, nose right (the car part glyphs).
static func _car_side(ci: CanvasItem, c: Vector2, u: float, col: Color, ink: Color) -> void:
	_poly(ci, c, u, [Vector2(-0.56, 0.0), Vector2(-0.34, -0.5), Vector2(0.34, -0.5), Vector2(0.62, 0.0)], col)
	_poly(ci, c, u, [Vector2(-0.44, -0.06), Vector2(-0.28, -0.4), Vector2(-0.04, -0.4), Vector2(-0.04, -0.06)], ink)
	_poly(ci, c, u, [Vector2(0.04, -0.06), Vector2(0.04, -0.4), Vector2(0.28, -0.4), Vector2(0.48, -0.06)], ink)
	_poly(ci, c, u, [Vector2(-1.0, -0.04), Vector2(0.86, -0.04), Vector2(1.0, 0.14), Vector2(1.0, 0.42),
		Vector2(-1.0, 0.42)], col)
	for x: float in [-0.56, 0.58]:
		ci.draw_circle(c + Vector2(x, 0.42) * u, 0.26 * u, ink)
		ci.draw_circle(c + Vector2(x, 0.42) * u, 0.2 * u, col)
		ci.draw_circle(c + Vector2(x, 0.42) * u, 0.08 * u, ink)


## A mouth shape for the creator's mouth tiles, [constant CharacterLook.MOUTHS]
## order: neutral, smile, grin, frown, smirk, ooh, flat, gritted.
static func _mouth(ci: CanvasItem, c: Vector2, u: float, shape: int, col: Color, ink: Color) -> void:
	# A mouth is wide and flat: drawn larger than the box glyphs.
	u *= 1.5
	var w := maxf(2.0, 0.14 * u)
	match shape:
		2:
			# Grin: wide open, teeth along the top.
			var pts: Array = []
			for i in 11:
				var x := 0.9 - 1.8 * float(i) / 10.0
				pts.append(Vector2(x, -0.22 + 0.62 * (1.0 - (x / 0.9) * (x / 0.9))))
			_poly(ci, c, u, pts, col)
			_rect(ci, c, u, Rect2(-0.62, -0.08, 1.24, 0.08), ink)
		5:
			ci.draw_arc(c, 0.3 * u, 0.0, TAU, 20, col, w)
		7:
			# Gritted: clenched teeth in a bar.
			_rect(ci, c, u, Rect2(-0.82, -0.24, 1.64, 0.48), col)
			_rect(ci, c, u, Rect2(-0.82, -0.03, 1.64, 0.06), ink)
			for x: float in [-0.43, -0.03, 0.37]:
				_rect(ci, c, u, Rect2(x, -0.24, 0.06, 0.48), ink)
		_:
			# A line bent by the shape: up at the corners, down, or one side up.
			var line := PackedVector2Array()
			for i in 13:
				var x := -0.88 + 1.76 * float(i) / 12.0
				var t := x / 0.88
				var y := 0.0
				match shape:
					0:
						y = 0.04 - 0.12 * t * t
					1:
						y = 0.2 - 0.4 * t * t
					3:
						y = -0.2 + 0.4 * t * t
					4:
						y = 0.08 - 0.36 * maxf(0.0, t) * maxf(0.0, t)
				line.append(c + Vector2(x, y) * u)
			ci.draw_polyline(line, col, w)


static func _rect(ci: CanvasItem, c: Vector2, u: float, r: Rect2, col: Color) -> void:
	ci.draw_rect(Rect2(c + r.position * u, r.size * u), col)


static func _poly(ci: CanvasItem, c: Vector2, u: float, pts: Array, col: Color) -> void:
	var out := PackedVector2Array()
	for p: Vector2 in pts:
		out.append(c + p * u)
	ci.draw_colored_polygon(out, col)


## A small icon texture of [param kind] (tab buttons), drawn once.
static func icon_texture(kind: StringName, px: int = 40) -> Texture2D:
	var key := "%s_%d" % [kind, px]
	if _icons.has(key):
		return _icons[key]
	return _bake(kind, px, key)


static var _icons: Dictionary = {}


## Pixel-art version for buttons: drawn into an Image by hand (no viewport).
static func _bake(kind: StringName, px: int, key: String) -> Texture2D:
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var white := Color.WHITE
	var s := float(px)
	match kind:
		&"steam":
			# A globe: ring, equator, meridians.
			for y in px:
				for x in px:
					var d := Vector2(x + 0.5 - s * 0.5, y + 0.5 - s * 0.5)
					var r := s * 0.42
					var on := absf(d.length() - r) < s * 0.05
					on = on or (absf(d.y) < s * 0.03 and d.length() < r)
					on = on or (absf(d.x) < s * 0.03 and d.length() < r)
					var ell := Vector2(d.x / (r * 0.5), d.y / r)
					on = on or (absf(ell.length() - 1.0) < 0.1 and d.length() < r)
					if on:
						img.set_pixel(x, y, white)
		&"lan":
			# Three linked boxes.
			var boxes := [Rect2i(int(s * 0.38), int(s * 0.08), int(s * 0.24), int(s * 0.2)),
				Rect2i(int(s * 0.08), int(s * 0.7), int(s * 0.24), int(s * 0.2)),
				Rect2i(int(s * 0.68), int(s * 0.7), int(s * 0.24), int(s * 0.2))]
			for b: Rect2i in boxes:
				img.fill_rect(b, white)
			img.fill_rect(Rect2i(int(s * 0.47), int(s * 0.28), int(s * 0.06), int(s * 0.24)), white)
			img.fill_rect(Rect2i(int(s * 0.18), int(s * 0.5), int(s * 0.64), int(s * 0.06)), white)
			img.fill_rect(Rect2i(int(s * 0.18), int(s * 0.5), int(s * 0.06), int(s * 0.2)), white)
			img.fill_rect(Rect2i(int(s * 0.76), int(s * 0.5), int(s * 0.06), int(s * 0.2)), white)
		_:
			img.fill_rect(Rect2i(int(s * 0.2), int(s * 0.2), int(s * 0.6), int(s * 0.6)), white)
	var tex := ImageTexture.create_from_image(img)
	_icons[key] = tex
	return tex
