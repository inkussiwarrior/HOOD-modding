class_name RetroStyle
extends RefCounted

## Central factory for PSX-looking materials and procedural placeholder
## textures. Everything is cached and shared, so a thousand props cost one
## material each rather than one per instance.
##
## Swap in real art later by assigning your own material/texture on the mesh;
## nothing here is required at runtime.

enum TextureKind { FLAT, NOISE, CHECKER, GRID, PLANKS, CONCRETE, METAL, FABRIC }

const SURFACE_SHADER_PATH := "res://shaders/psx_surface.gdshader"
const GHOST_SHADER_PATH := "res://shaders/psx_ghost.gdshader"
const TEXTURE_SIZE := 64

static var _shader: Shader
static var _ghost_shader: Shader
static var _materials: Dictionary = {}
static var _textures: Dictionary = {}


static func get_surface_shader() -> Shader:
	if _shader == null:
		_shader = load(SURFACE_SHADER_PATH) as Shader
	return _shader


## Shared PSX material. Identical arguments always return the same instance.
static func material(
		color: Color,
		kind: TextureKind = TextureKind.NOISE,
		tiling: Vector2 = Vector2.ONE,
		emission: float = 0.0
) -> ShaderMaterial:
	var key := "%s|%d|%s|%.2f" % [color.to_html(false), kind, str(tiling), emission]
	if _materials.has(key):
		return _materials[key]

	var mat := ShaderMaterial.new()
	mat.shader = get_surface_shader()
	mat.set_shader_parameter(&"albedo_color", color)
	mat.set_shader_parameter(&"albedo_texture", texture(kind))
	mat.set_shader_parameter(&"uv_tiling", tiling)
	mat.set_shader_parameter(&"emission_strength", emission)
	mat.set_shader_parameter(&"emission_color", color)
	mat.set_shader_parameter(&"ambient_floor", 0.18)
	_materials[key] = mat
	return mat


## Same PSX surface shader, but keep a real albedo texture (characters, imported props).
static func textured_material(
		albedo: Texture2D,
		tint: Color = Color.WHITE,
		emission: float = 0.0
) -> ShaderMaterial:
	var tex_key := albedo.resource_path if albedo != null else "none"
	var key := "tex|%s|%s|%.2f" % [tex_key, tint.to_html(false), emission]
	if _materials.has(key):
		return _materials[key]
	var mat := ShaderMaterial.new()
	mat.shader = get_surface_shader()
	mat.set_shader_parameter(&"albedo_color", tint)
	mat.set_shader_parameter(&"albedo_texture", albedo if albedo != null else texture(TextureKind.FLAT))
	mat.set_shader_parameter(&"uv_tiling", Vector2.ONE)
	mat.set_shader_parameter(&"emission_strength", emission)
	mat.set_shader_parameter(&"emission_color", tint)
	mat.set_shader_parameter(&"ambient_floor", 0.18)
	_materials[key] = mat
	return mat


## Translucent material used for build previews.
static func ghost_material(color: Color) -> ShaderMaterial:
	var key := "ghost|" + color.to_html(true)
	if _materials.has(key):
		return _materials[key]
	if _ghost_shader == null:
		_ghost_shader = load(GHOST_SHADER_PATH) as Shader
	var mat := ShaderMaterial.new()
	mat.shader = _ghost_shader
	mat.set_shader_parameter(&"tint", color)
	mat.render_priority = 1
	_materials[key] = mat
	return mat


## Greyscale procedural texture. Colour comes from the material's albedo tint,
## which keeps the texture cache tiny.
static func texture(kind: TextureKind) -> ImageTexture:
	if _textures.has(kind):
		return _textures[kind]

	var img := Image.create(TEXTURE_SIZE, TEXTURE_SIZE, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337 + int(kind)

	for y in TEXTURE_SIZE:
		for x in TEXTURE_SIZE:
			var v := 1.0
			match kind:
				TextureKind.FLAT:
					v = 1.0
				TextureKind.NOISE:
					v = 0.82 + rng.randf() * 0.18
				TextureKind.CHECKER:
					var c := ((x / 8) + (y / 8)) % 2
					v = 1.0 if c == 0 else 0.72
				TextureKind.GRID:
					var edge: bool = (x % 16 == 0) or (y % 16 == 0)
					v = 0.6 if edge else 0.95 + rng.randf() * 0.05
				TextureKind.PLANKS:
					var row := y / 16
					var shift := (row * 23) % TEXTURE_SIZE
					var gap: bool = (y % 16 == 0) or ((x + shift) % 32 == 0)
					v = 0.55 if gap else 0.8 + rng.randf() * 0.2
				TextureKind.CONCRETE:
					var n := rng.randf()
					v = 0.7 + n * 0.3
					if n > 0.985:
						v = 0.45
				TextureKind.METAL:
					var band := sin(float(x) * 0.6) * 0.06
					v = 0.85 + band + rng.randf() * 0.1
					if (x % 32 == 4) and (y % 32 == 4):
						v = 0.5
				TextureKind.FABRIC:
					var weave: float = 0.08 if ((x + y) % 4 < 2) else 0.0
					v = 0.82 + weave + rng.randf() * 0.08
			v = clampf(v, 0.0, 1.0)
			img.set_pixel(x, y, Color(v, v, v, 1.0))

	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_textures[kind] = tex
	return tex


## Applies the PSX material to every MeshInstance3D under [param root].
static func apply_to_tree(root: Node, mat: Material) -> void:
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		if String(node.name) == "FocusOutline":
			continue
		var mi := node as MeshInstance3D
		mi.material_override = mat


static func clear_cache() -> void:
	_materials.clear()
	_textures.clear()
