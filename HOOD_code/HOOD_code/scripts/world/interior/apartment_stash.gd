class_name ApartmentStash
extends Node3D

## Something worth going through in a resident's flat: a sideboard, a cabinet,
## the space under the bed. Built by [BuildingInterior] on every peer in the
## same order, so the shared inventory replicates by path. The server rolls
## the contents the first time someone searches it, and again once a couple of
## in-game days have gone by and it has been emptied.

const SLOTS := 8
const RESTOCK_DAYS := 2
## id, chance, min, max. Electronics and scrap are common, cash fairly common,
## guns rare.
const LOOT := [
	[&"dlloral", 0.55, 15, 120],
	[&"money_bag", 0.02, 1, 1],
	[&"radio", 0.12, 1, 1],
	[&"circuit_board", 0.14, 1, 1],
	[&"electrical_component", 0.20, 1, 2],
	[&"battery", 0.30, 1, 3],
	[&"power_cell", 0.06, 1, 1],
	[&"sheet_metal", 0.20, 1, 2],
	[&"metal_scrap", 0.26, 1, 3],
	[&"screw_bag", 0.16, 1, 1],
	[&"gear", 0.10, 1, 2],
	[&"pack_of_cigarettes", 0.22, 1, 2],
	[&"canned_beans", 0.14, 1, 2],
	[&"snack_cookies", 0.08, 1, 1],
	[&"instant_noodles", 0.14, 1, 2],
	[&"energy_drink", 0.10, 1, 2],
	[&"lockpick", 0.07, 1, 1],
	[&"knife", 0.06, 1, 1],
	[&"pistol_ammo", 0.06, 3, 9],
	[&"pistol", 0.035, 1, 1],
]
const MAX_STACKS := 4

var storage_label := "Stash"
var apartment := -1
var inventory: Inventory
var interactable: Interactable
var _rolled_day := -1000


func setup(box: AABB, label: String, apt: int) -> void:
	_build(Transform3D(Basis.IDENTITY, box.get_center()),
		box.size.max(Vector3(0.5, 0.4, 0.5)) + Vector3(0.12, 0.12, 0.12), label, apt)


## A stash whose search volume is exactly [param size], turned and placed by
## [param xform] in the parent's space (under a bed: [BedZones]).
func setup_zone(xform: Transform3D, size: Vector3, label: String, apt: int) -> void:
	_build(xform, size, label, apt)


func _build(xform: Transform3D, size: Vector3, label: String, apt: int) -> void:
	storage_label = label
	apartment = apt
	transform = xform
	inventory = Inventory.new()
	inventory.name = "Inventory"
	inventory.slot_count = SLOTS
	inventory.shared = true
	add_child(inventory)
	interactable = Interactable.new()
	interactable.name = "Interactable"
	interactable.display_name = label
	interactable.verb = "Search"
	interactable.opens_window = &"inventory"
	interactable.punch_on_interact = false
	interactable.sound_on_interact = &"ui_click"
	interactable.max_distance = 2.6
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	interactable.add_child(col)
	add_child(interactable)
	interactable.interacted.connect(_on_interacted)


func _on_interacted(_player: Node) -> void:
	_ensure_loot()
	if NetUtil.is_server(self) and QuestLog != null:
		QuestLog.note_event(&"storage_searched", {"at": global_position})


func _ensure_loot() -> void:
	if not NetUtil.is_server(self) or inventory == null:
		return
	var today := GameState.day if GameState != null else 0
	if today - _rolled_day < RESTOCK_DAYS:
		return
	if _rolled_day > -1000 and inventory.total_used_slots() > 0:
		return
	_rolled_day = today
	var stacks := 0
	var order := range(LOOT.size())
	order.shuffle()
	for i: int in order:
		var row: Array = LOOT[i]
		if randf() > float(row[1]) or not ItemDB.has_item(row[0]):
			continue
		inventory.add(row[0], randi_range(int(row[2]), int(row[3])))
		stacks += 1
		if stacks >= MAX_STACKS:
			break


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
	if multiplayer.is_server():
		_server_exchange(multiplayer.get_remote_sender_id(), from_container,
			from_index, to_container, to_index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_move(from_container: bool, index: int) -> void:
	if multiplayer.is_server():
		_server_move(multiplayer.get_remote_sender_id(), from_container, index)


## Server: [param peer] may split a stack in the stash (MMB,
## [method Inventory.request_split]): the same reach as moving one.
func allows_split(peer: int) -> bool:
	var player := _find_player(peer)
	return player != null and _in_reach(player)


func _server_exchange(peer: int, from_container: bool, from_index: int,
		to_container: bool, to_index: int) -> void:
	var player := _find_player(peer)
	if player == null or not _in_reach(player):
		return
	var src := inventory if from_container else player.inventory
	var dst := inventory if to_container else player.inventory
	# Across the panes: on top of the same item first ([method Inventory.drop_across]).
	if from_container != to_container:
		if not Inventory.drop_across(src, from_index, dst, to_index, from_container):
			player._toast_owner("No space left.", UIManager.ToastKind.WARN)
		return
	Inventory.exchange_slots(src, from_index, dst, to_index)


func _server_move(peer: int, from_container: bool, index: int) -> void:
	var player := _find_player(peer)
	if player == null or not _in_reach(player):
		return
	var src := inventory if from_container else player.inventory
	var dst := player.inventory if from_container else inventory
	if src.is_slot_empty(index):
		return
	# Nothing moves with no room on the other side: the stack stays put and
	# the mover hears so, like every other chest.
	if Inventory.quick_move(src, index, dst, from_container) == 0:
		player._toast_owner("No space left.", UIManager.ToastKind.WARN)


func _in_reach(player: Player) -> bool:
	return player.global_position.distance_to(global_position) <= 4.0


func _local_peer() -> int:
	var local := UIManager.local_player as Player
	return local.peer_id if local != null else 1


## Peer 0 (a local call) and 1 are the host's body.
func _find_player(peer: int) -> Player:
	return NetUtil.player_for_peer(peer if peer > NetUtil.SERVER_ID else NetUtil.SERVER_ID)
