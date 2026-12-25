class_name NpcPickpocket
extends Node

## A street civilian's pockets, picked from behind ([member Npc.pickpocket],
## one per body on every peer so the requests have somewhere to land).
##
## Crouched in the rear [constant REAR_ARC] of a calm civilian, within
## [constant REACH], E reads "Pickpocket" instead of "Talk to"
## ([method prompt_for]). The host rolls 1 to [constant MAX_SLOTS] pockets
## once per body ([method _roll]) and tells the picker only how many there
## are. He stands still while the sheet ([PickpocketWindow]) is up.
##
## Each "?" is one go at a timing bar: the host picks where the green sits
## ([method server_pick]), the client stops the tile and sends how long it
## ran ([method server_stop]), and the host works out where the tile was
## ([method tile_at]) from that time, held to its own clock
## ([constant LAG_SLACK]). On green the pocket's contents go into the
## picker's bag (what does not fit stays in the pocket, open); off green he
## notices: the sheet shuts and he runs his usual answer to an attack
## ([method Npc.react_to_attack]: swing back, dial 911 or run). A body that
## was picked (or that caught someone) is [member spent] for good.
##
## Left alone: cops, vendors and anyone at a post, gang members, residents,
## robbers, job givers, fares, buyers, marks, store employees, story people,
## anyone walking with a group, and anyone already robbed, alarmed, on the
## phone to 911, fighting, down or carried. One who is talking to another
## player can be picked (a crew mate keeps him busy).

const NODE_NAME := "Pickpocket"
const NPC_SCRIPT := "res://scripts/npc/npc.gd"
## Metres (flat) between the two bodies for the prompt; the host allows
## [constant REACH_SLACK] more (a client moves on its own clock).
const REACH := 1.3
const REACH_SLACK := 0.6
## Degrees of the arc behind him the picker must stand in; the host allows
## [constant ARC_SLACK] more.
const REAR_ARC := 120.0
const ARC_SLACK := 40.0
## The sheet shuts once the picker is this far off (or stands up).
const LEASH := 2.6
const MAX_SLOTS := 6
## Odds of 1, 2 ... 6 pockets.
const SLOT_WEIGHTS: Array[int] = [14, 24, 24, 18, 12, 8]
## One pocket may hold cash, this many dollars.
const CASH := Vector2i(20, 150)
const CASH_CHANCE := 0.7
## What else a pocket holds: one weighted pick per pocket.
const LOOT := [
	{"id": &"pack_of_cigarettes", "weight": 22, "min": 1, "max": 1},
	{"id": &"snack_candy_bar", "weight": 13, "min": 1, "max": 1},
	{"id": &"battery", "weight": 12, "min": 1, "max": 2},
	{"id": &"soda_can", "weight": 9, "min": 1, "max": 1},
	{"id": &"energy_drink", "weight": 8, "min": 1, "max": 1},
	{"id": &"snack_cookies", "weight": 7, "min": 1, "max": 1},
	{"id": &"water_bottle", "weight": 7, "min": 1, "max": 1},
	{"id": &"sunglasses", "weight": 6, "min": 1, "max": 1},
	{"id": &"screw_bag", "weight": 4, "min": 1, "max": 1},
	{"id": &"pistol_ammo", "weight": 3, "min": 2, "max": 5},
	{"id": &"lockpick", "weight": 3, "min": 1, "max": 1},
	{"id": &"weed_pack", "weight": 2, "min": 1, "max": 1},
]
## Seconds the tile takes to cross the bar on the first pocket; each pocket
## already opened makes it [constant SWEEP_STEP] times that, down to
## [constant SWEEP_MIN].
const SWEEP := 1.05
const SWEEP_STEP := 0.92
const SWEEP_MIN := 0.68
## Width of the green as a share of the bar on the first pocket; each pocket
## already opened takes [constant GREEN_STEP] off, down to [constant GREEN_MIN].
const GREEN := 0.22
const GREEN_STEP := 0.015
const GREEN_MIN := 0.145
## The tile counts as on green this far past either edge (share of the bar).
const EDGE_GRACE := 0.01
## The green's middle never sits closer to the tile's start than this.
const GREEN_FROM := 0.3
## The client's run time may trail the host's clock by this much (the trip
## there and back) and lead it by [constant LEAD_SLACK]; past that it is
## pulled back into the window before the tile is placed.
const LAG_SLACK := 0.6
const LEAD_SLACK := 0.1
## What he shouts when he feels the hand.
const CAUGHT_LINES := [
	"Hey! Get your hand out of my pocket!",
	"Thief! This fucker's in my pockets!",
	"The fuck are you doing back there?",
	"You picked the wrong pocket, asshole.",
]

## Server: peer -> the body it is picking (one at a time).
static var _sessions: Dictionary = {}

## This body was picked or caught someone: nothing more to get (every peer).
var spent := false
## Server: [code]{id, count, open}[/code] per pocket, rolled on first use.
var _slots: Array[Dictionary] = []
var _rolled := false
## Server: the peer whose sheet is up (0: nobody).
var _peer := 0
## Server: a pocket came open this session.
var _touched := false
## Server: the go that is running: [code]{slot, green, zone, sweep, at}[/code].
var _try: Dictionary = {}
var _npc: Npc


func _init() -> void:
	name = NODE_NAME


func _ready() -> void:
	_npc = get_parent() as Npc
	set_physics_process(false)


func _exit_tree() -> void:
	if _peer != 0:
		_sessions.erase(_peer)


# --------------------------------------------------------------------------
# Rules (every peer: the prompt and the host's check read the same ones)
# --------------------------------------------------------------------------

## Bodies that get pockets to pick at all: the plain [Npc] (citizens,
## neighbours, hangout crowds) and the homeless. Every subclass with a job of
## its own (cops, gangs, residents, robbers, fares, givers, employees) does not.
static func fits(npc: Npc) -> bool:
	var script := npc.get_script() as Script
	return npc is HomelessNpc or (script != null and script.resource_path == NPC_SCRIPT)


## The interact prompt of a living body: "Pickpocket" while [param player]
## could start, else its usual verb.
static func prompt_for(player: Node, npc: Npc) -> String:
	var what := npc.interactable
	if npc.pickpocket != null and npc.pickpocket.offers(player as Player):
		return Loc.verb_object("Pickpocket", what.display_name, what.name_context)
	return Loc.verb_object(what.verb, what.display_name, what.name_context)


## [param player] is crouched behind this body, close enough, and it is one
## whose pockets can be picked right now.
func offers(player: Player) -> bool:
	return not spent and behind(player, REACH, REAR_ARC) and target_ok()


## Crouched within [param reach] metres, inside the [param arc] degrees
## behind his back.
func behind(player: Player, reach: float, arc: float) -> bool:
	if _npc == null or player == null or player.is_dead() or not player.is_crouched():
		return false
	var to := player.global_position - _npc.global_position
	if absf(to.y) > 1.2:
		return false
	to.y = 0.0
	var dist := to.length()
	if dist > reach:
		return false
	if dist < 0.05:
		return true
	var yaw := _npc.world_yaw()
	var facing := Vector3(-sin(yaw), 0.0, -cos(yaw))
	return facing.dot(to / dist) <= -cos(deg_to_rad(arc * 0.5))


## A street civilian, calm, on his feet (see the class notes for who is not).
func target_ok() -> bool:
	var npc := _npc
	if npc == null or npc.is_dead() or npc.is_ragdolling() or npc.net_carried_by != 0:
		return false
	if npc.net_state == Npc.STATE_PANIC or npc.net_state == Npc.STATE_BRAWL or npc.net_call > 0.0:
		return false
	if npc.is_law() or npc.is_protected_npc() or npc.talk_owner != null or npc.is_hands_up():
		return false
	# Posted bodies (vendors, doormen, story people) stay put and never bolt
	# ([method Npc.can_panic]); a planted hangout crowd does.
	if not npc.can_talk() or (npc.pinned and not npc._in_crowd_group()):
		return false
	if QuestLog != null and QuestLog.auto_talk_id(npc.archetype) != &"":
		return false
	return not npc.is_shopkeeper()


## Someone's sheet is up on this body (server).
func active() -> bool:
	return _peer != 0


func picker() -> int:
	return _peer


## Pockets rolled for this body (server; 0 before the first pick).
func slot_count() -> int:
	return _slots.size()


## Where the tile's middle is [param t] seconds into a run, 0..1 along the
## bar: left to right in [param sweep] seconds, then back.
static func tile_at(t: float, sweep: float) -> float:
	var phase := fposmod(t / maxf(sweep, 0.01), 2.0)
	return phase if phase <= 1.0 else 2.0 - phase


## The run time the host judges: the client's [param ran], held inside the
## window its own clock allows ([param passed] seconds since the go went
## out). A time that is not a number is the host's own.
static func held_run(ran: float, passed: float) -> float:
	if not is_finite(ran):
		return maxf(passed, 0.0)
	return clampf(ran, maxf(0.0, passed - LAG_SLACK), maxf(0.0, passed) + LEAD_SLACK)


static func on_green(at: float, green: float, zone: float) -> bool:
	return absf(at - green) <= zone * 0.5 + EDGE_GRACE


## Crossing time and green width with [param opened] pockets already open.
static func sweep_for(opened: int) -> float:
	return maxf(SWEEP_MIN, SWEEP * pow(SWEEP_STEP, float(opened)))


static func zone_for(opened: int) -> float:
	return maxf(GREEN_MIN, GREEN - GREEN_STEP * float(opened))


# --------------------------------------------------------------------------
# Server
# --------------------------------------------------------------------------

## Server ([method Npc._on_interacted]): [param player] pressed E. True when
## the press was a pickpocket try (started or refused), so no talk opens.
func server_try_begin(player: Player) -> bool:
	if not NetUtil.is_server(self) or player == null \
			or not behind(player, REACH + REACH_SLACK, REAR_ARC + ARC_SLACK):
		return false
	if spent:
		# A client that came by after he was spent still read "Pickpocket":
		# tell it, so its prompt is the talk from here on.
		if not player.is_local and NetUtil.can_see(self, player.peer_id):
			_rpc_spent.rpc_id(player.peer_id)
		return false
	if not target_ok():
		return false
	if _npc.ped_group != null:
		# Walking with company: they would see it (and a group never bolts).
		_npc._tell_shop(player.peer_id, "Not while he has company.")
		return true
	if not _server_free():
		return true
	var held: Variant = _sessions.get(player.peer_id)
	if held is NpcPickpocket and is_instance_valid(held) and (held as NpcPickpocket).active():
		return true
	_roll()
	_peer = player.peer_id
	_sessions[_peer] = self
	_touched = false
	_try = {}
	set_physics_process(true)
	_npc._hold_full()
	if player.is_local:
		_rpc_open(_slots.size())
	else:
		_rpc_open.rpc_id(_peer, _slots.size())
	return true


## Nothing else has him right now (host-only state the prompt cannot see).
func _server_free() -> bool:
	var npc := _npc
	return _peer == 0 and npc._looting_peer == 0 and not npc._rob_open \
		and npc._calling_peer == 0 and npc._panic_left <= 0.0 and npc._brawl_peer == 0 \
		and not npc._returning


func _roll() -> void:
	if _rolled:
		return
	_rolled = true
	var total := 0
	for w: int in SLOT_WEIGHTS:
		total += w
	var pick := randi_range(1, total)
	var count := 1
	for i in SLOT_WEIGHTS.size():
		pick -= SLOT_WEIGHTS[i]
		if pick <= 0:
			count = i + 1
			break
	count = clampi(count, 1, MAX_SLOTS)
	var cash_slot := randi_range(0, count - 1) if randf() < CASH_CHANCE else -1
	_slots.clear()
	for i in count:
		if i == cash_slot and ItemDB.has_item(GameState.CASH_ID):
			_slots.append({"id": GameState.CASH_ID, "count": randi_range(CASH.x, CASH.y), "open": false})
		else:
			_slots.append(_roll_loot())


func _roll_loot() -> Dictionary:
	var total := 0
	for row: Dictionary in LOOT:
		if ItemDB.has_item(row["id"]):
			total += int(row["weight"])
	var pick := randi_range(1, maxi(total, 1))
	for row: Dictionary in LOOT:
		if not ItemDB.has_item(row["id"]):
			continue
		pick -= int(row["weight"])
		if pick <= 0:
			return {"id": row["id"], "count": randi_range(int(row["min"]), int(row["max"])), "open": false}
	return {"id": &"stale_bread", "count": 1, "open": false}


## Server: [param peer] clicked pocket [param slot]. A shut one starts a go
## at the bar; an open one that still holds something (the bag was full) is
## another try at taking it.
func server_pick(peer: int, slot: int) -> void:
	if peer != _peer or peer == 0 or slot < 0 or slot >= _slots.size():
		return
	var row := _slots[slot]
	if bool(row["open"]):
		if int(row["count"]) > 0:
			_take(slot)
		return
	var opened := 0
	for other: Dictionary in _slots:
		if bool(other["open"]):
			opened += 1
	var zone := zone_for(opened)
	_try = {
		"slot": slot,
		"zone": zone,
		"sweep": sweep_for(opened),
		"green": randf_range(maxf(GREEN_FROM, zone * 0.5), 1.0 - zone * 0.5 - 0.02),
		"at": _now(),
	}
	_send(&"_rpc_go", [slot, float(_try["green"]), zone, float(_try["sweep"])])


## Server: [param peer] stopped the tile [param ran] seconds into the go on
## [param slot]. The host places the tile from that time, held to its own
## clock, and judges it.
func server_stop(peer: int, slot: int, ran: float) -> void:
	if peer != _peer or peer == 0 or _try.is_empty() or int(_try["slot"]) != slot:
		return
	var ran_here := held_run(ran, _now() - float(_try["at"]))
	var hit := on_green(tile_at(ran_here, float(_try["sweep"])), float(_try["green"]), float(_try["zone"]))
	_try = {}
	if not hit:
		_caught()
		return
	_touched = true
	_slots[slot]["open"] = true
	_take(slot)


## Moves what pocket [param slot] holds into the picker's bag; the rest
## stays in the pocket, open.
func _take(slot: int) -> void:
	var player := NetUtil.player_for_peer(_peer)
	if player == null or player.inventory == null:
		return
	var row := _slots[slot]
	var had := int(row["count"])
	var left := player.inventory.add(StringName(row["id"]), had, {}, true)
	row["count"] = left
	_send(&"_rpc_result", [slot, StringName(row["id"]), had - left, left])


## He felt it: the sheet shuts and he answers the way he answers a hit.
func _caught() -> void:
	var player := NetUtil.player_for_peer(_peer)
	_end(true)
	if player == null or _npc == null or _npc.is_dead():
		return
	_npc.react_to_attack(player)
	if _npc._brawl_peer == 0:
		_npc.say_line(CAUGHT_LINES[randi() % CAUGHT_LINES.size()])


## Server: [param peer] shut the sheet.
func server_leave(peer: int) -> void:
	if peer == _peer and peer != 0:
		_end(false, false)


func _end(caught: bool, tell: bool = true) -> void:
	var peer := _peer
	if peer == 0:
		return
	if tell:
		_send(&"_rpc_closed", [caught])
	_peer = 0
	_try = {}
	_sessions.erase(peer)
	set_physics_process(false)
	if _touched or caught:
		_mark_spent()
	if not caught and _npc != null and not _npc.is_dead() and _npc._panic_left <= 0.0 \
			and _npc._brawl_peer == 0 and _npc._calling_peer == 0 and not _npc.is_ragdolling() \
			and _npc._talking_to == 0:
		_npc._enter_idle()


func _mark_spent() -> void:
	if spent:
		return
	spent = true
	if multiplayer.has_multiplayer_peer():
		NetUtil.rpc_held(self, &"_rpc_spent")


## Server, while a sheet is up: it shuts when either of them is no longer
## where the pick needs them.
func _physics_process(_delta: float) -> void:
	if _peer == 0 or not NetUtil.is_server(self):
		set_physics_process(false)
		return
	var npc := _npc
	if npc == null or npc.is_dead() or npc.is_ragdolling() or npc.net_carried_by != 0 \
			or npc._panic_left > 0.0 or npc._brawl_peer != 0 or npc._calling_peer != 0:
		_end(false)
		return
	var player := NetUtil.player_for_peer(_peer)
	if player == null or player.is_dead() or not player.is_crouched() \
			or Npc._flat_distance(player.global_position, npc.global_position) > LEASH:
		_end(false)
		return
	npc._hold_full()


func _now() -> float:
	return Time.get_ticks_msec() * 0.001


## To the picker's own machine: a plain call for the host, an RPC otherwise.
func _send(method: StringName, args: Array) -> void:
	var player := NetUtil.player_for_peer(_peer)
	if player != null and player.is_local:
		callv(method, args)
	elif NetUtil.can_see(self, _peer):
		callv(&"rpc_id", [_peer, method] + args)


# --------------------------------------------------------------------------
# Requests (the picker's machine)
# --------------------------------------------------------------------------

func request_pick(slot: int) -> void:
	if NetUtil.is_server(self):
		server_pick(_local_peer(), slot)
	else:
		_rpc_pick.rpc_id(1, slot)


func request_stop(slot: int, ran: float) -> void:
	if NetUtil.is_server(self):
		server_stop(_local_peer(), slot, ran)
	else:
		_rpc_stop.rpc_id(1, slot, ran)


func request_leave() -> void:
	if NetUtil.is_server(self):
		server_leave(_local_peer())
	else:
		_rpc_leave.rpc_id(1)


func _local_peer() -> int:
	var local := UIManager.local_player as Player
	return local.peer_id if local != null else 1


@rpc("any_peer", "call_remote", "reliable")
func _rpc_pick(slot: int) -> void:
	if not NetUtil.is_server(self):
		return
	server_pick(multiplayer.get_remote_sender_id(), slot)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_stop(slot: int, ran: float) -> void:
	if not NetUtil.is_server(self):
		return
	server_stop(multiplayer.get_remote_sender_id(), slot, ran)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_leave() -> void:
	if not NetUtil.is_server(self):
		return
	server_leave(multiplayer.get_remote_sender_id())


# --------------------------------------------------------------------------
# Answers (host -> the picker)
# --------------------------------------------------------------------------

@rpc("authority", "call_remote", "reliable")
func _rpc_open(count: int) -> void:
	PickpocketWindow.open_for(self, clampi(count, 1, MAX_SLOTS))


@rpc("authority", "call_remote", "reliable")
func _rpc_go(slot: int, green: float, zone: float, sweep: float) -> void:
	var w := PickpocketWindow.showing(self)
	if w != null:
		w.start_run(slot, green, zone, sweep)


@rpc("authority", "call_remote", "reliable")
func _rpc_result(slot: int, id: StringName, took: int, left: int) -> void:
	var w := PickpocketWindow.showing(self)
	if w != null:
		w.show_result(slot, id, took, left)


@rpc("authority", "call_remote", "reliable")
func _rpc_closed(caught: bool) -> void:
	var w := PickpocketWindow.showing(self)
	if w != null:
		w.host_closed(caught)


@rpc("authority", "call_local", "reliable")
func _rpc_spent() -> void:
	spent = true
