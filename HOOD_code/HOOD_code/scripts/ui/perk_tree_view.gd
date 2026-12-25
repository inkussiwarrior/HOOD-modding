class_name PerkTreeView
extends Control

## Skill-tree canvas for the heist planner's PERKS tab. Five columns of perks
## run top to bottom. Drag the background to pan, wheel to zoom, click a card
## to ask the planner to buy it. Everything is drawn here; state is read live
## from [Heists] and [GameState] so the window only has to call [method refresh].

signal perk_pressed(id: StringName)

const Perks := preload("res://scripts/heists/perk_catalog.gd")

const COL_W := 200.0
## 176: a French effect line ("Chrono de braquage plus long") reads at 10 px.
const NODE_W := 176.0
const NODE_H := 92.0
const ROW_H := 120.0
const HEADER_H := 46.0
const PAD := 36.0
const ICON := 36.0
const SLACK := 140.0
const ZOOM_MIN := 0.55
const ZOOM_MAX := 1.5
const ZOOM_STEP := 1.1
const DRAG_START := 5.0
const GRID := 28.0
## Smallest font size a card line steps down to (see [method fit_size]).
const FIT_MIN := UITheme.READABLE_PX

var _offset := Vector2.ZERO ## screen position of the content origin
var _zoom := 1.0
var _fitted := false
var _hover: StringName = &""
var _pressing := false
var _dragged := false
var _press_at := Vector2.ZERO


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_MOVE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	resized.connect(_on_resized)


func refresh() -> void:
	queue_redraw()


## Fit the whole tree in view when it can, else start at the top left.
func fit_view() -> void:
	if size.x < 8.0 or size.y < 8.0:
		_fitted = false
		return
	var content := _content_size()
	_zoom = clampf(minf(size.x / content.x, size.y / content.y), ZOOM_MIN, 1.0)
	_offset = Vector2.ZERO
	_clamp_offset()
	_fitted = true
	queue_redraw()


func _on_resized() -> void:
	if not _fitted:
		fit_view()
	else:
		_clamp_offset()
		queue_redraw()


# --------------------------------------------------------------------------
# Layout
# --------------------------------------------------------------------------

func _content_size() -> Vector2:
	var rows := 1
	for col: Dictionary in _columns():
		rows = maxi(rows, (col.get("perks", []) as Array).size())
	var w := PAD * 2.0 + COL_W * float(_columns().size()) - (COL_W - NODE_W)
	var h := PAD * 2.0 + HEADER_H + ROW_H * float(rows) - (ROW_H - NODE_H)
	return Vector2(w, h)


func _node_rect(col: int, row: int) -> Rect2:
	return Rect2(Vector2(PAD + COL_W * float(col), PAD + HEADER_H + ROW_H * float(row)),
		Vector2(NODE_W, NODE_H))


func _clamp_offset() -> void:
	var content := _content_size() * _zoom
	for axis in 2:
		var lo := size[axis] - content[axis] - SLACK
		var hi := SLACK
		if lo > hi:
			_offset[axis] = (size[axis] - content[axis]) * 0.5
		else:
			_offset[axis] = clampf(_offset[axis], lo, hi)


func _to_content(screen: Vector2) -> Vector2:
	return (screen - _offset) / _zoom


func _perk_at(screen: Vector2) -> StringName:
	var p := _to_content(screen)
	var columns := _columns()
	for c in columns.size():
		var perks: Array = columns[c].get("perks", [])
		for r in perks.size():
			if _node_rect(c, r).has_point(p):
				return StringName((perks[r] as Dictionary).get("id", &""))
	return &""


## Every perk card's rect on this control, column by column, for the
## controller's focus ([PadNav]).
func pad_targets() -> Array[Rect2]:
	var out: Array[Rect2] = []
	var columns := _columns()
	for c in columns.size():
		for r in (columns[c].get("perks", []) as Array).size():
			var rect := _node_rect(c, r)
			out.append(Rect2(_offset + rect.position * _zoom, rect.size * _zoom))
	return out


## Pans until card [param index] of [method pad_targets] shows whole.
func pad_reveal(index: int) -> void:
	var rects := pad_targets()
	if index < 0 or index >= rects.size():
		return
	var r := rects[index].grow(16.0)
	var shift := Vector2.ZERO
	for axis in 2:
		if r.position[axis] < 0.0:
			shift[axis] = -r.position[axis]
		elif r.end[axis] > size[axis]:
			shift[axis] = size[axis] - r.end[axis]
	if shift != Vector2.ZERO:
		_offset += shift
		_clamp_offset()
		queue_redraw()


# --------------------------------------------------------------------------
# Input
# --------------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null:
		match mb.button_index:
			MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_pressing = true
					_dragged = false
					_press_at = mb.position
				else:
					if _pressing and not _dragged:
						var hit := _perk_at(mb.position)
						if hit != &"":
							perk_pressed.emit(hit)
					_pressing = false
					_dragged = false
					_hover = _perk_at(mb.position)
					_update_cursor()
					queue_redraw()
				accept_event()
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					_zoom_at(mb.position, ZOOM_STEP)
				accept_event()
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					_zoom_at(mb.position, 1.0 / ZOOM_STEP)
				accept_event()
		return
	var motion := event as InputEventMouseMotion
	if motion == null:
		return
	if _pressing:
		if not _dragged and motion.position.distance_to(_press_at) > DRAG_START:
			_dragged = true
			mouse_default_cursor_shape = Control.CURSOR_DRAG
		if _dragged:
			_offset += motion.relative
			_clamp_offset()
			queue_redraw()
		return
	var hit := _perk_at(motion.position)
	if hit != _hover:
		_hover = hit
		if hit != &"" and Sfx != null:
			Sfx.play_ui(&"ui_menu_hover", -20.0)
		_update_cursor()
		queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT and not _pressing:
		_hover = &""
		_update_cursor()
		queue_redraw()


func _update_cursor() -> void:
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if _hover != &"" else Control.CURSOR_MOVE


func _zoom_at(screen: Vector2, factor: float) -> void:
	var anchor := _to_content(screen)
	_zoom = clampf(_zoom * factor, ZOOM_MIN, ZOOM_MAX)
	_offset = screen - anchor * _zoom
	_clamp_offset()
	queue_redraw()


func _get_tooltip(at_position: Vector2) -> String:
	var id := _perk_at(at_position)
	if id == &"":
		return ""
	return _tooltip_for(id)


func _tooltip_for(id: StringName) -> String:
	var row := Perks.perk(id)
	# Each line translates on its own: the joined text matches no msgid.
	var out := "%s\n%s" % [Loc.text(String(row.get("name", ""))), Loc.text(String(row.get("blurb", "")))]
	if Heists != null and not Heists.perk_unlocked(id):
		var why := Heists.perk_blocker(id)
		if not why.is_empty():
			out += "\n\n" + Loc.text(why)
	return out


# --------------------------------------------------------------------------
# Drawing
# --------------------------------------------------------------------------

func _draw() -> void:
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	draw_rect(Rect2(Vector2.ZERO, size), UITheme.BG)
	_draw_grid()
	draw_set_transform(_offset, 0.0, Vector2(_zoom, _zoom))
	var columns := _columns()
	for c in columns.size():
		_draw_column(c, columns[c])
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_grid() -> void:
	var step := GRID * _zoom
	if step < 10.0:
		return
	var dot := Color(UITheme.BORDER.r, UITheme.BORDER.g, UITheme.BORDER.b, 0.55)
	var start := Vector2(fposmod(_offset.x, step), fposmod(_offset.y, step))
	var x := start.x
	while x < size.x:
		var y := start.y
		while y < size.y:
			draw_rect(Rect2(x - 1.0, y - 1.0, 2.0, 2.0), dot)
			y += step
		x += step


func _draw_column(c: int, col: Dictionary) -> void:
	var perks: Array = col.get("perks", [])
	var kind := StringName(col.get("kind", &""))
	var font := UITheme.font_title()
	var head_x := PAD + COL_W * float(c)
	var head := Loc.text(String(col.get("name", "")))
	var head_size := fit_size(font, head, UITheme.FONT_MD, COL_W - 8.0)
	var head_w := font.get_string_size(head, HORIZONTAL_ALIGNMENT_LEFT, -1, head_size).x
	draw_string(font, Vector2(head_x + (NODE_W - head_w) * 0.5, PAD + 16.0), head,
		HORIZONTAL_ALIGNMENT_LEFT, -1, head_size, UITheme.TEXT)
	draw_rect(Rect2(head_x, PAD + 26.0, NODE_W, 2.0), UITheme.BORDER)

	# Connectors first so the cards sit on top of them.
	for r in perks.size() - 1:
		var above := _node_rect(c, r)
		var below := _node_rect(c, r + 1)
		var owned := _owned(StringName((perks[r] as Dictionary).get("id", &"")))
		var x := above.position.x + above.size.x * 0.5
		var from_y := above.end.y
		var to_y := below.position.y
		draw_rect(Rect2(x - 2.0, from_y, 4.0, to_y - from_y), Color(0, 0, 0, 0.9))
		draw_rect(Rect2(x - 1.0, from_y, 2.0, to_y - from_y),
			UITheme.ACCENT if owned else UITheme.BORDER_LIT)
		if owned:
			var tip := Vector2(x, to_y - 1.0)
			draw_colored_polygon(PackedVector2Array([
				tip, tip + Vector2(-5, -7), tip + Vector2(5, -7)]), UITheme.ACCENT)

	for r in perks.size():
		_draw_node(c, r, perks[r] as Dictionary, kind)


## 0 owned, 1 buyable, 2 waiting on the perk above, 3 not in the game yet.
func _state_of(id: StringName) -> int:
	if _owned(id):
		return 0
	if _is_soon(id):
		return 3
	var prev := _previous(id)
	if prev != &"" and not _owned(prev):
		return 2
	return 1


func _owned(id: StringName) -> bool:
	return Heists != null and Heists.perk_unlocked(id)


func _draw_node(c: int, r: int, row: Dictionary, kind: StringName) -> void:
	var id := StringName(row.get("id", &""))
	var rect := _node_rect(c, r)
	var state := _state_of(id)
	var hot := id == _hover and state != 3
	var price := _price(id)
	var affordable := GameState != null and GameState.bank_balance() >= price
	var dim := state >= 2

	var fill := UITheme.PANEL
	var border := UITheme.BORDER_LIT
	var border_w := 1
	match state:
		0:
			fill = UITheme.PANEL_LIGHT
			border = UITheme.ACCENT
			border_w = 2
		1:
			fill = UITheme.PANEL_HOVER if hot else UITheme.PANEL
			border = UITheme.ACCENT if hot else UITheme.BORDER_LIT
		_:
			fill = UITheme.DISABLED_FILL
			border = UITheme.DISABLED_BORDER
	var box := UITheme.flat(fill, border, border_w, 0, UITheme.RADIUS_WINDOW, false)
	draw_style_box(box, rect)

	# Icon well.
	var well := Rect2(rect.position + Vector2(10, 10), Vector2(ICON, ICON))
	draw_style_box(UITheme.flat(UITheme.SLOT_EMPTY, UITheme.BORDER, 1, 0, UITheme.RADIUS, false), well)
	_draw_icon(well.grow(-4.0), row, kind, state)

	var font := UITheme.font_title()
	var text_x := rect.position.x + 10.0 + ICON + 10.0
	var tag_y := rect.position.y + 24.0
	var money_y := rect.position.y + 42.0
	# Room right of the icon well (an owned card's check mark takes its top right).
	var tag_room := rect.end.x - text_x - 6.0

	match state:
		0:
			var tag := Loc.text("DEFAULT" if _is_default(id) else "UNLOCKED")
			var tag_color := UITheme.TEXT_DIM if _is_default(id) else UITheme.GOOD
			# Too long beside the check mark: it takes the empty price line.
			var room := owned_tag_room(font, tag, tag_room)
			draw_string(font, Vector2(text_x, tag_y if room < tag_room else money_y), tag,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fit_size(font, tag, 11, room), tag_color)
		1:
			var tag := Loc.text("AVAILABLE")
			draw_string(font, Vector2(text_x, tag_y), tag, HORIZONTAL_ALIGNMENT_LEFT, -1,
				fit_size(font, tag, 11, tag_room), UITheme.TEXT_DIM)
			draw_string(font, Vector2(text_x, money_y), _money(price), HORIZONTAL_ALIGNMENT_LEFT, -1,
				UITheme.FONT_SM, UITheme.MONEY if affordable else UITheme.ERROR)
		2:
			var tag := "[%s]" % Loc.text("LOCKED")
			draw_string(font, Vector2(text_x, tag_y), tag, HORIZONTAL_ALIGNMENT_LEFT, -1,
				fit_size(font, tag, 11, tag_room), UITheme.ERROR)
			draw_string(font, Vector2(text_x, money_y), _money(price), HORIZONTAL_ALIGNMENT_LEFT, -1,
				UITheme.FONT_SM, UITheme.TEXT_MUTED)
		_:
			draw_string(font, Vector2(text_x, tag_y), Loc.text("COMING"), HORIZONTAL_ALIGNMENT_LEFT, -1, 11,
				UITheme.TEXT_MUTED)
			draw_string(font, Vector2(text_x, money_y), Loc.text("SOON"), HORIZONTAL_ALIGNMENT_LEFT, -1, 11,
				UITheme.TEXT_MUTED)

	# Name + one-line effect along the bottom.
	var name_color := UITheme.TEXT_MUTED if dim else UITheme.TEXT
	# Longer languages step the font down until the line fits the card.
	var title := _node_name(row)
	draw_string(font, rect.position + Vector2(10, 66), title, HORIZONTAL_ALIGNMENT_LEFT, NODE_W - 20.0,
		fit_size(font, title, UITheme.FONT_SM + 1, NODE_W - 20.0), name_color)
	var effect := Loc.text(_effect_line(row, kind))
	draw_string(font, rect.position + Vector2(10, 82), effect, HORIZONTAL_ALIGNMENT_LEFT, NODE_W - 20.0,
		fit_size(font, effect, 11, NODE_W - 20.0), UITheme.TEXT_MUTED if dim else UITheme.TEXT_DIM)

	if state == 0:
		_draw_check(rect.end + Vector2(-16, -NODE_H + 14))


## A card's name as shown (in the screen's language).
func _node_name(row: Dictionary) -> String:
	return Loc.text(String(row.get("name", "")))


func _effect_line(row: Dictionary, kind: StringName) -> String:
	if bool(row.get("soon", false)):
		return "Not in game yet"
	match kind:
		Perks.KIND_TIME:
			return "Longer heist timer"
		Perks.KIND_PROFIT:
			return "More money per job"
	return "Unlocks ordering" if not bool(row.get("default", false)) else "Always available"


## [constant UITheme.FIT_HOOK]: every column head, card tag, name and effect
## line that is still wider than its room at [constant FIT_MIN], or only fits
## below [constant UITheme.READABLE_PX].
func text_fit_issues() -> PackedStringArray:
	var out := PackedStringArray()
	var font := UITheme.font_title()
	var tag_room := NODE_W - (10.0 + ICON + 10.0) - 6.0
	var checks: Array = [[Loc.text("AVAILABLE"), 11, tag_room], ["[%s]" % Loc.text("LOCKED"), 11, tag_room]]
	for tag: String in [Loc.text("UNLOCKED"), Loc.text("DEFAULT")]:
		checks.append([tag, 11, owned_tag_room(font, tag, tag_room)])
	for col: Dictionary in _columns():
		var kind := StringName(col.get("kind", &""))
		checks.append([Loc.text(String(col.get("name", ""))), UITheme.FONT_MD, COL_W - 8.0])
		for row: Dictionary in col.get("perks", []):
			checks.append([_node_name(row), UITheme.FONT_SM + 1, NODE_W - 20.0])
			checks.append([Loc.text(_effect_line(row, kind)), 11, NODE_W - 20.0])
	var seen := {}
	for check: Array in checks:
		var text := String(check[0])
		if seen.has(text):
			continue
		seen[text] = true
		var room := float(check[2])
		var at := fit_size(font, text, int(check[1]), room)
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, at).x
		if w > room + 0.5 or at < UITheme.READABLE_PX:
			out.append("card line \"%s\" is %d px at %d in %d" % [text, ceili(w), at, roundi(room)])  # NO_TRANSLATE
	return out


## Room for an owned card's tag: beside the check mark at the top right when
## it reads there at [constant UITheme.READABLE_PX], else the whole
## [param tag_room] on the price line below (an owned card shows no price).
static func owned_tag_room(font: Font, tag: String, tag_room: float) -> float:
	var beside := tag_room - 16.0
	if font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.READABLE_PX).x <= beside:
		return beside
	return tag_room


## The largest size from [param size] down to [constant FIT_MIN] at which
## [param text] is no wider than [param room].
static func fit_size(font: Font, text: String, size: int, room: float) -> int:
	var at := size
	while at > FIT_MIN and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, at).x > room:
		at -= 1
	return at


func _draw_check(at: Vector2) -> void:
	var pts := PackedVector2Array([at + Vector2(-4, 0), at + Vector2(-1, 3), at + Vector2(5, -4)])
	draw_polyline(pts, UITheme.ACCENT, 2.0, true)


func _money(value: int) -> String:
	return GameState.format_money(value) if GameState != null else "$%d" % value


func _draw_icon(area: Rect2, row: Dictionary, kind: StringName, state: int) -> void:
	var tint := Color.WHITE
	if state == 2:
		tint = Color(0.5, 0.52, 0.55, 1.0)
	elif state == 3:
		tint = Color(0.4, 0.42, 0.45, 1.0)
	var item_id := StringName(row.get("item", &""))
	var item: ItemData = null
	if item_id != &"" and ItemDB != null:
		item = ItemDB.get_item(item_id)
	var font := UITheme.font_title()
	var center := area.get_center()
	if item != null:
		var tex := Placeholder.icon_for(item)
		if tex != null:
			draw_texture_rect(tex, area, false, tint)
			return
	var ink := UITheme.ACCENT if state <= 1 else UITheme.TEXT_MUTED
	match kind:
		Perks.KIND_TIME:
			draw_arc(center, area.size.x * 0.4, 0.0, TAU, 28, ink, 2.0, true)
			draw_line(center, center + Vector2(0, -area.size.x * 0.28), ink, 2.0, true)
			draw_line(center, center + Vector2(area.size.x * 0.2, area.size.x * 0.08), ink, 2.0, true)
		Perks.KIND_PROFIT:
			var glyph := "$"
			var gs := int(area.size.y * 0.95)
			var w := font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, gs).x
			draw_string(font, Vector2(center.x - w * 0.5, center.y + gs * 0.33), glyph,
				HORIZONTAL_ALIGNMENT_LEFT, -1, gs, ink)
		_:
			# Placeholder for gear the game does not have yet.
			var dash := Color(ink.r, ink.g, ink.b, 0.8)
			var r := area.grow(-1.0)
			var seg := 5.0
			var x := r.position.x
			while x < r.end.x:
				var x2 := minf(x + seg, r.end.x)
				draw_line(Vector2(x, r.position.y), Vector2(x2, r.position.y), dash, 1.0)
				draw_line(Vector2(x, r.end.y), Vector2(x2, r.end.y), dash, 1.0)
				x += seg * 2.0
			var y := r.position.y
			while y < r.end.y:
				var y2 := minf(y + seg, r.end.y)
				draw_line(Vector2(r.position.x, y), Vector2(r.position.x, y2), dash, 1.0)
				draw_line(Vector2(r.end.x, y), Vector2(r.end.x, y2), dash, 1.0)
				y += seg * 2.0
			var q := "?"
			var qs := int(area.size.y * 0.8)
			var qw := font.get_string_size(q, HORIZONTAL_ALIGNMENT_LEFT, -1, qs).x
			draw_string(font, Vector2(center.x - qw * 0.5, center.y + qs * 0.33), q,
				HORIZONTAL_ALIGNMENT_LEFT, -1, qs, ink)


# --------------------------------------------------------------------------
# Data (override for another tree, e.g. [ShopPerkTreeView])
# --------------------------------------------------------------------------

## Columns of {name, kind, perks: [{id, name, ...}]}, left to right.
func _columns() -> Array[Dictionary]:
	return Perks.columns()


func _price(id: StringName) -> int:
	return Perks.price(id)


func _previous(id: StringName) -> StringName:
	return Perks.previous_perk(id)


func _is_soon(id: StringName) -> bool:
	return Perks.is_soon(id)


func _is_default(id: StringName) -> bool:
	return Perks.is_default(id)
