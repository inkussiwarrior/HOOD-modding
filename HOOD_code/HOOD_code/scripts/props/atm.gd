extends StaticBody3D

## Map ATM. E with anything but a lockpick in hand opens BRANK on the
## machine's screen. A lockpick in the hotbar cracks the chassis: guts
## inventory + 24 in-game hours down.

const GROUP := &"atm"
const REACH := 4.5
const BANK_NAME := "BRANK"
const MODEL_SCENE := preload("res://assets/Tools/ATM/ATM.glb")
const SCREEN_SHADER := preload("res://shaders/phone_screen.gdshader")
const SCREEN_GRAIN := preload("res://assets/Buildings/Buildings_Sheet_ShopsAndHighRise.png")
const LOOT_PARTS: Array[StringName] = [&"electrical_component", &"circuit_wire"]
const LOOT_SLOTS := 4
## Sfx id every peer hears at the machine when a lockpick is tried on it.
const PICK_SOUND := &"dumpster_atm_interact"
## Its volume: 2.5x (+8 dB) the old -4 dB, with the close-range cap
## ([method Sfx.play_at]) raised the same 8 dB over Godot's 3 (the old pick
## already sat on that cap at arm's length, so volume alone added nothing).
const PICK_DB := 4.0
const PICK_MAX_DB := 11.0
## Breach sessions are dropped after this long without a crack.
const PICK_TIMEOUT_MSEC := 60000

## Server: ATM -> [peer, started msec] while someone works its breach bars.
## Cops in sight see a crime ([method PoliceNpc.is_suspicious_player]).
static var _picking: Dictionary = {}

var net_broken: bool = false
var storage_label: String = "ATM"
var inventory: Inventory
var broken_until: float = 0.0

var _interact: Interactable

var _model: Node3D
var _screen_mesh: MeshInstance3D
var _screen_surface: int = -1
var _screen_mat: ShaderMaterial
var _screen_tris: Array[Dictionary] = []
var _uv_rect := Rect2(Vector2.ZERO, Vector2.ONE)
var _screen_center := Vector3.ZERO
var _screen_normal := Vector3(0.0, 0.0, 1.0)
var _screen_up := Vector3.UP
var _screen_right := Vector3.RIGHT
var _screen_half := Vector2(0.3, 0.2)
@export var flip_screen_v := false

var _idle_view: SubViewport


func _ready() -> void:
	add_to_group(GROUP)
	_mount_model()
	add_to_group(&"placed_prop")
	add_to_group(&"storage")
	collision_layer = 16
	collision_mask = 0
	_bind_inventory()
	_wire_interactable()
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	# Ticks only while gutted (the repair clock); placed many times.
	set_process(net_broken)


func _process(_delta: float) -> void:
	if not NetUtil.is_server(self) or not net_broken:
		return
	if GameState.clock() >= broken_until:
		_repair()


func _bind_inventory() -> void:
	inventory = get_node_or_null(^"Inventory") as Inventory
	if inventory == null:
		return
	inventory.shared = true
	inventory.slot_count = LOOT_SLOTS
	inventory._ensure_size(LOOT_SLOTS)


func _wire_interactable() -> void:
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact == null:
		return
	_interact.display_name = BANK_NAME
	_interact.verb = "Use"
	_interact.opens_window = &""
	_interact.max_distance = 3.4
	_interact.visual_root_path = ^".."
	_interact.prompt_provider = _prompt
	_interact.info_provider = func(p: Node) -> bool: return is_broken() and not _has_loot() and not (p is Player and has_lockpick(p as Player))
	_interact.refresh_visuals()
	if not _interact.interacted.is_connected(_on_interacted):
		_interact.interacted.connect(_on_interacted)


func is_broken() -> bool:
	if NetUtil.is_server(self) and net_broken and GameState.clock() >= broken_until:
		_repair()
	return net_broken


func has_lockpick(player: Player) -> bool:
	return ItemDB.held_lockpick(player) != null


func lockpick_display_name() -> String:
	return BANK_NAME


func lockpick_stages(player: Player) -> int:
	var pick := ItemDB.held_lockpick(player)
	if pick == null:
		pick = ItemDB.best_lockpick(player)
	if pick == null:
		return 6
	return pick.lockpick_hits_for(&"atm")


func _prompt(player: Node) -> String:
	var local := player as Player
	if is_broken():
		if local != null and has_lockpick(local):
			return "Broken %s" % BANK_NAME
		if _has_loot():
			return "Search %s" % BANK_NAME
		return "Out of order"
	if local != null and has_lockpick(local):
		return "Lockpick %s" % BANK_NAME
	return "Use %s" % BANK_NAME


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null:
		return
	if has_lockpick(p):
		_emit_pick_sound()
	if is_broken():
		if has_lockpick(p):
			_tell(p.peer_id, "This ATM is gutted. Try again tomorrow.", UIManager.ToastKind.WARN)
			return
		if _has_loot():
			_report_searched()
			_offer_loot(p)
			return
		_tell(p.peer_id, "Out of order.", UIManager.ToastKind.WARN)
		return
	if has_lockpick(p):
		_report_searched()
		_offer_lockpick(p)
		return
	_report_searched()
	_offer_bank(p)


func _offer_lockpick(player: Player) -> void:
	if not _in_reach(player):
		return
	if is_broken():
		_tell(player.peer_id, "This ATM is gutted. Try again tomorrow.", UIManager.ToastKind.WARN)
		return
	if not has_lockpick(player):
		_tell(player.peer_id, "Hold a lockpick.", UIManager.ToastKind.WARN)
		return
	_picking[self] = [player.peer_id, Time.get_ticks_msec()]
	if player.peer_id == _local_peer():
		_open_lockpick_ui()
	else:
		_rpc_open_lockpick.rpc_id(player.peer_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_open_lockpick() -> void:
	_open_lockpick_ui()


## Server: someone put a lockpick to this machine (gutted or not).
func _emit_pick_sound() -> void:
	if multiplayer.multiplayer_peer == null:
		_play_pick_sound()
	else:
		_rpc_pick_sound.rpc()


@rpc("authority", "call_local", "reliable")
func _rpc_pick_sound() -> void:
	_play_pick_sound()


func _play_pick_sound() -> void:
	if is_inside_tree():
		Sfx.play_at(PICK_SOUND, self, PICK_DB, randf_range(0.97, 1.03), 25.0, 4.0, PICK_MAX_DB)


## ATMs play the breach bars ([AtmBreachWindow]), not the door pin game.
func _open_lockpick_ui() -> void:
	var window := UIManager.find_window(&"atm_breach")
	if window == null or not window.has_method("bind_target"):
		UIManager.toast("Nothing to pick.", UIManager.ToastKind.WARN)
		return
	window.call("bind_target", self)
	UIManager.open(&"atm_breach")


func _offer_bank(player: Player) -> void:
	if not _in_reach(player):
		return
	if is_broken():
		_tell(player.peer_id, "Out of order.", UIManager.ToastKind.WARN)
		return
	if player.peer_id == _local_peer():
		_open_atm_ui()
	else:
		_rpc_open_atm.rpc_id(player.peer_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_open_atm() -> void:
	_open_atm_ui()


func _open_atm_ui() -> void:
	var window := UIManager.find_window(&"atm")
	if window == null:
		UIManager.toast("Nothing to open.", UIManager.ToastKind.WARN)
		return
	if window.has_method("bind_station"):
		window.call("bind_station", self)
	UIManager.open(&"atm")


func _offer_loot(player: Player) -> void:
	if not _in_reach(player):
		return
	if player.peer_id == _local_peer():
		_open_loot_ui()
	else:
		_rpc_open_loot.rpc_id(player.peer_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_open_loot() -> void:
	_open_loot_ui()


func _open_loot_ui() -> void:
	InventoryWindow.open_loot(self)


func request_break_lockpick(player: Player) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		_server_break_lockpick(player)
	else:
		_rpc_break_lockpick.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_break_lockpick() -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null:
		_server_break_lockpick(player)


func _server_break_lockpick(player: Player) -> void:
	if player == null or player.inventory == null:
		return
	ItemDB.break_lockpick(player)
	_notify_pick_broke(player.peer_id, ItemDB.lockpicks_left(player))


func _notify_pick_broke(peer: int, left: int) -> void:
	if peer <= 1:
		_on_pick_broke(left)
	else:
		_rpc_pick_broke.rpc_id(peer, left)


@rpc("authority", "call_remote", "reliable")
func _rpc_pick_broke(left: int) -> void:
	_on_pick_broke(left)


## The strip beside the lock shows the picks left; the last one ends the game.
func _on_pick_broke(left: int) -> void:
	LockDock.pick_broke(left)


## The breach window closed without a crack ([TimingLockWindow]): the host
## stops counting it as a pick in progress.
func cancel_lockpick() -> void:
	if NetUtil.is_server(self):
		_picking.erase(self)
	else:
		_rpc_cancel_pick.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_cancel_pick() -> void:
	if not NetUtil.is_server(self):
		return
	var entry: Variant = _picking.get(self)
	if entry != null and int(entry[0]) == multiplayer.get_remote_sender_id():
		_picking.erase(self)


## Server. The player working this machine's breach bars right now, if any.
func picking_player() -> Player:
	var entry: Variant = _picking.get(self)
	if entry == null:
		return null
	var player := NetUtil.player_for_peer(int(entry[0]))
	if player == null or player.is_dead() or not _in_reach(player) or is_broken() \
			or Time.get_ticks_msec() - int(entry[1]) > PICK_TIMEOUT_MSEC:
		_picking.erase(self)
		return null
	return player


## Server: the ATM [param player] is breaching, or null.
static func atm_picked_by(player: Player) -> Node:
	if player == null:
		return null
	for atm: Variant in _picking.keys():
		if not is_instance_valid(atm):
			_picking.erase(atm)
			continue
		if (atm as Node).call("picking_player") == player:
			return atm
	return null


func _exit_tree() -> void:
	_picking.erase(self)


func request_unlock(player: Player) -> void:
	if player == null:
		return
	if NetUtil.is_server(self):
		_server_unlock(player)
	else:
		_rpc_unlock.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_unlock() -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null:
		_server_unlock(player)


func _server_unlock(player: Player) -> void:
	if player == null or player.is_ragdolling():
		return
	if not _in_reach(player):
		return
	if is_broken():
		_tell(player.peer_id, "This ATM is gutted. Try again tomorrow.", UIManager.ToastKind.WARN)
		return
	if ItemDB.held_lockpick(player) == null and ItemDB.best_lockpick(player) == null:
		_tell(player.peer_id, "Hold a lockpick.", UIManager.ToastKind.WARN)
		return
	_crack(player)


func _crack(player: Player) -> void:
	_picking.erase(self)
	broken_until = GameState.clock() + 1.0
	net_broken = true
	set_process(true)
	_fill_loot()
	if Gangs != null:
		Gangs.report(&"atm_cracked", {"source": &"player", "peer": player.peer_id})
	if QuestLog != null:
		QuestLog.note_event(&"atm_cracked", {"source": &"player"})
	_offer_loot(player)


func _fill_loot() -> void:
	if inventory == null:
		return
	inventory.clear()
	inventory.add(GameState.CASH_ID, randi_range(1, 50))
	var order: Array = LOOT_PARTS.duplicate()
	order.shuffle()
	var extras := randi_range(1, mini(2, order.size()))
	for i in extras:
		var id := StringName(order[i])
		if not ItemDB.has_item(id):
			continue
		inventory.add(id, _loot_count(id))


func _loot_count(id: StringName) -> int:
	match id:
		&"electrical_component":
			return randi_range(1, 3)
		&"circuit_wire":
			return randi_range(1, 3)
		_:
			return randi_range(1, 2)


func _has_loot() -> bool:
	return inventory != null and inventory.total_used_slots() > 0


func _repair() -> void:
	if not net_broken and broken_until <= 0.0:
		return
	net_broken = false
	broken_until = 0.0
	set_process(false)
	if inventory != null:
		inventory.clear()


func request_deposit(amount: int) -> void:
	if NetUtil.is_server(self):
		_server_deposit(_local_player(), amount)
	else:
		_rpc_deposit.rpc_id(NetUtil.SERVER_ID, amount)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_deposit(amount: int) -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null:
		_server_deposit(player, amount)


func _server_deposit(player: Player, amount: int) -> void:
	if player == null or not _in_reach(player):
		return
	if is_broken():
		_tell(player.peer_id, "Out of order.", UIManager.ToastKind.WARN)
		return
	if GameState.cash_count(player) <= 0:
		_tell(player.peer_id, "No cash on you.", UIManager.ToastKind.WARN)
		return
	if GameState.atm_week_remaining(player) <= 0:
		_tell(player.peer_id, "Weekly deposit limit is %s." % GameState.format_money(GameState.ATM_WEEK_CAP),
			UIManager.ToastKind.WARN)
		return
	var took := GameState.deposit_to_bank(player, amount)
	if took > 0:
		_tell(player.peer_id, "Deposited %s." % GameState.format_money(took), UIManager.ToastKind.GOOD)


func request_withdraw(amount: int) -> void:
	if NetUtil.is_server(self):
		_server_withdraw(_local_player(), amount)
	else:
		_rpc_withdraw.rpc_id(NetUtil.SERVER_ID, amount)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_withdraw(amount: int) -> void:
	if not NetUtil.is_server(self):
		return
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player != null:
		_server_withdraw(player, amount)


func _server_withdraw(player: Player, amount: int) -> void:
	if player == null or not _in_reach(player):
		return
	if is_broken():
		_tell(player.peer_id, "Out of order.", UIManager.ToastKind.WARN)
		return
	if GameState.bank_balance() <= 0:
		_tell(player.peer_id, "Nothing in the bank.", UIManager.ToastKind.WARN)
		return
	var wanted := mini(amount, GameState.bank_balance())
	# The bag takes only what it has room for; the rest stays in the bank.
	if GameState.withdraw_from_bank(player, amount) < wanted:
		_tell(player.peer_id, "Pockets full.", UIManager.ToastKind.WARN)


func request_exchange(from_container: bool, from_index: int, to_container: bool,
		to_index: int) -> void:
	if NetUtil.is_server(self):
		_server_exchange(_local_peer(), from_container, from_index, to_container, to_index)
	else:
		_rpc_exchange.rpc_id(1, from_container, from_index, to_container, to_index)


func request_move(from_container: bool, index: int) -> void:
	if NetUtil.is_server(self):
		_server_move(_local_peer(), from_container, index)
	else:
		_rpc_move.rpc_id(1, from_container, index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_exchange(from_container: bool, from_index: int, to_container: bool,
		to_index: int) -> void:
	if NetUtil.is_server(self):
		_server_exchange(multiplayer.get_remote_sender_id(), from_container,
			from_index, to_container, to_index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_move(from_container: bool, index: int) -> void:
	if NetUtil.is_server(self):
		_server_move(multiplayer.get_remote_sender_id(), from_container, index)


## Server: [param peer] may split a stack in the broken ATM's guts (MMB,
## [method Inventory.request_split]): the same rule as moving one.
func allows_split(peer: int) -> bool:
	var player := NetUtil.player_for_peer(peer)
	return inventory != null and is_broken() and player != null and _in_reach(player)


func _server_exchange(peer: int, from_container: bool, from_index: int,
		to_container: bool, to_index: int) -> void:
	if inventory == null or not is_broken():
		return
	var player := NetUtil.player_for_peer(peer)
	if player == null or not _in_reach(player):
		return
	var src := inventory if from_container else player.inventory
	var dst := inventory if to_container else player.inventory
	if from_container != to_container:
		Inventory.drop_across(src, from_index, dst, to_index, from_container)
		return
	Inventory.exchange_slots(src, from_index, dst, to_index)


func _server_move(peer: int, from_container: bool, index: int) -> void:
	if inventory == null or not is_broken():
		return
	var player := NetUtil.player_for_peer(peer)
	if player == null or not _in_reach(player):
		return
	var src := inventory if from_container else player.inventory
	var dst := player.inventory if from_container else inventory
	if src.is_slot_empty(index):
		return
	if Inventory.quick_move(src, index, dst, from_container) == 0:
		_tell(peer, "No space left.", UIManager.ToastKind.ERROR)


func to_save_state() -> Dictionary:
	var data := {
		"broken": net_broken,
		"broken_until": broken_until,
	}
	if inventory != null:
		data["slots"] = inventory.to_save_array()
	return data


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row := data as Dictionary
	broken_until = float(row.get("broken_until", 0.0))
	net_broken = bool(row.get("broken", false)) or bool(row.get("unlocked", false))
	if inventory != null and row.has("slots"):
		inventory.from_save_array(row.get("slots", []))
	set_process(net_broken)
	if net_broken and GameState.clock() >= broken_until:
		_repair()


func reset_for_new_game() -> void:
	_repair()


func _in_reach(player: Player) -> bool:
	return player != null and player.global_position.distance_to(global_position) <= REACH


func _local_player() -> Player:
	return UIManager.local_player as Player


func _local_peer() -> int:
	var local := _local_player()
	if local != null:
		return local.peer_id
	return 1


func _tell(peer: int, reason: String, kind: UIManager.ToastKind) -> void:
	if peer <= 1:
		UIManager.toast(reason, kind)
	else:
		_rpc_tell.rpc_id(peer, reason, int(kind))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_tell(reason: String, kind: int) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(reason, kind as UIManager.ToastKind)


func _report_searched() -> void:
	if not NetUtil.is_server(self) or Gangs == null:
		return
	Gangs.report(&"source_searched", {"source": &"atm"})


func has_screen() -> bool:
	return _screen_mesh != null and not _screen_tris.is_empty()


func bind_screen(viewport: SubViewport) -> void:
	if _screen_mesh == null or viewport == null:
		return
	if _screen_mat == null:
		_screen_mat = ShaderMaterial.new()
		_screen_mat.shader = SCREEN_SHADER
	_screen_mat.set_shader_parameter(&"screen_tex", viewport.get_texture())
	_screen_mat.set_shader_parameter(&"grain_tex", SCREEN_GRAIN)
	_screen_mat.set_shader_parameter(&"uv_rect", Vector4(
		_uv_rect.position.x, _uv_rect.position.y,
		_uv_rect.end.x, _uv_rect.end.y))
	_screen_mat.set_shader_parameter(&"grain_mix", 0.0)
	_screen_mat.set_shader_parameter(&"flip_v", flip_screen_v)
	_screen_mesh.set_surface_override_material(_screen_surface, _screen_mat)


func unbind_screen() -> void:
	if _idle_view != null:
		bind_screen(_idle_view)


## The glass for [ScreenOverlay] (BRANK drawn at window resolution over it).
func screen_info() -> Dictionary:
	return {"mesh": _screen_mesh, "tris": _screen_tris, "uv_rect": _uv_rect,
		"flip_v": flip_screen_v, "grain_tex": SCREEN_GRAIN, "grain_mix": 0.0}


## Pose of CameraPosition looking at CameraFocus. Move those markers in the ATM scene.
func screen_camera_transform(_fov_degrees: float, _aspect: float, _viewer: Vector3) -> Transform3D:
	var from_node := get_node_or_null(^"CameraPosition") as Node3D
	var focus_node := get_node_or_null(^"CameraFocus") as Node3D
	if from_node == null or focus_node == null:
		return global_transform
	var from := from_node.global_position
	var toward := focus_node.global_position - from
	if toward.length_squared() < 0.0004:
		toward = -global_basis.z
	return Transform3D(Basis.looking_at(toward, Vector3.UP), from)


func pick_screen_uv(cam: Camera3D, vp_mouse: Vector2) -> Vector2:
	if cam == null or _screen_mesh == null or _screen_tris.is_empty():
		return Vector2(-1, -1)
	var from := cam.project_ray_origin(vp_mouse)
	var dir := cam.project_ray_normal(vp_mouse)
	var inv := _screen_mesh.global_transform.affine_inverse()
	var local_from := inv * from
	var local_dir := inv.basis * dir
	var best_d := 1.0e9
	var best_uv := Vector2(-1, -1)
	for tri: Dictionary in _screen_tris:
		var hit: Variant = Geometry3D.ray_intersects_triangle(
			local_from, local_dir, tri["a"], tri["b"], tri["c"])
		if hit == null:
			continue
		var p := hit as Vector3
		var d := local_from.distance_to(p)
		if d >= best_d:
			continue
		best_d = d
		best_uv = _bary_uv(p, tri)
	if best_uv.x < 0.0:
		return best_uv
	return _mesh_uv_to_ui(best_uv)


func _mount_model() -> void:
	var old := get_node_or_null(^"Mesh")
	if old != null:
		old.free()
	_model = get_node_or_null(^"Model") as Node3D
	if _model == null:
		_model = MODEL_SCENE.instantiate() as Node3D
		if _model == null:
			push_warning("ATM model failed to instance")
			return
		_model.name = "Model"
		add_child(_model)
		_seat_model()
	_find_screen(_model)
	_cache_screen()
	_fit_collision()
	_ensure_idle_screen()


func _ensure_idle_screen() -> void:
	var vp := get_node_or_null(^"IdleScreen") as SubViewport
	if vp == null:
		vp = SubViewport.new()
		vp.name = "IdleScreen"
		vp.disable_3d = true
		vp.transparent_bg = false
		vp.size = Vector2i(800, 636)
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(vp)
		var bg := ColorRect.new()
		bg.color = Color.BLACK
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vp.add_child(bg)
		var label := Label.new()
		label.text = "ATM"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.set_anchors_preset(Control.PRESET_FULL_RECT)
		label.add_theme_font_size_override("font_size", 64)
		label.add_theme_color_override("font_color", Color(0.94, 0.95, 0.97))
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vp.add_child(label)
	_idle_view = vp
	bind_screen(_idle_view)
	call_deferred("_warm_idle_screen")


func _warm_idle_screen() -> void:
	if _idle_view == null:
		return
	_idle_view.render_target_update_mode = SubViewport.UPDATE_ONCE


func _seat_model() -> void:
	if _model == null:
		return
	var box := _aabb_in_parent(_model)
	if box.size.length_squared() < 0.0001:
		return
	var shift := Vector3(-box.get_center().x, -box.position.y, -box.get_center().z)
	_model.position += shift


func _fit_collision() -> void:
	if _model == null:
		return
	var box := _aabb_in_parent(_model)
	if box.size.length_squared() < 0.0001:
		return
	var body := get_node_or_null(^"Shape") as CollisionShape3D
	if body != null:
		var shape := BoxShape3D.new()
		shape.size = box.size
		body.shape = shape
		body.position = box.get_center()
	var use := get_node_or_null(^"Interactable/Shape") as CollisionShape3D
	if use != null:
		var shape := BoxShape3D.new()
		shape.size = box.size + Vector3(0.34, 0.26, 0.34)
		use.shape = shape
		use.position = box.get_center()


func _aabb_in_parent(root: Node) -> AABB:
	var inv := global_transform.affine_inverse()
	var box := AABB()
	var any := false
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		for child: Node in node.get_children():
			pending.append(child)
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var to_parent := inv * mi.global_transform
		var mesh_box := mi.mesh.get_aabb()
		var origin := mesh_box.position
		var size := mesh_box.size
		for corner: Vector3 in [
			origin,
			origin + Vector3(size.x, 0.0, 0.0),
			origin + Vector3(0.0, size.y, 0.0),
			origin + Vector3(0.0, 0.0, size.z),
			origin + Vector3(size.x, size.y, 0.0),
			origin + Vector3(size.x, 0.0, size.z),
			origin + Vector3(0.0, size.y, size.z),
			origin + size,
		]:
			var point := to_parent * corner
			if not any:
				box = AABB(point, Vector3.ZERO)
				any = true
			else:
				box = box.expand(point)
	return box


func _find_screen(node: Node) -> void:
	if _named_screen():
		return
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var count := mi.mesh.get_surface_count()
			for i in count:
				var mat := mi.mesh.surface_get_material(i)
				var n := String(mat.resource_name) if mat != null else ""
				if n.findn("screen") >= 0:
					_screen_mesh = mi
					_screen_surface = i
					return
			if _screen_mesh == null and count >= 3:
				_screen_mesh = mi
				_screen_surface = count - 1
	for child: Node in node.get_children():
		_find_screen(child)


func _named_screen() -> bool:
	if _screen_mesh == null or _screen_mesh.mesh == null or _screen_surface < 0:
		return false
	var mat := _screen_mesh.mesh.surface_get_material(_screen_surface)
	return mat != null and String(mat.resource_name).findn("screen") >= 0


func _cache_screen() -> void:
	_screen_tris.clear()
	if _screen_mesh == null or _screen_mesh.mesh == null or _screen_surface < 0:
		return
	var arrays := _screen_mesh.mesh.surface_get_arrays(_screen_surface)
	if arrays.is_empty():
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if verts.is_empty() or uvs.is_empty():
		return
	var uv_min := Vector2(INF, INF)
	var uv_max := Vector2(-INF, -INF)
	for uv: Vector2 in uvs:
		uv_min.x = minf(uv_min.x, uv.x)
		uv_min.y = minf(uv_min.y, uv.y)
		uv_max.x = maxf(uv_max.x, uv.x)
		uv_max.y = maxf(uv_max.y, uv.y)
	_uv_rect = Rect2(uv_min, uv_max - uv_min)
	if idx.is_empty():
		for i in range(0, verts.size() - 2, 3):
			_screen_tris.append(_tri(verts, uvs, i, i + 1, i + 2))
	else:
		for i in range(0, idx.size() - 2, 3):
			_screen_tris.append(_tri(verts, uvs, idx[i], idx[i + 1], idx[i + 2]))
	if _screen_tris.is_empty():
		return
	var centroid := Vector3.ZERO
	var normal := Vector3.ZERO
	for tri: Dictionary in _screen_tris:
		var a: Vector3 = tri["a"]
		var b: Vector3 = tri["b"]
		var c: Vector3 = tri["c"]
		centroid += (a + b + c) / 3.0
		normal += (b - a).cross(c - a)
	centroid /= float(_screen_tris.size())
	if normal.length_squared() < 0.000001:
		normal = Vector3(0.0, 0.0, 1.0)
	else:
		normal = normal.normalized()
	var up_guess := Vector3.UP
	if absf(normal.dot(up_guess)) > 0.95:
		up_guess = Vector3.FORWARD
	var up := (up_guess - normal * normal.dot(up_guess)).normalized()
	var right := up.cross(normal).normalized()
	var min_r := INF
	var max_r := -INF
	var min_u := INF
	var max_u := -INF
	for tri: Dictionary in _screen_tris:
		for key: String in ["a", "b", "c"]:
			var delta: Vector3 = tri[key] - centroid
			var along_r := delta.dot(right)
			var along_u := delta.dot(up)
			min_r = minf(min_r, along_r)
			max_r = maxf(max_r, along_r)
			min_u = minf(min_u, along_u)
			max_u = maxf(max_u, along_u)
	_screen_center = centroid
	_screen_normal = normal
	_screen_up = up
	_screen_right = right
	_screen_half = Vector2(maxf(max_r - min_r, 0.05), maxf(max_u - min_u, 0.05)) * 0.5


func _tri(verts: PackedVector3Array, uvs: PackedVector2Array, ia: int, ib: int, ic: int) -> Dictionary:
	return {
		"a": verts[ia], "b": verts[ib], "c": verts[ic],
		"uva": uvs[ia], "uvb": uvs[ib], "uvc": uvs[ic],
	}


func _bary_uv(p: Vector3, tri: Dictionary) -> Vector2:
	var a: Vector3 = tri["a"]
	var b: Vector3 = tri["b"]
	var c: Vector3 = tri["c"]
	var v0 := b - a
	var v1 := c - a
	var v2 := p - a
	var d00 := v0.dot(v0)
	var d01 := v0.dot(v1)
	var d11 := v1.dot(v1)
	var d20 := v2.dot(v0)
	var d21 := v2.dot(v1)
	var denom := d00 * d11 - d01 * d01
	if absf(denom) < 0.0000001:
		return tri["uva"]
	var v := (d11 * d20 - d01 * d21) / denom
	var w := (d00 * d21 - d01 * d20) / denom
	var u := 1.0 - v - w
	var uva: Vector2 = tri["uva"]
	var uvb: Vector2 = tri["uvb"]
	var uvc: Vector2 = tri["uvc"]
	return uva * u + uvb * v + uvc * w


func _mesh_uv_to_ui(mesh_uv: Vector2) -> Vector2:
	var span := _uv_rect.size
	if span.x < 0.0001 or span.y < 0.0001:
		return Vector2(-1, -1)
	var ui := (mesh_uv - _uv_rect.position) / span
	if flip_screen_v:
		ui.y = 1.0 - ui.y
	if ui.x < -0.02 or ui.x > 1.02 or ui.y < -0.02 or ui.y > 1.02:
		return Vector2(-1, -1)
	return Vector2(clampf(ui.x, 0.0, 1.0), clampf(ui.y, 0.0, 1.0))
