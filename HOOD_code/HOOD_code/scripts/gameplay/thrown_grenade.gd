class_name ThrownGrenade
extends Node3D

## Fuse grenade. Every peer integrates the same arc from the spawn data
## and plays the blast when the fuse ends. The host still owns damage.
##
## A grenade that hits a car lodges on it and rides along until the fuse ends
## ([member _stuck_on]), so a throw at a moving car goes off on the car
## instead of bouncing off and blowing up on the road the car already left
## (a van at 9 m/s is 27 m on before a 3 s fuse ends).
##
## A grenade that meets a person (an NPC's capsule) stops on him and drops at
## his feet ([method _hit_body]) instead of flying through and going off
## metres past him (a seated homeless man took nothing). Only the host traces
## bodies; it sends the new path to every client's copy
## ([method WorldRuntime.grenade_redirect]), which never traces bodies itself.

const COLLIDE_MASK := 1 | 16 | 64 | 128
## NPC capsules (layer 3). The host's copy only.
const BODY_MASK := 4
## Off a body: little bounce, most of the speed gone, so it lands at his feet.
const BODY_RESTITUTION := 0.1
const BODY_KEEP := 0.2
const GRAVITY := 13.5
const RESTITUTION := 0.38
const FRICTION := 0.72
const RADIUS := 0.09

var _velocity := Vector3.ZERO
var _fuse := 3.0
var _fuse_total := 3.0
var _damage := 80.0
var _radius := 4.5
var _knockback := 14.0
var _peer := 1
var _spent := false
var _tick_left := 0.15
var _lamp: OmniLight3D
var _exclude: Array[RID] = []
## The car the grenade lodged on, and where on it (its local space).
var _stuck_on: Node3D = null
var _stuck_at := Vector3.ZERO
## The host's id for this throw ([method WorldRuntime.spawn_grenade]).
var net_id := 0
## True on the host: this copy traces NPC bodies.
var _traces_bodies := false


func setup(pos: Vector3, velocity: Vector3, fuse: float, damage: float,
		radius: float, knockback: float, peer: int) -> void:
	position = pos
	_velocity = velocity
	_fuse = maxf(0.2, fuse)
	_fuse_total = _fuse
	_damage = damage
	_radius = radius
	_knockback = knockback
	_peer = peer


func _ready() -> void:
	_traces_bodies = NetUtil.is_host()
	_build_visual()
	_cache_thrower()


func _physics_process(delta: float) -> void:
	if _spent:
		return
	_fuse -= delta
	_blink(delta)
	if _stuck_on != null:
		if is_instance_valid(_stuck_on) and _stuck_on.is_inside_tree():
			global_position = _stuck_on.to_global(_stuck_at)
		else:
			# The car went away under it: it drops from where it was.
			_stuck_on = null
	if _fuse <= 0.0:
		_detonate()
		return
	if _stuck_on != null:
		return
	_velocity.y -= GRAVITY * delta
	var from := global_position
	var motion := _velocity * delta
	if motion.length_squared() < 0.000001:
		return
	var hit := _trace(from, from + motion)
	if hit.is_empty():
		global_position = from + motion
		return
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	global_position = (hit.get("position", from) as Vector3) + normal * RADIUS
	var car := ExplosionFx._vehicle_from(hit.get("collider"))
	if car != null:
		_stick_to(car)
		return
	var body := hit.get("collider") as Npc
	if body != null:
		_hit_body(body, normal)
		return
	var into := _velocity.dot(normal)
	if into < 0.0:
		_velocity -= normal * into * (1.0 + RESTITUTION)
		_velocity *= FRICTION
	if normal.y > 0.55 and _velocity.length() < 1.1:
		_velocity = Vector3.ZERO


## Lodges on [param car] where it hit: it moves with the car from now on.
func _stick_to(car: Node3D) -> void:
	_stuck_on = car
	_stuck_at = car.to_local(global_position)
	_velocity = Vector3.ZERO


## Host: it met [param body] (a living NPC's capsule): it glances off and
## drops at his feet, each body once, and every client's copy follows.
func _hit_body(body: Npc, normal: Vector3) -> void:
	_exclude.append(body.get_rid())
	var into := _velocity.dot(normal)
	if into < 0.0:
		_velocity -= normal * into * (1.0 + BODY_RESTITUTION)
	_velocity.x *= BODY_KEEP
	_velocity.z *= BODY_KEEP
	_velocity.y = minf(_velocity.y * BODY_KEEP, 0.0)
	WorldRuntime.grenade_redirect(net_id, global_position, _velocity, _fuse)


## Client: the host's copy met a body ([method _hit_body]): take its path.
func redirect(pos: Vector3, velocity: Vector3, fuse: float) -> void:
	if _spent:
		return
	_stuck_on = null
	global_position = pos
	_velocity = velocity
	_fuse = fuse


## The car the grenade rides on (null while it flies or lies on the ground).
func stuck_on() -> Node3D:
	return _stuck_on


func _detonate() -> void:
	_spent = true
	WorldRuntime.detonate(global_position, _damage, _radius, _knockback, _peer)
	queue_free()


func _blink(delta: float) -> void:
	_tick_left -= delta
	if _lamp != null:
		_lamp.light_energy = move_toward(_lamp.light_energy, 0.15, delta * 6.0)
	if _tick_left > 0.0:
		return
	var urgency := clampf(1.0 - _fuse / maxf(_fuse_total, 0.01), 0.0, 1.0)
	_tick_left = lerpf(0.48, 0.1, urgency)
	if _lamp != null:
		_lamp.light_energy = lerpf(0.8, 2.4, urgency)
	if Sfx != null:
		Sfx.play_at(&"grenade_tick", self, -10.0, lerpf(0.9, 1.45, urgency), 14.0, 2.5)


func _trace(from: Vector3, to: Vector3) -> Dictionary:
	var world := get_world_3d()
	if world == null:
		return {}
	var params := PhysicsRayQueryParameters3D.create(from, to)
	params.collision_mask = COLLIDE_MASK | (BODY_MASK if _traces_bodies else 0)
	params.collide_with_areas = false
	params.collide_with_bodies = true
	params.exclude = _exclude
	var hit := world.direct_space_state.intersect_ray(params)
	if not hit.is_empty():
		return hit
	params.from = to
	params.to = from
	hit = world.direct_space_state.intersect_ray(params)
	if not hit.is_empty():
		hit["normal"] = -(hit.get("normal", Vector3.UP) as Vector3)
	return hit


func _cache_thrower() -> void:
	_exclude.clear()
	if not is_inside_tree():
		return
	var player := NetUtil.player_for_peer(_peer)
	if player != null:
		_exclude.append(player.get_rid())


func _build_visual() -> void:
	var mesh := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = 0.055
	ball.height = 0.11
	ball.radial_segments = 12
	ball.rings = 6
	mesh.mesh = ball
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.28, 0.34, 0.2)
	mat.roughness = 0.78
	mesh.material_override = mat
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh)
	var lever := MeshInstance3D.new()
	var pin := CylinderMesh.new()
	pin.top_radius = 0.008
	pin.bottom_radius = 0.008
	pin.height = 0.045
	lever.mesh = pin
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.55, 0.56, 0.52)
	metal.metallic = 0.6
	metal.roughness = 0.35
	lever.material_override = metal
	lever.position = Vector3(0.0, 0.05, 0.0)
	lever.rotation_degrees = Vector3(0.0, 0.0, 28.0)
	add_child(lever)
	_lamp = OmniLight3D.new()
	_lamp.light_color = Color(1.0, 0.28, 0.08)
	_lamp.light_energy = 0.4
	_lamp.omni_range = 1.6
	_lamp.shadow_enabled = false
	add_child(_lamp)
