extends Node

const FamilyRanks := preload("res://scripts/gangs/family_ranks.gd")

## Autoload: Gangs
##
## Household-wide Kastel standing. The host owns family respect, rank,
## story leads, and job progress, replicates all of it to every peer
## (including late joiners), and writes it on the household save. One player
## earning respect on jobs and quests raises it for everyone. Street
## kills do not farm family standing. Harbour Boys have no meter.
##
## Content lives in `scripts/gangs/`: [FamilyRanks] (the ladder),
## [GangCatalog] (street factions), [ContactCatalog] (Kastel contacts),
## [GangJobs] (work), [GangDialogue] (text), and [GangObjectives]
## (objective kinds). This script only stores state and answers queries.

signal gangs_changed
signal objective_completed(id: StringName, text: String)
## Server. Every gameplay event handed to [method report], before gang jobs
## see it. [Jobs] counts its objective steps off this.
signal reported(event: StringName, data: Dictionary)
## Fired on every peer when a gang's respect moves. `delta` is signed.
signal respect_changed(gang: StringName, value: int, delta: int)
## Fired on every peer once a burst of respect moves has settled. `before` and
## `after` are the totals either side of the whole burst; the HUD turns them
## into a popup with an animated progress line.
signal respect_popup(gang: StringName, before: int, after: int)
## Host: the respect moves being gathered ([method respect_toast_pending]) are
## done: after their popups went out, also when the burst came to nothing (no
## popup) or a household wipe dropped it. [Unlocks] holds its cards until then.
signal respect_toast_settled
## Fired on every peer when household rank crosses a threshold.
signal rank_changed(rank: StringName, previous: StringName)

const JOB_NONE := &""
const JOB_ACTIVE := &"active"
const JOB_READY := &"ready"
const JOB_DONE := &"done"
## A bulk jar order ([BulkOrder]) whose deadline passed. Nothing else sets
## it (other jobs cannot be failed); it cools off like a finished job.
const JOB_FAILED := &"failed"

## How long [method trend] remembers which way respect moved.
const TREND_SECONDS := 90.0
## Respect moves inside this window are folded into one popup.
const TOAST_COALESCE := 0.8

var _respect: Dictionary = {} ## String gang -> int percent
var _trend: Dictionary = {} ## String gang -> int (-1 / 0 / 1)
var _trend_at: Dictionary = {} ## String gang -> float unix seconds
var _leads: Dictionary = {} ## String contact -> true (story introduced them)
var _met: Dictionary = {} ## String contact -> true (talked at least once)
var _jobs: Dictionary = {} ## String job -> { state, progress, times, ready_day[, terms] }
## Bones's push for a better bulk price: { day, push } ([BulkOrder]). One a day.
var _bulk_push: Dictionary = {}
var _keep_guard: int = 0

var _toast_pending: Dictionary = {} ## String gang -> int delta
var _toast_from: Dictionary = {} ## String gang -> int respect before the burst
var _toast_left: float = 0.0
## Seconds to the next bulk order look ([method _tick_bulk]).
var _bulk_tick_left: float = 0.0
## Hours left and jars held the tracker last drew, so it redraws on a change.
var _bulk_shown: String = ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	set_physics_process(true)
	# Net and SaveGame are registered after this autoload, so hook them once
	# every singleton is up.
	_hook_singletons.call_deferred()


func _hook_singletons() -> void:
	if Net != null and not Net.peer_ready.is_connected(_on_peer_ready):
		Net.peer_ready.connect(_on_peer_ready)
	if SaveGame != null and not SaveGame.household_wiped.is_connected(reset):
		SaveGame.household_wiped.connect(reset)


func reset() -> void:
	_respect.clear()
	_trend.clear()
	_trend_at.clear()
	_leads.clear()
	_met.clear()
	_jobs.clear()
	_bulk_push.clear()
	_bulk_shown = ""
	_keep_guard = 0
	var held := not _toast_pending.is_empty()
	_toast_pending.clear()
	_toast_from.clear()
	_toast_left = 0.0
	if held:
		respect_toast_settled.emit()
	_notify()
	_push_state()


# --------------------------------------------------------------------------
# Respect
# --------------------------------------------------------------------------

func respect(gang: StringName) -> int:
	return int(_respect.get(String(gang), 0))


func band(gang: StringName) -> StringName:
	return GangCatalog.band_id(respect(gang))


func band_label(gang: StringName) -> String:
	return GangCatalog.band_label(respect(gang))


## -1 down, 1 up, 0 nothing recent.
func trend(gang: StringName) -> int:
	var key := String(gang)
	if not _trend.has(key):
		return 0
	var at := float(_trend_at.get(key, 0.0))
	if Time.get_unix_time_from_system() - at > TREND_SECONDS:
		return 0
	return int(_trend[key])


func is_hostile(gang: StringName) -> bool:
	if GangCatalog.hostile_on_sight(gang):
		return true
	return GangCatalog.is_hostile_value(respect(gang))


func hireable(gang: StringName) -> bool:
	return GangCatalog.hireable_value(respect(gang))


func family_id() -> StringName:
	return FamilyRanks.FAMILY


func family_respect() -> int:
	return respect(family_id())


func family_rank() -> StringName:
	return FamilyRanks.rank_id(family_respect())


func family_rank_label() -> String:
	return FamilyRanks.rank_label(family_respect())


func next_rank_label() -> String:
	return FamilyRanks.next_rank_label(family_respect())


## 0–100 fill of the current rank band. Shown on the planner RANK bar.
func rank_percent() -> int:
	return FamilyRanks.band_percent(family_respect())


func rank_at_least(id: StringName) -> bool:
	return FamilyRanks.at_least(family_respect(), id)


## Server-only. Raises family respect just enough to wear this rank.
func ensure_rank(id: StringName) -> void:
	if not NetUtil.is_server(self) or not FamilyRanks.has_rank(id):
		return
	var need := FamilyRanks.respect_required(id)
	var have := family_respect()
	if have >= need:
		return
	add_respect(family_id(), need - have, true)


func has_unlock(flag: StringName) -> bool:
	return FamilyRanks.has_unlock(family_respect(), flag)


## Server-only. Moves household respect and mirrors it to every peer.
func add_respect(gang: StringName, delta: int, silent: bool = false) -> void:
	if not NetUtil.is_server(self) or delta == 0 or not GangCatalog.has_gang(gang):
		return
	if not GangCatalog.tracks_respect(gang):
		return
	var key := String(gang)
	var before := respect(gang)
	var after := GangCatalog.clamp_respect(before + delta)
	if after == before:
		return
	var before_rank := family_rank() if gang == family_id() else &""
	_respect[key] = after
	var moved := after - before
	_trend[key] = signi(moved)
	_trend_at[key] = Time.get_unix_time_from_system()
	if not silent:
		_queue_toast(gang, moved, before)
	_notify()
	respect_changed.emit(gang, after, moved)
	if gang == family_id():
		_emit_rank(before_rank, FamilyRanks.rank_id(after), silent)
	_push_state()


## Server-only. A gang member died. Feeds objective trackers. Street
## kills never raise family standing — that only comes from missions.
## Killing your own crew still costs household respect.
func member_killed(gang: StringName, contact: StringName, archetype: StringName,
		source: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	report(&"npc_killed", {
		"gang": gang,
		"contact": contact,
		"archetype": archetype,
		"source": source,
	})
	if source != &"player" or not GangCatalog.has_gang(gang):
		return
	if not GangCatalog.tracks_respect(gang):
		return
	var key := "respect_contact_killed" if contact != &"" else "respect_member_killed"
	add_respect(gang, GangCatalog.respect_move(gang, key))


## Server-only. Robbing a member stings, it does not start a war.
func member_robbed(gang: StringName) -> void:
	if not NetUtil.is_server(self) or not GangCatalog.has_gang(gang):
		return
	add_respect(gang, GangCatalog.respect_move(gang, "respect_member_robbed"))


# --------------------------------------------------------------------------
# Contacts
# --------------------------------------------------------------------------

## True once family rank covers the contact's gate. `story_lead` contacts
## (Zakaria) also need the story's introduction ([method grant_lead]).
func contact_unlocked(id: StringName) -> bool:
	if not ContactCatalog.has_contact(id):
		return false
	if not rank_at_least(ContactCatalog.unlock_rank(id)):
		return false
	return not ContactCatalog.story_lead(id) or _leads.has(String(id))


func contact_met(id: StringName) -> bool:
	return _met.has(String(id))


func mark_contact_met(id: StringName) -> void:
	if not NetUtil.is_server(self) or contact_met(id):
		return
	_met[String(id)] = true
	_notify()
	_push_state()


## Server-only. The story introduces a `story_lead` contact (a quest talk's
## `grant_lead`). Saved; old saves may hold leads for other contacts, which
## are simply ignored now that rank alone opens them.
func grant_lead(id: StringName) -> void:
	if not NetUtil.is_server(self) or not ContactCatalog.has_contact(id):
		return
	if _leads.has(String(id)):
		return
	_leads[String(id)] = true
	_notify()
	_push_state()


# --------------------------------------------------------------------------
# Jobs
# --------------------------------------------------------------------------

func job_status(job_id: StringName) -> StringName:
	var entry: Dictionary = _jobs.get(String(job_id), {})
	if entry.is_empty():
		return JOB_NONE
	var state := String(entry.get("state", ""))
	if state == String(JOB_DONE):
		return JOB_DONE
	if state == String(JOB_FAILED):
		return JOB_FAILED
	return JOB_READY if _all_objectives_done(job_id) else JOB_ACTIVE


func job_times_done(job_id: StringName) -> int:
	var entry: Dictionary = _jobs.get(String(job_id), {})
	return int(entry.get("times", 0))


## Server-only. Counts a job as finished without paying costs or grants.
func dev_mark_job_done(job_id: StringName) -> void:
	if not NetUtil.is_server(self) or not GangJobs.has_job(job_id):
		return
	if job_times_done(job_id) > 0:
		return
	var entry: Dictionary = _jobs.get(String(job_id), {})
	_jobs[String(job_id)] = {
		"state": String(JOB_DONE),
		"progress": {},
		"times": 1,
		"ready_day": int(entry.get("ready_day", 0)),
	}
	_notify()
	_push_state()


func job_available(job_id: StringName) -> bool:
	if not GangJobs.has_job(job_id):
		return false
	var gate := GangJobs.require_quest(job_id)
	if gate != &"" and (QuestLog == null or not QuestLog.is_done(gate)):
		return false
	var rank := GangJobs.require_rank(job_id)
	if rank != &"" and not rank_at_least(rank):
		return false
	for prior: Variant in GangJobs.require_jobs(job_id):
		if job_times_done(StringName(prior)) <= 0:
			return false
	if GangJobs.is_bulk(job_id) and bulk_push() == BulkOrder.PUSH_WALK:
		return false
	var status := job_status(job_id)
	if status == JOB_NONE:
		return true
	if status != JOB_DONE and status != JOB_FAILED:
		return false
	if not GangJobs.repeatable(job_id):
		return false
	return GameState.day >= _ready_day_of(job_id)


## Jobs this contact can hand out right now.
func available_jobs(contact: StringName) -> Array:
	var out: Array = []
	if not contact_unlocked(contact):
		return out
	for job: Variant in ContactCatalog.jobs(contact):
		if job_available(StringName(job)):
			out.append(StringName(job))
	return out


## Jobs from this contact that are already taken, ready or not.
func open_jobs(contact: StringName) -> Array:
	var out: Array = []
	for job: Variant in ContactCatalog.jobs(contact):
		var status := job_status(StringName(job))
		if status == JOB_ACTIVE or status == JOB_READY:
			out.append(StringName(job))
	return out


## Every taken job, for the HUD tracker and the Quests tab.
func active_jobs() -> Array:
	var out: Array = []
	for job: Variant in GangJobs.job_ids():
		var status := job_status(StringName(job))
		if status == JOB_ACTIVE or status == JOB_READY:
			out.append(StringName(job))
	return out


## A bulk order ([method GangJobs.is_bulk]) only starts through
## [method server_bulk_start], which agrees its [param terms].
func start_job(job_id: StringName, player: Player = null, terms: Dictionary = {}) -> bool:
	if not NetUtil.is_server(self) or not job_available(job_id):
		return false
	if GangJobs.is_bulk(job_id) and terms.is_empty():
		return false
	var entry: Dictionary = _jobs.get(String(job_id), {})
	_jobs[String(job_id)] = {
		"state": String(JOB_ACTIVE),
		"progress": {},
		"times": int(entry.get("times", 0)),
		"ready_day": 0,
	}
	if not terms.is_empty():
		_jobs[String(job_id)]["terms"] = terms.duplicate()
	_keep_guard += 1
	_grant(GangJobs.supply(job_id), player)
	_keep_guard -= 1
	_seed_search(job_id, player)
	_notify()
	_push_state()
	return true


func finish_job(job_id: StringName, player: Player) -> bool:
	if not NetUtil.is_server(self) or job_status(job_id) != JOB_READY:
		return false
	_keep_guard += 1
	var paid := _take_costs(GangJobs.turn_in(job_id), player)
	_keep_guard -= 1
	if not paid:
		return false
	var entry: Dictionary = _jobs.get(String(job_id), {})
	_jobs[String(job_id)] = {
		"state": String(JOB_DONE),
		"progress": {},
		"times": int(entry.get("times", 0)) + 1,
		"ready_day": GameState.day + GangJobs.roll_cooldown(job_id),
	}
	_grant(GangJobs.grants(job_id), player)
	_notify()
	_push_state()
	if QuestLog != null:
		QuestLog.announce_milestone("MISSION COMPLETE", GangJobs.title(job_id))
	add_respect(GangJobs.gang_of(job_id), GangJobs.respect(job_id))
	return true


## Jobs are never burned. Dying to cops or a rival, and dumping product mid
## job, both leave the work open exactly where the player left it.
func take_keep_item(player: Player, item: StringName, count: int) -> bool:
	if player == null or player.inventory == null or count <= 0:
		return false
	_keep_guard += 1
	var ok := player.inventory.remove(item, count)
	_keep_guard -= 1
	return ok


## No work on the table and nothing already in their hands.
func contact_quiet(contact: StringName) -> bool:
	return available_jobs(contact).is_empty() and open_jobs(contact).is_empty()


## Pulls granted bricks / packs out of the bag when the player walks a
## matching dropoff. Called by [GangZone].
func try_zone_delivery(player: Player, zone_id: StringName) -> void:
	if not NetUtil.is_server(self) or player == null or player.inventory == null:
		return
	if zone_id == &"":
		return
	for job: Variant in active_jobs():
		var job_id := StringName(job)
		var progress := _progress_of(job_id)
		for spec: Dictionary in GangJobs.objectives(job_id):
			if StringName(spec.get("kind", &"")) != &"deliver_item":
				continue
			var want_zone := StringName(spec.get("zone", &""))
			if want_zone != &"" and want_zone != zone_id:
				continue
			var item := StringName(spec.get("item", &""))
			if item == &"":
				continue
			var handler := GangObjectives.handler_for(spec)
			if handler == null:
				continue
			var key := String(spec.get("id", &""))
			var need := handler.target(spec) - int(progress.get(key, 0))
			var take := mini(need, player.inventory.count_of(item))
			if take <= 0:
				continue
			_keep_guard += 1
			var taken := player.inventory.remove(item, take)
			_keep_guard -= 1
			if not taken:
				continue
			report(&"item_delivered", {
				"zone": zone_id,
				"item": item,
				"count": take,
			})


## Objective rows for one job: `{ id, text, done }`.
func job_rows(job_id: StringName) -> Array:
	if GangJobs.is_bulk(job_id):
		return _bulk_rows(job_id)
	var out: Array = []
	var progress := _progress_of(job_id)
	for spec: Dictionary in GangJobs.objectives(job_id):
		var handler := GangObjectives.handler_for(spec)
		if handler == null:
			continue
		var id := StringName(spec.get("id", &""))
		var have := int(progress.get(String(id), 0))
		out.append({
			"id": id,
			"text": handler.text(spec, have),
			"done": handler.is_done(spec, have),
		})
	return out


## Yellow world / map pins for open job rows that set `waypoint` / `waypoints`.
## Each carries `quest`: its job id ([method QuestLog.is_tracked]).
func active_waypoints() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if QuestLog == null:
		return out
	var tree := get_tree()
	for job: Variant in active_jobs():
		var job_id := StringName(job)
		if job_status(job_id) != JOB_ACTIVE:
			continue
		if GangJobs.is_bulk(job_id):
			_append_bulk_pin(out, job_id, tree)
			continue
		var progress := _progress_of(job_id)
		for spec: Dictionary in GangJobs.objectives(job_id):
			var handler := GangObjectives.handler_for(spec)
			if handler == null:
				continue
			var have := int(progress.get(String(spec.get("id", &"")), 0))
			if handler.is_done(spec, have):
				continue
			var pin := String(spec.get("mark", "")).strip_edges()
			if pin.is_empty():
				pin = String(spec.get("text", ""))
			var first := out.size()
			QuestLog.append_spec_waypoints(out, spec, pin,
					StringName(spec.get("id", &"")), tree)
			for i in range(first, out.size()):
				out[i]["quest"] = job_id
	return out


## Taken jobs in the shape the quest tracker and the sheet already draw:
## `{ id, title, objectives: [{ id, text, done }] }`.
func tracker_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for job: Variant in active_jobs():
		var job_id := StringName(job)
		var rows := job_rows(job_id)
		if job_status(job_id) == JOB_READY:
			var contact := GangJobs.contact_of(job_id)
			rows.append({
				"id": &"report",
				"text": "Report back to %s" % ContactCatalog.display_name(contact),
				"done": false,
			})
		out.append({
			"id": job_id,
			"title": "%s — %s" % [
				GangCatalog.short_name(GangJobs.gang_of(job_id)),
				GangJobs.title(job_id),
			],
			"description": GangJobs.summary(job_id),
			"objectives": rows,
		})
	return out


## Server-only. The one funnel every objective kind listens on. True when the
## event moved a taken job's objective ([GangZone] retires a car that counted).
func report(event: StringName, data: Dictionary) -> bool:
	if not NetUtil.is_server(self) or event == &"":
		return false
	reported.emit(event, data)
	var touched := false
	for job: Variant in active_jobs():
		var job_id := StringName(job)
		var progress := _progress_of(job_id)
		var moved := false
		for spec: Dictionary in GangJobs.objectives(job_id):
			var handler := GangObjectives.handler_for(spec)
			if handler == null:
				continue
			var key := String(spec.get("id", &""))
			var have := int(progress.get(key, 0))
			var goal := handler.target(spec)
			if have >= goal:
				continue
			var delta := handler.on_event(spec, event, data)
			if delta <= 0:
				continue
			progress[key] = mini(goal, have + delta)
			moved = true
			if not handler.is_done(spec, have) and handler.is_done(spec, int(progress[key])):
				_announce_objective(StringName(key), handler.text(spec, int(progress[key])))
		if not moved:
			continue
		var entry: Dictionary = _jobs.get(String(job_id), {})
		entry["progress"] = progress
		_jobs[String(job_id)] = entry
		touched = true
		if _all_objectives_done(job_id):
			_toast_all("%s — done. Report back." % GangJobs.title(job_id), true)
	if touched:
		_notify()
		_push_state()
	return touched


# --------------------------------------------------------------------------
# Bulk orders (Bones, [BulkOrder])
# --------------------------------------------------------------------------

## Bones's ask today (any peer: seeded off the day).
func bulk_ask() -> int:
	return BulkOrder.roll_ask(GameState.day if GameState != null else 1)


## How today's push went, or [constant BulkOrder.PUSH_NONE] before one.
func bulk_push() -> StringName:
	var today := GameState.day if GameState != null else 1
	if int(_bulk_push.get("day", -1)) != today:
		return BulkOrder.PUSH_NONE
	return StringName(String(_bulk_push.get("push", "")))


## Jar counts he takes today: x = least, y = most.
func bulk_range() -> Vector2i:
	return BulkOrder.jar_range(bulk_ask(), bulk_push())


## [param jars] held inside [method bulk_range].
func bulk_clamp(jars: int) -> int:
	return BulkOrder.clamp_jars(jars, bulk_ask(), bulk_push())


## Per jar he pays today for an order of [param jars].
func bulk_quote(jars: int) -> int:
	return BulkOrder.price(bulk_clamp(jars), bulk_push())


## The taken order's `{ jars, price, due }`, or {} when there is none.
func bulk_terms(job_id: StringName = BulkOrder.JOB) -> Dictionary:
	if job_status(job_id) != JOB_ACTIVE:
		return {}
	var entry: Dictionary = _jobs.get(String(job_id), {})
	var terms: Variant = entry.get("terms", {})
	return (terms as Dictionary).duplicate() if typeof(terms) == TYPE_DICTIONARY else {}


func bulk_jars(job_id: StringName = BulkOrder.JOB) -> int:
	return int(bulk_terms(job_id).get("jars", 0))


## In-game hours to the deadline; 0 with no order.
func bulk_hours_left(job_id: StringName = BulkOrder.JOB) -> float:
	var terms := bulk_terms(job_id)
	if terms.is_empty() or GameState == null:
		return 0.0
	return maxf(0.0, (float(terms.get("due", 0.0)) - GameState.clock()) * 24.0)


## Server. The player pushes for a better price, once a day. Returns how it
## went ([method BulkOrder.roll_push]); a second push the same day returns
## the first one's answer and changes nothing.
func server_bulk_push(job_id: StringName = BulkOrder.JOB) -> StringName:
	if not NetUtil.is_server(self) or not GangJobs.is_bulk(job_id):
		return BulkOrder.PUSH_NONE
	var already := bulk_push()
	if already != BulkOrder.PUSH_NONE or not job_available(job_id):
		return already
	var today := GameState.day
	var result := BulkOrder.roll_push(today)
	_bulk_push = {"day": today, "push": String(result)}
	_notify()
	_push_state()
	return result


## Server. Shakes on [param jars] (held to today's range) at today's price,
## due at the end of the next in-game day.
func server_bulk_start(player: Player, jars: int,
		job_id: StringName = BulkOrder.JOB) -> bool:
	if not NetUtil.is_server(self) or not GangJobs.is_bulk(job_id) or not job_available(job_id):
		return false
	jars = bulk_clamp(jars)
	var terms := {
		"jars": jars,
		"price": bulk_quote(jars),
		"due": BulkOrder.due_at(GameState.clock()),
	}
	return start_job(job_id, player, terms)


## Server. [param player] hands the whole count over and is paid for every
## jar. Short of the count, nothing moves (the street buyers' rule).
func server_bulk_hand_in(player: Player, job_id: StringName = BulkOrder.JOB) -> bool:
	if not NetUtil.is_server(self) or player == null or player.inventory == null:
		return false
	var terms := bulk_terms(job_id)
	var jars := int(terms.get("jars", 0))
	if jars <= 0 or player.inventory.count_of(BulkOrder.JAR_ITEM) < jars:
		return false
	_keep_guard += 1
	var taken := player.inventory.remove(BulkOrder.JAR_ITEM, jars)
	_keep_guard -= 1
	if not taken:
		return false
	var paid := jars * int(terms.get("price", 0))
	var entry: Dictionary = _jobs.get(String(job_id), {})
	_jobs[String(job_id)] = {
		"state": String(JOB_DONE),
		"progress": {},
		"times": int(entry.get("times", 0)) + 1,
		"ready_day": GameState.day + GangJobs.roll_cooldown(job_id),
	}
	GameState.add_money(paid, player)
	_notify()
	_push_state()
	if QuestLog != null:
		QuestLog.announce_milestone("MISSION COMPLETE", GangJobs.title(job_id))
	add_respect(GangJobs.gang_of(job_id), GangJobs.respect(job_id))
	return true


## Server. The deadline passed: the order is off and Bones sits out the
## job's cooldown. No respect is lost (gang work is never burned; a street
## buyer who gives up costs nothing either).
func _lapse_bulk(job_id: StringName) -> void:
	var entry: Dictionary = _jobs.get(String(job_id), {})
	_jobs[String(job_id)] = {
		"state": String(JOB_FAILED),
		"progress": {},
		"times": int(entry.get("times", 0)),
		"ready_day": GameState.day + GangJobs.roll_cooldown(job_id),
	}
	_toast_all("%s got tired of waiting. Order's off."
		% ContactCatalog.display_name(GangJobs.contact_of(job_id)), false)
	_notify()
	_push_state()


func _physics_process(delta: float) -> void:
	# The title-screen world runs offline as its own server: no household
	# ticks there (orders, spawns, polls) between sessions.
	if not Net.is_online():
		return
	_bulk_tick_left -= delta
	if _bulk_tick_left > 0.0:
		return
	_bulk_tick_left = 1.0
	_tick_bulk()


## Once a second: the host calls off orders past their deadline; every peer
## redraws the tracker when the hours left or the jars in the bag change.
func _tick_bulk() -> void:
	var shown := ""
	for job: Variant in GangJobs.job_ids():
		var job_id := StringName(job)
		if not GangJobs.is_bulk(job_id) or job_status(job_id) != JOB_ACTIVE:
			continue
		if NetUtil.is_server(self) and GameState != null \
				and GameState.clock() >= float(bulk_terms(job_id).get("due", 0.0)):
			_lapse_bulk(job_id)
			continue
		shown += "%s:%d:%d;" % [job_id, ceili(bulk_hours_left(job_id)), _local_jars()]  # NO_TRANSLATE
	if shown != _bulk_shown:
		_bulk_shown = shown
		_notify()


func _local_jars() -> int:
	var player := UIManager.local_player as Player if UIManager != null else null
	if player == null or player.inventory == null:
		return 0
	return player.inventory.count_of(BulkOrder.JAR_ITEM)


## Tracker rows of a taken bulk order: fill the jars (the local bag's count),
## then bring them to Bones with the hours left.
func _bulk_rows(job_id: StringName) -> Array:
	var out: Array = []
	var jars := bulk_jars(job_id)
	if jars <= 0:
		return out
	var held := mini(_local_jars(), jars)
	out.append({
		"id": &"jars",
		"text": "%s  %d/%d" % [Loc.plural("Fill %d jar at the packaging station",
			"Fill %d jars at the packaging station", jars) % jars, held, jars],
		"done": held >= jars,
		"key": &"interact",
	})
	out.append({
		"id": &"bones",
		"text": "Bring them to %s  ·  %dh left" % [
			ContactCatalog.display_name(GangJobs.contact_of(job_id)),
			ceili(bulk_hours_left(job_id))],
		"done": false,
		"key": &"interact",
	})
	return out


## The bulk order's one pin: the packaging station while the bag is short,
## then Bones with the hours left (like a street buyer's Complete Deal pin).
func _append_bulk_pin(out: Array[Dictionary], job_id: StringName, tree: SceneTree) -> void:
	var rows := _bulk_rows(job_id)
	var specs: Array = GangJobs.objectives(job_id)
	if rows.is_empty() or specs.size() < 2:
		return
	var short := not bool((rows[0] as Dictionary).get("done", false))
	var spec: Dictionary = specs[0] if short else specs[1]
	var label := "Station" if short else "%s  ·  %dh" % [
		ContactCatalog.display_name(GangJobs.contact_of(job_id)), ceili(bulk_hours_left(job_id))]
	var first := out.size()
	QuestLog.append_spec_waypoints(out, spec, label, StringName(spec.get("id", &"")), tree)
	for i in range(first, out.size()):
		out[i]["quest"] = job_id


# --------------------------------------------------------------------------
# Save
# --------------------------------------------------------------------------

func to_save_dict() -> Dictionary:
	return _serialize()


func from_save_dict(data: Dictionary) -> void:
	_respect.clear()
	_trend.clear()
	_trend_at.clear()
	_leads.clear()
	_met.clear()
	_jobs.clear()
	_bulk_push.clear()
	var respect_data: Variant = data.get("respect", {})
	# Saves before the points ladder hold 0-100%: same rank and fill on the new one.
	var old_scale := int(data.get("respect_scale", 1)) < GangCatalog.RESPECT_SCALE
	if typeof(respect_data) == TYPE_DICTIONARY:
		for key: Variant in (respect_data as Dictionary):
			var gang := StringName(str(key))
			if GangCatalog.has_gang(gang) and GangCatalog.tracks_respect(gang):
				var value := int((respect_data as Dictionary)[key])
				if old_scale:
					value = FamilyRanks.migrate_v1(value)
				_respect[String(gang)] = GangCatalog.clamp_respect(value)
	for id: Variant in data.get("leads", []):
		var contact := StringName(str(id))
		if ContactCatalog.has_contact(contact):
			_leads[String(contact)] = true
	for id: Variant in data.get("met", []):
		var contact := StringName(str(id))
		if ContactCatalog.has_contact(contact):
			_met[String(contact)] = true
	var jobs_data: Variant = data.get("jobs", {})
	if typeof(jobs_data) == TYPE_DICTIONARY:
		for key: Variant in (jobs_data as Dictionary):
			var job := StringName(str(key))
			if not GangJobs.has_job(job):
				continue
			var row: Variant = (jobs_data as Dictionary)[key]
			if typeof(row) != TYPE_DICTIONARY:
				continue
			# Unknown ids drop here: an old save's car job from Bones
			# (`kastel_dealer_wheels`, now his bulk order) is simply gone.
			_jobs[String(job)] = _clean_job_entry(job, row as Dictionary)
	var push_data: Variant = data.get("bulk_push", {})
	if typeof(push_data) == TYPE_DICTIONARY and not (push_data as Dictionary).is_empty():
		_bulk_push = {
			"day": int((push_data as Dictionary).get("day", 0)),
			"push": String((push_data as Dictionary).get("push", "")),
		}
	_notify()


# --------------------------------------------------------------------------
# Internals
# --------------------------------------------------------------------------

func _progress_of(job_id: StringName) -> Dictionary:
	var entry: Dictionary = _jobs.get(String(job_id), {})
	var progress: Variant = entry.get("progress", {})
	if typeof(progress) != TYPE_DICTIONARY:
		return {}
	return (progress as Dictionary).duplicate()


func _seed_search(job_id: StringName, player: Player) -> void:
	if player == null or player.inventory == null:
		return
	for spec: Dictionary in GangJobs.objectives(job_id):
		if StringName(spec.get("kind", &"")) != &"search":
			continue
		for raw: Variant in spec.get("items", []):
			var item := StringName(raw)
			if item != &"" and player.inventory.count_of(item) > 0:
				report(&"item_held", {"item": item})
				return


func _all_objectives_done(job_id: StringName) -> bool:
	var progress := _progress_of(job_id)
	var rows: Array = GangJobs.objectives(job_id)
	if rows.is_empty():
		return false
	for spec: Dictionary in rows:
		var handler := GangObjectives.handler_for(spec)
		if handler == null:
			continue
		if not handler.is_done(spec, int(progress.get(String(spec.get("id", &"")), 0))):
			return false
	return true


func _clean_job_entry(job_id: StringName, row: Dictionary) -> Dictionary:
	var progress: Dictionary = {}
	var raw: Variant = row.get("progress", {})
	if typeof(raw) == TYPE_DICTIONARY:
		var stored: Dictionary = raw
		for spec: Dictionary in GangJobs.objectives(job_id):
			var key := String(spec.get("id", &""))
			if stored.has(key):
				progress[key] = maxi(0, int(stored[key]))
	var state := String(row.get("state", String(JOB_ACTIVE)))
	if state != String(JOB_DONE) and state != String(JOB_FAILED):
		state = String(JOB_ACTIVE)
	var out := {
		"state": state,
		"progress": progress,
		"times": maxi(0, int(row.get("times", 0))),
		"ready_day": maxi(0, int(row.get("ready_day", 0))),
	}
	if GangJobs.is_bulk(job_id) and state == String(JOB_ACTIVE):
		var terms: Variant = row.get("terms", {})
		var jars := int((terms as Dictionary).get("jars", 0)) if typeof(terms) == TYPE_DICTIONARY else 0
		if jars <= 0:
			# A taken order with no terms has nothing to hand in: off the books.
			out["state"] = String(JOB_FAILED)
		else:
			out["terms"] = {
				"jars": jars,
				"price": maxi(0, int((terms as Dictionary).get("price", 0))),
				"due": float((terms as Dictionary).get("due", 0.0)),
			}
	return out


func _ready_day_of(job_id: StringName) -> int:
	var entry: Dictionary = _jobs.get(String(job_id), {})
	return maxi(0, int(entry.get("ready_day", 0)))


func _take_costs(costs: Array, player: Player) -> bool:
	if costs.is_empty():
		return true
	if player == null or player.inventory == null:
		return false
	for row: Dictionary in costs:
		var id := StringName(row.get("id", &""))
		var count := int(row.get("count", 0))
		if id == &"" or count <= 0:
			continue
		if player.inventory.count_of(id) < count:
			return false
	for row: Dictionary in costs:
		var id := StringName(row.get("id", &""))
		var count := int(row.get("count", 0))
		if id == &"" or count <= 0:
			continue
		if not player.inventory.remove(id, count):
			return false
	return true


func _grant(grants: Array, player: Player) -> void:
	if player == null or player.inventory == null or grants.is_empty():
		return
	var drop_at := player.global_position + Vector3.UP
	for row: Dictionary in grants:
		var id := StringName(row.get("id", &""))
		var count := int(row.get("count", 0))
		if id == &"" or count <= 0 or not ItemDB.has_item(id):
			continue
		WorldRuntime.give_or_drop(player, id, count, drop_at)


## Host: a respect move is still being gathered into one popup (the
## [constant TOAST_COALESCE] wait). [Unlocks] holds its cards until it goes.
func respect_toast_pending() -> bool:
	return _toast_left > 0.0 and not _toast_pending.is_empty()


func _queue_toast(gang: StringName, delta: int, before: int) -> void:
	var key := String(gang)
	if not _toast_pending.has(key):
		_toast_from[key] = before
	_toast_pending[key] = int(_toast_pending.get(key, 0)) + delta
	_toast_left = TOAST_COALESCE
	set_process(true)


func _process(delta: float) -> void:
	if _toast_left <= 0.0:
		set_process(false)
		return
	_toast_left -= delta
	if _toast_left > 0.0:
		return
	set_process(false)
	for key: Variant in _toast_pending:
		var gang := StringName(str(key))
		var moved := int(_toast_pending[key])
		if moved == 0:
			continue
		var before := int(_toast_from.get(key, respect(gang) - moved))
		_announce_respect(gang, before, respect(gang))
	_toast_pending.clear()
	_toast_from.clear()
	respect_toast_settled.emit()


## Tells every peer's HUD to play the respect popup (progress line included).
func _announce_respect(gang: StringName, before: int, after: int) -> void:
	if before == after:
		return
	respect_popup.emit(gang, before, after)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_respect_popup.rpc(String(gang), before, after)


@rpc("authority", "call_remote", "reliable")
func _rpc_respect_popup(gang_str: String, before: int, after: int) -> void:
	respect_popup.emit(StringName(gang_str), before, after)


func _announce_objective(id: StringName, text: String) -> void:
	var line := text.strip_edges()
	if line.is_empty():
		return
	objective_completed.emit(id, line)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_objective_done.rpc(String(id), line)


@rpc("authority", "call_remote", "reliable")
func _rpc_objective_done(id_str: String, text: String) -> void:
	objective_completed.emit(StringName(id_str), text)


func _toast_all(text: String, good: bool) -> void:
	_show_toast(text, good)
	if multiplayer.multiplayer_peer == null or not multiplayer.is_server():
		return
	_rpc_toast.rpc(text, good)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String, good: bool) -> void:
	_show_toast(text, good)


func _show_toast(text: String, good: bool) -> void:
	if UIManager == null:
		return
	if good:
		UIManager.toast(text, UIManager.ToastKind.GOOD)
	else:
		UIManager.toast(text, UIManager.ToastKind.WARN)


func _emit_rank(previous: StringName, current: StringName, silent: bool) -> void:
	if previous == current or current == &"":
		return
	if silent:
		return
	rank_changed.emit(current, previous)
	if previous == &"":
		return
	var up := FamilyRanks.rank_index(current) > FamilyRanks.rank_index(previous)
	if not up:
		var line := "Kastel Family — ranked %s." % FamilyRanks.label_of(current)
		_toast_all(line, false)


func _notify() -> void:
	gangs_changed.emit()


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1:
		return
	if multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc_id(peer_id, _serialize())


func _push_state() -> void:
	if not NetUtil.is_server(self):
		return
	if multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc(_serialize())


func _serialize() -> Dictionary:
	var leads: Array = []
	for key: Variant in _leads.keys():
		leads.append(String(key))
	leads.sort()
	var met: Array = []
	for key: Variant in _met.keys():
		met.append(String(key))
	met.sort()
	return {
		"respect": _respect.duplicate(true),
		"respect_scale": GangCatalog.RESPECT_SCALE,
		"trend": _trend.duplicate(true),
		"trend_at": _trend_at.duplicate(true),
		"leads": leads,
		"met": met,
		"jobs": _jobs.duplicate(true),
		"bulk_push": _bulk_push.duplicate(),
	}


@rpc("authority", "call_remote", "reliable")
func _apply_state(data: Dictionary) -> void:
	from_save_dict(data)
	var trend_data: Variant = data.get("trend", {})
	if typeof(trend_data) == TYPE_DICTIONARY:
		_trend = (trend_data as Dictionary).duplicate(true)
	var at_data: Variant = data.get("trend_at", {})
	if typeof(at_data) == TYPE_DICTIONARY:
		_trend_at = (at_data as Dictionary).duplicate(true)
	_notify()
