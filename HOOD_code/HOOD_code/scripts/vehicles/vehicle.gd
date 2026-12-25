@tool
class_name Vehicle
extends VehicleBody3D

## Driveable car on MAVS VehicleBody3D physics. Doors, trunk, lockpick, and
## listen-server authority stay in this script. Wheel roll / steer come from
## VehicleWheel3D. Traffic cars follow a MAVS MTrafficTarget.

const GROUP := &"vehicle"
const PlayerViews := preload("res://scripts/core/player_views.gd")
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## Pose Sync send interval: moving, far from every player, and parked.
const SYNC_MOVING := 0.05
const SYNC_CULLED := 0.5
const SYNC_REST := 1.0
## Parked, empty, settled cars with every player past this stop their tick
## (the map holds dozens); a timer re-checks them every DORMANT_CHECK seconds.
const DORMANT_RANGE := 24.0
const DORMANT_CHECK := 0.25
## A dormant car far from everyone re-checks less often, up to this (s), at
## a closing speed of DORMANT_CLOSING m/s (faster than any car here).
const DORMANT_CHECK_MAX := 1.0
const DORMANT_CLOSING := 30.0
## Model / light cull and the traffic freeze re-check this often, not every tick.
const CULL_REFRESH := 0.1
## The local view within this of the car: panel prompts can be aimed at, so
## they keep their per-tick refresh. Past it they rest until something moves.
const PROMPT_RANGE := 14.0
## Wheels spin and steer for the local view only this close (scaled by
## GameConfig.view_scale()); past it nobody can tell.
const WHEEL_FX_RANGE := 45.0
## An empty car that is still but has no tyre down (on its roof, on a ledge)
## may sleep after this long.
const AIRBORNE_SLEEP_MSEC := 2500
## Prompt text (enter verb, lockpick, trunk) for panels nobody is aiming at.
const PROMPT_REFRESH := 0.25
## A seat door ([code]Door_FL[/code] / [code]Door_FR[/code]) seats only a
## player within this many metres (flat) of the door, on its side of the car.
const SEAT_DOOR_REACH := 2.4
## How far inside the door's line (towards the middle of the car) the player
## may stand and still count as on its side.
const SEAT_DOOR_INSET := 0.45
## Exit guard ([method pick_exit]). Gap between the hull and the capsule on a
## side / rear / front exit spot.
const EXIT_GAP := 0.25
## A spot needs walkable ground at most this far below the ground under the car
## and at most a kerb step above it.
const EXIT_DROP := 1.4
const EXIT_STEP := 0.45
## Heights (above the ground under the car) of the two cabin-to-spot rays: a
## low one for fences and kerb walls, a chest one for walls.
const EXIT_RAY_LOW := 0.55
const EXIT_RAY_HIGH := 1.3
## What a reach ray, the ground ray and the capsule test hit: World,
## PlacedProp, Vehicle (other cars and, for the capsule, this hull).
const EXIT_MASK := 1 | 16 | 128
## Spots further than this outside the map's [WorldMapRig] rectangle are off
## the playable map.
const EXIT_MAP_MARGIN := 20.0
## Toast when every exit spot is blocked (the exit is refused).
const EXIT_BLOCKED_TEXT := "No room to get out"
## How much further out the fallback exit spots reach ([method _exit_near_spots]).
const EXIT_NEAR_STEP := 0.7
## Loose props riding inside the car one cabin ray may look past.
const EXIT_RIDER_PROPS := 4
## Headlights fade out past this many metres.
const LIGHT_FADE_BEGIN := 45.0
const LIGHT_FADE_LENGTH := 10.0

static var _paint_files_cache: Dictionary = {}
static var _paint_dir_cache: Dictionary = {}
## Repainted copies shared by every car: source material -> {paint path: copy}
## ([method _swap_albedo]). Nothing edits a car's paint copy in place (wreck
## and mod repaints copy again), so cars with the same paint share one.
static var _paint_copies: Dictionary = {}
## [method _clean_name] results by raw node name.
static var _clean_names: Dictionary = {}
## Trunk lid mesh RID -> [shape pose, size] ([method _fit_lid_shape]).
static var _lid_fits: Dictionary = {}
## Impact spark look, built once and shared by every burst ([method
## _play_sparks]): one material per heat step, the dust mesh, the colour ramp
## and a few shard boxes. A material made per burst and freed 0.4 s later
## took its shader with it, so every scrape recompiled it: ~6 ms of main
## thread on the dev PC each time. Traffic touching the ground at the foot and
## top of the Kastel HQ ramp did that every 2-4 s, seen from downtown and from
## inside HQ while standing still.
static var _spark_mats: Dictionary = {}
static var _spark_dust_mesh: BoxMesh
static var _spark_ramp: Gradient
static var _spark_shard_meshes: Array[BoxMesh] = []
## Heat steps the spark material is shared at (emission 3..6).
const SPARK_HEAT_STEPS := 4
## A body hit whose contact normals are all steeper than this is floor under
## the car, not a crash ([method _hit_is_floor]).
const FLOOR_HIT_NORMAL_Y := 0.7

@export var model_scene: PackedScene
@export var display_name: String = "Hatchback"
## First Job tutorial target. The yellow "Steal a van" pin follows this car.
@export var tutorial_van: bool = false
## Body livery chosen from the model's texture folder. Empty until a car is
## placed or spawned, then kept so the same car does not change colour.
@export_file("*.png") var paint_path: String = ""

@export_group("Motion")
## Top speed. Values above 90 are treated as km/h (250 → ~69 m/s).
@export var max_speed: float = 24.0
@export var reverse_speed: float = 9.0
## Punch / acceleration. Scene values around 800–1200 feel like a street car.
@export var engine_power: float = 980.0
@export var reverse_power: float = 360.0
@export var brake_force: float = 18.0
@export var handbrake_force: float = 26.0
@export var steer_degrees: float = 28.0
@export var steer_speed: float = 3.2
## Player drivers only (traffic, cops and crews steer on the two above):
## full lock is this many times [member steer_degrees] at low speed, fading
## to 1 by [constant PLAYER_STEER_FADE_TO] of top speed, so tight streets
## and ramps turn sharper while fast driving and drifts keep the old lock.
@export_range(1.0, 1.5, 0.01) var player_steer_boost: float = 1.2
## Player drivers only: the wheels turn this many times [member steer_speed].
@export_range(1.0, 2.0, 0.01) var player_steer_rate: float = 1.25
@export var wheel_grip: float = 10.5
@export var all_wheel_drive: bool = false
## Centre of mass in the car's frame: y up from the root (about road level),
## z along the nose (+ toward the front, flipped for bodies modelled facing
## -Z). The tyres push sideways at road level, so every metre of height is
## lever that rolls the car in a hard corner; a centre far behind the middle
## of the wheelbase leaves the front tyres nearly unloaded and they lift.
@export var center_of_mass_at: Vector3 = Vector3(0.0, 0.12, -0.08)

## Player drivers only (traffic, cops and crews keep full grip). Grips are
## the rear (non-steering) tyres' wheel_friction_slip; the base is
## [method base_wheel_grip] (10.5).
@export_group("Drift")
## Space at this speed (m/s) or more, with steering, slides the car; slower,
## or straight, it stays the plain stopping brake.
@export var drift_min_speed: float = 5.5
## Rear grip while the handbrake slides the car, from
## [constant DRIFT_FULL_GRIP_SPEED] up.
@export var drift_handbrake_grip: float = 0.8
## Rear grip while the handbrake slides the car at [method drift_entry_speed];
## it rises to [member drift_handbrake_grip] by
## [constant DRIFT_FULL_GRIP_SPEED], so a city-speed handbrake turn swings
## the rear out as a fast one does.
@export var drift_slow_grip: float = 0.3
## Turn rate (rad/s) a city-speed handbrake turn is helped up to while
## steering: low grip alone barely swings a slow car's rear. Only cars that
## drift in full ([method drift_looseness_now] 0.9 or more; vans, AWD and
## heavy cars still barely slide). Rises with the entry speed past
## [constant DRIFT_KICK_SPEED] (capped at [member drift_max_yaw]); none from
## [constant DRIFT_FULL_GRIP_SPEED] up, where the plain slide does it.
@export var drift_kick_yaw: float = 1.7
## Rear grip while a handbrake slide is carried on the gas.
@export var drift_hold_grip: float = 1.0
## Rear grip in a full-throttle, full-lock turn near top speed (base = never).
@export var drift_power_grip: float = 6.0
## Seconds the rear grip takes to come all the way back.
@export var drift_recover_seconds: float = 0.45
## Share of [member handbrake_force] left on the front wheels in a slide.
@export_range(0.0, 1.0) var drift_front_brake: float = 0.1
## The front wheels turn this share of the slide angle toward the travel.
@export_range(0.0, 1.0) var drift_steer_assist: float = 0.35
## Slide angle (deg) where the rear tyres have bitten back in full.
@export var drift_max_angle: float = 55.0
## Turn rate (rad/s) a slide may reach; faster spin is damped away.
@export var drift_max_yaw: float = 2.6
## How far the grips above apply: 0 = never drifts, 1 = in full; -1 = by class
## ([method drift_looseness_now]: vans, AWD and heavy cars 0.65, the rest 1).
@export_range(-1.0, 1.0) var drift_looseness: float = -1.0

@export_group("Panels")
@export var door_open_degrees: float = 60.0
@export var trunk_open_degrees: float = 75.0
@export var panel_seconds: float = 0.32

@export_group("Camera")
## Chase camera rest spot, body space (behind is -Z).
@export var chase_offset: Vector3 = Vector3(0.0, 2.45, -5.6)
## Boom pivot (look point and orbit centre), body space. With
## [member chase_pivot_at_center] only its height is used.
@export var chase_look: Vector3 = Vector3(0.0, 0.55, 1.6)
## Put the boom pivot over the middle of the chassis (front to back, from the
## collider box, [method chase_pivot]) instead of [member chase_look]'s Z,
## which sat on the front bumper. The camera's rest spot stays at
## [member chase_offset]; the mouse orbit circles the car's middle.
@export var chase_pivot_at_center: bool = true
@export var chase_clip_radius: float = 0.28
@export var chase_min_distance: float = 1.2

@export_group("Seat")
@export var seat_offset: Vector3 = Vector3(0.35, 0.42, 2.05)
@export var cabin_size: Vector3 = Vector3(3.6, 2.2, 5.4)
@export var cabin_offset: Vector3 = Vector3(0.0, 1.0, 1.4)
## Driver plus passengers. Sedan, basic car and base van use 4; the USPS van and hatchback use 2.
@export_range(1, 4, 1) var max_occupants: int = 2

@export_group("Impact")
@export var hit_speed: float = 2.0
## Seconds an NPC this car knocks down stays down before getting up.
@export var hit_ragdoll_seconds: float = 4.0
## Seconds a player this car knocks down stays down: the hit to back on their
## feet (no get-up clip follows). 20 % under [member hit_ragdoll_seconds].
## The server counts it down and ends the ragdoll for every peer.
@export var player_hit_ragdoll_seconds: float = 3.2
@export var car_knock_min: float = 180.0
@export var car_knock_max: float = 620.0

@export_group("Trunk")
@export var trunk_slots: int = 8
@export var storage_label: String = "Trunk"

@export_group("Culling")
@export var mesh_cull_range: float = 58.0
@export var sleep_speed: float = 0.18
## Open from the start — no lockpick. Used by the first-job Kastel van.
@export var start_unlocked: bool = false

const _HIT_COOL_MS := 400
## A hit at or over this planar speed (m/s; 18 km/h) throws the body up over
## the car instead of knocking it down: [method launch_velocity].
const LAUNCH_MIN_SPEED := 5.0
## The launch is at its strongest from this speed (m/s; 72 km/h).
const LAUNCH_FULL_SPEED := 20.0
## Up speed (m/s) of a launch at the two speeds above.
const LAUNCH_UP_MIN := 3.0
const LAUNCH_UP_MAX := 7.5
## Share of the car's speed the body is carried on with, at the two speeds
## above: less than the car, so the car runs in under it.
const LAUNCH_CARRY_MIN := 0.7
const LAUNCH_CARRY_MAX := 0.5
## Hard cap on a launch (m/s), also on a driving client's request.
const LAUNCH_MAX := 13.0
## Cap on the plain knock impulse a driving client may ask for.
const KNOCK_MAX := 90.0
## A thrown body is not struck again for this long (it is on the hood).
const _LAUNCH_COOL_MS := 1500
const _CAR_KNOCK_COOL_MS := 1200
## Body_Hit on a struck body ([method _server_hit]): once per impact, so a car
## still on a body (pushing it, parked on it) does not repeat it for this long.
const _BODY_HIT_SFX_COOL_MS := 1000
## Random pitch per hit, and the volume from a crawl ([member hit_speed]) to
## [constant LAUNCH_FULL_SPEED].
const BODY_HIT_PITCH := Vector2(0.87, 1.13)
const BODY_HIT_DB := Vector2(-9.0, 0.0)
## `car_impact` on a car hitting something solid ([method play_impact]): a
## random pitch per hit, the volume (dB) from the softest hit to the hardest,
## at most one per car this often (a scrape or a row of fence panels is one).
const IMPACT_SOUND := &"car_impact"
const IMPACT_GROUP := &"car_impact_sfx"
const IMPACT_PITCH := Vector2(0.85, 1.15)
const IMPACT_DB := Vector2(-4.0, 3.0)
const IMPACT_COOL_MSEC := 300
const IMPACT_RANGE := 45.0
const IMPACT_UNIT := 6.0
## Both cars of one crash report it (and a peer sees its own contact next to
## the other car's streamed speed drop): no second clip this soon (ms) this
## close (m) to the last one.
const IMPACT_MERGE_MSEC := 150
const IMPACT_MERGE_REACH := 5.0
const _HIT_MASK := 2 | 4
const LOCKPICK_REACH := 7.0
## A police car nobody uses for this long (s) despawns: no one aboard, no
## living officer of its crew, not moving, no player within its draw range,
## not parked inside a household property ([method _abandon_counts]).
const EMPTY_CRUISER_SECONDS := 60.0
## A car the police still own (a chase unit, a patrol cruiser that broke off)
## that nobody has touched for this long (s) despawns, seen or not. In use
## (clock held): someone aboard or picking the lock, rolling, the alarm going,
## a living officer of its crew out on foot, or still driving a chase. Touched
## (clock reset): a living player within [constant TOUCH_RANGE], a door or the
## trunk used, a lockpick started, a player's car hitting it, a blast
## ([method note_touched]). A cop car a player stole keeps the rule above.
const UNTOUCHED_POLICE_SECONDS := 30.0
## A living player this close (m, flat, to the car's origin) is touching it.
const TOUCH_RANGE := 4.0
## How often (s) that check runs.
const ABANDON_CHECK := 0.5
## Traffic stuck at a blocked route-wrap gives up and despawns after this.
const END_WAIT_DESPAWN_MSEC := 9000
## Physics ticks the synced driver may disagree with the local authority
## before a client takes the synced value (see _sync_driver_authority).
const AUTHORITY_FIX_TICKS := 30
## A peer tells a client driver it holds the car this long after the driver
## takes it (seconds; repeats cover a dropped or early message).
const DRIVER_ANNOUNCE_DELAYS: Array[float] = [0.0, 1.0, 3.0]
const _HORN_IDS: Array[StringName] = [
	&"car_horn", &"car_horn_1", &"car_horn_2", &"car_horn_3",
]
const _DRIVER_HORN_GAP_MSEC := 280
## Shortest gap between two song changes from the driver (a trackpad sends
## a burst of wheel steps).
const RADIO_SKIP_GAP_MSEC := 250
const _ENGINE_MOVE := 0.9
const _ENGINE_IDLE := 0.4
## A full tank lasts this long while a driver is seated (18 min; was 300 s).
## Leaving the car pauses it. The burn does not depend on the throttle.
const FUEL_TANK_SECONDS := 1080.0
## The tank's drain is written (and replicated) in steps of this: about 2 s
## of driving ([method _tick_fuel]).
const FUEL_STEP := 0.002
## Price of one full tank at the gas vendor.
const FUEL_TANK_PRICE := 80
## Player brakes: extra deceleration (m/s^2) per m/s of speed on top of the
## wheel brakes, and its cap ([method _brake_assist]). 0.5 / 12 stops the
## sedan from 24 m/s in 19.5 m (38 m on the wheel brakes alone, 26.7 m at the
## earlier 0.22 / 6.5) and from 10 m/s in 5.2 m.
const BRAKE_ASSIST := 0.5
const BRAKE_ASSIST_MAX := 12.0
## A car drives on its tyres only ([method drive_traction]): leaning more than
## this (deg) from world up (on its side or roof) the throttle, reverse and
## brake assist push nothing, whatever the wheel rays touch. 50, not 60: a
## sedan propped on a wall at 53 deg still had two tyres on the street.
const DRIVE_UPRIGHT_DEGREES := 50.0
## A tyre counts as down for the drive only on ground at most this steep
## (deg): a wheel ray on a wall, a kerb face or a ceiling is no grip.
const DRIVE_GROUND_DEGREES := 60.0
## A handbrake slide ends below this share of [method drift_entry_speed].
const DRIFT_EXIT_SHARE := 0.6
## Steering (input share) that turns a fast handbrake into a slide.
const DRIFT_STEER_IN := 0.2
## Seconds the rear grip takes to drop to a slide's grip.
const DRIFT_DROP_SECONDS := 0.12
## Rear slide angle (deg) that counts as sliding (hold grip on the gas).
const DRIFT_HOLD_ANGLE := 9.0
## Share of top speed a full-throttle full-lock turn needs to power-slide.
const DRIFT_POWER_SPEED := 0.75
## Speed (m/s) from which a handbrake slide uses the full
## [member drift_handbrake_grip] ([method drift_handbrake_grip_at]).
const DRIFT_FULL_GRIP_SPEED := 16.0
## Entry speed (m/s) above which the handbrake yaw help
## ([member drift_kick_yaw]) grows in proportion.
const DRIFT_KICK_SPEED := 8.0
## How fast (rad/s^2) that help spins the car up.
const DRIFT_KICK_ACCEL := 7.0
## Player steering boost ([member player_steer_boost]) is full up to this
## share of top speed and gone (the old lock) from PLAYER_STEER_FADE_TO on.
const PLAYER_STEER_FADE_FROM := 0.2
const PLAYER_STEER_FADE_TO := 0.8
## Rear-axle sideways speed (m/s) where smoke and squeal start / are full.
const SKID_START := 1.6
const SKID_FULL := 6.0
## Below this skid the squeal fades out and stops.
const SKID_QUIET := 0.04
const CameraClip := preload("res://scripts/core/camera_clip.gd")
const TARGET_SCENE := preload("res://addons/M.A.V.S/Scenes/Traffic_Target.tscn")

# Replicated by Sync (driver / host).
var net_position: Vector3 = Vector3.ZERO
var net_yaw: float = 0.0
var net_pitch: float = 0.0
var net_roll: float = 0.0
var net_speed: float = 0.0
var net_steer: float = 0.0
var net_braking: bool = false
## Sender's physics frame for the pose above. Peers that do not own the car
## feed a [PoseSnapshots] buffer with it while a player drives (see
## [method _on_pose_synced]).
var net_stamp: int = 0

# Replicated by ServerSync.
var net_driver: int = 0
## Peer ids currently in the cabin. Index 0 is the first to enter (driver).
var net_occupants: PackedInt32Array = PackedInt32Array()
var net_door_fl: float = 0.0
var net_door_fr: float = 0.0
var net_trunk: float = 0.0
var net_trunk_l: float = 0.0
var net_trunk_r: float = 0.0
var net_van_door_left: float = 0.0
var net_unlocked: bool = false
var net_headlights: bool = false
var net_siren: bool = false
## Car stereo switch (server-owned, pushed by RPC). On by default, GTA style.
var net_radio: bool = true
var _radio: RadioSpeaker
## Car stereo station: the song and when it was at 0 s ([method RadioSpeaker.clock]
## on this peer). The server picks it and sends it ([method _rpc_radio_song]);
## a peer that gets the car later asks ([method _rpc_radio_ask]) or gets it
## with the placed-car hand-back. The clock runs on while the car is empty or
## the radio is off, so getting back in resumes the song where it would be by
## now; a song that ran out meanwhile has moved on to the next.
var _song_path := ""
var _song_t0 := 0.0
var _song_length := 0.0
var _song_known := false
var _song_asked := false
var _song_skip_msec := 0
## 0 empty, 1 full. Drains only while a player is the driver.
var net_fuel: float = 1.0
## Simulator: drained since the last [constant FUEL_STEP] written to net_fuel.
var _fuel_owed := 0.0
## Peer who last sat in the driver's seat. Used by the pump after they step out.
var last_driver_peer: int = 0
## Blown up ([method apply_blast]): black shell, wheels gone, no prompts.
## Server-owned on ServerSync; the setter dresses each peer's copy.
var net_wrecked: bool = false:
	set = _set_net_wrecked
## Car Pimp selection ([method CarModCatalog.encode]; "" = all stock):
## parts, paint, underglow and tune. Server-owned on ServerSync, saved as
## "mods"; the setter redraws this peer's copy ([CarMods]).
var net_mods: String = "":
	set(value):
		net_mods = value
		if _mods != null:
			_mods.apply_owned()
## Bought at a car dealership ([CarDealerNpc]): the household's own car, not a
## stolen one. Only owned cars are tuned at a Car Pimp bay ([CustomizeBay]),
## and a gang yard does not take one as a stolen delivery
## ([method GangZone.is_stolen_car]). Host-owned on ServerSync (spawn and on
## change, so late joiners and the placed-car hand-back get it), saved as
## "owned"; a row without it (old saves, stolen cars) loads as not owned.
var net_owned: bool = false
## Who in the household paid for an owned car: their account id ([method
## SaveGame.account_id_for], the same on every session and rejoin, never the
## peer id) and the name they had then. Ownership itself stays the household's
## ([member net_owned]); this only picks whose map pin is "Your car"
## ([method CompassCatalog.owned_car_marks]). ServerSync, saved as "buyer" /
## "buyer_name"; empty on old saves and stolen cars.
var net_buyer: String = ""
var net_buyer_name: String = ""
## Tune multipliers from [member net_mods] ([method CarMods.apply_owned]).
var mod_top_speed := 1.0
var mod_accel := 1.0
var mod_steer := 1.0
var _mods: CarMods

## Server, once, when the car blows ([method apply_blast]).
signal wrecked(vehicle: Vehicle)

var _model: Node3D
var _model_rest: Transform3D = Transform3D.IDENTITY
var _bump_tween: Tween
var _bump_cool_msec: int = 0
var _panels: Dictionary = {}
var _wheels: Array[Dictionary] = []
var _steer: float = 0.0
## Rear grip now, as a share of the base grip (1 = full; drift only).
var _drift_grip: float = 1.0
var _drift_grip_shown: float = 1.0
## Handbrake slide latched on (player driver at speed, steering).
var _drift_handbrake := false
## A handbrake slide still sideways after release: the gas carries it.
var _drift_carry := false
## Planar speed (m/s) the latched handbrake slide started at: its rear grip
## and city-speed yaw help are set by it, not by the slowing car.
var _drift_entry := 0.0
## Signed rear slide angle (rad, [method rear_slip_angle]) and the steering
## assist added on top of [member _steer].
var _drift_angle: float = 0.0
var _drift_steer: float = 0.0
## 0..1 rear-axle sideways slip on every peer (smoke, squeal).
var _skid: float = 0.0
var _skid_prev := Vector3.INF
var _rear_axle := Vector3.INF
var _squeal: AudioStreamPlayer3D
var _speed: float = 0.0
var _forward: Vector3 = Vector3.FORWARD
var _force_sign: float = 1.0
var _enter_door: StringName = &"Door_FL"
## Body-space box around the chassis shapes ([method _exit_body_box]).
var _exit_box := AABB()
var _enter_area: Interactable
var _hit_cool: Dictionary = {}
## Server: body instance id -> msec until its next Body_Hit may play.
var _body_hit_sfx_cool: Dictionary = {}
## Server: body instance id -> msec until this car may hurt it again ([method _server_run_over]).
var _run_over_cool: Dictionary = {}
var _car_knock_cool: Dictionary = {}
## Authority: no shove from another peer lands before this (ticks msec).
var _car_knock_recv_msec: int = 0
var _spark_cool_msec: int = 0
var _shake_cool_msec: int = 0
## No `car_impact` from this car before this (ticks msec, [method play_impact]).
var _impact_cool_msec: int = 0
static var _impact_last_msec: int = 0
static var _impact_last_at := Vector3.ZERO
## Share of a crash shake a passenger gets ([method shake_riders]).
const PASSENGER_SHAKE := 0.5
var _lights: Array[Light3D] = []
var _lights_dimmed := false
var _siren_red: Light3D
var _siren_blue: Light3D
var inventory: Inventory

## Set when a player takes a spawned traffic car. The director drops the slot.
var traffic_claimed: bool = false
var _traffic: bool = false
var _spawned_as_traffic: bool = false
var _mavs_target: MTrafficTarget
var _cull_range: float = 0.0
var _cruise: float = 18.0
var _camera_arm := -1.0
var _cam_follow: Vector3 = Vector3.ZERO
var _cam_yaw: float = 0.0
var _cam_ready: bool = false
var _home_xform: Transform3D = Transform3D.IDENTITY
var _pending_cargo: Array = []
var _pending_trunk: Array = []
var _lockpick_target: StringName = &""
var _lockpick_peer: int = 0
## Car alarm after a botched lockpick (host): seconds left, and the flash beat.
const ALARM_SECONDS := 16.0
const ALARM_BEAT := 0.5
const ALARM_COP_RANGE := 40.0
## NPCs this close (m) to a car whose lock just gave may have seen it stolen
## ([method _witness_theft]; each checks its own eye).
const THEFT_WITNESS_RANGE := 24.0
## [member _trunk_loot] states.
const TRUNK_LOOT_NONE := 0
const TRUNK_LOOT_ARMED := 1
const TRUNK_LOOT_DONE := 2
## A body run over is not hurt again by the same car for this long (it rides
## the hood, [method _server_hit]).
const _RUN_OVER_COOL_MS := 2500
var _alarm_left: float = 0.0
var _alarm_lit := false
var _mesh_shown: bool = true
var _simulating: bool = true
var _wanted_chase: bool = false
var _wanted_target: Player
var _wanted_deployed: bool = false
var _wanted_stuck: float = 0.0
var _wanted_abandon: float = 0.0
var _wanted_path: PackedVector3Array = PackedVector3Array()
var _wanted_i: int = 0
var _wanted_goal := Vector3.ZERO
var _wanted_refresh: float = 0.0
var _wanted_kerb_wait: float = 0.0
## Seconds a chase car has sat with no grip ([method drive_traction] 0, slow):
## on its roof or side it cannot drive, so its officers get out.
var _wanted_flipped: float = 0.0
var _ever_occupied: bool = false
var _idle_despawn: float = 0.0
var _abandon_tick: float = 0.0
var _chase_unit: bool = false
var _crew: Array[PoliceNpc] = []
var _awaiting_board: bool = false
## Server: seconds since a police-owned car's officers all got back in and it
## began to leave with them ([method _leave_with_crew]); -1 while not leaving.
var _crew_leave_t: float = -1.0
var _crew_leave_look: float = 0.0
var _park_mode: StringName = &""
var _park_spot: Node3D
var _park_until_msec: int = 0
var _settled_park: bool = false
## Server: when the car was first seen still but off its tyres (0: on them).
var _airborne_since_msec: int = 0
var _branch_done: bool = false
var _end_wait_since_ms: int = -1
var _traffic_culled: bool = false
var _rest_time: float = 0.0
var _pose_sync: MultiplayerSynchronizer
## Traffic look-ahead rays run at ~20 Hz (walls at ~7 Hz), not every frame.
var _probe_left: float = 0.0
## Traffic: the road whose links were last refreshed at its end, and when
## they may be refreshed again (ticks msec, [method _finish_dead_end]).
var _end_links_road: Node
var _end_links_ms: int = 0
## WANTED chase: seconds to the next slow poll, and what it found.
const CHASE_POLL := 0.2
var _chase_poll_left := 0.0
var _chase_still_wanted := false
var _chase_open := false
var _chase_walk_limit := 30.0
var _probe_wall_tick: int = 0
var _gap_ahead_cached: float = INF
var _wedged_time: float = 0.0
## Times [method _tick_wedged] put this car back on its lane (smoke reads it).
var wedge_recoveries: int = 0
var _wall_gap_cached: float = INF
var _cull_accum: float = 0.0
## Seconds until the unfocused door / trunk prompts are rebuilt again.
var _prompt_wait := randf() * PROMPT_REFRESH
var _dormant := false
## Random start so a street of parked cars does not check on the same tick.
var _dormant_wait := randf() * DORMANT_CHECK
## Ticks a dormant car (see [method _go_dormant]); off while the car ticks.
var _dormant_timer: Timer
var _cull_wait := randf() * CULL_REFRESH
## Distance from the local view at the last cull (0 without a local player).
var _viewer_dist := 0.0
## No panel moving at the last panel tick, and the targets it rested on.
var _panels_resting := false
var _panels_rest_key := -1.0
var _smoke_on := false
var _wheels_seen := true
var _wheel_steer_shown := 0.0
## True while VehicleBody3D draws the wheel nodes (see [method _refresh_wheel_owner]).
var _engine_wheels := false
var _wheel_handover := false
## Physics frame of the reset that hands the wheels back (-1: none pending),
## and of the last Jolt step of this body.
var _wheel_reset_frame := -1
var _stepped_frame := -1
## Chassis shapes for the character sweep (children never change after bind).
var _hit_shapes: Array[CollisionShape3D] = []
var _strike_odd := false
## [method _hit_bodies]: the per-shape query, and one sphere round the car and
## its swept copy asked first (nobody in it: no per-shape queries). Built once.
var _hit_params: PhysicsShapeQueryParameters3D
var _hit_probe: PhysicsShapeQueryParameters3D
## Farthest point of any chassis shape from the car's origin, plus the margin.
var _hit_reach := 0.0
var _cull_max_restore: float = 6.0
var _wheel_prev_pos: Vector3 = Vector3.ZERO
var _wheel_prev_ready: bool = false
var _unstuck_mode: StringName = &""
var _unstuck_left: float = 0.0
var _unstuck_cool: float = 0.0
var _unstuck_steer: float = 0.0
var _stuck_accum: float = 0.0
var _unstuck_tries: int = 0
var _engine_loop: AudioStreamPlayer3D
var _engine_on: bool = false
var _engine_quiet_msec: int = 0
var _horn_cool: float = 1.0
var _driver_horn_msec: int = 0
var _horn_id: StringName = &""
var _fuel_empty_told: bool = false
var _fuel_rolled: bool = false
## Server, trunk loot ([TrunkLoot]): [constant TRUNK_LOOT_NONE] never picked,
## [constant TRUNK_LOOT_ARMED] picked and the trunk not opened since,
## [constant TRUNK_LOOT_DONE] rolled or never will. Saved as `trunk_loot`.
var _trunk_loot := TRUNK_LOOT_NONE
var _authority_mismatch_ticks := 0
## Car another player drives, seen from a peer that does not own it: the pose
## plays out of this buffer in render frames. Null otherwise.
var _snapshots: PoseSnapshots
var _remote_pose_frame := -1
## Process frame the chase follow point last moved on (see _render_follow).
var _follow_frame := -1
var _stow_volumes: Array[StorageVolume] = []

class _Panel:
	var id: StringName
	var kind: StringName
	var node: Node3D
	var rest: Vector3 = Vector3.ZERO
	var axis: Vector3 = Vector3.UP
	var open_degrees: float = 60.0
	var amount: float = 0.0
	## Amount last written to the node, so a resting door skips transform writes.
	var applied: float = -1.0
	var interact: Interactable
	var anim_player: AnimationPlayer
	var anim_name: StringName = &""
	var rest_xform: Transform3D = Transform3D.IDENTITY
	var anim_origin: Vector3 = Vector3.ZERO


func _enter_tree() -> void:
	if Engine.is_editor_hint():
		return
	add_to_group(GROUP)
	if tutorial_van:
		add_to_group(&"first_job_van")
	set_multiplayer_authority(NetUtil.SERVER_ID)
	var server_sync := get_node_or_null(^"ServerSync")
	if server_sync != null:
		server_sync.set_multiplayer_authority(NetUtil.SERVER_ID)


func _ready() -> void:
	# _process only runs while the snapshot buffer drives the pose.
	set_process(false)
	if Engine.is_editor_hint():
		# Load the texture here. A deferred call makes the editor progress
		# dialog fail ("Do not use progress dialog while using call_deferred").
		_editor_paint()
		return
	# Simulated in physics ticks (or lerped there): drawn interpolated, except
	# while a snapshot buffer places it every rendered frame.
	PhysicsUtil.interpolate(self)
	if tutorial_van:
		add_to_group(&"first_job_van")
	collision_layer = 128
	collision_mask = 1 | 16 | 128
	can_sleep = true
	continuous_cd = false
	linear_damp = 0.04
	angular_damp = 0.95
	var slip := PhysicsMaterial.new()
	slip.friction = 0.0
	slip.bounce = 0.0
	physics_material_override = slip
	if mass < 20.0:
		mass = 950.0
	contact_monitor = true
	max_contacts_reported = 6
	if not body_entered.is_connected(_on_body_hit):
		body_entered.connect(_on_body_hit)
	_bind_model()
	_bind_wheels()
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(center_of_mass_at.x, center_of_mass_at.y,
		center_of_mass_at.z * signf(_forward.z if absf(_forward.z) > 0.2 else -1.0))
	_bind_chassis()
	_bind_panels()
	_bind_enter_volume()
	_guess_seat()
	_bind_lights()
	_bind_siren_lights()
	_bind_trunk()
	_bind_cargo()
	for volume: StorageVolume in [trunk_storage(), get_node_or_null(^"CargoBay") as StorageVolume]:
		if volume != null:
			_stow_volumes.append(volume)
	_pose_sync = get_node_or_null(^"Sync") as MultiplayerSynchronizer
	if _pose_sync != null and not _pose_sync.synchronized.is_connected(_on_pose_synced):
		_pose_sync.synchronized.connect(_on_pose_synced)
	if _model != null:
		_model_rest = _model.transform
	net_position = global_position
	var euler := global_rotation
	net_yaw = euler.y
	net_pitch = euler.x
	net_roll = euler.z
	_home_xform = global_transform
	_restore_traffic_meta()
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	elif start_unlocked:
		net_unlocked = true
	_resolve_paint()
	_apply_body_paint()
	_bind_mods()
	_sync_simulation()
	_setup_drive_audio()
	_bind_dormant_timer()
	_refresh_wheel_owner()
	if net_wrecked:
		# Spawned or handed back already wrecked: the shell, no fireworks.
		_apply_wreck_look(false)
	if is_multiplayer_authority() and not _is_traffic():
		call_deferred("_settle_parked")


func _notification(what: int) -> void:
	# VehicleBody3D turns its wheel drawing on at both, before this runs, with
	# wheel poses that may be stale (a jump): take the wheels back; the next
	# ticks hand them over again (_refresh_wheel_owner).
	if what == NOTIFICATION_RESET_PHYSICS_INTERPOLATION or what == NOTIFICATION_ENTER_TREE:
		if not _wheel_handover and not Engine.is_editor_hint():
			_engine_wheels = false
			_wheel_reset_frame = -1
			_refresh_wheel_owner()
	elif what == NOTIFICATION_VISIBILITY_CHANGED:
		# Shown again whole (the HEIST COMPLETE summary, a client's parked
		# copy handed back): see _redraw_model.
		if _mesh_shown and is_visible_in_tree() and not Engine.is_editor_hint():
			_redraw_model()


func is_occupied() -> bool:
	return occupant_count() > 0


func is_full() -> bool:
	return occupant_count() >= maxi(1, max_occupants)


func occupant_count() -> int:
	return net_occupants.size()


func is_driver(peer: int) -> bool:
	return net_driver == peer


## Vans carry heist bags in a CargoBay; the tutorial van always counts.
func is_van() -> bool:
	return tutorial_van or get_node_or_null(^"CargoBay") != null


func is_occupant(peer: int) -> bool:
	return occupant_index(peer) >= 0


func occupant_index(peer: int) -> int:
	for i in net_occupants.size():
		if int(net_occupants[i]) == peer:
			return i
	return -1


func occupant_name_point(index: int) -> Vector3:
	_refresh_remote_pose()
	var height := cabin_offset.y + cabin_size.y * 0.42 + 0.35
	var roof := PhysicsUtil.drawn_position(self) + Vector3.UP * height + _world_forward() * 0.2
	return roof + Vector3.UP * (0.28 * float(maxi(0, index)))


func _add_occupant(peer: int) -> void:
	if peer <= 0 or occupant_index(peer) >= 0:
		return
	var next := PackedInt32Array(net_occupants)
	next.append(peer)
	net_occupants = next


func _remove_occupant(peer: int) -> void:
	if peer <= 0:
		return
	var next := PackedInt32Array()
	for id in net_occupants:
		if int(id) != peer:
			next.append(int(id))
	net_occupants = next


func _sync_late_occupants() -> void:
	_sync_driver_authority()
	if net_occupants.is_empty():
		return
	for id in net_occupants:
		var peer := int(id)
		var player := NetUtil.player_for_peer(peer)
		if player == null or player.is_in_vehicle():
			continue
		player.mount_vehicle(self, peer == net_driver)


## Clients: authority normally changes in [method _rpc_mount]. A late joiner
## never saw that call (and a dropped order can leave a stale driver), so once
## the synced driver and the local authority disagree for a moment, the synced
## value wins. Without it the driver's pose stream is ignored here.
func _sync_driver_authority() -> void:
	if NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	var want := net_driver if net_driver > 0 else NetUtil.SERVER_ID
	if get_multiplayer_authority() == want:
		_authority_mismatch_ticks = 0
		return
	_authority_mismatch_ticks += 1
	if _authority_mismatch_ticks >= AUTHORITY_FIX_TICKS:
		_authority_mismatch_ticks = 0
		_apply_authority(want)




func is_unlocked() -> bool:
	return net_unlocked


## The household bought this car ([member net_owned]).
func is_owned() -> bool:
	return net_owned


## An owned car the local player bought, or one of the household's from
## before buyers were kept ([member net_buyer] empty): theirs as much as anyone's.
func bought_by_local() -> bool:
	if not net_owned:
		return false
	var me := GameConfig.account_id if not GameConfig.account_id.is_empty() else GameConfig.ensure_account_id()
	return net_buyer.is_empty() or net_buyer == me


func has_lockpick(player: Player) -> bool:
	return ItemDB.held_lockpick(player) != null


func lockpick_display_name() -> String:
	if _lockpick_target in [&"Trunk", &"Trunk_L", &"Trunk_R"]:
		return "%s Trunk" % display_name
	return str(display_name)


func lockpick_stages(player: Player) -> int:
	var pick := ItemDB.held_lockpick(player)
	if pick == null:
		return 6
	return pick.lockpick_hits_for(&"car")


func panel_open_amount(id: StringName) -> float:
	var panel: _Panel = _panels.get(id)
	return panel.amount if panel != null else 0.0


func _tick_chase_follow(delta: float) -> void:
	_follow_toward(global_position, global_rotation.y, delta)


## The chase camera follows where the car is drawn: with physics
## interpolation on, an interpolated car moves on screen every rendered frame,
## so the follow point does too (in physics ticks only, the view froze on most
## frames above 60 fps while the car slid on).
func _render_follow() -> bool:
	return is_physics_interpolated_and_enabled() and not Engine.is_in_physics_frame()


func _tick_render_follow() -> void:
	var frame := Engine.get_process_frames()
	if frame == _follow_frame:
		return
	_follow_frame = frame
	var drawn := PhysicsUtil.drawn_transform(self)
	_follow_toward(drawn.origin, drawn.basis.get_euler().y, get_process_delta_time())


func _follow_toward(target: Vector3, target_yaw: float, delta: float) -> void:
	var dt := maxf(delta, 0.0001)
	if not _cam_ready:
		_cam_follow = target
		_cam_yaw = target_yaw
		_cam_ready = true
		return
	# Follow heading tightly; damp height so suspension does not snap the lens.
	_cam_yaw = lerp_angle(_cam_yaw, target_yaw, 1.0 - exp(-28.0 * dt))
	_cam_follow.x = lerpf(_cam_follow.x, target.x, 1.0 - exp(-16.0 * dt))
	_cam_follow.z = lerpf(_cam_follow.z, target.z, 1.0 - exp(-16.0 * dt))
	_cam_follow.y = lerpf(_cam_follow.y, target.y, 1.0 - exp(-8.0 * dt))


## The chase camera this rendered frame. The boom pivot ([method chase_pivot])
## rides the car's smoothed position; [param orbit_yaw] / [param orbit_pitch]
## swing the arm around it. By default the yaw is an offset from the car's
## heading (the arm turns with the car). With [param free] it is a world yaw
## instead ([method chase_rest_yaw] = straight behind the car right now): the
## view keeps the player's own look while the car turns under it.
func chase_camera_transform(orbit_yaw: float = 0.0, orbit_pitch: float = 0.0,
		free: bool = false) -> Transform3D:
	_refresh_remote_pose()
	if _render_follow():
		_tick_render_follow()
	if not _cam_ready:
		var drawn := PhysicsUtil.drawn_transform(self)
		_cam_follow = drawn.origin
		_cam_yaw = drawn.basis.get_euler().y
		_cam_ready = true
	var yaw_basis := Basis(Vector3.UP, _cam_yaw)
	var centre := chase_pivot()
	var rel := chase_offset - centre
	var boom := Basis(Vector3.UP, orbit_yaw) * Basis(Vector3.RIGHT, orbit_pitch)
	if not free:
		boom = yaw_basis * boom
	var look := _cam_follow + yaw_basis * centre
	var from := look + boom * rel
	if is_inside_tree():
		from = _clip_chase_camera(look, from)
	var xform := Transform3D(Basis.IDENTITY, from)
	var to_look := look - from
	if to_look.length_squared() < 0.0004:
		to_look = yaw_basis * Vector3.FORWARD
	return xform.looking_at(look, Vector3.UP)


## Body-space boom pivot: [member chase_look], moved front to back onto the
## chassis box centre when [member chase_pivot_at_center] is set (once the
## colliders are built in _ready).
func chase_pivot() -> Vector3:
	if not chase_pivot_at_center or not is_node_ready():
		return chase_look
	var mid := _exit_body_box().get_center()
	return Vector3(chase_look.x, chase_look.y, mid.z)


## World yaw that puts the free chase camera ([method chase_camera_transform]
## with free on) straight behind the car as it is drawn now.
func chase_rest_yaw() -> float:
	return PhysicsUtil.drawn_transform(self).basis.get_euler().y


func reset_chase_arm() -> void:
	_camera_arm = -1.0
	_cam_ready = false


func _clip_chase_camera(look: Vector3, desired: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var clipped := desired
	if space != null:
		# Start above the cabin so the hull is not an inside-hit every frame.
		var probe := look + Vector3.UP * 0.45
		var query := PhysicsRayQueryParameters3D.create(probe, desired)
		query.collision_mask = CameraClip.MASK
		query.exclude = [get_rid()]
		query.hit_from_inside = false
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			var dir := desired - probe
			var full := dir.length()
			if full > 0.0001:
				dir /= full
				var hit_dist := probe.distance_to(hit.position)
				clipped = probe + dir * clampf(hit_dist - chase_clip_radius, chase_min_distance, full)
	var want := look.distance_to(clipped)
	_camera_arm = CameraClip.smooth_length(_camera_arm, want, get_process_delta_time())
	var span := look.distance_to(desired)
	if span < 0.0001:
		return clipped
	return look + (desired - look) * (_camera_arm / span)


func exit_position(door_id: StringName = &"") -> Vector3:
	var id := door_id if door_id != &"" else _enter_door
	return _outside_from_panel(_panels.get(id) as _Panel)


func _outside_from_panel(panel: _Panel) -> Vector3:
	if panel == null or panel.node == null:
		return to_global(Vector3(2.2, 0.0, 1.4))
	var away := panel.node.global_position - global_position
	away.y = 0.0
	var forward := _world_forward()
	away = away - forward * away.dot(forward)
	if away.length_squared() < 0.05:
		away = panel.node.global_position - global_position
		away.y = 0.0
	if away.length_squared() < 0.05:
		away = global_basis.x
	var at := global_position + away.normalized() * 2.2
	at.y = global_position.y
	return at


## Server: where [param player] gets out, checked against the world. Tries the
## seat's side (driver Door_FL, passengers alternate FR / FL), the other side,
## the rear, the front, then the roof. A spot passes when both cabin rays to it
## are clear (no wall between the seat and the spot), there is walkable ground
## under it within [constant EXIT_DROP] / [constant EXIT_STEP], the player's
## capsule fits there, it is in a [BuildingInterior] the car stands in (or
## outside like it), and it is on the playable map. Loose props riding inside
## the car do not block the rays. When none of those pass, a second round
## tries spots further out and past the corners, and lets a car indoors put
## its rider outside (out of a garage door); then the roof. Returns
## {"ok", "pos" (feet on the ground), "door" (side door to swing or &""),
## "kind" (&"seat", &"other", &"rear", &"front", &"roof")}; "ok" false when
## nothing passed. [param from_door] (Door_FL / Door_FR) picks the side instead of
## the player's seat (officers getting out, [method _chase_exit]).
func pick_exit(player: Player, from_door: StringName = &"") -> Dictionary:
	var fail := {"ok": false, "pos": global_position, "door": &"", "kind": &""}
	if not is_inside_tree():
		return fail
	var space := get_world_3d().direct_space_state
	if space == null:
		return fail
	var hull := _exit_hull()
	var fwd: Vector3 = hull["fwd"]
	var right: Vector3 = hull["right"]
	var center: Vector3 = hull["center"]
	var base_y: float = hull["base_y"]
	var half_w: float = hull["half_w"]
	var half_l: float = hull["half_l"]
	var radius := 0.34
	var height := 1.8
	var shape: Shape3D = null
	if player != null and player.collider != null and player.collider.shape is CapsuleShape3D:
		shape = player.collider.shape
		radius = (shape as CapsuleShape3D).radius
		height = (shape as CapsuleShape3D).height
	if shape == null:
		var capsule := CapsuleShape3D.new()
		capsule.radius = radius
		capsule.height = height
		shape = capsule
	var seat_door := from_door if from_door != &"" else _seat_door_for(player)
	var seat_sign := _door_side(seat_door, center, right)
	var door_f := 0.0
	var panel: _Panel = _panels.get(seat_door)
	if panel != null and panel.node != null:
		door_f = clampf((panel.node.global_position - center).dot(fwd), -half_l + radius, half_l - radius)
	var side_reach := half_w + radius + EXIT_GAP
	var end_reach := half_l + radius + EXIT_GAP
	var tries: Array[Dictionary] = []
	for s: float in [seat_sign, -seat_sign]:
		var kind := &"seat" if s == seat_sign else &"other"
		var door := _door_on_side(s, center, right)
		for f: float in [door_f, 0.0, -door_f]:
			tries.append({"kind": kind, "door": door, "from": center + fwd * f,
				"at": center + fwd * f + right * (s * side_reach)})
			if absf(door_f) < 0.5:
				break
	tries.append({"kind": &"rear", "door": &"", "from": center, "at": center - fwd * end_reach})
	tries.append({"kind": &"front", "door": &"", "from": center, "at": center + fwd * end_reach})
	var homes := _exit_homes(center, fwd, half_l, base_y)
	for t: Dictionary in tries:
		var feet := _exit_spot_ok(space, t["from"], t["at"], base_y, radius, height, shape, homes, false)
		if feet != Vector3.INF:
			return {"ok": true, "pos": feet, "door": t["door"], "kind": t["kind"]}
	# Nothing beside the doors: a free spot nearby (further out, past the
	# corners, off the bumpers to either side), and out through an open
	# garage or shop door onto the street (the cabin rays still need a clear
	# way there). Then the roof.
	for t: Dictionary in tries + _exit_near_spots(center, fwd, right, seat_sign, side_reach, end_reach, half_w):
		var feet := _exit_spot_ok(space, t["from"], t["at"], base_y, radius, height, shape, homes, true)
		if feet != Vector3.INF:
			return {"ok": true, "pos": feet, "door": t["door"], "kind": t["kind"]}
	for doorway: bool in [false, true]:
		var roof := _exit_roof_ok(space, center, base_y, hull["top_y"], height, shape, homes, doorway)
		if roof != Vector3.INF:
			return {"ok": true, "pos": roof, "door": &"", "kind": &"roof"}
	return fail


## The [BuildingInterior]s the car stands in (null for outside), sampled along
## its length at knee and chest height off the floor under it: a car across a
## garage doorway is in both.
func _exit_homes(center: Vector3, fwd: Vector3, half_l: float, base_y: float) -> Array:
	var homes: Array = []
	for f: float in [0.0, 0.8, -0.8]:
		for h: float in [0.5, 1.0]:
			var at := center + fwd * (half_l * f)
			var home := BuildingInterior.around(Vector3(at.x, base_y + h, at.z), get_tree())
			if not homes.has(home):
				homes.append(home)
	return homes


## Extra exit spots for when none beside the doors passed ([method pick_exit]).
func _exit_near_spots(center: Vector3, fwd: Vector3, right: Vector3, seat_sign: float,
		side_reach: float, end_reach: float, half_w: float) -> Array[Dictionary]:
	var spots: Array[Dictionary] = []
	for s: float in [seat_sign, -seat_sign]:
		var kind := &"seat" if s == seat_sign else &"other"
		var door := _door_on_side(s, center, right)
		spots.append({"kind": kind, "door": door, "from": center,
			"at": center + right * (s * (side_reach + EXIT_NEAR_STEP))})
		for e: float in [-1.0, 1.0]:
			spots.append({"kind": &"rear" if e < 0.0 else &"front", "door": &"", "from": center,
				"at": center + fwd * (e * end_reach) + right * (s * half_w)})
			spots.append({"kind": &"rear" if e < 0.0 else &"front", "door": &"", "from": center,
				"at": center + fwd * (e * (end_reach - EXIT_NEAR_STEP)) + right * (s * side_reach)})
	for e: float in [-1.0, 1.0]:
		spots.append({"kind": &"rear" if e < 0.0 else &"front", "door": &"", "from": center,
			"at": center + fwd * (e * (end_reach + EXIT_NEAR_STEP))})
	return spots


## The car's footprint in the world, from its collision shapes: centre (at the
## origin's height), flat forward / right, half width and length, roof top and
## the ground height under the middle of it.
func _exit_hull() -> Dictionary:
	var fwd := _world_forward()
	var right := fwd.cross(Vector3.UP).normalized()
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	var origin := global_position
	var box := _exit_body_box()
	for i in 8:
		var rel := global_transform * box.get_endpoint(i) - origin
		var p := Vector3(rel.dot(right), rel.y, rel.dot(fwd))
		lo = lo.min(p)
		hi = hi.max(p)
	var center := origin + right * ((lo.x + hi.x) * 0.5) + fwd * ((lo.z + hi.z) * 0.5)
	var base_y := origin.y + lo.y
	var space := get_world_3d().direct_space_state
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(center + Vector3.UP * (hi.y * 0.5),
				Vector3(center.x, base_y - EXIT_DROP, center.z), EXIT_MASK, [get_rid()])
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			base_y = (hit.position as Vector3).y
	return {"fwd": fwd, "right": right, "center": center, "base_y": base_y,
		"top_y": origin.y + hi.y, "half_w": (hi.x - lo.x) * 0.5, "half_l": (hi.z - lo.z) * 0.5}


## Body-space box around the chassis collision shapes, built once.
func _exit_body_box() -> AABB:
	if _exit_box.has_volume():
		return _exit_box
	var box := AABB()
	var first := true
	for child: Node in get_children():
		var cs := child as CollisionShape3D
		if cs == null or cs.disabled or cs.shape == null:
			continue
		var part := cs.transform * cs.shape.get_debug_mesh().get_aabb()
		box = part if first else box.merge(part)
		first = false
	if first or not box.has_volume():
		box = AABB(Vector3(-0.9, 0.0, -2.2), Vector3(1.8, 1.4, 4.4))
	_exit_box = box
	return box


## The door a rider gets out of: the driver Door_FL, passengers alternate
## Door_FR / Door_FL (a 2-door car has no rear doors; the seat still has a side).
func _seat_door_for(player: Player) -> StringName:
	if player == null:
		return &"Door_FL"
	if is_driver(player.peer_id):
		return &"Door_FL"
	var index := occupant_index(player.peer_id)
	return &"Door_FR" if index < 0 or index % 2 == 1 else &"Door_FL"


## +1 when [param door] hangs on the car's right, -1 on the left.
func _door_side(door: StringName, center: Vector3, right: Vector3) -> float:
	var panel: _Panel = _panels.get(door)
	if panel == null or panel.node == null:
		return 1.0 if door == &"Door_FR" else -1.0
	return 1.0 if (panel.node.global_position - center).dot(right) >= 0.0 else -1.0


func _door_on_side(side: float, center: Vector3, right: Vector3) -> StringName:
	for id: StringName in [&"Door_FL", &"Door_FR"]:
		if _panels.has(id) and _door_side(id, center, right) == side:
			return id
	return &""


## Feet position for a side / rear / front exit spot, or Vector3.INF.
func _exit_spot_ok(space: PhysicsDirectSpaceState3D, from: Vector3, at: Vector3, base_y: float,
		radius: float, height: float, shape: Shape3D, homes: Array, doorway: bool) -> Vector3:
	# 1. Reach: both cabin rays to the far edge of the capsule are clear.
	var out := Vector3(at.x - from.x, 0.0, at.z - from.z)
	if out.length_squared() < 0.0001:
		return Vector3.INF
	var edge := at + out.normalized() * radius
	for h: float in [EXIT_RAY_LOW, EXIT_RAY_HIGH]:
		var exclude: Array[RID] = [get_rid()]
		for attempt in EXIT_RIDER_PROPS + 1:
			var ray := PhysicsRayQueryParameters3D.create(Vector3(from.x, base_y + h, from.z),
					Vector3(edge.x, base_y + h, edge.z), EXIT_MASK, exclude)
			var rh := space.intersect_ray(ray)
			if rh.is_empty():
				break
			# A loose prop riding in the cabin or the cargo bay (a money bag
			# not stowed) is not a wall: look past it.
			if attempt < EXIT_RIDER_PROPS and _rides_inside(rh.collider):
				exclude.append(rh.rid)
				continue
			return Vector3.INF
	# 2. Ground: walkable, a short drop at most, a kerb step up at most.
	var down := PhysicsRayQueryParameters3D.create(Vector3(at.x, base_y + EXIT_RAY_HIGH, at.z),
			Vector3(at.x, base_y - EXIT_DROP, at.z), EXIT_MASK, [get_rid()])
	down.hit_from_inside = true
	var ground := space.intersect_ray(down)
	if ground.is_empty() or (ground.normal as Vector3).y < FLOOR_HIT_NORMAL_Y:
		return Vector3.INF
	var feet := ground.position as Vector3
	if feet.y > base_y + EXIT_STEP:
		return Vector3.INF
	return feet if _exit_feet_ok(space, feet, height, shape, homes, doorway, []) else Vector3.INF


## A loose body (prop, pickup, bag) whose middle is inside this car's hull.
func _rides_inside(collider: Object) -> bool:
	var body := collider as RigidBody3D
	if body == null or body is Vehicle:
		return false
	return _exit_body_box().grow(0.1).has_point(to_local(body.global_position))


## Feet position on the roof (the hull is the ground), or Vector3.INF.
func _exit_roof_ok(space: PhysicsDirectSpaceState3D, center: Vector3, base_y: float, top_y: float,
		height: float, shape: Shape3D, homes: Array, doorway: bool) -> Vector3:
	var up := PhysicsRayQueryParameters3D.create(Vector3(center.x, base_y + EXIT_RAY_LOW, center.z),
			Vector3(center.x, top_y + height + 0.2, center.z), EXIT_MASK, [get_rid()])
	if not space.intersect_ray(up).is_empty():
		return Vector3.INF
	var down := PhysicsRayQueryParameters3D.create(Vector3(center.x, top_y + 0.6, center.z),
			Vector3(center.x, base_y, center.z), EXIT_MASK)
	var roof := space.intersect_ray(down)
	if roof.is_empty() or roof.collider != self or (roof.normal as Vector3).y < 0.6:
		return Vector3.INF
	var feet := roof.position as Vector3
	return feet if _exit_feet_ok(space, feet, height, shape, homes, doorway, [get_rid()]) else Vector3.INF


## The capsule fits standing at [param feet] (a little up, so kerb edges do not
## count), it is in an interior the car stands in or outside like it
## ([param homes], [method _exit_homes]), and on the map. [param doorway]: also
## outside when the car is indoors (out through a garage door).
func _exit_feet_ok(space: PhysicsDirectSpaceState3D, feet: Vector3, height: float, shape: Shape3D,
		homes: Array, doorway: bool, exclude: Array[RID]) -> bool:
	var fit := PhysicsShapeQueryParameters3D.new()
	fit.shape = shape
	fit.collision_mask = EXIT_MASK
	fit.exclude = exclude
	fit.transform = Transform3D(Basis.IDENTITY, feet + Vector3.UP * (height * 0.5 + 0.2))
	if not space.intersect_shape(fit, 1).is_empty():
		return false
	var inside := BuildingInterior.around(feet + Vector3.UP * 0.5, get_tree())
	if not homes.has(inside) and not (doorway and inside == null):
		return false
	return on_playable_map(feet)


## True when [param at] is inside the map's [WorldMapRig] rectangle (plus
## [constant EXIT_MAP_MARGIN]) and above [constant Player.KILL_Y]. No rig: XZ
## always passes.
static func on_playable_map(at: Vector3) -> bool:
	if at.y < Player.KILL_Y:
		return false
	var rig := WorldMapRig.current
	if rig == null:
		return true
	var lo := Vector2(minf(rig.bounds_min.x, rig.bounds_max.x), minf(rig.bounds_min.y, rig.bounds_max.y))
	var hi := Vector2(maxf(rig.bounds_min.x, rig.bounds_max.x), maxf(rig.bounds_min.y, rig.bounds_max.y))
	lo -= Vector2.ONE * EXIT_MAP_MARGIN
	hi += Vector2.ONE * EXIT_MAP_MARGIN
	return at.x >= lo.x and at.x <= hi.x and at.z >= lo.y and at.z <= hi.y


# --------------------------------------------------------------------------
# Simulation
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if _tick_dormant(delta):
		return
	_refresh_wheel_owner(true)
	if _snapshots != null and not _wants_snapshots():
		_stop_snapshots()
	var smoothed := _snapshots != null and not _snapshots.is_empty()
	if not smoothed:
		# Only a seated player's chase camera reads the follow point. Drawn
		# interpolated, it follows in rendered frames (chase_camera_transform).
		if not is_occupied():
			_cam_ready = false
		elif not is_physics_interpolated_and_enabled():
			_tick_chase_follow(delta)
	_sync_late_occupants()
	_tick_panels(delta)
	_cull_wait -= delta
	if _cull_wait <= 0.0:
		_cull_wait = CULL_REFRESH
		_apply_cull()
	_tick_siren()
	_tick_radio()
	_tick_stuck_clock(delta)
	if not is_multiplayer_authority():
		# A player-driven car plays out of the snapshot buffer in render
		# frames (_refresh_remote_pose); the rest still lerp here.
		if not smoothed:
			_follow_network(delta)
		_tick_engine_audio(delta)
		return
	_tick_fuel(delta)
	_sync_sleep_policy()
	if net_driver == 0 and (_drift_grip_shown != 1.0 or _drift_steer != 0.0 or _drift_handbrake):
		_reset_drift()
	if net_driver != 0:
		if _is_local_driver():
			_drive_from_input(delta)
	elif _wanted_chase:
		_wanted_chase_ai(delta)
	elif _park_mode != &"":
		_tick_park(delta)
	elif _is_traffic() and _traffic_culled:
		_tick_crew_watch()
		_cull_accum += delta
		if _cull_accum >= 0.12:
			_cheap_traffic_slide(_cull_accum)
			_cull_accum = 0.0
		_tick_unoccupied_idle(delta)
		_publish_pose()
		_tune_sync_rate(delta)
		_tick_engine_audio(delta)
		return
	elif _is_traffic():
		_traffic_ai(delta)
		_tick_crew_watch()
	else:
		_idle_drive(delta)
		_tick_crew_watch()
	_tick_unoccupied_idle(delta)
	_publish_pose()
	_tune_sync_rate(delta)
	_tick_skid(delta, false)
	_refresh_brake_smoke()
	_strike_characters()
	_tick_wheel_fx(delta)
	_try_sleep()
	_tick_engine_audio(delta)


## Parked cars away from every player: nothing in the full tick can change,
## so the tick stops ([method _go_dormant]). Its timer runs the cull and the
## check a few times a second; a physics wake, a pose that moved, or
## [method _wake] hands it back to the full tick at once.
func _tick_dormant(delta: float) -> bool:
	if _dormant:
		# Something turned the tick back on without waking the car.
		_leave_dormant()
	_dormant_wait -= delta
	if _dormant_wait > 0.0:
		return false
	_dormant_wait = DORMANT_CHECK
	if not _can_go_dormant():
		return false
	_go_dormant()
	return true


func _bind_dormant_timer() -> void:
	_dormant_timer = Timer.new()
	_dormant_timer.name = "DormantCheck"
	_dormant_timer.wait_time = DORMANT_CHECK
	_dormant_timer.process_callback = Timer.TIMER_PROCESS_PHYSICS
	_dormant_timer.timeout.connect(_recheck_dormant)
	add_child(_dormant_timer)
	if not sleeping_state_changed.is_connected(_on_sleeping_changed):
		sleeping_state_changed.connect(_on_sleeping_changed)


## No script tick, no engine sound, no brake smoke; the pose Sync slows down.
## VehicleBody3D's own per-frame wheel drawing stops too: the body sleeps, so
## its wheel poses cannot change, and 75 parked cars redrew four wheels each
## every rendered frame. [member _engine_wheels] is kept, so the first tick
## after [method _leave_dormant] hands the wheels straight back.
func _go_dormant() -> void:
	_dormant = true
	_apply_cull()
	_skid = 0.0
	_refresh_squeal(1.0)
	_refresh_brake_smoke(false)
	if is_multiplayer_authority():
		var sync := get_node_or_null(^"Sync") as MultiplayerSynchronizer
		if sync != null:
			sync.replication_interval = SYNC_REST
	set_physics_process(false)
	if is_processing_internal():
		set_process_internal(false)
	if _dormant_timer != null and _dormant_timer.is_inside_tree():
		# Staggered so a street of parked cars does not check on one tick.
		_dormant_timer.start(DORMANT_CHECK * randf_range(0.5, 1.0))


func _leave_dormant() -> void:
	if not _dormant:
		return
	_dormant = false
	_dormant_wait = DORMANT_CHECK
	if _dormant_timer != null:
		_dormant_timer.stop()
	set_physics_process(true)
	# Wheel drawing back on now (engine-owned wheels), not a tick later.
	_refresh_wheel_owner()


## Dormant timer: still parked with nobody near? Otherwise back to the tick.
func _recheck_dormant() -> void:
	if not _dormant:
		_dormant_timer.stop()
		return
	# A parked cop car keeps its abandon clock while it sleeps.
	if police_abandon_applies():
		_tick_unoccupied_idle(_dormant_timer.wait_time)
		if is_queued_for_deletion():
			return
	if _can_go_dormant():
		_apply_cull()
		_dormant_timer.start(_dormant_recheck_wait())
		return
	_leave_dormant()


## Far from every player and from the edge of the local view's draw range,
## the next look can wait: nobody closes DORMANT_CLOSING m a second.
func _dormant_recheck_wait() -> float:
	var gap := PlayerViews.nearest_distance(get_tree(), global_position) - DORMANT_RANGE
	if _local_player() != null:
		gap = minf(gap, absf(_viewer_dist - mesh_cull_range * GameConfig.view_scale()))
	return clampf(gap / DORMANT_CLOSING, DORMANT_CHECK, DORMANT_CHECK_MAX)


## Server / driver: Jolt woke the body (a hit, a push, a prop landing on it).
func _on_sleeping_changed() -> void:
	if not sleeping:
		_leave_dormant()


func _can_go_dormant() -> bool:
	if net_driver != 0 or not net_occupants.is_empty() or net_siren:
		return false
	if _is_traffic() or _park_mode != &"" or _wanted_chase or _chase_unit \
			or not _crew.is_empty() or _alarm_left > 0.0:
		return false
	if _engine_loop != null and _engine_loop.playing:
		return false
	if is_multiplayer_authority():
		if not sleeping:
			return false
	elif global_position.distance_squared_to(net_position) > 0.000001 \
			or absf(angle_difference(rotation.y, net_yaw)) > 0.001:
		return false
	for id: StringName in _panels:
		var panel: _Panel = _panels[id]
		if panel.amount != _panel_net_target(id):
			return false
	return PlayerViews.nearest_distance(get_tree(), global_position) > DORMANT_RANGE


func _is_local_driver() -> bool:
	var local := UIManager.local_player as Player
	return local != null and local.peer_id == net_driver


func _drive_from_input(delta: float) -> void:
	var throttle := 0.0
	var steer_input := 0.0
	var braking := false
	if UIManager.movement_has_focus():
		# A controller drives on the triggers (drive_gas / drive_brake) and
		# steers with the stick; the stick's forward / back stays out of it.
		if Pad.using_pad:
			throttle = Input.get_action_strength(&"drive_gas") - Input.get_action_strength(&"drive_brake")
		else:
			throttle = Input.get_axis(&"move_back", &"move_forward") \
				+ Input.get_action_strength(&"drive_gas") - Input.get_action_strength(&"drive_brake")
			throttle = clampf(throttle, -1.0, 1.0)
		steer_input = Input.get_axis(&"move_right", &"move_left")
		braking = Input.is_action_pressed(&"jump")
	if absf(throttle) > 0.04 or absf(steer_input) > 0.04 or braking:
		_wake()
	_apply_drive(throttle, steer_input, braking, delta)


func _apply_drive(throttle: float, steer_input: float, braking: bool, delta: float) -> void:
	var speed_xz := _planar_speed()
	_speed = speed_xz
	var top := _top_speed()
	# A handbrake slide (and one carried on the gas, or Space at slide speed)
	# steers on the plain lock and rate, so drifts feel as before the boost.
	var boosted := not (_drift_handbrake or _drift_carry or (braking and speed_xz >= drift_entry_speed()))
	var steer_limit := player_steer_limit(speed_xz / maxf(top, 0.01), boosted)
	var rate := steer_speed * (player_steer_rate if boosted else 1.0)
	_steer = move_toward(_steer, steer_input * steer_limit, rate * delta)
	_tick_drift(throttle, steer_input, braking, delta)
	steering = (_steer + _drift_steer) * _force_sign
	_apply_throttle(throttle, braking)


## A player driver's full lock (rad) at this share of top speed: the plain
## lock narrowed to 55% at top speed, times [member player_steer_boost]
## faded out between [constant PLAYER_STEER_FADE_FROM] and
## [constant PLAYER_STEER_FADE_TO] (unless boosted is false).
func player_steer_limit(speed_share: float, boosted: bool = true) -> float:
	var share := clampf(speed_share, 0.0, 1.0)
	if not boosted:
		return deg_to_rad(steer_degrees) * mod_steer * lerpf(1.0, 0.55, share)
	var fade := clampf((share - PLAYER_STEER_FADE_FROM) / (PLAYER_STEER_FADE_TO - PLAYER_STEER_FADE_FROM), 0.0, 1.0)
	return deg_to_rad(steer_degrees) * mod_steer * lerpf(1.0, 0.55, share) * lerpf(player_steer_boost, 1.0, fade)


func _apply_throttle(throttle: float, braking: bool) -> void:
	var drive := _drive_axis()
	var along := linear_velocity.dot(drive)
	var speed_xz := _planar_speed()
	_speed = speed_xz
	if braking:
		engine_force = 0.0
		brake = handbrake_force
		net_braking = speed_xz > 1.4
		if _drift_handbrake and net_driver != 0:
			# Sliding: the rears lock, the fronts barely brake, and no
			# straightening pull (it would kill the slide).
			_brake_rear_mostly()
			return
		_brake_assist()
		return
	# Back while rolling forward is the foot brake: it needs no gas.
	if throttle < -0.08 and along > 1.2:
		engine_force = 0.0
		brake = brake_force
		net_braking = true
		_brake_assist()
		return
	# An empty tank only cuts a player's throttle; AI drivers (traffic, cops,
	# crews) never burn fuel and their brakes are negative throttle too.
	if net_driver != 0 and _out_of_fuel():
		if absf(throttle) > 0.05:
			_note_empty_tank()
		throttle = 0.0
	brake = 0.0
	net_braking = false
	if absf(throttle) <= 0.05:
		engine_force = 0.0
		if speed_xz > 0.4:
			brake = brake_force * 0.12
		return
	var limit := _top_speed() if throttle > 0.0 else _reverse_limit()
	var want := throttle * limit
	var error := want - along
	var accel := clampf(error * 2.2, -_accel_rate(throttle < 0.0), _accel_rate(throttle < 0.0))
	# One push only. engine_force plus a body shove makes Jolt fight the wheels.
	# The shove acts at the centre of mass, so it goes through the tyres that
	# touch: none on a roof, a side or in the air.
	var force := accel * mass * drive_traction()
	engine_force = 0.0
	if force != 0.0:
		apply_central_force(drive * force)


## 0..1 share of the drive push the ground takes right now: 0 while the car
## leans more than [constant DRIVE_UPRIGHT_DEGREES] from world up or no tyre
## stands on ground ([constant DRIVE_GROUND_DEGREES]), full with half the
## wheels down (one wheel of four: half). The push is a body force, so without
## this a car on its roof, its side or in the air still drove and steered on
## the throttle.
func drive_traction() -> float:
	if global_basis.y.normalized().y < cos(deg_to_rad(DRIVE_UPRIGHT_DEGREES)):
		return 0.0
	if _wheels.is_empty():
		return 1.0
	var ground_y := cos(deg_to_rad(DRIVE_GROUND_DEGREES))
	var down := 0
	for row: Dictionary in _wheels:
		var wheel := row["node"] as VehicleWheel3D
		if wheel != null and is_instance_valid(wheel) and wheel.is_in_contact() \
				and wheel.get_contact_normal().y >= ground_y:
			down += 1
	return clampf(float(down) / maxf(_wheels.size() * 0.5, 1.0), 0.0, 1.0)


# --------------------------------------------------------------------------
# Flip upright (`car_flip`): a rider rights a car on its roof or side
# --------------------------------------------------------------------------

## Leaning more than [constant DRIVE_UPRIGHT_DEGREES] (no traction) and slower
## than this (m/s): a rider may flip it back onto its wheels.
const FLIP_MAX_SPEED := 2.0
## Still tumbling faster than this (rad/s, the simulating peer): not yet.
const FLIP_MAX_SPIN := 1.5
## Dropped from this high (m) over its standing height, so it lands on its tyres.
const FLIP_LIFT := 0.35
## One flip per car this often (host).
const FLIP_COOLDOWN_MSEC := 1500

var _flip_cool_msec := 0


## On its roof or side: past [constant DRIVE_UPRIGHT_DEGREES] from world up.
func is_flipped() -> bool:
	return global_basis.y.normalized().y < cos(deg_to_rad(DRIVE_UPRIGHT_DEGREES))


## Flipped and as good as stopped, not a wreck: the HUD's "Flip upright" row
## and the host's check. A copy that does not simulate the car reads the
## driver's synced speed.
func can_flip_upright() -> bool:
	if is_wrecked() or not is_flipped():
		return false
	if _simulating:
		return linear_velocity.length() <= FLIP_MAX_SPEED \
			and angular_velocity.length() <= FLIP_MAX_SPIN
	return absf(net_speed) <= FLIP_MAX_SPEED


## Local rider pressed `car_flip`. The host decides.
func request_flip_upright(player: Player) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		_server_flip_upright(player)
	else:
		_rpc_request_flip.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_flip() -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null:
		_server_flip_upright(player)


## Host: anyone aboard may right it. The peer that simulates the body (the
## driver, else the host) puts it on its wheels, the pose Sync carries it.
func _server_flip_upright(player: Player) -> void:
	if player == null or not is_occupant(player.peer_id) or not can_flip_upright():
		return
	var now := Time.get_ticks_msec()
	if now < _flip_cool_msec:
		return
	_flip_cool_msec = now + FLIP_COOLDOWN_MSEC
	note_touched()
	var xf := upright_transform()
	var owner_peer := get_multiplayer_authority()
	if owner_peer == multiplayer.get_unique_id() or multiplayer.multiplayer_peer == null:
		_apply_flip_upright(xf)
	elif NetUtil.can_see(self, owner_peer):
		_rpc_apply_flip.rpc_id(owner_peer, xf)
	_broadcast_sfx(&"door_hit", -4.0)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_apply_flip(xf: Transform3D) -> void:
	if not NetUtil.from_server(self) or not is_multiplayer_authority():
		return
	_apply_flip_upright(xf)


## Standing on its wheels where it lies: same heading, a short drop onto the
## floor under it ([constant FLIP_LIFT]).
func upright_transform() -> Transform3D:
	var ahead := global_basis.z.slide(Vector3.UP)
	if ahead.length_squared() < 0.01:
		# Nose straight up or down: the roof points where the nose went.
		ahead = global_basis.y.slide(Vector3.UP) * signf(global_basis.z.y)
	if ahead.length_squared() < 0.0001:
		ahead = Vector3.BACK
	var basis := Basis.from_euler(Vector3(0.0, atan2(ahead.x, ahead.z), 0.0))
	var at := global_position
	var floor_y := at.y - ground_clearance()
	var space := get_world_3d().direct_space_state
	if space != null:
		# From just over the origin (inside the hull, which is left out): a
		# garage ceiling over the car is never taken for the floor.
		var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.3, at + Vector3.DOWN * 4.0, 1 | 16)
		q.exclude = [get_rid()]
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			floor_y = (hit["position"] as Vector3).y
	return Transform3D(basis, Vector3(at.x, floor_y + ground_clearance() + FLIP_LIFT, at.z))


func _apply_flip_upright(xf: Transform3D) -> void:
	_wake()
	global_transform = xf
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	engine_force = 0.0
	brake = 0.0
	_speed = 0.0
	_steer = 0.0
	_reset_drift()
	reset_physics_interpolation()
	_publish_pose()
	for volume: StorageVolume in _stow_volumes:
		volume.pin_held()


# --------------------------------------------------------------------------
# Respawn at garage (`car_flip` on a wedged car, Hot Fixes 0.14.14)
# --------------------------------------------------------------------------
# A car stuck in the map (nose and tail both in a wall, a pole, a fence) and
# stopped: the same key that flips a car puts it on the crib's street
# ([CribParking]) with everyone still in their seats. Never during a heist or
# mission, in a job's car, or with any rider WANTED (no free escape).

## Slower than this (planar m/s) ...
const STUCK_SPEED := 0.8
## ... for this long (s) with someone aboard: the car counts as stopped
## (throttle on or not).
const STUCK_SECONDS := 2.0
## Traces reach this far (m) past each bumper, starting [constant STUCK_INSET]
## inside it (a nose already in a wall still hits).
const STUCK_REACH := 0.6
const STUCK_INSET := 0.3
## Trace heights over the bottom of the hull (m) and lanes across it (share
## of half the width). Any trace of an end hitting blocks that end.
const STUCK_HEIGHTS: Array[float] = [0.3, 0.85]
const STUCK_LANES: Array[float] = [-0.7, 0.0, 0.7]
## World geometry out of the car's own mask: the map and placed props. Other
## cars can be shoved and never count.
const STUCK_WORLD := 1 | 16
## The traces rerun at most this often (ms) per peer.
const STUCK_RECHECK_MSEC := 250
## One respawn per car this often (host).
const RESPAWN_COOLDOWN_MSEC := 15000
## Peers drop driver poses this far (m) from the new spot for this long (ms)
## after a respawn: poses sent before the driver got the move.
const RESPAWN_POSE_GUARD := 8.0
const RESPAWN_POSE_GUARD_MSEC := 600
const RESPAWN_NO_SPOT_TEXT := "No free spot by the garage."
const RESPAWN_JOB_CAR_TEXT := "Not in a job car."
const RESPAWN_NOT_STUCK_TEXT := "The car isn't stuck."

var _stuck_slow := 0.0
var _stuck_check_msec := 0
var _stuck_blocked := false
var _respawn_cool_msec := 0
var _pose_guard_msec := 0
var _pose_guard := Transform3D()


## Every peer, each tick: seconds the occupied car has been as good as
## stopped. A copy that does not simulate it reads the driver's synced speed.
func _tick_stuck_clock(delta: float) -> void:
	if not is_occupied():
		_stuck_slow = 0.0
		return
	var speed := _planar_speed() if _simulating else absf(net_speed)
	_stuck_slow = _stuck_slow + delta if speed <= STUCK_SPEED else 0.0


## Stopped ([constant STUCK_SECONDS] under [constant STUCK_SPEED]) with
## someone aboard, upright, whole, and world geometry within
## [constant STUCK_REACH] past both bumpers ([method ends_blocked]).
func is_wedged() -> bool:
	if is_wrecked() or is_flipped() or not is_occupied() or _stuck_slow < STUCK_SECONDS:
		return false
	return ends_blocked()


## Front and back both hit world geometry. Cached for
## [constant STUCK_RECHECK_MSEC] unless [param fresh].
func ends_blocked(fresh: bool = false) -> bool:
	var now := Time.get_ticks_msec()
	if not fresh and now < _stuck_check_msec:
		return _stuck_blocked
	_stuck_check_msec = now + STUCK_RECHECK_MSEC
	_stuck_blocked = end_blocked(1.0) and end_blocked(-1.0)
	return _stuck_blocked


## [param side] 1 = the nose, -1 = the tail: any of the
## [constant STUCK_HEIGHTS] x [constant STUCK_LANES] traces hits.
func end_blocked(side: float) -> bool:
	if not is_inside_tree():
		return false
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var box := _exit_body_box()
	var fwd := _forward.normalized()
	var right := fwd.cross(Vector3.UP).normalized()
	var half_l := absf(box.size.dot(fwd.abs())) * 0.5
	var half_w := absf(box.size.dot(right.abs())) * 0.5
	var centre := box.get_center()
	var mask := collision_mask & STUCK_WORLD
	for h: float in STUCK_HEIGHTS:
		for lane: float in STUCK_LANES:
			var base := Vector3(centre.x, box.position.y + h, centre.z) + right * (lane * half_w)
			var from := global_transform * (base + fwd * (side * (half_l - STUCK_INSET)))
			var to := global_transform * (base + fwd * (side * (half_l + STUCK_REACH)))
			var q := PhysicsRayQueryParameters3D.create(from, to, mask, [get_rid()])
			q.hit_from_inside = true
			if not space.intersect_ray(q).is_empty():
				return true
	return false


## Why [param player] may not send this car home now ("" = may). Any peer
## (the HUD) and the host read it: no free escape from a job or the cops.
func garage_respawn_blocker(player: Player) -> String:
	if player == null or not is_occupant(player.peer_id) or is_wrecked():
		return "You can't do that right now."
	if Heists != null and Heists.is_running():
		return "Not during a heist. Finish the job first."
	# Job vans, store delivery vans and mission cars: the job decides where they go.
	if has_meta(&"quest_no_save"):
		return RESPAWN_JOB_CAR_TEXT
	for id in net_occupants:
		var rider := NetUtil.player_for_peer(int(id))
		if rider != null and rider._is_wanted_now():
			return "Not with the cops on you."
	return ""


## The HUD's "Respawn at garage" row and the key: wedged and allowed.
func can_respawn_at_garage(player: Player) -> bool:
	return is_wedged() and garage_respawn_blocker(player).is_empty()


## Local rider pressed `car_flip` on a wedged car. The host decides.
func request_garage_respawn(player: Player) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		var why := server_garage_respawn(player)
		if not why.is_empty():
			UIManager.toast(why, UIManager.ToastKind.WARN, 2.4)
	elif multiplayer.multiplayer_peer != null:
		_rpc_request_garage_respawn.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_garage_respawn() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	var player := NetUtil.player_for_peer(peer)
	if player == null:
		return
	var why := server_garage_respawn(player)
	if not why.is_empty():
		_tell_driver(peer, why, UIManager.ToastKind.WARN)


## Host: checks everything again itself (blocker, wedged with fresh traces,
## cooldown), takes the first free spot on the crib's street
## ([method CribParking.street_spots]) and moves the car there on every peer
## with its riders seated. "" on success, else why not.
func server_garage_respawn(player: Player) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	var why := garage_respawn_blocker(player)
	if not why.is_empty():
		return why
	if is_flipped() or _stuck_slow < STUCK_SECONDS or not ends_blocked(true):
		return RESPAWN_NOT_STUCK_TEXT
	var now := Time.get_ticks_msec()
	if now < _respawn_cool_msec:
		return "You just did that. Try again in %d s." % ceili((_respawn_cool_msec - now) / 1000.0)
	var spots := CribParking.street_spots(get_tree(), 1)
	if spots.is_empty():
		return RESPAWN_NO_SPOT_TEXT
	_respawn_cool_msec = now + RESPAWN_COOLDOWN_MSEC
	_send_to_spot(spots[0], true)
	return ""


## Host: [method Player.server_unstuck] for a rider ("I'm Stuck" in the pause
## menu, driver or passenger): the car goes to the garage's street with
## everyone still in their seats, wedged or not. Same rules as the T respawn
## ([method garage_respawn_blocker]: no heist, job car or WANTED rider); the
## rider's own [constant Player.UNSTUCK_COOLDOWN] is the cooldown (it also
## starts the car's [constant RESPAWN_COOLDOWN_MSEC] for the T key). "" when
## the car went, else why not (the caller then does the on-foot I'm Stuck).
func server_unstuck_home(player: Player) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	var why := garage_respawn_blocker(player)
	if not why.is_empty():
		return why
	var spot := unstuck_garage_spot()
	if spot.is_empty():
		return RESPAWN_NO_SPOT_TEXT
	_respawn_cool_msec = Time.get_ticks_msec() + RESPAWN_COOLDOWN_MSEC
	_send_to_spot(spot["spot"], bool(spot["crib"]))
	return ""


## Host: where I'm Stuck takes a car: the first free kerb spot on the crib's
## street ([method CribParking.street_spots], the PlayersGarage, where riders
## respawn), else on the street of the household's other owned garages
## (bought listings of kind `garage`), nearest this car first. {} when none,
## else {"spot": Transform3D (a [CribParking] spot), "crib": bool}.
func unstuck_garage_spot() -> Dictionary:
	var tree := get_tree()
	var spots := CribParking.street_spots(tree, 1)
	if not spots.is_empty():
		return {"spot": spots[0], "crib": true}
	var crib := Story.players_garage(tree)
	var garages: Array[BuildingInterior] = []
	for entry: Dictionary in RealEstate.owned_listings():
		if StringName(entry.get("kind", &"")) != RealEstate.GARAGE:
			continue
		var b := RealEstate.property_building(StringName(entry.get("id", &"")))
		if b != null and b != crib and b.is_inside_tree() and not garages.has(b):
			garages.append(b)
	var at := global_position
	garages.sort_custom(func(x: BuildingInterior, y: BuildingInterior) -> bool:
		return x.global_position.distance_squared_to(at) < y.global_position.distance_squared_to(at))
	for b: BuildingInterior in garages:
		spots = CribParking.street_spots(tree, 1, [], b)
		if not spots.is_empty():
			return {"spot": spots[0], "crib": false}
	return {}


## Host: the car jumps onto [param spot] on every peer with its riders seated
## ([method _rpc_garage_respawn]). [param crib]: the toast says the crib.
func _send_to_spot(spot: Transform3D, crib: bool) -> void:
	note_touched()
	var xf := garage_spot_pose(spot)
	if multiplayer.multiplayer_peer != null:
		_rpc_garage_respawn.rpc(xf, crib)
	else:
		_rpc_garage_respawn(xf, crib)
	_broadcast_sfx(&"door_hit", -4.0)


## The car's pose on a [CribParking] spot: on its tyres on the road (as
## [method park_on_ground]), nose along the street (bodies modelled the
## other way round turned, as [method _face_along]).
func garage_spot_pose(spot: Transform3D) -> Transform3D:
	var along := (-spot.basis.z).slide(Vector3.UP).normalized()
	var at := spot.origin
	var floor_y := at.y
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 2.0, at + Vector3.DOWN * 4.0, 1, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		floor_y = (hit["position"] as Vector3).y
	var yaw := atan2(along.x, along.z)
	var heading := (Basis(Vector3.UP, yaw) * _forward).slide(Vector3.UP)
	if heading.length_squared() > 0.0001:
		heading = heading.normalized()
		yaw += atan2(heading.cross(along).y, heading.dot(along))
	return Transform3D(Basis(Vector3.UP, yaw), Vector3(at.x, floor_y + ground_clearance() + 0.02, at.z))


## Every peer, from the host: the car jumps to [param xf] (no slide over),
## the peer simulating it zeroes it like a flip, cargo is re-pinned, and the
## riders' hidden bodies and chase cameras come along. Seats and the driver
## are untouched, so everyone is still where they sat. [param crib] false: a
## bought garage's street (its own toast).
@rpc("any_peer", "call_local", "reliable")
func _rpc_garage_respawn(xf: Transform3D, crib: bool) -> void:
	if not NetUtil.from_server(self):
		return
	_clear_dents()
	_stop_snapshots()
	_pose_guard = xf
	_pose_guard_msec = Time.get_ticks_msec() + RESPAWN_POSE_GUARD_MSEC
	_set_net_pose(xf)
	if is_multiplayer_authority():
		_apply_flip_upright(xf)
	else:
		global_transform = xf
		reset_physics_interpolation()
		for volume: StorageVolume in _stow_volumes:
			volume.pin_held()
	for volume: StorageVolume in _stow_volumes:
		volume.reset_held_interpolation()
	_stuck_slow = 0.0
	_stuck_blocked = false
	_stuck_check_msec = 0
	_cam_ready = false
	var local := UIManager.local_player as Player
	for id in net_occupants:
		var rider := NetUtil.player_for_peer(int(id))
		if rider == null:
			continue
		rider.global_position = xf.origin
		rider.net_position = xf.origin
		rider.velocity = Vector3.ZERO
		rider.reset_physics_interpolation()
		if NetUtil.is_server(self):
			rider._safe_ground = Vector3.INF
		if rider == local:
			rider.reset_drive_camera()
			# Behind the car on its new heading: outside a physics frame the
			# drawn pose ([method chase_rest_yaw]) is still the old one.
			rider._drive_orbit_yaw = xf.basis.get_euler().y
			if crib:
				UIManager.toast("Back at the crib.", UIManager.ToastKind.INFO, 2.0)
			else:
				UIManager.toast("Back at the garage.", UIManager.ToastKind.INFO, 2.0)


func _set_net_pose(xf: Transform3D) -> void:
	var euler := xf.basis.get_euler()
	net_position = xf.origin
	net_pitch = euler.x
	net_yaw = euler.y
	net_roll = euler.z
	net_speed = 0.0
	_speed = 0.0


## Sync callback guard: right after a respawn, a driver pose from before the
## move (far from the new spot) is put back to the spot instead of played.
func _drop_stale_pose() -> bool:
	if _pose_guard_msec == 0:
		return false
	if Time.get_ticks_msec() > _pose_guard_msec:
		_pose_guard_msec = 0
		return false
	if net_position.distance_to(_pose_guard.origin) <= RESPAWN_POSE_GUARD:
		return false
	_set_net_pose(_pose_guard)
	return true


## Extra stopping power for a player's foot brake and handbrake, on top of
## the wheel brakes: a pull against the car's travel that grows with speed
## ([constant BRAKE_ASSIST] m/s^2 per m/s, at most [constant BRAKE_ASSIST_MAX]).
## It acts at the centre of mass, so it neither dives the nose nor tips the
## car, locks no wheel, and fades out toward a stop. AI drivers keep the plain
## wheel brakes: their braking is negative throttle tuned to following gaps.
func _brake_assist() -> void:
	var decel := brake_assist_decel()
	if decel > 0.0:
		var vel := linear_velocity
		vel.y = 0.0
		apply_central_force(-vel.normalized() * decel * mass)


## m/s^2 the brake assist adds right now (0 for AI drivers, in the air, on its
## side or roof, or nearly stopped).
func brake_assist_decel() -> float:
	if net_driver == 0 or drive_traction() <= 0.0:
		return 0.0
	var speed := Vector2(linear_velocity.x, linear_velocity.z).length()
	if speed < 0.5:
		return 0.0
	return minf(speed * BRAKE_ASSIST, BRAKE_ASSIST_MAX)


# --------------------------------------------------------------------------
# Drift (player drivers only)
# --------------------------------------------------------------------------
# Runs where the car is simulated for its driver (the driver's peer), so a
# client drifts like the host. Space at speed with steering latches a slide:
# the rear grip drops to drift_handbrake_grip, the rears lock and the fronts
# barely brake, with no brake assist. On the gas while still sideways the rear
# keeps drift_hold_grip; a full-lock full-throttle turn near top speed drops
# it to drift_power_grip. Otherwise it ramps back over drift_recover_seconds.
# Past half of drift_max_angle the rear bites back (full grip at the max) and
# the fronts are helped toward the travel, so a tap does not spin the car.
# At city speed the rear grip is lower (drift_slow_grip) and the nose is
# helped round (drift_kick_yaw), so a 25-40 km/h handbrake turn slides too.
# Other peers see smoke and hear the squeal from the pose stream (_tick_skid).

## 0..1: how far this car's drift grips apply ([member drift_looseness], or
## by class: vans, AWD and heavy cars 0.65, the rest 1).
func drift_looseness_now() -> float:
	if drift_looseness >= 0.0:
		return drift_looseness
	if all_wheel_drive or mass >= 1300.0 or is_van():
		return 0.65
	return 1.0


## The grip every healthy tyre starts with.
func base_wheel_grip() -> float:
	return maxf(wheel_grip, 8.0)


## Speed (m/s) a handbrake slide needs to start.
func drift_entry_speed() -> float:
	return minf(drift_min_speed, _top_speed() * 0.6)


## Rear grip of a handbrake slide entered at [param speed] (m/s):
## [member drift_slow_grip] at the entry speed up to [member drift_handbrake_grip]
## at [constant DRIFT_FULL_GRIP_SPEED].
func drift_handbrake_grip_at(speed: float) -> float:
	var entry := drift_entry_speed()
	var t := clampf((speed - entry) / maxf(DRIFT_FULL_GRIP_SPEED - entry, 0.1), 0.0, 1.0)
	return lerpf(minf(drift_slow_grip, drift_handbrake_grip), drift_handbrake_grip, t)


## Rear grip now, as a share of [method base_wheel_grip] (1 = full).
func drift_grip_share() -> float:
	return _drift_grip


func _tick_drift(throttle: float, steer_input: float, braking: bool, delta: float) -> void:
	if net_driver == 0 or net_wrecked:
		_reset_drift()
		return
	var vel := linear_velocity
	vel.y = 0.0
	var speed := vel.length()
	var fwd := _world_forward()
	var along := vel.dot(fwd)
	_drift_angle = rear_slip_angle() if speed > 2.0 else 0.0
	var loose := drift_looseness_now()
	var sliding := absf(_drift_angle) >= deg_to_rad(DRIFT_HOLD_ANGLE)
	if not braking or along <= 0.0 or loose <= 0.0 or drive_traction() <= 0.0:
		_drift_handbrake = false
	elif _drift_handbrake:
		_drift_handbrake = speed >= drift_entry_speed() * DRIFT_EXIT_SHARE
	elif speed >= drift_entry_speed() and (absf(steer_input) >= DRIFT_STEER_IN or sliding):
		_drift_handbrake = true
		_drift_entry = speed
	# A handbrake slide can be carried on the gas until the car straightens.
	if _drift_handbrake:
		_drift_carry = true
	elif not sliding or along <= 2.0:
		_drift_carry = false
	var base := base_wheel_grip()
	var grip := base
	if _drift_handbrake:
		grip = drift_handbrake_grip_at(_drift_entry)
	elif _drift_carry and throttle > 0.3:
		grip = drift_hold_grip
	elif throttle > 0.9 and absf(steer_input) > 0.85 and along > _top_speed() * DRIFT_POWER_SPEED:
		grip = drift_power_grip
	# Geometric: grip only starts to let go below a third of the base, so a
	# straight lerp would leave a half-loose car fully gripped.
	var target := pow(clampf(grip, 0.05, base) / base, loose)
	# The rear bites back as the slide nears drift_max_angle: no spin-outs.
	var max_angle := deg_to_rad(maxf(drift_max_angle, 15.0))
	target = lerpf(target, 1.0, clampf((absf(_drift_angle) - max_angle * 0.5) / (max_angle * 0.5), 0.0, 1.0))
	var seconds := DRIFT_DROP_SECONDS if target < _drift_grip else maxf(drift_recover_seconds, 0.05)
	_drift_grip = move_toward(_drift_grip, target, delta / seconds)
	# Steering help toward the travel while the rear is loose (+ angle = the
	# travel is left of the nose = steer left).
	# The player boost can turn past the AI lock at low speed; the help never
	# pulls the wheels back from there.
	var full_lock := maxf(deg_to_rad(steer_degrees) * mod_steer, absf(_steer))
	var help := _drift_angle * drift_steer_assist * clampf((1.0 - _drift_grip) * 2.5, 0.0, 1.0)
	help = clampf(_steer + help, -full_lock, full_lock) - _steer
	_drift_steer = move_toward(_drift_steer, help, steer_speed * 2.0 * delta)
	_apply_rear_grip()
	if _drift_handbrake and absf(steer_input) >= DRIFT_STEER_IN:
		_kick_yaw(signf(steer_input), _drift_entry, max_angle, loose, delta)
	# Only in a drift: a crash spin keeps its physics.
	if _drift_grip < 0.999 or _drift_carry:
		_tame_spin(max_angle, delta)


## City-speed handbrake turn: spins the nose toward [param side] (+1 = left)
## up to [member drift_kick_yaw] (more for a faster entry [param speed]; none
## from [constant DRIFT_FULL_GRIP_SPEED] up), and only until the slide is half
## way to [member drift_max_angle] (from there the rear bites back as usual).
## Full strength or nothing: a weak push turns the car before the rear lets
## go, so the plain slide never snaps.
func _kick_yaw(side: float, speed: float, max_angle: float, loose: float, delta: float) -> void:
	if loose < 0.9 or speed >= DRIFT_FULL_GRIP_SPEED or absf(_drift_angle) >= max_angle * 0.5:
		return
	var want := minf(drift_kick_yaw * maxf(speed / DRIFT_KICK_SPEED, 1.0), maxf(drift_max_yaw, 0.5))
	if want <= 0.0:
		return
	var yaw := angular_velocity.y * side
	if yaw < want:
		angular_velocity.y = side * minf(yaw + DRIFT_KICK_ACCEL * delta, want)


## Slide spin guard: yaw over [member drift_max_yaw] is damped, and so is yaw
## that still opens a slide past half of drift_max_angle (the nose turning
## away from the travel), so a held slide stays catchable.
func _tame_spin(max_angle: float, delta: float) -> void:
	var yaw := angular_velocity.y
	var cap := maxf(drift_max_yaw, 0.5)
	# + yaw turns the nose left; a slide opens when the travel is the other
	# side of the nose (angle < 0 while yaw > 0, and the mirror).
	if yaw * _drift_angle < 0.0:
		var over := clampf((absf(_drift_angle) - max_angle * 0.5) / (max_angle * 0.5), 0.0, 1.0)
		cap = lerpf(cap, cap * 0.35, over)
	if absf(yaw) <= cap:
		return
	var keep := signf(yaw) * cap
	angular_velocity.y = keep + (yaw - keep) * exp(-10.0 * delta)


## Signed slide angle (rad) of the rear axle's travel against the nose:
## + = it moves left of the nose. Measured at the rear axle, so an ordinary
## grippy corner reads about 0 (its centre of mass does slide inward).
func rear_slip_angle() -> float:
	var fwd := _world_forward()
	var v := rear_axle_velocity()
	return atan2(v.dot(Vector3.UP.cross(fwd)), absf(v.dot(fwd)))


## World velocity of the rear axle's middle (the body's, plus its spin).
func rear_axle_velocity() -> Vector3:
	var arm := global_basis * (_rear_axle_local() - center_of_mass)
	var v := linear_velocity + angular_velocity.cross(arm)
	v.y = 0.0
	return v


## Handbrake slide: rears at the full handbrake, fronts at a small share.
func _brake_rear_mostly() -> void:
	var front := handbrake_force * lerpf(1.0, drift_front_brake, drift_looseness_now())
	for row: Dictionary in _wheels:
		var node := row.get("node") as VehicleWheel3D
		if node != null and is_instance_valid(node):
			node.brake = front if bool(row.get("steer", false)) else handbrake_force


## Writes [member _drift_grip] to the rear tyres when it changed. Flat or
## wrecked tyres (row "flat") keep their own grip.
func _apply_rear_grip() -> void:
	# Skip tiny steps, but always land on full grip exactly: a recovery that
	# stopped 0.0005 short left the rear at 10.49 instead of 10.5 for good.
	if absf(_drift_grip - _drift_grip_shown) < 0.0005 and (_drift_grip < 1.0 or _drift_grip_shown == 1.0):
		return
	_drift_grip_shown = _drift_grip
	var grip := base_wheel_grip() * _drift_grip
	for row: Dictionary in _wheels:
		if bool(row.get("steer", false)) or bool(row.get("flat", false)):
			continue
		var node := row.get("node") as VehicleWheel3D
		if node != null and is_instance_valid(node):
			node.wheel_friction_slip = grip


## Back to full grip at once (driver left, AI took over, new owner, wreck).
func _reset_drift() -> void:
	_drift_handbrake = false
	_drift_carry = false
	_drift_steer = 0.0
	_drift_angle = 0.0
	_drift_grip = 1.0
	_apply_rear_grip()


## Every peer: rear-axle sideways slip -> [member _skid] (0..1), squeal. The
## authority reads the body's velocity; other peers the drawn pose (the pose
## stream is all they have), so smoke and squeal match without new sync.
func _tick_skid(delta: float, from_pose: bool) -> void:
	if net_driver == 0 or net_wrecked or not _mesh_shown or _wheels.is_empty():
		if _skid > 0.0 or (_squeal != null and _squeal.playing):
			_skid = 0.0
			_refresh_squeal(1.0)
		_skid_prev = Vector3.INF
		return
	var axle := _rear_axle_local()
	var left := Vector3.UP.cross(_world_forward())
	var side := 0.0
	if from_pose:
		var at := global_transform * axle
		if _skid_prev != Vector3.INF and delta > 0.0001:
			side = absf(((at - _skid_prev) / delta).dot(left))
			if side > 40.0:
				side = 0.0
		_skid_prev = at
	elif _any_wheel_down():
		side = absf(rear_axle_velocity().dot(left))
	var want := clampf((side - SKID_START) / (SKID_FULL - SKID_START), 0.0, 1.0)
	_skid = move_toward(_skid, want, delta * 6.0)
	_refresh_squeal(delta)


func _rear_axle_local() -> Vector3:
	if _rear_axle != Vector3.INF:
		return _rear_axle
	var sum := Vector3.ZERO
	var count := 0
	for row: Dictionary in _wheels:
		if not bool(row.get("steer", false)):
			sum += row.get("hub", Vector3.ZERO) as Vector3
			count += 1
	_rear_axle = sum / float(count) if count > 0 else Vector3.ZERO
	return _rear_axle


## Tyre squeal loop on the car, loud with [member _skid]; made on first use.
func _refresh_squeal(delta: float) -> void:
	if _skid <= SKID_QUIET:
		if _squeal != null and _squeal.playing:
			_squeal.volume_db = move_toward(_squeal.volume_db, -40.0, 90.0 * delta)
			if _squeal.volume_db <= -38.0:
				_squeal.stop()
		return
	if _squeal == null:
		var stream := Sfx.stream(&"car_tyre_squeal")
		if stream == null:
			return
		_squeal = AudioStreamPlayer3D.new()
		_squeal.name = "TyreSqueal"
		_squeal.bus = &"Sfx"
		_squeal.stream = stream
		_squeal.unit_size = 8.0
		_squeal.max_distance = 45.0
		_squeal.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(_squeal)
		_squeal.position = _rear_axle_local()
	var target_db := lerpf(-24.0, -6.0, _skid)
	_squeal.pitch_scale = lerpf(0.9, 1.08, _skid)
	if not _squeal.playing:
		_squeal.volume_db = target_db - 6.0
		_squeal.play()
	else:
		_squeal.volume_db = move_toward(_squeal.volume_db, target_db, 60.0 * delta)


func _drive_axis() -> Vector3:
	return _world_forward()


func _top_speed() -> float:
	if max_speed > 90.0:
		return max_speed / 3.6 * mod_top_speed
	return maxf(max_speed, 4.0) * mod_top_speed


func _reverse_limit() -> float:
	if reverse_speed > 90.0:
		return reverse_speed / 3.6
	return maxf(reverse_speed, 3.0)


func _accel_rate(reverse: bool) -> float:
	var power := reverse_power if reverse else engine_power
	# Scene "horsepower" is not Newtons. Jolt also under-delivers engine_force
	# through VehicleWheel3D, so this maps 800–1200 into street-car punch.
	return clampf((power / maxf(mass, 1.0)) * 8.0, 8.0, 34.0) * (1.0 if reverse else mod_accel)


func _idle_drive(delta: float) -> void:
	_steer = move_toward(_steer, 0.0, steer_speed * delta)
	steering = _steer * _force_sign
	engine_force = 0.0
	# A wreck has no wheels left to roll on: it scrapes to a stop.
	brake = brake_force * (3.0 if net_wrecked else 0.35)
	net_braking = false
	_speed = _planar_speed()


func _follow_network(delta: float) -> void:
	var weight := 1.0 - exp(-12.0 * delta)
	var target := Vector3(net_pitch, net_yaw, net_roll)
	var now := global_rotation
	var turn := absf(angle_difference(now.x, target.x)) \
		+ absf(angle_difference(now.y, target.y)) \
		+ absf(angle_difference(now.z, target.z))
	# Parked cars sit on their target; skip the body transform writes.
	if global_position.distance_squared_to(net_position) > 0.000001 or turn > 0.0001:
		global_position = global_position.lerp(net_position, weight)
		rotation = Vector3(
			lerp_angle(now.x, target.x, weight),
			lerp_angle(now.y, target.y, weight),
			lerp_angle(now.z, target.z, weight))
	_speed = lerpf(_speed, net_speed, weight)
	_steer = lerp_angle(_steer, net_steer, weight)
	_refresh_brake_smoke()
	_tick_wheel_fx(delta)


func _publish_pose() -> void:
	net_position = global_position
	var euler := global_rotation
	net_pitch = euler.x
	net_yaw = euler.y
	net_roll = euler.z
	net_stamp = Engine.get_physics_frames()
	_speed = _planar_speed()
	net_speed = _speed
	net_steer = _steer + _drift_steer


# --------------------------------------------------------------------------
# Remote driven car: snapshot interpolation
# --------------------------------------------------------------------------
# The driver's pose reaches every other peer at the Sync rate (20 Hz, through
# the server for a client driver), late or bunched. Lerping at the newest
# packet in the physics tick made passengers and onlookers see a sawtooth
# (fast right after each packet, slow before the next) and 60 Hz steps at
# higher frame rates. Here each pose carries the driver's physics frame, a
# PoseSnapshots buffer plays them back a little behind, and the body, its
# chase camera follow, wheels and stowed props move together once per
# rendered frame. Traffic and parked cars keep the physics lerp.

## Peers that do not own a car someone is driving use the buffer.
func _wants_snapshots() -> bool:
	return net_driver != 0 and multiplayer.multiplayer_peer != null \
		and not is_multiplayer_authority()


## True while this car's pose comes from the snapshot buffer (another peer
## drives it). Brings the pose up to this frame first.
func remote_smoothed() -> bool:
	if _snapshots == null or _snapshots.is_empty():
		return false
	_refresh_remote_pose()
	return true


## Sync callback: one more pose from the driver.
func _on_pose_synced() -> void:
	if _drop_stale_pose():
		return
	if _dormant:
		# A parked car here has no tick: a pose that moved wakes it now.
		_recheck_dormant()
	if not _wants_snapshots():
		return
	VehicleDents.pose_synced(self)
	if _snapshots == null:
		_snapshots = PoseSnapshots.new()
		# Fade in from wherever the physics lerp left the body.
		_snapshots.start_from(PhysicsUtil.drawn_transform(self))
		PhysicsUtil.set_render_driven(self, true)
		set_process(true)
	var pose := Transform3D(Basis.from_euler(Vector3(net_pitch, net_yaw, net_roll)), net_position)
	_snapshots.push(float(net_stamp) / float(Engine.physics_ticks_per_second), pose, _clock_now())


func _stop_snapshots() -> void:
	if _snapshots != null:
		PhysicsUtil.set_render_driven(self, false)
		# Interpolated again: VehicleBody3D just took the wheels back.
		_refresh_wheel_owner()
	_snapshots = null
	_remote_pose_frame = -1
	_skid_prev = Vector3.INF
	set_process(false)


static func _clock_now() -> float:
	return float(Time.get_ticks_usec()) * 0.000001


func _process(_delta: float) -> void:
	if Engine.is_editor_hint():
		return
	_refresh_remote_pose()


## Once per rendered frame: put the body on the buffered pose, then what rides
## with it (chase camera follow, wheels, brake smoke, stowed props). Readers of
## this frame's pose (passenger camera, name tags) call it first, so it does
## not matter whether they or this car process first. Physics-tick callers
## get the last frame's pose.
func _refresh_remote_pose() -> void:
	if _snapshots == null or _snapshots.is_empty() or Engine.is_in_physics_frame():
		return
	var frame := Engine.get_process_frames()
	if frame == _remote_pose_frame:
		return
	_remote_pose_frame = frame
	var delta := get_process_delta_time()
	global_transform = _snapshots.sample(_clock_now(), delta)
	var weight := 1.0 - exp(-12.0 * delta)
	_speed = lerpf(_speed, net_speed, weight)
	_steer = lerp_angle(_steer, net_steer, weight)
	_tick_chase_follow(delta)
	_tick_skid(delta, true)
	_refresh_brake_smoke()
	_tick_wheel_fx(delta)
	for volume: StorageVolume in _stow_volumes:
		volume.pin_held()


## Parked and far-away cars stream their pose slowly; anything moving or
## driven goes back to full rate on the same frame.
func _tune_sync_rate(delta: float) -> void:
	if _pose_sync == null:
		_pose_sync = get_node_or_null(^"Sync") as MultiplayerSynchronizer
		if _pose_sync == null:
			return
	var moving := is_occupied() or _planar_speed() > 0.08 \
		or angular_velocity.length_squared() > 0.01
	_rest_time = 0.0 if moving else _rest_time + delta
	var want := SYNC_MOVING
	if _traffic_culled and not is_occupied():
		want = SYNC_CULLED
	elif _rest_time > 0.75:
		want = SYNC_REST
	if _pose_sync.replication_interval != want:
		_pose_sync.replication_interval = want


func _planar_speed() -> float:
	return Vector3(linear_velocity.x, 0.0, linear_velocity.z).length()


func _world_forward() -> Vector3:
	var heading := (global_basis * _forward).slide(Vector3.UP)
	if heading.length_squared() < 0.0001:
		return -global_basis.z * _force_sign
	return heading.normalized()


func _face_along(dir: Vector3) -> void:
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		return
	dir = dir.normalized()
	var heading := _world_forward()
	heading.y = 0.0
	if heading.length_squared() < 0.0001:
		return
	heading = heading.normalized()
	var err := atan2(heading.cross(dir).y, heading.dot(dir))
	if absf(err) < 0.01:
		return
	rotation.y += err
	net_yaw = rotation.y
	if absf(err) > 0.5:
		# Turned onto a road at spawn: no swing round from the old heading.
		reset_physics_interpolation()


func _sync_simulation() -> void:
	_simulating = is_multiplayer_authority()
	freeze = not _simulating
	if _simulating:
		freeze_mode = RigidBody3D.FREEZE_MODE_STATIC


func _wake() -> void:
	# Back to the full tick at once (a parked car just bound to a road, hit, entered).
	_leave_dormant()
	_dormant_wait = DORMANT_CHECK
	if not is_multiplayer_authority():
		return
	# Traffic calls this every tick: only touch the body when it changes.
	if freeze:
		freeze = false
	if sleeping:
		sleeping = false


## AI-driven cars brake to a halt in queues and at route ends; if Jolt
## deactivates them there they never pull away again.
func _sync_sleep_policy() -> void:
	var ai_driving := net_driver == 0 and (_is_traffic() or _park_mode != &"" \
		or (_wanted_chase and not _wanted_deployed))
	var allow := not ai_driving
	if can_sleep == allow:
		return
	can_sleep = allow
	if ai_driving:
		_wake()


func _try_sleep() -> void:
	if not is_multiplayer_authority() or is_occupied() or _is_traffic():
		return
	if _park_mode != &"":
		return
	if _wanted_chase and not _wanted_deployed:
		return
	if _planar_speed() > sleep_speed:
		return
	if angular_velocity.length() > 0.2:
		return
	# A car still dropping onto its tyres has no planar speed yet; asleep now
	# it would hang in the air. One on its roof may sleep after a while.
	if absf(linear_velocity.y) > sleep_speed or not _any_wheel_down():
		var now := Time.get_ticks_msec()
		if _airborne_since_msec == 0:
			_airborne_since_msec = now
		if now - _airborne_since_msec < AIRBORNE_SLEEP_MSEC:
			return
	else:
		_airborne_since_msec = 0
	engine_force = 0.0
	brake = brake_force
	sleeping = true


func _settle_parked() -> void:
	if not is_inside_tree() or not is_multiplayer_authority() or _is_traffic():
		return
	_wake()
	await get_tree().create_timer(0.7).timeout
	if is_instance_valid(self) and net_driver == 0 and not _is_traffic():
		_try_sleep()


# --------------------------------------------------------------------------
# MAVS traffic
# --------------------------------------------------------------------------

func begin_wanted_chase(player: Player) -> void:
	if player == null or is_wrecked():
		return
	_chase_unit = true
	_wanted_chase = true
	_wanted_target = player
	_wanted_deployed = false
	_wanted_stuck = 0.0
	_wanted_abandon = 0.0
	_wanted_path = PackedVector3Array()
	_wanted_i = 0
	_wanted_refresh = 0.0
	_wanted_kerb_wait = 0.0
	_wanted_flipped = 0.0
	traffic_claimed = true
	_traffic = false
	_mark_police_owned()
	_clear_unstuck()
	_set_headlights(true)
	_set_siren(true)
	_refresh_wanted_path(_wanted_point())
	if _wanted_path.size() > 0:
		_face_along(_wanted_path[0] - global_position)
	_wake()


## Server: a car the police brought (a chase unit, a patrol cruiser that broke
## off for a chase) is not the household's: it never saves. A player taking
## it makes it a stolen car that saves ([method _server_enter]).
func _mark_police_owned() -> void:
	set_meta(&"police_owned", true)
	set_meta(&"quest_no_save", true)


func _wanted_chase_ai(delta: float) -> void:
	if _wanted_target == null or not is_instance_valid(_wanted_target) \
			or _wanted_target.is_dead():
		_apply_throttle(0.0, true)
		return
	_wake()
	var dest := _wanted_point()
	var to_player := dest - global_position
	to_player.y = 0.0
	var dist := to_player.length()
	if _wanted_deployed:
		_apply_throttle(0.0, true)
		return
	# The slow questions (is the suspect still wanted, is the way to them
	# drivable, how far the officers walk: group scans and long rays) are
	# asked every CHASE_POLL seconds, not every physics tick. With the probe
	# throttle below a cruiser went from 9-12 rays and 2-3 group scans a tick
	# to about 2 rays a tick.
	_chase_poll_left -= delta
	if _chase_poll_left <= 0.0:
		_chase_poll_left = CHASE_POLL
		_chase_still_wanted = _chase_target_wanted()
		_chase_open = _chase_still_wanted and _wanted_drive_clear(dest)
		_chase_walk_limit = _wanted_walk_limit()
	var still_wanted := _chase_still_wanted
	if not still_wanted:
		_apply_throttle(0.0, true)
		return
	_wanted_abandon = 0.0
	_wanted_refresh -= delta
	if _wanted_refresh <= 0.0 or _wanted_path.is_empty() \
			or _wanted_goal.distance_to(dest) > 6.0:
		_refresh_wanted_path(dest)
	var speed_xz := _planar_speed()
	_speed = speed_xz
	# Waypoints are "reached" earlier at speed so a fast car cuts the corner
	# instead of circling back for a point it already overshot.
	var aim := _wanted_aim(maxf(3.4, speed_xz * 0.45))
	var open_to_player := _chase_open
	# The planner only appends the suspect when the last leg is drivable; a
	# route that ends short of them stops at the kerb and the officers walk.
	var last := _wanted_path[_wanted_path.size() - 1] if not _wanted_path.is_empty() else dest
	var ends_at_player := last.distance_to(dest) < 1.5
	var at_kerb := aim == Vector3.INF and not ends_at_player
	if aim == Vector3.INF:
		aim = dest
	var to_aim := aim - global_position
	to_aim.y = 0.0

	# --- get out -----------------------------------------------------------
	var walk_limit := _chase_walk_limit
	if open_to_player and dist <= 13.5 and speed_xz < 5.2:
		_wanted_deploy()
		return
	if at_kerb and speed_xz < 2.0:
		# The road ends here. Hold a moment in case the suspect is about to
		# come back within reach, then send the officers in on foot.
		_wanted_kerb_wait += delta
		if _wanted_kerb_wait > (0.5 if dist <= walk_limit else 3.0):
			_wanted_deploy()
			return
	else:
		_wanted_kerb_wait = 0.0
	if _wanted_stuck > 5.0 and speed_xz < 1.5 and dist <= walk_limit:
		# Wedged for good but within running distance: finish on foot.
		_wanted_deploy()
		return
	# On its roof or side it cannot drive (no push without grip, so the
	# unstuck reversing that used to rack up _wanted_stuck never starts): the
	# officers get out and go on foot from wherever it lies.
	if drive_traction() <= 0.0 and speed_xz < 1.5:
		_wanted_flipped += delta
		if _wanted_flipped >= WANTED_FLIPPED_DEPLOY:
			_wanted_deploy()
			return
	else:
		_wanted_flipped = 0.0

	# --- steer -------------------------------------------------------------
	var heading := _world_forward()
	var desired := heading
	if to_aim.length() > 0.35:
		desired = to_aim.normalized()
	var yaw_err := atan2(heading.cross(desired).y, heading.dot(desired))
	var steer_limit := deg_to_rad(steer_degrees)
	var want_steer := clampf(yaw_err, -steer_limit, steer_limit)
	_steer = move_toward(_steer, want_steer, steer_speed * 1.15 * delta)
	steering = _steer * _force_sign

	# --- back out of dead ends (same manoeuvre traffic uses) ---------------
	if _tick_unstuck(delta):
		_wanted_stuck += delta
		return
	# Look-ahead rays 20 times a second (traffic's own throttle), not every tick.
	_probe_left -= delta
	if _probe_left <= 0.0:
		_probe_left = 0.05
		_gap_ahead_cached = _traffic_look_ahead()
		_wall_gap_cached = _static_gap(true)
	var car_gap := _gap_ahead_cached
	_maybe_honk(delta, car_gap)
	var wall_gap := _wall_gap_cached
	var gap := minf(car_gap, wall_gap)
	# Pulling up at the kerb or beside the suspect is not being stuck.
	var want_forward := not at_kerb and to_aim.length() > 1.0 \
		and not (open_to_player and dist < 13.5)
	if want_forward:
		_note_stuck(delta, true, wall_gap, to_aim.length(), car_gap < 3.2)
	else:
		_stuck_accum = 0.0
	if _unstuck_mode != &"":
		_wanted_stuck += delta
		return
	if speed_xz < 1.1 and gap < 3.4:
		_wanted_stuck += delta
		if fmod(_wanted_stuck, 1.6) < delta:
			_refresh_wanted_path(dest)
	else:
		_wanted_stuck = maxf(_wanted_stuck - delta * 1.6, 0.0)

	# --- throttle ----------------------------------------------------------
	if at_kerb:
		_apply_throttle(-0.4 if speed_xz > 1.2 else 0.0, speed_xz <= 1.2)
		return
	if gap < 3.6:
		_apply_throttle(0.0, true)
		return
	var facing := heading.dot(desired)
	if facing < 0.12:
		_apply_throttle(0.18, false)
		return
	var pace := 0.78 if facing > 0.72 and gap > 7.0 else 0.44
	# Brake into sharp corners and for the last stretch before the kerb.
	if _wanted_turn_ahead() > 0.85 and speed_xz > 7.0:
		pace = minf(pace, 0.28)
	var remaining := _wanted_remaining(to_aim.length())
	if remaining < 12.0:
		pace = minf(pace, 0.35)
	if remaining < 6.0 and speed_xz > 4.5:
		_apply_throttle(-0.4, false)
		return
	if dist < 20.0 and open_to_player:
		pace = minf(pace, 0.36)
	if dist < 9.0 and open_to_player and speed_xz > 3.5:
		# Pull up, don't run the suspect over.
		_apply_throttle(-0.5, false)
		return
	_apply_throttle(pace, false)


## Server: a police car nobody uses for [constant EMPTY_CRUISER_SECONDS]
## despawns ([method _abandon_counts] says what counts). Runs from the
## physics tick and, for a dormant car, from its dormant timer.
func _tick_unoccupied_idle(delta: float) -> void:
	if _crew_leave_t >= 0.0 and _tick_crew_leave(delta):
		return
	_abandon_tick += delta
	if _abandon_tick < ABANDON_CHECK:
		return
	var step := _abandon_tick
	_abandon_tick = 0.0
	if not _abandon_counts():
		_idle_despawn = 0.0
		return
	_idle_despawn += step
	if _idle_despawn >= abandon_seconds():
		_despawn_abandoned()


## Seconds unused before this police car leaves: [constant UNTOUCHED_POLICE_SECONDS]
## while the police own it, [constant EMPTY_CRUISER_SECONDS] once stolen.
func abandon_seconds() -> float:
	return UNTOUCHED_POLICE_SECONDS if has_meta(&"police_owned") else EMPTY_CRUISER_SECONDS


## Server: someone touched this car (see [constant UNTOUCHED_POLICE_SECONDS]):
## the abandon clock starts over.
func note_touched() -> void:
	_idle_despawn = 0.0


## Driven by its officers in a chase right now (not parked with them out).
func cop_driven() -> bool:
	return _wanted_chase and not _wanted_deployed


## Police cars the police or a player left behind: chase units, patrol
## cruisers that broke off for a chase, cop cars players stole. Not ambient
## patrol traffic (the traffic director's), map-placed cars or wrecks.
func police_abandon_applies() -> bool:
	if not has_siren() or not NetUtil.is_server(self) or owner != null or net_wrecked or is_queued_for_deletion():
		return false
	return not is_ambient_traffic() and not _is_traffic()


## Unused right now: nobody aboard or picking its lock, not rolling, no alarm,
## no living officer of its crew (seated or out on foot: they come back to it).
## Still police-owned: not driving a chase and no living player within
## [constant TOUCH_RANGE]. Stolen: no player near enough to see it drawn, and
## not parked inside a household property (the crib or a bought building).
func _abandon_counts() -> bool:
	if not police_abandon_applies():
		return false
	if is_occupied() or _lockpick_peer != 0 or _planar_speed() > 0.45 or _alarm_left > 0.0:
		return false
	_prune_crew()
	for cop: PoliceNpc in _crew:
		if cop.health > 0.0 and cop.chase_car == self:
			return false
	if has_meta(&"police_owned"):
		if cop_driven() and is_instance_valid(_wanted_target) and _chase_target_wanted():
			return false
		return not _player_touching()
	if PlayerViews.nearest_distance(get_tree(), global_position) <= mesh_cull_range:
		return false
	return not parked_at_home()


## A living player stands within [constant TOUCH_RANGE] of the car.
func _player_touching() -> bool:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var gap := player.global_position - global_position
		gap.y = 0.0
		if gap.length_squared() <= TOUCH_RANGE * TOUCH_RANGE \
				and absf(player.global_position.y - global_position.y) < 3.0:
			return true
	return false


## Inside a building one of the household's properties holds (the crib, a
## bought building).
func parked_at_home() -> bool:
	if not is_inside_tree():
		return false
	var b := BuildingInterior.around(global_position + Vector3.UP * 0.5, get_tree())
	if b == null:
		return false
	for entry: Dictionary in RealEstate.owned_listings():
		if RealEstate.property_building(StringName(entry.get("id", &""))) == b:
			return true
	return false


## Server: the abandoned police car leaves. Anything stowed in the trunk
## spills where it stands first. Spawned cars leave through their spawner, so
## every peer drops them; the chase director's unit list follows tree_exited.
func _despawn_abandoned() -> void:
	for volume: StorageVolume in _stow_volumes:
		if is_instance_valid(volume):
			volume.spill_contents()
	_dump_crew_idle()
	queue_free()


## Server: the car went under in deep water ([WaterKillZone]); its riders
## already drowned (their death puts them out). A map-placed car is towed back
## to its spot in the map, lock, mods and trunk kept (the household's saved
## cars are map-placed; a wreck still goes). Any other car (traffic, police, a
## stolen spawned car) leaves through its spawner: officers on foot are let go
## to the chase director, seated ones go with it (_exit_tree), stowed pickups
## are freed and stowed clutter is let go into the water (which takes it).
## True when the car left the world.
func water_despawn() -> bool:
	if not NetUtil.is_server(self) or not is_inside_tree() or is_queued_for_deletion():
		return false
	for id in net_occupants.duplicate():
		var rider := NetUtil.player_for_peer(int(id))
		if rider != null:
			_server_exit(rider)
		else:
			_remove_occupant(int(id))
	net_driver = 0
	cancel_lockpick()
	_wanted_chase = false
	_wanted_deployed = false
	_wanted_target = null
	_alarm_left = 0.0
	_idle_despawn = 0.0
	if owner != null and not net_wrecked:
		var yaw := _home_xform.basis.get_euler().y
		park_on_ground(_home_xform.origin, yaw)
		if last_driver_peer > 0:
			_tell_driver(last_driver_peer, "Car towed back", UIManager.ToastKind.INFO)
		return false
	_prune_crew()
	for cop: PoliceNpc in _crew:
		if cop.health > 0.0 and not cop._seated:
			cop.chase_car = null
			cop._boarding = false
			_adopt_stray(cop)
	for volume: StorageVolume in _stow_volumes:
		if is_instance_valid(volume):
			volume.clear_stowed()
	if owner != null and multiplayer.multiplayer_peer != null:
		_rpc_free_wreck.rpc()
	queue_free()
	return true


func _refresh_wanted_path(dest: Vector3) -> void:
	_wanted_goal = dest
	_wanted_i = 0
	_wanted_refresh = 0.7
	_wanted_path = PackedVector3Array()
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		if node.has_method("plan_drive"):
			_wanted_path = node.call("plan_drive", global_position, dest, _wanted_target_driving())
			break
	# A replan mid-block starts at the road node nearest the car, which may be
	# just behind it. Skip those so the car does not swing round for a point
	# it already passed.
	var heading := _world_forward()
	while _wanted_i < _wanted_path.size() - 1:
		var to_wp := _wanted_path[_wanted_i] - global_position
		to_wp.y = 0.0
		if to_wp.length() < 8.0 and to_wp.dot(heading) < 0.0:
			_wanted_i += 1
		else:
			break


## The suspect is in a car doing over [constant WANTED_WHEELS_SPEED]: the
## planner skips the foot-path ranking of its exit ([method PoliceChaseDirector.plan_drive]).
const WANTED_WHEELS_SPEED := 6.0

func _wanted_target_driving() -> bool:
	if _wanted_target == null or not is_instance_valid(_wanted_target):
		return false
	var ride := _wanted_target.occupied_vehicle()
	return ride != null and ride._planar_speed() > WANTED_WHEELS_SPEED


## Next waypoint to steer for, or [constant Vector3.INF] once the route is done.
func _wanted_aim(reach: float) -> Vector3:
	while _wanted_i < _wanted_path.size():
		var wp := _wanted_path[_wanted_i]
		wp.y = global_position.y
		if global_position.distance_to(wp) <= reach:
			_wanted_i += 1
			continue
		return wp
	return Vector3.INF


## Bend between the leg we are on and the one after it, in radians.
func _wanted_turn_ahead() -> float:
	if _wanted_i + 1 >= _wanted_path.size():
		return 0.0
	var a := _wanted_path[_wanted_i] - global_position
	var b := _wanted_path[_wanted_i + 1] - _wanted_path[_wanted_i]
	a.y = 0.0
	b.y = 0.0
	if a.length_squared() < 0.01 or b.length_squared() < 0.01:
		return 0.0
	return a.angle_to(b)


## Road distance left to the end of the route.
func _wanted_remaining(first_leg: float) -> float:
	var total := first_leg
	for i in range(_wanted_i + 1, _wanted_path.size()):
		var seg := _wanted_path[i] - _wanted_path[i - 1]
		seg.y = 0.0
		total += seg.length()
	return total


func _wanted_walk_limit() -> float:
	if is_inside_tree():
		for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
			var limit: Variant = node.get("deploy_walk")
			if limit != null:
				return float(limit)
	return 30.0


func _wanted_drive_clear(dest: Vector3) -> bool:
	if not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		if node.has_method("drivable_to"):
			return bool(node.call("drivable_to", global_position, dest))
	return false


## Where a WANTED chase drives: the suspect, the spot the police search while
## he is holed up indoors, or the front door of an alarmed heist site he is in
## ([method PoliceChaseDirector.unit_point]).
func _wanted_point() -> Vector3:
	if _wanted_target == null or not is_instance_valid(_wanted_target):
		return global_position
	if is_inside_tree():
		var chase := get_tree().get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector
		if chase != null:
			return chase.unit_point(_wanted_target)
	return _wanted_target.global_position


func _chase_target_wanted() -> bool:
	if _wanted_target == null:
		return false
	if not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		if node.has_method("is_player_wanted") and bool(node.call("is_player_wanted", _wanted_target)):
			return true
	return false


## Server: [param player]'s WANTED is gone ([method PoliceChaseDirector.stand_down_on]).
## A chase on them ends: a car its officers still drive goes back on patrol;
## one still driving in with nobody aboard yet stops, kills the siren and
## leaves on the untouched clock. A car whose officers are out keeps its doors
## open for them; they board ([method cop_boarded]) and drive it off.
func stand_down_chase(player: Player) -> void:
	if not _wanted_chase or player == null or _wanted_target != player:
		return
	if not _wanted_deployed and _all_living_seated():
		_start_crew_patrol()
		return
	_wanted_target = null
	if not _wanted_deployed:
		# Nobody aboard drives the chase on: the car is a plain police-owned
		# car (locked, leaves on the untouched clock, a pick takes it). Before,
		# it kept "driving the chase" with nobody in it: it refused every
		# picked entry ([method _server_enter]), never slept and counted two
		# officers on the job cap.
		_wanted_chase = false
		_set_siren(false)


func _wanted_deploy() -> void:
	if _wanted_deployed:
		return
	_wanted_deployed = true
	_wanted_stuck = 0.0
	_wanted_abandon = 0.0
	_left_by_crew()
	_apply_throttle(0.0, true)
	linear_velocity = linear_velocity * 0.35
	_set_panel_target(&"Door_FL", 1.0)
	_set_panel_target(&"Door_FR", 1.0)
	var tree := get_tree()
	if tree != null:
		tree.create_timer(0.4).timeout.connect(_spawn_chase_cops)


func _spawn_chase_cops() -> void:
	if not is_inside_tree() or _wanted_target == null \
			or not is_instance_valid(_wanted_target) or _wanted_target.is_dead():
		return
	var left_car := false
	for door: StringName in [&"Door_FL", &"Door_FR"]:
		# One character built per frame: both officers in one frame was a
		# 20-28 ms frame every time a cruiser pulled up.
		if left_car:
			await get_tree().physics_frame
			if not is_inside_tree() or _wanted_target == null 					or not is_instance_valid(_wanted_target) or _wanted_target.is_dead():
				break
		var at := _chase_exit(door)
		var cop := WorldRuntime.spawn_npc(&"base_cop", at, 2.0) as PoliceNpc
		if cop == null:
			continue
		left_car = true
		_attach_cop(cop, door)
		cop.join_chase(_wanted_target)
	if left_car:
		_broadcast_sfx(&"car_door_close", -5.0, 30.0)


## Where an officer out of [param door_id] stands:
## checked like a player's exit ([method pick_exit]: no wall between the seat
## and the spot, ground under it, in the same building as the car or outside
## like it), so a car parked against a building never drops one through the
## wall into it. Before, a cruiser sent to a holed-up suspect's search spot
## stopped against the hideout and put an officer inside, next to him.
## A door whose own side is blocked lets its officer out the far door a step
## behind the one already there. Nothing passes: the old unchecked door spot.
func _chase_exit(door_id: StringName) -> Vector3:
	var pick := pick_exit(null, door_id)
	if bool(pick["ok"]):
		var spot: Vector3 = pick["pos"]
		if StringName(pick["kind"]) == &"other":
			var back := spot - _world_forward() * CREW_EXIT_STEP
			var space := get_world_3d().direct_space_state
			var across := PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 1.0, back + Vector3.UP * 1.0,
					EXIT_MASK, [get_rid()])
			var down := PhysicsRayQueryParameters3D.create(back + Vector3.UP * 0.5, back + Vector3.DOWN * 0.6,
					EXIT_MASK, [get_rid()])
			if space.intersect_ray(across).is_empty() and not space.intersect_ray(down).is_empty():
				spot = back
		return spot
	var at := exit_position(door_id)
	if door_id == &"Door_FR" and at.distance_to(exit_position(&"Door_FL")) < 0.6:
		at = global_position + global_basis.x * 2.15
	elif door_id == &"Door_FL" and _panels.get(door_id) == null:
		at = global_position - global_basis.x * 2.15
	at.y = global_position.y
	return at


func _attach_cop(cop: PoliceNpc, door: StringName) -> void:
	if cop == null:
		return
	cop.chase_car = self
	cop.chase_door = door
	if not _crew.has(cop):
		_crew.append(cop)
		cop.tree_exited.connect(_on_crew_exited.bind(cop), CONNECT_ONE_SHOT)


func _on_crew_exited(cop: PoliceNpc) -> void:
	_crew.erase(cop)


func _prune_crew() -> void:
	var keep: Array[PoliceNpc] = []
	for cop: PoliceNpc in _crew:
		if cop != null and is_instance_valid(cop):
			keep.append(cop)
	_crew = keep


func staff_patrol_cruiser() -> void:
	if not NetUtil.is_server(self) or not has_siren() or _chase_unit or _ever_occupied:
		return
	if not _crew.is_empty() or is_occupied():
		return
	for door: StringName in [&"Door_FL", &"Door_FR"]:
		var at := global_position + Vector3.UP * 0.8
		var cop := WorldRuntime.spawn_npc(&"base_cop", at, 1.0) as PoliceNpc
		if cop == null:
			continue
		_attach_cop(cop, door)
		cop.seat_in_cruiser(self, door)


func cop_boarded(cop: PoliceNpc) -> void:
	if cop == null or not _crew.has(cop):
		_attach_cop(cop, cop.chase_door if cop != null else &"Door_FL")
	cop._set_seated(true)
	_awaiting_board = true
	if _all_living_seated():
		if has_meta(&"police_owned") and not _ever_occupied:
			_leave_with_crew()
		else:
			_start_crew_patrol()


func _all_living_seated() -> bool:
	_prune_crew()
	var living := 0
	for cop: PoliceNpc in _crew:
		if cop == null or cop.health <= 0.0:
			continue
		living += 1
		if not cop._seated:
			return false
	return living > 0


## [param drive]: back on the nearest traffic road; false shuts it up and
## leaves it standing ([method _leave_with_crew]).
func _start_crew_patrol(drive: bool = true) -> void:
	_awaiting_board = false
	_crew_leave_t = -1.0
	_wanted_chase = false
	_wanted_deployed = false
	_wanted_target = null
	# Its officers drive it again: locked.
	if has_siren():
		net_unlocked = false
		_close_storage_panels()
	_set_siren(false)
	_set_panel_target(&"Door_FL", 0.0)
	_set_panel_target(&"Door_FR", 0.0)
	if drive:
		_bind_nearest_traffic_path()


## Server: a police-owned car (a chase unit, a patrol cruiser that broke off
## for a chase) whose living officers are all back aboard leaves with them
## instead of driving off: backing out of a garage alley could wedge it for
## good (player report, 0.14.7). Doors shut, siren off, locked as on patrol;
## after [constant CREW_LEAVE_SECONDS] it despawns, crew and all, as soon as
## no player sees it ([method WorldEvents.unseen]), and at
## [constant CREW_LEAVE_MAX] s whatever happens. The car and its officers are
## spawner nodes, so every peer drops them; the chase director's unit list
## follows tree_exited and the heat is the director's, not the car's.
func _leave_with_crew() -> void:
	_start_crew_patrol(false)
	_crew_leave_t = 0.0
	_crew_leave_look = 0.0
	_wake()


## Server, from [method _tick_unoccupied_idle]: true while the car is leaving
## with its crew (the abandon clock waits). A player aboard, a chase again
## ([method break_patrol_for_chase]) or an officer back out ends the leave.
func _tick_crew_leave(delta: float) -> bool:
	if _wanted_chase or is_occupied() or _ever_occupied or not has_meta(&"police_owned") \
			or not _all_living_seated():
		_crew_leave_t = -1.0
		return false
	_crew_leave_t += delta
	if _crew_leave_t < CREW_LEAVE_SECONDS:
		return true
	if _crew_leave_t < CREW_LEAVE_MAX:
		_crew_leave_look -= delta
		if _crew_leave_look > 0.0:
			return true
		_crew_leave_look = CREW_LEAVE_LOOK
		if not WorldEvents.unseen(self, CREW_LEAVE_NEAR, CREW_LEAVE_FAR):
			return true
	_despawn_with_crew()
	return true


## Server: the car leaves with the officers seated in it ([method _exit_tree]
## frees them); anything stowed in the trunk spills where it stood.
func _despawn_with_crew() -> void:
	_crew_leave_t = -1.0
	for volume: StorageVolume in _stow_volumes:
		if is_instance_valid(volume):
			volume.spill_contents()
	queue_free()


## A police-owned car its officers got back into leaves with them
## ([method _leave_with_crew]): no sooner than this (s) after the last one
## boards, once no player is within [constant CREW_LEAVE_NEAR] m or sees it
## within [constant CREW_LEAVE_FAR] m (checked every [constant CREW_LEAVE_LOOK]
## s), and at [constant CREW_LEAVE_MAX] s even in plain view.
const CREW_LEAVE_SECONDS := 3.0
const CREW_LEAVE_MAX := 15.0
const CREW_LEAVE_NEAR := 12.0
const CREW_LEAVE_FAR := 60.0
const CREW_LEAVE_LOOK := 0.25
## Traffic stuck off its lane or tipped this long is put back on it, unseen.
const WEDGED_SECONDS := 10.0
const WEDGED_HIDE_RANGE := 30.0
## A chase car on its roof or side this long (s) lets its officers out.
const WANTED_FLIPPED_DEPLOY := 2.0
## Metres an officer out of the far door steps back from the first one there.
const CREW_EXIT_STEP := 1.1
## Metres added to a car-free (vehicle_count 0) chase Graph line when a car
## looks for the road to drive on: a populated loop nearby wins.
const _GRAPH_LINE_PENALTY := 60.0


func _bind_nearest_traffic_path() -> void:
	if not is_inside_tree():
		return
	var best: MavsTrafficPath = null
	var best_off := 0.0
	var best_d := INF
	for node: Node in get_tree().get_nodes_in_group(MavsTrafficPath.GROUP):
		var path := node as MavsTrafficPath
		if path == null or path.curve == null or path.length() < 4.0:
			continue
		# A traffic road wins over a car-free chase Graph line (a straight
		# stub that would wrap the car back to its start) unless it is far.
		var dist := path.distance_to(global_position) + _GRAPH_LINE_PENALTY * float(path.vehicle_count <= 0)
		if dist >= best_d:
			continue
		best_d = dist
		best = path
		best_off = path.curve.get_closest_offset(path.to_local(global_position))
	if best == null:
		return
	traffic_claimed = false
	bind_traffic_route(best, best_off, float(best.cull_range), float(best.cruise_speed))
	best.register_vehicle(self)


func _tick_crew_watch() -> void:
	if _crew.is_empty() or _ever_occupied or is_occupied():
		return
	if not is_inside_tree():
		return
	# A heist or mission: nobody is pulled in before the clock runs out, and
	# then only under the job cap ([method PoliceChaseDirector.may_pull_in]).
	var chase := get_tree().get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector
	if chase != null and not chase.may_pull_in():
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var wanted := false
		for dir: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
			if dir.has_method("is_player_wanted") and bool(dir.call("is_player_wanted", player)):
				wanted = true
				break
		if not wanted:
			continue
		var flat := player.global_position
		flat.y = global_position.y
		if global_position.distance_to(flat) <= 26.0:
			break_patrol_for_chase(player)
			return


func break_patrol_for_chase(player: Player) -> void:
	if player == null or player.is_dead() or _ever_occupied:
		return
	_claim_from_traffic()
	_mark_police_owned()
	_wanted_chase = true
	_wanted_target = player
	_wanted_deployed = true
	_awaiting_board = false
	_idle_despawn = 0.0
	_left_by_crew()
	_apply_throttle(0.0, true)
	linear_velocity *= 0.4
	_set_headlights(true)
	_set_siren(true)
	_set_panel_target(&"Door_FL", 1.0)
	_set_panel_target(&"Door_FR", 1.0)
	_wake()
	_dump_crew_to_doors(player)


func _dump_crew_to_doors(player: Player) -> void:
	_prune_crew()
	var left_car := false
	for cop: PoliceNpc in _crew:
		if cop == null or cop.health <= 0.0:
			continue
		if cop._seated:
			left_car = true
		var at := _chase_exit(cop.chase_door)
		cop._set_seated(false)
		cop.global_position = at
		# Hidden on the seat; shown at the door, not sliding out of the cabin.
		cop.reset_physics_interpolation()
		cop._boarding = false
		if player != null:
			cop.join_chase(player)
			# No room under a job's cap ([method PoliceChaseDirector.take_hunt_slot]):
			# he gets back in instead of standing by the open door.
			if not cop._aggro:
				cop._boarding = true
	if left_car:
		_broadcast_sfx(&"car_door_close", -5.0, 30.0)


func _dump_crew_idle() -> void:
	_prune_crew()
	var left_car := false
	for cop: PoliceNpc in _crew:
		if cop == null or cop.health <= 0.0:
			continue
		if cop._seated:
			left_car = true
		var at := _chase_exit(cop.chase_door)
		cop.chase_car = null
		cop._set_seated(false)
		cop._boarding = false
		cop.global_position = at
		cop.reset_physics_interpolation()
		cop._enter_idle()
		_adopt_stray(cop)
	_crew.clear()
	if left_car:
		_broadcast_sfx(&"car_door_close", -5.0, 30.0)


## Server: the officers got out and left a police car standing (a chase unit
## deployed, a patrol cruiser broke off): it is open, so a player can take it
## without a lockpick. Locked again once they drive it ([method _start_crew_patrol]).
func _left_by_crew() -> void:
	if has_siren() and NetUtil.is_server(self):
		net_unlocked = true


## Server: a player takes a chase car: one its officers left standing, or one
## still on its chase that they picked the lock of (it stood still at their
## hand; a chase car is locked like any police car and a pick always lets the
## picker in). Officers out stay on foot after whoever they were chasing (no
## teleport to the doors, no idling); the car is not theirs any more, and the
## chase director clears them once their hunt is over
## ([method PoliceChaseDirector.adopt_stray]).
func _release_chase_crew() -> void:
	_prune_crew()
	for cop: PoliceNpc in _crew:
		if cop.chase_car == self:
			cop.chase_car = null
			cop._boarding = false
		_adopt_stray(cop)
	_crew.clear()
	_wanted_chase = false
	_wanted_deployed = false
	_wanted_target = null


func _adopt_stray(cop: PoliceNpc) -> void:
	if cop == null or not is_inside_tree():
		return
	var chase := get_tree().get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector
	if chase != null:
		chase.adopt_stray(cop)


func is_ambient_traffic() -> bool:
	return not traffic_claimed and (_spawned_as_traffic or _traffic)


func is_traffic_busy() -> bool:
	return is_occupied() or _park_mode != &"" or _settled_park or _wanted_chase


func traffic_route_offset() -> float:
	if _mavs_target != null and is_instance_valid(_mavs_target):
		return _mavs_target.progress
	return 0.0


func bind_mavs_target(target: Node, cull_range: float = 55.0, speed: float = 18.0) -> void:
	_mavs_target = target as MTrafficTarget
	_cull_range = cull_range
	_cruise = speed if speed > 0.5 else 18.0
	_traffic = _mavs_target != null
	_spawned_as_traffic = true
	_clear_obstacle_push()
	if _mavs_target != null:
		_mavs_target.target_veh = self
		_mavs_target.active = true
		_mavs_target.speed = maxf(_cruise, 8.0)
		_mavs_target.max_distance = 6.0
		_prepare_traffic_sensors(_mavs_target)
		_set_headlights(true)
		_wake()
		add_to_group(&"Traffic")


func bind_traffic_route(route: Node, offset: float, cull_range: float = 40.0,
		speed: float = 8.0, _loop_path: bool = true, _ping: bool = true,
		_travel_dir: float = 1.0) -> void:
	var path := route as Path3D
	if path == null:
		return
	var target := TARGET_SCENE.instantiate() as MTrafficTarget
	path.add_child(target)
	target.progress = offset
	var debug_mesh := target.get_node_or_null(^"MeshInstance3D") as MeshInstance3D
	if debug_mesh != null:
		debug_mesh.visible = false
	bind_mavs_target(target, cull_range, speed)
	var road := route as MavsTrafficPath
	if road != null:
		_face_along(road.tangent_at(offset))
	else:
		_face_along(target.global_position - global_position)


func _restore_traffic_meta() -> void:
	if has_meta(&"ambient_traffic"):
		_spawned_as_traffic = true
	if not has_meta(&"traffic_route"):
		return
	call_deferred("_bind_traffic_from_meta")


func _bind_traffic_from_meta() -> void:
	# A client copy despawned in its spawn frame is out of the tree here.
	if not is_inside_tree() or not NetUtil.is_server(self):
		return
	var path := get_node_or_null(NodePath(str(get_meta(&"traffic_route"))))
	if path == null:
		return
	bind_traffic_route(path, float(get_meta(&"traffic_offset", 0.0)),
		float(get_meta(&"traffic_cull", 55.0)), float(get_meta(&"traffic_speed", 18.0)))


func _claim_from_traffic() -> void:
	if not _traffic and not _spawned_as_traffic:
		return
	traffic_claimed = true
	_traffic = false
	_cull_range = 0.0
	_release_park_spot()
	_park_mode = &""
	_settled_park = false
	if _mavs_target != null and is_instance_valid(_mavs_target):
		_mavs_target.queue_free()
	_mavs_target = null
	_show_body(true)
	remove_from_group(&"Traffic")
	# Every peer holds a taken car, from before its driver takes the pose stream.
	NetInterest.release(self)


func _is_traffic() -> bool:
	return _traffic and not traffic_claimed and _mavs_target != null and is_instance_valid(_mavs_target)


func _prepare_traffic_sensors(target: MTrafficTarget) -> void:
	if target == null:
		return
	for ray: RayCast3D in target.sensors:
		if ray == null:
			continue
		var side := ray.name.containsn("Left") or ray.name.containsn("Right")
		ray.enabled = not side
		ray.collision_mask = 128
		ray.collide_with_bodies = true
		ray.collide_with_areas = false
		ray.hit_from_inside = false
		ray.position.y = 0.55
		ray.target_position = Vector3(0.0, 0.0, -2.4)
		ray.add_exception(self)


func _traffic_ai(delta: float) -> void:
	var target := _mavs_target
	if target == null:
		_idle_drive(delta)
		return
	_wake()
	var speed_xz := _planar_speed()
	_speed = speed_xz
	var to_target := target.global_position + _push_offset() - global_position
	to_target.y = 0.0
	var heading := _world_forward()
	var desired := heading
	if to_target.length_squared() > 0.04:
		desired = to_target.normalized()
	var yaw_err := atan2(heading.cross(desired).y, heading.dot(desired))
	var steer_limit := deg_to_rad(steer_degrees)
	var want_steer := clampf(yaw_err, -steer_limit, steer_limit)
	_steer = move_toward(_steer, want_steer, steer_speed * delta)
	steering = _steer * _force_sign
	if _tick_wedged(delta, target, speed_xz, target.front_obstacle or _gap_ahead_cached < 3.2):
		return
	_maybe_branch_or_park(target)
	if _finish_dead_end(target):
		return
	if _tick_unstuck(delta):
		return
	_probe_left -= delta
	if _probe_left <= 0.0:
		_probe_left = 0.05
		_gap_ahead_cached = _traffic_look_ahead()
		_probe_wall_tick = (_probe_wall_tick + 1) % 3
		if _probe_wall_tick == 0:
			_wall_gap_cached = _static_gap(true)
	var gap_ahead := _gap_ahead_cached
	_maybe_honk(delta, gap_ahead)
	var blocked := target.front_obstacle or gap_ahead < 3.2
	# Blocked by a real obstacle for OBSTACLE_WAIT: back up and push through.
	if _tick_obstacle_push(delta, target, blocked, speed_xz):
		return
	var wall_gap := _wall_gap_cached
	var moving := target.active and target.progress_ratio < 0.999 and not blocked
	_note_stuck(delta, moving, wall_gap, to_target.length(), blocked)
	if _unstuck_mode != &"":
		return
	if moving:
		var follow := to_target.length()
		if follow < 2.2 or gap_ahead < 5.0:
			var slow := clampf((minf(follow, gap_ahead) - 3.2) / 3.0, 0.18, 0.5)
			if gap_ahead < 3.2:
				_apply_throttle(0.0, true)
			else:
				_apply_throttle(slow, false)
		else:
			var cruise := clampf(_cruise / maxf(_top_speed(), 0.01), 0.35, 0.85)
			_apply_throttle(cruise, false)
	else:
		_apply_throttle(0.0, true)
		net_braking = speed_xz > 1.2


## Server, ambient traffic: a car knocked off its lane or onto its side in a
## junction crash (no right-of-way between loops) that has not got going for
## [constant WEDGED_SECONDS] is put back upright on its lane at its MAVS
## target, but only while no player is within [constant WEDGED_HIDE_RANGE]
## to see it. True on the tick it moved.
func _tick_wedged(delta: float, target: MTrafficTarget, speed_xz: float, waiting: bool) -> bool:
	var off_lane := global_position.distance_to(target.global_position) > 4.0
	var tipped := global_basis.y.y < 0.6
	if (speed_xz > 1.5 and not tipped) or (waiting and not tipped) or not (off_lane or tipped):
		_wedged_time = 0.0
		return false
	_wedged_time += delta
	if _wedged_time < WEDGED_SECONDS or is_occupied():
		return false
	if PlayerViews.nearest_distance(get_tree(), global_position) < WEDGED_HIDE_RANGE:
		return false
	_wedged_time = 0.0
	var road := target.get_parent() as MavsTrafficPath
	var yaw := road.sample_yaw(target.progress) if road != null else rotation.y
	_clear_unstuck()
	relocate_to(target.global_position + Vector3.UP * 0.4, yaw)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	wedge_recoveries += 1
	return true


func _traffic_look_ahead() -> float:
	var space := get_world_3d().direct_space_state
	if space == null:
		return INF
	var heading := _world_forward()
	if heading.length_squared() < 0.0001:
		return INF
	var origin := global_position + Vector3.UP * 0.75
	var best := INF
	_look_ahead_body = null
	# Ambient traffic looks far enough to stop short of a person at speed.
	var person_lead := PERSON_LOOK_LEAD * _planar_speed() if _is_traffic() else -1.0
	var reach := maxf(7.0, 3.2 + person_lead + 1.0)
	var params := PhysicsRayQueryParameters3D.new()
	params.collision_mask = 2 | 4 | 128
	params.exclude = [get_rid()]
	params.collide_with_bodies = true
	params.collide_with_areas = false
	params.hit_from_inside = false
	for yaw: float in [0.0, 0.08, -0.08]:
		var dir := heading.rotated(Vector3.UP, yaw)
		params.from = origin
		params.to = origin + dir * reach
		var hit := space.intersect_ray(params)
		if hit.is_empty():
			continue
		var other := _vehicle_from(hit.get("collider"))
		if other == self:
			continue
		var dist := origin.distance_to(hit.position)
		if other == null and person_lead >= 0.0 and _is_person_body(hit.get("collider")):
			# A person in the lane is seen out to the ray's end, and counts
			# nearer the faster the car goes, so it stops short of them.
			dist = maxf(dist - person_lead, 0.0)
		elif other == null and dist > 2.2:
			continue
		if dist < best:
			best = dist
			_look_ahead_body = hit.get("collider")
	return best


func _static_gap(forward: bool) -> float:
	var space := get_world_3d().direct_space_state
	if space == null:
		return INF
	var heading := _world_forward()
	if heading.length_squared() < 0.0001:
		return INF
	if not forward:
		heading = -heading
	var origin := global_position + Vector3.UP * 0.55
	var best := INF
	var params := PhysicsRayQueryParameters3D.new()
	params.collision_mask = 1 | 16
	params.exclude = [get_rid()]
	params.collide_with_bodies = true
	params.collide_with_areas = false
	params.hit_from_inside = true
	for yaw: float in [0.0, 0.28, -0.28]:
		var dir := heading.rotated(Vector3.UP, yaw)
		params.from = origin
		params.to = origin + dir * 3.4
		var hit := space.intersect_ray(params)
		if hit.is_empty():
			continue
		if _vehicle_from(hit.get("collider")) != null:
			continue
		# The road rising ahead (a ramp up a street level) is not a wall.
		if (hit.normal as Vector3).y > 0.75:
			continue
		best = minf(best, origin.distance_to(hit.position))
	return best


func _note_stuck(delta: float, want_forward: bool, wall_gap: float, path_gap: float, waiting_on_car: bool) -> void:
	if _unstuck_mode != &"" or _unstuck_cool > 0.0:
		return
	# No grip (still falling from a spawn drop, mid-jump, on its roof): not
	# jammed. A chase car spawns ~0.4 m up; with no push in the air it touched
	# down slow, read as jammed for 0.4 s and backed up 2.4 m on landing.
	if drive_traction() <= 0.0:
		return
	var slow := _planar_speed() < 1.2
	var nosed := wall_gap < 1.85 and slow
	var jammed := want_forward and slow and path_gap > 3.2 and not waiting_on_car
	var rubbing := slow and want_forward and _has_front_static_contact()
	if nosed or jammed or rubbing:
		_stuck_accum += delta
	else:
		_stuck_accum = maxf(_stuck_accum - delta * 2.0, 0.0)
	if _stuck_accum >= 0.4:
		_begin_unstuck()


func _has_front_static_contact() -> bool:
	if not contact_monitor:
		return false
	var heading := _world_forward()
	for body: Node3D in get_colliding_bodies():
		if body == null or _vehicle_from(body) != null:
			continue
		if body is CharacterBody3D:
			continue
		var to := body.global_position - global_position
		to.y = 0.0
		if to.length_squared() < 0.0001:
			return true
		if heading.dot(to.normalized()) > 0.2:
			return true
	return false


func _begin_unstuck() -> void:
	_stuck_accum = 0.0
	_unstuck_tries = mini(_unstuck_tries + 1, 4)
	var rear := _static_gap(false)
	if rear < 1.15:
		_unstuck_cool = 0.35
		return
	_unstuck_mode = &"reverse"
	_unstuck_left = 0.55 + float(_unstuck_tries) * 0.22
	var limit := deg_to_rad(steer_degrees)
	_unstuck_steer = clampf(-_steer * 1.35, -limit, limit)
	if absf(_unstuck_steer) < 0.08:
		_unstuck_steer = limit * (1.0 if randf() > 0.5 else -1.0) * 0.55
	_steer = _unstuck_steer
	steering = _steer * _force_sign
	_apply_throttle(-0.72, false)


func _clear_unstuck() -> void:
	_clear_obstacle_push()
	_unstuck_mode = &""
	_unstuck_left = 0.0
	_unstuck_cool = 0.0
	_stuck_accum = 0.0
	_unstuck_tries = 0


func _tick_unstuck(delta: float) -> bool:
	if _unstuck_cool > 0.0:
		_unstuck_cool = maxf(_unstuck_cool - delta, 0.0)
	if _unstuck_mode == &"":
		if _planar_speed() > 2.4:
			_unstuck_tries = 0
		return false
	_unstuck_left -= delta
	if _unstuck_mode == &"reverse":
		_steer = move_toward(_steer, _unstuck_steer, steer_speed * delta)
		steering = _steer * _force_sign
		_apply_throttle(-0.72, false)
		if _unstuck_left <= 0.0 or _static_gap(false) < 1.1:
			_unstuck_mode = &"retry"
			_unstuck_left = 0.35
			_unstuck_cool = 0.2
		return true
	if _unstuck_left <= 0.0:
		_unstuck_mode = &""
		_stuck_accum = 0.0
	return false


# --------------------------------------------------------------------------
# Traffic held up by an obstacle: wait, then back up and push through
# --------------------------------------------------------------------------

## Ambient traffic held up by a real obstacle (a parked or player car, a
## wreck, a person standing in the lane; not a traffic queue, see
## [method _blocker_kind]) this long (s, without a break of
## [constant OBSTACLE_CLEAR]) stops waiting: the unstuck reverse, then a crawl
## forward that pushes cars and props aside ([method _tick_push]).
const OBSTACLE_WAIT := 8.0
const OBSTACLE_CLEAR := 0.5
## Over this (m/s) the car itself is not held up.
const OBSTACLE_SLOW := 1.2
## A blocking car faster than this (m/s) is driving, not an obstacle.
const OBSTACLE_MOVING := 1.0
## Each try crawls forward this long (s) at [constant PUSH_SPEED] (m/s),
## aimed [constant PUSH_OFFSET] m to the clearer side of the lane, keeping
## its route target [constant PUSH_LEAD] m ahead.
const PUSH_SECONDS := 4.0
const PUSH_SPEED := 2.4
const PUSH_OFFSET := 3.0
const PUSH_LEAD := 5.0
## Longest reverse (s) before a try; less when the room behind is short.
const PUSH_BACK_MAX := 0.7
## Tries before it gives up and waits as before; given up, it despawns once no
## player is within [constant WEDGED_HIDE_RANGE].
const PUSH_MAX_TRIES := 3
## A person (player / NPC) within this (m) of the nose stops the crawl dead:
## traffic only ever pushes cars and props.
const PUSH_PERSON_STOP := 1.6
const PUSH_PERSON_MASK := 2 | 4
## [method _traffic_look_ahead]: a person in the lane counts this many
## seconds of the car's speed nearer (it stops short of them, not on them).
const PERSON_LOOK_LEAD := 0.9
## A try is past its obstacle with nothing this near (m) in the look-ahead.
const PUSH_CLEAR_GAP := 6.0
## Past the obstacle once its middle is this far (m) behind the car's middle.
const PUSH_PAST_BEHIND := 2.5
## Side probes (m) that pick the way round.
const PUSH_SIDE_REACH := 5.0

var _block_wait := 0.0
var _block_clear := 0.0
## &"" waiting / driving, &"backing" (unstuck reverse), &"pushing", &"gave_up".
var _push_phase: StringName = &""
var _push_left := 0.0
var _push_tries := 0
## +1 round the left, -1 round the right, 0 straight on.
var _push_side := 0.0
## The lane's left (flat) when the try began: [member _push_side] offsets along it.
var _push_left_dir := Vector3.ZERO
var _push_clear := 0.0
## What the tries push or go round (instance id; 0 = none known).
var _push_body_id := 0
## This try goes round a person: it crawls its full time (no early clear).
var _push_person := false
var _push_probe: PhysicsShapeQueryParameters3D
## Collider of the nearest [method _traffic_look_ahead] hit.
var _look_ahead_body: Object = null
## Push tries started, and when the last one did (msec); smoke reads them.
var obstacle_pushes := 0
var obstacle_push_msec := 0


func _clear_obstacle_push() -> void:
	_block_wait = 0.0
	_block_clear = 0.0
	_push_phase = &""
	_push_left = 0.0
	_push_tries = 0
	_push_clear = 0.0
	_push_body_id = 0


## Server, ambient traffic, after the look-ahead. Counts how long a real
## obstacle holds the car up and runs the tries; true while a try drives.
func _tick_obstacle_push(delta: float, target: MTrafficTarget, blocked: bool, speed_xz: float) -> bool:
	if _push_phase == &"backing":
		if _unstuck_mode == &"reverse":
			return true
		_push_phase = &"pushing"
		_push_left = PUSH_SECONDS
		_push_clear = 0.0
	if _push_phase == &"pushing":
		return _tick_push(delta, target)
	var kind := _blocker_kind(target) if blocked else &""
	if kind == &"" or kind == &"queue" or speed_xz > OBSTACLE_SLOW:
		_block_clear += delta
		if _block_clear >= OBSTACLE_CLEAR:
			_block_wait = 0.0
			_push_tries = 0
			_push_body_id = 0
			if _push_phase == &"gave_up":
				_push_phase = &""
		return false
	_block_clear = 0.0
	if _push_phase == &"gave_up":
		if not is_occupied() and PlayerViews.nearest_distance(get_tree(), global_position) >= WEDGED_HIDE_RANGE:
			queue_free()
			return true
		return false
	_block_wait += delta
	if _block_wait < OBSTACLE_WAIT:
		return false
	_start_push_try(kind)
	return true


## What holds the car up: &"" nothing (or a car that is driving), &"queue"
## (an AI traffic car ahead facing our way: a queue, it waits like at a
## light), &"person" (a player or NPC), &"thing" (any other car: parked,
## player-driven and stopped, a wreck, a car across the lane or head-on).
func _blocker_kind(target: MTrafficTarget) -> StringName:
	var kind := &""
	if _gap_ahead_cached < 3.2 and is_instance_valid(_look_ahead_body):
		if _vehicle_from(_look_ahead_body) == null and _is_person_body(_look_ahead_body):
			return &"person"
		kind = _car_block_kind(_vehicle_from(_look_ahead_body))
	if target != null and target.front_obstacle:
		for ray: RayCast3D in target.sensors:
			if ray == null or not ray.enabled or not ray.is_colliding():
				continue
			var k := _car_block_kind(_vehicle_from(ray.get_collider()))
			if k == &"queue" or kind == &"":
				kind = k
	return kind


func _is_person_body(hit: Object) -> bool:
	var body := hit as CollisionObject3D
	return body != null and (body.collision_layer & PUSH_PERSON_MASK) != 0


func _car_block_kind(other: Vehicle) -> StringName:
	if other == null:
		return &"thing"
	if other.is_wrecked() or other.is_flipped():
		return &"thing"
	if maxf(other._planar_speed(), absf(other.net_speed)) > OBSTACLE_MOVING:
		return &""
	if other._is_traffic() and _world_forward().dot(other._world_forward()) > 0.5:
		return &"queue"
	return &"thing"


func _start_push_try(kind: StringName) -> void:
	_block_wait = 0.0
	if _push_tries >= PUSH_MAX_TRIES:
		_push_phase = &"gave_up"
		return
	_push_tries += 1
	obstacle_pushes += 1
	obstacle_push_msec = Time.get_ticks_msec()
	_push_side = _clearer_side()
	var road := _mavs_target.get_parent() as MavsTrafficPath if _mavs_target != null else null
	var lane := road.tangent_at(_mavs_target.progress) if road != null else Vector3.ZERO
	if lane.length_squared() < 0.01:
		lane = _world_forward()
	_push_left_dir = Vector3.UP.cross(lane).normalized()
	_push_person = kind == &"person"
	var body_id := _blocker_body_id(_mavs_target)
	if body_id != 0:
		_push_body_id = body_id
	_horn_cool = randf_range(2.8, 5.6)
	_broadcast_sfx(_horn_clip(), -2.0, 46.0)
	_begin_unstuck()
	if _unstuck_mode == &"reverse":
		# Back off as far as the room behind allows (cars and people count,
		# not only walls): a run-up to push with, or room to turn out.
		var room := _rear_room()
		if room < 1.2:
			_unstuck_mode = &""
			_apply_throttle(0.0, true)
		else:
			_unstuck_left = clampf(sqrt((room - 1.0) / 6.0), 0.25, PUSH_BACK_MAX)
		if _push_side != 0.0:
			# Reversing with the wheels turned away swings the nose to that side.
			_unstuck_steer = -_push_side * deg_to_rad(steer_degrees) * 0.7
	_push_phase = &"backing"


## Metres free behind the tail (walls, props, cars, people), up to 8.
func _rear_room() -> float:
	var space := get_world_3d().direct_space_state
	var heading := _world_forward()
	if space == null or heading.length_squared() < 0.0001:
		return 0.0
	var box := _exit_body_box()
	var fwd := _forward.normalized()
	var half_l := absf(box.size.dot(fwd.abs())) * 0.5
	var origin := global_position + Vector3.UP * 0.6
	var params := PhysicsRayQueryParameters3D.new()
	params.collision_mask = 1 | 16 | 128 | PUSH_PERSON_MASK
	params.exclude = [get_rid()]
	var best := 8.0
	var left := Vector3.UP.cross(heading)
	for lane: float in [-0.6, 0.0, 0.6]:
		params.from = origin + left * lane
		params.to = params.from - heading * (half_l + 8.0)
		var hit := space.intersect_ray(params)
		if not hit.is_empty():
			best = minf(best, params.from.distance_to(hit.position) - half_l)
	return best


## The side (+1 left, -1 right) with more room past the nose, 0 if neither
## has [constant PUSH_OFFSET] m.
func _clearer_side() -> float:
	var space := get_world_3d().direct_space_state
	var heading := _world_forward()
	if space == null or heading.length_squared() < 0.0001:
		return 0.0
	var left := Vector3.UP.cross(heading)
	var origin := global_position + Vector3.UP * 0.75
	var params := PhysicsRayQueryParameters3D.new()
	params.collision_mask = 1 | 16 | 128 | PUSH_PERSON_MASK
	params.exclude = [get_rid()]
	var room := [0.0, 0.0]
	for i in 2:
		var side := 1.0 if i == 0 else -1.0
		var dir := (heading + left * side * 0.8).normalized()
		params.from = origin + left * side * 0.6
		params.to = params.from + dir * PUSH_SIDE_REACH
		var hit := space.intersect_ray(params)
		room[i] = PUSH_SIDE_REACH if hit.is_empty() else params.from.distance_to(hit.position)
	if maxf(room[0], room[1]) < PUSH_OFFSET:
		return 0.0
	return 1.0 if room[0] >= room[1] else -1.0


## One try's crawl (the route target is shifted by [method _push_offset]):
## push at [constant PUSH_SPEED], stop dead for a person in front. Past the
## obstacle ([method _push_past]) for [constant OBSTACLE_CLEAR], back to normal
## driving; not past when the time runs out (and no longer rolling), the next try.
func _tick_push(delta: float, target: MTrafficTarget) -> bool:
	_push_left -= delta
	var past := _push_past(target)
	if past:
		_push_clear += delta
		if _push_clear >= OBSTACLE_CLEAR:
			_push_phase = &""
			return false
	else:
		_push_clear = 0.0
	# Still rolling round it: let the try run on (up to twice its time).
	if _push_left <= 0.0 and not past and _planar_speed() > OBSTACLE_MOVING and _push_left > -PUSH_SECONDS:
		pass
	elif _push_left <= 0.0:
		_push_phase = &""
		if not past:
			_start_push_try(&"person" if _push_person else &"thing")
			return true
		return false
	# The route target waits behind the obstacle (its sensor sees it): carry
	# it on so the car has somewhere past it to steer for.
	if global_position.distance_to(target.global_position) < PUSH_LEAD:
		target.progress += PUSH_SPEED * 2.0 * delta
	if _person_ahead(PUSH_PERSON_STOP):
		_apply_throttle(0.0, true)
		return true
	_apply_throttle(PUSH_SPEED / maxf(_top_speed(), 0.01), false)
	return true


## The try's obstacle ([member _push_body_id]) is behind the car along the
## lane, pushed or left [constant PUSH_CLEAR_GAP] x 2 m away, or gone. With
## none known: nothing in the look-ahead and the route target's sensor clear.
func _push_past(target: MTrafficTarget) -> bool:
	var body := instance_from_id(_push_body_id) as Node3D if _push_body_id != 0 else null
	if body == null or not is_instance_valid(body) or not body.is_inside_tree():
		if _push_body_id != 0:
			return true
		return not target.front_obstacle and _gap_ahead_cached > PUSH_CLEAR_GAP
	var rel := body.global_position - global_position
	rel.y = 0.0
	var lane_fwd := _push_left_dir.cross(Vector3.UP)
	return rel.dot(lane_fwd) < -PUSH_PAST_BEHIND or rel.length() > PUSH_CLEAR_GAP * 2.0


## Instance id of what holds the car up now (the look-ahead hit, else the
## route target's sensor hit; a car part resolves to its [Vehicle]), 0 if none.
func _blocker_body_id(target: MTrafficTarget) -> int:
	var hit: Object = _look_ahead_body if _gap_ahead_cached < 3.2 and is_instance_valid(_look_ahead_body) else null
	if hit == null and target != null and target.front_obstacle:
		for ray: RayCast3D in target.sensors:
			if ray != null and ray.enabled and ray.is_colliding():
				hit = ray.get_collider()
				break
	if hit == null:
		return 0
	var car := _vehicle_from(hit)
	return car.get_instance_id() if car != null else hit.get_instance_id()


## Added to the route target while a try crawls: [constant PUSH_OFFSET] m to
## [member _push_side] of the lane, so the car steers round what it pushes.
func _push_offset() -> Vector3:
	if _push_phase != &"pushing" or _push_side == 0.0:
		return Vector3.ZERO
	return _push_left_dir * (_push_side * PUSH_OFFSET)


## A player or NPC in a car-wide box [param reach] m long off the nose.
func _person_ahead(reach: float) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var box := _exit_body_box()
	var fwd := _forward.normalized()
	var right := fwd.cross(Vector3.UP).normalized()
	var half_l := absf(box.size.dot(fwd.abs())) * 0.5
	var half_w := absf(box.size.dot(right.abs())) * 0.5
	if _push_probe == null:
		_push_probe = PhysicsShapeQueryParameters3D.new()
		_push_probe.shape = BoxShape3D.new()
		_push_probe.collision_mask = PUSH_PERSON_MASK
		_push_probe.collide_with_areas = false
	(_push_probe.shape as BoxShape3D).size = Vector3(half_w * 2.0 + 0.5, 1.6, reach)
	var centre := box.get_center()
	var at := Vector3(centre.x, box.position.y + 0.9, centre.z) + fwd * (half_l + reach * 0.5 - 0.2)
	_push_probe.transform = global_transform * Transform3D(Basis.looking_at(fwd, Vector3.UP), at)
	_push_probe.exclude = [get_rid()]
	return not space.intersect_shape(_push_probe, 1).is_empty()


func _maybe_branch_or_park(target: MTrafficTarget) -> void:
	if target == null:
		return
	if target.progress_ratio < 0.22:
		_branch_done = false
		return
	if _branch_done or target.progress_ratio < 0.88:
		return
	_branch_done = true
	var road := target.get_parent() as MavsTrafficPath
	if road == null:
		return
	road.refresh_links()
	if road.roll_park():
		var spot := road.pick_free_park()
		if spot != null:
			_start_park_approach(spot)


func _finish_dead_end(target: MTrafficTarget) -> bool:
	if target == null or target.progress_ratio < 0.999:
		_end_wait_since_ms = -1
		return false
	var road := target.get_parent() as MavsTrafficPath
	if road == null:
		return false
	# A car held at a road's end asked this every tick; the links are rebuilt
	# from a scan of every road, and they do not change while it waits.
	var now_ms := Time.get_ticks_msec()
	if road != _end_links_road or now_ms >= _end_links_ms:
		_end_links_road = road
		_end_links_ms = now_ms + 1000
		road.refresh_links()
	if not road.outgoing().is_empty():
		return false
	match road.end_action:
		MavsTrafficPath.EndAction.WAIT:
			return false
		MavsTrafficPath.EndAction.DESPAWN:
			queue_free()
			return true
		MavsTrafficPath.EndAction.WRAP_START:
			# The car queued behind sits on a loop's start, so a clear-start
			# check there never passes and both wait forever.
			if road.is_closed_loop():
				if road.active:
					_roll_past_seam(target)
				return false
			if not road.start_is_clear(self):
				var now := Time.get_ticks_msec()
				if _end_wait_since_ms < 0:
					_end_wait_since_ms = now
				elif now - _end_wait_since_ms > END_WAIT_DESPAWN_MSEC and not is_occupied():
					queue_free()
					return true
				_apply_throttle(0.0, true)
				return true
			_wrap_to_path_start(road, target)
			return false
	return false


func _roll_past_seam(target: MTrafficTarget) -> void:
	target.progress = 0.0
	target.active = true
	_branch_done = false
	_end_wait_since_ms = -1


func _wrap_to_path_start(road: MavsTrafficPath, target: MTrafficTarget) -> void:
	target.progress = 0.0
	target.active = true
	_branch_done = false
	_end_wait_since_ms = -1
	_clear_unstuck()
	_clear_dents()
	var at := road.start_point()
	global_position = at
	rotation = Vector3.ZERO
	_face_along(road.tangent_at(0.0))
	reset_physics_interpolation()
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	net_position = at
	net_yaw = rotation.y


func _cheap_traffic_slide(dt: float) -> void:
	var target := _mavs_target
	if target == null or not is_instance_valid(target):
		return
	_maybe_branch_or_park(target)
	if _finish_dead_end(target):
		return
	if not is_instance_valid(self) or target == null:
		return
	global_position = target.global_position
	var road := target.get_parent() as MavsTrafficPath
	if road != null:
		_face_along(road.tangent_at(target.progress))
	else:
		_face_along(target.global_transform.basis.z)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_speed = maxf(_cruise, 8.0)
	var _ignore := dt


func offer_park_routine(zone: Node) -> void:
	if not NetUtil.is_server(self) or not _is_traffic() or _park_mode != &"":
		return
	if zone != null and zone.has_method("roll_park") and not zone.roll_park():
		return
	_start_park_approach(zone as Node3D)


func _start_park_approach(spot: Node3D) -> void:
	if spot == null:
		return
	_park_spot = spot
	_park_mode = &"approach"
	_settled_park = false
	if spot is MavsTrafficPark:
		(spot as MavsTrafficPark).occupy(self)
	if _mavs_target != null and is_instance_valid(_mavs_target):
		_mavs_target.active = false


func _tick_park(delta: float) -> void:
	if _park_spot == null or not is_instance_valid(_park_spot):
		_park_mode = &""
		return
	_wake()
	var dest := _park_spot.global_position
	var to := dest - global_position
	to.y = 0.0
	var heading := _world_forward()
	var desired := heading
	if to.length_squared() > 0.04:
		desired = to.normalized()
	var yaw_err := atan2(heading.cross(desired).y, heading.dot(desired))
	var steer_limit := deg_to_rad(steer_degrees)
	_steer = move_toward(_steer, clampf(yaw_err, -steer_limit, steer_limit), steer_speed * delta)
	steering = _steer * _force_sign
	if _tick_unstuck(delta):
		return
	var gap := to.length()
	if _park_mode == &"approach":
		_note_stuck(delta, gap > 2.4, _static_gap(true), gap, false)
		if _unstuck_mode != &"":
			return
		if gap > 2.4:
			_apply_throttle(0.28, false)
		else:
			_apply_throttle(0.0, true)
			if _planar_speed() < 0.45:
				_begin_park_dwell()
		return
	_apply_throttle(0.0, true)
	steering = 0.0
	if _park_mode == &"dwell" and Time.get_ticks_msec() >= _park_until_msec:
		_finish_park_dwell()


func _begin_park_dwell() -> void:
	_park_mode = &"dwell"
	engine_force = 0.0
	brake = brake_force
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	var wait := 18.0
	if _park_spot is MavsTrafficPark:
		wait = (_park_spot as MavsTrafficPark).roll_dwell()
	elif _park_spot is VehicleParkZone:
		wait = (_park_spot as VehicleParkZone).roll_dwell()
	_park_until_msec = Time.get_ticks_msec() + int(wait * 1000.0)
	_set_headlights(false)


func _finish_park_dwell() -> void:
	var stay := true
	if _park_spot is MavsTrafficPark:
		stay = (_park_spot as MavsTrafficPark).roll_stay()
	if stay:
		_settle_as_parked()
		return
	_leave_park()


func _settle_as_parked() -> void:
	_settled_park = true
	_park_mode = &""
	_traffic = false
	_cull_range = 0.0
	_drop_traffic_target()
	_unregister_from_road()
	remove_from_group(&"Traffic")
	_set_headlights(false)
	_try_sleep()


func _leave_park() -> void:
	_release_park_spot()
	_park_mode = &""
	_settled_park = false
	var road := _nearest_traffic_path()
	_drop_traffic_target()
	if road == null:
		_settle_as_parked()
		return
	bind_traffic_route(road, 0.0, float(road.get("cull_range")), float(road.get("cruise_speed")))
	if road.has_method("register_vehicle"):
		road.call("register_vehicle", self)
	_branch_done = false
	_set_headlights(true)


func _drop_traffic_target() -> void:
	if _mavs_target != null and is_instance_valid(_mavs_target):
		_mavs_target.queue_free()
	_mavs_target = null


func _release_park_spot() -> void:
	if _park_spot is MavsTrafficPark:
		(_park_spot as MavsTrafficPark).release(self)
	_park_spot = null


func _unregister_from_road() -> void:
	if _mavs_target != null and is_instance_valid(_mavs_target):
		var road := _mavs_target.get_parent()
		if road != null and road.has_method("unregister_vehicle"):
			road.call("unregister_vehicle", self)
	for node: Node in get_tree().get_nodes_in_group(&"vehicle_path"):
		if node.has_method("unregister_vehicle"):
			node.call("unregister_vehicle", self)


func _nearest_traffic_path() -> MavsTrafficPath:
	var best: MavsTrafficPath
	var best_dist := INF
	for node: Node in get_tree().get_nodes_in_group(&"vehicle_path"):
		var road := node as MavsTrafficPath
		if road == null:
			continue
		var dist := global_position.distance_to(road.start_point()) 			+ _GRAPH_LINE_PENALTY * float(road.vehicle_count <= 0)
		if dist < best_dist:
			best_dist = dist
			best = road
	return best


# --------------------------------------------------------------------------
# Drive audio
# --------------------------------------------------------------------------

func _setup_drive_audio() -> void:
	_horn_cool = randf_range(0.8, 3.2)
	var loop_stream := Sfx.stream(&"car2_engine_loop")
	if loop_stream == null:
		return
	_engine_loop = AudioStreamPlayer3D.new()
	_engine_loop.name = "EngineLoop"
	_engine_loop.bus = &"Sfx"
	_engine_loop.stream = loop_stream
	_engine_loop.volume_db = -8.0
	_engine_loop.unit_size = 9.0
	_engine_loop.max_distance = 52.0
	_engine_loop.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	add_child(_engine_loop)


func _tick_engine_audio(delta: float) -> void:
	if _engine_loop == null or _engine_loop.stream == null:
		return
	if Time.get_ticks_msec() < _engine_quiet_msec or not _mesh_shown:
		_engine_on = false
		if _engine_loop.playing:
			_engine_loop.stop()
		return
	var moving := _speed >= (_ENGINE_IDLE if _engine_on else _ENGINE_MOVE)
	if not moving:
		_engine_on = false
		if not _engine_loop.playing:
			return
		_engine_loop.volume_db = move_toward(_engine_loop.volume_db, -42.0, 70.0 * delta)
		if _engine_loop.volume_db <= -38.0:
			_engine_loop.stop()
		return
	_engine_on = true
	var pace := clampf(_speed / maxf(_top_speed(), 1.0), 0.0, 1.0)
	var target_db := lerpf(-9.0, -3.5, pace)
	_engine_loop.pitch_scale = lerpf(0.86, 1.34, pace)
	if not _engine_loop.playing:
		_engine_loop.volume_db = target_db
		_engine_loop.play()
	else:
		_engine_loop.volume_db = move_toward(_engine_loop.volume_db, target_db, 22.0 * delta)


func _silence_engine() -> void:
	_engine_on = false
	_engine_quiet_msec = Time.get_ticks_msec() + 500
	if _engine_loop != null and _engine_loop.playing:
		_engine_loop.stop()


## Car stereo: plays while someone is inside and the radio is on. Any occupant
## can flip it; the server owns the switch and tells every peer.
func radio_is_on() -> bool:
	return net_radio


func request_toggle_radio() -> void:
	if not is_occupied():
		return
	if NetUtil.is_server(self):
		_set_radio(not net_radio)
	else:
		_rpc_toggle_radio.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_toggle_radio() -> void:
	if not NetUtil.is_server(self) or not is_occupant(multiplayer.get_remote_sender_id()):
		return
	_set_radio(not net_radio)


func _set_radio(on: bool) -> void:
	if on and NetUtil.is_server(self):
		_server_song_tick(true)
	net_radio = on
	if NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_rpc_radio_state.rpc(on)
	_tick_radio()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_radio_state(on: bool) -> void:
	if not NetUtil.from_server(self):
		return
	net_radio = on
	_tick_radio()


## Driver: the next ([param step] 1) or previous (-1) song in
## [member Music.tracks], from its start. Turns the radio on if it was off.
func request_radio_skip(step: int) -> void:
	if not is_inside_tree() or not _is_local_driver() or step == 0:
		return
	if NetUtil.is_server(self):
		_server_radio_skip(step)
	else:
		_rpc_radio_skip.rpc_id(NetUtil.SERVER_ID, signi(step))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_radio_skip(step: int) -> void:
	if not NetUtil.is_server(self) or multiplayer.get_remote_sender_id() != net_driver:
		return
	_server_radio_skip(step)


## Server: the driver's song change. False when refused (no driver, a wreck,
## too soon after the last one).
func _server_radio_skip(step: int) -> bool:
	if net_driver == 0 or is_wrecked() or step == 0:
		return false
	var now := Time.get_ticks_msec()
	if now < _song_skip_msec:
		return false
	_song_skip_msec = now + RADIO_SKIP_GAP_MSEC
	_server_song_tick(false)
	var path := RadioSpeaker.step_track(_song_path, signi(step))
	if path.is_empty():
		return false
	_set_song(path, RadioSpeaker.clock())
	_send_song(true)
	if not net_radio:
		_set_radio(true)
	return true


## Server: makes sure the car has a song now: a new station starts a random
## song a few seconds in (like a world radio coming on); a song the clock ran
## past moves on to a random next one, as far into it as the time over (one
## song on; a car left for longer lands part way into some song, which nobody
## could tell apart). Sends a change to every peer when [param send].
## Returns true when the song changed.
func _server_song_tick(send: bool) -> bool:
	var now := RadioSpeaker.clock()
	if _song_path.is_empty():
		var first := RadioSpeaker.pick_track("")
		if first.is_empty():
			return false
		_set_song(first, now)
		_song_t0 = now - randf_range(0.0, minf(RadioSpeaker.MID_SONG_MAX, _song_length * 0.8))
	elif _song_length > 0.0 and now - _song_t0 >= _song_length:
		var over := now - _song_t0 - _song_length
		_set_song(RadioSpeaker.pick_track(_song_path), now)
		if _song_length > 0.0:
			_song_t0 = now - fmod(over, _song_length)
	else:
		return false
	if send:
		_send_song(false)
	return true


func _set_song(path: String, t0: float) -> void:
	_song_path = path
	_song_t0 = t0
	var song := Music.stream_for(path) if Music != null else null
	_song_length = song.get_length() if song != null else 0.0
	_song_known = true


## Server: the station to every peer that holds the car, and to this one's
## stereo. [param skipped]: the driver changed it (riders get a toast).
func _send_song(skipped: bool) -> void:
	var at := RadioSpeaker.clock() - _song_t0
	if multiplayer.multiplayer_peer != null and multiplayer.is_server():
		_rpc_radio_song.rpc(_song_path, at, skipped)
	_apply_song(_song_path, at, skipped)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_radio_song(path: String, at: float, skipped: bool) -> void:
	if not NetUtil.from_server(self):
		return
	_apply_song(path, at, skipped)


## A peer that got the car after the station was sent asks for it.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_radio_ask() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if _server_song_tick(true) or _song_path.is_empty() or not NetUtil.can_see(self, peer):
		return
	_rpc_radio_song.rpc_id(peer, _song_path, RadioSpeaker.clock() - _song_t0, false)


## [param at]: how far into [param path] the station is now.
func _apply_song(path: String, at: float, skipped: bool) -> void:
	var was := _song_path
	_song_path = path
	_song_t0 = RadioSpeaker.clock() - at
	_song_known = not path.is_empty()
	_song_asked = false
	if _radio != null:
		_radio.set_station(_song_path, _song_t0)
	if skipped and path != was:
		var local := UIManager.local_player as Player
		if local != null and is_occupant(local.peer_id) and Music != null:
			UIManager.toast("Now playing: %s" % Music.title_for(path), UIManager.ToastKind.INFO, 2.0)


## The station as the placed-car hand-back carries it ([NetInterest]):
## [code][path, seconds in][/code], empty when there is none yet.
func song_state() -> Array:
	if not _song_known:
		return []
	return [_song_path, RadioSpeaker.clock() - _song_t0]


func apply_song_state(state: Array) -> void:
	if state.size() >= 2:
		_apply_song(String(state[0]), float(state[1]), false)
	elif not NetUtil.is_server(self):
		# Nothing to go on: ask when the stereo next comes on.
		_song_known = false
		_song_asked = false


func song_path() -> String:
	return _song_path


## Seconds into [method song_path] the station is now.
func song_position() -> float:
	return RadioSpeaker.clock() - _song_t0


func _tick_radio() -> void:
	var occupied := is_occupied()
	if occupied and net_radio and NetUtil.is_server(self):
		_server_song_tick(true)
	var want := net_radio and occupied and _mesh_shown
	if not want:
		_song_asked = false
	elif not _song_known and not _song_asked and not NetUtil.is_server(self):
		_song_asked = true
		_rpc_radio_ask.rpc_id(NetUtil.SERVER_ID)
	if want and _radio == null:
		_radio = RadioSpeaker.new()
		_radio.name = "Stereo"
		_radio.position = cabin_offset
		_radio.volume_db = -4.0
		_radio.unit_size = RadioSpeaker.CAR_UNIT_SIZE
		_radio.max_distance = RadioSpeaker.CAR_RANGE
		_radio.hushed_by_state = true
		_radio.follows_station = true
		add_child(_radio)
		if _song_known:
			_radio.set_station(_song_path, _song_t0)
	if _radio != null:
		_radio.set_on(want)
		# Riding in it (driver or passenger): background music at a constant
		# level, not a 3D sound the chase camera swings around. Everyone
		# outside still hears it from the car.
		var local := UIManager.local_player as Player
		_radio.set_flat(want and local != null and is_occupant(local.peer_id))


## Door slam for every seat change. The engine only starts and stops for the driver.
func _play_boarding_audio(seated: bool, as_driver: bool) -> void:
	_emit_sfx(&"car_door_close", -5.0, 30.0)
	if not as_driver:
		return
	if seated:
		_emit_sfx(&"car2_engine_start", -4.0, 34.0)
		return
	_play_driver_shutdown()


## Engine shuts off, then the parking brake once that clip has finished.
func _play_driver_shutdown() -> void:
	_silence_engine()
	var stopping := Sfx.stream(&"car2_engine_off")
	var length := stopping.get_length() if stopping != null else 0.8
	if length <= 0.05:
		length = 0.8
	_engine_quiet_msec = Time.get_ticks_msec() + int((length + 1.5) * 1000.0)
	var voice := _emit_sfx(&"car2_engine_off", -4.0, 34.0)
	if voice == null:
		_emit_sfx(&"car_parking_brake", -6.0, 28.0)
		return
	voice.finished.connect(_play_parking_brake, CONNECT_ONE_SHOT)


func _play_parking_brake() -> void:
	if is_instance_valid(self):
		_emit_sfx(&"car_parking_brake", -6.0, 28.0)


func _maybe_honk(delta: float, gap: float) -> void:
	_horn_cool = maxf(_horn_cool - delta, 0.0)
	if net_driver != 0 or _horn_cool > 0.0 or gap > 6.2:
		return
	if _front_vehicle(8.5) == null:
		# Nothing to honk at: ask again in a moment, not on every tick (3 rays).
		_horn_cool = 0.3
		return
	_horn_cool = randf_range(2.8, 5.6)
	_broadcast_sfx(_horn_clip(), -2.0, 46.0)


func _horn_clip() -> StringName:
	if _horn_id == &"":
		var key := str(get_path()) if is_inside_tree() else str(name)
		_horn_id = _HORN_IDS[absi(key.hash()) % _HORN_IDS.size()]
	return _horn_id


func request_honk() -> void:
	if not is_inside_tree() or not _is_local_driver():
		return
	var now := Time.get_ticks_msec()
	if now < _driver_horn_msec:
		return
	_driver_horn_msec = now + _DRIVER_HORN_GAP_MSEC
	var id := _horn_clip()
	_emit_sfx(id, -2.0, 46.0)
	if multiplayer.multiplayer_peer == null:
		return
	if NetUtil.is_server(self):
		_relay_honk(id, 0)
	else:
		_rpc_request_honk.rpc_id(NetUtil.SERVER_ID, id)


func _relay_honk(id: StringName, skip_peer: int) -> void:
	if multiplayer.multiplayer_peer == null:
		return
	for peer_id: int in multiplayer.get_peers():
		if peer_id == skip_peer:
			continue
		_rpc_play_honk.rpc_id(peer_id, id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_honk(id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender != net_driver or not _HORN_IDS.has(id):
		return
	var now := Time.get_ticks_msec()
	if now < _driver_horn_msec:
		return
	_driver_horn_msec = now + _DRIVER_HORN_GAP_MSEC
	id = _horn_clip()
	_emit_sfx(id, -2.0, 46.0)
	_relay_honk(id, sender)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_play_honk(id: StringName) -> void:
	if not NetUtil.from_server(self) or not _HORN_IDS.has(id):
		return
	_emit_sfx(id, -2.0, 46.0)


func _front_vehicle(reach: float) -> Vehicle:
	var space := get_world_3d().direct_space_state
	if space == null:
		return null
	var heading := _world_forward()
	if heading.length_squared() < 0.0001:
		return null
	var origin := global_position + Vector3.UP * 0.75
	var params := PhysicsRayQueryParameters3D.new()
	params.collision_mask = 1 | 128
	params.exclude = [get_rid()]
	params.collide_with_bodies = true
	params.collide_with_areas = false
	params.hit_from_inside = false
	var found: Vehicle = null
	var best := INF
	for yaw: float in [0.0, 0.1, -0.1]:
		var dir := heading.rotated(Vector3.UP, yaw)
		params.from = origin
		params.to = origin + dir * reach
		var hit := space.intersect_ray(params)
		if hit.is_empty():
			continue
		var other := _vehicle_from(hit.get("collider"))
		if other == null:
			continue
		var dist := origin.distance_to(hit.position)
		if dist < best:
			best = dist
			found = other
	return found


func _broadcast_sfx(id: StringName, volume_db: float, max_distance: float = 36.0) -> void:
	if not is_inside_tree() or not NetUtil.is_server(self):
		return
	if multiplayer.multiplayer_peer == null:
		_emit_sfx(id, volume_db, max_distance)
		return
	_rpc_vehicle_sfx.rpc(id, volume_db, max_distance)


@rpc("any_peer", "call_local", "reliable")
func _rpc_vehicle_sfx(id: StringName, volume_db: float, max_distance: float) -> void:
	if not NetUtil.from_server(self):
		return
	_emit_sfx(id, volume_db, max_distance)


func _emit_sfx(id: StringName, volume_db: float, max_distance: float) -> AudioStreamPlayer3D:
	if not is_inside_tree():
		return null
	return Sfx.play_at(id, self, volume_db, randf_range(0.97, 1.03), max_distance, 8.0)


# --------------------------------------------------------------------------
# Fuel
# --------------------------------------------------------------------------

signal fuel_changed


func _roll_lockpick_fuel() -> void:
	if _fuel_rolled:
		return
	_fuel_rolled = true
	var amount := randf_range(0.25, 0.80)
	_set_fuel(amount)
	if multiplayer.multiplayer_peer != null:
		_rpc_set_fuel.rpc(amount)


func _tick_fuel(delta: float) -> void:
	if net_driver == 0 or net_fuel <= 0.0:
		return
	# The tank drains in FUEL_STEP steps: net_fuel is replicated on change
	# (reliable), and a new value every tick was a reliable packet from the
	# driver, relayed to every peer, 20 times a second per moving car.
	_fuel_owed += delta / FUEL_TANK_SECONDS
	if _fuel_owed < FUEL_STEP and _fuel_owed < net_fuel:
		return
	net_fuel = maxf(net_fuel - _fuel_owed, 0.0)
	_fuel_owed = 0.0
	if net_fuel <= 0.0:
		_note_empty_tank()


func _out_of_fuel() -> bool:
	return net_fuel <= 0.001


func _note_empty_tank() -> void:
	if _fuel_empty_told or net_driver == 0:
		return
	_fuel_empty_told = true
	_tell_driver(net_driver, "Out of gas.", UIManager.ToastKind.WARN)


static func fuel_price(current: float, target: float) -> int:
	var added := clampf(target, 0.0, 1.0) - clampf(current, 0.0, 1.0)
	if added <= 0.001:
		return 0
	return int(round(added * float(FUEL_TANK_PRICE)))


func is_at_pump() -> bool:
	if not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(&"gas_pump"):
		var area := node as Area3D
		if area != null and _inside_pump(area):
			return true
	return false


func _inside_pump(area: Area3D) -> bool:
	if area.overlaps_body(self):
		return true
	var shape_node := area.get_node_or_null(^"CollisionShape3D") as CollisionShape3D
	if shape_node == null or not (shape_node.shape is BoxShape3D):
		return false
	var box := shape_node.shape as BoxShape3D
	var local := shape_node.global_transform.affine_inverse() * global_position
	var half := box.size * 0.5
	return absf(local.x) <= half.x and absf(local.z) <= half.z \
		and absf(local.y) <= half.y + 2.0


static func pump_car_for(player: Player) -> Vehicle:
	if player == null or not player.is_inside_tree():
		return null
	var best: Vehicle = null
	var best_d := INF
	for node: Node in player.get_tree().get_nodes_in_group(GROUP):
		var car := node as Vehicle
		if car == null or not car.is_at_pump():
			continue
		if car.last_driver_peer != player.peer_id and not car.is_driver(player.peer_id):
			continue
		var dist := car.global_position.distance_squared_to(player.global_position)
		if dist < best_d:
			best_d = dist
			best = car
	return best


func request_refuel(target: float) -> void:
	if NetUtil.is_server(self):
		_server_refuel(_local_peer(), target)
	else:
		_rpc_refuel.rpc_id(NetUtil.SERVER_ID, target)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_refuel(target: float) -> void:
	if not NetUtil.is_server(self):
		return
	_server_refuel(multiplayer.get_remote_sender_id(), target)


func _server_refuel(peer: int, target: float) -> void:
	var player := NetUtil.player_for_peer(peer)
	if player == null:
		return
	if not is_at_pump():
		_tell_driver(peer, "Park the car in the pump bay.", UIManager.ToastKind.WARN)
		return
	if last_driver_peer != peer and not is_driver(peer):
		_tell_driver(peer, "That car isn't yours to fill.", UIManager.ToastKind.WARN)
		return
	target = clampf(target, 0.0, 1.0)
	var cost := fuel_price(net_fuel, target)
	if cost <= 0:
		_tell_driver(peer, "The tank is already that full.", UIManager.ToastKind.WARN)
		return
	# The pump is the gas station's counter: cash first, the rest by card.
	if not GameState.try_pay(cost, &"gas_vendor", player):
		_tell_driver(peer, GameState.pay_refusal(cost, &"gas_vendor", player), UIManager.ToastKind.WARN)
		return
	_set_fuel(target)
	_tell_driver(peer, "Filled up. %s." % GameState.format_money(cost), UIManager.ToastKind.GOOD)
	_purchase_fx.rpc(peer)
	if multiplayer.multiplayer_peer != null:
		_rpc_set_fuel.rpc(target)
	# A sale at the gas counter: the talk with the cashier is over.
	Npc.server_end_visits_of(get_tree(), peer)


func _set_fuel(value: float) -> void:
	net_fuel = clampf(value, 0.0, 1.0)
	if net_fuel > 0.01:
		_fuel_empty_told = false
	fuel_changed.emit()


@rpc("any_peer", "call_local", "reliable")
func _rpc_set_fuel(value: float) -> void:
	if not NetUtil.from_server(self):
		return
	_set_fuel(value)


## Gas can hook (gameplay-items): a client starts / stops pouring its held can
## in, the host tells every peer the gas flows and the pourer it is over
## ([enum GasCan.Op]). The rules live in [GasCan].
@rpc("any_peer", "call_remote", "reliable")
func rpc_gas_can(op: int) -> void:
	GasCan.on_rpc(self, multiplayer.get_remote_sender_id(), op)


@rpc("any_peer", "call_local", "reliable")
func _purchase_fx(peer: int) -> void:
	if not NetUtil.from_server(self):
		return
	if peer == _local_peer():
		Sfx.play_ui(&"purchase", -8.0)
	else:
		Sfx.play_at(&"purchase", self, -6.0)


# --------------------------------------------------------------------------
# Impacts
# --------------------------------------------------------------------------

func _on_body_hit(body: Node) -> void:
	if not is_multiplayer_authority():
		return
	# Street lamps and metal fences a player's car knocks over (local juice,
	# [Knockable]).
	if Knockable.car_hit(self, body):
		return
	VehicleDents.body_hit(self, body)
	if _planar_speed() < 0.8:
		return
	var other := _vehicle_from(body)
	if other != null:
		_try_shove_vehicle(other, _world_forward() * signf(linear_velocity.dot(_world_forward())), global_position)
		return
	if body is WorldProp:
		_play_prop_bump(linear_velocity, (body as Node3D).global_position)
		return
	if _hit_is_floor(body):
		return
	var n := global_position - (body as Node3D).global_position if body is Node3D else -_world_forward()
	n.y = 0.0
	_request_sparks(global_position + Vector3.UP * 0.55 - n.normalized() * 1.2, -n, _planar_speed())


## True when every contact with [param body] is floor or ceiling (a ramp crest
## or kerb lip under the chassis), not a wall: traffic touching the ground at
## the Kastel HQ ramp sparked every few seconds.
func _hit_is_floor(body: Node) -> bool:
	var state := PhysicsServer3D.body_get_direct_state(get_rid())
	if state == null:
		return false
	var seen := false
	for i in state.get_contact_count():
		if state.get_contact_collider_object(i) != body:
			continue
		seen = true
		if absf(state.get_contact_local_normal(i).y) < FLOOR_HIT_NORMAL_Y:
			return false
	return seen


func _vehicle_from(hit: Object) -> Vehicle:
	var node := hit as Node
	while node != null:
		if node is Vehicle and node != self:
			return node as Vehicle
		node = node.get_parent()
	return null


func _try_shove_vehicle(other: Vehicle, dir: Vector3, from: Vector3) -> void:
	if other == null or not is_instance_valid(other):
		return
	if _planar_speed() < 1.2:
		return
	var push := dir
	push.y = 0.0
	if push.length_squared() < 0.0001:
		push = other.global_position - global_position
		push.y = 0.0
	if push.length_squared() < 0.0001:
		return
	var id := other.get_instance_id()
	var now := Time.get_ticks_msec()
	if int(_car_knock_cool.get(id, 0)) > now:
		return
	if _car_knock_cool.size() > 32:
		for old: int in _car_knock_cool.keys():
			if int(_car_knock_cool[old]) <= now:
				_car_knock_cool.erase(old)
	_car_knock_cool[id] = now + _CAR_KNOCK_COOL_MS
	var ratio := clampf(_planar_speed() / maxf(max_speed, 0.01), 0.0, 1.0)
	var impulse := push.normalized() * lerpf(car_knock_min, car_knock_max, ratio)
	other.receive_car_knock(impulse, from)
	apply_central_impulse(-impulse * 0.35)
	_play_prop_bump(impulse, from)
	_shake_driver(lerpf(0.12, 0.22, ratio))


func receive_car_knock(impulse: Vector3, from: Vector3) -> void:
	if is_multiplayer_authority() or multiplayer.multiplayer_peer == null:
		_apply_car_knock(impulse, from)
		return
	_rpc_car_knock.rpc_id(get_multiplayer_authority(), impulse, from)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_car_knock(impulse: Vector3, from: Vector3) -> void:
	if not is_multiplayer_authority():
		return
	# Only a car's simulator shoves another: the server, or a peer at a wheel
	# near this car, and not faster than one car can hit ([_CAR_KNOCK_COOL_MS]).
	var sender := multiplayer.get_remote_sender_id()
	if sender != 0 and sender != NetUtil.SERVER_ID:
		var striker := NetUtil.player_for_peer(sender)
		if striker == null or not striker.is_in_vehicle() \
				or striker.global_position.distance_to(global_position) > 14.0:
			return
	if not impulse.is_finite() or not from.is_finite():
		return
	var now := Time.get_ticks_msec()
	if now < _car_knock_recv_msec:
		return
	_car_knock_recv_msec = now + _CAR_KNOCK_COOL_MS / 2
	_apply_car_knock(impulse, from)


func _apply_car_knock(impulse: Vector3, from: Vector3) -> void:
	var push := impulse
	push.y = 0.0
	if push.length() > car_knock_max + 40.0:
		push = push.normalized() * car_knock_max
	if push.length_squared() < 0.0001:
		return
	_wake()
	apply_central_impulse(push)
	var arm := from - global_position
	arm.y = 0.0
	if arm.length_squared() > 0.04:
		apply_torque_impulse(Vector3.UP * clampf(arm.cross(push).y * 0.08, -40.0, 40.0))
	_play_prop_bump(push, from)
	_shake_driver(0.16)


func apply_prop_bump(hit_vel: Vector3, from: Vector3) -> void:
	if not NetUtil.is_server(self):
		return
	var now := Time.get_ticks_msec()
	if now < _bump_cool_msec:
		return
	_bump_cool_msec = now + 160
	_rpc_prop_bump.rpc(hit_vel, from)


@rpc("any_peer", "call_local", "reliable")
func _rpc_prop_bump(hit_vel: Vector3, from: Vector3) -> void:
	if not NetUtil.from_server(self):
		return
	_play_prop_bump(hit_vel, from)


func _play_prop_bump(hit_vel: Vector3, from: Vector3) -> void:
	if _model == null:
		return
	var away := global_position - from
	away.y = 0.0
	if away.length_squared() < 0.01:
		away = -hit_vel
		away.y = 0.0
	if away.length_squared() < 0.01:
		away = global_basis.x
	away = away.normalized()
	var kick := clampf(hit_vel.length() * 0.004, 0.16, 0.55)
	var local_away := global_transform.basis.inverse() * away
	local_away.y = 0.0
	if local_away.length_squared() > 0.0001:
		local_away = local_away.normalized()
	var bump := _model_rest
	bump.origin += local_away * (0.04 * kick)
	if _bump_tween != null and _bump_tween.is_valid():
		_bump_tween.kill()
	_model.transform = bump
	_bump_tween = PhysicsUtil.tween_for(_model)
	_bump_tween.tween_property(_model, ^"transform", _model_rest, 0.28)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	# The soft thud of a nudge; a real hit already played its own clip
	# ([method play_impact], a knocked lamp's `pole_impact`).
	if Time.get_ticks_msec() >= _impact_cool_msec:
		Sfx.play_at(&"land", self, -18.0, randf_range(0.85, 1.1))


func _strike_characters() -> void:
	if _planar_speed() < hit_speed:
		return
	# Every other tick: the swept copy reaches speed * 0.07 s (4 ticks) ahead.
	_strike_odd = not _strike_odd
	if _strike_odd:
		return
	for body: Node3D in _hit_bodies():
		_try_hit(body)


func _hit_bodies() -> Array[Node3D]:
	var found: Array[Node3D] = []
	var space := get_world_3d().direct_space_state
	if space == null:
		return found
	if _hit_params == null:
		_hit_params = PhysicsShapeQueryParameters3D.new()
		_hit_params.collision_mask = _HIT_MASK
		_hit_params.exclude = [get_rid()]
		_hit_params.collide_with_bodies = true
		_hit_params.collide_with_areas = false
		_hit_params.margin = 0.12
		_hit_probe = PhysicsShapeQueryParameters3D.new()
		_hit_probe.shape = SphereShape3D.new()
		_hit_probe.collision_mask = _HIT_MASK
		_hit_probe.exclude = _hit_params.exclude
		_hit_probe.collide_with_bodies = true
		_hit_probe.collide_with_areas = false
	var params := _hit_params
	var ahead := _world_forward() * signf(linear_velocity.dot(_world_forward())) * maxf(0.55, _planar_speed() * 0.07)
	ahead.y = 0.0
	if _hit_shapes.is_empty():
		_hit_reach = 0.0
		for child: Node in get_children():
			if child is CollisionShape3D:
				var col := child as CollisionShape3D
				_hit_shapes.append(col)
				var scale := col.global_basis.get_scale()
				_hit_reach = maxf(_hit_reach, (col.global_position - global_position).length()
					+ _shape_reach(col.shape) * maxf(scale.x, maxf(scale.y, scale.z)))
		_hit_reach += params.margin + 0.1
	# A traffic car spends nearly all its life with nobody beside it: one
	# sphere over both copies of the chassis instead of two queries per shape.
	(_hit_probe.shape as SphereShape3D).radius = _hit_reach + ahead.length() * 0.5
	_hit_probe.transform = Transform3D(Basis.IDENTITY, global_position + ahead * 0.5)
	if space.intersect_shape(_hit_probe, 1).is_empty():
		return found
	for col: CollisionShape3D in _hit_shapes:
		if not is_instance_valid(col) or col.disabled or col.shape == null:
			continue
		params.shape = col.shape
		params.transform = col.global_transform
		for hit: Dictionary in space.intersect_shape(params, 8):
			_remember_hit(hit.get("collider"), found)
		params.transform = col.global_transform.translated(ahead)
		for hit: Dictionary in space.intersect_shape(params, 8):
			_remember_hit(hit.get("collider"), found)
	return found


## Radius of a ball round [param shape]'s own origin that holds all of it.
static func _shape_reach(shape: Shape3D) -> float:
	if shape is BoxShape3D:
		return (shape as BoxShape3D).size.length() * 0.5
	if shape is SphereShape3D:
		return (shape as SphereShape3D).radius
	if shape is CapsuleShape3D:
		return (shape as CapsuleShape3D).height * 0.5
	if shape is CylinderShape3D:
		var cyl := shape as CylinderShape3D
		return Vector2(cyl.radius, cyl.height * 0.5).length()
	if shape is ConvexPolygonShape3D:
		var best := 0.0
		for point: Vector3 in (shape as ConvexPolygonShape3D).points:
			best = maxf(best, point.length())
		return best
	if shape == null:
		return 0.0
	var box := shape.get_debug_mesh().get_aabb()
	return maxf(box.position.length(), box.end.length()) + box.size.length() * 0.5


func _remember_hit(collider: Variant, into: Array[Node3D]) -> void:
	var body := Damage.victim_of(collider)
	if body != null and not into.has(body):
		into.append(body)


func _try_hit(body: Node3D) -> void:
	if body == null or not is_instance_valid(body):
		return
	if body is Player:
		var rider := body as Player
		if rider.peer_id == net_driver or rider.is_in_vehicle():
			return
	var id := body.get_instance_id()
	var now := Time.get_ticks_msec()
	if int(_hit_cool.get(id, 0)) > now:
		return
	if _hit_cool.size() > 32:
		for old: int in _hit_cool.keys():
			if int(_hit_cool[old]) <= now:
				_hit_cool.erase(old)
	var launch := _planar_speed() >= LAUNCH_MIN_SPEED
	_hit_cool[id] = now + (_LAUNCH_COOL_MS if launch else _HIT_COOL_MS)
	var from := body.global_position + Vector3.UP * 0.85
	var toward := body.global_position - global_position
	toward.y = 0.0
	if toward.length_squared() > 0.01:
		var spark_at := global_position + toward.normalized() * minf(toward.length(), 1.7)
		spark_at.y = global_position.y + 0.55
		_request_sparks(spark_at, -toward.normalized(), _planar_speed())
	var push := linear_velocity
	push.y = 0.0
	if push.length_squared() < 0.04:
		push = _world_forward() * _speed
	if push.length_squared() < 0.04:
		return
	var drive := push.normalized()
	var ratio := clampf(_planar_speed() / maxf(max_speed, 0.01), 0.0, 1.0)
	var impulse := drive * lerpf(26.0, 68.0, ratio) + Vector3.UP * lerpf(8.0, 18.0, ratio)
	if launch:
		impulse = launch_velocity(drive, _planar_speed())
	if NetUtil.is_server(self):
		_server_hit(body, impulse, from, launch, _planar_speed())
	else:
		_rpc_request_hit.rpc_id(NetUtil.SERVER_ID, body.get_path(), impulse, from, launch,
			_planar_speed())


## The velocity (m/s) a body hit at [param speed] (planar m/s, at least
## [constant LAUNCH_MIN_SPEED]) along [param drive] is thrown with: up, and
## on with the car but slower than it, so it comes down on the hood or the
## roof, or behind the car at speed. Never over [constant LAUNCH_MAX].
static func launch_velocity(drive: Vector3, speed: float) -> Vector3:
	var t := clampf((speed - LAUNCH_MIN_SPEED) / (LAUNCH_FULL_SPEED - LAUNCH_MIN_SPEED), 0.0, 1.0)
	var out := drive * speed * lerpf(LAUNCH_CARRY_MIN, LAUNCH_CARRY_MAX, t) \
		+ Vector3.UP * lerpf(LAUNCH_UP_MIN, LAUNCH_UP_MAX, t)
	return out.limit_length(LAUNCH_MAX)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_hit(path: NodePath, impulse: Vector3, from: Vector3, launch: bool = false,
		speed: float = 0.0) -> void:
	if not NetUtil.is_server(self):
		return
	if multiplayer.get_remote_sender_id() != net_driver:
		return
	# The driver's word for its speed feeds the run-over damage: never above
	# what this car can do (with slack for a downhill run).
	if not is_finite(speed) or not from.is_finite():
		return
	speed = clampf(speed, 0.0, _top_speed() * 1.5 + 5.0)
	_server_hit(get_node_or_null(path) as Node3D, impulse, from, launch, speed)


## [param launch]: [param impulse] is a launch velocity ([method launch_velocity]).
## [param speed]: the car's planar speed at the hit (m/s), for the Body_Hit volume.
func _server_hit(body: Node3D, impulse: Vector3, from: Vector3, launch: bool = false,
		speed: float = 0.0) -> void:
	if body == null or not is_instance_valid(body):
		return
	if global_position.distance_to(body.global_position) > 8.0:
		return
	if not impulse.is_finite():
		return
	impulse = impulse.limit_length(LAUNCH_MAX if launch else KNOCK_MAX)
	if body is Player:
		var player := body as Player
		# A car still on the body (parked on it, crawling into it) throws it
		# again but keeps the clock: a body pushed along stands up on time.
		var seconds := player_hit_ragdoll_seconds
		if player.is_ragdolling():
			seconds = maxf(player.ragdoll_seconds_left(), 0.01)
		player.apply_prop_knock(impulse, from, seconds, launch)
	elif body is Npc:
		var npc := body as Npc
		# A hit that kills lands before the knock, so the launch (not the
		# death's own fall) throws the body; one that does not lands after,
		# so the victim is down before it could react.
		var kills := net_driver > 0 and not npc.is_dead() \
			and run_over_damage(npc.max_health, speed) >= npc.health
		if kills:
			_server_run_over(npc, impulse, speed)
		npc.apply_prop_knock(impulse, from, hit_ragdoll_seconds, launch)
		if not kills:
			_server_run_over(npc, impulse, speed)
	_server_body_hit_sfx(body, speed)


## Server: a player driving this car hit [param npc] at [param speed] (planar
## m/s). At or over [constant Npc.RUN_OVER_MIN_SPEED] it takes at least
## [constant Npc.RUN_OVER_MIN_SHARE] of its max health, more the faster,
## [constant Npc.RUN_OVER_MAX_SHARE] (a kill) by [constant LAUNCH_FULL_SPEED];
## nobody is blamed: no police, no witnesses, the victim does not react
## (0.14.27), except Harbour Boys and officers, who take it as the driver
## attacking them ([method Npc.on_run_over_by]). Once per
## [constant _RUN_OVER_COOL_MS] per body. AI drivers knock bodies down as
## before, unhurt.
func _server_run_over(npc: Npc, impulse: Vector3, speed: float) -> void:
	if net_driver <= 0 or npc == null or npc.is_dead() or not is_finite(speed):
		return
	if speed < Npc.RUN_OVER_MIN_SPEED:
		return
	var driver := NetUtil.player_for_peer(net_driver)
	if driver == null or driver.is_dead():
		return
	var id := npc.get_instance_id()
	var now := Time.get_ticks_msec()
	if int(_run_over_cool.get(id, 0)) > now:
		return
	if _run_over_cool.size() > 32:
		for old: int in _run_over_cool.keys():
			if int(_run_over_cool[old]) <= now:
				_run_over_cool.erase(old)
	_run_over_cool[id] = now + _RUN_OVER_COOL_MS
	# Damage only (source &"vehicle", no attacker): the victim, bystanders
	# and the police do not react to a run-over ([method Npc.apply_hit]).
	# Harbour Boys and officers do: it is the driver attacking them
	# ([method Npc.on_run_over_by]).
	var hurt := not npc.is_protected_npc()
	npc.apply_hit(run_over_damage(npc.max_health, speed),
		npc.global_position + Vector3.UP * 0.9, 0.0, impulse.normalized(), &"vehicle")
	if hurt:
		npc.on_run_over_by(driver, npc.is_dead())


## Damage a car hit at [param speed] (planar m/s) deals a body of
## [param max_health]: none under [constant Npc.RUN_OVER_MIN_SPEED], then
## [constant Npc.RUN_OVER_MIN_SHARE] of it rising to
## [constant Npc.RUN_OVER_MAX_SHARE] at [constant LAUNCH_FULL_SPEED].
static func run_over_damage(max_health: float, speed: float) -> float:
	if speed < Npc.RUN_OVER_MIN_SPEED:
		return 0.0
	var t := clampf((speed - Npc.RUN_OVER_MIN_SPEED) / (LAUNCH_FULL_SPEED - Npc.RUN_OVER_MIN_SPEED), 0.0, 1.0)
	return maxf(max_health, 1.0) * lerpf(Npc.RUN_OVER_MIN_SHARE, Npc.RUN_OVER_MAX_SHARE, t)


## Server: Body_Hit at [param body] on every peer, once per impact
## ([constant _BODY_HIT_SFX_COOL_MS] per body), louder the faster the car.
func _server_body_hit_sfx(body: Node3D, speed: float) -> void:
	var now := Time.get_ticks_msec()
	var id := body.get_instance_id()
	if int(_body_hit_sfx_cool.get(id, 0)) > now:
		return
	if _body_hit_sfx_cool.size() > 32:
		for old: int in _body_hit_sfx_cool.keys():
			if int(_body_hit_sfx_cool[old]) <= now:
				_body_hit_sfx_cool.erase(old)
	_body_hit_sfx_cool[id] = now + _BODY_HIT_SFX_COOL_MS
	var t := clampf((clampf(speed, 0.0, 60.0) - hit_speed) / maxf(LAUNCH_FULL_SPEED - hit_speed, 0.1), 0.0, 1.0)
	_rpc_body_hit.rpc(body.get_path(), lerpf(BODY_HIT_DB.x, BODY_HIT_DB.y, t))


@rpc("any_peer", "call_local", "unreliable")
func _rpc_body_hit(path: NodePath, volume_db: float) -> void:
	if not NetUtil.from_server(self):
		return
	var body := get_node_or_null(path) as Node3D
	play_body_hit(body if body != null else self, volume_db)


## Body_Hit at [param at], a random pitch in [constant BODY_HIT_PITCH].
static func play_body_hit(at: Node3D, volume_db: float) -> AudioStreamPlayer3D:
	return Sfx.play_at(&"body_hit", at, volume_db, randf_range(BODY_HIT_PITCH.x, BODY_HIT_PITCH.y),
		40.0, 6.0)


# --------------------------------------------------------------------------
# Blasts and wrecks
# --------------------------------------------------------------------------

## Blast health. A grenade or trap bomb at close range takes half
## ([constant BLAST_FULL_DAMAGE] or more lands [constant BLAST_HEALTH] / 2),
## so the second one wrecks the car.
const BLAST_HEALTH := 100.0
const BLAST_FULL_DAMAGE := 80.0
## The car goes up this long after the blast that killed it (reads as its own
## boom, and the first one's flash debounce never eats it).
const WRECK_DELAY := 0.3
## Its own explosion: the usual VFX, a bit bigger.
const WRECK_FX_RADIUS := 6.0
const WRECK_FX_SIZE := 1.4
## Upward pop of the shell (m/s) and how hard the wheels fly off.
const WRECK_HOP := 4.2
const WHEEL_FLING := 7.5
## Shell and wheels go away this many seconds after the wreck (random in range).
const WRECK_DESPAWN_MIN := 60.0
const WRECK_DESPAWN_MAX := 120.0
const WRECK_DEBRIS_MASK := 1 | 16
## Albedo multiplier of the burnt shell (the paint texture still reads, dark).
const CHAR_TINT := Color(0.08, 0.075, 0.07)
var _blast_hp: float = BLAST_HEALTH
var _wreck_pending := false
var _wreck_applied := false
var _wreck_debris: Array[Node3D] = []
## Crash dents and scuffs ([VehicleDents]), made on the first real hit. Local
## to this machine: never replicated, never saved.
var _dents: VehicleDents


## True once the car is blown up (on the server from the killing blast on).
func is_wrecked() -> bool:
	return net_wrecked or _wreck_pending


## Server: an explosion reached this car. [param damage] is the blast's
## damage already scaled by distance ([method ExplosionFx.apply_area]); a
## close grenade or trap bomb takes half the car's blast health, a second one
## wrecks it. Parked, traffic and driven cars alike.
func apply_blast(damage: float, origin: Vector3) -> void:
	if not NetUtil.is_server(self) or is_wrecked() or damage <= 0.5:
		return
	_wake()
	note_touched()
	_blast_hp -= BLAST_HEALTH * 0.5 * clampf(damage / BLAST_FULL_DAMAGE, 0.0, 1.0)
	if is_multiplayer_authority() and not freeze:
		var away := global_position - origin
		away.y = 0.0
		if away.length_squared() > 0.0001:
			linear_velocity += away.normalized() * clampf(damage / BLAST_FULL_DAMAGE, 0.0, 1.0) * 1.6
	if _blast_hp > 0.5:
		return
	_blast_hp = 0.0
	_wreck_pending = true
	get_tree().create_timer(WRECK_DELAY).timeout.connect(_server_wreck.bind(origin))


## Metres from [param at] to the car's body (0 inside it).
func blast_gap(at: Vector3) -> float:
	var local := to_local(at) - cabin_offset
	var half := cabin_size * 0.4
	return (local.abs() - half).max(Vector3.ZERO).length()


## Server: the car blows. Riders are thrown out dead, stowed props spill, it
## stops being traffic and goes to every peer, then the shell sits for a
## minute or two and is gone.
func _server_wreck(origin: Vector3) -> void:
	if net_wrecked or not is_inside_tree():
		return
	var carry := linear_velocity if is_multiplayer_authority() and not freeze else Vector3.ZERO
	_wanted_chase = false
	_wanted_target = null
	_alarm_left = 0.0
	_lockpick_target = &""
	_lockpick_peer = 0
	_claim_from_traffic()
	# Every peer holds it from now on (it is about to change for all of them).
	NetInterest.release(self)
	set_meta(&"quest_no_save", true)
	for id in net_occupants.duplicate():
		var player := NetUtil.player_for_peer(int(id))
		if player == null:
			continue
		_server_exit(player)
		var throw := wreck_throw_dir(player, origin)
		Dismember.arm_blast(Dismember.BLAST_STRENGTH, origin, 0.7)
		player.apply_hit(ExplosionFx.LETHAL_DAMAGE, origin, 20.0, throw, &"player")
		Dismember.disarm()
		# The blast flings the body like a grenade does a body on foot
		# (ExplosionFx.apply_area), not the soft shove of a gunshot death.
		player.apply_prop_knock(throw * WRECK_THROW, origin, WRECK_THROW_SECONDS)
	var crew := _crew.duplicate()
	_dump_crew_idle()
	for cop: PoliceNpc in crew:
		if is_instance_valid(cop) and cop.health > 0.0:
			Dismember.arm_blast(Dismember.BLAST_STRENGTH, origin, 0.7)
			cop.apply_hit(ExplosionFx.LETHAL_DAMAGE, origin, 20.0, Vector3.UP, &"player")
			Dismember.disarm()
	for volume: StorageVolume in _stow_volumes:
		if is_instance_valid(volume):
			volume.spill_contents()
	_set_siren(false)
	_set_headlights(false)
	if net_radio:
		_set_radio(false)
	net_wrecked = true
	if is_multiplayer_authority() and not freeze:
		var away := global_position - origin
		away.y = 0.0
		away = away.normalized() if away.length_squared() > 0.0001 else Vector3.ZERO
		linear_velocity = carry * 0.5 + Vector3.UP * WRECK_HOP + away * 2.0
		angular_velocity = Vector3(randf_range(-1.2, 1.2), randf_range(-0.6, 0.6), randf_range(-1.2, 1.2))
	WorldRuntime.play_blast_fx(global_position + Vector3.UP * 0.8, WRECK_FX_RADIUS, WRECK_FX_SIZE)
	wrecked.emit(self)
	get_tree().create_timer(randf_range(WRECK_DESPAWN_MIN, WRECK_DESPAWN_MAX)).timeout.connect(_despawn_wreck)


## Server: the shell is gone. Spawned cars leave through their spawner; a
## map-placed one is freed on every peer.
func _despawn_wreck() -> void:
	if not is_inside_tree() or not NetUtil.is_server(self):
		return
	if owner != null and multiplayer.multiplayer_peer != null:
		_rpc_free_wreck.rpc()
	queue_free()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_free_wreck() -> void:
	if NetUtil.from_server(self):
		queue_free()


func _set_net_wrecked(on: bool) -> void:
	if net_wrecked == on or not on:
		return
	net_wrecked = true
	if Engine.is_editor_hint() or not is_node_ready():
		return
	# Seen going up (not parked, not culled here): the wheels fly off.
	_apply_wreck_look(is_visible_in_tree() and _mesh_shown and not NetInterest.is_parked(self))


## Every peer: black shell, wheels off (flung on [param live], else just
## gone), lights, smoke and engine off, and no prompts at all.
func _apply_wreck_look(live: bool) -> void:
	if _wreck_applied:
		return
	_wreck_applied = true
	_alarm_left = 0.0
	_silence_engine()
	if _model != null:
		for node: Node in _model.find_children("*", "MeshInstance3D", true, false):
			_char_mesh(node as MeshInstance3D)
	for light: Light3D in _lights:
		if is_instance_valid(light):
			light.visible = false
	if _mods != null:
		_mods.set_lit(false)
	for node: Node in find_children("*", "Interactable", true, false):
		var area := node as Interactable
		area.enabled = false
		area.collision_layer = 0
	# The shell drops onto the hubs and scrapes (the authority's physics).
	var scrape := PhysicsMaterial.new()
	scrape.friction = 0.9
	scrape.bounce = 0.05
	physics_material_override = scrape
	for row: Dictionary in _wheels:
		var smoke := row.get("smoke") as GPUParticles3D
		if smoke != null and is_instance_valid(smoke):
			smoke.emitting = false
		row["smoke"] = null
		var node := row.get("node") as VehicleWheel3D
		if node != null and is_instance_valid(node):
			node.wheel_radius = 0.07
			node.wheel_rest_length = 0.02
			node.suspension_travel = 0.04
			node.wheel_friction_slip = 1.5
		# Flat: the drift grip never writes this tyre again.
		row["flat"] = true
		var mesh := row.get("mesh") as MeshInstance3D
		row["mesh"] = null
		if mesh == null or not is_instance_valid(mesh):
			continue
		if live:
			_fling_wheel(mesh, float(row.get("radius", 0.32)))
		else:
			mesh.visible = false
	_smoke_on = false
	_skid = 0.0
	_refresh_squeal(1.0)
	if live:
		get_tree().create_timer(WRECK_DESPAWN_MAX + 5.0).timeout.connect(_free_wreck_debris)


## Local only (cosmetic, never replicated): the wheel becomes a loose body
## that flies off the hub and rolls to a stop on the street.
func _fling_wheel(mesh: MeshInstance3D, radius: float) -> void:
	var world := WorldRuntime.current
	var host: Node = world.local_fx if world != null and world.local_fx != null else get_parent()
	if host == null:
		mesh.visible = false
		return
	var at := _mesh_world_center(mesh)
	var body := RigidBody3D.new()
	body.name = "WreckWheel"
	body.collision_layer = 0
	body.collision_mask = WRECK_DEBRIS_MASK
	body.mass = 16.0
	var col := CollisionShape3D.new()
	var tyre := CylinderShape3D.new()
	tyre.radius = maxf(radius, 0.12)
	tyre.height = maxf(radius * 0.7, 0.12)
	col.shape = tyre
	# The axle is the car's X: the cylinder's Y turned onto it.
	col.rotation = Vector3(0.0, 0.0, PI * 0.5)
	body.add_child(col)
	host.add_child(body)
	body.global_transform = Transform3D(global_basis.orthonormalized(), at)
	PhysicsUtil.configure_loose_body(body)
	body.reset_physics_interpolation()
	mesh.reparent(body, true)
	mesh.visible = true
	mesh.visibility_range_end = mesh_cull_range * GameConfig.view_scale()
	var out := at - global_position
	out.y = 0.0
	out = out.normalized() if out.length_squared() > 0.0001 else global_basis.x
	body.linear_velocity = out * WHEEL_FLING * randf_range(0.7, 1.15) \
		+ Vector3.UP * WHEEL_FLING * randf_range(0.6, 1.0)
	body.angular_velocity = Vector3(randf_range(-14.0, 14.0), randf_range(-6.0, 6.0), randf_range(-14.0, 14.0))
	_wreck_debris.append(body)


## The body goes back to clean (a respawn, a load, a recycled traffic car).
func _clear_dents() -> void:
	if _dents != null:
		_dents.clear()


func _free_wreck_debris() -> void:
	for body: Node3D in _wreck_debris:
		if is_instance_valid(body):
			body.queue_free()
	_wreck_debris.clear()


## Burnt look the way the paint goes on ([method _retint_mesh]): darkened
## copies of the mesh's own materials, never a foreign override (the PSX
## shader's instance uniforms stay valid).
func _char_mesh(mesh: MeshInstance3D) -> void:
	if mesh == null or mesh.mesh == null:
		return
	for i in mesh.mesh.get_surface_count():
		var mat := mesh.get_surface_override_material(i)
		if mat == null:
			mat = mesh.mesh.surface_get_material(i)
		var next := charred_copy(mat)
		if next != null:
			mesh.set_surface_override_material(i, next)
	if mesh.material_override != null:
		var next := charred_copy(mesh.material_override)
		if next != null:
			mesh.material_override = next


## A darkened copy of [param mat] (null when it can't be tinted).
static func charred_copy(mat: Material) -> Material:
	var std := mat as StandardMaterial3D
	if std != null:
		var copy := std.duplicate() as StandardMaterial3D
		copy.albedo_color = CHAR_TINT
		copy.emission_enabled = false
		return copy
	var shader := mat as ShaderMaterial
	if shader != null:
		var copy := shader.duplicate() as ShaderMaterial
		copy.set_shader_parameter(&"albedo_color", CHAR_TINT)
		copy.set_shader_parameter(&"emission_strength", 0.0)
		return copy
	return null


# --------------------------------------------------------------------------
# Enter / exit
# --------------------------------------------------------------------------

func request_use_panel(player: Player, id: StringName) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		_server_use_panel(player, id)
	else:
		_rpc_use_panel.rpc_id(NetUtil.SERVER_ID, id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_use_panel(id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	var player := NetUtil.player_for_peer(peer)
	if player != null and _in_rpc_reach(player, id):
		_server_use_panel(player, id)


## Server, a client's own request (enter, panel): its body is at the car. The
## prompt path ([method Interactable.server_interact]) checks range itself;
## this is the same rule for the direct RPCs.
func _in_rpc_reach(player: Player, source: StringName = &"door") -> bool:
	if player == null or player.is_dead() or player.is_downed():
		return false
	if is_occupant(player.peer_id):
		return true
	var at := _reach_point(source) if _is_storage_panel(source) else global_position
	return player.global_position.distance_to(at) <= LOCKPICK_REACH


func _server_use_panel(player: Player, id: StringName) -> void:
	if player == null or player.is_ragdolling() or is_wrecked():
		return
	note_touched()
	var panel: _Panel = _panels.get(id)
	if panel == null:
		return
	if panel.kind != &"door":
		# Trunk, van rear doors, sliding door: shut on a locked car. Closing
		# one is always fine; opening it is a lockpick on that panel.
		var opening := _panel_net_target(id) < 0.5
		if opening and not _can_access_trunk(player):
			_offer_lockpick(player, id)
			return
		_set_panel_target(id, 1.0 if opening else 0.0)
		return
	if is_full() or is_occupant(player.peer_id) or player.is_in_vehicle():
		return
	if not net_unlocked:
		_offer_lockpick(player, id)
		return
	_set_panel_target(id, 1.0)
	_server_enter(player, id)


func request_enter(player: Player) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		_server_request_enter(player)
	else:
		_rpc_request_enter.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_enter() -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null and _in_rpc_reach(player):
		_server_request_enter(player)


func _server_request_enter(player: Player) -> void:
	if player == null or player.is_ragdolling() or player.is_in_vehicle() or is_wrecked():
		return
	if is_full() or is_occupant(player.peer_id):
		return
	if not net_unlocked:
		_offer_lockpick(player, &"door")
		return
	var door_id := _nearest_door(player)
	_set_panel_target(door_id, 1.0)
	_server_enter(player, door_id)


## [param strict]: the rider asked (E); the host may refuse when there is no
## room to get out ([method _server_exit]).
func request_exit(player: Player, strict: bool = false) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		_server_exit(player, strict)
	else:
		_rpc_request_exit.rpc_id(NetUtil.SERVER_ID, strict)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_exit(strict: bool = false) -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null:
		_server_exit(player, strict)


func _server_enter(player: Player, door_id: StringName) -> void:
	if player == null or is_full() or is_occupant(player.peer_id) or player.is_in_vehicle():
		return
	if is_wrecked():
		return
	if player.carry != null:
		player.carry.force_drop()
	var as_driver := net_driver == 0
	note_touched()
	if has_meta(&"police_owned"):
		remove_meta(&"police_owned")
		remove_meta(&"quest_no_save")
		_chase_unit = false
	if as_driver:
		if _wanted_chase:
			# Any chase this car was on ends: left empty later, it must not
			# drive off after its old suspect.
			_release_chase_crew()
		else:
			_dump_crew_idle()
		_claim_from_traffic()
		_ever_occupied = true
		_idle_despawn = 0.0
		net_driver = player.peer_id
		last_driver_peer = player.peer_id
	_enter_door = door_id
	_add_occupant(player.peer_id)
	# A map-placed car far from some peer: every peer holds it before the mount.
	NetInterest.publish(self)
	# The station first: a song that ran out while the car stood empty has
	# moved on, and the stereo comes on with the mount.
	if net_radio:
		_server_song_tick(true)
	_rpc_mount.rpc(player.peer_id, get_path(), true, as_driver, Vector3.ZERO, 0.0)
	_rpc_radio_state.rpc(net_radio)
	var captured := door_id
	# The peer id now: the Player may be freed (a disconnect) before the timer.
	var rider_peer := player.peer_id
	get_tree().create_timer(0.4).timeout.connect(func() -> void:
		if is_instance_valid(self) and is_occupant(rider_peer):
			_set_panel_target(captured, 0.0)
	)


## [param strict] (a rider pressing E): when [method pick_exit] finds no spot
## at all (walled in with a roof over the car) the rider stays in and gets
## [constant EXIT_BLOCKED_TEXT]; no other rule (speed, heist, mission, police
## car) ever keeps a rider in. A strict request from a peer this car does not
## list is a stale seat on that peer: it is put out ([method _unseat_stale]).
## Otherwise (a sunk,
## wrecked or moved car, a respawn, a mission) they always get out, on the roof
## when nothing passed.
func _server_exit(player: Player, strict: bool = false) -> void:
	if player == null:
		return
	if not is_occupant(player.peer_id):
		# The rider's E from a seat the host no longer lists (a stale seat on
		# that client): it got nothing back and stayed stuck. Put them out.
		if strict:
			_unseat_stale(player)
		return
	var pick := pick_exit(player)
	if not bool(pick["ok"]):
		if strict:
			_tell_driver(player.peer_id, EXIT_BLOCKED_TEXT, UIManager.ToastKind.WARN)
			return
		var hull := _exit_hull()
		var center: Vector3 = hull["center"]
		pick["pos"] = Vector3(center.x, float(hull["top_y"]) + 0.05, center.z)
	note_touched()
	var as_driver := is_driver(player.peer_id)
	var door_id: StringName = pick["door"]
	if door_id != &"" and _panels.has(door_id):
		_set_panel_target(door_id, 1.0)
	var out: Vector3 = pick["pos"] + Vector3.UP * 0.05
	if bool(pick["ok"]):
		player.note_safe_ground(out)
	var fwd := _world_forward()
	fwd.y = 0.0
	var yaw := rotation.y
	if fwd.length_squared() > 0.0001:
		fwd = fwd.normalized()
		yaw = atan2(-fwd.x, -fwd.z)
	_remove_occupant(player.peer_id)
	if as_driver:
		net_driver = 0
		_speed = 0.0
		_steer = 0.0
		engine_force = 0.0
		brake = brake_force
		steering = 0.0
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		if is_at_pump():
			_tell_driver(player.peer_id, "See Gas Cashier Inside", UIManager.ToastKind.INFO)
	_rpc_mount.rpc(player.peer_id, get_path(), false, as_driver, out, yaw)
	if door_id == &"" or not _panels.has(door_id):
		return
	var leaver_peer := player.peer_id
	get_tree().create_timer(0.45).timeout.connect(func() -> void:
		if is_instance_valid(self) and not is_occupant(leaver_peer):
			_set_panel_target(door_id, 0.0)
	)


## Server: [param peer] left the session while seated here (quit, crash,
## dropped line, or back on a new link: [method Net._retire_stale_account]),
## so nobody asked to get out. Before, the car kept that peer as its driver,
## occupant and multiplayer authority for the rest of the session: nobody
## simulated it, the seat stayed taken, and its owner coming back (a new peer
## id on the same account) could neither get in nor drive it. Off the seat
## list; a driver's car goes back to the host on the last pose it sent
## ([method _apply_authority]) and settles there. Called from
## [method WorldRuntime._on_peer_left]. Smoke `_test_client_car_save`.
func server_release_peer(peer: int) -> void:
	if not NetUtil.is_server(self) or peer <= 0 or not is_occupant(peer):
		return
	var as_driver := is_driver(peer)
	var at := save_transform()
	if as_driver:
		net_driver = 0
		_speed = 0.0
		_steer = 0.0
		engine_force = 0.0
		brake = brake_force
		steering = 0.0
	if multiplayer.multiplayer_peer != null:
		_rpc_mount.rpc(peer, get_path(), false, as_driver, at.origin, at.basis.get_euler().y)
	else:
		_rpc_mount(peer, get_path(), false, as_driver, at.origin, at.basis.get_euler().y)
	_remove_occupant(peer)
	if as_driver:
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		_wake()
		call_deferred(&"_settle_parked")
	print("[Vehicle] %s: peer %d left the session seated here (driver %s); seat freed" % [name, peer, as_driver])


## Server: [param player]'s peer still shows itself seated here but this car
## does not list it (a stale seat: a late sync re-added it after the exit, or
## the exit order was lost). Every peer that holds the car (the rider, and any
## other peer whose copy of the body was left in the seat, hidden), and the
## host's copy if it is still mounted, get out at a checked spot (the roof
## when nothing passes).
func _unseat_stale(player: Player) -> void:
	if player == null or not NetUtil.is_server(self):
		return
	var pick := pick_exit(player)
	var out: Vector3 = pick["pos"]
	if not bool(pick["ok"]):
		var hull := _exit_hull()
		var center: Vector3 = hull["center"]
		out = Vector3(center.x, float(hull["top_y"]) + 0.05, center.z)
	out += Vector3.UP * 0.05
	var yaw := atan2(-_world_forward().x, -_world_forward().z)
	if player.is_in_vehicle() and player.current_vehicle() == self:
		player.unmount_vehicle(out, yaw)
	if multiplayer.multiplayer_peer != null:
		# Broadcast: Godot sends it only to the peers holding this car.
		_rpc_unseat.rpc(player.peer_id, out, yaw)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_unseat(peer: int, out: Vector3, yaw: float) -> void:
	if not NetUtil.from_server(self):
		return
	# Off this peer's own copy of the list too, or the late-occupant pass
	# would seat the body straight back in.
	_remove_occupant(peer)
	var player := NetUtil.player_for_peer(peer)
	if player != null and player.is_in_vehicle() and player.current_vehicle() == self:
		player.unmount_vehicle(out, yaw)


## A client rider whose own copy of [member net_occupants] has not listed it
## for a while asks the host whether it is really seated here.
func request_seat_check(player: Player) -> void:
	if player == null or NetUtil.is_server(self):
		return
	_rpc_seat_check.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_seat_check() -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null and not is_occupant(player.peer_id):
		_unseat_stale(player)


func request_break_lockpick(player: Player) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		_server_break_lockpick(player)
	else:
		_rpc_break_lockpick.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_break_lockpick() -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null:
		_server_break_lockpick(player)


func _server_break_lockpick(player: Player) -> void:
	if player == null or player.inventory == null:
		return
	ItemDB.break_lockpick(player)
	_notify_pick_broke(player.peer_id, ItemDB.lockpicks_left(player))


func _notify_pick_broke(peer: int, left: int) -> void:
	if peer <= 1:
		_on_pick_broke(left)
	else:
		_rpc_pick_broke.rpc_id(peer, left)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_pick_broke(left: int) -> void:
	if not NetUtil.from_server(self):
		return
	_on_pick_broke(left)


## The strip beside the lock shows the picks left; the last one ends the game.
func _on_pick_broke(left: int) -> void:
	LockDock.pick_broke(left)


func request_unlock(player: Player) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		_server_unlock(player)
	else:
		_rpc_unlock.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_unlock() -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	# Only the peer the server handed the dial to ([method _offer_lockpick]).
	if player != null and _lockpick_peer == player.peer_id:
		_server_unlock(player)


func _server_unlock(player: Player) -> void:
	if player == null or is_full() or player.is_ragdolling() or player.is_in_vehicle():
		return
	if is_wrecked():
		return
	if not _in_lockpick_reach(player, _lockpick_target):
		return
	if not has_lockpick(player):
		_tell_driver(player.peer_id, "Hold a lockpick.", UIManager.ToastKind.WARN)
		return
	net_unlocked = true
	_roll_lockpick_fuel()
	_arm_trunk_loot()
	if WorldEvents != null:
		# The cop stop's crime memory: a car broken into.
		WorldEvents.note_crime(player, &"car")
	_witness_theft(player)
	var picked := _lockpick_target
	_lockpick_target = &""
	_lockpick_peer = 0
	if _is_storage_panel(picked):
		# Picked at the trunk or a van door: that panel opens, nobody sits in.
		_claim_from_traffic()
		_set_panel_target(picked, 1.0)
		return
	var door_id := _nearest_door(player)
	_set_panel_target(door_id, 1.0)
	_server_enter(player, door_id)


## Server: the lock gave under [param player]'s pick. Anyone who sees the car
## clocks the theft ([method Npc.note_car_theft]): officers get suspicious
## (then UNDER ARREST), citizens fill their eye and run or call it in.
func _witness_theft(player: Player) -> void:
	if player == null or not is_inside_tree():
		return
	var at := global_position
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc == null or npc.is_dead() or npc.global_position.distance_to(at) > THEFT_WITNESS_RANGE:
			continue
		npc.note_car_theft(player, at, self)


func _offer_lockpick(player: Player, source: StringName = &"") -> void:
	if not _in_lockpick_reach(player, source):
		return
	note_touched()
	_lockpick_target = source
	if not has_lockpick(player):
		_lockpick_peer = 0
		_tell_driver(player.peer_id, "Hold a lockpick.", UIManager.ToastKind.WARN)
		return
	_lockpick_peer = player.peer_id
	if player.peer_id == _local_peer():
		_open_lockpick_ui()
	else:
		_rpc_open_lockpick.rpc_id(player.peer_id, source)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_open_lockpick(source: StringName = &"") -> void:
	if not NetUtil.from_server(self):
		return
	_lockpick_target = source
	_open_lockpick_ui()


## Cars play the spinning dial ([CarLockpickWindow]), not the door pin game.
func _open_lockpick_ui() -> void:
	var window := UIManager.find_window(&"car_lockpick")
	if window == null or not window.has_method("bind_vehicle"):
		UIManager.toast("Nothing to pick.", UIManager.ToastKind.WARN)
		return
	window.call("bind_vehicle", self)
	UIManager.open(&"car_lockpick")


func cancel_lockpick() -> void:
	_lockpick_target = &""
	_lockpick_peer = 0
	if not NetUtil.is_server(self):
		# The dial closed on a client: the host stops counting the pick (cops
		# in sight watch it, [method is_player_lockpicking]).
		_rpc_cancel_lockpick.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_cancel_lockpick() -> void:
	if NetUtil.is_server(self) and _lockpick_peer != 0 and _lockpick_peer == multiplayer.get_remote_sender_id():
		_lockpick_target = &""
		_lockpick_peer = 0


## Botched car lockpick ([CarLockpickWindow]): the horn blares and the lights
## flash for [constant ALARM_SECONDS]. Bystanders nearby panic, and any cop in
## [constant ALARM_COP_RANGE] comes for the picker.
func request_alarm(player: Player) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		_server_alarm(player)
	else:
		_rpc_alarm.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_alarm() -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null:
		_server_alarm(player)


func _server_alarm(player: Player) -> void:
	if player == null or _alarm_left > 0.0 or is_occupied():
		return
	if player.global_position.distance_to(global_position) > LOCKPICK_REACH + 4.0:
		return
	cancel_lockpick()
	_alarm_left = ALARM_SECONDS
	WorldRuntime.report_combat(global_position, &"melee")
	for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
		var cop := node as Node3D
		if cop == null or cop.global_position.distance_to(global_position) > ALARM_COP_RANGE:
			continue
		# A botched break-in is a non-lethal crime: UNDER ARREST.
		for chase: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
			if chase is PoliceChaseDirector:
				(chase as PoliceChaseDirector).mark_arrest(player)
		break
	_alarm_loop()


func _alarm_loop() -> void:
	while _alarm_left > 0.0 and is_inside_tree() and not is_occupied():
		_alarm_lit = not _alarm_lit
		_set_headlights(_alarm_lit)
		if _alarm_lit:
			_broadcast_sfx(_horn_clip(), 0.0, 60.0)
		await get_tree().create_timer(ALARM_BEAT).timeout
		_alarm_left -= ALARM_BEAT
	_alarm_left = 0.0
	_alarm_lit = false
	if is_inside_tree():
		_set_headlights(is_occupied() or _is_traffic())


func is_alarm_on() -> bool:
	return _alarm_left > 0.0


## Server: [param player] has the dial open on this car and still stands at
## the lock (a client that walked off or dropped is not picking).
func is_player_lockpicking(player: Player) -> bool:
	return player != null and _lockpick_peer == player.peer_id and _lockpick_target != &"" \
		and player.global_position.distance_to(_reach_point()) <= LOCKPICK_REACH + 1.0


func lockpick_in_reach(player: Player) -> bool:
	return _in_lockpick_reach(player)


func _in_lockpick_reach(player: Player, source: StringName = &"") -> bool:
	if player == null:
		return false
	return player.global_position.distance_to(_reach_point(source)) <= LOCKPICK_REACH


func _reach_point(source: StringName = &"") -> Vector3:
	var id := source if source != &"" else _lockpick_target
	if _is_storage_panel(id):
		var panel: _Panel = _panels.get(id)
		if panel.node != null:
			return panel.node.global_position
	return global_position


func _enter_verb() -> String:
	if is_full():
		return "Full"
	if net_unlocked:
		return "Ride along" if is_occupied() else "Get in"
	var local := UIManager.local_player as Player
	if local != null and has_lockpick(local):
		return "Lockpick"
	return "Locked"


func _trunk_verb(panel: _Panel) -> String:
	if panel.amount > 0.5:
		return "Close"
	if _can_access_trunk(UIManager.local_player as Player):
		return "Open"
	var local := UIManager.local_player as Player
	if local != null and has_lockpick(local):
		return "Lockpick"
	return "Locked"


## Trunk, van rear doors and sliding door: a car you would have to lockpick
## to get into keeps them shut. Unlocked (picked, owned, a crew / job van, a
## police car its officers left) or with anyone aboard, they open. Read the
## same on every peer ([member net_unlocked] and the occupants are synced), so
## the prompt matches what the host decides.
func _can_access_trunk(_player: Player = null) -> bool:
	return net_unlocked or is_occupied()


## A panel that opens onto storage (not a seat door): the trunk, a van's rear
## doors or its sliding side door.
func _is_storage_panel(id: StringName) -> bool:
	var panel: _Panel = _panels.get(id)
	return panel != null and panel.kind != &"door"


## Server: every storage panel shut (a police car its officers lock again).
func _close_storage_panels() -> void:
	for id: StringName in _panels:
		if _is_storage_panel(id) and _panel_net_target(id) > 0.0:
			_set_panel_target(id, 0.0)


func _tell_driver(peer: int, reason: String, kind: UIManager.ToastKind) -> void:
	if peer <= 1:
		UIManager.toast(reason, kind)
	elif NetUtil.can_see(self, peer):
		_notify_driver.rpc_id(peer, reason, int(kind))


@rpc("any_peer", "call_remote", "reliable")
func _notify_driver(reason: String, kind: int) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(reason, kind as UIManager.ToastKind)


## Only the body and its pose stream follow the driver. Everything under the
## car (cargo bay, trunk, door prompts, ServerSync) stays the server's, so the
## server's attach and prompt RPCs still land while a client drives.
func _apply_authority(peer: int) -> void:
	var owner_peer := peer if peer > 0 else NetUtil.SERVER_ID
	# A new owner is a new pose stream. Taking the car back (the driver got
	# out), start from the newest pose they sent, not the delayed one shown.
	var latest := global_transform
	if _snapshots != null and not _snapshots.is_empty():
		latest = _snapshots.newest()
	_stop_snapshots()
	set_multiplayer_authority(owner_peer, false)
	var pose_sync := get_node_or_null(^"Sync") as MultiplayerSynchronizer
	if pose_sync != null:
		pose_sync.set_multiplayer_authority(owner_peer, false)
		_gate_pose_sync(pose_sync, owner_peer)
		_retrack_server_sync()
	if is_multiplayer_authority() and not latest.is_equal_approx(global_transform):
		global_transform = latest
		reset_physics_interpolation()
	_sync_simulation()
	_reset_remote_wheels()
	_reset_drift()
	if is_occupied():
		_wake()


## Server: an authority change re-registers a synchronizer at the end of its
## node's list, and a late joiner's spawn state is written in that order but
## read in scene order (Sync, then ServerSync): after a client drove, the
## joiner read ServerSync's bytes as Sync's (engine error, garbage driver,
## doors, occupants, wreck). Re-registering ServerSync right after Sync keeps
## the server's order the scene's.
func _retrack_server_sync() -> void:
	if not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	var server_sync := get_node_or_null(^"ServerSync") as MultiplayerSynchronizer
	if server_sync == null:
		return
	server_sync.set_multiplayer_authority(NetUtil.SERVER_ID + 1, false)
	server_sync.set_multiplayer_authority(NetUtil.SERVER_ID, false)


## A client driver's pose Sync streams only to the server and to peers that
## said they hold this car ([method _rpc_have_car]), the same handshake as a
## player's own movement (see Player._gate_movement_sync): a car spawned at
## runtime could otherwise never move on a peer that joined while it was
## being driven.
func _gate_pose_sync(pose_sync: MultiplayerSynchronizer, owner_peer: int) -> void:
	if multiplayer.multiplayer_peer == null:
		return
	if owner_peer == NetUtil.SERVER_ID:
		pose_sync.public_visibility = true
		return
	if owner_peer == multiplayer.get_unique_id():
		pose_sync.set_visibility_for(NetUtil.SERVER_ID, true)
		pose_sync.public_visibility = false
		return
	if NetUtil.is_server(self):
		return
	for wait: float in DRIVER_ANNOUNCE_DELAYS:
		get_tree().create_timer(wait).timeout.connect(_announce_car_held.bind(owner_peer))


func _announce_car_held(driver: int) -> void:
	if not is_inside_tree() or multiplayer.multiplayer_peer == null:
		return
	if get_multiplayer_authority() != driver or not multiplayer.get_peers().has(driver):
		return
	_rpc_have_car.rpc_id(driver)


## Driver: [param sender] holds this car; stream the pose to it.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_have_car() -> void:
	if multiplayer.multiplayer_peer == null or get_multiplayer_authority() != multiplayer.get_unique_id():
		return
	var from := multiplayer.get_remote_sender_id()
	var pose_sync := get_node_or_null(^"Sync") as MultiplayerSynchronizer
	if pose_sync != null and from > 0 and not pose_sync.get_visibility_for(from):
		pose_sync.set_visibility_for(from, true)


@rpc("any_peer", "call_local", "reliable")
func _rpc_mount(peer: int, vehicle_path: NodePath, seated: bool, as_driver: bool, exit_pos: Vector3, exit_yaw: float) -> void:
	if not NetUtil.from_server(self):
		return
	if seated:
		_add_occupant(peer)
		if as_driver:
			# Clients: the ServerSync copy of net_driver trails this call.
			net_driver = peer
			last_driver_peer = peer
			_apply_authority(peer)
			add_to_group(&"Player_car")
	else:
		_remove_occupant(peer)
		if as_driver:
			# Waiting on the synced net_driver here left every client with the
			# old driver as authority, which then dropped the server's cargo
			# attach RPCs (props hanging in the air where the van was).
			net_driver = 0
			_apply_authority(NetUtil.SERVER_ID)
		if occupant_count() == 0:
			remove_from_group(&"Player_car")
			if not as_driver:
				_apply_authority(NetUtil.SERVER_ID)
	_set_headlights(is_occupied())
	_refresh_enter_volume()
	_play_boarding_audio(seated, as_driver)
	var player := NetUtil.player_for_peer(peer)
	if player != null:
		if seated:
			player.mount_vehicle(self, as_driver)
		else:
			player.unmount_vehicle(exit_pos, exit_yaw)
	var _ignore := vehicle_path


# --------------------------------------------------------------------------
# Trunk storage
# --------------------------------------------------------------------------

## The trunk is a physical [StorageVolume] (`TrunkStorage` in the car scene):
## props thrown in while the lid is up sleep and ride with the car. The old
## slot [Inventory] only survives to migrate saves made before that.
func _bind_trunk() -> void:
	inventory = get_node_or_null(^"Inventory") as Inventory
	if inventory != null:
		# Not shared in the car scenes, so a client copy never asks the host
		# for these slots in its _ready (a car the host just freed made that an
		# RPC to a missing node); placed hand-backs carry them.
		inventory.shared = true
		inventory.slot_count = trunk_slots
		inventory._ensure_size(trunk_slots)
	var trunk := trunk_storage()
	if trunk != null:
		trunk.open_check = func() -> bool: return net_trunk > 0.5
		# The body is hollow: a wall between trunk and cabin, a floor out to
		# the bumper (runs after _bind_chassis adopted the hull shapes).
		if trunk.cabin_wall:
			trunk.add_cabin_wall(trunk.transform.affine_inverse() * _exit_body_box())


func trunk_storage() -> StorageVolume:
	return get_node_or_null(^"TrunkStorage") as StorageVolume


## Server: the lock gave under a pick. A stranger's civilian car now has
## something in its trunk, rolled the first time the trunk opens
## ([method _roll_trunk_loot]); a car broken into before keeps its state.
func _arm_trunk_loot() -> void:
	if _trunk_loot == TRUNK_LOOT_NONE and TrunkLoot.applies(self):
		_trunk_loot = TRUNK_LOOT_ARMED


## Server, the trunk opening: an armed car rolls [TrunkLoot] once onto its
## loot sockets. Bought or made a job car since the pick: nothing.
func _roll_trunk_loot() -> void:
	if _trunk_loot != TRUNK_LOOT_ARMED or not NetUtil.is_server(self):
		return
	if not TrunkLoot.applies(self):
		_trunk_loot = TRUNK_LOOT_DONE
		return
	if TrunkLoot.fill(self):
		_trunk_loot = TRUNK_LOOT_DONE


func _bind_cargo() -> void:
	var cargo := get_node_or_null(^"CargoBay")
	if cargo == null or not cargo.has_method("setup"):
		return
	cargo.call("setup", self)


func _restore_pending_cargo() -> void:
	if not NetUtil.is_server(self):
		_pending_cargo.clear()
		_pending_trunk.clear()
		return
	var cargo := get_node_or_null(^"CargoBay")
	if cargo != null:
		if cargo.has_method("restore_from_save") and not _pending_cargo.is_empty():
			cargo.call("restore_from_save", _pending_cargo)
		if cargo.has_method("catch_overlaps"):
			cargo.call("catch_overlaps")
	_pending_cargo.clear()
	var trunk := trunk_storage()
	if trunk != null:
		if not _pending_trunk.is_empty():
			trunk.restore_from_save(_pending_trunk)
		trunk.catch_overlaps()
	_pending_trunk.clear()


func _local_peer() -> int:
	var local := UIManager.local_player as Player
	if local != null:
		return local.peer_id
	return 1




## Where the save puts the car: the newest pose its driver sent while another
## peer drives it (a client's car on the host), else the body as it stands.
## The host's drawn copy of a client-driven car is played back behind the
## driver and holds still whenever the host's tree is paused (the host's own
## character creator); saving that put the car back where the client got in.
func save_transform() -> Transform3D:
	if _snapshots != null and not _snapshots.is_empty():
		return _snapshots.newest()
	if net_driver != 0 and multiplayer.multiplayer_peer != null and not is_multiplayer_authority():
		return Transform3D(Basis.from_euler(Vector3(0.0, net_yaw, 0.0)), net_position)
	return global_transform


func to_save_state() -> Dictionary:
	var pose := save_transform()
	# "pos" is global, "yaw" the local rotation ([method _apply_saved_pose]).
	var yaw := rotation.y
	if pose != global_transform:
		var parent := get_parent_node_3d()
		yaw = (parent.global_basis.inverse() * pose.basis if parent != null else pose.basis).get_euler().y
	var data := {
		"unlocked": net_unlocked,
		"pos": [pose.origin.x, pose.origin.y, pose.origin.z],
		"yaw": yaw,
		"van_door": net_van_door_left,
		"trunk_l": net_trunk_l,
		"trunk_r": net_trunk_r,
		"fuel": net_fuel,
		"horn": _HORN_IDS.find(_horn_clip()),
		"paint": paint_path,
	}
	if _blast_hp < BLAST_HEALTH:
		data["blast_hp"] = _blast_hp
	if net_owned:
		data["owned"] = true
		if not net_buyer.is_empty():
			data["buyer"] = net_buyer
			data["buyer_name"] = net_buyer_name
	if not net_mods.is_empty():
		data["mods"] = CarModCatalog.decode(net_mods)
	var trunk := trunk_storage()
	if trunk != null:
		data["trunk"] = trunk.to_save_array()
	if _trunk_loot != TRUNK_LOOT_NONE:
		data["trunk_loot"] = _trunk_loot
	var cargo := get_node_or_null(^"CargoBay")
	if cargo != null and cargo.has_method("to_save_array"):
		data["cargo"] = cargo.call("to_save_array")
	return data


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row := data as Dictionary
	net_unlocked = bool(row.get("unlocked", false))
	net_owned = bool(row.get("owned", false))
	_trunk_loot = clampi(int(row.get("trunk_loot", TRUNK_LOOT_NONE)), TRUNK_LOOT_NONE, TRUNK_LOOT_DONE)
	net_buyer = str(row.get("buyer", "")) if net_owned else ""
	net_buyer_name = str(row.get("buyer_name", "")) if net_owned else ""
	net_fuel = clampf(float(row.get("fuel", 1.0)), 0.0, 1.0)
	_blast_hp = clampf(float(row.get("blast_hp", BLAST_HEALTH)), 1.0, BLAST_HEALTH)
	if row.has("horn"):
		var horn_index := clampi(int(row["horn"]), 0, _HORN_IDS.size() - 1)
		_horn_id = _HORN_IDS[horn_index]
	var saved_paint := str(row.get("paint", ""))
	if not saved_paint.is_empty():
		paint_path = saved_paint
	var saved_mods: Variant = row.get("mods", {})
	net_mods = CarModCatalog.encode(CarModCatalog.clean(self, saved_mods if saved_mods is Dictionary else {}))
	net_van_door_left = float(row.get("van_door", 0.0))
	net_trunk_l = float(row.get("trunk_l", 0.0))
	net_trunk_r = float(row.get("trunk_r", 0.0))
	snap_panels()
	if row.has("pos"):
		_apply_saved_pose(_vec3_from_save(row.get("pos")), float(row.get("yaw", rotation.y)))
	var cargo_rows: Variant = row.get("cargo", [])
	_pending_cargo = cargo_rows if typeof(cargo_rows) == TYPE_ARRAY else []
	# Trunk props, or the old trunk slot list from before trunks were physical.
	var trunk_rows: Variant = row.get("trunk", row.get("slots", []))
	_pending_trunk = trunk_rows if typeof(trunk_rows) == TYPE_ARRAY else []
	if get_node_or_null(^"CargoBay") != null or trunk_storage() != null:
		call_deferred("_restore_pending_cargo")


func reset_for_new_game() -> void:
	net_unlocked = start_unlocked
	net_owned = false
	_trunk_loot = TRUNK_LOOT_NONE
	net_buyer = ""
	net_buyer_name = ""
	net_fuel = 1.0
	_blast_hp = BLAST_HEALTH
	_fuel_empty_told = false
	_fuel_rolled = false
	_horn_id = &""
	net_mods = ""
	net_van_door_left = 0.0
	net_trunk_l = 0.0
	net_trunk_r = 0.0
	snap_panels()
	_apply_saved_pose(_home_xform.origin, _home_xform.basis.get_euler().y)
	_pending_cargo.clear()
	_pending_trunk.clear()
	var cargo := get_node_or_null(^"CargoBay")
	if cargo != null and cargo.has_method("clear_stowed"):
		cargo.call("clear_stowed")
	var trunk := trunk_storage()
	if trunk != null:
		trunk.clear_stowed()
	if not NetUtil.is_server(self) or inventory == null:
		return
	inventory.clear()


## Server: park this car somewhere else (the tutorial van goes back to the
## Kastel HQ yard after a failed first heist). Anyone still aboard is put out
## first, then the car is dropped at `at` facing `yaw` and left to settle.
func relocate_to(at: Vector3, yaw: float) -> void:
	if not NetUtil.is_server(self):
		return
	var riders := net_occupants.duplicate()
	for peer in riders:
		var rider := NetUtil.player_for_peer(int(peer))
		if rider != null:
			_server_exit(rider)
		else:
			_remove_occupant(int(peer))
	if net_driver != 0:
		net_driver = 0
	_apply_saved_pose(at, yaw)
	# Also brings a dormant car back to its tick (a script wake sends no signal).
	_wake()


## Server: stand the car on the floor under [param at] with its tyres on it
## instead of dropping it from above. Call once it is in the tree (the wheels
## are built in _ready).
func park_on_ground(at: Vector3, yaw: float) -> void:
	if not NetUtil.is_server(self) or not is_inside_tree():
		return
	var floor_y := at.y
	var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 2.0, at + Vector3.DOWN * 4.0, 1)
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		floor_y = (hit["position"] as Vector3).y
	relocate_to(Vector3(at.x, floor_y + ground_clearance() + 0.02, at.z), yaw)
	_settle_parked()


## Height of the body origin over the floor when the car stands on its tyres
## (suspension at rest), or on its hull if the hull hangs lower.
func ground_clearance() -> float:
	var low := INF
	for row: Dictionary in _wheels:
		var wheel := row["node"] as VehicleWheel3D
		if wheel != null and is_instance_valid(wheel):
			# Where the physics puts a hanging wheel: rest length under its hub.
			# With physics interpolation on, the engine moves the wheel node itself
			# every rendered frame (the drawn suspension), and on a fresh spawn the
			# node read a pose metres off (a van parked 4 m up on 2 tyres), so the
			# hub as bound is used instead.
			var wheel_y := wheel.position.y
			if is_physics_interpolated_and_enabled():
				wheel_y = (row.get("hub", wheel.position) as Vector3).y - wheel.wheel_rest_length
			low = minf(low, wheel_y - wheel.wheel_rest_length - float(row["radius"]))
	for child: Node in get_children():
		var col := child as CollisionShape3D
		if col == null or col.disabled or col.shape == null:
			continue
		var debug := col.shape.get_debug_mesh()
		if debug == null:
			continue
		low = minf(low, (col.transform * debug.get_aabb()).position.y)
	return -low if low != INF else 0.0


## Any tyre touching the ground right now.
func _any_wheel_down() -> bool:
	for row: Dictionary in _wheels:
		var wheel := row["node"] as VehicleWheel3D
		if wheel != null and is_instance_valid(wheel) and wheel.is_in_contact():
			return true
	return _wheels.is_empty()


func _apply_saved_pose(at: Vector3, yaw: float) -> void:
	_clear_dents()
	global_position = at
	rotation = Vector3(0.0, yaw, 0.0)
	reset_physics_interpolation()
	net_position = at
	net_yaw = yaw
	net_pitch = 0.0
	net_roll = 0.0
	_speed = 0.0
	_steer = 0.0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	engine_force = 0.0
	brake = 0.0


func _vec3_from_save(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	if typeof(value) != TYPE_ARRAY:
		return Vector3.ZERO
	var a: Array = value
	if a.size() < 3:
		return Vector3.ZERO
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


# --------------------------------------------------------------------------
# Panels
# --------------------------------------------------------------------------

## Server: swing the van's side door and both rear doors open (or shut).
func server_open_cargo(open: bool = true) -> void:
	if not NetUtil.is_server(self):
		return
	for id: StringName in [&"VanDoor_Left", &"Trunk_L", &"Trunk_R"]:
		if _panels.has(id):
			_set_panel_target(id, 1.0 if open else 0.0)


func _set_panel_target(id: StringName, target: float) -> void:
	match id:
		&"Door_FL":
			net_door_fl = target
		&"Door_FR":
			net_door_fr = target
		&"Trunk":
			net_trunk = target
			if target > 0.5:
				_roll_trunk_loot()
		&"VanDoor_Left":
			net_van_door_left = target
		&"Trunk_L":
			net_trunk_l = target
		&"Trunk_R":
			net_trunk_r = target
	# A dormant car's panels only swing once it ticks again.
	_leave_dormant()
	var panel: _Panel = _panels.get(id)
	if panel == null or panel.kind == &"door":
		return
	if panel.amount < 0.05 and target > 0.5:
		Sfx.play_at(&"ui_open", self, -14.0, 0.7)
	elif panel.amount > 0.95 and target < 0.5:
		Sfx.play_at(&"ui_close", self, -14.0, 0.65)


## Every panel straight onto its synced target, no swing, posed from its
## authored rest like every tick: a copy that missed the swings (a load, a
## client's parked copy handed back) shows the car as it is now.
func snap_panels() -> void:
	for id: StringName in _panels:
		var panel: _Panel = _panels[id]
		var target := _panel_net_target(id)
		if panel.kind == &"anim_door":
			_tick_anim_panel(panel, target, 999.0)
			continue
		panel.amount = target
		panel.applied = target
		panel.node.rotation = panel.rest + panel.axis * deg_to_rad(panel.open_degrees) * target
	# Prompts and storage volumes catch up on the next panel tick.
	_panels_resting = false


func _tick_panels(delta: float) -> void:
	var rate := 1.0 / maxf(panel_seconds, 0.08)
	# Prompt text only matters on the panel being aimed at; the rest are
	# rebuilt a few times a second (enabled flags, verbs after a seat change).
	_prompt_wait -= delta
	var all_prompts := _prompt_wait <= 0.0
	if all_prompts:
		_prompt_wait = PROMPT_REFRESH
	elif _panels_resting and _viewer_dist > PROMPT_RANGE \
			and _panel_targets_key() == _panels_rest_key:
		# Nothing swinging and nothing the local view could aim at.
		return
	var moving := false
	for id: StringName in _panels:
		var panel: _Panel = _panels[id]
		var target := _panel_net_target(id)
		moving = moving or panel.amount != target
		var prompt := all_prompts or (panel.interact != null and panel.interact.is_focused())
		if panel.kind == &"anim_door":
			_tick_anim_panel(panel, target, delta)
			if prompt:
				_refresh_panel_prompt(panel)
			continue
		panel.amount = move_toward(panel.amount, target, rate * delta)
		if panel.amount != panel.applied:
			panel.applied = panel.amount
			var extra := panel.axis * deg_to_rad(panel.open_degrees) * panel.amount
			panel.node.rotation = panel.rest + extra
			prompt = true
		if prompt:
			_refresh_panel_prompt(panel)
	_panels_resting = not moving
	_panels_rest_key = _panel_targets_key()
	if moving:
		# Trunk and cargo volumes read the panel targets; they idle until told.
		for volume: StorageVolume in _stow_volumes:
			volume.wake()
	if all_prompts or moving or (_enter_area != null and _enter_area.is_focused()):
		_refresh_enter_volume()


## Changes whenever any panel target does (targets are 0..1 each).
func _panel_targets_key() -> float:
	return net_door_fl + net_door_fr * 2.0 + net_trunk * 4.0 + net_trunk_l * 8.0 \
		+ net_trunk_r * 16.0 + net_van_door_left * 32.0


func _tick_anim_panel(panel: _Panel, target: float, delta: float) -> void:
	if panel.node == null or panel.anim_player == null or panel.anim_name == &"":
		return
	var ap := panel.anim_player
	if not ap.has_animation(panel.anim_name):
		return
	var anim := ap.get_animation(panel.anim_name)
	var span := anim.length if anim != null else panel_seconds
	var rate := 1.0 / maxf(span, 0.08)
	panel.amount = move_toward(panel.amount, target, rate * delta)
	if panel.amount == panel.applied:
		return
	panel.applied = panel.amount
	var sampled := _anim_position_at(anim, panel.node, span * panel.amount)
	panel.node.transform = panel.rest_xform
	panel.node.position = panel.rest_xform.origin + (sampled - panel.anim_origin)


func _panel_net_target(id: StringName) -> float:
	match id:
		&"Door_FL":
			return net_door_fl
		&"Door_FR":
			return net_door_fr
		&"Trunk":
			return net_trunk
		&"VanDoor_Left":
			return net_van_door_left
		&"Trunk_L":
			return net_trunk_l
		&"Trunk_R":
			return net_trunk_r
	return 0.0


func _refresh_panel_prompt(panel: _Panel) -> void:
	if panel.interact == null:
		return
	if panel.kind == &"trunk":
		panel.interact.verb = _trunk_verb(panel)
		panel.interact.display_name = "Trunk"
		# A locked lid does not bounce on a refused E.
		panel.interact.punch_on_interact = panel.amount > 0.5 or _can_access_trunk()
		return
	if panel.kind == &"anim_door" or panel.kind == &"cargo_door":
		panel.interact.enabled = true
		panel.interact.verb = _trunk_verb(panel)
		if panel.kind == &"cargo_door":
			panel.interact.display_name = "Left Trunk" if panel.id == &"Trunk_L" else "Right Trunk"
		else:
			panel.interact.display_name = "Door"
		return
	# Seat doors stay enabled on every peer: who may use one is per player
	# ([method _seat_door_usable]). A flag cleared for the local occupant also
	# made the host's server copy refuse a client's E while the host sat inside.
	panel.interact.enabled = true
	panel.interact.verb = _enter_verb()
	panel.interact.display_name = display_name


# --------------------------------------------------------------------------
# Wheels / FX
# --------------------------------------------------------------------------

## The one switch for how a car is drawn: the body model and the four wheels
## (which hang off VehicleWheel3D children, outside the model) show or hide
## together.
func _show_body(show: bool) -> void:
	_mesh_shown = show
	if _model != null and _model.visible != show:
		_model.visible = show
		if show:
			_redraw_model()
	for row: Dictionary in _wheels:
		var node := row.get("node") as VehicleWheel3D
		if node != null and is_instance_valid(node) and node.visible != show:
			node.visible = show


## The engine keeps no drawn (interpolated) poses inside a hidden branch. A
## car that moved while its model was hidden (culled while the crew was away
## on a job and taken back to the yard on a wipe, hidden whole under the
## HEIST COMPLETE summary, a client's parked copy handed back somewhere else)
## kept the old ones under the model: the body drew where it is, but a door
## or trunk that swung later was drawn where the car had been, turned the way
## it faced then, until the car itself moved. Rewriting the model's transform
## redraws the whole branch from the drawn body; the reset stops it sliding.
## The panels' own local poses were never wrong.
func _redraw_model() -> void:
	if _model == null or not _model.is_inside_tree() or not _model.is_visible_in_tree():
		return
	_model.transform = _model.transform
	if _model.is_physics_interpolated_and_enabled():
		_model.reset_physics_interpolation()


## With physics interpolation on, VehicleBody3D places every wheel node each
## rendered frame from world poses it records in its own physics step. A body
## that does not step keeps stale poses there (never stepped: the world
## origin): a client's frozen copy, the server's frozen culled traffic, a fresh
## spawn before its first tick, a car just teleported. Its wheels then draw
## metres from the body, often with the body culled: four wheels floating in
## the street. So the engine draws them only while this peer simulates the
## body (authority, not frozen); otherwise the wheel nodes keep their pose
## under the body (remote cars spin them in [method _tick_wheel_fx]). Handing
## them back takes two ticks ([param from_tick]): a reset queues fresh wheel
## poses for the body's next physics step, and once that step has run
## ([method _integrate_forces]) the engine draws again. An awake flag is not
## proof of a step (a parked car handed back by NetInterest re-enters the
## space asleep), so a car at rest keeps its wheels on the hubs it was built
## with until Jolt moves it.
func _refresh_wheel_owner(from_tick: bool = false) -> void:
	var can := is_physics_interpolated_and_enabled() and is_multiplayer_authority() \
		and not freeze and is_inside_tree()
	if can and _engine_wheels:
		if not is_processing_internal():
			set_process_internal(true)
		return
	if not can:
		_wheel_reset_frame = -1
	elif from_tick:
		if _wheel_reset_frame >= 0 and _stepped_frame >= _wheel_reset_frame:
			_wheel_reset_frame = -1
			_engine_wheels = true
			set_process_internal(true)
			return
		if _wheel_reset_frame < 0 and not sleeping:
			_wheel_handover = true
			reset_physics_interpolation()
			_wheel_handover = false
			_wheel_reset_frame = Engine.get_physics_frames()
	_engine_wheels = false
	if not is_processing_internal():
		return
	set_process_internal(false)
	# Back on their hubs: what the engine last wrote may be from a stale pose.
	for row: Dictionary in _wheels:
		var node := row.get("node") as VehicleWheel3D
		if node != null and is_instance_valid(node):
			node.transform = Transform3D(Basis.IDENTITY, row.get("hub", node.position) as Vector3)
	_wheel_steer_shown = 0.0


## Jolt stepped this body (called inside the step, active bodies only): the
## proof [method _refresh_wheel_owner] waits for.
func _integrate_forces(_state: PhysicsDirectBodyState3D) -> void:
	_stepped_frame = Engine.get_physics_frames()


func _tick_wheel_fx(delta: float) -> void:
	if is_multiplayer_authority():
		return
	if not _mesh_shown or not _wheels_seen:
		_wheel_prev_ready = false
		return
	var along := _remote_wheel_along()
	var steer_yaw := _steer * _force_sign
	# Standing still with the wheels already turned: nothing to write.
	if along == 0.0 and absf(steer_yaw - _wheel_steer_shown) < 0.0005:
		return
	_wheel_steer_shown = steer_yaw
	for wheel: Dictionary in _wheels:
		var mesh := wheel.get("mesh") as MeshInstance3D
		var node := wheel.get("node") as VehicleWheel3D
		if mesh == null or not is_instance_valid(mesh):
			continue
		var radius := maxf(float(wheel.get("radius", 0.32)), 0.08)
		var spin: float = float(wheel.get("spin", 0.0)) + along / radius * delta
		wheel["spin"] = spin
		if node != null and is_instance_valid(node):
			node.rotation.y = steer_yaw if bool(wheel.get("steer", false)) else 0.0
		var rest: Transform3D = wheel.get("rest", mesh.transform)
		mesh.transform = rest.rotated_local(Vector3.RIGHT, spin)


func _remote_wheel_along() -> float:
	var along := _speed
	if not _wheel_prev_ready:
		_wheel_prev_pos = global_position
		_wheel_prev_ready = true
		return along
	var moved := global_position - _wheel_prev_pos
	_wheel_prev_pos = global_position
	moved.y = 0.0
	if moved.length_squared() < 0.00002:
		return 0.0
	return along * signf(_world_forward().dot(moved))


func _reset_remote_wheels() -> void:
	_wheel_prev_ready = false
	_wheel_steer_shown = 0.0
	for wheel: Dictionary in _wheels:
		var node := wheel.get("node") as VehicleWheel3D
		if node != null and is_instance_valid(node):
			node.rotation = Vector3.ZERO
		var mesh := wheel.get("mesh") as MeshInstance3D
		if mesh == null or not is_instance_valid(mesh):
			continue
		if wheel.has("rest"):
			mesh.transform = wheel["rest"]
		wheel["spin"] = 0.0


func _refresh_brake_smoke(allow: bool = true) -> void:
	# Brakes at speed, or the rear sliding sideways (_skid, every peer).
	var on := allow and _mesh_shown and ((net_braking and _speed > 1.6) or _skid > 0.12)
	# Off and already off: no per-wheel work (most cars, most ticks).
	if not on and not _smoke_on:
		return
	_smoke_on = on
	var ratio := maxf(clampf(_speed / maxf(max_speed, 0.01), 0.35, 1.0), _skid)
	for wheel: Dictionary in _wheels:
		var fx := wheel.get("smoke") as GPUParticles3D
		if fx == null or not is_instance_valid(fx):
			continue
		var node := wheel.get("node") as VehicleWheel3D
		if node != null:
			var at := node.global_position
			at.y = global_position.y + 0.04
			fx.global_position = at
		fx.emitting = on
		if on:
			fx.amount_ratio = ratio


func _request_sparks(at: Vector3, normal: Vector3, strength: float) -> void:
	if not is_multiplayer_authority():
		return
	if strength < 0.6:
		return
	var now := Time.get_ticks_msec()
	if now < _spark_cool_msec:
		return
	_spark_cool_msec = now + 80
	_play_sparks(at, normal, strength)
	_shake_driver(clampf(0.08 + strength / maxf(max_speed, 0.01) * 0.12, 0.08, 0.2))
	if multiplayer.multiplayer_peer != null:
		_rpc_sparks.rpc(at, normal, strength)


func _shake_driver(amount: float) -> void:
	if net_driver == 0 or amount <= 0.0:
		return
	var now := Time.get_ticks_msec()
	if now < _shake_cool_msec:
		return
	_shake_cool_msec = now + 180
	var player := NetUtil.player_for_peer(net_driver)
	if player == null or not player.is_local or player.head == null:
		return
	player.head.add_trauma(amount)


## The crash clip of this car hitting something solid, at [param at] (world),
## on this machine only: every peer plays its own from the hit it saw
## ([method VehicleDents.body_hit] / [method VehicleDents.strike]: the
## simulating machine's contact, a streamed speed drop elsewhere), so no RPC.
## [param strength] 0..1 picks the volume in [constant IMPACT_DB] (plus
## [param trim_db]), the pitch is random in [constant IMPACT_PITCH]. Null
## inside the car's [constant IMPACT_COOL_MSEC] or when the same crash already
## sounded here ([constant IMPACT_MERGE_MSEC]).
func play_impact(at: Vector3, strength: float, trim_db: float = 0.0) -> AudioStreamPlayer3D:
	var now := Time.get_ticks_msec()
	if now < _impact_cool_msec or not at.is_finite() or not is_inside_tree():
		return null
	_impact_cool_msec = now + IMPACT_COOL_MSEC
	if now < _impact_last_msec + IMPACT_MERGE_MSEC \
			and at.distance_squared_to(_impact_last_at) < IMPACT_MERGE_REACH * IMPACT_MERGE_REACH:
		return null
	_impact_last_msec = now
	_impact_last_at = at
	var voice := Sfx.play_at(IMPACT_SOUND, self, lerpf(IMPACT_DB.x, IMPACT_DB.y, clampf(strength, 0.0, 1.0)) + trim_db,
		randf_range(IMPACT_PITCH.x, IMPACT_PITCH.y), IMPACT_RANGE, IMPACT_UNIT)
	if voice != null:
		# Stays at the contact while the car drives on.
		voice.top_level = true
		voice.global_position = at
		voice.add_to_group(IMPACT_GROUP)
	return voice


## Takes the car's `car_impact` slot without a sound: what it just hit plays
## its own clip (a knocked lamp's `pole_impact`).
func mute_impact() -> void:
	_impact_cool_msec = Time.get_ticks_msec() + IMPACT_COOL_MSEC


## Crash shake for the local player riding this car, on whichever machine
## saw the hit ([method VehicleDents.strike], [method Knockable.knock_over]):
## the driver in full, a passenger at half. Through [method HeadMotion.add_trauma],
## so the Camera shake setting scales it. Callers gate it to real hits.
func shake_riders(amount: float) -> void:
	if amount <= 0.0:
		return
	var local := UIManager.local_player as Player
	if local == null or local.head == null or local.occupied_vehicle() != self:
		return
	# The weaker spark shake of the same hit does not stack on top.
	_shake_cool_msec = Time.get_ticks_msec() + 180
	local.head.add_trauma(amount if local.peer_id == net_driver else amount * PASSENGER_SHAKE)


@rpc("any_peer", "call_remote", "unreliable")
func _rpc_sparks(at: Vector3, normal: Vector3, strength: float) -> void:
	if multiplayer.multiplayer_peer != null:
		# From whoever simulates the car: its driver, or the server for
		# traffic, cruisers and parked cars (net_driver 0).
		var sender := multiplayer.get_remote_sender_id()
		if sender != 0 and sender != NetUtil.SERVER_ID and sender != net_driver:
			return
	if not at.is_finite() or not normal.is_finite():
		return
	_play_sparks(at, normal, strength)


func _play_sparks(at: Vector3, normal: Vector3, strength: float) -> void:
	var host := get_parent()
	if host == null:
		host = self
	var n := normal
	n.y = 0.0
	if n.length_squared() < 0.0001:
		n = -_world_forward()
	if n.length_squared() > 0.0001:
		n = n.normalized()
	else:
		n = Vector3.UP
	var ratio := clampf(strength / maxf(max_speed, 0.01), 0.4, 1.0)
	var root := Node3D.new()
	root.name = "ImpactSparks"
	root.add_to_group(&"vehicle_spark")
	host.add_child(root)
	root.global_position = at + n * 0.12
	var up := Vector3.UP
	if absf(n.dot(up)) > 0.92:
		up = Vector3.FORWARD
	root.look_at(root.global_position + n, up)
	var dust := _make_spark_cpu(clampi(int(22.0 + strength * 2.0), 24, 48), 0.28, ratio)
	root.add_child(dust)
	dust.emitting = true
	_spawn_spark_shards(root, ratio)
	get_tree().create_timer(0.4).timeout.connect(func() -> void:
		if is_instance_valid(root):
			root.queue_free()
	)


## Builds every shared spark material now ([member _spark_mats]), so the
## first scrape of the session does not compile their shader mid-play.
## [WorldRuntime] calls it during the load.
static func warm_spark_looks() -> void:
	for step in SPARK_HEAT_STEPS + 1:
		_spark_material(float(step) / SPARK_HEAT_STEPS).get_rid()


static func _spark_material(hot: float) -> StandardMaterial3D:
	var step := clampi(roundi(clampf(hot, 0.0, 1.0) * SPARK_HEAT_STEPS), 0, SPARK_HEAT_STEPS)
	var shared: StandardMaterial3D = _spark_mats.get(step)
	if shared != null:
		return shared
	hot = float(step) / SPARK_HEAT_STEPS
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED
	mat.disable_fog = true
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.85, 0.3)
	mat.emission_energy_multiplier = lerpf(3.0, 6.0, hot)
	mat.albedo_color = Color(2.4, 1.8, 0.7, 1.0)
	_spark_mats[step] = mat
	return mat


func _make_spark_cpu(count: int, life: float, hot: float) -> CPUParticles3D:
	var fx := CPUParticles3D.new()
	fx.amount = count
	fx.lifetime = life
	fx.one_shot = true
	fx.explosiveness = 1.0
	fx.randomness = 0.6
	fx.local_coords = true
	fx.emitting = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fx.extra_cull_margin = 10.0
	if _spark_dust_mesh == null:
		_spark_dust_mesh = BoxMesh.new()
		_spark_dust_mesh.size = Vector3(0.012, 0.012, 0.03)
	fx.mesh = _spark_dust_mesh
	fx.material_override = _spark_material(hot)
	fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	fx.emission_sphere_radius = 0.03
	fx.direction = Vector3(0.0, 0.25, -1.0)
	fx.spread = 48.0
	fx.gravity = Vector3(0.0, -10.0, 0.0)
	fx.initial_velocity_min = 1.8
	fx.initial_velocity_max = 4.6
	fx.scale_amount_min = 0.45
	fx.scale_amount_max = 0.9
	fx.color = Color(3.0, 2.2, 0.7, 1.0)
	if _spark_ramp == null:
		_spark_ramp = Gradient.new()
		_spark_ramp.offsets = PackedFloat32Array([0.0, 0.2, 0.6, 1.0])
		_spark_ramp.colors = PackedColorArray([
			Color(4.0, 3.6, 2.0, 1.0),
			Color(3.0, 1.6, 0.2, 1.0),
			Color(1.8, 0.4, 0.0, 0.8),
			Color(0.0, 0.0, 0.0, 0.0),
		])
	fx.color_ramp = _spark_ramp
	return fx


func _spawn_spark_shards(root: Node3D, hot: float) -> void:
	var mat := _spark_material(hot)
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for _i in 8:
		var shard := MeshInstance3D.new()
		if _spark_shard_meshes.size() < 6:
			var box := BoxMesh.new()
			box.size = Vector3(rng.randf_range(0.008, 0.016), rng.randf_range(0.006, 0.012), rng.randf_range(0.02, 0.045))
			_spark_shard_meshes.append(box)
		shard.mesh = _spark_shard_meshes[rng.randi() % _spark_shard_meshes.size()]
		shard.material_override = mat
		shard.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shard.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		root.add_child(shard)
		shard.position = Vector3(rng.randf_range(-0.04, 0.04), rng.randf_range(-0.02, 0.05), rng.randf_range(-0.03, 0.03))
		shard.rotation = Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)
		var dest := shard.position + Vector3(
			rng.randf_range(-0.22, 0.22),
			rng.randf_range(0.04, 0.28),
			rng.randf_range(-0.45, -0.08)
		)
		var tw := root.create_tween()
		tw.set_parallel(true)
		tw.tween_property(shard, ^"position", dest, rng.randf_range(0.14, 0.24))\
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(shard, ^"scale", Vector3.ZERO, rng.randf_range(0.16, 0.26))
		tw.tween_property(shard, ^"rotation", shard.rotation + Vector3(4.0, 2.0, 3.0), 0.24)


func _make_brake_smoke(wheel_name: String) -> GPUParticles3D:
	var fx := GPUParticles3D.new()
	fx.name = "BrakeSmoke_%s" % wheel_name
	fx.amount = 180
	fx.lifetime = 0.5
	fx.explosiveness = 0.05
	fx.randomness = 0.7
	fx.fixed_fps = 20
	fx.interpolate = true
	fx.local_coords = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fx.emitting = false
	fx.visibility_aabb = AABB(Vector3(-3, -1, -3), Vector3(6, 4, 6))
	fx.extra_cull_margin = 4.0
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.09, 0.09)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_color = Color(0.95, 0.95, 0.93, 0.85)
	mesh.material = mat
	fx.draw_pass_1 = mesh
	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.05
	proc.direction = Vector3(-_forward.x, 0.7, -_forward.z)
	if proc.direction.length_squared() < 0.01:
		proc.direction = Vector3(0.0, 0.7, -1.0)
	proc.spread = 48.0
	proc.initial_velocity_min = 0.35
	proc.initial_velocity_max = 1.15
	proc.gravity = Vector3(0.0, 1.1, 0.0)
	proc.damping_min = 0.6
	proc.damping_max = 1.4
	proc.scale_min = 0.5
	proc.scale_max = 1.05
	proc.color = Color(0.96, 0.96, 0.94, 0.9)
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 0.98, 0.95),
		Color(0.92, 0.92, 0.9, 0.55),
		Color(0.88, 0.88, 0.86, 0.0),
	])
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	proc.color_ramp = ramp
	fx.process_material = proc
	add_child(fx)
	# Entering the tree turns the particles' idle processing on; switching
	# emission off again (in the tree) turns it back off until it brakes.
	fx.emitting = false
	return fx


# --------------------------------------------------------------------------
# Model bind
# --------------------------------------------------------------------------

func _bind_model() -> void:
	_model = get_node_or_null(^"Model") as Node3D
	if _model == null and model_scene != null:
		_model = model_scene.instantiate() as Node3D
		_model.name = "Model"
		add_child(_model)


static func random_paint_for_scene(scene_path: String) -> String:
	var files := paint_files_in(_model_dir_for_scene(scene_path))
	if files.is_empty():
		return ""
	return files[randi() % files.size()]


static func paint_files_in(dir: String) -> PackedStringArray:
	if dir.is_empty():
		return PackedStringArray()
	if _paint_files_cache.has(dir):
		return _paint_files_cache[dir]
	var files := PackedStringArray()
	# ResourceLoader lists a packaged build's folder by resource name; a
	# DirAccess there sees only `.import` files, so shipped cars never got a
	# random paint.
	for file: String in ResourceLoader.list_directory(dir):
		if file.get_extension().to_lower() == "png":
			files.append(dir.path_join(file))
	files.sort()
	_paint_files_cache[dir] = files
	return files


static func _model_dir_for_scene(scene_path: String) -> String:
	if _paint_dir_cache.has(scene_path):
		return str(_paint_dir_cache[scene_path])
	var dir := ""
	var packed := load(scene_path) as PackedScene
	if packed != null:
		var node := packed.instantiate()
		if node != null:
			var model := node.get_node_or_null(^"Model") as Node
			if model != null:
				dir = model.scene_file_path.get_base_dir()
			node.free()
	_paint_dir_cache[scene_path] = dir
	return dir


func has_folder_paint() -> bool:
	if paint_path.is_empty():
		return false
	if paint_path.get_base_dir() != _paint_dir():
		return false
	return _mesh_uses_paint()


func _resolve_paint() -> void:
	if has_meta(&"paint"):
		var given := str(get_meta(&"paint"))
		if not given.is_empty():
			paint_path = given
	if paint_path.is_empty():
		paint_path = _pick_paint()


func _pick_paint() -> String:
	var files := paint_files_in(_paint_dir())
	if files.is_empty():
		return ""
	return files[randi() % files.size()]


## Editor placements roll once. The vehicle scene file itself is left alone, so
## each new instance can pick its own file from that car's texture folder.
func _editor_paint() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	var rolled := false
	if paint_path.is_empty() and not scene_file_path.is_empty():
		paint_path = _pick_paint()
		rolled = not paint_path.is_empty()
	_apply_body_paint()
	if not rolled:
		return
	var editor := Engine.get_singleton(&"EditorInterface")
	if editor != null and editor.has_method(&"mark_scene_as_unsaved"):
		editor.call(&"mark_scene_as_unsaved")


func _paint_dir() -> String:
	var model := get_node_or_null(^"Model") as Node
	if model != null and not model.scene_file_path.is_empty():
		return model.scene_file_path.get_base_dir()
	if model_scene != null:
		return model_scene.resource_path.get_base_dir()
	if not scene_file_path.is_empty():
		return _model_dir_for_scene(scene_file_path)
	return ""


func _apply_body_paint() -> void:
	if paint_path.is_empty():
		return
	var tex := load(paint_path) as Texture2D
	if tex == null:
		return
	var root := get_node_or_null(^"Model") as Node
	if root == null:
		return
	var folder := paint_path.get_base_dir()
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		_retint_mesh(node as MeshInstance3D, tex, folder)


func _retint_mesh(mesh: MeshInstance3D, tex: Texture2D, folder: String) -> void:
	if mesh == null or mesh.mesh == null:
		return
	# A dented part is repainted as its clean paint, then dented again.
	if _dents != null:
		_dents.release(mesh)
	for i in mesh.mesh.get_surface_count():
		var mat := mesh.get_surface_override_material(i)
		if mat == null:
			mat = mesh.mesh.surface_get_material(i)
		var next := _swap_albedo(mat, tex, folder)
		if next != null:
			mesh.set_surface_override_material(i, next)
	if mesh.material_override != null:
		var next := _swap_albedo(mesh.material_override, tex, folder)
		if next != null:
			mesh.material_override = next
	if _dents != null:
		_dents.rebind(mesh)


func _swap_albedo(mat: Material, tex: Texture2D, folder: String) -> Material:
	var current := _albedo_of(mat)
	if current == null:
		return null
	var src := current.resource_path
	if src.get_base_dir() != folder or src == tex.resource_path:
		return null
	# A fresh copy per surface per car was ~2.5-3.7 ms of a sedan's spawn frame.
	var shared := not Engine.is_editor_hint() and not tex.resource_path.is_empty()
	var copies: Dictionary = _paint_copies.get(mat, {}) if shared else {}
	if copies.has(tex.resource_path):
		return copies[tex.resource_path]
	var copy: Material = null
	var std := mat as StandardMaterial3D
	if std != null:
		copy = std.duplicate()
		(copy as StandardMaterial3D).albedo_texture = tex
	var shader := mat as ShaderMaterial
	if shader != null:
		copy = shader.duplicate()
		(copy as ShaderMaterial).set_shader_parameter(&"albedo_texture", tex)
	if copy != null and shared:
		copies[tex.resource_path] = copy
		_paint_copies[mat] = copies
	return copy


func _mesh_uses_paint() -> bool:
	var root := get_node_or_null(^"Model") as Node
	if root == null:
		return false
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh == null or mesh.mesh == null:
			continue
		for i in mesh.mesh.get_surface_count():
			var mat := mesh.get_surface_override_material(i)
			if mat == null:
				mat = mesh.mesh.surface_get_material(i)
			var current := _albedo_of(mat)
			if current != null and current.resource_path == paint_path:
				return true
		var overlay := _albedo_of(mesh.material_override)
		if overlay != null and overlay.resource_path == paint_path:
			return true
	return false


func _albedo_of(mat: Material) -> Texture2D:
	if mat == null:
		return null
	var std := mat as StandardMaterial3D
	if std != null:
		return std.albedo_texture
	var shader := mat as ShaderMaterial
	if shader != null:
		return shader.get_shader_parameter(&"albedo_texture") as Texture2D
	return null


func _bind_lights() -> void:
	_lights.clear()
	for node: Node in find_children("*", "Light3D", true, false):
		var light := node as Light3D
		if light is DirectionalLight3D or _is_siren_node(light):
			continue
		# Every traffic car carries a pair; far ones cost light and fog work
		# for a few pixels.
		if not light.distance_fade_enabled:
			light.distance_fade_enabled = true
			light.distance_fade_begin = LIGHT_FADE_BEGIN
			light.distance_fade_length = LIGHT_FADE_LENGTH
		_lights.append(light)
	_set_headlights(is_occupied())


func _is_siren_node(light: Light3D) -> bool:
	return light.name == &"RedLight" or light.name == &"BlueLight"


func _bind_siren_lights() -> void:
	_siren_red = find_child("RedLight", true, false) as Light3D
	_siren_blue = find_child("BlueLight", true, false) as Light3D
	if _siren_red != null:
		_siren_red.visible = false
	if _siren_blue != null:
		_siren_blue.visible = false


func has_siren() -> bool:
	return _siren_red != null or _siren_blue != null


func request_toggle_siren() -> void:
	if not has_siren() or not is_occupied():
		return
	if NetUtil.is_server(self):
		_set_siren(not net_siren)
	else:
		_rpc_toggle_siren.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_toggle_siren() -> void:
	if not NetUtil.is_server(self):
		return
	if multiplayer.get_remote_sender_id() != net_driver:
		return
	_set_siren(not net_siren)


func _set_siren(on: bool) -> void:
	if NetUtil.is_server(self):
		net_siren = on
	_tick_siren()


func _tick_siren() -> void:
	if _siren_red == null and _siren_blue == null:
		return
	if not net_siren or not _mesh_shown:
		if _siren_red != null:
			_siren_red.visible = false
		if _siren_blue != null:
			_siren_blue.visible = false
		return
	# Alternate every 80 ms so the pair reads as a fast sequential strobe.
	var blue_on := (Time.get_ticks_msec() / 80) % 2 == 0
	if _siren_blue != null:
		_siren_blue.visible = blue_on
	if _siren_red != null:
		_siren_red.visible = not blue_on


func _set_headlights(on: bool) -> void:
	if NetUtil.is_server(self):
		net_headlights = on
	for light: Light3D in _lights:
		if is_instance_valid(light):
			light.visible = on and _mesh_shown and not _lights_dimmed


## This machine only: hides the headlight beams (the Car Pimp view, where they
## wash out the front of the car). The underglow stays lit.
func set_headlights_dimmed(dimmed: bool) -> void:
	_lights_dimmed = dimmed
	_set_headlights(net_headlights)


## Car Pimp look and tune ([CarMods]): hides the model's custom parts, then
## draws [member net_mods].
func _bind_mods() -> void:
	_mods = CarMods.new(self)
	add_child(_mods)
	_mods.bind()
	_mods.apply_owned()


## This car's [CarMods] (null before _ready).
func mods() -> CarMods:
	return _mods


func _bind_wheels() -> void:
	_wheels.clear()
	var front := _find_mesh(["Wheel_FL", "WheelFL"])
	var rear := _find_mesh(["Wheel_BL", "Wheel_RL", "WheelBL"])
	_forward = Vector3(0.0, 0.0, 1.0)
	if front != null and rear != null:
		var delta := _mesh_world_center(front) - _mesh_world_center(rear)
		delta.y = 0.0
		if delta.length() > 0.05:
			_forward = (global_transform.basis.inverse() * delta.normalized()).normalized()
	# Godot VehicleBody3D +force is -Z. These blends face +Z, so keep +force
	# as W / left as A without flipping the drive axis.
	_force_sign = 1.0 if _forward.z > 0.25 else -1.0
	for spec: Array in [
		[["Wheel_FL", "WheelFL"], true],
		[["Wheel_FR", "WheelFR"], true],
		[["Wheel_BL", "Wheel_RL", "WheelBL"], false],
		[["Wheel_BR", "Wheel_RR", "WheelBR"], false],
	]:
		var mesh := _find_mesh(spec[0])
		if mesh == null:
			continue
		_wheels.append(_wrap_wheel(mesh, spec[1] as bool))
	if _model != null:
		chase_look.z = _forward.z * absf(chase_look.z)
		chase_offset.z = -_forward.z * absf(chase_offset.z)


func _wrap_wheel(mesh: MeshInstance3D, steers: bool) -> Dictionary:
	var world_center := _mesh_world_center(mesh)
	var world_aabb := _mesh_world_aabb(mesh)
	var radius := 0.32
	if world_aabb.size.length() > 0.01:
		var across := Vector2(world_aabb.size.x, world_aabb.size.z)
		radius = maxf(world_aabb.size.y, minf(across.x, across.y)) * 0.5
		radius = clampf(radius, 0.16, 0.55)
	var wheel := VehicleWheel3D.new()
	wheel.name = "%s_Phys" % mesh.name
	# VehicleBody3D captures the attachment point on enter_tree. Set pose first.
	wheel.position = to_local(world_center)
	wheel.rotation = Vector3.ZERO
	wheel.use_as_steering = steers
	wheel.use_as_traction = true if all_wheel_drive else not steers
	wheel.wheel_radius = radius
	wheel.wheel_rest_length = 0.06
	wheel.suspension_travel = 0.18
	wheel.suspension_stiffness = 36.0
	wheel.suspension_max_force = 11000.0
	wheel.damping_compression = 0.92
	wheel.damping_relaxation = 0.98
	wheel.wheel_friction_slip = maxf(wheel_grip, 8.0)
	add_child(wheel)
	var xf := mesh.global_transform
	mesh.reparent(wheel)
	mesh.global_transform = xf
	if mesh.mesh != null:
		var aabb_c := mesh.mesh.get_aabb().get_center()
		mesh.position -= mesh.basis * aabb_c
	_strip_imported_physics(mesh)
	return {
		"node": wheel,
		"hub": wheel.position,
		"mesh": mesh,
		"steer": steers,
		"spin": 0.0,
		"radius": radius,
		"rest": mesh.transform,
		"smoke": null if steers else _make_brake_smoke(mesh.name),
	}


func _bind_panels() -> void:
	_add_panel(&"Door_FL", &"door", ["Door_FL", "DoorFL"], Vector3(0, 0, 1), door_open_degrees)
	_add_panel(&"Door_FR", &"door", ["Door_FR", "DoorFR"], Vector3(0, 0, 1), -door_open_degrees)
	_add_panel(&"Trunk", &"trunk", ["Trunk"], Vector3(1, 0, 0), trunk_open_degrees)
	_add_panel(&"Trunk_L", &"cargo_door", ["Trunk_L", "TrunkL"], Vector3(0, 0, 1), trunk_open_degrees)
	_add_panel(&"Trunk_R", &"cargo_door", ["Trunk_R", "TrunkR"], Vector3(0, 0, 1), -trunk_open_degrees)
	_add_anim_panel(&"VanDoor_Left", ["VanDoor_Left"], &"VanDoor_Open")


func _add_panel(id: StringName, kind: StringName, names: Array, axis: Vector3, degrees: float) -> void:
	var node := _find_mesh(names)
	if node == null:
		return
	var panel := _Panel.new()
	panel.id = id
	panel.kind = kind
	panel.node = node
	panel.rest = node.rotation
	panel.axis = axis
	panel.open_degrees = degrees
	panel.interact = _make_interact(node, panel)
	_panels[id] = panel


func _add_anim_panel(id: StringName, names: Array, anim_name: StringName) -> void:
	var node := _find_mesh(names)
	if node == null:
		return
	var ap := _find_anim_player()
	if ap == null or not ap.has_animation(anim_name):
		return
	ap.stop(true)
	var panel := _Panel.new()
	panel.id = id
	panel.kind = &"anim_door"
	panel.node = node
	panel.anim_player = ap
	panel.anim_name = anim_name
	panel.rest_xform = node.transform
	panel.anim_origin = panel.rest_xform.origin
	var anim := ap.get_animation(anim_name)
	if anim != null:
		panel.anim_origin = _anim_position_at(anim, node, 0.0)
	node.transform = panel.rest_xform
	panel.interact = _make_interact(node, panel)
	_panels[id] = panel


func _anim_position_at(anim: Animation, node: Node3D, time: float) -> Vector3:
	if anim == null or node == null:
		return Vector3.ZERO if node == null else node.position
	var want := String(node.name)
	for i in anim.get_track_count():
		if anim.track_get_type(i) != Animation.TYPE_POSITION_3D:
			continue
		var path := String(anim.track_get_path(i))
		if path != want and not path.ends_with("/" + want):
			continue
		return anim.position_track_interpolate(i, time)
	return node.position


func _find_anim_player() -> AnimationPlayer:
	if _model == null:
		return null
	return _model.find_child("AnimationPlayer", true, false) as AnimationPlayer


func _make_interact(host: Node3D, panel: _Panel) -> Interactable:
	var area := Interactable.new()
	area.name = "Interactable"
	area.max_distance = 6.0
	area.visual_root_path = ^".."
	area.sound_on_interact = &""
	area.punch_on_interact = panel.kind != &"anim_door" and panel.kind != &"cargo_door"
	if panel.kind == &"anim_door" or panel.kind == &"cargo_door":
		area.interact_priority = 5
	else:
		area.interact_priority = 2
	if panel.kind == &"door":
		area.usable_check = _seat_door_usable.bind(panel)
	host.add_child(area)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	var panel_col: CollisionShape3D = null
	if host is MeshInstance3D and (host as MeshInstance3D).mesh != null:
		var aabb: AABB = (host as MeshInstance3D).mesh.get_aabb()
		if panel.kind == &"anim_door" or panel.kind == &"cargo_door":
			_fit_anim_door_shape(box, col, aabb, host)
		elif panel.kind == &"door":
			# Seat doors turn about their mesh origin: the hint sits on the
			# handle edge ([DoorLeaf]; the first shape is the marker). The
			# whole panel stays aimable behind it: not every cabin volume
			# covers its doors, and this is how you get in.
			var knob := DoorLeaf.knob_of(host, DoorLeaf.axis_index(panel.axis))
			box.size = knob.size
			col.position = knob.get_center()
			panel_col = CollisionShape3D.new()
			var panel_box := BoxShape3D.new()
			panel_box.size = aabb.size + Vector3(0.12, 0.12, 0.12)
			panel_col.shape = panel_box
			panel_col.position = aabb.get_center()
		elif panel.kind == &"trunk":
			_fit_lid_shape(box, col, host as MeshInstance3D, aabb)
		else:
			box.size = aabb.size + Vector3(0.12, 0.12, 0.12)
			col.position = aabb.get_center()
	else:
		box.size = Vector3(0.9, 1.2, 1.2)
	col.shape = box
	area.add_child(col)
	if panel_col != null:
		area.add_child(panel_col)
	area.refresh_visuals()
	var captured := panel
	area.interacted.connect(func(player: Node) -> void:
		request_use_panel(player as Player, captured.id)
	)
	return area


## The trunk lid's E box, laid along the lid (turned about its hinge, X)
## instead of its mesh's box. A sloped hatch (the basic car's) filled its
## box only along one diagonal: lifted, the empty half hung right in front of
## whoever stood at the trunk, and their look into it found Close Trunk
## instead of what lay inside. Flat lids keep the plain box. Fits are cached
## per mesh ([member _lid_fits]): traffic spawns stay cheap.
func _fit_lid_shape(box: BoxShape3D, col: CollisionShape3D, host: MeshInstance3D, aabb: AABB) -> void:
	const GROW := Vector3(0.12, 0.12, 0.12)
	var key := host.mesh.get_rid()
	if not _lid_fits.has(key):
		_lid_fits[key] = _lid_fit(host.mesh, aabb)
	var fit: Array = _lid_fits[key]
	box.size = (fit[1] as Vector3) + GROW
	col.transform = fit[0]


## [Transform3D shape pose, Vector3 size] of [param mesh]'s tightest box
## turned about X through the hinge (its origin), toward its farthest point
## in the YZ plane; the plain [param aabb] when that is not much smaller.
static func _lid_fit(mesh: Mesh, aabb: AABB) -> Array:
	var plain := [Transform3D(Basis.IDENTITY, aabb.get_center()), aabb.size]
	var points := PackedVector3Array()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		if arrays.size() > Mesh.ARRAY_VERTEX and arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
			points.append_array(arrays[Mesh.ARRAY_VERTEX])
	if points.is_empty():
		return plain
	var far := Vector2.ZERO
	for p: Vector3 in points:
		var yz := Vector2(p.y, p.z)
		if yz.length_squared() > far.length_squared():
			far = yz
	if far.length_squared() < 0.0001:
		return plain
	var along := far.normalized()
	var across := Vector2(-along.y, along.x)
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for p: Vector3 in points:
		var yz := Vector2(p.y, p.z)
		var q := Vector3(p.x, yz.dot(along), yz.dot(across))
		lo = lo.min(q)
		hi = hi.max(q)
	var size := hi - lo
	if size.x * size.y * size.z > aabb.size.x * aabb.size.y * aabb.size.z * 0.8:
		return plain
	var basis := Basis(Vector3.RIGHT, Vector3(0.0, along.x, along.y), Vector3(0.0, across.x, across.y))
	var mid := (lo + hi) * 0.5
	return [Transform3D(basis, basis * mid), size]


func _fit_anim_door_shape(box: BoxShape3D, col: CollisionShape3D, aabb: AABB, host: Node3D) -> void:
	var extra := 0.7
	var thin := 0
	if aabb.size.y <= aabb.size.x and aabb.size.y <= aabb.size.z:
		thin = 1
	elif aabb.size.z <= aabb.size.x:
		thin = 2
	var grow := Vector3(0.18, 0.22, 0.18)
	grow[thin] += extra
	box.size = aabb.size + grow
	var center := aabb.get_center()
	var away := host.global_position - global_position
	away.y = 0.0
	if away.length_squared() < 0.0001:
		away = host.global_basis.x
	var local_away := host.global_transform.basis.inverse() * away.normalized()
	var axis := Vector3.ZERO
	axis[thin] = signf(local_away[thin])
	if absf(axis[thin]) < 0.2:
		axis[thin] = 1.0
	center += axis * (extra * 0.55)
	col.position = center


## The whole-body volume. On a car with seat doors it never seats anyone
## (only the doors do, [method _at_seat_door]) and is only aimed at with a gas
## can out, so the tank fills from anywhere on the car; otherwise the ray
## passes through it to the doors, the trunk and stored props in an open bay.
## A car without door panels still gets in through it.
func _bind_enter_volume() -> void:
	_enter_area = Interactable.new()
	_enter_area.name = "EnterCabin"
	_enter_area.display_name = display_name
	_enter_area.verb = "Get in"
	_enter_area.max_distance = 7.0
	_enter_area.enabled = true
	_enter_area.sound_on_interact = &""
	_enter_area.interact_priority = 0
	_enter_area.usable_check = _body_volume_usable
	add_child(_enter_area)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = cabin_size
	col.shape = box
	col.position = cabin_offset
	_enter_area.add_child(col)
	_enter_area.interacted.connect(func(player: Node) -> void:
		if not has_seat_doors():
			request_enter(player as Player)
	)


## True when the car seats people through door panels ([code]Door_FL[/code] /
## [code]Door_FR[/code]) rather than its whole-body volume.
func has_seat_doors() -> bool:
	return _panels.has(&"Door_FL") or _panels.has(&"Door_FR")


func _body_volume_usable(player: Node) -> bool:
	if not has_seat_doors():
		return true
	var who := player as Player
	return GasCan.holding(who) and GasCan.in_reach(who, self)


## Seat door [code]usable_check[/code], per player and the same on every peer
## (the server re-checks it for a client's E): a free seat, not already
## aboard, standing at the door ([method _at_seat_door]).
func _seat_door_usable(player: Node, panel: _Panel) -> bool:
	var who := player as Player
	if who == null or is_full() or is_occupant(who.peer_id) or who.is_in_vehicle():
		return false
	return _at_seat_door(player, panel)


## A seat door works for [param player] standing close to it, on its side of
## the car: not across the roof, not from the cargo bay or the boot.
func _at_seat_door(player: Node, panel: _Panel) -> bool:
	var body := player as Node3D
	if body == null or panel == null or panel.node == null:
		return false
	var door := to_local(_mesh_world_center(panel.node))
	var at := to_local(body.global_position)
	var side := _forward.cross(Vector3.UP).normalized()
	var door_side := door.dot(side)
	if at.dot(side) * signf(door_side) < absf(door_side) - SEAT_DOOR_INSET:
		return false
	return Vector2(at.x - door.x, at.z - door.z).length() <= SEAT_DOOR_REACH


func _refresh_enter_volume() -> void:
	if _enter_area == null:
		return
	_enter_area.enabled = not is_full()
	_enter_area.verb = _enter_verb()
	_enter_area.display_name = display_name


func _nearest_door(player: Player) -> StringName:
	var best := &"Door_FL"
	var best_dist := INF
	for id: StringName in [&"Door_FL", &"Door_FR"]:
		var panel: _Panel = _panels.get(id)
		if panel == null or panel.node == null:
			continue
		var dist := player.global_position.distance_squared_to(panel.node.global_position)
		if dist < best_dist:
			best_dist = dist
			best = id
	return best


func _guess_seat() -> void:
	var fl := _find_mesh(["Door_FL", "DoorFL"])
	var fr := _find_mesh(["Door_FR", "DoorFR"])
	var bl := _find_mesh(["Wheel_BL", "Wheel_RL", "WheelBL"])
	if fl == null or bl == null:
		return
	var mid := to_local((fl.global_position + (fr.global_position if fr != null else fl.global_position)) * 0.5)
	mid.x = absf(seat_offset.x) * signf(mid.x + 0.001)
	mid.y = seat_offset.y
	var rear := to_local(bl.global_position)
	mid.z = lerpf(rear.z, mid.z, 0.55)
	seat_offset = mid


func _bind_chassis() -> void:
	for child: Node in get_children():
		if child is CollisionShape3D:
			child.free()
		elif child is PhysicsBody3D and child != self:
			child.free()
	_adopt_imported_chassis()
	if _model != null:
		_strip_imported_physics(_model)


func _adopt_imported_chassis() -> void:
	if _model == null:
		return
	var index := 0
	for node: Node in _model.find_children("*", "Node", true, false):
		if not _is_chassis_col_name(node.name):
			continue
		var taken := false
		if node is CollisionShape3D:
			if _take_chassis_shape(node as CollisionShape3D, index):
				index += 1
				taken = true
		for shape: Node in node.find_children("*", "CollisionShape3D", true, false):
			if _take_chassis_shape(shape as CollisionShape3D, index):
				index += 1
				taken = true
		if not taken and node is MeshInstance3D:
			if _make_chassis_from_mesh(node as MeshInstance3D, index):
				index += 1
	if index == 0:
		push_warning("%s: no Col_Chassis-convcolonly found on the imported model" % name)


func _take_chassis_shape(shape: CollisionShape3D, index: int) -> bool:
	if shape == null or shape.shape == null:
		return false
	var xf := shape.global_transform
	var parent := shape.get_parent()
	if parent != null:
		parent.remove_child(shape)
	shape.name = "Collider" if index == 0 else "Collider%d" % (index + 1)
	add_child(shape)
	shape.global_transform = xf
	shape.disabled = false
	shape.debug_color = Color(0.15, 0.85, 1.0, 0.4)
	return true


func _make_chassis_from_mesh(mesh: MeshInstance3D, index: int) -> bool:
	if mesh == null or mesh.mesh == null:
		return false
	var convex := mesh.mesh.create_convex_shape(true, true)
	if convex == null:
		return false
	var col := CollisionShape3D.new()
	col.name = "Collider" if index == 0 else "Collider%d" % (index + 1)
	col.shape = convex
	add_child(col)
	col.global_transform = mesh.global_transform
	col.disabled = false
	col.debug_color = Color(0.15, 0.85, 1.0, 0.4)
	mesh.visible = false
	return true


func _is_chassis_col_name(value: String) -> bool:
	var raw := value.to_lower().replace(" ", "").replace("-", "_")
	var clean := _clean_name(value)
	return clean == "col_chassis" or raw.contains("col_chassis") or clean.contains("col_chassis")


func _strip_imported_physics(root: Node) -> void:
	if root == null or root == self:
		return
	var doomed: Array[Node] = []
	for type_name: String in ["StaticBody3D", "AnimatableBody3D", "RigidBody3D", "CharacterBody3D"]:
		for leftover: Node in root.find_children("*", type_name, true, false):
			if leftover != self and not doomed.has(leftover):
				doomed.append(leftover)
	for leftover: Node in root.find_children("*", "CollisionShape3D", true, false):
		if leftover.name != "Collider" and not doomed.has(leftover):
			doomed.append(leftover)
	for mesh: Node in root.find_children("*", "MeshInstance3D", true, false):
		if _is_collision_mesh_name(mesh.name):
			(mesh as MeshInstance3D).visible = false
	for leftover: Node in doomed:
		if not is_instance_valid(leftover) or leftover == self:
			continue
		var parent := leftover.get_parent()
		if parent != null:
			parent.remove_child(leftover)
		leftover.free()


func _mesh_world_center(mesh: MeshInstance3D) -> Vector3:
	if mesh == null:
		return global_position
	if mesh.mesh == null:
		return mesh.global_position
	return mesh.global_transform * mesh.mesh.get_aabb().get_center()


func _mesh_world_aabb(mesh: MeshInstance3D) -> AABB:
	if mesh == null or mesh.mesh == null:
		return AABB()
	return mesh.global_transform * mesh.mesh.get_aabb()


func _find_mesh(names: Array) -> MeshInstance3D:
	# Each root's meshes once per call, not once per name (the binds in _ready
	# look up a dozen names, most missing on any one model).
	var lists: Array[Array] = []
	if _model != null:
		lists.append(_model.find_children("*", "MeshInstance3D", true, false))
	lists.append(find_children("*", "MeshInstance3D", true, false))
	var fallback: MeshInstance3D
	for raw: Variant in names:
		var want := _clean_name(str(raw))
		for list: Array in lists:
			for node: Node in list:
				if _clean_name(node.name) != want:
					continue
				if _is_collision_mesh_name(node.name):
					if fallback == null:
						fallback = node as MeshInstance3D
					continue
				return node as MeshInstance3D
	return fallback


func _is_collision_mesh_name(value: String) -> bool:
	if _is_chassis_col_name(value):
		return true
	var what := value.to_lower().replace(" ", "")
	return what.contains("colonly") or what.contains("convcol") \
			or what.contains("collision") or what.contains("collider") \
			or what.contains("hitbox") \
			or what.ends_with("-col") or what.ends_with("_col") \
			or what == "col"


func _apply_cull() -> void:
	var local := _local_player()
	var dist := 0.0
	if local != null:
		dist = _viewer_position(local).distance_to(global_position)
	_viewer_dist = dist
	# Client-side look only: the view distance setting stretches or shrinks
	# it like every other draw range. The traffic freeze below is not.
	var reach := GameConfig.view_scale()
	_wheels_seen = dist <= WHEEL_FX_RANGE * reach
	var show := true
	if _cull_range > 0.1 and _spawned_as_traffic and not traffic_claimed:
		show = dist <= maxf(_cull_range, mesh_cull_range) * reach
	elif local != null and not is_occupied():
		show = dist <= mesh_cull_range * reach
	_show_body(show)
	if NetUtil.is_server(self):
		net_headlights = is_occupied() or _is_traffic() or _alarm_lit
	var lights_on := show and (is_occupied() or _is_traffic() or net_headlights)
	for light: Light3D in _lights:
		if is_instance_valid(light):
			light.visible = lights_on
	# Freeze only when every player is far, not just the host: a client across
	# the map must still see these cars drive with full physics.
	var far := false
	if is_multiplayer_authority() and _is_traffic() and _cull_range > 0.1:
		var nearest := PlayerViews.nearest_distance(get_tree(), global_position)
		far = nearest < INF and nearest > _cull_range + 8.0
	if far == _traffic_culled:
		if far:
			freeze = true
		return
	_traffic_culled = far
	if far:
		freeze = true
		if _mavs_target != null:
			_cull_max_restore = _mavs_target.max_distance
			_mavs_target.max_distance = 80.0
	else:
		freeze = false
		_cull_accum = 0.0
		_wake()
		if _mavs_target != null:
			_mavs_target.max_distance = _cull_max_restore


## This peer's cull point ([method PlayerViews.cull_point]: the cinematic
## camera while the opening plays, else the body or its car).
func _viewer_position(local: Node3D) -> Vector3:
	return PlayerViews.cull_point(local) if local != null else global_position


func _local_player() -> Node3D:
	return PlayerViews.local_player(get_tree())


func _exit_tree() -> void:
	if _mavs_target != null and is_instance_valid(_mavs_target):
		_mavs_target.queue_free()
	_mavs_target = null
	_free_seated_crew()
	_free_wreck_debris()


func _free_seated_crew() -> void:
	_prune_crew()
	for cop: PoliceNpc in _crew:
		if cop == null or not is_instance_valid(cop) or not cop._seated:
			continue
		cop.chase_car = null
		cop.queue_free()
	_crew.clear()


func _clean_name(value: String) -> String:
	var known: Variant = _clean_names.get(value)
	if known != null:
		return known
	var what := value.to_lower().replace(" ", "")
	for suffix: String in ["-convcolonly", "_convcolonly", "-convcolony", "_convcolony", "-colonly", "_colonly", "-convcol", "_convcol", "-col", "_col"]:
		if what.ends_with(suffix):
			what = what.substr(0, what.length() - suffix.length())
	# Model part names only (a few hundred across every car).
	_clean_names[value] = what
	return what


## Fling a blown car gives each rider's ragdoll (impulse along
## [method wreck_throw_dir]), about a close grenade's on a body on foot.
const WRECK_THROW := 64.0
## Ragdoll seconds for a thrown rider who survives it (immortal, downed).
const WRECK_THROW_SECONDS := 2.8


## Server, [method _server_wreck]: the way a rider's ragdoll is thrown from a
## blown car. Out through their own side (cabin centre to the door spot they
## were put out at), leaning away from the blast when the blast is on the
## other side, and up. Straight from the blast could point back through the
## hull when the bomb went off at that same door.
func wreck_throw_dir(player: Node3D, origin: Vector3) -> Vector3:
	var out := player.global_position - global_position
	out.y = 0.0
	if out.length_squared() < 0.0001:
		out = global_basis.x
		out.y = 0.0
	out = out.normalized()
	var blast := player.global_position - origin
	blast.y = 0.0
	if blast.length_squared() > 0.0001 and blast.normalized().dot(out) > 0.0:
		out = (out + blast.normalized() * 0.4).normalized()
	return (out + Vector3.UP * 0.4).normalized()
