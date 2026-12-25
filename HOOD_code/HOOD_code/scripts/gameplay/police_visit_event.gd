class_name PoliceVisitEvent
extends Node

## The police visit ([WorldEventCatalog] `police_visit`, started by
## [WorldEvents]). Two officers (plain [PoliceNpc]s) turn up at the door of
## an owned home ([method Turf.raid_targets]: the crib, a bought flat or
## garage) about a reported disturbance.
##
##   Nobody home: the visit is only a clock (no bodies) until a household
##     member is near the door or inside, or `wait_seconds` run out. Saved
##     in [member WorldEvents.visit], so it survives a load.
##   Somebody inside: they knock ([method SwingDoor.server_knock], a toast for
##     those inside). Not opening for `knock_seconds`: they leave with a
##     grudge, or at `force_at` suspicion force the door and whoever is
##     nearest inside is UNDER ARREST.
##   In reach and in sight of the lead: the host opens the talk on that
##     player's screen only. Replies ([method npc_option]): everything's fine,
##     two lies with shown odds, a bribe, "got a warrant?".
##
## Outcomes reuse what the game has: they walk off, a fine (pocket cash, then
## the family bank), or UNDER ARREST on the talker with both officers coming
## to cuff ([method PoliceChaseDirector.mark_arrest]). Suspicion
## ([method suspicion_now]) weighs printers running and pots planted in the
## home, WANTED in the last game day and the last visit's grudge. A gun in
## hand at the door is the officers' own notice meter, as on the street.
##
## This node is the event. The officers are moved with
## [method Npc.server_walk_to], talked through [member Npc.talk_owner] and
## handed to [method PoliceChaseDirector.adopt_stray] when a hunt takes over.

const ARCHETYPE := &"base_cop"
const THINK := 0.25
## Three raps a round, this far apart.
const KNOCK_HITS := 3
const KNOCK_GAP := 0.28
## Officers go once unseen (metres), see [method WorldEvents.unseen].
const GONE_RANGE := 12.0
const GONE_FAR := 40.0

enum Phase { AWAY, DOOR, TALK, DONE, LEAVE }

## The catalog row's `visit` tuning (+ `forced` for the F3 trigger).
var tuning: Dictionary = {}
var property: StringName = &""
var apt := -1
var building: BuildingInterior
var door: Node3D
var hall := Vector3.ZERO
var inside := Vector3.ZERO
var cops: Array[PoliceNpc] = []
var phase: int = Phase.AWAY
var talk_peer := 0
## Last branch resolved (tests): &"left", &"pressed", &"bribed", &"short",
## &"fined", &"busted", &"refused", &"ignored", &"forced", &"gave_up", &"fight".
var outcome: StringName = &""
## What the last fine or bribe took.
var paid := 0
## Tests: the next rolls come from here (0..1) before randf().
var forced_rolls: Array[float] = []

var _wait_left := 0.0
var _knock_left := 0.0
var _knock_in := 0.0
var _hits_left := 0
var _hit_in := 0.0
var _left := 0.0
var _think := 0.0
var _extra := 0.0
var _used: Dictionary = {}
var _told: Dictionary = {}
var _held := false
var _spawning := false
var _resolved := false


## [WorldEvents] hook: a visit to an owned home, the one a household member
## is in when there is one. Host only; null when the household has no home
## with a door.
static func start_event(row: Dictionary, player: Player, _at: Vector3) -> Node:
	var spec: Dictionary = (row.get("visit", {}) as Dictionary).duplicate()
	spec["forced"] = bool(row.get("forced", false))
	var target := pick_target(player)
	if target.is_empty():
		return null
	return _make(target, spec, float(spec.get("wait_seconds", 360.0)))


## [WorldEvents] hook: the visit a save left waiting ([member WorldEvents.visit]).
static func restore_event(row: Dictionary, data: Dictionary) -> Node:
	var spec: Dictionary = (row.get("visit", {}) as Dictionary).duplicate()
	for target: Dictionary in Turf.raid_targets():
		if String(target["property"]) == String(data.get("property", "")) \
				and int(target["apt"]) == int(data.get("apt", -1)):
			return _make(target, spec, float(data.get("left", 0.0)))
	return null


static func _make(target: Dictionary, spec: Dictionary, wait: float) -> PoliceVisitEvent:
	var event := PoliceVisitEvent.new()
	event.name = "PoliceVisitEvent"
	WorldRuntime.current.add_child(event)
	if not event.begin(target, spec, wait):
		event.free()
		return null
	return event


## The home to visit: one with a household member inside, else the nearest
## to [param player].
static func pick_target(player: Player) -> Dictionary:
	var best: Dictionary = {}
	var best_d := INF
	var tree := WorldRuntime.current.get_tree()
	for target: Dictionary in Turf.raid_targets():
		var b: BuildingInterior = target["building"]
		var a := int(target["apt"])
		for node: Node in tree.get_nodes_in_group(&"player"):
			var p := node as Player
			if p != null and not p.is_dead() and holds(b, a, p.global_position):
				return target
		var d := b.global_position.distance_squared_to(player.global_position)
		if d < best_d:
			best_d = d
			best = target
	return best


## [param at] is inside flat [param a] of [param b] (the whole hall for a garage).
static func holds(b: BuildingInterior, a: int, at: Vector3) -> bool:
	if b == null or not is_instance_valid(b):
		return false
	var chest := at + Vector3.UP * 0.5
	return b.apartment_at(chest) == a if a >= 0 else b.holds_point(chest)


## Host: the visit is on. False when the home has no door to knock on.
func begin(target: Dictionary, spec: Dictionary, wait: float) -> bool:
	tuning = spec
	building = target["building"]
	property = StringName(target["property"])
	apt = int(target["apt"])
	var entry: Dictionary = RealEstate.flat_entry(building, apt) if apt >= 0 \
		else RealEstate.garage_entry(building, property)
	if entry.is_empty():
		return false
	door = entry["door"]
	hall = entry["hall"]
	inside = entry["inside"]
	_stand_outside()
	_wait_left = wait
	_knock_left = float(tuning.get("knock_seconds", 50.0))
	phase = Phase.AWAY
	_save()
	return true


## The officers stand on the side of the doorway that is not the home:
## [member hall] 1.1 m out from the passage, [member inside] 1.5 m in. The
## entry's own `hall` is trusted only for a door that cannot say where its
## passage is (a one-cell-deep flat's comes out on the flat's side).
func _stand_outside() -> void:
	if not door.has_method(&"passage_center") or not door.has_method(&"passage_normal"):
		return
	var floor_y := inside.y
	var gap: Vector3 = door.call(&"passage_center")
	gap.y = floor_y
	var normal: Vector3 = door.call(&"passage_normal")
	normal.y = 0.0
	if normal.length_squared() < 0.0001:
		return
	normal = normal.normalized()
	var a_in := holds(building, apt, gap + normal * 1.1)
	var b_in := holds(building, apt, gap - normal * 1.1)
	if a_in == b_in:
		return
	var out := -normal if a_in else normal
	hall = gap + out * 1.1
	inside = gap - out * 1.5


func roll() -> float:
	if not forced_rolls.is_empty():
		return forced_rolls.pop_front()
	return randf()


# --------------------------------------------------------------------------
# Tick
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not Net.is_server():
		return
	if building == null or not is_instance_valid(building) or not is_instance_valid(door):
		_end()
		return
	if _hits_left > 0:
		_tick_raps(delta)
	_think -= delta
	if _think > 0.0:
		return
	var step := THINK - _think
	_think = THINK
	match phase:
		Phase.AWAY:
			_tick_away(step)
		Phase.DOOR:
			_tick_door(step)
		Phase.TALK:
			_tick_talk()
		Phase.DONE:
			_left -= step
			var lead := lead_cop()
			if _left <= 0.0 or lead == null or lead._talking_to == 0:
				_start_leave()
		Phase.LEAVE:
			_tick_leave(step)


## No bodies yet: wait for somebody of the household to be home or close.
func _tick_away(step: float) -> void:
	_wait_left -= step
	_save()
	if _wait_left <= 0.0:
		outcome = &"gave_up"
		_end()
		return
	if _spawning or WorldEvents.session_blocker() != "":
		return
	var near := float(tuning.get("near_range", 40.0))
	var closest := INF
	var home := false
	for p: Player in _household():
		if holds(building, apt, p.global_position):
			home = true
		closest = minf(closest, p.global_position.distance_to(hall))
	if not home and closest > near:
		return
	# Not in front of someone walking up, unless they are already at the door.
	if not home and closest > 12.0 and not _hall_unseen():
		return
	_spawn_officers()


func _hall_unseen() -> bool:
	return WorldEvents.unseen_at(hall, 8.0, float(tuning.get("near_range", 40.0)))


## Two officers in front of the door, one a frame (hitch rule).
func _spawn_officers() -> void:
	_spawning = true
	if not _held:
		_held = true
		building.hold_awake(true)
	var out := hall - door_point()
	out.y = 0.0
	out = out.normalized() if out.length_squared() > 0.0001 else Vector3.FORWARD
	var side := out.cross(Vector3.UP)
	var spots: Array[Vector3] = [hall, hall + out * 0.7 + side * 0.75]
	for i in spots.size():
		if i > 0:
			await get_tree().process_frame
			if not is_inside_tree():
				return
		var at := spots[i]
		if i > 0 and NpcNav.is_ready():
			var snapped := NpcNav.closest_point(at)
			at = snapped if snapped.distance_to(at) < 1.0 else hall + out * 1.0
		var cop := WorldRuntime.spawn_npc(ARCHETYPE, at, 0.0, "", "", NodePath(), 0.0,
			{"yaw": atan2(out.x, out.z)}) as PoliceNpc
		if cop == null:
			continue
		cop.pinned = true
		cop.post_yaw = atan2(out.x, out.z)
		cop.talk_owner = self
		cop.set_meta(&"quest_no_save", true)
		cops.append(cop)
	_spawning = false
	if cops.is_empty():
		# The spawner is full: stay a clock and look again.
		return
	phase = Phase.DOOR
	_knock_in = 1.0


## The doorway's middle, world space.
func door_point() -> Vector3:
	if door.has_method(&"passage_center"):
		return door.call(&"passage_center")
	return door.global_position


func lead_cop() -> PoliceNpc:
	for cop: PoliceNpc in cops:
		if is_instance_valid(cop) and cop.health > 0.0:
			return cop
	return null


## At the door: talk to whoever of the household is in reach and in sight,
## knock while somebody is inside, else wait.
func _tick_door(step: float) -> void:
	var lead := lead_cop()
	if lead == null:
		outcome = &"fight"
		_end()
		return
	if _any_hunting():
		# A gun in hand at the door, a shot: the street rules take over.
		outcome = &"fight"
		_resolve()
		_hand_to_law()
		_end()
		return
	var reach := float(tuning.get("talk_range", 5.0))
	var home := false
	var closest := INF
	var crew := _household()
	for p: Player in crew:
		closest = minf(closest, p.global_position.distance_to(hall))
		home = home or holds(building, apt, p.global_position)
	for p: Player in crew:
		var dist := p.global_position.distance_to(lead.global_position)
		if dist <= reach and absf(p.global_position.y - lead.global_position.y) < 1.5 \
				and lead._has_los(p) and WorldEvents.talk_blocker(p) == "":
			# Answering the door, or walking up to them from outside.
			_open_talk(p, "visit_open" if holds(building, apt, p.global_position) else "visit_home")
			return
	if home:
		_knock_left -= step
		_knock_in -= step
		if _knock_left <= 0.0:
			_not_opening()
		elif _knock_in <= 0.0:
			_knock_round(lead)
		return
	_wait_left -= step
	_save()
	if _wait_left <= 0.0:
		outcome = &"gave_up"
		lead.say_line(_line("visit_gave_up"))
		_resolve()
		_start_leave()
	elif closest > float(tuning.get("near_range", 40.0)) * 2.0:
		# Everybody left the block: back to a clock.
		_despawn_officers()
		phase = Phase.AWAY


func _any_hunting() -> bool:
	for cop: PoliceNpc in cops:
		if is_instance_valid(cop) and cop.health > 0.0 and cop._aggro:
			return true
	return false


func _knock_round(lead: PoliceNpc) -> void:
	_knock_in = float(tuning.get("knock_every", 6.0))
	_hits_left = KNOCK_HITS
	_hit_in = 0.0
	lead.say_line(_line("visit_knock"))
	for p: Player in _household():
		if holds(building, apt, p.global_position) and not _told.has(p.peer_id):
			_told[p.peer_id] = true
			WorldEvents.toast_one(p.peer_id, "Police at the door.", false)


func _tick_raps(delta: float) -> void:
	_hit_in -= delta
	if _hit_in > 0.0:
		return
	_hit_in = KNOCK_GAP
	_hits_left -= 1
	if door.has_method(&"server_knock"):
		door.call(&"server_knock", KNOCK_HITS - _hits_left)


## Nobody opened. With reason for suspicion they come in; else they go, and
## remember it.
func _not_opening() -> void:
	var lead := lead_cop()
	if suspicion_now() >= float(tuning.get("force_at", 0.5)):
		var nearest: Player = null
		for p: Player in _household():
			if holds(building, apt, p.global_position) and (nearest == null
					or p.global_position.distance_squared_to(hall)
						< nearest.global_position.distance_squared_to(hall)):
				nearest = p
		if nearest != null:
			if lead != null:
				lead.say_line(_line("visit_force"))
			if door.has_method(&"server_force_open"):
				door.call(&"server_force_open", hall)
			_bust(nearest, &"forced", "They forced the door. UNDER ARREST.")
			return
	outcome = &"ignored"
	WorldEvents.visit_grudge = true
	if lead != null:
		lead.say_line(_line("visit_gave_up"))
	WorldEvents.toast_all("The police gave up knocking.", true)
	_resolve()
	_start_leave()


func _tick_talk() -> void:
	var lead := lead_cop()
	if lead == null or _any_hunting():
		outcome = &"fight"
		_resolve()
		_hand_to_law()
		_end()
		return
	if lead._talking_to == 0:
		# Walked off on them (talk leash) or the sheet went away.
		_refuse(_talker(), false)


# --------------------------------------------------------------------------
# Suspicion
# --------------------------------------------------------------------------

## 0..1: what the officers have to go on. See the row's `visit` tuning.
func suspicion_now() -> float:
	var s := float(tuning.get("base", 0.05))
	s += minf(float(tuning.get("printers_max", 0.4)),
		float(tuning.get("per_printer", 0.08)) * float(printers_running()))
	s += minf(float(tuning.get("pots_max", 0.16)),
		float(tuning.get("per_pot", 0.04)) * float(pots_planted()))
	if WorldEvents.last_wanted >= 0.0 and GameState.clock() - WorldEvents.last_wanted \
			<= float(tuning.get("wanted_days", 1.0)):
		s += float(tuning.get("wanted_recent", 0.25))
	if WorldEvents.visit_grudge:
		s += float(tuning.get("grudge", 0.15))
	return clampf(s + _extra, 0.0, 1.0)


## Money printers running inside the home right now.
func printers_running() -> int:
	var count := 0
	for node: Node in get_tree().get_nodes_in_group(MoneyPrinterCatalog.GROUP_RACK):
		var rack := node as MoneyPrinterRack
		if rack != null and is_instance_valid(rack) and not rack.has_meta(&"build_ghost") \
				and holds(building, apt, rack.global_position):
			count += rack.running_count()
	return count


## Pots with something growing inside the home.
func pots_planted() -> int:
	var count := 0
	for node: Node in get_tree().get_nodes_in_group(CanabisIds.GROUP_POT):
		var pot := node as Node3D
		if pot != null and is_instance_valid(pot) and not pot.has_meta(&"build_ghost") \
				and bool(pot.get(&"has_seed")) and holds(building, apt, pot.global_position):
			count += 1
	return count


## Odds (0..1) the lie [param key] (`lie_tv` / `lie_neighbour`) is bought now.
func lie_chance(key: String) -> float:
	var spec: Array = tuning.get(key, [0.6, 0.4])
	var limits: Array = tuning.get("lie_clamp", [0.1, 0.9])
	return clampf(float(spec[0]) - suspicion_now() * float(spec[1]), float(limits[0]), float(limits[1]))


## A bribe / fine for [param p] (`bribe` / `fine`): flat plus a share of what
## the household has, rounded to 5 $, capped.
func price(key: String, p: Player) -> int:
	var spec: Array = tuning.get(key, [50, 0.03, 500])
	var money := float(GameState.cash_count(p) + GameState.bank_balance())
	return mini(BorrowerEvent.round5(float(spec[0]) + money * float(spec[1])), int(spec[2]))


# --------------------------------------------------------------------------
# The talk
# --------------------------------------------------------------------------

func _open_talk(p: Player, key: String) -> void:
	var lead := lead_cop()
	if lead == null:
		return
	phase = Phase.TALK
	talk_peer = p.peer_id
	_hits_left = 0
	lead.server_begin_talk(p, _line(key), options_for(p))


func options_for(p: Player) -> Array:
	var out: Array = []
	if not _used.has(&"pv_fine"):
		out.append({"id": &"pv_fine", "label": _reply("fine")})
	for key: String in ["tv", "neighbour"]:
		var id := StringName("pv_lie_" + key)
		if not _used.has(id):
			out.append({"id": id, "label": "%s  [%d%%]" % [
				_reply(key), int(round(lie_chance("lie_" + key) * 100.0))]})
	if not _used.has(&"pv_bribe"):
		out.append({"id": &"pv_bribe", "label": "%s  (%s)" % [
			_reply("bribe"), GameState.format_money(price("bribe", p))]})
	out.append({"id": &"pv_refuse", "label": _reply("refuse")})
	return out


## [member Npc.talk_owner]: E on an officer at the door opens the visit's
## talk; no small talk while it runs.
func npc_talk_opened(_body: Npc, player: Player) -> bool:
	if phase == Phase.LEAVE:
		return false
	if phase == Phase.DOOR and WorldEvents.talk_blocker(player) == "":
		_open_talk(player, "visit_open")
	return true


## [member Npc.talk_owner]: a reply picked on the talker's sheet.
func npc_option(body: Npc, option_id: StringName, from_peer: int) -> bool:
	if from_peer != talk_peer or body != lead_cop():
		return false
	var p := _talker()
	if p == null:
		return false
	if option_id == &"leave":
		if phase == Phase.TALK:
			_refuse(p, false)
		elif phase == Phase.DONE:
			_start_leave()
		return false
	if phase != Phase.TALK:
		return true
	match option_id:
		&"pv_fine":
			_say_fine(p)
		&"pv_lie_tv":
			_lie(p, "lie_tv")
		&"pv_lie_neighbour":
			_lie(p, "lie_neighbour")
		&"pv_bribe":
			_bribe(p)
		&"pv_refuse":
			_refuse(p, true)
		_:
			return false
	return true


## "Everything's fine": works with nothing to go on, else by suspicion. A
## miss costs nothing but the reply.
func _say_fine(p: Player) -> void:
	var s := suspicion_now()
	if s < float(tuning.get("fine_free", 0.15)) \
			or roll() < maxf(float(tuning.get("fine_min", 0.15)), 1.0 - s):
		_walk_away(&"left", _line("visit_left"), "The police bought it and left.")
		return
	outcome = &"pressed"
	_used[&"pv_fine"] = true
	_extra += float(tuning.get("press_add", 0.1))
	lead_cop().server_begin_talk(p, _line("visit_press"), options_for(p))


func _lie(p: Player, key: String) -> void:
	if roll() < lie_chance(key):
		_walk_away(&"left", _line("visit_left"), "The police bought it and left.")
		return
	if roll() < suspicion_now():
		_bust(p, &"busted", "The police didn't buy it. UNDER ARREST.")
		return
	_fine(p, "visit_fine")


## Pocket cash only; it always works when it is all there.
func _bribe(p: Player) -> void:
	var cost := price("bribe", p)
	if not GameState.try_spend(cost, p):
		outcome = &"short"
		_used[&"pv_bribe"] = true
		lead_cop().server_begin_talk(p, _line("visit_short"), options_for(p))
		return
	paid = cost
	_walk_away(&"bribed", _line("visit_bribed"),
		"Paid the police %s. They left." % GameState.format_money(cost))


## "Got a warrant?" ([param spoken]), Esc, or walking off on them.
func _refuse(p: Player, spoken: bool) -> void:
	var s := suspicion_now()
	# A talker who left the game is not fined for it.
	if p == null or roll() < maxf(float(tuning.get("refuse_min", 0.1)),
			1.0 - s * float(tuning.get("refuse_slope", 1.2))):
		WorldEvents.visit_grudge = true
		if spoken:
			_walk_away(&"refused", _line("visit_refused"), "The police left. They'll be back.")
			return
		outcome = &"refused"
		var lead := lead_cop()
		if lead != null:
			lead.say_line(_line("visit_refused"))
		WorldEvents.toast_all("The police left. They'll be back.", true)
		_resolve()
		_start_leave()
		return
	_fine(p, "visit_refuse_fine", spoken)


## A citation: the talker's cash first, the family bank for the rest.
func _fine(p: Player, key: String, spoken: bool = true) -> void:
	var due := price("fine", p)
	var cash := mini(GameState.cash_count(p) if p != null else 0, due)
	if cash > 0 and GameState.try_spend(cash, p):
		paid = cash
	else:
		paid = 0
	var rest := mini(due - paid, GameState.bank_balance())
	if rest > 0 and GameState.bank_try_spend(rest):
		paid += rest
	outcome = &"fined"
	var text := _line(key) % GameState.format_money(due)
	WorldEvents.toast_all("Fined %s by the police." % GameState.format_money(paid), false)
	_resolve()
	if spoken:
		_finish(text)
		return
	var lead := lead_cop()
	if lead != null:
		lead.say_line(text)
	_start_leave()


## The bad result: UNDER ARREST on [param p], both officers come for him.
func _bust(p: Player, result: StringName, toast: String) -> void:
	outcome = result
	var lead := lead_cop()
	if lead != null:
		lead.server_end_talk()
		if result == &"busted":
			lead.say_line(_line("visit_busted"))
	# A failed visit (forced door, a lie seen through) is no lethal crime:
	# UNDER ARREST, the officers come to cuff.
	var chase := get_tree().get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector
	if chase != null and p != null:
		chase.mark_arrest(p)
	for cop: PoliceNpc in cops:
		if is_instance_valid(cop) and cop.health > 0.0 and p != null:
			cop.join_chase(p)
	WorldEvents.toast_all(toast, false)
	_resolve()
	_hand_to_law()
	_end()


## They go: his line with one reply, then the walk.
func _walk_away(result: StringName, text: String, toast: String) -> void:
	outcome = result
	if result == &"left" or result == &"bribed":
		# Parted on good terms: the shut door from last time is forgotten.
		WorldEvents.visit_grudge = false
	WorldEvents.toast_all(toast, true)
	_resolve()
	_finish(text)


func _finish(text: String) -> void:
	var lead := lead_cop()
	var p := _talker()
	if lead == null or p == null:
		_start_leave()
		return
	phase = Phase.DONE
	_left = float(tuning.get("done_seconds", 3.0))
	lead.server_begin_talk(p, text, [{"id": &"leave", "label": _reply("done")}])


# --------------------------------------------------------------------------
# Leaving
# --------------------------------------------------------------------------

func _start_leave() -> void:
	if phase == Phase.LEAVE:
		return
	phase = Phase.LEAVE
	_left = float(tuning.get("leave_seconds", 30.0))
	_hits_left = 0
	var exit := _exit_point()
	for i in cops.size():
		var cop := cops[i]
		if not is_instance_valid(cop) or cop.health <= 0.0:
			continue
		cop.server_end_talk()
		cop.post_yaw = INF
		cop.server_walk_to(exit + Vector3(0.6 * float(i), 0.0, 0.0))


## Where they walk off to: the building's street door from a flat, the
## street away from the door for a garage.
func _exit_point() -> Vector3:
	if apt >= 0:
		var frame := building.street_door_frame()
		if frame.has("xf"):
			var out := building.to_global((frame["xf"] as Transform3D).origin)
			return NpcNav.closest_point(out) if NpcNav.is_ready() else out
	var away := hall - inside
	away.y = 0.0
	away = away.normalized() if away.length_squared() > 0.0001 else Vector3.FORWARD
	var spot := hall + away * 30.0
	return NpcNav.closest_point(spot) if NpcNav.is_ready() else spot


func _tick_leave(step: float) -> void:
	_left -= step
	if _any_hunting():
		_hand_to_law()
		_end()
		return
	var gone := true
	for cop: PoliceNpc in cops:
		if not is_instance_valid(cop) or cop.health <= 0.0:
			continue
		if _left <= 0.0 or WorldEvents.unseen(cop, GONE_RANGE, GONE_FAR):
			cop.queue_free()
		else:
			gone = false
	if gone:
		cops.clear()
		_end()


func _despawn_officers() -> void:
	for cop: PoliceNpc in cops:
		if is_instance_valid(cop) and cop.health > 0.0:
			cop.queue_free()
	cops.clear()
	_release_building()


## A hunt took over: the officers are the chase director's to clear.
func _hand_to_law() -> void:
	var chase := get_tree().get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector
	for cop: PoliceNpc in cops:
		if not is_instance_valid(cop):
			continue
		cop.talk_owner = null
		cop.pinned = false
		if chase != null and cop.health > 0.0:
			chase.adopt_stray(cop)
	cops.clear()


# --------------------------------------------------------------------------
# State
# --------------------------------------------------------------------------

## The visit is settled: nothing left to come back to after a load.
func _resolve() -> void:
	_resolved = true
	if WorldEvents.visit.get("property", "") == String(property):
		WorldEvents.visit = {}
		SaveGame.save_soon()


## While it is open, a save keeps it as a visit waiting at the door.
func _save() -> void:
	if not _resolved:
		WorldEvents.visit = {"property": String(property), "apt": apt, "left": maxf(_wait_left, 0.0)}


func _end() -> void:
	if outcome == &"gave_up" or outcome == &"fight":
		_resolve()
	queue_free()


func _release_building() -> void:
	if _held and building != null and is_instance_valid(building):
		building.hold_awake(false)
	_held = false


func _exit_tree() -> void:
	for cop: PoliceNpc in cops:
		if is_instance_valid(cop):
			cop.talk_owner = null
			# Still standing at the door with nobody running them: go.
			if cop.health > 0.0 and not cop._aggro and not cop.is_queued_for_deletion():
				cop.queue_free()
	_release_building()


func _household() -> Array[Player]:
	var out: Array[Player] = []
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Player
		if p != null and is_instance_valid(p) and not p.is_dead():
			out.append(p)
	return out


func _talker() -> Player:
	for p: Player in _household():
		if p.peer_id == talk_peer:
			return p
	return null


func _line(key: String) -> String:
	return DialogueBank.random_line(ARCHETYPE, key)


func _reply(key: String) -> String:
	var replies: Dictionary = DialogueBank.archetype(ARCHETYPE).get("visit_replies", {})
	return String(replies.get(key, key))
