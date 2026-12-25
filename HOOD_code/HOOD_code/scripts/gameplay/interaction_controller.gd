class_name InteractionController
extends Node

## Runs on the local player only. Raycasts from the camera, tracks the focused
## Interactable, drives the HUD prompt and the floating "[E]" badge, and
## forwards the actual interaction to the server for validation.
##
## Only the thing under the crosshair is outlined. Nearby objects stay quiet.

signal focus_changed(interactable: Interactable, prompt: String)
signal hold_progress(ratio: float)

## Layers: 1 World, 4 Interactable, 5 PlacedProp. World is included so walls
## block interaction. Loose-item bodies (layer 7) are not on this ray; their
## Interactable child areas still light up, which is enough for E and LMB.
const RAY_MASK := 1 | 8 | 16
const INTERACTABLE_MASK := 8
## What hides an interactable ([method line_of_sight]): World, PlacedProp and
## Vehicle bodies (walls, floors, shut doors, furniture, car bodies). Loose
## items (64) and storage walls (512) never block.
const SOLID_MASK := 1 | 16 | 128
## Players and NPCs block the local aim too when they stand in the way. The
## server check leaves them out: their poses differ a little between peers.
const CHARACTER_MASK := 2 | 4
## A solid hit this close to the middle of the volume is the wall or table it
## is mounted on, not something in the way.
const CORE_SLACK := 0.05
## Bodies that can be a container on the eye's side of the volume (a trunk
## hull, a drinks fridge, a cabinet). Never World: a light switch's volume
## sits half inside its wall, and a ray from the far room meets that wall
## first.
const CONTAINER_MASK := 16 | 128
## A World solid whose face is this far from the volume's middle it holds is a
## block of furniture (a bed baked into a storey over its stash), not a wall:
## walls are thinner, so a switch set into one is judged by
## [method _from_open_side].
const DEEP_HOLD := 0.3
## Candidate volumes under the crosshair checked for line of sight per tick.
const SIGHT_TRIES := 2
## A clear eye -> aim ray is confirmed by a second ray this far (m) to one
## side ([method _seam_hit]), stopping [constant SEAM_RAY_SHORT] short of
## the aim point so the surface the volume rests on is not in it.
const SEAM_RAY_OFFSET := 0.001
const SEAM_RAY_SHORT := 0.02
## The side the seam ray is moved to: oblique, so it leaves a wall's vertical
## and horizontal triangle edges whichever way the ray runs.
const SEAM_SIDE := Vector3(0.5734, 0.6911, 0.4401)
## Server: how far the client's aim point may sit outside the volume (moving
## and ragdoll-following volumes differ a little between peers).
const AIM_POINT_SLACK := 0.5
const RAY_LENGTH := 3.2
## A little past the ray so things glow just before you can use them.
const REACH_RADIUS := 4.0
## Server tolerance on top of the interactable's own max_distance.
const SERVER_SLACK := 1.0
## A furniture front hit this far (m) past where the look enters its piece's
## open storage still counts ([method _drop_fronts_behind_storage]).
const FRONT_BEHIND_SLACK := 0.01
## A loose stack this close (m) to an NPC's body counts as lying at or in his
## feet: his body does not hide it from the look ([method _aim_interactable]).
const PICKUP_NPC_SLACK := 0.3

## Shared probe for [method _npcs_holding].
static var _npc_probe: SphereShape3D

@export var ray_path: NodePath = ^"../CameraPivot/Head/Camera/InteractRay"
@export var player_path: NodePath = ^".."

var focused: Interactable
## Where the crosshair entered [member focused]'s volume (sent with E).
var aim_point := Vector3.ZERO
var ray: RayCast3D
var _player: Node3D
var _hold_timer := 0.0
var _is_local := false
var _reach: Area3D
var _nearby: Array[Interactable] = []
var _fired_this_press := false


func _ready() -> void:
	_player = get_node_or_null(player_path) as Node3D
	ray = get_node_or_null(ray_path) as RayCast3D
	if ray == null:
		push_error("InteractionController: no RayCast3D at '%s'." % ray_path)
	else:
		ray.target_position = Vector3(0, 0, -RAY_LENGTH)
		ray.collision_mask = RAY_MASK
		ray.collide_with_areas = true
		ray.collide_with_bodies = true
		ray.enabled = false
	set_physics_process(false)


## Built in code rather than wired in the scene so any player prefab picks the
## proximity glow up for free.
func _build_local_helpers() -> void:
	if _reach != null or _player == null:
		return

	var sphere := SphereShape3D.new()
	sphere.radius = REACH_RADIUS
	var shape := CollisionShape3D.new()
	shape.shape = sphere

	_reach = Area3D.new()
	_reach.name = "Reach"
	_reach.collision_layer = 0
	_reach.collision_mask = INTERACTABLE_MASK
	_reach.monitorable = false
	_reach.add_child(shape)
	_player.add_child(_reach)
	_reach.area_entered.connect(_on_reach_entered)
	_reach.area_exited.connect(_on_reach_exited)


## Called by Player once it knows whether it is the local avatar.
func set_local(value: bool) -> void:
	_is_local = value
	set_physics_process(value)
	# The ray stays disabled: _physics_process casts it with
	# force_raycast_update() (which needs no `enabled`), and an enabled
	# RayCast3D cast the same ray again in its own physics step.
	if value:
		_build_local_helpers()
	else:
		_set_focus(null)
	if _reach != null:
		_reach.monitoring = value
		if not value:
			_clear_nearby()


func _on_reach_entered(area: Area3D) -> void:
	var target := area as Interactable
	if target == null or _nearby.has(target):
		return
	_nearby.append(target)
	target.set_nearby(true)


func _on_reach_exited(area: Area3D) -> void:
	var target := area as Interactable
	if target == null:
		return
	_nearby.erase(target)
	if is_instance_valid(target):
		target.set_nearby(false)


func _clear_nearby() -> void:
	for target: Interactable in _nearby:
		if is_instance_valid(target):
			target.set_nearby(false)
	_nearby.clear()


func _physics_process(delta: float) -> void:
	if ray == null:
		return
	_sync_ray_length()
	_prune_stale()
	# A tap (down and up between two ticks) is still this tick's press, which
	# the input handlers may have used already: only a tick with the key up
	# and no new press starts the next one. (Reset on the tap's own tick, E
	# fired twice: a shopping cart was let go and gripped again.)
	if not Input.is_action_pressed(&"interact") and not Input.is_action_just_pressed(&"interact"):
		_fired_this_press = false
	if not UIManager.gameplay_has_focus():
		_set_focus(null)
		_cancel_hold()
		return

	ray.force_raycast_update()
	var found := _aim_interactable()
	_set_focus(found)

	if focused == null or not is_instance_valid(focused):
		_cancel_hold()
		return

	if focused.uses_interact_key() and focused.hold_time > 0.0:
		if Input.is_action_pressed(&"interact"):
			_hold_timer += delta
			var ratio := clampf(_hold_timer / focused.hold_time, 0.0, 1.0)
			focused.set_hold_ratio(ratio)
			hold_progress.emit(ratio)
			if _hold_timer >= focused.hold_time:
				try_interact()
				_cancel_hold()
		else:
			_cancel_hold()
	elif focused.uses_interact_key() and Input.is_action_just_pressed(&"interact"):
		try_interact()


func _cancel_hold() -> void:
	if focused != null and is_instance_valid(focused):
		focused.set_hold_ratio(0.0)
	if _hold_timer != 0.0:
		_hold_timer = 0.0
		hold_progress.emit(0.0)


## Prefer the most specific usable volume under the crosshair. Vehicle chassis
## and cabin boxes sit on the same ray as door handles, so a first-hit body
## query would steal focus from Open Door. A volume only counts when nothing
## solid hides it ([method line_of_sight]): no prompt and no E through walls,
## shut doors, furniture or cars.
func _aim_interactable() -> Interactable:
	if ray == null or _player == null or not _player.is_inside_tree():
		return null
	var space := _player.get_world_3d().direct_space_state
	if space == null:
		return null
	var origin := ray.global_position
	var reach := _ray_length()
	var dest := origin + (-ray.global_transform.basis.z) * reach
	var picks: Array = []
	var cluster := INF
	# The first volume met is a person's talk volume: a loose item further
	# along the look still counts ([member Interactable.yields_to_pickups]).
	var cluster_yields := false
	var exclude: Array[RID] = []
	for _i in 12:
		var area_q := PhysicsRayQueryParameters3D.create(origin, dest, INTERACTABLE_MASK)
		area_q.collide_with_areas = true
		area_q.collide_with_bodies = false
		area_q.hit_from_inside = true
		area_q.exclude = exclude
		var hit := space.intersect_ray(area_q)
		if hit.is_empty():
			break
		var collider: Object = hit.get("collider")
		if collider is CollisionObject3D:
			exclude.append((collider as CollisionObject3D).get_rid())
		else:
			break
		var dist: float = origin.distance_to(hit.position)
		if cluster < INF and dist > cluster + 0.55 and not cluster_yields:
			continue
		var target := _resolve(collider)
		if target == null or not target.can_interact(_player):
			continue
		if dist > target.max_distance + _camera_follow():
			continue
		if cluster < INF and dist > cluster + 0.55 and not is_loose_pickup(target):
			continue
		if cluster >= INF:
			cluster = dist
			cluster_yields = target.yields_to_pickups
		picks.append([target.interact_priority, dist, target, hit.position])
	_drop_fronts_behind_storage(picks, origin, (dest - origin).normalized())
	_drop_people_for_pickups(picks)
	if picks.is_empty():
		return null
	picks.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] > b[0] or (a[0] == b[0] and a[1] < b[1]))
	var eye := eye_of(_player)
	var skip := eye_exclude(_player)
	for i in mini(picks.size(), SIGHT_TRIES):
		var pick: Array = picks[i]
		if line_of_sight(space, eye, pick[3], pick[2], skip, SOLID_MASK | CHARACTER_MASK):
			aim_point = pick[3]
			return pick[2]
		# A stack lying inside an NPC's body (dropped at a vendor's feet, he
		# never pushes it out: loose items pass through NPCs) is still in
		# reach: his own body does not hide it.
		if is_loose_pickup(pick[2] as Interactable):
			var inside := _npcs_holding(space, (pick[2] as Interactable).core_point(pick[3]))
			if not inside.is_empty():
				var through := skip.duplicate()
				through.append_array(inside)
				if line_of_sight(space, eye, pick[3], pick[2], through, SOLID_MASK | CHARACTER_MASK):
					aim_point = pick[3]
					return pick[2]
	return null


## The E volume of a loose stack ([ItemPickup]: E pockets it).
static func is_loose_pickup(target: Interactable) -> bool:
	return target != null and target.get_parent() is ItemPickup


## When the look reaches a loose stack, a person's talk volume on the same
## look ([member Interactable.yields_to_pickups]) drops out: the stack wins,
## even when it lies inside the volume (at a vendor's feet). Picks: rows from
## [method _aim_interactable], `[priority, dist, target, point]`.
static func _drop_people_for_pickups(picks: Array) -> void:
	var has_pickup := false
	for pick: Array in picks:
		if is_loose_pickup(pick[2] as Interactable):
			has_pickup = true
			break
	if not has_pickup:
		return
	var i := picks.size() - 1
	while i >= 0:
		if (picks[i][2] as Interactable).yields_to_pickups:
			picks.remove_at(i)
		i -= 1


## NPC bodies (layer 3) within [constant PICKUP_NPC_SLACK] of [param point]
## (a stack at or inside someone's feet), as RIDs.
static func _npcs_holding(space: PhysicsDirectSpaceState3D, point: Vector3) -> Array[RID]:
	if _npc_probe == null:
		_npc_probe = SphereShape3D.new()
		_npc_probe.radius = PICKUP_NPC_SLACK
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _npc_probe
	query.transform = Transform3D(Basis.IDENTITY, point)
	query.collision_mask = 4
	query.collide_with_areas = false
	var out: Array[RID] = []
	for row: Dictionary in space.intersect_shape(query, 4):
		var body := row.get("collider") as CollisionObject3D
		if body != null:
			out.append(body.get_rid())
	return out


## Door and drawer fronts ([member Interactable.yields_to_storage]) the look
## meets only after it has gone into one of the same piece's open shelves or
## trays are behind that storage: the look is into the storage (the socket
## aim and the storage window, [StorageSockets]), so they drop out. Nothing
## solid stops the ray inside a piece (its own body never blocks its fronts),
## so a look into an open drawer ran on into the shut drawer under it, and a
## look into open shelves onto a door's handle box. Picks: rows from
## [method _aim_interactable], `[priority, dist, target, point]`.
static func _drop_fronts_behind_storage(picks: Array, origin: Vector3, dir: Vector3) -> void:
	var i := picks.size() - 1
	while i >= 0:
		var target := picks[i][2] as Interactable
		if target.yields_to_storage \
				and float(picks[i][1]) > StorageSockets.open_entry(target, origin, dir) + FRONT_BEHIND_SLACK:
			picks.remove_at(i)
		i -= 1


## Where a player's interact line of sight starts: the head (the first-person
## eye; a third-person camera sits behind it).
static func eye_of(player: Node3D) -> Vector3:
	var p := player as Player
	if p != null and p.head != null:
		return p.head.global_position
	return player.global_position + Vector3.UP * 1.5


## The player's own body and whatever its hands hold never hide anything.
static func eye_exclude(player: Node3D) -> Array[RID]:
	var out: Array[RID] = []
	if player is CollisionObject3D:
		out.append((player as CollisionObject3D).get_rid())
	var p := player as Player
	if p != null and p.carry != null and p.carry.holding is CollisionObject3D:
		out.append((p.carry.holding as CollisionObject3D).get_rid())
	return out


## The one interact visibility rule (local prompt, local E, server check):
## nothing solid between [param eye] and [param at] (where the aim met
## [param target]'s volume), and nothing between [param at] and the middle of
## that volume, so a volume poking through a wall is not used from the far
## side. The target's own bodies never block (a door leaf its knob, a car its
## doors and seats, a couch its seat). A solid whose hit shape holds the
## middle is its container and does not block: on the eye's side only
## furniture and cars ([constant CONTAINER_MASK]: a trunk or drinks fridge
## around its goods); past the aim point a World solid too (a bed block over
## its stash, the wall a switch is set into, the ground under a trash bag),
## from the side the volume sticks out of most ([method _from_open_side]).
## A clear eye side is confirmed by a second ray a millimetre to one side: a
## ray that runs exactly along the seam of two wall triangles can slip
## between them (the ray test is not watertight on shared edges; a storey
## wall and a chair on the same grid line up like that). Three rays; a point
## query or a ray or two more only when a solid is hit.
static func line_of_sight(space: PhysicsDirectSpaceState3D, eye: Vector3, at: Vector3,
		target: Interactable, exclude: Array[RID], mask: int) -> bool:
	var core := target.core_point(at)
	if not _segment_clear(space, eye, at, target, core, exclude, mask, 0.0, CONTAINER_MASK, true):
		return false
	if at.distance_to(core) <= CORE_SLACK:
		return true
	return _segment_clear(space, at, core, target, core, exclude, mask, CORE_SLACK, ~0)


static func _segment_clear(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3,
		target: Interactable, core: Vector3, exclude: Array[RID], mask: int,
		end_slack: float, holds_mask: int, confirm_seam := false) -> bool:
	var skip: Array[RID] = exclude.duplicate()
	for _i in 4:
		var q := PhysicsRayQueryParameters3D.create(from, to, mask, skip)
		var hit := space.intersect_ray(q)
		if hit.is_empty() and confirm_seam:
			hit = _seam_hit(space, from, to, mask, skip)
		if hit.is_empty():
			return true
		var col := hit.get("collider") as CollisionObject3D
		if col == null:
			return true
		if _owned_by(col, target) or _is_open_fridge(col):
			skip.append(col.get_rid())
			continue
		var shape := int(hit.get("shape", -1))
		var entry: Vector3 = hit.position
		# The surface the volume is mounted on, seen from its open side.
		if end_slack > 0.0 and entry.distance_to(to) <= end_slack:
			return _from_open_side(space, col, shape, target, from, entry, core)
		if (col.collision_layer & holds_mask) == 0:
			return false
		if not _shape_holds(space, col, shape, entry, core):
			return false
		return (col.collision_layer & CONTAINER_MASK) != 0 \
				or entry.distance_to(core) >= DEEP_HOLD \
				or _from_open_side(space, col, shape, target, from, entry, core)
	return true


## The first solid on the line from [param from] to [param to] moved
## [constant SEAM_RAY_OFFSET] to the [constant SEAM_SIDE] and stopped
## [constant SEAM_RAY_SHORT] short, as an [method
## PhysicsDirectSpaceState3D.intersect_ray] row, or empty.
static func _seam_hit(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, mask: int,
		skip: Array[RID]) -> Dictionary:
	var span := to - from
	var length := span.length()
	if length <= SEAM_RAY_SHORT * 2.0:
		return {}
	var dir := span / length
	var side := dir.cross(SEAM_SIDE)
	if side.length_squared() < 0.01:
		side = dir.cross(Vector3(SEAM_SIDE.z, SEAM_SIDE.x, -SEAM_SIDE.y))
	var nudge := side.normalized() * SEAM_RAY_OFFSET
	return space.intersect_ray(PhysicsRayQueryParameters3D.create(from + nudge,
		to - dir * SEAM_RAY_SHORT + nudge, mask, skip))


## [param body] belongs to [param target]'s own prop: an ancestor of the
## volume (couch, car, NPC), or anything under the volume's parent (a door's
## leaf, a drawer's front).
static func _owned_by(body: CollisionObject3D, target: Interactable) -> bool:
	if body.is_ancestor_of(target):
		return true
	var host := target.get_parent()
	return host != null and host.is_ancestor_of(body)


## Open fridges keep their hull on layer 16 in front of the shelves inside.
static func _is_open_fridge(obj: Object) -> bool:
	var node := obj as Node
	while node != null:
		if node is Fridge:
			return (node as Fridge).is_open
		node = node.get_parent()
	return false


## A World solid holding the volume's middle counts as its container only
## from the side the volume sticks out of further: along the line from
## [param from] (on the volume) through [param core], the volume's length
## before the solid ([param entry]) is at least its length past it. The far
## room of a thin wall sees only the slip of a switch volume poking through.
static func _from_open_side(space: PhysicsDirectSpaceState3D, body: CollisionObject3D,
		shape: int, target: Interactable, from: Vector3, entry: Vector3, core: Vector3) -> bool:
	var col := target.core_shape(core)
	if col == null:
		return true
	var dir := (core - from).normalized()
	var vol := _chord(col.global_transform, col.shape.get_debug_mesh().get_aabb(), from, dir)
	if vol.x > vol.y:
		return true
	var before := from.distance_to(entry)
	var after := maxf(vol.y - _solid_exit(space, body, shape, from, dir, entry, vol.y), 0.0)
	return before >= after


## Distance from [param from] along [param dir] where the solid entered at
## [param entry] ends, capped at [param reach].
static func _solid_exit(space: PhysicsDirectSpaceState3D, body: CollisionObject3D, shape: int,
		from: Vector3, dir: Vector3, entry: Vector3, reach: float) -> float:
	var info := _shape_box(body, shape)
	if info.is_empty():
		return reach
	if info[2] is ConcavePolygonShape3D:
		# From inside a mesh the ray meets the far face from behind.
		var q := PhysicsRayQueryParameters3D.create(entry + dir * 0.005, from + dir * reach,
			body.collision_layer)
		var hit := space.intersect_ray(q)
		if hit.is_empty() or hit.get("collider") != body:
			return reach
		return from.distance_to(hit.position as Vector3)
	return minf(_chord(info[0], info[1], from, dir).y, reach)


## [Transform3D, AABB, Shape3D] of shape index [param shape] on [param body], or [].
static func _shape_box(body: CollisionObject3D, shape: int) -> Array:
	if shape < 0:
		return []
	var owner := body.shape_find_owner(shape)
	var index := shape
	for id: int in body.get_shape_owners():
		if id == owner:
			break
		index -= body.shape_owner_get_shape_count(id)
	if index < 0 or index >= body.shape_owner_get_shape_count(owner):
		return []
	var res := body.shape_owner_get_shape(owner, index)
	if res == null:
		return []
	return [body.global_transform * body.shape_owner_get_transform(owner),
		res.get_debug_mesh().get_aabb(), res]


## Entry and exit distances of the line [param from] + [param dir] * t
## through [param box] placed at [param xform] (x > y: it misses).
static func _chord(xform: Transform3D, box: AABB, from: Vector3, dir: Vector3) -> Vector2:
	var inv := xform.affine_inverse()
	var o := inv * from
	var d := inv.basis * dir
	var near := -INF
	var far := INF
	for i in 3:
		var lo := box.position[i]
		var hi := box.end[i]
		if absf(d[i]) < 0.000001:
			if o[i] < lo or o[i] > hi:
				return Vector2(1.0, 0.0)
			continue
		var t1 := (lo - o[i]) / d[i]
		var t2 := (hi - o[i]) / d[i]
		near = maxf(near, minf(t1, t2))
		far = minf(far, maxf(t1, t2))
	return Vector2(near, far)


## True when shape index [param shape] of [param body], entered at
## [param entry], holds [param point]. A mesh shape (a building shell, a
## storey's baked furniture) also needs no face between the entry and the
## point: Jolt's inside test on a mesh is a parity count, and a single-quad
## wall has nothing to count.
static func _shape_holds(space: PhysicsDirectSpaceState3D, body: CollisionObject3D,
		shape: int, entry: Vector3, point: Vector3) -> bool:
	var info := _shape_box(body, shape)
	if info.is_empty() or info[2] is HeightMapShape3D or info[2] is WorldBoundaryShape3D:
		return false
	var q := PhysicsPointQueryParameters3D.new()
	q.position = point
	q.collision_mask = body.collision_layer
	var inside := false
	for row: Dictionary in space.intersect_point(q, 8):
		if row.get("collider") == body and int(row.get("shape", -2)) == shape:
			inside = true
			break
	if not inside or not info[2] is ConcavePolygonShape3D:
		return inside
	var back := entry + (entry - point).normalized() * 0.02
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(point, back, body.collision_layer))
	return not hit.is_empty() and hit.get("collider") == body \
			and (hit.position as Vector3).distance_to(entry) < 0.01


func _camera_follow() -> float:
	var p := _player as Player
	if p == null:
		return 0.0
	return p.camera_follow_distance()


func _ray_length() -> float:
	return RAY_LENGTH + _camera_follow()


func _sync_ray_length() -> void:
	if ray == null:
		return
	ray.target_position = Vector3(0.0, 0.0, -_ray_length())


## Accepts a hit on the Interactable itself, on its parent body, or on a body
## that has an Interactable child.
func _resolve(collider: Object) -> Interactable:
	if collider == null or not is_instance_valid(collider):
		return null
	if collider is Interactable:
		return collider
	var node := collider as Node
	if node == null:
		return null
	for child: Node in node.get_children():
		if child is Interactable:
			return child
	var parent := node.get_parent()
	if parent != null:
		if parent is Interactable:
			return parent
		for child: Node in parent.get_children():
			if child is Interactable:
				return child
	return null


func _set_focus(value: Variant = null) -> void:
	if focused != null and not is_instance_valid(focused):
		focused = null
	var next: Interactable = null
	if value != null and is_instance_valid(value) and value is Interactable:
		next = value
	if focused == next:
		return
	if focused != null and is_instance_valid(focused):
		if focused.tree_exiting.is_connected(_on_focused_exiting):
			focused.tree_exiting.disconnect(_on_focused_exiting)
		focused.set_hold_ratio(0.0)
		focused.set_focused(false)
	focused = next
	if focused != null:
		if not focused.tree_exiting.is_connected(_on_focused_exiting):
			focused.tree_exiting.connect(_on_focused_exiting, CONNECT_ONE_SHOT)
		focused.set_focused(true)
		focus_changed.emit(focused, focused.get_prompt(_player))
		Sfx.play_ui(&"ui_hover", -26.0)
	else:
		focus_changed.emit(null, "")


func _on_focused_exiting() -> void:
	focused = null
	focus_changed.emit(null, "")


func _prune_stale() -> void:
	if focused != null and not is_instance_valid(focused):
		focused = null
		focus_changed.emit(null, "")
	var i := _nearby.size() - 1
	while i >= 0:
		if _nearby[i] == null or not is_instance_valid(_nearby[i]):
			_nearby.remove_at(i)
		i -= 1


## Local: this E press was used by something else (a shopping cart let go),
## so the focused prompt does not fire on it too ([method try_interact]).
func consume_press() -> void:
	_fired_this_press = true


## Local: this E press already did something (a prompt fired, a cart let go).
func press_used() -> bool:
	return _fired_this_press


## Local player pressed E. Opens any bound window immediately, then asks the
## server to run the actual interact (pickup, talk, craft, ...).
func try_interact() -> void:
	if focused == null or not is_instance_valid(focused) or _fired_this_press:
		return
	# E is only for E prompts. Things that can only be held are LMB targets.
	if not focused.uses_interact_key():
		return
	# Hands-only props: E holds them through the carry ([method Player._unhandled_input]).
	var host := focused.get_parent()
	if host != null and host.has_method(&"grabs_with_e") and bool(host.call(&"grabs_with_e")):
		return
	if focused.hold_time > 0.0 and _hold_timer < focused.hold_time:
		return
	_fired_this_press = true
	if focused.is_door_like() and _player is Player:
		var arms := (_player as Player).arms_view
		if arms != null:
			arms.play_push()
	focused.activate_local(_player)
	_fire()


func _fire() -> void:
	if focused == null or not is_instance_valid(focused):
		return
	var path := focused.get_path()
	if NetUtil.is_server(self):
		_execute(path, _player, aim_point)
	else:
		_rpc_interact.rpc_id(1, path, aim_point)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_interact(path: NodePath, at: Vector3) -> void:
	if not multiplayer.is_server():
		return
	# Only the peer that owns this player may drive it.
	if multiplayer.get_remote_sender_id() != _player.get_multiplayer_authority():
		return
	_execute(path, _player, at)


func _execute(path: NodePath, player: Node3D, at: Vector3) -> void:
	var target := _resolve_interactable(path)
	if target == null or not target.can_interact(player):
		return
	var origin: Vector3 = player.global_position + Vector3.UP * 1.5
	if target.reach_distance(origin) > target.max_distance + SERVER_SLACK + target.server_reach_slack:
		return
	if not server_sees(player, target, at):
		return
	target.server_interact(player)


## Server: the same line-of-sight rule as the local aim, from the player's
## head to the point the client aimed at (or the volume's middle when that
## point is not on the volume here, or [code]Vector3.INF[/code]), characters
## left out.
static func server_sees(player: Node3D, target: Interactable, at: Vector3) -> bool:
	if not player.is_inside_tree():
		return false
	var eye := eye_of(player)
	if not at.is_finite() or not target.volume_holds(at, AIM_POINT_SLACK + target.server_reach_slack):
		at = target.core_point(eye)
	var space := player.get_world_3d().direct_space_state
	return line_of_sight(space, eye, at, target, eye_exclude(player), SOLID_MASK)


## Clients send the focused node's path. Runtime-wrapped door panels can
## rename that child; walk up to the door and take its Interactable.
func _resolve_interactable(path: NodePath) -> Interactable:
	var node := get_node_or_null(path)
	if node is Interactable:
		return node as Interactable
	if node == null and path.get_name_count() > 1:
		node = get_node_or_null(path.slice(0, path.get_name_count() - 1))
	if node == null:
		return null
	var found := node.find_child("Interactable", true, false)
	if found is Interactable:
		return found as Interactable
	var walk: Node = node
	while walk != null:
		var script: Script = walk.get_script()
		if script != null and String(script.resource_path).get_file() == "swing_door.gd":
			var child := walk.get_node_or_null(^"Interactable")
			if child is Interactable:
				return child as Interactable
		walk = walk.get_parent()
	return null
