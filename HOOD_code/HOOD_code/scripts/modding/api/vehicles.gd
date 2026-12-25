extends RefCounted

## `hood.vehicles`: cars are scenes with a [Vehicle] root. The game's:
## basic_car, hatchback, usps_van, sedan, sedan2, base_van (in
## res://scenes/vehicles/). Rows sold at the dealer live in
## [member CarDealerCatalog.ROWS].
##
##   var path := hood.vehicles.derive("street_rocket", "res://scenes/vehicles/sedan.tscn",
##       {"max_speed": "*1.6", "engine_power": "*2"}, mod.id)
##   hood.vehicles.add_to_dealer({"id": &"street_rocket", "scene": path, "name": "Street Rocket",
##       "price": 15000, "glyph": &"car", "blurb": "Sedan with a bad attitude."}, mod.id)
##   hood.vehicles.spawn_near_player(path)
##
## A derived car lives at res://mods/<mod id>/vehicles/<id>.tscn in memory:
## register it every start (in _mod_init) on every peer, before a save with
## it loads. A save that holds a car whose mod is gone loads without it.

const GAME_SCENES := {
	&"basic_car": "res://scenes/vehicles/basic_car.tscn",
	&"hatchback": "res://scenes/vehicles/hatchback.tscn",
	&"usps_van": "res://scenes/vehicles/usps_van.tscn",
	&"sedan": "res://scenes/vehicles/sedan.tscn",
	&"sedan2": "res://scenes/vehicles/sedan2.tscn",
	&"base_van": "res://scenes/vehicles/base_van.tscn",
}

var hood
## Path -> resource that took it (the resource cache holds weak references).
var _keep: Dictionary = {}


func _init(api: Variant) -> void:
	hood = api


## The dealer's rows (live, editable): [{id, scene, name, price, glyph, blurb, picture?}].
func dealer_rows() -> Array[Dictionary]:
	return CarDealerCatalog.ROWS


## Adds (or replaces, same id) a car at the dealer: {id, scene, name, price,
## glyph?, blurb?, picture?: Texture2D}.
func add_to_dealer(row: Dictionary, mod_id: String = "") -> bool:
	for key: String in ["id", "scene", "name", "price"]:
		if not row.has(key):
			hood.log_error("vehicles.add_to_dealer: missing \"%s\"" % key, mod_id)
			return false
	var entry := {
		"id": StringName(row["id"]), "scene": String(row["scene"]), "name": String(row["name"]),
		"price": maxi(int(row["price"]), 0), "glyph": StringName(row.get("glyph", &"car")),
		"blurb": String(row.get("blurb", "")), "mod": mod_id,
	}
	if row.get("picture") is Texture2D:
		entry["picture"] = row["picture"]
	remove_from_dealer(entry["id"])
	CarDealerCatalog.ROWS.append(entry)
	CarDealerCatalog._stats_cache.erase(entry["id"])
	hood.log_info("dealer: %s ($%d)" % [entry["name"], entry["price"]], mod_id)
	return true


func remove_from_dealer(id: StringName) -> void:
	var rows := CarDealerCatalog.ROWS
	for i in range(rows.size() - 1, -1, -1):
		if StringName(rows[i]["id"]) == id:
			rows.remove_at(i)
	CarDealerCatalog._stats_cache.erase(id)


## Takes [param mod_id]'s cars off the dealer's floor (tools and tests).
func forget_mod(mod_id: String) -> void:
	var rows := CarDealerCatalog.ROWS
	for i in range(rows.size() - 1, -1, -1):
		if String(rows[i].get("mod", "")) == mod_id:
			CarDealerCatalog._stats_cache.erase(StringName(rows[i]["id"]))
			rows.remove_at(i)


## A variant of the car scene [param base_scene] with [param props] changed
## on its root ("*x" = x times the base car's value) and, optionally, on child
## nodes ([param nodes]: {"Body/Mesh": {"visible": false}}). Returns its path,
## usable anywhere a car scene path is (dealer, spawns, saves). Common root
## fields: max_speed, engine_power, mass, max_occupants, all_wheel_drive.
func derive(id: String, base_scene: String, props: Dictionary = {}, mod_id: String = "",
		nodes: Dictionary = {}) -> String:
	var base := load(base_scene) as PackedScene if ResourceLoader.exists(base_scene) else null
	if base == null:
		hood.log_error("vehicles.derive: cannot load " + base_scene, mod_id)
		return ""
	var root := base.instantiate()
	for key: Variant in props:
		var field := String(key)
		if not field in root:
			hood.log_error("vehicles.derive: %s has no field '%s'" % [base_scene.get_file(), field], mod_id)
			continue
		var value: Variant = hood.items.multiplied(root.get(field), props[key])
		root.set(field, float(value) if typeof(root.get(field)) == TYPE_FLOAT else value)
	for node_path: Variant in nodes:
		var node := root.get_node_or_null(NodePath(String(node_path)))
		if node == null or not nodes[node_path] is Dictionary:
			hood.log_error("vehicles.derive: no node " + String(node_path), mod_id)
			continue
		for key: Variant in nodes[node_path]:
			node.set(String(key), nodes[node_path][key])
	var packed := PackedScene.new()
	var err := packed.pack(root)
	root.free()
	if err != OK:
		hood.log_error("vehicles.derive: pack failed (%s)" % error_string(err), mod_id)
		return ""
	var owner := mod_id.validate_filename() if mod_id != "" else "shared"
	var path := "res://mods/%s/vehicles/%s.tscn" % [owner, id.validate_filename()]
	_keep[path] = packed
	packed.take_over_path(path)
	hood.log_info("vehicle variant %s from %s" % [path, base_scene.get_file()], mod_id)
	return path


## Host only: spawns the car at [param position] facing [param yaw]
## (radians), unlocked; [param owned] makes it the household's. Null on a client.
func spawn(scene_path: String, position: Vector3, yaw: float = 0.0, owned: bool = true) -> Node:
	if not ResourceLoader.exists(scene_path):
		hood.log_error("vehicles.spawn: no scene " + scene_path)
		return null
	return WorldRuntime.spawn_saved_vehicle(scene_path, position, yaw, -1, {"unlocked": true, "owned": owned})


## Host only: [method spawn] [param distance] m in front of the local player.
func spawn_near_player(scene_path: String, distance: float = 7.0, owned: bool = true) -> Node:
	var p := hood.player() as Node3D
	if p == null:
		hood.log_error("vehicles.spawn_near_player: no player yet")
		return null
	var ahead := -p.global_transform.basis.z
	ahead.y = 0.0
	ahead = ahead.normalized() if ahead.length() > 0.01 else Vector3.FORWARD
	var at := p.global_position + ahead * distance + Vector3.UP * 0.8
	return spawn(scene_path, at, atan2(ahead.x, ahead.z), owned)
