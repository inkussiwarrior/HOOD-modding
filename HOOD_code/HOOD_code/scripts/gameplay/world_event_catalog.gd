class_name WorldEventCatalog
extends RefCounted

## Random world events the host rolls for players out on the street
## ([WorldEvents] autoload). Data only: the director owns the clocks and the
## spawn search, each row names the script hook that runs it.
##
## Row:
##   `title`    — log / debug name.
##   `when`     — a [method Story.check] condition on the household (the story's
##     own condition language). Empty = always.
##   `player`   — per-player conditions ([method WorldEvents.player_blocker]):
##     `free_roam: true` = outside on foot, not in an owned place, Kastel HQ, any
##     interior or the sewers, no heist / mission / raid / turf fight running,
##     not WANTED, not dead / downed / seated / driving / talking / in a window.
##     `calm: true` = the lighter set for things that happen around a player
##     rather than to them: alive, no heist / mission / raid / turf fight,
##     not WANTED (driving or a window up is fine; the hook waits for a free
##     screen itself, [method WorldEvents.talk_blocker]).
##   `every_minutes` — [min, max] minutes of that player's eligible play time
##     between two of these events for them (rolled each time). The clock only
##     runs while the row's conditions pass, so an hour spent indoors counts
##     for nothing.
##     `on_foot: true` = not riding a board either. `crime: true` = only a
##     player with a crime on record ([method WorldEvents.last_crime]).
##   `play_gap_minutes` — at most one of these per this much host play time,
##     whoever it happens to (saved, [member WorldEvents.play_wait]; a new
##     household waits the full gap first).
##   `session_gap_minutes` — no two of these within this gap, any player.
##   `max_active` — at most this many running at once.
##   `spawn`    — where the event's actor appears ([method WorldEvents.find_spawn]):
##     `min` / `max` metres from the player, `behind` = prefer out of their view
##     (the arc behind their facing first), `max_path` = walk length cap.
##     No `spawn` key = the hook picks its own place (a home's door, a fixed
##     spot): it is called with the player's position and no search runs.
##   `idle_step` — true: the hook's static `idle_step(row)` runs every tick
##     while the row is live (cheap preparation in small steps).
##   `handler`  — script path; its static `start_event(row, player, at) -> Node`
##     starts the event on the host and returns the node that lives as long as
##     the event (freed = over). Null = could not start (rolled again later).
##   anything else is the handler's own tuning.
##
## Add an event: one row here plus its handler script. Nothing else changes.
##
## Events never stack: only one runs at a time (any row), and after one starts
## nothing else starts for [constant SHARED_GAP_MINUTES] (session-wide, on top
## of each row's own `session_gap_minutes`). The F3 trigger and `--event=`
## skip both.

const ROBBER := &"robber"
const BORROWER := &"borrower"
const POLICE_VISIT := &"police_visit"
const GANG_FIGHT := &"gang_fight"
const COP_STOP := &"cop_stop"

## Crimes the household's players are remembered for ([method WorldEvents.note_crime],
## the latest one per player) and what the cop stop's bribe costs for each ($).
## `atm` a cracked ATM, `murder` a citizen killed, `gang` a gang member or
## robber killed, `cop` an officer killed, `assault` anyone hurt, `car` a car
## lockpicked, `shoplift` unpaid goods walked out of a shop, `mugging` a
## citizen robbed at gunpoint, `break_in` a flat or lock-up door picked.
const CRIMES := {
	"atm": 500,
	"murder": 1000,
	"gang": 700,
	"cop": 1000,
	"assault": 300,
	"car": 400,
	"shoplift": 250,
	"mugging": 350,
	"break_in": 400,
}

## Minutes after any event starts before another one (any row) may start.
const SHARED_GAP_MINUTES := 10.0
## Every row waits for the same point of the story as the robber: the opening
## quests up to the Gardener's grow setup (Moving Up) are event-free.
const AFTER_OPENING := {"kind": &"quest_done", "flags": [&"grow_power"]}

const EVENTS := {
	ROBBER: {
		"title": "Street robbery",
		# After the Gardener's grow setup (Moving Up) is done.
		"when": {"kind": &"quest_done", "flags": [&"grow_power"]},
		"player": {"free_roam": true},
		"every_minutes": [40.0, 80.0],
		"session_gap_minutes": 8.0,
		"max_active": 1,
		"spawn": {"min": 20.0, "max": 30.0, "behind": true, "max_path": 60.0},
		"handler": "res://scripts/npc/robber_npc.gd",
		"robber": {
			"scene": "res://scenes/npc/robber_npc.tscn",
			"archetype": &"robber",
			## Most stacks he takes per "give" round (the picker's limit).
			"give_max": 2,
			## Under this much value ($ cash, `sell_value` goods) a hand-over
			## reads as light.
			"enough_value": 60,
			## "Not enough" odds for a light / a decent hand-over, and how many
			## times he says it before he takes what he gets.
			"short_chance_light": 0.7,
			"short_chance": 0.2,
			"short_max": 2,
			## "I got nothing on me": he walks with this chance; the broke chance
			## when the pockets really hold under `broke_value`.
			"nothing_leave_chance": 0.45,
			"nothing_leave_chance_broke": 0.85,
			"broke_value": 25,
			## The one shot for "yes, I'm sure" (or walking off on him). Health is
			## 100: never lethal from full health.
			"shot_damage": 34.0,
			## Stops this close to the victim, then the stick-up starts.
			"stop_range": 3.0,
			## Gives up the run-in after this many seconds.
			"approach_seconds": 30.0,
			## Seconds of the player's camera turning before the talk opens (the
			## longest turn, half way round, is [constant ViewFocus.TURN_MAX]).
			"turn_seconds": 1.15,
		},
	},
	BORROWER: {
		"title": "Borrower",
		"when": AFTER_OPENING,
		"player": {"free_roam": true},
		"every_minutes": [35.0, 70.0],
		"session_gap_minutes": 12.0,
		"max_active": 1,
		# In front where possible: he is a citizen walking up, not an ambush.
		# He walks (2.2 m/s): a short way round, or the wait runs out first.
		"spawn": {"min": 16.0, "max": 26.0, "behind": false, "max_path": 40.0},
		"handler": "res://scripts/gameplay/borrower_event.gd",
		"borrower": {
			"archetype": &"borrower",
			## The ask: this share of the player's money (pocket cash plus
			## `bank_weight` of the family bank), rounded to 5 $, inside `ask`.
			"ask_share": [0.10, 0.20],
			"bank_weight": 0.25,
			"ask": [20, 400],
			## Promised on top (share of the loan).
			"interest": [0.2, 0.4],
			## Odds he comes back with it. Nothing ever says which kind he was.
			"return_chance": 0.6,
			## In-game days until he looks for the household (a day is 12 min).
			"due_days": [0.8, 1.4],
			## Kastel respect for a loan that came back.
			"respect": 3,
			## No new borrower while this many loans are out.
			"max_loans": 3,
			## Stops this close to the player, then asks.
			"stop_range": 2.4,
			## Gives up the walk-in after this many seconds, or after
			## `stall_seconds` without getting any nearer (wedged in street
			## clutter the navmesh does not know).
			"approach_seconds": 45.0,
			"stall_seconds": 6.0,
			## A finished talk closes itself after this.
			"done_seconds": 3.0,
			## A due payback he could not deliver is tried again this much later (days).
			"retry_days": 0.15,
		},
	},
	POLICE_VISIT: {
		"title": "Police visit",
		"when": AFTER_OPENING,
		"player": {"calm": true},
		"every_minutes": [60.0, 120.0],
		"session_gap_minutes": 20.0,
		"max_active": 1,
		"handler": "res://scripts/gameplay/police_visit_event.gd",
		"visit": {
			## Officers appear at the door once a household member is this close
			## to it (or inside); before that the visit is only a clock.
			"near_range": 40.0,
			## Real seconds they wait for someone to come home, then give up.
			"wait_seconds": 360.0,
			## Seconds they knock at a home with someone inside before they
			## count it as "not opening"; a knock round every `knock_every`.
			"knock_seconds": 50.0,
			"knock_every": 6.0,
			## The lead talks to a household member this close, in sight.
			"talk_range": 5.0,
			## Suspicion (0..1): `base`, plus per printer running in the home
			## (up to `printers_max`), per planted pot there (up to `pots_max`),
			## WANTED within the last `wanted_days` in-game days, and a grudge
			## from the last visit (door not opened, "got a warrant?").
			"base": 0.05,
			"per_printer": 0.08,
			"printers_max": 0.4,
			"per_pot": 0.04,
			"pots_max": 0.16,
			"wanted_recent": 0.25,
			"wanted_days": 1.0,
			"grudge": 0.15,
			## "Everything's fine" always works under this much suspicion; above
			## it works with 1 - suspicion (at least `fine_min`). A miss only
			## removes the reply and adds `press_add`.
			"fine_free": 0.15,
			"fine_min": 0.15,
			"press_add": 0.1,
			## Lies: success = base - suspicion x slope (inside `lie_clamp`). A
			## failed lie is the bad result with chance = suspicion, else a fine.
			"lie_tv": [0.75, 0.6],
			"lie_neighbour": [0.6, 0.25],
			"lie_clamp": [0.1, 0.9],
			## "Got a warrant?" / Esc / walking off: they leave with a grudge at
			## 1 - suspicion x `refuse_slope` (at least `refuse_min`), else a fine.
			"refuse_slope": 1.2,
			"refuse_min": 0.1,
			## Not opening: at this much suspicion they force the door and the
			## nearest one inside is WANTED; under it they leave with a grudge.
			"force_at": 0.5,
			## Bribe / fine: flat + share of the household's money (the talker's
			## cash plus the family bank), rounded to 5 $, capped.
			"bribe": [50, 0.03, 500],
			"fine": [80, 0.05, 800],
			## A finished talk closes itself after this.
			"done_seconds": 3.0,
			## Walking off: gone once unseen, or after this many seconds.
			"leave_seconds": 30.0,
		},
	},
	GANG_FIGHT: {
		"title": "Gang shootout",
		"when": AFTER_OPENING,
		"player": {"calm": true},
		"every_minutes": [45.0, 90.0],
		"session_gap_minutes": 20.0,
		"max_active": 1,
		"handler": "res://scripts/gameplay/gang_fight_event.gd",
		# Finds the street-corner spots one socket a tick, long before the
		# first fight is due.
		"idle_step": true,
		"fight": {
			## Fixed spots, from [QuestSocket]s. `spots`: each id is one group
			## of sockets (the docks lot), a crew walks in from each end of it.
			## `points`: every socket of the id is a spot (street corners: the
			## meet spots, the delivery drop-offs), the ends lie `reach` m either
			## side of it (the first that fits) on a clear, walkable line. Add a
			## spot: drop sockets and list their id.
			"spots": [&"wipeout_spawn"],
			"points": [&"weed_client", &"job_dropoff"],
			"reach": [10.0, 8.0, 6.0],
			## Left out: a spot within `hangout_clear` of either gang's own
			## corner (its crew would stand and watch), and a point within
			## `apart` of a spot already listed.
			"hangout_clear": 35.0,
			"apart": 60.0,
			"sides": [&"harbour", &"kastel"],
			"crew": 3,
			## Starts only with a player this near a spot (metres to its middle)
			## and nobody within `clear` of either end (no pop-in).
			"near": [30.0, 110.0],
			"clear": 22.0,
			## Longest the ends may be apart; each crew walks in to `gap` / 2
			## from the middle.
			"max_span": 60.0,
			"gap": 18.0,
			## Ends by itself: one crew down, `seconds` gone, or no player
			## within `cull` for `cull_seconds` (everybody despawns at once).
			"seconds": 75.0,
			"cull": 130.0,
			"cull_seconds": 6.0,
			## Survivors walk off: gone once unseen, or after this long.
			"leave_seconds": 30.0,
		},
	},
	COP_STOP: {
		"title": "Cop stop",
		"when": AFTER_OPENING,
		# Out on the street on foot with a crime on record.
		"player": {"free_roam": true, "on_foot": true, "crime": true},
		# Once the hour of play is up, a minute or two of street time.
		"every_minutes": [1.0, 3.0],
		"play_gap_minutes": 60.0,
		"max_active": 1,
		# Out of view behind the player; they walk up.
		"spawn": {"min": 20.0, "max": 30.0, "behind": true, "max_path": 50.0},
		"handler": "res://scripts/gameplay/cop_stop_event.gd",
		"stop": {
			## Brisk walk up (m/s); the lead stops this close and talks.
			"walk_speed": 2.1,
			"stop_range": 2.0,
			## The partner stands this far to the lead's side, a step back.
			"partner_side": 1.25,
			## The lead calls out once the player is this close.
			"hail_range": 9.0,
			## Gives up the walk-up after this many seconds, or after
			## `stall_seconds` without getting nearer.
			"approach_seconds": 50.0,
			"stall_seconds": 8.0,
			## A stop that never reached its talk waits this much play time
			## (minutes) instead of the full gap.
			"retry_minutes": 5.0,
			## "Here, for your trouble." fails this often: the arrest.
			"bribe_fail": 0.3,
			## A finished talk closes itself after this.
			"done_seconds": 3.0,
			## After an arrest they stand by until the player is back up, or
			## this long.
			"arrest_wait": 25.0,
			## Walking off: gone once unseen, or after this many seconds.
			"leave_seconds": 40.0,
		},
	},
}


static func ids() -> Array:
	return EVENTS.keys()


static func row(id: StringName) -> Dictionary:
	return EVENTS.get(id, {})
