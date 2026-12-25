class_name ExplosionFx
extends Node3D

## Reusable blast. Plays the smoke flipbook, a light flash, and (on the
## host) area damage plus a shove on loose props. Spawn through
## [method WorldRuntime.detonate] so the boom is local to each peer. On the
## host a blast also hurts cars ([method Vehicle.apply_blast]) and sets off
## trap bombs in its radius ([method TrapBomb.server_chain]).

const MATERIAL := preload("res://assets/VFX/Explosion/explosion_material.tres")
const LIFE := 2.6
const QUERY_MASK := 2 | 4 | 16 | 64 | 128 | 256
## Results per space query, and queries per blast. Each ragdolled body is about
## 14 bone colliders: a full page is asked again without what it returned, so
## corpses in the radius cannot crowd living targets, cars and traps out.
const QUERY_PAGE := 64
const QUERY_PAGES := 4
## Inside this distance the blast kills outright, armor included.
const LETHAL_RADIUS := 3.0
const LETHAL_DAMAGE := 10000.0
## Camera rumble stays readable out here even when the damage sphere is small.
const SHAKE_REACH := 50.0
const SHAKE_NEAR := 1.0
const SHAKE_FAR := 0.24
## Cars: a blast this close to the body (m) counts as point blank.
const VEHICLE_CLOSE := 2.0

var _light: OmniLight3D
var _age := 0.0
## Scale of the smoke and flash (a car going up is a bit bigger).
var size := 1.0


static func play(host: Node, at: Vector3, radius: float = 4.5, fx_size: float = 1.0) -> void:
	if host == null or not host.is_inside_tree():
		return
	var fx := ExplosionFx.new()
	fx.size = maxf(fx_size, 0.1)
	fx.scale = Vector3.ONE * fx.size
	host.add_child(fx)
	fx.global_position = at
	fx.shake_nearby(radius)


static func apply_area(host: Node, at: Vector3, damage: float, radius: float,
		knockback: float, peer: int, dismember: float = Dismember.BLAST_STRENGTH) -> void:
	if host == null or not host.is_inside_tree() or radius <= 0.1:
		return
	var space_owner := host as Node3D
	if space_owner == null:
		return
	var world: World3D = space_owner.get_world_3d()
	if world == null:
		return
	var shape := SphereShape3D.new()
	shape.radius = radius
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = shape
	params.transform = Transform3D(Basis.IDENTITY, at)
	params.collision_mask = QUERY_MASK
	params.collide_with_bodies = true
	params.collide_with_areas = false
	var hits := query_all(world, params)
	var seen: Dictionary = {}
	var hurt := false
	var killed := false
	for hit: Dictionary in hits:
		var collider: Object = hit.get("collider")
		if collider == null:
			continue
		var car := _vehicle_from(collider)
		if car != null:
			var cid := car.get_instance_id()
			if seen.has(cid):
				continue
			seen[cid] = true
			var gap := car.blast_gap(at)
			var near := 1.0 if gap <= VEHICLE_CLOSE \
				else clampf(1.0 - (gap - VEHICLE_CLOSE) / maxf(radius - VEHICLE_CLOSE, 0.5), 0.0, 1.0)
			car.apply_blast(damage * near, at)
			continue
		var trap := collider as TrapBomb
		if trap != null:
			# Chained: it goes off a beat later, after this blast is done.
			trap.server_chain(0.12 + trap.global_position.distance_to(at) * 0.04)
			continue
		var victim := Damage.victim_of(collider)
		if victim != null:
			var vid := victim.get_instance_id()
			if seen.has(vid):
				continue
			seen[vid] = true
			var dist := _body_distance(victim, at)
			var fall := clampf(1.0 - dist / radius, 0.0, 1.0)
			var dealt := LETHAL_DAMAGE if dist <= LETHAL_RADIUS else damage * fall
			var away := _away(victim.global_position, at)
			var impulse := _body_impulse(away, fall, knockback)
			if victim is Player:
				var player := victim as Player
				var was_dead := player.is_dead()
				# Friendly fire off: a crewmate's grenade only hurts its thrower.
				if peer > 0 and player.peer_id != peer and not Net.friendly_fire:
					dealt = 0.0
				# Limbs: a body this blast kills, or one already dead in it.
				var limbs := Dismember.corpse_blast(player, dismember, at, _corpse_near(player.character, at, radius)) if was_dead else 0
				if dealt > 0.5:
					Dismember.arm_blast(dismember, at, fall)
					player.apply_hit(dealt, at, knockback * maxf(fall, 0.45), away, &"player")
					Dismember.disarm()
				player.apply_prop_knock(impulse, at, 2.8, false, limbs)
				# No hit marker for a crewmate friendly fire spared.
				if player.peer_id != peer and dealt > 0.5:
					hurt = true
					if not was_dead and player.is_dead():
						killed = true
			elif victim is Npc:
				var npc := victim as Npc
				var was_dead := npc.is_dead()
				var limbs := Dismember.corpse_blast(npc, dismember, at, _corpse_near(npc.character, at, radius)) if was_dead else 0
				if dealt > 0.5:
					Dismember.arm_blast(dismember, at, fall)
					npc.apply_player_hit(peer, dealt, at, knockback * maxf(fall, 0.45), away)
					Dismember.disarm()
				npc.apply_prop_knock(impulse, at, 2.8, false, limbs)
				# The family's own crew shrugs off a player's blast (GangNpc.apply_hit);
				# a protected body (contacts, a shop's employee) takes nothing.
				var shrugged := npc.is_protected_npc() \
					or (peer > 0 and npc is GangNpc and (npc as GangNpc).is_family_crew())
				if dealt > 0.5 and not shrugged:
					hurt = true
				if not was_dead and npc.is_dead():
					killed = true
			continue
		var body := collider as RigidBody3D
		if body == null or body.freeze:
			continue
		var bid := body.get_instance_id()
		if seen.has(bid):
			continue
		seen[bid] = true
		var fall := clampf(1.0 - body.global_position.distance_to(at) / radius, 0.0, 1.0)
		if fall <= 0.02:
			continue
		var away := _away(body.global_position, at)
		var speed := lerpf(7.0, 20.0, fall) * maxf(knockback / 16.0, 0.5)
		var lift := lerpf(4.0, 12.0, fall) * maxf(knockback / 16.0, 0.5)
		var heft := clampf(14.0 / maxf(body.mass, 0.5), 0.45, 1.2)
		body.apply_impulse((away * speed + Vector3.UP * lift) * body.mass * heft)
	if hurt:
		WorldRuntime.report_hit_marker(peer, killed)
	WorldRuntime.report_combat(at, &"gun")


## Every body [param params] touches, up to [constant QUERY_PAGES] pages of
## [constant QUERY_PAGE]: a full page is asked again without what it returned.
static func query_all(world: World3D, params: PhysicsShapeQueryParameters3D) -> Array:
	var hits: Array = []
	var skip: Array[RID] = []
	for _page in QUERY_PAGES:
		params.exclude = skip
		var page := world.direct_space_state.intersect_shape(params, QUERY_PAGE)
		hits.append_array(page)
		if page.size() < QUERY_PAGE:
			break
		for hit: Dictionary in page:
			skip.append(hit["rid"])
	return hits


static func _vehicle_from(collider: Object) -> Vehicle:
	var node := collider as Node
	while node != null:
		if node is Vehicle:
			return node as Vehicle
		node = node.get_parent()
	return null


static func _body_distance(body: Node3D, at: Vector3) -> float:
	var feet := body.global_position.distance_to(at)
	var chest := (body.global_position + Vector3.UP).distance_to(at)
	return minf(feet, chest)


## How deep in the blast a dead body lies (1 centre, 0 edge): measured to
## the ragdoll, which may be metres from where its root died.
static func _corpse_near(visual: CharacterVisual, at: Vector3, radius: float) -> float:
	if visual == null:
		return 0.0
	return clampf(1.0 - visual.hips_world_position().distance_to(at) / radius, 0.0, 1.0)


static func _away(from: Vector3, at: Vector3) -> Vector3:
	var away := from - at
	away.y = maxf(away.y, 0.35)
	if away.length_squared() < 0.0001:
		return Vector3.UP
	return away.normalized()


## The ragdoll shove [method apply_area] gives a body standing at
## [param feet] for a blast at [param at] (no damage). Cosmetic flops reuse it
## (the HEIST COMPLETE line-up).
static func ragdoll_impulse(feet: Vector3, at: Vector3, radius: float, knockback: float) -> Vector3:
	var dist := minf(feet.distance_to(at), (feet + Vector3.UP).distance_to(at))
	var fall := clampf(1.0 - dist / maxf(radius, 0.1), 0.0, 1.0)
	return _body_impulse(_away(feet, at), fall, knockback)


## Ragdoll shove. Scales with the grenade's knockback so a harder blast throws harder.
static func _body_impulse(away: Vector3, fall: float, knockback: float) -> Vector3:
	var scale := maxf(knockback / 16.0, 0.5)
	return (away * lerpf(28.0, 78.0, fall) + Vector3.UP * lerpf(12.0, 30.0, fall)) * scale


## Each peer shakes its own camera. The rumble reaches well past the damage radius.
func shake_nearby(radius: float) -> void:
	var tree := get_tree()
	if tree == null:
		return
	var reach := maxf(radius * 5.0, SHAKE_REACH)
	for node: Node in tree.get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not player.is_local or player.head == null:
			continue
		var dist := player.global_position.distance_to(global_position)
		if dist > reach:
			continue
		var fall := clampf(1.0 - dist / reach, 0.0, 1.0)
		player.head.add_trauma(lerpf(SHAKE_FAR, SHAKE_NEAR, fall))


func _ready() -> void:
	_burst(24, 1.65, 0.94, 2.0, 3.8, 1.0, 3.2, 0.45)
	_burst(10, 2.25, 0.42, 3.0, 5.4, 0.35, 1.5, 1.05)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.52, 0.18)
	_light.light_energy = 14.0
	_light.omni_range = 11.0 * size
	_light.shadow_enabled = false
	add_child(_light)
	if Sfx != null:
		Sfx.play_at(&"explosion", self, -1.0, randf_range(0.9, 1.1), 110.0, 32.0)


func _process(delta: float) -> void:
	_age += delta
	if _light != null:
		_light.light_energy = lerpf(14.0, 0.0, clampf(_age / 0.42, 0.0, 1.0))
	if _age >= LIFE:
		queue_free()


func _burst(amount: int, life: float, explosive: float, scale_min: float,
		scale_max: float, vel_min: float, vel_max: float, rise: float) -> void:
	var particles := GPUParticles3D.new()
	particles.amount = amount
	particles.lifetime = life
	particles.one_shot = true
	particles.explosiveness = explosive
	particles.randomness = 0.8
	particles.visibility_aabb = AABB(Vector3(-10.0, -6.0, -10.0), Vector3(20.0, 16.0, 20.0))
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.local_coords = true
	particles.emitting = false
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	particles.draw_pass_1 = quad
	particles.material_override = MATERIAL
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3.UP
	process.spread = 180.0
	process.initial_velocity_min = vel_min
	process.initial_velocity_max = vel_max
	process.gravity = Vector3(0.0, rise, 0.0)
	process.angular_velocity_min = -140.0
	process.angular_velocity_max = 140.0
	process.linear_accel_min = -0.6
	process.linear_accel_max = -0.15
	process.damping_min = 0.35
	process.damping_max = 0.9
	process.scale_min = scale_min
	process.scale_max = scale_max
	process.anim_speed_min = 1.0
	process.anim_speed_max = 1.0
	process.anim_offset_min = 0.0
	process.anim_offset_max = 0.08
	particles.process_material = process
	add_child(particles)
	particles.restart()
	particles.emitting = true
