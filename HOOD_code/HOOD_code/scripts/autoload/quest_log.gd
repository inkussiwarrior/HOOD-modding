extends Node

## Autoload: QuestLog
##
## Quest machinery. The host owns the completed flags, replicates them to every
## peer, and writes them on the household save. Content lives in
## [QuestCatalog] (the story line) and [QuestDialogue] (who says what); [Story]
## holds the polled `when` conditions and the story's world pieces. [Jobs]
## feeds its rows and pins through here so the tracker and world markers stay
## one list.

signal quests_changed
## Catalog / job objectives only. Hidden flags do not fire.
signal objective_completed(id: StringName, text: String)
## All peers (or one). The big card for a finished mission, job or gang job:
## [param title] is the kicker ("MISSION COMPLETE"), [param text] the line,
## [param sub] an optional small line under it ("" for none: a failed job's
## title under the reason it failed).
signal milestone(title: String, text: String, sub: String)
## Server. Gameplay events ([method note_event]); [Jobs] listens.
signal event_noted(event: StringName, data: Dictionary)
## All peers. HUD fades to black, then morning.
signal sleep_started
## Local. A story phone call ([QuestDialogue] `CALLS`) should ring now: an
## open row with `call` and [constant CALL_DELAY] seconds of play since. The
## phone shows it with PICK UP only and answers through [method answer_call].
signal story_call(call_id: StringName)
## Local. The player tracked or untracked [param id] on the Quests tab
## ([method set_tracked]); &"" when finished entries dropped their flag.
signal tracking_changed(id: StringName)

const SLEEP_AFTER_HOUR := 19
const SLEEP_FADE_IN := 0.55
const SLEEP_HOLD := 0.4

const Catalog := preload("res://scripts/quests/quest_catalog.gd")
const Dialogue := preload("res://scripts/quests/quest_dialogue.gd")
const CONTINUE := &"quest_continue"

const WAYPOINT_YELLOW := Color(0.96, 0.82, 0.18)
const SLEEP_HOUR := 7
## Seconds between server checks of open `when` / `keep` rows. The check only
## runs while such a row is open (see [method _refresh_watch]); otherwise
## processing is off entirely.
const STORY_TICK := 1.0
## Pins are rebuilt at most this often (ms). The HUD, compass and map all ask
## every frame and get the cached list in between.
const WAYPOINT_CACHE_MS := 250
## `{key}` in tracker text reads `_vars[key]`; these are the values before any.
const TEXT_DEFAULTS := {}
## `{key}` tokens [method fill_text] reads live, never from [member _vars].
const LIVE_TOKENS: Array[String] = ["rent", "rent_day", "first_heist"]
## Seconds of local play (gameplay focus: no crawl, creator or window up)
## before an open `call` row rings the phone.
const CALL_DELAY := 14.0
## Seconds after the new-game opening hands over ([method
## on_new_game_intro_finished]) before the open story call rings here.
const INTRO_CALL_DELAY := 2.0
## `_vars` key prefix: an `event` row's `miss` happened ([method _match_event_rows]).
const MISS_PREFIX := "miss_"
## `_vars` key prefix: an `event` row's tally toward its `count` ([method _tally]).
const COUNT_PREFIX := "count_"
## Story rows that moved behind another row: a save that finished the key but
## not the row it now waits on drops the key on load, so that row comes first
## ([method from_save_dict]). Empty today: the First Job's old "Open the
## Mission Planner" row (`heist_planner`) is gone, so its flag just drops.
const MOVED_BEHIND := {}

var _done: Dictionary = {} ## String -> true
## Small replicated + saved quest values (String -> Variant).
var _vars: Dictionary = {}
var _sleepers: Dictionary = {} ## String peer -> true
var _sleep_busy := false
## Bumped by reset(): a sleep fade begun before a reset or a new host start
## does not skip the next session's clock.
var _sleep_token := 0
## Server: objective id -> the world piece its `keep` holds (stash goods).
var _kept: Dictionary = {}
var _story_wait := 0.0
var _wp_cache: Array[Dictionary] = []
var _wp_built_ms := -100000
## Tools only (captures, smoke): extra pins merged like any system's.
var capture_pins: Array[Dictionary] = []
## Local: the story call already rung on this machine, and whether a ring is
## waiting out [constant CALL_DELAY].
var _call_rung: StringName = &""
var _call_waiting := false
## Local: when the new-game opening handed over on this machine (ticks ms), or
## -1. The open call rings [constant INTRO_CALL_DELAY] after it, once.
var _intro_handoff_ms := -1
## Local: the bag the tracker's `has_item` counts read ([method _watch_bag]),
## and those counts as last shown.
var _count_bag: Inventory
var _count_seen := ""
## Local: untracked entry ids seen in the list this session, so one that
## leaves it (finished, called off) drops its flag ([method _forget_finished]).
var _untracked_seen: Dictionary = {}
## [method story_wants_job]: heist ids the open story rows name, and the
## frame and done count they were gathered at.
var _story_jobs: Dictionary = {}
var _story_jobs_stamp := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	GameState.state_synced.connect(_notify)
	if Net != null:
		if Net.has_signal("peer_ready"):
			Net.peer_ready.connect(_on_peer_ready)
		if Net.has_signal("peer_left"):
			Net.peer_left.connect(_on_peer_left)
		# The phone hangs up when a session ends: the next one rings an open
		# call again (a client rejoining has no reset()).
		if Net.has_signal("session_ended"):
			Net.session_ended.connect(func(_reason: String) -> void:
				_call_rung = &""
				_intro_handoff_ms = -1
				_untracked_seen.clear())
	if SaveGame != null and SaveGame.has_signal("household_wiped"):
		SaveGame.household_wiped.connect(reset)
	_hook_systems.call_deferred()
	_notify()


func _hook_systems() -> void:
	if Gangs != null and Gangs.has_signal("gangs_changed") \
			and not Gangs.gangs_changed.is_connected(_notify):
		Gangs.gangs_changed.connect(_notify)
	if Heists != null and Heists.has_signal("heists_changed") \
			and not Heists.heists_changed.is_connected(_notify):
		Heists.heists_changed.connect(_notify)
	if Jobs != null and not Jobs.jobs_changed.is_connected(_notify):
		Jobs.jobs_changed.connect(_notify)
	if RealEstate != null and not RealEstate.tracking_changed.is_connected(_drop_waypoint_cache):
		RealEstate.tracking_changed.connect(_drop_waypoint_cache)


func reset() -> void:
	_clear_kept()
	_done.clear()
	_vars.clear()
	_sleepers.clear()
	_sleep_busy = false
	_sleep_token += 1
	_call_rung = &""
	_notify()
	_push_state()


func _process(delta: float) -> void:
	# The title-screen world runs offline as its own server: no household
	# ticks there (orders, spawns, polls) between sessions.
	if WorldRuntime.current == null or not Net.is_online():
		return
	_story_wait -= delta
	if _story_wait > 0.0:
		return
	_story_wait = STORY_TICK
	_tick_story()


## Server: check off open rows whose `when` passes, and keep their `keep`
## pieces in the world. Rows open strictly in order through `show_if`, so only
## the current step of each quest is ever looked at. A row's `tip` pops while
## the row is open and still to do (never for a row loaded or found done).
func _tick_story() -> void:
	var tree := get_tree()
	var open_ids: Dictionary = {}
	for quest: Dictionary in Catalog.all_quests():
		for obj: Dictionary in quest.get("objectives", []):
			if not _row_open(obj):
				continue
			var id := StringName(obj.get("id", &""))
			var when: Dictionary = obj.get("when", {})
			if not when.is_empty() and Story.check(when, tree):
				_run_on_done(obj)
				complete(id)
				continue
			# Still to do: the row's one-time tip comes with the objective.
			var tip := StringName(obj.get("tip", &""))
			if tip != &"" and NetUtil.is_server(self) and not SaveGame.has_seen_tip(tip):
				TipWindow.broadcast(tip)
			var keep: Dictionary = obj.get("keep", {})
			if keep.is_empty():
				continue
			var key := String(keep.get("key", id))
			open_ids[key] = true
			if _tick_keep(key, keep):
				_run_on_done(obj)
				complete(id)
	for key: Variant in _kept.keys():
		if not open_ids.has(key):
			_drop_kept(String(key))


## Visible on the tracker and not checked off yet.
func _row_open(obj: Dictionary) -> bool:
	var id := StringName(obj.get("id", &""))
	if id == &"" or is_done(id):
		return false
	if not meets(obj.get("show_if", [])):
		return false
	if not _meets_rank(obj.get("show_if_rank", &"")):
		return false
	if not _meets_contact(obj.get("show_if_contact", &"")):
		return false
	return _meets_jobs(obj.get("show_if_jobs", []))


## Is this catalog row on the tracker and not checked off yet? Any peer.
func objective_open(id: StringName) -> bool:
	var spec := _objective_spec(id)
	return not spec.is_empty() and _row_open(spec)


## Keeps the row's piece in the world. True once a player has walked off with
## it (the pickup left the world and somebody carries the item).
func _tick_keep(key: String, keep: Dictionary) -> bool:
	var tree := get_tree()
	if bool(keep.get("wake_resident", false)):
		Story.wake_stash_resident(tree)
	# A freed pickup reads as null, so "was it ever spawned" is the key itself.
	var spawned := _kept.has(key)
	var held: Variant = _kept.get(key)
	if spawned and is_instance_valid(held) and not (held as Node).is_queued_for_deletion():
		return false
	var item := StringName(keep.get("item", &""))
	if spawned and Story.carried(item, tree) >= int(keep.get("count", 1)):
		_kept.erase(key)
		return true
	var piece := Story.spawn_kept(keep, tree)
	if piece != null:
		_kept[key] = piece
	return false


func _drop_kept(key: String) -> void:
	var held: Variant = _kept.get(key)
	_kept.erase(key)
	if held != null and is_instance_valid(held) and (held as Node).is_inside_tree():
		(held as Node).queue_free()


func _clear_kept() -> void:
	for key: Variant in _kept.keys():
		_drop_kept(String(key))


func _run_on_done(obj: Dictionary) -> void:
	var then: Dictionary = obj.get("on_done", {})
	# The whole quest is moot (an old save that already sold a jar): every
	# row checked off silently, no banners or rewards.
	var skip: Dictionary = then.get("skip_quest_if", {})
	if not skip.is_empty() and Story.check(skip, get_tree()):
		var quest := _quest_of(StringName(obj.get("id", &"")))
		if not quest.is_empty():
			_silent_finish_quest(quest)
			_notify()
			_push_state()
			return
	if bool(then.get("tag_van", false)):
		Story.tag_driven_van(get_tree())
	var tip := StringName(then.get("tip", &""))
	if tip != &"":
		TipWindow.broadcast(tip)
	# Rows this one makes moot (a call nobody picked up), silently.
	for flag: Variant in then.get("complete", []):
		_set_done_flag(StringName(flag), true)


## Any peer: a story-relevant window opened (`ui_opened` event rows).
func report_ui(window_id: StringName) -> void:
	if window_id == &"":
		return
	if NetUtil.is_server(self):
		note_event(&"ui_opened", {"window": window_id})
	elif multiplayer.multiplayer_peer != null:
		_rpc_report_ui.rpc_id(NetUtil.SERVER_ID, window_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_report_ui(window_id: StringName) -> void:
	if NetUtil.is_server(self):
		note_event(&"ui_opened", {"window": window_id})


## Any peer: the story call ([QuestDialogue] `CALLS` id) an open `call` row
## waits on, or empty.
func ringing_call() -> StringName:
	for quest: Dictionary in Catalog.all_quests():
		for obj: Dictionary in quest.get("objectives", []):
			var call := StringName(obj.get("call", &""))
			if call != &"" and _row_open(obj):
				return call
	return &""


## Local phone: somebody picked up [param call_id]. Returns what the caller
## says; the host checks the call's `complete` rows off (first one wins).
func answer_call(call_id: StringName) -> String:
	var data := Dialogue.call_data(call_id)
	if data.is_empty():
		return ""
	if NetUtil.is_server(self):
		_server_answer(call_id)
	elif multiplayer.multiplayer_peer != null:
		_rpc_answer_call.rpc_id(NetUtil.SERVER_ID, call_id)
	return "\n\n".join(Dialogue.call_lines(call_id))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_answer_call(call_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_answer(call_id)


func _server_answer(call_id: StringName) -> void:
	if ringing_call() != call_id:
		return
	for flag: Variant in Dialogue.call_data(call_id).get("complete", []):
		complete(StringName(flag))


## Local, called once by [Boot] on the host when the new-game opening hands
## over to play (also when it is skipped or off). Tino's opening call (the
## open `call` row) rings here [constant INTRO_CALL_DELAY] seconds later
## instead of after [constant CALL_DELAY] of play, or once the window then up
## (bag, map, pause) closes ([method _phone_can_pop]). Nothing open to ring:
## nothing happens.
func on_new_game_intro_finished() -> void:
	_intro_handoff_ms = Time.get_ticks_msec()
	_watch_call()
	# Nothing waiting to ring (no call open, or it already rang): later calls
	# keep their own delays.
	if not _call_waiting:
		_intro_handoff_ms = -1


## Local: an open `call` row rings this machine's phone once, after
## [constant CALL_DELAY] seconds of real play (the character creator and the
## new-game opening do not count), or [constant INTRO_CALL_DELAY] after the
## opening's hand-off ([method on_new_game_intro_finished]). Answered
## anywhere, the row closes and it stops.
func _watch_call() -> void:
	var call := ringing_call()
	if call == &"":
		_call_rung = &""
		return
	if _call_waiting or call == _call_rung or not is_inside_tree():
		return
	_call_waiting = true
	_ring_after_delay(call)


func _ring_after_delay(call: StringName) -> void:
	var played_ms := 0
	var last := Time.get_ticks_msec()
	var delay := float(Dialogue.call_data(call).get("delay", CALL_DELAY))
	while played_ms < int(delay * 1000.0):
		await get_tree().process_frame
		var now := Time.get_ticks_msec()
		if ringing_call() != call:
			_call_waiting = false
			_intro_handoff_ms = -1
			return
		# The intro just handed over: ring a moment later, whatever the clock
		# says (the cinematic flag is not waited on), but only once the phone
		# can pop up: a ring under the bag, the map or the pause menu only
		# toasted and the phone never came up, so Tino "never called".
		if _intro_handoff_ms >= 0:
			if now - _intro_handoff_ms >= int(INTRO_CALL_DELAY * 1000.0) and _phone_can_pop():
				break
			last = now
			continue
		# The new-game opening (and its fade) is not play: the call never
		# rings over it; the hand-off after it starts the 2 s instead.
		if UIManager != null and UIManager.local_player != null and UIManager.gameplay_has_focus() \
				and not UIManager.cinematic:
			played_ms += now - last
		last = now
	_intro_handoff_ms = -1
	_call_waiting = false
	_call_rung = call
	story_call.emit(call)


## Local: a story call ringing now would pop the phone up ([method
## PhoneWindow._start_ring]): a live body, play on, and no window but the phone
## itself covering it (an open phone takes the call on its own screen).
func _phone_can_pop() -> bool:
	if UIManager == null or UIManager.local_player == null or not UIManager.gameplay_active:
		return false
	for w: JuicyWindow in UIManager.open_stack:
		if w.blocks_gameplay and w.window_id != &"phone":
			return false
	return true


## Server, from [method Player._begin_death]. A quest with `retry` that is
## past its `from` step and not finished winds back to that step: the talk
## comes back up and hands the gear out again.
func on_player_down(_player: Player = null) -> void:
	if not NetUtil.is_server(self):
		return
	var rewound := false
	for quest: Dictionary in Catalog.all_quests():
		if _rewind_quest(quest, quest.get("retry", {})):
			rewound = true
	if rewound:
		_notify()
		_push_state()


## Server: [param quest] winds back to `from` of [param spec] (`{from, line}`)
## when it is past that step and not finished: every row from `from` on is
## open again, kept pieces go, and `line` toasts every player.
func _rewind_quest(quest: Dictionary, spec: Dictionary) -> bool:
	var from := StringName(spec.get("from", &""))
	if from == &"" or not is_done(from) or _quest_objectives_done(quest):
		return false
	var past := false
	var keep_done: Array = spec.get("keep", [])
	for obj: Dictionary in quest.get("objectives", []):
		var id := StringName(obj.get("id", &""))
		if id == from:
			past = true
		if past and not keep_done.has(id):
			_set_done_flag(id, false)
			var keep: Dictionary = obj.get("keep", {})
			if not keep.is_empty():
				_drop_kept(String(keep.get("key", id)))
	var line := String(spec.get("line", ""))
	if not line.is_empty():
		for player: Player in _all_players():
			_toast_peer(player.peer_id, line)
	return true


## Server: quests whose `rewind` event (`{event: {name, key: value...}, from,
## line, unless, fallback}`) just came in wind back to `from` (a failed First
## Job run sends the crew back to "Start the heist"), unless an `unless` flag
## is done. A `fallback` (`{when, from, line}`) whose [Story] `when` fails right
## now winds back to its own earlier `from` instead (no gun left on anybody:
## back to "Buy a gun"). `rewind` may also be a list of such specs (Dirty
## Tricks: one per mission).
func _rewind_on_event(event: StringName, data: Dictionary) -> void:
	var rewound := false
	for quest: Dictionary in Catalog.all_quests():
		for listed: Dictionary in _rewind_specs(quest):
			var spec := listed
			var want: Dictionary = spec.get("event", {})
			if want.is_empty() or StringName(want.get("name", &"")) != event \
					or not _event_matches(want, data):
				continue
			if (spec.get("unless", []) as Array).any(func(flag: Variant) -> bool: return is_done(StringName(flag))):
				continue
			var fallback: Dictionary = spec.get("fallback", {})
			if not fallback.is_empty() and not Story.check(fallback.get("when", {}), get_tree()):
				spec = fallback
			if _rewind_quest(quest, spec):
				rewound = true
	if rewound:
		_notify()
		_push_state()


## Server, dev and smoke only: every story row checked off without banners or
## rewards, so tests that need the open world skip the opening. The story's
## [Unlocks] (the Mission Planner tiles) open silently too, no cards.
func dev_finish_story() -> void:
	if not NetUtil.is_server(self):
		return
	_clear_kept()
	for quest: Dictionary in Catalog.all_quests():
		_silent_finish_quest(quest)
	for talk_id: Variant in Dialogue.talk_ids():
		for flag: Variant in Dialogue.talk(StringName(talk_id)).get("complete", []):
			_set_done_flag(StringName(flag), true)
	_notify()
	_push_state()
	if Unlocks != null:
		Unlocks.refresh(false)


func has_active() -> bool:
	return not list_active().is_empty()


func is_done(id: StringName) -> bool:
	return _done.has(String(id))


func meets(flags: Array) -> bool:
	for flag: Variant in flags:
		if not is_done(StringName(flag)):
			return false
	return true


func talk_available(talk_id: StringName) -> bool:
	var data: Dictionary = Dialogue.talk(talk_id)
	if data.is_empty():
		return false
	if not meets(data.get("start_if", [])):
		return false
	var blocked: Array = data.get("block_if", [])
	if not blocked.is_empty() and meets(blocked):
		return false
	if not _meets_rank(data.get("require_rank", &"")):
		return false
	if not _meets_contact(data.get("require_contact", &"")):
		return false
	if not _meets_jobs(data.get("require_jobs", [])):
		return false
	return true


func auto_talk_id(archetype: StringName, contact: StringName = &"") -> StringName:
	return Dialogue.auto_talk_id(archetype, contact)


func talk_for_option(archetype: StringName, option_id: StringName,
		contact: StringName = &"") -> StringName:
	return Dialogue.talk_for_option(archetype, option_id, contact)


func extra_options(archetype: StringName, contact: StringName = &"") -> Array:
	return Dialogue.extra_options(archetype, contact)


func merged_options(archetype: StringName, contact: StringName = &"") -> Array:
	return Dialogue.merged_options(archetype, contact)


func continue_options() -> Array:
	return Dialogue.continue_options()


func talk_lines(talk_id: StringName) -> PackedStringArray:
	return Dialogue.lines(talk_id)


## Server: what the NPC says instead of page one when [param player] can't
## pay the talk's `consume` list. Empty = good to go.
func talk_short_line(talk_id: StringName, player: Player) -> String:
	var data: Dictionary = Dialogue.talk(talk_id)
	if data.is_empty():
		return ""
	if bool(data.get("need_room", false)) and not _grant_fits(data, player):
		return String(data.get("no_room_line", "Empty your pockets first, you can't carry all of it."))
	if (data.get("consume", []) as Array).is_empty():
		return ""
	if _consume_plan(data, player) != null:
		return ""
	return String(data.get("short_line", "You're missing something."))


## Rows of {id, count} the player would hand over, or null if they can't.
func _consume_plan(data: Dictionary, player: Player) -> Variant:
	var plan: Array = []
	var rows: Array = data.get("consume", [])
	if rows.is_empty():
		return plan
	if player == null or player.inventory == null:
		return null
	var held := {}
	for entry: Variant in rows:
		var row := entry as Dictionary
		if row == null:
			continue
		var choices: Array = row.get("any", [row])
		var picked: Dictionary = {}
		for choice: Variant in choices:
			var c := choice as Dictionary
			if c == null:
				continue
			var id := StringName(c.get("id", &""))
			var need := int(c.get("count", 1))
			var have := player.inventory.count_of(id) - int(held.get(id, 0))
			if id != &"" and have >= need:
				picked = {"id": id, "count": need}
				break
		if picked.is_empty():
			return null
		held[picked["id"]] = int(held.get(picked["id"], 0)) + int(picked["count"])
		plan.append(picked)
	return plan


func _take_consume(data: Dictionary, player: Player) -> bool:
	var plan: Variant = _consume_plan(data, player)
	if plan == null:
		return false
	for row: Dictionary in plan:
		player.inventory.remove(StringName(row["id"]), int(row["count"]))
	return true


## Server-only. Jump the household to the first step of this catalog quest.
## Earlier quests are marked done (no toasts). This quest and later ones reset.
func start_quest(quest_id: StringName) -> bool:
	if not NetUtil.is_server(self) or quest_id == &"":
		return false
	var target: Dictionary = {}
	for quest: Dictionary in Catalog.all_quests():
		if StringName(quest.get("id", &"")) == quest_id:
			target = quest
			break
	if target.is_empty():
		return false
	var past := false
	for quest: Dictionary in Catalog.all_quests():
		if StringName(quest.get("id", &"")) == quest_id:
			_clear_quest_flags(quest)
			past = true
			continue
		if past:
			_clear_quest_flags(quest)
		else:
			_silent_finish_quest(quest)
	_grant_opening_gates(target)
	_notify()
	_push_state()
	return true


## Server-only. Marks an objective done and mirrors it to every peer.
func note(objective_id: StringName) -> void:
	complete(objective_id)


# (request_note / _rpc_note are gone: no caller, and the RPC let any client
# tick off any story row for the household.)


func complete(objective_id: StringName) -> void:
	if not NetUtil.is_server(self) or objective_id == &"":
		return
	if is_done(objective_id):
		return
	_done[String(objective_id)] = true
	_announce_objective(objective_id)
	_announce_finished_quest(objective_id)
	_award_quest_respect()
	_notify()
	_push_state()


## Server: plays the OBJECTIVE COMPLETE banner on every peer for a row that
## does not live in [QuestCatalog] (job steps).
func announce(id: StringName, text: String) -> void:
	if not NetUtil.is_server(self) or text.strip_edges().is_empty():
		return
	objective_completed.emit(id, text)
	if multiplayer.multiplayer_peer != null:
		_rpc_objective_done.rpc(String(id), text)


## Server: the MISSION / JOB COMPLETE card. [param peer] 0 shows it to everyone.
## [param sub] is the small line under [param text] ("" for none).
func announce_milestone(title: String, text: String, peer: int = 0, sub: String = "") -> void:
	if not NetUtil.is_server(self) or text.strip_edges().is_empty():
		return
	var local := peer <= 0 or peer == multiplayer.get_unique_id() \
			or multiplayer.multiplayer_peer == null
	if local:
		milestone.emit(title, text, sub)
	if multiplayer.multiplayer_peer == null:
		return
	if peer <= 0:
		_rpc_milestone.rpc(title, text, sub)
	elif not local:
		_rpc_milestone.rpc_id(peer, title, text, sub)


@rpc("authority", "call_remote", "reliable")
func _rpc_milestone(title: String, text: String, sub: String) -> void:
	milestone.emit(title, text, sub)


## The last required row of a story quest just got ticked: MISSION COMPLETE.
func _announce_finished_quest(objective_id: StringName) -> void:
	for quest: Dictionary in Catalog.all_quests():
		var owns := false
		for obj: Dictionary in quest.get("objectives", []):
			if StringName(obj.get("id", &"")) == objective_id:
				owns = not bool(obj.get("optional", false))
				break
		if not owns:
			continue
		if _quest_objectives_done(quest):
			var title := String(quest.get("title", "")).strip_edges()
			announce_milestone("MISSION COMPLETE", title if not title.is_empty() else "Mission done")
		return


## Server: the OBJECTIVE COMPLETE banner on one peer only (a player's own job).
func announce_to(peer: int, id: StringName, text: String) -> void:
	if not NetUtil.is_server(self) or text.strip_edges().is_empty():
		return
	if peer == multiplayer.get_unique_id() or multiplayer.multiplayer_peer == null:
		objective_completed.emit(id, text)
	else:
		_rpc_objective_done.rpc_id(peer, String(id), text)


func finish_talk(talk_id: StringName, player: Player) -> void:
	if not NetUtil.is_server(self):
		return
	var data: Dictionary = Dialogue.talk(talk_id)
	if data.is_empty():
		return
	if bool(data.get("need_room", false)) and not _grant_fits(data, player):
		if player != null:
			_toast_peer(player.peer_id, String(data.get("no_room_line",
				"Empty your pockets first, you can't carry all of it.")))
		return
	if not _take_consume(data, player):
		if player != null:
			_toast_peer(player.peer_id, String(data.get("short_line", "Missing materials.")))
		return
	if not _grant_overflow(data, player):
		_grant(data, player)
	_grant_all(data)
	_award_talk_respect(data)
	_award_talk_cash(data, player)
	_grant_lead(data)
	for flag: Variant in data.get("complete", []):
		complete(StringName(flag))
	var tip := StringName(data.get("tip", &""))
	if tip != &"":
		TipWindow.broadcast(tip)


func list_active() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for quest: Dictionary in Catalog.all_quests():
		var rows: Array = []
		for obj: Dictionary in quest.get("objectives", []):
			if bool(obj.get("hidden", false)) or not meets(obj.get("show_if", [])):
				continue
			if not _meets_rank(obj.get("show_if_rank", &"")):
				continue
			if not _meets_contact(obj.get("show_if_contact", &"")):
				continue
			if not _meets_jobs(obj.get("show_if_jobs", [])):
				continue
			var optional := bool(obj.get("optional", false))
			var done := is_done(StringName(obj.get("id", &"")))
			if done and bool(obj.get("hide_when_done", false)):
				continue
			var text := String(obj.get("text", ""))
			if not done and _vars.has(_miss_key(obj)):
				text = String((obj.get("miss", {}) as Dictionary).get("text", text))
			text = fill_text(text)
			var progress := Vector2i(-1, -1) if done else row_progress(obj)
			if progress.y > 0:
				text += "  %d/%d" % [progress.x, progress.y]
			rows.append({
				"id": StringName(obj.get("id", &"")),
				"text": text,
				"description": fill_text(String(obj.get("description", ""))),
				"done": done,
				"optional": optional,
				# Input action the tracker draws as a keycap chip ([B]); empty = none.
				"key": StringName(obj.get("key", &"")),
			})
		if rows.is_empty():
			continue
		var required_open := false
		for row: Variant in rows:
			var entry := row as Dictionary
			if bool(entry.get("done", false)) or bool(entry.get("optional", false)):
				continue
			required_open = true
			break
		if not required_open and bool(quest.get("hide_when_complete", true)):
			continue
		out.append({
			"id": StringName(quest.get("id", &"")),
			"title": String(quest.get("title", "")),
			"description": String(quest.get("description", "")),
			"objectives": rows,
			"story": bool(quest.get("story", false)),
		})
	if Jobs != null:
		out.append_array(Jobs.tracker_entries())
	return out


## `have / need` for a row's tracker count ("Craft circuit boards  2/4"): an
## `event` row's tally toward its `count`, a plain `has_item` row (count
## over 1) read from the local player's bag with its `plus` / `paid`, or a
## counted shop condition ([method Story.progress]).
## `Vector2i(-1, -1)` when the row shows no count. Any peer.
func row_progress(obj: Dictionary) -> Vector2i:
	var need := 0
	if obj.has("event"):
		need = int(obj.get("count", 1))
		if need <= 1:
			return Vector2i(-1, -1)
		return Vector2i(mini(int(_vars.get(_count_key(obj), 0)), need), need)
	var when: Dictionary = _item_count_cond(obj)
	if StringName(when.get("kind", &"")) != &"has_item":
		# Shop counts (shelves, boxes, sales) read the replicated store rows.
		return Story.progress(when, get_tree()) if not when.is_empty() else Vector2i(-1, -1)
	need = int(when.get("count", 1))
	if need <= 1:
		return Vector2i(-1, -1)
	var player := UIManager.local_player as Player if UIManager != null else null
	var bag := player.inventory if player != null else null
	_watch_bag(bag)
	var have := Story.held(bag, StringName(when.get("item", &"")), when.get("plus", {}),
		bool(when.get("paid", false)))
	return Vector2i(mini(have, need), need)


## The row's `when`, or the first `has_item` inside its `any` (Buy empty
## jars counts the bag, or a stocked station passes it).
func _item_count_cond(obj: Dictionary) -> Dictionary:
	var when: Dictionary = obj.get("when", {})
	for sub: Variant in when.get("any", []):
		if sub is Dictionary and StringName((sub as Dictionary).get("kind", &"")) == &"has_item":
			return sub
	return when


## Local: the bag behind the tracker's `has_item` counts. A change that moves
## a shown count refreshes the tracker ([signal quests_changed]).
func _watch_bag(bag: Inventory) -> void:
	if bag == _count_bag:
		return
	if is_instance_valid(_count_bag) and _count_bag.changed.is_connected(_on_count_bag_changed):
		_count_bag.changed.disconnect(_on_count_bag_changed)
	_count_bag = bag
	_count_seen = _bag_counts()
	if bag != null:
		bag.changed.connect(_on_count_bag_changed)


func _on_count_bag_changed() -> void:
	var now := _bag_counts()
	if now == _count_seen:
		return
	_count_seen = now
	quests_changed.emit()


## The open `has_item` counts as one string, to spot a change cheaply.
func _bag_counts() -> String:
	if not is_instance_valid(_count_bag):
		return ""
	var parts := PackedStringArray()
	for quest: Dictionary in Catalog.all_quests():
		for obj: Dictionary in quest.get("objectives", []):
			var when: Dictionary = _item_count_cond(obj)
			if int(when.get("count", 1)) <= 1 or StringName(when.get("kind", &"")) != &"has_item" \
					or not _row_open(obj):
				continue
			parts.append(str(Story.held(_count_bag, StringName(when.get("item", &"")),
				when.get("plus", {}), bool(when.get("paid", false)))))
	return ",".join(parts)


func to_save_dict() -> Dictionary:
	return _serialize()


## Flags and vars only load when the current catalog still knows them, so a
## save from an older story line comes back clean.
func from_save_dict(data: Dictionary) -> void:
	_done.clear()
	var known := _known_flags()
	var flags: Array = data.get("done", []) if typeof(data.get("done")) == TYPE_ARRAY else []
	var left_out: PackedStringArray = []
	for flag: Variant in flags:
		var id := str(flag).strip_edges()
		if not id.is_empty() and known.has(id):
			_done[id] = true
		elif not id.is_empty():
			left_out.append(id)
	if not left_out.is_empty():
		print("[Save] quest steps this game does not have (a mod that is not running?): %s, left out" % ", ".join(left_out))  # NO_TRANSLATE
	for moved: StringName in MOVED_BEHIND:
		if is_done(moved) and not is_done(MOVED_BEHIND[moved]):
			_done.erase(String(moved))
	_backfill_story()
	_vars.clear()
	var keys := _known_vars()
	var vars: Variant = data.get("vars", {})
	if typeof(vars) == TYPE_DICTIONARY:
		for key: Variant in vars:
			var name := str(key).strip_edges()
			if keys.has(name):
				_vars[name] = _load_var(vars[key])
	_sleepers.clear()
	var sleepers: Array = data.get("sleepers", []) if typeof(data.get("sleepers")) == TYPE_ARRAY else []
	for peer: Variant in sleepers:
		_sleepers[str(peer)] = true
	_notify()


## The story runs top to bottom, so every story row above the last one done
## is done too. A save from before a beat was inserted (the garage opening)
## gets it checked off silently instead of replaying it.
func _backfill_story() -> void:
	var rows: Array[Dictionary] = []
	var last := -1
	for quest: Dictionary in Catalog.all_quests():
		if not bool(quest.get("story", false)):
			continue
		var kept := _rewind_kept(quest)
		for obj: Dictionary in quest.get("objectives", []):
			var id := StringName(obj.get("id", &""))
			if is_done(id) and not kept.has(id):
				last = rows.size()
			rows.append(obj)
	for i in last:
		_set_done_flag(StringName(rows[i].get("id", &"")), true)
	for quest: Dictionary in Catalog.all_quests():
		if bool(quest.get("story", false)) and int(quest.get("respect", 0)) > 0 \
				and _quest_objectives_done(quest):
			_set_done_flag(StringName("quest_respect_%s" % String(quest.get("id", &""))), true)


## Rows a [param quest]'s `rewind` (or its `fallback`) leaves done past its
## `from`: done ahead of the open step, so they never drive the backfill (a
## no-gun First Job wipe keeps the gas run done while Buy a gun is open).
static func _rewind_kept(quest: Dictionary) -> Array:
	var out: Array = []
	for spec: Dictionary in _rewind_specs(quest):
		out.append_array(spec.get("keep", []))
		out.append_array((spec.get("fallback", {}) as Dictionary).get("keep", []))
	return out


## A quest's `rewind`: one spec, or a list of them.
static func _rewind_specs(quest: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var raw: Variant = quest.get("rewind", {})
	if raw is Dictionary:
		if not (raw as Dictionary).is_empty():
			out.append(raw as Dictionary)
	elif raw is Array:
		for spec: Variant in raw:
			if spec is Dictionary:
				out.append(spec as Dictionary)
	return out


func _known_flags() -> Dictionary:
	var out := {}
	for quest: Dictionary in Catalog.all_quests():
		out["quest_respect_%s" % String(quest.get("id", &""))] = true
		for obj: Dictionary in quest.get("objectives", []):
			out[String(obj.get("id", &""))] = true
	for id: Variant in Dialogue.talk_ids():
		for flag: Variant in Dialogue.talk(StringName(id)).get("complete", []):
			out[String(flag)] = true
	return out


func _known_vars() -> Dictionary:
	var out := {}
	for key: Variant in TEXT_DEFAULTS:
		out[String(key)] = true
	var token := RegEx.create_from_string("\\{(\\w+)\\}")
	for quest: Dictionary in Catalog.all_quests():
		for obj: Dictionary in quest.get("objectives", []):
			for hit: RegExMatch in token.search_all(String(obj.get("text", ""))):
				out[hit.get_string(1)] = true
	for live: String in LIVE_TOKENS:
		out.erase(live)
	for quest: Dictionary in Catalog.all_quests():
		for obj: Dictionary in quest.get("objectives", []):
			if obj.has("miss"):
				out[_miss_key(obj)] = true
			if obj.has("event") and int(obj.get("count", 1)) > 1:
				out[_count_key(obj)] = true
	return out


## `_vars` key set once an `event` row's `miss` event came in.
func _miss_key(obj: Dictionary) -> String:
	return MISS_PREFIX + String(obj.get("id", ""))


## JSON numbers stay numbers. Godot 4.7's String() constructor rejects those,
## so do not wrap every value in String().
func _load_var(value: Variant) -> Variant:
	match typeof(value):
		TYPE_STRING, TYPE_INT, TYPE_FLOAT, TYPE_BOOL, TYPE_STRING_NAME:
			return value
		_:
			return str(value)


# --------------------------------------------------------------------------
# Tracking (local: the Quests tab's pin)
# --------------------------------------------------------------------------

## Every entry the HUD tracker and the Quests tab draw, in order: story and
## side quests and the phone job ([method list_active]), then heists, gang
## jobs, turf calls and shop setups. Untracked ones too; each entry carries
## `tracked`. Also drops the flag of an untracked entry that left the list.
func tracker_quests() -> Array[Dictionary]:
	var out := list_active()
	if Heists != null:
		out.append_array(Heists.tracker_entries())
	if Gangs != null:
		out.append_array(Gangs.tracker_entries())
	if Turf != null:
		out.append_array(Turf.tracker_entries())
	if Stores != null:
		out.append_array(Stores.tracker_entries())
	for entry: Dictionary in out:
		entry["tracked"] = is_tracked(StringName(entry.get("id", &"")))
	_forget_finished(out)
	return out


## Local. False once the player untracked tracker entry [param id] on the
## Quests tab: it keeps running and progressing, but leaves the HUD tracker
## and its pins leave the world, map and compass ([method active_waypoints]).
func is_tracked(id: StringName) -> bool:
	return id == &"" or not GameConfig.untracked_quests.has(String(id))


## Local. Kept in settings.cfg ([member GameConfig.untracked_quests]), never
## sent: each player picks their own.
func set_tracked(id: StringName, on: bool) -> void:
	if id == &"" or is_tracked(id) == on:
		return
	var ids := GameConfig.untracked_quests
	if on:
		ids.remove_at(ids.find(String(id)))
		_untracked_seen.erase(String(id))
	else:
		ids.append(String(id))
		_untracked_seen[String(id)] = true
	GameConfig.untracked_quests = ids
	GameConfig.save_settings()
	_drop_waypoint_cache()
	tracking_changed.emit(id)


## An untracked entry seen in [param entries] this session drops its flag once
## it is gone (finished, failed, called off). Only while a world is live: the
## lists empty out while a session loads or ends.
func _forget_finished(entries: Array[Dictionary]) -> void:
	if GameConfig.untracked_quests.is_empty() or WorldRuntime.current == null 			or (Net != null and not Net.is_online()):
		return
	var here := {}
	for entry: Dictionary in entries:
		here[String(entry.get("id", &""))] = true
	var kept := PackedStringArray()
	for id: String in GameConfig.untracked_quests:
		if here.has(id):
			_untracked_seen[id] = true
		elif _untracked_seen.has(id):
			_untracked_seen.erase(id)
			continue
		kept.append(id)
	if kept.size() == GameConfig.untracked_quests.size():
		return
	GameConfig.untracked_quests = kept
	GameConfig.save_settings()
	_drop_waypoint_cache()
	tracking_changed.emit.call_deferred(&"")


## Yellow HUD / map markers for the first required open objective, plus any
## visible optional rows that still want a pin. Merges every system's pins.
## Cached for [constant WAYPOINT_CACHE_MS]; quest changes rebuild it at once.
func active_waypoints() -> Array[Dictionary]:
	var now := Time.get_ticks_msec()
	if now - _wp_built_ms >= WAYPOINT_CACHE_MS:
		_wp_cache = _collect_waypoints()
		_wp_built_ms = now
	return _wp_cache


func _drop_waypoint_cache() -> void:
	_wp_built_ms = -100000


func _collect_waypoints() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var tree := get_tree()
	for quest: Dictionary in list_active():
		var quest_id := StringName(quest.get("id", &""))
		if not is_tracked(quest_id):
			continue
		var first := out.size()
		var marked_required := false
		for row: Variant in quest.get("objectives", []):
			var obj := row as Dictionary
			if obj == null or bool(obj.get("done", false)):
				continue
			var spec := _objective_spec(StringName(obj.get("id", &"")))
			if spec.is_empty():
				continue
			var optional := bool(obj.get("optional", false)) \
					or bool(spec.get("optional", false))
			if optional:
				_append_waypoints(out, obj, spec, tree)
				continue
			if marked_required and not bool(quest.get("pin_all", false)):
				continue
			if _append_waypoints(out, obj, spec, tree):
				marked_required = true
		for i in range(first, out.size()):
			out[i]["quest"] = quest_id
	if Jobs != null:
		_append_tracked_pins(out, Jobs.active_waypoints(), &"job")
	if Gangs != null and Gangs.has_method(&"active_waypoints"):
		_append_tracked_pins(out, Gangs.active_waypoints(), &"")
	if WeedDeals != null:
		_append_unique_waypoint(out, WeedDeals.waypoint())
	if Stores != null:
		_append_tracked_pins(out, Stores.active_waypoints(), &"")
	if Heists != null:
		_append_tracked_pins(out, Heists.active_waypoints(), &"heist")
	if Turf != null:
		var turf: Array[Dictionary] = Turf.tracker_entries()
		_append_tracked_pins(out, Turf.active_waypoints(),
			StringName(turf[0].get("id", &"")) if not turf.is_empty() else &"")
	if RealEstate != null:
		for wp: Dictionary in RealEstate.active_waypoints():
			_append_unique_waypoint(out, wp)
	for wp: Dictionary in capture_pins:
		_append_unique_waypoint(out, wp)
	# A target inside a building, the sewers or a heist site this player is
	# not in yet: the pin leads to its way in first (`target` keeps the spot).
	return EntranceRouter.route(out, _local_position(), tree)


## [param pins] from another system, minus those of an untracked entry: a
## pin's `quest` names its tracker entry, else [param quest] does.
func _append_tracked_pins(out: Array[Dictionary], pins: Array[Dictionary], quest: StringName) -> void:
	for wp: Dictionary in pins:
		if is_tracked(StringName(wp.get("quest", quest))):
			_append_unique_waypoint(out, wp)


func _append_unique_waypoint(out: Array[Dictionary], wp: Dictionary) -> void:
	var at: Vector3 = wp.get("world", Vector3.ZERO)
	if at == Vector3.ZERO:
		return
	for row: Dictionary in out:
		if row.get("world", Vector3.ZERO) == at:
			return
	out.append(wp)


## Where a waypoint token's pin sits: on the object itself
## ([method WorldWaypointLayer.anchor_of]), a person's chest, or waist height
## over a bare spot. Unknown tokens fall back to a
## [QuestSocket] with that id, then a [GangZone].
func waypoint_position(token: StringName, tree: SceneTree = null) -> Vector3:
	var scene := tree if tree != null else get_tree()
	match token:
		&"tino":
			return WorldWaypointLayer.anchor_person(_contact_position(&"kastel_soldier", scene))
		&"malek":
			return WorldWaypointLayer.anchor_person(_contact_position(&"kastel_sergeant", scene))
		&"bones":
			return WorldWaypointLayer.anchor_person(_contact_position(&"kastel_dealer", scene))
		&"zakaria":
			var builder := _contact_position(&"kastel_zakaria", scene)
			if builder != Vector3.ZERO:
				return WorldWaypointLayer.anchor_person(builder)
			return WorldWaypointLayer.anchor_person(_npc_position(&"gaimania_zakaria", scene))
		&"market_dealer":
			# The arms dealer, found by archetype wherever the black market
			# stands. Only while he is underground and the local player is up
			# top does the pin sit on the nearest `underpass` stairs instead
			# (like [method Jobs._sewer_stairs]).
			var dealer := _npc_position(Story.MARKET_DEALER, scene)
			if dealer == Vector3.ZERO:
				return Vector3.ZERO
			if SewerChunk.holds(dealer, scene) and not _local_underground():
				var stairs := _nearest_socket(&"underpass", scene)
				if stairs != Vector3.ZERO:
					return WorldWaypointLayer.anchor_spot(stairs)
			return WorldWaypointLayer.anchor_person(dealer)
		&"gardener":
			return WorldWaypointLayer.anchor_person(_npc_position(&"gardener", scene))
		&"hardware_vendor":
			return WorldWaypointLayer.anchor_person(_npc_position(&"hardware_vendor", scene))
		&"underpass":
			if _local_underground():
				return Vector3.ZERO
			return WorldWaypointLayer.anchor_spot(_nearest_socket(token, scene))
		&"canabis_pot":
			return _group_position(CanabisIds.GROUP_POT, scene)
		&"canabis_light":
			return _group_position(CanabisIds.GROUP_LIGHT, scene)
		&"canabis_rack":
			return _group_position(CanabisIds.GROUP_RACK, scene)
		&"canabis_packaging":
			return _group_position(CanabisIds.GROUP_PACKAGING, scene)
		&"weed_deal":
			return WorldWaypointLayer.anchor_person(WeedDeals.deal_position()) if WeedDeals != null else Vector3.ZERO
		&"zakaria_rack":
			var rack := ZakariaCatalog.find_rack(scene) as Node3D
			if rack != null:
				return WorldWaypointLayer.anchor_of(rack)
			return WorldWaypointLayer.anchor_spot(QuestSocket.position_of(QuestSocket.ZAKARIA_RACK, scene))
		&"crafting_table":
			return _station_position(&"crafting_table", scene)
		&"electronics_bench":
			return _station_position(&"electronics_bench", scene)
		&"heist_computer":
			return _group_position(&"heist_computer", scene)
		&"laundromat":
			# Clean Money: the laundromat's manager, once he stands on this map.
			if Turf == null or not Turf.on_map(Catalog.LAUNDROMAT):
				return Vector3.ZERO
			return WorldWaypointLayer.anchor_person(Turf.shop_position(Catalog.LAUNDROMAT))
		&"kastel_hq":
			return WorldWaypointLayer.anchor_spot(QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, scene))
		&"kastel_yard":
			# Hot Wheels: over the middle of the KastelYard car-delivery zone
			# (its Shape), where a parked stolen car counts. The `kastel_dropoff`
			# socket is the heist bag drop a few metres off, outside that box.
			var yard := GangZone.find(QuestSocket.KASTEL_DROPOFF, scene)
			if yard == null:
				return WorldWaypointLayer.anchor_spot(QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, scene))
			var shape := yard.get_node_or_null(^"Shape") as Node3D
			var mid := shape.global_position if shape != null else yard.global_position
			return WorldWaypointLayer.anchor_spot(Vector3(mid.x, yard.global_position.y, mid.z))
		&"stash_door", &"stash_goods", &"own_flat", &"garage_drawer", &"story_van", \
				&"wire_shelf", &"bench_shelf", &"parts_shelf", &"flat_bench", &"printer_table", &"zakaria_kit", &"flat_rack", \
				&"grow_flat", &"grow_hq", &"rack_flat", &"rack_hq", &"own_shop", &"shop_computer", &"shop_van", &"shop_shelf":
			return Story.waypoint(token, scene)
		&"heist_order":
			return Heists.order_pin() if Heists != null else Vector3.ZERO
		&"gas_cashier":
			return Story.gas_cashier(scene)
		&"gas_bays":
			var bays := Story.gas_bays(scene)
			return bays[0] if not bays.is_empty() else Vector3.ZERO
		_:
			var socket_at := QuestSocket.position_of(token, scene)
			if socket_at != Vector3.ZERO:
				return WorldWaypointLayer.anchor_spot(socket_at)
			var zone := GangZone.find(token, scene)
			return zone.pin() if zone != null else Vector3.ZERO


func _sleep_open() -> bool:
	return not _sleepers.is_empty()


func is_waiting_sleep() -> bool:
	return _sleep_open()


func is_sleeper(peer: int) -> bool:
	return _sleepers.has(str(peer))


func is_sleep_hours() -> bool:
	if GameState == null:
		return false
	return GameState.hour_in_window(GameState.clock_hour(), SLEEP_AFTER_HOUR, SLEEP_HOUR)


## Server: every connected player has to lie down before the night skips.
func request_sleep(player: Player) -> void:
	if player == null:
		return
	if not NetUtil.is_server(self):
		if multiplayer.multiplayer_peer != null:
			_rpc_request_sleep.rpc_id(NetUtil.SERVER_ID, player.peer_id)
		return
	if not is_sleep_hours() or _sleep_busy:
		return
	_sleepers[str(player.peer_id)] = true
	_notify()
	_push_state()
	_try_finish_sleep()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_sleep(peer_id: int) -> void:
	if not NetUtil.is_server(self):
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender != 0 and sender != peer_id:
		return
	for player: Player in _connected_players():
		if player.peer_id == peer_id:
			request_sleep(player)
			return


func cancel_sleep(peer: int) -> void:
	if not NetUtil.is_server(self):
		return
	if not _sleepers.erase(str(peer)):
		return
	_notify()
	_push_state()


func _try_finish_sleep() -> void:
	if not NetUtil.is_server(self) or _sleep_busy:
		return
	var players := _connected_players()
	if players.is_empty():
		return
	for player: Player in players:
		if not is_sleeper(player.peer_id):
			return
	_skip_to_morning()
	_sleepers.clear()
	_notify()
	_push_state()


func _skip_to_morning() -> void:
	if _sleep_busy:
		return
	_sleep_busy = true
	var token := _sleep_token
	_begin_sleep_fade()
	await get_tree().create_timer(SLEEP_FADE_IN).timeout
	if token != _sleep_token:
		return
	if GameState != null and GameState.has_method(&"skip_to_hour"):
		GameState.skip_to_hour(SLEEP_HOUR)
	await get_tree().create_timer(SLEEP_HOLD).timeout
	if token == _sleep_token:
		_sleep_busy = false


func _begin_sleep_fade() -> void:
	sleep_started.emit()
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_sleep_started.rpc()


@rpc("authority", "call_remote", "reliable")
func _rpc_sleep_started() -> void:
	sleep_started.emit()


## Server. Gameplay hooks (crafts, ATMs, sales, deliveries) report here; the
## job system decides whether they count.
func note_event(event: StringName, data: Dictionary = {}) -> void:
	if not NetUtil.is_server(self) or event == &"":
		return
	event_noted.emit(event, data)
	_rewind_on_event(event, data)
	_match_event_rows(event, data)
	if event == &"storage_searched":
		_stock_rows(data)


## Open rows with `stock` (`{item, count}`): the PlayersGarage drawer just
## opened puts the items in its tray ([method Story.stock_drawer]).
func _stock_rows(data: Dictionary) -> void:
	var at: Variant = data.get("at", Vector3.ZERO)
	if not (at is Vector3):
		return
	for quest: Dictionary in Catalog.all_quests():
		for obj: Dictionary in quest.get("objectives", []):
			var stock: Dictionary = obj.get("stock", {})
			if not stock.is_empty() and _row_open(obj):
				Story.stock_drawer(stock, at as Vector3, get_tree())


## Open rows with `event: {name, key: value...}` finish on a matching event.
## One whose `miss` keys match instead stays open with the `miss` text.
func _match_event_rows(event: StringName, data: Dictionary) -> void:
	for quest: Dictionary in Catalog.all_quests():
		for obj: Dictionary in quest.get("objectives", []):
			var want: Dictionary = obj.get("event", {})
			if want.is_empty() or StringName(want.get("name", &"")) != event:
				continue
			if not _row_open(obj):
				continue
			if _event_matches(want, data):
				if not _tally(obj):
					continue
				_run_on_done(obj)
				complete(StringName(obj.get("id", &"")))
				continue
			var miss: Dictionary = obj.get("miss", {})
			if not miss.is_empty() and _event_matches(miss, data) \
					and not _vars.has(_miss_key(obj)):
				_vars[_miss_key(obj)] = true
				_notify()
				_push_state()


## Server: one more matching event for [param obj]. True once its `count`
## (default 1) is reached; until then the tally is a saved, replicated var.
func _tally(obj: Dictionary) -> bool:
	var need := int(obj.get("count", 1))
	if need <= 1:
		return true
	var key := _count_key(obj)
	var have := int(_vars.get(key, 0)) + 1
	if have >= need:
		_vars.erase(key)
		return true
	_vars[key] = have
	_notify()
	_push_state()
	return false


## `_vars` key holding an `event` row's tally toward its `count`.
func _count_key(obj: Dictionary) -> String:
	return COUNT_PREFIX + String(obj.get("id", ""))


## Every key of [param want] but `name` / `text` has that value in [param data].
func _event_matches(want: Dictionary, data: Dictionary) -> bool:
	for key: Variant in want:
		if String(key) == "name" or String(key) == "text":
			continue
		if str(data.get(key, "")) != str(want[key]):
			return false
	return true


func _meets_rank(id: Variant) -> bool:
	var rank := StringName(id)
	if rank == &"":
		return true
	return Gangs != null and Gangs.rank_at_least(rank)


func _meets_contact(id: Variant) -> bool:
	var contact := StringName(id)
	if contact == &"":
		return true
	return Gangs != null and Gangs.contact_unlocked(contact)


func _meets_jobs(ids: Variant) -> bool:
	if typeof(ids) != TYPE_ARRAY:
		return true
	var rows: Array = ids
	if rows.is_empty():
		return true
	if Gangs == null:
		return false
	for job: Variant in rows:
		if Gangs.job_times_done(StringName(job)) <= 0:
			return false
	return true


func _grant_lead(data: Dictionary) -> void:
	var lead := StringName(data.get("grant_lead", &""))
	if lead == &"" or Gangs == null:
		return
	Gangs.grant_lead(lead)


func _award_talk_respect(data: Dictionary) -> void:
	var amount := int(data.get("respect", 0))
	if amount == 0 or Gangs == null:
		return
	Gangs.add_respect(Gangs.family_id(), amount)


func _award_talk_cash(data: Dictionary, player: Player) -> void:
	var amount := int(data.get("grant_cash", 0))
	if amount <= 0 or player == null or GameState == null:
		return
	GameState.add_money(amount, player)


func _award_quest_cash(quest: Dictionary) -> void:
	var amount := int(quest.get("cash", 0))
	if amount <= 0 or GameState == null:
		return
	for player: Player in _connected_players():
		GameState.add_money(amount, player)


func _award_quest_respect() -> void:
	if Gangs == null:
		return
	for quest: Dictionary in Catalog.all_quests():
		var amount := int(quest.get("respect", 0))
		if amount <= 0:
			continue
		var flag := StringName("quest_respect_%s" % String(quest.get("id", &"")))
		if is_done(flag):
			continue
		if not _quest_objectives_done(quest):
			continue
		_done[String(flag)] = true
		Gangs.add_respect(Gangs.family_id(), amount)
		_award_quest_cash(quest)


func _silent_finish_quest(quest: Dictionary) -> void:
	for obj: Dictionary in quest.get("objectives", []):
		_set_done_flag(StringName(obj.get("id", &"")), true)
	var respect_flag := StringName("quest_respect_%s" % String(quest.get("id", &"")))
	if int(quest.get("respect", 0)) > 0:
		_set_done_flag(respect_flag, true)


func _clear_quest_flags(quest: Dictionary) -> void:
	for obj: Dictionary in quest.get("objectives", []):
		_set_done_flag(StringName(obj.get("id", &"")), false)
	_set_done_flag(StringName("quest_respect_%s" % String(quest.get("id", &""))), false)


func _grant_opening_gates(quest: Dictionary) -> void:
	var opening := _opening_objective(quest)
	if opening.is_empty():
		return
	for flag: Variant in opening.get("show_if", []):
		_set_done_flag(StringName(flag), true)
	if Gangs == null:
		return
	var rank := StringName(opening.get("show_if_rank", &""))
	if rank != &"":
		Gangs.ensure_rank(rank)
	var contact := StringName(opening.get("show_if_contact", &""))
	if contact != &"":
		Gangs.grant_lead(contact)
		var need := ContactCatalog.unlock_rank(contact)
		if need != &"":
			Gangs.ensure_rank(need)
	for job: Variant in opening.get("show_if_jobs", []):
		Gangs.dev_mark_job_done(StringName(job))


func _opening_objective(quest: Dictionary) -> Dictionary:
	var fallback: Dictionary = {}
	for obj: Dictionary in quest.get("objectives", []):
		# A hidden trigger row is not a step: start on the row it opens.
		if bool(obj.get("hidden", false)):
			continue
		if fallback.is_empty():
			fallback = obj
		if bool(obj.get("optional", false)):
			continue
		return obj
	return fallback


func _set_done_flag(id: StringName, done: bool) -> void:
	if id == &"":
		return
	var key := String(id)
	if done:
		_done[key] = true
	else:
		_done.erase(key)


func _quest_objectives_done(quest: Dictionary) -> bool:
	var rows: Array = quest.get("objectives", [])
	if rows.is_empty():
		return false
	var any_required := false
	for obj: Dictionary in rows:
		if bool(obj.get("optional", false)):
			continue
		any_required = true
		if not is_done(StringName(obj.get("id", &""))):
			return false
	return any_required


## Talk rows with `need_room`: the whole `grant` list fits in the bag.
func _grant_fits(data: Dictionary, player: Player) -> bool:
	if player == null or player.inventory == null:
		return false
	var wanted: Dictionary = {}
	for entry: Variant in data.get("grant", []):
		var row := entry as Dictionary
		if row != null and int(row.get("count", 0)) > 0:
			var id := String(row.get("id", ""))
			wanted[id] = int(wanted.get(id, 0)) + int(row["count"])
	return player.inventory.can_fit_all(wanted)


## Talk `overflow` (Zakaria's rack kit; only [constant PrinterTable.GROUP]):
## with room in the talker's bag the `grant` goes in as usual and the
## `overflow_row` is ticked off now, silently (before the talk's `complete`,
## so its `show_if` is not met yet). Without room the whole grant is set down
## on the HQ [PrinterTable] instead of at the talker's feet (where it timed
## out unnoticed), `overflow_toast` says so, and that row ("Pick up the
## rack") pins it until it is picked up. A piece the spawner can't place
## falls back to [method WorldRuntime.give_or_drop]. False: no overflow
## here (no such field, no table on this map), grant as usual.
func _grant_overflow(data: Dictionary, player: Player) -> bool:
	if StringName(data.get("overflow", &"")) != PrinterTable.GROUP or player == null:
		return false
	var row := StringName(data.get("overflow_row", &""))
	if _grant_fits(data, player):
		_grant(data, player)
		if row != &"":
			complete(row)
		return true
	var table := get_tree().get_first_node_in_group(PrinterTable.GROUP) as PrinterTable
	if table == null:
		return false
	var index := 0
	for entry: Variant in data.get("grant", []):
		var grant := entry as Dictionary
		if grant == null:
			continue
		var id := StringName(grant.get("id", &""))
		var count := int(grant.get("count", 0))
		if id == &"" or count <= 0:
			continue
		if table.server_set_down(id, count, index) == null:
			WorldRuntime.give_or_drop(player, id, count, player.global_position + Vector3.UP)
		index += 1
	var toast := String(data.get("overflow_toast", ""))
	if not toast.is_empty():
		_toast_peer(player.peer_id, toast)
	return true


## Talk `grant_all`: the same rows to every connected player (crew pistols).
func _grant_all(data: Dictionary) -> void:
	var rows: Array = data.get("grant_all", [])
	if rows.is_empty():
		return
	for player: Player in _connected_players():
		_grant({"grant": rows, "grant_toast": data.get("grant_all_toast", "")}, player)


func _grant(data: Dictionary, player: Player) -> void:
	if player == null or player.inventory == null:
		return
	var grants: Array = data.get("grant", [])
	if grants.is_empty():
		return
	var drop_at := player.global_position + Vector3.UP
	for entry: Variant in grants:
		var row := entry as Dictionary
		if row == null:
			continue
		var id := StringName(row.get("id", &""))
		var count := int(row.get("count", 0))
		if id == &"" or count <= 0:
			continue
		WorldRuntime.give_or_drop(player, id, count, drop_at)
	var toast := String(data.get("grant_toast", ""))
	if not toast.is_empty():
		_toast_peer(player.peer_id, toast)


## Tracker text with each `{key}` swapped for that quest value. Live keys
## ([constant LIVE_TOKENS]): `rent`, `rent_day` and `first_heist` (the First
## Job's name as the Mission Planner lists it, [method HeistCatalog.heist]).
func fill_text(text: String) -> String:
	if not text.contains("{"):
		return text
	var values := TEXT_DEFAULTS.duplicate()
	for key: Variant in _vars:
		values[key] = _vars[key]
	if GameState != null:
		values["rent"] = GameState.format_money(GameState.current_bill_amount())
		values["rent_day"] = int(GameState.current_bill().get("due_day", 0))
	values["first_heist"] = String(HeistCatalog.heist(HeistCatalog.FIRST_HEIST).get("name", ""))
	return text.format(values)


func _announce_objective(objective_id: StringName) -> void:
	var spec := _objective_spec(objective_id)
	if spec.is_empty():
		return
	# Row field `quiet`: a safety-net row that a ready crew ticks off on sight
	# (Stock up on lockpicks) leaves without a banner.
	if bool(spec.get("quiet", false)):
		return
	if not meets(spec.get("show_if", [])):
		return
	var text := fill_text(String(spec.get("text", ""))).strip_edges()
	if text.is_empty():
		return
	announce(objective_id, text)


@rpc("authority", "call_remote", "reliable")
func _rpc_objective_done(id_str: String, text: String) -> void:
	objective_completed.emit(StringName(id_str), text)


func _toast_peer(peer: int, text: String) -> void:
	if peer <= 1:
		if UIManager != null:
			UIManager.toast(text, UIManager.ToastKind.GOOD)
		return
	_rpc_toast.rpc_id(peer, text)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String) -> void:
	if UIManager != null:
		UIManager.toast(text, UIManager.ToastKind.GOOD)


func _notify() -> void:
	_wp_built_ms = -100000
	_refresh_watch()
	_watch_call()
	quests_changed.emit()


## Server: the story check only runs while an open row has a `when` or `keep`
## (a talk or an event row needs no polling at all).
func _refresh_watch() -> void:
	var want := false
	if NetUtil.is_server(self):
		for quest: Dictionary in Catalog.all_quests():
			for obj: Dictionary in quest.get("objectives", []):
				if (obj.has("when") or obj.has("keep")) and _row_open(obj):
					want = true
					break
			if want:
				break
	if not want and not _kept.is_empty():
		_clear_kept()
	set_process(want)


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1:
		return
	if multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc_id(peer_id, _serialize())


func _on_peer_left(peer_id: int) -> void:
	if not NetUtil.is_server(self):
		return
	_sleepers.erase(str(peer_id))
	_try_finish_sleep()
	_notify()
	_push_state()


func _push_state() -> void:
	if not NetUtil.is_server(self):
		return
	if multiplayer.multiplayer_peer == null:
		return
	_apply_state.rpc(_serialize())


func _serialize() -> Dictionary:
	var flags: Array = []
	for key: Variant in _done.keys():
		flags.append(String(key))
	flags.sort()
	var sleepers: Array = []
	for key: Variant in _sleepers.keys():
		sleepers.append(int(str(key)))
	sleepers.sort()
	return {"done": flags, "sleepers": sleepers, "vars": _vars.duplicate()}


## The catalog quest that holds objective [param id], or empty.
func _quest_of(id: StringName) -> Dictionary:
	for quest: Dictionary in Catalog.all_quests():
		for obj: Dictionary in quest.get("objectives", []):
			if StringName(obj.get("id", &"")) == id:
				return quest
	return {}


## Is an open story row sending the crew to plan or run [param heist_id]
## right now (a `when` or `event` naming it: Dirty Tricks' Rigged Cars and
## Depot Lane Vans)? Such a job is open whatever the Kastel rank
## ([method Heists.heist_lock_reason]), so the story never waits on a rank it
## did not ask for. Any peer; worked out again each frame and whenever a row
## is checked off.
func story_wants_job(heist_id: StringName) -> bool:
	var stamp := "%d:%d" % [Engine.get_process_frames(), _done.size()]
	if stamp != _story_jobs_stamp:
		_story_jobs_stamp = stamp
		_story_jobs.clear()
		for quest: Dictionary in Catalog.all_quests():
			if not bool(quest.get("story", false)):
				continue
			for obj: Dictionary in quest.get("objectives", []):
				if _row_open(obj):
					_note_story_jobs(obj.get("when", {}))
					_note_story_jobs(obj.get("event", {}))
	return _story_jobs.has(heist_id)


func _note_story_jobs(cond: Variant) -> void:
	if not cond is Dictionary:
		return
	var heist := StringName((cond as Dictionary).get("heist", &""))
	if heist != &"":
		_story_jobs[heist] = true
	for key: String in ["any", "all"]:
		for part: Variant in (cond as Dictionary).get(key, []):
			_note_story_jobs(part)


func _objective_spec(id: StringName) -> Dictionary:
	for quest: Dictionary in Catalog.all_quests():
		for obj: Dictionary in quest.get("objectives", []):
			if StringName(obj.get("id", &"")) == id:
				return obj
	return {}


func _contact_position(contact: StringName, tree: SceneTree) -> Vector3:
	if tree == null:
		return Vector3.ZERO
	for node: Node in tree.get_nodes_in_group(ContactCatalog.GROUP):
		if StringName(node.get(&"contact")) != contact:
			continue
		var body := node as Node3D
		if body != null and is_instance_valid(body):
			return body.global_position
	for node: Node in tree.get_nodes_in_group(ContactPost.GROUP):
		var post := node as ContactPost
		if post == null or post.contact_id != contact:
			continue
		return post.global_position
	return Vector3.ZERO


func _npc_position(archetype: StringName, tree: SceneTree) -> Vector3:
	if tree == null:
		return Vector3.ZERO
	for node: Node in tree.get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc == null or npc.archetype != archetype:
			continue
		return npc.global_position
	return Vector3.ZERO


func _append_waypoints(
		out: Array[Dictionary], obj: Dictionary, spec: Dictionary, tree: SceneTree) -> bool:
	return append_spec_waypoints(out, spec, _waypoint_label(obj, spec),
			StringName(obj.get("id", &"")), tree)


func _waypoint_label(obj: Dictionary, spec: Dictionary) -> String:
	var mark := String(spec.get("mark", "")).strip_edges()
	if mark.is_empty() and not (spec.get("marks", {}) as Dictionary).is_empty():
		mark = String((spec["marks"] as Dictionary).values()[0])
	if mark.is_empty():
		mark = String(obj.get("mark", "")).strip_edges()
	if mark.is_empty():
		mark = String(obj.get("text", "")).strip_edges()
	return mark


func append_spec_waypoints(
		out: Array[Dictionary], spec: Dictionary, label: String,
		id: StringName = &"", tree: SceneTree = null) -> bool:
	var scene := tree if tree != null else get_tree()
	var added := false
	var seen: Dictionary = {}
	for row: Dictionary in out:
		seen[row.get("world", Vector3.ZERO)] = true
	var marks: Dictionary = spec.get("marks", {})
	for token: StringName in _waypoint_tokens(spec):
		var pin_label := String(marks.get(token, label))
		for at: Vector3 in waypoint_spots(token, scene):
			if at == Vector3.ZERO or seen.has(at):
				continue
			seen[at] = true
			out.append({
				"id": id,
				"label": pin_label,
				"world": at,
				"color": WAYPOINT_YELLOW,
			})
			added = true
	return added


func waypoint_spots(token: StringName, tree: SceneTree = null) -> Array[Vector3]:
	var scene := tree if tree != null else get_tree()
	var out: Array[Vector3] = []
	match token:
		&"dumpsters":
			# Picked-clean bins drop off the map until they restock.
			return _group_spots(&"dumpster", scene, 4, func(body: Node3D) -> bool:
				var bin := body as StorageContainer
				return bin == null or bin.inventory == null or bin.inventory.total_used_slots() > 0)
		&"atms":
			return _group_spots(&"atm", scene, 4)
		&"gas_bays":
			return Story.gas_bays(scene)
		&"market_dealer", &"zakaria", &"underpass":
			var pin := waypoint_position(token, scene)
			if pin != Vector3.ZERO:
				out.append(pin)
			return out
		_:
			var sockets := QuestSocket.all_of(token, scene)
			if not sockets.is_empty():
				for socket: Node3D in sockets:
					if socket.global_position != Vector3.ZERO:
						out.append(WorldWaypointLayer.anchor_spot(socket.global_position))
				return out
			var at := waypoint_position(token, scene)
			if at != Vector3.ZERO:
				out.append(at)
			return out


func _waypoint_tokens(spec: Dictionary) -> Array[StringName]:
	var out: Array[StringName] = []
	for raw: Variant in spec.get("waypoints", []):
		var token := StringName(raw)
		if token != &"" and not out.has(token):
			out.append(token)
	var single := StringName(spec.get("waypoint", &""))
	if single != &"" and not out.has(single):
		out.append(single)
	return out


func _group_position(group: StringName, tree: SceneTree) -> Vector3:
	if tree == null:
		return Vector3.ZERO
	for node: Node in tree.get_nodes_in_group(group):
		var body := node as Node3D
		if body != null and is_instance_valid(body) and not body.has_meta(&"build_ghost"):
			return WorldWaypointLayer.anchor_of(body)
	return Vector3.ZERO


func _station_position(station_id: StringName, tree: SceneTree) -> Vector3:
	if tree == null:
		return Vector3.ZERO
	var from := _local_position()
	var best := Vector3.ZERO
	var best_d := INF
	for node: Node in tree.get_nodes_in_group(&"crafting_station"):
		if StringName(node.get("station_id")) != station_id:
			continue
		var body := node as Node3D
		if body == null or not is_instance_valid(body) or body.has_meta(&"build_ghost"):
			continue
		var d := from.distance_squared_to(body.global_position)
		if d < best_d:
			best_d = d
			best = WorldWaypointLayer.anchor_of(body)
	return best


## The [param id] socket nearest the local player (a map with several sewer
## stairs pins the closest), or Vector3.ZERO when none is placed.
func _nearest_socket(id: StringName, tree: SceneTree) -> Vector3:
	var sockets := QuestSocket.all_of(id, tree)
	if sockets.size() <= 1:
		return QuestSocket.position_of(id, tree)
	var from := _local_position()
	var best := Vector3.ZERO
	var best_d := INF
	for socket: Node3D in sockets:
		var d := from.distance_squared_to(socket.global_position)
		if d < best_d:
			best_d = d
			best = socket.global_position
	return best


func _local_position() -> Vector3:
	if UIManager != null and UIManager.local_player is Player:
		return (UIManager.local_player as Player).global_position
	var players := _connected_players()
	return players[0].global_position if not players.is_empty() else Vector3.ZERO


func _local_underground() -> bool:
	return UIManager != null and UIManager.local_player is Player and is_inside_tree() \
		and SewerChunk.holds((UIManager.local_player as Player).global_position, get_tree())


func _group_spots(group: StringName, tree: SceneTree, cap: int,
		keep: Callable = Callable()) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if tree == null or cap <= 0:
		return out
	var from := Vector3.ZERO
	var have_from := false
	if UIManager != null and UIManager.local_player is Player:
		from = (UIManager.local_player as Player).global_position
		have_from = true
	var rows: Array[Dictionary] = []
	for node: Node in tree.get_nodes_in_group(group):
		var body := node as Node3D
		if body == null or not is_instance_valid(body) or body.has_meta(&"build_ghost"):
			continue
		if keep.is_valid() and not bool(keep.call(body)):
			continue
		var at := body.global_position
		var dist := from.distance_squared_to(at) if have_from else float(rows.size())
		rows.append({"body": body, "dist": dist})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("dist", 0.0)) < float(b.get("dist", 0.0)))
	for row: Dictionary in rows:
		out.append(WorldWaypointLayer.anchor_of(row["body"] as Node3D))
		if out.size() >= cap:
			break
	return out


## Every player body, dead or alive (death toasts go to the dead too).
func _all_players() -> Array[Player]:
	var out: Array[Player] = []
	if WorldRuntime.current == null or WorldRuntime.current.players_root == null:
		return out
	for node: Node in WorldRuntime.current.players_root.get_children():
		var player := node as Player
		if player != null and is_instance_valid(player):
			out.append(player)
	return out


func _connected_players() -> Array[Player]:
	var out: Array[Player] = []
	if WorldRuntime.current == null:
		return out
	var hold := WorldRuntime.current.players_root
	if hold == null:
		return out
	for node: Node in hold.get_children():
		var player := node as Player
		if player != null and is_instance_valid(player) and not player.is_dead():
			out.append(player)
	return out


@rpc("authority", "call_remote", "reliable")
func _apply_state(data: Dictionary) -> void:
	from_save_dict(data)
