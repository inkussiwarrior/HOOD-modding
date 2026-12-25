@tool
class_name StorageVolume
extends Area3D

## Physical storage: a hollow box that real props are put into by hand.
##
## Car trunks, van cargo, cabinets, drawers and fridges all use this instead of
## a UI window. The box is the free space inside the container. Walls are built
## on every closed face (layer 10 "Storage"), so loose props bounce around in
## there for real. While a prop overlaps the volume it ignores the host's own
## hull (the cabinet box, the car chassis), which is how it gets inside.
##
## Once a prop sits still for [constant SETTLE_SECONDS] the server freezes it
## and pins it to [member anchor_path] (the van, the drawer tray), so it rides
## along with no physics and no pose traffic. Every peer pins its own copy from
## one attach RPC. Grabbing it (LMB) releases it back to physics.
##
## Size and open faces are editable in the inspector; the orange box gizmo is
## the free space, the open face is where things go in.

## Every peer: a prop was pinned inside or let go (a shopping cart's contents
## list, [ShoppingCart], follows this).
signal contents_changed

const GROUP := &"storage_volume"
## Layer 10. Interior walls and stored props. Loose items collide with it;
## players, cameras, NPCs and the interact ray do not.
const LAYER := 512
## PlacedProp + LooseItem: what can be put inside. Not Storage (512): that
## layer is every volume's kinematic walls and the props already stowed,
## which the volume tracks itself. Watching it made Jolt re-pair hundreds of
## sleeping wall bodies every second or two (30-60 ms physics hitches).
const BODY_MASK := 16 | 64
const SETTLE_SECONDS := 0.35
const SETTLE_SPEED := 0.12
const SETTLE_SPIN := 0.4
## Anchor drift (metres) that counts as "the container moved".
const MOVE_EPSILON := 0.002
const SNAPSHOT_RETRIES := 8
const CELL := 0.36
## Space left between boxes packed by [method stow_stacked].
const STACK_GAP := 0.03
const STORED_PRIORITY := 5
## A volume with nothing settling, not moving and no door changing stops its
## tick after this many quiet ones (a city holds over a thousand). Anything
## entering, a door / drawer / trunk moving ([method wake]) or the volume
## itself moving with props inside (a car driving off, a carried pan) starts
## it again.
const IDLE_AFTER := 30
## A container that starts moving re-sends its stored list at most this often.
const BROADCAST_GAP_MSEC := 2000
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## Toast when a drawer refuses something ([method takes_body]).
const TOO_BIG_TEXT := "Too big for a drawer."
## One refusal toast per prop this often (a jerry can bouncing in and out).
const REFUSE_TOAST_MSEC := 1500
## Who hears a refusal when nobody threw the prop in (m).
const REFUSE_RADIUS := 4.0
## Door walls ([method add_doors]) are at least this thick (m).
const DOOR_WALL_THICKNESS := 0.1
## A car trunk's cabin wall ([method add_cabin_wall]) is this thick (m).
const CABIN_WALL_THICKNESS := 0.12
## Room left round a stored model drawn to fit its furniture socket (m).
const FIT_MARGIN := 0.01

enum Face { TOP = 1, FRONT = 2, BACK = 4, LEFT = 8, RIGHT = 16, BOTTOM = 32 }

## Free space inside the container, centred on this node.
@export var size: Vector3 = Vector3(1.0, 0.5, 1.0):
	set(value):
		size = value.max(Vector3.ONE * 0.05)
		_rebuild_editor_gizmo()
## Faces without a wall. Top = +Y, Front = +Z, Back = -Z, Left = -X, Right = +X.
@export_flags("Top", "Front (+Z)", "Back (-Z)", "Left (-X)", "Right (+X)", "Bottom (-Y)") \
		var open_faces: int = Face.TOP:
	set(value):
		open_faces = value
		_rebuild_editor_gizmo()
## How far the catch zone pokes out of each open face. Props in that strip
## already pass through the host hull, so they can slide in.
@export_range(0.0, 1.0, 0.01) var entry_margin: float = 0.3
@export_range(0.01, 0.2, 0.005) var wall_thickness: float = 0.04
## Extra horizontal shelf plates, in metres up from the box floor.
@export var shelves: PackedFloat32Array = PackedFloat32Array()
## Vertical dividers, as local X positions.
@export var dividers: PackedFloat32Array = PackedFloat32Array()
## The node stored props ride on. Empty means this volume.
@export var anchor_path: NodePath
## The solid body props pass through while inside. Empty means the nearest
## PhysicsBody3D above this node.
@export var hull_path: NodePath
## A drawer tray ([Drawer], [StorageFurniture] trays): it takes only what fits
## a drawer ([method takes_body], [method ItemData.fits_drawer]); jerry cans,
## kits, printers, money bags and Stock.gom boxes go on shelves, in cabinets,
## fridges and trunks. Props already inside from an older save stay.
@export var drawer := false
## A car trunk in a hollow body: the car builds a wall on the +Z (cabin)
## face as wide and tall as its body, plus a floor out to the bumper
## ([method add_cabin_wall]), so a prop thrown in stays in the trunk.
@export var cabin_wall := false

## func() -> bool. While it returns false nothing new goes in, loose props are
## pinned where they are, and stored props cannot be aimed at.
var open_check: Callable
## Optional func(face: int) -> bool for containers with several doors (a van's
## rear and side doors): a prop only slips in through a face that is open.
var face_check: Callable

var _walls: AnimatableBody3D
var _catch_shape: CollisionShape3D
## Server: loose bodies inside, body -> seconds spent still.
var _tracked: Dictionary = {}
## Every peer: stored bodies, body -> transform in anchor space.
var _held: Dictionary = {}
## Every peer: bodies currently ignoring the hull.
var _excepted: Dictionary = {}
var _last_anchor: Transform3D
var _was_open := true
var _snapshot_tries := 0
var _editor_gizmo: MeshInstance3D
var _quiet_ticks := 0
var _was_moving := false
var _last_broadcast_msec := -BROADCAST_GAP_MSEC
## Ancestors with a save state ([method _mark_owners]), set on entering the tree.
var _save_owners: Array[Node] = []
## Door faces from [method add_doors]: [enum Face] bit -> sill depth (m), the
## floor strip between the box face and the hull's outside edge.
var _sills: Dictionary = {}
## [enum Face] bit -> the wall that stands on that box face while it is shut.
var _door_walls: Dictionary = {}
## Local top of the catch zone over an open top ([method add_cabin_wall]:
## the car's roof). INF: [member entry_margin] over the box.
var _catch_top := INF


func _ready() -> void:
	if Engine.is_editor_hint():
		_rebuild_editor_gizmo()
		return
	add_to_group(GROUP)
	collision_layer = 0
	collision_mask = BODY_MASK
	monitorable = false
	monitoring = true
	process_physics_priority = 20
	_build_catch_shape()
	_build_walls()
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	if not body_exited.is_connected(_on_body_exited):
		body_exited.connect(_on_body_exited)
	_last_anchor = _anchor_xform()
	_was_open = is_open()
	set_physics_process(true)
	if not NetUtil.is_server(self, true) and multiplayer.multiplayer_peer != null:
		_request_snapshot.call_deferred()


# --------------------------------------------------------------------------
# Public surface
# --------------------------------------------------------------------------

func is_open() -> bool:
	if open_check.is_valid():
		return bool(open_check.call())
	return true


## Back to a full-rate tick right away (door, drawer or trunk moving,
## something going in or out).
func wake() -> void:
	_quiet_ticks = 0
	_mark_owners()
	if is_physics_processing() or Engine.is_editor_hint():
		return
	# Nothing rode along while it slept (an empty trunk on a car that drove
	# about): that is not a move, which would force-settle whatever is
	# going in right now where it hangs.
	if _held.is_empty() and is_inside_tree():
		_last_anchor = _anchor_xform()
	set_physics_process(true)


## An idle volume with props inside wakes when it moves: Area3D already gets
## transform notifications (the physics server needs them), so a car, tray or
## pan carrying it costs nothing while it stands still.
func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and not _held.is_empty() \
			and not is_physics_processing():
		wake()


func holds(body: Node) -> bool:
	return _held.has(body)


## Server: loose bodies inside that have not settled into storage yet (a
## save keeps them, [method SaveGame._settling_bodies]).
func settling_bodies() -> Array:
	return _tracked.keys()


func stored_bodies() -> Array:
	var out: Array = []
	for body: Variant in _held.keys():
		if is_instance_valid(body):
			out.append(body)
	return out


func count_item(item_id: StringName) -> int:
	var total := 0
	for body: Variant in stored_bodies():
		var pickup := body as ItemPickup
		if pickup != null and pickup.item_id == item_id:
			total += maxi(1, pickup.count)
	return total


## [param item_id] may go in here: anything, unless this is a [member drawer]
## and the item does not fit one ([method ItemData.fits_drawer]).
func takes(item_id: StringName) -> bool:
	if not drawer:
		return true
	var item := ItemDB.get_item(item_id) if ItemDB != null else null
	return item == null or item.fits_drawer()


## [param body] may go in here: a pickup by its item ([method takes]); a
## Stock.gom / job box ([StoreBox]) never fits a drawer; scene clutter does.
func takes_body(body: Node) -> bool:
	if not drawer:
		return true
	if body is ItemPickup:
		return takes((body as ItemPickup).item_id)
	return not (body is StoreBox)


## True when a free floor cell is left for [method stow_spawned].
func has_space() -> bool:
	return _free_cell() != Vector3.INF


## World point of the next free cell, or the box centre when it is full.
func free_slot_position() -> Vector3:
	var cell := _free_cell()
	return global_position if cell == Vector3.INF else to_global(cell)


## Server: drop a freshly spawned prop onto a free cell and pin it there.
## False when it does not fit ([method takes_body]) or the volume is full.
func stow_spawned(body: Node) -> bool:
	if not takes_body(body):
		return false
	return _stow_free_cell(body)


## [method stow_spawned] without the drawer check: old saves keep what they
## had inside ([method restore_from_save]).
func _stow_free_cell(body: Node) -> bool:
	if not NetUtil.is_server(self, true) or not _storable(body):
		return false
	var cell := _free_cell()
	if cell == Vector3.INF:
		return false
	var node := body as Node3D
	var lift := 0.0
	if body.has_method("drop_extent_y"):
		lift = float(body.call("drop_extent_y"))
	node.global_transform = Transform3D(global_basis.orthonormalized(), to_global(cell) + global_basis.y.normalized() * lift)
	_attach(body)
	return true


## Server: pin a freshly spawned prop at [param at] (world), e.g. a station's
## output socket.
func stow_at(body: Node, at: Transform3D) -> bool:
	if not NetUtil.is_server(self, true) or not _storable(body) or not takes_body(body):
		return false
	(body as Node3D).global_transform = at
	_attach(body)
	return true


## Server: pack same-sized boxes ([param box], local size) in rows from the
## front wall, layer on layer: slot [param index] of that grid. False once
## the grid is full.
func stow_stacked(body: Node, index: int, box: Vector3) -> bool:
	if not NetUtil.is_server(self, true) or not _storable(body) or not takes_body(body):
		return false
	var cell := stack_cell(index, box)
	if cell == Vector3.INF:
		return false
	(body as Node3D).global_transform = Transform3D(global_basis.orthonormalized(),
		to_global(cell + Vector3.UP * box.y * 0.5))
	_attach(body)
	return true


## Local floor point of slot [param index] of the stacking grid, or INF.
func stack_cell(index: int, box: Vector3) -> Vector3:
	var cols := maxi(1, int(size.x / (box.x + STACK_GAP)))
	var rows := maxi(1, int(size.z / (box.z + STACK_GAP)))
	var layers := maxi(1, int(size.y / (box.y + 0.005)))
	var per := cols * rows
	if index < 0 or index >= per * layers:
		return Vector3.INF
	var layer := index / per
	var row := (index % per) / cols
	var col := index % cols
	var h := size * 0.5
	var dx := size.x / float(cols)
	var dz := size.z / float(rows)
	# Front first: the back rows stay clear for whoever opens the doors.
	var front := 1.0 if open_faces & Face.BACK else -1.0
	return Vector3(-h.x + dx * (col + 0.5), -h.y + 0.01 + float(layer) * (box.y + 0.005),
		front * (h.z - dz * (row + 0.5)))


## Server: a prop that was put straight inside (not thrown through the
## opening) ignores the hull from its very first physics step and settles.
func accept(body: Node) -> void:
	if not NetUtil.is_server(self, true) or not _storable(body) or _held.has(body):
		return
	_set_except(body, true)
	_tracked[body] = 0.0
	wake()


## Server: re-scan what is overlapping right now (after a load or a teleport).
func catch_overlaps() -> void:
	# A build ghost's volumes stop monitoring; asking them is an engine error.
	if not NetUtil.is_server(self, true) or not monitoring or not is_inside_tree():
		return
	for body: Node3D in get_overlapping_bodies():
		_on_body_entered(body)


## The hold itself is going (its van was freed or respawned): let every
## stored prop go so none keeps a pointer to a freed hold.
func _exit_tree() -> void:
	for body: Variant in _held.keys():
		release(body)
	_tell_containers()


func _enter_tree() -> void:
	_tell_containers()


## Every [StorageContainer] above this volume caches its volume list.
func _tell_containers() -> void:
	# Containers are not tool scripts: in the editor they are placeholders.
	if Engine.is_editor_hint():
		return
	_save_owners.clear()
	var node := get_parent()
	while node != null:
		if node is StorageContainer and node.has_method(&"volumes_changed"):
			node.call(&"volumes_changed")
		if node.has_method(&"to_save_state"):
			_save_owners.append(node)
		node = node.get_parent()


## What is inside is part of the save state of the props above this volume
## (a cabinet, a car, a microwave): their autosave capture is stale now.
func _mark_owners() -> void:
	for node: Node in _save_owners:
		SaveGame.mark_dirty(node)


## Server: let go of a stored prop (it was grabbed, banked, or freed).
func release(body: Node) -> void:
	if not _held.has(body):
		return
	wake()
	var was: Transform3D = _held[body]
	_held.erase(body)
	if not is_instance_valid(body):
		return
	_unmark(body)
	if not NetUtil.is_server(self, true):
		return
	_loosen_above(was, body)
	var rb := body as RigidBody3D
	var carried := body.has_meta(&"carrier_peer") and int(body.get_meta(&"carrier_peer")) != 0
	if rb != null and not carried and rb.is_inside_tree():
		if body.has_method("restore_collision"):
			body.call("restore_collision")
		rb.freeze = false
		rb.sleeping = false
	if rb != null and rb.is_inside_tree() and overlaps_body(rb):
		_tracked[body] = 0.0
	PhysicsUtil.flush_pose(body as Node3D, true, true)
	if multiplayer.multiplayer_peer != null and is_inside_tree():
		NetUtil.rpc_held(self, &"_rpc_detach", [body.get_path()])


## Server: a prop lifted out of a stack lets the ones resting on it drop back
## to physics, so they settle on whatever is under them instead of floating.
## [param _body] is the prop lifted out ([VehicleCargo] reads its box).
func _loosen_above(below: Transform3D, _body: Node = null) -> void:
	for body: Variant in _held.keys():
		if not _held.has(body) or not is_instance_valid(body):
			continue
		var local: Transform3D = _held[body]
		if local.origin.y <= below.origin.y + 0.1:
			continue
		if Vector2(local.origin.x - below.origin.x, local.origin.z - below.origin.z).length() > 0.4:
			continue
		release(body)


## New game: stored pickups are removed, stored clutter goes back to physics.
func clear_stowed() -> void:
	_mark_owners()
	for body: Variant in _held.keys():
		if not is_instance_valid(body):
			continue
		if body is ItemPickup and NetUtil.is_server(self, true):
			_held.erase(body)
			(body as Node).queue_free()
			continue
		release(body)
	_held.clear()
	_tracked.clear()


## Server: spill stored props as loose physics (the container is going away).
func spill_contents() -> void:
	if not NetUtil.is_server(self, true):
		return
	for body: Variant in _held.keys():
		if not is_instance_valid(body):
			continue
		release(body)
		_set_except(body, false)


## [param skip_unpaid]: shop goods not paid for stay out of the save (a
## shopping cart's basket: they go back on the shelf after a load).
func to_save_array(skip_unpaid: bool = false) -> Array:
	var out: Array = []
	for body: Variant in stored_bodies():
		var pickup := body as ItemPickup
		if pickup == null or pickup.item_id == &"" or pickup.count <= 0:
			continue
		if skip_unpaid and pickup.unpaid != "":
			continue
		if pickup.has_meta(&"quest_no_save"):
			continue
		var local: Transform3D = _held[body]
		var euler := local.basis.get_euler()
		var row := {
			"item": String(pickup.item_id),
			"count": pickup.count,
			"pos": [local.origin.x, local.origin.y, local.origin.z],
			"rot": [euler.x, euler.y, euler.z],
		}
		var inside := pickup.to_save_contents()
		if not inside.is_empty():
			row["contents"] = inside
		row.merge(Inventory.wear_extra(pickup.wear))
		row.merge(pickup.instance_state)
		out.append(row)
	return out


## Server: respawn saved pickups in place. Rows without a pose (old slot
## saves, old cargo sockets, migrated UI inventories) take free cells.
func restore_from_save(rows: Variant) -> void:
	if typeof(rows) != TYPE_ARRAY or not NetUtil.is_server(self, true):
		return
	if not is_inside_tree():
		restore_from_save.call_deferred(rows)
		return
	for row: Variant in rows:
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var data: Dictionary = row
		var item_id := StringName(str(data.get("item", data.get("id", ""))))
		var count := int(data.get("count", 1))
		if item_id == &"" or count <= 0 or not ItemDB.has_item(item_id):
			continue
		var pos: Variant = data.get("pos", null)
		if typeof(pos) == TYPE_ARRAY and (pos as Array).size() >= 3:
			var p: Array = pos
			var r: Array = data.get("rot", [0.0, 0.0, 0.0])
			var local := Transform3D(
				Basis.from_euler(Vector3(float(r[0]), float(r[1]), float(r[2]))),
				Vector3(float(p[0]), float(p[1]), float(p[2])))
			var at := _anchor_xform() * local
			var node := WorldRuntime.spawn_pickup(item_id, count, at.origin, Vector3.ZERO, -1, false)
			if node is Node3D:
				(node as Node3D).global_transform = at
				_attach(node)
				if node is ItemPickup and data.has("contents"):
					(node as ItemPickup).restore_contents(data["contents"])
				if node is ItemPickup:
					(node as ItemPickup).wear = Inventory.wear_of(data)
					(node as ItemPickup).instance_state = Inventory.instance_extra(data)
			continue
		var spawned := WorldRuntime.spawn_pickup(item_id, count, free_slot_position(), Vector3.ZERO, -1, false)
		if spawned is ItemPickup:
			(spawned as ItemPickup).wear = Inventory.wear_of(data)
			(spawned as ItemPickup).instance_state = Inventory.instance_extra(data)
		if spawned != null and not _stow_free_cell(spawned):
			# Full: leave it loose on top so nothing is lost.
			(spawned as Node3D).global_position = to_global(Vector3.UP * size.y * 0.5)


# --------------------------------------------------------------------------
# Body tracking
# --------------------------------------------------------------------------

func _storable(body: Node) -> bool:
	if body == null or not is_instance_valid(body) or not (body is RigidBody3D):
		return false
	if not body.is_in_group(CarryController.GROUP):
		return false
	if body == _hull() or body.has_meta(&"build_ghost"):
		return false
	if body.has_meta(&"cargo_hold"):
		var other: Variant = body.get_meta(&"cargo_hold")
		if is_instance_valid(other) and other != self:
			return false
	return true


func _on_body_entered(body: Node) -> void:
	if not _storable(body) or _held.has(body):
		return
	wake()
	if _entry_allowed(body as Node3D):
		_set_except(body, true)
	if NetUtil.is_server(self, true):
		_tracked[body] = 0.0


## May [param body] pass the hull where it is now? Inside the box: yes while
## open. In the strip outside a face: only if that face is open.
func _entry_allowed(body: Node3D) -> bool:
	if body == null:
		return false
	return _entry_allowed_at(body.global_position)


func _entry_allowed_at(point: Vector3) -> bool:
	if not is_open():
		return false
	if not face_check.is_valid() or _inside_core_at(point):
		return true
	var local := to_local(point)
	var h := size * 0.5
	var face := 0
	if local.y > h.y:
		face = Face.TOP
	elif local.y < -h.y:
		face = Face.BOTTOM
	elif local.z > h.z:
		face = Face.FRONT
	elif local.z < -h.z:
		face = Face.BACK
	elif local.x > h.x:
		face = Face.RIGHT
	elif local.x < -h.x:
		face = Face.LEFT
	return face == 0 or bool(face_check.call(face))


func _on_body_exited(body: Node) -> void:
	if _held.has(body):
		return
	_tracked.erase(body)
	_set_except(body, false)


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	var anchor := _anchor_xform()
	var moved := anchor.origin.distance_squared_to(_last_anchor.origin) > MOVE_EPSILON * MOVE_EPSILON \
		or not anchor.basis.is_equal_approx(_last_anchor.basis)
	var open := is_open()
	var changed := open != _was_open
	if not _door_walls.is_empty():
		_refresh_doors()
	if changed:
		_was_open = open
		_refresh_reach(open)
		if not open:
			_close_gate()
	if moved:
		_last_anchor = anchor
		_pin_all(anchor)
		if not _was_moving and not _held.is_empty() and NetUtil.is_server(self, true):
			_broadcast_snapshot()
	_was_moving = moved
	if NetUtil.is_server(self, true):
		_settle(delta, moved or not open)
	# Open or shut, nothing here needs a tick while nothing is loose inside:
	# entering is a signal, opening / shutting and moving wake it. An empty
	# trunk on a car driving about has nothing to carry.
	if changed or not _tracked.is_empty() or (moved and not _held.is_empty()):
		_quiet_ticks = 0
	else:
		_quiet_ticks += 1
		if _quiet_ticks >= IDLE_AFTER:
			set_physics_process(false)


func _settle(delta: float, force: bool) -> void:
	if _tracked.is_empty():
		return
	for body: Variant in _tracked.keys():
		if not is_instance_valid(body) or (body as Node).is_queued_for_deletion():
			_tracked.erase(body)
			continue
		var rb := body as RigidBody3D
		# Doors opening or shutting while a prop leans in the doorway: inside
		# the box it always ignores the hull, in the doorway only while open.
		_set_except(body, _inside_core(rb) or _entry_allowed(rb))
		if rb.has_meta(&"carrier_peer") and int(rb.get_meta(&"carrier_peer")) != 0:
			_tracked[body] = 0.0
			continue
		# Let go inside a van bay: a money bag or printer goes straight onto its
		# socket ([method _snap_loose]).
		if _snap_loose(rb):
			continue
		# Half on a shelf, its middle past the open front: it is on the shelf.
		var on_edge := not _inside_core(rb) and _rests_on_open_edge(rb)
		# A jerry can standing in a drawer pokes out of the top: its middle is
		# above the box, but it rests in there all the same and is refused.
		if not _inside_core(rb) and not on_edge and (takes_body(rb) or not is_open() or not _rests_in(rb)):
			_tracked[body] = 0.0
			continue
		if rb.has_meta(&"cargo_hold") and rb.get_meta(&"cargo_hold") != self:
			_tracked.erase(body)
			continue
		var still := rb.sleeping or rb.freeze or (rb.linear_velocity.length() < SETTLE_SPEED \
			and rb.angular_velocity.length() < SETTLE_SPIN)
		if not still and not force:
			_tracked[body] = 0.0
			continue
		var waited := float(_tracked[body]) + delta
		_tracked[body] = waited
		if force or waited >= SETTLE_SECONDS:
			if takes_body(rb):
				if on_edge:
					_slide_onto_shelf(rb)
				_attach(rb)
			else:
				_refuse(rb)


## Server: [param body] came to rest in a drawer it does not fit
## ([method takes_body]): it hops back out over the front edge and whoever
## put it there (else everyone near) hears [constant TOO_BIG_TEXT].
func _refuse(body: RigidBody3D) -> void:
	_tracked.erase(body)
	_set_except(body, false)
	var away := _out_direction(body)
	var h := size * 0.5
	var b := global_basis
	var reach := absf(away.dot(b.x.normalized())) * h.x * b.x.length() \
		+ absf(away.dot(b.z.normalized())) * h.z * b.z.length()
	var lift := float(body.call("drop_extent_y")) if body.has_method("drop_extent_y") else 0.2
	var top := global_position + b.y.normalized() * (h.y * b.y.length())
	body.global_position = top + away * (reach + lift + 0.12) + Vector3.UP * (lift + 0.05)
	body.reset_physics_interpolation()
	body.freeze = false
	body.sleeping = false
	body.angular_velocity = Vector3.ZERO
	body.linear_velocity = away * 1.2 + Vector3.UP * 0.6
	PhysicsUtil.flush_pose(body, true, true)
	var now := Time.get_ticks_msec()
	if now - int(body.get_meta(&"drawer_refused", -REFUSE_TOAST_MSEC)) < REFUSE_TOAST_MSEC:
		return
	body.set_meta(&"drawer_refused", now)
	refuse_toast(body, global_position)


## Out of the piece, level: from the furniture's middle toward this tray (a
## pulled-out drawer sits in front of it), else toward whoever put it in.
func _out_direction(body: Node) -> Vector3:
	var away := Vector3.ZERO
	var up := get_parent()
	while up != null and not (up is StorageContainer):
		up = up.get_parent()
	if up is Node3D:
		away = global_position - (up as Node3D).global_position
	away.y = 0.0
	if away.length_squared() < 0.0025:
		var who := NetUtil.player_for_peer(int(body.get_meta(&"last_carrier", 0)))
		away = (who.global_position - global_position) if who != null else global_basis.z
		away.y = 0.0
	return away.normalized() if away.length_squared() > 0.0001 else Vector3.FORWARD


## Server: [param text] ([constant TOO_BIG_TEXT]) to whoever last held
## [param body], else to every player within [constant REFUSE_RADIUS] of
## [param at].
func refuse_toast(body: Node, at: Vector3, text: String = TOO_BIG_TEXT) -> void:
	var peer := int(body.get_meta(&"last_carrier", 0)) if body != null else 0
	var thrower := NetUtil.player_for_peer(peer) if peer > 0 else null
	if thrower != null:
		thrower._toast_owner(text, UIManager.ToastKind.WARN)
		return
	for node: Node in get_tree().get_nodes_in_group(&"player"):
		var player := node as Player
		if player != null and player.global_position.distance_to(at) <= REFUSE_RADIUS:
			player._toast_owner(text, UIManager.ToastKind.WARN)


## Doors shut: anything loose that is only half inside stops ignoring the hull
## so it gets pushed out instead of sinking in.
func _close_gate() -> void:
	for body: Variant in _excepted.keys():
		if not is_instance_valid(body):
			_excepted.erase(body)
			continue
		if _held.has(body):
			continue
		if _inside_core(body as Node3D):
			continue
		if _entry_allowed(body as Node3D):
			continue
		_set_except(body, false)


## [param body]'s bottom (its middle less [method ItemPickup.drop_extent_y])
## is down inside the box, over its floor: a tall prop standing in an open
## drawer, not one lying on the furniture's top above it.
func _rests_in(body: Node3D) -> bool:
	var local := to_local(body.global_position)
	var lift := float(body.call("drop_extent_y")) if body.has_method("drop_extent_y") else 0.0
	var h := size * 0.5
	var bottom := local.y - lift / maxf(global_basis.y.length(), 0.001)
	return absf(local.x) <= h.x + 0.04 and absf(local.z) <= h.z + 0.04 		and bottom <= h.y and bottom >= -h.y - 0.1


## Furniture storage with no doors (a shelf unit's levels and top, an open
## sideboard shelf): [param body]'s box lies on one of its floors with its
## middle a little past an open side. Thrown or set on the front edge, such a
## prop stayed loose forever (and timed out like litter) while it looked
## stored. Drawers, doored cabinets, cars and pans keep the middle rule.
func _rests_on_open_edge(body: Node3D) -> bool:
	if drawer or open_check.is_valid() or face_check.is_valid() or not _door_walls.is_empty():
		return false
	if not (get_parent() is StorageContainer):
		return false
	var box := CarryController.body_box(body)
	if not box.has_volume():
		return false
	var local := global_transform.affine_inverse() * body.global_transform * box
	var h := size * 0.5
	var mid := local.get_center()
	if absf(mid.y) > h.y + 0.04:
		return false
	# A quarter of its width and depth over the floor at least: it lies on the
	# board's edge (a stack on the floor in front of the shelf does not).
	var over := local.intersection(AABB(-h, size))
	return over.has_volume() and over.size.x >= local.size.x * 0.25 and over.size.z >= local.size.z * 0.25


## Server: a prop resting on the open edge ([method _rests_on_open_edge])
## slides in until its middle is over the shelf, so it takes a socket like
## everything else stored there.
func _slide_onto_shelf(body: RigidBody3D) -> void:
	var local := to_local(body.global_position)
	var h := size * 0.5 - Vector3.ONE * 0.02
	var inside := Vector3(clampf(local.x, -h.x, h.x), local.y, clampf(local.z, -h.z, h.z))
	if inside.is_equal_approx(local):
		return
	body.global_position = to_global(inside)
	body.reset_physics_interpolation()


func _inside_core(body: Node3D) -> bool:
	return _inside_core_at(body.global_position)


func _inside_core_at(point: Vector3) -> bool:
	var local := to_local(point)
	var half := size * 0.5 + Vector3.ONE * 0.04
	if _sills.is_empty():
		return absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z
	# A door's sill is inside too: a prop set down in the doorway is stowed
	# (and tucked in, [method _tuck_inside]), not left loose on the threshold.
	var lo := -half
	var hi := half
	for face: int in _sills:
		var sill := float(_sills[face])
		match face:
			Face.BACK:
				lo.z -= sill
			Face.FRONT:
				hi.z += sill
			Face.LEFT:
				lo.x -= sill
			Face.RIGHT:
				hi.x += sill
	return local.x >= lo.x and local.x <= hi.x and absf(local.y) <= half.y \
		and local.z >= lo.z and local.z <= hi.z


## Hulls a prop at [param at] may pass through right now: open containers
## whose catch zone it is in. The carrier client sweeps its own copy with
## these left out, the way the server body ignores the hull of a volume it
## overlaps (collision exceptions do not reach shape queries). With
## [param body] its shapes' box must touch the zone, as the server's Area3D
## overlap counts it: a big prop (a money bag at the van's rear doors) stops
## on the hull with its centre still outside the zone. The held copy has no
## collision layer on the client, so the area itself never sees it there.
static func passable_hulls(tree: SceneTree, at: Vector3, body: Node3D = null) -> Array[RID]:
	var out: Array[RID] = []
	if tree == null:
		return out
	var box := CarryController.body_box(body) if body != null else AABB()
	var spread := box.size.length() * 0.5 + box.get_center().length()
	for node: Node in tree.get_nodes_in_group(GROUP):
		var volume := node as StorageVolume
		if volume == null or not volume.is_inside_tree():
			continue
		var reach := volume.size.length() * 0.5 + volume.entry_margin + 0.5 + spread
		if volume.global_position.distance_squared_to(at) > reach * reach:
			continue
		var zone := volume._catch_box().grow(0.12)
		if box.has_volume():
			var local := volume.global_transform.affine_inverse() \
				* Transform3D(body.global_basis, at) * box
			if not zone.intersects(local):
				continue
		elif not zone.has_point(volume.to_local(at)):
			continue
		if not volume._entry_allowed_at(at):
			continue
		var hull := volume._hull()
		if hull != null:
			out.append(hull.get_rid())
	return out


# --------------------------------------------------------------------------
# Attach / detach
# --------------------------------------------------------------------------

func _attach(body: Node) -> void:
	var rb := body as RigidBody3D
	if rb == null or not is_instance_valid(rb):
		return
	_tracked.erase(body)
	rb.linear_velocity = Vector3.ZERO
	rb.angular_velocity = Vector3.ZERO
	rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	rb.freeze = true
	_tuck_inside(rb)
	var local := _anchor_xform().affine_inverse() * rb.global_transform
	_mark(body, local)
	_set_except(body, true)
	if multiplayer.multiplayer_peer != null and is_inside_tree():
		NetUtil.rpc_held(self, &"_rpc_attach", [body.get_path(), local])


func _mark(body: Node, local: Transform3D) -> void:
	wake()
	_held[body] = local
	body.set_meta(&"cargo_hold", self)
	var rb := body as RigidBody3D
	if rb != null:
		rb.collision_layer = stored_layer(body)
	if body.has_method("set_cargo_stored"):
		body.call("set_cargo_stored", true)
	_fit_visual(body, local)
	_set_reachable(body, is_open())
	if not body.tree_exiting.is_connected(_on_held_gone):
		body.tree_exiting.connect(_on_held_gone.bind(body), CONNECT_ONE_SHOT)
	contents_changed.emit()


func _unmark(body: Node) -> void:
	wake()
	if body.has_meta(&"cargo_hold") and body.get_meta(&"cargo_hold") == self:
		body.remove_meta(&"cargo_hold")
	if body.has_method("set_cargo_stored"):
		body.call("set_cargo_stored", false)
	_set_reachable(body, true)
	if body.tree_exiting.is_connected(_on_held_gone):
		body.tree_exiting.disconnect(_on_held_gone)
	var n3 := body as Node3D
	if n3 != null:
		PhysicsUtil.set_render_driven(n3, false)
		# Clients interpolate toward the last streamed pose. Start from here
		# so a freed prop does not fly back to where it was before stowing.
		n3.set("net_position", n3.global_position)
		n3.set("net_rotation", n3.rotation)
	contents_changed.emit()


func _on_held_gone(body: Node) -> void:
	_mark_owners()
	_held.erase(body)
	_tracked.erase(body)
	_excepted.erase(body)
	contents_changed.emit()


## Puts every stowed prop back on the anchor now. A host that moves outside
## the physics tick (a car another peer drives is placed every rendered frame)
## calls this so its load does not trail a frame behind.
func pin_held() -> void:
	if not _held.is_empty():
		_pin_all(_anchor_xform())


## After the anchor jumped (a car respawned at the crib): every stowed prop is
## drawn at its new spot at once instead of sliding over from the old one.
func reset_held_interpolation() -> void:
	for body: Variant in _held.keys():
		if is_instance_valid(body):
			(body as Node3D).reset_physics_interpolation()


func _pin_all(anchor: Transform3D) -> void:
	var render := _anchor_render_driven()
	var server := NetUtil.is_server(self, true)
	for body: Variant in _held.keys():
		if not is_instance_valid(body):
			_held.erase(body)
			continue
		var node := body as Node3D
		# A stowed prop sleeps its own tick (frozen); the autosave asks its
		# pose again because the volume moved it.
		if server:
			SaveGame.mark_dirty(node)
		# Drawn the way the anchor is: interpolated with a car, as set with a
		# drawer slid in ticks or a car placed every rendered frame.
		PhysicsUtil.set_render_driven(node, render)
		node.global_transform = anchor * (_held[body] as Transform3D)


## True when the anchor is not drawn interpolated (see PhysicsUtil): the
## props pinned to it must not be either, or they swim against it.
func _anchor_render_driven() -> bool:
	var node := _anchor()
	return node == null or not node.is_physics_interpolated()


## Stored props behind a shut door are not aimed at (E / LMB).
func _refresh_reach(open: bool) -> void:
	for body: Variant in stored_bodies():
		_set_reachable(body, open)


## A stored prop rebuilt its E volume (a steak cooking into its next stage):
## it is as reachable as the rest of the load again.
func refresh_reach(body: Node) -> void:
	if _held.has(body):
		_set_reachable(body, is_open())


## Stored props also outrank the container's own E volume around them, so
## aiming into an open cabinet picks the jar, not "Close Cabinet".
func _set_reachable(body: Node, on: bool) -> void:
	var stored := _held.has(body)
	for child: Node in body.get_children():
		if child is Interactable:
			var inter := child as Interactable
			inter.collision_layer = 8 if on else 0
			inter.interact_priority = STORED_PRIORITY if stored else 0


func _set_except(body: Variant, on: bool) -> void:
	if not is_instance_valid(body):
		_excepted.erase(body)
		return
	var hull := _hull()
	var rb := body as PhysicsBody3D
	if hull == null or rb == null or rb == hull:
		return
	if on == _excepted.has(body):
		return
	if on:
		_excepted[body] = true
		rb.add_collision_exception_with(hull)
		hull.add_collision_exception_with(rb)
	else:
		_excepted.erase(body)
		rb.remove_collision_exception_with(hull)
		hull.remove_collision_exception_with(rb)


## Server -> every peer. "any_peer" plus a sender check, not "authority": a
## van's subtree used to follow its driver's authority, and every attach sent
## while a client drove (or after one got out) was dropped, leaving the
## client's copy hanging in the air where the van had been.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_attach(path: NodePath, local: Transform3D) -> void:
	if not NetUtil.from_server(self):
		return
	_apply_attach(path, local, 0)


func _apply_attach(path: NodePath, local: Transform3D, tries: int) -> void:
	if not is_inside_tree():
		return
	var body := get_node_or_null(path)
	if body == null:
		# A freshly spawned prop's spawn packet can trail this call.
		if tries < SNAPSHOT_RETRIES:
			get_tree().create_timer(0.5).timeout.connect(_apply_attach.bind(path, local, tries + 1))
		return
	if body.has_meta(&"cargo_hold"):
		var other: Variant = body.get_meta(&"cargo_hold")
		if is_instance_valid(other) and other != self and other is StorageVolume:
			(other as StorageVolume)._drop_local(body)
	_mark(body, local)
	_set_except(body, true)
	PhysicsUtil.set_render_driven(body, _anchor_render_driven())
	(body as Node3D).global_transform = _anchor_xform() * local
	body.reset_physics_interpolation()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_detach(path: NodePath) -> void:
	if not NetUtil.from_server(self):
		return
	var body := get_node_or_null(path)
	if body == null or not _held.has(body):
		return
	_drop_local(body)


## Client copy: forget a stored prop and hand it back to the pose stream.
func _drop_local(body: Node) -> void:
	if not _held.has(body):
		return
	_held.erase(body)
	_unmark(body)
	var rb := body as RigidBody3D
	if rb != null and body.has_method("restore_collision") \
			and not (body.has_meta(&"carrier_peer") and int(body.get_meta(&"carrier_peer")) != 0):
		body.call("restore_collision")
	# The stream went quiet while it was stored; ask for where it is now.
	if body.has_method("rpc_request_pose") and multiplayer.multiplayer_peer != null \
			and not multiplayer.is_server():
		# A pickup through the world: a stack taken out of storage into a
		# bag is freed on the server right after this detach.
		var world := WorldRuntime.current
		if body is ItemPickup and world != null and body.get_parent() == world.props_root:
			world.rpc_id(NetUtil.SERVER_ID, &"_rpc_pose_please", body.name)
		else:
			body.rpc_id(NetUtil.SERVER_ID, &"rpc_request_pose")
	if body is WorldProp:
		(body as Node).set_physics_process(true)


func _request_snapshot() -> void:
	if not is_inside_tree() or multiplayer.multiplayer_peer == null:
		return
	_rpc_snapshot_please.rpc_id(NetUtil.SERVER_ID)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_snapshot_please() -> void:
	if not NetUtil.is_server(self, true):
		return
	var peer := multiplayer.get_remote_sender_id()
	var rows := _snapshot_rows()
	if not rows.is_empty():
		_rpc_snapshot.rpc_id(peer, rows, false)


func _snapshot_rows() -> Array:
	var rows: Array = []
	for body: Variant in stored_bodies():
		rows.append([(body as Node).get_path(), _held[body]])
	return rows


## Server: the container just started moving. Every peer gets the full list
## of what rides in it, so a copy that missed an attach (or a detach) is put
## right before it is left behind.
func _broadcast_snapshot() -> void:
	if multiplayer.multiplayer_peer == null or not is_inside_tree():
		return
	var now := Time.get_ticks_msec()
	if now - _last_broadcast_msec < BROADCAST_GAP_MSEC:
		return
	_last_broadcast_msec = now
	NetUtil.rpc_held(self, &"_rpc_snapshot", [_snapshot_rows(), true])


## [param full] is the whole list: anything this copy pins that is not in it
## goes back to the pose stream.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_snapshot(rows: Array, full: bool = false) -> void:
	if not NetUtil.from_server(self):
		return
	# A fresh snapshot gets the full straggler budget again.
	_snapshot_tries = 0
	_apply_snapshot(rows, full)


func _apply_snapshot(rows: Array, full: bool) -> void:
	if not is_inside_tree():
		return
	var missing: Array = []
	var listed: Dictionary = {}
	for row: Variant in rows:
		var pair: Array = row
		var body := get_node_or_null(pair[0] as NodePath)
		if body == null:
			missing.append(row)
			continue
		listed[body] = true
		_apply_attach(pair[0], pair[1], SNAPSHOT_RETRIES)
	if full:
		for body: Variant in _held.keys():
			if not listed.has(body) and is_instance_valid(body):
				_drop_local(body)
	# Spawn packets can trail this reply; try the stragglers again shortly.
	if not missing.is_empty() and _snapshot_tries < SNAPSHOT_RETRIES:
		_snapshot_tries += 1
		get_tree().create_timer(0.75).timeout.connect(_apply_snapshot.bind(missing, false))


# --------------------------------------------------------------------------
# Geometry
# --------------------------------------------------------------------------

func _anchor() -> Node3D:
	if anchor_path != NodePath():
		var node := get_node_or_null(anchor_path) as Node3D
		if node != null:
			return node
	return self


## Anchor pose without scale: placed props squash-and-stretch as they spawn,
## and Jolt bodies must not inherit that.
func _anchor_xform() -> Transform3D:
	var node := _anchor()
	if node == null or not node.is_inside_tree():
		return Transform3D.IDENTITY
	var xf := node.global_transform
	return Transform3D(xf.basis.orthonormalized(), xf.origin)


func _hull() -> PhysicsBody3D:
	if hull_path != NodePath():
		var node := get_node_or_null(hull_path) as PhysicsBody3D
		if node != null:
			return node
	var at := get_parent()
	while at != null:
		if at is PhysicsBody3D:
			return at as PhysicsBody3D
		at = at.get_parent()
	return null


func _face_open(face: int) -> bool:
	return (open_faces & face) != 0


## Catch zone: the box plus [member entry_margin] out of every open face.
func _catch_box() -> AABB:
	var half := size * 0.5
	var lo := -half
	var hi := half
	if _face_open(Face.TOP):
		hi.y = minf(hi.y + entry_margin, maxf(_catch_top, hi.y))
	if _face_open(Face.BOTTOM):
		lo.y -= entry_margin
	if _face_open(Face.FRONT):
		hi.z += entry_margin
	if _face_open(Face.BACK):
		lo.z -= entry_margin
	if _face_open(Face.RIGHT):
		hi.x += entry_margin
	if _face_open(Face.LEFT):
		lo.x -= entry_margin
	return AABB(lo, hi - lo)


func _build_catch_shape() -> void:
	_catch_shape = get_node_or_null(^"CatchShape") as CollisionShape3D
	if _catch_shape == null:
		_catch_shape = CollisionShape3D.new()
		_catch_shape.name = "CatchShape"
		add_child(_catch_shape)
	var box := _catch_box()
	var shape := BoxShape3D.new()
	shape.size = box.size
	_catch_shape.shape = shape
	_catch_shape.position = box.get_center()


func _build_walls() -> void:
	_walls = AnimatableBody3D.new()
	_walls.name = "StorageWalls"
	_walls.sync_to_physics = false
	_walls.collision_layer = LAYER
	_walls.collision_mask = 0
	var mat := PhysicsMaterial.new()
	mat.friction = 0.9
	mat.bounce = 0.05
	_walls.physics_material_override = mat
	_walls.add_to_group(&"storage_interior")
	add_child(_walls)
	var t := wall_thickness
	var h := size * 0.5
	if not _face_open(Face.BOTTOM):
		_slab(Vector3(0, -h.y - t * 0.5, 0), Vector3(size.x + t * 2.0, t, size.z + t * 2.0))
	if not _face_open(Face.TOP):
		_slab(Vector3(0, h.y + t * 0.5, 0), Vector3(size.x + t * 2.0, t, size.z + t * 2.0))
	if not _face_open(Face.FRONT):
		_slab(Vector3(0, 0, h.z + t * 0.5), Vector3(size.x + t * 2.0, size.y, t))
	if not _face_open(Face.BACK):
		_slab(Vector3(0, 0, -h.z - t * 0.5), Vector3(size.x + t * 2.0, size.y, t))
	if not _face_open(Face.RIGHT):
		_slab(Vector3(h.x + t * 0.5, 0, 0), Vector3(t, size.y, size.z))
	if not _face_open(Face.LEFT):
		_slab(Vector3(-h.x - t * 0.5, 0, 0), Vector3(t, size.y, size.z))
	for up: float in shelves:
		_slab(Vector3(0, -h.y + up - t * 0.5, 0), Vector3(size.x, t, size.z))
	for x: float in dividers:
		_slab(Vector3(x, 0, 0), Vector3(t, size.y, size.z))
	# The host body (a pan, a cabinet) must not collide with its own bowl /
	# interior walls — that pair is what launched held cookware.
	var hull := _hull()
	if hull != null:
		hull.add_collision_exception_with(_walls)
		_walls.add_collision_exception_with(hull)


func _slab(at: Vector3, extent: Vector3) -> CollisionShape3D:
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = extent
	col.shape = box
	col.position = at
	_walls.add_child(col)
	return col


## Doors on open faces (a van's rear doors and sliding door), [param sills]
## = [enum Face] bit -> sill depth (m). Each door face gets a floor strip out
## to the sill edge, so a prop set down in the doorway rests there instead of
## dropping through the hull it ignores, and a wall on the box face that
## stands while that face is shut ([member face_check]), so nothing loose
## leaves a closed van. Storage layer, like the other walls: players, the
## car's own hull and wheels never touch them. Every peer, after [method _ready].
func add_doors(sills: Dictionary) -> void:
	if Engine.is_editor_hint() or _walls == null or not _door_walls.is_empty():
		return
	var h := size * 0.5
	var t := wall_thickness
	# Thicker than the fixed walls: a door wall has nothing behind it.
	var door := maxf(wall_thickness, DOOR_WALL_THICKNESS)
	for key: Variant in sills:
		var face := int(key)
		if not _face_open(face):
			continue
		var sill := maxf(float(sills[key]), 0.0)
		_sills[face] = sill
		var wall: CollisionShape3D
		match face:
			Face.BACK:
				if sill > 0.0:
					_slab(Vector3(0, -h.y - t * 0.5, -h.z - sill * 0.5), Vector3(size.x + t * 2.0, t, sill))
				wall = _slab(Vector3(0, 0, -h.z - door * 0.5), Vector3(size.x + t * 2.0, size.y, door))
			Face.FRONT:
				if sill > 0.0:
					_slab(Vector3(0, -h.y - t * 0.5, h.z + sill * 0.5), Vector3(size.x + t * 2.0, t, sill))
				wall = _slab(Vector3(0, 0, h.z + door * 0.5), Vector3(size.x + t * 2.0, size.y, door))
			Face.RIGHT:
				if sill > 0.0:
					_slab(Vector3(h.x + sill * 0.5, -h.y - t * 0.5, 0), Vector3(sill, t, size.z + t * 2.0))
				wall = _slab(Vector3(h.x + door * 0.5, 0, 0), Vector3(door, size.y, size.z + t * 2.0))
			Face.LEFT:
				if sill > 0.0:
					_slab(Vector3(-h.x - sill * 0.5, -h.y - t * 0.5, 0), Vector3(sill, t, size.z + t * 2.0))
				wall = _slab(Vector3(-h.x - door * 0.5, 0, 0), Vector3(door, size.y, size.z + t * 2.0))
		if wall != null:
			wall.name = "DoorWall%d" % face
			wall.disabled = _door_open(face)
			_door_walls[face] = wall


## Car trunks ([member cabin_wall]); [param hull] is the car body's box in
## this volume's space. Car bodies are hollow, and a prop in the catch zone
## ignores the hull, so one thrown over the box (or past its sides over an
## open top) sailed on into the cabin or out through the far side of the car,
## out of reach. Builds, on the Storage layer like the other walls (players,
## the car's own hull and wheels never touch it):
## - `CabinWall` on the +Z face, as wide and tall as the body (a roof-high
##   wall leaves no ledge to land on);
## - under an open back, the floor out to the body's back edge, with a wall
##   there while the lid is shut ([method add_doors]).
## The catch zone over an open top stops at the roof. Every peer, after
## [method _ready] (the car adopts its hull shapes in its own _ready).
func add_cabin_wall(hull: AABB) -> void:
	if Engine.is_editor_hint() or _walls == null or _face_open(Face.FRONT) \
			or _walls.has_node(^"CabinWall") or not hull.has_volume():
		return
	var h := size * 0.5
	var t := wall_thickness
	if _face_open(Face.TOP):
		_catch_top = maxf(hull.end.y, h.y)
		_build_catch_shape()
	# Up to the roof: a lower top is a ledge a prop flying over the box can
	# land on, inside the body.
	var top := maxf(hull.end.y, h.y + t)
	var bottom := minf(hull.position.y, -h.y - t)
	var left := minf(hull.position.x, -h.x - t)
	var right := maxf(hull.end.x, h.x + t)
	var wall := _slab(Vector3((left + right) * 0.5, (bottom + top) * 0.5, h.z + CABIN_WALL_THICKNESS * 0.5),
		Vector3(right - left, top - bottom, CABIN_WALL_THICKNESS))
	wall.name = "CabinWall"
	if _face_open(Face.BACK):
		add_doors({Face.BACK: clampf(-h.z - hull.position.z, 0.0, entry_margin)})


## Is the door on [param face] open now ([member face_check], else the
## container as a whole)?
func _door_open(face: int) -> bool:
	if face_check.is_valid():
		return bool(face_check.call(face))
	return is_open()


## Door walls follow their doors: up while shut, gone while open, so props
## still go in and out through an open door.
func _refresh_doors() -> void:
	for face: int in _door_walls:
		var wall := _door_walls[face] as CollisionShape3D
		var off := _door_open(face)
		if wall.disabled != off:
			wall.set_deferred(&"disabled", off)


## Is the door wall on [param face] up (see [method add_doors])?
func door_wall_up(face: int) -> bool:
	var wall := _door_walls.get(face) as CollisionShape3D
	return wall != null and not wall.disabled


## Server, stowing: a prop across a door line (set down on the sill, or poking
## out of the bay) slides in until its box clears that door's wall, so the
## shut door neither cuts through it nor shoves it.
func _tuck_inside(body: RigidBody3D) -> void:
	if _door_walls.is_empty():
		return
	var box := CarryController.body_box(body)
	if not box.has_volume():
		return
	var local := global_transform.affine_inverse() * body.global_transform * box
	var h := size * 0.5
	var shift := Vector3.ZERO
	for face: int in _door_walls:
		match face:
			Face.BACK:
				shift.z += clampf(-h.z - local.position.z, 0.0, maxf(h.z - local.end.z, 0.0))
			Face.FRONT:
				shift.z -= clampf(local.end.z - h.z, 0.0, maxf(local.position.z + h.z, 0.0))
			Face.RIGHT:
				shift.x -= clampf(local.end.x - h.x, 0.0, maxf(local.position.x + h.x, 0.0))
			Face.LEFT:
				shift.x += clampf(-h.x - local.position.x, 0.0, maxf(h.x - local.end.x, 0.0))
	if shift.length_squared() < 0.000001:
		return
	body.global_position += global_basis * shift
	body.reset_physics_interpolation()


## Local point of a free floor cell (shelves count as floors), or INF.
func _free_cell() -> Vector3:
	var index := first_free_socket()
	return Vector3.INF if index < 0 else socket_point(index)


# --------------------------------------------------------------------------
# Sockets: the free-cell grid, one [constant CELL] cell per spot on every
# floor (the box floor, then each shelf). What G and [method stow_spawned]
# fill, and what the storage window shows as slots ([StorageSockets]).
# --------------------------------------------------------------------------

## Local floor heights, bottom first: the box floor, then each shelf.
func socket_floors() -> PackedFloat32Array:
	var h := size * 0.5
	var out := PackedFloat32Array([-h.y])
	for up: float in shelves:
		out.append(-h.y + up)
	return out


## Cells per floor: columns along X, rows along Z.
func socket_grid() -> Vector2i:
	return Vector2i(maxi(1, int(size.x / CELL)), maxi(1, int(size.z / CELL)))


func socket_count() -> int:
	var grid := socket_grid()
	return socket_floors().size() * grid.x * grid.y


## Floor of socket [param index] (0 = the box floor).
func socket_floor(index: int) -> int:
	var grid := socket_grid()
	return index / (grid.x * grid.y)


## Local floor point (a hair above the floor) of socket [param index]. Order:
## floors bottom up, then rows from -Z, then columns from -X.
func socket_point(index: int) -> Vector3:
	var grid := socket_grid()
	var per := grid.x * grid.y
	var floors := socket_floors()
	if index < 0 or index >= per * floors.size():
		return Vector3.INF
	var h := size * 0.5
	var dx := size.x / float(grid.x)
	var dz := size.z / float(grid.y)
	var r := (index % per) / grid.x
	var c := index % grid.x
	return Vector3(-h.x + dx * (c + 0.5), floors[index / per] + 0.01, -h.z + dz * (r + 0.5))


## Local box of socket [param index]: a low box inside its cell's footprint,
## lying on the floor (what the socket outlines and the aim brackets draw).
func socket_box(index: int) -> AABB:
	var at := socket_point(index)
	if not at.is_finite():
		return AABB()
	var grid := socket_grid()
	var cell := Vector2(size.x / float(grid.x), size.z / float(grid.y))
	var floors := socket_floors()
	var level := socket_floor(index)
	var top := size.y * 0.5 if level + 1 >= floors.size() else floors[level + 1]
	var foot := cell * 0.72
	var tall := clampf(minf(top - floors[level] - wall_thickness, minf(foot.x, foot.y) * 0.45), 0.04, 0.16)
	return AABB(Vector3(at.x - foot.x * 0.5, floors[level], at.z - foot.y * 0.5),
		Vector3(foot.x, tall, foot.y))


## The socket whose cell holds local point [param local] (the floor at or
## under it), or -1 outside the box.
func socket_at(local: Vector3) -> int:
	var h := size * 0.5
	if absf(local.x) > h.x + 0.001 or absf(local.z) > h.z + 0.001 			or local.y < -h.y - 0.05 or local.y > h.y + 0.05:
		return -1
	var floors := socket_floors()
	var level := 0
	for i in floors.size():
		if local.y + 0.02 >= floors[i]:
			level = i
	var grid := socket_grid()
	var c := clampi(int((local.x + h.x) / (size.x / float(grid.x))), 0, grid.x - 1)
	var r := clampi(int((local.z + h.z) / (size.z / float(grid.y))), 0, grid.y - 1)
	return level * grid.x * grid.y + r * grid.x + c


## Every peer: what sits on each socket, one entry per socket (a stored body,
## or null). A body counts on the socket it stands on; one lying between
## cells takes the nearest free one on its floor, so it still shows (and the
## window can hand it out). The server also counts props still settling.
func socket_bodies() -> Array:
	var out: Array = []
	out.resize(socket_count())
	var grid := socket_grid()
	var radius := minf(size.x / float(grid.x), size.z / float(grid.y)) * 0.45
	var stray: Array = []
	for body: Variant in _held.keys() + _tracked.keys():
		if not is_instance_valid(body) or (body as Node).is_queued_for_deletion():
			continue
		var local := to_local((body as Node3D).global_position)
		var index := socket_at(local)
		if index < 0:
			continue
		var cell := socket_point(index)
		var flat := Vector2(local.x - cell.x, local.z - cell.z).length()
		if out[index] == null and flat < radius and local.y - cell.y <= 0.35:
			out[index] = body
		else:
			stray.append([body, local, index])
	for row: Array in stray:
		if out.has(row[0]):
			continue
		var level := socket_floor(int(row[2]))
		var per := grid.x * grid.y
		var best := -1
		var best_d := INF
		for i in range(level * per, level * per + per):
			if out[i] != null:
				continue
			var d := (socket_point(i) - (row[1] as Vector3)).length_squared()
			if d < best_d:
				best_d = d
				best = i
		if best >= 0:
			out[best] = row[0]
	return out


## First empty socket, or -1 when the volume is full.
func first_free_socket() -> int:
	var taken := socket_bodies()
	for i in taken.size():
		if taken[i] == null:
			return i
	return -1


## Server: drop a freshly spawned prop onto socket [param index] (standing
## on its floor) and pin it there. False when that socket is taken.
func stow_in_socket(body: Node, index: int) -> bool:
	if not NetUtil.is_server(self, true) or not _storable(body) or not takes_body(body):
		return false
	var at := socket_point(index)
	if not at.is_finite() or socket_bodies()[index] != null:
		return false
	_pin_on_socket(body, index)
	return true


## Server: a prop already stored in this volume, or in [param from] (another
## volume of the same piece), moves onto socket [param index] here and stays
## pinned (the storage window's drag between its own slots). The caller
## checks the socket: a swap moves two props onto each other's sockets.
## Every peer re-pins it through the attach RPC.
func move_to_socket(body: Node, index: int, from: StorageVolume = null) -> bool:
	if not NetUtil.is_server(self, true) or body == null or not is_instance_valid(body) or not (body is RigidBody3D):
		return false
	if index < 0 or index >= socket_count():
		return false
	# Into a drawer from elsewhere: only what fits one (moves inside it stay).
	if not _held.has(body) and not takes_body(body):
		return false
	if from != null and from != self and from.holds(body):
		from._hand_over(body)
	if not _held.has(body) and not _storable(body):
		return false
	_pin_on_socket(body, index)
	return true


## Server: forget [param body] without letting it drop; another volume of the
## same piece pins it next ([method move_to_socket]). Clients drop it from
## this volume when that one's attach arrives.
func _hand_over(body: Node) -> void:
	if not _held.has(body):
		return
	_held.erase(body)
	_tracked.erase(body)
	_set_except(body, false)
	_unmark(body)


func _pin_on_socket(body: Node, index: int) -> void:
	var lift := 0.0
	if body.has_method("drop_extent_y"):
		lift = float(body.call("drop_extent_y"))
	(body as Node3D).global_transform = Transform3D(global_basis.orthonormalized(),
		to_global(socket_point(index)) + global_basis.y.normalized() * lift)
	_attach(body)


## Collision layer of [param body] while it is stored here: the Storage layer,
## so loose props land on it ([VehicleCargo] socket props have none).
func stored_layer(_body: Node) -> int:
	return LAYER


## Server, a loose prop let go inside: true when it was put away on its own
## (snapped onto a socket, or turned away) and needs no settling.
func _snap_loose(_body: RigidBody3D) -> bool:
	return false


## Every peer: a stored pickup in furniture (cabinet, shelf, fridge, drawer)
## is drawn square to the piece and shrunk to its socket when its model is
## bigger than the cell or the shelf gap (soil bags and jerry cans stood
## through the big cabinet's shelves and out of its doors). [param local] is
## its pose on the anchor.
func _fit_visual(body: Node, local: Transform3D) -> void:
	if not body.has_method(&"fit_stored_visual") or StorageSockets.container_of(self) == null:
		return
	var frame := Transform3D(global_basis.orthonormalized(), global_position)
	var at := frame.affine_inverse() * _anchor_xform() * local
	var floors := socket_floors()
	var level := 0
	for i in floors.size():
		if at.origin.y + 0.02 >= floors[i]:
			level = i
	var h := size * 0.5
	var top := h.y if level + 1 >= floors.size() else floors[level + 1] - wall_thickness
	var room := AABB(Vector3(-h.x, floors[level], -h.z), Vector3(size.x, maxf(top - floors[level] - 0.01, 0.05), size.z))
	var grid := socket_grid()
	var cell := Vector2(size.x / float(grid.x), size.z / float(grid.y)) - Vector2.ONE * FIT_MARGIN
	var front_on_z := (open_faces & (Face.FRONT | Face.BACK)) != 0 or (open_faces & (Face.LEFT | Face.RIGHT)) == 0
	body.call(&"fit_stored_visual", at, room.grow(-FIT_MARGIN * 0.5), cell, front_on_z)


# --------------------------------------------------------------------------
# Editor preview
# --------------------------------------------------------------------------

func _rebuild_editor_gizmo() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	if _editor_gizmo == null:
		_editor_gizmo = MeshInstance3D.new()
		_editor_gizmo.name = "_EditorBox"
		add_child(_editor_gizmo, false, Node.INTERNAL_MODE_BACK)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(1.0, 0.6, 0.15, 0.18)
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_editor_gizmo.material_override = mat
	var mesh := BoxMesh.new()
	mesh.size = size
	_editor_gizmo.mesh = mesh
