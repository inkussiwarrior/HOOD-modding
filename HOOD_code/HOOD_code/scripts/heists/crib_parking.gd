class_name CribParking
extends RefCounted
## Brings the household's own cars home after a job (0.14.12). When a heist or
## mission ends and the crew is moved into Kastel HQ ([method
## Heists.send_crew_home], under the summary's fade), every owned car
## ([member Vehicle.net_owned]) left away from the crib (the bomb jobs' garage
## roof, a mission yard) is parked on the street in front of the PlayersGarage.
##
## Spots are worked out from the map, not authored: along the crib's front
## wall, [constant NEAR_KERB] m out from its garage door (then the far kerb),
## every metre either way up to [constant REACH], nearest the door first. On
## Brookhatten that is three spots on the crib's kerb west of the door and one
## across the street (the east side has the Kastel yard sockets, stairs and
## shop clutter). A spot is kept only when the road
## under the whole car is flat and at the door's level, the car-sized box over
## it is empty (walls, poles, props, people, other cars: [constant MASK]), it
## is outside every building, clear of the crib's doors, of the Kastel drop-off,
## line-up and taxi stop, and off the traffic lines; chosen spots on one kerb
## sit [constant STEP] m apart, so two cars never touch. Cars with anyone aboard,
## wrecks, police, traffic and job cars are never moved. Host only; the car's
## pose replicates on its Sync like any park and saves with the household.

## An owned car closer than this (flat metres) to the crib's garage door is
## already home.
const HOME_RANGE := 35.0
## Centre lines tried for the parked cars, metres out from the crib's front
## wall: the near kerb (closest that fits first), then the far one. A spot
## also keeps [constant TRAFFIC_CLEAR] off every traffic line.
const NEAR_KERB: Array[float] = [1.7, 2.0, 2.3, 2.6, 2.9, 3.2]
const FAR_KERB: Array[float] = [6.8, 7.1, 7.4, 7.7, 8.0, 8.3, 8.6]
## Spots are tried every [constant SCAN_STEP] m along the street, either way.
const REACH := 40.0
const SCAN_STEP := 1.0
## Centre to centre along the street between two parked cars (the box is
## [constant BOX].z long, so 0.9 m stays between bumpers at worst).
const STEP := 7.5
## The parking box: across, up, along (m), lifted [constant LIFT] off the road
## so the kerb and the road never count. Fits the longest car (the van).
const BOX := Vector3(2.8, 2.2, 6.6)
const LIFT := 0.35
## What blocks a spot: the map (walls, poles, stairs), players, NPCs, placed
## props, loose items, cars.
const MASK := 1 | 2 | 4 | 16 | 64 | 128
## The road under the spot is within this of the door's floor, and its corners
## within [constant FLAT] of its middle.
const LEVEL := 0.6
const FLAT := 0.3
## Room kept in front of each crib door, along the street, past the car's end:
## a walk-in door, and the garage door (wide, and cars turn in through it).
const DOOR_CLEAR := 1.5
const GARAGE_CLEAR := 4.0
## Flat metres kept between a spot and the Kastel sockets the jobs use.
const SOCKET_CLEAR := 7.0
## Flat metres kept between a spot and a traffic line.
const TRAFFIC_CLEAR := 2.9
## Toast on every screen when at least one car was brought back.
const HOME_TEXT := "Your cars were brought back to the crib."

const _KEEP_CLEAR_SOCKETS: Array[StringName] = [&"kastel_dropoff", &"heist_lineup", &"taxi_kastel"]

# --- The ride home behind the HEIST / MISSION COMPLETE line-up --------------
## Flat metres from the line-up a car can be the crew's ride home.
const LINEUP_REACH := 30.0
## A car rolling faster than this (m/s) is parked even with nobody aboard.
const ROLLING_SPEED := 0.6
## Cars parked behind the line at most (the nearest ones).
const LINEUP_MAX_CARS := 3
## Metres behind the middle of the line (the `heist_lineup` socket, away
## from the camera) a car's centre may park, nearest first, and sideways
## along the line either way. The first spot is straight behind the crew.
const LINEUP_BACK: Array[float] = [5.0, 5.8, 6.6, 7.6, 8.8, 10.2, 11.8, 13.6]
const LINEUP_SIDE: Array[float] = [0.0, 1.5, -1.5, 3.0, -3.0, 4.5, -4.5, 6.5, -6.5, 8.5, -8.5, 11.0, -11.0]
## Parked across the shot, turned this far (degrees) off square to the line:
## a natural parked angle, not a showroom one.
const LINEUP_ANGLE := 14.0
## Two parked cars keep this far apart, centre to centre, along the line and
## across it (one car's [constant BOX] turned [constant LINEUP_ANGLE]).
const LINEUP_GAP := Vector2(7.4, 3.6)


## Server: parks every owned car that is away from home on the crib's street.
## Returns the cars moved (a car with no free spot left stays where it is).
static func bring_cars_home(tree: SceneTree) -> Array[Vehicle]:
	var moved: Array[Vehicle] = []
	if tree == null:
		return moved
	var away := cars_away(tree)
	if away.is_empty():
		return moved
	var spots := street_spots(tree, away.size())
	for i in mini(away.size(), spots.size()):
		var car := away[i]
		var spot: Transform3D = spots[i]
		var along := -spot.basis.z
		car.park_on_ground(spot.origin, atan2(along.x, along.z))
		# Bodies whose model faces the other way turn round (as at the dealer).
		car._face_along(along)
		moved.append(car)
	return moved


## The owned cars a job end would bring home, nearest the crib last (so the
## spots nearest the door go to the cars from furthest away).
static func cars_away(tree: SceneTree) -> Array[Vehicle]:
	var out: Array[Vehicle] = []
	var anchor := home_anchor(tree)
	if anchor == Transform3D():
		return out
	for node: Node in tree.get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car == null or not movable(car):
			continue
		if _flat(car.global_position - anchor.origin).length() <= HOME_RANGE:
			continue
		out.append(car)
	out.sort_custom(func(a: Vehicle, b: Vehicle) -> bool:
		return _flat(a.global_position - anchor.origin).length() > _flat(b.global_position - anchor.origin).length())
	return out


## The household's own car, empty, whole, not police, traffic or a job's,
## and not parked inside one of the household's buildings.
static func movable(car: Vehicle) -> bool:
	if car == null or not is_instance_valid(car) or not car.is_inside_tree() or car.is_queued_for_deletion():
		return false
	if not car.is_owned() or car.is_wrecked() or car.is_occupied() or car.net_driver != 0:
		return false
	if car.has_meta(&"police_owned") or car.has_meta(&"quest_no_save") or car._is_traffic():
		return false
	return not car.parked_at_home()


## The crib's garage door, turned so +Z points out into the street and +X runs
## along it. Identity when the map has no crib. [param garage] another garage
## building instead (a bought one: same `Shell/GarageDoor` layout).
static func home_anchor(tree: SceneTree, garage: BuildingInterior = null) -> Transform3D:
	var crib := garage if garage != null else Story.players_garage(tree)
	if crib == null or not crib.is_inside_tree():
		return Transform3D()
	var door := crib.get_node_or_null(^"Shell/GarageDoor") as Node3D
	var at := door.global_position if door != null else crib.global_position
	var out := _flat(crib.global_basis.z).normalized()
	if out == Vector3.ZERO:
		out = Vector3.BACK
	# The street is the side of the door outside the building.
	if crib.holds_point(at + out * 3.0 + Vector3.UP):
		out = -out
	return Transform3D(Basis(out.cross(Vector3.UP).normalized() * -1.0, Vector3.UP, out), at)


## Where the HEIST / MISSION COMPLETE line-up stands ([HeistSummaryWindow]):
## the `heist_lineup` socket, its -Z the way the crew faces and the camera
## comes from; else 6 m off the drop-off, else the map's spawn.
static func lineup_anchor(tree: SceneTree) -> Transform3D:
	var socket := QuestSocket.first_of(QuestSocket.HEIST_LINEUP, tree)
	if socket != null:
		return socket.global_transform
	var drop := QuestSocket.first_of(QuestSocket.KASTEL_DROPOFF, tree)
	if drop != null:
		return drop.global_transform.translated(Vector3(0.0, 0.0, 6.0))
	if WorldRuntime.current == null:
		return Transform3D()
	return Transform3D(Basis.IDENTITY, WorldRuntime.current.default_spawn_position())


## Server, as the summary starts (a heist in, a mission done or failed): the
## crew's ride home near the line-up (a car with anyone aboard, or still
## rolling; [method lineup_cars]) is parked behind the crew, stopped, on its
## tyres, turned [constant LINEUP_ANGLE] off square to the line, in a spot
## whose car box is empty ([method lineup_spots]). Anyone aboard is put out
## first ([method Vehicle.park_on_ground]); their real bodies are off screen
## for the shot and go home with the rest of the crew at its end. A car with
## no free spot is still stopped where it is. The pose replicates on the car's
## Sync like any park. Returns the cars parked behind the line.
static func park_behind_lineup(tree: SceneTree) -> Array[Vehicle]:
	var parked: Array[Vehicle] = []
	if tree == null:
		return parked
	var anchor := lineup_anchor(tree)
	var cars := lineup_cars(tree, anchor)
	if cars.is_empty():
		return parked
	var skip: Array[RID] = []
	for car: Vehicle in cars:
		skip.append(car.get_rid())
		for peer: Variant in car.net_occupants:
			var rider := NetUtil.player_for_peer(int(peer))
			if rider != null:
				skip.append(rider.get_rid())
	var spots := lineup_spots(tree, anchor, cars.size(), skip)
	for i in cars.size():
		var car := cars[i]
		if i >= spots.size():
			# Nowhere free behind the line: stopped where it stands (the summary
			# keeps it out of the shot like any other car near the line).
			car.park_on_ground(car.global_position, car.global_rotation.y)
			continue
		var spot: Transform3D = spots[i]
		var along := -spot.basis.z
		car.park_on_ground(spot.origin, atan2(along.x, along.z))
		# Bodies whose model faces the other way turn round (as at the dealer).
		car._face_along(along)
		parked.append(car)
	return parked


## The cars [method park_behind_lineup] parks: within [constant LINEUP_REACH]
## of the line-up, with anyone aboard or rolling faster than
## [constant ROLLING_SPEED]; not wrecks, police or traffic. Nearest first, at
## most [constant LINEUP_MAX_CARS].
static func lineup_cars(tree: SceneTree, anchor: Transform3D) -> Array[Vehicle]:
	var out: Array[Vehicle] = []
	for node: Node in tree.get_nodes_in_group(Vehicle.GROUP):
		var car := node as Vehicle
		if car == null or not is_instance_valid(car) or not car.is_inside_tree() or car.is_queued_for_deletion():
			continue
		if car.is_wrecked() or car.has_meta(&"police_owned") or car._is_traffic():
			continue
		# A mission van the chop shop takes at the end is gone in a moment.
		if car.has_meta(MissionRunner.RETIRED_META):
			continue
		if _flat(car.global_position - anchor.origin).length() > LINEUP_REACH:
			continue
		var rolling := maxf(car.linear_velocity.length(), absf(car.net_speed)) > ROLLING_SPEED
		if not car.is_occupied() and car.net_driver == 0 and not rolling:
			continue
		out.append(car)
	out.sort_custom(func(a: Vehicle, b: Vehicle) -> bool:
		return _flat(a.global_position - anchor.origin).length() < _flat(b.global_position - anchor.origin).length())
	if out.size() > LINEUP_MAX_CARS:
		out.resize(LINEUP_MAX_CARS)
	return out


## Up to [param count] parking poses behind the line-up at [param anchor]:
## [constant LINEUP_BACK] metres back from the line (away from the camera) and
## [constant LINEUP_SIDE] along it, nearest the spot straight behind the crew
## first. Each one heads along the line, turned [constant LINEUP_ANGLE] (the
## turn alternates per car), and passes [method _spot_at]: road under the
## whole car level with the line-up's floor, outdoors, and the car box empty
## of walls, people, props, loose items and other cars ([param skip]: the cars
## being moved and their riders). Spots keep [constant LINEUP_GAP] apart.
## Each basis' -Z is the car's heading.
static func lineup_spots(tree: SceneTree, anchor: Transform3D, count: int,
		skip: Array[RID] = [], why: Array = []) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	if tree == null or count <= 0 or WorldRuntime.current == null:
		return out
	var world := WorldRuntime.current.get_world_3d()
	if world == null:
		return out
	var space := world.direct_space_state
	var forward := _flat(-anchor.basis.z)
	forward = forward.normalized() if forward.length_squared() > 0.0001 else Vector3.FORWARD
	var line := forward.cross(Vector3.UP).normalized()
	var floor_y := anchor.origin.y
	var ground := _ground(space, anchor.origin, anchor.origin.y)
	if not is_nan(ground):
		floor_y = ground
	var candidates: Array[Vector2] = []
	for back: float in LINEUP_BACK:
		for side: float in LINEUP_SIDE:
			candidates.append(Vector2(side, back))
	candidates.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		return Vector2(a.x, a.y - LINEUP_BACK[0]).length() < Vector2(b.x, b.y - LINEUP_BACK[0]).length())
	for c: Vector2 in candidates:
		if out.size() >= count:
			break
		var centre := anchor.origin + line * c.x - forward * c.y
		var taken := false
		for spot: Transform3D in out:
			var gap := spot.origin - centre
			if absf(gap.dot(line)) < LINEUP_GAP.x and absf(gap.dot(forward)) < LINEUP_GAP.y:
				taken = true
				break
		if taken:
			continue
		var turn := deg_to_rad(LINEUP_ANGLE) * (1.0 if out.size() % 2 == 0 else -1.0)
		var along := line.rotated(Vector3.UP, turn)
		var spot := _spot_at(space, tree, centre, along, floor_y, why, c.x, skip)
		if spot != Transform3D():
			out.append(spot)
	return out


## Up to [param count] free spots on the crib's street, nearest the garage
## door first, [constant STEP] m apart. Each basis' -Z is the car's heading
## (along the street). [param why] (debug, smoke) collects why spots failed.
## [param garage]: the street of that garage building instead of the crib's
## ([method home_anchor]).
static func street_spots(tree: SceneTree, count: int, why: Array = [],
		garage: BuildingInterior = null) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	var anchor := home_anchor(tree, garage)
	if anchor == Transform3D() or count <= 0:
		return out
	var crib := garage if garage != null else Story.players_garage(tree)
	var world := crib.get_world_3d()
	if world == null:
		return out
	var space := world.direct_space_state
	var doors := _door_offsets(crib, anchor)
	var keep: Array[Vector3] = []
	for id: StringName in _KEEP_CLEAR_SOCKETS:
		for socket: Node3D in QuestSocket.all_of(id, tree):
			keep.append(socket.global_position)
	var lanes: Array[MavsTrafficPath] = []
	for node: Node in tree.get_nodes_in_group(MavsTrafficPath.GROUP):
		if node is MavsTrafficPath:
			lanes.append(node as MavsTrafficPath)
	var along := anchor.basis.x
	var steps := int(REACH / SCAN_STEP)
	var offsets: Array[float] = [0.0]
	for i in range(1, steps + 1):
		offsets.append(float(i) * SCAN_STEP)
		offsets.append(-float(i) * SCAN_STEP)
	# The kerb by the crib first, every spot along it; then the far kerb.
	for row: Array in [NEAR_KERB, FAR_KERB]:
		for s: float in offsets:
			if out.size() >= count:
				return out
			if not _clear_of_doors(s, doors):
				_note(why, s, "door")  # NO_TRANSLATE
				continue
			for kerb: Variant in row:
				var centre := anchor.origin + along * s + anchor.basis.z * float(kerb)
				if not _clear_of(centre, keep, SOCKET_CLEAR):
					_note(why, s, "socket")  # NO_TRANSLATE
					continue
				if not _off_traffic(centre, lanes):
					_note(why, s, "traffic %.1f" % float(kerb))  # NO_TRANSLATE
					continue
				var taken_near := false
				for taken: Transform3D in out:
					var gap := taken.origin - centre
					if absf(gap.dot(along)) < STEP and absf(gap.dot(anchor.basis.z)) < BOX.x + 0.6:
						taken_near = true
						break
				if taken_near:
					break
				var spot := _spot_at(space, tree, centre, along, anchor.origin.y, why, s)
				if spot != Transform3D():
					out.append(spot)
					break
	return out


static func _note(why: Array, s: float, reason: String) -> void:
	if why != null and why.size() < 400:
		why.append("%.0f %s" % [s, reason])


## The parking pose at [param centre] (on the road, heading [param along]) or
## identity when the road there is missing, sloped, off level, indoors or the
## box over it is not empty. [param skip]: bodies the box may overlap (cars
## about to move away).
static func _spot_at(space: PhysicsDirectSpaceState3D, tree: SceneTree, centre: Vector3, along: Vector3,
		floor_y: float, why: Array, s: float, skip: Array[RID] = []) -> Transform3D:
	var mid := _ground(space, centre, floor_y)
	if is_nan(mid) or absf(mid - floor_y) > LEVEL:
		_note(why, s, "level")  # NO_TRANSLATE
		return Transform3D()
	var side := along.cross(Vector3.UP).normalized()
	for corner: Vector3 in [along * BOX.z * 0.5 + side * BOX.x * 0.5, along * BOX.z * 0.5 - side * BOX.x * 0.5,
			-along * BOX.z * 0.5 + side * BOX.x * 0.5, -along * BOX.z * 0.5 - side * BOX.x * 0.5]:
		var y := _ground(space, centre + corner, floor_y)
		if is_nan(y) or absf(y - mid) > FLAT:
			_note(why, s, "slope")  # NO_TRANSLATE
			return Transform3D()
	var at := Vector3(centre.x, mid, centre.z)
	if BuildingInterior.around(at + Vector3.UP, tree) != null:
		_note(why, s, "indoors")  # NO_TRANSLATE
		return Transform3D()
	var basis := Basis(side, Vector3.UP, -along).orthonormalized()
	var box := BoxShape3D.new()
	box.size = BOX
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.transform = Transform3D(basis, at + Vector3.UP * (LIFT + BOX.y * 0.5))
	query.collision_mask = MASK
	query.exclude = skip
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var hits := space.intersect_shape(query, 1)
	if not hits.is_empty():
		var who: Variant = hits[0].get("collider")
		_note(why, s, "blocked %s" % [(who as Node).name if who is Node else "?"])  # NO_TRANSLATE
		return Transform3D()
	return Transform3D(basis, at)


## Floor height under [param at] (map layer), searched from a little over the
## door's floor so a roof or bridge overhead is not read; NAN when none.
static func _ground(space: PhysicsDirectSpaceState3D, at: Vector3, floor_y: float) -> float:
	var from := Vector3(at.x, floor_y + 1.5, at.z)
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.5, 1)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return NAN
	return (hit["position"] as Vector3).y


## Street offsets (along [param anchor]'s X) of the crib's walk-in doors (the
## garage door is the anchor, offset 0).
static func _door_offsets(crib: Node3D, anchor: Transform3D) -> Array[float]:
	var out: Array[float] = []
	var shell := crib.get_node_or_null(^"Shell")
	if shell == null:
		return out
	for child: Node in shell.get_children():
		var door := child as Node3D
		if door == null or door.name == &"GarageDoor" or not String(door.name).to_lower().contains("door"):
			continue
		out.append((door.global_position - anchor.origin).dot(anchor.basis.x))
	return out


static func _clear_of_doors(s: float, doors: Array[float]) -> bool:
	if absf(s) < BOX.z * 0.5 + GARAGE_CLEAR:
		return false
	for d: float in doors:
		if absf(s - d) < BOX.z * 0.5 + DOOR_CLEAR:
			return false
	return true


static func _clear_of(at: Vector3, points: Array[Vector3], range_: float) -> bool:
	for p: Vector3 in points:
		if _flat(p - at).length() < range_:
			return false
	return true


static func _off_traffic(at: Vector3, lanes: Array[MavsTrafficPath]) -> bool:
	for lane: MavsTrafficPath in lanes:
		if is_instance_valid(lane) and lane.is_inside_tree() and lane.distance_to(at + Vector3.UP * 0.5) < TRAFFIC_CLEAR:
			return false
	return true


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)
