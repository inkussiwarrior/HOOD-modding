class_name HoodModPatcher
extends RefCounted

## The two packs [code]HoodModLoader[/code] builds at boot and mounts over the
## game ([code]load_resource_pack(..., true)[/code]), both kept in the mod
## cache and rebuilt only when their key changes:
##
##   - the overlay ([method build_overlay]): every enabled mod's replacement
##     files, at the game's own paths. A raw picture, sound, font or model is
##     turned into the resource the engine would have imported and gets a
##     [code].import[/code] that points at it (the game's own points at its
##     imported copy, so a bare [code].png[/code] would never be read); a
##     script, scene or resource gets a [code].remap[/code] to itself (the
##     game's own may point at an exported copy). A file that comes with its
##     own [code].import[/code] / [code].remap[/code] goes in as it is.
##   - the patches ([method build_patches]): each patched game script's source
##     with every enabled mod's patches applied in mod order.
##
## The patch format is the community HOOD Mod Loader's ([method apply_patch]).
## Uses no autoload and no game script: it runs before any of them is loaded.

## Where converted files live inside the overlay pack.
const OVERLAY_ROOT := "res://.mod_overlay"
const TEXTURES: PackedStringArray = ["png", "jpg", "jpeg", "webp", "svg", "tga", "bmp"]
const SOUNDS: PackedStringArray = ["ogg", "wav", "mp3"]
const FONTS: PackedStringArray = ["ttf", "otf", "woff", "woff2"]
const MODELS: PackedStringArray = ["glb", "gltf", "fbx"]
## Loaded through a `.remap` in an exported game.
const REMAPPED: PackedStringArray = ["gd", "tscn", "tres", "scn", "res"]
const LOOP_PROPERTIES: PackedStringArray = ["loop", "loop_offset", "loop_mode", "loop_begin", "loop_end", "bpm",
	"beat_count", "bar_beats"]
const FONT_PROPERTIES: PackedStringArray = ["antialiasing", "generate_mipmaps", "multichannel_signed_distance_field",
	"hinting", "subpixel_positioning", "force_autohinter", "oversampling", "disable_embedded_bitmaps"]
const FORMAT := 1

const ERROR_NOT_FOUND := "text not found: %s"  # NO_TRANSLATE
const ERROR_REGEX := "the regex does not compile"  # NO_TRANSLATE
const ERROR_REGEX_NOT_FOUND := "regex not found: %s"  # NO_TRANSLATE
const ERROR_FUNC := "function not found: %s"  # NO_TRANSLATE
const ERROR_KIND := "a patch needs find, regex, func or append"  # NO_TRANSLATE
const ERROR_SCRIPT := "a patch needs \"script\": a res:// path to a .gd file"  # NO_TRANSLATE
const ERROR_PROTECTED := "the mod loader's own files can't be patched"  # NO_TRANSLATE
const ERROR_NO_SOURCE := "the game script can't be read (not found, or this build has no script text)"  # NO_TRANSLATE
const ERROR_OFF := "off: this script did not compile with its patches last time"  # NO_TRANSLATE
const ERROR_READ := "the file can't be read"  # NO_TRANSLATE


# --------------------------------------------------------------------------
# Patches
# --------------------------------------------------------------------------

## Applies one patch to a script's source. [param patch] holds one of:
##   find + replace     exact text: the first match, or every one with "all": true
##   regex + replace    every match ("all": false = the first)
##   func + prepend     lines put at the top of that function's body
##   append             text added at the end of the script
## Returns {ok, source, error}.
static func apply_patch(source: String, patch: Dictionary) -> Dictionary:
	var replace := str(patch.get("replace", ""))
	if patch.get("find") is String:
		var find := String(patch["find"])
		var at := source.find(find) if find != "" else -1
		if at < 0:
			return _fail(ERROR_NOT_FOUND % find.substr(0, 80).c_escape())
		if bool(patch.get("all", false)):
			return {"ok": true, "source": source.replace(find, replace), "error": ""}
		return {"ok": true, "source": source.substr(0, at) + replace + source.substr(at + find.length()), "error": ""}
	if patch.get("regex") is String:
		var re := RegEx.new()
		if re.compile(String(patch["regex"]), false) != OK:
			return _fail(ERROR_REGEX)
		if re.search(source) == null:
			return _fail(ERROR_REGEX_NOT_FOUND % String(patch["regex"]).substr(0, 80))
		return {"ok": true, "source": re.sub(source, replace, bool(patch.get("all", true))), "error": ""}
	if patch.get("func") is String:
		var name := String(patch["func"])
		if not name.is_valid_ascii_identifier():
			return _fail(ERROR_FUNC % name.substr(0, 80))
		var head := RegEx.create_from_string("(?m)^([ \\t]*)(?:static[ \\t]+)?func[ \\t]+" + name + "[ \\t]*\\(")
		var m := head.search(source)
		if m == null:
			return _fail(ERROR_FUNC % name)
		# The body starts on the line after the `:` that ends the signature.
		var depth := 0
		var i := m.get_end() - 1
		var colon := -1
		while i < source.length():
			var c := source[i]
			if c == "(" or c == "[" or c == "{":
				depth += 1
			elif c == ")" or c == "]" or c == "}":
				depth -= 1
			elif c == ":" and depth == 0:
				colon = i
				break
			i += 1
		var eol := source.find("\n", colon) if colon >= 0 else -1
		if eol < 0:
			return _fail(ERROR_FUNC % name)
		var indent := m.get_string(1) + "\t"
		var body := PackedStringArray()
		for line: String in str(patch.get("prepend", "pass")).split("\n"):
			body.append(indent + line if line.strip_edges() != "" else "")
		return {"ok": true, "source": source.substr(0, eol + 1) + "\n".join(body) + "\n" + source.substr(eol + 1), "error": ""}
	if patch.get("append") is String:
		return {"ok": true, "source": source + "\n\n" + String(patch["append"]) + "\n", "error": ""}
	return _fail(ERROR_KIND)


static func _fail(error: String) -> Dictionary:
	return {"ok": false, "source": "", "error": error}


## A patch's `script` as a path this loader will patch: "" when it is not a
## [code]res://....gd[/code] path that stays inside the game.
static func script_path(value: Variant) -> String:
	if not value is String:
		return ""
	var path := String(value)
	if not path.begins_with("res://") or path.get_extension() != "gd":
		return ""
	return path if HoodMods.safe_rel(path.trim_prefix("res://")) != "" else ""


## Builds (or finds in the cache) the patch pack. [param patches]: rows
## {script, mod, desc, optional, find / regex / func / append, ...} in mod
## order. [param off]: script path -> true for scripts whose patches are off.
## Returns {ok, pack, hit, scripts, applied, failed, mods}: `pack` is the zip
## to mount ("" = nothing to mount), `failed` rows are {script, mod, desc,
## error, optional}, `mods` is script -> the ids of the mods that patched it.
static func build_patches(patches: Array, off: Dictionary, cache_dir: String, key: String) -> Dictionary:
	var out := {"ok": true, "pack": "", "hit": false, "scripts": [], "applied": [], "failed": [], "mods": {}}
	if patches.is_empty():
		return out
	var name := "patches-%s" % key.substr(0, 16)
	var pack := cache_dir.path_join(name + ".zip")
	var info_path := cache_dir.path_join(name + ".json")
	var info := _read_json(info_path)
	if String(info.get("key", "")) == key and info.get("scripts") is Array and info.get("applied") is Array \
			and info.get("failed") is Array and info.get("mods") is Dictionary \
			and ((info["scripts"] as Array).is_empty() or FileAccess.file_exists(pack)):
		out.merge({"hit": true, "scripts": info["scripts"], "applied": info["applied"], "failed": info["failed"],
			"mods": info["mods"], "pack": pack if not (info["scripts"] as Array).is_empty() else ""}, true)
		return out
	var by_script := {}
	var order: Array = []
	for patch: Dictionary in patches:
		var path := script_path(patch.get("script"))
		if path == "":
			(out["failed"] as Array).append(_failed(patch, ERROR_SCRIPT))
		elif HoodMods.protected(path.trim_prefix("res://")):
			(out["failed"] as Array).append(_failed(patch, ERROR_PROTECTED))
		elif off.has(path):
			(out["failed"] as Array).append(_failed(patch, ERROR_OFF))
		else:
			if not by_script.has(path):
				by_script[path] = []
				order.append(path)
			(by_script[path] as Array).append(patch)
	var files := {}
	for path: String in order:
		if not FileAccess.file_exists(path):
			for patch: Dictionary in by_script[path]:
				(out["failed"] as Array).append(_failed(patch, ERROR_NO_SOURCE))
			continue
		var source := FileAccess.get_file_as_string(path)
		var changed := false
		for patch: Dictionary in by_script[path]:
			var result := apply_patch(source, patch)
			if bool(result["ok"]):
				source = result["source"]
				changed = true
				(out["applied"] as Array).append({"script": path, "mod": str(patch.get("mod", "")), "desc": str(patch.get("desc", ""))})
				if not (out["mods"] as Dictionary).has(path):
					(out["mods"] as Dictionary)[path] = []
				if not ((out["mods"] as Dictionary)[path] as Array).has(str(patch.get("mod", ""))):
					((out["mods"] as Dictionary)[path] as Array).append(str(patch.get("mod", "")))
			else:
				(out["failed"] as Array).append(_failed(patch, String(result["error"])))
		if changed:
			files[path.trim_prefix("res://")] = source.to_utf8_buffer()
			files[path.trim_prefix("res://") + ".remap"] = _remap_text(path).to_utf8_buffer()
			(out["scripts"] as Array).append(path)
	if not files.is_empty():
		if not _write_zip(pack, files):
			out["ok"] = false
			return out
		out["pack"] = pack
	_write_text(info_path, JSON.stringify({"key": key, "scripts": out["scripts"], "applied": out["applied"],
		"failed": out["failed"], "mods": out["mods"]}, "\t"))
	return out


static func _failed(patch: Dictionary, error: String) -> Dictionary:
	return {"script": str(patch.get("script", "")).substr(0, 200), "mod": str(patch.get("mod", "")),
		"desc": str(patch.get("desc", "")).substr(0, 120), "error": error, "optional": bool(patch.get("optional", false))}


# --------------------------------------------------------------------------
# Overlay (replacement files)
# --------------------------------------------------------------------------

## Builds (or finds in the cache) the overlay pack. [param entries]: one per
## mod, in mod order: {mod, files}, each file {dest (a game path with no
## res://), read (a Callable giving its bytes), path (the file on disk, ""
## when it sits in a pack)}. The first mod to name a path wins. Returns {ok,
## pack, hit, files, errors}: `files` is dest -> mod id, `errors` rows are
## {mod, file, error}.
static func build_overlay(entries: Array, cache_dir: String, key: String) -> Dictionary:
	var out := {"ok": true, "pack": "", "hit": false, "files": {}, "errors": []}
	if entries.is_empty():
		return out
	var name := "overlay-%s" % key.substr(0, 16)
	var pack := cache_dir.path_join(name + ".zip")
	var info_path := cache_dir.path_join(name + ".json")
	var info := _read_json(info_path)
	if String(info.get("key", "")) == key and info.get("files") is Dictionary and info.get("errors") is Array \
			and FileAccess.file_exists(pack):
		out.merge({"hit": true, "files": info["files"], "errors": info["errors"], "pack": pack}, true)
		return out
	var build := cache_dir.path_join("build")
	DirAccess.make_dir_recursive_absolute(build)
	var zip := ZIPPacker.new()
	zip.compression_level = ZIPPacker.COMPRESSION_NONE
	if zip.open(pack + ".tmp") != OK:
		out["ok"] = false
		return out
	var owners: Dictionary = out["files"]
	for entry: Dictionary in entries:
		var mod := String(entry["mod"])
		var have := {}
		for file: Dictionary in entry["files"]:
			have[String(file["dest"])] = true
		for file: Dictionary in entry["files"]:
			var dest := String(file["dest"])
			if owners.has(dest):
				(out["errors"] as Array).append({"mod": mod, "file": dest, "error": "also in %s, whose copy is used" % owners[dest]})  # NO_TRANSLATE
				continue
			var ext := dest.get_extension().to_lower()
			var bytes: PackedByteArray = (file["read"] as Callable).call()
			if bytes.is_empty():
				(out["errors"] as Array).append({"mod": mod, "file": dest, "error": ERROR_READ})
				continue
			var raw := have.has(dest + ".import") or have.has(dest + ".remap") or ext == "import" or ext == "remap"
			if not raw and (TEXTURES.has(ext) or SOUNDS.has(ext) or FONTS.has(ext) or MODELS.has(ext)):
				var made := _convert(dest, ext, bytes, String(file.get("path", "")), build)
				if made.is_empty():
					(out["errors"] as Array).append({"mod": mod, "file": dest, "error": ERROR_READ})
					continue
				_zip_add(zip, String(made["at"]).trim_prefix("res://"), made["bytes"])
				_zip_add(zip, dest + ".import", String(made["import"]).to_utf8_buffer())
			else:
				_zip_add(zip, dest, bytes)
				if not raw and REMAPPED.has(ext):
					_zip_add(zip, dest + ".remap", _remap_text("res://" + dest).to_utf8_buffer())
			owners[dest] = mod
	zip.close()
	DirAccess.remove_absolute(pack)
	if owners.is_empty() or DirAccess.rename_absolute(pack + ".tmp", pack) != OK:
		DirAccess.remove_absolute(pack + ".tmp")
		out["ok"] = owners.is_empty()
		return out
	out["pack"] = pack
	_write_text(info_path, JSON.stringify({"key": key, "files": owners, "errors": out["errors"]}, "\t"))
	return out


## One raw file as the resource the engine would have imported: {at, bytes,
## import} (the resource's place in the pack, its saved bytes and the text of
## the `.import` that points at it), or {} when it can't be read.
static func _convert(dest: String, ext: String, bytes: PackedByteArray, path: String, build: String) -> Dictionary:
	var original: Resource = null
	if FileAccess.file_exists("res://" + dest + ".import"):
		original = ResourceLoader.load("res://" + dest, "", ResourceLoader.CACHE_MODE_IGNORE)
	var made: Resource = null
	if TEXTURES.has(ext):
		var image := Image.new()
		var err := FAILED
		match ext:
			"png":
				err = image.load_png_from_buffer(bytes)
			"jpg", "jpeg":
				err = image.load_jpg_from_buffer(bytes)
			"webp":
				err = image.load_webp_from_buffer(bytes)
			"svg":
				err = image.load_svg_from_buffer(bytes)
			"tga":
				err = image.load_tga_from_buffer(bytes)
			"bmp":
				err = image.load_bmp_from_buffer(bytes)
		if err != OK or image.is_empty():
			return {}
		var mipmaps := maxi(image.get_width(), image.get_height()) > 64
		if original is Texture2D:
			var theirs := (original as Texture2D).get_image()
			if theirs != null:
				mipmaps = theirs.has_mipmaps()
		if mipmaps and not image.has_mipmaps():
			image.generate_mipmaps()
		var texture := PortableCompressedTexture2D.new()
		# Outside the editor the pixels are dropped once uploaded: keep them to save.
		texture.keep_compressed_buffer = true
		texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS)
		made = texture
	elif SOUNDS.has(ext):
		var stream: AudioStream = null
		match ext:
			"ogg":
				stream = AudioStreamOggVorbis.load_from_buffer(bytes)
			"wav":
				stream = AudioStreamWAV.load_from_buffer(bytes)
			"mp3":
				var mp3 := AudioStreamMP3.new()
				mp3.data = bytes
				stream = mp3
		if stream == null:
			return {}
		if original is AudioStream:
			for property: String in LOOP_PROPERTIES:
				if property in original and property in stream:
					stream.set(property, original.get(property))
		made = stream
	elif FONTS.has(ext):
		var font := FontFile.new()
		font.data = bytes
		if original is FontFile:
			for property: String in FONT_PROPERTIES:
				if property in original:
					font.set(property, original.get(property))
		made = font
	elif MODELS.has(ext):
		var document: GLTFDocument = FBXDocument.new() if ext == "fbx" else GLTFDocument.new()
		var state: GLTFState = FBXState.new() if ext == "fbx" else GLTFState.new()
		var err := FAILED
		if path != "":
			err = document.append_from_file(path, state)
		elif ext == "glb":
			err = document.append_from_buffer(bytes, "", state)
		if err != OK:
			return {}
		var root := document.generate_scene(state)
		if root == null:
			return {}
		_own(root, root)
		var scene := PackedScene.new()
		err = scene.pack(root)
		root.free()
		if err != OK:
			return {}
		made = scene
	if made == null:
		return {}
	var file := "%s.%s" % [dest.sha256_text().substr(0, 24), "scn" if made is PackedScene else "res"]
	var temp := build.path_join(file)
	if ResourceSaver.save(made, temp) != OK:
		return {}
	var saved := FileAccess.get_file_as_bytes(temp)
	DirAccess.remove_absolute(temp)
	if saved.is_empty():
		return {}
	var at := OVERLAY_ROOT.path_join(file)
	var text := "[remap]\n\nimporter=\"hood_mod\"\ntype=\"%s\"\n" % made.get_class()  # NO_TRANSLATE
	# The game's own id for this file, so `uid://` references still find it.
	var uid := _import_uid("res://" + dest + ".import")
	if uid != "":
		text += "uid=\"%s\"\n" % uid  # NO_TRANSLATE
	text += "path=\"%s\"\n" % at  # NO_TRANSLATE
	return {"at": at, "bytes": saved, "import": text}


static func _import_uid(import_path: String) -> String:
	if not FileAccess.file_exists(import_path):
		return ""
	var cfg := ConfigFile.new()
	if cfg.parse(FileAccess.get_file_as_string(import_path)) != OK:
		return ""
	var uid: Variant = cfg.get_value("remap", "uid", "")
	return String(uid) if uid is String and String(uid).begins_with("uid://") and not String(uid).contains("\"") else ""


static func _own(node: Node, owner: Node) -> void:
	for child: Node in node.get_children():
		child.owner = owner
		_own(child, owner)


# --------------------------------------------------------------------------
# Files
# --------------------------------------------------------------------------

static func _remap_text(path: String) -> String:
	return "[remap]\n\npath=\"%s\"\n" % path  # NO_TRANSLATE


static func _zip_add(zip: ZIPPacker, at: String, bytes: PackedByteArray) -> void:
	zip.start_file(at)
	zip.write_file(bytes)
	zip.close_file()


## Writes [param files] (path in the pack -> bytes) as a stored zip.
static func _write_zip(path: String, files: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var zip := ZIPPacker.new()
	zip.compression_level = ZIPPacker.COMPRESSION_NONE
	if zip.open(path + ".tmp") != OK:
		return false
	for at: String in files:
		_zip_add(zip, at, files[at])
	zip.close()
	DirAccess.remove_absolute(path)
	return DirAccess.rename_absolute(path + ".tmp", path) == OK


static func _write_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		return {}
	return json.data
