class_name CanabisActions
extends Object

## LMB while holding soil / seed / jerry can, aimed at a pot.
## Harvest is E on the pot, not LMB.

static var _watering: CanabisPot


static func handle_use(player: Player) -> bool:
	if player == null or not player.is_local:
		return false
	if not UIManager.gameplay_has_focus():
		return false
	if player.carry != null and player.carry.is_carrying():
		return false
	var item := player.inventory.selected_item()
	var pot := pot_under(player)
	if item == null:
		return false
	match item.id:
		CanabisIds.SOIL:
			if pot == null:
				return false
			_request_soil(player, pot)
			return true
		CanabisIds.SEED:
			if pot == null:
				return false
			_request_seed(player, pot)
			return true
		CanabisIds.JERRY:
			if pot == null:
				return false
			return true
		_:
			return false


static func tick_local(player: Player, _delta: float) -> void:
	if player == null or not player.is_local:
		return
	if not UIManager.gameplay_has_focus():
		_stop_water(player)
		return
	var item := player.inventory.selected_item()
	var pot := pot_under(player)
	var holding_can := item != null and item.id == CanabisIds.JERRY and not player.is_weapon_holstered()
	var want := holding_can and pot != null and Input.is_action_pressed(&"use_item")
	if not want:
		_stop_water(player)
		return
	if _watering != pot:
		_stop_water(player)
		_watering = pot
		_rpc_water(player, pot, true)


## Local: the water can is on a pot with LMB down and still has water. The
## first-person arms loop the tipped pour while this holds
## ([method ArmsViewmodel._pour_wanted]).
static func is_watering_local(player: Player) -> bool:
	return _watering != null and is_instance_valid(_watering) \
		and WaterCan.held_slot(player) >= 0 and jerry_water(player) > 0.001


static func pot_under(player: Player) -> CanabisPot:
	if player == null:
		return null
	if player.interaction != null and is_instance_valid(player.interaction.focused):
		var n: Node = player.interaction.focused
		while n != null:
			if n is CanabisPot:
				return n as CanabisPot
			n = n.get_parent()
	return null


static func jerry_water(player: Player) -> float:
	if player == null or player.inventory == null:
		return 0.0
	var row := player.inventory.get_slot(player.inventory.selected_index)
	return WaterCan.level_of(row) if WaterCan.is_can(row) else 0.0


static func _request_soil(player: Player, pot: CanabisPot) -> void:
	if NetUtil.is_server(player):
		pot.server_add_soil(player)
	else:
		pot.rpc_id(1, &"rpc_add_soil")


static func _request_seed(player: Player, pot: CanabisPot) -> void:
	if NetUtil.is_server(player):
		pot.server_add_seed(player)
	else:
		pot.rpc_id(1, &"rpc_add_seed")


static func _rpc_water(player: Player, pot: CanabisPot, on: bool) -> void:
	if pot == null or not is_instance_valid(pot):
		return
	if NetUtil.is_server(player):
		pot.server_set_watering(player, on)
	else:
		pot.rpc_id(1, &"rpc_set_watering", on)


static func _stop_water(player: Player) -> void:
	if _watering == null:
		return
	if is_instance_valid(_watering):
		_rpc_water(player, _watering, false)
	_watering = null
