class_name BloodBurst
extends Object

## Directional blood spray: pooled [CPUParticles3D] drawing noise-shaped drops
## (`shaders/blood.gdshader`: stretched along their flight, a few of them
## large), one shared quad and one shared material for every burst. A hit
## picks one of three sizes by its damage ([method power_for]); at most
## [constant MAX_LIVE] bursts play at once and one far from the camera, or
## well behind it, is not played at all. Local look only.

const SHADER := preload("res://shaders/blood.gdshader")
## Drops in a burst, by tier: a light hit, a round, a heavy hit or a blast
## (every hit threw 8 cubes before).
const AMOUNTS: PackedInt32Array = [12, 16, 24]
const AMOUNT := 16
const LIFE := 0.6
const MAX_LIVE := 6
## The most drops alive at once, whatever is going on.
const MAX_DROPS := 144
## Further from the drawing camera than this (m) a burst is skipped.
const DRAW_RANGE := 55.0
## Behind the camera, only this near.
const BEHIND_RANGE := 8.0
## Share of the drops the shader draws larger, and how much larger.
const BIG_SHARE := 0.22
const BIG_SCALE := 2.1
## Drop size (m) at power 1.
const DROP_MIN := 0.045
const DROP_MAX := 0.095
## Damage of a hit of power 1 (a rifle round is a little under).
const POWER_DAMAGE := 30.0

static var _mesh: QuadMesh
static var _mat: ShaderMaterial
static var _ramp: Gradient
## One pool per tier (an emitter's particle count is fixed).
static var _pools: Array[Array] = [[], [], []]
static var _live: int = 0
static var _live_drops: int = 0
## Bursts played since the start (smoke).
static var played: int = 0


## A hit's burst size from the damage it dealt: 0.5 for a slap, about 1 for
## a round, up to 2.5 for a blast.
static func power_for(damage: float) -> float:
	if damage <= 0.0:
		return 1.0
	return clampf(damage / POWER_DAMAGE, 0.5, 2.5)


## Damage of a melee blow of power 1 (the knife).
const MELEE_POWER_DAMAGE := 16.0
## The biggest melee burst (a heavy blow is still no blast).
const MELEE_POWER_MAX := 1.4


## A melee blow's burst size ([method Damage.arm_melee]): its own scale, so
## the 8 of a punch stays a small burst and the 16 of a knife throws a
## round's worth (on [method power_for] both were the smallest).
static func melee_power_for(damage: float) -> float:
	if damage <= 0.0:
		return 0.5
	return clampf(damage / MELEE_POWER_DAMAGE, 0.5, MELEE_POWER_MAX)


static func tier_for(power: float) -> int:
	if power < 0.75:
		return 0
	return 1 if power < 1.5 else 2


## Drops flying at once (never over [constant MAX_DROPS]).
static func live_drops() -> int:
	return _live_drops


static func burst(host: Node, at: Vector3, direction: Vector3, power: float = 1.0) -> void:
	if host == null or not host.is_inside_tree() or _live >= MAX_LIVE:
		return
	var cam := host.get_viewport().get_camera_3d()
	if cam != null:
		var gap := cam.global_position.distance_squared_to(at)
		if gap > DRAW_RANGE * DRAW_RANGE \
				or (gap > BEHIND_RANGE * BEHIND_RANGE and cam.is_position_behind(at)):
			return
	warm()
	var dir := direction
	if dir.length_squared() < 0.0001:
		dir = Vector3.FORWARD
	else:
		dir = dir.normalized()
	var tier := tier_for(power)
	var fx := _acquire(host, tier)
	if fx == null:
		return
	fx.global_position = at + dir * 0.05
	var up := Vector3.UP
	if absf(dir.dot(up)) > 0.92:
		up = Vector3.FORWARD
	fx.look_at(fx.global_position + dir, up)
	# A harder hit throws bigger drops further.
	var push := clampf(0.8 + 0.25 * power, 0.85, 1.45)
	fx.scale_amount_min = DROP_MIN * push
	fx.scale_amount_max = DROP_MAX * push
	fx.initial_velocity_min = 1.4 * push
	fx.initial_velocity_max = 5.0 * push
	_live += 1
	_live_drops += fx.amount
	played += 1
	fx.restart()
	fx.emitting = true
	host.get_tree().create_timer(LIFE + 0.05).timeout.connect(
		_release.bind(fx, tier, fx.amount), CONNECT_ONE_SHOT)


## The shared quad and material, built once ([method WorldRuntime._prewarm_streaming_assets]:
## a material made on the first hit would compile its shader mid-fight).
static func warm() -> void:
	if _mesh != null:
		return
	_mesh = QuadMesh.new()
	_mesh.size = Vector2.ONE
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.set_shader_parameter(&"big_share", BIG_SHARE)
	_mat.set_shader_parameter(&"big_scale", BIG_SCALE)
	# Alpha counts a drop's age down for the shader; it draws no alpha.
	_ramp = Gradient.new()
	_ramp.offsets = PackedFloat32Array([0.0, 1.0])
	_ramp.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0)])


static func material() -> ShaderMaterial:
	warm()
	return _mat


static func _acquire(host: Node, tier: int) -> CPUParticles3D:
	var pool: Array = _pools[tier]
	# Pooled bursts die with the world they were parented to (leaving a session).
	while not pool.is_empty() and not is_instance_valid(pool.back()):
		pool.pop_back()
	var fx: CPUParticles3D = pool.pop_back() if not pool.is_empty() else _make(tier)
	if fx == null:
		return null
	if fx.get_parent() != host:
		if fx.get_parent() != null:
			fx.get_parent().remove_child(fx)
		host.add_child(fx)
	return fx


## Untyped: a burst freed with its world still arrives here, and a typed
## parameter would refuse it and leave [member _live] stuck at the cap.
static func _release(fx: Variant, tier: int, drops: int) -> void:
	_live = maxi(0, _live - 1)
	_live_drops = maxi(0, _live_drops - drops)
	if not is_instance_valid(fx):
		return
	var burst_fx := fx as CPUParticles3D
	burst_fx.emitting = false
	_pools[tier].append(burst_fx)


static func _make(tier: int) -> CPUParticles3D:
	var fx := CPUParticles3D.new()
	fx.name = "BloodBurst"
	fx.amount = AMOUNTS[tier]
	fx.lifetime = LIFE
	fx.one_shot = true
	fx.explosiveness = 0.94
	fx.randomness = 0.5
	# Drops end at different moments, the spray thins out instead of popping.
	fx.lifetime_randomness = 0.45
	# World space: gravity pulls down whatever way the burst points.
	fx.local_coords = false
	fx.emitting = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fx.visibility_range_end = DRAW_RANGE
	fx.mesh = _mesh
	fx.material_override = _mat
	fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	fx.emission_sphere_radius = 0.04
	fx.direction = Vector3(0.0, 0.22, -1.0)
	fx.spread = 34.0
	fx.gravity = Vector3(0.0, -10.5, 0.0)
	fx.damping_min = 0.4
	fx.damping_max = 1.8
	# The shader stretches each drop along its flight.
	fx.set_particle_flag(CPUParticles3D.PARTICLE_FLAG_ALIGN_Y_TO_VELOCITY, true)
	# A fixed random number per drop (its shape seed), no sprite animation.
	fx.set_param_min(CPUParticles3D.PARAM_ANIM_OFFSET, 0.0)
	fx.set_param_max(CPUParticles3D.PARAM_ANIM_OFFSET, 1.0)
	fx.scale_amount_min = DROP_MIN
	fx.scale_amount_max = DROP_MAX
	fx.color = Color.WHITE
	fx.color_ramp = _ramp
	return fx
