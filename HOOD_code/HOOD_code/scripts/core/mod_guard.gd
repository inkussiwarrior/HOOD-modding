class_name HoodModGuard
extends RefCounted

## Mod Guard: reads every file of a mod before any of its code, patches or
## packs are used, and says what it found. [code]HoodModLoader[/code] runs it
## on every mod at each scan (cached by the files' stamp) and PUBLISH TO
## WORKSHOP runs it on the folder that is about to go up.
##
## Three answers ([constant VERDICT_OK], [constant VERDICT_ASK], [constant VERDICT_BLOCKED]):
##   - blocked: the mod ships a program or native code (by file type, or by
##     its first bytes whatever its name), or its code names the game's
##     start-up files, the mod loader's own files or the loader's settings.
##     Never loaded; the player can't allow it.
##   - ask: its code can do something a mod normally never needs
##     ([constant PERMISSIONS]): run programs, use the network, reach files
##     outside the game's data, hide or build code, load packs. It stays off
##     until the player allows it, and the answer is kept with [code]hash[/code]
##     (a SHA-256 of all the mod's files): any change asks again.
##   - ok: nothing found.
##
## A filter, not a sandbox: GDScript has none. The rule list follows the
## community HOOD Mod Loader's Mod Guard (MIT, JuCyCaaT), so a mod that is
## stopped there is stopped here. Uses no autoload and no other game script
## than [HoodModPack].

const VERDICT_OK := "ok"
const VERDICT_ASK := "ask"
const VERDICT_BLOCKED := "blocked"

const PERM_PROCESSES := "processes"
const PERM_NETWORK := "network"
const PERM_FILES := "files"
const PERM_HIDDEN := "hidden_code"
const PERM_PACKS := "packs"
const PERM_TAMPER := "tamper"
## A program or native code: not a permission, never allowed.
const PERM_NATIVE := "native"

## What each finding means to the player (the consent prompt and ABOUT THIS MOD).
const PERMISSIONS := {
	PERM_PROCESSES: "Runs programs or opens files and links on your PC",
	PERM_NETWORK: "Connects to the internet or to other computers",
	PERM_FILES: "Reads or writes files outside the game's data folder",
	PERM_HIDDEN: "Hides code or builds it while running",
	PERM_PACKS: "Loads a pack whose content the game can't check",
	PERM_TAMPER: "Touches the game's start-up files or the mod loader's own files",
	PERM_NATIVE: "Holds a program or native code",
}
## The ones a player can allow ([constant VERDICT_ASK]); the other two block the mod.
const ASK_PERMISSIONS: PackedStringArray = [PERM_PROCESSES, PERM_NETWORK, PERM_FILES, PERM_HIDDEN, PERM_PACKS]

## Programs, libraries and scripts for other runtimes. A file of one of these
## types blocks the whole mod.
const NATIVE_EXTENSIONS: PackedStringArray = ["exe", "dll", "so", "dylib", "gdextension", "bat", "cmd", "ps1", "psm1",
	"vbs", "vbe", "js", "jse", "wsf", "wsh", "msi", "msp", "scr", "com", "pif", "jar", "lnk", "hta", "cpl", "reg",
	"sys", "sh", "app", "apk", "py", "pyw", "appref-ms", "cs", "csproj", "sln"]
## Text that can carry code: read line by line.
const CODE_EXTENSIONS: PackedStringArray = ["gd", "tscn", "tres", "json", "cfg"]
## Binary scenes and resources: their embedded script sources are plain text.
const BINARY_EXTENSIONS: PackedStringArray = ["res", "scn"]
const MAX_SCAN_BYTES := 8 * 1024 * 1024
## A binary scene or resource over this is not read: it counts as hidden code.
const MAX_BINARY_BYTES := 2 * 1024 * 1024
## A pack entry larger than this is not opened just to look at its first bytes.
const MAX_HEAD_BYTES := 32 * 1024 * 1024
const MAX_FINDINGS := 200
const HASH_CHUNK := 4 * 1024 * 1024

const TEXT_NATIVE := "program or native code (.%s)"  # NO_TRANSLATE
const TEXT_DISGUISED := "a program named as .%s"  # NO_TRANSLATE
const TEXT_COMPILED := "compiled script that can't be read"  # NO_TRANSLATE
const TEXT_BINARY_BIG := "binary scene too large to read"  # NO_TRANSLATE
const TEXT_NOT_UTF8 := "code that is not valid UTF-8 text"  # NO_TRANSLATE
const TEXT_CHAR_CODES := "builds text from character codes"  # NO_TRANSLATE
const TEXT_IN_STRING := "\"%s\" inside a string"  # NO_TRANSLATE
const TEXT_PACK_INSIDE := "a pack inside the mod"  # NO_TRANSLATE
const TEXT_UNREADABLE := "the pack can't be read"  # NO_TRANSLATE

## [permission, regex], matched on each line of code with its comment removed.
const RULES: Array = [  # NO_TRANSLATE
	[PERM_PROCESSES, "\\bOS\\s*\\.\\s*(execute|execute_with_pipe|create_process|create_instance|kill|shell_open|shell_show_in_file_manager|set_restart_on_exit)\\b"],
	[PERM_NETWORK, "\\b(HTTPRequest|HTTPClient|StreamPeerTCP|StreamPeerTLS|TCPServer|PacketPeerUDP|UDPServer|PacketPeerDTLS|DTLSServer|WebSocketPeer|WebSocketMultiplayerPeer|WebRTC\\w*|ENetConnection|ENetMultiplayerPeer|ENetPacketPeer|JavaScriptBridge)\\b|\\bIP\\s*\\.\\s*resolve_hostname"],
	[PERM_FILES, "\\bOS\\s*\\.\\s*(get_environment|set_environment|unset_environment|has_environment|get_system_dir|get_executable_path|move_to_trash|get_cache_dir|get_config_dir|get_data_dir|get_user_data_dir|read_string_from_stdin|read_buffer_from_stdin)\\b"],
	[PERM_FILES, "[\"'](?:[A-Za-z]:[\\\\/]|\\\\\\\\|~[\\\\/]|/(?:Users|home|etc|usr|var|tmp|private|Library|System|bin|opt|mnt)\\b)"],
	[PERM_FILES, "(?i)%(appdata|localappdata|userprofile|temp|tmp|windir|systemroot|systemdrive|programdata|programfiles|homepath|homedrive|public|comspec|onedrive|username)%|\\$env:|\\.\\.[\\\\/]"],
	[PERM_FILES, "globalize_path\\s*\\(\\s*[\"']res://"],
	[PERM_FILES, "trust\\.json|mod_states\\.json|disabled_patches|hood_modloader/|\\bengine\\.cfg|\\bsettings\\.cfg"],
	[PERM_HIDDEN, "\\bExpression\\b|\\bGDScript\\s*\\.\\s*new\\b|\\.\\s*source_code\\b|\\b(str_to_var|bytes_to_var_with_objects|dict_to_inst|inst_to_dict)\\b|\\ballow_objects\\b|\\bMarshalls\\b|\\bEngine\\s*\\.\\s*get_singleton\\b|\\bClassDB\\s*\\.\\s*(instantiate|class_call_static)\\b"],
	[PERM_HIDDEN, "\\bload\\s*\\(\\s*[\"']user://[^\"']*\\.(gd|gdc|tscn|scn|tres|res)\\b"],
	[PERM_PACKS, "\\b(load_resource_pack|mount_pack|PCKPacker|ZIPPacker)\\b"],
	# Writes the game's own project settings (project.godot / override.cfg).
	[PERM_TAMPER, "\\bProjectSettings\\s*\\.\\s*save\\s*\\(\\s*\\)"],
]
## The game's start-up files, the loader's own files and its settings. Naming
## one is not tampering by itself (a warning text, a read, a mod made for the
## community loader that talks about its override.cfg): only a line that also
## writes, renames, removes or takes over a file ([constant WRITE_CALLS])
## blocks the mod. A name elsewhere in a mod that writes files somewhere is an
## ask-finding ([constant PERM_FILES], [constant TEXT_NAMES]); in a mod that
## writes no file at all it is nothing.
const PROTECTED_NAMES := "override\\.cfg|project\\.godot|project\\.binary|extension_list\\.cfg|\\bmods\\.cfg|\\bmod_cache\\b|mods_booting|mod_blocklist|scripts/autoload/mod_loader|scripts/core/(hood_mods|mod_pack|mod_workshop|mod_guard|mod_patcher)|menu_mods_window|scripts/modding/"  # NO_TRANSLATE
## Calls that write, rename, remove or take over a file.
const WRITE_CALLS := "\\bFileAccess\\s*\\.\\s*open\\w*\\s*\\([^\\n]*\\b(WRITE|READ_WRITE|WRITE_READ)\\b|\\.\\s*store_\\w+\\s*\\(|\\b(remove_absolute|rename_absolute|copy_absolute|move_to_trash|take_over_path)\\b|\\.\\s*(remove|rename|copy|save|save_custom|save_png|save_jpg|save_webp|save_exr|save_to_file|save_encrypted\\w*)\\s*\\(|\\bResourceSaver\\b|\\b(ZIPPacker|PCKPacker)\\b"  # NO_TRANSLATE
const TEXT_NAMES := "names %s in a mod that writes files"  # NO_TRANSLATE
## Rule changes make cached scan results stale ([code]HoodModLoader[/code]'s scan cache).
const RULES_VERSION := 2
## Internal markers, resolved by [method _result] and never returned.
const _MENTION := "_mention"
const _WRITES := "_writes"
## Names that must not show up inside a string (a call hidden as text, also
## split across strings: [code]call("exe" + "cute")[/code]).
const HIDDEN_NAMES: PackedStringArray = ["execute", "create_process", "create_instance", "shell_open",  # NO_TRANSLATE
	"execute_with_pipe", "get_environment", "HTTPRequest", "HTTPClient", "StreamPeerTCP", "PacketPeerUDP",
	"WebSocketPeer", "load_resource_pack", "move_to_trash", "Expression", "GDScript", "source_code", "get_singleton",
	"str_to_var", "bytes_to_var"]

static var _regexes := {}


## Scans the files [param rels] (relative paths) of the folder [param dir].
## [param declared]: the mod.json `permissions`. Returns {verdict, findings,
## perms, undeclared, hash}: each finding is {perm, file, line, text, declared}
## (line 0 = the whole file).
static func scan_dir(dir: String, rels: PackedStringArray, declared: Array) -> Dictionary:
	var findings: Array = []
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	var sorted := Array(rels)
	sorted.sort()
	for rel: String in sorted:
		var at := dir.path_join(rel)
		var f := FileAccess.open(at, FileAccess.READ)
		hc.update(rel.to_utf8_buffer())
		if f == null:
			continue
		var size := f.get_length()
		var head := f.get_buffer(mini(size, 8))
		hc.update(head)
		var want := _wants_text(rel) and size <= MAX_SCAN_BYTES
		var body := head
		while f.get_position() < size:
			var chunk := f.get_buffer(mini(size - f.get_position(), HASH_CHUNK))
			if chunk.is_empty():
				break
			hc.update(chunk)
			if want:
				body.append_array(chunk)
		_scan_file(rel, size, head, body if want else PackedByteArray(), findings)
	return _result(findings, declared, hc.finish().hex_encode())


## Scans a `.zip` or `.pck` through its file table, without mounting it.
## [param entries]: [method HoodModPack.list] rows (listed here when empty).
static func scan_pack(path: String, declared: Array, entries: Array = []) -> Dictionary:
	var findings: Array = []
	if entries.is_empty():
		var table := HoodModPack.list(path)
		if not bool(table["ok"]):
			findings.append({"perm": PERM_PACKS, "file": path.get_file(), "line": 0, "text": TEXT_UNREADABLE})
			return _result(findings, declared, file_hash(path))
		entries = table["entries"]
	var zip := HoodModPack.open_zip(path)
	for entry: Dictionary in entries:
		var rel := String(entry["path"])
		var size := int(entry["size"])
		var want := _wants_text(rel) and size <= MAX_SCAN_BYTES
		var body := HoodModPack.read(path, entry, MAX_SCAN_BYTES, zip) if want else PackedByteArray()
		var head := body.slice(0, 8) if want else HoodModPack.head(path, entry, 8, MAX_HEAD_BYTES, zip)
		_scan_file(rel, size, head, body, findings)
	if zip != null:
		zip.close()
	return _result(findings, declared, file_hash(path))


## The same scan on text that is not in a file yet (tests, the publish card).
static func scan_text(rel: String, text: String, declared: Array = []) -> Dictionary:
	var findings: Array = []
	var bytes := text.to_utf8_buffer()
	_scan_file(rel, bytes.size(), bytes.slice(0, 8), bytes, findings)
	return _result(findings, declared, "")


## SHA-256 of one file, read in chunks ("" when it can't be opened).
static func file_hash(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	while f.get_position() < f.get_length():
		var chunk := f.get_buffer(mini(f.get_length() - f.get_position(), HASH_CHUNK))
		if chunk.is_empty():
			break
		hc.update(chunk)
	return hc.finish().hex_encode()


## [param perm] in words ([constant PERMISSIONS]; the name itself when unknown).
static func permission_text(perm: String) -> String:
	return String(PERMISSIONS.get(perm, perm))


## The first bytes of a program: a Windows / Linux / macOS executable or a
## shell script, whatever the file is called.
static func is_program(head: PackedByteArray) -> bool:
	if head.size() < 2:
		return false
	if head[0] == 0x4d and head[1] == 0x5a:
		return true
	if head[0] == 0x23 and head[1] == 0x21:
		return true
	if head.size() < 4:
		return false
	var magic := (head[0] << 24) | (head[1] << 16) | (head[2] << 8) | head[3]
	return magic in [0x7f454c46, 0xcffaedfe, 0xcefaedfe, 0xfeedfacf, 0xfeedface, 0xcafebabe]


# --------------------------------------------------------------------------
# One file
# --------------------------------------------------------------------------

static func _wants_text(rel: String) -> bool:
	var ext := rel.get_extension().to_lower()
	if ext == "json" and rel.get_base_dir().get_file() == "lang":
		return false
	return CODE_EXTENSIONS.has(ext) or BINARY_EXTENSIONS.has(ext)


static func _scan_file(rel: String, size: int, head: PackedByteArray, body: PackedByteArray, findings: Array) -> void:
	var ext := rel.get_extension().to_lower()
	if NATIVE_EXTENSIONS.has(ext):
		_add(findings, PERM_NATIVE, rel, 0, TEXT_NATIVE % ext)
		return
	if is_program(head):
		_add(findings, PERM_NATIVE, rel, 0, TEXT_DISGUISED % ext)
		return
	if ext == "pck" or ext == "zip":
		_add(findings, PERM_PACKS, rel, 0, TEXT_PACK_INSIDE)
		return
	if ext == "gdc":
		_add(findings, PERM_HIDDEN, rel, 0, TEXT_COMPILED)
		return
	if not _wants_text(rel):
		return
	if size > MAX_SCAN_BYTES:
		if BINARY_EXTENSIONS.has(ext) or ext == "gd":
			_add(findings, PERM_HIDDEN, rel, 0, TEXT_BINARY_BIG)
		return
	if BINARY_EXTENSIONS.has(ext):
		if size > MAX_BINARY_BYTES:
			_add(findings, PERM_HIDDEN, rel, 0, TEXT_BINARY_BIG)
		else:
			_scan_code(rel, _printable(body), findings, false)
		return
	if not _valid_utf8(body):
		_add(findings, PERM_HIDDEN, rel, 0, TEXT_NOT_UTF8)
		_scan_code(rel, _printable(body), findings, false)
		return
	var text := body.get_string_from_utf8()
	match ext:
		"json":
			_scan_json(rel, text, findings)
		"tscn", "tres":
			# Built-in scripts sit in a quoted string: read them as the code they are.
			_scan_code(rel, text.replace("\\\"", "\""), findings, true)
		_:
			_scan_code(rel, text, findings, true)


## A JSON file's strings are read as code (patches carry GDScript). In a
## mod.json only `patches` is: its name and description are text the game shows.
static func _scan_json(rel: String, text: String, findings: Array) -> void:
	var json := JSON.new()
	if json.parse(text) != OK:
		_scan_code(rel, text, findings, true)
		return
	var data: Variant = json.data
	if rel.get_file() == "mod.json" and data is Dictionary:
		data = (data as Dictionary).get("patches", [])
	# A patch is a write of the script it names.
	if data is Array:
		for patch: Variant in data:
			if patch is Dictionary and (patch as Dictionary).get("script") is String:
				var named := _regex(PROTECTED_NAMES).search(String(patch["script"]))
				if named != null:
					_add(findings, PERM_TAMPER, rel, 0, String(patch["script"]).substr(0, 80))
	var parts := PackedStringArray()
	_collect_strings(data, parts, 0)
	var found: Array = []
	_scan_code(rel, "\n".join(parts), found, true)
	var raw_lines := text.split("\n")
	for f: Dictionary in found:
		f["line"] = 0
		var needle := String(f["text"])
		for i in raw_lines.size():
			if raw_lines[i].contains(needle):
				f["line"] = i + 1
				break
		if findings.size() < MAX_FINDINGS:
			findings.append(f)


static func _collect_strings(value: Variant, out: PackedStringArray, depth: int) -> void:
	if depth > 16:
		return
	if value is String:
		out.append(value)
	elif value is Array:
		for item: Variant in value:
			_collect_strings(item, out, depth + 1)
	elif value is Dictionary:
		for key: Variant in value:
			_collect_strings(key, out, depth + 1)
			_collect_strings((value as Dictionary)[key], out, depth + 1)


## Bytes as text with everything that is not printable ASCII turned into a
## line break (binary scenes; text in an unknown encoding).
static func _printable(bytes: PackedByteArray) -> String:
	var copy := bytes.duplicate()
	for i in copy.size():
		var c := copy[i]
		if c < 32 or c > 126:
			copy[i] = 10
	return copy.get_string_from_ascii()


static func _valid_utf8(bytes: PackedByteArray) -> bool:
	# A NUL or a UTF-16 mark means it is not the plain text code is written in.
	if bytes.has(0):
		return false
	if bytes.size() >= 2 and ((bytes[0] == 0xff and bytes[1] == 0xfe) or (bytes[0] == 0xfe and bytes[1] == 0xff)):
		return false
	var text := bytes.get_string_from_utf8()
	return text.to_utf8_buffer().size() == bytes.size() or (bytes.size() >= 3 and bytes[0] == 0xef and bytes[1] == 0xbb
		and bytes[2] == 0xbf and text.to_utf8_buffer().size() == bytes.size() - 3)


static func _regex(pattern: String) -> RegEx:
	if not _regexes.has(pattern):
		_regexes[pattern] = RegEx.create_from_string(pattern)
	return _regexes[pattern]


static func _add(findings: Array, perm: String, rel: String, line: int, text: String) -> void:
	if findings.size() < MAX_FINDINGS:
		findings.append({"perm": perm, "file": rel, "line": line, "text": text})


## [param strip]: the text is GDScript-like, so `#` starts a comment.
static func _scan_code(rel: String, text: String, findings: Array, strip: bool) -> void:
	var lines := text.split("\n")
	var seen := {}
	var glue := _regex("[\"']\\s*\\+\\s*[\"']")
	var literal := _regex("\"((?:[^\"\\\\]|\\\\.)*)\"|'((?:[^'\\\\]|\\\\.)*)'")
	var protected := _regex(PROTECTED_NAMES)
	var writes := _regex(WRITE_CALLS)
	var wrote := false
	for i in lines.size():
		var code := _strip_comment(lines[i]) if strip else lines[i]
		if code.strip_edges() == "":
			continue
		var writes_here := writes.search(code) != null
		if writes_here and not wrote:
			wrote = true
			_add(findings, _WRITES, rel, i + 1, "")
		var named := protected.search(code)
		if named != null and not seen.has("name|" + named.get_string()):
			seen["name|" + named.get_string()] = true
			_add(findings, PERM_TAMPER if writes_here else _MENTION, rel, i + 1, named.get_string())
		for rule: Array in RULES:
			var m := _regex(String(rule[1])).search(code)
			if m == null:
				continue
			var key := "%s|%s" % [rule[0], m.get_string()]
			if seen.has(key):
				continue
			seen[key] = true
			_add(findings, String(rule[0]), rel, i + 1, m.get_string().strip_edges().substr(0, 80))
		if not code.contains("\"") and not code.contains("'"):
			continue
		# "exe" + "cute": glue the pieces, then look inside every string.
		var glued := glue.sub(code, "", true)
		for sm: RegExMatch in literal.search_all(glued):
			var inside := sm.get_string(1) + sm.get_string(2)
			for hidden: String in HIDDEN_NAMES:
				if inside.contains(hidden) and not seen.has("hidden|" + hidden):
					seen["hidden|" + hidden] = true
					_add(findings, PERM_HIDDEN, rel, i + 1, TEXT_IN_STRING % hidden)
	if text.count("char(") + text.count("String.chr(") > 12 or text.count("get_string_from_utf8") \
			+ text.count("get_string_from_ascii") > 4:
		_add(findings, PERM_HIDDEN, rel, 0, TEXT_CHAR_CODES)


static func _strip_comment(line: String) -> String:
	var quote := ""
	var i := 0
	while i < line.length():
		var c := line[i]
		if quote != "":
			if c == "\\":
				i += 2
				continue
			if c == quote:
				quote = ""
		elif c == "\"" or c == "'":
			quote = c
		elif c == "#":
			return line.substr(0, i)
		i += 1
	return line


static func _result(found: Array, declared: Array, content_hash: String) -> Dictionary:
	# A protected name: nothing when the mod writes no file, else an ask-finding.
	var mod_writes := found.any(func(f: Dictionary) -> bool: return String(f["perm"]) == _WRITES)
	var findings: Array = []
	for f: Dictionary in found:
		match String(f["perm"]):
			_WRITES:
				continue
			_MENTION:
				if not mod_writes:
					continue
				f["perm"] = PERM_FILES
				f["text"] = TEXT_NAMES % String(f["text"])
		findings.append(f)
	var perms: Array = []
	var blocked := false
	for f: Dictionary in findings:
		var perm := String(f["perm"])
		f["declared"] = declared.has(perm)
		if not ASK_PERMISSIONS.has(perm):
			blocked = true
		elif not perms.has(perm):
			perms.append(perm)
	var undeclared: Array = []
	for perm: String in perms:
		if not declared.has(perm):
			undeclared.append(perm)
	return {"verdict": VERDICT_BLOCKED if blocked else (VERDICT_ASK if not perms.is_empty() else VERDICT_OK), "findings": findings,
		"perms": perms, "undeclared": undeclared, "hash": content_hash}
