class_name Npc
extends CharacterBody3D

const FurnitureShop := preload("res://scripts/props/furniture_catalog.gd")
const ClothingShop := preload("res://scripts/props/clothing_catalog.gd")
const PlayerViews := preload("res://scripts/core/player_views.gd")
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

## Civilian NPC base. Wanders, talks, and takes damage.
##
## Later roles (vendors, police, …) should extend this script and override
## [method _on_damaged] / [method _on_died] rather than copying movement.

const GROUP := &"npc"

## Distance bands in metres: near, mid, everything beyond is far. Inside
## LOD_NEAR of a player the server runs the full AI every physics tick; it
## covers every sight range (cops 16 m, crews 15 m, gun spotting 12 m).
const LOD_NEAR := 20.0
const LOD_MID := 32.0
## Seconds between replications. Never 0 (every frame): an uncapped host
## framerate would flood clients and delay their reliable RPCs.
const LOD_INTERVAL := [0.05, 0.15, 0.4]
## Seconds between replications of a body in view whose pose is not changing,
## and how long it must have stood ([method _tune_sync_rate]).
const SYNC_REST := 0.4
const SYNC_REST_AFTER := 0.5
## Server: physics ticks between AI thinks past LOD_NEAR, for _lod 0 (still in
## someone's view range), 1 and 2. Bodies take turns (see _think_slot), and
## in between they keep walking at their last velocity (see _coast).
const LOD_THINK := [4, 6, 10]
## Server: inside LOD_NEAR, a calm body standing still (see _calm_idle) thinks
## on every this-many-th tick (its turn, _think_slot) with the summed delta.
## Nothing moves, so nothing is seen to step; walkers and busy bodies think
## every tick.
const NEAR_IDLE_THINK := 3
## Seconds a hit, chase or notice keeps a body on the full tick after it ends.
const FULL_HOLD := 1.0
## Server: an idle body this far from every player stops ticking (see _sleep)
## until a player is back inside WAKE_RANGE or something happens to it.
const FREEZE_RANGE := 80.0
const WAKE_RANGE := 74.0
## Bodies asleep on this peer are visited by the street director's sweep
## (sweep_sleepers) once every this many physics ticks.
const SLEEP_SWEEP_TICKS := 12
## Cull range for bodies with no route, hangout or stand binding: placed
## vendors, casino staff, contacts, dealers, turf crews, cruiser officers.
## Without one they simulated and animated at full rate across the whole map.
const UNBOUND_CULL := 45.0
## Rig update rate by camera distance: every frame inside ANIM_NEAR, then
## ANIM_MID_STEP, then ANIM_FAR_STEP past ANIM_FAR.
const ANIM_NEAR := 12.0
const ANIM_FAR := 24.0
const ANIM_MID_STEP := 1.0 / 30.0
const ANIM_FAR_STEP := 1.0 / 20.0
## A body standing on the floor skips move_and_slide, re-checking the floor
## every this many physics ticks.
const REST_RECHECK := 20
const STATE_PANIC := 3
## Armed subclasses (see [NpcCombat]): crouched and still (in cover or
## kneeling to shoot), and crouched while creeping to / from a peek point.
## 4 and 5 are chase / shoot in [HostileNpc] and [PoliceNpc].
const STATE_CROUCH := 6
const STATE_CROUCH_MOVE := 7
## Planted by [NpcStationaryGroup]. -1 means this body is not standing in one.
const STAND_IDLE := 0
const STAND_TALK := 1
const STAND_SMOKE := 2
## Crouched capsule is this fraction of the standing one.
const CROUCH_CAPSULE_SCALE := 0.68
const GUN_HEAR_RANGE := 26.0
const SHOTGUN_HEAR_RANGE := 34.0
const MELEE_HEAR_RANGE := 8.5
const FLEE_SPEED := 4.6
## Blocked this close to a seat or bed: take it anyway.
const GOAL_NEAR_ENOUGH := 1.6
const CALL_POLICE_SECONDS := 5.4
## Citizens who see a drawn gun bolt, and some of them dial 911 while running.
const GUN_SPOT_RANGE := 12.0
const GUN_SPOT_INTERVAL := 0.6
## Half-angle of the shared street eye, in degrees. About a 68° forward cone.
const NOTICE_CONE := 34.0
## Metres of height they still clock. A storey or overpass sits above this.
const NOTICE_MAX_RISE := 2.2
## Steepest look up or down. Stops a street or balcony above counting.
const NOTICE_MAX_PITCH := 18.0
## Crouching shortens how far they clock you, and how fast the eye fills.
const CROUCH_SIGHT := 0.55
const CROUCH_NOTICE := 0.4
const GUN_CALL_CHANCE := 0.35
const GUN_SPOT_COOLDOWN_MS := 25000
## Seconds of watching a drawn gun (mid range) before a citizen reacts.
## Close up fills faster, far away slower.
## Fleeing gunfire ([method _scream]).
const SCREAMS: Array[StringName] = [&"npc_scream_1", &"npc_scream_2"]
const SCREAM_GAP_MSEC := 450
static var _scream_gate_msec := 0
const SUSPICION_FILL_SECONDS := 3.2
## Seconds to drain a full meter once the gun is holstered or out of sight.
const SUSPICION_DECAY_SECONDS := 9.0
## Past this much suspicion they stop walking and stare at the gunman.
const SUSPICION_STARE := 0.2
const GUN_SPOT_LINES := [
	"Holy shit, he's got a gun!",
	"Gun! Fucking run!",
	"He's armed! Somebody call the cops!",
	"911! There's a guy with a gun out here!",
]
## Civilians a player hits (and their hangout mates) roll one of: swing back,
## run while dialling 911, or just run. Facing a drawn gun halves the swing.
const FIGHT_BACK_CHANCE := 0.3
const HIT_CALL_CHANCE := 0.3
const FIGHT_BACK_RANGE := 9.0
## Replicated [member net_state] while squaring up within arm's reach.
const STATE_BRAWL := 8
const BRAWL_SECONDS := Vector2(6.0, 11.0)
const BRAWL_REACH := 1.3
const BRAWL_GAP := 0.85
const BRAWL_DAMAGE := 6.0
const BRAWL_KNOCK := 3.5
const BRAWL_LEASH := 16.0
const FIGHT_BACK_LINES := [
	"Oh, you're fucking done.",
	"Big mistake, asshole.",
	"Come here!",
	"You want some?",
]
const HIT_CALL_LINES := [
	"Police! This psycho's attacking us!",
	"Somebody call 911!",
	"Help! He's lost his fucking mind!",
]
## Reply tags: the word in square brackets on a reply button ("[ROB 45%]",
## "[EXTORT] You pay the Kastel now"). Each translates on its own under msgctxt
## `bracket tag` ([method HoodTranslation._tagged]); the brackets, the
## percentage and the line after it are put around it here.
# TRANSLATORS: tag on a reply button, in brackets with the odds: "[ROB 45%]" (hold up the shopkeeper / passer-by at gunpoint).
const ROB_TAG := "ROB"  # MSGCTXT: bracket tag
# TRANSLATORS: tag on a reply button, in brackets before the threat: "[EXTORT] You pay the Kastel now" (shake the shop down for protection money).
const EXTORT_TAG := "EXTORT"  # MSGCTXT: bracket tag
const ROB_MELEE_CHANCE := Vector2i(5, 25)
const ROB_GUN_CHANCE := Vector2i(35, 70)
const ROB_OK := [
	"Alright, alright! Take it!",
	"Don't shoot! It's yours!",
	"Take it, take the fucking thing!",
]
const ROB_FAIL := [
	"Help! He's robbing me!",
	"Police! Somebody!",
	"Get the fuck away from me!",
]
## A citizen whose eye fills on someone breaking into a car ([method _scan_gunman]).
const CAR_THEFT_LINES := [
	"Hey! That's not your car!",
	"He's stealing that car! Call the cops!",
	"Somebody's breaking into a car!",
]
## Car hits a player drives into an NPC at or over this planar speed (m/s,
## 9 km/h) take at least [constant RUN_OVER_MIN_SHARE] of its max health,
## up to [constant RUN_OVER_MAX_SHARE] at [constant Vehicle.LAUNCH_FULL_SPEED]
## (72 km/h, a kill) ([method Vehicle._server_hit]).
const RUN_OVER_MIN_SPEED := 2.5
const RUN_OVER_MIN_SHARE := 0.5
const RUN_OVER_MAX_SHARE := 1.1
## Seconds a car theft a citizen saw keeps the thief in their eye ([method note_car_theft]).
const CAR_THEFT_WITNESS_SECONDS := 8.0
const NoticeMeterScript := preload("res://scripts/npc/npc_notice_meter.gd")

@export var archetype: StringName = &"wanderer"
@export var wander_radius: float = 6.0
@export var idle_time_range: Vector2 = Vector2(1.5, 5.0)
## While following a route, chance each second to stop and stand.
@export_range(0.0, 1.0, 0.01) var route_idle_chance_per_second: float = 0.16
## Minimum walk time before another pause, so they don't stop every few steps.
@export_range(1.0, 20.0, 0.1) var route_idle_min_walk: float = 4.0
@export var ambient_chance_per_second: float = 0.06
@export var max_health: float = 50.0
@export var ragdoll_seconds: float = 2.8
@export var death_ragdoll_seconds: float = 3.6
@export var max_step_height: float = 0.4
## Stays put and is not recycled by the street director.
@export var pinned: bool = false
## Civilians flee (and may call 911) when they spot a player holding a gun.
## Hostiles, police and contacts turn this off.
@export var spots_guns: bool = true
## Map-placed bodies: this skin instead of the archetype's `model`, the same
## on every peer. Empty keeps the archetype's.
@export_file("*.glb") var model_override: String = ""
## Map-placed bodies: worn pieces as a worn string ("slot:item,...",
## [method ClothingCatalog.worn_pieces]). Empty uses the archetype's `worn`.
@export var outfit: String = ""
## Every peer: the worn string this body ended up in ([member outfit], the
## archetype's pick, or the gang's uniform). Read-only bookkeeping.
var worn_string: String = ""
const RECOVER_AFTER_THROW := 2.0
## Server: a dead body (any NPC kind) is cleared this long after death, so a
## session does not fill up with corpses: it fades out over
## [constant BODY_FADE_SECONDS] on every peer, then the host frees it (the
## spawner drops the clients' copies; a placed body is parked). The clock
## stops while a player drags the body or has its pockets open.
const BODY_CLEAR_SECONDS := 60.0
## Let go of, or its pockets shut, with less than this left: the body stays
## this long, so it never fades the moment it leaves someone's hands.
const BODY_GRACE_SECONDS := 8.0
const BODY_FADE_SECONDS := 1.2
## A body that went under in deep water ([method drown]) clears this soon.
const WATER_BODY_SECONDS := 3.0
## Server: seconds until the body clear starts (then: until the free). -1 alive.
var _body_left := -1.0
## Server: the body clear starts no later than this after death (s; [method drown]).
var _body_clear_cap := BODY_CLEAR_SECONDS
## The fade is running: no drag, no search.
var _body_clearing := false
## A player put something in these pockets: they spill on the floor when the
## body clears instead of going with it.
var _pockets_stashed := false
## Shop staff kept by the [VendorGuard]: the post's world yaw (INF: no post).
## Standing idle they turn back to it after a talk.
var post_yaw := INF
## Every peer: a cleared corpse the [VendorGuard] keeps, hidden at its post
## until it is restored ([method _rpc_vacate]). Never ticks meanwhile.
var _vacant := false
## Server: walking back to the post after a flee ([method server_walk_to_post]).
var _post_return := false
## Staff with no walk speed of their own (walk_speed 0) walk back at this pace.
const POST_WALK_SPEED := 1.3
## The walk back ends this close to the post (flat metres).
const POST_SNAP := 0.08
const SHOP_REACH := 5.5
## A sale ends the visit: the buyer's shop / clothing / dialogue window shuts
## this long after the purchase SFX (a beat to see the basket go).
const VISIT_CLOSE_DELAY := 0.3
## The salvage yard's scrap buyer: "Sell all" and the sell window (scrap,
## materials, valuables). One stands in `scenes/world/salvage_yard`.
const SCRAPPER := &"scrapper"
## Sells the [FurnitureCatalog] and buys it back on the shop window's SELL
## tab ([method request_sell_furniture]).
const FURNITURE_VENDOR := &"furniture_vendor"
## The Pawn Shop's broker (Brookhatten, scenes/world/pawn_shop): sells
## [constant PAWN_STOCK] and buys anything out of the bag in the pawn sell
## window, guns and drills included, one pick and an amount at a time
## ([method pawn_buys], [method pawn_price], [method request_pawn_sell]). No
## "sell all". His own shelf never carries gear ([method pawn_gear]).
const PAWN_VENDOR := &"pawn_vendor"
## Second-hand goods on the pawn shop's shelf (their usual price). No gear
## ([method pawn_gear]): the drill and the knife went in batch 9.
const PAWN_STOCK: Array[StringName] = [
	&"radio",
	&"microwave",
	&"lamp",
	&"floor_lamp",
	&"painting_1",
	&"painting_5",
	&"cash_register",
	&"coffee_machine",
	&"cash_safe",
	&"boxing_gloves",
	&"sunglasses",
	&"gold_gloves",
	&"top_hat",
	&"fur_coat_leopard",
]
## Never pawned: job and story goods a run or a quest needs back (the courier
## parcel, the mission disarm device, crew money bags and the gangs' product
## deliveries), whatever their value. Batch 13: the only exclusions besides
## cash and items with no sell value ([method pawn_buys]).
const PAWN_NEVER: Array[StringName] = [
	&"job_parcel", &"disarm_device", &"money_bag", &"harbour_product", &"kastel_product",
]
## Least the pawnbroker pays for one sale ([method pawn_price]).
const PAWN_FLOOR := 1
## Hot Fixes 0.14.19: share of its sell value a dumpster-pool item
## ([constant Dumpster.LOOT_IDS]) fetches at the scrap yard ([method
## unit_sell_value]). Shop prices, Recycler worth and every other use of
## [member ItemData.sell_value] keep the full value.
const DUMPSTER_SCRAP_SCALE := 0.3
const STREET_WEED_PRICE := 18
const STREET_WEED_CHANCE := Vector2i(45, 75)
const STREET_WEED_BUYERS: Array[StringName] = [&"wanderer", &"neighbour"]
const WEED_OK := [
	"Yeah. I'm gone.",
	"Don't follow me.",
	"We're done.",
]
## A refused pitch: they just brush you off (no police call).
const WEED_FAIL := [
	"Not for me, homie.",
	"Nah, I'm good.",
	"I don't mess with that.",
	"Keep walking, man.",
	"Do I look like a junkie to you?",
	"Nah fam, I'm straight.",
	"Wrong guy, bro.",
]
const LOOT_REACH := 3.6
const CORPSE_REACH_SLACK := 2.0
## A talk ends on its own once the player is this far away (or gone).
const TALK_LEASH := 7.0
const LOOT_SLOTS := 6
const CITIZEN_LOOT := [
	{"id": &"stale_bread", "chance": 0.38, "min": 1, "max": 1},
	{"id": &"instant_noodles", "chance": 0.26, "min": 1, "max": 1},
	{"id": &"canned_beans", "chance": 0.18, "min": 1, "max": 1},
	{"id": &"water_bottle", "chance": 0.32, "min": 1, "max": 1},
	{"id": &"energy_drink", "chance": 0.12, "min": 1, "max": 1},
	{"id": &"battery", "chance": 0.22, "min": 1, "max": 2},
	{"id": &"lockpick", "chance": 0.06, "min": 1, "max": 1},
	{"id": &"metal_scrap", "chance": 0.20, "min": 1, "max": 2},
	{"id": &"screw_bag", "chance": 0.10, "min": 1, "max": 1},
]
const COP_LOOT := [
	{"id": &"battery", "chance": 0.28, "min": 1, "max": 2},
	{"id": &"pistol_ammo", "chance": 0.42, "min": 2, "max": 6},
	{"id": &"water_bottle", "chance": 0.22, "min": 1, "max": 1},
	{"id": &"canned_beans", "chance": 0.14, "min": 1, "max": 1},
	{"id": &"lockpick", "chance": 0.08, "min": 1, "max": 1},
]
const HARDWARE_STOCK: Array[StringName] = [
	&"crafting_table_kit",
	&"circuit_wire",
	&"circuit_splitter",
	&"electrical_component",
	&"gear",
	&"sheet_metal",
	&"plastic_shard",
	&"screw_bag",
	&"gas_can",
	# Printer racks at Zakaria's prices ([method shop_price]); printers stay his.
	&"money_printer_rack_small",
	&"money_printer_rack_medium",
	&"money_printer_rack_large",
]
## The skate shop (`skate_vendor`, Curb Kings on the Bank Plaza), cheapest
## board first: street deck $500, cruiser $900, fishtail $1400, dancer
## longboard $2600, drop-down longboard $3500. A new board goes in price order;
## its display copy goes on the shop's side rack (tools/skate_shop_builder.gd).
const SKATE_STOCK: Array[StringName] = [
	&"skateboard",
	&"skate_cruiser",
	&"skate_fishtail",
	&"longboard_dancer",
	&"longboard_drop",
]
## Gas stations sell the market food plus these.
const GAS_STATION_EXTRA: Array[StringName] = [&"gas_can"]
## Furniture shelf lives in FurnitureCatalog so the vendor can tab it.
const GARDENER_STOCK: Array[StringName] = [
	&"canabis_pot_empty",
	&"canabis_soil",
	&"canabis_seed",
	&"canabis_jerrycan",
	&"canabis_light",
	&"canabis_dry_rack",
	&"canabis_jar_empty",
	&"canabis_packaging_station",
	&"water_pump",
	&"water_sprinkler",
	&"water_pipe",
]
const ZAKARIA_STOCK: Array[StringName] = [
	&"money_printer_rack_small",
	&"money_printer_rack_medium",
	&"money_printer_rack_large",
]
const GUN_STOCK: Array[StringName] = [
	&"pistol",
	&"pistol_ammo",
	&"shotgun",
	&"shotgun_shell",
	&"rifle",
	&"rifle_ammo",
	&"knife",
	&"police_baton",
	&"grenade",
	&"body_vest",
	&"body_vest_medium",
	&"basic_helmet",
]
## The black market: guns, every kind of round, picks, masks and vests,
## heist tools and explosives, nothing to swing. It is the crew's only gear
## shop (the Mission Planner sells none). No `unlock_tier` gate
## ([constant UNGATED_VENDORS]): selling what the street dealer still holds
## back is the whole point of a black market, and the prices do the gating (a
## rifle is $1090 here, [constant VENDOR_MARKUP]). Rows whose UPGRADES perk is
## not bought stay on the shelf but locked ([method shop_locked]).
const BLACKMARKET_STOCK: Array[StringName] = [
	&"pistol",
	&"pistol_ammo",
	&"shotgun",
	&"shotgun_shell",
	&"rifle",
	&"rifle_ammo",
	&"lockpick",
	&"advanced_lockpick",
	&"robber_mask",
	&"body_vest",
	&"body_vest_medium",
	&"drill",
	&"grenade",
	&"trap_bomb",
]
## Vendors whose rows wait for their UPGRADES perk ([method shop_locked]).
const PERK_GATED_VENDORS: Array[StringName] = [&"blackmarket_vendor"]
## Vendors whose stock ignores [member ItemData.unlock_tier].
const UNGATED_VENDORS: Array[StringName] = [&"blackmarket_vendor"]
## Price multiplier per vendor archetype ([method vendor_price]); the rest
## sell at [method shop_price]. Shelves, sell-back and fit-outs never use it.
const VENDOR_MARKUP: Dictionary = {&"blackmarket_vendor": 1.3}
## Hot food stays at the pizzeria; the gas station keeps the shelf snacks.
const PIZZERIA_STOCK: Array[StringName] = [
	&"pizza_slice",
	&"pizza_whole",
	&"burger",
	&"hotdog",
	&"coffee",
	&"water_bottle",
	&"energy_drink",
]
## Prepared counter food: only the pizzeria sells it. Markets sell meat raw.
const PIZZERIA_ONLY: Array[StringName] = [&"pizza_slice", &"pizza_whole", &"burger", &"hotdog"]
## Only made at the stove, never sold at the counter.
const NOT_SOLD_FOOD: Array[StringName] = [
	&"steak_cooked", &"steak_burnt",
	&"steak_ribeye_cooked", &"steak_ribeye_burnt",
	&"burger_patty", &"burger_patty_burnt",
]
const CASINO_BAR_STOCK: Array[StringName] = [
	&"energy_drink",
	&"water_bottle",
	&"coffee",
	&"pack_of_cigarettes",
	&"whisky",
	&"champagne",
]
## Bottles only the casino bartender pours: kept off the grocery and gas
## station shelves.
const BAR_ONLY: Array[StringName] = [&"whisky", &"champagne"]

# Replicated.
var net_position: Vector3 = Vector3.ZERO
var net_yaw: float = 0.0
var net_state: int = 0
var net_drag: Vector3 = Vector3.ZERO
var net_carried_by: int = 0
var net_call: float = 0.0
## 0..1 eye meter: how close this citizen is to reacting to a drawn gun.
var net_suspicion: float = 0.0
var health: float = 50.0

var home_position: Vector3 = Vector3.ZERO
## Walking back to [member home_position] after a chase ran too far.
var _returning := false
var display_name: String = "Citizen"
var walk_speed: float = 1.5
var spawned_at: float = 0.0
var _cull_range: float = 0.0
var _route_walked: float = 0.0
## A wander pick running on a worker thread ([method _pick_target]).
var _wander_job: NpcNav.PathJob = null
## The navigation component: every move this body makes goes through it
## (walks, chases, lanes, flight, doors, detours). See [NpcMover].
var nav: NpcMover = NpcMover.new(self)
var _panic_left: float = 0.0
var _panic_from := Vector3.ZERO
var _panic_ignore_until: float = 0.0
var ped_brain: PedestrianBrain
var ped_group: PedestrianGroup
var ped_event: PedestrianEvent
var hangout_point: Node
## [constant STAND_IDLE], [constant STAND_TALK], or [constant STAND_SMOKE].
## Negative when this body is not part of a stationary group.
var stand_pose: int = -1
## When standing around (not a planted group), sometimes play the smoke clip.
var idle_smoke: bool = false
## Pose whose clip is currently playing, and the time it ends.
var _stand_clip_pose: int = -2
var _stand_until: float = 0.0
## Holding a pistol up for an [NpcGuard] fight. Set on every peer by RPC, or
## from the archetype's `armed` (black market guards stand with one out).
var guard_armed := false
## Server. Peer this civilian is swinging back at (see [method react_to_attack]).
var _brawl_peer: int = 0
var _brawl_left := 0.0
var _brawl_ready := 0.0
## Server. The next melee blow (a brawl punch, a [HostileNpc] stab) already
## sent its wind-up ([method _wind_up_melee]).
var _melee_wound := false

@onready var visual: Node3D = $Visual
@onready var character: CharacterVisual = $Visual/Model
@onready var bubble: DialogueBubble = $Bubble
@onready var interactable: Interactable = $Interactable
@onready var sync: MultiplayerSynchronizer = $Sync
@onready var name_tag: Label3D = $Visual/NameTag
@onready var collider: CollisionShape3D = $Collider

var _health_bar: NpcHealthBar
## Street civilians only ([method NpcPickpocket.fits]): their pockets, picked
## from behind while crouched. Null on every other body.
var pickpocket: NpcPickpocket
var _state: int = 0            # 0 idle, 1 walking, 2 talking
var _target: Vector3 = Vector3.ZERO
var _idle_timer: float = 0.0
## Server: seconds since the last AI think (scheduled ticks past LOD_NEAR).
var _think_timer: float = 0.0
## Server: seconds of coasting not yet applied (_lod 1 / 2 bodies nobody sees).
var _coast_owed: float = 0.0
var _lod: int = 0
var _lod_timer: float = 0.0
var _rest_pos := Vector3.INF
var _rest_yaw := 0.0
var _rest_time := 0.0
## Round-robin turn for scheduled thinks, so a crowd does not think at once.
var _think_slot: int = 0
## Server: AI ticks run so far (full or scheduled). Smoke reads it.
var _thinks: int = 0
static var _next_think_slot: int = 0
## Server: seconds left on the forced full-rate tick (see _hold_full).
var _full_left: float = 0.0
## Server: seconds a calm body near a player skipped (NEAR_IDLE_THINK), paid
## into its next think.
var _near_owed: float = 0.0
## Skips its tick: frozen far from every player (server) or hidden past this
## client's cull range. See _sleep / sweep_sleepers.
var _asleep := false
## In [member _sleepers] (entries are dropped lazily by the sweep).
var _listed := false
static var _sleepers: Array = []
static var _sweep_cursor: int = 0
## Physics frame of the last sweep: no sweep running, nobody falls asleep.
static var _sweep_frame: int = -1000
## _is_server() for this physics frame (see _physics_process).
static var _server_frame: int = -1
static var _server_now := true

## Floor guard (host, [method _guard_floor]). Seconds between looks.
const GROUND_CHECK := 0.5
## Below the last floor it stood on by this much while still falling faster
## than [constant LOST_FALL_SPEED] (m/s; a body running down stairs is off
## the floor between steps, never falling that fast), or by
## [constant LOST_DEEP] whatever it does: fell through the map.
const LOST_DROP := 4.0
const LOST_FALL_SPEED := 6.0
const LOST_DEEP := 20.0
## Off the floor, gravity piling up past this (m/s down) and not moving down
## for [constant STUCK_CHECKS] looks in a row: wedged in geometry.
const STUCK_FALL_SPEED := 6.0
const STUCK_CHECKS := 3
## Moved this far flat between two looks: a teleport, not a walk (the last
## floor is measured again from the new spot).
const JUMP_RESET := 8.0
## Physics ticks between an interior waking and the settle ray (its floors
## are back in the physics space by then).
const SETTLE_TICKS := 2
## Floor rays: from this far above the feet down to this far below. A spot
## up to [constant FLOOR_RAY_UP] into the floor (or a step) is lifted onto
## it; anything higher over the spot is a table, a bench or a ceiling, not
## its floor (from 1 m up, a spot by a kerb-side bench stood the body on it).
const FLOOR_RAY_UP := 0.35
const FLOOR_RAY_DOWN := 3.0
const FLOOR_MASK := 1 | 16
## [method spawn_floor]: a spot this far over the floor is left as it is.
const SPAWN_HOVER := 0.5
## [method stand_clear]: a standing body's capsule, from this far over the
## feet (stairs and kerbs under it are not in the way) to head height.
const STAND_RADIUS := 0.28
const STAND_HEIGHT := 1.7
const STAND_LIFT := 0.4
const STAND_MASK := 1 | 16 | 128
## [method clear_floor_near]: rings searched round a blocked spot, metres.
const STAND_RINGS: Array[float] = [0.6, 1.2, 2.0, 3.0, 4.5, 6.0]

## Host: bodies put back on the floor by [method _recover_ground] (smoke, probes).
static var ground_recoveries := 0
## Kill switch for the floor guard and the spawn floor snap
## ([method _guard_floor], [method spawn_floor]).
static var floor_guard := true
static var _stand_probe: PhysicsShapeQueryParameters3D
## This body runs the floor guard ([method _guard_floor]): crews and the
## people a job puts on the map. Set in a subclass _init.
var floor_guarded := false
## Server, floor guard ([method _guard_floor]).
var _ground_left := 0.0
## Where it last stood on a floor (INF: not known yet, measured from the next look).
var _ground_ref := Vector3.INF
var _ground_last := Vector3.INF
var _ground_stuck := 0
var _ground_moves := 0
var _ground_home: BuildingInterior
var _ground_home_at := Vector3.INF
## The interior this body keeps awake while it hunts in it ([method _keep_awake]).
var _awake_hold: BuildingInterior
## Server. Standing in a sleeping interior: its floors collide with nothing,
## so the body holds still until it wakes ([method _guard_floor]).
var floor_held := false
var _floor_settle := 0
var _rest_ticks: int = 0
## Pauses the rig while the body is off camera (see _cull_visual).
var _screen: VisibleOnScreenNotifier3D
var _gravity: float = 9.8
var _talking_to: int = 0
## Server. A scripted encounter ([WorldEvents]: the police visit, the borrower)
## that owns this body's talk for as long as it runs. Its
## `npc_talk_opened(npc, player) -> bool` (E on the body, before the body is
## claimed) and `npc_option(npc, option_id, peer) -> bool` (a reply picked)
## run before the normal talk; true = handled.
var talk_owner: Object
var _step_phase: float = 0.0
var _ragdolling := false
var _ragdoll_left := 0.0
var _stand_capsule_height := 0.0
var _stand_collider_y := 0.0
var _crouch_collider := false
var _last_hit_from := Vector3.ZERO
var _last_knock := 4.0
var _last_shot_dir := Vector3.ZERO
## Tag from the last hit: &"player", &"crew", &"police"...
var _last_source: StringName = &""
## Server: the player peer behind the last hit, 0 when it was not a player's
## ([method apply_player_hit]). Kill credit ([Achievements]).
var last_hit_peer: int = 0
## Limbs this body has lost ([Dismember] bits; replicated, so a late joiner
## and a peer the corpse comes into range of see the same body).
var limb_mask: int = 0
## Server: when it died ([constant Dismember.CORPSE_GRACE_MSEC]).
var _died_msec: int = 0
var _corpse_blood_msec: int = -100000
var _pending_hit_peer: int = 0
## Server: peers who already searched this body (each counts once).
var _searched_by: Dictionary = {}
var inventory: Inventory
var storage_label: String = "Pockets"
var _looting_peer: int = 0
var _rob_open := false
var _pockets_ready := false
var _rob_odds: Dictionary = {}
## Every peer: a shopkeeper with their hands up (someone talked to them with a
## gun drawn). The host decides and replicates it.
var _hands_up := false
const HANDS_UP_CLIP := &"hands_up"
## This citizen already took a pack, or already ran. No second pitch.
var _weed_sold := false
var _weed_odds: Dictionary = {}
var _calling_peer: int = 0
var _call_progress: float = 0.0
## Server: the 911 call in flight reports a lethal crime (a shooting, a
## killing): it lands as WANTED, else UNDER ARREST
## ([method PoliceChaseDirector.mark_crime]).
var _call_lethal := false
var _call_meter: Node3D
var _spot_timer: float = 0.0
## peer_id -> ticks_msec until this citizen reacts to that player's gun again.
var _spot_cooldown: Dictionary = {}
var _suspicion: float = 0.0
var _suspect_peer: int = 0
var _suspect_seen := false
var _suspect_dist: float = 0.0
## What the suspicion eye is on: &"gun" (a drawn weapon) or &"car" (a car
## being stolen, [method _car_theft_in_view]).
var _suspect_kind: StringName = &"gun"
## Server: peer id -> msec until which a crime this body saw keeps that player
## in its eye (a citizen: a car theft, [method note_car_theft]; an officer:
## [method PoliceNpc.witness_crime]).
var _witnessed: Dictionary = {}
## peer_id -> { "id": StringName, "page": int } for multi-page quest talks.
var _quest_talk_by_peer: Dictionary = {}


func _enter_tree() -> void:
	set_multiplayer_authority(1)


func _ready() -> void:
	add_to_group(GROUP)
	# Moved in physics ticks (server AI, client lerp): drawn interpolated.
	PhysicsUtil.interpolate(self)
	collision_layer = 4          # layer 3: NPC
	collision_mask = 1 | 16 | 128  # World + PlacedProp + Vehicle
	_think_slot = _next_think_slot
	_next_think_slot += 1
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	StepMover.configure(self, max_step_height)

	_health_bar = NpcHealthBar.new()
	_health_bar.name = "HealthBar"
	add_child(_health_bar)
	if NpcPickpocket.fits(self):
		pickpocket = NpcPickpocket.new()
		add_child(pickpocket)
	# On the body root, not under Visual: a hidden parent never reports on screen.
	# Grown past the body so rigs at the frame edge (and their shadows) keep moving.
	# Headless has no camera to report anything, so it skips the check.
	if DisplayServer.get_name() != "headless":
		_screen = VisibleOnScreenNotifier3D.new()
		_screen.name = "OnScreen"
		_screen.aabb = AABB(Vector3(-1.5, -0.5, -1.5), Vector3(3.0, 3.2, 3.0))
		add_child(_screen)
	_bind_loot_inventory()

	# Loose stacks on the same look win over talking / searching
	# ([member Interactable.yields_to_pickups]): one dropped at his feet.
	interactable.yields_to_pickups = true
	_apply_archetype()
	interactable.interacted.connect(_on_interacted)
	_restore_route_meta()
	_restore_stand_meta()
	if not pinned:
		_ensure_brain()

	if home_position == Vector3.ZERO:
		home_position = global_position
	net_position = global_position

	if not NetUtil.is_server(self):
		# Clients never simulate: they follow the replicated transform.
		set_physics_process(true)
		if health < max_health - 0.1:
			_show_health_bar()


func configure(kind: StringName, spawn_point: Vector3, radius: float,
		model_path: String = "") -> void:
	archetype = kind
	home_position = spawn_point
	wander_radius = radius
	spawned_at = Time.get_ticks_msec() / 1000.0
	# The archetype's own body wins in [method _apply_archetype]: hand it to
	# the visual now, so its _ready builds that rig (and the blend graph) once
	# instead of building [param model_path] first and swapping.
	var own := String(DialogueBank.archetype(kind).get("model", ""))
	if not own.is_empty() and model_override.is_empty():
		model_path = own
	if not model_path.is_empty():
		var vis := get_node_or_null("Visual/Model") as CharacterVisual
		if vis != null:
			vis.set_model_path(model_path)


func is_busy() -> bool:
	if _looting_peer != 0 or (pickpocket != null and pickpocket.active()):
		return true
	if is_dead():
		return false
	if _returning:
		return true
	if _calling_peer != 0:
		return true
	if _panic_left > 0.0 or _brawl_peer != 0:
		return true
	if ped_group != null and ped_group.huddling:
		return true
	return _ragdolling or net_carried_by != 0 or _talking_to != 0 or ped_event != null


func is_pinned() -> bool:
	if nav.route != null:
		return pinned
	return pinned or wander_radius < 0.51


## Hangout / group-point binding. No sidewalk spline — they wander around
## [member home_position] and hide past [param cull_range].
func bind_hangout(home: Vector3, radius: float, cull_range: float = 28.0,
		speed: float = 0.0, point: Node = null) -> void:
	nav.route = null
	home_position = home
	wander_radius = maxf(radius, 1.5)
	_cull_range = cull_range
	hangout_point = point
	if speed > 0.05:
		walk_speed = speed


## Stay planted and cycle stand clips. Used by [NpcStationaryGroup].
func bind_stand(yaw: float, cull_range: float, point: Node, pose: int) -> void:
	pinned = true
	# Hangout civilians still clock a drawn weapon; other posts do not.
	spots_guns = point is NpcGroupPoint
	wander_radius = 0.0
	nav.route = null
	home_position = global_position
	_cull_range = cull_range
	hangout_point = point
	stand_pose = clampi(pose, STAND_IDLE, STAND_SMOKE)
	set_world_yaw(yaw)
	net_yaw = yaw
	_state = 0
	if ped_brain != null:
		ped_brain.queue_free()
		ped_brain = null


func raise_hangout_alert(target: Node) -> void:
	if hangout_point != null and is_instance_valid(hangout_point) \
			and hangout_point.has_method("raise_alert"):
		hangout_point.call("raise_alert", target)


func _restore_route_meta() -> void:
	if not has_meta(&"route_path"):
		return
	var path := NodePath(str(get_meta(&"route_path")))
	call_deferred("_bind_route_path", path)


func _bind_route_path(path: NodePath) -> void:
	var route := get_node_or_null(path)
	if route == null:
		return
	bind_route(route, float(get_meta(&"route_offset", 0.0)),
		float(get_meta(&"route_cull", 28.0)), float(get_meta(&"route_speed", 0.0)),
		bool(get_meta(&"route_loop", true)), bool(get_meta(&"route_ping", false)))


func _restore_stand_meta() -> void:
	if not has_meta(&"stand_pose"):
		return
	var path := NodePath(str(get_meta(&"stand_group", "")))
	var point: Node = null
	if not path.is_empty():
		point = get_node_or_null(path)
	bind_stand(float(get_meta(&"stand_yaw", world_yaw())),
		float(get_meta(&"stand_cull", 28.0)), point, int(get_meta(&"stand_pose")))


func _apply_archetype() -> void:
	var data := DialogueBank.archetype(archetype)
	display_name = data["display_name"]
	walk_speed = float(data["walk_speed"])
	if data.has("wander_radius"):
		wander_radius = float(data["wander_radius"])
	if bool(data.get("pinned", false)):
		pinned = true
	# Archetype rows with `spots_guns: false` (the Gardener) never fill the
	# suspicion eye or panic at a drawn gun; rows without it keep the default.
	if data.has("spots_guns"):
		spots_guns = bool(data["spots_guns"])
	max_health = float(data.get("max_health", max_health))
	if NetUtil.is_server(self) or health <= 0.0:
		health = max_health
	var tint: Color = data["tint"]
	var height: float = float(data["height"])

	if character != null:
		var model_path := model_override if model_override != "" else String(data.get("model", ""))
		# Spawned with this body already (see [method configure]): the
		# visual's _ready built it; a second set_model_path rebuilt the
		# graph, worn pieces and look for nothing.
		if not model_path.is_empty() and character.model_path() != model_path:
			character.set_model_path(model_path)
		var scale_factor := height / CharacterVisual.BASE_HEIGHT
		character.scale = Vector3(scale_factor, scale_factor, scale_factor)
		if tint != Color.WHITE:
			character.apply_tint(Color.WHITE.lerp(tint, 0.42))
		apply_random_look(data.get("look", ""))

	var top := character.visual_height() if character != null else height
	if bubble != null:
		bubble.position.y = top + 0.28
	if _health_bar != null:
		_health_bar.position = Vector3(0.0, top + 0.22, 0.0)
	if name_tag != null:
		name_tag.visible = false
	interactable.display_name = display_name
	# A name that is also a word ("Door", the bouncer) has its own msgctxt.
	interactable.name_context = StringName(data.get("name_context", &""))
	interactable.verb = "Talk to"
	_size_talk_volume(data)
	interactable.refresh_visuals()
	storage_label = "%s's pockets" % display_name
	_refresh_living_interactable()
	_apply_outfit(data)


## Archetype rows with `talk_radius` (and `talk_height`, m) get a talk volume
## of their own size instead of the scene's wide cylinder (0.7 x 2.2 m),
## from the floor up: the scrapper's hugs his body, so stacks dropped by his
## counter are not under it. The scene's shape is shared by every NPC, so
## this one gets its own copy.
func _size_talk_volume(data: Dictionary) -> void:
	if not data.has("talk_radius"):
		return
	var col := interactable.get_node_or_null(^"Shape") as CollisionShape3D
	if col == null or not (col.shape is CylinderShape3D):
		return
	var cyl := (col.shape as CylinderShape3D).duplicate() as CylinderShape3D
	cyl.radius = float(data["talk_radius"])
	cyl.height = float(data.get("talk_height", cyl.height))
	col.shape = cyl
	col.position.y = cyl.height * 0.5


## Worn pieces ([member outfit], else the archetype's `worn`) go on through
## the same path players use. `worn` may be a list of worn strings: each body
## wears one, picked by [method look_seed]. An archetype with `armed: true`
## stands with a pistol in hand, arms down ([member guard_armed]); the aim
## pose only comes up in a fight. Data on every peer, so no RPC.
func _apply_outfit(data: Dictionary) -> void:
	var worn := outfit if outfit != "" else pick_worn(data.get("worn", ""))
	worn_string = worn
	if character != null and worn != "":
		character.set_worn_pieces(ClothingCatalog.worn_pieces(worn))
	if bool(data.get("armed", false)):
		guard_armed = true
		if character != null:
			character.set_held_item(&"pistol")
			character.set_weapon_overlay(false)


## Seed for this body's random look and outfit pick, the same on every peer:
## a placed body's path inside the scene that placed it, a spawned body's
## `npc_<id>` name (the spawn id rides the payload).
func look_seed() -> int:
	var key := String(owner.get_path_to(self)) if owner != null else String(name)
	return key.hash()


func _look_rng(salt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = look_seed() + salt
	return rng


## [param look] `"random"` (archetype or gang data): a seeded
## [method CharacterLook.random] on a customizable body (BaseCharacterPSX):
## skin, hair, shirt / jeans / boot colours, eyes and mouth. Every peer rolls
## the same one, so no RPC. Other values or bodies keep the model as is.
func apply_random_look(look: Variant) -> void:
	if character == null or String(look) != "random" or not character.is_customizable():
		return
	character.set_look(CharacterLook.random(_look_rng(0)))


## A worn string as is; a list of them gives one per body (seeded).
func pick_worn(raw: Variant) -> String:
	if raw is Array:
		var options := raw as Array
		if options.is_empty():
			return ""
		return String(options[_look_rng(1).randi() % options.size()])
	return String(raw)


## Street talk / pick-up while this NPC is alive. Harbour Boys stay hostile
## and are only usable as a corpse to search.
func can_talk() -> bool:
	return true


func can_carry() -> bool:
	return true


func _refresh_living_interactable() -> void:
	if interactable == null or is_dead() or _ragdolling:
		return
	interactable.enabled = can_talk()
	if can_talk():
		interactable.verb = "Talk to"
		interactable.prompt_provider = NpcPickpocket.prompt_for.bind(self) if pickpocket != null else Callable()
		interactable.refresh_visuals()


# --------------------------------------------------------------------------
# Simulation
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if NetUtil.is_server(self) and _pins_full_rate():
		_lod = 0
		_hold_full()
		if sync != null:
			sync.replication_interval = LOD_INTERVAL[0]
	# Asleep on this peer: the street director's sweep looks after it (_doze).
	if _asleep or _vacant:
		return
	if floor_guarded and floor_guard and NetUtil.is_server(self) and _guard_floor(delta):
		_tick_held(delta)
		return
	if _ragdolling:
		_tick_ragdoll(delta)
		return

	# Every body in the world gets the same answer: ask once per physics frame.
	var frame := Engine.get_physics_frames()
	if frame != _server_frame:
		_server_frame = frame
		_server_now = NetUtil.is_server(self)
	if _server_now:
		_tune_sync_rate(delta)
	if not _server_now:
		# A body that already sits on its streamed pose skips the writes: each
		# one moves the physics body and re-walks the whole rig, and the lerp
		# never lands exactly, so every replicated NPC (standing vendors,
		# residents, bodies far out of view) was rewritten every tick.
		# Hidden on this peer (past its cull range) it stops ticking: the sweep
		# keeps it on its pose five times a second and wakes it once it shows.
		if global_position.distance_squared_to(net_position) > 0.000001 \
				or absf(angle_difference(world_yaw(), net_yaw)) > 0.001:
			var weight := 1.0 - exp(-12.0 * delta)
			# One transform write: each moves the body and re-walks the rig.
			global_transform = Transform3D(
				Basis(Vector3.UP, lerp_angle(world_yaw(), net_yaw, weight)),
				global_position.lerp(net_position, weight))
		_update_visual()
		if visual != null and not visual.visible:
			_sleep()
		return

	_lod_timer -= delta
	if _lod_timer <= 0.0:
		_lod_timer = 0.5
		_update_lod()
		_release_stale_claims()
		if _asleep:
			return

	# Out of every player's view range (_lod 1 / 2): the distance check can
	# wait for this body's turn too (a tenth of a second or so). Nobody sees
	# it walk (bar the host's own camera on a long view distance), so the
	# coast is paid in one transform write on the next tick that runs.
	if _lod != 0 and _full_left <= 0.0 and _panic_left <= 0.0 and _brawl_peer == 0 \
			and (frame + _think_slot) % int(LOD_THINK[_lod]) != 0:
		_think_timer += delta
		if visual != null and visual.visible:
			_coast(delta)
		else:
			_coast_owed += delta
		return
	if _coast_owed > 0.0:
		_coast(_coast_owed)
		_coast_owed = 0.0

	if _panic_left > 0.0 or _brawl_peer != 0:
		_lod = 0
		if sync != null:
			sync.replication_interval = LOD_INTERVAL[0]
		_thinks += 1
		_simulate(delta)
		_update_visual()
		return

	var nearest := distance_to_nearest_player()
	# Near a player, or busy with one: the whole AI every tick.
	var full := nearest < LOD_NEAR or _needs_full_tick()
	# No players yet (title screen): placed bodies keep living for the menu shot.
	if _lod != 0 and (full or nearest <= _view_range() or (nearest == INF and _cull_range <= 0.1)):
		_lod = 0
		if sync != null:
			sync.replication_interval = LOD_INTERVAL[0]
	if full:
		_full_left -= delta
		_think_timer = 0.0
		# Standing calm near a player: think on this body's turn. A walk, a
		# notice meter, a talk or anything busy is back on every tick at once.
		if (frame + _think_slot) % NEAR_IDLE_THINK != 0 and not _needs_full_tick() and _calm_idle():
			_near_owed += delta
			return
		var step := delta + _near_owed
		_near_owed = 0.0
		_thinks += 1
		_simulate(step)
		_update_visual()
		return

	# Past LOD_NEAR nobody can be seen or reached soon: think on this body's
	# turn and keep walking in between, so the walk stays smooth.
	_think_timer += delta
	if (frame + _think_slot) % int(LOD_THINK[_lod]) != 0:
		_coast(delta)
		return
	var step := _think_timer
	_think_timer = 0.0
	_thinks += 1
	_simulate(step)
	_update_visual()


## Server: states that need the AI every tick wherever the players are.
func _needs_full_tick() -> bool:
	return _full_left > 0.0 or _panic_left > 0.0 or _brawl_peer != 0 or _talking_to != 0 \
		or _looting_peer != 0 or _calling_peer != 0 or _suspicion > 0.0 or _returning \
		or net_carried_by != 0 or _hands_up or (pickpocket != null and pickpocket.active())


## Server: standing still and calm (not walking or talking, nothing busy, on
## the floor), so inside LOD_NEAR the AI may think on every
## [constant NEAR_IDLE_THINK]-th tick. Subclasses with a standing state that
## must react every tick return false for it.
## Server: a body in someone's view (_lod 0) streamed its pose 20 times a
## second while it stood still: vendors, groups, hangout idlers (about 600 B/s
## per body per client, most of a busy street's NPC traffic). Now, like parked
## cars ([method Vehicle._tune_sync_rate]): once the streamed pose has not
## changed for [constant SYNC_REST_AFTER] the Sync drops to
## [constant SYNC_REST]; the first tick it changes it is back on
## [constant LOD_INTERVAL][0] (and goes out within that). Runs after the
## subclasses' full-rate pins, on last tick's pose.
func _tune_sync_rate(delta: float) -> void:
	if sync == null or _lod != 0:
		return
	if net_position.distance_squared_to(_rest_pos) > 0.000001 \
			or absf(angle_difference(net_yaw, _rest_yaw)) > 0.001:
		_rest_pos = net_position
		_rest_yaw = net_yaw
		_rest_time = 0.0
		if sync.replication_interval != LOD_INTERVAL[0]:
			sync.replication_interval = LOD_INTERVAL[0]
		return
	_rest_time += delta
	if _rest_time >= SYNC_REST_AFTER and sync.replication_interval != SYNC_REST:
		sync.replication_interval = SYNC_REST


## A 0..1 meter as it is streamed: in steps of 0.02, so a meter that moves
## every tick is not a reliable packet every tick (0 stays 0, full stays full,
## anything above 0 shows).
static func net_meter(value: float) -> float:
	if value <= 0.0 or value >= 1.0:
		return value
	return maxf(snappedf(value, 0.02), 0.02)


func _calm_idle() -> bool:
	return _state == 0 and not is_busy() and is_on_floor() \
		and velocity.x * velocity.x + velocity.z * velocity.z < 0.0001


## Server: keeps this body on the full tick for [constant FULL_HOLD] seconds
## (a hit, a chase, a notice meter). Subclasses call it every tick they are busy.
func _hold_full() -> void:
	_full_left = FULL_HOLD
	_wake()


## Subclasses: true while this body must think every tick and stream at the
## full rate (a hunt, the walk back, a notice meter, a march). Pinned at the
## top of the server tick and in [method _update_lod]; false here.
func _pins_full_rate() -> bool:
	return false


## Scheduled ticks between thinks: carry on at the last velocity without a
## collision sweep. The next think's move_and_slide settles the body on the
## floor and out of anything it brushed (centimetres at walking pace).
func _coast(delta: float) -> void:
	if velocity.x * velocity.x + velocity.z * velocity.z < 0.0001:
		return
	global_position += Vector3(velocity.x * delta, 0.0, velocity.z * delta)
	net_position = global_position


## Server: idle enough to stop ticking while every player is far away.
func _can_freeze() -> bool:
	return _state != 1 and not _ragdolling and not _needs_full_tick() and not is_busy() \
		and velocity.x * velocity.x + velocity.z * velocity.z < 0.01


## Stops this body's tick. Server: frozen past [constant FREEZE_RANGE] of
## every player. Clients: hidden past this peer's cull range. The street
## director's [method sweep_sleepers] visits it a few times a second.
func _sleep() -> void:
	# Nothing would wake it without the sweep (a world with no NpcDirector).
	if _asleep or Engine.get_physics_frames() - _sweep_frame > SLEEP_SWEEP_TICKS * 4:
		return
	_asleep = true
	if NetUtil.is_server(self):
		velocity = Vector3.ZERO
	if not _listed:
		_listed = true
		_sleepers.append(self)


func _wake() -> void:
	if not _asleep:
		return
	_asleep = false
	_lod_timer = 0.0
	_think_timer = 0.0


## One sweep visit while asleep. Returns true once the body is awake again.
func _doze() -> bool:
	if NetUtil.is_server(self):
		if _ragdolling or _needs_full_tick() or is_busy() \
				or distance_to_nearest_player() <= WAKE_RANGE:
			_wake()
			return true
		# The host's own view reaches this far only on a long view distance.
		if _view_range() * GameConfig.view_scale() > WAKE_RANGE:
			_apply_cull()
		return false
	# Client: stay on the streamed pose while hidden, and wake once it should
	# show (_apply_cull holds every hide / show rule, subclasses included).
	if global_position.distance_squared_to(net_position) > 0.000001 \
			or absf(angle_difference(world_yaw(), net_yaw)) > 0.001:
		global_transform = Transform3D(Basis(Vector3.UP, net_yaw), net_position)
		# Hidden while it jumped: it shows where it is, not sliding over.
		reset_physics_interpolation()
	_apply_cull()
	if _ragdolling or net_carried_by != 0 or (visual != null and visual.visible):
		_wake()
		return true
	return false


## Visits a slice of the bodies asleep on this peer, so each is seen every
## [constant SLEEP_SWEEP_TICKS] physics ticks. [NpcDirector] calls it every
## physics tick on every peer.
static func sweep_sleepers() -> void:
	_sweep_frame = Engine.get_physics_frames()
	var left := ceili(float(_sleepers.size()) / float(SLEEP_SWEEP_TICKS))
	while left > 0 and not _sleepers.is_empty():
		left -= 1
		if _sweep_cursor >= _sleepers.size():
			_sweep_cursor = 0
		var raw: Variant = _sleepers[_sweep_cursor]
		var npc: Npc = raw as Npc if is_instance_valid(raw) else null
		if npc != null and npc._asleep and npc.is_inside_tree() \
				and not npc.is_queued_for_deletion() and not npc._doze():
			_sweep_cursor += 1
			continue
		if npc != null:
			npc._listed = false
			npc._wake()
		_sleepers[_sweep_cursor] = _sleepers.back()
		_sleepers.pop_back()


func _tick_ragdoll(delta: float) -> void:
	if interactable != null and character != null:
		interactable.position = to_local(character.hips_world_position())
	if net_carried_by != 0:
		if not NetUtil.is_server(self) and character != null:
			character.drag_ragdoll_to(net_drag, delta)
		return
	if NetUtil.is_server(self):
		if _body_left >= 0.0:
			_tick_body_clear(delta)
		_ragdoll_left -= delta
		if _ragdoll_left <= 0.0:
			_finish_ragdoll()


## Server, every ragdoll tick of a dead body that nobody is dragging (a drag
## returns from [method _tick_ragdoll] first, so the clock waits for it).
func _tick_body_clear(delta: float) -> void:
	if is_queued_for_deletion():
		return
	if not _body_clearing and _pockets_open():
		_body_left = maxf(_body_left, BODY_GRACE_SECONDS)
		return
	_body_left -= delta
	if _body_left > 0.0:
		return
	if _body_clearing:
		# Shop staff stay in the tree (hidden at the post) for the guard to
		# stand back up: same node, so every shop link still points at it.
		if VendorGuard.keeps(self):
			_server_vacate()
		else:
			queue_free()
		return
	_body_clearing = true
	_body_left = BODY_FADE_SECONDS
	_spill_stashed_pockets()
	_rpc_body_fade.rpc()


## A player still crouched over these pockets with them open. A looter who
## walked off or died with the window up does not hold the body.
func _pockets_open() -> bool:
	if _looting_peer == 0:
		return false
	var looter := NetUtil.player_for_peer(_looting_peer)
	return looter != null and not looter.is_dead() and _in_loot_reach(looter)


## Server: NPC loot nobody took goes with the body; anything a player put in
## these pockets lands on the floor instead (the whole pocket, as pickups).
func _spill_stashed_pockets() -> void:
	if not _pockets_stashed or inventory == null:
		return
	_pockets_stashed = false
	var at := ragdoll_grab_position() + Vector3.UP * 0.4
	for i in inventory.slots.size():
		if inventory.is_slot_empty(i):
			continue
		var row := inventory.get_slot(i)
		var spot := at + Vector3(randf_range(-0.3, 0.3), 0.0, randf_range(-0.3, 0.3))
		var pickup := WorldRuntime.spawn_pickup(StringName(row.get("id", &"")),
			int(row.get("count", 1)), spot) as ItemPickup
		if pickup != null:
			pickup.adopt_slot_extra(row)
	inventory.clear()


## Every peer holding the body: the clear's fade. Instance transparency on the
## body's own meshes: no material is built, so no shader is compiled or freed.
@rpc("authority", "call_local", "reliable")
func _rpc_body_fade() -> void:
	_body_clearing = true
	if interactable != null:
		interactable.enabled = false
	_hide_head_meters()
	# A looter who walked off with the pockets still up: shut them.
	var sheet := UIManager.find_window(&"inventory") as InventoryWindow
	if sheet != null and sheet.is_open and sheet.loot_container() == self:
		sheet.close()
	var meshes := find_children("*", "GeometryInstance3D", true, false)
	create_tween().tween_method(_set_body_fade.bind(meshes), 0.0, 1.0, BODY_FADE_SECONDS)


func _set_body_fade(amount: float, meshes: Array[Node]) -> void:
	for node: Node in meshes:
		if is_instance_valid(node):
			(node as GeometryInstance3D).transparency = amount


## True while the body clear's fade runs (smoke, tools).
func is_body_clearing() -> bool:
	return _body_clearing


func _simulate(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0

	if _calling_peer != 0:
		_tick_call(delta)
	elif _panic_left <= 0.0 and _talking_to == 0 and _brawl_peer == 0:
		_tick_gun_spot(delta)
	if _suspicion > 0.0 and (_calling_peer != 0 or _panic_left > 0.0 or _brawl_peer != 0):
		_clear_suspicion()
	if _brawl_peer != 0:
		_simulate_brawl(delta)
	elif _panic_left > 0.0:
		_simulate_panic(delta)
	elif pickpocket != null and pickpocket.active():
		# A hand in his pocket: he stands where he is until the sheet shuts.
		ped_stand(delta)
	elif _is_staring():
		_stare_at_suspect(delta)
	elif _talking_to == 0 and _off_stand():
		_walk_back_to_stand(delta)
	elif _talking_to != 0 or pinned:
		ped_stand(delta)
		if pinned:
			_idle_timer -= delta
			if _talking_to == 0:
				_face_stand_yaw(delta)
	elif ped_brain != null:
		ped_brain.tick(delta)
	else:
		ped_tick_route(delta)

	if not _resting_in_place():
		nav.move(delta)

	if _lod == 0 and _state != 2:
		_step_phase += delta * velocity.length()
		if _step_phase > 2.4:
			_step_phase = 0.0
			Sfx.play_at(&"footstep", self, -30.0, randf_range(0.8, 1.0))
		if _panic_left <= 0.0 and randf() < ambient_chance_per_second * delta:
			say_line(_ambient_line())

	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state
	net_call = net_meter(_call_progress) if _calling_peer != 0 else 0.0


## Standing still on the floor: a collision sweep with no motion only costs.
## Vendors, sitters, stands and idling walkers skip it, re-checking the floor
## every [constant REST_RECHECK] ticks. Walking state always moves for real
## (its stuck checks read this tick's contacts).
func _resting_in_place() -> bool:
	if _state == 1 or not is_on_floor() \
			or velocity.x * velocity.x + velocity.z * velocity.z > 0.0001:
		_rest_ticks = 0
		return false
	_rest_ticks += 1
	if _rest_ticks >= REST_RECHECK:
		_rest_ticks = 0
		return false
	return true


func _update_visual() -> void:
	_apply_cull()
	# Host: the hands come down once nobody is holding a gun on them (even
	# while this shopkeeper is culled).
	if _hands_up and NetUtil.is_server(self):
		var holder := NetUtil.player_for_peer(_talking_to) if _talking_to != 0 else null
		if holder == null or not _holds_gun(holder) or is_dead() or _ragdolling:
			_set_hands_up(false)
	if is_dead() or _ragdolling:
		_hide_head_meters()
		_drop_stand_fx()
	if character == null or (visual != null and not visual.visible):
		return
	_sync_call_meter()
	if _hands_up:
		_drop_stand_fx()
		character.play_body_loop(HANDS_UP_CLIP)
		return
	# Player dialogue: stand still, no talk clips.
	if _talking_to != 0:
		_drop_stand_fx()
		character.set_locomotion(0.0)
		return
	if _apply_stand_pose():
		return
	if stand_pose >= 0:
		_drop_stand_fx()
	# Ped huddles / events can still gesture.
	if _wants_talk_pose():
		if not character.is_talking():
			character.set_locomotion(0.0)
		return
	if character.is_talking():
		character.stop_talk()
	if net_state == STATE_PANIC:
		character.set_locomotion(FLEE_SPEED)
	elif net_state == 1:
		character.set_locomotion(walk_speed)
	else:
		character.set_locomotion(0.0)
	if net_state == STATE_BRAWL:
		# Squared up in reach: the fists guard, dropping a while after.
		character.raise_fist_guard()


static func is_crouched_state(state: int) -> bool:
	return state == STATE_CROUCH or state == STATE_CROUCH_MOVE


## Shrink / restore the hitbox to match a crouched pose. Runs on every peer
## from the replicated state so bullets (traced on the server) and the mesh
## (seen on clients) agree. The capsule is a scene sub-resource shared by
## every NPC of that scene, so it is copied before the first resize.
func _sync_crouch_collider(state: int) -> void:
	var want := is_crouched_state(state)
	if want == _crouch_collider or collider == null:
		return
	var capsule := collider.shape as CapsuleShape3D
	if capsule == null:
		return
	if _stand_capsule_height <= 0.0:
		capsule = capsule.duplicate() as CapsuleShape3D
		collider.shape = capsule
		_stand_capsule_height = capsule.height
		_stand_collider_y = collider.position.y
	_crouch_collider = want
	var height := _stand_capsule_height * (CROUCH_CAPSULE_SCALE if want else 1.0)
	capsule.height = height
	collider.position.y = _stand_collider_y - (_stand_capsule_height - height) * 0.5


func is_crouched() -> bool:
	return _crouch_collider


## Chest height for line of sight and aim. Crouching drops it so a low wall hides them.
func los_position() -> Vector3:
	return global_position + Vector3.UP * (0.95 if is_crouched() else 1.5)


## Server: an [NpcGuard] fight drew (or put away) a sidearm.
func guard_arm(on: bool) -> void:
	if NetUtil.is_server(self) and guard_armed != on:
		_rpc_guard_arm.rpc(on)


func guard_fire_fx() -> void:
	if NetUtil.is_server(self):
		_rpc_guard_fire.rpc()


@rpc("authority", "call_local", "reliable")
func _rpc_guard_arm(on: bool) -> void:
	guard_armed = on
	if character == null:
		return
	if on:
		_drop_stand_fx()
	character.set_held_item(&"pistol" if on else &"")
	character.set_weapon_overlay(on)


@rpc("authority", "call_local", "unreliable")
func _rpc_guard_fire() -> void:
	if character != null:
		character.play_weapon_fire()
		character.puff_held_muzzle()
	Sfx.play_at(&"gunshot", self, -9.0, randf_range(0.9, 1.1), 64.0, 9.0)


func _drop_stand_fx() -> void:
	_stand_clip_pose = -2
	if character == null:
		return
	if character.is_talking():
		character.stop_talk()
	if character.is_smoking():
		character.set_smoking(false)


## True while a stationary-group clip is driving the rig.
## When the current clip ends, pick a different idle / talk / smoke pose.
func _apply_stand_pose() -> bool:
	if stand_pose < 0 or character == null or _talking_to != 0:
		return false
	# Chase, panic, and crouch take the rig back. 0 is a planted stand.
	if net_state != 0:
		return false
	if _stand_clip_pose != stand_pose:
		_begin_stand_clip()
	elif _stand_clip_finished():
		stand_pose = _next_stand_pose()
		_begin_stand_clip()
	return true


func _begin_stand_clip() -> void:
	var now := _stand_now()
	match stand_pose:
		STAND_TALK:
			if character.is_smoking():
				character.set_smoking(false)
			character.play_talk()
			var length := character.talk_seconds_left()
			_stand_until = now + (length if length > 0.2 else 1.8)
		STAND_SMOKE:
			if character.is_talking():
				character.stop_talk()
			if not character.is_smoking():
				character.set_smoking(true)
			elif bool(get_meta(&"chain_smoke", false)):
				# Next drag: replay the raise-and-puff.
				character.set_smoking(false)
				character.set_smoking(true)
			character.set_locomotion(0.0)
			_stand_until = now + character.smoke_seconds()
		_:
			if character.is_talking():
				character.stop_talk()
			if character.is_smoking():
				character.set_smoking(false)
			character.set_locomotion(0.0)
			_stand_until = now + character.idle_cycle_seconds()
	_stand_clip_pose = stand_pose


func _stand_clip_finished() -> bool:
	return _stand_now() >= _stand_until


func _next_stand_pose() -> int:
	# A chain smoker (spawn payload `chain_smoke`) never
	# puts the cigarette down.
	if bool(get_meta(&"chain_smoke", false)):
		return STAND_SMOKE
	# Wanderers who smoke do not cycle into a talk clip while alone.
	if idle_smoke and not pinned:
		if stand_pose == STAND_SMOKE:
			return STAND_IDLE
		return STAND_SMOKE if randf() < 0.4 else STAND_IDLE
	return (stand_pose + 1 + randi() % 2) % 3


func _stand_now() -> float:
	return Time.get_ticks_msec() * 0.001


func _wants_talk_pose() -> bool:
	if _talking_to != 0:
		return true
	if ped_group != null and ped_group.huddling:
		return true
	if _state == 1 or _state == STATE_PANIC:
		return false
	if ped_event != null and is_instance_valid(ped_event) \
			and ped_event.event_type == PedestrianEvent.EventType.TALK:
		return true
	return net_state == 2 and _state == 2


func _apply_cull() -> void:
	if visual == null:
		return
	var local := _local_player()
	if local == null:
		return
	var dist := _viewer_position(local).distance_to(global_position)
	# This peer's view-distance setting. Visual only: the server's AI and
	# replication bands stay on the unscaled _view_range.
	_cull_visual(dist <= _view_range() * GameConfig.view_scale(), dist)


## Shows or hides the rig for this peer's camera. Hidden and off-screen rigs
## still cost a full AnimationTree + skeleton update per frame, so the Visual
## subtree stops processing then; ragdolls keep running so a far body still
## settles. On screen, rigs past [constant ANIM_NEAR] step less often.
func _cull_visual(show: bool, dist: float) -> void:
	if visual.visible != show:
		visual.visible = show
		# A hidden body needs no on-screen check either.
		if _screen != null:
			_screen.visible = show
	var animate := _ragdolling or (show and (_screen == null or _screen.is_on_screen()))
	var want_mode := Node.PROCESS_MODE_INHERIT if animate else Node.PROCESS_MODE_DISABLED
	if visual.process_mode != want_mode:
		visual.process_mode = want_mode
	if not animate or character == null:
		return
	var step := 0.0
	if dist > ANIM_FAR:
		step = ANIM_FAR_STEP
	elif dist > ANIM_NEAR:
		step = ANIM_MID_STEP
	if character.anim_step != step:
		character.anim_step = step


## Distance past which this body hides (times [method GameConfig.view_scale]
## on each peer) and drops to the slow AI tick.
func _view_range() -> float:
	return _cull_range if _cull_range > 0.1 else UNBOUND_CULL


## This peer's cull point ([method PlayerViews.cull_point]: the cinematic
## camera while the opening plays, else the body or its car).
func _viewer_position(local: Node3D) -> Vector3:
	return PlayerViews.cull_point(local) if local != null else global_position


func _local_player() -> Node3D:
	return PlayerViews.local_player(get_tree())


func _enter_idle() -> void:
	_state = 0
	_idle_timer = randf_range(idle_time_range.x, idle_time_range.y)
	if idle_smoke and _talking_to == 0 and randf() < 0.5:
		stand_pose = STAND_SMOKE
	elif idle_smoke:
		stand_pose = STAND_IDLE


## After a leash break: walk home, then idle at the spawn.
func _simulate_return(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0
	var to_home := home_position - global_position
	to_home.y = 0.0
	if to_home.length() <= 1.6:
		_returning = false
		velocity.x = 0.0
		velocity.z = 0.0
		_enter_idle()
		net_position = global_position
		net_yaw = world_yaw()
		net_state = _state
		return
	nav.chase(home_position, delta, walk_speed)
	_state = 1
	nav.move(delta)
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state


func _pick_target() -> void:
	if nav.route != null and is_instance_valid(nav.route):
		_state = 1
		return
	if is_pinned():
		_enter_idle()
		_idle_timer = 20.0
		return
	# The pick runs on a worker thread: ask, stand a moment, take the answer
	# (unless the body was moved off the spot it asked from meanwhile).
	if _wander_job != null:
		if not _wander_job.is_done():
			_state = 0
			_idle_timer = 0.05
			return
		var job := _wander_job
		_wander_job = null
		if job.from.distance_to(global_position) <= 1.0:
			nav.clear()
			_start_wander(_wander_target(job.path))
			return
	# A whole hangout can finish its walks on the same frame; spread the
	# path queries over the next few instead of paying for all of them now.
	if not nav.take_budget(2):
		_state = 0
		_idle_timer = randf_range(0.05, 0.3)
		return
	if NpcNav.async_queries and NpcNav.is_ready():
		var reach := maxf(wander_radius, 1.5)
		_wander_job = NpcNav.request_wander(home_position, reach, global_position,
			minf(1.5, reach * 0.4))
		_state = 0
		# Too many queries running (null): ask again in a moment.
		_idle_timer = 0.05 if _wander_job != null else randf_range(0.05, 0.3)
		return
	nav.clear()
	_start_wander(_random_wander_point())


func _start_wander(target: Vector3) -> void:
	_target = target
	_state = 1
	if stand_pose >= 0:
		stand_pose = -1
		_drop_stand_fx()


## Blocked on the way (parked car, a crowd, geometry the navmesh missed):
## pause briefly, then pick somewhere else instead of pushing into it.
func _give_up_walk() -> void:
	nav.clear()
	_enter_idle()
	_idle_timer = randf_range(0.4, 1.2)


func _random_wander_point() -> Vector3:
	var reach := maxf(wander_radius, 1.5)
	return _wander_target(NpcNav.random_reachable_path(home_position, reach,
		global_position, minf(1.5, reach * 0.4)))


## Where a wander pick goes: the end of [param path] (a navmesh pick, adopted
## as the walk plan) or, without one, a ray-checked spot in plain sight.
func _wander_target(path: PackedVector3Array) -> Vector3:
	var reach := maxf(wander_radius, 1.5)
	# Navmesh first: a point we can actually walk to, not one inside a wall.
	# The pick already solved the route, so it becomes the walk plan as is.
	if not path.is_empty():
		var dest := path[path.size() - 1]
		nav.adopt(path, dest)
		return dest
	var space := get_world_3d().direct_space_state if is_inside_tree() else null
	for _try in 6:
		var angle := randf() * TAU
		var dist := randf_range(minf(1.5, reach * 0.4), reach)
		var guess := home_position + Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)
		if space == null:
			return guess
		# Cast from just above the hangout floor: from higher up the ray lands
		# on the storey above or on the roof.
		var q := PhysicsRayQueryParameters3D.create(
			guess + Vector3.UP * 2.0, guess + Vector3.DOWN * 6.0, 1)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		var at: Vector3 = hit["position"]
		# No navmesh to route around walls, so only take a spot in plain sight.
		if nav.line_clear(global_position, at):
			return at
	return home_position


# --------------------------------------------------------------------------
# Pedestrian AI (addon brain)
# --------------------------------------------------------------------------

func _ensure_brain() -> void:
	if ped_brain != null or pinned:
		return
	ped_brain = PedestrianBrain.new()
	ped_brain.name = "PedestrianBrain"
	add_child(ped_brain)
	ped_brain.setup(self)


func ped_tick_route(delta: float) -> void:
	if nav.route != null and is_instance_valid(nav.route) and _state != 2:
		if _state == 0:
			ped_stand(delta)
			_idle_timer -= delta
			if _idle_timer <= 0.0:
				_state = 1
				_route_walked = 0.0
		else:
			nav.follow_route(delta)
			_route_walked += delta
			if _route_walked >= route_idle_min_walk \
					and randf() < route_idle_chance_per_second * delta:
				_enter_idle()
		return
	match _state:
		0:
			ped_stand(delta)
			_idle_timer -= delta
			if _idle_timer <= 0.0:
				_pick_target()
		1:
			# Checked before walking: the planner would otherwise swallow the
			# stall with a replan along the same blocked line.
			if nav.stalled() or nav.goal_blocked(_target):
				_give_up_walk()
			elif nav.go_to(_target, delta, walk_speed):
				_enter_idle()
		2:
			ped_stand(delta)


func ped_stand(delta: float) -> void:
	var brake := 24.0 if _is_talk_event() or _talking_to != 0 else 10.0
	velocity.x = move_toward(velocity.x, 0.0, brake * delta)
	velocity.z = move_toward(velocity.z, 0.0, brake * delta)
	if _is_talk_event() or _talking_to != 0 \
			or (ped_group != null and ped_group.huddling):
		_state = 2
	else:
		_state = 0


func uses_talk_anim() -> bool:
	return true


func ped_begin_talk() -> void:
	_state = 2
	velocity.x = 0.0
	velocity.z = 0.0
	if uses_talk_anim() and character != null:
		character.play_talk()


func _is_talk_event() -> bool:
	return ped_event != null and is_instance_valid(ped_event) \
		and ped_event.event_type == PedestrianEvent.EventType.TALK


## Facing in world space (radians, 0 = -Z). A placed NPC can stand under a
## rotated parent (Brookhatten's sewer venue chunks sit at 90 / 180 / -90
## degrees), so every facing read and write goes through these instead of the
## local rotation.y; [member net_yaw] is world yaw too (clients write it into
## global_transform). Under an unrotated parent both are the same number.
func world_yaw() -> float:
	return rotation.y + _parent_yaw()


func set_world_yaw(yaw: float) -> void:
	rotation.y = wrapf(yaw - _parent_yaw(), -PI, PI)


## Every peer: pitch and roll back to 0, the heading kept (YXZ euler, so
## [member rotation].y is the facing even on a tilted body). A body that
## stands up, gets hit on its feet or climbs out of a car seat (a cab's
## drawn pose carries its pitch and roll) never walks on leaning. Writes only
## when it was tilted.
func stand_upright() -> void:
	var euler := rotation
	if is_zero_approx(euler.x) and is_zero_approx(euler.z):
		return
	rotation = Vector3(0.0, euler.y, 0.0)
	reset_physics_interpolation()


## Local yaw that faces world [param yaw] (tweens of rotation:y).
func local_yaw_for(yaw: float) -> float:
	return yaw - _parent_yaw()


func _parent_yaw() -> float:
	var parent := get_parent_node_3d()
	if parent == null:
		return 0.0
	var z := parent.global_basis.z
	return atan2(z.x, z.z)


func ped_face(point: Vector3, delta: float) -> void:
	var to_point := point - global_position
	to_point.y = 0.0
	if to_point.length_squared() < 0.0004:
		return
	set_world_yaw(lerp_angle(world_yaw(), atan2(-to_point.x, -to_point.z),
		1.0 - exp(-8.0 * delta)))


## Planted hangout members may bolt too; other pinned bodies (vendors, posts)
## hold their spot.
func can_panic() -> bool:
	if is_dead() or _ragdolling or net_carried_by != 0:
		return false
	if pinned and not _in_crowd_group():
		return false
	if ped_group != null:
		return false
	return true


## Spawned by an [NpcGroupPoint] (milling or planted).
func _in_crowd_group() -> bool:
	return hangout_point != null and is_instance_valid(hangout_point) \
		and hangout_point is NpcGroupPoint


func hear_combat(origin: Vector3, kind: StringName) -> void:
	if not NetUtil.is_server(self) or not can_panic() or _brawl_peer != 0:
		return
	var radius := hear_radius(kind)
	var at := Vector3(origin.x, global_position.y, origin.z)
	var dist := global_position.distance_to(at)
	if dist > radius:
		return
	var now := Time.get_ticks_msec() * 0.001
	if _panic_left > 0.0:
		_refresh_panic(origin, kind)
		return
	if now < _panic_ignore_until:
		return
	if randf() > _panic_chance(kind, dist, radius, at):
		_panic_ignore_until = now + 1.15
		return
	_wake()
	_start_panic(origin, kind)


static func hear_radius(kind: StringName) -> float:
	match kind:
		&"shotgun":
			return SHOTGUN_HEAR_RANGE
		&"melee":
			return MELEE_HEAR_RANGE
		_:
			return GUN_HEAR_RANGE


func _panic_chance(kind: StringName, dist: float, radius: float,
		origin: Vector3) -> float:
	var t := clampf(dist / maxf(radius, 0.1), 0.0, 1.0)
	if kind == &"melee":
		var chance := lerpf(0.82, 0.22, t)
		if nav.line_clear(global_position, origin):
			chance = minf(1.0, chance + 0.18)
		return chance
	return lerpf(1.0, 0.62, t)


func _start_panic(origin: Vector3, kind: StringName) -> void:
	if _talking_to != 0:
		_close_talk()
	if ped_event != null:
		ped_leave_event()
	if character != null:
		character.stop_talk()
	_refresh_panic(origin, kind)
	_state = STATE_PANIC
	if kind != &"melee":
		_scream()
	if randf() < 0.55:
		say_line(DialogueBank.random_line(archetype, "panic"))


## Server: a fleeing citizen screams (one of [constant SCREAMS]). A crowd
## scattering at once gets one scream every [constant SCREAM_GAP_MSEC].
func _scream() -> void:
	var now := Time.get_ticks_msec()
	if now < _scream_gate_msec:
		return
	_scream_gate_msec = now + SCREAM_GAP_MSEC
	if multiplayer.multiplayer_peer == null:
		_rpc_scream(randi() % SCREAMS.size())
	else:
		_rpc_scream.rpc(randi() % SCREAMS.size())


@rpc("authority", "call_local", "unreliable")
func _rpc_scream(which: int) -> void:
	Sfx.play_at(SCREAMS[clampi(which, 0, SCREAMS.size() - 1)], self, -3.0,
		randf_range(0.93, 1.07), 40.0)


func _refresh_panic(origin: Vector3, kind: StringName) -> void:
	_panic_from = origin
	var extra := 10.0 if kind == &"melee" else 14.0
	_panic_left = maxf(_panic_left, randf_range(6.0, extra))
	if nav.flee_dest == Vector3.ZERO \
			or global_position.distance_to(nav.flee_dest) < 1.4:
		_retarget_flee()


func _simulate_panic(delta: float) -> void:
	_panic_left -= delta
	if _panic_left <= 0.0:
		_panic_left = 0.0
		nav.clear()
		ped_resume_walk()
		return
	nav.flee_from(_panic_from, delta, FLEE_SPEED)
	_state = STATE_PANIC


## Where a panicking body runs next ([member NpcMover.flee_dest]): the shared
## pick away from [member _panic_from]. Subclasses with somewhere better to
## run (a resident's stairwell) override it; [method NpcMover.flee_from] asks
## through here on every new leg.
func _retarget_flee() -> void:
	nav.pick_flee(_panic_from)


# --------------------------------------------------------------------------
# Navigation facade: every move goes through [member nav] ([NpcMover]). These
# are the names the AI layers call (the pedestrian addon by string).
# --------------------------------------------------------------------------

## Pathed walk to [param point]; true once there.
func ped_walk_toward(point: Vector3, delta: float, speed: float = -1.0) -> bool:
	return nav.go_to(point, delta, speed)


## Chase a goal that may move or sit on another floor.
func ped_chase_toward(dest: Vector3, delta: float, speed: float) -> void:
	nav.chase(dest, delta, speed)


## Local steering only (no plan). [param arrive] is the stop distance.
func ped_steer_toward(point: Vector3, delta: float, speed: float = -1.0,
		arrive: float = 0.45) -> bool:
	return nav.steer(point, delta, speed, arrive)


## Chase in a pack ([ChaseSpread]); see [method NpcMover.hunt].
func ped_hunt_toward(target: Node3D, dest: Vector3, delta: float, speed: float,
		stand_off: float = -1.0) -> void:
	nav.hunt(target, dest, delta, speed, stand_off)


func ped_hunt_hold(target: Node3D, dest: Vector3, stand_off: float = -1.0) -> void:
	nav.hunt_hold(target, dest, stand_off)


func ped_clear_chase() -> void:
	nav.clear()


## No walk reaches [param goal] for now; see [method NpcMover.goal_blocked].
func ped_goal_blocked(goal: Vector3) -> bool:
	return nav.goal_blocked(goal)


func ped_keep_formation(delta: float, leader: Node, offset: Vector3) -> void:
	nav.keep_formation(delta, leader, offset)


## 0 = chase as usual, 1 = walking up to a shut door, 2 = breaching it.
func try_door_breach(delta: float, speed: float) -> int:
	return nav.breach_door(delta, speed)


func bind_route(route: Node, offset: float, cull_range: float = 28.0,
		speed: float = 0.0, loop_path: bool = true, ping: bool = false) -> void:
	_cull_range = cull_range
	nav.bind_route(route, offset, loop_path, ping)
	if speed > 0.05:
		walk_speed = speed


func snap_to_route() -> void:
	nav.snap_to_route()


## Cops and Harbour Boys override this. Everyone else leaves doors alone.
func can_breach_doors() -> bool:
	return false


## World point they are trying to reach while breaching. Vector3.INF when
## they have no target.
func breach_focus() -> Vector3:
	return Vector3.INF


## Hunting cops and crews may plan through shut doors: they breach them on
## the way. Key holders open them. Everyone else only through open ones.
func _nav_layers() -> int:
	if opens_doors() or (can_breach_doors() and breach_focus() != Vector3.INF):
		return NpcNav.WALK_LAYER | NpcNav.DOOR_LAYER
	return NpcNav.WALK_LAYER


## Key holders (residents, the Kastel crew at HQ) open shut doors on their
## way and shut them again behind (see [method NpcMover.tick_door_behind]). Shop
## staff walking back to their post have their shop's keys.
func opens_doors() -> bool:
	return _post_return


func _someone_near(at: Vector3, radius: float) -> bool:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Node3D
		if p != null and Vector2(p.global_position.x - at.x, p.global_position.z - at.z).length() < radius \
				and absf(p.global_position.y - at.y) < 2.0:
			return true
	return false


func ped_can_huddle() -> bool:
	if is_dead() or _ragdolling or _talking_to != 0 or net_carried_by != 0:
		return false
	if _panic_left > 0.0:
		return false
	return ped_event == null


func ped_end_huddle() -> void:
	if character != null:
		character.stop_talk()
	_state = 1
	net_state = 1


func ped_can_socialize() -> bool:
	if pinned or ped_group != null or ped_event != null:
		return false
	if nav.route == null or not is_instance_valid(nav.route):
		return false
	if is_dead() or _ragdolling or _talking_to != 0 or net_carried_by != 0:
		return false
	if _panic_left > 0.0:
		return false
	return true


func ped_join_group(group: PedestrianGroup) -> void:
	ped_group = group
	_ensure_brain()
	if ped_brain != null:
		ped_brain.follow_group()


func ped_join_event(event: PedestrianEvent) -> void:
	if event == null:
		return
	ped_event = event
	var slot := event.take_slot(self)
	_ensure_brain()
	if ped_brain != null:
		ped_brain.join_event(event, slot)
	_state = 2


func ped_leave_event() -> void:
	if ped_event != null:
		var ev := ped_event
		ped_event = null
		if is_instance_valid(ev):
			ev.release(self)
	if character != null:
		character.stop_talk()
	_state = 0
	net_state = 0
	if ped_brain == null:
		_enter_idle()
		return
	if ped_group != null:
		ped_brain.follow_group()
	else:
		ped_brain.wander()
	_enter_idle()


func ped_resume_walk() -> void:
	_ensure_brain()
	if ped_group != null and ped_brain != null:
		ped_brain.follow_group()
	elif ped_brain != null:
		ped_brain.wander()
	if nav.route != null and is_instance_valid(nav.route):
		_state = 1
	else:
		# Off-sidewalk walkers need a real destination. The old one is stale
		# after a panic, and on a fresh hangout spawn it is still the world
		# origin, which sent the whole group marching into the nearest wall.
		_pick_target()


func _update_lod() -> void:
	if _pins_full_rate():
		if _lod != 0:
			_lod = 0
			if sync != null:
				sync.replication_interval = LOD_INTERVAL[0]
		return
	var nearest := distance_to_nearest_player()
	if nearest > FREEZE_RANGE and nearest < INF and _can_freeze():
		_sleep()
		if _asleep:
			# One that dozes off before it was ever culled (spawned or placed
			# far from every player) hides now: nothing else would until it
			# wakes, and its rig kept animating out there.
			_apply_cull()
			return
	var new_lod := 2
	if nearest <= _view_range() or nearest < LOD_NEAR or _needs_full_tick():
		new_lod = 0
	elif nearest < LOD_MID:
		new_lod = 1
	if new_lod == _lod:
		return
	_lod = new_lod
	if sync != null:
		sync.replication_interval = LOD_INTERVAL[_lod]


func distance_to_nearest_player() -> float:
	return PlayerViews.nearest_distance(get_tree(), global_position)


# Hunt helpers shared by PoliceNpc and HostileNpc (and so GangNpc, RobberNpc).

func _brake(delta: float) -> void:
	nav.brake(delta, 14.0)


func _horizontal_distance(at: Vector3) -> float:
	var delta := at - global_position
	delta.y = 0.0
	return delta.length()


## Turns toward [param at] (flat), eased.
func _face_point(at: Vector3, delta: float) -> void:
	var to_point := at - global_position
	to_point.y = 0.0
	if to_point.length_squared() < 0.0004:
		return
	set_world_yaw(lerp_angle(world_yaw(), atan2(-to_point.x, -to_point.z),
		1.0 - exp(-10.0 * delta)))


# --------------------------------------------------------------------------
# Dialogue
# --------------------------------------------------------------------------

func say_line(text: String) -> void:
	_say.rpc(text)


@rpc("authority", "call_local", "reliable")
func _say(text: String) -> void:
	if bubble != null:
		bubble.say(text)


func _on_interacted(player: Node) -> void:
	if is_dead():
		var looter := player as Player
		if looter != null and not looter.is_crouched():
			_tell_shop(looter.peer_id, "Crouch down to search the body.")
			return
		_open_loot_for(looter)
		return
	if not can_talk():
		return
	if _ragdolling or _panic_left > 0.0 or _calling_peer != 0:
		return
	var p := player as Player
	if p == null:
		return
	# Crouched behind his back: E goes for his pockets, not a chat.
	if pickpocket != null and pickpocket.server_try_begin(p):
		return
	if _talk_owner_took(&"npc_talk_opened", [self, p]):
		return
	if ped_event != null:
		ped_leave_event()
	_state = 2
	_idle_timer = 6.0
	_talking_to = p.peer_id
	# Face the player.
	var to_player := p.global_position - global_position
	set_world_yaw(atan2(-to_player.x, -to_player.z))
	# A gun in your hand: the shopkeeper raises their hands.
	if is_shopkeeper() and _holds_gun(p):
		_set_hands_up(true)

	_open_dialogue(p)


## Override for idle chatter that does not come from the archetype bank.
func _ambient_line() -> String:
	return DialogueBank.random_line(archetype, "ambient")


## Override to take over the opening line and the reply list.
func _open_dialogue(player: Player) -> void:
	var talk_id := QuestLog.auto_talk_id(archetype)
	if talk_id != &"":
		_begin_quest_talk(talk_id, player, 0)
		return
	var greeting := DialogueBank.random_line(archetype, "greeting")
	_present_to(player.peer_id, greeting, QuestLog.merged_options(archetype))


@rpc("authority", "call_remote", "reliable")
func _show_dialogue(payload: Dictionary) -> void:
	var window := UIManager.find_window(&"dialogue")
	if window == null:
		return
	window.call(&"present", payload)
	UIManager.open(&"dialogue")


## Called by the dialogue window on the client.
func choose_option(option_id: StringName) -> void:
	if NetUtil.is_server(self):
		_handle_option(option_id, 1)
	else:
		_rpc_choose.rpc_id(1, option_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_choose(option_id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	var sender := multiplayer.get_remote_sender_id()
	if option_id != &"leave":
		# A talk option only counts from someone standing at this NPC, alive:
		# from anywhere it sold junk, paid bills, robbed and checked out
		# through any NPC the client held (every sibling request checks reach).
		var player := NetUtil.player_for_peer(sender)
		if player == null or player.is_dead() or is_dead() \
				or player.global_position.distance_to(global_position) > maxf(SHOP_REACH, TALK_LEASH) + 1.0:
			return
	_handle_option(option_id, sender)


func _handle_option(option_id: StringName, peer: int) -> void:
	var player := NetUtil.player_for_peer(peer)
	if player == null:
		return
	if _talk_owner_took(&"npc_option", [self, option_id, peer]):
		return
	if option_id == &"leave":
		_rob_odds.erase(peer)
		_quest_talk_by_peer.erase(peer)
		if _talking_to == peer:
			_enter_idle()
			_talking_to = 0
		return
	if option_id == &"rob":
		_resolve_rob(player)
		return
	if option_id == &"turf_extort" or option_id == &"turf_collect":
		_resolve_turf(option_id, player)
		return
	if option_id == QuestLog.CONTINUE:
		_advance_quest_talk(player)
		return
	var talk_id := QuestLog.talk_for_option(archetype, option_id)
	if talk_id != &"":
		_begin_quest_talk(talk_id, player, 0)
		return

	var text := DialogueBank.response(archetype, option_id)
	match option_id:
		&"buy_items":
			var shop := Stores.shelf_business_of(self)
			if shop != &"":
				var sale := Stores.server_checkout(shop, player)
				text = String(sale["text"])
				if bool(sale["paid"]):
					_purchase_fx.rpc(peer)
					# The line went in the dialogue; with the talk over it is a
					# bubble over the counter (no receipt toast: the pickup
					# feed shows the goods going in the bag).
					_say.rpc(text)
					server_end_shop_visit(peer)
					return
		&"sell_junk":
			text = _sell_junk(player)
		&"pay_bill":
			text = _pay_bill(player)
		&"browse_shop":
			_open_shop_for(player, &"shop" if archetype == &"gaimania_zakaria" else &"")
			return
		&"build_printers":
			if archetype == &"gaimania_zakaria":
				_open_shop_for(player, &"build")
			return
		&"sell_furniture":
			# The shop window on its SELL tab.
			if archetype == FURNITURE_VENDOR:
				_open_shop_for(player, &"sell")
			return
		&"fill_tank":
			# The gas tab: a needle for how full, priced by the litre.
			if archetype == &"gas_vendor":
				_open_shop_for(player, &"gas")
			return
		&"open_sell":
			if archetype == &"gaimania_zakaria":
				text = DialogueBank.response(archetype, &"restock")
			else:
				_open_sell_for(player)
				return
		&"sell_weed":
			_resolve_weed_sale(player)
			return

	_present_to(peer, text, QuestLog.merged_options(archetype))


func _talk_owner_took(method: StringName, args: Array) -> bool:
	if talk_owner == null or not is_instance_valid(talk_owner) or not talk_owner.has_method(method):
		return false
	return bool(talk_owner.callv(method, args))


## Server: opens this body's talk on [param player]'s screen without an E
## press (a scripted encounter walking up to them). The replies come back
## through [method _handle_option] ([member talk_owner] first).
func server_begin_talk(player: Player, text: String, options: Array) -> void:
	if not NetUtil.is_server(self) or player == null or is_dead() or _ragdolling:
		return
	if ped_event != null:
		ped_leave_event()
	_post_return = false
	_state = 2
	_idle_timer = 6.0
	_talking_to = player.peer_id
	var to_player := player.global_position - global_position
	set_world_yaw(atan2(-to_player.x, -to_player.z))
	_hold_full()
	_present_to(player.peer_id, text, options)


## Server: the talk is over (the sheet on the talker's screen shuts).
func server_end_talk() -> void:
	if not NetUtil.is_server(self) or _talking_to == 0:
		return
	_close_talk()
	if not is_dead():
		_enter_idle()


## The speaker's name is one a player gave ([StoreEmployeeNpc]): the talk
## sheet never translates it.
func speaker_is_name() -> bool:
	return false


func _present_to(peer: int, text: String, options: Array) -> void:
	_say.rpc(text)
	var player := NetUtil.player_for_peer(peer)
	var payload := {
		"speaker": display_name,
		"speaker_context": String(interactable.name_context) if interactable != null else "",
		# A name a player typed (a shop employee) is shown as written.
		"speaker_raw": speaker_is_name(),
		"text": text,
		"options": _with_rob_option(player, _with_street_deals(player,
			_with_turf_options(player, _with_shelf_checkout(player, options)))),
		"path": get_path(),
	}
	if peer == 1:
		_show_dialogue(payload)
	else:
		_show_dialogue.rpc_id(peer, payload)


func _with_rob_option(player: Player, options: Array) -> Array:
	if player == null or not can_be_robbed():
		return options
	var chance := _rob_chance_for(player)
	if chance < 0:
		return options
	var out: Array = [{"id": &"rob", "label": rob_label(chance)}]
	out.append_array(options)
	return out


## "[ROB 45%]": the hold-up reply with its odds (English; each screen
## translates the tag, [constant ROB_TAG]).
static func rob_label(chance: int) -> String:
	return "[%s %d%%]" % [ROB_TAG, chance]


## "[EXTORT] ...": the shake-down reply on a neutral or a Harbour shop.
static func extort_label(harbour: bool) -> String:
	return "[%s] %s" % [EXTORT_TAG, "Harbour's protection ends today" if harbour
		else "You pay the Kastel now"]


## The Kastel's protection waiting at the counter.
static func collect_label(pot: int) -> String:
	return "Collect protection  (%s)" % GameState.format_money(pot)


## A shop with sale shelves ([StoreShelf]): you take the goods yourself, so
## the browse window becomes "Buy Items [$total]" for what you brought to the
## counter (and what you are holding).
func _with_shelf_checkout(player: Player, options: Array) -> Array:
	var shop := Stores.shelf_business_of(self) if Stores != null else &""
	if player == null or shop == &"":
		return options
	var value := int(Stores.checkout_total(shop, player)["value"])
	# A card counter adds the split ("$12 cash + $88 card", [CardSellers]); a
	# cash-only one says so when the pocket is short.
	var seller := CardSellers.for_store(shop)
	var label := "Buy Items [%s]" % GameState.format_money(value)
	var split := GameState.pay_split_text(value, seller, player)
	if split != "":
		label = "%s  ·  %s" % [label, split]
	elif GameState.cash_only_short(value, seller, player):
		label = "%s  ·  %s" % [label, "Cash only"]
	var out: Array = [{"id": &"buy_items", "label": label}]
	for row: Variant in options:
		if typeof(row) == TYPE_DICTIONARY and StringName((row as Dictionary).get("id", &"")) == &"browse_shop":
			continue
		out.append(row)
	return out


## Shopkeepers of [TurfCatalog] shops: collect the Kastel's protection, or
## lean on them with a weapon out.
func _with_turf_options(player: Player, options: Array) -> Array:
	if player == null or Turf == null or not Turf.unlocked():
		return options
	var shop := Turf.shop_for_vendor(self)
	if shop == &"":
		return options
	var out: Array = []
	if Turf.shop_owner(shop) == TurfCatalog.KASTEL:
		var pot := Turf.shop_pot(shop)
		if pot > 0:
			out.append({"id": &"turf_collect", "label": collect_label(pot)})
	elif _held_weapon_kind(player) != &"":
		out.append({"id": &"turf_extort",
			"label": extort_label(Turf.shop_owner(shop) == TurfCatalog.HARBOUR)})
	out.append_array(options)
	return out


func _with_street_deals(player: Player, options: Array) -> Array:
	if player == null or player.inventory == null:
		return options
	if _weed_sold or _calling_peer != 0 or _panic_left > 0.0:
		return options
	if not STREET_WEED_BUYERS.has(archetype):
		return options
	if player.inventory.count_of(&"weed_pack") <= 0:
		return options
	var chance := _weed_chance_for(player)
	var out: Array = [{
		"id": &"sell_weed",
		"label": "Sell a pack of weed  (%s)  [%d%%]" % [
			GameState.format_money(STREET_WEED_PRICE), chance],
	}]
	out.append_array(options)
	return out


func _weed_chance_for(player: Player) -> int:
	var peer := player.peer_id
	if not _weed_odds.has(peer):
		_weed_odds[peer] = randi_range(STREET_WEED_CHANCE.x, STREET_WEED_CHANCE.y)
	return int(_weed_odds[peer])


func _resolve_weed_sale(player: Player) -> void:
	if player == null or player.inventory == null or _weed_sold:
		_close_talk()
		return
	if not STREET_WEED_BUYERS.has(archetype):
		_present_to(player.peer_id, "I don't want that.",
			QuestLog.merged_options(archetype))
		return
	if player.inventory.count_of(&"weed_pack") < 1:
		_present_to(player.peer_id, "You've got nothing on you.",
			QuestLog.merged_options(archetype))
		return
	var chance := _weed_chance_for(player)
	_weed_odds.erase(player.peer_id)
	_weed_sold = true
	if chance >= 1 and randi_range(1, 100) <= chance:
		_close_talk()
		_weed_succeed(player)
	else:
		# Refused: said in the dialogue, then they're done with you.
		_present_to(player.peer_id, WEED_FAIL[randi() % WEED_FAIL.size()], [{"id": &"leave", "label": "Leave"}])


func _weed_succeed(player: Player) -> void:
	if Gangs != null:
		if not Gangs.take_keep_item(player, &"weed_pack", 1):
			_weed_sold = false
			return
	elif not player.inventory.remove(&"weed_pack", 1):
		_weed_sold = false
		return
	GameState.add_money(STREET_WEED_PRICE, player)
	_purchase_fx.rpc(player.peer_id)
	if Gangs != null:
		Gangs.report(&"item_sold", {
			"item": &"weed_pack",
			"count": 1,
			"buyer": archetype,
			"peer": player.peer_id,
		})
	QuestLog.note_event(&"weed_sold", {"count": 1})
	if ped_event != null:
		ped_leave_event()
	if character != null:
		character.stop_talk()
	say_line(WEED_OK[randi() % WEED_OK.size()])
	_enter_idle()
	if nav.route != null or ped_brain != null:
		_state = 1


func _resolve_turf(option_id: StringName, player: Player) -> void:
	var shop := Turf.shop_for_vendor(self)
	if shop == &"":
		_close_talk()
		return
	if option_id == &"turf_collect":
		_present_to(player.peer_id, Turf.server_collect(shop, player),
			QuestLog.merged_options(archetype))
		return
	if _held_weapon_kind(player) == &"":
		_present_to(player.peer_id, "Or what? You're not even holding anything.",
			QuestLog.merged_options(archetype))
		return
	var line := Turf.server_extort(shop, player, self)
	_close_talk()
	if not line.is_empty():
		say_line(line)


func _rob_fail(player: Player) -> void:
	_start_police_call(player, ROB_FAIL[randi() % ROB_FAIL.size()])


## [param lethal]: the call reports a shooting or a killing (WANTED when it
## lands); else a non-lethal crime (UNDER ARREST).
func _start_police_call(player: Player, line: String, lethal: bool = false) -> void:
	if not reports_crime():
		# Nobody to call: they just get out of there.
		_start_panic(player.global_position, &"melee")
		return
	_calling_peer = player.peer_id
	_call_lethal = lethal
	_call_progress = 0.0
	net_call = 0.0
	if ped_event != null:
		ped_leave_event()
	if character != null:
		character.stop_talk()
	say_line(line)
	_refresh_panic(player.global_position, &"melee")
	_state = STATE_PANIC
	_panic_left = maxf(_panic_left, CALL_POLICE_SECONDS + 3.0)


func _held_weapon_kind(player: Player) -> StringName:
	if player == null or player.is_weapon_holstered():
		return &""
	var item := player.inventory.selected_item() if player.inventory != null else null
	if item == null:
		item = ItemDB.get_item(player.held_item_id)
	if item == null or not item.is_weapon():
		return &""
	if item.is_gun():
		return &"gun"
	return &"melee"


func _rob_chance_for(player: Player) -> int:
	var kind := _held_weapon_kind(player)
	if kind == &"":
		return -1
	var peer := player.peer_id
	if not _rob_odds.has(peer):
		var band := ROB_GUN_CHANCE if kind == &"gun" else ROB_MELEE_CHANCE
		_rob_odds[peer] = randi_range(band.x, band.y)
	return int(_rob_odds[peer])


func _resolve_rob(player: Player) -> void:
	if player == null or not can_be_robbed():
		return
	var chance := _rob_chance_for(player)
	_rob_odds.erase(player.peer_id)
	_close_talk()
	if chance < 1:
		return
	if randi_range(1, 100) <= chance:
		_rob_succeed(player)
	else:
		_rob_fail(player)


func _rob_succeed(player: Player) -> void:
	if WorldEvents != null:
		WorldEvents.note_crime(player, &"mugging")
	_ensure_pockets()
	_rob_open = true
	_looting_peer = player.peer_id
	say_line(ROB_OK[randi() % ROB_OK.size()])
	_idle_timer = 10.0
	_state = 0
	if player.is_local:
		_open_loot_ui()
	else:
		_rpc_open_loot.rpc_id(player.peer_id)


func _tick_call(delta: float) -> void:
	if _calling_peer == 0:
		return
	_call_progress = minf(1.0, _call_progress + delta / CALL_POLICE_SECONDS)
	if _call_progress < 1.0:
		if _panic_left < 1.2:
			_panic_left = 2.4
			_retarget_flee()
		return
	var peer := _calling_peer
	_calling_peer = 0
	_call_progress = 0.0
	net_call = 0.0
	var player := NetUtil.player_for_peer(peer)
	if player != null:
		_mark_player_wanted(player, _call_lethal)
	_call_lethal = false


## Subclasses that are armed themselves (or are the law) opt out.
func _can_spot_guns() -> bool:
	# Shopkeepers that pay protection are used to guns at the counter.
	return spots_guns and reports_crime() and (Turf == null or Turf.shop_for_vendor(self) == &"")


## False for people who never report what they see ([HomelessNpc]): no
## suspicion eye fills and no 911 call goes out, whatever a player does next
## to them (a lockpick at the door, a gun out). Gunfire still scatters them.
func reports_crime() -> bool:
	return archetype != &"homeless"


## Server: citizens who see a drawn gun get suspicious first. The eye meter
## fills while they keep seeing it and drains slowly once the gun is holstered
## or out of sight. Full: they run, and some dial 911 while running, which
## drives the red "calling" pin.
func _tick_gun_spot(delta: float) -> void:
	if not _can_spot_guns() or is_dead() or _ragdolling:
		_clear_suspicion()
		return
	_spot_timer -= delta
	if _spot_timer <= 0.0:
		_spot_timer = GUN_SPOT_INTERVAL + randf() * 0.25
		_scan_gunman()
	var gunman := NetUtil.player_for_peer(_suspect_peer) if _suspect_peer != 0 else null
	if gunman != null and _suspect_seen and not gunman.is_dead():
		var near := clampf(1.0 - _suspect_dist / GUN_SPOT_RANGE, 0.0, 1.0)
		var rate := lerpf(0.65, 1.9, near) / SUSPICION_FILL_SECONDS
		_set_suspicion(_suspicion + delta * notice_fill_for(rate, gunman))
		if _suspicion >= 1.0:
			_react_to_gun(gunman)
		return
	_suspect_seen = false
	if _suspicion > 0.0:
		_set_suspicion(_suspicion - delta / SUSPICION_DECAY_SECONDS)
	if _suspicion <= 0.0:
		_suspect_peer = 0


## Closest player this citizen can see holding a drawn gun right now.
func _scan_gunman() -> void:
	_suspect_seen = false
	if not is_inside_tree():
		return
	var now := Time.get_ticks_msec()
	var eye := global_position + Vector3.UP * 1.55
	var forward := -global_basis.z
	var best_dist := INF
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		if int(_spot_cooldown.get(player.peer_id, 0)) > now:
			continue
		# A car being broken into (or just stolen in front of them) counts
		# even from the driver's seat; a gun only on foot.
		var theft := _car_theft_in_view(player)
		if not theft and player.hides_held_items():
			continue
		var to := player.los_position()
		var dist := _flat_distance(eye, to)
		if dist >= best_dist:
			continue
		if not notice_reaches(eye, to, forward, notice_range_for(GUN_SPOT_RANGE, player)):
			continue
		if not theft:
			# A hangout also clocks a drawn knife or bat; lone walkers only a gun.
			var weapon := _held_weapon_kind(player)
			if weapon == &"" or (weapon == &"melee" and not _in_crowd_group()):
				continue
		if not _can_see_point(eye, to, player):
			continue
		best_dist = dist
		_suspect_peer = player.peer_id
		_suspect_seen = true
		_suspect_dist = dist
		_suspect_kind = &"car" if theft else &"gun"


## [param player] picks a car's lock right now, or stole one in front of this
## citizen in the last [constant CAR_THEFT_WITNESS_SECONDS] ([method note_car_theft]).
func _car_theft_in_view(player: Player) -> bool:
	if _car_pickers().has(player.peer_id):
		return true
	if _witnessed.is_empty():
		return false
	var until := int(_witnessed.get(player.peer_id, 0))
	if until <= 0:
		return false
	if Time.get_ticks_msec() < until:
		return true
	_witnessed.erase(player.peer_id)
	return false


static var _pickers_frame := -1
static var _pickers: Dictionary = {}


## Peers with a car lock game open in reach ([method Vehicle.is_player_lockpicking]),
## worked out once per physics frame for every citizen's eye.
static func _car_pickers() -> Dictionary:
	var frame := Engine.get_physics_frames()
	if frame == _pickers_frame:
		return _pickers
	_pickers_frame = frame
	_pickers = {}
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return _pickers
	for node: Node in tree.get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and not player.is_dead() and PoliceNpc._is_lockpicking_vehicle(player):
			_pickers[player.peer_id] = true
	return _pickers


## Server: [param player] just broke into a car at [param at] (the lock gave,
## [method Vehicle._server_unlock]). This body saw it when the spot is in its
## street eye with a clear line: a citizen keeps the thief in the suspicion
## eye for [constant CAR_THEFT_WITNESS_SECONDS] (it fills, then they run or
## call it in, UNDER ARREST); an officer overrides ([method PoliceNpc.witness_crime]).
## [param car]: the car itself, which does not block the look at it.
func note_car_theft(player: Player, at: Vector3, car: Node3D = null) -> void:
	if not NetUtil.is_server(self) or is_dead() or _ragdolling or not _can_spot_guns():
		return
	if not _sees_crime_at(at, GUN_SPOT_RANGE, car):
		return
	_witnessed[player.peer_id] = Time.get_ticks_msec() + int(CAR_THEFT_WITNESS_SECONDS * 1000.0)
	_spot_timer = 0.0


## This body's street eye reaches [param at] (feet of the scene) within
## [param range_m] with a clear line ([param seen]: the body or car there,
## left out of the ray).
func _sees_crime_at(at: Vector3, range_m: float, seen: Node3D = null) -> bool:
	if not is_inside_tree():
		return false
	var eye := global_position + Vector3.UP * 1.55
	var to := at + Vector3.UP * 1.0
	if not notice_reaches(eye, to, -global_basis.z, range_m):
		return false
	return _ray_sees(eye, to, seen)


## A clear line from [param from] to [param to] (World, props, vehicles; chain
## link seen through), or one that first meets [param seen] or a part of it.
func _ray_sees(from: Vector3, to: Vector3, seen: Node3D = null, exclude: Array[RID] = []) -> bool:
	var space := get_world_3d().direct_space_state if get_world_3d() != null else null
	if space == null:
		return true
	var query := PhysicsRayQueryParameters3D.create(from, to, 1 | 16 | 128)
	var skip: Array[RID] = [get_rid()]
	skip.append_array(exclude)
	query.exclude = skip
	var hit := ShootThrough.ray(space, query)
	if hit.is_empty():
		return true
	# The car (any of its panels) or the body itself in the way is what they see.
	var node := hit.get("collider") as Node
	while seen != null and node != null:
		if node == seen:
			return true
		node = node.get_parent()
	return false


## The eye is full: a drawn gun, or a car being stolen ([member _suspect_kind]).
## Either way a non-lethal crime when called in (UNDER ARREST).
func _react_to_gun(player: Player) -> void:
	_spot_cooldown[player.peer_id] = Time.get_ticks_msec() + GUN_SPOT_COOLDOWN_MS
	var car := _suspect_kind == &"car"
	_clear_suspicion()
	_witnessed.erase(player.peer_id)
	var lines: Array = CAR_THEFT_LINES if car else GUN_SPOT_LINES
	if _in_crowd_group() and not car:
		say_line(lines[randi() % lines.size()])
		react_to_attack(player)
		return
	if randf() < GUN_CALL_CHANCE:
		_start_police_call(player, lines[randi() % lines.size()])
	else:
		_start_panic(player.global_position, &"gun")
		say_line(lines[randi() % lines.size()])


func _set_suspicion(value: float) -> void:
	_suspicion = clampf(value, 0.0, 1.0)
	net_suspicion = net_meter(_suspicion)


func _clear_suspicion() -> void:
	_set_suspicion(0.0)
	_suspect_peer = 0
	_suspect_seen = false


func _is_staring() -> bool:
	return _suspect_seen and _suspicion >= SUSPICION_STARE and not pinned \
		and _talking_to == 0 and stand_pose < 0


## Stop on the sidewalk and keep eyes on the gunman while the meter fills.
func _stare_at_suspect(delta: float) -> void:
	ped_stand(delta)
	var gunman := NetUtil.player_for_peer(_suspect_peer)
	if gunman == null:
		return
	var to := gunman.global_position - global_position
	to.y = 0.0
	if to.length_squared() < 0.0004:
		return
	set_world_yaw(lerp_angle(world_yaw(), atan2(-to.x, -to.z), 1.0 - exp(-6.0 * delta)))


## Replicated 0..1 eye meter toward a drawn gun, or a shopkeeper watching
## someone walk off with unpaid goods ([Stores]). 0 when calm.
func suspicion_ratio() -> float:
	if is_dead() or _ragdolling:
		return 0.0
	return maxf(net_suspicion, shoplift_ratio())


## 0..1 shopkeeper eye on unpaid goods leaving the shop ([Stores]).
func shoplift_ratio() -> float:
	return Stores.theft_level(self) if Stores != null else 0.0


## Police markers read as the law; everyone else is a citizen.
func is_law() -> bool:
	return false


static func target_is_crouched(node: Node) -> bool:
	return node != null and node.has_method("is_crouched") and bool(node.call("is_crouched"))


static func notice_range_for(base: float, target: Node = null) -> float:
	return base * CROUCH_SIGHT if target_is_crouched(target) else base


static func notice_fill_for(base: float, target: Node = null) -> float:
	return base * CROUCH_NOTICE if target_is_crouched(target) else base


static func _flat_distance(from: Vector3, to: Vector3) -> float:
	var delta := to - from
	delta.y = 0.0
	return delta.length()


## Same-level street eye: horizontal range, a narrow forward cone, and a
## tight vertical window so a road or balcony above does not count.
static func notice_reaches(from: Vector3, to: Vector3, forward: Vector3,
		range_m: float, half_deg: float = NOTICE_CONE) -> bool:
	var delta := to - from
	if absf(delta.y) > NOTICE_MAX_RISE:
		return false
	var flat := Vector3(delta.x, 0.0, delta.z)
	var dist := flat.length()
	if dist > range_m:
		return false
	if dist < 0.02:
		return absf(delta.y) <= NOTICE_MAX_RISE
	if absf(atan2(delta.y, dist)) > deg_to_rad(NOTICE_MAX_PITCH):
		return false
	if dist <= 2.0:
		return true
	var fwd := Vector3(forward.x, 0.0, forward.z)
	if fwd.length_squared() < 0.0001:
		return true
	return fwd.normalized().dot(flat / dist) >= cos(deg_to_rad(half_deg))


func _can_see_point(from: Vector3, to: Vector3, target: Node3D) -> bool:
	var space := get_world_3d().direct_space_state if get_world_3d() != null else null
	if space == null:
		return true
	var query := PhysicsRayQueryParameters3D.create(from, to, 1 | 16 | 128)
	query.exclude = [get_rid()]
	if target is CollisionObject3D:
		query.exclude.append((target as CollisionObject3D).get_rid())
	# Eyes see through chain-link fences ([ShootThrough]).
	var hit := ShootThrough.ray(space, query)
	return hit.is_empty()


## Replicated 0..1 progress of an in-flight 911 call (0 when not calling).
func call_ratio() -> float:
	return net_call


func is_calling_police() -> bool:
	return net_call > 0.01 and not is_dead()


## A 911 call landed: WANTED for a lethal crime ([param lethal]), else
## UNDER ARREST ([method PoliceChaseDirector.mark_crime]).
func _mark_player_wanted(player: Player, lethal: bool = false) -> void:
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		var chase := node as PoliceChaseDirector
		if chase != null:
			chase.mark_crime(player, lethal)


## Server: [param peer] is off the hook ([method PoliceChaseDirector.clear_all_wanted],
## a job's end): a 911 call about them hangs up before it lands and the
## suspicion eye on them empties. A caller still runs; a new crime starts over.
func drop_police_report(peer: int) -> void:
	if peer == 0:
		return
	if _calling_peer == peer:
		_calling_peer = 0
		_call_progress = 0.0
		_call_lethal = false
		net_call = 0.0
	_witnessed.erase(peer)
	if _suspect_peer == peer:
		_clear_suspicion()


func _hide_head_meters() -> void:
	net_call = 0.0
	_call_progress = 0.0
	_clear_suspicion()
	if _call_meter != null and _call_meter.has_method("set_ratio"):
		_call_meter.call("set_ratio", 0.0)


func _sync_call_meter() -> void:
	if is_dead() or _ragdolling:
		_hide_head_meters()
		return
	var amount := net_call
	if amount <= 0.01:
		if _call_meter != null:
			_call_meter.call("set_ratio", 0.0)
		return
	_ensure_call_meter()
	if _call_meter != null:
		_call_meter.call("set_mark_text", "911")
		_call_meter.call("set_ratio", amount)


func _ensure_call_meter() -> void:
	if _call_meter != null:
		return
	_call_meter = NoticeMeterScript.new()
	_call_meter.name = "CallMeter"
	var top := character.visual_height() if character != null else 1.8
	_call_meter.position = Vector3(0.0, top + 0.38, 0.0)
	add_child(_call_meter)


func _begin_quest_talk(talk_id: StringName, player: Player, page: int) -> void:
	var lines := QuestLog.talk_lines(talk_id)
	if lines.is_empty() or player == null:
		return
	if page <= 0:
		var short := QuestLog.talk_short_line(talk_id, player)
		if not short.is_empty():
			_quest_talk_by_peer.erase(player.peer_id)
			_present_to(player.peer_id, short, _quest_finish_options())
			return
	var last := lines.size() - 1
	var at := clampi(page, 0, last)
	_quest_talk_by_peer[player.peer_id] = {"id": talk_id, "page": at}
	if at >= last:
		QuestLog.finish_talk(talk_id, player)
		_quest_talk_by_peer.erase(player.peer_id)
		_present_to(player.peer_id, lines[at], _quest_finish_options())
		return
	_present_to(player.peer_id, lines[at], QuestLog.continue_options())


func _advance_quest_talk(player: Player) -> void:
	var state: Dictionary = _quest_talk_by_peer.get(player.peer_id, {})
	var talk_id := StringName(state.get("id", &""))
	if talk_id == &"":
		return
	_begin_quest_talk(talk_id, player, int(state.get("page", 0)) + 1)


func _quest_finish_options() -> Array:
	return QuestLog.merged_options(archetype)


func _sell_junk(player: Player) -> String:
	var total := 0
	var sold := 0
	for i in player.inventory.slots.size():
		var id := player.inventory.slot_id(i)
		if id == &"":
			continue
		var item := ItemDB.get_item(id)
		if item == null:
			continue
		if not can_sell_item(item):
			continue
		var amount := player.inventory.slot_count_at(i)
		total += int(round(unit_sell_value(item) * amount * GameState.sell_multiplier()))
		sold += amount
		player.inventory.set_slot(i, &"", 0)

	if sold == 0:
		return "You've got nothing I want."
	GameState.add_money(total, player)
	# The shop buy sound, flat for the seller on their own peer.
	_purchase_fx.rpc(player.peer_id)
	return "%d pieces. That's %s." % [sold, GameState.format_money(total)]


func _pay_bill(player: Player) -> String:
	if GameState.is_debt_cleared():
		return "You're clear. Enjoy it while it lasts."
	var amount := GameState.current_bill_amount()
	var have := GameState.rent_funds(player)
	if have < amount:
		return "You're %s short. Come back." % GameState.format_money(amount - have)
	if not GameState.try_pay_bill(player, true):
		return "You're %s short. Come back." % GameState.format_money(
			amount - GameState.rent_funds(player))
	_money_fx.rpc()
	return "Received. He'll be pleased. Relatively."


func shop_catalog() -> Array[StringName]:
	return shop_stock()


func shop_stock() -> Array[StringName]:
	var source: Array[StringName] = []
	if archetype == &"gas_vendor" or archetype == &"grocery_vendor":
		source = _food_drink_ids()
		if archetype == &"gas_vendor":
			source.append_array(GAS_STATION_EXTRA)
	elif archetype == &"hardware_vendor":
		source = HARDWARE_STOCK
	elif archetype == &"furniture_vendor":
		source = FurnitureShop.all_ids()
	elif archetype == &"clothing_vendor":
		source = ClothingShop.all_ids()
	elif archetype == &"skate_vendor":
		source = SKATE_STOCK
	elif archetype == PAWN_VENDOR:
		source = PAWN_STOCK
	elif archetype == &"gardener":
		source = GARDENER_STOCK
	elif archetype == &"gaimania_zakaria":
		source = ZAKARIA_STOCK
	elif archetype == &"gun_vendor":
		source = GUN_STOCK
	elif archetype == &"blackmarket_vendor":
		source = BLACKMARKET_STOCK
	elif archetype == &"pizza_vendor":
		source = PIZZERIA_STOCK
	elif archetype == &"casino_bartender":
		source = CASINO_BAR_STOCK
	var out: Array[StringName] = []
	var gated := not UNGATED_VENDORS.has(archetype)
	for id: StringName in source:
		var item := ItemDB.get_item(id)
		if item == null:
			continue
		if gated and item.unlock_tier > GameState.tier:
			continue
		if archetype == PAWN_VENDOR and pawn_gear(item):
			continue
		out.append(id)
	return out


## A row this vendor shows but will not sell yet: its UPGRADES perk (or, for
## rounds, every gun that fires them) is not bought ([method Heists.item_locked]).
## The shop window draws it locked; [method _server_checkout] refuses it.
func shop_locked(item_id: StringName) -> bool:
	return PERK_GATED_VENDORS.has(archetype) and Heists != null and Heists.item_locked(item_id)


func shop_quantity(_item_id: StringName) -> int:
	return -1


func _food_drink_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for entry: Variant in ItemDB.items_in_category(ItemData.Category.FOOD):
		var item := entry as ItemData
		if item == null or item.id == &"" or PIZZERIA_ONLY.has(item.id) or NOT_SOLD_FOOD.has(item.id) \
				or BAR_ONLY.has(item.id):
			continue
		out.append(item.id)
	return out


static func shop_price(item: ItemData) -> int:
	if item == null:
		return 0
	if item.buy_price > 0:
		return item.buy_price
	return maxi(1, item.sell_value * 2)


## What a [param vendor] archetype charges for [param item]: [method shop_price]
## times its [constant VENDOR_MARKUP], rounded to a clean figure. A fixed
## [member ItemData.buy_price] (rounds) is the same everywhere.
static func vendor_price(item: ItemData, vendor: StringName) -> int:
	var base := shop_price(item)
	if item != null and item.buy_price > 0:
		return base
	var markup := float(VENDOR_MARKUP.get(vendor, 1.0))
	if is_equal_approx(markup, 1.0):
		return base
	return clean_price(base * markup)


## [param raw] to the nearest $1 under $20, $5 under $200, else $10.
static func clean_price(raw: float) -> int:
	var step := 1 if raw < 20.0 else (5 if raw < 200.0 else 10)
	return maxi(1, roundi(raw / step) * step)


## This vendor's price for [param item] (the window shows it, checkout charges it).
func price_of(item: ItemData) -> int:
	return vendor_price(item, archetype)


func request_checkout(basket: Dictionary) -> void:
	if NetUtil.is_server(self):
		_server_checkout(_local_peer(), basket)
	else:
		_rpc_checkout.rpc_id(1, basket)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_checkout(basket: Dictionary) -> void:
	if NetUtil.is_server(self):
		_server_checkout(multiplayer.get_remote_sender_id(), basket)


## Clothing store PURCHASE: same basket keys as [method request_checkout]
## (item ids), but every piece goes straight on (one per worn slot) and the
## pieces it replaces go back in the bag.
func request_outfit(basket: Dictionary) -> void:
	if NetUtil.is_server(self):
		_server_checkout(_local_peer(), basket, true)
	else:
		_rpc_outfit.rpc_id(1, basket)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_outfit(basket: Dictionary) -> void:
	if NetUtil.is_server(self):
		_server_checkout(multiplayer.get_remote_sender_id(), basket, true)


func _server_checkout(peer: int, basket: Dictionary, wear: bool = false) -> void:
	var player := NetUtil.player_for_peer(peer)
	if player == null or player.global_position.distance_to(global_position) > SHOP_REACH:
		return
	var catalog := shop_catalog()
	var lines: Array[Dictionary] = []
	var total := 0
	var slots_taken: Dictionary = {}
	for key: Variant in basket.keys():
		# Item ids (an old client's coloured "item@color" key buys the item as modelled).
		var item_id := ClothingShop.key_item(key)
		var want := maxi(int(basket[key]), 0)
		if want <= 0 or not catalog.has(item_id):
			continue
		var item := ItemDB.get_item(item_id)
		if item == null:
			continue
		if shop_locked(item_id):
			# Server-side gate: a locked row never sells, whatever the window sent.
			_tell_shop(peer, "Unlock the %s in UPGRADES first." % item.display_name)
			return
		if wear:
			# One piece per slot, and nothing for a piece already worn as is.
			if not item.is_armor() or slots_taken.has(int(item.armor_slot)):
				continue
			var slot := int(item.armor_slot)
			if player.worn_id(slot) == String(item_id):
				continue
			slots_taken[slot] = true
			want = 1
		var stock := shop_quantity(item_id)
		if stock == 0:
			continue
		if stock > 0:
			want = mini(want, stock)
		var price := price_of(item)
		lines.append({"id": item_id, "item": item, "count": want, "price": price})
		total += price * want
	if lines.is_empty():
		_tell_shop(peer, "Basket's empty.")
		return
	# All or nothing: the whole basket (or, at the clothing store, the pieces
	# it takes off) must fit in the bag once the cash is paid out of it (a
	# card seller takes the rest from the family bank: [CardSellers]).
	var split := GameState.pay_split(total, archetype, player)
	if player.inventory == null or not player.inventory.can_fit_all(
			_checkout_bag_goods(lines, player, wear), {GameState.CASH_ID: int(split["cash"])}):
		_tell_shop(peer, Inventory.NO_ROOM_TEXT)
		return
	if not GameState.try_pay(total, archetype, player):
		_tell_shop(peer, GameState.pay_refusal(total, archetype, player))
		return
	var refund := 0
	var bought := 0
	var guns := 0
	for line: Dictionary in lines:
		var item_id: StringName = line["id"]
		var want: int = line["count"]
		var price: int = line["price"]
		if wear:
			if player.server_wear_new(item_id):
				bought += 1
			else:
				refund += price
			continue
		var leftover := WorldRuntime.give_item(player, item_id, want)
		var taken := want - leftover
		if leftover > 0:
			refund += leftover * price
		if taken <= 0:
			continue
		bought += taken
		if (line["item"] as ItemData).is_gun():
			guns += taken
	if refund > 0:
		GameState.refund_pay(refund, split, player)
	if bought <= 0:
		_tell_shop(peer, "No space left.")
		return
	_purchase_fx.rpc(peer)
	# Story gear runs (the First Job: buy a gun at the black market).
	if QuestLog != null:
		QuestLog.note_event(&"vendor_bought", {"vendor": archetype, "count": bought, "gun": guns > 0})
	# No receipt toast: the pickup feed already shows what went in the bag.
	server_end_shop_visit(peer)


## What a checkout of [param lines] puts in [param player]'s bag (id -> count):
## the goods, or with [param wear] the worn pieces they replace.
static func _checkout_bag_goods(lines: Array[Dictionary], player: Player, wear: bool) -> Dictionary:
	var out := {}
	for line: Dictionary in lines:
		var item: ItemData = line["item"]
		var id := StringName(line["id"])
		if wear:
			var previous := player.worn_id(int(item.armor_slot))
			if previous != "" and previous != String(id):
				out[StringName(previous)] = int(out.get(StringName(previous), 0)) + 1
		else:
			out[id] = int(out.get(id, 0)) + int(line["count"])
	return out


## Server: a purchase went through, so the visit is over. This vendor stops
## talking to [param peer] and the buyer's shop, clothing and dialogue windows
## shut (purchase SFX and the goods already went out). Every vendor
## sale calls it: the shop window, the clothing PURCHASE, the shelf counter's
## Buy Items and the gas tab's fill ([method server_end_visits_of]).
func server_end_shop_visit(peer: int) -> void:
	if not NetUtil.is_server(self) or peer <= 0:
		return
	_rob_odds.erase(peer)
	_quest_talk_by_peer.erase(peer)
	if _talking_to == peer:
		_talking_to = 0
		_enter_idle()
	if peer == _local_peer():
		_close_visit_windows()
	elif NetUtil.can_see(self, peer):
		_rpc_close_visit.rpc_id(peer)


## Server: ends [param peer]'s talk with whichever vendor they are at (a sale
## made outside [Npc], like [method Vehicle.request_refuel] from the gas tab).
static func server_end_visits_of(tree: SceneTree, peer: int) -> void:
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group(GROUP):
		var npc := node as Npc
		if npc != null and npc._talking_to == peer:
			npc.server_end_shop_visit(peer)


@rpc("authority", "call_remote", "reliable")
func _rpc_close_visit() -> void:
	_close_visit_windows()


## Buyer's screen: shuts the windows still showing this vendor after
## [constant VISIT_CLOSE_DELAY]; one bound to another vendor meanwhile stays.
func _close_visit_windows() -> void:
	if VISIT_CLOSE_DELAY <= 0.0 or not is_inside_tree():
		_shut_visit_windows()
	else:
		get_tree().create_timer(VISIT_CLOSE_DELAY).timeout.connect(_shut_visit_windows)


func _shut_visit_windows() -> void:
	for id: StringName in [&"shop", &"clothing_shop"]:
		var window := UIManager.find_window(id)
		if window != null and window.is_open and window.get(&"_vendor") == self:
			window.close()
	var talk := UIManager.find_window(&"dialogue")
	if talk != null and talk.is_open and talk.call(&"talking_npc") == self:
		talk.close()


func _open_shop_for(player: Player, tab: StringName = &"") -> void:
	if player == null:
		return
	if player.is_local:
		_open_shop_ui(tab)
	else:
		_rpc_open_shop.rpc_id(player.peer_id, tab)


@rpc("authority", "call_remote", "reliable")
func _rpc_open_shop(tab: StringName) -> void:
	_open_shop_ui(tab)


func _open_shop_ui(tab: StringName = &"") -> void:
	# The clothing vendor fits you at the store's mirror instead of the counter list.
	var window: Node = UIManager.find_window(&"clothing_shop") if archetype == &"clothing_vendor" else null
	if window != null:
		window.call("bind_vendor", self)
		UIManager.open(&"clothing_shop")
		return
	window = UIManager.find_window(&"shop")
	if window == null:
		return
	if window.has_method("bind_vendor"):
		window.call("bind_vendor", self, tab)
	UIManager.open(&"shop")


func _open_sell_for(player: Player) -> void:
	if player == null:
		return
	if player.is_local:
		_open_sell_ui()
	else:
		_rpc_open_sell.rpc_id(player.peer_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_open_sell() -> void:
	_open_sell_ui()


func _open_sell_ui() -> void:
	var window := UIManager.find_window(&"sell")
	if window == null:
		return
	if window.has_method("bind_vendor"):
		window.call("bind_vendor", self)
	UIManager.open(&"sell")


static func player_sell_price(item: ItemData, count: int = 1) -> int:
	if item == null or count <= 0:
		return 0
	return maxi(1, int(round(unit_sell_value(item) * count * GameState.sell_multiplier())))


## What a vendor pays for one [param item] before the rank bonus: its
## [member ItemData.sell_value], but never over half a fixed
## [member ItemData.buy_price], so rounds bought at $1 never sell back at a
## profit. Dumpster junk fetches [constant DUMPSTER_SCRAP_SCALE] of that.
static func unit_sell_value(item: ItemData) -> float:
	if item == null:
		return 0.0
	var value := float(item.sell_value)
	if item.buy_price > 0:
		value = minf(value, item.buy_price * 0.5)
	if Dumpster.LOOT_IDS.has(item.id):
		value *= DUMPSTER_SCRAP_SCALE
	return value


func can_sell_item(item: ItemData) -> bool:
	if item == null or item.sell_value <= 0 or GameState.is_cash(item.id):
		return false
	if archetype == &"gaimania_zakaria":
		return false
	if archetype == SCRAPPER:
		return _scrapper_buys(item)
	if archetype == FURNITURE_VENDOR:
		return FurnitureShop.all_ids().has(item.id)
	if archetype == PAWN_VENDOR:
		return pawn_buys(item)
	return true


## What the pawnbroker takes (batch 13: absolutely anything): every item with
## a sell value, guns, rounds, armour, drills, picks, explosives and
## contraband included, except cash and [constant PAWN_NEVER]. Items with no
## sell value (the casino's billiard cue, a fresh-cut weed plant) stay out.
static func pawn_buys(item: ItemData) -> bool:
	if item == null or item.sell_value <= 0 or GameState.is_cash(item.id):
		return false
	return not PAWN_NEVER.has(item.id)


## Gear the game hands out through progression, unlocked or not: the pawn
## shop never sells it off its own shelf (he still buys it, [method
## pawn_buys]). Weapons and their rounds, explosives, lockpicks and drills, anything an UPGRADES perk unlocks
## ([method PerkCatalog.perk_for_item]: the robber mask, the vests), anything
## the gun shop or the black market stocks (the helmet), and tools, weapons
## and armour behind a rent tier ([member ItemData.unlock_tier]). Clothes,
## cookware, boards, materials, food and household goods are not gear.
static func pawn_gear(item: ItemData) -> bool:
	if item == null:
		return false
	if item.category == ItemData.Category.WEAPON or item.weapon_kind != ItemData.WeaponKind.NONE:
		return true
	if item.lockpick_tier > 0 or item.is_drill or item.blast_radius > 0.0 or ItemDB.is_ammo(item.id):
		return true
	if GUN_STOCK.has(item.id) or BLACKMARKET_STOCK.has(item.id) or PerkCatalog.perk_for_item(item.id) != &"":
		return true
	return item.unlock_tier > 0 and item.category in [ItemData.Category.TOOL,
		ItemData.Category.WEAPON, ItemData.Category.ARMOR]


## A bag row the pawnbroker takes: [method pawn_buys], paid for (no shop's
## unpaid tag) and empty (a pan holding food stays out).
static func pawn_row_ok(row: Dictionary) -> bool:
	if row.is_empty() or int(row.get("count", 0)) <= 0 or Inventory.unpaid_of(row) != "":
		return false
	var contents: Variant = row.get("contents", [])
	if contents is Array and not (contents as Array).is_empty():
		return false
	return pawn_buys(ItemDB.get_item(StringName(row.get("id", &""))))


## What the pawnbroker pays for [param count] of bag row [param row]:
## [method unit_sell_value] (sell value, at most half a fixed price) times
## the rank bonus and a worn piece's durability, rounded down. Always under
## what any vendor asks ([method shop_price] is twice the sell value, the
## top rank bonus is x1.3). Batch 13: never under [constant PAWN_FLOOR] a
## sale, so a lone round or one piece of junk still pays (no vendor sells
## anything for less, so the floor never beats buying it).
static func pawn_price(row: Dictionary, count: int) -> int:
	if ItemDB.get_item(StringName(row.get("id", &""))) == null or count <= 0:
		return 0
	return maxi(PAWN_FLOOR, pawn_value(row, count))


## [method pawn_price] before the [constant PAWN_FLOOR] (the sell window's
## "each" line: a cheap round reads "Under $1 each").
static func pawn_value(row: Dictionary, count: int) -> int:
	var item := ItemDB.get_item(StringName(row.get("id", &"")))
	if item == null or count <= 0:
		return 0
	var raw := unit_sell_value(item) * count * GameState.sell_multiplier() * Inventory.wear_of(row)
	return maxi(0, floori(raw + 0.0001))


## Pawn sell window: sell [param count] of bag slot [param slot_index]
## (holding [param id]) to this pawnbroker. The host checks everything again.
func request_pawn_sell(slot_index: int, id: StringName, count: int) -> void:
	if NetUtil.is_server(self):
		_server_pawn_sell(_local_peer(), slot_index, id, count)
	else:
		_rpc_pawn_sell.rpc_id(1, slot_index, id, count)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_pawn_sell(slot_index: int, id: StringName, count: int) -> void:
	if NetUtil.is_server(self):
		_server_pawn_sell(multiplayer.get_remote_sender_id(), slot_index, id, count)


func _server_pawn_sell(peer: int, slot_index: int, id: StringName, count: int) -> void:
	var player := NetUtil.player_for_peer(peer)
	if player == null or player.inventory == null 			or player.global_position.distance_to(global_position) > SHOP_REACH:
		return
	if archetype != PAWN_VENDOR or is_dead():
		return
	var bag := player.inventory
	if slot_index < 0 or slot_index >= bag.slots.size():
		return
	var row: Dictionary = bag.slots[slot_index]
	if StringName(row.get("id", &"")) != id or not pawn_row_ok(row):
		_tell_shop(peer, "Not buying that.")
		return
	var have := int(row["count"])
	var amount := clampi(count, 1, have)
	var price := pawn_price(row, amount)
	if price <= 0:
		_tell_shop(peer, "Not worth a dollar. Bring more.")
		return
	if have > amount:
		bag.patch_slot(slot_index, {"count": have - amount})
	else:
		bag.set_slot(slot_index, &"", 0)
	GameState.add_money(price, player)
	# No receipt toast: the pickup feed shows the cash coming in.
	_purchase_fx.rpc(peer)


## What the salvage yard's scrapper takes: junk that grinds down
## ([member ItemData.is_scrappable]) and loose materials and parts. Never
## cash, contraband (weed, products, money bags), carry-only goods or ammo of
## any kind ([method ItemDB.is_ammo]: rounds grind down, but he won't buy them).
func _scrapper_buys(item: ItemData) -> bool:
	if item == null or item.sell_value <= 0 or GameState.is_cash(item.id) or item.illegal or item.carry_only:
		return false
	if ItemDB.is_ammo(item.id):
		return false
	return item.is_scrappable or item.category == ItemData.Category.MATERIAL \
		or item.category == ItemData.Category.COMPONENT


func request_sell(slot_index: int, count: int) -> void:
	if NetUtil.is_server(self):
		_server_sell(_local_peer(), slot_index, count)
	else:
		_rpc_sell.rpc_id(1, slot_index, count)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_sell(slot_index: int, count: int) -> void:
	if NetUtil.is_server(self):
		_server_sell(multiplayer.get_remote_sender_id(), slot_index, count)


func _server_sell(peer: int, slot_index: int, count: int) -> void:
	var player := NetUtil.player_for_peer(peer)
	if player == null or player.global_position.distance_to(global_position) > SHOP_REACH:
		return
	if archetype != SCRAPPER or is_dead():
		_tell_shop(peer, "I don't buy. Parts go in the rack.")
		return
	if slot_index < 0 or slot_index >= player.inventory.slots.size():
		return
	var id := player.inventory.slot_id(slot_index)
	var item := ItemDB.get_item(id)
	if not can_sell_item(item):
		_tell_shop(peer, "Not buying that.")
		return
	var have := player.inventory.slot_count_at(slot_index)
	var amount := clampi(count, 1, have)
	if amount <= 0:
		return
	var price := player_sell_price(item, amount)
	if have > amount:
		player.inventory.patch_slot(slot_index, {"count": have - amount})
	else:
		player.inventory.set_slot(slot_index, &"", 0)
	GameState.add_money(price, player)
	# No receipt toast: the pickup feed shows the cash coming in.
	_purchase_fx.rpc(peer)


## What [param inv] can sell back to the furniture vendor, item id -> units:
## paid stacks of [FurnitureCatalog] pieces with a sell value. A stack still
## tagged unpaid, or a pan holding food, stays out.
static func furniture_sellable(inv: Inventory) -> Dictionary:
	var out := {}
	if inv == null:
		return out
	var ids := FurnitureShop.all_ids()
	for row: Dictionary in inv.slots:
		if not _sellable_furniture_row(row, ids):
			continue
		var id := StringName(row["id"])
		out[id] = int(out.get(id, 0)) + int(row.get("count", 0))
	return out


static func _sellable_furniture_row(row: Dictionary, ids: Array[StringName]) -> bool:
	if row.is_empty() or int(row.get("count", 0)) <= 0 or Inventory.unpaid_of(row) != "":
		return false
	var contents: Variant = row.get("contents", [])
	if contents is Array and not (contents as Array).is_empty():
		return false
	var item := ItemDB.get_item(StringName(row.get("id", &"")))
	return item != null and item.sell_value > 0 and ids.has(item.id)


## Furniture vendor SELL tab: [param basket] (item id -> units) out of the bag
## for [method player_sell_price] per line. The host checks it again; units
## the bag no longer holds are skipped.
func request_sell_furniture(basket: Dictionary) -> void:
	if NetUtil.is_server(self):
		_server_sell_furniture(_local_peer(), basket)
	else:
		_rpc_sell_furniture.rpc_id(1, basket)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_sell_furniture(basket: Dictionary) -> void:
	if NetUtil.is_server(self):
		_server_sell_furniture(multiplayer.get_remote_sender_id(), basket)


func _server_sell_furniture(peer: int, basket: Dictionary) -> void:
	var player := NetUtil.player_for_peer(peer)
	if player == null or player.inventory == null \
			or player.global_position.distance_to(global_position) > SHOP_REACH:
		return
	if archetype != FURNITURE_VENDOR or is_dead():
		return
	var bag := player.inventory
	var ids := FurnitureShop.all_ids()
	var have := furniture_sellable(bag)
	var total := 0
	var sold := 0
	for key: Variant in basket.keys():
		var id := StringName(str(key))
		var item := ItemDB.get_item(id)
		var want := mini(maxi(int(basket[key]), 0), int(have.get(id, 0)))
		if want <= 0 or not can_sell_item(item):
			continue
		# Last slots first, like [method Inventory.remove].
		var left := want
		for i in range(bag.slots.size() - 1, -1, -1):
			if left <= 0:
				break
			var row: Dictionary = bag.slots[i]
			if StringName(row.get("id", &"")) != id or not _sellable_furniture_row(row, ids):
				continue
			var count := int(row["count"])
			var take := mini(count, left)
			if take < count:
				bag.patch_slot(i, {"count": count - take})
			else:
				bag.set_slot(i, &"", 0)
			left -= take
		var taken := want - left
		if taken > 0:
			total += player_sell_price(item, taken)
			sold += taken
	if sold <= 0:
		return
	GameState.add_money(total, player)
	# No receipt toast: the pickup feed shows the cash coming in.
	_purchase_fx.rpc(peer)
	server_end_shop_visit(peer)


func _local_peer() -> int:
	var local := UIManager.local_player as Player
	if local != null:
		return local.peer_id
	return 1


func _tell_shop(peer: int, reason: String) -> void:
	if peer <= 1:
		UIManager.toast(reason, UIManager.ToastKind.INFO)
	elif multiplayer.get_peers().has(peer):
		_notify_shop.rpc_id(peer, reason)


@rpc("authority", "call_remote", "reliable")
func _notify_shop(reason: String) -> void:
	UIManager.toast(reason, UIManager.ToastKind.INFO)


@rpc("authority", "call_local", "reliable")
func _money_fx() -> void:
	Sfx.play_at(&"money", self, -8.0)


## Shop buys and scrap sales: [param peer] hears it flat wherever they play
## (host or client), everyone else from the counter.
@rpc("authority", "call_local", "reliable")
func _purchase_fx(peer: int) -> void:
	if peer == _local_peer():
		Sfx.play_ui(&"purchase", -8.0)
	else:
		Sfx.play_at(&"purchase", self, -6.0)


func is_ragdolling() -> bool:
	return _ragdolling


## Only corpses drag ([F]); a knocked-down live ragdoll gets back up.
func can_carry_ragdoll() -> bool:
	return _ragdolling and net_carried_by == 0 and is_dead() and can_carry() \
		and not _body_clearing


func is_dead() -> bool:
	return health <= 0.0


func carry_display_name() -> String:
	return display_name


func ragdoll_grab_position() -> Vector3:
	if character != null:
		return character.hips_world_position()
	return global_position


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
	if is_dead():
		# Stays down; the body clear (_tick_body_clear) removes it later.
		_ragdoll_left = 9999.0
		if _body_left >= 0.0:
			_body_left = maxf(_body_left, BODY_GRACE_SECONDS)
	else:
		_ragdoll_left = RECOVER_AFTER_THROW
	if character != null:
		character.fling_ragdoll(throw_velocity)


## Server: deep water ([WaterKillZone]). The normal death (quests, jobs and
## gangs hear of it as any other), and the body clears in
## [constant WATER_BODY_SECONDS] (nobody can reach it). A protected NPC
## (never dies) is put back at [member home_position] instead.
func drown(at: Vector3) -> void:
	if not NetUtil.is_server(self):
		return
	_body_clear_cap = WATER_BODY_SECONDS
	if _body_left > WATER_BODY_SECONDS:
		_body_left = WATER_BODY_SECONDS
	if health <= 0.0:
		return
	if is_protected_npc():
		_body_clear_cap = BODY_CLEAR_SECONDS
		if home_position != Vector3.ZERO:
			global_position = home_position
			velocity = Vector3.ZERO
			reset_physics_interpolation()
		return
	apply_hit(ExplosionFx.LETHAL_DAMAGE, at, 0.0, Vector3.DOWN, &"water")


func is_protected_npc() -> bool:
	return archetype == &"gaimania_zakaria"


## [param vehicle]: a car at speed threw the body; [param impulse] is then the
## launch velocity (m/s) for [method CharacterVisual.apply_vehicle_launch].
func apply_prop_knock(impulse: Vector3, from: Vector3, seconds: float = -1.0, vehicle: bool = false,
		limbs: int = 0) -> void:
	if not NetUtil.is_server(self) or net_carried_by != 0 or is_protected_npc() or _vacant:
		return
	if health <= 0.0:
		_rpc_ragdoll_begin.rpc(impulse, from, false, vehicle, limbs)
		return
	_ragdoll_left = ragdoll_seconds if seconds <= 0.0 else seconds
	if _talking_to != 0:
		_close_talk()
	if ped_event != null:
		ped_leave_event()
	_rpc_ragdoll_begin.rpc(impulse, from, false, vehicle)


@rpc("authority", "call_local", "reliable")
func _rpc_ragdoll_begin(impulse: Vector3, from: Vector3, lethal: bool = false, vehicle: bool = false,
		limbs: int = 0) -> void:
	if lethal:
		health = 0.0
	if health <= 0.0 and _body_left < 0.0 and NetUtil.is_server(self):
		_body_left = minf(BODY_CLEAR_SECONDS, _body_clear_cap)
	var already := _ragdolling
	_ragdolling = true
	_wake()
	_state = 0
	velocity = Vector3.ZERO
	if visual != null:
		visual.process_mode = Node.PROCESS_MODE_INHERIT
	if collider != null:
		collider.disabled = true
	if interactable != null:
		if health <= 0.0:
			_set_search_prompt()
		else:
			interactable.enabled = false
	if name_tag != null:
		name_tag.visible = false
	_hide_head_meters()
	if character != null:
		if not already:
			character.start_ragdoll(get_rid())
		if vehicle:
			character.apply_vehicle_launch(impulse)
		else:
			character.apply_ragdoll_impulse(impulse, from)
	if limbs != 0 and health <= 0.0 and not _body_clearing:
		limb_mask = Dismember.normalized(limb_mask | limbs)
		if character != null:
			character.dismember(limbs, true, impulse)
	Sfx.play_at(&"land", self, -12.0, randf_range(0.7, 0.95))


## A body this peer was not shown dying (late join, interest): its lost
## limbs are simply gone, nothing flies.
func sync_limbs() -> void:
	if character == null:
		return
	if limb_mask != 0 and health <= 0.0:
		character.dismember(limb_mask, false)
	elif limb_mask == 0:
		character.restore_limbs()


func _finish_ragdoll() -> void:
	if not NetUtil.is_server(self) or not _ragdolling:
		return
	if health <= 0.0:
		# A corpse stays down; the body clear (_tick_body_clear) removes it.
		_ragdoll_left = 9999.0
		return
	if net_carried_by != 0:
		return
	var hips := character.hips_world_position() if character != null else global_position
	var feet := _snap_to_floor(hips)
	_rpc_ragdoll_end.rpc(feet, world_yaw())


@rpc("authority", "call_local", "reliable")
func _rpc_ragdoll_end(feet: Vector3, yaw: float) -> void:
	if character != null:
		character.stop_ragdoll()
	limb_mask = 0
	_ragdolling = false
	_ragdoll_left = 0.0
	global_position = feet
	set_world_yaw(yaw)
	# Up on its feet whatever the flop or a cab seat left on the root.
	stand_upright()
	velocity = Vector3.ZERO
	net_position = feet
	net_yaw = yaw
	reset_physics_interpolation()
	if collider != null:
		collider.disabled = false
	if interactable != null:
		interactable.position = Vector3.ZERO
		_refresh_living_interactable()
	_enter_idle()


func _snap_to_floor(at: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var params := PhysicsRayQueryParameters3D.create(
		at + Vector3.UP * 0.9, at + Vector3.DOWN * 3.0)
	params.collision_mask = 1 | 16
	params.exclude = ragdoll_exclude_rids()
	var hit := space.intersect_ray(params)
	if hit.is_empty():
		return Vector3(at.x, global_position.y, at.z)
	return Vector3(at.x, float(hit.position.y), at.z)


func apply_hit(amount: float, hit_from: Vector3, knockback: float,
		shot_dir: Vector3 = Vector3.ZERO, source: StringName = &"") -> void:
	if not NetUtil.is_server(self) or health <= 0.0 or is_protected_npc():
		return
	var dealt := maxf(0.0, amount)
	health = maxf(0.0, health - dealt)
	_hold_full()
	# Hit on its feet: a knock never leans the capsule (a ragdoll starts
	# from the bones, and its end stands up again, [method _rpc_ragdoll_end]).
	if not _ragdolling:
		stand_upright()
	WorldRuntime.play_hit_blood(self, hit_from, shot_dir, dealt)
	_last_source = source
	last_hit_peer = _pending_hit_peer if source == &"player" else 0
	_last_hit_from = hit_from
	_last_knock = knockback
	_last_shot_dir = shot_dir
	var dir := shot_dir
	if dir.length_squared() < 0.0001:
		dir = global_position - hit_from
		dir.y = 0.2
	if dir.length_squared() < 0.0001:
		dir = -global_basis.z
	dir = dir.normalized()
	velocity += dir * knockback + Vector3.UP * minf(knockback * 0.22, 3.2)
	_state = 0
	_idle_timer = 0.7
	if _talking_to != 0:
		_close_talk()
	if ped_event != null:
		ped_leave_event()
	_rpc_health.rpc(health, max_health)
	if last_hit_peer != 0 and WorldEvents != null:
		# The cop stop's crime memory: assault, or a killing.
		WorldEvents.note_npc_hit(self, last_hit_peer, health <= 0.0)
	# A car hit ([method Vehicle._server_run_over]) is damage only: no
	# panic, no fight back, no call to the police.
	if source != &"vehicle":
		_on_damaged(dealt)
	var killed := health <= 0.0
	if killed:
		_on_died()
	else:
		Sfx.play_at(&"melee_hit", self, -10.0, randf_range(0.85, 1.15))
	if last_hit_peer != 0:
		_report_violence(last_hit_peer, killed)


## Server: a round or a blow landing on this body after it died, on
## [param collider] (its ragdoll bone) at [param at]: blood whatever the
## weapon ([param dealt], its damage), and the hit limb comes off when
## [param item] severs at [param dist] metres ([method Dismember.corpse_hit]):
## one limb message, each limb once.
func apply_corpse_hit(collider: Variant, at: Vector3, shot_dir: Vector3, item: ItemData,
		dist: float, dealt: float) -> void:
	if not NetUtil.is_server(self) or health > 0.0 or _body_clearing or _vacant or not _ragdolling:
		return
	# One burst for a volley (a shotgun's pellets, a swing through three bones).
	var now := Time.get_ticks_msec()
	if now - _corpse_blood_msec >= Dismember.CORPSE_BLOOD_GAP_MSEC:
		_corpse_blood_msec = now
		WorldRuntime.play_corpse_blood(self, at, shot_dir, dealt)
	if now - _died_msec < Dismember.CORPSE_GRACE_MSEC:
		return
	var limb := Dismember.corpse_hit(self, collider, item, at, dist, limb_mask)
	if limb != 0:
		_rpc_ragdoll_begin.rpc(CharacterVisual.shot_ragdoll_impulse(shot_dir, item.knockback)
			* Dismember.CORPSE_SHOVE, at, false, false, limb)


## Server, a moment after the death: the body has come down, it bleeds out.
func _bleed_pool() -> void:
	if not is_inside_tree() or health > 0.0 or _body_clearing or _vacant or not _ragdolling \
			or character == null or net_carried_by != 0:
		return
	WorldRuntime.play_blood_pool(self, character.hips_world_position())


## Server: player [param peer] just hurt (or, [param killed], killed) this
## body. Officers who see him or the spot ([method PoliceNpc.witness_crime])
## take it up: a killing or a shot is WANTED, a punch or a blade that
## did not kill is suspicion, then UNDER ARREST. Officers hurt themselves
## ([method PoliceNpc._on_damaged]) and armed crews and robbers (a fight, not
## a crime on the street; their gunfire is still heard) are left out.
func _report_violence(peer: int, killed: bool) -> void:
	if self is PoliceNpc or self is HostileNpc or not is_inside_tree():
		return
	var attacker := NetUtil.player_for_peer(peer)
	if attacker == null or attacker.is_dead():
		return
	var lethal := killed or (not attacker.is_in_vehicle() and _held_weapon_kind(attacker) == &"gun")
	for node: Node in get_tree().get_nodes_in_group(PoliceNpc.POLICE_GROUP):
		var cop := node as PoliceNpc
		if cop != null and cop.health > 0.0:
			cop.witness_crime(attacker, lethal, global_position)


## Server: [param driver] ran this body over with the car he drives, at a
## damaging speed ([method Vehicle._server_run_over]); [param killed] when
## that hit killed it. A run-over is damage only (no panic, no 911); the
## bodies that take it as an attack override this (Harbour Boys
## [method GangNpc.on_run_over_by], officers [method PoliceNpc.on_run_over_by]).
func on_run_over_by(_driver: Player, _killed: bool) -> void:
	pass


## Server: [method apply_hit] from player [param peer]'s weapon, so a kill
## can be credited to them ([member last_hit_peer]).
func apply_player_hit(peer: int, amount: float, hit_from: Vector3, knockback: float,
		shot_dir: Vector3 = Vector3.ZERO) -> void:
	_pending_hit_peer = peer
	apply_hit(amount, hit_from, knockback, shot_dir, &"player")
	_pending_hit_peer = 0


func _show_health_bar() -> void:
	if _health_bar != null:
		_health_bar.show_health(health, max_health)


@rpc("authority", "call_local", "unreliable")
func _rpc_health(current: float, maximum: float) -> void:
	health = current
	max_health = maximum
	_show_health_bar()


## Civilians answer a player's hit (see [method react_to_attack]); a stray
## round from anyone else just sends them running. Armed subclasses override.
func _on_damaged(_amount: float) -> void:
	if not NetUtil.is_server(self) or health <= 0.0 or not can_panic():
		return
	var attacker := _attacker_for_hit() if _last_source == &"player" else null
	if attacker != null:
		react_to_attack(attacker)
	elif _brawl_peer == 0 and _calling_peer == 0:
		_start_panic(_last_hit_from, &"gun")


## The player behind the last hit: the shooter or swinger when the hit says
## who ([member last_hit_peer]; null once they are dead or gone, so a blast or
## a round still in flight is never pinned on whoever stands nearest). Hits
## that name nobody: melee passes the swinger's spot as the hit origin, a
## bullet the impact point, so the closest player in earshot.
func _attacker_for_hit() -> Player:
	if last_hit_peer > 0:
		var shooter := NetUtil.player_for_peer(last_hit_peer)
		return shooter if shooter != null and not shooter.is_dead() else null
	var best: Player = null
	var best_d := 8.0
	var near: Player = null
	var near_d := SHOTGUN_HEAR_RANGE
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead():
			continue
		var d := player.global_position.distance_to(_last_hit_from)
		if d < best_d:
			best_d = d
			best = player
		var mine := player.global_position.distance_to(global_position)
		if mine < near_d:
			near_d = mine
			near = player
	return best if best != null else near


## Server. [param attacker] hit this civilian ([param direct]) or one of its
## hangout mates. Roll: swing back when close, run while dialling 911, or just
## run. A direct hit passes the roll on to the rest of the hangout.
func react_to_attack(attacker: Player, direct: bool = true) -> void:
	if not NetUtil.is_server(self) or attacker == null or attacker.is_dead() or not can_panic():
		return
	if _brawl_peer != 0 or _calling_peer != 0:
		return
	if _talking_to != 0:
		_close_talk()
	if ped_event != null:
		ped_leave_event()
	var near := _flat_distance(global_position, attacker.global_position) <= FIGHT_BACK_RANGE
	var fight := FIGHT_BACK_CHANCE * (0.5 if _held_weapon_kind(attacker) == &"gun" else 1.0)
	var roll := randf()
	if near and roll < fight:
		_begin_brawl(attacker)
	elif roll < fight + HIT_CALL_CHANCE:
		# Shot at (a gun in his hand): WANTED when it lands; a punch or a
		# blade that did not kill is UNDER ARREST.
		_start_police_call(attacker, HIT_CALL_LINES[randi() % HIT_CALL_LINES.size()],
			_held_weapon_kind(attacker) == &"gun")
	else:
		_start_panic(attacker.global_position, &"melee")
	if direct:
		_alert_crowd(attacker)


func _alert_crowd(attacker: Player) -> void:
	if _in_crowd_group() and hangout_point.has_method("alarm_civilians"):
		hangout_point.call("alarm_civilians", attacker, self)


func _begin_brawl(attacker: Player) -> void:
	_brawl_peer = attacker.peer_id
	_brawl_left = randf_range(BRAWL_SECONDS.x, BRAWL_SECONDS.y)
	_brawl_ready = Time.get_ticks_msec() * 0.001 + 0.45
	_melee_wound = false
	_panic_left = 0.0
	if character != null:
		character.stop_talk()
	say_line(FIGHT_BACK_LINES[randi() % FIGHT_BACK_LINES.size()])


func _simulate_brawl(delta: float) -> void:
	_brawl_left -= delta
	var foe := NetUtil.player_for_peer(_brawl_peer)
	var gap := _flat_distance(global_position, foe.global_position) if foe != null else INF
	if foe == null or foe.is_dead() or _brawl_left <= 0.0 or gap > BRAWL_LEASH:
		_end_brawl()
		return
	if gap > BRAWL_REACH:
		nav.hunt(foe, foe.global_position, delta, FLEE_SPEED, BRAWL_REACH - 0.3)
		_state = STATE_PANIC
		return
	ped_stand(delta)
	ped_face(foe.global_position, delta)
	_state = STATE_BRAWL
	var now := Time.get_ticks_msec() * 0.001
	if now < _brawl_ready:
		_wind_up_melee(_brawl_ready - now, CharacterVisual.FISTS_ID)
		return
	_brawl_ready = now + BRAWL_GAP
	_melee_wound = false
	var from := global_position + Vector3.UP * 1.15
	var dir := foe.global_position + Vector3.UP * 0.9 - from
	dir = dir.normalized() if dir.length_squared() > 0.0001 else -global_basis.z
	var contact := Damage.melee_contact(foe, from, foe.global_position + Vector3.UP * 0.9)
	Damage.arm_melee(foe, contact, contact - from)
	foe.apply_hit(BRAWL_DAMAGE, from, BRAWL_KNOCK, dir, &"citizen")
	Damage.disarm_melee()
	_rpc_brawl_swing.rpc()


func _end_brawl() -> void:
	_brawl_peer = 0
	_brawl_left = 0.0
	nav.clear()
	_enter_idle()
	if not pinned:
		ped_resume_walk()


@rpc("authority", "call_local", "unreliable")
func _rpc_brawl_swing() -> void:
	_play_melee_clip(CharacterVisual.FISTS_ID, true)
	Sfx.play_at(&"melee_whoosh", self, -12.0, randf_range(0.92, 1.08))
	Sfx.play_at(&"melee_hit", self, -8.0, randf_range(0.9, 1.1))


## Server, every tick a melee blow of [param item_id] is [param due] seconds
## off (a brawl punch, a [HostileNpc] stab): once it is no further off than
## the clip's lead to its hit frame ([method CharacterVisual.melee_hit_seconds],
## within half a tick), every peer starts the clip, that far in already when
## the tick came late, so the fist or blade lands on the tick the damage does.
## Damage timing is untouched; once per blow (the blow clears
## [member _melee_wound]).
func _wind_up_melee(due: float, item_id: StringName) -> void:
	if _melee_wound:
		return
	var lead := CharacterVisual.melee_hit_seconds(item_id)
	if lead <= 0.0 or due > lead + get_physics_process_delta_time() * 0.5:
		return
	_melee_wound = true
	_rpc_melee_windup.rpc(item_id, maxf(lead - due, 0.0))


## Every peer: the wind-up of the next blow, the clip from its first frame
## (or [param into] seconds in).
@rpc("authority", "call_local", "unreliable")
func _rpc_melee_windup(item_id: StringName, into: float = 0.0) -> void:
	_play_melee_clip(item_id, false, into)


## The punch or stab of [param item_id] on this NPC's body (both arms and the
## head, [method CharacterVisual.play_melee_attack]; legs keep walking), from
## [param into] seconds in. At the blow ([param at_hit]) a clip already running
## from its wind-up is left alone; a blow without one (the first swing, a lost
## wind-up packet) starts on the clip's hit frame instead. Bats and batons
## play nothing.
func _play_melee_clip(item_id: StringName, at_hit: bool, into: float = 0.0) -> void:
	if character == null or is_dead() or _ragdolling:
		return
	if at_hit:
		if character.is_melee_attacking():
			return
		into = CharacterVisual.melee_hit_seconds(item_id)
	character.play_melee_attack(item_id, into)


## A planted member who ran or fought walks back to their spot on the ring.
func _off_stand() -> bool:
	if _post_return:
		return true
	if not pinned or stand_pose < 0 or not has_meta(&"stand_yaw"):
		return false
	return _flat_distance(global_position, home_position) > 0.9


func _walk_back_to_stand(delta: float) -> void:
	if _post_return:
		_walk_to_post(delta)
		return
	nav.chase(home_position, delta, walk_speed)


## Shop staff ([VendorGuard]) walking back after a flee: the planned walk
## (shut doors opened on the way, [method opens_doors]) to the last metre,
## then straight onto the spot.
func _walk_to_post(delta: float) -> void:
	nav.tick_door_behind(delta)
	var to_post := home_position - global_position
	var rise := to_post.y
	to_post.y = 0.0
	var speed := maxf(walk_speed, POST_WALK_SPEED)
	var gap := to_post.length()
	if gap > 0.9 or absf(rise) > 1.2 or (gap > POST_SNAP and not nav.line_clear(global_position, home_position)):
		nav.chase(home_position, delta, speed)
		return
	if gap <= POST_SNAP:
		_post_return = false
		nav.clear()
		velocity.x = 0.0
		velocity.z = 0.0
		ped_stand(delta)
		return
	nav.glide_to(home_position, delta, speed)


func _face_stand_yaw(delta: float) -> void:
	var want := post_yaw
	if stand_pose >= 0 and has_meta(&"stand_yaw"):
		want = float(get_meta(&"stand_yaw"))
	if want == INF or absf(angle_difference(world_yaw(), want)) < 0.002:
		return
	set_world_yaw(lerp_angle(world_yaw(), want, 1.0 - exp(-4.0 * delta)))


## Override to change loot / death behaviour.
func _on_died() -> void:
	_die()


## A talk or pocket-search whose player left, died, or walked off would keep
## this body "busy" forever: frozen in place, never recycled by the director,
## and holding a population slot.
func _release_stale_claims() -> void:
	if _talking_to != 0:
		var talker := NetUtil.player_for_peer(_talking_to)
		if talker == null or talker.is_dead() \
				or talker.global_position.distance_to(global_position) > TALK_LEASH:
			var peer := _talking_to
			_close_talk()
			_quest_talk_by_peer.erase(peer)
			_enter_idle()
	if _looting_peer != 0 and not is_dead():
		var looter := NetUtil.player_for_peer(_looting_peer)
		if looter == null or looter.is_dead() \
				or looter.global_position.distance_to(global_position) > LOOT_REACH + 3.0:
			_server_loot_closed(_looting_peer)
			if _looting_peer != 0 and not _rob_open:
				_looting_peer = 0


func _close_talk() -> void:
	var peer := _talking_to
	if peer != 0:
		_rob_odds.erase(peer)
	_talking_to = 0
	if peer == 1 or (multiplayer.multiplayer_peer != null and peer == multiplayer.get_unique_id()):
		UIManager.close(&"dialogue")
	elif peer > 1 and NetUtil.can_see(self, peer):
		_rpc_close_talk.rpc_id(peer)


@rpc("authority", "call_remote", "reliable")
func _rpc_close_talk() -> void:
	UIManager.close(&"dialogue")


## Seconds from a death to the pool under the body ([method _bleed_pool]).
const BLEED_POOL_DELAY := 1.4


func _die() -> void:
	if ped_event != null:
		ped_leave_event()
	if ped_group != null:
		ped_group.drop(self)
		ped_group = null
	_ensure_pockets()
	Sfx.play_ui(&"destroy", -12.0)
	if net_carried_by != 0:
		var carrier := NetUtil.player_for_peer(net_carried_by)
		if carrier != null and carrier.carry != null:
			carrier.carry.force_drop()
		net_carried_by = 0
	var dir := _last_shot_dir
	if dir.length_squared() < 0.0001:
		dir = global_position - _last_hit_from
	var impulse := CharacterVisual.shot_ragdoll_impulse(dir, _last_knock)
	_ragdoll_left = 9999.0
	_died_msec = Time.get_ticks_msec()
	_rpc_ragdoll_begin.rpc(impulse, _last_hit_from, true, false, Dismember.take(self))
	if is_inside_tree():
		get_tree().create_timer(BLEED_POOL_DELAY, false).timeout.connect(_bleed_pool)


func _bind_loot_inventory() -> void:
	inventory = get_node_or_null("Inventory") as Inventory
	if inventory == null:
		inventory = Inventory.new()
		inventory.name = "Inventory"
		add_child(inventory)
	inventory.shared = true
	inventory.slot_count = LOOT_SLOTS
	inventory._ensure_size(LOOT_SLOTS)


func _set_search_prompt() -> void:
	if interactable == null:
		return
	interactable.enabled = true
	interactable.server_reach_slack = CORPSE_REACH_SLACK
	interactable.display_name = display_name
	interactable.verb = "Search"
	interactable.prompt_provider = func(p: Node) -> String:
		var drag := "  [drag_body] Drag" if can_carry() and CarryController.BODY_DRAG_ENABLED else ""
		var looter := p as Player
		if looter != null and not looter.is_crouched():
			return "Crouch to search %s%s" % [display_name, drag]
		return "Search %s%s" % [display_name, drag]
	interactable.refresh_visuals()


func _ensure_pockets() -> void:
	if _pockets_ready or not NetUtil.is_server(self):
		return
	_fill_pockets()
	_pockets_ready = true


func can_be_robbed() -> bool:
	return not is_protected_npc() and not is_dead() and not _ragdolling \
			and _calling_peer == 0


func _fill_pockets() -> void:
	if not NetUtil.is_server(self) or inventory == null:
		return
	inventory.clear()
	var cop := archetype == &"base_cop"
	var cash := randi_range(8, 36) if cop else randi_range(3, 22)
	if cash > 0 and ItemDB.has_item(GameState.CASH_ID):
		inventory.add(GameState.CASH_ID, cash)
	# The cop's own gun goes in before the random loot: cash plus five loot
	# rolls fill all LOOT_SLOTS, which left no room for it (0.35% of pistol cops).
	if cop:
		var carried := &""
		if bool(get("net_shotgun")):
			carried = &"shotgun"
		elif not bool(get("net_melee")):
			carried = &"pistol"
		if carried != &"" and ItemDB.has_item(carried) and inventory.count_of(carried) < 1:
			inventory.add(carried, 1)
	var table: Array = COP_LOOT if cop else CITIZEN_LOOT
	for entry: Dictionary in table:
		if randf() > float(entry.get("chance", 0.0)):
			continue
		var id := StringName(entry.get("id", &""))
		if not ItemDB.has_item(id):
			continue
		var low := int(entry.get("min", 1))
		var high := int(entry.get("max", low))
		inventory.add(id, randi_range(low, maxi(low, high)))
	if cop and bool(get("net_melee")) and ItemDB.has_item(&"police_baton"):
		if randf() < 0.55:
			inventory.add(&"police_baton", 1)
	if archetype == &"homeless" and ItemDB.has_item(&"pack_of_cigarettes") and randf() < 0.4:
		inventory.add(&"pack_of_cigarettes", 1)
	if archetype == &"mafia":
		if bool(get("net_melee")) and ItemDB.has_item(&"knife") and randf() < 0.6:
			inventory.add(&"knife", 1)
		elif ItemDB.has_item(&"pistol_ammo") and randf() < 0.5:
			inventory.add(&"pistol_ammo", randi_range(2, 5))
	if inventory.total_used_slots() == 0:
		inventory.add(&"stale_bread", 1)
	storage_label = "%s's pockets" % display_name


func _can_loot(player: Player) -> bool:
	if player == null or inventory == null or _body_clearing:
		return false
	if is_dead():
		return true
	return _rob_open and _looting_peer == player.peer_id


## A corpse is measured from the ragdoll as well as the root: the body flops
## away from where it died, and each peer simulates its own flop.
func _in_loot_reach(player: Player) -> bool:
	var reach := LOOT_REACH
	var dist := player.global_position.distance_to(global_position)
	if is_dead() or _ragdolling:
		reach += CORPSE_REACH_SLACK
		if character != null:
			dist = minf(dist, player.global_position.distance_to(character.hips_world_position()))
	return dist <= reach


func _open_loot_for(player: Player) -> void:
	if player == null or not is_dead():
		return
	_looting_peer = player.peer_id
	if NetUtil.is_server(self) and not _searched_by.has(player.peer_id) and Achievements != null:
		_searched_by[player.peer_id] = true
		Achievements.server_count(player.peer_id, Achievements.STAT_BODIES_SEARCHED)
	if player.is_local:
		_open_loot_ui()
	else:
		_rpc_open_loot.rpc_id(player.peer_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_open_loot() -> void:
	_open_loot_ui()


func _open_loot_ui() -> void:
	InventoryWindow.open_loot(self)


func request_exchange(from_container: bool, from_index: int, to_container: bool,
		to_index: int) -> void:
	if NetUtil.is_server(self):
		_server_loot_exchange(_local_peer(), from_container, from_index,
			to_container, to_index)
	else:
		_rpc_loot_exchange.rpc_id(1, from_container, from_index, to_container, to_index)


func request_move(from_container: bool, index: int) -> void:
	if NetUtil.is_server(self):
		_server_loot_move(_local_peer(), from_container, index)
	else:
		_rpc_loot_move.rpc_id(1, from_container, index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_loot_exchange(from_container: bool, from_index: int, to_container: bool,
		to_index: int) -> void:
	if NetUtil.is_server(self):
		_server_loot_exchange(multiplayer.get_remote_sender_id(), from_container,
			from_index, to_container, to_index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_loot_move(from_container: bool, index: int) -> void:
	if NetUtil.is_server(self):
		_server_loot_move(multiplayer.get_remote_sender_id(), from_container, index)


## Server: [param peer] may split a stack in these pockets (MMB,
## [method Inventory.request_split]): the same rule as taking one.
func allows_split(peer: int) -> bool:
	var player := NetUtil.player_for_peer(peer)
	return _can_loot(player) and _in_loot_reach(player)


func _server_loot_exchange(peer: int, from_container: bool, from_index: int,
		to_container: bool, to_index: int) -> void:
	var player := NetUtil.player_for_peer(peer)
	if not _can_loot(player) or not _in_loot_reach(player):
		return
	var src := inventory if from_container else player.inventory
	var dst := inventory if to_container else player.inventory
	# Across the two panes the bag's slot (either end) lands in the pockets.
	var mine := to_index if from_container else from_index
	if from_container != to_container and not player.inventory.is_slot_empty(mine):
		_pockets_stashed = true
	if from_container != to_container:
		Inventory.drop_across(src, from_index, dst, to_index, from_container)
	else:
		Inventory.exchange_slots(src, from_index, dst, to_index)
	_maybe_flee_after_rob(peer)


func _server_loot_move(peer: int, from_container: bool, index: int) -> void:
	var player := NetUtil.player_for_peer(peer)
	if not _can_loot(player) or not _in_loot_reach(player):
		return
	var src := inventory if from_container else player.inventory
	var dst := player.inventory if from_container else inventory
	if src.is_slot_empty(index):
		return
	if Inventory.quick_move(src, index, dst, from_container) == 0:
		_tell_shop(peer, "No space left.")
		return
	if not from_container:
		_pockets_stashed = true
	_maybe_flee_after_rob(peer)


func request_loot_closed() -> void:
	if NetUtil.is_server(self):
		_server_loot_closed(_local_peer())
	else:
		_rpc_loot_closed.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_loot_closed() -> void:
	if NetUtil.is_server(self):
		_server_loot_closed(multiplayer.get_remote_sender_id())


func _server_loot_closed(peer: int) -> void:
	if is_dead():
		if _looting_peer == peer:
			_looting_peer = 0
		return
	if _rob_open:
		_begin_rob_flee(peer)


func _maybe_flee_after_rob(peer: int) -> void:
	if not _rob_open or is_dead() or inventory == null:
		return
	if inventory.total_used_slots() == 0:
		_begin_rob_flee(peer)


func _begin_rob_flee(peer: int) -> void:
	if not _rob_open or is_dead() or _ragdolling:
		_rob_open = false
		if _looting_peer == peer or _looting_peer == 0:
			_looting_peer = 0
		return
	_rob_open = false
	_looting_peer = 0
	var player := NetUtil.player_for_peer(peer)
	var from := player.global_position if player != null else global_position
	if ped_event != null:
		ped_leave_event()
	if character != null:
		character.stop_talk()
	_refresh_panic(from, &"melee")
	_state = STATE_PANIC
	_panic_left = maxf(_panic_left, 8.5)
	_retarget_flee()


# --------------------------------------------------------------------------
# Hands up (gun drawn at a shopkeeper)
# --------------------------------------------------------------------------

## Vendors behind a counter: the Turf shopkeepers and every *_vendor archetype.
func is_shopkeeper() -> bool:
	return String(archetype).ends_with("_vendor") or (Turf != null and Turf.shop_for_vendor(self) != &"")


func _holds_gun(player: Player) -> bool:
	if player == null or player.is_dead():
		return false
	var item := player.drawn_weapon()
	return item != null and item.is_gun()


func is_hands_up() -> bool:
	return _hands_up


## Host: raise or lower the hands on every peer. Lowering hands back to
## locomotion (any [method CharacterVisual.set_locomotion] call ends the loop).
func _set_hands_up(on: bool) -> void:
	if on == _hands_up or (on and (is_dead() or _ragdolling)):
		return
	_hands_up = on
	if not on and character != null:
		character.set_locomotion(0.0)
	if NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_rpc_hands_up.rpc(on)


@rpc("authority", "call_remote", "reliable")
func _rpc_hands_up(on: bool) -> void:
	_hands_up = on
	if not on and character != null:
		character.set_locomotion(0.0)


# --------------------------------------------------------------------------
# Shop staff posts (VendorGuard)
# --------------------------------------------------------------------------

## Shop staff the [VendorGuard] keeps at a post when they are map-placed and
## pinned: shopkeepers ([method is_shopkeeper]) and archetype rows with
## `keeps_post` (scrapper, Gardener, Lenny, casino staff).
func keeps_post() -> bool:
	return is_shopkeeper() or bool(DialogueBank.archetype(archetype).get("keeps_post", false))


## Archetype row `respawn_seconds` (the Gardener): the [VendorGuard] stands
## this one back up at its post that long after a kill, body cleared or not
## and seen or not. 0: the usual [constant VendorGuard.DEAD_SECONDS], unseen.
func post_respawn_seconds() -> float:
	return maxf(0.0, float(DialogueBank.archetype(archetype).get("respawn_seconds", 0.0)))


## A cleared corpse kept hidden at its post ([method _server_vacate]).
func is_vacant() -> bool:
	return _vacant


func is_returning_to_post() -> bool:
	return _post_return


## Server: walk to [param at] and stand there (the planned walk a vendor
## takes back to his post: shut doors on the way are opened). A scripted
## encounter's bodies are moved with this.
func server_walk_to(at: Vector3) -> void:
	home_position = at
	server_walk_to_post()


## Server: calm and off the post: walk back to [member home_position].
func server_walk_to_post() -> void:
	if not NetUtil.is_server(self) or is_dead() or _ragdolling:
		return
	_post_return = true
	nav.clear()
	_wake()


## Server, at the end of the body clear of a guarded corpse: instead of
## being freed it goes out of sight at its post (every peer that holds it,
## [method _rpc_vacate]; the rest get `vacant` with the placed-body state).
## Still dead, so the shop reads a dead keeper until it is restored.
func _server_vacate() -> void:
	_body_left = -1.0
	_ragdoll_left = 9999.0
	_looting_peer = 0
	_pockets_stashed = false
	if inventory != null:
		inventory.clear()
	var post := VendorGuard.post_of(self)
	var at: Vector3 = post.get("at", home_position)
	velocity = Vector3.ZERO
	global_position = at
	net_position = at
	reset_physics_interpolation()
	_rpc_vacate.rpc(true)


## Every peer holding the body: hide a vacated corpse (ragdoll stopped, rig
## not processing, no collision or prompt) or nothing for [param on] false
## (a restore shows it, [method _rpc_post_restore]).
@rpc("authority", "call_local", "reliable")
func _rpc_vacate(on: bool) -> void:
	_vacant = on
	if not on:
		return
	if character != null and _ragdolling:
		character.stop_ragdoll()
	_ragdolling = false
	visible = false
	if visual != null:
		visual.process_mode = Node.PROCESS_MODE_DISABLED
	if collider != null:
		collider.disabled = true
	if interactable != null:
		interactable.enabled = false
	_hide_head_meters()


## Server: stand this body back up at its post, fresh: full health, no
## fade, empty pockets (rolled again when needed), no flee, call, talk, rob
## or hands up, facing [param yaw]. The same node, so its shop, shelves,
## stock and dialogue links hold. Peers that do not hold it get it with the
## placed-body state ([method NetInterest._unpark]).
func server_restore_post(at: Vector3, yaw: float) -> void:
	if not NetUtil.is_server(self):
		return
	if _talking_to != 0:
		_close_talk()
	if net_carried_by != 0:
		var carrier := NetUtil.player_for_peer(net_carried_by)
		if carrier != null and carrier.carry != null:
			carrier.carry.force_drop()
		net_carried_by = 0
	health = max_health
	_body_left = -1.0
	_body_clear_cap = BODY_CLEAR_SECONDS
	_panic_left = 0.0
	nav.flee_dest = Vector3.ZERO
	_calling_peer = 0
	_call_progress = 0.0
	net_call = 0.0
	_brawl_peer = 0
	_brawl_left = 0.0
	_melee_wound = false
	_rob_open = false
	_looting_peer = 0
	_rob_odds.clear()
	_searched_by.clear()
	_pockets_ready = false
	_pockets_stashed = false
	if inventory != null:
		inventory.clear()
	_returning = false
	_post_return = false
	last_hit_peer = 0
	nav.clear()
	_clear_suspicion()
	_rpc_post_restore.rpc(at, yaw)


## Every peer holding the body: shown again, standing at [param at] facing
## [param yaw], with the corpse fade and the dead prompt undone.
@rpc("authority", "call_local", "reliable")
func _rpc_post_restore(at: Vector3, yaw: float) -> void:
	_vacant = false
	health = max_health
	if character != null and _ragdolling:
		character.stop_ragdoll()
	# The same node stands back up whole.
	limb_mask = 0
	if character != null:
		character.restore_limbs()
	_ragdolling = false
	_ragdoll_left = 0.0
	_body_clearing = false
	_set_body_fade(0.0, find_children("*", "GeometryInstance3D", true, false))
	if not NetInterest.is_parked(self):
		visible = true
	if visual != null:
		visual.process_mode = Node.PROCESS_MODE_INHERIT
	velocity = Vector3.ZERO
	global_position = at
	set_world_yaw(yaw)
	stand_upright()
	net_position = at
	net_yaw = yaw
	reset_physics_interpolation()
	if collider != null:
		collider.disabled = false
	_hands_up = false
	_hide_head_meters()
	if _health_bar != null:
		_health_bar.visible = false
		_health_bar.set_process(false)
	if interactable != null:
		interactable.position = Vector3.ZERO
		interactable.server_reach_slack = 0.0
		_refresh_living_interactable()
	if character != null:
		character.set_locomotion(0.0)
	_enter_idle()
	_wake()
	_apply_cull()


# --------------------------------------------------------------------------
# Floor guard (host)
# --------------------------------------------------------------------------

## A hunt that keeps this body's sleeping interior awake ([method _guard_floor]).
func _floor_hunting() -> bool:
	return false


## Server, every tick before the AI. True: hold still this tick.
## - A sleeping [BuildingInterior] (no player within its activation
##   distance) has its storey floors out of the physics space. A body in one
##   holds still, like flat residents, and is settled onto the floor a couple
##   of ticks after it wakes. One that is hunting keeps it awake instead
##   ([method BuildingInterior.hold_awake], let go once the hunt ends or it
##   leaves), so the chase rules still run. Looked at every tick (one bool),
##   so the floor never goes from under a body for a tick. (Mission, heist
##   and hangout crews spawned upstairs fell through to the ground storey or
##   under the map before anyone came close.)
## - Every [constant GROUND_CHECK]: falling [constant LOST_DROP] below the last
##   floor it stood on, or wedged with gravity piling up, it is put back on
##   solid ground near where it stood, spawned or posts ([method _recover_ground]).
func _guard_floor(delta: float) -> bool:
	if _ragdolling or is_dead() or net_carried_by != 0:
		# It gets up wherever it lands: measured again from there.
		floor_held = false
		_ground_ref = Vector3.INF
		_ground_last = Vector3.INF
		if is_dead():
			_let_go_awake()
		return false
	if _ground_home_at == Vector3.INF:
		_find_home()
	var home := _ground_home if _ground_home != null and is_instance_valid(_ground_home) else null
	if home != null and not home.is_interior_active():
		if _floor_hunting():
			_keep_awake(home)
		else:
			floor_held = true
	if floor_held:
		velocity = Vector3.ZERO
		if home != null and not home.is_interior_active():
			return true
		floor_held = false
		_floor_settle = SETTLE_TICKS
		return true
	if _floor_settle > 0:
		_floor_settle -= 1
		if _floor_settle == 0:
			_settle_on_floor()
		return true
	_ground_left -= delta
	if _ground_left > 0.0:
		return false
	_ground_left = GROUND_CHECK
	if global_position.distance_squared_to(_ground_home_at) > 0.5:
		_find_home()
	if _awake_hold != null and (not _floor_hunting() or _awake_hold != _ground_home):
		_let_go_awake()
	_check_lost()
	return false


## Server: a tick the floor guard holds. The AI is skipped, but the body still
## hides past the view range, stops animating off screen and dozes past
## [constant FREEZE_RANGE] like any other, twice a second. (Held bodies never
## reached [method _update_visual]: black market guards, crews in sleeping
## buildings and shop employees stayed shown and animated wherever the
## players were, for as long as their building slept.)
func _tick_held(delta: float) -> void:
	_lod_timer -= delta
	if _lod_timer > 0.0:
		return
	_lod_timer = 0.5
	_update_lod()
	_apply_cull()


## The interior whose hollow this body stands in (or null), looked up again
## once it has moved.
func _find_home() -> void:
	_ground_home_at = global_position
	_ground_home = BuildingInterior.around(global_position + Vector3.UP * 0.5, get_tree())


func _keep_awake(home: BuildingInterior) -> void:
	if _awake_hold == home:
		return
	_let_go_awake()
	_awake_hold = home
	home.hold_awake(true)


func _let_go_awake() -> void:
	if _awake_hold != null and is_instance_valid(_awake_hold):
		_awake_hold.hold_awake(false)
	_awake_hold = null


func _check_lost() -> void:
	var pos := global_position
	if _ground_last != Vector3.INF \
			and Vector2(pos.x - _ground_last.x, pos.z - _ground_last.z).length() > JUMP_RESET:
		_ground_ref = Vector3.INF
	var fell_by := _ground_last.y - pos.y if _ground_last != Vector3.INF else INF
	_ground_last = pos
	if is_on_floor():
		_ground_ref = pos
		_ground_stuck = 0
		return
	if _ground_ref == Vector3.INF:
		_ground_ref = pos
		return
	var lost := (pos.y < _ground_ref.y - LOST_DROP and velocity.y < -LOST_FALL_SPEED) \
		or pos.y < _ground_ref.y - LOST_DEEP
	if not lost and velocity.y < -STUCK_FALL_SPEED and fell_by < 0.1:
		_ground_stuck += 1
		lost = _ground_stuck >= STUCK_CHECKS
	else:
		_ground_stuck = 0
	if lost:
		_recover_ground()


## Host: back onto solid ground: where it last stood (first time only), its
## spawn or post ([member Npc.home_position]), the navmesh by either. A spot
## in a sleeping interior has no floor to find yet: the body goes there and
## holds ([method _guard_floor]).
func _recover_ground() -> void:
	_ground_moves += 1
	var from := global_position
	var picks: Array[Vector3] = []
	if _ground_moves <= 1 and _ground_ref != Vector3.INF:
		picks.append(_ground_ref)
	picks.append(home_position)
	if NpcNav.is_ready():
		picks.append(NpcNav.closest_point(home_position))
		var level := _ground_ref.y if _ground_ref != Vector3.INF else home_position.y
		picks.append(NpcNav.closest_point(Vector3(from.x, level, from.z)))
	# A floor with room to stand: a spot inside a solid (a building box the
	# navmesh runs through) shoves the body straight back through the floor.
	var spot := Vector3.INF
	var space := get_world_3d().direct_space_state
	var floored := Vector3.INF
	for at: Vector3 in picks:
		var on := floor_under(space, at)
		if on == Vector3.INF:
			continue
		if floored == Vector3.INF:
			floored = on
		if stand_clear(space, on):
			spot = on
			break
	if spot == Vector3.INF and floored != Vector3.INF:
		spot = clear_floor_near(space, floored)
		if spot == Vector3.INF:
			spot = floored
	if spot == Vector3.INF:
		spot = picks[0]
	ground_recoveries += 1
	if _ground_moves == 1:
		push_warning("%s fell through the floor at %s; put back at %s" % [name, from, spot])
	velocity = Vector3.ZERO
	global_position = spot
	net_position = spot
	reset_physics_interpolation()
	_ground_ref = spot
	_ground_last = spot
	_ground_stuck = 0
	_ground_home_at = Vector3.INF


## After a sleeping interior woke: the body stood on the navmesh spot (or a
## floor gone at the time); onto the real floor now, if it is close.
func _settle_on_floor() -> void:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * FLOOR_RAY_UP,
		global_position + Vector3.DOWN * 0.6, FLOOR_MASK)
	var hit := space.intersect_ray(q)
	if not hit.is_empty() and (hit["normal"] as Vector3).y >= 0.7:
		global_position = (hit["position"] as Vector3) + Vector3.UP * 0.03
		net_position = global_position
		reset_physics_interpolation()
	_ground_ref = Vector3.INF
	_ground_last = Vector3.INF


## Host: the floor straight under [param at] (World or built floors, facing
## up) from [constant FLOOR_RAY_UP] above to [constant FLOOR_RAY_DOWN] below,
## feet a hair over it; Vector3.INF when there is none.
static func floor_under(space: PhysicsDirectSpaceState3D, at: Vector3) -> Vector3:
	if space == null:
		return Vector3.INF
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * FLOOR_RAY_UP,
		at + Vector3.DOWN * FLOOR_RAY_DOWN, FLOOR_MASK)
	var hit := space.intersect_ray(q)
	if hit.is_empty() or (hit["normal"] as Vector3).y < 0.7:
		return Vector3.INF
	return (hit["position"] as Vector3) + Vector3.UP * 0.03


## Host ([method WorldRuntime.spawn_npc], every crew spawn): where a body
## asked for at [param at] stands. A spot up to [constant SPAWN_HOVER] over
## the floor under it stays (navmesh points sit a little over the floor; the
## body drops onto it, and the turf spot checks were made there); one a few
## cm into the floor or a step is lifted onto it, one higher up dropped
## onto it. With no floor there (a hole, a ledge, a marker past the walkway),
## on the floor at the nearest navmesh point within reach. In a sleeping
## interior the floor is not in the physics space yet: the spot stays and the
## body holds until it wakes ([method _guard_floor]).
static func spawn_floor(at: Vector3, world: Node3D) -> Vector3:
	if not floor_guard or world == null or not world.is_inside_tree():
		return at
	var home := BuildingInterior.around(at + Vector3.UP * 0.5, world.get_tree())
	if home != null and not home.is_interior_active():
		return at
	var space := world.get_world_3d().direct_space_state
	var on := floor_under(space, at)
	if on != Vector3.INF:
		var stand := at if on.y <= at.y and at.y - on.y <= SPAWN_HOVER else on
		if stand_clear(space, on):
			return stand
		# Floor, but no room over it (inside a wall, a box, a parked car):
		# the nearest spot beside it that has both.
		var beside := clear_floor_near(space, on)
		if beside != Vector3.INF:
			return beside
	if NpcNav.is_ready():
		var near := NpcNav.closest_point(at)
		if absf(near.y - at.y) <= 2.0 and Vector2(near.x - at.x, near.z - at.z).length() <= 6.0:
			var floor := floor_under(space, near)
			if floor != Vector3.INF and stand_clear(space, floor):
				return floor
			if on == Vector3.INF and floor != Vector3.INF:
				on = floor
	return on if on != Vector3.INF else at


## Host: room for a standing body over [param feet] (a floor spot): no World
## or built-prop solid (walls, building boxes, furniture, parked cars) in a
## capsule from [constant STAND_LIFT] over the feet to head height. Loose
## physics props do not count (a body shoves them aside).
static func stand_clear(space: PhysicsDirectSpaceState3D, feet: Vector3) -> bool:
	if space == null:
		return true
	if _stand_probe == null:
		var capsule := CapsuleShape3D.new()
		capsule.radius = STAND_RADIUS
		capsule.height = STAND_HEIGHT - STAND_LIFT
		_stand_probe = PhysicsShapeQueryParameters3D.new()
		_stand_probe.shape = capsule
		_stand_probe.collision_mask = STAND_MASK
	_stand_probe.transform = Transform3D(Basis.IDENTITY,
		feet + Vector3.UP * (STAND_LIFT + (STAND_HEIGHT - STAND_LIFT) * 0.5))
	for hit: Dictionary in space.intersect_shape(_stand_probe, 8):
		var body: Variant = hit.get("collider")
		if body is VehicleBody3D or not (body is RigidBody3D):
			return false
	return true


## Host: the nearest floor spot round [param feet] (rings out to
## [constant STAND_SEARCH]) on about the same level with room to stand
## ([method stand_clear]), else Vector3.INF.
static func clear_floor_near(space: PhysicsDirectSpaceState3D, feet: Vector3) -> Vector3:
	if space == null:
		return Vector3.INF
	for ring: float in STAND_RINGS:
		for i in 8:
			var angle := TAU * float(i) / 8.0
			var at := feet + Vector3(cos(angle), 0.0, sin(angle)) * ring
			var on := floor_under(space, at)
			if on != Vector3.INF and absf(on.y - feet.y) <= FLOOR_RAY_UP and stand_clear(space, on):
				return on
	return Vector3.INF
