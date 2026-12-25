class_name ContactPortrait
extends Node

## Renders a contact's GLB into a cached bust (head to shoulders).
## One hidden studio; cards just show the baked texture.
##
## [method bake_player] does the same for a player ([PauseWindow]'s crew
## row): their own body, look and worn pieces in idle, the camera at neck
## height looking up at the face, at [constant FACE_SIZE] with the world
## view's PSX colour (the post pass's levels and dither) baked in. Keyed by
## the look ([method player_key]), so a new picture is only drawn when it
## changes.

const SIZE := 160
## A player's face picture, px: small and drawn without MSAA, shown with the
## nearest filter at twice this (the pause card's avatar), the world view's
## pixel at the default [member GameConfig.pixel_shrink] 2.
const FACE_SIZE := 32
## The face framing: the camera this far in front of the head bone (the
## neck) at its height, aimed this far up it, at this field of view.
const FACE_DISTANCE := 0.54
const FACE_AIM_UP := 0.11
const FACE_FOV := 30.0
const IDLE_NAMES: PackedStringArray = [  # NO_TRANSLATE
	"idle_loop", "Idle_loop", "idle", "Idle", "Idle_Loop",
]

static var _cache: Dictionary = {}

var _view: SubViewport
var _world: Node3D
var _host: Node3D
var _camera: Camera3D
var _busy := false
## Faces: [constant FACE_SIZE], no MSAA, PSX colour (set before it enters the tree).
var faces := false
## The last [method bake_player] framing, for tests: {"neck", "camera", "aim"}.
var last_framing: Dictionary = {}


func _ready() -> void:
	_build_studio()


## What a player's picture depends on: the body, the look, the worn pieces
## (and on the plain rig, the per-peer tint [method Player.style_visual] gives).
static func player_key(player: Player) -> String:
	var key := "player|%s|%s|%s" % [player.body_model_path(), player.appearance, player.equipped_worn]
	if player.body_model.is_empty():
		key += "|%d" % player.peer_id
	return key


## [param player]'s picture as it looks now, null until baked.
static func cached_player(player: Player) -> Texture2D:
	return cached(player_key(player)) if player != null else null


## Drops a picture nobody shows any more (a look that changed).
static func forget(key: String) -> void:
	_cache.erase(key)


## [param player]'s face, baked once per look ([method player_key]).
func bake_player(player: Player) -> Texture2D:
	if player == null:
		return null
	var key := player_key(player)
	var hit := cached(key)
	if hit != null:
		return hit
	while _busy:
		await get_tree().process_frame
		if not is_instance_valid(player):
			return null
		hit = cached(key)
		if hit != null:
			return hit
	_busy = true
	var tex := await _render_player(player, key)
	_busy = false
	return tex


static func cached(path: String) -> Texture2D:
	return _cache.get(path, null) as Texture2D


func bake(path: String) -> Texture2D:
	var hit := cached(path)
	if hit != null:
		return hit
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	if _busy:
		while _busy:
			await get_tree().process_frame
		hit = cached(path)
		if hit != null:
			return hit
	_busy = true
	var tex := await _render(path)
	_busy = false
	return tex


func _build_studio() -> void:
	_view = SubViewport.new()
	_view.name = "Studio"
	_view.size = Vector2i(FACE_SIZE, FACE_SIZE) if faces else Vector2i(SIZE, SIZE)
	_view.transparent_bg = true
	_view.disable_3d = false
	_view.own_world_3d = true
	_view.world_3d = World3D.new()
	_view.msaa_3d = Viewport.MSAA_DISABLED if faces else Viewport.MSAA_2X
	_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_view.handle_input_locally = false
	_view.gui_disable_input = true
	# Still life: with the project's physics interpolation on, the camera
	# was drawn part way from where it stood before a bake (the studio's
	# origin), so a face came out as a chest, a jacket or the legs,
	# depending on where the frame fell between physics ticks.
	_view.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_view)

	_world = Node3D.new()
	_world.name = "World"
	_view.add_child(_world)

	var env := WorldEnvironment.new()
	var settings := Environment.new()
	settings.background_mode = Environment.BG_COLOR
	settings.background_color = Color(0, 0, 0, 0)
	settings.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	settings.ambient_light_color = Color(0.82, 0.84, 0.90)
	settings.ambient_light_energy = 0.85
	env.environment = settings
	_world.add_child(env)

	var key := DirectionalLight3D.new()
	key.light_energy = 1.15
	key.shadow_enabled = false
	key.rotation_degrees = Vector3(-18.0, 28.0, 0.0)
	_world.add_child(key)

	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.35
	fill.shadow_enabled = false
	fill.rotation_degrees = Vector3(-10.0, -120.0, 0.0)
	_world.add_child(fill)

	_host = Node3D.new()
	_host.name = "Host"
	_world.add_child(_host)

	_camera = Camera3D.new()
	_camera.fov = 28.0
	_camera.current = true
	_world.add_child(_camera)


func _render(path: String) -> Texture2D:
	_clear_host()
	var packed := load(path) as PackedScene
	if packed == null:
		return null
	var rig := packed.instantiate() as Node3D
	if rig == null:
		return null
	_host.add_child(rig)
	_pose_idle(rig)
	_frame_bust(rig)
	if DisplayServer.get_name() == "headless":
		_clear_host()
		return _store_blank(path)
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	await get_tree().process_frame
	await get_tree().process_frame
	var vp_tex := _view.get_texture()
	var img := vp_tex.get_image() if vp_tex != null else null
	_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_clear_host()
	if img == null:
		return _store_blank(path)
	img.convert(Image.FORMAT_RGBA8)
	var tex := ImageTexture.create_from_image(img)
	_cache[path] = tex
	return tex


## Dresses a stand-in like [param player] (everything read now, nothing
## after the first frame), lets the idle pose settle, frames the face and
## takes the picture.
func _render_player(player: Player, key: String) -> Texture2D:
	_clear_host()
	var visual := CharacterVisual.new()
	visual.name = "Sitter"
	visual.set_model_path(player.body_model_path())
	_host.add_child(visual)
	player.style_visual(visual)
	visual.set_worn_pieces(ClothingCatalog.worn_pieces(player.equipped_worn))
	visual.set_locomotion(0.0)
	if visual.face() != null:
		visual.face().look_target = _camera
	# The blend graph puts the idle pose on over a few frames.
	for i in 4:
		await get_tree().process_frame
	if not is_instance_valid(visual):
		return null
	_frame_face(visual)
	if DisplayServer.get_name() == "headless":
		_clear_host()
		return _store_blank(key, FACE_SIZE)
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	await get_tree().process_frame
	await get_tree().process_frame
	var vp_tex := _view.get_texture()
	var img := vp_tex.get_image() if vp_tex != null else null
	_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_clear_host()
	if img == null:
		return _store_blank(key, FACE_SIZE)
	img.convert(Image.FORMAT_RGBA8)
	psx_colour(img)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## Camera at neck height (the head bone), in front of the face, aimed up at it.
func _frame_face(visual: CharacterVisual) -> void:
	var head := visual.head_global_transform()
	var neck := head.origin
	# A rig faces its -Z.
	var ahead := -visual.global_basis.z
	ahead.y = 0.0
	ahead = ahead.normalized() if ahead.length() > 0.01 else Vector3.BACK
	var aim := neck + Vector3.UP * FACE_AIM_UP
	_camera.fov = FACE_FOV
	_camera.position = neck + ahead * FACE_DISTANCE
	_camera.look_at(aim)
	_camera.reset_physics_interpolation()
	last_framing = {"neck": neck, "camera": _camera.position, "aim": aim}


## The world view's look on a picture, in place: the post pass's saturation
## and contrast, 4x4 Bayer dither and [constant GameConfig.COLOR_LEVELS]
## levels a channel ([code]psx_post.gdshader[/code]); alpha kept.
static func psx_colour(img: Image) -> void:
	const BAYER: Array[float] = [0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0,
		3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0]
	var levels := float(GameConfig.COLOR_LEVELS)
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a <= 0.0:
				continue
			var luma := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			var col := Vector3(c.r, c.g, c.b)
			col = Vector3(luma, luma, luma).lerp(col, 1.05)
			col = ((col - Vector3.ONE * 0.5) * 1.03 + Vector3.ONE * 0.5).clamp(Vector3.ZERO, Vector3.ONE)
			var dither := (BAYER[(y % 4) * 4 + x % 4] + 0.5) / 16.0 - 0.5
			col += Vector3.ONE * dither / levels
			col = ((col * levels + Vector3.ONE * 0.5).floor() / levels).clamp(Vector3.ZERO, Vector3.ONE)
			img.set_pixel(x, y, Color(col.x, col.y, col.z, c.a))


func _store_blank(path: String, px: int = SIZE) -> Texture2D:
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var tex := ImageTexture.create_from_image(img)
	_cache[path] = tex
	return tex


func _clear_host() -> void:
	if _host == null:
		return
	for child: Node in _host.get_children():
		_host.remove_child(child)
		child.queue_free()


func _pose_idle(rig: Node3D) -> void:
	var player := rig.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if player == null:
		return
	for name: String in IDLE_NAMES:
		if player.has_animation(name):
			player.play(name)
			player.seek(0.2, true)
			player.speed_scale = 0.0
			return
	var listed := player.get_animation_list()
	for name: String in listed:
		var low := name.to_lower()
		if low.contains("idle"):
			player.play(name)
			player.seek(0.2, true)
			player.speed_scale = 0.0
			return


func _frame_bust(rig: Node3D) -> void:
	# The head bone sits at the neck. Lift to the face so the crop is
	# forehead-to-shoulders, not chin-to-chest.
	var neck := _head_point(rig)
	var face := neck + Vector3(0.0, 0.20, 0.0)
	_camera.fov = 26.0
	_camera.position = face + Vector3(0.05, 0.08, 0.58)
	_camera.look_at(face + Vector3(0.0, -0.10, 0.0))
	_camera.reset_physics_interpolation()


func _head_point(rig: Node3D) -> Vector3:
	var skel := rig.find_child("Skeleton3D", true, false) as Skeleton3D
	if skel != null:
		var idx := _head_bone(skel)
		if idx >= 0:
			return skel.to_global(skel.get_bone_global_pose(idx).origin)
	var bounds := _mesh_bounds(rig)
	if bounds.size.y > 0.05:
		return bounds.position + Vector3(
			bounds.size.x * 0.5,
			bounds.size.y * 0.84,
			bounds.size.z * 0.5)
	return Vector3(0.0, 1.55, 0.0)


func _head_bone(skel: Skeleton3D) -> int:
	var fallback := -1
	for i in skel.get_bone_count():
		var n := skel.get_bone_name(i).to_lower()
		if n == "head":
			return i
		if fallback < 0 and n.contains("head") and not n.contains("top") \
				and not n.contains("end"):
			fallback = i
	return fallback


func _mesh_bounds(root: Node) -> AABB:
	var bounds := AABB()
	var any := false
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var box := mi.global_transform * mi.mesh.get_aabb()
		if not any:
			bounds = box
			any = true
		else:
			bounds = bounds.merge(box)
	return bounds
