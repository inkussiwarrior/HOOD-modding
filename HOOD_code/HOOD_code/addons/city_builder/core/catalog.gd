@tool
class_name CBCatalog
extends RefCounted

## The City Builder palette: tab -> game-ready scenes, read from
## [constant PATH] (plain JSON, edited by hand; its `_readme` explains the
## fields). Editor only.

const PATH := "res://addons/city_builder/core/catalog.json"
## City children placed scenes may go under (CITY_BUILDER.md contract).
const CATEGORIES: Array[StringName] = [&"Terrain", &"Buildings", &"Interiors", &"Props", &"Fences", &"Lamps", &"Cars", &"Sewers"]


## Palette tabs in file order: Array of {title, category (StringName), chain,
## items: Array of {path, label, chain}}. Empty on a read error (pushed).
static func load_tabs(path := PATH) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var text := FileAccess.get_file_as_string(path)
	var data: Variant = JSON.parse_string(text)
	if not (data is Dictionary) or not ((data as Dictionary).get("tabs") is Array):
		push_error("City Builder: cannot read the catalog %s" % path)
		return out
	for raw: Variant in data["tabs"]:
		if not (raw is Dictionary):
			continue
		var tab: Dictionary = raw
		var chain := bool(tab.get("chain", false))
		var items: Array[Dictionary] = []
		for entry: Variant in tab.get("items", []):
			if not (entry is Dictionary) or String(entry.get("path", "")).is_empty():
				continue
			var p := String(entry["path"])
			var item := {
				"path": p,
				"label": String(entry.get("label", p.get_file().get_basename())),
				"chain": bool(entry.get("chain", chain)),
			}
			# corner: pillar scene put where runs of this piece turn.
			if String(entry.get("corner", "")) != "":
				item["corner"] = String(entry["corner"])
			# stack: {bottom, middle, top, height}: storeys stacked by an up / down drag.
			if entry.get("stack") is Dictionary:
				item["stack"] = entry["stack"]
			items.append(item)
		out.append({
			"title": String(tab.get("title", "Tab")),
			"category": StringName(tab.get("category", "Props")),
			"chain": chain,
			"items": items,
		})
	return out


static var _corners := {}


## The corner pillar scene for chain piece [param scene_path] ("" if none),
## from every catalog tab.
static func corner_of(scene_path: String) -> String:
	if _corners.is_empty():
		_corners[""] = ""
		for tab: Dictionary in load_tabs():
			for item: Dictionary in tab["items"]:
				if item.has("corner"):
					_corners[item["path"]] = item["corner"]
	return _corners.get(scene_path, "")


## Problems with the catalog (missing files, non-scenes, unknown categories).
static func validate(tabs: Array[Dictionary]) -> PackedStringArray:
	var problems := PackedStringArray()
	for tab: Dictionary in tabs:
		if not CATEGORIES.has(tab["category"]):
			problems.append("%s: unknown category %s" % [tab["title"], tab["category"]])
		for item: Dictionary in tab["items"]:
			var p: String = item["path"]
			if not p.ends_with(".tscn"):
				problems.append("%s: not a .tscn: %s" % [tab["title"], p])
			elif not ResourceLoader.exists(p):
				problems.append("%s: missing: %s" % [tab["title"], p])
			var extra: Array = []
			if item.has("corner"):
				extra.append(item["corner"])
			if item.has("stack"):
				for key: String in ["bottom", "middle", "top"]:
					extra.append(String((item["stack"] as Dictionary).get(key, "")))
				if float((item["stack"] as Dictionary).get("height", 0.0)) <= 0.0:
					problems.append("%s: %s stack has no height" % [tab["title"], p])
			for q: String in extra:
				if not q.ends_with(".tscn") or not ResourceLoader.exists(q):
					problems.append("%s: %s refers to a missing scene: %s" % [tab["title"], p, q])
	return problems
