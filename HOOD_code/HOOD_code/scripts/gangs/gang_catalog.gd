class_name GangCatalog
extends RefCounted

## Street factions. The household is already Kastel — rank and family
## respect live in [FamilyRanks] / [Gangs]. This file still describes every
## crew that walks the map: Kastel members, Harbour Boys as rivals, spawn
## tints, and the respect hit for killing or robbing your own crew.
##
## Respect is household-wide points, [constant RESPECT_MIN] to
## [constant RESPECT_MAX]. Positive Kastel respect is Family standing
## (On Trial at 0 → Boss at 10000, see [FamilyRanks]), earned on heists,
## jobs and quests. Street kills do not farm it. Negative means your own crew
## draws on you. Harbour Boys have no standing — they fill a suspicion
## eye then draw, and have no contacts.

const RESPECT_MIN := -1000
const RESPECT_MAX := 10000
## Saved next to the totals (`respect_scale`). Saves without it hold the old
## 0-100% scale and are moved onto the points ladder on load
## ([method FamilyRanks.migrate_v1]).
const RESPECT_SCALE := 2

const BAND_HOSTILE := &"hostile"
const BAND_NEUTRAL := &"neutral"
const BAND_FRIENDLY := &"friendly"
const BAND_TRUSTED := &"trusted"
const BAND_MADE := &"made"

## Bottom-up. `min` is inclusive; the first band that fits from the top wins.
const BANDS: Array[Dictionary] = [
	{
		"id": BAND_MADE,
		"min": 4000,
		"label": "MADE",
		"note": "They will take a contract from you.",
		"color": Color(0.45, 0.82, 0.48),
	},
	{
		"id": BAND_TRUSTED,
		"min": 500,
		"label": "TRUSTED",
		"note": "Good for work and introductions.",
		"color": Color(0.55, 0.78, 0.42),
	},
	{
		"id": BAND_FRIENDLY,
		"min": 1,
		"label": "FRIENDLY",
		"note": "They tolerate you.",
		"color": Color(0.78, 0.74, 0.36),
	},
	{
		"id": BAND_NEUTRAL,
		"min": 0,
		"label": "NEUTRAL",
		"note": "Unknown.",
		"color": Color(0.62, 0.64, 0.70),
	},
	{
		"id": BAND_HOSTILE,
		"min": RESPECT_MIN,
		"label": "HOSTILE",
		"note": "They shoot on sight.",
		"color": Color(0.86, 0.32, 0.28),
	},
]

const GANGS := {
	&"kastel": {
		"display_name": "Kastel Family",
		"short_name": "Kastel",
		## Name over the head of a street member of this gang.
		"member_name": "Kastel Crew",
		"color": Color(0.78, 0.42, 0.32),
		## Body multiply on street members. Leave out to keep the archetype tint.
		"tint": Color(0.26, 0.19, 0.19),
		"blurb": "Old money. They run the plaza blocks.",
		"rivals": [&"harbour"],
		## Respect moves, all applied to this gang. Rival kills do not
		## raise family standing — that only comes from missions.
		"respect_member_killed": -40,
		"respect_member_robbed": -20,
		"respect_contact_killed": -300,
		"respect_rival_killed": 0,
	},
	&"harbour": {
		"display_name": "Harbour Boys",
		"short_name": "Harbour",
		"member_name": "Harbour Boys",
		## Every member (street crews, patrols, ambushers, heist and raid waves,
		## placed or spawned) uses this GLB. The clothes are authored on it.
		"model": "res://assets/Characters/BaseCharacterPSX.glb",
		## Seeded CharacterLook per body (skin, hair, shirt / jeans / boots...).
		"look": "random",
		## Gang colours, always on: worn string, every piece multiplied by
		## `worn_tint` (one blue, so they read from a block away).
		"worn": "1:bandana,2:bomber_jacket",
		"worn_tint": Color(0.35, 0.7, 2.0),
		"color": Color(0.35, 0.62, 0.85),
		"tint": Color(0.17, 0.22, 0.28),
		"blurb": "Street rivals. They move product through the garages.",
		"rivals": [&"kastel"],
		## No street heat meter. They fill a suspicion eye then draw, and stay that way.
		"tracks_respect": false,
		"hostile_on_sight": true,
		"respect_member_killed": 0,
		"respect_member_robbed": 0,
		"respect_contact_killed": 0,
		"respect_rival_killed": 0,
	},
}


static func gang(id: StringName) -> Dictionary:
	return GANGS.get(id, {})


static func gang_ids() -> Array:
	return GANGS.keys()


static func has_gang(id: StringName) -> bool:
	return GANGS.has(id)


static func display_name(id: StringName) -> String:
	return String(gang(id).get("display_name", "Unknown"))


static func short_name(id: StringName) -> String:
	var data := gang(id)
	return String(data.get("short_name", data.get("display_name", "Unknown")))


static func member_name(id: StringName) -> String:
	var data := gang(id)
	return String(data.get("member_name", data.get("display_name", "Crew")))


## Dedicated street body for this crew. Empty means the director picks a
## random civilian skin instead.
static func member_model(id: StringName) -> String:
	return String(gang(id).get("model", ""))


## Worn string every member of this crew wears ("" = none).
static func member_worn(id: StringName) -> String:
	return String(gang(id).get("worn", ""))


## [method member_worn] as [method CharacterVisual.set_worn_pieces] pieces,
## each tinted with the gang's `worn_tint` when it has one.
static func member_worn_pieces(id: StringName) -> Array:
	var data := gang(id)
	var pieces := ClothingCatalog.worn_pieces(String(data.get("worn", "")))
	if data.has("worn_tint"):
		var tint: Color = data["worn_tint"]
		for piece: Dictionary in pieces:
			piece["tint"] = tint
			# Multiplied over a grey copy of the cloth, so a red bandana
			# still comes out the gang's blue.
			piece["grey"] = true
	return pieces


static func color(id: StringName) -> Color:
	return gang(id).get("color", Color(0.62, 0.64, 0.70))


static func rivals(id: StringName) -> Array:
	return gang(id).get("rivals", [])


## False for crews that have no standing meter (Harbour Boys).
static func tracks_respect(id: StringName) -> bool:
	return bool(gang(id).get("tracks_respect", true))


## True for crews that draw the moment they see a player.
static func hostile_on_sight(id: StringName) -> bool:
	return bool(gang(id).get("hostile_on_sight", false))


static func respect_move(id: StringName, key: String) -> int:
	return int(gang(id).get(key, 0))


static func clamp_respect(value: int) -> int:
	return clampi(value, RESPECT_MIN, RESPECT_MAX)


static func band_for(value: int) -> Dictionary:
	for row: Dictionary in BANDS:
		if value >= int(row.get("min", RESPECT_MIN)):
			return row
	return BANDS[BANDS.size() - 1]


static func band_id(value: int) -> StringName:
	return StringName(band_for(value).get("id", BAND_NEUTRAL))


static func band_label(value: int) -> String:
	return String(band_for(value).get("label", "NEUTRAL"))


## Negative respect means every member of that gang draws on sight.
static func is_hostile_value(value: int) -> bool:
	return value < 0


## MADE (Consigliere, 4000+) lets the player put them on a job.
static func hireable_value(value: int) -> bool:
	return value >= 4000
