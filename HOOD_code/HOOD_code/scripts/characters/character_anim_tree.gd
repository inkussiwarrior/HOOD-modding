class_name CharacterAnimTree
extends RefCounted

## One shared animation graph for every rig that uses the BaseCharacterPSX
## skeleton (players, NPCs, cops, previews). Nothing here knows about input,
## AI or gameplay: callers set a few goals and [method update] eases every
## blend weight toward them, so no state ever hard-cuts to another clip.
##
## Graph (all Blend2 / BlendSpace inputs, evaluated bottom-up):
##
##   gait          BlendSpace1D  idle @0 . walk @1 . jog @2
##   crouch_gait   BlendSpace1D  crouchIdle @0 . crouchWalk @1
##   crouch        Blend2        gait -> crouch_gait      (stand / crouch)
##   air           Blend2        crouch -> fall           (grounded / airborne)
##   time_scale    TimeScale     per-clip speed of the locomotion above (poses
##                               and weapon layers play at native speed)
##   pose_a/pose_b Animation     two slots so pose -> pose cross-fades
##   pose          Blend2        locomotion -> pose       (sit, talk, phone, ...)
##   skate_sm      StateMachine  idle . push . jump . air . land (players only,
##                               built when the `skate_*` clips are given), and
##                               flip when its clip is there
##   skate         Blend2        pose -> skate_sm         (on foot / on the board)
##   hold_r        Blend2 + bone filter (right arm)  third-person holds: food,
##   hold_l        Blend2 + bone filter (left arm)   drink, carry, cue ([method
##   hold_head     Blend2 + bone filter (head)       set_hold]); each side has its
##                               own clip node (all three play the same clip) and
##                               a TimeSeek so a one-shot (drink, eat) restarts
##   overlay_torso Blend2 + bone filter (head)   pistol / shotgun hold
##   overlay_arms  Blend2 + bone filter (arms)   pistol / shotgun hold, smoke
##
## Weapon overlays stay on top of everything, so a gun pose still applies while
## walking, crouching, falling or sitting. The hold layers sit under them: a
## gun or a cigarette in the same hand wins.

const P_GAIT := &"parameters/gait/blend_position"
const P_CROUCH_GAIT := &"parameters/crouch_gait/blend_position"
const P_CROUCH := &"parameters/crouch/blend_amount"
const P_AIR := &"parameters/air/blend_amount"
const P_SCALE := &"parameters/time_scale/scale"
const P_POSE_MIX := &"parameters/pose_mix/blend_amount"
const P_POSE := &"parameters/pose/blend_amount"
const P_TORSO := &"parameters/overlay_torso/blend_amount"
const P_ARMS := &"parameters/overlay_arms/blend_amount"
const P_SKATE := &"parameters/skate/blend_amount"
const P_SKATE_PLAYBACK := &"parameters/skate_sm/playback"
const P_SKATE_PUSH_SCALE := &"parameters/skate_sm/push/scale/scale"
const P_SKATE_JUMP_SEEK := &"parameters/skate_sm/jump/seek/seek_request"
const P_SKATE_JUMP_SCALE := &"parameters/skate_sm/jump/scale/scale"
## Hold layers: node name prefix per side (`<side>`, `<side>_clip`, `<side>_seek`).
const HOLD_SIDES: Array[StringName] = [&"hold_r", &"hold_l", &"hold_head"]
const P_HOLD_BLEND: Array[StringName] = [
	&"parameters/hold_r/blend_amount", &"parameters/hold_l/blend_amount", &"parameters/hold_head/blend_amount",
]
const P_HOLD_SEEK: Array[StringName] = [
	&"parameters/hold_r_seek/seek_request", &"parameters/hold_l_seek/seek_request",
	&"parameters/hold_head_seek/seek_request",
]

## Skate states (state machine node names). `idle` <-> `push` cross-fade,
## `jump` runs into `air` at its end, `land` into `idle`.
const SKATE_STATES: Array[StringName] = [&"idle", &"push", &"jump", &"air", &"land"]
## Cross-fade seconds per skate transition ([from, to, seconds, at_end]).
## `at_end` rows wait for the clip to finish and fire on their own.
const SKATE_LINKS: Array = [
	[&"idle", &"push", 0.25, false], [&"push", &"idle", 0.3, false],
	[&"idle", &"jump", 0.08, false], [&"push", &"jump", 0.14, false],
	[&"land", &"jump", 0.1, false],
	[&"jump", &"air", 0.06, true], [&"jump", &"land", 0.1, false],
	[&"idle", &"air", 0.2, false], [&"push", &"air", 0.2, false],
	[&"air", &"land", 0.06, false], [&"air", &"idle", 0.25, false],
	[&"land", &"idle", 0.08, true], [&"land", &"push", 0.2, false],
]

## Trick states, each built only when its `skate_*` clip is given: `flip` (a
## kickflip) runs into `air` at its end.
const SKATE_TRICKS: Array[StringName] = [&"flip"]
## Their links, same rows; a row whose either end is not built is skipped.
const SKATE_TRICK_LINKS: Array = [
	[&"jump", &"flip", 0.05, false], [&"air", &"flip", 0.08, false],
	[&"flip", &"air", 0.1, true], [&"flip", &"land", 0.08, false],
	[&"flip", &"idle", 0.2, false],
]

## Gait axis: 0 idle, 1 walk, 2 jog.
const GAIT_IDLE := 0.0
const GAIT_WALK := 1.0
const GAIT_JOG := 2.0

## Seconds for a blend to settle (about 95 %). Set before / between updates.
var gait_seconds := 0.25
var stance_seconds := 0.2
var air_seconds := 0.15
var pose_seconds := 0.3
var overlay_seconds := 0.12
var skate_seconds := 0.2

## Playback speed per clip. The graph blends these with the same weights as
## the clips, so a speed change never jumps.
var idle_speed := 1.0
var walk_speed := 1.0
var jog_speed := 1.0
var crouch_idle_speed := 1.0
var crouch_walk_speed := 1.0
var fall_speed := 1.0

## Goals. Callers write these; [method update] chases them.
var gait_goal := 0.0
var crouch_goal := 0.0
var air_goal := 0.0
var torso_goal := 0.0
var arms_goal := 0.0
## 1 on the board. [member skate_state] is the state the machine travels to.
var skate_goal := 0.0
var skate_state: StringName = &"idle"
## Playback speed of the push loop (the foot's ground speed, see [CharacterVisual]).
var skate_push_scale := 1.0
## Charging an ollie: the jump clip holds at this many seconds (the knees
## bending before the pop). Below 0 the clip plays on from wherever it is.
var skate_hold := -1.0
## Hold layer goals (0-1): right arm, left arm, head. See [method set_hold].
var hold_r_goal := 0.0
var hold_l_goal := 0.0
var hold_head_goal := 0.0

var tree: AnimationTree
var player: AnimationPlayer
var skeleton: Skeleton3D

var _gait := 0.0
var _crouch := 0.0
var _air := 0.0
var _pose := 0.0
var _mix := 0.0
var _mix_goal := 0.0
var _torso := 0.0
var _arms := 0.0
var _skate := 0.0
var _skate_built := false
## The trick states the skate machine has ([constant SKATE_TRICKS]).
var _skate_tricks: Array[StringName] = []
var _hold_built := false
## Eased weights of the hold layers (right arm, left arm, head).
var _hold_w := PackedFloat32Array([0.0, 0.0, 0.0])
var _hold_nodes: Array[AnimationNodeAnimation] = []
## The clip the hold layers play now, and the one wanted next.
var _hold_clip_now: StringName = &""
var _hold_want: StringName = &""
## The next swap to [member _hold_want] cuts straight over (and restarts it)
## instead of fading the layers out first.
var _hold_cut := false
var _hold_restart := false
## Seconds into the clip the next swap starts at ([method set_hold] `start`).
var _hold_start := 0.0
## The state last sent to the machine (travel only on a change).
var _skate_sent: StringName = &""

var _idle_node: AnimationNodeAnimation
var _upper_torso: AnimationNodeAnimation
var _upper_arms: AnimationNodeAnimation
var _pose_nodes: Array[AnimationNodeAnimation] = []
var _slot_clip: Array[StringName] = [&"", &""]
var _slot := 0
var _pose_want: StringName = &""
var _hold_clip: StringName = &""
var _written: Dictionary = {}
## [method update] found everything at rest; the goals it rested on.
var _settled := false
var _kept_goals := Vector4()
var _kept_goals2 := Vector4()
var _kept_head := 0.0
var _kept_pose: StringName = &""
var _kept_hold: StringName = &""


## Builds the graph on [param anim_tree]. [param clips] maps `idle`, `walk`,
## `jog`, `crouch_idle`, `crouch_walk`, `fall`, `hold`, and optionally `shoot`,
## `shotgun_hold`, `shotgun_shoot` to clip names on [param anim_player].
## Only `idle` is required; the rest fall back to it. Weapon clip names are
## also used to build the torso / arm overlay filters.
## [param filter_bones] lists the bone names the `torso` and `arms` weapon
## layers may write (see [constant CharacterVisual.TORSO_BONES]).
## [param hold_bones] (right arm, left arm, head) builds the hold layers when
## `clips` has `tp_holds` (an Array of the hold clip names, used for the filters).
func build(anim_tree: AnimationTree, anim_player: AnimationPlayer, skel: Skeleton3D,
		clips: Dictionary, torso_bones: PackedStringArray, arm_bones: PackedStringArray,
		hold_bones: Array = []) -> bool:
	tree = anim_tree
	player = anim_player
	skeleton = skel
	_written.clear()
	_settled = false
	var idle: StringName = clips.get(&"idle", &"")
	if tree == null or player == null or idle == &"":
		return false
	var walk: StringName = _or(clips.get(&"walk", &""), clips.get(&"jog", &""), idle)
	var jog: StringName = _or(clips.get(&"jog", &""), walk, idle)
	var crouch_idle: StringName = _or(clips.get(&"crouch_idle", &""), idle, idle)
	var crouch_walk: StringName = _or(clips.get(&"crouch_walk", &""), walk, idle)
	var fall: StringName = _or(clips.get(&"fall", &""), idle, idle)
	_hold_clip = clips.get(&"hold", &"")
	var upper: StringName = _hold_clip if _hold_clip != &"" else idle
	var filter_clips: Array[StringName] = []
	for key: StringName in [&"hold", &"shoot", &"shotgun_hold", &"shotgun_shoot"]:
		var clip_name: StringName = clips.get(key, &"")
		if clip_name != &"":
			filter_clips.append(clip_name)

	_idle_node = _anim(idle)
	var walk_node := _anim(walk)
	var jog_node := _anim(jog)
	_phase_lock(walk_node, walk, jog_node, jog)
	var gait_space := _space(GAIT_JOG)
	gait_space.add_blend_point(_idle_node, GAIT_IDLE, -1, &"idle")
	gait_space.add_blend_point(walk_node, GAIT_WALK, -1, &"walk")
	gait_space.add_blend_point(jog_node, GAIT_JOG, -1, &"jog")
	var crouch_space := _space(GAIT_WALK)
	crouch_space.add_blend_point(_anim(crouch_idle), GAIT_IDLE, -1, &"idle")
	crouch_space.add_blend_point(_anim(crouch_walk), GAIT_WALK, -1, &"walk")

	var stance := _blend2(false)
	var air := _blend2(false)
	var scale_node := AnimationNodeTimeScale.new()
	_pose_nodes = [_anim(idle), _anim(idle)]
	_slot_clip = [idle, idle]
	var pose_mix := _blend2(false)
	var pose := _blend2(false)
	_upper_torso = _anim(upper)
	_upper_arms = _anim(upper)
	var torso := _blend2(true)
	var arms := _blend2(true)
	# Pistol hold is a static pose. Its arm tracks can be stripped on import,
	# so the filter has to see shotgun hold / fire too or those clips vanish.
	_filter_bones(torso, torso_bones, filter_clips)
	_filter_bones(arms, arm_bones, filter_clips)

	var skate_sm := _skate_machine(clips)
	_skate_built = skate_sm != null
	var hold_clips: Array[StringName] = []
	for clip_name: Variant in clips.get(&"tp_holds", []):
		if StringName(clip_name) != &"" and player.has_animation(StringName(clip_name)):
			hold_clips.append(StringName(clip_name))
	_hold_built = not hold_clips.is_empty() and hold_bones.size() == HOLD_SIDES.size()
	_hold_nodes.clear()
	_hold_clip_now = hold_clips[0] if _hold_built else &""
	_hold_want = _hold_clip_now

	var root := AnimationNodeBlendTree.new()
	root.resource_name = "CharacterLocomotionOverlay"
	root.add_node("gait", gait_space, Vector2(40, 40))
	root.add_node("crouch_gait", crouch_space, Vector2(40, 160))
	root.add_node("crouch", stance, Vector2(260, 80))
	root.add_node("fall", _anim(fall), Vector2(260, 220))
	root.add_node("air", air, Vector2(460, 120))
	root.add_node("time_scale", scale_node, Vector2(640, 120))
	root.add_node("pose_a", _pose_nodes[0], Vector2(460, 300))
	root.add_node("pose_b", _pose_nodes[1], Vector2(460, 400))
	root.add_node("pose_mix", pose_mix, Vector2(640, 340))
	root.add_node("pose", pose, Vector2(820, 160))
	root.add_node("upper_torso", _upper_torso, Vector2(820, 300))
	root.add_node("upper_arms", _upper_arms, Vector2(820, 400))
	root.add_node("overlay_torso", torso, Vector2(1000, 160))
	root.add_node("overlay_arms", arms, Vector2(1180, 200))
	root.connect_node("crouch", 0, "gait")
	root.connect_node("crouch", 1, "crouch_gait")
	root.connect_node("air", 0, "crouch")
	root.connect_node("air", 1, "fall")
	root.connect_node("time_scale", 0, "air")
	root.connect_node("pose_mix", 0, "pose_a")
	root.connect_node("pose_mix", 1, "pose_b")
	root.connect_node("pose", 0, "time_scale")
	root.connect_node("pose", 1, "pose_mix")
	var below_overlays := "pose"
	if _skate_built:
		root.add_node("skate_sm", skate_sm, Vector2(820, 520))
		root.add_node("skate", _blend2(false), Vector2(1000, 420))
		root.connect_node("skate", 0, "pose")
		root.connect_node("skate", 1, "skate_sm")
		below_overlays = "skate"
	if _hold_built:
		var y := 640.0
		for i in HOLD_SIDES.size():
			var side := String(HOLD_SIDES[i])
			var clip_node := _anim(_hold_clip_now)
			_hold_nodes.append(clip_node)
			var blend := _blend2(false)
			_filter_bones(blend, hold_bones[i] as PackedStringArray, hold_clips)
			root.add_node(side + "_clip", clip_node, Vector2(820, y))
			root.add_node(side + "_seek", AnimationNodeTimeSeek.new(), Vector2(1000, y))
			root.add_node(side, blend, Vector2(1180, y - 60))
			root.connect_node(side + "_seek", 0, side + "_clip")
			root.connect_node(side, 0, below_overlays)
			root.connect_node(side, 1, side + "_seek")
			below_overlays = side
			y += 120.0
	root.connect_node("overlay_torso", 0, below_overlays)
	root.connect_node("overlay_torso", 1, "upper_torso")
	root.connect_node("overlay_arms", 0, "overlay_torso")
	root.connect_node("overlay_arms", 1, "upper_arms")
	root.connect_node("output", 0, "overlay_arms")

	tree.anim_player = tree.get_path_to(player)
	# Filters and clip tracks are both relative to the AnimationPlayer root.
	# If the tree uses a different root, Blend2 filters never match and the
	# weapon overlay is silently ignored (full idle / walk).
	var player_root := player.get_node_or_null(player.root_node)
	if player_root != null:
		tree.root_node = tree.get_path_to(player_root)
	tree.tree_root = root
	tree.active = true
	reset()
	return true


func is_built() -> bool:
	return tree != null and tree.tree_root is AnimationNodeBlendTree and _idle_node != null


## The graph has the skate layer (the five `skate_*` clips were given).
func has_skate() -> bool:
	return _skate_built


## The skate machine has [param state] (the five always, a trick when its clip
## was given).
func has_skate_state(state: StringName) -> bool:
	return _skate_built and (SKATE_STATES.has(state) or _skate_tricks.has(state))


## Skate state machine: idle and push (push through a TimeScale so its speed
## can follow the board), jump (through a TimeSeek and a TimeScale, so a held
## jump key can hold the crouch before the pop, [member skate_hold]), air and
## land, joined by [constant SKATE_LINKS]. Null when any skate clip is missing.
func _skate_machine(clips: Dictionary) -> AnimationNodeStateMachine:
	var names: Dictionary = {}
	for state: StringName in SKATE_STATES:
		var clip: StringName = clips.get(StringName("skate_%s" % state), &"")
		if clip == &"" or not player.has_animation(clip):
			return null
		names[state] = clip
	var sm := AnimationNodeStateMachine.new()
	var x := 0.0
	for state: StringName in SKATE_STATES:
		var node: AnimationRootNode = _anim(names[state])
		if state == &"push":
			var push := AnimationNodeBlendTree.new()
			push.add_node("clip", node, Vector2(0, 0))
			push.add_node("scale", AnimationNodeTimeScale.new(), Vector2(200, 0))
			push.connect_node("scale", 0, "clip")
			push.connect_node("output", 0, "scale")
			node = push
		elif state == &"jump":
			var jump := AnimationNodeBlendTree.new()
			jump.add_node("clip", node, Vector2(0, 0))
			jump.add_node("seek", AnimationNodeTimeSeek.new(), Vector2(200, 0))
			jump.add_node("scale", AnimationNodeTimeScale.new(), Vector2(400, 0))
			jump.connect_node("seek", 0, "clip")
			jump.connect_node("scale", 0, "seek")
			jump.connect_node("output", 0, "scale")
			node = jump
		sm.add_node(state, node, Vector2(x, 0.0 if state != &"air" and state != &"land" else 140.0))
		x += 180.0
	_skate_tricks = []
	for state: StringName in SKATE_TRICKS:
		var clip: StringName = clips.get(StringName("skate_%s" % state), &"")
		if clip == &"" or not player.has_animation(clip):
			continue
		sm.add_node(state, _anim(clip), Vector2(x, 280.0))
		x += 180.0
		_skate_tricks.append(state)
	var start := AnimationNodeStateMachineTransition.new()
	start.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
	sm.add_transition(&"Start", &"idle", start)
	for link: Array in SKATE_LINKS + SKATE_TRICK_LINKS:
		if not sm.has_node(StringName(link[0])) or not sm.has_node(StringName(link[1])):
			continue
		var tr := AnimationNodeStateMachineTransition.new()
		tr.xfade_time = float(link[2])
		if bool(link[3]):
			tr.switch_mode = AnimationNodeStateMachineTransition.SWITCH_MODE_AT_END
			tr.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
		else:
			tr.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_ENABLED
		sm.add_transition(StringName(link[0]), StringName(link[1]), tr)
	return sm


## The graph has the third-person hold layers (the `tp_holds` clips were given).
func has_hold() -> bool:
	return _hold_built


## Third-person hold on the right arm, left arm and head layers: [param clip]
## on every layer with the given weights (0-1). A different clip fades the
## layers out and the new one in; [param cut] swaps at once and plays it from
## its first frame (a drink starting from the hold, back to the hold after it).
## [param restart] replays the same clip from its first frame, or from
## [param start] seconds in (an NPC blow that came without its wind-up starts
## on its hit frame).
func set_hold(clip: StringName, right: float, left: float, head: float,
		cut: bool = false, restart: bool = false, start: float = 0.0) -> void:
	if not _hold_built:
		return
	hold_r_goal = right
	hold_l_goal = left
	hold_head_goal = head
	if clip == &"":
		return
	if clip != _hold_want or restart:
		_hold_want = clip
		_hold_cut = cut or restart
		_hold_restart = restart
		_hold_start = start if restart else 0.0
	elif cut and clip != _hold_clip_now:
		_hold_cut = true


## The clip on the hold layers now (&"" when not built).
func hold_clip() -> StringName:
	return _hold_clip_now


## Current eased weight of hold layer [param side] (0 right arm, 1 left arm, 2 head).
func hold_weight(side: int) -> float:
	return _hold_w[side] if side >= 0 and side < _hold_w.size() else 0.0


func _update_hold(delta: float) -> void:
	if not _hold_built:
		return
	var swap := _hold_want != _hold_clip_now or _hold_restart
	var fading := swap and not _hold_cut
	if swap and (_hold_cut or maxf(_hold_w[0], maxf(_hold_w[1], _hold_w[2])) < 0.02):
		_hold_clip_now = _hold_want
		for node: AnimationNodeAnimation in _hold_nodes:
			_assign(node, _hold_clip_now)
		for path: StringName in P_HOLD_SEEK:
			tree.set(path, _hold_start)
		_hold_cut = false
		_hold_restart = false
		_hold_start = 0.0
		fading = false
	for i in 3:
		var goal := hold_r_goal if i == 0 else (hold_l_goal if i == 1 else hold_head_goal)
		_hold_w[i] = _ease(_hold_w[i], 0.0 if fading else goal, overlay_seconds, delta)


## The state the skate machine is playing now (&"" when not built or stopped).
func skate_current() -> StringName:
	var playback := _skate_playback()
	if playback == null or not playback.is_playing():
		return &""
	return playback.get_current_node()


## Seconds into the current skate state's clip.
func skate_position() -> float:
	var playback := _skate_playback()
	if playback == null or not playback.is_playing():
		return 0.0
	return playback.get_current_play_position()


func _skate_playback() -> AnimationNodeStateMachinePlayback:
	if not _skate_built or tree == null:
		return null
	return tree.get(P_SKATE_PLAYBACK) as AnimationNodeStateMachinePlayback


## Stepping on: the machine starts straight in [member skate_state] (a late
## joiner can see someone mid-air). Later changes travel along the links.
func _drive_skate() -> void:
	var playback := _skate_playback()
	if playback == null:
		return
	if skate_goal <= 0.0:
		_skate_sent = &""
		return
	if _skate_sent == &"" or not playback.is_playing():
		playback.start(skate_state, true)
		_skate_sent = skate_state
		return
	if skate_state != _skate_sent:
		_skate_sent = skate_state
		if playback.get_current_node() != skate_state:
			playback.travel(skate_state)


## Zero every layer and write the result. Used after a rig swap or ragdoll.
func reset() -> void:
	gait_goal = 0.0
	crouch_goal = 0.0
	air_goal = 0.0
	torso_goal = 0.0
	arms_goal = 0.0
	skate_goal = 0.0
	skate_hold = -1.0
	hold_r_goal = 0.0
	hold_l_goal = 0.0
	hold_head_goal = 0.0
	_hold_w = PackedFloat32Array([0.0, 0.0, 0.0])
	_gait = 0.0
	_crouch = 0.0
	_air = 0.0
	_pose = 0.0
	_mix = 0.0
	_mix_goal = 0.0
	_torso = 0.0
	_arms = 0.0
	_skate = 0.0
	_skate_sent = &""
	_pose_want = &""
	_slot = 0
	_written.clear()
	_write()
	# The weights jumped to 0 under goals [method update] may still hold as
	# kept: a body that got up walking (the same walk goal as before it fell)
	# stayed on the idle blend and slid until its goal next moved.
	_settled = false


## Stand clip at gait 0 (idle override). Empty clip is ignored.
func set_idle_clip(clip: StringName) -> void:
	_assign(_idle_node, clip)


## Full-body pose blended over locomotion (sit, talk, phone, slouch).
## Empty fades it out. A different clip while one is showing cross-fades.
func set_pose(clip: StringName) -> void:
	_pose_want = clip


func pose_clip() -> StringName:
	return _pose_want


## Weapon / smoke clip on the head and arm layers.
func set_upper_clip(clip: StringName, torso_too: bool = true) -> void:
	if torso_too:
		_assign(_upper_torso, clip)
	_assign(_upper_arms, clip)


## Assigning the same clip does not rewind it. Bump to [param bump] for one
## tick so [param clip] replays from its first frame.
func restart_upper(bump: StringName, clip: StringName, torso_too: bool = true) -> void:
	if bump != &"":
		set_upper_clip(bump, torso_too)
		tree.advance(0.0)
	set_upper_clip(clip, torso_too)


func update(delta: float) -> void:
	if tree == null or not tree.active:
		return
	# Every blend at its goal, nothing to swap, and no goal moved since: this
	# frame would write nothing (a standing NPC, every frame on every peer).
	if _settled and _goals_unchanged():
		return
	_settled = false
	_gait = _ease(_gait, gait_goal, gait_seconds, delta)
	_crouch = _ease(_crouch, crouch_goal, stance_seconds, delta)
	_air = _ease(_air, air_goal, air_seconds, delta)
	_torso = _ease(_torso, torso_goal, overlay_seconds, delta)
	_arms = _ease(_arms, arms_goal, overlay_seconds, delta)
	if _skate_built:
		_skate = _ease(_skate, skate_goal, skate_seconds, delta)
		_drive_skate()
	_update_hold(delta)
	_update_pose(delta)
	_write()
	_settled = _at_rest()
	if _settled:
		_keep_goals()


## Every eased weight sits on its goal and no clip swap or seek is pending.
func _at_rest() -> bool:
	if _gait != gait_goal or _crouch != crouch_goal or _air != air_goal \
			or _torso != torso_goal or _arms != arms_goal:
		return false
	# A skate state machine travels and seeks every frame while on.
	if _skate_built and (skate_goal > 0.0 or _skate != skate_goal):
		return false
	if _pose_want != &"" and _pose_want != _slot_clip[_slot]:
		return false
	if _pose != (1.0 if _pose_want != &"" else 0.0) or _mix != _mix_goal:
		return false
	if _hold_built:
		if _hold_want != _hold_clip_now or _hold_restart or _hold_cut:
			return false
		if not is_equal_approx(_hold_w[0], hold_r_goal) or not is_equal_approx(_hold_w[1], hold_l_goal) \
				or not is_equal_approx(_hold_w[2], hold_head_goal):
			return false
	return true


func _keep_goals() -> void:
	_kept_goals = Vector4(gait_goal, crouch_goal, air_goal, torso_goal)
	_kept_goals2 = Vector4(arms_goal, skate_goal, hold_r_goal, hold_l_goal)
	_kept_head = hold_head_goal
	_kept_pose = _pose_want
	_kept_hold = _hold_want


func _goals_unchanged() -> bool:
	return _kept_goals == Vector4(gait_goal, crouch_goal, air_goal, torso_goal) \
		and _kept_goals2 == Vector4(arms_goal, skate_goal, hold_r_goal, hold_l_goal) \
		and _kept_head == hold_head_goal and _kept_pose == _pose_want and _kept_hold == _hold_want \
		and not _hold_restart


func _update_pose(delta: float) -> void:
	var goal := 0.0
	if _pose_want != &"":
		goal = 1.0
		if _pose_want != _slot_clip[_slot]:
			if _pose < 0.01:
				# Nothing on screen: load the slot directly, no cross-fade.
				_slot = 0
				_mix = 0.0
				_mix_goal = 0.0
			else:
				_slot = 1 - _slot
				_mix_goal = float(_slot)
			_set_slot(_slot, _pose_want)
	_pose = _ease(_pose, goal, pose_seconds, delta)
	_mix = _ease(_mix, _mix_goal, pose_seconds, delta)


func _set_slot(slot: int, clip: StringName) -> void:
	_slot_clip[slot] = clip
	_assign(_pose_nodes[slot], clip)


## Setting a clip name emits `changed` even when it is the same name, which
## makes the tree rebuild its parameter list. Skip no-ops.
static func _assign(node: AnimationNodeAnimation, clip: StringName) -> void:
	if node != null and clip != &"" and node.animation != clip:
		node.animation = clip


func _write() -> void:
	_put(P_GAIT, _gait)
	_put(P_CROUCH_GAIT, minf(_gait, GAIT_WALK))
	_put(P_CROUCH, _crouch)
	_put(P_AIR, _air)
	_put(P_POSE_MIX, _mix)
	_put(P_POSE, _pose)
	_put(P_TORSO, _torso)
	_put(P_ARMS, _arms)
	_put(P_SCALE, _time_scale())
	if _hold_built:
		for i in 3:
			_put(P_HOLD_BLEND[i], _hold_w[i])
	if _skate_built:
		_put(P_SKATE, _skate)
		_put(P_SKATE_PUSH_SCALE, skate_push_scale)
		_put(P_SKATE_JUMP_SCALE, 0.0 if skate_hold >= 0.0 else 1.0)
		if skate_hold >= 0.0 and _skate > 0.0:
			# Every frame: the machine restarts the clip when it travels in.
			tree.set(P_SKATE_JUMP_SEEK, skate_hold)


## Clip speeds weighted by the current blends: stand gait, then crouch, then air.
func _time_scale() -> float:
	var stand: float
	if _gait <= GAIT_WALK:
		stand = lerpf(idle_speed, walk_speed, _gait)
	else:
		stand = lerpf(walk_speed, jog_speed, _gait - GAIT_WALK)
	var crouched := lerpf(crouch_idle_speed, crouch_walk_speed, clampf(_gait, 0.0, 1.0))
	var ground := lerpf(stand, crouched, _crouch)
	return lerpf(ground, fall_speed, _air)


## [param path] is a StringName const: the tree takes it as is, and the
## [member _written] lookup hashes a pointer instead of a 40-char String.
func _put(path: StringName, value: float) -> void:
	# Unset entries read NAN, which never equals a value, so the first call writes.
	if _written.get(path, NAN) == value:
		return
	_written[path] = value
	tree.set(path, value)


static func _ease(current: float, goal: float, seconds: float, delta: float) -> float:
	if is_equal_approx(current, goal):
		return goal
	var next := lerpf(current, goal, 1.0 - exp(-3.0 * delta / maxf(seconds, 0.02)))
	if absf(next - goal) < 0.004:
		return goal
	return next


static func _or(a: StringName, b: StringName, c: StringName) -> StringName:
	if a != &"":
		return a
	if b != &"":
		return b
	return c


static func _anim(clip: StringName) -> AnimationNodeAnimation:
	var node := AnimationNodeAnimation.new()
	node.animation = clip
	return node


static func _space(max_value: float) -> AnimationNodeBlendSpace1D:
	var space := AnimationNodeBlendSpace1D.new()
	space.min_space = 0.0
	space.max_space = max_value
	space.snap = 0.05
	# Every point keeps advancing, so walk and jog stay in step.
	space.sync = true
	return space


static func _blend2(sync: bool) -> AnimationNodeBlend2:
	var blend := AnimationNodeBlend2.new()
	blend.sync = sync
	return blend


## Two gait clips of slightly different length drift out of phase and
## cancel each other's foot plants mid-blend. Stretch both to one cycle time.
func _phase_lock(a: AnimationNodeAnimation, clip_a: StringName,
		b: AnimationNodeAnimation, clip_b: StringName) -> void:
	if clip_a == clip_b or not player.has_animation(clip_a) or not player.has_animation(clip_b):
		return
	var len_a := player.get_animation(clip_a).length
	var len_b := player.get_animation(clip_b).length
	if len_a < 0.1 or len_b < 0.1:
		return
	var cycle := (len_a + len_b) * 0.5
	for node: AnimationNodeAnimation in [a, b]:
		node.use_custom_timeline = true
		node.timeline_length = cycle
		node.stretch_time_scale = true
		node.loop_mode = Animation.LOOP_LINEAR


func _filter_bones(blend: AnimationNodeBlend2, bones: PackedStringArray,
		clips: Array[StringName] = []) -> void:
	var wanted: Dictionary = {}
	for bone: String in bones:
		wanted[bone] = true
	var from_clip := 0
	var seen: Dictionary = {}
	var names: Array[StringName] = []
	if _hold_clip != &"":
		names.append(_hold_clip)
	for clip_name: StringName in clips:
		if clip_name != &"" and clip_name != _hold_clip:
			names.append(clip_name)
	for clip_name: StringName in names:
		if clip_name == &"" or not player.has_animation(clip_name):
			continue
		var clip := player.get_animation(clip_name)
		if clip == null:
			continue
		for i in clip.get_track_count():
			var path := clip.track_get_path(i)
			if not wanted.has(_track_bone(path)):
				continue
			var key := String(path)
			if seen.has(key):
				continue
			seen[key] = true
			blend.set_filter_path(path, true)
			from_clip += 1
	if skeleton != null:
		var rel := String(skeleton.name)
		var root := player.get_node_or_null(player.root_node)
		if root != null:
			rel = String(root.get_path_to(skeleton))
		for bone: String in bones:
			blend.set_filter_path(NodePath("%s:%s" % [rel, bone]), true)
			blend.set_filter_path(NodePath(":%s" % bone), true)
	# Only filter when we copied real hold-clip tracks. Those paths are the
	# mixer's track-map keys once root_node matches the AnimationPlayer.
	# Guessed paths with filter_enabled and no matches hide the overlay.
	blend.filter_enabled = from_clip > 0


static func _track_bone(path: NodePath) -> String:
	if path.get_subname_count() > 0:
		return String(path.get_subname(0))
	if path.get_name_count() > 0:
		return String(path.get_name(path.get_name_count() - 1))
	return ""
