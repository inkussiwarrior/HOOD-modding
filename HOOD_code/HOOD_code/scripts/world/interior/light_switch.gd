extends Node3D

## Wall switch for one room of a [BuildingInterior]: E turns the room's
## ceiling lights off and on for everyone. Built by the interior in game only,
## at the same path on every peer. +Z points out of the wall.

const PLATE := Vector3(0.085, 0.125, 0.012)
const ROCKER := Vector3(0.03, 0.05, 0.014)
const ROCKER_TILT := 0.32

var _lights: Array = []
var _layer := 1
var _on := true
var _rocker: MeshInstance3D

static var _plate_mesh: BoxMesh
static var _rocker_mesh: BoxMesh


func setup(lights: Array, layer: int) -> void:
	_lights = lights
	_layer = layer


func _ready() -> void:
	var plate := MeshInstance3D.new()
	plate.name = "Plate"
	_ensure_meshes()
	plate.mesh = _plate_mesh
	plate.position.z = PLATE.z * 0.5
	plate.layers = _layer
	plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(plate)
	_rocker = MeshInstance3D.new()
	_rocker.name = "Rocker"
	_rocker.mesh = _rocker_mesh
	_rocker.position.z = PLATE.z + ROCKER.z * 0.3
	_rocker.layers = _layer
	_rocker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_rocker)
	var interact := Interactable.new()
	interact.name = "Interactable"
	interact.display_name = "Lights"
	interact.verb = "Switch"
	interact.max_distance = 2.4
	interact.punch_on_interact = false
	interact.visual_root_path = ^".."
	interact.prompt_provider = _prompt
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.26, 0.3, 0.16)
	col.shape = box
	col.position.z = 0.06
	interact.add_child(col)
	add_child(interact)
	interact.interacted.connect(_on_interacted)
	if NetUtil.is_server(self) and not Engine.is_editor_hint():
		Net.peer_ready.connect(_on_peer_ready)
	_apply()


## Plate and rocker meshes (with their materials) shared by every switch in
## the city: one switch per room each built its own two meshes and materials.
static func _ensure_meshes() -> void:
	if _plate_mesh != null:
		return
	_plate_mesh = BoxMesh.new()
	_plate_mesh.size = PLATE
	_plate_mesh.material = _material(Color(0.86, 0.84, 0.78))
	_rocker_mesh = BoxMesh.new()
	_rocker_mesh.size = ROCKER
	_rocker_mesh.material = _material(Color(0.95, 0.94, 0.9))


static func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return mat


func _prompt(_player: Node) -> String:
	return "Turn off the lights" if _on else "Turn on the lights"


func _on_interacted(_player: Node) -> void:
	if not NetUtil.is_server(self):
		return
	_on = not _on
	_apply()
	if multiplayer.multiplayer_peer != null:
		_rpc_set_on.rpc(_on)


func _on_peer_ready(peer_id: int) -> void:
	if not _on and is_inside_tree():
		_rpc_set_on.rpc_id(peer_id, _on)


@rpc("authority", "call_remote", "reliable")
func _rpc_set_on(on: bool) -> void:
	if not NetUtil.from_server(self):
		return
	_on = on
	_apply()


func is_on() -> bool:
	return _on


func _apply() -> void:
	for light: Variant in _lights:
		if is_instance_valid(light):
			(light as Light3D).visible = _on
	if _rocker != null:
		_rocker.rotation.x = -ROCKER_TILT if _on else ROCKER_TILT
