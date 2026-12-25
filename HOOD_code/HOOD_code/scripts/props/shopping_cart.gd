class_name ShoppingCart
extends WorldProp

## A shop's shopping cart: pushed along the floor by its handle, never lifted.
##
## Pushing: E on the red handle grips it (server decides, every peer hears
## [method _rpc_push_state]). The pusher's own body takes the cart's box as an
## extra shape ([method Player.set_cart]), so the cart stops on shelves, walls,
## people and cars exactly where the pusher does, and never climbs a step (no
## [StepMover] while pushing, the box rides [constant WHEEL_CLEAR] over the
## floor). The cart follows the pusher's facing at [constant TURN_RATE] and only
## turns where its box fits. Walk speed is capped at [constant PUSH_SPEED]; no
## sprint, no jump. E again lets go where it stands, unless the crosshair is on
## an E prompt that works on the handle ([method keeps_e]). Every peer draws the cart in front of the pusher's drawn body, with
## the yaw the pusher streams ([method _rpc_yaw]), so it moves as smoothly as
## the player. The server's copy is frozen and follows the same way.
##
## Basket: a [StorageVolume] ([code]Basket[/code]) holds real pickups, so
## goods show in the cart and keep their unpaid tag ([member ItemPickup.unpaid]):
## left outside the shop they are the pusher's left goods ([method Stores.left_goods])
## and the shopkeeper's eye fills like for goods in the hands. Goods go in by
## E from the hands (aimed into the basket: set down; at the cart: put in), by
## throwing them in, by taking a shelf unit while pushing (straight into the
## basket, [method server_take_shelf]) and from the bag in the loot view.
## The basket shuts while pushed (nothing loose falls in, stored goods are not
## aimed at). [code]Inventory[/code] is a shared mirror of the stored stacks
## for the loot sheet ([method InventoryWindow.open_loot], RMB).
##
## Checkout: G at the shop's pay spot ([method Stores.pay_spot]) unloads the
## shop's unpaid goods onto the counter ([method server_unload]); the vendor's
## Buy Items rings them up and bags them like any counter goods.

const GROUP := &"shopping_cart"
## The E volume ([code]Interact[/code]) wraps only the red push bar (the
## model's bar runs 0.56 m wide at 0.98-1.02 m up, 0.40-0.44 m behind the
## middle), a little proud of it so the thin bar is easy to aim at: the push
## prompt and its diamond sit on the handle, and the basket, wheels and
## frame offer no Push. Goods go in by setting them down into the basket.
const HANDLE_AT := Vector3(0.0, 1.0, -0.42)
const HANDLE_BOX := Vector3(0.64, 0.16, 0.16)
## Metres from the pusher's feet to the cart's middle (the handle sits 0.42 m
## behind it, at -Z).
const GRIP := 0.9
const PUSH_SPEED := 3.0
## How fast the cart swings round to the pusher's facing (rad/s).
const TURN_RATE := 2.8
## The cart's box on the pusher's body: its bottom rides this far over the
## feet, so any step or kerb higher than that stops it.
const WHEEL_CLEAR := 0.14
const SHAPE_SIZE := Vector3(0.54, 0.84, 0.86)
const SHAPE_NAME := &"CartShape"
## The pusher's body mask while pushing: world, players, NPCs, props and cars.
## No loose items: a can on the floor does not stop a cart, and goods ride in
## the basket inside the cart's box.
const PUSH_MASK := 1 | 2 | 4 | 16 | 128
## What a turn of the cart may not swing into.
const TURN_MASK := 1 | 2 | 4 | 16 | 128
const YAW_SEND_SECONDS := 0.05
## Stacks the basket holds (also the loot sheet's slot count).
const MAX_STACKS := 16
## Goods pile in a grid of cells over the basket floor, up to this far over
## the rim.
const PILE_COLS := 2
const PILE_ROWS := 3
const PILE_OVER := 0.24
## G unloads within this (flat) of the shop's pay spot.
const UNLOAD_REACH := 2.8
## Gap between goods set out on the counter.
const COUNTER_STEP := 0.24
## Loot sheet moves need the player this close.
const LOOT_REACH := 4.0
## Server: a let-go pose further than this from the pusher is not believed.
const LET_GO_SLACK := 3.0
## Server: the pusher jumped this far in one tick (teleport, taxi, respawn):
## the cart stays behind.
const JUMP_DISTANCE := 3.0
const CONTENTS_REFRESH := 0.5
## Server: an E on the cart from the peer that just gripped or let go of it
## is the same press arriving twice: ignored this long (ms).
const TOGGLE_GUARD_MS := 300
## Pusher's copy: a let-go request is not sent again within this (ms).
const LET_GO_RESEND_MS := 250
## Gripping slides the drawn cart onto the handle over this long.
const GRIP_BLEND := 0.18
## A cart already pointing within this of the pusher's facing keeps its yaw
## when gripped (no swing round between its neighbours in a row).
const KEEP_YAW := deg_to_rad(70.0)
const BUSY_TEXT := "Someone's pushing that."
const FULL_TEXT := "The cart is full."
const NO_ROOM_TEXT := "No room to push it here."
const PAY_FIRST_TEXT := "Pay for it at the counter first."

@onready var basket: StorageVolume = $Basket
## Loot sheet mirror of the basket ([InventoryWindow.is_loot_container]).
@onready var inventory: Inventory = $Inventory
var storage_label := "Shopping Cart"

## Every peer: the peer pushing the cart (0: nobody).
var pushed_by := 0
## Pusher: the yaw it drives. Other peers: the last one streamed.
var cart_yaw := 0.0
var _shown_yaw := 0.0
var _yaw_send_left := 0.0
var _yaw_sent := INF
## Server: the stack behind each loot slot.
var _slot_bodies: Array = []
var _contents_queued := false
var _refresh_left := 0.0
## Server: the pusher's feet last tick and the cart pose there.
var _last_feet := Vector3.INF
var _last_xform := Transform3D.IDENTITY
## Server: this push put the pusher's drawn weapon away.
var _holstered := false
## Every peer: the drawn pose the grip blends from, and what is left of it.
var _blend_from := Transform3D.IDENTITY
var _blend_left := 0.0
## Every peer: what the turn check skips while pushed ([method _skip_rids]).
var _pusher_rids: Array[RID] = []
## Server: who last gripped or let go, and when ([constant TOGGLE_GUARD_MS]).
var _toggle_peer := 0
var _toggle_msec := -100000
## Pusher's copy: when the last let-go request went out.
var _let_go_sent_msec := -100000
static var _fit_query: PhysicsShapeQueryParameters3D


func _ready() -> void:
	super._ready()
	add_to_group(GROUP)
	# Pushed, never held: out of the carry group (no LMB / E grab, no stowing).
	remove_from_group(CarryController.GROUP)
	_build_interact()
	if basket != null:
		basket.open_check = func() -> bool: return pushed_by == 0
		basket.contents_changed.connect(_queue_contents)
	if inventory != null:
		inventory.shared = true
		inventory.slot_count = MAX_STACKS
		inventory._ensure_size(MAX_STACKS)
	set_process(false)
	call_deferred("_request_cart_state")


func _exit_tree() -> void:
	var p := pusher()
	if p != null and p.cart == self:
		p.set_cart(null)
	# Freed under its pusher: what the grip put away comes back out.
	if p != null and _holstered and NetUtil.is_server(self) and not p.is_queued_for_deletion() and not p.is_dead():
		p._server_set_holster(false)
	_holstered = false
	super._exit_tree()


## Never held in the hands.
func grabs_with_e() -> bool:
	return false


func pusher() -> Player:
	if pushed_by == 0:
		return null
	# Asked twice a frame while pushed: the group scan runs only when the
	# pusher changed or the kept body left.
	if is_instance_valid(_pusher_ref) and _pusher_ref.peer_id == pushed_by and _pusher_ref.is_inside_tree():
		return _pusher_ref
	_pusher_ref = NetUtil.player_for_peer(pushed_by)
	return _pusher_ref


var _pusher_ref: Player


func is_pushed() -> bool:
	return pushed_by != 0


# --------------------------------------------------------------------------
# Prompt
# --------------------------------------------------------------------------

func _build_interact() -> void:
	if has_node(^"Interact"):
		return
	var area := Interactable.new()
	area.name = "Interact"
	area.display_name = display_name
	area.verb = "Push"
	area.max_distance = 2.6
	area.prompt_key = "E"
	area.sound_on_interact = &""
	area.punch_on_interact = false
	area.visual_root_path = ^".."
	area.prompt_provider = _prompt
	area.info_provider = _prompt_is_info
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = HANDLE_BOX
	shape.shape = box
	shape.position = HANDLE_AT
	area.add_child(shape)
	add_child(area)
	area.interacted.connect(_on_interacted)


func _prompt(p: Node) -> String:
	var player := p as Player
	if player != null and pushed_by == player.peer_id:
		return "Let go"
	if pushed_by != 0:
		return BUSY_TEXT
	if player != null and player.carry != null and player.carry.holds_hands_only():
		if player.carry.holding is ItemPickup:
			return "Put %s in the cart" % player.carry.carry_label()
		return "%s  ·  hands full" % display_name
	return Loc.verb_object("Push", display_name)


## The prompt only says why nothing happens (pushed by someone else, a prop
## that does not go in the basket): no key.
func _prompt_is_info(p: Node) -> bool:
	var player := p as Player
	if pushed_by != 0:
		return player == null or pushed_by != player.peer_id
	return player != null and player.carry != null and player.carry.holds_hands_only() \
		and not (player.carry.holding is ItemPickup)


## Server: E on the cart. Hands full of goods: they go in the basket.
## Otherwise grip the handle, or let go of it.
func _on_interacted(p: Node) -> void:
	var player := p as Player
	if player == null:
		return
	# The press that just gripped or let go, heard a second time (the local
	# let-go and the prompt both sending it): nothing.
	if player.peer_id == _toggle_peer and Time.get_ticks_msec() - _toggle_msec < TOGGLE_GUARD_MS:
		return
	if pushed_by == player.peer_id:
		_server_release(_cart_xform(player.global_position, cart_yaw))
		return
	if player.carry != null and player.carry.holds_hands_only():
		server_put_held(player)
		return
	server_push(player)


## HUD rows while [param player] pushes this cart (see [Hud]).
func hint_rows(player: Player) -> Array:
	var rows: Array = []
	var socket := _aimed_shelf_socket(player)
	if socket != null:
		rows.append(["use_item", "Add to cart"])
	rows.append(["interact", "Let go"])
	if unload_shop(player) != "":
		rows.append(["drop_item", "Unload"])
	rows.append(["alt_use_item", "Look inside"])
	return rows


## HUD rows for a cart under [param player]'s crosshair (not pushing).
static func focus_rows(player: Player) -> Array:
	var c := aimed_cart(player)
	if c == null or c.is_pushed():
		return []
	var rows: Array = []
	if c.unload_shop(player) != "":
		rows.append(["drop_item", "Unload"])
	rows.append(["alt_use_item", "Look inside"])
	return rows


## The cart whose prompt (or stored goods) [param player] aims at, or null.
static func aimed_cart(player: Player) -> ShoppingCart:
	if player == null or player.interaction == null:
		return null
	var focused: Interactable = player.interaction.focused
	if focused == null or not is_instance_valid(focused):
		return null
	return _cart_of(focused.get_parent())


## The cart [param host] (an Interactable's parent) is, or whose basket it
## sits in; null for anything else.
static func _cart_of(host: Node) -> ShoppingCart:
	if host is ShoppingCart:
		return host as ShoppingCart
	# A stack stored in the basket.
	if host != null and host.has_meta(&"cargo_hold"):
		var hold: Variant = host.get_meta(&"cargo_hold")
		if is_instance_valid(hold) and (hold as Node).get_parent() is ShoppingCart:
			return (hold as Node).get_parent() as ShoppingCart
	return null


static func _aimed_shelf_socket(player: Player) -> ShelfSocket:
	if player == null or player.interaction == null:
		return null
	var focused: Interactable = player.interaction.focused
	if focused == null or not is_instance_valid(focused):
		return null
	var socket := focused.get_parent() as ShelfSocket
	return socket if socket != null and socket.is_stocked() else null


# --------------------------------------------------------------------------
# Local keys (called from Player input)
# --------------------------------------------------------------------------

## Local E while pushing: an E prompt under the crosshair that works on the
## handle (a vendor, a door, a shelf block, a car) keeps E ([method keeps_e]);
## anything else lets go. True when E was used here. The press is spent, so
## the focused prompt does not fire on it as well (it gripped the cart again).
func handle_local_e(player: Player) -> bool:
	var focused: Interactable = player.interaction.focused if player.interaction != null else null
	if keeps_e(player, focused):
		return false
	if player.interaction != null:
		player.interaction.consume_press()
	request_let_go(player)
	return true


## True when E on [param focused] still does something with both hands on a
## handle. A cart (this one, another), a prop that only goes in the hands
## ([method WorldProp.grabs_with_e]) and a prompt that only says why not
## ([method Interactable.prompt_key_for]) do nothing there, so E lets go.
static func keeps_e(player: Player, focused: Interactable) -> bool:
	if focused == null or not is_instance_valid(focused):
		return false
	if focused.prompt_key_for(player).strip_edges().to_upper() != "E":
		return false
	var host := focused.get_parent()
	if _cart_of(host) != null:
		return false
	return not (host != null and host.has_method(&"grabs_with_e") and bool(host.call(&"grabs_with_e")))


## Local RMB: the loot sheet for the cart being pushed, or the one aimed at.
static func try_look_inside(player: Player) -> bool:
	var c := player.cart if player.is_pushing_cart() else aimed_cart(player)
	if c == null:
		return false
	InventoryWindow.open_loot(c)
	return true


## Local G: unload at the counter. While pushing G does nothing else.
static func try_unload(player: Player) -> bool:
	var c := player.cart if player.is_pushing_cart() else aimed_cart(player)
	if c == null:
		return false
	if c.unload_shop(player) != "":
		c.request_unload()
		return true
	return player.is_pushing_cart()


func request_let_go(player: Player) -> void:
	var xform := _cart_xform(player.global_position, cart_yaw)
	if NetUtil.is_server(self):
		server_let_go(player, xform.origin, cart_yaw)
		return
	# Player and UIManager can both hear one E: one request is enough.
	var now := Time.get_ticks_msec()
	if now - _let_go_sent_msec < LET_GO_RESEND_MS:
		return
	_let_go_sent_msec = now
	_rpc_let_go.rpc_id(NetUtil.SERVER_ID, xform.origin, cart_yaw)


func request_unload() -> void:
	if NetUtil.is_server(self):
		var p := UIManager.local_player as Player
		if p != null:
			server_unload(p)
	else:
		_rpc_unload.rpc_id(NetUtil.SERVER_ID)


# --------------------------------------------------------------------------
# Pushing
# --------------------------------------------------------------------------

## Server: [param player] grips the handle. The cart swings straight out in
## front of them.
func server_push(player: Player) -> bool:
	if not NetUtil.is_server(self) or player == null or pushed_by != 0:
		if player != null and pushed_by != 0 and pushed_by != player.peer_id:
			player._toast_owner(BUSY_TEXT, UIManager.ToastKind.WARN)
		return false
	if player.is_dead() or player.is_ragdolling() or player.is_in_vehicle() or player.is_sitting():
		return false
	if player.is_pushing_cart() or (player.carry != null and player.carry.is_carrying()):
		return false
	var facing := wrapf(player.rotation.y + PI, -PI, PI)
	var yaws: Array[float] = [facing]
	if absf(angle_difference(rotation.y, facing)) < KEEP_YAW:
		yaws.push_front(wrapf(rotation.y, -PI, PI))
	var yaw := INF
	for tried: float in yaws:
		if _pose_fits(player, player.global_position, tried):
			yaw = tried
			break
	if not is_finite(yaw):
		player._toast_owner(NO_ROOM_TEXT, UIManager.ToastKind.WARN)
		return false
	# Both hands on the handle: whatever the quick slot has out goes away, and
	# comes back on letting go.
	var item := player.inventory.selected_item() if player.inventory != null else null
	_holstered = false
	if item != null and item.is_holsterable() and not player.is_weapon_holstered():
		player._server_set_holster(true)
		_holstered = player.is_weapon_holstered()
	# Whoever pushes the cart answers for the unpaid goods in it.
	for body: Variant in basket.stored_bodies():
		var pickup := body as ItemPickup
		if pickup != null and pickup.unpaid != "":
			pickup.unpaid_by = player.peer_id
	var xform := _cart_xform(player.global_position, yaw)
	_last_feet = player.global_position
	_last_xform = xform
	_toggle_peer = player.peer_id
	_toggle_msec = Time.get_ticks_msec()
	_apply_push(player.peer_id, xform, yaw)
	if multiplayer.multiplayer_peer != null:
		_rpc_push_state.rpc(player.peer_id, xform, yaw)
	return true


## Server: [param player] lets go; the cart stays at [param at] (their copy's
## last pose) unless that is too far from them here.
func server_let_go(player: Player, at: Vector3, yaw: float) -> void:
	if not NetUtil.is_server(self) or player == null:
		return
	if pushed_by != player.peer_id:
		# Its copy still thinks it pushes (a release it never heard): tell it
		# how things stand, or E would never let go there.
		_send_state_to(player.peer_id)
		return
	var xform := _cart_xform(player.global_position, yaw)
	if at.is_finite() and at.distance_to(xform.origin) <= LET_GO_SLACK:
		xform.origin = at
	_server_release(xform)


func _server_release(xform: Transform3D) -> void:
	if pushed_by == 0:
		return
	var p := pusher()
	_toggle_peer = pushed_by
	_toggle_msec = Time.get_ticks_msec()
	if _holstered and p != null and not p.is_dead():
		p._server_set_holster(false)
	_holstered = false
	_last_feet = Vector3.INF
	_apply_push(0, xform, cart_yaw)
	if multiplayer.multiplayer_peer != null:
		_rpc_push_state.rpc(0, xform, cart_yaw)


## Server: who pushes the cart (nobody: 0), where, which way, to [param peer] only.
func _send_state_to(peer: int) -> void:
	if multiplayer.multiplayer_peer == null or peer == multiplayer.get_unique_id() \
			or not NetUtil.can_see(self, peer):
		return
	_rpc_push_state.rpc_id(peer, pushed_by, global_transform, cart_yaw)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_let_go(at: Vector3, yaw: float) -> void:
	if not NetUtil.is_server(self):
		return
	server_let_go(_sender(), at, yaw)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_push_state(peer: int, xform: Transform3D, yaw: float) -> void:
	if not NetUtil.from_server(self):
		return
	_apply_push(peer, xform, yaw)


func _request_cart_state() -> void:
	if NetUtil.is_server(self) or multiplayer.multiplayer_peer == null or not is_inside_tree():
		return
	_rpc_cart_state_please.rpc_id(NetUtil.SERVER_ID)


## Late joiner: who pushes it, where, which way.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_cart_state_please() -> void:
	if not NetUtil.is_server(self) or pushed_by == 0:
		return
	_send_state_to(multiplayer.get_remote_sender_id())


## Every peer: [param peer] pushes the cart now (0: let go at [param xform]).
func _apply_push(peer: int, xform: Transform3D, yaw: float) -> void:
	var was := pushed_by
	if was != 0 and was != peer:
		_detach_pusher(was)
	pushed_by = peer
	_pusher_rids.clear()
	cart_yaw = yaw
	_shown_yaw = yaw
	_yaw_sent = yaw
	set_physics_process(true)
	if peer != 0:
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		freeze = true
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		PhysicsUtil.set_render_driven(self, true)
		_blend_from = global_transform
		_blend_left = GRIP_BLEND if was == 0 else 0.0
		global_transform = xform
		var p := pusher()
		if p != null:
			add_collision_exception_with(p)
			p.add_collision_exception_with(self)
			p.set_cart(self)
		set_process(true)
		if was == 0:
			Sfx.play_at(&"place", self, -14.0, 0.7)
	else:
		set_process(false)
		global_transform = xform
		PhysicsUtil.set_render_driven(self, false)
		reset_physics_interpolation()
		PhysicsUtil.publish_pose(self)
		if NetUtil.is_server(self):
			freeze = false
			sleeping = false
			PhysicsUtil.flush_pose(self, true, true)
		# A repeat of "nobody pushes it" (the host's answer to a stale let-go)
		# makes no sound.
		if was != 0:
			Sfx.play_at(&"place", self, -16.0, 0.6)
	if basket != null:
		basket.wake()
		basket.pin_held()
	SaveGame.mark_dirty(self)


func _detach_pusher(peer: int) -> void:
	var p := NetUtil.player_for_peer(peer)
	if p == null:
		return
	if p.cart == self:
		p.set_cart(null)
	remove_collision_exception_with(p)
	p.remove_collision_exception_with(self)


## The cart's pose with its handle in front of feet at [param feet], facing
## [param yaw] (its +Z, away from the pusher).
func _cart_xform(feet: Vector3, yaw: float) -> Transform3D:
	var basis := Basis(Vector3.UP, yaw)
	return Transform3D(basis, feet + basis.z * GRIP)


## The cart's box on the pusher's body, at the cart pose [param xform].
static func _shape_xform(xform: Transform3D) -> Transform3D:
	return xform * Transform3D(Basis.IDENTITY, Vector3.UP * (WHEEL_CLEAR + SHAPE_SIZE.y * 0.5))


## The collision shape the pusher's body carries while pushing.
static func make_pusher_shape() -> CollisionShape3D:
	var col := CollisionShape3D.new()
	col.name = String(SHAPE_NAME)
	var box := BoxShape3D.new()
	box.size = SHAPE_SIZE
	col.shape = box
	return col


## The cart's box fits at feet [param feet], facing [param yaw] (nothing on
## [constant TURN_MASK] there but [param player] and the cart itself).
func _pose_fits(player: Player, feet: Vector3, yaw: float) -> bool:
	if not is_inside_tree():
		return false
	if _fit_query == null:
		var box := BoxShape3D.new()
		box.size = SHAPE_SIZE - Vector3.ONE * 0.06
		_fit_query = PhysicsShapeQueryParameters3D.new()
		_fit_query.shape = box
		_fit_query.collision_mask = TURN_MASK
	_fit_query.transform = _shape_xform(_cart_xform(feet, yaw))
	_fit_query.exclude = _skip_rids(player)
	return get_world_3d().direct_space_state.intersect_shape(_fit_query, 1).is_empty()


## The cart and every body of [param player] (its capsule, and the hit
## bones its arms reach forward with on the handle). Cached while it pushes.
func _skip_rids(player: Player) -> Array[RID]:
	if player != null and player.peer_id == pushed_by and not _pusher_rids.is_empty():
		return _pusher_rids
	var out: Array[RID] = [get_rid()]
	if player != null:
		out.append(player.get_rid())
		for node: Node in player.find_children("*", "CollisionObject3D", true, false):
			out.append((node as CollisionObject3D).get_rid())
	if player != null and player.peer_id == pushed_by:
		_pusher_rids = out
	return out


## Pusher, each physics tick before its body moves: swing toward its facing
## where the box fits, put the box on the body, stream the yaw.
func drive(player: Player, delta: float) -> void:
	var want := wrapf(player.rotation.y + PI, -PI, PI)
	var diff := angle_difference(cart_yaw, want)
	if absf(diff) > 0.0005:
		var step := clampf(diff, -TURN_RATE * delta, TURN_RATE * delta)
		for share: float in [1.0, 0.5, 0.25]:
			var next := wrapf(cart_yaw + step * share, -PI, PI)
			if _pose_fits(player, player.global_position, next):
				cart_yaw = next
				break
	var shape := player.get_node_or_null(NodePath(String(SHAPE_NAME))) as CollisionShape3D
	if shape != null:
		shape.transform = player.global_transform.affine_inverse() \
			* _shape_xform(_cart_xform(player.global_position, cart_yaw))
	_send_yaw(delta)


func _send_yaw(delta: float) -> void:
	_yaw_send_left -= delta
	if _yaw_send_left > 0.0 or absf(angle_difference(_yaw_sent, cart_yaw)) < 0.002:
		return
	_yaw_send_left = YAW_SEND_SECONDS
	_yaw_sent = cart_yaw
	if multiplayer.multiplayer_peer == null:
		return
	if NetUtil.is_server(self):
		_rpc_yaw_out.rpc(cart_yaw)
	else:
		_rpc_yaw.rpc_id(NetUtil.SERVER_ID, cart_yaw)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _rpc_yaw(yaw: float) -> void:
	if NetUtil.is_server(self):
		server_set_yaw(multiplayer.get_remote_sender_id(), yaw)


## Server: the pusher's copy turned the cart to [param yaw]; pass it on.
func server_set_yaw(peer: int, yaw: float) -> void:
	if peer == 0 or peer != pushed_by or not is_finite(yaw):
		return
	cart_yaw = wrapf(yaw, -PI, PI)
	if multiplayer.multiplayer_peer != null:
		_rpc_yaw_out.rpc(cart_yaw)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _rpc_yaw_out(yaw: float) -> void:
	if not NetUtil.from_server(self) or pushed_by == 0:
		return
	if pushed_by == multiplayer.get_unique_id():
		return
	cart_yaw = yaw


## Every peer, every rendered frame while pushed: the cart in front of the
## pusher's drawn body.
func _process(delta: float) -> void:
	var p := pusher()
	if p == null or not p.is_inside_tree():
		return
	if p.cart != self:
		# A late joiner heard of the push before the pusher's body spawned.
		add_collision_exception_with(p)
		p.add_collision_exception_with(self)
		p.set_cart(self)
	var feet: Vector3
	var yaw := cart_yaw
	if p.is_local:
		# The local body is drawn where it stands now (Player._view_apply).
		feet = p.global_position
	else:
		feet = PhysicsUtil.drawn_transform(p).origin
		_shown_yaw = lerp_angle(_shown_yaw, cart_yaw, 1.0 - exp(-14.0 * delta))
		yaw = _shown_yaw
	var xform := _cart_xform(feet, yaw)
	if _blend_left > 0.0:
		_blend_left = maxf(0.0, _blend_left - delta)
		xform = xform.interpolate_with(_blend_from, _blend_left / GRIP_BLEND)
	global_transform = xform
	if basket != null:
		basket.pin_held()


func _physics_process(delta: float) -> void:
	if pushed_by == 0:
		super._physics_process(delta)
		if NetUtil.is_server(self):
			_tick_contents(delta)
		return
	if not NetUtil.is_server(self):
		return
	SaveGame.mark_dirty(self)
	_tick_contents(delta)
	_server_watch()


## Server: the pusher can't push any more (gone, down, seated, in a car,
## teleported): the cart stays where it was.
func _server_watch() -> void:
	var p := pusher()
	if p == null or not p.is_inside_tree() or p.is_dead() or p.is_ragdolling() \
			or p.is_in_vehicle() or p.is_sitting():
		_server_release(_last_xform if _last_feet.is_finite() else global_transform)
		return
	var feet := p.global_position
	if _last_feet.is_finite() and feet.distance_to(_last_feet) > JUMP_DISTANCE:
		_server_release(_last_xform)
		return
	_last_feet = feet
	_last_xform = _cart_xform(feet, cart_yaw)


func reset_for_new_game() -> void:
	if NetUtil.is_server(self) and pushed_by != 0:
		_server_release(global_transform)
	if basket != null and NetUtil.is_server(self):
		basket.clear_stowed()
	super.reset_for_new_game()


# --------------------------------------------------------------------------
# Basket
# --------------------------------------------------------------------------

## Unpaid goods' shop ids in the basket, oldest first.
func unpaid_shops() -> Array[String]:
	var out: Array[String] = []
	if basket == null:
		return out
	for body: Variant in basket.stored_bodies():
		var pickup := body as ItemPickup
		if pickup != null and pickup.unpaid != "" and not out.has(pickup.unpaid):
			out.append(pickup.unpaid)
	return out


func unpaid_shop() -> String:
	var shops := unpaid_shops()
	return shops[0] if not shops.is_empty() else ""


func stack_count() -> int:
	return basket.stored_bodies().size() if basket != null else 0


## Server: the stack in [param player]'s hands goes in the basket.
func server_put_held(player: Player) -> bool:
	if not NetUtil.is_server(self) or player == null or player.carry == null:
		return false
	var held := player.carry.holding as ItemPickup
	if held == null or not is_instance_valid(held) or held.is_hand_proxy():
		return false
	if not _has_room(held):
		player._toast_owner(FULL_TEXT, UIManager.ToastKind.WARN)
		return false
	var body := player.carry.take_holding() as ItemPickup
	if body == null:
		return false
	if not server_stow(body, player):
		# No pile spot after all: it drops at the cart.
		body.global_position = global_position + Vector3.UP * 1.2
		return false
	Sfx.play_at(&"place", self, -12.0, 1.1)
	return true


## Server, while [param player] pushes this cart: a shelf unit goes straight
## into the basket instead of the hands.
func server_take_shelf(socket: ShelfSocket, player: Player) -> bool:
	if not NetUtil.is_server(self) or socket == null or socket.shelf == null or player == null:
		return false
	if stack_count() >= MAX_STACKS:
		player._toast_owner(FULL_TEXT, UIManager.ToastKind.WARN)
		return false
	return socket.shelf.server_take(socket.index, player, self)


## Server: pin [param body] on top of the lowest pile in the basket. False
## when the basket is full. Unpaid goods answer to [param player] from now.
func server_stow(body: ItemPickup, player: Player) -> bool:
	if not NetUtil.is_server(self) or body == null or basket == null:
		return false
	if stack_count() >= MAX_STACKS:
		return false
	var at := _pile_xform(body)
	if not at.origin.is_finite():
		return false
	if not basket.stow_at(body, at):
		return false
	if body.unpaid != "" and player != null:
		body.unpaid_by = player.peer_id
	_queue_contents()
	return true


func _has_room(body: Node) -> bool:
	return stack_count() < MAX_STACKS and _pile_xform(body).origin.is_finite()


## Where [param body] lands in the basket: on the lowest of the pile cells,
## or INF when every pile is over the rim.
func _pile_xform(body: Node) -> Transform3D:
	var none := Transform3D(Basis.IDENTITY, Vector3.INF)
	if basket == null or not basket.is_inside_tree():
		return none
	var half := basket.size * 0.5
	var box := CarryController.body_box(body)
	var lift := float(body.call(&"drop_extent_y")) if body.has_method(&"drop_extent_y") else 0.1
	var bottom := -box.position.y if box.has_volume() else lift
	var height := box.size.y if box.has_volume() else lift * 2.0
	var tops: Array[float] = []
	tops.resize(PILE_COLS * PILE_ROWS)
	tops.fill(-half.y)
	for stored: Variant in basket.stored_bodies():
		if stored == body:
			continue
		var node := stored as Node3D
		var local := basket.to_local(node.global_position)
		var cell := _pile_cell(local)
		var sbox := CarryController.body_box(node)
		var top := local.y + (sbox.end.y if sbox.has_volume() else 0.1)
		tops[cell] = maxf(tops[cell], top)
	var best := 0
	for i in tops.size():
		if tops[i] < tops[best] - 0.01:
			best = i
	if tops[best] + height > half.y + PILE_OVER:
		return none
	var col := best % PILE_COLS
	var row := best / PILE_COLS
	var x := -half.x + basket.size.x / PILE_COLS * (col + 0.5)
	var z := -half.z + basket.size.z / PILE_ROWS * (row + 0.5)
	var local := Vector3(x, tops[best] + bottom + 0.005, z)
	return Transform3D(basket.global_basis.orthonormalized(), basket.to_global(local))


func _pile_cell(local: Vector3) -> int:
	var half := basket.size * 0.5
	var col := clampi(int((local.x + half.x) / basket.size.x * PILE_COLS), 0, PILE_COLS - 1)
	var row := clampi(int((local.z + half.z) / basket.size.z * PILE_ROWS), 0, PILE_ROWS - 1)
	return row * PILE_COLS + col


# --------------------------------------------------------------------------
# Unloading at the counter
# --------------------------------------------------------------------------

## The shop whose unpaid goods [param player] can unload here: the cart holds
## some and stands at that shop's pay spot. "" otherwise.
func unload_shop(player: Player) -> String:
	if player == null or basket == null:
		return ""
	for shop: String in unpaid_shops():
		var spot := Stores.pay_spot(StringName(shop))
		if spot.is_empty():
			continue
		var at: Vector3 = spot["at"]
		var reach := UNLOAD_REACH + float(spot.get("radius", 0.0))
		if _flat(global_position, at) <= reach or _flat(player.global_position, at) <= reach:
			return shop
	return ""


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_unload() -> void:
	if not NetUtil.is_server(self):
		return
	var p := _sender()
	if p != null:
		server_unload(p)


## Server: every unpaid unit of the shop at hand leaves the basket and is set
## out on its counter (or the spot in front of its vendor), ready for Buy
## Items. Returns how many stacks went out.
func server_unload(player: Player) -> int:
	if not NetUtil.is_server(self) or player == null:
		return 0
	if player.global_position.distance_to(global_position) > LOOT_REACH:
		return 0
	var shop := unload_shop(player)
	if shop == "":
		return 0
	var goods: Array[ItemPickup] = []
	for body: Variant in basket.stored_bodies():
		var pickup := body as ItemPickup
		if pickup != null and pickup.unpaid == shop:
			goods.append(pickup)
	var spots := _counter_spots(StringName(shop))
	if goods.is_empty() or spots.is_empty():
		return 0
	var heights: Array[float] = []
	heights.resize(spots.size())
	heights.fill(0.0)
	for i in goods.size():
		var pickup := goods[i]
		var slot := i % spots.size()
		basket.release(pickup)
		pickup.unpaid_by = player.peer_id
		var floor_at: Vector3 = spots[slot] + Vector3.UP * heights[slot]
		pickup.global_basis = Basis(Vector3.UP, randf_range(-0.4, 0.4))
		pickup.rest_on(floor_at)
		heights[slot] += pickup.drop_extent_y() * 2.0 + 0.01
	Sfx.play_at(&"place", self, -8.0, 0.9)
	_queue_contents()
	return goods.size()


## Floor points (counter top) for goods set out at [param shop]'s pay spot,
## nearest the cart first.
func _counter_spots(shop: StringName) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var space := get_world_3d().direct_space_state
	var counter: SaleCounter = null
	for node: Node in get_tree().get_nodes_in_group(SaleCounter.GROUP):
		var found := node as SaleCounter
		if found != null and found.business == shop:
			counter = found
			break
	var shape := counter.get_node_or_null(^"Shape") as CollisionShape3D if counter != null else null
	var box := shape.shape as BoxShape3D if shape != null else null
	if box != null:
		var xf := shape.global_transform
		var scale := xf.basis.get_scale()
		var half := box.size * 0.5
		var nx := maxi(1, int((box.size.x * scale.x - 0.2) / COUNTER_STEP))
		var nz := maxi(1, int((box.size.z * scale.z - 0.2) / COUNTER_STEP))
		for ix in nx:
			for iz in nz:
				var lx := -half.x + box.size.x * (ix + 0.5) / nx
				var lz := -half.z + box.size.z * (iz + 0.5) / nz
				var top := xf * Vector3(lx, half.y, lz)
				var base := xf * Vector3(lx, -half.y, lz)
				out.append(_surface(space, top, base.y - 0.3, base))
	else:
		var vendor := Stores.shop_vendor(shop)
		if vendor == null:
			return out
		var spot := Stores._vendor_spot(vendor)
		for dx: float in [-1.0, 0.0, 1.0]:
			for dz: float in [-0.5, 0.5]:
				var side := vendor.global_basis.x.normalized() * dx * COUNTER_STEP
				var fore := vendor.global_basis.z.normalized() * dz * COUNTER_STEP
				var at := spot + side + fore
				out.append(_surface(space, at + Vector3.UP * 1.6, at.y - 0.5,
					Vector3(at.x, vendor.global_position.y, at.z)))
	var from := global_position
	out.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return _flat(a, from) < _flat(b, from))
	return out


## The first floor under [param from] down to [param bottom_y] (world, props),
## else [param fallback].
func _surface(space: PhysicsDirectSpaceState3D, from: Vector3, bottom_y: float,
		fallback: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(from, Vector3(from.x, bottom_y, from.z), 1 | 16)
	q.exclude = [get_rid()]
	var hit := space.intersect_ray(q)
	return hit["position"] if not hit.is_empty() else fallback


# --------------------------------------------------------------------------
# Loot sheet (the basket as slots)
# --------------------------------------------------------------------------

func _queue_contents() -> void:
	if _contents_queued or not NetUtil.is_server(self):
		return
	_contents_queued = true
	_sync_contents.call_deferred()


func _tick_contents(delta: float) -> void:
	_refresh_left -= delta
	if _refresh_left > 0.0:
		return
	_refresh_left = CONTENTS_REFRESH
	if pushed_by != 0 or not _slot_bodies.is_empty():
		_sync_contents()


## Server: the mirror's slots follow the stored stacks (order kept; a new
## stack takes the first free slot).
func _sync_contents() -> void:
	_contents_queued = false
	if not NetUtil.is_server(self) or inventory == null or basket == null:
		return
	var stored := basket.stored_bodies()
	var bodies: Array = []
	bodies.resize(MAX_STACKS)
	for i in mini(_slot_bodies.size(), MAX_STACKS):
		var kept: Variant = _slot_bodies[i]
		if is_instance_valid(kept) and stored.has(kept):
			bodies[i] = kept
	for body: Variant in stored:
		if not (body is ItemPickup) or bodies.has(body):
			continue
		var free := bodies.find(null)
		if free < 0:
			break
		bodies[free] = body
	var rows: Array[Dictionary] = []
	for body: Variant in bodies:
		var pickup := body as ItemPickup
		if pickup == null or not is_instance_valid(pickup):
			rows.append({})
			continue
		var row := {"id": pickup.item_id, "count": maxi(1, pickup.count)}
		row.merge(pickup.slot_extra())
		rows.append(row)
	_slot_bodies = bodies
	if rows == inventory.slots:
		return
	inventory.slots.assign(rows)
	inventory.slot_count = rows.size()
	inventory._commit()


## Loot sheet (any peer in reach): slot [param index] across.
## [param from_container]: from the basket to the bag, else the other way.
func request_move(from_container: bool, index: int) -> void:
	if NetUtil.is_server(self):
		server_move(multiplayer.get_unique_id(), from_container, index)
	else:
		_rpc_move.rpc_id(NetUtil.SERVER_ID, from_container, index)


## Drags inside one sheet do nothing (the basket keeps its own order).
func request_exchange(from_container: bool, from_index: int, to_container: bool,
		_to_index: int) -> void:
	if from_container != to_container:
		request_move(from_container, from_index)


func request_loot_closed() -> void:
	pass


## MMB on a basket stack: nothing.
func allows_split(_peer: int) -> bool:
	return false


@rpc("any_peer", "call_remote", "reliable")
func _rpc_move(from_container: bool, index: int) -> void:
	if NetUtil.is_server(self):
		server_move(multiplayer.get_remote_sender_id(), from_container, index)


## Server: a paid stack from the basket into [param peer]'s bag, or a bag
## stack into the basket. Unpaid goods stay in the cart until paid for.
func server_move(peer: int, from_container: bool, index: int) -> void:
	var player := NetUtil.player_for_peer(peer)
	if player == null or player.is_dead() or player.inventory == null \
			or player.global_position.distance_to(global_position) > LOOT_REACH:
		return
	if from_container:
		if index < 0 or index >= _slot_bodies.size():
			return
		var pickup := _slot_bodies[index] as ItemPickup
		if pickup == null or not is_instance_valid(pickup) or not basket.holds(pickup):
			_sync_contents()
			return
		if pickup.unpaid != "":
			player._toast_owner(PAY_FIRST_TEXT, UIManager.ToastKind.WARN)
			return
		if pickup.server_pocket(player, true, true) <= 0:
			player._toast_owner("Pockets full.", UIManager.ToastKind.WARN)
		return
	var row := player.inventory.get_slot(index)
	if row.is_empty():
		return
	var id := StringName(row.get("id", &""))
	var count := int(row.get("count", 0))
	var item := ItemDB.get_item(id)
	if item == null or count <= 0 or item.is_carry_only():
		return
	if stack_count() >= MAX_STACKS:
		player._toast_owner(FULL_TEXT, UIManager.ToastKind.WARN)
		return
	var pickup := WorldRuntime.spawn_pickup(id, count, global_position + Vector3.UP * 1.3,
		Vector3.ZERO, -1, false) as ItemPickup
	if pickup == null:
		return
	var extra := row.duplicate(true)
	extra.erase("id")
	extra.erase("count")
	pickup.adopt_slot_extra(extra)
	if not server_stow(pickup, player):
		pickup.queue_free()
		player._toast_owner(FULL_TEXT, UIManager.ToastKind.WARN)
		return
	player.inventory.set_slot(index, &"", 0)


# --------------------------------------------------------------------------
# Save
# --------------------------------------------------------------------------

## Pose plus what is in the basket. Unpaid shop goods are not kept: after a
## load they are back on the shelf.
func to_save_state() -> Dictionary:
	var state := super.to_save_state()
	if basket != null:
		var rows := basket.to_save_array(true)
		if not rows.is_empty():
			state["cargo"] = rows
	return state


func apply_save_state(data: Variant) -> void:
	if NetUtil.is_server(self) and pushed_by != 0:
		_server_release(global_transform)
	super.apply_save_state(data)
	if typeof(data) != TYPE_DICTIONARY or basket == null or not NetUtil.is_server(self):
		return
	basket.clear_stowed()
	var rows: Variant = (data as Dictionary).get("cargo", [])
	if typeof(rows) == TYPE_ARRAY and not (rows as Array).is_empty():
		basket.restore_from_save(rows)


func _sender() -> Player:
	return NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
