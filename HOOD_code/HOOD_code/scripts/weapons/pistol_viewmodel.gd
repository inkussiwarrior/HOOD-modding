class_name PistolViewmodel
extends Node3D

## First-person pistol arms. Lives on the camera at identity. Clips are
## grafted from the baked animation GLBs onto Base_Pistol.
##
## Put the weapon away with [method play_holster]: that is the `draw` clip
## played backward. A new gun only needs a `draw` entry in [method _clip_files]
## — shotgun already inherits this.
##
## The [code]Muzzle[/code] marker in each [code]*_fp.tscn[/code] is placed on
## the barrel tip with the model at rest (drag it in the editor). At run time
## it moves onto a [BoneAttachment3D] on the gun's [constant GUN_BONE] bone,
## keeping that offset, so shots, tracers, the flash and the smoke leave the
## real muzzle in hip fire, while aiming and through the aim-in blend.

signal holster_finished

const BASE_SCENE := preload("res://assets/FirstPersonAnims/Pistol/Base_Pistol.glb")
const ARM_ALBEDO := "res://assets/FirstPersonAnims/Arms/textures/arms_01.png"
const GUN_ALBEDO := "res://assets/FirstPersonAnims/Pistol/textures/Pistol_01_Albedo.png"
const ITEM_ID := &"pistol"
## The gun rig's root bone (every Base_*.glb gun skeleton has one); the muzzle rides it.
const GUN_BONE := &"Main"

const CLIP_FILES := {
	&"idle": preload("res://assets/FirstPersonAnims/Pistol/pistol_idle_loop.glb"),
	&"walk": preload("res://assets/FirstPersonAnims/Pistol/pistol_walk_loop.glb"),
	&"fire": preload("res://assets/FirstPersonAnims/Pistol/pistol_fire.glb"),
	&"reload": preload("res://assets/FirstPersonAnims/Pistol/pistol_reload.glb"),
	&"draw": preload("res://assets/FirstPersonAnims/Pistol/pistol_draw.glb"),
	&"aim_start": preload("res://assets/FirstPersonAnims/Pistol/pistol_aimStart.glb"),
	&"aim_idle": preload("res://assets/FirstPersonAnims/Pistol/pistol_aimIdle_loop.glb"),
	&"aim_fire": preload("res://assets/FirstPersonAnims/Pistol/pistol_aimFire.glb"),
}

@export var loco_blend_speed: float = 7.0
@export var oneshot_fade_in: float = 0.06
@export var oneshot_fade_out: float = 0.14
@export var aim_xfade: float = 0.08
## Muzzle flash size, the pistol's = 1 ([MuzzleFlash]).
@export var flash_scale: float = 1.0

@export_group("Look sway")
@export var sway_amount: float = 0.016
@export var sway_rotation: float = 4.0
@export var sway_speed: float = 6.0
@export var sway_return: float = 8.0

var _model: Node3D
var _anim: AnimationPlayer
var _tree: AnimationTree
var _shot: AnimationNodeOneShot
var _clips: Dictionary = {}
var _equipped := false
var _moving := false
var _want_aim := false
var _busy := false
var _oneshot: StringName = &""
var _holstering_out := false
var _holster_left := -1.0
var _walk_blend := 0.0
var _look_delta := Vector2.ZERO
var _sway_offset := Vector3.ZERO
var _rest_position := Vector3.ZERO
var _rest_rotation := Vector3.ZERO
var _smoke: GPUParticles3D
var _smoke_tween: Tween
var _flash: MuzzleFlash
var _muzzle_marker: Marker3D
## [method set_skin_tone]; kept so a restyle keeps it.
var _skin_tone := 0.0
var _skin_meshes: Array[MeshInstance3D] = []
## [method take_clip]: clip GLB path -> its first clip, untouched (callers get copies).
static var _taken_clips := {}


func _ready() -> void:
	_rest_position = position
	_rest_rotation = rotation
	visible = false
	_ensure_model()
	_style_meshes()
	_ensure_muzzle()
	_ensure_smoke()
	_bind_player()
	_graft_clips()
	_build_tree()
	# A remote player's first-person gun is never on screen: no per-frame tick.
	if not _owner_is_local():
		set_process(false)


func _process(delta: float) -> void:
	_tick_oneshot(delta)
	var show := _equipped and _hand_is_shown()
	if visible != show:
		if show:
			_set_tree_active(true)
			visible = true
		else:
			visible = false
			_set_tree_active(false)
	if not visible:
		return
	_apply_look_sway(delta)
	if _tree == null or not _tree.active:
		return
	var target := 1.0 if _moving and _clips.has(&"walk") else 0.0
	_walk_blend = move_toward(_walk_blend, target, loco_blend_speed * delta)
	_tree.set("parameters/stance/hip/loco/blend_amount", _walk_blend)
	_tick_aim()


func handles(id: StringName) -> bool:
	return id == _weapon_id()


func _weapon_id() -> StringName:
	return ITEM_ID


func _clip_files() -> Dictionary:
	return CLIP_FILES


func _model_scene() -> PackedScene:
	return BASE_SCENE


func _gun_albedo() -> String:
	return GUN_ALBEDO


func set_equipped(on: bool) -> void:
	if on:
		var was_holstering := _holstering_out
		_holstering_out = false
		_holster_left = -1.0
		_equipped = true
		if was_holstering and _tree != null and _tree.active:
			play_draw()
		return
	# Slot swaps and other unequips hide immediately. Only [method begin_holster]
	# (the X key) plays the reverse draw.
	if _holstering_out:
		visible = false
		if _tree != null:
			_tree.active = false
		if _anim != null:
			_anim.stop()
		_reset_sway()
	_clear_equip_state()


## Put-away from the holster key. Quickslot changes must not call this.
func begin_holster() -> bool:
	if _holstering_out:
		return true
	if _can_play_holster_out() and play_holster():
		_holstering_out = true
		return true
	_clear_equip_state()
	return false


func is_equipped() -> bool:
	return _equipped


func set_moving(on: bool) -> void:
	_moving = on


func set_aiming(on: bool) -> void:
	_want_aim = on


func report_look(relative: Vector2) -> void:
	if not visible:
		return
	_look_delta += relative * 0.02


func play_fire() -> bool:
	puff_muzzle()
	if _is_ads():
		return _play_oneshot(&"aim_fire")
	return _play_oneshot(&"fire")


## One shot's flash on the muzzle and the slow heat-haze smoke from the
## barrel. Safe to call without a fire clip.
func puff_muzzle() -> void:
	flash_muzzle()
	_ensure_smoke()
	if _smoke == null:
		return
	_smoke.emitting = true
	_smoke.restart()
	if _smoke_tween != null and _smoke_tween.is_valid():
		_smoke_tween.kill()
	_smoke_tween = create_tween()
	_smoke_tween.tween_interval(0.9)
	_smoke_tween.tween_callback(func() -> void:
		if is_instance_valid(_smoke):
			_smoke.emitting = false
	)


## The shot's [MuzzleFlash] on the Muzzle marker (barrel along its -Z here),
## made on the first shot and reused after.
func flash_muzzle() -> void:
	if _flash == null or not is_instance_valid(_flash):
		var muzzle := _muzzle()
		if muzzle == null:
			return
		_flash = MuzzleFlash.attach(muzzle, -1.0, flash_scale)
	_flash.fire()


func muzzle_flash() -> MuzzleFlash:
	return _flash if is_instance_valid(_flash) else null


func play_reload() -> bool:
	var playback := _stance()
	if playback != null:
		playback.travel("hip")
	return _play_oneshot(&"reload")


func play_draw() -> bool:
	return _play_oneshot(&"draw")


## Same clip as [method play_draw], played backward. New weapons get this for
## free once they ship a `draw` clip.
func play_holster() -> bool:
	if not _play_oneshot(&"holster"):
		return false
	# Hide on the last reverse-draw frame. Waiting for the OneShot to finish
	# blends back to idle, which is the snap before the gun vanishes.
	_holster_left = maxf(0.02, clip_length(&"draw") - 1.0 / 30.0)
	return true


func is_busy() -> bool:
	return _busy


func is_drawing() -> bool:
	return _busy and _oneshot == &"draw"


func is_holstering() -> bool:
	return _busy and _oneshot == &"holster"


func clip_length(key: StringName) -> float:
	var clip_name: StringName = _clips.get(key, &"")
	if _anim == null or clip_name == &"" or not _anim.has_animation(clip_name):
		return 2.1
	var clip := _anim.get_animation(clip_name)
	if clip == null:
		return 2.1
	return maxf(0.2, clip.length)


func has_muzzle() -> bool:
	return _muzzle() != null


func muzzle_global() -> Vector3:
	var marker := _muzzle()
	if marker != null:
		return marker.global_position
	return global_position


## The owning Player is this peer's own. Player.peer_id is set in its
## _enter_tree, so this answers in _ready, before Player.is_local is set.
func _owner_is_local() -> bool:
	var node := get_parent()
	while node != null and not (node is Player):
		node = node.get_parent()
	if node == null:
		return true
	return multiplayer.multiplayer_peer == null or (node as Player).peer_id == multiplayer.get_unique_id()


func _hand_is_shown() -> bool:
	var hand := get_parent().get_node_or_null(^"Hand") as Node3D
	return hand != null and hand.visible


func _ensure_model() -> void:
	_model = get_node_or_null(^"Model") as Node3D
	if _model != null:
		return
	_model = _model_scene().instantiate() as Node3D
	_model.name = "Model"
	add_child(_model)


func _bind_player() -> void:
	_anim = _model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _anim == null:
		_anim = AnimationPlayer.new()
		_anim.name = "AnimationPlayer"
		_model.add_child(_anim)
	_anim.root_node = _anim.get_path_to(_model)
	if _anim.is_playing():
		_anim.stop()


func _graft_clips() -> void:
	if _anim == null:
		return
	var dest := _library(_anim)
	for key: StringName in _clip_files().keys():
		var packed: PackedScene = _clip_files()[key]
		var clip := take_clip(packed)
		if clip == null:
			push_warning("%s viewmodel: no clip in %s" % [_weapon_id(), packed.resource_path])
			continue
		clip = _retarget(clip)
		clip.loop_mode = (
			Animation.LOOP_LINEAR if key == &"idle" or key == &"walk" or key == &"aim_idle"
			else Animation.LOOP_NONE)
		if dest.has_animation(String(key)):
			dest.remove_animation(String(key))
		dest.add_animation(String(key), clip)
		_clips[key] = StringName(key)
	if _clips.is_empty():
		push_warning("%s viewmodel: grafted no clips. Anim paths: %s" % [_weapon_id(),
			", ".join(_anim.get_animation_list()) if _anim != null else "none"])


## The first clip (not RESET) of a per-action GLB, copied. Also used by
## [ArmsViewmodel] for its cigarette clips.
static func take_clip(packed: PackedScene) -> Animation:
	# The donor scene is instantiated once per run: every player body on every
	# peer grafted ~24 skinned GLBs at spawn. Callers retarget their own copy.
	var key := packed.resource_path
	if not key.is_empty() and _taken_clips.has(key):
		var kept: Animation = _taken_clips[key]
		return kept.duplicate() as Animation if kept != null else null
	var donor := packed.instantiate() as Node3D
	if donor == null:
		return null
	var src := donor.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var clip: Animation = null
	if src != null:
		for name: String in src.get_animation_list():
			var leaf := name.get_file().to_lower()
			if leaf == "reset" or leaf.begins_with("reset"):
				continue
			var found := src.get_animation(name)
			if found != null:
				clip = found.duplicate() as Animation
				break
	donor.free()
	if not key.is_empty():
		_taken_clips[key] = clip.duplicate() as Animation if clip != null else null
	return clip


func _library(player: AnimationPlayer) -> AnimationLibrary:
	if player.has_animation_library(&""):
		return player.get_animation_library(&"")
	var lib := AnimationLibrary.new()
	player.add_animation_library(&"", lib)
	return lib


func _retarget(src: Animation) -> Animation:
	var clip := src
	if _anim == null or clip == null:
		return clip
	var root := _anim.get_node_or_null(_anim.root_node)
	if root == null:
		return clip
	var skels: Array[Skeleton3D] = []
	_collect_skel(root, skels)
	for i in clip.get_track_count():
		var path := clip.track_get_path(i)
		if path.get_subname_count() < 1:
			continue
		var bone := String(path.get_subname(0))
		var skel := _skel_with_bone(skels, bone)
		if skel == null:
			continue
		clip.track_set_path(i, NodePath("%s:%s" % [root.get_path_to(skel), bone]))
	return clip


func _collect_skel(node: Node, out: Array[Skeleton3D]) -> void:
	if node is Skeleton3D:
		out.append(node as Skeleton3D)
	for child in node.get_children():
		_collect_skel(child, out)


func _skel_with_bone(skels: Array[Skeleton3D], bone: String) -> Skeleton3D:
	for skel: Skeleton3D in skels:
		if skel.find_bone(bone) >= 0:
			return skel
	return null


func _build_tree() -> void:
	if _anim == null or not _clips.has(&"idle"):
		return
	_tree = get_node_or_null(^"AnimTree") as AnimationTree
	if _tree == null:
		_tree = AnimationTree.new()
		_tree.name = "AnimTree"
		add_child(_tree)
	var idle := _anim_node(&"idle")
	var walk := _anim_node(&"walk" if _clips.has(&"walk") else &"idle")
	var fire := _anim_node(&"fire" if _clips.has(&"fire") else &"idle")
	var reload := _anim_node(&"reload" if _clips.has(&"reload") else &"idle")
	var draw := _anim_node(&"draw" if _clips.has(&"draw") else &"idle")
	var holster := _anim_node(&"draw" if _clips.has(&"draw") else &"idle")
	holster.play_mode = AnimationNodeAnimation.PLAY_MODE_BACKWARD
	var aim_fire := _anim_node(&"aim_fire" if _clips.has(&"aim_fire") else &"fire")
	var loco := AnimationNodeBlend2.new()
	var hip := AnimationNodeBlendTree.new()
	hip.add_node("idle", idle, Vector2(20, 40))
	hip.add_node("walk", walk, Vector2(20, 140))
	hip.add_node("loco", loco, Vector2(240, 80))
	hip.connect_node("loco", 0, "idle")
	hip.connect_node("loco", 1, "walk")
	hip.connect_node("output", 0, "loco")
	var aim_in := _anim_node(&"aim_start" if _clips.has(&"aim_start") else &"idle")
	var aim_idle := _anim_node(&"aim_idle" if _clips.has(&"aim_idle") else &"idle")
	var aim_out := _anim_node(&"aim_start" if _clips.has(&"aim_start") else &"idle")
	aim_out.play_mode = AnimationNodeAnimation.PLAY_MODE_BACKWARD
	var stance := AnimationNodeStateMachine.new()
	stance.add_node("hip", hip, Vector2(80, 80))
	stance.add_node("aim_in", aim_in, Vector2(320, 40))
	stance.add_node("aim", aim_idle, Vector2(560, 80))
	stance.add_node("aim_out", aim_out, Vector2(320, 160))
	stance.add_transition("Start", "hip", _aim_trans(0.0, true, false))
	stance.add_transition("hip", "aim_in", _aim_trans(aim_xfade, false, false))
	stance.add_transition("aim_in", "aim", _aim_trans(aim_xfade, true, true))
	stance.add_transition("aim", "aim_out", _aim_trans(aim_xfade, false, false))
	stance.add_transition("aim_in", "aim_out", _aim_trans(aim_xfade, false, false))
	stance.add_transition("aim_out", "hip", _aim_trans(aim_xfade, true, true))
	stance.add_transition("aim_out", "aim_in", _aim_trans(aim_xfade, false, false))
	var action := AnimationNodeTransition.new()
	action.xfade_time = 0.04
	action.allow_transition_to_self = true
	action.add_input("fire")
	action.add_input("reload")
	action.add_input("draw")
	action.add_input("aim_fire")
	action.add_input("holster")
	action.set_input_reset(0, true)
	action.set_input_reset(1, true)
	action.set_input_reset(2, true)
	action.set_input_reset(3, true)
	action.set_input_reset(4, true)
	_shot = AnimationNodeOneShot.new()
	_shot.fadein_time = oneshot_fade_in
	_shot.fadeout_time = oneshot_fade_out
	_shot.autorestart = false
	var shot := _shot
	var root := AnimationNodeBlendTree.new()
	root.add_node("stance", stance, Vector2(40, 80))
	root.add_node("fire", fire, Vector2(20, 260))
	root.add_node("reload", reload, Vector2(20, 360))
	root.add_node("draw", draw, Vector2(20, 460))
	root.add_node("holster", holster, Vector2(20, 660))
	root.add_node("aim_fire", aim_fire, Vector2(20, 560))
	root.add_node("action", action, Vector2(240, 360))
	root.add_node("shot", shot, Vector2(480, 160))
	root.connect_node("action", 0, "fire")
	root.connect_node("action", 1, "reload")
	root.connect_node("action", 2, "draw")
	root.connect_node("action", 3, "aim_fire")
	root.connect_node("action", 4, "holster")
	root.connect_node("shot", 0, "stance")
	root.connect_node("shot", 1, "action")
	root.connect_node("output", 0, "shot")
	_tree.anim_player = _tree.get_path_to(_anim)
	var player_root := _anim.get_node_or_null(_anim.root_node)
	if player_root != null:
		_tree.root_node = _tree.get_path_to(player_root)
	_tree.tree_root = root
	_tree.active = false
	_tree.set("parameters/stance/hip/loco/blend_amount", 0.0)


func _aim_trans(xfade: float, auto_at_end: bool, at_end: bool) -> AnimationNodeStateMachineTransition:
	var trans := AnimationNodeStateMachineTransition.new()
	trans.xfade_time = xfade
	if at_end:
		trans.switch_mode = AnimationNodeStateMachineTransition.SWITCH_MODE_AT_END
	else:
		trans.switch_mode = AnimationNodeStateMachineTransition.SWITCH_MODE_IMMEDIATE
	if auto_at_end:
		trans.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
	else:
		trans.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_DISABLED
	return trans


func _stance() -> AnimationNodeStateMachinePlayback:
	if _tree == null:
		return null
	return _tree.get("parameters/stance/playback") as AnimationNodeStateMachinePlayback


func _stance_name() -> String:
	var playback := _stance()
	if playback == null:
		return "hip"
	return playback.get_current_node()


func _is_ads() -> bool:
	var node := _stance_name()
	return node == "aim" or node == "aim_in"


func _tick_aim() -> void:
	if _busy and (_oneshot == &"draw" or _oneshot == &"holster" or _oneshot == &"reload"):
		return
	var playback := _stance()
	if playback == null:
		return
	var node := playback.get_current_node()
	if _want_aim:
		if node == "hip" or node == "aim_out":
			playback.travel("aim_in")
	elif node == "aim" or node == "aim_in":
		playback.travel("aim_out")


func _anim_node(key: StringName) -> AnimationNodeAnimation:
	var node := AnimationNodeAnimation.new()
	node.animation = String(_clips.get(key, &"idle"))
	return node


func _apply_look_sway(delta: float) -> void:
	var aim := 1.0
	var hand := get_parent().get_node_or_null(^"Hand") as HandHolder
	if hand != null:
		aim = lerpf(1.0, 0.14, hand.aim_blend())
	var sway := sway_amount * aim
	var target := Vector3(
		clampf(-_look_delta.x, -1.0, 1.0) * sway,
		clampf(_look_delta.y, -1.0, 1.0) * sway,
		0.0)
	_sway_offset = _sway_offset.lerp(target, 1.0 - exp(-sway_speed * delta))
	_look_delta = _look_delta.lerp(Vector2.ZERO, 1.0 - exp(-sway_return * delta))
	position = _rest_position + _sway_offset
	rotation = _rest_rotation + Vector3(-_sway_offset.y, _sway_offset.x, -_sway_offset.x * 0.4) * sway_rotation


func _reset_sway() -> void:
	_look_delta = Vector2.ZERO
	_sway_offset = Vector3.ZERO
	position = _rest_position
	rotation = _rest_rotation


func _set_tree_active(on: bool) -> void:
	var pending_holster := (not on) and _holstering_out
	_busy = false
	_oneshot = &""
	if not on:
		_holstering_out = false
		_holster_left = -1.0
		_reset_sway()
	if _tree == null:
		if _anim != null and not on:
			_anim.stop()
		if pending_holster:
			holster_finished.emit()
		return
	if on:
		_walk_blend = 1.0 if _moving and _clips.has(&"walk") else 0.0
		_tree.set("parameters/stance/hip/loco/blend_amount", _walk_blend)
		_tree.active = true
		_play_oneshot(&"draw", true)
	else:
		_tree.active = false
		if _anim != null:
			_anim.stop()
		_walk_blend = 0.0
		if pending_holster:
			holster_finished.emit()


func _can_play_holster_out() -> bool:
	return _equipped and visible and _tree != null and _tree.active and _clips.has(&"draw")


func _clear_equip_state() -> void:
	_holstering_out = false
	_holster_left = -1.0
	_equipped = false
	_busy = false
	_oneshot = &""
	_moving = false
	_want_aim = false


func _finish_holster_visual() -> void:
	var pending := _holstering_out
	visible = false
	if _tree != null:
		_tree.active = false
	if _anim != null:
		_anim.stop()
	_reset_sway()
	_clear_equip_state()
	if pending:
		holster_finished.emit()


func _tick_oneshot(delta: float) -> void:
	if _holstering_out and _holster_left >= 0.0:
		_holster_left -= delta
		if _holster_left <= 0.0:
			_finish_holster_visual()
			return
	if _tree == null or not _tree.active or not _busy:
		return
	if bool(_tree.get("parameters/shot/active")):
		return
	var was := _oneshot
	_busy = false
	_oneshot = &""
	if was == &"holster" and _holstering_out:
		_finish_holster_visual()


func _has_action(key: StringName) -> bool:
	if key == &"holster":
		return _clips.has(&"draw")
	return _clips.has(key)


func _play_oneshot(key: StringName, snap := false) -> bool:
	if _tree == null or not _tree.active:
		return false
	if not _has_action(key):
		return false
	if _shot != null:
		var holster := key == &"holster"
		_shot.fadein_time = 0.0 if snap or holster else oneshot_fade_in
		_shot.fadeout_time = 0.0 if holster else oneshot_fade_out
	_tree.set("parameters/action/transition_request", String(key))
	_tree.set("parameters/shot/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)
	_tree.advance(0.0)
	_busy = true
	_oneshot = key
	return true


func _style_meshes() -> void:
	var arms := load(ARM_ALBEDO) as Texture2D
	var gun := load(_gun_albedo()) as Texture2D
	for node: Node in find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null:
			continue
		var leaf := String(mi.name).to_lower()
		if leaf.contains("arm"):
			_style_arm_mesh(mi, arms)
			continue
		if gun != null:
			mi.material_override = RetroStyle.textured_material(gun)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	set_skin_tone(_skin_tone)


## An arm mesh: the skin part of the body's look material
## ([method CharacterLook.skin_material]), toned by [method set_skin_tone].
func _style_arm_mesh(mi: MeshInstance3D, arms: Texture2D) -> void:
	if arms != null:
		mi.material_override = CharacterLook.skin_material(arms, ArmsViewmodel.ARM_SKIN_GAIN)
		if not _skin_meshes.has(mi):
			_skin_meshes.append(mi)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## The owner's skin tone (the look's "skin", -1 darkest .. 1 palest), from
## [method Player._style_fp_arms] whenever the body is styled.
func set_skin_tone(tone: float) -> void:
	_skin_tone = clampf(tone, -1.0, 1.0)
	for mi: MeshInstance3D in _skin_meshes:
		if is_instance_valid(mi):
			CharacterLook.write_skin_tone(mi, _skin_tone)


func skin_tone() -> float:
	return _skin_tone


## The arm meshes the tone is written on.
func skin_meshes() -> Array[MeshInstance3D]:
	return _skin_meshes


func _ensure_muzzle() -> void:
	var marker := _muzzle()
	if marker == null:
		marker = Marker3D.new()
		marker.name = "Muzzle"
		marker.position = Vector3(0.12, -0.08, 0.58)
		marker.gizmo_extents = 0.08
		add_child(marker)
	_muzzle_marker = marker
	_mount_muzzle(marker)


## Moves [param marker] onto a [BoneAttachment3D] on the gun's
## [constant GUN_BONE], keeping where it sits on the gun as placed (the model
## has not played a clip yet, so the scene pose is the one the editor shows).
func _mount_muzzle(marker: Marker3D) -> void:
	var skel := gun_skeleton()
	if skel == null or marker.get_parent() is BoneAttachment3D:
		return
	var bone := skel.find_bone(String(GUN_BONE))
	var on_gun := (skel.global_transform * skel.get_bone_global_pose(bone)).affine_inverse() 		* marker.global_transform
	var mount := BoneAttachment3D.new()
	mount.name = "MuzzleMount"
	skel.add_child(mount)
	mount.bone_name = String(GUN_BONE)
	marker.get_parent().remove_child(marker)
	mount.add_child(marker)
	marker.transform = on_gun


## The gun rig's skeleton (the one with [constant GUN_BONE]), or null.
func gun_skeleton() -> Skeleton3D:
	if _model == null:
		return null
	for node: Node in _model.find_children("*", "Skeleton3D", true, false):
		var skel := node as Skeleton3D
		if skel.find_bone(String(GUN_BONE)) >= 0:
			return skel
	return null


func _muzzle() -> Marker3D:
	if _muzzle_marker != null and is_instance_valid(_muzzle_marker):
		return _muzzle_marker
	return get_node_or_null(^"Muzzle") as Marker3D


func _ensure_smoke() -> void:
	if _smoke != null and is_instance_valid(_smoke):
		return
	var muzzle := _muzzle()
	if muzzle == null:
		return
	_smoke = GPUParticles3D.new()
	_smoke.name = "MuzzleSmoke"
	_smoke.amount = 36
	_smoke.lifetime = 1.6
	_smoke.explosiveness = 0.08
	_smoke.randomness = 0.45
	_smoke.fixed_fps = 18
	_smoke.interpolate = true
	_smoke.local_coords = false
	_smoke.emitting = false
	_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_smoke.visibility_aabb = AABB(Vector3(-0.6, -0.3, -0.6), Vector3(1.2, 1.4, 1.2))
	_smoke.extra_cull_margin = 2.0

	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.018, 0.018)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = Color(0.92, 0.9, 0.86, 0.7)
	mesh.material = mat
	_smoke.draw_pass_1 = mesh

	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.004
	proc.direction = Vector3(0.0, 1.0, 0.0)
	proc.spread = 18.0
	proc.initial_velocity_min = 0.28
	proc.initial_velocity_max = 0.55
	proc.gravity = Vector3(0.0, 0.55, 0.0)
	proc.damping_min = 0.55
	proc.damping_max = 1.1
	proc.tangential_accel_min = -0.12
	proc.tangential_accel_max = 0.12
	proc.turbulence_enabled = true
	proc.turbulence_noise_strength = 0.55
	proc.turbulence_noise_scale = 2.4
	proc.turbulence_noise_speed = Vector3(0.15, 0.35, 0.12)
	proc.turbulence_influence_min = 0.08
	proc.turbulence_influence_max = 0.22
	proc.scale_min = 0.4
	proc.scale_max = 0.9
	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 0.35))
	scale_curve.add_point(Vector2(0.45, 1.0))
	scale_curve.add_point(Vector2(1.0, 1.45))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve
	proc.scale_curve = scale_tex
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.2, 0.7, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 0.86, 0.62, 0.55),
		Color(0.86, 0.84, 0.8, 0.42),
		Color(0.72, 0.72, 0.7, 0.18),
		Color(0.62, 0.62, 0.6, 0.0),
	])
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	proc.color_ramp = ramp
	_smoke.process_material = proc
	muzzle.add_child(_smoke)
