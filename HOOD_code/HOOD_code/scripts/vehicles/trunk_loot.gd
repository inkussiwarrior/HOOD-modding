class_name TrunkLoot
extends RefCounted

## What a stranger's car has in the trunk. A civilian car that is lockpicked
## (door or trunk, [method Vehicle._server_unlock]) is armed; the first time
## its trunk opens after that the host rolls this table once and the items
## turn up on the trunk's loot sockets (`TrunkStorage/LootSockets/*`
## Marker3D), stowed like anything else put in there: they ride with the car,
## save with the trunk and are picked up through the open lid. The roll is
## saved on the car (`trunk_loot`), so reopening, saving and loading never
## roll again. Owned cars, police cars, vans (job, heist, mission, stock) and
## cars spawned unlocked never roll ([method applies]).
##
## Tune the odds here. One roll:
## - [constant EMPTY_CHANCE]: nothing from [constant LOOT];
## - else 1 to [constant MAX_STACKS] different items drawn from [constant LOOT]
##   by weight, each stack [code]min..max[/code];
## - and, on its own, [constant GUN_CHANCE] for one gun from [constant GUNS]
##   (by weight) with a stack of its rounds. The gun and its rounds take two
##   sockets first; the rest fill what is left.

## Chance that the trunk holds none of [constant LOOT].
const EMPTY_CHANCE := 0.3
## Stacks in a trunk that is not empty: 1 to this many, never more than its
## sockets.
const MAX_STACKS := 3
## Item id -> weight (out of the table's total) and stack size range.
## Common: crafting materials and scrap. Uncommon: a little cash.
const LOOT := {
	&"metal_scrap": {"weight": 18, "min": 1, "max": 4},
	&"plastic_shard": {"weight": 14, "min": 1, "max": 4},
	&"screw_bag": {"weight": 12, "min": 1, "max": 2},
	&"battery": {"weight": 10, "min": 1, "max": 2},
	&"sheet_metal": {"weight": 8, "min": 1, "max": 2},
	&"gear": {"weight": 8, "min": 1, "max": 2},
	&"electrical_component": {"weight": 6, "min": 1, "max": 1},
	&"dlloral": {"weight": 12, "min": 10, "max": 60},
}
## Very rare: chance per roll of one cheap gun.
const GUN_CHANCE := 0.025
## Gun id -> weight, its rounds and how many.
const GUNS := {
	&"pistol": {"weight": 3, "ammo": &"pistol_ammo", "min": 6, "max": 12},
	&"shotgun": {"weight": 1, "ammo": &"shotgun_shell", "min": 4, "max": 8},
}
## The node under `TrunkStorage` holding the loot sockets.
const SOCKETS := ^"LootSockets"

## Smoke tests and captures: the next [method roll] returns these rows
## (`{id, count}`) instead of rolling, once.
static var next_roll: Array = []


## Server: [param car] may roll trunk loot: a civilian car with loot sockets
## that nobody in the household owns, not a police car, van or job car.
static func applies(car: Vehicle) -> bool:
	if car == null or car.is_owned() or car.has_siren() or car.is_van() or car.start_unlocked:
		return false
	if car.has_meta(&"police_owned") or car.has_meta(&"quest_no_save"):
		return false
	return not sockets(car).is_empty()


## [param car]'s loot sockets, in scene order.
static func sockets(car: Vehicle) -> Array[Marker3D]:
	var out: Array[Marker3D] = []
	var trunk := car.trunk_storage() if car != null else null
	var holder := trunk.get_node_or_null(SOCKETS) if trunk != null else null
	if holder == null:
		return out
	for child: Node in holder.get_children():
		if child is Marker3D:
			out.append(child as Marker3D)
	return out


## One roll for [param slots] sockets: rows `{id, count}`, the gun and its
## rounds first.
static func roll(slots: int) -> Array:
	var out: Array = []
	if not next_roll.is_empty():
		out = next_roll.slice(0, maxi(slots, 0))
		next_roll = []
		return out
	if slots <= 0:
		return out
	if slots >= 2 and randf() < GUN_CHANCE:
		var gun := _pick(GUNS, {})
		if gun != &"" and ItemDB.has_item(gun):
			var row: Dictionary = GUNS[gun]
			out.append({"id": gun, "count": 1})
			if ItemDB.has_item(row["ammo"]):
				out.append({"id": row["ammo"], "count": randi_range(int(row["min"]), int(row["max"]))})
	if randf() < EMPTY_CHANCE:
		return out
	var stacks := mini(randi_range(1, MAX_STACKS), slots - out.size())
	var taken := {}
	for i in stacks:
		var id := _pick(LOOT, taken)
		if id == &"":
			break
		taken[id] = true
		if not ItemDB.has_item(id):
			continue
		var row: Dictionary = LOOT[id]
		out.append({"id": id, "count": randi_range(int(row["min"]), int(row["max"]))})
	return out


## Server: roll for [param car] and set the items on its loot sockets, stowed
## in the trunk. False when the prop spawner had no room for anything (the
## car stays armed and rolls on the next opening).
static func fill(car: Vehicle) -> bool:
	var trunk := car.trunk_storage()
	var spots := sockets(car)
	if trunk == null or spots.is_empty():
		return true
	if not WorldRuntime.has_spawn_room(1):
		return false
	var rows := roll(spots.size())
	for i in rows.size():
		if not WorldRuntime.has_spawn_room(1):
			break
		var row: Dictionary = rows[i]
		var socket := spots[i]
		var pickup := WorldRuntime.spawn_pickup(StringName(row["id"]), int(row["count"]),
			socket.global_position, Vector3.ZERO, -1, false) as ItemPickup
		if pickup == null:
			continue
		trunk.stow_at(pickup, socket_pose(trunk, socket, pickup))
	return true


## Where [param pickup] rests on [param socket]: on the trunk floor, its long
## side across the trunk, turned a little.
static func socket_pose(trunk: StorageVolume, socket: Marker3D, pickup: ItemPickup) -> Transform3D:
	var basis := trunk.global_basis.orthonormalized()
	var box := CarryController.body_box(pickup)
	var yaw := randf_range(-0.35, 0.35)
	if box.has_volume() and box.size.z > box.size.x:
		yaw += PI * 0.5
	basis = basis * Basis(Vector3.UP, yaw)
	return Transform3D(basis, socket.global_position + basis.y * (pickup.drop_extent_y() + 0.005))


static func _pick(table: Dictionary, taken: Dictionary) -> StringName:
	var total := 0
	for id: StringName in table:
		if not taken.has(id):
			total += int(table[id]["weight"])
	if total <= 0:
		return &""
	var at := randi_range(1, total)
	for id: StringName in table:
		if taken.has(id):
			continue
		at -= int(table[id]["weight"])
		if at <= 0:
			return id
	return &""
