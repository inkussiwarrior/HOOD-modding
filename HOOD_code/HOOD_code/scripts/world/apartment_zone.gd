class_name ApartmentZone
extends Area3D

## Interior volume where furniture build / destroy is allowed.
##
## Drop one under each apartment, then move the child Shape — not this node —
## so the box matches the rooms. [member owner_peer] 0 means any player;
## a later per-peer apartment sets it to that peer's id.
##
## Heist tools (drills) do not use this. They go through [DrillController].

const GROUP := &"apartment_zone"

## 0 = shared / any player. Above 0, only that peer may build here.
@export var owner_peer: int = 0
## Household real-estate id. Empty = no buy gate (Kastel HQ, heist interiors).
@export var property_id: StringName = &""
## [TurfCatalog] business id. Set on shop floors: decorating opens once the
## crew has bought the business.
@export var business_id: StringName = &""


func _ready() -> void:
	var claimed := BuildingInterior.claim_business(self, business_id)
	if claimed != business_id:
		business_id = claimed
	add_to_group(GROUP)
	collision_layer = 0
	collision_mask = 0
	monitoring = false
	monitorable = false
	input_ray_pickable = false


func allows_player(player: Node) -> bool:
	if property_id != &"" and (GameState == null or not GameState.owns_property(property_id)):
		return false
	if business_id != &"" and (Turf == null or not Turf.shop_bought(business_id)):
		return false
	if owner_peer <= 0 or player == null:
		return true
	return int(player.get("peer_id")) == owner_peer


func contains_point(global_point: Vector3) -> bool:
	var shape := get_node_or_null(^"Shape") as CollisionShape3D
	if shape == null or shape.shape == null:
		return false
	var box := shape.shape as BoxShape3D
	if box == null:
		return false
	var local := shape.global_transform.affine_inverse() * global_point
	var half := box.size * 0.5
	return absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z


static func allows_at(point: Vector3, player: Node = null, tree: SceneTree = null) -> bool:
	var found := false
	for node: Node in _zones(tree):
		var zone := node as ApartmentZone
		if zone == null:
			continue
		found = true
		if zone.contains_point(point) and zone.allows_player(player):
			return true
	return not found


## [param point] is inside the build zone of a place the household owns (the
## crib, a bought flat, garage or building). Kastel HQ and heist interiors
## have zones with no [member property_id] and do not count.
static func owned_home_at(point: Vector3, tree: SceneTree = null) -> bool:
	if GameState == null:
		return false
	for node: Node in _zones(tree):
		var zone := node as ApartmentZone
		if zone != null and zone.property_id != &"" and GameState.owns_property(zone.property_id) \
				and zone.contains_point(point):
			return true
	return false


static func contains_player(player: Node, tree: SceneTree = null) -> bool:
	if player == null or not (player is Node3D):
		return false
	var body := player as Node3D
	var point := body.global_position + Vector3.UP * 0.9
	for node: Node in _zones(tree):
		var zone := node as ApartmentZone
		if zone != null and zone.contains_point(point):
			return true
	return false


static func _zones(tree: SceneTree) -> Array[Node]:
	var scene := tree
	if scene == null and Engine.get_main_loop() is SceneTree:
		scene = Engine.get_main_loop() as SceneTree
	if scene == null:
		return []
	return scene.get_nodes_in_group(GROUP)
