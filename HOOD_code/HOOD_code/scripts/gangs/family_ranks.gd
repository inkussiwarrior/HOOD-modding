class_name FamilyRanks
extends RefCounted

## Household rank inside the Kastel Family. Add a row to [constant RANKS]
## and the rank progress bars, contact gates, and later unlocks (casino, heists)
## all pick it up. [Gangs] stores the live respect; this file only describes
## the ladder.
##
## Respect is household-wide points (0 to [constant GangCatalog.RESPECT_MAX])
## and mirrored to every peer. The ladder is steep: each rank's step is about
## 1.5x the one before, and the First Job's heist alone (Sewer Stash, 100)
## makes a fresh crew Soldier. Each rank introduces one new contact. `unlocks` is a bag of flags for systems that
## are not built yet — read them with [method has_unlock], do not spawn
## content from this file.

const FAMILY := &"kastel"

const RANK_ON_TRIAL := &"on_trial"
const RANK_SOLDIER := &"soldier"
const RANK_FIELD_SERGEANT := &"field_sergeant"
const RANK_ENFORCER := &"enforcer"
const RANK_LIEUTENANT := &"lieutenant"
const RANK_CAPO := &"capo"
const RANK_STREET_BOSS := &"street_boss"
const RANK_CONSIGLIERE := &"consigliere"
const RANK_UNDERBOSS := &"underboss"
const RANK_BOSS := &"boss"

## Bottom-up. `respect` is the inclusive household total that names you this.
## `contact` is who that rank introduces. Leave `jobs` on the contact empty
## until the work is written — the tree still shows the name.
const RANKS: Array[Dictionary] = [
	{
		"id": RANK_ON_TRIAL,
		"label": "On Trial",
		"respect": 0,
		"contact": &"kastel_soldier",
		"unlocks": [],
		"note": "Do Tino's jobs.",
		"next_note": "Pull off Tino's first heist for Soldier.",
	},
	{
		"id": RANK_SOLDIER,
		"label": "Soldier",
		"respect": 100,
		"contact": &"kastel_zakaria",
		"unlocks": [&"zakaria_door"],
		"note": "Tino will send you to Zakaria.",
		"next_note": "Keep working for Malek.",
	},
	{
		"id": RANK_FIELD_SERGEANT,
		"label": "Field Sergeant",
		"respect": 250,
		"contact": &"kastel_sergeant",
		"unlocks": [],
		"note": "The corners report through you.",
		"next_note": "Bones opens the black market at Enforcer.",
	},
	{
		"id": RANK_ENFORCER,
		"label": "Enforcer",
		"respect": 500,
		"contact": &"kastel_dealer",
		"unlocks": [],
		"note": "Off-book work is open.",
		"next_note": "Lieutenant sits closer to the crews.",
	},
	{
		"id": RANK_LIEUTENANT,
		"label": "Lieutenant",
		"respect": 900,
		"contact": &"kastel_lieutenant",
		"unlocks": [],
		"note": "You speak for four corners.",
		"next_note": "Capo is when Dedan starts using your name.",
	},
	{
		"id": RANK_CAPO,
		"label": "Capo",
		"respect": 1500,
		"contact": &"kastel_leader",
		"unlocks": [],
		"note": "Crews answer when you call.",
		"next_note": "Street Boss runs the whole waterline.",
	},
	{
		"id": RANK_STREET_BOSS,
		"label": "Street Boss",
		"respect": 2500,
		"contact": &"kastel_street_boss",
		"unlocks": [],
		"note": "Keep the block quiet.",
		"next_note": "Consigliere sits at the family table.",
	},
	{
		"id": RANK_CONSIGLIERE,
		"label": "Consigliere",
		"respect": 4000,
		"contact": &"kastel_consigliere",
		"unlocks": [],
		"note": "They ask before they move.",
		"next_note": "Underboss opens the books and the casino.",
	},
	{
		"id": RANK_UNDERBOSS,
		"label": "Underboss",
		"respect": 6500,
		"contact": &"kastel_underboss",
		"unlocks": [&"casino"],
		"note": "The books are yours.",
		"next_note": "The last promotion is Boss of the Kastel Family.",
	},
	{
		"id": RANK_BOSS,
		"label": "Boss",
		"respect": 10000,
		"contact": &"kastel_boss",
		"unlocks": [&"family_boss"],
		"note": "You run the Kastel Family.",
		"next_note": "",
	},
]


## The ladder before the respect rescale (save `respect_scale` 1, 0-100%).
## [method migrate_v1] maps an old total onto the same rank and band fill.
const V1_RESPECT: Array[int] = [0, 10, 22, 34, 46, 58, 70, 80, 90, 100]
## Old kills cost -4 of 100; negative totals scale by this.
const V1_NEGATIVE_SCALE := 10


## An old-scale (0-100) total on the current ladder: same rank, same fill of
## the rank band, so nobody is demoted by the rescale.
static func migrate_v1(value: int) -> int:
	if value < 0:
		return value * V1_NEGATIVE_SCALE
	var idx := 0
	for i in V1_RESPECT.size():
		if value >= V1_RESPECT[i]:
			idx = i
	idx = mini(idx, RANKS.size() - 1)
	var floor_new := int(RANKS[idx].get("respect", 0))
	if idx + 1 >= RANKS.size() or idx + 1 >= V1_RESPECT.size():
		return maxi(floor_new, value)
	var fill := float(value - V1_RESPECT[idx]) / float(maxi(1, V1_RESPECT[idx + 1] - V1_RESPECT[idx]))
	var ceil_new := int(RANKS[idx + 1].get("respect", floor_new))
	return floor_new + int(floor(fill * float(ceil_new - floor_new)))


static func family_id() -> StringName:
	return FAMILY


static func rank_ids() -> Array:
	var out: Array = []
	for row: Dictionary in RANKS:
		out.append(StringName(row.get("id", &"")))
	return out


static func has_rank(id: StringName) -> bool:
	return not rank(id).is_empty()


static func rank(id: StringName) -> Dictionary:
	for row: Dictionary in RANKS:
		if StringName(row.get("id", &"")) == id:
			return row
	return {}


static func rank_index(id: StringName) -> int:
	for i in RANKS.size():
		if StringName(RANKS[i].get("id", &"")) == id:
			return i
	return 0


static func rank_for(value: int) -> Dictionary:
	var have := maxi(0, value)
	var found: Dictionary = RANKS[0]
	for row: Dictionary in RANKS:
		if have >= int(row.get("respect", 0)):
			found = row
	return found


static func rank_id(value: int) -> StringName:
	return StringName(rank_for(value).get("id", RANK_ON_TRIAL))


static func rank_label(value: int) -> String:
	return String(rank_for(value).get("label", "On Trial"))


static func label_of(id: StringName) -> String:
	return String(rank(id).get("label", "Unknown"))


static func respect_required(id: StringName) -> int:
	return int(rank(id).get("respect", 0))


static func contact_of(id: StringName) -> StringName:
	return StringName(rank(id).get("contact", &""))


static func note(value: int) -> String:
	return String(rank_for(value).get("note", ""))


static func next_note(value: int) -> String:
	var row := rank_for(value)
	var text := String(row.get("next_note", ""))
	if not text.is_empty():
		return text
	return String(row.get("note", ""))


static func next_rank_id(value: int) -> StringName:
	var idx := rank_index(rank_id(value))
	if idx + 1 >= RANKS.size():
		return &""
	return StringName(RANKS[idx + 1].get("id", &""))


static func next_rank_label(value: int) -> String:
	var id := next_rank_id(value)
	if id == &"":
		return ""
	return label_of(id)


## 0–100 fill of the current rank band (a percent, not respect points). At Boss this is 100.
static func band_percent(value: int) -> int:
	var have := clampi(value, 0, GangCatalog.RESPECT_MAX)
	var idx := rank_index(rank_id(have))
	var floor_at := int(RANKS[idx].get("respect", 0))
	if idx + 1 >= RANKS.size():
		return 100
	var ceil_at := int(RANKS[idx + 1].get("respect", GangCatalog.RESPECT_MAX))
	var span := maxi(1, ceil_at - floor_at)
	return clampi(int(round(float(have - floor_at) * 100.0 / float(span))), 0, 100)


## Same band as [method band_percent], as an unrounded 0.0–1.0 fraction. Drives
## the respect popup bar. Negative respect reads as an empty bar.
static func band_fraction(value: int) -> float:
	var have := clampi(value, 0, GangCatalog.RESPECT_MAX)
	var idx := rank_index(rank_id(have))
	if idx + 1 >= RANKS.size():
		return 1.0
	var floor_at := int(RANKS[idx].get("respect", 0))
	var ceil_at := int(RANKS[idx + 1].get("respect", GangCatalog.RESPECT_MAX))
	var span := maxi(1, ceil_at - floor_at)
	return clampf(float(have - floor_at) / float(span), 0.0, 1.0)


static func at_least(value: int, id: StringName) -> bool:
	if not has_rank(id):
		return false
	return rank_index(rank_id(value)) >= rank_index(id)


static func unlocks(id: StringName) -> Array:
	return rank(id).get("unlocks", [])


static func has_unlock(value: int, flag: StringName) -> bool:
	if flag == &"":
		return false
	var idx := rank_index(rank_id(value))
	for i in range(idx + 1):
		if unlocks(StringName(RANKS[i].get("id", &""))).has(flag):
			return true
	return false
