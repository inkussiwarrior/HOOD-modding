extends Node

## Autoload: Stores
##
## Running a business the crew bought on realestate.c0m ([Turf]). Each one
## keeps stock per item ([StoreCatalog]: the real items its vendor sells)
## and a till.
##
##   Customers  while somebody is near the shop, citizens walk in, browse a
##              shelf, pay at the counter and leave ([PedStateShop]). Out of
##              sight, sales tick over on a timer instead.
##   Stock.gom  the store computer's order app ([StoreManagerWindow]). An
##              order is paid from the family bank; one to two minutes later
##              a van parks at the store's [StoreSpot] VAN marker, opens up,
##              and holds one [StoreBox] per box ordered.
##   Shelves    [StoreShelf] sockets show the stock as real items. The crew
##              takes from its own shelves for free; a box thrown onto a
##              shelf adds its units.
##   Earnings   the till fills from sales; Earnings.exe moves it to the bank.
##   Calls      when the last unit sells the shopkeeper phones the crew.
##   Launder    any owned shop washes pocket cash into the family bank, one
##              batch at a time ([method server_launder]): the cash leaves the
##              pocket at once and lands in the bank when the batch's real-time
##              timer ends (no ATM weekly cap). The laundromat
##              ([method TurfCatalog.is_launder]) sells nothing and launders
##              bigger, faster batches with its own perks ([StoreCatalog]).
##
## Shopping in any shop with shelves (owned or not) also lives here: goods
## taken off a shelf are tagged unpaid ([Inventory], [ItemPickup]) until the
## vendor rings them up ("Buy Items"). Walking out of the shop with them fills
## the vendor's suspicion eye; at full the cops are called.
##
## Server-authoritative, replicated whole, saved under the household's
## `"stores"` key.

signal stores_changed

## While [signal stores_changed] is being emitted: the one business the
## change is about (a sale, an order, a box shelved, a perk). &"": anything
## may have changed. A listener that follows one shop skips the others'
## ([method StoreShelf._on_stores_changed]): with ten shops a sale lands every
## few seconds, and every shelf in the world working its display out again
## cost a 19 ms frame on the dev PC each time.
var change_of: StringName = &""
## With [member change_of]: only units of stock moved (a sale, a unit taken
## or put back). Nothing a quest row or pin shows.
var change_is_stock := false

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
const VAN_SCENE := "res://scenes/vehicles/base_van.tscn"
const PUSH_EVERY := 0.4
const VAN_OPEN_DELAY := 1.4
## Stock boxes a van's fresh load builds per frame ([method _tick_loads]).
const VAN_LOAD_PER_FRAME := 1
const VAN_LEAVE_SECONDS := 25.0
## The stock van goes this long after its bay was left with nothing in it (the
## last box carried, thrown or pocketed out); a box put back in time keeps it.
const VAN_EMPTY_SECONDS := 2.0
## A player's feet this close to the bay box (sides, rear sill; m), or from its
## floor up onto the roof, hold the van: it never vanishes from under them.
const VAN_STAND_MARGIN := 0.45
const VAN_STAND_BELOW := 0.15
const VAN_STAND_ABOVE := 1.0
## An arrived order's van pulls in only once a player's body is this close to
## its spot (m). Far off (a heist across town) the order waits, arrived, and
## the van is there by the time the crew gets back ([method _try_van]).
const VAN_CALL_RANGE := 120.0
## Seconds between tries when the van or a box of its load cannot spawn (the
## prop spawner is full, every VAN spot is blocked).
const VAN_RETRY_SECONDS := 3.0
## Seconds of failed tries, with a player in range, before the boxes still
## owed go straight into the shop's stock ([method _stockroom_delivery]).
const VAN_GIVE_UP_SECONDS := 60.0
## An order whose timer runs out while a heist, mission, HQ raid or turf fight
## is on ([method van_blocker]) waits; the van comes this many seconds after it
## ends ([method _tick_order]): enough to bridge the run's end, its summary and
## the trip home without the van popping in mid-teleport.
const VAN_AFTER_JOB := 5.0
const CUSTOMER_FAR := 60.0
## Game seconds a customer may be listed at most ([method _prune_customers]):
## past it the slot is freed whatever it is doing. A visit ends long before
## ([constant PedStateShop.GIVE_UP_SECONDS] per route, two routes at most).
const CUSTOMER_LIFETIME := 300.0
## A customer back from a scare shops again only this young (s) and only if
## it has not paid yet; otherwise it walks out ([method _resume_customer]).
const CUSTOMER_RESUME_AGE := 150.0
const TILL_SCENE := "res://scenes/props/store_till.tscn"
const TILL_EVERY := 1.0
## Server: seconds between customer and stock van upkeep passes
## ([method _prune_customers], [method _tick_vans]).
const UPKEEP_EVERY := 0.1
## Server: seconds before a crew with no shop is asked again for its shops
## ([method _tick_shop_turn]).
const SHOP_RING_RETRY := 0.5
## Shoplifting: seconds outside the shop with unpaid goods until the vendor
## calls the cops, and how fast the eye calms down once you are back inside.
const THEFT_SECONDS := 14.0
const THEFT_DRAIN_SECONDS := 4.0
const THEFT_TICK := 0.25
## Shops without a [SaleCounter]: goods this close to the spot in front of
## the vendor count as on the counter, and this far from the vendor counts
## as out of the shop when there is no [BuildingInterior] around it.
const COUNTER_REACH := 1.8
const SHOP_REACH := 10.0
## [method shop_at] looks this far above the point it is given: callers pass
## floor-level points (a player's feet, a placed prop's origin), and some shop
## floors sit a hair under their hollow's bottom face (Eastside Gas).
const FLOOR_LIFT := 0.25
## Customers pay this far in front of the vendor, or just past the shop's
## [SaleCounter] when it reaches further ([method _counter_reach]).
const CUSTOMER_COUNTER_REACH := 1.35
## A shelf face's browse spot is checked for walls along a ray this high off
## the floor (between the sale shelf's boards; [method _face_in_shop]).
const FACE_RAY_HEIGHT := 0.75
## Paid counter goods fly into the buyer's bag one after another, this far apart.
const BAG_STAGGER := 0.08
const BAG_FULL_TEXT := "Pockets full. The rest is on the counter."
## Paid for in the hands, and the bag took only part of the pile.
const BAG_FULL_HANDS_TEXT := "Pockets full. You're holding the rest."
const THEFT_LINES: Array[String] = [
	"Hey! You didn't pay for that!",
	"Thief! Somebody call the cops!",
	"Get back here with my stuff!",
]

## id (String) -> { stock: {product: units}, till, sold, revenue, collected,
## order: {boxes: [product], units: {product: per box}, eta, arrived, left: [product],
## emptied (the van left with its bay empty; the boxes are out in the world)},
## warned, log: [] }
var _stores: Dictionary = {}

# Server only.
var _dirty := false
## Host: each shop's row as the clients last got it ([method _push_state]).
var _sent_rows: Dictionary = {}
var _push_left := 0.0
var _sale_in: Dictionary = {}
var _customer_in: Dictionary = {}
var _customers: Dictionary = {} ## id -> Array[Node]
var _vans: Dictionary = {} ## id -> Vehicle
var _boxes: Dictionary = {} ## id -> Array[Node]
var _van_leave: Dictionary = {} ## id -> seconds
var _van_ready: Dictionary = {} ## id -> true once the van's load is in
## id -> {van, wait (s to the doors opening), placed (boxes of this load in),
## open}: a van building its load ([method _tick_loads]).
var _van_loads: Dictionary = {}
var _van_empty: Dictionary = {} ## id -> seconds its bay has stood empty
## id -> {StoreBox instance id: {product, handled}}: every box of the order out
## in the world; `handled` once a player has held it ([method _prune_boxes]).
var _box_rows: Dictionary = {}
var _van_retry: Dictionary = {} ## id -> seconds to the next van / box spawn try
var _van_stuck: Dictionary = {} ## id -> seconds of failed tries, a player near
var _van_blocked_told: Dictionary = {} ## id -> true once told its spot is blocked
## id -> seconds left of [constant VAN_AFTER_JOB] after the job an order
## waited for ended (not saved: a load starts it again).
var _van_hold: Dictionary = {}
var _employees: Dictionary = {} ## id -> StoreEmployeeNpc ([method _tick_employees])
var _employee_stands: Dictionary = {} ## id -> Transform3D, once the navmesh is up
var _employee_left := 0.0
## Seconds since the last [method _tick_employees] pass (its step).
var _employee_owed := 0.0
## Server: id -> seconds until the off-screen employee shelves his next box
## ([method _tick_employee_sim]). Not saved: a load starts the box again.
var _employee_sim_left: Dictionary = {}
## Server: id -> seconds before Auto Restock tries again after a refused
## order (short bank, no shelves; [method _tick_auto_restock]).
var _auto_restock_wait: Dictionary = {}
## Server: id -> true once the crew heard Auto Restock can't pay (until an
## order goes out).
var _auto_restock_told: Dictionary = {}
## Smoke: boxes the off-screen employee has shelved this session.
var employee_sim_boxes := 0
## Server: owned shops take turns at their sales tick in [method _process],
## one a frame ([method _tick_shop_turn]): this round's list and whose turn
## is next.
var _shop_ring: Array[StringName] = []
var _shop_turn := 0
## Seconds before an empty [member _shop_ring] is looked up again.
var _shop_ring_wait := 0.0
## [method _process] seconds this session, and when each shop last had its
## turn (id -> seconds): a turn ticks the time since.
var _shop_clock := 0.0
var _shop_seen: Dictionary = {}
## Seconds the customer and van upkeep is behind ([constant UPKEEP_EVERY]).
var _upkeep_owed := 0.0

## Server: "business|peer" -> 0..1 shoplifting meter.
var _theft: Dictionary = {}
var _theft_left := 0.0
var _theft_warned: Dictionary = {} ## "business|peer" -> true once told

# Every peer.
var _till_left := 0.0
var _tills: Dictionary = {} ## id -> till node
var _interiors: Dictionary = {} ## id -> BuildingInterior
var _shelf_seen: Dictionary = {} ## id -> shelf count last told
## Vendor node path (String) -> 0..1, the highest shoplifting meter on them.
var _vendor_theft: Dictionary = {}
## Smoke / dev: laundering timers run this many times faster.
var launder_speed := 1.0
## Smoke / dev: seconds of failed van tries before the stockroom takes the
## boxes ([constant VAN_GIVE_UP_SECONDS]).
var van_give_up_seconds := VAN_GIVE_UP_SECONDS


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_hook.call_deferred()


func _hook() -> void:
	if Net != null and not Net.peer_ready.is_connected(_on_peer_ready):
		Net.peer_ready.connect(_on_peer_ready)
	if Net != null and not Net.session_ended.is_connected(_on_session_ended):
		Net.session_ended.connect(_on_session_ended)
	if SaveGame != null and not SaveGame.household_wiped.is_connected(reset):
		SaveGame.household_wiped.connect(reset)
	if Turf != null and not Turf.business_bought.is_connected(_on_business_bought):
		Turf.business_bought.connect(_on_business_bought)


func reset() -> void:
	_free_live()
	_drop_live()
	_stores.clear()
	_changed()


# --------------------------------------------------------------------------
# Queries (every peer)
# --------------------------------------------------------------------------

func owned(id: StringName) -> bool:
	return Turf != null and Turf.shop_bought(id)


func owned_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for row: Dictionary in TurfCatalog.businesses():
		var id := StringName(row["id"])
		if owned(id):
			out.append(id)
	return out


func store_row(id: StringName) -> Dictionary:
	return _stores.get(String(id), {})


func stock(id: StringName, product: StringName) -> int:
	return int((store_row(id).get("stock", {}) as Dictionary).get(String(product), 0))


func total_stock(id: StringName) -> int:
	var total := 0
	var shelf: Dictionary = store_row(id).get("stock", {})
	for key: Variant in shelf:
		total += int(shelf[key])
	return total


## Shops the crew does not own are stocked by their vendor and always look full.
func fill_ratio(id: StringName, product: StringName) -> float:
	if not owned(id):
		return 1.0
	return clampf(float(stock(id, product)) / float(StoreCatalog.full_units(product)), 0.0, 1.0)


func till(id: StringName) -> int:
	return int(store_row(id).get("till", 0))


func order(id: StringName) -> Dictionary:
	return store_row(id).get("order", {})


func has_order(id: StringName) -> bool:
	return not order(id).is_empty()


func order_eta(id: StringName) -> float:
	return maxf(0.0, float(order(id).get("eta", 0.0)))


func order_arrived(id: StringName) -> bool:
	return bool(order(id).get("arrived", false))


## The order's timer has run out but a heist or mission is on: the van waits
## until it ends ([method van_blocker], [constant VAN_AFTER_JOB]).
func order_waiting(id: StringName) -> bool:
	var job := order(id)
	return bool(job.get("waiting", false)) and not bool(job.get("arrived", false))


## Host: why a stock van may not come now ("" = it may): a heist or mission
## from its ready check to its summary (return trip included), an HQ raid or a
## turf fight ([method WorldEvents.session_blocker]). Phone jobs and weed deals
## do not hold it (a crewmate always has one going).
func van_blocker() -> String:
	return WorldEvents.session_blocker() if WorldEvents != null else ""


func boxes_left(id: StringName) -> int:
	return (order(id).get("left", []) as Array).size()


## The order's van has been unloaded and gone; its boxes wait out in the world.
func van_emptied(id: StringName) -> bool:
	return bool(order(id).get("emptied", false))


## Units in one box of [param product] in [param id]'s order: the size it was
## ordered at (older orders keep their smaller boxes), else today's box.
func order_box_units(id: StringName, product: StringName) -> int:
	var sizes: Variant = order(id).get("units", {})
	if typeof(sizes) == TYPE_DICTIONARY and (sizes as Dictionary).has(String(product)):
		return maxi(1, int(sizes[String(product)]))
	return StoreCatalog.box_units(product)


## Units of [param product] still on their way or in the van (boxes not shelved).
func incoming_units(id: StringName, product: StringName) -> int:
	var boxes := (order(id).get("left", []) as Array).count(String(product))
	return boxes * order_box_units(id, product) if boxes > 0 else 0


func sales_log(id: StringName) -> Array:
	return store_row(id).get("log", [])


func stock_call_line(id: StringName) -> String:
	return "Boss, it's %s. The shelves are fucking empty and people are walking right back out. Order us some stock before I sell my chair." \
		% Turf.shop_name(id)


# --------------------------------------------------------------------------
# Requests
# --------------------------------------------------------------------------

## `basket` is {product: boxes}.
func request_order(id: StringName, basket: Dictionary) -> void:
	var plain := _plain_basket(basket)
	if NetUtil.is_server(self):
		_toast_why(server_order(id, plain), UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_order.rpc_id(NetUtil.SERVER_ID, String(id), plain)


func request_collect(id: StringName) -> void:
	if NetUtil.is_server(self):
		server_collect(id, UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_collect.rpc_id(NetUtil.SERVER_ID, String(id))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_order(id: String, basket: Dictionary) -> void:
	if NetUtil.is_server(self):
		_toast_why(server_order(StringName(id), _plain_basket(basket)), NetUtil.sender_player(self))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_collect(id: String) -> void:
	if NetUtil.is_server(self):
		server_collect(StringName(id), NetUtil.sender_player(self))


## "" when the order is placed. [param auto]: the employee's own order
## (Auto Restock, [method server_auto_restock]): told as his, and it leaves the
## crew's usual box counts ([method usual_boxes]) as they were.
func server_order(id: StringName, basket: Dictionary, auto: bool = false) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	if not owned(id):
		return "That business isn't ours."
	if has_order(id):
		return "A delivery is already on its way."
	var boxes := StoreCatalog.basket_boxes(basket)
	if boxes <= 0:
		return "The basket is empty."
	if boxes > StoreCatalog.MAX_BOXES:
		return "The van takes %d boxes at most." % StoreCatalog.MAX_BOXES
	var cost := StoreCatalog.basket_cost(id, basket)
	if not GameState.bank_try_spend(cost):
		return "The family bank is short %s." % GameState.format_money(cost - GameState.bank_balance())
	var list: Array = []
	var sizes := {}
	for key: Variant in basket:
		sizes[String(key)] = StoreCatalog.box_units(StringName(key))
		for i in int(basket[key]):
			list.append(String(key))
	var row := _row(id)
	row["order"] = {
		"boxes": list.duplicate(),
		"left": list.duplicate(),
		"units": sizes,
		"eta": randf_range(StoreCatalog.VAN_SECONDS.x, StoreCatalog.VAN_SECONDS.y)
				* StoreCatalog.delivery_mult(perk_level(id, StoreCatalog.PERK_DELIVERY)),
		"arrived": false,
	}
	var setup: Dictionary = row.get("setup", {})
	if not setup.is_empty() and not bool(setup.get("done", false)):
		setup["ordered"] = int(setup.get("ordered", 0)) + boxes
	if auto:
		_toast_all(Loc.plural("%s: %s ordered %d box of stock for %s.", "%s: %s ordered %d boxes of stock for %s.", boxes)
			% [Turf.shop_name(id), employee_name(id), boxes, GameState.format_money(cost)], true)
	else:
		# What the crew orders of each line is what Auto Restock orders again.
		var usual: Dictionary = row.get("usual", {}) if typeof(row.get("usual")) == TYPE_DICTIONARY else {}
		for key: Variant in basket:
			if int(basket[key]) > 0:
				usual[String(key)] = clampi(int(basket[key]), 1, StoreCatalog.FULL_BOXES)
		row["usual"] = usual
		_toast_all(Loc.plural("%s: %d box ordered for %s.", "%s: %d boxes ordered for %s.", boxes)
			% [Turf.shop_name(id), boxes, GameState.format_money(cost)], true)
	_check_setup(id)
	_changed(id)
	return ""


func server_collect(id: StringName, player: Player) -> void:
	if not NetUtil.is_server(self) or not owned(id):
		return
	var row := _row(id)
	var cash := int(row.get("till", 0))
	if cash <= 0:
		_toast_one(player, "The till is empty.", false)
		return
	row["till"] = 0
	row["collected"] = int(row.get("collected", 0)) + cash
	GameState.bank_add(cash)
	Sfx.play_ui(&"money", -10.0)
	_toast_all("%s: %s from the till went to the family bank." % [Turf.shop_name(id),
		GameState.format_money(cash)], true)
	_changed(id)


## Server: a [StoreBox] landed on a [StoreShelf].
func server_shelve(box: StoreBox, shelf: StoreShelf) -> void:
	if not NetUtil.is_server(self) or box == null or box.is_queued_for_deletion():
		return
	if box.business != shelf.business or not owned(box.business):
		return
	var id := box.business
	var row := _row(id)
	var shelf_stock: Dictionary = row["stock"]
	var key := String(box.product)
	var added := maxi(box.units, 1)
	shelf_stock[key] = int(shelf_stock.get(key, 0)) + added
	_restock_pop(shelf.get_path(), box.global_position, box.product, added)
	if multiplayer.multiplayer_peer != null:
		_restock_pop.rpc(shelf.get_path(), box.global_position, box.product, added)
	row["warned"] = false
	var tracked: Array = _boxes.get(String(id), [])
	tracked.erase(box)
	(_box_rows.get(String(id), {}) as Dictionary).erase(box.get_instance_id())
	var left: Array = (row.get("order", {}) as Dictionary).get("left", [])
	left.erase(key)
	Sfx.play_at(&"place", shelf, -6.0, 0.9)
	box.queue_free()
	if has_order(id) and left.is_empty():
		_finish_order(id)
	_changed(id)


## Every peer: "+N [icon]" over the shelf a box was just thrown onto.
@rpc("authority", "call_remote", "reliable")
func _restock_pop(shelf_path: NodePath, at: Vector3, product: StringName, units: int) -> void:
	var shelf := get_node_or_null(shelf_path) as Node3D
	if shelf == null:
		return
	WorldPop.item_gain(shelf, at + Vector3.UP * 0.35, units, product)


## Server: a walking customer reached the counter.
func server_customer_paid(id: StringName, npc: Node) -> void:
	if NetUtil.is_server(self):
		if is_instance_valid(npc):
			npc.set_meta(&"store_customer_paid", true)
		_sell(id)


## Server: the crew took [param n] of [param item] off its own shelf. Free,
## but it leaves the stock.
func server_take_stock(id: StringName, item: StringName, n: int) -> void:
	if not NetUtil.is_server(self) or not owned(id):
		return
	var row := _row(id)
	var shelf: Dictionary = row["stock"]
	var key := String(item)
	shelf[key] = maxi(0, int(shelf.get(key, 0)) - maxi(n, 0))
	_changed(id, true)


## Server: [param n] of [param item] went back onto [param id]'s own shelf
## (scrolled off a pile in the hands, [method StoreShelf.server_return_unit]).
func server_return_stock(id: StringName, item: StringName, n: int) -> void:
	if not NetUtil.is_server(self) or not owned(id) or n <= 0:
		return
	var row := _row(id)
	var shelf: Dictionary = row["stock"]
	var key := String(item)
	shelf[key] = int(shelf.get(key, 0)) + n
	_changed(id, true)


## Server: other shelves of [param id] give up to [param units] of
## [param item] they show, for [param keep] (a shelf just moved, claiming back
## what it showed). Returns the units freed.
func server_free_shown(id: StringName, item: StringName, units: int, keep: Node) -> int:
	var freed := 0
	for node: Node in get_tree().get_nodes_in_group(&"store_shelf"):
		if freed >= units:
			break
		var shelf := node as StoreShelf
		if shelf == null or shelf == keep or shelf.business != id or shelf.is_retired():
			continue
		freed += shelf.server_drop_shown(item, units - freed)
	return freed


## [method shown_elsewhere] for every item at once (item -> units): one walk
## over the shelves for a shelf working out its whole display.
func shown_elsewhere_all(id: StringName, skip: Node) -> Dictionary:
	var total := {}
	for node: Node in get_tree().get_nodes_in_group(&"store_shelf"):
		var shelf := node as StoreShelf
		if shelf == null or shelf == skip or shelf.business != id:
			continue
		var shown := shelf.shown_counts()
		for item: Variant in shown:
			total[item] = int(total.get(item, 0)) + int(shown[item])
	return total


## Units of [param item] already on show on [param id]'s shelves other than
## [param skip] (shelves share the shop's stock).
func shown_elsewhere(id: StringName, item: StringName, skip: Node) -> int:
	var total := 0
	for node: Node in get_tree().get_nodes_in_group(&"store_shelf"):
		var shelf := node as StoreShelf
		if shelf == null or shelf == skip or shelf.business != id:
			continue
		total += int(shelf.shown_counts().get(item, 0))
	return total


# --------------------------------------------------------------------------
# Shopping (shelves, counter, shoplifting)
# --------------------------------------------------------------------------

## Display name of a shop: its Turf name, or a plain fallback.
func shop_label(id: StringName) -> String:
	if not TurfCatalog.business(id).is_empty():
		return Turf.shop_name(id)
	return "the shop"


## The shopkeeper who sells [param id]'s shelves.
func shop_vendor(id: StringName) -> Npc:
	var vendor := Turf.vendor_node(id) as Npc if Turf != null else null
	if vendor != null:
		return vendor
	for group: StringName in [&"store_shelf", SaleCounter.GROUP]:
		for node: Node in get_tree().get_nodes_in_group(group):
			if StringName(node.get(&"business")) != id or not node.has_method(&"vendor"):
				continue
			var found := node.call(&"vendor") as Npc
			if found != null:
				return found
	return null


## Shop whose shelves [param npc] sells, or &"" (no shelves: the shop window).
func shelf_business_of(npc: Node) -> StringName:
	if npc == null:
		return &""
	for node: Node in get_tree().get_nodes_in_group(&"store_shelf"):
		var shelf := node as StoreShelf
		if shelf != null and shelf.business != &"" and shelf.vendor() == npc:
			return shelf.business
	return &""


## True when [param pos] is inside [param id]'s shop: the building around the
## vendor, or a few metres from them where there is none.
func in_shop(id: StringName, pos: Vector3) -> bool:
	var vendor := shop_vendor(id)
	if vendor == null:
		return true
	var hollow := _hollow_at(vendor.global_position)
	if hollow != null:
		return hollow.holds_point(pos, 0.6)
	return pos.distance_to(vendor.global_position) <= SHOP_REACH


## Unpaid goods from [param id] lying on its counter.
func counter_pickups(id: StringName) -> Array[ItemPickup]:
	var out: Array[ItemPickup] = []
	var counters := 0
	for node: Node in get_tree().get_nodes_in_group(SaleCounter.GROUP):
		var counter := node as SaleCounter
		if counter == null or counter.business != id:
			continue
		counters += 1
		out.append_array(counter.unpaid_pickups())
	if counters > 0:
		return out
	var vendor := shop_vendor(id)
	if vendor == null:
		return out
	var spot := _vendor_spot(vendor)
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
		var pickup := node as ItemPickup
		if pickup == null or pickup.unpaid != String(id) or pickup.is_hand_proxy():
			continue
		var flat := pickup.global_position - spot
		flat.y = 0.0
		if flat.length() <= COUNTER_REACH:
			out.append(pickup)
	return out


## Where goods from [param id] are paid for, for guides ([PayGuide]):
## { "at": floor point (world), "radius": metres, "counter": bool }. The
## first [SaleCounter] of the shop (its box's footprint, standing on the
## counter top), else the spot in front of the vendor. {} when neither exists.
func pay_spot(id: StringName) -> Dictionary:
	for node: Node in get_tree().get_nodes_in_group(SaleCounter.GROUP):
		var counter := node as SaleCounter
		if counter == null or counter.business != id:
			continue
		var shape := counter.get_node_or_null(^"Shape") as CollisionShape3D
		var box := shape.shape as BoxShape3D if shape != null else null
		if box == null:
			return {"at": counter.global_position, "radius": 0.6, "counter": true}
		var scaled := box.size * shape.global_basis.get_scale()
		var base := shape.global_position - Vector3.UP * scaled.y * 0.5
		return {"at": base, "radius": clampf(minf(scaled.x, scaled.z) * 0.5, 0.35, 0.85), "counter": true}
	var vendor := shop_vendor(id)
	if vendor == null:
		return {}
	var spot := _vendor_spot(vendor)
	spot.y = vendor.global_position.y
	return {"at": spot, "radius": COUNTER_REACH * 0.6, "counter": false}


## The pay spot of a shop without a counter: a metre in front of the vendor.
func _vendor_spot(vendor: Node3D) -> Vector3:
	var forward := -vendor.global_transform.basis.z
	forward.y = 0.0
	return vendor.global_position + forward.normalized() * 1.0 if forward.length_squared() > 0.01 \
		else vendor.global_position


## What [param player] would pay [param id]'s vendor: goods on the counter,
## in the hands and in the pockets. { count, value }.
func checkout_total(id: StringName, player: Player) -> Dictionary:
	var count := 0
	var value := 0
	for pickup: ItemPickup in _checkout_pickups(id, player):
		count += pickup.count
		value += StoreCatalog.unit_price(pickup.item_id) * pickup.count
	if player != null and player.inventory != null:
		var row: Dictionary = player.inventory.unpaid_totals(StoreCatalog.unit_price).get(String(id), {})
		count += int(row.get("count", 0))
		value += int(row.get("value", 0))
	return {"count": count, "value": value}


func _checkout_pickups(id: StringName, player: Player) -> Array[ItemPickup]:
	var out := counter_pickups(id)
	if player != null and player.carry != null:
		var held := player.carry.holding as ItemPickup
		if held != null and is_instance_valid(held) and held.unpaid == String(id) and not out.has(held):
			out.append(held)
	for pickup: ItemPickup in left_goods(id, player):
		if not out.has(pickup):
			out.append(pickup)
	return out


## Unpaid goods from [param id] that [param player] carried out of the shop
## and let go of there: stowed in a trunk, a van or a cabinet, set down or
## thrown in the street ([member ItemPickup.unpaid_by]). They still count as
## theirs: the shopkeeper's eye fills and Buy Items rings them up (paid where
## they lie). Goods put down inside the shop are not counted.
func left_goods(id: StringName, player: Player) -> Array[ItemPickup]:
	var out: Array[ItemPickup] = []
	if player == null:
		return out
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.UNPAID_GROUP):
		var pickup := node as ItemPickup
		if pickup == null or pickup.unpaid != String(id) or pickup.unpaid_by != player.peer_id:
			continue
		if pickup.net_carried_by != 0 or pickup.is_hand_proxy() or pickup.is_queued_for_deletion():
			continue
		if not in_shop(id, pickup.global_position):
			out.append(pickup)
	return out


## Server: [param player] pays [param id]'s vendor for everything they brought.
## { "text": the vendor's line, "paid": bool }.
func server_checkout(id: StringName, player: Player) -> Dictionary:
	if not NetUtil.is_server(self) or player == null:
		return {"text": "...", "paid": false}
	var total := checkout_total(id, player)
	var count := int(total["count"])
	var value := int(total["value"])
	if count <= 0:
		return {"text": "Grab what you want off the shelves and bring it to the counter.",
			"paid": false}
	# Cash first; a legit counter puts the rest on the card ([CardSellers]).
	var seller := CardSellers.for_store(id)
	if not GameState.try_pay(value, seller, player):
		if GameState.cash_only_short(value, seller, player):
			return {"text": "Cash only. That's %s." % GameState.format_money(value), "paid": false}
		return {"text": "That's %s. You're %s short." % [GameState.format_money(value),
			GameState.format_money(value - GameState.funds_for(seller, player))], "paid": false}
	# Goods in the hands fly in first, then the counter's, like one bagging.
	var on_counter := counter_pickups(id)
	# Goods left outside (a trunk, the street) are paid where they lie.
	var left := left_goods(id, player)
	var goods: Array[ItemPickup] = []
	for pickup: ItemPickup in _checkout_pickups(id, player):
		pickup.set_unpaid("")
		if not on_counter.has(pickup) and not left.has(pickup):
			goods.append(pickup)
	goods.append_array(on_counter)
	player.inventory.clear_unpaid(String(id))
	_set_theft(id, player.peer_id, 0.0)
	bag_paid_goods(goods, player)
	return {"text": Loc.plural("%d item, %s. Pleasure doing business.",
		"%d items, %s. Pleasure doing business.", count) % [count, GameState.format_money(value)],
		"paid": true}


## Server: goods [param player] just paid for on the counter or in their
## hands go into their bag, one after another ([constant BAG_STAGGER]), each
## flying into them the way an E pickup does ([method ItemPickup.server_pocket]);
## a pile in the hands leaves them ([method CarryController.server_pocket_held]).
## Hands-only goods ([member ItemData.carry_only]) on the counter are set down
## in front of them instead ([method WorldRuntime.give_item]); in the hands
## they stay there. What the bag can't take stays where it was, paid, and
## they get [constant BAG_FULL_TEXT] (or [constant BAG_FULL_HANDS_TEXT]).
func bag_paid_goods(goods: Array[ItemPickup], player: Player) -> void:
	if not NetUtil.is_server(self) or player == null or goods.is_empty():
		return
	var state := {"left": goods.size(), "full": false, "hands": false}
	for i in goods.size():
		var pickup := goods[i]
		var step := func() -> void:
			# Freed meanwhile (pocketed, despawned, the buyer left): nothing to do.
			if is_instance_valid(pickup) and is_instance_valid(player):
				var held := _held_by(pickup, player)
				if not _bag_one(pickup, player):
					state["hands" if held else "full"] = true
			state["left"] = int(state["left"]) - 1
			if int(state["left"]) == 0 and is_instance_valid(player):
				if bool(state["full"]):
					_toast_one(player, BAG_FULL_TEXT, false)
				elif bool(state["hands"]):
					_toast_one(player, BAG_FULL_HANDS_TEXT, false)
		if i == 0:
			step.call()
		else:
			get_tree().create_timer(BAG_STAGGER * i).timeout.connect(step)


## One paid counter stack into [param player]'s bag. False when the bag ran
## out of room for it. Stacks someone picked up meanwhile are left alone.
func _bag_one(pickup: ItemPickup, player: Player) -> bool:
	if pickup.is_queued_for_deletion() or pickup.unpaid != "" or pickup.is_money_bag():
		return true
	if player.is_dead() or player.inventory == null:
		return true
	if _held_by(pickup, player):
		# Hands-only goods just stay in the hands.
		if not player.carry.can_pocket_held():
			return true
		player.carry.server_pocket_held(true)
		return player.carry.holding != pickup
	if pickup.has_meta(&"carrier_peer"):
		return true
	var item := ItemDB.get_item(pickup.item_id)
	if item != null and item.is_carry_only():
		var item_id := pickup.item_id
		var units := pickup.count
		pickup.fly_to(player)
		pickup.queue_free()
		WorldRuntime.give_item(player, item_id, units)
		return true
	if not pickup.can_pocket():
		return true
	pickup.server_pocket(player)
	return not is_instance_valid(pickup) or pickup.is_queued_for_deletion() or pickup.count <= 0


## True when [param pickup] is in [param player]'s own hands.
func _held_by(pickup: ItemPickup, player: Player) -> bool:
	return player.carry != null and player.carry.holding == pickup


## Every peer: the shoplifting meter shown over [param vendor] (0 when calm).
func theft_level(vendor: Node) -> float:
	if vendor == null or _vendor_theft.is_empty():
		return 0.0
	return float(_vendor_theft.get(String(vendor.get_path()), 0.0))


## Server: unpaid goods each player is carrying out of each shop, or took
## out and left there ([method left_goods]: a trunk is no way round it).
func _tick_theft(delta: float) -> void:
	_theft_left -= delta
	if _theft_left > 0.0:
		return
	_theft_left = THEFT_TICK
	var step := THEFT_TICK
	var live := {}
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or player.is_dead() or player.inventory == null:
			continue
		var owed := _owed_shops(player)
		for shop: String in owed:
			var id := StringName(shop)
			var key := "%s|%d" % [shop, player.peer_id]
			live[key] = true
			var vendor := shop_vendor(id)
			if vendor == null:
				continue
			if vendor.is_dead():
				# Nobody left to pay or to call the cops: goods out of the
				# shop are just taken, so none stays unpaid for good.
				if bool(owed[shop]):
					_take_goods(id, player)
				continue
			var level := float(_theft.get(key, 0.0))
			if not bool(owed[shop]):
				level -= step / THEFT_DRAIN_SECONDS
			else:
				if not _theft_warned.has(key):
					_theft_warned[key] = true
					if WorldEvents != null:
						# The cop stop's crime memory: walked out unpaid.
						WorldEvents.note_crime(player, &"shoplift")
					_toast_one(player, "Unpaid goods from %s. Pay, or they call the cops."
						% shop_label(id), false)
				level += step / THEFT_SECONDS
			if level >= 1.0:
				_theft_caught(id, vendor, player)
				level = 0.0
			_set_theft(id, player.peer_id, level)
	for key: Variant in _theft.keys():
		if not live.has(key):
			_theft.erase(key)
			_theft_warned.erase(key)
	_publish_theft()


## Shops [param player] owes for unpaid goods: shop id -> true when any of
## them is out of that shop (on the player outside, or [method left_goods]).
## Goods in the pockets or hands count with the player inside; goods they
## left inside the shop do not count at all.
func _owed_shops(player: Player) -> Dictionary:
	var out := {}
	var on_body: Array[String] = []
	for shop: Variant in player.inventory.unpaid_totals(StoreCatalog.unit_price):
		on_body.append(String(shop))
	var held := player.carry.holding as ItemPickup if player.carry != null else null
	if held != null and is_instance_valid(held) and held.unpaid != "" and not on_body.has(held.unpaid):
		on_body.append(held.unpaid)
	for shop: String in on_body:
		out[shop] = not in_shop(StringName(shop), player.global_position)
	for node: Node in get_tree().get_nodes_in_group(ItemPickup.UNPAID_GROUP):
		var pickup := node as ItemPickup
		if pickup == null or pickup.unpaid_by != player.peer_id or bool(out.get(pickup.unpaid, false)):
			continue
		if pickup.net_carried_by != 0 or pickup.is_hand_proxy() or pickup.is_queued_for_deletion():
			continue
		if not in_shop(StringName(pickup.unpaid), pickup.global_position):
			out[pickup.unpaid] = true
	return out


func _set_theft(id: StringName, peer: int, level: float) -> void:
	var key := "%s|%d" % [String(id), peer]
	if level <= 0.0:
		_theft.erase(key)
	else:
		_theft[key] = clampf(level, 0.0, 1.0)


## The shopkeeper has had enough: the cops come for [param player]. The goods
## are stolen now, so the tags come off and the meter starts over.
func _theft_caught(id: StringName, vendor: Npc, player: Player) -> void:
	vendor.say_line(THEFT_LINES[randi() % THEFT_LINES.size()])
	# Shoplifting is a non-lethal crime: UNDER ARREST (cuffs, no shooting).
	for node: Node in get_tree().get_nodes_in_group(PoliceChaseDirector.GROUP):
		if node is PoliceChaseDirector:
			(node as PoliceChaseDirector).mark_arrest(player)
	_take_goods(id, player)
	_theft_warned.erase("%s|%d" % [String(id), player.peer_id])
	_toast_one(player, "UNDER ARREST: shoplifting from %s." % shop_label(id), false)


## Server: [param player]'s unpaid goods from [param id] (pockets, hands and
## [method left_goods]) count as stolen: the tags come off.
func _take_goods(id: StringName, player: Player) -> void:
	player.inventory.clear_unpaid(String(id))
	var held := player.carry.holding as ItemPickup if player.carry != null else null
	if held != null and is_instance_valid(held) and held.unpaid == String(id):
		held.set_unpaid("")
	for pickup: ItemPickup in left_goods(id, player):
		pickup.set_unpaid("")


## Collapse the per-player meters into one per vendor and send them out.
func _publish_theft() -> void:
	var by_vendor := {}
	for key: Variant in _theft:
		var vendor := shop_vendor(StringName(String(key).get_slice("|", 0)))
		if vendor == null:
			continue
		var path := String(vendor.get_path())
		by_vendor[path] = maxf(float(by_vendor.get(path, 0.0)), float(_theft[key]))
	if by_vendor == _vendor_theft:
		return
	_vendor_theft = by_vendor
	if multiplayer.multiplayer_peer != null:
		_rpc_theft.rpc(by_vendor)


## Reliable: it is sent on change only, and a lost "back to 0" left the meter
## showing over the vendor on that client.
@rpc("authority", "call_remote", "reliable")
func _rpc_theft(levels: Dictionary) -> void:
	if not NetUtil.from_server(self):
		return
	_vendor_theft = levels


# --------------------------------------------------------------------------
# Tick (server)
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	_till_left -= delta
	if _till_left <= 0.0:
		_till_left = TILL_EVERY
		_sync_tills()
		_sync_layouts()
		if NetUtil.is_server(self):
			for id: StringName in owned_ids():
				_check_setup(id)
	if not NetUtil.is_server(self):
		_tick_client(delta)
		return
	# The title-screen world runs offline as its own server on the last
	# session's shops: no sales, vans, customers or laundering on the menu
	# (as Turf and WorldEvents already do).
	if Net != null and not Net.is_online():
		return
	_tick_launder(delta)
	if WorldRuntime.current == null:
		return
	_tick_theft(delta)
	_shop_clock += delta
	_upkeep_owed += delta
	if _upkeep_owed >= UPKEEP_EVERY:
		var step := _upkeep_owed
		_upkeep_owed = 0.0
		# Every shop that still lists customers (one sold off keeps them
		# until they are out), before the owned ones count free slots.
		for key: Variant in _customers.keys():
			_prune_customers(StringName(key), step)
		_tick_vans(step)
	if not _van_loads.is_empty():
		_tick_loads(delta)
	_tick_shop_turn(delta)
	_tick_employees(delta)
	_push_left -= delta
	if _dirty and _push_left <= 0.0:
		_push_left = PUSH_EVERY
		_dirty = false
		_push_state()


## Server: every owned shop's order each frame (cheap with no delivery on,
## and a box a player handled is seen the frame it happens), and one shop's
## sales a frame, with the seconds since its last turn, so a crew with ten
## shops pays for one sales tick a frame. (All of them every frame cost 0.7 ms
## of every frame on the dev PC: each sales tick walks every shelf in the
## world and builds the shop's product list.) The sales timers are 14 s and
## up; a turn comes round within a few frames.
func _tick_shop_turn(delta: float) -> void:
	if _shop_turn >= _shop_ring.size():
		_shop_turn = 0
		_shop_ring_wait -= delta
		if not _shop_ring.is_empty() or _shop_ring_wait <= 0.0:
			_shop_ring = owned_ids()
			_shop_ring_wait = SHOP_RING_RETRY
			var seen := {}
			for id: StringName in _shop_ring:
				if _shop_seen.has(String(id)):
					seen[String(id)] = _shop_seen[String(id)]
			_shop_seen = seen
	if _shop_ring.is_empty():
		return
	# Sold or lost since the round was listed: no row is made for it again.
	for id: StringName in _shop_ring:
		if owned(id):
			_tick_order(id, _row(id), delta)
	var mine := _shop_ring[_shop_turn]
	_shop_turn += 1
	# A laundering front has no shelves, no customers and no stock calls.
	if not owned(mine) or TurfCatalog.is_launder(mine):
		return
	var key := String(mine)
	var step := _shop_clock - float(_shop_seen.get(key, _shop_clock - delta))
	_shop_seen[key] = _shop_clock
	_tick_sales(mine, step)


func _tick_client(delta: float) -> void:
	for key: Variant in _stores:
		var job: Dictionary = (_stores[key] as Dictionary).get("order", {})
		if not job.is_empty() and not bool(job.get("arrived", false)):
			job["eta"] = maxf(0.0, float(job.get("eta", 0.0)) - delta)
		# The host decides when a batch ends; the countdown just runs here.
		var batch: Dictionary = (_stores[key] as Dictionary).get("launder", {})
		if not batch.is_empty():
			batch["left"] = maxf(0.0, float(batch.get("left", 0.0)) - delta * launder_speed)


func _tick_order(id: StringName, row: Dictionary, delta: float) -> void:
	var job: Dictionary = row.get("order", {})
	if job.is_empty():
		return
	var key := String(id)
	if not bool(job.get("arrived", false)):
		# The timer runs through heists and missions.
		job["eta"] = float(job.get("eta", 0.0)) - delta
		if float(job["eta"]) > 0.0:
			return
		job["eta"] = 0.0
		# Run out mid-job: the van waits for the crew to finish, then comes
		# VAN_AFTER_JOB later.
		if van_blocker() != "":
			_van_hold[key] = VAN_AFTER_JOB
			if not bool(job.get("waiting", false)):
				job["waiting"] = true
				_toast_all("%s: the stock van is ready. It waits until you finish the job." % Turf.shop_name(id), true)
				_changed(id)
			return
		if float(_van_hold.get(key, 0.0)) > 0.0:
			_van_hold[key] = float(_van_hold[key]) - delta
			return
		_van_hold.erase(key)
		job.erase("waiting")
		job["arrived"] = true
		_toast_all("%s: the stock van is out back. Throw the boxes onto the shelves." % Turf.shop_name(id), true)
		_changed(id)
		return
	_prune_boxes(key, job)
	var left: Array = job.get("left", [])
	if left.is_empty():
		_finish_order(id)
		return
	var van := _live_van(key)
	var owed := _owed_products(key).size()
	if van == null:
		if owed == 0:
			# Every box is out in the world and the van is gone (it left, was
			# wrecked or sank): they wait where they are, no empty van comes.
			if not bool(job.get("emptied", false)):
				job["emptied"] = true
				_changed(id)
			_clear_van_tries(key)
			return
		# Boxes that are nowhere in the world (not sent yet, lost in the van,
		# never saved over a load): the van brings them.
		_try_van(id, delta)
		return
	if owed > 0 and _van_ready.has(key):
		# Parked with boxes still owed (the prop spawner was full, a load lost
		# with the van): top the bay up.
		_try_top_up(id, van, delta)
	elif owed == 0:
		_clear_van_tries(key)


## Server: [param key]'s stock van while it stands in the world for the
## running order, else null (one leaving after the last order is not).
func _live_van(key: String) -> Vehicle:
	var node: Variant = _vans.get(key)
	if not is_instance_valid(node) or (node as Node).is_queued_for_deletion() or _van_leave.has(key):
		return null
	return node as Vehicle


## Server: forget [param key]'s boxes that left the world without reaching a
## shelf. One a player had held (carried off and dumped in the canal, ...) is
## gone for good: its row leaves the order. One nobody touched (lost with its
## van, a cleanup) stays owed and comes again ([method _owed_products]).
## Untouched boxes still pinned in a bay that is gone (a wrecked van) go too,
## so the next van brings them instead of leaving them frozen in the air.
func _prune_boxes(key: String, job: Dictionary) -> void:
	var rows: Dictionary = _box_rows.get(key, {})
	if rows.is_empty():
		_boxes.erase(key)
		return
	var left: Array = job.get("left", [])
	var live: Array = []
	for box_id: Variant in rows.keys():
		var info: Dictionary = rows[box_id]
		var box := instance_from_id(int(box_id)) as StoreBox
		if box == null or not is_instance_valid(box) or box.is_queued_for_deletion() or not box.is_inside_tree():
			rows.erase(box_id)
			if bool(info.get("handled", false)):
				left.erase(String(info.get("product", "")))
				_dirty = true
			continue
		if box.has_meta(&"carrier_peer"):
			info["handled"] = true
		if not bool(info.get("handled", false)) and box.has_meta(&"cargo_hold") \
				and not is_instance_valid(box.get_meta(&"cargo_hold")):
			rows.erase(box_id)
			box.queue_free()
			continue
		live.append(box)
	_boxes[key] = live


## Server: the products of [param key]'s order that are not out in the world
## as a box (never spawned, or lost untouched): `left` minus the live boxes.
func _owed_products(key: String) -> Array:
	var owed: Array = (order(StringName(key)).get("left", []) as Array).duplicate()
	for box: Variant in _live_boxes(key):
		owed.erase(String((box as StoreBox).product))
	return owed


## Server: call [param id]'s van in for the boxes it still owes. Only once a
## player is within [constant VAN_CALL_RANGE] of the spot: far off (a heist
## across town) the order waits arrived and the van pulls in as the crew comes
## back, so nothing of it sits in a street nobody simulates. A full prop
## spawner or a blocked spot is tried again every [constant VAN_RETRY_SECONDS];
## after [member van_give_up_seconds] of that the boxes go to the stockroom.
func _try_van(id: StringName, delta: float) -> void:
	var key := String(id)
	# The last order's van is still pulling out: the next one comes after it.
	if _van_leave.has(key) and is_instance_valid(_vans.get(key)):
		return
	# A heist or mission on: no van pulls in mid-job (not a failed try either).
	if van_blocker() != "":
		_van_hold[key] = VAN_AFTER_JOB
		return
	if float(_van_hold.get(key, 0.0)) > 0.0:
		_van_hold[key] = float(_van_hold[key]) - delta
		return
	var wait := float(_van_retry.get(key, 0.0)) - delta
	if wait > 0.0:
		_van_retry[key] = wait
		return
	_van_retry[key] = VAN_RETRY_SECONDS
	var spot := _van_spot(id)
	if not _player_near(spot.origin, VAN_CALL_RANGE):
		return
	var free: Variant = _free_van_spot(id)
	if free != null and WorldRuntime.has_spawn_room(1) and _spawn_van(id, free):
		_clear_van_tries(key)
		return
	if free == null and not _van_blocked_told.has(key):
		_van_blocked_told[key] = true
		_toast_all("%s: the stock van can't park. Clear the spot out back." % Turf.shop_name(id), false)
	_van_stuck[key] = float(_van_stuck.get(key, 0.0)) + VAN_RETRY_SECONDS
	if float(_van_stuck[key]) >= van_give_up_seconds:
		_stockroom_delivery(id, _owed_products(key))


## Server: spawn the boxes [param van] still owes, tried again every
## [constant VAN_RETRY_SECONDS]; given up after [member van_give_up_seconds]
## (the stockroom takes them).
func _try_top_up(id: StringName, van: Vehicle, delta: float) -> void:
	var key := String(id)
	var wait := float(_van_retry.get(key, 0.0)) - delta
	if wait > 0.0:
		_van_retry[key] = wait
		return
	_van_retry[key] = VAN_RETRY_SECONDS
	_spawn_owed(id, van, false)
	if _owed_products(key).is_empty():
		_clear_van_tries(key)
		return
	_van_stuck[key] = float(_van_stuck.get(key, 0.0)) + VAN_RETRY_SECONDS
	if float(_van_stuck[key]) >= van_give_up_seconds:
		_stockroom_delivery(id, _owed_products(key))


func _clear_van_tries(key: String) -> void:
	_van_hold.erase(key)
	_van_retry.erase(key)
	_van_stuck.erase(key)
	_van_blocked_told.erase(key)


## Server: the last resort when the van cannot bring them: [param products]
## (one per box) go straight into [param id]'s stock, off the order, and the
## crew is told. Never more than the order still holds.
func _stockroom_delivery(id: StringName, products: Array) -> void:
	var key := String(id)
	_clear_van_tries(key)
	var job := order(id)
	if job.is_empty() or products.is_empty():
		return
	var row := _row(id)
	var shelf: Dictionary = row["stock"]
	var left: Array = job.get("left", [])
	var boxes := 0
	for product: Variant in products:
		var name := String(product)
		if not left.has(name):
			continue
		shelf[name] = int(shelf.get(name, 0)) + maxi(order_box_units(id, StringName(name)), 1)
		left.erase(name)
		boxes += 1
	if boxes <= 0:
		return
	row["warned"] = false
	_toast_all(Loc.plural("%s: the stock van couldn't make it. %d box went straight into the stockroom.",
		"%s: the stock van couldn't make it. %d boxes went straight into the stockroom.", boxes)
		% [Turf.shop_name(id), boxes], true)
	if left.is_empty():
		_finish_order(id)
	else:
		_changed(id)


func _finish_order(id: StringName) -> void:
	var row := _row(id)
	row["order"] = {}
	var key := String(id)
	_box_rows.erase(key)
	_boxes.erase(key)
	_clear_van_tries(key)
	var van := _vans.get(key) as Vehicle
	if is_instance_valid(van):
		van.server_open_cargo(false)
		_van_leave[key] = VAN_LEAVE_SECONDS
	_changed(id)


func _tick_vans(delta: float) -> void:
	# A loaded van whose bay has stood empty for VAN_EMPTY_SECONDS goes, shelved
	# or not; a box (or anything else) back inside, or a player in it, on it or
	# in its bay keeps it, and so do boxes it still owes (it waits for them).
	for key: Variant in _vans.keys():
		var node: Variant = _vans.get(key)
		# Wrecked or cleaned up: [method _tick_order] sends another if needed.
		if not is_instance_valid(node) or (node as Node).is_queued_for_deletion():
			_forget_van(String(key))
			continue
		var van := node as Vehicle
		if not _van_ready.has(key):
			if _van_loads.has(key):
				continue
			# Parked, not loading and never marked loaded (its load was cut
			# short): loaded now, so the boxes it still owes are topped up
			# ([method _try_top_up]) instead of the van waiting for them forever.
			_van_ready[key] = true
			van.server_open_cargo(true)
		if not _van_bay_empty(String(key), van) or _van_held(van) \
				or not _owed_products(String(key)).is_empty():
			_van_empty.erase(key)
			continue
		_van_empty[key] = float(_van_empty.get(key, 0.0)) + delta
		if float(_van_empty[key]) >= VAN_EMPTY_SECONDS:
			_send_van_off(String(key))
	# The order finished with something else left in the bay (a player's own
	# loot): the old fallback, it goes VAN_LEAVE_SECONDS later and lets it fall.
	for key: Variant in _van_leave.keys():
		_van_leave[key] = float(_van_leave[key]) - delta
		if float(_van_leave[key]) > 0.0:
			continue
		var van := _vans.get(key) as Vehicle
		if is_instance_valid(van) and (van.is_occupied() or _van_held(van)):
			_van_leave[key] = 5.0
			continue
		_van_leave.erase(key)
		if is_instance_valid(van):
			van.queue_free()
		_forget_van(String(key))


## Server: [param key]'s stock boxes still in the world (not shelved, not lost).
func _live_boxes(key: String) -> Array:
	var live: Array = []
	for box: Variant in _boxes.get(key, []):
		if is_instance_valid(box) and not (box as Node).is_queued_for_deletion():
			live.append(box)
	return live


## Server: nothing is stored or settling in the van's bay, and none of the
## order's boxes is inside the bay box (loose, mid-throw or carried in there).
func _van_bay_empty(key: String, van: Vehicle) -> bool:
	var cargo := van.get_node_or_null(^"CargoBay") as VehicleCargo
	if cargo == null:
		return true
	if not cargo.stored_bodies().is_empty():
		return false
	# Loose props count only while they are in the bay: one the bay still
	# lists as settling after it was carried off (a held box keeps its entry
	# until it is let go) does not keep the van.
	var half := cargo.size * 0.5 + Vector3.ONE * 0.05
	var inside := func(body: Variant) -> bool:
		if not is_instance_valid(body) or (body as Node).is_queued_for_deletion():
			return false
		var at := (body as Node3D).global_position
		var local := cargo.to_local(at)
		return (absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z) \
			or cargo._inside_core_at(at)
	for body: Variant in cargo.settling_bodies():
		if inside.call(body):
			return false
	for box: Variant in _live_boxes(key):
		if inside.call(box):
			return false
	return true


## Server: a player sits in [param van], or stands in its bay, on its sill or
## on its roof (it would drop them if it vanished).
func _van_held(van: Vehicle) -> bool:
	if van.is_occupied():
		return true
	var cargo := van.get_node_or_null(^"CargoBay") as VehicleCargo
	if cargo == null:
		return false
	var half := cargo.size * 0.5
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Node3D
		if player == null or not player.is_inside_tree():
			continue
		var feet := cargo.to_local(player.global_position)
		if absf(feet.x) <= half.x + VAN_STAND_MARGIN and absf(feet.z) <= half.z + VAN_STAND_MARGIN \
				and feet.y >= -half.y - VAN_STAND_BELOW and feet.y <= half.y + VAN_STAND_ABOVE:
			return true
	return false


## Server: the unloaded van of [param key] goes (every peer sees it go with
## the spawner). Boxes taken out stay where they are; the order stays until
## they are shelved, so the van does not come back for them. Boxes it still
## owed (never the case from [method _tick_vans]) stay on the order.
func _send_van_off(key: String) -> void:
	var van := _vans.get(key) as Vehicle
	var id := StringName(key)
	var job := order(id)
	if not job.is_empty():
		job["emptied"] = true
		var left: Array = _owed_products(key)
		for box: Variant in _live_boxes(key):
			left.append(String((box as StoreBox).product))
		job["left"] = left
	_forget_van(key)
	if is_instance_valid(van):
		van.server_open_cargo(false)
		van.queue_free()
	if not job.is_empty() and (job["left"] as Array).is_empty():
		_finish_order(id)
	_changed(StringName(key))


func _forget_van(key: String) -> void:
	_vans.erase(key)
	_van_loads.erase(key)
	_van_leave.erase(key)
	_van_ready.erase(key)
	_van_empty.erase(key)


## Server: the stock van parks at [param at] (default [method _van_spot]).
## False when it could not spawn (the prop spawner is full).
func _spawn_van(id: StringName, at: Variant = null) -> bool:
	var key := String(id)
	var spot: Transform3D = at if at is Transform3D else _van_spot(id)
	var van := WorldRuntime.spawn_saved_vehicle(VAN_SCENE, spot.origin + Vector3.UP * 0.6,
		spot.basis.get_euler().y, -1, {"unlocked": true}) as Vehicle
	if van == null:
		return false
	van.set_meta(&"quest_no_save", true)
	# Tyres on the kerb, not dropped from above (deferred: wheels come in _ready).
	van.park_on_ground.call_deferred(spot.origin, spot.basis.get_euler().y)
	# Never two vans for one order: an old one still standing goes.
	var old := _live_van(key)
	if old != null and old != van:
		old.queue_free()
	_forget_van(key)
	_vans[key] = van
	# Back for boxes the world lost (a load): it is the order's van again.
	if order(id).has("emptied"):
		order(id).erase("emptied")
		_changed(id)
	_van_loads[key] = {"van": van, "wait": VAN_OPEN_DELAY, "placed": 0, "open": false}
	return true


## Server, every frame: the vans pulling in open their doors
## [constant VAN_OPEN_DELAY] after they park and build their load,
## [constant VAN_LOAD_PER_FRAME] boxes a frame (a box takes a few ms to build
## and stow; a full order of 32 in one frame froze the game for a moment as
## the doors opened). A van respawned mid-order (the first one was wrecked or
## cleaned up) brings only the boxes that are not out in the world. Once all
## are in, or the prop spawner is full ([method _try_top_up] goes on), the van
## is loaded ([member _van_ready]): from then on an empty bay sends it off
## ([method _tick_vans]), so a van that came with no boxes goes too.
## A tick, not a coroutine: nothing can leave a van parked half loaded and
## never marked loaded (it then neither tops up nor leaves).
func _tick_loads(delta: float) -> void:
	for key: Variant in _van_loads.keys():
		var job: Dictionary = _van_loads[key]
		var van := job.get("van") as Vehicle
		if not is_instance_valid(van) or van.is_queued_for_deletion() or _vans.get(key) != van:
			_van_loads.erase(key)
			continue
		job["wait"] = float(job["wait"]) - delta
		if float(job["wait"]) > 0.0:
			continue
		if not bool(job["open"]):
			job["open"] = true
			van.server_open_cargo(true)
		var made := _spawn_owed(StringName(key), van, true, int(job["placed"]), VAN_LOAD_PER_FRAME)
		job["placed"] = int(job["placed"]) + made
		if made <= 0 or _owed_products(String(key)).is_empty():
			_van_loads.erase(key)
			_van_ready[key] = true


## Server: spawn a box into [param van]'s bay for every product of [param id]'s
## order that is not out in the world yet, while the prop spawner has room
## (what does not fit is tried again, [method _try_top_up]). [param fresh]: a
## new load, packed in rows three high from the front; else into free cells.
## [param first]: boxes of this load already in (the next one's place in the
## rows); [param limit]: at most this many now (-1: all). Returns the boxes made.
func _spawn_owed(id: StringName, van: Vehicle, fresh: bool, first: int = 0, limit: int = -1) -> int:
	var key := String(id)
	var owed := _owed_products(key)
	if owed.is_empty():
		return 0
	var cargo := van.get_node_or_null(^"CargoBay") as VehicleCargo
	var behind := van.global_transform.basis.z.normalized()
	var side := van.global_transform.basis.x
	var rows: Dictionary = _box_rows.get(key, {})
	_box_rows[key] = rows
	var tracked: Array = _live_boxes(key)
	var made := 0
	for n in owed.size():
		if (limit >= 0 and made >= limit) or not WorldRuntime.has_spawn_room(1):
			break
		var i := first + n
		var product := StringName(owed[n])
		var units := order_box_units(id, product)
		var at := van.global_position + behind * 3.4 + Vector3.UP * (0.4 + 0.4 * float(i / 3)) \
			+ side * (float(i % 3) - 1.0) * 0.6
		var box := WorldRuntime.spawn_store_box(id, product, units, at, van.rotation.y) as StoreBox
		if box == null:
			break
		made += 1
		rows[box.get_instance_id()] = {"product": String(product), "handled": false}
		tracked.append(box)
		# Packed in rows, stacked up to three high (a full order is 32 boxes).
		if cargo != null:
			if fresh:
				if not cargo.stow_stacked(box, i, StoreBox.SIZE):
					cargo.stow_spawned(box)
			elif not cargo.stow_spawned(box):
				cargo.stow_stacked(box, cargo.stored_bodies().size(), StoreBox.SIZE)
	_boxes[key] = tracked
	return made


## Where [param id]'s stock van parks: its first VAN [StoreSpot] (a map's own
## before the shop scene's) that no car, prop or wall stands on, else the first.
func _van_spot(id: StringName) -> Transform3D:
	var spots := StoreSpot.find(id, StoreSpot.Kind.VAN, get_tree())
	if not spots.is_empty():
		var space := spots[0].get_world_3d().direct_space_state if spots[0].is_inside_tree() else null
		var own := _van_spot_exclude(String(id))
		for spot: StoreSpot in spots:
			if spots.size() == 1 or StoreSpot.van_blocker(space, spot.global_transform, 0.0, own) == null:
				return spot.global_transform
		return spots[0].global_transform
	var at := Turf.shop_position(id)
	return Transform3D(Basis.IDENTITY, at + Vector3(0.0, 0.0, -9.0))


## [method _van_spot] that never parks on something: the first VAN spot clear
## of cars, props and walls, or null while every one is taken (a car left on
## it). A shop without a VAN marker keeps its fallback spot.
func _free_van_spot(id: StringName) -> Variant:
	var spots := StoreSpot.find(id, StoreSpot.Kind.VAN, get_tree())
	if spots.is_empty():
		return _van_spot(id)
	if not spots[0].is_inside_tree():
		return null
	var space := spots[0].get_world_3d().direct_space_state
	var own := _van_spot_exclude(String(id))
	for spot: StoreSpot in spots:
		if StoreSpot.van_blocker(space, spot.global_transform, 0.0, own) == null:
			return spot.global_transform
	return null


## Bodies a stock van spot ignores: the stock vans and [param key]'s own boxes.
func _van_spot_exclude(key: String) -> Array[RID]:
	var own: Array[RID] = []
	for van: Variant in _vans.values():
		if is_instance_valid(van):
			own.append((van as Vehicle).get_rid())
	for box: Variant in _live_boxes(key):
		own.append((box as StoreBox).get_rid())
	return own


# --------------------------------------------------------------------------
# Sales (server)
# --------------------------------------------------------------------------

func _tick_sales(id: StringName, delta: float) -> void:
	var key := String(id)
	if total_stock(id) <= 0:
		_warn_empty(id)
		return
	# Only crew gear left (printer racks): nothing a customer buys.
	var lines := stocked_lines(id)
	if lines <= 0:
		_warn_empty(id)
		return
	# Nothing on the floor to sell from: no trade. Each extra shelf and the
	# Word of Mouth perk bring people in faster; a thin range brings fewer.
	var pace := StoreCatalog.sale_pace(id, shelf_count(id), perk_level(id, StoreCatalog.PERK_CUSTOMERS), lines)
	if pace <= 0.0:
		return
	if _player_near(Turf.shop_position(id), StoreCatalog.LIVE_RADIUS):
		var left := float(_customer_in.get(key, 2.0)) - delta
		if left <= 0.0:
			left = randf_range(StoreCatalog.CUSTOMER_EVERY.x, StoreCatalog.CUSTOMER_EVERY.y) / pace
			if (_customers.get(key, []) as Array).size() < max_customers(id):
				_spawn_customer(id)
		_customer_in[key] = left
		return
	var wait := float(_sale_in.get(key, randf_range(StoreCatalog.SALE_EVERY.x, StoreCatalog.SALE_EVERY.y) / pace)) - delta
	if wait <= 0.0:
		wait = randf_range(StoreCatalog.SALE_EVERY.x, StoreCatalog.SALE_EVERY.y) / pace
		_sell(id)
	_sale_in[key] = wait


## Lines of [param id] in stock that walk-in customers buy
## ([method StoreCatalog.customers_buy]).
func stocked_lines(id: StringName) -> int:
	var shelf: Dictionary = store_row(id).get("stock", {})
	var n := 0
	for key: Variant in shelf:
		if int(shelf[key]) > 0 and StoreCatalog.customers_buy(StringName(key)):
			n += 1
	return n


func _sell(id: StringName) -> void:
	var row := _row(id)
	var shelf: Dictionary = row["stock"]
	var stocked: Array = []
	for key: Variant in shelf:
		if int(shelf[key]) > 0 and StoreCatalog.customers_buy(StringName(key)):
			stocked.append(key)
	if stocked.is_empty():
		_warn_empty(id)
		return
	var key: String = stocked[randi() % stocked.size()]
	var have := int(shelf[key])
	var n := randi_range(1, mini(StoreCatalog.sale_units_max(StringName(key)), have))
	var info := StoreCatalog.product(id, StringName(key))
	var cash := roundi(float(int(info.get("price", 1)) * n) \
			* StoreCatalog.profit_mult(perk_level(id, StoreCatalog.PERK_PROFIT)))
	shelf[key] = have - n
	row["till"] = int(row.get("till", 0)) + cash
	row["sold"] = int(row.get("sold", 0)) + n
	row["revenue"] = int(row.get("revenue", 0)) + cash
	var history: Array = row.get("log", [])
	history.push_front({"p": String(info.get("name", key)), "n": n, "cash": cash, "at": _clock_text()})
	while history.size() > StoreCatalog.LOG_SIZE:
		history.pop_back()
	row["log"] = history
	_dirty = true
	_emit_changed(id, true)
	if total_stock(id) <= 0:
		_warn_empty(id)


func _warn_empty(id: StringName) -> void:
	var row := _row(id)
	if bool(row.get("warned", false)):
		return
	row["warned"] = true
	_dirty = true
	Turf.server_ring_stock(id)


func _spawn_customer(id: StringName) -> void:
	var route := _customer_route(id)
	var points: Array[Vector3] = route[0]
	if points.size() < 3:
		return
	var npc := WorldRuntime.spawn_npc(&"wanderer", points[0], 2.0) as Npc
	if npc == null:
		return
	npc.set_meta(&"quest_no_save", true)
	npc.set_meta(&"store_customer", String(id))
	var list: Array = _customers.get(String(id), [])
	list.append(npc)
	_customers[String(id)] = list
	_start_shopping.call_deferred(npc, id, points, route[1] as Array[Vector3], int(route[2]))


func _start_shopping(npc: Npc, id: StringName, points: Array[Vector3], looks: Array[Vector3], counter: int) -> void:
	if not is_instance_valid(npc):
		return
	if npc.ped_brain == null:
		npc.ped_brain = PedestrianBrain.new()
		npc.ped_brain.name = "PedestrianBrain"
		npc.add_child(npc.ped_brain)
		npc.ped_brain.actor = npc
	npc.ped_brain.change_state(PedStateShop.new(id, points, looks, counter))


## [points, looks, counter_index]: entrance, one or two shelves, the counter,
## back out.
func _customer_route(id: StringName) -> Array:
	var points: Array[Vector3] = []
	var looks: Array[Vector3] = []
	var vendor := Turf.vendor_node(id)
	if vendor == null:
		return [points, looks, -1]
	var forward := -vendor.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.01 else Vector3.FORWARD
	var counter := vendor.global_position + forward * _counter_reach(id, vendor.global_position, forward)
	var entrance := vendor.global_position + forward * (CUSTOMER_COUNTER_REACH + 5.0)
	var entrances := StoreSpot.find(id, StoreSpot.Kind.ENTRANCE, get_tree())
	if not entrances.is_empty():
		entrance = entrances[randi() % entrances.size()].global_position
	points.append(entrance)
	looks.append(counter)
	var browse: Array = []
	# A fitted-out shop: the authored browse spots point at fixtures that are
	# gone, so customers walk to the crew's own shelves.
	if not is_bare(id):
		for spot: StoreSpot in StoreSpot.find(id, StoreSpot.Kind.BROWSE, get_tree()):
			browse.append([spot.global_position, spot.global_position - spot.global_transform.basis.z])
	if browse.is_empty():
		# Looked up per customer, so shelves moved in build mode are found
		# where they stand now (a gondola has a spot on each face).
		var hollow := interior_of(id)
		for shelf: StoreShelf in StoreShelf.live_in(id, get_tree()):
			# A face another piece stands in front of is no place to stand
			# ([NavObstacles]), nor one turned to a wall or the shop window
			# (its spot is outside: the walk there goes round the block); a
			# shelf with no open face is left out.
			var open: Array[Vector3] = []
			for spot: Vector3 in shelf.browse_points():
				spot.y = vendor.global_position.y
				if not NavObstacles.point_blocked(spot) and _face_in_shop(shelf, spot, hollow):
					open.append(spot)
			if open.is_empty():
				continue
			var at: Vector3 = open[randi() % open.size()]
			browse.append([at, shelf.global_position + Vector3.UP * 1.0])
	browse.shuffle()
	for i in mini(browse.size(), randi_range(1, 2)):
		points.append(browse[i][0])
		looks.append(browse[i][1])
	points.append(counter)
	looks.append(vendor.global_position + Vector3.UP * 1.5)
	var counter_index := points.size() - 1
	points.append(entrance)
	looks.append(entrance)
	return [points, looks, counter_index]


## How far in front of the vendor a customer stands to pay:
## [constant CUSTOMER_COUNTER_REACH], or one walker radius past the customer
## side of the shop's [SaleCounter] where its box reaches further along that
## line (a deep counter or a desk; a spot inside it has no walk to it, so the
## customer gave up and left without paying).
func _counter_reach(id: StringName, from: Vector3, forward: Vector3) -> float:
	var reach := CUSTOMER_COUNTER_REACH
	for node: Node in get_tree().get_nodes_in_group(SaleCounter.GROUP):
		var counter := node as SaleCounter
		if counter == null or counter.business != id:
			continue
		var shape := counter.get_node_or_null(^"Shape") as CollisionShape3D
		var box := shape.shape as BoxShape3D if shape != null else null
		if box == null:
			continue
		# Walking back toward the vendor from well past the counter, the first
		# face met is the customers' side.
		var to_box := shape.global_transform.affine_inverse()
		var start := to_box * (from + forward * 10.0)
		var back := to_box.basis * -forward
		start.y = 0.0
		back.y = 0.0
		var hit: Variant = AABB(-box.size * 0.5, box.size).intersects_ray(start, back)
		if hit == null:
			continue
		var face := shape.global_transform * (hit as Vector3) - from
		reach = maxf(reach, forward.dot(face) + NpcNav.AGENT_RADIUS)
	return reach


## [param spot] in front of a face of [param shelf] is a place to stand in the
## shop: inside its [param hollow] (when it has one) with no wall or window
## between the shelf and the spot.
func _face_in_shop(shelf: StoreShelf, spot: Vector3, hollow: BuildingInterior) -> bool:
	if hollow != null and not hollow.holds_point(spot + Vector3.UP * FLOOR_LIFT):
		return false
	if not shelf.is_inside_tree():
		return true
	var from := shelf.global_position
	from.y = spot.y + FACE_RAY_HEIGHT
	var query := PhysicsRayQueryParameters3D.create(from, spot + Vector3.UP * FACE_RAY_HEIGHT, 1)
	var own: Array[RID] = []
	for body: Node in shelf.find_children("*", "CollisionObject3D", true, false):
		own.append((body as CollisionObject3D).get_rid())
	query.exclude = own
	return shelf.get_world_3d().direct_space_state.intersect_ray(query).is_empty()


## Server, every tick: the shop's customer list is rebuilt from the bodies
## that are really out there on a visit. The dead, the far and the freed drop
## out; one past [constant CUSTOMER_LIFETIME] is let go; one that fell off
## its shop route (a scare or a fight ends in a plain wander, which used to
## loiter at the door it spawned on and hold its slot for good, so after a
## while of gunfire no customer came in) is sent back on its visit.
func _prune_customers(id: StringName, delta: float) -> void:
	var key := String(id)
	var list: Array = _customers.get(key, [])
	if list.is_empty():
		return
	var at := Turf.shop_position(id)
	var keep: Array = []
	for npc: Variant in list:
		if not is_instance_valid(npc) or (npc as Node).is_queued_for_deletion():
			continue
		var body := npc as Npc
		if body.is_dead():
			continue
		var age := float(body.get_meta(&"store_customer_age", 0.0)) + delta
		body.set_meta(&"store_customer_age", age)
		if body.global_position.distance_to(at) > CUSTOMER_FAR or age > CUSTOMER_LIFETIME:
			body.queue_free()
			continue
		if not body.is_busy() and not (body.ped_brain != null and body.ped_brain.current is PedStateShop):
			_resume_customer(id, body, age)
		keep.append(body)
	if keep.is_empty():
		_customers.erase(key)
	else:
		_customers[key] = keep


## [param npc] is a customer of [param id] off its route and calm again: back
## in to shop, or (paid already, about a while, or the shop is not the
## crew's now) out through the door, where it goes like any customer.
func _resume_customer(id: StringName, npc: Npc, age: float) -> void:
	var route := _customer_route(id)
	var points: Array[Vector3] = route[0]
	if points.size() < 3:
		npc.queue_free()
		return
	if bool(npc.get_meta(&"store_customer_paid", false)) or age > CUSTOMER_RESUME_AGE or not owned(id):
		var out: Array[Vector3] = [points[points.size() - 1]]
		_start_shopping(npc, id, out, out.duplicate(), -1)
		return
	_start_shopping(npc, id, points, route[1] as Array[Vector3], int(route[2]))


func _player_near(at: Vector3, radius: float) -> bool:
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Node3D
		if player != null and player.global_position.distance_to(at) <= radius:
			return true
	return false


# --------------------------------------------------------------------------
# Rows
# --------------------------------------------------------------------------

## Server row for a bought shop, made (with a starter shelf) on first use.
func _row(id: StringName) -> Dictionary:
	var key := String(id)
	if not _stores.has(key):
		_stores[key] = {
			"stock": _starter_stock(id), "till": 0, "sold": 0, "revenue": 0, "collected": 0,
			"order": {}, "warned": false, "log": [],
		}
		_dirty = true
	return _stores[key]


## A freshly bought shop: two boxes' worth of everything it sells.
func _starter_stock(id: StringName) -> Dictionary:
	var shelf := {}
	for item: StringName in StoreCatalog.product_ids(id):
		shelf[String(item)] = StoreCatalog.box_units(item) * 2
	return shelf


func _on_business_bought(id: StringName) -> void:
	if NetUtil.is_server(self):
		# The first shop: list the round again at once.
		_shop_ring_wait = 0.0
		var row := _row(id)
		if TurfCatalog.is_launder(id):
			# Nothing to shelve or stock: no bare floor, no setup side quest.
			_changed()
			return
		# A fresh purchase is cleared down to the counter and the manager desk;
		# the crew fits it out (Customize store) and stocks it.
		row["bare"] = true
		row["setup"] = {"ordered": 0, "done": false}
		_changed()


# --------------------------------------------------------------------------
# Counter tills (every peer)
# --------------------------------------------------------------------------

## Shops without a back-office store computer get a till on the counter
## beside the shopkeeper while the crew owns them. Local on every peer; the
## manager window talks to the server through its own requests.
func _sync_tills() -> void:
	var world := WorldRuntime.current
	if world == null or not world.is_inside_tree():
		_tills.clear()
		return
	var computers := {}
	for node: Node in get_tree().get_nodes_in_group(&"store_computer"):
		if not node.has_meta(&"store_till"):
			computers[String(node.get(&"business"))] = true
	for row: Dictionary in TurfCatalog.businesses():
		var id := StringName(row["id"])
		var key := String(id)
		var till: Variant = _tills.get(key)
		if not owned(id) or computers.has(key):
			if is_instance_valid(till):
				(till as Node).queue_free()
			_tills.erase(key)
			continue
		if is_instance_valid(till):
			continue
		var spot: Variant = _till_transform(id)
		if spot == null:
			continue
		var made := (load(TILL_SCENE) as PackedScene).instantiate() as Node3D
		made.name = "StoreTill_%s" % key
		made.set(&"business", id)
		made.set_meta(&"store_till", true)
		made.set_meta(&"quest_no_save", true)
		world.add_child(made)
		made.global_transform = spot
		_tills[key] = made


## Counter top in front of the shopkeeper, a little to one side, screen
## toward the shop floor. Null until the counter's collision exists.
func _till_transform(id: StringName) -> Variant:
	var vendor := Turf.vendor_node(id)
	if vendor == null or not vendor.is_inside_tree():
		return null
	var forward := -vendor.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.01:
		return null
	forward = forward.normalized()
	var right := forward.cross(Vector3.UP)
	var feet := vendor.global_position
	var space := vendor.get_world_3d().direct_space_state
	for side: float in [0.75, -0.75, 0.4]:
		var at := feet + forward * 0.75 + right * side
		var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 1.8, at + Vector3.UP * 0.5, 1)
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue
		var top: Vector3 = hit["position"]
		if top.y - feet.y < 0.6 or top.y - feet.y > 1.4:
			continue
		return Transform3D(Basis.looking_at(-forward), top)
	return null


# --------------------------------------------------------------------------
# Save / replication
# --------------------------------------------------------------------------

func to_save_dict() -> Dictionary:
	return {"stores": _stores.duplicate(true)}


func from_save_dict(data: Dictionary) -> void:
	# A load over a live world: its van and boxes go (they are never saved;
	# the order rebuilds them), or the next van would bring them a second time.
	if NetUtil.is_server(self):
		_free_live()
	_drop_live()
	_stores.clear()
	var rows: Variant = data.get("stores", {})
	if typeof(rows) == TYPE_DICTIONARY:
		for key: Variant in rows:
			var row: Variant = rows[key]
			if typeof(row) != TYPE_DICTIONARY:
				continue
			var clean := (row as Dictionary).duplicate(true)
			for field: String in ["till", "sold", "revenue", "collected"]:
				clean[field] = maxi(0, int(clean.get(field, 0)))
			# Stock is per real item. Saves from the old placeholder products
			# ("hand_tools", "paint", ...) start over with a starter shelf.
			var sold := StoreCatalog.product_ids(StringName(String(key)))
			var shelf: Dictionary = {}
			var raw: Variant = clean.get("stock", {})
			if typeof(raw) == TYPE_DICTIONARY:
				for product: Variant in raw:
					if sold.has(StringName(String(product))):
						shelf[String(product)] = maxi(0, int(raw[product]))
			if shelf.is_empty():
				shelf = _starter_stock(StringName(String(key)))
			clean["stock"] = shelf
			# An order of old products can no longer be shelved.
			var job: Variant = clean.get("order", {})
			if typeof(job) == TYPE_DICTIONARY and not (job as Dictionary).is_empty():
				for product: Variant in (job as Dictionary).get("boxes", []):
					if not sold.has(StringName(String(product))):
						clean["order"] = {}
						break
			if typeof(clean.get("order")) != TYPE_DICTIONARY:
				clean["order"] = {}
			_keep_box_sizes(clean["order"])
			if typeof(clean.get("log")) != TYPE_ARRAY:
				clean["log"] = []
			# Only rows that had them keep them, so a save loads back the same.
			if clean.has("launder"):
				clean["launder"] = _clean_batch(clean["launder"])
			if clean.has("laundered"):
				clean["laundered"] = maxi(0, int(clean["laundered"]))
			if clean.has("usual"):
				clean["usual"] = _clean_usual(clean["usual"], sold)
			_clean_employee(clean)
			_stores[String(key)] = clean
	_changed()


## A saved row's `usual` (product -> boxes the crew last ordered of it): only
## lines the shop sells, 1..[constant StoreCatalog.FULL_BOXES] boxes.
static func _clean_usual(raw: Variant, sold: Array[StringName]) -> Dictionary:
	var out := {}
	if typeof(raw) != TYPE_DICTIONARY:
		return out
	for key: Variant in raw:
		if sold.has(StringName(String(key))):
			out[String(key)] = clampi(int((raw as Dictionary)[key]), 1, StoreCatalog.FULL_BOXES)
	return out


## An order saved before boxes grew has no `units`: it was paid at the old
## box size, so its boxes still arrive with that many units.
static func _keep_box_sizes(job: Dictionary) -> void:
	if job.is_empty():
		return
	var sizes: Variant = job.get("units")
	if typeof(sizes) != TYPE_DICTIONARY:
		sizes = {}
		job["units"] = sizes
	for product: Variant in job.get("boxes", []):
		if not (sizes as Dictionary).has(String(product)):
			sizes[String(product)] = StoreCatalog.old_box_units(StringName(String(product)))


## [param of]: the change is about that one business ([member change_of]);
## [param stock]: and only moved units of its stock ([member change_is_stock]).
func _changed(of: StringName = &"", stock: bool = false) -> void:
	_dirty = false
	_emit_changed(of, stock)
	_push_state()


func _emit_changed(of: StringName = &"", stock: bool = false) -> void:
	change_of = of
	change_is_stock = stock and of != &""
	stores_changed.emit()
	change_of = &""
	change_is_stock = false


## Host: what changed since the last push, per shop and per field. Every push
## used to carry every shop's whole row (stock, order, the ten-line sales log)
## to every peer, up to 2.5 times a second while customers bought: about 1 KB
## per owned shop per push. A sale is now its shop's changed stock lines, the
## three counters and the one new log line. The whole table still goes to a
## peer when it joins ([method _on_peer_ready]).
func _push_state() -> void:
	if not NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	var patches := {}
	var gone := PackedStringArray()
	for key: Variant in _stores:
		var row: Dictionary = _stores[key]
		if not _sent_rows.has(key):
			patches[key] = {"=": row}
			_sent_rows[key] = row.duplicate(true)
			continue
		var patch := _row_patch(_sent_rows[key], row)
		if not patch.is_empty():
			patches[key] = patch
			_sent_rows[key] = row.duplicate(true)
	for key: Variant in _sent_rows.keys():
		if not _stores.has(key):
			gone.append(String(key))
			_sent_rows.erase(key)
	if patches.is_empty() and gone.is_empty():
		return
	_apply_rows.rpc(patches, gone)


## What turns row [param was] into [param now]: "=" fields set whole, "~"
## dictionary fields with only their changed keys, "-" fields removed, "log+"
## the new lines at the head of the sales log. Empty when nothing changed.
static func _row_patch(was: Dictionary, now: Dictionary) -> Dictionary:
	var patch := {}
	var sets := {}
	var subs := {}
	var drops: Array = []
	for field: Variant in now:
		var value: Variant = now[field]
		if not was.has(field):
			sets[field] = value
			continue
		var old: Variant = was[field]
		if typeof(old) == typeof(value) and old == value:
			continue
		if String(field) == "log" and value is Array and old is Array:
			var fresh := _log_fresh(old, value)
			if fresh > 0:
				patch["log+"] = (value as Array).slice(0, fresh)
				continue
		if value is Dictionary and old is Dictionary:
			var sub := _dict_patch(old, value)
			if not sub.is_empty():
				subs[field] = sub
				continue
		sets[field] = value
	for field: Variant in was:
		if not now.has(field):
			drops.append(field)
	if not sets.is_empty():
		patch["="] = sets
	if not subs.is_empty():
		patch["~"] = subs
	if not drops.is_empty():
		patch["-"] = drops
	return patch


## The keys of [param now] that differ from [param was]; empty when a key was
## removed or everything changed (the caller then sends the field whole).
static func _dict_patch(was: Dictionary, now: Dictionary) -> Dictionary:
	for key: Variant in was:
		if not now.has(key):
			return {}
	var sub := {}
	for key: Variant in now:
		var value: Variant = now[key]
		if not was.has(key) or typeof(was[key]) != typeof(value) or was[key] != value:
			sub[key] = value
	return sub if sub.size() < now.size() else {}


## How many lines were pushed onto the head of the sales log between
## [param was] and [param now] (the tail drops off at LOG_SIZE); 0 when
## [param now] is not [param was] with new lines in front.
static func _log_fresh(was: Array, now: Array) -> int:
	for n: int in range(1, mini(now.size(), 4) + 1):
		var kept := now.size() - n
		if kept <= was.size() and now.slice(n) == was.slice(0, kept):
			return n
	return 0


## The fields a sale moves ([method _sell]): a change of only these is a stock
## change for the listeners ([member change_is_stock]).
const SALE_FIELDS: Array[String] = ["stock", "till", "sold", "revenue", "log", "log+"]


@rpc("authority", "call_remote", "reliable")
func _apply_rows(patches: Dictionary, gone: PackedStringArray) -> void:
	if not NetUtil.from_server(self):
		return
	var sale_only := gone.is_empty() and patches.size() == 1
	var last := ""
	for key: String in gone:
		_stores.erase(key)
	for key: Variant in patches:
		last = String(key)
		var patch: Dictionary = patches[key]
		var held: Variant = _stores.get(last)
		var row: Dictionary = held if held is Dictionary else {}
		var sets: Dictionary = patch.get("=", {})
		for field: Variant in sets:
			row[field] = sets[field]
			sale_only = sale_only and SALE_FIELDS.has(String(field))
		var subs: Dictionary = patch.get("~", {})
		for field: Variant in subs:
			var sub: Variant = row.get(field)
			if not (sub is Dictionary):
				sub = {}
			(sub as Dictionary).merge(subs[field], true)
			row[field] = sub
			sale_only = sale_only and SALE_FIELDS.has(String(field))
		for field: Variant in patch.get("-", []):
			row.erase(field)
			sale_only = false
		if patch.has("log+"):
			var history: Array = row.get("log", []) if row.get("log") is Array else []
			var fresh: Array = patch["log+"]
			for i: int in range(fresh.size() - 1, -1, -1):
				history.push_front(fresh[i])
			while history.size() > StoreCatalog.LOG_SIZE:
				history.pop_back()
			row["log"] = history
		_stores[last] = row
	# One shop's sale: listeners refresh that shop's stock, as on the host.
	if sale_only and last != "":
		_emit_changed(StringName(last), true)
	else:
		stores_changed.emit()


func _on_peer_ready(peer_id: int) -> void:
	if not NetUtil.is_server(self) or peer_id <= 1 or multiplayer.multiplayer_peer == null:
		return
	# What is pending goes to everyone first, so the next delta starts from
	# what this table holds; then the joiner gets the whole table.
	_push_state()
	_apply_state.rpc_id(peer_id, _stores)


@rpc("authority", "call_remote", "reliable")
func _apply_state(data: Dictionary) -> void:
	if not NetUtil.from_server(self):
		return
	_stores = data.duplicate(true)
	stores_changed.emit()


func _on_session_ended(_reason: String) -> void:
	_sent_rows.clear()
	_drop_live()


## New game in the same world: the old tills, vans, boxes and customers go.
func _free_live() -> void:
	# Employees first: one with a box in his arms puts it down, then it goes too.
	for npc: Variant in _employees.values():
		if is_instance_valid(npc):
			(npc as Node).queue_free()
	var nodes: Array = _tills.values() + _vans.values()
	for list: Variant in _boxes.values() + _customers.values():
		if typeof(list) == TYPE_ARRAY:
			nodes.append_array(list as Array)
	for node: Variant in nodes:
		if is_instance_valid(node) and node is Node:
			(node as Node).queue_free()


## Forget live world nodes. Their rows stay; vans and boxes come back from
## the order state on the next world.
func _drop_live() -> void:
	_tills.clear()
	_customers.clear()
	_vans.clear()
	_boxes.clear()
	_van_leave.clear()
	_van_ready.clear()
	_van_loads.clear()
	_van_empty.clear()
	_box_rows.clear()
	_van_retry.clear()
	_van_stuck.clear()
	_van_blocked_told.clear()
	_van_hold.clear()
	_employees.clear()
	_employee_stands.clear()
	_employee_awake_at.clear()
	_employee_sim_left.clear()
	_auto_restock_wait.clear()
	_auto_restock_told.clear()
	_sale_in.clear()
	_customer_in.clear()
	_shop_ring.clear()
	_shop_turn = 0
	_shop_ring_wait = 0.0
	_shop_seen.clear()
	_upkeep_owed = 0.0


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

static func _plain_basket(basket: Dictionary) -> Dictionary:
	var out := {}
	for key: Variant in basket:
		var n := clampi(int(basket[key]), 0, StoreCatalog.MAX_BOXES)
		if n > 0:
			out[String(key)] = n
	return out


func _clock_text() -> String:
	var t := clampf(GameState.time_of_day, 0.0, 0.999999) * 24.0
	var h := int(t)
	return "DAY %d %02d:%02d" % [GameState.day, h, int((t - float(h)) * 60.0)]


func _toast_why(why: String, player: Player) -> void:
	if not why.is_empty():
		_toast_one(player, why, false)


func _toast_all(text: String, good: bool) -> void:
	UIManager.toast(text, UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN, 2.8)
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_toast.rpc(text, good)


func _toast_one(player: Player, text: String, good: bool) -> void:
	if player == null or player.is_local or multiplayer.multiplayer_peer == null:
		UIManager.toast(text, UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN, 2.4)
	else:
		_rpc_toast.rpc_id(player.peer_id, text, good)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String, good: bool) -> void:
	UIManager.toast(text, UIManager.ToastKind.GOOD if good else UIManager.ToastKind.WARN, 2.8)


# --------------------------------------------------------------------------
# Fit-out: bare shops, shelves, perks, the setup side quest
# --------------------------------------------------------------------------

## Business whose shop floor holds [param pos], or empty.
func shop_at(pos: Vector3) -> StringName:
	var hollow := _hollow_at(pos)
	if hollow != null and hollow.shop_business() != &"":
		return hollow.shop_business()
	for row: Dictionary in TurfCatalog.businesses():
		var vendor := Turf.vendor_node(StringName(row["id"]))
		if vendor != null and _hollow_at(vendor.global_position) == null \
				and pos.distance_to(vendor.global_position) <= SHOP_REACH:
			return StringName(row["id"])
	return &""


## The hollow around floor-level [param pos], looked for [constant FLOOR_LIFT] up.
func _hollow_at(pos: Vector3) -> BuildingInterior:
	return BuildingInterior.around(pos + Vector3.UP * FLOOR_LIFT, get_tree())


## The interior a business trades in (cached), or null.
func interior_of(id: StringName) -> BuildingInterior:
	var cached: Variant = _interiors.get(String(id))
	if is_instance_valid(cached):
		return cached as BuildingInterior
	for node: Node in get_tree().get_nodes_in_group(BuildingInterior.GROUP):
		var hollow := node as BuildingInterior
		if hollow != null and hollow.shop_business() == id:
			_interiors[String(id)] = hollow
			return hollow
	return null


## True once the crew bought [param id] and its stock fixtures were cleared.
func is_bare(id: StringName) -> bool:
	return owned(id) and bool(store_row(id).get("bare", false))


## Sale shelves that count for [param id]: the crew's plus surviving fixtures.
func shelf_count(id: StringName) -> int:
	return StoreShelf.live_in(id, get_tree()).size()


func perk_level(id: StringName, perk: StringName) -> int:
	var perks: Dictionary = store_row(id).get("perks", {})
	return int(perks.get(String(perk), 0))


func max_customers(id: StringName) -> int:
	return StoreCatalog.MAX_CUSTOMERS + perk_level(id, StoreCatalog.PERK_CUSTOMERS) / 2


## Setup side quest of a freshly bought shop: {shelves, ordered, done} or {}.
func setup_state(id: StringName) -> Dictionary:
	var setup: Dictionary = store_row(id).get("setup", {})
	if setup.is_empty() or not owned(id):
		return {}
	return {"shelves": shelf_count(id), "ordered": int(setup.get("ordered", 0)),
		"done": bool(setup.get("done", false))}


## Every peer: a bare shop hides its stock fixtures, any other shows them.
func _sync_layouts() -> void:
	for row: Dictionary in TurfCatalog.businesses():
		var id := StringName(row["id"])
		var hollow := interior_of(id)
		if hollow == null:
			continue
		var bare := is_bare(id)
		if hollow.is_shop_bare() != bare:
			hollow.set_shop_bare(bare)
			# Fixtures came or went: the employee's stand is picked again.
			_employee_stands.erase(String(id))
			_employee_awake_at.erase(String(id))
	# Shelves come and go as placed props, outside the replicated rows: tell
	# the tracker and the manager when a shop's count moves.
	var moved := false
	var counts := StoreShelf.live_counts(get_tree())
	for id: StringName in owned_ids():
		var count := int(counts.get(id, 0))
		if int(_shelf_seen.get(String(id), -1)) != count:
			_shelf_seen[String(id)] = count
			moved = true
	if moved:
		stores_changed.emit()


func _check_setup(id: StringName) -> void:
	if not NetUtil.is_server(self) or not owned(id):
		return
	var row := _row(id)
	var setup: Dictionary = row.get("setup", {})
	if setup.is_empty() or bool(setup.get("done", false)):
		return
	if shelf_count(id) < StoreCatalog.SETUP_SHELVES \
			or int(setup.get("ordered", 0)) < StoreCatalog.SETUP_BOXES:
		return
	setup["done"] = true
	_changed(id)
	if QuestLog != null:
		QuestLog.announce_milestone("SHOP OPEN", Turf.shop_name(id))
	_toast_all("%s is open for business. More shelves, more sales." % Turf.shop_name(id), true)


func tracker_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	# The shop story walks the same steps meanwhile ([method Story.guides_shop_setup]).
	if Story.guides_shop_setup():
		return out
	for id: StringName in owned_ids():
		var setup := setup_state(id)
		if setup.is_empty() or bool(setup["done"]):
			continue
		var shelves := mini(int(setup["shelves"]), StoreCatalog.SETUP_SHELVES)
		var boxes := mini(int(setup["ordered"]), StoreCatalog.SETUP_BOXES)
		out.append({
			"id": StringName("store_setup_%s" % id),
			"title": "Set up %s" % Turf.shop_name(id),
			"description": "The shop floor is bare. Open the Build Menu (%s) inside." \
				% InputHints.key_label(&"toggle_build"),
			"objectives": [
				{"id": &"shelves", "text": "Place sale shelves  (%d/%d)" % [shelves, StoreCatalog.SETUP_SHELVES],
					"done": shelves >= StoreCatalog.SETUP_SHELVES},
				{"id": &"stock", "text": "Order stock boxes on the store computer  (%d/%d)" \
					% [boxes, StoreCatalog.SETUP_BOXES], "done": boxes >= StoreCatalog.SETUP_BOXES},
			],
		})
	return out


func active_waypoints() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if Story.guides_shop_setup():
		return out
	var player := UIManager.local_player as Node3D if UIManager != null else null
	for id: StringName in owned_ids():
		var setup := setup_state(id)
		if setup.is_empty() or bool(setup["done"]):
			continue
		var at := Turf.shop_position(id)
		if at == Vector3.ZERO or (player != null and in_shop(id, player.global_position)):
			continue
		out.append({"id": &"store_setup", "label": "Set up your shop", "world": WorldWaypointLayer.anchor_person(at),
			"color": QuestLog.WAYPOINT_YELLOW, "quest": StringName("store_setup_%s" % id)})
	return out


# --- perks ---------------------------------------------------------------------

func request_perk(id: StringName, perk: StringName) -> void:
	if NetUtil.is_server(self):
		_perk_result(server_buy_perk(id, perk), UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_perk.rpc_id(NetUtil.SERVER_ID, String(id), String(perk))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_perk(id: String, perk: String) -> void:
	if NetUtil.is_server(self):
		_perk_result(server_buy_perk(StringName(id), StringName(perk)), NetUtil.sender_player(self))


## Server: a refused upgrade toasts why to [param player]; a bought one plays
## the shops' purchase sound for them (the counter's [code]purchase[/code]).
func _perk_result(why: String, player: Player) -> void:
	if not why.is_empty():
		_toast_why(why, player)
	elif player == null or player.is_local or multiplayer.multiplayer_peer == null:
		_purchase_fx()
	else:
		_purchase_fx.rpc_id(player.peer_id)


@rpc("authority", "call_remote", "reliable")
func _purchase_fx() -> void:
	Sfx.play_ui(&"purchase", -8.0)


## "" when bought.
func server_buy_perk(id: StringName, perk: StringName) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	if not owned(id):
		return "That business isn't ours."
	var spec := StoreCatalog.perk(perk)
	if spec.is_empty() or not StoreCatalog.perks_for(id).has(spec):
		return "Unknown upgrade."
	if perk == StoreCatalog.PERK_EMPLOYEE:
		# Hired with a name ([method server_hire]), never as a plain level.
		return "Name your employee first."
	var level := perk_level(id, perk)
	if level >= int(spec["levels"]):
		return "%s is maxed out." % String(spec["name"])
	# Stocking Speed after Hire Employee, Auto Restock after Stocking Speed.
	var need := StoreCatalog.perk_requires(perk)
	if need != &"" and perk_level(id, need) < int(StoreCatalog.perk(need).get("levels", 1)):
		return "Buy %s first." % String(StoreCatalog.perk(need).get("name", ""))
	var cost := StoreCatalog.perk_cost(perk, level)
	if not GameState.bank_try_spend(cost):
		return "The family bank is short %s." % GameState.format_money(cost - GameState.bank_balance())
	var row := _row(id)
	var perks: Dictionary = row.get("perks", {})
	perks[String(perk)] = level + 1
	row["perks"] = perks
	_toast_all("%s: %s level %d." % [Turf.shop_name(id), String(spec["name"]), level + 1], true)
	_changed(id)
	return ""


# --- moving shelves in build mode ------------------------------------------------

## Layouts kept per shop for shelves taken down and not placed again yet.
const PARKED_MAX := 16


## Server: [param shelf] is being taken down in build mode (DESTROY) and goes
## back in the bag as its kit. Its units stay in the stockroom (the shop's
## one stock), so nothing is lost; what it sold and showed is parked, and the
## next kit of the same kind placed in this shop takes it
## ([method server_place_state]). Tells the crew how much went back.
func server_park_shelf(shelf: StoreShelf) -> void:
	if not NetUtil.is_server(self) or shelf == null or not owned(shelf.business):
		return
	var id := shelf.business
	var row := _row(id)
	var shown := shelf.shown_counts()
	var claim := {}
	var units := 0
	for key: Variant in shown:
		claim[String(key)] = int(shown[key])
		units += int(shown[key])
	var parked: Array = row.get("parked", [])
	parked.append({
		"kit": String(shelf.kit_id()),
		"items": StoreShelf.names_of(shelf.layout_items()),
		"back_items": StoreShelf.names_of(shelf.back_items),
		"two_sided": shelf.two_sided,
		"claim": claim,
	})
	while parked.size() > PARKED_MAX:
		parked.pop_front()
	row["parked"] = parked
	if units > 0:
		_toast_all(Loc.plural("%s: shelf taken down, %d unit back in the stockroom.",
			"%s: shelf taken down, %d units back in the stockroom.", units) % [Turf.shop_name(id), units],
			true)
	_changed()


## True when [param id] has a layout parked for a [param kit] shelf (moving
## one never counts against [constant StoreCatalog.MAX_SHELVES]).
func has_parked(id: StringName, kit: StringName) -> bool:
	for entry: Variant in store_row(id).get("parked", []):
		if typeof(entry) == TYPE_DICTIONARY and String((entry as Dictionary).get("kit", "")) == String(kit):
			return true
	return false


## Server: spawn state for a shelf kit placed from the bag at [param at]: the
## owned shop it stands in, plus the oldest layout parked there for that kind
## of shelf (taken off the list), else fresh sections when the shop's range
## does not fit the shelf ([method _fresh_sections]). {} for anything that is
## not a shelf kit in an owned shop.
func server_place_state(item_id: StringName, at: Vector3) -> Dictionary:
	if not NetUtil.is_server(self) or not StoreCatalog.is_shelf_item(item_id):
		return {}
	var id := shop_at(at)
	if id == &"" or not owned(id):
		return {}
	var state := {"business": String(id)}
	var row := _row(id)
	var parked: Array = row.get("parked", [])
	for i in parked.size():
		var entry: Variant = parked[i]
		if typeof(entry) != TYPE_DICTIONARY or String((entry as Dictionary).get("kit", "")) != String(item_id):
			continue
		parked.remove_at(i)
		for key: String in ["items", "back_items", "claim"]:
			var value: Variant = (entry as Dictionary).get(key)
			if (value is Array and not (value as Array).is_empty()) \
					or (value is Dictionary and not (value as Dictionary).is_empty()):
				state[key] = value
		_changed()
		return state
	state.merge(_fresh_sections(id, item_id))
	return state


## Server: what a new [param kit] shelf in [param id] sells when the shop's
## range is bigger than one face of it: the lines no shelf there sells yet
## first (in stock before sold out), then the rest, each face in range order.
## Every placed shelf used to sell the same slice, so lines past it were in
## stock with no block anywhere. {} when the whole range fits (the shelf then
## sells it all, [member StoreShelf.items] empty), and for a kit whose scene
## sets its own [member StoreShelf.items].
func _fresh_sections(id: StringName, kit: StringName) -> Dictionary:
	var catalog := StoreCatalog.product_ids(id)
	var item := ItemDB.get_item(kit)
	if catalog.is_empty() or item == null or item.placeable_scene == null:
		return {}
	# Never in the tree: only its exported layout is read.
	var made := item.placeable_scene.instantiate()
	var probe := made as StoreShelf
	# A shelf with its own list (the drinks fridge) keeps it.
	var per_face := probe.face_slots(catalog.size()) if probe != null and probe.items.is_empty() else 0
	var faces := 2 if probe != null and probe.two_sided else 1
	if made != null:
		made.free()
	if per_face <= 0 or catalog.size() <= per_face:
		return {}
	var sold := {}
	for shelf: StoreShelf in StoreShelf.live_in(id, get_tree()):
		if shelf.is_queued_for_deletion():
			continue
		for line: StringName in shelf.sold_items():
			sold[line] = int(sold.get(line, 0)) + 1
	var index := {}
	for i in catalog.size():
		index[catalog[i]] = i
	var rank := func(line: StringName) -> int:
		return int(sold.get(line, 0)) * 2 + (0 if stock(id, line) > 0 else 1)
	var order := catalog.duplicate()
	order.sort_custom(func(a: StringName, b: StringName) -> bool:
		var ra: int = rank.call(a)
		var rb: int = rank.call(b)
		return ra < rb if ra != rb else int(index[a]) < int(index[b]))
	var out := {}
	for f in faces:
		var face: Array[StringName] = []
		for k in per_face:
			face.append(order[(f * per_face + k) % order.size()])
		face.sort_custom(func(a: StringName, b: StringName) -> bool: return int(index[a]) < int(index[b]))
		out["items" if f == 0 else "back_items"] = StoreShelf.names_of(face)
	return out


# --- customize store -----------------------------------------------------------

## Placed pieces in [param id]'s shop the crew can take back out (RMB).
func fitout_nodes(id: StringName) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var world := WorldRuntime.current
	if world == null or world.props_root == null:
		return out
	for node: Node in world.props_root.get_children():
		var prop := node as Node3D
		if prop == null or not prop.has_meta(&"prop_item_id") or prop.is_queued_for_deletion():
			continue
		if StoreCatalog.fitout_row(StringName(prop.get_meta(&"prop_item_id"))).is_empty():
			continue
		if in_shop(id, prop.global_position):
			out.append(prop)
	return out


## Customize store PURCHASE: [param places] rows are [item_id, Transform3D],
## [param removals] are prop names under the world's props root.
func request_fitout(id: StringName, places: Array, removals: Array) -> void:
	if NetUtil.is_server(self):
		_toast_why(server_fitout(id, places, removals, UIManager.local_player as Player),
			UIManager.local_player as Player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_fitout.rpc_id(NetUtil.SERVER_ID, String(id), places, removals)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_fitout(id: String, places: Array, removals: Array) -> void:
	if NetUtil.is_server(self):
		var player := NetUtil.sender_player(self)
		_toast_why(server_fitout(StringName(id), places, removals, player), player)


## "" when everything was placed / removed and paid for.
func server_fitout(id: StringName, places: Array, removals: Array, player: Player) -> String:
	if not NetUtil.is_server(self) or WorldRuntime.current == null:
		return "Offline."
	if not owned(id):
		return "That business isn't ours."
	if player == null or not in_shop(id, player.global_position):
		return "Stand inside the shop to fit it out."
	var world := WorldRuntime.current
	var mine := fitout_nodes(id)
	var gone: Array[Node3D] = []
	var refund := 0
	for raw: Variant in removals:
		var prop := world.props_root.get_node_or_null(NodePath(String(raw))) as Node3D
		if prop == null or not mine.has(prop) or gone.has(prop):
			continue
		gone.append(prop)
		var price := int(StoreCatalog.fitout_row(StringName(prop.get_meta(&"prop_item_id"))).get("price", 0))
		refund += roundi(float(price) * StoreCatalog.REFUND)
	var shelves := shelf_count(id)
	for prop: Node3D in gone:
		if StoreCatalog.is_shelf_item(StringName(prop.get_meta(&"prop_item_id"))):
			shelves -= 1
	var rows: Array = []
	var cost := 0
	for raw: Variant in places:
		if typeof(raw) != TYPE_ARRAY or (raw as Array).size() < 2:
			continue
		var item_id := StringName((raw as Array)[0])
		var xform: Variant = (raw as Array)[1]
		var spec := StoreCatalog.fitout_row(item_id)
		# A piece this shop's panel never sells (the drinks fridge at the
		# hardware and furniture stores) is dropped like an unknown one.
		if not StoreCatalog.fitout_allowed(id, item_id) or typeof(xform) != TYPE_TRANSFORM3D:
			continue
		if not ItemDB.has_item(item_id):
			continue
		if not in_shop(id, (xform as Transform3D).origin):
			return "Everything has to go inside the shop."
		if StoreCatalog.is_shelf_item(item_id):
			shelves += 1
			if shelves > StoreCatalog.MAX_SHELVES:
				return "A shop holds %d sale shelves at most." % StoreCatalog.MAX_SHELVES
		rows.append([item_id, xform])
		cost += int(spec["price"])
	if rows.is_empty() and gone.is_empty():
		return "Nothing to buy."
	var due := cost - refund
	if due > 0 and not GameState.bank_try_spend(due):
		return "The family bank is short %s." % GameState.format_money(due - GameState.bank_balance())
	if due < 0:
		GameState.bank_add(-due)
	for prop: Node3D in gone:
		WorldRuntime.despawn_placed(prop)
	for row: Array in rows:
		var state := {}
		if StoreCatalog.is_shelf_item(StringName(row[0])):
			state = {"business": String(id)}
			state.merge(_fresh_sections(id, StringName(row[0])))
		WorldRuntime.spawn_placed(StringName(row[0]), row[1] as Transform3D, NetUtil.SERVER_ID, -1, state)
	var sign := "-" if due >= 0 else "+"
	_toast_all("%s: fit-out done (%s%s)." % [Turf.shop_name(id), sign, GameState.format_money(absi(due))], true)
	_changed()
	return ""


# --- laundering ------------------------------------------------------------------

## Most cash one batch at [param id] takes (its limit perk on the laundromat).
func launder_limit(id: StringName) -> int:
	return StoreCatalog.launder_limit(id, perk_level(id, StoreCatalog.PERK_LAUNDER_LIMIT))


## Real seconds one batch at [param id] takes (its speed perk on the laundromat).
func launder_seconds(id: StringName) -> float:
	return float(StoreCatalog.launder_minutes(id, perk_level(id, StoreCatalog.PERK_LAUNDER_SPEED))) * 60.0


## The slider's top: [method launder_limit], or less when [param player]
## carries less cash.
func launder_cap(id: StringName, player: Player = null) -> int:
	return clampi(GameState.cash_count(player), 0, launder_limit(id))


## The running batch at [param id]: {amount, left, time} (seconds), or {}.
func launder_batch(id: StringName) -> Dictionary:
	return store_row(id).get("launder", {})


func is_laundering(id: StringName) -> bool:
	return not launder_batch(id).is_empty()


## Seconds left on [param id]'s batch (0 when none).
func launder_left(id: StringName) -> float:
	return maxf(0.0, float(launder_batch(id).get("left", 0.0)))


func request_launder(id: StringName, amount: int) -> void:
	if NetUtil.is_server(self):
		var player := UIManager.local_player as Player
		_launder_result(server_launder(id, amount, player), player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_launder.rpc_id(NetUtil.SERVER_ID, String(id), amount)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_launder(id: String, amount: int) -> void:
	if NetUtil.is_server(self):
		var player := NetUtil.sender_player(self)
		if player != null:
			_launder_result(server_launder(StringName(id), amount, player), player)


func _launder_result(why: String, player: Player) -> void:
	if not why.is_empty():
		_toast_why(why, player)
	elif player == null or player.is_local or multiplayer.multiplayer_peer == null:
		_purchase_fx()
	else:
		_purchase_fx.rpc_id(player.peer_id)


## Server: [param player] puts [param amount] of their pocket cash in
## [param id]'s wash. "" when the batch started.
func server_launder(id: StringName, amount: int, player: Player) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	if not owned(id):
		return "That business isn't ours."
	if is_laundering(id):
		return "A batch is already in the wash."
	if amount <= 0:
		return "Pick how much to launder."
	var limit := launder_limit(id)
	if amount > limit:
		return "This place takes %s a batch at most." % GameState.format_money(limit)
	if not GameState.try_spend(amount, player):
		return "You don't have %s on you." % GameState.format_money(amount)
	var secs := launder_seconds(id)
	var row := _row(id)
	row["launder"] = {"amount": amount, "left": secs, "time": secs}
	_toast_one(player, "%s: %s in the wash. Back in the bank in %d min." % [Turf.shop_name(id),
		GameState.format_money(amount), roundi(secs / 60.0)], true)
	_changed(id)
	return ""


## Server: every running batch counts down in real play time; a finished one
## pays into the family bank (outside the ATM's weekly cap) and tells the crew.
func _tick_launder(delta: float) -> void:
	for key: Variant in _stores:
		var row: Dictionary = _stores[key]
		var batch: Dictionary = row.get("launder", {})
		if batch.is_empty():
			continue
		batch["left"] = float(batch.get("left", 0.0)) - delta * launder_speed
		if float(batch["left"]) > 0.0:
			continue
		var amount := int(batch.get("amount", 0))
		row["launder"] = {}
		row["laundered"] = int(row.get("laundered", 0)) + amount
		# Washed money only moves: it was earned once already.
		GameState.bank_add(amount, false)
		var id := StringName(String(key))
		_toast_all("%s: %s laundered and added to the bank." % [Turf.shop_name(id),
			GameState.format_money(amount)], true)
		_launder_done_fx()
		if multiplayer.multiplayer_peer != null:
			_launder_done_fx.rpc()
		_changed()


@rpc("authority", "call_remote", "reliable")
func _launder_done_fx() -> void:
	Sfx.play_ui(&"money", -10.0)


## A saved batch, or {} when it is not one.
static func _clean_batch(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_DICTIONARY or (raw as Dictionary).is_empty():
		return {}
	var batch := raw as Dictionary
	var amount := int(batch.get("amount", 0))
	if amount <= 0:
		return {}
	var time := maxf(1.0, float(batch.get("time", 0.0)))
	return {"amount": amount, "left": clampf(float(batch.get("left", 0.0)), 0.0, time), "time": time}


# --------------------------------------------------------------------------
# Employees (Upgrades.exe EMPLOYEE branch, [StoreEmployeeNpc])
# --------------------------------------------------------------------------

const EMPLOYEE_SCENE := "res://scenes/npc/store_employee_npc.tscn"
## The employee stands in once a player is this close to his stand (m); he
## then stays (asleep when nobody is near) until the shop is lost.
const EMPLOYEE_SPAWN_RANGE := 150.0
const EMPLOYEE_TICK := 1.0
## Order boxes lying loose this close to the van spot (or anywhere in the
## shop) are his to carry too; ones carried further off are the crew's.
const EMPLOYEE_BOX_RANGE := 25.0
## Boxes faster than this are mid-throw (maybe onto a shelf): left alone.
const EMPLOYEE_BOX_MOVING := 0.8
## His spot at the van: this far behind its rear doors (m, +Z of the van).
const EMPLOYEE_VAN_BEHIND := 3.3
## [method employee_status]: why he is not carrying boxes.
const EMPLOYEE_NO_DELIVERY := &"no_delivery"
const EMPLOYEE_NO_SHELVES := &"no_shelves"
const EMPLOYEE_WORKING := &"working"


func employee_hired(id: StringName) -> bool:
	return perk_level(id, StoreCatalog.PERK_EMPLOYEE) >= 1


## The name the crew gave [param id]'s employee ("" when none is hired).
func employee_name(id: StringName) -> String:
	var row: Variant = store_row(id).get("employee", {})
	return String((row as Dictionary).get("name", "")) if typeof(row) == TYPE_DICTIONARY else ""


## Server: [param id]'s employee in the world, or null.
func employee_of(id: StringName) -> StoreEmployeeNpc:
	var npc: Variant = _employees.get(String(id))
	if not is_instance_valid(npc) or (npc as Node).is_queued_for_deletion():
		return null
	return npc as StoreEmployeeNpc


## [param sex]: [constant EMPLOYEE_MAN], [constant EMPLOYEE_WOMAN] (the hire
## card's toggle), else guessed from the name ([method StoreCatalog.guess_female]).
func request_hire(id: StringName, employee: String, sex: int = EMPLOYEE_GUESS) -> void:
	var name := StoreCatalog.clean_employee_name(employee)
	if NetUtil.is_server(self):
		var player := UIManager.local_player as Player
		_perk_result(server_hire(id, name, player, sex), player)
	elif multiplayer.multiplayer_peer != null:
		_rpc_hire.rpc_id(NetUtil.SERVER_ID, String(id), name, sex)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hire(id: String, employee: String, sex: int) -> void:
	if NetUtil.is_server(self):
		var player := NetUtil.sender_player(self)
		_perk_result(server_hire(StringName(id), employee, player, sex), player)


## [method server_hire]'s body choice: guessed from the name, a man, a woman.
const EMPLOYEE_GUESS := -1
const EMPLOYEE_MAN := 0
const EMPLOYEE_WOMAN := 1


## Server: hire [param id]'s employee, named [param employee] (cleaned here
## too: a client's text is never trusted), for
## [constant StoreCatalog.EMPLOYEE_COST] from the family bank. "" when hired.
## The body is a random street skin of [param sex] ([constant EMPLOYEE_MAN] /
## [constant EMPLOYEE_WOMAN]; any other value: guessed from the name).
func server_hire(id: StringName, employee: String, _player: Player = null, sex: int = EMPLOYEE_GUESS) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	if not owned(id):
		return "That business isn't ours."
	if not StoreCatalog.has_stock(id):
		return "This business has no stock to shelve."
	if employee_hired(id):
		return "%s already works here." % employee_name(id)
	var name := StoreCatalog.clean_employee_name(employee)
	if name.is_empty():
		return "Give your employee a name."
	if not GameState.bank_try_spend(StoreCatalog.EMPLOYEE_COST):
		return "The family bank is short %s." % GameState.format_money(
			StoreCatalog.EMPLOYEE_COST - GameState.bank_balance())
	var row := _row(id)
	var perks: Dictionary = row.get("perks", {})
	perks[String(StoreCatalog.PERK_EMPLOYEE)] = 1
	row["perks"] = perks
	# The body is of the sex the card picked (checked here: any other value is
	# guessed from the name), kept from now on.
	var female := sex == EMPLOYEE_WOMAN if sex == EMPLOYEE_MAN or sex == EMPLOYEE_WOMAN \
		else StoreCatalog.guess_female(name)
	row["employee"] = {"name": name, "model": CharacterVisual.random_model_path_of(female)}
	_toast_all("%s: %s is hired and stocks the shelves when the van comes." % [Turf.shop_name(id), name], true)
	_employee_left = 0.0
	_changed(id)
	SaveGame.save_soon()
	return ""


## A saved row's employee: a clean name, a body that exists; a hired shop
## always has a name. Rows without one stay without one.
static func _clean_employee(row: Dictionary) -> void:
	var perks: Variant = row.get("perks", {})
	var hired := typeof(perks) == TYPE_DICTIONARY \
		and int((perks as Dictionary).get(String(StoreCatalog.PERK_EMPLOYEE), 0)) >= 1
	if not row.has("employee") and not hired:
		return
	var raw: Variant = row.get("employee", {})
	var info: Dictionary = (raw as Dictionary) if typeof(raw) == TYPE_DICTIONARY else {}
	var name := StoreCatalog.clean_employee_name(String(info.get("name", "")))
	if name.is_empty():
		name = "Employee"
	var model := String(info.get("model", ""))
	if model.is_empty() or not ResourceLoader.exists(model):
		model = CharacterVisual.random_model_path_of(StoreCatalog.guess_female(name))
	row["employee"] = {"name": name, "model": model}


## Server: why [param id]'s employee is or is not carrying boxes:
## [constant EMPLOYEE_NO_DELIVERY] (no van or box of an arrived order for
## him), [constant EMPLOYEE_NO_SHELVES], else [constant EMPLOYEE_WORKING].
func employee_status(id: StringName) -> StringName:
	var npc := employee_of(id)
	if npc != null and npc.carried_box() != null:
		return EMPLOYEE_WORKING
	if employee_next_box(id, Vector3.ZERO) == null:
		return EMPLOYEE_NO_DELIVERY
	if StoreShelf.live_in(id, get_tree()).is_empty():
		return EMPLOYEE_NO_SHELVES
	return EMPLOYEE_WORKING


## Server, every [constant EMPLOYEE_TICK]: a hired shop's employee stands in
## once a player comes near (one body a tick at most); a shop lost or no
## longer hiring sends him off (a box in his arms goes down, never lost).
func _tick_employees(delta: float) -> void:
	_employee_left -= delta
	_employee_owed += delta
	if _employee_left > 0.0:
		return
	_employee_left = EMPLOYEE_TICK
	var step := _employee_owed
	_employee_owed = 0.0
	for id: StringName in owned_ids():
		if employee_hired(id) and StoreCatalog.has_stock(id):
			_tick_employee_sim(id, step)
			_tick_auto_restock(id, step)
	for key: Variant in _employees.keys():
		var id := StringName(String(key))
		if employee_of(id) == null:
			_employees.erase(key)
		elif not owned(id) or not employee_hired(id) or not StoreCatalog.has_stock(id):
			_dismiss_employee(id)
		elif not _employee_stands.has(String(id)):
			# Picked again after a bare / fitted-out switch.
			var again := employee_stand(id)
			if again.origin != Vector3.INF:
				employee_of(id).set_stand(again)
	for id: StringName in owned_ids():
		if _employees.has(String(id)) or not employee_hired(id) or not StoreCatalog.has_stock(id):
			continue
		var stand := employee_stand(id)
		if stand.origin == Vector3.INF or not _player_near(stand.origin, EMPLOYEE_SPAWN_RANGE):
			continue
		if _spawn_employee(id, stand):
			return


func _spawn_employee(id: StringName, stand: Transform3D) -> bool:
	var world := WorldRuntime.current
	if world == null:
		return false
	var info: Variant = store_row(id).get("employee", {})
	var model := String((info as Dictionary).get("model", "")) if typeof(info) == TYPE_DICTIONARY else ""
	var forward := -stand.basis.z
	var made := WorldRuntime.spawn_npc(&"store_employee", Npc.spawn_floor(stand.origin, world), 0.0,
		EMPLOYEE_SCENE, model, NodePath(), 0.0, {
			"business": String(id), "employee_name": employee_name(id),
			"yaw": atan2(-forward.x, -forward.z),
		}) as StoreEmployeeNpc
	if made == null:
		return false
	made.set_stand(stand)
	_employees[String(id)] = made
	return true


func _dismiss_employee(id: StringName) -> void:
	var npc := employee_of(id)
	_employees.erase(String(id))
	if npc != null:
		npc.server_drop_carry()
		npc.queue_free()


# --- off-screen stocking -----------------------------------------------------
#
# The employee's body only works while a player is near: past his shop's
# interior activation distance (35 m) the floor guard holds him still at his
# stand ([method Npc._guard_floor]), past [constant Npc.FREEZE_RANGE] he dozes,
# past [constant EMPLOYEE_SPAWN_RANGE] he was never stood in, and past
# [constant VAN_CALL_RANGE] no van comes at all. Then the host stocks for him
# on a timer: one box of the arrived order onto the shop's stock every
# [method employee_box_seconds] (his real pace), taken from the van or the
# floor like he would, or straight from the order while no van stands there.
# No nav, no body, one dictionary lookup a second per hired shop.

## Off-screen pace: his real walk over the straight line from the van spot to
## the shelf. Measured at Downtown Hardware (van spot 9.9 m from the nearest
## shelf): he takes 12.3-13 s a box, this pace 12.4 s (his spot behind the van
## and the shelf face he stands at shorten the walk as much as the corners
## lengthen it).
const EMPLOYEE_SIM_PATH := 1.0
## Seconds a box takes him besides the walking (picking it up, shelving it).
const EMPLOYEE_SIM_HANDLE := 2.0
## Off-screen seconds per box are kept inside this range.
const EMPLOYEE_SIM_SECONDS := Vector2(5.0, 60.0)


## Server: [param id]'s employee is not working the floor himself (not stood
## in, dozing, or held still in a sleeping interior), so the host stocks for
## him. A dead one stocks nothing until he is cleared and stands in again.
func employee_away(id: StringName) -> bool:
	var npc := employee_of(id)
	if npc == null:
		return true
	return not npc.is_dead() and not npc.on_duty()


## Seconds one box of [param id]'s order takes the employee: the van spot to
## the nearest sale shelf and back at his pace ([method StoreEmployeeNpc.work_speed]),
## [constant EMPLOYEE_SIM_PATH] for the turns, plus [constant EMPLOYEE_SIM_HANDLE].
func employee_box_seconds(id: StringName) -> float:
	var van := _live_van(String(id))
	var from := van.global_position if van != null else _van_spot(id).origin
	var shelf := employee_shelf(id, from)
	var walk := 2.0 * from.distance_to(shelf.global_position) * EMPLOYEE_SIM_PATH if shelf != null else 0.0
	var mult := StoreCatalog.stock_speed_mult(perk_level(id, StoreCatalog.PERK_STOCK_SPEED))
	return clampf((walk / StoreEmployeeNpc.WORK_SPEED + EMPLOYEE_SIM_HANDLE) / mult,
		EMPLOYEE_SIM_SECONDS.x, EMPLOYEE_SIM_SECONDS.y)


## Server, every employee tick ([param step] seconds): while the employee is
## away ([method employee_away]) and an arrived order has boxes for a shop
## with a sale shelf, shelve the next box each time his pace comes round. A
## big step shelves several (never more than there are boxes).
func _tick_employee_sim(id: StringName, step: float) -> void:
	var key := String(id)
	if not employee_away(id) or not has_order(id) or not order_arrived(id) \
			or int(_shelf_seen.get(key, 0)) <= 0:
		_employee_sim_left.erase(key)
		return
	var left := float(_employee_sim_left.get(key, employee_box_seconds(id))) - step
	while left <= 0.0:
		if not _employee_sim_box(id) or not has_order(id):
			_employee_sim_left.erase(key)
			return
		left += employee_box_seconds(id)
	_employee_sim_left[key] = left


## Server: the off-screen employee shelves one box of [param id]'s order: a
## box he could carry ([method employee_box_free]: in the van's bay, loose by
## the van or in the shop), else one the order still owes while no van stands
## there. False when there is none (a crewmate holds the last one, ...).
func _employee_sim_box(id: StringName) -> bool:
	var key := String(id)
	for node: Variant in _live_boxes(key):
		var box := node as StoreBox
		if not employee_box_free(id, box):
			continue
		var hold: Variant = box.get_meta(&"cargo_hold") if box.has_meta(&"cargo_hold") else null
		if is_instance_valid(hold) and hold is StorageVolume:
			(hold as StorageVolume).release(box)
		var product := box.product
		var units := maxi(box.units, 1)
		(_boxes.get(key, []) as Array).erase(box)
		(_box_rows.get(key, {}) as Dictionary).erase(box.get_instance_id())
		box.queue_free()
		_employee_sim_stock(id, product, units)
		return true
	if _live_van(key) != null:
		return false
	var owed := _owed_products(key)
	if owed.is_empty():
		return false
	var product := StringName(String(owed[0]))
	_employee_sim_stock(id, product, maxi(order_box_units(id, product), 1))
	return true


## Server: [param units] of [param product] onto [param id]'s stock, the
## order's count down, as a box shelved ([method server_shelve]) without the
## shelf, the pop or the sound (nobody is there to see them).
func _employee_sim_stock(id: StringName, product: StringName, units: int) -> void:
	var row := _row(id)
	var shelf: Dictionary = row["stock"]
	var key := String(product)
	shelf[key] = int(shelf.get(key, 0)) + units
	row["warned"] = false
	employee_sim_boxes += 1
	var left: Array = (row.get("order", {}) as Dictionary).get("left", [])
	left.erase(key)
	if has_order(id) and left.is_empty():
		_finish_order(id)
		_toast_all("%s: %s put the whole delivery on the shelves." % [Turf.shop_name(id), employee_name(id)], true)
	_changed(id)


# --- Auto Restock ------------------------------------------------------------

## Seconds before Auto Restock tries again after it could not order.
const AUTO_RESTOCK_RETRY := 30.0
## [method server_auto_restock]: no line is sold out, nothing to order.
const AUTO_RESTOCK_IDLE := "Nothing is sold out."  # NO_TRANSLATE


## Server, every employee tick: with Auto Restock bought and no delivery on,
## a sold-out line has the employee order ([method server_auto_restock]). A
## refused order (short bank, no shelves) waits [constant AUTO_RESTOCK_RETRY].
func _tick_auto_restock(id: StringName, step: float) -> void:
	if perk_level(id, StoreCatalog.PERK_AUTO_RESTOCK) < 1 or has_order(id):
		return
	var key := String(id)
	var wait := float(_auto_restock_wait.get(key, 0.0)) - step
	if wait > 0.0:
		_auto_restock_wait[key] = wait
		return
	_auto_restock_wait.erase(key)
	var why := server_auto_restock(id)
	if why == "":
		_auto_restock_told.erase(key)
	elif why != AUTO_RESTOCK_IDLE:
		_auto_restock_wait[key] = AUTO_RESTOCK_RETRY


## Lines of [param id] Auto Restock would order now (product -> boxes), or {}
## while no line is sold out. Every line under one box's worth is topped up
## with the boxes the crew last ordered of it (the row's `usual`, 1
## when never ordered), never past its full stock bar
## ([constant StoreCatalog.FULL_BOXES] boxes).
func auto_restock_wants(id: StringName) -> Dictionary:
	var row := store_row(id)
	var shelf: Dictionary = row.get("stock", {})
	var sold_out := false
	for key: Variant in shelf:
		if int(shelf[key]) <= 0:
			sold_out = true
			break
	if not sold_out:
		return {}
	var usual: Dictionary = row.get("usual", {}) if typeof(row.get("usual")) == TYPE_DICTIONARY else {}
	var sold := StoreCatalog.product_ids(id)
	var wants := {}
	for key: Variant in shelf:
		var product := StringName(String(key))
		if not sold.has(product):
			continue
		var units := maxi(StoreCatalog.box_units(product), 1)
		var have := maxi(0, int(shelf[key]))
		if have >= units:
			continue
		var room := StoreCatalog.FULL_BOXES - ceili(float(have) / float(units))
		var boxes := mini(clampi(int(usual.get(String(key), 1)), 1, StoreCatalog.FULL_BOXES), room)
		if boxes > 0:
			wants[String(key)] = boxes
	return wants


## Server: Auto Restock's order for [param id] through the normal Stock.gom
## path ([method server_order]: same prices, paid from the family bank, one
## delivery at a time, [constant StoreCatalog.MAX_BOXES] at most). Sold-out
## lines first, a box a line a round, as much as the bank pays for. "" when
## ordered; [constant AUTO_RESTOCK_IDLE] when nothing is sold out.
func server_auto_restock(id: StringName) -> String:
	if not NetUtil.is_server(self):
		return "Offline."
	if not owned(id) or not employee_hired(id) or perk_level(id, StoreCatalog.PERK_AUTO_RESTOCK) < 1:
		return "No Auto Restock here."  # NO_TRANSLATE
	if has_order(id):
		return "A delivery is already on its way."
	var wants := auto_restock_wants(id)
	if wants.is_empty():
		return AUTO_RESTOCK_IDLE
	if shelf_count(id) <= 0:
		return "There are no shelves to stock up."
	var shelf: Dictionary = store_row(id).get("stock", {})
	var lines: Array = wants.keys()
	# Sold out first, then the emptiest; by id on a tie (the same order every time).
	lines.sort_custom(func(a: Variant, b: Variant) -> bool:
		var ha := int(shelf.get(a, 0))
		var hb := int(shelf.get(b, 0))
		return ha < hb if ha != hb else String(a) < String(b))
	var each := {}
	for key: Variant in lines:
		each[key] = int(StoreCatalog.product(id, StringName(String(key))).get("cost", 0))
	var bank := GameState.bank_balance()
	var basket := {}
	var cost := 0
	var boxes := 0
	for pass_n in StoreCatalog.FULL_BOXES:
		for key: Variant in lines:
			if boxes >= StoreCatalog.MAX_BOXES:
				break
			var price := int(each[key])
			if int(wants[key]) <= pass_n or price <= 0 or cost + price > bank:
				continue
			basket[key] = pass_n + 1
			cost += price
			boxes += 1
	if basket.is_empty():
		var key := String(id)
		if not _auto_restock_told.has(key):
			_auto_restock_told[key] = true
			_toast_all("%s: %s can't restock. The family bank is short." % [Turf.shop_name(id), employee_name(id)], false)
		return "The family bank is short."  # NO_TRANSLATE
	return server_order(id, basket, true)


## Server: where [param id]'s employee waits: a StoreSpot EMPLOYEE marker,
## else beside the store computer (the manager's office), else beside the
## shopkeeper; on the navmesh, inside the shop, room to stand. Facing the
## shop floor (-Z). Picked once, and only when it can be picked the same way
## every run ([method _employee_stand_ready]: navmesh up, the shop's interior
## awake for a physics frame or two, so its desks and shelves collide); until
## then origin INF, as with no shop. A bare / fitted-out switch picks again.
func employee_stand(id: StringName) -> Transform3D:
	var cached: Variant = _employee_stands.get(String(id))
	if cached is Transform3D:
		return cached
	if not _employee_stand_ready(id):
		return Transform3D(Basis.IDENTITY, Vector3.INF)
	var picked := _pick_employee_stand(id)
	if picked.origin != Vector3.INF:
		_employee_stands[String(id)] = picked
	return picked


## Physics frames an interior must have been awake before its stand is
## picked (bodies woken this frame may not be in the space yet).
const EMPLOYEE_STAND_SETTLE := 3
## Room the employee's stand keeps round his capsule (m): a desk edge, a
## shelf, a chair or a wall at least this far from his body.
const EMPLOYEE_STAND_RADIUS := 0.42
const EMPLOYEE_STAND_LIFT := 0.18
const EMPLOYEE_STAND_TOP := 1.85
## World, placed props / furniture, vehicles, storage walls.
const EMPLOYEE_STAND_MASK := 1 | 16 | 128 | 512
var _employee_awake_at: Dictionary = {} ## id -> physics frame its interior was first seen awake
var _employee_probe: PhysicsShapeQueryParameters3D


func _employee_stand_ready(id: StringName) -> bool:
	if not NpcNav.is_ready() or WorldRuntime.current == null:
		return false
	var hollow := interior_of(id)
	if hollow == null:
		var vendor := Turf.vendor_node(id) if Turf != null else null
		if vendor != null and vendor.is_inside_tree():
			hollow = BuildingInterior.around(vendor.global_position + Vector3.UP * 0.5, get_tree())
	if hollow == null:
		return true
	if not hollow.is_interior_active():
		_employee_awake_at.erase(String(id))
		return false
	var now := Engine.get_physics_frames()
	if not _employee_awake_at.has(String(id)):
		_employee_awake_at[String(id)] = now
	return now - int(_employee_awake_at[String(id)]) >= EMPLOYEE_STAND_SETTLE


## Host: [param feet] has room for the employee: his capsule grown by
## [constant EMPLOYEE_STAND_RADIUS] touches no wall, desk, shelf, prop or
## vehicle (stricter than [method Npc.stand_clear], which lets a RigidBody
## prop through). Loose stock boxes and dropped items do not count: they come
## and go, and the stand is picked once.
func employee_stand_roomy(space: PhysicsDirectSpaceState3D, feet: Vector3) -> bool:
	if space == null:
		return false
	if _employee_probe == null:
		var capsule := CapsuleShape3D.new()
		capsule.radius = EMPLOYEE_STAND_RADIUS
		capsule.height = EMPLOYEE_STAND_TOP - EMPLOYEE_STAND_LIFT
		_employee_probe = PhysicsShapeQueryParameters3D.new()
		_employee_probe.shape = capsule
		_employee_probe.collision_mask = EMPLOYEE_STAND_MASK
	_employee_probe.transform = Transform3D(Basis.IDENTITY,
		feet + Vector3.UP * (EMPLOYEE_STAND_LIFT + (EMPLOYEE_STAND_TOP - EMPLOYEE_STAND_LIFT) * 0.5))
	for hit: Dictionary in space.intersect_shape(_employee_probe, 16):
		var body: Variant = hit.get("collider")
		if body is StoreBox or body is ItemPickup or body is StoreEmployeeNpc:
			continue
		return false
	return true


func _pick_employee_stand(id: StringName) -> Transform3D:
	for spot: StoreSpot in StoreSpot.find(id, StoreSpot.Kind.EMPLOYEE, get_tree()):
		return spot.global_transform
	var anchors: Array[Node3D] = []
	for node: Node in get_tree().get_nodes_in_group(&"store_computer"):
		if not node.has_meta(&"store_till") and StringName(node.get(&"business")) == id and node is Node3D:
			anchors.append(node as Node3D)
	# Tree order can differ (a till built at runtime, a reloaded world): the
	# same computer first every run.
	anchors.sort_custom(func(a: Node3D, b: Node3D) -> bool: return String(a.get_path()) < String(b.get_path()))
	var vendor := Turf.vendor_node(id) as Node3D if Turf != null else null
	if vendor != null:
		anchors.append(vendor)
	var first := Transform3D(Basis.IDENTITY, Vector3.INF)
	# Two passes: full room round him, then [method Npc.stand_clear] only (a
	# cramped office still gets a stand beside its computer).
	for strict: bool in [true, false]:
		for anchor: Node3D in anchors:
			if not anchor.is_inside_tree():
				continue
			var space := anchor.get_world_3d().direct_space_state
			var forward := -anchor.global_basis.z
			forward.y = 0.0
			forward = forward.normalized() if forward.length_squared() > 0.01 else Vector3.FORWARD
			var right := forward.cross(Vector3.UP)
			var base := anchor.global_position
			var floor_at := Npc.floor_under(space, base)
			if floor_at != Vector3.INF and absf(floor_at.y - base.y) < 1.2:
				base.y = floor_at.y
			var face := Basis.looking_at(forward, Vector3.UP)
			if first.origin == Vector3.INF:
				first = Transform3D(face, base + right * 1.2)
			# Beside it first (never in front of a desk or the counter's pay
			# spot), then a ring further out.
			var offsets: Array[Vector3] = [right * 1.2, -right * 1.2, right * 1.7, -right * 1.7,
				-forward * 1.0 + right * 0.8, -forward * 1.0 - right * 0.8, forward * 1.6]
			for radius: float in [1.5, 2.1, 2.7]:
				for step in 12:
					offsets.append((right * cos(TAU * step / 12.0) + forward * sin(TAU * step / 12.0)) * radius)
			for offset: Vector3 in offsets:
				var on := Npc.floor_under(space, base + offset)
				if on == Vector3.INF or absf(on.y - base.y) > 0.5:
					continue
				if not in_shop(id, on) or not Npc.stand_clear(space, on):
					continue
				if strict and not employee_stand_roomy(space, on):
					continue
				# Never shoulder to shoulder with the shopkeeper.
				if vendor != null and Vector2(on.x - vendor.global_position.x, on.z - vendor.global_position.z).length() < 1.0:
					continue
				var mesh := NpcNav.closest_point(on)
				if mesh == Vector3.INF or Vector2(mesh.x - on.x, mesh.z - on.z).length() > 0.45 \
						or absf(mesh.y - on.y) > 0.6:
					continue
				return Transform3D(_open_facing(space, on, forward), on)
	if first.origin != Vector3.INF:
		var near := NpcNav.closest_point(first.origin)
		if near != Vector3.INF and near.distance_to(first.origin) < 3.0:
			first.origin = near
	return first


## The way from [param feet] with the most room in front (chest-high rays,
## 8 directions, [param prefer] first on a tie): he looks into the room, not
## at a wall or a desk.
static func _open_facing(space: PhysicsDirectSpaceState3D, feet: Vector3, prefer: Vector3) -> Basis:
	var chest := feet + Vector3.UP * 1.2
	var best := prefer
	var best_open := -1.0
	for i in 8:
		var dir := prefer.rotated(Vector3.UP, TAU * float(i) / 8.0)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(chest, chest + dir * 6.0, 1 | 16))
		var open := 6.0 if hit.is_empty() else chest.distance_to(hit["position"])
		if open > best_open + 0.25:
			best_open = open
			best = dir
	return Basis.looking_at(best, Vector3.UP)


## Server: [param box] is one [param id]'s employee may pick up: a live box
## of the order nobody holds, in the van's bay or loose near the van spot or
## in the shop, not flying.
func employee_box_free(id: StringName, box: StoreBox) -> bool:
	if box == null or not is_instance_valid(box) or box.is_queued_for_deletion() or not box.is_inside_tree():
		return false
	if box.business != id or not _live_boxes(String(id)).has(box):
		return false
	if box.has_meta(&"carrier_peer") and int(box.get_meta(&"carrier_peer")) != 0:
		return false
	if box.has_meta(&"cargo_hold"):
		var van := _live_van(String(id))
		var cargo := van.get_node_or_null(^"CargoBay") if van != null else null
		return cargo != null and box.get_meta(&"cargo_hold") == cargo
	if not box.freeze and box.linear_velocity.length() > EMPLOYEE_BOX_MOVING:
		return false
	return in_shop(id, box.global_position) \
		or box.global_position.distance_to(_van_spot(id).origin) <= EMPLOYEE_BOX_RANGE


## Server: the next box for [param id]'s employee at [param from], or null
## while the order has not arrived or none is free: the nearest, the van's
## counted at its rear doors and taken from the top of a stack down.
func employee_next_box(id: StringName, from: Vector3) -> StoreBox:
	if not owned(id) or not has_order(id) or not order_arrived(id):
		return null
	var best: StoreBox = null
	var best_score := INF
	var rear := employee_van_point(id)
	for node: Variant in _live_boxes(String(id)):
		var box := node as StoreBox
		if not employee_box_free(id, box):
			continue
		var score: float
		if box.has_meta(&"cargo_hold"):
			score = (from.distance_to(rear) if rear != Vector3.INF else 0.0) - box.global_position.y * 0.05
		else:
			score = from.distance_to(box.global_position)
		if score < best_score:
			best_score = score
			best = box
	return best


## Server: where the employee stands to take [param box]: behind the van for
## one in its bay, else the box itself.
func employee_box_point(id: StringName, box: StoreBox) -> Vector3:
	if box == null or not is_instance_valid(box):
		return Vector3.INF
	if box.has_meta(&"cargo_hold"):
		var rear := employee_van_point(id)
		if rear != Vector3.INF:
			return rear
	return box.global_position


## Server: the floor behind [param id]'s live van's rear doors (on the
## navmesh when it is up), or INF with no van.
func employee_van_point(id: StringName) -> Vector3:
	var van := _live_van(String(id))
	if van == null:
		return Vector3.INF
	var behind := van.global_basis.z
	behind.y = 0.0
	behind = behind.normalized() if behind.length_squared() > 0.01 else Vector3.BACK
	var at := van.global_position + behind * EMPLOYEE_VAN_BEHIND
	if NpcNav.is_ready():
		# Asked every tick he walks to the van or back to it: one query on
		# the city mesh is 0.5 ms and up, so a parked van's spot (snapped to
		# 10 cm) is looked up once per mesh.
		var on := NpcNav.closest_point_cached(at.snappedf(0.1))
		if on != Vector3.INF and on.distance_to(at) < 2.5:
			return on
	return at


## Server: the nearest sale shelf of [param id] to [param from], or null.
func employee_shelf(id: StringName, from: Vector3) -> StoreShelf:
	var best: StoreShelf = null
	var best_d := INF
	for shelf: StoreShelf in StoreShelf.live_in(id, get_tree()):
		var d := from.distance_to(shelf.global_position)
		if d < best_d:
			best_d = d
			best = shelf
	return best


## [param shelf] still counts for [param id] ([method StoreShelf.live_in]'s
## test on the one shelf: asked every tick he carries a box to it).
func employee_shelf_live(id: StringName, shelf: StoreShelf) -> bool:
	return shelf != null and is_instance_valid(shelf) and not shelf.is_queued_for_deletion() \
		and id != &"" and shelf.is_inside_tree() and shelf.is_in_group(&"store_shelf") \
		and not shelf.is_retired() and shelf.business == id and not shelf.has_meta(&"build_ghost")


## Server: where the employee stands to stock [param shelf]: the face nearest
## [param from] that is inside the shop (on the navmesh when it is up).
func employee_shelf_point(id: StringName, shelf: StoreShelf, from: Vector3) -> Vector3:
	var best := shelf.global_position
	var best_d := INF
	var hollow := interior_of(id)
	for spot: Vector3 in shelf.browse_points(0.55):
		var at := spot
		if NpcNav.is_ready():
			var on := NpcNav.closest_point(spot)
			if on != Vector3.INF and on.distance_to(spot) < 1.5:
				at = on
		if hollow != null and not _face_in_shop(shelf, at, hollow):
			continue
		var d := from.distance_to(at)
		if d < best_d:
			best_d = d
			best = at
	return best


## Server: [param npc] takes [param box] into his arms: out of the van's bay,
## frozen with no collision, marked held ([constant StoreEmployeeNpc.CARRIER])
## so no player grabs it and no shelf catches it. False when it is not free.
func employee_take_box(id: StringName, box: StoreBox, npc: Node3D) -> bool:
	if not NetUtil.is_server(self) or not employee_box_free(id, box):
		return false
	box.set_meta(&"carrier_peer", StoreEmployeeNpc.CARRIER)
	var hold: Variant = box.get_meta(&"cargo_hold") if box.has_meta(&"cargo_hold") else null
	if is_instance_valid(hold) and hold is StorageVolume:
		(hold as StorageVolume).release(box)
	box.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	box.freeze = true
	box.collision_layer = 0
	box.collision_mask = 0
	var area := box.get_node_or_null(^"Interact") as Area3D
	if area != null:
		area.collision_layer = 0
	if npc != null:
		box.global_position = npc.global_transform * StoreEmployeeNpc.BOX_HOLD
	PhysicsUtil.flush_pose(box, true, true)
	return true


## Server: [param box] from the employee's arms onto [param shelf]: the same
## as a box thrown onto it ([method server_shelve]: all its units into the
## shop's stock, the +N pop, the box gone, the order's count down).
func employee_shelve(id: StringName, box: StoreBox, shelf: StoreShelf) -> bool:
	if box == null or not is_instance_valid(box) or box.is_queued_for_deletion() \
			or not employee_shelf_live(id, shelf) or box.business != id:
		return false
	if box.has_meta(&"carrier_peer"):
		box.remove_meta(&"carrier_peer")
	server_shelve(box, shelf)
	return box.is_queued_for_deletion()


## Server: [param box] goes back into [param id]'s van bay, or down at
## [param at] when the bay is gone or full.
func employee_put_back(id: StringName, box: StoreBox, at: Vector3) -> void:
	if box == null or not is_instance_valid(box) or box.is_queued_for_deletion():
		return
	employee_drop_box(box, at)
	var van := _live_van(String(id))
	var cargo := van.get_node_or_null(^"CargoBay") as VehicleCargo if van != null else null
	if cargo != null:
		cargo.stow_spawned(box)


## Server: [param box] leaves the employee's arms at [param at] as a normal
## loose box (physics, collision, grabbable). Any shelf or player takes it.
func employee_drop_box(box: StoreBox, at: Vector3) -> void:
	if box == null or not is_instance_valid(box) or box.is_queued_for_deletion():
		return
	if box.has_meta(&"carrier_peer") and int(box.get_meta(&"carrier_peer")) == StoreEmployeeNpc.CARRIER:
		box.remove_meta(&"carrier_peer")
	if box.is_inside_tree():
		box.global_position = at
	box.restore_collision()
	var area := box.get_node_or_null(^"Interact") as Area3D
	if area != null:
		area.collision_layer = 8
	box.freeze = false
	box.sleeping = false
	box.linear_velocity = Vector3.ZERO
	box.set_physics_process(true)
	if box.is_inside_tree():
		PhysicsUtil.flush_pose(box, true, true)
