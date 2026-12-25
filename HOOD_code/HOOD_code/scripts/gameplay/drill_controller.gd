class_name DrillController
extends Node3D

## Held-drill placement. Ghost snaps to a [DrillSocket]; hold LMB to plant.
## A planted rig with jobs left is pocketed with E (its "Pickup" Interactable).

signal preview_changed(item: ItemData, valid: bool)
signal hold_progress(ratio: float)

const MAX_REACH := 4.6

@export var player_path: NodePath = ^".."
@export var place_seconds: float = 4.0

var _player: Player
var _item: ItemData
var _ghost: Node3D
var _socket: DrillSocket
var _hold := 0.0
var _is_local := false


func _ready() -> void:
	_player = get_node_or_null(player_path) as Player
	set_process(false)


func set_local(value: bool) -> void:
	_is_local = value
	set_process(value)
	if not value:
		_clear()


func on_selection_changed(item: ItemData) -> void:
	if not _is_local:
		return
	if item != null and item.is_drill_tool():
		if _item != item:
			_item = item
			_build_ghost()
		preview_changed.emit(_item, _socket != null)
	else:
		_item = null
		_clear_ghost()
		_socket = null
		_reset_hold()
		preview_changed.emit(null, false)


func is_previewing() -> bool:
	return _ghost != null


## LMB while a drill is selected. Hold is in [_process].
func handle_use() -> bool:
	if not _is_local or _item == null or not _item.is_drill_tool():
		return false
	if not UIManager.gameplay_has_focus():
		return true
	if _socket == null:
		_player.hand.play_deny()
		Sfx.play_ui(&"ui_error", -16.0)
		# On a plate that refuses (a heist lock outside its run): say why.
		var reason := refusal_on_ray(_player.get_tree(), _player.aim_origin(), _player.aim_direction(), _player)
		UIManager.toast(reason if reason != "" else "Needs a heavy lock plate.", UIManager.ToastKind.WARN, 1.4)
	return true


func _process(delta: float) -> void:
	if not UIManager.gameplay_has_focus():
		if _ghost != null:
			_ghost.visible = false
		_reset_hold()
		return
	if _item != null and _item.is_drill_tool():
		_process_place(delta)


func _process_place(delta: float) -> void:
	if _ghost == null or _player == null or _item == null:
		_reset_hold()
		return

	_socket = _aim_socket()
	var valid := _socket != null
	if _ghost != null:
		_ghost.visible = valid
		if valid:
			_ghost.global_transform = _socket.attach_xform()
			_ghost.scale = Vector3.ONE
	preview_changed.emit(_item, valid)

	if valid and Input.is_action_pressed(&"use_item"):
		_hold += delta
		var need := place_seconds if place_seconds > 0.05 else 4.0
		hold_progress.emit(clampf(_hold / need, 0.0, 1.0))
		if _hold >= need:
			_socket.request_place(_player)
			_player.hand.play_use()
			_reset_hold()
			_clear()
			on_selection_changed(_player.inventory.selected_item())
	else:
		_reset_hold()


func _aim_socket() -> DrillSocket:
	if _player == null or not _player.is_inside_tree():
		return null
	return socket_on_ray(get_tree(), _player.aim_origin(), _player.aim_direction(), _player)


## The free plate a drill aimed from [param from] along [param dir] snaps to
## for [param player], or null.
static func socket_on_ray(tree: SceneTree, from: Vector3, dir: Vector3, player: Node) -> DrillSocket:
	var best: DrillSocket = null
	var best_dist := MAX_REACH
	for node: Node in tree.get_nodes_in_group(DrillSocket.GROUP):
		var socket := node as DrillSocket
		if socket == null or not socket.can_accept(player):
			continue
		if not socket.ray_hits(from, dir, MAX_REACH):
			continue
		var dist := from.distance_to(socket.attach_xform().origin)
		if dist < best_dist:
			best_dist = dist
			best = socket
	return best


## Why the free plate on the ray refuses [param player] (its host's
## `drill_refusal`), or "".
static func refusal_on_ray(tree: SceneTree, from: Vector3, dir: Vector3, player: Node) -> String:
	for node: Node in tree.get_nodes_in_group(DrillSocket.GROUP):
		var socket := node as DrillSocket
		if socket == null or socket.occupied or not socket.ray_hits(from, dir, MAX_REACH):
			continue
		var host := socket.host()
		if host != null and host.has_method(&"drill_refusal"):
			var reason := String(host.call(&"drill_refusal", player))
			if reason != "":
				return reason
	return ""


func _build_ghost() -> void:
	_clear_ghost()
	var host := _fx_root()
	if host == null or _item == null:
		return
	_ghost = Node3D.new()
	_ghost.name = "DrillGhost"
	_ghost.set_meta(&"build_ghost", true)
	host.add_child(_ghost)
	var preview := Placeholder.visual_for(_item)
	if preview != null:
		preview.name = "Preview"
		_ghost.add_child(preview)
		BuildController.neutralize_preview(preview)
		RetroStyle.apply_to_tree(preview, RetroStyle.ghost_material(Color(0.35, 0.95, 0.55, 0.45)))
	_ghost.visible = false


func _clear() -> void:
	_clear_ghost()
	_socket = null
	_reset_hold()
	preview_changed.emit(null, false)


func _clear_ghost() -> void:
	if _ghost != null:
		_ghost.queue_free()
		_ghost = null


func _reset_hold() -> void:
	if _hold != 0.0:
		_hold = 0.0
		hold_progress.emit(0.0)


func _fx_root() -> Node3D:
	if WorldRuntime.current == null:
		return null
	return BuildController.net_local(WorldRuntime.current.local_fx)
