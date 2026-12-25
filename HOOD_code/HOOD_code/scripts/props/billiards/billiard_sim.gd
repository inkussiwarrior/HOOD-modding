class_name BilliardSim
extends RefCounted

## Planar pool physics for one table, in table-local metres (X long axis,
## Y here is the table Z). No engine bodies: every peer steps the same
## fixed substeps, so the server only sends the shot plus a few corrections.
##
## Each ball keeps a linear velocity and a "roll" velocity (what its spin
## would carry it at if it were rolling). While they differ the ball slides
## and cloth friction pulls them together, which is what makes stun, follow
## and draw shots work without special cases.

const BALLS := 16
const CUE := 0
const DT := 1.0 / 240.0
const MAX_STEPS_PER_TICK := 12
const BALL_RADIUS := 0.034
const GRAVITY := 9.8
const SLIDE_MU := 0.2
const ROLL_DECEL := 0.17
const SIDE_DECAY := 0.9
const SIDE_CUSHION_KICK := 0.32
const BALL_RESTITUTION := 0.94
const CUSHION_RESTITUTION := 0.74
const REST_SPEED := 0.006
const MAX_SPEED := 6.0

## Geometry measured from BilliardTable.glb at model scale 1. Cushion noses,
## jaw faces and pocket cups; mirrored into all four quadrants.
const MODEL_PLAY_HALF := Vector2(1.81, 1.00)
const MODEL_CLOTH_Y := 1.281
const MODEL_RAIL_TOP_Y := 1.332
const MODEL_OUTER_HALF := Vector2(1.99, 1.184)
const MODEL_LONG_RAIL := [Vector2(0.09, 1.00), Vector2(1.68, 1.00)]
const MODEL_CORNER_JAW_LONG := [Vector2(1.68, 1.00), Vector2(1.77, 1.09)]
const MODEL_CORNER_JAW_SHORT := [Vector2(1.81, 0.87), Vector2(1.90, 0.96)]
const MODEL_SIDE_JAW := [Vector2(0.09, 1.00), Vector2(0.07, 1.12)]
const MODEL_CORNER_POCKET := Vector2(1.805, 1.0)
const MODEL_CORNER_POCKET_RADIUS := 0.085
const MODEL_SIDE_POCKET := Vector2(0.0, 1.08)
const MODEL_SIDE_POCKET_RADIUS := 0.078

enum Event { BALL_HIT, CUSHION_HIT, POCKET }

var scale := 1.0
var half_play := Vector2.ZERO
var cloth_y := 0.0
var rail_top_y := 0.0
var outer_half := Vector2.ZERO
var pockets := PackedVector2Array()
var pocket_radius := PackedFloat32Array()

var pos := PackedVector2Array()
var vel := PackedVector2Array()
var roll := PackedVector2Array()
var side := PackedFloat32Array()
## Bit per ball. Set = in a pocket, out of play.
var pocketed := 0
var pocket_of := PackedInt32Array()
var moving := false
var tick := 0
## Filled while [member record_events] is on. Entries: [Event, ball, strength, extra].
var events: Array = []
var record_events := true

var _seg_a := PackedVector2Array()
var _seg_b := PackedVector2Array()
var _awake := PackedByteArray()
var _acc := 0.0


func _init(table_scale: float = 1.0) -> void:
	setup(table_scale)


func setup(table_scale: float) -> void:
	scale = table_scale
	half_play = MODEL_PLAY_HALF * scale
	cloth_y = MODEL_CLOTH_Y * scale
	rail_top_y = MODEL_RAIL_TOP_Y * scale
	outer_half = MODEL_OUTER_HALF * scale
	_build_cushions()
	_build_pockets()
	pos.resize(BALLS)
	vel.resize(BALLS)
	roll.resize(BALLS)
	side.resize(BALLS)
	pocket_of.resize(BALLS)
	_awake.resize(BALLS)
	rack(default_order())


func _build_cushions() -> void:
	_seg_a.clear()
	_seg_b.clear()
	for sx: float in [1.0, -1.0]:
		for sz: float in [1.0, -1.0]:
			var m := Vector2(sx, sz) * scale
			for seg: Array in [MODEL_LONG_RAIL, MODEL_CORNER_JAW_LONG,
					MODEL_CORNER_JAW_SHORT, MODEL_SIDE_JAW]:
				_seg_a.append((seg[0] as Vector2) * m)
				_seg_b.append((seg[1] as Vector2) * m)
		_seg_a.append(Vector2(MODEL_PLAY_HALF.x * sx, -0.87) * scale)
		_seg_b.append(Vector2(MODEL_PLAY_HALF.x * sx, 0.87) * scale)


func _build_pockets() -> void:
	pockets.clear()
	pocket_radius.clear()
	for sz: float in [-1.0, 1.0]:
		for sx: float in [-1.0, 1.0]:
			pockets.append(MODEL_CORNER_POCKET * Vector2(sx, sz) * scale)
			pocket_radius.append(MODEL_CORNER_POCKET_RADIUS * scale)
		pockets.append(MODEL_SIDE_POCKET * Vector2(1.0, sz) * scale)
		pocket_radius.append(MODEL_SIDE_POCKET_RADIUS * scale)


# --------------------------------------------------------------------------
# Layout
# --------------------------------------------------------------------------

## Numbers in rack order: apex first, then each row left to right.
static func default_order() -> PackedInt32Array:
	return PackedInt32Array([1, 9, 2, 10, 8, 3, 11, 7, 14, 4, 5, 13, 15, 6, 12])


## 8 in the middle, 1 on the apex, one solid and one stripe in the back corners.
static func random_order(rng: RandomNumberGenerator) -> PackedInt32Array:
	var solids: Array[int] = [2, 3, 4, 5, 6, 7]
	var stripes: Array[int] = [9, 10, 11, 12, 13, 14, 15]
	_shuffle(solids, rng)
	_shuffle(stripes, rng)
	var corner_solid := solids.pop_back() as int
	var corner_stripe := stripes.pop_back() as int
	var rest: Array[int] = []
	rest.append_array(solids)
	rest.append_array(stripes)
	_shuffle(rest, rng)
	var order := PackedInt32Array()
	order.resize(15)
	order[0] = 1
	order[4] = 8
	var left_back := rng.randi() % 2 == 0
	order[10] = corner_solid if left_back else corner_stripe
	order[14] = corner_stripe if left_back else corner_solid
	var k := 0
	for i in 15:
		if i == 0 or i == 4 or i == 10 or i == 14:
			continue
		order[i] = rest[k]
		k += 1
	return order


static func _shuffle(list: Array[int], rng: RandomNumberGenerator) -> void:
	for i in range(list.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := list[i]
		list[i] = list[j]
		list[j] = tmp


func rack(order: PackedInt32Array) -> void:
	var gap := 1.0005
	var dx := BALL_RADIUS * sqrt(3.0) * gap
	var dz := BALL_RADIUS * 2.0 * gap
	var apex := foot_spot()
	var slot := 0
	for row in 5:
		for k in row + 1:
			var number := order[slot] if slot < order.size() else slot + 1
			pos[number] = apex + Vector2(dx * row, (float(k) - float(row) * 0.5) * dz)
			slot += 1
	pos[CUE] = head_spot()
	for i in BALLS:
		vel[i] = Vector2.ZERO
		roll[i] = Vector2.ZERO
		side[i] = 0.0
		pocket_of[i] = -1
		_awake[i] = 0
	pocketed = 0
	moving = false
	tick = 0
	_acc = 0.0
	events.clear()


func foot_spot() -> Vector2:
	return Vector2(half_play.x * 0.5, 0.0)


func head_spot() -> Vector2:
	return Vector2(-half_play.x * 0.5, 0.0)


## Closest clear spot to [param want] for respotting a ball.
func free_spot(want: Vector2, ball: int) -> Vector2:
	var step := BALL_RADIUS * 2.2
	for ring in 24:
		for sign_z: float in [1.0, -1.0]:
			for dx_steps in range(0, ring + 1):
				var p := want + Vector2(-float(dx_steps) * step, sign_z * float(ring - dx_steps) * step)
				if _spot_clear(p, ball):
					return p
	return want


func _spot_clear(p: Vector2, ball: int) -> bool:
	var limit := half_play - Vector2.ONE * (BALL_RADIUS * 1.2)
	if absf(p.x) > limit.x or absf(p.y) > limit.y:
		return false
	var min_d := BALL_RADIUS * 2.05
	for j in BALLS:
		if j == ball or is_pocketed(j):
			continue
		if pos[j].distance_squared_to(p) < min_d * min_d:
			return false
	return true


func is_pocketed(ball: int) -> bool:
	return (pocketed >> ball) & 1 == 1


func object_balls_left() -> int:
	var n := 0
	for i in range(1, BALLS):
		if not is_pocketed(i):
			n += 1
	return n


func respot(ball: int, at: Vector2) -> void:
	pocketed &= ~(1 << ball)
	pocket_of[ball] = -1
	pos[ball] = free_spot(at, ball)
	vel[ball] = Vector2.ZERO
	roll[ball] = Vector2.ZERO
	side[ball] = 0.0


# --------------------------------------------------------------------------
# Shots and state
# --------------------------------------------------------------------------

## Cue velocity plus tip offset (x: side english, y: follow + / draw −).
static func shot_from(direction: Vector2, speed: float, tip: Vector2) -> Array:
	var dir := direction.normalized()
	var v := dir * clampf(speed, 0.0, MAX_SPEED)
	var t := tip.limit_length(1.0)
	var w := v * (1.25 * t.y)
	var s := t.x * v.length() * 0.55
	return [v, w, s]


func apply_shot(v: Vector2, w: Vector2, s: float) -> void:
	if is_pocketed(CUE):
		return
	vel[CUE] = v.limit_length(MAX_SPEED)
	roll[CUE] = w.limit_length(MAX_SPEED * 1.4)
	side[CUE] = clampf(s, -MAX_SPEED, MAX_SPEED)
	_awake[CUE] = 1
	moving = true
	tick = 0
	_acc = 0.0


func settle() -> void:
	for i in BALLS:
		vel[i] = Vector2.ZERO
		roll[i] = Vector2.ZERO
		side[i] = 0.0
		_awake[i] = 0
	moving = false
	_acc = 0.0


## Adopt a snapshot. Missing velocity arrays mean the balls are at rest.
func load_state(p: PackedVector2Array, pocket_mask: int, v := PackedVector2Array(),
		w := PackedVector2Array(), s := PackedFloat32Array(), at_tick: int = 0) -> void:
	if p.size() != BALLS:
		return
	pos = p.duplicate()
	var was := pocketed
	pocketed = pocket_mask
	for i in BALLS:
		if not is_pocketed(i):
			pocket_of[i] = -1
		elif (was >> i) & 1 == 0 and pocket_of[i] < 0:
			pocket_of[i] = nearest_pocket(pos[i])
	var live := v.size() == BALLS and w.size() == BALLS and s.size() == BALLS
	moving = false
	for i in BALLS:
		vel[i] = v[i] if live else Vector2.ZERO
		roll[i] = w[i] if live else Vector2.ZERO
		side[i] = s[i] if live else 0.0
		var awake := live and not is_pocketed(i) and _is_active(i)
		_awake[i] = 1 if awake else 0
		moving = moving or awake
	tick = at_tick


func nearest_pocket(p: Vector2) -> int:
	var best := 0
	var best_d := INF
	for k in pockets.size():
		var d := p.distance_squared_to(pockets[k])
		if d < best_d:
			best_d = d
			best = k
	return best


# --------------------------------------------------------------------------
# Stepping
# --------------------------------------------------------------------------

## Runs whole substeps for [param delta] seconds. Returns steps taken.
func advance(delta: float) -> int:
	if not moving:
		_acc = 0.0
		return 0
	_acc += delta
	var n := 0
	while _acc >= DT and n < MAX_STEPS_PER_TICK and moving:
		step()
		_acc -= DT
		n += 1
	if n >= MAX_STEPS_PER_TICK:
		_acc = 0.0
	return n


func step() -> void:
	for i in BALLS:
		if _awake[i] == 0 or is_pocketed(i):
			continue
		_integrate(i)
	for i in BALLS:
		if is_pocketed(i):
			continue
		for j in range(i + 1, BALLS):
			if is_pocketed(j):
				continue
			if _awake[i] == 0 and _awake[j] == 0:
				continue
			_collide_balls(i, j)
	var edge := half_play - Vector2.ONE * (BALL_RADIUS + 0.012)
	for i in BALLS:
		if _awake[i] == 0 or is_pocketed(i):
			continue
		var p := pos[i]
		if absf(p.x) > edge.x or absf(p.y) > edge.y:
			_collide_cushions(i)
			_check_pockets(i)
	moving = false
	for i in BALLS:
		if _awake[i] == 0:
			continue
		if is_pocketed(i) or not _is_active(i):
			vel[i] = Vector2.ZERO
			roll[i] = Vector2.ZERO
			side[i] = 0.0
			_awake[i] = 0
			continue
		moving = true
	tick += 1


func _is_active(i: int) -> bool:
	var v := vel[i]
	if v.length_squared() > REST_SPEED * REST_SPEED:
		return true
	var slip := v - roll[i]
	return slip.length_squared() > REST_SPEED * REST_SPEED


func _integrate(i: int) -> void:
	var v := vel[i]
	var w := roll[i]
	var slip := v - w
	var slip_len := slip.length()
	if slip_len > 0.0005:
		var f := SLIDE_MU * GRAVITY * DT
		if f * 3.5 >= slip_len:
			v -= slip / 3.5
			w = v
		else:
			var dir := slip / slip_len
			v -= dir * f
			w += dir * (f * 2.5)
	else:
		var speed := v.length()
		var dec := ROLL_DECEL * DT
		if speed <= dec:
			v = Vector2.ZERO
		else:
			v -= v * (dec / speed)
		w = v
	vel[i] = v
	roll[i] = w
	side[i] *= 1.0 - SIDE_DECAY * DT
	pos[i] = pos[i] + v * DT


func _collide_balls(i: int, j: int) -> void:
	var d := pos[j] - pos[i]
	var min_d := BALL_RADIUS * 2.0
	var dist2 := d.length_squared()
	if dist2 >= min_d * min_d or dist2 < 1e-12:
		return
	var dist := sqrt(dist2)
	var n := d / dist
	var push := n * ((min_d - dist) * 0.5)
	pos[i] = pos[i] - push
	pos[j] = pos[j] + push
	var approach := (vel[i] - vel[j]).dot(n)
	if approach <= 0.0:
		return
	var impulse := n * (approach * (1.0 + BALL_RESTITUTION) * 0.5)
	vel[i] = vel[i] - impulse
	vel[j] = vel[j] + impulse
	_awake[i] = 1
	_awake[j] = 1
	if record_events:
		events.append([Event.BALL_HIT, i, approach, j])


func _collide_cushions(i: int) -> void:
	var r2 := BALL_RADIUS * BALL_RADIUS
	for k in _seg_a.size():
		var p := pos[i]
		var a := _seg_a[k]
		var ab := _seg_b[k] - a
		var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		var c := a + ab * t
		var off := p - c
		var d2 := off.length_squared()
		if d2 >= r2 or d2 < 1e-12:
			continue
		var d := sqrt(d2)
		var n := off / d
		pos[i] = c + n * BALL_RADIUS
		var vn := vel[i].dot(n)
		if vn >= 0.0:
			continue
		vel[i] = vel[i] - n * (vn * (1.0 + CUSHION_RESTITUTION))
		var wn := roll[i].dot(n)
		if wn < 0.0:
			roll[i] = roll[i] - n * (wn * (1.0 + CUSHION_RESTITUTION))
		var s := side[i]
		if absf(s) > 0.001:
			var kick := Vector2(n.y, -n.x) * (s * SIDE_CUSHION_KICK)
			vel[i] = vel[i] + kick
			roll[i] = roll[i] + kick
			side[i] = s * 0.55
		if record_events:
			events.append([Event.CUSHION_HIT, i, -vn, k])


func _check_pockets(i: int) -> void:
	var p := pos[i]
	for k in pockets.size():
		var r := pocket_radius[k]
		if p.distance_squared_to(pockets[k]) < r * r:
			_sink(i, k)
			return
	var limit := half_play + Vector2.ONE * 0.06
	if absf(p.x) > limit.x or absf(p.y) > limit.y:
		_sink(i, nearest_pocket(p))


func _sink(i: int, pocket: int) -> void:
	pocketed |= 1 << i
	pocket_of[i] = pocket
	var speed := vel[i].length()
	vel[i] = Vector2.ZERO
	roll[i] = Vector2.ZERO
	side[i] = 0.0
	if record_events:
		events.append([Event.POCKET, i, speed, pocket])


# --------------------------------------------------------------------------
# Aim helper (local guide line)
# --------------------------------------------------------------------------

## First thing the cue ball meets travelling along [param dir].
## Returns {"t": distance, "ball": index or -1, "normal": Vector2}.
func trace_cue(dir: Vector2) -> Dictionary:
	var origin := pos[CUE]
	var d := dir.normalized()
	var best_t := INF
	var best_ball := -1
	var two_r := BALL_RADIUS * 2.0
	for j in range(1, BALLS):
		if is_pocketed(j):
			continue
		var oc := origin - pos[j]
		var b := oc.dot(d)
		var c := oc.length_squared() - two_r * two_r
		var disc := b * b - c
		if disc < 0.0:
			continue
		var t := -b - sqrt(disc)
		if t > 0.0 and t < best_t:
			best_t = t
			best_ball = j
	var wall := half_play - Vector2.ONE * BALL_RADIUS
	var wall_t := INF
	var wall_n := Vector2.ZERO
	if absf(d.x) > 1e-5:
		var tx := ((wall.x if d.x > 0.0 else -wall.x) - origin.x) / d.x
		if tx < wall_t:
			wall_t = tx
			wall_n = Vector2(-signf(d.x), 0.0)
	if absf(d.y) > 1e-5:
		var tz := ((wall.y if d.y > 0.0 else -wall.y) - origin.y) / d.y
		if tz < wall_t:
			wall_t = tz
			wall_n = Vector2(0.0, -signf(d.y))
	if best_ball >= 0 and best_t <= wall_t:
		return {"t": best_t, "ball": best_ball, "normal": Vector2.ZERO}
	return {"t": maxf(wall_t, 0.0), "ball": -1, "normal": wall_n}
