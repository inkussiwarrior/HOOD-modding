class_name WaterPump
extends StaticBody3D

## Electric water pump: a [CircuitNode] `PowerInlet` (load) wired to a fuse
## box like a grow light, and a `WaterPort` (kind `water`,
## [member CircuitNode.water_source]) for pipes to sprinklers. It pumps from
## its own tank: water flows only while the inlet has power and the tank has
## water ([method has_water]; [CircuitNet] floods water from here along the
## pipes). Holding out a water can, E on the pump pours the can into the tank
## ([method server_pour], partial pours fine); the sprinklers it feeds drain
## it ([method server_draw]) [constant SPRINKLER_GAIN] times slower than the
## same water poured on pots by hand. The tank level is host-owned, saved with
## the pump and sent to every peer as a whole percent when that changes
## (late joiners ask on spawn). Pumping, it hums (a looped motor clip,
## [constant HUM_SOUND]) and shakes a little on every peer that draws it (local
## only); unpowered or dry it is still. Aimed at, the HUD shows it like a pot:
## name, how it runs, "Water N%" ([method readout_text]), then the keys.

const ITEM_ID := &"water_pump"
const WATTS := 750
## The running loop (Sfx id, tools/gen_pump_hum.py) and how it carries:
## only right by the pump: full within about 1 m, soft at 3 m, gone past 4 m
## (inverse square fall-off, user call).
const HUM_SOUND := &"pump_hum"
## A sixth of the first loudness (-9.5 then -6 dB): the user found it too loud.
const HUM_DB := -19.5
const HUM_MAX_DB := -16.5
const HUM_UNIT := 1.2
const HUM_RANGE := 4.0
## The running shake: how far the model jitters (m) and how fast.
const SHAKE := 0.0035
const SHAKE_STEP := 0.03
## The tank holds one full water can ([constant WaterCan.FULL]).
const TANK_FULL := WaterCan.FULL
## How many times more pot water one can's worth of tank water gives through
## sprinklers than the same can poured on pots by hand ([constant
## CanabisIds.POTS_PER_CAN] pots a can): one can in the pump waters about 15
## pots from dry to full.
const SPRINKLER_GAIN := 5.0
## Pot water (the pot's 0-100 scale) one unit of tank water gives.
const POT_WATER_PER_TANK := CanabisIds.POTS_PER_CAN * SPRINKLER_GAIN
const POUR_DB := -8.0

var _live := false
## Water in the tank, 0-[constant TANK_FULL]. The host's exact level; clients
## hold the whole percent they were sent.
var _tank := 0.0
var _hum: AudioStreamPlayer3D
var _shake: Tween
var _model: Node3D
var _model_rest := Vector3.ZERO
var _use: Interactable


func _ready() -> void:
	collision_layer = 16
	collision_mask = 0
	_model = get_node_or_null(^"Model") as Node3D
	if _model != null:
		_model_rest = _model.position
	if has_meta(&"build_ghost"):
		return
	add_to_group(PlacedProp.GROUP)
	set_meta(&"prop_item_id", ITEM_ID)
	if has_meta(&"save_state"):
		apply_save_state(get_meta(&"save_state"))
	_bind_use()
	_apply_running()
	if multiplayer.multiplayer_peer != null and not NetUtil.is_server(self):
		_request_tank.call_deferred()


func power_inlet() -> CircuitNode:
	return get_node_or_null(^"PowerInlet") as CircuitNode


func water_port() -> CircuitNode:
	return get_node_or_null(^"WaterPort") as CircuitNode


## Fuse box readout ([method CircuitNet.load_stats]).
func watt_usage() -> int:
	return WATTS if _live else 0


## From the inlet ([method CircuitNode.apply_power]) on every peer.
func set_circuit_live(live: bool) -> void:
	if live == _live:
		return
	_live = live
	if is_inside_tree() and not has_meta(&"build_ghost"):
		_apply_running()


## The pump has power (water flows only with [method has_water] too).
func is_running() -> bool:
	return _live


## Live and the tank not empty: water goes out along the pipes.
func is_pumping() -> bool:
	return _live and has_water()


## The tank is not empty (every peer: the host's level, or the percent sent).
## [CircuitNet] floods water only from pumps that have some.
func has_water() -> bool:
	return tank_percent() > 0


## The tank level as a whole percent, 1 while any water is left.
func tank_percent() -> int:
	return clampi(ceili(_tank / TANK_FULL * 100.0 - 0.001), 0, 100)


func tank_level() -> float:
	return _tank


## HUD readout (the HUD finds it through its water port,
## [method CircuitNode.readout_host]), laid out like a pot's: the name, how
## it runs, the water, then [method prompt_text]'s keys.
func readout_title() -> String:
	return "WATER PUMP"


## How it runs, in a word or two (also after the name in the port's own
## one-line prompt, [method CircuitNode._prompt]).
func status_text() -> String:
	if not has_water():
		return "No water"
	return "Pumping" if _live else "No power"


func status_color() -> Color:
	return UITheme.GOOD if is_pumping() else UITheme.ERROR


## The tank level, worded like a pot's water ([method CanabisPot.readout_text]).
func readout_text() -> String:
	return "Water %d%%" % tank_percent()


## The key row under the readout: [E] Pour Water with a can that pours, else
## the port's plug keys ([method CircuitNode.action_prompt]), else the name.
func prompt_text(player: Node) -> String:
	if not CircuitNet.is_linking() and can_pour(player):
		return "Pour Water"
	var port := water_port()
	if port == null:
		return "Water Pump"
	return port.action_prompt(player)


## The hum is playing on this peer (for tests).
func is_humming() -> bool:
	return _hum != null and _hum.playing


## [param player] holds out a water can with water in it and the tank has room:
## E pours it in.
func can_pour(player: Node) -> bool:
	var p := player as Player
	var slot := WaterCan.held_slot(p)
	return slot >= 0 and _tank < TANK_FULL - 0.01 \
		and WaterCan.level_of(p.inventory.get_slot(slot)) > 0.001


## Host: [param player]'s held water can into the tank, as much as fits (the
## can keeps the rest). False when there was nothing to pour. Reach and sight
## are the interact's ([method InteractionController._execute]).
func server_pour(player: Player) -> bool:
	if not NetUtil.is_server(self) or player == null:
		return false
	var slot := WaterCan.held_slot(player)
	if slot < 0:
		return false
	var have := WaterCan.level_of(player.inventory.get_slot(slot))
	if have <= 0.001:
		_tell(player, "Jerry can is empty.")
		return false
	var room := TANK_FULL - _tank
	if room <= 0.01:
		_tell(player, "The pump's tank is full.")
		return false
	var moved := minf(have, room)
	WaterCan.set_level(player.inventory, slot, have - moved)
	_set_tank(_tank + moved)
	_play_pour()
	if multiplayer.multiplayer_peer != null:
		_rpc_pour.rpc()
	return true


## Host: a sprinkler fed by this pump pours [param pot_water] into a pot; the
## tank pays for it ([constant POT_WATER_PER_TANK] pot water per unit). Returns
## the pot water it could give (less when the tank runs dry).
func server_draw(pot_water: float) -> float:
	if not NetUtil.is_server(self) or pot_water <= 0.0:
		return 0.0
	var give := minf(pot_water, _tank * POT_WATER_PER_TANK)
	if give <= 0.0:
		return 0.0
	_set_tank(_tank - give / POT_WATER_PER_TANK)
	return give


## Host: the tank to [param amount]; every peer hears the whole percent when it
## changes, and the water floods again when the tank runs dry or fills.
func _set_tank(amount: float) -> void:
	var was := tank_percent()
	_tank = clampf(amount, 0.0, TANK_FULL)
	if _tank < 0.0005:
		_tank = 0.0
	var now := tank_percent()
	if now == was:
		return
	if multiplayer.multiplayer_peer != null and NetUtil.is_server(self):
		_rpc_tank.rpc(now)
	_tank_changed(was)


func _tank_changed(was_percent: int) -> void:
	if (was_percent > 0) != has_water():
		_apply_running()
		CircuitNet.refresh_water()


@rpc("authority", "call_remote", "reliable")
func _rpc_tank(percent: int) -> void:
	if not NetUtil.from_server(self):
		return
	var was := tank_percent()
	_tank = clampf(float(percent), 0.0, 100.0) / 100.0 * TANK_FULL
	if tank_percent() != was:
		_tank_changed(was)


func _request_tank() -> void:
	if is_inside_tree() and multiplayer.multiplayer_peer != null and not NetUtil.is_server(self):
		_rpc_tank_please.rpc_id(NetUtil.SERVER_ID)


## A client's copy just spawned (a late joiner, or a pump built while it was
## away): the host answers with the level.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_tank_please() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer > 0:
		_rpc_tank.rpc_id(peer, tank_percent())


@rpc("authority", "call_remote", "reliable")
func _rpc_pour() -> void:
	if not NetUtil.from_server(self):
		return
	_play_pour()


## The pour's punch and splash, on every peer.
func _play_pour() -> void:
	if _use != null:
		_use.pop()
	Sfx.play_at(&"fuel_pour", self, POUR_DB, randf_range(1.0, 1.1))


func _tell(player: Player, text: String) -> void:
	if player.is_local:
		UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)
	elif player.peer_id != NetUtil.SERVER_ID and multiplayer.multiplayer_peer != null:
		_rpc_toast.rpc_id(player.peer_id, text)


@rpc("authority", "call_remote", "reliable")
func _rpc_toast(text: String) -> void:
	if not NetUtil.from_server(self):
		return
	UIManager.toast(text, UIManager.ToastKind.WARN, 1.6)


func to_save_state() -> Dictionary:
	return {"tank": snappedf(_tank, 0.01)}


func apply_save_state(data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row := data as Dictionary
	# Pumps saved before the tank existed ran without one: they load full.
	var tank: Variant = row.get("tank", TANK_FULL)
	if typeof(tank) != TYPE_FLOAT and typeof(tank) != TYPE_INT:
		tank = 0.0
	var was := tank_percent()
	_tank = clampf(float(tank), 0.0, TANK_FULL)
	if is_inside_tree() and tank_percent() != was:
		_tank_changed(was)


## The port's use volume takes E for the pour: the key shows only while the
## held can can pour ([method can_pour]); the line says "Pour Water" then.
## Its own click and punch stay off (the pour plays its own on every peer).
func _bind_use() -> void:
	var port := water_port()
	_use = port.get_node_or_null(^"Interactable") as Interactable if port != null else null
	if _use == null:
		return
	_use.prompt_key = "E"
	_use.sound_on_interact = &""
	_use.punch_on_interact = false
	_use.visual_root_path = ^"../.."
	_use.info_provider = func(p: Node) -> bool:
		return CircuitNet.is_linking() or not can_pour(p)
	var circuit_prompt := _use.prompt_provider
	_use.prompt_provider = func(p: Node) -> String:
		if not CircuitNet.is_linking() and can_pour(p):
			return "  ".join(["Pour Water", readout_text()])
		return String(circuit_prompt.call(p)) if circuit_prompt.is_valid() else ""
	_use.interacted.connect(_on_used)


## Server, after the interact's reach and sight checks: E with a water can.
func _on_used(player: Node) -> void:
	var p := player as Player
	if p != null and WaterCan.held_slot(p) >= 0:
		server_pour(p)


func _apply_running() -> void:
	_set_hum(is_pumping())
	if DisplayServer.get_name() == "headless":
		return
	if is_pumping():
		_start_shake()
	else:
		if _shake != null:
			_shake.kill()
			_shake = null
		if _model != null:
			_model.position = _model_rest


## The motor loop on or off on this peer (the player is made on first use).
func _set_hum(on: bool) -> void:
	if not on:
		if _hum != null:
			_hum.stop()
		return
	if not Sfx.master_enabled or not Sfx.has_sound(HUM_SOUND):
		return
	if _hum == null:
		_hum = AudioStreamPlayer3D.new()
		_hum.name = "Hum"
		_hum.stream = Sfx.stream(HUM_SOUND)
		_hum.bus = &"Sfx"
		_hum.volume_db = HUM_DB
		_hum.max_db = HUM_MAX_DB
		_hum.unit_size = HUM_UNIT
		_hum.max_distance = HUM_RANGE
		_hum.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE
		_hum.position = Vector3.UP * 0.4
		add_child(_hum)
	if not _hum.playing:
		# Pumps side by side start at different points of the loop.
		_hum.play(randf() * 1.5)


func _start_shake() -> void:
	if _model == null or (_shake != null and _shake.is_valid()):
		return
	_shake = create_tween().set_loops()
	for offset: Vector3 in [Vector3(SHAKE, 0.0, 0.0), Vector3(0.0, SHAKE * 0.5, -SHAKE),
			Vector3(-SHAKE, 0.0, 0.0), Vector3(0.0, -SHAKE * 0.5, SHAKE)]:
		_shake.tween_property(_model, ^"position", _model_rest + offset, SHAKE_STEP)
