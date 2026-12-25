class_name CarryController
extends Node

## Holding things in the hands, apart from the pockets. LMB on any loose
## item, scene clutter, stock box or shop shelf unit holds it as a physics
## prop, whatever the quick slot has selected (that item just hides until
## the hands are free again). Hands-only props (printers, money bags, clutter,
## unpaid goods) also come up with E, even with a weapon drawn: the weapon
## holsters by itself ([member _auto_holstered]) and is drawn again the
## moment the hands are free. Held, LMB / G throws, E sets it down or
## mounts it (printer on a rack, pan on a burner; an E prompt under the
## crosshair still wins, [method e_sets_down]), and RMB puts a pocketable,
## paid item in the bag. Pocketing from the floor is E on the pickup itself
## ([method ItemPickup.server_pocket]). The quick slot cannot change while
## the hands are full. A pan or pot selected in the quick slot also floats
## in the hands ([member Player.slot_proxy]); grabbing something puts that
## copy away. Food and drinks do not: they show in the first-person hand like
## any pocket item ([method Player.slot_food]). Dead bodies are dragged with
## F; they stay floppy (switched off for now: [constant BODY_DRAG_ENABLED]).
##
## A held prop is never frozen or teleported. The server steers it with
## velocity toward a point in front of the camera and turns it with the
## carrier's yaw, so it collides with walls, swings with the head, lags with
## its weight, and slips out of the hands if it gets wedged.
##
## A client's own hands are client-authoritative: its copy follows the hold
## point every rendered frame (swept against walls) and the pose streams to
## the server ([method _rpc_hold_pose]), which steers the real body after it.
## Letting go sends the final pose and hand velocity, the server starts the
## body from there, and the client's copy coasts until the server's stream
## takes over again ([method PhysicsUtil.begin_coast]).
##
## Money bags are the exception ([method rides_hand]): one in the hands is no
## physics prop at all. Its body is frozen without collision and pinned to
## the carrier on every peer ([method pin_to_hand], no pose traffic), the
## carrier sees a copy on the first-person `BagSocket`, everyone else sees it
## on the body's arms ([method CharacterVisual.set_carry_prop]). Thrown, set
## down or dropped it becomes a body again at a free spot in front of the eye
## ([method hand_release_pose]).

const GROUP := &"carryable"
## The one switch for dragging bodies ([F], [code]drag_body[/code]). Off for
## now: no grab (client or server), no "Drag" prompt part, no keybind row,
## and bodies stay searchable as before. Flip it back to bring dragging
## (corpses, downed crewmates) back as it was.
const BODY_DRAG_ENABLED := false
## Gap kept between the eye and the near side of a held prop.
const HOLD_GAP := 0.75
const HOLD_MIN := 0.85
const HOLD_MAX := 2.4
const THROW_SPEED := 9.5
const GRAB_RANGE := 3.4
const GRAB_SLACK := 2.2
const RAGDOLL_MASK := 2 | 4 | 8 | 16
## Velocity gain toward the hold point (1/s) and its top speed.
const FOLLOW_GAIN := 15.0
const FOLLOW_MAX_SPEED := 14.0
## How quickly the prop's velocity takes the steer, light vs heavy.
const RESPONSE_LIGHT := 30.0
const RESPONSE_HEAVY := 7.0
const HEAVY_MASS := 30.0
const TURN_GAIN := 11.0
const TURN_MAX_SPEED := 12.0
## Wedged this far from the hold point for this long: it slips out.
const SNAG_DISTANCE := 1.2
const SNAG_SECONDS := 0.5
## E "set down" keeps at most this much of the hand's speed.
const SET_DOWN_SPEED := 1.5
## The E press that grabbed a prop never also sets it down: E places are
## ignored this long after an E grab ([method e_place_blocked]).
const E_PLACE_GRACE_MSEC := 250
## Players ignore a prop's collision a little after it leaves someone's hands,
## so a box dropped at your feet does not punt you ([method except_released]).
const UNEXCEPT_DELAY := 0.6
## After that it is looked at again this often while someone still stands in
## it, or while its thrower could still run into it.
const UNEXCEPT_RECHECK := 0.15
## The thrower's own body stays clear of what they threw while it still moves
## this fast (m/s), for at most this long after the throw.
const THROWER_CLEAR_SPEED := 1.0
const THROWER_CLEAR_SECONDS := 3.0
## A player's capsule as a box round their feet, for "still stands in it".
const PLAYER_HALF_WIDTH := 0.4
const PLAYER_HEIGHT := 1.9
const PLAYER_FOOT_GAP := 0.08
## Meta on a prop: counts its releases, so only the latest one's checks run.
const RELEASE_META := &"_release_gen"
## Meta on a prop: the players (instance ids) whose bodies it is clear of
## right now ([method _set_clear]).
const CLEAR_META := &"_carry_clear"
## Meta on a prop, every peer: the peer whose hands it was last in (set by its
## `apply_carried`), for [method except_released] on a client.
const LAST_HANDS_META := &"_last_hands"
## Carrier client: how often its hold pose goes to the server.
const CLIENT_POSE_INTERVAL := 1.0 / 30.0
## Carrier client: how fast its copy chases the hold point (1/s), light vs
## heavy, and how fast it turns.
const CLIENT_RATE_LIGHT := 28.0
const CLIENT_RATE_HEAVY := 9.0
const CLIENT_TURN_RATE := 16.0
## Server: a client hold pose older than this is stale (the server steers
## by itself again), and one further than this from the carrier's eye is
## not believed.
const CLIENT_POSE_STALE_MSEC := 400
const CLIENT_POSE_REACH := 5.0
## Server: a client-driven body may chase its target this fast.
const CLIENT_FOLLOW_MAX_SPEED := 24.0
## Server: the release pose is taken when the body is this close to it and
## no wall stands between the two.
const CLIENT_RELEASE_SLACK := 2.5
## Carrier client: how long it waits for the spawn of a prop the server put
## in its hands.
const PENDING_HOLD_MSEC := 1500
## Meta on a prop: the peer whose body was last told it holds it
## ([method note_carrier]).
const TP_CARRIER_META := &"_tp_carrier"
## A bag in the hand ([method rides_hand]): its body rides this high above the
## carrier's feet, inside the capsule (it has no collision meanwhile).
const HAND_PIN_HEIGHT := 1.0
## Leaving the hand: spots tried from the old hold point back to the eye.
const HAND_RELEASE_STEPS := 6
## What a bag leaving the hand may not be set into, and what may not stand
## between the eye and it (walls, furniture, cars).
const HAND_SIGHT_MASK := 1 | 16 | 128
## Server: a remote carrier's own eye is believed for the release spot when it
## is this close to the eye the server has for them ([method _claim_hand_release]).
const HAND_CLAIM_REACH := 3.0
## Taking something into the hands ([method server_take_sound]): the pocket
## pickup's clip and loudness ([method Inventory._play_pickup]).
const TAKE_SOUND := &"item_pickup"
const TAKE_SOUND_DB := -8.0
## First-person bag: the camera socket it shows on, how far below it comes up
## from when grabbed, and its walk bob.
const FP_BAG_SOCKET := ^"BagSocket"
const FP_BAG_RAISE_SECONDS := 0.22
const FP_BAG_RAISE_DROP := 0.35
const FP_BAG_BOB := 0.012
const FP_BAG_BOB_RATE := 9.0
## How fast the walk bob fades in and out as the holder starts and stops (1/s).
const FP_BAG_BOB_EASE := 6.0
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

## What LMB would do with the thing under the crosshair.
enum Grab { NONE, HANDS, FULL }

var holding: Node

var _player: Player
var _ray: RayCast3D
## Server hold state for the prop in hand.
var _hold_basis: Basis = Basis.IDENTITY
var _last_target: Vector3 = Vector3.INF
var _snag := 0.0
## Server: the latest hold pose streamed by a remote carrier.
var _remote_pos := Vector3.ZERO
var _remote_rot := Quaternion.IDENTITY
var _remote_vel := Vector3.ZERO
var _remote_msec := -1
## Carrier client: the copy it is driving and its hold state.
var _client_prop: RigidBody3D
var _client_hold_basis := Basis.IDENTITY
var _client_last_pos := Vector3.ZERO
var _client_vel := Vector3.ZERO
var _client_send_left := 0.0
## Carrier client: a prop the server put in the hands whose spawn has not
## arrived yet.
var _pending_hold := NodePath()
var _pending_hold_until := 0
## Server: this hold put the drawn weapon away by itself, so letting go draws
## it again. The carrier client keeps its own copy for the prediction.
var _auto_holstered := false
## Server: the last shelf pile line told and when it may repeat.
var _stack_told := ""
var _stack_told_until := 0
## Carrier: when E last grabbed something ([constant E_PLACE_GRACE_MSEC]).
var _e_grab_msec := -100000
## Server, a bag in the hand: the carrier's eye and aim on the last tick they
## stood on their feet (a death, a ragdoll or a car seat drops it from there).
var _hand_eye := Vector3.INF
var _hand_aim := Vector3.FORWARD
## Server, a remote carrier letting a bag out of the hand: their own eye and
## body velocity at that moment ([method _claim_hand_release]), INF when there
## is none to use.
var _claim_eye := Vector3.INF
var _claim_vel := Vector3.ZERO
## Local carrier: the bag whose model shows on the first-person socket, that
## copy, the socket and its rest pose.
var _fp_bag_of: ItemPickup
var _fp_bag: Node3D
var _fp_socket: Node3D
var _fp_socket_rest := Vector3.ZERO
var _fp_bag_raise := 0.0
var _fp_bag_phase := 0.0
var _fp_bag_amp := 0.0


func _ready() -> void:
	_player = get_parent() as Player
	set_physics_process(false)
	set_process(false)


func set_local(value: bool) -> void:
	if _player != null:
		_ray = _player.interact_ray
	var server := _player != null and NetUtil.is_server(_player)
	set_physics_process(value or server)
	# The local carrier: its own copy of a held prop (clients) and the bag on
	# the first-person socket (host too).
	set_process(value)
	# The copy on the socket is only kept up by [method _sync_hand_view] in
	# [method _process]. A death turns that off in the same frame the server
	# drops the bag, so the copy stayed on the camera through the death cam
	# and the respawn. Off: the copy goes now; back on: it is rebuilt from what
	# the hands hold then (nothing after a death).
	if not value or not holds_in_hand():
		_drop_fp_bag()


func is_carrying() -> bool:
	return is_instance_valid(holding)


func would_grab() -> bool:
	if is_carrying() or _hands_hold_weapon():
		return false
	var body := _find_carryable()
	return body != null and not _is_body(body)


func carry_label() -> String:
	if not is_carrying():
		return ""
	if holding.has_method("carry_display_name"):
		return String(holding.call("carry_display_name"))
	return holding.name.replace("Prop_", "").replace("_", " ")


## Item definition of the pickup in the hands (null for clutter and bodies).
func holding_item() -> ItemData:
	# Freed in the hands (banked, despawned): casting it would error.
	if not is_instance_valid(holding):
		return null
	var pickup := holding as ItemPickup
	if pickup == null or not is_instance_valid(pickup):
		return null
	return ItemDB.get_item(pickup.item_id)


## A pan or pot floating in the hands out of the selected quick slot
## ([member ItemPickup.hand_proxy]): LMB / G throws, RMB sets down (E too
## where it mounts).
func is_holding_proxy() -> bool:
	if not is_instance_valid(holding):
		return false
	var pickup := holding as ItemPickup
	return pickup != null and is_instance_valid(pickup) and pickup.is_hand_proxy()


## Carrier client switching quick slots: the pan floating out of the old
## slot goes back in the pocket on the server (which frees it), so it stops
## showing here now instead of a round-trip later.
func put_away_proxy_locally(selected_id: StringName) -> void:
	if _player == null or NetUtil.is_server(_player) or not is_holding_proxy():
		return
	var proxy := holding as ItemPickup
	if proxy.item_id == selected_id:
		return
	holding = null
	_set_client_prop(null)
	proxy.visible = false


## Local G (LMB for a quick-slot pan) with something in the hands: throw it.
func request_throw() -> void:
	if _player == null or not is_carrying():
		return
	_request_throw()


## Local LMB with a hands-only prop: throw it. Returns true when used.
## A quick-slot pan goes through the player's own use path.
func handle_use() -> bool:
	if _player == null or not _player.is_local:
		return false
	if _player.is_ragdolling() or not UIManager.gameplay_has_focus():
		return false
	if is_holding_proxy() or not is_carrying() or is_dragging_body():
		return false
	_request_throw()
	return true


## True while a prop held with LMB (not a quick-slot proxy, not a body)
## fills the hands.
func holds_hands_only() -> bool:
	return is_carrying() and not is_holding_proxy() and not is_dragging_body()


## The first-person arms take the carry pose ([ArmsViewmodel]): a prop held
## with LMB. A quick-slot pan floats without arms, and food in the hand
## ([method Player.slot_food]) is no held prop at all.
func shows_carry_arms() -> bool:
	return holds_hands_only() and not rides_hand(holding)


## A hands-only prop that rides the carrier's hand instead of floating in
## front of them as a physics prop: money bags.
static func rides_hand(body: Node) -> bool:
	if not is_instance_valid(body):
		return false
	var pickup := body as ItemPickup
	return pickup != null and is_instance_valid(pickup) and pickup.is_money_bag() 		and not pickup.is_hand_proxy()


## True while a money bag is in the hand ([method rides_hand]).
func holds_in_hand() -> bool:
	return holds_hands_only() and rides_hand(holding)


## HUD title of what the hands hold: "Holding Money Bag  $4,200" for a bag in
## the hand, else the prop's name.
func hud_title() -> String:
	if holds_in_hand():
		return "Holding %s" % carry_label()
	return carry_label()


## Every peer, from a prop's carried state ([method WorldProp.apply_carried],
## [method ItemPickup.apply_carried] and their pose stream, so late joiners
## too): tells the carrier's body which prop is in its hands, for the
## third-person carry pose ([method CharacterVisual.set_carry_prop]). Only a
## hands carry counts (a quick-slot pan floats on its own). Cheap when nothing
## changed: one meta read.
static func note_carrier(prop: Node3D, peer: int) -> void:
	if prop == null or not prop.is_inside_tree():
		return
	var pickup := prop as ItemPickup
	if pickup != null and pickup.is_hand_proxy():
		peer = 0
	var was := int(prop.get_meta(TP_CARRIER_META, 0))
	if was == peer:
		return
	if was != 0:
		prop.remove_meta(TP_CARRIER_META)
		var old := NetUtil.player_for_peer(was)
		if old != null:
			old.note_carried_prop(prop, false)
	if peer == 0:
		return
	var carrier := NetUtil.player_for_peer(peer)
	if carrier == null:
		# Not spawned here yet: the next pose tries again.
		return
	prop.set_meta(TP_CARRIER_META, peer)
	carrier.note_carried_prop(prop, true)


## Every peer, [param player] dying, going down or respawning: their body lets
## go of whatever it showed in its hands (the third-person carry pose and the
## prop drawn on its arms), whatever order the server's drop arrives in. The
## carrier mark on the prop goes with it, so [method note_carrier] starts
## clean on the next real hold.
static func release_body_carry(player: Player) -> void:
	if player == null or player.character == null:
		return
	var prop := player.character.carry_prop()
	if prop != null and int(prop.get_meta(TP_CARRIER_META, 0)) == player.peer_id:
		prop.remove_meta(TP_CARRIER_META)
	# A no-op when nothing is set (a freed prop still clears the hook).
	player.character.set_carry_prop(null)


## True when RMB would put the prop in the hands into the pockets.
func can_pocket_held() -> bool:
	if not holds_hands_only():
		return false
	var pickup := holding as ItemPickup
	return pickup != null and pickup.can_pocket()


## Local RMB with a pocketable, paid prop in the hands: put it in the bag.
## False when there is nothing to pocket.
func request_pocket() -> bool:
	if _player == null or not _player.is_local or not can_pocket_held():
		return false
	if NetUtil.is_server(_player):
		server_pocket_held()
	else:
		_rpc_pocket.rpc_id(1)
	return true


@rpc("any_peer", "call_remote", "reliable")
func _rpc_pocket() -> void:
	if not NetUtil.is_server(_player) or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	server_pocket_held()


## Server: the held pickup flies into the bag (RMB, or paying a vendor with
## it in the hands, [method Stores.bag_paid_goods]). A stack that only partly
## fits stays in the hands with the rest. Returns the units that went in;
## [param quiet] skips the "Pockets full." toast (the caller has its own).
func server_pocket_held(quiet: bool = false) -> int:
	if not can_pocket_held():
		return 0
	var pickup := holding as ItemPickup
	var whole := pickup.count
	var taken := pickup.server_pocket(_player)
	if taken <= 0:
		if not quiet:
			_tell_owner("Pockets full.")
		return 0
	if taken < whole:
		return taken
	holding = null
	_clear_remote_pose()
	if pickup.has_meta(&"carrier_peer"):
		pickup.remove_meta(&"carrier_peer")
	_end_hold(pickup)
	_notify_hand(false)
	_sync_holding_to_owner()
	return taken


# --------------------------------------------------------------------------
# Grabbing (LMB / RMB)
# --------------------------------------------------------------------------

## What grabbing [param target] would do for this player right now.
func grab_verdict(target: Node) -> int:
	if _player == null or target == null or not is_instance_valid(target):
		return Grab.NONE
	if _is_body(target):
		return Grab.NONE
	# Both hands on a shopping cart: only shelf goods, and they go in the cart.
	if _player.is_pushing_cart() and not (target is ShelfSocket):
		return Grab.NONE
	if target is ItemPickup:
		var pickup := target as ItemPickup
		if pickup.is_hand_proxy() or pickup.net_carried_by != 0 or pickup == holding:
			return Grab.NONE
	elif target is ShelfSocket:
		if not (target as ShelfSocket).is_stocked():
			return Grab.NONE
	elif not _is_grabbable(target):
		return Grab.NONE
	# Whatever the quick slot holds hides while the hands are busy, a drawn
	# weapon included (it holsters itself); only another held prop keeps them
	# full. A pan floating out of the quick slot is put away by the grab.
	if holds_hands_only() or is_dragging_body():
		return Grab.FULL
	return Grab.HANDS


## Prompt line for a grabbable [param target], e.g. "Hold Sheet Metal" or
## "Hands full".
static func grab_prompt(player: Player, target: Node, label: String) -> String:
	if player == null or player.carry == null:
		return "Hold %s" % label
	if player.carry.grab_verdict(target) == Grab.FULL:
		return "%s  ·  hands full" % label
	return "Hold %s" % label


## True when LMB would hold a loose prop: a drawn weapon keeps LMB for itself
## (fire, swing), so prompts drop their "[LMB] Hold" part then.
static func lmb_grabs(player: Player) -> bool:
	return player == null or player.carry == null or not player.carry._hands_hold_weapon()


## Local LMB: hold whatever is under the crosshair in the hands. False when
## there is nothing to hold, the hands are full or a weapon is drawn (LMB
## fires it), so the click falls through to the held item (eat, shoot,
## throw, place).
func try_grab() -> bool:
	if _player == null or not _player.is_local or _player.is_ragdolling():
		return false
	if not UIManager.gameplay_has_focus() or _hands_hold_weapon():
		return false
	var target := _find_grab_target()
	if grab_verdict(target) != Grab.HANDS:
		return false
	if target is ShelfSocket:
		if NetUtil.is_server(_player):
			server_take_shelf(target as ShelfSocket)
		else:
			_rpc_take_shelf.rpc_id(1, target.get_path())
		return true
	_request_grab(target)
	return true


## The hands-only prop E would hold right now: the focused prompt's host when
## it answers [code]grabs_with_e()[/code] ([method ItemPickup.grabs_with_e],
## [method WorldProp.grabs_with_e]), else null.
func e_grab_target() -> Node:
	if _player == null or _player.interaction == null or _player.is_pushing_cart():
		return null
	var focused: Interactable = _player.interaction.focused
	if focused == null or not is_instance_valid(focused):
		return null
	var host := focused.get_parent()
	if host == null or not host.has_method(&"grabs_with_e") or not bool(host.call(&"grabs_with_e")):
		return null
	return host if _is_grabbable(host) and _in_range(host) else null


## Local E on a hands-only prop: hold it, whatever the quick slot has in hand.
## A drawn weapon holsters itself now (predicted here, decided by the server)
## and comes back when the prop leaves the hands. False when the hands are
## full or [param target] can't be held.
func try_grab_with_e(target: Node) -> bool:
	if _player == null or not _player.is_local or _player.is_ragdolling():
		return false
	if target == null or not UIManager.gameplay_has_focus():
		return false
	if grab_verdict(target) != Grab.HANDS:
		return false
	if _drawn_holsterable() and not NetUtil.is_server(_player):
		_auto_holstered = true
		_player.weapon_holstered = true
	_e_grab_msec = Time.get_ticks_msec()
	_request_grab(target)
	return true


## Local: true right after an E grab, so the same press (or a bounce of it)
## cannot set the prop straight back down.
func e_place_blocked() -> bool:
	return Time.get_ticks_msec() - _e_grab_msec < E_PLACE_GRACE_MSEC


## Local: true when E would set the prop in the hands down: the hands hold a
## prop (not a quick-slot item, not a body) and no E prompt is under the
## crosshair. Another hands-only prop there does not count (the hands are
## full), nor does the held prop's own volume. Mounting is checked first by
## the caller ([method BuildController.handle_carried_place]).
func e_sets_down() -> bool:
	if not holds_hands_only() or _player == null or _player.interaction == null:
		return false
	var focused: Interactable = _player.interaction.focused
	if focused == null or not is_instance_valid(focused) or not focused.uses_interact_key():
		return true
	var host := focused.get_parent()
	if host == holding:
		return true
	if host != null and host.is_in_group(GROUP):
		# A loose or stored prop: E pockets it, unless it is hands-only.
		return host.has_method(&"grabs_with_e") and bool(host.call(&"grabs_with_e"))
	# The container's own E (shut the drawer, close the trunk, get in) gives
	# way while the aim is inside its open space: E puts the prop in there.
	return aims_into_open_storage()


## Local: the crosshair ends inside an open [StorageVolume] (open drawer,
## cabinet or fridge shelf, trunk, van bay, pan) within reach.
func aims_into_open_storage() -> bool:
	if _player == null or _player.camera == null or not _player.is_inside_tree():
		return false
	var from := _player.aim_origin()
	var to := from + _player.aim_direction() * Player.STASH_REACH
	var q := PhysicsRayQueryParameters3D.create(from, to, 1 | 16 | 128 | StorageVolume.LAYER)
	q.exclude = [_player.get_rid()]
	if holding is CollisionObject3D:
		q.exclude.append((holding as CollisionObject3D).get_rid())
	var hit := _player.get_world_3d().direct_space_state.intersect_ray(q)
	var point: Vector3 = hit["position"] if not hit.is_empty() else to
	for node: Node in get_tree().get_nodes_in_group(StorageVolume.GROUP):
		var vol := node as StorageVolume
		if vol == null or not vol.is_inside_tree():
			continue
		var half := vol.size * 0.5 + Vector3.ONE * Player.STASH_SLACK
		if vol.global_position.distance_squared_to(point) > half.length_squared():
			continue
		var local := vol.to_local(point)
		if absf(local.x) > half.x or absf(local.y) > half.y or absf(local.z) > half.z:
			continue
		if vol.is_open():
			return true
	return false


func _find_grab_target() -> Node:
	if _player.interaction != null and is_instance_valid(_player.interaction.focused):
		var host := _player.interaction.focused.get_parent()
		if host is ShelfSocket:
			return host
		if host != null and _is_grabbable(host) and _in_range(host):
			return host
	var body := _body_from(_aim_collider())
	if body != null and not _is_body(body):
		return body
	return null


@rpc("any_peer", "call_remote", "reliable")
func _rpc_take_shelf(path: NodePath) -> void:
	if not NetUtil.is_server(_player) or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	var socket := get_node_or_null(path) as ShelfSocket
	if socket != null:
		server_take_shelf(socket)


## Server: a shop shelf unit comes off into the hands (unpaid unless the crew
## owns the shop). It only goes in the pockets once it is paid for.
func server_take_shelf(socket: ShelfSocket) -> void:
	if _player.is_dead() or _player.is_ragdolling() or _player.is_in_vehicle():
		return
	if grab_verdict(socket) != Grab.HANDS:
		_sync_holding_to_owner()
		return
	# Pushing a shopping cart: the unit goes straight into its basket.
	if _player.is_pushing_cart():
		_player.cart.server_take_shelf(socket, _player)
		return
	socket.server_take(_player)


# --------------------------------------------------------------------------
# Shelf piles (wheel)
# --------------------------------------------------------------------------

## True while the hands hold a pile off a shop shelf that the wheel can grow
## or shrink ([method ItemPickup.is_shelf_stack]).
func holds_shelf_stack() -> bool:
	if not holds_hands_only():
		return false
	var pickup := holding as ItemPickup
	return pickup != null and pickup.is_shelf_stack() and pickup.stack_cap() > 1


## Local wheel with a shelf pile in the hands: [param step] 1 takes one more
## grab off the shelf onto it, -1 puts one back (never below one). The
## server decides; the pile on every peer follows its count. False when the
## hands hold no shelf pile (the wheel does what it normally does).
func request_stack(step: int) -> bool:
	if _player == null or not _player.is_local or not holds_shelf_stack():
		return false
	if not UIManager.gameplay_has_focus():
		return false
	if NetUtil.is_server(_player):
		server_stack(step)
	else:
		_rpc_stack.rpc_id(NetUtil.SERVER_ID, step)
	return true


@rpc("any_peer", "call_remote", "reliable")
func _rpc_stack(step: int) -> void:
	if not NetUtil.is_server(_player) or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	server_stack(step)


## Server: grow ([param step] > 0) or shrink the pile in the hands by one
## grab, off / back onto the nearest shelf block of that product in reach
## ([method StoreShelf.stack_socket]). Unpaid piles come off the vendor's
## shelves, free ones off the crew's own. True when the count changed.
func server_stack(step: int) -> bool:
	if _player == null or not NetUtil.is_server(_player) or step == 0 or not holds_shelf_stack():
		return false
	if _player.is_dead() or _player.is_ragdolling() or _player.is_in_vehicle():
		return false
	var pile := holding as ItemPickup
	var per := maxi(pile.stack_per, 1)
	var came_from: ShelfSocket = null
	if pile.has_meta(StoreShelf.STACK_SOCKET_META):
		came_from = get_node_or_null(pile.get_meta(StoreShelf.STACK_SOCKET_META)) as ShelfSocket
	var at := _player.global_position
	if step > 0:
		if pile.stack_copies() >= pile.stack_cap():
			_tell_stack("Can't carry more.")
			return false
		var socket := StoreShelf.stack_socket(get_tree(), pile.item_id, pile.unpaid, per, at, true, came_from)
		if socket == null:
			var near := StoreShelf.stack_socket(get_tree(), pile.item_id, pile.unpaid, per, at, false, came_from)
			_tell_stack("None left." if near != null else "Too far from the shelf.")
			return false
		socket.shelf.server_take_unit(socket.index, false)
		server_take_sound()
		pile.server_set_count(pile.count + per)
		pile.set_meta(StoreShelf.STACK_SOCKET_META, socket.get_path())
		return true
	if pile.stack_copies() <= 1:
		return false
	var back := StoreShelf.stack_socket(get_tree(), pile.item_id, pile.unpaid, per, at, false, came_from)
	if back == null:
		_tell_stack("Too far from the shelf.")
		return false
	back.shelf.server_return_unit(back.index)
	pile.server_set_count(pile.count - per)
	return true


## True when RMB would put the goods in the hands back on their shop shelf:
## a pile taken off a vendor's sale shelf and not paid for (nor stolen: both
## clear the tag). Every peer.
func can_put_back_held() -> bool:
	if not holds_hands_only():
		return false
	var pile := holding as ItemPickup
	return pile != null and pile.unpaid != "" and pile.stack_per > 0


## Local RMB with unpaid shelf goods in the hands: the whole pile goes back on
## the shelf. False when the hands hold nothing of the kind.
func request_put_back() -> bool:
	if _player == null or not _player.is_local or not can_put_back_held():
		return false
	if NetUtil.is_server(_player):
		server_put_back()
	else:
		_rpc_put_back.rpc_id(NetUtil.SERVER_ID)
	return true


@rpc("any_peer", "call_remote", "reliable")
func _rpc_put_back() -> void:
	if not NetUtil.is_server(_player) or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	server_put_back()


## Server: the unpaid pile in the hands leaves them and its grabs go back on
## the block it came from ([constant StoreShelf.STACK_SOCKET_META]), wherever
## the player stands; a shelf that is gone hands over to another block of the
## same product in that shop. The pile is freed here and only here, so a
## repeated request finds empty hands. True when it went back.
func server_put_back() -> bool:
	if _player == null or not NetUtil.is_server(_player) or not can_put_back_held():
		return false
	if _player.is_dead() or _player.is_ragdolling():
		return false
	var pile := holding as ItemPickup
	var per := maxi(pile.stack_per, 1)
	var back: ShelfSocket = null
	if pile.has_meta(StoreShelf.STACK_SOCKET_META):
		back = get_node_or_null(pile.get_meta(StoreShelf.STACK_SOCKET_META)) as ShelfSocket
	# Still the same vendor's block of the same product (the shop may have
	# been bought, or the shelf restocked with something else, since).
	if back != null and (back.shelf == null or back.shelf.is_retired() or back.stock_item() != pile.item_id
			or back.count != per or back.shelf.unpaid_tag() != pile.unpaid):
		back = null
	if back == null:
		back = StoreShelf.stack_socket(get_tree(), pile.item_id, pile.unpaid, per,
			_player.global_position, false, null, INF)
	if back == null:
		_tell_stack("No shelf to put it back on.")
		return false
	var grabs := pile.stack_copies()
	take_holding()
	back.shelf.server_return_unit(back.index, grabs)
	pile.queue_free()
	return true


## [method _tell_owner], at most once a second per line (the wheel repeats).
func _tell_stack(text: String) -> void:
	var now := Time.get_ticks_msec()
	if text == _stack_told and now < _stack_told_until:
		return
	_stack_told = text
	_stack_told_until = now + 1000
	_tell_owner(text)


## Local [F]. Bodies only: dead NPCs and players ([method Npc.can_carry_ragdoll]).
func try_grab_ragdoll() -> bool:
	if not BODY_DRAG_ENABLED:
		return false
	if _player == null or not _player.is_local or is_carrying():
		return false
	if not UIManager.gameplay_has_focus() or _player.is_ragdolling():
		return false
	var body := _find_carryable()
	if body == null or not _is_body(body):
		return false
	if _hands_hold_weapon():
		UIManager.toast("Holster your gun first.", UIManager.ToastKind.WARN, 2.0)
		return false
	_request_grab(body)
	return true


func is_dragging_body() -> bool:
	return is_carrying() and _is_body(holding)


## Local [F] while dragging, or E with a prop: let go without throwing.
func request_release() -> void:
	if _player == null or not is_carrying():
		return
	if NetUtil.is_server(_player):
		_server_drop(false, true)
		return
	var body := holding
	holding = null
	var pose := _client_pose_of(body)
	if is_instance_valid(body) and body.has_method("apply_carried"):
		body.call("apply_carried", false)
	if pose.is_empty():
		_predict_hand_release(body, false, _player.aim_direction())
		# A bag out of the hand: the eye and body velocity it left from.
		var from_hand := rides_hand(body)
		_rpc_release.rpc_id(1, _player.aim_origin() if from_hand else Vector3.INF, Quaternion.IDENTITY,
			_player.velocity if from_hand else Vector3.ZERO)
		return
	var vel: Vector3 = pose[2]
	PhysicsUtil.begin_coast(body as Node3D, vel.limit_length(SET_DOWN_SPEED))
	_rpc_release.rpc_id(1, pose[0], pose[1], vel)


## Local E with a prop in hand (RMB for a quick-slot item): set it down
## gently where it is.
func request_set_down() -> bool:
	if _player == null or not is_carrying() or is_dragging_body():
		return false
	request_release()
	return true


## [param pos] / [param rot] / [param vel]: where the carrier's own copy was
## when they let go (INF when it was a body or nothing they drove). For a bag
## out of the hand: the carrier's eye and body velocity
## ([method _claim_hand_release]).
@rpc("any_peer", "call_remote", "reliable")
func _rpc_release(pos: Vector3 = Vector3.INF, rot: Quaternion = Quaternion.IDENTITY,
		vel: Vector3 = Vector3.ZERO) -> void:
	if not NetUtil.is_server(_player) or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	_claim_hand_release(pos, vel)
	_adopt_client_pose(pos, rot, vel)
	_server_drop(false, true)


func _is_body(node: Node) -> bool:
	return node != null and node.has_method("can_carry_ragdoll")


func force_drop() -> void:
	if _player != null and NetUtil.is_server(_player):
		_server_drop(false)


## Server: hand [param body] straight to this player (a printer coming off a
## rack, a stack pulled out of the pockets). False when the hands are busy.
func server_hand(body: Node, quiet: bool = false) -> bool:
	if _player == null or not NetUtil.is_server(_player) or holds_hands_only() or is_dragging_body():
		return false
	if body == null or not _is_grabbable(body):
		return false
	_server_grab(body, true, quiet)
	return holding == body


## Server: take the prop out of the hands without dropping it (a rack or a
## dry rack is about to consume it).
func take_holding() -> Node:
	if _player == null or not NetUtil.is_server(_player) or not is_carrying():
		return null
	var body := holding
	holding = null
	_clear_remote_pose()
	if is_instance_valid(body) and body.has_meta(&"carrier_peer"):
		body.remove_meta(&"carrier_peer")
	var from_hand := rides_hand(body)
	_end_hold(body)
	_set_carried(body, false)
	if from_hand:
		_place_out_of_hand(body as RigidBody3D, true)
	_notify_hand(false)
	_sync_holding_to_owner()
	return body


func _physics_process(delta: float) -> void:
	if not is_carrying():
		holding = null
		if _auto_holstered and _player != null and NetUtil.is_server(_player):
			# The prop went away in the hands (a bag delivered, a printer freed).
			_redraw_auto_holstered()
		return
	if _player == null or not NetUtil.is_server(_player):
		return
	if holding.has_meta(&"carrier_peer") \
			and int(holding.get_meta(&"carrier_peer")) != _player.peer_id:
		holding = null
		return
	if _is_body(holding) and holding.has_method(&"is_dead") and not bool(holding.call(&"is_dead")):
		_server_drop(false)
		return
	if _player.is_dead() or _player.is_ragdolling() or _player.is_in_vehicle():
		_server_drop(false)
		return
	if rides_hand(holding):
		# No steering, no snag, no pose stream: every peer pins the bag's body
		# to the carrier itself ([method pin_to_hand]).
		_hand_eye = _player.aim_origin()
		_hand_aim = _player.aim_direction()
		return
	_move_held(delta)
	if is_carrying():
		_publish_held_pose()


func _move_held(delta: float) -> void:
	var prop := holding as RigidBody3D
	if prop == null:
		if holding.has_method("drag_carried_to"):
			holding.call("drag_carried_to", drag_point_for(_player, holding), delta)
		return
	var heavy := clampf(prop.mass / HEAVY_MASS, 0.0, 1.0)
	var target := hold_point_for(_player, prop)
	var goal := Basis(Vector3.UP, _view_yaw()) * _hold_basis
	var hand_velocity := Vector3.ZERO
	var top_speed := FOLLOW_MAX_SPEED * lerpf(1.0, 0.55, heavy)
	var response := lerpf(RESPONSE_LIGHT, RESPONSE_HEAVY, heavy)
	var age := Time.get_ticks_msec() - _remote_msec
	if _remote_msec >= 0 and age <= CLIENT_POSE_STALE_MSEC \
			and _remote_pos.distance_to(_player.aim_origin()) <= CLIENT_POSE_REACH:
		# The carrier's own copy leads: it already carries the weight lag,
		# so the body tracks it tightly instead of lagging a second time.
		target = _remote_pos + _remote_vel * minf(age * 0.001, 0.1)
		goal = Basis(_remote_rot)
		hand_velocity = _remote_vel
		top_speed = CLIENT_FOLLOW_MAX_SPEED
		response = RESPONSE_LIGHT
		_last_target = Vector3.INF
	else:
		# Feed the hand's own motion forward so walking does not leave it behind.
		if _last_target != Vector3.INF and delta > 0.0:
			hand_velocity = (target - _last_target) / delta
		_last_target = target
	var error := target - prop.global_position
	var want := (hand_velocity.limit_length(top_speed) + error * FOLLOW_GAIN).limit_length(top_speed)
	var take := 1.0 - exp(-response * delta)
	prop.linear_velocity = prop.linear_velocity.lerp(want, take)
	if not prop.lock_rotation:
		var spin := _turn_toward(prop.global_basis.orthonormalized(), goal.orthonormalized())
		prop.angular_velocity = prop.angular_velocity.lerp(spin, take)
	if error.length() > SNAG_DISTANCE:
		_snag += delta
		if _snag >= SNAG_SECONDS:
			_server_drop(false)
	else:
		_snag = 0.0


func _turn_toward(now: Basis, goal: Basis) -> Vector3:
	var q := (goal * now.inverse()).get_rotation_quaternion()
	if q.w < 0.0:
		q = -q
	var angle := q.get_angle()
	if angle < 0.002:
		return Vector3.ZERO
	return (q.get_axis().normalized() * angle * TURN_GAIN).limit_length(TURN_MAX_SPEED)


func _view_yaw() -> float:
	var dir := _player.aim_direction()
	return atan2(-dir.x, -dir.z)


# --------------------------------------------------------------------------
# Client-authoritative hands
# --------------------------------------------------------------------------

## Carrier client, every rendered frame: drive its own copy of the held prop
## (so it stays glued to the view) and stream the pose to the server.
func _process(delta: float) -> void:
	if _player == null or not _player.is_local:
		return
	if not NetUtil.is_server(_player):
		_resolve_pending_hold()
		_client_hold(delta)
	_sync_hand_view(delta)


## The prop this client drives itself: a loose prop in its own hands, not a
## dragged body and not one still pinned in a container here (that waits
## for the server's detach).
func _client_driven_prop() -> RigidBody3D:
	if not is_carrying():
		return null
	var prop := holding as RigidBody3D
	if prop == null or not prop.is_in_group(GROUP) or not prop.is_inside_tree():
		return null
	if prop.has_meta(&"cargo_hold") and is_instance_valid(prop.get_meta(&"cargo_hold")):
		return null
	if rides_hand(prop):
		# A bag in the hand: pinned to the body, never swept or streamed.
		return null
	return prop


func _client_hold(delta: float) -> void:
	var prop := _client_driven_prop()
	if prop != _client_prop:
		_set_client_prop(prop)
		if prop != null:
			_client_hold_basis = Basis(Vector3.UP, _view_yaw()).inverse() * prop.global_basis.orthonormalized()
			_client_last_pos = prop.global_position
			_client_vel = Vector3.ZERO
			_client_send_left = 0.0
			PhysicsUtil.end_coast(prop)
	if prop == null or delta <= 0.0:
		return
	var heavy := clampf(prop.mass / HEAVY_MASS, 0.0, 1.0)
	var target := PhysicsUtil.swept_hold(prop, _player, hold_point_for(_player, prop))
	var weight := 1.0 - exp(-lerpf(CLIENT_RATE_LIGHT, CLIENT_RATE_HEAVY, heavy) * delta)
	var pos := prop.global_position.lerp(target, weight)
	var now := prop.global_basis
	var scale := now.get_scale()
	var turn := now.orthonormalized().get_rotation_quaternion()
	if not prop.lock_rotation:
		var goal := (Basis(Vector3.UP, _view_yaw()) * _client_hold_basis).orthonormalized()
		var rate := 1.0 - exp(-CLIENT_TURN_RATE * lerpf(1.0, 0.5, heavy) * delta)
		var turned := turn.slerp(goal.get_rotation_quaternion(), rate)
		# A box turned beside a wall would dig its corners in (the server body
		# cannot): hold the old heading until there is room.
		if not PhysicsUtil.hold_blocked_at(prop, _player,
				Transform3D(Basis(turned) * Basis.from_scale(scale), pos)):
			turn = turned
	prop.global_transform = Transform3D(Basis(turn) * Basis.from_scale(scale), pos)
	# The server only sees the copy at the send rate; keep a smoothed hand
	# velocity for it to lead with, and for the throw.
	# A zero-length frame (uncapped frame rates can hand one over) must not
	# turn the hand velocity into NaN: it is sent to the host and fed to
	# the physics body there.
	if delta > 0.00001:
		var step := (pos - _client_last_pos) / delta
		_client_vel = _client_vel.lerp(step, 1.0 - exp(-20.0 * delta))
	_client_last_pos = pos
	_client_send_left -= delta
	if _client_send_left <= 0.0 and multiplayer.multiplayer_peer != null:
		_client_send_left = CLIENT_POSE_INTERVAL
		_rpc_hold_pose.rpc_id(NetUtil.SERVER_ID, pos, turn, _client_vel)


## The copy this client drives moves every rendered frame: drawn as set while
## it is in the hands, interpolated again (from where it is) once let go.
func _set_client_prop(prop: RigidBody3D) -> void:
	if is_instance_valid(_client_prop) and _client_prop != prop:
		PhysicsUtil.set_render_driven(_client_prop, false)
	_client_prop = prop
	if prop != null:
		PhysicsUtil.set_render_driven(prop, true)


## [pos, rotation, hand velocity] of the copy this client drives, or [] when
## it drives nothing (a body, a prop still pinned in storage).
func _client_pose_of(body: Node) -> Array:
	if body == null or body != _client_prop or not is_instance_valid(body):
		return []
	var prop := body as RigidBody3D
	_set_client_prop(null)
	return [prop.global_position, prop.global_basis.orthonormalized().get_rotation_quaternion(), _client_vel]


## Server: the carrier's latest hold pose.
@rpc("any_peer", "call_remote", "unreliable_ordered")
func _rpc_hold_pose(pos: Vector3, rot: Quaternion, vel: Vector3) -> void:
	if not NetUtil.is_server(_player) or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	if not (holding is RigidBody3D) or rides_hand(holding):
		return
	# Never a NaN / inf from a client into the body's velocity.
	if not pos.is_finite() or not rot.is_finite() or not vel.is_finite():
		return
	_remote_pos = pos
	_remote_rot = rot.normalized()
	_remote_vel = vel.limit_length(CLIENT_FOLLOW_MAX_SPEED)
	_remote_msec = Time.get_ticks_msec()


## Server, as a client lets go: start the body where that client saw it, so
## it leaves their hands from the spot on their screen. Ignored when it is
## too far from the real body or a wall stands between the two.
func _adopt_client_pose(pos: Vector3, rot: Quaternion, vel: Vector3) -> void:
	var prop := holding as RigidBody3D
	if prop == null or not is_instance_valid(prop) or not pos.is_finite():
		return
	if rides_hand(prop):
		# The server finds the spot itself ([method hand_release_pose]).
		return
	if pos.distance_to(prop.global_position) > CLIENT_RELEASE_SLACK \
			or pos.distance_to(_player.aim_origin()) > CLIENT_POSE_REACH:
		return
	var params := PhysicsRayQueryParameters3D.create(prop.global_position, pos, 1)
	params.exclude = [prop.get_rid(), _player.get_rid()]
	if not _player.get_world_3d().direct_space_state.intersect_ray(params).is_empty():
		return
	var basis := prop.global_basis
	if not prop.lock_rotation:
		basis = Basis(rot.normalized()) * Basis.from_scale(basis.get_scale())
	prop.global_transform = Transform3D(basis, pos)
	prop.linear_velocity = vel.limit_length(CLIENT_FOLLOW_MAX_SPEED)
	prop.angular_velocity = Vector3.ZERO
	# Leaves the hands from where the carrier saw it, not sliding over.
	prop.reset_physics_interpolation()


## Server, as a remote carrier lets a bag out of the hand: their own eye and
## body velocity at that moment. The server's copy of a client trails it (it
## is eased after the stream) and has no velocity, so a bag thrown on the run
## started behind the runner with the throw's speed alone and the runner ran
## into it. Believed when finite, within [constant HAND_CLAIM_REACH] of the eye
## the server has, with nothing solid between the two; the speed is capped.
func _claim_hand_release(eye: Vector3, vel: Vector3) -> void:
	_claim_eye = Vector3.INF
	_claim_vel = Vector3.ZERO
	if _player == null or _player.is_local or not _player.is_inside_tree() or not rides_hand(holding):
		return
	if not eye.is_finite() or not vel.is_finite():
		return
	var have := _player.aim_origin()
	if eye.distance_to(have) > HAND_CLAIM_REACH:
		return
	if eye.distance_squared_to(have) > 0.0001:
		var ray := PhysicsRayQueryParameters3D.create(have, eye, HAND_SIGHT_MASK, [_player.get_rid()])
		if not _player.get_world_3d().direct_space_state.intersect_ray(ray).is_empty():
			return
	_claim_eye = eye
	_claim_vel = vel.limit_length(FOLLOW_MAX_SPEED)


func _clear_remote_pose() -> void:
	_remote_msec = -1
	_last_target = Vector3.INF


## Carrier client: the server said the hands hold [member _pending_hold] but
## its spawn had not arrived; pick it up once it does.
func _resolve_pending_hold() -> void:
	if _pending_hold.is_empty():
		return
	if Time.get_ticks_msec() > _pending_hold_until:
		_pending_hold = NodePath()
		return
	var node := get_node_or_null(_pending_hold)
	if node == null:
		return
	_pending_hold = NodePath()
	holding = node


func _publish_held_pose() -> void:
	if holding is Node3D:
		PhysicsUtil.flush_pose(holding as Node3D, true)


## Where the prop's centre is steered to: straight out of the eye, far enough
## that the prop's near side clears the camera.
static func hold_point_for(player: Player, held: Node) -> Vector3:
	if player == null or player.camera == null:
		return Vector3.ZERO
	return player.aim_origin() + player.aim_direction() * hold_distance_for(held)


## Dragged ragdolls are pulled toward a point that stops short of walls.
static func drag_point_for(player: Player, held: Node) -> Vector3:
	if player == null or player.camera == null:
		return Vector3.ZERO
	const DRAG_DISTANCE := 2.05
	var from := player.aim_origin()
	var dir := player.aim_direction()
	var params := PhysicsRayQueryParameters3D.create(from, from + dir * DRAG_DISTANCE, 1)
	var skip: Array[RID] = [player.get_rid()]
	if held != null and held.has_method("ragdoll_exclude_rids"):
		var extra: Variant = held.call("ragdoll_exclude_rids")
		if extra is Array:
			for rid: Variant in extra:
				if rid is RID:
					skip.append(rid)
	params.exclude = skip
	var hit := player.get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		return from + dir * DRAG_DISTANCE
	var dist := from.distance_to(hit["position"]) - 0.28
	return from + dir * clampf(dist, HOLD_MIN, DRAG_DISTANCE)


static func hold_distance_for(held: Node) -> float:
	return clampf(HOLD_GAP + body_radius(held), HOLD_MIN, HOLD_MAX)


## Rough bounding radius of a body's collision shapes, cached on the body.
static func body_radius(held: Node) -> float:
	if held == null or not is_instance_valid(held):
		return 0.3
	if held.has_meta(&"_hold_radius"):
		return float(held.get_meta(&"_hold_radius"))
	var box := body_box(held)
	var radius := 0.3
	if box.has_volume():
		radius = clampf(box.size.length() * 0.5, 0.1, 1.6)
	held.set_meta(&"_hold_radius", radius)
	return radius


## Box around a body's collision shapes in its own space (empty when it has
## none), cached on the body.
static func body_box(held: Node) -> AABB:
	if held == null or not is_instance_valid(held):
		return AABB()
	if held.has_meta(&"_hold_box"):
		return held.get_meta(&"_hold_box")
	var box := AABB()
	var found := false
	for child: Node in held.get_children():
		var col := child as CollisionShape3D
		if col == null or col.shape == null or col.disabled:
			continue
		var mesh := col.shape.get_debug_mesh()
		if mesh == null:
			continue
		var part := col.transform * mesh.get_aabb()
		box = part if not found else box.merge(part)
		found = true
	held.set_meta(&"_hold_box", box)
	return box


# --------------------------------------------------------------------------
# Hand carry (money bags)
# --------------------------------------------------------------------------

## Every peer, each physics tick a bag is in someone's hand
## ([method ItemPickup._physics_process]): its frozen body rides inside the
## carrier's capsule, turned with them, so it is never left behind, never in
## a wall, and starts from the carrier when it is let go. No RPC: each peer
## reads the carrier it already has. False when the carrier is not on this
## peer (not spawned here yet, or gone).
static func pin_to_hand(bag: Node3D, peer: int) -> bool:
	var carrier := NetUtil.player_for_peer(peer)
	if carrier == null or not carrier.is_inside_tree():
		return false
	var xf := Transform3D(Basis(Vector3.UP, carrier.global_rotation.y),
		carrier.global_position + Vector3.UP * HAND_PIN_HEIGHT)
	if not bag.global_transform.is_equal_approx(xf):
		bag.global_transform = xf
	return true


## Where [param bag] becomes a body again when it leaves [param player]'s
## hand: the old hold point straight out of [param eye] along [param aim],
## else stepped back toward the eye ([constant HAND_RELEASE_STEPS]) to the
## first spot where its box is clear of walls, furniture, cars and storage
## walls and nothing solid stands between the eye and it. Both headings are
## tried, across the view first. An open trunk or van bay it is going into
## lets it through ([method StorageVolume.passable_hulls]). Boxed in on every
## spot: under the eye, on the carrier's own spot.
static func hand_release_pose(bag: RigidBody3D, player: Player, eye: Vector3, aim: Vector3) -> Transform3D:
	var dir := aim.normalized() if aim.length_squared() > 0.0001 else Vector3.FORWARD
	var yaw := atan2(-dir.x, -dir.z)
	var turns: Array[Basis] = [Basis(Vector3.UP, yaw), Basis(Vector3.UP, yaw + PI * 0.5)]
	var fallback := Transform3D(turns[0], eye + Vector3.DOWN * 0.64)
	var col := PhysicsUtil._first_shape(bag)
	if col == null or player == null or not player.is_inside_tree():
		return fallback
	var space := player.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = col.shape
	query.collision_mask = PhysicsUtil.HOLD_SWEEP_MASK
	var target := eye + dir * hold_distance_for(bag)
	for i in HAND_RELEASE_STEPS:
		var at := target.lerp(eye, float(i) / float(HAND_RELEASE_STEPS - 1))
		var skip: Array[RID] = [bag.get_rid(), player.get_rid()]
		skip.append_array(StorageVolume.passable_hulls(player.get_tree(), at, bag))
		if i < HAND_RELEASE_STEPS - 1:
			var ray := PhysicsRayQueryParameters3D.create(eye, at, HAND_SIGHT_MASK, skip)
			if not space.intersect_ray(ray).is_empty():
				continue
		query.exclude = skip
		for turn: Basis in turns:
			query.transform = Transform3D(turn, at) * col.transform
			if space.intersect_shape(query, 1).is_empty():
				return Transform3D(turn, at)
	return fallback


## Server: a bag that just left the hand ([method rides_hand]) starts as a
## body on its release spot ([method hand_release_pose]), moving with the
## carrier. [param deliberate] (throw, set down) uses the carrier's view now;
## any other drop (death, ragdoll, a car seat) the last one from their feet.
func _place_out_of_hand(prop: RigidBody3D, deliberate: bool, aim: Vector3 = Vector3.ZERO) -> void:
	if prop == null or not is_instance_valid(prop) or not prop.is_inside_tree() or _player == null:
		return
	var eye := _player.aim_origin()
	var dir := aim if aim != Vector3.ZERO else _player.aim_direction()
	var vel := _player.velocity
	if not deliberate and _hand_eye.is_finite():
		eye = _hand_eye
		dir = _hand_aim
	elif deliberate and _claim_eye.is_finite():
		# A remote carrier's own eye and speed ([method _claim_hand_release]).
		eye = _claim_eye
		vel = _claim_vel
	_claim_eye = Vector3.INF
	prop.global_transform = hand_release_pose(prop, _player, eye, dir)
	prop.linear_velocity = vel.limit_length(FOLLOW_MAX_SPEED) if deliberate else Vector3.ZERO
	prop.angular_velocity = Vector3.ZERO
	prop.reset_physics_interpolation()
	PhysicsUtil.flush_pose(prop, true, true)


## Carrier client, letting a bag out of the hand: its copy starts on the same
## spot the server will pick and coasts with the same launch until the
## server's stream takes over ([method PhysicsUtil.begin_coast]).
func _predict_hand_release(body: Node, throw: bool, aim: Vector3) -> void:
	var bag := body as RigidBody3D
	if bag == null or not is_instance_valid(bag) or not rides_hand(bag) or not bag.is_inside_tree():
		return
	bag.global_transform = hand_release_pose(bag, _player, _player.aim_origin(), aim)
	bag.reset_physics_interpolation()
	var vel := _player.velocity.limit_length(FOLLOW_MAX_SPEED)
	if throw:
		vel = vel * 0.6 + throw_impulse(aim) * throw_oomph(bag.mass)
	else:
		vel = vel.limit_length(SET_DOWN_SPEED)
	PhysicsUtil.begin_coast(bag, vel)


## Local carrier, every frame: a bag in the hand shows as a copy on the
## camera's `BagSocket` (lower right) while the first-person hands are on
## screen, and its real model only where this body is drawn (third person: on
## the arms, [method CharacterVisual.set_carry_prop]). The copy comes up from
## below when grabbed and bobs a little with the walk.
func _sync_hand_view(delta: float) -> void:
	var bag: ItemPickup = holding as ItemPickup if holds_in_hand() else null
	if bag != null and bag.is_queued_for_deletion():
		# Banked or despawned this tick: gone at the end of the frame.
		bag = null
	# A freed bag reads as null (`_fp_bag_of != null` is false for it), so
	# the copy's own validity decides: a bag banked straight out of the hands
	# at the drop-off left its copy on the socket after the heist.
	if bag != _fp_bag_of or (not is_instance_valid(_fp_bag_of) and (bag != null or is_instance_valid(_fp_bag))):
		_drop_fp_bag()
		_fp_bag_of = bag
		_fp_bag_raise = FP_BAG_RAISE_SECONDS
	if bag == null:
		return
	var body_shown := _player.character != null and _player.character.is_visible_in_tree()
	bag.set_hand_hidden(not body_shown)
	var show := _player._fp_hands_ok
	if show and _fp_bag == null:
		_build_fp_bag(bag)
	if _fp_bag == null:
		return
	if _fp_bag.visible != show:
		_fp_bag.visible = show
		_fp_bag_raise = FP_BAG_RAISE_SECONDS if show else 0.0
	if not show or _fp_socket == null:
		return
	_fp_bag_raise = maxf(0.0, _fp_bag_raise - delta)
	var flat := Vector2(_player.velocity.x, _player.velocity.z).length()
	# The side sway runs on half the phase, so the phase wraps every two
	# turns: wrapped at one, the sway flipped side in a single frame (a 1.4 cm
	# pop every step cycle). The bob eases in and out with the gait.
	_fp_bag_phase = wrapf(_fp_bag_phase + delta * FP_BAG_BOB_RATE * clampf(flat / 4.0, 0.0, 1.5), 0.0, TAU * 2.0)
	_fp_bag_amp = lerpf(_fp_bag_amp, minf(flat, 1.0), 1.0 - exp(-FP_BAG_BOB_EASE * delta))
	var raise := _fp_bag_raise / FP_BAG_RAISE_SECONDS
	_fp_socket.position = _fp_socket_rest + Vector3(
		cos(_fp_bag_phase * 0.5) * FP_BAG_BOB * 0.6 * _fp_bag_amp,
		sin(_fp_bag_phase) * FP_BAG_BOB * _fp_bag_amp - FP_BAG_RAISE_DROP * raise * raise,
		0.0)


## The first-person copy of [param bag]: its model, centred on the socket,
## no shadow. The socket's own transform (position, turn, size) is the look.
func _build_fp_bag(bag: ItemPickup) -> void:
	if _fp_socket == null and _player.camera != null:
		_fp_socket = _player.camera.get_node_or_null(FP_BAG_SOCKET) as Node3D
		if _fp_socket != null:
			_fp_socket_rest = _fp_socket.position
	if _fp_socket == null:
		return
	var model := Placeholder.drop_visual_for(ItemDB.get_item(bag.item_id))
	if model == null:
		return
	var holder := Node3D.new()
	holder.name = "HandBag"
	holder.add_child(model)
	model.position -= Placeholder.mesh_bounds(holder).get_center()
	for node: Node in holder.find_children("*", "GeometryInstance3D", true, false):
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for node: Node in holder.find_children("*", "CollisionObject3D", true, false):
		(node as CollisionObject3D).collision_layer = 0
		(node as CollisionObject3D).collision_mask = 0
	_fp_socket.add_child(holder)
	_fp_bag = holder


## The first-person copy goes and the bag's own model shows again.
func _drop_fp_bag() -> void:
	if _fp_bag != null and is_instance_valid(_fp_bag):
		_fp_bag.queue_free()
	_fp_bag = null
	if _fp_socket != null:
		_fp_socket.position = _fp_socket_rest
	if _fp_bag_of != null and is_instance_valid(_fp_bag_of):
		_fp_bag_of.set_hand_hidden(false)
	_fp_bag_of = null


## The first-person bag copy on screen, or null (tests, captures).
func fp_bag() -> Node3D:
	return _fp_bag if _fp_bag != null and is_instance_valid(_fp_bag) and _fp_bag.is_visible_in_tree() else null


func _find_carryable() -> Node:
	if _player.interaction != null and is_instance_valid(_player.interaction.focused):
		var parent := _player.interaction.focused.get_parent()
		if _is_grabbable(parent) and _in_range(parent):
			return parent
	var hit := _aim_collider()
	return _body_from(hit)


func _aim_collider() -> Object:
	if _player == null:
		return null
	var from := _player.aim_origin()
	var dir := _player.aim_direction()
	var space := _player.get_world_3d().direct_space_state
	var params := PhysicsRayQueryParameters3D.create(
		from, from + dir * GRAB_RANGE, RAGDOLL_MASK)
	params.collide_with_areas = true
	params.exclude = [_player.get_rid()]
	var hit := space.intersect_ray(params)
	if hit.is_empty():
		if _ray != null:
			_ray.force_raycast_update()
			return _ray.get_collider()
		return null
	return hit.get("collider")


func _body_from(collider: Object) -> Node:
	var node := collider as Node
	while node != null:
		if _is_grabbable(node) and _in_range(node):
			return node
		node = node.get_parent()
	return null


func _hands_hold_weapon() -> bool:
	if _player == null:
		return false
	if _player.is_weapon_holstered():
		return false
	if _player.inventory != null:
		var selected := _player.inventory.selected_item()
		if selected != null and selected.is_weapon():
			return true
	var item := ItemDB.get_item(_player.held_item_id)
	return item != null and item.is_weapon()


## A gun or melee weapon is in hand, so a grab puts it away first.
func _drawn_holsterable() -> bool:
	var weapon := _player.drawn_weapon() if _player != null else null
	return weapon != null and (weapon.is_gun() or weapon.is_melee_weapon())


func _is_grabbable(node: Node) -> bool:
	if node == _player:
		return false
	if node is RigidBody3D and node.is_in_group(GROUP):
		return true
	return BODY_DRAG_ENABLED and node.has_method("can_carry_ragdoll") 		and bool(node.call("can_carry_ragdoll"))


func _in_range(node: Node) -> bool:
	var at := _grab_position(node)
	return _player.global_position.distance_to(at) <= GRAB_RANGE + GRAB_SLACK \
		or _player.aim_origin().distance_to(at) <= GRAB_RANGE + 1.2


func _grab_position(node: Node) -> Vector3:
	if node.has_method("ragdoll_grab_position"):
		return node.call("ragdoll_grab_position")
	var n3 := node as Node3D
	if n3 != null:
		return n3.global_position
	return _player.global_position


func _request_grab(body: Node) -> void:
	if NetUtil.is_server(_player):
		_server_grab(body)
		return
	holding = body
	if body.has_method("apply_carried"):
		body.call("apply_carried", true, _player.peer_id)
	# The slot item (a gun on an E grab) leaves the screen now, not a
	# round trip later; a refusal puts it back ([method _rpc_holding]).
	_apply_hand_hidden(true)
	_rpc_grab.rpc_id(1, body.get_path())


func _request_throw() -> void:
	if NetUtil.is_server(_player):
		_server_throw()
		return
	var body := holding
	holding = null
	var pose := _client_pose_of(body)
	if is_instance_valid(body) and body.has_method("apply_carried"):
		body.call("apply_carried", false)
	var aim := _player.aim_direction()
	if pose.is_empty():
		_predict_hand_release(body, true, aim)
		# A bag out of the hand: the eye and body velocity it left from.
		var from_hand := rides_hand(body)
		_rpc_throw.rpc_id(1, _player.aim_origin() if from_hand else Vector3.INF, Quaternion.IDENTITY,
			_player.velocity if from_hand else Vector3.ZERO, aim)
		return
	var vel: Vector3 = pose[2]
	# Same launch the server gives it (see _server_drop), so the coast lines
	# up with the server's flight until its stream takes over.
	var prop := body as RigidBody3D
	PhysicsUtil.begin_coast(prop, vel * 0.6 + throw_impulse(aim) * throw_oomph(prop.mass))
	_rpc_throw.rpc_id(1, pose[0], pose[1], vel, aim)


static func throw_impulse(aim: Vector3) -> Vector3:
	return aim.normalized() * THROW_SPEED + Vector3.UP * 1.6


## Heavy things leave the hands slower.
static func throw_oomph(mass: float) -> float:
	return clampf(sqrt(4.0 / maxf(mass, 0.1)), 0.3, 1.0)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_grab(path: NodePath) -> void:
	if not NetUtil.is_server(_player) or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	var body := get_node_or_null(path)
	# Props need empty hands (see grab_verdict); bodies only need these to be free.
	if body != null and not _is_body(body) and grab_verdict(body) != Grab.HANDS:
		_sync_holding_to_owner()
		return
	if body != null and _shut_away(body):
		_sync_holding_to_owner()
		return
	_server_grab(body)


## Server, a client's grab: [param body] is stored in a hold that is shut (a
## closed trunk, cabinet, drawer, safe) with something solid between the
## grabber's eye and it. Range alone let a changed client pull cargo out of a
## locked car or a closed stash it stood next to.
func _shut_away(body: Node) -> bool:
	if not body.has_meta(&"cargo_hold"):
		return false
	var hold: Variant = body.get_meta(&"cargo_hold")
	if not is_instance_valid(hold) or not (hold is Node) or not (hold as Node).has_method("is_open"):
		return false
	if bool((hold as Node).call("is_open")):
		return false
	var space := _player.get_world_3d().direct_space_state if _player.is_inside_tree() else null
	if space == null:
		return false
	var skip := InteractionController.eye_exclude(_player)
	if body is CollisionObject3D:
		skip.append((body as CollisionObject3D).get_rid())
	var query := PhysicsRayQueryParameters3D.create(InteractionController.eye_of(_player),
		_grab_position(body), InteractionController.SOLID_MASK, skip)
	return not space.intersect_ray(query).is_empty()


## Like [method _rpc_release], plus the carrier's own aim at the moment of
## the throw (the server's copy of their view trails it).
@rpc("any_peer", "call_remote", "reliable")
func _rpc_throw(pos: Vector3 = Vector3.INF, rot: Quaternion = Quaternion.IDENTITY,
		vel: Vector3 = Vector3.ZERO, aim: Vector3 = Vector3.ZERO) -> void:
	if not NetUtil.is_server(_player) or multiplayer.get_remote_sender_id() != _player.peer_id:
		return
	_claim_hand_release(pos, vel)
	_adopt_client_pose(pos, rot, vel)
	var dir := aim if aim.is_finite() and aim.length_squared() > 0.25 else Vector3.ZERO
	_server_drop(true, true, dir)


func _server_grab(body: Node, skip_range: bool = false, quiet: bool = false) -> void:
	if body == null or not _is_grabbable(body) or (not skip_range and not _in_range(body)):
		_sync_holding_to_owner()
		return
	# A grab that lands after the death (the client pressed E as the shot hit):
	# a dead, downed or ragdolling body takes nothing into its hands.
	if _player.is_dead() or _player.is_ragdolling():
		_sync_holding_to_owner()
		return
	if body.has_meta(&"carrier_peer") and int(body.get_meta(&"carrier_peer")) != 0:
		_sync_holding_to_owner()
		return
	if is_carrying():
		_server_drop(false)
	if _drawn_holsterable():
		# The weapon goes away by itself; letting go draws it again. Other
		# slot items (a grenade, a lockpick) just hide while the hands are full.
		_player._server_set_holster(true)
		_auto_holstered = _player.is_weapon_holstered()
	_clear_remote_pose()
	holding = body
	body.set_meta(&"carrier_peer", _player.peer_id)
	if body.has_meta(&"cargo_hold"):
		var hold: Variant = body.get_meta(&"cargo_hold")
		if is_instance_valid(hold) and hold is Node and (hold as Node).has_method("release"):
			(hold as Node).call("release", body)
		elif not is_instance_valid(hold):
			body.remove_meta(&"cargo_hold")
	_set_carried(body, true)
	_begin_hold(body)
	_notify_hand(true)
	_sync_holding_to_owner()
	if not quiet:
		server_take_sound()


## Server: something just went into this player's hands (a bag, a printer,
## shelf goods, any prop held with LMB / E, one more grab on a shelf pile).
## Every peer hears the item pickup clip: the carrier flat at the pocket
## pickup's loudness ([method Inventory._play_pickup]), everyone else at the
## carrier. It used to be a synthesised arpeggio only the host heard.
func server_take_sound() -> void:
	if _player == null or not NetUtil.is_server(_player):
		return
	if multiplayer.multiplayer_peer == null:
		_rpc_take_sound()
	else:
		_rpc_take_sound.rpc()


@rpc("any_peer", "call_local", "reliable")
func _rpc_take_sound() -> void:
	if not NetUtil.from_server(self) or _player == null:
		return
	if _player.is_local:
		Sfx.play_ui(TAKE_SOUND, TAKE_SOUND_DB)
	else:
		Sfx.play_at(TAKE_SOUND, _player, TAKE_SOUND_DB)


func _server_throw() -> void:
	_server_drop(true, true)


## [param deliberate] is the player letting go on purpose (throw, set down).
## A held quick-slot pan only becomes a real item then; any other drop (a
## car, a death, a snag) just puts it back in the pocket.
func _server_drop(throw: bool, deliberate: bool = false, aim: Vector3 = Vector3.ZERO) -> void:
	if not is_carrying():
		return
	_clear_remote_pose()
	var body := holding
	if is_holding_proxy() and not (deliberate and _player.release_slot_proxy(body as ItemPickup)):
		holding = null
		if body.has_meta(&"carrier_peer"):
			body.remove_meta(&"carrier_peer")
		_end_hold(body)
		_player.discard_slot_proxy(body as ItemPickup)
		_notify_hand(false)
		_sync_holding_to_owner()
		return
	holding = null
	body.remove_meta(&"carrier_peer")
	var impulse := Vector3.ZERO
	if throw:
		impulse = throw_impulse(aim if aim != Vector3.ZERO else _player.aim_direction())
		Sfx.play_at(&"place", body as Node3D, -12.0, 0.85)
	var from_hand := rides_hand(body)
	_end_hold(body)
	_set_carried(body, false)
	var prop := body as RigidBody3D
	if prop != null:
		if from_hand:
			_place_out_of_hand(prop, deliberate, aim)
		_launch(prop, throw, impulse)
	elif body.has_method("release_carried"):
		body.call("release_carried", impulse)
	_notify_hand(false)
	_sync_holding_to_owner()


## Server: [param prop] leaves the hands, thrown along [param impulse] or set
## down, keeping what is left of the hand's own motion.
func _launch(prop: RigidBody3D, throw: bool, impulse: Vector3) -> void:
	if throw:
		# Heavy things leave the hands slower; the hand's swing carries over.
		var oomph := throw_oomph(prop.mass)
		prop.linear_velocity = prop.linear_velocity * 0.6 + impulse * oomph
		prop.angular_velocity += Vector3(
			randf_range(-6.0, 6.0), randf_range(-4.0, 4.0), randf_range(-6.0, 6.0)) * oomph
	else:
		prop.linear_velocity = prop.linear_velocity.limit_length(SET_DOWN_SPEED)
		prop.angular_velocity *= 0.25


## Where something taken out of the bag shows up in front of [param player]:
## the nearest hold point along [param aim], pulled back in front of a wall.
static func release_point_for(player: Player, aim: Vector3) -> Vector3:
	const WALL_GAP := 0.25
	var from := player.aim_origin()
	var dir := aim.normalized()
	var params := PhysicsRayQueryParameters3D.create(from, from + dir * (HOLD_MIN + WALL_GAP),
		PhysicsUtil.HOLD_SWEEP_MASK)
	params.exclude = [player.get_rid()]
	var hit := player.get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		return from + dir * HOLD_MIN
	return from + dir * maxf(from.distance_to(hit["position"]) - WALL_GAP, 0.1)


## Server: [param prop] was just taken out of the bag at the hands (food out
## of the quick slot, [method Player.server_take_slot_food]) and leaves them
## at once: thrown along [param aim] or set down, like a prop let go, with
## nobody colliding with it for a moment.
func server_let_go_new(prop: RigidBody3D, throw: bool, aim: Vector3 = Vector3.ZERO) -> void:
	if prop == null or not is_instance_valid(prop) or _player == null:
		return
	_except_players(prop)
	prop.linear_velocity = _player.velocity
	var impulse := Vector3.ZERO
	if throw:
		impulse = throw_impulse(aim if aim != Vector3.ZERO else _player.aim_direction())
		Sfx.play_at(&"place", prop, -12.0, 0.85)
	_launch(prop, throw, impulse)
	_end_hold(prop)


func _begin_hold(body: Node) -> void:
	_last_target = Vector3.INF
	_snag = 0.0
	_hand_eye = Vector3.INF
	var prop := body as RigidBody3D
	if prop == null:
		return
	_hold_basis = Basis(Vector3.UP, _view_yaw()).inverse() * prop.global_basis.orthonormalized()
	_except_players(prop)


## Every player, not just the carrier: a client's own copy leads its hands
## and is never swept against people, so a buddy standing in the swing would
## wedge the server's body and snag it out of the hands. Letting go ends it
## ([method except_released]).
func _except_players(prop: RigidBody3D) -> void:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var person := node as PhysicsBody3D
		if person != null:
			_set_clear(prop, person, true)


## [param prop] and [param person]'s body stop ([param on]) or start colliding
## again, once: the physics server keeps a plain list, so an exception added
## twice (grabbed again inside the wait) and removed once stayed for good.
static func _set_clear(prop: RigidBody3D, person: PhysicsBody3D, on: bool) -> void:
	var clear: Dictionary = prop.get_meta(CLEAR_META, {})
	var id := person.get_instance_id()
	if clear.has(id) == on:
		return
	if on:
		clear[id] = true
		prop.add_collision_exception_with(person)
		person.add_collision_exception_with(prop)
	else:
		clear.erase(id)
		prop.remove_collision_exception_with(person)
		person.remove_collision_exception_with(prop)
	prop.set_meta(CLEAR_META, clear)


## True while [param prop] and [param person]'s body do not collide because of
## a hold or a release ([method except_released]).
static func is_clear_of(prop: Node, person: Node) -> bool:
	return prop != null and person != null \
		and (prop.get_meta(CLEAR_META, {}) as Dictionary).has(person.get_instance_id())


## [param prop] is leaving the tree: the players it was still clear of drop it
## from their lists (a prop freed in the hands or mid-throw left one entry on
## every player's body for the rest of the session).
static func forget_clear(prop: RigidBody3D) -> void:
	if prop == null or not prop.has_meta(CLEAR_META):
		return
	for id: int in (prop.get_meta(CLEAR_META) as Dictionary):
		var person := instance_from_id(id) as PhysicsBody3D
		if person != null and is_instance_valid(person):
			person.remove_collision_exception_with(prop)
			prop.remove_collision_exception_with(person)
	prop.remove_meta(CLEAR_META)


func _end_hold(body: Node) -> void:
	var prop := body as RigidBody3D
	if prop == null or not is_instance_valid(prop):
		return
	except_released(prop, _player.peer_id if _player != null else 0)


## Every peer: [param prop] just left the hands of [param peer]'s player
## (thrown, set down, dropped). No player's body collides with it for
## [constant UNEXCEPT_DELAY]; after that, not while they still stand in it, and
## its thrower not while it still flies or slides from the throw
## ([constant THROWER_CLEAR_SPEED], [constant THROWER_CLEAR_SECONDS]). Then it
## is an ordinary loose prop again. The server calls it for the real body,
## every client for its own copy ([method ItemPickup.apply_carried],
## [method WorldProp.apply_carried]): a client's own body walks against its
## copies, and the copy of what it just threw is pulled to the server's pose,
## which trails a runner (it shoved the thrower from behind). Bound to the
## class with a weak reference: a carrier who leaves or a prop freed inside
## the wait breaks nothing.
static func except_released(prop: RigidBody3D, peer: int) -> void:
	if prop == null or not is_instance_valid(prop) or not prop.is_inside_tree():
		return
	for node: Node in prop.get_tree().get_nodes_in_group(&"player"):
		var person := node as PhysicsBody3D
		if person != null:
			_set_clear(prop, person, true)
	var gen := int(prop.get_meta(RELEASE_META, 0)) + 1
	prop.set_meta(RELEASE_META, gen)
	prop.get_tree().create_timer(UNEXCEPT_DELAY).timeout.connect(CarryController._release_check.bind(
		weakref(prop), peer, gen, Time.get_ticks_msec(), UNEXCEPT_DELAY, prop.global_position))


## [method except_released]'s look at the prop [param waited] seconds after
## the last one (it was at [param was_at] then): players it is clear of collide
## with it again, the others are looked at again.
static func _release_check(ref: WeakRef, peer: int, gen: int, since_msec: int, waited: float,
		was_at: Vector3) -> void:
	var prop := ref.get_ref() as RigidBody3D
	if prop == null or not is_instance_valid(prop) or not prop.is_inside_tree():
		return
	if int(prop.get_meta(RELEASE_META, 0)) != gen:
		return
	# In someone's hands again: that hold keeps it clear of everyone.
	if int(prop.get_meta(&"carrier_peer", 0)) != 0:
		return
	var at := prop.global_position
	var flying := at.distance_to(was_at) > THROWER_CLEAR_SPEED * waited \
		and (Time.get_ticks_msec() - since_msec) * 0.001 < THROWER_CLEAR_SECONDS
	var again := false
	for node: Node in prop.get_tree().get_nodes_in_group(&"player"):
		var person := node as Player
		if person == null:
			continue
		if stands_in(prop, person) or (flying and peer != 0 and person.peer_id == peer):
			again = true
			continue
		_set_clear(prop, person, false)
	if again:
		prop.get_tree().create_timer(UNEXCEPT_RECHECK).timeout.connect(CarryController._release_check.bind(
			ref, peer, gen, since_msec, UNEXCEPT_RECHECK, at))


## True while [param person]'s body overlaps [param prop]'s box (both taken as
## upright boxes: a near miss counts, which only keeps them apart a little
## longer). Standing on top of it is not in it: the box starts a little above
## the feet.
static func stands_in(prop: Node3D, person: Node3D) -> bool:
	var box := body_box(prop)
	if not box.has_volume():
		return false
	var body := AABB(person.global_position + Vector3(-PLAYER_HALF_WIDTH, PLAYER_FOOT_GAP, -PLAYER_HALF_WIDTH),
		Vector3(PLAYER_HALF_WIDTH * 2.0, PLAYER_HEIGHT - PLAYER_FOOT_GAP, PLAYER_HALF_WIDTH * 2.0))
	return (prop.global_transform * box).intersects(body)


func _set_carried(body: Node, carried: bool) -> void:
	var peer := _player.peer_id if carried else 0
	if body.has_method("begin_carried") and carried:
		body.call("begin_carried", peer, _grab_position(body))
	elif body.has_method("apply_carried"):
		body.call("apply_carried", carried, peer)
	elif body is RigidBody3D:
		var prop := body as RigidBody3D
		prop.freeze = false
		prop.sleeping = false
	if body is ItemPickup and multiplayer.multiplayer_peer != null:
		# A pickup spawned straight into the hands (shelf goods, a printer off
		# its rack, a refund): this must not beat its spawn to the clients.
		(body as ItemPickup).rpc_after_spawn(&"rpc_set_carried", [carried, peer])
	elif body.has_method("rpc_set_carried") and multiplayer.multiplayer_peer != null:
		body.rpc("rpc_set_carried", carried, peer)


func _sync_holding_to_owner() -> void:
	if _player == null or _player.is_local:
		return
	if multiplayer.multiplayer_peer == null or not multiplayer.get_peers().has(_player.peer_id):
		return
	var path := holding.get_path() if is_instance_valid(holding) else NodePath()
	_rpc_holding.rpc_id(_player.peer_id, path)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_holding(path: NodePath) -> void:
	if not NetUtil.from_server(self):
		return
	_pending_hold = NodePath()
	if path.is_empty():
		if is_instance_valid(holding) and holding.has_method("apply_carried"):
			holding.call("apply_carried", false)
		holding = null
		if _auto_holstered:
			# Let go (or refused): the server draws it again; match it now.
			_auto_holstered = false
			_player.weapon_holstered = false
		_player._apply_view_mode()
		return
	holding = get_node_or_null(path)
	if holding == null:
		# Handed straight from a fresh spawn (a quick-slot pan, a printer off
		# a rack): the spawn packet can trail this call.
		_pending_hold = path
		_pending_hold_until = Time.get_ticks_msec() + PENDING_HOLD_MSEC


func _tell_owner(text: String) -> void:
	if _player.is_local:
		UIManager.toast(text, UIManager.ToastKind.ERROR, 1.8)
	else:
		_rpc_tell.rpc_id(_player.peer_id, text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_tell(text: String) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(text, UIManager.ToastKind.ERROR, 1.8)


## Server: the hands are free again; a weapon this hold put away comes back
## (whatever the selected quick slot holds now; it cannot change while held).
func _redraw_auto_holstered() -> void:
	if not _auto_holstered:
		return
	_auto_holstered = false
	if _player != null and NetUtil.is_server(_player) and not _player.is_dead():
		_player._server_set_holster(false)


func _notify_hand(hidden: bool) -> void:
	if not hidden:
		_redraw_auto_holstered()
	if _player.is_local:
		_apply_hand_hidden(hidden)
	elif multiplayer.get_peers().has(_player.peer_id):
		_local_hand_hidden.rpc_id(_player.peer_id, hidden)


func _apply_hand_hidden(hidden: bool) -> void:
	if _player == null or not _player.is_local:
		return
	if hidden:
		if _player.hand != null:
			_player.hand.visible = false
		return
	# Never parent a gun (or any pocket item) onto the old Hand socket —
	# FPS viewmodels and physics proxies own that look.
	_player._apply_local_hand_item(_player._hand_item_id())
	_player._apply_view_mode()


@rpc("any_peer", "call_remote", "reliable")
func _local_hand_hidden(hidden: bool) -> void:
	if not NetUtil.from_server(self):
		return
	_apply_hand_hidden(hidden)
