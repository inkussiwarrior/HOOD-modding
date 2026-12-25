extends RefCounted

## `hood.assets`: a mod's own files read straight from its folder at run time
## (files in a mod are not imported by the engine).
##   models    .glb / .gltf, and .fbx (the engine's FBX reader) -> PackedScene
##   pictures  .png .jpg .jpeg .webp .svg -> Texture2D (no filtering: pixel art stays sharp)
##   sounds    .ogg .wav .mp3, raw .pcm (16-bit) -> AudioStream
##   clips     the first animation in a model file -> Animation
## A path is absolute (res:// / user://) or relative to [param base], the mod's
## folder (mod["_dir"]).
##
##   var gun: PackedScene = hood.assets.scene("models/gun.glb", mod._dir)
##   var tex := hood.assets.texture("textures/gun.png", mod._dir, "res://mods/mymod/gun.png")
##     (the third argument makes load("res://mods/mymod/gun.png") return it too)
##   var bang := hood.assets.sound("sfx/bang.ogg", mod._dir)

const MODEL_EXTENSIONS: PackedStringArray = ["glb", "gltf", "fbx"]

var hood
## Path -> resource [method publish] gave a path (kept alive).
var _keep: Dictionary = {}
## Full path -> PackedScene, this session.
var _scenes: Dictionary = {}


func _init(api: Variant) -> void:
	hood = api


func resolve(path: String, base: String = "") -> String:
	if path.is_absolute_path() or path.begins_with("res://") or path.begins_with("user://"):
		return path
	return base.path_join(path)


func texture(path: String, base: String = "", virtual_path: String = "", mipmaps: bool = false) -> Texture2D:
	var img := image(path, base)
	if img == null:
		return null
	if mipmaps:
		img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	if virtual_path != "":
		publish(tex, virtual_path)
	return tex


## The picture at [param path] as an Image (null when it can't be read).
func image(path: String, base: String = "") -> Image:
	var full := resolve(path, base)
	var bytes := FileAccess.get_file_as_bytes(full)
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if not bytes.is_empty():
		match full.get_extension().to_lower():
			"png":
				err = img.load_png_from_buffer(bytes)
			"jpg", "jpeg":
				err = img.load_jpg_from_buffer(bytes)
			"webp":
				err = img.load_webp_from_buffer(bytes)
			"svg":
				err = img.load_svg_from_buffer(bytes)
			"tga":
				err = img.load_tga_from_buffer(bytes)
			"bmp":
				err = img.load_bmp_from_buffer(bytes)
	if err != OK or img.is_empty():
		hood.log_error("assets: cannot read the picture " + full)
		return null
	return img


## A sound: .ogg, .wav, .mp3, or raw 16-bit .pcm ([param pcm_rate] Hz,
## [param pcm_stereo]). [param loop] loops it.
func sound(path: String, base: String = "", loop: bool = false, pcm_rate: int = 44100,
		pcm_stereo: bool = false) -> AudioStream:
	var full := resolve(path, base)
	var bytes := FileAccess.get_file_as_bytes(full)
	var out: AudioStream = null
	if not bytes.is_empty():
		match full.get_extension().to_lower():
			"ogg":
				var ogg := AudioStreamOggVorbis.load_from_buffer(bytes)
				if ogg != null:
					ogg.loop = loop
				out = ogg
			"wav":
				var wav := AudioStreamWAV.load_from_buffer(bytes)
				if wav != null and loop:
					wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
					wav.loop_end = int(wav.get_length() * wav.mix_rate)
				out = wav
			"mp3":
				var mp3 := AudioStreamMP3.new()
				mp3.data = bytes
				mp3.loop = loop
				out = mp3 if mp3.get_length() > 0.0 else null
			"pcm":
				var raw := AudioStreamWAV.new()
				raw.format = AudioStreamWAV.FORMAT_16_BITS
				raw.mix_rate = clampi(pcm_rate, 8000, 192000)
				raw.stereo = pcm_stereo
				raw.data = bytes.slice(0, bytes.size() - bytes.size() % (4 if pcm_stereo else 2))
				if loop:
					raw.loop_mode = AudioStreamWAV.LOOP_FORWARD
					raw.loop_end = int(raw.data.size() / (4.0 if pcm_stereo else 2.0))
				out = raw
	if out == null:
		hood.log_error("assets: cannot read the sound " + full)
	return out


## Makes [code]load(virtual_path)[/code] return [param res] from now on (kept alive).
func publish(res: Resource, virtual_path: String) -> void:
	_keep[virtual_path] = res
	res.take_over_path(virtual_path)


## A model file as a PackedScene (read once per session).
func scene(path: String, base: String = "") -> PackedScene:
	var full := resolve(path, base)
	if _scenes.has(full):
		return _scenes[full]
	if not FileAccess.file_exists(full):
		hood.log_error("assets: no model at " + full)
		return null
	var began := Time.get_ticks_msec()
	var root := _read_model(full)
	if root == null:
		return null
	_own(root, root)
	var packed := PackedScene.new()
	var err := packed.pack(root)
	root.free()
	if err != OK:
		hood.log_error("assets: cannot pack %s (%s)" % [full, error_string(err)])
		return null
	hood.log_info("assets: read %s in %d ms" % [full.get_file(), Time.get_ticks_msec() - began])
	_scenes[full] = packed
	return packed


## The first animation (not RESET) in a model file, or the one named [param take].
func animation(path: String, base: String = "", take: String = "") -> Animation:
	var packed := scene(path, base)
	if packed == null:
		return null
	var root := packed.instantiate()
	var player := root.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var out: Animation = null
	if player != null:
		for anim_name: StringName in player.get_animation_list():
			var leaf := String(anim_name).get_file().to_lower()
			if leaf.begins_with("reset"):
				continue
			if take == "" or leaf == take.to_lower():
				out = player.get_animation(anim_name).duplicate(true) as Animation
				break
	root.free()
	if out == null:
		hood.log_error("assets: no animation in " + resolve(path, base))
	return out


## Adds every track of [param extra] to [param into] (a gun's slide clip on
## the arms' fire clip).
static func merge_animation(into: Animation, extra: Animation) -> void:
	if into == null or extra == null:
		return
	for i in extra.get_track_count():
		var t := into.add_track(extra.track_get_type(i))
		into.track_set_path(t, extra.track_get_path(i))
		into.track_set_interpolation_type(t, extra.track_get_interpolation_type(i))
		for k in extra.track_get_key_count(i):
			into.track_insert_key(t, extra.track_get_key_time(i, k), extra.track_get_key_value(i, k),
				extra.track_get_key_transition(i, k))
	into.length = maxf(into.length, extra.length)


func _read_model(full: String) -> Node:
	var ext := full.get_extension().to_lower()
	var doc: GLTFDocument
	var state: GLTFState
	if ext == "fbx" and ClassDB.class_exists(&"FBXDocument"):
		doc = ClassDB.instantiate(&"FBXDocument")
		state = ClassDB.instantiate(&"FBXState")
	elif ext == "glb" or ext == "gltf":
		doc = GLTFDocument.new()
		state = GLTFState.new()
	else:
		hood.log_error("assets: can't read .%s models" % ext)
		return null
	var err := doc.append_from_file(full, state)
	if err != OK:
		hood.log_error("assets: cannot read %s (%s)" % [full, error_string(err)])
		return null
	var root := doc.generate_scene(state)
	if root == null:
		hood.log_error("assets: nothing in " + full)
	return root


static func _own(node: Node, owner_node: Node) -> void:
	for child: Node in node.get_children():
		child.owner = owner_node
		_own(child, owner_node)
