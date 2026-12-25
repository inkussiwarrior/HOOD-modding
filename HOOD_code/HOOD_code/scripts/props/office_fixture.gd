class_name OfficeFixture
extends StaticBody3D

## Placeable office furniture with no E prompt. Collision can be authored
## in the scene as a child named `Shape`; otherwise one is built from the mesh.

const PropMesh := preload("res://scripts/props/prop_finish.gd")

@export var model_scene: PackedScene
@export var item_id: StringName = &"file_cabinet_small"
@export var furniture_name: String = "File Cabinet"
## Optional group for later gameplay (the oven uses &"oven").
@export var extra_group: StringName = &""


func _ready() -> void:
	add_to_group(&"placed_prop")
	if extra_group != &"":
		add_to_group(extra_group)
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_mount_model()
	_normalize_model_scale()
	PropMesh.flatten(self)
	_ensure_collision(_model_aabb())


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
		return AABB(Vector3(-0.22, 0.0, -0.22), Vector3(0.44, 1.2, 0.44))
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
		return AABB(Vector3(-0.22, 0.0, -0.22), Vector3(0.44, 1.2, 0.44))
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
	box.size = aabb.size.max(Vector3(0.3, 0.4, 0.3))
	col.shape = box
	col.position = aabb.get_center()
	add_child(col)
