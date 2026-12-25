extends Node

## Autoload: Jobs
##
## Paid work from the phone's Jobs app, everyone's everyday income. The board
## is shared: it holds a few offers rolled from [JobsCatalog], and an offer
## somebody takes is gone for the rest. Jobs themselves are **per player**:
## each player runs at most one, so a crew can split up. Steps run in order
## and show through [QuestLog] (tracker rows, yellow pins, the OBJECTIVE
## COMPLETE banner) for the player doing them only.
##
## Most jobs open with a `talk` step: the host stands a [JobGiverNpc] on a
## `job_giver` socket (van jobs: on the `job_van_giver` socket by the van);
## talking to them hands over the job's items, parks the job van (jobs with
## `van`) on its `job_van` socket and moves on. Only the job's owner can take
## the brief. Templates with `talk: false` start on the work (pins up at
## once, items handed over on take); `giver.fixed` templates are briefed by a
## map-placed giver (Lenny in the black market for the Hitman Contract).
## Courier jobs are real boxes: `load` counts the boxes stowed in the van's
## cargo bay, `unload` takes a box set down inside the drop ring.
##
## Pickup, drop and unload steps spawn a [JobMarker] on the owner's machine.
## Objective steps count [signal Gangs.reported] events with the
## [GangObjectives] handlers; an event carrying `peer` only counts for that
## player's job (else the nearest player to its `at`, else the first match).
##
## Nothing pays while the work runs. Every job ends on a `payday` step
## ([method _add_payday], added on take and to older saves): back to whoever
## gave it, pinned like the brief, and only talking to them pays the whole
## job as **cash** into the worker's pocket (no Kastel respect) and counts it
## done. A giver who dies first is covered by a stand-in ([method _stand_in]).
## Dropping the job on that step leaves the money with the giver.
##
## **Crew jobs:** in a hosted session the phone asks "Start job as a crew or
## solo?" after the call. A crew job (`crew_mode`) stays filed under the
## taker's key and lists every other player who was on no job in `crew`
## (late joiners are added, players who leave are pruned). Every crewmate
## receives the job, counts towards it and can take the money; the pay is
## split evenly into the pockets of the crew still in the session, odd
## dollars to whoever took it ([method _finish]). A crewmate's cancel just
## leaves; the taker's drops it for everyone. Solo jobs are unchanged.
##
## Server-authoritative. Jobs are keyed by account id ([method key_of]) so they
## survive a reload; each client only receives its own job (or its crew's).
## Saved under the household's `"jobs"` key. Positions are stored as [x, y, z] for JSON.

signal jobs_changed

const Catalog := preload("res://scripts/jobs/jobs_catalog.gd")
## Van jobs finish once the van is back this close to its spot, nearly still.
const VAN_RETURN_RADIUS := 7.0
const VAN_RETURN_SPEED := 1.5
## Host: how far (flat metres) a client may stand from its marker's spot when
## its hand-in arrives: the marker's 3 m reach plus slack for the client's lag.
const MARKER_REACH := 4.5
## Top-up retry of a short board, and its cap while top-ups land nothing.
const RETRY_SECONDS := 5.0
const RETRY_MAX_SECONDS := 60.0
## One-time tip after the first finished job: pocket cash is not safe.
const BANK_TIP := &"bank_cash"
## The last step of every job: back to the giver for the money.
const PAYDAY := "payday"
## Jobs without a talk: their giver waits about this far beside the last drop.
const PAYDAY_BESIDE := 2.4
## The giver's reply that takes the money ("Got it" on the brief).
const PAYDAY_OPTION := "Take the money"
## Courier boxes ([method box_spots]): metres of clear ground between the van's
## side and the first row (the sliding door's path plus a walkway), behind
## the rear doors (they swing out), half a box, box pitch.
const BOX_DOOR_CLEAR := 1.1
const BOX_REAR_CLEAR := 1.3
const BOX_HALF := 0.3
const BOX_SPACING := 0.75
## Rows of box spots tried out from the sliding door, behind the rear doors and
## on the far side; the first [constant BOX_NEAR_ROWS] / [constant BOX_NEAR_BACK]
## are the usual layout, the rest only when those are blocked.
const BOX_DOOR_ROWS := 6
const BOX_NEAR_ROWS := 3
const BOX_BACK_ROWS := 4
const BOX_NEAR_BACK := 2
const BOX_FAR_ROWS := 3
## Where a worker stands to load: this far out of the side door or behind the
## rear doors ([method box_load_points]).
const BOX_LOAD_STAND := 0.6
## A box spot must be walkable from a load point: no wall across the
## [constant BOX_SIGHT_HEIGHTS] rays (knee and chest high) and, once the
## navmesh is baked, a walk at most this many times the straight line plus
## [constant BOX_WALK_SLACK] metres.
const BOX_SIGHT_HEIGHTS: Array[float] = [0.5, 1.2]
const BOX_WALK_DETOUR := 1.6
const BOX_WALK_SLACK := 2.0
## What a wall between a box and the van is: the level (1) and world props (16).
const BOX_SIGHT_MASK := 1 | 16
## Most a box's floor may sit above or below the van's (a kerb is fine, a
## wall top or a ditch is not), and metres kept clear of a traffic lane's edge.
const BOX_STEP := 0.45
const BOX_LANE_CLEAR := 0.5
## What a box spot must be clear of: the level (1), world props (16), cars (128).
const BOX_BLOCKERS := 1 | 16 | 128
## Crew hand-ins: crewmates within this many metres of the one at the marker
## chip in what that one is short of.
const CREW_HAND_IN_REACH := 15.0
## Seconds a finished step stays on the tracker, ticked, under the next one
## (it sits out the OBJECTIVE COMPLETE banner) before only the open step is left.
const STEP_TICK_SECONDS := 2.5
## Socket claims ([method _claims]): two players' jobs never stand their
## people (giver, mark, fare) or park their vans on one spot. A person keeps
## [constant STAND_CLEAR] from every other job's person and
## [constant VAN_STAND_CLEAR] from its van's middle; vans keep [constant VAN_CLEAR]
## between their middles. A claim more than [constant CLAIM_RISE] above or
## below is another floor.
const STAND_CLEAR := 1.6
const VAN_STAND_CLEAR := 3.2
const VAN_CLEAR := 5.0
const CLAIM_RISE := 2.5
## Every giver socket held: rings round the nearest ones (along the kerb
## first, then a step out toward the street), on the navmesh.
const BESIDE_RINGS: Array[float] = [2.4, 3.6, 4.8]
const BESIDE_SOCKETS := 3
## Every van socket held: parked in line on a socket's kerb, this far ahead
## or behind, on clear ground ([constant VAN_HALF] box, off traffic lanes).
const VAN_LINE := 7.5
const VAN_HALF := Vector3(1.1, 0.9, 2.9)
## The take is turned down (the offer stays) when nowhere round here is free.
const NO_ROOM := "Every spot round here is taken. Try another job."
## A failed job ([method _fail]): the toast line, and the short reason the red
## JOB FAILED card shows over the job's title. Box Parts out of lockpicks
## ([method _tick_picks]); a contract whose whole crew went down.
const PICKS_LINE := "That was your last pick. No picks, no parts, no pay."
const PICKS_REASON := "Out of lockpicks"
const HIT_DOWN_LINE := "You went down. The contract's off."
const HIT_DOWN_REASON := "You went down"
## Door Locksmith: two jobs' doors are always this far apart (twice a pick
## report's match radius, so one door's pick can never count for the other's
## pin), and a door another job holds says this to anyone off that job.
const DOOR_APART := ObjectiveDoorPick.MATCH_RADIUS * 2.0
const NOT_YOUR_DOOR := "Not your job"

var _offers: Array = []
## Server: account key -> job. Clients keep only their own in [member _mine].
var _jobs: Dictionary = {}
var _mine: Dictionary = {}
## Client: the local player took [member _mine] (false on a crewmate's copy).
var _lead := true
var _done := 0
var _earned := 0
var _next_uid := 1
var _refresh_left := 0.0
var _retry_left := 0.0
## Seconds between top-up rolls of a short board: [constant RETRY_SECONDS],
## doubling up to [constant RETRY_MAX_SECONDS] while a top-up adds nothing (on
## a map short of job sockets each pass of 20 failed rolls cost the host
## 13-30 ms every 5 s). Back to the base once a roll lands or an offer goes.
var _retry_wait := RETRY_SECONDS
## Board size after the last top-up; a smaller board since = an offer went.
var _board_after_fill := 0
var _markers: Node3D
## [method _marker_live]'s cached marker and the (uid, step) it stands for.
var _marker_ref: JobMarker
var _marker_at := Vector2i(-1, -1)
## Host-only live pieces per job key: {giver, van, boxes} (never saved).
var _live: Dictionary = {}
## A giver / van / boxes / mark that failed to spawn (spawner full, no free
## spot, full cargo bay) waits this long before the next try, doubling up to
## the max, instead of re-running its spot searches every frame.
const ENSURE_RETRY_MS := 500
const ENSURE_RETRY_MAX_MS := 4000
var _vans_leaving: Array = []
var _world_tick := 0.0
## Why the last courier box spot was turned down ([method box_spots]; smoke).
var box_spot_why := ""
## Host: flats a taken Door Locksmith job pins ([method flat_locked_out]):
## BuildingInterior instance id -> {apt: true}. Rebuilt after any job change.
var _lockout: Dictionary = {}
var _lockout_dirty := true
## Client: doors other players' locksmith jobs hold ([method door_held_by_other]).
var _held: Array = []
## Host: a loaded save still waits on [method _split_saved_doors].
var _split_pending := false
## Any peer: the local job and step last seen ([method _note_step]), and the
## step just finished that the tracker still shows ticked until the time.
var _seen_uid := 0
var _seen_step := -1
var _tick_index := -1
var _tick_until_ms := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_markers = Node3D.new()
	_markers.name = "Markers"
	add_child(_markers)
	jobs_changed.connect(_note_step)
	_hook.call_deferred()


func _hook() -> void:
	if Net != null and not Net.peer_ready.is_connected(_on_peer_ready):
		Net.peer_ready.connect(_on_peer_ready)
	if Net != null and not Net.session_ended.is_connected(_on_session_ended):
		Net.session_ended.connect(_on_session_ended)
	if SaveGame != null and SaveGame.has_signal("household_wiped") \
			and not SaveGame.household_wiped.is_connected(reset):
		SaveGame.household_wiped.connect(reset)
	if Gangs != null and not Gangs.reported.is_connected(_on_reported):
		Gangs.reported.connect(_on_reported)


func reset() -> void:
	for key: Variant in _live.keys():
		_clear_world(String(key))
	_offers.clear()
	_jobs.clear()
	_mine.clear()
	_held.clear()
	_split_pending = false
	_lead = true
	_done = 0
	_earned = 0
	_refresh_left = 0.0
	_changed()


# --------------------------------------------------------------------------
# Who
# --------------------------------------------------------------------------

## Stable key for a player's job: their account id (survives sessions).
func key_of(player: Player) -> String:
	if player == null:
		return ""
	var id := SaveGame.account_id_for(player.peer_id) if SaveGame != null else ""
	return id if not id.is_empty() else "peer:%d" % player.peer_id


func _key_of_peer(peer: int) -> String:
	var id := SaveGame.account_id_for(peer) if SaveGame != null else ""
	return id if not id.is_empty() else "peer:%d" % peer


func _local_key() -> String:
	var player := UIManager.local_player as Player if UIManager != null else null
	return key_of(player) if player != null else _key_of_peer(NetUtil.SERVER_ID)


## The key [param member]'s job is filed under: their own, else the crew job
## that lists them, else [param member] itself (no job under it).
func _job_key(member: String) -> String:
	if member.is_empty() or _jobs.has(member):
		return member
	for key: Variant in _jobs:
		if ((_jobs[key] as Dictionary).get("crew", []) as Array).has(member):
			return String(key)
	return member


## The key of the job [param player] works on (their own or their crew's).
func job_key_for(player: Player) -> String:
	return _job_key(key_of(player))


## Every account on the job under [param key]: the taker first, then the crew.
func _members(key: String) -> Array[String]:
	var out: Array[String] = [key]
	for raw: Variant in (_jobs.get(key, {}) as Dictionary).get("crew", []):
		if not out.has(String(raw)):
			out.append(String(raw))
	return out


## The connected players on the job under [param key] (taker first).
func _crew_players(key: String) -> Array[Player]:
	var out: Array[Player] = []
	for member: String in _members(key):
		var player := player_of(member)
		if player != null:
			out.append(player)
	return out


## Who stands for the job under [param key] in the world: the taker while
## they are here, else the first crewmate who is. Null when nobody is.
func _worker(key: String) -> Player:
	var crew := _crew_players(key)
	return crew[0] if not crew.is_empty() else null


## The local player's job is a crew job.
func is_crew_job() -> bool:
	return bool(active().get("crew_mode", false))


## The local player took their job (false for a crewmate pulled in on one).
func leads_job() -> bool:
	if not NetUtil.is_server(self):
		return _lead and not _mine.is_empty()
	return _jobs.has(_local_key())


## The connected player a job key belongs to, or null.
func player_of(key: String) -> Player:
	if key.is_empty() or not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and is_instance_valid(player) and key_of(player) == key:
			return player
	return null


# --------------------------------------------------------------------------
# Queries (the local player's job unless a key is given)
# --------------------------------------------------------------------------

func offers() -> Array:
	return _offers


func active() -> Dictionary:
	return _jobs.get(_job_key(_local_key()), {}) if NetUtil.is_server(self) else _mine


func job_of(key: String) -> Dictionary:
	return _jobs.get(key, {})


func job_for(player: Player) -> Dictionary:
	return job_of(job_key_for(player))


func has_active() -> bool:
	return not active().is_empty()


## Server: anybody on a job (story conditions).
func any_active() -> bool:
	return not _jobs.is_empty() if NetUtil.is_server(self) else not _mine.is_empty()


func jobs_done() -> int:
	return _done


func total_earned() -> int:
	return _earned


func current_step() -> Dictionary:
	return _step_of(active())


## True while [param player]'s job waits on its giver for the money (host).
func is_payday(player: Player) -> bool:
	return String(_step_of(job_for(player)).get("kind", "")) == PAYDAY


static func _step_of(job: Dictionary) -> Dictionary:
	if job.is_empty():
		return {}
	var steps: Array = job.get("steps", [])
	var index := int(job.get("step", 0))
	return steps[index] if index >= 0 and index < steps.size() else {}


## "Deliver a parcel  1/3" for the row the player is on.
func step_text(step: Dictionary, have: int) -> String:
	var text := String(step.get("text", "Job step"))
	var goal := maxi(1, int(step.get("count", 1)))
	var kind := String(step.get("kind", ""))
	if (kind == "objective" or kind == "load" or kind == "collect") and goal > 1:
		return "%s  %d/%d" % [text, mini(have, goal), goal]
	return text


## [QuestLog] tracker rows for the local player's job: every step, done ones
## ticked (the Quests tab lists them all). The entry is `stepwise`: the HUD
## tracker draws only the open step, plus the one just finished (`fresh`) for
## [constant STEP_TICK_SECONDS] so it ticks off before it goes.
func tracker_entries() -> Array[Dictionary]:
	var job := active()
	if job.is_empty():
		return []
	_note_step()
	return entries_of(job)


## The tracker entry for [param job] (any copy of it: the host's, or the
## `mine` a client receives). Smoke and [method tracker_entries].
func entries_of(job: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var rows: Array = []
	var index := int(job.get("step", 0))
	var steps: Array = job.get("steps", [])
	var fresh := _tick_index if int(job.get("uid", 0)) == _seen_uid \
			and Time.get_ticks_msec() < _tick_until_ms else -1
	for i in steps.size():
		var step: Dictionary = steps[i]
		var have := int(job.get("have", 0)) if i == index else (int(step.get("count", 1)) if i < index else 0)
		rows.append({
			"id": StringName("job_%d_%d" % [int(job.get("uid", 0)), i]),
			"text": step_text(step, have),
			# A gear step a gun already on the crew covers ([method _sync_gear_met])
			# shows ticked before its turn comes.
			"done": i < index or (i > index and bool(step.get("met", false))),
			"fresh": i == fresh and i < index,
			"optional": false,
			"key": String(step.get("key", "")),
		})
	out.append({
		"id": &"job",
		"title": "%s  ·  %s" % [String(job.get("title", "Job")),
			GameState.format_money(int(job.get("pay", 0)))],
		"description": String(job.get("summary", "")),
		"objectives": rows,
		"stepwise": true,
	})
	return out


## Any peer: notices the local job moving on a step (host: its own or crew
## job; client: [member _mine]) and keeps the step it left ticked on the
## tracker for [constant STEP_TICK_SECONDS], then refreshes the tracker.
## Runs on [signal jobs_changed] and before building tracker rows (whichever
## comes first); idempotent.
func _note_step() -> void:
	var job := active()
	var uid := int(job.get("uid", 0))
	var index := int(job.get("step", 0)) if not job.is_empty() else -1
	if uid != _seen_uid:
		_tick_index = -1
	elif index > _seen_step and _seen_step >= 0:
		_tick_index = index - 1
		_tick_until_ms = Time.get_ticks_msec() + int(STEP_TICK_SECONDS * 1000.0)
		if is_inside_tree():
			get_tree().create_timer(STEP_TICK_SECONDS + 0.05).timeout.connect(_on_tick_over)
	_seen_uid = uid
	_seen_step = index


func _on_tick_over() -> void:
	if Time.get_ticks_msec() >= _tick_until_ms and QuestLog != null:
		QuestLog.quests_changed.emit()


## Pins for the local player's job. Steps with `show_van` (and every load
## step) also pin the job van wherever it is parked now, until the player
## is sitting in it. Hit steps pin the target wherever they walk; talk,
## payday and gear steps pin the person ([method step_person]) where they
## stand now.
func active_waypoints() -> Array[Dictionary]:
	return waypoints_for(active())


## [method active_waypoints] for [param job] as this peer holds it (a
## client's own copy of its job included).
func waypoints_for(job: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var step := _step_of(job)
	if step.is_empty():
		return out
	var label := String(step.get("mark", step.get("text", "Job")))
	var id := StringName("job_%d" % int(job.get("uid", 0)))
	if bool(step.get("show_van", false)):
		var van := job_van(job)
		if van != null and not _seated_in(van):
			var van_label := String(Catalog.template(StringName(String(job.get("template", "")))) \
				.get("van_label", "Job van"))
			out.append({"id": StringName("%s_van" % id), "label": van_label,
				"world": WorldWaypointLayer.anchor_of(van), "color": QuestLog.WAYPOINT_YELLOW})
	var kind := String(step.get("kind", ""))
	if kind == TaxiShift.PICKUP:
		# On the fare once they stand at the kerb, else on the stop.
		var fare := TaxiShift.fare_of(job, get_tree())
		if fare != null and not fare.is_dead() and not fare.is_seated() and not fare.is_leaving():
			out.append({"id": id, "label": label, "world": WorldWaypointLayer.anchor_of(fare),
				"color": QuestLog.WAYPOINT_YELLOW})
			return out
	if kind == "hit":
		var mark := hit_target(job)
		if mark != null and not mark.is_dead():
			out.append({"id": id, "label": label, "world": WorldWaypointLayer.anchor_of(mark),
				"color": QuestLog.WAYPOINT_YELLOW})
		return out
	if kind == "objective" and (step.get("spec", {}) as Dictionary).has("doors"):
		# Doors are stored by doorway point: the middle of the shut panel.
		for raw: Variant in (step["spec"] as Dictionary)["doors"]:
			var door := _vec(raw)
			if not door_done(job, door):
				out.append({"id": id, "label": label, "world": door,
					"color": QuestLog.WAYPOINT_YELLOW})
		return out
	if step.has("at"):
		# On the giver for a talk or the pay (where they stand now, not the
		# socket they were sent to), on the van to load it, waist height over
		# a drop ring or parking spot.
		var at := _vec(step["at"])
		var person := step_person(job, step)
		var stairs := _sewer_stairs(_live_spot(job, step, at, person))
		if stairs != Vector3.ZERO:
			# Down in the sewers: the stairs first, the spot once below.
			out.append({"id": id, "label": "Sewers", "world": stairs, "color": QuestLog.WAYPOINT_YELLOW})
			return out
		var van := job_van(job) if kind == "load" else null
		if van != null:
			at = WorldWaypointLayer.anchor_of(van)
		elif person != null:
			at = WorldWaypointLayer.anchor_of(person)
		elif kind == "talk" or kind == PAYDAY:
			# Nobody in this world yet (not spawned, out of a client's range):
			# where they will stand, beside the yard drop for a `beside` payday.
			at = WorldWaypointLayer.anchor_person(_giver_spot(step)["at"] as Vector3)
		elif kind == "gear" or kind == TaxiShift.PICKUP:
			at = WorldWaypointLayer.anchor_person(at)
		else:
			at = WorldWaypointLayer.anchor_spot(at)
		out.append({"id": id, "label": label, "world": at, "color": QuestLog.WAYPOINT_YELLOW})
	else:
		QuestLog.append_spec_waypoints(out, step.get("spec", {}), label, id, get_tree())
	return out


## The `underpass` stairs pin while [param at] is really inside a sewer
## chunk ([method SewerChunk.holds]) and the local player is still up top,
## else Vector3.ZERO (QuestLog hides that pin once the player is below). A
## low street (Brookhatten's south streets at -3 / -4 m) is not the sewers.
func _sewer_stairs(at: Vector3) -> Vector3:
	if QuestLog == null or not SewerChunk.holds(at, get_tree()):
		return Vector3.ZERO
	return QuestLog.waypoint_position(&"underpass", get_tree())


## Where [param step]'s target really stands now, for the sewer test: the
## giver or vendor standing for a talk / payday / gear ([param person], from
## [method step_person]; else where the giver will stand), the job van for a
## load, else the step's own spot [param at] (a drop socket, the van's
## parking spot to return it to).
func _live_spot(job: Dictionary, step: Dictionary, at: Vector3, person: Npc = null) -> Vector3:
	var kind := String(step.get("kind", ""))
	if person != null:
		return person.global_position
	if kind == "talk" or kind == PAYDAY:
		return _giver_spot(step)["at"] as Vector3
	if kind == "load":
		var van := job_van(job)
		if van != null and van.is_inside_tree():
			return van.global_position
	return at


## The person [param step] of [param job] is pinned on, as this peer sees
## them now: the placed broker for a `fixed` talk / payday, the template's
## `shop` vendor nearest the spot for a gear step, else the job's own
## spawned giver. Spawned givers carry their job's `job_uid` and `job_step`
## in the spawn payload ([method JobGiverNpc.apply_spawn_extra]), so a client
## finds the same body the host stood there, wherever it has walked (pushed,
## scared off, a `beside` payday off its drop), and never the brief's giver
## of the same job still walking off. Null while nobody stands in this world
## (not spawned yet, out of a client's range, dead).
func step_person(job: Dictionary, step: Dictionary) -> Npc:
	if not is_inside_tree() or job.is_empty():
		return null
	var kind := String(step.get("kind", ""))
	var template := StringName(String(job.get("template", "")))
	if kind == "gear":
		var shop := StringName(String(Catalog.template(template).get("shop", "")))
		return _nearest_npc(_vec(step.get("at", [])), func(npc: Npc) -> bool:
			return shop != &"" and npc.archetype == shop)
	if kind != "talk" and kind != PAYDAY:
		return null
	if bool(step.get("fixed", false)):
		var placed := fixed_giver(template)
		return placed if placed != null and placed.is_inside_tree() and not placed.is_dead() else null
	var uid := int(job.get("uid", 0))
	if uid <= 0:
		return null
	var index := (job.get("steps", []) as Array).find(step)
	return _nearest_npc(_giver_spot(step)["at"] as Vector3, func(npc: Npc) -> bool:
		var giver := npc as JobGiverNpc
		return giver != null and giver.serves == &"" and int(giver.get_meta(&"job_uid", 0)) == uid \
			and int(giver.get_meta(&"job_step", index)) == index and giver.can_talk())


## The living [Npc] nearest [param at] that [param wanted] accepts, or null.
func _nearest_npc(at: Vector3, wanted: Callable) -> Npc:
	var best: Npc = null
	var best_d := INF
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc == null or not is_instance_valid(npc) or not npc.is_inside_tree() or npc.is_dead() \
				or not bool(wanted.call(npc)):
			continue
		var d := npc.global_position.distance_squared_to(at)
		if d < best_d:
			best_d = d
			best = npc
	return best


## True while the local player is sitting in [param van].
func _seated_in(van: Vehicle) -> bool:
	var player := UIManager.local_player as Player if UIManager != null else null
	return player != null and van.is_occupant(player.peer_id)


## The job's van in this world (found by name on clients), or null.
func job_van(job: Dictionary) -> Vehicle:
	var wanted := String(job.get("van_name", ""))
	if wanted.is_empty() or not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		if String(node.name) == wanted and is_instance_valid(node):
			return node as Vehicle
	return null


# --------------------------------------------------------------------------
# Board (requests)
# --------------------------------------------------------------------------

## [param crew]: the job is mirrored to every player on no job (the phone's
## "Crew" answer); false is a solo job.
func request_take(uid: int, crew: bool = false) -> void:
	if NetUtil.is_server(self):
		var player := UIManager.local_player as Player
		_toast_why(server_take(uid, player, crew), player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_take.rpc_id(NetUtil.SERVER_ID, uid, crew)


func request_cancel() -> void:
	if NetUtil.is_server(self):
		server_cancel(UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_cancel.rpc_id(NetUtil.SERVER_ID)


# (request_refresh / _rpc_refresh are gone: no caller, and the RPC let any
# client reroll everyone's board. Tools call server_refresh.)
@rpc("any_peer", "call_remote", "reliable")
func _rpc_take(uid: int, crew: bool) -> void:
	if NetUtil.is_server(self):
		var player := NetUtil.sender_player(self)
		_toast_why(server_take(uid, player, crew), player)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_cancel() -> void:
	if NetUtil.is_server(self):
		server_cancel(NetUtil.sender_player(self))


## "" when [param player] is now on the job. Null means the host's player.
## [param crew] makes it a crew job ([method _gather_crew]).
func server_take(uid: int, player: Player = null, crew: bool = false) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	if player == null:
		player = UIManager.local_player as Player
	var key := key_of(player) if player != null else _local_key()
	if _jobs.has(_job_key(key)):
		return "Finish or drop the job you're on first."
	for i in _offers.size():
		var offer: Dictionary = _offers[i]
		if int(offer.get("uid", 0)) != uid:
			continue
		var job := offer.duplicate(true)
		job["step"] = 0
		job["have"] = 0
		# Door Locksmith: never a door another running job still has to pick.
		if not _split_doors(job, held_doors(key)):
			return NO_ROOM
		# Nearest free spots: never on another running job's giver, mark or van.
		if player != null and not _move_giver_near(job, player.global_position, key):
			return NO_ROOM
		_offers.remove_at(i)
		_follow_drop_sockets(job)
		_add_payday(job, player.global_position if player != null else Vector3.ZERO)
		if crew:
			job["crew_mode"] = true
			job["crew"] = _gather_crew(key, player, String(job.get("title", "Job")))
		_jobs[key] = job
		_toast_one_player(player, "Job taken: %s." % String(job.get("title", "Job")), true)
		# No giver to meet: the job's kit goes straight into the pockets.
		if player != null:
			_hand_over(player, job.get("gives", []))
		_sync_gear_met(key)
		_changed()
		return ""
	return "That job's gone. Refresh the board."


## A crewmate's cancel just takes them off the job; the taker's drops it
## for the whole crew.
func server_cancel(player: Player = null) -> void:
	if not NetUtil.is_server(self):
		return
	if player == null:
		player = UIManager.local_player as Player
	var own := key_of(player) if player != null else _local_key()
	var key := _job_key(own)
	if not _jobs.has(key):
		return
	var job: Dictionary = _jobs[key]
	var title := String(job.get("title", "Job"))
	if key != own:
		(job.get("crew", []) as Array).erase(own)
		_toast_one_player(player, "You're off the job: %s." % title, false)
		var who := player.display_name if player != null else "Somebody"
		_toast_key(key, "%s bailed on the job." % who, false)
		_changed()
		return
	var step := _step_of(job)
	var crew := _crew_players(key)
	_jobs.erase(key)
	_clear_world(key)
	if String(step.get("kind", "")) == PAYDAY:
		# Walked away from the money: the giver keeps it.
		_toast_players(crew, "Dropped the job: %s. %s keeps your %s." % [title, String(step.get("name", "They")),
			GameState.format_money(_owed(job))], false)
	else:
		_toast_players(crew, "Dropped the job: %s." % title, false)
	_changed()


## Host: the job [param taker] (key [param key]) just took as a crew job
## pulls in every other player on no job; returns their keys. Each hears
## who roped them in.
func _gather_crew(key: String, taker: Player, title: String) -> Array:
	var crew: Array = []
	var boss := taker.display_name if taker != null else "The crew"
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not is_instance_valid(player) or player == taker:
			continue
		var member := key_of(player)
		if member == key or crew.has(member) or _jobs.has(_job_key(member)):
			continue
		crew.append(member)
		_toast_one(player.peer_id, "%s roped you into a job: %s. Check your phone." % [boss, title], true)
	return crew


## Host: [param member] (a late joiner on no job) joins the first crew job
## running. False when there is none or they already work one. [param peer]
## hears about it (their player may not be spawned yet).
func server_join_crew(member: String, peer: int = 0) -> bool:
	if not NetUtil.is_server(self) or member.is_empty() or _jobs.has(_job_key(member)):
		return false
	for key: Variant in _jobs:
		var job: Dictionary = _jobs[key]
		if not bool(job.get("crew_mode", false)):
			continue
		var crew: Array = job.get("crew", [])
		crew.append(member)
		job["crew"] = crew
		var player := player_of(member)
		if peer <= 0 and player != null:
			peer = player.peer_id
		if peer > 0:
			_toast_one(peer, "Your crew is on a job: %s. Check your phone." % String(job.get("title", "Job")), true)
		_changed()
		return true
	return false


## Host: crewmates with no player and no connection drop off their crew job
## (left the session, or stale save data). The host is always kept.
func _prune_crews() -> void:
	var host := _key_of_peer(NetUtil.SERVER_ID)
	var connected: Array[String] = []
	if multiplayer.multiplayer_peer != null:
		for peer: int in multiplayer.get_peers():
			connected.append(_key_of_peer(peer))
	var pruned := false
	for job: Variant in _jobs.values():
		var crew: Array = (job as Dictionary).get("crew", [])
		for i in range(crew.size() - 1, -1, -1):
			var member := String(crew[i])
			if member == host or connected.has(member) or player_of(member) != null:
				continue
			crew.remove_at(i)
			pruned = true
	if pruned:
		_changed()


func server_refresh() -> void:
	if not NetUtil.is_server(self):
		return
	_offers.clear()
	_fill_board()
	_changed()


# --------------------------------------------------------------------------
# Progress (server)
# --------------------------------------------------------------------------

func _on_reported(event: StringName, data: Dictionary) -> void:
	if not NetUtil.is_server(self) or _jobs.is_empty():
		return
	if event == &"door_picked":
		_on_door_picked(data)
		return
	var matches: Array[String] = []
	for key: Variant in _jobs:
		if _worth(String(key), event, data) > 0:
			matches.append(String(key))
	if matches.is_empty():
		return
	var key := matches[0]
	var peer := int(data.get("peer", 0))
	if peer > 0:
		key = _job_key(_key_of_peer(peer))
		if not matches.has(key):
			return
	elif data.has("at") and matches.size() > 1:
		key = _nearest_key(matches, data["at"] as Vector3)
	_credit(key, _worth(key, event, data))


## A locksmith's door: counts once, for the picker's own job (their crew's)
## when it pinned that door, and its pin goes away. A pick never counts on
## someone else's job (nobody off the job may pick its doors anyway,
## [method door_held_by_other]); a report without a picker goes to the job
## that pinned the door.
func _on_door_picked(data: Dictionary) -> void:
	var keys: Array = _jobs.keys()
	var peer := int(data.get("peer", 0))
	if peer > 0:
		var picker := _job_key(_key_of_peer(peer))
		keys = [picker] if _jobs.has(picker) else []
	for raw: Variant in keys:
		var key := String(raw)
		var job := job_of(key)
		var spec: Dictionary = _step_of(job).get("spec", {})
		if StringName(spec.get("kind", &"")) != &"door_pick":
			continue
		for door: Variant in spec.get("doors", []):
			if not ObjectiveDoorPick.matches(_vec(door), data) or door_done(job, _vec(door)):
				continue
			var done: Array = job.get("doors_done", [])
			done.append(door)
			job["doors_done"] = done
			_credit(key, 1)
			return


## True once the locksmith job has picked the door at [param at].
func door_done(job: Dictionary, at: Vector3) -> bool:
	for raw: Variant in job.get("doors_done", []):
		if _vec(raw).distance_to(at) <= ObjectiveDoorPick.MATCH_RADIUS:
			return true
	return false


func _worth(key: String, event: StringName, data: Dictionary) -> int:
	var step := _step_of(job_of(key))
	if step.is_empty() or String(step.get("kind", "")) != "objective":
		return 0
	var spec: Dictionary = step.get("spec", {})
	var handler := GangObjectives.handler_for(spec)
	return handler.on_event(spec, event, data) if handler != null else 0


func _nearest_key(keys: Array[String], at: Vector3) -> String:
	var best := keys[0]
	var best_d := INF
	for key: String in keys:
		for player: Player in _crew_players(key):
			var d := player.global_position.distance_squared_to(at)
			if d < best_d:
				best_d = d
				best = key
	return best


func _credit(key: String, delta: int) -> void:
	if delta <= 0:
		return
	var job := job_of(key)
	var step := _step_of(job)
	job["have"] = int(job.get("have", 0)) + delta
	if int(job["have"]) >= maxi(1, int(step.get("count", 1))):
		_advance(key)
	else:
		_changed()


func marker_prompt(uid: int, step_index: int, player: Player) -> String:
	var step := _marker_step(uid, step_index, player)
	if step.is_empty():
		return "Not your job"
	var item := StringName(step.get("item", &""))
	var count := maxi(1, int(step.get("count", 1)))
	var what := "%d %s" % [count, ItemDB.display_name(item)] if count > 1 else ItemDB.display_name(item)
	if String(step.get("kind", "")) == "pickup":
		return "Pick up %s" % what
	if String(step.get("kind", "")) == "unload":
		return "Set a box down here" if held_job_box(player) != null else "Bring a box from the van"
	if player != null and _pool_count(job_key_for(player), player, item) < count:
		return "Bring %s" % what
	return "Hand over %s" % what


func server_use_marker(uid: int, step_index: int, player: Player) -> void:
	if not NetUtil.is_server(self) or player == null or player.inventory == null:
		return
	var step := _marker_step(uid, step_index, player)
	if step.is_empty():
		return
	var key := job_key_for(player)
	var item := StringName(step.get("item", &""))
	var count := maxi(1, int(step.get("count", 1)))
	if String(step.get("kind", "")) == "unload":
		# E on the drop ring with a box in the hands sets it down there: the
		# same delivery as one thrown or set down inside it ([method _tick_unload]).
		var box := held_job_box(player)
		var boxes: Array = _piece(key, "boxes")
		if box == null or not boxes.has(box):
			_toast_one(player.peer_id, "Bring a box from the van.", false)
			return
		player.carry.take_holding()
		boxes.erase(box)
		box.queue_free()
		_advance(key)
		return
	if String(step.get("kind", "")) == "pickup":
		var left := player.inventory.add(item, count)
		if left >= count:
			_toast_one(player.peer_id, "No room in your pockets.", false)
			return
		if left > 0:
			player.inventory.remove(item, count - left)
			_toast_one(player.peer_id, "No room in your pockets.", false)
			return
		_advance(key)
		return
	if _pool_count(key, player, item) < count:
		_toast_one(player.peer_id, "You need %d %s." % [count, ItemDB.display_name(item)], false)
		return
	# The one at the marker hands over first (what is in their hands, then
	# their pockets); crewmates close by chip in the rest.
	var left := count
	for mate: Player in _hand_in_pool(key, player):
		var held := held_pickup(mate, item)
		if held != null and left > 0:
			if held.count > left:
				held.server_set_count(held.count - left)
				left = 0
			else:
				left -= held.count
				mate.carry.take_holding()
				held.queue_free()
		var take := mini(left, mate.inventory.count_of(item))
		if take > 0 and mate.inventory.remove(item, take):
			left -= take
		if left <= 0:
			break
	_advance(key)


## The courier box (a `job` [StoreBox]) in [param player]'s hands, or null.
## Any peer: the worker's own machine knows what its hands hold.
func held_job_box(player: Player) -> StoreBox:
	if player == null or player.carry == null or not player.carry.holds_hands_only():
		return null
	var box := player.carry.holding as StoreBox
	return box if box != null and is_instance_valid(box) and box.business == &"job" else null


## A loose stack of [param item] in [param player]'s hands (picked up whole,
## not a quick-slot proxy, which the pockets already count), or null.
func held_pickup(player: Player, item: StringName) -> ItemPickup:
	if player == null or player.carry == null or not player.carry.holds_hands_only():
		return null
	var pickup := player.carry.holding as ItemPickup
	if pickup == null or not is_instance_valid(pickup) or pickup.is_queued_for_deletion():
		return null
	return pickup if pickup.item_id == item else null


## Who can hand in for [param player] at a marker: them first, then their
## crewmates within [constant CREW_HAND_IN_REACH] (solo jobs: just them).
func _hand_in_pool(key: String, player: Player) -> Array[Player]:
	var out: Array[Player] = []
	if player == null or player.inventory == null:
		return out
	out.append(player)
	for mate: Player in _crew_players(key):
		if mate != player and mate.inventory != null \
				and mate.global_position.distance_to(player.global_position) <= CREW_HAND_IN_REACH:
			out.append(mate)
	return out


## How many [param item] [param player] and the crewmates near them hold.
func _pool_count(key: String, player: Player, item: StringName) -> int:
	var total := 0
	for mate: Player in _hand_in_pool(key, player):
		total += mate.inventory.count_of(item)
		var held := held_pickup(mate, item)
		if held != null:
			total += held.count
	return total


## A client's E on its own [JobMarker]. Markers are built on the worker's
## machine only, so the host has no node at the client's Interactable path and
## the normal interact RPC finds nothing: the hand-in comes here instead. The
## host's own E goes through the Interactable ([method server_use_marker]).
func request_use_marker(uid: int, step_index: int) -> void:
	if NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	_rpc_use_marker.rpc_id(NetUtil.SERVER_ID, uid, step_index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_use_marker(uid: int, step_index: int) -> void:
	if not NetUtil.is_server(self):
		return
	server_marker_request(uid, step_index, NetUtil.sender_player(self))


## Host: [param player]'s marker use, range-checked against the step's spot
## (the host holds no copy of that marker to measure from).
func server_marker_request(uid: int, step_index: int, player: Player) -> void:
	var step := _marker_step(uid, step_index, player) if player != null else {}
	if step.is_empty() or not step.has("at"):
		return
	var at := _vec(step["at"])
	var flat := Vector2(player.global_position.x - at.x, player.global_position.z - at.z)
	if flat.length() > MARKER_REACH or absf(player.global_position.y - at.y) > 2.5:
		return
	server_use_marker(uid, step_index, player)


func _marker_step(uid: int, step_index: int, player: Player) -> Dictionary:
	var job := job_for(player) if NetUtil.is_server(self) else _mine
	if job.is_empty() or int(job.get("uid", 0)) != uid:
		return {}
	if int(job.get("step", 0)) != step_index:
		return {}
	return _step_of(job)


## [param by]: whoever moved the job on (the one who took the money on the
## payday step), for the crew split's odd dollars.
func _advance(key: String, by: Player = null) -> void:
	var job := job_of(key)
	if job.is_empty():
		return
	var step := _step_of(job)
	var uid := int(job.get("uid", 0))
	var index := int(job.get("step", 0))
	# The payday row needs no banner of its own: JOB COMPLETE follows.
	if String(step.get("kind", "")) != PAYDAY:
		_announce_key(key, StringName("job_%d_%d" % [uid, index]), step_text(step, int(step.get("count", 1))))
	job["step"] = index + 1
	job["have"] = 0
	if int(job["step"]) >= (job.get("steps", []) as Array).size():
		_finish(key, by)
		return
	_changed()


## The giver paid out ([method server_talked] on the payday step): the worker
## gets the cash in their pocket and the job counts done. Phone jobs pay no
## respect (user QC #19): Kastel respect comes from the story, heists, turf
## and gang work. A crew job splits the money evenly between the crew still
## in the session, the odd dollars to [param by] (who took it).
func _finish(key: String, by: Player = null) -> void:
	var job := job_of(key)
	var pay := _owed(job)
	var total := int(job.get("pay", 0))
	var title := String(job.get("title", "Job"))
	var crew := _crew_players(key)
	var split := bool(job.get("crew_mode", false)) and crew.size() > 1
	_jobs.erase(key)
	_clear_world(key)
	_done += 1
	_earned += maxi(pay, 0)
	if not split:
		# Solo: the taker (else whoever stands in for them) gets it all.
		var player := crew[0] if not crew.is_empty() else null
		if pay > 0:
			if player != null:
				GameState.add_money(pay, player)
			else:
				GameState.bank_add(pay)
		if player != null and QuestLog != null:
			QuestLog.announce_milestone("JOB COMPLETE",
				"%s  ·  %s" % [title, GameState.format_money(total)], player.peer_id)
		if player != null:
			_toast_one(player.peer_id, "%s done. %s cash in your pocket." % [title, GameState.format_money(total)], true)
	else:
		if not crew.has(by):
			by = crew[0]
		var cut := pay / crew.size()
		for mate: Player in crew:
			var share := cut + (pay - cut * crew.size() if mate == by else 0)
			if share > 0:
				GameState.add_money(share, mate)
			if QuestLog != null:
				QuestLog.announce_milestone("JOB COMPLETE",
					"%s  ·  %s" % [title, GameState.format_money(total)], mate.peer_id)
			_toast_one(mate.peer_id, "%s done. Your cut: %s, cash in your pocket." % [title,
				GameState.format_money(share)], true)
	TipWindow.broadcast(BANK_TIP)
	if _offers.size() < Catalog.OFFERS:
		_fill_board()
	_changed()


func _process(delta: float) -> void:
	# The title-screen world runs offline as its own server: no household
	# ticks there (orders, spawns, polls) between sessions.
	if WorldRuntime.current == null or not Net.is_online():
		return
	if _wants_marker(current_step()) and not _marker_live():
		_sync_markers()
	if not NetUtil.is_server(self):
		return
	if _split_pending and _world_up():
		_split_saved_doors()
	_tick_world(delta)
	_refresh_left -= delta
	_retry_left -= delta
	if _offers.size() < _board_after_fill:
		_board_after_fill = _offers.size()
		_retry_wait = RETRY_SECONDS
		_retry_left = minf(_retry_left, RETRY_SECONDS)
	if _refresh_left <= 0.0:
		_offers.clear()
	elif _offers.size() >= Catalog.OFFERS or _retry_left > 0.0:
		return
	var before := _offers.size()
	var stale := _refresh_left <= 0.0
	_fill_board()
	_retry_wait = RETRY_SECONDS if stale or _offers.size() > before \
		else minf(_retry_wait * 2.0, RETRY_MAX_SECONDS)
	_retry_left = _retry_wait
	_board_after_fill = _offers.size()
	if stale or _offers.size() != before:
		_changed()


# --------------------------------------------------------------------------
# Rolling offers (server)
# --------------------------------------------------------------------------

## Tops the board up to [constant JobsCatalog.OFFERS]. Each pick comes from
## the templates still under [constant JobsCatalog.MAX_SAME_OFFERS] on the
## board; a template that fails to roll twice (no free van spot, no doors)
## sits this fill out. Templates that always roll (Corner Round) used to fill
## every slot the others missed. [param only] narrows the templates (tests).
func _fill_board(only: Array = []) -> void:
	_refresh_left = Catalog.REFRESH_SECONDS
	var counts := board_counts()
	var misses := {}
	var guard := 0
	var ids: Array = only if not only.is_empty() else Catalog.template_ids()
	while _offers.size() < Catalog.OFFERS and guard < 20:
		guard += 1
		var open: Array[String] = []
		for id: Variant in ids:
			var key := String(id)
			if int(counts.get(key, 0)) < Catalog.MAX_SAME_OFFERS and int(misses.get(key, 0)) < 2:
				open.append(key)
		if open.is_empty():
			break
		var pick: String = open[randi() % open.size()]
		var offer := _roll(StringName(pick))
		if offer.is_empty():
			misses[pick] = int(misses.get(pick, 0)) + 1
			continue
		_offers.append(offer)
		counts[pick] = int(counts.get(pick, 0)) + 1


## Offers on the board per template id (String -> int).
func board_counts() -> Dictionary:
	var counts := {}
	for offer: Variant in _offers:
		var key := String((offer as Dictionary).get("template", ""))
		counts[key] = int(counts.get(key, 0)) + 1
	return counts


func _roll(template_id: StringName) -> Dictionary:
	var row := Catalog.template(template_id)
	if row.is_empty():
		return {}
	var steps: Array = []
	var travel := 0.0
	var bonus := 0
	var n := Catalog.roll_count(template_id)
	var line := String((row.get("giver", {}) as Dictionary).get("line", "You know the job."))
	var van := {}
	if bool(row.get("van", false)):
		van = _pick_socket(Catalog.JOB_VAN, Catalog.VAN_FALLBACK)
		if van.is_empty():
			return {}
	match template_id:
		&"courier":
			var depot := _vec(van["at"])
			var span: Vector2i = row["drops"]
			var drops := _pick_spots(&"job_dropoff", Catalog.DROPOFF_FALLBACK, randi_range(span.x, span.y), [depot])
			if drops.is_empty():
				return {}
			n = drops.size()
			steps.append({"kind": "load", "at": [depot.x, depot.y, depot.z], "count": n,
				"text": "Load %d boxes into the van" % n, "mark": "Job van"})
			var last := depot
			for i in drops.size():
				var drop := _marker_row("unload", drops[i], Catalog.PARCEL, 1,
					"Drop a box at stop %d of %d" % [i + 1, drops.size()], "Drop off")
				drop["show_van"] = true
				steps.append(drop)
				travel += last.distance_to(drops[i])
				last = drops[i]
		&"weed_round":
			steps.append(_objective_row({"kind": &"sell", "item": &"weed_pack", "count": n},
				"Sell weed packs to people on the street", "Sell"))
			travel = 160.0
		&"atm_parts":
			var yard := _drop_spot(row)
			if yard == Vector3.ZERO:
				return {}
			# Not every ATM has a part in its guts: the step counts the parts held.
			steps.append(_collect_row(&"electrical_component", n,
				"Crack ATMs for electrical parts" if n > 1 else "Crack an ATM for an electrical part",
				"ATM", [&"atms"]))
			steps.append(_drop_row(row, _marker_row("drop", yard, &"electrical_component", n,
				"Bring %d electrical parts to the salvage yard" % n if n > 1
					else "Bring the electrical part to the salvage yard", "Salvage Yard")))
			travel = 220.0
		&"scrap":
			var yard := _drop_spot(row)
			if yard == Vector3.ZERO:
				return {}
			var metal := maxi(1, n - 1)
			steps.append(_collect_row(&"sheet_metal", metal, "Search dumpsters for sheet metal",
				"Dumpster", [&"dumpsters"]))
			steps.append(_drop_row(row, _marker_row("drop", yard, &"sheet_metal", metal,
				"Haul %d sheet metal to the salvage yard" % metal, "Salvage Yard")))
			travel = 120.0
		&"trash":
			if QuestSocket.all_of(&"trash_facility", get_tree()).is_empty():
				return {}
			var each := int(row.get("per_bag", 10))
			var collect := _objective_row({"kind": &"trash_collect", "count": n},
				"Collect trash bags from the street", "Trash")
			collect["show_van"] = true
			steps.append(collect)
			var dump := _objective_row({"kind": &"trash", "count": n, "waypoint": &"trash_facility"},
				"Deliver trash bags to the chute", "Trash chute")
			dump["pay_each"] = each
			steps.append(dump)
			bonus = each * n
		&"locksmith":
			# Free doors only: none a running job or another offer on the board pins.
			var doors := _pick_doors(mini(n, Catalog.LOCKSMITH_MAX_DOORS), held_doors() + _offer_doors())
			if doors.is_empty():
				return {}
			n = doors.size()
			var spots: Array = []
			for door: Vector3 in doors:
				spots.append([door.x, door.y, door.z])
			steps.append(_objective_row({"kind": &"door_pick", "count": n, "doors": spots},
				"Pick %d locked doors" % n if n > 1 else "Pick the locked door", "Locked door"))
		&"taxi":
			# A fare pays by its own ride; nothing extra for the trips between.
			var fares := TaxiShift.roll_fares(get_tree(), n, _vec(van["at"]))
			if fares.is_empty():
				return {}
			steps.append_array(fares)
			bonus = TaxiShift.fares_pay(fares)
		&"hitman":
			var gear := _gear_row(row)
			if gear.is_empty():
				return {}
			steps.append(gear)
			var mark := _pick_hit_spot()
			if mark.is_empty():
				return {}
			var who: String = Catalog.HIT_NAMES[randi() % Catalog.HIT_NAMES.size()]
			steps.append({"kind": "hit", "at": mark["at"], "yaw": float(mark["yaw"]), "count": 1,
				"name": who, "text": "Take out %s" % who, "mark": "Target: %s" % who})
			travel = 180.0
	if steps.is_empty():
		return {}
	if not van.is_empty():
		# Van jobs end where they started: park the van back on its spot.
		steps.append({"kind": "van_return", "at": van["at"], "count": 1,
			"text": String(row.get("return_text", "Bring the van back")),
			"mark": String(row.get("return_mark", "Return the van")), "show_van": true})
	var gives: Array = []
	if Catalog.has_talk(template_id):
		var talk := _talk_row(template_id, n, line, van)
		if talk.is_empty():
			return {}
		if template_id == &"hitman" and not _keep_mark_away(steps, _vec(talk["at"])):
			return {}
		steps.insert(0, talk)
	else:
		gives = _gives_of(row, n)
	var uid := _next_uid
	_next_uid += 1
	var pay := int(row.get("base", 100)) + bonus + roundi(travel * Catalog.PAY_PER_METRE) \
		+ randi_range(0, 4) * 10
	if template_id == &"locksmith":
		pay = Catalog.locksmith_pay(n)  # by door count, not by distance
	return {
		"uid": uid,
		"template": String(template_id),
		"title": String(row.get("title", "Job")),
		"tag": String(row.get("tag", "")),
		"summary": String(row.get("blurb", "")),
		"pay": pay,
		"steps": steps,
		"icons": (row.get("icons", []) as Array).map(func(v: Variant) -> String: return String(v)),
		"van": van.get("at", []),
		"van_yaw": float(van.get("yaw", 0.0)),
		"gives": gives,
	}


## The giver: a random name on a random `job_giver` socket (van jobs: next to
## the van, see [method _giver_by_van]), their brief and what they hand over.
## A `fixed` giver is the map-placed [JobGiverNpc] serving the template.
func _talk_row(template_id: StringName, n: int, line: String, van: Dictionary = {}) -> Dictionary:
	var row := Catalog.template(template_id)
	var giver: Dictionary = row.get("giver", {})
	var role := String(giver.get("role", "Contact"))
	var who: String = Catalog.GIVER_NAMES[randi() % Catalog.GIVER_NAMES.size()]
	var spot := {}
	var fixed := bool(giver.get("fixed", false))
	var at_market := false
	if fixed:
		var placed := fixed_giver(template_id)
		if placed == null:
			return {}
		at_market = String(placed.archetype).begins_with("blackmarket_")
		var p := placed.global_position
		spot = {"at": [p.x, p.y, p.z], "yaw": placed.global_rotation.y}
		who = String(giver.get("name", placed.display_name))
	else:
		spot = _giver_by_van(van) if not van.is_empty() else {}
		if spot.is_empty():
			spot = _pick_socket(Catalog.JOB_GIVER, Catalog.GIVER_FALLBACK)
	if spot.is_empty():
		return {}
	var at := _vec(spot["at"])
	var talk := {"kind": "talk", "at": [at.x, at.y, at.z], "yaw": float(spot["yaw"]), "count": 1,
		# TRANSLATORS: the second %s is the giver's role in lower case (dispatcher, fence, yard boss...); it translates on its own.
		"text": "Meet %s the %s" % [who, role.to_lower()], "mark": "%s (%s)" % [who, role],
		"name": who, "role": role, "line": line, "gives": _gives_of(row, n), "key": "interact"}
	if fixed:
		talk["fixed"] = true
		if at_market:
			talk["text"] = "Meet %s at the black market" % who
	return talk


## [param row]'s `giver.gives` as [[item id, count], ...] for a rolled count [param n].
static func _gives_of(row: Dictionary, n: int) -> Array:
	var gives: Array = []
	var table: Dictionary = (row.get("giver", {}) as Dictionary).get("gives", {})
	for id: Variant in table:
		var raw := String(table[id])
		var count := n if raw == "n" else (n + 1 if raw == "n+1" else int(raw))
		gives.append([String(id), maxi(1, count)])
	return gives


## The map-placed [JobGiverNpc] that briefs [param template] jobs, or null.
func fixed_giver(template: StringName) -> JobGiverNpc:
	if template == &"" or not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(JobGiverNpc.FIXED_GROUP):
		var giver := node as JobGiverNpc
		if giver != null and is_instance_valid(giver) and giver.serves == template:
			return giver
	return null


## A `gear` step for [param row]'s `needs`, pinned on its `shop` vendor; {}
## when that vendor is not in the world.
func _gear_row(row: Dictionary) -> Dictionary:
	var shop := StringName(row.get("shop", &""))
	var vendor: Npc = null
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc != null and npc.archetype == shop:
			vendor = npc
			break
	if vendor == null:
		return {}
	var needs: Array = []
	var what: Array = []
	var table: Dictionary = row.get("needs", {})
	for id: Variant in table:
		var count := int(table[id])
		needs.append([String(id), count])
		var item := ItemDB.get_item(StringName(id))
		what.append([count, item.display_name.to_lower() if item != null else String(id)])
	var at := vendor.global_position
	# TRANSLATORS: map pin over the black-market arms dealer (not a card dealer).
	return {"kind": "gear", "at": [at.x, at.y, at.z], "count": 1, "needs": needs,
		"text": _gear_text(what), "mark": "Dealer", "key": "interact"}  # TRANSLATE


## "Buy a pistol and 12 pistol ammo": one whole sentence per shape (one or
## two kinds of gear, each one or counted) so every language words it itself.
## The item names stay English in lower case; each screen translates them.
static func _gear_text(what: Array) -> String:
	if what.size() == 1:
		var one: Array = what[0]
		if int(one[0]) == 1:
			return "Buy a %s" % one[1]
		return "Buy %d %s" % [one[0], one[1]]
	if what.size() == 2:
		var a: Array = what[0]
		var b: Array = what[1]
		if int(a[0]) == 1 and int(b[0]) == 1:
			return "Buy a %s and a %s" % [a[1], b[1]]
		if int(a[0]) == 1:
			return "Buy a %s and %d %s" % [a[1], b[0], b[1]]
		if int(b[0]) == 1:
			return "Buy %d %s and a %s" % [a[0], a[1], b[1]]
		return "Buy %d %s and %d %s" % [a[0], a[1], b[0], b[1]]
	var parts := PackedStringArray()
	for row: Array in what:
		parts.append(("a %s" % row[1]) if int(row[0]) == 1 else ("%d %s" % [row[0], row[1]]))
	return "Buy %s" % " and ".join(parts)


## True once [param player] holds every `needs` row of a gear [param step].
## A step that wants a gun is met by any gun already in their pockets or
## hotbar (in hand included), rounds and all: it came loaded, like the
## story's first gun step (`crew_gun`). Repeat hitman runs need no new pistol.
static func has_gear(player: Player, step: Dictionary) -> bool:
	var inv := player.inventory if player != null else null
	if inv == null or step.is_empty():
		return false
	if _needs_gun(step) and _carries_gun(player):
		return true
	for raw: Variant in step.get("needs", []):
		var pair: Array = raw
		if inv.count_of(StringName(String(pair[0]))) < int(pair[1]):
			return false
	return true


## True when a `needs` row of gear [param step] is a gun.
static func _needs_gun(step: Dictionary) -> bool:
	for raw: Variant in step.get("needs", []):
		var pair: Array = raw
		var item := ItemDB.get_item(StringName(String(pair[0]))) if ItemDB != null else null
		if item != null and item.is_gun():
			return true
	return false


## Host: a gear step still ahead of job [param key] is `met` while anyone on
## the job already holds its gear ([method has_gear]): the tracker shows it
## ticked, and the brief moves straight past it ([method server_talked]).
## Cleared again when the gun leaves the pockets first. True when a flag moved.
func _sync_gear_met(key: String) -> bool:
	var job := job_of(key)
	var steps: Array = job.get("steps", [])
	var index := int(job.get("step", 0))
	var crew := _crew_players(key)
	var moved := false
	for i in range(index + 1, steps.size()):
		var step: Dictionary = steps[i]
		if String(step.get("kind", "")) != "gear":
			continue
		var met := crew.any(func(p: Player) -> bool: return has_gear(p, step))
		if bool(step.get("met", false)) != met:
			if met:
				step["met"] = true
			else:
				step.erase("met")
			moved = true
	return moved


## Hitman: the mark never stands next to [param broker]. False when no spot
## far enough away exists.
func _keep_mark_away(steps: Array, broker: Vector3) -> bool:
	for raw: Variant in steps:
		var hit := raw as Dictionary
		if String(hit.get("kind", "")) != "hit":
			continue
		if _vec(hit["at"]).distance_to(broker) >= Catalog.HIT_MIN_DISTANCE:
			return true
		var again := _pick_hit_spot(broker)
		if again.is_empty():
			return false
		hit["at"] = again["at"]
		hit["yaw"] = float(again["yaw"])
	return true


## Van jobs: the nearest `job_van_giver` socket to the van's parking spot
## (within [constant JobsCatalog.VAN_GIVER_RANGE]) that no other job holds
## ([param claims], [method _claims]), else a spot beside the van facing it
## (either side, then further along the kerb, never in this van or another's).
## {} when nothing is free.
func _giver_by_van(van: Dictionary, claims: Dictionary = {}) -> Dictionary:
	var at := _vec(van.get("at", []))
	if at == Vector3.ZERO:
		return {}
	var best: Node3D = null
	var best_d := Catalog.VAN_GIVER_RANGE
	for node: Node3D in QuestSocket.all_of(Catalog.JOB_VAN_GIVER, get_tree()):
		var d := node.global_position.distance_to(at)
		if d < best_d and _clear_of(node.global_position, claims):
			best_d = d
			best = node
	if best != null:
		var p := best.global_position
		return {"at": [p.x, p.y, p.z], "yaw": best.global_rotation.y}
	var yaw := float(van.get("yaw", 0.0))
	var side := Basis(Vector3.UP, yaw).x
	# Off the socket list: this van's own body counts as a claim too.
	var room := {"people": claims.get("people", []), "vans": (claims.get("vans", []) as Array) + [at]}
	for sign: float in [1.0, -1.0]:
		var spot := at + side * (VAN_STAND_CLEAR + 0.1) * sign
		var look := at - spot
		var face := atan2(-look.x, -look.z)
		if claims.is_empty() or _clear_of(spot, room):
			return {"at": [spot.x, spot.y, spot.z], "yaw": face}
		# Turned round: along the van first, then a step further out from it.
		var stand := _free_stand(spot, face + PI, room)
		if stand != Vector3.INF:
			look = at - stand
			return {"at": [stand.x, stand.y, stand.z], "yaw": atan2(-look.x, -look.z)}
	return {}


## Locksmith: up to [param count] street lockpick doors ([method SwingDoor.is_street_lock]),
## each [constant JobsCatalog.LOCKSMITH_SPREAD] from the others and from
## [param keep] (doors the job already has), never one of [param avoid]
## (doors other jobs or offers hold, [method held_doors]). Doors that far
## across the map from every [param avoid] door come first, so two workers'
## pins are not on one building (a flat above another's is the same map spot).
## [param exact]: a re-pick that must find all [param count]; when the spread
## leaves too few, the rest only keep clear of the held doors.
func _pick_doors(count: int, avoid: Array = [], keep: Array = [],
		exact: bool = false) -> Array[Vector3]:
	var pool: Array[Vector3] = []
	for node: Node in get_tree().get_nodes_in_group(&"swing_door"):
		var door := node as Node3D
		if door == null or not door.is_inside_tree() or not door.has_method(&"is_street_lock"):
			continue
		if bool(door.call(&"is_street_lock")):
			var at: Vector3 = door.call(&"doorway_point")
			if not _near_any(at, avoid + keep, DOOR_APART):
				pool.append(at)
	pool.shuffle()
	var out: Array[Vector3] = []
	# Passes: away from the other jobs and spread; spread only; (exact) anything free.
	for pass_index in 3 if exact else 2:
		for at: Vector3 in pool:
			if out.size() >= count:
				return out
			if _near_any(at, out, DOOR_APART):
				continue
			if pass_index < 2 and _near_any(at, out + keep, Catalog.LOCKSMITH_SPREAD):
				continue
			if pass_index == 0 and avoid.any(func(p: Variant) -> bool:
					return Vector2(_vec(p).x - at.x, _vec(p).z - at.z).length() < Catalog.LOCKSMITH_SPREAD):
				continue
			out.append(at)
	return out


static func _near_any(at: Vector3, points: Array, reach: float) -> bool:
	for p: Variant in points:
		if _vec(p).distance_to(at) < reach:
			return true
	return false


## Host: the doors running Door Locksmith jobs still have to pick (their door
## step and any before it, picked doors left out), every job but [param except_key]'s.
## No two jobs share one: a new job, a take or a loaded save picks around these.
func held_doors(except_key: String = "") -> Array[Vector3]:
	var out: Array[Vector3] = []
	for key: Variant in _jobs:
		if String(key) != except_key:
			var job: Dictionary = _jobs[key]
			out.append_array(_doors_to_pick(job, int(job.get("step", 0))))
	return out


## Doors the locksmith offers on the board pin (a new offer rolls around them).
func _offer_doors() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for offer: Variant in _offers:
		out.append_array(_doors_to_pick(offer as Dictionary, 0))
	return out


## [param job]'s door_pick doors from step [param from] on, not yet picked.
func _doors_to_pick(job: Dictionary, from: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var steps: Array = job.get("steps", [])
	for i in range(maxi(0, from), steps.size()):
		var spec: Dictionary = (steps[i] as Dictionary).get("spec", {})
		if StringName(spec.get("kind", &"")) != &"door_pick":
			continue
		for raw: Variant in spec.get("doors", []):
			var at := _vec(raw)
			if not door_done(job, at):
				out.append(at)
	return out


## Host: every door of [param job] still to pick that is one of [param held]
## (or a duplicate inside the job) is swapped for a free door, the count kept
## ([method _pick_doors] `exact`). A swapped door on the open step is shut and
## locked for its new job. False, and nothing changed, when too few doors are
## free: the take is turned down, a loaded job fails.
func _split_doors(job: Dictionary, held: Array) -> bool:
	var steps: Array = job.get("steps", [])
	var index := int(job.get("step", 0))
	var swaps: Array = []
	for i in range(maxi(0, index), steps.size()):
		var spec: Dictionary = (steps[i] as Dictionary).get("spec", {})
		if StringName(spec.get("kind", &"")) != &"door_pick":
			continue
		var doors: Array = spec.get("doors", [])
		var kept: Array[Vector3] = []
		var clash: Array[int] = []
		for d in doors.size():
			var at := _vec(doors[d])
			if door_done(job, at):
				kept.append(at)
			elif _near_any(at, held + kept, DOOR_APART):
				clash.append(d)
			else:
				kept.append(at)
		if clash.is_empty():
			continue
		var fresh := _pick_doors(clash.size(), held, kept, true)
		if fresh.size() < clash.size():
			return false
		swaps.append([doors, clash, fresh, i == index])
	for raw: Variant in swaps:
		var swap: Array = raw
		var doors: Array = swap[0]
		var clash: Array = swap[1]
		var fresh: Array = swap[2]
		for c in clash.size():
			var at: Vector3 = fresh[c]
			doors[int(clash[c])] = [at.x, at.y, at.z]
			if bool(swap[3]):
				var door := door_at(at)
				if door != null and door.has_method(&"server_relock"):
					door.call(&"server_relock")
	return true


## Host: a save (written before jobs kept their doors apart) where two running
## locksmith jobs share a door: the job taken later (higher uid) gets a free
## one ([method _split_doors]); with none left it fails. Needs the world's
## doors, so it waits for the world ([method _process]).
func _split_saved_doors() -> void:
	_split_pending = false
	var keys: Array = _jobs.keys()
	keys.sort_custom(func(a: Variant, b: Variant) -> bool:
		return int((_jobs[a] as Dictionary).get("uid", 0)) < int((_jobs[b] as Dictionary).get("uid", 0)))
	var held: Array[Vector3] = []
	var lost: Array[String] = []
	for raw: Variant in keys:
		var job: Dictionary = _jobs[raw]
		if not _split_doors(job, held):
			lost.append(String(raw))
			continue
		held.append_array(_doors_to_pick(job, int(job.get("step", 0))))
	for key: String in lost:
		_fail(key, NO_ROOM)
	_changed()


## Host: the world is in and somebody stands in it (its doors are all there).
func _world_up() -> bool:
	return NetUtil.is_server(self) and WorldRuntime.current != null and is_inside_tree() \
		and get_tree().get_first_node_in_group(&"player") != null


## Any peer: true while the lockpick door [param door] is pinned by a running
## Door Locksmith job [param player] is not on. Only that job's crew may pick
## it ([SwingDoor] refuses everyone else with [constant NOT_YOUR_DOOR]), so
## nobody opens another worker's door for them. Clients know only the doors
## the host sent them ([member _held]), for the local player's prompt.
func door_held_by_other(door: Node, player: Player) -> bool:
	if door == null or player == null or not door.has_method(&"doorway_point"):
		return false
	var at: Vector3 = door.call(&"doorway_point")
	if NetUtil.is_server(self):
		return _jobs.size() > 0 and _near_any(at, held_doors(job_key_for(player)), DOOR_APART)
	if not player.is_local:
		return false
	for raw: Variant in _held:
		if _vec(raw).distance_to(at) < DOOR_APART:
			return true
	return false


## Host: true while [param door] is still to pick on the Door Locksmith job
## [param player] works (taken or crewed). Cops let that pick go: the
## landlord sent them ([method SwingDoor.pick_is_crime]).
func is_own_job_door(door: Node, player: Player) -> bool:
	if not NetUtil.is_server(self) or _jobs.is_empty() or door == null or player == null \
			or not door.has_method(&"doorway_point"):
		return false
	var job := job_for(player)
	if job.is_empty():
		return false
	return _near_any(door.call(&"doorway_point"), _doors_to_pick(job, int(job.get("step", 0))),
		ObjectiveDoorPick.MATCH_RADIUS)


## The swing door standing at [param at], or null.
func door_at(at: Vector3) -> Node3D:
	# By doorway point, closest first: generated doors of one room cell share
	# their origin (the cell centre), so the first door in the group within
	# reach of a pin was often the one on the next wall.
	var best: Node3D = null
	var best_d := ObjectiveDoorPick.MATCH_RADIUS
	for node: Node in get_tree().get_nodes_in_group(&"swing_door"):
		var door := node as Node3D
		if door == null:
			continue
		var point: Vector3 = door.call(&"doorway_point") if door.has_method(&"doorway_point") \
			else door.global_position
		var d := point.distance_to(at)
		if d <= best_d:
			best_d = d
			best = door
		elif best == null and door.global_position.distance_to(at) <= ObjectiveDoorPick.ORIGIN_MATCH:
			best = door  # a pin from an older save (door origin)
	return best


## Hitman: a street spot for the mark ({at, yaw}), away from [param avoid]
## and clear of other jobs' [param claims] ([method _claims]).
func _pick_hit_spot(avoid: Vector3 = Vector3.INF, claims: Dictionary = {}) -> Dictionary:
	var nodes: Array = []
	for id: StringName in [&"weed_client", &"job_dropoff", &"job_pickup", &"job_giver"]:
		for node: Node3D in QuestSocket.all_of(id, get_tree()):
			if (avoid == Vector3.INF or node.global_position.distance_to(avoid) >= Catalog.HIT_MIN_DISTANCE) \
					and _clear_of(node.global_position, claims):
				nodes.append(node)
	if nodes.is_empty():
		return {}
	var node := nodes[randi() % nodes.size()] as Node3D
	var at := node.global_position
	return {"at": [at.x, at.y, at.z], "yaw": node.global_rotation.y}


func _marker_row(kind: String, at: Vector3, item: StringName, count: int, text: String,
		mark: String) -> Dictionary:
	return {"kind": kind, "at": [at.x, at.y, at.z], "item": String(item), "count": count,
		"text": text, "mark": mark}


func _objective_row(spec: Dictionary, text: String, mark: String) -> Dictionary:
	return {"kind": "objective", "spec": spec, "count": int(spec.get("count", 1)),
		"text": text, "mark": mark}


## A `collect` step: hold [param item] x [param count]; [param waypoints]
## pin where it is found. [E] because the source opens with interact.
func _collect_row(item: StringName, count: int, text: String, mark: String,
		waypoints: Array) -> Dictionary:
	return {"kind": "collect", "item": String(item), "count": count, "text": text,
		"mark": mark, "spec": {"waypoints": waypoints}, "key": "interact"}


## Taking a job: the giver (and a van job's van) moves to the free socket
## nearest [param from], so nobody crosses the map just to hear the brief.
## Free means no other running job holds it ([method _claims]; [param key]
## is the taker's); with every socket held the giver stands beside the
## nearest ones and the van parks in line on a socket's kerb. False when
## even that finds no room (the take is turned down, the offer stays).
func _move_giver_near(job: Dictionary, from: Vector3, key: String = "") -> bool:
	var steps: Array = job.get("steps", [])
	if steps.is_empty():
		return true
	var claims := _claims(key)
	var talk: Dictionary = steps[0]
	if String(talk.get("kind", "")) == "talk" and not bool(talk.get("fixed", false)):
		# (A placed giver stays where the map put him.)
		var spot := {}
		if not (job.get("van", []) as Array).is_empty():
			var van := _free_van(from, claims)
			if van.is_empty():
				return false
			_set_van_spot(job, van)
			spot = _giver_by_van(van, claims)
		else:
			spot = _free_giver(from, claims)
		if spot.is_empty():
			return false
		talk["at"] = spot["at"]
		talk["yaw"] = float(spot["yaw"])
		if String(job.get("template", "")) == "hitman":
			_keep_mark_away(steps, _vec(talk["at"]))
	_keep_mark_clear(steps, claims)
	return true


## Moves [param job]'s van parking to [param van] ({at, yaw}): the courier's
## boxes load at the van, and the van comes back there.
func _set_van_spot(job: Dictionary, van: Dictionary) -> void:
	var old_van := _vec(job.get("van", []))
	job["van"] = van["at"]
	job["van_yaw"] = float(van["yaw"])
	for step: Variant in job.get("steps", []):
		var row := step as Dictionary
		if ["load", "van_return"].has(String(row.get("kind", ""))) \
				and _vec(row.get("at", [])).distance_to(old_van) < 1.0:
			row["at"] = van["at"]


## The [param socket] socket (else of [param fallback]) nearest [param from]:
## {at, yaw}. With [param claims] ([method _claims]) only one clear of them
## ([param van]: with room for a van). {} when there is none.
func _nearest_socket(socket: StringName, fallback: Array[StringName], from: Vector3,
		claims: Dictionary = {}, van: bool = false) -> Dictionary:
	var sorted := _sockets_by_distance(socket, fallback, from)
	for node: Node3D in sorted:
		if _clear_of(node.global_position, claims, van):
			var at := node.global_position
			return {"at": [at.x, at.y, at.z], "yaw": node.global_rotation.y}
	return {}


## Every [param socket] socket (else every [param fallback] one), nearest
## [param from] first.
func _sockets_by_distance(socket: StringName, fallback: Array[StringName], from: Vector3) -> Array[Node3D]:
	var nodes := QuestSocket.all_of(socket, get_tree())
	if nodes.is_empty():
		for id: StringName in fallback:
			nodes.append_array(QuestSocket.all_of(id, get_tree()))
	var out: Array[Node3D] = []
	for node: Node in nodes:
		if node is Node3D:
			out.append(node as Node3D)
	out.sort_custom(func(a: Node3D, b: Node3D) -> bool:
		return a.global_position.distance_squared_to(from) < b.global_position.distance_squared_to(from))
	return out


# --------------------------------------------------------------------------
# Socket claims (server): one spot, one job
# --------------------------------------------------------------------------

## Host: where the other running jobs stand people and park vans, so a new
## giver, mark, fare or van never lands on them: {people: [Vector3], vans:
## [Vector3]}. A job holds the spots of its open and coming talk / payday
## steps (its giver; a placed giver like Lenny holds nothing) and hit step
## (the mark), its taxi fare's stand, its van's parking spot, and wherever
## its live giver, mark, fare and van are right now. Givers still walking off
## after a brief count too. Claims are read off the jobs themselves, so they
## go when a job ends, is dropped or fails, when its whole crew has left
## (their pieces go with them; a rejoin is checked again in [method _ensure_giver]
## and [method _ensure_van]), and when a save loads. The job under
## [param except_key] holds nothing against itself.
func _claims(except_key: String) -> Dictionary:
	var people: Array[Vector3] = []
	var vans: Array[Vector3] = []
	for raw: Variant in _jobs:
		var key := String(raw)
		if key == except_key or _worker(key) == null:
			continue
		var job: Dictionary = _jobs[key]
		var parked := _vec(job.get("van", []))
		if parked != Vector3.ZERO:
			vans.append(parked)
		var steps: Array = job.get("steps", [])
		for i in range(clampi(int(job.get("step", 0)), 0, steps.size()), steps.size()):
			var step: Dictionary = steps[i]
			var kind := String(step.get("kind", ""))
			if (kind == "talk" or kind == PAYDAY) and not bool(step.get("fixed", false)):
				people.append(_giver_spot(step)["at"] as Vector3)
			elif kind == "hit" or (kind == TaxiShift.PICKUP and i == int(job.get("step", 0))):
				people.append(_vec(step.get("wait", step.get("at", []))))
		for what: String in ["giver", "target", "fare", "van"]:
			var node := _piece(key, what) as Node3D
			if node != null:
				(vans if what == "van" else people).append(node.global_position)
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var giver := node as JobGiverNpc
		if giver != null and giver.serves == &"" and String(giver.get_meta(&"job_key", "")) != except_key:
			people.append(giver.global_position)
	return {"people": people, "vans": vans}


## [param at] keeps clear of every claim in [param claims] ([method _claims]):
## a person's room, or a van's with [param van].
static func _clear_of(at: Vector3, claims: Dictionary, van: bool = false) -> bool:
	for p: Vector3 in claims.get("people", []):
		if _near_flat(p, at, VAN_STAND_CLEAR if van else STAND_CLEAR):
			return false
	for v: Vector3 in claims.get("vans", []):
		if _near_flat(v, at, VAN_CLEAR if van else VAN_STAND_CLEAR):
			return false
	return true


static func _near_flat(a: Vector3, b: Vector3, reach: float) -> bool:
	return absf(a.y - b.y) < CLAIM_RISE and Vector2(a.x - b.x, a.z - b.z).length() < reach


## Any NPC (a citizen, a cop, a body) within [param reach] flat metres of [param at].
func _npc_near(at: Vector3, reach: float) -> bool:
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Node3D
		if npc != null and _near_flat(npc.global_position, at, reach):
			return true
	return false


## Host: where a street giver stands for a job taken at [param from]: the
## free `job_giver` socket nearest, else a spot beside one of the
## [constant BESIDE_SOCKETS] nearest ([method _free_stand]) facing the
## socket's way. {} when nothing is free.
func _free_giver(from: Vector3, claims: Dictionary) -> Dictionary:
	var spot := _nearest_socket(Catalog.JOB_GIVER, Catalog.GIVER_FALLBACK, from, claims)
	if not spot.is_empty():
		return spot
	var sorted := _sockets_by_distance(Catalog.JOB_GIVER, Catalog.GIVER_FALLBACK, from)
	for i in mini(BESIDE_SOCKETS, sorted.size()):
		var node := sorted[i]
		var stand := _free_stand(node.global_position, node.global_rotation.y, claims)
		if stand != Vector3.INF:
			return {"at": [stand.x, stand.y, stand.z], "yaw": node.global_rotation.y}
	return {}


## Host: a walkable spot beside [param at] (a socket facing [param yaw]: along
## its kerb first, then a step out toward the street it faces), clear of
## [param claims] and of every NPC. [constant Vector3.INF] when none is.
func _free_stand(at: Vector3, yaw: float, claims: Dictionary) -> Vector3:
	var basis := Basis(Vector3.UP, yaw)
	var dirs: Array[Vector3] = [basis.x, -basis.x, (basis.x - basis.z * 0.6).normalized(),
		(-basis.x - basis.z * 0.6).normalized()]
	for ring: float in BESIDE_RINGS:
		for dir: Vector3 in dirs:
			var want := at + dir * ring
			var spot := NpcNav.closest_point(want)
			if Vector2(spot.x - want.x, spot.z - want.z).length() > 0.6 or absf(spot.y - at.y) > 1.0:
				continue
			if _clear_of(spot, claims) and not _npc_near(spot, STAND_CLEAR):
				return spot
	return Vector3.INF


## Host: where a van job parks, nearest [param from]: a free `job_van`
## socket, else in line on a socket's kerb ([constant VAN_LINE] ahead or
## behind, nearest socket first) on clear ground. {} when there is no room.
func _free_van(from: Vector3, claims: Dictionary) -> Dictionary:
	var spot := _nearest_socket(Catalog.JOB_VAN, Catalog.VAN_FALLBACK, from, claims, true)
	if not spot.is_empty():
		return spot
	for node: Node3D in _sockets_by_distance(Catalog.JOB_VAN, Catalog.VAN_FALLBACK, from):
		var yaw := node.global_rotation.y
		var along := Basis(Vector3.UP, yaw).z
		for step: float in [VAN_LINE, -VAN_LINE, VAN_LINE * 2.0, -VAN_LINE * 2.0]:
			var at := node.global_position + along * step
			if _clear_of(at, claims, true) and _van_room(at, yaw):
				return {"at": [at.x, at.y, at.z], "yaw": yaw}
	return {}


## Room to park a van at [param at] facing [param yaw]: ground near that
## height, nothing solid (world, props, cars) in a van-sized box, no NPC in
## it, and its middle off every traffic lane.
func _van_room(at: Vector3, yaw: float) -> bool:
	var world := WorldRuntime.current
	if world == null or not world.is_inside_tree():
		return false
	var space := world.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 2.0, at + Vector3.DOWN * 2.0, 1)
	var hit := space.intersect_ray(ray)
	if hit.is_empty() or (hit["normal"] as Vector3).y < 0.8:
		return false
	var ground := hit["position"] as Vector3
	if absf(ground.y - at.y) > 0.6:
		return false
	var shape := BoxShape3D.new()
	shape.size = VAN_HALF * 2.0
	var probe := PhysicsShapeQueryParameters3D.new()
	probe.shape = shape
	probe.transform = Transform3D(Basis(Vector3.UP, yaw), ground + Vector3.UP * (VAN_HALF.y + 0.3))
	probe.collision_mask = BOX_BLOCKERS
	if not space.intersect_shape(probe, 1).is_empty() or _npc_near(ground, VAN_HALF.z):
		return false
	for node: Node in get_tree().get_nodes_in_group(MavsTrafficPath.GROUP):
		var lane := node as MavsTrafficPath
		if lane != null and lane.distance_to(ground) < lane.lane_width * 0.5:
			return false
	return true


## Hitman: a mark whose street spot another job holds (a giver on that
## socket) moves to a clear one, still away from the broker.
func _keep_mark_clear(steps: Array, claims: Dictionary) -> void:
	var broker := Vector3.INF
	for raw: Variant in steps:
		var step := raw as Dictionary
		if String(step.get("kind", "")) == "talk":
			broker = _vec(step.get("at", []))
		if String(step.get("kind", "")) != "hit" or _clear_of(_vec(step.get("at", [])), claims):
			continue
		var again := _pick_hit_spot(broker, claims)
		if not again.is_empty():
			step["at"] = again["at"]
			step["yaw"] = float(again["yaw"])


## Host: [param key]'s person (a fare) is about to stand at [param at] (a
## stop facing [param yaw]): there, unless another job's person or van holds
## it, else beside it ([method _free_stand]), else there anyway.
func stand_clear(key: String, at: Vector3, yaw: float) -> Vector3:
	var claims := _claims(key)
	if _clear_of(at, claims):
		return at
	var spot := _free_stand(at, yaw, claims)
	return spot if spot != Vector3.INF else at


func _pick_socket(socket: StringName, fallback: Array[StringName]) -> Dictionary:
	var nodes := QuestSocket.all_of(socket, get_tree())
	if nodes.is_empty():
		for id: StringName in fallback:
			nodes.append_array(QuestSocket.all_of(id, get_tree()))
	if nodes.is_empty():
		return {}
	var node := nodes[randi() % nodes.size()] as Node3D
	var at := node.global_position
	return {"at": [at.x, at.y, at.z], "yaw": node.global_rotation.y}


## Where a template's drop step ends: its `drop_at` socket (the salvage yard
## for scrap and parts jobs) when the world has one, else a random
## `job_dropoff` street meet.
func _drop_spot(row: Dictionary) -> Vector3:
	var socket := StringName(row.get("drop_at", &""))
	if socket != &"":
		var node := QuestSocket.first_of(socket, get_tree())
		if node != null:
			return node.global_position
	return _pick_spot(Catalog.JOB_DROPOFF, Catalog.DROPOFF_FALLBACK, [])


## Tags a drop step with its template's `drop_at` socket, so the step can
## follow the socket if the place moves ([method _follow_drop_sockets]).
func _drop_row(row: Dictionary, step: Dictionary) -> Dictionary:
	var socket := StringName(row.get("drop_at", &""))
	if socket != &"" and QuestSocket.first_of(socket, get_tree()) != null:
		step["socket"] = String(socket)
	return step


## Steps tagged with a `socket` re-read where it stands now (taking a job,
## loading a save): moving the salvage yard moves the drop with it.
func _follow_drop_sockets(job: Dictionary) -> void:
	for raw: Variant in job.get("steps", []):
		var step := raw as Dictionary
		if step == null or not step.has("socket"):
			continue
		var node := QuestSocket.first_of(StringName(String(step["socket"])), get_tree())
		if node != null:
			var at := node.global_position
			step["at"] = [at.x, at.y, at.z]


## Every job ends back with whoever gave it: a `payday` step after the work,
## where talking to them pays the job ([method server_talked]). Jobs with a
## brief send the worker back to that spot and name (Lenny stays Lenny); the
## talk-less yard jobs have their caller wait beside the last drop
## (`beside`, so the giver never spawns on the worker standing at the
## marker), else on the `job_giver` socket nearest [param from]. Added when
## a job is taken, and to jobs loaded from saves made before it.
func _add_payday(job: Dictionary, from: Vector3 = Vector3.ZERO) -> void:
	var steps: Array = job.get("steps", [])
	if steps.is_empty() or String((steps.back() as Dictionary).get("kind", "")) == PAYDAY:
		return
	var giver: Dictionary = Catalog.template(StringName(String(job.get("template", "")))).get("giver", {})
	var pay := {"kind": PAYDAY, "count": 1, "key": "interact",
		"role": String(giver.get("role", "Contact")),
		"line": String(giver.get("paid_line", Catalog.PAID_LINE))}
	var first: Dictionary = steps[0]
	var who := ""
	if String(first.get("kind", "")) == "talk":
		who = String(first.get("name", ""))
		pay["at"] = (first.get("at", []) as Array).duplicate()
		pay["yaw"] = float(first.get("yaw", 0.0))
		if bool(first.get("fixed", false)):
			pay["fixed"] = true
	else:
		for i in range(steps.size() - 1, -1, -1):
			var last: Dictionary = steps[i]
			if last.has("at"):
				pay["at"] = (last["at"] as Array).duplicate()
				pay["beside"] = true
				if last.has("socket"):
					pay["socket"] = last["socket"]  # follows the salvage yard if it moves
				break
		if not pay.has("at"):
			var spot := _nearest_socket(Catalog.JOB_GIVER, Catalog.GIVER_FALLBACK, from)
			if spot.is_empty():
				return  # nowhere to stand anyone: the job ends on its work, as before
			pay["at"] = spot["at"]
			pay["yaw"] = float(spot["yaw"])
	if who.is_empty():
		who = Catalog.GIVER_NAMES[randi() % Catalog.GIVER_NAMES.size()]
	_name_payday(pay, who)
	steps.append(pay)


## The payday row's giver [param who]: tracker and phone text, pin label.
func _name_payday(step: Dictionary, who: String) -> void:
	step["name"] = who
	step["text"] = "Go see %s to get paid" % who
	step["mark"] = "%s (%s)" % [who, String(step.get("role", "Contact"))]


## Where a talk or payday giver stands: {at, yaw}. A `beside` payday stands
## [constant PAYDAY_BESIDE] off its spot on the navmesh, facing it.
func _giver_spot(step: Dictionary) -> Dictionary:
	var at := _vec(step.get("at", []))
	if not bool(step.get("beside", false)):
		return {"at": at, "yaw": float(step.get("yaw", 0.0))}
	var spot := NpcNav.closest_point_cached(at + Vector3(PAYDAY_BESIDE, 0.0, 0.0))
	if spot.distance_to(at) > PAYDAY_BESIDE * 2.0:
		spot = at  # no walkable ground beside it: on the spot itself
	var look := at - spot
	return {"at": spot, "yaw": atan2(-look.x, -look.z)}


## Host: the payday giver is dead (shot, or a placed broker gone). Somebody
## from the same outfit covers the money on the `job_giver` socket nearest the
## worker, away from the body ([param dead_at]), under a new name; the pay
## is never lost and the body stays where it fell.
func _stand_in(key: String, step: Dictionary, dead_at: Vector3) -> void:
	_set_piece(key, "giver", null)
	var player := _worker(key)
	var from := player.global_position if player != null else dead_at
	# Never on another job's giver either ([method _claims]); the body counts as one.
	var claims := _claims(key)
	(claims["people"] as Array).append(dead_at)
	var spot := _free_giver(from, claims)
	if spot.is_empty():
		spot = {"at": [dead_at.x, dead_at.y, dead_at.z], "yaw": float(step.get("yaw", 0.0))}
	var dead := String(step.get("name", "Your contact"))
	# Somebody else: their own body, kept for the rest of the job.
	job_of(key).erase("giver_body")
	var names := Catalog.GIVER_NAMES.filter(func(n: String) -> bool: return n != dead)
	var who: String = names[randi() % names.size()]
	step["at"] = spot["at"]
	step["yaw"] = float(spot["yaw"])
	step.erase("fixed")
	step.erase("beside")
	step.erase("socket")
	step["line"] = Catalog.STAND_IN_LINE % dead
	_name_payday(step, who)
	_toast_key(key, "%s is dead. %s has your money now." % [dead, who], false)
	_changed()


func _pick_spot(socket: StringName, fallback: Array[StringName], avoid: Array) -> Vector3:
	var spots := _pick_spots(socket, fallback, 1, avoid)
	return spots[0] if not spots.is_empty() else Vector3.ZERO


func _pick_spots(socket: StringName, fallback: Array[StringName], count: int, avoid: Array) -> Array[Vector3]:
	var pool: Array[Vector3] = []
	var ids: Array[StringName] = [socket]
	if QuestSocket.all_of(socket, get_tree()).is_empty():
		ids = fallback
	for id: StringName in ids:
		for node: Node3D in QuestSocket.all_of(id, get_tree()):
			var at := node.global_position
			if at == Vector3.ZERO or pool.has(at) or avoid.has(at):
				continue
			pool.append(at)
	pool.shuffle()
	return pool.slice(0, mini(count, pool.size()))


# --------------------------------------------------------------------------
# Markers (each peer, its own job only)
# --------------------------------------------------------------------------

## Steps that stand a [JobMarker] on their spot. Talk steps have the giver
## instead, load steps the van.
func _wants_marker(step: Dictionary) -> bool:
	return step.has("at") and ["pickup", "drop", "unload"].has(String(step.get("kind", "")))


func _sync_markers() -> void:
	var want := ""
	var job := active()
	var step := _step_of(job)
	var host := _marker_host()
	if _wants_marker(step) and host != null:
		want = "Job%d_%d" % [int(job.get("uid", 0)), int(job.get("step", 0))]
	for child: Node in _all_markers():
		if String(child.name) != want:
			child.queue_free()
	if want.is_empty() or host == null or host.has_node(NodePath(want)):
		return
	var marker := JobMarker.new()
	marker.name = want
	marker.set_meta(&"quest_no_save", true)
	marker.setup(int(job.get("uid", 0)), int(job.get("step", 0)),
		StringName(step.get("kind", "drop")), String(step.get("mark", "Job")),
		QuestLog.WAYPOINT_YELLOW)
	host.add_child(marker)
	marker.global_position = _vec(step["at"])


func _marker_host() -> Node:
	if WorldRuntime.current != null and WorldRuntime.current.is_inside_tree():
		return WorldRuntime.current
	return _markers


## This peer's job marker stands (a cached ref; the world scan of
## [method _live_marker] runs only when the step changed or the ref died).
func _marker_live() -> bool:
	var job := active()
	var at := Vector2i(int(job.get("uid", 0)), int(job.get("step", 0)))
	if at == _marker_at and is_instance_valid(_marker_ref) and _marker_ref.is_inside_tree() \
			and not _marker_ref.is_queued_for_deletion():
		return true
	_marker_ref = _live_marker()
	_marker_at = at
	return _marker_ref != null


func _live_marker() -> JobMarker:
	var job := active()
	var want := "Job%d_%d" % [int(job.get("uid", 0)), int(job.get("step", 0))]
	for child: Node in _all_markers():
		if String(child.name) == want:
			return child as JobMarker
	return null


func _all_markers() -> Array[Node]:
	var out: Array[Node] = []
	if _markers != null:
		out.append_array(_markers.get_children())
	if WorldRuntime.current != null:
		for child: Node in WorldRuntime.current.get_children():
			if child is JobMarker:
				out.append(child)
	return out


# --------------------------------------------------------------------------
# Save / replication
# --------------------------------------------------------------------------

## `world` names the world scene the running jobs were taken in: their steps
## hold world positions (`at`, locksmith `doors`), so a save loaded in
## another world drops them quietly (the board totals stay). Untagged saves
## come from the default map.
func to_save_dict() -> Dictionary:
	return {"jobs": _jobs.duplicate(true), "done": _done, "earned": _earned,
		"next_uid": _next_uid, "world": SaveGame.world_scene}


func from_save_dict(data: Dictionary) -> void:
	_jobs.clear()
	var same_world := String(data.get("world", SaveGame.LEGACY_WORLD)) == SaveGame.world_scene
	var rows: Variant = data.get("jobs", {}) if same_world else {}
	if typeof(rows) == TYPE_DICTIONARY:
		for key: Variant in rows:
			var job: Variant = rows[key]
			if typeof(job) == TYPE_DICTIONARY and not ((job as Dictionary).get("steps", []) as Array).is_empty() \
					and _template_live(job as Dictionary):
				_jobs[String(key)] = (job as Dictionary).duplicate(true)
	# Older saves had one household job: it goes to the host.
	var old: Variant = data.get("active", {})
	if same_world and typeof(old) == TYPE_DICTIONARY and not ((old as Dictionary).get("steps", []) as Array).is_empty() \
			and _template_live(old as Dictionary):
		_jobs[_key_of_peer(NetUtil.SERVER_ID)] = (old as Dictionary).duplicate(true)
	_done = maxi(0, int(data.get("done", 0)))
	_earned = maxi(0, int(data.get("earned", 0)))
	_next_uid = maxi(_next_uid, int(data.get("next_uid", 1)))
	for job: Variant in _jobs.values():
		_next_uid = maxi(_next_uid, int((job as Dictionary).get("uid", 0)) + 1)
		_follow_drop_sockets(job as Dictionary)
		_upgrade_collect(job as Dictionary)
		_cap_locksmith(job as Dictionary)
		_add_payday(job as Dictionary)
	_offers.clear()
	_refresh_left = 0.0
	_split_pending = not _jobs.is_empty()
	if _split_pending and _world_up():
		_split_saved_doors()
	_changed()


## Older saves counted ATMs cracked / dumpsters searched before the drop:
## that step becomes a `collect` of the drop's item, so the parts held count.
func _upgrade_collect(job: Dictionary) -> void:
	var steps: Array = job.get("steps", [])
	for i in range(steps.size() - 1):
		var work: Dictionary = steps[i]
		var drop: Dictionary = steps[i + 1]
		var kind := StringName((work.get("spec", {}) as Dictionary).get("kind", &""))
		if String(work.get("kind", "")) != "objective" or not [&"atm", &"search"].has(kind) \
				or String(drop.get("kind", "")) != "drop":
			continue
		var item := StringName(String(drop.get("item", "")))
		var tokens: Array = (work["spec"] as Dictionary).get("waypoints", [])
		steps[i] = _collect_row(item, int(drop.get("count", 1)),
			"Crack ATMs for electrical parts" if kind == &"atm" else "Search dumpsters for %s" \
				% ItemDB.display_name(item).to_lower(), String(work.get("mark", "")), tokens)
		if int(job.get("step", 0)) == i:
			job["have"] = 0


## Older saves rolled locksmith jobs with up to 4 doors: the door step keeps
## the doors already picked and is cut to [constant JobsCatalog.LOCKSMITH_MAX_DOORS],
## and the pay is never below the new price for that many doors. A job with
## the cap already picked keeps its last door (it finishes on that pick).
func _cap_locksmith(job: Dictionary) -> void:
	if String(job.get("template", "")) != "locksmith":
		return
	var cap := Catalog.LOCKSMITH_MAX_DOORS
	for step: Variant in job.get("steps", []):
		var spec: Dictionary = (step as Dictionary).get("spec", {})
		if StringName(spec.get("kind", &"")) != &"door_pick":
			continue
		var doors: Array = spec.get("doors", [])
		if doors.size() <= cap or (job.get("doors_done", []) as Array).size() >= cap:
			return
		var keep: Array = doors.filter(func(d: Variant) -> bool: return door_done(job, _vec(d)))
		for d: Variant in doors:
			if keep.size() >= cap:
				break
			if not keep.has(d):
				keep.append(d)
		spec["doors"] = keep
		spec["count"] = keep.size()
		(step as Dictionary)["count"] = keep.size()
		(step as Dictionary)["text"] = "Pick %d locked doors" % keep.size()
		job["pay"] = maxi(int(job.get("pay", 0)), Catalog.locksmith_pay_span(keep.size()).x)
		return


## A saved job whose kind was taken off the board (the workshop craft order)
## is dropped on load.
func _template_live(job: Dictionary) -> bool:
	var id := StringName(String(job.get("template", "")))
	return id == &"" or not Catalog.template(id).is_empty()


## What [param peer] receives: its own job, or the crew job it is on
## (`lead` false for a crewmate), and the shared board.
func _state_for(peer: int) -> Dictionary:
	var own := _key_of_peer(peer)
	var key := _job_key(own)
	var held: Array = []
	for at: Vector3 in held_doors(key):
		held.append([at.x, at.y, at.z])
	return {"mine": _jobs.get(key, {}), "lead": key == own, "offers": _offers, "done": _done,
		"earned": _earned, "refresh": _refresh_left, "held": held}


func _changed() -> void:
	_lockout_dirty = true
	_sync_markers()
	jobs_changed.emit()
	_push_state()


func _push_state() -> void:
	if not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	for peer: int in multiplayer.get_peers():
		_apply_state.rpc_id(peer, _state_for(peer))


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1 or multiplayer.multiplayer_peer == null:
		return
	# A late joiner on no job of their own is on the crew's job.
	server_join_crew(_key_of_peer(peer_id), peer_id)
	_apply_state.rpc_id(peer_id, _state_for(peer_id))


func _on_session_ended(_reason: String) -> void:
	for child: Node in _all_markers():
		child.queue_free()
	_live.clear()
	_vans_leaving.clear()
	_mine.clear()
	_held.clear()
	_lead = true


@rpc("authority", "call_remote", "reliable")
func _apply_state(data: Dictionary) -> void:
	var row: Variant = data.get("mine", {})
	_mine = (row as Dictionary).duplicate(true) if typeof(row) == TYPE_DICTIONARY else {}
	_lead = bool(data.get("lead", true))
	var held: Variant = data.get("held", [])
	_held = (held as Array).duplicate(true) if typeof(held) == TYPE_ARRAY else []
	var list: Variant = data.get("offers", [])
	_offers = (list as Array).duplicate(true) if typeof(list) == TYPE_ARRAY else []
	_done = int(data.get("done", 0))
	_earned = int(data.get("earned", 0))
	_refresh_left = float(data.get("refresh", 0.0))
	_sync_markers()
	jobs_changed.emit()


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

static func _vec(raw: Variant) -> Vector3:
	if raw is Vector3:
		return raw
	if typeof(raw) == TYPE_ARRAY and (raw as Array).size() >= 3:
		var a: Array = raw
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3.ZERO


func _toast_why(why: String, player: Player) -> void:
	if why.is_empty():
		return
	if player == null or player.is_local:
		UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)
	else:
		_toast_one(player.peer_id, why, false)


## Toast everybody on the job under [param key] (solo: its owner only).
func _toast_key(key: String, text: String, good: bool) -> void:
	_toast_players(_crew_players(key), text, good)


func _toast_players(players: Array[Player], text: String, good: bool) -> void:
	for player: Player in players:
		_toast_one(player.peer_id, text, good)


func _toast_one_player(player: Player, text: String, good: bool) -> void:
	if player != null:
		_toast_one(player.peer_id, text, good)


func _announce_key(key: String, id: StringName, text: String) -> void:
	if QuestLog == null:
		return
	for player: Player in _crew_players(key):
		QuestLog.announce_to(player.peer_id, id, text)


func _toast_one(peer: int, text: String, good: bool) -> void:
	if peer == multiplayer.get_unique_id() or multiplayer.multiplayer_peer == null:
		UIManager.toast(text, UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN, 2.4)
	else:
		_rpc_toast.rpc_id(peer, text, good)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String, good: bool) -> void:
	UIManager.toast(text, UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN, 2.6)


## Cash the giver still holds for [param job]: the whole offer. Trash bags
## used to pay as they went in (`paid`); a job saved back then owes the rest.
static func _owed(job: Dictionary) -> int:
	return maxi(0, int(job.get("pay", 0)) - int(job.get("paid", 0)))


# --------------------------------------------------------------------------
# Giver, van and boxes (host, one set per job)
# --------------------------------------------------------------------------

func _piece(key: String, what: String) -> Variant:
	var row: Dictionary = _live.get(key, {})
	var held: Variant = row.get(what)
	if what == "boxes":
		return held if held is Array else []
	return held if held != null and is_instance_valid(held) else null


## Host: [param what] for job [param key] failed lately and waits out its
## retry ([constant ENSURE_RETRY_MS]).
func _ensure_waits(key: String, what: String) -> bool:
	var row: Dictionary = _live.get(key, {})
	return Time.get_ticks_msec() < int(row.get("retry_at_" + what, 0))


## Host: notes how the last try to put [param what] up for job [param key] went.
func _ensure_missed(key: String, what: String, missed: bool) -> void:
	if not _live.has(key):
		_live[key] = {}
	var row: Dictionary = _live[key]
	if not missed:
		row.erase("retry_at_" + what)
		row.erase("retry_ms_" + what)
		return
	var wait := mini(int(row.get("retry_ms_" + what, ENSURE_RETRY_MS / 2)) * 2, ENSURE_RETRY_MAX_MS)
	row["retry_ms_" + what] = wait
	row["retry_at_" + what] = Time.get_ticks_msec() + wait


func _set_piece(key: String, what: String, value: Variant) -> void:
	if not _live.has(key):
		_live[key] = {}
	(_live[key] as Dictionary)[what] = value


## The brief [param player]'s giver speaks, or "" when there is none for them.
func giver_line(player: Player) -> String:
	var step := _step_of(job_for(player))
	if String(step.get("kind", "")) == PAYDAY:
		return String(step.get("line", Catalog.PAID_LINE))
	if String(step.get("kind", "")) != "talk":
		return ""
	if String(job_for(player).get("template", "")) == "hitman":
		var steps: Array = job_for(player).get("steps", [])
		var gear: Dictionary = steps[1] if steps.size() > 1 else {}
		if bool(step.get("fixed", false)) and String(gear.get("kind", "")) == "gear" \
				and has_gear(player, gear):
			return "You came strapped. Good, saves me the small talk. His address is on your phone. Anyone sees you, they call the cops, and the cops shoot."
		if not bool(step.get("fixed", false)) and _carries_gun(player):
			return "You're already carrying, so just rounds from me. I sent you where he hangs out. Keep it quiet: anyone who sees you will dial the cops."
	return String(step.get("line", ""))


## What a placed giver says to [param player] when there is no brief for
## them: no job of his, or one already past the talk.
func fixed_idle_line(template: StringName, player: Player) -> String:
	var job := job_for(player)
	if StringName(String(job.get("template", ""))) != template:
		return "I don't know you. You want work, check your phone like everybody else, genius."
	var step := _step_of(job)
	# Gear already in the bag: the step ticks over on the next pass.
	if String(step.get("kind", "")) == "gear" and not has_gear(player, step):
		return "Piece and rounds, from the counter. I don't do layaway."
	return "Why are you still standing here? You got the address."


## Host: the giver was told "got it". Hands over the job's items, parks the
## van for van jobs, and moves on to the real work. On the payday step the
## worker took the money instead: the job pays out and ends ([method _finish]).
func server_talked(player: Player) -> bool:
	if not NetUtil.is_server(self) or player == null:
		return false
	var key := job_key_for(player)
	var step := _step_of(job_of(key))
	if String(step.get("kind", "")) == PAYDAY:
		_advance(key, player)
		return true
	if String(step.get("kind", "")) != "talk":
		return false
	_hand_over(player, step.get("gives", []))
	_advance(key)
	if not _jobs.has(key):
		return true
	# Came strapped: the gear step after the brief ticks off right away.
	var next := _step_of(job_of(key))
	if String(next.get("kind", "")) == "gear" \
			and _crew_players(key).any(func(p: Player) -> bool: return has_gear(p, next)):
		_advance(key)
	_ensure_van(key)
	if String(job_of(key).get("template", "")) == "courier":
		_ensure_boxes(key)
	if String(job_of(key).get("template", "")) == "locksmith":
		_relock_doors(key)
	if String(job_of(key).get("template", "")) == "taxi":
		TaxiShift.announce_next(key)
	return true


## Host: [param gives] ([[item id, count], ...]) into [param player]'s
## pockets, the overflow on the ground at their feet. An armed player gets
## no second gun (hitman briefs from older saves hand one out).
func _hand_over(player: Player, gives: Array) -> void:
	for row: Variant in gives:
		var pair: Array = row
		var id := StringName(pair[0])
		var count := int(pair[1])
		var item := ItemDB.get_item(id)
		if item != null and item.is_gun() and _carries_gun(player):
			continue
		WorldRuntime.give_or_drop(player, id, count)


## Any gun in [param player]'s pockets or hotbar.
static func _carries_gun(player: Player) -> bool:
	var inv := player.inventory if player != null else null
	if inv == null:
		return false
	for i in inv.slots.size():
		var held := ItemDB.get_item(inv.slot_id(i))
		if held != null and held.is_gun():
			return true
	return false


## Host: true while a taken Door Locksmith job pins the entry door of
## [param building]'s flat [param apt] (the tenant is locked out, QC #25).
## [ApartmentResidents] keeps that flat empty: nobody spawns there or walks
## home into it, and an idle tenant already in goes. It frees up the moment
## the doors are picked (the worker goes for the money), or the job fails or
## is dropped (every path runs [method _changed]).
func flat_locked_out(building: Node, apt: int) -> bool:
	if apt < 0 or building == null or _jobs.is_empty():
		return false
	if _lockout_dirty:
		_rebuild_lockout()
	var flats: Variant = _lockout.get(building.get_instance_id())
	return flats != null and (flats as Dictionary).has(apt)


func _rebuild_lockout() -> void:
	_lockout_dirty = false
	_lockout.clear()
	for job: Variant in _jobs.values():
		if String((job as Dictionary).get("template", "")) != "locksmith":
			continue
		# Doors still to pick only: on the way back for the money the tenants are home.
		var steps: Array = (job as Dictionary).get("steps", [])
		for i in range(int((job as Dictionary).get("step", 0)), steps.size()):
			var spec: Dictionary = (steps[i] as Dictionary).get("spec", {})
			if StringName(spec.get("kind", &"")) != &"door_pick":
				continue
			for raw: Variant in spec.get("doors", []):
				var flat := flat_of_door(door_at(_vec(raw)))
				if flat.is_empty():
					continue  # a lock-up or shop door: nobody lives behind it
				var id := (flat["building"] as Node).get_instance_id()
				var flats: Dictionary = _lockout.get(id, {})
				flats[int(flat["apt"])] = true
				_lockout[id] = flats


## The flat whose entry door [param door] is: {building, apt}, or {} for a
## door that is not a [BuildingInterior] flat's (lock-ups, shops).
static func flat_of_door(door: Node) -> Dictionary:
	var node := door.get_parent() if door != null else null
	while node != null and not (node is BuildingInterior):
		node = node.get_parent()
	var building := node as BuildingInterior
	if building == null:
		return {}
	for apt in building.apartment_count():
		if building.apartment_doors(apt).has(door):
			return {"building": building, "apt": apt}
	return {}


## Locksmith: every pinned door starts shut and locked.
func _relock_doors(key: String) -> void:
	var spec: Dictionary = _step_of(job_of(key)).get("spec", {})
	for raw: Variant in spec.get("doors", []):
		var door := door_at(_vec(raw))
		if door != null and door.has_method(&"server_relock"):
			door.call(&"server_relock")


func _tick_world(delta: float) -> void:
	_release_vans()
	for key: Variant in _live.keys():
		if not _jobs.has(key) or _worker(String(key)) == null:
			_clear_world(String(key))
	_world_tick -= delta
	var checks := _world_tick <= 0.0
	if checks:
		_world_tick = 0.25
		_prune_crews()
	for raw: Variant in _jobs.keys():
		var key := String(raw)
		if not _jobs.has(key) or _worker(key) == null:
			continue
		var job := job_of(key)
		var step := _step_of(job)
		var kind := String(step.get("kind", ""))
		if kind == "talk" or kind == PAYDAY:
			if not bool(step.get("fixed", false)):
				var giver := _piece(key, "giver") as Npc
				if kind == PAYDAY and giver != null and giver.is_dead():
					_stand_in(key, step, giver.global_position)
					continue
				_ensure_giver(key, step)
			elif checks:
				var placed := fixed_giver(StringName(String(job.get("template", ""))))
				if placed == null or placed.is_dead():
					if kind == PAYDAY:
						_stand_in(key, step, placed.global_position if placed != null else _vec(step.get("at", [])))
						continue
					# Somebody shot the broker: the contract stands, the brief is skipped.
					_toast_key(key, "%s's dead. The contract still stands." % String(step.get("name", "The broker")), false)
					_advance(key)
					continue
		elif _piece(key, "giver") != null:
			_dismiss_giver(key)
		if kind == "hit":
			# Crew: the contract is off once everybody on it is down. Downed
			# outside a heist is not out yet: a revive keeps the contract.
			if _crew_players(key).all(func(p: Player) -> bool: return p.is_dead() and not p.is_session_downed()):
				_fail(key, HIT_DOWN_LINE, HIT_DOWN_REASON)
				continue
			var mark := _ensure_target(key, step)
			if mark != null and mark.is_dead():
				_set_piece(key, "target", null)
				_advance(key)
				continue
		if int(job.get("step", 0)) > 0:
			_ensure_van(key)
			if String(job.get("template", "")) == "courier":
				_ensure_boxes(key)
		if not checks:
			continue
		if _sync_gear_met(key):
			_changed()
		if String(job.get("template", "")) == "taxi" and int(job.get("step", 0)) > 0:
			TaxiShift.tick(key, job, step, 0.25)
			if not _jobs.has(key):
				continue
		match kind:
			"load":
				_tick_load(key, step)
			"unload":
				_tick_unload(key, step)
			"van_return":
				_tick_van_return(key, step)
			"gear":
				if _crew_players(key).any(func(p: Player) -> bool: return has_gear(p, step)):
					_advance(key)
			"collect":
				_tick_collect(key, step)
				if _jobs.has(key) and String(_step_of(job_of(key)).get("kind", "")) == "collect":
					_tick_picks(key)
			"drop":
				_tick_short(key)


func _ensure_giver(key: String, step: Dictionary) -> void:
	if _piece(key, "giver") != null or _ensure_waits(key, "giver"):
		return
	var spot := _giver_spot(step)
	var claims := _claims(key)
	if not _clear_of(spot["at"] as Vector3, claims):
		spot = _respot_giver(key, step, spot, claims)
	# `job_uid` / `job_step` ride the spawn payload, so every peer's copy
	# knows whose giver it is, for which step, and pins it where it stands
	# ([method step_person]). The body and look are the job's own
	# ([method giver_body]): the payday giver is the brief's giver again.
	var body := giver_body(key, String(step.get("name", "")))
	var giver := WorldRuntime.spawn_npc(&"job_giver", spot["at"] as Vector3, 0.0, Catalog.GIVER_SCENE,
		String(body["model"]), NodePath(), 0.0,
		{"client": String(step.get("name", "Contact")), "yaw": float(spot["yaw"]),
			"giver_look": String(body["look"]),
			"job_uid": int(job_of(key).get("uid", 0)), "job_step": int(job_of(key).get("step", 0))}) as Node3D
	if giver != null:
		giver.set_meta(&"job_key", key)
	_set_piece(key, "giver", giver)
	_ensure_missed(key, "giver", giver == null)


## Host: the spawned giver's body for job [param key], {model, look}: the
## GLB and the [CharacterLook] JSON, rolled when the job's first giver
## spawns and kept on the job (saved with it, so a save without one rolls it
## once on load). Every giver spawn of that job wears it: the brief's giver
## and whoever waits for the payday are the same person, on every peer
## (both ride the spawn payload). A stand-in ([method _stand_in]) is a new one.
## The GLB is a skin of the giver's sex ([param who], else the current step's
## name; [method JobsCatalog.body_for]): a kept body that does not fit the
## name (a save from before 0.14.7) is rolled again, once, and kept.
func giver_body(key: String, who: String = "") -> Dictionary:
	var job := job_of(key)
	if who.is_empty():
		who = String(_step_of(job).get("name", ""))
	var body: Dictionary = job.get("giver_body", {})
	var model := String(body.get("model", ""))
	if model.is_empty() or not ResourceLoader.exists(model) or not Catalog.body_fits(model, who):
		body = {"model": Catalog.body_for(who),
			"look": CharacterLook.to_json(CharacterLook.random())}
		if not job.is_empty():
			job["giver_body"] = body
			_changed()
	return {"model": String(body["model"]), "look": String(body.get("look", ""))}


## Host: [param step]'s giver spot is held by another job (an older save,
## or a player back after somebody else took their socket): the nearest free
## one instead (van jobs: by the van; a `beside` payday: round its drop),
## written into the step so pins and tracker follow. A payday on the brief's
## spot moves with it. Keeps [param spot] when nothing is free.
func _respot_giver(key: String, step: Dictionary, spot: Dictionary, claims: Dictionary) -> Dictionary:
	var job := job_of(key)
	var free := {}
	if not (job.get("van", []) as Array).is_empty():
		free = _giver_by_van({"at": job["van"], "yaw": float(job.get("van_yaw", 0.0))}, claims)
	elif bool(step.get("beside", false)):
		var drop := _vec(step.get("at", []))
		var stand := _free_stand(drop, 0.0, claims)
		if stand != Vector3.INF:
			var look := drop - stand
			free = {"at": [stand.x, stand.y, stand.z], "yaw": atan2(-look.x, -look.z)}
	else:
		free = _free_giver(spot["at"] as Vector3, claims)
	if free.is_empty():
		return spot
	var old := _vec(step.get("at", []))
	for raw: Variant in job.get("steps", []):
		var row := raw as Dictionary
		if not is_same(row, step) and String(row.get("kind", "")) == PAYDAY and not bool(row.get("beside", false)) \
				and _vec(row.get("at", [])).distance_to(old) < 0.5:
			row["at"] = free["at"]
			row["yaw"] = float(free["yaw"])
	step["at"] = free["at"]
	step["yaw"] = float(free["yaw"])
	step.erase("beside")
	step.erase("socket")
	_changed()
	return {"at": _vec(free["at"]), "yaw": float(free["yaw"])}


func _dismiss_giver(key: String) -> void:
	var giver: Variant = _piece(key, "giver")
	if giver != null:
		if (giver as Node).has_method("begin_leave"):
			(giver as Node).call("begin_leave")
		else:
			(giver as Node).queue_free()
	_set_piece(key, "giver", null)


func _ensure_van(key: String) -> void:
	if _piece(key, "van") != null or _ensure_waits(key, "van"):
		return
	var job := job_of(key)
	var at := _vec(job.get("van", []))
	var wants := bool(Catalog.template(StringName(job.get("template", ""))).get("van", false))
	# A van job taken before it had a parking spot (older save), or one whose
	# spot another job's van now holds (an older save, a player back after
	# somebody parked there): the nearest free spot. The pins follow.
	var claims := _claims(key) if wants or at != Vector3.ZERO else {}
	if (at == Vector3.ZERO and wants) or (at != Vector3.ZERO and not _clear_of(at, claims, true)):
		var worker := _worker(key)
		var spot := _free_van(at if at != Vector3.ZERO else (worker.global_position if worker != null
			else Vector3.ZERO), claims)
		if not spot.is_empty():
			_set_van_spot(job, spot)
			at = _vec(spot["at"])
	if at == Vector3.ZERO:
		if wants:
			_ensure_missed(key, "van", true)
		return
	# A template's own `vehicle` and `paint` (the Taxi Driver's cab), else the base van.
	var row := Catalog.template(StringName(String(job.get("template", ""))))
	var state := {"unlocked": true}
	if row.has("paint"):
		state["paint"] = String(row["paint"])
	var van := WorldRuntime.spawn_saved_vehicle(String(row.get("vehicle", Catalog.VAN_SCENE)),
		at + Vector3.UP * 0.6, float(job.get("van_yaw", 0.0)), -1, state) as Vehicle
	_ensure_missed(key, "van", van == null)
	if van == null:
		return
	van.set_meta(&"quest_no_save", true)
	_set_piece(key, "van", van)
	job["van_name"] = String(van.name)
	# Deferred: the van builds its wheels in _ready.
	van.park_on_ground.call_deferred(at, float(job.get("van_yaw", 0.0)))
	_open_van.call_deferred(van)
	_changed()


func _open_van(van: Vehicle) -> void:
	await get_tree().create_timer(0.8).timeout
	if is_instance_valid(van) and NetUtil.is_server(self):
		van.server_open_cargo(true)


## One box per delivery still to make, set down beside the van's sliding side
## door ([method box_spots]). Boxes with no clear, reachable spot near the van
## start stowed in its cargo bay, never inside a wall or a building.
func _ensure_boxes(key: String) -> void:
	var van := _piece(key, "van") as Vehicle
	if van == null:
		return
	var boxes: Array = (_piece(key, "boxes") as Array).filter(
		func(b: Variant) -> bool: return is_instance_valid(b))
	var job := job_of(key)
	var need := 0
	var steps: Array = job.get("steps", [])
	for i in range(int(job.get("step", 0)), steps.size()):
		if String((steps[i] as Dictionary).get("kind", "")) == "unload":
			need += 1
	if boxes.size() >= need:
		_set_piece(key, "boxes", boxes)
		return
	if _ensure_waits(key, "boxes"):
		return
	var spots := box_spots(van, need - boxes.size())
	var cargo := van.get_node_or_null(^"CargoBay") as StorageVolume
	var stowed := 0
	while boxes.size() < need:
		var free := not spots.is_empty()
		var at: Vector3 = spots.pop_front() if free else van.global_position + Vector3.UP * 1.2
		var box := WorldRuntime.spawn_store_box(&"job", Catalog.PARCEL, 1, at, van.rotation.y)
		if box == null:
			break
		if not free:
			if cargo == null or not (cargo.stow_stacked(box, stowed, StoreBox.SIZE) or cargo.stow_spawned(box)):
				# A full bay: no box rather than one stuck in the van's body.
				box.queue_free()
				break
			stowed += 1
		boxes.append(box)
	_set_piece(key, "boxes", boxes)
	_ensure_missed(key, "boxes", boxes.size() < need)


## The layout frame of [param van]'s boxes: the cargo bay's middle at the van's
## height (`mid`), the sliding door's side (`side`, the bay's +X) and the nose
## (`ahead`), the body's edges from that middle (`door`, `rear`, `far`) and the
## floor height under the van (`floor`).
func _box_frame(van: Vehicle) -> Dictionary:
	var cargo := van.get_node_or_null(^"CargoBay") as Node3D
	var frame := cargo.global_transform if cargo != null else van.global_transform
	var body := _van_box(van)
	var mid := Vector3(frame.origin.x, van.global_position.y, frame.origin.z)
	var mid_local := van.to_local(mid)
	var space := van.get_world_3d().direct_space_state
	return {
		"mid": mid,
		"side": Vector3(frame.basis.x.x, 0.0, frame.basis.x.z).normalized(),
		"ahead": Vector3(frame.basis.z.x, 0.0, frame.basis.z.z).normalized(),
		"door": body.end.x - mid_local.x,
		"rear": mid_local.z - body.position.z,
		"far": mid_local.x - body.position.x,
		"floor": _ground_y(space, van.global_position, van, van.global_position.y - 0.5),
	}


## Where a worker stands to load [param van] (ground points): just out of the
## sliding side door, and behind the rear doors. A point counts only on floor
## near the van's own, with room for a person (no wall, prop or car there).
func box_load_points(van: Vehicle) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if van == null or not van.is_inside_tree():
		return out
	var f := _box_frame(van)
	var mid: Vector3 = f["mid"]
	var floor_y := float(f["floor"])
	var space := van.get_world_3d().direct_space_state
	var person := BoxShape3D.new()
	person.size = Vector3(0.6, 1.5, 0.6)
	var probe := PhysicsShapeQueryParameters3D.new()
	probe.shape = person
	probe.collision_mask = BOX_BLOCKERS
	probe.exclude = [van.get_rid()]
	for at: Vector3 in [mid + (f["side"] as Vector3) * (float(f["door"]) + BOX_LOAD_STAND),
			mid - (f["ahead"] as Vector3) * (float(f["rear"]) + BOX_LOAD_STAND)]:
		var ground := _ground_y(space, Vector3(at.x, floor_y, at.z), van, INF)
		if ground == INF or absf(ground - floor_y) > BOX_STEP:
			continue
		var stand := Vector3(at.x, ground, at.z)
		probe.transform = Transform3D(Basis(), stand + Vector3.UP * (0.15 + person.size.y * 0.5))
		if space.intersect_shape(probe, 1).is_empty():
			out.append(stand)
	return out


## Where a courier van's [param count] boxes go (box centres, on the ground),
## nearest the sliding door first: beside the sliding side door (the cargo
## bay's +X face), [constant BOX_DOOR_CLEAR] out from the body so the door
## slides past and there is room to walk between, five to a row along the
## door (middle first); then behind the open rear doors; then further out on
## both, then the far side. Each spot needs flat ground near the van's own
## floor height, nothing solid in the box, no traffic lane
## ([method _free_box_spot]), and a worker's way to it from a load point
## with no wall between, outside every building ([method _box_reachable]).
## Fewer than [param count] when the kerb is that crowded; [method
## _ensure_boxes] stows the rest in the cargo bay.
func box_spots(van: Vehicle, count: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if van == null or not van.is_inside_tree() or count <= 0:
		return out
	var f := _box_frame(van)
	var mid: Vector3 = f["mid"]
	var side: Vector3 = f["side"]
	var ahead: Vector3 = f["ahead"]
	var floor_y := float(f["floor"])
	var space := van.get_world_3d().direct_space_state
	var loads := box_load_points(van)
	var door_rows: Array[Vector3] = []
	var back_rows: Array[Vector3] = []
	var far_rows: Array[Vector3] = []
	# A row runs the length of the door (middle first), then the next row out.
	for col in BOX_DOOR_ROWS:
		var out_dist := float(f["door"]) + BOX_DOOR_CLEAR + BOX_HALF + float(col) * BOX_SPACING
		for row: int in [0, -1, 1, -2, 2]:
			door_rows.append(mid + side * out_dist + ahead * float(row) * BOX_SPACING)
	for col in BOX_BACK_ROWS:
		var back_dist := float(f["rear"]) + BOX_REAR_CLEAR + BOX_HALF + float(col) * BOX_SPACING
		for row: int in [0, -1, 1]:
			back_rows.append(mid - ahead * back_dist + side * float(row) * BOX_SPACING)
	for col in BOX_FAR_ROWS:
		var far_dist := float(f["far"]) + BOX_DOOR_CLEAR + BOX_HALF + float(col) * BOX_SPACING
		for row: int in [0, -1, 1, -2, 2]:
			far_rows.append(mid - side * far_dist + ahead * float(row) * BOX_SPACING)
	var candidates: Array[Vector3] = []
	candidates.append_array(door_rows.slice(0, BOX_NEAR_ROWS * 5))
	candidates.append_array(back_rows.slice(0, BOX_NEAR_BACK * 3))
	candidates.append_array(door_rows.slice(BOX_NEAR_ROWS * 5))
	candidates.append_array(back_rows.slice(BOX_NEAR_BACK * 3))
	candidates.append_array(far_rows)
	var first_why := ""
	for at: Vector3 in candidates:
		var spot: Variant = _free_box_spot(space, at, van, floor_y)
		if spot != null and not _box_reachable(space, spot as Vector3, van, loads):
			spot = null
		if spot == null:
			if first_why.is_empty():
				first_why = box_spot_why
			continue
		out.append(spot as Vector3)
		if out.size() >= count:
			break
	box_spot_why = first_why
	return out


## The van body's local box (the car mods' measured bounds, else a stock van).
func _van_box(van: Vehicle) -> AABB:
	var mods := van.mods()
	if mods != null and mods.bounds().size.length() > 0.5:
		return mods.bounds()
	return AABB(Vector3(-1.1, 0.0, -2.9), Vector3(2.2, 2.4, 5.8))


## World floor height under [param at] (static world only), else [param fallback].
func _ground_y(space: PhysicsDirectSpaceState3D, at: Vector3, van: Vehicle, fallback: float) -> float:
	var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 2.0, at + Vector3.DOWN * 4.0, 1)
	query.exclude = [van.get_rid()]
	var hit := space.intersect_ray(query)
	return (hit["position"] as Vector3).y if not hit.is_empty() else fallback


## A box centre on free ground at [param at], or null: flat floor within
## [constant BOX_STEP] of the van's, nothing solid (world or car) in the box,
## clear of every traffic lane.
func _free_box_spot(space: PhysicsDirectSpaceState3D, at: Vector3, van: Vehicle,
		floor_y: float) -> Variant:
	var ray := PhysicsRayQueryParameters3D.create(
		Vector3(at.x, floor_y + 2.0, at.z), Vector3(at.x, floor_y - 2.0, at.z), 1)
	ray.exclude = [van.get_rid()]
	var hit := space.intersect_ray(ray)
	if hit.is_empty() or (hit["normal"] as Vector3).y < 0.8:
		box_spot_why = "no flat floor"
		return null
	var ground := hit["position"] as Vector3
	if absf(ground.y - floor_y) > BOX_STEP:
		box_spot_why = "floor %.2f m off the van's" % (ground.y - floor_y)
		return null
	var centre := ground + Vector3.UP * (BOX_HALF + 0.05)
	var shape := BoxShape3D.new()
	shape.size = Vector3.ONE * (BOX_HALF * 2.0)
	var probe := PhysicsShapeQueryParameters3D.new()
	probe.shape = shape
	probe.transform = Transform3D(van.global_basis, centre)
	probe.collision_mask = BOX_BLOCKERS
	probe.exclude = [van.get_rid()]
	var solid := space.intersect_shape(probe, 1)
	if not solid.is_empty():
		var other: Variant = (solid[0] as Dictionary).get("collider")
		box_spot_why = "blocked by %s" % ((other as Node).name if other is Node else "something")
		return null
	for node: Node in get_tree().get_nodes_in_group(MavsTrafficPath.GROUP):
		var lane := node as MavsTrafficPath
		if lane != null and lane.distance_to(ground) < lane.lane_width * 0.5 + BOX_LANE_CLEAR:
			box_spot_why = "in the lane of %s" % lane.name
			return null
	box_spot_why = ""
	return centre


## A worker can carry a box from [param centre] to the van: it is in no
## building's hollow ([method BuildingInterior.around]: a shape test misses a
## box wholly inside a shell, and an asleep interior has no floor or walls),
## and from one of [param loads] ([method box_load_points]) the
## [constant BOX_SIGHT_HEIGHTS] rays reach it with no wall between and, once
## the navmesh is baked, there is a walk of at most [constant BOX_WALK_DETOUR]
## times the straight line plus [constant BOX_WALK_SLACK]. Sets [member
## box_spot_why] when not.
func _box_reachable(space: PhysicsDirectSpaceState3D, centre: Vector3, van: Vehicle,
		loads: Array[Vector3]) -> bool:
	var hollow := BuildingInterior.around(centre, get_tree())
	if hollow != null:
		box_spot_why = "inside %s" % hollow.name  # NO_TRANSLATE
		return false
	var ground := centre - Vector3.UP * (BOX_HALF + 0.05)
	box_spot_why = "no load point by the van's doors" if loads.is_empty() else ""  # NO_TRANSLATE
	for stand: Vector3 in loads:
		var wall: Variant = null
		for h: float in BOX_SIGHT_HEIGHTS:
			var ray := PhysicsRayQueryParameters3D.create(stand + Vector3.UP * h, ground + Vector3.UP * h,
				BOX_SIGHT_MASK)
			ray.exclude = [van.get_rid()]
			var hit := space.intersect_ray(ray)
			if not hit.is_empty():
				wall = hit.get("collider")
				break
		if wall != null:
			box_spot_why = "%s between it and the van" % ((wall as Node).name if wall is Node else "a wall")  # NO_TRANSLATE
			continue
		if not NpcNav.is_ready():
			return true
		var path := NpcNav.find_path(stand, ground)
		var walk := NpcNav.path_length(path, stand)
		if walk <= stand.distance_to(ground) * BOX_WALK_DETOUR + BOX_WALK_SLACK:
			return true
		box_spot_why = "no walk to it from the van" if path.is_empty() else "a %.0f m walk round from the van" % walk  # NO_TRANSLATE
	return false


## Collect steps count what the worker holds right now (their own pockets on
## the host), so a cracked ATM or a searched dumpster with nothing in it
## counts for nothing, and the step moves on only with the full count held.
func _tick_collect(key: String, step: Dictionary) -> void:
	if _worker(key) == null:
		return
	var job := job_of(key)
	var held := _crew_count(key, StringName(String(step.get("item", ""))))
	if held >= maxi(1, int(step.get("count", 1))):
		_advance(key)
	elif held != int(job.get("have", 0)):
		job["have"] = held
		_changed()


## A drop right after a collect of the same item goes back to the collect
## while the worker no longer holds the full count (dropped, sold, stashed or
## lost on death), instead of sending them to the yard empty handed.
func _tick_short(key: String) -> void:
	var job := job_of(key)
	var index := int(job.get("step", 0))
	var steps: Array = job.get("steps", [])
	if _worker(key) == null or index < 1 or index >= steps.size():
		return
	var drop: Dictionary = steps[index]
	var collect: Dictionary = steps[index - 1]
	var item := StringName(String(drop.get("item", "")))
	if String(collect.get("kind", "")) != "collect" or StringName(String(collect.get("item", ""))) != item:
		return
	var held := _crew_count(key, item)
	var need := maxi(1, int(drop.get("count", 1)))
	if held >= need:
		return
	job["step"] = index - 1
	job["have"] = held
	_toast_key(key, "Short on %s: %d/%d." % [ItemDB.display_name(item), held, need], false)
	_changed()


## Box Parts (template `needs_picks`): the collect step runs on lockpicks.
## Armed once anybody on the job has held one (`picks_seen`; a full bag drops
## the handed-over picks at the worker's feet, so a job is never failed before
## they were picked up). Armed, the job fails the moment nobody on it holds a
## lockpick of any tier while the parts are still short: the last pick
## snapped in an ATM, or the picks were dropped, sold or stashed.
func _tick_picks(key: String) -> void:
	var job := job_of(key)
	if not bool(Catalog.template(StringName(String(job.get("template", "")))).get("needs_picks", false)):
		return
	var picks := 0
	for player: Player in _crew_players(key):
		picks += ItemDB.lockpicks_left(player)
	if picks > 0:
		job["picks_seen"] = true
		return
	if bool(job.get("picks_seen", false)):
		_fail(key, PICKS_LINE, PICKS_REASON)


## [param item] held by everybody on the job under [param key] (solo: the worker).
func _crew_count(key: String, item: StringName) -> int:
	var total := 0
	for player: Player in _crew_players(key):
		if player.inventory != null:
			total += player.inventory.count_of(item)
		# Carried in the hands counts as held (the drop marker takes it too).
		var hands := held_pickup(player, item)
		if hands != null:
			total += hands.count
	return total


## Boxes stowed in this job's van count towards the load.
func _tick_load(key: String, step: Dictionary) -> void:
	var van := _piece(key, "van") as Vehicle
	if van == null:
		return
	var job := job_of(key)
	var cargo := van.get_node_or_null(^"CargoBay")
	var loaded := 0
	for box: Variant in _piece(key, "boxes"):
		if is_instance_valid(box) and (box as Node).has_meta(&"cargo_hold") \
				and (box as Node).get_meta(&"cargo_hold") == cargo:
			loaded += 1
	if loaded == int(job.get("have", 0)):
		return
	job["have"] = loaded
	if loaded >= maxi(1, int(step.get("count", 1))):
		_advance(key)
	else:
		_changed()


## Van jobs: the van parked (near still) back on the spot it was taken from.
func _tick_van_return(key: String, step: Dictionary) -> void:
	var van := _piece(key, "van") as Vehicle
	if van == null or not is_instance_valid(van):
		return
	if van.global_position.distance_to(_vec(step.get("at", []))) > VAN_RETURN_RADIUS:
		return
	# A client driving owns the body: the host's copy is frozen and only the
	# streamed speed is live.
	var speed := van.linear_velocity.length() if van.is_multiplayer_authority() else absf(van.net_speed)
	if speed > VAN_RETURN_SPEED:
		return
	_advance(key)


## A box set down (not held, not in a van) inside the drop ring is delivered.
func _tick_unload(key: String, step: Dictionary) -> void:
	var drop := _vec(step.get("at", []))
	var boxes: Array = _piece(key, "boxes")
	for box: Variant in boxes:
		if not is_instance_valid(box):
			continue
		var body := box as Node3D
		if body.has_meta(&"cargo_hold") or int(body.get(&"net_carried_by")) != 0:
			continue
		var flat := Vector2(body.global_position.x - drop.x, body.global_position.z - drop.z)
		if flat.length() > Catalog.BOX_DROP_RADIUS or absf(body.global_position.y - drop.y) > 2.5:
			continue
		boxes.erase(box)
		body.queue_free()
		_advance(key)
		return


## Hitman: the mark for this job, standing at the step's spot. Their node
## name goes in the job so clients can pin them as they walk.
func _ensure_target(key: String, step: Dictionary) -> Npc:
	var held: Variant = _piece(key, "target")
	if held != null:
		return held as Npc
	if _ensure_waits(key, "target"):
		return null
	var mark := WorldRuntime.spawn_npc(&"wanderer", _vec(step.get("at", [])), 7.0,
		Catalog.HIT_TARGET_SCENE, Catalog.body_for(String(step.get("name", ""))), NodePath(), 0.0,
		{"client": String(step.get("name", "Mark")), "yaw": float(step.get("yaw", 0.0))}) as Npc
	_ensure_missed(key, "target", mark == null)
	if mark == null:
		return null
	mark.set_meta(&"job_key", key)
	mark.set_meta(&"quest_no_save", true)
	_set_piece(key, "target", mark)
	job_of(key)["target_name"] = String(mark.name)
	_changed()
	return mark


## The job's mark in this world (found by name on clients), or null.
func hit_target(job: Dictionary) -> Npc:
	var wanted := String(job.get("target_name", ""))
	if wanted.is_empty() or not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		if String(node.name) == wanted and is_instance_valid(node):
			return node as Npc
	return null


## Host: the job ends without pay. No respect is lost. Everybody on it gets a
## red JOB FAILED card (the short [param reason] over the job's title, or just
## the title without one) and the [param why] toast. The job leaves the board
## and every tracker; its giver, mark, fare, boxes and van go, and its socket
## claims with it ([method _claims] reads the running jobs).
func _fail(key: String, why: String, reason: String = "") -> void:
	var job := job_of(key)
	if job.is_empty():
		return
	var title := String(job.get("title", "Job"))
	var crew := _crew_players(key)
	_jobs.erase(key)
	_clear_world(key)
	if QuestLog != null:
		for player: Player in crew:
			if reason.is_empty():
				QuestLog.announce_milestone("JOB FAILED", title, player.peer_id)
			else:
				QuestLog.announce_milestone("JOB FAILED", reason, player.peer_id, title)
	_toast_players(crew, why, false)
	if _offers.size() < Catalog.OFFERS:
		_fill_board()
	_changed()


## Host: drop one job's live pieces. A van with someone in it leaves once empty.
func _clear_world(key: String) -> void:
	_dismiss_giver(key)
	TaxiShift.clear(key)
	var mark: Variant = _piece(key, "target")
	if mark != null and not (mark as Npc).is_dead():
		(mark as Node).queue_free()
	for box: Variant in _piece(key, "boxes"):
		if is_instance_valid(box):
			(box as Node).queue_free()
	var van: Variant = _piece(key, "van")
	if van != null:
		_vans_leaving.append(van)
	_live.erase(key)
	_release_vans()


func _release_vans() -> void:
	for van: Variant in _vans_leaving.duplicate():
		if not is_instance_valid(van):
			_vans_leaving.erase(van)
		elif not (van as Vehicle).is_occupied():
			_vans_leaving.erase(van)
			(van as Node).queue_free()
