@tool
class_name StoreShelf
extends Node3D

## A shop shelf selling real items. Reuse `scenes/stores/sale_shelf.tscn` in
## every shop: pick the [member model] (a gondola, a wall shelf, the pizza
## prep table...), the [member business] it belongs to and what it sells
## ([member items]), then lay out its [ShelfSocket]s under `Sockets`.
##
## [member socket_count] / [member board_heights] / [member width] / [member depth]
## generate a starting grid (Generate Sockets); after that the markers are
## yours to move, delete or duplicate, and each can sell its own item.
##
## Each socket shows a packed block of its product ([ShelfSocket]). Shoppers
## press E (or LMB) on a block to take one real unit into the hands
## ([CarryController]); the block shows one fewer. They carry it to
## the counter ([SaleCounter]) and pay the vendor ("Buy Items"). Walking out
## with them fills the vendor's suspicion eye ([Stores]).
##
## Not owned by the crew: a block with units missing refills after [member restock_seconds].
## Owned ([Stores]): the shelf shows the shop's real stock, units taken are
## free and come off the stock, and a Stock.gom [StoreBox] thrown onto the
## shelf adds its units. Server-authoritative; every peer draws the same
## sockets from the replicated fill state.

## Turf business id ([TurfCatalog]), e.g. `hardware_downtown`. Shops that
## cannot be bought may use any id and point [member vendor_path] at the vendor.
## Empty on a shop fixture: the shop it stands in (one shop scene used for two
## businesses, like the gas station).
@export var business: StringName = &"":
	set(value):
		business = value
		refresh_preview()
		_mark_saved()
## The shopkeeper who takes payment. Empty: the Turf vendor of [member business].
@export var vendor_path: NodePath
## Shelf model. Empty keeps whatever mesh is already in the scene.
@export var model: PackedScene:
	set(value):
		model = value
		_rebuild_model()
## What this shelf sells, cycled over sockets without their own item. Empty:
## the shop's whole catalog ([StoreCatalog]).
@export var items: Array[StringName] = []:
	set(value):
		items = value
		refresh_preview()
		_mark_saved()
## Seconds before an emptied socket refills in a shop the crew does not own.
@export_range(10.0, 3600.0, 5.0) var restock_seconds: float = 240.0
## Fit-out item this shelf comes back as when the crew takes it down in its
## own shop (build mode DESTROY), stock fixtures included. Empty: it stays.
@export var kit_item: StringName = &"store_sale_shelf"

@export_group("Packed shelf")
## 0 keeps the sockets laid out in the scene. Above 0, every board gets this
## many product blocks side by side at run time, and [member items] become
## sections (first item on the left, running top to bottom), so a market
## shelf reads packed by category.
@export_range(0, 16) var packed_columns: int = 0:
	set(value):
		packed_columns = value
		_packed_dirty = true
		refresh_preview()
## Stock on both faces (the market gondola): every board also gets blocks on
## the back, turned to face -Z, read left to right from that side.
@export var two_sided := false:
	set(value):
		two_sided = value
		_packed_dirty = true
		refresh_preview()
## Local Z of the middle of the front face's blocks (the back face mirrors
## it). 0 for a plain shelf; a gondola's faces sit either side of its spine.
@export var face_offset := 0.0:
	set(value):
		face_offset = value
		_packed_dirty = true
		refresh_preview()
## What the back face sells (two-sided only), as sections like [member items].
## Empty: the same as the front.
@export var back_items: Array[StringName] = []:
	set(value):
		back_items = value
		refresh_preview()
		_mark_saved()

@export_group("Socket grid")
## How many sockets Generate Sockets lays out.
@export_range(1, 64) var socket_count: int = 12
## Local heights of the boards' top faces, bottom to top.
@export var board_heights: PackedFloat32Array = PackedFloat32Array([0.045, 0.505, 0.945, 1.385])
## Usable board length along local X, and depth along local Z.
@export var width := 1.8
@export var depth := 0.4
## Lays out [member socket_count] fresh sockets over the boards. Replaces the
## current ones.
@export_tool_button("Generate Sockets", "Add") var generate_sockets_action := generate_sockets

const SOCKETS := "Sockets"  # NO_TRANSLATE
## Marks sockets made by [member packed_columns] (never saved).
const PACKED_META := &"packed_slot"
## Marks packed sockets on the back face of a [member two_sided] shelf.
const BACK_META := &"packed_back"
## The placed-prop item a build-mode prop is refunded as.
const PROP_ITEM_META := &"prop_item_id"
## Server meta on a pile taken from here: the [ShelfSocket] path it came from.
const STACK_SOCKET_META := &"shelf_socket"
## Same reach as a take: how far from a block the wheel still adds or puts back.
const STACK_REACH := 4.2
## One-time tip the first time a pile comes off a shelf ([TipWindow]).
const STACK_TIP := &"shelf_count"
## Narrowest column a packed shelf grows to ([method packed_columns_for]):
## a kit box ([constant Placeholder.KIT_BOX]) still fits its block at full size.
const MIN_COLUMN := 0.42

var _packed_dirty := true
## Columns the packed sockets were last built with.
var _packed_built := -1
## Stock fixture of a shop the crew cleared ([method BuildingInterior.set_shop_bare]):
## hidden, switched off, and out of the stock count.
var retired := false:
	set(value):
		if retired == value:
			return
		retired = value
		_sync_takeable()

## Every peer: units left in each socket's block (0 = empty).
var _filled: PackedByteArray = PackedByteArray()
var _sockets: Array[ShelfSocket] = []
## Authored in a shop scene (not placed by the crew). Set in _ready.
var _fixture := false
## [member two_sided] as the scene has it (a placed shelf saves only a change).
var _scene_two_sided := false
# Server only.
var _refill_at: Dictionary = {} ## socket index -> ticks_msec
## Units per item this shelf showed before it was taken down and placed again
## ([method Stores.server_place_state]): its first reconcile claims them back.
var _claim: Dictionary = {}
var _catch: Area3D
## Server: Stock.gom boxes that came into [member _catch] in someone's hands
## or still pinned in storage (box -> true). Area3D reports a body once, as it
## enters, so one let go or thrown from in here never entered loose; these
## are looked at each physics tick until they are let go (then shelved) or
## leave ([method _physics_process], off while this is empty).
var _held_in: Dictionary = {}
var _tick := 0.0
var _preview_queued := false
## Server: inside _ready ([method _push_state] holds off).
var _readying := false


func _ready() -> void:
	# Ticks only while a socket waits to restock (placed many times).
	set_process(false)
	# Physics ticks only while a carried box is inside the catch zone.
	set_physics_process(false)
	_fixture = not has_meta(PROP_ITEM_META)
	if _fixture and not has_meta(&"build_ghost"):
		var claimed := BuildingInterior.claim_business(self, business)
		if claimed != business:
			business = claimed
	_scene_two_sided = two_sided
	_adopt_placed_shop()
	_rebuild_model()
	_bind_sockets()
	if Engine.is_editor_hint():
		refresh_preview()
		return
	# A build ghost only borrows the look: no shop, no stock of its own and
	# nothing to say to the server (it has no such node).
	if has_meta(&"build_ghost"):
		_fill_sockets()
		_show_all()
		return
	add_to_group(&"store_shelf")
	_build_catch()
	_fill_sockets()
	if Stores != null and not Stores.stores_changed.is_connected(_on_stores_changed):
		Stores.stores_changed.connect(_on_stores_changed)
	if not GameState.tier_changed.is_connected(_on_tier_changed):
		GameState.tier_changed.connect(_on_tier_changed)
	# Back from a retired scene prop, or a bare shop's fixtures coming back.
	if not visibility_changed.is_connected(_sync_takeable):
		visibility_changed.connect(_sync_takeable)
	if NetUtil.is_server(self):
		# Spawned this frame, no client has it yet: they ask for its state
		# once they do, so the reconcile pushes nothing now.
		_readying = true
		_reconcile_owned()
		_readying = false
	elif multiplayer.multiplayer_peer != null:
		_rpc_request_state.rpc_id(NetUtil.SERVER_ID)
	_show_all()
	if _fixture and business == &"":
		# The shop's interior registers itself after its children are ready.
		_adopt_fixture_shop.call_deferred()
	else:
		_sync_takeable.call_deferred()
	_mark_saved()


func _exit_tree() -> void:
	_mark_saved()


## Every socket takes its item and starts full (owned shops reconcile after).
func _fill_sockets() -> void:
	_filled.resize(_sockets.size())
	for i in _sockets.size():
		_sockets[i].assign(_item_for(i))
		_filled[i] = _capacity(i)


## A fixture with no [member business]: it sells for the shop it stands in.
func _adopt_fixture_shop() -> void:
	if not is_inside_tree() or business != &"" or Stores == null:
		return
	var found := Stores.shop_at(global_position)
	if found == &"":
		return
	business = found
	# Its shop's range may need more columns than the empty one did.
	if packed_columns > 0 and packed_columns_for(_pool_size()) != _packed_built:
		_packed_dirty = true
		_bind_sockets()
	_fill_sockets()
	if NetUtil.is_server(self):
		_reconcile_owned()
	elif multiplayer.multiplayer_peer != null:
		_rpc_request_state.rpc_id(NetUtil.SERVER_ID)
	_show_all()
	_sync_takeable()


## Hidden by a bare shop or taken down in build mode (a retired scene prop).
func is_retired() -> bool:
	return retired or bool(get_meta(&"scene_prop_removed", false))


# --------------------------------------------------------------------------
# Queries (every peer)
# --------------------------------------------------------------------------

func is_filled(i: int) -> bool:
	return i >= 0 and i < _filled.size() and _filled[i] > 0


## Units left in socket [param i]'s block.
func units_at(i: int) -> int:
	return int(_filled[i]) if i >= 0 and i < _filled.size() else 0


func _capacity(i: int) -> int:
	return _sockets[i].capacity() if i >= 0 and i < _sockets.size() else 0


## Filled and unlocked for the household's tier (same rule as the shop window).
func is_available(i: int) -> bool:
	return is_filled(i) and not _tier_locked(_sockets[i].stock_item())


static func _tier_locked(id: StringName) -> bool:
	if Engine.is_editor_hint() or id == &"":
		return false
	var item := ItemDB.get_item(id)
	return item != null and item.unlock_tier > GameState.tier


## The shop's tag on units taken from here, or "" when they are free (the
## crew owns the shop).
func unpaid_tag() -> String:
	if business == &"" or Stores.owned(business):
		return ""
	return String(business)


func price_of(id: StringName) -> int:
	return StoreCatalog.unit_price(id)


func vendor() -> Node3D:
	if not vendor_path.is_empty():
		var node := get_node_or_null(vendor_path) as Node3D
		if node != null:
			return node
	return Turf.vendor_node(business) if Turf != null else null


## Units on show per item: { item_id: count }.
func shown_counts() -> Dictionary:
	var out := {}
	if is_retired():
		return out
	for i in _sockets.size():
		if is_filled(i):
			var id := _sockets[i].stock_item()
			out[id] = int(out.get(id, 0)) + units_at(i) * _sockets[i].count
	return out


## Items this shelf can show, in socket order (duplicates removed).
func sold_items() -> Array[StringName]:
	var out: Array[StringName] = []
	for socket: ShelfSocket in _sockets:
		var id := socket.stock_item()
		if id != &"" and not out.has(id):
			out.append(id)
	return out


# --------------------------------------------------------------------------
# Taking (server)
# --------------------------------------------------------------------------

## Server: [param player] takes one grab from socket [param i] into the hands.
## [param into]: a [ShoppingCart] the unit goes into instead of the hands.
func server_take(i: int, player: Player, into: ShoppingCart = null) -> bool:
	if not NetUtil.is_server(self) or not is_available(i) or player == null:
		return false
	var socket := _sockets[i]
	if player.global_position.distance_to(socket.global_position) > STACK_REACH:
		return false
	var id := socket.stock_item()
	var item := ItemDB.get_item(id)
	if item == null:
		return false
	# Everything comes off into the hands; it only goes in the pockets once
	# it is paid for (or straight away in a shop the crew owns).
	var extra := socket.unpaid_extra()
	var at := socket.global_position + Vector3.UP * 0.3
	# A pile the wheel can grow a grab at a time ([method CarryController.request_stack]).
	var pile := {"stack_per": socket.count, "stack_free": not extra.has("unpaid")}
	var pickup := WorldRuntime.spawn_pickup(id, socket.count, at, Vector3.ZERO, -1, false,
		Vector3.INF, pile) as ItemPickup
	if pickup == null:
		return false
	pickup.set_unpaid(String(extra.get("unpaid", "")))
	pickup.set_meta(STACK_SOCKET_META, socket.get_path())
	if into != null:
		if not into.server_stow(pickup, player):
			pickup.queue_free()
			player._toast_owner(ShoppingCart.FULL_TEXT, UIManager.ToastKind.WARN)
			return false
		server_take_unit(i)
		return true
	if not player.carry.server_hand(pickup):
		pickup.queue_free()
		return false
	# The hands play the take sound ([method CarryController.server_take_sound]).
	server_take_unit(i, false)
	if pickup.stack_cap() > 1 and SaveGame != null and not SaveGame.has_seen_tip(STACK_TIP):
		TipWindow.broadcast(STACK_TIP)
	return true


## Server: one grab leaves socket [param i]'s block. An owned shop's stock
## drops; a vendor's shelf starts its restock clock. [param sound] false: the
## grab went into the hands, which play their own take sound.
func server_take_unit(i: int, sound: bool = true) -> void:
	if not NetUtil.is_server(self) or i < 0 or i >= _sockets.size():
		return
	var socket := _sockets[i]
	_set_units(i, units_at(i) - 1)
	if sound:
		Sfx.play_at(&"pickup", socket, -10.0, 1.1)
	if Stores.owned(business):
		Stores.server_take_stock(business, socket.stock_item(), socket.count)
	elif not _refill_at.has(i):
		_refill_at[i] = Time.get_ticks_msec() + int(restock_seconds * 1000.0)
		set_process(true)


## Server: [param grabs] grabs go back onto socket [param i] (scrolled off a
## held pile, or the whole pile put back with RMB). An owned shop gets the
## stock back and redraws its shelves from it; a vendor's full block just
## keeps it (never over its capacity).
func server_return_unit(i: int, grabs: int = 1) -> void:
	if not NetUtil.is_server(self) or i < 0 or i >= _sockets.size() or grabs <= 0:
		return
	var socket := _sockets[i]
	Sfx.play_at(&"pickup", socket, -12.0, 0.9)
	if Stores.owned(business):
		Stores.server_return_stock(business, socket.stock_item(), socket.count * grabs)
		return
	_set_units(i, mini(units_at(i) + grabs, _capacity(i)))
	if units_at(i) >= _capacity(i):
		_refill_at.erase(i)


## Server: the socket nearest [param at] (within [param reach]) that
## sells [param item] in grabs of [param per] for the shop tag [param tag]
## ([method unpaid_tag]): with a grab to give when [param give], else one to
## put a grab back on (a block with room first). [param prefer] wins a tie
## (the socket the pile came from). null when none is in reach.
static func stack_socket(tree: SceneTree, item: StringName, tag: String, per: int, at: Vector3,
		give: bool, prefer: ShelfSocket = null, reach: float = STACK_REACH) -> ShelfSocket:
	var best: ShelfSocket = null
	var best_score := INF
	for node: Node in tree.get_nodes_in_group(&"store_shelf"):
		var shelf := node as StoreShelf
		if shelf == null or shelf.is_retired() or shelf.unpaid_tag() != tag:
			continue
		for socket: ShelfSocket in shelf._sockets:
			if socket.stock_item() != item or socket.count != per:
				continue
			var score := at.distance_to(socket.global_position)
			if score > reach:
				continue
			if give and not shelf.is_available(socket.index):
				continue
			if not give and shelf.units_at(socket.index) >= shelf._capacity(socket.index):
				score += 100.0
			if socket == prefer:
				score -= 50.0
			if score < best_score:
				best_score = score
				best = socket
	return best


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or not NetUtil.is_server(self):
		return
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = 1.0
	if Stores.owned(business):
		_refill_at.clear()
	var now := Time.get_ticks_msec()
	for key: Variant in _refill_at.keys():
		if now >= int(_refill_at[key]):
			_refill_at.erase(key)
			_set_units(int(key), _capacity(int(key)))
	if _refill_at.is_empty():
		set_process(false)


## Owned shop: show as many units as the shop has in stock, no more.
func _reconcile_owned() -> void:
	if not NetUtil.is_server(self):
		return
	if not Stores.owned(business):
		# A shop just lost (or never owned): the vendor keeps it full.
		for i in _sockets.size():
			if units_at(i) < _capacity(i) and not _refill_at.has(i):
				_refill_at[i] = Time.get_ticks_msec() + int(restock_seconds * 1000.0)
				set_process(true)
		return
	if is_retired():
		return
	var budget := {}
	var elsewhere := Stores.shown_elsewhere_all(business, self)
	for id: StringName in sold_items():
		budget[id] = Stores.stock(business, id) - int(elsewhere.get(id, 0))
	# Placed again after a move: what it showed before comes first, even when
	# another shelf picked those units up meanwhile.
	for key: Variant in _claim:
		var id := StringName(String(key))
		if not budget.has(id):
			continue
		var short := mini(int(_claim[key]), Stores.stock(business, id)) - int(budget[id])
		if short > 0:
			budget[id] = int(budget[id]) + Stores.server_free_shown(business, id, short, self)
	_claim.clear()
	var changed := false
	for i in _sockets.size():
		var socket := _sockets[i]
		var id := socket.stock_item()
		var left := int(budget.get(id, 0))
		# A line over the household's tier is not drawn: it shows no units, so
		# none of its stock is counted as on the shelf.
		var want := 0 if _tier_locked(id) else clampi(left / maxi(socket.count, 1), 0, _capacity(i))
		budget[id] = left - want * socket.count
		if units_at(i) != want:
			_filled[i] = want
			changed = true
	if changed:
		_push_state()
		_show_all()


func _on_stores_changed() -> void:
	# About another shop only (a sale there, its order, its van): nothing
	# this shelf shows moved.
	if Stores.change_of != &"" and Stores.change_of != business:
		return
	_sync_takeable()
	if NetUtil.is_server(self):
		_reconcile_owned()


## Server: take up to [param units] of [param id] off this shelf's blocks
## (last sockets first) so a moved shelf can have them back. Returns the
## units freed.
func server_drop_shown(id: StringName, units: int) -> int:
	if not NetUtil.is_server(self) or units <= 0:
		return 0
	var freed := 0
	var changed := false
	for i in range(_sockets.size() - 1, -1, -1):
		if freed >= units:
			break
		var socket := _sockets[i]
		if socket.stock_item() != id or units_at(i) <= 0:
			continue
		var per := maxi(socket.count, 1)
		var take := mini(units_at(i), ceili(float(units - freed) / float(per)))
		_filled[i] = units_at(i) - take
		freed += take * per
		changed = true
	if changed:
		_push_state()
		_show_all()
	return freed


func _on_tier_changed(_tier: int) -> void:
	if NetUtil.is_server(self):
		_reconcile_owned()
	_show_all()


func _set_units(i: int, units: int) -> void:
	units = clampi(units, 0, 255)
	if i < 0 or i >= _filled.size() or units_at(i) == units:
		return
	_filled[i] = units
	_show_socket(i)
	_push_state()


# --------------------------------------------------------------------------
# Restock boxes (owned shops)
# --------------------------------------------------------------------------

func _build_catch() -> void:
	_catch = Area3D.new()
	_catch.name = "Catch"
	_catch.collision_layer = 0
	_catch.collision_mask = WorldProp.BODY_LAYER
	_catch.monitorable = false
	var top := 0.4
	for h: float in board_heights:
		top = maxf(top, h + 0.4)
	for socket: ShelfSocket in _sockets:
		top = maxf(top, socket.position.y + 0.5)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	var front := face_offset + depth * 0.5
	var back := -front if two_sided else face_offset - depth * 0.5
	box.size = Vector3(width + 0.3, top + 0.2, front - back + 0.7)
	col.shape = box
	col.position = Vector3(0.0, (top + 0.2) * 0.5 - 0.1, (front + back) * 0.5)
	_catch.add_child(col)
	add_child(_catch)
	_catch.body_entered.connect(_on_body_entered)
	_catch.body_exited.connect(_on_body_exited)


func _on_body_entered(body: Node) -> void:
	if not (body is StoreBox) or not NetUtil.is_server(self):
		return
	if _box_held(body):
		# Carried in (or pinned in storage): it counts once it is let go here.
		_held_in[body] = true
		set_physics_process(true)
		return
	Stores.server_shelve(body as StoreBox, self)


func _on_body_exited(body: Node) -> void:
	_held_in.erase(body)


## [param body] is in someone's hands (a player's or an employee's) or pinned
## in a storage volume: it does not land on the shelf yet.
static func _box_held(body: Node) -> bool:
	return (body.has_meta(&"carrier_peer") and int(body.get_meta(&"carrier_peer")) != 0) \
		or body.has_meta(&"cargo_hold")


## Server, only while [member _held_in] lists boxes: a box let go or thrown
## from inside the catch zone counts the same as one that flies in loose
## (before, a crate set down right at the shelf never registered and the
## order kept waiting for it).
func _physics_process(_delta: float) -> void:
	for body: Variant in _held_in.keys():
		var box := body as StoreBox
		if box == null or not is_instance_valid(box) or box.is_queued_for_deletion() or not box.is_inside_tree():
			_held_in.erase(body)
			continue
		if _box_held(box):
			continue
		_held_in.erase(body)
		if _catch != null and _catch.overlaps_body(box):
			Stores.server_shelve(box, self)
	if _held_in.is_empty():
		set_physics_process(false)


# --------------------------------------------------------------------------
# Replication
# --------------------------------------------------------------------------

func _push_state() -> void:
	if _readying or not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null or not is_inside_tree():
		return
	_rpc_state.rpc(_filled)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_state() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer != 0:
		_rpc_state.rpc_id(peer, _filled)


@rpc("authority", "call_remote", "reliable")
func _rpc_state(data: PackedByteArray) -> void:
	if not NetUtil.from_server(self):
		return
	if data.size() == _sockets.size():
		_filled = data
		_show_all()


# --------------------------------------------------------------------------
# Sockets and visuals (every peer)
# --------------------------------------------------------------------------

func _bind_sockets() -> void:
	_build_packed()
	_sockets.clear()
	var holder := get_node_or_null(SOCKETS)
	var source: Array[Node] = holder.get_children() if holder != null else []
	for node: Node in source:
		var socket := node as ShelfSocket
		if socket == null:
			continue
		if packed_columns > 0 and not socket.has_meta(PACKED_META):
			continue
		socket.shelf = self
		socket.index = _sockets.size()
		_sockets.append(socket)


## [member packed_columns] above 0: fill every board edge to edge with
## generated sockets (run time and the editor preview; never saved). The
## scene's own sockets are dropped at run time and hidden in the editor.
func _build_packed() -> void:
	var holder := get_node_or_null(SOCKETS)
	if packed_columns <= 0:
		if holder != null:
			for child: Node in holder.get_children():
				if child.has_meta(PACKED_META):
					holder.remove_child(child)
					child.queue_free()
				elif child is Node3D:
					(child as Node3D).visible = true
		return
	if not _packed_dirty:
		return
	_packed_dirty = false
	if holder == null:
		holder = Node3D.new()
		holder.name = SOCKETS
		add_child(holder)
	for child: Node in holder.get_children():
		if child.has_meta(PACKED_META) or not Engine.is_editor_hint():
			holder.remove_child(child)
			child.queue_free()
		elif child is Node3D:
			(child as Node3D).visible = false
	var boards := board_heights if not board_heights.is_empty() else PackedFloat32Array([0.0])
	var columns := packed_columns_for(_pool_size())
	_packed_built = columns
	var step := width / float(columns)
	var made := 0
	for side in (2 if two_sided else 1):
		# The back face turns round: its first column is on its viewer's left.
		var flip := 1.0 if side == 0 else -1.0
		var slot := 0
		for c in columns:
			for b in range(boards.size() - 1, -1, -1):
				var top := boards[b]
				var room := boards[b + 1] - top if b + 1 < boards.size() else 0.42
				var socket := ShelfSocket.new()
				socket.name = "Packed%d" % made
				socket.set_meta(PACKED_META, slot)
				if side == 1:
					socket.set_meta(BACK_META, true)
					socket.basis = Basis(Vector3.UP, PI)
				socket.position = Vector3(flip * (-width * 0.5 + step * (float(c) + 0.5)), top,
					flip * face_offset)
				socket.fit_size = Vector3(step * 0.88, clampf(room - 0.06, 0.12, 0.4), depth * 0.9)
				holder.add_child(socket)
				slot += 1
				made += 1


## Blocks per board on a packed shelf selling [param lines] products: at least
## [member packed_columns], more (down to [constant MIN_COLUMN] wide) until
## every line gets a block of its own. A shop range that still does not fit
## leaves the rest to the shop's other shelves ([method Stores.server_place_state]).
func packed_columns_for(lines: int) -> int:
	if packed_columns <= 0:
		return 0
	var boards := maxi(board_heights.size(), 1)
	var most := maxi(packed_columns, int(width / MIN_COLUMN))
	return clampi(ceili(float(lines) / float(boards)), packed_columns, most)


## Blocks one face of this shelf has for a range of [param lines] products
## (fixed sockets: the ones without their own item).
func face_slots(lines: int) -> int:
	if packed_columns > 0:
		return packed_columns_for(lines) * maxi(board_heights.size(), 1)
	var holder := get_node_or_null(SOCKETS)
	var n := 0
	if holder != null:
		for node: Node in holder.get_children():
			if node is ShelfSocket and (node as ShelfSocket).item == &"":
				n += 1
	return n


## Most lines one face sells: [member items] (or the shop's whole range), and
## [member back_items] on a two-sided shelf.
func _pool_size() -> int:
	var front := items.size() if not items.is_empty() else StoreCatalog.product_ids(business).size()
	if two_sided and not back_items.is_empty():
		return maxi(front, back_items.size())
	return front


func _show_all() -> void:
	for i in _sockets.size():
		_show_socket(i)


## Stock blocks and grab boxes are built once, at load, and kept: a sleeping
## shop interior hides and disables them (no draw calls, no physics bodies).
## Building them on every wake instead was a 13 ms hitch per visit to the
## grocery (900+ nodes and their MultiMesh buffers made and freed each time).
func _show_socket(i: int) -> void:
	var socket := _sockets[i]
	var id := _item_for(i)
	var units := socket.capacity() if Engine.is_editor_hint() else units_at(i)
	if _tier_locked(id):
		units = 0
	socket.show_item(id, units)


## Socket [param i]'s own item, else the shelf list (or the catalog) in order.
func _item_for(i: int) -> StringName:
	var socket := _sockets[i]
	if socket.item != &"":
		return socket.item
	var pool: Array[StringName] = items
	if socket.has_meta(BACK_META) and not back_items.is_empty():
		pool = back_items
	if pool.is_empty():
		pool = StoreCatalog.product_ids(business)
	if pool.is_empty():
		return &""
	if socket.has_meta(PACKED_META):
		# Sections: slots run column by column, so each item takes a block of
		# neighbouring columns from the top board to the bottom one. Each face
		# of a two-sided shelf has its own run.
		var slot := int(socket.get_meta(PACKED_META))
		var per_side := _sockets.size() / (2 if two_sided else 1)
		return pool[mini(slot * pool.size() / maxi(per_side, 1), pool.size() - 1)]
	# Count only sockets without their own item, so the list reads in order.
	var n := 0
	for j in i:
		if _sockets[j].item == &"":
			n += 1
	return pool[n % pool.size()]


## Editor: redraw the socket previews after an edit.
func refresh_preview() -> void:
	if not is_inside_tree() or _preview_queued:
		return
	_preview_queued = true
	# Bound method, not a lambda: dropped quietly if this node is freed first.
	_run_preview.call_deferred()


func _run_preview() -> void:
	_preview_queued = false
	if not is_inside_tree():
		return
	if Engine.is_editor_hint():
		_packed_dirty = true
	_bind_sockets()
	if Engine.is_editor_hint():
		_show_all()


func _rebuild_model() -> void:
	if not is_inside_tree():
		return
	var old := get_node_or_null(^"Model")
	if model == null:
		return
	if old != null and old.has_meta(&"from_scene") and old.get_meta(&"from_scene") == model.resource_path:
		return
	if old != null:
		old.free()
	var made := model.instantiate() as Node3D
	if made == null:
		return
	made.name = "Model"
	made.set_meta(&"from_scene", model.resource_path)
	add_child(made)
	move_child(made, 0)


## Editor button: replace the sockets with [member socket_count] new ones
## spread over the boards, front edge, facing +Z.
func generate_sockets() -> void:
	var holder := get_node_or_null(SOCKETS)
	if holder == null:
		holder = Node3D.new()
		holder.name = SOCKETS
		add_child(holder)
		holder.owner = _scene_owner()
	for child: Node in holder.get_children():
		holder.remove_child(child)
		child.free()
	var boards := board_heights if not board_heights.is_empty() else PackedFloat32Array([0.0])
	var per_board := ceili(float(socket_count) / float(boards.size()))
	var made := 0
	for side in (2 if two_sided else 1):
		var flip := 1.0 if side == 0 else -1.0
		var on_side := 0
		for b in boards.size():
			var on_board := mini(per_board, socket_count - on_side)
			if on_board <= 0:
				break
			var step := width / float(on_board)
			for c in on_board:
				var socket := ShelfSocket.new()
				socket.name = "Socket%d" % made
				if side == 1:
					socket.basis = Basis(Vector3.UP, PI)
				socket.position = Vector3(flip * (-width * 0.5 + step * (float(c) + 0.5)), boards[b],
					flip * face_offset)
				socket.fit_size = Vector3(minf(step * 0.85, 0.6), 0.36, depth * 0.85)
				holder.add_child(socket)
				socket.owner = _scene_owner()
				made += 1
				on_side += 1
	refresh_preview()


func _scene_owner() -> Node:
	if Engine.is_editor_hint() and get_tree() != null and get_tree().edited_scene_root != null:
		return get_tree().edited_scene_root
	return owner if owner != null else self


# --------------------------------------------------------------------------
# Placed by the crew (store build mode)
# --------------------------------------------------------------------------

## A shelf the crew bought in its own shop sells that shop's goods: the
## business comes from the saved state, or from the shop it stands in.
## A shelf moved in build mode also brings back what it sold ([member items],
## [member back_items]) and what it showed ([member _claim]), from the layout
## [Stores] parked when it was taken down.
func _adopt_placed_shop() -> void:
	if Engine.is_editor_hint() or not has_meta(PROP_ITEM_META):
		return
	var state: Variant = get_meta(&"save_state", {})
	var row: Dictionary = state if typeof(state) == TYPE_DICTIONARY else {}
	if String(row.get("business", "")) != "":
		business = StringName(row["business"])
	elif business == &"" and Stores != null:
		business = Stores.shop_at(global_position)
	var front := StoreShelf.ids_of(row.get("items", []))
	if not front.is_empty():
		items = front
	var back := StoreShelf.ids_of(row.get("back_items", []))
	if not back.is_empty():
		back_items = back
	# A gondola off a shop wall keeps its one stocked face.
	if row.get("two_sided") is bool:
		two_sided = bool(row["two_sided"])
	var claim: Variant = row.get("claim", {})
	if typeof(claim) == TYPE_DICTIONARY:
		_claim = (claim as Dictionary).duplicate()


## Saved item ids back to ids; one this build no longer has drops.
static func ids_of(raw: Variant) -> Array[StringName]:
	var out: Array[StringName] = []
	if typeof(raw) == TYPE_ARRAY or typeof(raw) == TYPE_PACKED_STRING_ARRAY:
		for entry: Variant in raw:
			if String(entry) != "" and ItemDB.has_item(StringName(String(entry))):
				out.append(StringName(String(entry)))
	return out


## Saved with a placed shelf so it reloads into its shop with its own
## sections; a fixture's (in the placed-prop group while its shop is owned)
## is only its shop.
func to_save_state() -> Dictionary:
	var out := {"business": String(business)}
	if not _fixture:
		if not items.is_empty():
			out["items"] = StoreShelf.names_of(items)
		if not back_items.is_empty():
			out["back_items"] = StoreShelf.names_of(back_items)
		if two_sided != _scene_two_sided:
			out["two_sided"] = two_sided
	return out


static func names_of(ids: Array[StringName]) -> Array:
	var out: Array = []
	for id: StringName in ids:
		out.append(String(id))
	return out


## What it sells, for [Stores] to park when the shelf is taken down: its
## sections, or the sockets' own items when those decide.
func layout_items() -> Array[StringName]:
	if not items.is_empty():
		return items.duplicate()
	for socket: ShelfSocket in _sockets:
		if socket.item != &"":
			return sold_items()
	return []


## The fit-out item this shelf goes back in the bag as.
func kit_id() -> StringName:
	return StringName(get_meta(PROP_ITEM_META, kit_item))


## Server, build mode DESTROY ([method BuildController._server_destroy] calls
## this before the shelf goes): its units never left the shop's stockroom
## ([Stores] keeps one stock per shop), so nothing is lost; the layout is
## parked so the kit, placed again in this shop, sells and shows the same.
func spill_contents() -> void:
	if not NetUtil.is_server(self) or Engine.is_editor_hint() or business == &"" or Stores == null \
			or not Stores.owned(business):
		return
	Stores.server_park_shelf(self)


## Where a shopper stands to look at this shelf: one spot per stocked face.
func browse_points(gap: float = 0.75) -> Array[Vector3]:
	var front := global_transform.basis.z
	front.y = 0.0
	front = front.normalized() if front.length_squared() > 0.001 else Vector3.BACK
	var reach := absf(face_offset) + depth * 0.5 + gap
	var out: Array[Vector3] = [global_position + front * reach]
	if two_sided:
		out.append(global_position - front * reach)
	return out


# --------------------------------------------------------------------------
# Build mode: fixtures of an owned shop are furniture too
# --------------------------------------------------------------------------

## A stock fixture of a shop the crew owns works like the shelves it placed:
## in the placed-prop group with [member kit_item] as its item and its body on
## the PlacedProp layer, so build mode DESTROY takes it down
## ([method WorldRuntime.despawn_placed] retires a scene prop: hidden, saved,
## sent to late joiners) and the kit goes in the bag. Every peer, from the
## replicated shop state.
func _sync_takeable() -> void:
	if Engine.is_editor_hint() or not _fixture or not is_inside_tree():
		return
	var on := kit_item != &"" and business != &"" and Stores != null and Stores.owned(business) \
		and not is_retired()
	var changed := false
	if on and not (is_in_group(PlacedProp.GROUP) and get_meta(PROP_ITEM_META, &"") == kit_item):
		add_to_group(PlacedProp.GROUP)
		set_meta(PROP_ITEM_META, kit_item)
		changed = true
	elif not on and (is_in_group(PlacedProp.GROUP) or has_meta(PROP_ITEM_META)):
		if is_in_group(PlacedProp.GROUP):
			remove_from_group(PlacedProp.GROUP)
		if has_meta(PROP_ITEM_META):
			remove_meta(PROP_ITEM_META)
		changed = true
	for node: Node in get_children():
		var body := node as CollisionObject3D
		if body == null or body is Area3D:
			continue
		# A retired scene prop keeps its real layer aside until it comes back.
		var key := &"scene_prop_layer"
		var layer := int(body.get_meta(key)) if body.has_meta(key) else body.collision_layer
		var want := layer | WorldProp.BODY_LAYER if on else layer & ~WorldProp.BODY_LAYER
		if want == layer:
			continue
		if body.has_meta(key):
			body.set_meta(key, want)
		else:
			body.collision_layer = want
	if changed:
		_mark_saved()


## Its saved state changed ([SavePropCache] tracks this script).
func _mark_saved() -> void:
	if Engine.is_editor_hint() or not is_inside_tree() or SaveGame == null:
		return
	SaveGame.mark_dirty(self)


## [method live_in]'s count for every business at once (business -> shelves):
## one walk over the shelves.
static func live_counts(tree: SceneTree) -> Dictionary:
	var out := {}
	if tree == null:
		return out
	for node: Node in tree.get_nodes_in_group(&"store_shelf"):
		var shelf := node as StoreShelf
		if shelf != null and shelf.business != &"" and not shelf.is_retired() \
				and not shelf.has_meta(&"build_ghost"):
			out[shelf.business] = int(out.get(shelf.business, 0)) + 1
	return out


## Shelves in [param business]'s shop that count for sales: placed ones plus
## stock fixtures still standing.
static func live_in(business_id: StringName, tree: SceneTree) -> Array[StoreShelf]:
	var out: Array[StoreShelf] = []
	if tree == null or business_id == &"":
		return out
	for node: Node in tree.get_nodes_in_group(&"store_shelf"):
		var shelf := node as StoreShelf
		if shelf != null and not shelf.is_retired() and shelf.business == business_id \
				and not shelf.has_meta(&"build_ghost"):
			out.append(shelf)
	return out
