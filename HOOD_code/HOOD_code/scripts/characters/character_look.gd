class_name CharacterLook
extends RefCounted

## Appearance of the customizable tenant body, plus the materials that draw it.
##
## The GLB splits its mesh into one surface per part (SHIRT, JEANS, BOOTS,
## SKIN, HEAD, optional HAIR). Every part shares `character_look.gdshader`:
## cloth is recoloured from the texture's brightness, skin only darkens or
## lightens, and the head also tints the hair and paints the eyes and mouth.
##
## The look travels as a small Dictionary (JSON string on the wire).
## Its "body" key picks the body type ([constant BODIES]); every other key
## works the same on every body.

const MODEL_PATH := "res://assets/Characters/Customizable/Base_Custom_Character.glb"
## Built from AsianGirl.glb by tools/female_body_split.gd: the same five part
## surfaces, the same 14 bones (shorter arms, see CharacterVisual._fit_track_to_rest).
const FEMALE_MODEL_PATH := "res://assets/Characters/Customizable/Base_Custom_Character_Female.glb"
const SHADER_PATH := "res://shaders/character_look.gdshader"

const BODY_MALE := "male"
const BODY_FEMALE := "female"
## Body type -> GLB. Saves without a "body" key are male.
const BODIES := {
	BODY_MALE: MODEL_PATH,
	BODY_FEMALE: FEMALE_MODEL_PATH,
}

## Painted over the photo eyes / mouth baked into the head texture. Set to 0.0
## once the texture has a blank face (brows and nose can stay).
const PHOTO_FACE_CLEANUP := 1.0
## Where the photo features sit, head-bone space (metres). Measured on
## Base_Custom_Character.glb.
const PHOTO_EYE := Vector2(0.032, 0.160)
const PHOTO_MOUTH := Vector2(0.0, 0.092)

const EYE_Y := 0.160
const MOUTH_Y := 0.092
## Head-space y where the brows sit: below it, in front, dark texels are
## photo eyes / stubble, not hair.
const BROW_Y := 0.169
## Per-body shader numbers (the face ones override the constants above).
## The female atlas already has a blank face (the tool paints the photo eyes
## and lips over) and her side hair hangs in front of the cheeks, so the hair
## mask runs over the whole head. [code]tuck_depth[/code]: the longest tuck
## move, metres (vertex colour, see [method write_tuck]); 0 = no tuck data.
const BODY_PARAMS := {
	FEMALE_MODEL_PATH: {
		&"face_cleanup": 0.0,
		&"mouth_y": 0.088,
		&"brow_y": -1.0,
		&"tuck_depth": 0.1,
	},
}
## Worn clothes are modelled on the male body. On another body each bone's
## share of a piece is moved in that bone's space: [scale, offset] (x across,
## y along the bone, z front / back; metres). The female: sleeves end at her
## shorter arms, gloves fit her smaller hands, tops make a little room for her
## chest, hats / glasses / masks sit on her deeper head (her face is ~4 cm
## further forward). tools/female_body_split.gd bakes the tuck against the
## same fit. Pieces the body has its own cut of ([constant BODY_WORN_DIRS],
## her shoes and gloves) skip it.
const WORN_FIT := {
	FEMALE_MODEL_PATH: {
		&"head": [Vector3(1.1, 1.05, 1.15), Vector3(0.0, 0.0, 0.03)],
		&"body": [Vector3(1.0, 1.0, 1.08), Vector3(0.0, 0.0, 0.012)],
		&"upperarm.l": [Vector3(1.0, 0.894, 1.0), Vector3.ZERO],
		&"upperarm.r": [Vector3(1.0, 0.894, 1.0), Vector3.ZERO],
		&"lowerarm.l": [Vector3(0.95, 0.86, 0.95), Vector3.ZERO],
		&"lowerarm.r": [Vector3(0.95, 0.86, 0.95), Vector3.ZERO],
		&"hand.l": [Vector3(0.9, 0.9, 0.9), Vector3.ZERO],
		&"hand.r": [Vector3(0.9, 0.9, 0.9), Vector3.ZERO],
	},
}
## Bodies with their own cut of some worn pieces: model -> folder that mirrors
## `res://assets/Clothing/` (same sub-folder and file name as the male piece).
## A piece found there is skinned to that body's own rests (Blender, female_fit
## workbench), so it mounts as is: no [constant WORN_FIT] refit. Pieces without
## a copy there keep the male GLB and the refit. AsianGirl.glb has the same
## skeleton rests as the female body (it is her source), so her copies fit too.
const BODY_WORN_DIRS := {
	FEMALE_MODEL_PATH: "res://assets/Clothing/Female/",
	"res://assets/Characters/AsianGirl.glb": "res://assets/Clothing/Female/",
}
const CLOTHING_DIR := "res://assets/Clothing/"
## Worn slots that hide each tucking part: shirt, jeans, boots
## ([enum ItemData.ArmorSlot] values as the worn piece "slot" names).
const TUCK_SLOTS: Array = [[&"2", &"5"], [&"3", &"6"], [&"4"]]
const EYE_SPACING_MIN := 0.024
const EYE_SPACING_MAX := 0.040
const EYE_SCALE_MIN := 0.8
const EYE_SCALE_MAX := 1.3
## Head-bone space point between the eyes, just in front of the skin.
const EYE_ORIGIN := Vector3(0.0, 0.160, 0.06)

const MOUTHS: PackedStringArray = [
	"Neutral", "Smile", "Grin", "Frown", "Smirk", "Ooh", "Flat", "Gritted",
]

const PART_SHIRT := &"shirt"
const PART_JEANS := &"jeans"
const PART_BOOTS := &"boots"
const PART_HAIR := &"hair"
const PART_SKIN := &"skin"
const PART_HEAD := &"head"


const DEFAULTS := {
	"skin": 0.0,
	"hair": "2e2119",
	"shirt": "757171",
	"jeans": "344e68",
	"boots": "3e3f42",
	"eyes": "5a3a22",
	"eye_spacing": 0.5,
	"eye_size": 0.4,
	## 0 tilts the eyes down toward the nose, 1 up toward the forehead.
	"eye_pitch": 0.5,
	## 1 is the default opening. 0 pulls the lids tight from top and bottom.
	"eye_open": 1.0,
	## 0 leaves the upper lid up. 1 rests it low over the iris.
	"eye_lid": 0.0,
	"mouth": 0,
	"body": BODY_MALE,
}

const SKIN_PRESETS: Array[float] = [-0.85, -0.6, -0.35, -0.12, 0.0, 0.3, 0.6]
const HAIR_SWATCHES: Array[Color] = [
	Color("1a1411"), Color("2e2119"), Color("5a3a22"), Color("8a5a2b"),
	Color("c8a060"), Color("e6d6a8"), Color("9b9b9b"), Color("a83a22"),
	Color("2e3f8f"), Color("c04a8a"),
]
const CLOTH_SWATCHES: Array[Color] = [
	Color("f0f0ec"), Color("757171"), Color("2a2a2e"), Color("344e68"),
	Color("1f2f55"), Color("8a2a2a"), Color("c2672b"), Color("d8b640"),
	Color("3e6a3a"), Color("2f7f7a"), Color("5a3a7a"), Color("d07aa0"),
]
const EYE_SWATCHES: Array[Color] = [
	Color("3a2616"), Color("5a3a22"), Color("7a6a3a"), Color("3f6e3a"),
	Color("3d6f9f"), Color("7fa6c8"), Color("6a6f78"), Color("9a2a2a"),
]

const _LUMA := Vector3(0.299, 0.587, 0.114)
## Base skin colour of the texture, only used to paint UI swatches.
const _SKIN_BASE := Color(0.694, 0.529, 0.438)

static var _shader: Shader
## "<skin id>|<model path>" -> refitted worn Skin ([method fitted_skin]).
static var _fitted_skins: Dictionary = {}
## Body's own piece path -> its PackedScene, or null when there is none
## ([method body_worn_scene]).
static var _body_pieces: Dictionary = {}
## Source ArrayMesh -> { "mesh": baked ArrayMesh, "materials": Array[ShaderMaterial] }.
static var _prepared: Dictionary = {}
## "<texture path>|<gain>" -> skin-only look material ([method skin_material]).
static var _skin_materials: Dictionary = {}


static func defaults() -> Dictionary:
	return DEFAULTS.duplicate()


static func is_custom_model(path: String) -> bool:
	return path == MODEL_PATH or path == FEMALE_MODEL_PATH


## GLB for the look's body type.
static func model_for(look: Dictionary) -> String:
	return String(BODIES.get(String(look.get("body", BODY_MALE)), MODEL_PATH))


## Body type of a customizable GLB (male for anything else).
static func body_of_model(path: String) -> String:
	return BODY_FEMALE if path == FEMALE_MODEL_PATH else BODY_MALE


## Every key present, every value clamped. Unknown keys are dropped.
static func sanitize(raw: Variant) -> Dictionary:
	var src: Dictionary = raw if raw is Dictionary else {}
	var out := defaults()
	out["skin"] = clampf(float(src.get("skin", out["skin"])), -1.0, 1.0)
	for key: String in ["hair", "shirt", "jeans", "boots", "eyes"]:
		out[key] = _html(src.get(key, out[key]), String(out[key]))
	out["eye_spacing"] = clampf(float(src.get("eye_spacing", out["eye_spacing"])), 0.0, 1.0)
	out["eye_size"] = clampf(float(src.get("eye_size", out["eye_size"])), 0.0, 1.0)
	out["eye_pitch"] = clampf(float(src.get("eye_pitch", out["eye_pitch"])), 0.0, 1.0)
	out["eye_open"] = clampf(float(src.get("eye_open", out["eye_open"])), 0.0, 1.0)
	out["eye_lid"] = clampf(float(src.get("eye_lid", out["eye_lid"])), 0.0, 1.0)
	out["mouth"] = clampi(int(src.get("mouth", out["mouth"])), 0, MOUTHS.size() - 1)
	var body := String(src.get("body", BODY_MALE))
	out["body"] = body if BODIES.has(body) else BODY_MALE
	return out


## A random look (male body). Pass a seeded [param rng] to get the same look
## on every peer (street NPCs seed it from [method Npc.look_seed]).
static func random(rng: RandomNumberGenerator = null) -> Dictionary:
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
	const BOOTS: Array[int] = [0, 1, 2, 4, 6]
	var look := defaults()
	look["skin"] = SKIN_PRESETS[rng.randi() % SKIN_PRESETS.size()] + rng.randf_range(-0.08, 0.08)
	look["hair"] = HAIR_SWATCHES[rng.randi() % 7].to_html(false)
	look["shirt"] = CLOTH_SWATCHES[rng.randi() % CLOTH_SWATCHES.size()].to_html(false)
	look["jeans"] = CLOTH_SWATCHES[rng.randi() % CLOTH_SWATCHES.size()].to_html(false)
	look["boots"] = CLOTH_SWATCHES[BOOTS[rng.randi() % BOOTS.size()]].to_html(false)
	look["eyes"] = EYE_SWATCHES[rng.randi() % EYE_SWATCHES.size()].to_html(false)
	look["eye_spacing"] = rng.randf_range(0.2, 0.8)
	look["eye_size"] = rng.randf_range(0.1, 0.8)
	look["eye_pitch"] = rng.randf_range(0.25, 0.75)
	look["eye_open"] = rng.randf_range(0.15, 1.0)
	look["eye_lid"] = 0.0 if rng.randf() < 0.55 else rng.randf_range(0.15, 0.75)
	look["mouth"] = rng.randi() % MOUTHS.size()
	return sanitize(look)


static func to_json(look: Dictionary) -> String:
	return JSON.stringify(sanitize(look))


## Empty or broken text gives the default look.
static func from_json(text: String) -> Dictionary:
	if text.strip_edges().is_empty():
		return defaults()
	return sanitize(JSON.parse_string(text))


static func color_of(look: Dictionary, key: String) -> Color:
	return Color.from_string(String(look.get(key, DEFAULTS.get(key, "ffffff"))), Color.WHITE)


static func eye_spacing_m(look: Dictionary) -> float:
	return lerpf(EYE_SPACING_MIN, EYE_SPACING_MAX, float(look.get("eye_spacing", 0.5)))


static func eye_scale(look: Dictionary) -> float:
	return lerpf(EYE_SCALE_MIN, EYE_SCALE_MAX, float(look.get("eye_size", 0.4)))


## Same curve as `skin_tone()` in the shader, for UI swatches.
static func skin_preview_color(tone: float) -> Color:
	var c := Vector3(_SKIN_BASE.r, _SKIN_BASE.g, _SKIN_BASE.b)
	if tone < 0.0:
		var t := -tone
		c *= lerpf(1.0, 0.3, t)
		var l := c.dot(_LUMA)
		c = Vector3(l, l, l).lerp(c, 1.0 + 0.25 * t)
	else:
		c *= 1.0 + 0.3 * tone
		var l := c.dot(_LUMA)
		c = c.lerp(Vector3(l * 1.06, l * 0.98, l * 0.95), 0.3 * tone)
	return Color(clampf(c.x, 0.0, 1.0), clampf(c.y, 0.0, 1.0), clampf(c.z, 0.0, 1.0))


static func part_for_surface(surface_name: String) -> StringName:
	var n := surface_name.to_upper()
	if n.contains("HAIR"):
		return PART_HAIR
	if n.contains("HEAD") or n.contains("FACE"):
		return PART_HEAD
	if n.contains("SHIRT") or n.contains("TOP") or n.contains("JACKET"):
		return PART_SHIRT
	if n.contains("JEANS") or n.contains("PANTS") or n.contains("TROUSER") or n.contains("SHORTS"):
		return PART_JEANS
	if n.contains("BOOT") or n.contains("SHOE"):
		return PART_BOOTS
	if n.contains("SKIN") or n.contains("BODY"):
		return PART_SKIN
	return &""


## True when the mesh has the named part surfaces this system drives.
static func mesh_is_customizable(mesh: Mesh) -> bool:
	if mesh == null:
		return false
	var head := false
	var skin := false
	for i in mesh.get_surface_count():
		var part := part_for_surface(_surface_name(mesh, i))
		head = head or part == PART_HEAD
		skin = skin or part == PART_SKIN
	return head and skin


## Swaps in the baked mesh and part materials, then writes the look into
## the instance uniforms. The first call per GLB does the bake (~1 ms).
## [param model_path] picks the body's shader numbers ([constant BODY_PARAMS]).
static func apply(mesh_inst: MeshInstance3D, look: Dictionary, model_path: String = MODEL_PATH) -> void:
	if mesh_inst == null or mesh_inst.mesh == null:
		return
	var prepared := _prepare(mesh_inst, BODY_PARAMS.get(model_path, {}))
	if prepared.is_empty():
		return
	mesh_inst.material_override = null
	if mesh_inst.mesh != prepared["mesh"]:
		mesh_inst.mesh = prepared["mesh"]
	var materials: Array = prepared["materials"]
	for i in materials.size():
		mesh_inst.set_surface_override_material(i, materials[i])
	write_instance(mesh_inst, look)


## The body's skin part (part_mode 1) on another texture: the first-person
## arms ([ArmsViewmodel], [PistolViewmodel]). [param gain] scales the texture
## per channel first, so its mean lands on the body's skin colour. One shared
## material per texture and gain; the tone is the mesh's `look_skin`
## ([method write_skin_tone]), so the arms darken / lighten on the same curve
## as the third-person SKIN.
static func skin_material(albedo: Texture2D, gain: Vector3 = Vector3.ONE) -> ShaderMaterial:
	var key := "%s|%s" % [albedo.resource_path if albedo != null else "", gain]
	var cached: ShaderMaterial = _skin_materials.get(key)
	if cached != null:
		return cached
	var mat := _make_material(PART_SKIN, albedo, 0.45, {})
	mat.resource_name = "look_skin_only"
	mat.set_shader_parameter(&"skin_gain", gain)
	_skin_materials[key] = mat
	return mat


static func write_skin_tone(mesh_inst: MeshInstance3D, tone: float) -> void:
	if mesh_inst != null:
		mesh_inst.set_instance_shader_parameter(&"look_skin", clampf(tone, -1.0, 1.0))


## Skin tone a player body shows: the look's on the customizable body, 0 (the
## texture as painted) on any other GLB.
static func skin_tone_for(model_path: String, look_json: String) -> float:
	if not is_custom_model(model_path):
		return 0.0
	return float(from_json(look_json)["skin"])


static func write_instance(mesh_inst: MeshInstance3D, look: Dictionary) -> void:
	var clean := sanitize(look)
	mesh_inst.set_instance_shader_parameter(&"look_skin", float(clean["skin"]))
	mesh_inst.set_instance_shader_parameter(&"look_hair", color_of(clean, "hair"))
	mesh_inst.set_instance_shader_parameter(&"look_shirt", color_of(clean, "shirt"))
	mesh_inst.set_instance_shader_parameter(&"look_jeans", color_of(clean, "jeans"))
	mesh_inst.set_instance_shader_parameter(&"look_boots", color_of(clean, "boots"))
	mesh_inst.set_instance_shader_parameter(&"look_eyes", color_of(clean, "eyes"))
	mesh_inst.set_instance_shader_parameter(&"look_face", Vector4(
		eye_spacing_m(clean), eye_scale(clean), float(clean["mouth"]),
		float(clean["eye_pitch"])))
	mesh_inst.set_instance_shader_parameter(&"look_eye_open", float(clean["eye_open"]))
	mesh_inst.set_instance_shader_parameter(&"look_eye_lid", float(clean["eye_lid"]))


## Which base outfit parts sit under worn clothes ([param pieces]: the
## [method CharacterVisual.set_worn_pieces] list). On a body with tuck data
## those parts shrink inside the male body's shape so the piece covers them.
static func write_tuck(mesh_inst: MeshInstance3D, pieces: Array) -> void:
	var on := Vector4.ZERO
	for piece: Dictionary in pieces:
		var slot := StringName(piece.get("slot", &""))
		for i in TUCK_SLOTS.size():
			if (TUCK_SLOTS[i] as Array).has(slot):
				on[i] = 1.0
	mesh_inst.set_instance_shader_parameter(&"look_tuck", on)


## The fit for clothes on [param model_path] (bone name -> [scale, offset]).
static func worn_fit(model_path: String) -> Dictionary:
	return WORN_FIT.get(model_path, {})


## [param model_path]'s own cut of the worn piece [param scene]
## ([constant BODY_WORN_DIRS]), or null when that body has none (wear the
## male piece, refitted). Looked up once per piece and body folder.
static func body_worn_scene(scene: PackedScene, model_path: String) -> PackedScene:
	var dir := String(BODY_WORN_DIRS.get(model_path, ""))
	if scene == null or dir.is_empty() or not scene.resource_path.begins_with(CLOTHING_DIR) \
			or scene.resource_path.begins_with(dir):
		return null
	var path := dir + scene.resource_path.trim_prefix(CLOTHING_DIR)
	if not _body_pieces.has(path):
		_body_pieces[path] = load(path) as PackedScene if ResourceLoader.exists(path) else null
	return _body_pieces[path]


## [param skin] (a worn piece's, bound on the male body) refitted for
## [param model_path] ([constant WORN_FIT]). Cached: every piece shares one.
static func fitted_skin(skin: Skin, model_path: String) -> Skin:
	var fit := worn_fit(model_path)
	if skin == null or fit.is_empty():
		return skin
	var key := "%d|%s" % [skin.get_instance_id(), model_path]
	var cached: Skin = _fitted_skins.get(key)
	if cached != null:
		return cached
	var out := skin.duplicate() as Skin
	for i in out.get_bind_count():
		var entry: Variant = fit.get(StringName(out.get_bind_name(i)))
		if entry == null:
			continue
		out.set_bind_pose(i, fit_transform(entry) * out.get_bind_pose(i))
	_fitted_skins[key] = out
	return out


## Bone-space transform of a [constant WORN_FIT] entry.
static func fit_transform(entry: Variant) -> Transform3D:
	var pair: Array = entry
	return Transform3D(Basis.from_scale(pair[0] as Vector3), pair[1] as Vector3)


## Blink / gaze / mouth, written every frame by CharacterFace.
static func write_anim(mesh_inst: MeshInstance3D, gaze: Vector2, lid: float, mouth_open: float) -> void:
	mesh_inst.set_instance_shader_parameter(&"look_anim", Vector4(gaze.x, gaze.y, lid, mouth_open))


static func _prepare(mesh_inst: MeshInstance3D, params: Dictionary = {}) -> Dictionary:
	var src := mesh_inst.mesh as ArrayMesh
	if src == null:
		return {}
	# Already the baked copy (re-applying a look on the same rig).
	for entry: Dictionary in _prepared.values():
		if entry["mesh"] == src:
			return entry
	if _prepared.has(src):
		return _prepared[src]
	if not mesh_is_customizable(src):
		return {}
	var head_bind := _head_bind(mesh_inst)
	var image := _albedo_image(src)
	var baked := ArrayMesh.new()
	baked.resource_name = "%s_look" % src.resource_name
	baked.blend_shape_mode = src.blend_shape_mode
	for b in src.get_blend_shape_count():
		baked.add_blend_shape(src.get_blend_shape_name(b))
	var materials: Array = []
	for i in src.get_surface_count():
		var arrays := src.surface_get_arrays(i)
		var part := part_for_surface(_surface_name(src, i))
		var flags := src.surface_get_format(i) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		var stats := {}
		if part == PART_HEAD or part == PART_HAIR:
			arrays[Mesh.ARRAY_CUSTOM0] = _face_space(arrays[Mesh.ARRAY_VERTEX], head_bind)
			flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
			if part == PART_HEAD:
				stats = _face_stats(arrays, head_bind, image)
		baked.add_surface_from_arrays(src.surface_get_primitive_type(i), arrays,
			src.surface_get_blend_shape_arrays(i), {}, flags)
		baked.surface_set_name(i, _surface_name(src, i))
		var src_mat := src.surface_get_material(i)
		baked.surface_set_material(i, src_mat)
		var mean := _mean_luma(arrays, image)
		materials.append(_make_material(part, _albedo_of(src_mat), mean, stats, params))
	var entry := {"mesh": baked, "materials": materials}
	_prepared[src] = entry
	return entry


static func _make_material(part: StringName, albedo: Texture2D, mean: float, stats: Dictionary,
		params: Dictionary = {}) -> ShaderMaterial:
	if _shader == null:
		_shader = load(SHADER_PATH) as Shader
	var mat := ShaderMaterial.new()
	mat.shader = _shader
	mat.resource_name = "look_%s" % String(part)
	mat.set_shader_parameter(&"albedo_texture", albedo)
	mat.set_shader_parameter(&"mean_luma", clampf(mean, 0.05, 1.0))
	var mode := 0
	var slot := 0
	match part:
		PART_SKIN:
			mode = 1
		PART_HEAD:
			mode = 2
		PART_HAIR:
			mode = 3
			slot = 3
		PART_JEANS:
			slot = 1
		PART_BOOTS:
			slot = 2
		PART_SHIRT:
			slot = 0
	mat.set_shader_parameter(&"part_mode", mode)
	mat.set_shader_parameter(&"tint_slot", slot)
	if not stats.is_empty():
		mat.set_shader_parameter(&"hair_luma", clampf(float(stats["hair_luma"]), 0.04, 1.0))
		mat.set_shader_parameter(&"eye_fill", stats["eye_fill"])
		mat.set_shader_parameter(&"mouth_fill", stats["mouth_fill"])
	mat.set_shader_parameter(&"face_cleanup", params.get(&"face_cleanup", PHOTO_FACE_CLEANUP))
	mat.set_shader_parameter(&"photo_eye", params.get(&"photo_eye", PHOTO_EYE))
	mat.set_shader_parameter(&"photo_mouth", params.get(&"photo_mouth", PHOTO_MOUTH))
	mat.set_shader_parameter(&"eye_y", params.get(&"eye_y", EYE_Y))
	mat.set_shader_parameter(&"mouth_y", params.get(&"mouth_y", MOUTH_Y))
	mat.set_shader_parameter(&"brow_y", params.get(&"brow_y", BROW_Y))
	mat.set_shader_parameter(&"tuck_depth", params.get(&"tuck_depth", 0.0))
	return mat


## Head-bone local rest position per vertex. Skinning moves the surface; the
## painted face stays glued to it because the shader reads this, not VERTEX.
static func _face_space(verts: PackedVector3Array, bind: Transform3D) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(verts.size() * 4)
	for i in verts.size():
		var p := bind * verts[i]
		out[i * 4] = p.x
		out[i * 4 + 1] = p.y
		out[i * 4 + 2] = p.z
		out[i * 4 + 3] = 1.0
	return out


static func _head_bind(mesh_inst: MeshInstance3D) -> Transform3D:
	var skin := mesh_inst.skin
	var skel := mesh_inst.get_node_or_null(mesh_inst.skeleton) as Skeleton3D
	if skin != null:
		for i in skin.get_bind_count():
			var bone_name := String(skin.get_bind_name(i))
			if bone_name.is_empty() and skel != null:
				var bone := skin.get_bind_bone(i)
				if bone >= 0 and bone < skel.get_bone_count():
					bone_name = skel.get_bone_name(bone)
			if bone_name == "head":
				return skin.get_bind_pose(i)
	if skel != null:
		var idx := skel.find_bone("head")
		if idx >= 0:
			return skel.get_bone_global_rest(idx).affine_inverse()
	return Transform3D.IDENTITY


static func _albedo_of(mat: Material) -> Texture2D:
	if mat is BaseMaterial3D:
		return (mat as BaseMaterial3D).albedo_texture
	if mat is ShaderMaterial:
		var tex: Variant = (mat as ShaderMaterial).get_shader_parameter(&"albedo_texture")
		if tex is Texture2D:
			return tex as Texture2D
	return null


static func _albedo_image(mesh: Mesh) -> Image:
	for i in mesh.get_surface_count():
		var tex := _albedo_of(mesh.surface_get_material(i))
		if tex == null:
			continue
		var img := tex.get_image()
		if img == null or img.is_empty():
			continue
		img = img.duplicate() as Image
		if img.is_compressed():
			img.decompress()
		return img
	return null


static func _sample(img: Image, uv: Vector2) -> Color:
	var x := clampi(int(fposmod(uv.x, 1.0) * img.get_width()), 0, img.get_width() - 1)
	var y := clampi(int(fposmod(uv.y, 1.0) * img.get_height()), 0, img.get_height() - 1)
	return img.get_pixel(x, y)


static func _luma(c: Color) -> float:
	return c.r * _LUMA.x + c.g * _LUMA.y + c.b * _LUMA.z


static func _mean_luma(arrays: Array, img: Image) -> float:
	if img == null:
		return 0.45
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if uvs.is_empty() or idx.size() < 3:
		return 0.45
	var total := 0.0
	var n := 0
	for t in idx.size() / 3:
		var uv := (uvs[idx[t * 3]] + uvs[idx[t * 3 + 1]] + uvs[idx[t * 3 + 2]]) / 3.0
		total += _luma(_sample(img, uv))
		n += 1
	return total / maxf(1.0, float(n))


## Shader matches this: dark, unsaturated texels count as hair.
static func _hair_weight(c: Color) -> float:
	var skinness := (c.r - c.b) / maxf(c.r, 0.05)
	return 1.0 - smoothstep(0.28, 0.42, _luma(c) + skinness * 0.25)


## Colours behind the painted features and the hair's mean brightness.
static func _face_stats(arrays: Array, bind: Transform3D, img: Image) -> Dictionary:
	var stats := {
		"hair_luma": 0.2,
		"eye_fill": Color(0.64, 0.49, 0.42),
		"mouth_fill": Color(0.60, 0.45, 0.39),
	}
	if img == null:
		return stats
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var local := PackedVector3Array()
	local.resize(verts.size())
	for i in verts.size():
		local[i] = bind * verts[i]
	var hair_total := 0.0
	var hair_w := 0.0
	for t in idx.size() / 3:
		var uv := (uvs[idx[t * 3]] + uvs[idx[t * 3 + 1]] + uvs[idx[t * 3 + 2]]) / 3.0
		var c := _sample(img, uv)
		var w := _hair_weight(c)
		hair_total += _luma(c) * w
		hair_w += w
	if hair_w > 0.5:
		stats["hair_luma"] = hair_total / hair_w
	var eye_pts: Array[Vector2] = [
		Vector2(-0.034, 0.140), Vector2(0.034, 0.140),
		Vector2(-0.050, 0.150), Vector2(0.050, 0.150),
		Vector2(0.0, 0.150),
	]
	# Stay clear of the lips: their red would paint a second mouth.
	var mouth_pts: Array[Vector2] = [
		Vector2(-0.040, 0.104), Vector2(0.040, 0.104),
		Vector2(-0.036, 0.118), Vector2(0.036, 0.118),
		Vector2(-0.030, 0.078), Vector2(0.030, 0.078),
	]
	var eye_fill: Color = _average_at(eye_pts, local, uvs, idx, img, stats["eye_fill"])
	var mouth_fill: Color = _average_at(mouth_pts, local, uvs, idx, img, stats["mouth_fill"])
	# Sockets and stubble sit a touch darker than the sampled cheeks.
	stats["eye_fill"] = eye_fill.darkened(0.06)
	stats["mouth_fill"] = mouth_fill.lerp(eye_fill, 0.35).darkened(0.04)
	return stats


static func _average_at(points: Array[Vector2], local: PackedVector3Array, uvs: PackedVector2Array,
		idx: PackedInt32Array, img: Image, fallback: Color) -> Color:
	var sum := Color(0, 0, 0, 0)
	var n := 0
	for p: Vector2 in points:
		var uv: Variant = _front_uv_at(p, local, uvs, idx)
		if uv == null:
			continue
		sum += _sample(img, uv)
		n += 1
	if n == 0:
		return fallback
	var avg := sum / float(n)
	avg.a = 1.0
	return avg


## UV of the front-most head triangle under a head-space (x, y) point.
static func _front_uv_at(p: Vector2, local: PackedVector3Array, uvs: PackedVector2Array,
		idx: PackedInt32Array) -> Variant:
	var best_z := -INF
	var best: Variant = null
	for t in idx.size() / 3:
		var a := local[idx[t * 3]]
		var b := local[idx[t * 3 + 1]]
		var c := local[idx[t * 3 + 2]]
		var v0 := Vector2(b.x - a.x, b.y - a.y)
		var v1 := Vector2(c.x - a.x, c.y - a.y)
		var v2 := Vector2(p.x - a.x, p.y - a.y)
		var d := v0.x * v1.y - v1.x * v0.y
		if absf(d) < 1e-12:
			continue
		var wb := (v2.x * v1.y - v1.x * v2.y) / d
		var wc := (v0.x * v2.y - v2.x * v0.y) / d
		var wa := 1.0 - wb - wc
		if wa < 0.0 or wb < 0.0 or wc < 0.0:
			continue
		var z := a.z * wa + b.z * wb + c.z * wc
		if z > best_z:
			best_z = z
			best = uvs[idx[t * 3]] * wa + uvs[idx[t * 3 + 1]] * wb + uvs[idx[t * 3 + 2]] * wc
	return best


static func _surface_name(mesh: Mesh, i: int) -> String:
	if mesh is ArrayMesh:
		var n := (mesh as ArrayMesh).surface_get_name(i)
		if not n.is_empty():
			return n
	var mat := mesh.surface_get_material(i)
	return mat.resource_name if mat != null else ""


static func _html(value: Variant, fallback: String) -> String:
	var text := String(value).strip_edges().trim_prefix("#")
	if not Color.html_is_valid(text):
		return fallback
	return Color.html(text).to_html(false)
