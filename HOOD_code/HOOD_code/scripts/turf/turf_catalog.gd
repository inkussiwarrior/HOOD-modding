class_name TurfCatalog
extends RefCounted

## Static data for [Turf]: the shops that pay protection and the districts
## the families fight over.

const KASTEL := &"kastel"
const HARBOUR := &"harbour"
const NEUTRAL := &"neutral"

## Shops. `vendor` is the shopkeeper's node name under Gameplay/Vendors,
## `owner` who collects at the start of a household. `income` is protection
## per in-game hour (one hour = 30 s); a bought shop pays [constant BOUGHT_RATE]
## times that. Harbour shops can't be bought until they're extorted.
## `price` (family bank, REAL ESTATE > SHOPS) went up x1.5 in Hot Fixes 0.14.24
## and x1.5 again in batch 9 (nearest $500; smoke `_test_estate_prices`).
## `for_sale: false` keeps a shop off REAL ESTATE (it still pays protection;
## a household that already bought one keeps it).
const BUSINESSES: Array[Dictionary] = [
	{
		"id": &"grocery_terrace", "name": "Save-Rite Market", "vendor": "GroceryVendor", "at": Vector3(-72.6, 6.3, -64.16),
		"owner": NEUTRAL, "income": 8, "price": 20500,
		"blurb": "Aisles of cans and a deli counter. Busy all day, nobody watches the back door.",
	},
	{
		"id": &"bodega", "name": "Corner Bodega", "vendor": "GasVendor", "at": Vector3(-15.27, 6.35, -70.85),
		"owner": HARBOUR, "income": 7, "price": 18000,
		"blurb": "Smokes and lottery tickets. Harbour Boys collect here Fridays.",
	},
	{
		"id": &"clothing_terrace", "name": "Terrace Threads", "vendor": "ClothingVendor", "at": Vector3(-58.8, 6.35, -41.15),
		"owner": NEUTRAL, "income": 5, "price": 13500,
		"blurb": "Knock-off jackets. Quiet money.",
	},
	{
		"id": &"gas_terrace", "name": "Nova Gas & Go", "vendor": "GasStationVendor", "at": Vector3(9.8, 6.3, -39.85),
		"owner": HARBOUR, "income": 7, "price": 18000,
		"blurb": "Two pumps and a counter full of snacks. Harbour fills its vans here for free.",
	},
	{
		"id": &"gunshop", "name": "Avenue Mini Mart", "vendor": "MartVendor", "at": Vector3(-60.15, 0.2, -16.85),
		"owner": HARBOUR, "income": 7, "price": 19000,
		"blurb": "Snacks, smokes and cold drinks on the Avenue. Harbour skims the register every week.",
	},
	{
		"id": &"hardware_downtown", "name": "Downtown Hardware", "vendor": "HardwareVendor2", "at": Vector3(-22.6, 0.2, -16.5),
		"owner": NEUTRAL, "income": 6, "price": 16000,
		"blurb": "Second hardware store. Nobody's claimed it yet.",
	},
	{
		"id": &"furniture_downtown", "name": "Downtown Furniture", "vendor": "FurnitureVendor2", "at": Vector3(-20.63, 0.2, 17.2),
		"owner": HARBOUR, "income": 6, "price": 17000,
		"blurb": "Showroom on the plaza. Harbour's front door downtown.",
	},
	{
		"id": &"pizzeria", "name": "Downtown Pizzeria", "vendor": "PizzaVendor", "at": Vector3(-7.8, 0.23, 24.77),
		"owner": NEUTRAL, "income": 5, "price": 14500, "for_sale": false,
		"blurb": "Best slice downtown. Cook would rather pay you than them.",
	},
	{
		"id": &"clothing_downtown", "name": "Downtown Clothing", "vendor": "ClothingVendor2", "at": Vector3(-40.1, 0.23, 44.95),
		"owner": HARBOUR, "income": 7, "price": 19000,
		"blurb": "Designer racks by the canal, Harbour cash in the back.",
	},
	{
		"id": &"pizzeria_midtown", "name": "Midtown Pizza", "vendor": "PizzaVendorMidtown", "at": Vector3(224.47, 0.35, 5.51),
		"owner": NEUTRAL, "income": 7, "price": 20500, "for_sale": false,
		"blurb": "Slices on Union Street for the office crowd. Lunch rush pays the rent twice.",
	},
	{
		"id": &"clothing_midtown", "name": "Liberty Threads", "vendor": "ClothingVendorMidtown", "at": Vector3(210.79, 0.35, 45.70),
		"owner": NEUTRAL, "income": 8, "price": 22500,
		"blurb": "Suits for the towers on Canal Street East.",
	},
	{
		"id": &"gas_midtown", "name": "Eastside Gas", "vendor": "GasStationVendorMidtown", "at": Vector3(314.00, 0.15, 39.15),
		"owner": HARBOUR, "income": 8, "price": 21500,
		"blurb": "Pumps at the corner of Grand and Canal. Harbour vans fill up for free.",
	},
	{
		"id": &"gunshop_narrows", "name": "Narrows Guns", "vendor": "GunVendorNarrows", "at": Vector3(268.61, 0.22, 81.05),
		"owner": HARBOUR, "income": 14, "price": 36000,
		"blurb": "A counter on Grand Avenue that arms the whole Narrows.",
	},
	{
		"id": &"bodega_narrows", "name": "Narrows Bodega", "vendor": "GasVendorNarrows", "at": Vector3(253.10, 0.18, 98.59),
		"owner": HARBOUR, "income": 6, "price": 16000,
		"blurb": "Smokes, cans and a back room the Harbour Boys count in.",
	},
	{
		"id": &"grocery_quay", "name": "Quay Grocery", "vendor": "GroceryVendorQuay", "at": Vector3(129.9, 0.2, 184.5),
		"owner": HARBOUR, "income": 5, "price": 14500,
		"blurb": "A lock-up turned corner shop on the quay car park. Noodles, smokes, cold cans, no questions.",
	},
	# A laundering front ([method is_launder]): sells nothing, earns next to
	# nothing; its TILL OS has no STOCK and launders bigger, faster batches
	# ([StoreCatalog] LAUNDER). `every_map`: on every world's list, also one
	# whose [TurfDistricts] names its own shops ([method businesses]); still
	# off REAL ESTATE until its vendor stands on the map ([method Turf.on_map]).
	# `rank`: on sale only from that Kastel rank on (its [UnlockCatalog]
	# `shop_<id>` row, sticky once reached; [method Turf.buy_blocker]).
	{
		"id": &"laundromat", "name": "Spin Cycle Laundromat", "vendor": "LaundromatVendor",
		# Brookhatten: the manager's spot in the back office of City/Interiors/Laundromat.
		"at": Vector3(-34.13, 0.17, 27.45),
		"owner": NEUTRAL, "income": 1, "price": 22500, "launder": true, "every_map": true,
		"rank": FamilyRanks.RANK_ENFORCER,
		# Story gate (batch 17): not on sale until Clean Money's "Buy the
		# laundromat" step is up (its rank step done), whatever the rank.
		"story": &"clean_rank", "story_lock": "Tino will tell you when it's time.",
		"blurb": "Coin washers, a broken dryer and a manager who never asks what's in the bag.",
	},
]

## A ranked business's [UnlockCatalog] row is this plus its id ([method unlock_of]).
const UNLOCK_PREFIX := "shop_"

const BOUGHT_RATE := 2.0
## Protection piles up to this many in-game hours, then the shop stops saving it.
const POT_HOURS := 12.0

## City split into a grid. Columns west to east (the fourth is Midtown,
## across the river), rows north (Heights) to south (Downtown, then the
## Narrows strip that only Midtown fills). `share` is Kastel's base hold, 0..1.
const COLUMNS: Array[float] = [-128.0, -48.0, 40.0, 128.0, 400.0]
const ROWS: Array[float] = [-134.0, -84.0, -34.0, 28.0, 84.0, 112.0]
const DISTRICTS: Array[Dictionary] = [
	{"id": &"kastel_yard", "name": "Kastel Yard", "col": 0, "row": 0, "share": 0.9},
	{"id": &"hilltop", "name": "Hilltop", "col": 1, "row": 0, "share": 0.65},
	{"id": &"water_works", "name": "Water Works", "col": 2, "row": 0, "share": 0.5},
	{"id": &"old_terrace", "name": "Old Terrace", "col": 0, "row": 1, "share": 0.7},
	{"id": &"terrace_market", "name": "Terrace Market", "col": 1, "row": 1, "share": 0.55},
	{"id": &"east_terrace", "name": "East Terrace", "col": 2, "row": 1, "share": 0.4},
	{"id": &"back_lots", "name": "Back Lots", "col": 0, "row": 2, "share": 0.3},
	{"id": &"plaza", "name": "Plaza", "col": 1, "row": 2, "share": 0.5},
	{"id": &"garage_row", "name": "Garage Row", "col": 2, "row": 2, "share": 0.35},
	{"id": &"canal_street", "name": "Canal Street", "col": 0, "row": 3, "share": 0.35},
	{"id": &"downtown", "name": "Downtown", "col": 1, "row": 3, "share": 0.3},
	{"id": &"harbour_yard", "name": "Harbour Yard", "col": 2, "row": 3, "share": 0.1},
	{"id": &"skyline_terrace", "name": "Skyline Terrace", "col": 3, "row": 0, "share": 0.3},
	{"id": &"bank_plaza", "name": "Bank Plaza", "col": 3, "row": 1, "share": 0.3},
	{"id": &"grand_avenue", "name": "Grand Avenue", "col": 3, "row": 2, "share": 0.35},
	{"id": &"canal_east", "name": "Canal Street East", "col": 3, "row": 3, "share": 0.2},
	{"id": &"the_narrows", "name": "The Narrows", "col": 3, "row": 4, "share": 0.05},
]

## Per Kastel shop (and minus per Harbour shop) in a district.
const SHOP_WEIGHT := 0.12
const BOUGHT_SHOP_BONUS := 0.06
const FLAT_WEIGHT := 0.05
const BUILDING_WEIGHT := 0.15
const KASTEL_HOLD := 0.55
const HARBOUR_HOLD := 0.45

## Flat raids ([method Turf.server_start_raid]): a Harbour crew hits one of
## the household's owned flats. Unlocked by this quest objective.
const RAID_UNLOCK := &"bank_10k"
## Home Turf's "Defend your place" row: finishes on a repelled raid. While it
## is open a raid is always on the clock ([method Turf.home_turf_waiting]).
const RAID_STORY_ROW := &"flat_defend"
## Real seconds of play after the unlock before the first raid.
const RAID_FIRST_IN := Vector2(60.0, 120.0)
## In-game days between raids after one is repelled (a day is 720 s, so
## 48-72 real minutes).
const RAID_EVERY_DAYS := Vector2(4.0, 6.0)
## Real seconds to the next raid after a lost one, until the crew repels one
## (Home Turf waits on that repel, so this one skips [constant ATTACK_GAP]).
const RAID_RETRY_IN := Vector2(240.0, 420.0)
## Real seconds of quiet after any Harbour hit on the household's places
## (a shop attack or a flat raid, whatever the result) before the next one
## may start. One gap for every place, so owning more never stacks them.
const ATTACK_GAP := 900.0
## A session (or a loaded save) starts with this much of that quiet.
const ATTACK_GAP_START := 600.0
## Real seconds from the call (a shop's keeper or the flat's neighbour rings
## every phone) to the crew showing up a short walk from the place
## ([method Turf.server_start_raid], [method Turf.server_ring]).
const CALL_TO_SPAWN := 5.0
## A raid or shop attack whose crew has nobody left near the place
## ([constant RAID_NEAR] m, or a player within reach of one of them) for
## [constant RAID_STRAY_SECONDS], once [constant RAID_ARRIVE_SECONDS] have
## passed, is over: stuck, lost or despawned on the way counts as repelled.
const RAID_ARRIVE_SECONDS := 120.0
const RAID_NEAR := 20.0
const RAID_STRAY_SECONDS := 20.0
## Raiders in the crew.
const RAID_CREW := 3
## Seconds a raider at the door needs to drill / pick it open.
const RAID_BREACH_SECONDS := 35.0
## Seconds a raider spends grabbing one target inside.
const RAID_GRAB_SECONDS := 4.0
## A target he has walked toward this long without reaching it (furniture in
## the way, nowhere to stand) is given up for the next one, or the way out.
const RAID_REACH_SECONDS := 30.0
## Share of each printer's pile they take, and at most this many item stacks.
const RAID_PRINTER_SHARE := 0.5
const RAID_STASH_STACKS := 2
## Raiders under this share of health run, dropping what they carry.
const RAID_FLEE_HEALTH := 0.35
## The raid is over after this many seconds: lost if loot leaves with them or
## they got inside untouched, repelled otherwise ([method Turf._raid_result]).
const RAID_LIMIT := 300.0
## Once the door gives, raiders with nothing (left) to grab search the place
## this long before walking out empty-handed ([method Turf._raid_search_step]),
## counted from the door opening. 50 s: the neighbour's call comes as the
## crew sets off, and the walk-in plus the 35 s drill already gives about a
## minute; with the search a player has close to two minutes from the call,
## time to sprint ~5.9 m/s across a few blocks or drive across town and
## still catch them inside. Before, an empty place was left within seconds.
## Raiders carrying loot leave at once (they can be chased).
const RAID_SEARCH_SECONDS := 50.0
## While searching, a raider stands (rummages) this long at each spot...
const RAID_SEARCH_PAUSE := Vector2(2.5, 5.0)
## ...and gives up walking to one he hasn't reached in this many seconds.
const RAID_SEARCH_WALK := 8.0
## At most this many search spots per place (navmesh points inside it, picked
## once when the door gives).
const RAID_SEARCH_SPOTS := 12
## A raid that falls due during a heist, mission, phone job, weed deal or
## extortion waits for it to end ([method Turf.raid_blocker]), then
## this many more real seconds, so the crew isn't hit the moment it hands in.
const RAID_AFTER_MISSION := 45.0
## No police spawn while a raid runs ([method Turf.raid_holds_police]): a
## player who goes down within this (m, flat) of the raided door lifts that
## for the rest of the raid, and a witness's 911 call or a report about a
## player this close is dropped ([method PoliceChaseDirector.mark_wanted]).
const RAID_POLICE_RANGE := 80.0
const RAID_COLOR := Color(0.93, 0.22, 0.2)

const COLOR_KASTEL := Color(0.36, 0.86, 0.56)
const COLOR_HARBOUR := Color(0.93, 0.32, 0.30)
const COLOR_CONTESTED := Color(0.95, 0.78, 0.32)
## Ground height of each district row (Heights, Terrace, Avenue, Downtown).
const ROW_FLOOR: Array[float] = [12.3, 6.15, 0.12, 0.12, 0.12]


static func business(id: StringName) -> Dictionary:
	for row: Dictionary in businesses():
		if StringName(row["id"]) == id:
			return row
	return {}


static func business_for_vendor(vendor_name: String) -> Dictionary:
	for row: Dictionary in businesses():
		if String(row["vendor"]) == vendor_name:
			return row
	return {}


## The live world's businesses: every [constant BUSINESSES] row, or only the
## ones its [TurfDistricts] lists, each with that world's overrides merged in.
static func businesses() -> Array[Dictionary]:
	var grid := TurfDistricts.current
	if grid == null or grid.businesses.is_empty():
		return BUSINESSES
	if grid._merged_businesses.is_empty():
		var out: Array[Dictionary] = []
		var listed := {}
		for local: Dictionary in grid.businesses:
			var id := StringName(local.get("id", &""))
			for row: Dictionary in BUSINESSES:
				if StringName(row["id"]) == id:
					var merged := row.duplicate()
					merged.merge(local, true)
					merged["id"] = id
					out.append(merged)
					listed[id] = true
					break
		# `every_map` shops come along unless the grid already named them.
		for row: Dictionary in BUSINESSES:
			if bool(row.get("every_map", false)) and not listed.has(StringName(row["id"])):
				out.append(row)
		grid._merged_businesses = out
	return grid._merged_businesses


## [param id] has a shop on the live world.
static func on_map(id: StringName) -> bool:
	return not business(id).is_empty()


## [param id] can be bought under REAL ESTATE (no `for_sale: false`: the
## pizzerias are not).
static func for_sale(id: StringName) -> bool:
	var row := business(id)
	if row.is_empty():
		for entry: Dictionary in BUSINESSES:
			if StringName(entry["id"]) == id:
				row = entry
				break
	return bool(row.get("for_sale", true))


## The Kastel rank [param id] goes on sale at (its row's `rank`), or &"" for
## none. Reads [constant BUSINESSES], so it holds on any world.
static func required_rank(id: StringName) -> StringName:
	for entry: Dictionary in BUSINESSES:
		if StringName(entry["id"]) == id:
			return StringName(entry.get("rank", &""))
	return &""


## The [UnlockCatalog] row that must be open before [param id] is on sale
## (`shop_<id>` for a ranked business), or &"" for none (never locked).
static func unlock_of(id: StringName) -> StringName:
	return StringName(UNLOCK_PREFIX + String(id)) if required_rank(id) != &"" else &""


## The quest objective that must be done before [param id] is on sale
## (a business row's `story`), or &"" for none. The laundromat waits for
## Clean Money's buy step ([method Turf.story_blocker]).
static func story_step(id: StringName) -> StringName:
	for entry: Dictionary in BUSINESSES:
		if StringName(entry["id"]) == id:
			return StringName(entry.get("story", &""))
	return &""


## Every business with a `rank`, in catalog order.
static func ranked_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for entry: Dictionary in BUSINESSES:
		if StringName(entry.get("rank", &"")) != &"":
			out.append(StringName(entry["id"]))
	return out


## [param id] is a laundering front (the laundromat): no STOCK, its own
## laundering perks ([constant StoreCatalog.LAUNDER_PERKS]). Reads the catalog
## row, so it holds on any world.
static func is_launder(id: StringName) -> bool:
	for row: Dictionary in BUSINESSES:
		if StringName(row["id"]) == id:
			return bool(row.get("launder", false))
	return false


## The live world's grid lines and districts: its [TurfDistricts] node's
## exports where it sets them, else this catalog's tables.
static func columns() -> Array[float]:
	var grid := TurfDistricts.current
	if grid != null and grid.columns.size() >= 2:
		return _floats(grid.columns)
	return COLUMNS


static func rows() -> Array[float]:
	var grid := TurfDistricts.current
	if grid != null and grid.rows.size() >= 2:
		return _floats(grid.rows)
	return ROWS


static func row_floors() -> Array[float]:
	var grid := TurfDistricts.current
	if grid != null and not grid.row_floor.is_empty():
		return _floats(grid.row_floor)
	return ROW_FLOOR


static func _floats(values: PackedFloat32Array) -> Array[float]:
	var out: Array[float] = []
	for v: float in values:
		out.append(v)
	return out


static func districts() -> Array[Dictionary]:
	var grid := TurfDistricts.current
	if grid != null and not grid.districts.is_empty():
		return grid.districts
	return DISTRICTS


static func district(id: StringName) -> Dictionary:
	for row: Dictionary in districts():
		if StringName(row["id"]) == id:
			return row
	return {}


## District under a world point, or {} outside the city.
static func district_at(at: Vector3) -> Dictionary:
	var cols := columns()
	var lines := rows()
	var col := -1
	for i in cols.size() - 1:
		if at.x >= cols[i] and at.x < cols[i + 1]:
			col = i
	var row_i := -1
	for i in lines.size() - 1:
		if at.z >= lines[i] and at.z < lines[i + 1]:
			row_i = i
	if col < 0 or row_i < 0:
		return {}
	for row: Dictionary in districts():
		if int(row["col"]) == col and int(row["row"]) == row_i:
			return row
	return {}


## World XZ rectangle (x0, z0, x1, z1) of a district.
static func district_rect(row: Dictionary) -> Rect2:
	var cols := columns()
	var lines := rows()
	var c := int(row["col"])
	var r := int(row["row"])
	return Rect2(cols[c], lines[r], cols[c + 1] - cols[c], lines[r + 1] - lines[r])


static func control_color(control: StringName) -> Color:
	match control:
		KASTEL:
			return COLOR_KASTEL
		HARBOUR:
			return COLOR_HARBOUR
	return COLOR_CONTESTED


static func control_label(control: StringName) -> String:
	match control:
		KASTEL:
			return "KASTEL"
		HARBOUR:
			return "HARBOUR BOYS"
	return "CONTESTED"


## The shop's planner picture on the live world ([method PlannerWorld.picture]:
## a map with its own shots keeps them in a sub-folder); a shop this map has
## not got keeps the catalog's picture.
static func picture(id: StringName) -> String:
	var path := "res://assets/UI/RealEstate/%s.png" % id
	return PlannerWorld.picture(path) if on_map(id) else path
