class_name CraftPiece
extends RigidBody3D

## A recipe part (or the finished item) sitting on the bench. Sleeps until
## LMB grabs it; releasing LMB drops it with physics.

const BODY_LAYER := 64
## Layer 11 (CraftFence): the invisible walls and lid round the bench's work
## area ([method CraftSession._ensure_fence]). Only pieces mask it.
const FENCE_LAYER := 1024
const BODY_MASK := 1 | 16 | 64 | FENCE_LAYER
## Top speed of a loose piece (m/s). A drop after a fast mouse sweep carried
## the kinematic follow speed and flung the part off the bench.
const MAX_SPEED := 1.6
const MAX_SPIN := 8.0

var item_id: StringName = &""
var is_output: bool = false
var table: Node

var _box: Vector3 = Vector3(0.12, 0.08, 0.12)
var _visual: Node3D
var _rest_scale := Vector3.ONE
var _pop_tween: Tween
var _fly_tween: Tween
var _fly_start := Vector3.ZERO
var _fly_peak := Vector3.ZERO
var _fly_end := Vector3.ZERO
var _fly_done: Callable
var flying := false


func setup(id: StringName, host: Node, output: bool = false) -> void:
	item_id = id
	table = host
	is_output = output
	name = "CraftPiece_%s" % String(id)
	collision_layer = BODY_LAYER
	collision_mask = BODY_MASK
	mass = 0.45 if not output else 0.7
	can_sleep = true
	continuous_cd = true
	lock_rotation = false
	var mat := PhysicsMaterial.new()
	mat.bounce = 0.08
	mat.friction = 0.9
	physics_material_override = mat
	_build(id)
	freeze = false
	sleeping = true
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO


func grab() -> void:
	freeze = true
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	sleeping = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	collision_layer = 0
	collision_mask = 0
	pop()


func drop() -> void:
	collision_layer = BODY_LAYER
	collision_mask = BODY_MASK
	freeze = false
	sleeping = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	pop()


## Caps speed and spin while awake (a sleeping piece costs nothing).
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if state.linear_velocity.length_squared() > MAX_SPEED * MAX_SPEED:
		state.linear_velocity = state.linear_velocity.limit_length(MAX_SPEED)
	if state.angular_velocity.length_squared() > MAX_SPIN * MAX_SPIN:
		state.angular_velocity = state.angular_velocity.limit_length(MAX_SPIN)


func pop() -> void:
	if _visual == null or not is_instance_valid(_visual):
		return
	if _pop_tween != null and _pop_tween.is_valid():
		_pop_tween.kill()
	_visual.scale = _rest_scale
	_pop_tween = create_tween()
	_pop_tween.tween_property(_visual, ^"scale", _rest_scale * Vector3(1.28, 0.72, 1.28), 0.05)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_pop_tween.tween_property(_visual, ^"scale", _rest_scale * Vector3(0.86, 1.22, 0.86), 0.07)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	_pop_tween.tween_property(_visual, ^"scale", _rest_scale, 0.16)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func fly_into(world: Vector3, done: Callable) -> void:
	flying = true
	freeze = true
	collision_layer = 0
	collision_mask = 0
	if _pop_tween != null and _pop_tween.is_valid():
		_pop_tween.kill()
	if _fly_tween != null and _fly_tween.is_valid():
		_fly_tween.kill()
	pop()
	_fly_start = global_position
	_fly_end = world
	_fly_peak = (_fly_start + _fly_end) * 0.5 + Vector3(0.0, 0.42, 0.0)
	_fly_done = done
	_fly_tween = create_tween()
	_fly_tween.tween_method(_fly_step, 0.0, 1.0, 0.38)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_fly_tween.finished.connect(_fly_finished, CONNECT_ONE_SHOT)


func _fly_step(p: float) -> void:
	var u := 1.0 - p
	global_position = u * u * _fly_start + 2.0 * u * p * _fly_peak + p * p * _fly_end
	scale = Vector3.ONE * (1.0 - p * 0.78)


func _fly_finished() -> void:
	if _fly_done.is_valid():
		_fly_done.call()


func follow(world: Vector3) -> void:
	global_position = world


func extent_y() -> float:
	return _box.y * 0.5


## The part's collision box corners in world space (the pad's focus brackets).
func box_corners() -> PackedVector3Array:
	var out := PackedVector3Array()
	var h := _box * 0.5
	for x: float in [-h.x, h.x]:
		for y: float in [-h.y, h.y]:
			for z: float in [-h.z, h.z]:
				out.append(global_transform * Vector3(x, y, z))
	return out


## Longest side of a part on the bench (bigger models are scaled down).
const MAX_SIDE := 0.22


## The collision box a part of [param id] gets on the bench (table space),
## before it is built: batch layouts pack parts and results by it.
static func box_for(id: StringName) -> Vector3:
	var box := Placeholder.drop_box_size(ItemDB.get_item(id)).max(Vector3(0.08, 0.05, 0.08))
	var longest := maxf(box.x, maxf(box.y, box.z))
	if longest > MAX_SIDE:
		box *= MAX_SIDE / longest
	return box


func _build(id: StringName) -> void:
	var item := ItemDB.get_item(id)
	var visual := Placeholder.drop_visual_for(item)
	if visual == null:
		return
	_box = Placeholder.drop_box_size(item).max(Vector3(0.08, 0.05, 0.08))
	var longest := maxf(_box.x, maxf(_box.y, _box.z))
	if longest > MAX_SIDE:
		var s := MAX_SIDE / longest
		visual.scale = Vector3.ONE * s
		_box *= s
	_visual = visual
	_rest_scale = visual.scale
	add_child(visual)
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box := BoxShape3D.new()
	box.size = _box
	shape.shape = box
	add_child(shape)
