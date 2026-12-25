extends Node

## Autoload: Dev
##
## Cheats and diagnostics for development. Every action is executed on the
## server; clients route through a request RPC that is refused when
## [member cheats_enabled] is off.
##
## Ship builds should set cheats_enabled = false (see _ready).

signal noclip_changed(active: bool)
signal cheat_flags_changed

## Per-player switches the debug menu flips on the server copy too.
const CHEAT_FLAGS: Array[StringName] = [&"dev_immortal", &"dev_unlimited_ammo"]

var cheats_enabled: bool = true
var speed_multiplier: float = 1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Cheats stay on in editor / debug builds, off in an exported release.
	cheats_enabled = OS.is_debug_build()
	GameConfig.debug_tools_changed.connect(_on_debug_tools_changed)


## F3 opens the debug window only with Settings "Debug Tools" on
## ([method GameConfig.debug_tools_on]).
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"debug_menu") and GameConfig.debug_tools_on() and UIManager.has_window(&"debug"):
		UIManager.toggle(&"debug")
		get_viewport().set_input_as_handled()


## Switching Debug Tools off closes an open debug window.
func _on_debug_tools_changed(_on: bool) -> void:
	if not GameConfig.debug_tools_on():
		UIManager.close(&"debug")


func _local_player() -> Player:
	return get_tree().get_first_node_in_group(&"local_player") as Player


func _request(action: StringName, args: Array = []) -> void:
	if not cheats_enabled:
		UIManager.toast("Cheats are disabled.", UIManager.ToastKind.ERROR)
		return
	if NetUtil.is_server(self):
		_execute(action, args, 1)
	else:
		_rpc_request.rpc_id(1, action, args)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request(action: StringName, args: Array) -> void:
	if not NetUtil.is_server(self) or not cheats_enabled:
		return
	_execute(action, args, multiplayer.get_remote_sender_id())


func _execute(action: StringName, args: Array, peer: int) -> void:
	var player := NetUtil.player_for_peer(peer)
	match action:
		&"money":
			GameState.add_money(int(args[0]), player, false)
		&"bank":
			GameState.bank_add(int(args[0]), false)
		&"item":
			if player != null:
				var leftover := player.inventory.add(StringName(args[0]), int(args[1]))
				if leftover > 0 and WorldRuntime.current != null:
					WorldRuntime.spawn_pickup(StringName(args[0]), leftover,
						player.global_position + Vector3.UP)
		&"fill_needs":
			if player != null:
				player.hunger = 100.0
				player._push_stats()
		&"heal":
			if player != null:
				player.debug_heal()
		&"npc":
			var director := _director()
			if director != null and player != null:
				for i in int(args[1]):
					director.spawn_in_front_of(player, StringName(args[0]))
		&"clear_npcs":
			for node: Node in get_tree().get_nodes_in_group(Npc.GROUP):
				var npc := node as Npc
				if npc != null and npc.is_pinned():
					continue
				node.queue_free()
		&"clear_pickups":
			for node: Node in get_tree().get_nodes_in_group(ItemPickup.GROUP):
				node.queue_free()
		&"clear_traffic":
			_clear_traffic()
		&"advance_day":
			GameState.time_of_day = 0.99
		&"set_time":
			GameState.time_of_day = clampf(float(args[0]), 0.0, 0.999)
			GameState._push_state()
		&"set_tier":
			GameState.tier = clampi(int(args[0]), 0, GameState.PERKS.size() - 1)
			GameState.bill_index = GameState.tier
			GameState.tier_changed.emit(GameState.tier)
			GameState._push_state()
		&"pay_bill":
			GameState.try_pay_bill(player)
		&"vehicle":
			_spawn_vehicle_in_front(player, String(args[0]))
		&"toggle_director":
			var d := _director()
			if d != null:
				d.enabled = not d.enabled
		&"respect":
			Gangs.add_respect(StringName(args[0]), int(args[1]))
		&"unlock_missions":
			Unlocks.dev_unlock_missions()
			UIManager.toast("Every mission and heist is unlocked.", UIManager.ToastKind.INFO, 1.8)
		&"wipe_save":
			SaveGame.wipe()
		&"start_quest":
			QuestLog.start_quest(StringName(args[0]))
		&"player_flag":
			if player != null and CHEAT_FLAGS.has(StringName(args[0])):
				player.set(StringName(args[0]), bool(args[1]))
		&"world_event":
			if player != null and WorldEvents != null:
				WorldEvents.dev_trigger(StringName(args[0]), player)
		&"weather":
			Weather.server_force(int(args[0]))


func _spawn_vehicle_in_front(player: Player, scene_path: String) -> void:
	if player == null or WorldRuntime.current == null or scene_path.is_empty():
		return
	var along := player.aim_direction()
	along.y = 0.0
	if along.length_squared() < 0.0001:
		along = -player.global_basis.z
		along.y = 0.0
	if along.length_squared() < 0.0001:
		along = Vector3(0.0, 0.0, -1.0)
	along = along.normalized()
	var at := player.global_position + along * 8.0
	at.y = player.global_position.y
	var yaw := atan2(along.x, along.z)
	var car := WorldRuntime.spawn_saved_vehicle(scene_path, at, yaw, -1, {"unlocked": true})
	if car is Vehicle:
		(car as Vehicle).call_deferred("_face_along", along)


func _clear_traffic() -> void:
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car == null:
			continue
		if car.is_occupied():
			var rider := NetUtil.player_for_peer(car.net_driver)
			if rider != null:
				car.request_exit(rider)
		car.queue_free()


func _director() -> NpcDirector:
	if WorldRuntime.current == null:
		return null
	return WorldRuntime.current.director


# --------------------------------------------------------------------------
# Public cheat API, called by the debug window
# --------------------------------------------------------------------------

func give_money(amount: int) -> void:
	_request(&"money", [amount])
	UIManager.toast("+%s" % GameState.format_money(amount), UIManager.ToastKind.GOOD, 1.4)


func give_bank(amount: int) -> void:
	_request(&"bank", [amount])
	UIManager.toast("Bank +%s" % GameState.format_money(amount), UIManager.ToastKind.GOOD, 1.4)


func give_item(id: StringName, count: int) -> void:
	_request(&"item", [id, count])
	UIManager.toast("Spawned %d %s" % [count, ItemDB.display_name(id)],
		UIManager.ToastKind.GOOD, 1.4)


func fill_needs() -> void:
	_request(&"fill_needs")


func heal() -> void:
	_request(&"heal")


func spawn_npcs(archetype: StringName, count: int) -> void:
	_request(&"npc", [archetype, count])


## Starts a [WorldEventCatalog] row on this player now (the robber...),
## skipping its story gate and clocks.
func trigger_world_event(id: StringName) -> void:
	_request(&"world_event", [id])


func spawn_vehicle(scene_path: String) -> void:
	_request(&"vehicle", [scene_path])
	UIManager.toast("Spawned unlocked vehicle", UIManager.ToastKind.GOOD, 1.4)


func clear_npcs() -> void:
	_request(&"clear_npcs")


func clear_pickups() -> void:
	_request(&"clear_pickups")


func clear_traffic() -> void:
	_request(&"clear_traffic")
	UIManager.toast("Cleared traffic", UIManager.ToastKind.GOOD, 1.2)


## Today's weather ([enum Weather.State]): the host sets it for everyone.
func set_weather(state: int) -> void:
	_request(&"weather", [state])


func advance_day() -> void:
	_request(&"advance_day")


func set_time_of_day(t: float) -> void:
	_request(&"set_time", [clampf(t, 0.0, 0.999)])


func set_tier(tier: int) -> void:
	_request(&"set_tier", [tier])


func pay_bill() -> void:
	GameState.request_pay_bill()


func toggle_director() -> void:
	_request(&"toggle_director")


## Moves household respect with a gang. The toast comes from [Gangs] itself,
## on every peer, so nothing is printed here.
func give_respect(gang: StringName, delta: int) -> void:
	_request(&"respect", [gang, delta])


## Debug > Unlock All Missions: every ranked Mission Planner job opens at
## once, whatever the Kastel rank ([method Unlocks.dev_unlock_missions]; saved
## and replicated with the household's unlocks, no UNLOCKED cards).
func unlock_missions() -> void:
	_request(&"unlock_missions")


## Local-only: movement speed is simulated by the owning client anyway.
func set_speed_multiplier(value: float) -> void:
	speed_multiplier = clampf(value, 0.25, 8.0)
	var p := _local_player()
	if p != null:
		p.dev_speed_multiplier = speed_multiplier


func toggle_noclip() -> void:
	var p := _local_player()
	if p == null:
		return
	p.noclip = not p.noclip
	p.collider.disabled = p.noclip
	noclip_changed.emit(p.noclip)
	UIManager.toast("Noclip " + ("ON" if p.noclip else "off"),
		UIManager.ToastKind.WARN if p.noclip else UIManager.ToastKind.INFO, 1.4)


func toggle_immortal() -> void:
	_toggle_player_flag(&"dev_immortal", "Immortal")


func toggle_unlimited_ammo() -> void:
	_toggle_player_flag(&"dev_unlimited_ammo", "Unlimited ammo")


## The owning client predicts shots, the server applies damage and spends
## rounds: both copies of the local player get the flag.
func _toggle_player_flag(flag: StringName, label: String) -> void:
	var p := _local_player()
	if p == null:
		return
	if not cheats_enabled:
		UIManager.toast("Cheats are disabled.", UIManager.ToastKind.ERROR)
		return
	var on := not bool(p.get(flag))
	p.set(flag, on)
	_request(&"player_flag", [String(flag), on])
	cheat_flags_changed.emit()
	UIManager.toast("%s %s" % [label, "ON" if on else "off"],
		UIManager.ToastKind.WARN if on else UIManager.ToastKind.INFO, 1.4)


func teleport_to_spawn() -> void:
	var p := _local_player()
	if p == null or WorldRuntime.current == null:
		return
	p.teleport(WorldRuntime.current.default_spawn_position())


func wipe_save() -> void:
	_request(&"wipe_save")
	UIManager.toast("Household wiped. Starting a new game.", UIManager.ToastKind.WARN, 2.2)


func start_quest(quest_id: StringName) -> void:
	_request(&"start_quest", [quest_id])
	var title := ""
	for quest: Dictionary in QuestCatalog.all_quests():
		if StringName(quest.get("id", &"")) == quest_id:
			title = String(quest.get("title", ""))
			break
	if title.is_empty():
		title = String(quest_id)
	UIManager.toast("Started %s" % title, UIManager.ToastKind.INFO, 1.6)


func reload_content() -> void:
	ItemDB.reload()
	UIManager.toast("Reloaded %d items / %d recipes" % [ItemDB.items.size(),
		ItemDB.recipes.size()], UIManager.ToastKind.INFO, 2.0)


func performance_report() -> String:
	var npcs := get_tree().get_nodes_in_group(Npc.GROUP).size()
	var props := get_tree().get_nodes_in_group(PlacedProp.GROUP).size()
	return "FPS %d | draw %d | NPCs %d | props %d | peers %d" % [
		int(Engine.get_frames_per_second()),
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		npcs, props, Net.player_count()]
