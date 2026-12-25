@tool
class_name CharacterVisual
extends Node3D

## Shared PSX body for players and NPCs.
##
## Everything plays through one [CharacterAnimTree] blend graph. This node only
## turns game state into goals (speed, crouch, air, pose, weapon); the graph
## eases every weight, so idle / walk / jog / crouch / fall / sit / talk all
## cross-fade instead of cutting. Any rig on the BaseCharacterPSX skeleton gets
## the same graph, so NPCs and new models need no per-model setup.
##
## Locomotion is idle / walk / jog on one blend space, crouchIdle / crouchWalk
## when crouched, and fall_loop while airborne. Full-body poses (sit, slouch,
## talk, phone) blend over locomotion through [method play_body_loop],
## [method set_seated], [method play_talk] and [method set_using_phone].
## Holding a gun overlays the weapon pose on the arms (`overlay_arms`).
## Pistol uses pistolHold / pistolShoot. Shotgun uses shotgunHold / shotgun_Fire.
## Standing also overlays the head (`overlay_torso`); the body bone stays on
## walk / run. Crouched keeps the full crouch body so the hips stay planted.
## Phone out blends in `phone_idle_loop` so remotes see the pose.
## Sitting blends in `sit_loop` and lowers the rig so the hips land on the seat.
## Look pitch / yaw are applied
## after the tree (`AimOffset` on the skeleton) — no extra Blender clip.
## Third-person items parent to `HandSocket/Grip` (follows `hand.r`).
## Cigarette / mouth VFX parent to `HandSocket/Cigarette` and `MouthSocket/Mouth`.
## Worn armor is a mesh in the same bind space as this rig. A skinned glb
## shares [member skeleton]. A static glb is parented to one bone.

const MODEL_SCENE := preload("res://assets/Characters/BaseCharacterPSX.glb")
const MODEL_DIR := "res://assets/Characters"
const BASE_HEIGHT := 1.85
## The old Harbour Boys body (they wear BaseCharacterPSX + blue gang colours
## now, see GangCatalog). Still kept out of the street and household pools.
const HARBOUR_MODEL := "res://assets/Characters/HarbourGuy.glb"
## Named story NPCs. Not used as random street skins or player picks.
const RESERVED_MODELS: PackedStringArray = [
	"res://assets/Characters/Mishkalim.glb",
	"res://assets/Characters/GaimaniaZakaria.glb",
]
## Playable skins that should not wander the streets as civilians.
const STREET_SKIP_MODELS: PackedStringArray = [
	"res://assets/Characters/Cop_Base.glb",
	HARBOUR_MODEL,
]
## Street skins that should not show up in the household picker.
const SELECT_SKIP_MODELS: PackedStringArray = [
	"res://assets/Characters/Cop_Base.glb",
	"res://assets/Characters/WhiteGuyWhiteShirt.glb",
	HARBOUR_MODEL,
]
## Packaged builds cannot always list `res://`. Street and picker pools use this.
const KNOWN_MODELS: PackedStringArray = [
	"res://assets/Characters/BaseCharacterPSX.glb",
	"res://assets/Characters/AfricanShortsGuy.glb",
	"res://assets/Characters/JacketGuy.glb",
	"res://assets/Characters/TomBoyGirl.glb",
	"res://assets/Characters/WhiteGuy.glb",
	"res://assets/Characters/WhiteGuyWhiteShirt.glb",
	"res://assets/Characters/CyanShirtGuy.glb",
	"res://assets/Characters/AsianGirl.glb",
	"res://assets/Characters/AsianGuy.glb",
	"res://assets/Characters/JackedGuy.glb",
	"res://assets/Characters/YellowShirtGuy.glb",
	"res://assets/Characters/AfricanHappyGuy.glb",
	"res://assets/Characters/AsianWhiteGirl.glb",
	"res://assets/Characters/GothGirl.glb",
	"res://assets/Characters/WhiteGuyTwo.glb",
	"res://assets/Characters/Cop_Base.glb",
	HARBOUR_MODEL,
]
## Female bodies: the base clips are refitted to their own (shorter, rolled)
## arm rests ([method _fit_track_to_rest]). Every other model is male and
## plays the clips on the default BaseCharacterPSX rig as they are, whatever
## its GLB's own arm rests say.
const FEMALE_MODELS: PackedStringArray = [
	"res://assets/Characters/AsianGirl.glb",
	"res://assets/Characters/AsianWhiteGirl.glb",
	"res://assets/Characters/GothGirl.glb",
	"res://assets/Characters/TomBoyGirl.glb",
	"res://assets/Characters/Customizable/Base_Custom_Character_Female.glb",
]
const LOCOMOTION_LIB := &"locomotion"
## Skate clips (players only, [member skate_rig]): armature + board tracks per
## clip, exported from `HOOD_WORKBENCH/BLENDS/Hood_Skate_v1.blend`. Only the
## bone tracks are used: the board sits under the feet in code
## ([method _place_skate_board]).
const SKATE_ANIMS := "res://assets/Characters/Skate/Skate_Anims.glb"
## The trick clips on the same rig (`HOOD_WORKBENCH/skate_tricks`); only
## Skate_Kickflip is used here. Its board track is kept aside
## ([member _flip_board]): the feet leave the deck, so the board cannot follow
## them there.
const SKATE_TRICKS := "res://assets/Characters/Skate/Skate_Tricks.glb"
## The street deck, for a board without its own scene ([SkateBoardStats]).
const SKATE_BOARD_SCENE := "res://assets/items/Skateboard/Skateboard.glb"
const SKATE_LIB := &"skate"
## Clip per skate state, and whether it loops.
const SKATE_CLIPS := {
	&"idle": [&"Skate_Idle", true], &"push": [&"Skate_Push", true],
	&"jump": [&"Skate_Jump", false], &"air": [&"Skate_Air", true],
	&"land": [&"Skate_Land", false],
	&"flip": [&"Skate_Kickflip", false],
}
## The board under the feet (`Skateboard` under the rig root).
const SKATE_BOARD_NODE := &"Skateboard"
## Third-person holds ([method set_held_item], [method set_carry_prop]):
## five clips on the BaseCharacterPSX rig from `HOOD_WORKBENCH/tp_anims`
## (Hood_TP_Holds_v1.blend, tp_anims_report.json), grafted onto every skin in
## the `tphold` library like the skate clips. They play on the hold layers of
## the graph ([method CharacterAnimTree.set_hold]) over whatever the legs and
## body do (walk, jog, crouch, sit).
const TP_HOLDS_ANIMS := "res://assets/Characters/TPHolds/TP_Holds.glb"
const TP_HOLD_LIB := &"tphold"
## Clip -> loops. TP_Drink (1-96) and TP_Eat (1-90) keep the frames of the
## first-person drink / eat ([FpGrips]): gulp at 33, bite at 29.
const TP_HOLD_CLIPS := {
	&"TP_Hold_Food_Drink": true, &"TP_Drink": false, &"TP_Eat": false,
	&"TP_Hold_Carry": true, &"TP_Hold_Cue": true,
}
## Hold clips whose two hands meet on one object: a female rig keeps the
## donor's arm rotations ([method _fit_track_to_rest] aim) so both palms
## still reach it.
const TP_HOLD_BOTH_HANDS: Array[StringName] = [&"TP_Hold_Carry", &"TP_Hold_Cue"]
## Third-person melee ([method play_melee_attack]): five clips on the
## BaseCharacterPSX rig from `HOOD_WORKBENCH/tp_melee` (Hood_TP_Melee_v1.blend,
## tp_melee_report.json), grafted into the same `tphold` library and played on
## the same hold layers (both arms + head). Both files import as an
## AnimationLibrary (`importer="animation_library"`): only the clips are kept,
## never a copy of the body mesh. The fists clips key `hand.l` / `hand.r` scale
## (1.7, 0.5, 1) so the mitten hands read as fists; the filters let it through.
const TP_MELEE_ANIMS := "res://assets/Characters/TPMelee/TP_Melee.glb"
## Clip -> loops. Punches 1-16 (0.5 s = [constant CombatController.FIST_COOLDOWN]),
## the stab 1-9 (0.267 s, inside the knife's 0.28 s cooldown).
const TP_MELEE_CLIPS := {
	&"TP_Fists_Idle": true, &"TP_Fists_Punch_R": false, &"TP_Fists_Punch_L": false,
	&"TP_Knife_Idle": true, &"TP_Knife_Attack": false,
}
## What the hands hold in third person ([method _effective_hold]).
enum TpHold { NONE, DRINK, FOOD, CARRY, CUE, KNIFE, FISTS }
## Blades held in the knife stance (TP_Knife_Idle / TP_Knife_Attack). Bats and
## batons keep the plain grip and the walk arms.
const TP_KNIFE_IDS: Array[StringName] = [&"knife"]
## The fists' melee id ([method CombatController._fist_item]).
const FISTS_ID := &"fists"
## Fists stay up in the guard (TP_Fists_Idle) this long after the last punch,
## like the first-person arms' guard ([member ArmsViewmodel.guard_hold_seconds]).
const FIST_GUARD_SECONDS := 2.8
## Seconds into the attack clip the blow lands (the report's hit frames: punch
## f4, stab f3). The swing's hit sound waits this long ([CombatController] `_fx`).
const TP_FIST_HIT_SECONDS := 0.1
const TP_KNIFE_HIT_SECONDS := 0.0667
## Socket_TP_Knife_R on `hand.r` (Godot axes): middle of the handle, +Y toward
## the tip, +Z the cutting edge.
const TP_SOCKET_KNIFE_R := Transform3D(Basis(Quaternion(0.0, 0.94552, 0.32557, 0.0)), Vector3(-0.039, 0.09, 0.0))
## Each blade's model on that socket: [model axes in socket space, the middle
## of its handle in model space]. The handle middle lands on the socket's
## origin at the item's 3rd-person scale ([method knife_mount]). knife.glb is
## the report's mount (tip -X, edge -Z, handle x 0.026..0.130). Another blade
## falls back on the knife's.
const TP_KNIFE_FITS := {
	&"knife": [Basis(Vector3(0, -1, 0), Vector3(-1, 0, 0), Vector3(0, 0, -1)), Vector3(0.07795, 0.0, -0.00112)],
}
## Hold layer bones: right arm, left arm, head ([CharacterAnimTree] `hold_*`).
## Food and drinks move the right arm only, so the left keeps its walk / jog
## swing; drinking and eating add the head (it tips back at a gulp); a carry
## takes both arms; the cue both arms and the head.
const HOLD_R_BONES: PackedStringArray = ["upperarm.r", "lowerarm.r", "hand.r"]
const HOLD_L_BONES: PackedStringArray = ["upperarm.l", "lowerarm.l", "hand.l"]
const HOLD_HEAD_BONES: PackedStringArray = ["head"]
## Sockets in bone space (Godot axes, tp_anims_report.json). On `hand.r`: a
## can's centre with +Y its axis toward the opening; a burger's centre with +Y
## the bun top; the cue's axis in the right (butt) hand, +Y toward the tip (the
## left hand closes on it 0.406 m further on). On `body`: the centre of a
## carried object's bottom face, between the palms (+Y up).
const TP_SOCKET_DRINK := Transform3D(Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0), Vector3(-0.061, 0.09, 0.035))
const TP_SOCKET_FOOD := Transform3D(Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0), Vector3(-0.078, 0.09, 0.02))
const TP_SOCKET_CUE_R := Transform3D(Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0), Vector3(-0.041, 0.09, 0.0))
## On `hand.r` in the phone pose (`phone_idle_loop`, male and female rigs): the
## phone's centre flat on the palm, its screen (+Z of `Phone.glb`) out of the
## palm (-X) toward the eyes, its top (+Y) along the fingers.
const TP_SOCKET_PHONE := Transform3D(Vector3(0, 0, 1), Vector3(0, 1, 0), Vector3(-1, 0, 0),
	Vector3(-0.031, 0.1, 0.0))
## The same on a female body ([constant FEMALE_MODELS]): her hand is rolled on
## the bone, so the phone turns 20 degrees on the palm to run along her fingers.
const TP_SOCKET_PHONE_FEMALE := Transform3D(Vector3(0, -0.342, 0.94), Vector3(0, 0.94, 0.342),
	Vector3(-1, 0, 0), Vector3(-0.031, 0.1, 0.0))
## `Phone.glb` (the first-person phone, 0.36 m tall) at hand size: 15 cm.
const TP_PHONE_SCALE := 0.42
const TP_PHONE_SCENE := preload("res://assets/Phone/Phone.glb")
const TP_SOCKET_CARRY_BODY := Transform3D(Vector3(1, 0, 0), Vector3(0, 0.99896, -0.04559),
	Vector3(0, 0.04559, 0.99896), Vector3(0.0, 0.19473, 0.38254))
## The cue's grip point in the right hand, metres up from the butt.
const TP_CUE_GRIP_FROM_BUTT := 0.22
## A carried object deeper than twice this pushes out from the chest so its
## back face stays this far in front of the socket.
const TP_CARRY_HALF_DEPTH := 0.15
## A carried prop this much longer ahead than across (half extents, m) is
## drawn turned a quarter so it lies across the arms.
const TP_CARRY_TURN_MARGIN := 0.05
## A money bag in the hand ([method CarryController.rides_hand]) is drawn this
## size on the arms and this much lower, against the belly: its top stays
## under the chin so the carrier's face shows from the front.
const TP_CARRY_BAG_SCALE := 0.66
const TP_CARRY_BAG_DROP := 0.1
## Board-local: the deck plane under the soles is this far above the board's
## origin (the wheels' contact) for the left ankle in Skate_Idle, on the
## street deck. Remeasured on the board while it stands ([member _skate_ankle]);
## a higher or lower deck lifts the whole rig by the difference
## ([method SkateBoardStats.deck_lift]). A tilted board never dips a wheel
## (its [member SkateBoardStats.wheel_z]) below the street.
const SKATE_ANKLE_ON_DECK := 0.15
## Charging an ollie: Skate_Jump plays its knee bend (frames 0-7, the deepest
## crouch) over [constant SKATE_CHARGE_SECONDS] of a held key and holds there;
## on release it plays on from that pose into the pop at frame 10.5.
const SKATE_CHARGE_POSE := 7.0 / 30.0
const SKATE_CHARGE_SECONDS := 0.7
## The rig turns to the street's slope (1/s) and back upright in the air.
const SKATE_TILT_RATE := 9.0
const SKATE_UPRIGHT_RATE := 3.5
## The board's pitch follows the feet (1/s).
const SKATE_PITCH_RATE := 22.0
## Skate_Kickflip (s): the board leaves the feet at frame 2 and is caught at
## frame 14; between them it follows the clip's own board track, eased from /
## back to the feet over these.
const SKATE_FLIP_OUT := 2.0 / 30.0
const SKATE_FLIP_CATCH := 14.0 / 30.0
const SKATE_FLIP_IN := 3.0 / 30.0
const SKATE_FLIP_SECONDS := 21.0 / 30.0
## Without the clip's board track the flip is this roll about the board's long
## axis, round a point this high over the wheels' contact (m).
const SKATE_FLIP_AXIS_UP := 0.07
## Skate_Push: the right foot is on the ground for frames 0-13 and moves back
## 36.2 mm a frame at 30 fps. While it touches, the clip plays at the board
## speed over this, so the foot stays put on the street; the swing back plays
## at [constant SKATE_RECOVER_SCALE] whatever the speed.
const SKATE_PUSH_FOOT_SPEED := 1.086
const SKATE_PUSH_CONTACT_END := 14.0 / 30.0
const SKATE_PUSH_SCALE_MIN := 0.45
## Past this the push foot slides a little rather than whirl (the board is
## then faster than any foot: it kicks less often instead).
const SKATE_PUSH_SCALE_MAX := 3.0
const SKATE_RECOVER_SCALE := 1.35
## Carving lean at full steer: the whole rig rolls about the board and the
## body bone twists against the legs (the rig has one torso bone).
const SKATE_ROLL := 0.11
const SKATE_TWIST := 0.2
const SKATE_LEAN_RATE := 7.0
## Preloaded (not just class_name) so this script parses before the editor
## has refreshed its global class cache.
const AnimGraph := preload("res://scripts/characters/character_anim_tree.gd")
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## The one atlas every wearable is UV-painted on.
const WORN_SHEET := "res://assets/Clothing/Sheet_Armor.png"

@export_group("Model")
## Leave empty for the base rig already in the scene. NPC spawn fills this.
@export var model_scene: PackedScene

## Players: graft the skate clips and build the skate layer of the graph.
@export var skate_rig := false

@export_group("Anim playback")
## Stand clip instead of idle_loop. The gait blend space plays this at idle.
## Empty = default idle_loop.
@export var idle_override: StringName = &"":
	set(value):
		if idle_override == value:
			return
		idle_override = value
		if is_node_ready() and anim_player != null:
			_resolve_idle_clip()
			if _ctl != null:
				_ctl.set_idle_clip(_idle_clip)
@export var idle_anim_speed: float = 1.0
@export var walk_anim_speed: float = 1.0
@export var jog_anim_speed: float = 1.0
@export var crouch_idle_anim_speed: float = 1.0
@export var crouch_walk_anim_speed: float = 1.0
@export var fall_anim_speed: float = 1.0

@export_group("Blend times (seconds)")
## Stand <-> crouch.
@export var blend_seconds: float = 0.2
## Idle <-> walk <-> jog.
@export var gait_blend_seconds: float = 0.25
## Grounded <-> fall.
@export var air_blend_seconds: float = 0.15
## Pose <-> locomotion, and pose <-> pose (talk / phone / sit).
@export var pose_blend_seconds: float = 0.3
## Draw / holster of the pistol and shotgun overlay.
@export var overlay_blend_seconds: float = 0.12

@export_group("Speed bands (m/s)")
@export var idle_below: float = 0.22
## Speed at which the walk clip is fully blended in. Idle fades in from `idle_below`.
@export var walk_full_at: float = 1.4
## Player walk is 3.7, sprint 5.9. Walk fades into jog around this value.
@export var jog_at_or_above: float = 4.4
## Walk -> jog crossover width (m/s), centred on `jog_at_or_above`.
@export var jog_blend_width: float = 1.0

@export_group("Sitting")
## Height of the pelvis bone above the seat point (the owner's origin) when
## seated. The sit clip is authored with the model origin at the feet, so the
## rig is moved by the clip's hip position minus this. Raise it if legs clip
## into the cushion, lower it if the character floats.
@export var sit_hip_lift: float = 0.04

@export_group("Aim offset")
## How far the head can nod from the animation pose.
@export var head_pitch_limit: float = deg_to_rad(55.0)
## How far the head can turn off the lagged body facing.
@export var head_yaw_limit: float = deg_to_rad(70.0)
## When a gun is out, this fraction of pitch goes to `body` (rest to `head`).
@export_range(0.0, 1.0, 0.05) var armed_body_pitch: float = 0.4
## When a gun is out, this fraction of yaw goes to `body`.
@export_range(0.0, 1.0, 0.05) var armed_body_yaw: float = 0.45
## How fast the mesh facing catches the look while standing.
@export var look_follow_idle: float = 5.0
## How fast the mesh facing catches the look while walking / jogging.
@export var look_follow_move: float = 14.0
## Flip if nodding is inverted after import.
@export var pitch_sign: float = -1.0
## Flip if looking left / right is inverted after import.
@export var yaw_sign: float = 1.0

const IDLE_NAMES: Array[StringName] = [&"idle", &"idle_loop"]
const WALK_NAMES: Array[StringName] = [&"walk", &"walk_loop"]
const JOG_NAMES: Array[StringName] = [&"jog", &"jog_loop", &"run", &"run_loop", &"sprint"]
const CROUCH_IDLE_NAMES: Array[StringName] = [
	&"crouchIdle", &"crouchidle", &"crouch_idle", &"crouchIdle_loop", &"crouch_idle_loop",
]
const CROUCH_WALK_NAMES: Array[StringName] = [
	&"crouchWalk", &"crouchwalk", &"crouch_walk", &"crouchWalk_loop", &"crouch_walk_loop",
]
const FALL_NAMES: Array[StringName] = [
	&"fall_loop", &"fallLoop", &"fall", &"falling", &"falling_loop",
]
const HOLD_NAMES: Array[StringName] = [
	&"pistolHold_loop", &"PistolHold_loop", &"pistol_hold", &"pistolhold_loop",
]
const SHOOT_NAMES: Array[StringName] = [
	&"pistolShoot_loop", &"pistolShoot", &"PistolShoot_loop", &"pistolshoot_loop",
]
const SHOTGUN_HOLD_NAMES: Array[StringName] = [
	&"shotgunHold_loop", &"shotgunhold_loop", &"shotgun_hold", &"shotgunHold",
]
const SHOTGUN_SHOOT_NAMES: Array[StringName] = [
	&"shotgun_Fire", &"shotgunFire", &"shotgun_fire", &"shotgunfire",
]
## Baked from shotgun_Fire frame 0 when the imported hold lost its arm tracks.
const SHOTGUN_HOLD_POSE := "shotgunHold_pose"
## Stowed guns ([method set_stowed_weapons]), in skeleton space: the body
## faces +Z, its right is -X. Hip: barrel down, slide forward, grip back.
const STOW_BONE := &"body"
const STOW_HIP_AT := Vector3(-0.175, 0.98, -0.01)
const STOW_HIP_BARREL := Vector3(0.0, -1.0, 0.12)
const STOW_HIP_TOP := Vector3(0.0, 0.0, 1.0)
## Back: muzzle up over the left shoulder, a slight tilt, side flat on the back.
const STOW_BACK_AT := Vector3(-0.08, 1.15, -0.19)
const STOW_BACK_BARREL := Vector3(0.3, 1.0, 0.0)
const STOW_BACK_SIDE := Vector3(0.0, 0.0, 1.0)
## Two long guns sit this far either side of the spine.
const STOW_BACK_SPREAD := 0.12
const TALK_NAMES: Array[StringName] = [
	&"talk01_loop", &"talk02_loop", &"talk01", &"talk02",
	&"talk_01_loop", &"talk_02_loop", &"talk_01", &"talk_02",
]
const SIT_NAMES: Array[StringName] = [&"sit_loop", &"sitLoop", &"sit_idle", &"sit"]
const SMOKE_NAMES: Array[StringName] = [&"smoke", &"smoke_loop"]
## Skeleton bone whose height in the sit clip decides how far to lower the rig.
const HIP_BONE := "body"
const LIMB_CUT_MODIFIER := preload("res://scripts/characters/limb_cut_modifier.gd")
## A severed bone's size: its vertices close to a point at the cut.
const LIMB_FOLD_BASIS := Basis(Vector3(0.001, 0, 0), Vector3(0, 0.001, 0), Vector3(0, 0, 0.001))
const PHONE_NAMES: Array[StringName] = [
	&"phone_idle_loop", &"idle_phone", &"idle_phone_loop", &"phone_idle", &"phoneIdle",
]
## Head from standing pistol hold. Body stays on walk / run. Dropped while
## crouched so the crouch clips keep the full upper pose.
const TORSO_BONES: PackedStringArray = [
	"head",
]
## Gun pose. Stays on while crouched.
const ARM_BONES: PackedStringArray = [
	"upperarm.l", "lowerarm.l", "hand.l",
	"upperarm.r", "lowerarm.r", "hand.r",
]
## Limb capsules collide with each other on this extra layer. Parent/child
## pairs stay excluded by the joint so the ragdoll does not explode.
const RAGDOLL_SELF_LAYER := 256
const RAGDOLL_WORLD_MASK := 1 | 16
## A body thrown by a car ([method apply_vehicle_launch]) also collides with
## vehicle hulls for this long, so it lands on the hood or the roof and rolls
## off instead of passing through. After that (a settled body in the road)
## cars drive over it as before.
const RAGDOLL_VEHICLE_MASK := 128
const VEHICLE_CONTACT_SECONDS := 4.0
## Head-over-heels spin (rad/s) of a car launch per m/s of launch speed, and
## its cap: the legs are swept on, the head tips back toward the hood.
const VEHICLE_SPIN_PER_SPEED := 0.35
const VEHICLE_SPIN_MAX := 4.5

var anim_player: AnimationPlayer
var anim_tree: AnimationTree
var skeleton: Skeleton3D
var mesh: MeshInstance3D
var hand_anchor: Node3D
var cigarette_anchor: Node3D
var mouth_anchor: Node3D
var _stowed_key := ""
var _stow_skeleton: Skeleton3D

var _idle_clip: StringName = &""
var _walk_clip: StringName = &""
var _jog_clip: StringName = &""
var _crouch_idle_clip: StringName = &""
var _crouch_walk_clip: StringName = &""
var _fall_clip: StringName = &""
var _hold_clip: StringName = &""
var _shoot_clip: StringName = &""
var _shotgun_hold_clip: StringName = &""
var _shotgun_shoot_clip: StringName = &""
var _talk_clips: Array[StringName] = []
var _smoke_clip: StringName = &""
var _phone_clip: StringName = &""
var _sit_clip: StringName = &""
var _using_phone := false
## The phone model on `HandSocket` (made at its first phone pose, then only
## shown and hidden), and whether it shows ([method _sync_phone_prop]).
var _phone_prop: Node3D = null
var _phone_prop_on := false
var _current_clip: StringName = &""
var _talking := false
var _talk_left := 0.0
var _body_loop_clip: StringName = &""
## The name the caller asked for, so repeat calls skip the clip lookup.
var _body_loop_req: StringName = &""
var _moving := false
var _airborne := false
## Blend graph and its goals. See [CharacterAnimTree].
var _ctl: AnimGraph
## Seconds between rig updates. 0 updates every frame (players, near NPCs).
## Above 0 the AnimationTree runs in manual mode and steps by the time that
## passed, so a far NPC costs a fraction of a near one.
var anim_step: float = 0.0:
	set(value):
		anim_step = maxf(value, 0.0)
		_sync_anim_mode()
var _anim_wait := 0.0
var _seated := false
## Rig offset (in this node's space) that puts the sit pose's hips on the seat.
var _seat_offset := Vector3.ZERO
var _seat_offset_ready := false
## Car seat ([method set_car_seat]): the floor's height under the seat point
## (the owner's space, so below 0), NAN on a chair.
var _car_floor := NAN
var _smoking := false
var _cigarette: Node3D
var _armed := false
var _shotgun := false
var _crouching := false
var _firing := false
var _fire_tween: Tween
var _simulator: PhysicalBoneSimulator3D
var _ragdoll := false
var _ragdoll_began_msec := 0
var _grab_bone: PhysicalBone3D
## bone name -> PhysicalBone3D under [member _simulator] ([method _named_physical_bone]).
var _phys_by_name := {}
## [method set_locomotion]'s last pose inputs (bits) and controller, -1 = resync.
var _loco_stamp := -1
var _loco_ctl := 0
## Editor runs only: re-copy the blend tuning every frame ([method _push_tuning]).
static var _tuning_live := OS.has_feature("editor")
var _bone_layer := 4
var _launch_queued := false
var _queued_launch: Vector3 = Vector3.ZERO
var _queued_hit: Vector3 = Vector3.ZERO
## The queued launch is a car's ([method apply_vehicle_launch]): a velocity.
var _queued_vehicle := false
## Bumped by every car launch; the newest one's timer ends the hull contact.
var _vehicle_contact := 0

var _installed_path: String = ""
var _aim_modifier: SkeletonModifier3D
var _look_pitch := 0.0
var _look_yaw := 0.0
var _body_yaw := 0.0
var _aim_ready := false
var _worn_pieces: Array = []
var _worn_nodes: Dictionary = {}
## Customizable rigs only (see CharacterLook). Empty = default look.
var _look: Dictionary = {}
var _face: CharacterFace
## Hit reaction ([method play_hit_react]): the bone nearest the hit kicks
## away from the shot and springs back. -1 while nothing plays.
var _hit_bone := -1
## Severed limbs ([Dismember] bits), their fold list ([bone, anchor] pairs)
## and stump caps. Corpses only: [method stop_ragdoll] puts the body back.
var _limb_mask := 0
var _limb_modifier: SkeletonModifier3D
var _limb_folds: PackedInt32Array = PackedInt32Array()
var _limb_caps: Array[Node] = []
var _hit_axis := Vector3.RIGHT
var _hit_angle := 0.0
var _hit_start_msec := 0
## The aim modifier also serves look aim ([method set_look_aim]); one made
## only for a hit is switched off again when the hit is over.
var _look_driven := false

static var _model_paths: PackedStringArray = PackedStringArray()
static var _source_locomotion: AnimationLibrary
## Clips [method _ensure_clip] found in neither the body nor the donor: a
## miss is looked up once, not on every call (body loops ask every tick).
static var _missing_clips := {}
## The donor rig's bone rests by name ([method _fit_track_to_rest]).
static var _source_rests: Dictionary = {}
## Model path -> locomotion clips already retargeted to that model's rig.
static var _grafted_cache: Dictionary = {}
## The skate clips as exported, and per model path retargeted to that rig.
static var _source_skate: AnimationLibrary
static var _skate_cache: Dictionary = {}
## Skate_Kickflip's `Skateboard` tracks as exported (position, rotation; the
## rig root's space), and their track indices; null without the clip.
static var _flip_board: Animation
static var _flip_board_pos := -1
static var _flip_board_rot := -1
static var _street_board: PackedScene
## The third-person hold clips as exported, and per model path retargeted.
static var _source_tp_holds: AnimationLibrary
static var _tp_holds_cache: Dictionary = {}
## Short hold clip name -> its full name on this rig's player (`tphold/...`).
var _tp_clips: Dictionary = {}
## Third-person hold state ([method set_held_item], [method set_carry_prop]).
var _held_id: StringName = &""
var _held_visual: Node3D
## The held model's transform on the grip as its item data seats it, and the
## centre of its meshes (model space) for the hold sockets.
var _held_grip_xf := Transform3D.IDENTITY
var _held_center := Vector3.ZERO
## [enum TpHold] of the item in the hand (DRINK, FOOD, CUE or NONE).
var _held_kind := TpHold.NONE
## The hold the visual is seated for now (-1: not yet).
var _held_placed := -1
## Drinking, eating, a punch or a stab: the one-shot clip, the seconds left of
## it and the [enum TpHold] it belongs to.
var _hold_use_clip: StringName = &""
var _hold_use_left := 0.0
var _hold_use_kind := TpHold.NONE
## Seconds the fists guard stays up ([constant FIST_GUARD_SECONDS]).
var _fist_guard_left := 0.0
## The hand of the last punch (0 right, 1 left); punches alternate.
var _punch_side := 1
## An empty hand asked for mid-clip (the last unit went down): applied when
## the clip ends, like the first-person arms.
var _held_pending := false
var _held_pending_id: StringName = &""
## A prop held in both hands ([method set_carry_prop]) and its seat.
var _carry_prop: Node3D
## [member _carry_prop] was set and not cleared yet: a freed prop compares
## equal to null, so this is what tells a freed one from none.
var _carry_set := false
var _carry_parts: Array[Node3D] = []
var _carry_rest: Array[Transform3D] = []
var _carry_modes: PackedInt32Array = PackedInt32Array()
var _carry_center := Vector3.ZERO
var _carry_half := Vector3.ZERO
var _carry_seated := false
## On the board: the skate state name ([constant SKATE_CLIPS]) or &"" (off).
var _skate_state: StringName = &""
var _skate_speed := 0.0
var _skate_lean := 0.0
var _skate_lean_goal := 0.0
var _skate_board: Node3D
## The board shown under the feet ([method set_skate_board]).
var _skate_stats: SkateBoardStats = SkateBoardStats.street()
## Seconds the jump key has been held (charge state).
var _skate_charge_t := 0.0
## World up of the street under the board (UP in the air) and the rig's
## current turn toward it.
var _skate_ground := Vector3.UP
var _skate_tilt := Quaternion.IDENTITY
var _skate_board_pitch := 0.0
## Seconds into the kickflip (-1 when not flipping).
var _skate_flip_t := -1.0
## Left ankle height over the board's origin on the street deck's height
## (this rig; plus the deck lift on another board).
var _skate_ankle := SKATE_ANKLE_ON_DECK
## Deck plane to sole distance of the feet on the board this frame (m).
var _skate_gap := 0.0


static func model_paths() -> PackedStringArray:
	if not _model_paths.is_empty():
		return _model_paths
	var paths := PackedStringArray()
	_collect_listed_models(paths)
	_collect_known_models(paths)
	paths.sort()
	if paths.is_empty():
		paths.append(MODEL_SCENE.resource_path)
	_model_paths = paths
	return paths


static func playable_model_paths() -> PackedStringArray:
	var out := PackedStringArray()
	for path: String in model_paths():
		if not SELECT_SKIP_MODELS.has(path):
			out.append(path)
	return out


static func _collect_listed_models(into: PackedStringArray) -> void:
	var names := PackedStringArray()
	if ResourceLoader.has_method("list_directory"):
		names = ResourceLoader.call("list_directory", MODEL_DIR) as PackedStringArray
	if names.is_empty():
		var dir := DirAccess.open(MODEL_DIR)
		if dir == null:
			return
		dir.list_dir_begin()
		var file := dir.get_next()
		while file != "":
			if not dir.current_is_dir():
				names.append(file)
			file = dir.get_next()
		dir.list_dir_end()
	for file: String in names:
		_try_add_model(into, file)


static func _collect_known_models(into: PackedStringArray) -> void:
	for path: String in KNOWN_MODELS:
		_try_add_model(into, path.get_file())


static func _try_add_model(into: PackedStringArray, file: String) -> void:
	var clean := file.trim_suffix("/").trim_suffix(".remap").get_file()
	if not (clean.ends_with(".glb") or clean.ends_with(".gltf")):
		return
	var full := MODEL_DIR.path_join(clean)
	if RESERVED_MODELS.has(full):
		return
	if not ResourceLoader.exists(full) and not FileAccess.file_exists(full):
		return
	if not into.has(full):
		into.append(full)


static func is_female_model(path: String) -> bool:
	return FEMALE_MODELS.has(path)


static func random_model_path() -> String:
	var paths := model_paths()
	var pool: PackedStringArray = PackedStringArray()
	for path: String in paths:
		if not STREET_SKIP_MODELS.has(path):
			pool.append(path)
	if pool.is_empty():
		pool = paths
	return pool[randi() % pool.size()]


## [method random_model_path] of one sex: a female street skin
## ([constant FEMALE_MODELS]) when [param female], else a male one, so a body
## always matches the name it carries ([method JobsCatalog.body_for]).
static func random_model_path_of(female: bool) -> String:
	var pool: PackedStringArray = PackedStringArray()
	for path: String in model_paths():
		if not STREET_SKIP_MODELS.has(path) and is_female_model(path) == female:
			pool.append(path)
	if pool.is_empty():
		return random_model_path()
	return pool[randi() % pool.size()]


func set_model_path(path: String) -> void:
	if path.is_empty() or not ResourceLoader.exists(path):
		return
	var packed := load(path) as PackedScene
	if packed == null:
		return
	model_scene = packed
	if is_node_ready():
		_install_rig()
		_bind()
		_ensure_shared_clips()
		_build_anim_tree()
		play_idle()
		_rebuild_worn()
		_apply_look()


func _ready() -> void:
	_install_rig()
	_bind()
	_apply_look()
	if Engine.is_editor_hint():
		_resolve_idle_clip()
		return
	_ensure_shared_clips()
	_build_anim_tree()
	set_process(true)
	play_idle()


func _install_rig() -> void:
	var packed := model_scene if model_scene != null else MODEL_SCENE
	var path := packed.resource_path
	var existing := get_node_or_null("Rig")
	if existing != null and (path == _installed_path or (_installed_path == "" and packed == MODEL_SCENE)):
		_installed_path = path
		return
	if existing != null:
		existing.free()
	var rig := packed.instantiate() as Node3D
	if rig == null:
		push_warning("CharacterVisual: could not instantiate %s" % packed.resource_path)
		return
	rig.name = "Rig"
	add_child(rig)
	_installed_path = path


## Binds the rig's own AnimationPlayer, skeleton and body mesh. Searched
## inside `Rig` only: a swapped rig is added after `HandSocket`, so a search
## of the whole visual found a held gun's AnimationPlayer (no clips: the
## graph went inactive and the pose froze) or a held burger's mesh (the name
## tag measured 5 cm, at the feet) whenever the same body was built again
## (a late joiner's cached look and look push do that).
func _bind() -> void:
	var rig := get_node_or_null(^"Rig")
	var scope: Node = rig if rig != null else self
	anim_player = _rig_node(scope, "AnimationPlayer", "AnimationPlayer") as AnimationPlayer  # NO_TRANSLATE
	var old_skeleton := skeleton
	skeleton = _rig_node(scope, "Skeleton3D", "Skeleton3D") as Skeleton3D  # NO_TRANSLATE
	if skeleton != old_skeleton:
		# A new rig is whole (its modifier and caps went with the old one).
		_limb_mask = 0
		_limb_modifier = null
		_limb_folds = PackedInt32Array()
		_limb_caps.clear()
		# The ragdoll lived under the old skeleton and went with it: the next
		# one is built on this rig ([method _ensure_ragdoll]).
		_simulator = null
		_grab_bone = null
		_phys_by_name.clear()
	mesh = null
	for node: Node in scope.find_children("*", "MeshInstance3D", true, false):
		if String(node.name) == "FocusOutline":
			continue
		if _is_rig_part(scope, node):
			mesh = node as MeshInstance3D
			break
		if mesh == null:
			mesh = node as MeshInstance3D
	_resolve_clips()
	_ensure_hand_anchor()
	_ensure_smoke_anchors()
	_face_move_direction()


## First node named [param node_name] of [param type] that came with the rig's
## GLB ([method _is_rig_part]), else the first one by that name.
func _rig_node(scope: Node, node_name: String, type: String) -> Node:
	var fallback: Node = null
	for node: Node in scope.find_children(node_name, type, true, false):
		if _is_rig_part(scope, node):
			return node
		if fallback == null:
			fallback = node
	return fallback


## [param node] came with the rig's GLB (the instanced rig owns it). Worn
## pieces (owner cleared when mounted), bone-attached armour and the skate
## board are owned by their own scene roots, so they never count.
static func _is_rig_part(scope: Node, node: Node) -> bool:
	return node.owner == scope


func _resolve_clips() -> void:
	_walk_clip = _find_clip(WALK_NAMES)
	_jog_clip = _find_clip(JOG_NAMES)
	_crouch_idle_clip = _find_clip(CROUCH_IDLE_NAMES)
	_crouch_walk_clip = _find_clip(CROUCH_WALK_NAMES)
	_fall_clip = _find_clip(FALL_NAMES)
	_hold_clip = _find_clip(HOLD_NAMES)
	_shoot_clip = _find_clip(SHOOT_NAMES)
	_shotgun_hold_clip = _find_clip(SHOTGUN_HOLD_NAMES)
	_shotgun_shoot_clip = _find_clip(SHOTGUN_SHOOT_NAMES)
	_smoke_clip = _find_clip(SMOKE_NAMES)
	_phone_clip = _find_clip(PHONE_NAMES)
	_sit_clip = _find_clip(SIT_NAMES)
	_resolve_talk_clips()
	_resolve_idle_clip()


func is_ragdolling() -> bool:
	return _ragdoll


func start_ragdoll(ignore: RID, bone_layer: int = 4) -> void:
	_bone_layer = bone_layer
	_drop_skate()
	_ensure_ragdoll()
	if _simulator == null or _ragdoll:
		return
	_ragdoll = true
	_ragdoll_began_msec = Time.get_ticks_msec()
	_sync_phone_prop()
	stop_talk()
	set_smoking(false)
	_end_hold_use(false)
	_unseat_carry()
	_seated = false
	_car_floor = NAN
	_place_rig(0.0)
	_reset_aim_visual()
	if _aim_modifier != null and is_instance_valid(_aim_modifier):
		_aim_modifier.active = false
	if anim_tree != null:
		anim_tree.active = false
	if anim_player != null:
		anim_player.pause()
	if ignore.is_valid():
		_simulator.physical_bones_add_collision_exception(ignore)
	_simulator.active = true
	_simulator.physical_bones_start_simulation()


func add_ragdoll_exception(rid: RID) -> void:
	if _simulator != null and rid.is_valid():
		_simulator.physical_bones_add_collision_exception(rid)


func grab_ragdoll_at(at: Vector3) -> void:
	if not _ragdoll:
		return
	_grab_bone = _closest_physical_bone(at)
	if _grab_bone == null:
		_grab_bone = _named_physical_bone("body")
	if _simulator == null:
		return
	# A settled corpse is frozen; wake it so the drag impulses move it.
	for node: Node in _simulator.get_children():
		var bone := node as PhysicalBone3D
		if bone == null:
			continue
		if "freeze" in bone:
			bone.freeze = false
		if "sleeping" in bone:
			bone.sleeping = false


func drag_ragdoll_to(target: Vector3, delta: float) -> void:
	if not _ragdoll or _grab_bone == null or not is_instance_valid(_grab_bone):
		return
	var err := target - _grab_bone.global_position
	_grab_bone.apply_central_impulse(err * _grab_bone.mass * 70.0 * delta)


func fling_ragdoll(velocity: Vector3) -> void:
	if not _ragdoll or _simulator == null:
		_grab_bone = null
		return
	for node: Node in _simulator.get_children():
		var bone := node as PhysicalBone3D
		if bone == null:
			continue
		var scale := 1.0 if bone == _grab_bone else 0.4
		bone.apply_central_impulse(velocity * bone.mass * scale)
	_grab_bone = null


func physical_rids() -> Array[RID]:
	var rids: Array[RID] = []
	if _simulator == null:
		return rids
	for node: Node in _simulator.get_children():
		var bone := node as PhysicalBone3D
		if bone != null:
			rids.append(bone.get_rid())
	return rids


## World-space shove for a gun / melee kill. Strong enough to flop, not
## a car hit.
static func shot_ragdoll_impulse(shot_dir: Vector3, knockback: float) -> Vector3:
	var dir := shot_dir
	if dir.length_squared() < 0.0001:
		dir = Vector3(0.0, 0.18, -1.0)
	dir = dir.normalized()
	if dir.y < 0.1:
		dir.y = 0.14
		dir = dir.normalized()
	var push := clampf(10.0 + knockback * 2.6, 12.0, 26.0)
	return dir * push + Vector3.UP * 6.0


func apply_ragdoll_impulse(impulse: Vector3, hit_at: Vector3) -> void:
	_queued_launch = impulse
	_queued_hit = hit_at
	_queued_vehicle = false
	_queue_launch()


## A car threw this ragdoll: every bone takes [param velocity] (m/s, the same
## for all, so nothing is torn apart) plus a spin about the hips that tips
## the head back toward the car, and the bones collide with vehicle hulls for
## [constant VEHICLE_CONTACT_SECONDS]. Every peer (the flop is local).
func apply_vehicle_launch(velocity: Vector3) -> void:
	_queued_launch = velocity
	_queued_vehicle = true
	_queue_launch()


func _queue_launch() -> void:
	if _launch_queued:
		return
	_launch_queued = true
	if not is_inside_tree():
		_flush_launch()
		return
	get_tree().physics_frame.connect(_flush_launch, CONNECT_ONE_SHOT)


func _flush_launch() -> void:
	_launch_queued = false
	if not _ragdoll or _simulator == null:
		return
	var impulse := _queued_launch
	var hit_at := _queued_hit
	if _queued_vehicle:
		_queued_vehicle = false
		_flush_vehicle_launch(impulse)
		return
	var body := _named_physical_bone("body")
	if body == null:
		body = _closest_physical_bone(hit_at)
	if body != null:
		body.apply_central_impulse(impulse)
		body.apply_impulse(impulse * 0.4, Vector3(0.0, 0.2, 0.1))
	for node: Node in _simulator.get_children():
		var bone := node as PhysicalBone3D
		if bone == null or bone == body:
			continue
		bone.apply_central_impulse(impulse * 0.28)


func _flush_vehicle_launch(velocity: Vector3) -> void:
	var hips := _named_physical_bone("body")
	if hips == null:
		hips = _first_physical_bone()
	if hips == null:
		return
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	var spin := Vector3.ZERO
	if flat.length_squared() > 0.01:
		spin = flat.normalized().cross(Vector3.UP) \
			* minf(velocity.length() * VEHICLE_SPIN_PER_SPEED, VEHICLE_SPIN_MAX)
	var pivot := hips.global_position
	_set_vehicle_contact(true)
	for node: Node in _simulator.get_children():
		var bone := node as PhysicalBone3D
		if bone == null:
			continue
		# Set, not added: a second hit on a flying body never stacks speed.
		var want := velocity + spin.cross(bone.global_position - pivot)
		bone.apply_central_impulse((want - bone.linear_velocity) * bone.mass)
	_vehicle_contact += 1
	get_tree().create_timer(VEHICLE_CONTACT_SECONDS, false, true).timeout.connect(
		_end_vehicle_contact.bind(_vehicle_contact))


func _end_vehicle_contact(serial: int) -> void:
	if serial == _vehicle_contact:
		_set_vehicle_contact(false)


## Ragdoll bones against vehicle hulls on or off ([constant RAGDOLL_VEHICLE_MASK]).
func _set_vehicle_contact(on: bool) -> void:
	if _simulator == null:
		return
	for node: Node in _simulator.get_children():
		var bone := node as PhysicalBone3D
		if bone == null:
			continue
		if on:
			bone.collision_mask |= RAGDOLL_VEHICLE_MASK
		else:
			bone.collision_mask &= ~RAGDOLL_VEHICLE_MASK


## True while the bones of a body a car threw still collide with vehicles.
func ragdoll_hits_vehicles() -> bool:
	var bone := _first_physical_bone()
	return _ragdoll and bone != null and (bone.collision_mask & RAGDOLL_VEHICLE_MASK) != 0


func freeze_ragdoll() -> void:
	if not _ragdoll or _simulator == null:
		return
	_vehicle_contact += 1
	_set_vehicle_contact(false)
	for node: Node in _simulator.get_children():
		var bone := node as PhysicalBone3D
		if bone == null:
			continue
		if "linear_velocity" in bone:
			bone.linear_velocity = Vector3.ZERO
		if "angular_velocity" in bone:
			bone.angular_velocity = Vector3.ZERO
		if "sleeping" in bone:
			bone.sleeping = true
		if "freeze" in bone:
			bone.freeze = true


func stop_ragdoll() -> Vector3:
	var hips := hips_world_position()
	if _simulator != null and _ragdoll:
		_simulator.physical_bones_stop_simulation()
		_simulator.active = false
	_vehicle_contact += 1
	_set_vehicle_contact(false)
	_ragdoll = false
	_grab_bone = null
	restore_limbs()
	_seat_physical_bones()
	if anim_tree != null:
		anim_tree.active = true
	if _ctl != null:
		_ctl.reset()
		_sync_overlay()
	if _aim_modifier != null and is_instance_valid(_aim_modifier):
		_aim_modifier.active = true
	play_idle()
	return hips


# --------------------------------------------------------------------------
# Dismemberment (local look; the mask is the server's, see [Dismember])
# --------------------------------------------------------------------------

func limb_mask() -> int:
	return _limb_mask


## Every peer: takes the limbs in [param mask] off this body (folds each
## chain into its joint, caps the stump, parks the chain's ragdoll bones)
## and, with [param gibs], throws each one as a local [Gib] along
## [param impulse]. Returns the bits newly cut (0 with the Dismemberment
## setting off: this peer keeps whole bodies).
func dismember(mask: int, gibs: bool = true, impulse: Vector3 = Vector3.ZERO) -> int:
	if skeleton == null or not GameConfig.dismemberment:
		return 0
	var want := Dismember.normalized(_limb_mask | mask)
	var fresh := want & ~_limb_mask
	if fresh == 0:
		return 0
	var before := _limb_mask
	_limb_mask = want
	_ensure_limb_modifier()
	for bit: int in Dismember.BITS:
		if not (fresh & bit):
			continue
		var bone := skeleton.find_bone(String(Dismember.CUT_BONE[bit]))
		if bone < 0:
			continue
		# An elbow stump cut earlier is not part of the arm that goes now.
		var lower := int(Dismember.LOWER.get(bit, 0))
		if gibs:
			_throw_limb(bit, bone, before & lower, impulse)
		_add_limb_cap(bit, bone)
		_park_limb_bones(bone, true)
	_rebuild_limb_folds()
	return fresh


## The body is whole again (respawn, an NPC stood back up at its post).
func restore_limbs() -> void:
	if _limb_mask == 0:
		return
	_limb_mask = 0
	_limb_folds = PackedInt32Array()
	for cap: Node in _limb_caps:
		if is_instance_valid(cap):
			cap.queue_free()
	_limb_caps.clear()
	if _limb_modifier != null and is_instance_valid(_limb_modifier):
		_limb_modifier.active = false
	if skeleton != null:
		for i in skeleton.get_bone_count():
			_park_limb_bones(i, false, false)


func _ensure_limb_modifier() -> void:
	if _limb_modifier == null or not is_instance_valid(_limb_modifier):
		_limb_modifier = LIMB_CUT_MODIFIER.new()
		_limb_modifier.name = "LimbCuts"
		_limb_modifier.set(&"host", self)
		skeleton.add_child(_limb_modifier)
	# Last: after the look offsets and the ragdoll simulator.
	skeleton.move_child(_limb_modifier, -1)
	_limb_modifier.active = true


func _rebuild_limb_folds() -> void:
	_limb_folds = PackedInt32Array()
	for bit: int in Dismember.BITS:
		if not (_limb_mask & bit):
			continue
		var bone := skeleton.find_bone(String(Dismember.CUT_BONE[bit]))
		if bone >= 0:
			_collect_limb_fold(bone, bone)


func _collect_limb_fold(bone: int, anchor: int) -> void:
	_limb_folds.append(bone)
	_limb_folds.append(anchor)
	for child: int in skeleton.get_bone_children(bone):
		_collect_limb_fold(child, anchor)


## From [code]LimbCuts[/code], every drawn frame of a cut body: each severed
## bone sits at its cut joint at almost no size, so every skinned mesh on it
## (body, worn pieces) closes to a point there. No allocation.
func apply_limb_cuts(skel: Skeleton3D) -> void:
	var at := Vector3.ZERO
	for i in range(0, _limb_folds.size(), 2):
		var bone := _limb_folds[i]
		if bone == _limb_folds[i + 1]:
			# The joint as the bone above holds it: the cut bone's own ragdoll
			# body is parked ([method _park_limb_bones]) and drifts.
			var parent := skel.get_bone_parent(bone)
			at = skel.get_bone_global_pose(bone).origin if parent < 0 \
				else skel.get_bone_global_pose(parent) * skel.get_bone_rest(bone).origin
		skel.set_bone_global_pose(bone, Transform3D(LIMB_FOLD_BASIS, at))


func _add_limb_cap(bit: int, bone: int) -> void:
	var parent := skeleton.get_bone_parent(bone)
	if parent < 0:
		return
	var socket := BoneAttachment3D.new()
	socket.name = "Stump%d" % bit
	skeleton.add_child(socket)
	socket.bone_idx = parent
	var cap := Gib.make_cap(bit)
	cap.position = skeleton.get_bone_rest(bone).origin
	if mesh != null:
		cap.layers = mesh.layers
	socket.add_child(cap)
	_limb_caps.append(socket)
	# The modifier stays the last child.
	if _limb_modifier != null:
		skeleton.move_child(_limb_modifier, -1)


## A severed chain's ragdoll bones stop touching anything and weigh nothing
## (they stay jointed to the body); [param on] false gives them back.
func _park_limb_bones(bone: int, on: bool, deep: bool = true) -> void:
	var phys := _named_physical_bone(skeleton.get_bone_name(bone))
	if phys != null:
		if on and not phys.has_meta(&"limb_parked"):
			phys.set_meta(&"limb_parked", Vector3(phys.collision_layer, phys.collision_mask, phys.mass))
			phys.collision_layer = 0
			phys.collision_mask = 0
			phys.mass = 0.02
			phys.gravity_scale = 0.0
		elif not on and phys.has_meta(&"limb_parked"):
			var kept: Vector3 = phys.get_meta(&"limb_parked")
			phys.remove_meta(&"limb_parked")
			phys.collision_layer = int(kept.x)
			phys.collision_mask = int(kept.y) & ~RAGDOLL_VEHICLE_MASK
			phys.mass = kept.z
			phys.gravity_scale = 1.0
	if deep:
		for child: int in skeleton.get_bone_children(bone):
			_park_limb_bones(child, on)


func _throw_limb(bit: int, bone: int, minus: int, impulse: Vector3) -> void:
	var host: Node = WorldRuntime.current.local_fx if WorldRuntime.current != null else null
	if host == null or mesh == null:
		return
	# A body that has lain a while is where its ragdoll bones are; a fresh
	# kill is still in its animated pose.
	var pose := skeleton.global_transform * skeleton.get_bone_global_pose(bone)
	var phys := _named_physical_bone(skeleton.get_bone_name(bone))
	if _ragdoll and phys != null and Time.get_ticks_msec() - _ragdoll_began_msec > 150:
		pose = Transform3D(phys.global_basis.orthonormalized() \
			* Basis.from_scale(pose.basis.get_scale()), phys.global_position)
	var dir := impulse
	if dir.length_squared() > 0.0001:
		dir = dir.normalized()
	# Off the body: away from the chest, along the hit, and up.
	var out := pose.origin - (skeleton.global_position + skeleton.global_basis.y * 1.1)
	out = out.normalized() if out.length_squared() > 0.0001 else Vector3.UP
	var speed := clampf(impulse.length() * 0.35, 2.4, 7.5)
	var velocity := (dir * 0.8 + out * 0.55).normalized() * speed * randf_range(0.8, 1.2) \
		+ Vector3.UP * randf_range(1.6, 3.4)
	Gib.request(host, mesh, skeleton, bit, minus, pose, velocity)


func hips_world_position() -> Vector3:
	# SkeletonModifier3D writes the flop for rendering; get_bone_global_pose()
	# still returns the idle pose under the CharacterBody during physics.
	# PhysicalBone3D.global_position is the actual body on the ground.
	if _ragdoll:
		var phys := _named_physical_bone("body")
		if phys == null:
			phys = _grab_bone
		if phys != null and is_instance_valid(phys):
			return phys.global_position
		var any := _first_physical_bone()
		if any != null:
			return any.global_position
	if skeleton == null:
		return global_position
	var idx := skeleton.find_bone("body")
	if idx < 0:
		idx = 0
	return skeleton.to_global(skeleton.get_bone_global_pose(idx).origin)


func has_idle() -> bool:
	return _idle_clip != &""


func has_jog() -> bool:
	return _jog_clip != &""


func has_walk() -> bool:
	return _walk_clip != &""


func has_crouch_idle() -> bool:
	return _crouch_idle_clip != &""


func has_crouch_walk() -> bool:
	return _crouch_walk_clip != &""


func has_fall() -> bool:
	return _fall_clip != &""


func has_sit_pose() -> bool:
	return _sit_clip != &""


func has_weapon_overlay() -> bool:
	return anim_tree != null and _hold_clip != &""


func has_shotgun_overlay() -> bool:
	_ensure_weapon_clips()
	return _shotgun_hold_clip != &"" and _shotgun_shoot_clip != &""


func weapon_overlay_clip() -> StringName:
	if _firing:
		return _active_shoot_clip()
	return _active_hold_clip() if _armed else &""


func has_phone_idle() -> bool:
	if _phone_clip == &"":
		_phone_clip = _find_clip(PHONE_NAMES)
	if _phone_clip == &"":
		_phone_clip = _ensure_clip(&"phone_idle_loop")
	return _phone_clip != &""


func is_using_phone() -> bool:
	return _using_phone


## Blend into the phone-idle loop while standing still so remotes can see
## someone in their phone. Moving, crouching or falling blends back out.
func set_using_phone(on: bool) -> void:
	if on == _using_phone:
		return
	_using_phone = on
	if on:
		if _phone_clip == &"":
			_phone_clip = _find_clip(PHONE_NAMES)
		if _phone_clip == &"":
			_phone_clip = _ensure_clip(&"phone_idle_loop")
		if _phone_clip == &"":
			_using_phone = false
			return
		if _talking:
			stop_talk()
	_refresh_pose()


## Clip currently blended over locomotion (sit, talk, phone, slouch), or empty.
func pose_clip() -> StringName:
	return _ctl.pose_clip() if _ctl != null else &""


## Camera look in world yaw + local pitch. The mesh facing lags so other
## players see the head (and a little torso when armed) turn first.
func set_look_aim(pitch: float, look_yaw: float, parent_yaw: float, moving: bool, delta: float) -> void:
	if _ragdoll:
		return
	_look_driven = true
	_ensure_aim_modifier()
	_look_pitch = clampf(pitch, -head_pitch_limit, head_pitch_limit)
	_look_yaw = look_yaw
	if _seated or _skate_state != &"":
		# The seat (or the board) owns the body facing; only the head follows the look.
		_body_yaw = parent_yaw
		_aim_ready = true
		rotation.y = 0.0
		return
	if not _aim_ready:
		_body_yaw = look_yaw
		_aim_ready = true
	var follow := look_follow_move if moving else look_follow_idle
	_body_yaw = lerp_angle(_body_yaw, look_yaw, 1.0 - exp(-follow * delta))
	var yaw_off := wrapf(_look_yaw - _body_yaw, -PI, PI)
	if absf(yaw_off) > head_yaw_limit:
		_body_yaw = _look_yaw - signf(yaw_off) * head_yaw_limit
	rotation.y = wrapf(_body_yaw - parent_yaw, -PI, PI)


func apply_aim_to_skeleton(skel: Skeleton3D) -> void:
	if skel == null or _ragdoll:
		return
	var yaw_off := clampf(wrapf(_look_yaw - _body_yaw, -PI, PI), -head_yaw_limit, head_yaw_limit)
	var pitch := _look_pitch
	if _ctl != null and is_hold_using():
		# Drinking or eating: the clip tips the head to the hand; most of the
		# look pitch would push the mouth off it.
		pitch *= 1.0 - 0.7 * _ctl.hold_weight(2)
	var body_p := pitch * armed_body_pitch if _armed else 0.0
	var body_y := yaw_off * armed_body_yaw if _armed else 0.0
	_add_bone_look(skel, "body", body_p, body_y)
	_add_bone_look(skel, "head", pitch - body_p, yaw_off - body_y)
	if _seated and not is_nan(_car_floor):
		_apply_car_legs(skel)
	if not is_zero_approx(_skate_lean):
		_apply_skate_twist(skel)
	if _skate_state != &"":
		_place_skate_board(skel)
	if _hit_bone >= 0:
		_apply_hit_react(skel)


## Hit reaction peak (rad) and how long the spring takes to settle.
const HIT_REACT_ANGLE := 0.42
const HIT_REACT_MSEC := 420
## Leaf bones pass the kick to their parent (a hand alone hardly reads).
const HIT_REACT_PASS_UP: PackedStringArray = ["hand.l", "hand.r", "foot.l", "foot.r"]


## Every peer, on a hit that did damage ([method WorldRuntime.play_hit_blood]):
## the bone nearest [param at] snaps away from [param dir] and springs back
## over [constant HIT_REACT_MSEC]. Runs in the aim modifier (after the
## animation), so it costs nothing until someone is hit.
func play_hit_react(at: Vector3, dir: Vector3) -> void:
	if _ragdoll or skeleton == null or Engine.is_editor_hint() or not is_visible_in_tree():
		return
	var best := -1
	var best_d := INF
	var skel_xf := skeleton.global_transform
	for i in skeleton.get_bone_count():
		if skeleton.get_bone_parent(i) < 0:
			continue
		var d := (skel_xf * skeleton.get_bone_global_pose(i).origin).distance_squared_to(at)
		if d < best_d:
			best_d = d
			best = i
	if best < 0:
		return
	if HIT_REACT_PASS_UP.has(skeleton.get_bone_name(best)) and skeleton.get_bone_parent(best) >= 0:
		best = skeleton.get_bone_parent(best)
	var push := dir
	push.y = 0.0
	if push.length_squared() < 0.0001:
		push = -global_basis.z
	# Turn the bone about the axis that tips it along the shot.
	var axis := Vector3.UP.cross(push.normalized())
	var bone_basis := (skel_xf.basis * skeleton.get_bone_global_pose(best).basis).orthonormalized()
	_hit_axis = (bone_basis.inverse() * axis).normalized()
	if not _hit_axis.is_finite() or _hit_axis.length_squared() < 0.5:
		_hit_axis = Vector3.RIGHT
	_hit_bone = best
	_hit_angle = HIT_REACT_ANGLE * randf_range(0.8, 1.1)
	_hit_start_msec = Time.get_ticks_msec()
	_ensure_aim_modifier()
	if _aim_modifier != null and is_instance_valid(_aim_modifier):
		_aim_modifier.active = true


func is_hit_reacting() -> bool:
	return _hit_bone >= 0 and Time.get_ticks_msec() - _hit_start_msec < HIT_REACT_MSEC


func _apply_hit_react(skel: Skeleton3D) -> void:
	var t := float(Time.get_ticks_msec() - _hit_start_msec) / float(HIT_REACT_MSEC)
	if t >= 1.0 or _hit_bone >= skel.get_bone_count():
		_hit_bone = -1
		if not _look_driven and is_nan(_car_floor) and _aim_modifier != null and is_instance_valid(_aim_modifier):
			_aim_modifier.set_deferred(&"active", false)
		return
	# Fast in (~6% of the time), then an eased spring back with a small overshoot.
	var rise := clampf(t / 0.06, 0.0, 1.0)
	var settle := exp(-5.5 * t) * cos(t * 7.0)
	var angle := _hit_angle * rise * settle * (1.0 - t)
	if absf(angle) < 0.0005:
		return
	skel.set_bone_pose_rotation(_hit_bone,
		skel.get_bone_pose_rotation(_hit_bone) * Quaternion(_hit_axis, angle))


func has_aim_offset() -> bool:
	return _aim_modifier != null and is_instance_valid(_aim_modifier)


## Third-person held mesh. Parent is [member hand_anchor] (`HandSocket/Grip`).
## Food and drinks ([FpGrips] drink / food grips) and the billiard cue also
## pick a hold clip on the arm layers and sit on that clip's socket
## ([method _place_held_visual]). An empty hand asked for while a drink or a
## bite plays waits for the clip to end (the last unit stays in the fingers).
func set_held_item(id: StringName) -> void:
	_ensure_hand_anchor()
	if hand_anchor == null or not is_instance_valid(hand_anchor):
		return
	if _hold_use_left > 0.0:
		if id == &"" and is_hold_using():
			_held_pending = true
			_held_pending_id = id
			return
		if id != _held_id:
			# Another item mid-clip: the drink (or stab, or punch) is cut off
			# (first person does too).
			_end_hold_use(false)
	_held_pending = false
	if id != &"":
		# Something in the hand: the fists come down.
		_fist_guard_left = 0.0
	for child: Node in hand_anchor.get_children():
		child.queue_free()
	_held_id = id
	_held_visual = null
	_held_kind = TpHold.NONE
	_held_placed = -1
	var item := ItemDB.get_item(id) if id != &"" else null
	var visual := Placeholder.visual_for(item) if item != null else null
	if visual != null:
		# pistol.tscn (and other hand scenes) are posed for first person. The
		# socket is the placement; keep the instance at identity so you can
		# move Grip in the editor. ItemData.tp_hold_* seat it in this hand only
		# (size, grip direction); the first-person hand never reads them.
		_held_grip_xf = item.tp_hold_transform() * Transform3D(Basis.IDENTITY, item.hand_offset)
		visual.transform = _held_grip_xf
		hand_anchor.add_child(visual)
		_held_visual = visual
		_held_kind = hold_kind_of(id)
		if _held_kind == TpHold.DRINK or _held_kind == TpHold.FOOD:
			_held_center = _node_bounds(visual, Transform3D.IDENTITY).get_center()
	if _hold_use_left > 0.0 and _held_kind != _hold_use_kind \
			and not (_hold_use_kind == TpHold.FISTS and id == &""):
		_end_hold_use(false)
	_sync_hold()


## The third-person hold of item [param id]: the [FpGrips] drink grip (cans,
## bottles, cups, jars, the fries carton) holds like a drink, its food grips
## (snacks, steaks, burgers, hot dogs, bread) like food, the billiard cue with
## both hands, a knife ([constant TP_KNIFE_IDS]) in the knife stance.
## Everything else stays on the plain grip.
static func hold_kind_of(id: StringName) -> int:
	if id == BilliardTable.CUE_ITEM_ID:
		return TpHold.CUE
	if TP_KNIFE_IDS.has(id):
		return TpHold.KNIFE
	match FpGrips.grip_of(id):
		FpGrips.Grip.DRINK:
			return TpHold.DRINK
		FpGrips.Grip.FOOD, FpGrips.Grip.FOOD_THICK:
			return TpHold.FOOD
	return TpHold.NONE


## Plays one drink or bite of the food in the hand on the hold layers (right
## arm and head) from its first frame, then goes back to the hold. False when
## the hand holds no food or drink (or not [param id]), or the rig has no hold
## clips. Every peer calls it on the server's word; the eater also at the click.
func play_hold_use(id: StringName) -> bool:
	if _ctl == null or not _ctl.has_hold() or id == &"" or id != _held_id:
		return false
	if _held_kind != TpHold.DRINK and _held_kind != TpHold.FOOD:
		return false
	var clip := _tp_clip(&"TP_Drink" if _held_kind == TpHold.DRINK else &"TP_Eat")
	if clip == &"" or anim_player == null:
		return false
	_hold_use_clip = clip
	_hold_use_left = anim_player.get_animation(clip).length
	_hold_use_kind = _held_kind
	_sync_hold(true)
	return true


## A drink or bite is playing on the hold layers ([method play_hold_use]).
func is_hold_using() -> bool:
	return _hold_use_left > 0.0 and (_hold_use_kind == TpHold.DRINK or _hold_use_kind == TpHold.FOOD)


## One melee swing of [param item_id] on the hold layers (both arms and the
## head), cut in from its first frame and back to the stance after it. Fists
## ([constant FISTS_ID], empty hand) throw TP_Fists_Punch_R / _L, alternating,
## and keep the guard (TP_Fists_Idle) up [constant FIST_GUARD_SECONDS]; a knife
## in the hand stabs TP_Knife_Attack. False when nothing plays: a baton
## (it keeps the walk arms), no clips, or a pose that wins over the hold (a
## gun, the phone, a carry, a car seat). Every peer calls it on the server's
## word ([method CombatController._fx]); the swinger also at the click. NPCs
## call it from their swing RPCs ([method Npc._play_melee_clip]);
## [param from_seconds] starts the clip that far in (a blow that came without
## its wind-up starts on its hit frame, [method melee_hit_seconds]).
func play_melee_attack(item_id: StringName, from_seconds: float = 0.0) -> bool:
	if _ctl == null or not _ctl.has_hold() or anim_player == null:
		return false
	var kind := TpHold.NONE
	var clip: StringName = &""
	if item_id == FISTS_ID:
		if _held_id != &"":
			return false
		kind = TpHold.FISTS
		clip = _tp_clip(&"TP_Fists_Punch_L" if _punch_side == 0 else &"TP_Fists_Punch_R")
		if clip != &"":
			_fist_guard_left = FIST_GUARD_SECONDS
	elif item_id != &"" and item_id == _held_id and _held_kind == TpHold.KNIFE:
		kind = TpHold.KNIFE
		clip = _tp_clip(&"TP_Knife_Attack")
	if clip == &"" or _effective_hold() != kind:
		return false
	if kind == TpHold.FISTS:
		_punch_side = 1 - _punch_side
	var length := anim_player.get_animation(clip).length
	var start := clampf(from_seconds, 0.0, length * 0.9)
	_hold_use_clip = clip
	_hold_use_left = length - start
	_hold_use_kind = kind
	_sync_hold(true, start)
	return true


## A punch or stab is playing on the hold layers ([method play_melee_attack]).
func is_melee_attacking() -> bool:
	return _hold_use_left > 0.0 and (_hold_use_kind == TpHold.KNIFE or _hold_use_kind == TpHold.FISTS)


## Puts the fists guard (TP_Fists_Idle) up without a punch, for
## [constant FIST_GUARD_SECONDS] from now: a brawling NPC squaring up between
## blows ([method Npc._update_visual], every frame of its brawl). Nothing with
## something in the hand.
func raise_fist_guard() -> void:
	if _held_id != &"":
		return
	var was_up := _fist_guard_left > 0.0
	_fist_guard_left = maxf(_fist_guard_left, FIST_GUARD_SECONDS)
	if not was_up:
		_sync_hold()


## The hand of the punch playing or last thrown: 0 right, 1 left.
func last_punch_side() -> int:
	return _punch_side


## Seconds into [param item_id]'s attack clip the blow lands (0 for weapons
## without one: bats, batons).
static func melee_hit_seconds(item_id: StringName) -> float:
	if item_id == FISTS_ID:
		return TP_FIST_HIT_SECONDS
	if TP_KNIFE_IDS.has(item_id):
		return TP_KNIFE_HIT_SECONDS
	return 0.0


## The hold the body shows now ([enum TpHold], after the gun and pose rules).
func hold_kind() -> int:
	return _effective_hold()


## The clip on the hold layers now (&"" without the hold layers).
func hold_clip() -> StringName:
	return _ctl.hold_clip() if _ctl != null else &""


## Eased weight of hold layer [param side] (0 right arm, 1 left arm, 2 head).
func hold_weight(side: int) -> float:
	return _ctl.hold_weight(side) if _ctl != null else 0.0


## The rig has the third-person hold clips and layers.
func has_tp_holds() -> bool:
	return _ctl != null and _ctl.has_hold()


## The model in the hand ([method set_held_item]), or null.
func held_visual() -> Node3D:
	return _held_visual if is_instance_valid(_held_visual) else null


## A prop held in both hands by this body's owner ([CarryController] hands
## carry: printers, money bags, clutter), or null. Every peer sets it
## ([method CarryController.note_carrier]). The arms take TP_Hold_Carry and,
## wherever this body shows in third person, the prop's meshes are drawn on
## the carry socket in front of the chest; its physics body stays where the
## carry steers it.
func set_carry_prop(prop: Node3D) -> void:
	# A freed prop reads as null: clearing one must still run (the seat hook
	# and the carry hold stayed on after a bag was freed in the hands).
	if prop == _carry_prop and (prop != null or not _carry_set):
		return
	_unseat_carry()
	_carry_prop = prop
	_carry_set = prop != null
	var hook := Callable(self, &"_update_carry_seat")
	if prop != null and not Engine.is_editor_hint():
		if not RenderingServer.frame_pre_draw.is_connected(hook):
			RenderingServer.frame_pre_draw.connect(hook)
	elif RenderingServer.frame_pre_draw.is_connected(hook):
		RenderingServer.frame_pre_draw.disconnect(hook)
	_sync_overlay()


func carry_prop() -> Node3D:
	return _carry_prop if is_instance_valid(_carry_prop) else null


## The carried prop's meshes are drawn on the socket this frame.
func is_carry_seated() -> bool:
	return _carry_seated


## World transform of the carry socket (bottom centre of a carried object).
func carry_socket_transform() -> Transform3D:
	if skeleton == null:
		return global_transform
	var bone := skeleton.find_bone(HIP_BONE)
	if bone < 0:
		return global_transform
	return PhysicsUtil.drawn_transform(skeleton) * skeleton.get_bone_global_pose(bone) * TP_SOCKET_CARRY_BODY


## Which hold shows: none while ragdolled, with a gun or a cigarette (their
## arm overlays win), or in a full-body arm pose (hands up, slouch, a talk
## gesture, a car seat); else a prop in both hands (it hides the slot item and
## beats the phone), then none with the phone up, then the cue, food or a
## drink, a knife, then the fists guard (empty hand, a punch thrown in the last
## [constant FIST_GUARD_SECONDS]).
func _effective_hold() -> int:
	if _ctl == null or not _ctl.has_hold():
		return TpHold.NONE
	if _ragdoll or _armed or _smoking or _talking or _body_loop_clip != &"" or is_car_seated():
		return TpHold.NONE
	if _carry_prop != null and is_instance_valid(_carry_prop):
		return TpHold.CARRY
	if _using_phone:
		return TpHold.NONE
	if _held_kind == TpHold.CUE or _held_kind == TpHold.DRINK or _held_kind == TpHold.FOOD \
			or _held_kind == TpHold.KNIFE:
		return _held_kind
	if _held_id == &"" and _fist_guard_left > 0.0:
		return TpHold.FISTS
	return TpHold.NONE


## The resting clip of hold [param kind] and its layer weights (right arm, left
## arm, head): [clip, r, l, head]. Food and drinks hold with the right arm
## only; the carry with both arms; the cue, knife and fists with both arms and
## the head.
func _stance_hold(kind: int) -> Array:
	match kind:
		TpHold.DRINK, TpHold.FOOD:
			return [_tp_clip(&"TP_Hold_Food_Drink"), 1.0, 0.0, 0.0]
		TpHold.CARRY:
			return [_tp_clip(&"TP_Hold_Carry"), 1.0, 1.0, 0.0]
		TpHold.CUE:
			return [_tp_clip(&"TP_Hold_Cue"), 1.0, 1.0, 1.0]
		TpHold.KNIFE:
			return [_tp_clip(&"TP_Knife_Idle"), 1.0, 1.0, 1.0]
		TpHold.FISTS:
			return [_tp_clip(&"TP_Fists_Idle"), 1.0, 1.0, 1.0]
	return [&"", 0.0, 0.0, 0.0]


## Hold layer goals for the current state. [param restart] plays the clip
## (a drink, a bite, a punch, a stab) from its first frame at once, or from
## [param start] seconds in.
func _sync_hold(restart: bool = false, start: float = 0.0) -> void:
	if _ctl == null or not _ctl.is_built() or not _ctl.has_hold():
		_place_held_visual(TpHold.NONE)
		return
	var kind := _effective_hold()
	if _hold_use_left > 0.0 and kind != _hold_use_kind:
		# Drawn a gun, lit up, got in a car: the drink (or swing) stops.
		_end_hold_use(false)
	if _hold_use_left > 0.0:
		# A drink or bite moves the right arm and the head; a swing both arms
		# and the head.
		var both := 0.0 if kind == TpHold.DRINK or kind == TpHold.FOOD else 1.0
		_ctl.set_hold(_hold_use_clip, 1.0, both, 1.0, true, restart, start)
	else:
		var stance := _stance_hold(kind)
		_ctl.set_hold(stance[0], stance[1], stance[2], stance[3])
	_place_held_visual(kind)


## Every frame while a drink, bite or swing plays: at its end, back to the
## hold. The fists guard counts down and drops when it runs out.
func _tick_hold_use(delta: float) -> void:
	if _fist_guard_left > 0.0:
		_fist_guard_left -= delta
		if _fist_guard_left <= 0.0:
			_fist_guard_left = 0.0
			_sync_hold()
	if _hold_use_left <= 0.0:
		return
	_hold_use_left -= delta
	if _hold_use_left <= 0.0:
		_end_hold_use()


## Drink / bite / swing over: the empty hand asked for meanwhile (the hold
## fades out), or back to the hold, cut over (the clips share that frame).
func _end_hold_use(resync: bool = true) -> void:
	if _hold_use_left <= 0.0 and _hold_use_clip == &"":
		return
	var used := _hold_use_kind
	_hold_use_left = 0.0
	_hold_use_clip = &""
	_hold_use_kind = TpHold.NONE
	if not resync:
		return
	if _held_pending:
		_held_pending = false
		set_held_item(_held_pending_id)
		return
	var kind := _effective_hold()
	if _ctl != null and kind == used:
		var stance := _stance_hold(kind)
		_ctl.set_hold(stance[0], stance[1], stance[2], stance[3], true)


## Seats the held model for [param kind]: on the drink / food / cue socket
## (centred, at its third-person scale), hidden behind a prop in both hands,
## else on the grip as its item data says.
func _place_held_visual(kind: int) -> void:
	if _held_visual == null or not is_instance_valid(_held_visual) or hand_anchor == null:
		_held_placed = kind
		return
	if kind == _held_placed:
		return
	_held_placed = kind
	_held_visual.visible = kind != TpHold.CARRY and not _phone_prop_on
	var socket := Transform3D.IDENTITY
	match kind:
		TpHold.DRINK:
			socket = TP_SOCKET_DRINK
		TpHold.FOOD:
			socket = TP_SOCKET_FOOD
		TpHold.CUE:
			socket = TP_SOCKET_CUE_R
		TpHold.KNIFE:
			socket = TP_SOCKET_KNIFE_R
		_:
			_held_visual.transform = _held_grip_xf
			return
	var to_socket := hand_anchor.transform.affine_inverse() * socket
	if kind == TpHold.CUE:
		_held_visual.transform = to_socket * _cue_fit(_held_visual)
		return
	if kind == TpHold.KNIFE:
		_held_visual.transform = to_socket * knife_mount(_held_id, _held_grip_xf.basis.get_scale())
		return
	var size := _held_grip_xf.basis.get_scale()
	_held_visual.transform = to_socket * Transform3D(Basis.from_scale(size), -(_held_center * size))


## Blade [param id]'s model under Socket_TP_Knife_R at [param scale]
## ([constant TP_KNIFE_FITS]): tip up the socket's +Y, edge along +Z, the middle
## of the handle on the socket.
static func knife_mount(id: StringName, scale: Vector3) -> Transform3D:
	var fit: Array = TP_KNIFE_FITS.get(id, TP_KNIFE_FITS[&"knife"])
	return Transform3D(fit[0] as Basis, Vector3.ZERO) * Transform3D(Basis.from_scale(scale), Vector3.ZERO) 		* Transform3D(Basis.IDENTITY, -(fit[1] as Vector3))


## The cue grip scene (`billiard_cue_pose.gd`): its root is the grip point with
## the tip along `tip_direction`. Turned so the tip runs up the socket's +Y,
## gripped [constant TP_CUE_GRIP_FROM_BUTT] up from the butt.
static func _cue_fit(cue: Node3D) -> Transform3D:
	var tip: Variant = cue.get(&"tip_direction")
	var grip: Variant = cue.get(&"grip_from_butt")
	if not (tip is Vector3) or (tip as Vector3).length_squared() < 1e-6:
		return Transform3D.IDENTITY
	var turn := Basis(Quaternion((tip as Vector3).normalized(), Vector3.UP))
	var from_butt := float(grip) if grip != null else TP_CUE_GRIP_FROM_BUTT
	return Transform3D(turn, Vector3.UP * (from_butt - TP_CUE_GRIP_FROM_BUTT))


## Box around the meshes under [param root] (itself included), in the space
## [param xf] maps root's space into.
static func _node_bounds(root: Node3D, xf: Transform3D) -> AABB:
	var out := AABB()
	var found := false
	var inner := Placeholder.mesh_bounds(root)
	if inner.size != Vector3.ZERO:
		out = xf * inner
		found = true
	var mi := root as MeshInstance3D
	if mi != null and mi.mesh != null:
		var own := xf * mi.mesh.get_aabb()
		out = own if not found else out.merge(own)
	return out


## The hold clip [param clip] in this rig's `tphold` library (&"" without it).
func _tp_clip(clip: StringName) -> StringName:
	return _tp_clips.get(clip, &"")


## Players and NPCs alike: the hold clips retargeted to this rig in the
## `tphold` library, shared by every body of the same model.
func _ensure_tp_hold_clips() -> void:
	_tp_clips.clear()
	if anim_player == null:
		return
	if not anim_player.has_animation_library(TP_HOLD_LIB):
		var src := _tp_holds_library()
		if src == null:
			return
		var lib: AnimationLibrary = _tp_holds_cache.get(_installed_path)
		if lib == null:
			lib = AnimationLibrary.new()
			var female := is_female_model(_installed_path)
			for anim_name: StringName in src.get_animation_list():
				lib.add_animation(anim_name, _retarget_clip(src.get_animation(anim_name), female,
					TP_HOLD_BOTH_HANDS.has(anim_name)))
			if not _installed_path.is_empty():
				_tp_holds_cache[_installed_path] = lib
		anim_player.add_animation_library(TP_HOLD_LIB, lib)
	for clips: Dictionary in [TP_HOLD_CLIPS, TP_MELEE_CLIPS]:
		for clip: StringName in clips:
			var full := StringName("%s/%s" % [TP_HOLD_LIB, clip])
			if anim_player.has_animation(full):
				_tp_clips[clip] = full


## The hold and melee clips as exported, in one library. Both GLBs import as
## an AnimationLibrary (clips only, no body mesh); a file still imported as a
## scene is read through its AnimationPlayer.
static func _tp_holds_library() -> AnimationLibrary:
	if _source_tp_holds != null:
		return _source_tp_holds
	var lib := AnimationLibrary.new()
	_add_tp_clips(lib, TP_HOLDS_ANIMS, TP_HOLD_CLIPS)
	_add_tp_clips(lib, TP_MELEE_ANIMS, TP_MELEE_CLIPS)
	if lib.get_animation_list().is_empty():
		return null
	_source_tp_holds = lib
	return lib


static func _add_tp_clips(lib: AnimationLibrary, path: String, clips: Dictionary) -> void:
	if not ResourceLoader.exists(path):
		return
	var res := load(path)
	var src := res as AnimationLibrary
	var donor: Node = null
	if src == null and res is PackedScene:
		donor = (res as PackedScene).instantiate()
		var player := donor.find_child("AnimationPlayer", true, false) as AnimationPlayer
		if player != null and player.has_animation_library(&""):
			src = player.get_animation_library(&"")
	if src != null:
		for clip_name: StringName in clips:
			if not src.has_animation(clip_name):
				continue
			var clip := src.get_animation(clip_name).duplicate() as Animation
			# Bones only.
			for t in range(clip.get_track_count() - 1, -1, -1):
				if clip.track_get_path(t).get_subname_count() < 1:
					clip.remove_track(t)
			clip.loop_mode = Animation.LOOP_LINEAR if bool(clips[clip_name]) else Animation.LOOP_NONE
			lib.add_animation(clip_name, clip)
	if donor != null:
		donor.free()


## Every frame while a prop is in this body's hands ([method _process], and
## again at `RenderingServer.frame_pre_draw` when frames are drawn: by then a
## carrier client's own copy has moved for this frame and the rig has posed):
## its meshes are drawn on the carry socket wherever this body shows in third
## person, and put back when it does not (the carrier's own first person keeps
## the prop where the carry holds it).
func _update_carry_seat() -> void:
	if not is_instance_valid(_carry_prop):
		# Freed in the hands (banked, despawned): `_carry_prop == null` is
		# already true for it, so let go here (once: clears the hook and
		# [member _carry_set]).
		set_carry_prop(null)
		return
	var show := is_inside_tree() and is_visible_in_tree() and _carry_prop.is_inside_tree() \
		and _effective_hold() == TpHold.CARRY and skeleton != null
	var bone := skeleton.find_bone(HIP_BONE) if show else -1
	if bone < 0:
		_unseat_carry()
		return
	if _carry_parts.is_empty():
		_capture_carry_parts()
		if _carry_parts.is_empty():
			return
	var skel_xf := PhysicsUtil.drawn_transform(skeleton)
	var body_xf := skeleton.get_bone_global_pose(bone)
	var socket := skel_xf * body_xf * TP_SOCKET_CARRY_BODY
	var fwd := socket.origin - skel_xf * body_xf.origin
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 1e-6 else -global_basis.z
	var side := fwd.cross(Vector3.UP)
	var prop_xf := PhysicsUtil.drawn_transform(_carry_prop)
	var b := prop_xf.basis
	# Half extents of the (turned) prop along up, the facing and across.
	var bag := CarryController.rides_hand(_carry_prop)
	var size := TP_CARRY_BAG_SCALE if bag else 1.0
	var h := _carry_half * size
	var up_half := absf(b.x.y) * h.x + absf(b.y.y) * h.y + absf(b.z.y) * h.z
	var fwd_half := absf(b.x.dot(fwd)) * h.x + absf(b.y.dot(fwd)) * h.y + absf(b.z.dot(fwd)) * h.z
	var side_half := absf(b.x.dot(side)) * h.x + absf(b.y.dot(side)) * h.y + absf(b.z.dot(side)) * h.z
	# A long prop pointing ahead is drawn turned across the arms instead.
	var turn := Basis.IDENTITY
	if fwd_half > side_half + TP_CARRY_TURN_MARGIN:
		turn = Basis(Vector3.UP, PI * 0.5)
		fwd_half = side_half
	var want := socket.origin + Vector3.UP * up_half + fwd * maxf(0.0, fwd_half - TP_CARRY_HALF_DEPTH)
	if bag:
		want.y -= TP_CARRY_BAG_DROP
		turn = turn.scaled(Vector3.ONE * size)
	# Turned about its centre, then moved onto the socket; in the prop's space.
	var seat := Transform3D(turn, want - turn * (prop_xf * _carry_center))
	var to_part := prop_xf.affine_inverse() * seat * prop_xf
	for i in _carry_parts.size():
		var part := _carry_parts[i]
		if not is_instance_valid(part) or part.get_parent() != _carry_prop:
			continue
		part.transform = to_part * _carry_rest[i]
	_carry_seated = true


## The prop's drawn parts: its direct children that are not collision or
## areas (meshes, a pickup's `Visual`), with their rest transforms; their
## centre and half size in the prop's space.
func _capture_carry_parts() -> void:
	var box := AABB()
	var found := false
	for child: Node in _carry_prop.get_children():
		var part := child as Node3D
		if part == null or part is CollisionShape3D or part is CollisionPolygon3D \
				or part is CollisionObject3D or not part.visible:
			continue
		_carry_parts.append(part)
		_carry_rest.append(part.transform)
		_carry_modes.append(part.physics_interpolation_mode)
		# Drawn as set under the prop's interpolated pose (see PhysicsUtil).
		part.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		var bounds := _node_bounds(part, part.transform)
		if bounds.size == Vector3.ZERO:
			continue
		box = bounds if not found else box.merge(bounds)
		found = true
	if not found:
		box = CarryController.body_box(_carry_prop)
	_carry_center = box.get_center()
	_carry_half = box.size * 0.5


## The carried prop's parts back where they were.
func _unseat_carry() -> void:
	if _carry_parts.is_empty():
		_carry_seated = false
		return
	var prop_ok := is_instance_valid(_carry_prop)
	for i in _carry_parts.size():
		var part := _carry_parts[i]
		if not prop_ok or not is_instance_valid(part) or part.get_parent() != _carry_prop:
			continue
		part.transform = _carry_rest[i]
		part.physics_interpolation_mode = _carry_modes[i] as Node.PhysicsInterpolationMode
		if part.is_inside_tree():
			part.reset_physics_interpolation()
	_carry_parts.clear()
	_carry_rest.clear()
	_carry_modes.clear()
	_carry_seated = false


## World box around every mesh held on [param grip] (the third-person
## `HandSocket/Grip`), models on their way out left aside. Empty when nothing
## is held.
static func held_world_aabb(grip: Node3D) -> AABB:
	var out := AABB()
	var found := false
	if grip == null:
		return out
	for child: Node in grip.get_children():
		var root := child as Node3D
		if root == null or root.is_queued_for_deletion():
			continue
		var local := Placeholder.mesh_bounds(root)
		var has := local.size != Vector3.ZERO
		var mi := root as MeshInstance3D
		if mi != null and mi.mesh != null:
			local = mi.mesh.get_aabb() if not has else local.merge(mi.mesh.get_aabb())
			has = true
		if not has:
			continue
		var box := root.global_transform * local
		out = box if not found else out.merge(box)
		found = true
	return out


## Guns carried but not in hand. Pistols ride the right hip; long guns hang
## on the back, slightly tilted, side by side when there are two. Pass the
## list again after the gun is drawn and it leaves its slot.
func set_stowed_weapons(ids: PackedStringArray) -> void:
	if skeleton != _stow_skeleton:
		_stowed_key = "\n"
	var key := ",".join(ids)
	if key == _stowed_key:
		return
	_stowed_key = key
	var socket := get_node_or_null(^"StowSocket") as BoneAttachment3D
	if socket != null:
		socket.free()
	_stow_skeleton = skeleton
	if ids.is_empty() or skeleton == null:
		return
	var bone := skeleton.find_bone(String(STOW_BONE))
	if bone < 0:
		return
	socket = BoneAttachment3D.new()
	socket.name = "StowSocket"
	socket.use_external_skeleton = true
	add_child(socket)
	socket.external_skeleton = socket.get_path_to(skeleton)
	socket.bone_name = String(STOW_BONE)
	# Slots are authored in skeleton space; the socket follows the bone.
	var to_bone := skeleton.get_bone_global_rest(bone).affine_inverse()
	var hip_used := false
	var long_ids: Array[ItemData] = []
	for id: String in ids:
		var item := ItemDB.get_item(StringName(id))
		if item == null or not item.is_gun():
			continue
		if item.long_gun:
			long_ids.append(item)
		elif not hip_used:
			hip_used = true
			_mount_stowed(socket, item, to_bone * _stow_slot(STOW_HIP_AT, STOW_HIP_BARREL, STOW_HIP_TOP))
	# Fixed order so a gun keeps its side of the back.
	long_ids.sort_custom(func(a: ItemData, b: ItemData) -> bool: return String(a.id) < String(b.id))
	for i in mini(long_ids.size(), 2):
		var slot := _stow_slot(STOW_BACK_AT, STOW_BACK_BARREL, STOW_BACK_SIDE, true)
		if long_ids.size() > 1:
			slot = slot.translated(Vector3(STOW_BACK_SPREAD * (-1.0 if i == 0 else 1.0), 0.0, 0.0))
		_mount_stowed(socket, long_ids[i], to_bone * slot)


## Skeleton-space slot. Held gun scenes point the barrel along +Z with the
## grip at the origin. [param side_is_x]: [param up] is the gun's side (+X)
## instead of its top (+Y).
func _stow_slot(at: Vector3, barrel: Vector3, up: Vector3, side_is_x := false) -> Transform3D:
	var z := barrel.normalized()
	var other := (up - z * up.dot(z)).normalized()
	var b: Basis
	if side_is_x:
		b = Basis(other, z.cross(other), z)
	else:
		b = Basis(other.cross(z), other, z)
	return Transform3D(b, at)


func _mount_stowed(socket: Node3D, item: ItemData, xform: Transform3D) -> void:
	var visual := Placeholder.visual_for(item)
	if visual == null:
		return
	var holder := Node3D.new()
	holder.name = "Stowed_%s" % item.id
	holder.transform = xform
	socket.add_child(holder)
	visual.transform = Transform3D.IDENTITY
	holder.add_child(visual)


func puff_held_muzzle() -> void:
	if hand_anchor == null or not is_instance_valid(hand_anchor):
		return
	for child: Node in hand_anchor.get_children():
		if child.has_method(&"puff_muzzle"):
			child.puff_muzzle()


## Unarmed keeps full-body idle/walk/jog/crouch. Armed overlays the gun pose
## on the arms; standing also overlays the head. Body stays on locomotion.
## [param shotgun] selects shotgunHold / shotgun_Fire instead of the pistol pair.
func set_weapon_overlay(armed: bool, shotgun: bool = false) -> void:
	var next_shotgun := armed and shotgun
	if next_shotgun:
		_ensure_weapon_clips()
	if armed == _armed and next_shotgun == _shotgun:
		_sync_overlay()
		return
	_shotgun = next_shotgun
	_armed = armed
	if not armed:
		_firing = false
	_sync_overlay()


## Plays the armed fire clip on the arms, then returns to hold if still armed.
func play_weapon_fire(seconds: float = -1.0) -> void:
	var shoot := _active_shoot_clip()
	if not _armed or shoot == &"":
		return
	_firing = true
	_restart_weapon_fire()
	var wait := seconds
	if wait < 0.0 and anim_player != null:
		var clip := anim_player.get_animation(shoot)
		wait = clip.length if clip != null else 0.35
	if _fire_tween != null and _fire_tween.is_valid():
		_fire_tween.kill()
	_fire_tween = create_tween()
	_fire_tween.tween_interval(maxf(0.08, wait))
	_fire_tween.tween_callback(func() -> void:
		_firing = false
		if _armed:
			_sync_overlay()
	)


func visual_height() -> float:
	var h := BASE_HEIGHT
	if mesh != null:
		var aabb := mesh.get_aabb()
		h = aabb.position.y + aabb.size.y
	return h * scale.y


## GLB the rig was built from ("" until the first install).
func model_path() -> String:
	return _installed_path


## True when the rig has the part surfaces CharacterLook paints.
func is_customizable() -> bool:
	return mesh != null and CharacterLook.mesh_is_customizable(mesh.mesh)


## Colours, eyes and mouth for a customizable rig. Ignored by other GLBs;
## kept and re-applied if the rig is swapped to a customizable one later.
func set_look(look: Dictionary) -> void:
	_look = CharacterLook.sanitize(look)
	_apply_look()


func face() -> CharacterFace:
	return _face


## World transform of the `head` bone (current pose).
func head_global_transform() -> Transform3D:
	if skeleton == null:
		return global_transform * Transform3D(Basis.IDENTITY, Vector3.UP * 1.6)
	var idx := skeleton.find_bone("head")
	if idx < 0:
		return skeleton.global_transform
	return skeleton.global_transform * skeleton.get_bone_global_pose(idx)


func _apply_look() -> void:
	if Engine.is_editor_hint():
		return
	if not is_customizable():
		if _face != null and is_instance_valid(_face):
			_face.free()
		_face = null
		return
	CharacterLook.apply(mesh, _look if not _look.is_empty() else CharacterLook.defaults(), _installed_path)
	_apply_tuck()
	if _face == null or not is_instance_valid(_face):
		_face = CharacterFace.new()
		_face.name = "Face"
		add_child(_face)
	_face.host = self


func apply_tint(tint: Color) -> void:
	if mesh == null:
		return
	if is_customizable():
		mesh.material_override = null
		return
	var albedo: Texture2D = null
	var src := mesh.get_active_material(0)
	if src is StandardMaterial3D:
		albedo = (src as StandardMaterial3D).albedo_texture
	elif src is ShaderMaterial:
		var existing: Variant = (src as ShaderMaterial).get_shader_parameter(&"albedo_texture")
		if existing is Texture2D:
			albedo = existing as Texture2D
	mesh.material_override = RetroStyle.textured_material(albedo, tint)


## Blend back to a standing idle. A seat keeps its sit pose.
func play_idle() -> void:
	if _ragdoll:
		return
	if _talking:
		stop_talk()
	_stop_body_loop()
	_crouching = false
	_moving = false
	_airborne = false
	if _idle_clip == &"":
		_resolve_idle_clip()
	_set_goals(0.0, false, false)
	_refresh_pose()
	_sync_overlay()


## Full-body loop blended over locomotion (slouch, hands up, ...). Call it
## every frame if you like; the same clip is a no-op. Any [method set_locomotion]
## call releases it.
func play_body_loop(clip_name: StringName) -> void:
	if _ragdoll or _talking or clip_name == &"":
		return
	if clip_name == _body_loop_req and _body_loop_clip != &"":
		return
	var clip := _ensure_clip(clip_name)
	if clip == &"":
		# Once per clip name: callers ask every tick.
		if not Engine.is_editor_hint() and anim_player != null and not _missing_clips.has(&"warned:" + clip_name):
			_missing_clips[&"warned:" + clip_name] = true
			push_warning("CharacterVisual: body loop '%s' missing. Have: %s" % [
				clip_name, ", ".join(anim_player.get_animation_list()),
			])
		return
	_body_loop_req = clip_name
	_body_loop_clip = clip
	_refresh_pose()


func _stop_body_loop() -> void:
	if _body_loop_clip == &"":
		return
	_body_loop_clip = &""
	_body_loop_req = &""
	_refresh_pose()


## Sit on / off. Blends `sit_loop` over locomotion, lowers the rig so the hips
## land on the seat, and turns the body to face along the seat. The node that
## owns this character must put its origin on the seat surface.
func set_seated(on: bool) -> void:
	if on == _seated:
		return
	if on:
		if _ragdoll:
			return
		if _sit_clip == &"":
			_sit_clip = _find_clip(SIT_NAMES)
		if _sit_clip == &"":
			_sit_clip = _ensure_clip(&"sit_loop")
		if _sit_clip == &"":
			return
		if _talking:
			stop_talk()
	_seated = on
	if not on:
		set_car_seat(NAN)
	_aim_ready = false
	# The owner faces the seat now; drop any leftover look-lag facing and head turn.
	rotation.y = 0.0
	_look_pitch = 0.0
	_look_yaw = _body_yaw
	_place_rig(1.0 if on else 0.0)
	_refresh_pose()
	_sync_overlay()


func is_seated() -> bool:
	return _seated


## Car seat leg pose (sit clip still playing): the body leans back
## [constant CAR_RECLINE], the thighs lift [constant CAR_THIGH_LIFT] and the
## shins swing forward until the soles rest [constant CAR_SOLE_CLEAR] above
## [param floor_y], the cab floor's height under the seat point in the
## owner's space (below 0). Runs in the aim modifier after the animation. NAN
## goes back to the plain chair sit. A chair sit's shins hang straight down,
## so in a car the feet poked out under the body.
func set_car_seat(floor_y: float) -> void:
	_car_floor = floor_y
	if is_nan(floor_y):
		if not _look_driven and _hit_bone < 0 and _aim_modifier != null and is_instance_valid(_aim_modifier):
			_aim_modifier.active = false
		return
	_ensure_aim_modifier()
	if _aim_modifier != null and is_instance_valid(_aim_modifier):
		_aim_modifier.active = true


func is_car_seated() -> bool:
	return _seated and not is_nan(_car_floor)


## Car seat pose: lean back (rad), thigh lift over level (rad), the shin's
## widest swing forward (rad from straight down), and the gap kept between
## the soles and the floor (m).
const CAR_RECLINE := 0.14
const CAR_THIGH_LIFT := 0.55
const CAR_SHIN_MAX := 1.3
const CAR_SOLE_CLEAR := 0.12
## Thigh, shin and foot bones, left leg then right.
const CAR_LEG_BONES: PackedStringArray = ["upperleg.l", "lowerleg.l", "foot.l", "upperleg.r", "lowerleg.r", "foot.r"]


func _apply_car_legs(skel: Skeleton3D) -> void:
	var body := skel.find_bone(HIP_BONE)
	if body >= 0:
		skel.set_bone_pose_rotation(body, skel.get_bone_pose_rotation(body)
			* Quaternion(Vector3.RIGHT, CAR_RECLINE * -pitch_sign))
	var to_skel := skel.global_transform.affine_inverse()
	var owner_xf := get_parent_node_3d().global_transform if get_parent_node_3d() != null else global_transform
	var up := (to_skel.basis * owner_xf.basis.y).normalized()
	var floor_at := to_skel * (owner_xf * Vector3(0.0, _car_floor, 0.0))
	for side in 2:
		var hip := skel.find_bone(CAR_LEG_BONES[side * 3])
		var knee := skel.find_bone(CAR_LEG_BONES[side * 3 + 1])
		var foot := skel.find_bone(CAR_LEG_BONES[side * 3 + 2])
		if hip < 0 or knee < 0 or foot < 0:
			continue
		var hip_xf := skel.get_bone_global_pose(hip)
		var knee_xf := skel.get_bone_global_pose(knee)
		var foot_xf := skel.get_bone_global_pose(foot)
		var thigh := knee_xf.origin - hip_xf.origin
		var shin := foot_xf.origin - knee_xf.origin
		var fwd := thigh - up * thigh.dot(up)
		if fwd.length_squared() < 1e-6 or shin.length_squared() < 1e-6:
			continue
		fwd = fwd.normalized()
		var knee_at := hip_xf.origin + (fwd * cos(CAR_THIGH_LIFT) + up * sin(CAR_THIGH_LIFT)) * thigh.length()
		var drop := (knee_at - floor_at).dot(up) - CAR_SOLE_CLEAR
		var swing := acos(clampf(drop / shin.length(), 0.0, 1.0))
		swing = minf(swing, CAR_SHIN_MAX)
		var foot_at := knee_at + (fwd * sin(swing) - up * cos(swing)) * shin.length()
		var turn_thigh := Quaternion(thigh.normalized(), (knee_at - hip_xf.origin).normalized())
		var turn_shin := Quaternion((turn_thigh * shin).normalized(), (foot_at - knee_at).normalized())
		var parent := skel.get_bone_parent(hip)
		var parent_rot := skel.get_bone_global_pose(parent).basis.get_rotation_quaternion() \
			if parent >= 0 else Quaternion.IDENTITY
		var hip_rot := turn_thigh * hip_xf.basis.get_rotation_quaternion()
		var knee_rot := turn_shin * turn_thigh * knee_xf.basis.get_rotation_quaternion()
		# The foot keeps its clip angle (sole flat on the floor).
		var foot_rot := foot_xf.basis.get_rotation_quaternion()
		skel.set_bone_pose_rotation(hip, (parent_rot.inverse() * hip_rot).normalized())
		skel.set_bone_pose_rotation(knee, (hip_rot.inverse() * knee_rot).normalized())
		skel.set_bone_pose_rotation(foot, (knee_rot.inverse() * foot_rot).normalized())


## Chooses the one full-body pose the graph blends over locomotion.
## Priority: seat, talk gesture, body loop, phone (only while standing still).
func _refresh_pose() -> void:
	if _ctl == null:
		return
	var clip: StringName = &""
	if _seated and _sit_clip != &"":
		clip = _sit_clip
	elif _talking and _current_clip != &"":
		clip = _current_clip
	elif _body_loop_clip != &"":
		clip = _body_loop_clip
	elif _using_phone and _phone_clip != &"" and not _moving and not _crouching and not _airborne:
		clip = _phone_clip
	_ctl.set_pose(clip)
	_sync_phone_prop()
	if _ctl.is_built():
		_sync_hold()


## The phone model shows in the right hand while the phone pose plays (standing
## still with the phone up; players on every peer through [member Player.net_phone],
## taxi fares): not while moving, seated, ragdolled, armed, smoking or carrying.
## The item in the hand hides meanwhile. Made once per body, then toggled.
func _sync_phone_prop() -> void:
	var on := _using_phone and _phone_clip != &"" and _ctl != null and _ctl.pose_clip() == _phone_clip \
		and not _ragdoll and not _armed and not _smoking and carry_prop() == null
	if on == _phone_prop_on:
		return
	_phone_prop_on = on
	if on and (_phone_prop == null or not is_instance_valid(_phone_prop)):
		_phone_prop = _make_phone_prop()
	if _phone_prop != null and is_instance_valid(_phone_prop):
		_phone_prop.visible = on
		if on:
			# The body may have changed since (a look with the other body).
			_phone_prop.transform = phone_socket() \
				* Transform3D(Basis.from_scale(Vector3.ONE * TP_PHONE_SCALE), Vector3.ZERO)
	if _held_visual != null and is_instance_valid(_held_visual):
		_held_visual.visible = not on and _held_placed != TpHold.CARRY


func _make_phone_prop() -> Node3D:
	_ensure_hand_anchor()
	var socket := get_node_or_null(^"HandSocket") as Node3D
	if socket == null:
		return null
	var prop := TP_PHONE_SCENE.instantiate() as Node3D
	if prop == null:
		return null
	prop.name = "Phone"
	for node: Node in prop.find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	socket.add_child(prop)
	return prop


## The phone model shows in the hand ([method _sync_phone_prop]).
func is_phone_prop_shown() -> bool:
	return _phone_prop_on and _phone_prop != null and is_instance_valid(_phone_prop) and _phone_prop.visible


## Where the phone model sits on `hand.r` for this body.
func phone_socket() -> Transform3D:
	return TP_SOCKET_PHONE_FEMALE if is_female_model(_installed_path) else TP_SOCKET_PHONE


## The phone model on `HandSocket`, or null before the first phone pose.
func phone_prop() -> Node3D:
	return _phone_prop if is_instance_valid(_phone_prop) else null


func _set_goals(gait: float, crouched: bool, airborne: bool) -> void:
	if _ctl == null:
		return
	_ctl.gait_goal = gait
	_ctl.crouch_goal = 1.0 if crouched else 0.0
	_ctl.air_goal = 1.0 if airborne else 0.0


## Speed (m/s) to the gait axis: 0 idle, 1 walk, 2 jog, blended between.
func _gait_for_speed(speed: float, crouched: bool) -> float:
	if speed < idle_below:
		return 0.0
	if crouched:
		return clampf(inverse_lerp(idle_below, idle_below + 0.6, speed), 0.0, 1.0)
	var walk := clampf(inverse_lerp(idle_below, maxf(walk_full_at, idle_below + 0.1), speed), 0.0, 1.0)
	var half := maxf(jog_blend_width, 0.05) * 0.5
	var jog := clampf(inverse_lerp(jog_at_or_above - half, jog_at_or_above + half, speed), 0.0, 1.0)
	return walk + jog


## Moves the rig node so the sit pose's hips sit at this node's origin.
## [param weight] 1 = seated, 0 = standing.
func _place_rig(weight: float) -> void:
	var rig := get_node_or_null(^"Rig") as Node3D
	if rig == null:
		return
	if weight <= 0.0:
		rig.position = Vector3.ZERO
		return
	if not _seat_offset_ready:
		_compute_seat_offset()
	rig.position = _seat_offset * weight


## The sit clip is authored with the model origin at the feet. Read the hip
## bone from its first frame and offset the rig so that point lands on the
## seat, [member sit_hip_lift] above the cushion.
func _compute_seat_offset() -> void:
	_seat_offset_ready = true
	_seat_offset = Vector3.ZERO
	var rig := get_node_or_null(^"Rig") as Node3D
	if rig == null or skeleton == null or anim_player == null or _sit_clip == &"":
		return
	var clip := anim_player.get_animation(_sit_clip)
	var idx := skeleton.find_bone(HIP_BONE)
	if clip == null or idx < 0:
		return
	var hip := skeleton.get_bone_rest(idx).origin
	for i in clip.get_track_count():
		if clip.track_get_type(i) != Animation.TYPE_POSITION_3D:
			continue
		if _track_bone(clip.track_get_path(i)) != HIP_BONE or clip.track_get_key_count(i) == 0:
			continue
		hip = clip.track_get_key_value(i, 0)
		break
	# Bone space -> skeleton space -> rig space (rig's own transform excluded).
	var at := Transform3D(Basis.IDENTITY, hip)
	var parent := skeleton.get_bone_parent(idx)
	while parent >= 0:
		at = skeleton.get_bone_rest(parent) * at
		parent = skeleton.get_bone_parent(parent)
	var chain := Transform3D.IDENTITY
	var node: Node = skeleton
	while node != null and node != rig:
		if node is Node3D:
			chain = (node as Node3D).transform * chain
		node = node.get_parent()
	var hip_here := rig.transform.basis * (chain * at.origin)
	_seat_offset = Vector3(0.0, sit_hip_lift, 0.0) - hip_here


func _resolve_idle_clip() -> void:
	var fallback := _find_clip(IDLE_NAMES)
	if idle_override == &"":
		_idle_clip = fallback
		return
	var found := _ensure_clip(idle_override)
	if found == &"":
		if anim_player != null and not Engine.is_editor_hint():
			push_warning("CharacterVisual: idle_override '%s' missing. Have: %s" % [
				idle_override, ", ".join(anim_player.get_animation_list()),
			])
		_idle_clip = fallback
		return
	_idle_clip = found


func _ensure_clip(want: StringName) -> StringName:
	var found := _find_clip([want])
	if found != &"":
		return found
	if anim_player == null:
		return &""
	# The donor library is a preloaded GLB's: built once per run, not per
	# graft (each rebuild instantiated the whole base character). The editor
	# drops it so a reimported GLB shows its new clips.
	if Engine.is_editor_hint():
		_source_locomotion = null
		_missing_clips.clear()
	elif _missing_clips.has(want):
		return &""
	var src := _locomotion_library()
	if src == null:
		return &""
	var src_name := ""
	var needle := _norm_anim(String(want))
	for anim_name: String in src.get_animation_list():
		if _norm_anim(anim_name) == needle or _norm_anim(anim_name).ends_with(needle):
			src_name = anim_name
			break
	if src_name == "":
		_missing_clips[want] = true
		return &""
	var clip := src.get_animation(src_name)
	if clip == null:
		return &""
	var dest: AnimationLibrary
	if anim_player.has_animation_library(LOCOMOTION_LIB):
		dest = anim_player.get_animation_library(LOCOMOTION_LIB)
	else:
		dest = AnimationLibrary.new()
		anim_player.add_animation_library(LOCOMOTION_LIB, dest)
	if not dest.has_animation(src_name):
		dest.add_animation(src_name, _retarget_clip(clip, is_female_model(_installed_path),
				_is_aim_clip(src_name)))
	return _find_clip([want])


func _ensure_weapon_clips() -> void:
	if _hold_clip == &"":
		_hold_clip = _ensure_clip(&"pistolHold_loop")
	if _shoot_clip == &"":
		_shoot_clip = _ensure_clip(&"pistolShoot_loop")
	if _shotgun_hold_clip == &"":
		_shotgun_hold_clip = _ensure_clip(&"shotgunHold_loop")
	if _shotgun_shoot_clip == &"":
		_shotgun_shoot_clip = _ensure_clip(&"shotgun_Fire")
	# shotgunHold_loop is a still pose. Godot's "remove immutable tracks"
	# can strip those arm keys, so the overlay plays and changes nothing.
	# shotgun_Fire keeps the arm tracks; bake its first frame as the hold.
	if _shotgun_hold_clip != &"" and _shotgun_shoot_clip != &"" \
			and not _clip_writes_bones(_shotgun_hold_clip, ARM_BONES):
		var baked := _bake_pose_from(_shotgun_shoot_clip, SHOTGUN_HOLD_POSE)
		if baked != &"":
			_shotgun_hold_clip = baked


func _clip_writes_bones(clip_name: StringName, bones: PackedStringArray) -> bool:
	if anim_player == null or clip_name == &"" or not anim_player.has_animation(clip_name):
		return false
	var clip := anim_player.get_animation(clip_name)
	if clip == null:
		return false
	var wanted: Dictionary = {}
	for bone: String in bones:
		wanted[bone] = true
	for i in clip.get_track_count():
		if wanted.has(_track_bone(clip.track_get_path(i))):
			return true
	return false


func _bake_pose_from(src_name: StringName, dest_name: String) -> StringName:
	var already := _find_clip([StringName(dest_name)])
	if already != &"":
		return already
	if anim_player == null or not anim_player.has_animation(src_name):
		return &""
	var src := anim_player.get_animation(src_name)
	if src == null:
		return &""
	var baked := Animation.new()
	baked.loop_mode = Animation.LOOP_LINEAR
	baked.length = 0.25
	for i in src.get_track_count():
		var type := src.track_get_type(i)
		var path := src.track_get_path(i)
		var track := baked.add_track(type)
		baked.track_set_path(track, path)
		baked.track_set_interpolation_type(track, src.track_get_interpolation_type(i))
		match type:
			Animation.TYPE_ROTATION_3D:
				baked.rotation_track_insert_key(track, 0.0, src.rotation_track_interpolate(i, 0.0))
			Animation.TYPE_POSITION_3D:
				baked.position_track_insert_key(track, 0.0, src.position_track_interpolate(i, 0.0))
			Animation.TYPE_SCALE_3D:
				baked.scale_track_insert_key(track, 0.0, src.scale_track_interpolate(i, 0.0))
			_:
				if src.track_get_key_count(i) > 0:
					baked.track_insert_key(track, 0.0, src.track_get_key_value(i, 0))
	var dest: AnimationLibrary
	if anim_player.has_animation_library(LOCOMOTION_LIB):
		dest = anim_player.get_animation_library(LOCOMOTION_LIB)
	else:
		dest = AnimationLibrary.new()
		anim_player.add_animation_library(LOCOMOTION_LIB, dest)
	if not dest.has_animation(dest_name):
		dest.add_animation(dest_name, baked)
	return _find_clip([StringName(dest_name)])


func is_talking() -> bool:
	return _talking


## Play talk01 or talk02 once. Pass [param restart] to start a new beat
## while a gesture is already playing (next dialogue line).
func play_talk(restart: bool = false) -> void:
	if _ragdoll or _smoking:
		return
	if _talk_clips.is_empty():
		_resolve_talk_clips()
	if _talk_clips.is_empty():
		if not restart:
			play_idle()
		return
	if _talking and not restart:
		return
	_talking = true
	_crouching = false
	_stop_body_loop()
	_pick_talk_clip()


## Ends the gesture. The pose fades out and locomotion shows through again.
func stop_talk() -> void:
	if not _talking:
		return
	_talking = false
	_talk_left = 0.0
	_current_clip = &""
	_refresh_pose()
	_sync_overlay()


func is_smoking() -> bool:
	return _smoking


func smoke_seconds() -> float:
	if _smoke_clip == &"":
		_smoke_clip = _find_clip(SMOKE_NAMES)
	return _clip_length(_smoke_clip) if _smoke_clip != &"" else 1.96


func idle_cycle_seconds() -> float:
	if _idle_clip == &"":
		_resolve_idle_clip()
	return _clip_length(_idle_clip) if _idle_clip != &"" else 2.4


## Length of the talk clip that just started. Zero when nothing is playing.
func talk_seconds_left() -> float:
	return _talk_left


## Arms-only overlay of `smoke`. Legs / body stay on locomotion.
func set_smoking(on: bool) -> void:
	if on == _smoking:
		if on:
			_refresh_cigarette()
			_sync_overlay()
		return
	_smoking = on
	if on:
		if _talking:
			stop_talk()
		if _smoke_clip == &"":
			_smoke_clip = _find_clip(SMOKE_NAMES)
		_restart_smoke_overlay()
		_refresh_cigarette()
	else:
		_hide_cigarette()
		_sync_overlay()


## Blend from whatever is playing into the fall loop. Call it every frame
## while airborne; the next [method set_locomotion] blends back out.
func play_fall() -> void:
	if _ragdoll:
		return
	if _talking:
		stop_talk()
	_stop_body_loop()
	_crouching = false
	_moving = true
	_airborne = true
	if _ctl != null:
		_ctl.crouch_goal = 0.0
		_ctl.air_goal = 1.0
	_refresh_pose()
	_sync_overlay()


## Speed in m/s. 0 is idle, about walk_full_at is walk, jog_at_or_above and up
## is jog, and everything between blends. Crouched uses crouchIdle / crouchWalk.
## Nothing switches clips: this only moves the goals the graph eases toward.
func set_locomotion(speed: float, crouched: bool = false) -> void:
	if _ragdoll:
		return
	# NPCs call this every tick: with the same pose inputs as last time only
	# the gait goal moves. Every other pose input (seat, phone, talk, arms,
	# smoke, carry) has a setter that syncs the pose itself.
	if not _talking and _body_loop_clip == &"" and not _airborne and _ctl != null:
		var stamp := int(_ctl.is_built()) | int(_carry_prop != null and is_instance_valid(_carry_prop)) << 1
		if stamp == _loco_stamp and _ctl.get_instance_id() == _loco_ctl \
				and crouched == _crouching and (speed >= idle_below) == _moving:
			_set_goals(_gait_for_speed(speed, crouched), crouched, false)
			return
		_loco_stamp = stamp
		_loco_ctl = _ctl.get_instance_id()
	else:
		_loco_stamp = -1
	if _talking:
		stop_talk()
	_stop_body_loop()
	_crouching = crouched
	_moving = speed >= idle_below
	_airborne = false
	_set_goals(_gait_for_speed(speed, crouched), crouched, false)
	_refresh_pose()
	_sync_overlay()


func _process(delta: float) -> void:
	if _ragdoll or Engine.is_editor_hint():
		return
	_tick_hold_use(delta)
	if _carry_set:
		_update_carry_seat()
	if _talking:
		_talk_left -= delta
		if _talk_left <= 0.0:
			stop_talk()
	if _ctl == null:
		return
	_tick_skate(delta)
	if anim_step <= 0.0:
		if _tuning_live:
			_push_tuning()
		_ctl.update(delta)
		return
	_anim_wait += delta
	if _anim_wait < anim_step:
		return
	var step := _anim_wait
	_anim_wait = 0.0
	if _tuning_live:
		_push_tuning()
	_ctl.update(step)
	if anim_tree != null and anim_tree.active:
		anim_tree.advance(step)


## Manual callback mode while [member anim_step] throttles the rig, so the
## tree only advances from [method _process].
func _sync_anim_mode() -> void:
	if anim_tree == null:
		return
	var mode := AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL if anim_step > 0.0 \
		else AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	if anim_tree.callback_mode_process != mode:
		anim_tree.callback_mode_process = mode
		# Step on the next frame, so a fresh rig never sits in its rest pose.
		_anim_wait = anim_step


## Copies the inspector values into the graph so edits apply live. The graph
## gets them when it is built; only a run from the editor (remote inspector
## edits) copies them again every frame ([member _tuning_live]).
func _push_tuning() -> void:
	_ctl.gait_seconds = gait_blend_seconds
	_ctl.stance_seconds = blend_seconds
	_ctl.air_seconds = air_blend_seconds
	_ctl.pose_seconds = pose_blend_seconds
	_ctl.overlay_seconds = overlay_blend_seconds
	_ctl.idle_speed = idle_anim_speed
	_ctl.walk_speed = walk_anim_speed
	_ctl.jog_speed = jog_anim_speed
	_ctl.crouch_idle_speed = crouch_idle_anim_speed
	_ctl.crouch_walk_speed = crouch_walk_anim_speed
	_ctl.fall_speed = fall_anim_speed


func _pick_talk_clip() -> void:
	if _talk_clips.is_empty():
		stop_talk()
		return
	var clip := _talk_clips[randi() % _talk_clips.size()]
	if _talk_clips.size() > 1:
		var guard := 0
		while clip == _current_clip and guard < 6:
			clip = _talk_clips[randi() % _talk_clips.size()]
			guard += 1
	_current_clip = clip
	_talk_left = _clip_length(clip)
	_refresh_pose()


func _clip_length(clip: StringName) -> float:
	if anim_player == null or not anim_player.has_animation(clip):
		return 2.4
	var anim := anim_player.get_animation(clip)
	if anim == null or anim.length < 0.2:
		return 2.4
	return anim.length / maxf(idle_anim_speed, 0.05)


func _resolve_talk_clips() -> void:
	_talk_clips.clear()
	if anim_player == null:
		return
	var seen: Dictionary = {}
	for name: StringName in TALK_NAMES:
		var found := _find_clip([name])
		if found == &"":
			continue
		var key := _norm_anim(String(found).get_file())
		if seen.has(key):
			continue
		seen[key] = true
		_talk_clips.append(found)
	for anim: String in anim_player.get_animation_list():
		var key := _norm_anim(String(anim).get_file())
		if not (key.contains("talk01") or key.contains("talk02")):
			continue
		if seen.has(key):
			continue
		seen[key] = true
		_talk_clips.append(StringName(anim))


## Weapon / smoke overlay goals. The head and arm layers fade in and out, so
## drawing a gun, crouching with one out, or lighting up all blend.
func _sync_overlay() -> void:
	if _ctl == null or not _ctl.is_built():
		return
	var hold := _active_hold_clip()
	var shoot := _active_shoot_clip()
	var clip := shoot if _firing and shoot != &"" else hold
	if _smoking and _smoke_clip != &"":
		clip = _smoke_clip
	_ctl.set_upper_clip(clip)
	var armed := _armed and hold != &""
	_ctl.arms_goal = 1.0 if _smoking or armed else 0.0
	# Crouch already folds the upper body. Keep pistol hold off head so the
	# hips stay planted; arms still take the gun pose. Standing leaves body
	# on walk / run and only overlays head + arms.
	_ctl.torso_goal = 0.0 if _smoking else (1.0 if armed and not _crouching else 0.0)
	_sync_phone_prop()
	_sync_hold()


## Assigning the same clip again does not rewind it. Bump to hold for one
## tick so every shot replays shotgun_Fire / pistolShoot from the start.
func _restart_weapon_fire() -> void:
	if _ctl == null or not _ctl.is_built():
		return
	var shoot := _active_shoot_clip()
	var hold := _active_hold_clip()
	var bump := hold if hold != &"" and hold != shoot else _idle_clip
	_ctl.restart_upper(bump, shoot)
	_sync_overlay()


func _restart_smoke_overlay() -> void:
	if _ctl == null or not _ctl.is_built() or _smoke_clip == &"":
		_sync_overlay()
		return
	_ctl.restart_upper(_idle_clip, _smoke_clip, false)
	_sync_overlay()


func _active_hold_clip() -> StringName:
	if _shotgun:
		if _shotgun_hold_clip == &"":
			_ensure_weapon_clips()
		if _shotgun_hold_clip != &"":
			return _shotgun_hold_clip
	return _hold_clip


func _active_shoot_clip() -> StringName:
	if _shotgun:
		if _shotgun_shoot_clip == &"":
			_ensure_weapon_clips()
		if _shotgun_shoot_clip != &"":
			return _shotgun_shoot_clip
	return _shoot_clip


func _find_clip(names: Array[StringName]) -> StringName:
	if anim_player == null:
		return &""
	for clip_name: StringName in names:
		if anim_player.has_animation(clip_name):
			return clip_name
		for lib_name: StringName in anim_player.get_animation_library_list():
			var prefixed := StringName("%s/%s" % [lib_name, clip_name]) \
				if lib_name != &"" else clip_name
			if anim_player.has_animation(prefixed):
				return prefixed
	var needles: Array[String] = []
	for clip_name: StringName in names:
		needles.append(_norm_anim(String(clip_name)))
	for anim: String in anim_player.get_animation_list():
		var key := _norm_anim(String(anim).get_file())
		for needle: String in needles:
			# crouchIdle ends with "idle"; crouchWalk ends with "walk".
			if key.contains("crouch") != needle.contains("crouch"):
				continue
			if key == needle or key.ends_with(needle):
				return StringName(anim)
			if needle.length() >= 8 and key.contains(needle):
				return StringName(anim)
	return &""


func _norm_anim(name: String) -> String:
	return name.to_lower().replace("_", "").replace(" ", "").replace("-", "")


func _ensure_shared_clips() -> void:
	if skeleton == null:
		return
	if anim_player == null:
		anim_player = AnimationPlayer.new()
		anim_player.name = "AnimationPlayer"
		skeleton.get_parent().add_child(anim_player)
	var src := _locomotion_library()
	if src != null:
		# Retargeting duplicates every base clip and rewrites its tracks
		# (~2 ms per character). The result only depends on the model, so
		# every instance of the same GLB shares one grafted library.
		var grafted: AnimationLibrary = _grafted_cache.get(_installed_path)
		if grafted == null:
			grafted = AnimationLibrary.new()
			if not _installed_path.is_empty():
				_grafted_cache[_installed_path] = grafted
		var female := is_female_model(_installed_path)
		for anim_name in src.get_animation_list():
			if grafted.has_animation(anim_name) or _player_has_clip(StringName(anim_name)):
				continue
			var clip := src.get_animation(anim_name)
			if clip == null:
				continue
			grafted.add_animation(anim_name, _retarget_clip(clip, female, _is_aim_clip(anim_name)))
		if not grafted.get_animation_list().is_empty():
			if anim_player.has_animation_library(LOCOMOTION_LIB):
				var existing := anim_player.get_animation_library(LOCOMOTION_LIB)
				for extra: String in grafted.get_animation_list():
					if not existing.has_animation(extra):
						existing.add_animation(extra, grafted.get_animation(extra))
			else:
				anim_player.add_animation_library(LOCOMOTION_LIB, grafted)
	if skate_rig:
		_ensure_skate_clips()
	_ensure_tp_hold_clips()
	_resolve_clips()
	_ensure_weapon_clips()


# --------------------------------------------------------------------------
# Skate (players: [member skate_rig])
# --------------------------------------------------------------------------

## On the board in skate state [param state] (a [constant SKATE_CLIPS] key), or
## off with &"". [param speed] is the board's forward speed in m/s (the push
## loop follows it), [param lean] the steer from -1 (left) to 1 (right). Every
## peer calls it with the same replicated values; the graph blends the rest.
##
## `charge` (the jump key held) plays the jump clip's knee bend slowly and
## holds the deepest crouch; `jump` after it plays on from there into the pop.
func set_skate(state: StringName, speed: float = 0.0, lean: float = 0.0) -> void:
	if state != &"" and state != &"charge" and not SKATE_CLIPS.has(state):
		state = &"idle"
	_skate_speed = speed
	_skate_lean_goal = clampf(lean, -1.0, 1.0) if state != &"" else 0.0
	if _ctl != null and _ctl.has_skate():
		_ctl.skate_goal = 1.0 if state != &"" else 0.0
		if state != &"":
			var shown: StringName = &"jump" if state == &"charge" else state
			if not _ctl.has_skate_state(shown):
				# A trick without its clip: the nearest pose the rig has.
				shown = &"air" if state == &"flip" else &"idle"
			_ctl.skate_state = shown
	if state == _skate_state:
		return
	if state == &"charge":
		_skate_charge_t = 0.0
	_skate_flip_t = 0.0 if state == &"flip" else -1.0
	_skate_state = state
	if state != &"":
		if _talking:
			stop_talk()
		_stop_body_loop()
	_ensure_skate_board()
	if hand_anchor != null and is_instance_valid(hand_anchor):
		# The board leaves the hand for the feet.
		hand_anchor.visible = state == &""
	_lift_rig()


## The board under the feet ([param stats]: its scene, deck height, wheels and
## lean). Every peer passes the board in the rider's hand before
## [method set_skate]; a different scene swaps the board node.
func set_skate_board(stats: SkateBoardStats) -> void:
	if stats == null:
		stats = SkateBoardStats.street()
	if stats == _skate_stats:
		return
	var swap := _board_scene(stats) != _board_scene(_skate_stats)
	_skate_stats = stats
	if swap and skate_board() != null:
		var old := _skate_board
		old.get_parent().remove_child(old)
		old.queue_free()
		_skate_board = null
		_ensure_skate_board()
	_lift_rig()


func skate_board_stats() -> SkateBoardStats:
	return _skate_stats


static func _board_scene(stats: SkateBoardStats) -> PackedScene:
	if stats.board_scene != null:
		return stats.board_scene
	if _street_board == null and ResourceLoader.exists(SKATE_BOARD_SCENE):
		_street_board = load(SKATE_BOARD_SCENE) as PackedScene
	return _street_board


## On the board the rig stands on its deck (higher or lower than the street
## deck the clips were made on); off it, back on the ground. The seat moves
## the rig on its own ([method _place_rig]).
func _lift_rig() -> void:
	if _seated:
		return
	var rig := get_node_or_null(^"Rig") as Node3D
	if rig != null:
		var lift := _skate_stats.deck_lift() if _skate_state != &"" else 0.0
		rig.position = Basis(_skate_tilt) * Vector3(0.0, lift, 0.0)


func skate_state() -> StringName:
	return _skate_state


## Seconds into Skate_Jump a jump key held for [param held] seconds bends the
## knees to (the controller pops the board that much sooner on release).
static func skate_charge_pose(held: float) -> float:
	return SKATE_CHARGE_POSE * clampf(held / SKATE_CHARGE_SECONDS, 0.0, 1.0)


## World up of the street under the board ([constant Vector3.UP] in the air):
## the rig and the board ease over to it.
func set_skate_ground(normal: Vector3) -> void:
	_skate_ground = normal.normalized() if normal.length_squared() > 0.01 else Vector3.UP


## How far the soles are off the deck right now (m; the board follows the
## feet, so this stays near 0, in the air too).
func skate_feet_gap() -> float:
	return _skate_gap


## The rig's tilt toward the street's slope (rad from upright).
func skate_tilt_angle() -> float:
	return _skate_tilt.get_angle()


## The graph has a skate layer (a player rig with the skate clips).
func has_skate() -> bool:
	return _ctl != null and _ctl.has_skate()


## The state the skate machine is in right now (it lags [method skate_state]
## by its cross-fades and waits for one-shot clips to end).
func skate_anim_state() -> StringName:
	return _ctl.skate_current() if _ctl != null else &""


## The pushing foot is on the street ([constant SKATE_PUSH_CONTACT_END]).
## The board only gains speed from a push while this holds.
func skate_push_contact() -> bool:
	if _ctl == null or _skate_state != &"push" or _ctl.skate_current() != &"push":
		return false
	return _ctl.skate_position() < SKATE_PUSH_CONTACT_END


## Playback speed the push loop gets this frame.
func skate_push_scale() -> float:
	return _ctl.skate_push_scale if _ctl != null else 1.0


func skate_board() -> Node3D:
	return _skate_board if _skate_board != null and is_instance_valid(_skate_board) else null


func _tick_skate(delta: float) -> void:
	if _skate_state == &"" and _skate_lean == 0.0 and _skate_tilt.is_equal_approx(Quaternion.IDENTITY):
		return
	_skate_lean = lerpf(_skate_lean, _skate_lean_goal, 1.0 - exp(-SKATE_LEAN_RATE * delta))
	if _skate_lean_goal == 0.0 and absf(_skate_lean) < 0.002:
		_skate_lean = 0.0
	# The rig stands square to the street: the slope's normal in this body's
	# frame (the body turns with the board's heading). Upright in the air.
	var goal := Quaternion.IDENTITY
	if _skate_state != &"" and is_inside_tree():
		var up := (global_basis.inverse() * _skate_ground).normalized()
		if up.dot(Vector3.UP) < 0.9999:
			goal = Quaternion(Vector3.UP, up)
	var rate := SKATE_TILT_RATE if _skate_state != &"" and _skate_ground != Vector3.UP else SKATE_UPRIGHT_RATE
	_skate_tilt = _skate_tilt.slerp(goal, 1.0 - exp(-rate * delta)).normalized()
	if _skate_state == &"" and _skate_tilt.get_angle() < 0.003:
		_skate_tilt = Quaternion.IDENTITY
	if _skate_flip_t >= 0.0:
		_skate_flip_t += delta
	var rig := get_node_or_null(^"Rig") as Node3D
	if rig != null:
		rig.basis = Basis(_skate_tilt) * Basis(Vector3.UP, RIG_YAW) \
			* Basis(Vector3.BACK, _skate_lean * SKATE_ROLL * _skate_stats.lean)
		_lift_rig()
	if _ctl.has_skate():
		var scale := SKATE_RECOVER_SCALE
		if skate_push_contact():
			scale = clampf(absf(_skate_speed) / SKATE_PUSH_FOOT_SPEED,
				SKATE_PUSH_SCALE_MIN, SKATE_PUSH_SCALE_MAX)
		_ctl.skate_push_scale = scale
		if _skate_state == &"charge":
			_skate_charge_t += delta
			_ctl.skate_hold = skate_charge_pose(_skate_charge_t)
		else:
			_ctl.skate_hold = -1.0


## Off the board at once (ragdoll): no lean, no board.
func _drop_skate() -> void:
	set_skate(&"")
	_skate_lean = 0.0
	_skate_tilt = Quaternion.IDENTITY
	_skate_ground = Vector3.UP
	_skate_flip_t = -1.0
	var rig := get_node_or_null(^"Rig") as Node3D
	if rig != null:
		rig.basis = Basis(Vector3.UP, RIG_YAW)
	_lift_rig()
	if _ctl != null and _ctl.has_skate():
		_ctl.skate_goal = 0.0
		_ctl.skate_hold = -1.0


## The body bone turns into the carve and the legs turn back, so the feet stay
## on the deck (the rig has one torso bone, which also carries the hips).
func _apply_skate_twist(skel: Skeleton3D) -> void:
	var body := skel.find_bone(HIP_BONE)
	if body < 0:
		return
	var twist := Quaternion(Vector3.UP, -_skate_lean * SKATE_TWIST * _skate_stats.lean)
	var before := skel.get_bone_pose_rotation(body)
	skel.set_bone_pose_rotation(body, twist * before)
	# Legs keep their skeleton-space turn: L' = B^-1 T^-1 B L.
	var undo := before.inverse() * twist.inverse() * before
	for leg: String in ["upperleg.l", "upperleg.r"]:
		var idx := skel.find_bone(leg)
		if idx >= 0 and skel.get_bone_parent(idx) == body:
			skel.set_bone_pose_rotation(idx, undo * skel.get_bone_pose_rotation(idx))


## The board under the feet, after the pose is final. The clips' own board
## tracks are dropped: they were keyed for the base rig alone, and the export
## baked a stale pose 17 cm up and tilted into Skate_Idle / Skate_Push, so the
## deck hung at the shins on the street and a pose whose feet sit elsewhere
## (another body, the air tuck) left the soles off the deck.
##
## Rig space: the deck pitches along the line from the right ankle to the left
## (both feet stay on it through the charge, the pop, the air and the landing;
## pushing, the right foot is on the street and the deck stays level), and
## off the street its plane passes [member _skate_ankle] under the left ankle.
## Standing on the street the wheels touch it and that height is remeasured
## for this rig. No wheel dips under the street: the rig stands
## [method SkateBoardStats.deck_lift] over it ([method _lift_rig]), so the
## street is that far under the rig's origin.
##
## In a kickflip the board leaves the feet and follows the clip's board track
## until the catch ([method _flip_board_at]).
func _place_skate_board(skel: Skeleton3D) -> void:
	var board := skate_board()
	if board == null or not board.visible:
		return
	var rig := board.get_parent() as Node3D
	var foot_l := skel.find_bone("foot.l")
	var foot_r := skel.find_bone("foot.r")
	if rig == null or foot_l < 0 or foot_r < 0:
		return
	var to_rig := rig.global_transform.affine_inverse() * skel.global_transform
	var fl := to_rig * skel.get_bone_global_pose(foot_l).origin
	var fr := to_rig * skel.get_bone_global_pose(foot_r).origin
	var rolling := _skate_state == &"idle" or _skate_state == &"push"
	var both := _skate_state != &"push"
	var line := fl - fr
	if line.z < 0.0:
		line = -line
	var pitch := atan2(-line.y, maxf(line.z, 0.05)) if both else 0.0
	var dt := get_process_delta_time()
	_skate_board_pitch = lerpf(_skate_board_pitch, pitch, 1.0 - exp(-SKATE_PITCH_RATE * dt)) \
		if dt > 0.0 else pitch
	var basis := Basis(Vector3.RIGHT, _skate_board_pitch)
	var n := basis.y
	var lift := _skate_stats.deck_lift()
	var street := -lift
	var ankle := _skate_ankle + lift
	var y := street
	if rolling:
		if _skate_state == &"idle" and absf(fl.y - street - ankle) < 0.05:
			_skate_ankle = lerpf(_skate_ankle, fl.y - street - lift, 0.1)
			ankle = _skate_ankle + lift
	else:
		y = fl.y - (ankle - n.x * fl.x - n.z * fl.z) / n.y
	y = maxf(y, street + _skate_stats.wheel_z * absf(sin(_skate_board_pitch)))
	var origin := Vector3(0.0, y, 0.0)
	var placed := Transform3D(basis, origin)
	var flip_w := _flip_weight(_skate_flip_t) if _skate_state == &"flip" else 0.0
	if flip_w > 0.0:
		placed = placed.interpolate_with(_flip_board_at(_skate_flip_t, placed, lift), flip_w)
	board.transform = placed
	if flip_w > 0.0:
		_skate_gap = 0.0
		return
	var gap_l := absf(n.dot(fl - origin) - ankle)
	var gap_r := absf(n.dot(fr - origin) - ankle) if both else 0.0
	_skate_gap = maxf(gap_l, gap_r)


## How much of the kickflip's own board path shows [param t] seconds in: none
## at the pop, all of it while the board turns, none again once it is caught.
static func _flip_weight(t: float) -> float:
	if t < 0.0 or t >= SKATE_FLIP_CATCH + SKATE_FLIP_IN:
		return 0.0
	if t < SKATE_FLIP_OUT:
		return smoothstep(0.0, SKATE_FLIP_OUT, t)
	return 1.0 - smoothstep(SKATE_FLIP_CATCH, SKATE_FLIP_CATCH + SKATE_FLIP_IN, t)


## The board [param t] seconds into the kickflip, rig space: the clip's board
## track (keyed on the street deck, so [param lift] lower for a taller one).
## Without the track, [param feet] (where the feet would hold it) rolled once
## about its long axis.
func _flip_board_at(t: float, feet: Transform3D, lift: float) -> Transform3D:
	_skate_library()
	if _flip_board != null and _flip_board_rot >= 0:
		var at := clampf(t, 0.0, _flip_board.length)
		var origin := _flip_board.position_track_interpolate(_flip_board_pos, at) \
			if _flip_board_pos >= 0 else feet.origin + Vector3(0.0, lift, 0.0)
		origin.y -= lift
		return Transform3D(Basis(_flip_board.rotation_track_interpolate(_flip_board_rot, at)), origin)
	var roll := -TAU * smoothstep(SKATE_FLIP_OUT, SKATE_FLIP_CATCH, t)
	var pivot := feet * Vector3(0.0, SKATE_FLIP_AXIS_UP, 0.0)
	var basis := feet.basis * Basis(Vector3.BACK, roll)
	return Transform3D(basis, pivot - basis * Vector3(0.0, SKATE_FLIP_AXIS_UP, 0.0))


## Seconds into the kickflip shown now, -1 when not flipping (tests).
func skate_flip_time() -> float:
	return _skate_flip_t if _skate_state == &"flip" else -1.0


## Players ([member skate_rig]): the skate clips retargeted to this rig in the
## `skate` library, shared by every body of the same model.
func _ensure_skate_clips() -> void:
	if anim_player == null or anim_player.has_animation_library(SKATE_LIB):
		return
	var src := _skate_library()
	if src == null:
		return
	var lib: AnimationLibrary = _skate_cache.get(_installed_path)
	if lib == null:
		lib = AnimationLibrary.new()
		var female := is_female_model(_installed_path)
		for anim_name: StringName in src.get_animation_list():
			lib.add_animation(anim_name, _retarget_clip(src.get_animation(anim_name), female))
		if not _installed_path.is_empty():
			_skate_cache[_installed_path] = lib
	anim_player.add_animation_library(SKATE_LIB, lib)


static func _skate_library() -> AnimationLibrary:
	if _source_skate != null:
		return _source_skate
	if not ResourceLoader.exists(SKATE_ANIMS):
		return null
	var lib := AnimationLibrary.new()
	for file: String in [SKATE_ANIMS, SKATE_TRICKS]:
		if not ResourceLoader.exists(file):
			continue
		var packed := load(file) as PackedScene
		if packed == null:
			continue
		var donor := packed.instantiate()
		var src := donor.find_child("AnimationPlayer", true, false) as AnimationPlayer
		if src != null:
			for state: StringName in SKATE_CLIPS:
				var clip_name: StringName = SKATE_CLIPS[state][0]
				if lib.has_animation(clip_name) or not src.has_animation(clip_name):
					continue
				var clip := src.get_animation(clip_name).duplicate() as Animation
				if state == &"flip":
					_keep_flip_board(clip)
				# Bones only: the board follows the feet ([method _place_skate_board]).
				for t in range(clip.get_track_count() - 1, -1, -1):
					if clip.track_get_path(t).get_subname_count() < 1:
						clip.remove_track(t)
				clip.loop_mode = Animation.LOOP_LINEAR if bool(SKATE_CLIPS[state][1]) else Animation.LOOP_NONE
				lib.add_animation(clip_name, clip)
		donor.free()
	_source_skate = lib
	return lib


## The kickflip's board tracks (node `Skateboard`, no bone), kept whole before
## [method _skate_library] strips them from the clip the rigs play.
static func _keep_flip_board(clip: Animation) -> void:
	var kept := clip.duplicate() as Animation
	_flip_board_pos = -1
	_flip_board_rot = -1
	for t in kept.get_track_count():
		var path := kept.track_get_path(t)
		if path.get_subname_count() > 0 or path.get_name_count() < 1 \
				or path.get_name(path.get_name_count() - 1) != SKATE_BOARD_NODE:
			continue
		match kept.track_get_type(t):
			Animation.TYPE_POSITION_3D:
				_flip_board_pos = t
			Animation.TYPE_ROTATION_3D:
				_flip_board_rot = t
	_flip_board = kept if _flip_board_rot >= 0 else null


## The board the skate clips move, under the rig root (their `Skateboard`
## track). Hidden off the board.
func _ensure_skate_board() -> void:
	if not skate_rig:
		return
	var rig := get_node_or_null(^"Rig") as Node3D
	if rig == null:
		return
	var board := rig.get_node_or_null(NodePath(String(SKATE_BOARD_NODE))) as Node3D
	if board == null:
		var packed := _board_scene(_skate_stats)
		if packed == null:
			return
		board = packed.instantiate() as Node3D
		board.name = SKATE_BOARD_NODE
		rig.add_child(board)
	board.visible = _skate_state != &""
	_skate_board = board


func _player_has_clip(clip_name: StringName) -> bool:
	if anim_player == null:
		return false
	if anim_player.has_animation(clip_name):
		return true
	return anim_player.has_animation(StringName("%s/%s" % [LOCOMOTION_LIB, clip_name]))


func _build_anim_tree() -> void:
	_resolve_idle_clip()
	# Before the graph caches its tracks, so the skate clips find the board.
	_ensure_skate_board()
	anim_tree = get_node_or_null(^"AnimTree") as AnimationTree
	if anim_tree == null:
		anim_tree = AnimationTree.new()
		anim_tree.name = "AnimTree"
		add_child(anim_tree)
	_sync_anim_mode()
	_ctl = null
	if anim_player == null or _idle_clip == &"":
		anim_tree.active = false
		return
	_ensure_weapon_clips()
	if _hold_clip == &"":
		push_warning("CharacterVisual: no pistol hold clip on %s. Have: %s" % [
			anim_player.get_path(), ", ".join(anim_player.get_animation_list()),
		])
	# Same graph for every rig; only the clip names differ per model.
	var ctl := AnimGraph.new()
	var clips := {
		&"idle": _idle_clip,
		&"walk": _walk_clip,
		&"jog": _jog_clip,
		&"crouch_idle": _crouch_idle_clip,
		&"crouch_walk": _crouch_walk_clip,
		&"fall": _fall_clip,
		&"hold": _hold_clip,
		&"shoot": _shoot_clip,
		&"shotgun_hold": _shotgun_hold_clip,
		&"shotgun_shoot": _shotgun_shoot_clip,
	}
	if skate_rig and anim_player.has_animation_library(SKATE_LIB):
		for state: StringName in SKATE_CLIPS:
			clips[StringName("skate_%s" % state)] = StringName("%s/%s" % [SKATE_LIB, SKATE_CLIPS[state][0]])
	if not _tp_clips.is_empty():
		clips[&"tp_holds"] = _tp_clips.values()
	if not ctl.build(anim_tree, anim_player, skeleton, clips, TORSO_BONES, ARM_BONES,
			[HOLD_R_BONES, HOLD_L_BONES, HOLD_HEAD_BONES]):
		anim_tree.active = false
		return
	_ctl = ctl
	_push_tuning()
	if _skate_state != &"" and _ctl.has_skate():
		_ctl.skate_state = _skate_state
		_ctl.skate_goal = 1.0
	# A rig swap frees the old Rig node, so re-apply the seat offset to the new one.
	_seat_offset_ready = false
	# A new graph starts its hold layers empty; seat the model again.
	_held_placed = -1
	_place_rig(1.0 if _seated else 0.0)
	if not is_nan(_car_floor):
		# The car seat's legs run in the aim modifier, which went with the old skeleton.
		set_car_seat(_car_floor)
	_refresh_pose()
	_sync_overlay()


func _track_bone(path: NodePath) -> String:
	if path.get_subname_count() > 0:
		return String(path.get_subname(0))
	if path.get_name_count() > 0:
		return String(path.get_name(path.get_name_count() - 1))
	return ""


static func _locomotion_library() -> AnimationLibrary:
	if _source_locomotion != null:
		return _source_locomotion
	var lib := AnimationLibrary.new()
	var donor := MODEL_SCENE.instantiate() as Node3D
	var donor_skel := donor.find_child("Skeleton3D", true, false) as Skeleton3D
	if donor_skel != null:
		for b in donor_skel.get_bone_count():
			_source_rests[donor_skel.get_bone_name(b)] = donor_skel.get_bone_rest(b)
	var src := donor.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if src != null:
		for lib_name in src.get_animation_library_list():
			var source_lib := src.get_animation_library(lib_name)
			if source_lib == null:
				continue
			for anim_name in source_lib.get_animation_list():
				var clip := source_lib.get_animation(anim_name)
				if clip != null and not lib.has_animation(anim_name):
					lib.add_animation(anim_name, clip)
	donor.free()
	_source_locomotion = lib
	return lib


## Gun holds and shots: both hands meet on the weapon, so a rig with other
## arm rests copies the donor's arm rotations as they are ([method _fit_track_to_rest]).
func _is_aim_clip(clip_name: String) -> bool:
	var n := _norm_anim(clip_name)
	return n.begins_with("pistol") or n.begins_with("shotgun")


## [param female]: refit the tracks to this rig's rests. Male rigs keep the
## donor's tracks untouched (the default armature).
func _retarget_clip(src: Animation, female: bool, aim: bool = false) -> Animation:
	var clip := src.duplicate() as Animation
	if skeleton == null or anim_player == null or clip == null:
		return clip
	var root := anim_player.get_node_or_null(anim_player.root_node)
	if root == null:
		root = anim_player.get_parent()
	if root == null:
		return clip
	var skel_rel := String(root.get_path_to(skeleton))
	for i in clip.get_track_count():
		var path := clip.track_get_path(i)
		if path.get_subname_count() < 1:
			continue
		var bone := String(path.get_subname(0))
		var idx := skeleton.find_bone(bone)
		if idx < 0:
			continue
		clip.track_set_path(i, NodePath("%s:%s" % [skel_rel, bone]))
		if female:
			_fit_track_to_rest(clip, i, bone, skeleton.get_bone_rest(idx), aim)
	return clip


## A donor clip on a female body ([constant FEMALE_MODELS]) whose bone rest
## differs from the donor's (shorter, rolled arms): positions keep their offset
## from the rest and rotations their turn away from it, the same retarget
## AsianGirl's own clips got in Blender (hands clear her hips at idle, walk,
## sit, phone). [param aim] clips keep the donor's rotations instead, so the
## bones point where the donor's do and both hands still meet on the gun.
## Never called for male rigs: many male GLBs carry their own arm rests, and
## refitting to them pushed the hands forward and in front of the thighs.
static func _fit_track_to_rest(clip: Animation, track: int, bone: String, rest: Transform3D,
		aim: bool = false) -> void:
	if not _source_rests.has(bone) or clip.track_is_compressed(track):
		return
	var src: Transform3D = _source_rests[bone]
	match clip.track_get_type(track):
		Animation.TYPE_POSITION_3D:
			var shift := rest.origin - src.origin
			if shift.length_squared() < 1e-10:
				return
			for k in clip.track_get_key_count(track):
				clip.track_set_key_value(track, k, (clip.track_get_key_value(track, k) as Vector3) + shift)
		Animation.TYPE_ROTATION_3D:
			var turn := rest.basis.get_rotation_quaternion() * src.basis.get_rotation_quaternion().inverse()
			if aim or turn.angle_to(Quaternion.IDENTITY) < 1e-4:
				return
			for k in clip.track_get_key_count(track):
				var q := clip.track_get_key_value(track, k) as Quaternion
				clip.track_set_key_value(track, k, (turn * q).normalized())


func _ensure_aim_modifier() -> void:
	if skeleton == null or Engine.is_editor_hint():
		return
	if _aim_modifier != null and is_instance_valid(_aim_modifier) \
			and _aim_modifier.get_parent() == skeleton:
		return
	if _aim_modifier != null and is_instance_valid(_aim_modifier):
		_aim_modifier.queue_free()
	var modifier := preload("res://scripts/characters/aim_offset_modifier.gd").new() as SkeletonModifier3D
	modifier.name = "AimOffset"
	modifier.set("host", self)
	skeleton.add_child(modifier)
	_aim_modifier = modifier


func _add_bone_look(skel: Skeleton3D, bone_name: String, pitch: float, yaw: float) -> void:
	if is_zero_approx(pitch) and is_zero_approx(yaw):
		return
	var idx := skel.find_bone(bone_name)
	if idx < 0:
		return
	var extra := Quaternion.from_euler(Vector3(pitch * pitch_sign, yaw * yaw_sign, 0.0))
	skel.set_bone_pose_rotation(idx, skel.get_bone_pose_rotation(idx) * extra)


func _reset_aim_visual() -> void:
	_aim_ready = false
	_look_pitch = 0.0
	_look_yaw = 0.0
	_body_yaw = 0.0
	rotation.y = 0.0


## One entry per worn piece: { "slot": StringName, "scene": PackedScene,
## "bone": StringName, "tint": Color, "grey": bool } ("grey": see
## [method finish_worn_materials]). Rebuilt after a rig swap.
func set_worn_pieces(pieces: Array) -> void:
	_worn_pieces = pieces.duplicate()
	if is_node_ready():
		_rebuild_worn()


func _rebuild_worn() -> void:
	_clear_worn()
	if skeleton == null:
		return
	for piece: Dictionary in _worn_pieces:
		var scene: PackedScene = piece.get("scene")
		if scene == null:
			continue
		_mount_worn(
			StringName(piece.get("slot", &"")),
			scene,
			StringName(piece.get("bone", &"")),
			piece.get("tint", Color.WHITE),
			bool(piece.get("grey", false)))
	_apply_tuck()


## Base outfit parts under worn clothes tuck in (bodies with tuck data only).
func _apply_tuck() -> void:
	if mesh != null and is_customizable():
		CharacterLook.write_tuck(mesh, _worn_pieces)


func _clear_worn() -> void:
	for key: Variant in _worn_nodes.keys():
		# A rig swap frees the old skeleton with its pieces on it.
		var held: Variant = _worn_nodes[key]
		if not is_instance_valid(held):
			continue
		var node := held as Node
		if node != null:
			# Detach now, free at the end of the frame: freeing a piece mounted
			# earlier this frame (a try-on swap) errors in the renderer.
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			_drop_worn_materials(node)
			node.queue_free()
	_worn_nodes.clear()


## Let go of the piece's materials before it is freed, so the renderer never
## looks one up after it is gone (the tinted copies are shared and cached,
## see [method finish_worn_materials]).
static func _drop_worn_materials(node: Node) -> void:
	var meshes: Array[Node] = [node]
	meshes.append_array(node.find_children("*", "MeshInstance3D", true, false))
	for entry: Node in meshes:
		var mesh_inst := entry as MeshInstance3D
		if mesh_inst == null or mesh_inst.mesh == null:
			continue
		for i in mesh_inst.get_surface_override_material_count():
			mesh_inst.set_surface_override_material(i, null)


func _mount_worn(slot: StringName, scene: PackedScene, bone: StringName,
		tint: Color = Color.WHITE, grey: bool = false) -> void:
	if scene == null or skeleton == null:
		return
	# This body's own cut of the piece (her shoes and gloves), already on her rests.
	var own := CharacterLook.body_worn_scene(scene, _installed_path)
	if own != null:
		scene = own
	var root := scene.instantiate() as Node3D
	if root == null:
		return
	var skinned := _skinned_mesh(root)
	if skinned != null and _skin_matches(skinned):
		_mount_skinned(slot, root, skinned, own == null)
		finish_worn_materials(skinned, tint, grey)
		return
	if bone == &"":
		root.free()
		return
	var idx := skeleton.find_bone(bone)
	if idx < 0:
		root.free()
		push_warning("CharacterVisual: armor bone '%s' missing" % bone)
		return
	var host := BoneAttachment3D.new()
	host.name = "Worn%s" % String(slot).capitalize()
	skeleton.add_child(host)
	host.bone_name = bone
	host.add_child(root)
	# Vertices are in armature space (origin at the rig, not the bone).
	root.transform = skeleton.get_bone_global_rest(idx).affine_inverse()
	# The same refit skinned pieces get on another body, so a vest still sits
	# over a refitted jacket.
	var fit: Variant = CharacterLook.worn_fit(_installed_path).get(bone)
	if fit != null and own == null:
		root.transform = CharacterLook.fit_transform(fit) * root.transform
	_worn_nodes[slot] = host
	finish_worn_materials(root, tint, grey)


## Makes sure every surface of a worn piece is painted: clothing comes in with
## its shared photo-sheet material ([constant ClothingCatalog.MATERIAL_DIR],
## mapped on import; a bare `M_Sheet_*` surface gets it here), armour without a
## texture gets the Sheet_Armor atlas. Then multiplies the texture by
## [param tint] (gang and police uniforms; white leaves the shared material
## alone). The colour never replaces the texture, it only tints it.
## [param grey] multiplies a grey copy of the texture instead
## ([method _grey_texture]), so the piece comes out [param tint] whatever it
## was dyed (a red bandana goes properly blue; gang colours use it).
## Copies are shared per source material + tint ([member _worn_copies]) and
## never edited after they are made, so a street full of Harbour jackets is
## one material, not one per body.
static func finish_worn_materials(node: Node, tint: Color, grey: bool = false) -> void:
	if node == null:
		return
	var tinted := not tint.is_equal_approx(Color.WHITE)
	grey = grey and tinted
	var meshes: Array[Node] = [node]
	meshes.append_array(node.find_children("*", "MeshInstance3D", true, false))
	for entry: Node in meshes:
		var mesh_inst := entry as MeshInstance3D
		if mesh_inst == null or mesh_inst.mesh == null:
			continue
		for i in mesh_inst.mesh.get_surface_count():
			var active := mesh_inst.get_active_material(i)
			var base := active as BaseMaterial3D
			if active != null and base == null:
				continue # custom shader material, leave it alone
			var missing_sheet := base == null or base.albedo_texture == null
			if missing_sheet and base != null:
				# A clothing photo sheet the import did not map: its shared material.
				var shared := ClothingCatalog.sheet_material(String(base.resource_name)) as BaseMaterial3D
				if shared != null:
					base = shared
					missing_sheet = false
					if not tinted:
						mesh_inst.set_surface_override_material(i, shared)
						continue
			if not missing_sheet and not tinted:
				continue
			mesh_inst.set_surface_override_material(i,
				_worn_copy(base, tint, tinted, missing_sheet, grey))


## Gang uniforms' shared worn materials (and the grey cloth copy) made during
## the load ([method WorldRuntime._prewarm_streaming_assets]), so the first
## Harbour Boy on screen reads no texture back and builds no material.
static func warm_worn_looks() -> void:
	for id: Variant in GangCatalog.gang_ids():
		for piece: Dictionary in GangCatalog.member_worn_pieces(StringName(id)):
			var scene: PackedScene = piece.get("scene")
			if scene == null:
				continue
			var root := scene.instantiate()
			finish_worn_materials(root, piece.get("tint", Color.WHITE), bool(piece.get("grey", false)))
			_drop_worn_materials(root)
			root.free()


## [source material (or none), tint, grey] -> the finished worn copy.
static var _worn_copies: Dictionary = {}
## Source cloth texture -> its grey copy.
static var _grey_textures: Dictionary = {}


static func _worn_copy(base: BaseMaterial3D, tint: Color, tinted: bool,
		missing_sheet: bool, grey: bool = false) -> BaseMaterial3D:
	var key := [base.get_instance_id() if base != null else 0,
		tint if tinted else Color.WHITE, grey]
	var cached: BaseMaterial3D = _worn_copies.get(key)
	if cached != null:
		return cached
	var copy: BaseMaterial3D
	if base == null:
		copy = StandardMaterial3D.new()
		copy.cull_mode = BaseMaterial3D.CULL_DISABLED
	else:
		copy = base.duplicate() as BaseMaterial3D
	if missing_sheet:
		copy.albedo_texture = load(WORN_SHEET) as Texture2D
		copy.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	if tinted:
		copy.albedo_color = Color(
			copy.albedo_color.r * tint.r,
			copy.albedo_color.g * tint.g,
			copy.albedo_color.b * tint.b,
			copy.albedo_color.a)
	if grey:
		copy.albedo_texture = _grey_texture(copy.albedo_texture)
	_worn_copies[key] = copy
	return copy


## Brightness-only copy of a cloth texture, made once per texture (the
## 512 px armour atlas: a fraction of a millisecond). Falls back to the
## texture itself where there is no image to read (headless).
static func _grey_texture(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null
	var cached: Texture2D = _grey_textures.get(tex.get_instance_id())
	if cached != null:
		return cached
	var made: Texture2D = tex
	var img := tex.get_image()
	if img != null and not img.is_empty():
		img = img.duplicate() as Image
		if img.is_compressed():
			img.decompress()
		img.convert(Image.FORMAT_L8)
		made = ImageTexture.create_from_image(img)
	_grey_textures[tex.get_instance_id()] = made
	return made


## [param refit]: the piece is the male one ([constant CharacterLook.WORN_FIT]);
## false for the body's own cut ([method CharacterLook.body_worn_scene]).
func _mount_skinned(slot: StringName, root: Node, mesh_inst: MeshInstance3D, refit: bool = true) -> void:
	# The freshly instanced piece is not in the tree: no global transform to
	# keep, and its owner stays behind with the scene root.
	mesh_inst.owner = null
	# Modelled on the male body: another body refits it ([constant CharacterLook.WORN_FIT]).
	if refit:
		mesh_inst.skin = CharacterLook.fitted_skin(mesh_inst.skin, _installed_path)
	mesh_inst.reparent(skeleton, false)
	mesh_inst.transform = Transform3D.IDENTITY
	mesh_inst.name = "Worn%sMesh" % String(slot).capitalize()
	mesh_inst.skeleton = mesh_inst.get_path_to(skeleton)
	if root != mesh_inst:
		root.free()
	_worn_nodes[slot] = mesh_inst


func _skinned_mesh(root: Node) -> MeshInstance3D:
	if root is MeshInstance3D and (root as MeshInstance3D).skin != null:
		return root as MeshInstance3D
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh_inst := node as MeshInstance3D
		if mesh_inst.skin != null:
			return mesh_inst
	return null


func _skin_matches(mesh_inst: MeshInstance3D) -> bool:
	if mesh_inst.skin == null or skeleton == null:
		return false
	return mesh_inst.skin.get_bind_count() == skeleton.get_bone_count()


func _ensure_hand_anchor() -> void:
	var socket := get_node_or_null(^"HandSocket") as BoneAttachment3D
	if socket == null:
		socket = BoneAttachment3D.new()
		socket.name = "HandSocket"
		socket.use_external_skeleton = true
		add_child(socket)
		if Engine.is_editor_hint():
			socket.owner = owner if owner != null else self
	socket.bone_name = "hand.r"
	socket.use_external_skeleton = true
	if skeleton != null:
		socket.external_skeleton = socket.get_path_to(skeleton)
	var grip := socket.get_node_or_null(^"Grip") as Node3D
	if grip == null:
		grip = Marker3D.new()
		grip.name = "Grip"
		# Same hold as base_character.tscn's authored HandSocket/Grip, so a bare
		# CharacterVisual.new() (heist summary) holds guns like the players do.
		grip.transform = Transform3D(Basis(Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)),
			Vector3(-0.014076367, 0.08093947, -0.032326385))
		socket.add_child(grip)
		if Engine.is_editor_hint():
			grip.owner = socket.owner
	hand_anchor = grip
	var cig := socket.get_node_or_null(^"Cigarette") as Node3D
	if cig == null:
		cig = Marker3D.new()
		cig.name = "Cigarette"
		socket.add_child(cig)
		if Engine.is_editor_hint():
			cig.owner = socket.owner
		if cig is Marker3D:
			(cig as Marker3D).gizmo_extents = 0.08
	cigarette_anchor = cig


func _ensure_smoke_anchors() -> void:
	_ensure_hand_anchor()
	var socket := get_node_or_null(^"MouthSocket") as BoneAttachment3D
	if socket == null:
		socket = BoneAttachment3D.new()
		socket.name = "MouthSocket"
		socket.use_external_skeleton = true
		add_child(socket)
		if Engine.is_editor_hint():
			socket.owner = owner if owner != null else self
	socket.bone_name = "head"
	socket.use_external_skeleton = true
	if skeleton != null:
		socket.external_skeleton = socket.get_path_to(skeleton)
	var mouth := socket.get_node_or_null(^"Mouth") as Node3D
	if mouth == null:
		mouth = Marker3D.new()
		mouth.name = "Mouth"
		mouth.position = Vector3(0.0, 0.02, 0.14)
		socket.add_child(mouth)
		if Engine.is_editor_hint():
			mouth.owner = socket.owner
		if mouth is Marker3D:
			(mouth as Marker3D).gizmo_extents = 0.08
	mouth_anchor = mouth


func _refresh_cigarette() -> void:
	_ensure_smoke_anchors()
	if cigarette_anchor == null:
		return
	if _cigarette == null or not is_instance_valid(_cigarette):
		var packed := load("res://scenes/items/cigarette.tscn") as PackedScene
		if packed == null:
			return
		_cigarette = packed.instantiate() as Node3D
		cigarette_anchor.add_child(_cigarette)
	if hand_anchor != null:
		hand_anchor.visible = false
	if _cigarette.has_method("set_emitting"):
		_cigarette.call("set_emitting", true, mouth_anchor)


func _hide_cigarette() -> void:
	if hand_anchor != null:
		hand_anchor.visible = true
	if _cigarette != null and is_instance_valid(_cigarette):
		if _cigarette.has_method("set_emitting"):
			_cigarette.call("set_emitting", false)
		_cigarette.queue_free()
		_cigarette = null


## The GLB faces +Z; CharacterBody3D walks toward -Z. Spin the rig, not the clips,
## so idle / jog / future walk all line up with movement.
## The rig's turn about Y at rest (any skate tilt or lean is built on top of it).
const RIG_YAW := PI


func _face_move_direction() -> void:
	var rig := get_node_or_null(^"Rig") as Node3D
	if rig != null:
		rig.rotation.y = RIG_YAW


func _ensure_ragdoll() -> void:
	if (_simulator != null and is_instance_valid(_simulator)) or skeleton == null:
		return
	_phys_by_name.clear()
	_simulator = PhysicalBoneSimulator3D.new()
	_simulator.name = "Ragdoll"
	_simulator.active = false
	skeleton.add_child(_simulator)
	for i in skeleton.get_bone_count():
		_simulator.add_child(_make_physical_bone(i))


func _make_physical_bone(idx: int) -> PhysicalBone3D:
	var bone_name := skeleton.get_bone_name(idx)
	var phys := PhysicalBone3D.new()
	phys.name = "Phys_%s" % bone_name
	phys.bone_name = bone_name
	phys.joint_type = PhysicalBone3D.JOINT_TYPE_NONE if skeleton.get_bone_parent(idx) < 0 \
		else PhysicalBone3D.JOINT_TYPE_CONE
	phys.mass = _ragdoll_mass(bone_name)
	phys.linear_damp_mode = PhysicalBone3D.DAMP_MODE_REPLACE
	phys.angular_damp_mode = PhysicalBone3D.DAMP_MODE_REPLACE
	phys.linear_damp = 0.85
	phys.angular_damp = 2.35
	phys.friction = 1.0
	phys.bounce = 0.0
	phys.collision_layer = _bone_layer
	phys.collision_mask = RAGDOLL_WORLD_MASK
	if _ragdoll_self_collides(bone_name):
		phys.collision_layer |= RAGDOLL_SELF_LAYER
		phys.collision_mask |= RAGDOLL_SELF_LAYER
	if phys.get("joint_exclude_nodes_from_collision") != null:
		phys.set("joint_exclude_nodes_from_collision", true)
	_apply_ragdoll_joint(phys, bone_name)
	var length := _bone_length(idx)
	var dims := _ragdoll_dims(bone_name, length)
	var capsule := CapsuleShape3D.new()
	capsule.radius = dims.x
	capsule.height = maxf(dims.y, dims.x * 2.0 + 0.02)
	var col := CollisionShape3D.new()
	col.name = "Shape"
	col.shape = capsule
	col.position.y = length * 0.45
	phys.add_child(col)
	return phys


func _apply_ragdoll_joint(phys: PhysicalBone3D, bone_name: String) -> void:
	if phys.joint_type != PhysicalBone3D.JOINT_TYPE_CONE:
		return
	var n := bone_name.to_lower()
	var swing := 34.0
	var twist := 16.0
	if n.contains("head") or n.contains("neck"):
		swing = 26.0
		twist = 14.0
	elif n.contains("lowerarm") or n.contains("elbow") \
			or n.contains("lowerleg") or n.contains("shin") or n.contains("calf"):
		swing = 40.0
		twist = 9.0
	elif n.contains("upperarm") or n.contains("shoulder"):
		swing = 46.0
		twist = 20.0
	elif n.contains("upperleg") or n.contains("thigh") or n.contains("hip"):
		swing = 38.0
		twist = 14.0
	elif n.contains("hand") or n.contains("foot"):
		swing = 20.0
		twist = 12.0
	elif n.contains("body") or n.contains("spine") or n.contains("pelvis"):
		swing = 20.0
		twist = 10.0
	phys.set("joint_constraints/swing_span", swing)
	phys.set("joint_constraints/twist_span", twist)


func _ragdoll_self_collides(bone_name: String) -> bool:
	var n := bone_name.to_lower()
	return n.contains("head") or n.contains("body") or n.contains("spine") \
		or n.contains("arm") or n.contains("hand") or n.contains("leg") \
		or n.contains("thigh") or n.contains("shin") or n.contains("calf") \
		or n.contains("foot") or n.contains("hip") or n.contains("pelvis")


func _bone_length(idx: int) -> float:
	for i in skeleton.get_bone_count():
		if skeleton.get_bone_parent(i) == idx:
			var d := skeleton.get_bone_rest(i).origin.length()
			if d > 0.04:
				return d
	return 0.12


func _ragdoll_dims(bone_name: String, length: float) -> Vector2:
	match bone_name:
		"head":
			return Vector2(0.10, 0.20)
		"body":
			return Vector2(0.11, 0.36)
		"hand.l", "hand.r":
			return Vector2(0.04, 0.10)
		"foot.l", "foot.r":
			return Vector2(0.045, 0.12)
		_:
			return Vector2(0.05, maxf(length, 0.14))


func _ragdoll_mass(bone_name: String) -> float:
	match bone_name:
		"body":
			return 10.0
		"head":
			return 3.0
		"hand.l", "hand.r", "foot.l", "foot.r":
			return 0.7
		_:
			return 2.0


func _closest_physical_bone(hit_at: Vector3) -> PhysicalBone3D:
	if _simulator == null:
		return null
	var best: PhysicalBone3D = null
	var best_d := INF
	for node: Node in _simulator.get_children():
		var bone := node as PhysicalBone3D
		if bone == null:
			continue
		var d := bone.global_position.distance_squared_to(hit_at)
		if d < best_d:
			best_d = d
			best = bone
	return best


## The ragdoll's bodies back on their bones. The simulator is off between
## ragdolls, so nothing else moves them: one left where the body lay (a
## severed chain's weightless one drifts metres) rides along with the living
## character and catches blasts and rounds meant for nobody.
func _seat_physical_bones() -> void:
	if _simulator == null or not is_instance_valid(_simulator) or skeleton == null:
		return
	var base := skeleton.global_transform
	for node: Node in _simulator.get_children():
		var phys := node as PhysicalBone3D
		if phys != null and phys.get_bone_id() >= 0:
			phys.global_transform = base * skeleton.get_bone_global_pose(phys.get_bone_id()) * phys.body_offset


func _named_physical_bone(bone_name: String) -> PhysicalBone3D:
	if _simulator == null or not is_instance_valid(_simulator):
		return null
	# Cached: a corpse asks for its hips every tick on every peer.
	var hit: Variant = _phys_by_name.get(bone_name)
	if hit == null or not is_instance_valid(hit):
		# The node's name as the tree keeps it ("upperarm.l" is "Phys_upperarm_l").
		hit = _simulator.get_node_or_null(("Phys_%s" % bone_name).validate_node_name())
		_phys_by_name[bone_name] = hit
	return hit as PhysicalBone3D


func _first_physical_bone() -> PhysicalBone3D:
	if _simulator == null:
		return null
	for node: Node in _simulator.get_children():
		var bone := node as PhysicalBone3D
		if bone != null:
			return bone
	return null


# --------------------------------------------------------------------------
# Melee contact: where a blow meets the skin (0.14.33)
# --------------------------------------------------------------------------

## Half-thickness (m) of each part of the 14-bone rig as drawn: a blow meets
## the skin, not the bone ([method melee_contact]). Ragdoll bones use their
## own capsules.
const CONTACT_RADIUS := {
	"head": 0.11, "body": 0.14,
	"upperarm.l": 0.06, "upperarm.r": 0.06, "lowerarm.l": 0.05, "lowerarm.r": 0.05,
	"hand.l": 0.045, "hand.r": 0.045,
	"upperleg.l": 0.08, "upperleg.r": 0.08, "lowerleg.l": 0.06, "lowerleg.r": 0.06,
	"foot.l": 0.05, "foot.r": 0.05,
}
const CONTACT_RADIUS_DEFAULT := 0.06
## A bone with no child bone (head, hands, feet) reaches this far (m) along its axis.
const CONTACT_TIP := {"head": 0.2, "hand.l": 0.1, "hand.r": 0.1, "foot.l": 0.12, "foot.r": 0.12}


## Server: where a blow swung along [param from] -> [param to] meets this
## body: the first part the swing runs into, where it enters; a swing that
## passes beside every part (the melee sphere caught the body) lands on the
## nearest part's skin facing the swing. Parts are the drawn pose's bones
## (a capsule each, [constant CONTACT_RADIUS]) or, down, the ragdoll's bone
## capsules. INF with no rig. Costs 14 segment tests, once per blow.
func melee_contact(from: Vector3, to: Vector3) -> Vector3:
	var parts := _contact_parts()
	if parts.is_empty() or from.distance_squared_to(to) < 0.0001:
		return Vector3.INF
	var u := (to - from).normalized()
	var enter_t := INF
	var enter := Vector3.INF
	var near_gap := INF
	var near_skin := Vector3.INF
	for part: Array in parts:
		var r: float = part[2]
		var pts := Geometry3D.get_closest_points_between_segments(from, to, part[0], part[1])
		var off := pts[0] - pts[1]
		var d := off.length()
		if d < r:
			# The swing runs into this part: where it enters.
			var at := pts[0] - u * sqrt(r * r - d * d)
			var t := (at - from).dot(u)
			if t < enter_t:
				enter_t = t
				enter = at
		elif d - r < near_gap:
			near_gap = d - r
			near_skin = pts[1] + off / d * r
	return enter if enter.is_finite() else near_skin


## [from, to, radius] per body part, in world space.
func _contact_parts() -> Array:
	var parts: Array = []
	if _ragdoll and _simulator != null and is_instance_valid(_simulator):
		for node: Node in _simulator.get_children():
			var phys := node as PhysicalBone3D
			if phys == null or phys.collision_layer == 0:
				continue
			var col := phys.get_node_or_null(^"Shape") as CollisionShape3D
			var cap := col.shape as CapsuleShape3D if col != null else null
			if cap == null:
				continue
			var xf := col.global_transform
			var axis := xf.basis.y.normalized()
			var half := maxf(0.0, cap.height * 0.5 - cap.radius)
			parts.append([xf.origin - axis * half, xf.origin + axis * half, cap.radius])
		if not parts.is_empty():
			return parts
	if skeleton == null or not is_instance_valid(skeleton) or not skeleton.is_inside_tree():
		return parts
	var skel_xf := skeleton.global_transform
	# The body's own size (the rig node may carry an import scale).
	var size := global_basis.get_scale().x
	var count := skeleton.get_bone_count()
	var heads := PackedVector3Array()
	heads.resize(count)
	for i in count:
		heads[i] = skel_xf * skeleton.get_bone_global_pose(i).origin
	for i in count:
		var bone_name := skeleton.get_bone_name(i)
		# The farthest child: the trunk runs from the hips up to the neck.
		var tail := Vector3.INF
		var far := 0.04 * size
		for j in count:
			if skeleton.get_bone_parent(j) == i and heads[j].distance_to(heads[i]) > far:
				far = heads[j].distance_to(heads[i])
				tail = heads[j]
		if not tail.is_finite():
			var axis := (skel_xf.basis * skeleton.get_bone_global_pose(i).basis).y.normalized()
			tail = heads[i] + axis * float(CONTACT_TIP.get(bone_name, 0.1)) * size
		parts.append([heads[i], tail, float(CONTACT_RADIUS.get(bone_name, CONTACT_RADIUS_DEFAULT)) * size])
	return parts
