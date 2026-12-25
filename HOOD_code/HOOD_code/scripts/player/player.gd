class_name Player
extends CharacterBody3D

## Local avatar. Walks in first person. F1 cycles behind, then in front, then back.
##
## Networking model: the owning peer drives movement and writes it into the
## net_* properties, which a MultiplayerSynchronizer replicates. Remote copies
## interpolate towards those values instead of simulating physics, which keeps
## other players smooth and costs almost nothing.
##
## Everything that matters for fairness or shared state (inventory, crafting,
## cash, placement) is executed on the server via RPC.

signal stats_changed(hunger: float)
signal health_changed(current: float, maximum: float)
## A hit that did not drop the player, on every peer, emitted just before
## [signal health_changed]: [param from] is where it came from
## ([method hurt_source]), for the owner's damage arcs ([ScreenVignette]).
signal hurt(from: Vector3, dealt: float)
signal local_ready(player: Player)
signal bank_changed
signal magazine_changed
signal armor_changed
## A worn piece's durability moved ([method worn_wear]); every peer.
signal armor_wear_changed
signal holster_changed(holstered: bool)
## [member holster_marks] changed (the HUD's put-away badges).
signal holster_marks_changed

## SIT is appended so the replicated ints of the older states never change.
enum MoveState { IDLE, WALK, RUN, AIR, CROUCH, CROUCH_WALK, SIT }

## Worn pieces never block more than this share of a hit, stacked.
const MAX_ARMOR_BLOCK := 0.85
## Most of one hit that wears armor ([method _wear_armor]).
const ARMOR_WEAR_HIT_CAP := 100.0

@export_group("Movement")
@export var walk_speed: float = 3.7
@export var sprint_speed: float = 5.9
@export var crouch_speed: float = 1.9
@export var acceleration: float = 13.0
@export var air_acceleration: float = 3.0
@export var friction: float = 15.0
@export var jump_velocity: float = 4.5
@export var gravity_scale: float = 1.0
## Walk onto stairs and kerbs this tall without jumping. Capsules treat a
## vertical face as a wall unless we step up first.
@export var max_step_height: float = 0.4

@export_group("Camera")
@export var pitch_limit_degrees: float = 88.0
@export var stand_height: float = 1.64
@export var crouch_height: float = 1.05
## Inventory camera, player-local: +X right, +Y up, −Z forward.
## Default sits left-front so the body lands on the right of the frame.
@export var inventory_camera_offset := Vector3(-1.72, 1.52, -2.35)
## Chest point the inventory camera looks at, same axes.
@export var inventory_look_offset := Vector3(0.22, 1.18, 0.0)
## ATM camera: back and a little up so the body is using the machine.
@export var atm_camera_offset := Vector3(-0.7, 2.25, 1.65)
@export var atm_look_offset := Vector3(0.2, 1.18, -0.2)
## Clothing store: the lens stands in front of the body (same axes as the
## inventory camera) and looks past its shoulder, so the body sits right of the list.
@export var dressing_camera_offset := Vector3(0.35, 1.25, -2.15)
@export var dressing_look_offset := Vector3(0.95, 1.0, 0.0)
## Clothing store zoom at its closest ([method set_dressing_zoom] 1): the
## camera's ground offset and look point scale by this toward the body (so the
## body keeps its place on screen) and both rise to these heights.
@export var dressing_zoom_scale := 0.45
@export var dressing_zoom_camera_height := 1.5
@export var dressing_zoom_look_height := 1.4
@export_group("Craft camera")
@export var craft_look_yaw_degrees := 2.4
@export var craft_look_pitch_degrees := 1.5
@export var craft_look_speed := 3.2
@export var craft_look_height := 0.95
@export var craft_camera_height := 1.12
@export var craft_camera_back := 0.55
## Over-the-shoulder. Player-local: +X right, +Y up, +Z behind the look pivot.
@export var third_person_offset := Vector3(0.48, 0.22, 2.35)
@export var third_person_aim_offset := Vector3(0.38, 0.14, 1.28)

@export_group("Survival")
## Full (100) to empty in 4800 s (80 min) of running clock (0.14.11: 3x slower).
@export var hunger_per_second: float = 0.0625 / 3.0
@export var max_health: float = 100.0
## Sfx id every peer hears at the eater when anything is eaten or drunk.
const EAT_SOUND := &"drink_swallow"
## Sfx id every peer hears at the smoker, once per cigarette ([method _rpc_smoke_sound]).
const SMOKE_SOUND := &"smoking_cigarette"
## Minimum gap between bites of the food in the hand.
const EAT_COOLDOWN_MS := 900
## Minimum gap between units of it set down or thrown ([method request_food_out]).
const FOOD_OUT_COOLDOWN_MS := 250
## The server's own gap for a client's requests: half of it, since two honest
## clicks can arrive bunched.
const FOOD_OUT_SERVER_GAP_MS := 125
## A pan or pot thrown or set down out of the quick slot: how long before the
## next one comes up.
const PROXY_RESPAWN_MS := 450
const PROXY_SYNC_SECONDS := 0.15
## Another client tells a body's owner it holds the copy this long after it
## spawns (seconds; repeats cover the message beating the owner's own spawn).
const BODY_ANNOUNCE_DELAYS: Array[float] = [0.3, 1.5, 4.0]
## Another player's copy here checks it is drawn this often
## ([method _tick_draw_guard]); a fault seen twice in a row is repaired.
const DRAW_GUARD_SECONDS := 0.5
## Another client's copy that got no movement from its owner for this long
## tells the owner again that it holds the body ([method _announce_body_held]).
const BODY_STREAM_SILENT_MSEC := 3000
@export var ragdoll_seconds: float = 2.8
@export var death_ragdoll_seconds: float = 3.6
## Death takes from the bag what the session's [member GameState.difficulty]
## says. Turn off to keep everything (or fill keep_on_death).
@export var lose_inventory_on_death: bool = true
## Item ids that stay after death at any difficulty.
@export var keep_on_death: PackedStringArray = []
## Server, set around a staged death (smoke): this death takes nothing.
var _death_keeps_gear := false
## Arrest ([method server_arrest]): seconds the hands-up view shows before
## the death card, and the arrest camera (beside the body, a little in front).
const ARREST_CARD_DELAY := 2.6
const ARREST_CAM_DISTANCE := 3.3
const ARREST_CAM_HEIGHT := 0.55
const ARREST_CAM_RISE := 0.05
## [method hurt_source]: a hit point nearer than this (m, ground plane) is on
## the body; a bullet's source is then put this far back along its path.
const HURT_SOURCE_NEAR := 1.0
const HURT_SOURCE_BACK := 6.0
## Hurt sound ([method _play_hurt_sound], Sfx `player_hurt`): at most one per
## this many ms per body; volume from [constant HURT_SOUND_DB] up to
## [constant HURT_SOUND_BIG_DB] more at [constant HURT_SOUND_BIG_HIT] damage.
const HURT_SOUND_GAP_MS := 250
const HURT_SOUND_DB := -7.0
const HURT_SOUND_BIG_DB := 5.0
const HURT_SOUND_BIG_HIT := 50.0
## Last hurt sound on this machine for this body (ticks ms; -gap = none yet).
var _hurt_sound_ms := -HURT_SOUND_GAP_MS
## Hurt sounds this body played on this machine (smoke reads it), and the
## voice of the last one.
var hurt_sounds_played := 0
var last_hurt_sound: Node = null
## Server, inside [method server_arrest] only.
var _arrest_pending := false
## Server, inside [method server_arrest] only: the cuffs went on during a
## chase (UNDER ARREST, [method PoliceChaseDirector.cuffing_cop]): BUSTED, and
## [method Inventory.apply_bust_loss] decides what is taken.
var _bust_pending := false
## Every peer: this death is an arrest. The body stands with its hands up
## (no ragdoll) until the respawn.
var _arrest_view := false
@export var death_cam_distance: float = 2.55
@export var death_cam_height: float = 1.25
@export var death_cam_rise_speed: float = 0.32
const RECOVER_AFTER_THROW := 2.0
const CameraClip := preload("res://scripts/core/camera_clip.gd")
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
const ClothingShop := preload("res://scripts/props/clothing_catalog.gd")

# --- Replicated by the MultiplayerSynchronizer ---
var net_position: Vector3 = Vector3.ZERO
var net_yaw: float = 0.0
var net_pitch: float = 0.0
## Extra camera yaw while seated. Body stays on the sit socket.
var net_look_yaw: float = 0.0
var net_state: int = MoveState.IDLE
## On the skateboard ([SkateController]): (state, board speed m/s, lean -1..1),
## all zero on foot. Owner-written, streamed by `Sync` like the walk.
var net_skate: Vector3 = Vector3.ZERO

# --- Server authoritative ---
# Replicated by ServerSync, so late joiners see the right thing in your hand
# without any extra message. The setter is what rebuilds the visual.
var held_item_id: StringName = &"":
	set = _set_held_item_id
var net_smoking: bool = false:
	set = _set_net_smoking
var net_phone: bool = false:
	set = _set_net_phone
## The selected weapon is put away: still on the quick slot, not in hand.
## Server: the pan or pot floating in the hands out of the quick slot
## ([method _sync_slot_proxy]).
var slot_proxy: ItemPickup
## Local: first-person hands may show ([method _apply_view_mode]).
var _fp_hands_ok := false
var _proxy_block_until := 0
var _proxy_slot := -1
var _eat_ready_at := 0
var _food_out_ready_at := 0

var weapon_holstered: bool = false:
	set = _set_weapon_holstered
## Server-owned, replicated: per quick slot, the id of the item X put away
## there ("" = none). Scrolling onto that slot keeps it away; X or the slot's
## own number key takes it out. A mark drops as soon as its item leaves the
## slot ([method _prune_holster_marks]).
var holster_marks: PackedStringArray = PackedStringArray():
	set = _set_holster_marks
var _holster_quiet := false
var hunger: float = 100.0
var health: float = 100.0
var bank_balance: int = 0
var atm_week_index: int = -1
var atm_week_deposited: int = 0
var display_name: String = "Tenant":
	set(value):
		display_name = value
		_refresh_name_tag()
var net_drag: Vector3 = Vector3.ZERO
var net_carried_by: int = 0
## GLB path from CharacterCatalog. Empty = base rig in the scene.
var body_model: String = "":
	set(value):
		if body_model == value:
			return
		body_model = value
		_queue_visual_refresh()
## CharacterLook JSON for the customizable body. Empty = default look.
var appearance: String = "":
	set(value):
		if appearance == value:
			return
		appearance = value
		_queue_visual_refresh()
## Worn item ids, packed as "slot:item_id,slot:item_id". Server writes this.
## Old saves may carry "@color" suffixes ("1:fedora@maroon"); they are dropped.
## Empty slots are omitted. Peers show whatever mesh that item defines.
var equipped_worn: String = "":
	set(value):
		if equipped_worn == value:
			return
		equipped_worn = value
		_parse_worn_into(value)
		# Wear of a piece that came off (or a raw worn string, a save load)
		# goes with it.
		if is_inside_tree() and NetUtil.is_server(self):
			_set_worn_wear(_worn_wear)
		if is_node_ready():
			_apply_armor()
			armor_changed.emit()
var _worn: Dictionary = {}
## Worn pieces that have taken wear, packed "slot:share" ("5:0.4625"), full
## pieces left out. Server writes it ([method _set_worn_wear]); replicated so
## the owner's inventory bar and HUD stack read it ([method worn_wear]).
var net_worn_wear: String = "":
	set(value):
		if net_worn_wear == value:
			return
		net_worn_wear = value
		if not NetUtil.is_server(self):
			_worn_wear = parse_worn_wear(value)
		armor_wear_changed.emit()
## Slot -> remaining durability 0-1 (authoritative on the server).
var _worn_wear: Dictionary = {}
## Guns carried but not in hand, "pistol,rifle". Server writes this; bodies
## show them on the hip / back ([method CharacterVisual.set_stowed_weapons]).
var net_stowed: String = "":
	set(value):
		if net_stowed == value:
			return
		net_stowed = value
		if is_node_ready():
			_apply_stowed()

var peer_id: int = 1
var is_local: bool = false
## Loaded rounds per mag-fed gun id. Missing key = full magazine.
var mag_ammo: Dictionary = {}
var _reloading := false
var _reload_tween: Tween
var _footsteps: AudioStreamPlayer3D
var dev_speed_multiplier: float = 1.0
## Raw-meat food poisoning (owning client): screen, walk speed, head tilt.
var sickness: FoodSickness
var buffs: FoodBuffs
## Customize store (F inside an owned shop). Local player only.
var store_build: StoreBuildController
var noclip: bool = false
## The shopping cart this player pushes, on every peer ([method set_cart]).
var cart: ShoppingCart
## Skateboard riding (every peer has one; only the owner's rides).
var skate: SkateController

@onready var collider: CollisionShape3D = $Collider
@onready var camera_pivot: Node3D = $CameraPivot
@onready var head: HeadMotion = $CameraPivot/Head
@onready var camera: Camera3D = $CameraPivot/Head/Camera
@onready var hand: HandHolder = $CameraPivot/Head/Camera/Hand
@onready var pistol_view: PistolViewmodel = $CameraPivot/Head/Camera/PistolView
@onready var shotgun_view: ShotgunViewmodel = $CameraPivot/Head/Camera/ShotgunView
@onready var rifle_view: RifleViewmodel = $CameraPivot/Head/Camera/RifleView
@onready var arms_view: ArmsViewmodel = $CameraPivot/Head/Camera/ArmsView
## First-person gun views besides the pistol / shotgun / rifle ones (mod guns,
## `hood.weapons`): [method add_gun_view].
var extra_gun_views: Array[PistolViewmodel] = []
## func(player: Player), each run at the end of every player body's _ready on
## every peer (mods add their gun views there).
static var ready_hooks: Array[Callable] = []
@onready var phone: PhoneHolder = $CameraPivot/Head/Camera/Phone
@onready var mouth: Marker3D = $CameraPivot/Head/Mouth
@onready var interact_ray: RayCast3D = $CameraPivot/Head/Camera/InteractRay
@onready var inventory: Inventory = $Inventory
@onready var interaction: InteractionController = $Interaction
@onready var builder: BuildController = $BuildController
@onready var drill: DrillController = get_node_or_null(^"DrillController") as DrillController
@onready var carry: CarryController = $Carry
@onready var combat: CombatController = $Combat
@onready var body_visual: Node3D = $Body
@onready var character: CharacterVisual = $Body/Model
@onready var name_tag: Label3D = $Body/NameTag

var _gravity: float = 9.8
var _pitch: float = 0.0
## G into an open drawer / cabinet ([method stash_target]): crosshair reach and how
## far around a storage box the aim still counts.
const STASH_REACH := 3.0
const STASH_SLACK := 0.35
## Server: set while a stashed stack is spawned ([method _on_drop_requested]).
var _stash_into: StorageVolume
var _stash_from := Vector3.INF
## Server: with [member _stash_into], the socket the stack goes on (-1: the
## first free one) and whether its model hides until the storage window closes.
var _stash_socket := -1
var _stash_hidden := false
## Server: stacks this player put in through the storage window, hidden until
## it closes ([method _server_storage_closed]), then flown in from the hands.
var _window_puts: Array[ItemPickup] = []
## Server: `[item_id, world point]` per stack taken through the storage
## window; each flies from where it lay into the player when it closes.
var _window_takes: Array = []
## Server: `[item_id, pickup]` per top-up of a stack already in storage
## through the storage window ([method _stack_into_storage]); a copy flies
## from the hands onto that stack when it closes.
var _window_stacks: Array = []
var _crouching: bool = false
## Toggle crouch ([member GameConfig.crouch_toggle]): the press latched it down.
var _crouch_latched := false
## Toggle sprint ([member GameConfig.sprint_toggle]): the press latched a run.
var _sprint_latched := false
var _was_grounded: bool = true
var _fall_speed: float = 0.0
var _stat_accumulator: float = 0.0
var _hunger_warned: bool = false
## Server side: has the owning client confirmed its copy of this node exists?
var _peer_synced: bool = false
var _grenade_ready_at := 0.0
var _ragdolling := false
var _ragdoll_left := 0.0
var _dead := false
## Downed (see [method _can_go_down]): in a heist or mission, or anywhere in a
## session with another player connected. A ragdoll on the floor for
## [constant DOWNED_SECONDS] with a revive marker over it. Crewmates drag the
## body with F to somewhere safe and hold E on it for
## [constant REVIVE_SECONDS] to get them up at [constant REVIVE_HEALTH]
## health. When the clock runs out, or nobody is left to help, they die.
const DOWNED_SECONDS := 45.0
const REVIVE_SECONDS := 3.0
const REVIVE_HEALTH := 0.3
const REVIVE_REACH := 3.0
## Bleed-out seconds a hit on a downed body takes off, per point of damage.
const DOWNED_HIT_SECONDS := 0.15
const PING_COOLDOWN_MS := 350
var _downed := false
## Every peer: this downing came from a heist or mission (the heist rules:
## wipes, a free revive when the run ends). False outside one
## ([method is_session_downed]).
var _downed_in_heist := false
## Every peer: bleed-out seconds left. The server owns it and resends on a hit.
var _downed_left := 0.0
## Server: the hit that downed this player, replayed when they bleed out.
var _down_hit: Dictionary = {}
var _revive_area: Interactable
## Server: earliest msec this player may ping again.
var _ping_ready_msec := 0
## Dev menu (server and owning client): no damage at all.
var dev_immortal := false
## Dev menu (server and owning client): guns never spend rounds.
var dev_unlimited_ammo := false
## What this player lost the last time they died ([{id, count}]). Every peer
## gets it from the death RPC; the HEIST FAILED card reads it because a dead
## crewmate spectates instead of seeing the usual death recap.
var last_death_lost: Array = []
var _death_cam := false
var _death_cam_base := Vector3.ZERO
var _death_cam_rise: float = 0.0
var _camera_rest_y: float = 1.64
const WALK_COLLISION_MASK := 1 | 16 | 64 | 128
## Floors whose own motion carries a body standing on them
## ([member CharacterBody3D.platform_floor_layers]): everything but loose
## rigid props (PlacedProp clutter, LooseItem pickups). A printer, bag, box or
## barrel that tips, is shoved, or (a client's frozen copy) is pulled to a
## streamed pose under the feet used to hand its speed to the player standing
## on it, and a jump off it kept that speed: up to 28 m/s upward, 40 m into
## the sky. Cars and anything on the World layer still carry their riders.
const PLATFORM_FLOOR_LAYERS := 0xFFFFFFFF & ~(16 | 64)
## Void guard ([method _tick_void_guard]): below this a body is off the map.
const KILL_Y := -30.0
const SAFE_GROUND_EVERY := 0.5
var _safe_ground := Vector3.INF
var _safe_ground_wait := 0.0
## Floor guard ([method guard_floor]): where the body stood in an interior
## when the map opened (INF: none), and how long it is still watched (INF
## while the map is up).
var _floor_guard_at := Vector3.INF
var _floor_guard_t := 0.0
## A drop this far under [member _floor_guard_at], this close to it on the
## ground plane, is a fall through the floor.
const FLOOR_GUARD_DROP := 1.2
const FLOOR_GUARD_REACH := 3.0
var _vehicle: Vehicle
var _vehicle_driver: bool = false
var _vehicle_scan_frame: int = -1
## [method occupied_vehicle]'s scan this physics frame (net_occupants only).
var _vehicle_scan_hit: Vehicle = null
var _name_tag_rest_y: float = 1.9
var _camera_rest_local: Transform3D
## Car camera look: a world yaw (not an offset from the car's heading) and a
## pitch, set behind the car on mount ([method reset_drive_camera]).
var _drive_orbit_yaw: float = 0.0
var _drive_orbit_pitch: float = 0.0
var _drive_exit_armed_msec: int = 0
const DRIVE_EXIT_GRACE_MS := 550
## A client seated in a car its own rider list leaves out asks the host after
## this long ([method _tick_seat_doubt]).
const SEAT_DOUBT_SECONDS := 1.0
var _seat_doubt := 0.0
var _draw_guard_left := DRAW_GUARD_SECONDS
## What [method body_draw_fault] said at the previous check ("" drawn).
var _draw_fault := ""
## Repairs made on this copy; only the first [constant DRAW_REPAIR_LOG_MAX]
## are logged.
var _draw_repairs := 0
const DRAW_REPAIR_LOG_MAX := 12
## Ticks msec of the last movement packet from this body's owner (copies of
## other clients only; see [method _check_body_stream]).
var _stream_msec := 0
## "I'm Stuck" (pause menu, [method request_unstuck]): seconds between two
## uses, so it is no free fast travel to the crib.
const UNSTUCK_COOLDOWN := 60.0
## Host: ticks msec from which this player may use "I'm Stuck" again.
var _unstuck_ready_msec: int = 0
var _seat: Node
var _seat_xform := Transform3D.IDENTITY
var _seat_stand_pos := Vector3.ZERO
var _seat_eye_height: float = 0.78
var _sit_look_yaw: float = 0.0
var _whiteboard: Node
var _sit_exit_armed_msec: int = 0
const SIT_EXIT_GRACE_MS := 350
## Standing up returns the body to where it sat down from
## ([method seat_return_point]) when that spot was within this much of the
## seat (flat metres; E reaches 2.8 m) and this much above or below it.
const SEAT_RETURN_REACH := 4.0
const SEAT_RETURN_RISE := 1.6
## Server copy of a client's player: the spot that client stands up to while
## it sits ([method _rpc_seat_return]), so a save never puts it on the seat.
var _remote_seat_return := Vector3.INF
## Billiards table this player joined (set by the table's roster on every peer).
var billiards_table: Node
var _billiards_cue_in_hand := true
var _billiards_aim := false
var _billiards_walk_to := Vector3.INF
var _billiards_face_yaw := NAN
var _billiards_joined_msec: int = 0
const BILLIARDS_LEAVE_GRACE_MS := 400
const BILLIARDS_AIM_PITCH := -0.45
var _inventory_view := false
var _lockpick_view := false
## Local: a sheet that needs the player down keeps the crouch while it is up
## and the keys are off ([PickpocketWindow]).
var crouch_hold := false
var _craft_table: Node3D
## A station view is bound (a freed table no longer reads as one).
var _craft_bound := false
var _craft_look := Vector2.ZERO
var _inv_cam_blend := 0.0
var _inv_cam_from := Transform3D.IDENTITY
var _inv_cam_tween: Tween
var _inv_cam_arm := -1.0
## Leaving a body / station view: -1 while not leaving, else 0..1 from
## [member _inv_cam_exit_from] (the camera where the exit began) to the
## player's own camera ([method _walk_camera_pose], aimed at every frame).
var _inv_cam_exit := -1.0
var _inv_cam_exit_from := Transform3D.IDENTITY
## The head's live bob / sway while leaving (the view holds the head still),
## so the blend lands on the eye as the next walking frame draws it.
var _inv_cam_head := Transform3D.IDENTITY
const INV_CAM_EXIT_SECONDS := 0.4
var _body_cam_offset := Vector3.ZERO
var _body_cam_look := Vector3.ZERO
var _screen_cam_on := false
## Seated at a casino table whose own camera looks on from above (roulette):
## the body shows, the first-person hands don't.
var _table_view := false
var _screen_cam := Transform3D.IDENTITY
## Clothing store ([method enter_dressing_view]): where the body stood before.
var _dressing := false
var _dressing_zoom := 0.0
var _dressing_home := Transform3D.IDENTITY
## Local: another camera films this body ([method set_cinematic_body], the
## new-game opening): the whole body shows, the first-person hands don't.
var _cinematic_body := false
var _third_person := false
## 0 first person, 1 behind the body, 2 in front of the body.
var _camera_view := 0
var _third_person_arm := -1.0
## Scales the chase-camera offset. 1 is the authored distance.
var _third_person_zoom := 1.0
const THIRD_PERSON_ZOOM_MIN := 0.25
const THIRD_PERSON_ZOOM_MAX := 2.25
const THIRD_PERSON_ZOOM_STEP := 0.1
var _spectating := false
var _spectate_target: Player
var _spectate_yaw := 0.0
## Last time (ms) interact had something to work on ([method _reload_is_interact]).
var _interact_used_ms := -100000
var _spectate_pitch := 0.15
## Coalesces body_model + appearance so a look lands after the rig swap.
var _visual_refresh_queued := false
## Physics interpolation, local body (see [method _view_apply]): where the
## last tick started, the simulated position while the drawn one is in, and
## the drawn one.
var _view_prev := Vector3.ZERO
var _view_sim := Vector3.ZERO
var _view_shown := Vector3.ZERO
var _view_swapped := false
## Metres in one tick past which the local body is shown where it was put, not
## blended there (no walk, sprint or fall covers this much in 1/60 s).
const VIEW_SNAP := 2.5
## Gait from the last tick, for the head bob run in rendered frames, and whether
## that tick moved the head at all (a ragdoll or a death cam does not).
var _head_speed := 0.0
var _head_grounded := true
var _head_live := false


func _enter_tree() -> void:
	# The spawner names the node after the owning peer id.
	peer_id = str(name).to_int()
	if peer_id <= 0:
		peer_id = 1
	set_multiplayer_authority(peer_id)
	# ...but the server keeps the state only it is allowed to change.
	get_node(^"ServerSync").set_multiplayer_authority(NetUtil.SERVER_ID)


func _ready() -> void:
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	collision_layer = 2      # layer 2: Player
	collision_mask = WALK_COLLISION_MASK
	platform_floor_layers = PLATFORM_FLOOR_LAYERS
	StepMover.configure(self, max_step_height)

	is_local = (multiplayer.multiplayer_peer == null) or (peer_id == multiplayer.get_unique_id())
	health = max_health
	_gate_movement_sync()

	sickness = FoodSickness.new()
	sickness.name = "Sickness"
	add_child(sickness)
	sickness.setup(self)
	buffs = FoodBuffs.new()
	buffs.name = "Buffs"
	add_child(buffs)
	buffs.setup(self)
	store_build = StoreBuildController.new()
	store_build.name = "StoreBuild"
	add_child(store_build)
	store_build.setup(self)
	skate = SkateController.new()
	skate.name = "Skate"
	add_child(skate)
	skate.setup(self)
	inventory.owner_peer = peer_id
	inventory.selected_changed.connect(_on_selection_changed)
	inventory.changed.connect(_on_inventory_changed)
	inventory.drop_requested.connect(_on_drop_requested)
	if hand != null:
		hand.consume_finished.connect(_on_consume_finished)
	var proxy_timer := Timer.new()
	proxy_timer.name = "SlotProxyTimer"
	proxy_timer.wait_time = PROXY_SYNC_SECONDS
	proxy_timer.autostart = true
	proxy_timer.timeout.connect(_sync_slot_proxy)
	add_child(proxy_timer)

	if is_local:
		if WorldRuntime.current != null:
			WorldRuntime.current.use_menu_camera(false)
		camera.make_current()
		_hook_fp_layer()
	else:
		camera.current = false
	camera.fov = GameConfig.field_of_view
	camera.far = GameConfig.camera_far()
	_style_body()
	UITheme.apply_label3d(name_tag, true)
	if character != null:
		_name_tag_rest_y = character.visual_height() + 0.12
		name_tag.position.y = _name_tag_rest_y
	body_visual.visible = not is_local
	_refresh_name_tag()
	name_tag.visible = not is_local
	# Put over the head (or a car roof) in rendered frames: drawn as set.
	name_tag.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_apply_view_mode()
	_camera_rest_y = camera_pivot.position.y
	interaction.set_local(is_local)
	builder.set_local(is_local)
	if drill != null:
		drill.set_local(is_local)
	carry.set_local(is_local)

	net_position = global_position
	net_yaw = rotation.y
	if is_local:
		_bind_view_smoothing()
	else:
		# Remote copies lerp after the stream in physics ticks.
		PhysicsUtil.interpolate(self)

	for view: PistolViewmodel in _fp_guns():
		if not view.holster_finished.is_connected(_on_view_holster_finished):
			view.holster_finished.connect(_on_view_holster_finished)
	if is_local:
		GameConfig.gameplay_settings_changed.connect(_apply_config)
		if phone != null:
			phone.raised_changed.connect(_on_phone_raised)
		add_to_group(&"local_player")
		UIManager.set_local_player(self)
		local_ready.emit(self)
		print("[Player] local player ready (peer %d)" % peer_id)
		if not NetUtil.is_server(self):
			# The spawn packet and RPCs travel on different channels, so the
			# server cannot assume this node exists yet. Ask for state instead.
			_rpc_state_please.rpc_id(NetUtil.SERVER_ID)
	else:
		# Remote copies never run physics; they follow net_position.
		set_physics_process(true)
		if not NetUtil.is_server(self):
			# Someone downed before we joined: the one-shot RPC is long gone.
			_rpc_downed_please.rpc_id(NetUtil.SERVER_ID)

	add_to_group(&"player")
	_build_revive_area()
	for hook: Callable in ready_hooks:
		if hook.is_valid():
			hook.call(self)

	# Body first: swapping the skin rebuilds the rig and would wipe a
	# pistol we parented too early. Then apply whatever the spawn packet
	# already wrote into held_item_id.
	_apply_body_model()
	if WorldRuntime.current != null:
		WorldRuntime.current.apply_cached_look(self)
	_sync_weapon_overlay()
	_apply_phone_visual()
	if is_local:
		_apply_local_hand_item(held_item_id)
	elif held_item_id != &"":
		_update_remote_hand(&"" if net_phone else held_item_id)

	if NetUtil.is_server(self):
		inventory.resize_to(GameState.carry_slots())
		GameState.tier_changed.connect(_on_tier_changed)
		_apply_session_name()
		call_deferred("_server_initialise")


## A client's own movement Sync streams only to the server and to peers that
## said they hold this body ([method _rpc_have_body]). Godot sends a client-
## authority synchronizer's path to each peer once; a peer that joined after
## us could get it before the server's spawn of our body, fail to resolve it,
## never confirm, and so never see us move (only a rejoin fixed it).
func _gate_movement_sync() -> void:
	if multiplayer.multiplayer_peer == null or peer_id == NetUtil.SERVER_ID:
		return
	var sync := get_node_or_null(^"Sync") as MultiplayerSynchronizer
	if sync == null:
		return
	if is_local:
		sync.set_visibility_for(NetUtil.SERVER_ID, true)
		sync.public_visibility = false
	elif not NetUtil.is_server(self):
		# A few times: our message can beat the owner's own spawn of the body.
		for wait: float in BODY_ANNOUNCE_DELAYS:
			get_tree().create_timer(wait).timeout.connect(_announce_body_held)
		# Still nothing from the owner later on: the guard tells it again.
		_stream_msec = Time.get_ticks_msec() + int(BODY_ANNOUNCE_DELAYS[-1] * 1000.0)
		sync.synchronized.connect(_on_body_streamed)


func _on_body_streamed() -> void:
	_stream_msec = Time.get_ticks_msec()


## Another client: this copy of the owner's body exists here now.
func _announce_body_held() -> void:
	if not is_inside_tree() or multiplayer.multiplayer_peer == null:
		return
	if multiplayer.get_peers().has(peer_id):
		_rpc_have_body.rpc_id(peer_id)


## Another client's copy: no movement from the owner for
## [constant BODY_STREAM_SILENT_MSEC] (every announce lost: the owner never
## opened its stream to us): say again that we hold it, then wait as long
## again. Engine note: a stream the owner opened, closed and opened again
## (set_visibility_for true, false, true) did not resume in a probe run.
## The owner's body otherwise stays where this peer last saw it, which reads
## as a player gone invisible.
func _check_body_stream() -> void:
	if is_local or NetUtil.is_server(self) or peer_id == NetUtil.SERVER_ID or multiplayer.multiplayer_peer == null:
		return
	var now := Time.get_ticks_msec()
	if now - _stream_msec > BODY_STREAM_SILENT_MSEC:
		_stream_msec = now
		_announce_body_held()


## Why this peer's copy of another player is not drawn ("" when it is, or
## for the local body, whose first-person view hides it on purpose). Only a
## car seat this peer's copy of the car lists hides another player's model;
## nothing hides another player's Body.
func body_draw_fault() -> String:
	if is_local or not is_inside_tree() or not is_node_ready():
		return ""
	if body_visual != null and not body_visual.visible:
		return "body"
	if character == null:
		return ""
	if character.get_node_or_null(^"Rig") == null or character.mesh == null \
			or not is_instance_valid(character.mesh):
		return "rig"
	if is_in_vehicle():
		return "" if _vehicle.is_occupant(peer_id) else "seat"
	if not character.visible:
		return "model"
	return ""


## Every peer, another player's copy, every [constant DRAW_GUARD_SECONDS]: a
## body that should be drawn and was not at the last check either is put
## right (shown, the rig built again, or out of a car seat this peer's list
## no longer has). Two checks, so nothing passing is ever touched.
func _tick_draw_guard() -> void:
	var fault := body_draw_fault()
	if fault != "" and fault == _draw_fault:
		_repair_body_draw(fault)
		fault = body_draw_fault()
	_draw_fault = fault
	_check_body_stream()


func _repair_body_draw(fault: String) -> void:
	_draw_repairs += 1
	if _draw_repairs <= DRAW_REPAIR_LOG_MAX:
		print("[Player] peer %d's body was not drawn here (%s): put right" % [peer_id, fault])
	match fault:
		"body":
			body_visual.visible = true
		"model":
			character.visible = true
		"rig":
			_apply_body_model()
		"seat":
			# This peer's copy of the car stopped listing the rider (a late
			# rider sync seated it again after the exit, or the exit call was
			# lost): out where it sits; the owner's stream moves it on.
			unmount_vehicle(global_position + Vector3.UP * 0.3, rotation.y)


## Owner: [param sender] holds a copy of this body; stream movement to it.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_have_body() -> void:
	if not is_local:
		return
	var from := multiplayer.get_remote_sender_id()
	var sync := get_node_or_null(^"Sync") as MultiplayerSynchronizer
	if sync != null and from > 0 and not sync.get_visibility_for(from):
		sync.set_visibility_for(from, true)


func _server_initialise() -> void:
	if peer_id == NetUtil.SERVER_ID:
		_peer_synced = true
		inventory.net_ready = true
	if not SaveGame.apply_to_player(self):
		_grant_starter_kit()
	_apply_session_name()
	_refresh_held_item()
	_push_state_to_owner()
	if SaveGame != null:
		SaveGame.capture_peer(peer_id)
		SaveGame.save_soon()


## Everything the owning client needs in one go. Safe to call more than once.
func _push_state_to_owner() -> void:
	if not NetUtil.is_server(self) or not _peer_synced:
		return
	inventory.push_full_state()
	_push_stats()
	sync_bank()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_state_please() -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_peer_synced = true
	inventory.net_ready = true
	_push_state_to_owner()


func _apply_config() -> void:
	camera.far = GameConfig.camera_far()
	if hand != null:
		var hip := GameConfig.field_of_view * ViewFocus.fov_scale
		camera.fov = lerpf(hip, maxf(hip - hand.aim_fov_narrow, 48.0), hand.aim_blend())
	else:
		camera.fov = GameConfig.field_of_view * ViewFocus.fov_scale


func _style_body() -> void:
	if character != null:
		style_visual(character)
	_style_fp_arms()


## The first-person arms (bare hands, pistol, shotgun, rifle) take the body's
## skin tone. Runs with every body restyle (spawn, load, look change, rig
## swap), on every peer; only the owner ever sees them.
func _style_fp_arms() -> void:
	var tone := CharacterLook.skin_tone_for(body_model, appearance)
	if arms_view != null:
		arms_view.set_skin_tone(tone)
	for view: PistolViewmodel in _fp_guns():
		view.set_skin_tone(tone)


## Paints [param visual] like this player's body: custom look, or the per-peer
## tint on the base rig. Also used for the heist summary line-up.
func style_visual(visual: CharacterVisual) -> void:
	if CharacterLook.is_custom_model(body_model):
		visual.set_look(CharacterLook.from_json(appearance))
		return
	if not body_model.is_empty():
		visual.apply_tint(Color.WHITE)
		return
	# Slight hue so remote players stay tellable apart without washing out the texture.
	var hue := fposmod(float(peer_id) * 0.37, 1.0)
	var tint := Color.WHITE.lerp(Color.from_hsv(hue, 0.45, 0.9), 0.28)
	visual.apply_tint(tint)


## GLB this player's body uses.
func body_model_path() -> String:
	return body_model if not body_model.is_empty() else CharacterVisual.MODEL_SCENE.resource_path


func _apply_body_model() -> void:
	if character == null:
		return
	if body_model.is_empty():
		character.set_model_path(CharacterVisual.MODEL_SCENE.resource_path)
	else:
		character.set_model_path(body_model)
	_style_body()
	_sync_weapon_overlay()
	_apply_phone_visual()
	if not is_local:
		_update_remote_hand(&"" if net_phone else held_item_id)
	else:
		_sync_local_body_item()
	if name_tag != null:
		_name_tag_rest_y = character.visual_height() + 0.12
		if is_in_vehicle():
			character.visible = false
			_place_vehicle_name_tag()
		else:
			name_tag.position.y = _name_tag_rest_y
	_apply_armor()
	_apply_stowed()


## Creator confirm. Puts this tenant on the customizable body (the look's
## body type) with [param look]. [param outfit]: the creator's starter pieces
## (comma-separated ids, [method server_wear_starter]).
func choose_look(look: Dictionary, outfit: String = "") -> void:
	var json := CharacterLook.to_json(look)
	if NetUtil.is_server(self):
		_server_set_look(json)
		server_wear_starter(outfit)
		return
	_rpc_choose_look.rpc_id(NetUtil.SERVER_ID, json, outfit)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_choose_look(json: String, outfit: String) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	if json.length() > 2048 or outfit.length() > 256:
		return
	_server_set_look(CharacterLook.to_json(CharacterLook.from_json(json)))
	# A client's own request dresses bare slots only: re-sending the look with
	# another starter piece used to push the worn one into the bag every time.
	for id: StringName in ClothingShop.starter_ids(outfit):
		var item := ItemDB.get_item(id)
		if item != null and worn_id(int(item.armor_slot)) == "":
			server_wear_new(id)


## Server: the creator's free starter pieces go on ([constant
## ClothingCatalog.STARTER] ids only, [method ClothingCatalog.starter_ids]).
## A slot already wearing that piece is left alone; a different piece goes
## back in the bag as when buying ([method server_wear_new]).
func server_wear_starter(outfit: String) -> void:
	if not NetUtil.is_server(self):
		return
	for id: StringName in ClothingShop.starter_ids(outfit):
		var item := ItemDB.get_item(id)
		if worn_id(int(item.armor_slot)) != String(id):
			server_wear_new(id)


func _server_set_look(json: String) -> void:
	appearance = json
	body_model = CharacterLook.model_for(CharacterLook.from_json(json))
	refresh_character_visuals()
	if WorldRuntime.current != null:
		WorldRuntime.current.broadcast_character_look(self)
	elif is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_refresh_character_visuals.rpc(json)
	if SaveGame != null:
		SaveGame.capture_peer(peer_id)
		SaveGame.save_soon()


## Finish-customization helper. Rebuilds the rig and paints the look even
## when MultiplayerSynchronizer already wrote the same strings.
func apply_replicated_look(model: String, json: String) -> void:
	if not json.is_empty() and appearance != json:
		appearance = json
	if not model.is_empty() and body_model != model:
		body_model = model
	refresh_character_visuals()


func refresh_character_visuals() -> void:
	if not is_inside_tree():
		return
	_visual_refresh_queued = false
	if is_node_ready():
		_apply_body_model()
		# Property sync can apply the JSON a frame before the custom
		# rig exists. Paint again once the swap has settled.
		_queue_visual_refresh()
	else:
		_queue_visual_refresh()


## Every peer rebuilds this body. Property sync alone can paint the look
## before the custom rig exists, so the confirm also asks for a refresh.
@rpc("any_peer", "call_local", "reliable")
func _rpc_refresh_character_visuals(json: String) -> void:
	if not NetUtil.from_server(self):
		return
	apply_replicated_look(CharacterLook.model_for(CharacterLook.from_json(json)), json)


func _queue_visual_refresh() -> void:
	if not is_inside_tree() or _visual_refresh_queued:
		return
	_visual_refresh_queued = true
	call_deferred("_flush_visual_refresh")


func _flush_visual_refresh() -> void:
	_visual_refresh_queued = false
	if is_node_ready():
		_apply_body_model()


# --------------------------------------------------------------------------
# Input
# --------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not is_local:
		return
	if event.is_echo():
		return
	if event.is_action_pressed(&"ping") and UIManager.gameplay_has_focus() and not _dead \
			and not _ping_shadowed(event):
		request_ping()
		get_viewport().set_input_as_handled()
		return
	if _dead or _downed:
		_handle_spectate_input(event)
		return
	if _ragdolling:
		return

	if event is InputEventMouseMotion and _can_look():
		var motion := event as InputEventMouseMotion
		if _look_by(look_pixels(motion), GameConfig.mouse_sensitivity,
				GameConfig.vehicle_camera_sensitivity, GameConfig.invert_look_y):
			get_viewport().set_input_as_handled()
		return

	# On the skateboard: use / crouch step off; views, drops and aiming wait.
	if skate != null and skate.handle_input(event):
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed(&"toggle_inventory"):
		# At a shelf, cabinet, fridge or safe: its storage window ([NearbyStorage]).
		var near := NearbyStorage.pick(self)
		if near != null:
			near.request_key_open()
		else:
			UIManager.toggle_inventory()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed(&"toggle_phone"):
		UIManager.toggle_phone()
		get_viewport().set_input_as_handled()
		return

	# On its roof or side and stopped: anyone aboard flips it back onto its
	# wheels (T / B). Wedged nose and tail in the map: the same key sends it to
	# the crib with everyone aboard. Otherwise the key keeps its on-foot meaning.
	if is_in_vehicle() and _vehicle != null and UIManager.gameplay_has_focus() \
			and event.is_action_pressed(&"car_flip"):
		if _vehicle.can_flip_upright():
			_vehicle.request_flip_upright(self)
			get_viewport().set_input_as_handled()
			return
		if _vehicle.can_respawn_at_garage(self):
			_vehicle.request_garage_respawn(self)
			get_viewport().set_input_as_handled()
			return

	# I'm Stuck from the seat (P / D-pad left), driver or passenger: the pause
	# menu's I'm Stuck, same rules and cooldown ([method press_unstuck]).
	if is_in_vehicle() and _vehicle != null and UIManager.gameplay_has_focus() \
			and event.is_action_pressed(&"car_unstuck"):
		press_unstuck()
		get_viewport().set_input_as_handled()
		return

	if is_driving() and _vehicle != null and UIManager.gameplay_has_focus():
		if event.is_action_pressed(&"car_horn"):
			_vehicle.request_honk()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed(&"car_siren") and _vehicle.has_siren():
			_vehicle.request_toggle_siren()
			get_viewport().set_input_as_handled()
			return
		# The wheel (LB / RB) changes the song behind the wheel, never the
		# quick slot.
		var skip := radio_skip_step(event)
		if skip != 0:
			_vehicle.request_radio_skip(skip)
			get_viewport().set_input_as_handled()
			return
		# On a controller the triggers drive (gas / brake), never horn or siren.
		if Pad.is_pad_event(event) and (event.is_action(&"drive_gas") or event.is_action(&"drive_brake")):
			get_viewport().set_input_as_handled()
			return

	# In build mode X is destroy mode ([StoreBuildController]), never the holster.
	if event.is_action_pressed(&"holster_weapon") and UIManager.gameplay_has_focus() \
			and can_holster() and not is_store_building():
		request_toggle_holster()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed(&"toggle_map"):
		UIManager.toggle_map()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed(&"toggle_camera") and UIManager.gameplay_has_focus():
		_toggle_camera_mode()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed(&"interact") and UIManager.gameplay_has_focus():
		if _interact_has_target():
			_interact_used_ms = Time.get_ticks_msec()
		if is_drawing_board():
			end_draw_board()
			get_viewport().set_input_as_handled()
			return
		if is_sitting():
			try_stand()
			get_viewport().set_input_as_handled()
			return
		if is_in_vehicle():
			try_exit_vehicle()
			get_viewport().set_input_as_handled()
			return
		if is_playing_billiards():
			try_leave_billiards()
			get_viewport().set_input_as_handled()
			return
		# Pushing a cart: an E prompt under the crosshair keeps E, else let go.
		if is_pushing_cart() and cart.handle_local_e(self):
			get_viewport().set_input_as_handled()
			return
		# Something in the hands: E mounts it, uses the E prompt under the
		# crosshair, or sets it down ([method _carry_interact]).
		if _carry_interact():
			get_viewport().set_input_as_handled()
			return
		# E on a hands-only prop (printer, money bag, clutter): hold it, even
		# with a weapon drawn (it holsters itself until the hands are free).
		var grab_target := carry.e_grab_target()
		if grab_target != null and carry.try_grab_with_e(grab_target):
			get_viewport().set_input_as_handled()
			return
		if grab_target == null:
			# An empty socket in an open cabinet, drawer or shelf: E opens
			# its storage window beside the bag.
			if not is_instance_valid(interaction.focused) and open_storage_at_aim():
				get_viewport().set_input_as_handled()
				return
			interaction.try_interact()
		get_viewport().set_input_as_handled()
		return

	if not UIManager.gameplay_has_focus():
		return

	if is_playing_blackjack():
		# The buttons live on the HUD (BlackjackHud); Space is the main one.
		var table := current_seat()
		if event.is_action_pressed(&"jump"):
			table.call(&"client_play")
		elif event.is_action_pressed(&"hotbar_next"):
			table.call(&"client_bet_step", 1)
		elif event.is_action_pressed(&"hotbar_prev"):
			table.call(&"client_bet_step", -1)
		get_viewport().set_input_as_handled()
		return

	if is_playing_roulette():
		# Clicks and the wheel land on RouletteHud; Space is READY.
		var wheel := current_seat()
		if event.is_action_pressed(&"jump"):
			wheel.call(&"client_ready")
		elif event.is_action_pressed(&"hotbar_next"):
			wheel.call(&"client_chip_step", 1)
		elif event.is_action_pressed(&"hotbar_prev"):
			wheel.call(&"client_chip_step", -1)
		get_viewport().set_input_as_handled()
		return

	if is_playing_billiards():
		if event is InputEventMouseButton \
				and billiards_table.call(&"consume_button", event as InputEventMouseButton):
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed(&"toggle_build") or event.is_action_pressed(&"drop_item"):
			get_viewport().set_input_as_handled()
			return

	# A pile off a shop shelf in the hands: the wheel takes one more off the
	# shelf (up) or puts one back (down), never a quick slot or the zoom.
	var wheel_up := event.is_action_pressed(&"hotbar_prev")
	if (wheel_up or event.is_action_pressed(&"hotbar_next")) and carry.holds_shelf_stack() \
			and not builder.is_building() and not is_store_building():
		carry.request_stack(1 if wheel_up else -1)
		get_viewport().set_input_as_handled()
		return

	if _chase_camera_active() and event is InputEventMouseButton:
		var wheel := event as InputEventMouseButton
		if wheel.pressed and (wheel.button_index == MOUSE_BUTTON_WHEEL_UP \
				or wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var direction := -1.0 if wheel.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
			var ticks := absf(wheel.factor) if absf(wheel.factor) > 0.01 else 1.0
			_third_person_zoom = clampf(
				_third_person_zoom + THIRD_PERSON_ZOOM_STEP * direction * ticks,
				THIRD_PERSON_ZOOM_MIN, THIRD_PERSON_ZOOM_MAX)
			get_viewport().set_input_as_handled()
			return

	if event.is_action_pressed(&"car_radio") and is_in_vehicle() and _vehicle != null:
		_vehicle.request_toggle_radio()
		get_viewport().set_input_as_handled()
		return

	if store_build != null and store_build.handle_input(event):
		get_viewport().set_input_as_handled()
		return

	if CarryController.BODY_DRAG_ENABLED and event.is_action_pressed(&"drag_body"):
		_request_drag()
		get_viewport().set_input_as_handled()
		return

	# Placing from build mode: the scroll wheel turns the ghost instead of
	# switching quick slots.
	if builder.is_building() and (event.is_action_pressed(&"hotbar_next") \
			or event.is_action_pressed(&"hotbar_prev")):
		builder.rotate_step(1.0 if event.is_action_pressed(&"hotbar_prev") else -1.0)
		get_viewport().set_input_as_handled()
		return

	for i in Inventory.HOTBAR_SIZE:
		if event.is_action_pressed(&"hotbar_%d" % (i + 1)):
			# The selected slot's key takes a holstered item back out (like X).
			if i == inventory.selected_index and is_weapon_holstered():
				request_toggle_holster()
			elif not _deny_slot_change():
				inventory.request_select(i)
				# A slot's own key is a deliberate pick: its put-away item
				# comes out (the wheel keeps it away).
				if inventory.selected_index == i and is_weapon_holstered():
					request_toggle_holster()
			get_viewport().set_input_as_handled()
			return

	if event.is_action_pressed(&"hotbar_next"):
		if not _deny_slot_change():
			inventory.request_select(wrapi(inventory.selected_index + 1, 0, Inventory.HOTBAR_SIZE))
	elif event.is_action_pressed(&"hotbar_prev"):
		if not _deny_slot_change():
			inventory.request_select(wrapi(inventory.selected_index - 1, 0, Inventory.HOTBAR_SIZE))
	elif event.is_action_pressed(&"drop_item"):
		# A shopping cart at the counter: G unloads it. While pushing, G
		# does nothing else.
		if not carry.is_carrying() and ShoppingCart.try_unload(self):
			get_viewport().set_input_as_handled()
			return
		# Aiming into an open drawer or cabinet: G puts it away there.
		var shelf := stash_target()
		if shelf != null:
			request_stash(shelf)
		# Anything in the hands: G throws it, and food shown in the hand
		# throws one unit. Otherwise G drops one of the selected stack (guns,
		# armor, kits are not held as a prop).
		elif carry.is_carrying() and not carry.is_dragging_body():
			carry.request_throw()
		elif not request_food_out(true):
			inventory.request_drop(inventory.selected_index, 1)
	elif event.is_action_pressed(&"use_item"):
		if is_driving() and _vehicle != null:
			_vehicle.request_honk()
			get_viewport().set_input_as_handled()
			return
		_request_use()
	elif event.is_action_pressed(&"alt_use_item"):
		if is_driving() and _vehicle != null and _vehicle.has_siren():
			_vehicle.request_toggle_siren()
			get_viewport().set_input_as_handled()
			return
		if is_drawing_board():
			get_viewport().set_input_as_handled()
			return
		# RMB backs out of a build-menu placement.
		if builder.is_building():
			builder.cancel_build()
			get_viewport().set_input_as_handled()
			return
		# Something in the hands. A held prop: E places it, so RMB only
		# pockets a paid pocket item, or puts unpaid shelf goods back on
		# their shelf. A quick-slot pan still sets down (or mounts) on RMB.
		# LMB is the throw.
		if carry.is_carrying() and not carry.is_dragging_body():
			if not carry.is_holding_proxy():
				if not carry.request_put_back():
					carry.request_pocket()
			elif not builder.handle_carried_place():
				carry.request_set_down()
			get_viewport().set_input_as_handled()
			return
		# A shopping cart (pushed, or under the crosshair): RMB looks inside.
		if ShoppingCart.try_look_inside(self):
			get_viewport().set_input_as_handled()
			return
		# Food or a drink in the hand: RMB puts one in the open microwave
		# under the ghost, else sets one down.
		if slot_food() != null and (builder.handle_carried_place() or request_food_out(false)):
			get_viewport().set_input_as_handled()
			return
		# Small gear under the crosshair (pots, lamps, splitters): RMB puts it
		# back in the bag. A cable on it is unplugged first; a drawn gun aims.
		var drawn := drawn_weapon()
		if (drawn == null or not drawn.is_gun()) and not is_in_vehicle() and not is_sitting() \
				and not CircuitNet.alt_would_unplug(self) and builder.try_quick_pickup():
			get_viewport().set_input_as_handled()
			return
		if CircuitNet.handle_alt_use(self):
			get_viewport().set_input_as_handled()


## Local E with something in the hands (not a dragged body). True when E was
## used here. A valid mount ghost first (printer on a rack shelf, pan on a
## burner, food in an open microwave). Then a held prop: an E prompt under
## the crosshair (door, vendor, rack) keeps E, else E sets it down. The E
## that just grabbed it never sets it down. Quick-slot pans, and food shown
## in the hand, fall through to the normal E unless they mount.
func _carry_interact() -> bool:
	if carry == null or carry.is_dragging_body():
		return false
	if not carry.is_carrying():
		return slot_food() != null and _mount_on_e()
	if carry.holds_hands_only() and carry.e_place_blocked():
		return true
	if _mount_on_e():
		return true
	if not carry.e_sets_down():
		return false
	return carry.request_set_down()


## Local E: mount what is in the hands on the green ghost (food in an open
## microwave, a pan on a burner). One press is one action: E reaches both
## this player and UIManager's fallback, so a press that already fired a
## prompt (the steak taken out of the microwave) never also mounts (the host
## frees the steak at once, so the socket looked free and a steak went
## straight back in), and a mount spends the press so the fallback cannot
## also fire the prompt under the crosshair.
func _mount_on_e() -> bool:
	if builder == null or (interaction != null and interaction.press_used()):
		return false
	if not builder.handle_carried_place():
		return false
	if interaction != null:
		interaction.consume_press()
	return true


func _request_use() -> void:
	if _ragdolling or is_in_vehicle() or is_drawing_board() or is_playing_billiards():
		return
	# Seated (chair, couch, bench, bed): LMB only eats, drinks or smokes.
	if is_sitting():
		_request_seated_use()
		return
	# Build mode placement or destroy mode own LMB until they are left.
	if builder.destroy_mode or builder.is_building():
		builder.handle_use()
		return
	# A hands-only prop in the hands: LMB throws it.
	if carry.handle_use():
		return
	# The skateboard in the quick slot: LMB steps on.
	if skate != null and skate.handle_use():
		return
	if CircuitNet.handle_use(self):
		return
	# Hold what is under the crosshair in the hands (the quick slot item hides).
	# With the hands full this falls through to the held item.
	if carry.try_grab():
		return
	# Both hands on a cart: LMB only takes shelf goods into it (above).
	if is_pushing_cart():
		return
	if builder.handle_use():
		return
	if drill != null and drill.handle_use():
		return
	if _request_throw():
		return
	if combat.handle_use():
		return
	# A holstered item does nothing (no eating, pouring, planting, lighting).
	if is_weapon_holstered():
		return
	if CanabisActions.handle_use(self):
		return
	if GasCan.handle_use(self):
		return
	var item := inventory.selected_item()
	if item == null:
		return
	# A pan or pot floating out of the quick slot has nothing to "use": LMB
	# throws it, like any prop.
	if carry.is_holding_proxy():
		carry.request_throw()
		return
	if item.use_action == ItemData.UseAction.SMOKE:
		_request_smoke()
		return
	if item.use_action == ItemData.UseAction.CONSUME:
		_request_consume()
		return
	if item.is_armor():
		request_toggle_armor(item.id, inventory.selected_index)
		return
	hand.play_use()
	if NetUtil.is_server(self):
		server_use_selected()
	else:
		_rpc_use_selected.rpc_id(1)


## LMB on a seat: the quick slot's food, drink or cigarettes go exactly as
## standing ([method _request_consume], [method _request_smoke]). Nothing is
## grabbed, built, thrown, fired or poured from a seat. Car seats never get
## here ([method _request_use]); casino tables keep their own input.
func _request_seated_use() -> void:
	if inventory == null or is_weapon_holstered():
		return
	var item := inventory.selected_item()
	if item == null:
		return
	if item.is_smoke():
		_request_smoke()
	elif item.is_consume():
		_request_consume()


## [F]: start dragging the corpse in front of you, or let go of it.
func _request_drag() -> void:
	if _ragdolling or is_in_vehicle() or is_sitting() or is_drawing_board() or is_playing_billiards():
		return
	if carry.is_dragging_body():
		carry.request_release()
		return
	if not carry.is_carrying() and not is_pushing_cart():
		carry.try_grab_ragdoll()


func _request_throw() -> bool:
	if inventory == null:
		return false
	var item := inventory.selected_item()
	if item == null or not item.is_throwable() or is_weapon_holstered():
		return false
	var now := Time.get_ticks_msec() * 0.001
	if now < _grenade_ready_at:
		return true
	_grenade_ready_at = now + maxf(0.35, item.attack_cooldown)
	if hand != null:
		hand.play_use()
	if NetUtil.is_server(self):
		_server_throw(item)
	else:
		_rpc_throw.rpc_id(1)
	return true


@rpc("any_peer", "call_remote", "reliable")
func _rpc_throw() -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	var item := inventory.selected_item() if inventory != null else null
	if item == null or not item.is_throwable() or is_weapon_holstered():
		return
	var now := Time.get_ticks_msec() * 0.001
	if now < _grenade_ready_at:
		return
	_grenade_ready_at = now + maxf(0.35, item.attack_cooldown)
	_server_throw(item)


func _server_throw(item: ItemData) -> void:
	if inventory == null or item == null or not item.is_throwable():
		return
	if is_instance_valid(slot_proxy) and slot_proxy.item_id == item.id:
		var proxy := slot_proxy
		if carry != null and carry.holding == proxy:
			carry.take_holding()
		discard_slot_proxy(proxy)
	if inventory.take_one(item.id, inventory.selected_index).is_empty():
		return
	var forward := aim_direction()
	if forward.length_squared() < 0.0001:
		forward = -global_basis.z
	var origin := aim_origin() + forward * 0.55
	var speed := item.projectile_speed if item.projectile_speed > 1.0 else 16.0
	var radius := item.blast_radius if item.blast_radius > 0.2 else 4.5
	WorldRuntime.spawn_grenade(origin, forward * speed + velocity, item.fuse_seconds,
		item.damage, radius, item.knockback, peer_id)


# --------------------------------------------------------------------------
# Crafting bench (client requests go through the spawned player so they still
# arrive when the bench itself is a static node inside the SubViewport)
# --------------------------------------------------------------------------

## [param count] > 1: a batch on the tabletop ([method CraftingTable.request_craft]).
func request_bench_craft(station_path: NodePath, recipe_id: StringName, count: int = 1) -> void:
	if NetUtil.is_server(self):
		_server_bench_craft(station_path, recipe_id, count)
	else:
		_rpc_bench_craft.rpc_id(1, station_path, recipe_id, count)


func request_bench_take(station_path: NodePath) -> void:
	if NetUtil.is_server(self):
		_server_bench_take(station_path)
	else:
		_rpc_bench_take.rpc_id(1, station_path)


func request_bench_smelt(station_path: NodePath) -> void:
	if NetUtil.is_server(self):
		_server_bench_smelt(station_path)
	else:
		_rpc_bench_smelt.rpc_id(1, station_path)


func request_bench_refund(station_path: NodePath) -> void:
	if NetUtil.is_server(self):
		_server_bench_refund(station_path)
	else:
		_rpc_bench_refund.rpc_id(1, station_path)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_bench_craft(station_path: NodePath, recipe_id: StringName, count: int = 1) -> void:
	if NetUtil.is_server(self) and multiplayer.get_remote_sender_id() == peer_id:
		_server_bench_craft(station_path, recipe_id, count)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_bench_take(station_path: NodePath) -> void:
	if NetUtil.is_server(self) and multiplayer.get_remote_sender_id() == peer_id:
		_server_bench_take(station_path)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_bench_smelt(station_path: NodePath) -> void:
	if NetUtil.is_server(self) and multiplayer.get_remote_sender_id() == peer_id:
		_server_bench_smelt(station_path)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_bench_refund(station_path: NodePath) -> void:
	if NetUtil.is_server(self) and multiplayer.get_remote_sender_id() == peer_id:
		_server_bench_refund(station_path)


func _server_bench_craft(station_path: NodePath, recipe_id: StringName, count: int = 1) -> void:
	var table := _resolve_bench(station_path)
	if table == null:
		push_bench_event("rejected", "No crafting bench nearby.", &"", 0.0, &"", 0, station_path)
		return
	table._server_craft(recipe_id, peer_id, count)


func _server_bench_take(station_path: NodePath) -> void:
	var table := _resolve_bench(station_path)
	if table == null:
		return
	table._server_take(peer_id)


func _server_bench_smelt(station_path: NodePath) -> void:
	var table := _resolve_bench(station_path)
	if table == null:
		return
	table._server_smelt(peer_id)


func _server_bench_refund(station_path: NodePath) -> void:
	var table := _resolve_bench(station_path)
	if table == null:
		return
	table._server_refund(peer_id)


func _resolve_bench(station_path: NodePath) -> CraftingTable:
	if get_tree() == null:
		return null
	var node := get_tree().root.get_node_or_null(station_path)
	var table := node as CraftingTable
	# The named bench only from beside it (a client named any bench on the
	# map); farther off, the nearest one in reach as for a stale path.
	if table != null and not table.has_meta(&"build_ghost") \
			and global_position.distance_to(table.global_position) <= 8.0:
		return table
	var best: CraftingTable = null
	var best_d := 8.0
	for candidate: Node in get_tree().get_nodes_in_group(&"crafting_station"):
		if candidate.has_meta(&"build_ghost"):
			continue
		var other := candidate as CraftingTable
		if other == null:
			continue
		var d := global_position.distance_to(other.global_position)
		if d < best_d:
			best_d = d
			best = other
	return best


func push_bench_event(kind: String, reason: String, recipe_id: StringName,
		duration: float, item_id: StringName, count: int, station_path: NodePath) -> void:
	if is_local:
		_apply_bench_event(kind, reason, recipe_id, duration, item_id, count, station_path)
		return
	if peer_id == NetUtil.SERVER_ID:
		return
	_rpc_bench_event.rpc_id(peer_id, kind, reason, recipe_id, duration, item_id, count, station_path)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_bench_event(kind: String, reason: String, recipe_id: StringName,
		duration: float, item_id: StringName, count: int, station_path: NodePath) -> void:
	if not NetUtil.from_server(self):
		return
	_apply_bench_event(kind, reason, recipe_id, duration, item_id, count, station_path)


func _apply_bench_event(kind: String, reason: String, recipe_id: StringName,
		duration: float, item_id: StringName, count: int, station_path: NodePath) -> void:
	var table := _resolve_bench(station_path)
	if table == null:
		if kind == "rejected":
			UIManager.toast(reason, UIManager.ToastKind.ERROR)
		return
	table.apply_net_event(kind, reason, recipe_id, duration, item_id, count)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_use_selected() -> void:
	if NetUtil.is_server(self) and multiplayer.get_remote_sender_id() == peer_id:
		server_use_selected()


func server_use_selected() -> void:
	if not NetUtil.is_server(self):
		return
	var id := inventory.selected_item_id()
	var item := ItemDB.get_item(id)
	if item == null or is_weapon_holstered():
		return
	match item.use_action:
		ItemData.UseAction.CONSUME:
			_server_consume_item(id)
		ItemData.UseAction.SWING:
			_feedback.rpc(&"swing", item.display_name)
		_:
			pass


## The toast after eating or drinking [param label] (food and drinks alike).
static func consumed_text(label: String) -> String:
	return "Consumed %s" % label


@rpc("any_peer", "call_local", "reliable")
func _feedback(kind: StringName, label: String) -> void:
	if not NetUtil.from_server(self):
		return
	match kind:
		&"consume":
			Sfx.play_at(EAT_SOUND, self, -6.0, randf_range(0.95, 1.05))
			if is_local:
				UIManager.toast(consumed_text(label), UIManager.ToastKind.GOOD, 1.6)
		&"swing":
			Sfx.play_at(&"place", self, -14.0, 1.3)
		&"armor_broke":
			# The lockpick snap, lower: a plate giving out.
			Sfx.play_at(&"card_deal", self, -2.0, 0.55)
			if is_local:
				UIManager.toast("Your %s broke." % label, UIManager.ToastKind.WARN, 2.4)
		&"sick":
			Sfx.play_at(EAT_SOUND, self, -6.0, randf_range(0.95, 1.05))
			Sfx.play_at(&"retch", self, -8.0, 0.9)
			if is_local:
				# The item's name in lower case ("raw steak"); it translates on its own.
				var food := label.to_lower()
				if not food.begins_with("raw "):
					food = "raw %s" % food  # NO_TRANSLATE
				UIManager.toast("Consumed %s. You feel sick..." % food, UIManager.ToastKind.WARN, 3.0)
				sickness.start()
	if is_local:
		head.add_trauma(0.14)


## Every peer: a snack or drink started its buffs ([FoodBuffs]).
@rpc("any_peer", "call_local", "reliable")
func _rpc_buff(item_id: StringName) -> void:
	if not NetUtil.from_server(self):
		return
	buffs.apply(item_id)
	if is_local:
		for line: String in FoodBuffs.describe(item_id):
			UIManager.toast(line, UIManager.ToastKind.GOOD, 2.2)


## Owning client: the sickness reached the vomit. Every peer sees the spray.
func broadcast_vomit() -> void:
	if not is_local:
		return
	if multiplayer.multiplayer_peer != null:
		_rpc_vomit.rpc()
	else:
		_rpc_vomit()


@rpc("any_peer", "call_local", "reliable")
func _rpc_vomit() -> void:
	var sender := multiplayer.get_remote_sender_id()
	if sender != 0 and sender != peer_id:
		return
	var fx_root := WorldRuntime.current.local_fx if WorldRuntime.current != null else null
	var forward := -global_basis.z
	var mouth := global_position + Vector3.UP * 1.5 + forward * 0.25
	FoodSickness.spawn_vomit(fx_root if fx_root != null else get_parent() as Node3D, mouth, forward)
	Sfx.play_at(&"vomit", self, -4.0)


# --------------------------------------------------------------------------
# Simulation
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if is_local:
		_tick_pad_look(delta)
	# Freed, or (a client's copy) despawned and waiting to be freed: its
	# transform reads were engine errors every frame until then.
	if _vehicle_id != 0 and (not is_instance_id_valid(_vehicle_id) or not _vehicle.is_inside_tree()):
		_car_vanished()
	if not is_local:
		_draw_guard_left -= delta
		if _draw_guard_left <= 0.0:
			_draw_guard_left = DRAW_GUARD_SECONDS
			_tick_draw_guard()
	if is_in_vehicle():
		# A car another peer drives moves in render frames; keep the hidden
		# seated body on it on the same clock.
		if _vehicle.remote_smoothed():
			if not is_local:
				PhysicsUtil.set_render_driven(self, true)
			global_position = _vehicle.global_position
		_place_vehicle_name_tag()
	if is_local and is_in_vehicle():
		_apply_vehicle_camera()
		# The chase camera carries the first-person rig: whatever showed the
		# hand meanwhile, the seat's view mode hides it again.
		if hand != null and hand.visible:
			_apply_view_mode()
	if _view_in_frames():
		if head != null and _head_live:
			head.update_motion(delta, _head_speed, _head_grounded)
		# After the head: the body views hold it still.
		_tick_inventory_camera(delta)
		if _ragdolling and character != null:
			if _spectating:
				_tick_spectate_cam(delta)
			elif _dead:
				_tick_death_cam(delta)


# --------------------------------------------------------------------------
# Physics interpolation, local body
# --------------------------------------------------------------------------
# Every other body moved in physics ticks is drawn interpolated by the engine
# (see PhysicsUtil). This one is OFF: its yaw follows the mouse every rendered
# frame and must show at once, not blended toward the last tick. Its position
# still only moves in physics ticks, so at the start of each rendered frame the
# body is put where interpolation would draw it (between where the last tick
# started and where it ended) and everything on it follows: camera, hands,
# phone, third-person body. Before the next tick it goes back to the simulated
# position, so physics, the move stream and every tick-time reader see that.
# In a car the hidden body sits on the hull and the chase camera follows the
# drawn car, so this stays out of it. The head bob and the death / spectate
# cameras run in rendered frames too ([method _view_in_frames]). With the
# project setting off, none of this runs.

func _bind_view_smoothing() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_view_prev = global_position
	var tree := get_tree()
	if not tree.physics_frame.is_connected(_view_settle):
		tree.physics_frame.connect(_view_settle)
		tree.process_frame.connect(_view_apply)


func _exit_tree() -> void:
	if NetUtil.is_server(self) and not _window_puts.is_empty():
		_reveal_window_puts()
	var tree := get_tree()
	if tree != null and tree.physics_frame.is_connected(_view_settle):
		_view_settle()
		tree.physics_frame.disconnect(_view_settle)
		tree.process_frame.disconnect(_view_apply)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESET_PHYSICS_INTERPOLATION and is_local:
		_view_settle()


## Local, with physics interpolation on: the view moves in rendered frames.
func _view_in_frames() -> bool:
	return is_local and PhysicsUtil.interpolating(self)


## Start of each physics tick (and on a reset): back on the simulated
## position, which is where this tick starts. A body something else placed
## meanwhile (a teleport from an RPC) keeps that position.
func _view_settle() -> void:
	if _view_swapped:
		_view_swapped = false
		if _view_untouched():
			global_position = _view_sim
	_view_prev = global_position


## Still on the drawn position this script put it on (nothing placed it since).
func _view_untouched() -> bool:
	return global_position.distance_squared_to(_view_shown) < 0.000001


## Start of each rendered frame: the body drawn between its last two tick
## positions, for this frame's share of the tick. Frames without a tick
## move it on along the same step.
func _view_apply() -> void:
	if not _view_in_frames() or is_in_vehicle():
		_view_settle()
		return
	var sim := global_position
	if _view_swapped:
		if _view_untouched():
			sim = _view_sim
		else:
			# Placed meanwhile: a fresh start there.
			_view_swapped = false
			_view_prev = sim
	if _view_prev.distance_squared_to(sim) > VIEW_SNAP * VIEW_SNAP:
		# Moved further than any walk or fall in one tick: placed by code that
		# did not reset interpolation. Show it there, never in between.
		_view_prev = sim
	var shown := _view_prev.lerp(sim, Engine.get_physics_interpolation_fraction())
	if shown == sim:
		if _view_swapped:
			_view_swapped = false
			global_position = sim
		return
	_view_sim = sim
	_view_shown = shown
	_view_swapped = true
	global_position = shown


## Camera feel (bob, sway, shake) for this tick's gait: stepped with the tick,
## or in rendered frames with the view (see [method _view_in_frames]).
func _head_motion(delta: float, speed_ratio: float, grounded: bool) -> void:
	_head_speed = speed_ratio
	_head_grounded = grounded
	_head_live = true
	if head != null and not _view_in_frames():
		head.update_motion(delta, speed_ratio, grounded)


func _physics_process(delta: float) -> void:
	var on_foot := false
	_head_live = false
	if is_local and skate != null:
		skate.guard()
	if is_sitting():
		_tick_seated(delta)
	elif is_in_vehicle():
		_tick_vehicle_occupant(delta)
	elif _ragdolling:
		_tick_ragdoll(delta)
	elif is_local:
		if skate != null and skate.is_riding():
			skate.simulate(delta)
		else:
			_simulate_local(delta)
			on_foot = true
	else:
		_follow_network(delta)
	if _downed:
		_tick_bleed(delta)
	if is_local and not on_foot:
		_tick_footsteps(0.0, false)
		_crouch_latched = false
		_sprint_latched = false
	if is_local and _floor_guard_t > 0.0:
		_tick_floor_guard(delta)
	if is_local:
		_tick_pistol_view()
		_update_gun_aim()
		if not _view_in_frames():
			_tick_inventory_camera(delta)
		if not _inventory_view and not is_in_vehicle() and not is_dead() \
				and not (skate != null and skate.owns_camera()):
			_apply_active_camera()

	if NetUtil.is_server(self):
		_tick_survival(delta)
		_tick_void_guard(delta)


func _fp_guns() -> Array[PistolViewmodel]:
	var views: Array[PistolViewmodel] = []
	if pistol_view != null:
		views.append(pistol_view)
	if shotgun_view != null:
		views.append(shotgun_view)
	if rifle_view != null:
		views.append(rifle_view)
	for view: PistolViewmodel in extra_gun_views:
		if is_instance_valid(view):
			views.append(view)
	return views


## Puts another first-person gun view on the camera (a mod gun): it equips,
## fires, reloads and holsters like the game's own ([method _fp_guns]).
func add_gun_view(view: PistolViewmodel) -> void:
	if view == null or extra_gun_views.has(view):
		return
	if view.get_parent() == null:
		camera.add_child(view)
	extra_gun_views.append(view)
	if not view.holster_finished.is_connected(_on_view_holster_finished):
		view.holster_finished.connect(_on_view_holster_finished)


func _tick_pistol_view() -> void:
	if _dead or _spectating:
		return
	var moving := Vector2(velocity.x, velocity.z).length() > 0.45
	for view: PistolViewmodel in _fp_guns():
		if view.is_equipped():
			view.set_moving(moving)
	if not UIManager.gameplay_has_focus() or is_playing_billiards():
		return
	_tick_auto_fire()
	if not Input.is_action_just_pressed(&"reload") or _reload_is_interact():
		return
	if builder != null and builder.is_previewing():
		return
	if combat != null:
		combat.handle_reload()


## Full-auto guns: the press fires through [method _request_use]; holding LMB
## keeps firing here. Stops on an empty magazine so it does not click-spam.
func _tick_auto_fire() -> void:
	if combat == null or Input.is_action_just_pressed(&"use_item") \
			or not Input.is_action_pressed(&"use_item"):
		return
	var item := drawn_weapon()
	if item == null or not item.automatic or not item.is_gun():
		return
	if item.uses_magazine() and magazine_rounds(item.id) < maxi(1, item.ammo_per_shot):
		return
	if _ragdolling or is_in_vehicle() or is_sitting() or carry.is_carrying():
		return
	if builder.destroy_mode or builder.is_building() or is_store_building():
		return
	combat.handle_use()


func _update_gun_aim() -> void:
	if hand == null:
		return
	var want := false
	if not _ragdolling and not is_in_vehicle() and not is_sitting() \
			and not is_drawing_board() and not is_playing_billiards() \
			and UIManager.gameplay_has_focus():
		var item := drawn_weapon()
		if item != null and item.is_gun() and Input.is_action_pressed(&"alt_use_item") \
				and not is_store_building():
			if carry == null or not carry.is_carrying():
				if builder == null or not builder.is_previewing():
					if not CircuitNet.would_consume_alt(self):
						want = true
	hand.set_aiming(want)
	for view: PistolViewmodel in _fp_guns():
		view.set_aiming(want)


func _simulate_local(delta: float) -> void:
	var has_focus := UIManager.gameplay_has_focus()
	# The phone keeps the mouse free but still lets the player walk.
	var move_focus := UIManager.movement_has_focus()
	if has_focus:
		CanabisActions.tick_local(self, delta)
	GasCan.tick_local(self, has_focus)
	var input_dir := Vector2.ZERO
	var cue_locked := _billiards_aim and is_playing_billiards()
	if move_focus and not cue_locked:
		input_dir = Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")

	var wants_crouch := move_focus and Input.is_action_pressed(&"crouch") and not cue_locked
	if GameConfig.crouch_toggle:
		wants_crouch = _tick_crouch_latch(move_focus and not cue_locked) and not cue_locked
	else:
		_crouch_latched = false
	if _lockpick_view or crouch_hold:
		wants_crouch = true
	_set_crouching(wants_crouch)

	var target_speed := crouch_speed if _crouching else walk_speed
	_drop_stale_cart()
	var pushing := is_pushing_cart()
	var sprint_on := Input.is_action_pressed(&"sprint") or Pad.sprint_latched
	if GameConfig.sprint_toggle:
		sprint_on = _tick_sprint_latch(move_focus and not cue_locked and not pushing, input_dir)
	else:
		_sprint_latched = false
	if move_focus and sprint_on and not _crouching \
			and not cue_locked and not pushing:
		target_speed = sprint_speed
	target_speed *= GameState.move_speed_multiplier() * dev_speed_multiplier
	target_speed *= sickness.speed_multiplier()
	target_speed *= buffs.speed_multiplier()
	if hunger <= 0.0:
		target_speed *= 0.55
	if pushing:
		target_speed = minf(target_speed, ShoppingCart.PUSH_SPEED)

	var direction := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()
	if cue_locked:
		var steer := _billiards_steer(delta)
		direction = steer.normalized()
		target_speed *= steer.length()

	if noclip:
		_simulate_noclip(delta, direction, target_speed, move_focus)
		_tick_footsteps(0.0, false)
		return

	var grounded := is_on_floor()
	if not grounded:
		velocity.y -= _gravity * gravity_scale * delta
		_fall_speed = maxf(_fall_speed, -velocity.y)
	elif move_focus and Input.is_action_just_pressed(&"jump") and not cue_locked and not pushing:
		velocity.y = jump_velocity
		Sfx.play_at(&"jump", self, -16.0)
		head.add_trauma(0.1)

	var accel := acceleration if grounded else air_acceleration
	var planar := Vector3(velocity.x, 0.0, velocity.z)
	if direction.length_squared() > 0.01:
		var target := direction * target_speed
		planar = planar.move_toward(target, accel * target_speed * delta)
	elif grounded:
		planar = planar.move_toward(Vector3.ZERO, friction * delta)
	velocity.x = planar.x
	velocity.z = planar.z

	if pushing:
		# The cart's box rides on this body: it stops where the cart stops and
		# never climbs a step ([method ShoppingCart.drive]).
		cart.drive(self, delta)
	else:
		StepMover.try_step(self, delta, max_step_height)
	move_and_slide()

	if grounded and not _was_grounded:
		var impact: float = clampf(_fall_speed / 9.0, 0.0, 1.6)
		if impact > 0.12:
			head.land(impact)
			Sfx.play_at(&"land", self, -14.0 + impact * 6.0)
		_fall_speed = 0.0
	_was_grounded = grounded

	if _inventory_view:
		if head != null:
			head.position = Vector3.ZERO
			head.rotation = Vector3.ZERO
			_head_motion(delta, 0.0, true)
	else:
		var speed_ratio: float = clampf(planar.length() / sprint_speed, 0.0, 1.0)
		head.extra_tilt = sickness.head_tilt()
		_head_motion(delta, speed_ratio, grounded)

	_tick_footsteps(planar.length(), grounded)
	net_position = global_position
	net_yaw = rotation.y
	net_pitch = _pitch
	net_look_yaw = 0.0
	net_state = _classify_state(grounded, planar.length())
	if _lockpick_view:
		net_state = MoveState.CROUCH
	_apply_character_move(planar.length())
	_sync_look_aim(delta)


func _simulate_noclip(delta: float, direction: Vector3, speed: float, has_focus: bool) -> void:
	var vertical := 0.0
	if has_focus:
		vertical += 1.0 if Input.is_action_pressed(&"jump") else 0.0
		vertical -= 1.0 if Input.is_action_pressed(&"crouch") else 0.0
	var fly_dir := camera.global_basis * Vector3(direction.x, 0, 0)
	fly_dir = direction
	var move := (fly_dir * speed * 2.5) + Vector3.UP * vertical * speed * 2.0
	global_position += move * delta
	velocity = Vector3.ZERO
	_head_motion(delta, 0.0, true)
	net_position = global_position
	net_yaw = rotation.y
	net_pitch = _pitch
	net_look_yaw = 0.0
	net_state = MoveState.AIR


func _sync_look_aim(delta: float) -> void:
	if character == null or _ragdolling or is_in_vehicle():
		return
	if is_sitting() or (not is_local and net_state == MoveState.SIT):
		var body_yaw := rotation.y
		var look_off := _sit_look_yaw if is_local else net_look_yaw
		var sit_pitch := _pitch if is_local else net_pitch
		character.set_look_aim(sit_pitch, body_yaw + look_off, body_yaw, false, delta)
		return
	if net_phone or net_skate.x > 0.5:
		character.set_look_aim(0.0, rotation.y, rotation.y, false, delta)
		return
	if _inventory_view:
		character.set_look_aim(0.0, rotation.y, rotation.y, false, delta)
		return
	var pitch := _pitch if is_local else net_pitch
	var look_yaw := rotation.y if is_local else net_yaw
	var moving := net_state == MoveState.WALK or net_state == MoveState.RUN \
		or net_state == MoveState.CROUCH_WALK or net_state == MoveState.AIR
	character.set_look_aim(pitch, look_yaw, rotation.y, moving, delta)


func _apply_character_move(speed: float) -> void:
	if character == null:
		return
	# Every peer: on the board or off it, from the streamed state.
	character.set_skate(SkateController.state_of(net_skate), net_skate.y, net_skate.z)
	# Everyone (local and remote) derives the pose from net_state, so a seated
	# player sits on every screen. The graph blends in / out of it.
	character.set_seated(net_state == MoveState.SIT)
	if net_state == MoveState.SIT:
		character.set_locomotion(0.0)
		return
	if net_phone:
		character.set_locomotion(0.0)
		return
	match net_state:
		MoveState.RUN:
			character.set_locomotion(maxf(speed, sprint_speed))
		MoveState.WALK:
			character.set_locomotion(maxf(speed, walk_speed * 0.55))
		MoveState.CROUCH:
			character.set_locomotion(speed, true)
		MoveState.CROUCH_WALK:
			character.set_locomotion(maxf(speed, crouch_speed * 0.55), true)
		MoveState.AIR:
			character.play_fall()
		_:
			character.set_locomotion(0.0)


func _classify_state(grounded: bool, speed: float) -> int:
	if not grounded:
		return MoveState.AIR
	if _crouching:
		return MoveState.CROUCH_WALK if speed > 0.15 else MoveState.CROUCH
	if speed > sprint_speed * 0.75:
		return MoveState.RUN
	if speed > 0.2:
		return MoveState.WALK
	return MoveState.IDLE


func _follow_network(delta: float) -> void:
	var weight := 1.0 - exp(-16.0 * delta)
	global_position = global_position.lerp(net_position, weight)
	rotation.y = lerp_angle(rotation.y, net_yaw, weight)
	camera_pivot.rotation.x = lerp_angle(camera_pivot.rotation.x, net_pitch, weight)
	var want_look := net_look_yaw if net_state == MoveState.SIT else 0.0
	camera_pivot.rotation.y = lerp_angle(camera_pivot.rotation.y, want_look, weight)
	if skate != null:
		skate.observe(net_skate)
	_apply_character_move(0.0)
	_sync_look_aim(delta)


func is_in_vehicle() -> bool:
	return _vehicle != null and is_instance_valid(_vehicle)


## Guns and illegal goods in hand stay out of sight while driving or riding.
## Police and pedestrians only react to them on foot.
func hides_held_items() -> bool:
	return occupied_vehicle() != null


func current_vehicle() -> Vehicle:
	return occupied_vehicle()


## The car this peer is actually sitting in. Prefers the local mount pointer
## and falls back to [member Vehicle.net_occupants] so server directors still
## see a driver whose body was left at the door. The fallback only answers:
## it never seats the body ([member _vehicle] is set by [method mount_vehicle]
## alone). Writing it here made [method is_in_vehicle] true with no mount, so
## [method Vehicle._sync_late_occupants] skipped the mount: chase camera with
## the first-person hands still up, the body still colliding.
func occupied_vehicle() -> Vehicle:
	if _vehicle != null and is_instance_valid(_vehicle):
		return _vehicle
	# Every NPC and car asks for the viewer position each frame. On foot the
	# answer is "no car", so scan the vehicle group once per frame at most.
	var frame := Engine.get_physics_frames()
	if frame != _vehicle_scan_frame:
		_vehicle_scan_frame = frame
		_vehicle_scan_hit = _find_occupied_vehicle()
	if _vehicle_scan_hit != null and not is_instance_valid(_vehicle_scan_hit):
		_vehicle_scan_hit = null
	return _vehicle_scan_hit


func _find_occupied_vehicle() -> Vehicle:
	if not is_inside_tree() or peer_id == 0:
		return null
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car != null and car.is_occupant(peer_id):
			return car
	return null


func is_driving() -> bool:
	return is_in_vehicle() and _vehicle_driver


## 1 for the next song ([code]car_radio_next[/code]), -1 for the previous,
## 0 for anything else. Only the driver acts on it ([method _unhandled_input]).
static func radio_skip_step(event: InputEvent) -> int:
	if event.is_action_pressed(&"car_radio_next"):
		return 1
	if event.is_action_pressed(&"car_radio_prev"):
		return -1
	return 0


func is_sitting() -> bool:
	return _seat != null and is_instance_valid(_seat)


func is_playing_blackjack() -> bool:
	return is_sitting() and _seat.is_in_group(&"casino_blackjack")


func is_playing_roulette() -> bool:
	return is_sitting() and _seat.is_in_group(&"casino_roulette")


## Seated at a casino game (blackjack, roulette): the cursor is the table's.
func is_at_casino_table() -> bool:
	return is_playing_blackjack() or is_playing_roulette()


## The roulette table's raised view is up: see [member _table_view].
func set_table_view(on: bool) -> void:
	if _table_view == on:
		return
	_table_view = on
	if is_local:
		_apply_view_mode()


func is_drawing_board() -> bool:
	return _whiteboard != null and is_instance_valid(_whiteboard)


func begin_draw_board(board: Node) -> void:
	if board == null or _dead or _ragdolling:
		return
	if is_sitting():
		force_stand()
	if is_in_vehicle():
		return
	_whiteboard = board
	if is_local:
		if interaction != null:
			interaction.set_local(false)
		if builder != null:
			builder.set_local(false)
		if drill != null:
			drill.set_local(false)
		if carry != null:
			carry.set_local(false)
		Sfx.play_ui(&"ui_click", -16.0)


func end_draw_board() -> void:
	var board := _whiteboard
	_whiteboard = null
	if board != null and is_instance_valid(board) and board.has_method("stop_drawer"):
		board.call("stop_drawer", self)
	if is_local:
		if interaction != null:
			interaction.set_local(true)
		if builder != null:
			builder.set_local(true)
		if drill != null:
			drill.set_local(true)
		if carry != null:
			carry.set_local(true)


func is_playing_billiards() -> bool:
	return billiards_table != null and is_instance_valid(billiards_table)


## Set by the table roster on every peer. [param cue_in_hand] is false while
## this player holds the aim lock (the cue is on the table instead).
func set_billiards_state(table: Node, cue_in_hand: bool) -> void:
	if table != null and not is_instance_valid(table):
		table = null
	var was := is_playing_billiards()
	if table == billiards_table and cue_in_hand == _billiards_cue_in_hand and was == (table != null):
		return
	billiards_table = table
	_billiards_cue_in_hand = cue_in_hand
	var now := table != null
	if now and not was:
		_billiards_joined_msec = Time.get_ticks_msec()
		if is_sitting():
			force_stand()
		if is_drawing_board():
			end_draw_board()
		if is_local:
			if carry != null:
				carry.force_drop()
			_set_billiards_controllers(false)
	elif was and not now:
		_billiards_aim = false
		if is_local:
			_set_billiards_controllers(true)
	_refresh_billiards_visual()


## Local only. Locks movement while aiming; the body walks to [param walk_to]
## and turns to [param face_yaw] when they are given.
func set_billiards_aim(on: bool, walk_to: Vector3 = Vector3.INF, face_yaw: float = NAN) -> void:
	var changed := on != _billiards_aim
	_billiards_aim = on and is_playing_billiards()
	_billiards_walk_to = walk_to
	_billiards_face_yaw = face_yaw
	if changed:
		_refresh_billiards_visual()
		_apply_view_mode()


func try_leave_billiards() -> void:
	if not is_playing_billiards():
		return
	if Time.get_ticks_msec() - _billiards_joined_msec < BILLIARDS_LEAVE_GRACE_MS:
		return
	billiards_table.call(&"request_leave")


func _set_billiards_controllers(on: bool) -> void:
	if interaction != null:
		interaction.set_local(on)
	if builder != null:
		builder.set_local(on)
	if drill != null:
		drill.set_local(on)
	if carry != null:
		carry.set_local(on)


func _billiards_shows_cue() -> bool:
	return is_playing_billiards() and _billiards_cue_in_hand and not _billiards_aim


func _refresh_billiards_visual() -> void:
	if not is_node_ready():
		return
	if is_local:
		_apply_local_hand_item(_hand_item_id())
		_sync_local_body_item()
	else:
		_update_remote_hand(&"" if net_phone else held_item_id)
	_sync_weapon_overlay()


## Steering for the aim lock. Length is the speed scale (0..1).
func _billiards_steer(delta: float) -> Vector3:
	if not is_nan(_billiards_face_yaw):
		rotation.y = lerp_angle(rotation.y, _billiards_face_yaw, 1.0 - exp(-10.0 * delta))
	_pitch = lerpf(_pitch, BILLIARDS_AIM_PITCH, 1.0 - exp(-6.0 * delta))
	camera_pivot.rotation.x = _pitch
	if not _billiards_walk_to.is_finite():
		return Vector3.ZERO
	var off := _billiards_walk_to - global_position
	off.y = 0.0
	var dist := off.length()
	if dist < 0.05:
		return Vector3.ZERO
	return off / dist * clampf(dist * 3.0, 0.2, 1.0)


func current_seat() -> Node:
	return _seat if is_sitting() else null


## Seat prompt and refusal while [method hands_full_for_seat].
const SEAT_HANDS_FULL_TEXT := "Hands full."


## Something held in the hands (a printer, a money bag, a box, clutter, a
## body): every seat refuses until it is set down (Couch, BlackjackTable,
## RouletteTable; the host checks, the prompt reads it locally). A pan
## floating out of the quick slot is put away by sitting, so it does not count.
func hands_full_for_seat() -> bool:
	return carry != null and (carry.holds_hands_only() or carry.is_dragging_body())


## Sits this player on [param seat] (couch, chair, stool, bed, blackjack
## table). Standing up later puts them back exactly where they stood when they
## sat down ([method seat_return_point]), so a seat against a wall never
## stands them inside or behind it; [param stand_pos] (the seat's authored
## `Stand` marker) is only the fallback. Runs on the seat owner's own peer
## (the host for itself, the client through the seat's RPC), so a client's
## own spot is used, and movement stays client-authoritative.
func begin_sit(seat: Node, sit_xform: Transform3D, stand_pos: Vector3, eye_height: float) -> void:
	if seat == null or _dead or _ragdolling:
		return
	# Moving between seats keeps the spot from the first one; out of a car
	# the body is still in the cabin, so the seat's marker is used.
	var keep_return := is_sitting()
	var from_car := is_in_vehicle()
	if is_local and skate != null:
		skate.step_off(true)
	var entry := global_position
	if from_car:
		try_exit_vehicle()
	if is_drawing_board():
		end_draw_board()
	if is_local and carry != null:
		# Seats refuse full hands ([method hands_full_for_seat]); a scripted sit
		# still lets go. On a client [method CarryController.force_drop] does
		# nothing: the host kept the prop held by the seated body and steered
		# it into the couch, and the printer flew off.
		if NetUtil.is_server(self):
			carry.force_drop()
		else:
			carry.request_release()
	_seat = seat
	_seat_xform = sit_xform
	if not keep_return:
		_seat_stand_pos = stand_pos if from_car \
			else seat_return_point(entry, sit_xform.origin, stand_pos)
		if is_local and not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
			_rpc_seat_return.rpc_id(NetUtil.SERVER_ID, _seat_stand_pos)
	_seat_eye_height = maxf(eye_height, 0.4)
	_sit_look_yaw = 0.0
	if seat.has_method(&"seat_pitch"):
		_pitch = float(seat.call(&"seat_pitch"))
	_sit_exit_armed_msec = Time.get_ticks_msec() + SIT_EXIT_GRACE_MS
	_set_body_colliding(false)
	velocity = Vector3.ZERO
	_snap_to_seat()
	reset_physics_interpolation()
	if camera_pivot != null:
		camera_pivot.position.y = _seat_eye_height
	_apply_look_pivot()
	if is_local:
		interaction.set_local(false)
		builder.set_local(false)
		if drill != null:
			drill.set_local(false)
		if carry != null:
			carry.set_local(false)
		if head != null:
			head.position = Vector3.ZERO
			head.rotation = Vector3.ZERO
			_head_motion(0.016, 0.0, true)
	# Phone up: the seated body drops the phone pose (it comes back on stand).
	_apply_phone_visual()
	Sfx.play_ui(&"ui_click", -16.0)


## Where standing up from a seat at [param seat_at] puts the body: the spot it
## sat down from ([param entry]) when that is near the seat, else
## [param fallback] (a seat taken from afar: a teleport, a scripted sit).
static func seat_return_point(entry: Vector3, seat_at: Vector3, fallback: Vector3) -> Vector3:
	var flat := Vector2(entry.x - seat_at.x, entry.z - seat_at.z)
	if flat.length() <= SEAT_RETURN_REACH and absf(entry.y - seat_at.y) <= SEAT_RETURN_RISE:
		return entry
	return fallback


## Where this player stands once they leave the seat they are on (their own
## spot while seated, else where they are). Saves use it, so a reload never
## starts them on the cushion.
func standing_position() -> Vector3:
	if is_sitting():
		return _seat_stand_pos
	if net_state == MoveState.SIT and _remote_seat_return != Vector3.INF:
		return _remote_seat_return
	return global_position


## Owning client -> server: where it stands up to from the seat it just took.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_seat_return(pos: Vector3) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_remote_seat_return = pos


func try_stand() -> void:
	if not is_sitting():
		return
	if Time.get_ticks_msec() < _sit_exit_armed_msec:
		return
	var seat := _seat
	force_stand()
	if seat != null and is_instance_valid(seat) and seat.has_method(&"client_leave") \
			and (seat.is_in_group(&"casino_blackjack") or seat.is_in_group(&"casino_roulette")):
		seat.call(&"client_leave")
		return
	if seat == null or not is_instance_valid(seat) or not seat.has_method(&"release_sitter"):
		return
	if NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		seat.call(&"release_sitter", peer_id)
	else:
		seat.rpc_id(NetUtil.SERVER_ID, &"request_release", peer_id)


func force_stand() -> void:
	if _seat == null:
		return
	_seat = null
	_sit_exit_armed_msec = 0
	if _dead:
		if collider != null:
			collider.disabled = true
		_sit_look_yaw = 0.0
		net_look_yaw = 0.0
		return
	rotation.y = wrapf(rotation.y + _sit_look_yaw, -PI, PI)
	_sit_look_yaw = 0.0
	net_look_yaw = 0.0
	global_position = _seat_stand_pos
	net_position = _seat_stand_pos
	net_yaw = rotation.y
	velocity = Vector3.ZERO
	reset_physics_interpolation()
	_set_body_colliding(true)
	if camera_pivot != null:
		camera_pivot.position.y = _camera_rest_y
	_apply_look_pivot()
	if is_local:
		interaction.set_local(true)
		builder.set_local(true)
		if drill != null:
			drill.set_local(true)
		if carry != null:
			carry.set_local(true)
		if camera != null:
			camera.current = true
	_apply_phone_visual()


func _snap_to_seat() -> void:
	if not is_sitting():
		return
	global_position = _seat_xform.origin
	rotation.y = _seat_xform.basis.get_euler().y
	net_position = global_position
	net_yaw = rotation.y
	net_pitch = _pitch
	net_look_yaw = _sit_look_yaw
	net_state = MoveState.SIT


func _apply_look_pivot() -> void:
	if camera_pivot == null:
		return
	camera_pivot.rotation.x = _pitch
	camera_pivot.rotation.y = _sit_look_yaw if is_sitting() else 0.0


## Local view: body yaw and camera pitch (radians), for scripted looks ([ViewFocus]).
func look_angles() -> Vector2:
	return Vector2(rotation.y, _pitch)


func set_look_angles(yaw: float, pitch: float) -> void:
	rotation.y = wrapf(yaw, -PI, PI)
	_pitch = clampf(pitch, -deg_to_rad(pitch_limit_degrees), deg_to_rad(pitch_limit_degrees))
	_apply_look_pivot()


func _tick_seated(delta: float) -> void:
	if not is_sitting():
		force_stand()
		return
	velocity = Vector3.ZERO
	_snap_to_seat()
	_apply_look_pivot()
	# The phone lets the player walk, so with it up Space still stands.
	if is_local and UIManager.movement_has_focus():
		if Input.is_action_just_pressed(&"jump") and not is_at_casino_table():
			try_stand()
	if head != null:
		head.position = Vector3.ZERO
		head.rotation = Vector3.ZERO
		_head_motion(delta, 0.0, true)
	_apply_character_move(0.0)
	_sync_look_aim(delta)


## World point used for distance cull / traffic / pedestrian spawners.
## The hidden body can sit at the door you used, so directors must use
## the occupied car or they will think you never left that kerb.
func view_position() -> Vector3:
	var car := occupied_vehicle()
	if car != null:
		return car.global_position
	return global_position


## Chest / cabin height for NPC line of sight and aim. Feet-level rays slip
## under walls; crouching drops the point so a low wall really hides you.
func los_position() -> Vector3:
	if is_in_vehicle() and _vehicle != null and is_instance_valid(_vehicle):
		return _vehicle.global_position + Vector3.UP * 1.25
	return global_position + Vector3.UP * (0.95 if is_crouched() else 1.5)


## Server-side aware of remote peers through the replicated move state.
func is_crouched() -> bool:
	if _crouching:
		return true
	return net_state == MoveState.CROUCH or net_state == MoveState.CROUCH_WALK


func try_exit_vehicle() -> void:
	if not is_in_vehicle():
		return
	if Time.get_ticks_msec() < _drive_exit_armed_msec:
		return
	# Strict: the host checks the spot and may say there is no room.
	_vehicle.request_exit(self, true)


func mount_vehicle(vehicle: Vehicle, as_driver: bool = true) -> void:
	if vehicle == null:
		return
	if is_local:
		if skate != null:
			skate.step_off(true)
		_abort_inventory_view()
	if is_sitting():
		force_stand()
	if is_local and carry != null:
		carry.force_drop()
	_vehicle = vehicle
	_vehicle_id = vehicle.get_instance_id()
	_vehicle_driver = as_driver
	_camera_rest_local = camera_pivot.transform
	reset_drive_camera()
	if as_driver:
		_vehicle.reset_chase_arm()
	_drive_exit_armed_msec = Time.get_ticks_msec() + DRIVE_EXIT_GRACE_MS
	_seat_doubt = 0.0
	_set_body_colliding(false)
	velocity = Vector3.ZERO
	if character != null:
		character.visible = false
	body_visual.visible = not is_local
	_place_vehicle_name_tag()
	if is_local:
		_apply_view_mode()
		hand.visible = false
		interaction.set_local(false)
		builder.set_local(false)
		if drill != null:
			drill.set_local(false)
		carry.set_local(false)
		if head != null:
			head.position = Vector3.ZERO
			head.rotation = Vector3.ZERO
			_head_motion(0.016, 0.0, true)
		if camera != null:
			camera.current = true
		_apply_vehicle_camera()


func unmount_vehicle(exit_pos: Vector3, yaw: float) -> void:
	_vehicle = null
	_vehicle_id = 0
	_vehicle_driver = false
	_drive_exit_armed_msec = 0
	_restore_body_name_tag()
	if character != null:
		character.visible = true
	if _dead:
		_restore_walk_camera()
		_unmount_dead_body(exit_pos, yaw)
		body_visual.visible = true
		if is_local and camera != null:
			camera.make_current()
		return
	# Rebuild a yaw-only basis. Chase-cam look_at on the pivot can leave the
	# body with a slight roll/skew so W no longer matches the crosshair.
	global_transform = Transform3D(Basis(Vector3.UP, yaw), exit_pos)
	net_position = exit_pos
	net_yaw = yaw
	velocity = Vector3.ZERO
	if not is_local:
		# Out of a car played from a snapshot buffer: lerped in ticks again.
		PhysicsUtil.set_render_driven(self, false)
	reset_physics_interpolation()
	_restore_walk_camera()
	_set_body_colliding(true)
	body_visual.visible = not is_local
	if is_local:
		_apply_view_mode()
		_apply_active_camera()
		interaction.set_local(true)
		builder.set_local(true)
		if drill != null:
			drill.set_local(true)
		carry.set_local(true)
		if camera != null:
			camera.current = true


func _tick_vehicle_occupant(delta: float) -> void:
	var car := occupied_vehicle()
	if car == null:
		return
	velocity = Vector3.ZERO
	# Keep the hidden capsule on the hull so anything that still reads
	# global_position (not view_position) sees the car, not the entry door.
	global_position = car.global_position
	net_position = global_position
	_place_vehicle_name_tag()
	if is_local and head != null:
		_head_motion(delta, 0.0, true)
	_tick_seat_doubt(car, delta)


## Client: seated here, but this peer's copy of the car's riders has not
## listed it for [constant SEAT_DOUBT_SECONDS]: ask the host, which puts a
## stale seat out ([method Vehicle.request_seat_check]). Asks again only after
## twice that long.
func _tick_seat_doubt(car: Vehicle, delta: float) -> void:
	if not is_local or NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	if car.is_occupant(peer_id):
		_seat_doubt = 0.0
		return
	_seat_doubt += delta
	if _seat_doubt >= SEAT_DOUBT_SECONDS:
		_seat_doubt = -SEAT_DOUBT_SECONDS
		car.request_seat_check(self)


func _place_vehicle_name_tag() -> void:
	if name_tag == null:
		return
	if not is_in_vehicle():
		_restore_body_name_tag()
		return
	name_tag.visible = not is_local
	var index := _vehicle.occupant_index(peer_id)
	# Off the hidden body: over the drawn car roof, set every rendered frame.
	name_tag.top_level = true
	name_tag.global_position = _vehicle.occupant_name_point(index)


func _restore_body_name_tag() -> void:
	if name_tag == null:
		return
	var rest_y := _name_tag_rest_y
	if character != null:
		rest_y = character.visual_height() + 0.12
	name_tag.top_level = false
	name_tag.position = Vector3(0.0, rest_y, 0.0)
	name_tag.visible = not is_local and not _dead


func _set_body_colliding(enabled: bool) -> void:
	collision_layer = 2 if enabled else 0
	collision_mask = WALK_COLLISION_MASK if enabled else 0
	if collider != null:
		collider.disabled = not enabled


func enter_inventory_view() -> void:
	_screen_cam_on = false
	_enter_body_view(inventory_camera_offset, inventory_look_offset)


func enter_atm_view() -> void:
	_screen_cam_on = false
	_enter_body_view(atm_camera_offset, atm_look_offset)


## Zoom onto a world surface (the ATM glass) instead of the third-person body shot.
func enter_screen_view(target: Transform3D) -> void:
	_screen_cam = target
	_screen_cam_on = true
	_enter_body_view(Vector3.ZERO, Vector3(0.0, 1.6, 0.0))
	if body_visual != null:
		body_visual.visible = false


func enter_lockpick_view() -> void:
	_lockpick_view = true
	_set_crouching(true)
	_play_lockpick_pose()
	if is_local:
		_apply_view_mode()


func exit_lockpick_view() -> void:
	if not _lockpick_view:
		return
	_lockpick_view = false
	if is_local:
		_apply_view_mode()


func is_lockpick_view() -> bool:
	return _lockpick_view


func enter_craft_view(table: Node3D) -> void:
	if table == null:
		return
	_screen_cam_on = false
	_craft_table = table
	_craft_bound = true
	_craft_look = Vector2.ZERO
	_enter_body_view(inventory_camera_offset, inventory_look_offset)
	_hide_craft_body()


func exit_craft_view() -> void:
	# The exit blend starts from the camera as it is (the station shot and
	# its cursor look); dropping the table first swung it to the body shot.
	exit_inventory_view()
	_craft_table = null
	_craft_bound = false
	_craft_look = Vector2.ZERO


func is_craft_view() -> bool:
	return _inventory_view and is_instance_valid(_craft_table)


## Clothing store: stand on [param spot] (its origin, facing its -Z) while the
## camera flies round to the front of the body. Local only; the move streams
## like any other step. [method exit_dressing_view] puts the body back.
func enter_dressing_view(spot: Transform3D) -> void:
	if not is_local or _dressing or is_in_vehicle() or is_sitting() or _ragdolling or _dead:
		return
	_dressing_home = global_transform
	_dressing_zoom = 0.0
	_enter_body_view(dressing_camera_offset, dressing_look_offset)
	if not _inventory_view:
		return
	_dressing = true
	_crouch_latched = false
	teleport(spot.origin)
	var face := -spot.basis.z
	face.y = 0.0
	if face.length_squared() > 0.0001:
		rotation.y = atan2(-face.x, -face.z)


func exit_dressing_view() -> void:
	if not _dressing:
		return
	_dressing = false
	_dressing_zoom = 0.0
	set_dressing_turn(0.0)
	clear_worn_preview()
	# Before the step home, so the blend leaves from the fitting shot.
	exit_inventory_view()
	if not _dead and not _ragdolling and not is_in_vehicle():
		teleport(_dressing_home.origin)
		rotation.y = _dressing_home.basis.get_euler().y
	if _inventory_view:
		_apply_inventory_camera()


func is_dressing_view() -> bool:
	return _dressing and _inventory_view


## Clothing store: turns only the local body model [param yaw] radians about
## its feet (the camera and the synced facing stay put); 0 outside the fitting.
func set_dressing_turn(yaw: float) -> void:
	if body_visual != null:
		body_visual.rotation.y = yaw if _dressing else 0.0


## Clothing store: moves the fitting camera in on the body, 0 (the whole
## body) to 1 (upper body); 0 outside the fitting.
func set_dressing_zoom(amount: float) -> void:
	_dressing_zoom = clampf(amount, 0.0, 1.0) if _dressing else 0.0


func dressing_zoom() -> float:
	return _dressing_zoom


## Local try-on: dress the body in [param raw] (a worn string, "1:fedora,2:hoodie")
## without touching [member equipped_worn], so no one else sees it.
func preview_worn(raw: String) -> void:
	if character != null:
		character.set_worn_pieces(ClothingShop.worn_pieces(raw))


## Back to what the server says is worn.
func clear_worn_preview() -> void:
	_apply_armor()


## Server: a piece bought at the clothing store goes straight on. The piece it
## replaces goes back in the bag; false (nothing changes) when the bag has no room.
func server_wear_new(id: StringName) -> bool:
	if not NetUtil.is_server(self) or _dead or inventory == null:
		return false
	var item := ItemDB.get_item(id)
	if item == null or not item.is_armor():
		return false
	var slot := int(item.armor_slot)
	if not ItemData.WORN_SLOTS.has(slot):
		return false
	var previous := worn_id(slot)
	if previous != "" and not inventory.give_one(StringName(previous), _worn_extra(worn_wear(slot))):
		return false
	_set_worn_slot(slot, String(id))
	return true


func _enter_body_view(offset: Vector3, look: Vector3) -> void:
	if not is_local or is_in_vehicle() or is_sitting() or _ragdolling or _dead:
		return
	_body_cam_offset = offset
	_body_cam_look = look
	if camera_pivot == null:
		return
	if _inventory_view:
		_inv_cam_from = _view_camera_pose()
		_inv_cam_exit = -1.0
		_inv_cam_arm = -1.0
		if _inv_cam_tween != null and _inv_cam_tween.is_valid():
			_inv_cam_tween.kill()
		_inv_cam_blend = 0.0
		_inv_cam_tween = create_tween()
		_inv_cam_tween.tween_method(_set_inv_cam_blend, 0.0, 1.0, 0.36)\
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		return
	_inventory_view = true
	_camera_rest_local = camera_pivot.transform
	_inv_cam_from = _view_camera_pose()
	_inv_cam_exit = -1.0
	_inv_cam_arm = -1.0
	if head != null:
		head.position = Vector3.ZERO
		head.rotation = Vector3.ZERO
		_head_motion(0.016, 0.0, true)
	body_visual.visible = not is_craft_view()
	if name_tag != null:
		name_tag.visible = false
	if hand != null:
		hand.visible = false
	# The carry arms read this; it would stay true until the next view mode.
	_fp_hands_ok = false
	if phone != null:
		phone.set_suppressed(true)
	if character != null:
		if _lockpick_view:
			_play_lockpick_pose()
		else:
			character.play_idle()
			character.set_locomotion(0.0)
	_inv_cam_blend = 0.0
	if _inv_cam_tween != null and _inv_cam_tween.is_valid():
		_inv_cam_tween.kill()
	_inv_cam_tween = create_tween()
	_inv_cam_tween.tween_method(_set_inv_cam_blend, 0.0, 1.0, 0.42)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


## One blend from wherever the view camera is now into the player's own
## camera (first-person eye or chase camera), which it aims at every frame,
## so it ends exactly there even if the body moved meanwhile.
func exit_inventory_view() -> void:
	if not _inventory_view or _inv_cam_exit >= 0.0:
		return
	_inv_cam_exit_from = _view_camera_pose()
	_inv_cam_exit = 0.0
	_inv_cam_head = Transform3D.IDENTITY
	if _inv_cam_tween != null and _inv_cam_tween.is_valid():
		_inv_cam_tween.kill()
	_inv_cam_tween = create_tween()
	_inv_cam_tween.tween_method(_set_inv_cam_exit, 0.0, 1.0, INV_CAM_EXIT_SECONDS)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_inv_cam_tween.finished.connect(_finish_inventory_view, CONNECT_ONE_SHOT)
	_apply_inventory_camera()


func _abort_inventory_view() -> void:
	if _lockpick_view and not _inventory_view:
		exit_lockpick_view()
		return
	if not _inventory_view:
		return
	if _inv_cam_tween != null and _inv_cam_tween.is_valid():
		_inv_cam_tween.kill()
	_inv_cam_tween = null
	_inventory_view = false
	_lockpick_view = false
	_inv_cam_blend = 0.0
	_inv_cam_exit = -1.0
	_screen_cam_on = false
	_craft_table = null
	_craft_bound = false
	_craft_look = Vector2.ZERO
	if camera != null:
		camera.rotation = Vector3.ZERO


func is_inventory_view() -> bool:
	return _inventory_view


func _set_inv_cam_blend(value: float) -> void:
	_inv_cam_blend = clampf(value, 0.0, 1.0)
	_apply_inventory_camera()


func _set_inv_cam_exit(value: float) -> void:
	_inv_cam_exit = clampf(value, 0.0, 1.0)
	_apply_inventory_camera()


## The rendered view camera: what a body / station view blends from.
func _view_camera_pose() -> Transform3D:
	if camera != null and camera.is_inside_tree():
		return camera.global_transform
	return camera_pivot.global_transform


## Where the player's own camera sits once a body / station view has ended,
## as [method _finish_inventory_view] puts it back: the eye (with its wall
## pull-back) in first person, the chase camera in third. Reads only.
func _walk_camera_pose() -> Transform3D:
	var sitting := is_sitting()
	var rest := Transform3D(
		Basis.from_euler(Vector3(_pitch, _sit_look_yaw if sitting else 0.0, 0.0)),
		Vector3(0.0, _seat_eye_height if sitting else _camera_rest_y, 0.0))
	var pivot := global_transform * rest
	var eye := pivot * _inv_cam_head
	if not is_inside_tree():
		return eye
	var space := get_world_3d().direct_space_state
	var excluded: Array[RID] = [get_rid()]
	if character != null:
		excluded.append_array(character.physical_rids())
	if _third_person:
		var clipped := CameraClip.clip_arm(
			space, pivot.origin, pivot * _chase_offset(), excluded, 0.55, 0.2)
		var turned := eye.basis
		if _camera_view == 2:
			turned = turned * Basis(Vector3.UP, PI)
		return Transform3D(turned, clipped)
	var pull := CameraClip.wall_pullback(space, eye.origin, -eye.basis.z, excluded)
	return eye * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, pull))


func _tick_inventory_camera(_delta: float) -> void:
	if not _inventory_view:
		return
	if _craft_bound and not is_instance_valid(_craft_table):
		# The station went away under the view: leave it like a close.
		exit_craft_view()
	if _inv_cam_exit >= 0.0:
		# Third person blends out toward the body; first person keeps it as it was.
		if _third_person and body_visual != null:
			body_visual.visible = true
		if head != null:
			_inv_cam_head = head.transform
	elif is_craft_view():
		_hide_craft_body()
	elif _screen_cam_on and body_visual != null:
		body_visual.visible = false
	if head != null:
		head.position = Vector3.ZERO
		head.rotation = Vector3.ZERO
	if character != null:
		if _lockpick_view:
			_play_lockpick_pose()
		else:
			character.set_locomotion(0.0)
	_apply_inventory_camera()


func _hide_craft_body() -> void:
	if body_visual != null:
		body_visual.visible = false
	if name_tag != null:
		name_tag.visible = false
	if hand != null:
		hand.visible = false
	if phone != null:
		phone.set_suppressed(true)


func _apply_inventory_camera() -> void:
	if camera_pivot == null:
		return
	if _inv_cam_exit >= 0.0:
		camera_pivot.global_transform = _inv_cam_exit_from.interpolate_with(
			_walk_camera_pose(), _inv_cam_exit)
		if camera != null:
			camera.position = Vector3.ZERO
			camera.rotation = Vector3.ZERO
		return
	var target := _inventory_camera_target()
	camera_pivot.global_transform = _inv_cam_from.interpolate_with(target, _inv_cam_blend)
	if camera != null:
		camera.position = Vector3.ZERO
		if is_craft_view():
			_apply_craft_look()
		else:
			camera.rotation = Vector3.ZERO


func _inventory_camera_target() -> Transform3D:
	if _screen_cam_on:
		return _screen_cam
	if is_craft_view():
		return _craft_camera_target()
	var cam_look := _body_cam_look
	var cam_offset := _body_cam_offset
	if _dressing and _dressing_zoom > 0.0:
		var k := lerpf(1.0, dressing_zoom_scale, _dressing_zoom)
		cam_look = Vector3(cam_look.x * k, lerpf(cam_look.y, dressing_zoom_look_height, _dressing_zoom),
			cam_look.z * k)
		cam_offset = Vector3(cam_offset.x * k, lerpf(cam_offset.y, dressing_zoom_camera_height, _dressing_zoom),
			cam_offset.z * k)
	var look := global_transform * cam_look
	var desired := global_transform * cam_offset
	var from := _clip_inventory_camera(look, desired)
	var toward := look - from
	if toward.length_squared() < 0.0004:
		toward = -global_basis.z
	return Transform3D(Basis.looking_at(toward, Vector3.UP), from)


func _craft_camera_target() -> Transform3D:
	var table := _craft_table
	var look := table.global_position + Vector3(0.0, craft_look_height, 0.0)
	var to_player := global_position - table.global_position
	to_player.y = 0.0
	if to_player.length_squared() < 0.04:
		to_player = -table.global_basis.z
		to_player.y = 0.0
	var from := look + to_player.normalized() * craft_camera_back \
		+ Vector3(0.0, craft_camera_height, 0.0)
	from = _clip_inventory_camera(look, from)
	var toward := look - from
	if toward.length_squared() < 0.0004:
		toward = Vector3.DOWN
	return Transform3D(Basis.looking_at(toward, Vector3.UP), from)


func _apply_craft_look() -> void:
	if camera == null:
		return
	var n := _craft_cursor_n()
	var target := Vector2(-n.x * craft_look_yaw_degrees, -n.y * craft_look_pitch_degrees)
	var w := clampf(craft_look_speed * get_process_delta_time(), 0.0, 1.0)
	_craft_look = _craft_look.lerp(target, w)
	camera.rotation = Vector3(deg_to_rad(_craft_look.y), deg_to_rad(_craft_look.x), 0.0)


func _craft_cursor_n() -> Vector2:
	# On a pad the cursor is hidden and parked anywhere: the shot stays square
	# on the bench ([CraftingWindow] walks a focus instead).
	if Pad.nav_active():
		return Vector2.ZERO
	var win := get_tree().root
	var size := win.get_visible_rect().size
	if size.x < 2.0 or size.y < 2.0:
		return Vector2.ZERO
	var n := (win.get_mouse_position() / size - Vector2(0.5, 0.5)) * 2.0
	n.x = clampf(n.x, -1.0, 1.0)
	n.y = clampf(n.y, -1.0, 1.0)
	return n


func _clip_inventory_camera(look: Vector3, desired: Vector3) -> Vector3:
	if not is_inside_tree():
		return desired
	var space := get_world_3d().direct_space_state
	var excluded: Array[RID] = [get_rid()]
	if character != null:
		excluded.append_array(character.physical_rids())
	if is_instance_valid(_craft_table) and _craft_table is CollisionObject3D:
		excluded.append((_craft_table as CollisionObject3D).get_rid())
	var clipped := CameraClip.clip_arm(space, look, desired, excluded, 0.45, 0.18)
	var want := look.distance_to(clipped)
	var dt := get_physics_process_delta_time() if Engine.is_in_physics_frame() else get_process_delta_time()
	_inv_cam_arm = CameraClip.smooth_length(_inv_cam_arm, want, dt)
	var span := look.distance_to(desired)
	if span < 0.0001:
		return clipped
	return look + (desired - look) * (_inv_cam_arm / span)


func _clip_eye_camera() -> void:
	if camera == null or not is_inside_tree():
		return
	camera.position = Vector3.ZERO
	var excluded: Array[RID] = [get_rid()]
	if character != null:
		excluded.append_array(character.physical_rids())
	var pull := CameraClip.wall_pullback(
		get_world_3d().direct_space_state,
		camera.global_position,
		-camera.global_basis.z,
		excluded)
	camera.position.z = pull


func is_third_person() -> bool:
	return is_local and (_third_person or (_ragdolling and not _dead))


func camera_follow_distance() -> float:
	if not is_third_person() or camera == null:
		return 0.0
	return camera.position.length()


func _chase_camera_active() -> bool:
	return is_local and _third_person and not _dead and not _ragdolling \
		and not is_in_vehicle() and not _inventory_view \
		and not is_craft_view() and not _screen_cam_on


func _toggle_camera_mode() -> void:
	if not is_local or _ragdolling or _dead or _inventory_view or is_in_vehicle():
		return
	_set_camera_view((_camera_view + 1) % 3)
	_third_person_arm = -1.0
	_apply_view_mode()
	if camera != null:
		camera.position = Vector3.ZERO
		camera.rotation = Vector3.ZERO
	_apply_active_camera()


func _set_camera_view(view: int) -> void:
	_camera_view = posmod(view, 3)
	_third_person = _camera_view != 0


func _apply_view_mode() -> void:
	if not is_local:
		return
	var show_body := false
	var show_hand := false
	if _dead or _ragdolling:
		show_body = true
	elif _cinematic_body and not is_in_vehicle():
		show_body = true
		if character != null:
			character.visible = true
	elif is_in_vehicle():
		show_body = false
		if character != null:
			character.visible = false
	elif is_craft_view() or _screen_cam_on:
		show_body = false
	elif _billiards_aim and is_playing_billiards():
		show_body = false
		if character != null:
			character.visible = true
	elif _table_view and is_sitting():
		show_body = true
		if character != null:
			character.visible = true
	elif _lockpick_view:
		show_body = _third_person
		show_hand = false
		if character != null:
			character.visible = true
	elif _inventory_view:
		show_body = true
	elif skate != null and skate.shows_body():
		show_body = true
		show_hand = false
		if character != null:
			character.visible = true
	else:
		show_body = _third_person
		show_hand = not _third_person
		if character != null:
			character.visible = true
	if body_visual != null:
		body_visual.visible = show_body
	if name_tag != null:
		name_tag.visible = false
	if phone != null:
		# The phone rides on the active camera, so it also works in third
		# person, from the car's chase camera and on a seat (only the seated
		# body keeps its hands in its lap, [method _apply_phone_visual]).
		phone.set_suppressed(_inventory_view or _lockpick_view
			or is_drawing_board() or _dead or _ragdolling)
	_fp_hands_ok = show_hand and (phone == null or not phone.is_raised()) and not is_store_building()
	if hand != null:
		# Something held with LMB (or a pan floating out of the quick slot)
		# replaces the slot item in the first-person hand.
		# The slot item waits for the arms to finish lowering after a let-go.
		hand.visible = _fp_hands_ok and (carry == null or not carry.is_carrying()) \
			and (arms_view == null or not arms_view.is_letting_go())
	_sync_local_body_item()


## Local: [param on] shows this body whole (no first-person hands) for a
## camera that films it ([OpeningCinematic]); off goes back to the view mode.
func set_cinematic_body(on: bool) -> void:
	if not is_local or _cinematic_body == on:
		return
	_cinematic_body = on
	_apply_view_mode()


func is_cinematic_body() -> bool:
	return _cinematic_body


## Local: the first-person hands may show (first person, no phone up, no
## craft / lockpick / vehicle view). The carrying arms read this.
func fp_hands_allowed() -> bool:
	return _fp_hands_ok


## Local: every mesh under the eye camera (FP arms, gun viewmodels, the item
## in hand, grip props, the phone, their particles) renders on
## [constant BuildingInterior.FP_LAYER] alone, so the map's top-down camera and
## the other world cameras ([method BuildingInterior.without_fp]) never draw
## it. Meshes added later are stamped as they enter the tree, before the
## renderer pairs them with lights (a later layer change leaves stale pairs).
func _hook_fp_layer() -> void:
	if camera == null:
		return
	if not get_tree().node_added.is_connected(_stamp_fp_layer):
		get_tree().node_added.connect(_stamp_fp_layer)
	for node: Node in camera.find_children("*", "GeometryInstance3D", true, false):
		_stamp_fp_layer(node)


func _stamp_fp_layer(node: Node) -> void:
	var gi := node as GeometryInstance3D
	if gi == null or gi.layers == BuildingInterior.FP_MASK or camera == null \
			or not camera.is_ancestor_of(gi):
		return
	gi.layers = BuildingInterior.FP_MASK


func _on_phone_raised(on: bool) -> void:
	if is_local:
		net_phone = on
	if not is_local:
		return
	if on:
		if hand != null:
			hand.visible = false
		return
	_apply_view_mode()


func _sync_local_body_item() -> void:
	if character == null or not is_local:
		return
	var show := _third_person and not is_in_vehicle() and not _inventory_view \
		and not _dead and not _ragdolling
	character.set_held_item(_visual_held_id(_hand_item_id()) if show else &"")


func _apply_active_camera() -> void:
	if _third_person or (_ragdolling and not _dead):
		_apply_third_person_camera()
	else:
		_clip_eye_camera()


func _apply_third_person_camera() -> void:
	if camera == null or camera_pivot == null or not is_inside_tree():
		return
	var offset := _chase_offset()
	var look := camera_pivot.global_position
	var desired := camera_pivot.to_global(offset)
	var excluded: Array[RID] = [get_rid()]
	if character != null:
		excluded.append_array(character.physical_rids())
	var clipped := CameraClip.clip_arm(
		get_world_3d().direct_space_state, look, desired, excluded, 0.55, 0.2)
	var want := look.distance_to(clipped)
	_third_person_arm = CameraClip.smooth_length(
		_third_person_arm, want, get_physics_process_delta_time())
	var span := look.distance_to(desired)
	var from := clipped
	if span > 0.0001:
		from = look + (desired - look) * (_third_person_arm / span)
	camera.global_position = from
	# Front view sits on the look axis and turns around to face the body.
	camera.rotation = Vector3(0.0, PI, 0.0) if _camera_view == 2 else Vector3.ZERO


func _chase_offset() -> Vector3:
	var offset := third_person_offset
	if hand != null:
		var blend := hand.aim_blend()
		if blend > 0.001:
			offset = third_person_offset.lerp(third_person_aim_offset, blend)
	if _camera_view == 2:
		offset.z = -absf(offset.z)
	return offset * _third_person_zoom


func _play_lockpick_pose() -> void:
	if character == null:
		return
	character.set_locomotion(0.0, true)


func _finish_inventory_view() -> void:
	_inventory_view = false
	_lockpick_view = false
	_inv_cam_blend = 0.0
	_inv_cam_exit = -1.0
	# The exit blend ended on the unsmoothed chase arm: start the chase there.
	_third_person_arm = -1.0
	_screen_cam_on = false
	_craft_table = null
	_craft_bound = false
	_craft_look = Vector2.ZERO
	if camera != null:
		camera.rotation = Vector3.ZERO
	_restore_walk_camera()
	if head != null:
		# Where the exit blend aimed: the head's live bob, not a held still one.
		head.transform = _inv_cam_head
	_inv_cam_head = Transform3D.IDENTITY
	if not is_in_vehicle() and not _ragdolling and not _dead:
		if is_local:
			_apply_view_mode()
			# What the hands hold now, not the raw quick slot: an item put
			# away with X (or by a carry) stays away after a station closes.
			if hand != null and not _third_person and (phone == null or not phone.is_raised()) \
					and not hand.is_consuming():
				_apply_local_hand_item(_hand_item_id())
			_apply_active_camera()
		else:
			body_visual.visible = true
			if name_tag != null:
				name_tag.visible = true


func _restore_walk_camera() -> void:
	if camera_pivot == null:
		return
	if camera_pivot.get_parent() != self:
		camera_pivot.reparent(self, false)
	camera_pivot.position = Vector3(0.0, _seat_eye_height if is_sitting() else _camera_rest_y, 0.0)
	_apply_look_pivot()
	if head != null:
		head.position = Vector3.ZERO
		head.rotation = Vector3.ZERO
	if camera != null:
		camera.position = Vector3.ZERO
		camera.rotation = Vector3.ZERO


func _apply_vehicle_camera() -> void:
	if _vehicle == null or camera_pivot == null:
		return
	# Keep the pivot parented to the player. Reparenting it onto the hull made
	# the view fight physics recovery whenever enter failed for a frame.
	camera_pivot.global_transform = _vehicle.chase_camera_transform(
		_drive_orbit_yaw, _drive_orbit_pitch, true)
	if camera != null:
		camera.position = Vector3.ZERO
		camera.rotation = Vector3.ZERO


## Local: the car camera straight behind the car as it sits now, level. The
## drive orbit is a world yaw ([method Vehicle.chase_camera_transform] with
## free on): the view follows the car's position but not its turns, and only
## the mouse / right stick swing it. Called on every mount.
func reset_drive_camera() -> void:
	_drive_orbit_yaw = _vehicle.chase_rest_yaw() if _vehicle != null else rotation.y
	_drive_orbit_pitch = 0.0


## Server: seconds until this ragdoll stands up ([method _tick_ragdoll]).
func ragdoll_seconds_left() -> float:
	return _ragdoll_left


func is_ragdolling() -> bool:
	return _ragdolling


## Dead, or downed in a heist: either way out of the fight, so AI stops
## targeting them and the heist wipe check counts them out.
## [method is_downed] tells the two apart.
func is_dead() -> bool:
	return _dead or _downed


func is_spectating() -> bool:
	return _spectating


func spectate_target_name() -> String:
	var target := _spectate_subject()
	if target == null:
		return ""
	return target.display_name


func respawn_at_default() -> void:
	_respawn_at_apartment()


## Dead bodies, and downed crewmates (dragged to cover, then revived).
func can_carry_ragdoll() -> bool:
	return _ragdolling and net_carried_by == 0 and is_dead() and not _arrest_view


func carry_display_name() -> String:
	return display_name


func ragdoll_grab_position() -> Vector3:
	if character != null:
		return character.hips_world_position()
	return global_position + Vector3.UP * 0.9


func ragdoll_exclude_rids() -> Array[RID]:
	var rids: Array[RID] = [get_rid()]
	if character != null:
		rids.append_array(character.physical_rids())
	return rids


func begin_carried(peer: int, grab_at: Vector3) -> void:
	if not _ragdolling:
		return
	net_carried_by = peer
	_ragdoll_left = 9999.0
	if character != null:
		character.grab_ragdoll_at(grab_at)
		var carrier := NetUtil.player_for_peer(peer)
		if carrier != null:
			character.add_ragdoll_exception(carrier.get_rid())


func drag_carried_to(point: Vector3, delta: float) -> void:
	net_drag = point
	if character != null:
		character.drag_ragdoll_to(point, delta)


func release_carried(throw_velocity: Vector3) -> void:
	net_carried_by = 0
	_ragdoll_left = RECOVER_AFTER_THROW
	if character != null:
		character.fling_ragdoll(throw_velocity)


func worn_id(slot: int) -> String:
	return String(_worn.get(slot, ""))


## Remaining durability (0-1) of the piece in [param slot]; 1 when it is
## new, does not wear, or the slot is empty.
func worn_wear(slot: int) -> float:
	return clampf(float(_worn_wear.get(slot, 1.0)), 0.0, 1.0)


## 1 = full damage. Every worn piece stacks, capped at 85% ignored.
func worn_damage_scale() -> float:
	return 1.0 - clampf(_worn_blocked(), 0.0, MAX_ARMOR_BLOCK)


func _worn_blocked() -> float:
	var blocked := 0.0
	for slot: int in ItemData.WORN_SLOTS:
		var raw := worn_id(slot)
		if raw == "":
			continue
		var item := ItemDB.get_item(StringName(raw))
		if item != null and item.is_armor():
			blocked += item.damage_reduction
	return blocked


## Server: a hit of [param amount] (before armor) wears every worn piece by
## the damage it soaked ([member ItemData.max_durability]); a piece that runs
## out breaks: it comes off and is gone. A hit counts up to
## [constant ARMOR_WEAR_HIT_CAP] (a lethal blast does not shred a fresh vest).
func _wear_armor(amount: float) -> void:
	if not NetUtil.is_server(self):
		return
	var hit := clampf(amount, 0.0, ARMOR_WEAR_HIT_CAP)
	var blocked := _worn_blocked()
	if hit <= 0.0 or blocked <= 0.0:
		return
	# Over the block cap every piece soaks its share of the capped amount.
	var share := clampf(blocked, 0.0, MAX_ARMOR_BLOCK) / blocked
	var next := _worn_wear.duplicate()
	var broke: Array[int] = []
	for slot: int in ItemData.WORN_SLOTS:
		var item := ItemDB.get_item(StringName(worn_id(slot)))
		if item == null or not item.wears():
			continue
		var left := worn_wear(slot) - hit * item.damage_reduction * share / item.max_durability
		next[slot] = maxf(left, 0.0)
		if left <= 0.0:
			broke.append(slot)
	_set_worn_wear(next)
	for slot: int in broke:
		_break_worn(slot)


## Server: the piece in [param slot] is worn out. Off the body and gone; the
## owner gets a toast and everyone near hears it snap.
func _break_worn(slot: int) -> void:
	var id := worn_id(slot)
	if id == "":
		return
	_set_worn_slot(slot, "")
	if multiplayer.multiplayer_peer != null:
		_feedback.rpc(&"armor_broke", ItemDB.display_name(StringName(id)))


## Server: the worn pieces' wear from a save ([member net_worn_wear]'s format);
## "" = all new.
func restore_worn_wear(raw: String) -> void:
	if NetUtil.is_server(self):
		_set_worn_wear(parse_worn_wear(raw))


## Server: replace the whole wear map (slot -> 0-1) and repack the synced string.
func _set_worn_wear(map: Dictionary) -> void:
	var clean: Dictionary = {}
	for key: Variant in map:
		var slot := int(key)
		var item := ItemDB.get_item(StringName(worn_id(slot)))
		if item == null or not item.wears():
			continue
		var share := clampf(float(map[key]), 0.0, 1.0)
		if share < 1.0:
			clean[slot] = share
	_worn_wear = clean
	net_worn_wear = pack_worn_wear(clean)


static func pack_worn_wear(map: Dictionary) -> String:
	var keys: Array = map.keys()
	keys.sort()
	var parts := PackedStringArray()
	for key: Variant in keys:
		parts.append("%d:%.4f" % [int(key), float(map[key])])
	return ",".join(parts)


static func parse_worn_wear(raw: String) -> Dictionary:
	var out: Dictionary = {}
	for part: String in raw.split(",", false):
		var bits := part.split(":", false, 1)
		if bits.size() == 2:
			out[int(bits[0])] = clampf(bits[1].to_float(), 0.0, 1.0)
	return out


func request_toggle_armor(id: StringName, from_index: int = -1) -> void:
	if _dead:
		return
	if NetUtil.is_server(self):
		_server_equip_armor(id, from_index)
	else:
		_rpc_toggle_armor.rpc_id(NetUtil.SERVER_ID, id, from_index)


func request_unequip_armor(slot: int) -> void:
	if _dead:
		return
	if NetUtil.is_server(self):
		_server_unequip_armor(slot)
	else:
		_rpc_unequip_armor.rpc_id(NetUtil.SERVER_ID, slot)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_toggle_armor(id: StringName, from_index: int) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_equip_armor(id, from_index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_unequip_armor(slot: int) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_unequip_armor(slot)


## Moves one wearable out of the bag and into its slot. The piece already
## there, if any, lands back in the cell this one left.
func _server_equip_armor(id: StringName, from_index: int) -> void:
	if not NetUtil.is_server(self) or _dead or inventory == null:
		return
	var item := ItemDB.get_item(id)
	if item == null or not item.is_armor():
		return
	var slot := int(item.armor_slot)
	if not ItemData.WORN_SLOTS.has(slot):
		return
	var source := from_index
	if source < 0 or source >= inventory.slot_count or inventory.slot_id(source) != id:
		source = -1
		for i in inventory.slot_count:
			if inventory.slot_id(i) == id:
				source = i
				break
	if source < 0:
		return
	var previous := worn_id(slot)
	var previous_wear := worn_wear(slot)
	var row: Dictionary = inventory.get_slot(source)
	var wear := Inventory.wear_of(row)
	# Putting clothes on or off shows no centre toast (the body and the
	# Character tab already show it); only a refusal speaks.
	if previous == String(id) and is_equal_approx(previous_wear, wear):
		return
	if inventory.take_one(id, source).is_empty():
		return
	_set_worn_slot(slot, String(id), wear)
	if previous != "":
		if not inventory.give_one(StringName(previous), _worn_extra(previous_wear), source):
			inventory.give_one(id, _worn_extra(wear), source)
			_set_worn_slot(slot, previous, previous_wear)
			_toast_owner("Pockets are full.", UIManager.ToastKind.WARN)
			return
		return


func _server_unequip_armor(slot: int) -> void:
	if not NetUtil.is_server(self) or _dead or inventory == null:
		return
	if not ItemData.WORN_SLOTS.has(slot):
		return
	var id := worn_id(slot)
	if id == "":
		return
	if not inventory.give_one(StringName(id), _worn_extra(worn_wear(slot))):
		_toast_owner("Pockets are full.", UIManager.ToastKind.WARN)
		return
	_set_worn_slot(slot, "")


## Old saves stored a worn id that was still sitting in the bag. Place it on
## the slot that item uses now, and pull one copy out of the pockets.
func adopt_saved_worn(id: String, pull_from_bag: bool) -> void:
	if not NetUtil.is_server(self) or id == "":
		return
	var item := ItemDB.get_item(StringName(id))
	if item == null or not item.is_armor():
		return
	var slot := int(item.armor_slot)
	if worn_id(slot) == "":
		_set_worn_slot(slot, id)
	if pull_from_bag and inventory != null and inventory.count_of(StringName(id)) > 0:
		inventory.take_one(StringName(id))


func _sanitize_armor() -> void:
	if not NetUtil.is_server(self):
		return
	for slot: int in ItemData.WORN_SLOTS:
		var id := worn_id(slot)
		if id == "":
			continue
		var item := ItemDB.get_item(StringName(id))
		if item == null or not item.is_armor():
			_set_worn_slot(slot, "")
			continue
		if int(item.armor_slot) != slot:
			_set_worn_slot(slot, "")
			adopt_saved_worn(id, false)


## [param wear] is the piece's remaining durability (0-1, [method worn_wear]).
func _set_worn_slot(slot: int, id: String, wear: float = 1.0) -> void:
	var next := _worn.duplicate()
	var next_wear := _worn_wear.duplicate()
	next_wear.erase(slot)
	if id == "":
		next.erase(slot)
	else:
		next[slot] = id
		next_wear[slot] = wear
	# The ids first, so the wear map keeps only pieces that wear; the wear
	# before the worn string, so armor_changed listeners read both.
	_worn = next
	_set_worn_wear(next_wear)
	equipped_worn = _pack_worn(next)


## A worn piece's wear as bag slot fields.
func _worn_extra(wear: float) -> Dictionary:
	return Inventory.wear_extra(wear)


func _pack_worn(map: Dictionary) -> String:
	var keys: Array = map.keys()
	keys.sort()
	var parts: PackedStringArray = PackedStringArray()
	for key: Variant in keys:
		var id := String(map[key])
		if id == "":
			continue
		parts.append("%d:%s" % [int(key), id])
	return ",".join(parts)


func _parse_worn_into(raw: String) -> void:
	var ids: Dictionary = {}
	if not raw.is_empty():
		for part: String in raw.split(",", false):
			var bits := part.split(":", false, 1)
			if bits.size() != 2 or bits[1] == "":
				continue
			var id := String(ClothingShop.key_item(bits[1]))
			if id == "":
				continue
			ids[int(bits[0])] = id
	_worn = ids


func _toast_owner(message: String, kind: UIManager.ToastKind) -> void:
	if is_local:
		UIManager.toast(message, kind)
	else:
		_notify.rpc_id(peer_id, message, int(kind))


func _apply_armor() -> void:
	if character == null:
		return
	character.set_worn_pieces(ClothingShop.worn_pieces(equipped_worn))


func _visual_held_id(id: StringName) -> StringName:
	if is_playing_billiards():
		return BilliardTable.CUE_ITEM_ID if _billiards_shows_cue() else &""
	var item := ItemDB.get_item(id)
	if item != null and item.is_armor():
		return &""
	# Pans and pots float as a physical prop instead (see _sync_slot_proxy);
	# furniture kits show the build ghost (a trap bomb is held as well).
	# Guns stay on the third-person grip for other players; the local first-
	# person hand never gets the old pistol.tscn mesh.
	if item != null and (item.uses_hand_proxy() or item.shows_ghost_only()):
		return &""
	return id


func apply_hit(amount: float, hit_from: Vector3, knockback: float,
		shot_dir: Vector3 = Vector3.ZERO, source: StringName = &"") -> void:
	if not NetUtil.is_server(self) or _dead or noclip or dev_immortal:
		return
	# The crew is frozen in the heist summary: nothing lands.
	if Heists != null and Heists.summary_playing():
		return
	var dealt := maxf(0.0, amount) * worn_damage_scale()
	if dealt <= 0.0:
		return
	_wear_armor(amount)
	WorldRuntime.play_hit_blood(self, hit_from, shot_dir, dealt)
	if _downed:
		_bleed_hit(dealt)
		return
	health = maxf(0.0, health - dealt)
	if health <= 0.0:
		if _can_go_down():
			_begin_downed(hit_from, knockback, shot_dir, source)
		else:
			_begin_death(hit_from, knockback, shot_dir, source)
	else:
		_rpc_hurt.rpc(health, hurt_source(hit_from, shot_dir), dealt)


## Server: a world point in the direction a hit came from. A source a step
## or more away ([param hit_from]: a blast, a melee attacker, a car) is used as
## is; a hit point on the body (a bullet) is pushed back along
## [param shot_dir] toward the shooter. On the body with no shot direction,
## the body itself (no direction: an even flash).
func hurt_source(hit_from: Vector3, shot_dir: Vector3) -> Vector3:
	var flat := hit_from - global_position
	flat.y = 0.0
	if flat.length() >= HURT_SOURCE_NEAR:
		return hit_from
	var back := -shot_dir
	back.y = 0.0
	if back.length_squared() < 0.0001:
		return hit_from
	return global_position + back.normalized() * HURT_SOURCE_BACK


## Server: limbs this dead body has lost (each comes off once; the respawn
## clears it), and when it died ([constant Dismember.CORPSE_GRACE_MSEC]).
var _corpse_limbs: int = 0
var _died_msec: int = 0
var _corpse_blood_msec: int = -100000


## Server: a round or a blow landing on this body after it died (see
## [method Npc.apply_corpse_hit]): blood, and the hit limb when the weapon
## severs at that range.
func apply_corpse_hit(collider: Variant, at: Vector3, shot_dir: Vector3, item: ItemData,
		dist: float, dealt: float) -> void:
	if not NetUtil.is_server(self) or not _dead or _arrest_view or not _ragdolling:
		return
	# One burst for a volley (a shotgun's pellets, a swing through three bones).
	var now := Time.get_ticks_msec()
	if now - _corpse_blood_msec >= Dismember.CORPSE_BLOOD_GAP_MSEC:
		_corpse_blood_msec = now
		WorldRuntime.play_corpse_blood(self, at, shot_dir, dealt)
	if now - _died_msec < Dismember.CORPSE_GRACE_MSEC:
		return
	var limb := Dismember.corpse_hit(self, collider, item, at, dist, _corpse_limbs)
	if limb != 0:
		_corpse_limbs = Dismember.normalized(_corpse_limbs | limb)
		_rpc_ragdoll_begin.rpc(CharacterVisual.shot_ragdoll_impulse(shot_dir, item.knockback)
			* Dismember.CORPSE_SHOVE, at, false, limb)


## Server, a moment after the death: the body has come down, it bleeds out.
func _bleed_pool() -> void:
	if not is_inside_tree() or not _dead or _arrest_view or not _ragdolling or character == null \
			or net_carried_by != 0:
		return
	WorldRuntime.play_blood_pool(self, character.hips_world_position())


## [param vehicle]: a car at speed threw the body; [param impulse] is then the
## launch velocity (m/s) for [method CharacterVisual.apply_vehicle_launch].
func apply_prop_knock(impulse: Vector3, from: Vector3, seconds: float = -1.0, vehicle: bool = false,
		limbs: int = 0) -> void:
	if not NetUtil.is_server(self) or noclip:
		return
	if is_in_vehicle() or net_carried_by != 0:
		return
	# A blast can still fling a body that this same hit just dropped.
	if _dead:
		var cut := 0 if _arrest_view else limbs
		_corpse_limbs = Dismember.normalized(_corpse_limbs | cut)
		_rpc_ragdoll_begin.rpc(impulse, from, vehicle, cut)
		return
	if is_sitting():
		force_stand()
	_ragdoll_left = ragdoll_seconds if seconds <= 0.0 else seconds
	_rpc_ragdoll_begin.rpc(impulse, from, vehicle)


func _sync_health() -> void:
	if not NetUtil.is_server(self):
		return
	if multiplayer.multiplayer_peer == null:
		health_changed.emit(health, max_health)
		return
	_rpc_health.rpc(health)


@rpc("any_peer", "call_local", "reliable")
func _rpc_health(current: float) -> void:
	if not NetUtil.from_server(self):
		return
	health = clampf(current, 0.0, max_health)
	health_changed.emit(health, max_health)


## Reliable: it is the only word a client gets for the new health on a hit
## (a lost packet left the HUD on the old value until the next meal).
@rpc("any_peer", "call_local", "reliable")
func _rpc_hurt(current: float, hit_from: Vector3, dealt: float = 20.0) -> void:
	if not NetUtil.from_server(self):
		return
	health = clampf(current, 0.0, max_health)
	hurt.emit(hit_from, dealt)
	health_changed.emit(health, max_health)
	if is_local and skate != null:
		# Hit off the board.
		skate.step_off()
	if is_local and head != null:
		head.add_hurt_kick(dealt, hit_from)
	Sfx.play_at(&"melee_hit", self, -10.0, randf_range(0.85, 1.15))
	_play_hurt_sound(dealt)


## Every peer a hit event reaches ([method _rpc_hurt], and on the owner the
## hit that drops or kills them): the hurt grunt. The owner hears it flat
## (non-positional); others hear it at the body. Rate-limited to one per
## [constant HURT_SOUND_GAP_MS], a little pitch spread, bigger hits louder.
## Sfx bus. Returns the voice, or null when skipped.
func _play_hurt_sound(dealt: float) -> Node:
	var now := Time.get_ticks_msec()
	if now - _hurt_sound_ms < HURT_SOUND_GAP_MS or not Sfx.has_sound(&"player_hurt"):
		return null
	_hurt_sound_ms = now
	var db := HURT_SOUND_DB + HURT_SOUND_BIG_DB * clampf(dealt / HURT_SOUND_BIG_HIT, 0.0, 1.0)
	var pitch := randf_range(0.9, 1.1)
	var voice: Node = Sfx.play_ui(&"player_hurt", db, pitch) if is_local \
		else Sfx.play_at(&"player_hurt", self, db - 2.0, pitch, 22.0, 3.0)
	if voice != null:
		hurt_sounds_played += 1
		last_hurt_sound = voice
	return voice


## Server: deep water ([WaterKillZone]). The normal death (out of any car,
## ragdoll, death cam, the usual respawn; a heist or raid still counts the
## player down; the bag goes by the session's [member GameState.difficulty])
## with no downed state to be revived from. False when nothing happened
## (already dead, noclip, immortal, the heist summary).
func drown(at: Vector3) -> bool:
	if not NetUtil.is_server(self) or _dead or noclip or dev_immortal:
		return false
	if Heists != null and Heists.summary_playing():
		return false
	_begin_death(at, 0.0, Vector3.DOWN, &"water")
	return _dead


## Server: the cops arrest this player ([CopStopEvent]). A normal death by
## the police (their losses, the usual respawn), shown differently on every
## peer: the body stands with its hands up instead of falling, the owner's
## view moves beside it (third person) and YOU'RE COOKED comes after
## [constant ARREST_CARD_DELAY]. False when nothing happened (already dead,
## noclip, immortal, the heist summary). [param busted]: cuffed at the end of
## a chase (UNDER ARREST): the card reads BUSTED and the difficulty's arrest
## rule takes the goods ([method Inventory.apply_bust_loss]: easy nothing,
## medium the contraband, hard the bag).
func server_arrest(busted: bool = false) -> bool:
	if not NetUtil.is_server(self) or _dead or noclip or dev_immortal:
		return false
	if Heists != null and Heists.summary_playing():
		return false
	_arrest_pending = true
	_bust_pending = busted
	_begin_death(global_position - global_basis.z, 0.0, Vector3.ZERO, &"police")
	_arrest_pending = false
	_bust_pending = false
	return _dead


func is_arrested() -> bool:
	return _arrest_view


func _begin_death(hit_from: Vector3, knockback: float, shot_dir: Vector3 = Vector3.ZERO,
		source: StringName = &"") -> void:
	if not NetUtil.is_server(self) or _dead:
		return
	# Out of the car while still alive: the dead branch of unmount_vehicle
	# skipped the move to the door and the collision restore, so the body
	# ragdolled inside the hull and came back with no layers (fell through or
	# walked through everything for the rest of the session).
	_leave_vehicle_before_death()
	_dead = true
	health = 0.0
	if is_sitting():
		force_stand()
	if is_drawing_board():
		end_draw_board()
	if carry != null:
		carry.force_drop()
	if net_carried_by != 0:
		for node: Node in get_tree().get_nodes_in_group(&"player"):
			var carrier := node as Player
			if carrier != null and carrier.peer_id == net_carried_by and carrier.carry != null:
				carrier.carry.force_drop()
				break
		net_carried_by = 0
	var dir := shot_dir
	if dir.length_squared() < 0.0001:
		dir = global_position - hit_from
	var impulse := CharacterVisual.shot_ragdoll_impulse(dir, knockback)
	var lost: Array = []
	# The very first heist is a tutorial: nobody loses their gear to it.
	var keeps_gear := _death_keeps_gear or (Heists != null and Heists.keeps_items_on_death())
	if inventory != null and not keeps_gear:
		var keep: Array[StringName] = []
		for raw: String in keep_on_death:
			var id := StringName(raw)
			if id != &"":
				keep.append(id)
		# The session's difficulty decides what goes, whatever [param source]
		# was (cops, a crew, a player, a car, a fall, a blast, the river).
		# Only the bag: worn pieces (clothes, hats, masks, vests) stay on the
		# body through the death and the respawn, whoever did it.
		if _bust_pending:
			if lose_inventory_on_death:
				lost = inventory.apply_bust_loss(GameState.difficulty, keep)
		else:
			lost = inventory.apply_death_loss(GameState.difficulty, lose_inventory_on_death, keep)
		_refresh_held_item()
	_ragdoll_left = maxf(death_ragdoll_seconds, DeathRecap.duration_for(lost.size()))
	if _arrest_pending:
		_ragdoll_left += ARREST_CARD_DELAY
	var payload: Array = []
	for row: Dictionary in lost:
		payload.append({"id": String(row.get("id", "")), "count": int(row.get("count", 0))})
	# The limbs this blow takes ([Dismember]; an arrest is no blow at all).
	var limbs := 0 if _arrest_pending else Dismember.take(self)
	_corpse_limbs = limbs
	_died_msec = Time.get_ticks_msec()
	_rpc_death.rpc(impulse, hit_from, payload, _arrest_pending, _bust_pending, limbs)
	if not _arrest_pending and is_inside_tree():
		get_tree().create_timer(Npc.BLEED_POOL_DELAY, false).timeout.connect(_bleed_pool)
	if Heists != null:
		Heists.on_player_down(self)
	if HqRaid != null:
		HqRaid.on_player_down(self)
	if Turf != null:
		Turf.on_player_down(self)
	if QuestLog != null:
		QuestLog.on_player_down(self)


@rpc("any_peer", "call_local", "reliable")
func _rpc_death(impulse: Vector3, from: Vector3, lost: Array = [], arrest: bool = false,
		busted: bool = false, limbs: int = 0) -> void:
	if not NetUtil.from_server(self):
		return
	# The owner grunts at a hit that kills outright (not a bleed-out, not an
	# arrest).
	if is_local and not _downed and not _dead and not arrest and not busted:
		_play_hurt_sound(HURT_SOUND_BIG_HIT)
	if _downed:
		_leave_downed()
	_dead = true
	health = 0.0
	buffs.clear()
	# Nothing stays in the dead body's hands (the server dropped the bag).
	CarryController.release_body_carry(self)
	last_death_lost = lost.duplicate()
	health_changed.emit(health, max_health)
	if arrest:
		_arrest_begin()
	else:
		_rpc_ragdoll_begin(impulse, from, false, limbs)
	if is_local:
		if hand != null:
			hand.visible = false
		if interaction != null:
			interaction.set_local(false)
		if builder != null:
			builder.set_local(false)
		if drill != null:
			drill.set_local(false)
		if carry != null:
			carry.set_local(false)
		if (Heists != null and Heists.is_running()) or (HqRaid != null and HqRaid.is_running()):
			_begin_heist_spectate()
		else:
			# Bled out of a downed state: off the self-spectate camera first.
			_end_heist_spectate()
			_begin_death_cam()
			if arrest:
				_show_arrest_card(lost, busted)
				return
			var hud := UIManager.hud_node()
			if hud != null and hud.has_method(&"show_death_recap"):
				hud.call(&"show_death_recap", lost)


# --------------------------------------------------------------------------
# Arrest (the cop stop): hands up instead of the ragdoll
# --------------------------------------------------------------------------

## Every peer, from [method _rpc_death]: what [method _rpc_ragdoll_begin]
## does for a death, minus the ragdoll. The body stays standing with its
## hands up (the NPCs' hands-up clip) and nothing in hand; the respawn
## ([method _rpc_respawn]) puts it back.
func _arrest_begin() -> void:
	_arrest_view = true
	_ragdolling = true
	net_smoking = false
	net_phone = false
	if is_local:
		if skate != null:
			skate.step_off(true)
		_abort_inventory_view()
		UIManager.close(&"inventory")
		UIManager.close(&"phone")
		UIManager.close(&"lockpick")
		UIManager.close(&"atm_breach")
		UIManager.close(&"car_lockpick")
		UIManager.close(&"dialogue")
	velocity = Vector3.ZERO
	if collider != null:
		collider.disabled = true
	body_visual.visible = true
	if character != null:
		character.visible = true
		character.set_held_item(&"")
		character.set_weapon_overlay(false)
		character.play_body_loop(Npc.HANDS_UP_CLIP)


## Local: the owner sees themself with their hands up for a moment, then
## YOU'RE COOKED (the usual death card, its own header), or BUSTED in its
## place when [param busted] (cuffed after a chase).
func _show_arrest_card(lost: Array, busted: bool = false) -> void:
	await get_tree().create_timer(ARREST_CARD_DELAY).timeout
	if not is_inside_tree() or not _dead or not _arrest_view:
		return
	var hud := UIManager.hud_node()
	if hud != null and hud.has_method(&"show_death_recap"):
		# TRANSLATORS: the death card's huge title after the police cuff the player at the end of a chase.
		var title := tr("BUSTED") if busted else ""
		# TRANSLATORS: the death card header after an arrest (above the items the cops took).
		hud.call(&"show_death_recap", lost, "Booked. They took:", title) # TRANSLATE


# --------------------------------------------------------------------------
# Ping (middle mouse)
# --------------------------------------------------------------------------

## Local: ping whatever is under the crosshair. Works from first or third
## person (and while downed): the ray runs from the active camera.
func request_ping() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or not is_inside_tree():
		return
	var from := cam.global_position
	var params := PhysicsRayQueryParameters3D.create(
		from, from - cam.global_basis.z * PingMarker.RANGE, PingMarker.RAY_MASK)
	params.exclude = ragdoll_exclude_rids()
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		return
	var at: Vector3 = hit["position"]
	var normal: Vector3 = hit["normal"]
	if NetUtil.is_server(self):
		_server_ping(at, normal)
	else:
		_rpc_ping_request.rpc_id(NetUtil.SERVER_ID, at, normal)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_ping_request(at: Vector3, normal: Vector3) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_ping(at, normal)


func _server_ping(at: Vector3, normal: Vector3) -> void:
	var now := Time.get_ticks_msec()
	if now < _ping_ready_msec or not at.is_finite() or not normal.is_finite():
		return
	_ping_ready_msec = now + PING_COOLDOWN_MS
	if multiplayer.multiplayer_peer == null:
		_rpc_ping(at, normal)
	else:
		_rpc_ping.rpc(at, normal)


@rpc("any_peer", "call_local", "reliable")
func _rpc_ping(at: Vector3, normal: Vector3) -> void:
	if not NetUtil.from_server(self):
		return
	PingMarker.spawn(self, at, normal)


# --------------------------------------------------------------------------
# Downed (co-op: heists, missions, any session with someone else in it)
# --------------------------------------------------------------------------

## Server: a hit took the last health. With someone still standing to help,
## this player goes down instead of dying: a crewmate in a heist or mission,
## or outside one another connected player of the session (both peers in
## [member NetManager.peers]). Solo, or with everyone else down, it is a
## plain death.
func _can_go_down() -> bool:
	if Heists != null and Heists.is_running():
		if Heists.crew_on_hold():
			return false
		return _other_player(true, false)
	if Net == null or not Net.peers.has(peer_id):
		return false
	return _other_player(true, true)


## Server: another player body in the world. [param standing]: not dead or
## downed. [param connected]: only a peer of this session ([member
## NetManager.peers]; a body whose peer just left is not).
func _other_player(standing: bool, connected: bool) -> bool:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var other := node as Player
		if other == null or other == self or other.is_queued_for_deletion():
			continue
		if standing and other.is_dead():
			continue
		if connected and (Net == null or not Net.peers.has(other.peer_id)):
			continue
		return true
	return false


func _begin_downed(hit_from: Vector3, knockback: float, shot_dir: Vector3, source: StringName) -> void:
	_downed = true
	_downed_in_heist = Heists != null and Heists.is_running()
	health = 0.0
	_downed_left = DOWNED_SECONDS
	_down_hit = {"from": hit_from, "knockback": knockback, "dir": shot_dir, "source": source}
	if is_in_vehicle() and _vehicle != null:
		_vehicle.request_exit(self)
	if is_sitting():
		force_stand()
	if is_drawing_board():
		end_draw_board()
	if carry != null:
		carry.force_drop()
	var dir := shot_dir
	if dir.length_squared() < 0.0001:
		dir = global_position - hit_from
	# Flops and settles like a corpse, then freezes until a crewmate drags it.
	_ragdoll_left = death_ragdoll_seconds
	_rpc_downed.rpc(DOWNED_SECONDS, CharacterVisual.shot_ragdoll_impulse(dir, knockback), hit_from,
		_downed_in_heist)
	if Heists != null:
		Heists.on_player_down(self)


@rpc("any_peer", "call_local", "reliable")
func _rpc_downed(seconds: float, impulse: Vector3, from: Vector3, heist: bool = true) -> void:
	if not NetUtil.from_server(self):
		return
	_downed = true
	_downed_in_heist = heist
	_downed_left = seconds
	health = 0.0
	health_changed.emit(health, max_health)
	CarryController.release_body_carry(self)
	_rpc_ragdoll_begin(impulse, from)
	_set_revive_volume(true)
	if not is_local:
		return
	_play_hurt_sound(HURT_SOUND_BIG_HIT)
	if hand != null:
		hand.visible = false
	interaction.set_local(false)
	builder.set_local(false)
	if drill != null:
		drill.set_local(false)
	carry.set_local(false)
	_begin_downed_cam()


## Server: a late joiner's copy of this body asks whether it is downed.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_downed_please() -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not NetUtil.is_server(self) or not _downed or sender <= 0:
		return
	_rpc_downed.rpc_id(sender, _downed_left, Vector3.ZERO, global_position, _downed_in_heist)


## The revive volume rides the ragdoll's hips (the body root stays where it
## fell), so a crewmate can revive wherever the body was dragged. Off while
## someone is dragging it.
func _set_revive_volume(on: bool) -> void:
	if _revive_area == null:
		return
	var live := on and net_carried_by == 0
	_revive_area.enabled = live
	_revive_area.collision_layer = 8 if live else 0
	_revive_area.set_hold_ratio(0.0)
	if not on:
		_revive_area.position = Vector3.ZERO


## Local: third-person camera on your own body; the mouse orbits it.
func _begin_downed_cam() -> void:
	_spectating = true
	_spectate_target = self
	_death_cam = false
	_set_camera_view(1)
	_third_person_arm = -1.0
	if head != null:
		head.position = Vector3.ZERO
		head.rotation = Vector3.ZERO
	if camera != null:
		camera.position = Vector3.ZERO
		camera.rotation = Vector3.ZERO
		camera.make_current()
	_spectate_yaw = rotation.y + PI * 0.75
	_spectate_pitch = 0.45
	_apply_view_mode()


## Every peer, every tick while downed: the revive volume follows the body and
## the bleed-out clock runs. The server ends it: a real death at zero, a free
## revive once the heist is over. Downed outside a heist, the last other
## player leaving the session is a death too (nobody left to help).
func _tick_bleed(delta: float) -> void:
	if _revive_area != null and character != null:
		_revive_area.global_position = character.hips_world_position()
		if _revive_area.enabled != (net_carried_by == 0):
			_set_revive_volume(true)
	if Heists != null and (Heists.crew_on_hold() or Heists.summary_playing()):
		return
	_downed_left = maxf(0.0, _downed_left - delta)
	if not NetUtil.is_server(self):
		return
	if not _downed_in_heist:
		if _downed_left <= 0.0 or not _other_player(false, true):
			bleed_out()
	elif Heists == null or not Heists.is_running():
		_server_revive(null)
	elif _downed_left <= 0.0:
		bleed_out()


## Server: the clock ran out, or nobody is left standing to help.
func bleed_out() -> void:
	if not NetUtil.is_server(self) or not _downed:
		return
	var hit := _down_hit
	# All of it, here too: [method _rpc_death] only clears it on the peers
	# that still think the body is downed (the host's revive prompt stayed up).
	_leave_downed()
	_down_hit = {}
	_begin_death(hit.get("from", global_position), float(hit.get("knockback", 0.0)),
		hit.get("dir", Vector3.ZERO), StringName(hit.get("source", &"")))


## Server: a hit on a downed body shortens the bleed-out.
func _bleed_hit(dealt: float) -> void:
	_downed_left -= dealt * DOWNED_HIT_SECONDS
	if _downed_left <= 0.0:
		bleed_out()
		return
	if multiplayer.multiplayer_peer != null:
		_rpc_downed_time.rpc(_downed_left)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_downed_time(seconds: float) -> void:
	if NetUtil.from_server(self):
		_downed_left = seconds


func _on_revive_interacted(by: Node) -> void:
	var reviver := by as Player
	if reviver == null or reviver == self or reviver.is_dead() or net_carried_by != 0:
		return
	if reviver.global_position.distance_to(ragdoll_grab_position()) > REVIVE_REACH + 1.0:
		return
	_server_revive(reviver)


## Server: back up at [constant REVIVE_HEALTH] of full health, standing where
## the body lies. [param by] is the crewmate who held E, or null when the
## heist ended under them.
func _server_revive(by: Player) -> void:
	if not NetUtil.is_server(self) or not _downed:
		return
	if net_carried_by != 0:
		for node: Node in get_tree().get_nodes_in_group(&"player"):
			var carrier := node as Player
			if carrier != null and carrier.peer_id == net_carried_by and carrier.carry != null:
				carrier.carry.force_drop()
		net_carried_by = 0
	_downed = false
	_down_hit = {}
	health = maxf(1.0, max_health * REVIVE_HEALTH)
	var hips := character.hips_world_position() if character != null else global_position
	_rpc_revived.rpc(health, by.display_name if by != null else "",
		_ragdoll_snap_to_floor(hips), rotation.y)


@rpc("any_peer", "call_local", "reliable")
func _rpc_revived(current: float, by_name: String, feet: Vector3, yaw: float) -> void:
	if not NetUtil.from_server(self):
		return
	_leave_downed()
	health = current
	health_changed.emit(health, max_health)
	if not by_name.is_empty():
		UIManager.toast("%s revived %s" % [by_name, display_name], UIManager.ToastKind.GOOD, 2.5)
	Sfx.play_at(&"ui_open", self, -8.0, 0.9)
	if is_local:
		_end_heist_spectate()
	# Up off the floor where the body lies: stops the ragdoll, camera back.
	_rpc_ragdoll_end(feet, yaw)
	if is_local:
		_restore_local_control()


## Every peer: the downed flags and revive volume go; the body is the
## caller's business (standing up, a death, a respawn).
func _leave_downed() -> void:
	_downed = false
	_downed_in_heist = false
	_downed_left = 0.0
	_set_revive_volume(false)


func _build_revive_area() -> void:
	_revive_area = Interactable.new()
	_revive_area.name = "ReviveArea"
	_revive_area.display_name = display_name
	_revive_area.verb = "Revive"
	_revive_area.hold_time = REVIVE_SECONDS
	_revive_area.max_distance = REVIVE_REACH
	_revive_area.interact_priority = 3
	_revive_area.sound_on_interact = &""
	_revive_area.punch_on_interact = false
	_revive_area.enabled = false
	# Each peer's ragdoll settles a little differently.
	_revive_area.server_reach_slack = 1.5
	_revive_area.prompt_provider = func(_p: Node) -> String:
		return "Revive %s" % display_name
	var shape := CollisionShape3D.new()
	var ball := SphereShape3D.new()
	ball.radius = 0.85
	shape.shape = ball
	_revive_area.add_child(shape)
	add_child(_revive_area)
	_revive_area.collision_layer = 0
	_revive_area.interacted.connect(_on_revive_interacted)


func is_downed() -> bool:
	return _downed


## Downed outside a heist or mission. Out of the fight like any downed player
## ([method is_dead] is true), but what reacts to a death (a crew contract)
## waits for [method bleed_out], the normal death. WANTED does not wait: it
## clears on the down ([method PoliceChaseDirector._clear_dead_wanted]).
func is_session_downed() -> bool:
	return _downed and not _downed_in_heist


## 0..1 of the bleed-out left.
func downed_ratio() -> float:
	return clampf(_downed_left / DOWNED_SECONDS, 0.0, 1.0)


func downed_seconds_left() -> float:
	return maxf(_downed_left, 0.0)


## This peer's revive hold on the body (only the reviver's screen fills).
func revive_hold_ratio() -> float:
	return _revive_area.hold_ratio() if _revive_area != null else 0.0


## Where the HUD hangs the downed marker: over the lying body.
func downed_marker_point() -> Vector3:
	if character != null:
		return character.hips_world_position() + Vector3.UP * 0.9
	return global_position + Vector3.UP * 0.9


## Server: put this player at [param pos] alive and full (after a heist
## summary, everyone wakes up at Kastel HQ).
func respawn_at(pos: Vector3, yaw: float) -> void:
	if not NetUtil.is_server(self):
		return
	if carry != null:
		carry.force_drop()
	health = max_health
	_dead = false
	_downed = false
	_down_hit = {}
	_server_drop_stale_seats()
	_rpc_respawn.rpc(pos, yaw)


func debug_heal() -> void:
	if not NetUtil.is_server(self):
		return
	if _dead:
		var yaw := rotation.y
		health = max_health
		_dead = false
		_server_drop_stale_seats()
		_rpc_respawn.rpc(global_position, yaw)
		return
	health = max_health
	_sync_health()


## Server: a normal death (and [method respawn_at_default]) wakes the player up
## at the crew's starting home, the PlayersGarage
## ([method WorldRuntime.home_spawn_for_peer]).
func _respawn_at_apartment() -> void:
	if not NetUtil.is_server(self):
		return
	var pos := Vector3(0.0, 1.5, 0.0)
	var yaw := 0.0
	if WorldRuntime.current != null:
		var home := WorldRuntime.current.home_spawn_for_peer(peer_id)
		pos = (home["pos"] as Vector3) + Vector3.UP * 0.3
		yaw = float(home["yaw"])
	health = max_health
	_dead = false
	_server_drop_stale_seats()
	# Woken at the crib with nothing in hand: a gun the death left drawn (an
	# easy game keeps the bag) is put away, so the officers who stood down
	# ([PoliceChaseDirector]) only clock it again once it is drawn again.
	_server_set_holster(true)
	_rpc_respawn.rpc(pos, yaw)


@rpc("any_peer", "call_local", "reliable")
func _rpc_respawn(pos: Vector3, yaw: float) -> void:
	if not NetUtil.from_server(self):
		return
	_dead = false
	_corpse_limbs = 0
	_leave_downed()
	health = max_health
	health_changed.emit(health, max_health)
	var was_arrest := _arrest_view
	_arrest_view = false
	# Woken with empty hands: no carry pose left over from the death.
	CarryController.release_body_carry(self)
	if character != null:
		character.stop_ragdoll()
	if was_arrest:
		# Hands down: whatever is in hand shows again.
		if not is_local:
			_update_remote_hand(held_item_id)
		_sync_weapon_overlay()
	_ragdolling = false
	_ragdoll_left = 0.0
	_end_heist_spectate()
	_end_death_cam()
	_exit_ragdoll_camera()
	if is_in_vehicle():
		unmount_vehicle(pos, yaw)
	if is_sitting():
		force_stand()
	global_position = pos
	net_position = pos
	rotation.y = yaw
	net_yaw = yaw
	velocity = Vector3.ZERO
	reset_physics_interpolation()
	_pitch = 0.0
	_restore_default_collision()
	body_visual.visible = not is_local
	if camera_pivot != null:
		camera_pivot.position = Vector3(0.0, _camera_rest_y, 0.0)
		camera_pivot.rotation = Vector3.ZERO
	if camera != null:
		camera.position = Vector3.ZERO
		camera.rotation = Vector3.ZERO
	if is_local:
		_restore_local_control()


## Local: hands, camera and controllers back after a death, respawn or revive.
func _restore_local_control() -> void:
	var hud := UIManager.hud_node()
	if hud != null and hud.has_method(&"hide_death_recap"):
		hud.call(&"hide_death_recap")
	_apply_view_mode()
	_apply_active_camera()
	interaction.set_local(true)
	builder.set_local(true)
	if drill != null:
		drill.set_local(true)
	carry.set_local(true)
	if camera != null:
		camera.make_current()
	if WorldRuntime.current != null:
		WorldRuntime.current.use_menu_camera(false)


@rpc("any_peer", "call_local", "reliable")
func _rpc_ragdoll_begin(impulse: Vector3, from: Vector3, vehicle: bool = false, limbs: int = 0) -> void:
	if not NetUtil.from_server(self):
		return
	var already := _ragdolling
	_ragdolling = true
	net_smoking = false
	net_phone = false
	if is_local:
		if skate != null:
			skate.step_off(true)
		_abort_inventory_view()
		UIManager.close(&"inventory")
		UIManager.close(&"phone")
		UIManager.close(&"lockpick")
		UIManager.close(&"atm_breach")
		UIManager.close(&"car_lockpick")
	velocity = Vector3.ZERO
	if collider != null:
		collider.disabled = true
	body_visual.visible = true
	if character != null:
		if not already:
			character.start_ragdoll(get_rid(), 2)
		if vehicle:
			character.apply_vehicle_launch(impulse)
		else:
			character.apply_ragdoll_impulse(impulse, from)
		# Dead bodies only; the respawn (stop_ragdoll) makes it whole again.
		if limbs != 0 and _dead:
			character.dismember(limbs, true, impulse)
	Sfx.play_at(&"land", self, -12.0, randf_range(0.7, 0.95))
	# Dead and downed players keep their spectate camera on the body.
	if is_local and not is_dead():
		_enter_ragdoll_camera()


func _tick_ragdoll(delta: float) -> void:
	if is_local and character != null:
		if _view_in_frames() and (_spectating or _dead):
			pass  # In rendered frames (_process), following the drawn bodies.
		elif _spectating:
			_tick_spectate_cam(delta)
		elif _dead:
			_tick_death_cam(delta)
		else:
			camera_pivot.global_position = character.hips_world_position() + Vector3.UP * 0.45
	if net_carried_by != 0:
		if not NetUtil.is_server(self) and character != null:
			character.drag_ragdoll_to(net_drag, delta)
		return
	if NetUtil.is_server(self):
		_ragdoll_left -= delta
		if _ragdoll_left <= 0.0:
			_finish_ragdoll()


func _death_look_point() -> Vector3:
	if _arrest_view:
		# Standing: the chest, raised hands in frame.
		return global_position + Vector3.UP * 1.25
	if character != null:
		return character.hips_world_position() + Vector3.UP * 0.18
	return global_position + Vector3.UP * 0.7


func _begin_death_cam() -> void:
	_death_cam = true
	_death_cam_rise = 0.0
	if head != null:
		head.position = Vector3.ZERO
		head.rotation = Vector3.ZERO
	if camera != null:
		camera.position = Vector3.ZERO
		camera.rotation = Vector3.ZERO
	var hips := _death_look_point()
	var back := global_transform.basis.z
	back.y = 0.0
	if back.length_squared() < 0.04:
		back = Vector3.BACK
	_death_cam_base = hips + back.normalized() * death_cam_distance + Vector3.UP * death_cam_height
	if _arrest_view:
		# Beside the body and a little in front: the face, the raised hands
		# and the officers in front of it.
		var side := back.normalized().cross(Vector3.UP)
		var aside := (side * 0.82 - back.normalized() * 0.57).normalized()
		_death_cam_base = hips + aside * ARREST_CAM_DISTANCE + Vector3.UP * ARREST_CAM_HEIGHT
	_apply_death_cam()


func _tick_death_cam(delta: float) -> void:
	if not _death_cam:
		_begin_death_cam()
		return
	_death_cam_rise += delta * (ARREST_CAM_RISE if _arrest_view else death_cam_rise_speed)
	_apply_death_cam()


func _apply_death_cam() -> void:
	if camera_pivot == null:
		return
	camera_pivot.global_position = _death_cam_base + Vector3.UP * _death_cam_rise
	var look := _death_look_point()
	var from := camera.global_position if camera != null else camera_pivot.global_position
	var flat := Vector2(look.x - from.x, look.z - from.z)
	if flat.length() < 0.05:
		look += Vector3(0.05, 0.0, 0.0)
	camera_pivot.look_at(look, Vector3.UP)


func _end_death_cam() -> void:
	_death_cam = false
	_death_cam_rise = 0.0


func _handle_spectate_input(event: InputEvent) -> void:
	if not _spectating:
		return
	if event is InputEventMouseMotion and UIManager.gameplay_has_focus():
		var motion := event as InputEventMouseMotion
		_spectate_look(look_pixels(motion), GameConfig.mouse_sensitivity, GameConfig.invert_look_y)
		get_viewport().set_input_as_handled()
		return
	if not event.is_pressed():
		return
	# Downed players only look around their own body.
	if not UIManager.gameplay_has_focus() or _downed:
		return
	# Use / alt use (LMB / RMB, RT / LT) step through the living crew.
	if event.is_action_pressed(&"use_item"):
		_spectate_step(1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"alt_use_item"):
		_spectate_step(-1)
		get_viewport().set_input_as_handled()


func _spectate_look(relative: Vector2, sens: float, invert: bool) -> void:
	_spectate_yaw -= relative.x * sens
	var look_dir := -1.0 if invert else 1.0
	_spectate_pitch = clampf(
		_spectate_pitch + relative.y * sens * look_dir,
		deg_to_rad(-25.0), deg_to_rad(55.0))


# --------------------------------------------------------------------------
# Look (mouse and controller)
# --------------------------------------------------------------------------

## Mouse look reads the motion in screen pixels: the player gets its events
## in the 3D view's [SubViewport], where [member InputEventMouseMotion.relative]
## is divided by Pixelation and the window's stretch, so the look speed changed
## with both. A screen pixel turns as far as a view pixel did at 1920x1080,
## Pixelation 1/2 (3 screen pixels each then), so that setup keeps its feel.
const LOOK_SCREEN_SCALE := 1.0 / 3.0


## [param motion] as look pixels ([constant LOOK_SCREEN_SCALE]), the same at
## any Pixelation, window size or UI Scale.
static func look_pixels(motion: InputEventMouseMotion) -> Vector2:
	return motion.screen_relative * LOOK_SCREEN_SCALE


## The view may turn: gameplay focus, and the mouse is not a cursor (store
## build panel, casino table).
func _can_look() -> bool:
	return UIManager.gameplay_has_focus() \
		and not (store_build != null and store_build.is_cursor()) \
		and not (is_at_casino_table() and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED)


## Turns the view by [param relative] mouse pixels at [param sens] rad / px
## ([param vehicle_sens] for the drive orbit): the billiards cue, the car
## orbit, the seated head or the body and pitch. True when the turn was taken
## by the cue or the car (the mouse event counts as handled then).
func _look_by(relative: Vector2, sens: float, vehicle_sens: float, invert: bool) -> bool:
	if is_playing_billiards() and billiards_table.call(&"consume_look", relative):
		return true
	# The skate camera orbits; A / D steer the board.
	if skate != null and skate.owns_camera():
		skate.look(relative, sens, invert)
		return true
	if is_in_vehicle():
		_drive_orbit_yaw -= relative.x * vehicle_sens
		var dir := -1.0 if invert else 1.0
		_drive_orbit_pitch = clampf(
			_drive_orbit_pitch + relative.y * vehicle_sens * dir,
			deg_to_rad(-25.0), deg_to_rad(55.0))
		return true
	if is_sitting():
		_sit_look_yaw = wrapf(_sit_look_yaw - relative.x * sens, -PI, PI)
	else:
		rotation.y -= relative.x * sens
	var look_dir := -1.0 if invert else 1.0
	_pitch = clampf(_pitch - relative.y * sens * look_dir,
		-deg_to_rad(pitch_limit_degrees), deg_to_rad(pitch_limit_degrees))
	_apply_look_pivot()
	hand.report_look(relative)
	for view: PistolViewmodel in _fp_guns():
		view.report_look(relative)
	if arms_view != null:
		arms_view.report_look(relative)
	return false


## Right stick look ([method Pad.look_delta]) through the same path as the
## mouse, as mouse pixels at the mouse sensitivity (so the cue, the car orbit
## and the hand sway read it the same). Invert Y is the controller's own.
func _tick_pad_look(delta: float) -> void:
	var aiming := hand != null and bool(hand.get(&"_aiming"))
	var turn := Pad.look_delta(delta, aiming)
	if turn == Vector2.ZERO:
		return
	var sens := GameConfig.mouse_sensitivity
	var relative := turn / sens
	if _dead or _downed:
		if _spectating and UIManager.gameplay_has_focus():
			_spectate_look(relative, sens, false)
		return
	if _ragdolling or not _can_look():
		return
	_look_by(relative, sens, sens, false)


## Ping and the car radio / build rotate share D-pad up on a controller: in a
## car or in build mode that button is theirs.
func _ping_shadowed(event: InputEvent) -> bool:
	return (is_in_vehicle() and event.is_action(&"car_radio")) \
		or (is_store_building() and event.is_action(&"build_rotate"))


## Something for interact (E / X) to work on right now.
func _interact_has_target() -> bool:
	return (interaction != null and is_instance_valid(interaction.focused)) \
		or is_sitting() or is_in_vehicle() or is_playing_billiards() or is_drawing_board() \
		or (carry != null and (carry.is_carrying() or carry.e_grab_target() != null)) \
		or is_pushing_cart()


## On a controller X is interact and reload: a press that interacted with
## something is not also a reload.
func _reload_is_interact() -> bool:
	if not GameConfig.pad_shared("reload", "interact"):
		return false
	if not Pad.using_pad:
		return false
	return Time.get_ticks_msec() - _interact_used_ms < 200 or _interact_has_target()


func _begin_heist_spectate() -> void:
	_spectating = true
	_death_cam = false
	_set_camera_view(1)
	_third_person_arm = -1.0
	if head != null:
		head.position = Vector3.ZERO
		head.rotation = Vector3.ZERO
	if camera != null:
		camera.position = Vector3.ZERO
		camera.rotation = Vector3.ZERO
		camera.make_current()
	_spectate_pick(0)
	_apply_view_mode()
	var hud := UIManager.hud_node()
	if hud != null and hud.has_method(&"show_heist_spectate"):
		hud.call(&"show_heist_spectate", spectate_target_name())


func _end_heist_spectate() -> void:
	if not _spectating:
		return
	_spectating = false
	_spectate_target = null
	var hud := UIManager.hud_node()
	if hud != null and hud.has_method(&"hide_heist_spectate"):
		hud.call(&"hide_heist_spectate")


func _spectate_step(dir: int) -> void:
	var lives := _spectate_targets()
	if lives.is_empty():
		_spectate_target = null
		return
	var at := lives.find(_spectate_subject())
	if at < 0:
		at = 0
	_spectate_pick(at + dir)
	var hud := UIManager.hud_node()
	if hud != null and hud.has_method(&"show_heist_spectate"):
		hud.call(&"show_heist_spectate", spectate_target_name())


func _spectate_pick(index: int) -> void:
	var lives := _spectate_targets()
	if lives.is_empty():
		_spectate_target = null
		return
	var wrapped := posmod(index, lives.size())
	_spectate_target = lives[wrapped]
	var target := _spectate_subject()
	if target != null:
		_spectate_yaw = target.rotation.y
		_spectate_pitch = 0.15
	_third_person_arm = -1.0


func _spectate_targets() -> Array[Player]:
	if Heists != null:
		return Heists.living_players()
	var out: Array[Player] = []
	if not is_inside_tree():
		return out
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var other := node as Player
		if other != null and other != self and not other.is_dead():
			out.append(other)
	return out


func _spectate_subject() -> Player:
	if _spectate_target != null and is_instance_valid(_spectate_target) \
			and (not _spectate_target.is_dead() or (_spectate_target == self and _downed)):
		return _spectate_target
	var lives := _spectate_targets()
	if lives.is_empty():
		_spectate_target = null
		return null
	_spectate_target = lives[0]
	return _spectate_target


func _tick_spectate_cam(delta: float) -> void:
	var target := _spectate_subject()
	if target == null:
		return
	if camera == null or camera_pivot == null:
		return
	# Where the target is drawn (interpolated) this frame, not its last tick.
	var drawn := PhysicsUtil.drawn_position(target) - target.global_position
	var look := target.global_position + drawn + Vector3.UP * 1.42
	if target.character != null:
		look = target.character.hips_world_position() + drawn + Vector3.UP * 0.55
	var yaw := _spectate_yaw
	var pitch := _spectate_pitch
	var offset := third_person_offset
	var back := Vector3(sin(yaw), 0.0, cos(yaw)).normalized()
	var right := Vector3.UP.cross(back).normalized()
	var desired := look + back * offset.z + Vector3.UP * (offset.y + pitch * 1.6) + right * offset.x
	var excluded: Array[RID] = [get_rid(), target.get_rid()]
	if character != null:
		excluded.append_array(character.physical_rids())
	if target.character != null:
		excluded.append_array(target.character.physical_rids())
	var clipped := CameraClip.clip_arm(
		get_world_3d().direct_space_state, look, desired, excluded, 0.55, 0.2)
	var want := look.distance_to(clipped)
	_third_person_arm = CameraClip.smooth_length(_third_person_arm, want, delta)
	var span := look.distance_to(desired)
	var from := clipped
	if span > 0.0001:
		from = look + (desired - look) * (_third_person_arm / span)
	if from.distance_squared_to(look) < 0.0004:
		from = look + back * 1.6 + Vector3.UP * 0.4
	camera_pivot.global_position = from
	camera_pivot.look_at(look, Vector3.UP)
	if camera != null:
		camera.position = Vector3.ZERO
		camera.rotation = Vector3.ZERO


func _enter_ragdoll_camera() -> void:
	_set_camera_view(1)
	_third_person_arm = -1.0
	_apply_view_mode()
	if camera != null:
		camera.rotation = Vector3.ZERO


func _exit_ragdoll_camera() -> void:
	_set_camera_view(0)
	_third_person_arm = -1.0
	if camera != null:
		camera.position = Vector3.ZERO
		camera.rotation = Vector3.ZERO
	if camera_pivot != null:
		camera_pivot.position = Vector3(0.0, _camera_rest_y, 0.0)
		camera_pivot.rotation = Vector3(_pitch, 0.0, 0.0)


func _finish_ragdoll() -> void:
	if not NetUtil.is_server(self) or not _ragdolling:
		return
	if _dead:
		if net_carried_by != 0:
			net_carried_by = 0
		# The summary cinematic moves the whole crew to HQ when it ends.
		var held_down := Heists != null and (Heists.is_running() or Heists.crew_on_hold() \
			or Heists.summary_playing())
		if HqRaid != null and (HqRaid.is_running() or HqRaid.crew_on_hold()):
			held_down = true
		if held_down:
			if character != null and character.has_method(&"freeze_ragdoll"):
				character.freeze_ragdoll()
			return
		_respawn_at_apartment()
		return
	if net_carried_by != 0:
		return
	if _downed:
		# Settled (or let go after a drag): stay limp until revived or dead.
		if character != null:
			character.freeze_ragdoll()
		return
	var hips := character.hips_world_position() if character != null else global_position
	var feet := _ragdoll_snap_to_floor(hips)
	_rpc_ragdoll_end.rpc(feet, rotation.y)


@rpc("any_peer", "call_local", "reliable")
func _rpc_ragdoll_end(feet: Vector3, yaw: float) -> void:
	if not NetUtil.from_server(self):
		return
	if character != null:
		character.stop_ragdoll()
	_ragdolling = false
	_ragdoll_left = 0.0
	global_position = feet
	net_position = feet
	rotation.y = yaw
	net_yaw = yaw
	velocity = Vector3.ZERO
	reset_physics_interpolation()
	if collider != null:
		collider.disabled = false
	if not is_in_vehicle():
		_restore_default_collision()
	body_visual.visible = not is_local
	camera_pivot.position = Vector3(0.0, _camera_rest_y, 0.0)
	if is_local:
		_exit_ragdoll_camera()
		_apply_view_mode()
		_apply_active_camera()


func _ragdoll_snap_to_floor(at: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var params := PhysicsRayQueryParameters3D.create(
		at + Vector3.UP * 0.9, at + Vector3.DOWN * 3.0)
	params.collision_mask = 1 | 16
	params.exclude = ragdoll_exclude_rids()
	var hit := space.intersect_ray(params)
	if hit.is_empty():
		return Vector3(at.x, global_position.y, at.z)
	return Vector3(at.x, float(hit.position.y), at.z)


## Toggle sprint ([member GameConfig.sprint_toggle]): a sprint press (key or
## stick click) flips the latch; it lets go when the player stops, crouches or
## aims, and in a car, a seat or a ragdoll ([method _physics_process]).
func _tick_sprint_latch(can_press: bool, input_dir: Vector2) -> bool:
	if not can_press or noclip:
		_sprint_latched = false
		return false
	if Input.is_action_just_pressed(&"sprint"):
		_sprint_latched = not _sprint_latched
	if input_dir.length() < 0.2 or _crouching or Input.is_action_just_pressed(&"crouch") \
			or (hand != null and bool(hand.get(&"_aiming"))):
		_sprint_latched = false
	return _sprint_latched


## Toggle crouch: a crouch press flips the latch; sprint or jump stands up.
## Seats, cars and ragdolls clear it ([method _physics_process]).
func _tick_crouch_latch(can_press: bool) -> bool:
	if can_press and not noclip:
		if Input.is_action_just_pressed(&"crouch"):
			_crouch_latched = not _crouch_latched
		elif Input.is_action_just_pressed(&"sprint") or Input.is_action_just_pressed(&"jump"):
			_crouch_latched = false
	return _crouch_latched


func _set_crouching(value: bool) -> void:
	if _crouching == value:
		return
	# Refuse to stand up if something is directly overhead.
	if not value:
		var space := get_world_3d().direct_space_state
		var params := PhysicsRayQueryParameters3D.create(
			global_position + Vector3.UP * crouch_height,
			global_position + Vector3.UP * (stand_height + 0.2))
		params.exclude = [get_rid()]
		params.collision_mask = 1 | 16
		if not space.intersect_ray(params).is_empty():
			return
	_crouching = value

	var capsule := collider.shape as CapsuleShape3D
	var target_height := crouch_height if value else stand_height
	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(camera_pivot, ^"position:y", target_height, 0.16)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if capsule != null:
		var body_height := 1.15 if value else 1.8
		t.tween_property(capsule, ^"height", body_height, 0.16)
		t.tween_property(collider, ^"position:y", body_height * 0.5, 0.16)


func _tick_footsteps(speed: float, grounded: bool) -> void:
	var moving := is_local and grounded and speed > 0.45 and not _dead \
			and not _ragdolling and not is_in_vehicle() and not is_sitting()
	if not moving:
		if _footsteps != null and is_instance_valid(_footsteps) and _footsteps.playing:
			_footsteps.stop()
		return
	var steps := _footstep_player()
	if steps == null:
		return
	steps.pitch_scale = 1.12 if speed > walk_speed * 1.08 else 1.0
	if not steps.playing:
		steps.play()


func _footstep_player() -> AudioStreamPlayer3D:
	if _footsteps != null and is_instance_valid(_footsteps):
		return _footsteps
	var src := Sfx.stream(&"foot_steps")
	if src == null:
		return null
	var clip := src.duplicate() as AudioStream
	if clip is AudioStreamMP3:
		(clip as AudioStreamMP3).loop = true
	_footsteps = AudioStreamPlayer3D.new()
	_footsteps.name = "Footsteps"
	_footsteps.stream = clip
	_footsteps.bus = &"Sfx"
	_footsteps.volume_db = -8.0
	_footsteps.unit_size = 3.0
	_footsteps.max_distance = 22.0
	add_child(_footsteps)
	return _footsteps


# --------------------------------------------------------------------------
# Survival stats
# --------------------------------------------------------------------------

## Server: the void guard. A body below [constant KILL_Y] (the casino floor,
## the lowest one, is at -8.3) goes back to the last safe ground it stood on,
## or home ([method WorldRuntime.home_spawn_for_peer]) when that spot is gone
## or taken. Safe ground is sampled every [constant SAFE_GROUND_EVERY] s while
## the body stands on static World / PlacedProp ground on the map, and set by
## a checked car exit ([method Vehicle.pick_exit]).
func _tick_void_guard(delta: float) -> void:
	if is_in_vehicle() or is_sitting() or _dead or _ragdolling or _spectating:
		return
	if global_position.y < KILL_Y:
		_recover_from_void()
		return
	_safe_ground_wait -= delta
	if _safe_ground_wait > 0.0:
		return
	_safe_ground_wait = SAFE_GROUND_EVERY
	var grounded := is_on_floor() if is_local else net_state != MoveState.AIR
	if not grounded or not is_inside_tree():
		return
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.3,
		global_position + Vector3.DOWN * 0.6, 1 | 16)
	var hit := space.intersect_ray(q)
	if hit.is_empty() or not (hit.collider is StaticBody3D) or (hit.normal as Vector3).y < 0.7:
		return
	note_safe_ground(hit.position)


## Local: the map's overhead camera is up ([param on]) or went away. While it
## is up, and after it until the body stands on that floor again (at most
## [param linger] s), a body that drops through the floor of the interior it
## stood in when the map opened goes back where it stood.
func guard_floor(on: bool, linger: float = 0.0) -> void:
	if not is_local:
		return
	if on:
		_floor_guard_t = INF
		_floor_guard_at = Vector3.INF
		if is_on_floor() and not is_in_vehicle() and not is_sitting() and not _ragdolling \
				and BuildingInterior.around(global_position + Vector3.UP * 0.5, get_tree()) != null:
			_floor_guard_at = global_position
	elif _floor_guard_t == INF:
		_floor_guard_t = linger


## True while [method guard_floor] watches this body (the smoke test).
func floor_guarded() -> bool:
	return _floor_guard_t > 0.0 and _floor_guard_at != Vector3.INF


func _tick_floor_guard(delta: float) -> void:
	if _floor_guard_t != INF:
		_floor_guard_t -= delta
	if _floor_guard_at == Vector3.INF or _floor_guard_t <= 0.0:
		_floor_guard_t = 0.0
		_floor_guard_at = Vector3.INF
		return
	if is_in_vehicle() or is_sitting() or _dead or _ragdolling or _spectating:
		return
	var drop := _floor_guard_at.y - global_position.y
	var flat := Vector2(global_position.x - _floor_guard_at.x, global_position.z - _floor_guard_at.z).length()
	if _floor_guard_t != INF and is_on_floor() and absf(drop) < 0.3:
		# Map closed and the floor held: done.
		_floor_guard_t = 0.0
		_floor_guard_at = Vector3.INF
		return
	if drop < FLOOR_GUARD_DROP or flat > FLOOR_GUARD_REACH:
		return
	var home := BuildingInterior.around(_floor_guard_at + Vector3.UP * 0.5, get_tree())
	if home != null:
		home.refresh_activation()
	print("[floor guard] fell %.1f m through an interior floor, back at %s" % [drop, _floor_guard_at])
	teleport(_floor_guard_at + Vector3.UP * 0.05)


## Server: [param at] (feet) is somewhere this player can stand.
func note_safe_ground(at: Vector3) -> void:
	if Vehicle.on_playable_map(at):
		_safe_ground = at


## Server: last safe spot this body stood on ([constant Vector3.INF] when none).
func safe_ground() -> Vector3:
	return _safe_ground


func _recover_from_void() -> void:
	var to := Vector3.INF
	if _safe_ground != Vector3.INF and _standable(_safe_ground):
		to = _safe_ground + Vector3.UP * 0.1
	if to == Vector3.INF:
		to = Vector3(0.0, 1.5, 0.0)
		if WorldRuntime.current != null:
			to = (WorldRuntime.current.home_spawn_for_peer(peer_id)["pos"] as Vector3) + Vector3.UP * 0.3
		_safe_ground = Vector3.INF
	print("[void guard] peer %d fell to y %.1f, back at %s" % [peer_id, global_position.y, to])
	if carry != null:
		carry.force_drop()
	apply_owned_teleport(to)


## Ground still under [param feet] and room for the capsule there.
func _standable(feet: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(feet + Vector3.UP * 0.4, feet + Vector3.DOWN * 0.4, 1 | 16)
	if space.intersect_ray(q).is_empty():
		return false
	if collider == null or collider.shape == null:
		return true
	var fit := PhysicsShapeQueryParameters3D.new()
	fit.shape = collider.shape
	fit.collision_mask = Vehicle.EXIT_MASK
	fit.exclude = [get_rid()]
	fit.transform = Transform3D(Basis.IDENTITY, feet + collider.position + Vector3.UP * 0.2)
	return space.intersect_shape(fit, 1).is_empty()


func _tick_survival(delta: float) -> void:
	if not GameState.clock_running:
		return
	hunger = maxf(0.0, hunger - hunger_per_second * delta)

	_stat_accumulator += delta
	if _stat_accumulator >= 2.0:
		_stat_accumulator = 0.0
		_push_stats()

	if hunger < 20.0 and not _hunger_warned:
		_hunger_warned = true
		_tell_owner("You are getting hungry.", UIManager.ToastKind.WARN)
	elif hunger > 40.0:
		_hunger_warned = false


func _push_stats() -> void:
	if not NetUtil.is_server(self):
		return
	stats_changed.emit(hunger)
	if _can_reach_owner():
		_apply_stats.rpc_id(peer_id, hunger)


func sync_bank() -> void:
	if not NetUtil.is_server(self):
		return
	bank_changed.emit()
	if _can_reach_owner():
		_rpc_bank.rpc_id(peer_id, bank_balance, atm_week_index, atm_week_deposited)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_bank(balance: int, week: int, deposited: int) -> void:
	if not NetUtil.from_server(self):
		return
	bank_balance = maxi(0, balance)
	atm_week_index = week
	atm_week_deposited = maxi(0, deposited)
	bank_changed.emit()


## Server -> owning client message that also works when the owner is the host.
func _tell_owner(message: String, kind: int) -> void:
	if is_local:
		UIManager.toast(message, kind as UIManager.ToastKind)
	elif _can_reach_owner():
		_notify.rpc_id(peer_id, message, kind)


func _can_reach_owner() -> bool:
	return _peer_synced and multiplayer.multiplayer_peer != null \
		and peer_id != NetUtil.SERVER_ID and multiplayer.get_peers().has(peer_id)


@rpc("any_peer", "call_remote", "reliable")
func _apply_stats(new_hunger: float) -> void:
	if not NetUtil.from_server(self):
		return
	hunger = new_hunger
	stats_changed.emit(hunger)


@rpc("any_peer", "call_remote", "reliable")
func _notify(message: String, kind: int) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(message, kind as UIManager.ToastKind)


# --------------------------------------------------------------------------
# Inventory plumbing
# --------------------------------------------------------------------------

func _on_selection_changed(_index: int) -> void:
	# A bite, drink or pour in the first-person arms stops for the new slot
	# (the server still eats a unit whose bite was already scheduled).
	if is_local and hand != null and hand.is_consuming() and not hand.is_gulping():
		hand.stop_consume()
	if NetUtil.is_server(self):
		# A slot whose item was put away stays put away ([member holster_marks]).
		_set_holster_quietly(is_slot_holstered(inventory.selected_index))
		_refresh_held_item()
		# The old slot's item goes back in the pocket and the new one comes up now.
		refresh_hand_proxy()
		return
	if not is_local:
		return
	# A client switches its own quick slot at once ([method Inventory.request_select]);
	# the server's held_item_id follows for everyone else.
	_set_holster_quietly(is_slot_holstered(inventory.selected_index))
	if carry != null:
		carry.put_away_proxy_locally(inventory.selected_item_id())
	if hand != null and hand.is_consuming():
		_notify_held_tools(inventory.selected_item())
		return
	_apply_local_hand_item(_hand_item_id())
	_sync_local_body_item()
	_notify_held_tools(inventory.selected_item())


func _on_inventory_changed() -> void:
	if NetUtil.is_server(self):
		_sanitize_armor()
		_refresh_held_item()
	if is_local:
		if hand != null and hand.is_consuming():
			_notify_held_tools(inventory.selected_item())
			return
		_apply_local_hand_item(_hand_item_id())
		_sync_local_body_item()
		_notify_held_tools(inventory.selected_item())


func _notify_held_tools(item: ItemData) -> void:
	# A holstered slot item aims no ghost and no drill.
	if is_weapon_holstered():
		item = null
	if builder != null:
		builder.on_selection_changed(item)
	if drill != null:
		drill.on_selection_changed(item)


func magazine_rounds(id: StringName) -> int:
	var item := ItemDB.get_item(id)
	if item == null or not item.uses_magazine():
		return 0
	if not mag_ammo.has(id):
		mag_ammo[id] = item.magazine_size
	return int(mag_ammo[id])


func set_magazine_rounds(id: StringName, amount: int) -> void:
	var item := ItemDB.get_item(id)
	if item == null or not item.uses_magazine():
		return
	var next := clampi(amount, 0, item.magazine_size)
	if magazine_rounds(id) == next:
		if NetUtil.is_server(self):
			sync_magazine(id)
		return
	mag_ammo[id] = next
	magazine_changed.emit()
	if NetUtil.is_server(self):
		sync_magazine(id)


func sync_magazine(id: StringName) -> void:
	if not NetUtil.is_server(self) or not is_inside_tree():
		return
	if multiplayer.multiplayer_peer == null or is_local:
		return
	_rpc_magazine.rpc_id(peer_id, String(id), magazine_rounds(id))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_magazine(id: String, amount: int) -> void:
	if not NetUtil.from_server(self):
		return
	if not is_local:
		return
	var key := StringName(id)
	var item := ItemDB.get_item(key)
	if item == null or not item.uses_magazine():
		return
	var next := clampi(amount, 0, item.magazine_size)
	if magazine_rounds(key) == next:
		return
	mag_ammo[key] = next
	magazine_changed.emit()


func is_reloading() -> bool:
	return _reloading


func begin_reload(seconds: float) -> void:
	_reloading = true
	if _reload_tween != null and _reload_tween.is_valid():
		_reload_tween.kill()
	_reload_tween = create_tween()
	_reload_tween.tween_interval(maxf(0.08, seconds))
	_reload_tween.tween_callback(func() -> void: _reloading = false)


func cancel_reload() -> void:
	_reloading = false
	if _reload_tween != null and _reload_tween.is_valid():
		_reload_tween.kill()


func ammo_hud_text(item: ItemData) -> String:
	if item == null or not item.is_gun() or item.ammo_item_id == &"":
		return ""
	var reserve := inventory.count_of(item.ammo_item_id) if inventory != null else 0
	if item.uses_magazine():
		return "%d/%d" % [magazine_rounds(item.id), reserve]
	return str(reserve)


func _apply_local_hand_item(id: StringName) -> void:
	if hand == null:
		return
	# Any inventory change re-applies the hand; only a different item ends a reload.
	if _reloading and not _gun_view_holds(id):
		cancel_reload()
	var use_view := false
	var at_table := is_playing_billiards()
	var holster_out := is_weapon_holstered() and id == &""
	for view: PistolViewmodel in _fp_guns():
		var on := view.handles(id) and not at_table
		if on:
			view.set_equipped(true)
			use_view = true
		elif holster_out and view.is_equipped():
			use_view = view.begin_holster() or view.is_holstering()
		else:
			view.set_equipped(false)
			use_view = use_view or view.is_holstering()
	if arms_view != null:
		arms_view.set_equipped(not use_view and not at_table and id == &"")
	hand.set_item(&"" if use_view else _visual_held_id(id))


func _gun_view_holds(id: StringName) -> bool:
	for view: PistolViewmodel in _fp_guns():
		if view.is_equipped() and view.handles(id):
			return true
	return false


func _refresh_held_item() -> void:
	_prune_holster_marks()
	var selected := inventory.selected_item()
	if weapon_holstered and (selected == null or not selected.is_holsterable()
			or not is_slot_holstered(inventory.selected_index)):
		weapon_holstered = false
	held_item_id = &"" if weapon_holstered else inventory.selected_item_id()
	var held := ItemDB.get_item(held_item_id)
	if held == null or not held.is_smoke():
		net_smoking = false
	net_stowed = _stowed_guns()
	_sync_weapon_overlay()


## Server: one of each gun in the inventory, minus the one in hand.
func _stowed_guns() -> String:
	var ids := PackedStringArray()
	for i in inventory.slots.size():
		var id := inventory.slot_id(i)
		if id == &"" or id == held_item_id or ids.has(String(id)):
			continue
		var item := ItemDB.get_item(id)
		if item != null and item.is_gun():
			ids.append(String(id))
	return ",".join(ids)


func _apply_stowed() -> void:
	if character != null:
		character.set_stowed_weapons(net_stowed.split(",", false))


func _set_held_item_id(id: StringName) -> void:
	if held_item_id == id:
		return
	held_item_id = id
	var next := ItemDB.get_item(id)
	if next == null or not next.is_smoke():
		net_smoking = false
	if not is_node_ready():
		return
	if is_local:
		# The owner's own quick slot leads (it may already be a pick or two
		# past this synced value); the hands follow it, not the stream.
		var local_id := _hand_item_id()
		if hand != null and hand.is_consuming():
			_notify_held_tools(ItemDB.get_item(local_id))
		else:
			_apply_local_hand_item(local_id)
			_notify_held_tools(ItemDB.get_item(local_id))
		_sync_local_body_item()
	else:
		_update_remote_hand(id)
	_sync_weapon_overlay()


func _sync_weapon_overlay() -> void:
	if character == null:
		return
	if _arrest_view:
		# Hands up, nothing in them (an arrest).
		character.set_weapon_overlay(false)
		return
	if is_playing_billiards():
		# The cue in hand plays TP_Hold_Cue on the hold layers (CharacterVisual
		# reads it off the held cue); rigs without it fall back on the
		# shotgun hold.
		var cue := _billiards_shows_cue() and not net_phone and not character.has_tp_holds()
		character.set_weapon_overlay(cue, cue)
		return
	if is_pushing_cart():
		# Both hands forward on the handle: the long-gun hold reads as that.
		character.set_weapon_overlay(true, true)
		return
	var item := ItemDB.get_item(held_item_id)
	# A prop in both hands hides the quick-slot item, a gun too: the body
	# carries ([method note_carried_prop]) instead of aiming.
	var gun := item != null and item.is_gun() and not net_phone and character.carry_prop() == null
	character.set_weapon_overlay(gun, gun and item.long_gun)


func _update_remote_hand(id: StringName) -> void:
	if character != null:
		character.set_held_item(&"" if _arrest_view else _visual_held_id(id))


# --------------------------------------------------------------------------
# Holster
# --------------------------------------------------------------------------

## What the local hands show: the selected slot, or nothing while its item
## is holstered (X works on any pocket item, not only weapons).
func _hand_item_id() -> StringName:
	if inventory == null:
		return held_item_id
	if is_weapon_holstered():
		return &""
	return inventory.selected_item_id()


## True while the quick slot's item is put away (hands empty): a weapon,
## food, a tool, anything.
func is_weapon_holstered() -> bool:
	if not weapon_holstered or inventory == null:
		return false
	var item := inventory.selected_item()
	return item != null and item.is_holsterable()


## Quick slot [param index] still holds the item X put away there
## ([member holster_marks]); selecting it keeps the hands empty.
func is_slot_holstered(index: int) -> bool:
	if inventory == null or index < 0 or index >= holster_marks.size():
		return false
	var id := StringName(holster_marks[index])
	if id == &"" or inventory.slot_id(index) != id:
		return false
	var item := ItemDB.get_item(id)
	return item != null and item.is_holsterable()


## Server: mark (or clear) the selected slot's item as put away.
func _mark_holster_slot(on: bool) -> void:
	if inventory == null:
		return
	var index := inventory.selected_index
	var marks := holster_marks.duplicate()
	if marks.size() != Inventory.HOTBAR_SIZE:
		marks.resize(Inventory.HOTBAR_SIZE)
	var id := String(inventory.slot_id(index)) if on else ""
	if marks[index] == id:
		return
	marks[index] = id
	holster_marks = marks


## Server: a put-away item that left its slot (dropped, used up, moved,
## stowed) takes its mark along.
func _prune_holster_marks() -> void:
	if inventory == null or holster_marks.is_empty():
		return
	var marks := holster_marks.duplicate()
	var changed := false
	for i in marks.size():
		if marks[i] != "" and (i >= Inventory.HOTBAR_SIZE or inventory.slot_id(i) != StringName(marks[i])):
			marks[i] = ""
			changed = true
	if changed:
		holster_marks = marks


## A slot change: the hands follow the new slot's put-away state without the
## holster click (the slot change has its own tick).
func _set_holster_quietly(on: bool) -> void:
	_holster_quiet = true
	weapon_holstered = on
	_holster_quiet = false


func _set_holster_marks(marks: PackedStringArray) -> void:
	if marks == holster_marks:
		return
	holster_marks = marks
	holster_marks_changed.emit()


## The selected quick slot holds an item X can put away or take back out.
func can_holster() -> bool:
	if _dead or _ragdolling or is_in_vehicle() or is_playing_billiards() or inventory == null:
		return false
	var item := inventory.selected_item()
	return item != null and item.is_holsterable()


## The weapon the hands actually hold, or null for empty hands / holstered.
func drawn_weapon() -> ItemData:
	if inventory == null or is_weapon_holstered():
		return null
	var item := inventory.selected_item()
	return item if item != null and item.is_weapon() else null


func _on_view_holster_finished() -> void:
	if not is_local or hand == null or hand.is_consuming():
		return
	_apply_local_hand_item(_hand_item_id())


func request_toggle_holster() -> void:
	if not can_holster() or is_pushing_cart():
		return
	# A prop in the hands put the weapon away; it comes back when they are free.
	if carry != null and carry.holds_hands_only():
		return
	# Mid-bite: the unit is already on its way down.
	if hand != null and hand.is_consuming():
		return
	var want := not weapon_holstered
	if NetUtil.is_server(self):
		_server_set_holster(want)
	else:
		# Predicted here: after a slot pick in the same breath (a number key
		# onto a put-away slot) the server's flag can end where it started,
		# and its on-change sync would never correct this copy.
		weapon_holstered = want
		_rpc_set_holster.rpc_id(NetUtil.SERVER_ID, want)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_set_holster(on: bool) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_set_holster(on)


func _server_set_holster(on: bool) -> void:
	var item := inventory.selected_item() if inventory != null else null
	if on and (item == null or not item.is_holsterable()):
		return
	if not on and carry != null and carry.holds_hands_only():
		return
	_mark_holster_slot(on)
	if weapon_holstered == on:
		return
	weapon_holstered = on
	_refresh_held_item()
	# A pan floating in the hands goes back in the pocket (or comes back
	# out) now, not on the next proxy tick.
	refresh_hand_proxy()


func _set_weapon_holstered(on: bool) -> void:
	if weapon_holstered == on:
		return
	weapon_holstered = on
	if not is_node_ready():
		return
	if is_local:
		if on and carry != null:
			carry.put_away_proxy_locally(&"")
		if hand != null and not hand.is_consuming():
			_apply_local_hand_item(_hand_item_id())
		_sync_local_body_item()
		_notify_held_tools(inventory.selected_item() if inventory != null else null)
		if not _holster_quiet:
			Sfx.play_ui(&"ui_click", -14.0)
	holster_changed.emit(on)
	_sync_weapon_overlay()


## Server: G with nothing held as a prop (a gun, armor, a furniture kit):
## one of the selected stack is tossed forward. An unpaid tag, pan contents
## and armor wear ride along. A stack the world cannot take (the prop
## spawner is full, [method WorldRuntime.has_spawn_room]) goes back into its
## bag slot with [constant WorldRuntime.SPAWN_FULL_TEXT]: a drop, a G stash or
## a storage window put never deletes it.
func _on_drop_requested(id: StringName, count: int, extra: Dictionary = {}) -> void:
	if not NetUtil.is_server(self):
		return
	if not WorldRuntime.has_spawn_room():
		_undo_drop(id, count, extra)
		return
	if _stash_into != null and is_instance_valid(_stash_into):
		# G at an open drawer: the stack lands on a free spot inside and its
		# model flies in from the hands.
		var at := _stash_into.free_slot_position() if _stash_socket < 0 \
			else _stash_into.to_global(_stash_into.socket_point(_stash_socket))
		var stashed := WorldRuntime.spawn_pickup(id, count, at,
			Vector3.ZERO, -1, false, _stash_from) as ItemPickup
		if stashed == null:
			_undo_drop(id, count, extra)
		else:
			stashed.adopt_slot_extra(extra)
			_own_unpaid(stashed)
			if _stash_socket < 0 or not _stash_into.stow_in_socket(stashed, _stash_socket):
				_stash_into.stow_spawned(stashed)
			if _stash_hidden:
				stashed.server_hide_until_fly()
				_window_puts.append(stashed)
		return
	var origin := global_position + Vector3.UP * 1.2 + (-global_basis.z) * 0.8
	var dropped := WorldRuntime.spawn_pickup(id, count, origin,
		(-global_basis.z) * 3.0 + Vector3.UP * 2.0) as ItemPickup
	if dropped == null:
		_undo_drop(id, count, extra)
		return
	dropped.adopt_slot_extra(extra)
	_own_unpaid(dropped)


## Server: a drop that could not spawn goes back where it came from.
func _undo_drop(id: StringName, count: int, extra: Dictionary) -> void:
	var left := inventory.restore_drop(inventory.dropping_index, id, count, extra)
	if left > 0:
		# The bag was just emptied by this drop, so this should not happen.
		push_warning("Player: %d %s did not fit back into the bag" % [left, id])
	_toast_owner(WorldRuntime.SPAWN_FULL_TEXT, UIManager.ToastKind.WARN)


## Server: unpaid goods out of the bag stay this player's to pay for, wherever
## they land ([method Stores.left_goods]).
func _own_unpaid(pickup: ItemPickup) -> void:
	if pickup.unpaid != "":
		pickup.unpaid_by = peer_id


## Local: the open drawer, cabinet or fridge shelf the crosshair is on, with a
## free spot, or null. Only furniture storage ([StorageContainer]), not vans
## or pans.
func stash_target() -> StorageVolume:
	if camera == null or not is_inside_tree():
		return null
	if not carry.is_carrying() and inventory.is_slot_empty(inventory.selected_index):
		return null
	var from := aim_origin()
	var to := from + aim_direction() * STASH_REACH
	var q := PhysicsRayQueryParameters3D.create(from, to, 1 | 16 | StorageVolume.LAYER)
	q.exclude = [get_rid()]
	if carry.is_carrying() and carry.holding is CollisionObject3D:
		q.exclude.append((carry.holding as CollisionObject3D).get_rid())
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var point: Vector3 = hit["position"] if not hit.is_empty() else to
	var best: StorageVolume = null
	var best_d := INF
	for node: Node in get_tree().get_nodes_in_group(StorageVolume.GROUP):
		var vol := node as StorageVolume
		if vol == null or not vol.is_open() or _furniture_of(vol) == null \
				or StorageSockets.retired(vol):
			continue
		if not vol.has_space() and (carry.is_carrying() or not _stack_room_seen(vol)):
			continue
		var local := vol.to_local(point)
		var half := vol.size * 0.5 + Vector3.ONE * STASH_SLACK
		if absf(local.x) > half.x or absf(local.y) > half.y or absf(local.z) > half.z:
			continue
		var d := local.length_squared()
		if d < best_d:
			best_d = d
			best = vol
	return best


static func _furniture_of(vol: Node) -> StorageContainer:
	var up := vol.get_parent()
	while up != null:
		if up is StorageContainer:
			return up as StorageContainer
		up = up.get_parent()
	return null


func request_stash(vol: StorageVolume) -> void:
	if NetUtil.is_server(self):
		_server_stash(vol)
	else:
		_rpc_stash.rpc_id(NetUtil.SERVER_ID, get_path_to(vol))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_stash(path: NodePath) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_stash(get_node_or_null(path) as StorageVolume)


## Server: what is in the hands, or else the whole selected stack, goes onto
## a free spot of [param vol] and flies in from the hands. The selected stack
## tops up the same item already in the piece first ([method _stack_into_storage]).
func _server_stash(vol: StorageVolume) -> void:
	if vol == null or not vol.is_open() or _furniture_of(vol) == null \
			or StorageSockets.retired(vol):
		return
	if not vol.has_space() and (carry.is_carrying() or inventory.is_slot_empty(inventory.selected_index)):
		return
	if aim_origin().distance_to(vol.global_position) > STASH_REACH + vol.size.length() * 0.5 + STORAGE_REACH_SLACK:
		_toast_owner("Too far.", UIManager.ToastKind.WARN)
		return
	if not _stash_fits(vol):
		# A jerry can, kit or box at a drawer: it stays in the hands.
		_toast_owner(StorageVolume.TOO_BIG_TEXT, UIManager.ToastKind.WARN)
		return
	var from := aim_origin() + aim_direction() * 0.45 + Vector3.DOWN * 0.25
	if carry.is_carrying() and carry.is_holding_proxy():
		# The pan shown in the hands is the selected stack: the whole stack goes in.
		carry._server_drop(false, false)
	elif carry.is_carrying():
		if carry.is_dragging_body():
			return
		var body := carry.holding
		carry._server_drop(false, true)
		if not is_instance_valid(body) or body.is_queued_for_deletion() or carry.holding == body:
			return
		if vol.stow_spawned(body) and body is ItemPickup:
			(body as ItemPickup).fly_in_from(from)
		Sfx.play_at(&"place", vol, -10.0, 1.1)
		return
	if inventory.is_slot_empty(inventory.selected_index):
		return
	# On top of the same item already in there first; the rest takes a spot.
	var id := inventory.slot_id(inventory.selected_index)
	var stacked := _stack_into_storage(vol, -1, inventory.selected_index, from)
	if inventory.slot_id(inventory.selected_index) != id:
		Sfx.play_at(&"place", vol, -10.0, 1.1)
		return
	if not vol.has_space():
		if stacked > 0:
			Sfx.play_at(&"place", vol, -10.0, 1.1)
		_toast_owner("Full.", UIManager.ToastKind.WARN)
		return
	_stash_into = vol
	_stash_from = from
	inventory.drop_slot(inventory.selected_index, -1)
	_stash_into = null
	Sfx.play_at(&"place", vol, -10.0, 1.1)


## Server: what G would put away ([method _server_stash]: the prop in the
## hands, else the selected stack) fits [param vol] ([method StorageVolume.takes_body]).
func _stash_fits(vol: StorageVolume) -> bool:
	if carry.is_carrying() and not carry.is_holding_proxy():
		return vol.takes_body(carry.holding)
	if inventory.is_slot_empty(inventory.selected_index):
		return true
	return vol.takes(inventory.slot_id(inventory.selected_index))


# --------------------------------------------------------------------------
# Storage window: the bag beside a cabinet's sockets ([StorageSockets])
# --------------------------------------------------------------------------

## Gap between the flights when the storage window closes, seconds.
const STORAGE_FLY_GAP := 0.07
## The first flight waits for the window to fold away, seconds.
const STORAGE_FLY_START := 0.16
## Host: metres past the storage window's own reach a request is still
## taken (this copy of a client's eye trails it; [method _in_storage_reach]).
const STORAGE_REACH_SLACK := 0.6


## Local: the crosshair is on an empty socket of open furniture storage
## with free hands: open its window beside the bag. False when it is not.
func open_storage_at_aim() -> bool:
	if carry == null or carry.is_carrying() or not UIManager.gameplay_has_focus():
		return false
	var aim := StorageSockets.aim(self)
	if aim.is_empty() or not bool(aim.get("free", false)) or aim.get("container") == null:
		return false
	var sheet := UIManager.find_window(&"inventory") as InventoryWindow
	if sheet == null:
		return false
	var piece := aim["container"] as StorageContainer
	if piece.has_method(&"request_window"):
		# A chest of drawers someone else has open: the host counts this
		# window too, so the trays stay out until it closes ([Drawer]).
		piece.call(&"request_window")
		return true
	sheet.open_storage(piece, aim.get("point", Vector3.INF))
	return true


## Local: the storage window puts bag slot [param bag_index] on socket
## [param socket] of [param vol]: on top of the same item in the piece first
## ([method _stack_into_storage]), the rest there (the furniture's first
## free socket when that one is taken). Shows when the window closes.
func request_storage_put(vol: StorageVolume, socket: int, bag_index: int) -> void:
	if vol == null:
		return
	if NetUtil.is_server(self):
		_server_storage_put(vol, socket, bag_index)
	else:
		_rpc_storage_put.rpc_id(NetUtil.SERVER_ID, get_path_to(vol), socket, bag_index)


## Local: the storage window takes the [param item_id] stack on socket
## [param socket] of [param vol] into bag slot [param bag_index] (or the
## first slot with room). It flies over when the window closes.
func request_storage_take(vol: StorageVolume, socket: int, item_id: StringName,
		bag_index: int = -1) -> void:
	if vol == null:
		return
	if NetUtil.is_server(self):
		_server_storage_take(vol, socket, item_id, bag_index)
	else:
		_rpc_storage_take.rpc_id(NetUtil.SERVER_ID, get_path_to(vol), socket, item_id, bag_index)


## Local: MMB on socket [param socket] of [param vol] in the storage window
## splits its [param item_id] stack; the smaller half goes onto
## [param to_socket] of [param to_vol] (or the nearest free socket).
func request_storage_split(vol: StorageVolume, socket: int, item_id: StringName,
		to_vol: StorageVolume, to_socket: int) -> void:
	if vol == null:
		return
	if NetUtil.is_server(self):
		_server_storage_split(vol, socket, item_id, to_vol, to_socket)
	else:
		_rpc_storage_split.rpc_id(NetUtil.SERVER_ID, get_path_to(vol), socket, item_id,
			get_path_to(to_vol) if to_vol != null else NodePath(), to_socket)


## Local: a drag between two slots of the storage window moves the
## [param item_id] stack on [param socket] of [param vol] onto
## [param to_socket] of [param to_vol] (same piece): onto an empty socket it
## moves, onto the same item it stacks, onto another stack they swap.
func request_storage_move(vol: StorageVolume, socket: int, item_id: StringName,
		to_vol: StorageVolume, to_socket: int) -> void:
	if vol == null or to_vol == null:
		return
	if NetUtil.is_server(self):
		_server_storage_move(vol, socket, item_id, to_vol, to_socket)
	else:
		_rpc_storage_move.rpc_id(NetUtil.SERVER_ID, get_path_to(vol), socket, item_id,
			get_path_to(to_vol), to_socket)


## Local: the storage window closed. What went in flies in from the hands,
## what came out flies from where it lay.
func request_storage_closed() -> void:
	if NetUtil.is_server(self):
		_server_storage_closed()
	else:
		_rpc_storage_closed.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_storage_put(path: NodePath, socket: int, bag_index: int) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_storage_put(get_node_or_null(path) as StorageVolume, socket, bag_index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_storage_take(path: NodePath, socket: int, item_id: StringName, bag_index: int) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_storage_take(get_node_or_null(path) as StorageVolume, socket, item_id, bag_index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_storage_split(path: NodePath, socket: int, item_id: StringName, to_path: NodePath,
		to_socket: int) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_storage_split(get_node_or_null(path) as StorageVolume, socket, item_id,
		get_node_or_null(to_path) as StorageVolume if not to_path.is_empty() else null, to_socket)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_storage_move(path: NodePath, socket: int, item_id: StringName, to_path: NodePath,
		to_socket: int) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_storage_move(get_node_or_null(path) as StorageVolume, socket, item_id,
		get_node_or_null(to_path) as StorageVolume, to_socket)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_storage_closed() -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	_server_storage_closed()


## Server: [param vol] is open furniture storage within reach of this player.
func _storage_usable(vol: StorageVolume) -> bool:
	if vol == null or not is_instance_valid(vol) or not vol.is_inside_tree() or not vol.is_open():
		return false
	var piece := StorageSockets.container_of(vol)
	return piece != null and _in_storage_reach(piece)


## Server: the eye is within the storage window's own reach of an open
## volume of [param piece] ([method InventoryWindow._storage_still_usable]:
## [constant InventoryWindow.STORAGE_LEAVE] past the box's half diagonal, any
## volume of the piece), plus [constant STORAGE_REACH_SLACK] for this copy of
## a client trailing its own. The host used to measure the one volume clicked
## with a shorter reach, so a click the open window still offered (a far
## shelf of a tall cabinet, a step back) was dropped without a word.
func _in_storage_reach(piece: StorageContainer) -> bool:
	var eye := aim_origin()
	for other: StorageVolume in StorageSockets.volumes_of(piece):
		var reach := InventoryWindow.STORAGE_LEAVE + other.size.length() * 0.5 + STORAGE_REACH_SLACK
		if other.is_open() and eye.distance_to(other.global_position) <= reach:
			return true
	return false


## Server: a storage window request on [param vol] was refused before it got
## to the stack: say why when the player can do something about it (step
## closer). A shut or vanished piece needs no words: the window dims its
## slots or closes.
func _storage_refused(vol: StorageVolume) -> void:
	if vol == null or not is_instance_valid(vol) or not vol.is_inside_tree() or not vol.is_open():
		return
	var piece := StorageSockets.container_of(vol)
	if piece != null and not _in_storage_reach(piece):
		_toast_owner("Too far.", UIManager.ToastKind.WARN)


## Server: bag slot [param bag_index] tops up the same item in the piece
## ([method _stack_into_storage]), then the rest goes onto [param socket] (or
## the furniture's first free socket in an open volume). Its model hides
## until the window closes; the stack is stored now, so saves, slots and
## other players' takes see it.
func _server_storage_put(vol: StorageVolume, socket: int, bag_index: int) -> void:
	if inventory.is_slot_empty(bag_index):
		return
	if not _storage_usable(vol):
		_storage_refused(vol)
		return
	var id := inventory.slot_id(bag_index)
	# On top of the same item in the piece first (the stack it was dropped on
	# first); only the rest needs a free socket.
	_stack_into_storage(vol, socket, bag_index, Vector3.INF)
	if inventory.slot_id(bag_index) != id:
		return
	# The stack leaves the bag to be spawned on the socket: only with room.
	if not WorldRuntime.has_spawn_room():
		_toast_owner(WorldRuntime.SPAWN_FULL_TEXT, UIManager.ToastKind.WARN)
		return
	var target := vol
	var index := socket
	# A drawer only takes what fits one: a jerry can or kit dropped on a
	# drawer slot goes on a shelf or into a cabinet of the same piece.
	var too_big := not vol.takes(id)
	if too_big or index < 0 or index >= vol.socket_count() or vol.socket_bodies()[index] != null:
		target = null
		for other: StorageVolume in StorageSockets.volumes_of(StorageSockets.container_of(vol)):
			if not _storage_usable(other):
				continue
			if not other.takes(id):
				too_big = true
				continue
			index = other.first_free_socket()
			if index >= 0:
				target = other
				break
	if target == null:
		_toast_owner(StorageVolume.TOO_BIG_TEXT if too_big else "Full.", UIManager.ToastKind.WARN)
		return
	_stash_into = target
	_stash_socket = index
	_stash_from = Vector3.INF
	_stash_hidden = true
	inventory.drop_slot(bag_index, -1)
	_stash_into = null
	_stash_socket = -1
	_stash_hidden = false


## Server: the [param item_id] stack on [param socket] of [param vol] (or the
## nearest one of that item there) goes into the bag.
func _server_storage_take(vol: StorageVolume, socket: int, item_id: StringName,
		bag_index: int) -> void:
	if not _storage_usable(vol):
		_storage_refused(vol)
		return
	var pickup := _socket_pickup(vol, socket, item_id)
	# Gone or in someone's hands already: the window shows that on its next poll.
	if pickup == null or pickup.net_carried_by != 0:
		return
	if not pickup.can_pocket():
		# Shop goods not paid for, a printer or a money bag: never the pockets.
		_toast_owner("Pay for it first." if pickup.unpaid != "" else "Hands only",
			UIManager.ToastKind.WARN)
		return
	var id := pickup.item_id
	var at := pickup.global_position
	# Pockets first: the quick slots only take it when the pockets are full.
	# It tops up the bag's stacks of the same item and state first
	# ([method Inventory.add]); only the rest takes an empty slot.
	var empty_before: Array[int] = []
	for i in inventory.slots.size():
		if inventory.is_slot_empty(i):
			empty_before.append(i)
	var was_put := _window_puts.has(pickup)
	var whole := pickup.count
	var taken := pickup.server_pocket(self, false, true)
	if taken < whole:
		# The rest stays on its shelf; nothing at all when the bag is full.
		_toast_owner("Pockets full.", UIManager.ToastKind.WARN)
	if taken <= 0:
		return
	# Dragged onto an empty bag slot: the rest that needed a slot lands there.
	if bag_index >= 0 and bag_index < inventory.slots.size() and inventory.is_slot_empty(bag_index):
		for i: int in empty_before:
			if i != bag_index and inventory.slot_id(i) == id:
				inventory.swap_slots(i, bag_index)
				break
	if was_put:
		# Put in and taken back out in one go: it never showed, nothing flies.
		_window_puts.erase(pickup)
	else:
		_window_takes.append([id, at])


## Server: the [param item_id] stack on [param socket] of [param vol], or
## that item right next to it, or null. The window's copy may sit a hair off
## the host's, never another stack further along.
func _socket_pickup(vol: StorageVolume, socket: int, item_id: StringName) -> ItemPickup:
	var bodies := vol.socket_bodies()
	if bodies.is_empty():
		return null
	var pickup: ItemPickup = null
	if socket >= 0 and socket < bodies.size():
		pickup = bodies[socket] as ItemPickup
	if pickup != null and pickup.item_id == item_id:
		return pickup
	pickup = null
	var best := StorageVolume.CELL * StorageVolume.CELL
	var near := vol.to_global(vol.socket_point(clampi(socket, 0, bodies.size() - 1)))
	for body: Variant in bodies:
		var other := body as ItemPickup
		if other != null and other.item_id == item_id:
			var d := other.global_position.distance_squared_to(near)
			if d < best:
				best = d
				pickup = other
	return pickup


## Server: MMB on a socket of the storage window. The smaller half of the
## [param item_id] stack on [param socket] of [param vol] goes onto
## [param to_socket] of [param to_vol], or the free socket of the same piece
## nearest the stack when that one is taken; the larger half stays. A stack
## still hidden from this window stays hidden with its half.
func _server_storage_split(vol: StorageVolume, socket: int, item_id: StringName,
		to_vol: StorageVolume, to_socket: int) -> void:
	if not _storage_usable(vol):
		_storage_refused(vol)
		return
	var pickup := _socket_pickup(vol, socket, item_id)
	if pickup == null or pickup.count < 2 or not pickup.can_pocket() or pickup.is_cookware() 			or pickup.net_carried_by != 0:
		return
	var piece := StorageSockets.container_of(vol)
	var target: StorageVolume = null
	var index := -1
	var too_big := false
	if _storage_usable(to_vol) and StorageSockets.container_of(to_vol) == piece 			and to_vol.takes(pickup.item_id) and to_socket >= 0 and to_socket < to_vol.socket_count() and to_vol.socket_bodies()[to_socket] == null:
		target = to_vol
		index = to_socket
	else:
		var best := INF
		for other: StorageVolume in StorageSockets.volumes_of(piece):
			if not _storage_usable(other):
				continue
			if not other.takes(pickup.item_id):
				too_big = true
				continue
			var taken := other.socket_bodies()
			for i in taken.size():
				if taken[i] != null:
					continue
				var d := other.to_global(other.socket_point(i)).distance_squared_to(pickup.global_position)
				if d < best:
					best = d
					target = other
					index = i
	if target == null:
		_toast_owner(StorageVolume.TOO_BIG_TEXT if too_big else InventorySlot.NO_ROOM,
			UIManager.ToastKind.WARN)
		return
	var half := pickup.count / 2
	var twin := WorldRuntime.spawn_pickup(pickup.item_id, half, target.to_global(target.socket_point(index)),
		Vector3.ZERO, -1, false) as ItemPickup
	if twin == null:
		_toast_owner(WorldRuntime.SPAWN_FULL_TEXT, UIManager.ToastKind.WARN)
		return
	twin.adopt_slot_extra(pickup.slot_extra())
	twin.unpaid_by = pickup.unpaid_by
	if not target.stow_in_socket(twin, index):
		target.stow_spawned(twin)
	pickup.server_set_count(pickup.count - half)
	if _window_puts.has(pickup):
		twin.server_hide_until_fly()
		_window_puts.append(twin)


## Server: a drag between two slots of the storage window. The
## [param item_id] stack on [param socket] of [param vol] goes onto
## [param to_socket] of [param to_vol] (open, in reach, the same piece): an
## empty socket takes it, the same item tops that stack up to its max (the
## rest stays), anything else swaps places with it. Clutter that is no item
## stays put.
func _server_storage_move(vol: StorageVolume, socket: int, item_id: StringName,
		to_vol: StorageVolume, to_socket: int) -> void:
	if not _storage_usable(vol) or not _storage_usable(to_vol):
		_storage_refused(vol if not _storage_usable(vol) else to_vol)
		return
	if StorageSockets.container_of(vol) != StorageSockets.container_of(to_vol):
		return
	if to_socket < 0 or to_socket >= to_vol.socket_count():
		return
	var pickup := _socket_pickup(vol, socket, item_id)
	if pickup == null or pickup.net_carried_by != 0 or not vol.holds(pickup):
		return
	var from_socket := vol.socket_bodies().find(pickup)
	if from_socket < 0 or (to_vol == vol and to_socket == from_socket):
		return
	var other: Variant = to_vol.socket_bodies()[to_socket]
	# Into a drawer from the piece's shelf or cabinet: only what fits one.
	if to_vol != vol and not to_vol.takes_body(pickup):
		_toast_owner(StorageVolume.TOO_BIG_TEXT, UIManager.ToastKind.WARN)
		return
	if other == null:
		to_vol.move_to_socket(pickup, to_socket, vol)
		return
	var there := other as ItemPickup
	if there == null or there.net_carried_by != 0 or not to_vol.holds(there):
		return
	if _socket_stacks_onto(pickup, there):
		var room := ItemDB.max_stack(there.item_id) - there.count
		if room > 0:
			var moved := mini(room, pickup.count)
			there.server_set_count(there.count + moved)
			if moved >= pickup.count:
				_window_puts.erase(pickup)
				pickup.queue_free()
			else:
				pickup.server_set_count(pickup.count - moved)
			# The counts changed under the furniture: its save is stale.
			vol.wake()
			to_vol.wake()
			return
	if to_vol != vol and not vol.takes_body(there):
		# The swap would put a jerry can or kit into the drawer.
		_toast_owner(StorageVolume.TOO_BIG_TEXT, UIManager.ToastKind.WARN)
		return
	to_vol.move_to_socket(pickup, to_socket, vol)
	vol.move_to_socket(there, from_socket, to_vol)


## Server: bag slot [param bag_index] goes on top of stacks of the same item
## and state ([method Inventory.plain_stack], unpaid tag, water level...)
## already in the open volumes of [param vol]'s piece within reach, up to
## each max stack: the stack on [param socket] of [param vol] first, then
## [param vol], then the piece's other volumes. Those units leave the bag
## now. A copy flies from [param fly_from] onto each stack it topped up, at
## once, or (INF, the storage window) when the window closes. Guns, worn
## armor, pans and anything that stacks to one never top up. Returns the
## units stacked.
func _stack_into_storage(vol: StorageVolume, socket: int, bag_index: int, fly_from: Vector3) -> int:
	if inventory.is_slot_empty(bag_index) or vol == null:
		return 0
	var row := inventory.get_slot(bag_index)
	var id := StringName(row["id"])
	var stack := ItemDB.max_stack(id)
	if stack <= 1 or not Inventory.plain_stack(row) or KitchenCatalog.is_cookware(id):
		return 0
	var piece := StorageSockets.container_of(vol)
	if piece == null:
		return 0
	var unpaid := Inventory.unpaid_of(row)
	var want := {"unpaid": unpaid} if unpaid != "" else {}
	want.merge(Inventory.instance_extra(row))
	var targets: Array[ItemPickup] = []
	if socket >= 0 and socket < vol.socket_count():
		var first := vol.socket_bodies()[socket] as ItemPickup
		if first != null:
			targets.append(first)
	var volumes: Array[StorageVolume] = [vol]
	for other: StorageVolume in StorageSockets.volumes_of(piece):
		if other != vol:
			volumes.append(other)
	for other: StorageVolume in volumes:
		if not _storage_usable(other) or not other.takes(id):
			continue
		for body: Variant in other.socket_bodies():
			var pickup := body as ItemPickup
			if pickup != null and not targets.has(pickup) and other.holds(pickup):
				targets.append(pickup)
	var left := int(row["count"])
	var stacked := 0
	for pickup: ItemPickup in targets:
		if left <= 0:
			break
		if pickup.item_id != id or pickup.is_queued_for_deletion() or pickup.net_carried_by != 0 \
				or pickup.is_cookware() or pickup.slot_extra() != want \
				or (unpaid != "" and pickup.unpaid_by != peer_id):
			continue
		var moved := mini(stack - pickup.count, left)
		if moved <= 0:
			continue
		pickup.server_set_count(pickup.count + moved)
		left -= moved
		stacked += moved
		if fly_from.is_finite():
			server_item_fly_to(id, fly_from, pickup.global_position)
		elif not _window_puts.has(pickup):
			# A stack put in this window is still hidden: it flies in whole.
			_window_stacks.append([id, pickup])
	if stacked > 0:
		inventory.take_from_slot(bag_index, stacked)
		# The counts changed under the furniture: its save is stale.
		for other: StorageVolume in volumes:
			other.wake()
	return stacked


## Local: [param vol] holds a stack of the selected item with room on top
## ([method stash_target] on a volume with no free spot; the host decides).
func _stack_room_seen(vol: StorageVolume) -> bool:
	var id := inventory.slot_id(inventory.selected_index)
	if id == &"" or ItemDB.max_stack(id) <= 1:
		return false
	for body: Variant in vol.socket_bodies():
		var pickup := body as ItemPickup
		if pickup != null and pickup.item_id == id and pickup.count < ItemDB.max_stack(id):
			return true
	return false


## [param a] can go on top of [param b] as one stack: the same item with the
## same per-unit state (unpaid tag, wear, water level...), no pan.
static func _socket_stacks_onto(a: ItemPickup, b: ItemPickup) -> bool:
	return a.item_id == b.item_id and not a.is_cookware() and not b.is_cookware() 		and a.unpaid_by == b.unpaid_by and a.slot_extra() == b.slot_extra()


## Server: the storage window closed. Every stack put in flies in from the
## hands (one after another), every stack taken flies into the player, on
## every peer.
func _server_storage_closed() -> void:
	var from := aim_origin() + aim_direction() * 0.45 + Vector3.DOWN * 0.25
	var delay := STORAGE_FLY_START
	for pickup: ItemPickup in _window_puts:
		if is_instance_valid(pickup) and not pickup.is_queued_for_deletion():
			pickup.fly_in_from(from, delay)
			delay += STORAGE_FLY_GAP
	for row: Array in _window_stacks:
		# Topped up, then taken back out (or emptied) before the window shut:
		# the stack is gone, nothing flies onto it.
		if not is_instance_valid(row[1]):
			continue
		var onto := row[1] as ItemPickup
		if onto != null and not onto.is_queued_for_deletion():
			server_item_fly_to(StringName(row[0]), from, onto.global_position, delay)
			delay += STORAGE_FLY_GAP
	for row: Array in _window_takes:
		server_item_fly(StringName(row[0]), row[1] as Vector3, delay, true)
		delay += STORAGE_FLY_GAP
	_window_puts.clear()
	_window_stacks.clear()
	_window_takes.clear()


## Server, this player leaving: stacks still hidden from an open storage
## window show where they lie.
func _reveal_window_puts() -> void:
	for pickup: ItemPickup in _window_puts:
		if is_instance_valid(pickup) and pickup.is_inside_tree() and not pickup.is_queued_for_deletion():
			pickup.server_show_visual()
	_window_puts.clear()
	_window_takes.clear()


## Server: every peer flies a model of [param item_id] from [param from]
## into this player ([ItemFly]), [param delay] seconds from now. The item is
## already in the bag. [param chime]: the player hears the pickup sound as
## it lands (the storage window; a plain pocket already played it).
func server_item_fly(item_id: StringName, from: Vector3, delay: float = 0.0,
		chime: bool = false) -> void:
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_item_fly.rpc(item_id, from, delay, chime)
	_play_item_fly(item_id, from, delay, chime)


## Server: on every peer a copy of [param item_id] flies from [param from] to
## [param at] and is gone there (a top-up of a stack in storage).
func server_item_fly_to(item_id: StringName, from: Vector3, at: Vector3, delay: float = 0.0) -> void:
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_item_fly_to.rpc(item_id, from, at, delay)
	if is_inside_tree():
		ItemFly.item_to_point(item_id, from, at, delay)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_item_fly_to(item_id: StringName, from: Vector3, at: Vector3, delay: float) -> void:
	if NetUtil.from_server(self) and is_inside_tree():
		ItemFly.item_to_point(item_id, from, at, delay)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_item_fly(item_id: StringName, from: Vector3, delay: float, chime: bool) -> void:
	if NetUtil.from_server(self):
		_play_item_fly(item_id, from, delay, chime)


func _play_item_fly(item_id: StringName, from: Vector3, delay: float, chime: bool) -> void:
	if not is_inside_tree():
		return
	ItemFly.item_into_player(item_id, from, self, delay)
	if chime and is_local:
		get_tree().create_timer(delay + ItemFly.SECONDS).timeout.connect(
			func() -> void: Sfx.play_ui(&"item_pickup", -8.0))


## A prop held with LMB fills the hands: the quick slot cannot change until
## it is thrown, set down or pocketed. Read by [method Inventory.set_selected] on the server.
func blocks_slot_change() -> bool:
	return (carry != null and carry.holds_hands_only()) or is_pushing_cart()


## True while this player pushes a shopping cart ([member cart]): the cart
## still exists and says this player pushes it.
func is_pushing_cart() -> bool:
	return cart != null and is_instance_valid(cart) and cart.pushed_by == peer_id


## Local body, each tick: a cart link or cart box left on the body by a cart
## that was freed or is no longer pushed by this player comes off, so the
## hands are never left full of a cart that is gone.
func _drop_stale_cart() -> void:
	if is_pushing_cart():
		return
	if cart != null or has_node(NodePath(String(ShoppingCart.SHAPE_NAME))):
		set_cart(null)


## Every peer, from [ShoppingCart]: [param c] is pushed by this player now
## (null: let go). The local body carries the cart's box as its own shape,
## with people in its mask, so it stops where the cart stops.
func set_cart(c: ShoppingCart) -> void:
	cart = c
	if is_local:
		var shape := get_node_or_null(NodePath(String(ShoppingCart.SHAPE_NAME))) as CollisionShape3D
		if c != null and shape == null:
			add_child(ShoppingCart.make_pusher_shape())
		elif c == null and shape != null:
			remove_child(shape)
			shape.queue_free()
		if collision_mask != 0:
			collision_mask = ShoppingCart.PUSH_MASK if c != null else WALK_COLLISION_MASK
	_sync_weapon_overlay()


## Local: refuses a slot change while the hands are full, with a hint.
func _deny_slot_change() -> bool:
	if not blocks_slot_change():
		return false
	if is_pushing_cart():
		# No toast: the wheel and number keys just do nothing on the handle.
		return true
	var how :="Set it down (E), throw it (LMB) or pocket it (RMB) first." \
		if carry.can_pocket_held() else "Set it down (E) or throw it (LMB) first."
	UIManager.toast("Hands full. " + how, UIManager.ToastKind.WARN, 1.6)
	return true


## Server: show the selected slot's item in the hands now instead of on the
## next proxy tick (right after a grab).
func refresh_hand_proxy() -> void:
	_proxy_block_until = 0
	_sync_slot_proxy()


func _on_tier_changed(_tier: int) -> void:
	if NetUtil.is_server(self):
		inventory.resize_to(GameState.carry_slots())


func _grant_starter_kit() -> void:
	# Only for a brand new inventory, so rejoining does not duplicate items.
	if inventory.total_used_slots() > 0:
		return
	inventory.add(&"canned_beans", 1)
	inventory.add(&"water_bottle", 1)
	inventory.add(&"grenade", 2)
	inventory.add(GameState.CASH_ID, GameState.STARTING_CASH)


# --------------------------------------------------------------------------
# Helpers used by other systems
# --------------------------------------------------------------------------

## Customize store is up (F in an owned shop).
func is_store_building() -> bool:
	return store_build != null and store_build.active


func aim_origin() -> Vector3:
	return camera.global_position


func aim_direction() -> Vector3:
	return -camera.global_basis.z


func set_display_name(value: String) -> void:
	display_name = value


func _apply_session_name() -> void:
	if not NetUtil.is_server(self) or Net == null:
		return
	var live := String(Net.peers.get(peer_id, {}).get("name", "")).strip_edges()
	if live == "" or live.begins_with("Peer "):
		return
	set_display_name(live.substr(0, 24))


func _refresh_name_tag() -> void:
	if name_tag == null:
		return
	var label := display_name.strip_edges()
	name_tag.text = label if label != "" else "Tenant"


func teleport(to: Vector3) -> void:
	global_position = to
	net_position = to
	velocity = Vector3.ZERO
	# Drawn at the new spot at once, not sliding over from the old one.
	reset_physics_interpolation()


## Server-side: move this body and tell the owning client if they simulate it.
func apply_owned_teleport(to: Vector3) -> void:
	teleport(to)
	if not is_local and _can_reach_owner():
		_rpc_apply_teleport.rpc_id(peer_id, to)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_apply_teleport(to: Vector3) -> void:
	if not NetUtil.from_server(self):
		return
	teleport(to)


# --------------------------------------------------------------------------
# I'm Stuck (pause menu)
# --------------------------------------------------------------------------

## Why "I'm Stuck" is refused right now ("" = allowed). Any peer reads it
## for its own body; the host checks it again, plus [constant UNSTUCK_COOLDOWN].
## Never a free escape from the cops: with WANTED on foot it is refused. During
## a heist or territory mission it is allowed (batch 19): in a car it only gets
## you out, on foot it moves you a few metres to open ground
## ([method unstuck_spot_nearby]), never home, so the job carries on and WANTED stays.
func unstuck_blocker() -> String:
	if _dead or _downed:
		return "You can't do that right now."
	if _ragdolling:
		return "Get back on your feet first."
	# In a car it only gets you out ([method _unstuck_out_of_car_only]), so a
	# heist or the cops never keep a player locked in a vehicle.
	if is_in_vehicle():
		return ""
	if _unstuck_stays_near():
		return ""
	if _is_wanted_now():
		return "Not with the cops on you."
	return ""


## On foot during a running heist or territory mission ([method Heists.is_running]):
## I'm Stuck hops to open ground nearby instead of going home.
func _unstuck_stays_near() -> bool:
	return Heists != null and Heists.is_running()


func _is_wanted_now() -> bool:
	if not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		if node.has_method(&"is_player_wanted") and bool(node.call(&"is_player_wanted", self)):
			return true
	return false


## "I'm Stuck" in a car during a heist or with the cops on you: out of the car
## where it stands (the roof when no side is free), not back to the crib.
func _unstuck_out_of_car_only() -> bool:
	return is_in_vehicle() and _vehicle != null 		and ((Heists != null and Heists.is_running()) or _is_wanted_now())


## Local, the I'm Stuck key in a car (`car_unstuck`): what the pause menu's
## button does ([method PauseWindow._on_stuck]): a local refusal toasts, else
## [method request_unstuck] (the host checks again, cooldown included).
## False when refused here.
func press_unstuck() -> bool:
	var why := unstuck_blocker()
	if not why.is_empty():
		UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)
		return false
	request_unstuck()
	return true


## Local, from the pause menu: asks the host to put this player back at the
## crib (the PlayersGarage, where deaths respawn); in a car, the car and
## everyone aboard go to the garage's street ([method Vehicle.server_unstuck_home]).
func request_unstuck() -> void:
	if NetUtil.is_server(self):
		var why := server_unstuck()
		if not why.is_empty():
			UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)
	elif multiplayer.multiplayer_peer != null:
		_rpc_request_unstuck.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_unstuck() -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	var why := server_unstuck()
	if not why.is_empty() and _can_reach_owner():
		_rpc_unstuck_refused.rpc_id(peer_id, why)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_unstuck_refused(why: String) -> void:
	if NetUtil.from_server(self):
		UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)


## Host: in a car (driver or passenger), the car itself goes to the garage's
## street with everyone still seated ([method Vehicle.server_unstuck_home]);
## during a heist or with the cops on you only out of the car
## ([method _unstuck_out_of_car_only]). Otherwise (on foot, or a car that may
## not go: a job car, a WANTED rider, no free kerb spot) out of any car, cart,
## carry or seat, then on foot onto the spawn socket outside the crib
## ([method WorldRuntime.unstuck_spot_for_peer], the debug "teleport to
## spawn" spot, one per player), from a car onto the crib's garage spawn
## ([method WorldRuntime.home_spawn_for_peer], the respawn spot), on every peer.
## "" on success, else why not.
func server_unstuck() -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	var why := unstuck_blocker()
	if not why.is_empty():
		return why
	var now := Time.get_ticks_msec()
	if now < _unstuck_ready_msec:
		return "You just did that. Try again in %d s." % ceili((_unstuck_ready_msec - now) / 1000.0)
	if WorldRuntime.current == null:
		return "Offline."
	_unstuck_ready_msec = now + int(UNSTUCK_COOLDOWN * 1000.0)
	if _unstuck_out_of_car_only():
		_vehicle.request_exit(self)
		return ""
	if is_in_vehicle() and _vehicle != null and _vehicle.server_unstuck_home(self).is_empty():
		return ""
	if not is_in_vehicle() and _unstuck_stays_near():
		return _server_unstuck_nearby()
	# On foot: the spawn socket outside the crib (the debug "teleport to
	# spawn" spot), not the garage spawn inside, where the crew's furniture
	# and grow lamps could trap them again. From a car that may not go home
	# (a job car) the garage spot as before.
	var home := WorldRuntime.current.home_spawn_for_peer(peer_id) if is_in_vehicle() \
		else WorldRuntime.current.unstuck_spot_for_peer(peer_id)
	var pos := (home["pos"] as Vector3) + Vector3.UP * 0.3
	var yaw := float(home["yaw"])
	if is_in_vehicle() and _vehicle != null:
		_vehicle.request_exit(self)
	if is_pushing_cart():
		cart.server_let_go(self, Vector3.INF, rotation.y)
	if carry != null:
		carry.force_drop()
	if is_sitting() and _seat != null and is_instance_valid(_seat) and _seat.has_method(&"release_sitter"):
		_seat.call(&"release_sitter", peer_id)
	_safe_ground = Vector3.INF
	_send_unstuck(pos, yaw, true)
	return ""


## Host: I'm Stuck on foot during a heist or mission. Out of any cart or seat,
## then onto the nearest open spot round where the body stands
## ([method unstuck_spot_nearby]), so the run, its objectives and WANTED carry
## on. A money bag in the hand stays in the hand (it rides the carrier); any
## other held prop is set down at the new spot, so nothing is left in the wall.
func _server_unstuck_nearby() -> String:
	var feet := unstuck_spot_nearby()
	if not feet.is_finite():
		_unstuck_ready_msec = 0
		return "No open ground near you."
	if is_pushing_cart():
		cart.server_let_go(self, Vector3.INF, rotation.y)
	if is_sitting() and _seat != null and is_instance_valid(_seat) and _seat.has_method(&"release_sitter"):
		_seat.call(&"release_sitter", peer_id)
	var prop: RigidBody3D = null
	if carry != null and carry.is_carrying() and not carry.holds_in_hand():
		prop = carry.holding as RigidBody3D
		carry.force_drop()
	var yaw := rotation.y
	var pos := feet + Vector3.UP * 0.1
	_safe_ground = feet
	_send_unstuck(pos, yaw, false)
	if prop != null and is_instance_valid(prop) and prop.is_inside_tree() and not prop.is_queued_for_deletion() \
			and prop.get_parent() != null and not prop.freeze:
		# In front of the eye at the new spot, stepped back toward it until clear.
		prop.global_transform = CarryController.hand_release_pose(prop, self, aim_origin(),
			Basis(Vector3.UP, yaw) * Vector3.FORWARD)
		prop.linear_velocity = Vector3.ZERO
		prop.angular_velocity = Vector3.ZERO
		prop.reset_physics_interpolation()
		PhysicsUtil.flush_pose(prop, true, true)
	return ""


## Host: lands this body at [param pos] on every peer ([method _rpc_unstuck]).
func _send_unstuck(pos: Vector3, yaw: float, home: bool) -> void:
	if multiplayer.multiplayer_peer != null:
		_rpc_unstuck.rpc(pos, yaw, home)
	else:
		_rpc_unstuck(pos, yaw, home)


## Rings (metres) round the stuck spot that [method unstuck_spot_nearby] tries,
## nearest first; [constant UNSTUCK_NEAR_DIRS] points on each.
const UNSTUCK_NEAR_RINGS: Array[float] = [1.4, 2.2, 3.2, 4.5, 6.0, 8.0]
const UNSTUCK_NEAR_DIRS := 12
## A landing spot stays this far (flat metres) from every other player.
const UNSTUCK_PLAYER_GAP := 1.1
## The landing spot's floor is within this many metres up or down of the stuck spot.
const UNSTUCK_NEAR_RISE := 2.2
## A landing spot's navmesh point must be this close (flat metres).
const UNSTUCK_NAV_SLACK := 0.6
## Navmesh closest-point queries per search (0.6-2.4 ms each on the city mesh).
const UNSTUCK_NAV_QUERIES := 10


## Host: the nearest spot round this body where a player can stand in the
## open: floor under it (World / PlacedProp, walkable slope), room for the
## capsule (walls, furniture, cars), on the navmesh (so not on a table or in a
## sealed pocket), on the map and clear of every other player. Spots in the
## same building as the body (or the street when it is outside) with a clear
## line from it come first, then the same building, then the street: a heist
## crew stuck inside the site stays inside it, and nobody lands in another
## building. The last safe ground the body stood on is the fallback, then the
## nearest navmesh point.
## [constant Vector3.INF] when nothing fits.
func unstuck_spot_nearby() -> Vector3:
	if not is_inside_tree():
		return Vector3.INF
	var from := global_position
	var tree := get_tree()
	var space := get_world_3d().direct_space_state
	var room := BuildingInterior.around(from + Vector3.UP * 0.5, tree)
	var others: Array[Vector3] = []
	for node: Node in tree.get_nodes_in_group(&"player"):
		var other := node as Player
		if other != null and other != self and is_instance_valid(other):
			others.append(other.global_position)
	var floor_ray := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, 1 | 16, [get_rid()])
	var sight_ray := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, 1, [get_rid()])
	var nav_left := [UNSTUCK_NAV_QUERIES]
	# Floor spots per ring, found once and shared by the three passes.
	var floors: Array[Vector3] = []
	for ring in UNSTUCK_NEAR_RINGS.size():
		var r := UNSTUCK_NEAR_RINGS[ring]
		for i in UNSTUCK_NEAR_DIRS:
			# Every other ring sits half a step round, so the spokes don't line up.
			var a := TAU * (float(i) + 0.5 * float(ring % 2)) / float(UNSTUCK_NEAR_DIRS)
			var at := from + Vector3(cos(a), 0.0, sin(a)) * r
			floor_ray.from = Vector3(at.x, from.y + 1.6, at.z)
			floor_ray.to = Vector3(at.x, from.y - UNSTUCK_NEAR_RISE, at.z)
			var hit := space.intersect_ray(floor_ray)
			if hit.is_empty() or (hit.normal as Vector3).y < 0.7:
				continue
			floors.append(hit.position as Vector3)
	for pass_i in 3:
		for feet: Vector3 in floors:
			# Never into another building (a shut one next door): the last
			# pass only lets a body inside one step out onto the street.
			var spot_room := BuildingInterior.around(feet + Vector3.UP * 0.5, tree)
			if spot_room != room and (pass_i < 2 or spot_room != null):
				continue
			if pass_i == 0:
				sight_ray.from = from + Vector3.UP * 1.0
				sight_ray.to = feet + Vector3.UP * 1.0
				if not space.intersect_ray(sight_ray).is_empty():
					continue
			if _unstuck_spot_ok(feet, others, nav_left):
				return feet
	if _safe_ground.is_finite() and _safe_ground.distance_to(from) < 40.0 and _standable(_safe_ground) \
			and not _near_any(_safe_ground, others):
		return _safe_ground
	if NpcNav.is_ready():
		var on := NpcNav.closest_point(from)
		if on.is_finite() and on.distance_to(from) < 40.0:
			return on
	return Vector3.INF


## [method unstuck_spot_nearby]: [param feet] is on the map, clear of
## [param others], has room for the capsule and sits on the navmesh
## ([param nav_left] counts the navmesh queries left).
func _unstuck_spot_ok(feet: Vector3, others: Array[Vector3], nav_left: Array) -> bool:
	if not Vehicle.on_playable_map(feet) or _near_any(feet, others) or not _standable(feet):
		return false
	if not NpcNav.is_ready():
		return true
	if int(nav_left[0]) <= 0:
		return false
	nav_left[0] = int(nav_left[0]) - 1
	var on := NpcNav.closest_point(feet)
	return Vector2(on.x - feet.x, on.z - feet.z).length() <= UNSTUCK_NAV_SLACK and absf(on.y - feet.y) < 0.8


static func _near_any(feet: Vector3, others: Array[Vector3]) -> bool:
	for p: Vector3 in others:
		if Vector2(p.x - feet.x, p.z - feet.z).length() < UNSTUCK_PLAYER_GAP and absf(p.y - feet.y) < 2.0:
			return true
	return false


## Every peer, from the host: this body stands up / leaves the car if it still
## sits, and lands at [param pos] facing [param yaw]. [param home]: back at the
## crib; else a hop to open ground nearby (a heist or mission, [method _server_unstuck_nearby]).
@rpc("any_peer", "call_local", "reliable")
func _rpc_unstuck(pos: Vector3, yaw: float, home: bool) -> void:
	if not NetUtil.from_server(self):
		return
	if is_in_vehicle():
		unmount_vehicle(pos, yaw)
	if is_sitting():
		force_stand()
	teleport(pos)
	rotation.y = yaw
	net_yaw = yaw
	_pitch = 0.0
	_apply_look_pivot()
	if is_local:
		UIManager.toast("Back at the crib." if home else "Moved you to open ground nearby.",
			UIManager.ToastKind.INFO, 2.0)


func reset_for_new_game() -> void:
	if not NetUtil.is_server(self):
		return
	if carry != null:
		carry.force_drop()
	if is_in_vehicle() and _vehicle != null:
		_vehicle.request_exit(self)
	if is_sitting():
		force_stand()
	if is_drawing_board():
		end_draw_board()
	hunger = 100.0
	health = max_health
	bank_balance = 0
	atm_week_index = -1
	atm_week_deposited = 0
	_dead = false
	health_changed.emit(health, max_health)
	body_model = ""
	appearance = ""
	# A new game starts undressed with fresh magazines, like a new body.
	equipped_worn = ""
	mag_ammo.clear()
	if inventory != null:
		inventory.resize_to(GameState.carry_slots())
		inventory.clear()
		_grant_starter_kit()
	_refresh_held_item()
	_push_state_to_owner()
	if WorldRuntime.current != null:
		var world := WorldRuntime.current
		var at := world.spawn_position_for_peer(peer_id) + Vector3.UP * 0.3
		# A wiped household is a new game: the host on the opening's kerb,
		# everyone else beside that spot (the host may not be moved yet).
		var host_first := world.new_game_spawn_for_peer(NetUtil.SERVER_ID)
		var first := host_first if peer_id == NetUtil.SERVER_ID or host_first.is_empty() \
			else world.new_game_spawn_for_peer(peer_id, host_first["pos"])
		if not first.is_empty():
			at = first["pos"]
		apply_owned_teleport(at + Vector3.UP * 0.1)


# --------------------------------------------------------------------------
# Consume
# --------------------------------------------------------------------------

func _request_consume() -> void:
	var item := inventory.selected_item()
	if item == null or not item.is_consume():
		return
	# Seated on a chair, couch or bench is fine; a car seat is not.
	if _ragdolling or is_in_vehicle():
		return
	if hand != null and (hand.is_consuming() or hand.is_smoking()):
		return
	var now := Time.get_ticks_msec()
	if now < _eat_ready_at:
		return
	_eat_ready_at = now + EAT_COOLDOWN_MS
	var id := item.id
	# Held in the first-person arms: the eat / drink clip plays now and the
	# server eats the unit at its bite ([method _schedule_consume]).
	if hand != null:
		hand.begin_arms_consume()
	# The body drinks / bites on the hold layers now too (third person); the
	# server tells everyone else ([method _rpc_hold_use]).
	if character != null:
		character.play_hold_use(id)
	# Otherwise the food in the hand dives away on the server's word ([method
	# _rpc_eaten]); the swallow plays with it ([method _feedback]).
	if NetUtil.is_server(self):
		_schedule_consume(id)
	else:
		_rpc_begin_consume.rpc_id(1, id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_begin_consume(item_id: StringName) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	var item := ItemDB.get_item(item_id)
	if item == null or not item.is_consume() or is_weapon_holstered():
		return
	var now := Time.get_ticks_msec()
	if now < _eat_ready_at:
		return
	_eat_ready_at = now + EAT_COOLDOWN_MS
	_schedule_consume(item_id)


func _schedule_consume(item_id: StringName) -> void:
	# Every body shows the drink or bite from now, so its gulp lands with the
	# server's ([method FpGrips.bite_seconds] is the same frame).
	_rpc_hold_use.rpc(item_id)
	var wait := 0.6
	if hand != null:
		wait = hand.consume_sip_seconds
	# Items with a first-person grip are eaten at their clip's bite or gulp,
	# for every viewer alike ([method FpGrips.bite_seconds]).
	var bite := FpGrips.bite_seconds(item_id)
	if bite >= 0.0:
		wait = bite
	var tree := get_tree()
	if tree == null:
		_server_consume_item(item_id)
		return
	tree.create_timer(wait).timeout.connect(func() -> void:
		if is_instance_valid(self):
			_server_consume_item(item_id)
	)


func _server_consume_item(item_id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	var item := ItemDB.get_item(item_id)
	if item == null or not item.is_consume() or inventory.count_of(item_id) <= 0:
		return
	# Before the unit leaves the bag: the model in the eater's hand is still
	# there to dive (the last one would be gone with the stack).
	_rpc_eaten.rpc(item_id)
	if not inventory.remove(item_id, 1):
		return
	hunger = clampf(hunger + item.hunger_restore, 0.0, 100.0)
	# Per item ([member ItemData.health_restore]): meals heal the most.
	if item.health_on_eat() > 0.0 and not _dead:
		health = clampf(health + item.health_on_eat(), 0.0, max_health)
		_sync_health()
	if item.money_on_use != 0:
		GameState.add_money(item.money_on_use, self)
	if not FoodBuffs.of_item(item_id).is_empty():
		if multiplayer.multiplayer_peer != null:
			_rpc_buff.rpc(item_id)
		else:
			_rpc_buff(item_id)
	_push_stats()
	_feedback.rpc(&"sick" if item.makes_sick else &"consume", item.display_name)


# --------------------------------------------------------------------------
# Food and drinks in the hand
# --------------------------------------------------------------------------
# Food and drinks out of the quick slot show in the first-person hand like
# any pocket item (the lockpick, parts): no body in the world, no arms. LMB
# eats or drinks; RMB sets one down (E / RMB puts it in an open microwave)
# and G throws one. Those take the unit out of the bag as a real pickup.

## The food or drink shown in the hand out of the selected quick slot. Null
## with none selected, put away (X) or behind a prop held in the hands.
func slot_food() -> ItemData:
	if inventory == null or carry == null or carry.is_carrying() or is_weapon_holstered():
		return null
	var item := inventory.selected_item()
	return item if item != null and item.is_food() else null


## Every peer: this player starts a drink or a bite of [param item_id]. The
## body plays TP_Drink / TP_Eat once on its hold layers ([method
## CharacterVisual.play_hold_use]) and lands its gulp with the server's eat;
## the eater started at the click already.
@rpc("any_peer", "call_local", "reliable")
func _rpc_hold_use(item_id: StringName) -> void:
	if not NetUtil.from_server(self) or character == null:
		return
	if is_local and character.is_hold_using():
		return
	character.play_hold_use(item_id)


## Every peer: [param prop] went into (or out of) this player's hands
## ([method CarryController.note_carrier]); the body takes the carry pose.
func note_carried_prop(prop: Node3D, on: bool) -> void:
	if character == null:
		return
	if on:
		character.set_carry_prop(prop)
	elif character.carry_prop() == prop:
		character.set_carry_prop(null)
	_sync_weapon_overlay()


## Every peer: this player just ate or drank one [param item_id]. In their
## own first person the model in the hand pops and dives under the bottom of
## the screen ([method HandHolder.play_gulp]); seen from outside a copy leaves
## the hand for the mouth ([method ItemFly.into_mouth]).
@rpc("any_peer", "call_local", "reliable")
func _rpc_eaten(item_id: StringName) -> void:
	if not NetUtil.from_server(self):
		return
	if is_local and not _third_person:
		# In the arms the clip shows the bite; the model stays in the fingers.
		if hand != null and hand.holds_with_arms():
			return
		if hand != null and hand.current_id == item_id and hand.is_visible_in_tree():
			hand.play_gulp()
		return
	var grip := character.hand_anchor if character != null else null
	if grip == null or not is_instance_valid(grip) or not grip.is_visible_in_tree():
		return
	# The body's drink / bite clip brings the model to the mouth itself.
	if character.is_hold_using():
		return
	ItemFly.into_mouth(ItemFly.make_ghost(item_id, grip.global_position), mouth)


## Local RMB / G with food or a drink in the hand: one unit leaves the bag
## as a real pickup at the hands, set down or thrown ([param throw]). True
## when the click was used (mid-bite and inside the cooldown it does nothing);
## false with no food in the hand, or seated, in a car or knocked down.
func request_food_out(throw: bool) -> bool:
	if slot_food() == null or _ragdolling or is_in_vehicle() or is_sitting():
		return false
	if hand != null and hand.is_consuming():
		return true
	var now := Time.get_ticks_msec()
	if now < _food_out_ready_at:
		return true
	_food_out_ready_at = now + FOOD_OUT_COOLDOWN_MS
	if hand != null:
		if throw:
			hand.play_use()
		else:
			hand.play_click()
	if NetUtil.is_server(self):
		_server_food_out(throw, aim_direction())
	else:
		_rpc_food_out.rpc_id(NetUtil.SERVER_ID, throw, aim_direction())
	return true


## [param aim]: the owner's own view at the click (the server's copy trails it).
@rpc("any_peer", "call_remote", "reliable")
func _rpc_food_out(throw: bool, aim: Vector3) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	var now := Time.get_ticks_msec()
	if now < _food_out_ready_at:
		return
	_food_out_ready_at = now + FOOD_OUT_SERVER_GAP_MS
	_server_food_out(throw, aim)


func _server_food_out(throw: bool, aim: Vector3 = Vector3.ZERO) -> void:
	var dir := aim.normalized() if aim.is_finite() and aim.length_squared() > 0.25 else aim_direction()
	var pickup := server_take_slot_food(&"", dir)
	if pickup != null:
		carry.server_let_go_new(pickup, throw, dir)


## Server: one unit of the food in the hand leaves the bag and comes back as
## a real pickup at the hands (set down, thrown, put in a microwave), with
## the slot's unpaid tag. Null when the hand shows no food, or not
## [param item_id] when one is asked for.
func server_take_slot_food(item_id: StringName = &"", aim: Vector3 = Vector3.ZERO) -> ItemPickup:
	if not NetUtil.is_server(self) or _dead or _ragdolling or is_in_vehicle() or is_sitting() \
			or WorldRuntime.current == null:
		return null
	var item := slot_food()
	if item == null or (item_id != &"" and item.id != item_id):
		return null
	var row := inventory.take_one(item.id, inventory.selected_index)
	if row.is_empty():
		return null
	row.erase("id")
	row.erase("count")
	var dir := aim if aim != Vector3.ZERO else aim_direction()
	var pickup := WorldRuntime.spawn_pickup(item.id, 1, CarryController.release_point_for(self, dir),
		Vector3.ZERO, -1, false) as ItemPickup
	if pickup == null:
		inventory.add(item.id, 1, row)
		return null
	pickup.adopt_slot_extra(row)
	_own_unpaid(pickup)
	return pickup


# --------------------------------------------------------------------------
# Pan or pot held out of the quick slot
# --------------------------------------------------------------------------
# Selecting a pan or a pot puts one physical copy in the hands (a hand-proxy
# [ItemPickup]: it holds food); the unit still counts in the bag. Other
# pocket items, food included, use the first-person hand, guns the FPS
# viewmodel, kits the build ghost. LMB / G throws it, RMB sets it down or
# mounts it on a burner; those turn it into a real item and take the unit
# out of the bag. Switching slots, getting in a car or dying just puts it away.

## Server: what should be in the hands right now, or empty.
func _proxy_item_id() -> StringName:
	if _dead or _ragdolling or is_in_vehicle() or is_sitting() or is_playing_billiards() \
			or is_drawing_board() or net_phone or inventory == null or is_weapon_holstered():
		return &""
	var item := inventory.selected_item()
	if item == null or not item.uses_hand_proxy() or inventory.count_of(item.id) <= 0:
		return &""
	return item.id


## Server, a few times a second: spawn, swap or clear the held pocket item.
func _sync_slot_proxy() -> void:
	if not NetUtil.is_server(self) or carry == null or not is_inside_tree():
		return
	var want := _proxy_item_id()
	if is_instance_valid(slot_proxy) and (carry.holding != slot_proxy or not slot_proxy.is_hand_proxy()):
		# Thrown, placed or eaten: no longer ours to manage.
		slot_proxy = null
		_proxy_slot = -1
	if slot_proxy != null and slot_proxy.item_id != want:
		_clear_slot_proxy()
	if want == &"" or slot_proxy != null or carry.is_carrying():
		return
	if Time.get_ticks_msec() < _proxy_block_until or WorldRuntime.current == null:
		return
	var at := aim_origin() + aim_direction() * 0.6
	# The proxy flag and its carrier ride in the spawn payload: an RPC sent
	# now would reach clients before the spawn ("Node not found").
	var pickup := WorldRuntime.spawn_pickup(want, 1, at, Vector3.ZERO, -1, false, Vector3.INF,
		{"proxy": peer_id}) as ItemPickup
	if pickup == null:
		return
	_proxy_slot = inventory.selected_index
	var row := inventory.get_slot(_proxy_slot)
	var inside: Array = row.get("contents", [])
	if not inside.is_empty() and pickup.is_cookware():
		if multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
			pickup.restore_contents(inside)
		else:
			_restore_proxy_contents(pickup, inside)
	if not carry.server_hand(pickup, true):
		pickup.queue_free()
		_proxy_slot = -1
		return
	slot_proxy = pickup


## A pan's food spawns its own pickups and pins them with RPCs on the pan's
## bowl, which clients only have once the pan's spawn has gone out.
func _restore_proxy_contents(pan: ItemPickup, rows: Array) -> void:
	# Until then the slot keeps its saved food ([method _stash_proxy_into_slot]).
	pan.set_meta(&"contents_pending", true)
	await get_tree().process_frame
	if not is_instance_valid(pan):
		return
	pan.remove_meta(&"contents_pending")
	if pan.is_inside_tree() and pan.is_hand_proxy():
		pan.restore_contents(rows)


func _stash_proxy_into_slot(proxy: ItemPickup) -> void:
	if proxy == null or inventory == null or not proxy.is_cookware():
		return
	if proxy.has_meta(&"contents_pending"):
		return
	var idx := _proxy_slot
	if idx < 0 or String(inventory.slot_id(idx)) != String(proxy.item_id):
		idx = -1
		for i in inventory.slots.size():
			if String(inventory.slot_id(i)) == String(proxy.item_id):
				idx = i
				break
	if idx < 0:
		return
	inventory.patch_slot(idx, {"contents": proxy.to_save_contents()})


func _clear_slot_proxy() -> void:
	var proxy := slot_proxy
	slot_proxy = null
	if not is_instance_valid(proxy):
		_proxy_slot = -1
		return
	_stash_proxy_into_slot(proxy)
	_proxy_slot = -1
	if carry != null and carry.holding == proxy:
		carry.take_holding()
	_free_proxy(proxy)


## Server (carry): the player threw or set down the held pan. It becomes a
## real pickup and the unit leaves the bag. False if the bag no longer has it.
func release_slot_proxy(proxy: ItemPickup) -> bool:
	if proxy == null or inventory == null:
		return false
	var row := inventory.take_one(proxy.item_id, inventory.selected_index)
	if row.is_empty():
		return false
	proxy.set_hand_proxy(false)
	proxy.set_unpaid(Inventory.unpaid_of(row))
	if slot_proxy == proxy:
		slot_proxy = null
		_proxy_slot = -1
	_proxy_block_until = Time.get_ticks_msec() + PROXY_RESPAWN_MS
	return true


## Server (carry): a forced drop of the held proxy; it simply goes away.
func discard_slot_proxy(proxy: ItemPickup) -> void:
	if slot_proxy == proxy:
		slot_proxy = null
	_stash_proxy_into_slot(proxy)
	_proxy_slot = -1
	if is_instance_valid(proxy):
		_free_proxy(proxy)


## A pan or pot put back in the pocket takes its food with it (saved on the
## slot by [method _stash_proxy_into_slot]); the bodies in the bowl go too.
func _free_proxy(proxy: ItemPickup) -> void:
	if proxy.is_cookware():
		proxy.cookware.clear_contents()
	proxy.queue_free()


## Server: a top-up that is not an item (a sip from a water cooler).
func feed(amount: float) -> void:
	if not NetUtil.is_server(self):
		return
	hunger = clampf(hunger + maxf(0.0, amount), 0.0, 100.0)
	_push_stats()


func _on_consume_finished() -> void:
	if not is_local or hand == null:
		return
	_apply_local_hand_item(_hand_item_id())
	_notify_held_tools(inventory.selected_item())


# --------------------------------------------------------------------------
# Cigarettes
# --------------------------------------------------------------------------

func _request_smoke() -> void:
	var item := inventory.selected_item()
	if item == null or item.use_action != ItemData.UseAction.SMOKE:
		return
	# Seated on a chair, couch or bench is fine; a car seat is not.
	if net_smoking or _ragdolling or is_in_vehicle():
		return
	if hand != null and hand.is_smoking():
		return
	if NetUtil.is_server(self):
		_begin_smoke()
	else:
		_rpc_begin_smoke.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_begin_smoke() -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != peer_id:
		return
	var item := inventory.selected_item()
	if item == null or item.use_action != ItemData.UseAction.SMOKE or is_weapon_holstered():
		return
	_begin_smoke()


func _begin_smoke() -> void:
	if net_smoking:
		return
	net_smoking = true
	_rpc_smoke_sound.rpc()
	var wait := 1.96
	if character != null:
		wait = character.smoke_seconds()
	# Every peer's first-person smoke runs this long (the arms' clip is the
	# same for all), so a client's own view is not cut short.
	if hand != null:
		wait = maxf(wait, hand.smoke_duration())
	var tree := get_tree()
	if tree == null:
		return
	tree.create_timer(wait).timeout.connect(func() -> void:
		if is_instance_valid(self):
			net_smoking = false
	)


## Every peer: one drag's sound at the smoker (the smoker too). A one-shot,
## not tied to [member net_smoking], so a late joiner's state sync stays quiet.
@rpc("any_peer", "call_local", "reliable")
func _rpc_smoke_sound() -> void:
	if not NetUtil.from_server(self):
		return
	Sfx.play_at(SMOKE_SOUND, self, -6.0, randf_range(0.97, 1.03))


func _set_net_phone(on: bool) -> void:
	if net_phone == on:
		return
	net_phone = on
	if not is_node_ready():
		return
	_apply_phone_visual()


func _apply_phone_visual() -> void:
	if character == null:
		return
	var show := net_phone and not _ragdolling and not is_in_vehicle() and not is_sitting()
	character.set_using_phone(show)
	_sync_weapon_overlay()
	if not is_local:
		_update_remote_hand(&"" if show else held_item_id)


func _set_net_smoking(on: bool) -> void:
	if net_smoking == on:
		return
	net_smoking = on
	if not is_node_ready():
		return
	# Remotes always use the body clip. The local body does too, so third
	# person shows the same raise-and-puff. First person still uses the hand.
	if character != null:
		character.set_smoking(on)
		if on:
			_end_body_smoke_after_clip()
	if not is_local or hand == null:
		return
	if on:
		hand.play_smoke(mouth, hand.smoke_duration())
	elif hand.is_smoking():
		hand.stop_smoke()


## Bumped per smoke so an older drag's timer never ends a newer one.
var _body_smoke_serial := 0


## [member net_smoking] lasts the first-person clip (3.87 s); the body's
## `smoke` clip is shorter. Once it has played, the body stops smoking and the
## arms ease back to what the body does, instead of holding the clip's
## standing end pose (arms hanging off a couch while seated).
func _end_body_smoke_after_clip() -> void:
	_body_smoke_serial += 1
	var serial := _body_smoke_serial
	var tree := get_tree()
	if tree == null or character == null:
		return
	tree.create_timer(character.smoke_seconds()).timeout.connect(func() -> void:
		if is_instance_valid(self) and serial == _body_smoke_serial and character != null:
			character.set_smoking(false)
	)


# --------------------------------------------------------------------------
# Dying in a car (Round F)
# --------------------------------------------------------------------------

## Server, from [method _begin_death]: put the body out of its car while it
## still counts as alive, so every peer runs the normal exit (door spot,
## collision back on, walk camera, remote copy off the car's render clock)
## before the death ragdoll starts there. Covers every way to die seated:
## shots, blasts, the river, bleeding out.
func _leave_vehicle_before_death() -> void:
	if not NetUtil.is_server(self):
		return
	var car := occupied_vehicle()
	if car != null and is_instance_valid(car):
		car.request_exit(self)


## Any peer, [method unmount_vehicle] on a body already dead (an exit that
## arrived after the death): the walk layers come back (the ragdoll keeps the
## capsule shape off), the body leaves the hull for the door spot unless it
## is already flopping, and a remote copy stops following the car's frames.
func _unmount_dead_body(exit_pos: Vector3, yaw: float) -> void:
	collision_layer = 2
	collision_mask = WALK_COLLISION_MASK
	if collider != null:
		collider.disabled = true
	if not is_local:
		PhysicsUtil.set_render_driven(self, false)
	if not _ragdolling and exit_pos.is_finite() and exit_pos != Vector3.ZERO:
		global_transform = Transform3D(Basis(Vector3.UP, yaw), exit_pos)
		net_position = exit_pos
		net_yaw = yaw
		reset_physics_interpolation()


## Respawn guard: whatever state the last life ended in (a seat, a car, a
## ragdoll), a body that comes back stands on the default player layers.
func _restore_default_collision() -> void:
	collision_layer = 2
	collision_mask = WALK_COLLISION_MASK
	if collider != null:
		collider.disabled = false
	if not is_local:
		PhysicsUtil.set_render_driven(self, false)


## Server, before a respawn goes out: no car may still list this peer as a
## rider (a seat left behind would pull the fresh body back into the hull).
func _server_drop_stale_seats() -> void:
	if not NetUtil.is_server(self) or not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car != null and car.is_occupant(peer_id):
			car._server_exit(self)


## Instance id of the car [method mount_vehicle] seated this body in (0 on
## foot): a freed car leaves [member _vehicle] unreadable, the id still says
## it is gone.
var _vehicle_id: int = 0


## Any peer: the car this body sat in was freed under it (despawned, sunk,
## cleaned up) without an exit. Out where the seat was, on the player
## layers, cameras and controls back, instead of a hidden body with no
## collision.
func _car_vanished() -> void:
	_vehicle = null
	_vehicle_id = 0
	unmount_vehicle(global_position + Vector3.UP * 0.3, rotation.y)
