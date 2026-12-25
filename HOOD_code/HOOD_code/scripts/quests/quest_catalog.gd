class_name QuestCatalog
extends RefCounted

## Household quest definitions: the story line. QuestLog replicates progress
## to every peer and the HUD / sheet read the same list. Income work lives in
## [JobsCatalog], and the heist loop in [HeistCatalog] / [Heists]; both still
## drive yellow markers, tracker rows and OBJECTIVE COMPLETE banners through
## QuestLog.
##
## The story runs top to bottom: every row's `show_if` names the row before
## it, so only one step is open at a time. To add a beat, insert a row and
## point the next row's `show_if` at it. Who says what lives in
## [QuestDialogue] (a talk's `complete` checks a "Talk to" row off).
##
## Keep `text` short (a few words): it is the HUD line and the map pin. The
## longer explanation goes in `description`, shown on the Quests tab.
##
## Quest row:
##   `id`, `title`, `description`, `respect`, `cash` (each player, on finish),
##   `hide_when_complete`, `pin_all` (mark every open objective, not the first),
##   `story` (HUD shows only the open step),
##   `retry` — `{from, line}`: a player death after `from` and before the quest
##     is done winds it back to `from` (the talk hands the gear out again).
##   `rewind` — `{event: {name, key: value...}, from, line, unless}`: the same
##     wind-back on a matching `QuestLog.note_event` (`heist_failed` on a wipe /
##     call-off), skipped once any `unless` flag is done. `fallback`
##     (`{when, from, line, keep}`): while the [Story] condition `when` fails at
##     that moment, wind back to the earlier `fallback.from` instead, with its
##     line. `keep` (either spec) lists rows past `from` that stay done (the
##     next row's `show_if` must name `from`'s row too); a save never backfills
##     from a kept row ([method QuestLog._backfill_story]). A list of specs
##     works too, each with its own event (Dirty Tricks: one per mission).
## Objective row:
##   `id` — flag QuestLog stores when done; call `QuestLog.complete(&"id")`.
##   `text` — tracker line. `description` — Quests tab body. Both take `{rent}`
##     / `{rent_day}` and `{key}` values from `QuestLog._vars`.
##   `show_if` — every listed flag must already be done.
##   `show_if_rank` / `show_if_contact` / `show_if_jobs` — optional gates.
##   `when` — a [Story] condition; the host checks the row off once it passes.
##   `event` — `{name, key: value...}`: checked off by a matching
##     `QuestLog.note_event` (`ui_opened` with `window`, `vendor_bought`, ...).
##   `count` — on an `event` row: that many matching events (a saved tally).
##     The tracker shows `have/need` after the text for these and for a plain
##     `when: has_item` row with a count over 1 (read from the local bag).
##   `keep` — `{item, socket, key, wake_resident}`: a pickup held on a
##     [QuestSocket] while the row is open; the row is done once someone
##     carries it off. Rows sharing a `key` share the piece.
##   `on_done` — `{tag_van, tip, complete, skip_quest_if}` run when `when` /
##     `event` / `keep` finish it (`complete`: other flags checked off
##     silently, no banner; `skip_quest_if`: a [Story] condition that, passing
##     then, checks the whole quest off silently instead).
##   `hidden` — never listed or pinned: a trigger flag that opens the rows
##     after it (Pack It Up's `pack_dried`). Give it no `text`.
##   `miss` — `{key: value..., text}` on an `event` row: an event of the same
##     name matching these keys instead keeps the row open and swaps its
##     tracker line for `text` (saved, so it sticks until the row is done).
##   `call` — [QuestDialogue] `CALLS` id: the phone rings (PICK UP only) while
##     the row is open; picking up checks off the call's `complete` rows.
##   `stock` — `{item, count}`: opening the PlayersGarage Drawer while the row
##     is open puts that many single pickups in its open tray (once).
##   `key` — input action (`&"toggle_build"`) the tracker draws as a keycap
##     chip next to the row; [method QuestLog.list_active] passes it on.
##   `waypoint` — QuestSocket id or token (`tino`, `gardener`, `story_van`).
##   `waypoints` — extra tokens; the HUD / map draw every one that resolves.
##   `mark` — short world / map pin text (one word). The HUD still uses `text`.
##   `marks` — optional token → pin text, for steps with two different pins.
##   `optional` — listed, but does not block later steps or quest respect.
##   `hide_when_done` — drop the row once it is checked off.

const FIRST_HEIST := &"sewer_stash"

## Printing Money builds two medium printers in Zakaria's window
## ([ZakariaCatalog], `station == zakaria`): 2 boards + 3 sheet metal each.
## A board is 1 sheet + 2 electrical components at a crafting bench. So the
## pathway asks for 10 sheet metal (6 for Zakaria, 4 for the boards), 8
## components and 4 boards; smoke checks these against the recipes.
## Where it comes from: a dumpster rolls 3-6 piles of 1-3, sheet metal 5/11
## of piles, components 2/11, so a bin averages ~4 sheets and ~1.6
## components: 3 bins cover the sheets and half the components in a few
## minutes. The bench kit ($110) and the missing components ($16 each) are
## on the hardware store shelves, ~$160-240 all in. Two mediums print
## $150 a game day each (12 real minutes), ~$25 a real minute together.
const PRINTER_RECIPE := &"zakaria_money_printer_medium"
const PRINTER_COUNT := 2
const SHEET_NEED := 10
const PARTS_NEED := 8
const BOARD_NEED := 4
## What the crew has to bank before the Harbour Boys come for the garage.
## The Gameplay side's flat raid starts off the `bank_10k` row.
const BANK_GOAL := 5000

## The shop line after Home Turf: buy a business, then run its loop once
## ([Stores]: shelves, Stock.gom order, van, boxes, sales, till), then grow it.
## Its rows read the saved store rows, so a crew that already runs a shop has
## the matching steps tick off by themselves; one that has emptied a till
## before ([constant SHOP_VETERAN]) is past the whole first loop.
##
## Money, per [TurfCatalog] / [StoreCatalog]: a neutral shop is $13500-22500
## from the family bank (Harbour ones need extorting first). Two sale shelves
## are $900, two Stock.gom boxes ~$45-175 (a unit orders at about half its
## shelf price, never over [constant StoreCatalog.MAX_UNIT_COST] $60). Food
## sells ~$15 a unit, 1-3 units a customer: with two shelves and a player
## nearby that is a customer every ~18 s, ~$80-100 a real minute gross,
## ~53% of it kept once restocking is paid (clothing ~65%, hardware ~77%:
## dear goods hit the $60 ceiling). [constant SALES_GOAL] is a few minutes of
## that; [constant TILL_GOAL] ~10 minutes with an upgrade and four shelves.
## Smoke checks the minutes and the margins against the real catalog prices.
const SALES_GOAL := 300
const TILL_GOAL := 1000
## Sale shelves the setup asks for, then the floor the Reinvest step wants.
const SHOP_SHELVES := StoreCatalog.SETUP_SHELVES
const SHOP_BOXES := StoreCatalog.SETUP_BOXES
const GROW_SHELVES := 4
## Any owned shop whose till was emptied before: the first loop is done.
const SHOP_VETERAN := {"kind": &"shop_stat", "stat": "collected", "amount": 1}

## Pack It Up, the packaging side quest (not story: it runs beside the line).
## The household's first dried buds off a rack (`dry_collected`) make the
## Gardener phone ([QuestDialogue] `gardener_pack_call`, rings after its
## `delay`). Then: buy a packaging station ($96) and [constant PACK_JARS]
## empty jars ($12 each) at his counter, $132 all in; place the station; pack
## a jar (5 buds, 5 s); pocket it; text a buyer on the phone's MESSAGES
## ([WeedDeals]) and hand it over. One plant dries to 5-8 buds, so one jar;
## a jar sells for $650-1400, so the first deal pays the kit back 5-10 times.
## Three jars cover the next plants too. A household that already sold a jar
## ([constant PACK_SKIP]) has it checked off silently on its next collect.
const PACK_JARS := 3
const PACK_SKIP := {"kind": &"weed_sold"}

## Dirty Tricks, after Reinvest: two Harbour territory missions in order,
## each started at the Mission Planner. Only a run pulled off now counts
## (`mission_done`, from [method Heists.finish_mission]); a failed or called-off
## run (`heist_failed`) winds the quest back to that mission's START step.
## Balance (1 h = 30 s, [HeistCatalog] rows):
##   Rigged Cars      7 h (3.5 min), garage roof on Deck Street ~45 s from HQ,
##                    2 bombs, no guards, gear: none (disarm device handed out),
##                    2.5-3.5k + 70 respect: ~3k in ~3 min, ~1k a real minute.
##   Depot Lane Vans  10 h (5 min), Depot Lane ~40 s from HQ, 3 vans (3 bags,
##                    2 to finish, printers and guns as bonus), 5 guards, gear:
##                    a pistol each + 48 rounds ($310 + $48 solo, ~$670 duo),
##                    4-6k: ~5k in ~4 min, ~1.2k a real minute.
## Phone jobs pay ~$100-150 a real minute, so both beat the phone by ~8x and
## the gear is under a tenth of the low payout.
const TRICKS_BOMBS := &"harbour_bombs"
const TRICKS_VANS := &"harbour_vans"

## Clean Money, after Dirty Tricks: the ATM takes [constant GameState.ATM_WEEK_CAP]
## ($10000) a week, so the crew saves the laundromat's price ($22500 since
## the two x1.5 raises on property prices, 0.14.24 and batch 9) in the bank, buys Spin Cycle under
## REAL ESTATE ([TurfCatalog] `laundromat`, neutral, so no extorting) and
## walks in. Dirty Tricks alone banks ~7-9k, so the save is the two missions
## plus one more mission (~1k a real minute) or ~10 minutes of the shop and
## the printers.
const LAUNDROMAT := &"laundromat"
const LAUNDROMAT_SAVE := 22500
## Spin Cycle is on sale from this Kastel rank on ([TurfCatalog] row `rank`;
## smoke keeps the two the same): Enforcer (500), the 4th rank counting On
## Trial as the 1st (owner's call, 0.14.16). The story reaches Clean Money at
## about 630 respect (story quests ~380 + Sewer Stash 100 + Rigged Cars 70 +
## Depot Lane Vans 80), so Reach Enforcer rank usually ticks off unseen; it
## only shows for a crew that skipped those jobs.
const LAUNDROMAT_RANK := FamilyRanks.RANK_ENFORCER

## Every quest, in order. A static var so mods add quests
## (`hood.quests.add`); the game never changes it.
static var QUESTS: Array[Dictionary] = [
	{
		"id": &"story_opening",
		"title": "The Crib",
		"description": "The Family put you up in a garage on Kastel Row. Nothing's free. Tino's calling to collect.",
		"story": true,
		"respect": 10,
		"objectives": [
			{
				"id": &"open_call",
				"text": "Answer Tino's call",
				"description": "Your phone's ringing. It's Tino. Don't make him wait.",
				"call": &"tino_call",
			},
			{
				"id": &"open_picks",
				"text": "Grab the lockpicks",
				"description": "Tino left lockpicks in the drawer by the bed. Open it and take them: "
					+ "half the jobs on the phone start at a door that isn't yours.",
				"show_if": [&"open_call"],
				"key": &"interact",
				"stock": {"item": &"lockpick", "count": 4},
				"when": {"kind": &"has_item", "item": &"lockpick"},
				"waypoint": &"garage_drawer",
				"mark": "Drawer",
			},
			{
				"id": &"intro_tino",
				"text": "Meet Tino at Kastel HQ",
				"description": "Tino hangs out in the Kastel HQ yard. Walk over and say hi. Respectfully.",
				"show_if": [&"open_picks"],
				"waypoint": &"tino",
				"mark": "Tino",
			},
		],
	},
	{
		"id": &"story_rent",
		"title": "Prove Yourself",
		"description": "The garage has a landlord and the landlord has a number. Earn it.",
		"story": true,
		"respect": 20,
		"objectives": [
			{
				"id": &"intro_job",
				"text": "Get A Job",
				"description": "Open the phone, tap JOBS, pick a listing and hit DIAL. "
					+ "Every job starts with whoever's paying, and they pay when you come back.",
				"show_if": [&"intro_tino"],
				"key": &"toggle_phone",
				"when": {"kind": &"job_taken"},
				"optional": true,
				"hide_when_done": true,
			},
			{
				"id": &"intro_rent",
				"text": "Pay rent  {rent}",
				"description": "The landlord wants {rent} by day {rent_day}, and it goes up every day "
					+ "it's late. Work the job listings, then tap PAY RENT on the phone. "
					+ "The family bank and your pocket both count.",
				"show_if": [&"intro_tino"],
				"when": {"kind": &"rent_paid"},
			},
		],
	},
	{
		"id": &"story_heist",
		"title": "The First Job",
		"description": "A real heist: the Harbour stash room under the underpass. "
			+ "First run's on Tino: go down and you keep your gear.",
		"story": true,
		"respect": 20,
		# A wipe or a call-off ends the run: the crew starts it again from the planner
		# (Stock up on lockpicks first when the run used up the picks).
		# The first run spares the gear, so the guns usually come back with the crew:
		# only a crew with no gun left on anybody (stashed, sold) goes back to the dealer.
		"rewind": {"event": {"name": &"heist_failed", "heist": FIRST_HEIST}, "from": &"heist_picks",
			"unless": [&"heist_done"], "line": "Job's blown. Plan it again on the Mission Planner.",
			"fallback": {"when": {"kind": &"crew_gun"}, "from": &"heist_guns",
				"keep": [&"heist_gas_drive", &"heist_gas"],
				"line": "Job's blown, and nobody's holding a gun. Back to the arms dealer."}},
		"objectives": [
			{
				# Straight after rent: Stolen Goods (the flat break-in) is gone,
				# and a save sitting on it drops those flags and lands here.
				"id": &"heist_talk",
				"text": "Talk to Tino",
				"description": "Rent's paid. Tino's got a proper job lined up, and he's fronting the gear money.",
				"show_if": [&"intro_rent"],
				"waypoint": &"tino",
				"mark": "Tino",
			},
			{
				# First the van: the bags ride in its cargo bay.
				"id": &"heist_van",
				"text": "Steal a van",
				"description": "The money rides in the back of a van, not on your lap. One's parked on the "
					+ "marker: hold a lockpick, pop the door, drive off.",
				"show_if": [&"heist_talk"],
				"when": {"any": [{"kind": &"driving_van"},
					{"kind": &"heist_done", "heist": FIRST_HEIST}]},
				"on_done": {"tag_van": true},
				"waypoint": &"story_van",
				"mark": "Van",
			},
			# Straight from the van to the black market: gear is bought in person
			# from the arms dealer ([constant Story.MARKET_DEALER]). The
			# `market_dealer` pin finds him by archetype wherever the market
			# stands (it leads to the nearest stairs while he is underground and
			# the player is up top). A crew that already holds a gun skips both
			# rows on the next story tick.
			{
				"id": &"heist_market",
				"text": "Go to the black market",
				"description": "Nobody delivers guns to the HQ. Drive to the black market and find the "
					+ "arms dealer behind his counter.",
				"show_if": [&"heist_van"],
				# A gun already on somebody: they know the way.
				"when": {"any": [{"kind": &"at_npc", "archetype": Story.MARKET_DEALER},
					{"kind": &"crew_gun"}, {"kind": &"heist_done", "heist": FIRST_HEIST}]},
				"waypoint": &"market_dealer",
				"mark": "Dealer",  # TRANSLATE
			},
			{
				"id": &"heist_guns",
				"text": "Buy a gun from the arms dealer",
				"description": "Talk to the dealer and buy a pistol and a box of rounds. A fresh crew gets "
					+ "pistols only: bigger guns open up on UPGRADES. Pocket cash only, "
					+ "Tino's $500 covers it. Tell them Tino sent you. A gun you already own counts once it's on you.",
				"show_if": [&"heist_market"],
				"key": &"interact",
				"event": {"name": &"vendor_bought", "vendor": Story.MARKET_DEALER, "gun": true},
				# Bought before this step opened, or kept through a wiped first run:
				# a gun in anybody's pockets or hotbar is enough.
				"when": {"any": [{"kind": &"crew_gun"}, {"kind": &"heist_done", "heist": FIRST_HEIST}]},
				"waypoint": &"market_dealer",
				"mark": "Dealer",  # TRANSLATE
			},
			{
				# The getaway needs gas: two steps, the forecourt, then the till.
				# A no-gun wipe keeps both done (`rewind.fallback.keep`).
				"id": &"heist_gas_drive",
				"text": "Drive the van to the pumps",
				"description": "That van's running on fumes. Take it to a gas station and park it "
					+ "on the forecourt, right by the pumps.",
				"show_if": [&"heist_guns"],
				"when": {"any": [{"kind": &"van_at_pump"}, {"kind": &"van_fuelled"},
					{"kind": &"heist_done", "heist": FIRST_HEIST}]},
				"waypoint": &"gas_bays",
				"mark": "Pumps",
			},
			{
				"id": &"heist_gas",
				"text": "Fill up the tank",
				"description": "Leave the van at the pumps and talk to the cashier inside: Fill Up Tank, "
					+ "slide it to full, pay. Pocket cash only, $80 tops: Tino's money covers it.",
				"show_if": [&"heist_gas_drive", &"heist_guns"],
				"key": &"interact",
				"when": {"any": [{"kind": &"van_fuelled"},
					{"kind": &"heist_done", "heist": FIRST_HEIST}]},
				"waypoint": &"gas_cashier",
				"mark": "Cashier",
			},
			{
				# START needs the job's minimum gear in the crew's bags, every
				# player's counted together ([method Heists.gear_rows]); the gun
				# is Buy a gun's, the picks are this row's. Tino's talk hands out
				# 3 and the drawer 4, but picks snap: a short crew is walked back
				# to the arms dealer ([constant Story.MARKET_DEALER] sells them).
				# A kitted crew ticks it off on sight, without a banner (`quiet`).
				# After a wipe the rewind reopens it, so picks the run used up
				# send the crew back to the dealer before Start the heist.
				"id": &"heist_picks",
				"text": "Stock up on lockpicks",
				"description": "The stash room takes 3 lockpicks across the crew, and picks snap. "
					+ "The arms dealer at the black market sells them. Everybody's bag counts.",
				"show_if": [&"heist_gas", &"heist_guns"],
				"optional": true,
				"hide_when_done": true,
				"quiet": true,
				"key": &"interact",
				"when": {"any": [{"kind": &"crew_gear", "heist": FIRST_HEIST, "item": &"lockpick"},
					{"kind": &"heist_done", "heist": FIRST_HEIST}]},
				"waypoint": &"market_dealer",
				"mark": "Dealer",  # TRANSLATE
			},
			{
				# Opening the planner is part of this step (the old "Open the
				# Mission Planner" row is gone). Both gates: after a no-gun wipe
				# the gas rows stay done while Buy a gun is open again.
				"id": &"heist_start",
				# {first_heist}: the job's name as the planner lists it
				# ([method QuestLog.fill_text]), so a rename stays in step.
				"text": "Start the heist at the planner: pick {first_heist}",
				"description": "Park the van at Kastel HQ and use the Mission Planner, the computer inside. "
					+ "Open MISSIONS, pick {first_heist}, hit START.",
				"show_if": [&"heist_gas", &"heist_guns"],
				"key": &"interact",
				"when": {"kind": &"heist_phase", "heist": FIRST_HEIST, "at": "ready"},
				"waypoint": &"heist_computer",
				"mark": "Planner",
			},
			{
				"id": &"heist_ready",
				"text": "Ready up",
				"description": "Everyone hits READY at the metal shelf in HQ.",
				"show_if": [&"heist_start"],
				"when": {"kind": &"heist_phase", "heist": FIRST_HEIST, "at": "active"},
			},
			{
				"id": &"heist_done",
				"text": "Pull off the heist",
				"description": "Breach, bag the cash, drive it back to HQ. In that order.",
				"show_if": [&"heist_ready"],
				"when": {"kind": &"heist_done", "heist": FIRST_HEIST},
			},
			{
				"id": &"heist_return",
				"text": "Talk to Tino",
				"description": "Tell Tino how it went. Skip the embarrassing parts.",
				"show_if": [&"heist_done"],
				"waypoint": &"tino",
				"mark": "Tino",
			},
		],
	},
	{
		"id": &"story_estate",
		"title": "Moving Up",
		"description": "The Family pays rent on your garage. Time it paid for itself: set up a grow in there.",
		"story": true,
		"respect": 30,
		"objectives": [
			{
				# Tino's talk sends you straight to the Gardener: the crib is the
				# place (owned from the start, [constant HeistCatalog.PLAYERS_GARAGE]).
				# The old Buy a flat and second Tino talk rows are gone; saves that
				# sat on them pick up at the Gardener.
				"id": &"estate_talk",
				"text": "Talk to Tino",
				"description": "Tino has thoughts about all that money.",
				"show_if": [&"heist_return"],
				"waypoint": &"tino",
				"mark": "Tino",
			},
			{
				"id": &"grow_kit",
				"text": "See the Gardener at the sewers",
				"description": "The Gardener lives down in the sewers under the underpass. He'll set you up.",
				"show_if": [&"estate_talk"],
				"waypoint": &"gardener",
				"mark": "Gardener",
			},
			{
				"id": &"grow_wire",
				"text": "Buy 2 wires",
				"description": "The lamp needs power. "
					+ "Grab 2 Wires off the hardware store shelf and pay at the counter.",
				"show_if": [&"grow_kit"],
				"when": {"any": [{"kind": &"has_item", "item": &"circuit_wire", "count": 2},
					{"kind": &"light_powered"}]},
				"waypoint": &"wire_shelf",
				"mark": "Wire",
			},
			{
				"id": &"grow_pot",
				"text": "Place the pot",
				"description": "Set the pot down in the garage or at Kastel HQ: open build mode, pick the pot under INVENTORY, click to place.",
				"show_if": [&"grow_wire"],
				"key": &"toggle_build",
				"when": {"kind": &"pot_placed"},
				"waypoint": &"own_flat",
				"mark": "Garage",
			},
			{
				"id": &"grow_soil",
				"text": "Add soil",
				"description": "Hold the soil and click the pot.",
				"show_if": [&"grow_pot"],
				"when": {"kind": &"pot_soil"},
				"waypoints": [&"grow_flat", &"grow_hq"],
				"marks": {&"grow_flat": "Garage", &"grow_hq": "Kastel HQ"},
			},
			{
				"id": &"grow_seed",
				"text": "Plant the seed",
				"description": "Hold the seed and click the pot.",
				"show_if": [&"grow_soil"],
				"when": {"kind": &"pot_seed"},
				"waypoints": [&"grow_flat", &"grow_hq"],
				"marks": {&"grow_flat": "Garage", &"grow_hq": "Kastel HQ"},
			},
			{
				"id": &"grow_water",
				"text": "Water it",
				"description": "Hold the jerry can and keep the mouse down on the pot.",
				"show_if": [&"grow_seed"],
				"when": {"kind": &"pot_watered"},
				"waypoints": [&"grow_flat", &"grow_hq"],
				"marks": {&"grow_flat": "Garage", &"grow_hq": "Kastel HQ"},
			},
			{
				"id": &"grow_light",
				"text": "Set up the lamp",
				"description": "Open build mode, pick the grow lamp under INVENTORY and place it over the pot.",
				"show_if": [&"grow_water"],
				"key": &"toggle_build",
				"when": {"kind": &"light_placed"},
				"waypoints": [&"grow_flat", &"grow_hq"],
				"marks": {&"grow_flat": "Garage", &"grow_hq": "Kastel HQ"},
			},
			{
				"id": &"grow_power",
				"text": "Power the lamp",
				"description": "Hold the wire, click the fuse box on the wall, then the lamp.",
				"show_if": [&"grow_light"],
				"when": {"kind": &"light_powered"},
				"tip": &"first_power",
				"waypoints": [&"grow_flat", &"grow_hq"],
				"marks": {&"grow_flat": "Garage", &"grow_hq": "Kastel HQ"},
			},
		],
	},
	{
		"id": &"story_printers",
		"title": "Printing Money",
		"description": "Weed grows slow. Paper prints itself. Zakaria builds the printers, you get him the materials.",
		"story": true,
		"respect": 40,
		"objectives": [
			{
				"id": &"printer_talk",
				"text": "Talk to Tino",
				"description": "Tino's got a bigger idea for the garage.",
				"show_if": [&"grow_power"],
				"waypoint": &"tino",
				"mark": "Tino",
			},
			{
				"id": &"printer_meet",
				"text": "Talk to Zakaria",
				"description": "Zakaria works upstairs in Kastel HQ, in the room with the Mission Planner.",
				"show_if": [&"printer_talk"],
				"waypoint": &"zakaria",
				"mark": "Zakaria",
			},
			{
				"id": &"printer_sheet",
				"text": "Find sheet metal in dumpsters",
				"description": "Zakaria wants 6 sheets and the 4 boards eat one each. Dumpsters are full "
					+ "of it: open one and take the sheets. Bins are picked clean? The hardware store "
					+ "sells it, pay at the counter.",
				"show_if": [&"printer_meet"],
				"key": &"interact",
				# Boards already made out of sheets still count.
				"when": {"kind": &"has_item", "item": &"sheet_metal", "count": SHEET_NEED,
					"paid": true, "plus": {&"circuit_board": 1}},
				"waypoint": &"dumpsters",
				"mark": "Dumpster",
			},
			{
				"id": &"printer_bench_buy",
				"text": "Buy a crafting bench",
				"description": "The boards get made on a crafting bench. The hardware store sells the kit. "
					+ "Take it off the shelf and pay at the counter.",
				"show_if": [&"printer_sheet"],
				"when": {"any": [
					{"kind": &"has_item", "item": &"crafting_table_kit", "paid": true},
					{"kind": &"bench_placed"}]},
				"waypoint": &"bench_shelf",
				"mark": "Bench",
			},
			{
				"id": &"printer_chips",
				"text": "Buy electrical components",
				"description": "2 per board, 8 for four. Whatever the dumpsters gave you counts. "
					+ "Same store, same counter.",
				"show_if": [&"printer_bench_buy"],
				"when": {"kind": &"has_item", "item": &"electrical_component", "count": PARTS_NEED,
					"paid": true, "plus": {&"circuit_board": 2}},
				"waypoint": &"parts_shelf",
				"mark": "Parts",
			},
			{
				"id": &"printer_bench_place",
				"text": "Place the bench",
				"description": "Set the crafting bench up in the garage or at Kastel HQ: open build mode, pick the bench under "
					+ "INVENTORY, click to place.",
				"show_if": [&"printer_chips"],
				"key": &"toggle_build",
				"when": {"kind": &"bench_placed"},
				"waypoint": &"own_flat",
				"mark": "Garage",
			},
			{
				"id": &"printer_boards",
				"text": "Craft circuit boards",
				"description": "Use the bench, pick Circuit Board, CRAFT. Drag the parts onto the plate, "
					+ "hit the pad, take the board. Four times.",
				"show_if": [&"printer_bench_place"],
				"key": &"interact",
				"when": {"kind": &"has_item", "item": &"circuit_board", "count": BOARD_NEED},
				"waypoint": &"flat_bench",
				"mark": "Bench",
			},
			{
				# Id kept from the old hand-in so saves past it stay past it.
				"id": &"printer_parts",
				"text": "Build 2 printers at Zakaria's",
				"description": "Ask Zakaria to build. His window shows every printer and what it takes. "
					+ "Two mediums: 2 boards and 3 sheet metal each.",
				"show_if": [&"printer_boards"],
				"event": {"name": &"zakaria_build"},
				"count": PRINTER_COUNT,
				"waypoint": &"zakaria",
				"mark": "Zakaria",
			},
			{
				"id": &"printer_build",
				"text": "Wait for the printers",
				"description": "Zakaria needs 90 seconds a printer. Finished ones go on the table next to him.",
				"show_if": [&"printer_parts"],
				"when": {"kind": &"zakaria_done"},
				"waypoint": &"zakaria",
				"mark": "Zakaria",
			},
			{
				"id": &"printer_rack",
				"text": "Talk to Zakaria",
				"description": "The printers are done. Zakaria's got a rack for them.",
				"show_if": [&"printer_build"],
				"waypoint": &"zakaria",
				"mark": "Zakaria",
			},
			{
				# Only seen when Zakaria's talk found the talker's bag full: the rack,
				# splitter and wires lie on the HQ printer table
				# ([method PrinterTable.server_set_down]) and this pins them. With room
				# the talk ticks it off silently (`overflow_row`); a save past the talk
				# from before this row ticks it off on the first story tick.
				"id": &"printer_rack_take",
				"text": "Pick up the rack from the table",
				"description": "Your pockets were full, so Zakaria left the rack, the splitter and the 2 wires "
					+ "on the printer table next to him. Make some room and grab them.",
				"show_if": [&"printer_rack"],
				"key": &"interact",
				"quiet": true,
				"hide_when_done": true,
				"when": {"kind": &"zakaria_kit_taken"},
				"waypoint": &"zakaria_kit",
				"mark": "Rack",
			},
			{
				"id": &"printer_place",
				"text": "Place the rack",
				"description": "Set the printer rack down in the garage or at Kastel HQ: open build mode, pick the rack under "
					+ "INVENTORY, click to place. Lost it? Zakaria and Downtown Hardware sell racks.",
				"show_if": [&"printer_rack_take"],
				"key": &"toggle_build",
				"when": {"kind": &"rack_placed"},
				"waypoint": &"own_flat",
				"mark": "Garage",
			},
			{
				"id": &"printer_mount",
				"text": "Mount the printers",
				"description": "Carry both printers from the table at HQ to your rack. A trunk holds them. "
					+ "Hold one, aim at a rack shelf, press E.",
				"show_if": [&"printer_place"],
				"when": {"kind": &"printers_mounted", "count": PRINTER_COUNT},
				"waypoints": [&"printer_table", &"flat_rack"],
				"marks": {&"printer_table": "Printers", &"flat_rack": "Rack"},
			},
			{
				"id": &"printer_split",
				"text": "Place the splitter",
				"description": "The fuse box takes one plug and the lamp has it. "
					+ "Put the splitter down near the box from build mode (INVENTORY).",
				"show_if": [&"printer_mount"],
				"key": &"toggle_build",
				"when": {"any": [{"kind": &"splitter_placed"}, {"kind": &"rack_powered"}]},
				"waypoints": [&"rack_flat", &"rack_hq"],
				"marks": {&"rack_flat": "Garage", &"rack_hq": "Kastel HQ"},
			},
			{
				"id": &"printer_power",
				"text": "Wire the rack",
				"description": "Unplug the lamp (right click). Wire the fuse box to the splitter, "
					+ "then the splitter to the lamp and to the rack.",
				"show_if": [&"printer_split"],
				"when": {"kind": &"rack_powered"},
				"waypoint": &"flat_rack",
				"mark": "Rack",
			},
		],
	},
	{
		"id": &"story_bank",
		"title": "Stack It",
		"description": "Printers, jobs, heists: whatever pays. Get $5000 into the family bank.",
		"story": true,
		"respect": 30,
		"objectives": [
			{
				# The Gameplay flat raid starts off this exact id.
				"id": &"bank_10k",
				"text": "Reach $5000 in the bank",
				"description": "Deposit cash at any ATM. Heist bags and the shop till go straight in.",
				"show_if": [&"printer_power"],
				"when": {"kind": &"bank_at_least", "amount": BANK_GOAL},
			},
		],
	},
	{
		"id": &"story_raid",
		"title": "Home Turf",
		"description": "Five grand gets noticed. The Harbour Boys want what you built.",
		"story": true,
		"respect": 50,
		"objectives": [
			{
				"id": &"raid_call",
				"text": "Answer Tino's call",
				"description": "Tino's calling. It's about the garage.",
				"show_if": [&"bank_10k"],
				"call": &"tino_raid_call",
				"optional": true,
				"hide_when_done": true,
			},
			{
				# Open with the call, not after it: a raid that ends before
				# anyone picks up still counts.
				"id": &"flat_defend",
				"text": "Defend your place",
				"description": "The Harbour Boys are coming for what you built: the garage, or wherever else the family "
					+ "owns. Be there and drop every one of them.",
				"show_if": [&"bank_10k"],
				"event": {"name": &"flat_raid", "result": &"repelled"},
				"miss": {"result": &"lost", "text": "They hit your place. Hold it next time"},
				"on_done": {"complete": [&"raid_call"]},
				"waypoint": &"own_flat",
				"mark": "Garage",
			},
			{
				"id": &"raid_report",
				"text": "Talk to Tino",
				"description": "Tell Tino the place is still ours.",
				"show_if": [&"flat_defend"],
				"waypoint": &"tino",
				"mark": "Tino",
			},
		],
	},
	# ---- The shop line: opens once Home Turf is done -------------------------
	{
		"id": &"story_shop_buy",
		"title": "Going Legit",
		"description": "Printers are loud and heists make the news. A shop makes clean money with a receipt.",
		"story": true,
		"respect": 30,
		"objectives": [
			{
				"id": &"shop_call",
				"text": "Answer Tino's call",
				"description": "Tino's calling. Sounds like he's eating.",
				"show_if": [&"raid_report"],
				"call": &"tino_shop_call",
			},
			{
				"id": &"shop_estate",
				"text": "Open REAL ESTATE",
				"description": "The Mission Planner at Kastel HQ. REAL ESTATE lists every shop for sale.",
				"show_if": [&"shop_call"],
				"key": &"interact",
				"event": {"name": &"ui_opened", "window": &"realestate"},
				"when": {"kind": &"owns_business"},
				"waypoint": &"heist_computer",
				"mark": "Planner",
			},
			{
				"id": &"shop_buy",
				"text": "Buy a shop",
				"description": "SHOPS tab. Pick one the Harbour Boys don't hold and hit BUY. "
					+ "It comes out of the family bank, $16,000 for the cheapest.",
				"show_if": [&"shop_estate"],
				"when": {"kind": &"owns_business"},
				"waypoint": &"heist_computer",
				"mark": "Planner",
			},
			{
				"id": &"shop_visit",
				"text": "Go to your shop",
				"description": "Walk in like you own the place. You do.",
				"show_if": [&"shop_buy"],
				"when": {"any": [{"kind": &"in_own_shop"}, SHOP_VETERAN]},
				"waypoint": &"own_shop",
				"mark": "Shop",
			},
		],
	},
	{
		"id": &"story_shop_run",
		"title": "Open For Business",
		"description": "The floor is bare and the shelves are a rumour. Fit it out, stock it, sell, bank it.",
		"story": true,
		"respect": 40,
		"cash": 500,
		"objectives": [
			{
				# The shop's own setup side quest ([method Stores.tracker_entries])
				# hides while these rows walk the same steps ([method Story.guides_shop_setup]).
				"id": &"shop_shelves",
				"text": "Place sale shelves",
				"description": "Open the Build Menu inside the shop: SHOP tab, Sale Shelf, click to place, PURCHASE. "
					+ "No shelves, no sales. $450 each from the bank.",
				"show_if": [&"shop_visit"],
				"key": &"toggle_build",
				"when": {"any": [{"kind": &"shop_shelves", "count": SHOP_SHELVES}, SHOP_VETERAN]},
				"waypoint": &"own_shop",
				"mark": "Shop",
			},
			{
				"id": &"shop_order",
				"text": "Order stock",
				"description": "Use the shop's till or back-office computer: STOCK, add at least 2 boxes, ORDER. "
					+ "Paid from the family bank.",
				"show_if": [&"shop_shelves"],
				"key": &"interact",
				"when": {"any": [{"kind": &"shop_ordered", "boxes": SHOP_BOXES}, SHOP_VETERAN]},
				"waypoint": &"shop_computer",
				"mark": "Till",
			},
			{
				"id": &"shop_van",
				"text": "Wait for the stock van",
				"description": "Stock.gom takes a minute or two. The van parks by the shop and opens up.",
				"show_if": [&"shop_order"],
				"when": {"any": [{"kind": &"shop_van"}, SHOP_VETERAN]},
				"waypoint": &"shop_van",
				"mark": "Van",
			},
			{
				"id": &"shop_restock",
				"text": "Throw the boxes onto the shelves",
				"description": "Grab a box out of the van and throw it at a sale shelf. Every box is stock on the floor.",
				"show_if": [&"shop_van"],
				"key": &"use_item",
				"when": {"any": [{"kind": &"shop_restocked"}, SHOP_VETERAN]},
				"waypoints": [&"shop_van", &"shop_shelf"],
				"marks": {&"shop_van": "Boxes", &"shop_shelf": "Shelf"},
			},
			{
				"id": &"shop_sales",
				"text": "Make $300 in sales",
				"description": "Customers walk in while somebody's close. Hang around and it fills faster; "
					+ "away, it still ticks over, slower.",
				"show_if": [&"shop_restock"],
				"when": {"any": [{"kind": &"shop_stat", "stat": "revenue", "amount": SALES_GOAL}, SHOP_VETERAN]},
				"waypoint": &"own_shop",
				"mark": "Shop",
			},
			{
				"id": &"shop_collect",
				"text": "Empty the till",
				"description": "Till or computer again: EARNINGS, COLLECT. It all goes in the family bank.",
				"show_if": [&"shop_sales"],
				"key": &"interact",
				"when": SHOP_VETERAN,
				"waypoint": &"shop_computer",
				"mark": "Till",
			},
		],
	},
	{
		"id": &"story_shop_grow",
		"title": "Reinvest",
		"description": "Money that sits still is lazy money. Put it back in the shop and it brings friends.",
		"story": true,
		"respect": 50,
		"cash": 750,
		"objectives": [
			{
				"id": &"grow_call",
				"text": "Answer Tino's call",
				"description": "Tino again. He heard the till.",
				"show_if": [&"shop_collect"],
				"call": &"tino_grow_call",
			},
			{
				"id": &"grow_perk",
				"text": "Buy a shop upgrade",
				"description": "Till or computer: UPGRADES. Better Margins, Express Freight or Word of Mouth, "
					+ "your call. Paid from the family bank.",
				"show_if": [&"grow_call"],
				"key": &"interact",
				"when": {"kind": &"shop_perk"},
				"waypoint": &"shop_computer",
				"mark": "Till",
			},
			{
				"id": &"grow_shelves",
				"text": "Place 4 sale shelves",
				"description": "Build Menu again. Every shelf past the first sells 15% faster.",
				"show_if": [&"grow_perk"],
				"key": &"toggle_build",
				"when": {"kind": &"shop_shelves", "count": GROW_SHELVES},
				"waypoint": &"own_shop",
				"mark": "Shop",
			},
			{
				"id": &"grow_till",
				"text": "Bank $1000 from the till",
				"description": "Keep it stocked, keep it selling, keep emptying the till. Counts everything you've collected.",
				"show_if": [&"grow_shelves"],
				"when": {"kind": &"shop_stat", "stat": "collected", "amount": TILL_GOAL},
				"waypoint": &"shop_computer",
				"mark": "Till",
			},
			{
				"id": &"grow_report",
				"text": "Talk to Tino",
				"description": "Show Tino the books. The clean ones.",
				"show_if": [&"grow_till"],
				"waypoint": &"tino",
				"mark": "Tino",
			},
		],
	},
	# ---- Harbour pushes back: opens once Reinvest is done -------------------
	{
		"id": &"story_dirty_tricks",
		"title": "Dirty Tricks",
		"description": "Harbour wired the Family's cars and is buying up a whole block. Undo both.",
		"story": true,
		"respect": 60,
		"cash": 1000,
		# A run that fails or gets called off sends the crew back to START it
		# again. See [constant TRICKS_BOMBS].
		"rewind": [
			{"event": {"name": &"heist_failed", "heist": TRICKS_BOMBS}, "from": &"tricks_bombs_start",
				"unless": [&"tricks_bombs"], "line": "The cars are still rigged. Plan it again at the planner."},
			{"event": {"name": &"heist_failed", "heist": TRICKS_VANS}, "from": &"tricks_vans_start",
				"unless": [&"tricks_vans"], "line": "The vans are still out there. Plan it again at the planner."},
		],
		"objectives": [
			{
				"id": &"tricks_call",
				"text": "Answer Tino's call",
				"description": "Tino's calling. He doesn't sound like he's eating this time.",
				"show_if": [&"grow_report"],
				"call": &"tino_tricks_call",
			},
			{
				"id": &"tricks_bombs_start",
				"text": "Start Rigged Cars at the planner",
				"description": "The Mission Planner at Kastel HQ: MISSIONS, pick Rigged Cars, START, "
					+ "then everyone READY at the shelf.",
				"show_if": [&"tricks_call"],
				"key": &"interact",
				"when": {"kind": &"job_started", "heist": TRICKS_BOMBS},
				"waypoint": &"heist_computer",
				"mark": "Planner",
			},
			{
				# No pin of its own: the running mission pins the cars.
				"id": &"tricks_bombs",
				"text": "Defuse the rigged cars",
				"description": "Pop the trunks, find the bombs, cut the right wire before the clock runs out. "
					+ "Everyone gets a disarm device at the start.",
				"show_if": [&"tricks_bombs_start"],
				"event": {"name": &"mission_done", "heist": TRICKS_BOMBS},
			},
			{
				"id": &"tricks_vans_call",
				"text": "Answer Tino's call",
				"description": "Tino again. Something about Harbour money.",
				"show_if": [&"tricks_bombs"],
				"call": &"tino_vans_call",
			},
			{
				"id": &"tricks_vans_gear",
				"text": "Get a pistol and rounds at the black market",
				"description": "Depot Lane Vans wants a gun on each of you and 48 rounds for them across the crew. "
					+ "The arms dealer at the black market sells pistols and pistol rounds. "
					+ "Any gun you already carry counts, and so do the rounds loaded in it.",
				"show_if": [&"tricks_vans_call"],
				"key": &"interact",
				"when": {"any": [{"kind": &"crew_gear", "heist": TRICKS_VANS},
					{"kind": &"job_started", "heist": TRICKS_VANS}]},
				"waypoint": &"market_dealer",
				"mark": "Dealer",
			},
			{
				"id": &"tricks_vans_start",
				"text": "Start Depot Lane Vans at the planner",
				"description": "The Mission Planner at Kastel HQ: MISSIONS, pick Depot Lane Vans, START, "
					+ "then everyone READY at the shelf.",
				"show_if": [&"tricks_vans_gear"],
				"key": &"interact",
				"when": {"kind": &"job_started", "heist": TRICKS_VANS},
				"waypoint": &"heist_computer",
				"mark": "Planner",
			},
			{
				"id": &"tricks_vans",
				"text": "Bring the cash vans to HQ",
				"description": "Drop the guards on Depot Lane, take the vans and get at least two money bags "
					+ "home to Kastel HQ. The printers and guns are a bonus.",
				"show_if": [&"tricks_vans_start"],
				"event": {"name": &"mission_done", "heist": TRICKS_VANS},
			},
		],
	},
	{
		"id": &"story_clean_money",
		"title": "Clean Money",
		"description": "The ATM only swallows so much a week. A laundromat swallows the rest.",
		"story": true,
		"respect": 50,
		"cash": 1250,
		"objectives": [
			{
				"id": &"clean_call",
				"text": "Answer Tino's call",
				"description": "Tino's calling about the money. The amount of it.",
				"show_if": [&"tricks_vans"],
				"call": &"tino_clean_call",
			},
			{
				"id": &"clean_save",
				"text": "Save $22,500 in the bank",
				"description": "Missions, heists, the shop till, the printers: get $22,500 into the family bank. "
					+ "That's what Spin Cycle Laundromat costs.",
				"show_if": [&"clean_call"],
				"when": {"any": [{"kind": &"bank_at_least", "amount": LAUNDROMAT_SAVE},
					{"kind": &"owns_business", "id": LAUNDROMAT}]},
			},
			{
				# Spin Cycle's REAL ESTATE gate ([constant LAUNDROMAT_RANK]). The
				# rank, the opened gate (sticky, so a later respect dip doesn't
				# hold the story) or owning it already passes; the tracker counts
				# the respect toward the rank ([method Story.progress]).
				"id": &"clean_rank",
				"text": "Reach Enforcer rank",
				"description": "Spin Cycle only sells to an Enforcer. Heists and missions at the Mission Planner "
					+ "pay the most Kastel respect; Tino's car jobs and street deals add to it.",
				"show_if": [&"clean_save"],
				"quiet": true,
				"when": {"any": [{"kind": &"rank", "rank": LAUNDROMAT_RANK},
					{"kind": &"shop_unlocked", "id": LAUNDROMAT},
					{"kind": &"owns_business", "id": LAUNDROMAT}]},
				"waypoint": &"heist_computer",
				"mark": "Planner",
			},
			{
				"id": &"clean_buy",
				"text": "Buy the laundromat",
				"description": "Mission Planner, REAL ESTATE, SHOPS: Spin Cycle Laundromat, BUY. "
					+ "Nobody's squeezing it, so no extorting first. Paid from the family bank.",
				"show_if": [&"clean_rank"],
				"key": &"interact",
				"when": {"kind": &"owns_business", "id": LAUNDROMAT},
				"waypoint": &"heist_computer",
				"mark": "Planner",
			},
			{
				"id": &"clean_visit",
				"text": "Go to the laundromat",
				"description": "Walk in and meet the manager. She doesn't ask what's in the bag.",
				"show_if": [&"clean_buy"],
				"when": {"kind": &"in_own_shop", "id": LAUNDROMAT},
				"waypoint": &"laundromat",
				"mark": "Laundromat",
			},
		],
	},
	{
		# Side quest: no `story`, so it never backfills or blocks the line,
		# and the tracker lists its rows with ticks. See [constant PACK_JARS].
		"id": &"side_packaging",
		"title": "Pack It Up",
		"description": "Loose buds are worth shit. The Gardener forgot to mention the part where they turn into money.",
		"respect": 10,
		# The buyer gave up before the hand-off: text another one.
		"rewind": {"event": {"name": &"weed_deal_lapsed"}, "from": &"pack_text",
			"unless": [&"pack_sell"], "line": "The buyer got tired of waiting. Text another one."},
		"objectives": [
			{
				# The trigger: never listed. The first dried buds collected
				# from a rack ([CanabisDryRack.server_collect]).
				"id": &"pack_dried",
				"hidden": true,
				"event": {"name": &"dry_collected"},
				"on_done": {"skip_quest_if": PACK_SKIP},
			},
			{
				"id": &"pack_call",
				"text": "Answer the Gardener's call",
				"description": "Your phone's ringing. It's the Gardener.",
				"show_if": [&"pack_dried"],
				"call": &"gardener_pack_call",
			},
			{
				"id": &"pack_buy_station",
				"text": "Buy a packaging station",
				"description": "The Gardener's flat is down in the sewers. Talk to him, Browse the garden, "
					+ "take a Packaging Station and pay. One you already own counts.",
				"show_if": [&"pack_call"],
				"key": &"interact",
				"when": {"any": [{"kind": &"has_item", "item": &"canabis_packaging_station", "paid": true},
					{"kind": &"packaging"}]},
				"waypoint": &"gardener",
				"mark": "Gardener",
			},
			{
				"id": &"pack_buy_jars",
				"text": "Buy empty jars",
				"description": "Same counter: Empty Jars. Five dried buds fill one. Jars you already have count.",
				"show_if": [&"pack_call"],
				"key": &"interact",
				"when": {"any": [{"kind": &"has_item", "item": &"canabis_jar_empty", "count": PACK_JARS,
						"paid": true, "plus": {&"canabis_jar_full": 1}},
					{"kind": &"packaging", "jars": PACK_JARS}]},
				"waypoint": &"gardener",
				"mark": "Gardener",
			},
			{
				"id": &"pack_place",
				"text": "Place the packaging station",
				"description": "Back home: open build mode, pick the station under INVENTORY, click to place.",
				"show_if": [&"pack_buy_station", &"pack_buy_jars"],
				"key": &"toggle_build",
				"when": {"kind": &"packaging"},
				"waypoint": &"own_flat",
				"mark": "Garage",
			},
			{
				"id": &"pack_fill",
				"text": "Pack the buds",
				"description": "Use the station. Load the jars and the dried buds (ALL does both), hit PACK. "
					+ "Five buds and five seconds a jar.",
				"show_if": [&"pack_place"],
				"key": &"interact",
				"when": {"any": [{"kind": &"packaging", "packed": 1},
					{"kind": &"has_item", "item": &"canabis_jar_full"}]},
				"waypoint": &"canabis_packaging",
				"mark": "Station",
			},
			{
				"id": &"pack_take",
				"text": "Take a jar",
				"description": "Full jars line up on the station's shelf. Look at one and pocket it.",
				"show_if": [&"pack_fill"],
				"key": &"interact",
				"when": {"kind": &"has_item", "item": &"canabis_jar_full"},
				"waypoint": &"canabis_packaging",
				"mark": "Jar",
			},
			{
				"id": &"pack_text",
				"text": "Text a buyer",
				"description": "Phone, MESSAGES, pick a buyer, DEAL. They wait on a corner for 5 hours. "
					+ "Bring the jar.",
				"show_if": [&"pack_take"],
				"key": &"toggle_phone",
				"when": {"kind": &"weed_deal"},
			},
			{
				"id": &"pack_sell",
				"text": "Sell the jar",
				"description": "Follow the Complete Deal pin, talk to the buyer and hand the jar over. "
					+ "Not in front of cops.",
				"show_if": [&"pack_text"],
				"key": &"interact",
				"event": {"name": &"weed_deal_done"},
				# No pin of its own: [WeedDeals] already pins the buyer with
				# the hours he has left ("Complete Deal · 5h").
			},
		],
	},
]


static func all_quests() -> Array[Dictionary]:
	return QUESTS
