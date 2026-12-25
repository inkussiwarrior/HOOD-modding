class_name RecyclerCatalog
extends Object

## What the Recycler ([GarbageGrinder]) makes from each item: one table for
## the hopper, the E Inspect list (`grinder` window) and the held-item hint.
##
## A row in [constant RECIPES] wins; any other item falls back to its Item
## Manager scrap fields ([method ItemData.can_scrap]: `scrap_output_id` x
## `scrap_yield`, the parts the grinder always took). Outputs are crafting
## material ids, worth well under the item's sell value. Money printers are
## not in the table: they give back half of their build recipe ([method
## printer_outputs]). Never taken, whatever the table says: money, other
## hands-only things (money bags), printer racks, valuables and quest goods
## ([method refusal]).

## item id -> { material id: count } per unit.
const RECIPES := {
	# Kitchen and appliances.
	&"microwave": {&"sheet_metal": 1, &"electrical_component": 1, &"glass_pane": 1},
	&"oven": {&"sheet_metal": 1, &"metal_scrap": 3, &"electrical_component": 1},
	&"stove": {&"sheet_metal": 2, &"metal_scrap": 2, &"electrical_component": 1},
	&"fridge": {&"sheet_metal": 1, &"circuit_wire": 2, &"plastic_shard": 2},
	&"store_drinks_fridge": {&"sheet_metal": 2, &"glass_pane": 2, &"circuit_wire": 2, &"electrical_component": 1},
	&"coffee_machine": {&"sheet_metal": 1, &"electrical_component": 3, &"plastic_shard": 2},
	&"water_cooler": {&"plastic_shard": 3, &"circuit_wire": 1},
	&"cash_register": {&"electrical_component": 1, &"plastic_shard": 2, &"metal_scrap": 1},
	&"radio": {&"electrical_component": 1, &"plastic_shard": 1},
	&"frying_pan": {&"metal_scrap": 3},
	&"stockpot": {&"metal_scrap": 4},
	&"prep_table": {&"sheet_metal": 1, &"screw_bag": 1},
	# Lights.
	&"lamp": {&"circuit_wire": 1, &"glass_pane": 1, &"metal_scrap": 1},
	&"floor_lamp": {&"circuit_wire": 1, &"glass_pane": 1, &"metal_scrap": 2},
	&"cozy_lantern": {&"glass_pane": 1, &"metal_scrap": 1},
	&"canabis_light": {&"circuit_wire": 1, &"electrical_component": 1, &"glass_pane": 1},
	# Metal furniture and shop fittings.
	&"file_cabinet_small": {&"metal_scrap": 3},
	&"file_cabinet_largest": {&"sheet_metal": 1, &"metal_scrap": 1},
	&"shelf_unit": {&"sheet_metal": 1},
	&"shelf_unit_tall": {&"sheet_metal": 1, &"metal_scrap": 2, &"screw_bag": 1},
	&"cash_safe": {&"sheet_metal": 2, &"metal_scrap": 3},
	&"store_gondola": {&"sheet_metal": 3, &"screw_bag": 2},
	&"store_sale_shelf": {&"sheet_metal": 2, &"screw_bag": 2},
	&"stool_red": {&"metal_scrap": 1, &"plastic_shard": 1},
	&"conference_chair": {&"metal_scrap": 1, &"plastic_shard": 2},
	&"whiteboard": {&"metal_scrap": 2, &"plastic_shard": 2},
	&"crafting_table_kit": {&"metal_scrap": 3, &"screw_bag": 2, &"gear": 1},
	&"electronics_bench_kit": {&"metal_scrap": 2, &"circuit_wire": 2, &"screw_bag": 1, &"electrical_component": 1},
	# Grow gear.
	&"canabis_pot_empty": {&"plastic_shard": 2},
	&"canabis_jerrycan": {&"plastic_shard": 2},
	&"canabis_jar_empty": {&"glass_pane": 1},
	&"canabis_dry_rack": {&"metal_scrap": 3, &"screw_bag": 1},
	&"canabis_packaging_station": {&"metal_scrap": 2, &"electrical_component": 1, &"gear": 1},
	# Tools.
	&"drill": {&"gear": 2, &"electrical_component": 1, &"battery": 1, &"plastic_shard": 1},
	&"gas_can": {&"metal_scrap": 2},
	&"lockpick": {&"metal_scrap": 2},
	&"advanced_lockpick": {&"metal_scrap": 3, &"gear": 1},
	# Weapons.
	&"knife": {&"metal_scrap": 1},
	&"police_baton": {&"metal_scrap": 2, &"plastic_shard": 1},
	&"pistol": {&"metal_scrap": 4, &"gear": 1, &"screw_bag": 1},
	&"shotgun": {&"metal_scrap": 6, &"gear": 2},
	&"rifle": {&"metal_scrap": 8, &"gear": 3, &"screw_bag": 2},
	# Hard hats and junk you wear.
	&"basic_helmet": {&"plastic_shard": 2, &"metal_scrap": 2},
	&"hard_hat": {&"plastic_shard": 2},
	&"traffic_cone": {&"plastic_shard": 1},
	&"saucepan_hat": {&"metal_scrap": 1},
	&"bucket_head": {&"metal_scrap": 1},
}

## A street [TrashBag] (a carried prop, not an item) thrown on top: `picks`
## rolls on `table`, each row [material id, weight, Vector2i(min, max)];
## rolls of the same material add up. Kept cheap on purpose (about $4 a bag
## at the scrapper, $5 at sell value) next to the Trash Collector job ($15 a
## bag plus its base pay), and a recycled bag is gone until the next morning
## like one down the chute ([method TrashBag.server_dump]).
const TRASH_BAG := {
	"picks": Vector2i(1, 2),
	"table": [
		[&"plastic_shard", 6, Vector2i(1, 3)],
		[&"metal_scrap", 6, Vector2i(1, 2)],
		[&"screw_bag", 2, Vector2i(1, 1)],
		[&"glass_pane", 1, Vector2i(1, 1)],
		[&"battery", 1, Vector2i(1, 1)],
	],
}

## Toast lines for a refused item (to the player who threw it).
const NO_RECIPE := "Can't recycle that."
const UNPAID := "Pay for it first."
const NOT_EMPTY := "Empty it first."
## HUD readout holding a trash bag at the machine.
const TRASH_HINT := "-> A few random materials"


## { material id: count } for one trash bag, rolled on [constant TRASH_BAG]
## with [param rng] (a fresh random one when null).
static func trash_bag_outputs(rng: RandomNumberGenerator = null) -> Dictionary:
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
	var rows: Array = TRASH_BAG["table"]
	var total := 0
	for row: Array in rows:
		total += int(row[1])
	var out := {}
	if total <= 0:
		return out
	var picks: Vector2i = TRASH_BAG["picks"]
	for _i in rng.randi_range(picks.x, picks.y):
		var at := rng.randi_range(1, total)
		for row: Array in rows:
			at -= int(row[1])
			if at > 0:
				continue
			var id := StringName(row[0])
			var amount: Vector2i = row[2]
			if ItemDB.has_item(id):
				out[id] = int(out.get(id, 0)) + rng.randi_range(amount.x, amount.y)
			break
	return out


## Server: why [param bag] is spat back out, or "" when it is taken. Bags
## piled at the dump (`pays` off) never count for anything, here neither; a
## dumped bag is already gone.
static func trash_refusal(bag: TrashBag) -> String:
	if bag == null or bag.dumped or not bag.pays:
		return NO_RECIPE
	return ""


## { material id: count } for [param count] units of [param id]; empty when
## the recycler does not take it.
static func outputs_for(id: StringName, count: int = 1) -> Dictionary:
	var item := ItemDB.get_item(id)
	if item == null or count <= 0:
		return {}
	var per: Dictionary = {}
	if MoneyPrinterCatalog.is_printer(id):
		per = printer_outputs(id)
	elif blocked(item):
		return {}
	else:
		per = RECIPES.get(id, {})
	if per.is_empty() and item.can_scrap() and not MoneyPrinterCatalog.is_printer(id):
		per = {item.scrap_output_id: item.scrap_yield()}
	var out := {}
	for mat: Variant in per:
		if ItemDB.has_item(StringName(mat)) and int(per[mat]) > 0:
			out[StringName(mat)] = int(per[mat]) * count
	return out


## Never recycled: cash, hands-only things (money bags; money printers have
## their own rule in [method outputs_for]), valuables (product, parcels,
## weed), anything else with money_printer in its id (racks).
static func blocked(item: ItemData) -> bool:
	return item == null or GameState.is_cash(item.id) or item.is_carry_only() \
		or item.category == ItemData.Category.VALUABLE \
		or String(item.id).begins_with("money_printer")


## { material id: count } one money printer [param id] gives back: half of
## each material of the cheapest recipe that builds it (by the materials'
## sell value; Zakaria's today), rounded down but at least 1 of every
## material the recipe takes. Read from the recipe resources, so it follows
## any recipe change; never more than the build cost, so building and
## recycling never pays. Empty when no recipe builds it.
static func printer_outputs(id: StringName) -> Dictionary:
	var recipe := printer_recipe(id)
	if recipe == null:
		return {}
	var per_unit := maxi(recipe.output_count, 1)
	var inputs := recipe.get_all_inputs()
	var out := {}
	for mat: Variant in inputs:
		var used := int(inputs[mat])
		if used > 0:
			out[StringName(mat)] = maxi(used / (2 * per_unit), 1)
	return out


## The cheapest [RecipeData] (materials at sell value) whose output is
## [param id], or null. A printer does not remember where it was built, so
## the cheap recipe counts (no build-cheap, scrap-dear loop).
static func printer_recipe(id: StringName) -> RecipeData:
	var best: RecipeData = null
	var best_worth := 0
	for value: Variant in ItemDB.recipes.values():
		var recipe := value as RecipeData
		if recipe == null or recipe.output_id != id:
			continue
		var worth := 0
		var inputs := recipe.get_all_inputs()
		for mat: Variant in inputs:
			var item := ItemDB.get_item(StringName(mat))
			worth += (item.sell_value if item != null else 0) * int(inputs[mat])
		worth = worth / maxi(recipe.output_count, 1)
		if best == null or worth < best_worth or (worth == best_worth and String(recipe.id) < String(best.id)):
			best = recipe
			best_worth = worth
	return best


## Server: why [param pickup] is spat back out, or "" when it is taken.
static func refusal(pickup: ItemPickup) -> String:
	if pickup == null:
		return NO_RECIPE
	if pickup.unpaid != "":
		return UNPAID
	if pickup.has_meta(&"quest_keep") or pickup.has_meta(&"quest_no_save"):
		return NO_RECIPE
	if outputs_for(pickup.item_id, pickup.count).is_empty():
		return NO_RECIPE
	if pickup.is_cookware() and not pickup.to_save_contents().is_empty():
		return NOT_EMPTY
	return ""


## Every recyclable item at [param tier] or below, by name: [ItemData].
static func items(tier: int = 99) -> Array[ItemData]:
	var out: Array[ItemData] = []
	for item: ItemData in ItemDB.items.values():
		if item == null or item.unlock_tier > tier:
			continue
		if not outputs_for(item.id).is_empty():
			out.append(item)
	out.sort_custom(func(a: ItemData, b: ItemData) -> bool:
		return a.display_name < b.display_name)
	return out


## "2 Sheet Metal + Glass Pane" for [param outputs] ([method outputs_for]),
## in the current language.
static func outputs_text(outputs: Dictionary) -> String:
	var parts: PackedStringArray = []
	for mat: Variant in outputs:
		var item := ItemDB.get_item(StringName(mat))
		var name := Loc.text(item.display_name) if item != null else String(mat)
		var n := int(outputs[mat])
		parts.append(name if n == 1 else "%d %s" % [n, name])
	return " + ".join(parts)
