class_name GangObjectives
extends RefCounted

## Registry of objective kinds. One line per kind; the script does the rest.

const KINDS := {
	&"kill": preload("res://scripts/gangs/objectives/objective_kill.gd"),
	&"deliver_vehicle": preload("res://scripts/gangs/objectives/objective_deliver_vehicle.gd"),
	&"breach": preload("res://scripts/gangs/objectives/objective_breach.gd"),
	&"atm": preload("res://scripts/gangs/objectives/objective_atm.gd"),
	&"sell": preload("res://scripts/gangs/objectives/objective_sell.gd"),
	&"deliver_item": preload("res://scripts/gangs/objectives/objective_deliver_item.gd"),
	&"craft": preload("res://scripts/gangs/objectives/objective_craft.gd"),
	&"search": preload("res://scripts/gangs/objectives/objective_search.gd"),
	&"trash": preload("res://scripts/gangs/objectives/objective_trash.gd"),
	&"trash_collect": preload("res://scripts/gangs/objectives/objective_trash_collect.gd"),
	&"door_pick": preload("res://scripts/gangs/objectives/objective_door_pick.gd"),
	&"bulk_jars": preload("res://scripts/gangs/objectives/objective_bulk_jars.gd"),
}

static var _handlers: Dictionary = {}


static func handler(kind: StringName) -> GangObjective:
	if _handlers.has(kind):
		return _handlers[kind]
	var script: Variant = KINDS.get(kind, null)
	if script == null:
		push_warning("Unknown gang objective kind: %s" % kind)
		return null
	var made: GangObjective = (script as GDScript).new()
	_handlers[kind] = made
	return made


static func handler_for(spec: Dictionary) -> GangObjective:
	return handler(StringName(spec.get("kind", &"")))


static func kinds() -> Array:
	return KINDS.keys()
