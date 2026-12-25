class_name CompassStrip
extends Control

## Top-of-HUD heading ribbon. North is world -Z. Marks come from [CompassCatalog]:
## quest pins as diamonds (always), the player's map marker as its outlined
## diamond ([method MapWindow.paint_marker]), and nearby places as their map
## icons ([method CompassCatalog.paint_poi]) only once you are close.

const HALF_FOV := deg_to_rad(95.0)
const TICK := deg_to_rad(15.0)
const COLLECT_SECONDS := 0.1
## The strip redraws only once the view turns or moves past these (radians,
## metres) or the marks change; a still view keeps the last picture.
const TURN_EPSILON := 0.0005
const MOVE_EPSILON := 0.005
## Place icon radius, px.
const ICON_R := 8.0
const CARDINALS := [
	[0.0, "N"],
	[PI * 0.5, "E"],
	[PI, "S"],
	[-PI * 0.5, "W"],
]

var _facing := 0.0
var _from := Vector3.ZERO
var _marks: Array[Dictionary] = []
## Marker scan (every POI group in the tree) runs a few times a second; the
## heading itself still turns every frame.
var _collect_wait := 0.0
## Heading and view point of the picture on screen.
var _drawn_facing := 0.0
var _drawn_from := Vector3.INF
## Bakes contact head pictures the first time a contact comes near.
var _portraits: ContactPortrait
var _baking: Dictionary = {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_portraits = ContactPortrait.new()
	_portraits.name = "Portraits"
	add_child(_portraits)


func _process(delta: float) -> void:
	var player := UIManager.local_player as Player
	var changed := false
	if player == null or not is_instance_valid(player):
		changed = not _marks.is_empty()
		_facing = 0.0
		_from = Vector3.ZERO
		_marks.clear()
	else:
		var basis := player.global_transform.basis
		if player.camera != null:
			basis = player.camera.global_transform.basis
		_facing = CompassCatalog.facing_yaw(basis)
		_from = player.view_position()
		_collect_wait -= delta
		if _collect_wait <= 0.0:
			_collect_wait = COLLECT_SECONDS
			var marks := CompassCatalog.collect(get_tree(), _from)
			changed = marks != _marks
			_marks = marks
			for mark: Dictionary in _marks:
				if StringName(mark.get("kind", &"")) == &"contact" and mark.get("icon", null) == null:
					_bake_face(StringName(mark.get("id", &"")))
	if changed or absf(angle_difference(_drawn_facing, _facing)) > TURN_EPSILON \
			or _drawn_from.distance_squared_to(_from) > MOVE_EPSILON * MOVE_EPSILON:
		_drawn_facing = _facing
		_drawn_from = _from
		queue_redraw()


func _draw() -> void:
	var box := size
	if box.x < 8.0 or box.y < 8.0:
		return
	var mid := Vector2(box.x * 0.5, box.y * 0.62)
	var font := UITheme.font_title()
	if font == null:
		font = ThemeDB.fallback_font
	var deg := -PI
	while deg <= PI + 0.001:
		var rel := angle_difference(_facing, deg)
		if absf(rel) <= HALF_FOV:
			var x := _heading_x(rel, box.x)
			var fade := _edge_fade(x, box.x)
			var major := absf(fposmod(deg + PI, TAU) - PI) < 0.02 \
					or absf(absf(deg) - PI * 0.5) < 0.02
			var top := 4.0 if major else 8.0
			var col := Color(0.92, 0.93, 0.95, (0.7 if major else 0.28) * fade)
			draw_line(Vector2(x, top), Vector2(x, box.y - 5.0), col, 1.0)
		deg += TICK
	for row: Array in CARDINALS:
		var heading := float(row[0])
		var letter := String(row[1])
		var rel := angle_difference(_facing, heading)
		if absf(rel) > HALF_FOV:
			continue
		var x := _heading_x(rel, box.x)
		var fade := _edge_fade(x, box.x)
		var col := Color(0.88, 0.64, 0.24, fade) if letter == "N" \
				else Color(0.85, 0.87, 0.9, 0.82 * fade)
		var fs := 12 if letter == "N" else 10
		var shown := _cardinal(letter)
		var sz := font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2(x - sz.x * 0.5, 13.0), shown,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	for mark: Dictionary in _marks:
		var world: Vector3 = mark.get("world", Vector3.ZERO)
		var rel := angle_difference(_facing, CompassCatalog.bearing_to(_from, world))
		if absf(rel) > HALF_FOV:
			continue
		var x := _heading_x(rel, box.x)
		var fade := _edge_fade(x, box.x) * float(mark.get("alpha", 1.0))
		if fade <= 0.02:
			continue
		var color: Color = mark.get("color", Color.WHITE)
		color.a = fade
		var at := Vector2(x, mid.y)
		var shape: StringName = mark.get("shape", CompassCatalog.SHAPE_DIAMOND)
		if bool(mark.get("outline", false)):
			MapWindow.paint_marker(self, at, 6.0, color, fade)
		elif shape == CompassCatalog.SHAPE_ICON:
			CompassCatalog.paint_poi(self, mark, at, ICON_R, fade)
		elif shape == CompassCatalog.SHAPE_SQUARE:
			_draw_square(at, 11.0, color)
		else:
			_draw_diamond(at, 13.0, color)
	var caret := PackedVector2Array([
		Vector2(mid.x, box.y - 1.0),
		Vector2(mid.x - 4.0, box.y - 7.0),
		Vector2(mid.x + 4.0, box.y - 7.0),
	])
	draw_colored_polygon(caret, Color(0.88, 0.64, 0.24, 0.95))


func _heading_x(relative: float, width: float) -> float:
	return width * 0.5 + (relative / HALF_FOV) * (width * 0.5 - 10.0)


func _edge_fade(x: float, width: float) -> float:
	var pad := 18.0
	if x < pad:
		return clampf(x / pad, 0.0, 1.0)
	if x > width - pad:
		return clampf((width - x) / pad, 0.0, 1.0)
	return 1.0


func _draw_diamond(at: Vector2, size: float, color: Color) -> void:
	var h := size * 0.5
	var outline := Color(0.04, 0.04, 0.05, color.a)
	draw_colored_polygon(PackedVector2Array([
		at + Vector2(0.0, -h - 1.2),
		at + Vector2(h + 1.2, 0.0),
		at + Vector2(0.0, h + 1.2),
		at + Vector2(-h - 1.2, 0.0),
	]), outline)
	draw_colored_polygon(PackedVector2Array([
		at + Vector2(0.0, -h),
		at + Vector2(h, 0.0),
		at + Vector2(0.0, h),
		at + Vector2(-h, 0.0),
	]), color)


func _draw_square(at: Vector2, size: float, color: Color) -> void:
	var h := size * 0.5
	draw_rect(Rect2(at.x - h - 1.0, at.y - h - 1.0, size + 2.0, size + 2.0),
		Color(0.04, 0.04, 0.05, color.a))
	draw_rect(Rect2(at.x - h, at.y - h, size, size), color)


## Bakes [param contact]'s head picture once; later scans pick it up.
func _bake_face(contact: StringName) -> void:
	var path := ContactCatalog.model_path(contact)
	if path.is_empty() or _baking.has(path) or _portraits == null:
		return
	_baking[path] = true
	await _portraits.bake(path)


## A cardinal letter in the current language (msgctxt "compass", so a keycap
## or a lone "N" elsewhere never picks it up).
static func _cardinal(letter: String) -> String:
	match letter:
		"N":
			return Loc.text("N", &"compass")
		"E":
			return Loc.text("E", &"compass")
		"S":
			return Loc.text("S", &"compass")
		"W":
			return Loc.text("W", &"compass")
	return letter
