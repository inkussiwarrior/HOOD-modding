class_name WaterCooler
extends StaticBody3D

## Placeable cooler. E takes a sip (a small hunger top-up, like any drink) or,
## holding out a water can that is not full, refills it: the [WaterTap] it
## builds as its "Interactable", which also owns the sip cooldown.

@export var model_scene: PackedScene
@export var item_id: StringName = &"water_cooler"
@export var furniture_name: String = "Water Cooler"
@export_range(0.0, 100.0, 1.0) var hunger_fill: float = 6.0
## Seconds before the cooler takes another sip. Never shorter than the punch.
@export var sip_cooldown: float = 1.2

var _interact: WaterTap


func _ready() -> void:
	add_to_group(&"placed_prop")
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_mount_model()
	_normalize_model_scale()
	var aabb := _model_aabb()
	_ensure_collision(aabb)
	_add_interactable(aabb)


## True while a sip is still going down (every peer).
func is_cooling_down() -> bool:
	return _interact != null and _interact.is_cooling_down()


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
		return AABB(Vector3(-0.18, 0.0, -0.18), Vector3(0.36, 1.2, 0.36))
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
		return AABB(Vector3(-0.18, 0.0, -0.18), Vector3(0.36, 1.2, 0.36))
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
	box.size = aabb.size.max(Vector3(0.24, 0.5, 0.24))
	col.shape = box
	col.position = aabb.get_center()
	add_child(col)


func _add_interactable(aabb: AABB) -> void:
	_interact = WaterTap.new()
	_interact.name = "Interactable"
	_interact.display_name = furniture_name
	_interact.max_distance = 2.6
	_interact.visual_root_path = ^".."
	_interact.hunger_fill = hunger_fill
	_interact.sip_cooldown = sip_cooldown
	add_child(_interact)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = aabb.size + Vector3(0.16, 0.12, 0.16)
	col.shape = box
	col.position = aabb.get_center()
	_interact.add_child(col)
	_interact.refresh_visuals()
