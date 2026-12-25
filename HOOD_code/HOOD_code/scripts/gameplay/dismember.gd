class_name Dismember
extends RefCounted

## Which limbs a killing blow takes off. Pure rules: the server decides one
## small limb mask from the weapon's data ([member ItemData.dismember],
## [member ItemData.dismember_range]) and the hit, and sends it with the death
## ([method Npc._rpc_ragdoll_begin], [method Player._rpc_death]). Every peer
## cuts the same limbs ([method CharacterVisual.dismember]) and throws its own
## local [Gib]s; nothing about a gib goes over the wire. A shot on a body
## already dead takes the limb whose ragdoll bone it hit, by the same weapon
## data ([method decide_corpse_hit]): one limb message, each limb once.

const HEAD := 1
const ARM_L := 2
const ARM_R := 4
const LEG_L := 8
const LEG_R := 16
## Cut at the elbow / knee instead of the shoulder / hip.
const FOREARM_L := 32
const FOREARM_R := 64
const SHIN_L := 128
const SHIN_R := 256
const ALL := 511

## Limb bit -> the bone the cut is made at (the bone and everything under it
## goes). All character GLBs share the 14-bone rig.
const CUT_BONE := {
	HEAD: "head",
	ARM_L: "upperarm.l", ARM_R: "upperarm.r",
	LEG_L: "upperleg.l", LEG_R: "upperleg.r",
	FOREARM_L: "lowerarm.l", FOREARM_R: "lowerarm.r",
	SHIN_L: "lowerleg.l", SHIN_R: "lowerleg.r",
}
## Ragdoll bone -> the limb a shot on it takes off a dead body (the trunk
## bones take nothing).
const BONE_LIMB := {
	"head": HEAD,
	"upperarm.l": ARM_L, "upperarm.r": ARM_R,
	"lowerarm.l": FOREARM_L, "lowerarm.r": FOREARM_R, "hand.l": FOREARM_L, "hand.r": FOREARM_R,
	"upperleg.l": LEG_L, "upperleg.r": LEG_R,
	"lowerleg.l": SHIN_L, "lowerleg.r": SHIN_R, "foot.l": SHIN_L, "foot.r": SHIN_R,
}
## Server: a body's limbs stay on for this long after it dies, whatever hits
## it (the rest of the volley that killed it lands in the same frames).
const CORPSE_GRACE_MSEC := 400
## Server: a dead body shows one blood burst per this long, however many
## pellets or bones the volley hit.
const CORPSE_BLOOD_GAP_MSEC := 60
## Share of a killing shot's ragdoll shove a body already down takes when a
## shot severs a limb (it jerks; it does not fly off again).
const CORPSE_SHOVE := 0.3
## Whole limb -> its lower cut.
const LOWER := {ARM_L: FOREARM_L, ARM_R: FOREARM_R, LEG_L: SHIN_L, LEG_R: SHIN_R}
const BITS: PackedInt32Array = [HEAD, ARM_L, ARM_R, LEG_L, LEG_R, FOREARM_L, FOREARM_R, SHIN_L, SHIN_R]
## The five places a blast picks from.
const SLOTS: PackedInt32Array = [HEAD, ARM_L, ARM_R, LEG_L, LEG_R]

## Every blast ([method ExplosionFx.apply_area]: grenades, trap bombs, cars).
const BLAST_STRENGTH := 1.0
## Limbs a blast takes at its centre with strength 1 (one more inside
## [constant BLAST_ALL_NEAR]).
const BLAST_LIMBS := 4.0
const BLAST_ALL_NEAR := 0.9
## A body already dead loses nothing to a blast further out than this.
const CORPSE_NEAR_MIN := 0.25

## The rig's rest pose in skeleton space (metres; +X is the body's left,
## +Z its front): [bit, from, to]. A hit goes to the nearest segment.
const _SEGMENTS: Array = [
	[HEAD, Vector3(0.0, 1.61, -0.05), Vector3(0.0, 1.86, -0.05)],
	[ARM_L, Vector3(0.186, 1.509, -0.09), Vector3(0.242, 1.18, -0.03)],
	[FOREARM_L, Vector3(0.242, 1.18, -0.03), Vector3(0.31, 0.84, 0.1)],
	[ARM_R, Vector3(-0.186, 1.509, -0.09), Vector3(-0.242, 1.18, -0.03)],
	[FOREARM_R, Vector3(-0.242, 1.18, -0.03), Vector3(-0.31, 0.84, 0.1)],
	[LEG_L, Vector3(0.099, 0.96, -0.01), Vector3(0.123, 0.535, 0.0)],
	[SHIN_L, Vector3(0.123, 0.535, 0.0), Vector3(0.097, 0.0, -0.03)],
	[LEG_R, Vector3(-0.099, 0.96, -0.01), Vector3(-0.123, 0.535, 0.0)],
	[SHIN_R, Vector3(-0.123, 0.535, 0.0), Vector3(-0.097, 0.0, -0.03)],
]

# The hit being applied right now (server, set around apply_hit by whoever
# deals it, like Npc._pending_hit_peer): a death inside it reads the rules.
static var _armed := false
static var _strength := 0.0
static var _range := 0.0
static var _blast := false
static var _point := Vector3.ZERO
static var _dist := 0.0
static var _near := 0.0


## A whole limb swallows its lower cut.
static func normalized(mask: int) -> int:
	var out := mask & ALL
	for whole: int in LOWER:
		if out & whole:
			out &= ~int(LOWER[whole])
	return out


## The limb a hit at [param local] (skeleton space, rest pose) lands on.
static func region_for(local: Vector3) -> int:
	var best := HEAD
	var best_d := INF
	for seg: Array in _SEGMENTS:
		var a: Vector3 = seg[1]
		var b: Vector3 = seg[2]
		var d := Geometry3D.get_closest_point_to_segment(local, a, b).distance_squared_to(local)
		if d < best_d:
			best_d = d
			best = int(seg[0])
	return best


## Same number on every machine for the same two points (5 cm grid).
static func seed_of(a: Vector3, b: Vector3) -> int:
	var qa := Vector3i((a * 20.0).round())
	var qb := Vector3i((b * 20.0).round())
	var h := (qa.x * 73856093) ^ (qa.y * 19349663) ^ (qa.z * 83492791)
	h ^= (qb.x * 49979687) ^ (qb.y * 86028121) ^ (qb.z * 15485863)
	h ^= h >> 15
	return absi(h * 2246822519 % 2147483647)


## A weapon's pull at [param dist] metres: full up to half its
## [param falloff_range], gone at the whole of it (0 = any range).
static func strength_at(strength: float, falloff_range: float, dist: float) -> float:
	if strength <= 0.0:
		return 0.0
	if falloff_range <= 0.0:
		return clampf(strength, 0.0, 1.0)
	return clampf(strength, 0.0, 1.0) * clampf(2.0 * (1.0 - dist / falloff_range), 0.0, 1.0)


## A bullet or a blade: the hit limb, on a killing blow only, with the
## weapon's chance at that range (1 = always).
static func decide_hit(strength: float, falloff_range: float, dist: float,
		local: Vector3, killing: bool, hit_seed: int) -> int:
	if not killing:
		return 0
	var pull := strength_at(strength, falloff_range, dist)
	if pull <= 0.0 or float(hit_seed % 1000) >= pull * 1000.0:
		return 0
	return region_for(local)


## A blast: several limbs, more the nearer ([param near] 1 at the centre, 0 at
## the edge), on a body it killed or one already dead.
static func decide_blast(strength: float, near: float, killing: bool, hit_seed: int) -> int:
	if not killing or strength <= 0.0:
		return 0
	var close := clampf(near, 0.0, 1.0)
	var count := clampi(ceili(clampf(strength, 0.0, 1.0) * BLAST_LIMBS * close), 1, SLOTS.size() - 1)
	if close >= BLAST_ALL_NEAR and strength >= 1.0:
		count = SLOTS.size()
	var order := SLOTS.duplicate()
	var s := hit_seed
	# Seeded shuffle: same order everywhere.
	for i in range(order.size() - 1, 0, -1):
		s = (s * 1103515245 + 12345) & 0x7fffffff
		var j := s % (i + 1)
		var keep := order[i]
		order[i] = order[j]
		order[j] = keep
	var mask := 0
	for i in count:
		var bit := order[i]
		s = (s * 1103515245 + 12345) & 0x7fffffff
		# Half the arms and legs go at the elbow / knee.
		if LOWER.has(bit) and (s >> 8) % 2 == 0:
			bit = int(LOWER[bit])
		mask |= bit
	return mask


## The limb whose ragdoll bone [param collider] is on [param victim] (0 for
## the trunk, or for anything that is no ragdoll bone).
static func bone_region(victim: Node3D, collider: Variant) -> int:
	var bone := collider as PhysicalBone3D
	if bone == null or victim == null:
		return 0
	var visual := victim.get(&"character") as CharacterVisual
	if visual == null or visual.skeleton == null:
		return 0
	var id := bone.get_bone_id()
	if id < 0 or id >= visual.skeleton.get_bone_count():
		return 0
	return int(BONE_LIMB.get(visual.skeleton.get_bone_name(id), 0))


## A round on a body already dead: the limb it hit ([param region], from
## [method bone_region]) comes off with the weapon's chance at that range,
## unless the body lost it before ([param have], its limb mask). Returns the
## bits to send (0 = blood only).
static func decide_corpse_hit(strength: float, falloff_range: float, dist: float,
		region: int, have: int, hit_seed: int) -> int:
	if region == 0:
		return 0
	var pull := strength_at(strength, falloff_range, dist)
	if pull <= 0.0 or float(hit_seed % 1000) >= pull * 1000.0:
		return 0
	return normalized(have | region) & ~have


## [method decide_corpse_hit] for [param item] (a gun's or a blade's data;
## null takes nothing) hitting [param collider] of [param victim] at
## [param at] after [param dist] metres. [param collider] is the ragdoll bone
## the server's trace hit, or the limb bit itself (a client's report of its
## own round, [method CombatController._rpc_corpse_hit]).
static func corpse_hit(victim: Node3D, collider: Variant, item: ItemData, at: Vector3,
		dist: float, have: int) -> int:
	if item == null or item.dismember <= 0.0:
		return 0
	var region := int(collider) if collider is int else bone_region(victim, collider)
	return decide_corpse_hit(item.dismember, item.dismember_range, dist,
		region, have, seed_of(victim.global_position, at))


# --------------------------------------------------------------------------
# Server: the hit in flight
# --------------------------------------------------------------------------

## Server, before apply_hit: a round or a swing of [param item] landing at
## [param point] after [param dist] metres. Always paired with [method disarm].
static func arm_item(item: ItemData, point: Vector3, dist: float) -> void:
	_armed = item != null and item.dismember > 0.0
	if not _armed:
		return
	_blast = false
	_strength = item.dismember
	_range = item.dismember_range
	_point = point
	_dist = dist


## Server, before apply_hit: a blast at [param at].
static func arm_blast(strength: float, at: Vector3, near: float) -> void:
	_armed = strength > 0.0
	_blast = true
	_strength = strength
	_point = at
	_near = near


static func disarm() -> void:
	_armed = false


## Server, from the death itself: the limbs this killing blow takes off
## [param victim] (0 when the hit carries no rules: fists, pistols, cars).
static func take(victim: Node3D) -> int:
	if not _armed or victim == null:
		return 0
	var hit_seed := seed_of(victim.global_position, _point)
	if _blast:
		return decide_blast(_strength, _near, true, hit_seed)
	return decide_hit(_strength, _range, _dist, local_point(victim, _point), true, hit_seed)


## Server: a blast at [param at] reaching a body that is already dead.
static func corpse_blast(victim: Node3D, strength: float, at: Vector3, near: float) -> int:
	if near < CORPSE_NEAR_MIN:
		return 0
	return decide_blast(strength, near, true, seed_of(victim.global_position, at))


## [param at] in the victim's skeleton space (the root's when it has none).
static func local_point(victim: Node3D, at: Vector3) -> Vector3:
	var visual := victim.get(&"character") as CharacterVisual
	if visual != null and visual.skeleton != null and visual.skeleton.is_inside_tree():
		return visual.skeleton.global_transform.affine_inverse() * at
	return victim.global_transform.affine_inverse() * at
