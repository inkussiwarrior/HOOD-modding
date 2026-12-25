class_name PoliceNpc
extends Npc

## Street officer. Patrols unarmed until they clock a held gun, illegal
## goods (weed, product), or someone lockpicking a car, a door or an ATM
## (not their own door or a Door Locksmith job's), then draw and shoot. A
## gun or illegal item inside a vehicle does not count. They have to be on
## foot.
## Unlimited ammo. Holstered again once they drop the hunt.

const SwingDoorScript := preload("res://scripts/props/swing_door.gd")
const AtmScript := preload("res://scripts/props/atm.gd")
const POLICE_GROUP := &"police"
## World + placed props + vehicles + open or swinging door panels. A hit
## between the eye and the player means they are behind cover. The player
## body is not on this mask.
const LOS_MASK := NpcCombat.LOS_MASK
const STATE_NOTICE := 3
const STATE_CHASE := 4
const STATE_SHOOT := 5
## Seconds between looks around for a new suspect (an armed player in sight)
## or a hunting Harbour crew member: each walks every player / NPC and casts
## sight rays. A suspect already picked is watched every tick.
const SCAN_SECONDS := 0.15
## Searching for a suspect holed up indoors ([method PoliceChaseDirector.search_spot]):
## spots are picked this far (m) round the search point, outdoors only, on
## the officer's own level, with a walk there ([method NpcNav.request_wander]).
const SEARCH_RADIUS := Vector2(5.0, 16.0)
## Seconds an officer looks about at each spot, and the longest he walks to one.
const SEARCH_LOOK := Vector2(1.5, 3.5)
const SEARCH_WALK_SECONDS := 14.0
## Share of an officer's round (pistol slug or shotgun pellet) that lands on a
## player ([method Projectile._impact]); NPCs take the full round. 0.14.16:
## 30% less on players.
const PLAYER_SHOT_SCALE := 0.7
## Share of a baton swing's damage that lands on a player ([method _try_swing]);
## NPCs take the full swing. 0.14.16: half on players.
const PLAYER_BATON_SCALE := 0.5
## UNDER ARREST ([method PoliceChaseDirector.is_lethal] false): the officer
## walks up to this ring round the suspect (m, inside
## [constant PoliceChaseDirector.CUFF_RANGE]) to cuff him, gun and baton away.
const ARREST_STAND_OFF := 0.85
## [member net_alert] while hunting a player UNDER ARREST: after him, unarmed.
const ALERT_ARREST := 3
## Seconds a crime this officer saw ([method witness_crime], a car stolen, a
## hit-and-run, an assault) keeps the thief a suspect: the eye fills while
## he is in sight, as for a gun in hand.
const WITNESS_SECONDS := 8.0
## A witnessed crime starts the eye at least this full.
const WITNESS_NOTICE := 0.5
## The "!" over a hunting officer: red when he shoots (WANTED), yellow when
## he comes to cuff (UNDER ARREST).
const BANG_WANTED := Color(0.92, 0.14, 0.12)
const BANG_ARREST := Color(1.0, 0.84, 0.18)
## Police shotgun: spread cone (degrees, [method NpcCombat.spread]), pellet
## speed (m/s) and pellets a shot, pinned to the pre-0.14.26 feel instead of
## the player's shotgun item.
const COP_SHOTGUN_CONE := 11.0
const COP_SHOTGUN_SPEED := 34.0
const COP_SHOTGUN_PELLETS := 7

## Uniform pieces as a worn string ("slot:item", [method ClothingCatalog.worn_pieces]),
## mounted like a player's clothes: the peaked cap on the head bone (slot 1 = HEAD).
@export var uniform: String = "1:police_hat"
## Colour for the uniform's vest (slot 5), multiplied over a grey copy of it
## so a dark plate carrier reads against the navy shirt. White keeps the
## vest's own colours.
@export var vest_tint: Color = Color.WHITE
## Name on the prompt of a private guard posted by a hangout
## ([member NpcGroupPoint.guard_title]).
const GUARD_TITLE := "Security Guard"
## Shown instead of the archetype's "Officer" when set ([method
## apply_spawn_extra] `title`): a site's own security is not the police.
var title: String = ""
@export var notice_seconds: float = 3.5
## Seconds for a full eye meter to drain once the gun is put away or hidden.
@export var notice_decay_seconds: float = 9.0
@export var lose_sight_seconds: float = 20.0
## Drop the chase and walk home once this far from [member home_position].
## Patrol routes and WANTED cruisers skip the leash.
@export var leash_range: float = 36.0
@export var sight_range: float = 16.0
@export var sight_cone_degrees: float = 68.0
@export var shoot_range: float = 18.0
@export var resume_range: float = 12.0
@export var chase_speed: float = 4.6
@export var fire_interval: float = 0.45
@export var shot_damage: float = 24.0
@export var shot_knockback: float = 3.0
@export var shot_speed: float = 52.0
## Chance this officer draws a baton instead of a gun.
@export_range(0.0, 1.0, 0.01) var melee_chance: float = 0.4
## Chance this officer draws a shotgun instead of a pistol. Rolled after the baton.
@export_range(0.0, 1.0, 0.01) var shotgun_chance: float = 0.28
@export var melee_range: float = 1.85
@export var melee_interval: float = 0.55
@export var melee_damage: float = 22.0
@export var melee_knockback: float = 5.5
@export_group("Tactics")
## Relative odds of running for cover / kneeling / standing and shooting
## when inside gun range. Officers are drilled: cover first.
@export_range(0.0, 1.0, 0.01) var tactic_cover: float = 0.55
@export_range(0.0, 1.0, 0.01) var tactic_crouch: float = 0.3
@export_range(0.0, 1.0, 0.01) var tactic_hold: float = 0.25
## Chance to push forward instead of ducking back after a couple of peeks.
@export_range(0.0, 1.0, 0.01) var tactic_aggression: float = 0.35
@export_group("Post")
## Guard post: a CollisionShape3D with a BoxShape3D (set from the spawn
## payload, see [member NpcGroupPoint.post_zone]). A player standing in it is
## a suspect for this officer alone, seen from any side while in his line of
## sight, and the eye fills in [member post_notice_seconds].
@export var post_zone_path: NodePath
@export var post_notice_seconds: float = 1.6
## Farthest a post suspect is seen (metres, straight line).
@export var post_sight_range: float = 18.0

# Replicated so clients can show the meter, the bang, and WANTED.
var net_notice: float = 0.0
var net_alert: int = 0
var net_target_peer: int = 0
var net_melee: bool = false
var net_shotgun: bool = false

var combat: NpcCombat
var _suspect: Node3D
var _notice: float = 0.0
var _aggro := false
var _lost_sight: float = 0.0
var _last_seen := Vector3.ZERO
var _in_gun_range := false
var _fire_ready: float = 0.0
var _shown_armed := false
var _shown_item: StringName = &""
var _bang: Label3D
var chase_car: Vehicle
var chase_door: StringName = &"Door_FL"
var _boarding := false
var _seated := false
## Seconds to the next suspect / hostile crew scan (random start: a patrol
## pair does not scan on the same tick).
var _scan_left := randf() * SCAN_SECONDS
## Server: the director's search point while the suspect is holed up indoors
## (refreshed each think), else [constant Vector3.INF]. Searching, the officer
## walks outdoor spots round it ([method _search_area]) and breaches nothing.
var _search_at := Vector3.INF
var _search_goal := Vector3.INF
var _search_left: float = 0.0
var _search_look: float = 0.0
var _search_turn: float = 1.0
var _search_job: NpcNav.PathJob = null
## Server: the next hunt on a player skips the job cap
## ([method PoliceChaseDirector.take_hunt_slot]): hitting back at whoever hurt
## this officer, or a hunter swapping one crew member for another.
var _cap_exempt := false


func _ready() -> void:
	super._ready()
	if not title.is_empty():
		display_name = title
		if interactable != null:
			interactable.display_name = title
			interactable.refresh_visuals()
		storage_label = "%s's pockets" % title
	add_to_group(POLICE_GROUP)
	if NetUtil.is_server(self):
		_pick_loadout()
		combat = NpcCombat.new()
		combat.setup(self)
		_apply_tactics()
	_build_alert_fx()
	if character != null:
		character.set_held_item(&"")
		character.set_weapon_overlay(false)
		character.set_worn_pieces(_uniform_pieces())
	_shown_armed = false
	_shown_item = &""


## [member uniform] as worn pieces, the vest tinted with [member vest_tint].
func _uniform_pieces() -> Array:
	var pieces := ClothingCatalog.worn_pieces(uniform)
	if not vest_tint.is_equal_approx(Color.WHITE):
		for piece: Dictionary in pieces:
			if StringName(piece.get("slot", &"")) == &"5":
				piece["tint"] = vest_tint
				piece["grey"] = true
	return pieces


## Spawn payload (every peer, before [method _ready]): a hangout's uniform,
## vest colour and guard post ([method NpcGroupPoint.spawn_extra]).
func apply_spawn_extra(data: Dictionary) -> void:
	var worn := String(data.get("uniform", ""))
	if not worn.is_empty():
		uniform = worn
	if data.has("vest_tint"):
		vest_tint = data["vest_tint"]
	title = String(data.get("title", ""))
	if data.has("post_notice"):
		post_notice_seconds = float(data["post_notice"])
	var zone := String(data.get("post_zone", ""))
	if not zone.is_empty():
		post_zone_path = NodePath(zone)


## True while [param player] stands inside this officer's guard post.
func in_post_zone(player: Node3D) -> bool:
	if post_zone_path.is_empty() or player == null or not is_inside_tree():
		return false
	var zone := get_node_or_null(post_zone_path) as CollisionShape3D
	if zone == null or not (zone.shape is BoxShape3D):
		return false
	var local := zone.global_transform.affine_inverse() * player.global_position
	var half := (zone.shape as BoxShape3D).size * 0.5
	return absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z


## A gun, goods or a pick in hand anywhere, this officer's post trespassed,
## or a crime he saw a moment ago ([method witness_crime]).
func _suspicious_here(player: Player) -> bool:
	if is_suspicious_player(player):
		return true
	if player == null or player.is_dead():
		return false
	return in_post_zone(player) or _saw_crime(player)


func _saw_crime(player: Player) -> bool:
	if _witnessed.is_empty() or player == null:
		return false
	var until := int(_witnessed.get(player.peer_id, 0))
	if until <= 0:
		return false
	if Time.get_ticks_msec() < until:
		return true
	_witnessed.erase(player.peer_id)
	return false


## Server: [param player] did something at [param at] in this officer's sight
## or his own ([method sees_player], or the spot in his eye cone with a clear
## line). [param lethal] (a killing, a shot): he notes WANTED
## ([method PoliceChaseDirector.note_lethal]) and goes after him. Else (a car
## stolen, a hit-and-run, an assault) he is suspicious: the eye starts at
## [constant WITNESS_NOTICE] and fills while the player stays in sight for
## [constant WITNESS_SECONDS], then UNDER ARREST as for a gun in hand. True
## when he saw it.
func witness_crime(player: Player, lethal: bool, at: Vector3 = Vector3.INF,
		seen: Node3D = null) -> bool:
	if not NetUtil.is_server(self) or health <= 0.0 or _ragdolling or player == null or player.is_dead():
		return false
	if not (sees_player(player) or _sees_spot(at, seen)):
		return false
	if lethal:
		var chase := _chase_director()
		if chase != null:
			chase.note_lethal(player)
			chase.end_stand_down(player)
		if not (_aggro and _suspect == player):
			_retarget(player)
		return true
	_witnessed[player.peer_id] = Time.get_ticks_msec() + int(WITNESS_SECONDS * 1000.0)
	if not _aggro and (_suspect == null or _suspect == player or _notice < WITNESS_NOTICE):
		_suspect = player
		_notice = maxf(_notice, WITNESS_NOTICE)
		_push_net_alert()
	return true


## A car broken into in this officer's sight ([method Npc.note_car_theft]):
## suspicion, then UNDER ARREST ([method witness_crime]).
func note_car_theft(player: Player, at: Vector3, car: Node3D = null) -> void:
	witness_crime(player, false, at, car)


## [param at] (a spot at the street) is in this officer's eye cone and range
## with a clear line ([param seen]: the car or body there, left out of it).
func _sees_spot(at: Vector3, seen: Node3D = null) -> bool:
	if at == Vector3.INF or not is_inside_tree():
		return false
	var origin := _sight_origin()
	if not _seated:
		origin += Vector3.UP * (combat.eye_height() if combat != null else NpcCombat.STAND_EYE)
	var to := at + Vector3.UP * 1.0
	if not notice_reaches(origin, to, _sight_forward(), sight_range, sight_cone_degrees * 0.5):
		return false
	return _ray_sees(origin, to, seen, _sight_exclude())


func _pick_loadout() -> void:
	net_melee = false
	net_shotgun = false
	var roll := randf()
	if roll < melee_chance:
		net_melee = true
		return
	if roll < melee_chance + shotgun_chance:
		net_shotgun = true
		fire_interval = 0.95


func _apply_tactics() -> void:
	if combat == null:
		return
	combat.cover_weight = tactic_cover
	combat.crouch_weight = tactic_crouch
	combat.hold_weight = tactic_hold
	combat.aggression = tactic_aggression
	if net_shotgun:
		combat.preferred_range = Vector2(3.5, 9.0)
	else:
		combat.preferred_range = Vector2(resume_range * 0.45, shoot_range * 0.85)


func is_busy() -> bool:
	return super.is_busy() or _aggro or _returning or _notice > 0.01 or _boarding or _seated


func can_panic() -> bool:
	return false


func ped_can_socialize() -> bool:
	return false


func ped_can_huddle() -> bool:
	return false


func join_chase(target: Node) -> void:
	if health <= 0.0:
		return
	if _target_is_dead(target as Node3D):
		return
	var player := target as Player
	if player != null and not _player_is_fair_game(player):
		return
	if _seated and chase_car != null and is_instance_valid(chase_car):
		if player != null and chase_car.has_method("break_patrol_for_chase") and _job_room():
			chase_car.call("break_patrol_for_chase", player)
		return
	if _aggro:
		return
	_boarding = false
	_start_aggro(target as Node3D)


## Server: room under the job cap for one more officer on the crew
## ([method PoliceChaseDirector.has_hunt_room]); always outside a job.
func _job_room() -> bool:
	var chase := _chase_director()
	return chase == null or chase.has_hunt_room()


## Nearby on-foot officers clock a crew member who just shot, swung, or
## drew on someone. Kastel only alert on gunfire; Harbour Boys also alert
## when they melee or are already hunting.
static func notice_crew_crime(crew: GangNpc, kind: StringName) -> void:
	if crew == null or not is_instance_valid(crew) or crew.is_dead():
		return
	if not crew.is_inside_tree():
		return
	# Kastel only alert the law when they fire. Harbour Boys also alert
	# when they swing or are already hunting someone.
	if kind != &"gun" and kind != &"shotgun" and crew.faction != &"harbour":
		return
	var hear := -1.0
	if kind != &"aggro":
		hear = hear_radius(kind)
	for node: Node in crew.get_tree().get_nodes_in_group(POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop == null or cop.health <= 0.0 or cop._aggro or cop._seated:
			continue
		cop._consider_crew(crew, kind, hear)


func hear_combat(origin: Vector3, kind: StringName) -> void:
	if not NetUtil.is_server(self) or health <= 0.0:
		return
	var radius := hear_radius(kind)
	var from := chase_car.global_position if _seated and chase_car != null \
			and is_instance_valid(chase_car) else global_position
	var at := Vector3(origin.x, from.y, origin.z)
	if from.distance_to(at) > radius:
		return
	# A crew shootout next to an unarmed player is not the player's crime.
	# Take the fighter first; only chase a player who is armed, wanted, or
	# already being hunted.
	var player := _player_near(origin)
	var chase := _chase_director()
	var own := player != null and player.global_position.distance_to(origin) <= 2.5
	# His own shot is new trouble: a job's stand-down grace is over for him.
	if own and chase != null:
		chase.end_stand_down(player)
		# Gunfire in an officer's earshot is a lethal crime: WANTED, not
		# UNDER ARREST (a gun of his own in hand, so a crew's shot next to
		# an unarmed player is still not his).
		if (kind == &"gun" or kind == &"shotgun") and _held_weapon_kind(player) == &"gun":
			chase.note_lethal(player)
	if player != null and _player_is_fair_game(player):
		# His own shot from a hideout gives it away (not someone else's nearby).
		if own and chase != null:
			chase.reveal(player)
		_retarget(player)
		return
	var crew := _fighting_crew_near(origin, radius)
	if crew != null:
		_retarget(crew)


func sees_player(player: Player, max_range: float = -1.0) -> bool:
	return _can_see(player, max_range)


func is_after_local() -> bool:
	var local := _local_player() as Player
	if local == null or local.is_dead():
		return false
	if NetUtil.is_server(self):
		return _aggro and _suspect == local
	return net_alert >= 2 and net_target_peer == local.peer_id


func notice_on_local() -> float:
	var local := _local_player() as Player
	if local == null or local.is_dead():
		return 0.0
	if NetUtil.is_server(self):
		if _aggro or _suspect != local:
			return 0.0
		return _notice
	if net_alert != 1 or net_target_peer != local.peer_id:
		return 0.0
	return net_notice


## Replicated 0..1 eye meter: the notice window before this cop draws.
func suspicion_ratio() -> float:
	if is_dead() or _ragdolling or net_alert != 1:
		return 0.0
	return net_notice


func is_law() -> bool:
	return true


## True once this cop has drawn on [param player]; only then is it WANTED.
func is_hunting(player: Player) -> bool:
	return _aggro and _suspect == player


func _build_alert_fx() -> void:
	var top := character.visual_height() if character != null else 1.8
	_bang = Label3D.new()
	_bang.name = "AggroBang"
	_bang.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_bang.pixel_size = 0.0042
	_bang.font_size = 56
	_bang.outline_size = 12
	_bang.text = "!"
	_bang.position = Vector3(0.0, top + 0.52, 0.0)
	_bang.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bang.modulate = BANG_WANTED
	_bang.outline_modulate = Color(0.05, 0.0, 0.0, 0.9)
	UITheme.apply_label3d(_bang, true)
	_bang.visible = false
	add_child(_bang)


func can_be_robbed() -> bool:
	return false


func _on_interacted(player: Node) -> void:
	if is_dead():
		super._on_interacted(player)
		return
	if _ragdolling or _aggro or _notice > 0.01:
		return
	var p := player as Player
	if p != null and _player_holds_gun(p):
		return
	super._on_interacted(player)


func _on_damaged(_amount: float) -> void:
	if not NetUtil.is_server(self) or health <= 0.0:
		return
	if _last_source == &"player":
		# The player whose round, blade or blast it was ([member Npc.last_hit_peer]),
		# never just whoever stands closest: a crewmate's shot, or a dead
		# player's last round, does not put this officer on someone who
		# respawned or walked up. A hit that names nobody: a player at the spot.
		var shooter: Player = null
		if last_hit_peer > 0:
			shooter = NetUtil.player_for_peer(last_hit_peer)
			if shooter != null and shooter.is_dead():
				shooter = null
		else:
			shooter = _player_near(_last_hit_from)
		if shooter != null:
			_hit_back_at(shooter)
		return
	var crew := _crew_near(_last_hit_from, _last_source)
	if crew != null:
		_retarget(crew)
		if combat != null:
			combat.notice_hurt()
		return
	var attacker := _player_near(_last_hit_from)
	if attacker != null and _player_is_fair_game(attacker):
		_cap_exempt = true
		_retarget(attacker)
		_cap_exempt = false
		if combat != null:
			combat.notice_hurt()


## Server: [param attacker] hurt this officer. Hurting an officer (a round,
## a blade, a blast, a car) is a lethal crime: WANTED, he shoots back.
func _hit_back_at(attacker: Player) -> void:
	var chase := _chase_director()
	if chase != null:
		chase.note_lethal(attacker)
	# Hitting back is never held by the job cap.
	_cap_exempt = true
	_retarget(attacker)
	_cap_exempt = false
	if combat != null:
		combat.notice_hurt()


## Server: [param driver] ran this officer over ([method Vehicle._server_run_over]).
## That is hurting an officer ([method _hit_back_at]): WANTED once he has the
## driver in sight. One the car killed takes nobody up himself: officers who
## see it treat it as a killing seen ([method witness_crime]).
func on_run_over_by(driver: Player, killed: bool) -> void:
	if not NetUtil.is_server(self) or driver == null or driver.is_dead():
		return
	if not killed:
		_hit_back_at(driver)
		return
	for node: Node in get_tree().get_nodes_in_group(POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop != null and cop != self and cop.health > 0.0:
			cop.witness_crime(driver, true, global_position, self)


func _on_died() -> void:
	_reset_hunt()
	super._on_died()


func _pins_full_rate() -> bool:
	return _aggro or _returning or _notice > 0.01 or _boarding


func _simulate(delta: float) -> void:
	if _seated:
		_simulate_seated(delta)
		if _seated:
			return
	if _returning:
		_boarding = false
		_simulate_return(delta)
		return
	_police_think(delta)
	if _aggro or _notice > 0.01:
		if _aggro and _leash_broken():
			_give_up_chase()
			return
		_boarding = false
		_simulate_hunt(delta)
		return
	if _boarding:
		_simulate_board(delta)
		return
	super._simulate(delta)


func _apply_cull() -> void:
	if _seated:
		if visual != null:
			_cull_visual(false, 0.0)
		return
	if is_after_local() or notice_on_local() > 0.0:
		if visual != null:
			var local := _local_player()
			var dist := _viewer_position(local).distance_to(global_position) \
				if local != null else 0.0
			_cull_visual(true, dist)
		return
	super._apply_cull()


func _update_visual() -> void:
	_apply_cull()
	_sync_alert_fx()
	_sync_crouch_collider(net_state)
	if character == null or (visual != null and not visual.visible):
		return
	if net_state == 2:
		if character.is_talking():
			character.stop_talk()
		character.set_locomotion(0.0)
		return
	if character.is_talking():
		character.stop_talk()
	if net_state == STATE_CROUCH:
		character.set_locomotion(0.0, true)
	elif net_state == STATE_CROUCH_MOVE:
		character.set_locomotion(walk_speed, true)
	elif net_state == STATE_CHASE or net_state == 1:
		var speed := chase_speed if net_state == STATE_CHASE else walk_speed
		character.set_locomotion(speed)
	else:
		character.set_locomotion(0.0)


func _police_think(delta: float) -> void:
	_scan_left -= delta
	var scan := _scan_left <= 0.0
	if scan:
		_scan_left = SCAN_SECONDS
	_refresh_suspect(scan)
	if scan and _aggro and not (_suspect is Player):
		var armed := _best_suspect()
		if armed != null:
			_retarget(armed)
			return
	if scan and not _aggro:
		var crew := _best_hostile_crew()
		if crew != null:
			_start_aggro(crew)
			return
	if _suspect == null:
		if _aggro or _notice > 0.0:
			_reset_hunt()
		return

	var seeing := _can_see(_suspect)
	if seeing:
		_last_seen = _suspect.global_position
		_lost_sight = 0.0
	else:
		_lost_sight += delta

	if _aggro:
		var spot := _hideout_search()
		if spot != Vector3.INF and _search_at == Vector3.INF:
			_begin_search()
		_search_at = spot
		if _search_at != Vector3.INF:
			# Holed up: the search runs until he is seen or the meter drains
			# ([method PoliceChaseDirector.stand_down_on]).
			_lost_sight = 0.0
			return
		_search_goal = Vector3.INF
		_search_job = null
		if _lost_sight >= lose_sight_seconds:
			_reset_hunt()
		return

	var player := _suspect as Player
	if player == null:
		_reset_hunt()
		return
	var watching := seeing and _suspicious_here(player)
	if watching:
		if _talking_to != 0:
			_close_talk()
		if _notice <= 0.01:
			raise_hangout_alert(_suspect)
			if _aggro:
				return
		# A trespasser on the post (and nothing worse in hand) fills faster:
		# the post is a few steps deep, a gun on the street is not.
		var fill := notice_seconds
		if not is_suspicious_player(player) and in_post_zone(player):
			fill = post_notice_seconds
		_notice = minf(1.0, _notice + delta * notice_fill_for(
			1.0 / maxf(fill, 0.05), _stealth_of(player)))
		if _notice >= 1.0:
			_start_aggro(_suspect)
	elif _notice > 0.0:
		_notice = maxf(0.0, _notice - delta / maxf(notice_decay_seconds, 0.05))
		if _notice <= 0.0:
			_suspect = null
			_push_net_alert()


func breach_focus() -> Vector3:
	if _search_at == Vector3.INF and not _target_is_dead(_suspect):
		return _suspect.global_position
	return Vector3.INF


## Searching for a suspect holed up indoors, nobody kicks a door in.
func can_breach_doors() -> bool:
	return _aggro and not _seated and not _boarding and health > 0.0 \
		and _search_at == Vector3.INF


## True while this officer only searches for his suspect (holed up indoors).
func is_searching() -> bool:
	return _aggro and _search_at != Vector3.INF


## The director's search point for the player this officer hunts, or INF.
func _hideout_search() -> Vector3:
	var player := _suspect as Player
	if player == null or not is_instance_valid(player):
		return Vector3.INF
	var chase := _chase_director()
	return chase.search_spot(player) if chase != null else Vector3.INF


func _chase_director() -> PoliceChaseDirector:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector


func _simulate_hunt(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0

	var dest := _last_seen
	if _suspect != null:
		dest = _suspect.global_position

	var door := 0
	if _aggro:
		door = try_door_breach(delta, chase_speed)
	if door != 0:
		_lost_sight = 0.0
		_state = STATE_SHOOT if door == 2 else STATE_CHASE
	elif _aggro and _search_at != Vector3.INF:
		_search_area(delta)
	elif not _aggro:
		_face_point(dest, delta)
		nav.brake(delta, 10.0)
		_state = STATE_NOTICE
	elif _arrest_mode():
		_arrest_approach(delta, dest)
	elif net_melee or combat == null:
		_face_point(dest, delta)
		if _can_attack():
			_brake(delta)
			ped_hunt_hold(_suspect, dest, _hunt_stand_off())
			_state = STATE_SHOOT
			if net_melee:
				_try_swing()
			else:
				_try_fire()
		else:
			_chase_to(dest, delta)
			_state = STATE_CHASE
	else:
		_gunfight(delta, dest)

	nav.move(delta)
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state
	_push_net_alert()


## Hunting a player UNDER ARREST ([method PoliceChaseDirector.is_lethal]
## false): no gun, no baton. Outside a chase director (tools) the old fight.
func _arrest_mode() -> bool:
	var player := _suspect as Player
	if player == null or not _aggro:
		return false
	var chase := _chase_director()
	return chase != null and not chase.is_lethal(player)


## UNDER ARREST: run up to [constant ARREST_STAND_OFF] round the suspect (a
## ring slot, [ChaseSpread]) and hold there facing him while the cuff meter
## fills ([method PoliceChaseDirector.cuffing_cop]); no shot, no swing.
func _arrest_approach(delta: float, dest: Vector3) -> void:
	_in_gun_range = false
	_face_point(dest, delta)
	if _horizontal_distance(dest) > ARREST_STAND_OFF + 0.3:
		ped_hunt_toward(_suspect, dest, delta, chase_speed, ARREST_STAND_OFF)
		_state = STATE_CHASE
		return
	_brake(delta)
	ped_hunt_hold(_suspect, dest, ARREST_STAND_OFF)
	_state = 0


## The hunt turns into a search: drop the fight and the chase plan.
func _begin_search() -> void:
	_search_goal = Vector3.INF
	_search_job = null
	_search_look = 0.0
	_in_gun_range = false
	if combat != null:
		combat.reset()
	ped_clear_chase()


## The suspect is holed up indoors and nobody knows where: walk outdoor spots
## round the search point ([member _search_at]) and look about at each. Doors
## are left shut ([method can_breach_doors]) and the plan only takes open ones.
func _search_area(delta: float) -> void:
	if _search_goal != Vector3.INF:
		_search_left -= delta
		var to_goal := _search_goal - global_position
		to_goal.y = 0.0
		if to_goal.length() > 1.2 and _search_left > 0.0:
			ped_chase_toward(_search_goal, delta, walk_speed)
			_state = 1
			return
		# There (or it took too long): look round a while.
		_search_goal = Vector3.INF
		_search_look = randf_range(SEARCH_LOOK.x, SEARCH_LOOK.y)
		_search_turn = -1.0 if randf() < 0.5 else 1.0
	ped_stand(delta)
	set_world_yaw(world_yaw() + _search_turn * 1.3 * delta)
	_search_look -= delta
	if _search_look <= 0.0:
		_next_search_spot()


## Asks for a walk to an outdoor spot on this officer's level round the
## search point (a worker-thread wander pick) and takes it once it lands.
func _next_search_spot() -> void:
	var center := Vector3(_search_at.x, global_position.y, _search_at.z)
	var path := PackedVector3Array()
	if _search_job == null:
		if not NpcNav.is_ready():
			_search_look = 1.0
			return
		if NpcNav.async_queries:
			_search_job = NpcNav.request_wander(center, SEARCH_RADIUS.y, global_position,
				SEARCH_RADIUS.x, 6)
			if _search_job == null:
				_search_look = 0.2
			return
		path = NpcNav.random_reachable_path(center, SEARCH_RADIUS.y, global_position,
			SEARCH_RADIUS.x, 6)
	elif not _search_job.is_done():
		return
	else:
		var job := _search_job
		_search_job = null
		if job.from.distance_to(global_position) > 1.0:
			return
		path = job.path
	var dest := path[path.size() - 1] if not path.is_empty() else Vector3.INF
	if dest == Vector3.INF or PoliceChaseDirector.indoors_at(dest, get_tree()):
		_search_look = 0.5
		return
	nav.adopt(path, dest)
	_search_goal = dest
	_search_left = SEARCH_WALK_SECONDS


## Gun fight through the tactical brain: it says where to stand, whether to
## crouch, and when a shooting posture is held; range and sight stay here.
func _gunfight(delta: float, dest: Vector3) -> void:
	var los := _has_los(_suspect)
	var in_range := _update_gun_range()
	var eye := _target_los(_suspect) + Vector3.UP * 0.1 if _suspect != null else dest
	combat.tick(delta, _suspect, eye, dest, in_range, los, _sight_exclude())
	if combat.move_target != Vector3.INF:
		var pace := walk_speed * 1.15 if combat.creeping else chase_speed
		_chase_to(combat.move_target, delta, pace)
		_state = STATE_CROUCH_MOVE if combat.crouched else STATE_CHASE
		return
	_face_point(dest, delta)
	_brake(delta)
	if not combat.crouched:
		ped_hunt_hold(_suspect, dest, _hunt_stand_off())
	_state = STATE_CROUCH if combat.crouched else STATE_SHOOT
	if los and in_range and combat.may_fire():
		_try_fire()


## Hunting moves go through [method Npc.ped_hunt_toward]: a charge or an
## advance on the suspect takes a slot round them (melee just inside reach);
## a cover or peek step keeps its spot and only leans off other hunters.
func _chase_to(dest: Vector3, delta: float, speed: float = -1.0) -> void:
	var at_suspect := net_melee or combat == null or combat.tactic == NpcCombat.Tactic.ADVANCE
	ped_hunt_toward(_suspect, dest, delta, chase_speed if speed <= 0.0 else speed,
		_hunt_stand_off() if at_suspect else -1.0)


## Ring radius round the suspect ([ChaseSpread]): just inside reach for a
## fist, a few steps out for a gun.
func _hunt_stand_off() -> float:
	return melee_range - 0.4 if net_melee else ChaseSpread.GUN_STAND_OFF


func _can_attack() -> bool:
	if net_melee:
		return _can_swing()
	return _can_shoot()


func _can_swing() -> bool:
	if _suspect == null or not is_instance_valid(_suspect):
		return false
	var dist := _horizontal_distance(_suspect.global_position)
	if dist > melee_range:
		return false
	# Point-blank skips the sight check, but not through a door.
	return (dist < 1.15 and NpcCombat.melee_reaches(self, _suspect)) or _has_los(_suspect)


func _can_shoot() -> bool:
	return _update_gun_range() and _has_los(_suspect)


## Range hysteresis: open up inside [member resume_range], keep shooting out
## to [member shoot_range], then close in again.
func _update_gun_range() -> bool:
	if _suspect == null or not is_instance_valid(_suspect):
		_in_gun_range = false
		return false
	var dist := _horizontal_distance(_suspect.global_position)
	if _in_gun_range:
		if dist > shoot_range:
			_in_gun_range = false
	elif dist <= resume_range:
		_in_gun_range = true
	return _in_gun_range


func _try_fire() -> void:
	var now := Time.get_ticks_msec() * 0.001
	if now < _fire_ready or _suspect == null:
		return
	var gap := combat.fire_gap if combat != null else fire_interval
	_fire_ready = now + gap
	var muzzle_h := combat.muzzle_height() if combat != null else NpcCombat.STAND_MUZZLE
	var muzzle := global_position + Vector3.UP * muzzle_h - global_basis.z * 0.62
	# Chest, then a little recoil so the group is not a laser.
	var chest := _target_los(_suspect)
	var shot := chest - muzzle
	if shot.length_squared() < 0.04:
		return
	var at_player := _suspect as Player
	if at_player != null:
		# Players: most rounds go past them on purpose (NpcCombat.player_hit_chance).
		var speed := _shotgun_speed() if net_shotgun else shot_speed
		var aimed := combat.aim_at_player(muzzle, chest, at_player, speed, _sight_exclude()) \
			if combat != null else NpcCombat.player_aim(muzzle, chest, at_player, speed,
				Vector3.ZERO, _sight_exclude())
		if net_shotgun and not NpcCombat.last_player_shot_hits:
			# A miss with a shotgun: the whole cone goes past.
			var pad := (aimed - chest).normalized() * shot.length() * tan(deg_to_rad(_shotgun_cone()))
			aimed += pad
		chest = aimed
		shot = chest - muzzle
	elif combat != null:
		chest = combat.recoil_aim(chest, shot.normalized())
		shot = chest - muzzle
	var dir := shot.normalized()
	if net_shotgun:
		_fire_shotgun(muzzle, dir)
	else:
		var life := clampf(shoot_range / maxf(shot_speed, 1.0), 0.35, 1.4)
		WorldRuntime.spawn_projectile(muzzle, dir * shot_speed, shot_damage,
			shot_knockback, 0, 2.2, life, &"pistol", &"police")
		WorldRuntime.report_combat(global_position, &"gun")
	_rpc_fire.rpc()


## Cop shotguns keep their own feel (0.14.26): the player's shotgun item now
## has a tight cone (a half-angle filled over a disc) and fast pellets, which
## would land every cop pellet at range. [method NpcCombat.spread] takes the
## cone as before.
func _shotgun_cone() -> float:
	return COP_SHOTGUN_CONE


func _shotgun_speed() -> float:
	return COP_SHOTGUN_SPEED


func _fire_shotgun(muzzle: Vector3, dir: Vector3) -> void:
	var pellets := COP_SHOTGUN_PELLETS
	var cone := _shotgun_cone()
	var speed := _shotgun_speed()
	var life := clampf(16.0 / maxf(speed, 1.0), 0.35, 1.4)
	for _pellet in pellets:
		var spread_dir := NpcCombat.spread(dir, cone)
		WorldRuntime.spawn_projectile(muzzle, spread_dir * speed, 9.0, 6.0,
			0, 4.0, life, &"shotgun", &"police")
	WorldRuntime.report_combat(global_position, &"shotgun")


func _try_swing() -> void:
	var now := Time.get_ticks_msec() * 0.001
	if now < _fire_ready or _target_is_dead(_suspect):
		return
	_fire_ready = now + melee_interval
	var from := global_position + Vector3.UP * 1.15
	var to := _suspect.global_position + Vector3.UP * 0.9
	var reach := from.distance_to(to)
	if reach > melee_range + 0.35:
		return
	var dir := to - from
	if dir.length_squared() < 0.0001:
		dir = -global_basis.z
	else:
		dir = dir.normalized()
	if _suspect.has_method("apply_hit"):
		var dealt := melee_damage * (PLAYER_BATON_SCALE if _suspect is Player else 1.0)
		var contact := Damage.melee_contact(_suspect, from, to)
		Damage.arm_melee(_suspect, contact, contact - from)
		_suspect.call("apply_hit", dealt, from, melee_knockback, dir, &"police")
		Damage.disarm_melee()
	WorldRuntime.report_combat(global_position, &"melee")
	_rpc_swing.rpc(true)


@rpc("authority", "call_local", "unreliable")
func _rpc_swing(landed: bool) -> void:
	Sfx.play_at(&"melee_whoosh", self, -12.0, randf_range(0.92, 1.08))
	if landed:
		Sfx.play_at(&"melee_hit", self, -8.0, randf_range(0.9, 1.1))


@rpc("authority", "call_local", "unreliable")
func _rpc_fire() -> void:
	if character != null:
		character.play_weapon_fire()
		character.puff_held_muzzle()
	var boom := &"shotgun" if net_shotgun else &"gunshot"
	Sfx.play_at(boom, self, -9.0, randf_range(0.9, 1.1), 64.0, 9.0)


func _start_aggro(target: Node3D) -> void:
	if _target_is_dead(target) or _aggro:
		return
	var player := target as Player
	var crew := target as GangNpc
	if player == null and crew == null:
		return
	if _seated and chase_car != null and is_instance_valid(chase_car):
		# Its officers take their own places under the job cap as they get out.
		if player != null and chase_car.has_method("break_patrol_for_chase") and _job_room():
			chase_car.call("break_patrol_for_chase", player)
		return
	# During a heist or mission only so many officers hunt the crew at once
	# ([method PoliceChaseDirector.take_hunt_slot]); this one keeps watching.
	if player != null and not _cap_exempt:
		var chase := _chase_director()
		if chase != null and not chase.take_hunt_slot(self):
			return
	_suspect = target
	_aggro = true
	_returning = false
	_notice = 1.0
	_lost_sight = 0.0
	_search_at = Vector3.INF
	_search_goal = Vector3.INF
	_search_job = null
	_last_seen = target.global_position
	_in_gun_range = not net_melee \
		and _horizontal_distance(target.global_position) <= shoot_range
	if combat != null:
		combat.reset()
	if _talking_to != 0:
		_close_talk()
	if ped_event != null:
		ped_leave_event()
	if ped_group != null:
		ped_group.notify_chase(target)
	raise_hangout_alert(target)
	_boarding = false
	_push_net_alert()


func _reset_hunt() -> void:
	_suspect = null
	_notice = 0.0
	_aggro = false
	_lost_sight = 0.0
	_in_gun_range = false
	_last_seen = Vector3.ZERO
	_search_at = Vector3.INF
	_search_goal = Vector3.INF
	_search_job = null
	ped_clear_chase()
	if combat != null:
		combat.reset()
	_push_net_alert()
	if _returning:
		return
	if chase_car != null and is_instance_valid(chase_car) and not chase_car._ever_occupied:
		_boarding = true
		return
	_boarding = false
	_enter_idle()


func _simulate_board(delta: float) -> void:
	if chase_car == null or not is_instance_valid(chase_car) or chase_car._ever_occupied:
		_boarding = false
		_enter_idle()
		return
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0
	var dest := chase_car.exit_position(chase_door)
	dest.y = global_position.y
	_face_point(dest, delta)
	if global_position.distance_to(dest) <= 1.55:
		if chase_car.has_method("cop_boarded"):
			chase_car.call("cop_boarded", self)
		return
	ped_chase_toward(dest, delta, chase_speed)
	_state = STATE_CHASE
	nav.move(delta)
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state


func _simulate_seated(delta: float) -> void:
	if chase_car == null or not is_instance_valid(chase_car):
		_set_seated(false)
		_enter_idle()
		return
	_police_think(delta)
	if not _seated:
		return
	global_position = chase_car.global_position + Vector3.UP * 0.85
	velocity = Vector3.ZERO
	ped_stand(delta)
	_state = STATE_NOTICE if _notice > 0.01 else 0
	_push_net_alert()


func seat_in_cruiser(car: Vehicle, door: StringName) -> void:
	chase_car = car
	chase_door = door
	_set_seated(true)


func _set_seated(on: bool) -> void:
	_seated = on
	_boarding = false
	if collider != null:
		collider.disabled = on
	if visual != null:
		visual.visible = not on
	if interactable != null:
		interactable.enabled = not on and health > 0.0 and not _aggro


## [param scan]: look for a better suspect this tick ([constant SCAN_SECONDS]);
## otherwise only drop one who stopped being suspicious.
func _refresh_suspect(scan: bool = true) -> void:
	if _suspect != null and _target_is_dead(_suspect):
		_reset_hunt()
		return
	if _aggro:
		return
	var spotted := _best_suspect() if scan else null
	if spotted != null:
		_suspect = spotted
	elif _suspect is Player and not _suspicious_here(_suspect as Player) and _notice <= 0.0:
		_suspect = null


func _best_suspect() -> Player:
	var best: Player = null
	var best_dist := sight_range
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not _suspicious_here(player):
			continue
		# Stood down after a job: the gun still in hand is let go a while; a
		# guard post walked into is new trouble.
		if (_player_stood_down(player) and not in_post_zone(player)) or not _can_see(player):
			continue
		var dist := _horizontal_distance(player.global_position)
		if in_post_zone(player):
			dist = minf(dist, sight_range - 0.01)
		if dist < best_dist:
			best_dist = dist
			best = player
	return best


func _sight_origin() -> Vector3:
	if _seated and chase_car != null and is_instance_valid(chase_car):
		return chase_car.global_position + Vector3.UP * 1.35
	return global_position


func _sight_forward() -> Vector3:
	var forward := -global_basis.z
	if _seated and chase_car != null and is_instance_valid(chase_car):
		forward = -chase_car.global_basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		return Vector3(0.0, 0.0, -1.0)
	return forward.normalized()


func _can_see(target: Node3D, max_range: float = -1.0) -> bool:
	if _target_is_dead(target):
		return false
	var origin := _sight_origin()
	if not _seated:
		origin += Vector3.UP * (combat.eye_height() if combat != null else NpcCombat.STAND_EYE)
	var to := _target_los(target)
	# Someone on this officer's post is watched all round and up the stairs:
	# only range and line of sight count.
	if max_range < 0.0 and not _seated and target is Player and in_post_zone(target):
		return origin.distance_to(to) <= post_sight_range and _has_los(target)
	var limit := notice_range_for(sight_range if max_range < 0.0 else max_range, _stealth_of(target))
	if not notice_reaches(origin, to, _sight_forward(), limit, sight_cone_degrees * 0.5):
		return false
	return _has_los(target)


## Who crouch stealth ([method Npc.notice_range_for] / [method Npc.notice_fill_for])
## is judged on: nobody while [param target] picks a lock. Every lock game
## kneels the picker at the lock ([method Player.enter_lockpick_view]); that
## is the crime in full view, not sneaking, so the full sight range and eye
## rate apply.
func _stealth_of(target: Node) -> Node:
	return null if target is Player and is_picking_lock(target as Player) else target


func _has_los(target: Node3D) -> bool:
	if target == null:
		return false
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var from := _sight_origin()
	if not _seated:
		from += Vector3.UP * (combat.eye_height() if combat != null else NpcCombat.STAND_EYE)
	var to := _target_los(target)
	if from.distance_squared_to(to) < 0.04:
		return true
	var exclude := _sight_exclude(target)
	return _segment_clear(space, from, to, exclude) \
		or _segment_clear(space, from, to + Vector3.UP * 0.2, exclude)


func _sight_exclude(target: Node3D = null) -> Array[RID]:
	var exclude: Array[RID] = [get_rid()]
	if _seated and chase_car != null and is_instance_valid(chase_car):
		exclude.append(chase_car.get_rid())
	var who := target if target != null else _suspect
	if who is CollisionObject3D:
		exclude.append((who as CollisionObject3D).get_rid())
	if who is Player:
		var car := (who as Player).current_vehicle()
		if car != null:
			exclude.append(car.get_rid())
	return exclude


func _segment_clear(
		space: PhysicsDirectSpaceState3D,
		from: Vector3,
		to: Vector3,
		exclude: Array[RID]
) -> bool:
	return NpcCombat.segment_clear(space, from, to, exclude, LOS_MASK)


static func is_suspicious_player(player: Player) -> bool:
	if player == null or player.is_dead():
		return false
	if _holds_alert_item(player):
		return true
	return is_picking_lock(player)


## Server: [param player] has a lock minigame open on a car, a door or an ATM
## right now, in reach. A pick of their own door or a door of their Door
## Locksmith job is honest work ([method SwingDoor.pick_is_crime]). Closing
## the game ends it, and the eye drains as for a holstered gun.
static func is_picking_lock(player: Player) -> bool:
	return _is_lockpicking_vehicle(player) or SwingDoorScript.crime_pick_by(player) \
		or AtmScript.atm_picked_by(player) != null


static func _holds_alert_item(player: Player) -> bool:
	if player == null or player.inventory == null:
		return false
	if player.hides_held_items():
		return false
	var item := player.inventory.selected_item()
	if item != null:
		if player.is_weapon_holstered():
			return item.illegal
		return item.alerts_police()
	var held := ItemDB.get_item(player.held_item_id)
	return held != null and held.alerts_police()


static func _is_lockpicking_vehicle(player: Player) -> bool:
	if player == null or not player.is_inside_tree():
		return false
	for node: Node in player.get_tree().get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car != null and car.is_player_lockpicking(player):
			return true
	return false


func _player_holds_gun(player: Player) -> bool:
	return _holds_alert_item(player)


func _player_near(at: Vector3) -> Player:
	var best: Player = null
	var best_dist := 8.0
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var dist := player.global_position.distance_to(at)
		if dist < best_dist:
			best_dist = dist
			best = player
	return best


## [member net_alert]: 0 calm, 1 the eye filling, 2 hunting armed,
## [constant ALERT_ARREST] after a player UNDER ARREST (hands free).
func _push_net_alert() -> void:
	net_notice = _notice
	net_alert = 2 if _aggro else (1 if _notice > 0.01 else 0)
	if _aggro and _arrest_mode():
		net_alert = ALERT_ARREST
	var player := _suspect as Player
	net_target_peer = player.peer_id if player != null else 0
	if net_alert == 2:
		_draw()
	else:
		_holster()


func _weapon_id() -> StringName:
	if net_melee:
		return &"police_baton"
	if net_shotgun:
		return &"shotgun"
	return &"pistol"


func _draw() -> void:
	if interactable != null:
		interactable.enabled = false
	if character == null:
		return
	var id := _weapon_id()
	if _shown_armed and _shown_item == id:
		return
	_shown_armed = true
	_shown_item = id
	character.set_held_item(id)
	character.set_weapon_overlay(not net_melee, net_shotgun)


func _holster() -> void:
	# No "Talk to Officer" while he comes to cuff (UNDER ARREST, hands free).
	if interactable != null and health > 0.0:
		interactable.enabled = net_alert < 2
	if character == null or not _shown_armed:
		return
	_shown_armed = false
	_shown_item = &""
	character.set_held_item(&"")
	character.set_weapon_overlay(false)


func _hide_head_meters() -> void:
	super._hide_head_meters()
	if _bang != null:
		_bang.visible = false


func _sync_alert_fx() -> void:
	if is_dead() or _ragdolling:
		_hide_head_meters()
		return
	if _bang != null:
		_bang.visible = net_alert >= 2
		# Yellow over a cop coming to cuff (UNDER ARREST), red over one who shoots.
		_bang.modulate = BANG_ARREST if net_alert == ALERT_ARREST else BANG_WANTED
	var armed := net_alert == 2
	var want := _weapon_id() if armed else &""
	if character == null or (armed == _shown_armed and _shown_item == want):
		return
	if armed:
		_draw()
	else:
		_holster()


func _can_spot_guns() -> bool:
	return false


func _target_is_dead(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target):
		return true
	if target.has_method("is_dead"):
		return bool(target.call("is_dead"))
	return false


func _target_los(target: Node3D) -> Vector3:
	if target != null and target.has_method("los_position"):
		return target.call("los_position")
	return target.global_position + Vector3.UP * 1.5 if target != null else Vector3.ZERO


func _leash_broken() -> bool:
	if leash_range <= 0.1:
		return false
	if nav.route != null and is_instance_valid(nav.route):
		return false
	if chase_car != null and is_instance_valid(chase_car):
		return false
	return _horizontal_distance(home_position) > leash_range


func _give_up_chase() -> void:
	_returning = true
	_reset_hunt()


func _retarget(target: Node3D) -> void:
	if _target_is_dead(target):
		return
	if _aggro and _suspect == target:
		return
	var was_exempt := _cap_exempt
	# Already on a crew member: the place under the job cap stays his. With no
	# room for him on the crew he keeps the fight he has.
	if target is Player:
		if _aggro and _suspect is Player:
			_cap_exempt = true
		elif not _cap_exempt and not _job_room():
			return
	_aggro = false
	_start_aggro(target)
	_cap_exempt = was_exempt


func _player_is_fair_game(player: Player) -> bool:
	if player == null or player.is_dead():
		return false
	if _player_is_wanted(player):
		return true
	# Just stood down after a job: a gun still in hand or a partner's old
	# hunt is no reason. Shooting at a cop still is ([method _on_damaged]).
	if _player_stood_down(player):
		return false
	if is_suspicious_player(player):
		return true
	return _any_cop_hunting(player)


## In the grace after a stand-down ([method PoliceChaseDirector.is_stood_down]).
func _player_stood_down(player: Player) -> bool:
	if player == null or not is_inside_tree():
		return false
	var chase := get_tree().get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector
	return chase != null and chase.is_stood_down(player)


func _player_is_wanted(player: Player) -> bool:
	if player == null or not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		if node.has_method("is_player_wanted") and bool(node.call("is_player_wanted", player)):
			return true
	return false


func _any_cop_hunting(player: Player) -> bool:
	if player == null or not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop == null or cop == self or cop.health <= 0.0:
			continue
		if cop.is_hunting(player):
			return true
	return false


func _fighting_crew_near(at: Vector3, radius: float) -> GangNpc:
	var best: GangNpc = null
	var best_dist := maxf(radius, 0.1)
	if not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		var crew := node as GangNpc
		# Hunting a player, or trading shots with a rival crew ([GangFightEvent]).
		if crew == null or crew.is_dead() or not (crew._aggro or crew.is_fighting_rival()):
			continue
		var dist := crew.global_position.distance_to(at)
		if dist < best_dist:
			best_dist = dist
			best = crew
	return best


func _consider_crew(crew: GangNpc, kind: StringName, hear: float) -> void:
	if crew == null or crew.is_dead():
		return
	if kind == &"aggro":
		if not crew._aggro or not _can_see(crew):
			return
	elif _horizontal_distance(crew.global_position) > hear:
		return
	_start_aggro(crew)


func _best_hostile_crew() -> GangNpc:
	var best: GangNpc = null
	var best_dist := sight_range
	if not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		var crew := node as GangNpc
		if crew == null or crew.is_dead() or not crew._aggro:
			continue
		if crew.faction != &"harbour":
			continue
		if not _can_see(crew):
			continue
		var dist := _horizontal_distance(crew.global_position)
		if dist < best_dist:
			best_dist = dist
			best = crew
	return best


func _crew_near(at: Vector3, source: StringName) -> GangNpc:
	if source != &"harbour" and source != &"kastel" and source != &"crew":
		return null
	var best: GangNpc = null
	var best_dist := 10.0
	if not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(GROUP):
		var crew := node as GangNpc
		if crew == null or crew.is_dead():
			continue
		if source != &"crew" and crew.faction != source:
			continue
		var dist := crew.global_position.distance_to(at)
		if dist < best_dist:
			best_dist = dist
			best = crew
	return best
