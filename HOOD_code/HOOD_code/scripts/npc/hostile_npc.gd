class_name HostileNpc
extends Npc

## Crew fighter. Walks like a civilian until the pack is hit, then the
## whole group draws on that player. Some carry a knife, some a pistol.
## Gunmen fight through [NpcCombat]: they hold, kneel, or work cover.

## World + placed props + vehicles block sight, and open or swinging door
## panels ([constant ShootThrough.DOOR_LAYER]). The player body is not on it.
const LOS_MASK := NpcCombat.LOS_MASK
const STATE_CHASE := 4
const STATE_SHOOT := 5
## A held hunt ([method _hunt_held]: a live heist's defenders and
## reinforcements, mission crews) has no leash and no lost-sight timer. It
## stands down when the job ends, or once no living player has been within
## [constant HELD_RANGE] m for [constant HELD_FAR_SECONDS] (looked at every
## [constant HELD_CHECK_SECONDS]).
const HELD_RANGE := 70.0
const HELD_FAR_SECONDS := 6.0
const HELD_CHECK_SECONDS := 1.0
## A held hunter that has not seen its target for this long heads for where
## the target really is (up the stairs, the next room): the plan goes to the
## nearest walkable spot when the floor itself is out of reach.
const HELD_TRACK_AFTER := 2.0

@export var lose_sight_seconds: float = 18.0
## Drop the chase and walk home once this far from [member home_position].
## Sidewalk routes skip the leash so a long patrol is not yanked back.
@export var leash_range: float = 36.0
@export var shoot_range: float = 16.0
@export var resume_range: float = 11.0
@export var chase_speed: float = 4.2
@export var fire_interval: float = 0.5
@export var shot_damage: float = 20.0
@export var shot_knockback: float = 2.8
@export var shot_speed: float = 50.0
@export_range(0.0, 1.0, 0.01) var melee_chance: float = 0.45
@export var melee_range: float = 1.8
@export var melee_interval: float = 0.55
@export var melee_damage: float = 20.0
## Hot Fixes 0.14.19: share of [member melee_damage] a stab lands (melee
## here is always the knife, [method _weapon_id]); 40% less than before.
const KNIFE_DAMAGE_SCALE := 0.6
@export var melee_knockback: float = 5.0
@export_group("Tactics")
## Relative odds of running for cover / kneeling / standing and shooting
## when inside gun range. Crews are street brawlers: they mostly stand.
@export_range(0.0, 1.0, 0.01) var tactic_cover: float = 0.35
@export_range(0.0, 1.0, 0.01) var tactic_crouch: float = 0.25
@export_range(0.0, 1.0, 0.01) var tactic_hold: float = 0.4
## Chance to push forward instead of ducking back after a couple of peeks.
@export_range(0.0, 1.0, 0.01) var tactic_aggression: float = 0.6

var net_alert: int = 0
var net_target_peer: int = 0
var net_melee: bool = false

var combat: NpcCombat
var _suspect: Player
var _aggro := false
var _lost_sight: float = 0.0
var _last_seen := Vector3.ZERO
var _in_gun_range := false
var _fire_ready: float = 0.0
var _shown_armed := false
var _shown_item: StringName = &""
## Server. The current hunt is held ([method _hunt_held]).
var _held := false
var _held_check: float = 0.0
## Server. Seconds a held hunt has had nobody within [constant HELD_RANGE].
var _held_far: float = 0.0


func _ready() -> void:
	super._ready()
	if NetUtil.is_server(self):
		net_melee = randf() < melee_chance
		combat = NpcCombat.new()
		combat.setup(self)
		_apply_tactics()
	# An `armed` archetype (black market guards) keeps its pistol in hand at rest.
	if character != null:
		character.set_held_item(&"pistol" if guard_armed else &"")
		character.set_weapon_overlay(false)


func _apply_tactics() -> void:
	if combat == null:
		return
	combat.cover_weight = tactic_cover
	combat.crouch_weight = tactic_crouch
	combat.hold_weight = tactic_hold
	combat.aggression = tactic_aggression
	combat.preferred_range = Vector2(resume_range * 0.45, shoot_range * 0.85)


func is_busy() -> bool:
	return super.is_busy() or _aggro or _returning


## Server: drawn on a player right now.
func is_hunting() -> bool:
	return _aggro and health > 0.0


func ped_can_socialize() -> bool:
	return false


func ped_can_huddle() -> bool:
	return not _aggro and health > 0.0


func can_panic() -> bool:
	return false


func can_be_robbed() -> bool:
	return false


func join_chase(target: Node) -> void:
	if _aggro or health <= 0.0:
		return
	var player := target as Player
	if player != null:
		_start_aggro(player)


func _on_interacted(player: Node) -> void:
	if is_dead():
		super._on_interacted(player)
		return
	if _ragdolling or _aggro:
		return
	super._on_interacted(player)


func _on_damaged(_amount: float) -> void:
	if not NetUtil.is_server(self) or health <= 0.0:
		return
	var attacker := _player_near(_last_hit_from)
	if attacker == null:
		attacker = _closest_living_player()
	if attacker != null:
		_start_aggro(attacker)
	if _aggro and combat != null:
		combat.notice_hurt()


func _on_died() -> void:
	_reset_hunt()
	super._on_died()


func _pins_full_rate() -> bool:
	return _aggro or _returning


func _simulate(delta: float) -> void:
	if _returning:
		_simulate_return(delta)
		return
	if _aggro:
		var held := _hunt_held()
		if _held and not held:
			# The job is over: put the gun away and walk back.
			_give_up_chase()
			return
		_held = held
		if not held and _leash_broken():
			_give_up_chase()
			return
		_simulate_hunt(delta)
		return
	super._simulate(delta)


## Server. Subclasses keep a hunt going past the leash and the lost-sight
## timer while a job they belong to runs (see [GangNpc]). Read every tick of
## a hunt, so keep it cheap.
func _hunt_held() -> bool:
	return false


## Server, a held hunt every [constant HELD_CHECK_SECONDS]. True while a
## target stands within [constant HELD_RANGE]: the suspect, unless it has
## been out of sight a while and another standing player is in view, or it
## went down or left, then the closest standing player in range. False when
## nobody is in range; the suspect is then the closest standing player at
## any distance, if there is one.
func _held_pick_target() -> bool:
	var alive := is_instance_valid(_suspect) and not _suspect.is_dead()
	var gap := global_position.distance_to(_suspect.global_position) if alive else INF
	if gap <= HELD_RANGE and _lost_sight < HELD_TRACK_AFTER:
		return true
	var best: Player = null
	var best_dist := gap
	var seen: Player = null
	var seen_dist := HELD_RANGE
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead() or player == _suspect:
			continue
		var dist := global_position.distance_to(player.global_position)
		if dist < best_dist:
			best_dist = dist
			best = player
		if gap <= HELD_RANGE and dist < seen_dist and _has_los(player):
			seen_dist = dist
			seen = player
	if gap <= HELD_RANGE:
		if seen != null:
			_retarget(seen)
		return true
	if best != null:
		_retarget(best)
	return best_dist <= HELD_RANGE


func _retarget(player: Player) -> void:
	_suspect = player
	_lost_sight = 0.0
	_last_seen = player.global_position
	_in_gun_range = not net_melee \
		and _horizontal_distance(player.global_position) <= shoot_range
	_push_net_alert()


func _update_visual() -> void:
	_apply_cull()
	if is_dead() or _ragdolling:
		_drop_stand_fx()
	_sync_weapon()
	_sync_crouch_collider(net_state)
	if character == null or (visual != null and not visual.visible):
		return
	if _talking_to != 0:
		_drop_stand_fx()
	elif _apply_stand_pose():
		return
	elif stand_pose >= 0:
		_drop_stand_fx()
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
	elif net_state == STATE_PANIC:
		character.set_locomotion(FLEE_SPEED)
	elif net_state == STATE_CHASE or net_state == 1:
		var speed := chase_speed if net_state == STATE_CHASE else walk_speed
		character.set_locomotion(speed)
	else:
		character.set_locomotion(0.0)


func breach_focus() -> Vector3:
	if _suspect != null and is_instance_valid(_suspect) and not _suspect.is_dead():
		return _suspect.global_position
	return Vector3.INF


func _simulate_hunt(delta: float) -> void:
	if _held:
		_held_check -= delta
		var lost := not is_instance_valid(_suspect) or _suspect.is_dead()
		if lost or _held_check <= 0.0:
			_held_check = HELD_CHECK_SECONDS
			if _held_pick_target():
				_held_far = 0.0
			else:
				_held_far += HELD_CHECK_SECONDS
		if _held_far >= HELD_FAR_SECONDS:
			# Every player has been far off a while: stand down.
			_give_up_chase()
			return
	# A freed player (they left) compares equal to null, so test validity:
	# passing it on to _has_los raised a script error every tick.
	if not is_instance_valid(_suspect) or _suspect.is_dead():
		_reset_hunt()
		return
	# A shut door on the way in: walk up, wait out the ticks, then push through.
	# That commitment doesn't count as losing the player.
	var door := try_door_breach(delta, chase_speed)
	if door != 0:
		_lost_sight = 0.0
	elif _suspect != null:
		if _has_los(_suspect) and _horizontal_distance(_suspect.global_position) < 28.0:
			_last_seen = _suspect.global_position
			_lost_sight = 0.0
		else:
			_lost_sight += delta
			if _held:
				# A held hunt never loses the crew: past a short look round
				# it goes for where they really are.
				if _lost_sight >= HELD_TRACK_AFTER:
					_last_seen = _suspect.global_position
			elif _lost_sight >= lose_sight_seconds:
				_reset_hunt()
				return

	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0

	if door != 0:
		_state = STATE_SHOOT if door == 2 else STATE_CHASE
	else:
		var dest := _last_seen
		if dest == Vector3.ZERO and _suspect != null:
			dest = _suspect.global_position
		if net_melee or combat == null:
			if _can_attack():
				_face_point(dest, delta)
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


## Gun fight through the tactical brain: it says where to stand, whether to
## crouch, and when a shooting posture is held; range and sight stay here.
func _gunfight(delta: float, dest: Vector3) -> void:
	var los := _has_los(_suspect)
	var in_range := _update_gun_range()
	var eye := _suspect.los_position() + Vector3.UP * 0.1 if _suspect != null else dest
	combat.tick(delta, _suspect, eye, dest, in_range, los, _sight_exclude())
	if combat.move_target != Vector3.INF:
		var pace := walk_speed * 1.15 if combat.creeping else chase_speed
		_chase_to(combat.move_target, delta, pace)
		_state = STATE_CROUCH_MOVE if combat.crouched else STATE_CHASE
		# Held and stuck short of the target (no way up, the plan ends at
		# the nearest walkable spot): shoot from there while it can see them.
		if _held and los and Vector2(velocity.x, velocity.z).length() < 0.5 \
				and _suspect.global_position.distance_to(global_position) <= shoot_range:
			_face_point(dest, delta)
			_state = STATE_SHOOT
			_try_fire()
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


func _combat_source() -> StringName:
	return &"crew"


func _try_fire() -> void:
	var now := Time.get_ticks_msec() * 0.001
	if now < _fire_ready or _suspect == null:
		return
	var gap := combat.fire_gap if combat != null else fire_interval
	_fire_ready = now + gap
	var muzzle_h := combat.muzzle_height() if combat != null else NpcCombat.STAND_MUZZLE
	var muzzle := global_position + Vector3.UP * muzzle_h - global_basis.z * 0.62
	# Chest, then a little recoil so the group is not a laser.
	var chest := _suspect.los_position()
	var shot := chest - muzzle
	if shot.length_squared() < 0.04:
		return
	# Players: most rounds go past them on purpose (NpcCombat.player_hit_chance).
	if combat != null:
		chest = combat.aim_at_player(muzzle, chest, _suspect, shot_speed, _sight_exclude())
	else:
		chest = NpcCombat.player_aim(muzzle, chest, _suspect, shot_speed, Vector3.ZERO, _sight_exclude())
	shot = chest - muzzle
	var dir := shot.normalized()
	var life := clampf(shoot_range / maxf(shot_speed, 1.0), 0.35, 1.4)
	WorldRuntime.spawn_projectile(muzzle, dir * shot_speed, shot_damage,
		shot_knockback, 0, 2.2, life, &"pistol", _combat_source())
	WorldRuntime.report_combat(global_position, &"gun")
	_on_committed_attack(&"gun")
	_rpc_fire.rpc()


func _try_swing() -> void:
	var now := Time.get_ticks_msec() * 0.001
	if _suspect == null or _suspect.is_dead():
		return
	if now < _fire_ready:
		# The stab clip starts its lead early so the blade lands on the hit.
		_wind_up_melee(_fire_ready - now, _weapon_id())
		return
	_fire_ready = now + melee_interval
	_melee_wound = false
	var from := global_position + Vector3.UP * 1.15
	var to := _suspect.global_position + Vector3.UP * 0.9
	if from.distance_to(to) > melee_range + 0.35:
		return
	var dir := to - from
	if dir.length_squared() < 0.0001:
		dir = -global_basis.z
	else:
		dir = dir.normalized()
	var contact := Damage.melee_contact(_suspect, from, to)
	Damage.arm_melee(_suspect, contact, contact - from)
	_suspect.apply_hit(melee_damage * KNIFE_DAMAGE_SCALE, from, melee_knockback, dir, _combat_source())
	Damage.disarm_melee()
	WorldRuntime.report_combat(global_position, &"melee")
	_on_committed_attack(&"melee")
	_rpc_swing.rpc(true)


@rpc("authority", "call_local", "unreliable")
func _rpc_swing(landed: bool) -> void:
	if net_melee:
		_play_melee_clip(_weapon_id(), true)
	Sfx.play_at(&"melee_whoosh", self, -12.0, randf_range(0.92, 1.08))
	if landed:
		Sfx.play_at(&"melee_hit", self, -8.0, randf_range(0.9, 1.1))


@rpc("authority", "call_local", "unreliable")
func _rpc_fire() -> void:
	if character != null:
		character.play_weapon_fire()
		character.puff_held_muzzle()
	Sfx.play_at(&"gunshot", self, -9.0, randf_range(0.9, 1.1), 64.0, 9.0)


func _start_aggro(player: Player) -> void:
	if player == null or player.is_dead() or _aggro:
		return
	_suspect = player
	_aggro = true
	_melee_wound = false
	_returning = false
	_lost_sight = 0.0
	_last_seen = player.global_position
	_in_gun_range = not net_melee \
		and _horizontal_distance(player.global_position) <= shoot_range
	if combat != null:
		combat.reset()
	if _talking_to != 0:
		_close_talk()
	if ped_event != null:
		ped_leave_event()
	if ped_group != null:
		if ped_group.huddling:
			ped_group.end_huddle()
		ped_group.notify_chase(player)
	raise_hangout_alert(player)
	_push_net_alert()


## Crews that the law should clock (a shot, a swing, drawing on someone)
## call this after the act. Default is a no-op.
func _on_committed_attack(_kind: StringName) -> void:
	pass


func _leash_broken() -> bool:
	if leash_range <= 0.1:
		return false
	if nav.route != null and is_instance_valid(nav.route):
		return false
	return _horizontal_distance(home_position) > leash_range


func _give_up_chase() -> void:
	_returning = true
	_reset_hunt()


func _reset_hunt() -> void:
	_suspect = null
	_aggro = false
	_held = false
	_held_far = 0.0
	_lost_sight = 0.0
	_in_gun_range = false
	_last_seen = Vector3.ZERO
	ped_clear_chase()
	if combat != null:
		combat.reset()
	_holster()
	if not _returning:
		_enter_idle()
	_push_net_alert()


## Eye (standing or crouched) to the player's chest. Two heights so a kerb
## or a car bonnet does not hide someone who is plainly there.
func _has_los(player: Player) -> bool:
	if player == null or not is_instance_valid(player):
		return false
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var eye_h := combat.eye_height() if combat != null else NpcCombat.STAND_EYE
	var from := global_position + Vector3.UP * eye_h
	var to := player.los_position()
	if from.distance_squared_to(to) < 0.04:
		return true
	var exclude := _sight_exclude()
	return _segment_clear(space, from, to, exclude) \
		or _segment_clear(space, from, to + Vector3.UP * 0.2, exclude)


func _sight_exclude() -> Array[RID]:
	var exclude: Array[RID] = [get_rid()]
	if _suspect != null and is_instance_valid(_suspect):
		var car := _suspect.current_vehicle()
		if car != null:
			exclude.append(car.get_rid())
	return exclude


func _segment_clear(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3,
		exclude: Array[RID]) -> bool:
	return NpcCombat.segment_clear(space, from, to, exclude, LOS_MASK)


func _closest_living_player() -> Player:
	var best: Player = null
	var best_dist := INF
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var dist := global_position.distance_to(player.global_position)
		if dist < best_dist:
			best_dist = dist
			best = player
	return best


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


func _push_net_alert() -> void:
	net_alert = 2 if _aggro else 0
	net_target_peer = _suspect.peer_id if _suspect != null else 0
	if _aggro:
		_draw()
	else:
		_holster()


func _weapon_id() -> StringName:
	if net_melee:
		return &"knife"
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
	character.set_weapon_overlay(not net_melee)


func _holster() -> void:
	if interactable != null and health > 0.0:
		_refresh_living_interactable()
	if character == null or not _shown_armed:
		return
	_shown_armed = false
	_shown_item = &""
	# A guard that stands armed goes back to holding its pistol at rest.
	character.set_held_item(&"pistol" if guard_armed and not is_dead() else &"")
	character.set_weapon_overlay(false)


func _sync_weapon() -> void:
	if _ragdolling:
		return
	var armed := net_alert >= 2
	if not armed and guard_armed:
		return
	var want := _weapon_id() if armed else &""
	if character == null or (armed == _shown_armed and _shown_item == want):
		return
	if armed:
		_draw()
	else:
		_holster()


func _can_spot_guns() -> bool:
	return false
