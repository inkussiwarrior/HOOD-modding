class_name StoreCatalog
extends RefCounted

## What a bought business sells and what a Stock.gom box of it costs. The
## products are the real items its vendor sells ([Npc] stock lists), so the
## shelves ([StoreShelf]), the till and the order app all speak item ids.
## [Stores] owns the live numbers; this is data only.
##
## Each product row: `id` (item id), `name`, `cost` (one box, family bank),
## `units` (per box), `price` (one unit on the shelf and at the till).
## A box is [constant BOX_SCALE] carries' worth at [constant BULK_DISCOUNT]
## off each unit.

## A full stock bar on the Stock.gom cards: this many boxes of the product.
const FULL_BOXES := 4
## A Stock.gom box holds this many times a carry's worth ([method box_units])...
const BOX_SCALE := 3
## ...and each unit in it orders this much cheaper ([method product]).
const BULK_DISCOUNT := 0.1
## Stock boxes one van brings (they stack three high in the cargo bay).
const MAX_BOXES := 32
const VAN_SECONDS := Vector2(60.0, 120.0)
## Off-screen sales: one customer every this many real seconds while the
## shop has stock and nobody is close enough to see the floor.
const SALE_EVERY := Vector2(22.0, 40.0)
## Players this close get walking customers instead of off-screen sales.
const LIVE_RADIUS := 70.0
const MAX_CUSTOMERS := 3
const CUSTOMER_EVERY := Vector2(14.0, 28.0)
const LOG_SIZE := 10
## Ordering a cheap unit costs about this share of its shelf price...
const WHOLESALE := 0.5
## ...and no unit ever costs more than this to order. Dear goods (printer
## racks, guns, kitchens) bend toward it instead of paying their share, so a
## $480 rack orders at ~$59 and a $16 can of beans at ~$7.5 ([method unit_cost]).
const MAX_UNIT_COST := 60

const KIND_OF := {
	&"hardware_downtown": &"hardware",
	&"bodega": &"bodega", &"grocery_terrace": &"bodega", &"gas_terrace": &"bodega",
	&"clothing_terrace": &"clothing", &"clothing_downtown": &"clothing",
	&"furniture_downtown": &"furniture",
	&"gunshop": &"bodega",
	&"pizzeria": &"pizzeria",
	&"pizzeria_midtown": &"pizzeria", &"clothing_midtown": &"clothing", &"gas_midtown": &"bodega",
	&"gunshop_narrows": &"gunshop", &"bodega_narrows": &"bodega",
	&"grocery_quay": &"bodega",
}

## Bodega-kind shops that are gas stations: they also stock
## [constant Npc.GAS_STATION_EXTRA] (the gas can).
const GAS_STATIONS: Array[StringName] = [&"gas_terrace", &"gas_midtown"]

## Corner-shop shelf when ItemDB is not up (editor previews).
const BODEGA_FALLBACK: Array[StringName] = [
	&"canned_beans", &"instant_noodles", &"water_bottle", &"energy_drink", &"coffee",
]


static func kind_of(business: StringName) -> StringName:
	return KIND_OF.get(business, &"")


## Item ids a shop of [param business]'s kind stocks.
static func product_ids(business: StringName) -> Array[StringName]:
	var source: Array[StringName] = []
	match kind_of(business):
		&"hardware":
			source = Npc.HARDWARE_STOCK
		&"gunshop":
			source = Npc.GUN_STOCK
		&"pizzeria":
			source = Npc.PIZZERIA_STOCK
		&"furniture":
			source = FurnitureCatalog.all_ids()
		&"clothing":
			source = ClothingCatalog.all_ids()
		&"bodega":
			source = _food_ids().duplicate()
			if GAS_STATIONS.has(business):
				source.append_array(Npc.GAS_STATION_EXTRA)
	var out: Array[StringName] = []
	for id: StringName in source:
		if not out.has(id):
			out.append(id)
	return out


static func _food_ids() -> Array[StringName]:
	if Engine.is_editor_hint():
		return BODEGA_FALLBACK
	var out: Array[StringName] = []
	for entry: Variant in ItemDB.items_in_category(ItemData.Category.FOOD):
		var item := entry as ItemData
		if item == null or item.id == &"" or Npc.PIZZERIA_ONLY.has(item.id) \
				or Npc.NOT_SOLD_FOOD.has(item.id) or Npc.BAR_ONLY.has(item.id):
			continue
		out.append(item.id)
	return out


## One unit's shelf / till price.
static func unit_price(id: StringName) -> int:
	return Npc.shop_price(ItemDB.get_item(id))


## What one unit costs to order: [constant WHOLESALE] of the shelf price for
## cheap goods, easing into [constant MAX_UNIT_COST] for dear ones (never
## over it, and a dearer item never orders cheaper than a cheaper one).
static func unit_cost(id: StringName) -> float:
	var price := float(unit_price(id))
	return MAX_UNIT_COST * (1.0 - exp(-WHOLESALE * price / MAX_UNIT_COST))


## Units in one Stock.gom box: [constant BOX_SCALE] carries' worth (24 cans,
## 6 couches, 3 shirts).
static func box_units(id: StringName) -> int:
	return old_box_units(id) * BOX_SCALE


## A box before boxes grew: a couple of big things, a handful of small ones.
## Orders saved back then still arrive with these ([method Stores.from_save_dict]).
static func old_box_units(id: StringName) -> int:
	var item := ItemDB.get_item(id)
	if item == null:
		return 1
	if item.is_carry_only() or item.is_placeable() or item.is_gun():
		return 2
	return clampi(item.max_stack, 1, 8)


## Units of [param id] that fill its stock bar on the Stock.gom cards.
static func full_units(id: StringName) -> int:
	return box_units(id) * FULL_BOXES


## Rows of every line the shop stocks. Walks [method product_ids] once (each
## [method product] call walks it again: the furniture store's 66 lines cost
## 2.4 ms a list that way on the dev PC).
static func products(business: StringName) -> Array:
	var out: Array = []
	for id: StringName in product_ids(business):
		var row := _product_row(id)
		if not row.is_empty():
			out.append(row)
	return out


static func product(business: StringName, id: StringName) -> Dictionary:
	if not product_ids(business).has(id):
		return {}
	return _product_row(id)


static func _product_row(id: StringName) -> Dictionary:
	var item := ItemDB.get_item(id)
	if item == null:
		return {}
	var units := box_units(id)
	var price := unit_price(id)
	return {
		"id": id,
		"name": item.display_name,
		"units": units,
		"price": price,
		"cost": clampi(roundi(unit_cost(id) * (1.0 - BULK_DISCOUNT) * units), 1, MAX_UNIT_COST * units),
	}


static func basket_cost(business: StringName, basket: Dictionary) -> int:
	var total := 0
	for key: Variant in basket:
		total += int(product(business, StringName(key)).get("cost", 0)) * maxi(0, int(basket[key]))
	return total


static func basket_boxes(basket: Dictionary) -> int:
	var total := 0
	for key: Variant in basket:
		total += maxi(0, int(basket[key]))
	return total


# --------------------------------------------------------------------------
# Fit-out (Customize store, [StoreBuildController])
# --------------------------------------------------------------------------

## Sale shelves standing in one shop, placed and stock fixtures together.
const MAX_SHELVES := 8
## Each sale shelf past the first sells this much faster.
const SHELF_BOOST := 0.15
## Side quest after buying a shop: shelves to place and boxes to order.
const SETUP_SHELVES := 2
const SETUP_BOXES := 2
const SHELF_ITEM := &"store_sale_shelf"
## Fit-out pieces that are [StoreShelf]s: they sell stock and count as shelves.
const SHELF_ITEMS: Array[StringName] = [SHELF_ITEM, &"store_drinks_fridge", &"store_gondola"]
## Taking a placed piece back out refunds this share of its price.
const REFUND := 0.5

const FITOUT_TABS: Array[Array] = [
	[&"shelves", "SHELVES"], [&"furniture", "FURNITURE"], [&"decor", "DECOR"],
	[&"paintings", "PAINTINGS"], [&"carpets", "CARPETS"],
]
## What the Customize store panel sells. `price` is what placing one costs.
## `not_kinds` (optional): shop kinds ([constant KIND_OF]) whose panel never
## sells the piece ([method fitout_allowed]); a piece already placed there
## from an old save stays and still refunds.
const FITOUT: Array[Dictionary] = [
	{"item": &"store_sale_shelf", "tab": &"shelves", "price": 450},
	# Batch 13: no drinks to chill at Downtown Hardware or the furniture store.
	{"item": &"store_drinks_fridge", "tab": &"shelves", "price": 600, "not_kinds": [&"hardware", &"furniture"]},
	{"item": &"store_gondola", "tab": &"shelves", "price": 650},
	{"item": &"table", "tab": &"furniture", "price": 120},
	{"item": &"table_2", "tab": &"furniture", "price": 160},
	{"item": &"table_3", "tab": &"furniture", "price": 140},
	{"item": &"table_small", "tab": &"furniture", "price": 80},
	{"item": &"table_small_2", "tab": &"furniture", "price": 70},
	{"item": &"chair_3", "tab": &"furniture", "price": 60},
	{"item": &"chair_4", "tab": &"furniture", "price": 50},
	{"item": &"stool_red", "tab": &"furniture", "price": 40},
	{"item": &"armchair", "tab": &"furniture", "price": 180},
	{"item": &"couch", "tab": &"furniture", "price": 300},
	{"item": &"fridge", "tab": &"furniture", "price": 380},
	{"item": &"coffee_machine", "tab": &"furniture", "price": 220},
	{"item": &"water_cooler", "tab": &"furniture", "price": 150},
	{"item": &"file_cabinet_small", "tab": &"furniture", "price": 90},
	{"item": &"plant", "tab": &"decor", "price": 60},
	{"item": &"plant_2", "tab": &"decor", "price": 70},
	{"item": &"plant_3", "tab": &"decor", "price": 90},
	{"item": &"lamp", "tab": &"decor", "price": 80},
	{"item": &"cozy_lantern", "tab": &"decor", "price": 60},
	{"item": &"radio", "tab": &"decor", "price": 70},
	{"item": &"whiteboard", "tab": &"decor", "price": 110},
	{"item": &"painting_1", "tab": &"paintings", "price": 180},
	{"item": &"painting_2", "tab": &"paintings", "price": 120},
	{"item": &"painting_3", "tab": &"paintings", "price": 140},
	{"item": &"painting_4", "tab": &"paintings", "price": 220},
	{"item": &"painting_5", "tab": &"paintings", "price": 200},
	{"item": &"carpet_1", "tab": &"carpets", "price": 120},
	{"item": &"carpet_2", "tab": &"carpets", "price": 140},
	{"item": &"carpet_3", "tab": &"carpets", "price": 100},
	{"item": &"carpet_4", "tab": &"carpets", "price": 150},
	{"item": &"carpet_5", "tab": &"carpets", "price": 180},
	{"item": &"carpet_6", "tab": &"carpets", "price": 130},
]


static func fitout_row(item: StringName) -> Dictionary:
	for row: Dictionary in FITOUT:
		if StringName(row["item"]) == item:
			return row
	return {}


## Rows of [param tab]; with a [param business], only what its panel sells
## ([method fitout_allowed]).
static func fitout_rows(tab: StringName, business: StringName = &"") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Dictionary in FITOUT:
		if StringName(row["tab"]) == tab and (business == &"" or fitout_allowed(business, StringName(row["item"]))):
			out.append(row)
	return out


## The Customize store panel of [param business] sells [param item]: a FITOUT
## row whose `not_kinds` leaves its kind out.
static func fitout_allowed(business: StringName, item: StringName) -> bool:
	var row := fitout_row(item)
	return not row.is_empty() and not (row.get("not_kinds", []) as Array).has(kind_of(business))


static func is_shelf_item(item: StringName) -> bool:
	return SHELF_ITEMS.has(item)


## Rugs ([member ItemData.floor_cover]) only clash with rugs.
static func is_rug(item: StringName) -> bool:
	var data := ItemDB.get_item(item)
	return data != null and data.floor_cover


## Customers per shop ([method traffic]), tuned so a normal day (four shelves,
## everything stocked, no upgrades) pays the shop's REAL ESTATE price back in
## about eight in-game days, protection included (smoke `_test_shop_balance`,
## tools/shop_day_sim.gd). Missing shops are 1.0.
const TRAFFIC := {
	# Food: cheap baskets, a steady stream.
	&"grocery_terrace": 1.76, &"bodega": 1.61, &"gas_terrace": 1.53, &"gunshop": 1.74,
	&"gas_midtown": 1.83, &"bodega_narrows": 1.43, &"grocery_quay": 1.35,
	&"pizzeria": 0.66, &"pizzeria_midtown": 0.92,
	# Dear ranges: fewer, bigger customers.
	&"hardware_downtown": 0.54, &"clothing_terrace": 0.37, &"clothing_downtown": 0.53,
	&"clothing_midtown": 0.59, &"furniture_downtown": 0.24, &"gunshop_narrows": 0.30,
}
## Lines in stock a shop needs for full custom ([method variety_mult]).
const VARIETY := 10
## Crew gear on a shop's shelves that walk-in customers never buy (printer
## racks: Downtown Hardware stocks them for the crew at order cost).
const CREW_ONLY: Array[StringName] = [
	&"money_printer_rack_small", &"money_printer_rack_medium", &"money_printer_rack_large",
]

## Sales speed from the shelves on the floor: none sells nothing.
static func shelf_mult(shelves: int) -> float:
	if shelves <= 0:
		return 0.0
	return 1.0 + SHELF_BOOST * float(mini(shelves, MAX_SHELVES) - 1)


## How often customers come to [param business]: its shelves, its Word of
## Mouth level and its own [method traffic].
## [param stocked] is how many of its lines customers can buy are in stock
## (-1: all of them, [method variety_mult]).
static func sale_pace(business: StringName, shelves: int, customers_level: int, stocked: int = -1) -> float:
	return shelf_mult(shelves) * customer_mult(customers_level) * traffic(business) 			* variety_mult(business, stocked)


## Customers come for a range: a shop with fewer than [constant VARIETY] lines
## in stock (or its whole range, if smaller) sees that share of them. Stocking
## only the dearest line no longer pays more than a full shop.
static func variety_mult(business: StringName, stocked: int) -> float:
	if stocked < 0:
		return 1.0
	var need := mini(VARIETY, customer_lines(business))
	return clampf(float(stocked) / float(need), 0.0, 1.0) if need > 0 else 0.0


## Lines of [param business] walk-in customers buy ([method customers_buy]).
static func customer_lines(business: StringName) -> int:
	var n := 0
	for item: StringName in product_ids(business):
		if customers_buy(item):
			n += 1
	return n


## How busy [param business] is next to a corner shop (1.0): a shop with a dear
## range gets fewer, bigger customers ([constant TRAFFIC]).
static func traffic(business: StringName) -> float:
	return float(TRAFFIC.get(business, 1.0))


## Walk-in customers buy [param item]: not the [constant CREW_ONLY] gear, which
## stays on the shelf for the crew.
static func customers_buy(item: StringName) -> bool:
	return not CREW_ONLY.has(item)


## Most units of [param item] one customer takes: one pocket stack, at most
## three (three cans, one jacket, one stove).
static func sale_units_max(item: StringName) -> int:
	var data := ItemDB.get_item(item)
	return clampi(data.max_stack, 1, 3) if data != null else 3


# --------------------------------------------------------------------------
# Shop perks (TILL OS Upgrades.exe)
# --------------------------------------------------------------------------

const PERK_PROFIT := &"profit"
const PERK_DELIVERY := &"delivery"
const PERK_CUSTOMERS := &"customers"
## `step` is the gain per level, `cost` the first level's price (each next
## level costs one more step of it). `effect` is the card's bottom line, the
## gain in percent filled in ([method perk_effect]). Batch 9 doubled every
## upgrade price (smoke `_test_store_upgrade_prices` keeps the old ones);
## batch 10 set Hire Employee back to $35,000 ([constant EMPLOYEE_COST]).
const PERKS: Array[Dictionary] = [
	{"id": PERK_PROFIT, "name": "Better Margins", "blurb": "Every sale rings up more cash.",
		# TRANSLATORS: shop upgrade card, small line under the name (about 22 characters fit). %d%% is the gain, e.g. +20%.
		"effect": "+%d%% profit per sale", "step": 0.10, "levels": 5, "cost": 3000},
	{"id": PERK_DELIVERY, "name": "Express Freight", "blurb": "The stock van gets here sooner.",
		# TRANSLATORS: shop upgrade card, small line under the name (about 22 characters fit). %d%% is how much sooner the stock van arrives.
		"effect": "+%d%% faster delivery", "step": 0.15, "levels": 4, "cost": 2400},
	{"id": PERK_CUSTOMERS, "name": "Word of Mouth", "blurb": "More customers walk in, more often.",
		# TRANSLATORS: shop upgrade card, small line under the name (about 22 characters fit). %d%% is the gain, e.g. +30%.
		"effect": "+%d%% more customers", "step": 0.15, "levels": 5, "cost": 3600},
]


## Hired staff (Upgrades.exe EMPLOYEE branch, [StoreEmployeeNpc]): one level,
## bought once per shop with a name ([method Stores.server_hire]). Batch 10
## set it at $35,000 (no longer the batch 9 doubling).
const PERK_EMPLOYEE := &"employee"
const EMPLOYEE_COST := 35000
## Longest name a player may give their employee (characters).
const EMPLOYEE_NAME_MAX := 20
const EMPLOYEE_PERK := {"id": PERK_EMPLOYEE, "name": "Hire Employee",
	"blurb": "Carries the van's boxes onto your shelves.",
	# TRANSLATORS: shop upgrade card, small line under the name (about 22 characters fit).
	"effect": "Restocks your shelves", "levels": 1, "costs": [EMPLOYEE_COST]}

## Under Hire Employee in its column ([ShopPerkTreeView]), each bought after
## the card above it (`after`, [method perk_requires]): his walk is
## [constant STOCK_SPEED_STEP] faster (and the off-screen stocking with it,
## [method Stores.employee_box_seconds]), then Auto Restock: a line sold out
## and he orders more through Stock.gom on his own ([method Stores.server_auto_restock]).
const PERK_STOCK_SPEED := &"stock_speed"
const PERK_AUTO_RESTOCK := &"auto_restock"
const STOCK_SPEED_STEP := 0.2
const STOCK_SPEED_COST := 10000
const AUTO_RESTOCK_COST := 50000
const STOCK_SPEED_PERK := {"id": PERK_STOCK_SPEED, "name": "Stocking Speed",
	"blurb": "Your employee carries the boxes faster.",
	# TRANSLATORS: shop upgrade card, small line under the name (about 22 characters fit). %d%% is the gain, e.g. +20%.
	"effect": "+%d%% stocking speed", "step": STOCK_SPEED_STEP, "levels": 1, "costs": [STOCK_SPEED_COST],
	"after": PERK_EMPLOYEE}
const AUTO_RESTOCK_PERK := {"id": PERK_AUTO_RESTOCK, "name": "Auto Restock",
	"blurb": "When a line sells out, your employee orders more from the family bank.",
	# TRANSLATORS: shop upgrade card, small line under the name (about 22 characters fit).
	"effect": "Auto-orders stock", "levels": 1, "costs": [AUTO_RESTOCK_COST],
	"after": PERK_STOCK_SPEED}
## The EMPLOYEE column, top to bottom.
const EMPLOYEE_BRANCH: Array[Dictionary] = [EMPLOYEE_PERK, STOCK_SPEED_PERK, AUTO_RESTOCK_PERK]


static func perk(id: StringName) -> Dictionary:
	for list: Array in [PERKS, EMPLOYEE_BRANCH, LAUNDER_PERKS]:
		for row: Dictionary in list:
			if StringName(row["id"]) == id:
				return row
	return {}


## The upgrade tree of [param business]: a laundering front
## ([method TurfCatalog.is_launder]) has only the laundering perks, every
## other shop the sales perks, and a shop the stock van serves
## ([method has_stock]) the EMPLOYEE branch after them ([constant EMPLOYEE_BRANCH]).
static func perks_for(business: StringName) -> Array[Dictionary]:
	if TurfCatalog.is_launder(business):
		return LAUNDER_PERKS
	if not has_stock(business):
		return PERKS
	var out: Array[Dictionary] = PERKS.duplicate()
	out.append_array(EMPLOYEE_BRANCH)
	return out


## The perk [param id] needs bought (to its last level) first, or &"": the
## card above it in its column when that is another perk.
static func perk_requires(id: StringName) -> StringName:
	return StringName(perk(id).get("after", &""))


## How much faster [param business]'s employee stocks at Stocking Speed
## [param level] (1.0 = his base pace).
static func stock_speed_mult(level: int) -> float:
	return 1.0 + perk_bonus(PERK_STOCK_SPEED, level)


## [param business] fills its shelves from Stock.gom van orders (every
## shop but a laundering front, which sells nothing): it can hire an employee.
static func has_stock(business: StringName) -> bool:
	return not TurfCatalog.is_launder(business) and not kind_of(business).is_empty() \
		and not product_ids(business).is_empty()


## A name typed for an employee, safe to save, send and draw: no control
## characters or square brackets, single spaces, at most
## [constant EMPLOYEE_NAME_MAX] characters. "" when nothing is left.
static func clean_employee_name(raw: String) -> String:
	var out := ""
	var space := false
	for i in raw.length():
		var code := raw.unicode_at(i)
		if code == 9 or code == 10 or code == 13:
			space = not out.is_empty()
			continue
		if code < 32 or code == 127 or (code >= 0x80 and code < 0xA0) \
				or raw[i] == "[" or raw[i] == "]" or raw[i] == "{" or raw[i] == "}" or raw[i] == "%":
			continue
		if raw[i] == " " or code == 0x3000 or code == 0xA0:
			space = not out.is_empty()
			continue
		if space:
			out += " "
			space = false
		out += raw[i]
	return out.substr(0, EMPLOYEE_NAME_MAX).strip_edges()


## Women's first names the endings in [constant FEMALE_ENDINGS] miss.
const FEMALE_FIRST_NAMES: PackedStringArray = ["dolores", "agnes", "doris", "iris", "alice",  # NO_TRANSLATE
	"grace", "rachel", "ruth", "carmen", "ingrid", "esther", "mercedes", "beatrice", "kim",
	"sue", "jane", "kate", "rose", "joy", "mary", "lucy", "nancy", "betty", "peggy", "judy"]
## Men's first names with a woman's ending.
const MALE_FIRST_NAMES: PackedStringArray = ["luca", "joshua", "ezra", "noah", "jonah", "elijah",  # NO_TRANSLATE
	"micah", "nikita", "sasha", "misha", "mustafa", "musa", "andrea", "dana", "costa", "garcia"]
const FEMALE_ENDINGS: PackedStringArray = ["a", "ette", "elle", "ine", "lyn", "een"]  # NO_TRANSLATE


## The hire card's first guess at [param raw]'s sex (the player can flip it):
## a JobsCatalog woman's name, else the first word's ending (Maria, Annette,
## Christine) or a short list of women's names (Dolores).
static func guess_female(raw: String) -> bool:
	var name := clean_employee_name(raw)
	if name.is_empty():
		return false
	if JobsCatalog.is_female_name(name):
		return true
	var first := name.get_slice(" ", 0).to_lower().rstrip(".,'\"")
	if first in ["mrs", "ms", "miss", "lady", "madam"]:  # NO_TRANSLATE
		return true
	if FEMALE_FIRST_NAMES.has(first):
		return true
	if MALE_FIRST_NAMES.has(first) or first.length() < 3:
		return false
	for ending: String in FEMALE_ENDINGS:
		if first.ends_with(ending):
			return true
	return false


## Price of the next level after [param level] (0 = buying level 1): the
## row's `costs` list when it has one, else `cost` x the level.
static func perk_cost(id: StringName, level: int) -> int:
	var spec := perk(id)
	var costs: Array = spec.get("costs", [])
	if not costs.is_empty():
		return int(costs[clampi(level, 0, costs.size() - 1)])
	return int(spec.get("cost", 0)) * (level + 1)


static func perk_bonus(id: StringName, level: int) -> float:
	return float(perk(id).get("step", 0.0)) * float(maxi(level, 0))


## English effect line for a gain of [param bonus] ("+20% profit per sale").
static func perk_effect(id: StringName, bonus: float) -> String:
	var effect := String(perk(id).get("effect", "+%d%%"))
	# A plain line (Hire Employee) has no gain to fill in.
	if not effect.contains("%"):
		return effect
	return effect % roundi(bonus * 100.0)


## The card's effect line at [param level] (English; drawn through
## [method Loc.text]): laundering perks show the batch they give, the rest
## their gain ([method perk_effect]).
static func perk_effect_at(id: StringName, level: int) -> String:
	match id:
		PERK_LAUNDER_LIMIT:
			return String(perk(id).get("effect", "%s")) % GameState.format_money(launder_limit(&"", level, true))
		PERK_LAUNDER_SPEED:
			return String(perk(id).get("effect", "%d")) % launder_minutes(&"", level, true)
	return perk_effect(id, perk_bonus(id, level))


static func profit_mult(level: int) -> float:
	return 1.0 + perk_bonus(PERK_PROFIT, level)


static func delivery_mult(level: int) -> float:
	return maxf(0.3, 1.0 - perk_bonus(PERK_DELIVERY, level))


static func customer_mult(level: int) -> float:
	return 1.0 + perk_bonus(PERK_CUSTOMERS, level)


# --------------------------------------------------------------------------
# Laundering (TILL OS LAUNDER, [Stores] batches)
# --------------------------------------------------------------------------

const PERK_LAUNDER_LIMIT := &"launder_limit"
const PERK_LAUNDER_SPEED := &"launder_speed"
## A laundering front's batch: [constant LAUNDER_LIMITS] by its limit perk
## level, [constant LAUNDER_MINUTES] minus one per speed level.
const LAUNDER_LIMITS: Array[int] = [2000, 3000, 4000, 5500, 7500, 10000]
const LAUNDER_MINUTES := 15
## Any other owned shop launders a small, slow batch, with no perks for it.
const SIDE_LAUNDER_LIMIT := 1000
const SIDE_LAUNDER_MINUTES := 30
## The laundromat's tree ([method perks_for]). `costs` is each level's price.
const LAUNDER_PERKS: Array[Dictionary] = [
	{"id": PERK_LAUNDER_LIMIT, "name": "Laundering Limit", "blurb": "Bigger loads go through the machines.",
		# TRANSLATORS: laundromat upgrade card, small line under the name (about 22 characters fit). %s is money, e.g. $3000.
		"effect": "%s per batch", "levels": 5, "costs": [7000, 10000, 14000, 19000, 25000]},
	{"id": PERK_LAUNDER_SPEED, "name": "Laundering Speed", "blurb": "Every cycle runs a minute shorter.",
		# TRANSLATORS: laundromat upgrade card, small line under the name (about 22 characters fit). %d is minutes.
		"effect": "%d min per batch", "levels": 5, "costs": [3000, 3000, 3000, 3000, 3000]},
]


## Most cash one batch at [param business] takes, at limit perk [param level].
## [param front] forces the laundering front's numbers (perk cards).
static func launder_limit(business: StringName, level: int, front: bool = false) -> int:
	if not front and not TurfCatalog.is_launder(business):
		return SIDE_LAUNDER_LIMIT
	return LAUNDER_LIMITS[clampi(level, 0, LAUNDER_LIMITS.size() - 1)]


## Real minutes one batch at [param business] takes, at speed perk [param level].
static func launder_minutes(business: StringName, level: int, front: bool = false) -> int:
	if not front and not TurfCatalog.is_launder(business):
		return SIDE_LAUNDER_MINUTES
	return maxi(1, LAUNDER_MINUTES - clampi(level, 0, int(perk(PERK_LAUNDER_SPEED).get("levels", 0))))
