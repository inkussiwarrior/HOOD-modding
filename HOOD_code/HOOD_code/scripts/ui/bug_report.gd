class_name BugReport
extends RefCounted

## What a Report a Bug / Feedback send carries ([BugReportWindow]): the
## endpoint and key from the project settings, the system and session line
## ([method meta]), the tail of the game log and the multipart body.
##
## The contract with the report worker: [code]POST <endpoint>[/code] with
## [constant KEY_HEADER] and a [code]multipart/form-data[/code] body of the text
## fields kind / category / severity / description / meta (JSON) and the file
## parts file0..file4, screenshot and log. It answers
## [code]{"ok":true}[/code] on 200, [code]{"ok":false,"error":"..."}[/code]
## otherwise, 429 when rate limited. Nothing else leaves the game: no Steam
## id, no address, no save data.

const ENDPOINT_SETTING := "hood/feedback/endpoint"
const KEY_SETTING := "hood/feedback/key"
const KEY_HEADER := "X-Hood-Key"  # NO_TRANSLATE
const KINDS: Array[StringName] = [&"bug", &"feedback"]
const CATEGORIES: Array[StringName] = [&"gameplay", &"ui", &"settings", &"performance", &"audio", &"online", &"other"]
## Description: hard cap, and the non-space characters SEND needs.
const MAX_TEXT := 1000
const MIN_TEXT := 10
## Player attachments (the screenshot and the log do not count).
const MAX_FILES := 5
const MAX_FILE_BYTES := 10 * 1024 * 1024
const MAX_LOG_BYTES := 2 * 1024 * 1024
const TIMEOUT_SECONDS := 60.0
## Between successful sends.
const COOLDOWN_SECONDS := 60.0
## Attachable files by extension, with the part's Content-Type.
const MIME := {  # NO_TRANSLATE
	"png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp",
	"gif": "image/gif", "mp4": "video/mp4", "webm": "video/webm", "mov": "video/quicktime",
	"txt": "text/plain", "log": "text/plain",
}

## Tests point the log part at their own file.
static var log_path_override := ""


static func endpoint() -> String:
	return String(ProjectSettings.get_setting(ENDPOINT_SETTING, "")).strip_edges()


static func key() -> String:
	return String(ProjectSettings.get_setting(KEY_SETTING, "")).strip_edges()


## Characters that are not whitespace.
static func meaningful_length(text: String) -> int:
	var n := 0
	for i in text.length():
		var ch := text.unicode_at(i)
		if ch > 32 and ch != 0xA0 and ch != 0x3000:
			n += 1
	return n


static func text_ok(text: String) -> bool:
	return text.length() <= MAX_TEXT and meaningful_length(text) >= MIN_TEXT


static func allowed_file(path: String) -> bool:
	return MIME.has(path.get_extension().to_lower())


static func mime_for(path: String) -> String:
	return String(MIME.get(path.get_extension().to_lower(), "application/octet-stream"))


## "640 KB" / "2.4 MB".
static func size_text(bytes: int) -> String:
	if bytes < 1024 * 1024:
		return "%d KB" % maxi(1, int(ceil(bytes / 1024.0)))
	return "%.1f MB" % (bytes / 1048576.0)


## The game version, as the patch notes and the session browser show it.
static func version() -> String:
	return String(ProjectSettings.get_setting("application/config/version", ""))


## System and session facts sent as the `meta` field. [param fps] is the
## recent average the window measured.
static func meta(fps: float, tree: SceneTree) -> Dictionary:
	var mem := OS.get_memory_info()
	var driver := OS.get_video_adapter_driver_info()
	var gpu := RenderingServer.get_video_adapter_name()
	if gpu.is_empty():
		gpu = DisplayServer.get_name()
	if driver.size() > 1 and not String(driver[1]).is_empty():
		gpu += " (driver %s)" % driver[1]  # NO_TRANSLATE
	var os_name := OS.get_name()
	var os_version := OS.get_version_alias()
	var win_size := DisplayServer.window_get_size()
	var player := UIManager.local_player as Node3D if is_instance_valid(UIManager.local_player) else null
	var at := ""
	if player != null and player.is_inside_tree():
		var p := player.global_position
		at = "%d,%d,%d" % [roundi(p.x), roundi(p.y), roundi(p.z)]
	var world := ""
	if WorldRuntime.current != null and is_instance_valid(WorldRuntime.current):
		world = WorldRuntime.current.scene_file_path.get_file().get_basename()
	var mode := session_mode()
	return {
		"version": version(),
		"os": ("%s %s" % [os_name, os_version]).strip_edges(),
		"cpu": "%s (%d threads)" % [OS.get_processor_name(), OS.get_processor_count()],  # NO_TRANSLATE
		"gpu": gpu,
		"ram_mb": int(int(mem.get("physical", 0)) / 1048576),
		"resolution": "%dx%d" % [win_size.x, win_size.y],
		"window_mode": window_mode_name(DisplayServer.window_get_mode()),
		"locale": TranslationServer.get_locale(),
		"mode": mode,
		"players": 0 if mode == "menu" else maxi(1, Net.player_count()),
		"world": world,
		"position": at,
		"player_name": player_name(),
		"difficulty": "" if mode == "menu" else Difficulty.id_of(GameState.difficulty),
		"fps": snappedf(fps, 0.1),
	}


## solo / host / client, or menu off a session.
static func session_mode() -> String:
	match Net.mode:
		Net.Mode.HOST:
			return "solo" if Net.solo_session else "host"
		Net.Mode.CLIENT:
			return "client"
	return "menu"


## The name the player goes by in game (a session's name for this peer).
static func player_name() -> String:
	var id := Net.local_id()
	if Net.is_online() and Net.peers.has(id):
		return Net.peer_name(id)
	return Net._resolved_player_name()


static func window_mode_name(mode: int) -> String:
	match mode:
		DisplayServer.WINDOW_MODE_FULLSCREEN:
			return "fullscreen"
		DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
			return "exclusive_fullscreen"
		DisplayServer.WINDOW_MODE_MAXIMIZED:
			return "maximized"
		DisplayServer.WINDOW_MODE_MINIMIZED:
			return "minimized"
	return "windowed"


static func log_path() -> String:
	if not log_path_override.is_empty():
		return log_path_override
	return String(ProjectSettings.get_setting("debug/file_logging/log_path", "user://logs/godot.log"))


## The last [param max_bytes] of this run's log, cut to a whole first line.
## Empty when file logging is off.
static func log_tail(max_bytes: int = MAX_LOG_BYTES) -> PackedByteArray:
	var f := FileAccess.open(log_path(), FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var length := f.get_length()
	var from := maxi(0, length - max_bytes)
	f.seek(from)
	var data := f.get_buffer(length - from)
	if from > 0:
		var nl := data.find(10)
		if nl >= 0 and nl + 1 < data.size():
			data = data.slice(nl + 1)
	return data


static func new_boundary() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var tail := ""
	for i in 6:
		tail += "%08x" % rng.randi()
	return "----HoodReport" + tail  # NO_TRANSLATE


## The form body, built by hand. [param fields] are [name, value] pairs;
## [param files] are {name, filename, type, data}.
static func multipart(boundary: String, fields: Array, files: Array) -> PackedByteArray:
	var out := PackedByteArray()
	for f: Array in fields:
		out.append_array(("--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\n\r\n"  # NO_TRANSLATE
			% [boundary, f[0]]).to_utf8_buffer())
		out.append_array(String(f[1]).to_utf8_buffer())
		out.append_array("\r\n".to_utf8_buffer())
	for file: Dictionary in files:
		out.append_array(("--%s\r\nContent-Disposition: form-data; name=\"%s\"; filename=\"%s\"\r\nContent-Type: %s\r\n\r\n"  # NO_TRANSLATE
			% [boundary, file.name, quoted_filename(String(file.filename)), file.type]).to_utf8_buffer())
		out.append_array(file.data as PackedByteArray)
		out.append_array("\r\n".to_utf8_buffer())
	out.append_array(("--%s--\r\n" % boundary).to_utf8_buffer())
	return out


## A filename safe inside the quoted header (as browsers send it).
static func quoted_filename(name: String) -> String:
	return name.replace("\"", "%22").replace("\r", "%0D").replace("\n", "%0A")


## The request headers for [param boundary].
static func headers(boundary: String) -> PackedStringArray:
	return PackedStringArray([
		"%s: %s" % [KEY_HEADER, key()],
		"Content-Type: multipart/form-data; boundary=%s" % boundary,  # NO_TRANSLATE
	])


## True when the worker took it: a 2xx that does not say ok false.
static func accepted(code: int, body: PackedByteArray) -> bool:
	if code < 200 or code >= 300:
		return false
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	return not (data is Dictionary and (data as Dictionary).get("ok", true) == false)
