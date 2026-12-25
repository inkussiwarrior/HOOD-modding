class_name HouseLoot
extends RefCounted

## What a resident left in their cabinets and drawers. Map-placed storage
## furniture rolls this once, the first time a door or drawer is opened in a
## save ([method StorageContainer.roll_house_loot]); player-built furniture
## starts empty. Rows are `{id, count}` for [method StorageVolume.restore_from_save].

## id, weight, min, max.
const HOUSE := [
	[&"dlloral", 30, 5, 80],
	[&"battery", 10, 1, 3],
	[&"electrical_component", 8, 1, 2],
	[&"metal_scrap", 8, 1, 3],
	[&"screw_bag", 6, 1, 1],
	[&"gear", 5, 1, 2],
	[&"pack_of_cigarettes", 10, 1, 2],
	[&"canned_beans", 8, 1, 2],
	[&"instant_noodles", 8, 1, 2],
	[&"energy_drink", 6, 1, 2],
	[&"water_bottle", 6, 1, 2],
	[&"lockpick", 3, 1, 1],
	[&"knife", 2, 1, 1],
	[&"pistol_ammo", 2, 3, 9],
]

## Kitchen and sink cabinets: mostly food and cleaning-drawer junk.
const KITCHEN := [
	[&"dlloral", 10, 5, 40],
	[&"canned_beans", 14, 1, 3],
	[&"can_tomatoes", 12, 1, 2],
	[&"instant_noodles", 14, 1, 3],
	[&"jar_jam", 8, 1, 1],
	[&"water_bottle", 10, 1, 2],
	[&"soda_cup", 5, 1, 1],
	[&"energy_drink", 6, 1, 2],
]

## Fridges.
const FRIDGE := [
	[&"water_bottle", 14, 1, 3],
	[&"soda_cup", 10, 1, 2],
	[&"energy_drink", 10, 1, 2],
	[&"steak", 8, 1, 2],
	[&"raw_patty", 6, 1, 2],
	[&"donut", 4, 1, 2],
	[&"burger", 6, 1, 1],
	[&"fries", 5, 1, 1],
	[&"jar_jam", 6, 1, 1],
	[&"can_tomatoes", 4, 1, 2],
]

## Chance that a container holds nothing at all.
const EMPTY_CHANCE := 0.3


## Rows of loot for one container of [param kind] (&"house", &"kitchen",
## &"fridge"), at most [param max_stacks] different items.
static func roll(kind: StringName, max_stacks: int = 3) -> Array:
	var out: Array = []
	if randf() < EMPTY_CHANCE:
		return out
	var table: Array = _table(kind)
	var stacks := randi_range(1, maxi(1, max_stacks))
	var taken := {}
	for i in stacks:
		var row: Array = _pick(table)
		if row.is_empty() or taken.has(row[0]) or not ItemDB.has_item(row[0]):
			continue
		taken[row[0]] = true
		out.append({"id": String(row[0]), "count": randi_range(int(row[2]), int(row[3]))})
	return out


static func _table(kind: StringName) -> Array:
	match kind:
		&"kitchen":
			return KITCHEN
		&"fridge":
			return FRIDGE
	return HOUSE


static func _pick(table: Array) -> Array:
	var total := 0
	for row: Array in table:
		total += int(row[1])
	if total <= 0:
		return []
	var roll := randi_range(1, total)
	for row: Array in table:
		roll -= int(row[1])
		if roll <= 0:
			return row
	return []
