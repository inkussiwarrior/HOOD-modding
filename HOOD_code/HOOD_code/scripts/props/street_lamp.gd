class_name StreetLamp
extends Knockable

## A street light pole (`street_lamp.tscn`, group `street_pole`) that a
## player's car knocks over. Visual juice only, like gibs and sparks: no RPC,
## nothing saved. Who knocks it, the driver's pre-step sweep, the scan for
## cars other peers drive, the pass-through and the reset are [Knockable]'s.
##
## [b]Falling[/b]: the standing pole hides (mesh, light, collision; its wires
## through [method PoleWires.set_pole_down]) and a loose [RigidBody3D] copy
## under [member WorldRuntime.local_fx] takes the push ([constant FALLEN_MASS]
## kg, so it barely moves a car and never throws a car's sync off). The car's
## bumper kicks its base ([constant BASE_KICK], at [constant KICK_HEIGHT])
## along the car's way and a little toward the side it was caught on
## ([constant FALL_SIDE]); the heavy top ([constant FALLEN_COM],
## [constant FALLEN_INERTIA]) lags and the snapped base tips it back
## ([constant TIP_SPIN]), so the pole falls back over the car and lands
## behind it. Bits of the car and dust fly off the bumper at the base
## ([method CrashDebris.burst]). An [ElectricBurst] (blue and yellow arcs,
## sparks, a flicker light and the far-reaching `pole_zap` sound) rides the
## crossarm top as the wires snap, and `pole_impact` plays at the base
## ([constant IMPACT_DB]; the car's own `car_impact` stays quiet for it).
## [b]Landing[/b]: while the copy falls, [method _physics_process] watches the
## downward speed of its top and mid shaft ([constant LAND_POINTS]); a point
## whose fall is stopped at [constant LAND_SPEED] or more puffs dust and
## rubble where it struck the road ([method CrashDebris.burst_at],
## [constant CrashDebris.Look.RUBBLE]), at most [constant LAND_BUDGET] times a
## fall (the landing along the shaft and a hard bounce). The watch ends with
## the budget, when the copy sleeps or after [constant LAND_WATCH] seconds: a
## standing or settled pole has no process callback.

## Kick on the fallen pole's base per m/s of the car (N s per kg of pole):
## about 4.5 m/s of base slide at 36 km/h, the top swinging back.
const BASE_KICK := 0.075
## Where the bumper meets the shaft (m above the base).
const KICK_HEIGHT := 0.45
## How far toward the side the car caught it on the base is kicked (share of
## the forward kick); the top falls back the other way, over the car.
const FALL_SIDE := 0.25
const FALLEN_MASS := 45.0
## Top-heavy: the lamp head and crossarm keep the top behind as the base goes.
const FALLEN_COM := Vector3(0.0, 4.4, 0.0)
const FALLEN_INERTIA := Vector3(150.0, 6.0, 150.0)
## Backward tip the snapped base adds (rad/s per m/s of the car, and its
## range): without it a slow hit leaves the pole teetering upright.
const TIP_SPIN := 0.1
const TIP_SPIN_RANGE := Vector2(1.0, 2.2)
## The base slides on this little grip (a high one stops the base dead and
## its drag tips the top forward again).
const FALLEN_FRICTION := 0.3
## Share of the base kick that lifts it (the bumper scoops it).
const KICK_LIFT := 0.15
## The crossarm's middle, where the wires snap (pole-local, [PoleWires]).
const WIRE_TOP := Vector3(0.0, 6.76, 0.0)
## The knock's own clip, at the base on every peer that knocks its copy:
## turned down from the file's level (dB), a random pitch per knock.
const IMPACT_SOUND := &"pole_impact"
const IMPACT_DB := -6.0
const IMPACT_PITCH := Vector2(0.9, 1.1)
const IMPACT_RANGE := 60.0
const IMPACT_UNIT := 6.0
## The pole's radius (m), for the car sweeps.
const POLE_RADIUS := 0.16
## Points of the fallen copy (its own space) watched for the landing: the
## top and the middle of the shaft.
const LAND_POINTS: Array[Vector3] = [Vector3(0.0, 6.7, 0.0), Vector3(0.0, 3.6, 0.0)]
## Downward speed (m/s) a point lands with to raise dust; the hardest landing.
const LAND_SPEED := 1.8
const LAND_FULL := 10.0
## Share of that speed a point must lose in one tick to count as struck.
const LAND_STOP := 0.6
## Dust bursts per fall, and the least time between two at one point (ms).
const LAND_BUDGET := 3
const LAND_COOL_MSEC := 150
## The landing watch gives up this long after the knock (s).
const LAND_WATCH := 6.0

var _pole: MeshInstance3D
var _light: Light3D
var _land_left := 0
var _land_vy := PackedFloat32Array()
var _land_cool := PackedInt32Array()
## Landing bursts since the last knock (smoke).
var landings := 0

static var _shapes: Array = []
static var _fallen_mat: PhysicsMaterial


func _ready() -> void:
	set_physics_process(false)


func _bind() -> void:
	super()
	_pole = get_node_or_null(^"Pole") as MeshInstance3D
	_light = get_node_or_null(^"Light") as Light3D
	_hit_radius = POLE_RADIUS
	if _pole == null:
		_shape = null


func _impact_point(push: Vector3, _car: Vehicle) -> Vector3:
	var flat := push
	flat.y = 0.0
	var back := -flat.normalized() * POLE_RADIUS if flat.length_squared() > 0.0001 else Vector3.ZERO
	return global_position + global_basis.y * KICK_HEIGHT + back


func _go_down(push: Vector3, car: Vehicle, at: Vector3) -> RigidBody3D:
	_pole.visible = false
	if _light != null:
		_light.visible = false
	PoleWires.set_pole_down(self, true)
	var body := _spawn_fallen(push, car)
	ElectricBurst.spawn(body, WIRE_TOP)
	# The pole's own crash clip, with the zap; not the car's `car_impact` too.
	Sfx.play_at(IMPACT_SOUND, self, IMPACT_DB, randf_range(IMPACT_PITCH.x, IMPACT_PITCH.y), IMPACT_RANGE, IMPACT_UNIT)
	if car != null:
		car.mute_impact()
	# Bits of the bumper and dust at the base, thrown on along the car's way.
	var strength := knock_strength(push.length())
	if car != null:
		CrashDebris.burst(car, at, push, strength, true)
		car._play_sparks(global_position + Vector3.UP * 0.7, -push.normalized(), push.length())
	else:
		CrashDebris.burst_at(self, at, push, strength, CrashDebris.Look.RUBBLE)
	_watch_landing()
	return body


func _stand() -> void:
	set_physics_process(false)
	if _pole != null:
		_pole.visible = true
	if _light != null:
		_light.visible = true
	PoleWires.set_pole_down(self, false)


func _fallen_box() -> AABB:
	return AABB(Vector3(-1.0, 0.0, -0.2), Vector3(2.0, 7.0, 0.4))


func _spawn_fallen(push: Vector3, car: Vehicle) -> RigidBody3D:
	var body := _make_fallen(&"FallenPole", FALLEN_MASS)
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = FALLEN_COM
	body.inertia = FALLEN_INERTIA
	if _fallen_mat == null:
		_fallen_mat = PhysicsMaterial.new()
		_fallen_mat.friction = FALLEN_FRICTION
	body.physics_material_override = _fallen_mat
	# Square shaft plus the crossarm: it lies still instead of rolling away
	# like a cylinder would.
	for part: Array in _fallen_shapes():
		var col := CollisionShape3D.new()
		col.shape = part[0]
		col.position = part[1]
		body.add_child(col)
	var mesh := MeshInstance3D.new()
	mesh.mesh = _pole.mesh
	mesh.transform = _pole.transform
	mesh.cast_shadow = _pole.cast_shadow
	mesh.layers = _pole.layers
	mesh.visibility_range_end = _pole.visibility_range_end
	mesh.visibility_range_end_margin = _pole.visibility_range_end_margin
	body.add_child(mesh)
	var flat := push
	flat.y = 0.0
	var speed := flat.length()
	var dir := flat / speed if speed > 0.01 else -global_basis.z
	# The bumper kicks the base along the car's way and a little toward the
	# side the car caught it on (a random side for a dead-centre hit); the
	# heavy top lags and tips back over the car.
	var right := dir.cross(Vector3.UP)
	var off := 0.0
	if car != null:
		off = (global_position - car.global_position).dot(right)
	var side := signf(off) if absf(off) > 0.15 else (1.0 if randf() < 0.5 else -1.0)
	var kick := FALLEN_MASS * BASE_KICK * clampf(speed, KNOCK_SPEED, 25.0) * randf_range(0.85, 1.15)
	var along := (dir + right * side * FALL_SIDE * randf_range(0.5, 1.5) + Vector3.UP * KICK_LIFT).normalized()
	body.apply_impulse(along * kick, global_basis.y * KICK_HEIGHT)
	var tip := clampf(speed * TIP_SPIN, TIP_SPIN_RANGE.x, TIP_SPIN_RANGE.y) * randf_range(0.85, 1.15)
	# dir x up spins the top back against the car's way.
	body.apply_torque_impulse(dir.cross(Vector3.UP) * FALLEN_INERTIA.x * tip + Vector3.UP * randf_range(-1.5, 1.5))
	return body


## The fallen copy's shapes, built once and shared: [shape, position] rows
## (StreetLightPoll_5: a 6.9 m shaft, the crossarm across X at 6.76 m).
static func _fallen_shapes() -> Array:
	if _shapes.is_empty():
		var shaft := BoxShape3D.new()
		shaft.size = Vector3(0.3, 6.9, 0.3)
		var arm := BoxShape3D.new()
		arm.size = Vector3(2.0, 0.14, 0.14)
		_shapes = [[shaft, Vector3(0.0, 3.45, 0.0)], [arm, Vector3(0.0, 6.76, 0.0)]]
	return _shapes


func _watch_landing() -> void:
	_land_left = LAND_BUDGET
	landings = 0
	_land_vy.resize(LAND_POINTS.size())
	_land_vy.fill(0.0)
	_land_cool.resize(LAND_POINTS.size())
	_land_cool.fill(0)
	set_physics_process(true)


## Only while the knocked copy is still falling ([method _watch_landing]):
## dust and rubble where its top or shaft is stopped by the road.
func _physics_process(_delta: float) -> void:
	var body := fallen_body()
	var now := Time.get_ticks_msec()
	if body == null or _land_left <= 0 or body.sleeping or now - _knock_msec > int(LAND_WATCH * 1000.0):
		set_physics_process(false)
		return
	var xf := body.global_transform
	var com := xf * body.center_of_mass
	var spin := body.angular_velocity
	var vel := body.linear_velocity
	for i in LAND_POINTS.size():
		var at := xf * LAND_POINTS[i]
		var point_vel := vel + spin.cross(at - com)
		var was := _land_vy[i]
		_land_vy[i] = point_vel.y
		if was > -LAND_SPEED or point_vel.y < was * (1.0 - LAND_STOP) or now < _land_cool[i]:
			continue
		_land_cool[i] = now + LAND_COOL_MSEC
		_land_left -= 1
		landings += 1
		# Thrown out sideways from the shaft (or the way the point was sliding).
		var out := Vector3(point_vel.x, 0.0, point_vel.z)
		if out.length_squared() < 0.25:
			out = xf.basis.y.cross(Vector3.UP) * (1.0 if randf() < 0.5 else -1.0)
		CrashDebris.burst_at(self, at, out, clampf((-was - LAND_SPEED) / (LAND_FULL - LAND_SPEED), 0.0, 1.0),
			CrashDebris.Look.RUBBLE)
		if _land_left <= 0:
			break
