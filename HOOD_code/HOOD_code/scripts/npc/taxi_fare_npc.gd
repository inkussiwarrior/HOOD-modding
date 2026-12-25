class_name TaxiFareNpc
extends Npc

## A fare on the Taxi Driver job ([TaxiShift]): somebody who called a cab.
## Spawned and steered by the host's [TaxiShift]; nothing else makes these.
##
## They wait at the kerb on their phone ([constant Fare.WAIT], a short walk
## there first when they spawned out of sight, [constant Fare.TO_STAND]).
## When the cab stops beside them they shout for it and walk to its
## passenger door ([constant Fare.TO_CAB]), the door opens and they sit in
## the back seat behind the front passenger ([constant Fare.SEATED]), visible
## through the windows. At the drop-off they get out of the same door, walk
## off ([constant Fare.LEAVING]) and despawn once nobody is looking.
##
## Server-authoritative. [member net_fare] and [member net_ride] (the cab's
## node name) replicate on change and with the spawn, so a late joiner sees
## a seated fare in the cab. While seated every peer pins the body to the
## cab's drawn pose each frame, so it rides along without lagging behind the
## streamed NPC position.

enum Fare { WAIT, TO_STAND, TO_CAB, SEATED, LEAVING }

## The cab door a fare gets in and out by (the kerb side of a right-hand road).
const DOOR := &"Door_FR"
## Flat metres from the spot outside the door that count as at the door.
const BOARD_REACH := 1.1
## Seconds walking to the cab before they just hop in (a car parked where the
## walk can't reach the door).
const BOARD_GIVE_UP := 12.0
## Seconds walking to the kerb spot before they wait wherever they got to.
const STAND_GIVE_UP := 20.0
## Seconds the door stays open around getting in or out.
const DOOR_SECONDS := 0.8
## Rear seat behind the front passenger, from the car's driver seat guess
## ([member Vehicle.seat_offset]): mirrored across, a row further back. Its
## height comes from the cab's own body ([method rear_seat_fit]).
const REAR_ROW := 0.75
const REAR_INSET := 0.03
## Seated in a cab the hips sit [constant HIP_OVER_FLOOR] over its floor (the
## body's underside, or a cargo floor above it), never under
## [constant HIP_MIN_OVER_FLOOR], and at least [constant CROWN_ROOM] under the
## roof (head and hair, sit pose leaning back). The legs bend to fit
## ([method CharacterVisual.set_car_seat]), so no foot shows under the car and
## no head through the roof. A seat fixed at the driver guess's 0.42 m with a
## chair sit put the soles 0.26 m under the sedan's body.
const HIP_OVER_FLOOR := 0.26
const HIP_MIN_OVER_FLOOR := 0.15
const CROWN_ROOM := 0.92
## The sit pose's hips over the seat point ([member CharacterVisual.sit_hip_lift]).
const SEAT_HIP_LIFT := 0.04
## Where the floor and roof are read: the feet's column this far ahead of the
## hips, the head's columns these offsets along the car.
const FOOT_REACH := 0.5
const HEAD_COLUMNS: Array[float] = [-0.15, 0.0, 0.1]
## Leaving: walk this far off, despawn after [constant LEAVE_MIN] s once no
## player sees them, or after [constant LEAVE_MAX] s regardless.
const LEAVE_RADIUS := 22.0
const LEAVE_SPEED := 1.6
const LEAVE_MIN := 6.0
const LEAVE_MAX := 30.0
## Seconds between "still getting somewhere?" checks on the way off.
const LEAVE_STALL := 3.0
## A player this close, or with a clear line to them within
## [constant SEEN_RANGE], sees them (no despawn in plain view).
const SEEN_NEAR := 12.0
const SEEN_RANGE := 55.0
## Seconds between back-seat lines.
const RIDE_TALK := Vector2(9.0, 18.0)

var fare_name := ""
var net_fare: int = Fare.WAIT
## The cab's node name while seated (found in [constant Vehicle.GROUP]), else "".
var net_ride: String = ""

## Host: where they wait for the cab and which way they look.
var _stand := Vector3.ZERO
var _stand_yaw := 0.0
var _cab: Vehicle
var _walk_left := 0.0
var _leave_left := 0.0
var _leave_dest := Vector3.ZERO
var _leave_from := Vector3.ZERO
var _leave_check := 0.0
var _talk_left := 0.0
## Every peer: the seat pose is applied (collider off, sit clip, render-driven).
var _shown_seated := false
var _ride_cache: Vehicle


## Spawned by a job: the floor guard watches it ([member Npc.floor_guarded]),
## like a crew, so it never stays fallen through the map.
func _init() -> void:
	floor_guarded = true


## The spawn payload's `client` carries the fare's name.
func set_client(id: StringName) -> void:
	fare_name = String(id)
	if is_inside_tree():
		_apply_name()


## Spawn payload: `fare_ride` (a cab's node name) puts them straight in the
## back seat (a shift loaded mid-ride), on every peer.
func apply_spawn_extra(data: Dictionary) -> void:
	var ride := String(data.get("fare_ride", ""))
	if not ride.is_empty():
		net_ride = ride
		net_fare = Fare.SEATED


func _apply_name() -> void:
	if fare_name.is_empty():
		return
	display_name = fare_name
	storage_label = "%s's pockets" % fare_name
	if name_tag != null:
		name_tag.text = fare_name
	if interactable != null:
		interactable.display_name = fare_name
		interactable.refresh_visuals()
	_refresh_living_interactable()


func _apply_archetype() -> void:
	super._apply_archetype()
	_apply_name()


func can_talk() -> bool:
	return health > 0.0 and net_fare != Fare.SEATED and net_fare != Fare.LEAVING


func _can_spot_guns() -> bool:
	return false


# --------------------------------------------------------------------------
# Host orders ([TaxiShift])
# --------------------------------------------------------------------------

## Host: wait at [param at] looking along [param yaw]; a fare spawned off
## the spot walks there first.
func server_wait_at(at: Vector3, yaw: float) -> void:
	_stand = at
	_stand_yaw = yaw
	post_yaw = yaw
	var flat := Vector2(at.x - global_position.x, at.z - global_position.z)
	_walk_left = STAND_GIVE_UP
	_set_fare(Fare.TO_STAND if flat.length() > 1.0 else Fare.WAIT)
	_hold_full()


## Host: the cab stopped close by: shout for it and walk to its door.
func server_hail(cab: Vehicle) -> void:
	if cab == null or is_dead() or (net_fare != Fare.WAIT and net_fare != Fare.TO_STAND):
		return
	_cab = cab
	_walk_left = BOARD_GIVE_UP
	_set_fare(Fare.TO_CAB)
	_close_talk()
	say_line(DialogueBank.random_line(&"taxi_fare", "hail"))
	_hold_full()


## Host: the cab drove off before they reached it: wait where they are.
func server_unhail() -> void:
	if net_fare != Fare.TO_CAB:
		return
	_cab = null
	_stand = global_position
	_set_fare(Fare.WAIT)


## Host: into the back seat of [param cab] (also the load path: no walk).
func server_seat(cab: Vehicle) -> void:
	if cab == null or is_dead():
		return
	_cab = cab
	net_ride = String(cab.name)
	_set_fare(Fare.SEATED)
	_close_talk()
	velocity = Vector3.ZERO
	_talk_left = randf_range(RIDE_TALK.x, RIDE_TALK.y)
	_swing_door(cab)
	_apply_seated(true)
	_place_on_seat()


## Host: out of the cab by its door, a line of thanks, then off down the street.
func server_alight() -> void:
	var cab := ride_cab()
	if net_fare == Fare.SEATED:
		var out := global_position
		if cab != null:
			out = cab.exit_position(DOOR)
			_swing_door(cab)
		var floor_at := NpcNav.closest_point(out) if NpcNav.is_ready() else out
		if floor_at.distance_to(out) < 2.5:
			out = floor_at
		net_ride = ""
		_set_fare(Fare.WAIT)
		_apply_seated(false)
		global_position = out
		net_position = out
		reset_physics_interpolation()
		say_line(DialogueBank.random_line(&"taxi_fare", "thanks"))
	server_leave()


## Host: walk off and despawn out of sight (shift over, ride done).
func server_leave() -> void:
	if net_fare == Fare.LEAVING:
		return
	if net_fare == Fare.SEATED:
		server_alight()
		return
	_cab = null
	pinned = false
	wander_radius = LEAVE_RADIUS
	home_position = global_position
	_leave_left = LEAVE_MAX
	_leave_dest = _pick_leave_point()
	_leave_from = global_position
	_leave_check = LEAVE_STALL
	_set_fare(Fare.LEAVING)
	_close_talk()
	_refresh_living_interactable()
	_hold_full()


func is_seated() -> bool:
	return net_fare == Fare.SEATED


func is_seated_in(cab: Vehicle) -> bool:
	return cab != null and net_fare == Fare.SEATED and net_ride == String(cab.name)


func is_leaving() -> bool:
	return net_fare == Fare.LEAVING


## Hurt, knocked down or dead: the ride is off.
func is_hurt() -> bool:
	return is_dead() or _ragdolling or health < max_health - 0.5


## The cab they sit in on this peer (found by name), or null.
func ride_cab() -> Vehicle:
	if net_ride.is_empty():
		return null
	if _ride_cache != null and is_instance_valid(_ride_cache) and String(_ride_cache.name) == net_ride:
		return _ride_cache
	_ride_cache = null
	if not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		if String(node.name) == net_ride and is_instance_valid(node):
			_ride_cache = node as Vehicle
			break
	return _ride_cache


func _set_fare(state: int) -> void:
	net_fare = state


func _swing_door(cab: Vehicle) -> void:
	if cab == null or not NetUtil.is_server(self):
		return
	cab._set_panel_target(DOOR, 1.0)
	var tree := get_tree()
	if tree == null:
		return
	# By id: the cab may be gone by then (a lambda capture of a freed car errors).
	var cab_id := cab.get_instance_id()
	tree.create_timer(DOOR_SECONDS).timeout.connect(func() -> void:
		var car := instance_from_id(cab_id) as Vehicle
		if car != null and car.is_inside_tree() and not car.is_wrecked():
			car._set_panel_target(DOOR, 0.0))


# --------------------------------------------------------------------------
# Every peer: riding in the back seat
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if net_fare == Fare.SEATED and not is_dead():
		_tick_seated(delta)
		return
	if _shown_seated:
		_apply_seated(false)
	super._physics_process(delta)


func _process(_delta: float) -> void:
	if _shown_seated:
		_place_on_seat()


func _tick_seated(delta: float) -> void:
	_asleep = false
	if not _shown_seated:
		_apply_seated(true)
	var cab := ride_cab()
	if cab == null:
		# The cab is gone (towed, freed): out where they are.
		if NetUtil.is_server(self):
			server_alight()
		return
	_place_on_seat()
	_apply_cull()
	if not NetUtil.is_server(self):
		return
	net_position = global_position
	net_yaw = world_yaw()
	net_state = 0
	_talk_left -= delta
	if _talk_left <= 0.0:
		_talk_left = randf_range(RIDE_TALK.x, RIDE_TALK.y)
		if randf() < 0.5:
			say_line(DialogueBank.random_line(&"taxi_fare", "ride"))


## Seat pose on or off on this peer: no collision or prompt while seated,
## the sit clip, and the body drawn where it is set each frame.
func _apply_seated(on: bool) -> void:
	_shown_seated = on
	if collider != null:
		collider.disabled = on or _ragdolling
	if character != null:
		character.set_using_phone(false)
		character.set_seated(on)
		if not on:
			character.set_car_seat(NAN)
	if interactable != null:
		if on:
			interactable.enabled = false
		else:
			_refresh_living_interactable()
	PhysicsUtil.set_render_driven(self, on)
	if not on:
		# The seat pose is the cab's drawn transform, pitch and roll included
		# (a bounce, a kerb, a slope): out of it, stand up straight.
		stand_upright()
		reset_physics_interpolation()


## The back seat in the cab's drawn pose (render frames follow a streamed
## cab without lag), facing forward.
func _place_on_seat() -> void:
	var cab := ride_cab()
	if cab == null:
		return
	var seat := seat_transform(cab)
	global_transform = PhysicsUtil.drawn_transform(cab) * seat
	if character != null and character.is_seated() and not character.is_car_seated():
		# Legs bent to the floor under this seat (a client may see the fare
		# seated before the cab exists here).
		character.set_car_seat(rear_seat_fit(cab).y - seat.origin.y)


## The rear seat in [param cab]'s local space, facing its +Z (forward).
static func seat_transform(cab: Vehicle) -> Transform3D:
	var front := cab.seat_offset
	var at := Vector3(-(absf(front.x) + REAR_INSET), rear_seat_fit(cab).x - SEAT_HIP_LIFT, front.z - REAR_ROW)
	return Transform3D(Basis(Vector3.UP, PI), at)


## Rear seat heights in [param cab]'s space: x the hips, y the floor under
## the feet. Read once per car from its body mesh (straight down and up
## through the shell at the seat, a few hundred triangles), then kept on the
## car.
static func rear_seat_fit(cab: Vehicle) -> Vector2:
	if cab.has_meta(&"rear_seat_fit"):
		return cab.get_meta(&"rear_seat_fit")
	var front := cab.seat_offset
	var x := -(absf(front.x) + REAR_INSET)
	var z := front.z - REAR_ROW
	var faces := _body_faces(cab)
	var under := _column_hits(faces, x, z + FOOT_REACH)
	var floor_y := front.y - HIP_OVER_FLOOR
	var roof_y := INF
	if not under.is_empty():
		# The highest floor in the lower half (a van's cargo deck over its
		# underside), never the roof.
		var mid := (under[0] + under[-1]) * 0.5
		floor_y = under[0]
		for y: float in under:
			if y < mid:
				floor_y = y
	for dz: float in HEAD_COLUMNS:
		for y: float in _column_hits(faces, x, z + dz):
			if y > floor_y + CROWN_ROOM * 0.5:
				roof_y = minf(roof_y, y)
	var hip := maxf(floor_y + HIP_OVER_FLOOR, floor_y + HIP_MIN_OVER_FLOOR)
	hip = minf(hip, roof_y - CROWN_ROOM)
	var fit := Vector2(hip, floor_y)
	if not under.is_empty():
		cab.set_meta(&"rear_seat_fit", fit)
	return fit


## The car's shell (every mesh of its model but the wheels and hidden mod
## parts) as triangles in its space. The model itself may be hidden (culled).
static func _body_faces(cab: Vehicle) -> PackedVector3Array:
	var faces := PackedVector3Array()
	var to_cab := cab.global_transform.affine_inverse()
	var model: Node = cab._model if cab._model != null else cab
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_node := node as MeshInstance3D
		if mesh_node.mesh == null or String(mesh_node.name).begins_with("Wheel") or not _shown_under(mesh_node, model):
			continue
		var xf := to_cab * mesh_node.global_transform
		for v: Vector3 in mesh_node.mesh.get_faces():
			faces.append(xf * v)
	return faces


static func _shown_under(node: Node, top: Node) -> bool:
	while node != null and node != top:
		if node is Node3D and not (node as Node3D).visible:
			return false
		node = node.get_parent()
	return true


## Heights where a vertical line at ([param x], [param z]) crosses [param faces], low to high.
static func _column_hits(faces: PackedVector3Array, x: float, z: float) -> Array[float]:
	var hits: Array[float] = []
	var from := Vector3(x, 50.0, z)
	for i in range(0, faces.size() - 2, 3):
		var hit: Variant = Geometry3D.ray_intersects_triangle(from, Vector3.DOWN, faces[i], faces[i + 1], faces[i + 2])
		if hit != null:
			hits.append((hit as Vector3).y)
	hits.sort()
	return hits


# --------------------------------------------------------------------------
# Host: on foot
# --------------------------------------------------------------------------

func _needs_full_tick() -> bool:
	return super._needs_full_tick() or net_fare == Fare.TO_CAB or net_fare == Fare.TO_STAND


## Only a fare waiting at the kerb may sleep far from everyone: one walking
## off has to keep its despawn clock running.
func _can_freeze() -> bool:
	return net_fare == Fare.WAIT and super._can_freeze()


func _simulate(delta: float) -> void:
	if _panic_left > 0.0 or _brawl_peer != 0 or _calling_peer != 0:
		super._simulate(delta)
		return
	match net_fare:
		Fare.WAIT:
			if _talking_to != 0:
				super._simulate(delta)
				return
			_stand_still(delta)
		Fare.TO_STAND:
			_walk_left -= delta
			if _walk(_stand, delta, walk_speed) or _walk_left <= 0.0:
				# There, or the walk got nowhere: wait right here.
				if _walk_left <= 0.0:
					_stand = global_position
				_set_fare(Fare.WAIT)
		Fare.TO_CAB:
			_tick_to_cab(delta)
		Fare.LEAVING:
			_tick_leave(delta)
		_:
			return
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0
	if _state == 1:
		nav.move(delta)
	net_position = global_position
	net_yaw = world_yaw()
	net_state = _state


func _stand_still(delta: float) -> void:
	ped_stand(delta)
	if absf(angle_difference(world_yaw(), _stand_yaw)) > 0.002:
		set_world_yaw(lerp_angle(world_yaw(), _stand_yaw, 1.0 - exp(-4.0 * delta)))


func _walk(to: Vector3, delta: float, pace: float) -> bool:
	return ped_walk_toward(to, delta, pace)


func _tick_to_cab(delta: float) -> void:
	if _cab == null or not is_instance_valid(_cab) or _cab.is_wrecked():
		server_unhail()
		return
	_walk_left -= delta
	var door := _cab.exit_position(DOOR)
	var flat := Vector2(door.x - global_position.x, door.z - global_position.z)
	if flat.length() <= BOARD_REACH or _walk_left <= 0.0:
		server_seat(_cab)
		return
	door.y = global_position.y
	if _walk(door, delta, maxf(walk_speed, 1.7)):
		server_seat(_cab)


func _tick_leave(delta: float) -> void:
	_leave_left -= delta
	if _leave_left <= LEAVE_MAX - LEAVE_MIN and (_leave_left <= 0.0 or not _seen()):
		queue_free()
		return
	_leave_check -= delta
	var stalled := false
	if _leave_check <= 0.0:
		# Walked into a corner (or the planner had nothing): somewhere else.
		stalled = global_position.distance_to(_leave_from) < 0.5
		_leave_from = global_position
		_leave_check = LEAVE_STALL
	if _walk(_leave_dest, delta, LEAVE_SPEED) or stalled:
		_leave_dest = _pick_leave_point()


func _pick_leave_point() -> Vector3:
	var dest := NpcNav.random_reachable_point(global_position, LEAVE_RADIUS,
		global_position, 9.0, 10)
	if dest != Vector3.INF:
		return dest
	var angle := randf() * TAU
	var guess := global_position + Vector3(cos(angle), 0.0, sin(angle)) * randf_range(10.0, LEAVE_RADIUS)
	return NpcNav.closest_point(guess)


## True while any player is close or has a clear line to this body.
func _seen() -> bool:
	return TaxiShift.seen_by_players(self, global_position + Vector3.UP * 1.2, SEEN_NEAR, SEEN_RANGE)


func _update_visual() -> void:
	super._update_visual()
	if character != null and not _shown_seated and visual != null and visual.visible:
		character.set_using_phone(net_fare == Fare.WAIT and net_state == 0 and not is_dead() \
			and not _ragdolling)
