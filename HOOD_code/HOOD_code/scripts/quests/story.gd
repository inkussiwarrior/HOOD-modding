class_name Story
extends RefCounted

## Server-side checks and world pieces for the story quests in [QuestCatalog].
##
## An objective row with `when` is checked off by [QuestLog] as soon as
## [method check] passes for it (polled while the row is open, so rows still
## run strictly in order through their `show_if`). A row with `keep` holds a
## world piece in place while it is open: today that is the stash goods.
##
## Conditions are `{"kind": ..., args}`; `{"any": [cond, ...]}` passes when one
## of them does, `{"all": [...]}` when every one does.
##   rent_paid                 the first bill is paid
##   job_taken                 somebody is on a phone job
##   in_stash                  somebody stands inside the stash flat
##   has_item   item, count    somebody carries it. `paid: true` counts only
##                             paid units (shelf goods need the till first);
##                             `plus: {id: n}` credits each held `id` as `n`
##                             more (boards already made out of sheets)
##   crew_gun                  a gun (any [method ItemData.is_gun]) sits in
##                             somebody's pockets or hotbar, the dead included
##                             (a wiped First Job crew keeps its gear while it
##                             lies there; [method crew_has_gun])
##   driving_van               somebody sits in a van
##   driving_car               somebody sits in any car that is not on loan
##   at_npc archetype, radius  somebody stands within `radius` m (default
##                             [constant NPC_REACH]) of a live NPC of that
##                             archetype, on its floor ([method near_npc])
##   heist_phase heist, at     "ready" = READY CHECK or later, "active" = running
##   heist_done heist          pulled off at least once
##   job_started heist         this heist / mission is planned or running right
##                             now (READY CHECK or later; a run done before
##                             does not count, unlike `heist_phase`)
##   heists_done count         that many heists / territory missions pulled
##                             off in total ([method Heists.total_completed])
##   turf_all                  the Kastel hold every turf district
##   owns_flat                 the family owns a place besides Kastel HQ (the
##                             crib counts: it is owned from the start)
##   pot_placed / pot_soil / pot_seed / pot_watered    a grow pot in a crew place
##   light_placed / light_powered                      a grow light in a crew place
##                             (crew place = an owned place or Kastel HQ,
##                             [method in_crew_place]; the grow and printer
##                             placing steps below use it too)
##   quest_done flags          every listed [QuestLog] flag is done
##   rank rank                 Kastel rank at least this ([method Gangs.rank_at_least])
##   contact contact           a contact is met ([method Gangs.contact_unlocked])
##   neighbourhood id          a heist neighbourhood is open ([method Heists.neighbourhood_unlocked])
##   owns_business id          the crew bought a shop ([method Turf.shop_bought]);
##                             without `id` any shop but a laundering front
##                             ([method TurfCatalog.is_launder]), with `id` that one
##   shop_unlocked id          that shop's REAL ESTATE rank gate is open ([TurfCatalog]
##                             row `unlock`, sticky in [Unlocks]; no gate = open)
##   zakaria_done              Zakaria's bench has no printer job left ([ZakariaRack])
##   bench_placed              a crafting bench stands in a crew place
##   rack_placed               a money printer rack stands in a crew place
##   zakaria_kit_taken         nothing of Zakaria's rack kit ([method zakaria_kit_ids])
##                             lies on the HQ [PrinterTable] (a full bag set it down there)
##   printers_mounted count    that many printers sit on racks in crew places
##   printers_running count    that many printers have power on racks in the
##                             crew's places ([method crew_racks])
##   rack_powered              a rack in a crew place has voltage
##   splitter_placed           a circuit splitter stands in a crew place
##   bank_at_least amount      the family bank holds at least that much
##   van_at_pump               a First Job van ([method story_vans]) stands in a
##                             gas station pump bay (`gas_pump` group)
##   van_fuelled               a First Job van took gas while in a pump bay
##                             (the pump, or a can poured there), or sits in
##                             one with a full tank already ([method van_fuelled])
##   packaging jars, packed    a placed packaging station holding at least
##                             `jars` jars (loaded empties plus finished ones)
##                             and `packed` finished ones (both default 0)
##   weed_deal                 a [WeedDeals] meet is scheduled
##   weed_sold count           the household sold that many jars (default 1)
##
## The shop line reads the saved [Stores] rows of every shop the crew bought
## (any one of them passing is enough), so a crew that already runs a shop
## gets the matching steps without doing them again:
##   in_own_shop id            somebody stands inside a shop the crew owns (no
##                             laundering front); with `id` inside that one
##   shop_shelves count        a shop has that many sale shelves
##   shop_ordered boxes        a shop's setup ordered that many Stock.gom boxes
##                             (or is set up; a shop bought before setups
##                             existed counts any order on its way)
##   shop_van                  no Stock.gom van is still on its way
##   shop_restocked            no shop has a delivery left to shelve
##   shop_stat stat, amount    a shop's row `stat` (revenue, collected, sold)
##                             reached `amount`
##   shop_perk                 a shop has an Upgrades.exe level
## [method progress] gives the tracker's `have/need` for the counted ones.
##
## Waypoint tokens resolved here: `stash_door`, `stash_goods`, `own_flat`
## (the crib, else the first other owned place), `garage_drawer`,
## `story_van` (the parked van nearest Kastel HQ nobody is using),
## `wire_shelf` / `bench_shelf` / `parts_shelf`
## (that item's block on the hardware store shelves, [constant SHELF_ITEMS]),
## `printer_table` (a printer waiting on the HQ [PrinterTable]; nothing once
## they're taken), `zakaria_kit` (the rack kit a full bag left on that table,
## rack first; nothing once it's picked up), `flat_rack` (a printer rack in a crew place, else the
## flat), `flat_bench` (a crafting bench in a crew place, else the flat),
## `grow_flat` / `grow_hq` (the flat, or the grow pot when the grow stands in
## Kastel HQ only: one of the two pins shows), `rack_flat` / `rack_hq` (the
## same for the printer racks),
## `gas_bays` (every gas station pump bay, nearest first; [method gas_bays]),
## `gas_cashier` (the gas station cashier nearest the First Job van),
## `own_shop` (the [method story_shop]'s shopkeeper), `shop_computer` (its
## till or back-office computer), `shop_van` (the Stock.gom van at the shop
## with a delivery on, else where it parks), `shop_shelf` (a sale shelf there).

## Socket inside the flat the Harbour Boys stash Kastel goods in. Move the
## marker in the world scene to use another flat.
const STASH_SOCKET := QuestSocket.STASH_FLAT
## Metres around an owned property's rooms that still count as inside it.
const OWNED_MARGIN := 0.6
## The crib Tino got the crew: a `garage_compact_mini` lock-up in Quay Works,
## under the live world. Only its own Drawer gets the opening's lockpicks.
## Found through the `players_garage` listing ([method players_garage]): this
## path on the default map, else any `PlayersGarage` under a `Buildings`
## folder whose doors carry the crib's property id (another world).
const PLAYERS_GARAGE := ^"Neighborhood/QuayWorks/Buildings/PlayersGarage"
## The opening spawn ([method opening_spawn]) holds until this flag is done.
const OPENING_FLAG := &"open_call"
## The arms dealer behind the black market's counter (the
## `market_dealer` pin, the First Job's gear run). Found by archetype, so any
## map with the black market venue has him.
const MARKET_DEALER := &"blackmarket_vendor"
## `at_npc` default reach (metres): inside the dealer's shop room.
const NPC_REACH := 12.0
## Condition kinds added by mods (`hood.quests.add_condition`): kind (String)
## -> {check: func(cond, tree) -> bool, progress: func(cond, tree) -> Vector2i
## (optional)}. Asked before the game's own kinds.
static var custom_conditions: Dictionary = {}
## `at_npc` ignores players more than this far above or below the NPC.
const NPC_FLOOR := 2.5
## Item the `wire_shelf` pin looks for on the hardware store's shelves.
const WIRE_ITEM := &"circuit_wire"
## Zakaria's rack talk: its `grant` is the kit [method zakaria_kit_ids] lists.
const ZAKARIA_KIT_TALK := &"zakaria_rack"
## The `story_van` pin skips vans further than this from Kastel HQ (metres).
const VAN_PIN_RANGE := 260.0
## Shelf pin token -> the item it points at in the hardware store.
const SHELF_ITEMS := {
	&"wire_shelf": WIRE_ITEM,
	&"bench_shelf": &"crafting_table_kit",
	&"parts_shelf": &"electrical_component",
}
## The bench a `bench_placed` row wants: the kit the hardware store sells.
const BENCH_KIT := &"crafting_table_kit"

## The wire shelf block last found (smoke and captures read it).
static var _wire_socket: Node3D
## The van the `story_van` pin sits on while it is still free; Variant so a
## freed one doesn't trip type checks.
static var _pinned_van: Variant = null
## Item id -> its cached [ShelfSocket].
static var _shelf_sockets: Dictionary = {}
## A tank at least this full counts as filled up ([method van_fuelled]).
const FULL_TANK := 0.98
## Gas the van must gain in a pump bay to count as filled there (tank share).
const FUEL_GAIN := 0.02
## Gas station cashier archetype (the `fill_tank` talk option).
const GAS_CASHIER := &"gas_vendor"
## Server: van instance id -> the lowest tank seen while it stood in a pump bay.
static var _pump_fuel: Dictionary = {}
## A van this close to a shop's VAN [StoreSpot] is its Stock.gom van (metres).
const SHOP_VAN_REACH := 8.0


static func check(cond: Dictionary, tree: SceneTree) -> bool:
	if cond.is_empty() or tree == null:
		return false
	if not custom_conditions.is_empty() and custom_conditions.has(String(cond.get("kind", ""))):
		var custom: Dictionary = custom_conditions[String(cond.get("kind", ""))]
		return bool((custom["check"] as Callable).call(cond, tree))
	if cond.has("any"):
		for sub: Variant in cond["any"]:
			if sub is Dictionary and check(sub, tree):
				return true
		return false
	if cond.has("all"):
		for sub: Variant in cond["all"]:
			if not (sub is Dictionary and check(sub, tree)):
				return false
		return true
	match StringName(cond.get("kind", &"")):
		&"rent_paid":
			return GameState.bill_index >= 1 or GameState.is_debt_cleared()
		&"job_taken":
			return Jobs != null and Jobs.any_active()
		&"in_stash":
			return _anyone_in_stash(tree)
		&"has_item":
			return carried(StringName(cond.get("item", &"")), tree, cond.get("plus", {}),
				bool(cond.get("paid", false))) >= int(cond.get("count", 1))
		&"crew_gun":
			return crew_has_gun(tree)
		&"driving_van":
			return driven_van(tree) != null
		&"driving_car":
			return driven_car(tree) != null
		&"at_npc":
			return near_npc(StringName(cond.get("archetype", &"")), tree,
				float(cond.get("radius", NPC_REACH)))
		&"heist_phase":
			return _heist_phase(StringName(cond.get("heist", &"")), String(cond.get("at", "ready")))
		&"heist_done":
			return Heists != null and Heists.times_completed(StringName(cond.get("heist", &""))) > 0
		&"job_started":
			return Heists != null and not Heists.is_idle() \
					and Heists.active_heist() == StringName(cond.get("heist", &""))
		&"crew_gear":
			return crew_kitted(StringName(cond.get("heist", &"")), StringName(cond.get("item", &"")))
		&"heists_done":
			return Heists != null and Heists.total_completed() >= int(cond.get("count", 1))
		&"turf_all":
			var districts := TurfCatalog.districts().size()
			return Turf != null and districts > 0 and Turf.held_districts() >= districts
		&"owns_flat":
			return not owned_places().is_empty()
		&"pot_placed":
			return _pot(tree, func(_p: Node) -> bool: return true)
		&"pot_soil":
			return _pot(tree, func(p: Node) -> bool: return bool(p.get(&"has_soil")))
		&"pot_seed":
			return _pot(tree, func(p: Node) -> bool: return bool(p.get(&"has_seed")))
		&"pot_watered":
			return _pot(tree, func(p: Node) -> bool:
				return float(p.get(&"water")) > 0.0 or int(p.get(&"stage")) > 0)
		&"light_placed":
			return _light(tree, false)
		&"light_powered":
			return _light(tree, true)
		&"quest_done":
			return QuestLog != null and QuestLog.meets(cond.get("flags", []))
		&"rank":
			return Gangs != null and Gangs.rank_at_least(StringName(cond.get("rank", &"")))
		&"contact":
			return Gangs != null and Gangs.contact_unlocked(StringName(cond.get("contact", &"")))
		&"neighbourhood":
			return Heists != null and Heists.neighbourhood_unlocked(StringName(cond.get("id", &"")))
		&"owns_business":
			return _owns_business(StringName(cond.get("id", &"")))
		&"zakaria_done":
			return zakaria_done(tree)
		&"zakaria_kit_taken":
			return zakaria_kit_left(tree).is_empty()
		&"shop_unlocked":
			return Unlocks == null or Unlocks.is_unlocked(TurfCatalog.unlock_of(StringName(cond.get("id", &""))))
		&"bench_placed":
			return owned_bench(tree) != null
		&"rack_placed":
			return not owned_racks(tree).is_empty()
		&"printers_mounted":
			var mounted := 0
			for rack: MoneyPrinterRack in owned_racks(tree):
				mounted += rack.mounted_count()
			return mounted >= int(cond.get("count", 1))
		&"printers_running":
			var running := 0
			for rack: MoneyPrinterRack in crew_racks(tree):
				running += rack.running_count()
			return running >= int(cond.get("count", 1))
		&"rack_powered":
			for rack: MoneyPrinterRack in owned_racks(tree):
				if rack.is_circuit_live():
					return true
			return false
		&"splitter_placed":
			return _owned_circuit(tree, &"splitter")
		&"bank_at_least":
			return GameState != null and GameState.bank_balance() >= int(cond.get("amount", 0))
		&"van_at_pump":
			return story_vans(tree).any(func(van: Vehicle) -> bool: return van.is_at_pump())
		&"van_fuelled":
			return van_fuelled(tree)
		&"packaging":
			return _packaging(tree, int(cond.get("jars", 0)), int(cond.get("packed", 0)))
		&"weed_deal":
			return WeedDeals != null and WeedDeals.has_deal()
		&"weed_sold":
			return WeedDeals != null and WeedDeals.sold_count() >= int(cond.get("count", 1))
		&"in_own_shop":
			return _in_own_shop(tree, StringName(cond.get("id", &"")))
		&"shop_shelves":
			return _best_shelves(tree) >= int(cond.get("count", 1))
		&"shop_ordered":
			return _best_ordered(int(cond.get("boxes", 1))) >= int(cond.get("boxes", 1))
		&"shop_van":
			return Stores != null and not Stores.owned_ids().any(func(id: StringName) -> bool:
				return Stores.has_order(id) and not Stores.order_arrived(id))
		&"shop_restocked":
			return Stores != null and not Stores.owned_ids().any(Stores.has_order)
		&"shop_stat":
			return _best_stat(String(cond.get("stat", ""))) >= int(cond.get("amount", 1))
		&"shop_perk":
			if Stores == null:
				return false
			for id: StringName in Stores.owned_ids():
				for perk: Dictionary in StoreCatalog.PERKS:
					if Stores.perk_level(id, StringName(perk["id"])) > 0:
						return true
			return false
	return false


## Tracker `have/need` for a counted shop condition ([method check]), or
## `Vector2i(-1, -1)`. `any` / `all` use their first counted part. Any peer:
## the store rows and the shelves replicate. Item counts stay with [QuestLog].
static func progress(cond: Dictionary, tree: SceneTree) -> Vector2i:
	var none := Vector2i(-1, -1)
	if not custom_conditions.is_empty() and custom_conditions.has(String(cond.get("kind", ""))):
		var custom: Dictionary = custom_conditions[String(cond.get("kind", ""))]
		var counted: Variant = custom.get("progress")
		if counted is Callable and (counted as Callable).is_valid():
			var got: Variant = (counted as Callable).call(cond, tree)
			return got if got is Vector2i else none
		return Vector2i(1 if check(cond, tree) else 0, 1)
	if cond.has("any") or cond.has("all"):
		for sub: Variant in cond.get("any", cond.get("all", [])):
			if sub is Dictionary:
				var part := progress(sub, tree)
				if part.y > 0:
					return part
		return none
	if StringName(cond.get("kind", &"")) == &"rank":
		# Kastel respect toward that rank ("Reach Enforcer rank  400/500").
		var need := FamilyRanks.respect_required(StringName(cond.get("rank", &"")))
		if Gangs == null or need <= 0:
			return none
		return Vector2i(clampi(Gangs.family_respect(), 0, need), need)
	if Stores == null:
		return none
	match StringName(cond.get("kind", &"")):
		&"shop_shelves":
			var need := int(cond.get("count", 1))
			return Vector2i(mini(_best_shelves(tree), need), need) if need > 1 else none
		&"shop_ordered":
			var need := int(cond.get("boxes", 1))
			return Vector2i(mini(_best_ordered(need), need), need) if need > 1 else none
		&"shop_stat":
			var need := int(cond.get("amount", 1))
			return Vector2i(mini(_best_stat(String(cond.get("stat", ""))), need), need) if need > 1 else none
		&"shop_restocked":
			var id := order_shop()
			var boxes := (Stores.order(id).get("boxes", []) as Array).size()
			return Vector2i(boxes - Stores.boxes_left(id), boxes) if boxes > 0 else none
		&"crew_gear":
			# The crew's count of that gear row, every bag together. With no
			# `item`, the first counted row still short (the rounds while the
			# gun is in hand), else the first counted row.
			if Heists == null:
				return none
			var item := StringName(cond.get("item", &""))
			var shown := none
			for row: Dictionary in Heists.gear_rows(StringName(cond.get("heist", &""))):
				if item != &"" and StringName(row["id"]) != item:
					continue
				var need := int(row["need"])
				if need <= 1:
					continue
				var part := Vector2i(mini(int(row["have"]), need), need)
				if part.x < need:
					return part
				if shown == none:
					shown = part
			return shown
	return none


# --------------------------------------------------------------------------
# Owned shops (the shop line)
# --------------------------------------------------------------------------

## The shop the story points at: the one still being set up, else the first
## the crew owns. Empty when there is none.
static func story_shop() -> StringName:
	if Stores == null:
		return &""
	var first := &""
	for id: StringName in Stores.owned_ids():
		# The laundromat sells nothing: the shop line never points at it.
		if TurfCatalog.is_launder(id):
			continue
		if first == &"":
			first = id
		var setup := Stores.setup_state(id)
		if not setup.is_empty() and not bool(setup.get("done", false)):
			return id
	return first


## The shop with a delivery on (its van and boxes), else [method story_shop].
static func order_shop() -> StringName:
	if Stores == null:
		return &""
	for id: StringName in Stores.owned_ids():
		if Stores.has_order(id):
			return id
	return story_shop()


## True while the story walks the steps of a new shop's setup side quest, so
## [Stores] keeps its own tracker card and pin out of the way.
static func guides_shop_setup() -> bool:
	if QuestLog == null:
		return false
	for id: StringName in [&"shop_buy", &"shop_visit", &"shop_shelves", &"shop_order"]:
		if QuestLog.objective_open(id):
			return true
	return false


## [param only] narrows it to that shop; one with no shopkeeper on this map
## passes (nothing to walk into, so the step never sticks).
static func _in_own_shop(tree: SceneTree, only: StringName = &"") -> bool:
	if Stores == null:
		return false
	if only != &"":
		if not Stores.owned(only):
			return false
		if Stores.shop_vendor(only) == null:
			return true
		return players(tree).any(func(player: Player) -> bool:
			return Stores.in_shop(only, player.global_position))
	for id: StringName in Stores.owned_ids():
		# The laundromat sells nothing: the shop line never walks into it.
		if TurfCatalog.is_launder(id):
			continue
		# No shopkeeper in this world: in_shop would say yes to anywhere.
		if Stores.shop_vendor(id) == null:
			continue
		for player: Player in players(tree):
			if Stores.in_shop(id, player.global_position):
				return true
	return false


static func _best_shelves(tree: SceneTree) -> int:
	var best := 0
	if Stores == null or tree == null:
		return best
	for id: StringName in Stores.owned_ids():
		best = maxi(best, StoreShelf.live_in(id, tree).size())
	return best


## Boxes the best shop's setup ordered: a finished setup, or a shop with no
## setup record (bought before setups) and an order on its way, counts as
## [param boxes].
static func _best_ordered(boxes: int) -> int:
	var best := 0
	if Stores == null:
		return best
	for id: StringName in Stores.owned_ids():
		var setup: Dictionary = Stores.store_row(id).get("setup", {})
		if bool(setup.get("done", false)) or (setup.is_empty() and Stores.has_order(id)):
			best = maxi(best, boxes)
		else:
			best = maxi(best, int(setup.get("ordered", 0)))
	return best


static func _best_stat(stat: String) -> int:
	var best := 0
	if Stores == null or stat.is_empty():
		return best
	for id: StringName in Stores.owned_ids():
		best = maxi(best, int(Stores.store_row(id).get(stat, 0)))
	return best


## The pin on [method story_shop]'s till or back-office computer.
static func shop_computer_pin(tree: SceneTree) -> Vector3:
	var id := story_shop()
	if id == &"" or tree == null:
		return Vector3.ZERO
	for node: Node in tree.get_nodes_in_group(&"store_computer"):
		var body := node as Node3D
		if body != null and is_instance_valid(body) and StringName(body.get(&"business")) == id:
			return WorldWaypointLayer.anchor_of(body)
	return Vector3.ZERO


## The Stock.gom van of [method order_shop] once it is parked (any van
## standing on its VAN [StoreSpot]), else the spot it parks on.
static func shop_van_pin(tree: SceneTree) -> Vector3:
	var id := order_shop()
	# The van left once its bay was empty: no pin where it stood.
	if id == &"" or tree == null or Stores.van_emptied(id):
		return Vector3.ZERO
	# Same spot [Stores] parks it on: the VAN marker, else 9 m off the shopkeeper.
	var spots := StoreSpot.find(id, StoreSpot.Kind.VAN, tree)
	var at := spots[0].global_position if not spots.is_empty() \
		else Turf.shop_position(id) + Vector3(0.0, 0.0, -9.0)
	if Stores.order_arrived(id):
		for node: Node in tree.get_nodes_in_group(Vehicle.GROUP):
			var van := node as Vehicle
			if van != null and is_instance_valid(van) and van.is_van() \
					and van.global_position.distance_to(at) < SHOP_VAN_REACH:
				return WorldWaypointLayer.anchor_of(van)
	return WorldWaypointLayer.anchor_spot(at)


## A sale shelf in [method order_shop] (where the boxes go).
static func shop_shelf_pin(tree: SceneTree) -> Vector3:
	var shelves := StoreShelf.live_in(order_shop(), tree)
	return WorldWaypointLayer.anchor_of(shelves[0]) if not shelves.is_empty() else Vector3.ZERO


## [param only] &"": any shop but a laundering front (the shop line wants one
## that sells); else that business.
static func _owns_business(only: StringName = &"") -> bool:
	if Turf == null:
		return false
	if only != &"":
		return Turf.shop_bought(only)
	for row: Dictionary in TurfCatalog.businesses():
		var id := StringName(row.get("id", &""))
		if Turf.shop_bought(id) and not TurfCatalog.is_launder(id):
			return true
	return false


# --------------------------------------------------------------------------
# Players
# --------------------------------------------------------------------------

static func players(tree: SceneTree) -> Array[Player]:
	var out: Array[Player] = []
	if tree == null:
		return out
	for node: Node in tree.get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and is_instance_valid(player) and not player.is_dead():
			out.append(player)
	return out


## The crew carries a job's minimum gear for START, every player's bag
## counted together ([method Heists.gear_rows]); [param item] narrows it to
## that one row (Stock up on lockpicks).
static func crew_kitted(heist: StringName, item: StringName = &"") -> bool:
	if Heists == null:
		return false
	var short: Dictionary = Heists.missing_gear(heist)
	return not short.has(item) if item != &"" else short.is_empty()


## A gun in any player's pockets or hotbar, living or dead: the First Job's
## gun steps count a gun the crew already holds, and its wipe (everyone down,
## gear kept) only sends the crew back to the arms dealer without one.
static func crew_has_gun(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for node: Node in tree.get_nodes_in_group(&"player"):
		var player := node as Player
		if player == null or not is_instance_valid(player) or player.inventory == null:
			continue
		var bag := player.inventory
		for i in bag.slots.size():
			var item := ItemDB.get_item(bag.slot_id(i))
			if item != null and item.is_gun():
				return true
	return false


## Most of [param item] any one living player carries. [param plus] credits
## other items (`{id: units each}`); [param paid] skips unpaid shop goods.
static func carried(item: StringName, tree: SceneTree, plus: Dictionary = {},
		paid: bool = false) -> int:
	var best := 0
	if item == &"":
		return best
	for player: Player in players(tree):
		best = maxi(best, held(player.inventory, item, plus, paid))
	return best


## [param item] in one bag, plus [param plus] (`{id: units each}`).
static func held(bag: Inventory, item: StringName, plus: Dictionary = {}, paid: bool = false) -> int:
	if bag == null or item == &"":
		return 0
	var n := bag.paid_count(item) if paid else bag.count_of(item)
	for id: Variant in plus:
		var other := StringName(id)
		n += (bag.paid_count(other) if paid else bag.count_of(other)) * int(plus[id])
	return n


## A van somebody sits in that is not on loan: the phone-job van is tagged
## `quest_no_save` and does not count.
static func driven_van(tree: SceneTree) -> Vehicle:
	for player: Player in players(tree):
		var car := player.occupied_vehicle() as Vehicle
		if car != null and car.is_van() and not car.has_meta(&"quest_no_save"):
			return car
	return null


## A car somebody sits in that is not on loan (job vans are out).
static func driven_car(tree: SceneTree) -> Vehicle:
	for player: Player in players(tree):
		var car := player.occupied_vehicle() as Vehicle
		if car != null and not car.has_meta(&"quest_no_save"):
			return car
	return null


## Somebody stands within [param radius] m of a live NPC of [param archetype]
## (level with it: [constant NPC_FLOOR]), e.g. in the black market's shop.
static func near_npc(archetype: StringName, tree: SceneTree, radius: float = NPC_REACH) -> bool:
	if tree == null or archetype == &"":
		return false
	for node: Node in tree.get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc == null or npc.archetype != archetype or npc.is_dead():
			continue
		for player: Player in players(tree):
			var gap := player.global_position - npc.global_position
			if absf(gap.y) <= NPC_FLOOR and Vector2(gap.x, gap.z).length() <= radius:
				return true
	return false


## The van a player is sitting in becomes the First Job van: the gas steps
## watch it and a forgiving wipe moves it home ([method Heists._first_van]).
## The heist itself takes the bags from any car ([method Heists.bag_in_dropoff]).
static func tag_driven_van(tree: SceneTree) -> void:
	var van := driven_van(tree)
	if van == null:
		return
	van.tutorial_van = true
	if not van.is_in_group(&"first_job_van"):
		van.add_to_group(&"first_job_van")


## The First Job vans the gas steps watch: the tagged van ([method
## tag_driven_van]), or, when none is tagged (a reload drops the tag), every
## unlocked crew van that is not on loan. Wrecks are out.
static func story_vans(tree: SceneTree) -> Array[Vehicle]:
	var out: Array[Vehicle] = []
	if tree == null:
		return out
	for node: Node in tree.get_nodes_in_group(&"first_job_van"):
		var van := node as Vehicle
		if van != null and is_instance_valid(van) and van.is_inside_tree() and not van.is_wrecked():
			out.append(van)
	if not out.is_empty():
		return out
	for node: Node in tree.get_nodes_in_group(Vehicle.GROUP):
		var van := node as Vehicle
		if van == null or not is_instance_valid(van) or not van.is_inside_tree() or not van.is_van():
			continue
		if van.is_unlocked() and not van.has_meta(&"quest_no_save") and not van.is_wrecked():
			out.append(van)
	return out


## Server, polled while the gas step is open: a First Job van in a pump bay
## that gained gas there (the cashier's pump, or a gas can poured on the
## forecourt) or already has a full tank (a van that came full still checks
## off with a pump visit). Leaving the bay forgets what it had.
static func van_fuelled(tree: SceneTree) -> bool:
	var done := false
	var seen: Dictionary = {}
	for van: Vehicle in story_vans(tree):
		if not van.is_at_pump():
			continue
		var id := van.get_instance_id()
		seen[id] = true
		var lowest := minf(float(_pump_fuel.get(id, van.net_fuel)), van.net_fuel)
		_pump_fuel[id] = lowest
		if van.net_fuel >= FULL_TANK or van.net_fuel >= lowest + FUEL_GAIN:
			done = true
	for id: Variant in _pump_fuel.keys():
		if not seen.has(id):
			_pump_fuel.erase(id)
	return done


## Every gas station pump bay (the `gas_pump` box's middle, over the
## forecourt floor), nearest the local player first.
static func gas_bays(tree: SceneTree) -> Array[Vector3]:
	var rows: Array[Vector3] = []
	if tree == null:
		return rows
	for node: Node in tree.get_nodes_in_group(&"gas_pump"):
		var bay := node as Area3D
		if bay == null or not is_instance_valid(bay) or not bay.is_inside_tree():
			continue
		var shape := bay.get_node_or_null(^"CollisionShape3D") as Node3D
		var mid := shape.global_position if shape != null else bay.global_position
		rows.append(WorldWaypointLayer.anchor_spot(Vector3(mid.x, bay.global_position.y, mid.z)))
	var from := _viewer_position(tree)
	rows.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_squared_to(from) < b.distance_squared_to(from))
	return rows


## The gas station cashier nearest the First Job van (else the local player).
static func gas_cashier(tree: SceneTree) -> Vector3:
	if tree == null:
		return Vector3.ZERO
	var from := _viewer_position(tree)
	for van: Vehicle in story_vans(tree):
		from = van.global_position
		if van.is_at_pump():
			break
	var best := Vector3.ZERO
	var best_d := INF
	for node: Node in tree.get_nodes_in_group(Npc.GROUP):
		var npc := node as Npc
		if npc == null or not is_instance_valid(npc) or npc.archetype != GAS_CASHIER:
			continue
		var d := npc.global_position.distance_squared_to(from)
		if d < best_d:
			best_d = d
			best = npc.global_position
	return WorldWaypointLayer.anchor_person(best)


## The local player's spot (the host's first player on a dedicated server).
static func _viewer_position(tree: SceneTree) -> Vector3:
	if UIManager != null and UIManager.local_player is Player:
		return (UIManager.local_player as Player).global_position
	var living := players(tree)
	return living[0].global_position if not living.is_empty() else Vector3.ZERO


static func _heist_phase(heist: StringName, at: String) -> bool:
	if Heists == null:
		return false
	if heist != &"" and Heists.times_completed(heist) > 0:
		return true
	if heist != &"" and Heists.active_heist() != heist:
		return false
	if at == "active":
		return Heists.is_running()
	return not Heists.is_idle()


# --------------------------------------------------------------------------
# Opening: the garage, its drawer and the car outside
# --------------------------------------------------------------------------

## Where spawn slot [param slot] wakes up while the story opening is on
## (Tino's call not picked up yet): `{pos, yaw}` from the `garage_spawn`
## sockets, or {} to use the normal spawn. Server, at first spawn and wipe.
static func opening_spawn(slot: int, tree: SceneTree) -> Dictionary:
	if QuestLog == null or QuestLog.is_done(OPENING_FLAG):
		return {}
	var sockets := QuestSocket.all_of(QuestSocket.GARAGE_SPAWN, tree)
	if sockets.is_empty():
		return {}
	var socket := sockets[maxi(slot, 0) % sockets.size()]
	return {"pos": socket.global_position, "yaw": socket.global_rotation.y}


static func players_garage(_tree: SceneTree = null) -> BuildingInterior:
	if WorldRuntime.current == null:
		return null
	if RealEstate != null:
		var crib := RealEstate.property_building(HeistCatalog.PLAYERS_GARAGE)
		if crib != null:
			return crib
	return WorldRuntime.current.get_node_or_null(PLAYERS_GARAGE) as BuildingInterior


## The crib's drawer (Tino's lockpicks, the `garage_drawer` pin): its own
## `Drawer`, or once build mode took that down (a retired scene prop, hidden:
## [method WorldRuntime.despawn_placed]) a [Drawer] placed back in the
## PlayersGarage. Null while none stands there.
static func garage_drawer(tree: SceneTree = null) -> StorageContainer:
	var garage := players_garage(tree)
	if garage == null:
		return null
	var own := garage.get_node_or_null(^"Drawer") as StorageContainer
	if own != null and not bool(own.get_meta(&"scene_prop_removed", false)):
		return own
	var t := tree if tree != null else garage.get_tree()
	if t == null:
		return null
	for node: Node in t.get_nodes_in_group(PlacedProp.GROUP):
		if node is Drawer and not node.is_queued_for_deletion() \
				and BuildingInterior.around((node as Node3D).global_position + Vector3.UP * 0.3, t) == garage:
			return node as StorageContainer
	return null


## Build mode stays shut in the crib until Tino's opening call is picked up
## (Hot Fixes 0.14.23): the drawer there is where his lockpicks turn up.
## [param at] is where the player (or the piece) stands.
static func crib_build_locked(at: Vector3, tree: SceneTree) -> bool:
	if QuestLog == null or QuestLog.is_done(OPENING_FLAG) or tree == null:
		return false
	var garage := players_garage(tree)
	return garage != null and BuildingInterior.around(at, tree) == garage


const CRIB_BUILD_LOCK_TEXT := "Answer Tino's call before you build."


## Server, from the `storage_searched` event: the PlayersGarage drawer was
## just opened at [param at] while a `stock` row is open. Its open tray gets
## `count` single [param stock] `item` pickups, unless some already lie in
## the garage (a reopen, or they were taken out and dropped).
static func stock_drawer(stock: Dictionary, at: Vector3, tree: SceneTree) -> bool:
	var drawer := garage_drawer(tree)
	var item := StringName(stock.get("item", &""))
	if drawer == null or item == &"" or not at.is_equal_approx(drawer.global_position):
		return false
	if _pickups_in_garage(item, tree, drawer) > 0:
		return false
	# The drawer's own first-open house loot can roll the same item (it rolls
	# before this event): top the drawer up to `count` rather than reading
	# that as "already in the garage".
	var need := maxi(int(stock.get("count", 1)), 1)
	for volume: StorageVolume in drawer.storage_volumes():
		need -= volume.count_item(item)
	if need <= 0:
		return false
	# The open tray with room; a full one still takes them (loose on top).
	var tray: StorageVolume = null
	for volume: StorageVolume in drawer.storage_volumes():
		if volume.is_open() and (tray == null or (volume.has_space() and not tray.has_space())):
			tray = volume
	if tray == null:
		return false
	var rows: Array = []
	for i in need:
		rows.append({"id": item, "count": 1})
	tray.restore_from_save(rows)
	return true


## [param item] pickups lying in the PlayersGarage, leaving out any held in
## [param skip]'s volumes.
static func _pickups_in_garage(item: StringName, tree: SceneTree, skip: StorageContainer = null) -> int:
	var garage := players_garage(tree)
	if garage == null or tree == null:
		return 0
	var held: Array[StorageVolume] = skip.storage_volumes() if skip != null else ([] as Array[StorageVolume])
	var n := 0
	for node: Node in tree.get_nodes_in_group(ItemPickup.GROUP):
		var pickup := node as ItemPickup
		if pickup == null or pickup.item_id != item or pickup.is_queued_for_deletion():
			continue
		if held.any(func(volume: StorageVolume) -> bool: return volume.holds(pickup)):
			continue
		if BuildingInterior.around(pickup.global_position, tree) == garage:
			n += 1
	return n


## The First Job's "Steal a van" pin: a parked van nobody sits in, nearest
## Kastel HQ (within [constant VAN_PIN_RANGE]). Job vans are on loan and
## don't count. Sticks to one van while it stays free.
static func story_van(tree: SceneTree) -> Vehicle:
	if tree == null:
		return null
	if is_instance_valid(_pinned_van) and _free_van(_pinned_van as Vehicle):
		return _pinned_van as Vehicle
	_pinned_van = null
	var hq := QuestSocket.position_of(QuestSocket.KASTEL_DROPOFF, tree)
	var best_d := VAN_PIN_RANGE * VAN_PIN_RANGE
	for node: Node in tree.get_nodes_in_group(Vehicle.GROUP):
		var van := node as Vehicle
		if not _free_van(van):
			continue
		var d := van.global_position.distance_squared_to(hq)
		if d < best_d:
			best_d = d
			_pinned_van = van
	return _pinned_van as Vehicle if _pinned_van != null else null


static func _free_van(van: Vehicle) -> bool:
	return van != null and is_instance_valid(van) and van.is_inside_tree() and van.is_van() \
		and not van.has_meta(&"quest_no_save") and not van.is_occupied()


## The hardware store's shelf block of [constant WIRE_ITEM] ([method shelf_of]).
static func wire_shelf(tree: SceneTree) -> Vector3:
	var at := shelf_of(WIRE_ITEM, tree)
	_wire_socket = _shelf_sockets.get(WIRE_ITEM) as Node3D
	return at


## The hardware store's shelf block of [param item] nearest its vendor, so a
## "Buy X" row points at the goods: the pin sits on the block's units. Cached
## while that block still sells it.
static func shelf_of(item: StringName, tree: SceneTree) -> Vector3:
	var cached: Variant = _shelf_sockets.get(item)
	if is_instance_valid(cached) and (cached as ShelfSocket).stock_item() == item:
		return WorldWaypointLayer.anchor_of(cached as Node3D)
	_shelf_sockets.erase(item)
	if tree == null or item == &"":
		return Vector3.ZERO
	var near := QuestLog.waypoint_position(&"hardware_vendor", tree) if QuestLog != null else Vector3.ZERO
	var best_d := INF
	var best: ShelfSocket = null
	for node: Node in tree.get_nodes_in_group(&"store_shelf"):
		var shelf := node as StoreShelf
		if shelf == null or not shelf.sold_items().has(item):
			continue
		var holder := shelf.get_node_or_null(StoreShelf.SOCKETS)
		if holder == null:
			continue
		for child: Node in holder.get_children():
			var socket := child as ShelfSocket
			if socket == null or socket.shelf != shelf or socket.stock_item() != item:
				continue
			var d := socket.global_position.distance_squared_to(near)
			if d < best_d:
				best_d = d
				best = socket
	if best == null:
		return Vector3.ZERO
	_shelf_sockets[item] = best
	return WorldWaypointLayer.anchor_of(best)


# --------------------------------------------------------------------------
# Stash flat
# --------------------------------------------------------------------------

static func stash_spot(tree: SceneTree) -> Vector3:
	return QuestSocket.position_of(STASH_SOCKET, tree)


## The building and flat index around the stash socket, or {}.
static func stash_flat(tree: SceneTree) -> Dictionary:
	var at := stash_spot(tree)
	if at == Vector3.ZERO:
		return {}
	var building := BuildingInterior.around(at + Vector3.UP * 0.5, tree)
	if building == null:
		return {}
	var apt := building.apartment_at(at + Vector3.UP * 0.5)
	if apt < 0:
		return {}
	return {"building": building, "apt": apt}


static func stash_door(tree: SceneTree) -> Vector3:
	var flat := stash_flat(tree)
	if flat.is_empty():
		return stash_spot(tree)
	var doors := (flat["building"] as BuildingInterior).apartment_doors(int(flat["apt"]))
	return doors[0].global_position if not doors.is_empty() else stash_spot(tree)


## The "breach the door" pin: the middle of the flat's door panel. A
## generated door's origin is its room cell's centre, metres off the door.
static func stash_door_pin(tree: SceneTree) -> Vector3:
	var flat := stash_flat(tree)
	if not flat.is_empty():
		var doors := (flat["building"] as BuildingInterior).apartment_doors(int(flat["apt"]))
		if not doors.is_empty():
			return WorldWaypointLayer.anchor_of(doors[0])
	return WorldWaypointLayer.anchor_spot(stash_spot(tree))


## The goods pin: on the package lying on the stash socket, else just above it.
static func stash_goods_pin(tree: SceneTree) -> Vector3:
	var at := stash_spot(tree)
	if at == Vector3.ZERO or tree == null:
		return Vector3.ZERO
	for node: Node in tree.get_nodes_in_group(ItemPickup.GROUP):
		var pickup := node as ItemPickup
		if pickup != null and pickup.has_meta(&"quest_keep") and pickup.global_position.distance_to(at) < 1.5:
			return WorldWaypointLayer.anchor_of(pickup)
	return at + Vector3.UP * 0.3


static func _anyone_in_stash(tree: SceneTree) -> bool:
	var flat := stash_flat(tree)
	if flat.is_empty():
		return false
	var building := flat["building"] as BuildingInterior
	for player: Player in players(tree):
		if building.apartment_contains(int(flat["apt"]), player.global_position + Vector3.UP * 0.5):
			return true
	return false


## Someone is home in the stash flat, so breaking in has teeth.
static func wake_stash_resident(tree: SceneTree) -> void:
	var flat := stash_flat(tree)
	if flat.is_empty():
		return
	var residents := (flat["building"] as BuildingInterior).get_node_or_null(^"Residents")
	if residents != null and residents.has_method(&"force_lives"):
		residents.call(&"force_lives", int(flat["apt"]))


## Server: the goods pickup for a `keep` row, pinned on the socket.
static func spawn_kept(keep: Dictionary, tree: SceneTree) -> Node3D:
	var item := StringName(keep.get("item", &""))
	var at := QuestSocket.position_of(StringName(keep.get("socket", &"")), tree)
	if item == &"" or at == Vector3.ZERO or WorldRuntime.current == null:
		return null
	var pickup := WorldRuntime.spawn_pickup(item, int(keep.get("count", 1)),
		at + Vector3.UP * 0.1, Vector3.ZERO, -1, false) as ItemPickup
	if pickup == null:
		return null
	# Not saved: the open row rebuilds it on load. No despawn timer either.
	pickup.set_meta(&"quest_no_save", true)
	pickup.set_meta(&"quest_keep", true)
	pickup.rest_on(at)
	return pickup


# --------------------------------------------------------------------------
# Owned places (grow steps)
# --------------------------------------------------------------------------

## Room bounds of every owned property except Kastel HQ.
static func owned_places() -> Array[AABB]:
	var out: Array[AABB] = []
	if GameState == null:
		return out
	for key: Variant in GameState.owned_properties:
		var id := StringName(str(key))
		if id == GameState.HQ_PROPERTY or not GameState.owns_property(id):
			continue
		var box: AABB = RealEstate.property_bounds(id) if RealEstate != null else AABB()
		if box.size != Vector3.ZERO:
			out.append(box.grow(OWNED_MARGIN))
	return out


## The crib first (the story sets up there), else any other owned place.
static func first_owned_place() -> Vector3:
	if GameState == null or RealEstate == null:
		return Vector3.ZERO
	if GameState.owns_property(HeistCatalog.PLAYERS_GARAGE):
		var crib := RealEstate.property_center(HeistCatalog.PLAYERS_GARAGE)
		if crib != Vector3.ZERO:
			return crib
	for key: Variant in GameState.owned_properties:
		var id := StringName(str(key))
		if id == GameState.HQ_PROPERTY or not GameState.owns_property(id):
			continue
		var at := RealEstate.property_center(id)
		if at != Vector3.ZERO:
			return at
	return Vector3.ZERO


static func in_owned_place(at: Vector3) -> bool:
	for box: AABB in owned_places():
		if box.has_point(at):
			return true
	return false


## [param piece] stands inside Kastel HQ (its build zone, [method HqRaid.in_hq]).
static func in_hq(piece: Node3D) -> bool:
	return piece != null and HqRaid != null and HqRaid.in_hq(piece)


## Where the grow and printer steps count a placed piece: an owned place
## ([method in_owned_place]) or Kastel HQ.
static func in_crew_place(piece: Node3D) -> bool:
	return piece != null and (in_owned_place(piece.global_position) or in_hq(piece))


## Placed pieces of [param group] (not build ghosts) in the crew's places
## ([method in_crew_place]) passing [param test]: owned places first, then
## Kastel HQ, so pins keep pointing at the garage when it has one.
static func crew_pieces(tree: SceneTree, group: StringName, test: Callable = Callable()) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var hq: Array[Node3D] = []
	if tree == null:
		return out
	for node: Node in tree.get_nodes_in_group(group):
		var piece := node as Node3D
		if piece == null or not is_instance_valid(piece) or piece.has_meta(&"build_ghost"):
			continue
		if test.is_valid() and not bool(test.call(piece)):
			continue
		if in_owned_place(piece.global_position):
			out.append(piece)
		elif in_hq(piece):
			hq.append(piece)
	out.append_array(hq)
	return out


## The first of [param pieces] when it stands in Kastel HQ (so none stands in
## an owned place: [method crew_pieces] lists those first), else null.
static func _hq_only(pieces: Array) -> Node3D:
	if pieces.is_empty():
		return null
	var first := pieces[0] as Node3D
	return first if first != null and not in_owned_place(first.global_position) else null


## The grow pot the grow steps pin when the grow stands in Kastel HQ only.
static func hq_grow_pot(tree: SceneTree) -> Node3D:
	return _hq_only(crew_pieces(tree, CanabisIds.GROUP_POT))


## The printer rack the printer steps pin when the racks stand in Kastel HQ only.
static func hq_rack(tree: SceneTree) -> Node3D:
	return _hq_only(owned_racks(tree))


static func _pot(tree: SceneTree, test: Callable) -> bool:
	return not crew_pieces(tree, CanabisIds.GROUP_POT, test).is_empty()


static func _light(tree: SceneTree, powered: bool) -> bool:
	return not crew_pieces(tree, CanabisIds.GROUP_LIGHT, func(light: Node3D) -> bool:
		return not powered or (light.has_method(&"is_powered") and bool(light.call(&"is_powered")))).is_empty()


## A placed packaging station (not a build ghost) anywhere, holding at least
## [param jars] jars (loaded empties plus finished ones on its shelf) and
## [param packed] finished ones.
static func _packaging(tree: SceneTree, jars: int, packed: int) -> bool:
	for node: Node in tree.get_nodes_in_group(CanabisIds.GROUP_PACKAGING):
		var station := node as CanabisPackagingStation
		if station == null or not is_instance_valid(station) or station.has_meta(&"build_ghost"):
			continue
		var full := station.filled_count()
		if full >= packed and station.empty_jars + full >= jars:
			return true
	return false


# --------------------------------------------------------------------------
# Printers (Zakaria's bench, crafting benches and racks in crew places)
# --------------------------------------------------------------------------

## Nothing left on Zakaria's bench (or no bench in this world).
static func zakaria_done(tree: SceneTree) -> bool:
	var bench := ZakariaCatalog.find_rack(tree) as ZakariaRack
	return bench == null or bench.queue_length() == 0


## A crafting bench (the hardware store kit, not a build ghost) in the
## crew's places ([method in_crew_place]: owned places first, then Kastel
## HQ); null when there is none.
static func owned_bench(tree: SceneTree) -> CraftingTable:
	var benches := crew_pieces(tree, &"crafting_station", func(piece: Node3D) -> bool:
		return piece is CraftingTable and (piece as CraftingTable).refund_item_id == BENCH_KIT)
	return benches[0] as CraftingTable if not benches.is_empty() else null


## Same as [method owned_racks] (Kastel HQ is a crew place for racks too).
static func crew_racks(tree: SceneTree) -> Array[MoneyPrinterRack]:
	return owned_racks(tree)


## Printer racks (not build ghosts) in the crew's places ([method in_crew_place]):
## owned places first, then Kastel HQ.
static func owned_racks(tree: SceneTree) -> Array[MoneyPrinterRack]:
	var out: Array[MoneyPrinterRack] = []
	for piece: Node3D in crew_pieces(tree, MoneyPrinterCatalog.GROUP_RACK):
		if piece is MoneyPrinterRack:
			out.append(piece as MoneyPrinterRack)
	return out


## Items in Zakaria's rack talk ([constant ZAKARIA_KIT_TALK] `grant`: the
## rack, the splitter, the wires), rack first: what a full bag leaves on the
## HQ [PrinterTable] ([method PrinterTable.server_set_down]).
static func zakaria_kit_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for entry: Variant in (QuestDialogue.talk(ZAKARIA_KIT_TALK).get("grant", []) as Array):
		var id := StringName((entry as Dictionary).get("id", &"")) if entry is Dictionary else &""
		if id != &"" and not out.has(id):
			out.append(id)
	return out


## Zakaria's rack kit still lying on the HQ printer table (rack first), or
## none. Any peer: the pickups replicate.
static func zakaria_kit_left(tree: SceneTree) -> Array[ItemPickup]:
	var table := tree.get_first_node_in_group(PrinterTable.GROUP) as PrinterTable if tree != null else null
	if table == null:
		return [] as Array[ItemPickup]
	return table.loose_here(zakaria_kit_ids())


## The pin on the first printer waiting on the HQ table, or none.
static func printer_table_pin(tree: SceneTree) -> Vector3:
	var table := tree.get_first_node_in_group(PrinterTable.GROUP) as PrinterTable if tree != null else null
	if table == null:
		return Vector3.ZERO
	var waiting := table.printers_here()
	return WorldWaypointLayer.anchor_of(waiting[0]) if not waiting.is_empty() else Vector3.ZERO


static func _owned_circuit(tree: SceneTree, kind: StringName) -> bool:
	return not crew_pieces(tree, CircuitNet.GROUP, func(piece: Node3D) -> bool:
		return piece is CircuitNode and (piece as CircuitNode).kind == kind).is_empty()


# --------------------------------------------------------------------------
# Waypoints
# --------------------------------------------------------------------------

static func waypoint(token: StringName, tree: SceneTree) -> Vector3:
	match token:
		&"stash_door":
			return stash_door_pin(tree)
		&"stash_goods":
			return stash_goods_pin(tree)
		&"own_flat":
			return first_owned_place()
		&"garage_drawer":
			var drawer := garage_drawer(tree)
			return WorldWaypointLayer.anchor_of(drawer) if drawer != null else Vector3.ZERO
		&"story_van":
			var van := story_van(tree)
			return WorldWaypointLayer.anchor_of(van) if van != null else Vector3.ZERO
		&"wire_shelf":
			return wire_shelf(tree)
		&"bench_shelf", &"parts_shelf":
			return shelf_of(StringName(SHELF_ITEMS[token]), tree)
		&"flat_bench":
			var bench := owned_bench(tree)
			return WorldWaypointLayer.anchor_of(bench) if bench != null else first_owned_place()
		&"printer_table":
			return printer_table_pin(tree)
		&"zakaria_kit":
			var kit := zakaria_kit_left(tree)
			return WorldWaypointLayer.anchor_of(kit[0]) if not kit.is_empty() else Vector3.ZERO
		&"flat_rack":
			var racks := owned_racks(tree)
			return WorldWaypointLayer.anchor_of(racks[0]) if not racks.is_empty() else first_owned_place()
		&"grow_flat":
			return first_owned_place() if hq_grow_pot(tree) == null else Vector3.ZERO
		&"grow_hq":
			var pot := hq_grow_pot(tree)
			return WorldWaypointLayer.anchor_of(pot) if pot != null else Vector3.ZERO
		&"rack_flat":
			return first_owned_place() if hq_rack(tree) == null else Vector3.ZERO
		&"rack_hq":
			var rack := hq_rack(tree)
			return WorldWaypointLayer.anchor_of(rack) if rack != null else Vector3.ZERO
		&"own_shop":
			var shop := story_shop()
			return WorldWaypointLayer.anchor_person(Turf.shop_position(shop)) if shop != &"" else Vector3.ZERO
		&"shop_computer":
			return shop_computer_pin(tree)
		&"shop_van":
			return shop_van_pin(tree)
		&"shop_shelf":
			return shop_shelf_pin(tree)
	return Vector3.ZERO
