class_name CanabisDryRack
extends StaticBody3D

## Placeable rack. E on the rack hangs the fresh cannabis in the hands or
## the pockets on free hooks ([method server_hang]); carrying or throwing it
## into AttachVolume still works. Drying follows the household clock. E on a
## dry bud collects it. The tick sleeps while nothing is drying.

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
const GROWN_SCENE := preload("res://assets/ProduceProducts/Canabis/Canabis_Grown.glb")
const MODEL_PATH := "res://assets/ProduceProducts/Canabis/DryRack.glb"

## In-game hours on the phone clock before hung cannabis is dry.
@export_range(0.1, 72.0, 0.1, "or_greater", "suffix:h") var hours_to_dry: float = 5.0

var _slots: Array[Dictionary] = []
var _sockets: Array[Marker3D] = []
var _volume: Area3D
var _interact: Interactable
var _last_clock: float = -1.0


func _ready() -> void:
	add_to_group(PlacedProp.GROUP)
	add_to_group(CanabisIds.GROUP_RACK)
	set_meta(&"prop_item_id", CanabisIds.RACK)
	collision_layer = 16
	collision_mask = 0
	_ensure_model()
	_ensure_collision()
	_collect_sockets()
	_ensure_volume()
	_ensure_interact()
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	else:
		_rebuild_visuals()
	set_physics_process(true)


func _ensure_model() -> void:
	var host := get_node_or_null("Model") as Node3D
	if host != null:
		return
	if not ResourceLoader.exists(MODEL_PATH):
		push_warning("CanabisDryRack: missing %s" % MODEL_PATH)
		return
	var packed := load(MODEL_PATH)
	if packed is PackedScene:
		host = (packed as PackedScene).instantiate() as Node3D
		if host == null:
			return
		host.name = "Model"
		add_child(host)
		move_child(host, 0)


func _ensure_collision() -> void:
	if get_node_or_null("Shape") != null:
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = Vector3(1.2, 1.5, 0.55)
	col.shape = box
	col.position.y = 0.75
	add_child(col)


func _collect_sockets() -> void:
	_sockets.clear()
	var host := get_node_or_null("Sockets")
	if host == null:
		host = Node3D.new()
		host.name = "Sockets"
		add_child(host)
		for i in 8:
			var marker := Marker3D.new()
			marker.name = "Socket_%d" % i
			var col := i % 4
			var row := i / 4
			marker.position = Vector3(-0.9 + col * 0.6, 0.92 - row * 0.75, 0.04)
			host.add_child(marker)
	for child: Node in host.get_children():
		if child is Marker3D:
			_sockets.append(child as Marker3D)
	while _slots.size() < _sockets.size():
		_slots.append(_empty_slot())
	while _slots.size() > _sockets.size():
		_slots.pop_back()


func _ensure_volume() -> void:
	_volume = get_node_or_null("AttachVolume") as Area3D
	if _volume == null:
		_volume = Area3D.new()
		_volume.name = "AttachVolume"
		add_child(_volume)
		var col := CollisionShape3D.new()
		col.name = "Shape"
		var box := BoxShape3D.new()
		box.size = Vector3(1.4, 1.6, 0.9)
		col.shape = box
		col.position.y = 0.8
		_volume.add_child(col)
	_volume.collision_layer = 0
	_volume.collision_mask = 2 | 64
	_volume.monitoring = true
	_volume.monitorable = false
	if not _volume.body_entered.is_connected(_on_body_entered):
		_volume.body_entered.connect(_on_body_entered)
	call_deferred("_rescan_volume")


## E on the rack itself: hang fresh cannabis. Ready buds' own volumes win
## the aim ([member Interactable.interact_priority]); drying ones give way so
## E on them still hangs more.
func _ensure_interact() -> void:
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact == null:
		_interact = Interactable.new()
		_interact.name = "Interactable"
		add_child(_interact)
		var col := CollisionShape3D.new()
		col.name = "Shape"
		var box := BoxShape3D.new()
		var body := get_node_or_null(^"Shape") as CollisionShape3D
		var frame := body.shape as BoxShape3D if body != null else null
		if frame != null:
			# The frame's box, deep enough to catch the aim from either side.
			box.size = frame.size + Vector3(0.1, 0.1, 0.5)
			col.transform = body.transform
		else:
			box.size = Vector3(1.3, 1.6, 0.6)
			col.position.y = 0.75
		col.shape = box
		_interact.add_child(col)
	_interact.display_name = "Dry Rack"
	_interact.verb = "Hang"
	_interact.interact_priority = -1
	_interact.max_distance = 2.8
	# The rack is over 2 m wide; the server measures from the middle.
	_interact.server_reach_slack = 1.2
	_interact.visual_root_path = ^"../Model"
	_interact.prompt_provider = _rack_prompt
	_interact.info_provider = func(_p: Node) -> bool: return _first_empty() < 0
	if not _interact.interacted.is_connected(_on_rack_interacted):
		_interact.interacted.connect(_on_rack_interacted)
	_interact.refresh_visuals()


func _rack_prompt(_player: Node) -> String:
	if _first_empty() < 0:
		return "Dry Rack  ·  full"
	var drying := filled_count() - ready_count()
	if drying > 0:
		return "Hang Fresh Cannabis  ·  %d drying" % drying
	return "Hang Fresh Cannabis"


## Hooks holding buds that are done drying.
func ready_count() -> int:
	var count := 0
	for slot: Dictionary in _slots:
		if bool(slot.get("filled", false)) and bool(slot.get("ready", false)):
			count += 1
	return count


## Runs on the server ([method Interactable.server_interact]).
func _on_rack_interacted(player: Node) -> void:
	if NetUtil.is_server(self):
		server_hang(player as Player)


## Server, E on the rack: hang the fresh cannabis in [param player]'s hands,
## then the units in their pockets, one per free hook. Says "Nothing to dry
## yet." when they have none and "The rack is full." when no hook is free.
## Returns how many went up.
func server_hang(player: Player) -> int:
	if player == null or not NetUtil.is_server(self):
		return 0
	var has_any := player.inventory != null and player.inventory.count_of(CanabisIds.GROWN) > 0
	var held := player.carry != null and _is_grown_pickup(player.carry.holding) 		and not (player.carry.holding as ItemPickup).is_hand_proxy()
	if not has_any and not held:
		_tell(player, "Nothing to dry yet.")
		return 0
	if _first_empty() < 0:
		_tell(player, "The rack is full.")
		return 0
	var hung := 0
	if held:
		var body := player.carry.take_holding()
		if is_instance_valid(body):
			body.queue_free()
		_fill(_first_empty())
		hung += 1
	while _first_empty() >= 0 and player.inventory.count_of(CanabisIds.GROWN) > 0:
		if not player.inventory.remove(CanabisIds.GROWN, 1):
			break
		_fill(_first_empty())
		hung += 1
	if hung > 0:
		_last_clock = _clock_now()
		_broadcast("place")
	if player.inventory.count_of(CanabisIds.GROWN) > 0:
		_tell(player, "The rack is full.")
	return hung


func _fill(index: int) -> void:
	if index < 0 or index >= _slots.size():
		return
	_slots[index] = {"filled": true, "ready": false, "dry_time": 0.0}
	set_physics_process(true)


## RMB pick-up ([method BuildController.server_quick_pickup]) keeps the buds:
## the rack stays up while anything hangs on it.
func quick_pickup_block() -> String:
	return "Take the buds off the rack first." if filled_count() > 0 else ""


## Hooks hanging anything at all, dried or not.
func filled_count() -> int:
	var count := 0
	for slot: Dictionary in _slots:
		if bool(slot.get("filled", false)):
			count += 1
	return count


func _empty_slot() -> Dictionary:
	return {"filled": false, "ready": false, "dry_time": 0.0}


func _dry_need() -> float:
	return CanabisIds.hours_to_clock(hours_to_dry)


func _clock_now() -> float:
	return GameState.clock() if GameState != null else 0.0


func _physics_process(_delta: float) -> void:
	if not NetUtil.is_server(self):
		# Clients only draw what the server sends.
		set_physics_process(false)
		return
	if filled_count() <= ready_count():
		# Nothing drying: sleep until something is hung ([method _fill]).
		_last_clock = -1.0
		set_physics_process(false)
		return
	var now := _clock_now()
	if _last_clock < 0.0:
		_last_clock = now
		return
	var dt := now - _last_clock
	_last_clock = now
	if dt <= 0.0:
		return
	var need := _dry_need()
	var dirty := false
	for i in _slots.size():
		var slot: Dictionary = _slots[i]
		if not bool(slot.get("filled", false)) or bool(slot.get("ready", false)):
			continue
		slot["dry_time"] = float(slot.get("dry_time", 0.0)) + dt
		if float(slot["dry_time"]) >= need:
			slot["ready"] = true
			slot["dry_time"] = need
			dirty = true
		_slots[i] = slot
	if dirty:
		_broadcast("dry")


func _on_body_entered(body: Node) -> void:
	if not NetUtil.is_server(self):
		return
	if body is Player:
		_try_take_carried(body as Player)
		return
	_try_attach_pickup(body)


func _rescan_volume() -> void:
	# A build ghost turns its areas' monitoring off; asking one is an engine error.
	if _volume == null or not NetUtil.is_server(self) or not _volume.monitoring or not _volume.is_inside_tree():
		return
	for body: Node in _volume.get_overlapping_bodies():
		_on_body_entered(body)


func _try_take_carried(player: Player) -> void:
	if player.carry == null or not player.carry.is_carrying():
		return
	if not _is_grown_pickup(player.carry.holding):
		return
	if player.carry.has_method("take_holding"):
		_try_attach_pickup(player.carry.call("take_holding"))


func _try_attach_pickup(body: Node) -> void:
	if not _is_grown_pickup(body):
		return
	var index := _first_empty()
	if index < 0:
		return
	var pickup := body as ItemPickup
	if pickup.has_meta(&"carrier_peer") and int(pickup.get_meta(&"carrier_peer")) != 0:
		return
	pickup.queue_free()
	_fill(index)
	_last_clock = _clock_now()
	_broadcast("place")


func _is_grown_pickup(node: Node) -> bool:
	var pickup := node as ItemPickup
	return pickup != null and is_instance_valid(pickup) and pickup.item_id == CanabisIds.GROWN


func _first_empty() -> int:
	for i in _slots.size():
		if not bool(_slots[i].get("filled", false)):
			return i
	return -1


func _rebuild_visuals() -> void:
	for i in _sockets.size():
		var socket := _sockets[i]
		var vis := socket.get_node_or_null("Hung") as Node3D
		var slot: Dictionary = _slots[i] if i < _slots.size() else _empty_slot()
		var filled := bool(slot.get("filled", false))
		if filled and vis == null:
			vis = GROWN_SCENE.instantiate() as Node3D
			vis.name = "Hung"
			socket.add_child(vis)
			CanabisFx.punch(vis)
		elif not filled and vis != null:
			vis.queue_free()
		_bind_slot_interact(socket, i, slot)


func _bind_slot_interact(socket: Marker3D, index: int, slot: Dictionary) -> void:
	var area := socket.get_node_or_null("Interact") as Interactable
	var filled := bool(slot.get("filled", false))
	var ready := filled and bool(slot.get("ready", false))
	if not filled:
		if area != null:
			area.enabled = false
		return
	if area == null:
		area = Interactable.new()
		area.name = "Interact"
		socket.add_child(area)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.28, 0.42, 0.28)
		col.shape = box
		area.add_child(col)
		area.interacted.connect(_on_slot_interacted.bind(index))
	area.display_name = "Dried Cannabis" if ready else "Fresh Cannabis"
	area.verb = "Collect"
	area.enabled = true
	# Ready buds win the aim over the rack; drying ones give way to it.
	area.interact_priority = 0 if ready else -2
	area.prompt_key = "E" if ready else ""
	area.max_distance = 2.6
	area.visual_root_path = ^"../Hung"
	area.prompt_provider = _slot_prompt.bind(index)
	area.refresh_visuals()


func _slot_prompt(_player: Node, index: int) -> String:
	if index < 0 or index >= _slots.size():
		return ""
	return "Dry" if bool(_slots[index].get("ready", false)) else "Drying"


func _on_slot_interacted(player: Node, index: int) -> void:
	var p := player as Player
	if p == null:
		return
	if NetUtil.is_server(self):
		server_collect(p, index)
	else:
		rpc_id(1, &"rpc_collect", index)


func server_collect(player: Player, index: int) -> void:
	if player == null or index < 0 or index >= _slots.size():
		return
	var slot: Dictionary = _slots[index]
	if not bool(slot.get("filled", false)) or not bool(slot.get("ready", false)):
		return
	# The yield is rolled once and kept on the hook ("left"): a bag with room
	# for part of it takes that much and the rest stays hanging, dry, for the
	# next E. Nothing drops loose: a pile spilled at the rack could land out
	# of reach or despawn, and players lost their buds.
	var amount := int(slot.get("left", 0))
	if amount <= 0:
		amount = randi_range(CanabisIds.DRY_YIELD_MIN, CanabisIds.DRY_YIELD_MAX)
	if player.inventory == null or player.inventory.space_for(CanabisIds.DRY, amount) <= 0:
		_tell(player, "Pockets full.")
		return
	var leftover := player.inventory.add(CanabisIds.DRY, amount)
	if leftover >= amount:
		_tell(player, "Pockets full.")
		return
	if leftover > 0:
		slot["left"] = leftover
		_slots[index] = slot
		_tell(player, "Pockets full.")
	else:
		_slots[index] = _empty_slot()
	_broadcast("collect")
	# The household's first dried buds start Pack It Up (the Gardener calls).
	if QuestLog != null:
		QuestLog.note_event(&"dry_collected")


@rpc("any_peer", "call_remote", "reliable")
func rpc_collect(index: int) -> void:
	if not NetUtil.is_server(self):
		return
	# Only from the rack: a changed client could empty every rack on the map.
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player == null or player.is_dead() \
			or player.global_position.distance_to(global_position) > 5.0:
		return
	server_collect(player, index)


func to_save_state() -> Dictionary:
	var rows: Array = []
	for slot: Dictionary in _slots:
		var row := {
			"filled": bool(slot.get("filled", false)),
			"ready": bool(slot.get("ready", false)),
			"dry_time": float(slot.get("dry_time", 0.0)),
		}
		# Dried buds a full bag could not take yet (absent = not rolled).
		if int(slot.get("left", 0)) > 0:
			row["left"] = int(slot["left"])
		rows.append(row)
	return {"slots": rows, "hours_to_dry": hours_to_dry}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var blob := data as Dictionary
	if blob.has("hours_to_dry"):
		hours_to_dry = maxf(float(blob.get("hours_to_dry", hours_to_dry)), 0.1)
	var rows: Array = blob.get("slots", [])
	var need := _dry_need()
	for i in _slots.size():
		if i >= rows.size() or typeof(rows[i]) != TYPE_DICTIONARY:
			_slots[i] = _empty_slot()
			continue
		var row: Dictionary = rows[i]
		var filled := bool(row.get("filled", false))
		var ready := bool(row.get("ready", false))
		var dry_time := maxf(float(row.get("dry_time", 0.0)), 0.0)
		if ready:
			dry_time = need
		_slots[i] = {"filled": filled, "ready": ready, "dry_time": dry_time}
		if filled and int(row.get("left", 0)) > 0:
			_slots[i]["left"] = int(row["left"])
	_last_clock = -1.0
	_rebuild_visuals()
	set_physics_process(true)


func _broadcast(fx: String = "") -> void:
	if not NetUtil.is_server(self):
		return
	_rebuild_visuals()
	if fx == "place" or fx == "collect":
		CanabisFx.punch(self)
	if multiplayer.multiplayer_peer == null:
		return
	_rpc_apply.rpc(to_save_state(), fx)


@rpc("authority", "call_remote", "reliable")
func _rpc_apply(data: Dictionary, fx: String) -> void:
	if not NetUtil.from_server(self):
		return
	apply_save_state(data)
	if fx == "place" or fx == "collect":
		CanabisFx.punch(self)


func _tell(player: Player, text: String) -> void:
	if player == null:
		return
	if player.is_local:
		UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)
	elif player.peer_id != NetUtil.SERVER_ID:
		_rpc_toast.rpc_id(player.peer_id, text)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)
