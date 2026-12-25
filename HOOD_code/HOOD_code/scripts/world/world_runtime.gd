@tool
class_name WorldRuntime
extends Node3D

## Root of the playable world. Owns the three MultiplayerSpawners and exposes a
## small static API so any system can create replicated things without knowing
## the scene tree layout.
##
## Every spawn goes through a spawn function that both the server and the
## clients run with identical data, which keeps node names - and therefore RPC
## paths - in sync.

static var current: WorldRuntime
## func(world: WorldRuntime), each run on every peer once a play session's
## world is up ([method _announce_ready]): mods build their additions there
## (`hood.world.on_ready`).
static var ready_hooks: Array[Callable] = []

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

## Seconds after the session goes live before the NPC navmesh bake starts.
const NAV_BAKE_DELAY := 2.0
## Toast for a grant the player can't refuse (a reward, gear handed over, a
## craft) that did not fit in the bag and landed at their feet instead
## ([method give_or_drop]).
const BAG_FULL_DROP_TEXT := "No room in your bag. Dropped at your feet."
## Toast when a move that needs a new pickup (a drop, a put into storage, a
## printer off its rack) is refused because the prop spawner is at its
## [member MultiplayerSpawner.spawn_limit] ([method has_spawn_room]): nothing
## moves, nothing is lost.
const SPAWN_FULL_TEXT := "Too much stuff lying around."
## Placed props that ride on another placed prop (a sprinkler frame on a grow light,
## [member ItemData.rim_of]): in this group with `ride_host() -> Node3D`.
## They move with their host ([method riders_of]).
const RIDES_GROUP := &"rides_placed"
const PREWARM_SCENES: Array[String] = [
	"res://scenes/npc/police_npc.tscn",
	"res://scenes/npc/gang_npc.tscn",
	"res://scenes/npc/gang_contact_npc.tscn",
]

@export_group("Scenes")
@export var player_scene: PackedScene
@export var npc_scene: PackedScene
@export var pickup_scene: PackedScene
@export var placed_prop_scene: PackedScene

@export_group("World")
@export var day_light_curve: Gradient
@export var scatter_loot_on_start: bool = true
@export var scatter_count: int = 14
## Bake a runtime navmesh from World-layer colliders for off-sidewalk NPC
## pathing (see [NpcNav]). Off means NPCs keep the ray-probe steering only.
@export var bake_npc_navmesh: bool = true
## Garage scenes carry their real-estate listing's id on their doors, so every
## other copy of the scene stays shut like that listing (and opens with it).
## On: a door outside the listing's own building drops the id and is an
## ownerless door ([method SwingDoor._release_copied_listing]). Off (the
## default map) keeps the old rule.
@export var listing_doors_strict: bool = false
## Thread-load NPC / traffic scenes and skins at session start so the
## directors never hit the disk mid-drive.
@export var prewarm_streaming_assets: bool = true

@export_group("Overcast Sky")
## Overall cloud punch. Raise this if the sky looks like a flat gray wall.
@export_range(0.0, 8.0, 0.05) var sky_brightness: float = 2.4:
	set(value):
		sky_brightness = value
		_preview_sky()
## How much the clouds eat light. Lower = brighter gaps. Higher = heavier overcast.
@export_range(0.2, 12.0, 0.1) var cloud_density: float = 2.2:
	set(value):
		cloud_density = value
		_preview_sky()
## Parallax thickness. Higher makes the layer feel deeper when you look around.
@export_range(0.0, 8.0, 0.1) var cloud_depth: float = 2.8:
	set(value):
		cloud_depth = value
		_preview_sky()
## Cloud contrast. Higher = chunkier, more broken-up shapes.
@export_range(0.4, 6.0, 0.1) var cloud_heaviness: float = 1.4:
	set(value):
		cloud_heaviness = value
		_preview_sky()
## Cloud size. Lower = bigger, closer-looking clouds.
@export_range(0.15, 3.0, 0.05) var cloud_scale: float = 0.55:
	set(value):
		cloud_scale = value
		_preview_sky()
@export var wind_speed: Vector2 = Vector2(0.35, 0.12):
	set(value):
		wind_speed = value
		_preview_sky()
@export var day_cloud_color: Color = Color(0.45, 0.55, 0.66):
	set(value):
		day_cloud_color = value
		_preview_sky()
@export var night_cloud_color: Color = Color(0.05, 0.06, 0.09):
	set(value):
		night_cloud_color = value
		_preview_sky()
## WorldEnvironment sky multiplier. Raise if fog still eats the clouds.
@export_range(0.2, 6.0, 0.05) var sky_energy: float = 2.2:
	set(value):
		sky_energy = value
		_preview_sky()
## 0 = sky stays crisp through fog. 1 = fog paints over the whole sky.
@export_range(0.0, 1.0, 0.01) var fog_over_sky: float = 0.12:
	set(value):
		fog_over_sky = value
		_preview_sky()
@export var ground_color: Color = Color(0.2, 0.169, 0.133):
	set(value):
		ground_color = value
		_preview_sky()

@onready var players_root: Node3D = $Entities/Players
@onready var props_root: Node3D = $Entities/Props
@onready var local_fx: Node3D = $LocalFx
@onready var player_spawner: MultiplayerSpawner = $PlayerSpawner
@onready var npc_spawner: MultiplayerSpawner = $NpcSpawner
@onready var prop_spawner: MultiplayerSpawner = $PropSpawner
@onready var director: NpcDirector = $NpcDirector
@onready var sun: DirectionalLight3D = $Sun
@onready var world_environment: WorldEnvironment = $WorldEnvironment

var _next_id: int = 1
## Seconds between sky shader updates ([method _process]) and the countdown.
const SKY_STEP := 0.1
var _sky_left := 0.0
## NPC spawns refused because the spawner was full ([method _npc_spawner_full]).
var npc_spawns_skipped := 0
var _spawn_points: Array[Node3D] = []
## peer id → spawn slot index (0-based into [member _spawn_points]).
var _spawn_slots: Dictionary = {}
var _sky_material: ShaderMaterial
var _session_live := false
var npc_nav: NpcNav
## Keeps prewarmed scenes referenced so ResourceLoader's cache holds them.
var _warm_assets: Array[Resource] = []
## Editor-authored `placed_prop` paths the player destroyed. Spawned
## replacements live under [member props_root] and save separately.
var _removed_scene_props: Dictionary = {}
## Placed props moved in build mode ([method move_placed]): world-relative path
## -> Transform3D. Every peer keeps it, so a spawn landing after the move (a
## late joiner's spawn packet still holds the old pose) stands where it was moved.
var _moved_placed: Dictionary = {}
## Server: map-authored props moved this save, path -> their authored transform
## (a new game puts them back; the save keeps where they stand now).
var _moved_scene_origin: Dictionary = {}
## Spawn id -> NPC, so a second spawn packet cannot leave a twin on clients.
var _npc_spawn_cache: Dictionary = {}
## peer_id -> { "model": String, "look": String }. Lives on WorldRuntime so a
## confirm can land before the remote player node exists on every peer.
var _look_cache: Dictionary = {}
## Peer -> the creator's starter pieces (comma-separated ids) to wear once its
## body spawns ([method submit_character_look]).
var _starter_outfits: Dictionary = {}
## This machine still has to confirm a look before the host will spawn us.
var _need_local_character := false
## Server: peers the creator was asked of and who have not answered yet.
var _look_asked: Dictionary = {}
var _last_blast_at := Vector3.ZERO
var _last_blast_msec := 0
## Live thrown grenades by the host's id ([method spawn_grenade]), so the
## host's body bounce reaches each peer's copy ([method grenade_redirect]).
var _grenades: Dictionary = {}
var _grenade_seq := 0
## Server: each client's view distance scale ([method GameConfig.view_scale]),
## so [NetInterest] hands it NPCs out to where that client draws them.
var _view_scales: Dictionary = {}
## Client: the scale last sent to the host.
var _sent_view_scale := -1.0
## [method nodes_named] cache: node name -> Array[Node].
var _named: Dictionary = {}


func _init() -> void:
	if not Engine.is_editor_hint():
		# Physics interpolation is opt in: bodies moved in physics ticks turn it
		# on for themselves (see PhysicsUtil). Off from the start, so nothing in
		# the world (the title shot's camera, the map rig) is ever interpolated
		# while it enters the tree, whatever its parent is.
		physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _enter_tree() -> void:
	if Engine.is_editor_hint():
		return
	current = self
	# And everything outside the world too (UI views, cinematics).
	PhysicsUtil.opt_in_tree(get_tree())
	# Owned flats, plates and wall tints onto the new world (deferred).
	RealEstate.queue_apply()


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	if current == self:
		current = null
	if CircuitNet != null:
		CircuitNet.clear()


func _ready() -> void:
	if Engine.is_editor_hint():
		set_process(false)
		_bind_sky()
		_update_sky(1.0)
		return
	player_spawner.spawn_function = _spawn_player
	npc_spawner.spawn_function = _spawn_npc
	prop_spawner.spawn_function = _spawn_prop
	if OS.is_debug_build():
		for arg: String in OS.get_cmdline_user_args():
			if arg.begins_with("--debug-skip-ready="):
				debug_skip_ready = arg.get_slice("=", 1).to_int()

	# Car dealership salesmen on their markers, on every peer, before the
	# session adopts the map-placed NPCs.
	CarDealerCatalog.place_vendors(self)
	_collect_spawn_points()
	_bind_sky()
	var culler := PropCuller.new()
	culler.name = "PropCuller"
	add_child(culler)
	_apply_shadows()
	GameConfig.shadow_settings_changed.connect(_apply_shadows)

	# Title screen already has this world in the viewport. Stay in menu
	# view until Boot calls [method begin_session] so spawners are not
	# torn down while a client is connecting.
	if not Net.is_online():
		use_menu_camera(true)
		return
	begin_session()


## Turn the title-screen world into the live session. Same instance so
## MultiplayerSpawners stay valid for joining clients.
func begin_session() -> void:
	if Engine.is_editor_hint() or _session_live:
		return
	_session_live = true
	use_menu_camera(false)
	_apply_shadows()
	# Pedestrian density: the host's setting, now that host or client is known.
	if director != null:
		director.apply_density()

	_sync_contact_posts()
	if Net.is_server():
		if not Net.peer_ready.is_connected(_on_peer_ready):
			Net.peer_ready.connect(_on_peer_ready)
		if not Net.peer_left.is_connected(_on_peer_left):
			Net.peer_left.connect(_on_peer_left)
		if not Net.peer_waiting.is_connected(_on_peer_waiting):
			Net.peer_waiting.connect(_on_peer_waiting)
		# Any peer that reported ready before the world finished loading.
		for id: int in Net.peers:
			if Net.peers[id].get("ready", false):
				_on_peer_ready(id)
		if scatter_loot_on_start and not SaveGame.has_world_data():
			call_deferred("_scatter_loot")
		elif SaveGame.has_world_data():
			call_deferred("_restore_saved_world")
		if bake_npc_navmesh:
			call_deferred("_start_npc_navmesh")
		NetInterest.adopt_placed(self)
		# Shop staff posts, filed where they stand now.
		VendorGuard.ensure(self)
	if prewarm_streaming_assets:
		call_deferred("_prewarm_streaming_assets")

	UIManager.set_gameplay_active(true)
	LoadTrace.stage("world session live", "server" if Net.is_server() else "client")
	call_deferred("_announce_ready")


## Shadows setting: the Sun and small clutter casters ([ShadowQuality]).
## Client render only.
func _apply_shadows() -> void:
	ShadowQuality.apply(self)


## Family contacts stand on [ContactPost] markers. Only the host spawns them;
## everyone else gets the replicated body.
func _sync_contact_posts() -> void:
	if not Net.is_server():
		return
	for node: Node in get_tree().get_nodes_in_group(&"contact_post"):
		if node.has_method(&"_sync"):
			node.call(&"_sync")


## Scenes and skins the directors instantiate while the player moves.
## Loading them up front on a thread means the first police sedan or a new
## pedestrian skin near downtown does not stall a frame on disk I/O. Then
## one throwaway rig per skin fills [CharacterVisual]'s retarget cache.
func _prewarm_streaming_assets() -> void:
	var paths := PackedStringArray()
	for scene: String in PREWARM_SCENES:
		paths.append(scene)
	for scene: String in MavsTrafficPath.DEFAULT_SCENES:
		paths.append(scene)
	paths.append(MavsTrafficPath.POLICE_SCENE)
	paths.append("res://assets/Characters/Cop_Base.glb")
	for model: String in CharacterVisual.model_paths():
		paths.append(model)
	var pending := PackedStringArray()
	# Headless (dummy renderer): its mesh and texture RID owners are not
	# thread safe, so a loader thread making meshes while the main thread
	# instances the player handed out the same RID twice ("Initializing
	# already initialized RID", "m is null" at _spawn_player). Load on the
	# main thread there instead, one path per frame.
	var on_main := DisplayServer.get_name() == "headless"
	for path: String in paths:
		if path.is_empty() or ResourceLoader.has_cached(path) or not ResourceLoader.exists(path):
			continue
		if on_main:
			await get_tree().process_frame
			if not is_inside_tree():
				return
			var res := load(path)
			if res != null:
				_warm_assets.append(res)
		elif ResourceLoader.load_threaded_request(path, "", false) == OK:
			pending.append(path)
	while not pending.is_empty():
		await get_tree().process_frame
		if not is_inside_tree():
			return
		var left := PackedStringArray()
		for path: String in pending:
			match ResourceLoader.load_threaded_get_status(path):
				ResourceLoader.THREAD_LOAD_LOADED:
					var res := ResourceLoader.load_threaded_get(path)
					if res != null:
						_warm_assets.append(res)
				ResourceLoader.THREAD_LOAD_IN_PROGRESS:
					left.append(path)
				_:
					pass
		pending = left
	# Shared FX looks built (and their shaders compiled) now: a material made
	# the first time a car scrapes or an NPC lights up cost ~6 ms mid-play.
	await get_tree().process_frame
	if not is_inside_tree():
		return
	Vehicle.warm_spark_looks()
	Cigarette.warm_smoke_looks()
	WaterSprinkler.warm_spray_look()
	Gib.warm()
	BloodBurst.warm()
	BloodDecals.warm()
	ElectricBurst.warm_looks()
	# One skin per frame: each builds its retargeted clips once, after
	# which every walker with that skin skips the ~2 ms of clip work.
	var skins := PackedStringArray(CharacterVisual.model_paths())
	skins.append("res://assets/Characters/Cop_Base.glb")
	skins.append(CharacterLook.MODEL_PATH)
	skins.append(CharacterLook.FEMALE_MODEL_PATH)
	for model: String in skins:
		await get_tree().process_frame
		if not is_inside_tree():
			return
		var probe := CharacterVisual.new()
		probe.visible = false
		probe.set_model_path(model)
		add_child(probe)
		probe.queue_free()
	await get_tree().process_frame
	if not is_inside_tree():
		return
	CharacterVisual.warm_worn_looks()
	# Build ghosts' see-through pipelines, so a build mode click never waits
	# for them ([method BuildController.warm_ghost_looks]).
	await BuildController.warm_ghost_looks(local_fx)


func _announce_ready() -> void:
	LoadTrace.stage("world ready, telling the host" if not NetUtil.is_server(self) else "world ready")
	for hook: Callable in ready_hooks:
		if hook.is_valid():
			hook.call(self)
	Net.notify_world_ready()
	if not NetUtil.is_server(self):
		_send_view_scale()
		if not GameConfig.gameplay_settings_changed.is_connected(_send_view_scale):
			GameConfig.gameplay_settings_changed.connect(_send_view_scale)


## Server: [param peer]'s view distance scale (1.0 until it says).
func view_scale_of(peer: int) -> float:
	return float(_view_scales.get(peer, 1.0))


func _send_view_scale() -> void:
	if NetUtil.is_server(self) or not is_inside_tree() or not Net.is_online():
		return
	var ratio := GameConfig.view_scale()
	if is_equal_approx(ratio, _sent_view_scale):
		return
	_sent_view_scale = ratio
	_rpc_view_scale.rpc_id(NetUtil.SERVER_ID, ratio)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_view_scale(ratio: float) -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer > 1:
		_view_scales[peer] = clampf(ratio, 0.25, 2.0)


## Clients: map-placed NPCs and cars this peer stopped or started holding
## ([method NetInterest.apply_placed]).
@rpc("authority", "call_remote", "reliable")
func _rpc_placed(reset: bool, parks: Array, unparks: Array) -> void:
	NetInterest.apply_placed(self, reset, parks, unparks)


## Only the server moves NPCs, so only the server pays for the navmesh.
## The geometry parse runs on the main thread, so it waits for the spawn
## frames to settle; the bake itself is threaded. Until it lands, NPCs use
## the ray-probe steering they always had.
func _start_npc_navmesh() -> void:
	if npc_nav == null:
		npc_nav = NpcNav.new()
		npc_nav.name = "NpcNav"
		add_child(npc_nav)
	await get_tree().create_timer(NAV_BAKE_DELAY).timeout
	if is_inside_tree() and npc_nav != null and is_instance_valid(npc_nav):
		npc_nav.bake(self, props_root)


func _collect_spawn_points() -> void:
	_spawn_points.clear()
	var holder := get_node_or_null(^"SpawnPoints")
	if holder == null:
		return
	for child: Node in holder.get_children():
		if child is Node3D:
			_spawn_points.append(child)
	_spawn_points.sort_custom(func(a: Node3D, b: Node3D) -> bool:
		return _spawn_slot_of(a) < _spawn_slot_of(b))


static func _spawn_slot_of(node: Node3D) -> int:
	var socket := node as PlayerSpawnSocket
	return socket.slot if socket != null else 99


func spawn_transform_for(index: int) -> Vector3:
	if _spawn_points.is_empty():
		return Vector3(0, 1.2, 0)
	return _spawn_points[index % _spawn_points.size()].global_position


func spawn_yaw_for(index: int) -> float:
	if _spawn_points.is_empty():
		return 0.0
	var node := _spawn_points[index % _spawn_points.size()]
	var socket := node as PlayerSpawnSocket
	return socket.spawn_yaw() if socket != null else 0.0


## Lowest spawn slot not held by another connected peer. Sticks to the peer
## until they leave so respawns land on the same socket.
## Every node called [param node_name] under this world, the one
## [code]find_child[/code] meets first leading, then the rest in tree order.
## Districts can each hold their own `Buildings` / `Vendors` folder, so name
## lookups ([method RealEstate.building_node], [method Turf.vendor_node])
## search all of them. Cached; rebuilt once a cached node leaves the tree.
func nodes_named(node_name: String) -> Array[Node]:
	var cached: Variant = _named.get(node_name)
	if cached is Array and not (cached as Array).is_empty():
		var live := true
		for node: Variant in cached:
			if not is_instance_valid(node) or not (node as Node).is_inside_tree():
				live = false
				break
		if live:
			return cached
	var found: Array[Node] = []
	var first := find_child(node_name, true, false)
	if first != null:
		found.append(first)
	for node: Node in find_children(node_name, "", true, false):
		if node != first:
			found.append(node)
	_named[node_name] = found
	return found


func spawn_slot_for_peer(peer: int) -> int:
	if _spawn_slots.has(peer):
		return int(_spawn_slots[peer])
	var taken := {}
	for key: Variant in _spawn_slots.keys():
		var other := int(key)
		if other != peer and _peer_present(other):
			taken[int(_spawn_slots[key])] = true
		elif other != peer:
			_spawn_slots.erase(key)
	var slot := 0
	var cap := maxi(1, _spawn_points.size())
	while taken.has(slot) and slot < cap - 1:
		slot += 1
	_spawn_slots[peer] = slot
	return slot


func spawn_position_for_peer(peer: int) -> Vector3:
	return spawn_transform_for(spawn_slot_for_peer(peer))


func spawn_yaw_for_peer(peer: int) -> float:
	return spawn_yaw_for(spawn_slot_for_peer(peer))


func _peer_present(peer: int) -> bool:
	if peer == _local_peer_id():
		return true
	if players_root != null and players_root.has_node(str(peer)):
		return true
	if multiplayer.multiplayer_peer == null:
		return false
	return multiplayer.get_peers().has(peer)


func default_spawn_position() -> Vector3:
	return spawn_transform_for(0) + Vector3.UP * 0.3


## Server: where an on-foot I'm Stuck puts [param peer], as `{pos, yaw}`:
## the spawn sockets outside the crib (`SpawnPoints`, the debug "teleport to
## spawn" spot), never the garage spawn inside it, where the crew builds
## (furniture and grow lamps trapped players there). Their own slot's socket
## first; one another player already stands on is skipped for the next free
## one, so a crew never lands stacked. Falls back to
## [method home_spawn_for_peer] on a map without sockets.
func unstuck_spot_for_peer(peer: int) -> Dictionary:
	if _spawn_points.is_empty():
		return home_spawn_for_peer(peer)
	var slot := spawn_slot_for_peer(peer)
	var n := _spawn_points.size()
	for step in n:
		var index := (slot + step) % n
		var at := spawn_transform_for(index)
		if not _player_stands_at(at, peer):
			return {"pos": at, "yaw": spawn_yaw_for(index)}
	return {"pos": spawn_position_for_peer(peer), "yaw": spawn_yaw_for_peer(peer)}


## True when a player other than [param peer] stands within 0.8 m of
## [param at] (flat distance, a storey's height up or down).
func _player_stands_at(at: Vector3, peer: int) -> bool:
	if not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var other := node as Player
		if other == null or other.peer_id == peer:
			continue
		var d := other.global_position - at
		if absf(d.y) < 2.0 and Vector2(d.x, d.z).length() < 0.8:
			return true
	return false


## Where [param peer] comes back after a normal death: the crew's starting
## home, the PlayersGarage (`garage_spawn` sockets, one per spawn slot), as
## `{pos, yaw}`. Falls back to the normal spawn sockets when the map has none.
## Heist / mission rules that send the crew elsewhere call
## [method Player.respawn_at] themselves.
func home_spawn_for_peer(peer: int) -> Dictionary:
	var slot := spawn_slot_for_peer(peer)
	var sockets := QuestSocket.all_of(QuestSocket.GARAGE_SPAWN, get_tree())
	if sockets.is_empty():
		return {"pos": spawn_position_for_peer(peer), "yaw": spawn_yaw_for_peer(peer)}
	var socket := sockets[maxi(slot, 0) % sockets.size()]
	return {"pos": socket.global_position, "yaw": socket.global_rotation.y}


## Server: where [param peer]'s body goes when it is built, as
## `{pos, yaw, why}`: their saved spot in this save (`why` "saved"), else
## the first spawn of [method new_game_spawn_for_peer] ("intro" /
## "beside_host"), else the spawn sockets ("default").
func spawn_pose_for_peer(peer: int) -> Dictionary:
	var pose := SaveGame.player_spawn_pose(SaveGame.account_id_for(peer), peer)
	if not pose.is_empty():
		return {"pos": pose["pos"], "yaw": float(pose.get("yaw", 0.0)), "why": &"saved"}
	var first := new_game_spawn_for_peer(peer)
	if not first.is_empty():
		return first
	return {"pos": spawn_position_for_peer(peer) + Vector3.UP * 0.2, "yaw": spawn_yaw_for_peer(peer),
		"why": &"default"}


## Server: a first spawn with no saved spot. The host of a new household
## ([member SaveGame.intro_seen] still false) stands on the
## [constant QuestSocket.INTRO_SPAWN] kerb, where the opening's taxi drops
## them off. A client joining this save for the first time stands on free
## ground beside the host ([method ground_beside]), facing them; with the
## host not in yet (or [param anchor] given: a wipe moving everyone) beside
## the host's own first spawn. {} = use the spawn sockets.
func new_game_spawn_for_peer(peer: int, anchor := Vector3.INF) -> Dictionary:
	if peer == NetUtil.SERVER_ID:
		if SaveGame.intro_seen:
			return {}
		var socket := QuestSocket.first_of(QuestSocket.INTRO_SPAWN, get_tree())
		if socket == null:
			return {}
		var facing := -socket.global_basis.z
		return {"pos": socket.global_position + Vector3.UP * 0.2, "yaw": atan2(-facing.x, -facing.z),
			"why": &"intro"}
	var at := anchor
	if at == Vector3.INF:
		var host := players_root.get_node_or_null(str(NetUtil.SERVER_ID)) as Player \
			if players_root != null else null
		if host != null and host.is_inside_tree() and not host.is_queued_for_deletion():
			at = host.global_position
	if at == Vector3.INF:
		var host_first := new_game_spawn_for_peer(NetUtil.SERVER_ID)
		at = host_first["pos"] if not host_first.is_empty() else spawn_position_for_peer(NetUtil.SERVER_ID)
	var spot := ground_beside(at, peer)
	if spot == Vector3.INF:
		return {}
	var to_host := at - spot
	return {"pos": spot + Vector3.UP * 0.2, "yaw": atan2(-to_host.x, -to_host.z), "why": &"beside_host"}


## Rings round a body to look for a free spot on ([method ground_beside]).
const BESIDE_RINGS: Array[float] = [1.6, 2.4, 3.4, 4.6]
const BESIDE_STEPS := 8
## A standing body's room: capsule radius and height, and what it may not
## touch (World, Player, NPC, PlacedProp, Vehicle).
const BESIDE_RADIUS := 0.4
const BESIDE_HEIGHT := 1.8
const BESIDE_MASK := 1 | 2 | 4 | 16 | 128
## The spot's floor within this height of the anchor's floor, and on the
## navmesh within this (flat m) once the mesh is up.
const BESIDE_STEP_Y := 1.0
const BESIDE_NAV_SLACK := 0.45


## Server: free floor beside [param anchor] (a standing body's feet) for
## someone to appear on: on the same floor (within [constant BESIDE_STEP_Y]),
## on the navmesh once it is up, room for a body (no wall, car, prop, NPC or
## player in the way) and nothing solid between it and the anchor. Rings out
## from 1.6 m, starting on a side picked by [param salt] so two joiners do
## not ask for the same spot. Vector3.INF when nothing in 4.6 m is free.
func ground_beside(anchor: Vector3, salt: int = 0) -> Vector3:
	if not is_inside_tree():
		return Vector3.INF
	var space := get_world_3d().direct_space_state
	var base := _floor_at(space, anchor + Vector3.UP * 0.6, 2.0)
	if base == Vector3.INF:
		base = anchor
	var start := float(posmod(salt, BESIDE_STEPS)) * TAU / float(BESIDE_STEPS)
	for radius: float in BESIDE_RINGS:
		for i in BESIDE_STEPS:
			var a := start + TAU * float(i) / float(BESIDE_STEPS)
			var spot := _free_ground(space, base, base + Vector3(cos(a), 0.0, sin(a)) * radius)
			if spot != Vector3.INF:
				return spot
	return Vector3.INF


func _floor_at(space: PhysicsDirectSpaceState3D, from: Vector3, depth: float) -> Vector3:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from - Vector3.UP * depth, 1 | 16))
	if hit.is_empty() or (hit["normal"] as Vector3).y < 0.7:
		return Vector3.INF
	return hit["position"]


func _free_ground(space: PhysicsDirectSpaceState3D, base: Vector3, at: Vector3) -> Vector3:
	var floor_at := _floor_at(space, Vector3(at.x, base.y + BESIDE_STEP_Y + 0.2, at.z), BESIDE_STEP_Y * 2.0 + 0.4)
	if floor_at == Vector3.INF or absf(floor_at.y - base.y) > BESIDE_STEP_Y:
		return Vector3.INF
	var capsule := CapsuleShape3D.new()
	capsule.radius = BESIDE_RADIUS
	capsule.height = BESIDE_HEIGHT
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.collision_mask = BESIDE_MASK
	query.transform = Transform3D(Basis.IDENTITY, floor_at + Vector3.UP * (BESIDE_HEIGHT * 0.5 + 0.08))
	if not space.intersect_shape(query, 1).is_empty():
		return Vector3.INF
	var sight := PhysicsRayQueryParameters3D.create(base + Vector3.UP * 1.0, floor_at + Vector3.UP * 1.0, 1 | 16 | 128)
	if not space.intersect_ray(sight).is_empty():
		return Vector3.INF
	if NpcNav.is_ready():
		var on := NpcNav.closest_point(floor_at)
		if Vector2(on.x - floor_at.x, on.z - floor_at.z).length() > BESIDE_NAV_SLACK or absf(on.y - floor_at.y) > 0.6:
			return Vector3.INF
	return floor_at


## Title-screen camera lives on the `MenuShot` instance (or a leftover
## `MenuCamera` child). Hidden during play so the posed tenant is not in-world.
func use_menu_camera(enabled: bool) -> void:
	var shot := get_node_or_null(^"MenuShot") as Node
	if shot != null and shot.has_method(&"set_shot_active"):
		shot.call(&"set_shot_active", enabled)
		return
	if shot is Node3D:
		(shot as Node3D).visible = enabled
	var cam := _menu_camera(shot as Node3D)
	if cam == null:
		return
	if enabled:
		cam.make_current()
	elif cam.current:
		# Property `current = false` enables the next Camera3D. Do not do that.
		cam.clear_current(false)


func _menu_camera(shot: Node3D) -> Camera3D:
	if shot != null:
		var nested := shot.get_node_or_null(^"MenuCamera") as Camera3D
		if nested != null:
			return nested
	var direct := get_node_or_null(^"MenuCamera") as Camera3D
	if direct != null:
		return direct
	return find_child("MenuCamera", true, false) as Camera3D


func clear_spawned() -> void:
	if not NetUtil.is_server(self) or props_root == null:
		return
	for child: Node in props_root.get_children():
		child.queue_free()
	_forget_moved_spawned()
	# Keep counting up: NPCs, traffic and shots outlive this, and the NPC spawn
	# cache is keyed by id, so a reused id handed back a live NPC (a contact
	# post or a test "spawning" somebody already walking around).


func removed_scene_prop_paths() -> PackedStringArray:
	var out := PackedStringArray()
	for key: Variant in _removed_scene_props:
		out.append(String(key))
	out.sort()
	return out


func apply_removed_scene_props(paths: Variant) -> void:
	_removed_scene_props.clear()
	if typeof(paths) != TYPE_ARRAY and typeof(paths) != TYPE_PACKED_STRING_ARRAY:
		return
	for entry: Variant in paths:
		var path := String(entry).strip_edges()
		if path.is_empty():
			continue
		_removed_scene_props[path] = true
		var node := get_node_or_null(NodePath(path))
		if node != null:
			_retire_scene_prop(node)


func reset_removed_scene_props() -> void:
	var tree := get_tree()
	if tree != null:
		for node: Node in tree.get_nodes_in_group(&"retired_scene_prop"):
			_unretire_scene_prop(node)
	_removed_scene_props.clear()


# --------------------------------------------------------------------------
# Day / night
# --------------------------------------------------------------------------

func _bind_sky() -> void:
	if world_environment == null:
		world_environment = get_node_or_null(^"WorldEnvironment") as WorldEnvironment
	if sun == null:
		sun = get_node_or_null(^"Sun") as DirectionalLight3D
	if world_environment == null or world_environment.environment == null:
		return
	var sky := world_environment.environment.sky
	if sky == null:
		return
	var mat := sky.sky_material as ShaderMaterial
	if mat == null:
		return
	# The editor previews on the real material so inspector sliders update the
	# 3D view. At runtime we duplicate so play does not dirty the .tres.
	if Engine.is_editor_hint():
		_sky_material = mat
	else:
		_sky_material = mat.duplicate() as ShaderMaterial
		sky.sky_material = _sky_material


func _preview_sky() -> void:
	if not Engine.is_editor_hint() or not is_node_ready():
		return
	if _sky_material == null:
		_bind_sky()
	_update_sky(1.0)


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or sun == null:
		return
	# 0.0 = midnight, 0.5 = noon.
	var t := GameState.time_of_day
	sun.rotation_degrees.x = -(t * 360.0 - 90.0)
	var elevation: float = sin(t * TAU - PI * 0.5)
	sun.light_energy = clampf(0.15 + elevation * 1.1, 0.05, 1.15)
	if day_light_curve != null:
		sun.light_color = day_light_curve.sample(clampf(t, 0.0, 1.0))
	# The sky's dozen shader parameters follow a clock that moves 1/720 of a
	# day a second: ten times a second is plenty (Weather's look sits on top).
	_sky_left -= delta
	if _sky_left <= 0.0:
		_sky_left = SKY_STEP
		_update_sky(elevation)


func _update_sky(elevation: float) -> void:
	if _sky_material == null:
		return
	var day := clampf(elevation * 0.55 + 0.45, 0.08, 1.0)
	var sun_color := Color.WHITE
	var sun_energy := 0.2
	if sun != null:
		sun_color = sun.light_color
		sun_energy = sky_brightness * 10.0 * sun.light_energy
	_sky_material.set_shader_parameter(&"use_directional_light", false)
	_sky_material.set_shader_parameter(&"sun_color", sun_color)
	_sky_material.set_shader_parameter(&"sun_energy", sun_energy)
	_sky_material.set_shader_parameter(&"cloud_color", night_cloud_color.lerp(day_cloud_color, day))
	_sky_material.set_shader_parameter(&"cloud_density", cloud_density)
	_sky_material.set_shader_parameter(&"cloud_depth", cloud_depth)
	_sky_material.set_shader_parameter(&"cloud_sag", cloud_heaviness)
	_sky_material.set_shader_parameter(&"noise_tiling", Vector2(cloud_scale, cloud_scale))
	_sky_material.set_shader_parameter(&"wind_speed", wind_speed)
	_sky_material.set_shader_parameter(&"ground_bottom_color", ground_color.darkened(1.0 - day))
	_sky_material.set_shader_parameter(&"exposure", lerpf(0.45, 1.05, day))
	var env := world_environment.environment if world_environment != null else null
	if env != null:
		env.background_energy_multiplier = sky_energy
		env.fog_sky_affect = fog_over_sky


# --------------------------------------------------------------------------
# Spawn functions (run identically on every peer)
# --------------------------------------------------------------------------

func _spawn_player(data: Dictionary) -> Node:
	var node := player_scene.instantiate() as Player
	# The Player reads its owning peer id straight off the node name.
	var peer := int(data.get("peer", 1))
	node.name = str(peer)
	node.position = data.get("pos", Vector3.ZERO)
	node.rotation.y = float(data.get("yaw", 0.0))
	node.display_name = data.get("name", "Tenant")
	node.body_model = String(data.get("model", ""))
	node.appearance = String(data.get("look", ""))
	# Confirm can beat the spawn packet on a clean coop join. Prefer the
	# look that already landed on this peer.
	if _look_cache.has(peer):
		var cached: Dictionary = _look_cache[peer]
		var model := String(cached.get("model", ""))
		var look := String(cached.get("look", ""))
		if not model.is_empty():
			node.body_model = model
		if not look.is_empty():
			node.appearance = look
	return node


func _spawn_npc(data: Dictionary) -> Node:
	var spawn_id := int(data.get("id", 0))
	if spawn_id > 0 and _npc_spawn_cache.has(spawn_id):
		var cached: Node = _npc_spawn_cache[spawn_id]
		if is_instance_valid(cached):
			# Still waiting for the spawner to parent the first copy.
			if cached.get_parent() == null or NetUtil.is_server(self):
				return cached
			# A client can already be holding this id (title-screen spawn, or a
			# second copy of the same packet). Drop it and keep the new body.
			cached.name = "npc_%d_stale" % spawn_id
			_npc_spawn_cache.erase(spawn_id)
			cached.queue_free()
	var packed: PackedScene = npc_scene
	var scene_path := String(data.get("scene", ""))
	if not scene_path.is_empty():
		var loaded := load(scene_path)
		if loaded is PackedScene:
			packed = loaded
	var inst := packed.instantiate()
	var node := inst as Npc
	if node == null:
		push_error("NPC scene is not an Npc: %s" % (scene_path if scene_path else packed.resource_path))
		if inst != null:
			inst.free()
		return null
	node.name = "npc_%d" % int(data.get("id", 0))
	var pos: Vector3 = data.get("pos", Vector3.ZERO)
	node.position = pos
	node.net_position = pos
	node.configure(StringName(data.get("kind", &"wanderer")), pos,
		float(data.get("radius", 6.0)), String(data.get("model", "")))
	var faction := StringName(data.get("faction", &""))
	if faction != &"" and node.has_method("set_faction"):
		node.call("set_faction", faction)
	var contact := StringName(data.get("contact", &""))
	if contact != &"" and node.has_method("set_contact"):
		node.call("set_contact", contact)
	var client := StringName(data.get("client", &""))
	if client != &"" and node.has_method("set_client"):
		node.call("set_client", client)
	if data.has("yaw"):
		node.rotation.y = float(data["yaw"])
		node.net_yaw = node.rotation.y
	if data.has("stand"):
		node.pinned = true
		node.set_meta(&"stand_pose", int(data["stand"]))
		if bool(data.get("chain_smoke", false)):
			node.set_meta(&"chain_smoke", true)
		node.set_meta(&"stand_yaw", float(data.get("yaw", node.rotation.y)))
		node.set_meta(&"stand_cull", float(data.get("cull", 28.0)))
		node.set_meta(&"stand_group", NodePath(String(data.get("group", ""))))
		node.set_meta(&"stand_index", int(data.get("stand_index", 0)))
	var route_path := NodePath(String(data.get("route", "")))
	if not route_path.is_empty():
		node.set_meta(&"route_path", route_path)
		node.set_meta(&"route_offset", float(data.get("offset", 0.0)))
		node.set_meta(&"route_cull", float(data.get("cull", 28.0)))
		node.set_meta(&"route_speed", float(data.get("speed", 1.35)))
		node.set_meta(&"route_loop", bool(data.get("loop", true)))
		node.set_meta(&"route_ping", bool(data.get("ping", false)))
	if node.has_method("apply_spawn_extra"):
		node.call("apply_spawn_extra", data)
	if spawn_id > 0:
		_npc_spawn_cache[spawn_id] = node
		node.tree_exiting.connect(_forget_npc_spawn.bind(spawn_id, node), CONNECT_ONE_SHOT)
	node.tree_entered.connect(_place_npc_at.bind(node, pos), CONNECT_ONE_SHOT)
	if NetUtil.is_server(self):
		NetInterest.adopt(node)
	else:
		_keep_spawn_state(node)
	return node


func _forget_npc_spawn(spawn_id: int, node: Node) -> void:
	if _npc_spawn_cache.get(spawn_id) == node:
		_npc_spawn_cache.erase(spawn_id)


## Clients. The synced spawn state (pose, health) is applied while the body
## enters the tree, then its _ready puts the spawn packet's position back,
## which is where the body was first spawned. A body that comes back into a
## peer's range ([NetInterest]) or reaches a late joiner keeps its real pose
## instead of sliding over from there, and a corpse lies down instead of
## standing up with no health.
func _keep_spawn_state(node: Node) -> void:
	var sync := node.get_node_or_null(^"Sync")
	if sync == null:
		return
	sync.tree_entered.connect(_note_spawn_state.bind(node), CONNECT_ONE_SHOT)
	node.ready.connect(_apply_spawn_state.bind(node), CONNECT_ONE_SHOT)


func _note_spawn_state(node: Node) -> void:
	if not is_instance_valid(node):
		return
	var state := {"pos": node.get(&"net_position"), "yaw": node.get(&"net_yaw")}
	if node is Vehicle:
		state["pitch"] = node.get(&"net_pitch")
		state["roll"] = node.get(&"net_roll")
	else:
		state["health"] = node.get(&"health")
	node.set_meta(&"_spawn_state", state)


func _apply_spawn_state(node: Node) -> void:
	if not is_instance_valid(node) or not node.has_meta(&"_spawn_state"):
		return
	var state: Dictionary = node.get_meta(&"_spawn_state")
	node.remove_meta(&"_spawn_state")
	var body := node as Node3D
	var pos: Variant = state.get("pos")
	var yaw: Variant = state.get("yaw")
	if body == null or not (pos is Vector3) or not (yaw is float) or (pos as Vector3) == Vector3.ZERO:
		return
	body.global_position = pos
	body.set(&"net_position", pos)
	body.set(&"net_yaw", yaw)
	if body is Vehicle:
		var pitch := float(state.get("pitch", 0.0))
		var roll := float(state.get("roll", 0.0))
		body.global_rotation = Vector3(pitch, float(yaw), roll)
		body.set(&"net_pitch", pitch)
		body.set(&"net_roll", roll)
		body.reset_physics_interpolation()
		return
	body.rotation.y = float(yaw)
	body.reset_physics_interpolation()
	var health: Variant = state.get("health")
	if health is float and float(health) <= 0.0 and body.has_method(&"_rpc_ragdoll_begin"):
		body.set(&"health", 0.0)
		body.call(&"_rpc_ragdoll_begin", Vector3.ZERO, body.global_position, true)
		if body.has_method(&"sync_limbs"):
			body.call(&"sync_limbs")


func _place_npc_at(node: Npc, pos: Vector3) -> void:
	if not is_instance_valid(node):
		return
	node.global_position = pos
	node.net_position = pos
	node.home_position = pos
	node.reset_physics_interpolation()


func _spawn_prop(data: Dictionary) -> Node:
	var kind: String = data.get("kind", "pickup")
	if kind == "pickup":
		var pickup := pickup_scene.instantiate() as ItemPickup
		pickup.name = "pk_%d" % int(data.get("id", 0))
		pickup.position = data.get("pos", Vector3.ZERO)
		pickup.configure(StringName(data.get("item", &"")), int(data.get("count", 1)))
		# Made by the spawner: poses stream only to peers that have it.
		pickup.set_meta(&"net_spawned", true)
		if data.get("settle", false):
			pickup.position.y += pickup.drop_extent_y() + 0.04
		if data.has("fly"):
			pickup.set_meta(&"fly_from", data["fly"])
		if data.has("proxy"):
			pickup.set_meta(&"spawn_proxy", int(data["proxy"]))
		# Off a shop shelf: drawn as a pile, one copy per grab.
		pickup.stack_per = int(data.get("stack_per", 0))
		pickup.stack_free = bool(data.get("stack_free", false))
		return pickup
	if kind == "projectile":
		var shot := Projectile.new()
		shot.name = "pj_%d" % int(data.get("id", 0))
		shot.setup(data)
		return shot
	if kind == "traffic":
		return _spawn_traffic_prop(data)
	if kind == "store_box":
		var box := StoreBox.new()
		box.name = "sb_%d" % int(data.get("id", 0))
		box.position = data.get("pos", Vector3.ZERO)
		box.rotation.y = float(data.get("yaw", 0.0))
		box.configure(data)
		return box
	if kind == "order_crate":
		var crate := HeistOrderCrate.new()
		crate.name = "oc_%d" % int(data.get("id", 0))
		crate.position = data.get("pos", Vector3.ZERO)
		var items: Variant = data.get("items", {})
		if typeof(items) == TYPE_DICTIONARY:
			crate.set_meta(&"order_items", (items as Dictionary).duplicate())
		return crate

	var item_id := StringName(data.get("item", &""))
	var item := ItemDB.get_item(item_id)
	var xform: Transform3D = data.get("xform", Transform3D.IDENTITY)
	var node: Node3D

	if item != null and item.placeable_scene != null:
		node = item.placeable_scene.instantiate() as Node3D
		node.add_to_group(PlacedProp.GROUP)
		node.set_meta(&"prop_item_id", item_id)
		node.set_meta(&"placed_by", int(data.get("peer", 1)))
	else:
		var prop := placed_prop_scene.instantiate() as PlacedProp
		prop.configure(item_id, int(data.get("peer", 1)))
		node = prop

	node.name = "pp_%d" % int(data.get("id", 0))
	# Moved in build mode before this spawn landed here (a late joiner).
	var moved: Variant = _moved_placed.get("%s/%s" % [get_path_to(props_root), node.name])
	node.transform = moved if moved is Transform3D else xform
	if data.has("state") and typeof(data["state"]) == TYPE_DICTIONARY:
		node.set_meta(&"save_state", data["state"])
	if _flag(data.get("fx"), false):
		node.tree_entered.connect(_play_place_fx.bind(node), CONNECT_ONE_SHOT)
	return node


# --------------------------------------------------------------------------
# Static spawn API
# --------------------------------------------------------------------------

static func _server_ready() -> bool:
	return current != null and NetUtil.is_server(current)


## True while the NPC spawner holds [member MultiplayerSpawner.spawn_limit]
## bodies (corpses count until they despawn). A spawn over the limit fails
## with an engine error, and printing that error with its GDScript backtrace
## stalled the frame 80-190 ms windowed (a heist wave arriving at a full
## spawner: 250-390 ms). Callers already treat null as "no room". No print
## here either (a print is a stall of its own); skips are counted in
## [member npc_spawns_skipped] for the hitch probe and smoke.
func _npc_spawner_full() -> bool:
	if npc_spawner == null or npc_spawner.spawn_limit <= 0:
		return false
	var host := npc_spawner.get_node_or_null(npc_spawner.spawn_path)
	if host == null or host.get_child_count() < npc_spawner.spawn_limit:
		return false
	npc_spawns_skipped += 1
	return true


## Server: the prop spawner can take [param count] more pickups or placed
## pieces. At its [member MultiplayerSpawner.spawn_limit] a spawn fails (an
## engine error and null), so anything that takes an item out of a bag, a
## rack or a hand to spawn it asks first and refuses with
## [constant SPAWN_FULL_TEXT] instead of losing it. Everything under
## [member props_root] came from this spawner, so its child count is the
## spawner's own count (a node queued for deletion still counts, as it does
## for the spawner until it leaves the tree).
static func has_spawn_room(count: int = 1) -> bool:
	if not _server_ready() or current.prop_spawner == null or current.props_root == null:
		return false
	var cap := current.prop_spawner.spawn_limit
	return cap <= 0 or current.props_root.get_child_count() + maxi(count, 0) <= cap


static func _flag(value: Variant, fallback: bool) -> bool:
	return value if value is bool else fallback


static func spawn_order_crate(position: Vector3, items: Dictionary,
		spawn_id: int = -1) -> Node:
	if not _server_ready() or items.is_empty():
		return null
	var self_ref := current
	var pos := self_ref._drop_to_floor(position + Vector3.UP * 0.2)
	var id := self_ref._take_spawn_id(spawn_id)
	return self_ref.prop_spawner.spawn({
		"kind": "order_crate",
		"id": id,
		"pos": pos,
		"items": items.duplicate(),
	})


## A [StoreBox] of shop stock (Stock.gom order).
static func spawn_store_box(business: StringName, product: StringName, units: int,
		position: Vector3, yaw: float = 0.0) -> Node:
	if not _server_ready() or product == &"":
		return null
	var self_ref := current
	var id := self_ref._take_spawn_id(-1)
	return self_ref.prop_spawner.spawn({
		"kind": "store_box",
		"id": id,
		"pos": position,
		"yaw": yaw,
		"business": String(business),
		"product": String(product),
		"units": units,
	})


## Server: give [param player] some items. Pocket items go into the bag (the
## return value is what did not fit). Hands-only items ([member ItemData.carry_only])
## are set down as pickups in front of them, one per unit, and count as given
## (one that cannot spawn, the prop spawner being full, counts as not given).
static func give_item(player: Node, item_id: StringName, count: int,
		extra: Dictionary = {}) -> int:
	var item := ItemDB.get_item(item_id)
	if player == null or item == null or count <= 0:
		return count
	if not item.is_carry_only():
		var bag: Inventory = player.get("inventory")
		return bag.add(item_id, count, extra) if bag != null else count
	if not _server_ready():
		return count
	var body := player as Node3D
	var ahead := -body.global_basis.z
	ahead.y = 0.0
	ahead = ahead.normalized() if ahead.length_squared() > 0.001 else Vector3.FORWARD
	var side := ahead.cross(Vector3.UP).normalized()
	# A machine that cannot spawn (the prop spawner is full) was not given:
	# the caller keeps it ([method ZakariaRack._server_take] puts it back).
	var left := 0
	for i in count:
		var lane := float(i % 3) - 1.0
		var row := float(i / 3)
		var at := body.global_position + Vector3.UP * 0.6 + ahead * (1.2 + row * 0.8) + side * lane * 0.75
		if spawn_pickup(item_id, 1, at) == null:
			left += 1
	return left


## Server: [method give_item] for grants that can't be refused (quest, job
## and heist rewards, gear handed over, a finished craft). What the bag can't
## take lands at [param drop_at] (default: the player's feet) as a pickup,
## and the player hears [constant BAG_FULL_DROP_TEXT]. Nothing is lost.
## Returns the count that was dropped.
static func give_or_drop(player: Node, item_id: StringName, count: int,
		drop_at: Vector3 = Vector3.INF) -> int:
	var left := give_item(player, item_id, count)
	if left > 0:
		drop_for(player, item_id, left, drop_at)
	return left


## Server: [param count] of [param item_id] that [param player]'s bag could not
## take, set down at [param drop_at] (default: their feet), with
## [constant BAG_FULL_DROP_TEXT] to them.
static func drop_for(player: Node, item_id: StringName, count: int,
		drop_at: Vector3 = Vector3.INF) -> void:
	var body := player as Node3D
	if count <= 0 or body == null or not _server_ready():
		return
	var at := drop_at if drop_at.is_finite() else body.global_position + Vector3.UP * 0.6
	spawn_pickup(item_id, count, at)
	var who := player as Player
	if who != null:
		who._toast_owner(BAG_FULL_DROP_TEXT, UIManager.ToastKind.WARN)


## [param extra] is merged into the spawn payload, like [method spawn_npc]'s:
## `proxy` (peer id) spawns it as that player's quick-slot pan, already in
## their hands on every peer (an RPC sent now would beat the spawn there).
static func spawn_pickup(item_id: StringName, count: int, position: Vector3,
		impulse: Vector3 = Vector3.ZERO, spawn_id: int = -1,
		snap_to_floor: bool = true, fly_from: Vector3 = Vector3.INF,
		extra: Dictionary = {}) -> Node:
	if not _server_ready() or count <= 0 or item_id == &"":
		return null
	# Full: null, as the spawner would, without its engine error.
	if not has_spawn_room():
		return null
	var self_ref := current
	var thrown := impulse.length_squared() > 0.01
	var settle := snap_to_floor and not thrown
	var pos := self_ref._drop_to_floor(position) if settle else position
	var id := self_ref._take_spawn_id(spawn_id)
	var data := {
		"kind": "pickup",
		"id": id,
		"item": item_id,
		"count": count,
		"pos": pos,
		"settle": settle,
	}
	# Put away by a player: every peer flies the model in from their hands.
	if fly_from.is_finite():
		data["fly"] = fly_from
	data.merge(extra)
	var node: Node = self_ref.prop_spawner.spawn(data)
	if thrown and node is RigidBody3D and NetUtil.is_server(self_ref):
		var body := node as RigidBody3D
		body.linear_velocity = impulse
		body.angular_velocity = Vector3(
			randf_range(-4.0, 4.0), randf_range(-3.0, 3.0), randf_range(-4.0, 4.0))
	return node


static func spawn_placed(item_id: StringName, xform: Transform3D, peer: int,
		spawn_id: int = -1, state: Variant = {}, play_fx: bool = true) -> Node:
	if not _server_ready() or not has_spawn_room():
		return null
	var self_ref := current
	var id := self_ref._take_spawn_id(spawn_id)
	var payload := {
		"kind": "placed",
		"id": id,
		"item": item_id,
		"xform": xform,
		"peer": peer,
	}
	if typeof(state) == TYPE_DICTIONARY and not (state as Dictionary).is_empty():
		payload["state"] = state
	if play_fx:
		payload["fx"] = true
	return self_ref.prop_spawner.spawn(payload)


static func spawn_projectile(pos: Vector3, velocity: Vector3, damage: float,
		knockback: float, peer: int, gravity: float, life: float,
		style: StringName = &"pistol", source: StringName = &"") -> Node:
	if not _server_ready():
		return null
	var shot := current._make_shot(pos, velocity, damage, knockback, peer, gravity,
		life, String(style), String(source))
	if current.multiplayer.multiplayer_peer != null:
		current._spawn_shot.rpc(pos, velocity, damage, knockback, peer, gravity,
			life, String(style), String(source))
	return shot


@rpc("authority", "call_remote", "unreliable")
func _spawn_shot(pos: Vector3, velocity: Vector3, damage: float, knockback: float,
		peer: int, gravity: float, life: float, style: String,
		source: String = "") -> void:
	_make_shot(pos, velocity, damage, knockback, peer, gravity, life, style, source)


func _make_shot(pos: Vector3, velocity: Vector3, damage: float, knockback: float,
		peer: int, gravity: float, life: float, style: String,
		source: String = "") -> Projectile:
	var shot := Projectile.new()
	shot.setup({
		"pos": pos,
		"vel": velocity,
		"damage": damage,
		"knockback": knockback,
		"peer": peer,
		"gravity": gravity,
		"life": life,
		"style": style,
		"source": source,
	})
	var host: Node = local_fx if local_fx != null else self
	host.add_child(shot)
	return shot


static func spawn_grenade(pos: Vector3, velocity: Vector3, fuse: float,
		damage: float, radius: float, knockback: float, peer: int) -> void:
	if not _server_ready() or current == null:
		return
	current._grenade_seq += 1
	var id := current._grenade_seq
	current._make_grenade(pos, velocity, fuse, damage, radius, knockback, peer, id)
	if current.multiplayer.multiplayer_peer != null:
		current._spawn_grenade.rpc(pos, velocity, fuse, damage, radius, knockback, peer, id)


@rpc("any_peer", "call_remote", "reliable")
func _spawn_grenade(pos: Vector3, velocity: Vector3, fuse: float, damage: float,
		radius: float, knockback: float, peer: int, id: int = 0) -> void:
	if not NetUtil.from_server(self):
		return
	_make_grenade(pos, velocity, fuse, damage, radius, knockback, peer, id)


func _make_grenade(pos: Vector3, velocity: Vector3, fuse: float, damage: float,
		radius: float, knockback: float, peer: int, id: int = 0) -> void:
	var grenade := ThrownGrenade.new()
	grenade.setup(pos, velocity, fuse, damage, radius, knockback, peer)
	grenade.net_id = id
	if id > 0:
		_grenades[id] = grenade
		grenade.tree_exiting.connect(func() -> void: _grenades.erase(id))
	var host: Node = local_fx if local_fx != null else self
	host.add_child(grenade)


## Host: grenade [param id] glanced off a body ([method ThrownGrenade._hit_body]):
## every client's copy takes the host's position, velocity and fuse, so it
## drops at the same feet there (clients never trace bodies themselves).
static func grenade_redirect(id: int, pos: Vector3, velocity: Vector3, fuse: float) -> void:
	if current == null or id <= 0 or not NetUtil.is_host() \
			or current.multiplayer.multiplayer_peer == null:
		return
	current._rpc_grenade_redirect.rpc(id, pos, velocity, fuse)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_grenade_redirect(id: int, pos: Vector3, velocity: Vector3, fuse: float) -> void:
	if not NetUtil.from_server(self):
		return
	var raw: Variant = _grenades.get(id)
	if raw != null and is_instance_valid(raw) and raw is ThrownGrenade:
		(raw as ThrownGrenade).redirect(pos, velocity, fuse)


## Each peer that simulated the grenade calls this when the fuse ends.
## VFX is local (with a short debounce so a host replica cannot double-flash).
## Only the listen-server applies damage, and it also relays the flash to
## anyone who never spawned the grenade.
static func detonate(at: Vector3, damage: float, radius: float, knockback: float,
		peer: int) -> void:
	if current == null:
		return
	current._play_blast_fx(at, radius, 1.0)
	if NetUtil.is_host():
		var host: Node = current.local_fx if current.local_fx != null else current
		ExplosionFx.apply_area(host, at, damage, radius, knockback, peer)
		if current.multiplayer.multiplayer_peer != null:
			current._rpc_blast_fx.rpc(at, radius, 1.0)


## Server: the explosion look and sound only, on every peer (a car going up:
## [param size] scales the smoke and flash). No damage.
static func play_blast_fx(at: Vector3, radius: float, size: float = 1.0) -> void:
	if current == null:
		return
	current._play_blast_fx(at, radius, size)
	if NetUtil.is_host() and current.multiplayer.multiplayer_peer != null:
		current._rpc_blast_fx.rpc(at, radius, size)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_blast_fx(at: Vector3, radius: float, size: float) -> void:
	if not NetUtil.from_server(self):
		return
	_play_blast_fx(at, radius, size)


func _play_blast_fx(at: Vector3, radius: float, size: float = 1.0) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_blast_msec < 220 and at.distance_to(_last_blast_at) < 1.4:
		return
	_last_blast_at = at
	_last_blast_msec = now
	var host: Node = local_fx if local_fx != null else self
	ExplosionFx.play(host, at, radius, size)


static func spawn_local_tracer(pos: Vector3, velocity: Vector3, gravity: float,
		life: float, style: StringName, peer: int) -> void:
	if current == null:
		return
	var shot := Projectile.new()
	shot.predicted = true
	shot.setup({
		"pos": pos,
		"vel": velocity,
		"gravity": gravity,
		"life": life,
		"style": String(style),
		"peer": peer,
	})
	var host: Node = current.local_fx if current.local_fx != null else current
	host.add_child(shot)


static func play_bullet_sparks(at: Vector3, normal: Vector3) -> void:
	if current == null:
		return
	current._bullet_sparks.rpc(at, normal)


@rpc("authority", "call_local", "unreliable")
func _bullet_sparks(at: Vector3, normal: Vector3) -> void:
	var host: Node = local_fx if local_fx != null else self
	ImpactSparks.burst(host, at, normal)


## [param power]: the burst's size ([method BloodBurst.power_for] of the damage).
static func play_blood_burst(at: Vector3, direction: Vector3, power: float = 1.0) -> void:
	if current == null:
		return
	current._blood_burst.rpc(at, direction, power)


## Server: a hit on a body already dead ([method Npc.apply_corpse_hit]): the
## burst at the hit and, now and then, a splat under it. No hit react.
static func play_corpse_blood(victim: Node3D, at: Vector3, shot_dir: Vector3, dealt: float = 0.0) -> void:
	if current == null or victim == null or not is_instance_valid(victim):
		return
	var dir := shot_dir.normalized() if shot_dir.length_squared() > 0.0001 else Vector3.UP
	var power := BloodBurst.power_for(dealt)
	if Damage.melee_armed_for(victim):
		# A blow ([method Damage.arm_melee]): out of the skin it met, flung along the swing.
		at = Damage.melee_at()
		dir = Damage.melee_dir()
		power = BloodBurst.melee_power_for(dealt)
	play_blood_burst(at, dir, power)
	current._leave_blood(victim, at, dir, at)


## Server: the pool a dead body bleeds into, on the floor under [param at]
## (its hips once it has come to rest).
static func play_blood_pool(victim: Node3D, at: Vector3) -> void:
	if current == null or victim == null or not is_instance_valid(victim) or not current.is_inside_tree():
		return
	var exclude: Array[RID] = []
	if victim is CollisionObject3D:
		exclude.append((victim as CollisionObject3D).get_rid())
	var down := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.5, at + Vector3.DOWN * 2.5, BLOOD_MASK, exclude)
	var hit := current.get_world_3d().direct_space_state.intersect_ray(down)
	if not hit.is_empty() and (hit["normal"] as Vector3).y > 0.5:
		current._blood_splat.rpc(hit["position"] as Vector3, hit["normal"] as Vector3,
			randf_range(1.05, 1.55), randi(), true)


## [param dealt]: the damage of the hit (more blood for more of it). A melee
## blow ([method Damage.arm_melee]) bleeds where it met the body, sprayed
## away from the swinger: [param hit_from] is the swinger then, not the hit.
static func play_hit_blood(victim: Node3D, hit_from: Vector3, shot_dir: Vector3, dealt: float = 0.0) -> void:
	if victim == null or not is_instance_valid(victim):
		return
	if Damage.melee_armed_for(victim):
		var into := Damage.melee_dir()
		if into.length_squared() < 0.0001:
			into = Vector3.FORWARD
		play_blood_burst(Damage.melee_at(), into, BloodBurst.melee_power_for(dealt))
		if current != null:
			current._leave_blood(victim, Damage.melee_at(), into)
			current._send_hit_react(victim, Damage.melee_at(), into)
		return
	var at := victim.global_position + Vector3.UP * 1.15
	if hit_from.distance_to(at) < 2.6:
		at = hit_from
	var dir := shot_dir
	if dir.length_squared() < 0.0001:
		dir = at - hit_from
	if dir.length_squared() < 0.0001:
		dir = Vector3.FORWARD
	play_blood_burst(at, dir.normalized(), BloodBurst.power_for(dealt))
	if current != null:
		current._leave_blood(victim, at, dir.normalized())
		current._send_hit_react(victim, at, dir.normalized())


## Server: the hit bone of [param victim] kicks on every peer that shows it
## ([method CharacterVisual.play_hit_react]).
func _send_hit_react(victim: Node3D, at: Vector3, dir: Vector3) -> void:
	_play_hit_react(victim, at, dir)
	if multiplayer.multiplayer_peer != null and is_ancestor_of(victim):
		_rpc_hit_react.rpc(get_path_to(victim), at, dir)


@rpc("any_peer", "call_remote", "unreliable")
func _rpc_hit_react(path: NodePath, at: Vector3, dir: Vector3) -> void:
	if not NetUtil.from_server(self):
		return
	_play_hit_react(get_node_or_null(path) as Node3D, at, dir)


func _play_hit_react(victim: Node3D, at: Vector3, dir: Vector3) -> void:
	if victim == null or not is_instance_valid(victim):
		return
	var visual := victim.get(&"character") as CharacterVisual
	if visual != null:
		visual.play_hit_react(at, dir)


## A burst on the local player's own body nearer the drawing camera than this
## (m) is skipped: a hit on the first-person body would fill the screen with
## its drops; the HUD's damage arc ([ScreenVignette]) shows that hit instead.
## A blow this player lands on someone a step away still shows.
const BLOOD_FACE_CLEAR := 1.0
## "On the local body": this near its upright line (m), feet to head.
const BLOOD_OWN_BODY := 0.45

## Where and which way the last burst message pointed on this peer, and how
## many came (smoke, net probe); set before the camera culls.
static var last_burst_at := Vector3.INF
static var last_burst_dir := Vector3.ZERO
static var bursts_heard := 0


@rpc("authority", "call_local", "unreliable")
func _blood_burst(at: Vector3, direction: Vector3, power: float = 1.0) -> void:
	last_burst_at = at
	last_burst_dir = direction
	bursts_heard += 1
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam != null and cam.global_position.distance_squared_to(at) < BLOOD_FACE_CLEAR * BLOOD_FACE_CLEAR \
			and _on_local_body(at):
		return
	var host: Node = local_fx if local_fx != null else self
	BloodBurst.burst(host, at, direction, power)


## [param at] is on this peer's own player (no local player: treated as so,
## the old camera-distance rule).
func _on_local_body(at: Vector3) -> bool:
	var me := get_tree().get_first_node_in_group(&"local_player") as Node3D if is_inside_tree() else null
	if me == null:
		return true
	var feet := me.global_position
	return Vector2(at.x - feet.x, at.z - feet.z).length() < BLOOD_OWN_BODY \
		and at.y > feet.y - 0.3 and at.y < feet.y + 2.1


const BLOOD_GAP_MSEC := 350
const BLOOD_MASK := 1 | 16


## Server: a splat on the floor near [param victim] (pushed along the shot)
## and, now and then, one on the wall behind them. [param under]: drop it
## below this point instead of the victim's feet (a ragdoll lies away from
## its root).
func _leave_blood(victim: Node3D, at: Vector3, dir: Vector3, under: Variant = null) -> void:
	var now := Time.get_ticks_msec()
	if now - int(victim.get_meta(&"blood_msec", -100000)) < BLOOD_GAP_MSEC:
		return
	victim.set_meta(&"blood_msec", now)
	var space := get_world_3d().direct_space_state
	var exclude: Array[RID] = []
	if victim is CollisionObject3D:
		exclude.append((victim as CollisionObject3D).get_rid())
	var flat := Vector3(dir.x, 0.0, dir.z)
	flat = flat.normalized() if flat.length_squared() > 0.0001 else Vector3.ZERO
	var feet: Vector3 = under if under is Vector3 else victim.global_position
	var drop := feet + flat * randf_range(0.15, 0.9) \
		+ Vector3(randf_range(-0.3, 0.3), 0.0, randf_range(-0.3, 0.3))
	var down := PhysicsRayQueryParameters3D.create(drop + Vector3.UP * 0.8, drop + Vector3.DOWN * 2.0, BLOOD_MASK, exclude)
	var hit := space.intersect_ray(down)
	if not hit.is_empty():
		_blood_splat.rpc(hit["position"] as Vector3, hit["normal"] as Vector3, randf_range(0.45, 1.1), randi())
	if randf() > 0.4:
		return
	var back := PhysicsRayQueryParameters3D.create(at, at + dir * 2.4, BLOOD_MASK, exclude)
	var wall := space.intersect_ray(back)
	if not wall.is_empty() and absf((wall["normal"] as Vector3).y) < 0.5:
		_blood_splat.rpc(wall["position"] as Vector3, wall["normal"] as Vector3, randf_range(0.35, 0.7), randi())


@rpc("authority", "call_local", "unreliable")
func _blood_splat(at: Vector3, normal: Vector3, size: float, seed: int, pool: bool = false) -> void:
	var host: Node = local_fx if local_fx != null else self
	BloodDecals.splat(host, at, normal, size, seed, pool)


static func report_combat(origin: Vector3, kind: StringName) -> void:
	if not _server_ready() or current == null:
		return
	var tree := current.get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc != null:
			npc.hear_combat(origin, kind)
	# A crew's shot during a heist: a blown clock is then WANTED, not UNDER ARREST.
	var chase := tree.get_first_node_in_group(PoliceChaseDirector.GROUP) as PoliceChaseDirector
	if chase != null:
		chase.note_gunfire(origin, kind)


static func report_hit_marker(peer: int, killed: bool) -> void:
	if current == null or peer <= 0:
		return
	if current._local_peer_id() == peer:
		current._flash_hit_marker(killed)
		return
	if current.multiplayer.multiplayer_peer != null:
		current._rpc_hit_marker.rpc_id(peer, killed)


@rpc("authority", "call_remote", "unreliable")
func _rpc_hit_marker(killed: bool) -> void:
	_flash_hit_marker(killed)


func _flash_hit_marker(killed: bool) -> void:
	var hud := UIManager.hud_node()
	if hud != null and hud.has_method(&"flash_hit_marker"):
		hud.call(&"flash_hit_marker", killed)


func _local_peer_id() -> int:
	var player := UIManager.local_player as Player
	if player != null:
		return player.peer_id
	if multiplayer.multiplayer_peer == null:
		return 1
	return multiplayer.get_unique_id()


static func despawn_placed(node: Node) -> void:
	if not _server_ready() or node == null:
		return
	var self_ref := current
	if self_ref._is_scene_authored_prop(node):
		self_ref._remove_scene_prop(node)
		return
	self_ref._moved_placed.erase(String(self_ref.get_path_to(node)))
	node.queue_free()


func _is_scene_authored_prop(node: Node) -> bool:
	if node == null or not node.is_inside_tree():
		return false
	return node.get_parent() != props_root


func _remove_scene_prop(node: Node) -> void:
	var path := String(get_path_to(node))
	if path.is_empty() or path == ".":
		return
	_removed_scene_props[path] = true
	_retire_scene_prop(node)
	if multiplayer.multiplayer_peer != null:
		_rpc_retire_scene_prop.rpc(path)


func _retire_scene_prop(node: Node) -> void:
	if node.has_meta(&"scene_prop_removed") and bool(node.get_meta(&"scene_prop_removed")):
		return
	if node.has_method(&"_kick_everyone"):
		node.call(&"_kick_everyone")
	node.set_meta(&"scene_prop_removed", true)
	SaveGame.mark_dirty(node)
	_stash_collision(node)
	if node is Node3D:
		(node as Node3D).visible = false
		(node as Node3D).process_mode = Node.PROCESS_MODE_DISABLED
	if node.is_in_group(PlacedProp.GROUP):
		node.remove_from_group(PlacedProp.GROUP)
	if node.is_in_group(&"quest_bed"):
		node.set_meta(&"scene_prop_was_bed", true)
		node.remove_from_group(&"quest_bed")
	if not node.is_in_group(&"retired_scene_prop"):
		node.add_to_group(&"retired_scene_prop")
	for child: Node in node.find_children("*", "Interactable", true, false):
		var usable := child as Interactable
		if usable != null:
			usable.enabled = false
	for child: Node in node.find_children("*", "CollisionObject3D", true, false):
		_stash_collision(child)
	_nav_prop_changed(node)


## Server: furniture walkers path round moved, came or went ([method
## NpcNav.prop_changed]: its footprint at once, a rebake later; only a map
## structure that is not furniture re-parses the world).
func _nav_prop_changed(node: Node) -> void:
	if npc_nav != null and is_instance_valid(npc_nav):
		NpcNav.prop_changed(node)


func _unretire_scene_prop(node: Node) -> void:
	if not node.has_meta(&"scene_prop_removed"):
		return
	node.remove_meta(&"scene_prop_removed")
	SaveGame.mark_dirty(node)
	_restore_collision(node)
	if node is Node3D:
		(node as Node3D).visible = true
		(node as Node3D).process_mode = Node.PROCESS_MODE_INHERIT
	if not node.is_in_group(PlacedProp.GROUP):
		node.add_to_group(PlacedProp.GROUP)
	if bool(node.get_meta(&"scene_prop_was_bed", false)):
		node.remove_meta(&"scene_prop_was_bed")
		if not node.is_in_group(&"quest_bed"):
			node.add_to_group(&"quest_bed")
	if node.is_in_group(&"retired_scene_prop"):
		node.remove_from_group(&"retired_scene_prop")
	for child: Node in node.find_children("*", "Interactable", true, false):
		var usable := child as Interactable
		if usable != null:
			usable.enabled = true
	for child: Node in node.find_children("*", "CollisionObject3D", true, false):
		_restore_collision(child)
	_nav_prop_changed(node)


func _stash_collision(node: Node) -> void:
	var body := node as CollisionObject3D
	if body == null:
		return
	if not body.has_meta(&"scene_prop_layer"):
		body.set_meta(&"scene_prop_layer", body.collision_layer)
		body.set_meta(&"scene_prop_mask", body.collision_mask)
	body.collision_layer = 0
	body.collision_mask = 0


func _restore_collision(node: Node) -> void:
	var body := node as CollisionObject3D
	if body == null:
		return
	body.collision_layer = int(body.get_meta(&"scene_prop_layer", body.collision_layer))
	body.collision_mask = int(body.get_meta(&"scene_prop_mask", body.collision_mask))
	if body.has_meta(&"scene_prop_layer"):
		body.remove_meta(&"scene_prop_layer")
	if body.has_meta(&"scene_prop_mask"):
		body.remove_meta(&"scene_prop_mask")


## Client -> server: a spawned pickup asks for its live pose. Sent through the
## world, not the pickup: a hand proxy the server has already freed again (put
## away on a car seat a moment after it came out) would reach the server as an
## RPC on a missing node, an engine error print.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_pose_please(prop: StringName) -> void:
	if not multiplayer.is_server() or props_root == null:
		return
	var pickup := props_root.get_node_or_null(NodePath(String(prop))) as ItemPickup
	if pickup != null:
		pickup.send_pose_to(multiplayer.get_remote_sender_id())


@rpc("authority", "call_remote", "reliable")
func _rpc_retire_scene_prop(path: String) -> void:
	if path.is_empty():
		return
	_removed_scene_props[path] = true
	var node := get_node_or_null(NodePath(path))
	if node != null:
		_retire_scene_prop(node)


@rpc("authority", "call_remote", "reliable")
func _rpc_sync_removed_scene_props(paths: Array) -> void:
	apply_removed_scene_props(paths)


# --------------------------------------------------------------------------
# Moving placed props (build mode RMB)
# --------------------------------------------------------------------------

## Server: [param node] (a placed prop, spawned or map-authored) now stands at
## [param xform] on every peer. The node is not respawned: its name, state,
## cables and whatever it holds stay. Late joiners get the pose
## ([method _sync_moved_to]); map props keep it in the save
## ([method moved_scene_prop_rows]), spawned ones save their own transform.
static func move_placed(node: Node3D, xform: Transform3D) -> void:
	if not _server_ready() or node == null or not node.is_inside_tree():
		return
	var self_ref := current
	var path := String(self_ref.get_path_to(node))
	if self_ref._is_scene_authored_prop(node) and not self_ref._moved_scene_origin.has(path):
		self_ref._moved_scene_origin[path] = node.global_transform
	if node.has_method(&"_kick_everyone"):
		node.call(&"_kick_everyone")
	var before := node.global_transform
	self_ref.apply_move(node, xform)
	self_ref._wake_loose_near(before, node)
	self_ref._nav_prop_changed(node)
	if self_ref.multiplayer.multiplayer_peer != null:
		self_ref._rpc_move_placed.rpc(path, xform)


## Every peer: [param node] jumps to [param xform] (no lerp). Stored props ride
## along through their [StorageVolume] anchors; props pinned straight onto it
## (a pan on a burner) are carried by the same offset; cables redraw.
func apply_move(node: Node3D, xform: Transform3D) -> void:
	if node == null or not node.is_inside_tree():
		return
	_moved_placed[String(get_path_to(node))] = xform
	# Riders first, where the host still stands (a sprinkler frame finds its
	# light by the mount pose it sits on).
	var riders := riders_of(node)
	# Orthonormal: a piece still playing its place pop is scaled.
	var before := node.global_transform.orthonormalized()
	node.global_transform = xform
	node.reset_physics_interpolation()
	var offset := xform.orthonormalized() * before.affine_inverse()
	for rider: Node3D in riders:
		rider.global_transform = offset * rider.global_transform
		rider.reset_physics_interpolation()
		if &"net_position" in rider:
			rider.set(&"net_position", rider.global_position)
			rider.set(&"net_rotation", rider.rotation)
		# A placed rider (a sprinkler frame) keeps its new pose for late joiners and
		# the save, and its pipes follow it.
		if rider.is_in_group(RIDES_GROUP):
			_moved_placed[String(get_path_to(rider))] = rider.global_transform
			CircuitNet.node_moved(rider)
			SaveGame.mark_dirty(rider)
	for volume: Node in node.find_children("*", "StorageVolume", true, false):
		(volume as StorageVolume).wake()
	CircuitNet.node_moved(node)
	SaveGame.mark_dirty(node)


## Pickups pinned straight onto [param node] or a part of it ([code]cargo_hold[/code]
## on something that is not a [StorageVolume], which pins its own): pans on
## stove burners and the like. Also placed props riding on it
## ([constant RIDES_GROUP]: a sprinkler frame on a grow light).
func riders_of(node: Node3D) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if props_root == null:
		return out
	if node != null and node.is_inside_tree():
		for rider: Node in node.get_tree().get_nodes_in_group(RIDES_GROUP):
			if rider != node and rider is Node3D and not rider.is_queued_for_deletion() \
					and BuildController.rides_on(rider, node):
				out.append(rider as Node3D)
	for child: Node in props_root.get_children():
		if not child.has_meta(&"cargo_hold") or not (child is Node3D):
			continue
		var holder: Variant = child.get_meta(&"cargo_hold")
		if not is_instance_valid(holder) or holder is StorageVolume:
			continue
		if holder == node or node.is_ancestor_of(holder as Node):
			out.append(child as Node3D)
	return out


## Server: loose props resting on or against the moved piece's old spot fall
## or slide now instead of floating in its place.
func _wake_loose_near(before: Transform3D, node: Node3D) -> void:
	var query := PhysicsShapeQueryParameters3D.new()
	var box := BoxShape3D.new()
	var item := ItemDB.get_item(StringName(node.get_meta(&"prop_item_id", &"")))
	var size := item.placement_size if item != null else Vector3.ONE
	box.size = size + Vector3.ONE * 0.3
	query.shape = box
	query.transform = Transform3D(before.basis.orthonormalized(), before.origin + before.basis.y.normalized() * size.y * 0.5)
	query.collision_mask = 16 | 64
	for hit: Dictionary in node.get_world_3d().direct_space_state.intersect_shape(query, 32):
		var body := hit.get("collider") as RigidBody3D
		if body != null and not body.freeze and not body.has_meta(&"cargo_hold"):
			body.sleeping = false


@rpc("authority", "call_remote", "reliable")
func _rpc_move_placed(path: String, xform: Transform3D) -> void:
	_moved_placed[path] = xform
	var node := get_node_or_null(NodePath(path)) as Node3D
	if node != null:
		apply_move(node, xform)


## Server: [param peer] showed [param node] somewhere the host refused (a
## move it predicted); it goes back to where it really stands there.
func resend_pose(node: Node3D, peer: int) -> void:
	if not NetUtil.is_server(self) or node == null or multiplayer.multiplayer_peer == null \
			or peer == multiplayer.get_unique_id():
		return
	_rpc_move_placed.rpc_id(peer, String(get_path_to(node)), node.global_transform)


## Server: every move so far to a late joiner (only props that still exist).
func _sync_moved_to(peer: int) -> void:
	if multiplayer.multiplayer_peer == null or peer == multiplayer.get_unique_id():
		return
	var rows := {}
	for path: Variant in _moved_placed.keys():
		if get_node_or_null(NodePath(String(path))) == null:
			_moved_placed.erase(path)
			continue
		rows[path] = _moved_placed[path]
	if not rows.is_empty():
		_rpc_sync_moved.rpc_id(peer, rows)


@rpc("authority", "call_remote", "reliable")
func _rpc_sync_moved(rows: Dictionary) -> void:
	for path: Variant in rows:
		if rows[path] is Transform3D:
			_rpc_move_placed(String(path), rows[path])


func _forget_moved_spawned() -> void:
	var prefix := String(get_path_to(props_root)) + "/"
	for path: Variant in _moved_placed.keys():
		if String(path).begins_with(prefix):
			_moved_placed.erase(path)


## Save rows for map-authored props moved in build mode: path -> 12 floats
## (basis columns, then origin), then [constant MOVED_ROW_FORMAT]. A row with
## only the 12 is from before 0.14.23 ([method StorageFurniture.restored_scene_xform]).
func moved_scene_prop_rows() -> Dictionary:
	var out := {}
	for path: Variant in _moved_scene_origin:
		var node := get_node_or_null(NodePath(String(path))) as Node3D
		if node == null:
			continue
		var xf := node.global_transform
		out[String(path)] = [xf.basis.x.x, xf.basis.x.y, xf.basis.x.z, xf.basis.y.x, xf.basis.y.y,
			xf.basis.y.z, xf.basis.z.x, xf.basis.z.y, xf.basis.z.z, xf.origin.x, xf.origin.y, xf.origin.z,
			MOVED_ROW_FORMAT]
	return out


## The 13th float of a [method moved_scene_prop_rows] row.
const MOVED_ROW_FORMAT := 2.0


## Server, save load: map props moved in that save stand where they were left.
func apply_moved_scene_props(rows: Variant) -> void:
	reset_moved_scene_props()
	if typeof(rows) != TYPE_DICTIONARY:
		return
	for path: Variant in rows:
		var f: Variant = rows[path]
		var node := get_node_or_null(NodePath(String(path))) as Node3D
		if node == null or typeof(f) != TYPE_ARRAY or (f as Array).size() < 12:
			continue
		var a: Array = f
		var xf := Transform3D(Basis(Vector3(a[0], a[1], a[2]), Vector3(a[3], a[4], a[5]),
			Vector3(a[6], a[7], a[8])), Vector3(a[9], a[10], a[11]))
		if a.size() < 13:
			xf = StorageFurniture.restored_scene_xform(node, xf)
		_moved_scene_origin[String(path)] = node.global_transform
		apply_move(node, xf)


## New game or load: map props moved in build mode go back to their authored spot.
func reset_moved_scene_props() -> void:
	for path: Variant in _moved_scene_origin:
		var node := get_node_or_null(NodePath(String(path))) as Node3D
		if node != null:
			apply_move(node, _moved_scene_origin[path])
		_moved_placed.erase(path)
	_moved_scene_origin.clear()


## [method spawn_npc] kinds stood on the floor first ([method Npc.spawn_floor])
## besides crews: the people a job spawns (the Hitman mark rides the
## `wanderer` kind and is told by its scene).
const FLOOR_SPAWN_KINDS: Array[StringName] = [&"job_giver", &"taxi_fare", &"weed_client"]


## `extra` is merged into the spawn payload, so it lands on every peer with
## the same values. Used for things the scene cannot carry, like a gang
## `faction` or a `contact` id.
static func spawn_npc(kind: StringName, position: Vector3, radius: float = 6.0,
		scene_path: String = "", model_path: String = "",
		route_path: NodePath = NodePath(), route_offset: float = 0.0,
		extra: Dictionary = {}) -> Node:
	if not _server_ready() or current._npc_spawner_full():
		return null
	if kind == &"base_cop":
		if scene_path.is_empty():
			scene_path = "res://scenes/npc/police_npc.tscn"
		if model_path.is_empty():
			model_path = "res://assets/Characters/Cop_Base.glb"
	elif kind == &"mafia":
		if scene_path.is_empty():
			scene_path = "res://scenes/npc/gang_npc.tscn"
		var uniform := GangCatalog.member_model(StringName(extra.get("faction", &"")))
		if not uniform.is_empty():
			model_path = uniform
		# Every crew spawn (missions, heist waves, turf, raids, hangouts,
		# gang fights) stands on the floor, not in it or over a hole.
		position = Npc.spawn_floor(position, current)
	elif kind == &"gang_contact":
		if scene_path.is_empty():
			scene_path = "res://scenes/npc/gang_contact_npc.tscn"
	elif model_path.is_empty() and scene_path.is_empty():
		model_path = CharacterVisual.random_model_path()
	# The people a job puts on the map (givers, marks, fares, buyers) too: they
	# run the same floor guard once spawned ([member Npc.floor_guarded]).
	if FLOOR_SPAWN_KINDS.has(kind) or scene_path == JobsCatalog.HIT_TARGET_SCENE:
		position = Npc.spawn_floor(position, current)
	var self_ref := current
	self_ref._next_id += 1
	var payload := {
		"kind": kind,
		"id": self_ref._next_id,
		"pos": position,
		"radius": radius,
		"scene": scene_path,
		"model": model_path,
	}
	for key: Variant in extra:
		payload[key] = extra[key]
	if not route_path.is_empty():
		payload["route"] = String(route_path)
		payload["offset"] = route_offset
		var route := self_ref.get_node_or_null(route_path)
		if route != null:
			payload["cull"] = float(route.get("cull_range"))
			payload["speed"] = float(route.get("walk_speed"))
			payload["loop"] = _flag(route.get("loop_path"), true)
			payload["ping"] = _flag(route.get("ping_pong"), false)
	return self_ref.npc_spawner.spawn(payload)


static func spawn_traffic(scene_path: String, position: Vector3, yaw: float,
		route_path: NodePath, route_offset: float, travel_dir: float = 1.0) -> Node:
	if not _server_ready() or scene_path.is_empty():
		return null
	var self_ref := current
	self_ref._next_id += 1
	var payload := {
		"kind": "traffic",
		"id": self_ref._next_id,
		"scene": scene_path,
		"pos": position,
		"yaw": yaw,
	}
	if not route_path.is_empty():
		payload["route"] = String(route_path)
		payload["offset"] = route_offset
		var route := self_ref.get_node_or_null(route_path)
		if route != null:
			payload["cull"] = float(route.get("cull_range"))
			payload["speed"] = float(route.get("cruise_speed"))
			payload["loop"] = _flag(route.get("loop_path"), true)
			payload["ping"] = _flag(route.get("ping_pong"), false)
			payload["dir"] = travel_dir
	payload["paint"] = Vehicle.random_paint_for_scene(scene_path)
	return self_ref.prop_spawner.spawn(payload)


static func spawn_saved_vehicle(scene_path: String, position: Vector3, yaw: float,
		spawn_id: int = -1, state: Variant = {}) -> Node:
	if not _server_ready() or scene_path.is_empty():
		return null
	var self_ref := current
	var id := self_ref._take_spawn_id(spawn_id)
	var payload := {
		"kind": "traffic",
		"id": id,
		"scene": scene_path,
		"pos": position,
		"yaw": yaw,
		"claimed": true,
	}
	var paint := ""
	if typeof(state) == TYPE_DICTIONARY:
		paint = str((state as Dictionary).get("paint", ""))
	if paint.is_empty():
		paint = Vehicle.random_paint_for_scene(scene_path)
	payload["paint"] = paint
	if typeof(state) == TYPE_DICTIONARY:
		payload["state"] = state
	return self_ref.prop_spawner.spawn(payload)


func _spawn_traffic_prop(data: Dictionary) -> Node:
	var scene_path := String(data.get("scene", ""))
	var packed := load(scene_path)
	if packed == null or not (packed is PackedScene):
		push_error("Traffic scene missing: %s" % scene_path)
		return null
	var node := (packed as PackedScene).instantiate() as Node3D
	if node == null:
		return null
	node.name = "tv_%d" % int(data.get("id", 0))
	var pos: Vector3 = data.get("pos", Vector3.ZERO)
	var yaw := float(data.get("yaw", 0.0))
	node.position = pos
	node.rotation.y = yaw
	var paint := str(data.get("paint", ""))
	if not paint.is_empty():
		node.set_meta(&"paint", paint)
	var claimed := bool(data.get("claimed", false))
	if claimed:
		if typeof(data.get("state", null)) == TYPE_DICTIONARY:
			node.set_meta(&"save_state", data["state"])
	else:
		node.set_meta(&"ambient_traffic", true)
		var route_path := NodePath(String(data.get("route", "")))
		if not route_path.is_empty():
			node.set_meta(&"traffic_route", route_path)
			node.set_meta(&"traffic_offset", float(data.get("offset", 0.0)))
			node.set_meta(&"traffic_cull", float(data.get("cull", 40.0)))
			node.set_meta(&"traffic_speed", float(data.get("speed", 8.0)))
			node.set_meta(&"traffic_loop", bool(data.get("loop", true)))
			node.set_meta(&"traffic_ping", bool(data.get("ping", true)))
			node.set_meta(&"traffic_dir", float(data.get("dir", 1.0)))
	node.tree_entered.connect(_place_traffic_at.bind(node, pos, yaw), CONNECT_ONE_SHOT)
	if not NetUtil.is_server(self):
		_keep_spawn_state(node)
	elif not claimed:
		NetInterest.adopt(node)
	return node


func _place_traffic_at(node: Node3D, pos: Vector3, yaw: float) -> void:
	if not is_instance_valid(node):
		return
	node.global_position = pos
	node.rotation.y = yaw
	if "net_position" in node:
		node.set("net_position", pos)
	if "net_yaw" in node:
		node.set("net_yaw", yaw)


func _play_place_fx(node: Node3D) -> void:
	if is_instance_valid(node):
		PlacementFx.play(node)


func _take_spawn_id(spawn_id: int) -> int:
	if spawn_id > 0:
		_next_id = maxi(_next_id, spawn_id)
		return spawn_id
	_next_id += 1
	return _next_id


## Debug builds, user arg `--debug-skip-ready=N`: the host ignores the next N
## requests to spawn a client ([method _on_peer_ready]).
var debug_skip_ready := 0


func _restore_saved_world() -> void:
	var t0 := Time.get_ticks_msec()
	SaveGame.restore_world()
	LoadTrace.stage("saved world restored", "%d ms" % (Time.get_ticks_msec() - t0))


func _drop_to_floor(from: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var params := PhysicsRayQueryParameters3D.create(
		from + Vector3.UP * 0.5, from - Vector3.UP * 6.0, 1 | 16)
	var hit := space.intersect_ray(params)
	if hit.is_empty():
		return from
	return (hit["position"] as Vector3) + Vector3.UP * 0.05


# --------------------------------------------------------------------------
# Players
# --------------------------------------------------------------------------

func _on_peer_ready(peer: int) -> void:
	if not NetUtil.is_server(self):
		return
	if players_root.has_node(str(peer)):
		return
	if debug_skip_ready > 0 and peer != _local_peer_id():
		# `--debug-skip-ready=N` (debug builds): a client's spawn that never
		# happens, to walk the joiner's ask-again and give-up paths.
		debug_skip_ready -= 1
		print("[World] debug: skipping peer %d's spawn (%d more)" % [peer, debug_skip_ready])
		return
	if _peer_needs_look(peer):
		_ask_for_character(peer)
		return
	_spawn_peer(peer)


## Server: ready peer [param peer] says its player never showed up
## ([method NetManager.nudge_host]). No body here: the spawn (or the request
## for a character) is made again. A body that exists here is left alone (a
## respawn on request would be a free teleport); the log says so and the
## peer gives up on its own.
func _on_peer_waiting(peer: int) -> void:
	if not NetUtil.is_server(self) or not _session_live or players_root == null:
		return
	if players_root.has_node(str(peer)):
		print("[World] peer %d waits for a body it already has here (the spawn did not build on its side)" % peer)
		return
	print("[World] peer %d has no body yet: %s" % [peer,
		"asking for its character again" if _peer_needs_look(peer) else "spawning it"])
	_on_peer_ready(peer)


func _peer_needs_look(peer: int) -> bool:
	if SaveGame == null or not SaveGame.enabled:
		return false
	var account := SaveGame.account_id_for(peer)
	var model := SaveGame.player_body_model(account)
	var look := SaveGame.player_appearance(account)
	if CharacterLook.is_custom_model(model) and not look.is_empty():
		return false
	if _look_cache.has(peer):
		var cached: Dictionary = _look_cache[peer]
		if CharacterLook.is_custom_model(String(cached.get("model", ""))) \
				and not String(cached.get("look", "")).is_empty():
			return false
	return true


func _ask_for_character(peer: int) -> void:
	if peer == _local_peer_id():
		_need_local_character = true
	if multiplayer.multiplayer_peer != null and peer != _local_peer_id():
		_look_asked[peer] = true
		_rpc_need_character.rpc_id(peer)


func needs_local_character() -> bool:
	return _need_local_character


@rpc("authority", "call_local", "reliable")
func _rpc_need_character() -> void:
	_need_local_character = true


## Creator confirm. The body is spawned (or respawned) with this look in the
## spawn packet so every peer sees the custom rig from the first frame.
## [param outfit]: the creator's starter pieces (comma-separated ids), worn
## once the body is up ([method Player.server_wear_starter]).
func submit_character_look(look: Dictionary, outfit: String = "") -> void:
	_need_local_character = false
	var json := CharacterLook.to_json(look)
	if NetUtil.is_server(self):
		_accept_character_look(_local_peer_id(), json, outfit)
		return
	_rpc_submit_character_look.rpc_id(NetUtil.SERVER_ID, json, outfit)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_submit_character_look(json: String, outfit: String) -> void:
	if not NetUtil.is_server(self):
		return
	if json.length() > 2048 or outfit.length() > 256:
		return
	# Only the answer to [method _ask_for_character]: sent again at will it
	# respawned the body at the spawn point (a teleport out of downed, an
	# arrest or a heist) and re-dressed the starter pieces.
	var sender := multiplayer.get_remote_sender_id()
	if not _look_asked.has(sender):
		return
	_look_asked.erase(sender)
	_accept_character_look(sender, json, outfit)


func _accept_character_look(peer: int, json: String, outfit: String = "") -> void:
	if peer <= 0:
		return
	if outfit.is_empty():
		_starter_outfits.erase(peer)
	else:
		_starter_outfits[peer] = outfit
	var clean := CharacterLook.to_json(CharacterLook.from_json(json))
	var model := CharacterLook.model_for(CharacterLook.from_json(clean))
	_store_look(peer, model, clean)
	if SaveGame != null:
		SaveGame.stash_player_look(SaveGame.account_id_for(peer), model, clean)
	if peer == _local_peer_id():
		_need_local_character = false
	var existing := players_root.get_node_or_null(str(peer)) as Player if players_root != null else null
	if existing != null:
		existing.body_model = model
		existing.appearance = clean
		_respawn_peer(peer)
		return
	_spawn_peer(peer)


## Server: the creator's starter pieces waiting for [param player]'s peer go
## on once ([method submit_character_look]).
func dress_starter(player: Player) -> void:
	if player == null or not _starter_outfits.has(player.peer_id):
		return
	player.server_wear_starter(String(_starter_outfits[player.peer_id]))
	_starter_outfits.erase(player.peer_id)


func _spawn_peer(peer: int) -> void:
	if not NetUtil.is_server(self) or players_root == null:
		return
	if players_root.has_node(str(peer)):
		return
	var spot := spawn_pose_for_peer(peer)
	var pos: Vector3 = spot["pos"]
	var yaw := float(spot["yaw"])
	var account := SaveGame.account_id_for(peer)
	print("[World] spawning player for peer %d (%s spawn at %s)" % [peer, spot["why"], pos])
	if peer == _local_peer_id():
		_need_local_character = false
	var model := SaveGame.player_body_model(account)
	var look := SaveGame.player_appearance(account)
	if _look_cache.has(peer):
		var cached: Dictionary = _look_cache[peer]
		if not String(cached.get("model", "")).is_empty():
			model = String(cached.get("model", ""))
		if not String(cached.get("look", "")).is_empty():
			look = String(cached.get("look", ""))
	var node := player_spawner.spawn({
		"peer": peer,
		"pos": pos,
		"yaw": yaw,
		"name": _spawn_display_name(peer),
		"model": model,
		"look": look,
	}) as Player
	SaveGame.apply_to_player(node)
	if node != null:
		_store_look(node.peer_id, node.body_model, node.appearance)
		dress_starter(node)
	_push_looks_to_peer(peer)
	var gone := removed_scene_prop_paths()
	if not gone.is_empty() and multiplayer.multiplayer_peer != null \
			and peer != multiplayer.get_unique_id():
		_rpc_sync_removed_scene_props.rpc_id(peer, Array(gone))
	_sync_moved_to(peer)


func _respawn_peer(peer: int) -> void:
	if not NetUtil.is_server(self) or players_root == null:
		return
	var node := players_root.get_node_or_null(str(peer)) as Player
	if node == null:
		_spawn_peer(peer)
		return
	if SaveGame != null:
		SaveGame.capture_peer(peer)
	node.name = "%d_old" % peer
	node.queue_free()
	await node.tree_exited
	_spawn_peer(peer)


func _on_peer_left(peer: int) -> void:
	if not NetUtil.is_server(self):
		return
	_look_cache.erase(peer)
	_starter_outfits.erase(peer)
	_look_asked.erase(peer)
	_view_scales.erase(peer)
	# A car they sat in: off its seats, a driver's back to the host.
	for car: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		if car is Vehicle:
			(car as Vehicle).server_release_peer(peer)
	var node := players_root.get_node_or_null(str(peer))
	if node != null:
		node.queue_free()


## Creator confirm. WorldRuntime owns the RPC so it still arrives when the
## remote player node is not on the tree yet (everyone customizing at once).
func broadcast_character_look(player: Player) -> void:
	if player == null:
		return
	_store_look(player.peer_id, player.body_model, player.appearance)
	player.refresh_character_visuals()
	if multiplayer.multiplayer_peer != null:
		_rpc_sync_look.rpc(player.peer_id, player.body_model, player.appearance)


func apply_cached_look(player: Player) -> void:
	if player == null or not _look_cache.has(player.peer_id):
		return
	var cached: Dictionary = _look_cache[player.peer_id]
	_apply_look_to_player(player.peer_id, String(cached.get("model", "")),
		String(cached.get("look", "")))


func _push_looks_to_peer(to_peer: int) -> void:
	if multiplayer.multiplayer_peer == null or to_peer <= 0:
		return
	if to_peer == _local_peer_id():
		return
	var sent: Dictionary = {}
	for key: Variant in _look_cache:
		var peer := int(key)
		var cached: Dictionary = _look_cache[key]
		var model := String(cached.get("model", ""))
		var look := String(cached.get("look", ""))
		if model.is_empty() and look.is_empty():
			continue
		_rpc_sync_look.rpc_id(to_peer, peer, model, look)
		sent[peer] = true
	if players_root == null:
		return
	for child: Node in players_root.get_children():
		var other := child as Player
		if other == null or sent.has(other.peer_id):
			continue
		if other.body_model.is_empty() and other.appearance.is_empty():
			continue
		_rpc_sync_look.rpc_id(to_peer, other.peer_id, other.body_model, other.appearance)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_sync_look(peer: int, model: String, json: String) -> void:
	if not NetUtil.from_server(self):
		return
	_store_look(peer, model, json)
	_apply_look_to_player(peer, model, json)


func _store_look(peer: int, model: String, json: String) -> void:
	if peer <= 0:
		return
	_look_cache[peer] = {"model": model, "look": json}


func _apply_look_to_player(peer: int, model: String, json: String) -> void:
	if players_root == null:
		return
	var node := players_root.get_node_or_null(str(peer)) as Player
	if node != null:
		node.apply_replicated_look(model, json)


func local_player() -> Player:
	return get_tree().get_first_node_in_group(&"local_player") as Player


func _spawn_display_name(peer: int) -> String:
	var live := String(Net.peer_name(peer)).strip_edges()
	if live != "" and not live.begins_with("Peer "):
		return live.substr(0, 24)
	var saved := SaveGame.player_display_name(SaveGame.account_id_for(peer))
	return saved if saved != "" else "Tenant"


# --------------------------------------------------------------------------
# Starting loot
# --------------------------------------------------------------------------

func _scatter_loot() -> void:
	var pool: Array[StringName] = [
		&"metal_scrap", &"gear", &"screw_bag", &"plastic_shard",
		&"electrical_component", &"battery", &"glass_pane",
		&"stale_bread",
	]
	for i in scatter_count:
		var id := pool[randi() % pool.size()]
		var angle := randf() * TAU
		var dist := randf_range(2.0, 9.0)
		var point := Vector3(cos(angle) * dist, 1.5, sin(angle) * dist)
		spawn_pickup(id, randi_range(1, 4), point)
