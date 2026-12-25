class_name ArmsViewmodel
extends Node3D

## First-person unarmed arms. Lives on the camera. Sway matches the pistol
## viewmodel. Shown with empty hands (rest, punch, guard, door push) and while
## a prop is held with LMB ([method CarryController.shows_carry_arms]):
## `hold_hands_draw` plays at once, blends fast into the `hands_holding_loop`,
## and plays backward (quickly) when the prop is thrown, set down or pocketed.
## Quick-slot items, food and drinks included, show in the hand with no arms,
## except the cigarette pack: holding it loops `cig_idle` with the pack in the
## right hand, and a smoke ([method play_cig_smoke]) plays `cig_smoke` once
## (pack to the left hand, a cigarette to the lips, ember glow, exhale) and
## settles back into the idle. Both clips are grafted from their own GLBs
## ([constant CIG_CLIP_FILES]); the props ride bone sockets ([constant CIG_SOCKETS]).
## Food, drinks and jerry cans ([FpGrips]) are held the same way: the grip's
## hold loop with the item on a right-hand socket ([method set_grip_item]);
## eating or drinking plays the grip's clip once ([method play_grip_use]) and
## a jerry can pours while [method _pour_wanted] (lift, a tipped loop, back).
## The knife ([constant KNIFE_FITS]) rides a socket on `hand.R`: `knife_draw`
## once when it comes out, `knife_idle` looped, and each swing plays
## `knife_hit_01` / `knife_hit_02` in turn ([method play_knife_hit]).

## A bite, a drink or a pour ended (or was cut short by a carry or the arms
## hiding): the hand lets the quick slot item back in ([HandHolder]).
signal grip_use_finished

const BASE_SCENE := preload("res://assets/FirstPersonAnims/Arms/Arms.glb")
const ARM_ALBEDO := "res://assets/FirstPersonAnims/Arms/textures/arms_01.png"
## [constant ARM_ALBEDO]'s mean over the arm UVs (0.618, 0.426, 0.335) onto the
## customizable male body's SKIN mean (0.679, 0.520, 0.432), so a skin tone
## reads the same on the first-person arms as on the body
## ([method CharacterLook.skin_material]). Every arms viewmodel uses it.
const ARM_SKIN_GAIN := Vector3(1.098, 1.219, 1.288)

## Per-action GLBs of the cigarette clips (Hood_FP_Cigarette_v1.blend,
## FP_Cig_Idle / FP_Cig_Smoke, same rig and bone names as Arms.glb).
const CIG_CLIP_FILES := {
	&"cig_idle": "res://assets/FirstPersonAnims/Arms/cig_idle_loop.glb",
	&"cig_smoke": "res://assets/FirstPersonAnims/Arms/cig_smoke.glb",
}
const CIG_PACK_SCENE := preload("res://assets/items/Cigarettes.glb")
const CIG_STICK_SCENE := preload("res://scenes/items/cigarette_fp.tscn")
## Prop sockets: name -> [bone, rotation, offset] on the bone, in Godot space
## (fp_cigarette_report.json). The pack rides the right hand, and the left
## during the smoke's middle; the cigarette sits in the right fingers.
const CIG_SOCKETS := {
	&"Socket_Pack_R": [&"handIK.R", Quaternion(0.29637, -0.03687, 0.48402, 0.82252),
		Vector3(-0.08, 0.09666, 0.01878)],
	&"Socket_Pack_L": [&"handIK.L", Quaternion(-0.48402, -0.82252, -0.29637, 0.03687),
		Vector3(0.08, 0.09666, 0.01878)],
	&"Socket_Cig_R": [&"handIK.R", Quaternion(0.66466, 0.36552, -0.60119, 0.25138),
		Vector3(-0.02174, 0.16138, 0.02343)],
}
## Frame numbers of `cig_smoke` (30 fps, frame 1 at 0 s), from the blend.
const CIG_FPS := 30.0
## From here the cigarette shows (lit) and the pack is in the left hand ...
const CIG_SHOW_FRAME := 13.0
## ... and from here both are back: cigarette gone, pack in the right hand.
const CIG_HIDE_FRAME := 97.0
## Exhale at the mouth: the drag is over and the hand comes away.
const CIG_EXHALE_FRAME := 66.0
## Ember size over the drag: [frame, scale] keys, eased between.
const CIG_EMBER_KEYS: Array = [[47.0, 1.0], [54.0, 1.45], [64.0, 1.45], [74.0, 1.0]]

const CLIP_ALIASES := {
	&"rest": ["rest"],
	&"hold": ["hold_item", "hold_Item"],
	&"guard": ["guard_idle"],
	&"guard_draw": ["guard_draw"],
	&"jab_l": ["jab.l", "jab_l"],
	&"jab_r": ["jab.r", "jab_r"],
	&"push_l": ["push.l", "push_l"],
	&"push_r": ["push.r", "push_r"],
	&"carry_draw": ["hold_hands_draw"],
	&"carry": ["hands_holding_loop", "hands_holding"],
	&"knife_draw": ["knife_draw"],
	&"knife_idle": ["knife_idle"],
	&"knife_hit_01": ["knife_hit_01"],
	&"knife_hit_02": ["knife_hit_02"],
}

## Blades held by the arms: item id -> the model's scale. The model is the
## item's `world_scene` (knife.glb: tip -X, edge -Z, handle middle at
## [constant KNIFE_HANDLE_MID]) set on [constant KNIFE_SOCKET]. Another melee
## item keeps the floating hand model.
const KNIFE_FITS := {
	&"knife": 0.85,
}
const KNIFE_BONE := &"hand.R"
## The grip in the `knife_*` clips' fist, on [constant KNIFE_BONE] (Godot
## axes, the same as knife.glb's): origin in the middle of the finger loop,
## -X the blade (out of the index / thumb side, 25 degrees toward the
## knuckles: in `knife_idle` it points at the middle of the screen, in the
## stab of `knife_hit_02` straight ahead), -Z the edge (70 degrees from the
## palm toward the knuckles: it leads the slash of `knife_hit_01`).
const KNIFE_SOCKET := Transform3D(Vector3(0, -0.42262, -0.90631), Vector3(0.92796, 0.33775, -0.1575),
	Vector3(0.37267, -0.84101, 0.39218), Vector3(-0.018, 0.088, -0.005))
const KNIFE_HANDLE_MID := Vector3(0.078, 0.0, -0.00112)
## The two swings are cut from Arms.glb's clips ([method _sub_clip]): clip,
## first frame, last frame. `knife_hit_01` holds its first frame twice, so
## both cuts strike [constant KNIFE_HIT_FRAMES] frames in (01 crosses the
## screen at its frame 12, 02's stab is furthest out at its frame 11).
const KNIFE_HIT_CUTS := {
	&"knife_hit_1": [&"knife_hit_01", 2.0, 22.0],
	&"knife_hit_2": [&"knife_hit_02", 1.0, 23.0],
}
const KNIFE_HIT_FRAMES := 10.0
## The swings play this much faster than authored (0.70 / 0.73 s clips,
## 0.33 s to the strike), so the blow lands before the knife's 0.28 s
## [member ItemData.attack_cooldown] lets the next swing cut in: strike at
## 0.267 s, swings 0.53 / 0.59 s.
const KNIFE_HIT_SPEED := 1.25
const KNIFE_STATES: Array[StringName] = [&"knife_draw", &"knife_idle", &"knife_hit_1", &"knife_hit_2"]

@export var oneshot_fade_in: float = 0.06
@export var oneshot_fade_out: float = 0.12
@export var stance_xfade: float = 0.1
@export var guard_hold_seconds: float = 2.8
## Blend from the end of `hold_hands_draw` into the holding loop.
@export var carry_blend: float = 0.08
## Speed of `hold_hands_draw` played backward when the hands let go.
@export var carry_out_speed: float = 2.2
@export var bone_name: String = "handIK.R"
## Cross-fade into / out of the cigarette idle and into the smoke.
@export var cig_blend: float = 0.15
## Cross-fade between the grip holds and into a bite, a drink or a pour.
@export var grip_blend: float = 0.15
## Hold to the rest pose once the item is gone (the last unit eaten).
@export var grip_leave_blend: float = 0.3

## Raise of the arms when an item comes into them (the hand's equip drop).
const RAISE_SECONDS := 0.28
const RAISE_DROP := 0.28
const RAISE_PITCH := 28.0
## The same drop played out when the last unit is gone.
const LOWER_SECONDS := 0.3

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
var _skel: Skeleton3D
var _bone_idx := -1
var _hold: Node3D
var _anchor: Node3D
var _hold_offset := Transform3D.IDENTITY
var _equipped := false
var _overlay_show := false
var _busy := false
var _oneshot: StringName = &""
var _guard_left := 0.0
var _look_delta := Vector2.ZERO
var _sway_offset := Vector3.ZERO
var _rest_position := Vector3.ZERO
var _rest_rotation := Vector3.ZERO
## A prop is held with LMB ([method CarryController.shows_carry_arms]).
var _carrying := false
## Seconds left of the backward draw after letting go.
var _carry_out_left := 0.0
var _player: Player
## Clips taken from [constant CIG_CLIP_FILES] once per session, shared.
static var _cig_clip_cache: Dictionary = {}
## The cigarette pack is the held quick-slot item ([method set_cig_held]).
var _cig_held := false
## 0 no smoke, 1 asked for (the stance is travelling), 2 `cig_smoke` playing.
var _cig_phase := 0
var _cig_wait := 0.0
var _cig_exhaled := false
var _cig_lit := false
var _cig_mouth: Node3D
var _cig_sockets: Dictionary = {}
var _cig_pack: Node3D
var _cig_stick: Cigarette
## [method set_skin_tone]; kept so a restyle keeps it.
var _skin_tone := 0.0
var _skin_meshes: Array[MeshInstance3D] = []
## Clips taken from [constant FpGrips.CLIP_FILES] (plus the cut pour), shared.
static var _grip_clip_cache: Dictionary = {}
## The held food / drink / jerry can ([method set_grip_item]) and its grip.
var _grip: int = FpGrips.Grip.NONE
var _grip_item: StringName = &""
var _grip_sockets: Dictionary = {}
var _grip_prop: Node3D
## The last item's model, kept on its socket while the arms lower it out of
## view ([member _lower_left] seconds left) before the rest pose.
var _leaving_prop: Node3D
var _lower_left := 0.0
## 0 idle, 1 bite / drink asked (travelling), 2 its clip playing, 3 pouring.
var _grip_phase := 0
var _grip_wait := 0.0
## Pouring: the stance has left the hold at least once, and seconds tipped.
var _pour_left_hold := false
var _pour_tipped := 0.0
## Raise when an item comes into the hands (like [member HandHolder.equip_drop]).
var _raise_left := 0.0
## The cut swings ([constant KNIFE_HIT_CUTS]), shared.
static var _knife_clip_cache: Dictionary = {}
## The held blade ([method set_knife_item]), its socket and model.
var _knife_item: StringName = &""
var _knife_socket: Node3D
var _knife_prop: Node3D
## The swing the next click plays (they take turns).
var _knife_next: StringName = &"knife_hit_1"


func _ready() -> void:
	_rest_position = position
	_rest_rotation = rotation
	visible = false
	_ensure_model()
	_disable_imported_cameras()
	_style_meshes()
	_bind_player()
	_resolve_clips()
	_graft_cig_clips()
	_graft_grip_clips()
	_graft_knife_clips()
	_ensure_socket()
	_build_tree()
	# A remote player's first-person arms are never on screen (every show
	# below needs the local owner): no per-frame tick.
	if not _owner_is_local():
		set_process(false)


func _process(delta: float) -> void:
	_sync_carry(delta)
	var carry_show := (_carrying or _carry_out_left > 0.0) and _fp_allowed()
	var cig_show := _cig_held and has_cig_clips() and _hand_is_shown() and _is_local_owner()
	var grip_show := _grip != FpGrips.Grip.NONE and _hand_is_shown() and _is_local_owner()
	var knife_show := _knife_item != &"" and _hand_is_shown() and _is_local_owner()
	var show := ((_equipped or _overlay_show) and _hand_is_shown() and _is_local_owner()) \
		or carry_show or cig_show or grip_show or knife_show
	if visible != show:
		if show:
			var start := &"rest"
			if _carrying:
				start = &"carry_draw"
			elif cig_show:
				start = &"cig_idle"
			elif grip_show:
				start = FpGrips.HOLD_CLIP[_grip]
				_raise_left = RAISE_SECONDS
			elif knife_show:
				start = &"knife_draw"
			_set_tree_active(true, start)
			visible = true
		else:
			visible = false
			_end_cig_smoke()
			_end_grip_use(true)
			_drop_leaving_prop()
			_set_tree_active(false)
	if not visible:
		return
	_apply_look_sway(delta)
	if _tree == null or not _tree.active:
		return
	if _busy and not bool(_tree.get("parameters/shot/active")):
		_busy = false
		_oneshot = &""
		_overlay_show = false
	_tick_stance(delta)
	_tick_cig(delta)
	_tick_grip(delta)
	_tick_knife()


func set_equipped(on: bool) -> void:
	_equipped = on
	if not on:
		_busy = false
		_oneshot = &""
		_overlay_show = false
		_guard_left = 0.0


func report_look(relative: Vector2) -> void:
	if not visible:
		return
	_look_delta += relative * 0.02


func can_punch() -> bool:
	return _equipped and _hand_is_shown() and _is_local_owner()


## The owner's hands are empty (fists), shown or not: third person punches
## with the body alone ([method CombatController._third_person_fists]).
func fists_ready() -> bool:
	return _equipped and _is_local_owner()


func play_punch() -> bool:
	if not can_punch():
		return false
	var jab := _pick_pair(&"jab_l", &"jab_r")
	if jab == &"":
		return false
	var playback := _stance()
	if playback != null:
		playback.travel("guard")
	_guard_left = guard_hold_seconds
	return _play_oneshot(jab)


func play_push() -> bool:
	if not _hand_is_shown() or not _is_local_owner():
		return false
	if _pistol_out():
		return false
	if _busy and (_oneshot == &"jab_l" or _oneshot == &"jab_r"):
		return false
	var push := &"push_l" if _clips.has(&"push_l") else _pick_pair(&"push_l", &"push_r")
	if push == &"":
		return false
	_overlay_show = true
	if not visible:
		_set_tree_active(true)
		visible = true
	if not _play_oneshot(push):
		_overlay_show = false
		return false
	return true


func _pistol_out() -> bool:
	# Every gun view on the camera: the game's three and any mod gun's.
	for child: Node in get_parent().get_children():
		var view := child as PistolViewmodel
		if view != null and view.visible:
			return true
	return false


func is_busy() -> bool:
	return _busy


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


func _is_local_owner() -> bool:
	var node: Node = self
	while node != null:
		if node is Player:
			return (node as Player).is_local
		node = node.get_parent()
	return false


func _ensure_model() -> void:
	_model = get_node_or_null(^"Model") as Node3D
	if _model != null:
		return
	_model = BASE_SCENE.instantiate() as Node3D
	_model.name = "Model"
	add_child(_model)


func _disable_imported_cameras() -> void:
	if _model == null:
		return
	for node: Node in _model.find_children("*", "Camera3D", true, false):
		var cam := node as Camera3D
		if cam == null:
			continue
		cam.current = false
		cam.visible = false


func _bind_player() -> void:
	if _model == null:
		return
	_anim = _model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _anim == null:
		_anim = AnimationPlayer.new()
		_anim.name = "AnimationPlayer"
		_model.add_child(_anim)
	if String(_anim.root_node).is_empty():
		_anim.root_node = _anim.get_path_to(_model)
	if _anim.is_playing():
		_anim.stop()
	_anim.active = true


func _resolve_clips() -> void:
	_clips.clear()
	if _anim == null:
		return
	for key: StringName in CLIP_ALIASES.keys():
		var aliases: Array = CLIP_ALIASES[key]
		var found := _find_clip(aliases)
		if found != &"":
			_clips[key] = found
			_set_loop(found, key == &"rest" or key == &"hold" or key == &"guard" or key == &"carry"
				or key == &"knife_idle")
	if _clips.is_empty():
		push_warning("ArmsViewmodel: no clips on Arms.glb. Anim paths: %s" % [
			", ".join(_anim.get_animation_list())])


func _find_clip(aliases: Array) -> StringName:
	if _anim == null:
		return &""
	var names := _anim.get_animation_list()
	for alias: String in aliases:
		var needle := alias.to_lower()
		for name: String in names:
			var leaf := name.get_file().to_lower()
			if leaf == needle or name.to_lower().ends_with("/" + needle):
				return StringName(name)
	for alias: String in aliases:
		var needle := alias.to_lower()
		for name: String in names:
			if name.to_lower().contains(needle):
				return StringName(name)
	return &""


func _set_loop(clip_name: StringName, loop: bool) -> void:
	if _anim == null or not _anim.has_animation(clip_name):
		return
	var clip := _anim.get_animation(clip_name)
	if clip == null:
		return
	clip.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE


func _ensure_socket() -> void:
	_hold = get_node_or_null(^"Hold") as Node3D
	if _hold == null:
		_hold = find_child("Hold", true, false) as Node3D
	_skel = _find_skeleton()
	if _skel == null:
		push_warning("ArmsViewmodel: no Skeleton3D under Arms.glb")
		return
	_bone_idx = _skel.find_bone(_resolve_bone(_skel, bone_name))
	_anchor = get_node_or_null(^"ItemAnchor") as Node3D
	if _anchor == null:
		_anchor = Node3D.new()
		_anchor.name = "ItemAnchor"
		add_child(_anchor)
	call_deferred(&"_capture_hold_offset")


func _capture_hold_offset() -> void:
	var bone := _bone_global()
	if _hold == null or _bone_idx < 0:
		_hold_offset = Transform3D.IDENTITY
		return
	_hold_offset = bone.affine_inverse() * _hold.global_transform
	_update_item_anchor()


func _update_item_anchor() -> void:
	if _anchor == null:
		return
	if _bone_idx < 0:
		if _hold != null:
			_anchor.global_transform = _hold.global_transform
		return
	_anchor.global_transform = _bone_global() * _hold_offset


func _bone_global() -> Transform3D:
	if _skel == null or _bone_idx < 0:
		return global_transform
	var xf := _skel.global_transform * _skel.get_bone_global_pose(_bone_idx)
	xf.basis = xf.basis.orthonormalized()
	return xf


func _find_skeleton() -> Skeleton3D:
	if _model == null:
		return null
	var named := _model.find_child("ArmsRig", true, false)
	if named is Skeleton3D:
		return named as Skeleton3D
	var found := _model.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return null
	return found[0] as Skeleton3D


func _resolve_bone(skel: Skeleton3D, want: String) -> String:
	var needle := want.to_lower()
	for i in skel.get_bone_count():
		var name := skel.get_bone_name(i)
		if name == want or name.to_lower() == needle:
			return name
	for i in skel.get_bone_count():
		var name := skel.get_bone_name(i)
		var leaf := name.to_lower()
		if leaf.contains("handik") and (leaf.ends_with(".r") or leaf.ends_with("_r")):
			return name
	var names: PackedStringArray = []
	for i in skel.get_bone_count():
		names.append(skel.get_bone_name(i))
	push_warning("ArmsViewmodel: bone '%s' not on %s. Bones: %s" % [
		want, skel.name, ", ".join(names)])
	return want


func _build_tree() -> void:
	if _anim == null or not _clips.has(&"rest"):
		if _anim != null and not _clips.has(&"rest") and _clips.has(&"hold"):
			_clips[&"rest"] = _clips[&"hold"]
		elif _anim == null or not _clips.has(&"rest"):
			return
	_tree = get_node_or_null(^"AnimTree") as AnimationTree
	if _tree == null:
		_tree = AnimationTree.new()
		_tree.name = "AnimTree"
		add_child(_tree)
	var rest := _anim_node(&"rest")
	var hold := _anim_node(&"hold" if _clips.has(&"hold") else &"rest")
	var guard := _anim_node(&"guard" if _clips.has(&"guard") else &"rest")
	var guard_out := _anim_node(&"guard_draw" if _clips.has(&"guard_draw") else &"rest")
	guard_out.play_mode = AnimationNodeAnimation.PLAY_MODE_BACKWARD
	var stance := AnimationNodeStateMachine.new()
	stance.add_node("rest", rest, Vector2(80, 80))
	stance.add_node("hold", hold, Vector2(80, 200))
	stance.add_node("guard", guard, Vector2(320, 200))
	stance.add_node("guard_out", guard_out, Vector2(560, 200))
	stance.add_transition("Start", "rest", _trans(0.0, true, false))
	stance.add_transition("rest", "hold", _trans(stance_xfade, false, false))
	stance.add_transition("hold", "rest", _trans(stance_xfade, false, false))
	stance.add_transition("rest", "guard", _trans(stance_xfade, false, false))
	stance.add_transition("guard", "rest", _trans(stance_xfade, false, false))
	stance.add_transition("guard", "hold", _trans(stance_xfade, false, false))
	stance.add_transition("guard", "guard_out", _trans(stance_xfade, false, false))
	stance.add_transition("guard_out", "rest", _trans(stance_xfade, true, true))
	stance.add_transition("guard_out", "guard", _trans(stance_xfade, false, false))
	stance.add_transition("guard_out", "hold", _trans(stance_xfade, false, false))
	_add_carry_states(stance)
	_add_cig_states(stance)
	_add_grip_states(stance)
	_add_knife_states(stance)
	var action := AnimationNodeTransition.new()
	action.xfade_time = 0.04
	action.allow_transition_to_self = true
	var action_keys: Array[StringName] = [&"jab_l", &"jab_r", &"push_l", &"push_r"]
	var idx := 0
	for key: StringName in action_keys:
		action.add_input(String(key))
		action.set_input_reset(idx, true)
		idx += 1
	_shot = AnimationNodeOneShot.new()
	_shot.fadein_time = oneshot_fade_in
	_shot.fadeout_time = oneshot_fade_out
	_shot.autorestart = false
	var root := AnimationNodeBlendTree.new()
	root.add_node("stance", stance, Vector2(40, 80))
	root.add_node("jab_l", _anim_node(&"jab_l" if _clips.has(&"jab_l") else &"rest"), Vector2(20, 280))
	root.add_node("jab_r", _anim_node(&"jab_r" if _clips.has(&"jab_r") else &"rest"), Vector2(20, 360))
	root.add_node("push_l", _anim_node(&"push_l" if _clips.has(&"push_l") else &"rest"), Vector2(20, 440))
	root.add_node("push_r", _anim_node(&"push_r" if _clips.has(&"push_r") else &"rest"), Vector2(20, 520))
	root.add_node("action", action, Vector2(240, 380))
	root.add_node("shot", _shot, Vector2(480, 160))
	root.connect_node("action", 0, "jab_l")
	root.connect_node("action", 1, "jab_r")
	root.connect_node("action", 2, "push_l")
	root.connect_node("action", 3, "push_r")
	root.connect_node("shot", 0, "stance")
	root.connect_node("shot", 1, "action")
	root.connect_node("output", 0, "shot")
	_tree.anim_player = _tree.get_path_to(_anim)
	var player_root := _anim.get_node_or_null(_anim.root_node)
	if player_root != null:
		_tree.root_node = _tree.get_path_to(player_root)
	_tree.tree_root = root
	_tree.active = false


func _trans(xfade: float, auto_at_end: bool, at_end: bool) -> AnimationNodeStateMachineTransition:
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


## Holding a prop with LMB: `carry_draw` (hold_hands_draw) -> `carry` (the
## holding loop) -> `carry_out` (the draw backward, sped up) -> rest.
func _add_carry_states(stance: AnimationNodeStateMachine) -> void:
	var draw_key := &"carry_draw" if _clips.has(&"carry_draw") else &"hold"
	var draw := _anim_node(draw_key)
	var loop := _anim_node(&"carry" if _clips.has(&"carry") else &"hold")
	# A state that plays backward starts at time 0 and ends at once, so the
	# letting-go clip is a reversed copy of the draw.
	var back := AnimationNodeAnimation.new()
	back.animation = String(_reversed_clip(draw_key))
	var speed := AnimationNodeTimeScale.new()
	var out := AnimationNodeBlendTree.new()
	out.add_node("clip", back, Vector2(0, 0))
	out.add_node("speed", speed, Vector2(200, 0))
	out.connect_node("speed", 0, "clip")
	out.connect_node("output", 0, "speed")
	stance.add_node("carry_draw", draw, Vector2(80, 360))
	stance.add_node("carry", loop, Vector2(320, 360))
	stance.add_node("carry_out", out, Vector2(560, 360))
	for from: String in ["rest", "hold", "guard", "guard_out", "carry_out"]:
		stance.add_transition(from, "carry_draw", _trans(0.05, false, false))
	stance.add_transition("carry_draw", "carry", _trans(carry_blend, true, true))
	stance.add_transition("carry_draw", "carry_out", _trans(0.05, false, false))
	stance.add_transition("carry", "carry_out", _trans(0.05, false, false))
	stance.add_transition("carry_out", "rest", _trans(stance_xfade, true, true))


## Holding the cigarette pack: `cig_idle` (loop) <-> `cig_smoke` (once, then
## back to the idle at its end). Grabbing a prop leaves for the carry draw.
func _add_cig_states(stance: AnimationNodeStateMachine) -> void:
	if not has_cig_clips():
		return
	stance.add_node("cig_idle", _anim_node(&"cig_idle"), Vector2(80, 520))
	stance.add_node("cig_smoke", _anim_node(&"cig_smoke"), Vector2(320, 520))
	for from: String in ["rest", "hold", "guard", "guard_out", "carry_out"]:
		stance.add_transition(from, "cig_idle", _trans(cig_blend, false, false))
	stance.add_transition("cig_idle", "cig_smoke", _trans(cig_blend, false, false))
	stance.add_transition("cig_smoke", "cig_idle", _trans(cig_blend, true, true))
	for from: String in ["cig_idle", "cig_smoke"]:
		stance.add_transition(from, "rest", _trans(stance_xfade, false, false))
		stance.add_transition(from, "carry_draw", _trans(0.05, false, false))


## Takes `cig_idle` / `cig_smoke` from their GLBs into this player's library
## (the tracks already name `ArmsRig/Skeleton3D:<bone>` like Arms.glb's).
func _graft_cig_clips() -> void:
	if _anim == null:
		return
	var library := _anim.get_animation_library(&"") if _anim.has_animation_library(&"") else null
	if library == null:
		library = AnimationLibrary.new()
		_anim.add_animation_library(&"", library)
	for key: StringName in CIG_CLIP_FILES.keys():
		var clip := _cig_clip_cache.get(key) as Animation
		if clip == null:
			var packed := load(CIG_CLIP_FILES[key]) as PackedScene
			clip = PistolViewmodel.take_clip(packed) if packed != null else null
			if clip == null:
				push_warning("ArmsViewmodel: no clip in %s" % CIG_CLIP_FILES[key])
				continue
			clip.loop_mode = Animation.LOOP_LINEAR if key == &"cig_idle" else Animation.LOOP_NONE
			_cig_clip_cache[key] = clip
		if not library.has_animation(key):
			library.add_animation(key, clip)
		_clips[key] = key


func has_cig_clips() -> bool:
	return _clips.has(&"cig_idle") and _clips.has(&"cig_smoke")


## The local quick slot holds the cigarette pack ([method HandHolder.set_item]):
## the arms come up in `cig_idle` with the pack in the right hand.
func set_cig_held(on: bool) -> void:
	if on == _cig_held:
		return
	_cig_held = on
	if on:
		_ensure_cig_props()
	else:
		_end_cig_smoke()
	if _cig_pack != null:
		_cig_pack.visible = on


func holds_cig_pack() -> bool:
	return _cig_held and has_cig_clips()


## One smoke: `cig_smoke` from the idle. False when the arms are not up.
func play_cig_smoke(mouth: Node3D) -> bool:
	if not holds_cig_pack() or not visible or _tree == null or not _tree.active:
		return false
	var playback := _stance()
	if playback == null:
		return false
	_ensure_cig_props()
	_end_cig_smoke()
	_cig_mouth = mouth
	_cig_phase = 1
	_cig_wait = 0.0
	_cig_exhaled = false
	playback.travel("cig_smoke")
	return true


func is_cig_smoking() -> bool:
	return _cig_phase != 0


## Cuts a smoke short (item switched, arms hidden): props back to the idle.
func stop_cig_smoke() -> void:
	if _cig_phase == 0:
		return
	_end_cig_smoke()
	var playback := _stance()
	if playback != null and _cig_held and visible and _tree != null and _tree.active:
		playback.travel("cig_idle")


func cig_smoke_seconds() -> float:
	if _anim != null and _clips.has(&"cig_smoke"):
		var clip := _anim.get_animation(_clips[&"cig_smoke"])
		if clip != null:
			return clip.length
	return (117.0 - 1.0) / CIG_FPS


## The `cig_smoke` playhead in seconds; -1 when it is not the current state.
func cig_smoke_time() -> float:
	var playback := _stance()
	if playback == null or playback.get_current_node() != &"cig_smoke":
		return -1.0
	return playback.get_current_play_position()


func cig_socket(socket: StringName) -> Node3D:
	return _cig_sockets.get(socket) as Node3D


func cig_pack() -> Node3D:
	return _cig_pack


func cig_stick() -> Cigarette:
	return _cig_stick


## Sockets on the hand bones, the open pack and the first-person cigarette.
## Made once, on the first time the pack is held.
func _ensure_cig_props() -> void:
	if _skel == null or not _cig_sockets.is_empty():
		return
	var mounts := {}
	for socket: StringName in CIG_SOCKETS.keys():
		var spec: Array = CIG_SOCKETS[socket]
		var bone := String(spec[0])
		if _skel.find_bone(bone) < 0:
			push_warning("ArmsViewmodel: no bone %s for %s" % [bone, socket])
			continue
		var mount := mounts.get(bone) as BoneAttachment3D
		if mount == null:
			mount = BoneAttachment3D.new()
			mount.name = "CigMount" + bone.get_extension().to_upper()
			mount.bone_name = bone
			_skel.add_child(mount)
			mounts[bone] = mount
		var node := Node3D.new()
		node.name = String(socket)
		node.transform = Transform3D(Basis(spec[1] as Quaternion), spec[2] as Vector3)
		mount.add_child(node)
		_cig_sockets[socket] = node
	var right := cig_socket(&"Socket_Pack_R")
	if right != null:
		var pack := CigarettePack.new()
		pack.name = "CigPack"
		pack.open = true
		pack.add_child(CIG_PACK_SCENE.instantiate())
		right.add_child(pack)
		_cig_pack = pack
		_cig_pack.visible = _cig_held
	var fingers := cig_socket(&"Socket_Cig_R")
	if fingers != null:
		_cig_stick = CIG_STICK_SCENE.instantiate() as Cigarette
		fingers.add_child(_cig_stick)
		_cig_stick.visible = false
	for prop: Node3D in [_cig_pack, _cig_stick]:
		if prop == null:
			continue
		for node: Node in prop.find_children("*", "GeometryInstance3D", true, false):
			(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Keeps the stance on the pack clips while it is held, and walks the props
## along the smoke: cigarette lit and pack in the left hand between
## [constant CIG_SHOW_FRAME] and [constant CIG_HIDE_FRAME], ember swelling
## over the drag, exhale at [constant CIG_EXHALE_FRAME].
func _tick_cig(delta: float) -> void:
	if not has_cig_clips():
		return
	var playback := _stance()
	if playback == null:
		return
	var node := String(playback.get_current_node())
	var in_cig := node == "cig_idle" or node == "cig_smoke"
	var want := _cig_held and not _carrying and _carry_out_left <= 0.0
	if want and not in_cig and not node.begins_with("carry"):
		playback.travel("cig_idle")
	elif not want and in_cig and not _carrying:
		playback.travel("rest")
	if _cig_pack != null:
		_cig_pack.visible = _cig_held and in_cig
	match _cig_phase:
		1:
			_cig_wait += delta
			if node == "cig_smoke":
				_cig_phase = 2
			elif _cig_wait > 0.5:
				_end_cig_smoke()
		2:
			if node != "cig_smoke":
				_end_cig_smoke()
	_pose_cig_props(cig_smoke_time() if _cig_phase == 2 else -1.0)


## Props at [param seconds] into `cig_smoke` (negative: the idle look).
func _pose_cig_props(seconds: float) -> void:
	var frame := seconds * CIG_FPS + 1.0 if seconds >= 0.0 else -1.0
	var lit := frame >= CIG_SHOW_FRAME and frame < CIG_HIDE_FRAME
	var pack_socket := cig_socket(&"Socket_Pack_L" if lit else &"Socket_Pack_R")
	if _cig_pack != null and pack_socket != null and _cig_pack.get_parent() != pack_socket:
		_cig_pack.reparent(pack_socket, false)
		_cig_pack.transform = Transform3D.IDENTITY
	if _cig_stick == null:
		return
	if lit != _cig_lit:
		_cig_lit = lit
		_cig_stick.visible = lit
		_cig_stick.set_tip_emitting(lit)
	_cig_stick.set_ember_glow(_ember_glow(frame))
	if lit and not _cig_exhaled and frame >= CIG_EXHALE_FRAME:
		_cig_exhaled = true
		_cig_stick.set_mouth_emitting(true, _cig_mouth)


static func _ember_glow(frame: float) -> float:
	var keys := CIG_EMBER_KEYS
	if frame <= float(keys[0][0]) or frame >= float(keys[keys.size() - 1][0]):
		return 1.0
	for i in range(1, keys.size()):
		var b: Array = keys[i]
		if frame <= float(b[0]):
			var a: Array = keys[i - 1]
			var t := smoothstep(float(a[0]), float(b[0]), frame)
			return lerpf(float(a[1]), float(b[1]), t)
	return 1.0


func _end_cig_smoke() -> void:
	_cig_phase = 0
	_cig_wait = 0.0
	_pose_cig_props(-1.0)
	if _cig_stick != null:
		_cig_stick.set_mouth_emitting(false)


# --------------------------------------------------------------------------
# Food, drinks and jerry cans ([FpGrips])
# --------------------------------------------------------------------------

## Every grip clip state: the holds, the bites / drinks and the cut pour.
const GRIP_STATES: Array[StringName] = [&"hold_drink", &"drink", &"hold_food", &"eat",
	&"hold_food_thick", &"eat_thick", &"hold_jerrycan", &"pour_in", &"pour_loop", &"pour_out"]
const POUR_STATES: Array[StringName] = [&"pour_in", &"pour_loop", &"pour_out"]


## Takes the grip clips from their GLBs ([constant FpGrips.CLIP_FILES]) and
## cuts `pour_jerrycan` into `pour_in` / `pour_loop` / `pour_out`. Once per
## session; every arms viewmodel shares the clips.
func _graft_grip_clips() -> void:
	if _anim == null:
		return
	if _grip_clip_cache.is_empty():
		for key: StringName in FpGrips.CLIP_FILES.keys():
			var packed := load(FpGrips.CLIP_FILES[key]) as PackedScene
			var clip := PistolViewmodel.take_clip(packed) if packed != null else null
			if clip == null:
				push_warning("ArmsViewmodel: no clip in %s" % FpGrips.CLIP_FILES[key])
				_grip_clip_cache.clear()
				return
			clip.loop_mode = Animation.LOOP_LINEAR if FpGrips.HOLD_CLIP.values().has(key) \
				else Animation.LOOP_NONE
			_grip_clip_cache[key] = clip
		var pour := _grip_clip_cache[&"pour_jerrycan"] as Animation
		_grip_clip_cache[&"pour_in"] = _sub_clip(pour, 1.0, FpGrips.POUR_LOOP_FROM, 0,
			FpGrips.POUR_TIP_SPEED)
		_grip_clip_cache[&"pour_loop"] = _sub_clip(pour, FpGrips.POUR_LOOP_FROM,
			FpGrips.POUR_LOOP_TO, FpGrips.POUR_LOOP_BLEND)
		_grip_clip_cache[&"pour_out"] = _sub_clip(pour, FpGrips.POUR_OUT_FROM,
			pour.length * FpGrips.FPS + 1.0, 0, FpGrips.POUR_TIP_SPEED)
	var library := _anim.get_animation_library(&"") if _anim.has_animation_library(&"") else null
	if library == null:
		library = AnimationLibrary.new()
		_anim.add_animation_library(&"", library)
	for key: StringName in _grip_clip_cache.keys():
		if not library.has_animation(key):
			library.add_animation(key, _grip_clip_cache[key] as Animation)
		_clips[key] = key


## Frames [param from_frame] to [param to_frame] (1-based, 30 fps) of
## [param src] as a new clip, one key per frame. With [param loop_blend] > 0
## it loops: the end never reaches [param to_frame] and its last frames ease
## into the frames just before [param from_frame], so the wrap is seamless.
## [param speed] above 1 packs the same keys into a shorter clip.
static func _sub_clip(src: Animation, from_frame: float, to_frame: float, loop_blend: int,
		speed := 1.0) -> Animation:
	var a := (from_frame - 1.0) / FpGrips.FPS
	var frames := int(round(to_frame - from_frame))
	var span := float(frames) / FpGrips.FPS
	var clip := Animation.new()
	clip.length = span / speed
	clip.loop_mode = Animation.LOOP_LINEAR if loop_blend > 0 else Animation.LOOP_NONE
	var last := frames - 1 if loop_blend > 0 else frames
	for t in src.get_track_count():
		var kind := src.track_get_type(t)
		if kind != Animation.TYPE_POSITION_3D and kind != Animation.TYPE_ROTATION_3D \
				and kind != Animation.TYPE_SCALE_3D:
			continue
		var track := clip.add_track(kind)
		clip.track_set_path(track, src.track_get_path(t))
		clip.track_set_interpolation_type(track, src.track_get_interpolation_type(t))
		for i in last + 1:
			var at := a + float(i) / FpGrips.FPS
			var value: Variant = _sample(src, t, kind, at)
			var into := i - (frames - loop_blend)
			if loop_blend > 0 and into >= 0:
				var w := float(into + 1) / float(loop_blend + 1)
				var before: Variant = _sample(src, t, kind, at - span)
				if kind == Animation.TYPE_ROTATION_3D:
					value = (value as Quaternion).slerp(before as Quaternion, w)
				else:
					value = (value as Vector3).lerp(before as Vector3, w)
			clip.track_insert_key(track, float(i) / FpGrips.FPS / speed, value)
	return clip


static func _sample(src: Animation, track: int, kind: int, at: float) -> Variant:
	at = clampf(at, 0.0, src.length)
	match kind:
		Animation.TYPE_POSITION_3D:
			return src.position_track_interpolate(track, at)
		Animation.TYPE_ROTATION_3D:
			return src.rotation_track_interpolate(track, at)
		_:
			return src.scale_track_interpolate(track, at)


func has_grip_clips() -> bool:
	return _clips.has(&"pour_out") and _clips.has(&"hold_drink")


## Holding: the grip's hold loop. Eating / drinking: hold -> the use clip ->
## hold (at its end). Pouring: hold -> `pour_in` -> `pour_loop` (looped while
## wanted) -> `pour_out` -> hold. Any grip state leaves for the rest pose,
## the carry draw or the cigarette idle.
func _add_grip_states(stance: AnimationNodeStateMachine) -> void:
	if not has_grip_clips():
		return
	var y := 680
	for key: StringName in GRIP_STATES:
		stance.add_node(String(key), _anim_node(key), Vector2(80 + (y % 3) * 240, y))
		y += 60
	var bases: Array[String] = ["rest", "hold", "guard", "guard_out", "carry_out"]
	if has_cig_clips():
		bases.append_array(["cig_idle", "cig_smoke"])
	for grip: int in FpGrips.HOLD_CLIP.keys():
		var hold: StringName = FpGrips.HOLD_CLIP[grip]
		# The way back from its own bite or pour plays to the end (below).
		var own: StringName = &"pour_out" if grip == FpGrips.Grip.JERRYCAN \
			else FpGrips.USE_CLIP.get(grip, &"")
		for from: String in bases:
			stance.add_transition(from, String(hold), _trans(grip_blend, false, false))
		for from: StringName in GRIP_STATES:
			if from != hold and from != own:
				stance.add_transition(String(from), String(hold), _trans(grip_blend, false, false))
	for grip: int in FpGrips.USE_CLIP.keys():
		var hold := String(FpGrips.HOLD_CLIP[grip])
		var use := String(FpGrips.USE_CLIP[grip])
		stance.add_transition(hold, use, _trans(grip_blend, false, false))
		# The use clip ends on the hold's first frame.
		stance.add_transition(use, hold, _trans(0.05, true, true))
	stance.add_transition("hold_jerrycan", "pour_in", _trans(grip_blend, false, false))
	stance.add_transition("pour_in", "pour_loop", _trans(0.0, true, true))
	stance.add_transition("pour_loop", "pour_out", _trans(0.12, false, false))
	stance.add_transition("pour_out", "hold_jerrycan", _trans(0.05, true, true))
	for from: StringName in GRIP_STATES:
		stance.add_transition(String(from), "rest", _trans(grip_leave_blend, false, false))
		stance.add_transition(String(from), "carry_draw", _trans(0.05, false, false))
		if has_cig_clips():
			stance.add_transition(String(from), "cig_idle", _trans(cig_blend, false, false))


## The local quick slot's food, drink or jerry can ([method HandHolder.set_item]),
## or &"" for none: the arms come up in the item's grip with its model on the
## socket. False when [param id] has no grip (the hand shows it instead).
func set_grip_item(id: StringName) -> bool:
	var grip: int = FpGrips.grip_of(id) if has_grip_clips() else FpGrips.Grip.NONE
	if grip == FpGrips.Grip.NONE:
		id = &""
	if id == _grip_item:
		return grip != FpGrips.Grip.NONE
	_end_grip_use(false)
	var had := _grip != FpGrips.Grip.NONE
	_grip = grip
	_grip_item = id
	_drop_leaving_prop()
	if _grip_prop != null:
		if had and grip == FpGrips.Grip.NONE and visible and _equipped:
			# The last one eaten: the hold sinks out of view with it still in
			# the fingers, then the rest pose (no pop of the model).
			_leaving_prop = _grip_prop
			_lower_left = LOWER_SECONDS
		else:
			_grip_prop.queue_free()
		_grip_prop = null
	if grip == FpGrips.Grip.NONE:
		return false
	var socket := _grip_socket(grip)
	var item := ItemDB.get_item(id)
	var model := Placeholder.socket_visual_for(item) if socket != null else null
	if model != null:
		model.transform = FpGrips.item_transform(id)
		for node: Node in model.find_children("*", "GeometryInstance3D", true, false):
			(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		socket.add_child(model)
		_grip_prop = model
	if visible:
		_raise_left = RAISE_SECONDS
	return true


## The held grip item, &"" for none.
func grip_item() -> StringName:
	return _grip_item


func grip() -> int:
	return _grip


## The item model riding the socket (null without one).
func grip_prop() -> Node3D:
	return _grip_prop


## True when the arms show [param id] in its grip right now.
func holds_grip_item(id: StringName) -> bool:
	return id != &"" and id == _grip_item and visible and _tree != null and _tree.active


## One bite or drink of the held item. False when the arms are not up in an
## eat / drink grip or already busy.
func play_grip_use() -> bool:
	if not FpGrips.is_consume_grip(_grip) or _grip_phase != 0:
		return false
	if not visible or _tree == null or not _tree.active or _carrying:
		return false
	var playback := _stance()
	if playback == null:
		return false
	_grip_phase = 1
	_grip_wait = 0.0
	playback.travel(String(FpGrips.USE_CLIP[_grip]))
	return true


## A bite, a drink or a pour is on screen.
func is_grip_busy() -> bool:
	return _grip_phase != 0


## Playhead of the eat / drink clip in seconds; -1 when it is not playing.
func grip_use_time() -> float:
	var playback := _stance()
	if playback == null or not FpGrips.USE_CLIP.has(_grip) \
			or playback.get_current_node() != FpGrips.USE_CLIP[_grip]:
		return -1.0
	return playback.get_current_play_position()


## Cuts a bite, drink or pour short (slot switched): back to the hold, with
## no [signal grip_use_finished].
func cancel_grip_use() -> void:
	if _grip_phase == 0:
		return
	_end_grip_use(false)
	var playback := _stance()
	if playback != null and _grip != FpGrips.Grip.NONE and visible and _tree != null and _tree.active:
		# A cut, not a travel: the way back from the clip waits for its end.
		playback.start(String(FpGrips.HOLD_CLIP[_grip]))


func _end_grip_use(notify: bool) -> void:
	if _grip_phase == 0:
		return
	_grip_phase = 0
	_grip_wait = 0.0
	_pour_left_hold = false
	_pour_tipped = 0.0
	if notify:
		grip_use_finished.emit()


func _drop_leaving_prop() -> void:
	_lower_left = 0.0
	if _leaving_prop != null:
		_leaving_prop.queue_free()
		_leaving_prop = null


## The owner keeps LMB on a car with the gas can or on a pot with the water can.
func _pour_wanted() -> bool:
	var p := _owner_player()
	return p != null and (GasCan.is_pouring_local(p) or CanabisActions.is_watering_local(p))


## Keeps the stance in the held item's grip and walks a bite, a drink or a
## pour through its states.
func _tick_grip(delta: float) -> void:
	if not has_grip_clips():
		return
	var playback := _stance()
	if playback == null:
		return
	if _lower_left > 0.0:
		_lower_left -= delta
		if _lower_left > 0.0:
			return
		# Out of view: straight to the rest pose (a blend would bring the
		# hold back up first).
		_drop_leaving_prop()
		if _grip == FpGrips.Grip.NONE and not _carrying:
			playback.start("rest")
		return
	var node := playback.get_current_node()
	var in_grip := GRIP_STATES.has(node)
	var want := _grip != FpGrips.Grip.NONE and not _carrying and _carry_out_left <= 0.0
	var hold: StringName = FpGrips.HOLD_CLIP.get(_grip, &"")
	if want:
		var mine: bool = node == hold or node == FpGrips.USE_CLIP.get(_grip, &"") \
			or (_grip == FpGrips.Grip.JERRYCAN and POUR_STATES.has(node))
		if not mine and not String(node).begins_with("carry"):
			playback.travel(String(hold))
	elif in_grip and not _carrying and _grip == FpGrips.Grip.NONE:
		playback.travel("rest")
	if _grip_prop != null:
		_grip_prop.visible = in_grip
	match _grip_phase:
		1:
			_grip_wait += delta
			if node == FpGrips.USE_CLIP.get(_grip, &""):
				_grip_phase = 2
			elif _grip_wait > 0.5:
				_end_grip_use(true)
		2:
			if node != FpGrips.USE_CLIP.get(_grip, &""):
				_end_grip_use(true)
		3:
			_tick_pour(playback, node, delta)
	if _grip_phase == 0 and _grip == FpGrips.Grip.JERRYCAN and node == hold and want and _pour_wanted():
		_grip_phase = 3
		_pour_left_hold = false
		_pour_tipped = 0.0
		_grip_wait = 0.0
		playback.travel("pour_in")


## Lift, then the tipped loop while the pour is wanted (at least
## [constant FpGrips.POUR_MIN_TIPPED]), then back to the hold.
func _tick_pour(playback: AnimationNodeStateMachinePlayback, node: StringName, delta: float) -> void:
	if POUR_STATES.has(node):
		_pour_left_hold = true
		_grip_wait = 0.0
	if node == &"pour_loop":
		_pour_tipped += delta
		if not _pour_wanted() and _pour_tipped >= FpGrips.POUR_MIN_TIPPED:
			playback.travel("pour_out")
		return
	if node != &"hold_jerrycan":
		if not POUR_STATES.has(node):
			# A carry or the rest pose took over.
			_end_grip_use(true)
		return
	if not _pour_left_hold:
		_grip_wait += delta
		if _grip_wait > 0.5:
			_end_grip_use(true)
		return
	# Back at the hold: pour again while still wanted, else done.
	if _pour_wanted():
		_pour_left_hold = false
		_pour_tipped = 0.0
		_grip_wait = 0.0
		playback.travel("pour_in")
	else:
		_end_grip_use(true)


func _grip_socket(grip: int) -> Node3D:
	if _skel == null:
		return null
	if _grip_sockets.is_empty():
		var bone := String(FpGrips.BONE)
		if _skel.find_bone(bone) < 0:
			push_warning("ArmsViewmodel: no bone %s for the grip sockets" % bone)
			return null
		var mount := BoneAttachment3D.new()
		mount.name = "GripMountR"
		mount.bone_name = bone
		_skel.add_child(mount)
		for key: int in FpGrips.SOCKETS.keys():
			var node := Node3D.new()
			node.name = "Socket_%s" % FpGrips.Grip.keys()[key]
			node.transform = FpGrips.SOCKETS[key] as Transform3D
			mount.add_child(node)
			_grip_sockets[key] = node
	return _grip_sockets.get(grip) as Node3D


# --------------------------------------------------------------------------
# Knife ([constant KNIFE_FITS])
# --------------------------------------------------------------------------

## Cuts the two swings ([constant KNIFE_HIT_CUTS]) out of Arms.glb's clips at
## [constant KNIFE_HIT_SPEED]. Once per session; every arms viewmodel shares them.
func _graft_knife_clips() -> void:
	if _anim == null or not _clips.has(&"knife_draw") or not _clips.has(&"knife_idle"):
		return
	if _knife_clip_cache.is_empty():
		var cuts := {}
		for key: StringName in KNIFE_HIT_CUTS.keys():
			var cut: Array = KNIFE_HIT_CUTS[key]
			var src := _anim.get_animation(_clips.get(cut[0], &"")) if _clips.has(cut[0]) else null
			if src == null:
				push_warning("ArmsViewmodel: no %s on Arms.glb" % cut[0])
				return
			cuts[key] = _sub_clip(src, float(cut[1]), float(cut[2]), 0, KNIFE_HIT_SPEED)
		_knife_clip_cache = cuts
	var library := _anim.get_animation_library(&"") if _anim.has_animation_library(&"") else null
	if library == null:
		library = AnimationLibrary.new()
		_anim.add_animation_library(&"", library)
	for key: StringName in _knife_clip_cache.keys():
		if not library.has_animation(key):
			library.add_animation(key, _knife_clip_cache[key] as Animation)
		_clips[key] = key


func has_knife_clips() -> bool:
	for key: StringName in KNIFE_STATES:
		if not _clips.has(key):
			return false
	return true


## True when [param id] is held by the arms in first person ([constant KNIFE_FITS]).
static func is_fp_knife(id: StringName) -> bool:
	return KNIFE_FITS.has(id)


## Seconds from a click to the blade striking (both swings): the server lands
## the knife's blow then ([method CombatController._server_attack]); 0 for
## any other item (its blow lands on the click).
static func strike_seconds(id: StringName) -> float:
	if not is_fp_knife(id):
		return 0.0
	return KNIFE_HIT_FRAMES / FpGrips.FPS / KNIFE_HIT_SPEED


## `knife_draw` -> `knife_idle` (loop) -> a swing -> `knife_idle`; a click in
## a swing cuts to the other one. Every knife state leaves for the rest pose,
## the carry draw, the cigarette idle or a grip hold. Travel-only
## transitions, so each move cross-fades.
func _add_knife_states(stance: AnimationNodeStateMachine) -> void:
	if not has_knife_clips():
		return
	var x := 80
	for key: StringName in KNIFE_STATES:
		stance.add_node(String(key), _anim_node(key), Vector2(x, 1400))
		x += 240
	var others: Array[String] = ["rest", "hold", "guard", "guard_out", "carry_out"]
	if has_cig_clips():
		others.append_array(["cig_idle", "cig_smoke"])
	if has_grip_clips():
		for key: StringName in GRIP_STATES:
			others.append(String(key))
	for from: String in others:
		stance.add_transition(from, "knife_draw", _travel_trans(stance_xfade))
	# The draw ends on the idle's first frame, a swing too.
	stance.add_transition("knife_draw", "knife_idle", _trans(0.05, true, true))
	for hit: String in ["knife_hit_1", "knife_hit_2"]:
		stance.add_transition("knife_draw", hit, _travel_trans(0.05))
		stance.add_transition("knife_idle", hit, _travel_trans(0.05))
		stance.add_transition(hit, "knife_idle", _trans(0.05, true, true))
	stance.add_transition("knife_hit_1", "knife_hit_2", _travel_trans(0.08))
	stance.add_transition("knife_hit_2", "knife_hit_1", _travel_trans(0.08))
	for key: StringName in KNIFE_STATES:
		var from := String(key)
		stance.add_transition(from, "rest", _travel_trans(stance_xfade))
		stance.add_transition(from, "carry_draw", _travel_trans(0.05))
		if has_cig_clips():
			stance.add_transition(from, "cig_idle", _travel_trans(cig_blend))
		if has_grip_clips():
			for hold: StringName in FpGrips.HOLD_CLIP.values():
				stance.add_transition(from, String(hold), _travel_trans(grip_blend))


## A transition [method AnimationNodeStateMachinePlayback.travel] takes (with
## its cross-fade); never taken by itself.
func _travel_trans(xfade: float) -> AnimationNodeStateMachineTransition:
	var trans := _trans(xfade, false, false)
	trans.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_ENABLED
	return trans


## The local quick slot's blade ([constant KNIFE_FITS]), or &"" for none: the
## arms draw it and hold it in `knife_idle` with the model on
## [constant KNIFE_SOCKET]. False when [param id] is not held this way (the
## hand shows it instead).
func set_knife_item(id: StringName) -> bool:
	if not is_fp_knife(id) or not has_knife_clips() or _skel == null:
		id = &""
	if id == _knife_item:
		return id != &""
	_knife_item = id
	_knife_next = &"knife_hit_1"
	if _knife_prop != null:
		_knife_prop.queue_free()
		_knife_prop = null
	if id == &"":
		return false
	var socket := _ensure_knife_socket()
	var model := Placeholder.visual_for(ItemDB.get_item(id)) if socket != null else null
	if model != null:
		var size := float(KNIFE_FITS[id])
		model.transform = Transform3D(Basis.from_scale(Vector3.ONE * size), -KNIFE_HANDLE_MID * size)
		for node: Node in model.find_children("*", "GeometryInstance3D", true, false):
			(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		model.visible = false
		socket.add_child(model)
		_knife_prop = model
	return true


func knife_item() -> StringName:
	return _knife_item


## The blade model on the hand (null without one).
func knife_prop() -> Node3D:
	return _knife_prop


## The socket the blade rides ([constant KNIFE_SOCKET] on [constant KNIFE_BONE]).
func knife_socket() -> Node3D:
	return _knife_socket


## True when the arms show [param id] as the knife right now.
func holds_knife_item(id: StringName) -> bool:
	return id != &"" and id == _knife_item and visible and _tree != null and _tree.active


## The current knife state (`knife_draw`, `knife_idle`, `knife_hit_1`,
## `knife_hit_2`), &"" outside them.
func knife_state() -> StringName:
	var playback := _stance()
	if playback == null:
		return &""
	var node := playback.get_current_node()
	return node if KNIFE_STATES.has(node) else &""


## One swing of the held knife: `knife_hit_1` and `knife_hit_2` take turns.
## False when the arms do not show the knife.
func play_knife_hit() -> bool:
	if not holds_knife_item(_knife_item) or _carrying:
		return false
	var playback := _stance()
	if playback == null:
		return false
	var hit := _knife_next
	_knife_next = &"knife_hit_2" if hit == &"knife_hit_1" else &"knife_hit_1"
	playback.travel(String(hit))
	return true


func _ensure_knife_socket() -> Node3D:
	if _knife_socket != null or _skel == null:
		return _knife_socket
	if _skel.find_bone(String(KNIFE_BONE)) < 0:
		push_warning("ArmsViewmodel: no bone %s for the knife" % KNIFE_BONE)
		return null
	var mount := BoneAttachment3D.new()
	mount.name = "KnifeMountR"
	mount.bone_name = String(KNIFE_BONE)
	_skel.add_child(mount)
	_knife_socket = Node3D.new()
	_knife_socket.name = "Socket_Knife"
	_knife_socket.transform = KNIFE_SOCKET
	mount.add_child(_knife_socket)
	return _knife_socket


## Keeps the stance on the knife clips while one is held (the draw first)
## and shows the blade only there.
func _tick_knife() -> void:
	if not has_knife_clips():
		return
	var playback := _stance()
	if playback == null:
		return
	var node := playback.get_current_node()
	var in_knife := KNIFE_STATES.has(node)
	var want := _knife_item != &"" and not _carrying and _carry_out_left <= 0.0
	if want and not in_knife and not String(node).begins_with("carry"):
		playback.travel("knife_draw")
	elif not want and in_knife and not _carrying and not _cig_held and _grip == FpGrips.Grip.NONE:
		playback.travel("rest")
	if _knife_prop != null:
		_knife_prop.visible = in_knife and _knife_item != &""


## A copy of clip [param key] with every key mirrored in time, added next to
## it as "<clip>_reverse". Falls back to the clip itself.
func _reversed_clip(key: StringName) -> StringName:
	var source_name: StringName = _clips.get(key, _clips.get(&"rest", &""))
	if _anim == null or source_name == &"" or not _anim.has_animation(source_name):
		return source_name
	var reversed_name := StringName(String(source_name).get_file() + "_reverse")
	if _anim.has_animation(reversed_name):
		return reversed_name
	var source := _anim.get_animation(source_name)
	var clip := Animation.new()
	clip.length = source.length
	clip.loop_mode = Animation.LOOP_NONE
	for t in source.get_track_count():
		var kind := source.track_get_type(t)
		var track := clip.add_track(kind)
		clip.track_set_path(track, source.track_get_path(t))
		clip.track_set_interpolation_type(track, source.track_get_interpolation_type(t))
		for k in source.track_get_key_count(t):
			var at := source.length - source.track_get_key_time(t, k)
			clip.track_insert_key(track, at, source.track_get_key_value(t, k),
				source.track_get_key_transition(t, k))
	var library := _anim.get_animation_library(&"")
	if library == null:
		library = AnimationLibrary.new()
		_anim.add_animation_library(&"", library)
	library.add_animation(reversed_name, clip)
	return reversed_name


## Follows the owner's hands every frame: start the draw the moment a prop is
## held, play it back when they let go.
func _sync_carry(delta: float) -> void:
	var p := _owner_player()
	if _carry_out_left > 0.0:
		_carry_out_left = maxf(0.0, _carry_out_left - delta)
		if _carry_out_left <= 0.0 and p != null:
			# The hands are down: the quick slot item comes back now.
			p._apply_view_mode()
	var want := p != null and p.is_local and p.carry != null and p.carry.shows_carry_arms()
	if want == _carrying:
		return
	_carrying = want
	if want:
		_carry_out_left = 0.0
		_abort_oneshot()
		if visible:
			_travel(&"carry_draw")
		return
	if not visible:
		return
	_carry_out_left = _clip_length(&"carry_draw") / maxf(carry_out_speed, 0.1)
	_travel(&"carry_out")


## True while the carry pose is on screen (drawing up or holding).
func shows_carry_pose() -> bool:
	return visible and _carrying


## True while the hands are still lowering after letting go of a prop.
func is_letting_go() -> bool:
	# _carrying is still set the instant the prop leaves the hands (this
	# node catches up on its next frame).
	return visible and (_carry_out_left > 0.0 or _carrying)


func _travel(state: StringName) -> void:
	if _tree == null:
		return
	_tree.set("parameters/stance/carry_out/speed/scale", carry_out_speed)
	var playback := _stance()
	if playback != null:
		playback.travel(String(state))


func _clip_length(key: StringName) -> float:
	if _anim == null or not _clips.has(key):
		return 0.2
	var clip := _anim.get_animation(_clips[key])
	return clip.length if clip != null else 0.2


## First person with the hands on screen ([method Player.fp_hands_allowed]).
func _fp_allowed() -> bool:
	var p := _owner_player()
	return p != null and p.is_local and p.fp_hands_allowed()


func _owner_player() -> Player:
	if _player != null and is_instance_valid(_player):
		return _player
	var node: Node = get_parent()
	while node != null:
		if node is Player:
			_player = node as Player
			return _player
		node = node.get_parent()
	return null


func _anim_node(key: StringName) -> AnimationNodeAnimation:
	var node := AnimationNodeAnimation.new()
	node.animation = String(_clips.get(key, _clips.get(&"rest", &"")))
	return node


func _stance() -> AnimationNodeStateMachinePlayback:
	if _tree == null:
		return null
	return _tree.get("parameters/stance/playback") as AnimationNodeStateMachinePlayback


func _stance_name() -> String:
	var playback := _stance()
	if playback == null:
		return "rest"
	return playback.get_current_node()


func _tick_stance(delta: float) -> void:
	var playback := _stance()
	if playback == null:
		return
	var node := playback.get_current_node()
	if node == "guard" and not _busy:
		_guard_left -= delta
		if _guard_left <= 0.0:
			playback.travel("guard_out")


func _pick_pair(a: StringName, b: StringName) -> StringName:
	var has_a := _clips.has(a)
	var has_b := _clips.has(b)
	if has_a and has_b:
		return a if randf() < 0.5 else b
	if has_a:
		return a
	if has_b:
		return b
	return &""


func _play_oneshot(key: StringName) -> bool:
	if _tree == null or not _tree.active:
		return false
	if not _clips.has(key):
		return false
	if _shot != null:
		_shot.fadein_time = oneshot_fade_in
	_tree.set("parameters/action/transition_request", String(key))
	_tree.set("parameters/shot/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)
	_tree.advance(0.0)
	_busy = true
	_oneshot = key
	return true


func _abort_oneshot() -> void:
	if _tree == null:
		return
	_tree.set("parameters/shot/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_ABORT)
	_busy = false
	_oneshot = &""


func _apply_look_sway(delta: float) -> void:
	var target := Vector3(
		clampf(-_look_delta.x, -1.0, 1.0) * sway_amount,
		clampf(_look_delta.y, -1.0, 1.0) * sway_amount,
		0.0)
	_sway_offset = _sway_offset.lerp(target, 1.0 - exp(-sway_speed * delta))
	_look_delta = _look_delta.lerp(Vector2.ZERO, 1.0 - exp(-sway_return * delta))
	position = _rest_position + _sway_offset
	rotation = _rest_rotation + Vector3(-_sway_offset.y, _sway_offset.x, -_sway_offset.x * 0.4) * sway_rotation
	if _raise_left > 0.0:
		_raise_left = maxf(0.0, _raise_left - delta)
		# Eases up from below, like the hand's equip raise.
		var low := _raise_left / RAISE_SECONDS
		low *= low
		position.y -= RAISE_DROP * low
		rotation.x -= deg_to_rad(RAISE_PITCH) * low
	elif _lower_left > 0.0:
		# The last unit gone: the hold eases down out of view.
		var down := 1.0 - _lower_left / LOWER_SECONDS
		down *= down
		position.y -= RAISE_DROP * down
		rotation.x -= deg_to_rad(RAISE_PITCH) * down


func _reset_sway() -> void:
	_look_delta = Vector2.ZERO
	_sway_offset = Vector3.ZERO
	position = _rest_position
	rotation = _rest_rotation


func _set_tree_active(on: bool, start: StringName = &"rest") -> void:
	_busy = false
	_oneshot = &""
	_guard_left = 0.0
	if not on:
		_reset_sway()
	if _tree == null:
		if _anim != null and not on:
			_anim.stop()
		return
	if on:
		_tree.active = true
		_tree.set("parameters/stance/carry_out/speed/scale", carry_out_speed)
		var playback := _stance()
		if playback != null:
			playback.start(String(start))
	else:
		_tree.active = false
		if _anim != null:
			_anim.stop()


## The arms take the skin part of the body's look material
## ([method CharacterLook.skin_material]); the tone is per mesh.
func _style_meshes() -> void:
	var tex := load(ARM_ALBEDO) as Texture2D
	_skin_meshes.clear()
	# Arms.glb only: the cigarette props ride bone sockets under it later.
	var root: Node = _model if _model != null else self
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null:
			continue
		if tex != null:
			mi.material_override = CharacterLook.skin_material(tex, ARM_SKIN_GAIN)
			_skin_meshes.append(mi)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	set_skin_tone(_skin_tone)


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
