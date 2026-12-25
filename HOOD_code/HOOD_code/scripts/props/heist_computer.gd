extends StaticBody3D

## Desk + tower + monitor + keyboard in the Kastel HQ. E opens the Mission
## Planner (KASTEL OS) on the local client; nothing runs on the server for that. The
## monitor glass glows so the desk reads as "the computer" from across the room.

const GROUP := &"heist_computer"
const SCREEN_ON := Color(0.36, 0.86, 0.62)
const SCREEN_BUSY := Color(0.92, 0.32, 0.26)

var _interact: Interactable
var _screen: MeshInstance3D
var _screen_mat: StandardMaterial3D
var _light: OmniLight3D


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 16
	collision_mask = 0
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact != null:
		_interact.display_name = "Mission Planner"
		_interact.verb = "Use"
		_interact.opens_window = &"mission_planner"
		_interact.max_distance = 3.2
		_interact.visual_root_path = ^"../Visual"
		_interact.punch_on_interact = false
		_interact.sound_on_interact = &"ui_open"
		_interact.refresh_visuals()
	_normalize_models()
	_screen = get_node_or_null(^"Visual/Screen") as MeshInstance3D
	if _screen != null:
		if _screen.mesh == null:
			var quad := QuadMesh.new()
			quad.size = Vector2(0.34, 0.25)
			_screen.mesh = quad
			# The monitor glass is on the model's -Z face; the quad faces +Z.
			_screen.rotate_object_local(Vector3.UP, PI)
			_screen.translate_object_local(Vector3(0.0, 0.0, 0.075))
		_screen_mat = StandardMaterial3D.new()
		_screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_screen_mat.albedo_color = SCREEN_ON
		_screen_mat.emission_enabled = true
		_screen_mat.emission = SCREEN_ON
		_screen_mat.emission_energy_multiplier = 1.6
		_screen.material_override = _screen_mat
	_light = get_node_or_null(^"Visual/ScreenLight") as OmniLight3D
	if Heists != null and not Heists.heists_changed.is_connected(_refresh):
		Heists.heists_changed.connect(_refresh)
	_refresh()


## Some furniture GLBs are authored in centimetres. Same guard as desk.gd.
func _normalize_models() -> void:
	var visual := get_node_or_null(^"Visual")
	if visual == null:
		return
	for child: Node in visual.get_children():
		var model := child as Node3D
		if model == null or model is MeshInstance3D or model is Light3D:
			continue
		var aabb := AABB()
		var started := false
		for node: Node in model.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			var piece := mi.mesh.get_aabb()
			aabb = piece if not started else aabb.merge(piece)
			started = true
		if started and aabb.size.length() > 20.0:
			model.scale *= 0.01


func _refresh() -> void:
	var busy := Heists != null and not Heists.is_idle()
	var color := SCREEN_BUSY if busy else SCREEN_ON
	if _screen_mat != null:
		_screen_mat.albedo_color = color
		_screen_mat.emission = color
	if _light != null:
		_light.light_color = color
