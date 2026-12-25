class_name CoffeeMachine
extends StaticBody3D

## Placeable coffee machine. E starts a short brew, then a drinkable coffee
## drops from [member spawn_point_path] (move that Marker3D in the scene).

@export var model_scene: PackedScene
@export var item_id: StringName = &"coffee_machine"
@export var furniture_name: String = "Coffee Machine"
@export var coffee_item_id: StringName = &"coffee"
@export var brew_seconds: float = 2.2
@export var brew_cost: int = 1
@export var spawn_point_path: NodePath = ^"CoffeeSpawn"
@export var drop_impulse := Vector3(0.0, -1.1, 0.08)

var _brewing := false
var _interact: Interactable
var _brew_timer: Timer
var _gurgle_timer: Timer
var _model: Node3D
var _model_rest: Transform3D
var _shake_time: float = 0.0


func _ready() -> void:
	add_to_group(&"placed_prop")
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	_mount_model()
	_normalize_model_scale()
	var aabb := _model_aabb()
	_ensure_collision(aabb)
	_ensure_spawn_point(aabb)
	_add_interactable(aabb)
	_brew_timer = Timer.new()
	_brew_timer.name = "BrewTimer"
	_brew_timer.one_shot = true
	_brew_timer.timeout.connect(_finish_brew)
	add_child(_brew_timer)
	_gurgle_timer = Timer.new()
	_gurgle_timer.name = "GurgleTimer"
	_gurgle_timer.wait_time = 0.7
	_gurgle_timer.timeout.connect(_play_gurgle)
	add_child(_gurgle_timer)
	_cache_model()
	set_process(false)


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
		return AABB(Vector3(-0.16, 0.0, -0.16), Vector3(0.32, 0.4, 0.32))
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
		return AABB(Vector3(-0.16, 0.0, -0.16), Vector3(0.32, 0.4, 0.32))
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
	box.size = aabb.size.max(Vector3(0.22, 0.28, 0.22))
	col.shape = box
	col.position = aabb.get_center()
	add_child(col)


func _ensure_spawn_point(aabb: AABB) -> void:
	if get_node_or_null(spawn_point_path) != null:
		return
	var marker := Marker3D.new()
	marker.name = "CoffeeSpawn"
	marker.position = Vector3(aabb.get_center().x, aabb.position.y + aabb.size.y * 0.45,
		aabb.position.z + aabb.size.z * 0.55)
	add_child(marker)
	spawn_point_path = marker.get_path()


func _add_interactable(aabb: AABB) -> void:
	_interact = Interactable.new()
	_interact.name = "Interactable"
	_interact.display_name = furniture_name
	_interact.verb = "Brew"
	_interact.max_distance = 2.6
	_interact.visual_root_path = ^".."
	_interact.prompt_provider = _prompt
	_interact.info_provider = func(_p: Node) -> bool: return _brewing
	add_child(_interact)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = aabb.size + Vector3(0.18, 0.12, 0.18)
	col.shape = box
	col.position = aabb.get_center()
	_interact.add_child(col)
	_interact.refresh_visuals()
	_interact.interacted.connect(_on_interacted)


func _prompt(_player: Node) -> String:
	if _brewing:
		return "Brewing..."
	if brew_cost <= 0:
		return "Brew Coffee"
	return "Brew Coffee (%s)" % GameState.format_money(brew_cost)


func _on_interacted(player: Node) -> void:
	if not NetUtil.is_server(self):
		return
	if _brewing:
		return
	var p := player as Player
	if p == null:
		return
	if brew_cost > 0 and not GameState.try_pay(brew_cost, CardSellers.COFFEE_MACHINE, p):
		_tell(p, GameState.pay_refusal(brew_cost, CardSellers.COFFEE_MACHINE, p))
		return
	_brewing = true
	_start_brew_fx()
	_rpc_set_brewing.rpc(true)
	_brew_timer.start(maxf(brew_seconds, 0.4))


func _finish_brew() -> void:
	_gurgle_timer.stop()
	_brewing = false
	_stop_shake()
	_rpc_set_brewing.rpc(false)
	if not NetUtil.is_server(self):
		return
	var at := _spawn_position()
	WorldRuntime.spawn_pickup(coffee_item_id, 1, at, drop_impulse, -1, false)
	Sfx.play_at(&"coffee_done", self, -8.0)
	_rpc_brew_done.rpc()


func _spawn_position() -> Vector3:
	var marker := get_node_or_null(spawn_point_path) as Marker3D
	if marker != null:
		return marker.global_position
	return global_position + Vector3(0.0, 0.3, 0.2)


func _play_gurgle() -> void:
	Sfx.play_at(&"coffee_brew", self, -10.0, randf_range(0.92, 1.08))


func _cache_model() -> void:
	_model = get_node_or_null(^"Model") as Node3D
	if _model != null:
		_model_rest = _model.transform


func _start_brew_fx() -> void:
	_play_gurgle()
	if _gurgle_timer != null:
		_gurgle_timer.start()
	_start_shake()


func _start_shake() -> void:
	_cache_model()
	_shake_time = 0.0
	set_process(true)


func _stop_shake() -> void:
	set_process(false)
	if _model != null:
		_model.transform = _model_rest


func _process(delta: float) -> void:
	if not _brewing or _model == null:
		_stop_shake()
		return
	_shake_time += delta
	var t := _shake_time
	var squash := 1.0 + sin(t * 26.0) * 0.035
	var stretch := 1.0 + cos(t * 31.0) * 0.028
	var wobble := Transform3D(
		Basis.from_euler(Vector3(sin(t * 29.0) * 0.045, cos(t * 17.0) * 0.02, cos(t * 33.0) * 0.055))
			.scaled(Vector3(squash, stretch, squash)),
		Vector3(sin(t * 34.0) * 0.004, absf(sin(t * 40.0)) * 0.006, cos(t * 28.0) * 0.003))
	_model.transform = _model_rest * wobble


func _tell(player: Player, text: String) -> void:
	if player.peer_id == NetUtil.SERVER_ID:
		UIManager.toast(text, UIManager.ToastKind.WARN, 1.8)
	else:
		_rpc_toast.rpc_id(player.peer_id, text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_toast(text: String) -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	UIManager.toast(text, UIManager.ToastKind.WARN, 1.8)


@rpc("authority", "call_remote", "reliable")
func _rpc_set_brewing(on: bool) -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	_brewing = on
	if on:
		_start_brew_fx()
	else:
		if _gurgle_timer != null:
			_gurgle_timer.stop()
		_stop_shake()


@rpc("authority", "call_remote", "reliable")
func _rpc_brew_done() -> void:
	if not NetUtil.from_server(self) and multiplayer.multiplayer_peer != null:
		return
	Sfx.play_at(&"coffee_done", self, -8.0)
