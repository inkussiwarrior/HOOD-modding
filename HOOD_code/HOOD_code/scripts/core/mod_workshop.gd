class_name HoodWorkshop
extends RefCounted

## Steam Workshop for mods ([code]HoodModLoader.workshop[/code]): what the
## player subscribed to and where Steam installed it, downloads and their
## progress, item details for the "This lobby needs mods" window, and
## publishing a local mod. Without Steam every call answers "nothing" and the
## Mods window hides its Workshop parts.
##
## Rules it keeps (Steam's Workshop security practices):
##   - items are only read from the folder [code]getItemInstallInfo[/code]
##     names, and only for ids in [code]getSubscribedItems[/code]; nothing is
##     ever copied out of or written into a Workshop folder or the game folder;
##   - a mod is published as one checked pack: [method stage] re-runs the
##     loader's file checks ([code]HoodModLoader.check_tree[/code]) and the
##     Mod Guard scan and writes `mod.json` + `<id>.zip` to
##     [constant STAGE_DIR], which is what Steam uploads;
##   - the one file the publish tool writes outside user:// is the author's
##     own `mod.json` (its `workshop_id` and the ticked content `tags`);
##   - every URL opened here is built from a number (the app id or a Workshop
##     id) on steamcommunity.com, never from text a mod or a host supplied;
##   - nothing subscribes or downloads without the player's click, except
##     items the player already subscribed to in Steam.

## The list of subscribed items or a download changed.
signal items_changed
## A [method request_details] answer arrived ([method details]).
signal details_changed
## Publishing moved on: [param stage] is one of the STAGE_* texts.
signal publish_progress(stage: String)
## Publishing ended. [param needs_legal]: the author has to accept the Steam
## Workshop legal agreement before the item shows.
signal publish_done(ok: bool, text: String, workshop_id: int, needs_legal: bool)

const STAGE_DIR := "user://mod_publish"
const VISIBILITIES: PackedStringArray = ["public", "friends", "private", "unlisted"]
const TAG_CLIENT := "Client"  # NO_TRANSLATE
const TAG_GAMEPLAY := "Gameplay"  # NO_TRANSLATE
const TAG_SCRIPTS := "Scripts"  # NO_TRANSLATE
## Set by the game on a mod that patches game scripts or replaces scripts or
## scenes, so THIS LOBBY NEEDS MODS can say so before it is downloaded.
const TAG_PATCHES := "Patches"  # NO_TRANSLATE
## What a mod holds, picked by its author on PUBLISH TO WORKSHOP (any number)
## and kept as `tags` in its mod.json. Sent to Steam exactly as written (the
## same names are set up as Workshop tags on Steamworks); the chips show them
## translated. The kind and Scripts tags above are set by the game, never here.
const CONTENT_TAGS: PackedStringArray = ["UI", "Items", "Weapons", "Vehicles", "Characters", "Clothing",
	"World", "Audio", "Visuals", "Quality of Life", "Translations"]
const TITLE_MAX := 128
const DESCRIPTION_MAX := 8000
const NOTE_MAX := 1000

const STAGE_CHECK := "Checking the mod..."
const STAGE_CREATE := "Creating the Workshop item..."
const STAGE_UPLOAD := "Uploading..."
const DONE_OK := "Uploaded. It is waiting for approval from the HOOD team before other players can see it."
const ERROR_NO_STEAM := "Steam is not running."
const ERROR_BUSY := "Another upload is still running."
const ERROR_NOT_FOLDER := "Only a mod in a folder on this PC can be published."
const ERROR_PREVIEW_BIG := "The preview image is over 1 MB."
const ERROR_PREVIEW_TYPE := "The preview must be a .png or .jpg file inside the mod folder."
const ERROR_TITLE := "Give the mod a title."
const ERROR_STAGE := "The mod could not be packed for upload."
const ERROR_ACCESS := "Steam refused: the Workshop is not open for HOOD yet, or this account may not publish."
const ERROR_BANNED := "Steam refused: this account is banned from the Workshop."
const ERROR_TIMEOUT := "Steam did not answer in time. Try again."
const ERROR_NOT_LOGGED := "Steam is not signed in."
const ERROR_OFFLINE := "Steam can't reach its servers right now. Try again later."
const ERROR_NOT_FOUND := "Steam can't find this Workshop item. Was it deleted? Remove \"workshop_id\" from mod.json to publish it as a new one."
const ERROR_LIMIT := "Steam refused: the upload is over a Workshop limit (size, or the preview image)."
const ERROR_LOCKED := "Steam is still busy with the last upload of this item. Try again in a minute."
const ERROR_DUPLICATE := "Steam refused: an item with this name already exists."
const ERROR_DISK := "Not enough free disk space."
const ERROR_CODE := "Steam refused the upload (code %d)."

## Tests and tools ([code]--smoke-test[/code], [code]--no-workshop[/code],
## set by the loader at boot): the real Workshop is never used, whatever Steam
## is running: no subscriptions are read, nothing is subscribed, downloaded,
## published or opened. Fakes that override [method available] still work.
static var offline := false

var _bound := false
var _loader: Node
var _details := {}
var _queries := {}
## The upload in flight: {row, title, description, preview, visibility, note, handle}.
var _job := {}


## Steam is there and signed in.
func available() -> bool:
	return not offline and ClassDB.class_exists(&"Steam") and Steam.isSteamRunning() and Steam.loggedOn()


## Listens to Steam and starts the downloads of subscribed items that are
## not installed yet (the loader calls this once it is in the tree).
func bind(loader: Node) -> void:
	_loader = loader
	if _bound or offline or not ClassDB.class_exists(&"Steam"):
		return
	_bound = true
	Steam.item_installed.connect(_on_item_installed)
	Steam.item_downloaded.connect(_on_item_downloaded)
	Steam.item_created.connect(_on_item_created)
	Steam.item_updated.connect(_on_item_updated)
	Steam.ugc_query_completed.connect(_on_query_completed)
	if Steam.has_signal(&"subscribe_item"):
		Steam.subscribe_item.connect(_on_subscribed)
		Steam.unsubscribe_item.connect(_on_unsubscribed)
	start_downloads()


## Lets go of Steam's signals (the loader calls this as it leaves the tree:
## Steam outlives every script at shutdown).
func unbind() -> void:
	if not _bound or not ClassDB.class_exists(&"Steam"):
		return
	_bound = false
	for pair: Array in [[&"item_installed", _on_item_installed], [&"item_downloaded", _on_item_downloaded],
			[&"item_created", _on_item_created], [&"item_updated", _on_item_updated],
			[&"ugc_query_completed", _on_query_completed], [&"subscribe_item", _on_subscribed],
			[&"unsubscribe_item", _on_unsubscribed]]:
		if Steam.has_signal(pair[0]) and Steam.is_connected(pair[0], pair[1]):
			Steam.disconnect(pair[0], pair[1])


func app_id() -> int:
	return int(ProjectSettings.get_setting("steam/initialization/app_data/app_id", 0))


# --------------------------------------------------------------------------
# Subscribed items
# --------------------------------------------------------------------------

## Every subscribed item: {id, installed, downloading, needs_update, folder}.
func subscribed() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not available():
		return out
	for value: Variant in Steam.getSubscribedItems():
		var id := int(value)
		if id <= 0:
			continue
		var state := int(Steam.getItemState(id))
		var row := {"id": id, "installed": state & Steam.ITEM_STATE_INSTALLED != 0,
			"downloading": state & (Steam.ITEM_STATE_DOWNLOADING | Steam.ITEM_STATE_DOWNLOAD_PENDING) != 0,
			"needs_update": state & Steam.ITEM_STATE_NEEDS_UPDATE != 0, "folder": ""}
		if bool(row["installed"]):
			var info: Dictionary = Steam.getItemInstallInfo(id)
			row["folder"] = String(info.get("folder", "")).replace("\\", "/")
		out.append(row)
	return out


## The installed ones, as mod sources: {id, folder}.
func installed_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Dictionary in subscribed():
		if bool(row["installed"]) and String(row["folder"]) != "" and DirAccess.dir_exists_absolute(String(row["folder"])):
			out.append({"id": row["id"], "folder": row["folder"]})
	return out


func is_subscribed(id: int) -> bool:
	return available() and id > 0 and int(Steam.getItemState(id)) & Steam.ITEM_STATE_SUBSCRIBED != 0


func is_installed(id: int) -> bool:
	return available() and id > 0 and int(Steam.getItemState(id)) & Steam.ITEM_STATE_INSTALLED != 0 \
		and int(Steam.getItemState(id)) & Steam.ITEM_STATE_NEEDS_UPDATE == 0


## Asks Steam to fetch every subscribed item that is missing or out of date.
func start_downloads() -> void:
	for row: Dictionary in subscribed():
		if not bool(row["installed"]) or bool(row["needs_update"]):
			Steam.downloadItem(int(row["id"]), false)


## 0..1 while [param id] downloads, 1 once installed, -1 when nothing is known.
func progress(id: int) -> float:
	if not available() or id <= 0:
		return -1.0
	if is_installed(id):
		return 1.0
	var info: Dictionary = Steam.getItemDownloadInfo(id)
	var total := float(info.get("total", 0))
	if total <= 0.0:
		return 0.0 if is_subscribed(id) else -1.0
	return clampf(float(info.get("downloaded", 0)) / total, 0.0, 1.0)


## The player's click: subscribe and download now.
func subscribe(id: int) -> bool:
	if not available() or id <= 0:
		return false
	Steam.subscribeItem(id)
	Steam.downloadItem(id, true)
	return true


func unsubscribe(id: int) -> bool:
	if not available() or id <= 0:
		return false
	Steam.unsubscribeItem(id)
	return true


func _on_subscribed(_result: int, file: int) -> void:
	_queue(file)


func _on_unsubscribed(_result: int, _file: int) -> void:
	items_changed.emit()


## GodotSteam declares two arguments but emits four (app, file, legacy
## content, manifest id): the extra ones are taken and ignored.
func _on_item_installed(app: int, file: int, _legacy: Variant = null, _manifest: Variant = null) -> void:
	if app == app_id():
		_queue(file)


func _on_item_downloaded(_result: int, file: int, app: int) -> void:
	if app == app_id():
		_queue(file)


## Steam's callbacks can come in the middle of the world: the item is only
## queued with the loader (its `queue_item`), which looks at it again when the
## Mods window opens or the title screen shows, never with a full scan here.
func _queue(file: int) -> void:
	if _loader != null and is_instance_valid(_loader):
		if _loader.has_method(&"queue_item"):
			_loader.call(&"queue_item", file)
		else:
			_loader.call(&"refresh")
	items_changed.emit()


# --------------------------------------------------------------------------
# Item details (from Steam, never from a host)
# --------------------------------------------------------------------------

## Asks Steam for the title, author and tags of these items.
## [signal details_changed] says when [method details] knows more.
func request_details(ids: Array) -> void:
	var ask: Array = []
	for value: Variant in ids:
		if int(value) > 0 and not _details.has(int(value)) and not ask.has(int(value)):
			ask.append(int(value))
	if ask.is_empty() or not available():
		return
	var handle := int(Steam.createQueryUGCDetailsRequest(ask.slice(0, 50)))
	if handle == 0:
		return
	_queries[handle] = ask.slice(0, 50)
	Steam.sendQueryUGCRequest(handle)


## What Steam said about an item: {title, author, tags, runs_code}, or {} so
## far. `runs_code` is true unless the item is tagged without "Scripts" (an
## item with no tags counts as code). {unavailable = true} when Steam does
## not show the item to this player: still waiting for the HOOD team's
## approval, hidden, removed, or the query failed.
func details(id: int) -> Dictionary:
	return _details.get(id, {})


func unavailable(id: int) -> bool:
	return bool((_details.get(id, {}) as Dictionary).get("unavailable", false))


func _on_query_completed(handle: int, result: int, returned: int, _total: int, _cached: bool, _cursor: String) -> void:
	if not _queries.has(handle):
		return
	var asked: Array = _queries[handle]
	_queries.erase(handle)
	if result == Steam.RESULT_OK:
		for i in returned:
			var row: Dictionary = Steam.getQueryUGCResult(handle, i)
			var id := int(row.get("file_id", 0))
			if id <= 0 or int(row.get("result", Steam.RESULT_OK)) != Steam.RESULT_OK:
				continue
			var tags := PackedStringArray()
			for t in int(Steam.getQueryUGCNumTags(handle, i)):
				tags.append(HoodMods.plain_text(String(Steam.getQueryUGCTag(handle, i, t))).substr(0, 32))
			var owner := int(row.get("steam_id_owner", 0))
			_details[id] = {"title": HoodMods.plain_text(String(row.get("title", ""))).substr(0, TITLE_MAX),
				"author": HoodMods.plain_text(String(Steam.getFriendPersonaName(owner))).substr(0, 64) if owner != 0 else "",
				"tags": tags, "runs_code": tags.is_empty() or tags.has(TAG_SCRIPTS),
				"patches": tags.has(TAG_PATCHES)}
	# Asked for and not answered: not there for this player.
	for id: int in asked:
		if not _details.has(id):
			_details[id] = {"unavailable": true}
	Steam.releaseQueryUGCRequest(handle)
	details_changed.emit()


# --------------------------------------------------------------------------
# Overlay pages (numbers only)
# --------------------------------------------------------------------------

static func workshop_url(app: int) -> String:
	return "https://steamcommunity.com/app/%d/workshop/" % app


## The item's own page: details, comments and Steam's Report button.
static func item_url(id: int) -> String:
	return "https://steamcommunity.com/sharedfiles/filedetails/?id=%d" % id


static func legal_url() -> String:
	return "https://steamcommunity.com/sharedfiles/workshoplegalagreement"


func open_workshop() -> bool:
	return _open(workshop_url(app_id()))


func open_item(id: int) -> bool:
	return id > 0 and _open(item_url(id))


func open_legal() -> bool:
	return _open(legal_url())


func _open(url: String) -> bool:
	if not available():
		return false
	Steam.activateGameOverlayToWebPage(url)
	return true


# --------------------------------------------------------------------------
# Publishing
# --------------------------------------------------------------------------

## What Steam's result code means to the player ("" for OK).
static func result_text(result: int) -> String:
	match result:
		1:
			return ""
		15, 24:
			return ERROR_ACCESS
		17:
			return ERROR_BANNED
		16:
			return ERROR_TIMEOUT
		21:
			return ERROR_NOT_LOGGED
		3, 20:
			return ERROR_OFFLINE
		9:
			return ERROR_NOT_FOUND
		25:
			return ERROR_LIMIT
		33, 10:
			return ERROR_LOCKED
		14:
			return ERROR_DUPLICATE
		54:
			return ERROR_DISK
	return ERROR_CODE % result


## The item's tags: its kind, plus "Scripts" when it runs code and "Patches"
## when it patches the game or replaces scripts or scenes, then the
## known [constant CONTENT_TAGS] among [param picked] (each once, in list
## order; anything else is dropped).
static func tags_for(kind: String, runs_code: bool, picked: Variant = [], patches: bool = false) -> Array:
	var out: Array = [TAG_GAMEPLAY if kind == HoodMods.KIND_GAMEPLAY else TAG_CLIENT]
	if runs_code:
		out.append(TAG_SCRIPTS)
	if patches:
		out.append(TAG_PATCHES)
	out.append_array(known_tags(picked))
	return out


## The [constant CONTENT_TAGS] that [param values] (an Array or
## PackedStringArray; anything else counts as none) names, each once, in list
## order. Exact match only: what is sent to Steam must be one of its tags.
static func known_tags(values: Variant) -> Array:
	var out: Array = []
	if not (values is Array or values is PackedStringArray):
		return out
	for tag: String in CONTENT_TAGS:
		for value: Variant in values:
			if value is String and String(value) == tag:
				out.append(tag)
				break
	return out


## Steam's visibility number for "public" / "friends" / "private" / "unlisted".
static func visibility_value(name: String) -> int:
	return maxi(VISIBILITIES.find(name), 0)


## Why [param path] can't be the preview image ("" = fine, or no preview).
## It has to be a picture inside the mod's own folder, 1 MB at most.
static func preview_problem(mod_dir: String, path: String) -> String:
	if path == "":
		return ""
	var clean := path.replace("\\", "/")
	var rel := clean.trim_prefix(mod_dir.replace("\\", "/").trim_suffix("/") + "/")
	if rel == clean or HoodMods.safe_rel(rel) == "" or not rel.get_extension().to_lower() in ["png", "jpg", "jpeg"] \
			or not FileAccess.file_exists(clean):
		return ERROR_PREVIEW_TYPE
	var f := FileAccess.open(clean, FileAccess.READ)
	if f == null or f.get_length() > 1024 * 1024:
		return ERROR_PREVIEW_BIG
	return ""


## The mod's `preview.png` when it has one ("" otherwise).
static func default_preview(mod_dir: String) -> String:
	var at := mod_dir.path_join("preview.png")
	return at if FileAccess.file_exists(at) else ""


## Packs the mod folder [param dir] for upload: the loader's checks again
## (paths, links, limits, refused files, the manifest) and the Mod Guard scan
## a player's game will run, then `mod.json` (copied as it is, every field
## kept) and one `<id>.zip` in a fresh folder under [constant STAGE_DIR]. The
## zip holds every file of the mod under mods/<id>/ (scripts, patches.json,
## the files patches name, lang/), and the files under `replace/` at the game
## paths they stand for. Returns {error, folder, runs_code, net_code,
## manifest, guard, patches, replaces, replaces_code}: `manifest` with the kind the game will
## count it as (network code, patches or replaced scripts / scenes make it
## gameplay), `runs_code` also true for a mod that patches or replaces code,
## `guard` the [HoodModGuard] result (a blocked mod is not staged).
static func stage(dir: String, loader_script: GDScript) -> Dictionary:
	var out := {"error": "", "folder": "", "runs_code": false, "net_code": false, "manifest": {},
		"guard": {"verdict": HoodModGuard.VERDICT_OK, "findings": [], "perms": [], "undeclared": []}, "patches": false, "replaces": 0,
		"replaces_code": false}
	var tree: Dictionary = loader_script.call(&"check_tree", dir)
	if String(tree["error"]) != "":
		out["error"] = tree["error"]
		return out
	if String(tree["pack"]) != "":
		out["error"] = ERROR_NOT_FOLDER
		return out
	var manifest_path := dir.path_join(HoodMods.MANIFEST)
	var parsed := HoodMods.read_manifest(FileAccess.get_file_as_string(manifest_path))
	if not bool(parsed["ok"]):
		out["error"] = parsed["error"]
		return out
	var manifest: Dictionary = parsed["manifest"]
	out["manifest"] = manifest
	var id := String(manifest["id"])
	var guard := HoodModGuard.scan_dir(dir, tree["files"], manifest["permissions"])
	out["guard"] = guard
	if String(guard["verdict"]) == HoodModGuard.VERDICT_BLOCKED:
		out["error"] = String(loader_script.get(&"REASON_GUARD")) % String(loader_script.call(&"_first_block", guard))
		return out
	var folder := ProjectSettings.globalize_path(STAGE_DIR).path_join(id)
	DirAccess.make_dir_recursive_absolute(folder)
	for old: String in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(old))
	var zip := ZIPPacker.new()
	if zip.open(folder.path_join(id + ".zip")) != OK:
		out["error"] = ERROR_STAGE
		return out
	var flags := {"code": false, "net": false, "api": false}
	var replaces_code := false
	var replace_prefix := HoodMods.REPLACE_DIR + "/"
	for rel: String in tree["files"]:
		var bytes := FileAccess.get_file_as_bytes(dir.path_join(rel))
		loader_script.call(&"_entry_flags", rel, func() -> PackedByteArray: return bytes, bytes.size(), flags)
		if rel.begins_with(replace_prefix):
			var dest := rel.trim_prefix(replace_prefix)
			out["replaces"] = int(out["replaces"]) + 1
			replaces_code = replaces_code or (loader_script.get(&"CODE_EXTENSIONS") as PackedStringArray).has(
				dest.trim_suffix(".remap").get_extension().to_lower()) or dest.begins_with(".godot/exported/")
			zip.start_file(dest)
		else:
			zip.start_file("mods/%s/%s" % [id, rel])
		zip.write_file(bytes)
		zip.close_file()
	zip.close()
	if DirAccess.copy_absolute(manifest_path, folder.path_join(HoodMods.MANIFEST)) != OK:
		out["error"] = ERROR_STAGE
		return out
	# What goes up must pass exactly what a player's game will check.
	var again: Dictionary = loader_script.call(&"check_pack", folder.path_join(id + ".zip"), id, false, false)
	if String(again["error"]) != "":
		out["error"] = again["error"]
		return out
	out["folder"] = folder
	out["replaces_code"] = replaces_code
	out["patches"] = manifest["patches"] is String or not (manifest["patches"] as Array).is_empty()
	out["net_code"] = flags["net"]
	out["runs_code"] = bool(flags["code"]) or bool(out["patches"]) or replaces_code
	# Tagged as the game will count it.
	if bool(flags["net"]) or bool(out["patches"]) or replaces_code or (bool(flags["api"]) and not bool(parsed.get("kind_given", false))):
		manifest["kind"] = HoodMods.KIND_GAMEPLAY
	return out


## Writes `workshop_id` into the author's own mod.json (the publish tool's
## one write outside user://). The rest of the file is kept as parsed.
static func write_workshop_id(manifest_path: String, id: int) -> bool:
	return _write_manifest_field(manifest_path, "workshop_id", id)


## Writes the picked content tags into the author's own mod.json as `tags`
## (none ticked: the field goes), so the next update opens with them ticked.
## Untouched when it already says so.
static func write_tags(manifest_path: String, picked: Variant) -> bool:
	var tags := known_tags(picked)
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(manifest_path)) != OK or not json.data is Dictionary:
		return false
	var data: Dictionary = json.data
	if (tags.is_empty() and not data.has("tags")) or (data.get("tags") is Array and data["tags"] == tags):
		return true
	return _write_manifest_field(manifest_path, "tags", tags if not tags.is_empty() else null)


## Sets (or with null, removes) one field of a mod.json; the rest is kept as
## parsed.
static func _write_manifest_field(manifest_path: String, key: String, value: Variant) -> bool:
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(manifest_path)) != OK or not json.data is Dictionary:
		return false
	var data: Dictionary = json.data
	if value == null:
		data.erase(key)
	else:
		data[key] = value
	var f := FileAccess.open(manifest_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "\t") + "\n")
	return true


func publishing() -> bool:
	return not _job.is_empty()


## Publishes (or updates) the folder mod [param row] (a loader row), tagged
## [method tags_for] its kind, code and the content [param tags] ticked (also
## written into its mod.json first, so the upload carries them too: Steam's
## tags are replaced on every update). [signal publish_progress] and
## [signal publish_done] report; false with [signal publish_done] already
## emitted when it could not start.
func publish(row: Dictionary, title: String, description: String, preview: String,
		visibility: String, note: String, tags: Array = []) -> bool:
	var problem := ""
	if not available():
		problem = ERROR_NO_STEAM
	elif publishing():
		problem = ERROR_BUSY
	elif String(row.get("type", "")) != "folder" or String(row.get("source", "")) == "workshop":
		problem = ERROR_NOT_FOLDER
	elif HoodMods.plain_text(title) == "":
		problem = ERROR_TITLE
	else:
		problem = preview_problem(String(row["path"]), preview)
	if problem != "":
		publish_done.emit(false, problem, 0, false)
		return false
	publish_progress.emit(STAGE_CHECK)
	write_tags(String(row["path"]).path_join(HoodMods.MANIFEST), tags)
	var staged := stage(String(row["path"]), _loader.get_script())
	if String(staged["error"]) != "":
		publish_done.emit(false, String(staged["error"]), 0, false)
		return false
	var manifest: Dictionary = staged["manifest"]
	_job = {"dir": String(row["path"]), "folder": staged["folder"], "kind": manifest["kind"],
		"runs_code": staged["runs_code"], "tags": tags_for(String(manifest["kind"]), bool(staged["runs_code"]), tags,
			bool(staged["patches"]) or bool(staged["replaces_code"])),
		"title": HoodMods.plain_text(title).substr(0, TITLE_MAX),
		"description": description.substr(0, DESCRIPTION_MAX), "preview": preview,
		"visibility": visibility_value(visibility), "note": note.substr(0, NOTE_MAX),
		"id": int(manifest["workshop_id"]), "handle": 0, "legal": false}
	if int(_job["id"]) > 0:
		_upload()
	else:
		publish_progress.emit(STAGE_CREATE)
		Steam.createItem(app_id(), Steam.WORKSHOP_FILE_TYPE_COMMUNITY)
	return true


func _on_item_created(result: int, file_id: int, accept_tos: bool) -> void:
	if _job.is_empty() or int(_job["id"]) > 0:
		return
	if result != Steam.RESULT_OK or file_id <= 0:
		_finish(false, result_text(result) if result != Steam.RESULT_OK else ERROR_CODE % result)
		return
	_job["id"] = file_id
	_job["legal"] = accept_tos
	write_workshop_id(String(_job["dir"]).path_join(HoodMods.MANIFEST), file_id)
	# The staged copy goes up: it must carry the id too.
	write_workshop_id(String(_job["folder"]).path_join(HoodMods.MANIFEST), file_id)
	_upload()


func _upload() -> void:
	publish_progress.emit(STAGE_UPLOAD)
	var handle := int(Steam.startItemUpdate(app_id(), int(_job["id"])))
	_job["handle"] = handle
	Steam.setItemTitle(handle, String(_job["title"]))
	Steam.setItemDescription(handle, String(_job["description"]))
	Steam.setItemContent(handle, String(_job["folder"]))
	if String(_job["preview"]) != "":
		Steam.setItemPreview(handle, String(_job["preview"]))
	Steam.setItemVisibility(handle, int(_job["visibility"]))
	Steam.setItemTags(handle, _job["tags"])
	Steam.submitItemUpdate(handle, String(_job["note"]))


## 0..1 of the running upload (-1: none).
func upload_progress() -> float:
	if _job.is_empty() or int(_job.get("handle", 0)) == 0 or not available():
		return -1.0
	var info: Dictionary = Steam.getItemUpdateProgress(int(_job["handle"]))
	var total := float(info.get("total", 0))
	return clampf(float(info.get("processed", 0)) / total, 0.0, 1.0) if total > 0.0 else 0.0


func _on_item_updated(result: int, need_to_accept_tos: bool, _file_id: int) -> void:
	if _job.is_empty():
		return
	_job["legal"] = bool(_job["legal"]) or need_to_accept_tos
	_finish(result == Steam.RESULT_OK, DONE_OK if result == Steam.RESULT_OK else result_text(result))


func _finish(ok: bool, text: String) -> void:
	var id := int(_job.get("id", 0))
	var legal := bool(_job.get("legal", false))
	_job = {}
	if ok and _loader != null and is_instance_valid(_loader):
		_loader.call(&"refresh")
	publish_done.emit(ok, text, id, legal)
