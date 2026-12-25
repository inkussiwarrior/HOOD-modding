class_name BankSafe
extends StaticBody3D

## Drill-only safe built on the casino `Safe.glb` (body + `Safe Door` mesh).
## A child [DrillSocket] in front of the door takes a planted drill; when the
## job finishes the door swings open on every peer. A heist [MoneyStack]
## (under the site's `Loot`) standing inside then becomes its money bag,
## pinned in the `BagHold` ([SafeBagHold], [method Heists.server_safe_opened]),
## and the crew takes it out with E / LMB. While shut, the door's collider
## blocks the interact ray to the cash behind it.
##
## [method restore_closed] shuts and relocks it ([HeistSite.reset_area]); the
## site reset has already taken any drill off the plate and back to whoever
## planted it ([method DrillSocket.server_return_rig]).
## Front of the scene is +Z.

const GROUP := &"bank_safe"
## Same words as a heist door outside its run (`SwingDoor.HEIST_LOCKED_MESSAGE`).
const HEIST_LOCKED_MESSAGE := "Plan this job in the Mission Planner"

@export var display_name := "Safe"
## Seconds the planted drill runs before the door pops. Copied onto the socket.
@export var drill_seconds := 45.0
@export var open_degrees := 105.0
@export var open_seconds := 1.2
@export var door_path: NodePath = ^"Model/Safe/Safe Door"

var is_open := false

var _door: Node3D
var _door_rest := Transform3D.IDENTITY
var _door_body: AnimatableBody3D
var _amount := 0.0
var _socket: DrillSocket
var _interact: Interactable
## `BagHold` ([SafeBagHold]): where the drilled stacks' money bags wait.
var _hold: StorageVolume


func _ready() -> void:
	add_to_group(GROUP)
	_door = get_node_or_null(door_path) as Node3D
	if _door != null:
		_door_rest = _door.transform
		_build_door_body()
	_socket = get_node_or_null(^"DrillSocket") as DrillSocket
	if _socket != null:
		_socket.job_seconds = maxf(1.0, drill_seconds)
	_interact = get_node_or_null(^"Interactable") as Interactable
	if _interact != null:
		_interact.display_name = display_name
		_interact.prompt_provider = _prompt
		_interact.info_provider = func(_p: Node) -> bool: return true  # E only explains; the drill opens it
		_interact.punch_on_interact = false
		if not _interact.interacted.is_connected(_on_interacted):
			_interact.interacted.connect(_on_interacted)
	_hold = get_node_or_null(^"BagHold") as StorageVolume
	if _hold != null:
		_hold.open_check = func() -> bool: return is_open
	set_physics_process(false)
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		_rpc_state_please.rpc_id(1)


## The [BankSafe] whose `BagHold` box holds [param point] (a heist stack's
## spot), or null.
static func holding(point: Vector3, tree: SceneTree) -> BankSafe:
	if tree == null:
		return null
	for node: Node in tree.get_nodes_in_group(GROUP):
		var safe := node as BankSafe
		if safe != null and safe.holds_point(point):
			return safe
	return null


## [param point] lies inside this safe's bag hold (a stack on its floor).
func holds_point(point: Vector3) -> bool:
	if _hold == null or not _hold.is_inside_tree():
		return false
	var local := _hold.to_local(point)
	var h := _hold.size * 0.5 + Vector3(0.03, 0.1, 0.03)
	return absf(local.x) <= h.x and absf(local.y) <= h.y and absf(local.z) <= h.z


func bag_hold() -> StorageVolume:
	return _hold


## Server: pin a freshly spawned money bag inside on the hold's floor (a
## second one goes on top of the first). False when there is no hold or it
## is full; the caller sets the bag down outside.
func server_stow_bag(bag: ItemPickup) -> bool:
	if _hold == null or bag == null or not NetUtil.is_server(self):
		return false
	var box := (_hold as SafeBagHold).stored_box(bag) if _hold is SafeBagHold else bag.full_box().size
	# The first free slot of the hold's stacking grid (one taken out leaves a gap).
	for index in 16:
		var cell := _hold.stack_cell(index, box)
		if not cell.is_finite():
			return false
		var at := _hold.to_global(cell + Vector3.UP * box.y * 0.5)
		var free := true
		for body: Variant in _hold.stored_bodies():
			if body != bag and (body as Node3D).global_position.distance_to(at) < 0.05:
				free = false
		if free:
			return _hold.stow_stacked(bag, index, box)
	return false


## World point on the floor in front of the door (a bag that found the hold
## full is set down here).
func front_spot() -> Vector3:
	return global_transform * Vector3(0.0, 0.05, 0.8)


## Shut door collider riding on the door mesh, on World so it stops the ray.
func _build_door_body() -> void:
	var mesh := _door as MeshInstance3D
	_door_body = AnimatableBody3D.new()
	_door_body.name = "DoorBody"
	_door_body.sync_to_physics = false
	_door_body.collision_layer = 1
	_door_body.collision_mask = 0
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	if mesh != null and mesh.mesh != null:
		var aabb := mesh.mesh.get_aabb()
		box.size = aabb.size + Vector3(0.04, 0.0, 0.0)
		col.position = aabb.get_center()
	else:
		box.size = Vector3(0.15, 0.94, 0.7)
	col.shape = box
	_door_body.add_child(col)
	_door.add_child(_door_body)


func _prompt(player: Node) -> String:
	if is_open:
		return "%s  ·  open" % display_name
	if _socket != null and _socket.occupied:
		return "%s  ·  drilling…" % display_name
	if not _heist_allows():
		return HEIST_LOCKED_MESSAGE
	# A drill in hand: the HUD's drill card says what to do.
	if holds_drill(player):
		return display_name
	return "%s  ·  Needs a drill" % display_name


## E only explains. With a drill in hand it never says "Needs a drill."
func _on_interacted(player: Node) -> void:
	if is_open or not NetUtil.is_server(self):
		return
	var who := player as Player
	if who == null:
		return
	var message := "Needs a drill."
	if not _heist_allows():
		message = HEIST_LOCKED_MESSAGE
	elif holds_drill(who):
		return
	if who.is_local or who.peer_id == NetUtil.SERVER_ID:
		UIManager.toast(message, UIManager.ToastKind.WARN)
	elif who.has_method("_notify"):
		who._notify.rpc_id(who.peer_id, message, UIManager.ToastKind.WARN)


## [param player] has a drill in the selected quick slot.
static func holds_drill(player: Node) -> bool:
	var who := player as Player
	if who == null or who.inventory == null:
		return false
	var item := who.inventory.selected_item()
	return item != null and item.is_drill_tool()


func _heist_allows() -> bool:
	return HeistSite.lock_allowed(HeistSite.site_of(self))


## [DrillSocket] host hooks.
func can_accept_drill(_player: Node) -> bool:
	return not is_open and _heist_allows()


## [DrillController]: why a drill aimed at the plate won't go on ("" = none).
func drill_refusal(_player: Node) -> String:
	if not is_open and not _heist_allows():
		return HEIST_LOCKED_MESSAGE
	return ""


## Every peer, as a drill goes on the plate ([method DrillSocket._begin]).
## Host: the drill is the breach; a `police_on_breach` heist's alarm goes off
## ([method Heists.server_safe_breached]).
func on_drill_started() -> void:
	if NetUtil.is_server(self) and Heists != null:
		Heists.server_safe_breached(self)


func on_drill_finished() -> void:
	if not NetUtil.is_server(self) or is_open:
		return
	if multiplayer.multiplayer_peer == null:
		_set_open(true)
	else:
		_set_open.rpc(true)
	# The cash inside is waiting in the hold as money bags, not dropped loose.
	if Heists != null:
		Heists.server_safe_opened(self)


## Host-only. Back to the authored state: shut and locked. A drill left on
## the plate with jobs to go stays there to be pocketed, like on a door; one
## still drilling keeps the safe as it is.
func restore_closed() -> void:
	if not NetUtil.is_server(self):
		return
	if _socket != null and _socket.is_drilling():
		return
	if multiplayer.multiplayer_peer == null:
		_set_open(false)
	else:
		_set_open.rpc(false)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_state_please() -> void:
	if not multiplayer.is_server():
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer != 0:
		_set_open.rpc_id(peer, is_open)


@rpc("authority", "call_local", "reliable")
func _set_open(open: bool) -> void:
	is_open = open
	if _interact != null:
		_interact.enabled = not open
		_interact.collision_layer = 0 if open else 8
		_interact.refresh_visuals()
	if _socket != null:
		_socket.collision_layer = 0 if open else 8
	if _hold != null:
		# Its tick sees the door change: stored bags become reachable (or not).
		_hold.wake()
	if open:
		Sfx.play_at(&"ui_click", self, -4.0)
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	if _door == null:
		set_physics_process(false)
		return
	var target := 1.0 if is_open else 0.0
	_amount = move_toward(_amount, target, delta / maxf(open_seconds, 0.05))
	var eased := _amount * _amount * (3.0 - 2.0 * _amount)
	# The free edge of the panel runs along its local -Z; +yaw swings it out of the front.
	_door.transform = _door_rest.rotated_local(Vector3.UP, deg_to_rad(open_degrees) * eased)
	if is_equal_approx(_amount, target):
		set_physics_process(false)
