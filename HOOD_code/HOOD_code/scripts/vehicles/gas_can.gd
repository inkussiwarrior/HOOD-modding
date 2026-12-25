class_name GasCan
extends Object

## The red gas can ([constant ITEM]). Held in the quick slot and aimed at a
## car, **holding** LMB pours it into the tank: the first-person arms lift and
## tip the can ([FpGrips], `pour_in` / `pour_loop` / `pour_out`) and gas flows
## from [method FpGrips.pour_flow_delay] after the press for as long as LMB
## stays down and the can stays on the car (a tap still tips it for
## [constant MIN_FLOW_SECONDS]). A full can empties in [constant POUR_SECONDS]
## of pouring and holds [constant CAN_FUEL] of a tank. An emptied can is used
## up; a can with gas left keeps it in its slot as `fuel` (0-1 of a can).
##
## Server-authoritative: the client streams start / stop through
## [method Vehicle.rpc_gas_can] ([enum Op]); every [constant TICK] the host
## checks the can, the reach and the tank, moves the gas through the car's
## fuel API (`_set_fuel` / `_rpc_set_fuel`, the same calls the pump uses),
## writes what is left into the can's slot and plays the glug on every peer
## while it flows.

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")

const ITEM := &"gas_can"
## Share of a full tank one can holds (2 minutes of driving).
const CAN_FUEL := 0.4
## Seconds of steady pouring that empty a full can.
const POUR_SECONDS := 4.0
## A tap still tips the can: at least this much gas flows.
const MIN_FLOW_SECONDS := 0.3
## Host pour step while a can is on a car.
const TICK := 0.1
## Player to car origin, metres. A sedan is 4.6 m long.
const REACH := 3.6
## The host takes a step back or some latency before refusing.
const REACH_SLACK := 1.0
const FULL := 0.995
## Host: the pour running on a car (peer, slot, times, flowing).
const POUR_META := &"gas_can_pour"
## Every peer: the glug repeats while this is set; the playing one.
const FLOW_META := &"gas_can_flow"
const GLUG_META := &"gas_can_glug"

## [method Vehicle.rpc_gas_can]: client asks (START / STOP), host tells every
## peer the gas flows (FLOW_ON / FLOW_OFF) and the pourer that it is over (ENDED).
enum Op { START, STOP, FLOW_ON, FLOW_OFF, ENDED }

## Client: the car the local player pours into while LMB is down, or null.
static var _local_car: Vehicle


static func holding(player: Player) -> bool:
	return player != null and player.inventory != null \
		and player.inventory.selected_item_id() == ITEM and not player.is_weapon_holstered()


## Gas left in the selected can, 0-1 of a can (a fresh can is full).
static func can_fuel(player: Player) -> float:
	if not holding(player):
		return 0.0
	var row := player.inventory.get_slot(player.inventory.selected_index)
	return clampf(float(row.get("fuel", 1.0)), 0.0, 1.0)


## The car [param node] (an interactable on it) belongs to.
static func car_of(node: Node) -> Vehicle:
	var n := node
	for i in 6:
		if n == null:
			return null
		if n is Vehicle:
			return n as Vehicle
		n = n.get_parent()
	return null


static func in_reach(player: Player, car: Vehicle, slack: float = 0.0) -> bool:
	return player != null and car != null \
		and player.global_position.distance_to(car.global_position) <= REACH + slack


## The car under the local crosshair, close enough to pour into.
static func car_under(player: Player) -> Vehicle:
	if player == null or player.interaction == null:
		return null
	var focused: Node = player.interaction.focused
	if focused == null or not is_instance_valid(focused):
		return null
	var car := car_of(focused)
	if car == null or car.is_wrecked() or not in_reach(player, car):
		return null
	return car


## Local: the can is on a car with LMB down (the first-person arms loop the
## tipped pour while this holds, [method ArmsViewmodel._pour_wanted]).
static func is_pouring_local(player: Player) -> bool:
	return _local_car != null and is_instance_valid(_local_car) and holding(player)


## LMB pressed with the can aimed at a car: the pour starts and lasts while
## LMB stays down ([method tick_local]). True when the click was ours.
static func handle_use(player: Player) -> bool:
	if player == null or not player.is_local or not holding(player):
		return false
	if not UIManager.gameplay_has_focus():
		return false
	var car := car_under(player)
	if car == null:
		return false
	if is_pouring_local(player):
		return true
	if car.net_fuel >= FULL:
		UIManager.toast("Tank's full.", UIManager.ToastKind.WARN, 1.4)
		return true
	_local_car = car
	_send(player, car, Op.START)
	return true


## Local, every frame: a released LMB, another slot, a lost aim or the
## gameplay losing focus stops the pour.
static func tick_local(player: Player, has_focus: bool) -> void:
	if _local_car == null:
		return
	var car := _local_car
	if not is_instance_valid(car):
		_local_car = null
		return
	if has_focus and holding(player) and Input.is_action_pressed(&"use_item") \
			and car_under(player) == car:
		return
	stop_local(player)


## Local: LMB let go (or the aim lost): the host stops the flow.
static func stop_local(player: Player) -> void:
	var car := _local_car
	_local_car = null
	if car != null and is_instance_valid(car):
		_send(player, car, Op.STOP)


static func _send(player: Player, car: Vehicle, op: int) -> void:
	if NetUtil.is_server(player):
		on_rpc(car, player.peer_id, op)
	else:
		car.rpc_gas_can.rpc_id(NetUtil.SERVER_ID, op)


## The focus tooltip while the can is out and a car is in reach, or {}:
## `text`, `detail`, `extra`, `key`.
static func prompt_row(player: Player, target: Node) -> Dictionary:
	if not holding(player) or target == null:
		return {}
	var car := car_of(target)
	if car == null or car.is_wrecked() or not in_reach(player, car):
		return {}
	var tank := "Tank %d%%" % roundi(car.net_fuel * 100.0)
	var left := can_fuel(player)
	var extra := "Can %d%%" % roundi(left * 100.0) if left < 0.995 else ""
	if is_pouring_local(player) and _local_car == car:
		return {"text": "Filling", "detail": tank, "extra": extra, "key": ""}
	if car.net_fuel >= FULL:
		return {"text": "Tank full", "detail": "", "extra": "", "key": ""}
	return {"text": "Fill tank", "detail": tank, "extra": extra, "key": "Hold LMB"}


## [method Vehicle.rpc_gas_can] lands here on both ends (the host's own
## requests call it directly).
static func on_rpc(car: Vehicle, sender: int, op: int) -> void:
	if car == null or not is_instance_valid(car):
		return
	var host := NetUtil.is_server(car)
	match op:
		Op.START:
			if host:
				server_start(car, sender)
		Op.STOP:
			if host:
				server_stop(car, sender)
		Op.FLOW_ON, Op.FLOW_OFF:
			if NetUtil.from_server(car):
				_flow_fx(car, op == Op.FLOW_ON)
		Op.ENDED:
			if NetUtil.from_server(car) and _local_car == car:
				_local_car = null


## Server: [param peer] tips the can in their hands over [param car].
static func server_start(car: Vehicle, peer: int) -> void:
	if car == null or not is_instance_valid(car):
		return
	var player := NetUtil.player_for_peer(peer)
	if player == null:
		return
	if car.has_meta(POUR_META):
		var busy: Dictionary = car.get_meta(POUR_META)
		if int(busy["peer"]) == peer:
			# Pressed again while the last pour still runs: keep it going.
			busy["held"] = true
			return
		_send_ended(car, peer)
		return
	var why := _refusal(player, car)
	if why != "":
		car._tell_driver(peer, why, UIManager.ToastKind.WARN)
		_send_ended(car, peer)
		return
	var now := Time.get_ticks_msec()
	car.set_meta(POUR_META, {"peer": peer, "slot": player.inventory.selected_index,
		"start": now, "last": now, "held": true, "released": now,
		"flowing": false, "poured": false})
	_schedule_tick(car)


## Server: [param peer] let go of LMB. The gas stops (after the tap minimum).
static func server_stop(car: Vehicle, peer: int) -> void:
	if car == null or not car.has_meta(POUR_META):
		return
	var state: Dictionary = car.get_meta(POUR_META)
	if int(state["peer"]) != peer or not bool(state["held"]):
		return
	state["held"] = false
	state["released"] = Time.get_ticks_msec()


## Server: true while a pour runs on [param car].
static func is_pouring(car: Vehicle) -> bool:
	return car != null and car.has_meta(POUR_META)


static func _schedule_tick(car: Vehicle) -> void:
	var ref: WeakRef = weakref(car)
	car.get_tree().create_timer(TICK).timeout.connect(func() -> void:
		var still := ref.get_ref() as Vehicle
		if still != null:
			_tick(still)
	)


## Server: one pour step. Gas flows over the part of the step past the flow
## delay and before the release (or the tap minimum).
static func _tick(car: Vehicle) -> void:
	if not car.has_meta(POUR_META):
		return
	var state: Dictionary = car.get_meta(POUR_META)
	var peer := int(state["peer"])
	var player := NetUtil.player_for_peer(peer)
	var now := Time.get_ticks_msec()
	var prev := int(state["last"])
	state["last"] = now
	var why := "-" if player == null else _refusal(player, car)
	if why == "" and player.inventory.selected_index != int(state["slot"]):
		why = "Hold the gas can."
	if why != "":
		_finish(car, state, player, why)
		return
	var flow_from := int(state["start"]) + int(FpGrips.pour_flow_delay() * 1000.0)
	var held := bool(state["held"])
	var stop_at := maxi(int(state["released"]), flow_from + int(MIN_FLOW_SECONDS * 1000.0))
	var flow_end := now if held else mini(now, stop_at)
	var flow := maxf(0.0, float(flow_end - maxi(prev, flow_from)) / 1000.0)
	if flow > 0.0:
		if not bool(state["flowing"]):
			state["flowing"] = true
			_broadcast_flow(car, true)
		var left := can_fuel(player)
		var room := (1.0 - car.net_fuel) / CAN_FUEL
		var amount := minf(flow / POUR_SECONDS, minf(left, room))
		if left - amount <= 0.01 and room >= left:
			# The last drops go in with this step.
			amount = left
		elif (room - amount) * CAN_FUEL <= 1.0 - FULL:
			# So does the last of the tank's room.
			amount = minf(room, left)
		if amount > 0.0:
			state["poured"] = true
			var level := clampf(car.net_fuel + amount * CAN_FUEL, 0.0, 1.0)
			car._set_fuel(level)
			if car.multiplayer.multiplayer_peer != null:
				car._rpc_set_fuel.rpc(level)
			left -= amount
			var slot := int(state["slot"])
			if left <= 0.01:
				player.inventory.take_one(ITEM, slot)
				_finish(car, state, player, "")
				return
			player.inventory.patch_slot(slot, {"fuel": left})
		if car.net_fuel >= FULL:
			_finish(car, state, player, "")
			return
	if not held and now >= stop_at:
		_finish(car, state, player, "")
		return
	_schedule_tick(car)


## Why [param player] can't pour into [param car] right now, or "".
static func _refusal(player: Player, car: Vehicle) -> String:
	if not holding(player) or can_fuel(player) <= 0.001:
		return "Hold the gas can."
	if car.is_wrecked():
		return "It's wrecked."
	if not in_reach(player, car, REACH_SLACK):
		return "Too far."
	if car.net_driver != 0:
		return "Someone's driving it."
	if car.net_fuel >= FULL:
		return "Tank's full."
	return ""


## Server: the pour is over. The pourer hears the tank level (or why it
## stopped before any gas went in).
static func _finish(car: Vehicle, state: Dictionary, player: Player, why: String) -> void:
	car.remove_meta(POUR_META)
	var peer := int(state["peer"])
	if bool(state["flowing"]):
		_broadcast_flow(car, false)
	_send_ended(car, peer)
	if player == null:
		return
	if bool(state["poured"]):
		car._tell_driver(peer, "Tank %d%%." % roundi(car.net_fuel * 100.0), UIManager.ToastKind.GOOD)
	elif why != "":
		car._tell_driver(peer, why, UIManager.ToastKind.WARN)


static func _send_ended(car: Vehicle, peer: int) -> void:
	var mp := car.multiplayer
	if mp.multiplayer_peer == null or peer == mp.get_unique_id():
		on_rpc(car, peer, Op.ENDED)
	else:
		car.rpc_gas_can.rpc_id(peer, Op.ENDED)


static func _broadcast_flow(car: Vehicle, on: bool) -> void:
	_flow_fx(car, on)
	if car.multiplayer.multiplayer_peer != null:
		car.rpc_gas_can.rpc(Op.FLOW_ON if on else Op.FLOW_OFF)


## Every peer: the glug at the car repeats while the gas flows and stops
## with it.
static func _flow_fx(car: Vehicle, on: bool) -> void:
	if on:
		if car.has_meta(FLOW_META):
			return
		car.set_meta(FLOW_META, true)
		_glug(car)
		return
	if car.has_meta(FLOW_META):
		car.remove_meta(FLOW_META)
	var playing := car.get_meta(GLUG_META, null) as AudioStreamPlayer3D
	if playing != null and is_instance_valid(playing):
		playing.stop()
		playing.queue_free()
	if car.has_meta(GLUG_META):
		car.remove_meta(GLUG_META)


## True on this peer while the glug plays at [param car].
static func is_glugging(car: Vehicle) -> bool:
	return car != null and car.has_meta(FLOW_META)


static func _glug(car: Vehicle) -> void:
	if not is_instance_valid(car) or not car.has_meta(FLOW_META) or not car.is_inside_tree():
		return
	var playing := Sfx.play_at(&"fuel_pour", car, -4.0, randf_range(0.95, 1.05))
	if playing == null:
		return
	car.set_meta(GLUG_META, playing)
	var ref: WeakRef = weakref(car)
	playing.finished.connect(func() -> void:
		var still := ref.get_ref() as Vehicle
		if still != null:
			_glug(still)
	)
