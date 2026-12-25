extends Node3D

## Scene wrapper around a door mesh.
## Swing doors rotate on E. Slide-up doors lift in place. Sectional garage
## doors run their slab as a chain of panels up and back on a curved track
## ([SectionalDoor]). A child cylinder
## (metal latch) turns first, then the panel moves. Players never lock a
## door by hand: a lock comes from the scene ([member start_locked], a
## [DrillSocket], [member lockpick_only]) or from the game (properties, heist
## restores), and opens by drill, lockpick or the inside thumb-turn.
##
## Cops and Harbour Boys who are chasing a player call [method request_breach]
## when this door is shut across their way in. Three ticks play at the door,
## then it unlocks and opens.

const GROUP := &"swing_door"
## A door [method is_store_door] found to be no shop's is looked at again
## after this long (ms): a vendor placed later still counts.
const STORE_RECHECK_MSEC := 30000
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## How open the panel must be before someone can walk through.
const PASSAGE_OPEN := 0.8
const BREACH_TICKS := 3
const BREACH_GAP := 0.5
## Metres in front of the shut panel to stand while breaching.
const APPROACH_DISTANCE := 1.1
## A chase line this far to the side of the slab still counts as "this door".
const LATERAL_SLACK := 6.0

const ANIM_SECONDS := 0.35
## Door_Open.mp3 ([constant Sfx] `door_open`) carries this far; peers past it
## skip the player entirely.
const OPEN_SOUND_RANGE := 30.0
## SECTIONAL: Garage_Door.MP3 ([constant Sfx] `garage_door`) from the middle
## of the opening, on every open and shut. Carries a bit further than a swing
## door; peers past it skip the player.
const GARAGE_SOUND_RANGE := 40.0
const GARAGE_SOUND_UNIT := 8.0
const PANEL_NAMES: Array[String] = ["basedoor_apt", "basedoor", "door_apt"]

enum Motion {
	SWING,
	SLIDE_UP,
	## Roller shutter: the slab gathers into its top edge as it opens, so it
	## never rises past the lintel.
	ROLL_UP,
	## Sectional garage door: horizontal panels on a track up the opening,
	## round a rounded corner and back under the ceiling ([SectionalDoor]).
	SECTIONAL,
}

@export var display_name: String = "Apartment Door"
## Locked when the scene loads. Pair with a [DrillSocket] or
## [member lockpick_only], or nothing in the game can open it.
@export var start_locked: bool = false:
	set(value):
		start_locked = value
		locked = value
		if is_node_ready():
			_refresh_verb()
@export var open_degrees: float = 90.0
@export var hinge_axis: Vector3 = Vector3.UP
@export var model_path: NodePath = ^"Model"
## Optional extra mesh names to search (cleaned, lower-case, no -col suffix).
## Empty = the apartment BaseDoor_Apt names.
@export var panel_names: PackedStringArray = PackedStringArray()
## Swing from the panel's placed closed pose. Leave on so a door rotated in
## the world opens from that heading instead of a baked identity yaw.
@export var use_placed_rest: bool = true
## SWING doors: a lever handle on both faces at the handle edge ([DoorHandle]),
## turning as the door opens and bouncing when it is locked.
@export var door_handles: bool = true
## Handle height up the leaf, in the leaf model's units. 0 = [constant
## DoorLeaf.KNOB_RISE] metres. Set it where the leaf's texture paints a lever
## (BaseDoor_Apt), so the turning one covers it.
@export var handle_height: float = 0.0
## The leaf models its own fixed knob or lever (kit doorWood leaves): take it
## off so only the turning handle is left.
@export var strip_leaf_handle: bool = false
## SWING, plain room / street doors: E and the hint cover the whole leaf
## ([method DoorLeaf.door_box]: the panel's bounds, riding it as it swings;
## the hint sits in the leaf's middle). Off = the handle-edge strip only
## ([method DoorLeaf.knob_box]; vault doors).
@export var whole_leaf_e: bool = false

@export_group("Motion")
@export var motion: Motion = Motion.SWING
## Seconds to travel from shut to open. Swing doors stay snappy; warehouse
## doors should be slower.
@export var anim_seconds: float = ANIM_SECONDS
## Metres the panel rises when [member motion] is SLIDE_UP. 0 = mesh height.
@export var open_height: float = 0.0
## Share of the slab still showing under the lintel when a ROLL_UP door is open.
@export_range(0.02, 1.0) var roll_keep: float = 0.08

@export_group("Sectional")
## SECTIONAL: hinge heights between panels as fractions of the slab (set them
## on the texture's seams). Empty = even panels about [member section_height].
@export var section_cuts: PackedFloat32Array = PackedFloat32Array()
## SECTIONAL: panel height in the door model's units when no cuts are set.
@export var section_height: float = 0.35
## SECTIONAL: the track's rounded corner, in the door model's units. Rooms
## with little ceiling over the door start shut with a tighter bend.
@export var track_radius: float = 0.45
## SECTIONAL: how far the overhead track runs into the room, in the door
## model's units. 0 = halfway to the back wall of the [BuildingInterior],
## at least the door's height, always short of the wall.
@export var track_length: float = 0.0
## SECTIONAL: draw the two rails the panels run in.
@export var track_rails: bool = true

## Swing doors shut themselves [constant DoorLeaf.AUTO_CLOSE_SECONDS] after
## they open, unless someone stands in the doorway; the lock stays as it was
## (a picked lock stays unlocked). Roller and slide-up doors (garages, warehouses)
## never do: cars drive through them. A door of the heist running now
## ([method heist_holds_open]) never does either: it stays as the crew left it
## until the run ends and [method HeistSite.reset_area] shuts and relocks it.
@export var auto_close: bool = true
## Store doors (public shops and the crew's own: a Turf business, or a
## `*_vendor` shopkeeper inside, [method is_store_door]) stay where the
## player leaves them: no auto-close, and an NPC walking through only shuts
## one it opened itself. Auto finds it from the building; Yes / No force it.
@export_enum("Auto", "Yes", "No") var store_door: int = 0
## Open when the scene loads (the salvage yard's roller door stands open for
## business). Every peer starts from it; the server's state still rules after
## that (late joiners ask for it), and a start-open door is never locked.
## Auto-close is not armed by it; once someone shuts and reopens a SWING door
## the usual [member auto_close] applies again.
@export var start_open: bool = false

@export_group("Inside")
## Overlap the room behind the door. Anyone standing in it can still open a
## door the Family or a property would keep shut, so nobody is locked in.
@export var interior_area_path: NodePath = NodePath()

@export_group("Pair")
## The other leaf of a double door (another swing door). On the server,
## opening, shutting, locking or unlocking either leaf does the same to the
## other ([method _sync_pair]); each leaf still replicates its own state and
## answers late joiners like a single door. A leaf whose pair is its parent
## door takes that door's name and lock settings ([method _adopt_pair]).
@export var pair_path: NodePath = NodePath()

@export_group("Family")
## When set, the door stays shut until the household has this contact's lead
## (Tino introducing Zakaria at Soldier). Empty = no rank gate.
@export var require_contact: StringName = &""
@export var locked_rank_message: String = "The Family hasn't sent you here yet."
## Household real-estate id. Empty = look at a sibling [ApartmentZone], then
## allow. Unowned pads cannot be opened, picked or drilled.
@export var property_id: StringName = &""
@export var locked_property_message: String = "Not yours. Buy it in the Mission Planner."

@export_group("Latch")
## Optional crank / lock cylinder that turns before the panel swings or lifts.
## Only used when [member latch_path] or [member latch_names] is set. Apartment
## doors leave both empty so they just swing from their placed rest.
@export var latch_path: NodePath
@export var latch_names: PackedStringArray = PackedStringArray()
@export var latch_degrees: float = 180.0
@export var latch_axis: Vector3 = Vector3.UP
## Seconds to spin the cylinder before the door starts moving.
@export var latch_seconds: float = 0.55

@export_group("Drill")
## Seconds a planted drill must run before this door unlocks. Copied onto
## a child [DrillSocket] so each door can take a different amount of time.
@export var drill_seconds: float = 90.0

@export_group("Lockpick")
## Locked until someone finishes the lockpick minigame. Pair with
## [member start_locked], or leave that off — this flag still loads the door
## locked.
@export var lockpick_only: bool = false
## Pin hits required. 0 = use the held pick's door difficulty (6 basic / 3
## advanced). Raise this on a specific instance to make that lock harder.
@export_range(0, 16) var lockpick_stages_override: int = 0
## Heist this lock belongs to ([member HeistSite.site_id]). Its lockpick and
## drill only work while that heist runs. Empty = auto: a door inside a
## [HeistSite]'s building scene belongs to that site.
@export var heist_site_id: StringName = &""

const HEIST_LOCKED_MESSAGE := "Plan this job in the Mission Planner"
## Metres off the shut panel at which [method room_spot] asks the building
## hollow which side is in.
const ROOM_PROBE := 0.8

## Lockpick sessions are dropped after this long without an unlock.
const PICK_TIMEOUT_MSEC := 60000

## Server: door -> [peer, started msec, crime] for every lock being picked
## right now. Residents and cops watch this; cops only mind a `crime` pick
## ([method pick_is_crime], fixed when the pick starts).
static var _picking: Dictionary = {}

var is_open := false
var locked := false
var _heist_site_resolved := false
## [method _door_plane] read off the shut panel, in this door's own space
## ({center, axis}), so it holds however the building is turned or moved.
var _rest_plane: Dictionary = {}

var _panel: Node3D
var _breaching := false
var _breach_played := 0
var _breach_wait := 0.0
var _breach_from := Vector3.ZERO
var _latch: Node3D
var _rest: Basis = Basis.IDENTITY
var _rest_origin: Vector3 = Vector3.ZERO
var _latch_rest: Basis = Basis.IDENTITY
var _slide_height := 0.0
## ROLL_UP: the visual mesh inside the panel body, and its rest transform.
var _roll_mesh: MeshInstance3D
var _roll_rest := Transform3D.IDENTITY
## SECTIONAL: the panel chain beside the slab mesh.
var _sectional: SectionalDoor
var _amount := 0.0
var _latch_amount := 0.0
var _open_sign := 1.0
var _interact: Interactable
## SWING: the E volume's box in panel space: the whole leaf with
## [member whole_leaf_e] ([method DoorLeaf.door_box]), else the handle edge
## ([method DoorLeaf.knob_box]). Empty for roller / slide-up doors.
var _knob := AABB()
var _knob_shape: CollisionShape3D
## SWING: the [DoorHandle] node that turns both levers. Null without handles.
var _handle: Node3D
## Server: bumped on every state change, so a pending auto-close from an
## older opening drops.
var _close_gen := 0
## Server: the open state now came from [method npc_open] (an NPC opened a
## shut door), so that NPC may shut it again on a store door.
var _npc_opened := false
## Server: [method is_store_door] once found true (a shop stays a shop).
var _store_found := false
## [method is_store_door] last came out false at this tick (msec), or -1.
var _store_missed_at := -1
## Authored physics layer of the moving panel. Restored only when the slab is
## fully shut so a swinging or open door cannot shove NPCs.
var _panel_layer := 1
## The panel's own mask while shut; it is cleared while not shut.
var _panel_mask := 1
## SECTIONAL: the garage door sound of the run now going, if any.
var _garage_sound: AudioStreamPlayer3D
## Client: a state reached this peer already. The first one is the late-join
## catch-up ([method _rpc_sync_please]) and stays quiet.
var _state_heard := false


func _ready() -> void:
	add_to_group(GROUP)
	if property_id != &"" and not Engine.is_editor_hint():
		_release_copied_listing()
	_drop_spare_leaves()
	locked = start_locked or lockpick_only
	if start_open:
		is_open = true
		locked = false
	# Wrapping the panel reparents nodes. That cannot run while the scene is
	# still adding children (Zakaria, industrial door, etc.).
	call_deferred("_bind_panel")


## A door that hangs its own leaf in the kit doorWood frame (kit_door_zakaria:
## the Zakaria leaf) used to keep the frame's white kit leaf, only hidden. It
## has no collision, and it stood in the doorway once the real leaf swung
## open (the Sewer Stash's inner door). Any kit leaf that is not this door's
## panel goes.
func _drop_spare_leaves() -> void:
	if panel_names.is_empty():
		return
	var model := get_node_or_null(model_path)
	if model == null:
		return
	for node: Node in model.find_children("doorWood*_001", "MeshInstance3D", true, false):
		if not _matches_panel(node.name):
			node.get_parent().remove_child(node)
			node.free()


func _bind_panel() -> void:
	if not is_inside_tree() or _panel != null:
		return
	_adopt_pair()
	_panel = _find_panel()
	if _panel == null:
		push_warning("SwingDoor: no BaseDoor_Apt mesh under %s" % get_path())
		return
	var rest_from := _panel
	if rest_from is MeshInstance3D and rest_from.get_parent() is StaticBody3D:
		rest_from = rest_from.get_parent() as Node3D
	var rest_xf := rest_from.transform
	_panel = _as_animatable(_panel)
	if _panel == null:
		push_warning("SwingDoor: could not bind panel under %s" % get_path())
		return
	_capture_rest(rest_xf)
	_slide_height = open_height if open_height > 0.001 else _mesh_height(_panel)
	if motion == Motion.ROLL_UP:
		_roll_mesh = _first_mesh(_panel)
		if _roll_mesh != null:
			_roll_rest = _roll_mesh.transform
	elif motion == Motion.SECTIONAL:
		_sectional = SectionalDoor.attach(self, _panel as CollisionObject3D, _first_mesh(_panel),
			section_cuts, section_height, track_radius, track_length, track_rails)
	_bind_latch()
	_make_interactable()
	_refresh_verb()
	_bind_interior()
	_bind_drill_socket()
	_remember_panel_layer()
	# State can arrive (or a late joiner ask) before the mesh is wrapped.
	if is_open and is_zero_approx(_amount):
		_amount = 1.0
		_latch_amount = 1.0
	_apply_panel_pose()
	# Swung, slid and rolled in physics ticks: drawn interpolated (see
	# PhysicsUtil), from where it rests now.
	PhysicsUtil.interpolate(_panel)
	if _has_latch():
		PhysicsUtil.interpolate(_latch)
	_apply_panel_collision()
	set_physics_process(true)
	if not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_rpc_sync_please.rpc_id(NetUtil.SERVER_ID)


## Sleeps whenever nothing needs a tick. [method _sync_state],
## [method request_breach] wake it again.
func _physics_process(delta: float) -> void:
	if NetUtil.is_server(self):
		_tick_breach(delta)
	var moving := false
	if _panel != null:
		moving = _tick_motion(delta)
		if moving:
			_apply_panel_pose()
		_apply_panel_collision()
	if not (_breaching or moving):
		set_physics_process(false)


func get_prompt(player: Node) -> String:
	return String(_prompt_state(player)[0])


## True while the prompt only says why the door won't open (not yours, the
## Family's, heist not planned, needs a tool): the tooltip shows no key.
func prompt_is_info(player: Node) -> bool:
	return bool(_prompt_state(player)[1])


## [prompt text, info only].
func _prompt_state(player: Node) -> Array:
	var who := player if player != null else _local_player()
	if not _property_allows() and not _inside_property(who):
		return [locked_property_message, true]
	if not _family_allows() and not _player_is_inside(who):
		return [locked_rank_message, true]
	if locked and opens_from_inside(who):
		return ["Open %s" % display_name, false]
	if locked:
		if (_uses_lockpick() or _uses_drill()) and not _heist_allows():
			return [HEIST_LOCKED_MESSAGE, true]
		if _uses_lockpick() and _job_door_of_other(who as Player):
			return [Jobs.NOT_YOUR_DOOR, true]
		if _uses_lockpick():
			if has_lockpick(who as Player):
				return ["Lockpick %s" % display_name, false]
			if _uses_drill():
				return ["Needs a drill or a lockpick", true]
			return ["Needs a lockpick", true]
		if _uses_drill():
			return ["Needs a drill", true]
		return ["Locked", true]
	if is_open:
		return ["Close %s" % display_name, false]
	return ["Open %s" % display_name, false]


func _family_allows() -> bool:
	if require_contact == &"":
		return true
	if Gangs == null:
		return false
	return Gangs.contact_unlocked(require_contact)


func _resolved_property_id() -> StringName:
	if property_id != &"":
		return property_id
	var host := get_parent()
	if host == null:
		return &""
	for child: Node in host.get_children():
		var zone := child as ApartmentZone
		if zone != null and zone.property_id != &"":
			return zone.property_id
	var node: Node = host
	while node != null:
		var zone := node as ApartmentZone
		if zone != null and zone.property_id != &"":
			return zone.property_id
		node = node.get_parent()
	return &""


## A copy of a garage scene that is not the listing itself: on a world with
## [member WorldRuntime.listing_doors_strict], its door takes the listing its
## own building is on this world ([method RealEstate.listing_holding]), else
## drops the id (an ownerless lock-up).
func _release_copied_listing() -> void:
	var world := WorldRuntime.current
	if world == null or not world.listing_doors_strict or RealEstate == null:
		return
	var entry := RealEstate.row(property_id)
	if entry.is_empty():
		# A catalog listing this world does not sell: never a locked door.
		if not HeistCatalog.catalog_property(property_id).is_empty():
			property_id = RealEstate.listing_holding(self)
		return
	if String(entry.get("building", "")).is_empty():
		return
	var home := RealEstate.property_building(property_id)
	if home == null or not home.is_ancestor_of(self):
		property_id = RealEstate.listing_holding(self)


func _property_allows() -> bool:
	var id := _resolved_property_id()
	if id == &"":
		return true
	return GameState != null and GameState.owns_property(id)


func server_toggle_open(player: Node) -> void:
	if not NetUtil.is_server(self):
		return
	if not _property_allows() and not _inside_property(player):
		_tell(player, locked_property_message, UIManager.ToastKind.WARN)
		_jiggle_handle()
		return
	if not _family_allows() and not _player_is_inside(player):
		_tell(player, locked_rank_message, UIManager.ToastKind.WARN)
		_jiggle_handle()
		return
	if locked:
		if opens_from_inside(player):
			_thumb_turn(player)
			return
		# TRANSLATORS: a locked door. The same line is the reason a feature is still locked, so pick a word that fits both.
		_tell(player, "Locked.", UIManager.ToastKind.WARN)
		_jiggle_handle()
		return
	var next := not is_open
	if next and motion == Motion.SWING:
		_open_sign = _sign_away_from(player)
	_sync_state.rpc(next, locked, _open_sign)
	if next:
		_emit_open_sound()


## Shut the panel and put the lock back to its authored state.
func restore_closed() -> void:
	if not NetUtil.is_server(self):
		return
	_breaching = false
	_breach_played = 0
	_breach_wait = 0.0
	var lock_again := start_locked or lockpick_only
	if multiplayer.multiplayer_peer == null:
		_sync_state(false, lock_again, _open_sign)
		return
	_sync_state.rpc(false, lock_again, _open_sign)


## True while the panel still fills the doorway.
func blocks_passage() -> bool:
	return _amount < PASSAGE_OPEN


func passage_center() -> Vector3:
	var frame := _passage_frame()
	if frame.is_empty():
		return global_position
	return frame["center"]


func passage_normal() -> Vector3:
	var frame := _passage_frame()
	if frame.is_empty():
		return Vector3.ZERO
	return frame["normal"]


## Half the shut slab's width along the wall. 0 before the panel is bound.
func passage_half_width() -> float:
	var frame := _passage_frame()
	if frame.is_empty():
		return 0.0
	return frame["half_w"]


## The moving panel body. [NpcNav] leaves it out of the navmesh bake (it may
## be open or raised at bake time) and bakes the shut slab in its place.
func nav_panel() -> CollisionObject3D:
	return _panel as CollisionObject3D


## Stand-off on [param from]'s side of the shut doorway.
func approach_point(from: Vector3) -> Vector3:
	var center := passage_center()
	var normal := passage_normal()
	if normal.length_squared() < 0.01:
		normal = global_basis.z
		normal.y = 0.0
		if normal.length_squared() < 0.01:
			normal = Vector3.FORWARD
		normal = normal.normalized()
	var side := signf(normal.dot(from - center))
	if absf(side) < 0.05:
		side = 1.0
	var point := center + normal * side * APPROACH_DISTANCE
	point.y = from.y
	return point


## The shut slab sits between [param from] and [param to], close enough to the
## line that this is the door in the way (not one down the hall).
func separates(from: Vector3, to: Vector3, lateral_slack: float = LATERAL_SLACK) -> bool:
	if not blocks_passage():
		return false
	var frame := _passage_frame()
	if frame.is_empty():
		return false
	var center: Vector3 = frame["center"]
	var normal: Vector3 = frame["normal"]
	var half_w: float = frame["half_w"]
	var from_side := normal.dot(from - center)
	var to_side := normal.dot(to - center)
	# Same side of the door, or both standing in the plane.
	if from_side * to_side > 0.0:
		return false
	var denom := from_side - to_side
	if absf(denom) < 0.001:
		return false
	var t := from_side / denom
	if t < -0.02 or t > 1.02:
		return false
	var hit := from.lerp(to, clampf(t, 0.0, 1.0))
	if Vector2(hit.x - center.x, hit.z - center.z).length() > half_w + lateral_slack:
		return false
	if absf(hit.y - center.y) > 2.6:
		return false
	return true


## Nearest shut door between [param from] and [param to], within [param max_dist]
## of [param from]. Empty when the way is clear.
static func between(from: Vector3, to: Vector3, max_dist: float) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var best: Node = null
	var best_d := max_dist
	for node: Node in tree.get_nodes_in_group(GROUP):
		if not node.has_method("separates") or not node.call("separates", from, to):
			continue
		var center: Vector3 = node.call("passage_center")
		var dist := Vector2(center.x - from.x, center.z - from.z).length()
		if dist >= best_d:
			continue
		best_d = dist
		best = node
	return best


## Server. Three warning ticks, then the lock gives and the panel opens
## away from [param from]. A second caller joins the breach already running.
func request_breach(from: Vector3) -> void:
	if not NetUtil.is_server(self) or _breaching or is_open or not blocks_passage():
		return
	_breaching = true
	_breach_played = 0
	_breach_wait = 0.0
	_breach_from = from
	set_physics_process(true)


func _tick_breach(delta: float) -> void:
	if not _breaching:
		return
	# The player opened it themselves. Drop the countdown.
	if is_open:
		_breaching = false
		return
	_breach_wait -= delta
	if _breach_wait > 0.0:
		return
	if _breach_played < BREACH_TICKS:
		_breach_played += 1
		_emit_breach_tick(_breach_played)
		_breach_wait = BREACH_GAP
		return
	_breaching = false
	_force_open(_breach_from)


## Server: one breach hit on the door, heard by everyone (a flat raid's
## drill, see [method Turf.server_start_raid]).
func server_knock(index: int = 1) -> void:
	if NetUtil.is_server(self):
		_emit_breach_tick(index)


## Server: the lock gives and the panel swings away from [param from].
func server_force_open(from: Vector3) -> void:
	if not NetUtil.is_server(self) or is_open:
		return
	_stop_picking()
	_breaching = false
	_force_open(from)


func _force_open(from: Vector3) -> void:
	var sign := _sign_away_from_point(from)
	if multiplayer.multiplayer_peer == null:
		_sync_state(true, false, sign)
		_play_breach_open()
		return
	_sync_state.rpc(true, false, sign)
	_rpc_breach_open.rpc()


func _emit_breach_tick(index: int) -> void:
	if multiplayer.multiplayer_peer == null:
		_play_breach_tick(index)
		return
	_rpc_breach_tick.rpc(index)


@rpc("authority", "call_local", "reliable")
func _rpc_breach_tick(index: int) -> void:
	_play_breach_tick(index)


@rpc("authority", "call_local", "reliable")
func _rpc_breach_open() -> void:
	_play_breach_open()


func _play_breach_tick(_index: int) -> void:
	Sfx.play_at(&"door_hit", self, -2.0, randf_range(0.94, 1.08), 48.0, 14.0)


func _play_breach_open() -> void:
	Sfx.play_at(&"breached_door", self, -1.0, 1.0, 48.0, 14.0)


## Server: a swing door was opened on purpose (a player's E, a resident's key).
## Its own RPC, not [method _sync_state], so late-join state replies and
## breaches (they bang instead) stay quiet. Slide-up and roller doors are silent.
func _emit_open_sound() -> void:
	if motion != Motion.SWING:
		return
	if multiplayer.multiplayer_peer == null:
		_play_open_sound()
		return
	_rpc_open_sound.rpc()


@rpc("authority", "call_local", "reliable")
func _rpc_open_sound() -> void:
	_play_open_sound()


## Every peer: a garage door started opening or shutting. A run reversed
## midway cuts the old sound and starts its own from the top.
func _play_garage_sound() -> void:
	if _garage_sound != null and is_instance_valid(_garage_sound):
		_garage_sound.stop()
		_garage_sound.queue_free()
	_garage_sound = null
	if not is_inside_tree():
		return
	var at := passage_center()
	var cam := get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_squared_to(at) \
			> GARAGE_SOUND_RANGE * GARAGE_SOUND_RANGE:
		return
	_garage_sound = Sfx.play_at(&"garage_door", self, -4.0, randf_range(0.97, 1.03),
		GARAGE_SOUND_RANGE, GARAGE_SOUND_UNIT)
	if _garage_sound != null:
		_garage_sound.name = "GarageSound"
		_garage_sound.global_position = at


## Server: someone tried this door and it stayed shut (locked, not theirs,
## heist not planned): every peer sees the handle bounce.
func _jiggle_handle() -> void:
	if _handle == null or is_open:
		return
	if multiplayer.multiplayer_peer == null:
		DoorHandle.play_jiggle(_handle)
		return
	_rpc_handle_jiggle.rpc()


@rpc("authority", "call_local", "unreliable")
func _rpc_handle_jiggle() -> void:
	DoorHandle.play_jiggle(_handle)


## Every peer: Door_Open.mp3 from the panel, only when this peer's camera is
## within [constant OPEN_SOUND_RANGE].
func _play_open_sound() -> void:
	var at: Node3D = _panel if _panel != null and _panel.is_inside_tree() else self
	if not at.is_inside_tree():
		return
	var cam := get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_squared_to(at.global_position) \
			> OPEN_SOUND_RANGE * OPEN_SOUND_RANGE:
		return
	Sfx.play_at(&"door_open", at, -4.0, randf_range(0.95, 1.05), OPEN_SOUND_RANGE, 6.0)


func _passage_frame() -> Dictionary:
	if _panel == null:
		return {}
	var mesh := _first_mesh(_panel)
	var parent := _panel.get_parent() as Node3D
	if parent == null:
		return {}
	var box_xf := Transform3D.IDENTITY
	var ext := Vector3(0.5, 1.1, 0.06)
	var center_in_panel := Vector3(0.0, 1.0, 0.0)
	if mesh != null and mesh.mesh != null:
		var aabb := mesh.mesh.get_aabb()
		ext = aabb.size * 0.5
		if mesh == _panel:
			center_in_panel = aabb.get_center()
		else:
			box_xf = mesh.transform
			center_in_panel = box_xf * aabb.get_center()
	var rest_xf := Transform3D(_rest, _rest_origin)
	var center: Vector3 = parent.global_transform * (rest_xf * center_in_panel)
	var rest_basis := parent.global_basis * _rest * box_xf.basis
	var span_x := rest_basis.x * ext.x
	var span_z := rest_basis.z * ext.z
	span_x.y = 0.0
	span_z.y = 0.0
	var across := span_x if span_x.length_squared() >= span_z.length_squared() else span_z
	var half_w := across.length()
	if half_w < 0.15:
		half_w = 0.5
		across = parent.global_basis.x
		across.y = 0.0
	if across.length_squared() < 0.0001:
		return {}
	var normal := across.normalized().cross(Vector3.UP).normalized()
	if normal.length_squared() < 0.01:
		return {}
	return {"center": center, "normal": normal, "half_w": half_w}


@rpc("any_peer", "call_remote", "reliable")
func _rpc_sync_please() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer == 0:
		return
	_sync_state.rpc_id(peer, is_open, locked, _open_sign)


@rpc("authority", "call_local", "reliable")
func _sync_state(open: bool, is_locked: bool, sign: float) -> void:
	if open and not is_open:
		DoorHandle.play_turn(_handle)
	if open != is_open and motion == Motion.SECTIONAL and (_state_heard or NetUtil.is_server(self)):
		_play_garage_sound()
	_state_heard = true
	is_open = open
	locked = is_locked
	_open_sign = sign
	_refresh_verb()
	_apply_panel_collision()
	NpcNav.door_changed(self)
	set_physics_process(true)
	if NetUtil.is_server(self):
		_arm_auto_close()
		_sync_pair()
	if _panel == null:
		return
	var target := 1.0 if is_open else 0.0
	if is_equal_approx(_amount, target):
		_apply_panel_pose()


## Server: every state change drops the pending close; a door left open
## starts a new [constant DoorLeaf.AUTO_CLOSE_SECONDS] wait.
func _arm_auto_close() -> void:
	_close_gen += 1
	if is_open and _auto_closes():
		DoorLeaf.after(self, DoorLeaf.AUTO_CLOSE_SECONDS, _auto_close.bind(_close_gen))


## The other leaf of this double door ([member pair_path]), or null.
func pair_leaf() -> Node3D:
	if pair_path.is_empty() or not is_inside_tree():
		return null
	var other := get_node_or_null(pair_path) as Node3D
	if other == null or other == self or other.get_script() != get_script():
		return null
	return other


## Server: the other leaf follows this one's open and lock state. Opening, it
## swings to the side this leaf swings to. The other leaf's own sync finds
## both the same and stops there.
func _sync_pair() -> void:
	var other := pair_leaf()
	if other == null or (bool(other.get(&"is_open")) == is_open and bool(other.get(&"locked")) == locked):
		return
	var sign := float(other.get(&"_open_sign"))
	if is_open and not bool(other.get(&"is_open")) and motion == Motion.SWING:
		sign = float(other.call(&"_sign_like", self))
	other.call(&"_set_state", is_open, locked, sign)


## The swing sign that takes this leaf to the same side of the doorway as
## [param leader]'s open leaf.
func _sign_like(leader: Node3D) -> float:
	var plane: Dictionary = leader.call(&"_door_plane")
	var mine := _door_plane()
	var lead_mid: Vector3 = leader.call(&"_open_middle", float(leader.get(&"_open_sign")))
	if plane.is_empty() or mine.is_empty() or lead_mid == Vector3.INF:
		return _open_sign
	var normal: Vector3 = plane["normal"]
	var into := normal * normal.dot(lead_mid - (plane["center"] as Vector3))
	for sign: float in [1.0, -1.0]:
		var mid := _open_middle(sign)
		if mid != Vector3.INF and (mid - (mine["center"] as Vector3)).dot(into) > 0.0:
			return sign
	return _open_sign


## World point the middle of the leaf reaches swung fully open with [param sign].
func _open_middle(sign: float) -> Vector3:
	if _panel == null:
		return Vector3.INF
	var mesh := _first_mesh(_panel)
	var parent := _panel.get_parent() as Node3D
	if mesh == null or mesh.mesh == null or parent == null:
		return Vector3.INF
	var in_panel := _panel.global_transform.affine_inverse() * mesh.global_transform
	var yaw := Basis(hinge_axis.normalized(), deg_to_rad(open_degrees) * sign)
	return parent.global_transform * Transform3D(_rest * yaw, _rest_origin) * in_panel \
		* mesh.mesh.get_aabb().get_center()


## Settings a world sets on a door instance's root only: the second leaf of a
## double door (its pair is its parent) takes them from that leaf.
const PAIR_COPIED: Array[StringName] = [&"display_name", &"start_locked", &"lockpick_only",
	&"lockpick_stages_override", &"heist_site_id", &"require_contact", &"locked_rank_message",
	&"locked_property_message", &"auto_close", &"start_open", &"drill_seconds", &"store_door",
	&"whole_leaf_e"]


func _adopt_pair() -> void:
	var other := pair_leaf()
	if other == null or other != get_parent():
		return
	for setting: StringName in PAIR_COPIED:
		set(setting, other.get(setting))
	# The parent finds its listing from its building (a sibling zone).
	property_id = StringName(other.call(&"_resolved_property_id"))
	locked = start_locked or lockpick_only
	if start_open:
		is_open = true
		locked = false


func _auto_closes() -> bool:
	return auto_close and motion == Motion.SWING and not heist_holds_open() and not is_store_door()


## A door of a shop, public or the crew's own ([member store_door]; Auto: the
## building it is in, else the hollow around it, trades as a Turf business or
## holds a `*_vendor` shopkeeper: Black Market, car dealer, clothing and skate
## shops). Casino staff doors, flats, garages and heist sites are not.
func is_store_door() -> bool:
	if store_door != 0:
		return store_door == 1
	if _store_found:
		return true
	if not is_inside_tree():
		return false
	# A miss is asked again at most every STORE_RECHECK_MSEC (residents open
	# and shut flat doors often; the vendor scan walks every NPC).
	var now := Time.get_ticks_msec()
	if _store_missed_at >= 0 and now - _store_missed_at < STORE_RECHECK_MSEC:
		return false
	_store_missed_at = now
	var hollow: BuildingInterior = null
	var at := get_parent()
	while at != null and hollow == null:
		hollow = at as BuildingInterior
		at = at.get_parent()
	if hollow == null:
		hollow = BuildingInterior.around(global_position + Vector3.UP * 0.25, get_tree())
	if hollow == null:
		return false
	if hollow.shop_business() != &"":
		_store_found = true
		return true
	for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc != null and String(npc.archetype).ends_with("_vendor") \
				and hollow.holds_point(npc.global_position + Vector3.UP * 0.25, 0.5):
			_store_found = true
			return true
	return false


## Server: this door belongs to the heist running now ([method heist_site],
## [method Heists.site_open]: breached, picked, drilled or just opened, it
## stays as the crew left it). Nothing shuts it, not the auto-close and not an
## NPC walking through, until the run ends (completed, failed, wiped or
## called off) and [method HeistSite.reset_area] shuts and relocks it.
func heist_holds_open() -> bool:
	var site := heist_site()
	return site != &"" and Heists != null and Heists.site_open(site)


## Server: shut it unless someone stands in the doorway (then look again
## shortly). The lock is left as it is, so a picked door stays unlocked.
func _auto_close(gen: int) -> void:
	if gen != _close_gen or not is_open or not NetUtil.is_server(self) or not is_inside_tree() 			or not _auto_closes():
		return
	if doorway_busy():
		DoorLeaf.after(self, DoorLeaf.AUTO_CLOSE_RETRY, _auto_close.bind(gen))
		return
	_set_state(false, locked, _open_sign)


## Server: a player or NPC stands in the doorway or the panel's swing.
func doorway_busy() -> bool:
	var frame := _passage_frame()
	if frame.is_empty():
		return DoorLeaf.anyone_near(get_tree(), global_position, 1.2)
	return DoorLeaf.anyone_near(get_tree(), frame["center"], float(frame["half_w"]) + 0.75)


func _on_interacted(player: Node) -> void:
	if locked and _uses_lockpick() and not opens_from_inside(player):
		_offer_lockpick(player as Player)
		return
	server_toggle_open(player)


func has_lockpick(player: Player) -> bool:
	return player != null and ItemDB.held_lockpick(player) != null


func lockpick_display_name() -> String:
	return display_name


func lockpick_stages(player: Player) -> int:
	if lockpick_stages_override > 0:
		return lockpick_stages_override
	var pick := ItemDB.held_lockpick(player)
	if pick == null:
		pick = ItemDB.best_lockpick(player)
	if pick == null:
		return 6
	return pick.lockpick_hits_for(&"door")


func lockpick_in_reach(player: Player) -> bool:
	if player == null:
		return false
	if _interact != null:
		return _interact.reach_distance(player.global_position) <= _interact.max_distance + 1.0
	return player.global_position.distance_to(global_position) <= 4.2


func _offer_lockpick(player: Player) -> void:
	if player == null or not lockpick_in_reach(player):
		return
	if not _property_allows():
		_tell(player, locked_property_message, UIManager.ToastKind.WARN)
		_jiggle_handle()
		return
	if not _heist_allows():
		_tell(player, HEIST_LOCKED_MESSAGE, UIManager.ToastKind.WARN)
		_jiggle_handle()
		return
	if not locked:
		return
	if _job_door_of_other(player):
		_tell(player, Jobs.NOT_YOUR_DOOR, UIManager.ToastKind.WARN)
		_jiggle_handle()
		return
	if not has_lockpick(player):
		_tell(player, "Hold a lockpick.", UIManager.ToastKind.WARN)
		_jiggle_handle()
		return
	_picking[self] = [player.peer_id, Time.get_ticks_msec(), pick_is_crime(player)]
	if multiplayer.multiplayer_peer == null:
		_play_lockpick_start()
	else:
		_rpc_lockpick_start.rpc()
	if player.peer_id == _local_peer():
		_open_lockpick_ui()
	else:
		_rpc_open_lockpick.rpc_id(player.peer_id)


@rpc("authority", "call_local", "reliable")
func _rpc_lockpick_start() -> void:
	_play_lockpick_start()


## Every peer: Start_Lockpick at the handle (the panel without one) as the pin
## game opens.
func _play_lockpick_start() -> void:
	var at: Node3D = _handle if _handle != null and _handle.is_inside_tree() else _panel
	if at == null or not at.is_inside_tree():
		at = self
	if at.is_inside_tree():
		Sfx.play_at(&"lockpick_start", at, -4.0, randf_range(0.97, 1.03))


## Server. The player picking this lock right now, if any.
func picking_player() -> Player:
	var entry: Variant = _picking.get(self)
	if entry == null:
		return null
	var player := NetUtil.player_for_peer(int(entry[0]))
	if player == null or player.is_dead() or not lockpick_in_reach(player) or not locked \
			or Time.get_ticks_msec() - int(entry[1]) > PICK_TIMEOUT_MSEC:
		_picking.erase(self)
		return null
	return player


## Server. The door [param player] is picking, or null.
static func door_picked_by(player: Player) -> Node:
	if player == null:
		return null
	for door: Variant in _picking.keys():
		if not is_instance_valid(door):
			_picking.erase(door)
			continue
		if (door as Node).call("picking_player") == player:
			return door
	return null


## Server: [param player] is picking a door a cop would mind right now
## ([method PoliceNpc.is_suspicious_player]).
static func crime_pick_by(player: Player) -> bool:
	var door := door_picked_by(player)
	var entry: Variant = _picking.get(door) if door != null else null
	return entry != null and (entry as Array).size() > 2 and bool(entry[2])


## Server: a pick of this door by [param player] is a crime to a cop. The
## household's own door, or a door still to pick on the Door Locksmith job
## they work (the landlord sent them, [method Jobs.is_own_job_door]), is not.
func pick_is_crime(player: Player) -> bool:
	var id := _resolved_property_id()
	if id != &"" and GameState != null and GameState.owns_property(id):
		return false
	return Jobs == null or not Jobs.is_own_job_door(self, player)


func _stop_picking() -> void:
	_picking.erase(self)


func _exit_tree() -> void:
	_picking.erase(self)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_cancel_pick() -> void:
	if not NetUtil.is_server(self):
		return
	var entry: Variant = _picking.get(self)
	if entry != null and int(entry[0]) == multiplayer.get_remote_sender_id():
		_picking.erase(self)


## Server: someone with the key (a resident) unlocks and swings it open away
## from [param from].
func npc_open(from: Vector3) -> void:
	if not NetUtil.is_server(self) or is_open:
		return
	_stop_picking()
	_set_state(true, false, _sign_away_from_point(from))
	_npc_opened = true
	_emit_open_sound()


## Server: shut it, and lock it again when [param lock] (key holders only;
## a lockpick-only door locks itself). A door of the running heist is left
## open ([method heist_holds_open]); a store door a player left open stays
## open (only the one an NPC opened itself is shut, [method is_store_door]).
func npc_close(lock: bool) -> void:
	if not NetUtil.is_server(self) or (is_open and heist_holds_open()):
		return
	if is_open and not _npc_opened and not _pair_npc_opened() and is_store_door():
		return
	_set_state(false, lock and (lockpick_only or start_locked), _open_sign)


func _pair_npc_opened() -> bool:
	var other := pair_leaf()
	return other != null and bool(other.get(&"_npc_opened"))


func _set_state(open: bool, is_locked: bool, sign: float) -> void:
	_npc_opened = false
	if multiplayer.multiplayer_peer == null:
		_sync_state(open, is_locked, sign)
	else:
		_sync_state.rpc(open, is_locked, sign)


@rpc("authority", "call_remote", "reliable")
func _rpc_open_lockpick() -> void:
	_open_lockpick_ui()


func _open_lockpick_ui() -> void:
	var window := UIManager.find_window(&"lockpick")
	if window == null or not window.has_method("bind_target"):
		UIManager.toast("Nothing to pick.", UIManager.ToastKind.WARN)
		return
	window.call("bind_target", self)
	UIManager.open(&"lockpick")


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
	var left := ItemDB.lockpicks_left(player)
	if left <= 0:
		_stop_picking()
	_notify_pick_broke(player.peer_id, left)


func _notify_pick_broke(peer: int, left: int) -> void:
	if peer <= 1:
		_on_pick_broke(left)
	else:
		_rpc_pick_broke.rpc_id(peer, left)


@rpc("authority", "call_remote", "reliable")
func _rpc_pick_broke(left: int) -> void:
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
	if player != null:
		_server_unlock(player)


func _server_unlock(player: Player) -> void:
	if player == null or player.is_ragdolling():
		return
	if not _property_allows():
		_tell(player, locked_property_message, UIManager.ToastKind.WARN)
		return
	if not _heist_allows():
		_tell(player, HEIST_LOCKED_MESSAGE, UIManager.ToastKind.WARN)
		return
	if not locked:
		return
	if not lockpick_in_reach(player) or _job_door_of_other(player):
		return
	if ItemDB.held_lockpick(player) == null and ItemDB.best_lockpick(player) == null:
		_tell(player, "Hold a lockpick.", UIManager.ToastKind.WARN)
		return
	_stop_picking()
	_sync_state.rpc(is_open, false, _open_sign)
	_tell(player, "Unlocked.", UIManager.ToastKind.GOOD)
	# The household's first picked flat / lock-up door: residents see you and
	# call the cops (once per household, TipWindow de-dupes).
	if is_street_lock():
		TipWindow.broadcast(&"breach_warning")
	if Gangs != null:
		Gangs.report(&"door_picked", {"peer": player.peer_id, "at": doorway_point(),
			"origin": global_position})


## True while a Door Locksmith job [param player] is not on pins this door:
## only that job's crew may pick it ([method Jobs.door_held_by_other]).
func _job_door_of_other(player: Player) -> bool:
	return lockpick_only and Jobs != null and Jobs.door_held_by_other(self, player)


## The middle of the shut panel, in world space. Generated interior doors keep
## their origin at their room cell's centre, so two doors of one cell share
## [member Node3D.global_position]; job pins and pick reports use this.
func doorway_point() -> Vector3:
	var frame := _passage_frame()
	return frame["center"] if not frame.is_empty() else global_position


## Host: a plain lockpick-only door nobody owns, free for street jobs (the
## Door Locksmith job picks from these).
func is_street_lock() -> bool:
	return lockpick_only and heist_site() == &"" and require_contact == &"" \
		and not _uses_drill() and _resolved_property_id() == &""


## A lockpick-only street door (a flat, a lock-up, a back room) has a
## thumb-turn: anyone on its room side opens it without a pick, the way a
## real lock works from inside. A lock that shut again behind them (a
## resident closing it, a job relocking it, a reload, since door state is
## not saved) never shuts them in. Picking from the street is unchanged, and
## heist, owned and Family doors keep their own rules. The room side is
## [member interior_area_path] when set, else [method room_spot].
func opens_from_inside(player: Node) -> bool:
	if not (player is Node3D) or not is_street_lock():
		return false
	return _on_room_side(player)


## The property gate never shuts anyone in: whoever stands on the room side
## of a property door (a friend who respawned in the crib, someone inside
## when the place was sold) always gets out. Owning it is for coming in.
func _inside_property(player: Node) -> bool:
	return player is Node3D and _on_room_side(player)


## [param player] is in [member interior_area_path] when set, else on the
## [method room_spot] side of the shut panel.
func _on_room_side(player: Node) -> bool:
	if _interior() != null:
		return _player_is_inside(player)
	var room := room_spot()
	if room == Vector3.INF:
		return false
	var plane := _door_plane()
	if plane.is_empty():
		return false
	var center: Vector3 = plane["center"]
	var normal: Vector3 = plane["normal"]
	var room_side := (room - center).dot(normal)
	var player_side := ((player as Node3D).global_position - center).dot(normal)
	return absf(room_side) > 0.05 and room_side * player_side > 0.0


## A point in the room behind this door, world space, or INF when the door
## cannot tell. The [member interior_area_path] area's middle; a
## [BuildingInterior] flat's cell for its entry door, or the room (not the
## hall) a generated door opens into ([method BuildingInterior.door_room_point]);
## else the side of the door that lies in its building's hollow (a lock-up
## or a street door in a hand-built shell).
func room_spot() -> Vector3:
	var area := _interior()
	if area != null:
		return area.global_position
	var node := get_parent()
	while node != null and not (node is BuildingInterior):
		node = node.get_parent()
	var building := node as BuildingInterior
	if building == null:
		return Vector3.INF
	var room := building.door_room_point(self)
	if room != Vector3.INF:
		return room
	var plane := _door_plane()
	if plane.is_empty():
		return Vector3.INF
	var front: Vector3 = plane["center"] + (plane["normal"] as Vector3) * ROOM_PROBE
	var back: Vector3 = plane["center"] - (plane["normal"] as Vector3) * ROOM_PROBE
	var in_front := building.holds_point(front)
	if in_front == building.holds_point(back):
		return Vector3.INF
	return front if in_front else back


## Server: the thumb-turn. Unlocks and swings it open away from [param player];
## once it shuts again it relocks like any picked door (a resident closing it).
func _thumb_turn(player: Node) -> void:
	_stop_picking()
	var sign := _sign_away_from(player) if motion == Motion.SWING else _open_sign
	_set_state(true, false, sign)
	_emit_open_sound()


## The shut panel's middle and its face normal (flat, world space), from the
## panel mesh: {center, normal}, empty before the panel binds. Always the
## shut pose, even while the leaf swings or slides (a resident walking
## through), so a moving leaf never decides a side. Cached in this door's own
## space and turned into world space on each read, so any building yaw works.
func _door_plane() -> Dictionary:
	if _rest_plane.is_empty():
		if _panel == null or not is_inside_tree():
			return {}
		var mesh := _first_mesh(_panel)
		if mesh == null or mesh.mesh == null:
			return {}
		var box := mesh.mesh.get_aabb()
		var axis := Vector3.FORWARD if box.size.z <= box.size.x else Vector3.RIGHT
		var in_panel := _panel.global_transform.affine_inverse() * mesh.global_transform
		if mesh == _roll_mesh and mesh.get_parent() == _panel:
			in_panel = _roll_rest
		var shut: Transform3D = global_transform.affine_inverse() * (_panel.get_parent() as Node3D).global_transform \
			* _panel_shut_transform() * in_panel
		_rest_plane = {"center": shut * box.get_center(), "axis": shut.basis * axis}
	var normal := global_basis * (_rest_plane["axis"] as Vector3)
	normal.y = 0.0
	if normal.length_squared() < 0.0001:
		return {}
	return {"center": global_transform * (_rest_plane["center"] as Vector3), "normal": normal.normalized()}


## The panel's transform in its parent when shut ([method _apply_panel_pose]
## at no opening): a swing leaf on its hinge rest, a slide-up panel down. A
## roll-up panel never moves (only its mesh rolls), unless the panel is
## that mesh.
func _panel_shut_transform() -> Transform3D:
	match motion:
		Motion.SWING:
			return Transform3D(_rest, _rest_origin)
		Motion.SLIDE_UP:
			return Transform3D(_panel.basis, _rest_origin)
	return _roll_rest if _roll_mesh != null and _roll_mesh == _panel else _panel.transform


## Host: shut and lock it again so a job's pick starts from a locked door.
func server_relock() -> void:
	if not NetUtil.is_server(self) or not lockpick_only:
		return
	_set_state(false, true, _open_sign)


func cancel_lockpick() -> void:
	if NetUtil.is_server(self):
		_stop_picking()
	else:
		_rpc_cancel_pick.rpc_id(NetUtil.SERVER_ID)


func _uses_lockpick() -> bool:
	return lockpick_only


func _local_peer() -> int:
	var local := _local_player()
	if local != null:
		return local.peer_id
	return 1


func can_accept_drill(_player: Node) -> bool:
	return locked and _property_allows() and _heist_allows()


## [DrillController]: why a drill aimed at the plate won't go on ("" = none).
func drill_refusal(_player: Node) -> String:
	if locked and not _heist_allows():
		return HEIST_LOCKED_MESSAGE
	return ""


func on_drill_finished() -> void:
	if not NetUtil.is_server(self):
		return
	_sync_state.rpc(is_open, false, _open_sign)


func _uses_drill() -> bool:
	return _drill_socket() != null


func _drill_socket() -> DrillSocket:
	var node := get_node_or_null(^"DrillSocket")
	if node is DrillSocket:
		return node as DrillSocket
	for child: Node in find_children("*", "DrillSocket", true, false):
		return child as DrillSocket
	return null


func _bind_drill_socket() -> void:
	var socket := _drill_socket()
	if socket == null:
		return
	socket.job_seconds = maxf(1.0, drill_seconds)


func _bind_latch() -> void:
	_latch = _find_latch()
	if _latch == null:
		_latch_amount = 1.0 if is_open else 0.0
		return
	_latch_rest = _latch.basis
	_latch_amount = 0.0
	_apply_panel_pose()


func _has_latch() -> bool:
	return _latch != null and is_instance_valid(_latch)


func _capture_rest(xf: Transform3D) -> void:
	if _panel == null:
		return
	_rest_origin = xf.origin
	_rest = xf.basis if use_placed_rest else Basis.IDENTITY
	_panel.transform = Transform3D(_rest, _rest_origin)


func _find_latch() -> Node3D:
	if latch_path != NodePath():
		var named := get_node_or_null(latch_path) as Node3D
		if named != null and named != _panel and named != self:
			return named
	var names: PackedStringArray = latch_names
	if names.is_empty():
		return null
	var roots: Array[Node] = []
	if _panel != null:
		roots.append(_panel)
	roots.append(self)
	for root: Node in roots:
		for node: Node in root.find_children("*", "Node3D", true, false):
			if node == _panel or node == self:
				continue
			if _matches_latch(String(node.name), names):
				return node as Node3D
	return null


func _matches_latch(node_name: String, names: PackedStringArray) -> bool:
	var cleaned := _clean_name(node_name)
	for want: String in names:
		var needle := _clean_name(want)
		if needle.is_empty():
			continue
		if cleaned == needle or cleaned.begins_with(needle):
			return true
	return false


func _bind_interior() -> void:
	var area := _interior()
	if area == null:
		return
	area.monitoring = true
	area.monitorable = false
	area.collision_layer = 0
	area.collision_mask |= 2


func _interior() -> Area3D:
	if interior_area_path.is_empty():
		return null
	return get_node_or_null(interior_area_path) as Area3D


func _players_inside() -> Array[Player]:
	var found: Array[Player] = []
	var area := _interior()
	if area == null:
		return found
	for body: Node in area.get_overlapping_bodies():
		var player := body as Player
		if player == null:
			continue
		found.append(player)
	return found


func _player_is_inside(player: Node) -> bool:
	if player == null:
		return false
	for other: Player in _players_inside():
		if other == player:
			return true
	return false


func _refresh_verb() -> void:
	if _interact == null:
		return
	_interact.verb = "Unlock" if locked else ("Close" if is_open else "Open")


func _tick_motion(delta: float) -> bool:
	var slide_s := anim_seconds if anim_seconds > 0.001 else ANIM_SECONDS
	if not _has_latch():
		var target := 1.0 if is_open else 0.0
		if is_equal_approx(_amount, target):
			return false
		_amount = move_toward(_amount, target, delta / slide_s)
		return true
	var latch_s := latch_seconds if latch_seconds > 0.001 else 0.4
	if is_open:
		if not is_equal_approx(_latch_amount, 1.0):
			_latch_amount = move_toward(_latch_amount, 1.0, delta / latch_s)
			return true
		if is_equal_approx(_amount, 1.0):
			return false
		_amount = move_toward(_amount, 1.0, delta / slide_s)
		return true
	if not is_equal_approx(_amount, 0.0):
		_amount = move_toward(_amount, 0.0, delta / slide_s)
		return true
	if is_equal_approx(_latch_amount, 0.0):
		return false
	_latch_amount = move_toward(_latch_amount, 0.0, delta / latch_s)
	return true


func _apply_panel_pose() -> void:
	if _panel == null:
		return
	if motion == Motion.SLIDE_UP:
		_panel.position = _rest_origin + Vector3.UP * _slide_height * _amount
	elif motion == Motion.ROLL_UP:
		if _roll_mesh != null:
			var keep := lerpf(1.0, roll_keep, _amount)
			var xf := _roll_rest
			xf.basis = xf.basis * Basis.from_scale(Vector3(1.0, keep, 1.0))
			xf.origin += _roll_rest.basis.y * _slide_height * (1.0 - keep)
			_roll_mesh.transform = xf
	elif motion == Motion.SECTIONAL:
		if _sectional != null:
			_sectional.pose(_amount)
	else:
		var yaw := Basis(hinge_axis.normalized(),
			deg_to_rad(open_degrees) * _open_sign * _amount)
		_panel.transform = Transform3D(_rest * yaw, _rest_origin)
		if _knob_shape != null:
			DoorLeaf.ride(_knob_shape, _panel, _knob)
	if not _has_latch():
		return
	var axis := latch_axis.normalized()
	if axis.length_squared() < 0.01:
		axis = Vector3.UP
	_latch.basis = _latch_rest * Basis(axis, deg_to_rad(latch_degrees) * _latch_amount)


func _make_interactable() -> void:
	_interact = Interactable.new()
	_interact.name = "Interactable"
	_interact.display_name = display_name
	_interact.verb = "Open"
	_interact.max_distance = 3.2
	_interact.sound_on_interact = &"ui_click"
	_interact.punch_on_interact = false
	_interact.prompt_provider = get_prompt
	_interact.info_provider = prompt_is_info
	# Sit on this door node, not the runtime-wrapped panel. Clients send this
	# path to the server; a child of a replaced AnimatableBody3D often misses.
	add_child(_interact)
	_interact.visual_root_path = _interact.get_path_to(_panel)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	var mesh := _first_mesh(_panel)
	if mesh != null and mesh.mesh != null:
		var aabb := mesh.mesh.get_aabb()
		box.size = aabb.size + Vector3(0.16, 0.16, 0.16)
		var center := mesh.global_transform * aabb.get_center()
		col.position = global_transform.affine_inverse() * center
	else:
		box.size = Vector3(1.0, 2.2, 0.3)
		col.position = Vector3(0.0, 1.1, 0.0)
	col.shape = box
	_interact.add_child(col)
	if motion != Motion.SWING:
		var badge_at := col.position.y + box.size.y * 0.5 + 0.25
		_interact.prompt_height_offset = 1.6 - badge_at
	elif mesh != null and mesh.mesh != null:
		# Swing doors: E and the hint cover the whole leaf (plain doors) or sit
		# on the handle edge (away from the hinge, which is the panel origin),
		# and ride the panel as it swings. The handle goes on first: the leaf
		# box is the slab without the modeled knob it strips.
		var up := DoorLeaf.axis_index(hinge_axis)
		if door_handles:
			_handle = DoorHandle.attach(_panel, mesh, up, handle_height, strip_leaf_handle)
		var in_panel := _panel.global_transform.affine_inverse() * mesh.global_transform
		var leaf := in_panel * mesh.mesh.get_aabb()
		var metres := _panel.global_basis.get_scale()
		_knob = DoorLeaf.door_box(leaf, up, metres) if whole_leaf_e \
			else DoorLeaf.knob_box(leaf, Vector3.ZERO, up, metres)
		_knob_shape = col
		DoorLeaf.fit(col, _panel, _knob)
	_interact.refresh_visuals()
	_interact.interacted.connect(_on_interacted)


func _find_panel() -> Node3D:
	var model := get_node_or_null(model_path) as Node3D
	if model == null:
		model = self
	var nodes: Array[Node] = [model]
	for child: Node in model.find_children("*", "", true, false):
		nodes.append(child)
	for node: Node in nodes:
		if not (node is Node3D) or node == self:
			continue
		if _matches_panel(node.name):
			return node as Node3D
		if node is MeshInstance3D and _matches_panel(node.get_parent().name if node.get_parent() else ""):
			var parent := node.get_parent() as Node3D
			if parent != self:
				return parent
	for node: Node in nodes:
		if node is MeshInstance3D:
			var mesh := node as MeshInstance3D
			if mesh.get_parent() is StaticBody3D:
				return mesh.get_parent() as Node3D
			return mesh
	return null


func _as_animatable(node: Node3D) -> Node3D:
	var host := node
	if node is MeshInstance3D and node.get_parent() is StaticBody3D:
		host = node.get_parent() as Node3D
	if host is AnimatableBody3D:
		(host as AnimatableBody3D).sync_to_physics = false
		_ensure_collision(host)
		return host
	if not (host is CollisionObject3D):
		if host == self:
			return host
		return _wrap_in_body(host)
	var src := host as CollisionObject3D
	var body := AnimatableBody3D.new()
	body.name = src.name
	body.collision_layer = src.collision_layer if src.collision_layer != 0 else 1
	body.collision_mask = 0
	# We drive the transform in _physics_process. sync_to_physics fights that
	# in packaged builds and leaves the slab visually shut.
	body.sync_to_physics = false
	var parent := src.get_parent()
	var xf := src.transform
	var idx := src.get_index()
	var kids: Array[Node] = []
	for child: Node in src.get_children():
		kids.append(child)
	parent.remove_child(src)
	for child: Node in kids:
		src.remove_child(child)
		body.add_child(child)
	src.free()
	body.transform = xf
	parent.add_child(body)
	parent.move_child(body, idx)
	_ensure_collision(body)
	return body


func _wrap_in_body(visual: Node3D) -> AnimatableBody3D:
	if visual == self:
		return null
	var parent := visual.get_parent()
	if parent == null or parent == visual:
		push_warning("SwingDoor: cannot wrap %s (no parent)" % visual)
		return null
	var body := AnimatableBody3D.new()
	var xf := visual.transform
	var idx := visual.get_index()
	body.name = visual.name
	body.collision_layer = 1
	body.collision_mask = 0
	body.sync_to_physics = false
	parent.remove_child(visual)
	visual.name = "Mesh"
	visual.transform = Transform3D.IDENTITY
	body.transform = xf
	parent.add_child(body)
	parent.move_child(body, idx)
	body.add_child(visual)
	_ensure_collision(body)
	return body


func _remember_panel_layer() -> void:
	var body := _panel as CollisionObject3D
	if body != null and body.collision_layer != 0:
		_panel_layer = body.collision_layer
		_panel_mask = body.collision_mask


## Collision stays on only for a fully shut slab. Opening, closing, and a
## door parked open move the panel to [constant ShootThrough.DOOR_LAYER] so
## it cannot push characters but still stops bullets and NPC eyes. A
## sectional door also collides parked open: its panels lie overhead.
func _apply_panel_collision() -> void:
	var body := _panel as CollisionObject3D
	if body == null:
		return
	var collide := not is_open and is_equal_approx(_amount, 0.0)
	if _sectional != null:
		collide = is_equal_approx(_amount, 1.0 if is_open else 0.0)
	var layer := _panel_layer if collide else ShootThrough.DOOR_LAYER
	# Set every pass, even when unchanged (as before 0.14.8): writing the layer
	# refreshes the body in the physics server, and a door skipped here kept
	# its collision where it stood before it was placed (car exits and shots
	# went through it).
	body.collision_layer = layer
	# Two bodies touch when either one's mask holds the other's layer: an open
	# panel with its own mask still shoved cars and players. Off while open.
	body.collision_mask = _panel_mask if collide else 0
	for node: Node in body.find_children("*", "CollisionShape3D", true, false):
		if not _shape_is_interact(node):
			(node as CollisionShape3D).disabled = false


func _shape_is_interact(node: Node) -> bool:
	var walk := node.get_parent()
	while walk != null and walk != _panel:
		if walk is Interactable or walk is DrillSocket:
			return true
		walk = walk.get_parent()
	return false


func _ensure_collision(host: Node3D) -> void:
	if not (host is CollisionObject3D):
		return
	for child: Node in host.get_children():
		if child is CollisionShape3D:
			return
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	var mesh := _first_mesh(host)
	if mesh != null and mesh.mesh != null:
		var aabb := mesh.mesh.get_aabb()
		box.size = aabb.size
		col.position = mesh.position + aabb.get_center()
	else:
		box.size = Vector3(0.12, 2.2, 1.0)
		col.position = Vector3(0.0, 1.1, 0.0)
	col.shape = box
	host.add_child(col)


func _mesh_height(root: Node3D) -> float:
	var mesh := _first_mesh(root)
	if mesh != null and mesh.mesh != null:
		return maxf(mesh.mesh.get_aabb().size.y, 0.5)
	return 2.2


func _first_mesh(root: Node) -> MeshInstance3D:
	if root is MeshInstance3D:
		return root as MeshInstance3D
	var fallback: MeshInstance3D = null
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		if String(node.name) == "FocusOutline" \
				or String(node.name).begins_with(DoorHandle.MESH_PREFIX):
			continue
		if node == _latch or _clean_name(String(node.name)).begins_with("cylinder"):
			if fallback == null:
				fallback = node as MeshInstance3D
			continue
		return node as MeshInstance3D
	return fallback


func _sign_away_from(player: Node) -> float:
	if not (player is Node3D):
		return 1.0
	return _sign_away_from_point((player as Node3D).global_position)


func _sign_away_from_point(from: Vector3) -> float:
	if _panel == null:
		return 1.0
	var mesh := _first_mesh(_panel)
	var center := _panel.global_position
	if mesh != null and mesh.mesh != null:
		center = mesh.global_transform * mesh.mesh.get_aabb().get_center()
	var up := (_panel.global_transform.basis * hinge_axis).normalized()
	if up.length_squared() < 0.01:
		up = Vector3.UP
	var to_center := center - _panel.global_position
	to_center -= up * to_center.dot(up)
	var to_player := from - _panel.global_position
	to_player -= up * to_player.dot(up)
	if to_center.length_squared() < 0.0001 or to_player.length_squared() < 0.0001:
		return 1.0
	if up.cross(to_center).dot(to_player) < 0.0:
		return 1.0
	return -1.0


func _matches_panel(node_name: String) -> bool:
	var cleaned := _clean_name(node_name)
	var names: PackedStringArray = panel_names if not panel_names.is_empty() else PackedStringArray(PANEL_NAMES)
	for want: String in names:
		var needle := _clean_name(want)
		if cleaned == needle or cleaned.begins_with(needle):
			return true
	return false


func _clean_name(value: String) -> String:
	var what := value.to_lower().replace(" ", "")
	var dot := what.rfind(".")
	if dot >= 0 and what.substr(dot + 1).is_valid_int():
		what = what.substr(0, dot)
	for suffix: String in ["-convcolonly", "_convcolonly", "-colonly", "_colonly",
			"-convcol", "_convcol", "-col", "_col"]:
		if what.ends_with(suffix):
			what = what.substr(0, what.length() - suffix.length())
			break
	return what


func _local_player() -> Player:
	var nodes := get_tree().get_nodes_in_group(&"local_player")
	return nodes.front() as Player if not nodes.is_empty() else null


func _tell(player: Node, message: String, kind: int) -> void:
	var p := player as Player
	if p == null:
		return
	if p.is_local or p.peer_id == NetUtil.SERVER_ID:
		UIManager.toast(message, kind as UIManager.ToastKind)
		return
	if p.has_method("_notify"):
		p._notify.rpc_id(p.peer_id, message, kind)


## The heist site this lock belongs to (explicit, or the building it is in).
func heist_site() -> StringName:
	if heist_site_id != &"" or _heist_site_resolved or not is_inside_tree():
		return heist_site_id
	_heist_site_resolved = true
	heist_site_id = HeistSite.site_of(self)
	return heist_site_id


## Heist locks only give while that heist runs (started in the Mission Planner).
func _heist_allows() -> bool:
	return HeistSite.lock_allowed(heist_site())
