class_name TutorialScript
extends RefCounted

## Opening crawl and later tutorial beats.
##
## **Edit the lines here:** [constant INTRO]
## Each entry is a dictionary so we can add fields later (`speaker`, `wait`,
## a highlight id) without rewriting the window. Start a sequence with
## `UIManager.open_tutorial(&"intro")`. The intro is a full-screen black
## crawl; the world fades in after the last line.

const INTRO: Array[Dictionary] = [
	{
		"text": "The local mafia shut down the plant. Your job went with it.",
	},
	{
		"text": "So you joined the other mafia. The KASTEL family pays better.",
	},
	{
		"text": "Now prove yourself to the family.",
	},
]


## One-time popups ([TipWindow]). Seen ids live on the household
## ([member SaveGame.seen_tips]) and reset when it is wiped. `{action}` in a
## body is replaced with that action's current key; `keys` rows are
## `[action or key, label]`. `icons` rows are `[icon, label]` with an icon the
## HUD draws over NPCs: `eye` (suspicious) or `call` (dialling 911), or
## `hunger` (the HUD hunger bar with its burger), or `place:<id>` (that
## [CompassCatalog] place's map icon). `image` is a thumbnail beside the
## title, `banner` a picture across the card. `over` names a window the card
## shows beside instead of waiting for it to close. `delay` (seconds) holds
## the card back that long after the request
## ([constant TipWindow.SHOW_DELAY] otherwise).
##
## How tip text is written (the ATM and shelf rows are the owner's own lines):
## - Plain, simple words. Talk to the player like a person, not a manual.
## - Say what happens in the world and what it costs you: who notices, who
##   calls the cops, what you lose. Not how the game tracks it: no meters,
##   eyes, bars, icons, percentages, tab names or internal names.
## - One or two short sentences, about 140 characters at most. Second person.
## - Name a key only when the player truly can't act without it. The keycaps
##   under the card already show the keys, so the body rarely needs one.
## - No developer words (contraband, passive, spawn, trigger, tier, UI).
## - The title is the point in two to four words.
const TIPS: Dictionary = {
	&"bank_cash": {
		"title": "Bank your cash",
		"body": "Make sure to deposit your cash into ATMs, any cash in pockets is vulnerable to being stolen.",
		"image": "res://assets/UI/Tips/tip_atm.png",
		"keys": [["interact", "Use ATM"]],
		# Fires on JOB COMPLETE: let that card play out first.
		"delay": 4.0,
	},
	&"phone_jobs": {
		"title": "Get a job",
		"body": "There's always cash work on your phone. Take a job, earn, and pay your rent before it's due.",
		"keys": [["toggle_phone", "Phone"]],
	},
	&"breach_warning": {
		"title": "Break in quietly",
		"body": "People live in these flats. If they see you, they call the cops or fight back. "
			+ "Stay low, take what you came for and leave.",
		"icons": [["eye", "Watching you"], ["call", "Calling the police"]],
		"keys": [["crouch", "Sneak"]],
	},
	&"first_gun": {
		"title": "Weapons draw attention",
		"body": "Be careful where you pull out a gun. People get scared and call the police, "
			+ "and any cop who sees it comes for you.",
		"icons": [["eye", "Nervous"]],
		"keys": [["holster_weapon", "Holster"], ["use_item", "Shoot"], ["reload", "Reload"]],
	},
	&"first_power": {
		"title": "Power the house",
		"body": "Your fuse box has power. Run a wire from it to anything that needs it. "
			+ "One box feeds one thing, unless you add a splitter.",
		"keys": [["use_item", "Plug a wire"], ["alt_use_item", "Unplug"]],
	},
	&"zakaria_craft": {
		"title": "Craft your own parts",
		"body": "You can make your own parts on a crafting bench. The hardware store sells one.",
		"keys": [],
	},
	&"first_jar": {
		"title": "Sell the jar",
		"body": "People pay good money for that jar. Text a buyer from your phone and go meet them. "
			+ "Keep it out of sight, cops will take it.",
		"keys": [["toggle_phone", "Phone"], ["interact", "Take a jar"]],
	},
	&"first_printer": {
		"title": "Money printers",
		"body": "A printer makes cash while you get on with your day. "
			+ "Other crews hide them in their flats. Go take theirs.",
		"keys": [],
	},
	# First dumpster opened ([constant Dumpster.TIP]); the card comes once the
	# loot sheet is put away (it would sit on the bag sheet).
	&"first_dumpster": {
		"title": "Sell your scrap",
		"body": "The salvage yard pays cash for scrap and junk.",
		"banner": "res://assets/UI/Tips/tip_salvage_yard.png",
		"icons": [["place:salvage_yard", "On the map"]],
		"keys": [],
	},
	# First unit off a sale shelf ([StoreShelf.STACK_TIP]).
	&"shelf_count": {
		"title": "Buy more than one",
		"body": "Use scroll wheel to adjust item count.",
		"keys": [["hotbar_prev", "Item count"]],
	},
}


static func tip(id: StringName) -> Dictionary:
	return TIPS.get(id, {})


static func lines_for(id: StringName = &"intro") -> Array[Dictionary]:
	match id:
		&"intro":
			return INTRO
		_:
			return INTRO


## The new-game opening ([OpeningCinematic]) plays: host of a brand-new
## household, not a client, not smoke / `--no-save`, not headless and not
## `--no-intro`. Off, the new game hands over at once ([Boot]). The new-game
## flow no longer opens the [constant INTRO] crawl (kept for a later beat).
static func should_play_intro() -> bool:
	if not SaveGame.enabled:
		return false
	if SaveGame.intro_seen:
		return false
	if Net != null and not Net.is_server():
		return false
	if DisplayServer.get_name() == "headless":
		return false
	var args := OS.get_cmdline_user_args() + OS.get_cmdline_args()
	if args.has(GraphicsApi.NO_INTRO_ARG):
		return false
	return true
