class_name ItemPickup
extends RigidBody3D

## A stack of items lying in the world. Placeable furniture kits drop as a
## packaged box with the item's icon; everything else shows its item mesh.
## E stores it in the pockets ([method server_pocket]); LMB holds it in the
## hands as a physics prop ([CarryController]). Hands-only items (money
## printers, money bags) and unpaid shop goods never pocket: E (or LMB) holds
## them, even with a weapon drawn ([method grabs_with_e]). E on a pot that
## sits on a burner works its lid instead.
##
## Physics is an invisible ball with locked rotation; the model sits upright
## on top of it (bottom at the ball's bottom) and turns slowly on Y, like a
## San Andreas pickup. Every peer spins its own copy, nothing replicates.
## Hands-only items ([member ItemData.carry_only]: printers, racks) are a
## real tumbling box. Cookware uses the same ball as food so a held pan
## does not tumble, plus a [Cookware] bowl for the interior.

const GROUP := &"pickup"
## Every stack tagged [member unpaid], wherever it is ([Stores] theft checks).
const UNPAID_GROUP := &"unpaid_goods"
## Seconds a loose stack lies around before it despawns. Hands-only goods
## ([member ItemData.carry_only]: money printers, money bags) never do: a
## printer set down by a rack instead of mounted on it was gone 15 minutes
## later, wherever the crew was. Nor does a stack left in a place the crew
## owns ([method ApartmentZone.owned_home_at]): kit set on the crib's shelf
## edge, by the bed or on the floor was gone 15 minutes later while the crew
## was out (only props caught by a [StorageVolume] were kept).
const LIFETIME := 900.0
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## World + player + placed props + other loose items + storage interiors.
## Layer 7 (64) is LooseItem, layer 10 (512) is Storage.
const BODY_LAYER := 64
const BODY_MASK := 1 | 2 | 16 | 64 | 512
## Hands-only boxes (printers, money bags) leave the Player layer out: a
## player's body is solid to them, they are not to it ([method rest_mask]).
const BULKY_MASK := 1 | 16 | 64 | 512
const SPIN_SPEED := 1.5
## Loot spins only within this of the camera, checked every few frames.
const SPIN_RANGE := 45.0
const SPIN_CHECK_SECONDS := 0.25
## Pocketed: how long the model takes to fly into the collector.
const FLY_SECONDS := 0.32
const BALL_MIN := 0.06
const BALL_MAX := 0.28
## Shop shelf stacks ([method CarryController.request_stack]): most grabs one
## stack holds, how tall the pile may get (metres, so tall goods cap lower),
## and the gap between copies as a share of one unit's height.
const STACK_MAX := 10
const STACK_HEIGHT := 1.0
const STACK_GAP := 1.02
## Drinks ([member ItemData.drink]) lie side by side in a row across the view
## instead of piling up: at most this many grabs, this gap between cans as a
## share of one unit's width.
const ROW_MAX := 5
const ROW_GAP := 1.06
## A furniture-stored model keeps its broad side to the front while that
## costs it less than this much of its size ([method fit_stored_visual]).
const FIT_FACE_KEEP := 0.85
## Each copy turns a little off the one below (radians), so the pile reads
## as separate units. Same on every peer.
const STACK_YAW: Array[float] = [0.0, 0.07, -0.05, 0.04, -0.08, 0.06, -0.03, 0.05, -0.06, 0.02]

var item_id: StringName = &""
var count: int = 1
## Taken off a shop shelf: units per grab, drawn as one copy of the model per
## grab, piled up ([method stack_copies]). 0 for any other pickup. Every peer
## (spawn payload `stack_per`).
var stack_per := 0
## Taken free off a shelf of a shop the crew owns: it may still grow or
## shrink there ([method is_shelf_stack]). Every peer (spawn payload).
var stack_free := false

## Replicated. Clients interpolate these instead of running physics.
var net_position: Vector3 = Vector3.ZERO
var net_rotation: Vector3 = Vector3.ZERO
var net_carried_by: int = 0

var _visual: Node3D
## The copies piled on the model, one per grab past the first.
var _stack_root: Node3D
var _interact: Interactable
var _shape: CollisionShape3D
var _age: float = 0.0
var _sleep_on_tick := false
var _collected: bool = false
var _stored: bool = false
var _box_size: Vector3 = Vector3(0.16, 0.16, 0.16)
var _radius: float = 0.08
var _spin_angle: float = randf() * TAU
var _spin_check: float = randf() * SPIN_CHECK_SECONDS
var _spin_far := false
## [method stacks_in_row]'s cached answer and the item id it is for.
var _row_id: StringName = &"__none__"
var _row_drink := false
## Hands-only item: box collider, free rotation, no spin.
var _bulky := false
## The model is hidden on the carrier's own screen ([method set_hand_hidden]).
var _hand_hidden := false
## Pans and pots: the bowl, sizzle and steam ([Cookware]).
var cookware: Cookware
## Server: seconds of heat toward this food's next stage ([method add_cook_time]).
var cook_time := 0.0
## How browned the model is drawn (every peer; see [KitchenCatalog.shade_color]).
var _shade := 0.0
## A pan or pot the player is holding out of their quick slot. The unit
## still counts in the bag; this body only shows it. Never saved or picked up.
var hand_proxy := false
## Shop (business id) this stack was taken from without paying, or "".
## Server-owned; clients get it for the prompt only.
var unpaid := ""
## Server: peer of the last player who held this stack while it was unpaid.
## Set down, thrown or stowed (a trunk, a cabinet) outside the shop, it still
## counts as theirs ([method Stores.left_goods]). 0 = nobody yet.
var unpaid_by := 0
## An armor piece's remaining durability, 0-1 ([method Inventory.wear_of]).
## Server-owned; rides into the bag ([method slot_extra]) and through saves.
## Clients get it too (a storage window's wear bar, [StorageSheet]): set on
## the server after the spawn it goes out at once, before it with the pose
## ([method send_pose_to]).
var wear := 1.0:
	set(value):
		if is_equal_approx(value, wear):
			return
		wear = value
		if is_inside_tree() and multiplayer.multiplayer_peer != null and multiplayer.is_server():
			rpc_after_spawn(&"_rpc_wear", [wear])
## Server-owned: per-unit fields of this one item ([constant Inventory.INSTANCE_KEYS]:
## water can level, drill jobs). Rides into the bag ([method slot_extra]),
## storage and saves; empty = fresh. Clients get a copy like [member wear]
## (a storage window's drill reads its uses left): assign a new dictionary,
## an in-place change is not sent.
var instance_state := {}:
	set(value):
		if value == instance_state:
			return
		instance_state = value
		if is_inside_tree() and multiplayer.multiplayer_peer != null and multiplayer.is_server():
			rpc_after_spawn(&"_rpc_instance_state", [instance_state])
## Server: process frame this pickup entered the tree (see [method rpc_after_spawn]).
var _born_frame := -10
## Server, spawned pickups: peers whose copy asked for its pose, so they have
## the spawn. Streamed poses go to these only ([method send_net_pose]).
var _pose_peers: PackedInt32Array = PackedInt32Array()


func _ready() -> void:
	add_to_group(GROUP)
	add_to_group(CarryController.GROUP)
	collision_layer = BODY_LAYER
	collision_mask = BODY_MASK
	PhysicsUtil.configure_loose_body(self)
	contact_monitor = false
	lock_rotation = true
	mass = 0.6
	physics_material_override = _loot_material()
	PhysicsUtil.configure_pose_sync(self)
	if not NetUtil.is_server(self):
		freeze = true
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	else:
		_born_frame = Engine.get_process_frames()
	_build_visual()
	collision_mask = rest_mask()
	_build_shape()
	_build_interact()
	if has_meta(&"fly_from"):
		_fly_in.call_deferred(get_meta(&"fly_from"))
	lock_rotation = not _bulky
	# A quick-slot pan spawned straight into a player's hands: the payload
	# carries what _rpc_proxy / rpc_set_carried would have (they would reach
	# clients before the spawn). The server's own hand-off sets the carry.
	if has_meta(&"spawn_proxy"):
		_apply_proxy(true)
		var carrier := int(get_meta(&"spawn_proxy"))
		if not NetUtil.is_server(self) and carrier > 0:
			apply_carried(true, carrier)
	PhysicsUtil.flush_pose(self, true)
	call_deferred("_request_pose")
	set_physics_process(true)


func _request_pose() -> void:
	# Tree first: a copy despawned in its spawn frame has no multiplayer.
	if not is_inside_tree() or NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	var world := WorldRuntime.current
	if world != null and get_parent() == world.props_root:
		# Through the world: the server may have freed this one already.
		world.rpc_id(NetUtil.SERVER_ID, &"_rpc_pose_please", name)
		return
	rpc_id(NetUtil.SERVER_ID, &"rpc_request_pose")


@rpc("any_peer", "call_remote", "reliable")
func rpc_request_pose() -> void:
	if not NetUtil.is_server(self):
		return
	send_pose_to(multiplayer.get_remote_sender_id())


## Server: the live pose (and hand-proxy state) to one peer that asked.
func send_pose_to(peer: int) -> void:
	if peer == 0:
		return
	if not _pose_peers.has(peer):
		_pose_peers.append(peer)
	rpc_id(peer, &"rpc_pose_snapshot", global_position, rotation, net_carried_by)
	# The spawn payload is the stack as it was spawned; it may have grown or
	# been paid for since.
	if stack_per > 0:
		rpc_id(peer, &"_rpc_count", count)
	if unpaid != "":
		rpc_id(peer, &"_rpc_unpaid", unpaid)
	if wear < 1.0:
		rpc_id(peer, &"_rpc_wear", wear)
	if not instance_state.is_empty():
		rpc_id(peer, &"_rpc_instance_state", instance_state)
	if has_meta(&"spawn_proxy"):
		# A late joiner got the spawn payload as it was then; it may have
		# been thrown or set down since.
		rpc_id(peer, &"_rpc_proxy", hand_proxy)
		rpc_id(peer, &"rpc_set_carried", net_carried_by != 0, net_carried_by)
	elif net_carried_by != 0 and CarryController.rides_hand(self):
		# A bag in someone's hand: the late joiner's copy must lose its
		# collision and ride that carrier too.
		rpc_id(peer, &"rpc_set_carried", true, net_carried_by)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if not NetUtil.is_server(self) or freeze:
		return
	PhysicsUtil.flush_pose(self, not state.sleeping)
	PhysicsUtil.update_ccd(self, state.linear_velocity.length())


func configure(id: StringName, amount: int) -> void:
	item_id = id
	count = maxi(1, amount)
	if is_inside_tree():
		_build_visual()
		_build_shape()
		_build_interact()
		lock_rotation = not _bulky


func carry_display_name() -> String:
	var item := ItemDB.get_item(item_id)
	if item == null:
		return "Item"
	if is_money_bag():
		# Heist loot encodes its dollar value in `count`.
		return "%s  %s" % [item.display_name, GameState.format_money(count)]
	if count > 1:
		return "%s x%d" % [item.display_name, count]
	return item.display_name


## Heist loot: never despawns on its own and only banks at the Kastel dropoff.
func is_money_bag() -> bool:
	return item_id == &"money_bag"


## Dollar value carried by a money bag (0 for anything else).
func money_value() -> int:
	return count if is_money_bag() else 0


## What this pickup's body is moved by while it lies loose. A hands-only box
## (a printer, a money bag: 14-29 kg, up to 1.6 m long) is not moved by
## players' bodies: they stand and land on it as on a floor and walk against
## it as against a crate, and it stays where it lies. A player's capsule is
## kinematic, so one landing on such a box hammered it into the floor with
## the whole fall speed: the box tipped or shot out from under the feet, and
## the player standing on it took its speed ("jump on a loose printer, fly
## into the sky"; [constant Player.PLATFORM_FLOOR_LAYERS] is the other half).
## It also makes the host's body the same as a client's: a client's copy of a
## loose prop is frozen and never moved by its own body.
func rest_mask() -> int:
	return BULKY_MASK if _bulky else BODY_MASK


func restore_collision() -> void:
	# Still pinned in a container (a grab the server turned down): it stays on
	# the Storage layer the volume put it on.
	var hold: Variant = get_meta(&"cargo_hold") if has_meta(&"cargo_hold") else null
	if is_instance_valid(hold) and hold is StorageVolume:
		collision_layer = (hold as StorageVolume).stored_layer(self)
	else:
		collision_layer = StorageVolume.LAYER if is_instance_valid(hold) else BODY_LAYER
	collision_mask = rest_mask()


## Sitting in a [StorageVolume]: stop spinning and never despawn. The volume
## owns freeze and collision while it holds us.
func set_cargo_stored(on: bool) -> void:
	_stored = on
	if on:
		_age = 0.0
		_square_kit_box()
	elif _visual != null and _visual.transform != Transform3D.IDENTITY and not hand_proxy:
		# Fitted to a furniture socket ([method fit_stored_visual]): full size
		# again, back over the body (loose spinning sets only its turn).
		_visual.transform = Transform3D.IDENTITY


## A hands-only box's full-size shape box (origin in the middle).
func full_box() -> AABB:
	return AABB(-_box_size * 0.5, _box_size)


## Every peer, a hands-only box on a van socket ([VehicleCargo]): drawn and
## boxed at [param factor] of its size (1 = full size again, taken out).
func set_stored_scale(factor: float) -> void:
	if not _bulky or _visual == null or _shape == null or not (_shape.shape is BoxShape3D):
		return
	if is_equal_approx(_visual.scale.x, factor):
		return
	_visual.scale = Vector3.ONE * factor
	(_shape.shape as BoxShape3D).size = _box_size * factor
	_radius = _box_size.y * 0.5 * factor
	var reach := _interact.get_node_or_null(^"Shape") as CollisionShape3D if _interact != null else null
	if reach != null and reach.shape is SphereShape3D:
		(reach.shape as SphereShape3D).radius = maxf(_box_size.length() * 0.45 * factor, 0.32)
	# CarryController caches the shape box.
	remove_meta(&"_hold_box")


## Stored in furniture ([method StorageVolume._fit_visual]): the model turns
## square to the piece and shrinks until it fits [param cell] (width, depth)
## and [param room]'s height, its bottom on the shelf and its sides inside
## [param room]. Its broad side faces out of the piece ([param front_on_z]:
## the opening is a +Z / -Z face) unless the other way round lets it stay
## more than [constant FIT_FACE_KEEP] bigger. [param at] is this body in the
## volume's space. Drawn only: the body and its shape stay.
func fit_stored_visual(at: Transform3D, room: AABB, cell: Vector2, front_on_z: bool = true) -> void:
	if _visual == null or _bulky or hand_proxy:
		return
	var box := _drawn_box()
	if not box.has_volume():
		return
	var sizes: Array[float] = []
	for turn: float in [0.0, PI * 0.5]:
		var foot := Vector2(box.size.x, box.size.z) if turn == 0.0 else Vector2(box.size.z, box.size.x)
		sizes.append(minf(1.0, minf(minf(cell.x / foot.x, cell.y / foot.y), room.size.y / box.size.y)))
	# The turn that shows the broad side through the opening.
	var broad := 0 if (box.size.x >= box.size.z) == front_on_z else 1
	var pick := broad if sizes[broad] >= sizes[1 - broad] * FIT_FACE_KEEP else 1 - broad
	var yaw := PI * 0.5 * pick
	var fit := sizes[pick]
	var turned := Basis(Vector3.UP, yaw)
	var scaled := turned.scaled(Vector3.ONE * fit)
	# Bottom on the floor under the ball, middle over the body, then pushed in
	# off the walls.
	var floor_y := at.origin.y - drop_extent_y()
	var mid := scaled * box.get_center()
	var low := (Transform3D(scaled, Vector3.ZERO) * box).position.y
	var place := Vector3(at.origin.x - mid.x, floor_y - low, at.origin.z - mid.z)
	var drawn := Transform3D(scaled, place) * box
	place.x += maxf(room.position.x - drawn.position.x, 0.0) - maxf(drawn.end.x - room.end.x, 0.0)
	place.z += maxf(room.position.z - drawn.position.z, 0.0) - maxf(drawn.end.z - room.end.z, 0.0)
	_visual.transform = at.affine_inverse() * Transform3D(scaled, place)


## The model's box in [member _visual]'s own space, from its meshes.
func _drawn_box() -> AABB:
	var out := AABB()
	var found := false
	var from := _visual.global_transform.affine_inverse()
	for node: Node in _visual.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.visible:
			continue
		var part := from * mi.global_transform * mi.mesh.get_aabb()
		out = part if not found else out.merge(part)
		found = true
	return out


## A kit box stops square to the shelf it sits in, not at whatever angle its
## spin had reached: [constant Placeholder.KIT_BOX] fits one storage socket
## face on; turned, its corners poked into the next socket's box.
func _square_kit_box() -> void:
	var item := ItemDB.get_item(item_id)
	var hold: Variant = get_meta(&"cargo_hold") if has_meta(&"cargo_hold") else null
	if _visual == null or _bulky or item == null or not item.drops_as_box() or not (hold is Node3D):
		return
	var out := (hold as Node3D).global_basis.z
	out.y = 0.0
	if out.length() < 0.01:
		return
	_visual.global_basis = Basis(Vector3.UP, atan2(out.x, out.z))


## Server, a stack restored from a save (at rest): asleep from its first
## tick, like map props. Setting [member RigidBody3D.sleeping] right away
## does not hold: the spawn pose reaches the physics server after it and
## wakes the body. Awake in a flat that sleeps (its floors out of the
## physics space), it fell through to the storey below.
func start_asleep() -> void:
	_sleep_on_tick = true


func is_bulky() -> bool:
	return _bulky


## Origin to the bottom of the model (the ball's radius, or half the box).
func drop_extent_y() -> float:
	return _radius


## Server: pin this pickup (frozen) resting on a surface at [param floor_at].
func rest_on(floor_at: Vector3) -> void:
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	global_position = floor_at + Vector3.UP * (drop_extent_y() + 0.01)
	reset_physics_interpolation()
	PhysicsUtil.flush_pose(self, true, true)


func apply_carried(carried: bool, peer_id: int = 0) -> void:
	net_carried_by = peer_id if carried else 0
	CarryController.note_carrier(self, net_carried_by)
	if carried:
		set_meta(&"carrier_peer", peer_id)
		if peer_id > 0:
			# Who threw it last ([GarbageGrinder] refusal toasts).
			set_meta(&"last_carrier", peer_id)
			set_meta(CarryController.LAST_HANDS_META, peer_id)
		if unpaid != "" and peer_id != 0:
			unpaid_by = peer_id
	elif has_meta(&"carrier_peer"):
		remove_meta(&"carrier_peer")
	PhysicsUtil.apply_hold_state(self, carried)
	if carried and CarryController.rides_hand(self):
		# A money bag in the hand is no physics prop: frozen, no collision,
		# pinned to its carrier every tick ([method _physics_process]).
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		freeze = true
		collision_layer = 0
		collision_mask = 0
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		CarryController.pin_to_hand(self, peer_id)
		reset_physics_interpolation()
	elif not carried:
		set_hand_hidden(false)
	if not carried and not NetUtil.is_server(self):
		# This peer's bodies stay clear of the copy too (the server does it for
		# the real body, [method CarryController._end_hold]).
		CarryController.except_released(self, int(get_meta(CarryController.LAST_HANDS_META, 0)))
	PhysicsUtil.flush_pose(self, true, true)
	if _interact != null:
		_interact.collision_layer = 0 if carried or hand_proxy else 8


## The carrier's own screen, a bag in the hand ([method CarryController.rides_hand]):
## the model is hidden while a copy shows on the first-person socket.
func set_hand_hidden(on: bool) -> void:
	if on == _hand_hidden:
		return
	_hand_hidden = on
	if _visual != null:
		_visual.visible = not on


## Server: the carrier of a bag in the hand is gone (left the game): it is a
## loose body again where they stood.
func _orphan_from_hand() -> void:
	if has_meta(&"carrier_peer"):
		remove_meta(&"carrier_peer")
	apply_carried(false)
	linear_velocity = Vector3.ZERO
	if multiplayer.multiplayer_peer != null:
		rpc_after_spawn(&"rpc_set_carried", [false, 0])


## The one-off answer to a pose request (a late joiner, a fresh copy). It used
## to ride the unreliable stream: a body at rest sends nothing more, so one
## lost packet left that peer's copy at its spawn pose for good.
@rpc("authority", "call_remote", "reliable")
func rpc_pose_snapshot(pos: Vector3, rot: Vector3, carried_by: int) -> void:
	rpc_net_pose(pos, rot, carried_by)


@rpc("authority", "call_remote", "unreliable_ordered")
func rpc_net_pose(pos: Vector3, rot: Vector3, carried_by: int) -> void:
	if NetUtil.is_server(self):
		return
	if not PhysicsUtil.accept_pose(self, carried_by):
		return
	net_position = pos
	net_rotation = rot
	net_carried_by = carried_by
	CarryController.note_carrier(self, carried_by)


@rpc("authority", "call_remote", "reliable")
func rpc_set_carried(carried: bool, peer_id: int = 0) -> void:
	apply_carried(carried, peer_id)


## Server ([method PhysicsUtil.flush_pose]): a pickup the spawner made streams
## its pose only to peers that have it. A client that just joined gets every
## existing spawn queued for the next network poll, and poses broadcast before
## that ("Node not found" .../Props/pk_N on every join). Each copy asks for
## its pose once it exists ([method rpc_request_pose]), which signs it up.
func send_net_pose(pos: Vector3, rot: Vector3, carried: int) -> void:
	if not has_meta(&"net_spawned"):
		rpc(&"rpc_net_pose", pos, rot, carried)
		return
	if _pose_peers.is_empty():
		return
	var connected := multiplayer.get_peers()
	var i := 0
	while i < _pose_peers.size():
		var peer := _pose_peers[i]
		if not connected.has(peer):
			_pose_peers.remove_at(i)
			continue
		rpc_id(peer, &"rpc_net_pose", pos, rot, carried)
		i += 1


## Server: [method Node.rpc] to every peer, held back while this pickup's own
## spawn has not gone out yet. The spawner sends spawns on the next network
## poll, so an RPC right after [method WorldRuntime.spawn_pickup] (handed to a
## player, tagged unpaid) reached clients first: "Node not found" plus an
## invalid packet on every client for each one.
func rpc_after_spawn(method: StringName, args: Array = []) -> void:
	if Engine.get_process_frames() - _born_frame > 1:
		callv(&"rpc", [method] + args)
		return
	# process_frame fires right after the poll that sends the spawn.
	await get_tree().process_frame
	if is_inside_tree() and multiplayer.multiplayer_peer != null:
		callv(&"rpc", [method] + args)


func _loot_material() -> PhysicsMaterial:
	var mat := PhysicsMaterial.new()
	mat.bounce = 0.18
	mat.friction = 0.72
	return mat


func _build_visual() -> void:
	if _visual != null:
		_drop_visual_materials()
		_visual.queue_free()
		_visual = null
	_stack_root = null
	var item := ItemDB.get_item(item_id)
	if item == null:
		return
	# Cookware uses the same ball + lock_rotation as food so a held pan does
	# not tumble. Hands-only machines stay a real box.
	_bulky = item.is_carry_only()
	_box_size = Placeholder.drop_box_size(item)
	mass = clampf(_box_size.x * _box_size.y * _box_size.z * 18.0, 0.2, 12.0)
	var model := Placeholder.drop_visual_for(item)
	if model == null:
		return
	var bounds := _model_bounds(model)
	_box_size = bounds.size.max(Vector3.ONE * 0.06)
	_visual = Node3D.new()
	_visual.name = "Visual"
	# Spun, flown and gulped in rendered frames: drawn as set, riding the
	# body's interpolated pose (see PhysicsUtil).
	_visual.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_visual.add_child(model)
	add_child(_visual)
	_strip_nested_collision(_visual)
	_shade = maxf(_shade, item.cook_shade)
	_apply_shade()
	if _bulky:
		# A real box: the model's centre is the body's centre.
		_radius = _box_size.y * 0.5
		mass = clampf(_box_size.x * _box_size.y * _box_size.z * 70.0, 2.5, 30.0)
		model.position -= bounds.get_center()
		_build_cookware(model)
		return
	_radius = clampf(0.5 * minf(bounds.size.y, maxf(bounds.size.x, bounds.size.z)), BALL_MIN, BALL_MAX)
	# Pivot spins on Y through the ball's center; the model hangs off it.
	_seat_model(model, bounds)
	_build_cookware(model)
	_sync_stack()


## Model's box in its parent's space, from its meshes. Falls back to the
## item's drop box when there are none.
func _model_bounds(model: Node3D) -> AABB:
	var meshes: Array[Node] = model.find_children("*", "MeshInstance3D", true, false)
	meshes.append(model)
	var out := AABB()
	var found := false
	for node: Node in meshes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var at: Node = mi
		while at != null and at != model.get_parent():
			if at is Node3D:
				xf = (at as Node3D).transform * xf
			at = at.get_parent()
		var box := xf * mi.mesh.get_aabb()
		out = box if not found else out.merge(box)
		found = true
	if not found or out.size.length_squared() < 0.000001:
		return AABB(-_box_size * 0.5, _box_size)
	return out


## GLB / prop scenes can bring their own world colliders. Those must not
## steal the mount ray while this pickup is in the hands.
func _strip_nested_collision(root: Node) -> void:
	for node: Node in root.find_children("*", "CollisionObject3D", true, false):
		var body := node as CollisionObject3D
		body.collision_layer = 0
		body.collision_mask = 0


## Centers [param model] on Y and drops its bottom to the ball's bottom.
func _seat_model(model: Node3D, bounds: AABB) -> void:
	var center := bounds.get_center()
	model.position -= Vector3(center.x, bounds.position.y + _radius, center.z)


func _build_shape() -> void:
	_shape = get_node_or_null(^"Shape") as CollisionShape3D
	if _shape == null:
		_shape = CollisionShape3D.new()
		_shape.name = "Shape"
		add_child(_shape)
	if _bulky:
		var box := BoxShape3D.new()
		box.size = _box_size
		_shape.shape = box
		return
	var ball := SphereShape3D.new()
	ball.radius = _radius
	_shape.shape = ball


func _build_interact() -> void:
	if _interact == null:
		_interact = Interactable.new()
		_interact.name = "Interact"
		add_child(_interact)
		var area_shape := CollisionShape3D.new()
		area_shape.name = "Shape"
		_interact.add_child(area_shape)
		if not _interact.interacted.is_connected(_on_interacted):
			_interact.interacted.connect(_on_interacted)
	var reach := _interact.get_node_or_null(^"Shape") as CollisionShape3D
	if reach != null:
		var sphere := SphereShape3D.new()
		sphere.radius = maxf(_box_size.length() * 0.45, 0.32)
		reach.shape = sphere
		reach.position = Vector3.ZERO if _bulky else Vector3.UP * (_box_size.y * 0.5 - _radius)
	var item := ItemDB.get_item(item_id)
	_interact.display_name = item.display_name if item != null else "Item"
	_interact.verb = "Pocket"
	_interact.enabled = true
	_interact.collision_layer = 0 if hand_proxy else 8
	_interact.max_distance = 2.8
	_interact.visual_root_path = ^"../Visual"
	_interact.prompt_provider = get_prompt
	refresh_keys()


## E pockets paid pocket items (or works a pot's lid on a burner). Hands-only
## and unpaid things come up in the hands with E (or LMB), with a hollow
## focus diamond ([method grabs_with_e]).
func refresh_keys() -> void:
	if _interact == null:
		return
	_interact.prompt_key = "E"
	_interact.marker_hollow = not can_pocket()
	_interact.sound_on_interact = &"ui_click" if _lid_on_burner() else &""
	_interact.punch_on_interact = _lid_on_burner()


## True when E would put this stack in the pockets.
func can_pocket() -> bool:
	if hand_proxy or unpaid != "" or is_money_bag():
		return false
	var item := ItemDB.get_item(item_id)
	return item != null and item.is_pocketable()


## True when E holds this in the hands instead of pocketing it (hands-only
## and unpaid things), whatever the quick slot has in hand
## ([method CarryController.try_grab_with_e]).
func grabs_with_e() -> bool:
	return not hand_proxy and not can_pocket() and not _lid_on_burner()


## A pot sitting on a stove burner: E opens and shuts its lid.
func _lid_on_burner() -> bool:
	return cookware != null and cookware.has_lid() and has_meta(&"burner")


func get_prompt(player: Node) -> String:
	var label := carry_display_name()
	var hold := CarryController.grab_prompt(player as Player, self, label)
	# A drawn weapon keeps LMB, so the "[LMB] Hold" half only shows unarmed.
	var lmb := CarryController.lmb_grabs(player as Player)
	if _lid_on_burner():
		var lid := "Close lid" if cookware.is_lid_open() else "Open lid"
		return "%s  [use_item] %s" % [lid, hold] if lmb else lid
	if unpaid != "":
		# The price only: the pay spot and "Pay at the counter" are [PayGuide]'s.
		return "%s  ·  %s" % [hold, GameState.format_money(StoreCatalog.unit_price(item_id) * count)]
	if can_pocket():
		return "Pocket %s  [use_item] Hold" % label if lmb else "Pocket %s" % label
	return hold


## Server: tag (or clear) this stack as taken from [param shop] without paying.
func set_unpaid(shop: String) -> void:
	_apply_unpaid(shop)
	if shop != "" and net_carried_by != 0:
		unpaid_by = net_carried_by
	if NetUtil.is_server(self) and multiplayer.multiplayer_peer != null and is_inside_tree():
		rpc_after_spawn(&"_rpc_unpaid", [shop])


@rpc("authority", "call_remote", "reliable")
func _rpc_unpaid(shop: String) -> void:
	_apply_unpaid(shop)


@rpc("authority", "call_remote", "reliable")
func _rpc_wear(value: float) -> void:
	wear = value


@rpc("authority", "call_remote", "reliable")
func _rpc_instance_state(value: Dictionary) -> void:
	instance_state = Inventory.instance_extra(value)


func _apply_unpaid(shop: String) -> void:
	unpaid = shop
	if shop == "":
		unpaid_by = 0
		if is_in_group(UNPAID_GROUP):
			remove_from_group(UNPAID_GROUP)
	elif not is_in_group(UNPAID_GROUP):
		add_to_group(UNPAID_GROUP)
	refresh_keys()


## Extra slot fields this stack brings into an inventory (unpaid tag, pot
## contents, armor wear, [member instance_state]).
func slot_extra() -> Dictionary:
	var extra := {}
	if unpaid != "":
		extra["unpaid"] = unpaid
	if is_cookware():
		extra["contents"] = to_save_contents()
	extra.merge(Inventory.wear_extra(wear))
	extra.merge(instance_state)
	return extra


## Server: take on the per-unit fields of a bag slot it was dropped from (the
## reverse of [method slot_extra]).
func adopt_slot_extra(extra: Dictionary) -> void:
	set_unpaid(String(extra.get("unpaid", "")))
	if extra.has("contents"):
		restore_contents(extra["contents"])
	wear = Inventory.wear_of(extra)
	instance_state = Inventory.instance_extra(extra)


func _process(delta: float) -> void:
	if _visual == null or _stored or _bulky:
		return
	var row := _stack_root != null and stacks_in_row()
	if net_carried_by != 0:
		if row:
			# A row of drinks in the hands lies across the view, centred on
			# the hold point.
			_visual.global_basis = Basis(Vector3.UP, _carrier_yaw())
			_visual.position = basis.inverse() * (_visual.global_basis.x * -_row_half())
			return
		# A pile in the hands rides centred on the hold point, so its top
		# stays in view.
		_visual.transform = Transform3D(Basis.IDENTITY, Vector3.DOWN * _stack_lift())
		return
	# Past SPIN_RANGE of the camera nobody sees it turn: no transform write
	# (and its propagation) every frame for loot lying across the map.
	_spin_check -= delta
	if _spin_check <= 0.0:
		_spin_check = SPIN_CHECK_SECONDS
		var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
		_spin_far = cam != null and cam.global_position.distance_squared_to(global_position) > SPIN_RANGE * SPIN_RANGE
	if _spin_far:
		return
	if _stack_root != null:
		_visual.position = Vector3.ZERO
	_spin_angle = wrapf(_spin_angle + SPIN_SPEED * delta, 0.0, TAU)
	_visual.global_basis = Basis(Vector3.UP, _spin_angle)
	if row:
		# The row spins round its middle.
		_visual.position = basis.inverse() * (_visual.global_basis.x * -_row_half())


func _physics_process(delta: float) -> void:
	if net_carried_by != 0 and _bulky and CarryController.rides_hand(self):
		# In someone's hand: every peer keeps the body on its carrier.
		if not CarryController.pin_to_hand(self, net_carried_by) and NetUtil.is_server(self) \
				and not _collected:
			_orphan_from_hand()
		return
	if NetUtil.is_server(self):
		if _collected:
			return
		if _sleep_on_tick:
			_sleep_on_tick = false
			if not freeze and net_carried_by == 0:
				sleeping = true
		if not _stored and not _bulky and not has_meta(&"quest_keep"):
			_age += delta
		if _age > LIFETIME:
			# Asked once a lifetime, not every tick: left at home, it stays.
			if unpaid == "" and ApartmentZone.owned_home_at(global_position + Vector3.UP * 0.1, get_tree()):
				_age = 0.0
			else:
				queue_free()
				return
		if not freeze and sleeping:
			PhysicsUtil.flush_pose(self, false)
		return
	if _stored:
		return
	PhysicsUtil.tick_client_visual(self, delta)


# --------------------------------------------------------------------------
# Shop shelf stacks
# --------------------------------------------------------------------------

## A stack off a shop shelf that the wheel may still grow or shrink
## ([method CarryController.request_stack]): unpaid goods, or free ones off
## the crew's own shelf. Paid for or stolen, it stays the size it is.
func is_shelf_stack() -> bool:
	return stack_per > 0 and not _bulky and not hand_proxy and (unpaid != "" or stack_free)


## Copies of the model drawn: one per shelf grab (1 for any other pickup).
func stack_copies() -> int:
	if stack_per <= 0:
		return 1
	return clampi(ceili(float(count) / float(stack_per)), 1, STACK_MAX)


## Most grabs this stack may hold: [constant STACK_MAX], fewer for tall goods
## so the pile stays under [constant STACK_HEIGHT]. Drinks lie in a row of at
## most [constant ROW_MAX] ([method stacks_in_row]).
func stack_cap() -> int:
	if not is_shelf_stack():
		return 1
	if stacks_in_row():
		return ROW_MAX
	return clampi(int(STACK_HEIGHT / maxf(_box_size.y * STACK_GAP, 0.01)), 1, STACK_MAX)


## True when the copies of this stack lie side by side instead of piling up:
## drinks, from the catalog ([member ItemData.drink], Item Manager "Drink").
func stacks_in_row() -> bool:
	# Asked every frame by [method _process]: the lookup is kept per item id.
	if item_id != _row_id:
		_row_id = item_id
		var item := ItemDB.get_item(item_id)
		_row_drink = item != null and item.drink
	return _row_drink


## Server: the stack now holds [param amount] units; every peer redraws the pile.
func server_set_count(amount: int) -> void:
	count = maxi(1, amount)
	_sync_stack()
	if NetUtil.is_server(self) and multiplayer.multiplayer_peer != null and is_inside_tree():
		rpc_after_spawn(&"_rpc_count", [count])


@rpc("authority", "call_remote", "reliable")
func _rpc_count(amount: int) -> void:
	count = maxi(1, amount)
	_sync_stack()


## Copies on top of the model, one per grab past the first: duplicates of the
## model sharing its meshes and materials, each a unit's height up.
func _sync_stack() -> void:
	if _visual == null or _bulky or _visual.get_child_count() == 0:
		return
	var want := stack_copies() - 1
	if _stack_root == null:
		if want <= 0:
			return
		_stack_root = Node3D.new()
		_stack_root.name = "Stack"
		_visual.add_child(_stack_root)
	while _stack_root.get_child_count() > want:
		var last := _stack_root.get_child(_stack_root.get_child_count() - 1)
		_drop_materials_of(last)
		_stack_root.remove_child(last)
		last.queue_free()
	var model := _visual.get_child(0) as Node3D
	if model == null or model == _stack_root:
		return
	var row := stacks_in_row()
	var step := _box_size.x * ROW_GAP if row else _box_size.y * STACK_GAP
	while _stack_root.get_child_count() < want:
		var k := _stack_root.get_child_count() + 1
		# A pivot through the unit's centre (the model is centred on X / Z),
		# turned a touch, holding a copy of the model where the model sits.
		# Drinks go to the side (+X), everything else on top.
		var pivot := Node3D.new()
		pivot.name = "Copy%d" % k
		pivot.position = (Vector3.RIGHT if row else Vector3.UP) * step * float(k)
		pivot.rotation.y = STACK_YAW[k % STACK_YAW.size()]
		var copy := model.duplicate() as Node3D
		for body: Node in copy.find_children("*", "CollisionObject3D", true, false):
			body.get_parent().remove_child(body)
			body.free()
		pivot.add_child(copy)
		_stack_root.add_child(pivot)


## How far the visual sits below the hold point while carried: half the
## height the copies add.
func _stack_lift() -> float:
	if _stack_root == null:
		return 0.0
	return float(_stack_root.get_child_count()) * _box_size.y * STACK_GAP * 0.5


## Half the width the copies of a row add ([method stacks_in_row]): the row's
## middle sits that far along the visual's +X from the first unit.
func _row_half() -> float:
	if _stack_root == null:
		return 0.0
	return float(_stack_root.get_child_count()) * _box_size.x * ROW_GAP * 0.5


## Yaw of the view of whoever holds this (every peer; remote copies follow
## the synced look, like [method CarryController._view_yaw]). Falls back to
## the prop's own yaw.
func _carrier_yaw() -> float:
	var carrier := NetUtil.player_for_peer(net_carried_by)
	if carrier == null or carrier.camera == null:
		return global_basis.get_euler().y
	var dir := carrier.aim_direction()
	return atan2(-dir.x, -dir.z)


func _drop_materials_of(root: Node) -> void:
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for s in mi.get_surface_override_material_count():
			if mi.get_surface_override_material(s) != null:
				mi.set_surface_override_material(s, null)


# --------------------------------------------------------------------------
# Cooking
# --------------------------------------------------------------------------

func _build_cookware(model: Node3D) -> void:
	if not KitchenCatalog.is_cookware(item_id):
		return
	if cookware != null and is_instance_valid(cookware):
		cookware.queue_free()
	cookware = Cookware.new()
	cookware.setup(item_id, model)
	add_child(cookware)


## Where the model's own origin sits in body space (bulky models are centred
## on the body, so a pan's bowl is off-centre from its handle).
func model_offset() -> Vector3:
	if _visual == null or _visual.get_child_count() == 0:
		return Vector3.ZERO
	var model := _visual.get_child(0) as Node3D
	return model.position if model != null else Vector3.ZERO


func is_cookware() -> bool:
	return cookware != null and is_instance_valid(cookware)


## Server: [param dt] seconds of heat. Food browns toward its next stage and
## turns into [member ItemData.cook_into] when the time is up; anything that
## does not cook just keeps darkening toward charcoal.
func add_cook_time(dt: float) -> void:
	var item := ItemDB.get_item(item_id)
	if item == null or not item.is_food() or not NetUtil.is_server(self):
		return
	cook_time += dt
	var span := maxf(item.cook_seconds, 1.0)
	if item.can_cook() and cook_time >= span and ItemDB.has_item(item.cook_into):
		cook_time = 0.0
		server_become(item.cook_into)
		return
	_server_shade(KitchenCatalog.shade_for(item, cook_time / span))


## Server: this stack becomes another item in place (a steak cooks, noodles
## heat into a meal). Every peer rebuilds the model.
func server_become(new_id: StringName) -> void:
	if not NetUtil.is_server(self) or new_id == item_id or not ItemDB.has_item(new_id):
		return
	_become(new_id)
	if multiplayer.multiplayer_peer != null:
		_rpc_become.rpc(new_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_become(new_id: StringName) -> void:
	_become(new_id)


func _become(new_id: StringName) -> void:
	var next := ItemDB.get_item(new_id)
	_shade = next.cook_shade if next != null else 0.0
	configure(new_id, count)
	# configure() rebuilt the E volume as aimable: cooked behind a shut
	# microwave door it stays out of reach until the door opens.
	var hold: Variant = get_meta(&"cargo_hold") if has_meta(&"cargo_hold") else null
	if is_instance_valid(hold) and hold is StorageVolume:
		(hold as StorageVolume).refresh_reach(self)


func _server_shade(value: float) -> void:
	if absf(value - _shade) < 0.02:
		return
	_shade = value
	_apply_shade()
	if multiplayer.multiplayer_peer != null:
		_rpc_shade.rpc(value)


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_shade(value: float) -> void:
	_shade = value
	_apply_shade()


func shade() -> float:
	return _shade


## The model's own materials (browning, and the shared-sheet import's
## local-to-scene copies) belong to it alone. Freed with it, each one died
## just before its mesh's render instance, which then read the freed
## material: an engine error per pickup freed (eaten, put away). Let go first.
func _drop_visual_materials() -> void:
	if _visual == null:
		return
	for node: Node in _visual.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for s in mi.get_surface_override_material_count():
			if mi.get_surface_override_material(s) != null:
				mi.set_surface_override_material(s, null)


## Pickups only leave the tree to be freed.
func _exit_tree() -> void:
	_drop_visual_materials()
	CarryController.forget_clear(self)


## Browning: textured surfaces swap to shaders/cook_browning.gdshader, which
## blends the texture toward [method KitchenCatalog.shade_color].
func _apply_shade() -> void:
	if _visual == null:
		return
	var burn := KitchenCatalog.shade_color(_shade)
	for node: Node in _visual.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var key := StringName("_base_mat_%d" % s)
			var base: Material = null
			if mi.has_meta(key):
				base = mi.get_meta(key) as Material
			elif _shade <= 0.001:
				continue
			else:
				base = mi.get_active_material(s)
				if base == null:
					continue
				mi.set_meta(key, base)
			var bm := base as BaseMaterial3D
			if bm == null:
				continue
			if _shade <= 0.001:
				mi.set_surface_override_material(s, base)
				continue
			var seared := mi.get_surface_override_material(s) as ShaderMaterial
			if seared == null:
				seared = ShaderMaterial.new()
				seared.shader = KitchenCatalog.BROWNING_SHADER
				seared.set_shader_parameter(&"albedo_tex", bm.albedo_texture)
				seared.set_shader_parameter(&"albedo_mult", bm.albedo_color)
				mi.set_surface_override_material(s, seared)
			seared.set_shader_parameter(&"burn", burn)


func _server_set_lid(open: bool) -> void:
	if cookware == null:
		return
	cookware.set_lid_open(open)
	if multiplayer.multiplayer_peer != null:
		_rpc_lid.rpc(open)


@rpc("authority", "call_remote", "reliable")
func _rpc_lid(open: bool) -> void:
	if cookware != null:
		cookware.set_lid_open(open)


## Pan / pot contents ride with this pickup through saves.
func to_save_contents() -> Array:
	return cookware.to_save_contents() if is_cookware() else []


func restore_contents(rows: Variant) -> void:
	if is_cookware():
		cookware.restore_contents(rows)


# --------------------------------------------------------------------------
# Food held out of the quick slot
# --------------------------------------------------------------------------

## Server: mark this as (or release it from) a held quick-slot pan or pot.
func set_hand_proxy(on: bool) -> void:
	_apply_proxy(on)
	if NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		rpc_after_spawn(&"_rpc_proxy", [on])


@rpc("authority", "call_remote", "reliable")
func _rpc_proxy(on: bool) -> void:
	_apply_proxy(on)


func _apply_proxy(on: bool) -> void:
	hand_proxy = on
	if on:
		set_meta(&"quest_no_save", true)
		lock_rotation = true
		angular_velocity = Vector3.ZERO
	elif has_meta(&"quest_no_save"):
		remove_meta(&"quest_no_save")
		lock_rotation = not _bulky
	if _interact != null:
		_interact.collision_layer = 0 if on or net_carried_by != 0 else 8
	refresh_keys()


func is_hand_proxy() -> bool:
	return hand_proxy


## E: a pot on a burner works its lid; anything pocketable goes in the bag.
## Holding (LMB) goes through [CarryController].
func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or _collected or hand_proxy:
		return
	if _lid_on_burner():
		_server_set_lid(not cookware.is_lid_open())
		return
	if net_carried_by != 0:
		return
	# Nothing or only part of the stack fitted: the rest stays here and the
	# collector hears "Pockets full.".
	var whole := count
	if server_pocket(p) < whole and can_pocket():
		_tell_full(p)


## Server: put this stack in [param p]'s pockets (any slot with room, like
## the old E pickup). A pan keeps what is cooking in it. Returns how many units
## went in; the rest stays here. [param fly] false: no flight and no pickup
## sound now (the storage window plays both when it closes).
## [param pockets_first]: the quick slots fill last (a take out of storage,
## [method Inventory.fill_order]).
func server_pocket(p: Player, fly: bool = true, pockets_first: bool = false) -> int:
	if p == null or p.inventory == null or _collected or not can_pocket():
		return 0
	# picked_up: the collector's own peer plays Item_Pickup.mp3 (Inventory.add).
	var leftover := p.inventory.add(item_id, count, slot_extra(), fly, pockets_first)
	var taken := count - leftover
	if taken <= 0:
		return 0
	# Only the whole stack leaves its shelf: a part that did not fit stays
	# stowed on its socket (it used to be let go, loose, and could fall out
	# of the cabinet or trunk and be lost).
	if leftover <= 0 and has_meta(&"cargo_hold"):
		var hold: Variant = get_meta(&"cargo_hold")
		if is_instance_valid(hold) and hold is Node and (hold as Node).has_method("release"):
			(hold as Node).call("release", self)
	count = leftover
	# What is left stays here, the new count on every peer (a storage window
	# or a late joiner reads it), shelf pile or not.
	if count > 0:
		server_set_count(count)
	if count <= 0:
		_collected = true
		# The food in a pocketed pan now lives in the slot's "contents".
		if is_cookware():
			cookware.clear_contents()
		if fly:
			fly_to(p)
		queue_free()
	return taken


## Every peer: the model leaves the body and flies into [param p] before the
## body goes (pickup juice). Call on the server right before freeing it.
func fly_to(p: Player) -> void:
	if p == null:
		return
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_fly_to.rpc(p.peer_id)
	_fly(p)


@rpc("authority", "call_remote", "reliable")
func _rpc_fly_to(peer_id: int) -> void:
	_fly(NetUtil.player_for_peer(peer_id))


func _fly(p: Player) -> void:
	# Same 3D world as the body (the game renders in its own viewport).
	var host := get_parent()
	if p == null or _visual == null or host == null or _visual.get_parent() == host:
		return
	var ghost := _visual
	_visual = null
	var from := ghost.global_transform
	ghost.get_parent().remove_child(ghost)
	host.add_child(ghost)
	ghost.global_transform = from
	ghost.visible = true
	ItemFly.into_player(ghost, p, FLY_SECONDS)


## Server: put into a drawer by a player. Every peer flies the model in from
## [param from] (their hands) to where the body now rests, [param delay]
## seconds from now (a model hidden by [method server_hide_until_fly] shows
## when its flight starts).
func fly_in_from(from: Vector3, delay: float = 0.0) -> void:
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_fly_in.rpc(from, delay)
	_fly_in(from, delay)


@rpc("authority", "call_remote", "reliable")
func _rpc_fly_in(from: Vector3, delay: float = 0.0) -> void:
	_fly_in(from, delay)


## The reverse of [method _fly]: the model starts small at [param from] and
## grows into its rest spot along a little arc.
func _fly_in(from: Vector3, delay: float = 0.0) -> void:
	if _visual == null or not is_inside_tree():
		return
	ItemFly.to_rest(_visual, from, FLY_SECONDS, delay)


## Server: put in through the storage window. The model hides on every peer
## until the window closes and [method fly_in_from] brings it in from the
## hands. The body is already stored (saves, slots and takes see it).
func server_hide_until_fly() -> void:
	_hide_visual()
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		rpc_after_spawn(&"_rpc_hide_visual")


@rpc("authority", "call_remote", "reliable")
func _rpc_hide_visual() -> void:
	_hide_visual()


func _hide_visual() -> void:
	if _visual != null:
		_visual.visible = false


## Server: show a model [method server_hide_until_fly] hid, with no flight
## (its player left before closing the window).
func server_show_visual() -> void:
	fly_in_from(global_position, 0.0)


func _tell_full(p: Player) -> void:
	if p.is_local:
		_deny()
	elif p.peer_id != NetUtil.SERVER_ID:
		_deny.rpc_id(p.peer_id)


@rpc("authority", "call_remote", "reliable")
func _deny() -> void:
	UIManager.toast("Pockets full.", UIManager.ToastKind.ERROR, 1.8)
