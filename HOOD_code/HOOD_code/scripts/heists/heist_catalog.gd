class_name HeistCatalog
extends RefCounted

## Static data for the Kastel HQ heist planner: neighbourhoods, heist sites,
## the territory missions, the planner shop, side missions and real estate.
##
## Everything the planner shows comes from here. The world only needs a
## [HeistSite] whose `site_id` matches a heist's `site` for it to become
## playable — until then the row shows as "site not placed" and the map
## camera flies to `map_hint` instead.
##
## Progression:
##   Each row names the Kastel rank that opens it (`rank`, a [FamilyRanks]
##   id; [method required_rank]). The tutorial job ([constant FIRST_HEIST])
##   has none, so a fresh crew can always plan it. [UnlockCatalog] turns every
##   ranked row into an unlock (`mission_<id>`, [method unlock_id]) that
##   [Unlocks] stores once the household reaches the rank (sticky, saved,
##   replicated, one UNLOCKED card each), and [method Heists.heist_lock_reason]
##   reads it. Neighbourhoods only group and rate the jobs; old saves that
##   bought neighbourhood unlocks still load (the ledger is ignored).
##
## [constant HEISTS] is the one mission list the planner shows. Rows with
## `kind` [constant KIND_HEIST] (the default) are heists on a [HeistSite];
## the other kinds are territory missions against the Harbour Boys, run by
## [MissionRunner] off the row's `mission` spec (see [constant MISSION_KINDS]).
## Every kind starts through the same path ([method Heists.request_start],
## ready check at the shelf, red timer).
##
## Heist row keys:
##   id            StringName, unique.
##   kind          [constant KIND_HEIST] (default) / [constant KIND_VEHICLE] /
##                 [constant KIND_COMBAT] / [constant KIND_DEFUSE]. The planner
##                 draws the row's icon from it.
##   name          Planner title.
##   picture       MISSIONS backdrop, from tools/estate_pictures.tscn.
##   neighbourhood Key into [constant NEIGHBOURHOODS].
##   site          HeistSite.site_id somewhere in the world scene.
##   map_hint      World point the map flies to when no site is placed.
##   difficulty    1..5 skulls shown next to the name.
##   profit        Vector2i(min, max) total cash split across the site's stacks.
##   respect       Household respect on completion.
##   rank          Optional [FamilyRanks] id the household must reach before
##                 the row can be planned. Harder, better-paying jobs ask a
##                 higher rank. None (or On Trial) = open from the start.
##   hours         In-game hours on the red HUD timer (1h = 30 real seconds,
##                 shown as real minutes:seconds, so 10h reads "05:00";
##                 [constant GameState.DAY_LENGTH_SECONDS] / 24). The clock
##                 starts at the HQ ready check, so it covers the drive both ways.
##                 The timer runs `hours` x TIMER perk + [constant EXTRA_HOURS].
##   contraband    { item_id: stars 1..5 } — what may be lying around.
##   loot          Item ids that count as "stolen goods" in the recap.
##   requirements  [{ id, count }] minimum gear. START is refused until the
##                 crew's bags hold it, every player's counted together
##                 ([method Heists.gear_rows]); a gun or armor row asks for at
##                 most one per player in the session, and worn armor counts.
##                 A better piece stands in for a plainer one
##                 ([constant GEAR_STAND_INS]); any gun fills a gun row and
##                 any carried gun's rounds a rounds row ([method gear_class]).
##   guide_extras  [{ id, count }] extra planner-guide chips (e.g. pistol
##                 rounds after the pistol) that are not required to ORDER.
##   rivals        { faction, waves, size, delay } respawn pressure after the
##                 first crew inside is down. `waves` 0 disables it. A site
##                 held by guards, not a gang, sets `crowd`
##                 [constant RIVALS_GUARDS] instead of `faction`: the waves are
##                 vested guards like the site's own ([method rivals_are_guards]).
##   min_bags      Optional. Bags that must reach HQ to finish; defaults to
##                 [constant MIN_BAG_SHARE] of the site's stacks (4 of 7).
##                 [constant FIRST_HEIST] overrides this to 1.
##   guided        Optional. Pins the money for the crew: one pin on the
##                 nearest stack still to pack ([method Heists.active_waypoints]),
##                 and on printer clumps while inside when `bonus_loot` is on.
##                 Defaults to true only for [constant FIRST_HEIST]; later
##                 jobs make the crew search for the cash.
##   bonus_loot    Optional. false drops the optional "Grab any contraband
##                 you find" tracker row and its printer pins; whatever
##                 stands there is still stealable and still listed in the
##                 recap. Defaults to true; [constant FIRST_HEIST] is just
##                 the cash.
##   breach_label  Optional. The breach pin and tracker row ([method
##                 breach_label]); defaults to [constant BREACH_LABEL].
##   blurb         One or two short lines of lore about the place: who runs
##                 it, what it was, what goes on there. No steps or game
##                 terms (the objectives and gear chips say those). Shown
##                 on the planner card and the active job's quest entry,
##                 on every map ([PlannerWorld] does not override it).
##   profit        (missions) Payout range. Paid to the family bank on success;
##                 the van job pays what its money bags bank instead.
##   mission       (missions) Spec for [MissionRunner]: socket ids and numbers.
##                 See the mission rows below.

const KIND_HEIST := &"heist"
const KIND_VEHICLE := &"vehicle"
const KIND_COMBAT := &"combat"
const KIND_DEFUSE := &"defuse"
## Every kind a row may carry. Anything but a heist is a territory mission.
const MISSION_KINDS: Array[StringName] = [KIND_HEIST, KIND_VEHICLE, KIND_COMBAT, KIND_DEFUSE]
## The MISSIONS marquee kicker per kind ([method kind_label]): what sort of
## job it is. Fights with the Harbour crews read RIVALS; the van, convoy and
## bomb jobs read MISSION.
const KIND_LABELS: Dictionary = {
	KIND_HEIST: "HEIST",
	KIND_COMBAT: "RIVALS",
	KIND_VEHICLE: "MISSION",
	KIND_DEFUSE: "MISSION",
}

## [MissionRunner] modes (`mission.mode`). Two vehicle missions share a kind.
const MODE_WIPEOUT := &"wipeout"
const MODE_VANS := &"vans"
const MODE_CONVOY := &"convoy"
const MODE_BOMBS := &"bombs"

const MONEY_BAG := &"money_bag"
## `rivals.crowd` of a site held by guards, not a gang (the Midtown Bank): its
## waves are vested guards ([method rivals_are_guards], [method Heists._spawn_wave]).
const RIVALS_GUARDS := &"guards"
## The breach pin and tracker row when a row names no `breach_label`.
const BREACH_LABEL := "Breach the apartment"
## Requirement id -> better items that count for it in the gear guard (a
## medium vest covers a vest row, an advanced lockpick a lockpick row). Read by
## the crew count ([method Heists.gear_rows]: gear chips, missing-gear line,
## START guard, the story's Stock up on lockpicks) and the basket check.
const GEAR_STAND_INS: Dictionary = {
	&"body_vest": [&"body_vest_medium"],
	&"lockpick": [&"advanced_lockpick"],
}
## Gear guard classes ([method gear_class]). A gun row ("2 pistols") takes any
## gun the crew carries; a rounds row ("48 pistol rounds") takes the rounds of
## any gun the crew carries, the ones loaded in the guns too. Every other row
## takes its own item and its [constant GEAR_STAND_INS].
const GEAR_GUN := &"gun"
const GEAR_ROUNDS := &"rounds"
const FIRST_HEIST := &"sewer_stash"
## [method unlock_id] prefix: the [UnlockCatalog] row that opens a ranked job.
const UNLOCK_PREFIX := "mission_"
const MIN_BAG_SHARE := 4.0 / 7.0
## In-game hours every row's red timer gets on top of its `hours` (10h = 5 real
## minutes, 0.14.12). Added after the TIMER perks scale `hours`, so the bonus is
## the same five minutes for every crew ([method Heists.hours_for]).
const EXTRA_HOURS := 10.0
## REAL_ESTATE id of the crib (the story's PlayersGarage), owned from the start.
const PLAYERS_GARAGE := &"players_garage"

const NEIGHBOURHOODS: Array[Dictionary] = [
	{
		"id": &"underpass",
		"name": "The Underpass",
		"difficulty": 1,
		"blurb": "Sewer rooms under downtown. Harbour Boys stash product behind the NO ENTRY door.",
	},
	{
		"id": &"south_docks",
		"name": "South Docks",
		"difficulty": 2,
		"blurb": "The yard past the south wall. Harbour Boys run the whole block.",
	},
	{
		"id": &"canal_street",
		"name": "Canal Street",
		"difficulty": 2,
		"blurb": "The west end of Canal Street. Lock-ups, a car lot and Harbour lookouts on every corner.",
	},
	{
		"id": &"downtown",
		"name": "Downtown",
		"difficulty": 2,
		"blurb": "Shops, neon and the big parking garage. Harbour Boys park their business on the roof.",
	},
	{
		"id": &"industrial",
		"name": "Industrial Park",
		"difficulty": 3,
		"blurb": "The old factory at the end of the docks road. Heavy crews, big hauls.",
	},
	{
		"id": &"narrows",
		"name": "The Narrows",
		"difficulty": 4,
		"blurb": "Tenements across the Rivergate bridge. Harbour Boys hold every alley south of Canal Street East.",
	},
	{
		"id": &"midtown",
		"name": "Midtown",
		"difficulty": 5,
		"blurb": "Glass, brick and money. The banks up on the plaza wash the Harbour Boys' cash.",
	},
]

const HEISTS: Array[Dictionary] = [
	{
		"id": &"sewer_stash",
		"kind": KIND_HEIST,
		"name": "Sewer Stash Room",
		"picture": "res://assets/UI/Heists/sewer_stash.png",
		"neighbourhood": &"underpass",
		"site": &"sewer_stash",
		"map_hint": Vector3(-26.0, -4.0, 43.0),
		"difficulty": 1,
		"profit": Vector2i(2400, 3600),
		"respect": 100,
		"hours": 10.0,
		"contraband": {
			&"money_printer_small": 3,
			&"money_printer_medium": 2,
		},
		"loot": [
			&"money_printer_small", &"money_printer_medium",
			&"money_printer_rack_medium", &"money_printer_rack_large",
		],
		"requirements": [
			{"id": &"lockpick", "count": 3},
			{"id": &"pistol", "count": 1},
		],
		"guide_extras": [
			{"id": &"pistol_ammo", "count": 24},
		],
		"min_bags": 1,
		# The tutorial job is the cash: the printer racks stay as the room's
		# look (still stealable, still in the recap), with no row or pin.
		"bonus_loot": false,
		"rivals": {"faction": &"harbour", "waves": 1, "size": 3, "delay": 14.0},
		"blurb": "Old maintenance rooms in the sewers under Eastgate, bricked up after the flood. The Harbour Boys dug them open again to keep their cash where no cop wants to wade.",
	},
	{
		# Quay Works, Depot Lane. The docks job without a drill: one picked
		# street door, two floors, printers on both.
		"id": &"harbour_depot",
		"kind": KIND_HEIST,
		"name": "Harbour Depot",
		"picture": "res://assets/UI/Heists/harbour_depot.png",
		"neighbourhood": &"south_docks",
		"site": &"harbour_depot",
		"map_hint": Vector3(73.0, 0.0, 138.0),
		"difficulty": 2,
		"profit": Vector2i(6000, 9000),
		"respect": 150,
		"rank": FamilyRanks.RANK_SOLDIER,
		"hours": 11.0,
		"contraband": {
			&"money_printer_large": 4,
			&"money_printer_medium": 4,
			&"money_printer_small": 4,
		},
		"loot": [
			&"money_printer_small", &"money_printer_medium", &"money_printer_large",
			&"money_printer_rack_medium", &"money_printer_rack_large",
		],
		"requirements": [
			{"id": &"lockpick", "count": 3},
			{"id": &"pistol", "count": 2},
			{"id": &"pistol_ammo", "count": 48},
		],
		"min_bags": 5,
		"rivals": {"faction": &"harbour", "waves": 3, "size": 4, "delay": 11.0},
		"blurb": "Depot Lane is named after it: the old dock freight office, two floors of soot and brick. The Harbour Boys got it off a widow for a dollar and never changed the sign.",
	},
	{
		"id": &"harbour_counting_house",
		"kind": KIND_HEIST,
		"name": "Harbour Counting House",
		"picture": "res://assets/UI/Heists/harbour_counting_house.png",
		"neighbourhood": &"south_docks",
		"site": &"harbour_counting_house",
		"map_hint": Vector3(-50.0, 0.0, 157.0),
		"difficulty": 2,
		"profit": Vector2i(8000, 12000),
		"respect": 180,
		"rank": FamilyRanks.RANK_FIELD_SERGEANT,
		"hours": 12.0,
		"contraband": {
			&"money_printer_large": 4,
			&"money_printer_medium": 4,
			&"money_printer_small": 4,
		},
		"loot": [
			&"money_printer_small", &"money_printer_medium", &"money_printer_large",
			&"money_printer_rack_medium", &"money_printer_rack_large",
		],
		# Plain picks open the office doors; the drill is only for the vault
		# on the counting floor, so the first docks job is doable (min bags)
		# before the drill perk. The planner drops locked gear from ORDER.
		"requirements": [
			{"id": &"lockpick", "count": 3},
			{"id": &"drill", "count": 1},
			{"id": &"pistol", "count": 2},
			{"id": &"pistol_ammo", "count": 48},
		],
		"min_bags": 5,
		"rivals": {"faction": &"harbour", "waves": 3, "size": 4, "delay": 11.0},
		"blurb": "A shipping line's head office once, three floors of marble and ledgers. Now the Harbour Boys count the whole waterfront's take there every Friday night.",
	},
	{
		# Quay Works, Depot Lane. The roll door only gives to a drill, so this
		# is the first industrial job: one drill job in, one floor, six stacks.
		"id": &"harbour_yard",
		"kind": KIND_HEIST,
		"name": "Harbour Yard Warehouse",
		"picture": "res://assets/UI/Heists/harbour_yard.png",
		"neighbourhood": &"industrial",
		"site": &"harbour_yard",
		"map_hint": Vector3(73.0, 0.0, 176.0),
		"difficulty": 3,
		"profit": Vector2i(10000, 15000),
		"respect": 240,
		"rank": FamilyRanks.RANK_ENFORCER,
		"hours": 12.0,
		"contraband": {
			&"money_printer_medium": 4,
			&"money_printer_small": 3,
			&"money_printer_large": 2,
		},
		"loot": [
			&"money_printer_small", &"money_printer_medium", &"money_printer_large",
			&"money_printer_rack_medium", &"money_printer_rack_large",
		],
		"requirements": [
			{"id": &"drill", "count": 1},
			{"id": &"shotgun", "count": 2},
			{"id": &"shotgun_shell", "count": 36},
			{"id": &"pistol", "count": 2},
			{"id": &"pistol_ammo", "count": 48},
		],
		"min_bags": 4,
		"rivals": {"faction": &"harbour", "waves": 4, "size": 5, "delay": 10.0},
		"breach_label": "Breach The Warehouse",
		"blurb": "A tyre warehouse at the bottom of Tower Row that went bust years ago. The shutters stay down, the lights stay on all night, and the street has learned not to ask.",
	},
	{
		"id": &"industrial_warehouse",
		"kind": KIND_HEIST,
		"name": "Harbour Shipping Warehouse",
		"picture": "res://assets/UI/Heists/industrial_warehouse.png",
		"neighbourhood": &"industrial",
		"site": &"industrial_warehouse",
		"map_hint": Vector3(32.0, 0.0, 160.0),
		"difficulty": 3,
		# Ten stacks: three on the packing tables, two on the office desks, and
		# upstairs behind the drilled strongroom door two on its table, one on
		# the floor and one in each safe. The five-bag minimum needs only the
		# loading door; the strongroom and its safes are the extra.
		"profit": Vector2i(16000, 22000),
		"respect": 300,
		"rank": FamilyRanks.RANK_LIEUTENANT,
		"hours": 14.0,
		"contraband": {
			&"money_printer_large": 4,
			&"money_printer_medium": 4,
			&"money_printer_small": 3,
		},
		"loot": [
			&"money_printer_small", &"money_printer_medium", &"money_printer_large",
			&"money_printer_rack_large",
		],
		# Harbour Boys keep coming here (four waves of five), so the crew comes
		# kitted: a rifle each with three mags apiece for a duo, masks, vests.
		# Two drills (four jobs): the loading door, the strongroom door, two safes.
		"requirements": [
			{"id": &"drill", "count": 2},
			{"id": &"rifle", "count": 2},
			{"id": &"rifle_ammo", "count": 180},
			{"id": &"robber_mask", "count": 2},
			{"id": &"body_vest", "count": 2},
		],
		"min_bags": 5,
		"rivals": {"faction": &"harbour", "waves": 4, "size": 5, "delay": 9.0},
		"breach_label": "Breach The Warehouse",
		"blurb": "The old cannery on The Quay, hollow since the fishing boats stopped coming in. Everything the Harbour Boys move goes through it now, and they guard it like a church.",
	},
	{
		"id": &"harbour_tenement",
		"kind": KIND_HEIST,
		"name": "Narrows Stash House",
		"picture": "res://assets/UI/Heists/harbour_tenement.png",
		"neighbourhood": &"narrows",
		"site": &"harbour_tenement",
		"map_hint": Vector3(222.5, 0.0, 70.0),
		"difficulty": 4,
		"profit": Vector2i(20000, 28000),
		"respect": 400,
		"rank": FamilyRanks.RANK_CAPO,
		"hours": 15.0,
		"contraband": {
			&"money_printer_large": 3,
			&"money_printer_medium": 3,
			&"money_printer_small": 2,
		},
		"loot": [
			&"money_printer_small", &"money_printer_medium", &"money_printer_large",
			&"money_printer_rack_large",
		],
		# Two drills: the counting-room vault plus the boss's three safes.
		"requirements": [
			{"id": &"advanced_lockpick", "count": 3},
			{"id": &"drill", "count": 2},
			{"id": &"shotgun", "count": 2},
			{"id": &"shotgun_shell", "count": 36},
		],
		"min_bags": 5,
		"rivals": {"faction": &"harbour", "waves": 3, "size": 4, "delay": 10.0},
		"blurb": "A four-storey walk-up the landlord gave up on. The Harbour Boys pay the families downstairs to keep their mouths shut and run the floors above like a bank.",
	},
	{
		"id": &"harbour_den",
		"kind": KIND_HEIST,
		"name": "Harbour Den",
		"picture": "res://assets/UI/Heists/harbour_den.png",
		"neighbourhood": &"narrows",
		"site": &"harbour_den",
		"map_hint": Vector3(221.0, 0.0, 97.0),
		"difficulty": 4,
		"profit": Vector2i(26000, 36000),
		"respect": 480,
		"rank": FamilyRanks.RANK_STREET_BOSS,
		"hours": 16.0,
		"contraband": {
			&"money_printer_medium": 3,
			&"money_printer_large": 2,
			&"money_printer_small": 1,
		},
		"loot": [
			&"money_printer_small", &"money_printer_medium", &"money_printer_large",
			&"money_printer_rack_medium", &"money_printer_rack_large",
		],
		# One drill: the top-floor vault door, then one of the two safes.
		"requirements": [
			{"id": &"drill", "count": 1},
			{"id": &"advanced_lockpick", "count": 2},
			{"id": &"shotgun", "count": 2},
			{"id": &"shotgun_shell", "count": 36},
		],
		"min_bags": 5,
		"rivals": {"faction": &"harbour", "waves": 4, "size": 4, "delay": 9.0},
		"blurb": "Every Harbour Boy had his first drink at this bar. They play cards till sunrise, sleep upstairs, and keep the boss's savings on the top floor.",
	},
	{
		"id": &"midtown_bank",
		"kind": KIND_HEIST,
		"name": "First Midtown Bank",
		"picture": "res://assets/UI/Heists/midtown_bank.png",
		"neighbourhood": &"midtown",
		"site": &"midtown_bank",
		"map_hint": Vector3(254.0, 6.3, -74.0),
		"difficulty": 5,
		# 48 stacks: 26 on the tables of the 22 barred cells on the two vault
		# storeys (lockpick gates), 8 loose and 11 in drill safes in the three
		# strongrooms, 2 on the safe deposit room's table, one in the
		# manager's safe. A stack is worth what it was
		# when the bank held 36 (110-160k), so sixteen bags pay about what the
		# old twelve did.
		"profit": Vector2i(150000, 210000),
		"respect": 1000,
		"rank": FamilyRanks.RANK_CONSIGLIERE,
		"hours": 18.0,
		"contraband": {},
		"loot": [],
		# Eight drills (two jobs each, sixteen jobs): the four vault doors
		# (metal_door) and the twelve safes, one job apiece. The picks are for
		# the cell gates and the staff doors.
		"requirements": [
			{"id": &"drill", "count": 8},
			{"id": &"advanced_lockpick", "count": 6},
			{"id": &"shotgun", "count": 2},
			{"id": &"shotgun_shell", "count": 48},
			{"id": &"pistol", "count": 2},
		],
		"guide_extras": [
			{"id": &"pistol_ammo", "count": 48},
		],
		"min_bags": 16,
		# A drill going on a safe trips the alarm: the crew at the bank goes
		# WANTED and chase units pull up at the front door ([method police_on_breach]).
		"police_on_breach": true,
		# Bank security, never a gang: the waves are vested guards posted like
		# the bank's own ([constant RIVALS_GUARDS]).
		"rivals": {"crowd": RIVALS_GUARDS, "waves": 5, "size": 5, "delay": 12.0},
		"breach_label": "Break Into The Bank",
		"blurb": "The oldest bank in Brookhatten, all oak and brass on Bank Plaza. Half of Harbour's dirty money walks out of its vaults clean, and the manager sleeps just fine.",
	},
	# --- Territory missions against the Harbour Boys ([MissionRunner]) ------
	# Sockets live under QuestSockets/Missions in the world scene; `map_hint`
	# is the Brookhatten socket spot (the planner flies to the sockets).
	# Balance (1h = 30 s; HQ to the docks is a 40-60 s drive):
	# (clocks are the rows' `hours`; every timer runs [constant EXTRA_HOURS]
	# = 10 h = 5 min longer since 0.14.12, so Defuse is 17 h = 8:30 on screen)
	#   Wipe-out  8 h clock, 8 Harbour Boys, 3.5-4.5k  ~ 1k / min
	#   Vans      10 h clock, 3 bags 4-6k + printers and guns, 2 bags to finish
	#   Intercept 8 h clock, the van waits up to 3 h (90 s) and drives ~580 m
	#             of OuterLoop at 9 m/s (~65-70 s once it rolls), 3-4k.
	#             Smoke `_test_convoy_route` keeps the drive over 55 s.
	#             0.14.17: 3 trap bombs lent to each player, 3 marked spots
	#             260 m down the leg (~105 m from HQ, ~29 s after it rolls);
	#             all three down sends the van within 0.5 h (15 s). HQ ->
	#             spots ~20 s on foot, so ~1.5-2.5 min a run, 1.2-2k / min.
	#   Defuse    7 h clock, 4 cars, 2 bombs, 2.5-3.5k
	# Phone jobs pay ~$100-150 a real minute, early heists 300-1500 (over the
	# row's hours; the extra 5 minutes are slack, smoke asks $250+ over the
	# whole clock).
	{
		# Combat: Harbour Boys camp the fenced container yard in the South
		# Docks (`wipeout_spawn` sockets, `per_spot` each). Kill them all.
		"id": &"harbour_wipeout",
		"kind": KIND_COMBAT,
		"name": "Container Yard Sweep",
		"picture": "res://assets/UI/Heists/harbour_wipeout.png",
		"neighbourhood": &"south_docks",
		"map_hint": Vector3(39.0, -3.0, -23.0),
		"difficulty": 2,
		"profit": Vector2i(3500, 4500),
		"respect": 80,
		"rank": FamilyRanks.RANK_SOLDIER,
		"hours": 8.0,
		"contraband": {},
		"loot": [],
		"requirements": [
			{"id": &"pistol", "count": 2},
			{"id": &"pistol_ammo", "count": 48},
		],
		"mission": {
			"mode": MODE_WIPEOUT,
			"spawn": &"wipeout_spawn",
			"per_spot": 2,
			# A squad draws on the first player this close to its spot.
			"aggro_radius": 22.0,
		},
		"blurb": "A sunken lot off Market Street where a car park was meant to go before the money ran out. The Harbour Boys moved in with crates and folding chairs and call it home.",
	},
	{
		# Vehicle: three vans on Depot Lane (`vans_van`, in order: cash,
		# printers, guns), guards on `vans_guard`. Steal the loot; the money
		# bags bank at HQ like heist bags.
		"id": &"harbour_vans",
		"kind": KIND_VEHICLE,
		"name": "Depot Lane Vans",
		"picture": "res://assets/UI/Heists/harbour_vans.png",
		"neighbourhood": &"industrial",
		"map_hint": Vector3(110.0, -3.0, -31.0),
		"difficulty": 2,
		"profit": Vector2i(4000, 6000),
		"respect": 80,
		"rank": FamilyRanks.RANK_FIELD_SERGEANT,
		"hours": 10.0,
		"contraband": {
			&"money_printer_small": 3,
			&"pistol": 2,
			&"shotgun": 2,
		},
		"loot": [
			&"money_printer_small", &"money_printer_medium",
			&"pistol", &"shotgun", &"pistol_ammo", &"shotgun_shell",
		],
		"requirements": [
			{"id": &"pistol", "count": 2},
			{"id": &"pistol_ammo", "count": 48},
		],
		"min_bags": 2,
		"mission": {
			"mode": MODE_VANS,
			"van": &"vans_van",
			"guard": &"vans_guard",
			# One load per van socket, in socket order.
			"loads": [
				{"bags": 3},
				{"items": {&"money_printer_small": 2, &"money_printer_medium": 1}},
				{"items": {&"pistol": 2, &"shotgun": 1, &"pistol_ammo": 48, &"shotgun_shell": 24}},
			],
			"aggro_radius": 18.0,
		},
		"blurb": "Harbour's vans line up on Depot Lane, loaded with the cash to buy out a whole block. Every shopkeeper on it gets an envelope by Friday.",
	},
	{
		# Vehicle: a van full of Harbour Boys rolls from `convoy_start` along
		# the nearest traffic loop (real road loops, no U-turns) to
		# `convoy_goal`. Blow it up first (trap bombs on the marked road, or
		# grenades / guns); if it gets there, it is over.
		# Brookhatten: Industrial Park east, up the east side, west along the
		# avenue south of HQ, down the west side to Deck Street.
		"id": &"harbour_convoy",
		"kind": KIND_VEHICLE,
		"name": "Stop the Delivery",
		"picture": "res://assets/UI/Heists/harbour_convoy.png",
		"neighbourhood": &"south_docks",
		"map_hint": Vector3(100.0, 0.0, 174.6),
		"difficulty": 3,
		"profit": Vector2i(3000, 4000),
		"respect": 90,
		"rank": FamilyRanks.RANK_ENFORCER,
		"hours": 8.0,
		"contraband": {},
		"loot": [],
		"requirements": [
			{"id": &"pistol", "count": 2},
			{"id": &"pistol_ammo", "count": 48},
		],
		"mission": {
			"mode": MODE_CONVOY,
			# One van per route: it waits on `start` and drives to `goal`.
			"routes": [{"start": &"convoy_start", "goal": &"convoy_goal"}],
			# Harbour Boys riding in the back; they jump out when it stops.
			"crew": 3,
			# The van leaves this many in-game hours after the start, or as
			# soon as a player is within `depart_range` metres of it.
			"depart_hours": 3.0,
			"depart_range": 70.0,
			"arrive_radius": 10.0,
			# Three marked spots on the avenue south of HQ (260 m down the leg,
			# ~29 s after the van rolls, ~105 m from the HQ door, 150 m past
			# the start so planting never sends the van). A van driving over
			# an armed trap bomb there goes up ([MissionRunner] traps).
			"traps": {"count": 3, "along": 260.0, "gap": 4.5},
			# Everyone gets these at the start: no perk needed to do the job.
			# Grenades stay theirs (they also stick to the van); the trap
			# bombs nobody planted go back at the end.
			"grant": {&"grenade": 2},
			"lend": {&"trap_bomb": 3},
		},
		"blurb": "Every week a Harbour van hauls product from the Industrial Park across town to Deck Street. Same route, same driver, same bad music. They think nobody's watching.",
	},
	{
		# Defuse: sedans on the `bomb_car` sockets, `bombs` of them rigged.
		# Every player gets a disarm device; check the trunks, defuse the bombs.
		"id": &"harbour_bombs",
		"kind": KIND_DEFUSE,
		"name": "Rigged Cars",
		"picture": "res://assets/UI/Heists/harbour_bombs.png",
		"neighbourhood": &"industrial",
		"map_hint": Vector3(-73.6, 12.0, 120.3),
		"difficulty": 2,
		"profit": Vector2i(2500, 3500),
		"respect": 70,
		"rank": FamilyRanks.RANK_SOLDIER,
		"hours": 7.0,
		"contraband": {},
		"loot": [],
		"requirements": [],
		"mission": {
			"mode": MODE_BOMBS,
			"car": &"bomb_car",
			"bombs": 2,
			"grant": {&"disarm_device": 1},
		},
		"blurb": "The Family parks on the roof of the Deck Street garage, where it's quiet. One night somebody from Harbour went up there with a toolbox and a grudge.",
	},
	# --- Second round: the same four modes in other districts --------------
	# Balance (HQ drives: Canal St lot ~30 s, garage roof ~45 s, the Narrows
	# and Front Street ~70-90 s; 1h = 30 s):
	# (plus [constant EXTRA_HOURS], 5 real minutes, on every timer)
	#   Canal Street Lot   8 h, 8 Harbour Boys, 3.5-4.5k, 10 resp  ~1k / min
	#   Garage Roof        9 h, 6 cars / 3 bombs, 4.5-5.5k, 12 resp
	#   Back Court Vans   12 h, 4 bags (3 to finish) 7-9k + printers, 14 resp
	#   Narrows Purge     10 h, 12 Harbour Boys, 7-9k, 16 resp  ~1.8k / min
	#   Two-Van Run       10 h, 2 vans at once (~45 s each), 6.5-8.5k, 16 resp
	# Each pays under the cheapest heist of its difficulty or higher (smoke
	# `_test_missions`); the recommended gear never costs more than the low roll.
	{
		# Combat: the car lot off Canal Street west, by the lock-ups.
		"id": &"canal_wipeout",
		"kind": KIND_COMBAT,
		"name": "Canal Street Lot",
		"picture": "res://assets/UI/Heists/canal_wipeout.png",
		"neighbourhood": &"canal_street",
		"map_hint": Vector3(-73.0, 0.0, 72.0),
		"difficulty": 2,
		"profit": Vector2i(3500, 4500),
		"respect": 70,
		"rank": FamilyRanks.RANK_FIELD_SERGEANT,
		"hours": 8.0,
		"contraband": {},
		"loot": [],
		"requirements": [
			{"id": &"pistol", "count": 2},
			{"id": &"pistol_ammo", "count": 48},
		],
		"mission": {
			"mode": MODE_WIPEOUT,
			"spawn": &"canal_wipeout_spawn",
			"per_spot": 2,
			"aggro_radius": 20.0,
		},
		"blurb": "A gravel lot in the Industrial Park where the night shift used to park. Harbour lookouts took it over, and the factory boys walk home now.",
	},
	{
		# Defuse: six sedans on the top deck of the downtown parking garage,
		# three of them rigged. More trunks, more wires, a longer clock.
		"id": &"downtown_bombs",
		"kind": KIND_DEFUSE,
		"name": "Garage Roof",
		"picture": "res://assets/UI/Heists/downtown_bombs.png",
		"neighbourhood": &"downtown",
		"map_hint": Vector3(31.0, 12.0, 25.0),
		"difficulty": 3,
		"profit": Vector2i(4500, 5500),
		"respect": 90,
		"rank": FamilyRanks.RANK_ENFORCER,
		"hours": 9.0,
		"contraband": {},
		"loot": [],
		"requirements": [],
		"mission": {
			"mode": MODE_BOMBS,
			"car": &"downtown_bomb_car",
			"bombs": 3,
			"grant": {&"disarm_device": 1},
		},
		"blurb": "Harbour does its deals on the top deck of the Deck Street garage, above the traffic. Since the Family came sniffing around, some of the cars up there are wired to blow.",
	},
	{
		# Vehicle: three vans in the Narrows back court off Front Street (two
		# with cash, one with printers), more guards than Depot Lane.
		"id": &"narrows_vans",
		"kind": KIND_VEHICLE,
		"name": "Back Court Vans",
		"picture": "res://assets/UI/Heists/narrows_vans.png",
		"neighbourhood": &"narrows",
		"map_hint": Vector3(240.0, 0.0, 85.0),
		"difficulty": 3,
		"profit": Vector2i(7000, 9000),
		"respect": 110,
		"rank": FamilyRanks.RANK_LIEUTENANT,
		"hours": 12.0,
		"contraband": {
			&"money_printer_small": 3,
			&"money_printer_medium": 3,
		},
		"loot": [
			&"money_printer_small", &"money_printer_medium",
			&"pistol", &"pistol_ammo",
		],
		"requirements": [
			{"id": &"pistol", "count": 2},
			{"id": &"pistol_ammo", "count": 72},
		],
		"min_bags": 3,
		"mission": {
			"mode": MODE_VANS,
			"van": &"narrows_vans_van",
			"guard": &"narrows_vans_guard",
			"loads": [
				{"bags": 2},
				{"bags": 2},
				{"items": {&"money_printer_small": 2, &"money_printer_medium": 2, &"pistol": 1, &"pistol_ammo": 48}},
			],
			"aggro_radius": 20.0,
		},
		"blurb": "The back court behind Deck Street is Harbour's loading bay. Their vans sit there overnight, fat with cash, while the guards shoot dice by the bins.",
	},
	{
		# Combat, bigger: twelve Harbour Boys spread down the Narrows east
		# court, squads drawing one after another as the crew pushes in.
		"id": &"narrows_wipeout",
		"kind": KIND_COMBAT,
		"name": "Narrows Purge",
		"picture": "res://assets/UI/Heists/narrows_wipeout.png",
		"neighbourhood": &"narrows",
		"map_hint": Vector3(335.0, 0.0, 80.0),
		"difficulty": 4,
		"profit": Vector2i(7000, 9000),
		"respect": 120,
		"rank": FamilyRanks.RANK_CAPO,
		"hours": 10.0,
		"contraband": {},
		"loot": [],
		"requirements": [
			{"id": &"shotgun", "count": 2},
			{"id": &"shotgun_shell", "count": 48},
		],
		"mission": {
			"mode": MODE_WIPEOUT,
			"spawn": &"narrows_wipeout_spawn",
			"per_spot": 2,
			"aggro_radius": 20.0,
		},
		"blurb": "The back court in The Tenements is where Harbour recruits: a kid from the blocks, a blue jacket, a gun. A dozen of them hold it like a fort.",
	},
	{
		# Vehicle, harder: two vans leave Front Street at once and run the
		# Midtown block opposite ways (Rivergate loop east, Midtown loop north;
		# real road loops, no U-turns). Both must burn.
		"id": &"midtown_convoy",
		"kind": KIND_VEHICLE,
		"name": "Two-Van Run",
		"picture": "res://assets/UI/Heists/midtown_convoy.png",
		"neighbourhood": &"midtown",
		"map_hint": Vector3(210.0, 0.0, 50.0),
		"difficulty": 4,
		"profit": Vector2i(6500, 8500),
		"respect": 120,
		"rank": FamilyRanks.RANK_CAPO,
		"hours": 10.0,
		"contraband": {},
		"loot": [],
		"requirements": [
			{"id": &"pistol", "count": 2},
			{"id": &"pistol_ammo", "count": 48},
		],
		"mission": {
			"mode": MODE_CONVOY,
			"routes": [
				{"start": &"midtown_convoy_start_a", "goal": &"midtown_convoy_goal_a"},
				{"start": &"midtown_convoy_start_b", "goal": &"midtown_convoy_goal_b"},
			],
			"crew": 3,
			"depart_hours": 4.0,
			"depart_range": 60.0,
			"arrive_radius": 10.0,
			# Two grenades a van.
			"grant": {&"grenade": 4},
		},
		"blurb": "Two Harbour vans leave the Pizza Row corner together and split up round the block so nobody can tail both. Old trick. Somebody should teach them a new one.",
	},
]

## PLAN HEIST shop. Prices come from [method price_of] so the catalog only
## lists what is on the shelf, grouped the way the planner shows it.
const SHOP: Array[Dictionary] = [
	{
		"id": &"tools",
		"name": "TOOLS",
		"items": [&"lockpick", &"advanced_lockpick", &"drill"],
	},
	{
		"id": &"weapons",
		"name": "WEAPONS",
		"items": [&"knife", &"pistol", &"shotgun", &"rifle"],
	},
	{
		"id": &"armor",
		"name": "ARMOR",
		"items": [&"robber_mask", &"body_vest", &"body_vest_medium"],
	},
	{
		"id": &"ammo",
		"name": "AMMO",
		"items": [&"pistol_ammo", &"shotgun_shell", &"rifle_ammo"],
	},
	{
		"id": &"supplies",
		"name": "SUPPLIES",
		"items": [&"energy_drink", &"canned_beans", &"water_bottle"],
	},
	{
		"id": &"vehicles",
		"name": "VEHICLES",
		"items": [],
		"coming_soon": true,
	},
]

## Planner markup over the item's base sell value.
const SHOP_MARKUP := 2.4
## Share of a listing's price the family bank gets back on SELL
## ([method resale_price]).
const PROPERTY_RESALE := 0.5

## MISSIONS tab. Not heists — pointers to the money loops that already exist so
## a broke crew can fund the first job.
const MISSIONS: Array[Dictionary] = [
	{
		"id": &"weed_deals",
		"name": "Street Deals",
		"reward": "Cash per jar  ·  +respect",
		"blurb": "Grow cannabis, jar it, text a buyer from Messages, and hand it over.",
		"where": "Phone  →  Messages",
	},
	{
		"id": &"van_delivery",
		"name": "Van Deliveries",
		"reward": "Cash  ·  +respect",
		"blurb": "Family contacts hand out van deliveries and pickups.",
		"where": "Contacts on the map",
	},
	{
		"id": &"printer_farm",
		"name": "Printer Farm",
		"reward": "Passive cash",
		"blurb": "Zakaria builds printers from your materials. Rack them, wire them to a fuse box.",
		"where": "Zakaria  ·  Kastel HQ",
	},
	{
		"id": &"grow_room",
		"name": "Grow Room",
		"reward": "Jars for deals",
		"blurb": "Buy pots, soil, seeds and lights. Build them at HQ.",
		"where": "Gardener  ·  HQ build mode",
	},
	{
		"id": &"crafting",
		"name": "Scrap & Craft",
		"reward": "Parts  ·  cash",
		"blurb": "Grind junk, craft parts, sell the rest.",
		"where": "Grinder  ·  HQ crafting table",
	},
]

## REAL ESTATE tab. Ownership is live on [GameState.owned_properties].
##
## `kind`: `hq`, `flat` (one apartment of a city building), `building`
## (every flat plus the halls) or `garage`. `building` is the node name under
## the city's Buildings, or a path from the world root when it holds a `/`
## (a building that lives in another scene's Buildings, like Quay Works).
## `apt` is the flat index ([BuildingInterior.apartment_count]).
## Buying clears the furniture out ([RealEstate]) so the crew can decorate,
## and drops in a live fuse box by the door. `picture` is optional.
## `owned: true` rows belong to the household from the start and can't be
## bought or lost ([method starter_properties]): Kastel HQ and the crib.
## `price` is what every map charges ([constant PlannerWorld.PRICE_KEY]: a
## world listing never replaces it). Hot Fixes 0.14.24 raised every price
## x1.5 (smoke `_test_estate_prices` keeps the old table); Dockside Walk-up
## takes Brookhatten's old $26000 listing price as its base. Batch 9 raised
## every price x1.5 again, to the nearest $500.
const REAL_ESTATE: Array[Dictionary] = [
	{
		"id": &"kastel_hq",
		"name": "Kastel Family Apartment",
		"kind": &"hq",
		"price": 0,
		"owned": true,
		"socket": &"kastel_dropoff",
		"blurb": "Planner, ready shelf, drop-off yard, and build space.",
	},
	# The crib: the lock-up the story opens in. The Family pays its rent, so
	# it is the household's own place from day one (grow room, printers,
	# raids) without buying anything.
	{
		"id": PLAYERS_GARAGE,
		"name": "The Crib",
		"kind": &"garage",
		"building": "Neighborhood/QuayWorks/Buildings/PlayersGarage",
		"price": 0,
		"owned": true,
		"picture": "res://assets/UI/RealEstate/players_garage.png",
		"blurb": "The lock-up on Works Road the Family rents for you. A bed, a fridge, a drawer of picks.",
	},
	{
		"id": &"flat_downtown_studio",
		"name": "Downtown Studio",
		"kind": &"flat",
		"building": "Building30",
		"apt": 2,
		"price": 5000,
		"picture": "res://assets/UI/RealEstate/flat_downtown_studio.png",
		"blurb": "Two rooms over the Downtown lanes. Cheap, loud, nobody asks questions.",
	},
	{
		"id": &"flat_plaza_walkup",
		"name": "Plaza Walk-up",
		"kind": &"flat",
		"building": "Building26",
		"apt": 1,
		"price": 8000,
		"picture": "res://assets/UI/RealEstate/flat_plaza_walkup.png",
		"blurb": "Second floor over the plaza. Five rooms, two minutes from the ATM.",
	},
	{
		"id": &"flat_market_row",
		"name": "Market Row Flat",
		"kind": &"flat",
		"building": "Building40",
		"apt": 0,
		"price": 7000,
		"picture": "res://assets/UI/RealEstate/flat_market_row.png",
		"blurb": "Ground floor, four rooms, back on Harbour side. Bring a gun.",
	},
	{
		"id": &"flat_terrace_corner",
		"name": "Terrace Corner Flat",
		"kind": &"flat",
		"building": "Building14",
		"apt": 0,
		"price": 9500,
		"picture": "res://assets/UI/RealEstate/flat_terrace_corner.png",
		"blurb": "First floor on the Terrace. Quiet street, thick walls.",
	},
	{
		"id": &"flat_canal_duplex",
		"name": "Canal Street Flat",
		"kind": &"flat",
		"building": "Building39",
		"apt": 0,
		"price": 12500,
		"picture": "res://assets/UI/RealEstate/flat_canal_duplex.png",
		"blurb": "Six rooms by the canal. Room for a real grow.",
	},
	{
		"id": &"flat_heights_loft",
		"name": "Heights Loft",
		"kind": &"flat",
		"building": "Building04",
		"apt": 0,
		"price": 15500,
		"picture": "res://assets/UI/RealEstate/flat_heights_loft.png",
		"blurb": "Six rooms up on the Heights, a short walk from HQ.",
	},
	{
		"id": &"bldg_terrace_house",
		"name": "Terrace House",
		"kind": &"building",
		"building": "Building15",
		"price": 34000,
		"picture": "res://assets/UI/RealEstate/bldg_terrace_house.png",
		"blurb": "The whole walk-up: lobby and three flats. Strong hold on the Terrace.",
	},
	{
		"id": &"bldg_heights_row",
		"name": "Heights Row House",
		"kind": &"building",
		"building": "Building01",
		"price": 37000,
		"picture": "res://assets/UI/RealEstate/bldg_heights_row.png",
		"blurb": "Three flats on the Heights. Family ground.",
	},
	{
		"id": &"bldg_dockside",
		"name": "Dockside Walk-up",
		"kind": &"building",
		"building": "Building42",
		"price": 58500,
		"picture": "res://assets/UI/RealEstate/bldg_dockside.png",
		"blurb": "Three flats in the Harbour Boys' back yard. Plant the flag.",
	},
	{
		"id": &"bldg_west_terrace",
		"name": "West Terrace Block",
		"kind": &"building",
		"building": "Building21",
		"price": 49500,
		"picture": "res://assets/UI/RealEstate/bldg_west_terrace.png",
		"blurb": "Four big flats over the west Terrace.",
	},
	{
		"id": &"bldg_avenue_block",
		"name": "Avenue Block",
		"kind": &"building",
		"building": "Building27",
		"price": 54000,
		"picture": "res://assets/UI/RealEstate/bldg_avenue_block.png",
		"blurb": "Four flats on the Avenue. Whoever owns this owns the street.",
	},
	# Garages keep their fit-out.
	{
		"id": &"garage_quay",
		"name": "Quayside Garage",
		"kind": &"garage",
		"building": "GarageQuay",
		"price": 21500,
		"picture": "res://assets/UI/RealEstate/garage_quay.png",
		"blurb": "Roll-up door on the river quay. Room for two cars, a couch and a kettle.",
	},
	{
		"id": &"garage_quay_large",
		"name": "Quayside Workshop",
		"kind": &"garage",
		"building": "GarageQuayLarge",
		"price": 32500,
		"picture": "res://assets/UI/RealEstate/garage_quay_large.png",
		"blurb": "Three bays, a lounge on the mezzanine, a back room and a kitchen under it.",
	},
	{
		"id": &"garage_compact",
		"name": "Backstreet Lock-up",
		"kind": &"garage",
		"building": "GarageCompact",
		"price": 13500,
		"picture": "res://assets/UI/RealEstate/garage_compact.png",
		"blurb": "Two bays off a back street, a couch and a stove beside them.",
	},
	{
		"id": &"garage_compact_mini",
		"name": "Alley Lock-up",
		"kind": &"garage",
		"building": "GarageCompactMini",
		"price": 10000,
		"picture": "res://assets/UI/RealEstate/garage_compact_mini.png",
		"blurb": "Shallow lock-up behind the buildings. A car, a couch, a fridge.",
	},
]


# --------------------------------------------------------------------------
# Lookups
# --------------------------------------------------------------------------

static func neighbourhoods() -> Array[Dictionary]:
	return NEIGHBOURHOODS


static func neighbourhood(id: StringName) -> Dictionary:
	for row: Dictionary in NEIGHBOURHOODS:
		if StringName(row.get("id", &"")) == id:
			return row
	return {}


static func neighbourhood_index(id: StringName) -> int:
	var i := 0
	for row: Dictionary in NEIGHBOURHOODS:
		if StringName(row.get("id", &"")) == id:
			return i
		i += 1
	return -1


## What the family bank pays to open this neighbourhood: nothing. Every
## neighbourhood is open from the start (owner decision); kept for callers.
static func neighbourhood_unlock_price(_id: StringName) -> int:
	return 0


## Every heist and mission row, with the live world's names, blurbs and
## pictures ([PlannerWorld]); [constant HEISTS] itself on the default map.
static func heists() -> Array[Dictionary]:
	return PlannerWorld.heist_rows(HEISTS)


static func heist(id: StringName) -> Dictionary:
	for row: Dictionary in heists():
		if StringName(row.get("id", &"")) == id:
			return row
	return {}


## Where [param id] is: the live world's `area` for the row ([PlannerWorld]),
## else its neighbourhood's name. (The MISSIONS marquee kicker now shows
## [method kind_label].)
static func area_name(id: StringName) -> String:
	var row := heist(id)
	if row.has("area"):
		return String(row["area"])
	return String(neighbourhood(StringName(row.get("neighbourhood", &""))).get("name", ""))


static func has_heist(id: StringName) -> bool:
	return not heist(id).is_empty()


## The row's kind: [constant KIND_HEIST] unless it says otherwise.
static func kind_of(id: StringName) -> StringName:
	var kind := StringName(heist(id).get("kind", KIND_HEIST))
	return kind if MISSION_KINDS.has(kind) else KIND_HEIST


## The marquee kicker for a row ([constant KIND_LABELS]); a row from outside
## the catalog (planner stand-ins) passes itself as [param row].
static func kind_label(id: StringName, row: Dictionary = {}) -> String:
	var kind := kind_of(id) if has_heist(id) else StringName(row.get("kind", KIND_HEIST))
	return String(KIND_LABELS.get(kind, KIND_LABELS[KIND_HEIST]))


## A territory mission ([MissionRunner]) rather than a heist on a [HeistSite].
static func is_mission(id: StringName) -> bool:
	return has_heist(id) and kind_of(id) != KIND_HEIST


## The row's [MissionRunner] spec (empty for heists).
static func mission_spec(id: StringName) -> Dictionary:
	var raw: Variant = heist(id).get("mission", {})
	return raw if typeof(raw) == TYPE_DICTIONARY else {}


## The convoy spec's routes, one van each: [{start, goal}] socket ids (an
## older spec's single `start` / `goal` pair reads as one route).
static func convoy_routes(spec: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var raw: Variant = spec.get("routes", [])
	if raw is Array:
		for route: Variant in raw:
			if route is Dictionary:
				out.append(route)
	if out.is_empty() and spec.has("start"):
		out.append({"start": spec.get("start", &""), "goal": spec.get("goal", &"")})
	return out


## Ids of the territory mission rows, in list order.
static func mission_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for row: Dictionary in HEISTS:
		var id := StringName(row.get("id", &""))
		if is_mission(id):
			out.append(id)
	return out


static func heist_for_site(site_id: StringName) -> Dictionary:
	for row: Dictionary in HEISTS:
		if StringName(row.get("site", &"")) == site_id:
			return row
	return {}


static func requirements(id: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Variant in heist(id).get("requirements", []):
		if typeof(row) == TYPE_DICTIONARY:
			out.append(row)
	return out


## [constant GEAR_GUN] for a gun, [constant GEAR_ROUNDS] for a gun's rounds
## (some gun's `ammo_item_id`), else &"" (the row wants that very item).
static func gear_class(id: StringName) -> StringName:
	if _gear_classes.has(id):
		return _gear_classes[id]
	var item := ItemDB.get_item(id) if ItemDB != null else null
	if item == null:
		return &""
	var kind := &""
	if item.is_gun():
		kind = GEAR_GUN
	else:
		for entry: Variant in ItemDB.items.values():
			var gun := entry as ItemData
			if gun != null and gun.is_gun() and gun.ammo_item_id == id:
				kind = GEAR_ROUNDS
				break
	_gear_classes[id] = kind
	return kind


## [method gear_class] memo (the crew recount runs every [constant Heists.TICK]).
static var _gear_classes: Dictionary = {}


## Planner coach-marks: required gear plus extras the first job walks through
## (pistol rounds after the pistol) that are not required to ORDER.
static func guide_items(id: StringName) -> Array[Dictionary]:
	var out := requirements(id)
	for row: Variant in heist(id).get("guide_extras", []):
		if typeof(row) == TYPE_DICTIONARY:
			out.append(row)
	return out


## The breach pin and tracker row for [param id]: the row's `breach_label`,
## else [constant BREACH_LABEL].
static func breach_label(id: StringName) -> String:
	var text := String(heist(id).get("breach_label", ""))
	return text if not text.is_empty() else BREACH_LABEL


static func loot_ids(id: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for row: Variant in heist(id).get("loot", []):
		out.append(StringName(row))
	return out


static func profit_range(id: StringName) -> Vector2i:
	var raw: Variant = heist(id).get("profit", Vector2i(0, 0))
	if raw is Vector2i:
		return raw
	return Vector2i(0, 0)


## The row's base `hours` (what TIMER perks scale), without [constant EXTRA_HOURS].
static func hours(id: StringName) -> float:
	return maxf(1.0, float(heist(id).get("hours", 10.0)))


## The whole red timer with no perks: `hours` + [constant EXTRA_HOURS].
static func clock_hours(id: StringName) -> float:
	return hours(id) + EXTRA_HOURS


static func respect(id: StringName) -> int:
	return int(heist(id).get("respect", 0))


## The [FamilyRanks] id a row needs before it can be planned; On Trial (open
## from a fresh save) when the row names none.
static func required_rank(id: StringName) -> StringName:
	for row: Dictionary in HEISTS:
		if StringName(row.get("id", &"")) == id:
			var rank := StringName(row.get("rank", FamilyRanks.RANK_ON_TRIAL))
			return rank if FamilyRanks.has_rank(rank) else FamilyRanks.RANK_ON_TRIAL
	return FamilyRanks.RANK_ON_TRIAL


## The [UnlockCatalog] id that opens [param id] ("mission_<id>"), or &"" for a
## row that is open from the start.
static func unlock_id(id: StringName) -> StringName:
	if FamilyRanks.rank_index(required_rank(id)) <= 0:
		return &""
	return StringName(UNLOCK_PREFIX + String(id))


## Every catalog id that waits on a rank, lowest rank first (catalog order
## inside a rank).
static func ranked_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for step in range(1, FamilyRanks.RANKS.size()):
		var rank := StringName(FamilyRanks.RANKS[step].get("id", &""))
		for row: Dictionary in HEISTS:
			var id := StringName(row.get("id", &""))
			if required_rank(id) == rank:
				out.append(id)
	return out


## Bags that must be banked at HQ before the crew can finish, out of [param stacks].
static func min_bags(id: StringName, stacks: int) -> int:
	var most := maxi(1, stacks)
	var fixed := int(heist(id).get("min_bags", 0))
	if fixed > 0:
		return clampi(fixed, 1, most)
	return clampi(ceili(float(stacks) * MIN_BAG_SHARE - 0.001), 1, most)


static func shows_loot_markers(id: StringName) -> bool:
	return bool(heist(id).get("guided", id == FIRST_HEIST))


## Does [param id] carry the optional "Grab any contraband you find" row (and,
## on a guided job, the printer pins)? A row's `bonus_loot`, default true.
static func shows_bonus_loot(id: StringName) -> bool:
	return bool(heist(id).get("bonus_loot", true))


## Does a drill going on a safe of [param id]'s site trip the alarm
## ([method Heists.server_safe_breached])? A row's `police_on_breach`, default
## false: only those rows bring the police before the clock runs out.
static func police_on_breach(id: StringName) -> bool:
	return bool(heist(id).get("police_on_breach", false))


static func rivals(id: StringName) -> Dictionary:
	var raw: Variant = heist(id).get("rivals", {})
	return raw if typeof(raw) == TYPE_DICTIONARY else {}


## A `rivals` spec whose waves are the site's own kind of posted guard
## ([PoliceNpc] in the vest of the site's cop hangouts), not a gang's crew.
static func rivals_are_guards(id: StringName) -> bool:
	return StringName(rivals(id).get("crowd", &"")) == RIVALS_GUARDS


## The gang a row's rival waves come from; empty for guards or no waves.
static func rival_faction(id: StringName) -> StringName:
	if rivals_are_guards(id):
		return &""
	return StringName(rivals(id).get("faction", &""))


static func difficulty_label(level: int) -> String:
	var n := clampi(level, 1, 5)
	var out := ""
	for i in 5:
		out += "◆" if i < n else "◇"
	return out


static func stars(level: int) -> String:
	var n := clampi(level, 0, 5)
	var out := ""
	for i in 5:
		out += "★" if i < n else "☆"
	return out


static func price_of(item_id: StringName) -> int:
	var item := ItemDB.get_item(item_id)
	if item == null:
		return 0
	return maxi(1, int(ceil(float(item.sell_value) * SHOP_MARKUP)))


static func missions() -> Array[Dictionary]:
	return MISSIONS


## Ids of the `owned: true` rows: the household's from the start, always
## (re)granted on a reset or a load ([GameState]).
static func starter_properties() -> Array[StringName]:
	var out: Array[StringName] = []
	for row: Dictionary in REAL_ESTATE:
		if bool(row.get("owned", false)):
			out.append(StringName(row.get("id", &"")))
	return out


## What the family bank gets back for a listing it sells (planner SELL,
## [method GameState.try_sell_property]): [constant PROPERTY_RESALE] of the
## live world's price, the same half [constant StoreCatalog.REFUND] pays back
## for a shop fit-out. 0 for a starter row (never for sale).
static func resale_price(id: StringName) -> int:
	if starter_properties().has(id):
		return 0
	return roundi(float(property(id).get("price", 0)) * PROPERTY_RESALE)


## The live world's REAL ESTATE rows: its [PlannerWorld] listings merged over
## [constant REAL_ESTATE] (plus the always-owned rows), or the catalog itself.
static func real_estate_rows() -> Array[Dictionary]:
	return PlannerWorld.listing_rows(REAL_ESTATE)


static func real_estate() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Dictionary in real_estate_rows():
		var copy := row.duplicate()
		var id := StringName(row.get("id", &""))
		if GameState != null:
			copy["owned"] = GameState.owns_property(id)
		out.append(copy)
	return out


## The live world's row for [param id] ([method real_estate_rows]), or {}.
static func property(id: StringName) -> Dictionary:
	for row: Dictionary in real_estate_rows():
		if StringName(row.get("id", &"")) == id:
			return row
	return {}


## The [constant REAL_ESTATE] row for [param id] whatever world is loaded, or {}.
static func catalog_property(id: StringName) -> Dictionary:
	for row: Dictionary in REAL_ESTATE:
		if StringName(row.get("id", &"")) == id:
			return row
	return {}


## World point the planner map flies to for a pad. Socket first, then map_hint.
static func property_focus(id: StringName, tree: SceneTree = null) -> Vector3:
	var row := property(id)
	if row.is_empty():
		return Vector3.ZERO
	var socket := StringName(row.get("socket", &""))
	if socket != &"":
		var at := QuestSocket.position_of(socket, tree)
		if at != Vector3.ZERO:
			return at
	if not String(row.get("building", "")).is_empty() and RealEstate != null:
		var center := RealEstate.property_center(id)
		if center != Vector3.ZERO:
			return center
	var hint: Variant = row.get("map_hint", Vector3.ZERO)
	return hint if hint is Vector3 else Vector3.ZERO
