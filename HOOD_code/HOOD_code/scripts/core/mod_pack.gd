class_name HoodModPack
extends RefCounted

## Reads the file table of a mod's pack (`.zip` or Godot `.pck`) without
## mounting or unpacking it, so [code]HoodModLoader[/code] can check every
## entry (path, type, size) before the engine ever sees the pack.
##
## Zip: the central directory is parsed by hand (names, real sizes, the
## symlink bit), because [ZIPReader] only lists names and reading a file to
## learn its size is how a zip bomb wins. Pck: format versions 2 to 4, plain
## directories only (an encrypted directory, an encrypted file or a patch
## "remove this file" entry refuses the pack).

const REASON_UNREADABLE := "The pack can't be read."
const REASON_ZIP64 := "The zip is too big or uses a format the game does not read."
const REASON_PCK_VERSION := "The .pck is from a Godot version the game does not read."
const REASON_PCK_FLAGS := "The .pck is encrypted or removes files."
## Most entries a pack table may list (the loader's own cap is lower).
const MAX_ENTRIES := 20000

const _ZIP_EOCD := 0x06054b50
const _ZIP_CENTRAL := 0x02014b50
const _PCK_MAGIC := 0x43504447
const _PCK_DIR_ENCRYPTED := 1
const _PCK_REL_FILEBASE := 2
const _PCK_SPARSE := 4


## {ok, error, entries}: one {path, size, link, offset} per file (folders are
## left out; their names are checked through the files under them). Paths are
## as written in the pack, unchecked.
static func list(path: String) -> Dictionary:
	match path.get_extension().to_lower():
		"zip":
			return _list_zip(path)
		"pck":
			return _list_pck(path)
	return {"ok": false, "error": REASON_UNREADABLE, "entries": []}


## The bytes of [param entry] (a row from [method list]); empty when it is
## larger than [param max_bytes] or can't be read. [param reader]: an open
## [ZIPReader] on [param path] to use (many reads from one zip).
static func read(path: String, entry: Dictionary, max_bytes: int, reader: ZIPReader = null) -> PackedByteArray:
	var size := int(entry.get("size", 0))
	if size <= 0 or size > max_bytes:
		return PackedByteArray()
	if path.get_extension().to_lower() == "zip":
		var zip := reader
		if zip == null:
			zip = ZIPReader.new()
			if zip.open(path) != OK:
				return PackedByteArray()
		var data := zip.read_file(String(entry.get("path", "")))
		if reader == null:
			zip.close()
		return data if data.size() <= max_bytes else PackedByteArray()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var at := int(entry.get("offset", -1))
	if at < 0 or at + size > f.get_length():
		return PackedByteArray()
	f.seek(at)
	return f.get_buffer(size)


## The first [param count] bytes of [param entry]. A zip entry has to be
## unpacked whole to see them, so one over [param max_open] bytes answers empty.
static func head(path: String, entry: Dictionary, count: int, max_open: int, reader: ZIPReader = null) -> PackedByteArray:
	var size := int(entry.get("size", 0))
	if size <= 0:
		return PackedByteArray()
	if path.get_extension().to_lower() == "zip":
		return read(path, entry, max_open, reader).slice(0, count)
	var f := FileAccess.open(path, FileAccess.READ)
	var at := int(entry.get("offset", -1))
	if f == null or at < 0 or at + size > f.get_length():
		return PackedByteArray()
	f.seek(at)
	return f.get_buffer(mini(count, size))


## An open reader on a zip for [method read] / [method head] (null for a
## `.pck`, or when it can't be opened). Close it when done.
static func open_zip(path: String) -> ZIPReader:
	if path.get_extension().to_lower() != "zip":
		return null
	var zip := ZIPReader.new()
	return zip if zip.open(path) == OK else null


static func _fail(reason: String) -> Dictionary:
	return {"ok": false, "error": reason, "entries": []}


static func _list_zip(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _fail(REASON_UNREADABLE)
	var length := f.get_length()
	if length < 22:
		return _fail(REASON_UNREADABLE)
	# The end record sits in the last 22 bytes plus a comment of up to 64 KB.
	var tail_size := mini(length, 22 + 65535)
	f.seek(length - tail_size)
	var tail := f.get_buffer(tail_size)
	var at := -1
	for i in range(tail.size() - 22, -1, -1):
		if tail.decode_u32(i) == _ZIP_EOCD:
			at = i
			break
	if at < 0:
		return _fail(REASON_UNREADABLE)
	var count := tail.decode_u16(at + 10)
	var dir_size := tail.decode_u32(at + 12)
	var dir_at := tail.decode_u32(at + 16)
	if count == 0xffff or dir_at == 0xffffffff or dir_size == 0xffffffff:
		return _fail(REASON_ZIP64)
	if dir_at + dir_size > length or count > MAX_ENTRIES:
		return _fail(REASON_UNREADABLE)
	f.seek(dir_at)
	var dir := f.get_buffer(dir_size)
	var entries: Array = []
	var p := 0
	for i in count:
		if p + 46 > dir.size() or dir.decode_u32(p) != _ZIP_CENTRAL:
			return _fail(REASON_UNREADABLE)
		var made_by := dir.decode_u16(p + 4) >> 8
		var real_size := dir.decode_u32(p + 24)
		var name_len := dir.decode_u16(p + 28)
		var extra_len := dir.decode_u16(p + 30)
		var comment_len := dir.decode_u16(p + 32)
		var attrs := dir.decode_u32(p + 38)
		if p + 46 + name_len > dir.size() or real_size == 0xffffffff:
			return _fail(REASON_ZIP64)
		var name := dir.slice(p + 46, p + 46 + name_len).get_string_from_utf8()
		# Unix hosts keep the file mode in the top 16 bits: 0xA000 is a link.
		var link := made_by == 3 and ((attrs >> 16) & 0xf000) == 0xa000
		if name_len == 0 or name == "":
			return _fail(REASON_UNREADABLE)
		if not name.ends_with("/"):
			entries.append({"path": name, "size": real_size, "link": link, "offset": -1})
		elif link:
			entries.append({"path": name.trim_suffix("/"), "size": 0, "link": true, "offset": -1})
		p += 46 + name_len + extra_len + comment_len
	return {"ok": true, "error": "", "entries": entries}


static func _list_pck(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 100:
		return _fail(REASON_UNREADABLE)
	var length := f.get_length()
	if f.get_32() != _PCK_MAGIC:
		return _fail(REASON_UNREADABLE)
	var version := f.get_32()
	if version < 2 or version > 4:
		return _fail(REASON_PCK_VERSION)
	f.get_32()
	f.get_32()
	f.get_32()
	var flags := f.get_32()
	if flags & (_PCK_DIR_ENCRYPTED | _PCK_SPARSE):
		return _fail(REASON_PCK_FLAGS)
	var file_base := f.get_64()
	var dir_at := -1
	if version >= 3:
		dir_at = f.get_64()
	f.seek(f.get_position() + 64)
	if dir_at >= 0:
		if dir_at >= length:
			return _fail(REASON_UNREADABLE)
		f.seek(dir_at)
	var count := f.get_32()
	if count > MAX_ENTRIES:
		return _fail(REASON_UNREADABLE)
	var entries: Array = []
	for i in count:
		var name_len := f.get_32()
		if name_len == 0 or name_len > 4096 or f.get_position() + name_len + 36 > length:
			return _fail(REASON_UNREADABLE)
		var raw := f.get_buffer(name_len)
		var end := raw.find(0)
		var name := (raw.slice(0, end) if end >= 0 else raw).get_string_from_utf8().trim_prefix("res://")
		var offset := f.get_64()
		var size := f.get_64()
		f.seek(f.get_position() + 16)
		var file_flags := f.get_32()
		if file_flags != 0:
			return _fail(REASON_PCK_FLAGS)
		if name == "" or offset < 0 or size < 0 or file_base + offset + size > length:
			return _fail(REASON_UNREADABLE)
		entries.append({"path": name, "size": size, "link": false, "offset": file_base + offset})
	return {"ok": true, "error": "", "entries": entries}
