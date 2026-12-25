@tool
class_name GangZone
extends Area3D

## A patch of ground a gang cares about. Feeds [Gangs] objective events.
##
## - `TURF` — reserved for later hostility rules; reports nothing yet.
## - `BREACH` — a player walking in reports `zone_entered`. With its origin
##   on a resident flat's floor ([method flat]), picking that flat's door
##   counts too and the job pin sits on the door ([method pin]).
## - `DROPOFF` — a stolen car ([method is_stolen_car]) brought to a stop
##   inside reports `vehicle_delivered`. A car that counts for a taken job
##   goes to the Family's chop shop ([method retire_car]).
##
## Duplicate `scenes/world/gang_zone.tscn` in the map, set [member zone_id] to
## whatever the job spec asks for, then select the child **Shape** and scale
## or move that — not the yard root. Scale on Shape bakes into the box size
## so the gizmos stay in metres.

enum Kind { TURF, BREACH, DROPOFF }

const GROUP := &"gang_zone"
## A parked car counts once it is slower than this, in m/s.
const PARKED_SPEED := 1.5
## Re-entering a breach zone only counts again after this long.
const BREACH_COOLDOWN := 30.0
## A delivered car: seconds for every peer to unseat its riders, then the
## fade on every peer before it is freed (like [constant MissionRunner.RETIRE_DELAY]
## and [constant Npc.BODY_FADE_SECONDS]).
const RETIRE_DELAY := 0.6
const RETIRE_FADE := 1.2
## Meta on a car on its way out, so it never counts or retires twice.
const RETIRED_META := &"gang_delivered"

@export var zone_id: StringName = &"":
	set(value):
		zone_id = value
		update_configuration_warnings()
		_refresh_gizmo()
@export var zone_kind: Kind = Kind.TURF:
	set(value):
		zone_kind = value
		_refresh_gizmo()
## Gang this ground belongs to, from [GangCatalog]. Optional.
@export var faction: StringName = &"":
	set(value):
		faction = value
		_refresh_gizmo()

var _watching: Array[Vehicle] = []
var _paid: Dictionary = {} ## vehicle instance id -> true
var _breached_at: Dictionary = {} ## peer id -> unix seconds
var _gizmo: Node3D
var _gizmo_queued := false
var _shape_sig := Vector4.ZERO


func _ready() -> void:
	add_to_group(GROUP)
	_ensure_unique_shape()
	if Engine.is_editor_hint():
		set_process(true)
		_hook_editor_shape()
		_refresh_gizmo()
		return
	set_process(false)
	# Players (layer 2) and vehicles (layer 8).
	collision_layer = 0
	collision_mask = 2 | 128
	monitoring = true
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)
	set_physics_process(false)


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	if zone_id == &"":
		out.append("Set zone_id — job specs look this up.")
	return out


func _on_body_entered(body: Node3D) -> void:
	if not NetUtil.is_server(self):
		return
	var player := body as Player
	if player != null:
		_on_player_in(player)
		return
	if zone_kind != Kind.DROPOFF:
		return
	var car := body as Vehicle
	if car == null or _paid.has(car.get_instance_id()):
		return
	if not _watching.has(car):
		_watching.append(car)
		set_physics_process(true)


func _on_body_exited(body: Node3D) -> void:
	var car := body as Vehicle
	if car != null:
		_watching.erase(car)
	if _watching.is_empty():
		set_physics_process(false)


func _physics_process(_delta: float) -> void:
	if not NetUtil.is_server(self):
		set_physics_process(false)
		return
	for i in range(_watching.size() - 1, -1, -1):
		var car := _watching[i]
		if not is_instance_valid(car):
			_watching.remove_at(i)
			continue
		if car.linear_velocity.length() > PARKED_SPEED:
			continue
		_watching.remove_at(i)
		if not is_stolen_car(car):
			continue
		var counted := Gangs.report(&"vehicle_delivered", {
			"zone": zone_id,
			"gang": faction,
			"vehicle": car.name,
		})
		if counted:
			_paid[car.get_instance_id()] = true
			retire_car(car)
	if _watching.is_empty():
		set_physics_process(false)


## A car a player stole and drove here: not a wreck, not on loan or job
## kit (`quest_no_save`: job, store and mission vans, the story's parked
## car before it is taken), not the First Job's heist van, not already going,
## not one the household bought ([method Vehicle.is_owned]: the chop shop
## would scrap it).
static func is_stolen_car(car: Vehicle) -> bool:
	return car != null and is_instance_valid(car) and not car.is_queued_for_deletion() \
		and not car.is_wrecked() and car.last_driver_peer != 0 and not car.is_owned() \
		and not car.has_meta(&"quest_no_save") and not car.has_meta(RETIRED_META) \
		and not car.is_in_group(&"first_job_van")


## Server: a delivered [param car] goes to the Family's chop shop. Riders are
## put out (the driver first), it stays off the save, every peer fades it for
## [constant RETIRE_FADE] after [constant RETIRE_DELAY], then it is freed:
## a spawned car leaves through its spawner, a map-placed one is freed on
## every peer (late joiners park it, like a wreck). What is stowed inside drops
## where it sits as the hold goes ([method StorageVolume._exit_tree]).
func retire_car(car: Vehicle) -> void:
	if not NetUtil.is_server(self) or car == null or not is_instance_valid(car) or car.has_meta(RETIRED_META):
		return
	car.set_meta(RETIRED_META, true)
	car.set_meta(&"quest_no_save", true)
	_put_out(car)
	if multiplayer.multiplayer_peer != null:
		_rpc_fade_car.rpc(car.get_path())
	else:
		_fade_car(car)
	get_tree().create_timer(RETIRE_DELAY + RETIRE_FADE).timeout.connect(_free_car.bind(car))


func _put_out(car: Vehicle) -> void:
	var riders: Array[Player] = []
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not car.is_occupant(player.peer_id):
			continue
		if car.is_driver(player.peer_id):
			riders.push_front(player)
		else:
			riders.append(player)
	for player: Player in riders:
		car.request_exit(player)


func _free_car(car: Variant) -> void:
	if not is_instance_valid(car) or (car as Node).is_queued_for_deletion():
		return
	var vehicle := car as Vehicle
	if vehicle == null:
		return
	# Anyone who got back in during the fade goes out again first.
	if vehicle.is_occupied():
		_put_out(vehicle)
		get_tree().create_timer(RETIRE_DELAY).timeout.connect(_free_car.bind(vehicle))
		return
	if vehicle.owner != null and multiplayer.multiplayer_peer != null:
		_rpc_free_placed.rpc(vehicle.get_path())
	vehicle.queue_free()


## Every peer: the delivered car fades out (instance transparency on its
## meshes, no material built, like [method Npc._rpc_body_fade]).
@rpc("authority", "call_local", "reliable")
func _rpc_fade_car(path: NodePath) -> void:
	var car := get_node_or_null(path) as Vehicle
	if car != null:
		_fade_car(car)


func _fade_car(car: Vehicle) -> void:
	var meshes := car.find_children("*", "GeometryInstance3D", true, false)
	var tween := car.create_tween()
	tween.tween_interval(RETIRE_DELAY)
	tween.tween_method(_set_fade.bind(meshes), 0.0, 1.0, RETIRE_FADE)


static func _set_fade(amount: float, meshes: Array[Node]) -> void:
	for node: Node in meshes:
		if is_instance_valid(node):
			(node as GeometryInstance3D).transparency = amount


## Clients: a map-placed delivered car is not spawner-owned, so the host frees
## each copy by path.
@rpc("authority", "call_remote", "reliable")
func _rpc_free_placed(path: NodePath) -> void:
	var car := get_node_or_null(path) as Vehicle
	if car != null and not car.is_queued_for_deletion():
		car.queue_free()


func _on_player_in(player: Player) -> void:
	if Gangs != null:
		Gangs.try_zone_delivery(player, zone_id)
	if zone_kind != Kind.BREACH:
		return
	var now := Time.get_unix_time_from_system()
	if now - float(_breached_at.get(player.peer_id, -BREACH_COOLDOWN)) < BREACH_COOLDOWN:
		return
	_breached_at[player.peer_id] = now
	Gangs.report(&"zone_entered", {
		"zone": zone_id,
		"gang": faction,
		"kind": _kind_id(),
	})


## The first zone with [param id] in the tree, or null.
static func find(id: StringName, tree: SceneTree = null) -> GangZone:
	var scene := tree
	if scene == null and Engine.get_main_loop() is SceneTree:
		scene = Engine.get_main_loop() as SceneTree
	if scene == null or id == &"":
		return null
	for node: Node in scene.get_nodes_in_group(GROUP):
		var zone := node as GangZone
		if zone != null and zone.zone_id == id:
			return zone
	return null


## The resident flat this zone's origin stands in: `{building, apt}`, or {}
## (a yard, a street). Put a BREACH zone's origin on a flat's floor and its
## entry doors count as the breach ([ObjectiveBreach]) and carry the pin.
func flat() -> Dictionary:
	if not is_inside_tree():
		return {}
	var at := global_position + Vector3.UP * 0.5
	var building := BuildingInterior.around(at, get_tree())
	if building == null:
		return {}
	var apt := building.apartment_at(at)
	return {"building": building, "apt": apt} if apt >= 0 else {}


## Entry doors of [method flat] (empty outside a flat).
func flat_doors() -> Array[Node3D]:
	var found := flat()
	if found.is_empty():
		return [] as Array[Node3D]
	return (found["building"] as BuildingInterior).apartment_doors(int(found["apt"]))


## The yellow job pin: the middle of the flat's door panel, else just over
## the zone's origin.
func pin() -> Vector3:
	var doors := flat_doors()
	if not doors.is_empty():
		return WorldWaypointLayer.anchor_of(doors[0])
	return WorldWaypointLayer.anchor_spot(global_position)


func _kind_id() -> StringName:
	match zone_kind:
		Kind.BREACH:
			return &"breach"
		Kind.DROPOFF:
			return &"dropoff"
		_:
			return &"turf"


func _process(_delta: float) -> void:
	if not Engine.is_editor_hint():
		return
	_bake_editor_scale()
	var sig := _editor_shape_sig()
	if sig != _shape_sig:
		_shape_sig = sig
		_refresh_gizmo()


## Lets you grab the Shape gizmo and scale it. The scale is written into
## BoxShape3D.size and then reset, so the yard node stays at (1,1,1).
func _bake_editor_scale() -> void:
	var shape := get_node_or_null(^"Shape") as CollisionShape3D
	var box := shape.shape as BoxShape3D if shape != null else null
	if box == null:
		return
	if not scale.is_equal_approx(Vector3.ONE):
		box.size = Vector3(
			box.size.x * absf(scale.x),
			box.size.y * absf(scale.y),
			box.size.z * absf(scale.z))
		shape.position *= scale
		scale = Vector3.ONE
	if not shape.scale.is_equal_approx(Vector3.ONE):
		box.size = Vector3(
			box.size.x * absf(shape.scale.x),
			box.size.y * absf(shape.scale.y),
			box.size.z * absf(shape.scale.z))
		shape.scale = Vector3.ONE


func _ensure_unique_shape() -> void:
	var shape := get_node_or_null(^"Shape") as CollisionShape3D
	if shape == null or shape.shape == null:
		return
	if shape.shape.resource_local_to_scene:
		return
	shape.shape = shape.shape.duplicate()
	shape.shape.resource_local_to_scene = true


func _editor_shape_sig() -> Vector4:
	var shape := get_node_or_null(^"Shape") as CollisionShape3D
	var box := shape.shape as BoxShape3D if shape != null else null
	if box == null:
		return Vector4.ZERO
	return Vector4(box.size.x, box.size.y, box.size.z, shape.position.y)


func _hook_editor_shape() -> void:
	set_notify_transform(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and Engine.is_editor_hint():
		_refresh_gizmo()
	elif what == NOTIFICATION_CHILD_ORDER_CHANGED and Engine.is_editor_hint():
		_hook_editor_shape()
		_refresh_gizmo()


## Translucent box in the editor so you can see and resize turf in world.tscn.
## Built as an internal child, so it never writes into the saved scene.
func _refresh_gizmo() -> void:
	if _gizmo_queued or not Engine.is_editor_hint():
		return
	_gizmo_queued = true
	_update_gizmo.call_deferred()


func _update_gizmo() -> void:
	_gizmo_queued = false
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	if _gizmo == null or not is_instance_valid(_gizmo):
		_gizmo = Node3D.new()
		_gizmo.name = "_ZoneGizmo"
		add_child(_gizmo, false, Node.INTERNAL_MODE_BACK)
	var shape := get_node_or_null(^"Shape") as CollisionShape3D
	var box := shape.shape as BoxShape3D if shape != null else null
	var size := box.size if box != null else Vector3(8.0, 4.0, 8.0)
	var at := shape.position if shape != null else Vector3(0.0, 2.0, 0.0)
	var accent := GangCatalog.color(faction) if faction != &"" else Color(0.62, 0.64, 0.70)
	var fill := _gizmo.get_node_or_null(^"Fill") as MeshInstance3D
	if fill == null:
		fill = MeshInstance3D.new()
		fill.name = "Fill"
		fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_gizmo.add_child(fill, false, Node.INTERNAL_MODE_BACK)
	var mesh := BoxMesh.new()
	mesh.size = size
	fill.mesh = mesh
	fill.position = at
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(accent, 0.22)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	fill.material_override = mat
	var label := _gizmo.get_node_or_null(^"Label") as Label3D
	if label == null:
		label = Label3D.new()
		label.name = "Label"
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.font_size = 32
		label.outline_size = 8
		label.pixel_size = 0.014
		_gizmo.add_child(label, false, Node.INTERNAL_MODE_BACK)
	label.text = "%s\n%s" % [String(zone_id), _kind_id()]
	label.modulate = accent
	label.position = at + Vector3(0.0, size.y * 0.5 + 0.4, 0.0)
