class_name PlacedProp
extends StaticBody3D

## Generic prop produced by the build system when an item has no custom
## [member ItemData.placeable_scene]. Collision, visuals and the interaction
## volume are all derived from the ItemData, so adding a new placeable is
## purely a data change.

const GROUP := &"placed_prop"

var item_id: StringName = &""
var placed_by: int = 1

var _item: ItemData
var _visual: Node3D
var _interactable: Interactable
var _light: OmniLight3D
var _light_on: bool = true


func configure(id: StringName, peer: int) -> void:
	item_id = id
	placed_by = peer


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 16     # layer 5: PlacedProp
	collision_mask = 0
	set_meta(&"prop_item_id", item_id)
	_item = ItemDB.get_item(item_id)
	if _item == null:
		return
	_build_collision()
	_build_visual()
	_build_interactable()
	_build_behaviour()
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))


func _build_collision() -> void:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = _item.placement_size
	shape.shape = box
	shape.position.y = _item.placement_size.y * 0.5
	add_child(shape)


func _build_visual() -> void:
	_visual = Placeholder.placeable_visual_for(_item)
	if _visual != null:
		_visual.name = "Visual"
		add_child(_visual)


func _build_interactable() -> void:
	_interactable = Interactable.new()
	_interactable.name = "Interactable"
	_interactable.display_name = _item.display_name
	_interactable.verb = _default_verb()
	_interactable.max_distance = 2.8
	_interactable.visual_root_path = ^".."
	add_child(_interactable)

	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = _item.placement_size * 1.05
	shape.shape = box
	shape.position.y = _item.placement_size.y * 0.5
	_interactable.add_child(shape)

	_interactable.refresh_visuals()
	_interactable.interacted.connect(_on_interacted)


func _default_verb() -> String:
	match item_id:
		&"floor_lamp": return "Switch"
		_: return "Inspect"


func _build_behaviour() -> void:
	if item_id == &"floor_lamp":
		_light = OmniLight3D.new()
		_light.name = "Lamp"
		_light.position.y = _item.placement_size.y * 0.9
		_light.light_color = Color(1.0, 0.82, 0.55)
		_light.light_energy = 1.6
		_light.omni_range = 6.0
		_light.shadow_enabled = false
		# Keep the light cheap: it only affects things nearby.
		_light.distance_fade_enabled = true
		_light.distance_fade_begin = 18.0
		_light.distance_fade_length = 6.0
		add_child(_light)


func _on_interacted(player: Node) -> void:
	# rpc_id(1) from the server itself is invalid, so the host calls directly.
	var peer := (player as Player).peer_id
	var host := peer == NetUtil.SERVER_ID
	match item_id:
		&"floor_lamp":
			_toggle_light.rpc()
		_:
			if host:
				_inspect(_item.description)
			else:
				_inspect.rpc_id(peer, _item.description)


@rpc("authority", "call_local", "reliable")
func _toggle_light() -> void:
	if _light == null:
		return
	_light_on = not _light_on
	_light.visible = _light_on
	Sfx.play_at(&"ui_click", self, -12.0)


@rpc("authority", "call_remote", "reliable")
func _inspect(text: String) -> void:
	UIManager.toast(text, UIManager.ToastKind.INFO, 3.0)


func to_save_state() -> Dictionary:
	return {"light_on": _light_on}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	_light_on = bool((data as Dictionary).get("light_on", _light_on))
	if _light != null:
		_light.visible = _light_on
