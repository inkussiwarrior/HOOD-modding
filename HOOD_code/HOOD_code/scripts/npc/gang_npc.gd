class_name GangNpc
extends HostileNpc

## Street member of a gang from [GangCatalog]. Same pack behaviour as the
## base crew fighter, plus three things:
##
## - they carry a [member faction], so their name and colour come from the gang
## - killing your own crew costs household respect; rival kills do not
##   raise it (missions do)
## - Kastel never turn on a player (and players can't hurt them); Harbour
##   Boys fill a suspicion eye first, then draw at 100%
##
## Faction comes in on the spawn payload (see [method WorldRuntime.spawn_npc]),
## which runs on every peer, so no extra replication is needed. Map-placed
## members can set it in the inspector instead.

## Full width of their forward cone when hunting on sight, in degrees.
const SIGHT_ANGLE := 64.0
const SCAN_INTERVAL := 0.35
## Post guards ([method is_post_guard]) react to a shot or swing this close
## (kept short so a fight out in the sewer tunnel is not theirs).
const POST_HEAR_RANGE := 12.0
## One post guard drawing pulls the others within this range.
const POST_ALERT_RANGE := 40.0
## A Harbour Boy run over ([method on_run_over_by]) pulls every Harbour Boy
## this close onto the driver.
const RUN_OVER_CREW_RANGE := 25.0
## Harbour eye this full: one "back off" bark ([constant WARN_LINES]) before
## they draw. Re-armed once the eye drains under [constant WARN_REARM].
const WARN_AT := 0.5
const WARN_REARM := 0.15
const WARN_LINES := [
	"Yo. You lost, or you looking for a problem?",
	"Keep walking, pal. This ain't your block.",
	"Back the fuck up. I'm not asking twice.",
	"You got business here? No? Then fuck off.",
]

## Story flag that makes Harbour Boys wary of players: Tino handing over the
## First Job ([QuestDialogue] `tino_heist`). Before it they fill no suspicion
## eye, a [HeistSite] box does not draw them and Turf street ambushes stay off
## ([method harbour_wary]). A hit still makes them fight back.
const WARY_AFTER := &"heist_talk"
## A body that draws this close to the box of the heist site being robbed
## defends it ([member heist_site_id]): door guards and the yard outside.
const HEIST_DEFEND_MARGIN := 10.0

## [method harbour_wary] cache: -1 unknown (re-read after QuestLog changes).
static var _wary_state := -1
static var _wary_hooked := false
## [method running_site_id] cache: the heist it was read for and its site.
static var _site_heist: StringName = &""
static var _site_id: StringName = &""

@export var faction: StringName = &""
## Range they spot a player at while hunting on sight.
@export var sight_range: float = 15.0
## Seconds of being watched before a Harbour Boy draws (crouched: slower,
## see [constant Npc.CROUCH_NOTICE]). Long enough to read the eye, hear the
## warning and walk off.
@export var notice_seconds: float = 9.0
## Seconds for a full Harbour Boy eye to drain once the player is out of sight.
@export var notice_decay_seconds: float = 6.0

## Set by scripted encounters that want a hostile crew standing around
## instead of opening up. They still fight back when hit.
var hold_fire: bool = false
## Server. Scripted walk (an HQ raid): head here over the navmesh and draw on
## the first player seen on the way. Vector3.INF = off.
var march_target := Vector3.INF
## Server. Pace of the march ([method march_to]): <= 0 runs at
## [member chase_speed]; a searching raider walks ([member Npc.walk_speed]).
var march_speed := -1.0
## Server. Crouch once at [member march_target] (a raider rummaging through a
## flat, [method Turf._raid_search_step]).
var march_rummage := false
## Server. Flat raiders open shut doors on their march, the way residents do.
var raid_keys := false
## Server. Running for it ([method flee_to]): no more fighting back.
var fleeing := false
## Server. The [HeistSite] this body defends: heist reinforcements
## ([method Heists._spawn_wave]) and anyone who draws in or by the site of a
## live run. While that run is live the hunt is held ([method _hunt_held]).
var heist_site_id: StringName = &""

var _scan_left: float = 0.0
var _guard: NpcGuard
## Server. [member hold_fire] from before [method join_fight].
var _fight_held := false
## Server. The "back off" bark for this fill of the eye is spent.
var _warned := false


func _init() -> void:
	floor_guarded = true


## The floor guard keeps a sleeping interior awake while this body hunts in
## it ([method Npc._guard_floor]), and while it marches on a raided door
## (batch 19: a Home Turf raider whose walk crossed a sleeping building's
## hollow froze there for good, moved spots included: it never arrived).
func _floor_hunting() -> bool:
	return _aggro or opens_doors()


func _combat_source() -> StringName:
	return faction if faction != &"" else super._combat_source()


## Harbour Boys kick a shut door that is between them and whoever they are
## chasing. Other crews still path around it.
func can_breach_doors() -> bool:
	return faction == &"harbour" and _aggro and health > 0.0


func set_faction(id: StringName) -> void:
	faction = id
	if is_inside_tree():
		_apply_faction()


func can_talk() -> bool:
	return faction != &"harbour"


func can_carry() -> bool:
	return faction != &"harbour"


func is_busy() -> bool:
	return super.is_busy() or (faction == &"harbour" and _suspicion > 0.01) \
		or march_target != Vector3.INF or (_guard != null and _guard.is_fighting())


## Server. Start a scripted walk to [param at]; see [member march_target].
## [param speed] > 0 walks at that pace (the walk cycle plays) instead of
## running; [param rummage] crouches there on arrival.
func march_to(at: Vector3, speed: float = -1.0, rummage: bool = false) -> void:
	march_target = at
	march_speed = speed
	march_rummage = rummage
	leash_range = 0.0
	pinned = false
	_scan_left = 0.0


## Server. A street shootout with [param rivals] ([GangFightEvent]): this
## body shoots their fighters on sight ([method NpcGuard.for_fight]) and is
## shot by them and by any Kastel watch in range. Players are left alone
## ([member hold_fire]) unless they shoot first.
func join_fight(rivals: Array) -> void:
	if has_meta(NpcGuard.FIGHT_META):
		return
	set_meta(NpcGuard.FIGHT_META, true)
	if _guard != null:
		_guard.stop()
	_guard = NpcGuard.for_fight(self, faction, rivals)
	_fight_held = hold_fire
	hold_fire = true


## Server. The shootout is over for this body: back to what it was.
func leave_fight() -> void:
	if not has_meta(NpcGuard.FIGHT_META):
		return
	remove_meta(NpcGuard.FIGHT_META)
	if _guard != null:
		_guard.stop()
	_guard = null
	hold_fire = _fight_held


## Server. Shooting at a rival crew right now (not at a player).
func is_fighting_rival() -> bool:
	return _guard != null and _guard.is_fighting()


## Server. Drop the fight and run to [param at] (a raider driven off).
func flee_to(at: Vector3) -> void:
	fleeing = true
	hold_fire = true
	if _aggro:
		_reset_hunt()
	march_to(at)


func opens_doors() -> bool:
	return raid_keys and march_target != Vector3.INF


func _keeps_full_rate() -> bool:
	if faction == &"harbour" and _suspicion > 0.01 and not _aggro:
		return true
	return march_target != Vector3.INF or (_guard != null and _guard.is_fighting())


func _apply_archetype() -> void:
	super._apply_archetype()
	_apply_faction()


func _apply_faction() -> void:
	if faction == &"" or not GangCatalog.has_gang(faction):
		return
	display_name = GangCatalog.member_name(faction)
	storage_label = "%s's pockets" % display_name
	if name_tag != null:
		name_tag.text = display_name
	if interactable != null:
		interactable.display_name = display_name
		interactable.refresh_visuals()
	_refresh_living_interactable()
	var data := GangCatalog.gang(faction)
	if character == null:
		return
	# Gang uniform from the catalog, whatever spawned or placed this body:
	# body, seeded look and worn colours (see GangCatalog `model` / `look` / `worn`).
	var model := GangCatalog.member_model(faction)
	if not model.is_empty() and character.model_path() != model:
		character.set_model_path(model)
	if data.has("tint"):
		var tint: Color = data["tint"]
		character.apply_tint(Color.WHITE.lerp(tint, 0.42))
	apply_random_look(data.get("look", ""))
	var worn := GangCatalog.member_worn(faction)
	if not worn.is_empty():
		worn_string = worn
		character.set_worn_pieces(GangCatalog.member_worn_pieces(faction))


func _pins_full_rate() -> bool:
	return _keeps_full_rate() or super._pins_full_rate()


func _simulate(delta: float) -> void:
	if NetUtil.is_server(self) and not _aggro and health > 0.0 and not _ragdolling:
		if _guard == null and faction != &"":
			_guard = NpcGuard.for_faction(self, faction)
		if _guard != null and _talking_to == 0 and _guard.tick(delta):
			return
		if march_target != Vector3.INF:
			_simulate_march(delta)
			return
	if NetUtil.is_server(self) and not _aggro and health > 0.0 and faction != &"harbour":
		_scan_left -= delta
		if _scan_left <= 0.0:
			_scan_left = SCAN_INTERVAL
			_hunt_on_sight()
	super._simulate(delta)


## Raid walk: no suspicion eye, they came to fight. Doors on the way are
## kicked once they are hunting (see [method can_breach_doors]).
func _simulate_march(delta: float) -> void:
	_scan_left -= delta
	if _scan_left <= 0.0 and not fleeing and not hold_fire:
		_scan_left = SCAN_INTERVAL
		var seen := _spot_player()
		if seen != null:
			say_line(_shout())
			_start_aggro(seen)
			return
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0
	# A squad marches to one point: keep the bodies apart on the way.
	var walking := march_speed > 0.0
	ped_hunt_toward(null, march_target, delta, march_speed if walking else chase_speed)
	if _state == 1 and not walking:
		_state = STATE_CHASE
	elif _state == 0 and march_rummage:
		_state = STATE_CROUCH
	nav.move(delta)
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state


func _exit_tree() -> void:
	_let_go_awake()


## Harbour Boys watch first. Kastel (when hostile) still draw on sight.
func _tick_gun_spot(delta: float) -> void:
	if faction == &"harbour":
		_tick_harbour_notice(delta)
		return
	super._tick_gun_spot(delta)


## Server. Harbour Boys notice players at all: false on a household that has
## not been handed the First Job yet ([constant WARY_AFTER]). Cached; the
## cache drops whenever QuestLog changes (save load, wipe, a row done), so a
## save past the talk (backfilled by QuestLog) reads true at once.
static func harbour_wary() -> bool:
	if _wary_state < 0:
		if QuestLog == null:
			return true
		if not _wary_hooked:
			_wary_hooked = true
			QuestLog.quests_changed.connect(_forget_wary)
		_wary_state = 1 if QuestLog.is_done(WARY_AFTER) else 0
	return _wary_state == 1


static func _forget_wary() -> void:
	_wary_state = -1


func _tick_harbour_notice(delta: float) -> void:
	if hold_fire or _talking_to != 0 or _ragdolling or _aggro or health <= 0.0 \
			or not harbour_wary():
		if _suspicion > 0.0:
			_clear_suspicion()
		return
	var target := _spot_player()
	if target != null:
		_suspect_peer = target.peer_id
		_suspect_seen = true
		_suspect_dist = _horizontal_distance(target.global_position)
		_set_suspicion(_suspicion + delta * notice_fill_for(
			1.0 / maxf(notice_seconds, 0.05), target))
		if _suspicion >= 1.0:
			_clear_suspicion()
			_warned = false
			say_line(_shout())
			_start_aggro(target)
		elif _suspicion >= WARN_AT and not _warned:
			_warned = true
			say_line(WARN_LINES[randi() % WARN_LINES.size()])
		return
	_suspect_seen = false
	if _suspicion > 0.0:
		_set_suspicion(_suspicion - delta / maxf(notice_decay_seconds, 0.05))
	if _suspicion < WARN_REARM:
		_warned = false
	if _suspicion <= 0.0:
		_suspect_peer = 0


## Hostile gangs pick a fight the moment they see you. Harbour Boys use the
## suspicion eye instead.
func _hunt_on_sight() -> void:
	if faction == &"" or faction == &"harbour" or hold_fire or _talking_to != 0 or _ragdolling:
		return
	if Gangs == null or not Gangs.is_hostile(faction):
		return
	var target := _spot_player()
	if target != null:
		say_line(_shout())
		_start_aggro(target)


func _spot_player() -> Player:
	var forward := -global_basis.z
	var eye := global_position + Vector3.UP * (
		combat.eye_height() if combat != null else NpcCombat.STAND_EYE)
	var best: Player = null
	var best_dist := INF
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var to := player.los_position()
		var dist := _flat_distance(eye, to)
		var limit := notice_range_for(sight_range, player)
		if dist >= best_dist or not notice_reaches(eye, to, forward, limit, SIGHT_ANGLE * 0.5):
			continue
		if not _has_los(player):
			continue
		best_dist = dist
		best = player
	return best


func _start_aggro(player: Player) -> void:
	if is_family_crew() or fleeing:
		return
	var was := _aggro
	if _guard != null:
		_guard.stop()
	super._start_aggro(player)
	_clear_suspicion()
	if not was and _aggro and heist_site_id == &"":
		heist_site_id = _running_site_here()
	if not was and _aggro and faction == &"harbour":
		PoliceNpc.notice_crew_crime(self, &"aggro")
	if not was and _aggro and is_post_guard():
		_alert_post(player)


## Server. A heist's defenders and reinforcements, and a mission's crew,
## stay on the players while that job runs: no leash, no lost-sight timer
## (see [method HostileNpc._hunt_held]).
func _hunt_held() -> bool:
	if Heists == null or fleeing or march_target != Vector3.INF:
		return false
	if heist_site_id != &"" and heist_site_id == running_site_id():
		return true
	return has_meta(&"mission_npc") and Heists.missions != null and Heists.missions.active()


## Server. The [HeistSite] id of the heist running now (&"" with none), the
## same answer as [method Heists.site_open] without a catalog scan: held
## hunts read it every tick.
static func running_site_id() -> StringName:
	if Heists == null or not Heists.is_running():
		return &""
	var heist := Heists.active_heist()
	if heist != _site_heist:
		_site_heist = heist
		_site_id = StringName(HeistCatalog.heist(heist).get("site", &""))
	return _site_id


## The site id of the heist running now when this body stands in or within
## [constant HEIST_DEFEND_MARGIN] of its box, else &"".
func _running_site_here() -> StringName:
	var site_id := running_site_id()
	if site_id == &"":
		return &""
	var site := HeistSite.find(site_id, get_tree())
	if site != null and site.contains_point(global_position, HEIST_DEFEND_MARGIN):
		return site_id
	return &""


## A map-placed guard with no gang that stands armed (the black market's
## door men, archetype `armed`). Calm until provoked: a shot or a swing they
## see close by, or a hit, puts every post guard in [constant POST_ALERT_RANGE]
## on that player.
func is_post_guard() -> bool:
	return guard_armed and faction == &"" and march_target == Vector3.INF


func hear_combat(origin: Vector3, kind: StringName) -> void:
	if not is_post_guard():
		super.hear_combat(origin, kind)
		return
	if not NetUtil.is_server(self) or _aggro or health <= 0.0 or _ragdolling:
		return
	if global_position.distance_to(origin) > POST_HEAR_RANGE:
		return
	# Only the player who fired or swung (the origin is their body or muzzle),
	# and only one this guard can see: a fight behind a wall is not theirs.
	var player := _player_near(origin)
	if player != null and player.global_position.distance_to(origin) <= 2.5 and _has_los(player):
		say_line(_shout())
		_start_aggro(player)


func _alert_post(player: Player) -> void:
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var other := node as GangNpc
		if other != null and other != self and other.is_post_guard() \
				and other.global_position.distance_to(global_position) <= POST_ALERT_RANGE:
			other.join_chase(player)


## Server: [param driver] ran this body over ([method Vehicle._server_run_over]).
## A Harbour Boy takes it like a round: he (if he lives) and every Harbour
## Boy within [constant RUN_OVER_CREW_RANGE] go for the driver, his hangout
## too. Other gangs leave a run-over as damage only.
func on_run_over_by(driver: Player, killed: bool) -> void:
	if not NetUtil.is_server(self) or faction != &"harbour" or is_family_crew():
		return
	if driver == null or driver.is_dead() or not is_inside_tree():
		return
	if not killed:
		_start_aggro(driver)
		if _aggro and combat != null:
			combat.notice_hurt()
	raise_hangout_alert(driver)
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var mate := node as GangNpc
		if mate == null or mate == self or mate.faction != faction or mate.health <= 0.0:
			continue
		if mate.global_position.distance_to(global_position) <= RUN_OVER_CREW_RANGE:
			mate.join_chase(driver)


## A round from the rival crew in a shootout is theirs to answer
## ([NpcGuard]), not a reason to hunt the nearest player.
func _on_damaged(amount: float) -> void:
	if has_meta(NpcGuard.FIGHT_META) and _last_source != &"player":
		return
	super._on_damaged(amount)


func _on_committed_attack(kind: StringName) -> void:
	if faction == &"":
		return
	if kind == &"melee" and faction != &"harbour":
		return
	PoliceNpc.notice_crew_crime(self, kind)


## The household's own crew. Players can't hurt them; rival gangs still can.
func is_family_crew() -> bool:
	return faction != &"" and Gangs != null and faction == Gangs.family_id()


func apply_hit(amount: float, hit_from: Vector3, knockback: float,
		shot_dir: Vector3 = Vector3.ZERO, source: StringName = &"") -> void:
	if source == &"player" and is_family_crew():
		return
	super.apply_hit(amount, hit_from, knockback, shot_dir, source)


func _on_died() -> void:
	if _guard != null:
		_guard.stop()
	if NetUtil.is_server(self) and faction != &"" and Gangs != null:
		Gangs.member_killed(faction, &"", archetype, _last_source)
	if NetUtil.is_server(self) and faction == Turf.FACTION and _last_source == &"player" and Achievements != null:
		Achievements.server_count(last_hit_peer, Achievements.STAT_HARBOUR_KILLS)
	super._on_died()


func _rob_succeed(player: Player) -> void:
	super._rob_succeed(player)
	if NetUtil.is_server(self) and faction != &"":
		Gangs.member_robbed(faction)


## Going for their pockets and missing still counts as going for them.
func _rob_fail(player: Player) -> void:
	super._rob_fail(player)
	if NetUtil.is_server(self) and faction != &"":
		Gangs.member_robbed(faction)


func _shout() -> String:
	const LINES := [
		"That's him! That's the motherfucker!",
		"You've got some fucking nerve.",
		"Wrong block, wrong day.",
		"Get him!",
	]
	return LINES[randi() % LINES.size()]
