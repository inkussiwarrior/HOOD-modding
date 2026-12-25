class_name PerkCatalog
extends RefCounted

## Static data for the PERKS tab of the heist planner: six vertical chains
## (tools, weapons, throwables, armor, timer, profit). Perks in a column unlock strictly
## top to bottom and are paid for from the shared family bank.
##
## Column keys:
##   id      StringName, unique.
##   name    Header shown above the column.
##   kind    &"unlock" gates shop items, &"time" / &"profit" carry a % bonus.
##   perks   Ordered top → bottom.
##
## Perk keys:
##   id       StringName, unique across every column.
##   name     Card title.
##   blurb    One line for the hover tooltip.
##   item     (unlock columns) item id the perk lets the crew order.
##   price    Family bank cost. Ignored for default perks.
##   default  true → owned from the start.
##   soon     true → placeholder for something the game does not have yet.
##            Cannot be bought, and everything below it stays locked.
##   bonus    (time / profit columns) TOTAL bonus once this tier is owned,
##            e.g. 0.10 = +10 %. Tiers replace each other, they do not stack.

const KIND_UNLOCK := &"unlock"
const KIND_TIME := &"time"
const KIND_PROFIT := &"profit"

const COLUMNS: Array[Dictionary] = [
	{
		"id": &"tools",
		"name": "TOOLS",
		"kind": &"unlock",
		"perks": [
			{"id": &"tool_lockpick", "name": "Lockpick", "item": &"lockpick", "default": true,
				"blurb": "Opens doors, cars and ATMs."},
			{"id": &"tool_advanced_lockpick", "name": "Advanced Lockpick", "item": &"advanced_lockpick", "price": 5000,
				"blurb": "Half the hits on every lock."},
			{"id": &"tool_drill", "name": "Drill", "item": &"drill", "price": 15000,
				"blurb": "Opens shutters and vault doors. Sold at the black market."},
		],
	},
	{
		"id": &"weapons",
		"name": "WEAPONS",
		"kind": &"unlock",
		"perks": [
			{"id": &"weapon_pistol", "name": "Pistol", "item": &"pistol", "default": true,
				"blurb": "Starting sidearm."},
			{"id": &"weapon_shotgun", "name": "Shotgun", "item": &"shotgun", "price": 8000,
				"blurb": "Close-range shotgun."},
			# The rifle sits above the placeholders: a `soon` perk keeps
			# everything below it locked, and the rifle is a real gun.
			{"id": &"weapon_rifle", "name": "Rifle", "item": &"rifle", "price": 45000,
				"blurb": "Full-auto assault rifle."},
			{"id": &"weapon_smg", "name": "SMG", "price": 60000, "soon": true,
				"blurb": "Coming soon."},
			{"id": &"weapon_sniper", "name": "Sniper", "price": 90000, "soon": true,
				"blurb": "Coming soon."},
		],
	},
	{
		"id": &"throwables",
		"name": "THROWABLES",
		"kind": &"unlock",
		"perks": [
			{"id": &"throw_grenade", "name": "Grenade", "item": &"grenade", "price": 10000,
				"blurb": "Frag grenades at the black market."},
			{"id": &"throw_trap_bomb", "name": "Trap Bomb", "item": &"trap_bomb", "price": 18000,
				"blurb": "Wall traps at the black market. Whoever touches one goes boom."},
		],
	},
	{
		"id": &"armor",
		"name": "ARMOR",
		"kind": &"unlock",
		"perks": [
			{"id": &"armor_mask", "name": "Robber Mask", "item": &"robber_mask", "default": true,
				"blurb": "Cloth mask. 5% damage reduction."},
			{"id": &"armor_vest", "name": "Vest", "item": &"body_vest", "price": 4000,
				"blurb": "Light vest. 25% damage reduction."},
			{"id": &"armor_vest_medium", "name": "Medium Vest", "item": &"body_vest_medium", "price": 12000,
				"blurb": "Medium vest. 35% damage reduction."},
			{"id": &"armor_vest_heavy", "name": "Heavy Vest", "price": 30000, "soon": true,
				"blurb": "Coming soon."},
		],
	},
	{
		"id": &"timer",
		"name": "TIMER",
		"kind": &"time",
		"perks": [
			{"id": &"time_1", "name": "+5% Time", "price": 6000, "bonus": 0.05,
				"blurb": "Heist timer +5%."},
			{"id": &"time_2", "name": "+10% Time", "price": 12000, "bonus": 0.10,
				"blurb": "Heist timer +10%."},
			{"id": &"time_3", "name": "+15% Time", "price": 25000, "bonus": 0.15,
				"blurb": "Heist timer +15%."},
			{"id": &"time_4", "name": "+20% Time", "price": 50000, "bonus": 0.20,
				"blurb": "Heist timer +20%."},
			{"id": &"time_5", "name": "+30% Time", "price": 90000, "bonus": 0.30,
				"blurb": "Heist timer +30%."},
			{"id": &"time_6", "name": "+40% Time", "price": 150000, "bonus": 0.40,
				"blurb": "Heist timer +40%."},
		],
	},
	{
		"id": &"profit",
		"name": "PROFIT",
		"kind": &"profit",
		"perks": [
			{"id": &"profit_1", "name": "+5% Profit", "price": 8000, "bonus": 0.05,
				"blurb": "Heist payouts +5%."},
			{"id": &"profit_2", "name": "+10% Profit", "price": 20000, "bonus": 0.10,
				"blurb": "Heist payouts +10%."},
			{"id": &"profit_3", "name": "+20% Profit", "price": 45000, "bonus": 0.20,
				"blurb": "Heist payouts +20%."},
			{"id": &"profit_4", "name": "+25% Profit", "price": 80000, "bonus": 0.25,
				"blurb": "Heist payouts +25%."},
			{"id": &"profit_5", "name": "+50% Profit", "price": 200000, "bonus": 0.50,
				"blurb": "Heist payouts +50%."},
		],
	},
]


# --------------------------------------------------------------------------
# Lookups
# --------------------------------------------------------------------------

static func columns() -> Array[Dictionary]:
	return COLUMNS


static func column(id: StringName) -> Dictionary:
	for col: Dictionary in COLUMNS:
		if StringName(col.get("id", &"")) == id:
			return col
	return {}


## Every perk of one kind (&"unlock", &"time" or &"profit"), top to bottom.
static func perks_of_kind(kind: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for col: Dictionary in COLUMNS:
		if StringName(col.get("kind", &"")) != kind:
			continue
		for row: Variant in col.get("perks", []):
			out.append(row as Dictionary)
	return out


static func perk(id: StringName) -> Dictionary:
	for col: Dictionary in COLUMNS:
		for row: Variant in col.get("perks", []):
			if StringName((row as Dictionary).get("id", &"")) == id:
				return row as Dictionary
	return {}


static func has_perk(id: StringName) -> bool:
	return not perk(id).is_empty()


## The perk directly above this one, or &"" for the head of a column.
static func previous_perk(perk_id: StringName) -> StringName:
	var prev := &""
	for col: Dictionary in COLUMNS:
		prev = &""
		for row: Variant in col.get("perks", []):
			var id := StringName((row as Dictionary).get("id", &""))
			if id == perk_id:
				return prev
			prev = id
	return &""


static func is_default(perk_id: StringName) -> bool:
	return bool(perk(perk_id).get("default", false))


static func is_soon(perk_id: StringName) -> bool:
	return bool(perk(perk_id).get("soon", false))


static func price(perk_id: StringName) -> int:
	var row := perk(perk_id)
	if bool(row.get("default", false)):
		return 0
	return maxi(0, int(row.get("price", 0)))


static func bonus(perk_id: StringName) -> float:
	return float(perk(perk_id).get("bonus", 0.0))


## Perk that must be owned before `item_id` can be ordered. &"" = not gated.
static func perk_for_item(item_id: StringName) -> StringName:
	if item_id == &"":
		return &""
	for row: Dictionary in perks_of_kind(KIND_UNLOCK):
		if StringName(row.get("item", &"")) == item_id:
			return StringName(row.get("id", &""))
	return &""


