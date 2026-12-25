@tool
class_name ContactPost
extends Marker3D

## Where a gang contact stands. Drop one in the map, set [member contact_id]
## to a row from [ContactCatalog], and the server spawns that person here
## once the family rank that unlocks them is reached (until then they are not
## in the world at all). A `story_lead` contact (Zakaria) stands there before
## the story introduces them and gives a short brush-off until then. Skips
## contacts marked `world_placed`; they already live in the map.
##
## Nothing else is needed to add a contact to the world.

const GROUP := &"contact_post"

@export var contact_id: StringName = &"":
	set(value):
		contact_id = value
		update_configuration_warnings()
		_refresh_gizmo()
## Which way they face, in degrees around Y. Rotating the marker in the
## viewport writes this back, so you can aim them by eye in world.tscn.
@export_range(-180.0, 180.0, 1.0) var facing_degrees: float = 0.0:
	set(value):
		facing_degrees = value
		if Engine.is_editor_hint() and is_inside_tree():
			rotation.y = deg_to_rad(facing_degrees)
		_refresh_gizmo()
## Spawn only after this household quest flag is done. Empty = no gate.
@export var show_if_done: StringName = &""
## Despawn once this household quest flag is done. Empty = stay.
@export var hide_if_done: StringName = &""

## Gives up after this many tries if the world never accepts a spawn.
const MAX_RETRIES := 20

var _npc: Node3D
var _retries: int = 0
var _retrying := false
var _gizmo: Node3D
var _gizmo_queued := false


func _ready() -> void:
	add_to_group(GROUP)
	if Engine.is_editor_hint():
		gizmo_extents = maxf(gizmo_extents, 1.4)
		rotation.y = deg_to_rad(facing_degrees)
		set_notify_transform(true)
		_refresh_gizmo()
		return
	if Gangs != null:
		Gangs.gangs_changed.connect(_sync)
	if QuestLog != null and QuestLog.has_signal("quests_changed"):
		QuestLog.quests_changed.connect(_sync)
	if Net != null and not Net.session_started.is_connected(_sync):
		Net.session_started.connect(_sync)
	_sync.call_deferred()


func _notification(what: int) -> void:
	if what != NOTIFICATION_TRANSFORM_CHANGED or not Engine.is_editor_hint():
		return
	var yaw := rad_to_deg(rotation.y)
	if not is_equal_approx(yaw, facing_degrees):
		facing_degrees = yaw


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	if contact_id == &"":
		out.append("Set contact_id to a row in ContactCatalog.")
	elif not ContactCatalog.has_contact(contact_id):
		out.append("Unknown contact_id: %s" % contact_id)
	return out


func _sync() -> void:
	if not NetUtil.is_host() or contact_id == &"":
		return
	if not ContactCatalog.has_contact(contact_id):
		return
	if ContactCatalog.world_placed(contact_id):
		return
	var want := _quest_allows()
	var have := is_instance_valid(_npc) or _adopt_existing()
	if want == have:
		return
	if not want:
		_despawn()
		return
	_retries = 0
	if not _spawn():
		_retry_soon()


func _spawn() -> bool:
	if WorldRuntime.current == null:
		return false
	var made := WorldRuntime.spawn_npc(&"gang_contact", global_position, 0.0, "",
		ContactCatalog.model_path(contact_id), NodePath(), 0.0,
		{"contact": contact_id, "yaw": deg_to_rad(facing_degrees)})
	_npc = made as Node3D
	if _npc == null:
		return false
	_npc.tree_exiting.connect(_on_npc_gone, CONNECT_ONE_SHOT)
	return true


## The world is not always ready to spawn when a post first wakes up.
func _retry_soon() -> void:
	if _retrying or _retries >= MAX_RETRIES:
		return
	_retrying = true
	_retries += 1
	await get_tree().create_timer(0.75).timeout
	_retrying = false
	if not is_inside_tree() or is_instance_valid(_npc) or _adopt_existing():
		return
	if not _quest_allows():
		return
	if not _spawn():
		_retry_soon()


func _quest_allows() -> bool:
	# Nobody turns up before the family rank that unlocks them.
	if Gangs != null and not Gangs.rank_at_least(ContactCatalog.unlock_rank(contact_id)):
		return false
	if QuestLog == null:
		return show_if_done == &""
	if show_if_done != &"" and not QuestLog.is_done(show_if_done):
		return false
	if hide_if_done != &"" and QuestLog.is_done(hide_if_done):
		return false
	return true


## A contact already standing in the world under this id (the post lost its
## pointer, e.g. the body was re-parented) is taken back instead of spawning a
## second copy that would outlive the despawn.
func _adopt_existing() -> bool:
	if not is_inside_tree() or contact_id == &"":
		return false
	for node: Node in get_tree().get_nodes_in_group(ContactCatalog.GROUP):
		var body := node as Node3D
		if body == null or body.is_queued_for_deletion():
			continue
		if StringName(body.get(&"contact")) != contact_id:
			continue
		_npc = body
		if not _npc.tree_exiting.is_connected(_on_npc_gone):
			_npc.tree_exiting.connect(_on_npc_gone, CONNECT_ONE_SHOT)
		return true
	return false


func _despawn() -> void:
	if is_instance_valid(_npc):
		_npc.queue_free()
	_npc = null


func _on_npc_gone() -> void:
	_npc = null


## Editor-only stand-in so you can place them in world.tscn without opening
## this scene on its own. Internal children are not saved.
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
		_gizmo.name = "_ContactGizmo"
		add_child(_gizmo, false, Node.INTERNAL_MODE_BACK)
	var accent := Color(0.86, 0.72, 0.38)
	var title := String(contact_id)
	if ContactCatalog.has_contact(contact_id):
		accent = GangCatalog.color(ContactCatalog.gang_of(contact_id))
		title = "%s\n%s" % [ContactCatalog.display_name(contact_id),
			ContactCatalog.role(contact_id)]
	_ensure_mesh(_gizmo, "Body", _capsule_mesh(0.22, 1.7), accent, Vector3(0.0, 0.85, 0.0))
	_ensure_mesh(_gizmo, "Facing", _arrow_mesh(), accent, Vector3(0.0, 0.95, -0.55),
		Vector3(deg_to_rad(-90.0), 0.0, 0.0))
	var label := _gizmo.get_node_or_null(^"Label") as Label3D
	if label == null:
		label = Label3D.new()
		label.name = "Label"
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.font_size = 28
		label.outline_size = 8
		label.pixel_size = 0.012
		_gizmo.add_child(label, false, Node.INTERNAL_MODE_BACK)
	label.text = title
	label.modulate = accent
	label.position = Vector3(0.0, 2.15, 0.0)


func _ensure_mesh(host: Node3D, node_name: String, mesh: Mesh, color: Color,
		at: Vector3, rot := Vector3.ZERO) -> void:
	var vis := host.get_node_or_null(NodePath(node_name)) as MeshInstance3D
	if vis == null:
		vis = MeshInstance3D.new()
		vis.name = node_name
		vis.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		host.add_child(vis, false, Node.INTERNAL_MODE_BACK)
	vis.mesh = mesh
	vis.position = at
	vis.rotation = rot
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(color, 0.72)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	vis.material_override = mat


func _capsule_mesh(radius: float, height: float) -> CapsuleMesh:
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = height
	return mesh


func _arrow_mesh() -> PrismMesh:
	var mesh := PrismMesh.new()
	mesh.size = Vector3(0.28, 0.7, 0.12)
	return mesh
