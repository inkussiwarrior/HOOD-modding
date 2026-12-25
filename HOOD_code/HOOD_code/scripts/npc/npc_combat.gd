class_name NpcCombat
extends RefCounted

## Tactical layer for armed NPCs. Owned by [HostileNpc] and [PoliceNpc] and
## ticked from their hunt loop while the target is a gun fight (melee NPCs
## just charge). Any other [Npc] subclass can build one and follow the same
## pattern: call [method tick] once per physics frame, then move / pose /
## fire according to [member move_target], [member crouched] and
## [method may_fire].
##
## Behaviour mix (weighted by the profile the owner sets):
## - ADVANCE: close on the last seen position (existing chase pathing)
## - HOLD: stand and shoot for a couple of seconds
## - CROUCH_FIRE: drop to a knee and shoot (smaller hitbox for the player)
## - TO_COVER / IN_COVER / PEEK: run to a spot the target cannot see, crouch
##   and wait, then stand (half cover) or step out (full cover), fire, and
##   duck back. After a few cycles they relocate or push forward.
##
## Getting shot mid-tactic makes them rethink almost immediately, with a
## strong bias toward cover.

enum Tactic { ADVANCE, HOLD, CROUCH_FIRE, TO_COVER, IN_COVER, PEEK }

## World + placed props + vehicles hide a body, and so does a door panel that
## is open or swinging ([constant ShootThrough.DOOR_LAYER]).
const LOS_MASK := 1 | 16 | 128 | ShootThrough.DOOR_LAYER
## Walking checks: an open door panel does not stop anyone.
const WALK_MASK := 1 | 16 | 128
const STAND_EYE := 1.55
const CROUCH_EYE := 1.0
const STAND_MUZZLE := 1.35
const CROUCH_MUZZLE := 0.95
const COVER_RINGS: Array[float] = [2.6, 4.6, 7.0, 9.6]
const COVER_SPOKES := 8
const PEEK_STEPS: Array[float] = [0.9, 1.5]

# ---- gunfire at players --------------------------------------------------------
## NPC rounds at a player land about this share of the time against someone
## standing in the open on MEDIUM ([method player_hit_chance]): point-blank,
## mid range and long range, blended in between. The rest are aimed past the
## body ([method miss_point]) so they still crack by close and spark nearby.
## NPC-vs-NPC fire keeps [method recoil_aim].
const PLAYER_HIT_CLOSE := 0.45
const PLAYER_HIT_MID := 0.3
const PLAYER_HIT_FAR := 0.12
const HIT_CLOSE_RANGE := 3.0
const HIT_MID_RANGE := 10.0
const HIT_FAR_RANGE := 24.0
## Multipliers on that chance: walking, sprinting (or in the air), crouched,
## and half hidden (the hips blocked while the chest shows).
const HIT_MOVING := 0.7
const HIT_SPRINT := 0.5
const HIT_CROUCHED := 0.75
const HIT_COVER := 0.55
## Per [enum Difficulty.Level] (EASY, MEDIUM, HARD): easier misses more.
const HIT_DIFFICULTY: Array[float] = [0.7, 1.0, 1.15]
const HIT_MIN := 0.03
const HIT_MAX := 0.6
## How far past the body a miss is aimed (metres at the target): close
## enough to whiz by, never on the capsule (radius ~0.34).
const MISS_OFFSET := Vector2(0.75, 1.6)
## Share of a moving player's travel a round meant to hit leads by: half, so a
## runner crossing the line of fire still slips some of them.
const LEAD_SHARE := 0.5
## The last [method player_hit_chance] a shot rolled against, and whether
## that round was meant to land (smoke, tuning, the cops' shotgun).
static var last_player_hit_chance := 0.0
static var last_player_shot_hits := false

# ---- profile, set by the owner --------------------------------------------
## Relative weights when picking what to do inside gun range.
var cover_weight: float = 0.45
var crouch_weight: float = 0.3
var hold_weight: float = 0.35
## 0..1 chance to push closer / relocate instead of hiding again after a peek.
var aggression: float = 0.45
## Distance band they like to fight from. Cover outside it scores worse.
var preferred_range := Vector2(6.0, 14.0)
var hide_seconds := Vector2(1.2, 2.6)
var peek_seconds := Vector2(1.4, 2.8)
var hold_seconds := Vector2(1.6, 3.4)
var crouch_seconds := Vector2(2.0, 4.0)

# ---- outputs read by the owner ----------------------------------------------
var tactic: int = Tactic.ADVANCE
var crouched := false
## Where to walk this frame, or Vector3.INF to stand.
var move_target := Vector3.INF
## True while the step to / from a peek point is short enough to stay low.
var creeping := false

# ---- internals ---------------------------------------------------------------
var _npc: CharacterBody3D
var _cover := Vector3.INF
var _peek := Vector3.INF
var _cover_half := false
var _phase_left := 0.0
var _no_los_for := 0.0
var _hurt := false
var _react_left := -1.0
var _cover_cycles := 0
var _cover_checked := 0.0
var _cover_fail_until := 0.0
var _cover_move_started := 0.0
## Seconds between shots for the current burst. Rolled again each sequence.
var fire_gap: float = 0.5
var _recoil := 0.0
var _recoil_side := 1.0
## The player this brain is shooting at, sampled each tick for a lead.
var _tracked: Node3D = null
var _tracked_at := Vector3.INF
var _tracked_msec := 0
var _tracked_vel := Vector3.ZERO


func setup(owner: CharacterBody3D) -> void:
	_npc = owner
	reset()


func reset() -> void:
	tactic = Tactic.ADVANCE
	crouched = false
	creeping = false
	move_target = Vector3.INF
	_cover = Vector3.INF
	_peek = Vector3.INF
	_cover_half = false
	_phase_left = 0.0
	_no_los_for = 0.0
	_hurt = false
	_react_left = -1.0
	_cover_cycles = 0
	_cover_checked = 0.0
	_cover_fail_until = 0.0


## The owner took a hit. They rethink within half a second, preferring cover.
func notice_hurt() -> void:
	_hurt = true
	if _react_left < 0.0:
		_react_left = randf_range(0.15, 0.5)


func eye_height() -> float:
	return CROUCH_EYE if crouched else STAND_EYE


func muzzle_height() -> float:
	return CROUCH_MUZZLE if crouched else STAND_MUZZLE


## Standing still (or nearly) in a shooting posture.
func may_fire() -> bool:
	return tactic == Tactic.HOLD or tactic == Tactic.CROUCH_FIRE or tactic == Tactic.PEEK


func in_cover_cycle() -> bool:
	return tactic == Tactic.TO_COVER or tactic == Tactic.IN_COVER or tactic == Tactic.PEEK


## One decision step. [param target_eye] is where the threat looks from,
## [param dest] the last seen spot to advance on, [param in_range] the
## owner's range hysteresis, [param los] whether the owner can see the target
## from its current eye height, [param exclude] RIDs sight rays ignore
## (the owner, the target's car).
func tick(delta: float, target: Node3D, target_eye: Vector3, dest: Vector3,
		in_range: bool, los: bool, exclude: Array[RID]) -> void:
	if _npc == null or not is_instance_valid(_npc):
		return
	_phase_left -= delta
	_no_los_for = 0.0 if los else _no_los_for + delta
	if target is Player:
		_track(target)
	if _react_left >= 0.0:
		_react_left -= delta
		if _react_left < 0.0:
			_react_left = -1.0
			_decide(target, target_eye, in_range, los, exclude)
			_hurt = false

	var here := _npc.global_position
	move_target = Vector3.INF
	creeping = false
	match tactic:
		Tactic.ADVANCE:
			crouched = false
			move_target = dest
			if in_range and los:
				_decide(target, target_eye, in_range, los, exclude)
				if tactic != Tactic.ADVANCE:
					move_target = _cover if tactic == Tactic.TO_COVER else Vector3.INF
		Tactic.HOLD, Tactic.CROUCH_FIRE:
			crouched = tactic == Tactic.CROUCH_FIRE
			if _phase_left <= 0.0 or _no_los_for > 1.4 or not in_range:
				_decide(target, target_eye, in_range, los, exclude)
		Tactic.TO_COVER:
			crouched = false
			move_target = _cover
			if _flat_dist(here, _cover) <= 0.75:
				_enter_hide()
			elif Time.get_ticks_msec() * 0.001 - _cover_move_started > 7.0:
				_cover_fail_until = Time.get_ticks_msec() * 0.001 + 4.0
				_decide(target, target_eye, in_range, los, exclude)
		Tactic.IN_COVER:
			if _flat_dist(here, _cover) > 0.7:
				move_target = _cover
				crouched = true
				creeping = true
			else:
				crouched = true
			_cover_checked -= delta
			if _cover_checked <= 0.0:
				_cover_checked = 0.5
				var rushed := target != null and _flat_dist(here, target.global_position) < 3.6
				if rushed or not _hidden_from(target_eye, _cover, CROUCH_EYE, exclude):
					_cover_fail_until = Time.get_ticks_msec() * 0.001 + 2.0
					_decide(target, target_eye, in_range, los, exclude)
					return
			if _phase_left <= 0.0:
				_enter_peek()
		Tactic.PEEK:
			crouched = false
			if not _cover_half:
				if _flat_dist(here, _peek) > 0.55:
					move_target = _peek
					creeping = true
			if _no_los_for > 1.6 and _phase_left < peek_seconds.x * 0.5:
				# Nobody there any more: leave cover and go looking.
				tactic = Tactic.ADVANCE
				crouched = false
				_cover_cycles = 0
				move_target = dest
			elif _phase_left <= 0.0:
				_cover_cycles += 1
				if _cover_cycles >= 2 and randf() < aggression:
					_cover_cycles = 0
					_decide(target, target_eye, in_range, los, exclude, true)
					if tactic == Tactic.TO_COVER:
						move_target = _cover
				else:
					_enter_hide()


func _enter_hide() -> void:
	tactic = Tactic.IN_COVER
	crouched = true
	_phase_left = randf_range(hide_seconds.x, hide_seconds.y)
	_cover_checked = 0.35


func _enter_peek() -> void:
	tactic = Tactic.PEEK
	crouched = false
	_phase_left = randf_range(peek_seconds.x, peek_seconds.y)
	_arm_owner_volley()


func _decide(target: Node3D, target_eye: Vector3, in_range: bool, los: bool,
		exclude: Array[RID], push: bool = false) -> void:
	var now := Time.get_ticks_msec() * 0.001
	if not in_range or (not los and not in_cover_cycle()):
		# Out of range or lost them: close in. Being shot from somewhere we
		# cannot see is the one time we go for cover instead.
		if _hurt and cover_weight > 0.0 and now >= _cover_fail_until \
				and _find_cover(target, target_eye, exclude, true):
			_start_cover(now)
			return
		tactic = Tactic.ADVANCE
		crouched = false
		_cover_cycles = 0
		return

	var w_hold := hold_weight
	var w_crouch := crouch_weight
	var w_cover := cover_weight if now >= _cover_fail_until else 0.0
	if _hurt:
		w_cover *= 2.2
		w_hold *= 0.45
	if push:
		# Pressing after a few peeks: either a closer cover or the open.
		w_cover *= 1.4
		w_crouch *= 0.6
	var total := w_hold + w_crouch + w_cover
	if total <= 0.0001:
		_start_hold()
		return
	var roll := randf() * total
	if roll < w_cover:
		if _find_cover(target, target_eye, exclude, push):
			_start_cover(now)
			return
		_cover_fail_until = now + 3.0
		roll = randf() * (w_hold + w_crouch)
		if roll < w_crouch:
			_start_crouch_fire()
		else:
			_start_hold()
		return
	roll -= w_cover
	if roll < w_crouch:
		_start_crouch_fire()
	else:
		_start_hold()


func _start_hold() -> void:
	tactic = Tactic.HOLD
	crouched = false
	_phase_left = randf_range(hold_seconds.x, hold_seconds.y)
	_arm_owner_volley()


func _start_crouch_fire() -> void:
	tactic = Tactic.CROUCH_FIRE
	crouched = true
	_phase_left = randf_range(crouch_seconds.x, crouch_seconds.y)
	_arm_owner_volley()


func _start_cover(now: float) -> void:
	tactic = Tactic.TO_COVER
	crouched = false
	_cover_cycles = 0
	_cover_move_started = now
	if _flat_dist(_npc.global_position, _cover) <= 0.75:
		_enter_hide()


# --------------------------------------------------------------------------
# Cover search
# --------------------------------------------------------------------------

## Rings of candidates around the NPC. A spot counts as cover when the
## threat's eye cannot see a crouched body there. Half cover also lets a
## standing body see out (shoot by standing up); full cover needs a peek
## point a step to the side. [param closer] biases toward spots nearer the
## threat.
func _find_cover(target: Node3D, threat_eye: Vector3, exclude: Array[RID],
		closer: bool) -> bool:
	if _npc == null or target == null or not is_instance_valid(target):
		return false
	var space := _npc.get_world_3d().direct_space_state
	if space == null:
		return false
	var here := _npc.global_position
	var threat := target.global_position
	var my_threat_dist := _flat_dist(here, threat)
	var best_score := INF
	var best := Vector3.INF
	var best_peek := Vector3.INF
	var best_half := false
	var spoke_offset := randf() * TAU
	for ring: float in COVER_RINGS:
		for i in COVER_SPOKES:
			var angle := spoke_offset + TAU * float(i) / float(COVER_SPOKES)
			var guess := here + Vector3(cos(angle) * ring, 0.0, sin(angle) * ring)
			var spot := _floor_at(space, guess)
			if spot == Vector3.INF:
				continue
			var threat_dist := _flat_dist(spot, threat)
			if threat_dist < 3.2:
				continue
			if not _hidden_from(threat_eye, spot, CROUCH_EYE, exclude, space):
				continue
			var half := not _hidden_from(threat_eye, spot, STAND_EYE, exclude, space)
			var peek := Vector3.INF
			if not half:
				peek = _peek_point(space, spot, threat, threat_eye, exclude)
				if peek == Vector3.INF:
					continue
			var travel := _travel_cost(here, spot)
			if travel == INF or travel > COVER_RINGS[COVER_RINGS.size() - 1] * 1.8:
				continue
			var score := travel
			if threat_dist < preferred_range.x:
				score += (preferred_range.x - threat_dist) * 0.8
			elif threat_dist > preferred_range.y:
				score += (threat_dist - preferred_range.y) * 0.6
			if closer:
				score += maxf(threat_dist - my_threat_dist, 0.0) * 0.9
			if not half:
				score += 0.8
			score += randf() * 1.6
			if score < best_score:
				best_score = score
				best = spot
				best_peek = peek
				best_half = half
	if best == Vector3.INF:
		return false
	_cover = best
	_peek = best_peek
	_cover_half = best_half
	return true


func _peek_point(space: PhysicsDirectSpaceState3D, spot: Vector3, threat: Vector3,
		threat_eye: Vector3, exclude: Array[RID]) -> Vector3:
	var to_threat := threat - spot
	to_threat.y = 0.0
	if to_threat.length_squared() < 0.01:
		return Vector3.INF
	var side := to_threat.normalized().cross(Vector3.UP)
	var first := 1.0 if randf() < 0.5 else -1.0
	for sign_side: float in [first, -first]:
		for step: float in PEEK_STEPS:
			var guess := spot + side * (sign_side * step)
			var at := _floor_at(space, guess)
			if at == Vector3.INF or absf(at.y - spot.y) > 0.5:
				continue
			if not segment_clear(space, spot + Vector3.UP * 0.6, at + Vector3.UP * 0.6, exclude,
					WALK_MASK, false):
				continue
			if not _hidden_from(threat_eye, at, STAND_EYE, exclude, space):
				return at
	return Vector3.INF


## Walking distance to [param to]: straight if the way is clear, else the
## navmesh route, else the owner's ray-probe wrap around the obstacle
## (the same planner the chase uses, so "reachable" means the same thing).
func _travel_cost(from: Vector3, to: Vector3) -> float:
	var straight := from.distance_to(to)
	var space := _npc.get_world_3d().direct_space_state
	if space != null and segment_clear(space, from + Vector3.UP * 0.85,
			Vector3(to.x, from.y, to.z) + Vector3.UP * 0.85, [_npc.get_rid()], WALK_MASK, false):
		return straight
	var path := NpcNav.find_path(from, to)
	if not path.is_empty():
		return NpcNav.path_length(path, from)
	var walker := _npc as Npc
	if walker != null:
		var wrap := walker.nav.plan_around_obstacle(to)
		if wrap.size() >= 2:
			return NpcNav.path_length(wrap, from)
	return INF


func _floor_at(space: PhysicsDirectSpaceState3D, guess: Vector3) -> Vector3:
	var params := PhysicsRayQueryParameters3D.create(
		guess + Vector3.UP * 1.6, guess + Vector3.DOWN * 3.2, 1 | 16)
	var hit := space.intersect_ray(params)
	if hit.is_empty():
		return Vector3.INF
	var n: Vector3 = hit.get("normal", Vector3.UP)
	if n.dot(Vector3.UP) < 0.7:
		return Vector3.INF
	return hit["position"]


## True when something on [constant LOS_MASK] sits between the threat's eye
## and a body of [param body_height] at [param spot].
func _hidden_from(threat_eye: Vector3, spot: Vector3, body_height: float,
		exclude: Array[RID], space: PhysicsDirectSpaceState3D = null) -> bool:
	if spot == Vector3.INF or _npc == null:
		return false
	if space == null:
		space = _npc.get_world_3d().direct_space_state
		if space == null:
			return false
	return not _segment_clear(space, threat_eye, spot + Vector3.UP * body_height, exclude)


func _segment_clear(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3,
		exclude: Array[RID]) -> bool:
	return segment_clear(space, from, to, exclude, LOS_MASK)


## Clear only if nothing is hit walking the segment in either direction.
## Imported building trimeshes are one-sided (a ray only stops on the face it
## can see), so a single cast leaving a room slips out through the back of
## the wall; the return cast catches the front of that same face.
## [param see_through]: sight and line of fire look through chain-link fences
## ([ShootThrough]); a walking check passes false (nobody walks through one).
static func segment_clear(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3,
		exclude: Array[RID], mask: int = LOS_MASK, see_through: bool = true) -> bool:
	var params := PhysicsRayQueryParameters3D.create(from, to)
	params.collision_mask = mask
	params.collide_with_bodies = true
	params.collide_with_areas = false
	params.exclude = exclude
	if not _cast(space, params, see_through).is_empty():
		return false
	params.from = to
	params.to = from
	return _cast(space, params, see_through).is_empty()


static func _cast(space: PhysicsDirectSpaceState3D, params: PhysicsRayQueryParameters3D,
		see_through: bool) -> Dictionary:
	return ShootThrough.ray(space, params) if see_through else space.intersect_ray(params)


## True when the first thing from [param from] to [param to] is a door panel
## (shut, open or swinging): a melee blow at point-blank range, which skips
## the sight check, does not land through it.
static func door_between(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3,
		exclude: Array[RID]) -> bool:
	var params := PhysicsRayQueryParameters3D.create(from, to, 1 | ShootThrough.DOOR_LAYER, exclude)
	var node := space.intersect_ray(params).get("collider") as Node
	while node != null:
		if node.is_in_group(&"swing_door"):
			return true
		node = node.get_parent()
	return false


## Server: no door stands in the way of [param body]'s point-blank blow at
## [param target] (1.15 m up on the attacker to 0.9 m up on the target, as
## [method HostileNpc._try_swing] and [method PoliceNpc._try_swing] strike).
static func melee_reaches(body: CollisionObject3D, target: Node3D) -> bool:
	var space := body.get_world_3d().direct_space_state if body.get_world_3d() != null else null
	if space == null or target == null:
		return true
	var exclude: Array[RID] = [body.get_rid()]
	if target is CollisionObject3D:
		exclude.append((target as CollisionObject3D).get_rid())
	return not door_between(space, body.global_position + Vector3.UP * 1.15,
		target.global_position + Vector3.UP * 0.9, exclude)


static func _flat_dist(a: Vector3, b: Vector3) -> float:
	if a == Vector3.INF or b == Vector3.INF:
		return INF
	return Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))


## New burst: pick a cadence around [param base_gap] and settle the gun.
func arm_volley(base_gap: float) -> void:
	var base := maxf(base_gap, 0.2)
	fire_gap = randf_range(base * 0.55, base * 1.7)
	_recoil = 0.0
	_recoil_side = 1.0 if randf() > 0.5 else -1.0


func _arm_owner_volley() -> void:
	var base := 0.5
	if _npc != null:
		var raw: Variant = _npc.get("fire_interval")
		if raw != null:
			base = float(raw)
	arm_volley(base)


## Chest point after recoil. Hits stay off the sternum. About one shot in
## five kicks wide enough to miss a standing body (capsule radius ~0.34).
func recoil_aim(chest: Vector3, dir: Vector3) -> Vector3:
	return shifted_aim(chest, dir, randf() < 0.2)


## Same as [method recoil_aim], with the wide kick chosen by the caller.
func shifted_aim(chest: Vector3, dir: Vector3, miss: bool) -> Vector3:
	var right := dir.cross(Vector3.UP)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	right = right.normalized()
	var up := right.cross(dir.normalized()).normalized()
	_recoil = minf(_recoil + randf_range(0.045, 0.09), 0.26)
	var lateral := _recoil_side * _recoil + randf_range(-0.05, 0.05)
	var vertical := _recoil * 0.55 + randf_range(-0.04, 0.05)
	if miss:
		lateral += _recoil_side * randf_range(0.5, 0.75)
		vertical += randf_range(-0.12, 0.28)
	return chest + right * lateral + up * vertical


## Where to aim a round at [param player] from [param muzzle]: rolled
## against [method player_hit_chance]. A hit leads part of the player's
## recent motion ([constant LEAD_SHARE], a round at [param shot_speed]) and
## stays on the body; a miss goes past it, behind a moving player
## ([method miss_point]). [param chest] is the point the shooter sees.
func aim_at_player(muzzle: Vector3, chest: Vector3, player: Player, shot_speed: float,
		exclude: Array[RID] = []) -> Vector3:
	_track(player)
	var vel := _tracked_vel if _tracked == player else Vector3.ZERO
	return player_aim(muzzle, chest, player, shot_speed, vel, exclude)


## [method aim_at_player] for a shooter without a combat brain (no lead
## unless [param target_vel] is given).
static func player_aim(muzzle: Vector3, chest: Vector3, player: Player, shot_speed: float,
		target_vel: Vector3 = Vector3.ZERO, exclude: Array[RID] = []) -> Vector3:
	var to := chest - muzzle
	if to.length_squared() < 0.0001:
		return chest
	var chance := player_hit_chance(muzzle, player, exclude)
	last_player_hit_chance = chance
	last_player_shot_hits = randf() < chance
	if not last_player_shot_hits:
		return miss_point(chest, to.normalized(), target_vel)
	var flight := to.length() / maxf(shot_speed, 1.0)
	var lead := Vector3(target_vel.x, 0.0, target_vel.z) * flight * LEAD_SHARE
	return chest + lead + Vector3(randf_range(-0.08, 0.08), randf_range(-0.1, 0.08),
		randf_range(-0.08, 0.08))


## 0..1: how often a round from [param muzzle] should land on [param player].
## Distance first ([constant PLAYER_HIT_CLOSE] / [constant PLAYER_HIT_MID] /
## [constant PLAYER_HIT_FAR]), then the player's move state, crouch and cover,
## then the session's difficulty.
static func player_hit_chance(muzzle: Vector3, player: Player, exclude: Array[RID] = []) -> float:
	if player == null or not is_instance_valid(player):
		return 0.0
	var dist := _flat_dist(muzzle, player.global_position)
	var chance := PLAYER_HIT_FAR
	if dist <= HIT_CLOSE_RANGE:
		chance = PLAYER_HIT_CLOSE
	elif dist <= HIT_MID_RANGE:
		chance = lerpf(PLAYER_HIT_CLOSE, PLAYER_HIT_MID,
			(dist - HIT_CLOSE_RANGE) / (HIT_MID_RANGE - HIT_CLOSE_RANGE))
	elif dist <= HIT_FAR_RANGE:
		chance = lerpf(PLAYER_HIT_MID, PLAYER_HIT_FAR,
			(dist - HIT_MID_RANGE) / (HIT_FAR_RANGE - HIT_MID_RANGE))
	var state := player.net_state
	if state == Player.MoveState.RUN or state == Player.MoveState.AIR:
		chance *= HIT_SPRINT
	elif state == Player.MoveState.WALK or state == Player.MoveState.CROUCH_WALK:
		chance *= HIT_MOVING
	if player.is_crouched():
		chance *= HIT_CROUCHED
	if _half_hidden(muzzle, player, exclude):
		chance *= HIT_COVER
	var level := GameState.difficulty if GameState != null else Difficulty.DEFAULT
	chance *= HIT_DIFFICULTY[clampi(level, 0, HIT_DIFFICULTY.size() - 1)]
	return clampf(chance, HIT_MIN, HIT_MAX)


## True when something blocks the line from [param muzzle] to the player's
## hips (a low wall, a car, a counter) while the shooter still sees the chest.
static func _half_hidden(muzzle: Vector3, player: Player, exclude: Array[RID]) -> bool:
	if player.is_in_vehicle() or not player.is_inside_tree():
		return false
	var world := player.get_world_3d()
	if world == null:
		return false
	var skip: Array[RID] = exclude.duplicate()
	skip.append(player.get_rid())
	var hips := player.global_position + Vector3.UP * 0.55
	return not segment_clear(world.direct_space_state, muzzle, hips, skip)


## A round meant to miss [param chest] (seen along [param dir]): aimed
## [constant MISS_OFFSET] past the body, mostly to one side, sometimes over
## the head or into the ground by the feet, so it cracks by and sparks close.
## A player moving across the line ([param target_vel]) gets it behind them,
## never in the path they are running into.
static func miss_point(chest: Vector3, dir: Vector3, target_vel: Vector3 = Vector3.ZERO) -> Vector3:
	var right := dir.cross(Vector3.UP)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	right = right.normalized()
	var up := right.cross(dir.normalized()).normalized()
	var side := 1.0 if randf() > 0.5 else -1.0
	var across := target_vel.dot(right)
	if absf(across) > 0.5:
		side = -signf(across)
	var off := randf_range(MISS_OFFSET.x, MISS_OFFSET.y)
	var roll := randf()
	var lateral := side * off
	var vertical := randf_range(-0.5, 0.45)
	if roll > 0.85:
		# Over the head.
		lateral = randf_range(-0.4, 0.4)
		vertical = off * 0.6 + 0.45
	elif roll > 0.7:
		# Into the floor beside the feet: the spark is right there.
		lateral = side * randf_range(MISS_OFFSET.x, MISS_OFFSET.x + 0.5)
		vertical = -1.6
	return chest + right * lateral + up * vertical


## Samples [param target] for a lead (local and remote players alike: the
## host only sees a remote player's position).
func _track(target: Node3D) -> void:
	var now := Time.get_ticks_msec()
	var at := target.global_position
	if target != _tracked or _tracked_at == Vector3.INF:
		_tracked = target
		_tracked_at = at
		_tracked_msec = now
		_tracked_vel = Vector3.ZERO
		return
	var dt := float(now - _tracked_msec) * 0.001
	if dt < 0.012:
		return
	var vel := (at - _tracked_at) / dt
	_tracked_vel = vel if dt > 1.0 else _tracked_vel.lerp(vel, clampf(dt * 6.0, 0.0, 1.0))
	_tracked_at = at
	_tracked_msec = now


## Small random cone applied to a shot direction so cover fights are not
## laser-accurate. [param degrees] is the full cone half-angle.
static func spread(dir: Vector3, degrees: float) -> Vector3:
	if degrees <= 0.001 or dir.length_squared() < 0.0001:
		return dir
	var axis := dir.cross(Vector3.UP)
	if axis.length_squared() < 0.0001:
		axis = Vector3.RIGHT
	axis = axis.normalized().rotated(dir.normalized(), randf() * TAU)
	return dir.rotated(axis, deg_to_rad(randf() * degrees)).normalized()
