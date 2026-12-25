class_name CanabisPot
extends StaticBody3D

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
const POT_EMPTY := preload("res://assets/ProduceProducts/Canabis/Canabis_Pot_Empty.glb")
const POT_SOIL := preload("res://assets/ProduceProducts/Canabis/Canabis_Pot_Soil.glb")
const STAGE_SCENES: Array[PackedScene] = [
	preload("res://assets/ProduceProducts/Canabis/Canabis_Stage01.glb"),
	preload("res://assets/ProduceProducts/Canabis/Canabis_Stage02.glb"),
	preload("res://assets/ProduceProducts/Canabis/Canabis_Stage03.glb"),
	preload("res://assets/ProduceProducts/Canabis/Canabis_Stage04.glb"),
]
## Growth runs off the household clock, so a few checks a second are exact.
const GROWTH_TICK := 0.25

## In-game hours on the phone clock per grow stage. Skipping time
## in the debugger advances the plant the same amount.
@export_range(0.1, 72.0, 0.1, "or_greater", "suffix:h") var hours_per_stage: float = 5.0

@export_group("Starting State")
## Soil already in the pot. Leave off for pots the player builds; turn on for
## pots placed by hand in a level (grow rooms).
@export var has_soil: bool = false
## A plant is growing. Needs [member has_soil].
@export var has_seed: bool = false
## Growth stage of the plant: 0 = just planted (nothing visible yet),
## 1-3 = growing, 4 = fully grown and ready to harvest. Only used with
## [member has_seed].
@export_range(0, 4, 1) var stage: int = 0
## Water in the pot, 0-100. A stage-4 plant does not need any.
@export_range(0.0, 100.0, 1.0, "suffix:%") var water: float = 0.0
## Progress toward the next stage, in household-clock days (see GameState.clock).
var stage_time: float = 0.0
var _last_clock: float = -1.0
## State authored in the editor, so a new game can restore it.
var _authored: Dictionary = {}

var _visual: Node3D
var _pot_empty: Node3D
var _pot_soil: Node3D
var _plant: Node3D
var _plant_point: Marker3D
var _interact: Interactable
## A second use shape over the pot, around the plant showing ([method _sync_plant_shape]):
## the plant has no body, so aiming at its leaves (E, LMB, build mode's move
## and destroy) used to miss the pot and hit whatever stood behind it.
var _plant_shape: CollisionShape3D
## Stage (1-4) -> that plant model's box in pot space, measured once.
static var _plant_boxes: Dictionary = {}
var _stage_nodes: Array[Node3D] = []
var _watering: Dictionary = {}
var _growth_wait := randf() * GROWTH_TICK


func _ready() -> void:
	add_to_group(PlacedProp.GROUP)
	add_to_group(CanabisIds.GROUP_POT)
	set_meta(&"prop_item_id", CanabisIds.POT)
	collision_layer = 16
	collision_mask = 0
	_ensure_collision()
	_build_visuals()
	_build_interact()
	# The editor-set values are still untouched here: keep them for
	# reset_for_new_game before any save state overwrites them.
	stage = clampi(stage, 0, CanabisIds.STAGE_MAX)
	if has_seed and not has_soil:
		has_soil = true
	_authored = to_save_state()
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	_refresh_visuals()
	set_physics_process(true)


func _ensure_collision() -> void:
	if get_node_or_null("Shape") != null:
		return
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var box := BoxShape3D.new()
	box.size = Vector3(0.42, 0.46, 0.42)
	col.shape = box
	col.position.y = 0.23
	add_child(col)


func _build_visuals() -> void:
	_visual = get_node_or_null("Visual") as Node3D
	if _visual == null:
		_visual = Node3D.new()
		_visual.name = "Visual"
		add_child(_visual)
	_pot_empty = _instance_model("PotEmpty", POT_EMPTY, _visual)
	_pot_soil = _instance_model("PotSoil", POT_SOIL, _visual)
	_plant_point = get_node_or_null("PlantPoint") as Marker3D
	if _plant_point == null:
		_plant_point = Marker3D.new()
		_plant_point.name = "PlantPoint"
		_plant_point.position = Vector3(0.0, 0.28, 0.0)
		add_child(_plant_point)
	_plant = _plant_point
	_stage_nodes.clear()
	for i in STAGE_SCENES.size():
		_stage_nodes.append(_instance_model("Stage_%d" % (i + 1), STAGE_SCENES[i], _plant_point))


func _instance_model(node_name: String, packed: PackedScene, parent: Node3D) -> Node3D:
	var existing := parent.get_node_or_null(node_name) as Node3D
	if existing != null:
		return existing
	if packed == null:
		return null
	var node := packed.instantiate() as Node3D
	node.name = node_name
	parent.add_child(node)
	return node


func _build_interact() -> void:
	_interact = get_node_or_null("Interactable") as Interactable
	if _interact == null:
		_interact = Interactable.new()
		_interact.name = "Interactable"
		add_child(_interact)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.5, 0.62, 0.5)
		col.shape = box
		col.position.y = 0.28
		_interact.add_child(col)
	_plant_shape = _interact.get_node_or_null(^"PlantShape") as CollisionShape3D
	if _plant_shape == null:
		_plant_shape = CollisionShape3D.new()
		_plant_shape.name = "PlantShape"
		_plant_shape.shape = BoxShape3D.new()
		_plant_shape.disabled = true
		_interact.add_child(_plant_shape)
	_interact.display_name = "Cannabis Pot"
	_interact.verb = "Harvest"
	_interact.max_distance = 2.8
	_interact.visual_root_path = ^"../Visual"
	_interact.prompt_provider = prompt_text
	if not _interact.interacted.is_connected(_on_interacted):
		_interact.interacted.connect(_on_interacted)
	_interact.refresh_visuals()


func readout_title() -> String:
	return "CANNABIS POT"


func readout_text() -> String:
	return "Water %d%%" % int(round(water))


func status_text() -> String:
	if not has_soil:
		return "Needs Soil"
	if not has_seed:
		return "Needs Seed"
	if stage >= CanabisIds.STAGE_MAX:
		return "Ready to harvest"
	if water < CanabisIds.WATER_PER_STAGE:
		return "Needs Water"
	if not is_lit():
		return "Needs Light"
	return "Growing"


func status_color() -> Color:
	if stage >= CanabisIds.STAGE_MAX:
		return UITheme.GOOD
	if has_soil and has_seed and water >= CanabisIds.WATER_PER_STAGE and is_lit():
		return UITheme.GOOD
	return UITheme.ERROR


func prompt_text(_player: Node) -> String:
	if can_harvest():
		return "Harvest plant"
	return "Cannabis pot"


func can_harvest() -> bool:
	return stage >= CanabisIds.STAGE_MAX


func is_lit() -> bool:
	if not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group(CanabisIds.GROUP_LIGHT):
		if node.has_method("covers_pot") and bool(node.call("covers_pot", self)):
			return true
	return false


func _stage_need() -> float:
	return CanabisIds.hours_to_clock(hours_per_stage)


func _clock_now() -> float:
	if GameState == null:
		return 0.0
	return GameState.clock()


func _physics_process(delta: float) -> void:
	if not NetUtil.is_server(self):
		return
	_tick_watering(delta)
	_growth_wait -= delta
	if _growth_wait > 0.0:
		return
	_growth_wait = GROWTH_TICK
	_tick_growth()


func _tick_watering(delta: float) -> void:
	if _watering.is_empty():
		return
	var dirty := false
	var peers: Array = _watering.keys()
	for peer: Variant in peers:
		var player := NetUtil.player_for_peer(int(peer))
		if player == null or not _can_water(player):
			_watering.erase(peer)
			continue
		# Water runs once the can is tipped ([method FpGrips.pour_flow_delay]).
		if Time.get_ticks_msec() < int(_watering[peer]):
			continue
		var fill := CanabisIds.WATER_PER_SEC * delta
		var room := 100.0 - water
		if room <= 0.001:
			continue
		var have := _jerry_water(player)
		if have <= 0.001:
			_tell(player, "Jerry can is empty.")
			_watering.erase(peer)
			continue
		var can_take := have * CanabisIds.POTS_PER_CAN
		var add := minf(fill, minf(room, can_take))
		if add <= 0.0:
			continue
		water = clampf(water + add, 0.0, 100.0)
		var drain := add / CanabisIds.POTS_PER_CAN
		_set_jerry_water(player, have - drain)
		dirty = true
	if dirty:
		_broadcast()


func _tick_growth() -> void:
	var now := _clock_now()
	if _last_clock < 0.0:
		_last_clock = now
		return
	var dt := now - _last_clock
	_last_clock = now
	if dt <= 0.0:
		return
	if not has_soil or not has_seed or stage >= CanabisIds.STAGE_MAX:
		return
	if water < CanabisIds.WATER_PER_STAGE or not is_lit():
		return
	stage_time += dt
	var need := _stage_need()
	var grown := false
	while stage < CanabisIds.STAGE_MAX and stage_time >= need:
		if water < CanabisIds.WATER_PER_STAGE:
			break
		stage_time -= need
		stage += 1
		water = maxf(water - CanabisIds.WATER_PER_STAGE, 0.0)
		grown = true
	if grown:
		if stage >= CanabisIds.STAGE_MAX:
			stage_time = 0.0
		_broadcast("grow")


func _on_interacted(player: Node) -> void:
	var p := player as Player
	if p == null or not can_harvest():
		return
	if NetUtil.is_server(self):
		server_harvest(p)
	else:
		rpc_id(1, &"rpc_harvest")


@rpc("any_peer", "call_remote", "reliable")
func rpc_add_soil() -> void:
	if not NetUtil.is_server(self):
		return
	server_add_soil(_sender_player())


@rpc("any_peer", "call_remote", "reliable")
func rpc_add_seed() -> void:
	if not NetUtil.is_server(self):
		return
	server_add_seed(_sender_player())


@rpc("any_peer", "call_remote", "reliable")
func rpc_set_watering(on: bool) -> void:
	if not NetUtil.is_server(self):
		return
	server_set_watering(_sender_player(), on)


@rpc("any_peer", "call_remote", "reliable")
func rpc_harvest() -> void:
	if not NetUtil.is_server(self):
		return
	server_harvest(_sender_player())


func server_add_soil(player: Player) -> void:
	if player == null:
		return
	if has_soil:
		_tell(player, "Already has soil.")
		return
	if not _holding(player, CanabisIds.SOIL):
		return
	if not player.inventory.remove(CanabisIds.SOIL, 1):
		return
	has_soil = true
	_broadcast("soil")


func server_add_seed(player: Player) -> void:
	if player == null:
		return
	if not has_soil:
		_tell(player, "Needs soil first.")
		return
	if has_seed:
		_tell(player, "Already planted.")
		return
	if not _holding(player, CanabisIds.SEED):
		return
	if not player.inventory.remove(CanabisIds.SEED, 1):
		return
	has_seed = true
	stage = 0
	stage_time = 0.0
	_last_clock = _clock_now()
	_broadcast("seed")


func server_set_watering(player: Player, on: bool) -> void:
	if player == null:
		return
	if on:
		if not _can_water(player):
			return
		if not _watering.has(player.peer_id):
			_watering[player.peer_id] = Time.get_ticks_msec() + int(FpGrips.pour_flow_delay() * 1000.0)
	else:
		_watering.erase(player.peer_id)


func server_harvest(player: Player) -> void:
	if player == null or not can_harvest():
		return
	# Straight into the bag, flying out of the plant to the grower on every
	# peer. A full bag leaves the plant standing in the pot ("Pockets full."):
	# a harvest dropped beside the pot could fall where nobody reaches it or
	# despawn, and players lost it.
	if player.inventory == null or player.inventory.space_for(CanabisIds.GROWN, 1) < 1:
		player._toast_owner("Pockets full.", UIManager.ToastKind.WARN)
		return
	var plant := (_plant_point.global_position if _plant_point != null else global_position) \
		+ global_basis.y * 0.35
	if player.inventory.add(CanabisIds.GROWN, 1, {}, true) > 0:
		player._toast_owner("Pockets full.", UIManager.ToastKind.WARN)
		return
	player.server_item_fly(CanabisIds.GROWN, plant)
	QuestLog.note_event(&"weed_harvested")
	has_seed = false
	stage = 0
	stage_time = 0.0
	water = 0.0
	_last_clock = _clock_now()
	_broadcast("harvest")


## Host: a sprinkler frame over the pot pours [param amount] into it (the same
## water a can pours). Sent to every peer only when it changed. False when the
## pot was already full.
func server_add_water(amount: float) -> bool:
	if not NetUtil.is_server(self) or amount <= 0.0 or water >= 99.95:
		return false
	water = clampf(water + amount, 0.0, 100.0)
	_broadcast()
	return true


## RMB pick-up ([method BuildController.server_quick_pickup]): a growing plant
## would be lost, so the pot stays until it is harvested.
func quick_pickup_block() -> String:
	return "Harvest the plant first." if has_seed else ""


## RMB pick-up: the soil comes back as a bag of soil with the pot.
func quick_pickup_refund() -> Dictionary:
	return {CanabisIds.SOIL: 1} if has_soil and not has_seed else {}


## Called on hand-placed pots when a fresh game starts.
func reset_for_new_game() -> void:
	_watering.clear()
	if _authored.is_empty():
		return
	apply_save_state(_authored)


func to_save_state() -> Dictionary:
	return {
		"has_soil": has_soil,
		"has_seed": has_seed,
		"water": water,
		"stage": stage,
		"stage_clock": stage_time,
		"hours_per_stage": hours_per_stage,
	}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row := data as Dictionary
	has_soil = bool(row.get("has_soil", has_soil))
	has_seed = bool(row.get("has_seed", has_seed))
	water = clampf(float(row.get("water", water)), 0.0, 100.0)
	stage = clampi(int(row.get("stage", stage)), 0, CanabisIds.STAGE_MAX)
	if row.has("hours_per_stage"):
		hours_per_stage = maxf(float(row.get("hours_per_stage", hours_per_stage)), 0.1)
	elif row.has("minutes_per_stage"):
		hours_per_stage = maxf(float(row.get("minutes_per_stage", 0.0)) / 60.0, 0.1)
	if row.has("stage_clock"):
		stage_time = maxf(float(row.get("stage_clock", 0.0)), 0.0)
	else:
		# Old saves stored leftover real seconds.
		stage_time = maxf(float(row.get("stage_time", 0.0)), 0.0) / GameState.DAY_LENGTH_SECONDS
	_last_clock = -1.0
	_refresh_visuals()


func _broadcast(fx: String = "") -> void:
	if not NetUtil.is_server(self):
		return
	_refresh_visuals()
	if fx != "":
		_play_fx(fx)
	if multiplayer.multiplayer_peer == null:
		return
	_rpc_apply.rpc(to_save_state(), fx)


@rpc("authority", "call_remote", "reliable")
func _rpc_apply(data: Dictionary, fx: String) -> void:
	if not NetUtil.from_server(self):
		return
	apply_save_state(data)
	if fx != "":
		_play_fx(fx)


func _refresh_visuals() -> void:
	_show_contents(has_soil, has_seed, stage)
	_sync_plant_shape()
	if _interact != null:
		_interact.enabled = true
		_interact.punch_on_interact = can_harvest()
		_sync_interact_prompt()
		_interact.refresh_visuals()


## Soil and the plant at [param plant_stage] show (or not) on this pot's models.
func _show_contents(soil: bool, seeded: bool, plant_stage: int) -> void:
	if _pot_empty != null:
		_pot_empty.visible = not soil
	if _pot_soil != null:
		_pot_soil.visible = soil
	for i in _stage_nodes.size():
		var node := _stage_nodes[i]
		if node != null:
			node.visible = seeded and plant_stage == (i + 1)


## The plant's use shape fits the stage showing; off with no plant (stage 0
## shows nothing yet).
func _sync_plant_shape() -> void:
	if _plant_shape == null:
		return
	var box := _plant_box(stage) if has_seed else AABB()
	_plant_shape.disabled = not box.has_volume()
	if box.has_volume():
		(_plant_shape.shape as BoxShape3D).size = box.size
		_plant_shape.position = box.get_center()


## Stage [param plant_stage]'s plant in pot space: from the plant point up to
## the top of its leaves, about half their spread wide (a pot's width at
## least), so the aim takes the stem and the leaves near it, not the air
## between them. Empty for no stage.
func _plant_box(plant_stage: int) -> AABB:
	var i := plant_stage - 1
	if i < 0 or i >= _stage_nodes.size() or _stage_nodes[i] == null:
		return AABB()
	if _plant_boxes.has(plant_stage):
		return _plant_boxes[plant_stage]
	var bounds := AABB()
	var first := true
	for node: Node in _stage_nodes[i].find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var walk: Node = mesh
		while walk != null and walk != self:
			if walk is Node3D:
				xf = (walk as Node3D).transform * xf
			walk = walk.get_parent()
		var part := xf * mesh.get_aabb()
		bounds = part if first else bounds.merge(part)
		first = false
	var out := AABB()
	if not first:
		var base := _plant_point.position.y if _plant_point != null else bounds.position.y
		var top := bounds.end.y
		if top > base + 0.05:
			var mid := bounds.get_center()
			var wide := Vector2(maxf(bounds.size.x * 0.5, 0.42), maxf(bounds.size.z * 0.5, 0.42))
			out = AABB(Vector3(mid.x - wide.x * 0.5, base, mid.z - wide.y * 0.5),
				Vector3(wide.x, top - base, wide.y))
	_plant_boxes[plant_stage] = out
	return out


## Build mode moving this pot ([method BuildController.begin_move]): its ghost
## (a fresh pot) shows the soil and the plant that move with it, so the move
## does not look like it empties the pot. Looks only: the ghost's own state
## stays empty.
func dress_move_ghost(ghost: Node) -> void:
	var twin := ghost as CanabisPot
	if twin != null:
		twin._show_contents(has_soil, has_seed, stage)


func _sync_interact_prompt() -> void:
	if _interact == null:
		return
	if can_harvest():
		_interact.verb = "Harvest"
		_interact.prompt_key = "E"
	elif _needs_fill():
		_interact.verb = "Use"
		_interact.prompt_key = "LMB"
	else:
		_interact.verb = "Use"
		_interact.prompt_key = ""


func _needs_fill() -> bool:
	return not has_soil or not has_seed or water < CanabisIds.WATER_PER_STAGE


func _play_fx(kind: String) -> void:
	match kind:
		"soil":
			CanabisFx.soil(self)
		"seed", "grow", "harvest":
			CanabisFx.grow(self)
		_:
			CanabisFx.punch(self)


func _holding(player: Player, id: StringName) -> bool:
	return player.inventory != null and player.inventory.selected_item_id() == id \
		and not player.is_weapon_holstered()


## A client's request counts within this of the pot (the prompt reaches about
## 3.4 m; slack for lag and a moving sender).
const RPC_REACH := 5.0


func _can_water(player: Player) -> bool:
	if player == null or not _holding(player, CanabisIds.JERRY):
		return false
	return player.global_position.distance_to(global_position) <= 3.4


func _jerry_water(player: Player) -> float:
	var row := player.inventory.get_slot(player.inventory.selected_index)
	return WaterCan.level_of(row) if WaterCan.is_can(row) else 0.0


func _set_jerry_water(player: Player, amount: float) -> void:
	WaterCan.set_level(player.inventory, player.inventory.selected_index, amount)


func _tell(player: Player, text: String) -> void:
	if player == null:
		return
	if player.is_local:
		UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)
	elif player.peer_id != NetUtil.SERVER_ID:
		_rpc_toast.rpc_id(player.peer_id, text)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)


## The player behind the current RPC, or null when it is not at this pot (a
## changed client could soil, seed, water and harvest every pot on the map).
func _sender_player() -> Player:
	var player := NetUtil.player_for_peer(multiplayer.get_remote_sender_id())
	if player == null or player.is_dead() \
			or player.global_position.distance_to(global_position) > RPC_REACH:
		return null
	return player
