class_name WaterCan
extends Object

## The water can's ([constant CanabisIds.JERRY]) water level, 0-100.
##
## Per-unit item state: the slot field [constant KEY] ([constant
## Inventory.INSTANCE_KEYS]), so it rides along when the can is dropped,
## picked up by anyone, stowed or saved. A can without the field is full (a
## fresh one from the shop). Held out at a [WaterTap] (a sink cabinet's tap
## or a [WaterCooler]), E fills it ([method server_refill_held]).

const KEY := "water"
const FULL := 100.0


static func is_can(row: Dictionary) -> bool:
	return String(row.get("id", &"")) == String(CanabisIds.JERRY)


## Water left in a can's slot row (or pickup / save row), 0-100.
static func level_of(row: Dictionary) -> float:
	return clampf(float(row.get(KEY, FULL)), 0.0, FULL)


## Server: sets the can in [param index] of [param inventory] to [param amount].
static func set_level(inventory: Inventory, index: int, amount: float) -> void:
	if inventory == null or not is_can(inventory.get_slot(index)):
		return
	inventory.patch_slot(index, {KEY: clampf(amount, 0.0, FULL)})


## Server: fills the can in [param index] of [param inventory] back to full
## (a sink or a water cooler, see [method server_refill_held]).
static func refill(inventory: Inventory, index: int) -> void:
	set_level(inventory, index, FULL)


## Slot of the water can [param player] holds out (the selected slot, not put
## away), or -1.
static func held_slot(player: Player) -> int:
	if player == null or player.inventory == null or player.is_weapon_holstered():
		return -1
	var index := player.inventory.selected_index
	return index if is_can(player.inventory.get_slot(index)) else -1


## True while [param player] holds out a water can that is not full: a
## [WaterTap] then offers "Refill Jerrycan" instead of a sip.
## A full can changes nothing (the held-item hint already reads 100%).
static func needs_refill(player: Player) -> bool:
	var index := held_slot(player)
	return index >= 0 and level_of(player.inventory.get_slot(index)) < FULL


## Server: fills the can [param player] holds out. False when there is none
## or it is already full. The bag replicates the new level to its owner.
static func server_refill_held(player: Player) -> bool:
	if not needs_refill(player):
		return false
	refill(player.inventory, held_slot(player))
	return true
