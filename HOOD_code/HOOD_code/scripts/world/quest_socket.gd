@tool
class_name QuestSocket
extends Marker3D

## Editor-tweakable world hook for quests and heists.
## Drop these under the `QuestSockets` node, set [member socket_id], and move
## them in world.tscn. [QuestLog] and [Heists] look them up by id.
## Several sockets may share an id (order drops, client meets).

const GROUP := &"quest_socket"

## Kastel HQ yard. Fallback pin for "deliver to HQ" when no [HeistDropoff] exists.
const KASTEL_DROPOFF := &"kastel_dropoff"
## Front door of the crew's default apartment (REAL ESTATE default).
const APARTMENT := &"apartment"
const ZAKARIA := &"zakaria"
const ZAKARIA_RACK := &"zakaria_rack"
## Where planner orders land. Drop several — [Heists] picks one at random per
## order and puts the yellow "Open Crate" pin on it.
const HEIST_ORDER_DROP := &"heist_order_drop"
## Meet spots for weed buyers. Drop as many as you like — [WeedDeals]
## picks one at random per scheduled deal.
const WEED_CLIENT := &"weed_client"
## HQ raid: optional street spots a block out where each Harbour squad
## appears on foot. Without any, they pick navmesh points around HQ.
const HARBOUR_RAID_SPAWN := &"harbour_raid_spawn"
## Flat / garage raids (Home Turf's on the crib first): street spots a short
## run from a raidable place, out of its door's sight, where the Harbour
## crew shows up and heads for the door. A raid uses the ones within
## [constant Turf.RAID_SOCKET_RANGE] of the place's street door; a stuck
## raider is moved to one nearer the door. Drop several round the place, some
## 30-45 m out and some within 20 m.
const RAID_SPAWN := &"raid_spawn"
## jobs.n3t delivery: where parcels are picked up and dropped. Drop several.
const JOB_PICKUP := &"job_pickup"
const JOB_DROPOFF := &"job_dropoff"
## jobs.n3t: where the person handing out a job stands (yaw = facing). Drop several.
const JOB_GIVER := &"job_giver"
## jobs.n3t: where the job van parks for delivery / trash jobs; boxes appear behind it.
const JOB_VAN := &"job_van"
## Where a van job's giver stands: next to a `job_van` socket.
const JOB_VAN_GIVER := &"job_van_giver"
## jobs.n3t: the salvage yard's drop-off, where Scrap Haul and Box Parts end
## ([constant JobsCatalog.SALVAGE_YARD]). Lives inside the yard scene.
const SALVAGE_YARD := &"salvage_yard"
## Story: inside the flat the Harbour Boys stash the Kastel package in
## ([Story]). The goods sit on this marker; the flat around it is the target.
const STASH_FLAT := &"stash_flat"
## HEIST COMPLETE summary: the crew line-up in the HQ parking. The marker is
## the middle of the line; its -Z is where the crew looks (and the camera
## comes from).
const HEIST_LINEUP := &"heist_lineup"
## Where the crew wakes up inside Kastel HQ after the summary (yaw = facing).
## Drop several to spread a big crew.
const KASTEL_SPAWN := &"kastel_spawn"
## Story opening: where a new crew wakes up inside the PlayersGarage in Quay
## Works (yaw = facing), one per spawn slot. Used until Tino's call is picked
## up ([Story.opening_spawn]). Normal deaths always respawn here too
## ([method WorldRuntime.home_spawn_for_peer]).
const GARAGE_SPAWN := &"garage_spawn"
## New game: where the host stands on a clean save (yaw = facing, -Z), on the
## kerb where the opening's taxi drops them off ([OpeningCinematic],
## [method WorldRuntime.spawn_pose_for_peer]). Deaths still respawn at the
## crib ([constant GARAGE_SPAWN]).
const INTRO_SPAWN := &"intro_spawn"
## The opening's taxi: where it comes from and where it drives off to, on the
## road (front = +Z, like the car sockets). It stops at the kerb beside
## [constant INTRO_SPAWN] in between. The opening's camera marks are plain
## Marker3D children of `QuestSockets/IntroCamera` (A, B, C).
const INTRO_TAXI_FROM := &"intro_taxi_from"
const INTRO_TAXI_TO := &"intro_taxi_to"
## Clothing store: where the buyer stands while trying clothes on (yaw =
## facing; the camera sits about 2.8 m in front, so keep that clear). One per
## store, within [constant Npc.SHOP_REACH] of its vendor ([ClothingShopWindow]).
const CLOTHING_FITTING := &"clothing_fitting"

@export var socket_id: StringName = &"":
	set(value):
		socket_id = value
		update_configuration_warnings()
		_refresh_gizmo()
@export var label: String = "":
	set(value):
		label = value
		_refresh_gizmo()

var _gizmo: Node3D
var _gizmo_queued := false


func _ready() -> void:
	add_to_group(GROUP)
	if Engine.is_editor_hint():
		gizmo_extents = maxf(gizmo_extents, 1.2)
		_refresh_gizmo()


func _get_configuration_warnings() -> PackedStringArray:
	if socket_id == &"":
		return PackedStringArray(["Set socket_id so QuestLog / Heists can find this."])
	return PackedStringArray()


static func all_of(id: StringName, tree: SceneTree = null) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var scene := tree
	if scene == null and Engine.get_main_loop() is SceneTree:
		scene = Engine.get_main_loop() as SceneTree
	if scene == null:
		return out
	for node: Node in scene.get_nodes_in_group(GROUP):
		var socket := node as QuestSocket
		if socket == null or socket.socket_id != id:
			continue
		out.append(socket)
	return out


static func first_of(id: StringName, tree: SceneTree = null) -> QuestSocket:
	var found := all_of(id, tree)
	return found[0] as QuestSocket if not found.is_empty() else null


static func position_of(id: StringName, tree: SceneTree = null) -> Vector3:
	var socket := first_of(id, tree)
	if socket != null:
		return socket.global_position
	return Vector3.ZERO


func _refresh_gizmo() -> void:
	if _gizmo_queued or not Engine.is_editor_hint():
		return
	_gizmo_queued = true
	_update_gizmo.call_deferred()


func _update_gizmo() -> void:
	_gizmo_queued = false
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	# The City Builder plugin draws its own socket gizmo (category colour,
	# outline, name) while it is enabled.
	var builder := Engine.has_meta(&"city_builder_socket_gizmos")
	if _gizmo != null and is_instance_valid(_gizmo):
		_gizmo.visible = not builder
	if builder:
		return
	if _gizmo == null or not is_instance_valid(_gizmo):
		_gizmo = Node3D.new()
		_gizmo.name = "_QuestSocketGizmo"
		add_child(_gizmo, false, Node.INTERNAL_MODE_BACK)
	var accent := Color(0.95, 0.82, 0.22)
	var vis := _gizmo.get_node_or_null(^"Mark") as MeshInstance3D
	if vis == null:
		vis = MeshInstance3D.new()
		vis.name = "Mark"
		vis.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_gizmo.add_child(vis, false, Node.INTERNAL_MODE_BACK)
		var mesh := SphereMesh.new()
		mesh.radius = 0.18
		mesh.height = 0.36
		vis.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(accent, 0.78)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	vis.material_override = mat
	vis.position = Vector3(0.0, 0.2, 0.0)
	var tag := _gizmo.get_node_or_null(^"Label") as Label3D
	if tag == null:
		tag = Label3D.new()
		tag.name = "Label"
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.no_depth_test = true
		tag.font_size = 26
		tag.outline_size = 8
		tag.pixel_size = 0.012
		_gizmo.add_child(tag, false, Node.INTERNAL_MODE_BACK)
	var title := label.strip_edges()
	if title.is_empty():
		title = String(socket_id)
	tag.text = title
	tag.modulate = accent
	tag.position = Vector3(0.0, 1.15, 0.0)
