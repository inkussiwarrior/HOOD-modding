extends Node

## Autoload: ItemDB
##
## Scans res://resources/items and res://resources/recipes at boot and indexes
## everything by id. Drop a new .tres into either folder and it is picked up on
## the next run - no code changes needed.

signal database_loaded

const ITEM_DIR := "res://resources/items"
const RECIPE_DIR := "res://resources/recipes"
## Items this build retired -> what an old save holds instead (0.14.26: the
## Wooden Bat, a placeholder box, became the police baton, the other blunt
## melee weapon). Removed items with no stand-in (the Power Cord, Copper Wire)
## are not listed: [ItemDB] no longer knows them, so a save's bags, shelves,
## drawers and floors drop them on load.
## [method SaveGame.load_from_disk] rewrites them before anything reads the
## save ([method retire_saved]).
const RETIRED: Dictionary = {"wooden_bat": "police_baton"}

var items: Dictionary = {}      # StringName -> ItemData
var recipes: Dictionary = {}    # StringName -> RecipeData
var _by_category: Dictionary = {}
var _by_station: Dictionary = {}
## Items and recipes added at run time (mods, `hood.items`): id (String) ->
## resource. [method reload] puts them back after the folders are read.
var _added_items: Dictionary = {}
var _added_recipes: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	reload()


func reload() -> void:
	items.clear()
	recipes.clear()
	_by_category.clear()
	_by_station.clear()

	for res: Resource in _load_dir(ITEM_DIR):
		var item := res as ItemData
		if item == null or not item.is_valid():
			continue
		if items.has(String(item.id)):
			push_warning("ItemDB: duplicate item id '%s'" % item.id)
		items[String(item.id)] = item
		var bucket: Array = _by_category.get(item.category, [])
		bucket.append(item)
		_by_category[item.category] = bucket

	for res: Resource in _load_dir(RECIPE_DIR):
		var recipe := res as RecipeData
		if recipe == null or not recipe.is_valid():
			continue
		recipes[String(recipe.id)] = recipe
		var station_key := String(recipe.station)
		if station_key == "":
			station_key = "crafting_table"
		var bucket: Array = _by_station.get(station_key, [])
		bucket.append(recipe)
		_by_station[station_key] = bucket

	for item: ItemData in _added_items.values():
		_index_item(item)
	for recipe: RecipeData in _added_recipes.values():
		_index_recipe(recipe)

	print("[ItemDB] loaded %d items, %d recipes" % [items.size(), recipes.size()])
	database_loaded.emit()


## Adds (or replaces, same id) an item made at run time: a mod's item
## (`hood.items`). It survives [method reload]. False for an item with no id.
func register_item(item: ItemData) -> bool:
	if item == null or String(item.id) == "":
		return false
	_added_items[String(item.id)] = item
	_index_item(item)
	return true


## Adds (or replaces, same id) a recipe made at run time; survives [method reload].
func register_recipe(recipe: RecipeData) -> bool:
	if recipe == null or String(recipe.id) == "":
		return false
	_added_recipes[String(recipe.id)] = recipe
	_index_recipe(recipe)
	return true


## Takes a run-time item out again (a game item stays).
func unregister_item(id: StringName) -> void:
	var item: ItemData = _added_items.get(String(id))
	if item == null:
		return
	_added_items.erase(String(id))
	if items.get(String(id)) == item:
		items.erase(String(id))
		(_by_category.get(item.category, []) as Array).erase(item)


## Takes a run-time recipe out again.
func unregister_recipe(id: StringName) -> void:
	var recipe: RecipeData = _added_recipes.get(String(id))
	if recipe == null:
		return
	_added_recipes.erase(String(id))
	if recipes.get(String(id)) == recipe:
		recipes.erase(String(id))
		for bucket: Variant in _by_station.values():
			(bucket as Array).erase(recipe)


func _index_item(item: ItemData) -> void:
	var key := String(item.id)
	var old: ItemData = items.get(key)
	if old != null:
		(_by_category.get(old.category, []) as Array).erase(old)
	items[key] = item
	var bucket: Array = _by_category.get(item.category, [])
	if not bucket.has(item):
		bucket.append(item)
	_by_category[item.category] = bucket


func _index_recipe(recipe: RecipeData) -> void:
	var key := String(recipe.id)
	var old: RecipeData = recipes.get(key)
	recipes[key] = recipe
	for bucket: Variant in _by_station.values():
		(bucket as Array).erase(old)
	var station_key := String(recipe.station) if String(recipe.station) != "" else "crafting_table"
	var list: Array = _by_station.get(station_key, [])
	if not list.has(recipe):
		list.append(recipe)
	_by_station[station_key] = list


func _load_dir(path: String) -> Array[Resource]:
	var out: Array[Resource] = []
	var dir := DirAccess.open(path)
	if dir == null:
		push_warning("ItemDB: missing directory %s" % path)
		return out
	dir.list_dir_begin()
	var file := dir.get_next()
	while file != "":
		if not dir.current_is_dir():
			# Exported builds may rename resources to <name>.tres.remap.
			var clean := file.trim_suffix(".remap")
			if clean.ends_with(".tres") or clean.ends_with(".res"):
				var res_path := path.path_join(clean)
				var res := ResourceLoader.load(res_path)
				if res != null:
					out.append(res)
				else:
					push_warning("ItemDB: failed to load %s" % res_path)
		file = dir.get_next()
	dir.list_dir_end()
	return out


# --------------------------------------------------------------------------
# Lookups
# --------------------------------------------------------------------------

func get_item(id: StringName) -> ItemData:
	return _lookup(items, id) as ItemData


func has_item(id: StringName) -> bool:
	return get_item(id) != null


## Rewrites [constant RETIRED] item ids in parsed save JSON, in place:
## array entries (slots' and shelves' id lists), the `id` / `item` / `item_id`
## fields (inventory rows, pickups, placed props) and dictionary keys (count
## books; a count merged onto an existing key is summed). Returns [param data]
## (a bare retired id string comes back replaced).
static func retire_saved(data: Variant) -> Variant:
	match typeof(data):
		TYPE_STRING, TYPE_STRING_NAME:
			return RETIRED.get(String(data), data)
		TYPE_ARRAY:
			var list: Array = data
			for i in list.size():
				list[i] = retire_saved(list[i])
		TYPE_DICTIONARY:
			var book: Dictionary = data
			for key: Variant in book.keys():
				var value: Variant = book[key]
				if typeof(value) == TYPE_STRING or typeof(value) == TYPE_STRING_NAME:
					if String(key) in ["id", "item", "item_id"]:
						book[key] = RETIRED.get(String(value), value)
				else:
					retire_saved(value)
				if typeof(key) != TYPE_STRING or not RETIRED.has(key):
					continue
				var to: String = RETIRED[key]
				var moved: Variant = book[key]
				book.erase(key)
				if not book.has(to):
					book[to] = moved
				elif typeof(moved) in [TYPE_INT, TYPE_FLOAT] and typeof(book[to]) in [TYPE_INT, TYPE_FLOAT]:
					book[to] = book[to] + moved
	return data


func get_recipe(id: StringName) -> RecipeData:
	return _lookup(recipes, id) as RecipeData


func _lookup(store: Dictionary, id: Variant) -> Resource:
	if store.has(id):
		return store[id]
	var key := String(id)
	if store.has(key):
		return store[key]
	for k: Variant in store:
		if String(k) == key:
			return store[k]
	return null


func display_name(id: StringName) -> String:
	var item := get_item(id)
	return item.display_name if item != null else String(id)


func icon(id: StringName) -> Texture2D:
	var item := get_item(id)
	return Placeholder.icon_for(item) if item != null else null


func max_stack(id: StringName) -> int:
	var item := get_item(id)
	return item.max_stack if item != null else 1


## Guns, gun ammo, money printers / racks, plus anything marked [member ItemData.illegal].
func is_contraband(id: StringName) -> bool:
	if MoneyPrinterCatalog.is_printer(id) or MoneyPrinterCatalog.is_rack(id):
		return true
	var item := get_item(id)
	if item == null:
		return false
	if item.illegal or item.is_gun():
		return true
	for other: Variant in items.values():
		var gun := other as ItemData
		if gun != null and gun.is_gun() and gun.ammo_item_id == id:
			return true
	return false


## Rounds: anything another item fires or loads as its
## [member ItemData.ammo_item_id] (pistol rounds, rifle rounds, shotgun
## shells, and any new ammo `.tres` a weapon points at). An item that is its
## own ammo (a thrown item) does not count.
func is_ammo(id: StringName) -> bool:
	if id == &"":
		return false
	for other: Variant in items.values():
		var weapon := other as ItemData
		if weapon != null and weapon.ammo_item_id == id and weapon.id != id:
			return true
	return false


func items_in_category(category: ItemData.Category) -> Array:
	return _by_category.get(category, [])


func recipes_for_station(station: StringName, tier: int = 99) -> Array[RecipeData]:
	var out: Array[RecipeData] = []
	var seen: Dictionary = {}
	var keys: Array[String] = [String(station)]
	# Empty-station recipes only belong on the starter bench.
	if station == &"" or String(station) == "crafting_table":
		keys.append("")
	for key: String in keys:
		for r: RecipeData in _by_station.get(key, []):
			if r.unlock_tier > tier or seen.has(String(r.id)):
				continue
			seen[String(r.id)] = true
			out.append(r)
	out.sort_custom(func(a: RecipeData, b: RecipeData) -> bool:
		if a.unlock_tier != b.unlock_tier:
			return a.unlock_tier < b.unlock_tier
		return a.display_name < b.display_name)
	return out


## Every item the player is allowed to see at the given progression tier.
func unlocked_items(tier: int) -> Array[ItemData]:
	var out: Array[ItemData] = []
	for item: ItemData in items.values():
		if item.unlock_tier <= tier:
			out.append(item)
	out.sort_custom(func(a: ItemData, b: ItemData) -> bool:
		if a.category != b.category:
			return a.category < b.category
		return a.display_name < b.display_name)
	return out


func best_lockpick(player: Player) -> ItemData:
	if player == null or player.inventory == null:
		return null
	var best: ItemData = null
	for i in player.inventory.slots.size():
		var item := get_item(player.inventory.slot_id(i))
		if item == null or not item.is_lockpick_tool():
			continue
		if best == null or item.lockpick_tier > best.lockpick_tier:
			best = item
	return best


func held_lockpick(player: Player) -> ItemData:
	if player == null or player.inventory == null or player.is_weapon_holstered():
		return null
	var item := player.inventory.selected_item()
	if item != null and item.is_lockpick_tool():
		return item
	item = get_item(player.held_item_id)
	if item != null and item.is_lockpick_tool():
		return item
	return null


func consume_held_lockpick(player: Player) -> ItemData:
	if player == null or player.inventory == null:
		return null
	var inv: Inventory = player.inventory
	var idx := inv.selected_index
	var item := get_item(inv.slot_id(idx))
	if item == null or not item.is_lockpick_tool():
		return null
	var left := inv.slot_count_at(idx) - 1
	if left <= 0:
		inv.set_slot(idx, &"", 0)
	else:
		inv.set_slot(idx, item.id, left)
	return item


## Server: a pick snaps in a lock game. Takes the one in hand, else (the held
## stack ran out mid-game) the weakest pick left in the bag. Null when the
## player has none.
func break_lockpick(player: Player) -> ItemData:
	var item := consume_held_lockpick(player)
	if item != null or player == null or player.inventory == null:
		return item
	var inv: Inventory = player.inventory
	var idx := -1
	for i in inv.slots.size():
		var pick := get_item(inv.slot_id(i))
		if pick != null and pick.is_lockpick_tool() \
				and (item == null or pick.lockpick_tier < item.lockpick_tier):
			item = pick
			idx = i
	if item == null:
		return null
	var left := inv.slot_count_at(idx) - 1
	inv.set_slot(idx, item.id if left > 0 else &"", maxi(left, 0))
	return item


## Lockpicks of any tier in [param player]'s bag.
func lockpicks_left(player: Player) -> int:
	if player == null or player.inventory == null:
		return 0
	var left := 0
	for i in player.inventory.slots.size():
		var item := get_item(player.inventory.slot_id(i))
		if item != null and item.is_lockpick_tool():
			left += player.inventory.slot_count_at(i)
	return left


