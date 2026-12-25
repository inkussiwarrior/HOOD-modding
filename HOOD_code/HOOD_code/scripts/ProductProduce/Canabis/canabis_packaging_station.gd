class_name CanabisPackagingStation
extends StaticBody3D

## Placeable jar station. E opens the packaging window: load empty jars and
## dried cannabis, then press PACK. The station runs on its own: the rotor
## clip loops while it works, and every [constant CanabisIds.JAR_SECONDS] it
## turns one empty jar and [constant CanabisIds.DRY_PER_JAR] dried buds into a
## full jar that appears on the next free `JarSockets` marker. It stops when
## the jars or buds run out, and waits while every socket is taken.
##
## Finished jars are real [ItemPickup]s pinned on the sockets by a
## [StorageVolume] (the drawers' and cabinets' storage): E pockets one,
## LMB holds it, and they save and sync with the station.
##
## Server-authoritative: clients request, the host decides and sends the
## counts ([method _rpc_state]); late joiners ask for them on spawn.

signal jars_changed
## Every peer: packing started (the window closes on it).
signal session_started
signal pack_rejected(reason: String)

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## Finished jars further than this from a socket do not take it.
const SOCKET_RADIUS := 0.12
## Space kept around the socket row by the jar shelf volume.
const SHELF_MARGIN := Vector3(0.18, 0.08, 0.16)
const SHELF_HEIGHT := 0.3

@export var refund_item_id: StringName = &"canabis_packaging_station"
@export var station_label: String = "Packaging Station"
@export var rotor_animation: StringName = &"Jar_Rotor"
## Fallback local Y of the desk if JarSockets are missing.
@export var surface_y: float = 0.42

var empty_jars: int = 0
var loaded_dry: int = 0
## Every peer: PACK was pressed and there is still stock for a jar.
var working: bool = false
## Every peer: working and a socket is free, so the rotor turns.
var running: bool = false
## Server: seconds into the jar being filled.
var progress: float = 0.0

var _sockets: Array[Marker3D] = []
var _shelf: StorageVolume
var _interact: Interactable
var _rotor_playing := false
var _wait_tick := 0.0


func _ready() -> void:
	add_to_group(PlacedProp.GROUP)
	add_to_group(CanabisIds.GROUP_PACKAGING)
	set_meta(&"prop_item_id", refund_item_id)
	collision_layer = 16
	collision_mask = 0
	_ensure_collision()
	_collect_sockets()
	_ensure_shelf()
	_retire_hopper()
	_ensure_interact()
	set_process(false)
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	if not NetUtil.is_server(self):
		_request_state.call_deferred()


# --------------------------------------------------------------------------
# Counts
# --------------------------------------------------------------------------

## Full jars sitting on the station's sockets.
## RMB pick-up ([method BuildController.server_quick_pickup]) never eats stock:
## jars, buds or finished jars on it keep it standing.
func quick_pickup_block() -> String:
	if working or empty_jars > 0 or loaded_dry > 0 or filled_count() > 0:
		return "Empty the station first."
	return ""


func filled_count() -> int:
	var n := 0
	for i in _sockets.size():
		if _socket_jar(i) != null:
			n += 1
	return n


## More empty jars the station takes.
func jar_room() -> int:
	return maxi(0, CanabisIds.JAR_LIMIT - empty_jars)


## More dried buds the station takes.
func dry_room() -> int:
	return maxi(0, CanabisIds.JAR_LIMIT * CanabisIds.DRY_PER_JAR - loaded_dry)


## Enough stock left for one more jar.
func has_stock() -> bool:
	return empty_jars > 0 and loaded_dry >= CanabisIds.DRY_PER_JAR


## Jars the loaded stock still makes.
func jars_left() -> int:
	return mini(empty_jars, loaded_dry / CanabisIds.DRY_PER_JAR)


## The volume that holds finished jars on the sockets.
func jar_shelf() -> StorageVolume:
	return _shelf


## The full jar on socket [param i], or null.
func _socket_jar(i: int) -> ItemPickup:
	if _shelf == null or i < 0 or i >= _sockets.size():
		return null
	var at := _sockets[i].global_position
	for body: Variant in _shelf.stored_bodies():
		var pickup := body as ItemPickup
		if pickup == null or pickup.item_id != CanabisIds.JAR_FULL:
			continue
		if _foot(pickup).distance_to(at) < SOCKET_RADIUS + 0.02:
			return pickup
	return null


func _first_free_socket() -> int:
	for i in _sockets.size():
		if not _socket_taken(i):
			return i
	return -1


## A jar, or any prop set down on the shelf, sits on socket [param i].
func _socket_taken(i: int) -> bool:
	if _shelf == null:
		return false
	var at := _sockets[i].global_position
	for body: Variant in _shelf.stored_bodies():
		if _foot(body as Node3D).distance_to(at) < SOCKET_RADIUS + 0.02:
			return true
	return false


## Bottom middle of a stored prop (a pickup's origin is its ball's centre).
func _foot(node: Node3D) -> Vector3:
	if node == null:
		return Vector3.INF
	var lift := float(node.call(&"drop_extent_y")) if node.has_method(&"drop_extent_y") else 0.0
	return node.global_position - Vector3.UP * lift


# --------------------------------------------------------------------------
# Scene pieces
# --------------------------------------------------------------------------

func _ensure_collision() -> void:
	if get_node_or_null("Shape") != null:
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = Vector3(1.5, 0.42, 0.95)
	col.shape = box
	col.position.y = 0.21
	add_child(col)


func _collect_sockets() -> void:
	_sockets.clear()
	var host := get_node_or_null("JarSockets")
	if host == null:
		host = Node3D.new()
		host.name = "JarSockets"
		add_child(host)
		for i in CanabisIds.JAR_LIMIT:
			var marker := Marker3D.new()
			marker.name = "Socket_%d" % i
			marker.position = Vector3(-0.55 + i * 0.22, surface_y, -0.18)
			marker.gizmo_extents = 0.12
			host.add_child(marker)
	for child: Node in host.get_children():
		if child is Marker3D:
			_sockets.append(child as Marker3D)


## A [StorageVolume] round the socket rows, open on every side but the
## bottom: it pins the finished jars and makes them E / LMB targets that
## outrank the station's own E.
func _ensure_shelf() -> void:
	_shelf = get_node_or_null(^"JarShelf") as StorageVolume
	if _shelf != null:
		return
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for socket: Marker3D in _sockets:
		var p := to_local(socket.global_position)
		lo = lo.min(p)
		hi = hi.max(p)
	if lo == Vector3.INF:
		lo = Vector3(-0.5, surface_y, -0.2)
		hi = Vector3(0.5, surface_y, -0.2)
	lo -= SHELF_MARGIN
	hi += Vector3(SHELF_MARGIN.x, SHELF_HEIGHT, SHELF_MARGIN.z)
	_shelf = StorageVolume.new()
	_shelf.name = "JarShelf"
	_shelf.size = hi - lo
	_shelf.open_faces = StorageVolume.Face.TOP | StorageVolume.Face.FRONT | StorageVolume.Face.BACK \
		| StorageVolume.Face.LEFT | StorageVolume.Face.RIGHT
	_shelf.entry_margin = 0.05
	_shelf.position = (lo + hi) * 0.5
	add_child(_shelf)


## The old drag-the-buds hopper: kept in the scene, no longer watching.
func _retire_hopper() -> void:
	var area := get_node_or_null("Hopper") as Area3D
	if area != null:
		area.monitoring = false


func _ensure_interact() -> void:
	_interact = get_node_or_null("Interactable") as Interactable
	if _interact == null:
		_interact = Interactable.new()
		_interact.name = "Interactable"
		add_child(_interact)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(1.6, 1.1, 1.05)
		col.shape = box
		col.position.y = 0.55
		_interact.add_child(col)
	_interact.display_name = station_label
	_interact.verb = "Use"
	_interact.max_distance = 3.0
	_interact.opens_window = &"packaging"
	_interact.visual_root_path = ^"../Model"
	_interact.prompt_provider = prompt_text
	if not _interact.interacted.is_connected(_on_interacted):
		_interact.interacted.connect(_on_interacted)
	_interact.refresh_visuals()


func prompt_text(_player: Node) -> String:
	if running:
		return Loc.plural("Packaging  ·  %d jar left", "Packaging  ·  %d jars left", jars_left()) % jars_left()
	if working:
		return "Packaging  ·  table full, take a jar"
	return "Package cannabis"


# --------------------------------------------------------------------------
# Window
# --------------------------------------------------------------------------

func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null:
		return
	if p.is_local:
		_open_ui_local()
	else:
		_open_ui.rpc_id(p.peer_id)


@rpc("any_peer", "call_remote", "reliable")
func _open_ui() -> void:
	if not NetUtil.from_server(self):
		return
	_open_ui_local()


func _open_ui_local() -> void:
	var window := UIManager.find_window(&"packaging")
	if window == null:
		push_warning("CanabisPackagingStation: packaging window is not registered.")
		return
	if window.has_method("bind_station"):
		window.call("bind_station", self)
	UIManager.open(&"packaging")
	var player := UIManager.local_player as Player
	if player != null:
		player.enter_craft_view(self)


## The window closed: back to the player's own camera. Packing keeps going.
func end_local_session() -> void:
	var player := UIManager.local_player as Player
	if player != null:
		player.exit_craft_view()


# --------------------------------------------------------------------------
# Requests (any peer -> server)
# --------------------------------------------------------------------------

func request_deposit_jars(count: int) -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		rpc_id(1, &"rpc_deposit_jars", count)
		return
	server_deposit_jars(_local_player(), count)


func request_withdraw_jars(count: int) -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		rpc_id(1, &"rpc_withdraw_jars", count)
		return
	server_withdraw_jars(_local_player(), count)


func request_deposit_dry(count: int) -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		rpc_id(1, &"rpc_deposit_dry", count)
		return
	server_deposit_dry(_local_player(), count)


func request_withdraw_dry(count: int) -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		rpc_id(1, &"rpc_withdraw_dry", count)
		return
	server_withdraw_dry(_local_player(), count)


func request_fill_all() -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		rpc_id(1, &"rpc_fill_all")
		return
	server_fill_all(_local_player())


func request_start() -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		rpc_id(1, &"rpc_start")
		return
	server_start(_local_player())


@rpc("any_peer", "call_remote", "reliable")
func rpc_deposit_jars(count: int) -> void:
	if NetUtil.is_server(self):
		server_deposit_jars(NetUtil.sender_player(self), count)


@rpc("any_peer", "call_remote", "reliable")
func rpc_withdraw_jars(count: int) -> void:
	if NetUtil.is_server(self):
		server_withdraw_jars(NetUtil.sender_player(self), count)


@rpc("any_peer", "call_remote", "reliable")
func rpc_deposit_dry(count: int) -> void:
	if NetUtil.is_server(self):
		server_deposit_dry(NetUtil.sender_player(self), count)


@rpc("any_peer", "call_remote", "reliable")
func rpc_withdraw_dry(count: int) -> void:
	if NetUtil.is_server(self):
		server_withdraw_dry(NetUtil.sender_player(self), count)


@rpc("any_peer", "call_remote", "reliable")
func rpc_fill_all() -> void:
	if NetUtil.is_server(self):
		server_fill_all(NetUtil.sender_player(self))


@rpc("any_peer", "call_remote", "reliable")
func rpc_start() -> void:
	if NetUtil.is_server(self):
		# At the station, like the load and unload requests ([method _in_reach]).
		var player := NetUtil.sender_player(self)
		if player != null and _in_reach(player):
			server_start(player)


# --------------------------------------------------------------------------
# Server
# --------------------------------------------------------------------------

func server_deposit_jars(player: Player, count: int) -> void:
	if player == null or not _in_reach(player):
		return
	var want := mini(maxi(count, 0), jar_room())
	if want <= 0:
		_fail(player, "No room for more empty jars.")
		return
	want = mini(want, player.inventory.count_of(CanabisIds.JAR_EMPTY))
	if want <= 0:
		_fail(player, "No empty jars in the bag.")
		return
	if not player.inventory.remove(CanabisIds.JAR_EMPTY, want):
		return
	empty_jars += want
	_broadcast_state()


func server_withdraw_jars(player: Player, count: int) -> void:
	if player == null or not _in_reach(player):
		return
	var want := mini(maxi(count, 0), empty_jars)
	if want <= 0:
		return
	var leftover := player.inventory.add(CanabisIds.JAR_EMPTY, want)
	empty_jars -= want - leftover
	if leftover > 0:
		_tell(player, "Pockets full.")
	_stop_if_dry()
	_broadcast_state()


func server_deposit_dry(player: Player, count: int) -> void:
	if player == null or not _in_reach(player):
		return
	var want := mini(maxi(count, 0), dry_room())
	if want <= 0:
		_fail(player, "No room for more dried cannabis.")
		return
	want = mini(want, player.inventory.count_of(CanabisIds.DRY))
	if want <= 0:
		_fail(player, "No dried cannabis in the bag.")
		return
	if not player.inventory.remove(CanabisIds.DRY, want):
		return
	loaded_dry += want
	_broadcast_state()


func server_withdraw_dry(player: Player, count: int) -> void:
	if player == null or not _in_reach(player):
		return
	var want := mini(maxi(count, 0), loaded_dry)
	if want <= 0:
		return
	var leftover := player.inventory.add(CanabisIds.DRY, want)
	loaded_dry -= want - leftover
	if leftover > 0:
		_tell(player, "Pockets full.")
	_stop_if_dry()
	_broadcast_state()


func server_fill_all(player: Player) -> void:
	if player == null:
		return
	var jars := mini(player.inventory.count_of(CanabisIds.JAR_EMPTY), jar_room())
	if jars > 0:
		server_deposit_jars(player, jars)
	var dry := mini(player.inventory.count_of(CanabisIds.DRY), dry_room())
	if dry > 0:
		server_deposit_dry(player, dry)
	if jars <= 0 and dry <= 0:
		_fail(player, "Nothing to load.")


## PACK: start the loop. [param player] may be null (save resume, smoke).
func server_start(player: Player) -> bool:
	if working:
		_fail(player, "Already packing.")
		return false
	if not has_stock():
		_fail(player, "Need an empty jar and %d dried buds." % CanabisIds.DRY_PER_JAR)
		return false
	if _first_free_socket() < 0:
		_fail(player, "The table's full. Take some jars first.")
		return false
	working = true
	progress = 0.0
	_update_running()
	Sfx.play_at(&"place", self, -12.0, 1.05)
	_broadcast_state()
	# Clients hear it from _rpc_state; the host's own window closes here.
	session_started.emit()
	return true


func _process(delta: float) -> void:
	if not NetUtil.is_server(self):
		set_process(false)
		return
	if not working:
		set_process(false)
		return
	if not running:
		# Every socket taken: look again a few times a second.
		_wait_tick -= delta
		if _wait_tick > 0.0:
			return
		_wait_tick = 0.25
		if _update_running():
			_broadcast_state()
		return
	progress += delta
	if progress >= CanabisIds.JAR_SECONDS:
		progress = 0.0
		_finish_jar()


## Server: one jar done. Spends the stock, pins the jar on a socket, and
## stops the loop once the stock runs out.
func _finish_jar() -> void:
	var index := _first_free_socket()
	if index < 0 or not has_stock():
		_update_running()
		_stop_if_dry()
		_broadcast_state()
		return
	empty_jars -= 1
	loaded_dry -= CanabisIds.DRY_PER_JAR
	_spawn_jar(index)
	Sfx.play_at(&"craft_done", self, -8.0)
	if multiplayer.multiplayer_peer != null:
		_rpc_jar_filled.rpc()
	# The household's first jar: how to sell it.
	TipWindow.broadcast(CanabisIds.FIRST_JAR_TIP)
	_stop_if_dry()
	_update_running()
	_broadcast_state()


## Server: a full jar pickup on socket [param index], pinned by the shelf.
func _spawn_jar(index: int) -> ItemPickup:
	var socket := _sockets[index]
	var pickup := WorldRuntime.spawn_pickup(CanabisIds.JAR_FULL, 1, socket.global_position,
		Vector3.ZERO, -1, false) as ItemPickup
	if pickup == null:
		return null
	var at := Transform3D(global_basis.orthonormalized(),
		socket.global_position + Vector3.UP * (pickup.drop_extent_y() + 0.005))
	if not _shelf.stow_at(pickup, at):
		pickup.rest_on(socket.global_position)
	return pickup


func _stop_if_dry() -> void:
	if working and not has_stock():
		working = false
		progress = 0.0
		_update_running()


## Server: running = working with a free socket. True when it changed.
func _update_running() -> bool:
	var now := working and _first_free_socket() >= 0
	set_process(working and NetUtil.is_server(self))
	if now == running:
		return false
	running = now
	if not running:
		progress = 0.0
	_apply_rotor()
	return true


func _in_reach(player: Player) -> bool:
	return player.global_position.distance_to(global_position) < 4.5


# --------------------------------------------------------------------------
# Every peer
# --------------------------------------------------------------------------

## The rotor clip loops while the station is running and finishes its pass
## when it stops.
func _apply_rotor() -> void:
	var anim := find_child("AnimationPlayer", true, false) as AnimationPlayer
	if anim == null:
		return
	var clip_name := rotor_animation
	if not anim.has_animation(clip_name):
		var list := anim.get_animation_list()
		if list.is_empty():
			return
		clip_name = StringName(list[0])
	var clip := anim.get_animation(clip_name)
	if clip != null:
		clip.loop_mode = Animation.LOOP_LINEAR if running else Animation.LOOP_NONE
	if running and not (_rotor_playing and anim.is_playing()):
		anim.play(clip_name)
	_rotor_playing = running


func _broadcast_state() -> void:
	jars_changed.emit()
	if multiplayer.multiplayer_peer != null and is_inside_tree():
		_rpc_state.rpc(empty_jars, loaded_dry, working, running)


func _request_state() -> void:
	if multiplayer.multiplayer_peer != null and not NetUtil.is_server(self) and is_inside_tree():
		_rpc_state_please.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_state_please() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer > 0:
		_rpc_state.rpc_id(peer, empty_jars, loaded_dry, working, running)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_state(jars: int, dry: int, is_working: bool, is_running: bool) -> void:
	if not NetUtil.from_server(self):
		return
	empty_jars = jars
	loaded_dry = dry
	var started := is_working and not working
	working = is_working
	if is_running != running:
		running = is_running
		_apply_rotor()
	if started:
		session_started.emit()
	jars_changed.emit()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_jar_filled() -> void:
	if not NetUtil.from_server(self):
		return
	# The pickup's spawn and the shelf's attach arrive on their own; refresh
	# the window once they have.
	jars_changed.emit.call_deferred()


# --------------------------------------------------------------------------
# Save
# --------------------------------------------------------------------------

func to_save_state() -> Dictionary:
	return {
		"empty_jars": empty_jars,
		"loaded_dry": loaded_dry,
		"working": working,
		"progress": progress,
		"jars": _shelf.to_save_array() if _shelf != null else [],
	}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row := data as Dictionary
	empty_jars = maxi(int(row.get("empty_jars", 0)), 0)
	loaded_dry = maxi(int(row.get("loaded_dry", 0)), 0)
	if not NetUtil.is_server(self):
		jars_changed.emit()
		return
	if row.has("jars"):
		_shelf.restore_from_save(row["jars"])
	else:
		# Before the jars were pickups: one `filled` flag per socket.
		var flags: Variant = row.get("filled", [])
		if typeof(flags) == TYPE_ARRAY:
			var spawn: Array[int] = []
			for i in mini((flags as Array).size(), _sockets.size()):
				if bool((flags as Array)[i]):
					spawn.append(i)
			if not spawn.is_empty():
				_restore_old_jars.call_deferred(spawn)
	if bool(row.get("working", false)):
		_resume.call_deferred(float(row.get("progress", 0.0)))
	jars_changed.emit()


func _restore_old_jars(sockets: Array[int]) -> void:
	if not is_inside_tree():
		return
	for i: int in sockets:
		_spawn_jar(i)
	jars_changed.emit()


func _resume(at: float) -> void:
	if not is_inside_tree() or not has_stock():
		return
	working = true
	progress = clampf(at, 0.0, CanabisIds.JAR_SECONDS)
	running = false
	_update_running()
	set_process(true)
	_broadcast_state()


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

func _fail(player: Player, reason: String) -> void:
	pack_rejected.emit(reason)
	_tell(player, reason)


func _tell(player: Player, text: String) -> void:
	if player == null:
		return
	if player.is_local:
		UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)
	elif player.peer_id != NetUtil.SERVER_ID:
		_rpc_toast.rpc_id(player.peer_id, text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_toast(text: String) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)


func _local_player() -> Player:
	return UIManager.local_player as Player
