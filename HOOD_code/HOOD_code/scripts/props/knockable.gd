class_name Knockable
extends StaticBody3D

## A static street thing a player's car knocks over: the shared machinery of
## [StreetLamp] (light poles) and [KnockableFence] (metal fence panels).
## Visual juice only, like gibs and sparks: no RPC, nothing saved. Every peer
## knocks over its own copy, so a fallen piece may land a little differently
## on each screen, and a reload or rejoin shows everything standing.
##
## [b]Who knocks it over[/b]: only cars with a player at the wheel, at
## [constant KNOCK_SPEED] or faster (parking bumps do nothing). AI traffic and
## police keep stopping at it, so traffic cannot clear the city by itself.
## [b]Driver's machine[/b]: the driven car is simulated there. Every physics
## tick, before the step, [method _tick_driver] sweeps that car's box
## [constant LOOKAHEAD_TICKS] ticks along its velocity: a piece in that path
## goes down and its collision is off before the solver ever meets it, so the
## car carries on at [member _through_keep] of its speed with no stuck frame
## (a solved contact stopped the car dead for a tick and pushed it back). The
## contact ([method Vehicle._on_body_hit] -> [method car_hit]) is the fallback
## for a piece the sweep missed. [b]Other machines[/b] only see that car's
## pose stream, which raises no contacts: one shared [Timer] ([method _scan],
## every [constant SCAN_SECONDS]) tests each moving player-driven copy this
## peer does not simulate against the pieces near it.
##
## [b]Falling[/b]: the subclass hides the standing piece and returns a loose
## [RigidBody3D] copy under [member WorldRuntime.local_fx] ([method _go_down];
## layer 0, so nothing walks or drives into it by its own mask; it collides
## with World, PlacedProp and cars). The car that hit it passes through it
## until the two are clear ([method _fallen_near]), so it never stops, lifts
## or shoves the car. The copy has no script: it costs nothing once Jolt puts
## it to sleep.
## [b]Reset[/b]: after [member reset_seconds] the copy is freed and the piece
## stands again, unless a player, NPC or car is in its spot
## ([method spot_clear]); then it tries again every [constant RETRY_SECONDS].
##
## Per-tick cost: a standing piece has no process callback. The ticking parts
## are shared: the scan timer, which stops while no piece is in the tree, and
## [method _tick_driver] on [signal SceneTree.physics_frame], which returns at
## once unless a player-driven car this peer simulates goes that fast. Both
## only look at the pieces in the 16 m cells round such a car.
##
## [b]Where a piece is[/b]: its probe points and grid cell are cached
## ([method _place]) on entering the tree and again whenever its transform
## changes afterwards ([constant NOTIFICATION_TRANSFORM_CHANGED]): a piece
## added first and positioned after (the road builder's lamps) used to keep
## its probes at its parent's origin, so a car crossing that one spot took a
## whole road's lamps down. The sweeps also check a candidate against where
## it stands now, never stretch further than [constant MAX_SWEEP] /
## [constant MAX_AHEAD], and test in the car's flat (yaw only) frame.

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

## Car speed (m/s, about 16 km/h) that knocks a piece over.
const KNOCK_SPEED := 4.5
## Share of its speed the driver's car keeps going through.
const THROUGH_KEEP := 0.95
## The driver's car is swept this many physics ticks ahead along its
## velocity ([method _tick_driver]).
const LOOKAHEAD_TICKS := 2.0
## Remote car copies are tested against the pieces this often (s).
const SCAN_SECONDS := 0.1
const RESET_SECONDS := 60.0
const RETRY_SECONDS := 2.0
## The striking car passes through the falling copy for at least this long
## (s), and on in steps of it while the two still overlap, up to
## [constant CAR_GRACE_MAX].
const CAR_GRACE := 0.8
const CAR_GRACE_MAX := 8.0
const GRACE_CLEARANCE := 0.5
## World, PlacedProp, Vehicle.
const FALLEN_MASK := 1 | 16 | 128
## A piece does not stand back up into a player, an NPC or a car.
const SPOT_MASK := 2 | 4 | 128
const FALLEN_GROUP := &"fallen_pole"
const PLAYER_CAR_GROUP := &"Player_car"
## Side of the lookup cells for the sweeps (m).
const CELL := 16.0
## How far past a car's box (and the piece's own [member _hit_radius]) a
## piece still counts as hit by a remote copy ([method _scan]).
const HIT_SLACK := 0.14
## The same for the driver's own sweep ([method _tick_driver]): a little, so
## a near miss stays a miss.
const DRIVER_SLACK := 0.04
## The widest piece's half width (m): how far past its cell a probe reaches.
const PROBE_REACH := 1.6
## The longest way one sweep stretches a car's box (m): a remote copy that
## moved further between two scans teleported, and a driver's lookahead never
## reaches past [constant MAX_AHEAD] whatever its velocity spikes to.
const MAX_SWEEP := 6.0
const MAX_AHEAD := 3.0
## After such a jump a remote copy knocks nothing for this long (ms): it
## eases into its new place, and the tail of that slide is not a drive.
const JUMP_HOLD_MSEC := 500
## Car speed (m/s) of the hardest knock: debris and shake are full there.
const FULL_SPEED := 20.0
## Camera shake for the riders of the car that knocked a piece over (trauma,
## at [constant KNOCK_SPEED] and at [constant FULL_SPEED]): less than a crash.
const SHAKE := Vector2(0.4, 0.55)

enum Phase { STANDING, FALLING, DOWN }

## Off: this one stays a plain static body (part of a closed perimeter).
@export var knockable := true

## Seconds a knocked-over piece stays down. Smoke lowers it.
var reset_seconds := RESET_SECONDS
var phase := Phase.STANDING

var _shape: CollisionShape3D
var _fallen: RigidBody3D
var _striker: Vehicle
var _timer: Timer
var _knock_msec := 0
var _cell := Vector2i.ZERO
## In the sweep grid ([member _cells]).
var _listed := false
## World points the car sweeps test (one for a pole, a row along a fence).
var _probes := PackedVector3Array()
## Half the piece's thickness at those points (m).
var _hit_radius := 0.0
## Where the piece stands (world; it never moves) and how far from there its
## probes reach (m): the sweeps drop a piece on these before its probes.
var _center := Vector3.ZERO
var _reach := 0.0
## The transform those were taken at ([method _place]), and whether the piece
## is filed in [member _cells] under [member _cell].
var _placed := Transform3D.IDENTITY
var _in_cell := false
var _through_keep := THROUGH_KEEP

## Cell -> Array of Knockable, for the sweeps.
static var _cells := {}
static var _count := 0
static var _watch: Timer
## Car instance id -> its position at the last scan.
static var _last_at := {}
## Car instance id -> msec until which it knocks nothing ([constant JUMP_HOLD_MSEC]).
static var _held := {}


func _enter_tree() -> void:
	_bind()
	if not knockable or _shape == null:
		return
	_count += 1
	_listed = true
	_place()
	_ensure_watch(get_tree())


func _notification(what: int) -> void:
	# Moved after entering the tree (placed by code, or its parent moved).
	if what == NOTIFICATION_TRANSFORM_CHANGED and _listed and is_inside_tree() \
			and not global_transform.is_equal_approx(_placed):
		_place()


## Caches where the piece stands now (probes, centre, reach) and files it in
## that cell of the sweep grid. Only for a listed piece.
func _place() -> void:
	if _in_cell:
		var old: Array = _cells.get(_cell, [])
		old.erase(self)
		if old.is_empty():
			_cells.erase(_cell)
	_placed = global_transform
	_probes = _probe_points()
	_center = _placed.origin
	_reach = 0.0
	for p: Vector3 in _probes:
		_reach = maxf(_reach, Vector2(p.x - _center.x, p.z - _center.z).length())
	_cell = _cell_of(_center)
	var list: Array = _cells.get(_cell, [])
	list.append(self)
	_cells[_cell] = list
	_in_cell = true


func _exit_tree() -> void:
	_unlist()
	if is_instance_valid(_fallen):
		_fallen.queue_free()
	_fallen = null


## The piece's own nodes ([member _shape] at least). Called on entering the
## tree, the children already there.
func _bind() -> void:
	_shape = get_node_or_null(^"Shape") as CollisionShape3D


## World points a car's swept box is tested against.
func _probe_points() -> PackedVector3Array:
	return PackedVector3Array([global_position])


## False keeps this piece standing for good (asked once, on the first hit).
func _can_knock() -> bool:
	return true


## Where the car meets the piece (world).
func _impact_point(_push: Vector3, _car: Vehicle) -> Vector3:
	return global_position


## Hides the standing piece, plays its juice and returns the loose copy.
## [param at] is [method _impact_point], [param car] null without one.
func _go_down(_push: Vector3, _car: Vehicle, _at: Vector3) -> RigidBody3D:
	return null


## Shows the standing piece again.
func _stand() -> void:
	pass


## The loose copy's box in its own space, for [method _fallen_near].
func _fallen_box() -> AABB:
	return AABB(Vector3(-0.5, 0.0, -0.5), Vector3.ONE)


## The shape and transform [method spot_clear] tests.
func _spot_shape() -> Shape3D:
	return _shape.shape


func is_down() -> bool:
	return phase != Phase.STANDING


## The loose copy while the piece is down, else null.
func fallen_body() -> RigidBody3D:
	return _fallen if is_instance_valid(_fallen) else null


## 0..1 for a knock at [param speed] m/s ([constant KNOCK_SPEED] to
## [constant FULL_SPEED]).
static func knock_strength(speed: float) -> float:
	return clampf((speed - KNOCK_SPEED) / (FULL_SPEED - KNOCK_SPEED), 0.0, 1.0)


## Vehicle hook (driver's machine, [method Vehicle._on_body_hit]): true when
## [param body] was a piece this player-driven [param car] knocked over now,
## or a fallen copy (no spark RPC for local juice). False leaves the hit to
## the car's normal handling (slow bumps, AI cars, pieces that stay).
static func car_hit(car: Vehicle, body: Node) -> bool:
	if body is RigidBody3D and body.is_in_group(FALLEN_GROUP):
		return true
	var piece := body as Knockable
	if piece == null or not piece._listed or piece.is_down() or car.net_driver == 0 or car.net_wrecked:
		return false
	# Speed before this tick's contact: the solver has already stopped the car.
	# [method _tick_driver] normally takes the piece down before it gets here.
	var speed := car.net_speed
	if speed < KNOCK_SPEED:
		return false
	var dir := _travel_dir(car, piece.global_position)
	if not piece.knock_over(dir * speed, car):
		return false
	# Through, not stopped dead.
	car.linear_velocity = dir * speed * piece._through_keep + Vector3.UP * car.linear_velocity.y
	return true


## Driver's machine, every physics tick before the step: each player-driven
## car this peer simulates (its own player's), at [constant KNOCK_SPEED] or
## more, takes down the standing pieces in its box swept
## [constant LOOKAHEAD_TICKS] ticks along its velocity. The piece's collision
## is off before the step that would reach it, so the solver never stops the
## car; it keeps [member _through_keep] of its speed.
static func _tick_driver() -> void:
	if _count <= 0 or not is_instance_valid(_watch) or not _watch.is_inside_tree():
		return
	for node: Node in _watch.get_tree().get_nodes_in_group(PLAYER_CAR_GROUP):
		var car := node as Vehicle
		if car == null or car.net_driver == 0 or car.net_wrecked or not car.is_multiplayer_authority():
			continue
		var vel := car.linear_velocity
		vel.y = 0.0
		var speed := vel.length()
		if speed < KNOCK_SPEED:
			continue
		var ahead := (vel * (LOOKAHEAD_TICKS / Engine.physics_ticks_per_second)).limit_length(MAX_AHEAD)
		var hit := _swept(car, -ahead, DRIVER_SLACK)
		if hit.is_empty():
			continue
		var dir := vel / speed
		var keep := 1.0
		for piece: Knockable in hit:
			if piece.knock_over(dir * speed, car):
				keep = minf(keep, piece._through_keep)
		if keep < 1.0:
			car.linear_velocity = dir * speed * keep + Vector3.UP * car.linear_velocity.y


## Knocks the piece over (local only): [param push] is the car's velocity,
## [param car] the car that hit it (null: none). False when it stays up.
func knock_over(push: Vector3, car: Vehicle = null) -> bool:
	if phase != Phase.STANDING or _shape == null or not knockable:
		return false
	if not _can_knock():
		_unlist()
		return false
	phase = Phase.FALLING
	_knock_msec = Time.get_ticks_msec()
	# Contact callbacks run while physics flushes its queries: change the
	# shape once that is over (before the next step).
	_shape.set_deferred(&"disabled", true)
	var hitter := car if car != null and is_instance_valid(car) else null
	_fallen = _go_down(push, hitter, _impact_point(push, hitter))
	if hitter != null:
		if is_instance_valid(_fallen):
			_fallen.add_collision_exception_with(hitter)
			_striker = hitter
		hitter._play_prop_bump(push, global_position)
		hitter.shake_riders(lerpf(SHAKE.x, SHAKE.y, knock_strength(push.length())))
	_wait(CAR_GRACE)
	return true


## True when nothing on [constant SPOT_MASK] stands where the piece goes back.
func spot_clear() -> bool:
	if _shape == null or not is_inside_tree():
		return true
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = _spot_shape()
	params.transform = global_transform * _shape.transform
	params.collision_mask = SPOT_MASK
	return get_world_3d().direct_space_state.intersect_shape(params, 1).is_empty()


## The piece stands again: mesh and collision (and whatever [method _stand]
## brings back).
func stand_up() -> void:
	if is_instance_valid(_fallen):
		_fallen.queue_free()
	_fallen = null
	_striker = null
	if _timer != null:
		_timer.stop()
	if _shape != null:
		_shape.disabled = false
	_stand()
	phase = Phase.STANDING


## A loose body for a fallen copy under [member WorldRuntime.local_fx], at
## this piece's pose: on no layer, in [constant FALLEN_GROUP]. The caller adds
## its shapes and meshes before pushing it.
func _make_fallen(body_name: StringName, mass: float) -> RigidBody3D:
	var world := WorldRuntime.current
	var host: Node = world.local_fx if world != null and world.local_fx != null else get_parent()
	var body := RigidBody3D.new()
	body.name = body_name
	body.add_to_group(FALLEN_GROUP)
	body.collision_layer = 0
	body.collision_mask = FALLEN_MASK
	body.mass = mass
	host.add_child(body)
	body.global_transform = global_transform
	PhysicsUtil.configure_loose_body(body)
	body.reset_physics_interpolation()
	return body


func _unlist() -> void:
	if not _listed:
		return
	_listed = false
	if _in_cell:
		_in_cell = false
		var list: Array = _cells.get(_cell, [])
		list.erase(self)
		if list.is_empty():
			_cells.erase(_cell)
	_count -= 1
	if _count <= 0 and is_instance_valid(_watch) and _watch.is_inside_tree():
		_watch.stop()


func _wait(seconds: float) -> void:
	if _timer == null:
		_timer = Timer.new()
		_timer.name = "ResetTimer"
		_timer.one_shot = true
		_timer.timeout.connect(_on_timer)
		add_child(_timer)
	_timer.start(maxf(seconds, 0.05))


func _on_timer() -> void:
	match phase:
		Phase.FALLING:
			var since := (Time.get_ticks_msec() - _knock_msec) / 1000.0
			var striker := _striker if is_instance_valid(_striker) else null
			if striker != null and is_instance_valid(_fallen) and since < CAR_GRACE_MAX \
					and _fallen_near(striker):
				# Still overlapping the car that hit it: keep passing through.
				_wait(CAR_GRACE)
				return
			if striker != null and is_instance_valid(_fallen):
				_fallen.remove_collision_exception_with(striker)
			_striker = null
			phase = Phase.DOWN
			_wait(reset_seconds - since)
		Phase.DOWN:
			if spot_clear():
				stand_up()
			else:
				_wait(RETRY_SECONDS)


## True while the fallen copy's box and [param car]'s box (grown by
## [constant GRACE_CLEARANCE]) overlap: dropping the pass-through then would
## pop the piece up onto the car.
func _fallen_near(car: Vehicle) -> bool:
	var own_box := _fallen.global_transform * _fallen_box()
	var car_box := car.global_transform * car._exit_body_box()
	return own_box.intersects(car_box.grow(GRACE_CLEARANCE))


## The way [param car] was going when it met a piece at [param at]: along its
## nose, toward the piece (forward into one ahead, reversing into one behind).
static func _travel_dir(car: Vehicle, at: Vector3) -> Vector3:
	var fwd := car._world_forward()
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 1e-6 else Vector3.FORWARD
	return fwd if (at - car.global_position).dot(fwd) >= 0.0 else -fwd


static func _cell_of(at: Vector3) -> Vector2i:
	return Vector2i(floori(at.x / CELL), floori(at.z / CELL))


static func _ensure_watch(tree: SceneTree) -> void:
	if not tree.physics_frame.is_connected(_tick_driver):
		tree.physics_frame.connect(_tick_driver)
	if is_instance_valid(_watch):
		if _watch.is_inside_tree() and _watch.is_stopped():
			_watch.start()
		return
	_watch = Timer.new()
	_watch.name = "StreetLampWatch"
	_watch.wait_time = SCAN_SECONDS
	_watch.process_callback = Timer.TIMER_PROCESS_PHYSICS
	_watch.autostart = true
	_watch.timeout.connect(_scan)
	tree.root.add_child.call_deferred(_watch)


## Other machines: each player-driven car this peer does not simulate, moving
## at [constant KNOCK_SPEED] or more (the driver's synced speed), knocks over
## the standing pieces its box swept over since the last scan. A copy that
## jumped further than [constant MAX_SWEEP] between two scans sweeps nothing
## then, nor for [constant JUMP_HOLD_MSEC] after.
static func _scan() -> void:
	if not is_instance_valid(_watch) or not _watch.is_inside_tree() or _cells.is_empty():
		return
	var cars := _watch.get_tree().get_nodes_in_group(PLAYER_CAR_GROUP)
	if cars.is_empty():
		if not _last_at.is_empty():
			_last_at.clear()
			_held.clear()
		return
	var seen := {}
	var now := Time.get_ticks_msec()
	for node: Node in cars:
		var car := node as Vehicle
		if car == null or car.net_driver == 0 or car.net_wrecked or car.is_multiplayer_authority():
			continue
		var id := car.get_instance_id()
		var at := car.global_position
		var was: Vector3 = _last_at.get(id, at)
		_last_at[id] = at
		seen[id] = true
		var moved := at - was
		moved.y = 0.0
		if moved.length_squared() > MAX_SWEEP * MAX_SWEEP:
			# Teleported (respawn, relocate, a late pose): not a drive.
			_held[id] = now + JUMP_HOLD_MSEC
			continue
		if car.net_speed < KNOCK_SPEED or (not _held.is_empty() and now < int(_held.get(id, 0))):
			continue
		for piece: Knockable in _swept(car, moved, HIT_SLACK):
			var dir := moved.normalized() if moved.length_squared() > 0.0025 \
				else _travel_dir(car, piece.global_position)
			piece.knock_over(dir * car.net_speed, car)
	if _last_at.size() > seen.size():
		for id: int in _last_at.keys():
			if not seen.has(id):
				_last_at.erase(id)
				_held.erase(id)


## Standing pieces with a probe point inside [param car]'s box (grown by
## [param slack] and the piece's [member _hit_radius]), stretched back over
## the [param moved] it covered since the last scan (a negative [param moved]
## stretches it ahead), never by more than [constant MAX_SWEEP]. The test is
## flat: in the car's yaw-only frame, so a pitched or rolled car does not
## reach along its tilted up axis, and a car standing on its nose or tail
## sweeps nothing. A piece that is no longer where its probes were cached is
## re-filed and left for the next sweep.
static func _swept(car: Vehicle, moved: Vector3, slack: float) -> Array[Knockable]:
	var out: Array[Knockable] = []
	var box := car._exit_body_box()
	var nose := car.global_basis.z
	nose.y = 0.0
	if nose.length_squared() < 0.25:
		return out
	nose = nose.normalized()
	var flat := Basis(Vector3.UP.cross(nose), Vector3.UP, nose)
	var to_car := Transform3D(flat, car.global_position).affine_inverse()
	moved.y = 0.0
	moved = moved.limit_length(MAX_SWEEP)
	var back := flat.inverse() * -moved
	var lo := box.position
	var hi := box.end
	lo.x = minf(lo.x, lo.x + back.x)
	hi.x = maxf(hi.x, hi.x + back.x)
	lo.z = minf(lo.z, lo.z + back.z)
	hi.z = maxf(hi.z, hi.z + back.z)
	var at := car.global_position
	var center := _cell_of(at)
	var moved_pieces: Array[Knockable] = []
	var reach := int(ceilf((box.size.length() * 0.5 + moved.length() + slack + PROBE_REACH) / CELL))
	for dx in range(-reach, reach + 1):
		for dz in range(-reach, reach + 1):
			var list: Variant = _cells.get(center + Vector2i(dx, dz))
			if list == null:
				continue
			for piece: Knockable in list:
				var mid := piece._center
				if piece.phase != Phase.STANDING or absf(mid.y - at.y) > 4.0:
					continue
				var pad := slack + piece._hit_radius
				var far := pad + piece._reach
				mid = to_car * mid
				if mid.x < lo.x - far or mid.x > hi.x + far or mid.z < lo.z - far or mid.z > hi.z + far:
					continue
				for p: Vector3 in piece._probes:
					var local := to_car * p
					if local.x >= lo.x - pad and local.x <= hi.x + pad \
							and local.z >= lo.z - pad and local.z <= hi.z + pad:
						if piece.global_position.distance_squared_to(piece._center) > 0.0004:
							moved_pieces.append(piece)
						else:
							out.append(piece)
						break
	# Not while walking the cell lists: re-filing changes them.
	for piece: Knockable in moved_pieces:
		piece._place()
	return out
