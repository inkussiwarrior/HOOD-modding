class_name ZakariaRack
extends StorageContainer

const Catalog := preload("res://scripts/props/zakaria_catalog.gd")

## Zakaria's bench (`Gameplay/ZakariaBench` in Kastel HQ). Runs his printer
## queue. Players build from his window ([constant WINDOW_ID], opened from
## "Build me a printer" in his dialogue): BUILD takes the recipe's materials
## out of the builder's bag here on the server and queues the job. Finished
## printers wait as stock; the HQ [PrinterTable] moves them onto its slots.
## Not a shelf you stock by hand.

signal stock_changed
signal jobs_changed

const WINDOW_ID := &"zakaria_rack"

var _stock: Dictionary = {}
var _jobs: Array[Dictionary] = []


func _ready() -> void:
	refund_item_id = &""
	storage_label = "Zakaria's Rack"
	slot_count = 16
	super._ready()
	add_to_group(Catalog.GROUP)
	_mount_model()
	_normalize_model_scale()
	var aabb := _model_aabb()
	_ensure_collision(aabb)
	_fit_interactable(aabb)
	if interactable != null:
		interactable.enabled = false
		interactable.opens_window = &""
		interactable.monitorable = false
		interactable.collision_layer = 0
	if inventory != null and not inventory.changed.is_connected(_on_stock_moved):
		inventory.changed.connect(_on_stock_moved)
	if NetUtil.is_server(self):
		set_process(true)
	else:
		set_process(false)
		_rpc_request_sync.rpc_id(1)


func _process(_delta: float) -> void:
	if not NetUtil.is_server(self):
		return
	_tick_jobs()


func _mount_model() -> void:
	if has_node(^"Model"):
		return
	var packed := load("res://assets/Furniture/Racks/ZakariasRack.glb") as PackedScene
	if packed == null:
		return
	var model := packed.instantiate() as Node3D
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
		return AABB(Vector3(-0.4, 0.0, -0.3), Vector3(0.8, 1.8, 0.6))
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
		return AABB(Vector3(-0.4, 0.0, -0.3), Vector3(0.8, 1.8, 0.6))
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
	var col := get_node_or_null(^"Shape") as CollisionShape3D
	if col == null:
		col = CollisionShape3D.new()
		col.name = "Shape"
		add_child(col)
	var box := BoxShape3D.new()
	box.size = aabb.size.max(Vector3(0.4, 0.8, 0.3))
	col.shape = box
	col.position = aabb.get_center()


func _fit_interactable(aabb: AABB) -> void:
	if interactable == null:
		return
	var col := interactable.get_node_or_null(^"Shape") as CollisionShape3D
	if col == null:
		col = CollisionShape3D.new()
		col.name = "Shape"
		interactable.add_child(col)
	var box := BoxShape3D.new()
	box.size = aabb.size + Vector3(0.22, 0.16, 0.22)
	col.shape = box
	col.position = aabb.get_center()


## Talking to Zakaria counts. The bench sits across the room from him.
const TALK_REACH := 8.0
## His contact row ([ContactCatalog]) and the old vendor archetype.
const CONTACT := &"kastel_zakaria"
const VENDOR_ARCHETYPE := &"gaimania_zakaria"


func _in_reach(player: Player) -> bool:
	if super._in_reach(player):
		return true
	if player == null:
		return false
	for node: Node in get_tree().get_nodes_in_group(&"npc"):
		var npc := node as Npc
		if npc == null or (npc.archetype != VENDOR_ARCHETYPE
				and not (npc is GangContactNpc and (npc as GangContactNpc).contact == CONTACT)):
			continue
		if player.global_position.distance_to(npc.global_position) <= TALK_REACH:
			return true
	return false


func _prompt(_player: Node) -> String:
	if _jobs.is_empty():
		return "Zakaria's bench"
	var job: Dictionary = _jobs[0]
	var item := ItemDB.get_item(StringName(job.get("id", &"")))
	var name := item.display_name if item != null else "Printer"
	var left := float(job.get("done_at", 0.0)) - GameState.clock()
	return "Building %s  %s" % [name, Catalog.format_eta(left)]


func _open_ui_local() -> void:
	var window := UIManager.find_window(WINDOW_ID)
	if window == null:
		push_warning("ZakariaRack: window is not registered.")
		return
	if window.has_method("bind_container"):
		window.call("bind_container", self)
	UIManager.open(WINDOW_ID)


func _on_stock_moved() -> void:
	pass


func reset_for_new_game() -> void:
	super.reset_for_new_game()
	_stock.clear()
	_jobs.clear()
	if NetUtil.is_server(self):
		_broadcast_state()
	stock_changed.emit()
	jobs_changed.emit()


func accepts_item(id: StringName) -> bool:
	return Catalog.accepts(id)


func stock_of(id: StringName) -> int:
	return int(_stock.get(String(id), 0))


func jobs() -> Array[Dictionary]:
	return _jobs.duplicate(true)


func queue_length() -> int:
	return _jobs.size()


func request_take(item_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_take(_local_peer(), item_id)
	else:
		_rpc_request_take.rpc_id(1, item_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_take(item_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_take(multiplayer.get_remote_sender_id(), item_id)


func _server_take(peer: int, item_id: StringName) -> void:
	var player := _find_player(peer)
	if player == null or not _in_reach(player):
		_reject(peer, "Too far.")
		return
	if not MoneyPrinterCatalog.is_printer(item_id) or stock_of(item_id) <= 0:
		_reject(peer, "Not ready yet.")
		return
	var data := ItemDB.get_item(item_id)
	var pocket := data == null or not data.is_carry_only()
	if pocket and (player.inventory == null or player.inventory.first_fit(item_id) < 0):
		_reject(peer, "No space left.")
		return
	if not take_stock(item_id, 1):
		return
	if WorldRuntime.give_item(player, item_id, 1) > 0:
		var key := String(item_id)
		_stock[key] = stock_of(item_id) + 1
		_broadcast_state()
		stock_changed.emit()
		_reject(peer, "No space left.")
		return
	var item := ItemDB.get_item(item_id)
	var name := item.display_name if item != null else "printer"
	if QuestLog != null:
		QuestLog.note_event(&"zakaria_printer")
	_tell(peer, "Take the %s." % name)


## Server: [param amount] finished printers join the stock, as if built here
## (an old save's printers off Kastel HQ's removed racks, [SaveGame]).
func server_add_stock(id: StringName, amount: int = 1) -> void:
	if not NetUtil.is_server(self) or amount <= 0 or not MoneyPrinterCatalog.is_printer(id):
		return
	_stock[String(id)] = stock_of(id) + amount
	_broadcast_state()
	stock_changed.emit()


func take_stock(id: StringName, amount: int = 1) -> bool:
	if not NetUtil.is_server(self) or amount <= 0:
		return false
	if stock_of(id) < amount:
		return false
	var key := String(id)
	_stock[key] = stock_of(id) - amount
	if int(_stock[key]) <= 0:
		_stock.erase(key)
	_broadcast_state()
	stock_changed.emit()
	return true


func request_build(recipe_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_build(_local_peer(), recipe_id)
	else:
		_rpc_request_build.rpc_id(1, recipe_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_build(recipe_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_build(multiplayer.get_remote_sender_id(), recipe_id)


## Server: [param peer] asks for [param recipe_id]. The materials come out of
## their bag (paid units only) and the job goes on the queue; the window shows
## it running. Notes `zakaria_build` for the story. Returns why not, or "".
func _server_build(peer: int, recipe_id: StringName) -> String:
	var player := _find_player(peer)
	if player == null or not _in_reach(player):
		_reject(peer, "Too far.")
		return "Too far."
	var recipe := ItemDB.get_recipe(recipe_id)
	if recipe == null or recipe.station != Catalog.STATION \
			or not MoneyPrinterCatalog.is_printer(recipe.output_id):
		return "Unknown printer."
	var bag := player.inventory
	if not Catalog.can_pay(bag, recipe):
		_reject(peer, "Not enough materials.")
		return "Not enough materials."
	var inputs := recipe.get_all_inputs()
	for id: Variant in inputs:
		bag.remove_paid(StringName(id), int(inputs[id]))
	_queue_job(recipe)
	_broadcast_state()
	jobs_changed.emit()
	if QuestLog != null:
		QuestLog.note_event(&"zakaria_build", {"item": recipe.output_id, "recipe": recipe.id})
	return ""


func _queue_job(recipe: RecipeData) -> void:
	var started_at := _next_slot_clock()
	_jobs.append({
		"id": String(recipe.output_id),
		"started_at": started_at,
		"done_at": started_at + Catalog.job_days(),
	})


func _next_slot_clock() -> float:
	var t := GameState.clock()
	if not _jobs.is_empty():
		t = maxf(t, float(_jobs.back().get("done_at", t)))
	return t


func _tick_jobs() -> void:
	if _jobs.is_empty():
		return
	var now := GameState.clock()
	var finished: PackedStringArray = []
	while not _jobs.is_empty() and float(_jobs[0].get("done_at", INF)) <= now + 0.0001:
		var job: Dictionary = _jobs.pop_front()
		var id := StringName(str(job.get("id", "")))
		if MoneyPrinterCatalog.is_printer(id):
			var key := String(id)
			_stock[key] = int(_stock.get(key, 0)) + 1
			var item := ItemDB.get_item(id)
			finished.append(item.display_name if item != null else key)
	if finished.is_empty():
		return
	_broadcast_state()
	stock_changed.emit()
	jobs_changed.emit()
	if QuestLog != null:
		QuestLog.note_event(&"zakaria_printer")
	_announce.rpc("Ready to take: %s." % ", ".join(finished))


func _tell(peer: int, text: String) -> void:
	if peer <= 1:
		UIManager.toast(text, UIManager.ToastKind.INFO)
	else:
		_notify_info.rpc_id(peer, text)


@rpc("authority", "call_remote", "reliable")
func _notify_info(text: String) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(text, UIManager.ToastKind.INFO)


@rpc("authority", "call_local", "reliable")
func _announce(text: String) -> void:
	UIManager.toast(text, UIManager.ToastKind.GOOD)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_sync() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer <= 0:
		return
	_rpc_apply_state.rpc_id(peer, to_save_state())


func _broadcast_state() -> void:
	if not NetUtil.is_server(self):
		return
	if multiplayer.multiplayer_peer == null:
		stock_changed.emit()
		jobs_changed.emit()
		return
	_rpc_apply_state.rpc(to_save_state())


@rpc("authority", "call_local", "reliable")
func _rpc_apply_state(data: Dictionary) -> void:
	_apply_jobs_and_stock(data)
	stock_changed.emit()
	jobs_changed.emit()


func _server_exchange(peer: int, from_container: bool, from_index: int,
		to_container: bool, to_index: int) -> void:
	var player := _find_player(peer)
	if player == null:
		return
	if from_container == to_container:
		super._server_exchange(peer, from_container, from_index, to_container, to_index)
		return
	var bag_index := from_index if not from_container else to_index
	var incoming := player.inventory.slot_id(bag_index)
	if incoming != &"" and not accepts_item(incoming):
		_reject(peer, "Only printer parts.")
		return
	super._server_exchange(peer, from_container, from_index, to_container, to_index)


func _server_move(peer: int, from_container: bool, index: int) -> void:
	var player := _find_player(peer)
	if player == null:
		return
	if not from_container:
		var incoming := player.inventory.slot_id(index)
		if incoming != &"" and not accepts_item(incoming):
			_reject(peer, "Only printer parts.")
			return
	super._server_move(peer, from_container, index)


func to_save_state() -> Dictionary:
	var data := super.to_save_state()
	data["stock"] = _stock.duplicate()
	var jobs: Array = []
	for job: Dictionary in _jobs:
		jobs.append({
			"id": String(job.get("id", "")),
			"started_at": float(job.get("started_at", 0.0)),
			"done_at": float(job.get("done_at", 0.0)),
		})
	data["jobs"] = jobs
	return data


func apply_save_state(data: Variant) -> void:
	super.apply_save_state(data)
	_apply_jobs_and_stock(data)


func _apply_jobs_and_stock(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var raw_stock: Variant = (data as Dictionary).get("stock", {})
	_stock = {}
	if typeof(raw_stock) == TYPE_DICTIONARY:
		for key: Variant in raw_stock:
			_stock[str(key)] = int(raw_stock[key])
	_jobs.clear()
	var raw_jobs: Variant = (data as Dictionary).get("jobs", [])
	if typeof(raw_jobs) == TYPE_ARRAY:
		for row: Variant in raw_jobs:
			if typeof(row) != TYPE_DICTIONARY:
				continue
			var job: Dictionary = row
			var id := String(job.get("id", ""))
			if id == "":
				continue
			var done_at := float(job.get("done_at", 0.0))
			var started_at := float(job.get("started_at", done_at - Catalog.job_days()))
			_jobs.append({
				"id": id,
				"started_at": started_at,
				"done_at": done_at,
			})
