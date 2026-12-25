class_name CraftingTable
extends StaticBody3D

## The starter workstation. Two inputs in, one output out.
##
## The UI is opened locally by whoever interacted; crafting itself is validated
## and executed on the server. Adding more input slots later means changing
## RecipeData and the window, not this script.

signal craft_started(recipe_id: StringName, duration: float)
signal craft_finished(recipe_id: StringName)
signal output_changed(item_id: StringName, count: int)
signal craft_rejected(reason: String)

@export var station_id: StringName = &"crafting_table"
@export var refund_item_id: StringName = &"crafting_table_kit"
@export var station_label: String = "Crafting Bench"
## Empty = every recipe for [member station_id]. This bench lists only these.
@export var allowed_recipe_ids: PackedStringArray = PackedStringArray()
## When true, CRAFT dumps parts onto the desk instead of auto-finishing.
@export var uses_tabletop: bool = false
@export var smelt_animation: StringName = &"Animation"
## Local Y of the work surface, used to drag parts and aim the camera.
@export var surface_y: float = 0.95

@onready var interactable: Interactable = $Interactable

const CraftSessionScript := preload("res://scripts/props/craft_session.gd")
## Sfx id every peer hears at the bench as the press starts ([method _start_smelt]).
const SMELT_SOUND := &"crafting_table_craft"

var _active_recipe: RecipeData
var _timer: float = 0.0
var _duration: float = 0.0
var _crafter_peer: int = 0
var _craft_gen: int = 0
var _remote_busy: bool = false
var output_id: StringName = &""
var output_count: int = 0
var _output_peer: int = 0
var _layout_recipe: RecipeData
## How many times [member _layout_recipe] is being made at once (a batch).
var _layout_count := 1
var _session: Node
var _smelt_gen: int = 0


func _ready() -> void:
	add_to_group(&"placed_prop")
	add_to_group(&"crafting_station")
	set_meta(&"prop_item_id", refund_item_id)
	collision_layer = 16
	collision_mask = 0
	interactable.display_name = station_label
	interactable.verb = "Use"
	interactable.interacted.connect(_on_interacted)
	if uses_tabletop:
		_ensure_session()
	set_process(false)
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null:
		return
	# The interacting client already opened the menu in activate_local. This
	# path is the fallback for a remote peer whose local press never arrived.
	if p.is_local:
		_open_ui_local()
	else:
		_open_ui.rpc_id(p.peer_id)


@rpc("any_peer", "call_remote", "reliable")
func _open_ui() -> void:
	if not NetUtil.from_server(self):
		return
	_open_ui_local()


func _open_ui_local() -> void:
	var window := UIManager.find_window(&"crafting")
	if window == null:
		push_warning("CraftingTable: crafting window is not registered.")
		return
	if window.has_method("bind_station"):
		window.call("bind_station", self)
	else:
		window.set("station_path", get_path())
	UIManager.open(&"crafting")
	if uses_tabletop:
		var player := UIManager.local_player as Player
		if player != null:
			player.enter_craft_view(self)


## Host path: the server player interacts locally, so no RPC round trip.
func open_for_local_player() -> void:
	_open_ui_local()


# --------------------------------------------------------------------------
# Crafting
# --------------------------------------------------------------------------

## [param count] > 1 makes a batch on the tabletop: count times the parts,
## count results ([method max_batch] caps it).
func request_craft(recipe_id: StringName, count: int = 1) -> String:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		var player := UIManager.local_player as Player
		if player != null:
			player.request_bench_craft(get_path(), recipe_id, count)
		else:
			_rpc_request_craft.rpc_id(1, recipe_id, count)
		return ""
	return _server_craft(recipe_id, _local_peer(), count)


func request_take() -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		var player := UIManager.local_player as Player
		if player != null:
			player.request_bench_take(get_path())
			return
		_rpc_request_take.rpc_id(1)
		return
	_server_take(_local_peer())


func request_smelt() -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		# The parts are dragged on this machine only (CraftSession is local), so
		# the plate is checked here; the server cannot see where they went.
		var why := _client_smelt_block()
		if why != "":
			if why != "busy":
				craft_rejected.emit(why)
				UIManager.toast(why, UIManager.ToastKind.ERROR)
			return
		var player := UIManager.local_player as Player
		if player != null:
			player.request_bench_smelt(get_path())
			return
		_rpc_request_smelt.rpc_id(1)
		return
	_server_smelt(_local_peer())


## Client: why a pad click must not go to the server ("busy" = smelting, say nothing).
func _client_smelt_block() -> String:
	if _layout_recipe == null:
		return "Nothing to smelt."
	if _session != null and bool(_session.get("_smelting")):
		return "busy"
	if has_pending_output():
		return "Grab the finished item first."
	if _session != null and _session.has_method("hopper_ready") \
			and not bool(_session.call("hopper_ready", _layout_recipe, _layout_count)):
		return "Put every part on the plate first."
	return ""


func request_refund() -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		var player := UIManager.local_player as Player
		if player != null:
			player.request_bench_refund(get_path())
			return
		_rpc_request_refund.rpc_id(1)
		return
	_server_refund(_local_peer())


func handle_craft_input(event: InputEvent) -> bool:
	if _session != null and _session.has_method("handle_input"):
		return bool(_session.call("handle_input", event))
	return false


func visible_recipes(tier: int = 99) -> Array[RecipeData]:
	var all := ItemDB.recipes_for_station(station_id, tier)
	var out: Array[RecipeData] = []
	if allowed_recipe_ids.is_empty():
		out = all
	else:
		var allowed: Dictionary = {}
		for id: String in allowed_recipe_ids:
			allowed[id] = true
		for recipe: RecipeData in all:
			if allowed.has(String(recipe.id)):
				out.append(recipe)
	if station_id == &"crafting_table":
		return _pin_recipe(out, &"lockpick")
	return out


func _pin_recipe(recipes: Array[RecipeData], id: StringName) -> Array[RecipeData]:
	var head: Array[RecipeData] = []
	var tail: Array[RecipeData] = []
	for recipe: RecipeData in recipes:
		if recipe.id == id:
			head.append(recipe)
		else:
			tail.append(recipe)
	head.append_array(tail)
	return head


func is_layout() -> bool:
	return _layout_recipe != null


## How many sets the bench is laid out for (1 when idle).
func layout_count() -> int:
	return _layout_count


## The biggest batch of [param recipe] this bench takes at once: what fits on
## the tabletop (CraftSession.fit_count); 1 on a timer bench.
func max_batch(recipe: RecipeData) -> int:
	if not uses_tabletop or recipe == null:
		return 1
	_ensure_session()
	if _session != null and _session.has_method("fit_count"):
		return maxi(1, int(_session.call("fit_count", recipe)))
	return 1


## [param recipe]'s inputs times [param count]: {id: count}.
static func batch_inputs(recipe: RecipeData, count: int) -> Dictionary:
	var out: Dictionary = {}
	if recipe == null:
		return out
	var inputs := recipe.get_all_inputs()
	for id: Variant in inputs:
		out[StringName(id)] = int(inputs[id]) * maxi(count, 1)
	return out


## How many times the bag covers [param recipe] (0: not once).
static func affordable(inventory: Inventory, recipe: RecipeData) -> int:
	if inventory == null or recipe == null:
		return 0
	var inputs := recipe.get_all_inputs()
	if inputs.is_empty():
		return 0
	var best := 1 << 30
	for id: Variant in inputs:
		var need := maxi(int(inputs[id]), 1)
		best = mini(best, inventory.count_of(StringName(id)) / need)
	return best


func layout_piece_count() -> int:
	if _session != null and _session.has_method("piece_count"):
		return int(_session.call("piece_count"))
	return 0


func force_parts_into_hopper() -> void:
	if _session != null and _session.has_method("drop_all_into_hopper"):
		_session.call("drop_all_into_hopper")


func end_local_session() -> void:
	if uses_tabletop:
		request_refund()
	var player := UIManager.local_player as Player
	if player != null:
		player.exit_craft_view()


func _local_peer() -> int:
	var local := UIManager.local_player as Player
	if local != null:
		return local.peer_id
	return 1


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_craft(recipe_id: StringName, count: int = 1) -> void:
	if multiplayer.is_server():
		_server_craft(recipe_id, multiplayer.get_remote_sender_id(), count)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_take() -> void:
	if multiplayer.is_server():
		_server_take(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_smelt() -> void:
	if multiplayer.is_server():
		_server_smelt(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_refund() -> void:
	if multiplayer.is_server():
		_server_refund(multiplayer.get_remote_sender_id())


func _server_craft(recipe_id: StringName, peer: int, count: int = 1) -> String:
	if has_meta(&"build_ghost") or process_mode == Node.PROCESS_MODE_DISABLED:
		return _fail(peer, "That's only a preview.")
	_release_abandoned()
	if _active_recipe != null or _layout_recipe != null:
		return _fail(peer, "The bench is busy.")
	if has_pending_output():
		return _fail(peer, "Grab the finished item first.")

	var recipe := ItemDB.get_recipe(recipe_id)
	if recipe == null:
		return _fail(peer, "Unknown recipe.")
	if not _recipe_fits(recipe):
		return _fail(peer, "This bench cannot make that.")
	if recipe.unlock_tier > GameState.tier:
		return _fail(peer, "Not unlocked yet.")

	var player := _find_player(peer)
	if player == null:
		return _fail(peer, "Nobody is at the bench.")

	# A batch only on the tabletop, and only as many as fit on it.
	var times := 1
	if uses_tabletop and count > 1:
		times = mini(count, max_batch(recipe))
	var inputs := batch_inputs(recipe, times)
	if not player.inventory.has_all(inputs):
		return _fail(peer, "Missing materials.")

	player.inventory.consume_all(inputs)
	if uses_tabletop:
		_begin_layout(recipe, peer, times)
	else:
		_begin_craft(recipe, peer)
	return ""


func _begin_layout(recipe: RecipeData, peer: int, count: int = 1) -> void:
	_ensure_session()
	_layout_recipe = recipe
	_layout_count = maxi(count, 1)
	_crafter_peer = peer
	_remote_busy = true
	if _session != null and _session.has_method("spawn_layout"):
		_session.call("spawn_layout", recipe, _layout_count)
	Sfx.play_at(&"place", self, -12.0, 1.05)
	craft_started.emit(recipe.id, 0.0)
	_relay_craft(peer, "started", "", recipe.id, 0.0, &"", 0)
	_notify_layout.rpc(recipe.id, _layout_count)


func _server_smelt(peer: int) -> String:
	if _layout_recipe == null:
		return _fail(peer, "Nothing to smelt.")
	if peer != _crafter_peer and _crafter_peer != 0:
		return _fail(peer, "That's not yours.")
	# Impatient clicks while the press runs: nothing to say.
	if _session != null and _session.get("_smelting") == true:
		return ""
	if has_pending_output():
		return _fail(peer, "Grab the finished item first.")
	# The parts sit on the crafter's own machine (CraftSession is local), so
	# this copy of the plate only means something when the host is crafting.
	# A client checks its own plate before it asks (_client_smelt_block).
	var crafter := _find_player(peer)
	if (crafter == null or crafter.is_local) and _session != null \
			and _session.has_method("hopper_ready") \
			and not bool(_session.call("hopper_ready", _layout_recipe, _layout_count)):
		return _fail(peer, "Put every part on the plate first.")
	_start_smelt(true)
	if _has_remote_peers():
		_notify_smelt.rpc()
	return ""


## Plays the press on this machine; halfway the parts turn into the result.
## Only the server ([param authoritative]) sets the output that can be taken.
func _start_smelt(authoritative: bool) -> void:
	_ensure_session()
	var length := 1.0
	if _session != null and _session.has_method("play_smelt"):
		length = float(_session.call("play_smelt"))
	_smelt_gen += 1
	var gen := _smelt_gen
	var tree := get_tree()
	if tree != null:
		tree.create_timer(length * 0.5, true, false, true).timeout.connect(
			func() -> void:
				if gen != _smelt_gen:
					return
				if authoritative:
					_smelt_halfway()
				else:
					_smelt_visuals(_layout_recipe))
		tree.create_timer(length, true, false, true).timeout.connect(
			func() -> void:
				if gen == _smelt_gen and _session != null:
					_session.set("_smelting", false))
	Sfx.play_at(SMELT_SOUND, self, -4.0)


## Every peer: parts vanish, smoke, the result lands on the output marker.
func _smelt_visuals(recipe: RecipeData) -> void:
	if recipe == null or _session == null:
		return
	if _session.has_method("consume_parts"):
		_session.call("consume_parts")
	if _session.has_method("emit_smoke"):
		_session.call("emit_smoke")
	if _session.has_method("spawn_output"):
		_session.call("spawn_output", recipe, _layout_count)
	Sfx.play_at(&"craft_done", self, -6.0)


func _smelt_halfway() -> void:
	if _layout_recipe == null or _session == null:
		return
	var recipe := _layout_recipe
	_smelt_visuals(recipe)
	output_id = recipe.output_id
	output_count = recipe.output_count * _layout_count
	_output_peer = _crafter_peer
	craft_finished.emit(recipe.id)
	output_changed.emit(output_id, output_count)
	_report_crafted(recipe, _layout_count)
	_relay_craft(_crafter_peer, "finished", "", recipe.id, 0.0, output_id, output_count)
	_relay_craft(_crafter_peer, "output", "", recipe.id, 0.0, output_id, output_count)


func _server_refund(peer: int) -> void:
	if _layout_recipe == null:
		_clear_session_visuals()
		return
	# Every crafting window close asks for a refund: only the crafter's counts.
	if _crafter_peer != 0 and peer != _crafter_peer:
		return
	if has_pending_output():
		_server_take(peer)
		_clear_session_visuals()
		_layout_recipe = null
		_remote_busy = false
		return
	var recipe := _layout_recipe
	var player := _find_player(peer)
	if player != null:
		var inputs := batch_inputs(recipe, _layout_count)
		for id: Variant in inputs:
			var spill := player.inventory.add(StringName(id), int(inputs[id]))
			if spill > 0:
				WorldRuntime.spawn_pickup(StringName(id), spill,
					global_position + Vector3.UP * 1.1, Vector3.ZERO)
	_layout_recipe = null
	_layout_count = 1
	_remote_busy = false
	_crafter_peer = 0
	_smelt_gen += 1
	_clear_session_visuals()
	if _has_remote_peers():
		_notify_layout_ended.rpc()


## A crafter who left mid-job would keep the bench busy (and its result
## theirs) for good: drop what was on it at the bench and free it.
func _release_abandoned() -> void:
	if _active_recipe != null:
		return
	var left_by := _crafter_peer if _layout_recipe != null else _output_peer
	if left_by <= NetUtil.SERVER_ID or _find_player(left_by) != null:
		return
	var at := global_position + Vector3.UP * 1.1
	if has_pending_output():
		WorldRuntime.spawn_pickup(output_id, output_count, at, Vector3.ZERO)
	elif _layout_recipe != null:
		var inputs := batch_inputs(_layout_recipe, _layout_count)
		for id: Variant in inputs:
			WorldRuntime.spawn_pickup(StringName(id), int(inputs[id]), at, Vector3.ZERO)
	var had_layout := _layout_recipe != null
	output_id = &""
	output_count = 0
	_output_peer = 0
	output_changed.emit(&"", 0)
	_broadcast_output(&"", 0)
	if had_layout:
		_layout_recipe = null
		_layout_count = 1
		_remote_busy = false
		_crafter_peer = 0
		_smelt_gen += 1
		_clear_session_visuals()
		if _has_remote_peers():
			_notify_layout_ended.rpc()


## Client copy: the layout on this bench is over (taken, refunded, dropped).
func _end_layout_local() -> void:
	_layout_recipe = null
	_layout_count = 1
	_remote_busy = false
	_smelt_gen += 1
	_clear_session_visuals()


func _clear_session_visuals() -> void:
	if _session != null and _session.has_method("clear"):
		_session.call("clear")


func _ensure_session() -> void:
	if _session != null and is_instance_valid(_session):
		return
	_session = CraftSessionScript.new()
	add_child(_session)
	if _session.has_method("setup"):
		_session.call("setup", self)


func _begin_craft(recipe: RecipeData, peer: int) -> void:
	_active_recipe = recipe
	_remote_busy = true
	_crafter_peer = peer
	_duration = maxf(recipe.craft_time, 0.05)
	_timer = 0.0
	_craft_gen += 1
	var gen := _craft_gen
	set_process(true)
	var tree := get_tree()
	if tree != null:
		tree.create_timer(_duration, true, false, true).timeout.connect(
			func() -> void:
				if gen == _craft_gen:
					_complete_craft())
	Sfx.play_at(&"place", self, -12.0, 0.9)
	craft_started.emit(recipe.id, _duration)
	_relay_craft(peer, "started", "", recipe.id, _duration, &"", 0)
	_broadcast("_notify_started", [recipe.id, _duration])


func _recipe_fits(recipe: RecipeData) -> bool:
	var wanted := recipe.station
	if wanted == &"":
		wanted = &"crafting_table"
	if wanted != station_id:
		return false
	if allowed_recipe_ids.is_empty():
		return true
	return String(recipe.id) in allowed_recipe_ids


func _fail(peer: int, reason: String) -> String:
	craft_rejected.emit(reason)
	_relay_craft(peer, "rejected", reason, &"", 0.0, &"", 0)
	if peer <= 1:
		UIManager.toast(reason, UIManager.ToastKind.ERROR)
	return reason


func _process(delta: float) -> void:
	if _active_recipe == null and not _remote_busy:
		set_process(false)
		return
	_timer += delta
	if _active_recipe != null and _timer >= _duration:
		_complete_craft()


func _complete_craft() -> void:
	if _active_recipe == null:
		return
	var recipe := _active_recipe
	var peer := _crafter_peer
	_active_recipe = null
	_remote_busy = false
	_crafter_peer = 0
	_timer = _duration
	set_process(false)
	output_id = recipe.output_id
	output_count = recipe.output_count
	_output_peer = peer
	Sfx.play_at(&"craft_done", self, -6.0)
	craft_finished.emit(recipe.id)
	output_changed.emit(output_id, output_count)
	_report_crafted(recipe)
	_relay_craft(peer, "finished", "", recipe.id, 0.0, output_id, output_count)
	_relay_craft(peer, "output", "", recipe.id, 0.0, output_id, output_count)
	_broadcast("_notify_finished", [recipe.id, recipe.output_id, recipe.output_count])
	_broadcast("_notify_output", [output_id, output_count])


func _report_crafted(recipe: RecipeData, times: int = 1) -> void:
	if recipe == null:
		return
	var made := maxi(1, recipe.output_count) * maxi(times, 1)
	if Gangs != null:
		Gangs.report(&"item_crafted", {
			"item": recipe.output_id,
			"count": made,
			"peer": _output_peer,
		})
	if QuestLog != null:
		QuestLog.note_event(&"item_crafted", {
			"item": recipe.output_id,
			"count": made,
		})


func _server_take(peer: int) -> void:
	_release_abandoned()
	if not has_pending_output():
		_reject(peer, "Nothing to take.")
		return
	if _output_peer != 0 and peer != _output_peer:
		_reject(peer, "That's not yours.")
		return
	var player := _find_player(peer)
	if player == null:
		_reject(peer, "Nobody is at the bench.")
		return

	# A full bag: what fits goes in, the rest stays waiting on the bench as
	# its output (saved with it) and the crafter hears "Pockets full.". It
	# used to drop loose on the bench, where it could roll off or despawn.
	var left := WorldRuntime.give_item(player, output_id, output_count)
	if left > 0:
		if left < output_count:
			output_count = left
			output_changed.emit(output_id, output_count)
			_relay_craft(peer, "output", "", &"", 0.0, output_id, output_count)
			_broadcast_output(output_id, output_count)
		_reject(peer, "Pockets full.")
		return
	output_id = &""
	output_count = 0
	_output_peer = 0
	output_changed.emit(&"", 0)
	_relay_craft(peer, "output", "", &"", 0.0, &"", 0)
	_broadcast_output(&"", 0)
	_broadcast_taken()
	if uses_tabletop:
		_layout_recipe = null
		_layout_count = 1
		_remote_busy = false
		_clear_session_visuals()
	# The HUD pickup feed shows what went into the bag ([signal Inventory.item_added]).


func _find_player(peer: int) -> Player:
	var local := UIManager.local_player as Player
	var found := NetUtil.player_for_peer(peer)
	if found != null:
		return found
	if get_tree() != null:
		var named := get_tree().get_first_node_in_group(&"local_player") as Player
		if named != null and (named.peer_id == peer or peer <= 1):
			return named
	if local != null and (local.peer_id == peer or peer <= 1):
		return local
	return null


func _relay_craft(peer: int, kind: String, reason: String, recipe_id: StringName,
		duration: float, item_id: StringName, count: int) -> void:
	var player := _find_player(peer)
	if player == null or player.is_local:
		return
	player.push_bench_event(kind, reason, recipe_id, duration, item_id, count, get_path())


## Client copy of this bench: apply a result that arrived through the player.
func apply_net_event(kind: String, reason: String, recipe_id: StringName,
		duration: float, item_id: StringName, count: int) -> void:
	match kind:
		"started":
			_remote_busy = true
			_duration = maxf(duration, 0.05)
			_timer = 0.0
			set_process(true)
			craft_started.emit(recipe_id, _duration)
		"finished":
			_remote_busy = false
			_active_recipe = null
			set_process(false)
			craft_finished.emit(recipe_id)
		"output":
			output_id = item_id
			output_count = count
			if count <= 0:
				output_id = &""
			output_changed.emit(output_id, output_count)
		"rejected":
			_remote_busy = false
			set_process(false)
			craft_rejected.emit(reason)


func _has_remote_peers() -> bool:
	return multiplayer.multiplayer_peer != null and is_inside_tree() \
		and not multiplayer.get_peers().is_empty()


func _broadcast(method: String, args: Array) -> void:
	if not _has_remote_peers():
		return
	match method:
		"_notify_started":
			_notify_started.rpc(args[0], args[1])
		"_notify_finished":
			_notify_finished.rpc(args[0], args[1], args[2])
		"_notify_output":
			_notify_output.rpc(args[0], args[1])


func _broadcast_output(item_id: StringName, count: int) -> void:
	_broadcast("_notify_output", [item_id, count])


func _broadcast_taken() -> void:
	if _has_remote_peers():
		_notify_taken.rpc()


func _reject(peer: int, reason: String) -> void:
	if peer == 1:
		UIManager.toast(reason, UIManager.ToastKind.ERROR)
	else:
		_notify_rejected.rpc_id(peer, reason)


@rpc("any_peer", "call_remote", "reliable")
func _notify_started(recipe_id: StringName, duration: float) -> void:
	if not NetUtil.from_server(self):
		return
	_remote_busy = true
	_duration = duration
	_timer = 0.0
	set_process(true)
	Sfx.play_at(&"place", self, -12.0, 0.9)
	craft_started.emit(recipe_id, duration)


@rpc("any_peer", "call_remote", "reliable")
func _notify_finished(recipe_id: StringName, _output_id: StringName, _amount: int) -> void:
	if not NetUtil.from_server(self):
		return
	_remote_busy = false
	_active_recipe = null
	set_process(false)
	Sfx.play_at(&"craft_done", self, -6.0)
	craft_finished.emit(recipe_id)


@rpc("any_peer", "call_remote", "reliable")
func _notify_output(item_id: StringName, count: int) -> void:
	if not NetUtil.from_server(self):
		return
	output_id = item_id
	output_count = count
	output_changed.emit(item_id, count)


@rpc("any_peer", "call_remote", "reliable")
func _notify_taken() -> void:
	if not NetUtil.from_server(self):
		return
	if uses_tabletop:
		_end_layout_local()


## Every client: someone's parts were dumped on this bench. The crafter's
## window hears craft_started through its own "started" bench event; other
## windows on this bench must not drop into the tabletop.
@rpc("any_peer", "call_remote", "reliable")
func _notify_layout(recipe_id: StringName, count: int = 1) -> void:
	if not NetUtil.from_server(self):
		return
	_ensure_session()
	var recipe := ItemDB.get_recipe(recipe_id)
	_layout_recipe = recipe
	_layout_count = maxi(count, 1)
	_remote_busy = true
	if _session != null and recipe != null and _session.has_method("spawn_layout"):
		_session.call("spawn_layout", recipe, _layout_count)


## Every client: the server accepted the pad click, play the press here too.
@rpc("any_peer", "call_remote", "reliable")
func _notify_smelt() -> void:
	if not NetUtil.from_server(self) or _layout_recipe == null:
		return
	_start_smelt(false)


@rpc("any_peer", "call_remote", "reliable")
func _notify_layout_ended() -> void:
	if not NetUtil.from_server(self):
		return
	_end_layout_local()


@rpc("any_peer", "call_remote", "reliable")
func _notify_rejected(reason: String) -> void:
	if not NetUtil.from_server(self):
		return
	craft_rejected.emit(reason)
	UIManager.toast(reason, UIManager.ToastKind.ERROR)


func craft_progress() -> float:
	if _duration <= 0.0:
		return 0.0
	if _active_recipe == null and not _remote_busy:
		return 0.0
	return clampf(_timer / _duration, 0.0, 1.0)


func is_busy() -> bool:
	return _active_recipe != null or _remote_busy or _layout_recipe != null


func has_pending_output() -> bool:
	return output_count > 0 and output_id != &""


func to_save_state() -> Dictionary:
	return {
		"output_id": String(output_id),
		"output_count": output_count,
	}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row: Dictionary = data
	output_id = StringName(str(row.get("output_id", "")))
	output_count = int(row.get("output_count", 0))
	if output_count <= 0:
		output_id = &""
	output_changed.emit(output_id, output_count)


func reset_for_new_game() -> void:
	if multiplayer.multiplayer_peer != null and not multiplayer.is_server():
		return
	_craft_gen += 1
	_active_recipe = null
	_remote_busy = false
	_crafter_peer = 0
	_timer = 0.0
	_duration = 0.0
	output_id = &""
	output_count = 0
	_output_peer = 0
	_layout_recipe = null
	_layout_count = 1
	_smelt_gen += 1
	_clear_session_visuals()
	set_process(false)
	output_changed.emit(&"", 0)
	_broadcast_output(&"", 0)
