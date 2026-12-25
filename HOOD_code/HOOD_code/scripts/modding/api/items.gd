extends RefCounted

## `hood.items`: everything in a bag is an [ItemData] (guns, ammo, food,
## tools, placeables). Items added here go into [ItemDB] ([method
## ItemDB.register_item]), survive its reload, and every system that asks
## ItemDB sees them (bags, crafting, pickups, shops, quests' has_item).
##
##   var smg := hood.items.derive(&"pistol", &"mymod_smg", {"display_name": "Street SMG",
##       "automatic": true, "attack_cooldown": 0.08, "magazine_size": 30, "damage": "*0.8"}, mod.id)
##   hood.items.give(&"mymod_smg", 1)
##
## A value written "*0.8" is that many times the base item's.

var hood
## mod id -> {"items": [ids], "recipes": [ids]} ([method forget_mod]).
var by_mod: Dictionary = {}


func _init(api: Variant) -> void:
	hood = api


func get_item(id: StringName) -> ItemData:
	return ItemDB.get_item(id)


func all_ids() -> PackedStringArray:
	return PackedStringArray(ItemDB.items.keys())


## Registers (or replaces, same id) an item.
func add(item: ItemData, mod_id: String = "") -> ItemData:
	if item == null or String(item.id) == "":
		hood.log_error("items.add: the item needs an id", mod_id)
		return null
	ItemDB.register_item(item)
	_own(mod_id, "items", item.id)
	hood.log_info("item %s (%s)" % [item.id, item.display_name], mod_id)
	return item


## A copy of the item [param base_id] under [param new_id], with [param props]
## changed ("*x" = x times the base value).
func derive(base_id: StringName, new_id: StringName, props: Dictionary = {}, mod_id: String = "") -> ItemData:
	var base := ItemDB.get_item(base_id)
	if base == null:
		hood.log_error("items.derive: no base item '%s'" % base_id, mod_id)
		return null
	var item := base.duplicate() as ItemData
	item.id = new_id
	_set_props(item, props, mod_id, "items.derive")
	return add(item, mod_id)


## A new item from scratch: hood.items.create(&"mymod_soda", {"display_name": "Soda", ...}).
func create(id: StringName, props: Dictionary = {}, mod_id: String = "") -> ItemData:
	var item := ItemData.new()
	item.id = id
	_set_props(item, props, mod_id, "items.create")
	return add(item, mod_id)


func add_recipe(recipe: RecipeData, mod_id: String = "") -> RecipeData:
	if recipe == null or String(recipe.id) == "":
		hood.log_error("items.add_recipe: the recipe needs an id", mod_id)
		return null
	ItemDB.register_recipe(recipe)
	_own(mod_id, "recipes", recipe.id)
	hood.log_info("recipe " + String(recipe.id), mod_id)
	return recipe


## Host only: gives [param count] of [param id] to [param player] (default:
## the local one). Returns how many did not fit (all of them on a client).
func give(id: StringName, count: int = 1, player: Node = null) -> int:
	var who: Node = player if player != null else hood.player()
	if who == null:
		hood.log_error("items.give: no player yet")
		return count
	if not NetUtil.is_server(who):
		return count
	return WorldRuntime.give_item(who, id, count)


## Host only: drops [param count] of [param id] on the ground at [param position].
func spawn_pickup(id: StringName, count: int, position: Vector3) -> Node:
	return WorldRuntime.spawn_pickup(id, count, position)


## Takes out every item and recipe [param mod_id] added (tools and tests).
func forget_mod(mod_id: String) -> void:
	var own: Dictionary = by_mod.get(mod_id, {})
	for id: StringName in own.get("items", []):
		ItemDB.unregister_item(id)
	for id: StringName in own.get("recipes", []):
		ItemDB.unregister_recipe(id)
	by_mod.erase(mod_id)


func _own(mod_id: String, kind: String, id: StringName) -> void:
	var list: Array = (by_mod.get_or_add(mod_id, {}) as Dictionary).get_or_add(kind, [])
	if not list.has(id):
		list.append(id)


## Sets each of [param props] on [param item]; "*x" multiplies the value the
## item has. Unknown fields are reported and skipped.
func _set_props(item: Object, props: Dictionary, mod_id: String, what: String) -> void:
	for key: Variant in props:
		var field := String(key)
		if not field in item:
			hood.log_error("%s: ItemData has no field '%s'" % [what, field], mod_id)
			continue
		item.set(field, multiplied(item.get(field), props[key]))


## [param value], or [param base] times x when it is a "*x" text.
static func multiplied(base: Variant, value: Variant) -> Variant:
	if not (value is String or value is StringName) or not String(value).begins_with("*"):
		return value
	var out := float(base) * String(value).substr(1).to_float()
	return int(round(out)) if typeof(base) == TYPE_INT else out
