class_name WaterKillZone
extends Area3D

## Deep open water with no way out (the Midtown river). An Area3D box placed
## under the surface over the whole bed. Server only:
## - a player who goes under drowns: the normal death and respawn with nothing
##   lost ([method Player.drown]); riders of a car that goes in drown with it;
## - an NPC drowns and its body clears in a few seconds ([method Npc.drown]);
## - a car leaves the world ([method Vehicle.water_despawn]: a map-placed car is
##   towed back to its spot instead);
## - a loose pickup is freed; map clutter ([WorldProp]) goes back to its spot.
## Anything it cannot take yet (a prop someone holds, an immortal or noclip
## player) is checked again every [constant RECHECK_SECONDS] while it stays in.
## The sewer channel under the neighbourhood is ankle deep and has none.

const GROUP := &"water_kill_zone"
## Player, NPC, PlacedProp (clutter), LooseItem, Vehicle. Never Storage (512):
## stowed props ride with their car.
const MASK := 2 | 4 | 16 | 64 | 128
const RECHECK_SECONDS := 1.0

## Bodies inside that were left alone for now (see [method _take]).
var _waiting: Array[Node3D] = []
var _recheck := 0.0
## Server: how many bodies the water took, by kind (smoke, tools).
var taken := {}


func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 0
	collision_mask = MASK
	monitorable = false
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	set_physics_process(false)


func _on_body_entered(body: Node3D) -> void:
	# The title world runs as its own server; checked when it happens.
	if not NetUtil.is_server(self) or body == null:
		return
	if not _take(body) and not _waiting.has(body):
		_waiting.append(body)
		set_physics_process(true)


func _physics_process(delta: float) -> void:
	_recheck += delta
	if _recheck < RECHECK_SECONDS:
		return
	_recheck = 0.0
	var still: Array[Node3D] = []
	for body: Node3D in _waiting:
		if is_instance_valid(body) and not body.is_queued_for_deletion() \
				and overlaps_body(body) and not _take(body):
			still.append(body)
	_waiting = still
	if _waiting.is_empty():
		set_physics_process(false)


## True when [param body] is dealt with (or never will be); false to wait.
## Only bodies whose origin is in the box count: a car dipping its nose in
## waits until it is in, and an enter reported for a body that has just been
## moved out (a respawn re-enabling its collider) is let go.
func _take(body: Node3D) -> bool:
	if body.is_queued_for_deletion():
		return true
	if not holds(body.global_position):
		return false
	if body is Player:
		var player := body as Player
		if player.is_dead():
			return true
		if not player.drown(player.global_position):
			return false
		_count(&"player")
		return true
	if body is Vehicle:
		_sink(body as Vehicle)
		return true
	if body is Npc:
		var npc := body as Npc
		# A seated officer goes with the car it sits in.
		if npc is PoliceNpc and (npc as PoliceNpc)._seated:
			return true
		if npc.health > 0.0:
			_count(&"npc")
		npc.drown(npc.global_position)
		return true
	if body is ItemPickup or body is WorldProp:
		if body.has_meta(&"carrier_peer") or body.has_meta(&"cargo_hold"):
			return false
		if body is WorldProp and body.owner != null:
			(body as WorldProp).reset_for_new_game()
		else:
			body.queue_free()
		_count(&"prop")
		return true
	return true


func _sink(car: Vehicle) -> void:
	if car.is_queued_for_deletion():
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var rider := node as Player
		if rider != null and car.is_occupant(rider.peer_id):
			if rider.drown(car.global_position):
				_count(&"player")
	car.water_despawn()
	_count(&"vehicle")


func _count(kind: StringName) -> void:
	taken[kind] = int(taken.get(kind, 0)) + 1


## [param at] is inside one of this zone's boxes.
func holds(at: Vector3) -> bool:
	for child: Node in get_children():
		var col := child as CollisionShape3D
		if col == null or col.disabled or not (col.shape is BoxShape3D):
			continue
		var local := col.global_transform.affine_inverse() * at
		var half := (col.shape as BoxShape3D).size * 0.5
		if absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z:
			return true
	return false


## The kill zone whose box holds [param at], or null (smoke, tools).
static func at_point(tree: SceneTree, at: Vector3) -> WaterKillZone:
	if tree == null:
		return null
	for node: Node in tree.get_nodes_in_group(GROUP):
		var zone := node as WaterKillZone
		if zone != null and zone.holds(at):
			return zone
	return null
