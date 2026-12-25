extends StaticBody3D

## Desk computer in a shop's back office. Once the crew owns the business, E
## opens the store manager ([StoreManagerWindow]) bound to [member business].
## Before that the screen sits on a lock page.

const GROUP := &"store_computer"
const SCREEN_ON := Color(0.98, 0.66, 0.26)
const SCREEN_LOCKED := Color(0.32, 0.36, 0.42)

@export var business: StringName = &""

var _interact: Interactable
var _screen_mat: StandardMaterial3D
var _light: OmniLight3D


func _ready() -> void:
	var claimed := BuildingInterior.claim_business(self, business)
	if claimed != business:
		business = claimed
	add_to_group(GROUP)
	collision_layer = 16
	collision_mask = 0
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact != null:
		_interact.verb = "Use"
		_interact.max_distance = 3.2
		_interact.visual_root_path = ^"../Visual"
		_interact.punch_on_interact = false
		_interact.sound_on_interact = &"ui_open"
		_interact.prompt_provider = _prompt
		_interact.info_provider = func(_p: Node) -> bool: return Stores == null or not Stores.owned(business)
		_interact.refresh_visuals()
	_normalize_models()
	var screen := get_node_or_null(^"Visual/Screen") as MeshInstance3D
	if screen != null:
		if screen.mesh == null:
			var quad := QuadMesh.new()
			quad.size = Vector2(0.34, 0.25)
			screen.mesh = quad
			screen.rotate_object_local(Vector3.UP, PI)
			screen.translate_object_local(Vector3(0.0, 0.0, 0.075))
		_screen_mat = StandardMaterial3D.new()
		_screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_screen_mat.emission_enabled = true
		_screen_mat.emission_energy_multiplier = 1.5
		screen.material_override = _screen_mat
	_light = get_node_or_null(^"Visual/ScreenLight") as OmniLight3D
	if Turf != null and not Turf.turf_changed.is_connected(_refresh):
		Turf.turf_changed.connect(_refresh)
	_refresh()


func activate_local(_player: Node) -> void:
	if _interact == null:
		return
	if Stores != null and Stores.owned(business):
		_interact.opens_window = &"store_manager"
		return
	_interact.opens_window = &""
	UIManager.toast("Buy %s in the Mission Planner first." % Turf.shop_name(business),
		UIManager.ToastKind.WARN, 2.6)


func _prompt(_player: Node) -> String:
	if Stores != null and Stores.owned(business):
		return "Use the store manager"
	return "Buy this shop first"


func _refresh() -> void:
	var color := SCREEN_ON if Stores != null and Stores.owned(business) else SCREEN_LOCKED
	if _screen_mat != null:
		_screen_mat.albedo_color = color
		_screen_mat.emission = color
	if _light != null:
		_light.light_color = color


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
