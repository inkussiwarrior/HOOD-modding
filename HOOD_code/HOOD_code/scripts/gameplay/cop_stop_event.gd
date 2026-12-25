class_name CopStopEvent
extends Node

## The cop stop ([WorldEventCatalog] `cop_stop`, started by [WorldEvents]):
## at most once per hour of play, two officers (plain [PoliceNpc]s) walk up
## to a player out on the street who has a crime on record
## ([method WorldEvents.last_crime]) and ask about it, in their words for
## that crime. The host opens the talk on that player's screen only:
##
##   "No idea what you're talking about." -> one more question and an answer,
##     then they let it go and walk off.
##   "Yeah, that was me." -> the arrest ([method Player.server_arrest]): a
##     death by the police (their losses, the usual respawn) shown as the
##     player standing with their hands up, seen from beside, then YOU'RE
##     COOKED. The officers stand by until the player is back up.
##   "Here, for your trouble." ($ by the crime, [constant WorldEventCatalog.CRIMES];
##     pocket cash first, then the family bank; only offered when the money
##     is there) -> `bribe_fail` of the time they refuse: UNDER ARREST on the
##     briber only and both officers close in to cuff (the 3 s meter, so he
##     can still break away and run; nothing is paid), else they pocket it
##     and walk off.
##   Esc, walking off past the talk leash -> they call it running: UNDER
##     ARREST on that player and both officers come to cuff
##     ([method PoliceChaseDirector.mark_arrest], [method PoliceNpc.join_chase]).
##
## Whatever the answer, the crime is off the record afterwards
## ([method WorldEvents.clear_crime]). A gun out in front of them is the
## officers' own notice meter, as anywhere on the street: the street rules
## take over and the event ends.
##
## This node is the event: it lives under the world until both officers are
## gone. They spawn out of sight behind the player (one a frame), are public
## to every peer ([method NetInterest.release]), walk with
## [method Npc.server_walk_to] and talk through [member Npc.talk_owner].

const ARCHETYPE := &"base_cop"
const THINK := 0.25
const WALK_EVERY := 0.4
## Leaving: a spot this far from the player, gone once unseen (metres,
## [method WorldEvents.unseen]).
const LEAVE_DISTANCE := 40.0
const GONE_RANGE := 14.0
const GONE_FAR := 45.0

enum Phase { APPROACH, TALK, FOLLOW, DONE, ARREST, LEAVE }

## The catalog row's `stop` tuning (+ `forced` for the F3 trigger).
var tuning: Dictionary = {}
var peer := 0
## The crime they ask about ([constant WorldEventCatalog.CRIMES] key).
var kind: StringName = &""
var cops: Array[PoliceNpc] = []
var phase: int = Phase.APPROACH
## Last branch resolved (tests): &"cleared", &"bribed", &"bribe_failed",
## &"arrested", &"ran", &"gave_up", &"fight".
var outcome: StringName = &""
## What the bribe took.
var paid := 0
## Tests: the next rolls come from here (0..1) before randf().
var forced_rolls: Array[float] = []

var _left := 0.0
var _think := 0.0
var _walk_left := 0.0
var _best := INF
var _stall := 0.0
var _hailed := false
var _talked := false
## The partner's spawn spot, one frame after the lead (hitch rule); INF = done.
var _partner_at := Vector3.INF
var _partner_yaw := 0.0


## [WorldEvents] hook: the lead officer at [param at] (behind [param player],
## out of view) and the partner next frame. Host only; null when the player
## has nothing on record (the F3 trigger asks about a cracked ATM then) or
## the spawner is full.
static func start_event(row: Dictionary, player: Player, at: Vector3) -> Node:
	var spec: Dictionary = (row.get("stop", {}) as Dictionary).duplicate()
	spec["forced"] = bool(row.get("forced", false))
	var crime := StringName(WorldEvents.last_crime(player).get("kind", ""))
	if not WorldEventCatalog.CRIMES.has(String(crime)):
		if not bool(spec["forced"]):
			return null
		crime = &"atm"
	var to_player := player.global_position - at
	var yaw := atan2(-to_player.x, -to_player.z)
	var lead := _spawn_cop(at, yaw, spec)
	if lead == null:
		return null
	var event := CopStopEvent.new()
	event.name = "CopStopEvent"
	WorldRuntime.current.add_child(event)
	event.begin(lead, player, crime, spec)
	return event


static func _spawn_cop(at: Vector3, yaw: float, spec: Dictionary) -> PoliceNpc:
	var cop := WorldRuntime.spawn_npc(ARCHETYPE, at, 0.0, "", "", NodePath(), 0.0,
		{"yaw": yaw}) as PoliceNpc
	if cop == null:
		return null
	cop.pinned = true
	cop.walk_speed = float(spec.get("walk_speed", 2.1))
	cop.set_meta(&"quest_no_save", true)
	# Every peer holds them: a crewmate anywhere near should see the stop.
	NetInterest.release(cop)
	return cop


## Host: the lead is up; off they go after [param player].
func begin(lead: PoliceNpc, player: Player, crime: StringName, spec: Dictionary) -> void:
	tuning = spec
	peer = player.peer_id
	kind = crime
	_adopt(lead)
	phase = Phase.APPROACH
	_left = float(tuning.get("approach_seconds", 50.0))
	var to_player := player.global_position - lead.global_position
	to_player.y = 0.0
	var dir := to_player.normalized() if to_player.length_squared() > 0.0001 else Vector3.FORWARD
	var at := lead.global_position - dir.cross(Vector3.UP) * float(tuning.get("partner_side", 1.25)) \
		- dir * 0.6
	if NpcNav.is_ready():
		var snapped := NpcNav.closest_point(at)
		at = snapped if snapped.distance_to(at) < 1.5 else lead.global_position - dir * 1.2
	_partner_at = at
	_partner_yaw = atan2(-dir.x, -dir.z)


func _adopt(cop: PoliceNpc) -> void:
	cop.talk_owner = self
	cops.append(cop)


func roll() -> float:
	if not forced_rolls.is_empty():
		return forced_rolls.pop_front()
	return randf()


## What a bribe costs for this crime ($).
func bribe_price() -> int:
	return int(WorldEventCatalog.CRIMES.get(String(kind), 500))


## The pockets and the family bank together cover [param cost].
func can_pay(p: Player, cost: int) -> bool:
	return p != null and GameState.cash_count(p) + GameState.bank_balance() >= cost


func target() -> Player:
	return NetUtil.player_for_peer(peer)


func lead_cop() -> PoliceNpc:
	for cop: PoliceNpc in cops:
		if is_instance_valid(cop) and cop.health > 0.0:
			return cop
	return null


func partner_cop() -> PoliceNpc:
	var lead := lead_cop()
	for cop: PoliceNpc in cops:
		if cop != lead and is_instance_valid(cop) and cop.health > 0.0:
			return cop
	return null


# --------------------------------------------------------------------------
# Tick
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not Net.is_server():
		return
	if _partner_at != Vector3.INF:
		var at := _partner_at
		_partner_at = Vector3.INF
		var partner := _spawn_cop(at, _partner_yaw, tuning)
		if partner != null:
			_adopt(partner)
	_think -= delta
	if _think > 0.0:
		return
	var step := THINK - _think
	_think = THINK
	var lead := lead_cop()
	if lead == null:
		# Shot down: the bodies are the body clear's, the rest the street's.
		if outcome == &"":
			outcome = &"fight"
		_hand_to_law()
		queue_free()
		return
	if phase != Phase.LEAVE and _any_hunting():
		# A gun out in front of them, a shot: the street rules take over.
		if outcome == &"":
			outcome = &"fight"
		lead.server_end_talk()
		WorldEvents.clear_crime(target())
		_hand_to_law()
		queue_free()
		return
	match phase:
		Phase.APPROACH:
			_tick_approach(step)
		Phase.TALK, Phase.FOLLOW:
			if lead._talking_to == 0:
				# Walked past the talk leash, or the sheet went away.
				_ran(target())
		Phase.DONE:
			_left -= step
			if _left <= 0.0 or lead._talking_to == 0:
				_start_leave()
		Phase.ARREST:
			_tick_arrest(step)
		Phase.LEAVE:
			_tick_leave(step)


func _tick_approach(step: float) -> void:
	var p := target()
	var lead := lead_cop()
	_left -= step
	if p == null or p.is_dead() or p.is_in_vehicle() or _left <= 0.0 \
			or (not bool(tuning.get("forced", false)) and _off_street(p)):
		_give_up()
		return
	var to := p.global_position - lead.global_position
	var rise := absf(to.y)
	to.y = 0.0
	var dist := to.length()
	if not _hailed and dist <= float(tuning.get("hail_range", 9.0)):
		_hailed = true
		lead.say_line(_line("stop_hail"))
	var reach := float(tuning.get("stop_range", 2.0))
	if dist <= reach + 0.5 and rise < 1.5:
		if WorldEvents.talk_blocker(p) == "":
			_open_talk(p)
		return
	# No nearer for a while (street clutter the navmesh does not know).
	if dist < _best - 0.5:
		_best = dist
		_stall = 0.0
	else:
		_stall += step
		if _stall >= float(tuning.get("stall_seconds", 8.0)):
			_give_up()
			return
	_walk_left -= step
	if _walk_left > 0.0:
		return
	_walk_left = WALK_EVERY
	var dir := to.normalized() if dist > 0.01 else -lead.global_basis.z
	var stop := p.global_position - dir * maxf(reach - 0.3, 1.0)
	if stop.distance_to(lead.home_position) > 0.8 or not lead.is_returning_to_post():
		lead.server_walk_to(stop)
	var partner := partner_cop()
	if partner != null:
		var spot := stop - dir * 0.6 - dir.cross(Vector3.UP) * float(tuning.get("partner_side", 1.25))
		if spot.distance_to(partner.home_position) > 0.8 or not partner.is_returning_to_post():
			partner.server_walk_to(spot)


## The player went somewhere it would not start (indoors, a heist began...).
func _off_street(p: Player) -> bool:
	return WorldEvents.session_blocker() != "" or WorldEvents.place_blocker(p.global_position) != ""


func _any_hunting() -> bool:
	for cop: PoliceNpc in cops:
		if is_instance_valid(cop) and cop.health > 0.0 and cop._aggro:
			return true
	return false


# --------------------------------------------------------------------------
# The talk
# --------------------------------------------------------------------------

func _open_talk(p: Player) -> void:
	phase = Phase.TALK
	_talked = true
	_face(p)
	lead_cop().server_begin_talk(p, _open_line(), options_for(p))


## Deny, admit, and the bribe with its price when the money is there.
func options_for(p: Player) -> Array:
	var out: Array = [
		{"id": &"cs_deny", "label": _reply("deny")},
		{"id": &"cs_admit", "label": _reply("admit")},
	]
	var cost := bribe_price()
	if can_pay(p, cost):
		out.append({"id": &"cs_bribe", "label": "%s  (%s)" % [_reply("bribe"),
			GameState.format_money(cost)]})
	return out


## [member Npc.talk_owner]: E on an officer walking up starts the questions
## early. Nobody gets small talk out of them while this runs.
func npc_talk_opened(_body: Npc, player: Player) -> bool:
	if phase == Phase.LEAVE:
		return false
	if phase == Phase.APPROACH and player.peer_id == peer and WorldEvents.talk_blocker(player) == "":
		_open_talk(player)
	return true


## [member Npc.talk_owner]: a reply picked on the player's sheet.
func npc_option(body: Npc, option_id: StringName, from_peer: int) -> bool:
	if from_peer != peer or body != lead_cop():
		return false
	var p := target()
	if p == null:
		return false
	if option_id == &"leave":
		if phase == Phase.TALK or phase == Phase.FOLLOW:
			_ran(p)
		elif phase == Phase.DONE:
			_start_leave()
		return false
	match phase:
		Phase.TALK:
			match option_id:
				&"cs_deny":
					_deny(p)
				&"cs_admit":
					outcome = &"arrested"
					_arrest(p, "stop_arrest")
				&"cs_bribe":
					_bribe(p)
				_:
					return false
		Phase.FOLLOW:
			if option_id != &"cs_answer":
				return false
			_cleared(p)
	return true


## "No idea what you're talking about.": one more question.
func _deny(p: Player) -> void:
	phase = Phase.FOLLOW
	lead_cop().server_begin_talk(p, _line("stop_follow"),
		[{"id": &"cs_answer", "label": _reply("answer")}])


## The answer to it: they let it go.
func _cleared(p: Player) -> void:
	outcome = &"cleared"
	WorldEvents.clear_crime(p)
	_finish(p, _line("stop_cleared"))


## `bribe_fail` of the time they refuse it: UNDER ARREST and they come to cuff
## ([method _to_cuffs]), not the instant arrest, so he has a chance to run.
## Else pocket cash first, then the family bank.
func _bribe(p: Player) -> void:
	if roll() < float(tuning.get("bribe_fail", 0.3)):
		outcome = &"bribe_failed"
		WorldEvents.toast_one(peer, "They didn't take it. UNDER ARREST.", false)
		_to_cuffs(p, "stop_bribe_fail")
		return
	var cost := bribe_price()
	if not _pay(p, cost):
		# The money went somewhere between the offer and the click.
		lead_cop().server_begin_talk(p, _line("stop_short"), options_for(p))
		return
	paid = cost
	outcome = &"bribed"
	WorldEvents.clear_crime(p)
	WorldEvents.toast_one(peer, "Paid the cops %s. They walked." % GameState.format_money(cost), true)
	_finish(p, _line("stop_bribe_ok"))


func _pay(p: Player, cost: int) -> bool:
	if not can_pay(p, cost):
		return false
	var cash := mini(GameState.cash_count(p), cost)
	if cash > 0 and not GameState.try_spend(cash, p):
		return false
	var rest := cost - cash
	if rest > 0 and not GameState.bank_try_spend(rest):
		GameState.add_money(cash, p, false)
		return false
	return true


## The lead's last line with one reply; the sheet shuts by itself.
func _finish(p: Player, text: String) -> void:
	phase = Phase.DONE
	_left = float(tuning.get("done_seconds", 3.0))
	lead_cop().server_begin_talk(p, text, [{"id": &"leave", "label": _reply("done")}])


## Hands up: the arrest. They stand by until the player is back up.
func _arrest(p: Player, line_key: String) -> void:
	phase = Phase.ARREST
	_left = float(tuning.get("arrest_wait", 25.0))
	var lead := lead_cop()
	lead.server_end_talk()
	lead.say_line(_line(line_key))
	WorldEvents.clear_crime(p)
	_face(p)
	if not p.server_arrest():
		_start_leave()


## Esc, or walked off on them: a runner. UNDER ARREST, both give chase.
func _ran(p: Player) -> void:
	outcome = &"ran"
	_to_cuffs(p, "stop_run")


## UNDER ARREST on [param p] only ([method PoliceChaseDirector.mark_arrest])
## after the lead's [param line_key] line: both officers hunt him in arrest
## mode (walk up unarmed, the cuff meter), the event is over.
func _to_cuffs(p: Player, line_key: String) -> void:
	var lead := lead_cop()
	if lead != null:
		lead.server_end_talk()
		lead.say_line(_line(line_key))
	if p == null:
		# Left the game mid-talk: nobody to chase.
		_start_leave()
		return
	WorldEvents.clear_crime(p)
	# Running from a stop is no lethal crime: UNDER ARREST, they come to cuff.
	var chase := get_tree().get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector
	if chase != null:
		chase.mark_arrest(p)
	for cop: PoliceNpc in cops:
		if is_instance_valid(cop) and cop.health > 0.0:
			cop.join_chase(p)
	_hand_to_law()
	queue_free()


## Both turn to [param p] (the partner too; the lead turns when he talks).
func _face(p: Player) -> void:
	if p == null:
		return
	for cop: PoliceNpc in cops:
		if not is_instance_valid(cop) or cop.health <= 0.0:
			continue
		var to := p.global_position - cop.global_position
		to.y = 0.0
		if to.length_squared() < 0.0001:
			continue
		var yaw := atan2(-to.x, -to.z)
		cop.post_yaw = yaw
		cop.set_world_yaw(yaw)


func _tick_arrest(step: float) -> void:
	_left -= step
	var p := target()
	if p == null or not p.is_dead() or _left <= 0.0:
		_start_leave()
		return
	_face(p)


# --------------------------------------------------------------------------
# Leaving
# --------------------------------------------------------------------------

## The walk-up failed (the player went indoors, drove off, too long): the
## next stop comes after `retry_minutes` of play instead of the full gap.
func _give_up() -> void:
	if outcome == &"":
		outcome = &"gave_up"
	if not _talked:
		WorldEvents.set_play_left(WorldEventCatalog.COP_STOP,
			float(tuning.get("retry_minutes", 5.0)) * 60.0)
	_start_leave()


func _start_leave() -> void:
	if phase == Phase.LEAVE:
		return
	phase = Phase.LEAVE
	_left = float(tuning.get("leave_seconds", 40.0))
	var p := target()
	for i in cops.size():
		var cop := cops[i]
		if not is_instance_valid(cop) or cop.health <= 0.0:
			continue
		cop.server_end_talk()
		cop.post_yaw = INF
		var from := p.global_position if p != null else cop.global_position + cop.global_basis.z
		var away := cop.global_position - from
		away.y = 0.0
		away = away.normalized() if away.length_squared() > 0.0001 else -cop.global_basis.z
		var spot := cop.global_position + away * LEAVE_DISTANCE + away.cross(Vector3.UP) * 0.8 * float(i)
		if NpcNav.is_ready():
			spot = NpcNav.closest_point(spot)
		cop.server_walk_to(spot)


func _tick_leave(step: float) -> void:
	_left -= step
	var gone := true
	for cop: PoliceNpc in cops:
		if not is_instance_valid(cop) or cop.health <= 0.0:
			continue
		if cop._aggro:
			# Something on the way out started a hunt: that one is the law's.
			continue
		if _left <= 0.0 or WorldEvents.unseen(cop, GONE_RANGE, GONE_FAR):
			cop.queue_free()
		else:
			gone = false
	if gone:
		_hand_to_law()
		queue_free()


## A hunt took over: the officers are the chase director's to clear.
func _hand_to_law() -> void:
	var chase := get_tree().get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector
	for cop: PoliceNpc in cops:
		if not is_instance_valid(cop) or cop.is_queued_for_deletion():
			continue
		cop.talk_owner = null
		cop.pinned = false
		if chase != null and cop.health > 0.0:
			chase.adopt_stray(cop)
	cops.clear()


## Cut short (the world unloading, a test): officers nobody runs would stand
## there for good. A body on the ground stays for the body clear.
func _exit_tree() -> void:
	for cop: PoliceNpc in cops:
		if not is_instance_valid(cop):
			continue
		cop.talk_owner = null
		if cop.health > 0.0 and not cop._aggro and not cop.is_queued_for_deletion():
			cop.queue_free()
	cops.clear()


# --------------------------------------------------------------------------
# Lines
# --------------------------------------------------------------------------

## The opener for [member kind].
func _open_line() -> String:
	var table: Dictionary = DialogueBank.archetype(ARCHETYPE).get("stop_open", {})
	var lines: Array = table.get(String(kind), table.get("atm", []))
	if lines.is_empty():
		return "..."
	return String(lines[randi() % lines.size()])


func _line(key: String) -> String:
	return DialogueBank.random_line(ARCHETYPE, key)


func _reply(key: String) -> String:
	var replies: Dictionary = DialogueBank.archetype(ARCHETYPE).get("stop_replies", {})
	return String(replies.get(key, key))
