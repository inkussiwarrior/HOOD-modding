class_name CashSafe
extends StorageContainer

## Placeable home safe (`cash_safe`, sold by the pawnbroker): the casino
## `Safe.glb` (the heist [BankSafe]'s model) with a [constant SLOTS]-slot
## shared [Inventory] that takes cash ([constant GameState.CASH_ID]) and
## nothing else. No sockets: the loot window is the only way in.
##
## E on a shut safe swings the door open and opens the window; the door
## shuts when the last viewer closes it or walks off (as the dumpster lid).
## E on an open safe shuts it and closes everyone's window, like a cabinet
## door. The host keeps the viewers; every peer animates the door.
##
## Inside, [constant MAX_STACKS] cash stacks (bundles of `MoneyStack.glb` in
## one [MultiMeshInstance3D]) sit on the floor and the two `Shelf*` plates;
## how many show follows the cash inside against what the slots can hold
## ([method stacks_for]), redrawn on [signal Inventory.changed] (every peer,
## the shared inventory replicates). Front of the scene is +Z.

## Slots in the safe's window.
const SLOTS := 12
## Refused when anything but cash goes in.
const CASH_ONLY_TEXT := "Only cash goes in the safe."
const DOOR_DEGREES := 105.0
const DOOR_SECONDS := 0.55
## Server: how often viewers who left or walked off are dropped.
const VIEWER_CHECK_SECONDS := 0.5
## Cash stacks a full safe shows.
const MAX_STACKS := 60
## Stack grid per compartment: columns across (x), rows deep (z).
const STACK_COLUMNS := 5
const STACK_ROWS := 4
## Bundles per stack: side by side, then layers.
const STACK_SIDE := 2
const STACK_LAYERS := 3
## Inside the shell, in scene space: floor top, ceiling, side walls, back
## wall and the shut door's inner face.
const INSIDE_FLOOR := 0.073
const INSIDE_CEILING := 1.013
const INSIDE_HALF_X := 0.327
const INSIDE_BACK := -0.308
const INSIDE_FRONT := 0.30
const BUNDLE_SCENE := "res://assets/Furniture/CASINO/MoneyStack.glb"

@export var door_path: NodePath = ^"Model/Safe/Safe Door"

var _door: Node3D
var _door_rest := Transform3D.IDENTITY
var _door_amount := 0.0
var _door_open := false
## Server: peers with the window up.
var _viewers: Dictionary = {}
var _viewer_check := 0.0
var _cash_mesh: MultiMeshInstance3D
var _stacks_shown := -1

## The bundle mesh and its pose in the GLB, loaded once.
static var _bundle_mesh: Mesh
static var _bundle_xform := Transform3D.IDENTITY
static var _bundle_size := Vector3(0.058, 0.063, 0.125)


func _ready() -> void:
	storage_label = "Safe"
	slot_count = SLOTS
	super._ready()
	add_to_group(&"cash_safe")
	if interactable != null:
		interactable.prompt_provider = _prompt
		interactable.window_gate = func(_p: Node) -> bool: return not _door_open
		interactable.punch_on_interact = false
	_door = get_node_or_null(door_path) as Node3D
	if _door != null:
		_door_rest = _door.transform
	if inventory != null and not inventory.changed.is_connected(_refresh_cash):
		inventory.changed.connect(_refresh_cash)
	_refresh_cash()
	# Ticks only while the door moves or someone has the window up.
	set_process(false)
	if not has_meta(&"build_ghost") and not NetUtil.is_server(self) \
			and multiplayer.multiplayer_peer != null:
		_ask_door.call_deferred()


# --------------------------------------------------------------------------
# Cash only
# --------------------------------------------------------------------------

static func accepts_item(id: StringName) -> bool:
	return GameState.is_cash(id)


func _server_exchange(peer: int, from_container: bool, from_index: int,
		to_container: bool, to_index: int) -> void:
	var player := _find_player(peer)
	if player == null:
		return
	if from_container != to_container:
		# Into the safe, or a bag stack swapped in for one taken out.
		var bag_index := to_index if from_container else from_index
		var incoming := player.inventory.slot_id(bag_index)
		if incoming != &"" and not accepts_item(incoming):
			_reject(peer, CASH_ONLY_TEXT)
			return
	super._server_exchange(peer, from_container, from_index, to_container, to_index)


func _server_move(peer: int, from_container: bool, index: int) -> void:
	var player := _find_player(peer)
	if player == null:
		return
	if not from_container:
		var incoming := player.inventory.slot_id(index)
		if incoming != &"" and not accepts_item(incoming):
			_reject(peer, CASH_ONLY_TEXT)
			return
	super._server_move(peer, from_container, index)


## Cash inside.
func cash_inside() -> int:
	return inventory.count_of(GameState.CASH_ID) if inventory != null else 0


## Cash the slots can hold.
func cash_capacity() -> int:
	var item := ItemDB.get_item(GameState.CASH_ID)
	return SLOTS * (item.max_stack if item != null else 10000)


## Stacks drawn for [param cash] in a safe that holds [param capacity]:
## none when empty, at least one for any cash, [constant MAX_STACKS] full.
static func stacks_for(cash: int, capacity: int) -> int:
	if cash <= 0 or capacity <= 0:
		return 0
	return clampi(ceili(float(cash) / float(capacity) * MAX_STACKS - 0.0001), 1, MAX_STACKS)


## Stacks showing now.
func stacks_shown() -> int:
	return maxi(_stacks_shown, 0)


# --------------------------------------------------------------------------
# Door and viewers
# --------------------------------------------------------------------------

func is_door_open() -> bool:
	return _door_open


func _prompt(_player: Node) -> String:
	return Loc.verb_object("Close" if _door_open else "Open", storage_label)


## E: a shut safe opens with the window for [param player]; an open one shuts
## on everyone.
func _on_interacted(player: Node) -> void:
	var viewer := player as Player
	if viewer == null or not NetUtil.is_server(self):
		return
	if _door_open:
		var peers := _viewers.keys()
		_viewers.clear()
		_set_door(false)
		for peer: Variant in peers:
			if int(peer) == NetUtil.SERVER_ID or int(peer) == _local_peer():
				_close_window_local()
			elif multiplayer.multiplayer_peer != null:
				_rpc_close_window.rpc_id(int(peer))
		return
	_viewers[viewer.peer_id] = true
	_set_door(true)
	if viewer.is_local:
		_open_ui_local()
	else:
		_open_ui.rpc_id(viewer.peer_id)


## The storage window closed on this peer.
func request_loot_closed() -> void:
	if NetUtil.is_server(self):
		_drop_viewer(_local_peer())
	else:
		_rpc_loot_closed.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_loot_closed() -> void:
	if NetUtil.is_server(self):
		_drop_viewer(multiplayer.get_remote_sender_id())


func _drop_viewer(peer: int) -> void:
	_viewers.erase(peer)
	if _viewers.is_empty():
		_set_door(false)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_close_window() -> void:
	if NetUtil.from_server(self):
		_close_window_local()


## This peer's window, if it shows this safe, shuts (the door was closed on it).
func _close_window_local() -> void:
	var sheet := UIManager.find_window(&"inventory") as InventoryWindow
	if sheet != null and sheet.is_open and sheet.loot_container() == self:
		sheet.close()


## Server: swing the door on every peer.
func _set_door(open: bool) -> void:
	if open == _door_open:
		return
	_apply_door(open)
	if multiplayer.multiplayer_peer != null and is_inside_tree():
		_rpc_door.rpc(open)


func _apply_door(open: bool) -> void:
	_door_open = open
	set_process(true)
	Sfx.play_at(&"ui_click", self, -10.0, 0.7 if open else 0.55)


func _ask_door() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		_rpc_door_please.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_door_please() -> void:
	if NetUtil.is_server(self):
		_rpc_door.rpc_id(multiplayer.get_remote_sender_id(), _door_open)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_door(open: bool) -> void:
	if not NetUtil.from_server(self) or open == _door_open:
		return
	_apply_door(open)


func _process(delta: float) -> void:
	var moving := false
	if _door != null:
		var target := 1.0 if _door_open else 0.0
		if not is_equal_approx(_door_amount, target):
			moving = true
			_door_amount = move_toward(_door_amount, target, delta / DOOR_SECONDS)
			var eased := _door_amount * _door_amount * (3.0 - 2.0 * _door_amount)
			# The free edge runs along the door's local -Z; +yaw swings it out of the front.
			_door.transform = _door_rest.rotated_local(Vector3.UP, deg_to_rad(DOOR_DEGREES) * eased)
	if not NetUtil.is_server(self) or _viewers.is_empty():
		if not moving:
			set_process(false)
		return
	_viewer_check -= delta
	if _viewer_check > 0.0:
		return
	_viewer_check = VIEWER_CHECK_SECONDS
	# Left the session or walked off with the window still up.
	for peer: Variant in _viewers.keys():
		if not _in_reach(NetUtil.player_for_peer(int(peer))):
			_viewers.erase(peer)
	if _viewers.is_empty():
		_set_door(false)


# --------------------------------------------------------------------------
# Cash stacks
# --------------------------------------------------------------------------

func _build_visuals() -> void:
	for node: Node in get_children():
		if String(node.name).begins_with("Shelf") and node is MeshInstance3D \
				and (node as MeshInstance3D).material_override == null:
			(node as MeshInstance3D).material_override = RetroStyle.material(
				Color(0.2, 0.21, 0.22), RetroStyle.TextureKind.METAL)
	_load_bundle()
	if _bundle_mesh == null:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _bundle_mesh
	var poses := bundle_poses()
	mm.instance_count = poses.size()
	for i in poses.size():
		mm.set_instance_transform(i, poses[i])
	mm.visible_instance_count = 0
	_cash_mesh = MultiMeshInstance3D.new()
	_cash_mesh.name = "Cash"
	_cash_mesh.multimesh = mm
	_cash_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_cash_mesh)


## Every bundle's pose (scene space), [constant STACK_SIDE] x
## [constant STACK_LAYERS] per stack, stacks in [method stack_spots] order.
## The bundle mesh is [method bundle_mesh].
func bundle_poses() -> Array[Transform3D]:
	_load_bundle()
	var out: Array[Transform3D] = []
	for spot: Transform3D in stack_spots():
		for layer in STACK_LAYERS:
			for side in STACK_SIDE:
				var x := (float(side) - (STACK_SIDE - 1) * 0.5) * (_bundle_size.x + 0.001)
				var y := _bundle_size.y * (float(layer) + 0.5)
				out.append(spot * Transform3D(Basis.IDENTITY, Vector3(x, y, 0.0)) * _bundle_xform)
	return out


static func bundle_mesh() -> Mesh:
	_load_bundle()
	return _bundle_mesh


## One pose per stack (bottom centre, scene space) in fill order: bottom
## compartment first, front row first, centre column out. A stack never
## leaves its compartment (side walls, back wall, the shut door's face,
## the shelf above).
func stack_spots() -> Array[Transform3D]:
	var floors: Array[float] = [INSIDE_FLOOR]
	for node: Node in get_children():
		if String(node.name).begins_with("Shelf") and node is MeshInstance3D:
			var box := (node as MeshInstance3D).get_aabb()
			floors.append((node as MeshInstance3D).position.y + box.end.y)
	floors.sort()
	var pitch_x := (INSIDE_HALF_X * 2.0 - 0.01) / STACK_COLUMNS
	var depth := INSIDE_FRONT - INSIDE_BACK - 0.02
	var pitch_z := depth / STACK_ROWS
	var order_x: Array[int] = []
	var mid := STACK_COLUMNS / 2
	order_x.append(mid)
	for step in range(1, STACK_COLUMNS):
		for side: int in [-1, 1]:
			var col := mid + side * step
			if col >= 0 and col < STACK_COLUMNS and not order_x.has(col):
				order_x.append(col)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4517
	var out: Array[Transform3D] = []
	for floor_y: float in floors:
		for row in range(STACK_ROWS - 1, -1, -1):
			for col: int in order_x:
				if out.size() >= MAX_STACKS:
					return out
				var x := -INSIDE_HALF_X + 0.005 + pitch_x * (float(col) + 0.5)
				var z := INSIDE_BACK + 0.01 + pitch_z * (float(row) + 0.5)
				var jitter := Vector3(rng.randf_range(-0.002, 0.002), 0.0, rng.randf_range(-0.002, 0.002))
				var yaw := deg_to_rad(rng.randf_range(-3.0, 3.0))
				out.append(Transform3D(Basis(Vector3.UP, yaw), Vector3(x, floor_y + 0.001, z) + jitter))
	return out


## Redraws the stacks for the cash inside (every peer).
func _refresh_cash() -> void:
	if _cash_mesh == null or _cash_mesh.multimesh == null:
		return
	var n := stacks_for(cash_inside(), cash_capacity())
	if n == _stacks_shown:
		return
	_stacks_shown = n
	_cash_mesh.multimesh.visible_instance_count = mini(n * STACK_SIDE * STACK_LAYERS,
		_cash_mesh.multimesh.instance_count)


static func _load_bundle() -> void:
	if _bundle_mesh != null:
		return
	var packed := load(BUNDLE_SCENE) as PackedScene
	if packed == null:
		return
	var root := packed.instantiate() as Node3D
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		var xform := Transform3D.IDENTITY
		var walk: Node = mi
		while walk != null and walk != root:
			if walk is Node3D:
				xform = (walk as Node3D).transform * xform
			walk = walk.get_parent()
		var box := xform * mi.mesh.get_aabb()
		# Centred on its own origin, bottom at 0 handled by the layer offset.
		_bundle_xform = Transform3D(Basis.IDENTITY, -box.get_center()) * xform
		_bundle_size = box.size
		_bundle_mesh = mi.mesh
		break
	root.free()


## The inventory key at the safe opens it like E ([NearbyStorage]).
func inventory_key_opens(player: Node) -> bool:
	return interactable != null and interactable.can_interact(player) and not has_meta(&"build_ghost")


## Server: the inventory key at the safe. Shut: E (the door and the window).
## Open: this player's window too; the key never shuts it on the others.
func _key_open_for(p: Player) -> void:
	if not _door_open:
		_on_interacted(p)
		return
	_viewers[p.peer_id] = true
	if p.is_local:
		_open_ui_local()
	else:
		_open_ui.rpc_id(p.peer_id)
