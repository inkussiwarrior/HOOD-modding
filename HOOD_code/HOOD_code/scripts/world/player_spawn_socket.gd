@tool
class_name PlayerSpawnSocket
extends Marker3D

## Clean-save spawn spot for one crew slot. Drop four of these under the
## world's `SpawnPoints` node and move them in the editor. [WorldRuntime]
## gives each joining peer the lowest free [member slot]; the player keeps it
## for respawns until they leave. The marker's facing (-Z) is the spawn yaw.

const GROUP := &"player_spawn_socket"

## 1 = host, 2..4 = joiners in arrival order.
@export_range(1, 8) var slot: int = 1:
	set(value):
		slot = value
		_refresh_gizmo()

var _gizmo: Node3D
var _gizmo_queued := false


func _ready() -> void:
	add_to_group(GROUP)
	if Engine.is_editor_hint():
		gizmo_extents = maxf(gizmo_extents, 0.8)
		_refresh_gizmo()


func spawn_yaw() -> float:
	return global_rotation.y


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
		_gizmo.name = "_SpawnSocketGizmo"
		add_child(_gizmo, false, Node.INTERNAL_MODE_BACK)
	var accent := Color(0.35, 0.85, 0.45)
	var body := _gizmo.get_node_or_null(^"Body") as MeshInstance3D
	if body == null:
		body = MeshInstance3D.new()
		body.name = "Body"
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var capsule := CapsuleMesh.new()
		capsule.radius = 0.3
		capsule.height = 1.8
		body.mesh = capsule
		body.position = Vector3(0.0, 0.9, 0.0)
		_gizmo.add_child(body, false, Node.INTERNAL_MODE_BACK)
	var nose := _gizmo.get_node_or_null(^"Nose") as MeshInstance3D
	if nose == null:
		nose = MeshInstance3D.new()
		nose.name = "Nose"
		nose.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var box := BoxMesh.new()
		box.size = Vector3(0.12, 0.12, 0.5)
		nose.mesh = box
		nose.position = Vector3(0.0, 1.5, -0.4)
		_gizmo.add_child(nose, false, Node.INTERNAL_MODE_BACK)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(accent, 0.55)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	body.material_override = mat
	nose.material_override = mat
	var tag := _gizmo.get_node_or_null(^"Label") as Label3D
	if tag == null:
		tag = Label3D.new()
		tag.name = "Label"
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.no_depth_test = true
		tag.font_size = 28
		tag.outline_size = 8
		tag.pixel_size = 0.012
		_gizmo.add_child(tag, false, Node.INTERNAL_MODE_BACK)
	tag.text = "Spawn P%d" % slot
	tag.modulate = accent
	tag.position = Vector3(0.0, 2.2, 0.0)
