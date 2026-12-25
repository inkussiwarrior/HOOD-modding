extends RefCounted

## `hood.world`: the city is the [WorldRuntime] scene. What is added here is
## built again each time a play session's world is up, on every peer that
## runs the mod (local nodes, not replicated: every player builds the same).
##
##   hood.world.add_block(Vector3(6, 0.4, 6), Transform3D(Basis(), Vector3(12, 0.2, 58)), Color.ORANGE, mod.id)
##   hood.world.add_scene("res://mods/mymod/skatepark.tscn", Transform3D(Basis(), Vector3(40, 0, 10)), mod.id)
##   hood.world.on_ready(func(world): print("city ready"))
##   hood.world_ready.connect(...)   # the same, as a signal on hood
##
## Positions are world coordinates: walk there and read player_position().

## Node under the world that holds every mod's additions.
const CONTENT_NAME := "HoodModContent"

var hood
## [{mod, make: Callable() -> Node3D}], built in order.
var _content: Array[Dictionary] = []
var _ready_cbs: Array[Callable] = []
## The [WorldRuntime] of the session that runs (null between sessions).
var current: Node = null


func _init(api: Variant) -> void:
	hood = api


## Hooks the world's ready step ([member WorldRuntime.ready_hooks]).
func attach() -> void:
	if not WorldRuntime.ready_hooks.has(_on_world_ready):
		WorldRuntime.ready_hooks.append(_on_world_ready)


## [param callback](world) once each session's world is up (now too, when one is).
func on_ready(callback: Callable) -> void:
	_ready_cbs.append(callback)
	if is_instance_valid(current):
		callback.call(current)


## A scene (PackedScene or res:// path) in the city at [param xform].
func add_scene(scene: Variant, xform: Transform3D = Transform3D.IDENTITY, mod_id: String = "") -> void:
	var packed: PackedScene = scene if scene is PackedScene else null
	if scene is String and ResourceLoader.exists(String(scene)):
		packed = load(String(scene)) as PackedScene
	if packed == null:
		hood.log_error("world.add_scene: cannot load %s" % [scene], mod_id)
		return
	add_node(func() -> Node3D:
		var node := packed.instantiate() as Node3D
		if node != null:
			node.transform = xform
		return node, mod_id)


## A solid box (floor, wall, ramp) of [param size] at [param xform].
func add_block(size: Vector3, xform: Transform3D = Transform3D.IDENTITY, color: Color = Color(0.5, 0.5, 0.5),
		mod_id: String = "") -> void:
	add_node(func() -> Node3D: return make_block(size, xform, color), mod_id)


## Whatever [param make]() returns, built for every session.
func add_node(make: Callable, mod_id: String = "") -> void:
	_content.append({"mod": mod_id, "make": make})
	if is_instance_valid(current):
		_spawn_one(_content[-1])


## A StaticBody3D box with its mesh and collider (layer 1, like the map).
static func make_block(size: Vector3, xform: Transform3D = Transform3D.IDENTITY,
		color: Color = Color(0.5, 0.5, 0.5)) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.transform = xform
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	box.material = mat
	mesh.mesh = box
	body.add_child(mesh)
	var shape := CollisionShape3D.new()
	var bounds := BoxShape3D.new()
	bounds.size = size
	shape.shape = bounds
	body.add_child(shape)
	return body


## Takes out what [param mod_id] added, from the list and from the world up
## now (tools and tests).
func forget_mod(mod_id: String) -> void:
	for i in range(_content.size() - 1, -1, -1):
		if String(_content[i]["mod"]) == mod_id:
			_content.remove_at(i)
	var root := current.get_node_or_null(NodePath(CONTENT_NAME)) if is_instance_valid(current) else null
	if root != null:
		for node: Node in root.get_children():
			if String(node.get_meta(&"hood_mod", "")) == mod_id:
				node.queue_free()


func player_position() -> Vector3:
	var p := hood.player() as Node3D
	return p.global_position if p != null else Vector3.ZERO


func _root() -> Node3D:
	if not is_instance_valid(current):
		return null
	var root := current.get_node_or_null(NodePath(CONTENT_NAME)) as Node3D
	if root == null:
		root = Node3D.new()
		root.name = CONTENT_NAME
		current.add_child(root)
	return root


func _spawn_one(entry: Dictionary) -> void:
	var root := _root()
	if root == null:
		return
	var node: Variant = (entry["make"] as Callable).call()
	if node is Node:
		(node as Node).set_meta(&"hood_mod", entry["mod"])
		root.add_child(node)
	else:
		hood.log_error("world: an add_node maker returned no node", entry["mod"])


func _on_world_ready(world: Node) -> void:
	current = world
	_build.call_deferred(world)


func _build(world: Node) -> void:
	if not is_instance_valid(world):
		return
	for entry: Dictionary in _content:
		_spawn_one(entry)
	if not _content.is_empty():
		hood.log_info("world ready: %d mod object(s) added" % _content.size())
	hood.world_ready.emit(world)
	for callback: Callable in _ready_cbs:
		if callback.is_valid():
			callback.call(world)
