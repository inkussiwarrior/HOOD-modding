class_name EntranceRouter
extends RefCounted

## Mission pins lead to the way in first. A pin whose target stands inside an
## enclosed space the local player is not in yet moves to that space's
## entrance nearest the player, and back onto the target once they are in:
##
##   sewers     [method SewerChunk.holds]: the `underpass` [QuestSocket]s at
##              the street stairs (else each sewer entrance chunk's top step).
##              Once below, a building down there (the casino, the stash
##              room) leads to its door like any other.
##   building   [method BuildingInterior.around] (the hollow, shrunk by
##              [constant HOLLOW_INSET]): its ground-floor street doors, the
##              swing doors whose two sides fall inside and outside the hollow
##              ([method street_doors]). Inside it, on another storey: the
##              stairs ([method BuildingInterior.stair_points]); on the
##              storey, outside the flat that holds the target: the flat door.
##   heist      a [HeistSite] outside any building: its breach door
##              ([method Heists.breach_pin]).
##
## A target within [constant AT_DOOR_M] of one of its space's entrances is
## the door itself (a breach, a lockpick door) and stays put, as does any pin
## flagged [constant STAY] (a kill target's marker). Each peer
## routes for its own player ([method QuestLog.active_waypoints] runs on
## every machine); nothing is sent or saved. Data only reads the scene: the
## sockets, doors and flights the map already has.

## A target this close to one of its own space's entrances is that entrance.
const AT_DOOR_M := 2.0
## The hollow a target must sit in, shrunk this much on every side, so a pin
## on an outside wall (a graffiti spot, a sign) never counts as inside.
const HOLLOW_INSET := 0.3
## The player's feet are tested this far up (a floor spot is not inside the
## storey below it).
const FEET_LIFT := 0.5
## Height over the player's feet past which the target is on the storey
## above (pins sit 1.0-1.4 m over a floor), and below which it is below.
const UPSTAIRS_M := 2.8
const DOWNSTAIRS_M := -1.6
## A stair point counts as on the player's floor within this height.
const FLOOR_SLACK_M := 1.6
## Steps out from a door's middle that must land inside / outside the hollow.
const DOOR_PROBE_M := 0.7
## A street door's middle sits at most this high over the hollow's floor.
const GROUND_DOOR_M := 2.5
## Swing doors further than this outside a hollow are never its doors.
const DOOR_REACH_M := 1.5
## Door pins closer than this are one doorway (a double door's leaves).
const PAIR_M := 1.8
## Seconds before a building with no door found is searched again (doors
## bind their panel a frame after they enter the tree).
const RETRY_MS := 2000

## A pin carrying this key set true stays on its target: a kill target's
## marker sits on the body, inside a building or not ([MissionRunner] wipe-out).
const STAY := &"stay"

## Tools only (capture's "before" shots): false shows every pin on its target.
static var enabled := true
## BuildingInterior instance id -> {"points": Array[Vector3], "at": msec}.
static var _doors: Dictionary = {}


## Where a pin on [param target] should sit for a player standing at
## [param from] (their feet): `{"world": pin point, "via": &"sewers" /
## &"building" / &"stairs" / &"flat" / &"heist", "space": Node or null}`,
## or {} when the target itself is the pin.
static func way_in(target: Vector3, from: Vector3, tree: SceneTree) -> Dictionary:
	if not enabled or tree == null or target == Vector3.ZERO or from == Vector3.ZERO:
		return {}
	var feet := from + Vector3.UP * FEET_LIFT
	if SewerChunk.holds(target, tree) and not SewerChunk.holds(from, tree):
		return _pick(target, sewer_entrances(tree), from, &"sewers", null)
	var building := _building_of(target, tree)
	if building != null:
		var doors := street_doors(building)
		if not building.holds_point(feet):
			return _pick(target, doors, from, &"building", building)
		return _inside_building(building, target, from)
	for node: Node in tree.get_nodes_in_group(HeistSite.GROUP):
		var site := node as HeistSite
		if site == null or not site.contains_point(target) or site.contains_point(feet, 0.3):
			continue
		var doors: Array[Vector3] = [Heists.breach_pin(site) if Heists != null else Vector3.ZERO]
		return _pick(target, doors, from, &"heist", site)
	return {}


## The building whose hollow (shrunk by [constant HOLLOW_INSET]) holds
## [param at], or null.
static func _building_of(at: Vector3, tree: SceneTree) -> BuildingInterior:
	for node: Node in tree.get_nodes_in_group(BuildingInterior.GROUP):
		var b := node as BuildingInterior
		if b != null and b.holds_point(at, -HOLLOW_INSET):
			return b
	return null


## Inside [param b] already: the stairs while the target is a storey up or
## down, then the flat door while the target is in a flat you are not in.
static func _inside_building(b: BuildingInterior, target: Vector3, from: Vector3) -> Dictionary:
	var rise := target.y - from.y
	if rise > UPSTAIRS_M or rise < DOWNSTAIRS_M:
		var floor_points: Array[Vector3] = []
		for p: Vector3 in b.stair_points(rise > 0.0):
			if absf(p.y - from.y) <= FLOOR_SLACK_M:
				floor_points.append(WorldWaypointLayer.anchor_spot(p))
		var stairs := _pick(target, floor_points, from, &"stairs", b)
		if not stairs.is_empty():
			return stairs
		return {}
	var apt := b.apartment_at(target)
	if apt < 0 or b.apartment_at(from + Vector3.UP * FEET_LIFT) == apt:
		return {}
	var doors: Array[Vector3] = []
	for door: Node3D in b.apartment_doors(apt):
		doors.append(WorldWaypointLayer.anchor_of(door))
	return _pick(target, doors, from, &"flat", b)


## The entrance in [param points] nearest [param from], unless the target is
## one of them ([constant AT_DOOR_M]). {} with no entrance.
static func _pick(target: Vector3, points: Array[Vector3], from: Vector3, via: StringName,
		space: Node) -> Dictionary:
	var best := Vector3.ZERO
	var best_d := INF
	for p: Vector3 in points:
		if p == Vector3.ZERO:
			continue
		if p.distance_to(target) <= AT_DOOR_M:
			return {}
		var d := p.distance_squared_to(from)
		if d < best_d:
			best_d = d
			best = p
	if best == Vector3.ZERO:
		return {}
	return {"world": best, "via": via, "space": space}


## Pin points of the ways down into the sewers: the `underpass` sockets at
## the street stairs, else the top step of every sewer entrance chunk (a
## [SewerChunk] with a `SurfaceHole`, walked into from its +Z).
static func sewer_entrances(tree: SceneTree) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for socket: Node3D in QuestSocket.all_of(&"underpass", tree):
		out.append(WorldWaypointLayer.anchor_spot(socket.global_position))
	if not out.is_empty():
		return out
	for node: Node in tree.get_nodes_in_group(SewerChunk.GROUP):
		var chunk := node as SewerChunk
		if chunk != null and chunk.get_node_or_null(^"SurfaceHole") != null:
			out.append(WorldWaypointLayer.anchor_spot(chunk.to_global(Vector3(0.0, 0.0, 0.6))))
	return out


## Pin points (the shut panel's middle) of [param b]'s street doors: swing
## doors on its ground floor with one side in the hollow and the other out,
## plus open doorways (a street-level [member BuildingInterior.shell_openings]
## box with no door in it, waist high over its sill); with neither, the floor
## plan's ways in ([method BuildingInterior.layout_ways_in]).
## Any such door on an upper floor (a roof hatch, a fire escape) only counts
## when the ground floor has none. Cached per building.
static func street_doors(b: BuildingInterior) -> Array[Vector3]:
	var key := b.get_instance_id()
	var now := Time.get_ticks_msec()
	var cached: Dictionary = _doors.get(key, {})
	if not cached.is_empty() and (int(cached["at"]) < 0 or now - int(cached["at"]) < RETRY_MS):
		return cached["points"]
	var ground: Array[Vector3] = []
	var upper: Array[Vector3] = []
	var unbound := false
	if b.is_inside_tree():
		for node: Node in b.get_tree().get_nodes_in_group(&"swing_door"):
			var door := node as Node3D
			if door == null or not door.has_method(&"doorway_point"):
				continue
			var mid := door.call(&"doorway_point") as Vector3
			if not b.holds_point(mid, DOOR_REACH_M):
				continue
			var normal := door.call(&"passage_normal") as Vector3
			if normal == Vector3.ZERO:
				unbound = true
				continue
			normal = normal.normalized()
			if b.holds_point(mid + normal * DOOR_PROBE_M) == b.holds_point(mid - normal * DOOR_PROBE_M):
				continue
			var pin := WorldWaypointLayer.anchor_of(door)
			_add_door(ground if b.to_local(mid).y <= b.interior_min.y + GROUND_DOOR_M else upper, pin)
	# Open doorways: a street-level shell opening with no door hung in it.
	for box: AABB in b.shell_openings:
		if box.position.y > b.interior_min.y + 0.3:
			continue
		var gap := WorldWaypointLayer.anchor_spot(b.to_global(Vector3(box.get_center().x, box.position.y,
			box.get_center().z)))
		if ground.all(func(p: Vector3) -> bool: return p.distance_to(gap) > PAIR_M):
			ground.append(gap)
	# A floor plan's ways in where nothing is hung (an open porch front).
	if ground.is_empty():
		for at: Vector3 in b.layout_ways_in():
			_add_door(ground, WorldWaypointLayer.anchor_spot(at))
	var found := ground if not ground.is_empty() else upper
	# Kept for good once every door near the building has bound its panel;
	# else looked for again after RETRY_MS.
	_doors[key] = {"points": found, "at": -1 if not found.is_empty() and not unbound else now}
	return found


## Adds [param pin] to [param doors]; the two leaves of a double door
## ([constant PAIR_M] apart) become one pin between them.
static func _add_door(doors: Array[Vector3], pin: Vector3) -> void:
	for i in doors.size():
		if doors[i].distance_to(pin) <= PAIR_M:
			doors[i] = (doors[i] + pin) * 0.5
			return
	doors.append(pin)


## [param pins] (built for the local player at [param from]) with every pin
## whose target sits inside a space the player is not in moved to that
## space's way in ([method way_in]): `world` is the entrance, `target` the
## real spot (the map shows both), `via` the kind. A moved pin keeps its
## label and shows its caption and distance; two pins led to one door show
## once (the first).
static func route(pins: Array[Dictionary], from: Vector3, tree: SceneTree) -> Array[Dictionary]:
	if not enabled or from == Vector3.ZERO or tree == null:
		return pins
	var out: Array[Dictionary] = []
	var taken := {}
	for wp: Dictionary in pins:
		var at: Vector3 = wp.get("world", Vector3.ZERO)
		var way := {} if bool(wp.get(STAY, false)) else way_in(at, from, tree)
		if way.is_empty():
			out.append(wp)
			taken[Vector3i((at * 10.0).round())] = true
			continue
		var door: Vector3 = way["world"]
		var key := Vector3i((door * 10.0).round())
		if taken.has(key):
			continue
		taken[key] = true
		var moved := wp.duplicate()
		moved["world"] = door
		moved["target"] = at
		moved["via"] = way["via"]
		moved.erase("bare")
		out.append(moved)
	return out
