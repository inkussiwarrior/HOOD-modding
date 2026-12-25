class_name PoliceChaseDirector
extends Node

## When a player is WANTED, spawn police sedans out of sight. They drive
## in, stop nearby, and two officers pile out to chase.
##
## A wanted player who slips indoors (a [BuildingInterior] hollow or an
## [ApartmentZone]) with no officer in sight or within [constant HIDE_NEAR_RANGE]
## is holed up: the police lose his exact spot and search outside round where
## he was last seen ([method search_spot]) until a cop sees him again, he makes
## new noise ([method reveal]), or the meter drains. The HUD reads
## [method wanted_status]: WANTED while they are on him, INVESTIGATING while
## they only search.
##
## --- Two levels (0.14.26) ---
## Every player with heat is at one of two levels ([method is_lethal]):
## UNDER ARREST ([constant LEVEL_ARREST]) for non-lethal crimes (a gun or
## goods in hand, a lock picked, a car stolen, a shop lifted, a mugging, a
## punch, running from a stop), and WANTED ([constant LEVEL_LETHAL]) once he
## shoots a cop or at people, kills anyone, or kills with a car. Officers
## only shoot or swing at a WANTED player; UNDER ARREST they walk up and
## cuff him ([method PoliceNpc._arrest_approach]). A hunting officer within
## [constant CUFF_RANGE] fills the cuff meter ([method cuff_progress]) over
## [constant CUFF_SECONDS]; with none that close it drains over
## [constant CUFF_DRAIN_SECONDS]. Full: [method Player.server_arrest] with
## the BUSTED card. A lethal crime only noted ([method note_lethal], a shot
## heard, a cop hit) is held for [constant LETHAL_NOTE_SECONDS] so the next
## heat comes in at WANTED. The level rides in the heat rows.

const GROUP := &"police_chase"
const PlayerViews := preload("res://scripts/core/player_views.gd")
const CAR_SCENE := "res://scenes/vehicles/police_sedan.tscn"

@export var enabled: bool = true
@export var tick_interval: float = 0.55
@export_range(1, 4, 1) var max_units: int = 2
@export var spawn_delay: float = 2.8
@export var spawn_cooldown: float = 14.0
@export var spawn_near: float = 42.0
@export var spawn_far: float = 72.0
## Seconds with no line of sight before the WANTED meter starts to drop.
@export var unseen_grace: float = 5.0
## Seconds to drain the meter from full to clear after the grace window.
@export var drain_seconds: float = 60.0
## How far (m) from the suspect a cruiser will still pull over and send its
## officers in on foot when the road cannot get it any closer.
@export var deploy_walk: float = 30.0
## Vertical gap (m) beyond which the suspect counts as off the street
## (upstairs, roof) so the car parks at the kerb instead of nosing a wall.
@export var street_level_gap: float = 2.0
## Officers left without a car (a player took it) leave once their hunt is
## over and no player is within this range (m) of them ([method adopt_stray]).
const STRAY_CLEAR_RANGE := 70.0
## Steepest road grade a corridor ray follows (the hill ramps are 18 %).
const RAMP_GRADE := 0.25
## Road graph: points of two routes this close (m) are joined when a car can
## roll between them ([method _ensure_graph]).
const GRAPH_LINK_MAX := 14.0
## Seconds after a stand-down ([method clear_all_wanted]) in which no officer
## picks that player up again on their own: a gun still in hand after the job,
## a hangout's old alert, a partner's call. New heat (a crime, a 911 call, a
## shot at a cop) ends it at once ([method _spike_wanted]).
const STAND_DOWN_GRACE := 20.0
## A wanted player indoors goes to ground once no officer is this close (m,
## straight line) and none has seen him for [constant HIDE_AFTER] s.
const HIDE_NEAR_RANGE := 12.0
const HIDE_AFTER := 2.0
## A sighting farther than this (m) from the player is no lead: the search
## starts where he is instead.
const LEAD_RANGE := 40.0

## --- Heists and missions (0.14.16) ---
## While a job runs ([method job_running]) no patrol pair, police traffic car
## or cop event spawns, and at most [method job_cop_cap] officers hunt the crew
## at once ([method take_hunt_slot]; an officer hitting back is never held).
## Before its clock runs out ([method job_quiet]) no chase unit comes and no
## officer is pulled onto the crew: only cops who see it for themselves react.
## Once a heist's clock runs out ([method Heists.timed_out]) chase units come
## again, at most [constant JOB_SPAWN_GAP] s apart and [method job_car_budget]
## per job. The job's end clears all of it.
## --- Flat raids (0.14.23) ---
## While a Harbour Boys raid on a household place runs ([method police_held],
## [method Turf.raid_holds_police]) no police spawn at all: no chase unit,
## patrol pair or police traffic car, no officer pulled onto a WANTED player,
## and a 911 call or report about a player at the raid makes nobody WANTED
## ([method mark_wanted]). Officers already about still react to what they
## see. A running heist or mission keeps its own rules instead.
## Officers hunting the crew at once: base + per crew member, capped.
const JOB_COPS_BASE := 2
const JOB_COPS_PER_PLAYER := 2
const JOB_COPS_MAX := 6
## Chase units one job may bring in all: base + per crew member past the
## first, capped.
const JOB_CARS_BASE := 2
const JOB_CARS_PER_EXTRA_PLAYER := 1
const JOB_CARS_MAX := 4
## Seconds between two chase units during a job.
const JOB_SPAWN_GAP := 40.0
## Officers a chase unit puts out ([method Vehicle._spawn_chase_cops]).
const OFFICERS_PER_UNIT := 2
## Officers posted within this (m) of the running heist's site box are its
## guards ([method take_hunt_slot]).
const JOB_SITE_MARGIN := 10.0
## --- Heist alarms (0.14.29) ---
## A heist row with `police_on_breach` (the Midtown Bank) trips its alarm when
## a drill goes on a safe ([method Heists.server_safe_breached]): the crew
## round the site goes WANTED and, until the run ends, the job is no longer
## quiet ([method job_quiet]), so chase units come under the same job caps
## (spawn gap, car budget, officer cap; the site's own guards do not take a
## unit's room). While the crew is round the site ([constant ALARM_ROUTE_REACH])
## a unit pulls up at the kerb in front of the site's front door
## ([method alarm_kerb]: the street-level road spot with the shortest walk to
## [method HeistSite.police_entry]) instead of driving at the suspect
## ([method unit_point]); it spawns [constant ENTRY_SPAWN_NEAR] to
## [constant ENTRY_SPAWN_FAR] m from that kerb, and its officers walk up to the
## door and in. Nobody spawns inside. A crew member inside the alarmed site
## stays WANTED at full heat and never counts as holed up
## ([method _hold_alarm_heat]).
## Within this (m) of the alarmed site's boxes the crew draws units to its door.
const ALARM_ROUTE_REACH := 30.0
## Road spots this far (m, flat) from the kerb a unit may spawn on; the best
## sits nearest [constant ENTRY_SPAWN_IDEAL].
const ENTRY_SPAWN_NEAR := 18.0
const ENTRY_SPAWN_FAR := 50.0
const ENTRY_SPAWN_IDEAL := 30.0
## Road spots within this (m, flat) of the site's entry are kerb candidates.
const KERB_REACH := 45.0
## A road sample whose ground lies more than this (m) off the curve's own
## height is under or beside something raised (a plaza, a bridge): no kerb.
const KERB_LEVEL_SLACK := 1.0

## Heat levels ([method is_lethal]).
const LEVEL_ARREST := 1
const LEVEL_LETHAL := 2
## A hunting officer this close (m, flat; [constant CUFF_RISE] up or down)
## cuffs a player UNDER ARREST.
const CUFF_RANGE := 1.5
const CUFF_RISE := 1.2
## Seconds for the cuff meter to fill with an officer in range, and to drain
## from full once none is.
const CUFF_SECONDS := 3.0
const CUFF_DRAIN_SECONDS := 2.0
## A player in a car can be cuffed only once it is about stopped (m/s).
const CUFF_CAR_SPEED := 1.0
## Seconds a lethal crime with no heat yet ([method note_lethal]) waits for
## the heat it brings.
const LETHAL_NOTE_SECONDS := 30.0
## A shot fired this close (m) to a player's eyes is his ([method note_gunfire]).
const GUNFIRE_OWN_RANGE := 1.6

var _elapsed: float = 0.0
var _next_spawn_at: float = 0.0
var _heat: Dictionary = {}
var _unseen: Dictionary = {}
var _units: Array[Vehicle] = []
var _sync_clock: float = 0.0
var _sync_dirty: bool = false
var _graph_pts: PackedVector3Array = PackedVector3Array()
var _graph_adj: Array[PackedInt32Array] = []
var _graph_ready: bool = false
## Lookups over the graph, built with it: the points filed in a 14 m grid
## (cell -> indices) with its bounds, and the same nodes and links in an
## AStar3D for the route search. Uptown tripled the graph, and every cruiser
## replans up to three times a second: testing, sorting and searching every
## point in script cost 20-58 ms a plan.
var _graph_cells: Dictionary = {}
var _graph_cell_min := Vector2i.ZERO
var _graph_cell_max := Vector2i.ZERO
var _graph_astar: AStar3D = null
## [method _best_exit]'s last answer, shared by every cruiser after the same
## suspect: [dest, msec, node].
var _exit_memo: Array = []
const EXIT_MEMO_MSEC := 1000
const EXIT_MEMO_SLACK := 1.0
const _NO_POINTS: Array[int] = []
var _strays: Array[PoliceNpc] = []
## Server: peer id -> msec until which that player is stood down
## ([constant STAND_DOWN_GRACE]).
var _stood_down: Dictionary = {}
## Server: peer id -> where an officer last had him in sight.
var _last_seen_at: Dictionary = {}
## Server: peer id -> the spot the police search round while he is holed up
## indoors ([method search_spot]).
var _hiding: Dictionary = {}
## Every peer (replicated with the heat): peer id -> true while officers only
## search for him (out of sight past [member unseen_grace], or holed up).
var _searching: Dictionary = {}
## Server: peer id -> true once a down or a death stood the police down on
## him ([method _clear_dead_wanted]); cleared when he is up again.
var _down_cleared: Dictionary = {}
## Server: chase units the running job brought so far ([method job_car_budget]).
var _job_cars := 0
## Server: officers on the crew this tick (recounted every tick, plus places
## taken since; [method take_hunt_slot]).
var _job_hunters := 0
## Server: the running heist's [HeistSite] (null for missions and outside jobs).
var _job_site: HeistSite = null
## Server: officers hunting the crew this tick who are the running heist's own
## site guards ([method take_hunt_slot]); an alarmed site's units do not wait
## on them ([method _job_allows_unit]).
var _job_guards := 0
## Every peer (replicated with the heat): peer id -> [constant LEVEL_ARREST]
## or [constant LEVEL_LETHAL] for each player with heat.
var _level: Dictionary = {}
## Every peer (replicated): peer id -> 0..1 cuff meter ([method cuff_progress]).
var _cuff: Dictionary = {}
## Server: peer id -> msec of a lethal crime that brought no heat yet
## ([method note_lethal]).
var _lethal_note: Dictionary = {}
## Server: a crew member fired a shot while the running job ran
## ([method note_gunfire]; a blown heist is then WANTED, not UNDER ARREST).
var _job_gunfire := false


func _ready() -> void:
	add_to_group(GROUP)
	set_process(not Engine.is_editor_hint())
	_elapsed = tick_interval
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		_rpc_request_heat.rpc_id(1)


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or not enabled:
		return
	if WorldRuntime.current == null or not Net.is_server():
		return
	_warm_exit_points()
	_tick_heat(delta)
	_elapsed += delta
	if _elapsed < tick_interval:
		return
	_elapsed = 0.0
	_tick()


func is_after_local() -> bool:
	var local := UIManager.local_player as Player
	return local != null and is_player_wanted(local)


func is_player_wanted(player: Player) -> bool:
	return wanted_heat(player) > 0.02


func wanted_heat(player: Player) -> float:
	if player == null or not is_instance_valid(player) or _out_for_good(player):
		return 0.0
	return clampf(float(_heat.get(player.peer_id, 0.0)), 0.0, 1.0)


## Every peer: &"wanted" while officers are on [param player] (in sight or
## only just lost) after a lethal crime, &"arrest" (UNDER ARREST) for the same
## after a non-lethal one, &"investigating" while they only search for him
## (out of sight past [member unseen_grace], or holed up indoors), &"" when
## clear.
func wanted_status(player: Player) -> StringName:
	if not is_player_wanted(player):
		return &""
	if bool(_searching.get(player.peer_id, false)):
		return &"investigating"
	return &"wanted" if is_lethal(player) else &"arrest"


## Every peer: [param player]'s heat is WANTED ([constant LEVEL_LETHAL]): the
## police shoot. Server: also a lethal crime noted in the last
## [constant LETHAL_NOTE_SECONDS] that brought no heat yet. False (UNDER
## ARREST, or no heat) means officers walk up and cuff.
func is_lethal(player: Player) -> bool:
	if player == null or not is_instance_valid(player):
		return false
	var peer := player.peer_id
	if int(_level.get(peer, 0)) >= LEVEL_LETHAL:
		return true
	return _lethal_noted(peer)


func _lethal_noted(peer: int) -> bool:
	if not _lethal_note.has(peer):
		return false
	if Time.get_ticks_msec() - int(_lethal_note[peer]) <= int(LETHAL_NOTE_SECONDS * 1000.0):
		return true
	_lethal_note.erase(peer)
	return false


## Every peer: 0..1 cuff meter on [param player] (UNDER ARREST, an officer
## within [constant CUFF_RANGE]).
func cuff_progress(player: Player) -> float:
	if player == null or not is_instance_valid(player):
		return 0.0
	return clampf(float(_cuff.get(player.peer_id, 0.0)), 0.0, 1.0)


## Server: the spot officers search round while [param player] is holed up
## indoors, or [constant Vector3.INF] when they know where he is.
func search_spot(player: Player) -> Vector3:
	if player == null or not is_instance_valid(player):
		return Vector3.INF
	var at: Variant = _hiding.get(player.peer_id)
	return at if at is Vector3 else Vector3.INF


## Server: where the police head for [param player]: the search spot while he
## is holed up ([method search_spot]), else where he is.
func chase_point(player: Player) -> Vector3:
	var at := search_spot(player)
	if at != Vector3.INF or player == null or not is_instance_valid(player):
		return at
	return player.global_position


## Server: [param player] gave himself away while holed up (a shot heard): the
## police know where he is again.
func reveal(player: Player) -> void:
	if player == null or not _hiding.erase(player.peer_id):
		return
	_last_seen_at[player.peer_id] = player.global_position
	_unseen[player.peer_id] = 0.0
	_set_searching(player.peer_id, false)


## True when [param at] (feet) is indoors: a [BuildingInterior] hollow (flats,
## shops, garages, the crib) or an [ApartmentZone].
static func indoors_at(at: Vector3, tree: SceneTree) -> bool:
	if tree == null:
		return false
	if BuildingInterior.around(at + Vector3.UP * 0.5, tree) != null:
		return true
	for node: Node in tree.get_nodes_in_group(ApartmentZone.GROUP):
		var zone := node as ApartmentZone
		if zone != null and zone.contains_point(at + Vector3.UP * 0.9):
			return true
	return false


## Marks [param player] WANTED (a lethal crime: the police shoot) so cruisers
## spawn and nearby cops join in. Sight resets the meter to full; [param
## linger] is unused (kept for callers). Non-lethal crimes use
## [method mark_arrest].
func mark_wanted(player: Player, _linger: float = -1.0) -> void:
	mark_crime(player, true)


## Marks [param player] UNDER ARREST (a non-lethal crime): the same heat and
## chase, but officers walk up and cuff instead of shooting. A player already
## WANTED stays WANTED.
func mark_arrest(player: Player) -> void:
	mark_crime(player, false)


## Server: heat on [param player] at WANTED ([param lethal]) or UNDER ARREST.
func mark_crime(player: Player, lethal: bool) -> void:
	if player == null or not is_instance_valid(player) or player.is_dead():
		return
	# Defending a raided flat: the neighbours' calls bring nobody.
	if police_held() and Turf.raid_hides_report(player.global_position):
		return
	_spike_wanted(player, lethal)


## Server: [param player] did something lethal (shot near or at an officer,
## hurt one, a killing seen) that brings no heat by itself: an UNDER ARREST
## player goes WANTED at once, anyone else comes in at WANTED when the heat
## does (within [constant LETHAL_NOTE_SECONDS]).
func note_lethal(player: Player) -> void:
	if player == null or not is_instance_valid(player) or player.is_dead():
		return
	var peer := player.peer_id
	_lethal_note[peer] = Time.get_ticks_msec()
	if _heat.has(peer) and int(_level.get(peer, 0)) < LEVEL_LETHAL:
		_level[peer] = LEVEL_LETHAL
		_cuff.erase(peer)
		_stood_down.erase(peer)
		_sync_dirty = true
		_push_heat()


## Server, from [method WorldRuntime.report_combat]: a gunshot or blast at
## [param origin]. A player whose eyes are within [constant GUNFIRE_OWN_RANGE]
## fired it: during a job the crew went loud ([method job_gunfire]).
func note_gunfire(origin: Vector3, kind: StringName) -> void:
	if kind != &"gun" and kind != &"shotgun":
		return
	if not job_running() or _job_gunfire or not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		if (player.global_position + Vector3.UP * 1.4).distance_to(origin) <= GUNFIRE_OWN_RANGE:
			_job_gunfire = true
			return


## Server: a crew member has fired during the running job ([method note_gunfire]).
func job_gunfire() -> bool:
	return job_running() and _job_gunfire


## Server: WANTED and INVESTIGATING drop for every player at once (a heist or
## mission over, won or lost, [method Heists.stand_down_police]), every
## officer after any of them stands down ([method stand_down_on]), witnesses
## hang up on 911 calls about them ([method drop_reports]), and the police
## leave them be for [constant STAND_DOWN_GRACE] s. Cops fighting gang crews
## keep at it. Clients get the empty meter at once.
func clear_all_wanted() -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		return
	_heat.clear()
	_unseen.clear()
	_hiding.clear()
	_searching.clear()
	_last_seen_at.clear()
	_level.clear()
	_cuff.clear()
	_lethal_note.clear()
	_sync_dirty = false
	_push_heat()
	if not is_inside_tree():
		return
	var until := Time.get_ticks_msec() + int(STAND_DOWN_GRACE * 1000.0)
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null:
			continue
		_stood_down[player.peer_id] = until
		stand_down_on(player)
		drop_reports(player)


## Server: [param player] alone is off the hook: their heat goes, every
## officer on them stands down ([method stand_down_on]) and no witness call
## about them lands ([method drop_reports]). Crewmates keep theirs.
func clear_wanted(player: Player) -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		return
	if player == null:
		return
	_lethal_note.erase(player.peer_id)
	if _heat.erase(player.peer_id):
		_forget(player.peer_id)
		_push_heat()
	stand_down_on(player)
	drop_reports(player)


## Server: [param player]'s WANTED is gone (cleared, drained, the job done):
## every officer after them lets go the way a hunt ends on its own. On-foot
## officers drop the suspect, the eye meter and the fight (a cruiser's crew
## walks back and boards), a cruiser still driving at them goes back on
## patrol or waits for its crew, and a hangout forgets the alert it would
## hand every new member. Officers on anyone else keep their target. A chase
## unit its officers still drive turns onto the next player who is still
## WANTED ([method _best_wanted_player]) instead of idling in the road.
func stand_down_on(player: Player) -> void:
	if player == null or not is_inside_tree():
		return
	var next := _best_wanted_player(player)
	for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop == null or cop.health <= 0.0 or not is_instance_valid(cop._suspect) \
				or cop._suspect != player:
			continue
		var seated := cop._seated
		cop._reset_hunt()
		if seated:
			cop._boarding = false
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car == null:
			continue
		if next != null and car.cop_driven() and not car.is_wrecked() \
				and is_instance_valid(car._wanted_target) and car._wanted_target == player:
			car.begin_wanted_chase(next)
			continue
		car.stand_down_chase(player)
	for node: Node in get_tree().get_nodes_in_group(NpcGroupPoint.GROUP):
		var point := node as NpcGroupPoint
		if point != null:
			point.forget_alert(player)


## Server: nothing a witness saw of [param player] before now reaches the
## police: every 911 call about them still dialling hangs up and every
## suspicion eye on them empties ([method Npc.drop_police_report]). Only
## [method clear_all_wanted] and [method clear_wanted]; heat that drains on
## its own leaves a fresh call alone.
func drop_reports(player: Player) -> void:
	if player == null or not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc != null:
			npc.drop_police_report(player.peer_id)


## Server: true for a while after a stand-down ([constant STAND_DOWN_GRACE]):
## officers do not take [param player] up again unless they bring new heat.
func is_stood_down(player: Player) -> bool:
	if player == null or _stood_down.is_empty():
		return false
	var until := int(_stood_down.get(player.peer_id, 0))
	if until <= 0:
		return false
	if Time.get_ticks_msec() >= until:
		_stood_down.erase(player.peer_id)
		return false
	return true


## Server: the grace after a stand-down ends now (smoke sections).
func end_stand_down(player: Player) -> void:
	if player != null:
		_stood_down.erase(player.peer_id)


func _exit_tree() -> void:
	PedestrianPath.hold_patrols = false


## Server, one graph node a tick while any is missing: its navmesh point
## ([method NpcNav.closest_point_cached], one polygon scan each, about 0.8 ms)
## is looked up ahead, so a plan does not pay six of them. A new navmesh
## empties that cache and the round starts again.
var _warm_at := 0
var _warm_left := 0

func _warm_exit_points() -> void:
	var n := _graph_pts.size()
	if n == 0 or not NpcNav.is_ready():
		return
	if NpcNav._closest_cache.is_empty():
		_warm_left = n
	if _warm_left <= 0:
		return
	_warm_left -= 1
	_warm_at = (_warm_at + 1) % n
	NpcNav.closest_point_cached(_graph_pts[_warm_at])


func _tick() -> void:
	# The road graph is built while the session settles (the navmesh is up,
	# so the world's colliders are), not in the frame the first cruiser plans.
	if not _graph_ready and NpcNav.is_ready() and multiplayer.is_server():
		_ensure_graph()
		_warm_left = _graph_pts.size()
	_prune_units()
	_refresh_job()
	_hold_alarm_heat()
	_refresh_wanted()
	_clear_dead_wanted()
	_update_hiding()
	_recruit_nearby()
	_clear_strays()
	var now := Time.get_ticks_msec() * 0.001
	if now < _next_spawn_at:
		return
	if _units.size() >= max_units:
		return
	if not _job_allows_unit():
		return
	var target := _best_wanted_player()
	if target == null:
		return
	if not _spawn_unit(target):
		_next_spawn_at = now + 2.2
		return
	_next_spawn_at = now + spawn_cooldown
	if job_running():
		_job_cars += 1
		_job_hunters += OFFICERS_PER_UNIT
		_next_spawn_at = now + maxf(spawn_cooldown, JOB_SPAWN_GAP)


## A heist or mission is running ([method Heists.is_running]): no patrol pair
## or police traffic spawns, and the crew's hunters are capped.
static func job_running() -> bool:
	return Heists != null and Heists.is_running()


## A heist or mission runs with time left on its clock: no chase unit comes
## and no officer is pulled onto the crew.
## A heist whose alarm went off ([method Heists.alarm_raised]) is not quiet.
static func job_quiet() -> bool:
	return job_running() and not Heists.timed_out() and not Heists.alarm_raised()


## Server: a Harbour Boys flat raid runs and no heist or mission does
## ([method Turf.raid_holds_police]): no police spawn until it is over.
static func police_held() -> bool:
	return not job_running() and Turf != null and Turf.raid_holds_police()


## Players in the session (the crew of any job), at least 1.
func _crew_size() -> int:
	if not is_inside_tree():
		return 1
	return maxi(1, get_tree().get_nodes_in_group(&"player").size())


## Officers that may hunt the crew at once during a job.
func job_cop_cap() -> int:
	return mini(JOB_COPS_BASE + JOB_COPS_PER_PLAYER * _crew_size(), JOB_COPS_MAX)


## Chase units one job may bring in all.
func job_car_budget() -> int:
	return mini(JOB_CARS_BASE + JOB_CARS_PER_EXTRA_PLAYER * (_crew_size() - 1), JOB_CARS_MAX)


## Server: chase units the running job has brought so far.
func job_cars() -> int:
	return _job_cars


## Server: officers hunting the crew now (a chase unit still driving in
## counts its [constant OFFICERS_PER_UNIT]).
func job_hunters() -> int:
	return _job_hunters


## Server, every tick: patrol waves held while a job runs; the job's tallies
## start over once it ends, else the crew's hunters are counted again.
func _refresh_job() -> void:
	var running := job_running()
	PedestrianPath.hold_patrols = running or police_held()
	if not running:
		_job_cars = 0
		_job_hunters = 0
		_job_guards = 0
		_job_site = null
		_job_gunfire = false
		return
	var site_id := Heists._heist_site_id()
	if site_id == &"" or not is_inside_tree():
		_job_site = null
	elif _job_site == null or not is_instance_valid(_job_site) or _job_site.site_id != site_id:
		_job_site = HeistSite.find(site_id, get_tree())
	_job_hunters = _count_job_hunters()


func _count_job_hunters() -> int:
	_job_guards = 0
	if not is_inside_tree():
		return 0
	var n := 0
	for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop != null and cop.health > 0.0 and cop._aggro and is_instance_valid(cop._suspect) \
				and cop._suspect is Player:
			n += 1
			if _is_site_guard(cop):
				_job_guards += 1
	for car: Vehicle in _units:
		if car._wanted_chase and not car._wanted_deployed:
			n += OFFICERS_PER_UNIT
	return n


## Server: room for one more officer on the crew. Always outside a job.
func has_hunt_room() -> bool:
	return not job_running() or _job_hunters < job_cop_cap()


## Server: [param cop] wants to start a hunt on a player. Outside a job always
## yes; during one only while fewer than [method job_cop_cap] officers are on
## the crew, and then his place is counted at once. The officers of this
## director's own chase units were counted when the unit came.
func take_hunt_slot(cop: PoliceNpc) -> bool:
	if not job_running():
		return true
	if cop != null and cop.chase_car != null and _units.has(cop.chase_car):
		return true
	# Guards posted at the heist's own site (Midtown Bank) are the job's
	# defence, not the chase: they always answer it (still counted).
	if _is_site_guard(cop):
		return true
	if _job_hunters >= job_cop_cap():
		return false
	_job_hunters += 1
	return true


## Server: the alarmed heist's kerb ([method alarm_kerb]) and its site.
var _kerb_site: HeistSite = null
var _kerb_at := Vector3.INF


## Server: [param cop] is posted at the running heist's own site (within
## [constant JOB_SITE_MARGIN] of its boxes): the Midtown Bank's guards. A
## chase unit's officer who got out at the kerb there is not one (he has no
## post: [member Npc.hangout_point]).
func _is_site_guard(cop: PoliceNpc) -> bool:
	return cop != null and _job_site != null and is_instance_valid(_job_site) \
			and is_instance_valid(cop.hangout_point) \
			and _job_site.contains_point(cop.home_position, JOB_SITE_MARGIN)


## Server: the running heist's [HeistSite] while its alarm rings
## ([method Heists.alarm_raised]), else null.
func alarm_site() -> HeistSite:
	if Heists == null or not Heists.alarm_raised() or not is_inside_tree():
		return null
	var site_id := Heists._heist_site_id()
	if _job_site == null or not is_instance_valid(_job_site) or _job_site.site_id != site_id:
		_job_site = HeistSite.find(site_id, get_tree())
	return _job_site


## Server: [param player] stands inside the alarmed site's boxes (or in its
## doorway, [constant HeistSite.LOCK_MARGIN]).
func in_alarm_site(player: Player) -> bool:
	var site := alarm_site()
	return site != null and player != null and is_instance_valid(player) \
			and site.contains_point(player.global_position + Vector3.UP * 0.9, HeistSite.LOCK_MARGIN)


## Server: [param player] is in or round the alarmed site
## ([constant ALARM_ROUTE_REACH]): units come to its door ([method _pick_spawn]).
func _near_alarm_site(player: Player) -> bool:
	var site := alarm_site()
	return site != null and player != null and is_instance_valid(player) \
			and site.contains_point(player.global_position, ALARM_ROUTE_REACH)


## Server, every tick while a heist's alarm rings: every standing crew member
## inside the site is WANTED at full heat. The alarm tells the police where the
## crew is, so nobody inside holes up, goes INVESTIGATING or drains away; one
## who walks in after the breach is marked too. Outside the usual rules hold.
func _hold_alarm_heat() -> void:
	if alarm_site() == null:
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead() or not in_alarm_site(player):
			continue
		var peer := player.peer_id
		if not is_player_wanted(player) or not is_lethal(player):
			mark_crime(player, true)
			continue
		_heat[peer] = 1.0
		_unseen[peer] = 0.0
		_hiding.erase(peer)
		_last_seen_at[peer] = player.global_position
		if bool(_searching.get(peer, false)):
			_set_searching(peer, false)


## Server: where a chase unit drives for [param player]: the kerb in front of
## the alarmed site's door while he is inside it ([method alarm_kerb]; its
## officers walk in from there), else [method chase_point].
func unit_point(player: Player) -> Vector3:
	if in_alarm_site(player):
		return alarm_kerb(alarm_site())
	return chase_point(player)


## Server: where units called by [param site]'s alarm pull up: of the road
## spots (traffic paths sampled every 3 m, at street level, within
## [constant KERB_REACH] m flat of [method HeistSite.police_entry]), the one
## with the shortest walk to it on the navmesh (straight line until the
## navmesh is up). A car cannot climb to a door up on a plaza or steps; its
## officers walk the rest. The entry itself when no road is near. Cached.
func alarm_kerb(site: HeistSite) -> Vector3:
	if site == null or not is_instance_valid(site) or not is_inside_tree():
		return Vector3.INF
	if site == _kerb_site and _kerb_at != Vector3.INF:
		return _kerb_at
	var entry := site.police_entry()
	var near: Array[Dictionary] = []
	for node: Node in get_tree().get_nodes_in_group(MavsTrafficPath.GROUP):
		var path := node as MavsTrafficPath
		if path == null or path.curve == null:
			continue
		var span := path.length()
		var t := 0.0
		while t <= span:
			var at := path.sample_offset(t)
			t += 3.0
			var flat := Vector2(at.x - entry.x, at.z - entry.z).length()
			if flat > KERB_REACH:
				continue
			var ground := _snap_road(at)
			if ground == Vector3.ZERO or absf(ground.y - 0.42 - at.y) > KERB_LEVEL_SLACK \
					or site.contains_point(ground, 2.0):
				continue
			near.append({"flat": flat, "at": ground})
	if near.is_empty():
		return entry
	near.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["flat"]) < float(b["flat"]))
	var best := entry
	var best_walk := INF
	var door := NpcNav.closest_point(entry) if NpcNav.is_ready() else entry
	for i in mini(near.size(), 12):
		var at: Vector3 = near[i]["at"]
		var walk := float(near[i]["flat"]) * 1.6 + 6.0
		if NpcNav.is_ready():
			var foot := NpcNav.find_path(NpcNav.closest_point(at), door)
			if NpcNav.reaches(foot, door):
				walk = NpcNav.path_length(foot)
		if walk < best_walk:
			best_walk = walk
			best = at
	# Only a navmesh answer is worth keeping.
	if NpcNav.is_ready():
		_kerb_site = site
		_kerb_at = best
	return best


## Server: an officer may be sent at a WANTED crew member who did not catch
## his own eye (nearby cops pulled in, a patrol cruiser breaking off): never
## before a job's clock runs out, then only under the job cap.
func may_pull_in() -> bool:
	if job_quiet() or police_held():
		return false
	return has_hunt_room()


func _job_allows_unit() -> bool:
	if police_held():
		return false
	if not job_running():
		return true
	if job_quiet() or _job_cars >= job_car_budget():
		return false
	var on_crew := _job_hunters
	# An alarmed site's guards fight in there anyway: the police still come.
	if alarm_site() != null:
		on_crew -= _job_guards
	return on_crew + OFFICERS_PER_UNIT <= job_cop_cap()


## [param lethal]: WANTED; else UNDER ARREST unless already WANTED or a
## lethal crime is noted ([method note_lethal]).
func _spike_wanted(player: Player, lethal: bool = false) -> void:
	if player == null or not is_instance_valid(player) or player.is_dead():
		return
	var peer := player.peer_id
	_stood_down.erase(peer)
	var first := float(_heat.get(peer, 0.0)) <= 0.02
	var level := LEVEL_LETHAL if lethal or _lethal_noted(peer) else LEVEL_ARREST
	if level > int(_level.get(peer, 0)):
		_level[peer] = level
		if level >= LEVEL_LETHAL:
			_cuff.erase(peer)
		if not first:
			_sync_dirty = true
			_push_heat()
	_heat[peer] = 1.0
	_unseen[peer] = 0.0
	# New heat (a crime, a sighting) is a fresh lead: no longer holed up.
	_hiding.erase(peer)
	_last_seen_at[peer] = player.global_position
	_set_searching(peer, false)
	_sync_dirty = true
	if first:
		var now := Time.get_ticks_msec() * 0.001
		if _next_spawn_at <= now:
			_next_spawn_at = now + spawn_delay
		_push_heat()


func _tick_heat(delta: float) -> void:
	if not is_inside_tree() or _heat.is_empty():
		_flush_heat_sync(delta)
		return
	var drop: Array[int] = []
	for peer_v: Variant in _heat.keys():
		var peer := int(peer_v)
		var player := _find_player(peer)
		if player == null:
			drop.append(peer)
			continue
		if _tick_cuff(player, delta):
			drop.append(peer)
			continue
		if _any_cop_sees(player):
			var was_hiding := float(_unseen.get(peer, 0.0)) > 0.05 \
				or float(_heat.get(peer, 0.0)) < 0.999 or bool(_searching.get(peer, false))
			_heat[peer] = 1.0
			_unseen[peer] = 0.0
			_hiding.erase(peer)
			_searching[peer] = false
			_last_seen_at[peer] = player.global_position
			if was_hiding:
				_push_heat()
			continue
		var hidden := float(_unseen.get(peer, 0.0)) + delta
		_unseen[peer] = hidden
		_set_searching(peer, _hiding.has(peer) or hidden >= unseen_grace)
		if hidden < unseen_grace:
			continue
		var next := float(_heat.get(peer, 0.0)) - delta / maxf(drain_seconds, 0.1)
		_heat[peer] = next
		_sync_dirty = true
		if next <= 0.02:
			drop.append(peer)
	for peer: int in drop:
		_heat.erase(peer)
		_forget(peer)
		_sync_dirty = true
		# Drained away: whoever is still on them lets go too.
		stand_down_on(_find_player(peer))
	_flush_heat_sync(delta)


## Server, every frame for a player with heat: the cuff meter fills while an
## officer hunting him stands within [constant CUFF_RANGE] (UNDER ARREST
## only; in a car only once it is about stopped) and drains otherwise. Full:
## he is BUSTED ([method _bust]); true when that took him.
func _tick_cuff(player: Player, delta: float) -> bool:
	var peer := player.peer_id
	var was := float(_cuff.get(peer, 0.0))
	var next := was
	if not is_lethal(player) and cuffing_cop(player) != null:
		next = minf(1.0, was + delta / maxf(CUFF_SECONDS, 0.05))
	elif was > 0.0:
		next = maxf(0.0, was - delta / maxf(CUFF_DRAIN_SECONDS, 0.05))
	else:
		return false
	if next <= 0.0:
		_cuff.erase(peer)
	else:
		_cuff[peer] = next
	_sync_dirty = true
	if next < 1.0:
		return false
	_cuff.erase(peer)
	return _bust(player)


## Server: a living officer on foot hunting [param player] within
## [constant CUFF_RANGE], or null. Nobody cuffs a player who is down, or in a
## car still moving faster than [constant CUFF_CAR_SPEED].
func cuffing_cop(player: Player) -> PoliceNpc:
	if player == null or not is_inside_tree() or player.is_dead():
		return null
	var car := player.current_vehicle()
	if car != null and car.linear_velocity.length() > CUFF_CAR_SPEED:
		return null
	var at := player.global_position
	for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop == null or cop.health <= 0.0 or cop._seated or cop._ragdolling:
			continue
		if not cop.is_hunting(player):
			continue
		var gap := cop.global_position - at
		if absf(gap.y) > CUFF_RISE:
			continue
		gap.y = 0.0
		if gap.length() <= CUFF_RANGE:
			return cop
	return null


## Server: the cuffs are on. [param player] is arrested (BUSTED card, hands
## up, what the difficulty says is taken, the usual respawn); every peer is
## told. The down clears his heat on the next tick ([method _clear_dead_wanted]).
func _bust(player: Player) -> bool:
	if not player.server_arrest(true):
		return false
	_lethal_note.erase(player.peer_id)
	if multiplayer.multiplayer_peer != null:
		_rpc_busted.rpc(player.peer_id, player.display_name)
	else:
		_rpc_busted(player.peer_id, player.display_name)
	return true


## Every peer but the one arrested: a line that [param who] was busted.
@rpc("authority", "call_local", "reliable")
func _rpc_busted(peer: int, who: String) -> void:
	var local := UIManager.local_player as Player
	if local == null or local.peer_id == peer:
		return
	# TRANSLATORS: toast to the other players when the police arrest a crewmate; %s is their name.
	UIManager.toast(tr("%s got busted.") % who, UIManager.ToastKind.WARN)


func _set_searching(peer: int, on: bool) -> void:
	if bool(_searching.get(peer, false)) == on:
		return
	_searching[peer] = on
	_sync_dirty = true


## Server: drops the per-player chase state that goes with the heat.
func _forget(peer: int) -> void:
	_unseen.erase(peer)
	_hiding.erase(peer)
	_searching.erase(peer)
	_last_seen_at.erase(peer)
	_level.erase(peer)
	_cuff.erase(peer)


## Server: a wanted player indoors, unseen for [constant HIDE_AFTER] s with no
## officer within [constant HIDE_NEAR_RANGE], goes to ground: the search
## starts round where he was last seen ([method search_spot]). Holed up he
## stays, in or out, until a cop sees him, new heat, or the meter drains.
func _update_hiding() -> void:
	if not is_inside_tree():
		return
	for peer_v: Variant in _heat.keys():
		var peer := int(peer_v)
		if _hiding.has(peer) or float(_unseen.get(peer, 0.0)) < HIDE_AFTER:
			continue
		var player := _find_player(peer)
		if player == null or not indoors_at(player.global_position, get_tree()):
			continue
		# The alarm gives the crew away: no hiding in the site it rings in.
		if in_alarm_site(player):
			continue
		if _cop_near(player.global_position, HIDE_NEAR_RANGE):
			continue
		var lead: Variant = _last_seen_at.get(peer)
		var at := player.global_position
		if lead is Vector3 and (lead as Vector3).distance_to(at) <= LEAD_RANGE:
			at = lead
		_hiding[peer] = at
		_set_searching(peer, true)


## A living officer (on foot or in his car) within [param radius] m of [param at].
func _cop_near(at: Vector3, radius: float) -> bool:
	for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop != null and cop.health > 0.0 and cop.global_position.distance_to(at) <= radius:
			return true
	return false


func _any_cop_sees(player: Player) -> bool:
	if player == null or not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop == null or cop.health <= 0.0:
			continue
		if _cop_sees_for_wanted(cop, player):
			return true
	return false


func _cop_sees_for_wanted(cop: PoliceNpc, player: Player) -> bool:
	return cop.sees_player(player)


func _flush_heat_sync(delta: float) -> void:
	_sync_clock += delta
	if not _sync_dirty:
		return
	if _sync_clock < 0.2 and not _heat.is_empty():
		return
	_sync_clock = 0.0
	_sync_dirty = false
	_push_heat()


func _push_heat() -> void:
	if multiplayer.multiplayer_peer == null:
		return
	_sync_heat.rpc(_pack_heat())


## Rows of [peer, heat, searching, level, cuff] ([method wanted_status],
## [method is_lethal], [method cuff_progress]).
func _pack_heat() -> Array:
	var out: Array = []
	for peer_v: Variant in _heat.keys():
		out.append([int(peer_v), float(_heat[peer_v]), bool(_searching.get(peer_v, false)),
			int(_level.get(peer_v, LEVEL_ARREST)), float(_cuff.get(peer_v, 0.0))])
	return out


func _apply_heat(rows: Array) -> void:
	_heat.clear()
	_unseen.clear()
	_searching.clear()
	_level.clear()
	_cuff.clear()
	for row: Variant in rows:
		if typeof(row) != TYPE_ARRAY or (row as Array).size() < 2:
			continue
		var r := row as Array
		var peer := int(r[0])
		var amount := clampf(float(r[1]), 0.0, 1.0)
		if amount <= 0.02:
			continue
		_heat[peer] = amount
		_unseen[peer] = 0.0
		_searching[peer] = r.size() > 2 and bool(r[2])
		_level[peer] = int(r[3]) if r.size() > 3 else LEVEL_LETHAL
		if r.size() > 4 and float(r[4]) > 0.0:
			_cuff[peer] = clampf(float(r[4]), 0.0, 1.0)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_heat() -> void:
	if not multiplayer.is_server():
		return
	_sync_heat.rpc_id(multiplayer.get_remote_sender_id(), _pack_heat())


@rpc("authority", "call_local", "reliable")
func _sync_heat(rows: Array) -> void:
	if multiplayer.multiplayer_peer != null and multiplayer.is_server():
		return
	_apply_heat(rows)


func _refresh_wanted() -> void:
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop == null:
			continue
		# _suspect can outlive its player (a peer left or a test freed it).
		if not is_instance_valid(cop._suspect):
			continue
		var player := cop._suspect as Player
		if player == null or player.is_dead():
			continue
		# A cop still filling the eye meter is only suspicious, not after you.
		if not cop.is_hunting(player):
			continue
		if _cop_sees_for_wanted(cop, player):
			_spike_wanted(player)


## Server: a player who goes down or dies is off the hook ([method
## _out_for_good]). The first tick he is down his heat goes and every officer,
## cruiser and hangout on him stands down, and no witness call about him lands
## ([method clear_wanted]); clients get the empty meter at once, so his HUD
## WANTED card and the chase music drop. While he stays down, and for
## [constant STAND_DOWN_GRACE] s after a revive, officers do not take him up
## again on their own (a gun still in hand); new heat ends that at once.
## Crewmates still standing keep their own heat.
func _clear_dead_wanted() -> void:
	if not is_inside_tree():
		return
	var until := Time.get_ticks_msec() + int(STAND_DOWN_GRACE * 1000.0)
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null:
			continue
		var peer := player.peer_id
		if not _out_for_good(player):
			_down_cleared.erase(peer)
			continue
		_stood_down[peer] = until
		_lethal_note.erase(peer)
		if _down_cleared.has(peer) and not _heat.has(peer):
			continue
		_down_cleared[peer] = true
		if _heat.erase(peer):
			_forget(peer)
			_push_heat()
		stand_down_on(player)
		drop_reports(player)


func _recruit_nearby() -> void:
	if not is_inside_tree():
		return
	# A job: nobody is pulled in before its clock runs out; after, the cap
	# holds ([method take_hunt_slot] in [method PoliceNpc.join_chase]).
	if job_quiet() or police_held():
		return
	for peer_v: Variant in _heat.keys():
		if float(_heat[peer_v]) <= 0.02:
			continue
		var player := _find_player(int(peer_v))
		if player == null:
			continue
		# Holed up: officers round the search spot join in, not round him.
		var at := chase_point(player)
		for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
			var cop := node as PoliceNpc
			if cop == null or cop.health <= 0.0 or cop._aggro:
				continue
			if _cop_in_cull_range(cop, at):
				cop.join_chase(player)


func _cop_in_cull_range(cop: PoliceNpc, at: Vector3) -> bool:
	var radius := float(cop.get("_cull_range"))
	if radius <= 0.1:
		radius = 28.0
	var a := cop.global_position
	var b := at
	a.y = 0.0
	b.y = 0.0
	return a.distance_to(b) <= radius


## The standing player with the most heat, [param skip] aside, or null.
func _best_wanted_player(skip: Player = null) -> Player:
	var best: Player = null
	var best_heat := 0.0
	for peer_v: Variant in _heat.keys():
		var amount := float(_heat[peer_v])
		if amount <= 0.02:
			continue
		var player := _find_player(int(peer_v))
		if player == null or player == skip:
			continue
		if amount >= best_heat:
			best_heat = amount
			best = player
	return best


## The standing player of [param peer] (not dead or downed), or null.
func _find_player(peer: int) -> Player:
	var player := NetUtil.player_for_peer(peer)
	return player if player != null and not player.is_dead() else null


## Dead or downed (in a heist or out of one, [method Player.is_dead]): WANTED
## goes for that player. A revive starts clean ([method _clear_dead_wanted]).
static func _out_for_good(player: Player) -> bool:
	return player.is_dead()


func _spawn_unit(player: Player) -> bool:
	var spot := _pick_spawn(player)
	if spot.is_empty():
		return false
	var car := WorldRuntime.spawn_saved_vehicle(CAR_SCENE, spot["pos"],
		float(spot["yaw"]), -1, {"unlocked": false}) as Vehicle
	if car == null:
		return false
	if car.has_method("begin_wanted_chase"):
		car.call("begin_wanted_chase", player)
	_units.append(car)
	car.tree_exited.connect(_on_unit_exited.bind(car), CONNECT_ONE_SHOT)
	return true


func _on_unit_exited(car: Vehicle) -> void:
	_units.erase(car)


func _prune_units() -> void:
	var keep: Array[Vehicle] = []
	for car: Vehicle in _units:
		if car != null and is_instance_valid(car):
			keep.append(car)
	_units = keep


## Server: [param cop] lost its cruiser (a player drove off in it, or its
## crew was put out idle). It keeps any hunt it is on; afterwards, out of
## every player's range, it leaves through the spawner.
func adopt_stray(cop: PoliceNpc) -> void:
	if cop != null and is_instance_valid(cop) and not _strays.has(cop):
		_strays.append(cop)


func _clear_strays() -> void:
	if _strays.is_empty():
		return
	var keep: Array[PoliceNpc] = []
	for cop: PoliceNpc in _strays:
		if cop == null or not is_instance_valid(cop) or cop.is_queued_for_deletion():
			continue
		# A body is the body clear's; a cop that found a car again is its car's.
		if cop.health <= 0.0 or (cop.chase_car != null and is_instance_valid(cop.chase_car)):
			continue
		if cop._aggro or PlayerViews.nearest_distance(get_tree(), cop.global_position) <= STRAY_CLEAR_RANGE:
			keep.append(cop)
			continue
		cop.queue_free()
	_strays = keep


## Officers waiting to leave (smoke, tools).
func stray_count() -> int:
	return _strays.size()


func _pick_spawn(player: Player) -> Dictionary:
	if player == null:
		return {}
	# An alarmed heist site: the unit comes round the corner to the kerb in
	# front of its door.
	if _near_alarm_site(player):
		var spot := pick_spawn_at(alarm_kerb(alarm_site()), [],
			Vector3(ENTRY_SPAWN_NEAR, ENTRY_SPAWN_FAR, ENTRY_SPAWN_IDEAL))
		if not spot.is_empty():
			return spot
	return pick_spawn_at(chase_point(player))


## Road spot about a block from [param dest] with a drivable route to it.
## {pos, yaw}, or empty. Shared with the Harbour Boys HQ raid. [param band]
## (near, far, ideal m; zero = [member spawn_near] / [member spawn_far]) keeps
## only spots that far from [param dest], sampled every few metres.
func pick_spawn_at(dest: Vector3, skip: Array = [], band: Vector3 = Vector3.ZERO) -> Dictionary:
	if not is_inside_tree():
		return {}
	var candidates: Array[Dictionary] = []
	for node: Node in get_tree().get_nodes_in_group(MavsTrafficPath.GROUP):
		var path := node as MavsTrafficPath
		if path == null or path.curve == null:
			continue
		var span := path.length()
		if span < 8.0:
			continue
		var step := maxf(span / 18.0, 6.0) if band == Vector3.ZERO else 3.0
		var t := 0.0
		while t <= span:
			var at := path.sample_offset(minf(t, span))
			var score := _score_spawn(dest, at) if band == Vector3.ZERO else _score_band(dest, at, band)
			if score < INF:
				candidates.append({
					"score": score,
					"at": at,
					"path": path,
					"offset": minf(t, span),
				})
			t += step
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["score"]) < float(b["score"]))
	# Best-scored spot that has a road route to the suspect. A cruiser that
	# spawns on a disconnected stretch would only ever nose a fence.
	var fallback := {}
	var routed := 0
	for cand: Dictionary in candidates:
		var snapped := _snap_road(cand["at"])
		if snapped == Vector3.ZERO or not _spawn_clear(snapped):
			continue
		var too_close := false
		for other: Variant in skip:
			if other is Vector3 and (other as Vector3).distance_to(snapped) < 9.0:
				too_close = true
				break
		if too_close:
			continue
		var spot := {
			"pos": snapped,
			"yaw": _path_face_yaw(cand["path"], float(cand["offset"]), dest),
		}
		if fallback.is_empty():
			fallback = spot
		if routed >= 8:
			break
		routed += 1
		if route_exists(snapped, dest):
			return spot
	return fallback


func _score_spawn(dest: Vector3, at: Vector3) -> float:
	var flat := Vector3(at.x, dest.y, at.z)
	var dist := dest.distance_to(flat)
	if dist < spawn_near:
		return INF
	if dist > spawn_far:
		return 80.0 + dist
	return absf(dist - 56.0)


## [method pick_spawn_at] with a [param band] (near, far, ideal): spots
## outside near..far (flat) are out; 6 m or more above or below [param dest]
## (a road over or under) too.
func _score_band(dest: Vector3, at: Vector3, band: Vector3) -> float:
	if absf(at.y - dest.y) > 6.0:
		return INF
	var dist := Vector2(at.x - dest.x, at.z - dest.z).length()
	if dist < band.x or dist > band.y:
		return INF
	return absf(dist - band.z)


func _path_face_yaw(path: MavsTrafficPath, offset: float, dest: Vector3) -> float:
	var tangent := path.tangent_at(offset)
	var to_dest := dest - path.sample_offset(offset)
	to_dest.y = 0.0
	if tangent.length_squared() < 0.01:
		return _face_yaw(path.sample_offset(offset), dest)
	if to_dest.length_squared() > 0.01 and tangent.dot(to_dest) < 0.0:
		tangent = -tangent
	return atan2(tangent.x, tangent.z)


func _face_yaw(from: Vector3, to: Vector3) -> float:
	var delta := to - from
	delta.y = 0.0
	if delta.length_squared() < 0.01:
		return 0.0
	return atan2(delta.x, delta.z)


## The drivable surface under [param at] (a ray from [param lift] m above it),
## 0.42 m up; ZERO when there is none or it is too steep.
func _snap_road(at: Vector3, lift: float = 8.0) -> Vector3:
	if WorldRuntime.current == null:
		return Vector3.ZERO
	var space := WorldRuntime.current.get_world_3d().direct_space_state
	if space == null:
		return Vector3.ZERO
	var params := PhysicsRayQueryParameters3D.create(
		at + Vector3.UP * lift, at + Vector3.DOWN * 14.0, 1 | 16)
	var hit := space.intersect_ray(params)
	if hit.is_empty():
		return Vector3.ZERO
	var n: Vector3 = hit.get("normal", Vector3.UP)
	if n.dot(Vector3.UP) < 0.72:
		return Vector3.ZERO
	return (hit["position"] as Vector3) + Vector3.UP * 0.42


## Waypoints from [param from] to the suspect at [param dest]. The route runs
## along the road graph and ends at the kerb closest to the suspect (by foot
## distance when the navmesh is up); the last leg leaves the road only when
## the car can actually roll up to them. Officers walk the rest.
## [param on_wheels]: the suspect is driving off right now. Nobody gets out
## on a moving car, so the route just ends at the road node nearest them and
## the foot-path ranking (six navmesh queries, about 7 ms a plan, up to three
## plans a second per cruiser) waits until they slow down or bail out.
func plan_drive(from: Vector3, dest: Vector3, on_wheels: bool = false) -> PackedVector3Array:
	var t0 := Time.get_ticks_usec()
	var out := _plan_drive(from, dest, on_wheels)
	NpcNav._probe_time(&"chase_plan", Time.get_ticks_usec() - t0)
	return out


func _plan_drive(from: Vector3, dest: Vector3, on_wheels: bool) -> PackedVector3Array:
	if drivable_to(from, dest):
		return PackedVector3Array([dest])
	_ensure_graph()
	if _graph_pts.is_empty():
		return PackedVector3Array([dest])
	var start := _nearest_reachable(from, true)
	var goal := _best_exit(dest, on_wheels)
	if start < 0 or goal < 0:
		return PackedVector3Array([dest])
	var hops := _dijkstra(start, goal)
	var out := PackedVector3Array()
	if hops.is_empty():
		out.append(_graph_pts[goal])
	else:
		for i: int in hops:
			out.append(_graph_pts[i])
	var kerb := out[out.size() - 1]
	if drivable_to(kerb, dest) and dest.distance_to(kerb) > 1.2:
		out.append(dest)
	return out


## True when a car sitting at [param from] can roll straight to [param to]:
## a clear corridor at bumper height and the target at street level.
func drivable_to(from: Vector3, to: Vector3) -> bool:
	if absf(to.y - from.y) > street_level_gap:
		return false
	return drive_clear(from, to)


## Whether the road graph connects [param from] to the kerb nearest [param dest].
func route_exists(from: Vector3, dest: Vector3) -> bool:
	var t0 := Time.get_ticks_usec()
	var out := _route_exists(from, dest)
	NpcNav._probe_time(&"chase_route_exists", Time.get_ticks_usec() - t0)
	return out


func _route_exists(from: Vector3, dest: Vector3) -> bool:
	if drivable_to(from, dest):
		return true
	_ensure_graph()
	if _graph_pts.is_empty():
		return false
	var start := _nearest_reachable(from, true)
	var goal := _best_exit(dest)
	if start < 0 or goal < 0:
		return false
	if start == goal:
		return true
	return not _dijkstra(start, goal).is_empty()


func drive_clear(from: Vector3, to: Vector3) -> bool:
	if WorldRuntime.current == null:
		return false
	var space := WorldRuntime.current.get_world_3d().direct_space_state
	if space == null:
		return false
	var a := from + Vector3.UP * 0.7
	var b := Vector3(to.x, from.y, to.z) + Vector3.UP * 0.7
	var delta := b - a
	delta.y = 0.0
	if delta.length() < 0.4:
		return true
	# Up or down a ramp (no steeper than RAMP_GRADE) the corridor follows
	# the road; a flat ray from the foot would hit the slope 4 m out.
	if absf(to.y - from.y) <= delta.length() * RAMP_GRADE:
		b.y = to.y + 0.7
	var right := delta.cross(Vector3.UP)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	else:
		right = right.normalized()
	var params := PhysicsRayQueryParameters3D.new()
	params.collision_mask = 1 | 16
	params.collide_with_bodies = true
	params.collide_with_areas = false
	params.hit_from_inside = false
	for side: float in [-1.15, 0.0, 1.15]:
		params.from = a + right * side
		params.to = b + right * side
		if not space.intersect_ray(params).is_empty():
			return false
	return true


func _ensure_graph() -> void:
	if _graph_ready:
		return
	var t0 := Time.get_ticks_usec()
	_build_graph()
	NpcNav._probe_time(&"chase_graph_build", Time.get_ticks_usec() - t0)


func _build_graph() -> void:
	_graph_pts = PackedVector3Array()
	_graph_adj = []
	if not is_inside_tree():
		return
	var chains: Array[PackedInt32Array] = []
	for node: Node in get_tree().get_nodes_in_group(&"vehicle_path"):
		if not node.has_method("sample_offset") or not node.has_method("length"):
			continue
		var span := float(node.call("length"))
		if span < 4.0:
			continue
		var step := maxf(span / 18.0, 6.0)
		var chain := PackedInt32Array()
		var t := 0.0
		while t <= span + 0.05:
			var at: Vector3 = node.call("sample_offset", minf(t, span))
			# Keep real road height so corridor rays and kerb picks work on
			# ramps and raised streets, not just at y = 0.
			var ground := _snap_road(at)
			# A skybridge, sign or deck over the route is not its road.
			if ground != Vector3.ZERO and ground.y - 0.42 > at.y + 1.5:
				var under := _snap_road(at, 1.0)
				if under != Vector3.ZERO:
					ground = under
			at = ground - Vector3.UP * 0.42 if ground != Vector3.ZERO else Vector3(at.x, 0.0, at.z)
			chain.append(_graph_pts.size())
			_graph_pts.append(at)
			_graph_adj.append(PackedInt32Array())
			t += step
		if chain.size() >= 2:
			chains.append(chain)
	for chain: PackedInt32Array in chains:
		for i in range(chain.size() - 1):
			_link(chain[i], chain[i + 1])
		var a := _graph_pts[chain[0]]
		var b := _graph_pts[chain[chain.size() - 1]]
		a.y = 0.0
		b.y = 0.0
		if a.distance_to(b) < 4.0:
			_link(chain[0], chain[chain.size() - 1])
	var n := _graph_pts.size()
	# Neighbours come from a 14 m grid (same pairs, same order as testing
	# every pair: Uptown tripled the points). A pair further apart in height
	# than a ramp climbs is a deck over a street (Uptown's upper street over
	# Second Street, a raised lane): never joined, the corridor ray at the
	# upper point's height would pass over the drop.
	var cells := {}
	_graph_cell_min = Vector2i(1 << 30, 1 << 30)
	_graph_cell_max = Vector2i(-(1 << 30), -(1 << 30))
	for i in n:
		var key := Vector2i(floori(_graph_pts[i].x / GRAPH_LINK_MAX), floori(_graph_pts[i].z / GRAPH_LINK_MAX))
		if not cells.has(key):
			var fresh: Array[int] = []
			cells[key] = fresh
		(cells[key] as Array[int]).append(i)
		_graph_cell_min = _graph_cell_min.min(key)
		_graph_cell_max = _graph_cell_max.max(key)
	_graph_cells = cells
	for i in n:
		var p := _graph_pts[i]
		var key := Vector2i(floori(p.x / GRAPH_LINK_MAX), floori(p.z / GRAPH_LINK_MAX))
		var near: Array[int] = []
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				for j: int in cells.get(key + Vector2i(dx, dz), []):
					if j > i:
						near.append(j)
		near.sort()
		for j: int in near:
			var q := _graph_pts[j]
			var gap := p.distance_to(q)
			if gap < 3.2 or gap > GRAPH_LINK_MAX:
				continue
			if absf(q.y - p.y) > Vector2(q.x - p.x, q.z - p.z).length() * RAMP_GRADE + 1.0:
				continue
			if drive_clear(p, q):
				_link(i, j)
	_graph_astar = AStar3D.new()
	_graph_astar.reserve_space(maxi(n, 1))
	for i in n:
		_graph_astar.add_point(i, _graph_pts[i])
	for i in n:
		for j: int in _graph_adj[i]:
			if j > i:
				_graph_astar.connect_points(i, j, true)
	_exit_memo = []
	_graph_ready = n > 0


func _link(a: int, b: int) -> void:
	if a == b:
		return
	if not _graph_adj[a].has(b):
		_graph_adj[a].append(b)
	if not _graph_adj[b].has(a):
		_graph_adj[b].append(a)


## The graph node with the lowest score from [param from]: its distance,
## plus 80 when [param need_clear] and no car could roll straight to it.
## Walks the grid outwards ring by ring: a point further than the best score
## so far cannot win, so only the nearest few get the corridor rays (the old
## loop rayed every point of the map, three rays each).
func _nearest_reachable(from: Vector3, need_clear: bool) -> int:
	var best := -1
	var best_score := INF
	if _graph_pts.is_empty():
		return best
	var cell := Vector2i(floori(from.x / GRAPH_LINK_MAX), floori(from.z / GRAPH_LINK_MAX))
	var first := maxi(0, maxi(maxi(_graph_cell_min.x - cell.x, cell.x - _graph_cell_max.x),
		maxi(_graph_cell_min.y - cell.y, cell.y - _graph_cell_max.y)))
	var last := maxi(maxi(absi(cell.x - _graph_cell_min.x), absi(cell.x - _graph_cell_max.x)),
		maxi(absi(cell.y - _graph_cell_min.y), absi(cell.y - _graph_cell_max.y)))
	for ring in range(first, last + 1):
		# Every point of this ring is at least ring - 1 cells away.
		if best >= 0 and (ring - 1) * GRAPH_LINK_MAX > best_score:
			break
		for key: Vector2i in _ring_cells(cell, ring):
			for i: int in _graph_cells.get(key, _NO_POINTS):
				var at := _graph_pts[i]
				var score := from.distance_to(at)
				if score > best_score:
					continue
				if need_clear and not drive_clear(from, at):
					score += 80.0
				if score < best_score or (score == best_score and i < best):
					best_score = score
					best = i
	return best


## The grid cells at Chebyshev distance [param ring] from [param cell] that
## lie inside the graph's bounds.
func _ring_cells(cell: Vector2i, ring: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if ring == 0:
		out.append(cell)
		return out
	var x0 := maxi(cell.x - ring, _graph_cell_min.x)
	var x1 := mini(cell.x + ring, _graph_cell_max.x)
	for z: int in [cell.y - ring, cell.y + ring]:
		if z < _graph_cell_min.y or z > _graph_cell_max.y:
			continue
		for x in range(x0, x1 + 1):
			out.append(Vector2i(x, z))
	var z0 := maxi(cell.y - ring + 1, _graph_cell_min.y)
	var z1 := mini(cell.y + ring - 1, _graph_cell_max.y)
	for x: int in [cell.x - ring, cell.x + ring]:
		if x < _graph_cell_min.x or x > _graph_cell_max.x:
			continue
		for z in range(z0, z1 + 1):
			out.append(Vector2i(x, z))
	return out


## The [param count] graph nodes nearest [param flat] (x, z), nearest first.
func _nearest_flat(flat: Vector2, count: int) -> Array[int]:
	var found: Array[Vector2] = []  # (distance squared, index)
	var cell := Vector2i(floori(flat.x / GRAPH_LINK_MAX), floori(flat.y / GRAPH_LINK_MAX))
	var first := maxi(0, maxi(maxi(_graph_cell_min.x - cell.x, cell.x - _graph_cell_max.x),
		maxi(_graph_cell_min.y - cell.y, cell.y - _graph_cell_max.y)))
	var last := maxi(maxi(absi(cell.x - _graph_cell_min.x), absi(cell.x - _graph_cell_max.x)),
		maxi(absi(cell.y - _graph_cell_min.y), absi(cell.y - _graph_cell_max.y)))
	var by_distance := func(a: Vector2, b: Vector2) -> bool:
		return a.x < b.x or (a.x == b.x and a.y < b.y)
	for ring in range(first, last + 1):
		for key: Vector2i in _ring_cells(cell, ring):
			for i: int in _graph_cells.get(key, _NO_POINTS):
				found.append(Vector2(Vector2(_graph_pts[i].x, _graph_pts[i].z).distance_squared_to(flat), i))
		if found.size() >= count:
			found.sort_custom(by_distance)
			# Points not seen yet are over `ring` cells away.
			var sure := ring * GRAPH_LINK_MAX
			if found[count - 1].x <= sure * sure:
				break
	found.sort_custom(by_distance)
	var out: Array[int] = []
	for k in mini(count, found.size()):
		out.append(int(found[k].y))
	return out


## Road node the officers should get out at. Shortlists the nearest nodes as
## the crow flies, then ranks them by the walk the officers would face: the
## navmesh foot path when there is one, a stiff penalty when there is not,
## and a bonus when the car could roll right up to the suspect from there.
func _best_exit(dest: Vector3, on_wheels: bool = false) -> int:
	var n := _graph_pts.size()
	if n == 0:
		return -1
	if on_wheels:
		var by_road := _nearest_flat(Vector2(dest.x, dest.z), 6)
		var pick := -1
		var pick_score := INF
		for i: int in by_road:
			var node := _graph_pts[i]
			var score := Vector2(node.x, node.z).distance_to(Vector2(dest.x, dest.z))
			if drivable_to(node, dest):
				score *= 0.45
			if score < pick_score:
				pick_score = score
				pick = i
		return pick
	# Asked again for the same spot within a second (the second cruiser, the
	# spawn pick's candidates, a suspect standing still): the same answer,
	# without the six foot-path queries (about 1 ms each on the city mesh).
	var now := Time.get_ticks_msec()
	if _exit_memo.size() == 3 and now - int(_exit_memo[1]) <= EXIT_MEMO_MSEC \
			and (_exit_memo[0] as Vector3).distance_to(dest) <= EXIT_MEMO_SLACK:
		return int(_exit_memo[2])
	var flat := Vector2(dest.x, dest.z)
	var order := _nearest_flat(flat, 6)
	var best := -1
	var best_score := INF
	var shortlist := mini(order.size(), 6)
	for k in shortlist:
		var i := order[k]
		var at := _graph_pts[i]
		var walk := Vector2(at.x, at.z).distance_to(flat)
		var score := walk
		var roll := 0.45 if drivable_to(at, dest) else 1.0
		if NpcNav.is_ready():
			# The least this node can score: a foot path is no shorter than
			# the straight line between its ends (within 1.2 m of the node's
			# navmesh point and GOAL_SLACK of the suspect). A node that cannot
			# beat the best so far skips its query (about 1 ms each).
			var from := NpcNav.closest_point_cached(at)
			var least := minf(maxf(Vector2(from.x, from.z).distance_to(flat) - 1.2 - NpcNav.GOAL_SLACK, 0.0),
				walk * 1.6 + 6.0)
			if least * roll >= best_score:
				continue
			var foot := NpcNav.find_path(from, dest)
			if foot.is_empty():
				score = walk * 1.6 + 6.0
			else:
				score = NpcNav.path_length(foot)
		score *= roll
		if score < best_score:
			best_score = score
			best = i
	_exit_memo = [dest, now, best]
	return best


## The shortest way along the graph, as node indices ([AStar3D]: the same
## links and lengths as [method _dijkstra_ref], searched in the engine).
func _dijkstra(start: int, goal: int) -> PackedInt32Array:
	var n := _graph_pts.size()
	if start < 0 or goal < 0 or start >= n or goal >= n or _graph_astar == null:
		return PackedInt32Array()
	var out := PackedInt32Array()
	for id: int in _graph_astar.get_id_path(start, goal):
		out.append(id)
	return out


## The old script search, kept as the reference for smoke `chase_planner`.
func _dijkstra_ref(start: int, goal: int) -> PackedInt32Array:
	var n := _graph_pts.size()
	if start < 0 or goal < 0 or start >= n or goal >= n:
		return PackedInt32Array()
	var dist := PackedFloat32Array()
	var prev := PackedInt32Array()
	var seen := PackedByteArray()
	dist.resize(n)
	prev.resize(n)
	seen.resize(n)
	for i in n:
		dist[i] = INF
		prev[i] = -1
		seen[i] = 0
	dist[start] = 0.0
	for _step in n:
		var u := -1
		var best := INF
		for i in n:
			if seen[i] == 1:
				continue
			if dist[i] < best:
				best = dist[i]
				u = i
		if u < 0 or best >= INF:
			break
		if u == goal:
			break
		seen[u] = 1
		for v: int in _graph_adj[u]:
			var w := _graph_pts[u].distance_to(_graph_pts[v])
			var next := dist[u] + w
			if next < dist[v]:
				dist[v] = next
				prev[v] = u
	if dist[goal] >= INF:
		return PackedInt32Array()
	var stack: Array[int] = []
	var at := goal
	while at >= 0:
		stack.append(at)
		at = prev[at]
	stack.reverse()
	var out := PackedInt32Array()
	for i: int in stack:
		out.append(i)
	return out


func _spawn_clear(at: Vector3) -> bool:
	if not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		var other := node as Vehicle
		if other == null:
			continue
		var flat := other.global_position
		flat.y = at.y
		if at.distance_to(flat) < 6.0:
			return false
	return true
