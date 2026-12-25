class_name RouletteSim
extends RefCounted

## The roulette ball's physics, in the wheel's own space (the
## CasinoRoulette.glb origin, +Y up). Not Jolt: a 13 mm ball needs contacts
## finer than Jolt's slop, so like [BilliardSim] it is a small fixed-step sim
## ([constant STEP], 240 Hz) that only runs during a spin.
##
## The wheel is two surfaces of revolution, each a polyline in the (radius,
## height) plane: the static bowl ([constant STATOR]: the sloped ball track and
## the rim wall) and the spinning rotor ([constant ROTOR]: the numbers ring, the
## pocket trough, the centre cone). On the rotor, 37 thin frets divide the
## trough into pockets; on the track, 8 diamond deflectors stand where the
## wheel texture paints them. The ball is a point with a radius: gravity,
## contacts with restitution and rolling resistance, the rolling factor on
## slopes, air drag. The rotor spins the other way and drags the ball along
## through friction. Nothing aims the ball: where it comes to rest is the
## result, read off the rotor under it ([method pocket_at]).
##
## The rotor coasts on its own: [method rotor_angle] is closed form, so every
## peer turns it the same way from the spin's start values.

## Fixed sim step (seconds).
const STEP := 1.0 / 240.0
const GRAVITY := 9.81
const BALL_RADIUS := 0.013
## Pocket order round the wheel (European, as painted on the wheel texture).
const WHEEL: Array[int] = [0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23,
	10, 5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26]
const REDS: Array[int] = [1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36]
const POCKETS := 37
## The wheel texture's angle of pocket 0's middle, measured from the model's
## -Z toward +X ([method angle_of]): texture angle = model angle + this.
const TEXTURE_TURN := deg_to_rad(22.4)

## Surfaces as (radius, height) polylines, inner to outer. Heights are the
## surface itself; the ball's centre rides [constant BALL_RADIUS] off them.
const ROTOR: Array[Vector2] = [
	Vector2(0.070, -0.068), Vector2(0.232, -0.098),
	Vector2(0.238, -0.112), Vector2(0.325, -0.112),
	Vector2(0.329, -0.097), Vector2(0.426, -0.070),
]
const STATOR: Array[Vector2] = [
	Vector2(0.427, -0.069), Vector2(0.533, -0.022),
	Vector2(0.533, 0.030), Vector2(0.62, 0.030),
]
## Pocket trough (frets span it) and the fret tops.
const POCKET_IN := 0.238
const POCKET_OUT := 0.327
const POCKET_FLOOR := -0.112
const FRET_TOP := -0.094
const FRET_HALF := 0.0016
## Deflector diamonds on the track: radius, model angles (every 45 degrees from
## the -Z), half length along the track, bump radius.
const DIAMOND_R := 0.482
const DIAMOND_HALF := 0.016
const DIAMOND_BUMP := 0.0055
## Restitution per surface, and below this closing speed a contact just rests.
const BOUNCE_SURFACE := 0.28
const BOUNCE_WALL := 0.35
const BOUNCE_FRET := 0.55
const BOUNCE_DIAMOND := 0.55
const REST_SPEED := 0.12
## Rolling resistance (per unit of normal impulse) and speed damping while
## touching the track / the rotor; air drag per (m/s)^2.
const ROLL_STATOR := 0.011
const ROLL_ROTOR := 0.035
const GRIP_ROTOR := 0.45
const AIR_DRAG := 0.028
## Rotor coast-down rate (1/s).
const ROTOR_DECAY := 0.045
## Settled: in the trough, moving with the rotor, for this long.
const SETTLE_SPEED := 0.035
const SETTLE_SECONDS := 0.5
## A ball balanced somewhere for this long gets a small push (never a snap).
const NUDGE_AFTER := 32.0
const NUDGE_EVERY := 3.0
const GIVE_UP := 50.0

## Ball (wheel space) and velocity.
var pos := Vector3.ZERO
var vel := Vector3.ZERO
## Rotor: angle at t = 0, spin at t = 0 (rad/s, about +Y).
var rotor_start := 0.0
var rotor_spin := 0.0
## Seconds since the launch.
var time := 0.0
var settled := false
var pocket := -1
## Ball position in the rotor's frame once settled.
var rest_local := Vector3.ZERO
var nudges := 0
var _still := 0.0
var _next_nudge := NUDGE_AFTER
var _rng := RandomNumberGenerator.new()
var _touch_rotor := false


## Launches the ball against the rim at model angle [param at] with
## [param speed] m/s, the rotor at [param rotor_angle] spinning
## [param spin] rad/s (the ball goes the other way).
func launch(at: float, speed: float, rotor_angle: float, spin: float, seed_value: int = 0) -> void:
	_rng.seed = seed_value
	rotor_start = rotor_angle
	rotor_spin = spin
	time = 0.0
	settled = false
	pocket = -1
	nudges = 0
	_still = 0.0
	_next_nudge = NUDGE_AFTER
	var r := STATOR[1].x - BALL_RADIUS - 0.002
	var out := dir_of(at)
	pos = out * r + Vector3.UP * (surface_height(STATOR, r) + BALL_RADIUS + 0.004)
	# Ball against the rotor: a positive rotor spin turns the wheel's -Z
	# toward -X (Godot's +Y), so the ball runs toward +X.
	var along := Vector3.UP.cross(out) * -signf(spin if spin != 0.0 else 1.0)
	vel = along * speed


## Unit direction in the wheel plane for model angle [param a] (0 = -Z, +90 = +X).
static func dir_of(a: float) -> Vector3:
	return Vector3(sin(a), 0.0, -cos(a))


static func angle_of(p: Vector3) -> float:
	return atan2(p.x, -p.z)


## Rotor angle (about +Y, radians) [param t] seconds after a launch.
static func rotor_angle_at(start: float, spin: float, t: float) -> float:
	return start + spin / ROTOR_DECAY * (1.0 - exp(-ROTOR_DECAY * maxf(t, 0.0)))


static func rotor_spin_at(spin: float, t: float) -> float:
	return spin * exp(-ROTOR_DECAY * maxf(t, 0.0))


func rotor_angle() -> float:
	return rotor_angle_at(rotor_start, rotor_spin, time)


## Height of the polyline [param line] at radius [param r] (ends clamp).
static func surface_height(line: Array[Vector2], r: float) -> float:
	if r <= line[0].x:
		return line[0].y
	for i in range(1, line.size()):
		var a := line[i - 1]
		var b := line[i]
		if r <= b.x and b.x > a.x:
			return lerpf(a.y, b.y, (r - a.x) / (b.x - a.x))
	return line[line.size() - 1].y


## Pocket index ([constant WHEEL] order) under a point in the rotor's frame.
static func pocket_index(local: Vector3) -> int:
	var turn := angle_of(local) + TEXTURE_TURN
	return posmod(roundi(turn / (TAU / POCKETS)), POCKETS)


## The number in the pocket under wheel-space point [param p] with the rotor
## at [param rotor] radians.
static func pocket_at(p: Vector3, rotor: float) -> int:
	return WHEEL[pocket_index(p.rotated(Vector3.UP, -rotor))]


## Model angle (rotor frame) of pocket [param index]'s middle.
static func pocket_angle(index: int) -> float:
	return float(index) * TAU / POCKETS - TEXTURE_TURN


static func is_red(n: int) -> bool:
	return REDS.has(n)


## One fixed step. Returns true while the ball is still live.
func step() -> bool:
	if settled:
		time += STEP
		return false
	time += STEP
	var rotor := rotor_angle()
	var spin := rotor_spin_at(rotor_spin, time)
	var g := Vector3.DOWN * GRAVITY
	vel += g * STEP
	vel -= vel * (AIR_DRAG * vel.length() * STEP)
	pos += vel * STEP
	_touch_rotor = false
	var touched := false
	for _pass in 2:
		touched = _collide_profile(STATOR, false, spin) or touched
		touched = _collide_profile(ROTOR, true, spin) or touched
		_collide_frets(rotor, spin)
		_collide_diamonds()
	if touched:
		_roll_factor(g)
	_check_settle(rotor, spin)
	if not settled and time >= _next_nudge:
		_next_nudge = time + NUDGE_EVERY
		_nudge(rotor)
	if not settled and time >= GIVE_UP:
		_settle(rotor)
	return not settled


func _surface_velocity(p: Vector3, on_rotor: bool, spin: float) -> Vector3:
	return Vector3.UP.cross(p) * spin if on_rotor else Vector3.ZERO


## Sphere against a surface of revolution: the closest point lies in the
## ball's own (radius, height) plane, so it is a 2D segment test there.
func _collide_profile(line: Array[Vector2], on_rotor: bool, spin: float) -> bool:
	var r := Vector2(pos.x, pos.z).length()
	if r < 0.0001:
		return false
	var out := Vector3(pos.x / r, 0.0, pos.z / r)
	var c := Vector2(r, pos.y)
	var hit := false
	for i in range(1, line.size()):
		var a := line[i - 1]
		var b := line[i]
		var ab := b - a
		var t := clampf((c - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		var q := a + ab * t
		var d := c - q
		var dist := d.length()
		if dist >= BALL_RADIUS or dist < 0.000001:
			continue
		var n2 := d / dist
		var n := out * n2.x + Vector3.UP * n2.y
		var wall := absf(ab.x) < 0.01
		_resolve(n, BALL_RADIUS - dist, _surface_velocity(pos, on_rotor, spin),
			BOUNCE_WALL if wall else BOUNCE_SURFACE, ROLL_ROTOR if on_rotor else ROLL_STATOR,
			GRIP_ROTOR if on_rotor else 0.0)
		hit = true
		if on_rotor:
			_touch_rotor = true
		r = Vector2(pos.x, pos.z).length()
		out = Vector3(pos.x / r, 0.0, pos.z / r)
		c = Vector2(r, pos.y)
	return hit


## The two frets either side of the ball's pocket sector.
func _collide_frets(rotor: float, spin: float) -> void:
	var local := pos.rotated(Vector3.UP, -rotor)
	var r := Vector2(local.x, local.z).length()
	if r < POCKET_IN - BALL_RADIUS or r > POCKET_OUT + BALL_RADIUS \
			or local.y > FRET_TOP + BALL_RADIUS + FRET_HALF:
		return
	var sector := TAU / POCKETS
	var turn := angle_of(local) + TEXTURE_TURN
	var k := floori(turn / sector + 0.5)
	for edge in [k, k + 1]:
		# Fret between pocket edge-1 and edge, in the rotor frame.
		var a := (float(edge) - 0.5) * sector - TEXTURE_TURN
		var d := dir_of(a)
		var s := clampf(Vector2(local.x, local.z).dot(Vector2(d.x, d.z)), POCKET_IN, POCKET_OUT)
		var q := d * s + Vector3.UP * clampf(local.y, POCKET_FLOOR, FRET_TOP)
		var off := local - q
		var dist := off.length()
		var reach := BALL_RADIUS + FRET_HALF
		if dist >= reach or dist < 0.000001:
			continue
		var n := (off / dist).rotated(Vector3.UP, rotor)
		_resolve(n, reach - dist, _surface_velocity(pos, true, spin), BOUNCE_FRET, 0.0, 0.0)
		_touch_rotor = true
		local = pos.rotated(Vector3.UP, -rotor)


func _collide_diamonds() -> void:
	var r := Vector2(pos.x, pos.z).length()
	if absf(r - DIAMOND_R) > DIAMOND_HALF + BALL_RADIUS + DIAMOND_BUMP:
		return
	var a := angle_of(pos)
	var k := roundi(a / (PI / 4.0))
	var centre_a := float(k) * PI / 4.0
	var radial := dir_of(centre_a)
	var along := Vector3.UP.cross(radial)
	var mid := radial * DIAMOND_R + Vector3.UP * (surface_height(STATOR, DIAMOND_R) + 0.002)
	var rel := pos - mid
	var t := clampf(rel.dot(along), -DIAMOND_HALF, DIAMOND_HALF)
	var q := mid + along * t
	var off := pos - q
	var dist := off.length()
	var reach := BALL_RADIUS + DIAMOND_BUMP
	if dist >= reach or dist < 0.000001:
		return
	_resolve(off / dist, reach - dist, Vector3.ZERO, BOUNCE_DIAMOND, 0.0, 0.0)


## Push out of the contact, bounce the closing speed, roll against the surface.
func _resolve(n: Vector3, depth: float, surface_vel: Vector3, bounce: float, roll: float,
		grip: float) -> void:
	pos += n * depth
	var rel := vel - surface_vel
	var vn := rel.dot(n)
	if vn >= 0.0:
		return
	var e := bounce if -vn > REST_SPEED else 0.0
	var impulse := -(1.0 + e) * vn
	rel += n * impulse
	var tangent := rel - n * rel.dot(n)
	var speed := tangent.length()
	if speed > 0.0 and (roll > 0.0 or grip > 0.0):
		var drop := minf(speed, roll * impulse + speed * grip * STEP)
		rel -= tangent / speed * drop
	vel = rel + surface_vel


## A rolling ball feels 5/7 of the slope's pull (solid sphere): take back the
## other 2/7 of gravity's along-surface part while touching.
func _roll_factor(g: Vector3) -> void:
	var r := Vector2(pos.x, pos.z).length()
	var on_rotor := r < ROTOR[ROTOR.size() - 1].x
	var line := ROTOR if on_rotor else STATOR
	var slope := 0.0
	for i in range(1, line.size()):
		if r <= line[i].x and line[i].x > line[i - 1].x:
			slope = (line[i].y - line[i - 1].y) / (line[i].x - line[i - 1].x)
			break
	var out := Vector3(pos.x, 0.0, pos.z) / maxf(r, 0.0001)
	var n := (Vector3.UP - out * slope).normalized()
	var along := g - n * g.dot(n)
	vel -= along * (2.0 / 7.0) * STEP


func _check_settle(rotor: float, spin: float) -> void:
	var local := pos.rotated(Vector3.UP, -rotor)
	var r := Vector2(local.x, local.z).length()
	var rel := vel - _surface_velocity(pos, true, spin)
	if _touch_rotor and r > POCKET_IN and r < POCKET_OUT and local.y < FRET_TOP \
			and rel.length() < SETTLE_SPEED:
		_still += STEP
		if _still >= SETTLE_SECONDS:
			_settle(rotor)
	else:
		_still = 0.0


func _settle(rotor: float) -> void:
	settled = true
	rest_local = pos.rotated(Vector3.UP, -rotor)
	pocket = WHEEL[pocket_index(rest_local)]


## Balanced on something (a fret top, the rim): a small push along the
## rotor, the way a real ball gets knocked loose. Physical, never a jump.
func _nudge(_rotor: float) -> void:
	nudges += 1
	var out := Vector3(pos.x, 0.0, pos.z).normalized()
	var along := Vector3.UP.cross(out)
	vel += along * _rng.randf_range(-0.25, 0.25) - out * 0.08 + Vector3.UP * 0.1
