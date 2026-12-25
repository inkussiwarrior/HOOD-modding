class_name VehicleDents
extends RefCounted

## Crash dents and scuffs on one car's body. Cosmetic and local: never
## replicated, never saved, so every machine dents its own copy and a reload,
## a rejoin or a respawn shows the car fixed.
##
## A hit puts one entry (point, push, radius, scuff) in a ring of
## [constant MAX_DENTS] on every body part it reaches; `car_dent.gdshader`
## moves the vertices and draws the scuffs from that list. A part swaps its
## paint material for a dent copy on its first hit and gets it back on
## [method clear], so a clean car costs nothing, and a dented one nothing per
## frame on the CPU. Wheels are never touched; the glasshouse gives less.
##
## Where hits come from: the machine that simulates the car reads the real
## contact ([method body_hit], from [method Vehicle._on_body_hit]) and dents
## both cars of a car crash. A car another peer drives has no contacts here:
## a sudden drop in its streamed speed dents the end it was travelling toward
## ([method pose_synced]).

const SHADER_PATH := "res://shaders/car_dent.gdshader"
## Entries per body part (the shader's array size). The oldest is replaced.
const MAX_DENTS := 8
## Closing speed (m/s) of a hit: under MIN_DV nothing (parking bumps, traffic
## nudges), FULL_DV and over the deepest dent.
const MIN_DV := 3.5
const FULL_DV := 14.0
## At most one dent per car this often.
const COOL_MSEC := 180
## The softest hit (m/s) that plays `car_impact` on the simulating machine
## ([method Vehicle.play_impact]); its volume is full at FULL_DV.
const SOUND_MIN_DV := 1.5
const DEPTH_MIN := 0.07
const DEPTH_MAX := 0.24
const RADIUS_MIN := 0.45
const RADIUS_MAX := 0.95
const SCUFF_MIN := 0.6
## A vertex never moves further than this (m), however many hits pile up.
const CAP := 0.3
## A hit this close to an older dent (share of its radius) deepens that one.
const MERGE := 0.4
## Above this share of the body's height the panels give less (windows, roof).
const BELT := 0.6
## Scuff texel (m) and how far scratches stretch along the car.
const TEXEL := 0.045
const STREAK := 7.0
## A remote car's crash guess: a speed drop of MIN_DV or more between two
## poses at most REMOTE_GAP seconds apart, harder than any braking (m/s^2).
const REMOTE_GAP := 0.25
const REMOTE_DECEL := 45.0
## Camera shake (trauma, [method Vehicle.shake_riders]) at the weakest dent
## and the hardest: a light tap, squared by [HeadMotion]. Nothing under
## [constant MIN_DV].
const SHAKE_MIN := 0.45
const SHAKE_MAX := 0.85

static var _shader: Shader
static var _warm_look: ShaderMaterial


## One dented body part: its ring of dents in the mesh's own space and the
## dent materials on its surfaces.
class Part:
	var mesh: MeshInstance3D
	var box: AABB
	var at := PackedVector4Array()
	var push := PackedVector4Array()
	var count := 0
	var next := 0
	## Surface index -> our material on it / the override it replaced.
	var looks: Dictionary = {}
	var olds: Dictionary = {}


var _car: Vehicle
var _parts: Array[Part] = []
var _bound := false
## The body shell in the car's space.
var _box := AABB()
var _cool_msec := 0
var _debris_msec := 0
var _seen_speed := 0.0
var _seen_stamp := 0.0
var _seen_pos := Vector3.ZERO
var _seen_dir := Vector3.ZERO


func _init(car: Vehicle) -> void:
	_car = car


## [param car]'s dents, made on first use.
static func of(car: Vehicle) -> VehicleDents:
	if car._dents == null:
		car._dents = VehicleDents.new(car)
	return car._dents


## A box drawn with the dent look, for the load's compile-ahead
## ([method BuildController.warm_ghost_looks]): the first crash of a session
## otherwise compiled its pipelines in that frame (52 ms on the dev PC).
static func warm_instance() -> MeshInstance3D:
	if _warm_look == null:
		_warm_look = ShaderMaterial.new()
		_warm_look.shader = _dent_shader()
		_warm_look.set_shader_parameter(&"dent_count", 1)
	var box := MeshInstance3D.new()
	box.name = "CarDentWarm"
	box.mesh = BoxMesh.new()
	box.material_override = _warm_look
	return box


static func _dent_shader() -> Shader:
	if _shader == null:
		_shader = load(SHADER_PATH) as Shader
	return _shader


## The simulating machine: [param car] just touched [param body]. Dents the
## car at the contact when the two closed in fast enough, and the other car
## of a car crash from the same contact.
static func body_hit(car: Vehicle, body: Node) -> void:
	var state := PhysicsServer3D.body_get_direct_state(car.get_rid())
	if state == null:
		return
	var sum := Vector3.ZERO
	var at := Vector3.ZERO
	var total := 0.0
	for i in state.get_contact_count():
		if state.get_contact_collider_object(i) != body:
			continue
		# Floor, kerbs and landings are not crashes.
		if absf(state.get_contact_local_normal(i).y) >= Vehicle.FLOOR_HIT_NORMAL_Y:
			continue
		var impulse := state.get_contact_impulse(i)
		impulse.y = 0.0
		var size := impulse.length()
		sum += impulse
		at += state.get_contact_local_position(i) * size
		total += size
	var force := sum.length()
	if total <= 0.0 or force <= 0.0:
		return
	at /= total
	var dir := sum / force
	# How fast the two closed in: the car's own speed change, plus the other
	# car's when that one gave way too (a wall takes it all).
	var other := car._vehicle_from(body)
	var dv := force / maxf(car.mass, 1.0)
	if other != null:
		dv += force / maxf(other.mass, 1.0)
	# One crash clip for the contact, also for a hit too soft to dent; the
	# other car of a car crash stays quiet (it is the same crash).
	if dv >= SOUND_MIN_DV:
		car.play_impact(at, sound_strength(dv))
		if other != null:
			other.mute_impact()
	if dv < MIN_DV:
		return
	of(car).strike(at, dir, dv)
	if other != null:
		of(other).strike(at, -dir, dv)


## 0..1 for the crash clip of a hit that changed a car's speed by [param dv].
static func sound_strength(dv: float) -> float:
	return clampf((dv - SOUND_MIN_DV) / (FULL_DV - SOUND_MIN_DV), 0.0, 1.0)


## True when this car may throw one more debris burst now (at most one per
## [constant CrashDebris.COOL_MSEC]); takes the slot. Shared by crashes and
## the things the car knocks over ([KnockableFence]).
func take_debris_slot() -> bool:
	var now := Time.get_ticks_msec()
	if now < _debris_msec:
		return false
	_debris_msec = now + CrashDebris.COOL_MSEC
	return true


## A car another peer drives: one more streamed pose arrived. A crash shows
## as a speed drop no brake can make.
static func pose_synced(car: Vehicle) -> void:
	var dents := of(car)
	var stamp := float(car.net_stamp) / float(Engine.physics_ticks_per_second)
	var dt := stamp - dents._seen_stamp
	var step := car.net_position - dents._seen_pos
	step.y = 0.0
	var drop := dents._seen_speed - car.net_speed
	var moved := step.length()
	if dt > 0.0 and dt <= REMOTE_GAP and drop >= MIN_DV and drop >= REMOTE_DECEL * dt \
			and moved <= dents._seen_speed * dt + 2.0:
		dents._strike_ahead(dents._seen_dir, drop)
	if moved > 0.02:
		dents._seen_dir = step / moved
	dents._seen_speed = car.net_speed
	dents._seen_stamp = stamp
	dents._seen_pos = car.net_position


## A hit at [param at] pushing the body along [param dir] (both world space)
## that changed the car's speed by [param dv] m/s. False when it left no dent
## (too soft, too soon after the last one, no body part in reach).
func strike(at: Vector3, dir: Vector3, dv: float) -> bool:
	if dv < MIN_DV or not at.is_finite() or not dir.is_finite() or dir.length_squared() < 0.0001:
		return false
	if not is_instance_valid(_car) or not _car.is_inside_tree():
		return false
	var now := Time.get_ticks_msec()
	if now < _cool_msec:
		return false
	_cool_msec = now + COOL_MSEC
	var t := clampf((dv - MIN_DV) / (FULL_DV - MIN_DV), 0.0, 1.0)
	# The crash clip (a no-op when [method body_hit] just played it for this
	# contact: this is the one a car another peer drives gets here).
	_car.play_impact(at, sound_strength(dv))
	# Bits of the car fly off at the same hit (local juice, [CrashDebris]).
	if take_debris_slot():
		CrashDebris.burst(_car, at, dir, t)
	# The local player riding the car feels it (driver, passengers at half).
	_car.shake_riders(lerpf(SHAKE_MIN, SHAKE_MAX, t))
	_bind_parts()
	var shove := dir.normalized() * lerpf(DEPTH_MIN, DEPTH_MAX, t)
	var radius := lerpf(RADIUS_MIN, RADIUS_MAX, t)
	var scuff := lerpf(SCUFF_MIN, 1.0, t)
	var left := false
	for part: Part in _parts:
		if _dent_part(part, at, shove, radius, scuff):
			left = true
	return left


## Back to the clean body: every part gets its paint material back.
func clear() -> void:
	for part: Part in _parts:
		_undress(part)
		part.count = 0
		part.next = 0
	_cool_msec = 0
	_debris_msec = 0
	_seen_stamp = 0.0
	_seen_speed = 0.0
	_seen_dir = Vector3.ZERO


## True while any body part carries a dent.
func is_dented() -> bool:
	for part: Part in _parts:
		if part.count > 0:
			return true
	return false


## Before [param mesh] is repainted: its paint material goes back on, so the
## repaint copies that and not a per-car dent material.
func release(mesh: MeshInstance3D) -> void:
	for part: Part in _parts:
		if part.mesh == mesh:
			_undress(part)


## After the repaint: the dents go onto the new paint.
func rebind(mesh: MeshInstance3D) -> void:
	for part: Part in _parts:
		if part.mesh == mesh and part.count > 0 and _dress(part):
			_flush(part)


## How far (m) the dents move a body vertex resting at world point
## [param at]: the shader's sum without its per-vertex crumple and window
## easing. For checks and tuning.
func depth_at(at: Vector3) -> float:
	var deepest := 0.0
	for part: Part in _parts:
		if part.count == 0 or not is_instance_valid(part.mesh):
			continue
		var scale := maxf(part.mesh.global_basis.get_scale().x, 0.0001)
		var point := part.mesh.global_transform.affine_inverse() * at
		var moved := Vector3.ZERO
		for i in part.count:
			var rel := point - _xyz(part.at[i])
			var t2 := rel.length_squared() / (part.at[i].w * part.at[i].w)
			if t2 < 1.0:
				moved += _xyz(part.push[i]) * (1.0 - t2) * (1.0 - t2)
		deepest = maxf(deepest, minf(moved.length(), CAP / scale) * scale)
	return deepest


# --------------------------------------------------------------------------

## The crash guess of a remote car: the end it was travelling toward
## ([param travel], world space) caves in.
func _strike_ahead(travel: Vector3, dv: float) -> void:
	if travel.length_squared() < 0.0001 or not is_instance_valid(_car) or not _car.is_inside_tree():
		return
	_bind_parts()
	if _box.size.x <= 0.0 or _box.size.z <= 0.0:
		return
	var dir := _car.global_basis.orthonormalized().inverse() * travel
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		return
	dir = dir.normalized()
	var half := _box.size * 0.5
	var reach := minf(half.x / maxf(absf(dir.x), 0.001), half.z / maxf(absf(dir.z), 0.001))
	var point := _box.get_center() + dir * reach
	point.y = _box.position.y + _box.size.y * 0.4
	strike(_car.global_transform * point, -travel.normalized(), dv)


## Body parts: every mesh of the model but the wheels. Hidden ones (unfitted
## mods) are skipped per hit, so a part fitted later can still dent.
func _bind_parts() -> void:
	if _bound:
		return
	_bound = true
	var model := _car._model
	if model == null:
		return
	var to_car := _car.global_transform.affine_inverse()
	var biggest := 0.0
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null or str(mesh.name).to_lower().begins_with("wheel"):
			continue
		var part := Part.new()
		part.mesh = mesh
		part.box = mesh.get_aabb()
		part.at.resize(MAX_DENTS)
		part.push.resize(MAX_DENTS)
		_parts.append(part)
		if not mesh.visible:
			continue
		var box := (to_car * mesh.global_transform) * part.box
		if box.get_volume() > biggest:
			biggest = box.get_volume()
			_box = box


func _dent_part(part: Part, at: Vector3, shove: Vector3, radius: float, scuff: float) -> bool:
	var mesh := part.mesh
	if not is_instance_valid(mesh) or not mesh.visible or not mesh.is_inside_tree():
		return false
	var inv := mesh.global_transform.affine_inverse()
	var scale := maxf(mesh.global_basis.get_scale().x, 0.0001)
	var point := inv * at
	var reach := radius / scale
	if point.distance_to(point.clamp(part.box.position, part.box.end)) >= reach:
		return false
	if not _dress(part):
		return false
	var push := inv.basis * shove
	var deepest := DEPTH_MAX * 1.2 / scale
	var slot := -1
	for i in part.count:
		if _xyz(part.at[i]).distance_to(point) < part.at[i].w * MERGE:
			slot = i
			break
	if slot >= 0:
		var deeper := (_xyz(part.push[slot]) + push * 0.6).limit_length(deepest)
		part.push[slot] = Vector4(deeper.x, deeper.y, deeper.z, minf(part.push[slot].w + scuff * 0.3, 1.0))
		part.at[slot].w = maxf(part.at[slot].w, reach)
	else:
		slot = part.next
		part.next = (part.next + 1) % MAX_DENTS
		part.count = mini(part.count + 1, MAX_DENTS)
		part.at[slot] = Vector4(point.x, point.y, point.z, reach)
		part.push[slot] = Vector4(push.x, push.y, push.z, scuff)
	_flush(part)
	return true


## Puts a dent material on every surface of [param part] that can take one
## (a plain opaque paint material). False when none can.
func _dress(part: Part) -> bool:
	var mesh := part.mesh
	if mesh.material_override != null:
		return false
	for i in mesh.mesh.get_surface_count():
		var old := mesh.get_surface_override_material(i)
		var now: Material = old if old != null else mesh.mesh.surface_get_material(i)
		if part.looks.get(i) == now and now != null:
			continue
		var look := _look_from(now)
		if look == null:
			part.looks.erase(i)
			continue
		if look != now:
			part.olds[i] = old
			mesh.set_surface_override_material(i, look)
		else:
			# Someone's copy of ours (a burnt shell): it stays on for good.
			part.olds.erase(i)
		part.looks[i] = look
		_fit(look, mesh)
	return not part.looks.is_empty()


## The paint materials go back on (where nothing else replaced ours since).
func _undress(part: Part) -> void:
	if is_instance_valid(part.mesh):
		for i: int in part.looks:
			if part.olds.has(i) and part.mesh.get_surface_override_material(i) == part.looks[i]:
				part.mesh.set_surface_override_material(i, part.olds[i])
	part.looks.clear()
	part.olds.clear()


## A dent material that looks like [param paint]; a dent material some other
## code copied (the burnt shell of a wreck) is taken over as it is. Null for
## anything that is not plain opaque paint (glass, glow strips, other shaders).
func _look_from(paint: Material) -> ShaderMaterial:
	var shaded := paint as ShaderMaterial
	if shaded != null:
		return shaded if shaded.shader == _dent_shader() else null
	var std := paint as StandardMaterial3D
	if std == null or std.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
			or std.shading_mode != BaseMaterial3D.SHADING_MODE_PER_PIXEL:
		return null
	var look := ShaderMaterial.new()
	look.shader = _dent_shader()
	look.set_shader_parameter(&"albedo_color", std.albedo_color)
	look.set_shader_parameter(&"albedo_texture", std.albedo_texture)
	look.set_shader_parameter(&"roughness", std.roughness)
	look.set_shader_parameter(&"metallic", std.metallic)
	look.set_shader_parameter(&"specular", std.metallic_specular)
	return look


## The per-mesh constants: the cap and texel in the mesh's own units, where
## the beltline is and which way the car's length runs.
func _fit(look: ShaderMaterial, mesh: MeshInstance3D) -> void:
	var to_car := _car.global_transform.affine_inverse() * mesh.global_transform
	var scale := maxf(to_car.basis.get_scale().x, 0.0001)
	var up := to_car.basis.transposed().y
	var belt := _box.position.y + _box.size.y * BELT
	look.set_shader_parameter(&"dent_belt", Vector4(up.x, up.y, up.z, to_car.origin.y - belt))
	look.set_shader_parameter(&"dent_cap", CAP / scale)
	var along := (to_car.basis.inverse() * Vector3.BACK).abs()
	along = along / maxf(along.length(), 0.0001)
	var cell := Vector3.ONE * (TEXEL / scale)
	look.set_shader_parameter(&"scuff_cell", cell)
	look.set_shader_parameter(&"scuff_streak", cell * (Vector3.ONE + along * (STREAK - 1.0)))


func _flush(part: Part) -> void:
	for i: int in part.looks:
		var look := part.looks[i] as ShaderMaterial
		look.set_shader_parameter(&"dent_at", part.at)
		look.set_shader_parameter(&"dent_push", part.push)
		look.set_shader_parameter(&"dent_count", part.count)


static func _xyz(v: Vector4) -> Vector3:
	return Vector3(v.x, v.y, v.z)
