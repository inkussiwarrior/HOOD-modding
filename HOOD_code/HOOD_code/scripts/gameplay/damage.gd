class_name Damage
extends Object

## Shared pieces of the hit paths: melee ([CombatController]), projectiles,
## blasts ([ExplosionFx], [TrapBomb]), car strikes ([Vehicle]), skate knocks and
## thrown props ([WorldProp]).


## The [Player] or [Npc] that [param collider] belongs to (its capsule, a
## ragdoll bone, a hitbox), or null for anything else.
static func victim_of(collider: Variant) -> Node3D:
	var node := collider as Node
	while node != null:
		if node is Player or node is Npc:
			return node as Node3D
		node = node.get_parent()
	return null


# --------------------------------------------------------------------------
# Melee blood: the burst at the point of contact (0.14.33)
# --------------------------------------------------------------------------

## Where a melee blow lands, for [method WorldRuntime.play_hit_blood] (armed
## around one apply_hit; that call only knows the swinger's eye as hit_from).
static var _melee_victim: Node3D = null
static var _melee_at := Vector3.INF
static var _melee_dir := Vector3.ZERO


## Server: where a blow swung from [param from] toward [param to] meets
## [param victim]: the skin of the part it strikes, on the swinger's side
## ([method CharacterVisual.melee_contact]: the live pose, or a body's ragdoll
## bones). With no rig, the body's capsule toward the swing.
static func melee_contact(victim: Node3D, from: Vector3, to: Vector3) -> Vector3:
	if victim == null or not is_instance_valid(victim):
		return to
	var visual := victim.get(&"character") as CharacterVisual
	if visual != null and is_instance_valid(visual):
		var at := visual.melee_contact(from, to)
		if at.is_finite():
			return at
	var mid := victim.global_position + Vector3.UP * 1.15
	var back := from - mid
	back.y = 0.0
	return mid + (back.normalized() * 0.3 if back.length_squared() > 0.0001 else Vector3.ZERO)


## A blow's spray: on along the swing [param dir], flung off toward the
## swinger's left (a right-hand swing's arc) and a little up, so the drops
## clear the body the blow went into and the swinger sees them; the burst
## starts [constant MELEE_PROUD] m out of the skin.
const MELEE_FLING := 0.9
const MELEE_LIFT := 0.3
const MELEE_PROUD := 0.05


## Server, before the apply_hit (or apply_corpse_hit) of a melee blow on
## [param victim] meeting it at [param at] (its skin, [method melee_contact])
## going [param dir] (from the swinger's eye): its blood bursts there and
## sprays away from the swinger along the swing ([constant MELEE_FLING]),
## sized for melee ([method BloodBurst.melee_power_for]). Always paired with
## [method disarm_melee].
static func arm_melee(victim: Node3D, at: Vector3, dir: Vector3) -> void:
	var into := dir.normalized() if dir.length_squared() > 0.0001 else Vector3.FORWARD
	var flat := Vector3(into.x, 0.0, into.z)
	var left := Vector3.UP.cross(flat.normalized()) if flat.length_squared() > 0.0001 else Vector3.LEFT
	_melee_victim = victim
	_melee_at = at - into * MELEE_PROUD
	_melee_dir = (into + left * MELEE_FLING + Vector3.UP * MELEE_LIFT).normalized()


static func disarm_melee() -> void:
	_melee_victim = null
	_melee_at = Vector3.INF
	_melee_dir = Vector3.ZERO


## The armed blow is on [param victim] ([method arm_melee]).
static func melee_armed_for(victim: Node3D) -> bool:
	return _melee_victim != null and _melee_victim == victim and _melee_at.is_finite()


static func melee_at() -> Vector3:
	return _melee_at


static func melee_dir() -> Vector3:
	return _melee_dir
