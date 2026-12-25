class_name GangContactNpc
extends Npc

## A named Kastel contact ([ContactCatalog]). Spawned by a [ContactPost] once
## the family rank allows. Most stay planted; a contact with `wander_radius`
## walks their yard and may smoke while idle (Tino). A `story_lead` contact
## the story has not introduced yet gives a brush-off line. None of them can
## be robbed, ragdolled, or damaged.
##
## Everything they say comes from [ContactCatalog] / [GangDialogue]. Talking
## to them hands out jobs and takes them back in. Multi-page talks work the
## same way quest talks do: the page walker keeps state per peer and a
## Continue row moves it along.
##
## A bulk order ([BulkOrder], Bones) ends its offer on a terms screen
## instead of taking the job: [-] / [+] rows step the jar count inside
## today's range, the Deal row shows the lump sum, and one push a day asks
## for a better price. The open order's row hands the whole count over.

const OPT_HIRE := &"gang_hire"
const OPT_SMALLTALK := &"gang_smalltalk"
const TAKE_PREFIX := "gang_take:"
const STATUS_PREFIX := "gang_status:"
const TURNIN_PREFIX := "gang_turnin:"
const BULK_GIVE_PREFIX := "gang_bulk_give:"
const BULK_LESS := &"gang_bulk_less"
const BULK_MORE := &"gang_bulk_more"
const BULK_DEAL := &"gang_bulk_deal"
const BULK_PUSH := &"gang_bulk_push"
## Tag on the reply that hands a finished job in ("[DONE] Pick up the van"),
## translated on its own like [constant Npc.ROB_TAG].
# TRANSLATORS: tag on a reply button, in brackets before a job's title: "[DONE] Pick up the van" (the job is finished, hand it in).
const DONE_TAG := "DONE"  # MSGCTXT: bracket tag

const AFTER_NONE := &"none"
const AFTER_TAKE := &"take"
const AFTER_TURNIN := &"turnin"
## The offer's last page leads on to the bulk terms screen.
const AFTER_TERMS := &"terms"

## Replicated [member Npc.net_state] while parked on a chair.
const STATE_SIT := 9
const SIT_SECONDS := Vector2(5.0, 10.0)
const SIT_COOLDOWN := Vector2(14.0, 30.0)
const SIT_WALK_GIVE_UP := 12.0
const SIT_REACH := 0.55
const SIT_EASE_SECONDS := 0.35

@export var contact: StringName = &""

## peer_id -> { pages, page, after, job }
var _gang_talk_by_peer: Dictionary = {}
## peer_id -> { job, jars }: the count on the bulk terms screen.
var _bulk_pick_by_peer: Dictionary = {}

var _sit_seat: Couch
var _sit_slot := -1
var _sit_seated := false
var _sit_left := 0.0
var _sit_walk := 0.0
var _sit_cooldown := 8.0
var _sit_ease: Tween
var _guard: NpcGuard
## The building around the post (Variant so a freed one reads null); looked
## up once.
var _interior: Variant = null
var _interior_checked := false


func _ready() -> void:
	super._ready()
	add_to_group(ContactCatalog.GROUP)


func set_contact(id: StringName) -> void:
	contact = id
	if is_inside_tree():
		_apply_contact()


func gang() -> StringName:
	return ContactCatalog.gang_of(contact)


func _apply_archetype() -> void:
	super._apply_archetype()
	_apply_contact()


func _apply_contact() -> void:
	if contact == &"" or not ContactCatalog.has_contact(contact):
		return
	display_name = ContactCatalog.display_name(contact)
	storage_label = "%s's pockets" % display_name
	if name_tag != null:
		name_tag.text = display_name
	if interactable != null:
		interactable.display_name = display_name
		interactable.refresh_visuals()
	if character != null:
		var model := ContactCatalog.model_path(contact)
		if not model.is_empty() and character.model_path() != model:
			character.set_model_path(model)
	_apply_patrol()


## Tino (and anyone else with a catalog wander radius) walks the HQ instead
## of standing on the marker. Smoke is an idle pose, not a planted group.
func _apply_patrol() -> void:
	var radius := ContactCatalog.wander_radius(contact)
	if radius < 0.5:
		return
	pinned = false
	walk_speed = maxf(walk_speed, 1.15)
	idle_time_range = Vector2(3.0, 8.0)
	idle_smoke = ContactCatalog.idle_smoke(contact)
	var home := home_position
	if home == Vector3.ZERO:
		home = global_position
	bind_hangout(home, radius, 80.0)
	_ensure_brain()


# --------------------------------------------------------------------------
# Chair breaks (catalog `sits`)
# --------------------------------------------------------------------------

func _simulate(delta: float) -> void:
	if _interior_asleep():
		velocity = Vector3.ZERO
		return
	if _sit_ease != null and _sit_ease.is_running() and not _sit_seated:
		velocity = Vector3.ZERO
		net_position = global_position
		return
	nav.tick_door_behind(delta)
	if _tick_guard(delta):
		return
	if not ContactCatalog.sits(contact) or pinned:
		super._simulate(delta)
		return
	if _sit_seat != null and not is_instance_valid(_sit_seat):
		_sit_seat = null
		_sit_seated = false
		_sit_slot = -1
	if _sit_seated:
		_tick_seated(delta)
		return
	if _sit_seat != null:
		if _talking_to != 0 or _panic_left > 0.0:
			_drop_seat_claim()
		else:
			_tick_walk_to_seat(delta)
			return
	_sit_cooldown -= delta
	if _sit_cooldown <= 0.0 and _state == 0 and _talking_to == 0 and _panic_left <= 0.0:
		_sit_cooldown = randf_range(SIT_COOLDOWN.x, SIT_COOLDOWN.y)
		_pick_seat()
	super._simulate(delta)


## Near a player a calm contact thinks on its turn; a guard fight (aiming,
## turning, firing) stays on every tick. Sat on a chair counts as still.
func _calm_idle() -> bool:
	if _guard != null and _guard.is_fighting():
		return false
	if _sit_seated:
		return _state == 0 and not is_busy()
	return super._calm_idle()


## Kastel contacts shoot at Harbour Boys who come for the house (see
## [NpcGuard]); a chair or a chat does not stop them.
func _tick_guard(delta: float) -> bool:
	if not NetUtil.is_server(self) or is_dead() or _ragdolling:
		return false
	if _guard == null:
		_guard = NpcGuard.for_faction(self, gang())
		if _guard == null:
			return false
	if not _guard.tick(delta):
		return false
	if _talking_to != 0:
		_close_talk()
	if _sit_seated:
		_stand_up()
	elif _sit_seat != null:
		_drop_seat_claim()
	return true


## A dormant building's floors don't collide, so a contact posted inside one
## (Zakaria upstairs at HQ) holds still until it wakes instead of falling
## through to the ground floor.
func _interior_asleep() -> bool:
	if not _interior_checked:
		_interior_checked = true
		var home := home_position if home_position != Vector3.ZERO else global_position
		_interior = BuildingInterior.around(home + Vector3.UP * 0.5, get_tree())
	if not is_instance_valid(_interior):
		return false
	var b := _interior as BuildingInterior
	return not b.is_interior_active() and b.holds_point(global_position, 1.0)


func _update_visual() -> void:
	var want := net_state == STATE_SIT and not is_dead() and not _ragdolling
	if character != null and character.is_seated() != want:
		character.set_seated(want)
	super._update_visual()


func _pick_seat() -> void:
	var reach := ContactCatalog.wander_radius(contact) + 3.0
	var home := home_position if home_position != Vector3.ZERO else global_position
	var best: Couch
	var best_d := INF
	# Removed scene props leave placed_prop (WorldRuntime._retire_scene_prop).
	for node: Node in get_tree().get_nodes_in_group(Couch.GROUP):
		var seat := node as Couch
		if seat == null or seat.can_sleep or not seat.is_in_group(&"placed_prop"):
			continue
		if absf(seat.global_position.y - home.y) > 1.2 \
				or absf(seat.global_position.y - global_position.y) > 1.2:
			continue
		var d := seat.global_position.distance_to(home)
		if d > reach or d >= best_d or not seat.has_free_seat():
			continue
		best = seat
		best_d = d
	if best == null:
		return
	var slot := best.claim_npc_seat(self)
	if slot < 0:
		return
	_sit_seat = best
	_sit_slot = slot
	_sit_walk = 0.0
	nav.reset_goal_progress()


func _tick_walk_to_seat(delta: float) -> void:
	_sit_walk += delta
	if _sit_walk > SIT_WALK_GIVE_UP:
		_drop_seat_claim()
		_enter_idle()
		return
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0
	var goal := _sit_seat.stand_position()
	var flat := goal - global_position
	flat.y = 0.0
	var same_floor := absf(goal.y - global_position.y) <= 0.8
	var blocked := nav.goal_stuck(goal, delta)
	if flat.length() <= SIT_REACH or blocked:
		# Under or over the chair on another floor: never pop through it.
		# Blocked by furniture: right next to the chair still sits.
		if same_floor and (not blocked or flat.length() <= GOAL_NEAR_ENOUGH):
			_sit_down()
		else:
			_drop_seat_claim()
			_enter_idle()
		return
	ped_chase_toward(goal, delta, walk_speed)
	_state = 1
	nav.move(delta)
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state


func _sit_down() -> void:
	var xform := _sit_seat.sit_transform(_sit_slot)
	velocity = Vector3.ZERO
	var yaw := xform.basis.get_euler().y
	if global_position.distance_to(xform.origin) > 0.25:
		# Stopped a step short (furniture in the way): ease in, don't pop.
		_sit_ease = PhysicsUtil.tween_for(self).set_parallel()
		_sit_ease.tween_property(self, "global_position", xform.origin, SIT_EASE_SECONDS)
		_sit_ease.tween_property(self, "rotation:y",
			rotation.y + wrapf(local_yaw_for(yaw) - rotation.y, -PI, PI), SIT_EASE_SECONDS)
	else:
		global_position = xform.origin
		set_world_yaw(yaw)
	_sit_seated = true
	_sit_left = randf_range(SIT_SECONDS.x, SIT_SECONDS.y)
	_state = 0
	stand_pose = -1
	net_position = global_position
	net_yaw = world_yaw()
	net_state = STATE_SIT


func _tick_seated(delta: float) -> void:
	velocity = Vector3.ZERO
	if _talking_to == 0:
		_sit_left -= delta
	if _sit_left <= 0.0 or _panic_left > 0.0:
		_stand_up(_panic_left <= 0.0)
		return
	net_position = global_position
	net_yaw = world_yaw()
	net_state = STATE_SIT


## [param smooth] slides off the chair (a calm stand); a fight pops straight up.
func _stand_up(smooth: bool = false) -> void:
	if _sit_ease != null and _sit_ease.is_valid():
		_sit_ease.kill()
	var out := _sit_seat.stand_position() if is_instance_valid(_sit_seat) else global_position
	_drop_seat_claim()
	if smooth and global_position.distance_to(out) > 0.25:
		_sit_ease = PhysicsUtil.tween_for(self)
		_sit_ease.tween_property(self, "global_position", out, SIT_EASE_SECONDS)
	else:
		global_position = out
	_enter_idle()
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state


func _drop_seat_claim() -> void:
	if is_instance_valid(_sit_seat):
		_sit_seat.release_npc_seat(self)
	_sit_seat = null
	_sit_slot = -1
	_sit_seated = false


func _exit_tree() -> void:
	_drop_seat_claim()
	nav.close_door_behind_now()


## The Family's people have keys to the house: doors on their way open.
func opens_doors() -> bool:
	return true


func _ambient_line() -> String:
	var lines: Array = ContactCatalog.contact(contact).get("ambient", [])
	if lines.is_empty():
		return super._ambient_line()
	return str(lines[randi() % lines.size()])


# --------------------------------------------------------------------------
# Dialogue
# --------------------------------------------------------------------------

func is_protected_npc() -> bool:
	return true


func can_be_robbed() -> bool:
	return false


func _open_dialogue(player: Player) -> void:
	if contact == &"" or not ContactCatalog.has_contact(contact):
		super._open_dialogue(player)
		return
	var talk_id := QuestLog.auto_talk_id(archetype, contact)
	if talk_id != &"":
		if not Gangs.contact_met(contact):
			Gangs.mark_contact_met(contact)
		_begin_quest_talk(talk_id, player, 0)
		return
	if not Gangs.contact_unlocked(contact):
		var brush := ContactCatalog.locked_line(contact)
		_present_to(player.peer_id, brush if not brush.is_empty() else "What's up kid?", [
			{"id": &"leave", "label": "Leave"},
		])
		return
	if not Gangs.contact_met(contact):
		Gangs.mark_contact_met(contact)
		_begin_gang_talk(player, GangDialogue.intro_pages(contact), AFTER_NONE)
		return
	_present_to(player.peer_id, _open_line(), _gang_options())


func _handle_option(option_id: StringName, peer: int) -> void:
	if contact == &"" or not ContactCatalog.has_contact(contact):
		super._handle_option(option_id, peer)
		return
	var player := NetUtil.player_for_peer(peer)
	if player == null:
		return
	if option_id == &"leave":
		_gang_talk_by_peer.erase(peer)
		_bulk_pick_by_peer.erase(peer)
		super._handle_option(option_id, peer)
		return
	if option_id == GangDialogue.CONTINUE:
		_advance_gang_talk(player)
		return
	if option_id == BULK_LESS or option_id == BULK_MORE:
		_step_bulk(player, -1 if option_id == BULK_LESS else 1)
		return
	if option_id == BULK_DEAL:
		_bulk_deal(player)
		return
	if option_id == BULK_PUSH:
		_bulk_push(player)
		return
	var raw := String(option_id)
	if raw.begins_with(BULK_GIVE_PREFIX):
		_bulk_give(player, StringName(raw.substr(BULK_GIVE_PREFIX.length())))
		return
	if raw.begins_with(TAKE_PREFIX):
		_offer_job(player, StringName(raw.substr(TAKE_PREFIX.length())))
		return
	if raw.begins_with(STATUS_PREFIX):
		var job := StringName(raw.substr(STATUS_PREFIX.length()))
		_present_to(peer, GangDialogue.progress_line(job), _gang_options())
		return
	if raw.begins_with(TURNIN_PREFIX):
		_turn_in_job(player, StringName(raw.substr(TURNIN_PREFIX.length())))
		return
	if option_id == OPT_HIRE:
		_present_to(peer, _hire_line(), _gang_options())
		return
	if option_id == OPT_SMALLTALK:
		_present_to(peer, _talk_line(), _gang_options())
		return
	var window := ContactCatalog.window_option(contact)
	if not window.is_empty() and option_id == StringName(window.get("id", &"")):
		_open_contact_window(player, StringName(window.get("window", &"")))
		return
	var talk_id := QuestLog.talk_for_option(archetype, option_id, contact)
	if talk_id != &"":
		_begin_quest_talk(talk_id, player, 0)
		return
	super._handle_option(option_id, peer)


## Server: the catalog `window` reply ([method ContactCatalog.window_option])
## opens that UI window on [param player]'s screen (Zakaria's build window).
func _open_contact_window(player: Player, window_id: StringName) -> void:
	if player == null or window_id == &"":
		return
	if player.is_local:
		_show_contact_window(window_id)
	else:
		_rpc_show_contact_window.rpc_id(player.peer_id, window_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_show_contact_window(window_id: StringName) -> void:
	_show_contact_window(window_id)


func _show_contact_window(window_id: StringName) -> void:
	if UIManager.find_window(window_id) != null:
		UIManager.open(window_id)


## "[DONE] <job title>": hand a finished job in.
static func done_label(job_id: StringName) -> String:
	return "[%s] %s" % [DONE_TAG, GangJobs.title(job_id)]


## Reply rows built from live gang state.
func _gang_options() -> Array:
	var rows: Array = []
	for job: Variant in Gangs.open_jobs(contact):
		var job_id := StringName(job)
		if GangJobs.is_bulk(job_id):
			var jars := Gangs.bulk_jars(job_id)
			rows.append({
				"id": StringName(BULK_GIVE_PREFIX + String(job_id)),
				"label": Loc.plural("Hand over %d jar", "Hand over %d jars", jars) % jars,
			})
		elif Gangs.job_status(job_id) == Gangs.JOB_READY:
			rows.append({
				"id": StringName(TURNIN_PREFIX + String(job_id)),
				"label": done_label(job_id),
			})
		else:
			rows.append({
				"id": StringName(STATUS_PREFIX + String(job_id)),
				"label": "About %s" % GangJobs.title(job_id),
			})
	if _offers_work():
		for job: Variant in Gangs.available_jobs(contact):
			var job_id := StringName(job)
			rows.append({
				"id": StringName(TAKE_PREFIX + String(job_id)),
				"label": "Work: %s" % GangJobs.title(job_id),
			})
	if Gangs.hireable(gang()):
		rows.append({"id": OPT_HIRE, "label": "Can you spare men for a job?"})
	var window := ContactCatalog.window_option(contact)
	if not window.is_empty():
		rows.append({"id": StringName(window.get("id", &"")), "label": String(window.get("label", ""))})
	if rows.is_empty() and not Gangs.contact_quiet(contact):
		rows.append({"id": OPT_SMALLTALK, "label": "Anything going on?"})
	var extra := QuestLog.extra_options(archetype, contact)
	if extra.is_empty():
		rows.append({"id": &"leave", "label": "Leave"})
		return rows
	rows.append_array(extra)
	rows.append({"id": &"leave", "label": "Leave"})
	return rows


## Tino ([constant TINO]) keeps his work to himself until the Gardener's grow
## setup ([constant STORY_GATE]) is done; the story leads come first.
const TINO := &"kastel_soldier"
const STORY_GATE := &"grow_power"


func _offers_work() -> bool:
	return contact != TINO or QuestLog == null or QuestLog.is_done(STORY_GATE)


func _quest_finish_options() -> Array:
	return _gang_options()


func _open_line() -> String:
	if Gangs.contact_quiet(contact):
		return GangDialogue.day_off_line(contact)
	return GangDialogue.greeting(contact)


func _talk_line() -> String:
	if Gangs.contact_quiet(contact):
		return GangDialogue.day_off_line(contact)
	return _ambient_line()


func _offer_job(player: Player, job_id: StringName) -> void:
	if not Gangs.job_available(job_id):
		var line := GangDialogue.day_off_line(contact) if Gangs.contact_quiet(contact) \
			else GangDialogue.no_work_line(contact)
		_present_to(player.peer_id, line, _gang_options())
		return
	var after := AFTER_TERMS if GangJobs.is_bulk(job_id) else AFTER_TAKE
	_begin_gang_talk(player, GangDialogue.offer_pages(job_id), after, job_id)


func _turn_in_job(player: Player, job_id: StringName) -> void:
	if Gangs.job_status(job_id) != Gangs.JOB_READY:
		_present_to(player.peer_id, GangDialogue.progress_line(job_id), _gang_options())
		return
	_begin_gang_talk(player, GangDialogue.turn_in_pages(job_id), AFTER_TURNIN, job_id)


func _hire_line() -> String:
	return "The Family has men to spare for you. Word's still going around, " \
		+ "so ask me again in a bit."


# --------------------------------------------------------------------------
# Page walker
# --------------------------------------------------------------------------

func _begin_gang_talk(player: Player, pages: PackedStringArray, after: StringName,
		job_id: StringName = &"") -> void:
	if player == null or pages.is_empty():
		return
	_gang_talk_by_peer[player.peer_id] = {
		"pages": pages,
		"page": 0,
		"after": after,
		"job": job_id,
	}
	_show_gang_page(player)


func _advance_gang_talk(player: Player) -> void:
	var state: Dictionary = _gang_talk_by_peer.get(player.peer_id, {})
	if state.is_empty():
		_present_to(player.peer_id, _open_line(), _gang_options())
		return
	state["page"] = int(state.get("page", 0)) + 1
	var pages: PackedStringArray = state.get("pages", PackedStringArray())
	if StringName(state.get("after", AFTER_NONE)) == AFTER_TERMS \
			and int(state["page"]) >= pages.size():
		_gang_talk_by_peer.erase(player.peer_id)
		_show_bulk_terms(player, StringName(state.get("job", &"")))
		return
	_gang_talk_by_peer[player.peer_id] = state
	_show_gang_page(player)


func _show_gang_page(player: Player) -> void:
	var state: Dictionary = _gang_talk_by_peer.get(player.peer_id, {})
	var pages: PackedStringArray = state.get("pages", PackedStringArray())
	if pages.is_empty():
		return
	var last := pages.size() - 1
	var at := clampi(int(state.get("page", 0)), 0, last)
	if at < last or StringName(state.get("after", AFTER_NONE)) == AFTER_TERMS:
		_present_to(player.peer_id, pages[at], GangDialogue.continue_options())
		return
	_gang_talk_by_peer.erase(player.peer_id)
	_finish_gang_talk(StringName(state.get("after", AFTER_NONE)),
		StringName(state.get("job", &"")), player)
	_present_to(player.peer_id, pages[at], _gang_options())


func _finish_gang_talk(after: StringName, job_id: StringName, player: Player) -> void:
	match after:
		AFTER_TAKE:
			Gangs.start_job(job_id, player)
		AFTER_TURNIN:
			Gangs.finish_job(job_id, player)


# --------------------------------------------------------------------------
# Bulk order terms ([BulkOrder])
# --------------------------------------------------------------------------

## The terms screen: [param text] (his quote by default) over the [-] / [+]
## rows, the Deal row and, once a day, the push.
func _show_bulk_terms(player: Player, job_id: StringName, text: String = "") -> void:
	var peer := player.peer_id
	if not Gangs.job_available(job_id):
		_bulk_pick_by_peer.erase(peer)
		var line := GangDialogue.day_off_line(contact) if Gangs.contact_quiet(contact) \
			else GangDialogue.no_work_line(contact)
		_present_to(peer, line if text.is_empty() else text, _gang_options())
		return
	var span := Gangs.bulk_range()
	var row: Dictionary = _bulk_pick_by_peer.get(peer, {})
	var jars := Gangs.bulk_clamp(int(row.get("jars", span.y)))
	_bulk_pick_by_peer[peer] = {"job": job_id, "jars": jars}
	if text.is_empty():
		text = GangDialogue.bulk_terms_line(jars, Gangs.bulk_quote(jars))
	_present_to(peer, text, _bulk_options(jars))


func _bulk_options(jars: int) -> Array:
	var span := Gangs.bulk_range()
	var rows: Array = []
	if jars > span.x:
		rows.append({"id": BULK_LESS,
			"label": Loc.plural("[-] %d jar", "[-] %d jars", jars - 1) % (jars - 1)})
	if jars < span.y:
		rows.append({"id": BULK_MORE,
			"label": Loc.plural("[+] %d jar", "[+] %d jars", jars + 1) % (jars + 1)})
	rows.append({"id": BULK_DEAL,
		"label": Loc.plural("Deal: %d jar for %s", "Deal: %d jars for %s", jars) % [
			jars, GameState.format_money(jars * Gangs.bulk_quote(jars))]})
	if Gangs.bulk_push() == BulkOrder.PUSH_NONE:
		rows.append({"id": BULK_PUSH, "label": "Push for a better price"})
	rows.append({"id": &"leave", "label": "Leave"})
	return rows


func _bulk_job(peer: int) -> StringName:
	var row: Dictionary = _bulk_pick_by_peer.get(peer, {})
	return StringName(row.get("job", BulkOrder.JOB))


func _step_bulk(player: Player, step: int) -> void:
	var peer := player.peer_id
	var row: Dictionary = _bulk_pick_by_peer.get(peer, {})
	row["jars"] = Gangs.bulk_clamp(int(row.get("jars", Gangs.bulk_range().y)) + step)
	_bulk_pick_by_peer[peer] = row
	_show_bulk_terms(player, _bulk_job(peer))


func _bulk_push(player: Player) -> void:
	var job_id := _bulk_job(player.peer_id)
	var result := Gangs.server_bulk_push(job_id)
	if result == BulkOrder.PUSH_WALK:
		_bulk_pick_by_peer.erase(player.peer_id)
		_present_to(player.peer_id, GangDialogue.bulk_push_line(job_id, result), _gang_options())
		return
	_show_bulk_terms(player, job_id, GangDialogue.bulk_push_line(job_id, result))


func _bulk_deal(player: Player) -> void:
	var peer := player.peer_id
	var job_id := _bulk_job(peer)
	var row: Dictionary = _bulk_pick_by_peer.get(peer, {})
	var jars := int(row.get("jars", Gangs.bulk_range().y))
	_bulk_pick_by_peer.erase(peer)
	if not Gangs.server_bulk_start(player, jars, job_id):
		_show_bulk_terms(player, job_id)
		return
	_present_to(peer, GangDialogue.bulk_line(job_id, "deal"), _gang_options())


## The whole count or nothing, like a street buyer.
func _bulk_give(player: Player, job_id: StringName) -> void:
	if not Gangs.server_bulk_hand_in(player, job_id):
		_present_to(player.peer_id, GangDialogue.progress_line(job_id), _gang_options())
		return
	_begin_gang_talk(player, GangDialogue.turn_in_pages(job_id), AFTER_NONE, job_id)


# --------------------------------------------------------------------------
# Respect hooks
# --------------------------------------------------------------------------

func _rob_succeed(player: Player) -> void:
	super._rob_succeed(player)
	if NetUtil.is_server(self):
		Gangs.member_robbed(gang())


func _rob_fail(player: Player) -> void:
	super._rob_fail(player)
	if NetUtil.is_server(self):
		Gangs.member_robbed(gang())


func _on_died() -> void:
	if NetUtil.is_server(self) and contact != &"":
		Gangs.member_killed(gang(), contact, archetype, _last_source)
	super._on_died()


func _close_talk() -> void:
	if _talking_to != 0:
		_gang_talk_by_peer.erase(_talking_to)
		_bulk_pick_by_peer.erase(_talking_to)
	super._close_talk()


func _can_spot_guns() -> bool:
	return false


func can_panic() -> bool:
	return false
