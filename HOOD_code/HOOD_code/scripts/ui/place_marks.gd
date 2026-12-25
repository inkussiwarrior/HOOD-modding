class_name PlaceMarks
extends RefCounted

## Places the player marked on the map ([MapWindow]: a click on a shop, ATM,
## gas station, contact or property pin; a click again takes it off). A marked
## place shows on the compass at any range and as a world pin sitting on the
## place itself, with its distance and (close or focused) its name
## ([WorldWaypointLayer]). Everywhere it is the place's own icon in a halo of
## the player's marker colour with the marker's small diamond on it
## ([method CompassCatalog.paint_poi] `marked`), so it never reads as a quest
## objective.
##
## Local: never sent, kept in settings.cfg ([member GameConfig.place_marks])
## so marks last across saves, sessions and restarts. Up to [constant MAX] at
## once (a new one drops the oldest). Walking up to one ([constant ARRIVE_M])
## clears it. Positions follow their place every [constant REFRESH] s, never
## per frame; a place not in the world right now (streamed away on a client,
## a session not loaded yet) keeps its saved spot and is looked up again
## every [constant RESOLVE] s.

## Marks at once: a shopping run (ATM, shop, gas) without cluttering the
## compass and the screen.
const MAX := 3
## Within this many metres (eye to the place's pin) a mark counts as reached
## and clears; marking a place this close does nothing.
const ARRIVE_M := 6.0
## Seconds between position / arrival checks.
const REFRESH := 0.5
## Seconds between look-ups of marks whose place is not in the world.
const RESOLVE := 2.0
## How far round its saved spot a missing place is looked for (m).
const RESOLVE_REACH := 40.0
## Map / compass kinds that are not places to mark: people, objectives,
## markers, and cars (they drive off; the owned-car pin already finds them).
const UNMARKABLE: Array[StringName] = [&"player", &"quest", &"marker", &"probe", CompassCatalog.OWNED_CAR]

## Bumped whenever the set of marks changes (an open map re-syncs its pins).
static var version := 0
## {key, kind, id, title, world, node (instance id, 0 = none), look}.
static var _marks: Array[Dictionary] = []
static var _loaded := false
static var _next_refresh_ms := 0
static var _next_resolve_ms := 0


## The stable id of the place behind map / compass [param mark]: its Turf
## shop, contact or property id, else its kind and node path in the world.
## "" for a mark that is no place ([constant UNMARKABLE]).
static func key_of(mark: Dictionary) -> String:
	var kind := StringName(mark.get("kind", &""))
	if kind == &"" or UNMARKABLE.has(kind):
		return ""
	var shop := StringName(mark.get("shop", &""))
	if shop != &"":
		return "shop|%s" % shop
	if kind == CompassCatalog.PROPERTY or kind == &"contact":
		return "%s|%s" % [kind, mark.get("id", &"")]
	var raw: Variant = mark.get("node", null)
	if not is_instance_valid(raw):
		return ""
	var node := raw as Node
	if node == null or not node.is_inside_tree():
		return ""
	var root: Node = WorldRuntime.current
	if root != null and is_instance_valid(root) and root.is_ancestor_of(node):
		return "%s|%s" % [kind, root.get_path_to(node)]
	return "%s|%s" % [kind, node.get_path()]


static func can_mark(mark: Dictionary) -> bool:
	return not key_of(mark).is_empty()


static func is_marked(key: String) -> bool:
	if key.is_empty():
		return false
	_ensure_loaded()
	for row: Dictionary in _marks:
		if String(row["key"]) == key:
			return true
	return false


static func count() -> int:
	_ensure_loaded()
	return _marks.size()


## Marks the place behind [param mark] (a [method CompassCatalog.places]
## row), dropping the oldest past [constant MAX]. False when it is no place
## or already marked.
static func add(mark: Dictionary) -> bool:
	var key := key_of(mark)
	if key.is_empty() or is_marked(key):
		return false
	var raw: Variant = mark.get("node", null)
	var node := raw as Node if is_instance_valid(raw) else null
	var row := {
		"key": key, "kind": StringName(mark.get("kind", &"")), "id": StringName(mark.get("id", &"")),
		"title": String(mark.get("title", "")), "node": node.get_instance_id() if node != null else 0,
		"look": _look_from(mark),
	}
	row["world"] = _anchor(row, mark.get("world", Vector3.ZERO) as Vector3)
	_marks.append(row)
	while _marks.size() > MAX:
		_marks.remove_at(0)
	_changed()
	return true


static func remove(key: String) -> bool:
	_ensure_loaded()
	for i in _marks.size():
		if String(_marks[i]["key"]) == key:
			_marks.remove_at(i)
			_changed()
			return true
	return false


## Marks [param mark]'s place, or takes the mark away. True when it is marked now.
static func toggle(mark: Dictionary) -> bool:
	var key := key_of(mark)
	if is_marked(key):
		remove(key)
		return false
	return add(mark)


static func clear() -> void:
	_ensure_loaded()
	if _marks.is_empty():
		return
	_marks.clear()
	_changed()


## Where [param mark]'s pin sits in the world (on the place: [method
## WorldWaypointLayer.anchor_of]).
static func anchor_of_mark(mark: Dictionary) -> Vector3:
	var raw: Variant = mark.get("node", null)
	var node := raw as Node if is_instance_valid(raw) else null
	var row := {"kind": StringName(mark.get("kind", &"")), "id": StringName(mark.get("id", &"")),
		"node": node.get_instance_id() if node != null else 0}
	return _anchor(row, mark.get("world", Vector3.ZERO) as Vector3)


## The marks as pin rows for the compass and the world layer: `key`, `kind`,
## `id`, `title`, `world` (on the place) and `look` (a [method
## CompassCatalog.paint_poi] mark with `marked` set). Cheap to call every
## frame: positions and arrival are only checked every [constant REFRESH] s.
static func rows() -> Array[Dictionary]:
	_ensure_loaded()
	if _marks.is_empty():
		return _marks
	var now := Time.get_ticks_msec()
	if now >= _next_refresh_ms:
		_next_refresh_ms = now + int(REFRESH * 1000.0)
		_refresh(now)
	return _marks


## True when [param mark] (a compass / map place row) is one of the marks:
## the compass draws it once, as the marked pin.
static func covers(mark: Dictionary) -> bool:
	if _marks.is_empty():
		return false
	var raw: Variant = mark.get("node", null)
	if is_instance_valid(raw):
		var id := (raw as Object).get_instance_id()
		for row: Dictionary in _marks:
			if int(row["node"]) == id:
				return true
		return false
	return is_marked(key_of(mark))


## Reads the marks from settings again (a settings load).
static func reload() -> void:
	_loaded = false
	_ensure_loaded()
	version += 1


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_marks.clear()
	_next_resolve_ms = 0
	if GameConfig == null:
		return
	for entry: Variant in GameConfig.place_marks:
		if not entry is Dictionary:
			continue
		var saved := entry as Dictionary
		var key := String(saved.get("key", ""))
		if key.is_empty():
			continue
		var kind := StringName(saved.get("kind", &""))
		var id := StringName(saved.get("id", &""))
		_marks.append({
			"key": key, "kind": kind, "id": id, "title": String(saved.get("title", "")),
			"world": saved.get("at", Vector3.ZERO) as Vector3, "node": 0,
			"look": _look_of(kind, id),
		})
		if _marks.size() >= MAX:
			break


static func _changed() -> void:
	version += 1
	_next_refresh_ms = 0
	if GameConfig == null:
		return
	var out: Array = []
	for row: Dictionary in _marks:
		out.append({"key": row["key"], "kind": String(row["kind"]), "id": String(row["id"]),
			"title": row["title"], "at": row["world"]})
	GameConfig.place_marks = out
	GameConfig.save_settings()


## Follows each mark's place, clears the ones the player reached, and every
## [constant RESOLVE] s looks for places that are not in the world yet.
static func _refresh(now: int) -> void:
	var missing := false
	for row: Dictionary in _marks:
		var at := _anchor(row, row["world"] as Vector3)
		if at != Vector3.ZERO:
			row["world"] = at
		if StringName(row["kind"]) != CompassCatalog.PROPERTY and _node(row) == null:
			missing = true
	var player := UIManager.local_player as Player if UIManager != null else null
	if player != null and is_instance_valid(player) and player.is_inside_tree():
		var eye := player.view_position()
		for i in range(_marks.size() - 1, -1, -1):
			if eye.distance_to(_marks[i]["world"] as Vector3) <= ARRIVE_M:
				_marks.remove_at(i)
				Sfx.play_ui(&"ui_menu_click", -10.0)
				_changed()
	if missing and now >= _next_resolve_ms:
		_next_resolve_ms = now + int(RESOLVE * 1000.0)
		_resolve()


## Binds marks to their place's node again ([method key_of] matches), looking
## only round each saved spot.
static func _resolve() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	for row: Dictionary in _marks:
		if StringName(row["kind"]) == CompassCatalog.PROPERTY or _node(row) != null:
			continue
		for mark: Dictionary in CompassCatalog.places(tree, row["world"] as Vector3, RESOLVE_REACH):
			if key_of(mark) != String(row["key"]):
				continue
			var node := mark.get("node", null) as Node
			row["node"] = node.get_instance_id() if node != null else 0
			row["look"] = _look_from(mark)
			row["title"] = String(mark.get("title", row["title"]))
			break


static func _node(row: Dictionary) -> Node3D:
	var id := int(row.get("node", 0))
	if id == 0:
		return null
	var obj := instance_from_id(id)
	if obj == null or not is_instance_valid(obj):
		row["node"] = 0
		return null
	var node := obj as Node3D
	return node if node != null and node.is_inside_tree() else null


## On the place: a person's chest, an ATM's middle, a flat's door panel.
## [param fallback] when the place is not in the world.
static func _anchor(row: Dictionary, fallback: Vector3) -> Vector3:
	if StringName(row.get("kind", &"")) == CompassCatalog.PROPERTY:
		var door := RealEstate.entrance_position(StringName(row.get("id", &""))) if RealEstate != null else Vector3.ZERO
		return door if door != Vector3.ZERO else fallback
	var node := _node(row)
	if node != null:
		var at := WorldWaypointLayer.anchor_of(node)
		if at != Vector3.ZERO:
			return at
	return fallback


## [method CompassCatalog.paint_poi] fields of a live place mark, `marked` set.
static func _look_from(mark: Dictionary) -> Dictionary:
	return {"kind": mark.get("kind", &""), "id": mark.get("id", &""), "color": mark.get("color", Color.WHITE),
		"glyph": mark.get("glyph", &""), "icon": mark.get("icon", null), "marked": true}


## The same for a saved mark whose place is not in the world.
static func _look_of(kind: StringName, id: StringName) -> Dictionary:
	var look := CompassCatalog.look_of(kind, id)
	look["marked"] = true
	return look
