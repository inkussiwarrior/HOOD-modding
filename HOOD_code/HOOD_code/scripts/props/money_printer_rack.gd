class_name MoneyPrinterRack
extends StaticBody3D

## Placeable shelf. Any printer fits any rack; capacity is the shelf count.
## Slot_0 .. Slot_N Marker3Ds under Slots are the printer poses — edit them in
## the scene. Drop the rack into the world and set Starter Printers to pre-fill
## shelves. LMB on any mounted printer collects every printer's cash on this
## rack in one payout ([method server_collect]); E takes the printer off.
## Occupancy and pocket amounts replicate so every peer sees the same rack.

const PrinterScript := preload("res://scripts/props/money_printer.gd")
const CircuitScript := preload("res://scripts/props/circuit_node.gd")
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## Printing is batched a few times a second; the accrued delta keeps totals exact.
const TICK_SECONDS := 0.25
## What flies from a printer into the collector: the money stack model the
## heist and casino dressing use (5.8 x 6.3 x 12.5 cm), at this scale.
const CASH_FLY_MODEL := preload("res://assets/Furniture/CASINO/MoneyStack.glb")
const CASH_FLY_SCALE := 1.25
## The print sound ([code]Sfx[/code] id [code]printer_print[/code]) on every
## peer, at the printer.
const PRINT_SFX_DB := -12.0
const PRINT_SFX_REACH := 14.0
## Past this far from the camera a print's "+$1" floater is not built
## ([method _play_print_pops]): about 5 px tall at 1080p.
const PRINT_POP_REACH := 20.0

## Print floaters and print sounds this peer has played (tools/hitch_probe.gd
## --bench-printers reads them: pooled floaters add no nodes to count).
static var fx_floaters := 0
static var fx_sounds := 0

@export var rack_kind: StringName = &"small"
@export var item_id: StringName = &"money_printer_rack_small"

@export_group("Starter Printers")
## How many shelves to fill when this rack is dropped into the world in the
## editor. Leave at 0 so player-built racks stay empty.
@export_range(0, 6, 1) var starter_count: int = 0
@export_enum("small", "medium", "large") var starter_printer: String = "small"
## Optional per-shelf list (`small`, `medium`, `large`, or empty). When this
## has entries it overrides [member starter_count].
@export var starter_slots: PackedStringArray = PackedStringArray()

var _slots: Array[Dictionary] = []
var _ghost := false
var _circuit_live := false
var _visuals_ready := false
var _tick_accum := randf() * TICK_SECONDS


func _ready() -> void:
	# The print tick starts with a running printer ([method _update_ticking]).
	set_physics_process(false)
	_ghost = _is_ghost()
	if item_id == &"":
		item_id = _default_item_id()
	if rack_kind == &"":
		rack_kind = MoneyPrinterCatalog.rack_kind_of(item_id)
	set_meta(&"prop_item_id", item_id)
	collision_layer = 16
	collision_mask = 0
	if not _ghost:
		add_to_group(PlacedProp.GROUP)
		add_to_group(MoneyPrinterCatalog.GROUP_RACK)
	_build_frame()
	_build_slots()
	if _ghost:
		_build_facing_arrow()
		return
	_ensure_power_inlet()
	_strip_power_panels()
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
		_visuals_ready = true
	elif NetUtil.is_server(self):
		_apply_starter_printers()
		_visuals_ready = true
	if NetUtil.is_server(self):
		_update_ticking()
		if GameState != null and not GameState.day_changed.is_connected(_on_day_changed):
			GameState.day_changed.connect(_on_day_changed)
	else:
		set_physics_process(false)
		_rpc_request_sync.rpc_id(1)


func _default_item_id() -> StringName:
	match rack_kind:
		MoneyPrinterCatalog.SIZE_MEDIUM:
			return MoneyPrinterCatalog.RACK_MEDIUM
		MoneyPrinterCatalog.SIZE_LARGE:
			return MoneyPrinterCatalog.RACK_LARGE
		_:
			return MoneyPrinterCatalog.RACK_SMALL


func _is_ghost() -> bool:
	var n: Node = self
	while n != null:
		if n.has_meta(&"build_ghost"):
			return true
		n = n.get_parent()
	return false


func slot_count() -> int:
	return _slots.size()


func mounted_count() -> int:
	var n := 0
	for i in _slots.size():
		if not is_slot_empty(i):
			n += 1
	return n


## Mounted printers that have power right now (live circuit).
func running_count() -> int:
	var n := 0
	for i in _slots.size():
		var printer := _slots[i].get("node") as MoneyPrinter
		if printer != null and is_instance_valid(printer) and printer.is_running():
			n += 1
	return n


func pocket_at(index: int) -> float:
	if index < 0 or index >= _slots.size():
		return 0.0
	return float(_slots[index].get("pocket", 0.0))


## Dollars the shelf's printer made today (its daily cap stops it).
func minted_at(index: int) -> float:
	if index < 0 or index >= _slots.size():
		return 0.0
	return float(_slots[index].get("minted", 0.0))


func item_at(index: int) -> StringName:
	if index < 0 or index >= _slots.size():
		return &""
	return StringName(_slots[index].get("item_id", &""))


func is_slot_empty(index: int) -> bool:
	return item_at(index) == &""


## Where collected cash starts its flight: just over the printer's top, so the
## stacks are seen leaving it (the slot marker sits inside the body).
func _cash_fly_origin(index: int) -> Vector3:
	var from := slot_global_transform(index).origin + Vector3.UP * 0.08
	var printer := _slots[index].get("node") as Node3D if index >= 0 and index < _slots.size() else null
	if printer == null or not is_instance_valid(printer):
		return from
	var top := -INF
	for node: Node in printer.find_children("*", "VisualInstance3D", true, false):
		var vis := node as VisualInstance3D
		if not vis.visible:
			continue
		var box := vis.global_transform * vis.get_aabb()
		top = maxf(top, box.end.y)
	if top > from.y:
		from.y = top + 0.02
	return from


func slot_global_transform(index: int) -> Transform3D:
	if index < 0 or index >= _slots.size():
		return global_transform
	var marker := _slots[index].get("marker") as Node3D
	if marker != null:
		return marker.global_transform
	return global_transform


func slot_box(index: int) -> Vector3:
	if index < 0 or index >= _slots.size():
		return MoneyPrinterCatalog.bay_box(rack_kind)
	var stored: Variant = _slots[index].get("box", null)
	if stored is Vector3:
		return stored as Vector3
	return MoneyPrinterCatalog.bay_box(rack_kind)


## Shelf [param index] exists on this rack, is empty and takes a printer.
func can_mount(index: int, printer_id: StringName) -> bool:
	if index < 0 or index >= _slots.size() or not is_slot_empty(index):
		return false
	return MoneyPrinterCatalog.is_printer(printer_id)


func watt_usage() -> int:
	var total := 0
	for i in _slots.size():
		total += MoneyPrinterCatalog.printer_watts(item_at(i))
	return total


## Draw with every shelf holding the biggest printer: full scale for the
## usage graphs. Not a limit; a live rack powers every shelf.
func watt_peak() -> int:
	return _slots.size() * MoneyPrinterCatalog.printer_watts(MoneyPrinterCatalog.PRINTER_LARGE)


func is_circuit_live() -> bool:
	return _circuit_live


func set_circuit_live(live: bool) -> void:
	_circuit_live = live
	_refresh_printer_power()


func _refresh_printer_power() -> void:
	var run := _circuit_live
	for i in _slots.size():
		var printer := _slots[i].get("node") as MoneyPrinter
		if printer == null or not is_instance_valid(printer):
			continue
		printer.needs_power = true
		printer.apply_power(run)
	_update_ticking()


func nearest_mount_slot(printer_id: StringName, world_pos: Vector3) -> int:
	var best := -1
	var best_d := INF
	for i in _slots.size():
		if not can_mount(i, printer_id):
			continue
		var d := slot_global_transform(i).origin.distance_squared_to(world_pos)
		if d < best_d:
			best_d = d
			best = i
	return best


## Server: the print tick runs only while a printer on this rack has power
## (the heist sites' pre-filled racks and unwired racks ticked every physics
## frame for nothing). [method _refresh_printer_power] switches it.
func _update_ticking() -> void:
	var on := not _ghost and is_inside_tree() and NetUtil.is_server(self) and running_count() > 0
	if is_physics_processing() != on:
		set_physics_process(on)


func _physics_process(delta: float) -> void:
	if not NetUtil.is_server(self):
		set_physics_process(false)
		return
	if GameState != null and not GameState.clock_running:
		return
	_tick_accum += delta
	if _tick_accum < TICK_SECONDS:
		return
	var step := _tick_accum
	_tick_accum = 0.0
	var pops := PackedByteArray()
	pops.resize(_slots.size())
	var printed := false
	for i in _slots.size():
		var gained := _accrue(i, step)
		if gained > 0:
			pops[i] = mini(gained, 255)
			printed = true
	if printed:
		_send_prints(pops)


## Server, tests: one slot's print tick, its pops and the money sent now.
## True when its shown dollars changed.
func _tick_slot(index: int, delta: float) -> bool:
	var gained := _accrue(index, delta)
	if gained <= 0:
		return false
	var pops := PackedByteArray()
	pops.resize(_slots.size())
	pops[index] = mini(gained, 255)
	_send_prints(pops)
	return true


## Server: [param delta] seconds of printing on shelf [param index]. Returns
## the whole dollars it newly shows (its print pops).
func _accrue(index: int, delta: float) -> int:
	var slot: Dictionary = _slots[index]
	var id := StringName(slot.get("item_id", &""))
	if id == &"":
		return 0
	var printer := slot.get("node") as MoneyPrinter
	if printer == null or not printer.is_running():
		return 0
	var cap := float(MoneyPrinterCatalog.daily_cap(id))
	if cap <= 0.0:
		return 0
	var minted := float(slot.get("minted", 0.0))
	var pocket := float(slot.get("pocket", 0.0))
	if minted >= cap or pocket >= cap:
		return 0
	var rate := cap / GameState.DAY_LENGTH_SECONDS
	var add := minf(rate * delta, minf(cap - minted, cap - pocket))
	if add <= 0.0:
		return 0
	slot["minted"] = minted + add
	slot["pocket"] = pocket + add
	var old_shown := int(slot.get("shown", 0))
	var shown := int(floor(float(slot["pocket"])))
	slot["shown"] = shown
	_slots[index] = slot
	return maxi(shown - old_shown, 0)


## Server: a print tick's result. This peer plays the pops; clients get the
## printed money and the pops in one small message ([method _rpc_printed]),
## not the whole rack state plus one RPC per printer that printed.
func _send_prints(pops: PackedByteArray) -> void:
	for i in mini(pops.size(), _slots.size()):
		if pops[i] > 0:
			_play_print_pops(i, pops[i])
	if multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	var pockets := PackedFloat32Array()
	var minted := PackedFloat32Array()
	pockets.resize(_slots.size())
	minted.resize(_slots.size())
	for i in _slots.size():
		pockets[i] = float(_slots[i].get("pocket", 0.0))
		minted[i] = float(_slots[i].get("minted", 0.0))
	_rpc_printed.rpc(pockets, minted, pops)


## Client: the host's print tick: every shelf's cash and today's print, and
## the pops to play. Shelves stay as the last full state said
## ([method _rpc_apply_state]); a size mismatch reads what both have.
@rpc("authority", "call_remote", "reliable")
func _rpc_printed(pockets: PackedFloat32Array, minted: PackedFloat32Array, pops: PackedByteArray) -> void:
	if not NetUtil.from_server(self):
		return
	var n := mini(_slots.size(), mini(pockets.size(), minted.size()))
	for i in n:
		var slot: Dictionary = _slots[i]
		if StringName(slot.get("item_id", &"")) == &"":
			continue
		slot["pocket"] = float(pockets[i])
		slot["minted"] = float(minted[i])
		slot["shown"] = int(floor(float(pockets[i])))
		_slots[i] = slot
	for i in mini(_slots.size(), pops.size()):
		if pops[i] > 0:
			_play_print_pops(i, pops[i])


func _on_day_changed(_day: int) -> void:
	if not NetUtil.is_server(self):
		return
	for i in _slots.size():
		var slot: Dictionary = _slots[i]
		slot["minted"] = 0.0
		_slots[i] = slot
	_broadcast_state()


func request_mount(index: int, printer_id: StringName) -> void:
	if NetUtil.is_server(self):
		_server_mount(_local_peer(), index, printer_id)
	else:
		_rpc_request_mount.rpc_id(1, index, printer_id)


## Local LMB on a mounted printer: collect its cash ([method server_collect]).
func request_collect(index: int) -> void:
	if NetUtil.is_server(self):
		server_collect(index, NetUtil.player_for_peer(_local_peer()))
	else:
		_rpc_request_collect.rpc_id(1, index)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_mount(index: int, printer_id: StringName) -> void:
	if not NetUtil.is_server(self):
		return
	_server_mount(multiplayer.get_remote_sender_id(), index, printer_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_collect(index: int) -> void:
	if not NetUtil.is_server(self):
		return
	server_collect(index, NetUtil.player_for_peer(multiplayer.get_remote_sender_id()))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_sync() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer <= 0:
		return
	_rpc_apply_state.rpc_id(peer, to_save_state())


## Server: [param peer]'s printer goes onto shelf [param index]. Every check
## comes before the printer leaves the hands, so a refusal (a shelf taken
## meanwhile, one this rack does not have, too far) leaves it there and
## says why; it is never used up without landing on the shelf.
func _server_mount(peer: int, index: int, printer_id: StringName) -> void:
	var player := NetUtil.player_for_peer(peer)
	if player == null or not MoneyPrinterCatalog.is_printer(printer_id):
		return
	if not can_mount(index, printer_id) or _slots[index].get("marker") == null:
		_tell(player, "Needs a free spot.")
		return
	if not BuildController.in_mount_reach(player, slot_global_transform(index).origin):
		_tell(player, "Too far.")
		return
	# Printers are hands-only now; the inventory path is kept for old saves.
	var held := player.carry.holding as ItemPickup if player.carry != null else null
	if held != null and held.item_id == printer_id:
		if not BuildController.consume_held(player, printer_id):
			return
	elif player.inventory.count_of(printer_id) <= 0:
		return
	elif not player.inventory.remove(printer_id, 1):
		return
	var slot: Dictionary = _slots[index]
	slot["item_id"] = printer_id
	slot["pocket"] = 0.0
	slot["minted"] = 0.0
	slot["shown"] = 0
	_slots[index] = slot
	_spawn_printer(index, true)
	_refresh_printer_power()
	_broadcast_state()
	Sfx.play_at(&"ui_click", self, -10.0)
	TipWindow.broadcast(&"first_printer")


func _server_unmount(peer: int, index: int) -> void:
	server_take(index, NetUtil.player_for_peer(peer))


## Server, E on a mounted printer: off the shelf straight into the hands, the
## way E holds a money bag (a drawn weapon holsters itself). Full hands keep
## it on the shelf. The pickup is spawned before the shelf is cleared: with
## the prop spawner full ([method WorldRuntime.has_spawn_room]) the printer
## and its cash stay put and the player hears why (it used to be freed with
## nothing spawned in its place).
func server_take(index: int, player: Player) -> void:
	if not NetUtil.is_server(self) or player == null or not _in_reach(player):
		return
	if index < 0 or index >= _slots.size():
		return
	if player.carry != null and (player.carry.holds_hands_only() or player.carry.is_dragging_body()):
		_tell(player, "Hands full.")
		return
	var id := item_at(index)
	if id == &"":
		return
	# Its cash that the bag cannot hold drops at the feet: room for that too.
	var cash := int(floor(pocket_at(index)))
	if cash > 0 and player.inventory != null and player.inventory.space_for(GameState.CASH_ID, cash) < cash \
			and not WorldRuntime.has_spawn_room(2):
		_tell(player, WorldRuntime.SPAWN_FULL_TEXT)
		return
	var at := slot_global_transform(index).origin + Vector3.UP * 0.15
	var printer := WorldRuntime.spawn_pickup(id, 1, at, Vector3.ZERO, -1, false)
	if printer == null:
		_tell(player, WorldRuntime.SPAWN_FULL_TEXT)
		return
	# The cash it printed goes to the one taking it, never with the shelf.
	_server_pay_out(index, player)
	_clear_slot(index, false)
	# Off the shelf and straight into the hands (loose on its shelf if the
	# hand-over still fails).
	if player.carry != null:
		player.carry.server_hand(printer)
	_refresh_printer_power()
	_broadcast_state()
	Sfx.play_at(&"ui_click", self, -12.0)


## Server, LMB on a mounted printer: every printer's cash on this rack goes
## to [param player] in one payout (one money line, the bills fly from each
## printer). Same reach as before; "Nothing yet." when the rack holds none.
func server_collect(index: int, player: Player) -> void:
	if not NetUtil.is_server(self) or player == null:
		return
	if not _in_reach(player) or index < 0 or index >= _slots.size():
		return
	if item_at(index) == &"":
		return
	# Only what the bag has room for leaves the printers; the rest stays in
	# them for the next collect ("No room in your pockets.").
	var had := cash_total()
	server_collect_all(player, false)
	if cash_total() > 0 and had > 0:
		_tell(player, "No room in your pockets.")
	elif had <= 0:
		_tell(player, "Nothing yet.")


## Server: every printer's cash on this rack goes to [param player]'s pocket
## in one payout (LMB on any of its printers, or the rack coming down in
## build mode). Returns the dollars paid. [param drop_rest] (the rack coming
## down: its printers cannot keep it) drops what the bag cannot take at the
## collector's feet; false (LMB) leaves it in the printers.
func server_collect_all(player: Player, drop_rest: bool = true) -> int:
	if not NetUtil.is_server(self) or player == null:
		return 0
	var indices: Array[int] = []
	for i in _slots.size():
		indices.append(i)
	var paid := _server_pay_out_many(indices, player, drop_rest)
	if paid > 0:
		_broadcast_state()
	return paid


## Server: the whole dollars in printer [param index] go to [param player]'s
## pocket cash with the collect feedback (click, bills flying in). The
## caller broadcasts the state. Returns the dollars paid.
func _server_pay_out(index: int, player: Player) -> int:
	return _server_pay_out_many([index], player)


## Server: the whole dollars in each printer of [param indices] go to
## [param player] as one [method GameState.add_money] (one pickup-feed line
## for the total), with one collect feedback RPC: a click and bills flying
## from every printer that paid. The caller broadcasts the state.
## [param drop_rest]: a full bag drops the rest at the collector's feet
## ([method GameState.add_money]); with the prop spawner full too, or
## without [param drop_rest], only what fits in the bag leaves the printers
## and the rest stays in them (it used to be zeroed and lost).
func _server_pay_out_many(indices: Array[int], player: Player, drop_rest: bool = true) -> int:
	if player == null:
		return 0
	var budget := -1
	if player.inventory != null and (not drop_rest or not WorldRuntime.has_spawn_room(1)):
		budget = player.inventory.space_for(GameState.CASH_ID, cash_total())
	var paid := 0
	var froms := PackedVector3Array()
	var amounts := PackedInt32Array()
	for index: int in indices:
		if index < 0 or index >= _slots.size() or item_at(index) == &"":
			continue
		var slot: Dictionary = _slots[index]
		var take := int(floor(float(slot.get("pocket", 0.0))))
		if budget >= 0:
			take = mini(take, budget - paid)
		if take <= 0:
			continue
		slot["pocket"] = float(slot.get("pocket", 0.0)) - float(take)
		slot["shown"] = int(floor(float(slot["pocket"])))
		_slots[index] = slot
		paid += take
		froms.append(_cash_fly_origin(index))
		amounts.append(take)
	if paid <= 0:
		return 0
	GameState.add_money(paid, player)
	if Achievements != null:
		Achievements.server_count(player.peer_id, Achievements.STAT_PRINTER_CASH, paid)
	if multiplayer.multiplayer_peer == null:
		_collect_fx(player.peer_id, froms, amounts)
	else:
		_collect_fx.rpc(player.peer_id, froms, amounts)
	return paid


## Cash sitting in every printer on this rack, whole dollars.
func cash_total() -> int:
	var total := 0
	for i in _slots.size():
		if item_at(i) != &"":
			total += int(floor(pocket_at(i)))
	return total


## Server: a flat raider takes [param share] of every printer's pile.
## Returns the dollars taken.
func server_skim(share: float) -> int:
	if not NetUtil.is_server(self):
		return 0
	var taken := 0
	for i in _slots.size():
		if item_at(i) == &"":
			continue
		var slot: Dictionary = _slots[i]
		var take := int(floor(float(slot.get("pocket", 0.0)) * clampf(share, 0.0, 1.0)))
		if take <= 0:
			continue
		slot["pocket"] = float(slot.get("pocket", 0.0)) - float(take)
		slot["shown"] = int(floor(float(slot["pocket"])))
		_slots[i] = slot
		taken += take
	if taken > 0:
		_broadcast_state()
	return taken


## Server: every printer on this rack is gone (Hot Syndicate raid lost).
## Returns how many were taken.
func server_wipe_printers() -> int:
	if not NetUtil.is_server(self):
		return 0
	var taken := 0
	for i in _slots.size():
		if item_at(i) == &"":
			continue
		_clear_slot(i, false)
		taken += 1
	if taken > 0:
		_refresh_printer_power()
		_broadcast_state()
	return taken


func _clear_slot(index: int, keep_cash: bool) -> void:
	var slot: Dictionary = _slots[index]
	var node := slot.get("node") as Node
	if node != null and is_instance_valid(node):
		node.queue_free()
	slot["node"] = null
	slot["item_id"] = &""
	if not keep_cash:
		slot["pocket"] = 0.0
		slot["minted"] = 0.0
		slot["shown"] = 0
	_slots[index] = slot
	_set_pad_solid(index, true)


## A shelf's mount pad is only there while the shelf is empty (the build
## aim's target): under a mounted printer it stuck 1 cm out of the lit face
## along the bottom and hid it from E (the pad is not the printer's own body,
## so it blocked [method InteractionController.line_of_sight]) and from LMB.
func _set_pad_solid(index: int, solid: bool) -> void:
	if _ghost or index < 0 or index >= _slots.size():
		return
	var marker := _slots[index].get("marker") as Node3D
	var pad := marker.get_node_or_null(^"Pad") as StaticBody3D if marker != null else null
	if pad != null:
		pad.collision_layer = 16 if solid else 0


func _spawn_printer(index: int, play_fx: bool = false) -> void:
	var slot: Dictionary = _slots[index]
	var id := StringName(slot.get("item_id", &""))
	if id == &"":
		return
	var existing := slot.get("node") as Node
	if existing != null and is_instance_valid(existing):
		existing.queue_free()
	var marker := slot.get("marker") as Node3D
	if marker == null:
		return
	var packed := MoneyPrinterCatalog.printer_scene(id)
	var printer: MoneyPrinter
	if packed != null:
		printer = packed.instantiate() as MoneyPrinter
	if printer == null:
		printer = PrinterScript.new()
	printer.setup(id, self, index)
	marker.add_child(printer)
	slot["node"] = printer
	_slots[index] = slot
	_set_pad_solid(index, false)
	if play_fx:
		PlacementFx.play(printer)


func _rebuild_visuals() -> void:
	for i in _slots.size():
		var id := item_at(i)
		var node := _slots[i].get("node") as MoneyPrinter
		if id == &"":
			if node != null and is_instance_valid(node):
				node.queue_free()
			_slots[i]["node"] = null
			_set_pad_solid(i, true)
		elif node == null or not is_instance_valid(node) or node.item_id != id:
			_spawn_printer(i, _visuals_ready)
	_visuals_ready = true
	_refresh_printer_power()


func _broadcast_state() -> void:
	if not NetUtil.is_server(self):
		return
	if multiplayer.multiplayer_peer == null:
		_rebuild_visuals()
		return
	_rpc_apply_state.rpc(to_save_state())


@rpc("authority", "call_local", "reliable")
func _rpc_apply_state(data: Dictionary) -> void:
	apply_save_state(data)


## This peer: printer [param index] printed [param count] dollars: its "+$1"
## floaters and the print sound, only where this peer's camera can see and
## hear them. The sound fades to nothing at [constant PRINT_SFX_REACH] and a
## floater is a few pixels tall at [constant PRINT_POP_REACH]; past those a
## print used to build both anyway, on every peer, for every running printer
## on the map. A sleeping interior's printer (not processing) shows none: it
## could not finish (and free) its sound or fade its floaters.
func _play_print_pops(index: int, count: int) -> void:
	if index < 0 or index >= _slots.size():
		return
	var printer := _slots[index].get("node") as MoneyPrinter
	if printer == null or not is_instance_valid(printer) or not printer.can_process() \
			or not printer.is_visible_in_tree():
		return
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var d2 := cam.global_position.distance_squared_to(printer.global_position) if cam != null else 0.0
	if d2 <= PRINT_POP_REACH * PRINT_POP_REACH:
		fx_floaters += count
		printer.play_print_pop(count)
	if d2 <= PRINT_SFX_REACH * PRINT_SFX_REACH:
		fx_sounds += 1
		Sfx.play_at(&"printer_print", printer, PRINT_SFX_DB, randf_range(0.94, 1.06), PRINT_SFX_REACH, 3.0)


## Every peer: one click, then bills fly from each paying printer's spot
## ([param froms], dollars in [param amounts]) to collector [param peer].
@rpc("authority", "call_local", "reliable")
func _collect_fx(peer: int, froms: PackedVector3Array, amounts: PackedInt32Array) -> void:
	if not NetUtil.from_server(self) and multiplayer.get_remote_sender_id() != 0:
		return
	Sfx.play_at(&"ui_click", self, -8.0)
	for i in mini(froms.size(), amounts.size()):
		_spawn_cash_fly(peer, froms[i], amounts[i])


func to_save_state() -> Dictionary:
	var rows: Array = []
	for slot: Dictionary in _slots:
		rows.append({
			"item_id": String(slot.get("item_id", "")),
			"pocket": float(slot.get("pocket", 0.0)),
			"minted": float(slot.get("minted", 0.0)),
		})
	return {"slots": rows}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var rows: Array = (data as Dictionary).get("slots", [])
	for i in mini(_slots.size(), rows.size()):
		var row: Variant = rows[i]
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var slot: Dictionary = _slots[i]
		slot["item_id"] = StringName(row.get("item_id", &""))
		slot["pocket"] = float(row.get("pocket", 0.0))
		slot["minted"] = float(row.get("minted", 0.0))
		slot["shown"] = int(floor(float(slot["pocket"])))
		_slots[i] = slot
	_rebuild_visuals()


## Server: printers (and any cash left in them) drop loose by the rack. A
## printer that cannot spawn (the prop spawner is full) stays on its shelf;
## [method BuildController._server_destroy] asks
## [method WorldRuntime.has_spawn_room] first, so a rack is never taken down
## with printers left on it.
func spill_contents() -> void:
	if not NetUtil.is_server(self):
		return
	for i in _slots.size():
		var id := item_at(i)
		var cash := int(floor(pocket_at(i)))
		var origin := slot_global_transform(i).origin + Vector3.UP * 0.2
		var need := (1 if id != &"" else 0) + (1 if cash > 0 else 0)
		if need > 0 and not WorldRuntime.has_spawn_room(need):
			continue
		if id != &"":
			WorldRuntime.spawn_pickup(id, 1, origin)
		if cash > 0:
			WorldRuntime.spawn_pickup(GameState.CASH_ID, cash, origin + Vector3(0.1, 0.0, 0.0))
		_clear_slot(i, false)


func _in_reach(player: Player) -> bool:
	if player == null:
		return false
	var origin := player.global_position + Vector3.UP * 1.4
	return origin.distance_to(global_position) <= MoneyPrinterCatalog.REACH + 1.6


func _local_peer() -> int:
	var local := UIManager.local_player as Player
	if local != null:
		return local.peer_id
	return 1


func _tell(player: Player, text: String) -> void:
	if player == null:
		return
	if player.is_local or player.peer_id <= 1:
		UIManager.toast(text, UIManager.ToastKind.INFO, 1.4)
	else:
		_rpc_tell.rpc_id(player.peer_id, text)


@rpc("authority", "call_remote", "reliable")
func _rpc_tell(text: String) -> void:
	UIManager.toast(text, UIManager.ToastKind.INFO, 1.4)


func _build_frame() -> void:
	if not _imported_meshes().is_empty():
		_ensure_model_collision()
		return
	var size := MoneyPrinterCatalog.footprint(rack_kind)
	# Open front: a solid AABB ate the pad raycasts. Collision is the frame only.
	_add_box_collision("BackHull", Vector3(size.x * 0.96, size.y * 0.92, 0.06),
		Vector3(0.0, size.y * 0.5, -size.z * 0.42))
	var post_size := Vector3(0.06, size.y, 0.06)
	var inset := Vector3(size.x * 0.46, 0.0, size.z * 0.38)
	var post_i := 0
	for sign_x in [-1.0, 1.0]:
		for sign_z in [-1.0, 1.0]:
			_add_box_collision("PostHull_%d" % post_i, post_size,
				Vector3(inset.x * sign_x, size.y * 0.5, inset.z * sign_z))
			post_i += 1

	var metal := RetroStyle.material(Color(0.30, 0.32, 0.36), RetroStyle.TextureKind.METAL)
	var dark := RetroStyle.material(Color(0.16, 0.17, 0.19), RetroStyle.TextureKind.METAL)
	var root := Node3D.new()
	root.name = "Frame"
	add_child(root)

	var back := MeshInstance3D.new()
	var back_mesh := BoxMesh.new()
	back_mesh.size = Vector3(size.x * 0.96, size.y * 0.92, 0.04)
	back.mesh = back_mesh
	back.position = Vector3(0.0, size.y * 0.5, -size.z * 0.42)
	back.material_override = dark
	root.add_child(back)

	for sign_x in [-1.0, 1.0]:
		for sign_z in [-1.0, 1.0]:
			var post := MeshInstance3D.new()
			var post_mesh := BoxMesh.new()
			post_mesh.size = Vector3(0.05, size.y, 0.05)
			post.mesh = post_mesh
			post.position = Vector3(inset.x * sign_x, size.y * 0.5, inset.z * sign_z)
			post.material_override = metal
			root.add_child(post)

	var seen_y: Dictionary = {}
	for spec: Dictionary in MoneyPrinterCatalog.layout(rack_kind):
		var y := snappedf(float((spec["pos"] as Vector3).y) - 0.02, 0.01)
		if seen_y.has(y):
			continue
		seen_y[y] = true
		var shelf := MeshInstance3D.new()
		var shelf_mesh := BoxMesh.new()
		shelf_mesh.size = Vector3(size.x * 0.92, 0.04, size.z * 0.86)
		shelf.mesh = shelf_mesh
		shelf.position = Vector3(0.0, y, 0.0)
		shelf.material_override = metal
		root.add_child(shelf)
		_add_box_collision("ShelfHull_%s" % str(y), Vector3(size.x * 0.92, 0.04, size.z * 0.86),
			Vector3(0.0, y, 0.0))


## The way this rack's printers face, flat, in the rack's own space: every
## Slot marker's basis times [constant MoneyPrinterCatalog.PRINTER_FRONT]
## (the pose [method _spawn_printer] mounts them in), averaged.
func printer_facing() -> Vector3:
	var sum := Vector3.ZERO
	for slot: Dictionary in _slots:
		var marker := slot.get("marker") as Node3D
		if marker != null:
			sum += _rack_space(marker).basis.orthonormalized() * MoneyPrinterCatalog.PRINTER_FRONT
	sum.y = 0.0
	if sum.length_squared() < 0.0001:
		return MoneyPrinterCatalog.PRINTER_FRONT
	return sum.normalized()


func _rack_space(node: Node3D) -> Transform3D:
	var xf := node.transform
	var parent := node.get_parent()
	while parent != null and parent != self:
		if parent is Node3D:
			xf = (parent as Node3D).transform * xf
		parent = parent.get_parent()
	return xf


## The build ghost's FacingArrow: a flat arrow on the floor out of the side
## the printers will face ([method printer_facing]), so the placer sees
## which way the shelves open. Ghost only; it draws over walls and the rack
## (no depth test) and keeps its own look under the ghost tint
## ([constant BuildController.GHOST_KEEP_LOOK]).
const FACING_ARROW_GAP := 0.08
const FACING_ARROW_SHAFT := Vector2(0.16, 0.36)
const FACING_ARROW_HEAD := Vector2(0.52, 0.34)
const FACING_ARROW_EDGE := 0.035
const FACING_ARROW_COLOR := Color(1.0, 1.0, 1.0, 0.88)
const FACING_ARROW_EDGE_COLOR := Color(0.05, 0.06, 0.07, 0.6)
## The arrow's two materials, built once and shared by every rack ghost.
static var _arrow_mats: Dictionary = {}


func _build_facing_arrow() -> void:
	if get_node_or_null(^"FacingArrow") != null:
		return
	var dir := printer_facing()
	var fp := MoneyPrinterCatalog.footprint(rack_kind)
	var out := absf(dir.x) * fp.x * 0.5 + absf(dir.z) * fp.z * 0.5 + FACING_ARROW_GAP
	var arrow := Node3D.new()
	arrow.name = "FacingArrow"
	arrow.set_meta(BuildController.GHOST_KEEP_LOOK, true)
	add_child(arrow)
	# The arrow mesh points down its own -Z.
	arrow.transform = Transform3D(Basis.looking_at(dir, Vector3.UP), dir * out + Vector3.UP * 0.015)
	arrow.add_child(_arrow_mesh(&"Edge", FACING_ARROW_EDGE, FACING_ARROW_EDGE_COLOR, 20))
	arrow.add_child(_arrow_mesh(&"Fill", 0.0, FACING_ARROW_COLOR, 21))


func _arrow_mesh(node_name: StringName, grow: float, color: Color, priority: int) -> MeshInstance3D:
	var sw := FACING_ARROW_SHAFT.x * 0.5 + grow
	var hw := FACING_ARROW_HEAD.x * 0.5 + grow * 2.0
	var z0 := grow
	var z1 := -FACING_ARROW_SHAFT.y
	var tip := -(FACING_ARROW_SHAFT.y + FACING_ARROW_HEAD.y) - grow * 2.0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	for p: Vector3 in [
			Vector3(-sw, 0.0, z0), Vector3(sw, 0.0, z0), Vector3(sw, 0.0, z1),
			Vector3(-sw, 0.0, z0), Vector3(sw, 0.0, z1), Vector3(-sw, 0.0, z1),
			Vector3(-hw, 0.0, z1 + grow), Vector3(hw, 0.0, z1 + grow), Vector3(0.0, 0.0, tip)]:
		st.add_vertex(p)
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = st.commit()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta(BuildController.GHOST_KEEP_LOOK, true)
	var mat := _arrow_mats.get(node_name) as StandardMaterial3D
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.no_depth_test = true
		mat.albedo_color = color
		mat.render_priority = priority
		_arrow_mats[node_name] = mat
	mi.material_override = mat
	return mi


func _imported_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var host := get_node_or_null("Model")
	if host == null:
		return out
	for node: Node in host.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi != null and mi.mesh != null:
			out.append(mi)
	return out


## The imported racks' collision is their frame only, as boxes: a side panel
## at each end (full height and depth) and one board under every Slot marker.
## The boards stop [constant FRAME_BOARD_DEPTH] deep, flush behind the printer
## faces: the model's boards run 9 cm past them front and back, and a
## per-mesh trimesh of those lips caught the crosshair on the low half (and
## the top) of every mounted printer, so LMB collect hit the rack instead.
const FRAME_SIDE := 0.04
const FRAME_BOARD := 0.06
const FRAME_BOARD_DEPTH := 0.44
## Slot markers sit this far above their board's top.
const FRAME_SLOT_LIFT := 0.012


func _ensure_model_collision() -> void:
	if _ghost:
		return
	if get_node_or_null("FrameSide_0") != null:
		return
	var box := AABB()
	var started := false
	for mi in _imported_meshes():
		var piece := _rack_space(mi) * mi.mesh.get_aabb()
		box = piece if not started else box.merge(piece)
		started = true
	if not started or box.size.z < FRAME_SIDE * 4.0:
		var size := MoneyPrinterCatalog.footprint(rack_kind)
		_add_box_collision("BackHull", Vector3(size.x * 0.96, size.y * 0.92, 0.06),
			Vector3(0.0, size.y * 0.5, -size.z * 0.42))
		return
	var mid := box.get_center()
	for i in 2:
		var z := box.position.z + FRAME_SIDE * 0.5 if i == 0 else box.end.z - FRAME_SIDE * 0.5
		_add_box_collision("FrameSide_%d" % i, Vector3(box.size.x, box.size.y, FRAME_SIDE),
			Vector3(mid.x, mid.y, z))
	var inner := box.size.z - FRAME_SIDE * 2.0
	var board := 0
	for marker: Node3D in _slot_markers():
		var top := _rack_space(marker).origin.y - FRAME_SLOT_LIFT
		_add_box_collision("FrameBoard_%d" % board,
			Vector3(minf(FRAME_BOARD_DEPTH, box.size.x), FRAME_BOARD, inner),
			Vector3(mid.x, top - FRAME_BOARD * 0.5, mid.z))
		board += 1


func _add_box_collision(node_name: String, size: Vector3, pos: Vector3) -> void:
	var shape := CollisionShape3D.new()
	shape.name = node_name
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = pos
	add_child(shape)


## Host: a heist site reset ([method HeistSite.reset_area]). Racks authored
## with starter printers get the stolen ones back, like the money stacks.
func restore_closed() -> void:
	if _ghost or not NetUtil.is_server(self) or _starter_ids().is_empty():
		return
	var before := mounted_count()
	_apply_starter_printers()
	if mounted_count() != before:
		_broadcast_state()


func _apply_starter_printers() -> void:
	if _ghost or not NetUtil.is_server(self):
		return
	var ids := _starter_ids()
	if ids.is_empty():
		return
	var filled := false
	for i in mini(_slots.size(), ids.size()):
		var id := ids[i]
		if id == &"" or not can_mount(i, id):
			continue
		var slot: Dictionary = _slots[i]
		slot["item_id"] = id
		slot["pocket"] = 0.0
		slot["minted"] = 0.0
		slot["shown"] = 0
		_slots[i] = slot
		_spawn_printer(i, false)
		filled = true
	if filled:
		_refresh_printer_power()


func _starter_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	if not starter_slots.is_empty():
		for raw: String in starter_slots:
			out.append(MoneyPrinterCatalog.resolve_printer_id(raw))
		return out
	if starter_count <= 0:
		return out
	var id := MoneyPrinterCatalog.resolve_printer_id(starter_printer)
	if id == &"":
		return out
	for _i in starter_count:
		out.append(id)
	return out


func _build_slots() -> void:
	_slots.clear()
	var markers := _slot_markers()
	if markers.is_empty():
		markers = _create_default_markers()
	for i in markers.size():
		var marker := markers[i]
		_ensure_pad(marker, i)
		_slots.append({
			"size": &"any",
			"box": MoneyPrinterCatalog.bay_box(rack_kind),
			"marker": marker,
			"item_id": &"",
			"pocket": 0.0,
			"minted": 0.0,
			"shown": 0,
			"node": null,
		})


func _slot_markers() -> Array[Node3D]:
	var out: Array[Node3D] = []
	var host := get_node_or_null("Slots") as Node3D
	if host == null:
		return out
	var kids: Array[Node] = host.get_children()
	kids.sort_custom(func(a: Node, b: Node) -> bool:
		return String(a.name).naturalnocasecmp_to(String(b.name)) < 0
	)
	for child in kids:
		if child is Node3D:
			out.append(child as Node3D)
	return out


func _create_default_markers() -> Array[Node3D]:
	var host := get_node_or_null("Slots") as Node3D
	if host == null:
		host = Node3D.new()
		host.name = "Slots"
		add_child(host)
	var out: Array[Node3D] = []
	var specs := MoneyPrinterCatalog.layout(rack_kind)
	for i in specs.size():
		var marker := Marker3D.new()
		marker.name = "Slot_%d" % i
		marker.position = specs[i]["pos"] as Vector3
		host.add_child(marker)
		out.append(marker)
	return out


func _ensure_pad(marker: Node3D, index: int) -> void:
	var pad := marker.get_node_or_null("Pad") as StaticBody3D
	if pad == null:
		pad = StaticBody3D.new()
		pad.name = "Pad"
		marker.add_child(pad)
	pad.collision_layer = 0 if _ghost else 16
	pad.collision_mask = 0
	if not _ghost:
		pad.add_to_group(MoneyPrinterCatalog.GROUP_SLOT)
	pad.set_meta(&"printer_slot", index)
	var pad_box := MoneyPrinterCatalog.slot_pad_size()
	if pad.get_node_or_null("Shape") == null:
		var pad_shape := CollisionShape3D.new()
		pad_shape.name = "Shape"
		var pad_hull := BoxShape3D.new()
		pad_hull.size = pad_box
		pad_shape.shape = pad_hull
		pad_shape.position.y = pad_box.y * 0.5
		pad.add_child(pad_shape)
	if not _imported_meshes().is_empty():
		return
	if pad.get_node_or_null("Plate") != null:
		return
	var plate := MeshInstance3D.new()
	plate.name = "Plate"
	var plate_mesh := BoxMesh.new()
	plate_mesh.size = pad_box
	plate.mesh = plate_mesh
	plate.position.y = pad_box.y * 0.5
	plate.material_override = RetroStyle.material(
		Color(0.18, 0.34, 0.24), RetroStyle.TextureKind.GRID)
	plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pad.add_child(plate)


func _ensure_power_inlet() -> void:
	if get_node_or_null("PowerInlet") == null:
		var inlet: CircuitNode = CircuitScript.new()
		inlet.name = "PowerInlet"
		inlet.kind = &"load"
		inlet.port_count = 1
		inlet.item_id = item_id
		inlet.world_fixture = true
		inlet.port_height = 0.42
		var fp := MoneyPrinterCatalog.footprint(rack_kind)
		inlet.position = Vector3(0.0, 0.12, -fp.z * 0.42)
		add_child(inlet)
	var leftover := get_node_or_null("PowerInlet/Interactable")
	if leftover != null:
		leftover.queue_free()


func _strip_power_panels() -> void:
	for node_name: String in ["PowerPanelL", "PowerPanelR"]:
		var panel := get_node_or_null(node_name)
		if panel != null:
			panel.queue_free()


func _spawn_cash_fly(peer: int, from: Vector3, amount: int) -> void:
	var player := NetUtil.player_for_peer(peer)
	var host := WorldRuntime.current.local_fx if WorldRuntime.current != null else self
	var count := clampi(1 + amount / 40, 1, 5)
	for i in count:
		var stack := CASH_FLY_MODEL.instantiate() as Node3D
		stack.name = "CashFly"
		# Moved every frame by the tween, not on physics ticks.
		stack.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		for node: Node in stack.find_children("*", "GeometryInstance3D", true, false):
			(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		host.add_child(stack, true)
		stack.global_position = from + Vector3(
			randf_range(-0.06, 0.06), 0.04 + float(i) * 0.03, randf_range(-0.06, 0.06))
		stack.rotation.y = randf() * TAU
		stack.scale = Vector3.ONE * CASH_FLY_SCALE
		var start := stack.global_position
		var peak := start + Vector3(0.0, 0.36 + float(i) * 0.04, 0.0)
		var tween := stack.create_tween()
		tween.tween_method(
			_fly_bill.bind(stack, start, peak, player),
			0.0, 1.0, 0.42 + float(i) * 0.04
		).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tween.tween_callback(stack.queue_free)


## [param player] is untyped: the collector can leave (disconnect, a test's
## crewmate freed) mid-flight, and a freed Player fails a typed argument.
func _fly_bill(p: float, stack: Node3D, start: Vector3, peak: Vector3, player: Variant) -> void:
	if stack == null or not is_instance_valid(stack):
		return
	var dest := start + Vector3.UP
	if is_instance_valid(player) and player is Player:
		dest = (player as Player).global_position + Vector3.UP * 1.15
	var u := 1.0 - p
	stack.global_position = u * u * start + 2.0 * u * p * peak + p * p * dest
	stack.scale = Vector3.ONE * CASH_FLY_SCALE * (1.0 - p * 0.6)
	stack.rotate_y(0.18)
