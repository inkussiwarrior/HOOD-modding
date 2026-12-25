class_name BilliardBallArt
extends RefCounted

## Procedural pool ball skins: tiny equirect textures (stripe band plus a
## number disc on two sides) on the shared PSX surface shader. Built once per
## process and shared by every table.

const TEX_W := 128
const TEX_H := 64
const DISC_RADIUS := 10.0
const STRIPE_HALF := 0.19
const IVORY := Color(0.95, 0.93, 0.86)
const INK := Color(0.08, 0.08, 0.09)

const COLORS: Array[Color] = [
	Color(0.96, 0.95, 0.9),
	Color(0.97, 0.78, 0.1),
	Color(0.1, 0.22, 0.72),
	Color(0.84, 0.12, 0.1),
	Color(0.4, 0.14, 0.58),
	Color(0.97, 0.44, 0.08),
	Color(0.04, 0.46, 0.22),
	Color(0.48, 0.1, 0.07),
	Color(0.05, 0.05, 0.06),
]

## 3x5 pixel digits, rows top to bottom.
const DIGITS := [
	[7, 5, 5, 5, 7], [2, 6, 2, 2, 7], [7, 1, 7, 4, 7], [7, 1, 7, 1, 7], [5, 5, 7, 1, 1],
	[7, 4, 7, 1, 7], [7, 4, 7, 5, 7], [7, 1, 1, 1, 1], [7, 5, 7, 5, 7], [7, 5, 7, 1, 7],
]

static var _materials: Array[Material] = []
static var _mesh: SphereMesh


static func mesh() -> SphereMesh:
	if _mesh == null:
		_mesh = SphereMesh.new()
		_mesh.radius = BilliardSim.BALL_RADIUS
		_mesh.height = BilliardSim.BALL_RADIUS * 2.0
		_mesh.radial_segments = 14
		_mesh.rings = 7
	return _mesh


static func material(number: int) -> Material:
	if _materials.is_empty():
		for i in BilliardSim.BALLS:
			_materials.append(_build_material(i))
	return _materials[clampi(number, 0, BilliardSim.BALLS - 1)]


static func base_color(number: int) -> Color:
	if number <= 0:
		return COLORS[0]
	if number <= 8:
		return COLORS[number]
	return COLORS[number - 8]


static func _build_material(number: int) -> Material:
	var mat := ShaderMaterial.new()
	mat.shader = RetroStyle.get_surface_shader()
	mat.set_shader_parameter(&"albedo_color", Color.WHITE)
	mat.set_shader_parameter(&"albedo_texture", _build_texture(number))
	mat.set_shader_parameter(&"uv_tiling", Vector2.ONE)
	mat.set_shader_parameter(&"emission_strength", 0.0)
	mat.set_shader_parameter(&"emission_color", Color.BLACK)
	mat.set_shader_parameter(&"ambient_floor", 0.26)
	return mat


static func _build_texture(number: int) -> ImageTexture:
	var img := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
	var body := base_color(number)
	var stripe := number > 8
	for y in TEX_H:
		var v := (float(y) + 0.5) / float(TEX_H)
		var in_band := absf(v - 0.5) <= STRIPE_HALF
		var c := body
		if number == 0:
			c = IVORY
		elif stripe and not in_band:
			c = IVORY
		for x in TEX_W:
			img.set_pixel(x, y, c)
	if number == 0:
		_paint_cue_dots(img)
	else:
		for u: float in [0.25, 0.75]:
			_paint_disc(img, Vector2(u * TEX_W, TEX_H * 0.5), number)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _paint_disc(img: Image, center: Vector2, number: int) -> void:
	var r2 := DISC_RADIUS * DISC_RADIUS
	for y in range(int(center.y - DISC_RADIUS) - 1, int(center.y + DISC_RADIUS) + 2):
		for x in range(int(center.x - DISC_RADIUS) - 1, int(center.x + DISC_RADIUS) + 2):
			var d := Vector2(float(x) + 0.5, float(y) + 0.5) - center
			if d.length_squared() <= r2 and _in_image(img, x, y):
				img.set_pixel(x, y, IVORY)
	var text := str(number)
	var scale := 2
	var glyph_w := 3 * scale
	var spacing := scale
	var total_w := text.length() * glyph_w + (text.length() - 1) * spacing
	var left := int(round(center.x - total_w * 0.5))
	var top := int(round(center.y - 2.5 * scale))
	for n in text.length():
		var digit: Array = DIGITS[text.unicode_at(n) - 48]
		var gx := left + n * (glyph_w + spacing)
		for row in 5:
			var bits: int = digit[row]
			for col in 3:
				if (bits >> (2 - col)) & 1 == 0:
					continue
				for sy in scale:
					for sx in scale:
						var px := gx + col * scale + sx
						var py := top + row * scale + sy
						if _in_image(img, px, py):
							img.set_pixel(px, py, INK)


## Cue ball: small red dots so spin reads when it rolls.
static func _paint_cue_dots(img: Image) -> void:
	var dot := Color(0.78, 0.12, 0.12)
	for spot: Vector2 in [Vector2(0.25, 0.5), Vector2(0.75, 0.5), Vector2(0.0, 0.5), Vector2(0.5, 0.5)]:
		var c := Vector2(spot.x * TEX_W, spot.y * TEX_H)
		for y in range(int(c.y) - 3, int(c.y) + 4):
			for x in range(int(c.x) - 3, int(c.x) + 4):
				var d := Vector2(float(x) + 0.5, float(y) + 0.5) - c
				if d.length_squared() <= 9.0:
					img.set_pixel(posmod(x, TEX_W), clampi(y, 0, TEX_H - 1), dot)


static func _in_image(img: Image, x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height()
