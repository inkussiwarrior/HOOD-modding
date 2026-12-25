class_name NpcGuard
extends RefCounted

## Server-side rival watch for Kastel bodies that do not hunt on their own
## (Tino, Zakaria, street crew between fights). A rival who is out for blood
## (drawn on someone, or marching on HQ in a raid) inside [constant RANGE] and
## in sight gets shot at: the body plants, turns, and fires ordinary
## [Projectile]s, so the hits land like any other bullet.
##
## The owner calls [method tick] at the top of its simulate step and skips its
## own walk while it returns true.

const SCAN_INTERVAL := 0.3
const RANGE := 26.0
const DROP_RANGE := 34.0
const LOST_SECONDS := 4.0
const FIRE_GAP := Vector2(0.55, 0.95)
const FIRST_SHOT_DELAY := Vector2(0.35, 0.7)
const SHOT_DAMAGE := 18.0
const SHOT_KNOCKBACK := 2.8
const SHOT_SPEED := 50.0
const SPREAD := 0.3
## A street shootout ([method for_fight]) is wilder than a watch picking off
## a raider: most rounds go wide, so it lasts long enough to walk in on.
const FIGHT_SPREAD := 0.9
## Facing within this (dot) before the trigger is pulled.
const AIM_DOT := 0.93
## World, players, NPCs, props, vehicles, open door panels: anyone else in the
## line holds the shot.
const SHOT_MASK := 1 | 2 | 4 | 16 | 128 | ShootThrough.DOOR_LAYER
const STATE_SHOOT := 5
## Meta on a body in a street shootout ([GangFightEvent],
## [method GangNpc.join_fight]): fair game for every rival guard in range.
const FIGHT_META := &"gang_fight"

const RIVALS := {
	&"kastel": [&"harbour"],
}

var body: Npc
var side: StringName
var rivals: Array = []
var target: Npc
## Metres a round may land off the aim point.
var spread := SPREAD

var _scan_left := 0.0
var _fire_ready := 0.0
var _lost := 0.0


static func for_faction(npc: Npc, faction: StringName) -> NpcGuard:
	if not RIVALS.has(faction):
		return null
	var guard := NpcGuard.new()
	guard.body = npc
	guard.side = faction
	guard.rivals = RIVALS[faction]
	return guard


## A crew member in a street shootout: shoots [param rivals] whatever its own
## gang is (Harbour Boys have no standing watch, [constant RIVALS]).
static func for_fight(npc: Npc, faction: StringName, rivals: Array) -> NpcGuard:
	var guard := NpcGuard.new()
	guard.body = npc
	guard.side = faction
	guard.rivals = rivals
	guard.spread = FIGHT_SPREAD
	return guard


func is_fighting() -> bool:
	return target != null


func stop() -> void:
	if target == null:
		return
	target = null
	_lost = 0.0
	if is_instance_valid(body) and body.is_inside_tree():
		body.guard_arm(false)


## Server. True while a rival is being fought; the owner skips its own walk.
func tick(delta: float) -> bool:
	if body == null or not is_instance_valid(body) or body.is_dead():
		stop()
		return false
	if target != null and not _still_valid(target):
		stop()
	_scan_left -= delta
	if _scan_left <= 0.0:
		_scan_left = SCAN_INTERVAL
		if target == null:
			_engage(_find_rival())
	if target == null:
		return false
	var aim := target.los_position()
	var clear := _clear_shot(aim)
	if clear:
		_lost = 0.0
	else:
		_lost += delta
		if _lost >= LOST_SECONDS:
			stop()
			return false
	if not body.is_on_floor():
		body.velocity.y -= body._gravity * delta
	else:
		body.velocity.y = 0.0
	body.ped_face(target.global_position, delta)
	body.nav.brake(delta, 14.0)
	body.nav.move(delta)
	body.net_position = body.global_position
	body.net_yaw = body.world_yaw()
	body.net_state = STATE_SHOOT
	var now := Time.get_ticks_msec() * 0.001
	if clear and now >= _fire_ready and _facing(target.global_position):
		_fire_ready = now + randf_range(FIRE_GAP.x, FIRE_GAP.y)
		_fire(aim)
	return true


func _engage(rival: Npc) -> void:
	if rival == null:
		return
	target = rival
	_lost = 0.0
	_fire_ready = Time.get_ticks_msec() * 0.001 + randf_range(FIRST_SHOT_DELAY.x, FIRST_SHOT_DELAY.y)
	body.guard_arm(true)


func _find_rival() -> Npc:
	var best: Npc = null
	var best_d := RANGE
	for node: Node in body.get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as GangNpc
		if npc == null or npc == body or not _is_hostile_rival(npc):
			continue
		var d := _flat(npc.global_position)
		if d >= best_d or not _clear_shot(npc.los_position(), npc):
			continue
		best_d = d
		best = npc
	return best


func _is_hostile_rival(npc: GangNpc) -> bool:
	if npc.is_dead() or npc.is_queued_for_deletion() or not rivals.has(npc.faction):
		return false
	return npc.has_meta(&"hq_raider") or npc.has_meta(FIGHT_META) or npc.is_hunting()


func _still_valid(npc: Npc) -> bool:
	if not is_instance_valid(npc) or npc.is_dead() or npc.is_queued_for_deletion():
		return false
	return _flat(npc.global_position) <= DROP_RANGE


func _clear_shot(to: Vector3, at: Npc = null) -> bool:
	var who := at if at != null else target
	var space := body.get_world_3d().direct_space_state
	if space == null or who == null:
		return false
	var from := body.global_position + Vector3.UP * NpcCombat.STAND_EYE
	var exclude: Array[RID] = [body.get_rid(), who.get_rid()]
	return NpcCombat.segment_clear(space, from, to, exclude, SHOT_MASK)


func _facing(at: Vector3) -> bool:
	var to := at - body.global_position
	to.y = 0.0
	if to.length_squared() < 0.01:
		return true
	return (-body.global_basis.z).dot(to.normalized()) >= AIM_DOT


func _fire(aim: Vector3) -> void:
	var muzzle := body.global_position + Vector3.UP * NpcCombat.STAND_MUZZLE \
		- body.global_basis.z * 0.62
	var jitter := Vector3(randf_range(-spread, spread), randf_range(-spread, spread) * 0.6,
		randf_range(-spread, spread))
	var shot := aim + jitter - muzzle
	if shot.length_squared() < 0.04:
		return
	var life := clampf(DROP_RANGE / SHOT_SPEED, 0.35, 1.4)
	WorldRuntime.spawn_projectile(muzzle, shot.normalized() * SHOT_SPEED, SHOT_DAMAGE,
		SHOT_KNOCKBACK, 0, 2.2, life, &"pistol", side)
	WorldRuntime.report_combat(body.global_position, &"gun")
	body.guard_fire_fx()


func _flat(at: Vector3) -> float:
	return Vector2(at.x - body.global_position.x, at.z - body.global_position.z).length()
