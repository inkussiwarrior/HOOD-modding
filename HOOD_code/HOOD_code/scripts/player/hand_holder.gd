class_name HandHolder
extends Node3D

## Shows whatever is in the selected quick slot, in the player's hand.
## Handles the swap animation, the idle sway and the "use" swing.
##
## Give an ItemData a [member ItemData.hand_scene] and it is used verbatim;
## otherwise a placeholder mesh is generated.

signal consume_finished

@export var sway_amount: float = 0.012
@export var sway_speed: float = 6.0
@export var equip_drop: float = 0.28
## Hip → sighted, local to the camera. X 0 is screen center.
@export var aim_position: Vector3 = Vector3(0.0, -0.1, -0.44)
@export var aim_rotation_degrees: Vector3 = Vector3(-1.5, 0.0, 0.0)
@export var aim_in_speed: float = 14.0
@export var aim_out_speed: float = 11.0
## Degrees pulled off hip FOV while sighted.
@export var aim_fov_narrow: float = 9.0

@export_group("Smoke")
@export var smoke_raise_seconds: float = 0.7
@export var smoke_hold_seconds: float = 0.85
@export var smoke_lower_seconds: float = 0.55
## How far the stick travels toward the Mouth marker. 1 = all the way.
@export_range(0.0, 1.0, 0.01) var smoke_to_mouth: float = 0.42
## Extra camera-local nudge after that blend. Lower Y = lower on screen.
@export var smoke_hold_offset: Vector3 = Vector3(0.02, -0.08, 0.05)
@export var smoke_hold_rotation_degrees: Vector3 = Vector3(-10.0, 6.0, -4.0)

@export_group("Consume")
## Seconds from the click to the bite: the server eats the unit then
## ([method Player._schedule_consume]) and the model dives ([method play_gulp]).
@export var consume_sip_seconds: float = 0.6

## Where eaten food dives to, local to the camera: just under the bottom
## edge of the screen, centred.
const GULP_POINT := Vector3(0.0, -0.42, -0.42)

const CIGARETTE_SCENE := preload("res://scenes/items/cigarette.tscn")

var current_id: StringName = &""

var _visual: Node3D
var _cigarette: Cigarette
var _smoking := false
var _consuming := false
var _base_position: Vector3
var _base_rotation: Vector3
var _sway_offset: Vector3 = Vector3.ZERO
var _look_delta: Vector2 = Vector2.ZERO
var _busy := false
var _anim: Tween
var _aiming := false
var _aim_t := 0.0


func _ready() -> void:
	_base_position = position
	_base_rotation = rotation


func _process(delta: float) -> void:
	var aim_speed := aim_in_speed if _aiming else aim_out_speed
	_aim_t = move_toward(_aim_t, 1.0 if _aiming else 0.0, aim_speed * delta)
	_apply_aim_fov()
	if _visual == null:
		return
	# Lag the hand behind mouse movement for weight. Sighted = less sway.
	var sway := sway_amount * lerpf(1.0, 0.12, _aim_t)
	var target := Vector3(
		clampf(-_look_delta.x, -1.0, 1.0) * sway,
		clampf(_look_delta.y, -1.0, 1.0) * sway,
		0.0)
	_sway_offset = _sway_offset.lerp(target, 1.0 - exp(-sway_speed * delta))
	_look_delta = _look_delta.lerp(Vector2.ZERO, 1.0 - exp(-10.0 * delta))
	if not _busy:
		var rest_p := _rest_position()
		var rest_r := _rest_rotation()
		position = rest_p + _sway_offset
		rotation = rest_r + Vector3(-_sway_offset.y, _sway_offset.x, 0.0) * 6.0


func set_aiming(on: bool) -> void:
	_aiming = on
	if not on and _aim_t <= 0.0:
		return


func aim_blend() -> float:
	return _aim_t


func _apply_aim_fov() -> void:
	var cam := get_parent() as Camera3D
	if cam == null:
		return
	# A talk's zoom ([ViewFocus]) scales the player's own setting.
	var hip := GameConfig.field_of_view * ViewFocus.fov_scale
	cam.fov = lerpf(hip, maxf(hip - aim_fov_narrow, 48.0), _aim_t)


func _rest_position() -> Vector3:
	return _base_position.lerp(aim_position, _aim_t)


func _rest_rotation() -> Vector3:
	return _base_rotation.lerp(aim_rotation_degrees * PI / 180.0, _aim_t)


func report_look(relative: Vector2) -> void:
	_look_delta += relative * 0.02


## Swaps the held model, with a quick drop-and-raise animation.
## Guns use the FPS viewmodel; pans and pots float as physics props.
func set_item(id: StringName) -> void:
	var item := ItemDB.get_item(id)
	if item != null and (item.is_gun() or item.uses_hand_proxy() or item.shows_ghost_only()):
		id = &""
	if id == current_id:
		return
	current_id = id
	if _visual != null:
		_visual.queue_free()
		_visual = null
	if is_smoking():
		stop_smoke()
	if is_consuming():
		stop_consume()
	item = ItemDB.get_item(id) if id != &"" else null
	# The cigarette pack is held by the first-person arms (their pack socket
	# and smoke clips), not floated here; so are food, drinks and jerry cans
	# ([FpGrips]: the grip's hold loop, the item on a hand socket), and the
	# knife (drawn, held and swung by the arms' knife clips).
	var arms := _arms_view()
	var pack_arms := item != null and item.is_smoke() and arms != null and arms.has_cig_clips()
	var grip_arms := false
	var knife_arms := false
	if arms != null:
		_hook_arms(arms)
		arms.set_cig_held(pack_arms)
		grip_arms = arms.set_grip_item(id)
		knife_arms = arms.set_knife_item(id)
	if item == null or pack_arms or grip_arms or knife_arms:
		return
	_visual = Placeholder.hand_visual_for(item)
	if _visual == null:
		return
	add_child(_visual)
	_play_equip()


func has_muzzle() -> bool:
	var vm := _active_viewmodel()
	if vm != null and vm.has_muzzle():
		return true
	return _muzzle_node() != null


func muzzle_point() -> Vector3:
	var vm := _active_viewmodel()
	if vm != null and vm.has_muzzle():
		return vm.muzzle_global()
	var marker := _muzzle_node()
	if marker != null:
		return marker.global_position
	if _visual != null and _visual.has_method("muzzle_global"):
		return _visual.call("muzzle_global")
	return Vector3.ZERO


func _active_viewmodel() -> PistolViewmodel:
	for path: NodePath in [^"PistolView", ^"ShotgunView", ^"RifleView"]:
		var node := get_parent().get_node_or_null(path)
		if node is PistolViewmodel and (node as PistolViewmodel).visible:
			return node as PistolViewmodel
	return null


func _muzzle_node() -> Node3D:
	if _visual == null:
		return null
	var named := _visual.get_node_or_null(^"Muzzle") as Node3D
	if named != null:
		return named
	return _visual.find_child("Muzzle", true, false) as Node3D


func _fresh_anim() -> Tween:
	if _anim != null and _anim.is_valid():
		_anim.kill()
	_anim = create_tween()
	return _anim


func _play_equip() -> void:
	_aiming = false
	_aim_t = 0.0
	_busy = true
	position = _base_position + Vector3(0.0, -equip_drop, 0.0)
	rotation = _base_rotation + Vector3(deg_to_rad(-28.0), 0.0, 0.0)
	var t := _fresh_anim()
	t.set_parallel(true)
	t.tween_property(self, ^"position", _base_position, 0.28)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"rotation", _base_rotation, 0.28)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.set_parallel(false)
	t.tween_callback(func() -> void: _busy = false)


func cigarette_anchor() -> Node3D:
	return get_node_or_null(^"Cigarette") as Node3D


func is_smoking() -> bool:
	if _smoking:
		return true
	var arms := _arms_view()
	return arms != null and arms.is_cig_smoking()


## Seconds one smoke shows in first person: the arms' `cig_smoke` clip, or
## the raise / hold / lower of the floating fallback.
func smoke_duration() -> float:
	var arms := _arms_view()
	if arms != null and arms.has_cig_clips():
		return arms.cig_smoke_seconds()
	return smoke_raise_seconds + smoke_hold_seconds + smoke_lower_seconds


## The first-person arms ([ArmsViewmodel]) beside this hand on the camera.
func _arms_view() -> ArmsViewmodel:
	var parent := get_parent()
	return parent.get_node_or_null(^"ArmsView") as ArmsViewmodel if parent != null else null


## Bring the cigarette toward [param mouth] and puff. Pack visual hides until done.
## With the pack in the first-person arms, they play the smoke clip instead.
func play_smoke(mouth: Node3D, _seconds: float = 1.96) -> void:
	var arms := _arms_view()
	if arms != null and arms.holds_cig_pack():
		arms.play_cig_smoke(mouth)
		return
	_ensure_cigarette()
	if _cigarette == null:
		return
	_busy = true
	_smoking = true
	if _visual != null:
		_visual.visible = false
	_cigarette.visible = true
	_cigarette.set_tip_emitting(true)
	_cigarette.set_mouth_emitting(false)
	var rest_p := _rest_position()
	var rest_r := _rest_rotation()
	var hold_p := rest_p + _smoke_hand_offset(mouth) * smoke_to_mouth + smoke_hold_offset
	var hold_r := rest_r + smoke_hold_rotation_degrees * PI / 180.0
	var t := _fresh_anim()
	t.set_parallel(true)
	t.tween_property(self, ^"position", hold_p, maxf(0.05, smoke_raise_seconds))\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"rotation", hold_r, maxf(0.05, smoke_raise_seconds))\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_callback(_puff_mouth.bind(mouth)).set_delay(smoke_duration() * 0.5)
	t.set_parallel(false)
	t.tween_interval(maxf(0.05, smoke_hold_seconds))
	t.set_parallel(true)
	t.tween_property(self, ^"position", rest_p, maxf(0.05, smoke_lower_seconds))\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	t.tween_property(self, ^"rotation", rest_r, maxf(0.05, smoke_lower_seconds))\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	t.set_parallel(false)
	t.tween_callback(_finish_smoke)


func stop_smoke() -> void:
	var arms := _arms_view()
	if arms != null:
		arms.stop_cig_smoke()
	if _anim != null and _anim.is_valid():
		_anim.kill()
	_finish_smoke()
	position = _rest_position()
	rotation = _rest_rotation()


func _puff_mouth(mouth: Node3D) -> void:
	if not _smoking or _cigarette == null:
		return
	_cigarette.set_mouth_emitting(true, mouth)


func _finish_smoke() -> void:
	_smoking = false
	_busy = false
	if _cigarette != null:
		_cigarette.set_emitting(false)
		_cigarette.visible = false
	if _visual != null:
		_visual.visible = true


func _ensure_cigarette() -> void:
	var socket := cigarette_anchor()
	if socket == null:
		return
	if _cigarette != null and is_instance_valid(_cigarette):
		return
	_cigarette = CIGARETTE_SCENE.instantiate() as Cigarette
	socket.add_child(_cigarette)
	_cigarette.visible = false


func _smoke_hand_offset(mouth: Node3D) -> Vector3:
	var cig := cigarette_anchor()
	var from := cig.global_position if cig != null else global_position
	return _mouth_hand_offset(mouth, from)


## Mid-bite: the gulp dive, or the arms' eat / drink / pour clip. The quick
## slot item stays as it is until [signal consume_finished].
func is_consuming() -> bool:
	if _consuming:
		return true
	var arms := _arms_view()
	return arms != null and arms.is_grip_busy()


## The eaten model is diving under the screen ([method play_gulp]).
func is_gulping() -> bool:
	return _consuming


## The first-person arms hold [member current_id] in its grip right now.
func holds_with_arms() -> bool:
	var arms := _arms_view()
	return arms != null and arms.holds_grip_item(current_id)


## LMB eat / drink with the item in the arms: their clip plays once and the
## server eats the unit at its bite ([method Player._schedule_consume]). False
## when the arms do not hold it (the gulp dive is the fallback).
func begin_arms_consume() -> bool:
	var arms := _arms_view()
	return arms != null and arms.holds_grip_item(current_id) and arms.play_grip_use()


## The arms' bite, drink or pour is over (or cut short): the next unit, or
## empty hands, comes in now.
func _on_arms_use_finished() -> void:
	if not _consuming:
		consume_finished.emit()


func _hook_arms(arms: ArmsViewmodel) -> void:
	if not arms.grip_use_finished.is_connected(_on_arms_use_finished):
		arms.grip_use_finished.connect(_on_arms_use_finished)


## The held food or drink was just eaten: its model pops, dives under the
## bottom edge of the screen and is gone (the same look seen from outside is
## [method ItemFly.into_mouth]). The hand is empty until the dive ends; then
## [signal consume_finished] lets the next unit of the stack come up.
func play_gulp() -> void:
	var cam := get_parent() as Node3D
	if _visual == null or cam == null:
		return
	if _smoking:
		stop_smoke()
	var ghost := _visual
	_visual = null
	current_id = &""
	# On the camera, not this hand: the next unit's raise moves the hand.
	ghost.reparent(cam)
	var size := ghost.scale
	var dive := ghost.create_tween()
	dive.tween_property(ghost, ^"scale", size * ItemFly.GULP_POP, ItemFly.GULP_POP_SECONDS)
	dive.tween_property(ghost, ^"position", GULP_POINT, ItemFly.GULP_SECONDS)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	dive.parallel().tween_property(ghost, ^"scale", size * ItemFly.GULP_SHRINK, ItemFly.GULP_SECONDS)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	dive.tween_callback(ghost.queue_free)
	_consuming = true
	_busy = false
	position = _rest_position()
	rotation = _rest_rotation()
	var t := _fresh_anim()
	t.tween_interval(ItemFly.GULP_POP_SECONDS + ItemFly.GULP_SECONDS)
	t.tween_callback(_finish_consume)


func stop_consume() -> void:
	var arms := _arms_view()
	if arms != null:
		arms.cancel_grip_use()
	if _anim != null and _anim.is_valid() and _consuming:
		_anim.kill()
	_consuming = false
	_busy = false
	position = _rest_position()
	rotation = _rest_rotation()


func _finish_consume() -> void:
	var was := _consuming
	_consuming = false
	_busy = false
	if was:
		consume_finished.emit()


func _mouth_hand_offset(mouth: Node3D, from: Vector3) -> Vector3:
	if mouth == null:
		return Vector3(0.0, 0.1, -0.18)
	var parent_3d := get_parent() as Node3D
	if parent_3d == null:
		return Vector3(0.0, 0.1, -0.18)
	return parent_3d.global_basis.inverse() * (mouth.global_position - from)


## Swing / use animation. A knife in the first-person arms swings there
## ([method ArmsViewmodel.play_knife_hit]).
func play_use() -> void:
	var arms := _arms_view()
	if arms != null and arms.holds_knife_item(current_id):
		arms.play_knife_hit()
		return
	if _visual == null:
		return
	_busy = true
	var rest_p := _rest_position()
	var rest_r := _rest_rotation()
	var t := _fresh_anim()
	t.set_parallel(true)
	t.tween_property(self, ^"rotation",
		rest_r + Vector3(deg_to_rad(-34.0), deg_to_rad(12.0), deg_to_rad(-8.0)), 0.08)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"position", rest_p + Vector3(0.0, 0.04, -0.10), 0.08)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.set_parallel(false)
	t.set_parallel(true)
	t.tween_property(self, ^"rotation", rest_r, 0.26)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT).set_delay(0.08)
	t.tween_property(self, ^"position", rest_p, 0.26)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT).set_delay(0.08)
	t.set_parallel(false)
	t.tween_callback(func() -> void: _busy = false)


## Gunfire kick. Prefers a clip on the held mesh (pistol Recoil), else tweens.
func play_recoil() -> void:
	var vm := _active_viewmodel()
	if vm != null and vm.play_fire():
		return
	if _visual == null:
		return
	if _visual.has_method("play_recoil") and bool(_visual.call("play_recoil")):
		return
	_busy = true
	var rest_p := _rest_position()
	var rest_r := _rest_rotation()
	var kick_scale := lerpf(1.0, 0.45, _aim_t)
	var kick_pos := rest_p + Vector3(
		randf_range(-0.008, 0.014), 0.032, 0.11) * kick_scale
	var kick_rot := rest_r + Vector3(
		deg_to_rad(22.0), deg_to_rad(randf_range(-4.0, 6.0)), deg_to_rad(-11.0)) * kick_scale
	var t := _fresh_anim()
	t.set_parallel(true)
	t.tween_property(self, ^"position", kick_pos, 0.045)\
		.set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"rotation", kick_rot, 0.045)\
		.set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	t.set_parallel(false)
	t.set_parallel(true)
	t.tween_property(self, ^"position", rest_p, 0.28)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"rotation", rest_r, 0.32)\
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	t.set_parallel(false)
	t.tween_callback(func() -> void: _busy = false)


## Short click (setting food down) instead of a full swing.
func play_click() -> void:
	if _visual == null:
		return
	_busy = true
	var rest_p := _rest_position()
	var t := _fresh_anim()
	t.tween_property(self, ^"position", rest_p + Vector3(0.0, 0.0, -0.045), 0.05)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"position", rest_p, 0.14)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_callback(func() -> void: _busy = false)


## Small refusal shake when an action is not allowed.
func play_deny() -> void:
	if _visual == null:
		return
	_busy = true
	var rest_r := _rest_rotation()
	var t := _fresh_anim()
	for i in 3:
		var dir := 1.0 if i % 2 == 0 else -1.0
		t.tween_property(self, ^"rotation",
			rest_r + Vector3(0.0, deg_to_rad(5.0 * dir), 0.0), 0.05)
	t.tween_property(self, ^"rotation", rest_r, 0.08)
	t.tween_callback(func() -> void: _busy = false)
