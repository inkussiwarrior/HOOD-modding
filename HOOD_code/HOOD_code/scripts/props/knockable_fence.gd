class_name KnockableFence
extends Knockable

## A metal fence panel (the root of every metal piece under
## `city/pieces/UrbanFences/`: `Fence_metalfence_*`,
## `Fence_metal_fence_gate_with_gate` and `Fence_gate`) that a player's car
## knocks flat. Local juice with [StreetLamp]'s rules, all from
## [Knockable]: player-driven cars at [constant Knockable.KNOCK_SPEED] or
## more, the driver's pre-step sweep (the car keeps [constant FENCE_KEEP] of
## its speed, no stall), the scan for cars other peers drive, the pass-through
## and the reset. No RPC, nothing saved. Brick, plaster, stone and wooden
## fences have no script and stay static.
##
## [b]Falling[/b]: the panel's meshes hide and a loose box copy of them under
## [member WorldRuntime.local_fx] ([constant FALLEN_MASS] kg) is thrown on
## along the car's way, tipping over forward. Wire bits and dust fly off at
## the bumper ([method CrashDebris.burst_at], [constant CrashDebris.Look.METAL])
## with the car's sparks, at most once per [constant CrashDebris.COOL_MSEC]
## per car, so a row of panels taken at once is one burst.
##
## [b]No exceptions[/b]: every metal panel on the map knocks, rails round a
## pit or a stairwell included (the user's rule). There is no guard area;
## [member Knockable.knockable] stays on for metal panels (smoke checks it).
##
## A standing panel has no process callback and no nodes of its own beyond
## the scene's mesh and shape.

const FALLEN_MASS := 16.0
## Share of its speed the car keeps through a panel.
const FENCE_KEEP := 0.97
## Share of the car's speed the panel is thrown on with, and its cap (m/s).
const THROW := 0.6
const THROW_MAX := 9.0
const THROW_LIFT := 0.22
## Forward tip (rad/s) at the slowest and the hardest knock.
const TIP := Vector2(2.5, 6.0)
## Where the bumper meets the panel (m above its base).
const KICK_HEIGHT := 0.45
## The loose copy is never thinner than this (m): a paper-thin box tunnels.
const MIN_THICK := 0.12
## Probe points along the panel are at most this far apart (m), under a car's
## width so none slips between two.
const PROBE_STEP := 0.7
const HALF_THICK := 0.04
## A panel going down plays the car's `car_impact` this much quieter (dB),
## through the car's own cooldown: a row of panels taken at once is one clip.
const IMPACT_TRIM_DB := -8.0

## The panel's meshes (every child but the collision shape).
var _looks: Array[Node3D] = []
## The collision shape's box in the panel's space.
var _box := AABB()
## Shape resource -> its box (the scenes share one shape each).
static var _boxes := {}
## Box size -> the BoxShape3D for the loose copy and the spot test.
static var _box_shapes := {}


func _bind() -> void:
	super()
	_looks.clear()
	for child: Node in get_children():
		if child is Node3D and not (child is CollisionShape3D):
			_looks.append(child as Node3D)
	_hit_radius = HALF_THICK
	_through_keep = FENCE_KEEP
	if _shape == null or _shape.shape == null:
		_shape = null
		return
	_box = _shape.transform * _shape_box(_shape.shape)


func _probe_points() -> PackedVector3Array:
	# A row along the panel's long side, at its base.
	var out := PackedVector3Array()
	var along_x := _box.size.x >= _box.size.z
	var length := _box.size.x if along_x else _box.size.z
	var steps := maxi(int(ceilf(length / PROBE_STEP)), 1)
	var mid := _box.get_center()
	var xf := global_transform
	for i in steps + 1:
		var k := (float(i) / steps - 0.5) * length
		out.append(xf * Vector3(mid.x + k if along_x else mid.x, 0.0, mid.z if along_x else mid.z + k))
	return out


func _impact_point(_push: Vector3, car: Vehicle) -> Vector3:
	# The point of the panel's line nearest the car, at bumper height.
	var along_x := _box.size.x >= _box.size.z
	var half := (_box.size.x if along_x else _box.size.z) * 0.5
	var mid := _box.get_center()
	var k := 0.0
	if car != null:
		var local := global_transform.affine_inverse() * car.global_position
		k = clampf((local.x - mid.x) if along_x else (local.z - mid.z), -half, half)
	return global_transform * Vector3(mid.x + k if along_x else mid.x, KICK_HEIGHT, mid.z if along_x else mid.z + k)


func _go_down(push: Vector3, car: Vehicle, at: Vector3) -> RigidBody3D:
	var size := _fallen_size()
	var body := _make_fallen(&"FallenFence", FALLEN_MASS)
	var col := CollisionShape3D.new()
	col.shape = _box_shape(size)
	col.position = _box.get_center()
	body.add_child(col)
	for look: Node3D in _looks:
		var copy := look.duplicate() as Node3D
		body.add_child(copy)
		look.visible = false
	var flat := push
	flat.y = 0.0
	var speed := flat.length()
	var dir := flat / speed if speed > 0.01 else -global_basis.z
	var strength := knock_strength(speed)
	# Thrown on ahead of the bumper and tipped over forward (up x dir turns
	# the top the car's way), with a little yaw so no two land alike.
	body.linear_velocity = dir * minf(speed * THROW, THROW_MAX) * randf_range(0.85, 1.1) \
		+ Vector3.UP * minf(speed * THROW_LIFT, 3.5)
	body.angular_velocity = Vector3.UP.cross(dir) * lerpf(TIP.x, TIP.y, strength) * randf_range(0.8, 1.2) \
		+ Vector3.UP * randf_range(-2.0, 2.0)
	if car != null:
		car.play_impact(at, strength, IMPACT_TRIM_DB)
	# Wire bits and dust: one burst per car per debris cooldown, however many
	# panels it takes at once.
	if car == null:
		CrashDebris.burst_at(self, at, push, strength, CrashDebris.Look.METAL)
	elif VehicleDents.of(car).take_debris_slot():
		CrashDebris.burst_at(self, at, push, strength, CrashDebris.Look.METAL,
			car.linear_velocity if car.is_multiplayer_authority() else push)
		car._play_sparks(at, -dir, speed)
	return body


func _stand() -> void:
	for look: Node3D in _looks:
		if is_instance_valid(look):
			look.visible = true


func _fallen_box() -> AABB:
	return AABB(_box.get_center() - _fallen_size() * 0.5, _fallen_size())


func _spot_shape() -> Shape3D:
	return _box_shape(_box.size)


func _fallen_size() -> Vector3:
	return Vector3(maxf(_box.size.x, MIN_THICK), _box.size.y, maxf(_box.size.z, MIN_THICK))


static func _shape_box(shape: Shape3D) -> AABB:
	var box_shape := shape as BoxShape3D
	if box_shape != null:
		return AABB(box_shape.size * -0.5, box_shape.size)
	if not _boxes.has(shape):
		_boxes[shape] = shape.get_debug_mesh().get_aabb()
	return _boxes[shape]


static func _box_shape(size: Vector3) -> BoxShape3D:
	var made: BoxShape3D = _box_shapes.get(size)
	if made == null:
		made = BoxShape3D.new()
		made.size = size
		_box_shapes[size] = made
	return made
