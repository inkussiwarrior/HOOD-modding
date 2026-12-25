class_name Projectile
extends Node3D

## Server-moved bullet / pellet. Every peer runs the same flight from spawn
## data so it is visible without a synchronizer. Only the server traces hits.

const GROUP := &"projectile"
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## World, players, NPCs, props, loose items, and open / swinging door panels
## ([constant ShootThrough.DOOR_LAYER]).
const HIT_MASK := 1 | 2 | 4 | 16 | 64 | ShootThrough.DOOR_LAYER
## A round someone else fired that passes this close to the local player's
## head cracks by them (Sfx `bullet_whiz`, once per round). Closer than
## [constant WHIZ_MIN] it is a hit, not a near miss.
const WHIZ_RADIUS := 1.9
const WHIZ_MIN := 0.3

## Shared by every tracer so a shotgun blast does not build 7 meshes + materials.
static var _pellet_mesh: Mesh
static var _pellet_mat: StandardMaterial3D
static var _slug_mesh: Mesh
static var _slug_mat: StandardMaterial3D

var velocity := Vector3.ZERO
var damage := 0.0
var knockback := 4.0
var shooter_peer := 1
var gravity := 0.0
var lifetime := 1.0
var style: StringName = &"pistol"
## Who fired: &"police", &"crew", &"player", or empty.
var source: StringName = &""
## Local-only tracer so the shooter sees the shot immediately. Hits nothing;
## on a client it does find the dead bodies it crosses ([method _corpse_step]).
var predicted := false

var _spent := false
## Where it left the muzzle (a shotgun only takes limbs up close).
var _origin := Vector3.ZERO
var _exclude: Array[RID] = []
var _whizzed := false
## Client's own tracer: still looking for a dead body on its way.
var _corpse_open := true
## Client: victim id * 512 + limb -> when it was last reported (one report
## per limb for a volley of pellets).
static var _corpse_told: Dictionary = {}


func setup(data: Dictionary) -> void:
	position = data.get("pos", Vector3.ZERO)
	_origin = position
	velocity = data.get("vel", Vector3.FORWARD * 40.0)
	damage = float(data.get("damage", 0.0))
	knockback = float(data.get("knockback", 4.0))
	shooter_peer = int(data.get("peer", 1))
	gravity = float(data.get("gravity", 0.0))
	lifetime = float(data.get("life", 1.0))
	style = StringName(str(data.get("style", "pistol")))
	source = StringName(str(data.get("source", "")))


func _ready() -> void:
	add_to_group(GROUP)
	# Flies in physics ticks: drawn interpolated, not in 60 Hz hops.
	PhysicsUtil.interpolate(self)
	_cache_excludes()
	_build_visual()
	_face()


func _physics_process(delta: float) -> void:
	if _spent:
		return
	velocity.y -= gravity * delta
	var from := global_position
	var motion := velocity * delta
	var to := from + motion
	if NetUtil.is_server(self) and not predicted:
		var hit := _trace(from, to)
		if not hit.is_empty():
			global_position = hit.get("position", to)
			_impact(hit)
			return
	elif predicted and _corpse_open and not NetUtil.is_server(self):
		_corpse_step(from, to)
	if not _whizzed and not predicted:
		_check_whiz(from, to)
	lifetime -= delta
	if lifetime <= 0.0:
		queue_free()
		return
	global_position = to
	_face()


## The firing client: its own round reaching a dead body. Ragdolls are
## simulated per peer, so the server's trace runs against a body that lies
## differently there; the shooter says which limb its round hit on the body
## it sees and the server decides ([method CombatController._rpc_corpse_hit]).
## The tracer flies on as before; the first thing it meets ends the search.
func _corpse_step(from: Vector3, to: Vector3) -> void:
	var hit := _trace(from, to)
	if hit.is_empty():
		return
	_corpse_open = false
	var victim := Damage.victim_of(hit.get("collider"))
	if victim == null or not victim.has_method(&"apply_corpse_hit") or not victim.has_method(&"is_dead") \
			or not bool(victim.call(&"is_dead")):
		return
	var shooter := _shooter()
	if shooter == null or shooter == victim or not shooter.is_local or shooter.combat == null:
		return
	var region := Dismember.bone_region(victim, hit.get("collider"))
	var key := victim.get_instance_id() * 512 + region
	var now := Time.get_ticks_msec()
	if now - int(_corpse_told.get(key, -100000)) < Dismember.CORPSE_BLOOD_GAP_MSEC:
		return
	if _corpse_told.size() > 64:
		_corpse_told.clear()
	_corpse_told[key] = now
	shooter.combat.report_corpse_hit(victim, region, hit.get("position", to), velocity.normalized())


## Server: a client's round on a dead body is the client's to report
## ([method _corpse_step]); the host's own and every NPC's are traced here.
func _client_reports() -> bool:
	return source == &"player" and shooter_peer != NetUtil.SERVER_ID


## Every peer: this step of the flight passed close by the local player's
## head (a round they did not fire): a whiz at the nearest point.
func _check_whiz(from: Vector3, to: Vector3) -> void:
	var me := UIManager.local_player as Player
	if me == null or not is_instance_valid(me) or me.is_dead() or me.camera == null:
		return
	if source == &"player" and me.peer_id == shooter_peer:
		return
	var ear := me.camera.global_position
	var near := Geometry3D.get_closest_point_to_segment(ear, from, to)
	var gap := near.distance_to(ear)
	if gap > WHIZ_RADIUS or gap < WHIZ_MIN:
		return
	_whizzed = true
	var host: Node3D = WorldRuntime.current.local_fx if WorldRuntime.current != null else null
	var p := Sfx.play_at(&"bullet_whiz", host, -4.0, randf_range(0.9, 1.15), 14.0, 2.5)
	if p != null:
		p.global_position = near


func _trace(from: Vector3, to: Vector3) -> Dictionary:
	var world := get_world_3d()
	if world == null:
		return {}
	var params := PhysicsRayQueryParameters3D.create(from, to)
	params.collision_mask = HIT_MASK
	params.collide_with_areas = false
	params.collide_with_bodies = true
	params.exclude = _exclude
	# Chain-link fences let rounds through ([ShootThrough]).
	var hit := ShootThrough.ray(world.direct_space_state, params)
	if not hit.is_empty():
		return hit
	# Building trimeshes are one-sided: a slug leaving a room would sail out
	# through the back of the wall. Walk the step backwards to catch the face
	# from its visible side; the slug stops on that face.
	params.from = to
	params.to = from
	hit = ShootThrough.ray(world.direct_space_state, params)
	if not hit.is_empty():
		hit["normal"] = -(hit.get("normal", Vector3.UP) as Vector3)
	return hit


func _impact(hit: Dictionary) -> void:
	_spent = true
	var at: Vector3 = hit.get("position", global_position)
	var normal: Vector3 = hit.get("normal", -velocity.normalized())
	var shot_dir := velocity
	if shot_dir.length_squared() < 0.0001:
		shot_dir = -normal
	else:
		shot_dir = shot_dir.normalized()
	var victim := Damage.victim_of(hit.get("collider"))
	if victim is Npc:
		var npc := victim as Npc
		# A protected body (contacts, a shop's employee) stops it like a wall.
		var shrugged := npc.is_protected_npc() \
			or (source == &"player" and npc is GangNpc and (npc as GangNpc).is_family_crew())
		if not npc.is_dead() and not shrugged:
			# The style is the gun's item id: its data says what a kill severs.
			Dismember.arm_item(ItemDB.get_item(style), at, _origin.distance_to(at))
			if source == &"player":
				npc.apply_player_hit(shooter_peer, damage, at, knockback, shot_dir)
			else:
				npc.apply_hit(damage, at, knockback, shot_dir, source)
			Dismember.disarm()
			_notify_hit(npc.is_dead())
		elif npc.is_dead() and not _client_reports():
			# A body already down: blood, and the limb a heavy round takes.
			npc.apply_corpse_hit(hit.get("collider"), at, shot_dir, ItemDB.get_item(style),
				_origin.distance_to(at), damage)
		queue_free()
		return
	if victim is Player:
		var player := victim as Player
		# With friendly fire off a crewmate's round stops on you harmlessly.
		var crew_shot := source == &"player" and not Net.friendly_fire
		if player.peer_id != shooter_peer and not player.is_dead() and not crew_shot:
			# Officers' rounds hit players softer than NPCs (0.14.16).
			var dealt := damage * PoliceNpc.PLAYER_SHOT_SCALE if source == &"police" else damage
			Dismember.arm_item(ItemDB.get_item(style), at, _origin.distance_to(at))
			player.apply_hit(dealt, at, knockback, shot_dir, source)
			Dismember.disarm()
			_notify_hit(player.is_dead())
		elif player.peer_id != shooter_peer and player.is_dead() and not _client_reports():
			player.apply_corpse_hit(hit.get("collider"), at, shot_dir, ItemDB.get_item(style),
				_origin.distance_to(at), damage)
		queue_free()
		return
	WorldRuntime.play_bullet_sparks(at, normal)
	var trap := hit.get("collider") as TrapBomb
	if trap != null and is_instance_valid(trap):
		trap.server_shot(shooter_peer)
	var body := hit.get("collider") as RigidBody3D
	if body != null and is_instance_valid(body) and not body.freeze:
		var dir := velocity
		if dir.length_squared() < 0.0001:
			dir = Vector3.FORWARD
		dir = dir.normalized()
		body.apply_impulse(dir * knockback * 0.55 + Vector3.UP * 1.1, at - body.global_position)
	queue_free()


func _notify_hit(killed: bool) -> void:
	WorldRuntime.report_hit_marker(shooter_peer, killed)


func _cache_excludes() -> void:
	_exclude.clear()
	var shooter := _shooter()
	if shooter != null:
		_exclude.append(shooter.get_rid())
	if shooter_peer != 0 or not is_inside_tree():
		return
	var from := global_position
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc != null and npc.global_position.distance_to(from) < 0.8:
			_exclude.append(npc.get_rid())


func _shooter() -> Player:
	if not is_inside_tree():
		return null
	return NetUtil.player_for_peer(shooter_peer)


func _face() -> void:
	if velocity.length_squared() < 0.0001:
		return
	var ahead := global_position + velocity.normalized()
	var up := Vector3.UP
	if absf(velocity.normalized().dot(up)) > 0.98:
		up = Vector3.RIGHT
	look_at(ahead, up)


func _build_visual() -> void:
	# The firing client already spawned a predicted tracer. Skip the delayed
	# replica so they do not see a second slug.
	if not predicted and not NetUtil.is_server(self) and _is_local_shooter():
		return
	var mi := MeshInstance3D.new()
	mi.name = "Tracer"
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var shotgun := style == &"shotgun"
	if shotgun:
		if _pellet_mesh == null:
			var ball := SphereMesh.new()
			ball.radius = 0.032
			ball.height = 0.064
			ball.radial_segments = 8
			ball.rings = 4
			_pellet_mesh = ball
			_pellet_mat = _tracer_mat(Color(1.0, 0.55, 0.22), 2.4)
		mi.mesh = _pellet_mesh
		mi.material_override = _pellet_mat
	else:
		if _slug_mesh == null:
			var slug := BoxMesh.new()
			slug.size = Vector3(0.022, 0.022, 0.28)
			_slug_mesh = slug
			_slug_mat = _tracer_mat(Color(1.0, 0.86, 0.4), 3.2)
		mi.mesh = _slug_mesh
		mi.material_override = _slug_mat
	add_child(mi)


func _tracer_mat(color: Color, emission: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = emission
	mat.roughness = 1.0
	return mat


func _is_local_shooter() -> bool:
	var player := UIManager.local_player as Player
	return player != null and player.peer_id == shooter_peer
