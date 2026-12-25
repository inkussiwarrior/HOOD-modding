class_name Inventory
extends Node

## Server-authoritative slot inventory attached to a Player.
##
## The server owns [member slots]. Clients only ever send request RPCs and
## receive the resulting slot array back. The selected hotbar index is
## broadcast to everyone so other players can see what you are holding.
##
## Slot format: {} when empty, otherwise { "id": StringName, "count": int }
## plus optional extra fields (e.g. drill `"uses"`). `"unpaid"` is the shop
## (business id) a stack was taken from without paying; tagged and untagged
## units never share a stack.

signal changed
signal selected_changed(index: int)
## Items came into this inventory (picked up, bought, taken from storage,
## crafted). Server-side, and on the owning client too ([method _tell_owner_added]),
## so the local pickup feed hears it without polling. Save loads never fire it.
signal item_added(id: StringName, count: int)
signal drop_requested(id: StringName, count: int, extra: Dictionary)

## First N bag slots are the HUD quickbar. Pockets can raise this later.
const HOTBAR_SIZE := 5
## A shop refuses a buy whose goods don't all fit ([method can_fit_all] with
## the price as [code]paying[/code]): no cash taken, this toast instead.
const NO_ROOM_TEXT := "Not enough inventory space."
## Slot field: an armor piece's remaining durability, 0-1 ([method wear_of]).
const WEAR_KEY := "dur"
## Per-unit slot fields that belong to one physical item and must ride along
## wherever it goes: dropped and picked up ([method ItemPickup.slot_extra]),
## stowed in storage, saved, handed to another player. Water can level
## ([WaterCan]), drill jobs left. Absent = the item's fresh default.
const INSTANCE_KEYS: Array[String] = [WaterCan.KEY, "uses"]

@export var slot_count: int = 20
## Shared chests/fridges accept requests from whoever is standing at them, and
## replicate their slots to every peer instead of one owner.
@export var shared: bool = false

## Peer that owns this inventory. Only that peer's requests are accepted.
var owner_peer: int = 1
var slots: Array[Dictionary] = []
var selected_index: int = 0
## Owner client: count of quick-slot picks it made itself ([method request_select]).
var _select_seq := 0
## Server: the newest of those picks it has seen.
var _owner_seq := 0
## Server: the slot [method drop_slot] is emptying while [signal drop_requested]
## runs (-1 otherwise), so a listener that cannot spawn the drop puts it back
## there ([method restore_drop]).
var dropping_index := -1


func _ready() -> void:
	set_multiplayer_authority(1)
	_ensure_size(slot_count)
	selected_index = clampi(selected_index, 0, HOTBAR_SIZE - 1)
	if shared and not NetUtil.is_server(self) and multiplayer.multiplayer_peer != null:
		_rpc_request_sync.rpc_id(1)


func _ensure_size(n: int) -> void:
	var minimum := 1 if shared else HOTBAR_SIZE
	slot_count = maxi(minimum, n)
	while slots.size() < slot_count:
		slots.append({})
	while slots.size() > slot_count:
		# Never silently destroy items: only trim empty tail slots.
		if slots.back().is_empty():
			slots.pop_back()
		else:
			break
	slot_count = slots.size()


# --------------------------------------------------------------------------
# Queries (safe on every peer)
# --------------------------------------------------------------------------

func get_slot(index: int) -> Dictionary:
	if index < 0 or index >= slots.size():
		return {}
	return slots[index]


func slot_id(index: int) -> StringName:
	var s := get_slot(index)
	return s.get("id", &"")


func slot_count_at(index: int) -> int:
	var s := get_slot(index)
	return int(s.get("count", 0))


func is_slot_empty(index: int) -> bool:
	return get_slot(index).is_empty()


## Shop a stack was taken from without paying, or "".
static func unpaid_of(row: Dictionary) -> String:
	return String(row.get("unpaid", ""))


## Remaining durability (0-1) of a worn-out-able piece on [param row]
## ([method ItemData.wears]); the "dur" field, 1.0 when absent (new).
static func wear_of(row: Dictionary) -> float:
	return clampf(float(row.get(WEAR_KEY, 1.0)), 0.0, 1.0)


## Slot fields for a piece at [param wear] durability: nothing when full.
static func wear_extra(wear: float) -> Dictionary:
	return {} if wear >= 1.0 else {WEAR_KEY: snappedf(clampf(wear, 0.0, 1.0), 0.0001)}


## The [constant INSTANCE_KEYS] fields present on [param row] (a slot row,
## a pickup's slot extra or a save row).
static func instance_extra(row: Dictionary) -> Dictionary:
	var out := {}
	for key: String in INSTANCE_KEYS:
		if row.has(key):
			out[key] = row[key]
	return out


## True when [param row] holds [param id] with the same unpaid tag as [param extra].
static func same_kind(row: Dictionary, id: StringName, extra: Dictionary = {}) -> bool:
	return not row.is_empty() and String(row.get("id", &"")) == String(id) \
		and unpaid_of(row) == unpaid_of(extra)


## [param a] and [param b] (slot rows, or a pickup's slot extra) carry the
## same per-unit state: unpaid tag, [constant INSTANCE_KEYS] (water level,
## drill jobs), wear and pan contents. Stacks of one item only merge then, so
## a worn piece never tops up a fresh one.
static func same_state(a: Dictionary, b: Dictionary) -> bool:
	return unpaid_of(a) == unpaid_of(b) and instance_extra(a) == instance_extra(b) \
		and is_equal_approx(wear_of(a), wear_of(b)) and _contents_of(a) == _contents_of(b)


## True when [param row] can go on top of [param onto]: the same item
## ([method same_kind]) and state ([method same_state]).
static func stacks_onto(row: Dictionary, onto: Dictionary) -> bool:
	return not row.is_empty() and same_kind(onto, StringName(row.get("id", &"")), row) \
		and same_state(row, onto)


static func _contents_of(row: Dictionary) -> Array:
	var contents: Variant = row.get("contents", [])
	return contents if contents is Array else []


func count_of(id: StringName) -> int:
	var key := String(id)
	var total := 0
	for s: Dictionary in slots:
		if String(s.get("id", &"")) == key:
			total += int(s["count"])
	return total


## Units of [param id] that are paid for (no unpaid shop tag).
func paid_count(id: StringName) -> int:
	var total := 0
	for s: Dictionary in slots:
		if same_kind(s, id):
			total += int(s.get("count", 0))
	return total


func has_all(requirements: Dictionary) -> bool:
	for id: Variant in requirements:
		if count_of(StringName(id)) < int(requirements[id]):
			return false
	return true


func total_used_slots() -> int:
	var n := 0
	for s: Dictionary in slots:
		if not s.is_empty():
			n += 1
	return n


func selected_item_id() -> StringName:
	return slot_id(selected_index)


func selected_item() -> ItemData:
	return ItemDB.get_item(selected_item_id())


func first_empty_slot(pockets_first: bool = false) -> int:
	for i: int in fill_order(pockets_first):
		if slots[i].is_empty():
			return i
	return -1


## Slot that can take more of [param id], or the first empty cell.
## [param pockets_first]: see [method fill_order].
func first_fit(id: StringName, pockets_first: bool = false) -> int:
	var key := String(id)
	var stack := ItemDB.max_stack(id)
	var order := fill_order(pockets_first)
	for i: int in order:
		var s := slots[i]
		if s.is_empty():
			continue
		if String(s.get("id", &"")) == key and int(s.get("count", 0)) < stack:
			return i
	return first_empty_slot(pockets_first)


## Slot indices in the order a take fills them. [param pockets_first] (a
## take out of storage or loot): the pockets past the quick slots, then the
## quick slots, so nothing lands in the hotbar while the pockets have room.
## Otherwise (and for a shared inventory) plain slot order.
func fill_order(pockets_first: bool = false) -> Array[int]:
	var order: Array[int] = []
	var n := slots.size()
	var start := HOTBAR_SIZE if pockets_first and not shared and n > HOTBAR_SIZE else 0
	for k in n:
		order.append((start + k) % n)
	return order


## True when [param row] can be split in two: 2 or more units, and not a pan
## with food in it (the food would be copied).
static func can_split(row: Dictionary) -> bool:
	if row.is_empty() or int(row.get("count", 0)) < 2:
		return false
	var contents: Variant = row.get("contents", [])
	return typeof(contents) != TYPE_ARRAY or (contents as Array).is_empty()


## Empty slot nearest [param index], or -1. With [param columns] > 0 the
## slots are a grid that wide (the sheet's layout): fewest steps first, the
## same row before another, then right / down before left / up. Without, by
## index, the later slot on a tie.
func nearest_empty(index: int, columns: int = 0) -> int:
	var best := -1
	var best_key := Vector3i(1 << 30, 0, 0)
	for i in slots.size():
		if i == index or not slots[i].is_empty():
			continue
		var key: Vector3i
		if columns > 0:
			var rows := absi(i / columns - index / columns)
			var cols := absi(i % columns - index % columns)
			key = Vector3i(rows + cols, rows, -i)
		else:
			key = Vector3i(absi(i - index), 0, -i)
		if key < best_key:
			best_key = key
			best = i
	return best


## How many of [param id] would actually fit right now.
func space_for(id: StringName, wanted: int) -> int:
	var stack := ItemDB.max_stack(id)
	var room := 0
	for s: Dictionary in slots:
		if s.is_empty():
			room += stack
		elif String(s.get("id", &"")) == String(id):
			room += maxi(0, stack - int(s["count"]))
		if room >= wanted:
			return wanted
	return room


## True when every id -> count in [param wanted] fits at once (they share
## the empty cells, unlike separate [method space_for] calls), as [method add]
## with no extra would put them: only on plain stacks (not unpaid, no
## per-unit state). Hands-only ids ([method ItemData.is_carry_only]) need no
## room. [param paying] (id -> count) leaves the bag first, the way
## [method remove] takes it: a buy's cash, whose emptied stack frees a slot.
func can_fit_all(wanted: Dictionary, paying: Dictionary = {}) -> bool:
	var counts: Array[int] = []
	var ids: Array[String] = []
	var plain: Array[bool] = []
	for s: Dictionary in slots:
		ids.append("" if s.is_empty() else String(s.get("id", "")))
		counts.append(0 if s.is_empty() else int(s.get("count", 0)))
		plain.append(unpaid_of(s).is_empty() and instance_extra(s).is_empty())
	for key: Variant in paying:
		var id := String(key)
		var owed := int(paying[key])
		for i in range(ids.size() - 1, -1, -1):
			if owed <= 0:
				break
			if ids[i] != id:
				continue
			var take := mini(counts[i], owed)
			counts[i] -= take
			owed -= take
			if counts[i] <= 0:
				ids[i] = ""
				plain[i] = true
	for key: Variant in wanted:
		var id := String(key)
		var left := int(wanted[key])
		var data := ItemDB.get_item(StringName(id))
		if data != null and data.is_carry_only():
			continue
		var stack := ItemDB.max_stack(StringName(id))
		for i in ids.size():
			if left <= 0:
				break
			if ids[i] == id and plain[i] and counts[i] < stack:
				var put := mini(left, stack - counts[i])
				counts[i] += put
				left -= put
		for i in ids.size():
			if left <= 0:
				break
			if ids[i].is_empty():
				ids[i] = id
				counts[i] = mini(left, stack)
				left -= counts[i]
		if left > 0:
			return false
	return true


# --------------------------------------------------------------------------
# Server mutations
# --------------------------------------------------------------------------

## Adds items, filling partial stacks first. Returns the amount that did NOT fit.
## [param extra] is copied onto newly created stacks (drill job counts, etc.).
## [param pockets_first]: the quick slots fill last ([method fill_order]).
## [param picked_up]: a loose pickup went into the pockets
## ([method ItemPickup.server_pocket]); the owner hears Item_Pickup.mp3.
func add(id: StringName, count: int, extra: Dictionary = {}, picked_up: bool = false,
		pockets_first: bool = false) -> int:
	if not NetUtil.is_server(self) or count <= 0 or not ItemDB.has_item(id):
		return count
	var data := ItemDB.get_item(id)
	if data != null and data.is_carry_only():
		return count
	var stack := ItemDB.max_stack(id)
	var remaining := count
	var order := fill_order(pockets_first)

	for i: int in order:
		if remaining <= 0:
			break
		var s := slots[i]
		if same_kind(s, id, extra) and int(s["count"]) < stack and same_state(s, extra):
			var move: int = mini(stack - int(s["count"]), remaining)
			s["count"] = int(s["count"]) + move
			slots[i] = s
			remaining -= move

	for i: int in order:
		if remaining <= 0:
			break
		if slots[i].is_empty():
			var move: int = mini(stack, remaining)
			var row := {"id": id, "count": move}
			for key: Variant in extra:
				if String(key) == "id" or String(key) == "count":
					continue
				row[key] = extra[key]
			slots[i] = row
			remaining -= move

	if remaining < count:
		item_added.emit(id, count - remaining)
		_tell_owner_added(id, count - remaining, picked_up)
		if picked_up and not shared and owner_peer == multiplayer.get_unique_id():
			_play_pickup()
		_commit()
	return remaining


func remove(id: StringName, count: int) -> bool:
	if not NetUtil.is_server(self) or count <= 0:
		return false
	if count_of(id) < count:
		return false
	var remaining := count
	for i in range(slots.size() - 1, -1, -1):
		if remaining <= 0:
			break
		var s := slots[i]
		if String(s.get("id", &"")) != String(id):
			continue
		var take: int = mini(int(s["count"]), remaining)
		s["count"] = int(s["count"]) - take
		remaining -= take
		slots[i] = {} if int(s["count"]) <= 0 else s
	_commit()
	return true


## Like [method remove], but only from paid (untagged) stacks.
func remove_paid(id: StringName, count: int) -> bool:
	if not NetUtil.is_server(self) or count <= 0 or paid_count(id) < count:
		return false
	var remaining := count
	for i in range(slots.size() - 1, -1, -1):
		if remaining <= 0:
			break
		var s := slots[i]
		if not same_kind(s, id):
			continue
		var take: int = mini(int(s["count"]), remaining)
		s["count"] = int(s["count"]) - take
		remaining -= take
		slots[i] = {} if int(s["count"]) <= 0 else s
	_commit()
	return true


## Removes one unit of [param id], preferring [param prefer_index]. Returns the
## consumed slot row (count 1 plus any extra fields) or {} if none.
func take_one(id: StringName, prefer_index: int = -1) -> Dictionary:
	if not NetUtil.is_server(self) or count_of(id) < 1:
		return {}
	var idx := -1
	if prefer_index >= 0 and prefer_index < slots.size() \
			and String(slot_id(prefer_index)) == String(id):
		idx = prefer_index
	else:
		for i in slots.size():
			if String(slot_id(i)) == String(id):
				idx = i
				break
	if idx < 0:
		return {}
	var row: Dictionary = slots[idx].duplicate(true)
	var left := int(row.get("count", 0)) - 1
	if left <= 0:
		slots[idx] = {}
	else:
		var keep: Dictionary = slots[idx].duplicate(true)
		keep["count"] = left
		slots[idx] = keep
	row["count"] = 1
	_commit()
	return row


## Puts one item in [param prefer_index] when that cell is empty, else the
## first free slot, else on a stack of the same item and state with room
## ([method add]). Extra fields (drill uses, etc.) are kept. False if full.
## A bag with no free cell but a matching stack used to say full here: a
## worn piece swapped from a stack of two then lost the unit it took out.
func give_one(id: StringName, extra: Dictionary = {}, prefer_index: int = -1) -> bool:
	if not NetUtil.is_server(self) or not ItemDB.has_item(id):
		return false
	var data := ItemDB.get_item(id)
	if data != null and data.is_carry_only():
		return false
	if space_for(id, 1) < 1:
		return false
	var idx := prefer_index
	if idx < 0 or idx >= slots.size() or not slots[idx].is_empty():
		idx = first_empty_slot()
	if idx < 0:
		return add(id, 1, extra) == 0
	var row := {"id": id, "count": 1}
	for key: Variant in extra:
		if String(key) == "id" or String(key) == "count":
			continue
		row[key] = extra[key]
	slots[idx] = row
	item_added.emit(id, 1)
	_tell_owner_added(id, 1)
	_commit()
	return true


## Unpaid goods by shop: { business: { "count": units, "value": dollars } }.
## [param price_of] maps an item id to one unit's price.
func unpaid_totals(price_of: Callable) -> Dictionary:
	var out := {}
	for s: Dictionary in slots:
		var shop := unpaid_of(s)
		if shop == "":
			continue
		var n := int(s.get("count", 0))
		var row: Dictionary = out.get(shop, {"count": 0, "value": 0})
		row["count"] = int(row["count"]) + n
		row["value"] = int(row["value"]) + int(price_of.call(StringName(s.get("id", &"")))) * n
		out[shop] = row
	return out


## Server: [param business]'s goods are paid for (or written off as stolen).
## Tagged stacks lose the tag; the slots stay where they are.
func clear_unpaid(business: String) -> void:
	if not NetUtil.is_server(self) or business == "":
		return
	var touched := false
	for i in slots.size():
		if unpaid_of(slots[i]) != business:
			continue
		var row: Dictionary = slots[i].duplicate(true)
		row.erase("unpaid")
		slots[i] = row
		touched = true
	if touched:
		_commit()


func patch_slot(index: int, fields: Dictionary) -> void:
	if not NetUtil.is_server(self) or index < 0 or index >= slots.size():
		return
	if slots[index].is_empty():
		return
	var row: Dictionary = slots[index].duplicate(true)
	for key: Variant in fields:
		row[key] = fields[key]
	slots[index] = row
	_commit()


func consume_all(requirements: Dictionary) -> bool:
	if not NetUtil.is_server(self) or not has_all(requirements):
		return false
	for id: Variant in requirements:
		remove(StringName(id), int(requirements[id]))
	return true


func clear() -> void:
	if not NetUtil.is_server(self):
		return
	for i in slots.size():
		slots[i] = {}
	_commit()


## Server: what a death takes from the bag at [param level] ([Difficulty]),
## whoever or whatever did the killing. Returns what was lost; it is gone (no
## drop). EASY: nothing. MEDIUM: all the cash and every contraband stack
## ([method ItemDB.is_contraband], the cops' rule). HARD: everything. Stacks of
## [param keep_ids] always stay; [param lose_all] off keeps everything (debug,
## [member Player.lose_inventory_on_death]).
func apply_death_loss(level: int, lose_all: bool = true,
		keep_ids: Array[StringName] = []) -> Array[Dictionary]:
	if not NetUtil.is_server(self) or not lose_all:
		return []
	match Difficulty.clamp_level(level):
		Difficulty.Level.EASY:
			return []
		Difficulty.Level.MEDIUM:
			return strip_contraband_and_cash(keep_ids)
	return strip_except(keep_ids)


## Server: what the police take when they cuff a player at the end of a chase
## (BUSTED, [method Player.server_arrest]) at [param level] ([Difficulty]).
## EASY: nothing. MEDIUM: every contraband stack ([method ItemDB.is_contraband],
## the cops' rule: weed, product, guns, rounds, printers), the cash stays.
## HARD: everything, cash included. [param keep_ids] always stay.
func apply_bust_loss(level: int, keep_ids: Array[StringName] = []) -> Array[Dictionary]:
	if not NetUtil.is_server(self):
		return []
	match Difficulty.clamp_level(level):
		Difficulty.Level.EASY:
			return []
		Difficulty.Level.MEDIUM:
			return strip_contraband_and_cash(keep_ids, false)
	return strip_except(keep_ids)


## Server: every contraband stack, and the cash unless [param with_cash] is
## off, out of the bag (not [param keep_ids]).
func strip_contraband_and_cash(keep_ids: Array[StringName] = [], with_cash: bool = true) -> Array[Dictionary]:
	if not NetUtil.is_server(self):
		return []
	var keep: Dictionary = {}
	for id: StringName in keep_ids:
		if id != &"":
			keep[String(id)] = true
	var lost: Dictionary = {}
	var order: Array[StringName] = []
	for i in slots.size():
		var s := slots[i]
		if s.is_empty():
			continue
		var id := StringName(s.get("id", &""))
		var amount := int(s.get("count", 0))
		if id == &"" or amount <= 0 or keep.has(String(id)):
			continue
		var cash := GameState.is_cash(id)
		if cash and not with_cash:
			continue
		if not cash and not ItemDB.is_contraband(id):
			continue
		if not lost.has(id):
			order.append(id)
			lost[id] = 0
		lost[id] = int(lost[id]) + amount
		slots[i] = {}
	if not order.is_empty():
		_commit()
	var out: Array[Dictionary] = []
	for id: StringName in order:
		out.append({"id": id, "count": int(lost[id])})
	return out


func strip_except(keep_ids: Array[StringName] = []) -> Array[Dictionary]:
	if not NetUtil.is_server(self):
		return []
	var keep: Dictionary = {}
	for id: StringName in keep_ids:
		if id != &"":
			keep[String(id)] = true
	var lost: Dictionary = {}
	var order: Array[StringName] = []
	for i in slots.size():
		var s := slots[i]
		if s.is_empty():
			continue
		var id := StringName(s.get("id", &""))
		var amount := int(s.get("count", 0))
		if id == &"" or amount <= 0 or keep.has(String(id)):
			continue
		if not lost.has(id):
			order.append(id)
			lost[id] = 0
		lost[id] = int(lost[id]) + amount
		slots[i] = {}
	if not order.is_empty():
		_commit()
	var out: Array[Dictionary] = []
	for id: StringName in order:
		out.append({"id": id, "count": int(lost[id])})
	return out


func set_slot(index: int, id: StringName, count: int) -> void:
	if not NetUtil.is_server(self) or index < 0 or index >= slots.size():
		return
	slots[index] = {} if count <= 0 or id == &"" else {"id": id, "count": count}
	_commit()


func swap_slots(a: int, b: int) -> void:
	if not NetUtil.is_server(self) or a == b:
		return
	if a < 0 or b < 0 or a >= slots.size() or b >= slots.size():
		return
	var sa := slots[a]
	var sb := slots[b]
	# Same item and state: merge instead of swapping.
	if stacks_onto(sa, sb):
		var stack := ItemDB.max_stack(sa["id"])
		var move: int = mini(stack - int(sb["count"]), int(sa["count"]))
		if move > 0:
			sb["count"] = int(sb["count"]) + move
			sa["count"] = int(sa["count"]) - move
			slots[b] = sb
			slots[a] = {} if int(sa["count"]) <= 0 else sa
			_commit()
			return
	slots[a] = sb
	slots[b] = sa
	_commit()


## Moves or merges one slot into another inventory. Server only.
static func exchange_slots(a: Inventory, ai: int, b: Inventory, bi: int) -> void:
	if a == null or b == null:
		return
	if a == b:
		a.swap_slots(ai, bi)
		return
	if not NetUtil.is_server(a):
		return
	if ai < 0 or bi < 0 or ai >= a.slots.size() or bi >= b.slots.size():
		return
	var sa: Dictionary = a.slots[ai].duplicate()
	var sb: Dictionary = b.slots[bi].duplicate()
	if stacks_onto(sa, sb):
		var stack := ItemDB.max_stack(StringName(sa["id"]))
		var move: int = mini(stack - int(sb.get("count", 0)), int(sa.get("count", 0)))
		if move > 0:
			sb["count"] = int(sb.get("count", 0)) + move
			sa["count"] = int(sa.get("count", 0)) - move
			b.slots[bi] = sb
			a.slots[ai] = {} if int(sa["count"]) <= 0 else sa
			a._commit()
			b._commit()
			return
	a.slots[ai] = sb
	b.slots[bi] = sa
	a._commit()
	b._commit()


## Splits slot [param index] in two (MMB in the inventory windows): the
## larger half stays, the smaller goes to empty slot [param to], or the one
## [method nearest_empty] when that is -1 or taken. Extra fields (unpaid tag,
## wear, colour) ride along on both. Returns where the half went, or -1
## (nothing moved: one unit, a pan with food, no empty slot). Server only.
func split_slot(index: int, to: int = -1, columns: int = 0) -> int:
	if not NetUtil.is_server(self) or index < 0 or index >= slots.size() or not can_split(slots[index]):
		return -1
	var dest := to
	if dest < 0 or dest >= slots.size() or dest == index or not slots[dest].is_empty():
		dest = nearest_empty(index, columns)
	if dest < 0:
		return -1
	var row: Dictionary = slots[index].duplicate(true)
	var half := int(row["count"]) / 2
	var twin := row.duplicate(true)
	row["count"] = int(row["count"]) - half
	twin["count"] = half
	slots[index] = row
	slots[dest] = twin
	_commit()
	return dest


## Removes items from a slot and reports them so the world can spawn a pickup.
func drop_slot(index: int, count: int = -1) -> void:
	if not NetUtil.is_server(self) or is_slot_empty(index):
		return
	var s := slots[index]
	var id: StringName = s["id"]
	var amount: int = int(s["count"]) if count < 0 else mini(count, int(s["count"]))
	var extra := s.duplicate(true)
	extra.erase("id")
	extra.erase("count")
	s["count"] = int(s["count"]) - amount
	slots[index] = {} if int(s["count"]) <= 0 else s
	_commit()
	dropping_index = index
	drop_requested.emit(id, amount, extra)
	dropping_index = -1


## Server: [param count] units come off slot [param index] without going
## anywhere (they were stacked onto a stack in storage). Returns how many.
func take_from_slot(index: int, count: int) -> int:
	if not NetUtil.is_server(self) or count <= 0 or is_slot_empty(index):
		return 0
	var s := slots[index]
	var amount := mini(count, int(s["count"]))
	s["count"] = int(s["count"]) - amount
	slots[index] = {} if int(s["count"]) <= 0 else s
	_commit()
	return amount


## Server: [param count] of [param id] (with [param extra]'s unpaid tag and
## per-unit state) go on top of this inventory's stacks of the same kind, up
## to the max stack; empty slots are left alone. Returns what is left over.
## [param pockets_first]: the pockets' stacks before the quick slots'
## ([method fill_order]).
func top_up_stacks(id: StringName, count: int, extra: Dictionary = {}, pockets_first: bool = false) -> int:
	if not NetUtil.is_server(self) or count <= 0:
		return count
	var stack := ItemDB.max_stack(id)
	var remaining := count
	for i: int in fill_order(pockets_first):
		if remaining <= 0:
			break
		var s := slots[i]
		if same_kind(s, id, extra) and int(s["count"]) < stack and same_state(s, extra):
			var move: int = mini(stack - int(s["count"]), remaining)
			s["count"] = int(s["count"]) + move
			slots[i] = s
			remaining -= move
	if remaining < count:
		_commit()
	return remaining


## True when [param row] has no state of its own beyond an unpaid tag and the
## per-unit fields [method add] already compares ([constant INSTANCE_KEYS]):
## no pan contents, no wear, no colour. Only such a stack may top up another.
static func plain_stack(row: Dictionary) -> bool:
	for key: Variant in row:
		var k := String(key)
		if k == "id" or k == "count" or k == "unpaid" or INSTANCE_KEYS.has(k):
			continue
		return false
	return true


## Server: slot [param index] goes into [param dst] the way [method add]
## fills (on top of stacks of the same item and state up to the max stack,
## then an empty slot; [param pockets_first]: see [method fill_order]); what
## does not fit stays. Returns the units moved, or -1 when the stack has
## state of its own ([method plain_stack]) and must move whole
## ([method exchange_slots]). Not a pickup: no [signal item_added].
func move_slot_into(index: int, dst: Inventory, pockets_first: bool = false) -> int:
	if not NetUtil.is_server(self) or dst == null or dst == self or is_slot_empty(index):
		return 0
	var row: Dictionary = slots[index].duplicate(true)
	if not plain_stack(row):
		return -1
	var id := StringName(row["id"])
	var count := int(row["count"])
	take_from_slot(index, count - dst.top_up_stacks(id, count, row, pockets_first))
	if slot_id(index) != id:
		return count
	var to := dst.first_empty_slot(pockets_first)
	if to >= 0:
		exchange_slots(self, index, dst, to)
	return count - slot_count_at(index) if slot_id(index) == id else count


## Server: a click across two inventories (a chest's or a body's window):
## slot [param index] of [param src] tops up [param dst]'s stacks of the same
## item and state, the rest takes an empty slot ([method move_slot_into]); a
## stack with state of its own (worn, a pan with food) moves whole onto an
## empty slot. [param pockets_first]: [param dst] is a bag, its pockets fill
## before its quick slots. Returns the units moved (0: no room).
static func quick_move(src: Inventory, index: int, dst: Inventory, pockets_first: bool = false) -> int:
	if src == null or dst == null or src == dst or not NetUtil.is_server(src) or src.is_slot_empty(index):
		return 0
	var moved := src.move_slot_into(index, dst, pockets_first)
	if moved >= 0:
		return moved
	var to := dst.first_empty_slot(pockets_first)
	if to < 0:
		return 0
	var n := src.slot_count_at(index)
	exchange_slots(src, index, dst, to)
	return n


## Server: a drag from slot [param si] of [param src] let go on slot
## [param di] of [param dst] (the other pane of a chest's window). Onto an
## empty slot or the same item and state: [param dst]'s stacks of it top up
## first (the one under the cursor first), the rest lands on [param di] when
## it is free, else on any empty slot. Onto anything else, or a stack with
## state of its own, the two swap or merge as [method exchange_slots] does.
## False when part of it found no room.
static func drop_across(src: Inventory, si: int, dst: Inventory, di: int, pockets_first: bool = false) -> bool:
	if src == null or dst == null or not NetUtil.is_server(src) or src.is_slot_empty(si) \
			or di < 0 or di >= dst.slots.size():
		return true
	if src == dst:
		src.swap_slots(si, di)
		return true
	var row: Dictionary = src.slots[si].duplicate(true)
	var id := StringName(row["id"])
	var there := dst.get_slot(di)
	if not plain_stack(row) or not (there.is_empty() or stacks_onto(row, there)):
		exchange_slots(src, si, dst, di)
		return true
	if not there.is_empty():
		exchange_slots(src, si, dst, di)
		if src.slot_id(si) != id:
			return true
	var count := src.slot_count_at(si)
	src.take_from_slot(si, count - dst.top_up_stacks(id, count, row, pockets_first))
	if src.slot_id(si) != id:
		return true
	var to := di if dst.is_slot_empty(di) else dst.first_empty_slot(pockets_first)
	if to < 0:
		return false
	exchange_slots(src, si, dst, to)
	return true


## Server: [param count] of [param id] that [method drop_slot] took out of
## slot [param index] could not land in the world (the prop spawner is full):
## back onto that slot (empty again, or holding the rest of the stack), else
## wherever it fits. Returns what did not fit.
func restore_drop(index: int, id: StringName, count: int, extra: Dictionary = {}) -> int:
	if not NetUtil.is_server(self) or count <= 0 or id == &"":
		return count
	if index >= 0 and index < slots.size():
		var s := slots[index]
		if s.is_empty():
			var row := extra.duplicate(true)
			row["id"] = id
			row["count"] = count
			slots[index] = row
			_commit()
			return 0
		if StringName(s.get("id", &"")) == id:
			s["count"] = int(s["count"]) + count
			slots[index] = s
			_commit()
			return 0
	return add(id, count, extra)


## [param from_owner]: the owning client already switched its own copy
## ([method request_select]), so only a refusal is sent back.
func set_selected(index: int, from_owner: bool = false) -> void:
	if not NetUtil.is_server(self):
		return
	var clamped := clampi(index, 0, HOTBAR_SIZE - 1)
	if clamped == selected_index:
		return
	# A hands-only prop fills the hands: the slot stays put until it is set down.
	var host := get_parent()
	if host != null and host.has_method(&"blocks_slot_change") and bool(host.call(&"blocks_slot_change")):
		if _owner_reachable():
			_broadcast_selection.rpc_id(owner_peer, selected_index, _owner_seq)
		return
	selected_index = clamped
	# Only the owner cares which hotbar cell is lit; everyone else reads the
	# player's replicated held_item_id instead.
	selected_changed.emit(clamped)
	if _owner_reachable() and not from_owner:
		_broadcast_selection.rpc_id(owner_peer, clamped, _owner_seq)


func resize_to(n: int) -> void:
	if not NetUtil.is_server(self):
		return
	_ensure_size(n)
	_commit()


# --------------------------------------------------------------------------
# Client requests
# --------------------------------------------------------------------------

func request_swap(a: int, b: int) -> void:
	if NetUtil.is_server(self):
		swap_slots(a, b)
	else:
		_rpc_swap.rpc_id(1, a, b)


func request_drop(index: int, count: int = -1) -> void:
	if NetUtil.is_server(self):
		drop_slot(index, count)
	else:
		_rpc_drop.rpc_id(1, index, count)


## Split slot [param index] ([method split_slot]). [param id] is what the
## window showed there: the server only splits a slot that still holds it
## (on a shared chest someone else may have moved it). A shared inventory
## asks its holder ([method allows_split] on the dumpster, stash, ATM or
## body) whether the sender may touch it.
func request_split(index: int, to: int = -1, id: StringName = &"", columns: int = 0) -> void:
	if NetUtil.is_server(self):
		if id == &"" or slot_id(index) == id:
			split_slot(index, to, columns)
	else:
		_rpc_split.rpc_id(1, index, to, id, columns)


## The owner's quick-slot choice is client-authoritative for feel: the slot
## lights and the hands swap on this frame, and the server follows. It only
## answers when it refuses (the hands were full), and an answer to an older
## request than the newest one sent is ignored ([member _select_seq]).
func request_select(index: int) -> void:
	if NetUtil.is_server(self):
		set_selected(index)
		return
	var clamped := clampi(index, 0, HOTBAR_SIZE - 1)
	if clamped == selected_index:
		return
	_select_seq += 1
	selected_index = clamped
	selected_changed.emit(clamped)
	_rpc_select.rpc_id(1, clamped, _select_seq)


func _sender_allowed() -> bool:
	return multiplayer.get_remote_sender_id() == owner_peer


@rpc("any_peer", "call_remote", "reliable")
func _rpc_swap(a: int, b: int) -> void:
	if NetUtil.is_server(self) and _sender_allowed():
		swap_slots(a, b)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_drop(index: int, count: int) -> void:
	if NetUtil.is_server(self) and _sender_allowed():
		drop_slot(index, count)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_split(index: int, to: int, id: StringName, columns: int) -> void:
	if not NetUtil.is_server(self) or (id != &"" and slot_id(index) != id):
		return
	var sender := multiplayer.get_remote_sender_id()
	if shared:
		var holder := get_parent()
		if holder == null or not holder.has_method(&"allows_split") \
				or not bool(holder.call(&"allows_split", sender)):
			return
	elif sender != owner_peer:
		return
	split_slot(index, to, columns)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_select(index: int, seq: int = 0) -> void:
	if NetUtil.is_server(self) and _sender_allowed():
		_owner_seq = maxi(_owner_seq, seq)
		set_selected(index, true)


# --------------------------------------------------------------------------
# Replication
# --------------------------------------------------------------------------

## False until the owning client has confirmed its copy of the player exists.
## Sending before that point would target a node that is not there yet.
var net_ready: bool = false


func _owner_reachable() -> bool:
	return net_ready and NetUtil.is_server(self) and multiplayer.multiplayer_peer != null \
		and owner_peer != NetUtil.SERVER_ID and multiplayer.get_peers().has(owner_peer)


func _commit() -> void:
	changed.emit()
	if shared and multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		NetUtil.rpc_held(self, &"_apply_slots", [slots])
	elif _owner_reachable():
		_apply_slots.rpc_id(owner_peer, slots)


## Server: tell the owning client what just came in, so its [signal item_added]
## fires too (the HUD pickup feed listens there).
func _tell_owner_added(id: StringName, count: int, picked_up: bool = false) -> void:
	if not shared and _owner_reachable():
		_rpc_item_added.rpc_id(owner_peer, id, count, picked_up)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_item_added(id: StringName, count: int, picked_up: bool) -> void:
	if NetUtil.from_server(self):
		item_added.emit(id, count)
		if picked_up:
			_play_pickup()


## Owner only: the pocket pickup sound, flat (it is the listener's own hands).
func _play_pickup() -> void:
	Sfx.play_ui(&"item_pickup", -8.0)


## Re-sends the whole inventory, used right after a client finishes spawning.
func push_full_state() -> void:
	if _owner_reachable():
		_apply_slots.rpc_id(owner_peer, slots)
		_broadcast_selection.rpc_id(owner_peer, selected_index, -1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_sync() -> void:
	if not NetUtil.is_server(self) or not shared:
		return
	_apply_slots.rpc_id(multiplayer.get_remote_sender_id(), slots)


@rpc("any_peer", "call_remote", "reliable")
func _apply_slots(data: Array) -> void:
	if not NetUtil.from_server(self):
		return
	slots.assign(data)
	slot_count = slots.size()
	changed.emit()


## [param seq] is the newest owner request the server had seen when it sent
## this (-1: always apply, e.g. a fresh spawn).
@rpc("any_peer", "call_local", "reliable")
func _broadcast_selection(index: int, seq: int = -1) -> void:
	if not NetUtil.from_server(self):
		return
	# Sent before the server saw this client's newest pick; that pick is on
	# its way and the server will follow it.
	if seq >= 0 and seq < _select_seq and not NetUtil.is_server(self):
		return
	selected_index = clampi(index, 0, HOTBAR_SIZE - 1)
	selected_changed.emit(selected_index)


# --------------------------------------------------------------------------
# Save payload
# --------------------------------------------------------------------------

func to_save_array() -> Array:
	return slots.duplicate(true)


func from_save_array(data: Array) -> void:
	slots.clear()
	for entry: Variant in data:
		if typeof(entry) != TYPE_DICTIONARY or (entry as Dictionary).is_empty():
			slots.append({})
			continue
		var row: Dictionary = entry
		var id := StringName(str(row.get("id", "")))
		var amount := int(row.get("count", 0))
		# An item this build no longer has (the removed Tank Top, Red Jersey
		# and Hi-Vis Vest) leaves its slot empty.
		if id == &"" or amount <= 0 or not ItemDB.has_item(id):
			if id != &"" and amount > 0:
				print("[Save] an item this game does not have (a mod that is not running?): %s x%d, left out" % [id, amount])  # NO_TRANSLATE
			slots.append({})
			continue
		var kept := {"id": id, "count": amount}
		# Cookware bowl contents must survive a save. (Old saves' clothing
		# "color" tags are dropped: clothes are sold as modelled now.)
		var unpaid := str(row.get("unpaid", ""))
		if unpaid != "":
			kept["unpaid"] = unpaid
		# Armor wear ([method wear_of]); a full piece stores nothing.
		kept.merge(wear_extra(wear_of(row)))
		# Water can level, drill jobs ([constant INSTANCE_KEYS]).
		kept.merge(instance_extra(row))
		var contents: Variant = row.get("contents", [])
		if typeof(contents) == TYPE_ARRAY and not (contents as Array).is_empty():
			kept["contents"] = (contents as Array).duplicate(true)
		slots.append(kept)
	_ensure_size(maxi(slot_count, slots.size()))
	_commit()
