extends RefCounted

## `hood.quests`: quests are data ([member QuestCatalog.QUESTS]). An
## objective shows once every id in its "show_if" is done and completes itself
## when its "when" condition passes (the host checks open rows a few times a
## second, [QuestLog]). A finished objective is a flag with its id, saved with
## the game.
##
##   hood.quests.add({"id": "mymod_first", "title": "Fresh Wheels", "respect": 15,
##       "objectives": [
##           {"id": "mymod_get_car", "text": "Drive any car", "when": {"kind": "driving_car"}},
##           {"id": "mymod_bank", "text": "Have $500 in the bank", "show_if": ["mymod_get_car"],
##            "when": {"kind": "mymod_rich", "amount": 500}},
##       ]}, mod.id)
##   hood.quests.add_condition("mymod_rich", func(cond, tree): return GameState.bank_balance() >= int(cond.amount))
##
## The game's condition kinds are listed in [Story]; {"any": [...]} and
## {"all": [...]} combine them. Gate a whole quest on your own flag
## ("show_if": ["mymod_unlocked"]) and call set_flag("mymod_unlocked") (host).

## Keys whose text values the game reads as StringName.
const SN_KEYS: PackedStringArray = ["id", "kind", "item", "waypoint", "call", "key", "tip", "contact", "heist",
	"show_if_rank", "show_if_contact"]

var hood


func _init(api: Variant) -> void:
	hood = api


## The live quest list ([member QuestCatalog.QUESTS]).
func all() -> Array[Dictionary]:
	return QuestCatalog.QUESTS


## Adds (or replaces, same id) a quest: {id, title, description?, respect?,
## objectives: [{id, text, when?, show_if?, ...}]}.
func add(quest: Dictionary, mod_id: String = "") -> bool:
	if not quest.has("id") or not quest.get("objectives") is Array:
		hood.log_error("quests.add: needs an id and an objectives list", mod_id)
		return false
	var q: Dictionary = _normalise(quest.duplicate(true))
	q["mod"] = mod_id
	var list := QuestCatalog.QUESTS
	for i in range(list.size() - 1, -1, -1):
		if StringName(list[i].get("id", &"")) == StringName(q["id"]):
			list.remove_at(i)
	list.append(q)
	hood.log_info("quest '%s' (%d objectives)" % [q.get("title", q["id"]), (q["objectives"] as Array).size()], mod_id)
	return true


## A condition kind of the mod's own: [param check](cond: Dictionary, tree:
## SceneTree) -> bool, optional [param progress](cond, tree) -> Vector2i(done,
## total) for the tracker. Runs on the host (and for progress on any peer).
## [param mod_id] is optional: without it the condition belongs to the mod
## whose entry script made [param check].
func add_condition(kind: String, check: Callable, progress: Callable = Callable(), mod_id: String = "") -> void:
	if kind == "" or not check.is_valid():
		hood.log_error("quests.add_condition: needs a kind and a check")
		return
	if mod_id == "":
		var maker := check.get_object() as Node
		if maker != null and String(maker.name).begins_with("Entry_"):
			mod_id = String(maker.name).trim_prefix("Entry_")
	Story.custom_conditions[kind] = {"check": check, "progress": progress, "mod": mod_id}


## Takes out [param mod_id]'s quests and condition kinds (a mod turned off
## while the game runs, tools and tests; flags already done stay done).
func forget_mod(mod_id: String) -> void:
	var list := QuestCatalog.QUESTS
	for i in range(list.size() - 1, -1, -1):
		if String(list[i].get("mod", "")) == mod_id:
			list.remove_at(i)
	for kind: Variant in Story.custom_conditions.keys():
		var row: Dictionary = Story.custom_conditions[kind]
		if String(row.get("mod", "")) == mod_id or not (row["check"] as Callable).is_valid():
			Story.custom_conditions.erase(kind)


## Host only: marks an objective / flag done (saved with the game).
func set_flag(id: String) -> void:
	QuestLog.complete(StringName(id))


func is_done(id: String) -> bool:
	return QuestLog.is_done(StringName(id))


## Feeds QuestLog's event counters (objectives with "event" rows count them).
func event(event_name: String, data: Dictionary = {}) -> void:
	QuestLog.note_event(StringName(event_name), data)


func _normalise(value: Variant) -> Variant:
	if value is Dictionary:
		var d: Dictionary = value
		for key: Variant in d.keys():
			var v: Variant = d[key]
			if SN_KEYS.has(String(key)) and v is String:
				d[key] = StringName(v)
			elif String(key) == "show_if" and v is Array:
				d[key] = (v as Array).map(func(x: Variant) -> StringName: return StringName(str(x)))
			else:
				d[key] = _normalise(v)
	elif value is Array:
		var a: Array = value
		for i in a.size():
			a[i] = _normalise(a[i])
	return value
