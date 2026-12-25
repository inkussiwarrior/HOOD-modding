class_name JobsCatalog
extends RefCounted

## Work offered on the phone's Jobs app. [Jobs] rolls concrete offers
## from these templates: it picks the spots, counts and pay, then the player
## runs the steps in order.
##
## Step kinds:
##   talk     meet the giver (a [JobGiverNpc] on a `job_giver` socket, or a
##            map-placed one for `giver.fixed`); first, unless the template
##            has `talk: false`
##   gear     own `needs` (item -> count) before moving on; `at` pins the
##            shop that sells them (bought there or already in the bag)
##   pickup   walk to a marker and take `item` x `count` (handed over by E)
##   collect  hold `item` x `count` in the pockets: progress is what the
##            worker holds right now (an ATM that gave no part counts for
##            nothing); `spec.waypoints` pins where to find them
##   drop     walk to a marker and hand over `item` x `count`; right after a
##            `collect` of the same item it goes back to that step when the
##            worker drops, sells or loses some before handing them over
##   load     carry the delivery boxes into the job van's cargo bay
##   hit      kill the job's mark (a [HitTargetNpc] the host stands at `at`);
##            dying on this step fails the job
##   unload   set one delivery box down inside the drop ring
##   objective  any [GangObjectives] kind (`atm`, `sell`, `craft`, `search`,
##              `trash_collect`, `trash`) fed by [signal Gangs.reported];
##              `waypoint(s)` pin the way, `show_van` also pins the job van
##   fare_pickup / fare_drop  Taxi Driver: a fare ([TaxiFareNpc]) waits at a
##            taxi stop and gets in when the cab stops by; the cab stopped at
##            their stop lets them out ([TaxiShift])
##   payday   the last step of every job, added when it is taken: back to
##            whoever gave it (the giver's spot; jobs without a talk: beside
##            the last drop), and talking to them pays the whole job
##
## `needs_picks: true` (Box Parts): the job's collect step runs on lockpicks.
## Once the crew has held one, the job fails the moment nobody on it holds a
## lockpick of any tier while the parts are still short (the last pick
## snapped, or the picks were dropped, sold or stashed): [method Jobs._tick_picks].
##
## A marker is built only on its worker's machine, so a client's E on it goes
## to the host through [method Jobs.request_use_marker], not the Interactable path.
##
## Marker spots come from [QuestSocket]s: `job_pickup` / `job_dropoff` when
## the world has them, else the street meets the other systems already use.

const PARCEL := &"job_parcel"
const OFFERS := 5
## Most offers of one template on the board at once. When fewer templates
## roll than there are slots, the board shows fewer rows instead.
const MAX_SAME_OFFERS := 2
## Real seconds between board refreshes while nothing is taken.
const REFRESH_SECONDS := 420.0
## Cash per metre of travel on top of a template's base pay.
const PAY_PER_METRE := 0.85

const JOB_DROPOFF := &"job_dropoff"
## Scrap, metal and parts jobs end at the salvage yard's drop-off socket
## (`scenes/world/salvage_yard/salvage_yard.tscn`), wherever the yard stands.
## A template's `drop_at` names it; without one in the world they fall back
## to a street `job_dropoff`.
const SALVAGE_YARD := &"salvage_yard"
const DROPOFF_FALLBACK: Array[StringName] = [&"weed_client", &"heist_order_drop", &"apartment"]

## Jobs start with a talk step: the giver stands on a `job_giver` socket,
## explains the work in a line and hands over what it needs. Jobs with `van`
## also park a base van on a `job_van` socket for the crew. Templates with
## `talk: false` (the dumpster and ATM collect jobs) skip it: the first
## step's pins show the moment the job is taken, and `giver.gives` goes
## straight into the worker's pockets.
const JOB_GIVER := &"job_giver"
const JOB_VAN := &"job_van"
## Van jobs stand their giver on the nearest of these within VAN_GIVER_RANGE
## of the van (else beside the van), so the brief and the van are together.
const JOB_VAN_GIVER := &"job_van_giver"
const VAN_GIVER_RANGE := 20.0
const GIVER_SCENE := "res://scenes/npc/job_giver_npc.tscn"
const VAN_SCENE := "res://scenes/vehicles/base_van.tscn"
const GIVER_FALLBACK: Array[StringName] = [&"weed_client", &"job_pickup", &"heist_order_drop"]
const VAN_FALLBACK: Array[StringName] = [&"job_pickup", &"heist_order_drop"]
## A delivery box set down (not held, not in a van) this close to the drop counts.
const BOX_DROP_RADIUS := 3.5
## A giver who died before paying: whoever covers their money says this
## (`%s` is the dead giver's name).
const STAND_IN_LINE := "%s won't be paying anybody anymore. I've got the envelope. Here, count it somewhere else."
## What a giver says when there is no `paid_line`.
const PAID_LINE := "Job's done? Good. Here's your money."
const GIVER_NAMES: Array[String] = ["Sal", "Dmitri", "Rosa", "Nico", "Tash", "Benny", "Marta",
	"Lev", "Junior", "Paulie", "Ines", "Vic"]
## The women in the name pools ([constant GIVER_NAMES], [constant FARE_NAMES],
## [constant HIT_NAMES]); every other name there is a man's. A named body is
## a skin of its name's sex ([method body_for], [method body_fits]), so a
## "Rosa" never stands on a male model (player report, 0.14.7).
const FEMALE_NAMES: Array[String] = ["Rosa", "Tash", "Marta", "Ines",  # NO_TRANSLATE
	"Mrs. Okafor", "Lena", "Priya", "Marisol", "Donna"]

## Loose pistol rounds the gear step wants on top of the pistol (one spare
## magazine's worth; a bought pistol comes loaded).
const HIT_ROUNDS := 8

## Taxi Driver ([TaxiShift]): the cab, its paint, and the shift's fares. A
## fare's pay is a flag fall plus a rate per metre between its two stops
## (straight line), in $5 steps; the job pays `base` plus every fare.
## Balance (Brookhatten, 13 stops): a fare leg is 90-260 m, so a fare pays
## $80-180 and takes about 50 s (to the kerb, boarding, the drive, out); a
## 3-fare shift is about 4 real minutes for ~$450, a little over a Courier Run
## per minute. No gear to buy.
const TAXI_SCENE := "res://scenes/vehicles/sedan.tscn"
const TAXI_PAINT := "res://assets/Vehicles/Sedan/Sedan_car5_taxi.png"
const TAXI_FARES_MIN := 2
const TAXI_FARES_MAX := 4
const TAXI_FLAG := 25
const TAXI_PER_METRE := 0.6
const TAXI_FARE_STEP := 5
## A fare's ride is at least this long (straight line between the stops).
const TAXI_MIN_RIDE := 90.0
## The next pickup is within this of the last drop-off when it can be.
const TAXI_NEXT_PICKUP := 170.0
const FARE_SCENE := "res://scenes/npc/taxi_fare_npc.tscn"
## Who calls a cab ([TaxiFareNpc]'s name tag and the tracker rows).
const FARE_NAMES: Array[String] = ["Mrs. Okafor", "Dino", "Big Terry", "Lena", "Gus", "Priya",
	"Old Man Haskins", "Marisol", "Kev", "Yuri", "Donna", "Tiny"]

## Small square art shown on the phone's job card that is not an item.
const ICON_FILES := {
	&"atm": "res://assets/UI/Item_Icons/job_atm.png",
	&"van": "res://assets/UI/Item_Icons/job_van.png",
	&"trash_bag": "res://assets/UI/Item_Icons/job_trash_bag.png",
	&"dumpster": "res://assets/UI/Item_Icons/job_dumpster.png",
	&"taxi": "res://assets/UI/Item_Icons/job_taxi.png",
}

## `glyph`: the drawn icon on the phone's job row ([method HubTile.paint_glyph]).
## `icons`: two ids (items, or keys of [constant ICON_FILES]) side by side on
## the phone card. `giver`: who hands the job out, their one-line brief and
## what they give (item id -> count; "n" means the rolled count, "n+1" one more).
## `giver.paid_line`: what they say when the worker comes back for the money.
## `giver.fixed`: the brief comes from the map-placed [JobGiverNpc] whose
## `serves` is this template (`name` is his), not a spawned one.
## Every phone job template, by id. A static var so mods add jobs
## (`hood.jobs.add_template`); the game never changes it.
static var TEMPLATES := {
	&"courier": {
		"title": "Courier Run",
		"tag": "DELIVERY",
		"blurb": "Load the boxes into the van, drop them across town.",
		"drops": Vector2i(2, 4),
		"base": 110,
		"van": true,
		"icons": [&"job_parcel", &"van"],
		"glyph": &"truck",
		"giver": {"role": "Dispatcher",  # TRANSLATE
			"line": "That's your van. Boxes in the back, addresses are on your phone, then park it right back here. Scratch it and it comes out of your pay.",
			"paid_line": "Van's back and nothing's on fire. Here's your money. Don't blow it on scratch cards."},
	},
	&"weed_round": {
		"title": "Corner Round",
		"tag": "WEED",
		"blurb": "Take the packs and sell them on the street.",
		"count": Vector2i(2, 4),
		"base": 120,
		"icons": [&"weed_pack", &"dlloral"],
		"glyph": &"leaf",
		"giver": {"role": "Supplier", "gives": {&"weed_pack": "n"},  # TRANSLATE
			"line": "Here's the packs. Sell to anyone who's buying. Not in front of a cop, genius.",
			"paid_line": "Packs gone, nobody in cuffs. Here's your cut. Same time next week."},
	},
	&"atm_parts": {
		"title": "Box Parts",
		"tag": "ATM",
		"blurb": "Crack ATMs, bring the guts to the salvage yard.",
		"count": Vector2i(1, 3),
		"base": 160,
		"drop_at": SALVAGE_YARD,
		"icons": [&"atm", &"lockpick"],
		"glyph": &"atm",
		"talk": false,
		"needs_picks": true,
		"giver": {"role": "Fence", "gives": {&"lockpick": "n+1"},  # TRANSLATE
			"line": "Take these picks. Pop the machines, take the guts to the salvage yard. Whatever cash falls out is your business.",
			"paid_line": "Parts are in. Here's your money. Wash your hands, you smell like a bank."},
	},
	&"scrap": {
		"title": "Scrap Haul",
		"tag": "SCRAP",
		"blurb": "Search dumpsters, haul the metal to the salvage yard.",
		"count": Vector2i(2, 3),
		"base": 100,
		"drop_at": SALVAGE_YARD,
		"icons": [&"dumpster", &"sheet_metal"],
		"glyph": &"wrench",
		"talk": false,
		"giver": {"role": "Yard Boss",  # TRANSLATE
			"line": "Dumpsters. Sheet metal. Bring it to the salvage yard. Yes, you dig with your hands, princess.",
			"paid_line": "That's real metal for once, not a shopping cart. Here's your money, princess."},
	},
	&"trash": {
		"title": "Trash Collector",
		"tag": "TRASH",
		"blurb": "Collect street trash, van it to the chute. More bags, more pay.",
		"count": Vector2i(6, 12),
		"base": 50,
		"per_bag": 15,
		"van": true,
		"icons": [&"trash_bag", &"van"],
		"glyph": &"trash",
		"giver": {"role": "Sanitation",  # TRANSLATE
			"line": "That's your van. Bags off the street, down the chute at the dump, van back here. Smells like shit, pays like shit, but it pays.",
			"paid_line": "Van's back, chute's full, and you stink. Here's your money. Shower before you spend it."},
	},
	&"locksmith": {
		"title": "Door Locksmith",
		"tag": "LOCKS",
		"blurb": "Tenants locked out across town. Pick their doors open.",
		# 1 to LOCKSMITH_MAX_DOORS doors; pay comes from LOCKSMITH_PAY, not `base`.
		"count": Vector2i(1, 3),
		"base": 120,
		"icons": [&"lockpick", &"advanced_lockpick"],
		"glyph": &"key",
		"giver": {"role": "Landlord", "gives": {&"lockpick": "n+1"},  # TRANSLATE
			"line": "Tenants keep locking themselves out, the idiots. Picks are yours, I sent you the addresses. Pop every one and don't steal shit.",
			"paid_line": "Everybody's back inside and nothing's missing. I checked. Here's your money."},
	},
	# A shift behind the wheel: the cab is a job vehicle (`van` with its own
	# `vehicle` scene and `paint`), the fares are rolled by [TaxiShift].
	&"taxi": {
		"title": "Taxi Driver",
		"tag": "TAXI",
		"blurb": "Drive the cab. Pick people up at the kerb, drop them where they're going.",
		"count": Vector2i(TAXI_FARES_MIN, TAXI_FARES_MAX),
		"base": 60,
		"van": true,
		"vehicle": TAXI_SCENE,
		"paint": TAXI_PAINT,
		"van_label": "Your cab",
		"return_text": "Bring the cab back",
		"return_mark": "Return the cab",
		"icons": [&"taxi", &"dlloral"],
		"glyph": &"taxi",
		"giver": {"role": "Dispatcher",  # TRANSLATE
			"line": "That's your cab. People call, I send them to your phone. Pull up at the kerb, they get in, you drive. Meter's on me, the scenic route is on you.",
			"paid_line": "Cab's back, nobody's bleeding on my seats. Here's your money. Gas money is your problem."},
	},
	&"hitman": {
		"title": "Hitman Contract",
		"tag": "HIT",
		"blurb": "See Lenny at the black market, gear up, take out the mark.",
		"base": 420,
		"icons": [&"pistol", &"pistol_ammo"],
		"glyph": &"crosshair",
		"giver": {"role": "Broker", "name": "Lenny", "fixed": true,  # TRANSLATE
			"line": "One name, one bullet, no witnesses. You'll want a piece: dealer's right there, cash only. Anyone sees you, they call the cops, and the cops shoot.",
			"paid_line": "Heard it on the scanner. Clean enough. Here's your money. Now forget my face."},
		# Bought from the black-market dealer, or already in the bag.
		"needs": {&"pistol": 1, &"pistol_ammo": HIT_ROUNDS},
		"shop": &"blackmarket_vendor",
	},
}

## Doors a locksmith job sends the worker to: lockpick-only doors this far
## apart at least, so the pins spread across town.
const LOCKSMITH_SPREAD := 18.0
## A locksmith job never asks for more doors than this.
const LOCKSMITH_MAX_DOORS := 3
## Locksmith pay by door count: a random amount in [min, max], in $10 steps.
## The more doors, the more each one is worth (the trip across town adds up).
const LOCKSMITH_PAY := {
	1: Vector2i(180, 240),
	2: Vector2i(450, 600),
	3: Vector2i(900, 1100),
}
## Hit targets stand this far from the broker at least.
const HIT_MIN_DISTANCE := 45.0
## Nothing above this height is in the sewers. Below it a spot only counts
## as underground inside a sewer chunk ([method SewerChunk.holds]): low
## streets sit at -3 / -4 m. Steps whose target is down there pin the
## `underpass` stairs instead while the worker is still up on the street.
const UNDERGROUND_Y := -2.0
const HIT_TARGET_SCENE := "res://scenes/npc/hit_target_npc.tscn"
const HIT_NAMES: Array[String] = ["Frankie Two-Times", "Little Sonny", "Gus the Weasel",
	"Eddie Nails", "Vinnie Pockets", "Charlie Mouth", "Tommy Ledger", "Joey Snaps"]

const TAG_COLORS := {
	"DELIVERY": Color("8eb4e8"),
	"WEED": Color("7fcf6a"),
	"ATM": Color("e2393f"),
	"SCRAP": Color("b9a38a"),
	"TRASH": Color("9fb36a"),
	"LOCKS": Color("d9b45a"),
	"HIT": Color("e2393f"),
	"TAXI": Color("d8c52a"),
}


static func template(id: StringName) -> Dictionary:
	return TEMPLATES.get(id, {})


## [param who] (an untranslated pool name) is a woman's ([constant FEMALE_NAMES]).
static func is_female_name(who: String) -> bool:
	return FEMALE_NAMES.has(who)


## Host: a random street skin of [param who]'s sex. No name: any skin.
static func body_for(who: String) -> String:
	if who.is_empty():
		return CharacterVisual.random_model_path()
	return CharacterVisual.random_model_path_of(is_female_name(who))


## [param model] can carry [param who]: a skin of the same sex. An empty model
## is the scene's own (male) body; an empty name fits any body.
static func body_fits(model: String, who: String) -> bool:
	if who.is_empty():
		return true
	return CharacterVisual.is_female_model(model) == is_female_name(who)


static func template_ids() -> Array:
	return TEMPLATES.keys()


static func tag_color(tag: String) -> Color:
	return TAG_COLORS.get(tag, Color("62e093"))


## Phone card art for an icon id: a [constant ICON_FILES] picture, else the item icon.
static func icon(id: StringName) -> Texture2D:
	if ICON_FILES.has(id):
		var path: String = ICON_FILES[id]
		return load(path) as Texture2D if ResourceLoader.exists(path) else null
	var item := ItemDB.get_item(id) if ItemDB != null else null
	return Placeholder.icon_for(item) if item != null else null


## Templates whose drop step ends at the salvage yard.
static func yard_templates() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in TEMPLATES:
		if StringName((TEMPLATES[id] as Dictionary).get("drop_at", &"")) == SALVAGE_YARD:
			out.append(id)
	return out


## False for templates whose job starts on the work itself (no giver to meet).
static func has_talk(id: StringName) -> bool:
	return bool(template(id).get("talk", true))


## Locksmith: the [constant LOCKSMITH_PAY] span for [param doors] (clamped to 1..max).
static func locksmith_pay_span(doors: int) -> Vector2i:
	return LOCKSMITH_PAY[clampi(doors, 1, LOCKSMITH_MAX_DOORS)]


## Locksmith: a random pay for [param doors], in $10 steps inside its span.
static func locksmith_pay(doors: int) -> int:
	var span := locksmith_pay_span(doors)
	return randi_range(ceili(span.x / 10.0), floori(span.y / 10.0)) * 10


## Taxi Driver: what a fare between two stops [param metres] apart pays.
static func taxi_fare(metres: float) -> int:
	var raw := float(TAXI_FLAG) + maxf(metres, 0.0) * TAXI_PER_METRE
	return maxi(TAXI_FLAG, roundi(raw / TAXI_FARE_STEP) * TAXI_FARE_STEP)


static func roll_count(id: StringName) -> int:
	var span: Vector2i = template(id).get("count", Vector2i(1, 1))
	return randi_range(span.x, maxi(span.x, span.y))
