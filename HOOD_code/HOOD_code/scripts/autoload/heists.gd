extends Node

## Autoload: Heists
##
## Server-authoritative heist loop for the Kastel HQ planner.
##
##   IDLE ──START──▶ READY_CHECK ──all ready──▶ ACTIVE ──bags out──▶ RETURN ──delivered──▶ IDLE
##
## * PLAN HEIST → ORDER spends the shared bank, drops the gear on a random
##   `heist_order_drop` [QuestSocket] and pins "Open Crate".
## * START (planner MISSIONS) parks the crew in READY_CHECK; everyone toggles READY on the
##   [HeistReadyShelf]. When every connected peer is ready the red timer starts.
## * The [HeistSite] reports the first body inside (breach). [MoneyStack]s are
##   valued here and packed into `money_bag` pickups whose `count` is dollars.
## * Bags in the Kastel drop-off area ([method in_dropoff]: [constant DROP_RADIUS]
##   round the `kastel_dropoff` socket or the KastelYard zone) bank themselves,
##   however they came: any car's trunk or cargo bay, or carried in by hand.
##   Once [method min_bags] are banked (or every bag is in) and every connected
##   crew member still standing is back at HQ (dead and downed ones don't
##   count, [method crew_at_hq]) → HEIST COMPLETED with a recap, and
##   the site is reset. The red timer runs until then, not just until the site.
## * Timer hits zero before the crew finishes at HQ → every living player is WANTED.
##   Any run that ends (a heist in on time or late, a mission done or failed,
##   a wipe) drops WANTED for every player, stands the cops down and hangs up
##   the job's 911 calls ([method stand_down_police]); only a call-off keeps it.
## * A dead crewmate spectates the living in third person (LMB / RMB to cycle).
## * If every connected player dies the run fails — no wanted, no cooldown.
##   Undelivered money bags despawn and the site returns to its starting
##   state: stacks visible, doors shut, hangout spawner reset. Every peer gets
##   a full-screen HEIST FAILED card ([signal heist_wiped]) and the dead crew
##   waits [constant FAIL_HOLD] seconds before they respawn.
## * A wipe ends every heist, the tutorial job included: the crew plans it
##   again from the Mission Planner. Until the tutorial job is pulled off once
##   its crew keeps its gear, and the stolen van goes back to the Kastel HQ yard.
## * Rival waves respawn outside the site after the crew inside is down.
## * Territory missions (the non-heist rows of [HeistCatalog]) use the same
##   phase machine: START from the planner, ready check at the shelf, red
##   timer. [MissionRunner] (child `Missions`, [member missions]) builds and
##   ticks them and calls [method finish_mission]. Their clock running out,
##   a wipe, the convoy getting through or a bomb going off fails them; every
##   end plays the parking-lot summary (MISSION COMPLETE / MISSION FAILED).
##
## Only the host mutates state; every change is pushed with [method _push_state]
## and the planner, HUD, tracker and world markers redraw off [signal heists_changed].

signal heists_changed
## HUD banner, same shape as QuestLog / Gangs.
signal objective_completed(id: StringName, text: String)
## Fired on every peer. `recap` = { heist, name, cash, items: [{id, count}], respect }.
signal heist_completed(recap: Dictionary)
## Fired on every peer. `reason` is a short HUD line.
signal heist_failed(heist: StringName, reason: String)
## Fired on every peer when the whole crew is down and the run is over.
## `info` = { heist, name, gear_safe (the tutorial job's first run: nobody
## lost their gear), cash (undelivered bag money that was lost) }.
signal heist_wiped(info: Dictionary)
## Fired once on every connected peer when the ready check completes and a
## heist or mission goes live (the HUD's red screen sweep).
signal heist_started(heist: StringName)

enum Phase { IDLE, READY_CHECK, ACTIVE, RETURN }

const Catalog := preload("res://scripts/heists/heist_catalog.gd")
const Perks := preload("res://scripts/heists/perk_catalog.gd")
const MONEY_BAG := &"money_bag"

## Metres from the `kastel_dropoff` socket inside which a money bag banks (the
## KastelYard zone box counts too, [method in_dropoff]).
const DROP_RADIUS := 5.5
## Metres from the dropoff that count as "back at HQ" for the recap.
const HQ_RADIUS := 18.0
## In-game days before the same site can be hit again.
const COOLDOWN_DAYS := 1.0
## Seconds between server ticks.
const TICK := 0.4
## Hard cap on rival waves so a mis-set catalog row cannot flood the block.
const MAX_WAVES := 6
## Toast for a guard wave ([method HeistCatalog.rivals_are_guards]).
const GUARD_WAVE_TEXT := "More guards are coming!"
## Metres a guard-wave guard wanders round its spawn point while it has no fight.
const GUARD_WAVE_WANDER := 3.0
## Seconds the HEIST FAILED card owns the screen before the dead crew respawn.
const FAIL_HOLD := 5.0
## Length of the HEIST COMPLETE summary cinematic ([HeistSummaryWindow]).
## The crew is moved to Kastel HQ [constant SUMMARY_FADE] before the end,
## while every screen is black.
const SUMMARY_SECONDS := 15.5
const SUMMARY_FADE := 0.8
## Rigged Cars on the clock: real seconds between the cars still rigged going
## up and MISSION FAILED, so the crew sees (and feels) the blasts first.
const BOMBS_FAIL_DELAY := 2.5
## A safe breach on a `police_on_breach` row ([method server_safe_breached])
## makes WANTED every standing crew member within this many metres of the
## site's boxes: the crew in the bank and anyone round it (a lookout, the car).
const ALARM_REACH := 30.0

var _phase: int = Phase.IDLE
var _heist: StringName = &""
var _ready_peers: Dictionary = {} ## String peer -> true
var _ends_at: float = 0.0 ## GameState.clock() days
var _breached := false
## The site's alarm is ringing ([method alarm_raised]): a drill went on a safe
## of a `police_on_breach` heist. Replicated; cleared when the run ends.
var _alarm := false
var _stacks: Dictionary = {} ## String "site/stack" -> { value: int, packed: bool }
var _delivered_bags: int = 0
var _delivered_cash: int = 0
var _bags_total: int = 0
var _order: Dictionary = {} ## { heist, world, items {id: count}, left: int }
var _completed: Dictionary = {} ## String heist -> int times
var _perks: Dictionary = {} ## String perk id -> true (bought; defaults are implicit)
var _site_done: Dictionary = {} ## String site -> float clock when finished
var _waves_done: int = 0
## [back at the drop-off, crew still standing] ([method crew_home]).
var _crew_home := Vector2i.ZERO

## Server only.
var _tick_left: float = 0.0
var _wave_timer: float = -1.0
var _order_crate: Node = null
var _timed_out := false
## Server: ticks msec at which a mission whose clock ran out fails (the bombs
## went up and the crew gets a beat to see it); 0 = none.
var _fail_at_ms := 0
## The crew is down and the HEIST FAILED card is up; nobody respawns yet.
var _crew_hold := false
## Rival reinforcements this run spawned, so a wipe can clear them.
var _wave_npcs: Array = []
## Wave members still to build, one per physics frame ([method _spawn_wave]):
## { at: Vector3, model: String, faction: StringName, target: Player }.
var _wave_queue: Array[Dictionary] = []
## Server: msec the HEIST COMPLETE summary ends. Nobody takes damage or bleeds
## out until then.
var _summary_until_ms := 0
## Bumped when a summary starts or is cut short, so a stale timer does not
## send the crew home twice.
var _summary_token := 0
## Bumped by every crew hold and by reset(): a hold's release timer from
## before (a reset, then a new wipe inside FAIL_HOLD) is not the new one's.
var _hold_token := 0
## Server: a run just ended, so sending the crew home after the summary (or
## the wipe hold) drops WANTED once more ([method _stand_down_job]).
var _stand_down_home := false
## Server: [member WorldEvents.last_wanted] when the live run began; a run's
## end puts it back so the job's heat never feeds a later police visit.
var _wanted_before_run := -1.0
## Host: the run a loaded save was taken in the middle of (`interrupted` under
## `household.heists`). [method settle_interrupted_run] winds it down once the
## saved world is back.
var _interrupted: StringName = &""
## Territory missions ([MissionRunner]), `/root/Heists/Missions` on every peer.
var missions: MissionRunner
## Crew gear ([method gear_rows]): paid units of every catalog requirement id,
## every player's bag in the session counted together. The host recounts it
## each tick while idle and on START; peers get it with the state.
var _crew_gear: Dictionary = {} ## String item id -> int
## Inputs [member _crew_gear] was last counted from ([method _tick_crew_gear]).
var _crew_gear_sig := 0
var _crew_gear_counted: Dictionary = {}
## Players in the session when [member _crew_gear] was counted.
var _crew_size := 1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	set_physics_process(true)
	missions = MissionRunner.new()
	missions.name = "Missions"
	add_child(missions)
	_hook_singletons.call_deferred()


func _hook_singletons() -> void:
	if Net != null:
		if Net.has_signal("peer_ready") and not Net.peer_ready.is_connected(_on_peer_ready):
			Net.peer_ready.connect(_on_peer_ready)
		if Net.has_signal("peer_left") and not Net.peer_left.is_connected(_on_peer_left):
			Net.peer_left.connect(_on_peer_left)
	if SaveGame != null and SaveGame.has_signal("household_wiped") \
			and not SaveGame.household_wiped.is_connected(reset):
		SaveGame.household_wiped.connect(reset)


func reset() -> void:
	_clear_order_crate()
	if missions != null:
		if NetUtil.is_server(self):
			missions.end_run()
		missions.clear()
	_phase = Phase.IDLE
	_fail_at_ms = 0
	_heist = &""
	_ready_peers.clear()
	_ends_at = 0.0
	_breached = false
	_stacks.clear()
	_delivered_bags = 0
	_delivered_cash = 0
	_bags_total = 0
	_order.clear()
	_completed.clear()
	_perks.clear()
	_site_done.clear()
	_waves_done = 0
	_wave_timer = -1.0
	_timed_out = false
	_crew_hold = false
	_wave_npcs.clear()
	_wave_queue.clear()
	_summary_until_ms = 0
	_summary_token += 1
	_hold_token += 1
	_stand_down_home = false
	_interrupted = &""
	_notify()
	_push_state()


# --------------------------------------------------------------------------
# Queries (safe on every peer)
# --------------------------------------------------------------------------

func phase() -> int:
	return _phase


func is_idle() -> bool:
	return _phase == Phase.IDLE


func is_running() -> bool:
	return _phase == Phase.ACTIVE or _phase == Phase.RETURN


## Locks and drill plates at [param site_id] only give while that site's
## heist runs (started from the Mission Planner, everyone ready).
func site_open(site_id: StringName) -> bool:
	return site_id != &"" and is_running() and _heist_site_id() == site_id


## The [HeistSite] a body standing at [param feet] would be shut inside: the
## site's box holds the spot and its heist is not running, so its doors stay
## locked and refuse picks and drills ([method site_open]). &"" when the spot
## is free. A saved pose goes through this on load
## ([method SaveGame.loaded_pose]): quitting mid-heist must not wake the
## player up behind doors that only open during that heist.
func shut_site_at(feet: Vector3) -> StringName:
	if not is_inside_tree():
		return &""
	var chest := feet + Vector3.UP * 0.9
	for node: Node in get_tree().get_nodes_in_group(HeistSite.GROUP):
		var site := node as HeistSite
		if site == null or site.site_id == &"" or site_open(site.site_id):
			continue
		if site.contains_point(feet) or site.contains_point(chest):
			return site.site_id
	return &""


## Server: run gear [param player] loaded with that no live run explains
## (a save or a disconnect taken mid-run): money bags while no heist runs,
## mission-only tools while no mission runs. The same items a run's end takes
## ([method _despawn_undelivered_bags], [method MissionRunner._take_back_gear]).
func strip_stale_run_gear(player: Player) -> void:
	if not NetUtil.is_server(self) or player == null or player.inventory == null:
		return
	if not is_running():
		var bags := player.inventory.count_of(MONEY_BAG)
		if bags > 0:
			player.inventory.remove(MONEY_BAG, bags)
	if not mission_running():
		for item: StringName in MissionRunner.MISSION_ONLY:
			var have := player.inventory.count_of(item)
			if have > 0:
				player.inventory.remove(item, have)


## Living connected players. Dead crewmates use this list as spectator targets.
## Downed players count as dead here ([method Player.is_dead]); the body of
## a peer who left the session is freed ([method WorldRuntime._on_peer_left])
## and skipped from that frame on.
func living_players() -> Array[Player]:
	var out: Array[Player] = []
	if not is_inside_tree():
		return out
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not is_instance_valid(player) or player.is_dead() 				or player.is_queued_for_deletion():
			continue
		out.append(player)
	return out


func on_player_down(_player: Player = null) -> void:
	if not NetUtil.is_server(self) or not is_running():
		return
	_fail_if_wiped()


## The whole crew is down and the HEIST FAILED card is up. Dead players stay
## put until it is over, then [method _release_crew_after_hold] respawns them.
func crew_on_hold() -> bool:
	return _crew_hold


## Server: the HEIST COMPLETE cinematic is running on every screen.
func summary_playing() -> bool:
	return _summary_until_ms > Time.get_ticks_msec()


## A run of the tutorial job before it was ever pulled off: nobody drops their
## gear on death. A wipe still ends the run like any heist.
func forgiving_run() -> bool:
	return _phase != Phase.IDLE and _heist == Catalog.FIRST_HEIST \
			and times_completed(Catalog.FIRST_HEIST) <= 0


## Server rule for [method Player._begin_death]: skip the death wipe.
func keeps_items_on_death() -> bool:
	return forgiving_run()


func active_heist() -> StringName:
	return _heist


func active_heist_name() -> String:
	return String(Catalog.heist(_heist).get("name", "Heist"))


## The live run is a territory mission rather than a heist.
func mission_running() -> bool:
	return _phase != Phase.IDLE and Catalog.is_mission(_heist)


func phase_label() -> String:
	match _phase:
		Phase.READY_CHECK:
			return "READY CHECK"
		Phase.ACTIVE:
			return "IN PROGRESS"
		Phase.RETURN:
			return "RETURN TO HQ"
		_:
			return "NO HEIST PLANNED"


## In-game hours left on the red timer. Zero when it is not running; held
## where it stood once the clock stopped ([method clock_stopped]).
func hours_left() -> float:
	if clock_stopped():
		return missions.stopped_hours()
	if not timer_visible() or GameState == null:
		return 0.0
	return maxf(0.0, (_ends_at - GameState.clock()) * 24.0)


## Real seconds one in-game hour lasts ([constant GameState.DAY_LENGTH_SECONDS]
## / 24). The red timer runs on the game clock, but it shows real time.
const REAL_SECONDS_PER_HOUR := 30.0


## [param hours] in-game hours as the red HUD timer shows them: real minutes
## and seconds, so 4.5h (135 s) reads "02:15" and each digit is a real second.
## (It used to print the game hours as HH:MM, whose "seconds" were game
## minutes running twice as fast as real seconds.)
static func clock_text(hours: float) -> String:
	var secs := ceili(maxf(0.0, hours) * REAL_SECONDS_PER_HOUR - 0.001)
	return "%02d:%02d" % [secs / 60, secs % 60]


## The clock keeps running on the way home; it only stops at the HQ finish
## (or once it has run out and the cops are already called).
func timer_visible() -> bool:
	return is_running() and _ends_at > 0.0 and not _timed_out_state()


## Rigged Cars with every bomb defused: the red clock stands still and reads
## [method timer_label] while the crew heads home ([method MissionRunner.clock_stopped]).
func clock_stopped() -> bool:
	return mission_running() and missions != null and missions.clock_stopped()


## What the red HUD timer reads: the time left, or the stopped clock's line.
func timer_label() -> String:
	if clock_stopped():
		return missions.clock_label()
	return clock_text(hours_left())


func _timed_out_state() -> bool:
	if clock_stopped():
		return false
	return _timed_out or (GameState != null and _ends_at > 0.0 and GameState.clock() >= _ends_at)


## The live run's red clock has run out ("the timer set off"): a late heist
## has the police after the crew ([PoliceChaseDirector], within its job cap).
## False while idle, in the ready check, or with time left.
func timed_out() -> bool:
	return is_running() and _timed_out_state()


## Bags that must be banked before the heist can be finished at HQ.
func min_bags() -> int:
	return Catalog.min_bags(_heist, stacks_total())


## Every living crew member (on foot or in a car) is within
## [constant HQ_RADIUS] of the dropoff. Dead and downed players and players
## who left the session never hold it up ([method living_players]).
func crew_at_hq() -> bool:
	var home := count_crew_home()
	return home.y > 0 and home.x >= home.y


## [back at the drop-off, crew still standing], counted now from the bodies.
func count_crew_home() -> Vector2i:
	var crew := living_players()
	var drop := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, get_tree()) 		if is_inside_tree() else Vector3.ZERO
	var back := 0
	if drop != Vector3.ZERO:
		for player: Player in crew:
			if player.view_position().distance_to(drop) <= HQ_RADIUS:
				back += 1
	return Vector2i(back, crew.size())


## The host's last count of [method count_crew_home], replicated so every
## tracker reads the same "(n/m)".
func crew_home() -> Vector2i:
	return _crew_home


## The tracker's bag row on every run that banks money bags: "Deliver money
## bags to the Kastel Drop Off (n/need)". Any car, or on foot: whatever comes
## to rest in the drop-off area banks ([method in_dropoff]).
func deliver_row(need: int) -> Dictionary:
	return {"id": &"deliver", "text": "Deliver money bags to the Kastel Drop Off  (%d/%d)"
		% [mini(_delivered_bags, need), need], "done": _delivered_bags >= need}


## The tracker's last row on every run that ends at the drop-off.
func finish_row() -> Dictionary:
	return {"id": &"finish", "text": "Everyone back at the Kastel drop-off  (%d/%d)"
		% [_crew_home.x, _crew_home.y], "done": _crew_home.y > 0 and _crew_home.x >= _crew_home.y}


## Server: recount who is back at the drop-off; peers hear when it moves.
func _tick_crew_home() -> void:
	var home := count_crew_home()
	if home == _crew_home:
		return
	_crew_home = home
	_notify()
	_push_state()


func breached() -> bool:
	return _breached


## Every peer: the running heist's alarm went off ([method server_safe_breached]):
## the police come for the crew before the clock runs out
## ([method PoliceChaseDirector.job_quiet] is false) and arrive at the site's
## front door ([method HeistSite.police_entry]).
func alarm_raised() -> bool:
	return _alarm and is_running() and not mission_running()


func times_completed(heist_id: StringName) -> int:
	return int(_completed.get(String(heist_id), 0))


## Heists and territory missions pulled off, all of them together.
func total_completed() -> int:
	var n := 0
	for key: Variant in _completed:
		n += maxi(0, int(_completed[key]))
	return n


## Every neighbourhood is open from the start (owner decision). Old saves
## that paid for one still load; that ledger is simply not read any more.
func neighbourhood_unlocked(id: StringName) -> bool:
	return not Catalog.neighbourhood(id).is_empty()


## Every row in the catalog can be planned.
func heist_unlocked(heist_id: StringName) -> bool:
	return heist_lock_reason(heist_id).is_empty() and Catalog.has_heist(heist_id)


## "" when the job can be planned, else why not ("Unlocked when you reach
## Enforcer rank."). The one gate is the Kastel rank a row names
## ([method HeistCatalog.required_rank]), through its [Unlocks] row
## ([method HeistCatalog.unlock_id]): sticky once
## reached, saved and replicated. The tutorial job names no rank, so it is
## always open (no neighbourhood prices, no MISSIONS tile lock), and a job an
## open story row sends the crew to ([method QuestLog.story_wants_job]) is
## open whatever the rank, so the story never stalls on one. The planner's
## single question, and START / ORDER refuse through it.
func heist_lock_reason(heist_id: StringName) -> String:
	if Catalog.heist(heist_id).is_empty():
		return "Unknown heist."
	var unlock := Catalog.unlock_id(heist_id)
	if unlock == &"" or Unlocks == null:
		return ""
	var why := Unlocks.lock_reason(unlock)
	if why.is_empty() or (QuestLog != null and QuestLog.story_wants_job(heist_id)):
		return ""
	return why


## "" for any known neighbourhood: there is nothing left to buy.
func neighbourhood_unlock_blocker(id: StringName) -> String:
	if Catalog.neighbourhood(id).is_empty():
		return "Unknown neighbourhood."
	return ""


# --- Perks -----------------------------------------------------------------

## Default perks are always owned; the rest come from [method request_unlock_perk].
func perk_unlocked(id: StringName) -> bool:
	if not Perks.has_perk(id):
		return false
	return Perks.is_default(id) or bool(_perks.get(String(id), false))


## "" when this perk can be bought right now, else the reason it cannot.
func perk_blocker(id: StringName) -> String:
	if not Perks.has_perk(id):
		return "Unknown perk."
	if perk_unlocked(id):
		return "Already unlocked."
	if Perks.is_soon(id):
		return "Coming soon."
	var gate := Unlocks.lock_reason(UnlockCatalog.PLANNER_UPGRADES)
	if not gate.is_empty():
		return gate
	var prev := Perks.previous_perk(id)
	if prev != &"" and not perk_unlocked(prev):
		return "Unlock %s first." % String(Perks.perk(prev).get("name", "the previous perk"))
	var price := Perks.price(id)
	if GameState == null or GameState.bank_balance() < price:
		return "Need %s in the family bank." % GameState.format_money(price)
	return ""


## Is this item gated behind a perk the crew has not bought yet? Rounds follow
## their guns: locked while every gun that fires them is.
func item_locked(item_id: StringName) -> bool:
	var gate := Perks.perk_for_item(item_id)
	if gate != &"":
		return not perk_unlocked(gate)
	var guns := 0
	for entry: Variant in ItemDB.items.values():
		var gun := entry as ItemData
		if gun == null or gun.ammo_item_id != item_id or gun.id == item_id:
			continue
		var gun_gate := Perks.perk_for_item(gun.id)
		if gun_gate == &"" or perk_unlocked(gun_gate):
			return false
		guns += 1
	return guns > 0


## Best owned bonus of a kind (&"time" or &"profit"). Tiers replace each other.
func perk_bonus(kind: StringName) -> float:
	var best := 0.0
	for row: Dictionary in Perks.perks_of_kind(kind):
		if perk_unlocked(StringName(row.get("id", &""))):
			best = maxf(best, float(row.get("bonus", 0.0)))
	return best


func time_multiplier() -> float:
	return 1.0 + perk_bonus(Perks.KIND_TIME)


func profit_multiplier() -> float:
	return 1.0 + perk_bonus(Perks.KIND_PROFIT)


## Heist timer in in-game hours: the row's `hours` stretched by the TIMER perks,
## plus [constant HeistCatalog.EXTRA_HOURS] (5 real minutes) for everyone.
func hours_for(heist_id: StringName) -> float:
	return Catalog.hours(heist_id) * time_multiplier() + Catalog.EXTRA_HOURS


## Advertised profit range with the PROFIT perks applied.
func profit_range_for(heist_id: StringName) -> Vector2i:
	var base := Catalog.profit_range(heist_id)
	var mult := profit_multiplier()
	return Vector2i(int(round(float(base.x) * mult)), int(round(float(base.y) * mult)))


## In-game hours before this heist's site (or this mission) can be hit
## again. Zero = ready.
func cooldown_hours(heist_id: StringName) -> float:
	var key := _cooldown_key(heist_id)
	if not _site_done.has(key) or GameState == null:
		return 0.0
	var until := float(_site_done[key]) + COOLDOWN_DAYS
	return maxf(0.0, (until - GameState.clock()) * 24.0)


## Heists cool down per site; missions per row.
static func _cooldown_key(heist_id: StringName) -> String:
	if Catalog.is_mission(heist_id):
		return String(heist_id)
	return String(Catalog.heist(heist_id).get("site", &""))


## The job's place exists in this world: a [HeistSite] for a heist, the
## mission's sockets for a mission.
func site_placed(heist_id: StringName) -> bool:
	if Catalog.is_mission(heist_id):
		return is_inside_tree() and MissionRunner.placed(heist_id, get_tree())
	return _site_for(heist_id) != null


## World point the planner map flies to for a heist.
func focus_of(heist_id: StringName) -> Vector3:
	if Catalog.is_mission(heist_id):
		return MissionRunner.focus_of(heist_id, get_tree() if is_inside_tree() else null)
	var site := _site_for(heist_id)
	if site != null:
		return site.focus_position()
	var hint: Variant = Catalog.heist(heist_id).get("map_hint", Vector3.ZERO)
	return hint if hint is Vector3 else Vector3.ZERO


func has_order() -> bool:
	return not _order.is_empty()


func order_collected() -> bool:
	return has_order() and int(_order.get("left", 0)) <= 0


func order_items() -> Dictionary:
	var raw: Variant = _order.get("items", {})
	return raw if typeof(raw) == TYPE_DICTIONARY else {}


func stacks_total() -> int:
	return _stacks.size()


func stacks_packed() -> int:
	var n := 0
	for row: Dictionary in _stacks.values():
		if bool(row.get("packed", false)):
			n += 1
	return n


func delivered_bags() -> int:
	return _delivered_bags


func delivered_cash() -> int:
	return _delivered_cash


## What a [MoneyStack] should show. `visible` false hides the mesh.
func stack_state(site_id: StringName, stack_name: StringName) -> Dictionary:
	var key := _stack_key(site_id, stack_name)
	if _stacks.has(key):
		var row: Dictionary = _stacks[key]
		var packed := bool(row.get("packed", false))
		return {
			"visible": not packed,
			"value": int(row.get("value", 0)),
			"packable": not packed and is_running() and _heist_site_id() == site_id,
		}
	# The running heist's own site with no row for this stack (the run's
	# table and the site's Loot fell out of step): still loot, at a fair
	# share; the hold makes its row ([method _adopt_stack]).
	if _takes_unlisted(site_id):
		return {"visible": true, "value": _spare_stack_value(), "packable": true}
	# No live run on this site: show the stacks as dressing unless the site
	# was just robbed.
	var cooling := _site_done.has(String(site_id)) \
			and GameState != null \
			and GameState.clock() < float(_site_done[String(site_id)]) + COOLDOWN_DAYS
	return {"visible": not cooling, "value": 0, "packable": false}


## Basket check for PLAN HEIST. Returns the ids still short: {id: missing}.
## A better piece counts for the plainer row ([constant HeistCatalog.GEAR_STAND_INS]).
func missing_requirements(heist_id: StringName, basket: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for req: Dictionary in Catalog.requirements(heist_id):
		var id := StringName(req.get("id", &""))
		var need := int(req.get("count", 0))
		var have := 0
		var ids: Array = [id]
		ids.append_array(Catalog.GEAR_STAND_INS.get(id, []))
		for each: StringName in ids:
			have += int(basket.get(each, basket.get(String(each), 0)))
		if have < need:
			out[id] = need - have
	return out


## A row's minimum gear against what the crew carries, every player's bag
## and worn pieces counted together: [{id, need, have, label}]. A gun or armor
## row asks for at most one per player in the session (2 pistols = one each
## for a duo, one solo; the same for masks and vests). Any gun fills a gun row
## and any carried gun's rounds a rounds row ([method HeistCatalog.gear_class]);
## `label` names the row that way ([method gear_label]).
func gear_rows(heist_id: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for req: Dictionary in Catalog.requirements(heist_id):
		var id := StringName(req.get("id", &""))
		var need := maxi(0, int(req.get("count", 0)))
		var item := ItemDB.get_item(id) if ItemDB != null else null
		if item != null and (item.is_gun() or item.is_armor()):
			need = mini(need, maxi(1, _crew_size))
		if need > 0:
			out.append({"id": id, "need": need, "have": int(_crew_gear.get(String(id), 0)),
				"label": gear_label(id)})
	return out


## What a gear row reads: "Any gun" for a gun row, "Rounds" for a rounds row,
## else the item's name.
func gear_label(id: StringName) -> String:
	match Catalog.gear_class(id):
		Catalog.GEAR_GUN:
			return "Any gun"
		Catalog.GEAR_ROUNDS:
			return "Rounds"
	return ItemDB.display_name(id) if ItemDB != null else String(id)


## Units the crew is still short for START: {id: missing}. Empty = kitted out.
func missing_gear(heist_id: StringName) -> Dictionary:
	var out: Dictionary = {}
	for row: Dictionary in gear_rows(heist_id):
		var short := int(row["need"]) - int(row["have"])
		if short > 0:
			out[row["id"]] = short
	return out


## "Missing gear: Lockpick x2, Any gun x1, Rounds x12", or "" when the crew
## carries it all.
func gear_blocker(heist_id: StringName) -> String:
	var short := missing_gear(heist_id)
	if short.is_empty():
		return ""
	var parts: PackedStringArray = []
	for id: Variant in short:
		parts.append("%s x%d" % [gear_label(StringName(id)), int(short[id])])
	return "Missing gear: %s" % ", ".join(parts)


## Combined paid units of [param item] in every player's bag (as last counted).
func crew_gear_count(item: StringName) -> int:
	return int(_crew_gear.get(String(item), 0))


## Can START go through right now? Returns "" when yes, else the reason.
func start_blocker(heist_id: StringName) -> String:
	if not Catalog.has_heist(heist_id):
		return "Unknown heist."
	var locked := heist_lock_reason(heist_id)
	if not locked.is_empty():
		return locked
	if _phase != Phase.IDLE:
		return "A heist is already planned."
	if not site_placed(heist_id):
		return "Not in this city."
	if cooldown_hours(heist_id) > 0.0:
		return "Too hot. Wait %dh." % ceili(cooldown_hours(heist_id))
	return gear_blocker(heist_id)


func basket_total(basket: Dictionary) -> int:
	var total := 0
	for id: Variant in basket:
		total += Catalog.price_of(StringName(id)) * int(basket[id])
	return total


## Per-peer READY rows for the planner and shelf.
func ready_rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null:
			continue
		var title := player.display_name.strip_edges()
		if title.is_empty():
			title = "Tenant"
		out.append({
			"peer": player.peer_id,
			"name": title,
			"ready": _ready_peers.has(str(player.peer_id)),
			"local": player.is_local,
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["peer"]) < int(b["peer"]))
	return out


func is_peer_ready(peer: int) -> bool:
	return _ready_peers.has(str(peer))


func all_ready() -> bool:
	var rows := ready_rows()
	if rows.is_empty():
		return false
	for row: Dictionary in rows:
		if not bool(row.get("ready", false)):
			return false
	return true


# --------------------------------------------------------------------------
# Tracker / waypoints
# --------------------------------------------------------------------------

## Quest tracker + sheet rows.
func tracker_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if has_order() and not order_collected():
		out.append({
			"id": &"heist_order",
			"title": "Heist prep",
			"description": "The order landed. Open the crate and take everything.",
			"objectives": [{"id": &"collect", "text": "Open the crate and take the gear", "done": false}],
		})
	if _phase == Phase.IDLE:
		return out
	var rows: Array = []
	if _phase == Phase.READY_CHECK:
		rows.append({"id": &"ready", "text": "Everyone ready up at the metal shelf  (%d/%d)"
			% [_ready_peers.size(), ready_rows().size()], "done": false})
	elif mission_running():
		rows.append_array(missions.tracker_rows())
	else:
		var need := min_bags()
		rows.append({"id": &"breach", "text": Catalog.breach_label(_heist), "done": _breached})
		rows.append({"id": &"pack", "text": "Package at least %d money bags  (%d/%d)"
			% [need, stacks_packed(), stacks_total()], "done": stacks_packed() >= need})
		# No "put the bags in the van" row: any car, or the crew on foot, can
		# bring them in ([method in_dropoff]).
		if Catalog.shows_bonus_loot(_heist):
			rows.append({"id": &"loot", "text": "Grab any contraband you find",
				"done": false, "optional": true})
		rows.append(deliver_row(need))
		rows.append(finish_row())
	out.append({
		"id": &"heist",
		"title": ("MISSION — %s" if mission_running() else "HEIST — %s") % active_heist_name(),
		"description": String(Catalog.heist(_heist).get("blurb", "")),
		"objectives": rows,
	})
	return out


## Yellow pins merged into QuestLog.active_waypoints(), one for the step at
## hand (each peer builds them for its own player, like [EntranceRouter]):
##   ready check   the metal shelf.
##   breach        the door ([method breach_pin]).
##   packing       guided jobs only ([method HeistCatalog.shows_loot_markers]):
##                 the nearest stack still to pack. Until `min_bags` are
##                 packed it shows from anywhere (the router leads it to the
##                 door); past that the rest are a bonus, pinned only while
##                 the player stands inside the site. Never while their hands
##                 carry a money bag.
##   printers      guided jobs with `bonus_loot` only, one per clump, inside
##                 the site.
##   deliver       the HQ yard once `min_bags` are packed (any car, or on
##                 foot; there is no van pin since 0.14.20).
## Site pins (door, stack, printers) within [constant PIN_NEAR_M] of the
## player are left off: they are standing at it. Every pin sits on its object
## ([method WorldWaypointLayer.anchor_of]).
func active_waypoints() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var order_at := order_pin()
	if order_at != Vector3.ZERO:
		out.append({"id": &"heist_order", "label": "Open Crate", "world": order_at,
			"color": QuestLog.WAYPOINT_YELLOW, "quest": &"heist_order"})
	if _phase == Phase.READY_CHECK:
		var shelf := _shelf_position()
		if shelf != Vector3.ZERO:
			out.append({"id": &"heist_ready", "label": "Ready up", "world": shelf,
				"color": QuestLog.WAYPOINT_YELLOW})
		return out
	if not is_running():
		return out
	if mission_running():
		out.append_array(missions.waypoints())
		if missions.uses_bags():
			var hq := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, get_tree())
			if hq != Vector3.ZERO:
				out.append({"id": &"heist_deliver", "label": _deliver_label(),
					"world": WorldWaypointLayer.anchor_spot(hq), "color": QuestLog.WAYPOINT_YELLOW})
		return out
	var site := _site_for(_heist) as HeistSite
	var here := _local_feet()
	if not _breached:
		if site != null:
			var door := breach_pin(site)
			if not _pin_near(door, here):
				out.append({"id": &"heist_breach", "label": Catalog.breach_label(_heist),
					"world": door, "color": QuestLog.WAYPOINT_YELLOW})
		return out
	var inside := site != null and here != Vector3.ZERO \
			and site.contains_point(here + Vector3.UP * 0.5, 0.3)
	if site != null and Catalog.shows_loot_markers(_heist) and not _local_carries_bag():
		if stacks_packed() < min_bags() or inside:
			var next := next_stack_pin(site, here)
			if next != Vector3.ZERO and not _pin_near(next, here):
				out.append({"id": &"heist_stack", "label": "Package the money",
					"world": next, "color": QuestLog.WAYPOINT_YELLOW})
		if inside and Catalog.shows_bonus_loot(_heist):
			for at: Vector3 in printer_pins(site):
				if not _pin_near(at, here):
					out.append({"id": &"heist_loot", "label": "Grab the printers",
						"world": at, "color": QuestLog.WAYPOINT_YELLOW})
	# Enough bagged: the drop-off. No van pin, whatever car (or none) brings
	# the bags home counts.
	if stacks_packed() < min_bags():
		return out
	var drop := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, get_tree())
	if drop != Vector3.ZERO:
		out.append({"id": &"heist_deliver", "label": _deliver_label(),
			"world": WorldWaypointLayer.anchor_spot(drop), "color": QuestLog.WAYPOINT_YELLOW})
	return out


## A site pin (door, stack, printers) this close to the local player is left
## off: they are standing at it and can see it.
const PIN_NEAR_M := 3.0


func _pin_near(at: Vector3, here: Vector3) -> bool:
	return here != Vector3.ZERO and at.distance_to(here + Vector3.UP * 1.0) <= PIN_NEAR_M


## The local player's feet, or ZERO with no local player (a dedicated host).
func _local_feet() -> Vector3:
	var player := UIManager.local_player as Player if UIManager != null else null
	return player.global_position if player != null and player.is_inside_tree() else Vector3.ZERO


## Are the local player's hands on a money bag?
func _local_carries_bag() -> bool:
	var player := UIManager.local_player as Player if UIManager != null else null
	if player == null or not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var bag := node as ItemPickup
		if bag != null and bag.net_carried_by == player.peer_id and bag.is_money_bag():
			return true
	return false


## The "Package the money" pin: on the unpacked stack in [param site] nearest
## [param from] (any one with no position given), or ZERO when all are bagged.
func next_stack_pin(site: HeistSite, from: Vector3) -> Vector3:
	var best: Node3D = null
	var best_d := INF
	for stack: Node3D in site.stack_nodes():
		if not bool(stack_state(site.site_id, stack.name).get("visible", false)):
			continue
		var d := stack.global_position.distance_squared_to(from) if from != Vector3.ZERO else 0.0
		if d < best_d:
			best_d = d
			best = stack
	return WorldWaypointLayer.anchor_of(best) if best != null else Vector3.ZERO


## The HQ pin: the bags first, then the crew still on the road.
func _deliver_label() -> String:
	return "Back to the drop-off" if _delivered_bags >= min_bags() else "Deliver the bags to HQ"


## Metres between printer racks (or loose printers) that still share one pin.
const PRINTER_CLUSTER_M := 4.0


## One spot per clump of printer racks and loose printers in [param site]:
## on the member nearest the clump's middle. A rack room gets one pin, not one
## per printer.
func printer_pins(site: HeistSite) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var left: Array[Node3D] = site.contraband_nodes()
	while not left.is_empty():
		var clump: Array[Node3D] = [left.pop_back()]
		var i := 0
		while i < clump.size():
			var at := clump[i].global_position
			for j in range(left.size() - 1, -1, -1):
				if left[j].global_position.distance_to(at) <= PRINTER_CLUSTER_M:
					clump.append(left[j])
					left.remove_at(j)
			i += 1
		var middle := Vector3.ZERO
		for node: Node3D in clump:
			middle += node.global_position
		middle /= float(clump.size())
		var best := clump[0]
		for node: Node3D in clump:
			if node.global_position.distance_to(middle) < best.global_position.distance_to(middle):
				best = node
		out.append(WorldWaypointLayer.anchor_of(best))
	return out


## The breach pin: on the site door nearest its `Door` marker (the panel's
## middle), else waist height over the marker.
func breach_pin(site: HeistSite) -> Vector3:
	var marker := site.door_position()
	var best: Node3D = null
	var best_d := 6.0
	for door: Node3D in site.site_doors():
		var d := WorldWaypointLayer.anchor_of(door).distance_to(marker)
		if d < best_d:
			best_d = d
			best = door
	if best == null:
		best = WorldWaypointLayer.door_near(marker, get_tree(), 4.0)
	return WorldWaypointLayer.anchor_of(best) if best != null else WorldWaypointLayer.anchor_spot(marker)


## The "Open Crate" pin while a planner order waits: on the crate itself.
func order_pin() -> Vector3:
	if not has_order() or order_collected():
		return Vector3.ZERO
	var crate := _find_order_crate() as Node3D
	if crate != null:
		return WorldWaypointLayer.anchor_of(crate)
	return WorldWaypointLayer.anchor_spot(_order.get("world", Vector3.ZERO))


# --------------------------------------------------------------------------
# Requests (any peer → host)
# --------------------------------------------------------------------------

## PLAN HEIST → ORDER. `basket` is {item_id: count}.
func request_order(heist_id: StringName, basket: Dictionary) -> void:
	if NetUtil.is_server(self):
		_server_order(heist_id, basket, UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_order.rpc_id(NetUtil.SERVER_ID, heist_id, _plain_basket(basket))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_order(heist_id: StringName, basket: Dictionary) -> void:
	if NetUtil.is_server(self):
		_server_order(heist_id, basket, _sender_player())


func request_unlock_neighbourhood(id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_unlock_neighbourhood(id, UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_unlock_neighbourhood.rpc_id(NetUtil.SERVER_ID, id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_unlock_neighbourhood(id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_unlock_neighbourhood(id, _sender_player())


func request_unlock_perk(id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_unlock_perk(id, UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_unlock_perk.rpc_id(NetUtil.SERVER_ID, id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_unlock_perk(id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_unlock_perk(id, _sender_player())


func request_start(heist_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_start(heist_id, UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_start.rpc_id(NetUtil.SERVER_ID, heist_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_start(heist_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_start(heist_id, _sender_player())


func request_abort() -> void:
	if NetUtil.is_server(self):
		_server_abort(UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_abort.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_abort() -> void:
	if NetUtil.is_server(self):
		_server_abort(_sender_player())


## Called by the [HeistReadyShelf] on the server (Interactable already routed it).
func server_toggle_ready(player: Player) -> void:
	if not NetUtil.is_server(self) or player == null:
		return
	if _phase != Phase.READY_CHECK:
		_tell(player, "Plan a heist on the computer first.", false)
		return
	var key := str(player.peer_id)
	if _ready_peers.has(key):
		_ready_peers.erase(key)
		_toast_all("%s is NOT READY." % player.display_name, false)
	else:
		_ready_peers[key] = true
		_toast_all("%s is READY." % player.display_name, true)
	_notify()
	_push_state()
	if all_ready():
		_begin()


## Called by a [HeistSite] on the server when a player body enters its volume.
func server_site_entered(site_id: StringName, _player: Node) -> void:
	if not NetUtil.is_server(self) or not is_running() or _breached:
		return
	if _heist_site_id() != site_id:
		return
	_breached = true
	_announce(&"heist_breach", "Breached %s" % active_heist_name())
	_notify()
	_push_state()


## Called by a [MoneyStack] on the server after the 3 s hold. [param stack]
## is that stack: one of the running site's that has no row in the run is
## added to it here ([method _adopt_stack]) instead of being turned away.
func server_pack_stack(site_id: StringName, stack_name: StringName, player: Player,
		stack: Node3D = null) -> void:
	if not NetUtil.is_server(self) or player == null:
		return
	var key := _stack_key(site_id, stack_name)
	if not _stacks.has(key) and stack != null:
		var adopted := _adopt_stack(stack)
		if not adopted.is_empty():
			site_id = adopted[0]
			stack_name = adopted[1]
			key = _stack_key(site_id, stack_name)
	if not _stacks.has(key):
		_tell(player, "Nothing to take here right now.", false)
		return
	if _heist_site_id() != site_id or not is_running():
		_tell(player, "Plan this heist at the HQ computer first.", false)
		return
	_pack_stack(site_id, stack_name, player)


## Server: [param safe] ([BankSafe]) was just drilled open. Every stack of
## the running heist inside it turns into its money bag on the spot, pinned
## in the safe's `BagHold` for the crew to take out (no hold-to-pack, and
## nothing dropped loose: bags spawned in front of the player used to land in
## the safe's walls and fall through the floor).
func server_safe_opened(safe: BankSafe) -> void:
	if not NetUtil.is_server(self) or safe == null or not is_running():
		return
	var site_id := _heist_site_id()
	var site := HeistSite.find(site_id, get_tree())
	if site == null:
		return
	for stack: Node3D in site.stack_nodes():
		var key := _stack_key(site_id, stack.name)
		if _stacks.has(key) and not bool((_stacks[key] as Dictionary).get("packed", false)) \
				and safe.holds_point(stack.global_position):
			_pack_stack(site_id, stack.name, null)


## Server, from [method BankSafe.on_drill_started]: a drill just went on
## [param safe]'s plate. On a heist row with `police_on_breach`
## ([method HeistCatalog.police_on_breach], the Midtown Bank) that trips the
## alarm: every standing crew member within [constant ALARM_REACH] of the site
## goes WANTED (lethal, [method PoliceChaseDirector.mark_wanted]) and stays so
## while inside it; chase units come under the job caps and pull up at the
## front door. Every safe breached marks the crew again. Other heists: nothing.
func server_safe_breached(safe: BankSafe) -> void:
	if not NetUtil.is_server(self) or safe == null or not is_running() or mission_running():
		return
	if not Catalog.police_on_breach(_heist):
		return
	var site_id := _heist_site_id()
	if site_id == &"" or HeistSite.site_of(safe) != site_id:
		return
	var site := HeistSite.find(site_id, get_tree())
	if site == null:
		return
	var first := not _alarm
	_alarm = true
	var directors := get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP)
	for player: Player in living_players():
		if not site.contains_point(player.global_position, ALARM_REACH):
			continue
		for dir: Node in directors:
			var chase := dir as PoliceChaseDirector
			if chase != null:
				chase.mark_wanted(player)
	if first:
		_toast_all("The alarm went off. The cops are on their way!", false)
		_notify()
		_push_state()


## Server: the stack becomes a `money_bag` worth its rolled value
## ([method _spawn_bag]); same count, pins and messages for every way in.
func _pack_stack(site_id: StringName, stack_name: StringName, player: Player) -> void:
	var key := _stack_key(site_id, stack_name)
	var row: Dictionary = _stacks[key]
	if bool(row.get("packed", false)):
		return
	row["packed"] = true
	_stacks[key] = row
	var value := int(row.get("value", 0))
	_spawn_bag(_stack_node(site_id, stack_name), value, player)
	_bags_total += 1
	_announce(&"heist_pack", "Packed %s  (%d/%d)" % [
		GameState.format_money(value), stacks_packed(), stacks_total()])
	if _all_packed():
		_announce(&"heist_pack_all", "All the money is bagged. Get it back to HQ.")
	elif stacks_packed() == min_bags():
		_announce(&"heist_pack_min",
			"Enough to call it: get %d bags back to HQ, or grab the rest first." % min_bags())
	_notify()
	_push_state()


## A heist (not a mission) is running on [param site_id] and the stacks
## there are its loot, rows or not.
func _takes_unlisted(site_id: StringName) -> bool:
	return site_id != &"" and is_running() and not mission_running() \
			and _heist_site_id() == site_id


## A stack with no row of its own is worth the run's average stack (the
## values rolled at the start), or an even share of the row's profit when
## the run has no rows at all. Every peer works it out from the same table.
func _spare_stack_value() -> int:
	var total := 0
	for row: Dictionary in _stacks.values():
		total += int(row.get("value", 0))
	if not _stacks.is_empty():
		return maxi(50, int(round(float(total) / _stacks.size() / 50.0)) * 50)
	var range_ := profit_range_for(_heist)
	var site := _site_for(_heist)
	var count := maxi(1, (site.call("stack_nodes") as Array).size()) if site != null else 1
	return maxi(50, int(round(float(range_.x + range_.y) * 0.5 / count / 50.0)) * 50)


## Server: [param stack] was held on but the run has no row for it. When it
## is the running site's loot (under its Loot, or standing inside it) it
## gets a row now, worth [method _spare_stack_value], and [code][site_id,
## stack_name][/code] of that row come back; otherwise an empty array.
## The run's table is rolled from the site's Loot at the start
## ([method _roll_stacks]); this keeps the loot takeable whenever the two
## fall out of step, with a warning in the log to find out why.
func _adopt_stack(stack: Node3D) -> Array:
	var site_id := _heist_site_id()
	if not _takes_unlisted(site_id) or not is_instance_valid(stack) or not stack.is_inside_tree():
		return []
	var own: StringName = stack.call(&"site_id") if stack.has_method(&"site_id") else &""
	if own != site_id and HeistSite.site_of(stack) != site_id:
		return []
	var key := _stack_key(site_id, stack.name)
	if not _stacks.has(key):
		push_warning("[Heists] %s: stack %s had no row in the run (%d rows), added" % [
			_heist, stack.get_path(), _stacks.size()])
		_stacks[key] = {"value": _spare_stack_value(), "packed": false}
	return [site_id, stack.name]


## Server: the [MoneyStack] node [param stack_name] of [param site_id], or null.
func _stack_node(site_id: StringName, stack_name: StringName) -> Node3D:
	var site := HeistSite.find(site_id, get_tree()) if is_inside_tree() else null
	if site == null:
		return null
	for stack: Node3D in site.stack_nodes():
		if stack.name == stack_name:
			return stack
	return null


## Server: the money bag for a packed stack. In a [BankSafe] it is pinned in
## the safe's hold ([method BankSafe.server_stow_bag]); anywhere else it is
## set down where the stack lay, or the nearest clear spot on the same
## surface ([method MoneyStack.bag_rest_pose]; the stack's box is gone first).
## Bags used to spawn 0.9 m in front of the packer at chest height: facing a
## safe, a table or a wall, that point sat in the furniture or a wall and the
## bag was shoved out under the floor. [param player] only matters for a
## stack with no node (old callers).
func _spawn_bag(stack: Node3D, value: int, player: Player) -> ItemPickup:
	var amount := maxi(1, value)
	if stack == null:
		if player == null:
			return null
		var front := player.global_position + Vector3.UP * 1.0 - player.global_basis.z * 0.9
		return WorldRuntime.spawn_pickup(MONEY_BAG, amount, front, Vector3.ZERO, -1, true) as ItemPickup
	if stack.has_method(&"refresh"):
		stack.call(&"refresh")
	var at := stack.global_position
	var safe := BankSafe.holding(at, get_tree())
	var bag := WorldRuntime.spawn_pickup(MONEY_BAG, amount, at + Vector3.UP * 0.2, Vector3.ZERO, -1, false) as ItemPickup
	if bag == null:
		return null
	if safe != null and safe.server_stow_bag(bag):
		return bag
	if safe == null and stack.has_method(&"bag_rest_pose"):
		bag.global_transform = stack.call(&"bag_rest_pose", bag)
	else:
		# A full safe: on the floor in front of its door.
		at = safe.front_spot() if safe != null else at
		bag.global_transform = Transform3D(Basis(Vector3.UP, stack.global_rotation.y),
			at + Vector3.UP * (bag.drop_extent_y() + 0.02))
	bag.reset_physics_interpolation()
	return bag


# --------------------------------------------------------------------------
# Server logic
# --------------------------------------------------------------------------

## Nothing to buy any more ([method neighbourhood_unlocked] is always true);
## kept so an older client's UNLOCK click is harmless.
func _server_unlock_neighbourhood(id: StringName, player: Player) -> void:
	if not NetUtil.is_server(self) or neighbourhood_unlocked(id):
		return
	_tell(player, neighbourhood_unlock_blocker(id), false)


func _server_unlock_perk(id: StringName, player: Player) -> void:
	if not NetUtil.is_server(self) or perk_unlocked(id):
		return
	var why := perk_blocker(id)
	if not why.is_empty():
		_tell(player, why, false)
		return
	var price := Perks.price(id)
	if price > 0 and not GameState.bank_try_spend(price):
		_tell(player, "Need %s in the family bank." % GameState.format_money(price), false)
		return
	_perks[String(id)] = true
	_toast_all("%s unlocked." % String(Perks.perk(id).get("name", "Perk")), true)
	_notify()
	_push_state()


func _server_order(heist_id: StringName, basket_in: Dictionary, player: Player) -> void:
	if not NetUtil.is_server(self) or not Catalog.has_heist(heist_id):
		return
	var locked := heist_lock_reason(heist_id)
	if not locked.is_empty():
		_tell(player, locked, false)
		return
	var basket := _plain_basket(basket_in)
	if basket.is_empty():
		_tell(player, "The basket is empty.", false)
		return
	for item_key: Variant in basket:
		var item_id := StringName(item_key)
		if item_locked(item_id):
			_tell(player, "%s is locked. Unlock it in PERKS first." % ItemDB.display_name(item_id), false)
			return
	if has_order() and not order_collected():
		_tell(player, "Collect the last order before placing another.", false)
		return
	var spot := _pick_order_spot()
	if spot == null:
		_tell(player, "No drop spot placed. Add a heist_order_drop socket.", false)
		return
	var total := basket_total(basket)
	if not GameState.bank_try_spend(total):
		_tell(player, "Not enough in the family bank (%s). Deposit at the ATM."
			% GameState.format_money(total), false)
		return
	_clear_order_crate()
	var crate := WorldRuntime.spawn_order_crate(spot.global_position + Vector3.UP * 0.15, basket)
	_order_crate = crate
	_order = {
		"heist": String(heist_id),
		"world": spot.global_position,
		"items": basket.duplicate(),
		"left": 1 if crate != null else 0,
	}
	_toast_all("Order placed for %s. Open the crate at the drop." % GameState.format_money(total), true)
	_notify()
	_push_state()


func _server_start(heist_id: StringName, player: Player) -> void:
	if not NetUtil.is_server(self):
		return
	_tick_crew_gear()
	var why := start_blocker(heist_id)
	if not why.is_empty():
		_tell(player, why, false)
		return
	_heist = heist_id
	_phase = Phase.READY_CHECK
	_ready_peers.clear()
	_breached = false
	_stacks.clear()
	_delivered_bags = 0
	_delivered_cash = 0
	_bags_total = 0
	_waves_done = 0
	_wave_timer = -1.0
	_timed_out = false
	_toast_all("%s planned: %s. Everyone ready up at the metal shelf."
		% ["Mission" if Catalog.is_mission(heist_id) else "Heist", active_heist_name()], true)
	_notify()
	_push_state()


func _server_abort(player: Player) -> void:
	if not NetUtil.is_server(self) or _phase == Phase.IDLE:
		return
	var was := active_heist_name()
	var id := _heist
	# Called off: bags left behind go, and the site's doors shut and relock.
	_cleanup_site()
	_stop_run()
	_note_run_failed(id, "aborted")
	_toast_all("%s called off the %s heist." % [
		player.display_name if player != null else "The host", was], false)
	_evacuate_shut_sites()
	_respawn_crew(false)
	_notify()
	_push_state()


func _begin() -> void:
	if Catalog.is_mission(_heist):
		_begin_mission()
		return
	var heist := Catalog.heist(_heist)
	var site := _site_for(_heist)
	if heist.is_empty() or site == null:
		_server_abort(null)
		return
	_phase = Phase.ACTIVE
	_note_run_start()
	var hours := hours_for(_heist)
	_ends_at = GameState.clock() + hours / 24.0
	_breached = false
	_alarm = false
	_timed_out = false
	_roll_stacks(site)
	if site.has_method("on_heist_started"):
		site.call("on_heist_started")
	_notify()
	_push_state()
	_announce_started()


## All ready on a territory mission: clock on, [MissionRunner] builds the job.
func _begin_mission() -> void:
	_phase = Phase.ACTIVE
	_note_run_start()
	_stacks.clear()
	_bags_total = 0
	_delivered_bags = 0
	_delivered_cash = 0
	var hours := hours_for(_heist)
	_ends_at = GameState.clock() + hours / 24.0
	_breached = true
	_timed_out = false
	if not missions.begin(_heist):
		_server_abort(null)
		return
	_notify()
	_push_state()
	_announce_started()


## Server: tells every peer (itself included) the run just went live, after
## the state push so clients already show it ACTIVE.
func _announce_started() -> void:
	_rpc_started(_heist)
	if multiplayer.multiplayer_peer != null:
		_rpc_started.rpc(_heist)


## Server: the run goes live; remember the household's WANTED record from
## before it ([member _wanted_before_run]).
func _note_run_start() -> void:
	_wanted_before_run = WorldEvents.last_wanted if WorldEvents != null else -1.0


func _roll_stacks(site: Node) -> void:
	_stacks.clear()
	var nodes: Array = site.call("stack_nodes")
	if nodes.is_empty():
		return
	var range_ := Catalog.profit_range(_heist)
	var total := randi_range(mini(range_.x, range_.y), maxi(range_.x, range_.y))
	total = int(round(float(total) * profit_multiplier()))
	# Split into uneven, round-ish stacks that still sum to `total`.
	var weights: Array[float] = []
	var sum := 0.0
	for _n in nodes.size():
		var w := randf_range(0.6, 1.4)
		weights.append(w)
		sum += w
	var handed := 0
	for i in nodes.size():
		var stack := nodes[i] as Node
		var value := int(round(float(total) * weights[i] / sum / 50.0)) * 50
		if i == nodes.size() - 1:
			value = total - handed
		value = maxi(50, value)
		handed += value
		_stacks[_stack_key(StringName(site.get("site_id")), stack.name)] = {
			"value": value, "packed": false}


func _physics_process(delta: float) -> void:
	# The title-screen world runs offline as its own server: no household
	# ticks there (orders, spawns, polls) between sessions.
	if not NetUtil.is_server(self) or not Net.is_online():
		return
	if not _wave_queue.is_empty():
		_spawn_wave_member()
	_tick_left -= delta
	if _tick_left > 0.0:
		return
	_tick_left = TICK
	_tick_order()
	_tick_crew_gear(false)
	if not is_running() or _crew_hold:
		return
	if mission_running():
		_tick_mission()
		return
	_tick_timer()
	_tick_return()
	_tick_dropoff()
	_tick_crew_home()
	_tick_rivals(TICK)
	_fail_if_wiped()
	if not is_running():
		return
	_tick_complete()


## Territory mission tick: the clock, the bag rules for the van job, the
## mission's own rules, then a wipe check.
func _tick_mission() -> void:
	if _fail_at_ms > 0:
		# The bombs went up on the clock: nothing else moves until it fails.
		if Time.get_ticks_msec() >= _fail_at_ms:
			_fail_at_ms = 0
			finish_mission(false, "OUT OF TIME")
		return
	_tick_timer()
	if not mission_running():
		return
	if missions.uses_bags():
		_tick_dropoff()
		_tick_crew_home()
	missions.tick(TICK)
	if not mission_running():
		return
	_fail_if_wiped()
	if mission_running() and missions.uses_bags():
		_tick_complete()


## Server: recounts the crew's gear while nothing runs; peers hear when the
## counts move.
func _tick_crew_gear(force: bool = true) -> void:
	if not is_idle():
		return
	var players := get_tree().get_nodes_in_group(&"player")
	var size := maxi(1, players.size())
	# The 0.4 s tick recounts only when a bag, a worn piece or a magazine
	# changed: the count walks every requirement of every row over every slot.
	var sig := size
	for node: Node in players:
		var player := node as Player
		if player != null and player.inventory != null:
			sig = hash([sig, player.get_instance_id(), player.inventory.slots, player.equipped_worn, player.mag_ammo])
	# is_same: a reset, a load or a peer push put a new dictionary there.
	if not force and sig == _crew_gear_sig and is_same(_crew_gear, _crew_gear_counted):
		return
	_crew_gear_sig = sig
	var gear := _count_crew_gear(players)
	_crew_gear_counted = _crew_gear
	if gear == _crew_gear and size == _crew_size:
		return
	_crew_gear = gear
	_crew_gear_counted = gear
	_crew_size = size
	_notify()
	if multiplayer.multiplayer_peer != null:
		_rpc_crew_gear.rpc(_crew_gear, _crew_size)


## Paid units of every catalog requirement id across [param players]' bags,
## plus the armor they wear. A better piece counts for the plainer row
## ([constant HeistCatalog.GEAR_STAND_INS]: a medium vest for a vest, an
## advanced lockpick for a lockpick). A gun row counts every gun the crew
## carries, a rounds row the rounds of every gun the crew carries, the ones
## loaded in the guns too ([method HeistCatalog.gear_class]): a shotgun and a
## rifle cover "2 pistols", their shells and rounds the pistol rounds. Nothing
## is taken at START: the picks stay in the bags and snap one by one on the job.
func _count_crew_gear(players: Array[Node]) -> Dictionary:
	var out: Dictionary = {}
	for row: Dictionary in Catalog.heists():
		for req: Variant in row.get("requirements", []):
			if typeof(req) == TYPE_DICTIONARY:
				out[String((req as Dictionary).get("id", ""))] = 0
	var crew: Array[Player] = []
	for node: Node in players:
		var player := node as Player
		if player != null and is_instance_valid(player) and player.inventory != null:
			crew.append(player)
	# Guns first: how many, and which rounds they fire (loaded rounds count).
	var guns := 0
	var rounds := 0
	var fired: Dictionary = {} ## rounds id -> true
	for player: Player in crew:
		var carried: Dictionary = {} ## gun id -> true
		for slot: Dictionary in player.inventory.slots:
			if slot.is_empty() or not Inventory.unpaid_of(slot).is_empty():
				continue
			var gun := ItemDB.get_item(StringName(slot.get("id", &"")))
			if gun != null and gun.is_gun():
				guns += int(slot.get("count", 0))
				carried[gun.id] = true
		for id: StringName in carried:
			var ammo := ItemDB.get_item(id).ammo_item_id
			if ammo != &"":
				fired[ammo] = true
				rounds += player.magazine_rounds(id)
	for player: Player in crew:
		for ammo: StringName in fired:
			rounds += player.inventory.paid_count(ammo)
	for key: String in out:
		var kind := Catalog.gear_class(StringName(key))
		if kind == Catalog.GEAR_GUN:
			out[key] = guns
			continue
		if kind == Catalog.GEAR_ROUNDS:
			out[key] = rounds
			continue
		for player: Player in crew:
			var ids: Array = [StringName(key)]
			ids.append_array(Catalog.GEAR_STAND_INS.get(StringName(key), []))
			for id: StringName in ids:
				out[key] = int(out[key]) + player.inventory.paid_count(id) + _worn_count(player, id)
	return out


## 1 when [param player] wears [param id] in its armor slot, else 0.
func _worn_count(player: Player, id: StringName) -> int:
	var item := ItemDB.get_item(id) if ItemDB != null else null
	if item == null or not item.is_armor():
		return 0
	return 1 if player.worn_id(int(item.armor_slot)) == String(id) else 0


@rpc("authority", "call_remote", "reliable")
func _rpc_crew_gear(gear: Dictionary, size: int) -> void:
	_crew_gear = gear.duplicate()
	_crew_size = maxi(1, size)
	_notify()


## Server, dev and smoke only: tops [param player]'s bag up to the row's
## minimum gear so START goes through (tests and capture runs).
func dev_grant_gear(heist_id: StringName, player: Player) -> void:
	if not NetUtil.is_server(self) or player == null or player.inventory == null:
		return
	_tick_crew_gear()
	var short := missing_gear(heist_id)
	for id: Variant in short:
		var give := StringName(id)
		if Catalog.gear_class(give) == Catalog.GEAR_ROUNDS:
			give = _rounds_for(player, give)
		player.inventory.add(give, int(short[id]))
	_tick_crew_gear()


## Rounds [param player] can fire: [param wanted] when a gun in the bag takes
## it, else the first carried gun's rounds, else [param wanted].
func _rounds_for(player: Player, wanted: StringName) -> StringName:
	var first := &""
	for i in player.inventory.slots.size():
		var gun := ItemDB.get_item(player.inventory.slot_id(i))
		if gun == null or not gun.is_gun() or gun.ammo_item_id == &"":
			continue
		if gun.ammo_item_id == wanted:
			return wanted
		if first == &"":
			first = gun.ammo_item_id
	return first if first != &"" else wanted


func _tick_order() -> void:
	if not has_order() or order_collected():
		return
	var left := 0
	if is_instance_valid(_order_crate) and not _order_crate.is_queued_for_deletion():
		if _order_crate.has_method("is_empty") and not bool(_order_crate.call("is_empty")):
			left = 1
	else:
		_order_crate = _find_order_crate()
		if _order_crate != null and _order_crate.has_method("is_empty") \
				and not bool(_order_crate.call("is_empty")):
			left = 1
	if left != int(_order.get("left", 0)):
		_order["left"] = left
		if left <= 0:
			_announce(&"heist_order", "Gear collected")
		_notify()
		_push_state()


func _on_order_crate_changed() -> void:
	_tick_left = 0.0


## Runs through ACTIVE and RETURN: the clock only stops at the HQ finish.
func _tick_timer() -> void:
	if not is_running() or _timed_out or clock_stopped():
		return
	if GameState.clock() < _ends_at:
		return
	_timed_out = true
	if mission_running():
		# Missions just fail on the clock; only heists bring the cops. Rigged
		# Cars first sets off every bomb still armed, for real (players close
		# get hurt like by any blast), and fails [constant BOMBS_FAIL_DELAY] later.
		if missions.detonate_all() > 0:
			_fail_at_ms = Time.get_ticks_msec() + int(BOMBS_FAIL_DELAY * 1000.0)
			return
		finish_mission(false, "OUT OF TIME")
		return
	var directors := get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP)
	if directors.is_empty():
		push_warning("Heists: timer ran out but no PoliceChaseDirector is in the world.")
	# The alarm alone is UNDER ARREST; a crew that fired during the run
	# ([method PoliceChaseDirector.job_gunfire]) is WANTED.
	for player: Player in living_players():
		for dir: Node in directors:
			var chase := dir as PoliceChaseDirector
			if chase != null:
				chase.mark_crime(player, chase.job_gunfire())
	_phase = Phase.RETURN
	_fail_notice("Time's up. The cops know your faces — get the bags home.")
	_notify()
	_push_state()


## ACTIVE → RETURN once enough stacks are bagged and nobody is left inside.
## The timer keeps running; the label just points the crew home.
func _tick_return() -> void:
	if _phase != Phase.ACTIVE or stacks_packed() < min_bags():
		return
	var site := _site_for(_heist)
	if site != null and not (site.call("players_inside") as Array).is_empty():
		return
	_phase = Phase.RETURN
	_toast_all("Clear of the site. The clock is still running — get the bags to HQ.", true)
	_notify()
	_push_state()


## Server: every money bag in the drop-off area banks, however it got there
## ([method bag_in_dropoff]): set down or thrown in, carried in by hand (it
## leaves the hands), or riding in any car's trunk or cargo bay parked over
## it. No vehicle is special (the First Job van used to be the only way the
## guided run pointed home).
func _tick_dropoff() -> void:
	var banked := 0
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var bag := node as ItemPickup
		if bag == null or bag.item_id != MONEY_BAG or bag.is_queued_for_deletion():
			continue
		if not bag_in_dropoff(bag) or not _out_of_hands(bag):
			continue
		banked += _bank_bag(bag)
	if banked > 0:
		_announce(&"heist_deliver", "Banked %s  (%d/%d bags)" % [
			GameState.format_money(banked), _delivered_bags, maxi(_bags_total, 1)])
		Sfx.play_ui(&"money", -12.0)
		_notify()
		_push_state()


func _bank_bag(bag: ItemPickup) -> int:
	var value := maxi(0, bag.count)
	if bag.has_meta(&"cargo_hold"):
		var hold: Variant = bag.get_meta(&"cargo_hold")
		if is_instance_valid(hold) and hold is Node and (hold as Node).has_method("release"):
			(hold as Node).call("release", bag)
	bag.queue_free()
	GameState.bank_add(value)
	_delivered_bags += 1
	_delivered_cash += value
	return value


## Metres past the yard box (the `kastel_dropoff` [GangZone], KastelYard) that
## still count: a bag lying on its edge overlaps it.
const DROP_ZONE_MARGIN := 0.6
## A car whose middle is this much further out still overlaps the drop-off
## area (half a car): what rides in its trunk or cargo bay is delivered.
const DROP_CAR_MARGIN := 2.5


## The Kastel drop-off area: within [constant DROP_RADIUS] of the
## `kastel_dropoff` socket, or inside the yard's `kastel_dropoff` [GangZone]
## box (plus [constant DROP_ZONE_MARGIN]); [param margin] widens both.
func in_dropoff(at: Vector3, margin: float = 0.0) -> bool:
	if not is_inside_tree():
		return false
	var drop := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, get_tree())
	if drop != Vector3.ZERO and at.distance_to(drop) <= DROP_RADIUS + margin:
		return true
	var yard := GangZone.find(QuestSocket.KASTEL_DROPOFF, get_tree())
	var shape := yard.get_node_or_null(^"Shape") as CollisionShape3D if yard != null else null
	var box := shape.shape as BoxShape3D if shape != null else null
	if box == null:
		return false
	var local := shape.global_transform.affine_inverse() * at
	var half := box.size * 0.5 + Vector3.ONE * (DROP_ZONE_MARGIN + margin)
	return absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z


## [param bag] is in the drop-off area: lying or held in it, or stowed in a
## car (any car) that overlaps it.
func bag_in_dropoff(bag: ItemPickup) -> bool:
	if bag == null or not is_instance_valid(bag):
		return false
	if in_dropoff(bag.global_position) or in_dropoff(_bag_anchor(bag)):
		return true
	var car := _bag_vehicle(bag)
	return car != null and in_dropoff(car.global_position, DROP_CAR_MARGIN)


## The vehicle whose trunk or cargo bay holds [param bag], or null.
static func _bag_vehicle(bag: ItemPickup) -> Vehicle:
	if not bag.has_meta(&"cargo_hold"):
		return null
	var hold: Variant = bag.get_meta(&"cargo_hold")
	if not is_instance_valid(hold) or not (hold is Node):
		return null
	var node := hold as Node
	while node != null and not (node is Vehicle):
		node = node.get_parent()
	return node as Vehicle


## Server: nobody holds [param bag] any more (true): it was loose, or it just
## left its carrier's hands ([method CarryController.take_holding]). False
## when its carrier can't be found holding it.
func _out_of_hands(bag: ItemPickup) -> bool:
	if bag.net_carried_by == 0:
		return true
	var player := _carrier_of(bag)
	if player == null:
		return false
	player.carry.take_holding()
	return true


## The player whose hands hold [param bag] on the host, or null.
func _carrier_of(bag: ItemPickup) -> Player:
	var player := NetUtil.player_for_peer(bag.net_carried_by)
	if player != null and player.carry != null and player.carry.holding == bag:
		return player
	return null


## Where a bag really is: cargo bags ride with their vehicle, a bag in the
## hands goes where its carrier goes (a client's held copy is posed by that
## client; the host's copy can lag behind).
func _bag_anchor(bag: ItemPickup) -> Vector3:
	if bag.net_carried_by != 0:
		var carrier := _carrier_of(bag)
		if carrier != null:
			return carrier.global_position
	if bag.has_meta(&"cargo_hold"):
		var hold: Variant = bag.get_meta(&"cargo_hold")
		if is_instance_valid(hold) and hold is Node3D:
			return (hold as Node3D).global_position
	return bag.global_position


## Nothing finishes until every connected crew member still standing is back
## at the drop-off ([method crew_at_hq]); the dead and the downed don't hold
## it up. Then: every bag is home, or at least [method min_bags] are banked or
## lying in the yard (loose, in anyone's hands, or in any parked car's trunk
## or cargo). Yard bags are banked on the way out, a held one straight out of
## the hands. (A run used to end the moment the last bag banked, with half
## the crew still on the road; a bag in the hands used to hold the finish.)
func _tick_complete() -> void:
	if not is_running() or not crew_at_hq():
		return
	if _delivered_bags > 0 and _all_packed() and _delivered_bags >= _bags_total:
		_complete()
		return
	var drop := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, get_tree())
	var yard: Array[ItemPickup] = []
	var stuck := false
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var bag := node as ItemPickup
		if bag == null or bag.item_id != MONEY_BAG or bag.is_queued_for_deletion():
			continue
		if _bag_anchor(bag).distance_to(drop) > HQ_RADIUS and not bag_in_dropoff(bag):
			continue
		if bag.net_carried_by != 0 and _carrier_of(bag) == null:
			# Held by someone the host can't take it from (yet): wait a tick.
			stuck = true
			break
		yard.append(bag)
	if not stuck and _delivered_bags + yard.size() >= min_bags():
		for bag: ItemPickup in yard:
			if _out_of_hands(bag):
				_bank_bag(bag)
		_complete()
		return
	if _delivered_bags <= 0:
		return
	# Lost a bag somewhere? Finish when none are left in the world.
	if not _all_packed():
		return
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var bag := node as ItemPickup
		if bag != null and bag.item_id == MONEY_BAG and not bag.is_queued_for_deletion():
			return
	_complete()


func _complete() -> void:
	if mission_running():
		finish_mission(true, "")
		return
	var heist := Catalog.heist(_heist)
	var crew := _crew_rows()
	var time_left := 0.0 if _timed_out else clampf(hours_left() / maxf(hours_for(_heist), 0.01), 0.0, 1.0)
	var profit_max := maxi(profit_range_for(_heist).y, 1)
	var recap := {
		"heist": String(_heist),
		"name": active_heist_name(),
		"cash": _delivered_cash,
		"bags": _delivered_bags,
		"bags_total": maxi(_bags_total, _delivered_bags),
		"profit_max": profit_max,
		"respect": Catalog.respect(_heist),
		"items": _collect_loot_recap(),
		"crew": crew,
		"time_left": time_left,
		# What the red timer read at the finish (in-game hours), for the recap.
		"hours_left": 0.0 if _timed_out else hours_left(),
		"timed_out": _timed_out,
		"seconds": SUMMARY_SECONDS,
	}
	recap["score"] = score_for(recap)
	recap["grade"] = grade_for(int(recap["score"]))
	if Gangs != null and Catalog.respect(_heist) > 0:
		Gangs.add_respect(Gangs.family_id(), Catalog.respect(_heist))
	_completed[String(_heist)] = times_completed(_heist) + 1
	_site_done[String(heist.get("site", ""))] = GameState.clock()
	if Gangs != null:
		Gangs.report(&"heist_completed", {"heist": _heist, "cash": _delivered_cash})
	# Bags left behind are worthless once the run is over; the apartment goes
	# back to its authored state for the next visit.
	_cleanup_site()
	# The job is over, in on time or late: the heat is off.
	_stand_down_job()
	_stop_run()
	# Every screen plays the HEIST COMPLETE summary; nobody moves, bleeds or
	# takes damage until it ends and the crew wakes up at Kastel HQ.
	_summary_until_ms = Time.get_ticks_msec() + int(SUMMARY_SECONDS * 1000.0)
	recap["parked"] = park_ride_home()
	_notify()
	_push_state()
	_rpc_completed(recap)
	if multiplayer.multiplayer_peer != null:
		_rpc_completed.rpc(recap)
	_send_crew_home_after_summary()


## Server, as the summary starts: the crew's ride home near the line-up is
## parked behind the crew, stopped and slightly turned, instead of rolling on
## through the shot ([method CribParking.park_behind_lineup]). Returns the
## parked cars' paths for the recap (`parked`): the summary keeps those in
## the shot ([HeistSummaryWindow]).
func park_ride_home() -> Array:
	var paths: Array = []
	if not NetUtil.is_server(self) or not is_inside_tree():
		return paths
	for car: Vehicle in CribParking.park_behind_lineup(get_tree()):
		paths.append(String(car.get_path()))
	return paths


# --------------------------------------------------------------------------
# Territory missions ([MissionRunner] calls these on the server)
# --------------------------------------------------------------------------

## Server: the live mission's state changed; redraw and replicate.
func mission_changed() -> void:
	if not NetUtil.is_server(self):
		return
	_notify()
	_push_state()


## Server: an OBJECTIVE banner on every peer.
func announce_mission(id: StringName, text: String) -> void:
	_announce(id, text)


## Server: a toast on every peer.
func toast_all(text: String, good: bool) -> void:
	_toast_all(text, good)


## Server: the van job's money bags, packed from the start. [Heists] banks
## them at HQ and finishes the job like a heist ([method min_bags]).
func register_mission_bags(values: Array[int]) -> void:
	_stacks.clear()
	for i in values.size():
		_stacks["mission/bag%d" % i] = {"value": values[i], "packed": true}
	_bags_total = values.size()


## Server: the live mission is over. [param success] pays the row (the van
## job pays what its bags banked) and its respect. Either way every peer
## plays the parking-lot summary, MISSION COMPLETE or MISSION FAILED with
## [param reason] (a few caps words for the card), and the crew wakes up at
## Kastel HQ when it ends.
func finish_mission(success: bool, reason: String) -> void:
	if not NetUtil.is_server(self) or not mission_running() or summary_playing():
		return
	var id := _heist
	var bags := missions.uses_bags()
	var time_left := 0.0
	if success:
		time_left = clampf(hours_left() / maxf(hours_for(id), 0.01), 0.0, 1.0)
	var cash := _delivered_cash if bags else 0
	var respect := 0
	if success:
		if not bags:
			var range_ := profit_range_for(id)
			var rolled := randi_range(mini(range_.x, range_.y), maxi(range_.x, range_.y))
			cash = maxi(50, int(round(float(rolled) / 50.0)) * 50)
			GameState.bank_add(cash)
		respect = Catalog.respect(id)
		if Gangs != null and respect > 0:
			Gangs.add_respect(Gangs.family_id(), respect)
		_completed[String(id)] = times_completed(id) + 1
		_site_done[_cooldown_key(id)] = GameState.clock()
		if Gangs != null:
			Gangs.report(&"mission_completed", {"mission": id, "cash": cash})
	var stat := missions.stat_line()
	if not success:
		stat = {"label": "WHAT HAPPENED", "value": reason}
	var items: Array = _collect_loot_recap() if bags else []
	if not bags and cash > 0:
		items.append({"id": String(GameState.CASH_ID), "count": cash})
	var recap := {
		"heist": String(id),
		"name": active_heist_name(),
		"kind": String(Catalog.kind_of(id)),
		"header": "MISSION COMPLETE" if success else "MISSION FAILED",
		"failed": not success,
		"reason": reason,
		"cash": cash,
		"bags": _delivered_bags,
		"bags_total": maxi(_bags_total, _delivered_bags),
		"profit_max": maxi(profit_range_for(id).y, 1),
		"respect": respect,
		"items": items,
		"crew": _crew_rows(),
		"time_left": time_left,
		"hours_left": hours_left() if success else 0.0,
		"timed_out": reason == "OUT OF TIME",
		"seconds": SUMMARY_SECONDS,
	}
	if not stat.is_empty():
		recap["stat_label"] = String(stat.get("label", ""))
		recap["stat_value"] = String(stat.get("value", ""))
	recap["score"] = score_for(recap) if success else 0
	recap["grade"] = grade_for(int(recap["score"])) if success else "F"
	# Story rows wait on a mission pulled off now (`mission_done`); a failed
	# one winds them back like a heist that went wrong (`heist_failed`).
	if success:
		if QuestLog != null:
			QuestLog.note_event(&"mission_done", {"heist": id})
	else:
		_note_run_failed(id, "failed")
	# Nobody takes damage from here on: a bomb still armed now (the clock beat
	# [method _tick_timer] already set them off) only goes up for show.
	_summary_until_ms = Time.get_ticks_msec() + int(SUMMARY_SECONDS * 1000.0)
	if not success and reason == "OUT OF TIME":
		missions.detonate_all()
	_cleanup_site(success)
	# Done or failed, the job is over: the heat is off.
	_stand_down_job()
	_stop_run()
	recap["parked"] = park_ride_home()
	_notify()
	_push_state()
	_rpc_completed(recap)
	if multiplayer.multiplayer_peer != null:
		_rpc_completed.rpc(recap)
	_send_crew_home_after_summary()


## Who pulled it off: name and whether they were down (dead or downed) at the
## finish. The summary builds its line-up from these.
func _crew_rows() -> Array:
	var rows: Array = []
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not is_instance_valid(player):
			continue
		rows.append({"peer": player.peer_id, "name": player.display_name, "down": player.is_dead()})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["peer"]) < int(b["peer"]))
	return rows


## 0..100. Cash brought home against the job's best case counts most, then how
## much of the crew made it, then how much clock was left.
static func score_for(recap: Dictionary) -> int:
	var cash := clampf(float(recap.get("cash", 0)) / maxf(float(recap.get("profit_max", 1)), 1.0), 0.0, 1.0)
	var crew: Array = recap.get("crew", [])
	var standing := 0
	for row: Variant in crew:
		if typeof(row) == TYPE_DICTIONARY and not bool((row as Dictionary).get("down", false)):
			standing += 1
	var alive := float(standing) / float(maxi(crew.size(), 1)) if not crew.is_empty() else 1.0
	var clock := 0.0 if bool(recap.get("timed_out", false)) else clampf(float(recap.get("time_left", 0.0)), 0.0, 1.0)
	return roundi(100.0 * (cash * 0.55 + alive * 0.25 + clock * 0.2))


static func grade_for(score: int) -> String:
	if score >= 90:
		return "S"
	if score >= 75:
		return "A"
	if score >= 60:
		return "B"
	if score >= 45:
		return "C"
	return "D"


## Server: while the summary fades out, move everyone (the dead and downed
## too, back on their feet) into Kastel HQ.
func _send_crew_home_after_summary() -> void:
	_summary_token += 1
	var token := _summary_token
	await get_tree().create_timer(SUMMARY_SECONDS - SUMMARY_FADE).timeout
	if token == _summary_token:
		send_crew_home()


## Server: stop the summary now (smoke tests, a dev skip). [param send_home]
## still moves the crew into Kastel HQ.
func end_summary(send_home: bool = true) -> void:
	_summary_token += 1
	_summary_until_ms = 0
	if send_home:
		send_crew_home()
	_stand_down_home = false


## Server, at a run's end (a heist in on time or late, a mission done or
## failed, a wipe): WANTED drops for every player now and again when the
## crew is sent home after the summary or the wipe hold (a witness or a cop
## may still be busy meanwhile). The job's heat is struck from the police
## visit's record too ([member _wanted_before_run]). A call-off keeps it.
func _stand_down_job() -> void:
	_stand_down_home = true
	stand_down_police()
	if WorldEvents != null:
		WorldEvents.last_wanted = _wanted_before_run


## Server: every player's WANTED drops and the cops after them stand down
## ([method PoliceChaseDirector.clear_all_wanted]).
func stand_down_police() -> void:
	if not NetUtil.is_server(self) or not is_inside_tree():
		return
	for dir: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		if dir.has_method(&"clear_all_wanted"):
			dir.call(&"clear_all_wanted")


func send_crew_home() -> void:
	if not is_inside_tree():
		return
	if _stand_down_home:
		_stand_down_home = false
		stand_down_police()
	var players: Array[Player] = []
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and is_instance_valid(player):
			players.append(player)
	players.sort_custom(func(a: Player, b: Player) -> bool: return a.peer_id < b.peer_id)
	var spots := _home_spots(players.size())
	for i in players.size():
		var spot: Transform3D = spots[i]
		players[i].respawn_at(spot.origin, spot.basis.get_euler().y)
	bring_cars_home()


## Server: the household's own cars left out on the job (the bomb jobs' garage
## roof, a mission yard) are parked on the crib's street ([CribParking]).
## Runs with [method send_crew_home], under the summary's fade, once the crew
## is out of every car; a car with someone still aboard stays put.
func bring_cars_home() -> Array[Vehicle]:
	if not NetUtil.is_server(self) or not is_inside_tree():
		return [] as Array[Vehicle]
	var moved := CribParking.bring_cars_home(get_tree())
	if not moved.is_empty():
		_toast_all(CribParking.HOME_TEXT, true)
	return moved


## Standing spots inside Kastel HQ: `kastel_spawn` sockets, spread sideways
## when the crew outnumbers them. Falls back to the dropoff yard.
func _home_spots(count: int) -> Array:
	var anchors: Array[Node3D] = QuestSocket.all_of(QuestSocket.KASTEL_SPAWN, get_tree())
	if anchors.is_empty():
		var drop := QuestSocket.first_of(QuestSocket.KASTEL_DROPOFF, get_tree())
		if drop != null:
			anchors.append(drop)
	var out: Array = []
	for i in count:
		var base := anchors[i % anchors.size()].global_transform if not anchors.is_empty() \
			else Transform3D(Basis.IDENTITY, WorldRuntime.current.default_spawn_position())
		var lap := i / maxi(anchors.size(), 1)
		var side := base.basis.x.normalized() * (float(lap) * 1.1 * (1.0 if lap % 2 == 1 else -1.0))
		out.append(Transform3D(base.basis.orthonormalized(), base.origin + side + Vector3.UP * 0.2))
	return out


## Stolen goods sitting at HQ: loot ids in the bags of players near the
## dropoff plus loose loot pickups in the yard. Money bags are listed as cash.
func _collect_loot_recap() -> Array:
	var tally: Dictionary = {}
	var loot := Catalog.loot_ids(_heist)
	var drop := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, get_tree())
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.inventory == null:
			continue
		if drop != Vector3.ZERO and player.view_position().distance_to(drop) > HQ_RADIUS:
			continue
		for id: StringName in loot:
			var n := player.inventory.count_of(id)
			if n > 0:
				tally[id] = int(tally.get(id, 0)) + n
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var pickup := node as ItemPickup
		if pickup == null or not loot.has(pickup.item_id):
			continue
		if drop != Vector3.ZERO and pickup.global_position.distance_to(drop) > HQ_RADIUS:
			continue
		tally[pickup.item_id] = int(tally.get(pickup.item_id, 0)) + pickup.count
	var out: Array = []
	if _delivered_cash > 0:
		out.append({"id": String(GameState.CASH_ID), "count": _delivered_cash})
	for id: Variant in tally:
		out.append({"id": String(id), "count": int(tally[id])})
	return out


## Every peer: the HUD plays the HEIST COMPLETE summary cinematic from this.
@rpc("authority", "call_remote", "reliable")
func _rpc_completed(recap: Dictionary) -> void:
	heist_completed.emit(recap)


func _fail_if_wiped() -> void:
	if not NetUtil.is_server(self) or not is_running() or _crew_hold:
		return
	var total := 0
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		if node is Player and is_instance_valid(node):
			total += 1
	if total <= 0 or not living_players().is_empty():
		return
	_wipe()


func _wipe() -> void:
	if not NetUtil.is_server(self) or not is_running() or _crew_hold:
		return
	if mission_running():
		for node: Node in get_tree().get_nodes_in_group(&"player"):
			var down := node as Player
			if down != null and down.is_downed():
				down.bleed_out()
		finish_mission(false, "CREW DOWN")
		return
	# The tutorial job's first run still spares the crew's gear
	# ([method keeps_items_on_death]), but a wipe ends it like any other run.
	var forgiven := forgiving_run()
	var id := _heist
	var info := {
		"heist": String(_heist),
		"name": active_heist_name(),
		"gear_safe": forgiven,
		"cash": _undelivered_cash(),
	}
	_crew_hold = true
	# Nobody is left standing to revive the downed: they die with the crew.
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var downed := node as Player
		if downed != null and downed.is_downed():
			downed.bleed_out()
	# The run is over: bags, site, reinforcements and clock all go, and the
	# crew has to plan it again from the Mission Planner.
	_cleanup_site()
	_clear_wave_npcs()
	if forgiven:
		_relocate_first_van()
	_stand_down_job()
	_stop_run()
	_note_run_failed(id, "wiped")
	_announce_wipe(info)
	_notify()
	_push_state()
	_release_crew_after_hold()


## Server: a heist run ended without the money ([param result] `wiped`,
## `aborted`, or `failed` for a territory mission that ended MISSION FAILED). Story rows that waited on it wind back ([QuestCatalog] `rewind`).
func _note_run_failed(heist_id: StringName, result: String) -> void:
	if heist_id != &"" and QuestLog != null:
		QuestLog.note_event(&"heist_failed", {"heist": heist_id, "result": result})


## Cash that was bagged this run but never reached the bank.
func _undelivered_cash() -> int:
	var packed := 0
	for row: Dictionary in _stacks.values():
		if bool(row.get("packed", false)):
			packed += int(row.get("value", 0))
	return maxi(0, packed - _delivered_cash)


## The stolen van goes back to the Kastel HQ yard so the crew can try again.
func _relocate_first_van() -> void:
	if not is_inside_tree():
		return
	var drop := QuestSocket.first_of(QuestSocket.KASTEL_DROPOFF, get_tree())
	if drop == null:
		return
	for node: Node in get_tree().get_nodes_in_group(&"first_job_van"):
		if is_instance_valid(node) and node.has_method(&"relocate_to"):
			node.call(&"relocate_to", drop.global_position + Vector3.UP * 0.5,
					drop.global_rotation.y)


## The story's stolen First Job van (`first_job_van` group, with a CargoBay),
## or null. Only a convenience now (a forgiving wipe moves it home); no heist
## step waits on it, any car brings the bags in ([method bag_in_dropoff]).
func _first_van() -> Node3D:
	if not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(&"first_job_van"):
		var van := node as Node3D
		if van != null and is_instance_valid(van) and van.get_node_or_null(^"CargoBay") != null:
			return van
	return null


func _clear_wave_npcs() -> void:
	for npc: Variant in _wave_npcs:
		if is_instance_valid(npc) and not (npc as Node).is_queued_for_deletion():
			(npc as Node).queue_free()
	_wave_npcs.clear()
	_wave_queue.clear()


func _announce_wipe(info: Dictionary) -> void:
	heist_wiped.emit(info)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_wiped.rpc(info)


@rpc("authority", "call_remote", "reliable")
func _rpc_wiped(info: Dictionary) -> void:
	heist_wiped.emit(info)


@rpc("authority", "call_remote", "reliable")
func _rpc_started(heist: StringName) -> void:
	heist_started.emit(heist)


## Dead players stay down while the HEIST FAILED card plays, then everyone
## wakes up at the default spawn.
func _release_crew_after_hold() -> void:
	_hold_token += 1
	var token := _hold_token
	await get_tree().create_timer(FAIL_HOLD).timeout
	if not _crew_hold or token != _hold_token:
		return
	_crew_hold = false
	_respawn_crew(true)
	# The crew wakes up at home, so do their cars ([method bring_cars_home]).
	bring_cars_home()
	if _stand_down_home:
		_stand_down_home = false
		stand_down_police()
	_notify()
	_push_state()


## Bags that never reached the dropoff, plus the apartment they came from.
## Delivered cash stays in the bank. Runs on a wipe and on completion, before
## [_stop_run] so the site id is still known. [param success]: a mission was
## pulled off, so its cars go too ([method MissionRunner.end_run]).
func _cleanup_site(success: bool = false) -> void:
	_despawn_undelivered_bags()
	if Catalog.is_mission(_heist):
		missions.end_run(success)
		return
	var site := _site_for(_heist)
	if site != null and site.has_method(&"reset_area"):
		site.call(&"reset_area")


func _despawn_undelivered_bags() -> void:
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not is_instance_valid(player):
			continue
		if player.carry != null:
			var held := player.carry.holding
			if held is ItemPickup and (held as ItemPickup).is_money_bag():
				player.carry.force_drop()
		if player.inventory != null:
			var taken := player.inventory.count_of(MONEY_BAG)
			if taken > 0:
				player.inventory.remove(MONEY_BAG, taken)
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var bag := node as ItemPickup
		if bag == null or not bag.is_money_bag() or bag.is_queued_for_deletion():
			continue
		if bag.has_meta(&"cargo_hold"):
			var hold: Variant = bag.get_meta(&"cargo_hold")
			if is_instance_valid(hold) and hold is Node and (hold as Node).has_method(&"release"):
				(hold as Node).call(&"release", bag)
		bag.queue_free()


## Drop the live run without writing a cooldown or wanted flag.
func _stop_run() -> void:
	_phase = Phase.IDLE
	_fail_at_ms = 0
	_heist = &""
	_ready_peers.clear()
	_stacks.clear()
	_breached = false
	_alarm = false
	_wave_timer = -1.0
	_timed_out = false
	_delivered_bags = 0
	_delivered_cash = 0
	_bags_total = 0
	_crew_home = Vector2i.ZERO
	_waves_done = 0
	_wave_npcs.clear()
	_wave_queue.clear()
	_ends_at = 0.0
	if missions != null:
		missions.clear()


## Server, after a call-off: anyone (standing, downed or dead) left inside a
## heist site whose doors just shut and relocked ([method shut_site_at]) goes
## home to the PlayersGarage ([method WorldRuntime.home_spawn_for_peer]), on
## their feet, the way [method send_crew_home] moves the crew after a finish.
## Those locks only give during that heist, so nobody could walk out.
func _evacuate_shut_sites() -> void:
	if not is_inside_tree() or WorldRuntime.current == null:
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not is_instance_valid(player) \
				or shut_site_at(player.standing_position()) == &"":
			continue
		var home := WorldRuntime.current.home_spawn_for_peer(player.peer_id)
		player.respawn_at((home["pos"] as Vector3) + Vector3.UP * 0.3, float(home["yaw"]))


func _respawn_crew(everyone: bool) -> void:
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not is_instance_valid(player):
			continue
		if everyone or player.is_dead():
			player.respawn_at_default()


func _fail_notice(reason: String) -> void:
	heist_failed.emit(_heist, reason)
	_toast_all(reason, false)
	if multiplayer.multiplayer_peer != null:
		_rpc_failed.rpc(_heist, reason)


@rpc("authority", "call_remote", "reliable")
func _rpc_failed(heist: StringName, reason: String) -> void:
	heist_failed.emit(heist, reason)


# --------------------------------------------------------------------------
# Rival waves
# --------------------------------------------------------------------------

func _tick_rivals(dt: float) -> void:
	if not _breached:
		return
	var spec := Catalog.rivals(_heist)
	var guards := Catalog.rivals_are_guards(_heist)
	var faction := Catalog.rival_faction(_heist)
	var waves := mini(int(spec.get("waves", 0)), MAX_WAVES)
	if (faction == &"" and not guards) or waves <= 0 or _waves_done >= waves:
		return
	var site := _site_for(_heist)
	if site == null:
		return
	if _wave_timer >= 0.0:
		_wave_timer -= dt
		if _wave_timer <= 0.0:
			_wave_timer = -1.0
			_spawn_wave(site, faction, int(spec.get("size", 3)), guards)
		return
	# The last wave is still walking in, one body a frame.
	if not _wave_queue.is_empty():
		return
	var alive := int(site.call("guards_alive")) if guards else int(site.call("rivals_alive", faction))
	if alive > 0:
		return
	# Crew inside is down. Give the players a breather, then send the next lot.
	_wave_timer = maxf(2.0, float(spec.get("delay", 12.0)))


## Queues the wave; [method _spawn_wave_member] builds one body per physics
## frame (the hitch rule: a whole wave in one frame cost ~5 ms to build and
## ~13 ms on its first chase tick two frames later).
## [param guards]: a row held by guards ([method HeistCatalog.rivals_are_guards],
## the Midtown Bank): each member is a vested guard dressed and posted like the
## site's guard hangout nearest its spawn point, never a gang member.
func _spawn_wave(site: Node, faction: StringName, size: int, guards: bool = false) -> void:
	_waves_done += 1
	var points: Array = site.call("rival_points")
	var target := _nearest_player(site.global_position)
	var uniform := GangCatalog.member_model(faction)
	var model := uniform if not uniform.is_empty() else CharacterVisual.random_model_path()
	for i in maxi(1, size):
		var at: Vector3
		if points.is_empty():
			var angle := TAU * float(i) / float(maxi(1, size))
			at = (site.call("door_position") as Vector3) + Vector3(cos(angle), 0.0, sin(angle)) * 3.0
		else:
			at = points[i % points.size()]
		if guards:
			var post: NpcGroupPoint = site.call("guard_post_near", at)
			if post == null:
				continue
			_wave_queue.append({"at": at, "post": post, "target": target})
		else:
			_wave_queue.append({"at": at, "model": model, "faction": faction, "target": target})
	if guards:
		_toast_all(GUARD_WAVE_TEXT, false)
	else:
		_toast_all("%s reinforcements are on the block!" % GangCatalog.short_name(faction), false)


func _spawn_wave_member() -> void:
	var job: Dictionary = _wave_queue.pop_front()
	if not is_running():
		_wave_queue.clear()
		return
	if job.has("post"):
		_spawn_wave_guard(job)
		return
	var faction := StringName(job.get("faction", &""))
	var npc := WorldRuntime.spawn_npc(&"mafia", job["at"], 2.0, "", String(job.get("model", "")),
		NodePath(), 0.0, {"faction": faction})
	if npc == null:
		return
	_wave_npcs.append(npc)
	# Reinforcements defend this run's site: no street leash or lost-sight
	# timer until the run ends (GangNpc._hunt_held).
	if npc is GangNpc:
		(npc as GangNpc).heist_site_id = _heist_site_id()
	var target: Variant = job.get("target")
	if not is_instance_valid(target) or (target as Player).is_dead():
		target = _nearest_player(npc.global_position)
	if target != null and npc.has_method("join_chase"):
		npc.call_deferred("join_chase", target)


## One guard of a guard wave: a [PoliceNpc] in the uniform, vest colour and
## post zone of the site's guard hangout (`post`), posted to it like that
## hangout's own (so the alarm's police caps count it as the site's guard).
## It answers a crew that is fair game at once; else it takes its post.
func _spawn_wave_guard(job: Dictionary) -> void:
	var post := job.get("post") as NpcGroupPoint
	if post == null or not is_instance_valid(post) or not post.is_inside_tree():
		return
	var at := Npc.spawn_floor(job["at"] as Vector3, WorldRuntime.current)
	var npc := WorldRuntime.spawn_npc(&"base_cop", at, 2.0, "", "", NodePath(), 0.0, post.spawn_extra())
	if npc == null:
		return
	_wave_npcs.append(npc)
	if npc.has_method("bind_hangout"):
		npc.call("bind_hangout", at, GUARD_WAVE_WANDER, post.cull_range, 0.0, post)
	var target: Variant = job.get("target")
	if not is_instance_valid(target) or (target as Player).is_dead():
		target = _nearest_player(npc.global_position)
	if target != null and npc.has_method("join_chase"):
		npc.call_deferred("join_chase", target)


func _nearest_player(from: Vector3) -> Player:
	var best: Player = null
	var best_d := INF
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var d := player.global_position.distance_to(from)
		if d < best_d:
			best_d = d
			best = player
	return best


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

func _all_packed() -> bool:
	return not _stacks.is_empty() and stacks_packed() >= stacks_total()


func _heist_site_id() -> StringName:
	return StringName(Catalog.heist(_heist).get("site", &""))


func _site_for(heist_id: StringName) -> Node3D:
	var site_id := StringName(Catalog.heist(heist_id).get("site", &""))
	if site_id == &"" or not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(HeistSite.GROUP):
		if node is Node3D and StringName(node.get("site_id")) == site_id:
			return node as Node3D
	return null


func _shelf_position() -> Vector3:
	if not is_inside_tree():
		return Vector3.ZERO
	for node: Node in get_tree().get_nodes_in_group(&"heist_ready_shelf"):
		if node is Node3D:
			return WorldWaypointLayer.anchor_of(node as Node3D)
	return Vector3.ZERO


func _pick_order_spot() -> Node3D:
	var spots := QuestSocket.all_of(QuestSocket.HEIST_ORDER_DROP, get_tree())
	if spots.is_empty():
		return null
	return spots[randi() % spots.size()]


func _clear_order_crate() -> void:
	if is_instance_valid(_order_crate) and not _order_crate.is_queued_for_deletion():
		_order_crate.queue_free()
	_order_crate = null


func _find_order_crate() -> Node:
	if not is_inside_tree():
		return null
	var at: Vector3 = _order.get("world", Vector3.ZERO)
	var best: Node = null
	var best_d := 8.0
	for node: Node in get_tree().get_nodes_in_group(&"heist_order_crate"):
		var body := node as Node3D
		if body == null:
			continue
		var d := body.global_position.distance_to(at) if at != Vector3.ZERO else 0.0
		if d < best_d:
			best_d = d
			best = node
	return best


static func _stack_key(site_id: StringName, stack_name: StringName) -> String:
	return "%s/%s" % [site_id, stack_name]


static func _plain_basket(basket: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for id: Variant in basket:
		var n := int(basket[id])
		if n > 0 and StringName(id) != &"":
			out[String(id)] = n
	return out


func _announce(id: StringName, text: String) -> void:
	objective_completed.emit(id, text)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_announce.rpc(id, text)


@rpc("authority", "call_remote", "reliable")
func _rpc_announce(id: StringName, text: String) -> void:
	objective_completed.emit(id, text)


func _tell(player: Player, text: String, good: bool) -> void:
	var kind := UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN
	if player == null or player.peer_id == NetUtil.SERVER_ID or multiplayer.multiplayer_peer == null:
		UIManager.toast(text, kind, 2.6)
	else:
		_rpc_toast.rpc_id(player.peer_id, text, good)


func _toast_all(text: String, good: bool) -> void:
	var kind := UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN
	UIManager.toast(text, kind, 2.6)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_toast.rpc(text, good)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String, good: bool) -> void:
	var kind := UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN
	UIManager.toast(text, kind, 2.6)


func _sender_player() -> Player:
	if multiplayer.multiplayer_peer == null:
		return UIManager.local_player as Player
	var peer := multiplayer.get_remote_sender_id()
	if peer <= 0:
		return UIManager.local_player as Player
	return NetUtil.player_for_peer(peer)


# --------------------------------------------------------------------------
# Plumbing
# --------------------------------------------------------------------------

func to_save_dict() -> Dictionary:
	# A heist in flight does not survive a reload; the ledger does. The id of
	# a run in flight is kept so the load can wind it down like a call-off
	# ([method settle_interrupted_run]).
	var out := {
		"completed": _completed.duplicate(),
		"perks": _perks.duplicate(),
		"site_done": _site_done.duplicate(),
	}
	if _phase != Phase.IDLE and _heist != &"":
		out["interrupted"] = String(_heist)
	return out


func from_save_dict(data: Dictionary) -> void:
	var done: Variant = data.get("completed", {})
	_completed = (done as Dictionary).duplicate() if typeof(done) == TYPE_DICTIONARY else {}
	# Old saves may still carry `unlocked_hoods` (paid neighbourhoods); every
	# neighbourhood is open now, so it is not read.
	var perks: Variant = data.get("perks", {})
	_perks = (perks as Dictionary).duplicate() if typeof(perks) == TYPE_DICTIONARY else {}
	var sites: Variant = data.get("site_done", {})
	_site_done = (sites as Dictionary).duplicate() if typeof(sites) == TYPE_DICTIONARY else {}
	if data.has("phase"):
		_apply_live(data)
	else:
		_interrupted = StringName(String(data.get("interrupted", "")))
	_notify()


## Host, from [method SaveGame.restore_world] once the saved world is back.
## The save was taken mid-run (host quit during a heist or mission): wind it
## down the way calling it off does. Bags left in the world, vans or hands go,
## the site's doors shut and relock and its printers come back
## ([method _cleanup_site]), mission tools are taken back, and story rows that
## waited on the run wind back (`heist_failed` `aborted`). No cooldown, the
## heat and the crew's own gear stay as saved. Players shut inside a site are
## moved home by [method SaveGame.loaded_pose].
func settle_interrupted_run() -> void:
	var id := _interrupted
	_interrupted = &""
	if not NetUtil.is_server(self) or id == &"" or _phase != Phase.IDLE \
			or Catalog.heist(id).is_empty():
		return
	_heist = id
	_cleanup_site()
	_stop_run()
	_note_run_failed(id, "aborted")
	print("[Heists] wound down %s, interrupted by the last save" % id)
	_notify()
	_push_state()


func _serialize() -> Dictionary:
	var out := to_save_dict()
	out["phase"] = _phase
	out["heist"] = String(_heist)
	out["ready"] = _ready_peers.duplicate()
	out["ends_at"] = _ends_at
	out["breached"] = _breached
	out["alarm"] = _alarm
	out["stacks"] = _stacks.duplicate(true)
	out["delivered_bags"] = _delivered_bags
	out["delivered_cash"] = _delivered_cash
	out["bags_total"] = _bags_total
	out["crew_home"] = [_crew_home.x, _crew_home.y]
	out["order"] = _order.duplicate(true)
	out["mission"] = missions.to_state() if missions != null else {}
	out["crew_gear"] = _crew_gear.duplicate()
	out["crew_size"] = _crew_size
	return out


func _apply_live(data: Dictionary) -> void:
	_phase = int(data.get("phase", Phase.IDLE))
	_heist = StringName(String(data.get("heist", "")))
	var ready_raw: Variant = data.get("ready", {})
	_ready_peers = (ready_raw as Dictionary).duplicate() if typeof(ready_raw) == TYPE_DICTIONARY else {}
	_ends_at = float(data.get("ends_at", 0.0))
	_breached = bool(data.get("breached", false))
	_alarm = bool(data.get("alarm", false))
	var stacks_raw: Variant = data.get("stacks", {})
	_stacks = (stacks_raw as Dictionary).duplicate(true) if typeof(stacks_raw) == TYPE_DICTIONARY else {}
	_delivered_bags = int(data.get("delivered_bags", 0))
	_delivered_cash = int(data.get("delivered_cash", 0))
	_bags_total = int(data.get("bags_total", 0))
	var home: Variant = data.get("crew_home", [])
	_crew_home = Vector2i(int(home[0]), int(home[1])) 		if typeof(home) == TYPE_ARRAY and (home as Array).size() == 2 else Vector2i.ZERO
	var order_raw: Variant = data.get("order", {})
	_order = (order_raw as Dictionary).duplicate(true) if typeof(order_raw) == TYPE_DICTIONARY else {}
	var gear_raw: Variant = data.get("crew_gear", {})
	_crew_gear = (gear_raw as Dictionary).duplicate() if typeof(gear_raw) == TYPE_DICTIONARY else {}
	_crew_size = maxi(1, int(data.get("crew_size", 1)))
	var mission_raw: Variant = data.get("mission", {})
	if missions != null:
		missions.apply_state(mission_raw if typeof(mission_raw) == TYPE_DICTIONARY else {})


func _notify() -> void:
	heists_changed.emit()


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1 or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc_id(peer_id, _serialize())


func _on_peer_left(peer_id: int) -> void:
	if not NetUtil.is_server(self):
		return
	_ready_peers.erase(str(peer_id))
	_notify()
	_push_state()
	if _phase == Phase.READY_CHECK and all_ready():
		_begin()


func _push_state() -> void:
	if not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc(_serialize())


@rpc("authority", "call_remote", "reliable")
func _apply_state(data: Dictionary) -> void:
	from_save_dict(data)
