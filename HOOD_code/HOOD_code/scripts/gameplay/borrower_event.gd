class_name BorrowerEvent
extends Node

## The borrower ([WorldEventCatalog] `borrower`, started by [WorldEvents]). A
## citizen (a plain [Npc], archetype `borrower`) walks up to a player on the
## street and asks to borrow a specific amount for a stated reason, promising
## it back with interest "tomorrow". The host opens the talk on that player's
## screen only.
##
##   Lend / lend half -> the cash leaves the player's pockets and a loan row
##     goes into [member WorldEvents.loans] (saved). Whether he ever comes back
##     is rolled now and said nowhere.
##   No / Esc / walking off -> he leaves.
##
## A loan that came due and returns starts this event again with the row's
## `loan` set: the same face finds whichever household member is out on the
## street, pays back with the interest (toast for the household, a little
## Kastel respect) and walks off. A non-returner's row just disappears on its
## due day.
##
## This node is the event: it lives under the world until he is gone. The
## body is moved with [method Npc.server_walk_to] and talked through
## [member Npc.talk_owner]; a panic, a robbery or a death hands him back to
## the normal citizen AI and he is cleared once nobody sees him.

const WALK_EVERY := 0.4
## Leaving: a spot this far from the player, gone once unseen.
const LEAVE_DISTANCE := 40.0
const LEAVE_SECONDS := 40.0
const GONE_RANGE := 16.0
const GONE_FAR := 45.0

enum Phase { APPROACH, TALK, DONE, LEAVE }

## The catalog row's `borrower` tuning (+ `forced` for the F3 trigger).
var tuning: Dictionary = {}
var npc: Npc
var peer := 0
## Set when he is back to pay: the row from [member WorldEvents.loans].
var loan: Dictionary = {}
var amount := 0
var back := 0
var phase: int = Phase.APPROACH
## Last branch resolved (tests): &"lent", &"lent_half", &"short", &"refused",
## &"walked", &"paid_back", &"gave_up" (too long, stuck, the player went
## indoors), &"spooked".
var outcome: StringName = &""
## Tests: the next rolls come from here (0..1) before randf().
var forced_rolls: Array[float] = []

var _left := 0.0
var _walk_left := 0.0
## Nearest he has been to the player, and seconds since that got better.
var _best := INF
var _stall := 0.0
var _reason := ""
var _gone_check := 0.0


## [WorldEvents] hook: a citizen at [param at] who walks up to [param player].
## Host only; null when the spawner is full or too many loans are out.
static func start_event(row: Dictionary, player: Player, at: Vector3) -> Node:
	var spec: Dictionary = (row.get("borrower", {}) as Dictionary).duplicate()
	spec["forced"] = bool(row.get("forced", false))
	var paying: Dictionary = row.get("loan", {})
	if paying.is_empty() and not bool(spec["forced"]) \
			and WorldEvents.loans.size() >= int(spec.get("max_loans", 3)):
		return null
	var to_player := player.global_position - at
	var body := WorldRuntime.spawn_npc(StringName(spec.get("archetype", &"borrower")), at, 0.0,
		"", String(paying.get("model", "")), NodePath(), 0.0,
		{"yaw": atan2(-to_player.x, -to_player.z)}) as Npc
	if body == null:
		return null
	var event := BorrowerEvent.new()
	event.name = "BorrowerEvent"
	WorldRuntime.current.add_child(event)
	event.begin(body, player, spec, paying)
	return event


## Host: off he goes after [param player].
func begin(body: Npc, player: Player, spec: Dictionary, paying: Dictionary) -> void:
	tuning = spec
	npc = body
	peer = player.peer_id
	loan = paying
	npc.pinned = true
	npc.talk_owner = self
	npc.set_meta(&"quest_no_save", true)
	npc.tree_exiting.connect(queue_free)
	if loan.is_empty():
		_roll_ask(player)
	else:
		amount = int(loan.get("amount", 0))
		back = int(loan.get("back", 0))
	phase = Phase.APPROACH
	_left = float(tuning.get("approach_seconds", 45.0))
	npc.say_line(_line("hail"))


## What he asks for: a share of what the player has (pocket cash plus a part
## of the family bank), rounded to 5 $ and capped; the promise on top.
func _roll_ask(player: Player) -> void:
	var share: Array = tuning.get("ask_share", [0.1, 0.2])
	var limits: Array = tuning.get("ask", [20, 400])
	var rate: Array = tuning.get("interest", [0.2, 0.4])
	var money := float(GameState.cash_count(player)) \
		+ float(GameState.bank_balance()) * float(tuning.get("bank_weight", 0.25))
	amount = ask_for(money, lerpf(float(share[0]), float(share[1]), roll()), limits)
	back = round5(float(amount) * (1.0 + lerpf(float(rate[0]), float(rate[1]), roll())))
	var reasons: Array = DialogueBank.archetype(npc.archetype).get("reasons", [])
	_reason = String(reasons[randi() % reasons.size()]) if not reasons.is_empty() else "Lend me %s? %s back."


static func ask_for(money: float, share: float, limits: Array) -> int:
	return clampi(round5(money * share), int(limits[0]), int(limits[1]))


static func round5(value: float) -> int:
	return int(round(value / 5.0)) * 5


func roll() -> float:
	if not forced_rolls.is_empty():
		return forced_rolls.pop_front()
	return randf()


func target() -> Player:
	return NetUtil.player_for_peer(peer)


func _physics_process(delta: float) -> void:
	if not Net.is_server():
		return
	if npc == null or not is_instance_valid(npc):
		queue_free()
		return
	if npc.is_dead():
		# The body is the body clear's now.
		_let_go()
		queue_free()
		return
	match phase:
		Phase.APPROACH:
			_tick_approach(delta)
		Phase.TALK:
			if npc._talking_to == 0:
				# Walked past the talk leash, or the sheet went away.
				_walked()
		Phase.DONE:
			_left -= delta
			if _left <= 0.0 or npc._talking_to == 0:
				_start_leave()
		Phase.LEAVE:
			_tick_leave(delta)


func _tick_approach(delta: float) -> void:
	if _spooked():
		outcome = &"spooked"
		_give_up()
		return
	var p := target()
	_left -= delta
	if p == null or p.is_dead() or p.is_in_vehicle() or _left <= 0.0 \
			or (not bool(tuning.get("forced", false)) and _off_street(p)):
		outcome = &"gave_up"
		_give_up()
		return
	var to := p.global_position - npc.global_position
	var rise := absf(to.y)
	to.y = 0.0
	var reach := float(tuning.get("stop_range", 2.4))
	if to.length() <= reach + 0.4 and rise < 1.5:
		if WorldEvents.talk_blocker(p) == "":
			_arrived(p)
		return
	# No nearer for a while (a trash pile, a parked bike): he lets it go.
	if to.length() < _best - 0.5:
		_best = to.length()
		_stall = 0.0
	else:
		_stall += delta
		if _stall >= float(tuning.get("stall_seconds", 6.0)):
			outcome = &"gave_up"
			_give_up()
			return
	_walk_left -= delta
	if _walk_left > 0.0:
		return
	_walk_left = WALK_EVERY
	var stop := p.global_position - to.normalized() * (reach - 0.4)
	if stop.distance_to(npc.home_position) > 0.8 or not npc.is_returning_to_post():
		npc.server_walk_to(stop)


## Panicking, robbed, knocked down, on the phone to 911: not asking any more.
func _spooked() -> bool:
	return npc._panic_left > 0.0 or npc._ragdolling or npc._calling_peer != 0 \
		or npc._brawl_peer != 0 or npc._hands_up


## The player went somewhere it would not start (indoors, a heist began...).
func _off_street(p: Player) -> bool:
	return WorldEvents.session_blocker() != "" or WorldEvents.place_blocker(p.global_position) != ""


func _arrived(p: Player) -> void:
	if loan.is_empty():
		_open_ask(p)
	else:
		_pay_back(p)


func _open_ask(p: Player) -> void:
	phase = Phase.TALK
	npc.server_begin_talk(p, _reason % [GameState.format_money(amount), GameState.format_money(back)],
		_ask_options(p))


## Lend only shows what the pockets can cover.
func _ask_options(p: Player) -> Array:
	var cash := GameState.cash_count(p)
	var out: Array = []
	if cash >= amount:
		out.append({"id": &"bor_lend", "label": _reply("lend") % GameState.format_money(amount)})
	if half() > 0 and cash >= half():
		out.append({"id": &"bor_half", "label": _reply("half") % GameState.format_money(half())})
	out.append({"id": &"bor_no", "label": _reply("no" if not out.is_empty() else "broke")})
	return out


func half() -> int:
	return round5(float(amount) * 0.5)


## [member Npc.talk_owner]: E on him while he walks up is the ask. Nobody
## else gets a chat out of him while this runs.
func npc_talk_opened(_body: Npc, player: Player) -> bool:
	if phase == Phase.APPROACH and player.peer_id == peer \
			and WorldEvents.talk_blocker(player) == "":
		_arrived(player)
	return true


## [member Npc.talk_owner]: a reply picked on the player's sheet.
func npc_option(_body: Npc, option_id: StringName, from_peer: int) -> bool:
	if from_peer != peer:
		return false
	match option_id:
		&"leave":
			if phase == Phase.TALK:
				_walked()
			elif phase == Phase.DONE:
				_start_leave()
			return false
		&"bor_lend":
			if phase == Phase.TALK:
				_lend(amount, back, &"lent")
			return true
		&"bor_half":
			if phase == Phase.TALK:
				_lend(half(), round5(float(back) * 0.5), &"lent_half")
			return true
		&"bor_no":
			if phase == Phase.TALK:
				outcome = &"refused"
				_finish(_line("refused"))
			return true
	return false


func _lend(give: int, promised: int, result: StringName) -> void:
	var p := target()
	if p == null:
		return
	if not GameState.try_spend(give, p):
		# The cash went somewhere between the ask and the click.
		outcome = &"short"
		npc.server_begin_talk(p, _line("short"), _ask_options(p))
		return
	var days: Array = tuning.get("due_days", [0.8, 1.4])
	var returns := roll() < float(tuning.get("return_chance", 0.6))
	WorldEvents.add_loan({
		"amount": give,
		"back": promised,
		"due": GameState.clock() + lerpf(float(days[0]), float(days[1]), roll()),
		"returns": returns,
		"model": npc.character.model_path() if npc.character != null else "",
		"account": Jobs.key_of(p),
	})
	outcome = result
	_finish(_line("lent" if result == &"lent" else "lent_half"))


## He is back: the money first (it lands whatever the screen is doing), then
## his line.
func _pay_back(p: Player) -> void:
	GameState.add_money(back, p, false)
	WorldEvents.close_loan(loan)
	var respect := int(tuning.get("respect", 3))
	if respect != 0 and Gangs != null:
		Gangs.add_respect(Gangs.family_id(), respect)
	WorldEvents.toast_all("Loan paid back: %s for the %s you lent." % [
		GameState.format_money(back), GameState.format_money(amount)], true)
	outcome = &"paid_back"
	_finish(_line("paid") % GameState.format_money(back), "thanks")


## His last line with one reply; the sheet shuts by itself.
func _finish(text: String, reply: String = "done") -> void:
	var p := target()
	phase = Phase.DONE
	_left = float(tuning.get("done_seconds", 3.0))
	if p == null:
		_start_leave()
		return
	npc.server_begin_talk(p, text, [{"id": &"leave", "label": _reply(reply)}])


func _walked() -> void:
	outcome = &"walked"
	npc.say_line(_line("refused"))
	_start_leave()


## The walk-in failed: a payback is tried again later, an ask is dropped.
func _give_up() -> void:
	if not loan.is_empty():
		WorldEvents.postpone_loan(loan)
	_start_leave()


func _start_leave() -> void:
	if phase == Phase.LEAVE:
		return
	phase = Phase.LEAVE
	_left = LEAVE_SECONDS
	_gone_check = 0.0
	npc.server_end_talk()
	if _spooked():
		return
	var p := target()
	var away := npc.global_position - (p.global_position if p != null
		else npc.global_position + npc.global_basis.z)
	away.y = 0.0
	away = away.normalized() if away.length_squared() > 0.0001 else -npc.global_basis.z
	var spot := npc.global_position + away * LEAVE_DISTANCE
	if NpcNav.is_ready():
		spot = NpcNav.closest_point(spot)
	npc.server_walk_to(spot)


func _tick_leave(delta: float) -> void:
	_left -= delta
	_gone_check -= delta
	if _gone_check > 0.0:
		return
	_gone_check = 0.5
	if _left <= 0.0 or WorldEvents.unseen(npc, GONE_RANGE, GONE_FAR):
		npc.queue_free()
		queue_free()


## The citizen is his own man again (no talk hook).
func _let_go() -> void:
	if npc != null and is_instance_valid(npc):
		npc.talk_owner = null


## Cut short (the world unloading, a test): a citizen nobody runs would
## stand there for good. A body on the ground stays for the body clear.
func _exit_tree() -> void:
	if npc != null and is_instance_valid(npc) and not npc.is_dead() and not npc.is_queued_for_deletion():
		npc.queue_free()
	_let_go()


func _line(key: String) -> String:
	return DialogueBank.random_line(npc.archetype, key)


func _reply(key: String) -> String:
	var replies: Dictionary = DialogueBank.archetype(npc.archetype).get("replies", {})
	return String(replies.get(key, key))
