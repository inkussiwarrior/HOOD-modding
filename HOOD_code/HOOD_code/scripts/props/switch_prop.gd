class_name SwitchProp
extends StaticBody3D

## Placeable prop with an E toggle. Used by the table lamp, floor lamp and radio.
## With [member plays_music] on (the radio) a [RadioSpeaker] plays random
## tracks while it is switched on.

const PropMesh := preload("res://scripts/props/prop_finish.gd")

@export var model_scene: PackedScene
@export var item_id: StringName = &"cozy_lantern"
@export var furniture_name: String = "Cozy Lantern"
@export var light_color: Color = Color(1.0, 0.78, 0.48)
@export var light_energy: float = 2.4
@export var light_range: float = 5.5
@export_range(0.05, 1.0, 0.01) var light_height_ratio: float = 0.72
@export var starts_on: bool = true
@export_group("Radio")
@export var plays_music: bool = false
@export var music_volume_db: float = -6.0
## Where the music fades out (metres): [constant RadioSpeaker.WORLD_RANGE],
## shop radios [constant RadioSpeaker.SHOP_RANGE].
@export var music_range: float = RadioSpeaker.WORLD_RANGE
## Distance the music holds its full level to before it falls off.
@export var music_unit_size: float = RadioSpeaker.WORLD_UNIT_SIZE

var _light: OmniLight3D
var _on: bool = true
var _interact: Interactable
var _speaker: RadioSpeaker


func _ready() -> void:
	add_to_group(&"placed_prop")
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_mount_model()
	_normalize_model_scale()
	PropMesh.flatten(self)
	var aabb := _model_aabb()
	_ensure_collision(aabb)
	_build_light(aabb)
	_build_speaker(aabb)
	_add_interactable(aabb)
	_on = starts_on
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	else:
		_apply_glow()
	SaveGame.mark_dirty(self)


## Save state ([SavePropCache]): gone from the tree, gone from the save.
func _exit_tree() -> void:
	SaveGame.mark_dirty(self)


func _mount_model() -> void:
	if has_node(^"Model"):
		return
	if model_scene == null:
		return
	var model := model_scene.instantiate() as Node3D
	if model == null:
		return
	model.name = "Model"
	add_child(model)


func _normalize_model_scale() -> void:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return
	var aabb := _local_aabb(model)
	if aabb.size.length() > 20.0:
		model.scale *= 0.01


func _model_aabb() -> AABB:
	var model := get_node_or_null(^"Model") as Node3D
	if model == null:
		return AABB(Vector3(-0.14, 0.0, -0.14), Vector3(0.28, 0.46, 0.28))
	return _local_aabb(model)


func _local_aabb(root: Node3D) -> AABB:
	var aabb := AABB()
	var started := false
	var nodes: Array[Node] = []
	if root is MeshInstance3D:
		nodes.append(root)
	nodes.append_array(root.find_children("*", "MeshInstance3D", true, false))
	for node: Node in nodes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var piece := _xform_to(mi, self) * mi.mesh.get_aabb()
		if not started:
			aabb = piece
			started = true
		else:
			aabb = aabb.merge(piece)
	if not started:
		return AABB(Vector3(-0.14, 0.0, -0.14), Vector3(0.28, 0.46, 0.28))
	return aabb


func _xform_to(node: Node3D, ancestor: Node) -> Transform3D:
	var xform := node.transform
	var current: Node = node.get_parent()
	while current != null and current != ancestor:
		if current is Node3D:
			xform = (current as Node3D).transform * xform
		current = current.get_parent()
	return xform


func _ensure_collision(aabb: AABB) -> void:
	if has_node(^"Shape"):
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = aabb.size.max(Vector3(0.2, 0.2, 0.2))
	col.shape = box
	col.position = aabb.get_center()
	add_child(col)


func _build_light(aabb: AABB) -> void:
	# No glow at all (shop radios): one light fewer in a room on its budget.
	if light_energy <= 0.0:
		return
	_light = OmniLight3D.new()
	_light.name = "Glow"
	var center := aabb.get_center()
	_light.position = Vector3(center.x, aabb.position.y + aabb.size.y * light_height_ratio, center.z)
	_light.light_color = light_color
	_light.light_energy = light_energy
	_light.light_specular = 0.0
	_light.omni_range = light_range
	_light.shadow_enabled = false
	_light.distance_fade_enabled = true
	_light.distance_fade_begin = 16.0
	_light.distance_fade_length = 6.0
	add_child(_light)


func _build_speaker(aabb: AABB) -> void:
	if not plays_music or has_meta(&"build_ghost"):
		return
	_speaker = RadioSpeaker.new()
	_speaker.name = "Speaker"
	_speaker.position = aabb.get_center()
	_speaker.volume_db = music_volume_db
	_speaker.unit_size = music_unit_size
	_speaker.max_distance = music_range
	add_child(_speaker)


func _add_interactable(aabb: AABB) -> void:
	_interact = Interactable.new()
	_interact.name = "Interactable"
	_interact.display_name = furniture_name
	_interact.verb = "Switch"
	_interact.max_distance = 2.6
	_interact.punch_on_interact = false
	_interact.visual_root_path = ^".."
	_interact.prompt_provider = _prompt
	add_child(_interact)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = aabb.size + Vector3(0.16, 0.12, 0.16)
	col.shape = box
	col.position = aabb.get_center()
	_interact.add_child(col)
	_interact.refresh_visuals()
	_interact.interacted.connect(_on_interacted)


func _prompt(_player: Node) -> String:
	if _on:
		return "Switch off %s" % furniture_name
	return "Switch on %s" % furniture_name


func _on_interacted(_player: Node) -> void:
	if NetUtil.is_server(self):
		_server_toggle()
	else:
		_rpc_request_toggle.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_toggle() -> void:
	if multiplayer.is_server():
		# Only from someone at the switch (any client could flip any breaker
		# on the map).
		var player := NetUtil.sender_player(self)
		if player == null or player.is_dead() \
				or player.global_position.distance_to(global_position) > 8.0:
			return
		_server_toggle()


func _server_toggle() -> void:
	_set_on(not _on)
	Sfx.play_at(&"ui_click", self, -12.0)
	if multiplayer.multiplayer_peer != null:
		_rpc_set_on.rpc(_on)


@rpc("authority", "call_remote", "reliable")
func _rpc_set_on(on: bool) -> void:
	if not NetUtil.from_server(self):
		return
	_set_on(on)


func _set_on(on: bool) -> void:
	_on = on
	SaveGame.mark_dirty(self)
	_apply_glow()


func _apply_glow() -> void:
	if _speaker != null:
		_speaker.set_on(_on)
	if _light == null:
		return
	_light.visible = _on
	_light.light_energy = light_energy if _on else 0.0


func to_save_state() -> Dictionary:
	return {"on": _on}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	_set_on(bool((data as Dictionary).get("on", _on)))
