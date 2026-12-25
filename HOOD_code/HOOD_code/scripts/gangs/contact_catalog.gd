class_name ContactCatalog
extends RefCounted

const Ranks := preload("res://scripts/gangs/family_ranks.gd")

## Kastel Family contacts. One row per person you can get in touch with.
## Harbour Boys are rivals on the street, not names in this book.
##
## A contact is reachable once household rank is at least `unlock_rank`.
## `story_lead` contacts (Zakaria) also wait for the story to introduce them
## (a quest talk's `grant_lead`, [method Gangs.grant_lead]); until then they
## give their `locked_line`. `world_placed` means they already live in the map
## — no [ContactPost] should spawn a second copy.
##
## Put a [ContactPost] marker in the world with the same `contact_id` and the
## server spawns them there once the rank is reached. `model` is the bust on
## their map pin. `icon` overrides that if you drop in a still.
##
## Leave `jobs` empty until the work is written. The card still shows up.

## Scene-tree group every spawned contact joins. It lives here rather than on
## [GangContactNpc] so the map and the UI can find them without importing the
## NPC script, which would close a dependency cycle through UIManager.
const GROUP := &"gang_contact"

const CONTACTS := {
	&"kastel_soldier": {
		"gang": &"kastel",
		"display_name": "Tino",
		"role": "Soldier",
		"unlock_rank": &"on_trial",
		"icon": "",
		"model": "res://assets/Characters/JacketGuy.glb",
		"blurb": "Pays for stolen cars dropped in the Kastel yard.",
		"greeting": [
			"You again.",
			"What now?",
			"Talk fast, I'm busy.",
			"If it's about money, the answer's no.",
		],
		"ambient": [
			"This corner's paid for.",
			"Keep your hands out of your pockets.",
			"Somebody took my lighter. I know it was you, asshole.",
		],
		"jobs": [&"kastel_soldier_wheels"],
		## Metres around his ContactPost. 0 keeps a contact planted.
		"wander_radius": 7.0,
		"idle_smoke": true,
	},
	&"kastel_zakaria": {
		"gang": &"kastel",
		"display_name": "Zakaria",
		"role": "Family Builder",
		## Stands on the HQ 2nd floor from day one; talks once Tino's
		## `tino_printers` story talk hands over the lead.
		"unlock_rank": &"on_trial",
		"story_lead": true,
		"icon": "",
		"model": "res://assets/Characters/GaimaniaZakaria.glb",
		"blurb": "Builds printers from your materials. Opens after Tino vouches.",
		"greeting": [
			"Tino sent you. Fine.",
			"Bring the parts. I'll build it.",
			"You got parts, or you just visiting?",
		],
		"ambient": [
			"Racks don't fill themselves.",
			"Mind the cables, cuz.",
		],
		"jobs": [],
		"wander_radius": 4.0,
		"idle_smoke": true,
		## Takes a free chair inside the wander radius now and then.
		"sits": true,
		## Brush-off before the lead: no real dialogue yet.
		"locked_line": "*He blows smoke past you and doesn't say a word.*",
		## A reply row that opens a window on the talker's screen.
		"window": {"id": &"zakaria_build", "label": "Build me a printer", "window": &"zakaria_rack"},
	},
	&"kastel_sergeant": {
		"gang": &"kastel",
		"display_name": "Malek",
		"role": "Field Sergeant",
		"unlock_rank": &"soldier",
		"icon": "",
		"model": "res://assets/Characters/WhiteGuy.glb",
		"blurb": "Runs the corners. Hands out street work.",
		"greeting": [
			"Tino says you're useful.",
			"Make it worth my time.",
		],
		"ambient": [
			"Everything on this street reports to me.",
			"Harbour keeps testing the line.",
		],
		"jobs": [],
	},
	&"kastel_dealer": {
		"gang": &"kastel",
		"display_name": "Bones",
		"role": "Black Market Dealer",
		"unlock_rank": &"enforcer",
		"icon": "",
		"model": "res://assets/Characters/AfricanShortsGuy.glb",
		"blurb": "Off-book deals. Teaches the grow.",
		"greeting": [
			"Malek sent you. Fine.",
			"No names, no receipts.",
			"Don't say my name out loud. Ever.",
		],
		"ambient": [
			"Everything has a price. Yours is higher.",
		],
		"jobs": [&"kastel_dealer_bulk"],
	},
	&"kastel_lieutenant": {
		"gang": &"kastel",
		"display_name": "Luka",
		"role": "Lieutenant",
		"unlock_rank": &"lieutenant",
		"icon": "",
		"model": "res://assets/Characters/BaseCharacterPSX.glb",
		"blurb": "Connects Malek's corners to Dedan's crews.",
		"greeting": [
			"Malek said you finish things. We'll see.",
			"Keep it short.",
		],
		"ambient": [
			"Harbour still thinks they have a waterline.",
			"I don't repeat myself.",
		],
		"jobs": [],
	},
	&"kastel_leader": {
		"gang": &"kastel",
		"display_name": "Dedan",
		"role": "Capo",
		"unlock_rank": &"capo",
		"icon": "",
		"model": "res://assets/Characters/CyanShirtGuy.glb",
		"blurb": "Runs four crews.",
		"greeting": [
			"So you're the one Luka won't shut up about.",
			"Sit down. Or stand. I don't care.",
		],
		"ambient": [
			"Harbour will fold. It's maths, and they're shit at maths.",
		],
		"jobs": [],
	},
	&"kastel_street_boss": {
		"gang": &"kastel",
		"display_name": "Vito",
		"role": "Street Boss",
		"unlock_rank": &"street_boss",
		"icon": "",
		"model": "res://assets/Characters/WhiteGuy.glb",
		"blurb": "Owns the waterline.",
		"greeting": [
			"Dedan thinks you're ready. I think you're loud.",
			"Talk.",
		],
		"ambient": [
			"This block stays quiet or I hear about it.",
		],
		"jobs": [],
	},
	&"kastel_consigliere": {
		"gang": &"kastel",
		"display_name": "Sera",
		"role": "Consigliere",
		"unlock_rank": &"consigliere",
		"icon": "",
		"model": "res://assets/Characters/AsianGirl.glb",
		"blurb": "Sits at the family table. Decides who gets heard.",
		"greeting": [
			"Vito sent you up. Sit.",
			"I already know why you're here.",
		],
		"ambient": [
			"The Family is a conversation. Don't shout.",
		],
		"jobs": [],
	},
	&"kastel_underboss": {
		"gang": &"kastel",
		"display_name": "Ivo",
		"role": "Underboss",
		"unlock_rank": &"underboss",
		"icon": "",
		"model": "res://assets/Characters/CyanShirtGuy.glb",
		"blurb": "Runs the books. Casino comes later.",
		"greeting": [
			"Sera says you belong at this table. Prove her right.",
			"The books are open. Don't waste the page.",
		],
		"ambient": [
			"Avram is listening. Act like it.",
		],
		"jobs": [],
	},
	&"kastel_boss": {
		"gang": &"kastel",
		"display_name": "Avram Kastel",
		"role": "Boss",
		"unlock_rank": &"boss",
		"icon": "",
		"model": "res://assets/Characters/WhiteGuyWhiteShirt.glb",
		"blurb": "Head of the Kastel Family.",
		"greeting": [
			"You made it this far without dying. That's something.",
		],
		"ambient": [
			"Loyalty is cheaper than fear. Barely.",
		],
		"jobs": [],
	},
}


static func contact(id: StringName) -> Dictionary:
	return CONTACTS.get(id, {})


static func contact_ids() -> Array:
	return CONTACTS.keys()


static func has_contact(id: StringName) -> bool:
	return CONTACTS.has(id)


static func gang_of(id: StringName) -> StringName:
	return StringName(contact(id).get("gang", &""))


static func display_name(id: StringName) -> String:
	return String(contact(id).get("display_name", "Contact"))


static func role(id: StringName) -> String:
	return String(contact(id).get("role", ""))


static func unlock_rank(id: StringName) -> StringName:
	return StringName(contact(id).get("unlock_rank", &"on_trial"))


static func unlock_respect(id: StringName) -> int:
	var data := contact(id)
	if data.has("unlock_rank"):
		return Ranks.respect_required(unlock_rank(id))
	return int(data.get("unlock_respect", 0))


static func jobs(id: StringName) -> Array:
	return contact(id).get("jobs", [])


## Only the story introduces them ([method Gangs.grant_lead]); rank alone
## is not enough.
static func story_lead(id: StringName) -> bool:
	return bool(contact(id).get("story_lead", false))


static func world_placed(id: StringName) -> bool:
	return bool(contact(id).get("world_placed", false))


static func needs_post(id: StringName) -> bool:
	return has_contact(id) and not world_placed(id)


## > 0: they walk around their post instead of standing still.
static func wander_radius(id: StringName) -> float:
	return float(contact(id).get("wander_radius", 0.0))


static func idle_smoke(id: StringName) -> bool:
	return bool(contact(id).get("idle_smoke", false))


static func sits(id: StringName) -> bool:
	return bool(contact(id).get("sits", false))


static func locked_line(id: StringName) -> String:
	return String(contact(id).get("locked_line", ""))


## `{id, label, window}`: a reply row that opens UI window `window` on the
## talker's screen ([GangContactNpc]), or {} for none.
static func window_option(id: StringName) -> Dictionary:
	return contact(id).get("window", {})


static func icon_path(id: StringName) -> String:
	return String(contact(id).get("icon", ""))


static func model_path(id: StringName) -> String:
	return String(contact(id).get("model", ""))
