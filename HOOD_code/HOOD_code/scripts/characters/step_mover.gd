class_name StepMover
extends RefCounted

## Lifts a CharacterBody3D onto short vertical faces (stairs, kerbs, sidewalk
## lips) that a capsule would otherwise treat as a wall.
## Call [method try_step] while grounded, just before [method CharacterBody3D.move_and_slide].

const MIN_CLIMB := 0.02
const MARGIN := 0.03
## How far ahead we land on a tread after the wall check has passed.
const LOOK_AHEAD := 0.4
## World + placed props. Loose items and vehicles are not walls.
const WALL_MASK := 1 | 16


static func configure(body: CharacterBody3D, max_step: float) -> void:
	body.floor_snap_length = maxf(max_step, 0.2)
	body.floor_constant_speed = true
	body.safe_margin = maxf(body.safe_margin, MARGIN)


static func try_step(body: CharacterBody3D, delta: float, max_step: float) -> void:
	if body == null or max_step <= MIN_CLIMB or delta <= 0.0:
		return
	if not body.is_on_floor():
		return
	var horiz := Vector3(body.velocity.x, 0.0, body.velocity.z)
	if horiz.length_squared() < 0.04:
		return
	var dir := horiz.normalized()
	# Full-height wall: abort before any lift so we never bob against it.
	if _is_wall_ahead(body, dir, max_step):
		return
	# Only step when we are actually bumping something this frame.
	var bump := dir * maxf(horiz.length() * delta, 0.12)
	if not body.test_move(body.global_transform, bump, null, MARGIN):
		return
	if body.test_move(body.global_transform, Vector3.UP * max_step, null, MARGIN):
		return
	var raised := body.global_transform.translated(Vector3.UP * max_step)
	var look := dir * LOOK_AHEAD
	if body.test_move(raised, look, null, MARGIN):
		return
	var hit := KinematicCollision3D.new()
	if not body.test_move(raised.translated(look), Vector3.DOWN * (max_step + 0.25), hit, MARGIN):
		return
	if hit.get_normal().y < 0.7:
		return
	var landed_y := body.global_position.y + max_step + hit.get_travel().y
	if hit.get_travel().length_squared() < 0.0001:
		landed_y = hit.get_position().y
	var climb := landed_y - body.global_position.y
	if climb <= MIN_CLIMB or climb > max_step + 0.05:
		return
	body.global_position.y = landed_y


static func _is_wall_ahead(body: CharacterBody3D, dir: Vector3, max_step: float) -> bool:
	var world := body.get_world_3d()
	if world == null:
		return true
	var origin := body.global_position + Vector3.UP * (max_step + 0.12) + dir * 0.2
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * 0.4)
	query.collision_mask = WALL_MASK
	query.exclude = [body.get_rid()]
	var hit := world.direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return false
	return (hit["normal"] as Vector3).y < 0.5
