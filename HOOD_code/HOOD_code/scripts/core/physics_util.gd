extends RefCounted

## Server-authored transforms for loose rigid bodies.
##
## Map-placed barrels are not MultiplayerSpawner children, so a runtime
## MultiplayerSynchronizer never actually replicates them. Pose goes out as a
## throttled unreliable RPC instead (20 Hz while moving / held, 2.5 Hz asleep).
## Once a body stops changing it repeats its last pose [constant SETTLE_REPEATS]
## times (covers dropped packets) and then goes silent; late joiners ask with
## `rpc_request_pose`. Clients freeze their copy and interpolate. A prop in a
## client's own hands is that client's: [CarryController] moves the copy every
## frame and streams the pose to the server, which steers the real body after
## it. On release the copy coasts on ([method begin_coast]) until the server's
## first unheld pose arrives, then follows the stream again.

const PlayerViews := preload("res://scripts/core/player_views.gd")
const AWAKE_INTERVAL := 0.05
const SLEEP_INTERVAL := 0.4
const SETTLE_REPEATS := 3
const MOVE_EPSILON := 0.004
const TURN_EPSILON := 0.004
const CCD_SPEED := 8.0
const INTERP_RATE := 14.0
const SNAP_DISTANCE := 6.0
const POSE_META := &"_pose_sent"
const SENT_POSE_META := &"_pose_sent_value"
const REPEAT_META := &"_pose_repeats"
const GRAVITY_META := &"_hold_gravity"
## What a held prop is swept against on the carrier's screen: World,
## PlacedProp, Vehicle and Storage interiors.
const HOLD_SWEEP_MASK := 1 | 16 | 128 | 512
## Carrier client after letting go: velocity the copy coasts with, and the
## msec until which held poses still in flight are ignored.
const COAST_META := &"_coast_velocity"
const AWAIT_META := &"_await_release_until"
const COAST_MAX_MSEC := 700
const COAST_GRAVITY := 9.8


# --------------------------------------------------------------------------
# Physics interpolation (physics/common/physics_interpolation)
# --------------------------------------------------------------------------
# With it on, the engine draws a node moved in physics ticks between its last
# two tick transforms, so motion is smooth above the tick rate (physics runs at
# 60 Hz; the dev PCs draw 144-240 fps). Opt in: the tree root is OFF
# ([method opt_in_tree], from WorldRuntime), so UI views, cinematics, tweens
# and spins (all moved in rendered frames) draw exactly as set, and only the
# bodies moved in physics ticks turn it ON for themselves ([method
# interpolate]: remote players, NPCs, cars, loose props, projectiles). A node
# OFF under an ON parent still rides the parent's drawn pose; only its own
# local transform is used as it is, so a render-frame spin or billboard under
# a body sets itself OFF. A body this peer moves in rendered frames for a while
# (a car played from a snapshot buffer, a carried copy) goes OFF meanwhile
# ([method set_render_driven]). Anything that jumps (teleport, seat, respawn)
# calls reset_physics_interpolation() so it is not drawn sliding across from
# where it was. The local player is OFF and smoothed by hand (see
# Player._view_apply). Turning the project setting off turns all of this off
# (the helpers then return the plain transforms).

## True while the tree draws physics-moved nodes interpolated.
static func interpolating(node: Node) -> bool:
	return node != null and node.is_inside_tree() and node.get_tree().physics_interpolation


## Nothing is interpolated unless it opts in (see the notes above).
static func opt_in_tree(tree: SceneTree) -> void:
	if tree != null and tree.root.physics_interpolation_mode != Node.PHYSICS_INTERPOLATION_MODE_OFF:
		tree.root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


## [param node] is moved in physics ticks: draw it interpolated (its children
## too, unless they opt out), starting from where it is now.
static func interpolate(node: Node) -> void:
	if node == null or node.physics_interpolation_mode == Node.PHYSICS_INTERPOLATION_MODE_ON:
		return
	node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON
	if node.is_inside_tree():
		node.reset_physics_interpolation()


## Shows [param node] again after it was hidden ([member Node3D.visible] off).
## The engine keeps no interpolated poses inside a hidden branch: a body that
## moved meanwhile (a van rolling on under the HEIST COMPLETE summary, on the
## host or a client's copy) keeps its children's old drawn poses, and
## any child that moves later (a van door swinging open) is drawn there,
## metres from the body, until the body itself moves. Rewriting the transform
## refreshes the whole branch; the reset stops it sliding over.
static func show_again(node: Node3D) -> void:
	if node == null:
		return
	node.visible = true
	if not node.is_inside_tree() or not node.is_physics_interpolated_and_enabled():
		return
	node.global_transform = node.global_transform
	node.reset_physics_interpolation()


## Where [param node] is drawn this frame. Render-frame readers (a camera
## following a car, a world marker over a walker) use it; in a physics tick it
## is the plain transform. The nearest interpolated node at or above
## [param node] gives its drawn pose; what sits below it is OFF and drawn as
## it is now.
static func drawn_transform(node: Node3D) -> Transform3D:
	if node == null:
		return Transform3D.IDENTITY
	if not interpolating(node) or Engine.is_in_physics_frame():
		return node.global_transform
	if node.is_physics_interpolated():
		return node.get_global_transform_interpolated()
	var up := node
	while not up.top_level:
		var parent := up.get_parent_node_3d()
		if parent == null:
			break
		if parent.is_physics_interpolated():
			return parent.get_global_transform_interpolated() \
				* (parent.global_transform.affine_inverse() * node.global_transform)
		up = parent
	return node.global_transform


static func drawn_position(node: Node3D) -> Vector3:
	return drawn_transform(node).origin


## A tween that moves [param node]: on the physics tick while the node is
## drawn interpolated (an idle tween would be blended back toward the last
## tick pose every frame and stutter), on rendered frames otherwise.
static func tween_for(node: Node) -> Tween:
	var tween := node.create_tween()
	if node.is_physics_interpolated_and_enabled():
		tween.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	return tween


## [param on]: this peer moves [param node] (an interpolated body) in rendered
## frames for now, so the engine must draw its transform as it is. Off again:
## back to interpolated, starting from where it is now (no slide from an old
## tick pose).
static func set_render_driven(node: Node, on: bool) -> void:
	if node == null:
		return
	if on:
		if node.physics_interpolation_mode != Node.PHYSICS_INTERPOLATION_MODE_OFF:
			node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		return
	interpolate(node)


static func configure_loose_body(body: RigidBody3D) -> void:
	body.can_sleep = true
	body.continuous_cd = false
	# Simulated (server) or lerped after the stream (clients) in physics ticks.
	interpolate(body)


## Physics state for a prop going into or out of someone's hands.
##
## Server: the body stays a live rigid body (no gravity, no sleep, CCD on) so
## the carry controller can steer it by velocity and walls really stop it.
## Clients: a frozen copy. While carried it has no collision so the people
## around it do not trip over a pose that is a few frames old.
static func apply_hold_state(body: RigidBody3D, carried: bool) -> void:
	if not NetUtil.is_server(body):
		body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		body.freeze = true
		if carried:
			body.collision_layer = 0
			body.collision_mask = 0
		elif body.has_method("restore_collision"):
			body.call("restore_collision")
		return
	if body.has_method("restore_collision"):
		body.call("restore_collision")
	if carried:
		if not body.has_meta(GRAVITY_META):
			body.set_meta(GRAVITY_META, body.gravity_scale)
		body.gravity_scale = 0.0
		body.can_sleep = false
		body.continuous_cd = true
	else:
		body.gravity_scale = float(body.get_meta(GRAVITY_META, 1.0))
		if body.has_meta(GRAVITY_META):
			body.remove_meta(GRAVITY_META)
		body.can_sleep = true
	body.freeze = false
	body.sleeping = false
	publish_pose(body)


static func configure_pose_sync(host: Node) -> void:
	var sync := host.get_node_or_null(^"Sync") as MultiplayerSynchronizer
	if sync != null:
		sync.queue_free()
	host.set_meta(POSE_META, -999.0)


static func publish_pose(host: Node3D) -> void:
	host.set("net_position", host.global_position)
	host.set("net_rotation", host.rotation)


static func flush_pose(host: Node3D, awake: bool, force: bool = false) -> void:
	publish_pose(host)
	if not NetUtil.is_server(host) or host.multiplayer.multiplayer_peer == null:
		return
	if not host.has_method("rpc_net_pose"):
		return
	var now := Time.get_ticks_msec() * 0.001
	var last := float(host.get_meta(POSE_META, -999.0))
	var wait := AWAKE_INTERVAL if awake else SLEEP_INTERVAL
	if not force and now - last < wait:
		return
	var pos: Vector3 = host.get("net_position")
	var rot: Vector3 = host.get("net_rotation")
	var carried := int(host.get("net_carried_by"))
	var repeats := int(host.get_meta(REPEAT_META, 0))
	if force or _pose_changed(host, pos, rot, carried):
		repeats = 0
	elif repeats >= SETTLE_REPEATS:
		return
	host.set_meta(REPEAT_META, repeats + 1)
	host.set_meta(POSE_META, now)
	host.set_meta(SENT_POSE_META, [pos, rot, carried])
	if host.has_method(&"send_net_pose"):
		# Spawned props pick their receivers (peers that have the spawn).
		host.call(&"send_net_pose", pos, rot, carried)
	else:
		host.rpc("rpc_net_pose", pos, rot, carried)


## Server: the resting pose has gone out its [constant SETTLE_REPEATS] times
## (or there is nobody to send it to), so a sleeping body can stop ticking.
static func pose_settled(host: Node) -> bool:
	if host.multiplayer.multiplayer_peer == null or not host.has_method("rpc_net_pose"):
		return true
	return int(host.get_meta(REPEAT_META, 0)) >= SETTLE_REPEATS


static func _pose_changed(host: Node, pos: Vector3, rot: Vector3, carried: int) -> bool:
	if not host.has_meta(SENT_POSE_META):
		return true
	var sent: Variant = host.get_meta(SENT_POSE_META)
	if typeof(sent) != TYPE_ARRAY or (sent as Array).size() < 3:
		return true
	if int(sent[2]) != carried:
		return true
	if (sent[0] as Vector3).distance_squared_to(pos) > MOVE_EPSILON * MOVE_EPSILON:
		return true
	var was: Vector3 = sent[1]
	return absf(angle_difference(was.x, rot.x)) + absf(angle_difference(was.y, rot.y)) \
		+ absf(angle_difference(was.z, rot.z)) > TURN_EPSILON


static func update_ccd(body: RigidBody3D, speed: float) -> void:
	var need := speed >= CCD_SPEED
	if body.continuous_cd != need:
		body.continuous_cd = need


## Client copy of a server body. True when it already sits on the last
## streamed pose and nobody local holds it (the caller may stop ticking).
static func tick_client_visual(host: Node3D, delta: float) -> bool:
	var local := _local_player(host)
	if local != null and local.carry != null and local.carry.holding == host:
		# The carrier's own copy: [CarryController] moves it every frame.
		return false
	if host.has_meta(COAST_META):
		if Time.get_ticks_msec() < int(host.get_meta(AWAIT_META, 0)):
			_coast(host, delta)
			return false
		end_coast(host)
	return _interpolate_pose(host, delta)


## Carrier client, the moment it lets go: the copy flies on from the hand
## (gravity, swept against walls) instead of hanging until the server's
## first unheld pose lands, and held poses still in flight are skipped.
static func begin_coast(host: Node3D, velocity: Vector3) -> void:
	if host == null or not is_instance_valid(host):
		return
	host.set_meta(COAST_META, velocity)
	host.set_meta(AWAIT_META, Time.get_ticks_msec() + COAST_MAX_MSEC)
	host.set("net_position", host.global_position)
	host.set("net_rotation", host.rotation)
	host.set_physics_process(true)


static func end_coast(host: Node) -> void:
	if host.has_meta(COAST_META):
		host.remove_meta(COAST_META)
	if host.has_meta(AWAIT_META):
		host.remove_meta(AWAIT_META)


## Client: false for a streamed pose the copy should skip, a held one still
## in flight after this peer let go. The first unheld pose ends the coast.
static func accept_pose(host: Node, carried_by: int) -> bool:
	if not host.has_meta(AWAIT_META):
		return true
	if carried_by != 0 and Time.get_ticks_msec() < int(host.get_meta(AWAIT_META)):
		return false
	end_coast(host)
	return true


static func _coast(host: Node3D, delta: float) -> void:
	var vel: Vector3 = host.get_meta(COAST_META, Vector3.ZERO)
	vel += Vector3.DOWN * COAST_GRAVITY * delta
	# From the coast's own last spot ([method begin_coast] and the line below
	# keep it in net_position), not the node's: a frozen copy set to its
	# release pose in a rendered frame is put back on its last physics-tick
	# pose by the physics server for a tick. A bag out of the hand (pinned in
	# the carrier's body every tick until then) started its flight from inside
	# the thrower instead of from the hold point.
	var from: Vector3 = host.get("net_position")
	var to := from + vel * delta
	# Swept against World / PlacedProp / Vehicle / Storage; already inside
	# something at the start (-1), it flies on rather than sticking.
	var safe := 1.0
	var body := host as CollisionObject3D
	if body != null and host.is_inside_tree():
		safe = sweep_fraction_between(host, _hold_sweep_exclude(body, null), host.global_basis, from, to)
	if safe >= 0.0 and safe < 1.0:
		to = from + (to - from) * safe
		vel = Vector3.ZERO
	host.global_position = to
	host.set("net_position", to)
	host.set_meta(COAST_META, vel)


## The carrier's copy heading for [param target], swept with its own shape so
## it stops at walls the way the server body does. The hold point itself is
## first pulled in along the view to where the shape fits (cast from the
## eye), so a wall in front shortens the hold instead of being pushed into;
## a copy that already sits in something (a corner turned into a wall) moves
## straight to that free spot rather than sliding on through.
static func swept_hold(host: Node3D, carrier: Player, target: Vector3) -> Vector3:
	var body := host as CollisionObject3D
	if body == null or not host.is_inside_tree() or carrier == null:
		return target
	var skip := _hold_sweep_exclude(body, carrier)
	var basis := host.global_basis
	var eye := carrier.aim_origin()
	var reach := sweep_fraction_between(host, skip, basis, eye, target)
	var goal := target if reach < 0.0 else eye + (target - eye) * reach
	var from := host.global_position
	var step := sweep_fraction_between(host, skip, basis, from, goal)
	if step < 0.0:
		return goal
	return from + (goal - from) * step


## Carrier client: true when the copy's shape at [param xform] would sit in
## World / PlacedProp / Vehicle / Storage (a turn into a wall).
static func hold_blocked_at(host: Node3D, carrier: Player, xform: Transform3D) -> bool:
	var body := host as CollisionObject3D
	var col := _first_shape(host)
	if body == null or col == null or not host.is_inside_tree():
		return false
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = col.shape
	params.transform = xform * col.transform
	params.collision_mask = HOLD_SWEEP_MASK
	params.exclude = _hold_sweep_exclude(body, carrier)
	return not host.get_world_3d().direct_space_state.intersect_shape(params, 1).is_empty()


## The body's shape (turned to [param basis]) cast from [param from] to
## [param to]: the free share of the way, or -1 when it overlaps at the start.
static func sweep_fraction_between(host: Node3D, skip: Array[RID], basis: Basis,
		from: Vector3, to: Vector3) -> float:
	var col := _first_shape(host)
	if col == null:
		return 1.0
	if from.distance_squared_to(to) < 0.0000001:
		return 1.0
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = col.shape
	params.transform = Transform3D(basis, from) * col.transform
	params.motion = to - from
	params.collision_mask = HOLD_SWEEP_MASK
	params.exclude = skip
	var hit := host.get_world_3d().direct_space_state.cast_motion(params)
	if hit.size() < 2:
		return 1.0
	var safe := float(hit[0])
	if safe <= 0.0 and float(hit[1]) <= 0.0:
		return -1.0
	return clampf(safe, 0.0, 1.0)


static func _first_shape(host: Node) -> CollisionShape3D:
	for child: Node in host.get_children():
		var col := child as CollisionShape3D
		if col != null and col.shape != null and not col.disabled:
			return col
	return null


static func _hold_sweep_exclude(body: CollisionObject3D, carrier: Player) -> Array[RID]:
	var skip: Array[RID] = [body.get_rid()]
	if carrier != null:
		skip.append(carrier.get_rid())
	for node: Node in body.find_children("*", "AnimatableBody3D", true, false):
		if node.is_in_group(&"storage_interior"):
			skip.append((node as CollisionObject3D).get_rid())
	# An open trunk / cabinet the prop is going into: its hull lets it pass.
	skip.append_array(StorageVolume.passable_hulls(body.get_tree(), body.global_position, body))
	return skip


static func _interpolate_pose(host: Node3D, delta: float) -> bool:
	var target: Vector3 = host.get("net_position")
	var rot: Vector3 = host.get("net_rotation")
	var now := host.rotation
	var gap := host.global_position.distance_squared_to(target)
	# Resting copies already sit on their target; skip the body transform writes.
	if gap < 0.000001 and absf(angle_difference(now.x, rot.x)) \
			+ absf(angle_difference(now.y, rot.y)) + absf(angle_difference(now.z, rot.z)) < 0.0005:
		return true
	if gap > SNAP_DISTANCE * SNAP_DISTANCE:
		host.global_position = target
		host.rotation = rot
		host.reset_physics_interpolation()
		return false
	var weight := 1.0 - exp(-INTERP_RATE * delta)
	host.global_position = host.global_position.lerp(target, weight)
	host.rotation = Vector3(
		lerp_angle(host.rotation.x, rot.x, weight),
		lerp_angle(host.rotation.y, rot.y, weight),
		lerp_angle(host.rotation.z, rot.z, weight))
	return false


static func _local_player(from: Node) -> Player:
	if from == null or not from.is_inside_tree():
		return null
	return PlayerViews.local_player(from.get_tree()) as Player
