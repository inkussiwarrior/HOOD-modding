extends RefCounted

## Spring-arm style camera collision. A wall between the subject and the lens
## shortens the arm; the camera never jumps through to the other side.

## World + PlacedProp + Vehicle. Skip players, NPCs, and loose loot.
const MASK := 1 | 16 | 128
const RADIUS := 0.22


static func clip_arm(
		space: PhysicsDirectSpaceState3D,
		look_at: Vector3,
		desired: Vector3,
		exclude: Array[RID],
		min_length: float = 0.4,
		radius: float = RADIUS
) -> Vector3:
	var offset := desired - look_at
	var full := offset.length()
	if space == null or full < 0.0001:
		return desired
	var dir := offset / full
	var query := PhysicsRayQueryParameters3D.create(look_at, desired)
	query.collision_mask = MASK
	query.exclude = exclude
	query.hit_from_inside = true
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return desired
	var hit_dist := look_at.distance_to(hit.position)
	var length := clampf(hit_dist - radius, min_length, full)
	return look_at + dir * length


## How far to slide the lens back along +Z so a wall in front stays outside
## the near plane. First-person only.
static func wall_pullback(
		space: PhysicsDirectSpaceState3D,
		origin: Vector3,
		forward: Vector3,
		exclude: Array[RID],
		keep_clear: float = 0.14,
		probe: float = 0.32
) -> float:
	if space == null or forward.length_squared() < 0.0001:
		return 0.0
	var query := PhysicsRayQueryParameters3D.create(origin, origin + forward.normalized() * probe)
	query.collision_mask = MASK
	query.exclude = exclude
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return 0.0
	return clampf(keep_clear - origin.distance_to(hit.position), 0.0, probe)


## Collide immediately, ease back out so the arm does not flicker on thin edges.
static func smooth_length(current: float, target: float, delta: float, recover: float = 12.0) -> float:
	if current < 0.0 or target < current:
		return target
	return lerpf(current, target, 1.0 - exp(-recover * delta))
