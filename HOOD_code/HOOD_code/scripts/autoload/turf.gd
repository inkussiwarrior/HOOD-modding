extends Node

## Autoload: Turf
##
## Kastel vs Harbour Boys on the street ([TurfCatalog]).
##
## Shops: an armed player can extort a shop from its counter. A neutral
## shopkeeper pays up on the spot. A Harbour shop calls its owners: two
## squads walk in from a block out, and the shop is the Kastel's once every
## one of them is down. Kastel shops fill a protection pot every in-game hour,
## emptied by talking to the shopkeeper. Shop squads start only on spots that
## walk all the way to the shop's door, outdoors, with room for a body
## ([method _checked_spot]); a fighter that falls through the map or stays
## stuck is moved closer in, and dropped from the count after
## [constant MAX_REPLACE] moves ([method _watch_fighter]). Every one still
## standing has a pin and the tracker counts them.
##
## Calls: every [constant CALL_EVERY] one of the Kastel's shopkeepers rings
## the crew ("<Shop> Calling..."). Answering tells you the Harbour Boys are on
## their way and pins the shop; hanging up does not stop them. A minute or two
## later a squad shows up to take the shop back or empty its pot. Nobody within
## [constant DEFEND_RADIUS] of the shop while they stand at the counter for
## [constant ATTACK_HOLD] seconds, and it's done. Every attacker dead or gone
## (whoever did it: players, cops, a fall), none of them near the shop for a
## while ([method _tick_stray]), or [constant ATTACK_LIMIT] up, and it's held.
## Shop attacks and flat raids share one quiet spell after each
## ([constant TurfCatalog.ATTACK_GAP]).
##
## Districts: each district's Kastel share comes from its base value plus the
## shops and real estate in it. Harbour-held districts can ambush a player.
##
## Flat raids: once [constant TurfCatalog.RAID_UNLOCK] is done, a Harbour crew
## now and then hits one of the household's owned flats (never during a
## heist). Every peer gets the neighbour's call, the announcement and a red
## pin; the crew walks in, drills the flat door for
## [constant TurfCatalog.RAID_BREACH_SECONDS], then skims the printers and
## grabs a couple of stashed stacks and walks out with them. Kill them or
## drive them off (hurt raiders run, dropping what they carry) and it's
## repelled, whoever drops them; a crew that never gets there (dead, stuck,
## gone) is repelled too. Loot carried out, or the crew inside and out again
## with none of them dropped, and it's lost. Reports
## `QuestLog.note_event(&"flat_raid", {"result": &"repelled"|&"lost"})`.
##
## Server-authoritative, saved under the household's `"turf"` key.

signal turf_changed
## The local phone should ring. [param kind] is `retake` or `steal`.
signal incoming_call(shop: StringName, kind: StringName)
## Planner purchase, on every peer (BUSINESS PURCHASED card).
signal business_bought(shop: StringName)

const FACTION := &"harbour"
const POLL_SECONDS := 0.5

const EXTORT_SQUADS := 2
const CREW_PER_SQUAD := 3
const SQUAD_STAGGER := 5.0
const SPAWN_RING := Vector2(40.0, 58.0)
const SPAWN_CLEAR := 24.0
const SPAWN_TRIES := 16
## Inner edge of the closer-in spawn search after the ring gave nothing
## ([method _checked_spot]), metres from the shop.
const NEAR_RING_IN := 16.0
## Seconds a shop fight waits for the NPC navmesh (a fresh load) before it
## spawns its squads on bare ground checks instead ([method _ground_spot]).
const NAV_WAIT := 20.0
## A shop fighter not fighting, nowhere near a player or the shop, that has
## not closed in on the shop for this long is stuck: moved to a fresh
## checked spot closer in ([constant REPLACE_RING]).
const STUCK_SECONDS := 20.0
## A shop fighter this far below the shop fell through the map: moved at once.
const FALL_DROP := 12.0
## Moves per fighter before it is dropped from the fight (the count shrinks).
const MAX_REPLACE := 2
const REPLACE_RING := Vector2(20.0, 32.0)
const REPLACE_CLEAR := 12.0
## Body room a spawn spot needs (World, placed props, cars): a capsule this
## wide from [constant BODY_LIFT] off the floor to head height.
const BODY_RADIUS := 0.32
const BODY_LIFT := 0.3
const BODY_TOP := 1.8
const BODY_MASK := 1 | 16 | 128
## Fighters this close to a player (or to the shop) stop marching and hunt.
const ENGAGE_RADIUS := 22.0
## Navmesh a raid crew walks: they open shut doors on their march
## ([member GangNpc.raid_keys]), so a flat's stair hall counts as reachable.
const RAID_LAYERS := NpcNav.WALK_LAYER | NpcNav.DOOR_LAYER
## A raider hunting a defender this close to the raided door still counts as
## at the door: the crew keeps drilling while one of them shoots (a hunt on a
## player behind the shut door used to hold the breach for good).
const RAID_DOOR_FIGHT := 4.0
## A raider this close to the raided door (flat metres) is at it: three
## bodies sent to one spot jostle up to 2.8 m off it.
const RAID_AT_DOOR := 2.5
## Random places a raid tries before it settles for one no walk reaches.
const RAID_PICK_TRIES := 4
## Batch 17: where a raid or shop attack crew shows up
## ([constant TurfCatalog.CALL_TO_SPAWN] s after the call, [method _find_approach]):
## a navmesh spot this far from the place's street door that walks all the
## way to it, out of every player's sight; then [constant APPROACH_NEAR].
const APPROACH_RING := Vector2(25.0, 40.0)
const APPROACH_NEAR := Vector2(12.0, 25.0)
## Candidates per search wave, one a frame (a closest-point and a path query
## each, about 1-3 ms).
const APPROACH_TRIES := 12
## Past this a player can't make a body out: no sight ray.
const APPROACH_SIGHT := 80.0
## A crew never shows up closer than this to a player, seen or not.
const APPROACH_CLEAR := 12.0
## A crew member with no headway on his walk for this long, nobody about to
## fight, gets a fresh path; as long again and he is moved closer in, out of
## sight, on [constant CREW_MOVE_RING] / [constant CREW_MOVE_NEAR]
## ([method _watch_crew]).
const CREW_STUCK_SECONDS := 8.0
# Moved spots stay within TurfCatalog.RAID_NEAR of the street door (a guess
# snaps up to 6 m), so a moved crew counts as at the place (_tick_stray).
const CREW_MOVE_RING := Vector2(8.0, 14.0)
const CREW_MOVE_NEAR := Vector2(4.0, 8.0)
## Moves out of sight before the next one puts him at the door itself.
const CREW_MAX_MOVES := 2
## Frames a crew member waits for an NPC spawner slot ([method _spawn_crew]).
const CREW_ROOM_FRAMES := 180
## Batch 19 (Home Turf): a raided place with [constant QuestSocket.RAID_SPAWN]
## sockets this close (flat metres) to its street door gets its crew only
## from them ([method raid_sockets]); places without any keep
## [method _find_approach].
const RAID_SOCKET_RANGE := 50.0
## ... and whose walk to the place's door is no longer than this (metres).
const RAID_SOCKET_WALK := 75.0
## A socket counts when the navmesh is this close (flat) under it.
const RAID_SOCKET_SNAP := 2.0
## A stuck raider is moved to a socket at least this much nearer the door
## (flat metres) than he stands ([method _socket_nearer]).
const RAID_SOCKET_GAIN := 4.0
## Times a raid whose crew is all gone before RAID_CREW ever spawned (a full
## NPC spawner) sends the rest from the sockets ([method _raid_top_up]).
const RAID_TOP_UPS := 2
## Seconds between looks at whether Home Turf waits on a raid nothing has on
## the clock ([method _tick_raid_schedule]).
const STORY_LOOK := 2.0
## Extortion fails if nobody alive is within this of the shop for LEAVE_GRACE.
const FIGHT_RADIUS := 90.0
const LEAVE_GRACE := 15.0
## In-game hours a shop won't hear another extortion after a failed one.
const FAIL_COOLDOWN_HOURS := 4.0

## Real seconds between shop calls, counted only outside the shared
## [constant TurfCatalog.ATTACK_GAP] (one call for all the Kastel's shops).
const CALL_EVERY := Vector2(900.0, 1500.0)
const RING_SECONDS := 20.0
## Seconds from a shop's call to its attack: [constant TurfCatalog.CALL_TO_SPAWN]
## since batch 17 (was 60-120); kept for the rate sums.
const ATTACK_DELAY := Vector2(TurfCatalog.CALL_TO_SPAWN, TurfCatalog.CALL_TO_SPAWN)
const ATTACK_CREW := 3
const ATTACK_HOLD := 20.0
## A shop attack not won by then is held (the squad goes home).
const ATTACK_LIMIT := 240.0
const DEFEND_RADIUS := 25.0
const AT_SHOP := 6.0
const DEFEND_RESPECT := 30
const EXTORT_RESPECT := 60

const AMBUSH_ROLL_EVERY := 45.0
const AMBUSH_CHANCE := 0.06
const AMBUSH_COOLDOWN := 720.0
## Seconds a player must stay out on the street before a roll counts.
const AMBUSH_STREET_SECONDS := 30.0
const AMBUSH_STREET_CHECK := 3.0
const AMBUSH_ROOF_RAY := 25.0
const AMBUSH_RING := Vector2(30.0, 45.0)
const AMBUSH_LEASH := 120.0

## id (String) -> { "owner": StringName, "bought": bool, "pot": float, "cool": float }
var _shops: Dictionary = {}
## The one fight running: { "kind": extort|retake|steal|ambush, "shop": id,
## "at": Vector3, "target": peer }. Empty when quiet. Replicated for pins.
## A shop fight also carries "crew" (node names of the live fighters, for
## their pins), "left" (fighters standing plus those still to spawn) and
## "total" (the fight's size; a body that failed to spawn or was dropped
## as unreachable comes off it).
var _event: Dictionary = {}
## Shop this machine's crew member answered a call for (local only).
var _answered: StringName = &""

# Server only.
var _fighters: Array = [] ## GangNpc
var _squads_left := 0
var _away_for := 0.0
var _hold_for := 0.0
var _poll_left := 0.0
var _call_in := 0.0
var _attack_in := -1.0
var _pending_attack: Dictionary = {}
## Seconds the running shop attack has gone on.
var _fight_time := 0.0
## Seconds the running shop attack or raid has had no attacker near the
## place ([method _tick_stray]).
var _stray_for := 0.0
## Seconds left of the quiet after a hit on a shop or flat
## ([constant TurfCatalog.ATTACK_GAP]); the shop calls and the raid
## scheduler wait it out. Not saved: a session starts with
## [constant TurfCatalog.ATTACK_GAP_START].
var _quiet := 0.0
var _ambush_roll := AMBUSH_ROLL_EVERY
var _ambush_cool: Dictionary = {} ## peer -> seconds left
var _street_for: Dictionary = {} ## peer -> seconds out on Harbour streets
var _street_check := AMBUSH_STREET_CHECK
var _last_clock := -1.0
var _share_cache: Dictionary = {}
## The running shop fight's interior, held awake ([method _hold_shop]).
var _held_shop: BuildingInterior
## Shop spot (2 m grid) -> [method _shop_entry].
var _entries: Dictionary = {}
var _body_shape: CapsuleShape3D
## Crew node name -> GangNpc, for the pins on every peer ([method _crew_node]).
var _crew_cache: Dictionary = {}

# Flat raids, server only (saved).
## Real seconds of play to the next raid; -1 = none counting down.
var _raid_in := -1.0
## [method GameState.clock] of the next raid; -1 = none set.
var _raid_next := -1.0
var _raid_count := 0
## The household has repelled one (after that, a loss no longer re-raids soon).
var _raid_repelled := false
## The live raid: building, apt, door, hall, escape, phase, breach, time,
## knock, targets, fought, carried, taken. Empty when none.
var _raid: Dictionary = {}
## Seconds a due raid still waits after the last heist, mission or job it
## waited on ended ([constant TurfCatalog.RAID_AFTER_MISSION]; not saved).
var _raid_hold := 0.0
## Seconds to the next Home Turf clock look ([constant STORY_LOOK]; not saved).
var _story_look := 0.0
## [method _session_on_job]'s last answer and when (ticks msec).
var _jobs_seen := false
var _jobs_seen_ms := -100000
## Smoke / dev: seconds the door takes, overriding the catalog when >= 0.
var raid_breach_override := -1.0
## Smoke / dev: seconds from the call to the crew showing up, overriding
## [constant TurfCatalog.CALL_TO_SPAWN] when >= 0. 0 also searches the spot
## and spawns the crew in the same frame (the older smoke sections).
var crew_delay_override := -1.0
## Server: bumped by every raid and shop attack started; a crew's spawn
## coroutine checks it after each wait ([method _hit_live]).
var _hit_token := 0
## Smoke / dev: seconds empty-handed raiders search, overriding
## [constant TurfCatalog.RAID_SEARCH_SECONDS] when >= 0.
var raid_search_override := -1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	reset()
	if Net != null and Net.has_signal("peer_ready"):
		Net.peer_ready.connect(_on_peer_ready)
	if SaveGame != null and SaveGame.has_signal("household_wiped"):
		SaveGame.household_wiped.connect(reset)
	GameState.state_synced.connect(refresh_control)
	if QuestLog != null:
		QuestLog.objective_completed.connect(_on_objective_completed)


func reset() -> void:
	_despawn_all()
	_shops.clear()
	# Every catalog shop keeps a slot (saves from other maps load), starting
	# with this world's owner where its TurfDistricts lists the shop.
	for row: Dictionary in TurfCatalog.BUSINESSES:
		var local := TurfCatalog.business(StringName(row["id"]))
		_shops[String(row["id"])] = {
			"owner": StringName(local.get("owner", row["owner"])), "bought": false, "pot": 0.0, "cool": 0.0,
		}
	_event = {}
	_pending_attack = {}
	_attack_in = -1.0
	_call_in = randf_range(CALL_EVERY.x, CALL_EVERY.y)
	_quiet = TurfCatalog.ATTACK_GAP_START
	_fight_time = 0.0
	_stray_for = 0.0
	_ambush_cool.clear()
	_street_for.clear()
	_last_clock = -1.0
	_answered = &""
	_raid_in = -1.0
	_raid_next = -1.0
	_raid_count = 0
	_raid_repelled = false
	_raid_hold = 0.0
	_story_look = 0.0
	_raid_release()
	_release_shop()
	_entries.clear()
	refresh_control()
	_push_state()


# --------------------------------------------------------------------------
# Queries
# --------------------------------------------------------------------------

func unlocked() -> bool:
	return true


func shop_owner(id: StringName) -> StringName:
	return StringName((_shops.get(String(id), {}) as Dictionary).get("owner", TurfCatalog.NEUTRAL))


func shop_bought(id: StringName) -> bool:
	return bool((_shops.get(String(id), {}) as Dictionary).get("bought", false))


func shop_pot(id: StringName) -> int:
	return int((_shops.get(String(id), {}) as Dictionary).get("pot", 0.0))


func shop_name(id: StringName) -> String:
	var row := TurfCatalog.business(id)
	if row.is_empty() and RealEstate != null and not RealEstate.row(id).is_empty():
		# A flat raid's caller: whoever lives across the hall.
		return "Neighbour, %s" % String(RealEstate.row(id).get("name", "your flat"))
	return String(row.get("name", "the shop"))


func shop_position(id: StringName) -> Vector3:
	var vendor := vendor_node(id)
	if vendor != null:
		return vendor.global_position
	return TurfCatalog.business(id).get("at", Vector3.ZERO)


func kastel_shops() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: String in _shops:
		if shop_owner(StringName(id)) == TurfCatalog.KASTEL:
			out.append(StringName(id))
	return out


## Protection per in-game hour for one shop.
func shop_rate(id: StringName) -> float:
	var rate := float(TurfCatalog.business(id).get("income", 0))
	return rate * (TurfCatalog.BOUGHT_RATE if shop_bought(id) else 1.0)


## Kastel income per in-game hour, all shops.
func hourly_income() -> int:
	var total := 0.0
	for id: StringName in kastel_shops():
		total += shop_rate(id)
	return int(total)


## [param id]'s shopkeeper: the catalog `vendor` name under a `Vendors`
## folder (every one, in tree order: districts may each have their own).
func vendor_node(id: StringName) -> Node3D:
	if WorldRuntime.current == null:
		return null
	var vendor_name := String(TurfCatalog.business(id).get("vendor", ""))
	if vendor_name.is_empty():
		return null
	for holder: Node in WorldRuntime.current.nodes_named("Vendors"):
		var vendor := holder.get_node_or_null(vendor_name) as Node3D
		if vendor != null:
			return vendor
	return null


## True when [param id]'s shopkeeper stands on the loaded map. A map built
## without some of the catalog's shops (Brookhatten has no clothing stores,
## bodegas or gun shop) leaves those out of REAL ESTATE and cannot sell them.
func on_map(id: StringName) -> bool:
	return vendor_node(id) != null


## Shop id this NPC keeps, or &"".
func shop_for_vendor(npc: Node) -> StringName:
	if npc == null or npc.get_parent() == null or npc.get_parent().name != &"Vendors":
		return &""
	return StringName(TurfCatalog.business_for_vendor(String(npc.name)).get("id", &""))


func event_kind() -> StringName:
	return StringName(_event.get("kind", &""))


func event_shop() -> StringName:
	return StringName(_event.get("shop", &""))


## Server: the interior the running shop fight holds awake, or null.
func held_shop() -> BuildingInterior:
	return _held_shop if is_instance_valid(_held_shop) else null


func is_busy() -> bool:
	return not _event.is_empty()


## Planner BUY gate for a shop.
func buy_blocker(id: StringName) -> String:
	if TurfCatalog.BUSINESSES.all(func(row: Dictionary) -> bool: return StringName(row["id"]) != id):
		return "Unknown business."
	if not on_map(id) or not TurfCatalog.on_map(id):
		return "Not in this city."
	if shop_bought(id):
		return "Already yours."
	if not TurfCatalog.for_sale(id):
		return "Not for sale."
	var gate := Unlocks.lock_reason(UnlockCatalog.PLANNER_REAL_ESTATE)
	if not gate.is_empty():
		return gate
	# A story-gated shop (Spin Cycle, before Clean Money's buy step).
	gate = story_blocker(id)
	if not gate.is_empty():
		return gate
	# A rank-gated shop (Spin Cycle): "Unlocked when you reach Enforcer rank."
	gate = Unlocks.lock_reason(TurfCatalog.unlock_of(id))
	if not gate.is_empty():
		return gate
	if shop_owner(id) == TurfCatalog.HARBOUR:
		return "The Harbour Boys hold it. Extort it first."
	return ""


# --------------------------------------------------------------------------
# Territory
# --------------------------------------------------------------------------

## Every peer: why [param id] is not on sale yet for the story ("" = it is):
## a business row's `story` step ([method TurfCatalog.story_step]) not done.
## Spin Cycle waits for Clean Money's "Buy the laundromat" step, so Going
## Legit's "Buy a shop" can't be the laundromat. [method buy_blocker] reads
## it on the host too, so a client's buy RPC can't skip it; a household that
## already owns the shop keeps it ("Already yours." comes first).
func story_blocker(id: StringName) -> String:
	var step := TurfCatalog.story_step(id)
	if step == &"" or QuestLog == null or QuestLog.is_done(step):
		return ""
	return String(TurfCatalog.business(id).get("story_lock", "Not on sale yet."))


## Kastel share 0..1 of a district.
func share(district_id: StringName) -> float:
	if _share_cache.is_empty():
		_rebuild_shares()
	return float(_share_cache.get(String(district_id), 0.5))


## kastel / harbour / neutral (contested).
func control(district_id: StringName) -> StringName:
	var s := share(district_id)
	if s >= TurfCatalog.KASTEL_HOLD:
		return TurfCatalog.KASTEL
	if s <= TurfCatalog.HARBOUR_HOLD:
		return TurfCatalog.HARBOUR
	return TurfCatalog.NEUTRAL


func control_at(at: Vector3) -> StringName:
	var row := TurfCatalog.district_at(at)
	if row.is_empty():
		return TurfCatalog.NEUTRAL
	return control(StringName(row["id"]))


## Districts the Kastel hold, for the planner.
func held_districts() -> int:
	var n := 0
	for row: Dictionary in TurfCatalog.districts():
		if control(StringName(row["id"])) == TurfCatalog.KASTEL:
			n += 1
	return n


func refresh_control() -> void:
	_share_cache.clear()
	turf_changed.emit()


func _rebuild_shares() -> void:
	var shares: Dictionary = {}
	for row: Dictionary in TurfCatalog.districts():
		shares[String(row["id"])] = float(row["share"])
	for row: Dictionary in TurfCatalog.businesses():
		var district := TurfCatalog.district_at(shop_position(StringName(row["id"])))
		if district.is_empty():
			continue
		var key := String(district["id"])
		var id := StringName(row["id"])
		match shop_owner(id):
			TurfCatalog.KASTEL:
				shares[key] += TurfCatalog.SHOP_WEIGHT \
					+ (TurfCatalog.BOUGHT_SHOP_BONUS if shop_bought(id) else 0.0)
			TurfCatalog.HARBOUR:
				shares[key] -= TurfCatalog.SHOP_WEIGHT
	if RealEstate != null:
		for row: Dictionary in RealEstate.owned_listings():
			var at := RealEstate.property_center(StringName(row["id"]))
			var district := TurfCatalog.district_at(at)
			if district.is_empty():
				continue
			var weight := TurfCatalog.BUILDING_WEIGHT if StringName(row.get("kind", &"")) == &"building" \
				else TurfCatalog.FLAT_WEIGHT
			shares[String(district["id"])] += weight
	for key: String in shares:
		shares[key] = clampf(shares[key], 0.05, 0.95)
	_share_cache = shares


# --------------------------------------------------------------------------
# Shop counter (server)
# --------------------------------------------------------------------------

## The shopkeeper heard [EXTORT]. Neutral shops fold, Harbour shops call in.
func server_extort(id: StringName, player: Player, vendor: Node) -> String:
	if not NetUtil.is_server(self) or player == null:
		return ""
	if not unlocked():
		return "Who sent you? Nobody sent you. Get the hell out of my shop."
	var owner := shop_owner(id)
	if owner == TurfCatalog.KASTEL:
		return "I already pay the Kastel. You people can't even keep track?"
	if is_busy():
		return "Not now! The street's crawling with cops, are you crazy?"
	var state: Dictionary = _shops[String(id)]
	if GameState.clock() < float(state.get("cool", 0.0)):
		return "Your friends already bled me this week. Come back later."
	if owner == TurfCatalog.NEUTRAL:
		_take_shop(id, "%s pays the Kastel now." % shop_name(id))
		return "Okay, okay! Same as the last guys. Every fucking week."
	_start_extortion(id, player, vendor)
	return ""


## Empties the pot into the player's pocket. Returns the shopkeeper's line.
func server_collect(id: StringName, player: Player) -> String:
	if not NetUtil.is_server(self) or player == null or shop_owner(id) != TurfCatalog.KASTEL:
		return "Nothing for you here."
	var pot := shop_pot(id)
	if pot <= 0:
		return "Nothing yet. Business is shit, and you standing here isn't helping."
	(_shops[String(id)] as Dictionary)["pot"] = 0.0
	GameState.add_money(pot, player)
	_push_state()
	if QuestLog != null:
		QuestLog.note_event(&"protection_collected", {"shop": id, "amount": pot})
	return "%s. Count it if you want." % GameState.format_money(pot)


## Planner BUY for a shop (bank money). "" on success.
func try_buy_business(id: StringName) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	var why := buy_blocker(id)
	if not why.is_empty():
		return why
	var price := int(TurfCatalog.business(id).get("price", 0))
	if not GameState.bank_try_spend(price):
		return "Need %s in the family bank." % GameState.format_money(price)
	var state: Dictionary = _shops[String(id)]
	state["owner"] = TurfCatalog.KASTEL
	state["bought"] = true
	_changed()
	business_bought.emit(id)
	if multiplayer.multiplayer_peer != null:
		_rpc_bought.rpc(id)
	if QuestLog != null:
		QuestLog.note_event(&"business_bought", {"shop": id})
	return ""


func request_buy_business(id: StringName) -> void:
	if NetUtil.is_server(self):
		var why := try_buy_business(id)
		if not why.is_empty():
			UIManager.toast(why, UIManager.ToastKind.WARN)
		return
	if multiplayer.multiplayer_peer != null:
		_rpc_buy_business.rpc_id(1, id)


@rpc("authority", "call_remote", "reliable")
func _rpc_bought(id: StringName) -> void:
	business_bought.emit(id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_buy_business(id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	var why := try_buy_business(id)
	var peer := multiplayer.get_remote_sender_id()
	if not why.is_empty() and peer > 0:
		_rpc_refusal.rpc_id(peer, why)


func _take_shop(id: StringName, toast: String) -> void:
	var state: Dictionary = _shops[String(id)]
	state["owner"] = TurfCatalog.KASTEL
	state["pot"] = 0.0
	_changed()
	_toast_all(toast, true)
	if Gangs != null:
		Gangs.add_respect(Gangs.family_id(), EXTORT_RESPECT)
	if QuestLog != null:
		QuestLog.note_event(&"shop_extorted", {"shop": id})


# --------------------------------------------------------------------------
# Fights (server)
# --------------------------------------------------------------------------

func _start_extortion(id: StringName, player: Player, vendor: Node) -> void:
	var at := shop_position(id)
	var crew := EXTORT_SQUADS * CREW_PER_SQUAD
	_event = {"kind": &"extort", "shop": id, "at": at, "target": player.peer_id,
		"crew": [], "left": crew, "total": crew}
	_away_for = 0.0
	_squads_left = EXTORT_SQUADS
	_hold_shop(at)
	if vendor != null and vendor.has_method(&"say_line"):
		vendor.call(&"say_line", "You'll regret this, asshole. I'm calling my friends.")
	_toast_all("The %s shopkeeper called the Harbour Boys. Hold the shop!" % shop_name(id), false)
	_changed()
	var used: Array[Vector3] = []
	var bias := randf() * TAU
	for i in EXTORT_SQUADS:
		if i > 0:
			await get_tree().create_timer(SQUAD_STAGGER).timeout
		if not await _nav_or_over(id, &"extort"):
			return
		var spot := _squad_spot(i, EXTORT_SQUADS, at, bias, SPAWN_RING, used, true)
		var squad: Array[GangNpc] = []
		if spot != Vector3.INF:
			used.append(spot)
			# They walk to the front door, not the counter behind it (the
			# navmesh's street side stops at the door); close in, they hunt.
			var entry := _shop_entry(at)
			squad = _spawn_squad(entry, spot, CREW_PER_SQUAD, true, entry)
		_squads_left -= 1
		_crew_lost(CREW_PER_SQUAD - squad.size())
		_sync_crew()


## Server: a rung shop's attack. The crew shows up at [param spot] (found
## while the phone rang, [method _prepare_attack]) or, when that is now seen
## or crowded, at a fresh [method _find_approach] spot round the shop's street
## door; one body a frame, each walking to that door, then in to the counter
## ([method _shop_walk_step]). Before (Hot Fixes 0.14.28 and earlier): 60-120 s
## after the call, 40-58 m out, all in one frame; a stuck one stood there
## until the attack timed out "held", and a full NPC spawner sent nobody.
func _start_attack(id: StringName, kind: StringName, spot: Vector3 = Vector3.INF) -> void:
	if is_busy() or shop_owner(id) != TurfCatalog.KASTEL:
		_rpc_call_over()
		if multiplayer.multiplayer_peer != null:
			_rpc_call_over.rpc()
		return
	var at := shop_position(id)
	_event = {"kind": kind, "shop": id, "at": at, "target": 0,
		"crew": [], "left": ATTACK_CREW, "total": ATTACK_CREW}
	_hold_for = 0.0
	_fight_time = 0.0
	_stray_for = 0.0
	# Still to come until the crew stands ([method _tick_fight] waits on it).
	_squads_left = 1
	_hit_token += 1
	var token := _hit_token
	_hold_shop(at)
	_changed()
	var entry := _shop_entry(at)
	if spot == Vector3.INF or _player_within(spot, APPROACH_CLEAR) or _seen_by_player(spot):
		spot = await _find_approach(entry, entry, NpcNav.WALK_LAYER)
	if not _hit_live(kind, id, token):
		return
	print("[Turf] %s on %s: crew at %s, %.0f m from the shop door" % [kind, id, spot, _flat(spot, entry)])
	var setup := func(npc: GangNpc) -> void:
		npc.march_to(entry + Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)))
	var squad: Array[GangNpc] = await _spawn_crew(spot, ATTACK_CREW, entry, NpcNav.WALK_LAYER,
		_hit_live.bind(kind, id, token), setup)
	if not _hit_live(kind, id, token):
		return
	_squads_left = 0
	_crew_lost(ATTACK_CREW - squad.size())
	_sync_crew(true)
	_changed()


func _start_ambush(player: Player) -> void:
	var at := player.global_position
	_event = {"kind": &"ambush", "shop": &"", "at": at, "target": player.peer_id}
	_squads_left = 0
	var spot := _squad_spot(0, 1, at, randf() * TAU, AMBUSH_RING, [])
	var crew := _spawn_squad(at, spot, randi_range(2, 3), false)
	for npc: GangNpc in crew:
		npc.join_chase(player)
	_toast_one(player.peer_id, "Harbour Boys! It's an ambush.", false)
	_changed()


## [param reach] (a shop fight's [method _shop_entry], a raid's door): every
## body's own spot must walk there too over [param layers]
## ([method _spot_ok]), else it starts on [param spot].
func _spawn_squad(goal: Vector3, spot: Vector3, count: int, march: bool,
		reach: Vector3 = Vector3.INF, layers: int = NpcNav.WALK_LAYER) -> Array[GangNpc]:
	var out: Array[GangNpc] = []
	if WorldRuntime.current == null:
		return out
	for i in count:
		var offset := Vector3(randf_range(-1.8, 1.8), 0.0, randf_range(-1.8, 1.8))
		var at := NpcNav.closest_point(spot + offset) if NpcNav.is_ready() else spot + offset
		# Next to a terrace edge the spread snaps onto the street or stairs
		# below, off the way in [method _squad_spot] checked (a raid squad
		# ended up behind parked cars, two of three never arrived).
		if absf(at.y - spot.y) > 0.6:
			at = spot
		# A shop crew: the spread can still land on a car roof, behind a
		# fence or in a doorway that leads nowhere; with no navmesh the bare
		# offset had no floor under it at all (bodies fell through the map).
		if reach != Vector3.INF and at != spot:
			if not NpcNav.is_ready():
				var ground := _ground_spot(at, spot.y)
				at = spot if ground == Vector3.INF else ground
			elif not _spot_ok(at, reach, layers):
				at = spot
		var body := WorldRuntime.spawn_npc(&"mafia", at, 2.0, "", "", NodePath(), 0.0,
			{"faction": FACTION}) as GangNpc
		if body == null:
			continue
		body.set_meta(&"turf_fighter", true)
		body.lose_sight_seconds = 8.0
		if march:
			body.march_to(goal + Vector3(randf_range(-2.5, 2.5), 0.0, randf_range(-2.5, 2.5)))
		_fighters.append(body)
		out.append(body)
	return out


## A navmesh point on the ring around [param center], away from every player,
## that walks back to it. Same search the HQ raid uses. [param checked]
## (shop fights): see [method _checked_spot].
func _squad_spot(index: int, count: int, center: Vector3, bias: float, ring: Vector2,
		used: Array[Vector3], checked: bool = false, clear: float = SPAWN_CLEAR) -> Vector3:
	var sector := bias + TAU * float(index) / float(maxi(count, 1))
	if checked:
		return _checked_spot(sector, center, ring, used, clear)
	var best := Vector3.INF
	var best_gap := INF
	for attempt in SPAWN_TRIES:
		var spread := 0.6 if attempt < SPAWN_TRIES / 2 else PI
		var angle := sector + randf_range(-spread, spread)
		var guess := center + Vector3(cos(angle), 0.0, sin(angle)) * randf_range(ring.x, ring.y)
		if not NpcNav.is_ready():
			return guess
		var spot := NpcNav.closest_point(guess)
		if _flat(spot, guess) > 8.0 or absf(spot.y - center.y) > 4.0 \
				or _flat(spot, center) < ring.x * 0.7:
			continue
		if _player_within(spot, SPAWN_CLEAR) or _near_used(spot, used):
			continue
		var path := NpcNav.path_toward(spot, center)
		if path.is_empty():
			continue
		var gap := _flat(path[path.size() - 1], center)
		if gap <= 10.0:
			return spot
		if gap < best_gap:
			best_gap = gap
			best = spot
	if best != Vector3.INF:
		return best
	return center + Vector3(cos(sector), 0.0, sin(sector)) * ring.x


## [method _squad_spot] for a shop fight: every spot passes [method _spot_ok]
## against the shop's [method _shop_entry]. The ring first (out of sight),
## then closer in with players nearer, then the entry itself (walkable by
## definition). With no navmesh, bare ground by raycast
## ([method _ground_ring_spot]); Vector3.INF only when that finds nothing.
## (The plain search took a walk that only ended near the counter: the far
## side of the shop's wall, a roof, a fenced yard; with nothing on the ring
## it gave a bare ring point never checked at all, in a building or over a
## hole in the ground; before the navmesh was up, bare guesses.)
func _checked_spot(sector: float, center: Vector3, ring: Vector2, used: Array[Vector3],
		clear: float) -> Vector3:
	if not NpcNav.is_ready():
		return _ground_ring_spot(sector, center, ring, used, clear)
	var reach := _shop_entry(center)
	for wave in 2:
		var inner := ring.x if wave == 0 else NEAR_RING_IN
		var outer := ring.y if wave == 0 else ring.x
		var keep := clear if wave == 0 else clear * 0.5
		for attempt in SPAWN_TRIES:
			var spread := 0.6 if wave == 0 and attempt < SPAWN_TRIES / 2 else PI
			var angle := sector + randf_range(-spread, spread)
			var guess := center + Vector3(cos(angle), 0.0, sin(angle)) * randf_range(inner, outer)
			var spot := NpcNav.closest_point(guess)
			if _flat(spot, guess) > 8.0 or absf(spot.y - center.y) > 4.0 \
					or _flat(spot, center) < inner * 0.7:
				continue
			if _player_within(spot, keep) or _near_used(spot, used):
				continue
			if _spot_ok(spot, reach):
				return spot
	return reach


## Server: [param spot] (a navmesh point) is a fair start for a shop fighter:
## a full walk to [param reach] (not just toward it), outdoors or in the same
## building as [param reach], and room for a body (no wall, prop or car
## through it). [param layers]: a raid crew opens doors on its way
## ([constant RAID_LAYERS]).
func _spot_ok(spot: Vector3, reach: Vector3, layers: int = NpcNav.WALK_LAYER) -> bool:
	if not NpcNav.is_ready() or NpcNav.find_path(spot, reach, layers).is_empty():
		return false
	var tree := get_tree()
	var home := BuildingInterior.around(spot + Vector3.UP * 0.5, tree)
	if home != null and home != BuildingInterior.around(reach + Vector3.UP * 0.5, tree):
		return false
	return _body_fits(spot)


## Server: a standing body fits at [param feet] (World, placed props, cars).
func _body_fits(feet: Vector3) -> bool:
	if WorldRuntime.current == null or not WorldRuntime.current.is_inside_tree():
		return false
	if _body_shape == null:
		_body_shape = CapsuleShape3D.new()
		_body_shape.radius = BODY_RADIUS
		_body_shape.height = BODY_TOP - BODY_LIFT
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _body_shape
	query.transform = Transform3D(Basis.IDENTITY,
		feet + Vector3.UP * (BODY_LIFT + _body_shape.height * 0.5))
	query.collision_mask = BODY_MASK
	return WorldRuntime.current.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


## Server: where a shop fight's crew must be able to walk: the street side of
## the shop's street door nearest the counter ([method EntranceRouter.street_doors];
## the navmesh does not cross a shut door). A shop with no street door found
## (both pizzeria buildings, or no [BuildingInterior] round it): the front of
## its counter ([method _counter_front]). Kept per shop.
func _shop_entry(at: Vector3) -> Vector3:
	if not NpcNav.is_ready():
		return at
	# A shopkeeper shuffles behind the counter: one entry per couple of metres.
	var key := (at * 0.5).round()
	if _entries.has(key):
		return _entries[key]
	var out := NpcNav.closest_point(at)
	var b := BuildingInterior.around(at + Vector3.UP * 0.5, get_tree())
	var best := INF
	if b != null:
		for door: Vector3 in EntranceRouter.street_doors(b):
			for side: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
				var step := NpcNav.closest_point(door + side * 1.4 + Vector3.DOWN * 1.0)
				if b.holds_point(step + Vector3.UP * 0.5) or _flat(step, door) > 2.5 \
						or absf(step.y - at.y) > 2.0:
					continue
				if _flat(step, at) < best:
					best = _flat(step, at)
					out = step
	if best == INF:
		out = _counter_front(at, out)
	_entries[key] = out
	return out


## The walkable spot nearest [param at] that the street reaches: where walks
## toward it from open ground on eight sides end (the counter itself sits
## behind a kitchen door the navmesh does not cross: both pizzerias). The end
## most of them share wins, so a fenced yard one walk starts in does not;
## then the nearest. [param fallback] when no walk gets within 12 m.
func _counter_front(at: Vector3, fallback: Vector3) -> Vector3:
	var ends: Array[Vector3] = []
	for i in 8:
		var angle := TAU * float(i) / 8.0
		var street := NpcNav.closest_point(at + Vector3(cos(angle), 0.0, sin(angle)) * 25.0)
		if absf(street.y - at.y) > 4.0 or _inside_building(street):
			continue
		var path := NpcNav.path_toward(street, at)
		if path.is_empty():
			continue
		var end := path[path.size() - 1]
		if _flat(end, at) <= 12.0 and absf(end.y - at.y) <= 2.0:
			ends.append(end)
	var best := fallback
	var best_votes := 0
	var best_gap := INF
	for end: Vector3 in ends:
		var votes := ends.filter(func(other: Vector3) -> bool: return other.distance_to(end) <= 3.0).size()
		var gap := _flat(end, at)
		if votes > best_votes or (votes == best_votes and gap < best_gap):
			best_votes = votes
			best_gap = gap
			best = end
	return best


## No navmesh yet (a fight right after a load): a spot on the ring by
## raycast ([method _ground_spot]), then a closer one. Vector3.INF if none.
func _ground_ring_spot(sector: float, center: Vector3, ring: Vector2, used: Array[Vector3],
		clear: float) -> Vector3:
	for attempt in SPAWN_TRIES * 2:
		var near := attempt >= SPAWN_TRIES
		var spread := PI if near or attempt >= SPAWN_TRIES / 2 else 0.6
		var angle := sector + randf_range(-spread, spread)
		var dist := randf_range(NEAR_RING_IN, ring.x) if near else randf_range(ring.x, ring.y)
		var spot := _ground_spot(center + Vector3(cos(angle), 0.0, sin(angle)) * dist, center.y)
		if spot == Vector3.INF or _near_used(spot, used) \
				or _player_within(spot, clear * (0.5 if near else 1.0)):
			continue
		return spot
	return Vector3.INF


## The floor under [param guess] within 4 m of [param floor_y]: level
## ground, open to the sky (not in a building, under a bridge or a canopy)
## and with room for a body. Vector3.INF if not.
func _ground_spot(guess: Vector3, floor_y: float) -> Vector3:
	if WorldRuntime.current == null or not WorldRuntime.current.is_inside_tree():
		return Vector3.INF
	var space := WorldRuntime.current.get_world_3d().direct_space_state
	var down := PhysicsRayQueryParameters3D.create(Vector3(guess.x, floor_y + 4.0, guess.z),
		Vector3(guess.x, floor_y - 4.0, guess.z), 1)
	var hit := space.intersect_ray(down)
	if hit.is_empty() or (hit["normal"] as Vector3).y < 0.7:
		return Vector3.INF
	var feet: Vector3 = hit["position"]
	var up := PhysicsRayQueryParameters3D.create(feet + Vector3.UP * 0.3,
		feet + Vector3.UP * AMBUSH_ROOF_RAY, 1)
	if not space.intersect_ray(up).is_empty() or _inside_building(feet) or not _body_fits(feet):
		return Vector3.INF
	return feet + Vector3.UP * 0.05


## Server: waits for the navmesh a shop squad's spot search needs, at most
## [constant NAV_WAIT]. False once the fight at [param id] is over.
func _nav_or_over(id: StringName, kind: StringName) -> bool:
	var waited := 0.0
	while not NpcNav.is_ready() and waited < NAV_WAIT and event_kind() == kind and event_shop() == id:
		await get_tree().create_timer(0.5).timeout
		waited += 0.5
	return event_kind() == kind and event_shop() == id


## Server: the shop's interior stays awake for the fight, so its doors and
## anyone fighting inside keep running while no player stands close.
func _hold_shop(at: Vector3) -> void:
	_release_shop()
	var b := BuildingInterior.around(at + Vector3.UP * 0.5, get_tree())
	if b != null:
		b.hold_awake(true)
		_held_shop = b


func _release_shop() -> void:
	if is_instance_valid(_held_shop):
		_held_shop.hold_awake(false)
	_held_shop = null


## Server: [param lost] fighters of the running shop fight will never stand
## (no spawn room, dropped as unreachable): off the count, so the last one
## standing still ends it.
func _crew_lost(lost: int) -> void:
	if lost <= 0 or _event.is_empty():
		return
	_event["total"] = maxi(int(_event.get("total", 0)) - lost, 0)
	_sync_crew(true)


## Server: the live crew's node names (their pins) and the count left
## (standing plus squads still to come) into [member _event], sent on change.
func _sync_crew(force: bool = false) -> void:
	if not (event_kind() in [&"extort", &"retake", &"steal"]):
		return
	var names: Array = []
	for npc: Variant in _fighters:
		if is_instance_valid(npc) and not (npc as GangNpc).is_dead():
			names.append(String((npc as Node).name))
	var left := names.size() + (_squads_left * CREW_PER_SQUAD if event_kind() == &"extort" else 0)
	left = mini(left, int(_event.get("total", left)))
	if not force and names == _event.get("crew", []) and left == int(_event.get("left", -1)):
		return
	_event["crew"] = names
	_event["left"] = left
	_push_state()


## Server, every poll of an extortion: a fighter that fell through the map,
## or has gone [constant STUCK_SECONDS] without closing in on the shop while
## not fighting and nowhere near it or a player, is moved ([method _replace]).
func _watch_fighter(npc: GangNpc, at: Vector3, step: float) -> void:
	var pos := npc.global_position
	if pos.y >= at.y - FALL_DROP:
		var gap := _flat(pos, at)
		# Hunting counts while somebody is still in the fight's range.
		var fighting := npc.is_hunting() and _living_within(pos, FIGHT_RADIUS)
		if fighting or gap <= ENGAGE_RADIUS * 0.5 or _living_within(pos, ENGAGE_RADIUS) \
				or _flat(pos, _shop_entry(at)) <= AT_SHOP:
			npc.set_meta(&"turf_best", gap)
			npc.set_meta(&"turf_still", 0.0)
			return
		if gap < float(npc.get_meta(&"turf_best", INF)) - 1.0:
			npc.set_meta(&"turf_best", gap)
			npc.set_meta(&"turf_still", 0.0)
			return
		var still := float(npc.get_meta(&"turf_still", 0.0)) + step
		npc.set_meta(&"turf_still", still)
		if still < STUCK_SECONDS:
			return
	_replace(npc, at)


## Server: [param npc] to a fresh checked spot on [constant REPLACE_RING],
## marching on the shop again. After [constant MAX_REPLACE] moves, or with
## nowhere to put it, it is dropped from the fight and the count.
func _replace(npc: GangNpc, at: Vector3) -> void:
	var moves := int(npc.get_meta(&"turf_moves", 0)) + 1
	var spot := Vector3.INF
	if moves <= MAX_REPLACE:
		spot = _squad_spot(0, 1, at, randf() * TAU, REPLACE_RING, [], true, REPLACE_CLEAR)
	if spot == Vector3.INF:
		_fighters.erase(npc)
		npc.queue_free()
		_crew_lost(1)
		return
	npc.set_meta(&"turf_moves", moves)
	npc.set_meta(&"turf_best", INF)
	npc.set_meta(&"turf_still", 0.0)
	npc.velocity = Vector3.ZERO
	npc.global_position = spot
	npc.net_position = spot
	npc.home_position = spot
	npc.reset_physics_interpolation()
	npc.ped_clear_chase()
	npc.march_to(_shop_entry(at) + Vector3(randf_range(-2.5, 2.5), 0.0, randf_range(-2.5, 2.5)))


func on_player_down(_player: Player = null) -> void:
	if not NetUtil.is_server(self) or _event.is_empty():
		return
	_poll_left = 0.0


func _process(delta: float) -> void:
	# The title-screen world runs offline as its own server on the last
	# session's turf: no income, attacks or ambushes on the menu.
	if not NetUtil.is_server(self) or WorldRuntime.current == null or not Net.is_online():
		return
	_tick_income()
	_tick_attack(delta)
	if not unlocked():
		return
	if _quiet > 0.0 and not is_busy():
		_quiet = maxf(_quiet - delta, 0.0)
	_tick_calls(delta)
	_tick_ambush(delta)
	_tick_raid_schedule(delta)
	_poll_left -= delta
	if _poll_left > 0.0:
		return
	_poll_left = POLL_SECONDS
	if not _event.is_empty():
		_tick_fight(POLL_SECONDS)


## Host: the shop attack a call announced comes when its clock runs out. One
## rung before a heist, mission or job started waits that out like a raid
## ([method raid_blocker]; the laundromat and every other bought shop), then a
## breather ([constant TurfCatalog.RAID_AFTER_MISSION]). Before, it hit the
## shop in the middle of the run.
func _tick_attack(delta: float) -> void:
	if _attack_in < 0.0:
		return
	if raid_blocker() != "":
		_attack_in = maxf(_attack_in, TurfCatalog.RAID_AFTER_MISSION)
		return
	_attack_in -= delta
	# The spot search started with the call ([method _prepare_attack]) ends
	# well inside the delay; without it, [method _start_attack] looks itself.
	if _attack_in < 0.0:
		var spot: Vector3 = _pending_attack.get("spot", Vector3.INF)
		var id := StringName(_pending_attack.get("shop", &""))
		var kind := StringName(_pending_attack.get("kind", &"retake"))
		_pending_attack = {}
		_attack_in = -1.0
		_start_attack(id, kind, spot)


func _tick_income() -> void:
	var now := GameState.clock()
	if _last_clock < 0.0 or now < _last_clock:
		_last_clock = now
		return
	var hours := (now - _last_clock) * 24.0
	if hours < 0.25:
		return
	_last_clock = now
	var changed := false
	for id: StringName in kastel_shops():
		var state: Dictionary = _shops[String(id)]
		var cap := shop_rate(id) * TurfCatalog.POT_HOURS
		var pot := minf(float(state["pot"]) + shop_rate(id) * hours, cap)
		if int(pot) != int(state["pot"]):
			changed = true
		state["pot"] = pot
	if changed:
		_push_state()


func _tick_fight(step: float) -> void:
	if event_kind() == &"raid":
		_tick_raid(step)
		return
	var alive: Array = []
	for entry: Variant in _fighters:
		if not is_instance_valid(entry):
			continue
		var npc := entry as GangNpc
		if npc == null or npc.is_queued_for_deletion() or npc.is_dead():
			continue
		alive.append(npc)
	_fighters = alive
	var at: Vector3 = _event.get("at", Vector3.ZERO)
	match event_kind():
		&"extort":
			# Stuck, fallen or walled off: moved closer in, or dropped from
			# the count, so the last one standing can always be reached.
			for npc: GangNpc in _fighters.duplicate():
				_watch_fighter(npc, at, step)
			for npc: GangNpc in _fighters:
				_engage(npc, at)
			_sync_crew()
			if _squads_left <= 0 and _fighters.is_empty():
				_extort_won()
				return
			if _living_within(at, FIGHT_RADIUS):
				_away_for = 0.0
			else:
				_away_for += step
				if _away_for >= LEAVE_GRACE:
					_extort_lost()
		&"retake", &"steal":
			# The crew is still on its way in ([method _start_attack]).
			if _squads_left > 0:
				return
			_fight_time += step
			for npc: GangNpc in _fighters.duplicate():
				_engage(npc, at)
				if not npc.is_hunting():
					_shop_walk_step(npc, at, step)
			_sync_crew()
			# Dead or gone, whoever did it (players, cops, a car, a fall).
			if _fighters.is_empty():
				_attack_defended()
				return
			var at_shop := false
			for npc: GangNpc in _fighters:
				if _flat(npc.global_position, at) <= AT_SHOP or bool(npc.get_meta(&"turf_in", false)):
					at_shop = true
			if at_shop and not _living_within(at, DEFEND_RADIUS):
				_hold_for += step
				if _hold_for >= ATTACK_HOLD:
					_attack_succeeded()
					return
			else:
				_hold_for = maxf(0.0, _hold_for - step)
			# Stuck, lost or busy with the cops a block away, or out of time:
			# the shop held. The stragglers go home.
			if _tick_stray(at, _fight_time, step, _shop_entry(at)) or _fight_time >= ATTACK_LIMIT:
				_despawn_all()
				_attack_defended()
		&"ambush":
			var target := NetUtil.player_for_peer(int(_event.get("target", 0)))
			if _fighters.is_empty():
				_end_event()
				if target != null:
					_toast_one(target.peer_id, "Ambush beaten off.", true)
				return
			if target == null or target.is_dead() \
					or _flat(target.global_position, _fighters[0].global_position) > AMBUSH_LEASH:
				_despawn_all()
				_end_event()


## Server: true once the crew of a shop attack or raid has had nobody in the
## fight for [constant TurfCatalog.RAID_STRAY_SECONDS], after
## [constant TurfCatalog.RAID_ARRIVE_SECONDS] of [param time]. "In the fight"
## is a live attacker who is not running, inside the raided place, within
## [constant TurfCatalog.RAID_NEAR] of [param at] or of [param door] (the
## street door the crew watch brings a stuck crew back to) or within
## [constant ENGAGE_RADIUS] of a living player.
func _tick_stray(at: Vector3, time: float, step: float, door: Vector3 = Vector3.INF) -> bool:
	if time < TurfCatalog.RAID_ARRIVE_SECONDS:
		_stray_for = 0.0
		return false
	for entry: Variant in _fighters:
		var npc := entry as GangNpc
		if npc == null or not is_instance_valid(npc) or npc.is_dead() or npc.fleeing:
			continue
		# Inside the place under raid counts too (a big garage's far corner).
		if _flat(npc.global_position, at) <= TurfCatalog.RAID_NEAR \
				or (door != Vector3.INF and _flat(npc.global_position, door) <= TurfCatalog.RAID_NEAR) \
				or (event_kind() == &"raid" and _raid_holds(npc.global_position)) \
				or _living_within(npc.global_position, ENGAGE_RADIUS):
			_stray_for = 0.0
			return false
	_stray_for += step
	return _stray_for >= TurfCatalog.RAID_STRAY_SECONDS


func _engage(npc: GangNpc, at: Vector3) -> void:
	if npc.is_hunting():
		return
	var target := _nearest_living(npc.global_position)
	if target == null:
		return
	var dist := _flat(target.global_position, npc.global_position)
	var at_shop := _flat(npc.global_position, at) <= ENGAGE_RADIUS
	if dist <= ENGAGE_RADIUS or (at_shop and dist <= FIGHT_RADIUS):
		npc.join_chase(target)


func _extort_won() -> void:
	var id := event_shop()
	_end_event()
	_take_shop(id, "The Harbour Boys are down. %s pays the Kastel now." % shop_name(id))


func _extort_lost() -> void:
	var id := event_shop()
	_despawn_all()
	_end_event()
	(_shops[String(id)] as Dictionary)["cool"] = GameState.clock() + FAIL_COOLDOWN_HOURS / 24.0
	_toast_all("The Harbour Boys kept %s." % shop_name(id), false)
	_push_state()


func _attack_defended() -> void:
	var id := event_shop()
	_end_event()
	_toast_all("%s held. The Harbour Boys won't forget it." % shop_name(id), true)
	if Gangs != null:
		Gangs.add_respect(Gangs.family_id(), DEFEND_RESPECT)
	if QuestLog != null:
		QuestLog.note_event(&"shop_defended", {"shop": id})


func _attack_succeeded() -> void:
	var id := event_shop()
	var kind := event_kind()
	var state: Dictionary = _shops[String(id)]
	if kind == &"retake" and not shop_bought(id):
		state["owner"] = TurfCatalog.HARBOUR
		state["pot"] = 0.0
		_toast_all("The Harbour Boys took %s back." % shop_name(id), false)
	else:
		state["pot"] = 0.0
		_toast_all("The Harbour Boys cleaned out the %s protection money." % shop_name(id), false)
	_despawn_all()
	_end_event()


func _end_event() -> void:
	# A hit on a shop or a flat, won or lost: the next one waits out the gap.
	if event_kind() in [&"retake", &"steal", &"raid"]:
		_quiet = TurfCatalog.ATTACK_GAP
	_stray_for = 0.0
	_release_shop()
	_event = {}
	# Live leftovers stay listed for [method _despawn_all]; bodies go, so the
	# next fight (a raid counts its dead) never sees them.
	_fighters = _fighters.filter(func(n: Variant) -> bool:
		return is_instance_valid(n) and not (n as GangNpc).is_dead())
	if multiplayer.multiplayer_peer != null:
		_rpc_call_over.rpc()
	_answered = &""
	_changed()


func _despawn_all() -> void:
	for npc: Variant in _fighters:
		if is_instance_valid(npc) and not (npc as GangNpc).is_dead():
			(npc as Node).queue_free()
	_fighters.clear()
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as GangNpc
		if npc != null and npc.has_meta(&"turf_fighter") and not npc.is_dead():
			npc.queue_free()


# --------------------------------------------------------------------------
# Calls (server schedules, every peer rings)
# --------------------------------------------------------------------------

func _tick_calls(delta: float) -> void:
	if is_busy() or _attack_in >= 0.0 or _quiet > 0.0:
		return
	# No shop is hit while anyone is on a heist, mission or job (the guard
	# flat raids have, [method raid_blocker]); the call clock waits too.
	if raid_blocker() != "":
		return
	_call_in -= delta
	if _call_in > 0.0:
		return
	_call_in = randf_range(CALL_EVERY.x, CALL_EVERY.y)
	var owned := kastel_shops()
	if owned.is_empty():
		return
	var id: StringName = owned[randi() % owned.size()]
	var kind := &"steal" if shop_bought(id) or (shop_pot(id) >= 20 and randf() < 0.5) else &"retake"
	server_ring(id, kind)


## Dev hook and scheduler: ring every peer about [param id].
func server_ring(id: StringName, kind: StringName) -> void:
	if not NetUtil.is_server(self) or shop_owner(id) != TurfCatalog.KASTEL:
		return
	_pending_attack = {"shop": id, "kind": kind}
	# Batch 17: the crew is there a few seconds after the call (was 60-120 s).
	_attack_in = crew_delay_override if crew_delay_override >= 0.0 else TurfCatalog.CALL_TO_SPAWN
	print("[Turf] %s calls: %s in %.1f s" % [id, kind, _attack_in])
	_ring_local(id, kind)
	if multiplayer.multiplayer_peer != null:
		_rpc_ring.rpc(id, kind)
	_prepare_attack(_pending_attack)


## Server, while the shop's phone rings: the attack crew's start
## ([method _find_approach]) into [param pending] (the rung attack) as `spot`.
func _prepare_attack(pending: Dictionary) -> void:
	var at := shop_position(StringName(pending.get("shop", &"")))
	var entry := _shop_entry(at)
	var spot := await _find_approach(entry, entry, NpcNav.WALK_LAYER)
	if _pending_attack == pending:
		pending["spot"] = spot


@rpc("authority", "call_remote", "reliable")
func _rpc_ring(id: StringName, kind: StringName) -> void:
	_ring_local(id, kind)


func _ring_local(id: StringName, kind: StringName) -> void:
	_answered = &""
	incoming_call.emit(id, kind)


## Server: a bought shop's keeper rings every peer because the shelves are
## bare ([Stores]). No squad follows, so the turf call state is left alone.
func server_ring_stock(id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	incoming_call.emit(id, &"stock")
	if multiplayer.multiplayer_peer != null:
		_rpc_ring_stock.rpc(id)


@rpc("authority", "call_remote", "reliable")
func _rpc_ring_stock(id: StringName) -> void:
	if NetUtil.from_server(self):
		incoming_call.emit(id, &"stock")


## Local phone: the player picked up.
func answer_call(id: StringName, kind: StringName) -> String:
	if kind == &"stock":
		return Stores.stock_call_line(id)
	if kind == &"raid":
		return "Yo, it's your neighbour. There's Harbour guys on the stairs with a fucking drill, " \
			+ "and they're asking which door is yours.\n\nI didn't tell them shit. Get over here."
	_answered = id
	turf_changed.emit()
	if kind == &"steal":
		return "Boss, they're coming for the money! Harbour Boys, few minutes out. Get here!\n\n" \
			+ "A new voice: \"Yeah, we're coming. Bring your Kastel friends. Bring a mop too.\""
	return "Harbour Boys were just here asking who I pay now. They'll be back with guns!\n\n" \
		+ "A new voice: \"Hear that, Kastel? This shop's ours now. Come take it back, if you've got the balls.\""


@rpc("authority", "call_remote", "reliable")
func _rpc_call_over() -> void:
	_answered = &""
	turf_changed.emit()


# --------------------------------------------------------------------------
# Ambush (server)
# --------------------------------------------------------------------------

func _tick_ambush(delta: float) -> void:
	for peer: Variant in _ambush_cool.keys():
		_ambush_cool[peer] = float(_ambush_cool[peer]) - delta
		if float(_ambush_cool[peer]) <= 0.0:
			_ambush_cool.erase(peer)
	# Harbour Boys don't care who walks their streets before the First Job.
	if not GangNpc.harbour_wary():
		_street_for.clear()
		return
	_street_check -= delta
	if _street_check <= 0.0:
		_street_check = AMBUSH_STREET_CHECK
		_track_street_time()
	_ambush_roll -= delta
	if _ambush_roll > 0.0:
		return
	_ambush_roll = AMBUSH_ROLL_EVERY
	if is_busy() or (HqRaid != null and HqRaid.is_running()):
		return
	if Heists != null and Heists.is_running():
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead() or _ambush_cool.has(player.peer_id):
			continue
		if float(_street_for.get(player.peer_id, 0.0)) < AMBUSH_STREET_SECONDS:
			continue
		if randf() >= AMBUSH_CHANCE:
			continue
		_ambush_cool[player.peer_id] = AMBUSH_COOLDOWN
		_street_for.erase(player.peer_id)
		_start_ambush(player)
		return


## Counts how long each player has been out on Harbour streets. Indoors,
## in the sewers ([method SewerChunk.holds]; low streets count as streets)
## or on Kastel ground resets the count.
func _track_street_time() -> void:
	var seen: Dictionary = {}
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null:
			continue
		seen[player.peer_id] = true
		if player.is_dead() or not _on_harbour_street(player):
			_street_for.erase(player.peer_id)
			continue
		_street_for[player.peer_id] = float(_street_for.get(player.peer_id, 0.0)) + AMBUSH_STREET_CHECK
	for peer: Variant in _street_for.keys():
		if not seen.has(peer):
			_street_for.erase(peer)


func _on_harbour_street(player: Player) -> bool:
	var at := player.global_position
	if SewerChunk.holds(at, get_tree()) or control_at(at) != TurfCatalog.HARBOUR:
		return false
	if ApartmentZone.contains_player(player) or _inside_building(at):
		return false
	var head := at + Vector3.UP * 1.7
	var ray := PhysicsRayQueryParameters3D.create(head, head + Vector3.UP * AMBUSH_ROOF_RAY)
	ray.exclude = [player.get_rid()]
	return player.get_world_3d().direct_space_state.intersect_ray(ray).is_empty()


## Inside any [BuildingInterior] hollow (every district's, not only the
## first `Buildings` folder's), with half a metre of slack.
func _inside_building(at: Vector3) -> bool:
	for node: Node in get_tree().get_nodes_in_group(BuildingInterior.GROUP):
		var b := node as BuildingInterior
		if b != null and b.holds_point(at, 0.5):
			return true
	return false


# --------------------------------------------------------------------------
# Flat raids (server)
# --------------------------------------------------------------------------

func raid_unlocked() -> bool:
	return QuestLog != null and QuestLog.is_done(TurfCatalog.RAID_UNLOCK)


## Name of the flat under raid (every peer), or "".
func raid_flat_name() -> String:
	if event_kind() != &"raid" or RealEstate == null:
		return ""
	return String(RealEstate.row(event_shop()).get("name", "your flat"))


## Host: a flat raid is on and the police keep out of it
## ([method PoliceChaseDirector.police_held]): no chase unit, patrol pair,
## police traffic car or pulled-in officer, until the raid ends or a player
## goes down near the raided place (the defender died to them).
func raid_holds_police() -> bool:
	return event_kind() == &"raid" and not _raid.is_empty() \
		and not bool(_raid.get("police_back", false))


## Host: a 911 call or report about a player at [param at] is part of the raid
## fight (within [constant TurfCatalog.RAID_POLICE_RANGE] of the raided door
## while [method raid_holds_police]) and makes nobody WANTED.
func raid_hides_report(at: Vector3) -> bool:
	if not raid_holds_police():
		return false
	var hall: Variant = _raid.get("hall")
	return hall is Vector3 and _flat(at, hall) <= TurfCatalog.RAID_POLICE_RANGE


## Seconds to the next scheduled raid (real time), or -1.
func raid_due_in() -> float:
	return _raid_in


## Host: the raid counting down is the story's (the first one, a retry after
## losing before any repel, or any raid while Home Turf's "Defend your place"
## is still open). It ignores the shared quiet, phone jobs and weed deals.
func raid_story_pending() -> bool:
	return _raid_in >= 0.0 and (not _raid_repelled or home_turf_waiting())


## Every peer: Home Turf's "Defend your place" row is open, waiting on a
## repelled raid ([constant TurfCatalog.RAID_STORY_ROW]).
func home_turf_waiting() -> bool:
	return QuestLog != null and QuestLog.objective_open(TurfCatalog.RAID_STORY_ROW)


## Host: seconds of quiet left before another shop attack or raid may start.
func quiet_left() -> float:
	return _quiet


## Owned places a crew can hit: `{property, building, apt}` with a door.
## Flats and whole buildings by flat; a garage is apt -1 (the whole hall).
func raid_targets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if RealEstate == null:
		return out
	for row: Dictionary in RealEstate.owned_listings():
		var kind := StringName(row.get("kind", &""))
		var id := StringName(row.get("id", &""))
		var b := RealEstate.property_building(id)
		if b == null:
			continue
		var apts: Array[int] = []
		match kind:
			&"flat":
				apts.append(int(row.get("apt", 0)))
			&"building":
				for i in b.apartment_count():
					apts.append(i)
			RealEstate.GARAGE:
				apts.append(-1)
		for apt: int in apts:
			if not _raid_entry(b, id, apt).is_empty():
				out.append({"property": id, "building": b, "apt": apt})
	return out


func _raid_entry(b: BuildingInterior, id: StringName, apt: int) -> Dictionary:
	return RealEstate.flat_entry(b, apt) if apt >= 0 else RealEstate.garage_entry(b, id)


## [param at] is inside the place under raid.
func _raid_holds(at: Vector3) -> bool:
	var b: BuildingInterior = _raid.get("building")
	if b == null or not is_instance_valid(b):
		return false
	var apt := int(_raid.get("apt", -1))
	return b.apartment_at(at) == apt if apt >= 0 else b.holds_point(at)


## Host: a live completion of the unlock row (not a dev skip or a load, which
## complete it silently) schedules the first raid a minute or two out, after
## Tino's warning call.
func _on_objective_completed(id: StringName, _text: String) -> void:
	if not NetUtil.is_server(self) or id != TurfCatalog.RAID_UNLOCK:
		return
	if _raid_count == 0 and _raid_in < 0.0 and _raid_next < 0.0 and event_kind() != &"raid":
		_raid_in = randf_range(TurfCatalog.RAID_FIRST_IN.x, TurfCatalog.RAID_FIRST_IN.y)


## Host: why no flat raid (or shop attack, or HQ raid) may start now ("" =
## it may). Anyone in the session on a heist or mission (its ready check and
## summary too), the HQ raid, any turf fight (an extortion), a phone job or a
## weed deal set up holds it off. A taken contact job (Tino's, Bones's work)
## does not (Hot Fixes 0.14.28): raids can come any time.
## Batch 19: only a job of a player in the session holds it (jobs are saved
## per account: a crewmate who took one and left held every raid for good),
## and Home Turf's own raid ([param story]) waits on runs only, not on phone
## jobs or weed deals (a crew grinding jobs never got its story raid).
func raid_blocker(story: bool = false) -> String:
	if WorldEvents != null:
		var why := WorldEvents.session_blocker()
		if why != "":
			return why
	if story:
		return ""
	if Jobs != null and _session_on_job():
		return "phone job"  # NO_TRANSLATE
	if WeedDeals != null and WeedDeals.has_deal():
		return "weed deal"  # NO_TRANSLATE
	return ""


## Host: a player in the session is on a phone job (his own or a crew's).
## Asked every frame while a hit is due: the player walk is kept a second.
func _session_on_job() -> bool:
	if not Jobs.any_active():
		return false
	var now := Time.get_ticks_msec()
	if now - _jobs_seen_ms < 1000:
		return _jobs_seen
	_jobs_seen_ms = now
	_jobs_seen = false
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and not Jobs.job_for(player).is_empty():
			_jobs_seen = true
			break
	return _jobs_seen


## Host: counts down to the next raid (first one, a retry after a loss, or
## every few in-game days) and fires it. Waits out the HQ raid, any other turf
## fight, a shop attack on its way, and the quiet after the last hit
## ([constant TurfCatalog.ATTACK_GAP]); Home Turf's own raids (before the
## first repel) skip that quiet so the story never stalls on it. A raid that
## falls due while anyone is on a heist, mission or job ([method raid_blocker])
## is kept, not dropped: it starts [constant TurfCatalog.RAID_AFTER_MISSION] s
## after that ends.
func _tick_raid_schedule(delta: float) -> void:
	if not raid_unlocked():
		return
	# Batch 19: Home Turf waits on a raid nothing has on the clock (a save
	# from before the clock, a quest jump, a repel the row missed): one is
	# put on it, so "Defend your place" can never wait for good. Looked at
	# every STORY_LOOK s (the row lookup walks the quest catalog).
	_story_look -= delta
	if _raid_in < 0.0 and not is_busy() and _story_look <= 0.0:
		_story_look = STORY_LOOK
		if home_turf_waiting():
			_raid_in = randf_range(TurfCatalog.RAID_FIRST_IN.x, TurfCatalog.RAID_FIRST_IN.y)
			_raid_next = -1.0
			print("[Turf] Home Turf waits on a raid with none due: one in %.0f s" % _raid_in)
	if is_busy() or _attack_in >= 0.0:
		return
	if _quiet > 0.0 and not raid_story_pending():
		return
	var due := false
	if _raid_in >= 0.0:
		_raid_in = maxf(_raid_in - delta, 0.0)
		due = _raid_in <= 0.0
	elif _raid_next >= 0.0:
		due = GameState.clock() >= _raid_next
	if not due:
		return
	if raid_blocker(raid_story_pending()) != "":
		_raid_hold = TurfCatalog.RAID_AFTER_MISSION
		return
	if _raid_hold > 0.0:
		_raid_hold = maxf(_raid_hold - delta, 0.0)
		return
	if _nearest_living(Vector3.ZERO) == null:
		return
	if not server_start_raid():
		# Nothing to hit yet (no flat bought): look again in a minute.
		_raid_in = 60.0
		_raid_next = -1.0


## Host (smoke, dev, scheduler): send a crew at an owned flat, [param property]
## or a random one. False when there is nothing to raid or a fight is on.
func server_start_raid(property: StringName = &"", only_apt: int = -2) -> bool:
	if not NetUtil.is_server(self) or is_busy():
		return false
	var options := raid_targets()
	if property != &"":
		options = options.filter(func(t: Dictionary) -> bool: return t["property"] == property)
	if only_apt > -2:
		options = options.filter(func(t: Dictionary) -> bool: return int(t["apt"]) == only_apt)
	elif raid_story_pending():
		# Home Turf's raid hits the place its "Defend your place" row pins
		# ([method Story.first_owned_place]: the crib first), not a random
		# owned flat across town while the crew waits in the garage.
		var home := options.filter(func(t: Dictionary) -> bool:
			return t["property"] == HeistCatalog.PLAYERS_GARAGE)
		if not home.is_empty():
			options = home
	if options.is_empty():
		return false
	# A random place the crew can walk to: a door no walk from its street door
	# reaches (a flat whose stairs are off the navmesh) is passed over while
	# another place is left to try ([constant RAID_PICK_TRIES]); one path ask each.
	options.shuffle()
	var pick: Dictionary = options[0]
	for i in mini(options.size(), RAID_PICK_TRIES):
		var t: Dictionary = options[i]
		var t_hall: Vector3 = _raid_entry(t["building"], StringName(t["property"]), int(t["apt"]))["hall"]
		var t_street := raid_street(t["building"], t_hall)
		if not NpcNav.is_ready() \
				or not NpcNav.find_path(NpcNav.closest_point(t_street), t_hall, RAID_LAYERS).is_empty():
			pick = t
			break
		print("[Turf] raid: no street walk reaches %s/%d, passed over" % [t["property"], int(t["apt"])])
	var b: BuildingInterior = pick["building"]
	var apt := int(pick["apt"])
	var id := StringName(pick["property"])
	var entry := _raid_entry(b, id, apt)
	var hall: Vector3 = entry["hall"]
	var street := raid_street(b, hall)
	_hit_token += 1
	_raid = {"building": b, "apt": apt, "door": entry["door"], "hall": hall, "escape": Vector3.INF,
		"street": street, "inside": entry.get("inside", hall), "breach": 0.0, "time": 0.0, "knock": 0.0,
		"targets": [], "fought": false, "carried": false, "taken": {"cash": 0, "items": 0}, "token": _hit_token}
	# Nobody may be near: the floors must hold the crew up.
	b.hold_awake(true)
	# "called": the neighbour rang, the crew shows up CALL_TO_SPAWN s later.
	_event = {"kind": &"raid", "shop": id, "at": hall, "target": 0, "phase": &"called"}
	_raid_count += 1
	_raid_in = -1.0
	_raid_next = -1.0
	_stray_for = 0.0
	print("[Turf] raid on %s/%d called: door %s, street door %s" % [id, apt, hall, street])
	_ring_raid(id)
	_toast_all("Harbour Boys are hitting %s! Get over there." % raid_flat_name(), false)
	_changed()
	_launch_raid(id, _hit_token)
	return true


## Server: the crew of the raid just called in. Its start is searched while
## the phone rings ([method _find_approach]: 25-40 m from the street door, a
## walk all the way to the flat's door, out of every player's sight), then,
## [constant TurfCatalog.CALL_TO_SPAWN] s after the call, three raiders show up
## there one a frame and march on the door. Before (Hot Fixes 0.14.28 and
## earlier) they spawned with the call, 40-58 m out, and a full NPC spawner
## sent nobody ("The Harbour Boys never made it").
func _launch_raid(id: StringName, token: int) -> void:
	var called := Time.get_ticks_msec()
	var hall: Vector3 = _raid["hall"]
	var street: Vector3 = _raid["street"]
	# Batch 19: a place with raid_spawn sockets (the crib) gets its crew there
	# and only there; the search round the block is for places without any.
	var walks: Array[float] = []
	var sockets := raid_sockets(street, hall, walks)
	_raid["sockets"] = sockets
	_raid["socket_walks"] = walks
	var spot := Vector3.INF
	if not sockets.is_empty():
		spot = _pick_raid_socket(sockets, street)
	else:
		spot = await _find_approach(street, hall, RAID_LAYERS)
	if not _hit_live(&"raid", id, token):
		return
	var delay := crew_delay_override if crew_delay_override >= 0.0 else TurfCatalog.CALL_TO_SPAWN
	var left := delay - float(Time.get_ticks_msec() - called) / 1000.0
	if left > 0.0:
		await get_tree().create_timer(left, false).timeout
		if not _hit_live(&"raid", id, token):
			return
		# Somebody walked up to it meanwhile: look again.
		if _player_within(spot, APPROACH_CLEAR) or _seen_by_player(spot):
			if not sockets.is_empty():
				spot = _pick_raid_socket(sockets, street)
			else:
				spot = await _find_approach(street, hall, RAID_LAYERS)
			if not _hit_live(&"raid", id, token):
				return
	_raid["escape"] = spot
	print("[Turf] raid on %s: crew at %s%s, %.0f m from the street door, %.0f m from the door, %.1f s after the call" % [  # NO_TRANSLATE
		id, spot, " (raid_spawn socket, %d here)" % sockets.size() if not sockets.is_empty() else "",
		_flat(spot, street), spot.distance_to(hall), float(Time.get_ticks_msec() - called) / 1000.0])
	var crew := await _spawn_raiders(spot, TurfCatalog.RAID_CREW, id, token)
	if not _hit_live(&"raid", id, token):
		return
	if crew.is_empty():
		print("[Turf] raid on %s: no raider could spawn at %s" % [id, spot])
	_event["phase"] = &"coming"
	_push_state()


## Server, over frames: [param count] raiders of the raid [param token] at
## [param spot], each set up to march on the door ([method _spawn_crew]).
## Counts them in `_raid.spawned` ([method _raid_top_up]).
func _spawn_raiders(spot: Vector3, count: int, id: StringName, token: int) -> Array[GangNpc]:
	var hall: Vector3 = _raid["hall"]
	var setup := func(npc: GangNpc) -> void:
		npc.raid_keys = true
		npc.set_meta(&"raid_loot", {})
		npc.set_meta(&"raid_target", -1)
		npc.set_meta(&"raid_grab", 0.0)
		npc.march_to(hall)
	var crew: Array[GangNpc] = await _spawn_crew(spot, count, hall, RAID_LAYERS,
		_hit_live.bind(&"raid", id, token), setup)
	if _hit_live(&"raid", id, token):
		_raid["spawned"] = int(_raid.get("spawned", 0)) + crew.size()
	return crew


## Server: navmesh points of the [constant QuestSocket.RAID_SPAWN] sockets
## within [constant RAID_SOCKET_RANGE] of [param street] (the raided place's
## street door) that stand on the navmesh outdoors, have room for a body and
## walk all the way to [param hall] with the doors open
## ([constant RAID_LAYERS]). Empty without a navmesh or with none placed.
## [param walks] (if given) gets each one's walk to the door, in order.
func raid_sockets(street: Vector3, hall: Vector3, walks: Array[float] = []) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if not NpcNav.is_ready() or not is_inside_tree():
		return out
	for socket: Node3D in QuestSocket.all_of(QuestSocket.RAID_SPAWN, get_tree()):
		var at := socket.global_position
		if _flat(at, street) > RAID_SOCKET_RANGE:
			continue
		var spot := NpcNav.closest_point(at)
		if _flat(spot, at) > RAID_SOCKET_SNAP or absf(spot.y - at.y) > 1.5:
			print("[Turf] raid_spawn %s at %s is off the navmesh (nearest %s), skipped" % [socket.name, at, spot])
			continue
		var path := NpcNav.find_path(spot, hall, RAID_LAYERS)
		var walk := NpcNav.path_length(path, spot) if not path.is_empty() else -1.0
		if _inside_building(spot) or not _body_fits(spot) or walk < 0.0 or walk > RAID_SOCKET_WALK:
			print("[Turf] raid_spawn %s at %s has no way (%.0f m) to the door %s or no room, skipped" % [
				socket.name, at, walk, hall])
			continue
		out.append(spot)
		walks.append(walk)
	return out


## Server: the socket a crew starts on: one out of every player's sight and
## [constant APPROACH_CLEAR] off everyone, else one off everyone, else the
## one farthest from the nearest player. Random among the best, the ones
## [constant APPROACH_RING] `.x` or more from [param street] first (the near
## ones are for moving stuck raiders).
func _pick_raid_socket(sockets: Array[Vector3], street: Vector3) -> Vector3:
	var ranks: Array = [[], [], [], []] ## hidden far, hidden, clear far, clear
	var far := sockets[0]
	var far_d := -1.0
	for at: Vector3 in sockets:
		var player := _nearest_living(at)
		var d := _flat(player.global_position, at) if player != null else INF
		if d > far_d:
			far_d = d
			far = at
		if d < APPROACH_CLEAR:
			continue
		var out := 0 if _flat(at, street) >= APPROACH_RING.x else 1
		(ranks[2 + out] as Array).append(at)
		if not _seen_by_player(at):
			(ranks[out] as Array).append(at)
	for rank: Array in ranks:
		if not rank.is_empty():
			return rank.pick_random()
	return far


## Server: a raid socket for a raider stuck at [param from]: a walk to
## [param goal] at least [constant RAID_SOCKET_GAIN] m shorter than his
## (navmesh walks, not flat metres: a socket on the street under a flat is
## near on the map but a long way round), out of every player's sight (else
## just shorter), the shortest walk of those. Vector3.INF when none is.
func _socket_nearer(from: Vector3, goal: Vector3) -> Vector3:
	var sockets: Array = _raid.get("sockets", [])
	var walks: Array = _raid.get("socket_walks", [])
	if sockets.is_empty() or walks.size() != sockets.size():
		return Vector3.INF
	var start := NpcNav.closest_point(from)
	var path := NpcNav.find_path(start, goal, RAID_LAYERS)
	var gap := NpcNav.path_length(path, start) if not path.is_empty() else _flat(from, goal) * 1.5
	var best := Vector3.INF
	var best_walk := INF
	var best_seen := true
	for i in sockets.size():
		var at: Vector3 = sockets[i]
		var walk := float(walks[i])
		if walk > gap - RAID_SOCKET_GAIN or _player_within(at, APPROACH_CLEAR * 0.5):
			continue
		var seen := _seen_by_player(at)
		if best == Vector3.INF or (best_seen and not seen) \
				or (seen == best_seen and walk < best_walk):
			best = at
			best_walk = walk
			best_seen = seen
	return best


## Server, from [method _tick_raid]: the whole crew is dead or gone before
## [constant TurfCatalog.RAID_CREW] of them ever spawned (a full NPC
## spawner, a socket a car stood on): the rest come from the sockets (or the
## first spot), up to [constant RAID_TOP_UPS] times. True while that runs,
## so the raid is not judged over yet. A crew that got inside never tops up.
func _raid_top_up() -> bool:
	if bool(_raid.get("topping", false)):
		return true
	var missing := TurfCatalog.RAID_CREW - int(_raid.get("spawned", 0))
	var tops := int(_raid.get("top_ups", 0))
	if missing <= 0 or tops >= RAID_TOP_UPS or StringName(_event.get("phase", &"")) == &"inside":
		return false
	_raid["top_ups"] = tops + 1
	_raid["topping"] = true
	var sockets: Array[Vector3] = []
	sockets.assign(_raid.get("sockets", []))
	var spot: Vector3 = _pick_raid_socket(sockets, _raid.get("street", _raid["hall"])) \
		if not sockets.is_empty() else _raid["escape"]
	print("[Turf] raid on %s: crew gone with %d never spawned: %d more at %s (top-up %d)" % [
		event_shop(), missing, missing, spot, tops + 1])
	_top_up_crew.call_deferred(spot, missing, event_shop(), int(_raid.get("token", _hit_token)))
	return true


func _top_up_crew(spot: Vector3, count: int, id: StringName, token: int) -> void:
	await _spawn_raiders(spot, count, id, token)
	if _hit_live(&"raid", id, token):
		_raid["topping"] = false


## Server: the raid or shop attack of [param token] is still the one running.
func _hit_live(kind: StringName, id: StringName, token: int) -> bool:
	return is_inside_tree() and event_kind() == kind and event_shop() == id and _hit_token == token


## They walk in off the street: the building's street door ([param hall],
## the place's own door, when it has none).
func raid_street(b: BuildingInterior, hall: Vector3) -> Vector3:
	var frame := b.street_door_frame() if b != null else {}
	if frame.has("xf"):
		return b.to_global((frame["xf"] as Transform3D).origin)
	return hall


## Server: where a raid crew starts (or a stuck raider is moved to): a
## navmesh spot on [param ring] round [param street] (the building's street
## door), then closer in, that walks all the way to [param hall] (the flat's
## or garage's door) with the doors on the way open ([constant RAID_LAYERS]),
## outdoors, with room for a body and [param clear] m from every player.
## Before, the plain [method _squad_spot] took any spot whose walk only headed
## that way; one on a kerb island or behind parked cars kept raiders standing
## a block out for the whole raid. With no navmesh yet: bare ground by
## raycast; Vector3.INF only when nothing at all is found.
func raid_spawn_spot(street: Vector3, hall: Vector3, ring: Vector2, clear: float) -> Vector3:
	var sector := randf() * TAU
	if not NpcNav.is_ready():
		return _ground_ring_spot(sector, street, ring, [], clear)
	for wave in 2:
		var inner := ring.x if wave == 0 else NEAR_RING_IN
		var outer := ring.y if wave == 0 else ring.x
		var keep := clear if wave == 0 else clear * 0.5
		for attempt in SPAWN_TRIES:
			var spread := 0.6 if wave == 0 and attempt < SPAWN_TRIES / 2 else PI
			var angle := sector + randf_range(-spread, spread)
			var guess := street + Vector3(cos(angle), 0.0, sin(angle)) * randf_range(inner, outer)
			var spot := NpcNav.closest_point(guess)
			if _flat(spot, guess) > 8.0 or absf(spot.y - street.y) > 4.0 \
					or _flat(spot, street) < inner * 0.7:
				continue
			if _player_within(spot, keep) or _inside_building(spot):
				continue
			if _spot_ok(spot, hall, RAID_LAYERS):
				return spot
	return Vector3.INF


# --------------------------------------------------------------------------
# Crew approach (raids and shop attacks, server). Batch 17.
# --------------------------------------------------------------------------

## Server, over frames: where a crew walking to [param goal] over
## [param layers] shows up. Navmesh spots round [param anchor] (the place's
## street door): on [param ring] out of every player's sight, then on
## [param near] out of sight, then the same rings seen but
## [constant APPROACH_CLEAR] off everyone. Each: outdoors, room for a body,
## a walk that ends at [param goal]. One candidate a frame (crew delay 0:
## all in one go). With nothing found: the street door's own navmesh point,
## or [param goal] ([method _approach_fallback]), logged; Vector3.INF only
## with [param fallback] off.
func _find_approach(anchor: Vector3, goal: Vector3, layers: int, ring: Vector2 = APPROACH_RING,
		near: Vector2 = APPROACH_NEAR, fallback: bool = true) -> Vector3:
	if not NpcNav.is_ready():
		var bare := _ground_ring_spot(randf() * TAU, anchor, ring, [], APPROACH_CLEAR)
		return bare if bare != Vector3.INF or not fallback else anchor
	var spread := crew_delay_override != 0.0
	var sector := randf() * TAU
	for wave in 4:
		var band := ring if wave % 2 == 0 else near
		var hidden := wave < 2
		for attempt in APPROACH_TRIES:
			var angle := sector + TAU * float(attempt) / float(APPROACH_TRIES) + randf_range(-0.2, 0.2)
			var guess := anchor + Vector3(cos(angle), 0.0, sin(angle)) * randf_range(band.x, band.y)
			var spot := _approach_ok(guess, anchor, goal, layers, band, hidden)
			if spot != Vector3.INF:
				return spot
			if spread:
				await get_tree().process_frame
				if not is_inside_tree() or not NpcNav.is_ready():
					return anchor if fallback else Vector3.INF
	return _approach_fallback(anchor, goal, layers) if fallback else Vector3.INF


## One [method _find_approach] candidate: the navmesh point by [param guess]
## when it is a fair start, else Vector3.INF.
func _approach_ok(guess: Vector3, anchor: Vector3, goal: Vector3, layers: int, band: Vector2,
		hidden: bool) -> Vector3:
	var spot := NpcNav.closest_point(guess)
	if _flat(spot, guess) > 6.0 or absf(spot.y - anchor.y) > 4.0 or _flat(spot, anchor) < band.x * 0.7:
		return Vector3.INF
	if _player_within(spot, APPROACH_CLEAR) or (hidden and _seen_by_player(spot)):
		return Vector3.INF
	if _inside_building(spot) or SewerChunk.holds(spot, get_tree()) or not _body_fits(spot):
		return Vector3.INF
	if NpcNav.find_path(spot, goal, layers).is_empty():
		return Vector3.INF
	return spot


## Server: a living player within [constant APPROACH_SIGHT] has a clear line
## (World only: walls, buildings, the ground) from his eyes to the chest of a
## body standing at [param spot].
func _seen_by_player(spot: Vector3) -> bool:
	if WorldRuntime.current == null or not WorldRuntime.current.is_inside_tree():
		return false
	var space := WorldRuntime.current.get_world_3d().direct_space_state
	var chest := spot + Vector3.UP * 1.4
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var eye := player.global_position + Vector3.UP * 1.6
		if eye.distance_to(chest) > APPROACH_SIGHT:
			continue
		var ray := PhysicsRayQueryParameters3D.create(eye, chest, 1)
		ray.exclude = [player.get_rid()]
		if space.intersect_ray(ray).is_empty():
			return true
	return false


## No fair start anywhere round the place: the street door's own navmesh
## point when it walks to [param goal], else [param goal] itself (never a
## sewer point under the street). A hit never fails silently for want of a spot.
func _approach_fallback(anchor: Vector3, goal: Vector3, layers: int) -> Vector3:
	var door := NpcNav.closest_point(anchor)
	var at := door
	if SewerChunk.holds(door, get_tree()) or NpcNav.find_path(door, goal, layers).is_empty():
		at = NpcNav.closest_point(goal)
		if SewerChunk.holds(at, get_tree()):
			at = goal
	print("[Turf] no hidden start round %s: the crew shows up at %s" % [anchor, at])
	return at


## Server: room in the NPC spawner for one more body (no skip counted).
func _npc_room(world: WorldRuntime) -> bool:
	var spawner := world.npc_spawner
	if spawner == null or spawner.spawn_limit <= 0:
		return true
	var host := spawner.get_node_or_null(spawner.spawn_path)
	return host == null or host.get_child_count() < spawner.spawn_limit


## Server, over frames: [param count] Harbour Boys at [param spot], one a frame
## (hitch rule), each body's spread checked to walk to [param reach] over
## [param layers] ([method _spawn_squad]), [param setup] run on each. A full
## NPC spawner sends the farthest ambient walker home and the body takes the
## slot next frame ([method NpcDirector.free_farthest_walker]), for up to
## [constant CREW_ROOM_FRAMES] frames: before, a crew on a busy street (or a
## session at the NPC cap) never spawned at all. Stops when [param live]
## says the hit is over. Crew delay 0: no frame waits while there is room.
func _spawn_crew(spot: Vector3, count: int, reach: Vector3, layers: int, live: Callable,
		setup: Callable) -> Array[GangNpc]:
	var out: Array[GangNpc] = []
	var waits := 0
	var spread := crew_delay_override != 0.0
	while out.size() < count and waits < CREW_ROOM_FRAMES and live.call():
		var world := WorldRuntime.current
		if world == null:
			break
		var made: Array[GangNpc] = []
		if _npc_room(world):
			made = _spawn_squad(reach, spot, 1, false, reach, layers)
		elif world.director != null:
			world.director.free_farthest_walker()
		if made.is_empty():
			waits += 1
		else:
			setup.call(made[0])
			out.append(made[0])
		if spread or made.is_empty():
			await get_tree().process_frame
	if out.size() < count:
		print("[Turf] only %d of %d Harbour Boys could spawn at %s (NPC spawner full)" % [out.size(), count, spot])
	return out


## Server, every poll while a crew member walks to [param goal] (a raided
## door, a shop's street door) with nobody to fight: no headway (1 m closer)
## for [constant CREW_STUCK_SECONDS] -> a fresh path (goal nudged); as long
## again -> moved closer in, out of every player's sight
## ([method _relocate_crew]). Under [param floor_y] - [constant FALL_DROP]
## (through the map): back on his last floor at once. Never dropped: before,
## a raider stuck twice was freed, and a stuck shop attacker stood there till
## the attack timed out.
func _watch_crew(npc: GangNpc, goal: Vector3, anchor: Vector3, floor_y: float, layers: int,
		step: float) -> void:
	if bool(npc.get_meta(&"turf_moving", false)):
		return
	var pos := npc.global_position
	if pos.y < floor_y - FALL_DROP:
		var back: Vector3 = npc.get_meta(&"turf_safe", Vector3.INF)
		if back == Vector3.INF:
			back = _approach_fallback(anchor, goal, layers)
		print("[Turf] %s fell through the map at %s, put back at %s" % [npc.name, pos, back])
		_move_crew(npc, back, goal, false)
		return
	if npc.is_on_floor():
		npc.set_meta(&"turf_safe", pos)
	var gap := pos.distance_to(goal)
	var best := float(npc.get_meta(&"turf_best", INF))
	# At the door on its floor (others in the way) is there; a few metres
	# off but a floor below (the street under a flat's door) is not.
	if _near(pos, goal, RAID_DOOR_FIGHT) or _living_within(pos, ENGAGE_RADIUS) or gap < best - 1.0:
		npc.set_meta(&"turf_best", minf(gap, best))
		npc.set_meta(&"turf_still", 0.0)
		return
	var still := float(npc.get_meta(&"turf_still", 0.0)) + step
	npc.set_meta(&"turf_still", still)
	if still < CREW_STUCK_SECONDS:
		return
	npc.set_meta(&"turf_still", 0.0)
	if not bool(npc.get_meta(&"turf_repathed", false)):
		npc.set_meta(&"turf_repathed", true)
		print("[Turf] %s stuck at %s, %.1f m from %s: new path (hunting %s, rival fight %s, march %s, speed %.1f, floor %s)" % [
			npc.name, pos, gap, goal, npc.is_hunting(), npc.is_fighting_rival(), npc.march_target,
			Vector2(npc.velocity.x, npc.velocity.z).length(), npc.is_on_floor()])
		npc.ped_clear_chase()
		var turn := randf() * TAU
		npc.march_to(goal + Vector3(cos(turn), 0.0, sin(turn)) * randf_range(0.6, 1.0))
		return
	_relocate_crew(npc, goal, anchor, layers)


## Server, over frames: [param npc] (stuck after a fresh path) to a navmesh
## spot closer in ([constant CREW_MOVE_RING] round [param anchor]) that walks
## to [param goal], out of sight; after [constant CREW_MAX_MOVES] moves, or
## with none found, the street door / [param goal] ([method _approach_fallback]).
func _relocate_crew(npc: GangNpc, goal: Vector3, anchor: Vector3, layers: int) -> void:
	npc.set_meta(&"turf_moving", true)
	var moves := int(npc.get_meta(&"turf_moves", 0)) + 1
	var spot := Vector3.INF
	if moves <= CREW_MAX_MOVES:
		# Batch 19: a raid from sockets moves him to a socket nearer the door
		# (placed, checked to walk there); none nearer: the search as before.
		spot = _socket_nearer(npc.global_position, goal)
		if spot == Vector3.INF:
			spot = await _find_approach(anchor, goal, layers, CREW_MOVE_RING, CREW_MOVE_NEAR, false)
	if not is_instance_valid(npc) or npc.is_dead() or npc.is_queued_for_deletion():
		return
	npc.set_meta(&"turf_moving", false)
	if spot == Vector3.INF:
		spot = _approach_fallback(anchor, goal, layers)
	print("[Turf] %s stuck at %s, %.1f m from %s: moved to %s (move %d)" % [npc.name, npc.global_position,
		npc.global_position.distance_to(goal), goal, spot, moves])
	npc.set_meta(&"turf_moves", moves)
	_move_crew(npc, spot, goal, true)


## Server: [param npc] put down at [param spot], walking on to [param goal].
func _move_crew(npc: GangNpc, spot: Vector3, goal: Vector3, fresh: bool) -> void:
	npc.set_meta(&"turf_best", INF)
	npc.set_meta(&"turf_still", 0.0)
	if fresh:
		npc.set_meta(&"turf_repathed", false)
	npc.velocity = Vector3.ZERO
	npc.global_position = spot
	npc.net_position = spot
	npc.home_position = spot
	npc.reset_physics_interpolation()
	npc.ped_clear_chase()
	npc.march_to(goal)


## Server, every poll of a shop attack, for a crew member not fighting: walk
## to the shop's street door ([method _shop_entry]) under the crew watch
## ([method _watch_crew]); there, he counts as at the shop (`turf_in`) and
## walks in to the counter, opening the door ([member GangNpc.raid_keys]).
func _shop_walk_step(npc: GangNpc, at: Vector3, step: float) -> void:
	if bool(npc.get_meta(&"turf_in", false)):
		return
	var entry := _shop_entry(at)
	if _near(npc.global_position, entry, 3.0):
		npc.set_meta(&"turf_in", true)
		npc.raid_keys = true
		npc.march_to(at + Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)))
		return
	_watch_crew(npc, entry, entry, at.y, NpcNav.WALK_LAYER, step)


## Every peer: the neighbour rings.
func _ring_raid(id: StringName) -> void:
	_ring_local(id, &"raid")
	if multiplayer.multiplayer_peer != null:
		_rpc_ring.rpc(id, &"raid")


func _tick_raid(step: float) -> void:
	# Rung, the crew not there yet ([method _launch_raid]).
	if StringName(_event.get("phase", &"")) == &"called":
		return
	_raid["time"] = float(_raid.get("time", 0.0)) + step
	var escape: Vector3 = _raid["escape"]
	var hall: Vector3 = _raid["hall"]
	if not bool(_raid.get("police_back", false)) and _player_down_near(hall):
		# The defender died to them: the police may come again.
		_raid["police_back"] = true
	var alive: Array = []
	for entry: Variant in _fighters:
		if not is_instance_valid(entry):
			continue
		var npc := entry as GangNpc
		if npc == null or npc.is_queued_for_deletion():
			continue
		if npc.is_dead():
			# Killed, by anyone: whatever he carried drops where he fell.
			_raid_drop_loot(npc)
			_raid["fought"] = true
			continue
		alive.append(npc)
	_fighters = alive
	var phase := StringName(_event.get("phase", &"coming"))
	var at_door := false
	for npc: GangNpc in _fighters.duplicate():
		if npc.fleeing:
			if _flat(npc.global_position, escape) <= 3.0:
				_fighters.erase(npc)
				npc.queue_free()
			continue
		if npc.health < npc.max_health * TurfCatalog.RAID_FLEE_HEALTH:
			_raid_flee(npc)
			continue
		_raid_engage(npc)
		if npc.is_hunting():
			# Shooting at a defender from the door: the drill keeps going.
			if phase != &"inside" and _near(npc.global_position, hall, RAID_DOOR_FIGHT):
				at_door = true
			continue
		var street: Vector3 = _raid.get("street", hall)
		var floor_y := minf(minf(street.y, hall.y), escape.y)
		if phase != &"inside":
			if _near(npc.global_position, hall, RAID_AT_DOOR):
				at_door = true
				npc.set_meta(&"raid_in", true)
			else:
				_watch_crew(npc, hall, street, floor_y, RAID_LAYERS, step)
			continue
		if not bool(npc.get_meta(&"raid_in", false)):
			if _near(npc.global_position, hall, RAID_AT_DOOR) or _raid_holds(npc.global_position):
				npc.set_meta(&"raid_in", true)
			else:
				# Still on the way when the others broke in: on to the door
				# under the crew watch, not off after loot from the street.
				if npc.march_target == Vector3.INF:
					npc.march_to(hall)
				_watch_crew(npc, hall, street, floor_y, RAID_LAYERS, step)
				continue
		_raid_inside_step(npc, step, escape)
	if phase != &"inside":
		_raid_door_step(step, at_door)
	if _fighters.is_empty():
		# Never all spawned (a full NPC spawner): the rest come first.
		if _raid_top_up():
			return
		_raid_end(_raid_result())
	elif float(_raid["time"]) >= TurfCatalog.RAID_LIMIT \
			or _tick_stray(hall, float(_raid["time"]), step, _raid.get("street", hall)):
		# Out of time, or nobody left near the place (stuck on the way, no
		# path in, wandered off after the cops): whatever is in their pockets
		# is gone, and the rest is judged like a crew that left.
		for npc: GangNpc in _fighters:
			_raid_carry_out(npc)
		_raid_end(_raid_result())


## How a raid ends once the crew is dead, gone or out of time. Lost if any
## loot left with them, or if they got inside and walked out again without
## one of them being dropped (by anyone). Anything else is repelled: a crew
## killed or chased off, or one that died, vanished or got stuck on the way.
func _raid_result() -> StringName:
	if bool(_raid.get("carried", false)):
		return &"lost"
	if StringName(_event.get("phase", &"")) == &"inside" and not bool(_raid.get("fought", false)):
		return &"lost"
	return &"repelled"


## Raiders fight whoever comes close; they don't go looking across the map.
func _raid_engage(npc: GangNpc) -> void:
	var target := _nearest_living(npc.global_position)
	if target == null:
		return
	if _flat(target.global_position, npc.global_position) <= ENGAGE_RADIUS \
			and absf(target.global_position.y - npc.global_position.y) < 6.0:
		npc.join_chase(target)


## A raider at the door drills it; the lock gives after the breach time.
func _raid_door_step(step: float, at_door: bool) -> void:
	var door: Node3D = _raid.get("door") if is_instance_valid(_raid.get("door")) else null
	var open := door == null or not door.has_method(&"server_force_open") or bool(door.get("is_open"))
	if not at_door:
		return
	if StringName(_event.get("phase", &"")) != &"breach":
		_event["phase"] = &"breach"
		_push_state()
	var need := raid_breach_override if raid_breach_override >= 0.0 else TurfCatalog.RAID_BREACH_SECONDS
	if not open:
		_raid["breach"] = float(_raid["breach"]) + step
		_raid["knock"] = float(_raid["knock"]) - step
		if float(_raid["knock"]) <= 0.0:
			_raid["knock"] = 3.0
			door.call(&"server_knock", 1)
		if float(_raid["breach"]) < need:
			return
		door.call(&"server_force_open", _raid["hall"])
	_raid_go_inside()


func _raid_go_inside() -> void:
	_event["phase"] = &"inside"
	_raid["targets"] = _raid_loot_targets()
	# Empty-handed, they turn the place over a while before leaving.
	var search := raid_search_override if raid_search_override >= 0.0 else TurfCatalog.RAID_SEARCH_SECONDS
	_raid["search_until"] = float(_raid.get("time", 0.0)) + search
	_raid["search_spots"] = _raid_search_spots()
	_push_state()


## Where raiders search the place: navmesh points inside it on its floor, one
## (plus one jittered) per flat cell, or a grid over a garage's hall; at most
## [constant TurfCatalog.RAID_SEARCH_SPOTS], picked once when the door gives.
## The way in when nothing else is found.
func _raid_search_spots() -> Array:
	var b: BuildingInterior = _raid.get("building")
	var out: Array = []
	if b == null or not is_instance_valid(b):
		return out
	var apt := int(_raid.get("apt", -1))
	var guesses: Array[Vector3] = []
	if apt >= 0:
		for at: Vector3 in b.apartment_points(apt):
			guesses.append(at)
			guesses.append(at + Vector3(randf_range(-1.4, 1.4), 0.0, randf_range(-1.4, 1.4)))
	else:
		var lo := b.interior_min
		var hi := b.interior_max
		for i in 4:
			for j in 4:
				var x := lerpf(lo.x + 1.0, hi.x - 1.0, (float(i) + 0.5) / 4.0)
				var z := lerpf(lo.z + 1.0, hi.z - 1.0, (float(j) + 0.5) / 4.0)
				guesses.append(b.to_global(Vector3(x, lo.y, z)))
	guesses.shuffle()
	for guess: Vector3 in guesses:
		var spot := NpcNav.closest_point(guess + Vector3.UP * 0.2)
		if _flat(spot, guess) > 1.6 or absf(spot.y - guess.y) > 1.2 \
				or not _raid_holds(spot + Vector3.UP * 0.3):
			continue
		if out.any(func(o: Vector3) -> bool: return o.distance_to(spot) < 1.5):
			continue
		out.append(spot)
		if out.size() >= TurfCatalog.RAID_SEARCH_SPOTS:
			break
	if out.is_empty():
		out.append(NpcNav.closest_point(_raid.get("inside", _raid["hall"])))
	return out


## Server: the raid is inside and its search time
## ([constant TurfCatalog.RAID_SEARCH_SECONDS]) isn't up.
func raid_searching() -> bool:
	return event_kind() == &"raid" and StringName(_event.get("phase", &"")) == &"inside" \
		and float(_raid.get("time", 0.0)) < float(_raid.get("search_until", 0.0))


## Empty-handed, nothing left to take, search time not up: walk between the
## search spots and stand at each a moment (rummaging, half of them crouched).
## False once the time is up (he leaves). Per poll only distance checks; a new
## spot (one path ask by the mover) every few seconds. A player who shows up
## is fought by the usual engage ([method _raid_engage]) and the march's own
## eye ([method GangNpc._simulate_march]).
func _raid_search_step(npc: GangNpc, step: float) -> bool:
	if not raid_searching():
		return false
	var spots: Array = _raid.get("search_spots", [])
	if spots.is_empty():
		return false
	var spot: Vector3 = npc.get_meta(&"raid_spot", Vector3.INF)
	var left := float(npc.get_meta(&"raid_spot_left", 0.0)) - step
	if spot != Vector3.INF and not bool(npc.get_meta(&"raid_spot_at", false)) \
			and _near(npc.global_position, spot, 1.0):
		npc.set_meta(&"raid_spot_at", true)
		left = randf_range(TurfCatalog.RAID_SEARCH_PAUSE.x, TurfCatalog.RAID_SEARCH_PAUSE.y)
	if spot == Vector3.INF or left <= 0.0:
		var next := spot
		for i in 4:
			next = spots[randi() % spots.size()]
			if spots.size() == 1 or next.distance_to(npc.global_position) > 2.0:
				break
		spot = next
		npc.set_meta(&"raid_spot", spot)
		npc.set_meta(&"raid_spot_at", false)
		left = TurfCatalog.RAID_SEARCH_WALK
		npc.march_to(spot, npc.walk_speed, randf() < 0.5)
	elif npc.march_target != spot:
		# Back from a fight (or a grab that came to nothing): carry on searching.
		npc.march_to(spot, npc.walk_speed, npc.march_rummage)
	npc.set_meta(&"raid_spot_left", left)
	return true


## What's worth taking in the flat: racks with cash in their printers, then
## the most valuable loose or stashed stacks.
func _raid_loot_targets() -> Array:
	var b: BuildingInterior = _raid["building"]
	var racks: Array = []
	var stacks: Array = []
	var root := WorldRuntime.current.props_root if WorldRuntime.current != null else null
	if root == null or b == null or not is_instance_valid(b):
		return []
	for node: Node in root.get_children():
		if node is MoneyPrinterRack:
			var rack := node as MoneyPrinterRack
			if rack.cash_total() > 0 and _raid_holds(rack.global_position + Vector3.UP * 0.3):
				racks.append({"node": rack, "at": rack.global_position, "claimed": false})
		elif node is ItemPickup:
			var pickup := node as ItemPickup
			if pickup.is_hand_proxy() or pickup.net_carried_by != 0 or pickup.has_meta(&"quest_keep") \
					or not _raid_holds(pickup.global_position):
				continue
			var item := ItemDB.get_item(pickup.item_id)
			var value := pickup.count if GameState.is_cash(pickup.item_id) or pickup.is_money_bag() \
				else (item.sell_value if item != null else 1) * pickup.count
			stacks.append({"node": pickup, "at": pickup.global_position, "claimed": false, "value": value})
	stacks.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x["value"]) > int(y["value"]))
	return racks + stacks.slice(0, TurfCatalog.RAID_STASH_STACKS)


## Inside: walk to an unclaimed target, grab it, walk out with it. With
## nothing (left) to grab, search the place first ([method _raid_search_step]).
func _raid_inside_step(npc: GangNpc, step: float, escape: Vector3) -> void:
	var loot: Dictionary = npc.get_meta(&"raid_loot", {})
	var targets: Array = _raid["targets"]
	var index := int(npc.get_meta(&"raid_target", -1))
	if not loot.is_empty() or (index < 0 and not _raid_claim(npc)):
		# Empty-handed with nothing left to take: search a while first.
		if loot.is_empty() and _raid_search_step(npc, step):
			return
		npc.march_to(escape)
		# Empty-handed and out of the flat with nobody around: he's just gone.
		var gone := loot.is_empty() and not _raid_holds(npc.global_position) \
			and not _living_within(npc.global_position, ENGAGE_RADIUS)
		if gone or _flat(npc.global_position, escape) <= 3.0:
			_raid_carry_out(npc)
			_fighters.erase(npc)
			npc.queue_free()
		return
	index = int(npc.get_meta(&"raid_target", -1))
	var target: Dictionary = targets[index]
	if not is_instance_valid(target.get("node")):
		npc.set_meta(&"raid_target", -1)
		return
	var at: Vector3 = (target["node"] as Node3D).global_position
	if not _near(npc.global_position, at, 1.7):
		npc.march_to(at)
		npc.set_meta(&"raid_grab", 0.0)
		# No way to it (a rack across the room's way in): the navmesh walk ends
		# as close as it gets, often the floor below. Move on instead of waiting
		# out the raid there; the target stays claimed.
		var walk := float(npc.get_meta(&"raid_walk", 0.0)) + step
		npc.set_meta(&"raid_walk", walk)
		if walk >= TurfCatalog.RAID_REACH_SECONDS:
			npc.set_meta(&"raid_target", -1)
			npc.set_meta(&"raid_walk", 0.0)
		return
	npc.set_meta(&"raid_walk", 0.0)
	var grab := float(npc.get_meta(&"raid_grab", 0.0)) + step
	npc.set_meta(&"raid_grab", grab)
	if grab < TurfCatalog.RAID_GRAB_SECONDS:
		return
	npc.set_meta(&"raid_loot", _raid_take(target))
	npc.set_meta(&"raid_target", -1)
	npc.march_to(escape)


func _raid_claim(npc: GangNpc) -> bool:
	var targets: Array = _raid["targets"]
	for i in targets.size():
		var target: Dictionary = targets[i]
		if not bool(target["claimed"]) and is_instance_valid(target.get("node")):
			target["claimed"] = true
			npc.set_meta(&"raid_target", i)
			npc.march_to((target["node"] as Node3D).global_position)
			return true
	return false


## Takes one target: half of every printer's pile on a rack, or a whole stack.
func _raid_take(target: Dictionary) -> Dictionary:
	var node: Variant = target.get("node")
	if not is_instance_valid(node):
		return {}
	if node is MoneyPrinterRack:
		var cash := (node as MoneyPrinterRack).server_skim(TurfCatalog.RAID_PRINTER_SHARE)
		return {"cash": cash} if cash > 0 else {}
	var pickup := node as ItemPickup
	if pickup == null or pickup.net_carried_by != 0:
		return {}
	var row := {"items": [{"id": pickup.item_id, "count": pickup.count}]}
	pickup.queue_free()
	return row


## A dead or fleeing raider drops what he carried, as pickups.
func _raid_drop_loot(npc: GangNpc) -> void:
	var loot: Dictionary = npc.get_meta(&"raid_loot", {})
	npc.set_meta(&"raid_loot", {})
	var at := npc.global_position + Vector3.UP * 0.6
	if int(loot.get("cash", 0)) > 0:
		WorldRuntime.spawn_pickup(GameState.CASH_ID, int(loot["cash"]), at, Vector3.ZERO)
	for row: Variant in loot.get("items", []):
		var item := row as Dictionary
		WorldRuntime.spawn_pickup(StringName(item.get("id", &"")), int(item.get("count", 1)),
			at + Vector3(randf_range(-0.3, 0.3), 0.0, randf_range(-0.3, 0.3)), Vector3.ZERO)


## A raider got away: what he carried is gone for good.
func _raid_carry_out(npc: GangNpc) -> void:
	var loot: Dictionary = npc.get_meta(&"raid_loot", {})
	if loot.is_empty():
		return
	npc.set_meta(&"raid_loot", {})
	_raid["carried"] = true
	var taken: Dictionary = _raid["taken"]
	taken["cash"] = int(taken["cash"]) + int(loot.get("cash", 0))
	taken["items"] = int(taken["items"]) + (loot.get("items", []) as Array).size()
	# A loose printer (never one mounted on a rack) is named in the end line.
	for row: Variant in loot.get("items", []):
		if MoneyPrinterCatalog.is_printer(StringName((row as Dictionary).get("id", &""))):
			taken["printers"] = int(taken.get("printers", 0)) + int((row as Dictionary).get("count", 1))


func _raid_flee(npc: GangNpc) -> void:
	_raid["fought"] = true
	_raid_drop_loot(npc)
	npc.flee_to(_raid["escape"])


func _raid_end(result: StringName) -> void:
	var flat_name := raid_flat_name()
	var id := event_shop()
	var taken: Dictionary = _raid.get("taken", {})
	var fought := bool(_raid.get("fought", false))
	for npc: Variant in _fighters:
		if is_instance_valid(npc) and result == &"repelled":
			_raid_drop_loot(npc as GangNpc)
	_despawn_all()
	_raid_release()
	_end_event()
	if result == &"repelled":
		_raid_repelled = true
		if fought:
			_toast_all("%s held. The Harbour Boys ran for it." % flat_name, true)
		else:
			_toast_all("The Harbour Boys never made it to %s." % flat_name, true)
		if Gangs != null:
			Gangs.add_respect(Gangs.family_id(), DEFEND_RESPECT)
	else:
		var cash := int(taken.get("cash", 0))
		var stashes := int(taken.get("items", 0))
		var line := "The Harbour Boys turned over %s." % flat_name
		if cash > 0 and stashes > 0:
			line = Loc.plural("The Harbour Boys turned over %s and walked off with %s and %d stash.",
				"The Harbour Boys turned over %s and walked off with %s and %d stashes.", stashes) \
				% [flat_name, GameState.format_money(cash), stashes]
		elif cash > 0:
			line = "The Harbour Boys turned over %s and walked off with %s." % [flat_name,
				GameState.format_money(cash)]
		elif stashes > 0:
			line = Loc.plural("The Harbour Boys turned over %s and walked off with %d stash.",
				"The Harbour Boys turned over %s and walked off with %d stashes.", stashes) \
				% [flat_name, stashes]
		_toast_all(line, false)
		var printers := int(taken.get("printers", 0))
		if printers > 0:
			_toast_all(Loc.plural("The Harbour Boys took %d loose money printer.",
				"The Harbour Boys took %d loose money printers.", printers) % printers, false)
	if result == &"lost" and not _raid_repelled:
		_raid_in = randf_range(TurfCatalog.RAID_RETRY_IN.x, TurfCatalog.RAID_RETRY_IN.y)
	else:
		_raid_next = GameState.clock() + randf_range(TurfCatalog.RAID_EVERY_DAYS.x, TurfCatalog.RAID_EVERY_DAYS.y)
	if QuestLog != null:
		QuestLog.note_event(&"flat_raid", {"result": result, "property": id})


## Clears the live raid and lets its building sleep again.
func _raid_release() -> void:
	var b: Variant = _raid.get("building")
	if is_instance_valid(b) and b is BuildingInterior:
		(b as BuildingInterior).hold_awake(false)
	_raid = {}


func _near(a: Vector3, b: Vector3, reach: float) -> bool:
	return _flat(a, b) <= reach and absf(a.y - b.y) < 2.2


# --------------------------------------------------------------------------
# Pins and tracker
# --------------------------------------------------------------------------

func active_waypoints() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _event.is_empty() and _answered == &"":
		return out
	var kind := event_kind()
	if kind == &"raid":
		# Everyone gets the red pin, answered or not.
		out.append({"id": &"turf_raid", "label": "Defend %s" % raid_flat_name(),
			"world": (_event.get("at", Vector3.ZERO) as Vector3) + Vector3.UP * 2.0,
			"color": TurfCatalog.RAID_COLOR})
		return out
	var id := event_shop() if not _event.is_empty() else _answered
	# Hung up: no warning, no pin. The result toast is all you get.
	if kind == &"ambush" or ((kind == &"retake" or kind == &"steal") and _answered != id):
		return out
	var at := shop_position(id)
	if at == Vector3.ZERO:
		return out
	var label := "Defend %s" % shop_name(id)
	if kind == &"extort":
		label = "Fight off the Harbour Boys"
	out.append({"id": &"turf_shop", "label": label, "world": WorldWaypointLayer.anchor_person(at),
		"color": QuestLog.WAYPOINT_YELLOW})
	# Every one still standing gets a pin, the way a wipe-out mission marks
	# its targets: the last of the crew is never somewhere nobody can find.
	for crew_name: Variant in _event.get("crew", []):
		var npc := _crew_node(String(crew_name))
		if npc != null and not npc.is_dead():
			out.append({"id": &"turf_crew", "label": "Harbour Boy", "bare": true,
				"world": WorldWaypointLayer.anchor_of(npc), "color": QuestLog.WAYPOINT_YELLOW})
	return out


## A shop fight's crew member by node name on this peer (same name on every
## peer), cached; null when this peer does not hold it.
func _crew_node(node_name: String) -> GangNpc:
	var cached: Variant = _crew_cache.get(node_name)
	if cached != null and is_instance_valid(cached) and not (cached as Node).is_queued_for_deletion():
		return cached as GangNpc
	_crew_cache.erase(node_name)
	# Names of crews long gone stay behind on every peer (no end hook on a
	# client): a few per fight, dropped in one go well before they matter.
	if _crew_cache.size() > 64:
		_crew_cache.clear()
	if not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		if String(node.name) == node_name and node is GangNpc and not node.is_queued_for_deletion():
			_crew_cache[node_name] = node
			return node as GangNpc
	return null


func tracker_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	match event_kind():
		&"extort":
			var total := int(_event.get("total", 0))
			var text := "Take down the Harbour Boys"
			if total > 0:
				text = "Kill every Harbour Boy  (%d/%d)" % [total - int(_event.get("left", total)), total]
			out.append({"id": &"turf_extort", "title": "Extortion: %s" % shop_name(event_shop()),
				"objectives": [{"id": &"fight", "text": text, "done": false}]})
		&"retake", &"steal" when _answered == event_shop():
			out.append({"id": &"turf_defend", "title": "%s under attack" % shop_name(event_shop()),
				"objectives": [{"id": &"defend", "text": "Stay near the shop and kill the raiders",
					"done": false}]})
		&"ambush":
			out.append({"id": &"turf_ambush", "title": "Ambush",
				"objectives": [{"id": &"survive", "text": "Survive the Harbour Boys", "done": false}]})
		&"raid":
			var text := "Get there before they break in"
			match StringName(_event.get("phase", &"")):
				&"breach":
					text = "They're drilling the door. Stop them"
				&"inside":
					text = "They're inside. Don't let them walk out"
			out.append({"id": &"turf_raid", "title": "Raid: %s" % raid_flat_name(),
				"objectives": [{"id": &"defend", "text": text, "done": false}]})
		_:
			if _answered != &"":
				out.append({"id": &"turf_call", "title": "%s called" % shop_name(_answered),
					"objectives": [{"id": &"go", "text": "Get to the shop before the Harbour Boys",
						"done": false}]})
	return out


# --------------------------------------------------------------------------
# Save / replication
# --------------------------------------------------------------------------

func to_save_dict() -> Dictionary:
	var shops: Dictionary = {}
	for id: String in _shops:
		var state: Dictionary = _shops[id]
		shops[id] = {"owner": String(state["owner"]), "bought": state["bought"],
			"pot": state["pot"], "cool": state["cool"]}
	# A raid running at save time comes back as a pending one soon after load.
	var raid_in := _raid_in
	if event_kind() == &"raid":
		raid_in = TurfCatalog.RAID_FIRST_IN.x
	return {"shops": shops, "raid": {"in": raid_in, "next": _raid_next,
		"count": _raid_count, "repelled": _raid_repelled}}


func from_save_dict(data: Dictionary) -> void:
	reset()
	var raid: Variant = data.get("raid", {})
	if typeof(raid) == TYPE_DICTIONARY:
		_raid_in = float((raid as Dictionary).get("in", -1.0))
		_raid_next = float((raid as Dictionary).get("next", -1.0))
		_raid_count = int((raid as Dictionary).get("count", 0))
		_raid_repelled = bool((raid as Dictionary).get("repelled", false))
	var shops: Variant = data.get("shops", {})
	if typeof(shops) != TYPE_DICTIONARY:
		return
	for id: String in shops:
		if not _shops.has(id) or typeof(shops[id]) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = shops[id]
		var state: Dictionary = _shops[id]
		state["owner"] = StringName(row.get("owner", state["owner"]))
		state["bought"] = bool(row.get("bought", false))
		state["pot"] = float(row.get("pot", 0.0))
		state["cool"] = float(row.get("cool", 0.0))
	refresh_control()


func _changed() -> void:
	refresh_control()
	_push_state()


func _push_state() -> void:
	if not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc(_shops, _event)


@rpc("authority", "call_remote", "reliable")
func _apply_state(shops: Dictionary, event: Dictionary) -> void:
	_shops = shops
	_event = event
	refresh_control()


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1 or multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc_id(peer_id, _shops, _event)


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

func _living_within(at: Vector3, radius: float) -> bool:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and not player.is_dead() and _flat(player.global_position, at) <= radius:
			return true
	return false


func _player_within(at: Vector3, radius: float) -> bool:
	return _living_within(at, radius)


func _near_used(at: Vector3, used: Array[Vector3]) -> bool:
	for other: Vector3 in used:
		if _flat(other, at) < 8.0:
			return true
	return false


func _nearest_living(from: Vector3) -> Player:
	var best: Player
	var best_d := INF
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var d := player.global_position.distance_squared_to(from)
		if d < best_d:
			best_d = d
			best = player
	return best


## A player down or dead within [constant TurfCatalog.RAID_POLICE_RANGE] of
## [param at].
func _player_down_near(at: Vector3) -> bool:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and player.is_dead() \
				and _flat(player.global_position, at) <= TurfCatalog.RAID_POLICE_RANGE:
			return true
	return false


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _toast_all(text: String, good: bool) -> void:
	_rpc_toast_one(text, good)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_toast_one.rpc(text, good)


func _toast_one(peer: int, text: String, good: bool) -> void:
	if peer <= 1 or multiplayer.multiplayer_peer == null:
		_rpc_toast_one(text, good)
	else:
		_rpc_toast_one.rpc_id(peer, text, good)


## Turf announcements (ambushes, extortion fights, shops hit or robbed, and
## anything else sent through [method _toast_all] / [method _toast_one]) are
## world events: they go to the chat log ([method UIManager.world_event]).
@rpc("authority", "call_remote", "reliable")
func _rpc_toast_one(text: String, good: bool) -> void:
	var kind := UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN
	UIManager.world_event(text, kind)


## A refusal for one player ("Not enough in the bank"): a plain toast.
@rpc("authority", "call_remote", "reliable")
func _rpc_refusal(text: String) -> void:
	UIManager.toast(text, UIManager.ToastKind.WARN, 3.2)
