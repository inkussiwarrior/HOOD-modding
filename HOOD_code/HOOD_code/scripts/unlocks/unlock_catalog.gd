class_name UnlockCatalog
extends RefCounted

## Features the household earns along the way, in the order the player meets
## them. [Unlocks] (autoload) checks each row's `when` on the host, stores the
## ones that passed (sticky: a feature never locks again), saves them under
## `household.unlocks`, replicates them, and announces each one live through
## [signal Unlocks.feature_unlocked] so the HUD can play a card.
##
## The rows do not gate anything themselves. Each system keeps its own lock
## (quest flags, [method Heists.heist_lock_reason], Family rank, contact gates)
## and only reads [method Unlocks.lock_reason] where a planner tile has no
## older gate of its own (the Mission Planner tiles).
##
## Row:
##   `title`  — big card line ("UPGRADES").
##   `where`  — where to find it ("Mission Planner > UPGRADES").
##   `card`   — optional: the HUD UNLOCKED card's only line, in place of the
##              blurb and the where line (the planner pages keep the blurb).
##   `glyph`  — a [method HubTile.paint_glyph] name (gun, bag, buildings, perks...).
##   `icon`   — optional texture path; empty = draw the glyph.
##   `blurb`  — one short line for the card.
##   `reason` — the locked hint ("Finish ... first").
##   `when`   — a [method Story.check] condition (the story's own condition
##     language: `quest_done` flags, `heist_done`, `owns_flat`, ...).
##
## Mission rows: every [HeistCatalog] job that names a `rank` also gets a row
## here, `mission_<id>` ([method HeistCatalog.unlock_id], built by
## [method mission_row], listed after [constant ROWS] in rank order). Its
## `when` is that Kastel rank, its card names the job and points at
## MISSIONS, and it carries `heist` and `rank`. Unlike the announce-only rows
## this one IS the gate: [method Heists.heist_lock_reason] reads it, so a job
## the household opened stays open even if respect later drops.
##
## Shop rows: every [TurfCatalog] business that names a `rank` (Spin Cycle
## Laundromat, Enforcer) gets `shop_<id>` ([method shop_row], listed last),
## the same way: the gate [method Turf.buy_blocker] reads, sticky.

## MISSIONS (PLAN A HEIST) has no row any more: every heist and mission can be planned
## from a fresh save (owner decision, 2026-10), and an id the catalog does not
## know is never locked. The id stays for the planner's tile table; old saves
## that stored it drop it on load. The paid-neighbourhood rows went the same way,
## and so did ORDER GEAR (`planner_gear`): the planner sells no gear any more,
## the black market's arms dealer does.
const PLANNER_HEISTS := &"planner_heists"
const PLANNER_UPGRADES := &"planner_upgrades"
const PLANNER_REAL_ESTATE := &"planner_real_estate"

## Insertion order is the reward sequence.
const ROWS := {
	PLANNER_UPGRADES: {
		"title": "UPGRADES",
		"where": "Mission Planner > UPGRADES",
		"glyph": &"perks",
		"icon": "",
		"blurb": "Spend the family bank on better tools, guns and heist perks.",
		"card": MISSION_CARD_LINE,
		"reason": "Pull off your first heist and report to Tino.",
		"when": {"kind": &"quest_done", "flags": [&"heist_return"]},
	},
	PLANNER_REAL_ESTATE: {
		"title": "REAL ESTATE",
		"where": "Mission Planner > REAL ESTATE",
		"glyph": &"buildings",
		"icon": "",
		"blurb": "Flats, buildings and shops for the family to buy.",
		"card": MISSION_CARD_LINE,
		"reason": "Tino has advice about the heist money first.",
		"when": {"kind": &"quest_done", "flags": [&"estate_talk"]},
	},
	# --- Announce-only beats: the gate lives in the system named in `when`. ---
	# Tino's Work offers ([constant GangContactNpc.STORY_GATE]).
	&"tino_work": {
		"title": "TINO'S CAR JOBS",
		"where": "Tino, Kastel HQ yard",
		"glyph": &"key",
		"icon": "",
		"blurb": "Steal a car, park it in the Kastel yard, get paid. Every day.",
		"reason": "Finish the Gardener's grow setup first.",
		"when": {"kind": &"quest_done", "flags": [GangContactNpc.STORY_GATE]},
	},
	# Zakaria: Soldier rank (`zakaria_door`) plus the story lead from Tino's printer talk.
	&"contact_zakaria": {
		"title": "ZAKARIA: PRINTERS",
		"where": "Zakaria, upstairs at Kastel HQ",
		"glyph": &"contact",
		"icon": "",
		"blurb": "Zakaria builds money printers from your materials.",
		"card": ZAKARIA_CARD_LINE,
		"reason": "Reach Soldier and hear Tino out about printers.",
		"when": {"all": [{"kind": &"rank", "rank": FamilyRanks.RANK_SOLDIER},
			{"kind": &"contact", "contact": &"kastel_zakaria"}]},
	},
	&"street_deals": {
		"title": "STREET DEALS",
		"where": "Phone > Messages",
		"glyph": &"messages",
		"icon": "",
		"blurb": "Text a buyer, meet them, hand over the jar.",
		"reason": "Grow and jar your first batch.",
		"when": {"kind": &"has_item", "item": &"canabis_jar_full"},
	},
	# Store ownership ([method Turf.shop_bought]).
	&"store_manager": {
		"title": "YOUR FIRST SHOP",
		"where": "The shop's back-office computer or till",
		"glyph": &"shop",
		"icon": "",
		"blurb": "Stock the shelves, watch the till, bank the takings.",
		"reason": "Buy a shop under REAL ESTATE > SHOPS.",
		"when": {"kind": &"owns_business"},
	},
	# Contacts on Kastel rank alone ([method ContactCatalog.unlock_rank]).
	&"contact_bones": {
		"title": "BONES: OFF THE LEDGER",
		"where": "Bones (pin on the Map)",
		"glyph": &"contact",
		"icon": "",
		"blurb": "The black-market dealer buys your jars in bulk.",
		"reason": "Reach Enforcer.",
		"when": {"kind": &"contact", "contact": &"kastel_dealer"},
	},
}


## Where a mission row's card sends the crew.
const MISSIONS_WHERE := "Mission Planner > MISSIONS"
## Where a ranked shop's row sends the crew ([method shop_row]).
const SHOPS_WHERE := "Mission Planner > REAL ESTATE"
## The one line under a job's name on its UNLOCKED card (instead of the job's
## lore, which the planner card shows). The HUD drops the where line for
## these cards so the planner is named once.
const MISSION_CARD_LINE := "Find it in the Mission Planner."
## The UNLOCKED card line for Zakaria (his row's `card`).
const ZAKARIA_CARD_LINE := "Find Zakaria at the Kastel HQ."

## [method ids], built once (both catalogs are constant).
static var _ids: Array[StringName] = []


static func has_row(id: StringName) -> bool:
	return ROWS.has(id) or heist_of(id) != &"" or shop_of(id) != &""


static func row(id: StringName) -> Dictionary:
	if ROWS.has(id):
		return ROWS[id]
	var heist_id := heist_of(id)
	if heist_id != &"":
		return mission_row(heist_id)
	var shop_id := shop_of(id)
	return shop_row(shop_id) if shop_id != &"" else {}


## The [TurfCatalog] business a shop row opens, or &"" for any other id.
static func shop_of(id: StringName) -> StringName:
	var key := String(id)
	if not key.begins_with(TurfCatalog.UNLOCK_PREFIX):
		return &""
	var shop_id := StringName(key.substr(TurfCatalog.UNLOCK_PREFIX.length()))
	return shop_id if TurfCatalog.unlock_of(shop_id) == id else &""


## The unlock row for a ranked business (Spin Cycle): like a mission row,
## this one IS the gate ([method Turf.buy_blocker] reads it), sticky once the
## household reached the rank. Card: the shop's name and
## [constant MISSION_CARD_LINE]; hint "Unlocked when you reach Enforcer rank."
static func shop_row(shop_id: StringName) -> Dictionary:
	var rank := TurfCatalog.required_rank(shop_id)
	var data: Dictionary = {}
	for entry: Dictionary in TurfCatalog.BUSINESSES:
		if StringName(entry["id"]) == shop_id:
			data = entry
	return {
		"title": String(data.get("name", String(shop_id))).to_upper(),
		"where": SHOPS_WHERE,
		"glyph": &"shop",
		"icon": "",
		"blurb": MISSION_CARD_LINE,
		"card": MISSION_CARD_LINE,
		"reason": "Unlocked when you reach %s rank." % FamilyRanks.label_of(rank),
		"when": {"kind": &"rank", "rank": rank},
		"shop": shop_id,
		"rank": rank,
	}


## Every ranked business's row id, in catalog order.
static func shop_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for shop_id: StringName in TurfCatalog.ranked_ids():
		out.append(TurfCatalog.unlock_of(shop_id))
	return out


## The [HeistCatalog] job a mission row opens, or &"" for any other id.
static func heist_of(id: StringName) -> StringName:
	var key := String(id)
	if not key.begins_with(HeistCatalog.UNLOCK_PREFIX):
		return &""
	var heist_id := StringName(key.substr(HeistCatalog.UNLOCK_PREFIX.length()))
	return heist_id if HeistCatalog.unlock_id(heist_id) == id else &""


## The unlock row for a ranked job: its name on the card, its kind's glyph,
## [constant MISSION_CARD_LINE], and the rank as both the condition and the
## locked hint ("Unlocked when you reach Soldier rank.").
static func mission_row(heist_id: StringName) -> Dictionary:
	var rank := HeistCatalog.required_rank(heist_id)
	var data := HeistCatalog.heist(heist_id)
	var kind := StringName(data.get("kind", HeistCatalog.KIND_HEIST))
	return {
		"title": String(data.get("name", String(heist_id))).to_upper(),
		"where": MISSIONS_WHERE,
		"glyph": StringName(MissionPlannerWindow.KIND_GLYPHS.get(kind, &"pistol")),
		"icon": "",
		"blurb": MISSION_CARD_LINE,
		# TRANSLATORS: why a Mission Planner job is still locked; %s is a Kastel family rank (Soldier, Field Sergeant, Capo...).
		"reason": "Unlocked when you reach %s rank." % FamilyRanks.label_of(rank),
		"when": {"kind": &"rank", "rank": rank},
		"heist": heist_id,
		"rank": rank,
	}


## Every mission row id, lowest rank first.
static func mission_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for heist_id: StringName in HeistCatalog.ranked_ids():
		out.append(HeistCatalog.unlock_id(heist_id))
	return out


## Every id in reward order: [constant ROWS], then the mission rows, then the
## ranked shops.
static func ids() -> Array[StringName]:
	if _ids.is_empty():
		for key: Variant in ROWS:
			_ids.append(StringName(key))
		_ids.append_array(mission_ids())
		_ids.append_array(shop_ids())
	return _ids.duplicate()
