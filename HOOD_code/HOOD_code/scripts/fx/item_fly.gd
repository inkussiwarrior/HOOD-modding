class_name ItemFly
extends Object

## One look for an item flying between the world and a player, on whatever
## peer calls it (nothing here replicates; the server sends the RPC that
## starts it: [method ItemPickup.fly_to], [method ItemPickup.fly_in_from],
## [method Player.server_item_fly]).
##
## Into a player: the model chases their chest along a small arc, shrinking,
## and is freed on arrival (pockets, the storage window's takes, a cannabis
## harvest). Out to a rest spot: the model starts small at the hands and
## grows into where it now lies (G into a drawer, the storage window's puts).
## Into a mouth: the model pops, then dives in and is gone (food and drinks
## eaten out of the hand, [method Player._rpc_eaten]).

## Seconds one flight takes.
const SECONDS := 0.32
## Peak height of the arc into a player, metres.
const ARC := 0.35
## Peak height of the arc out to a rest spot, metres.
const LIFT := 0.3
## Chest height a flight into a player aims at, above their feet.
const CHEST := 1.05
## Eaten food: seconds of the dive, the pop before it (scale and seconds) and
## the size it ends at. [method HandHolder.play_gulp] is the first-person twin.
const GULP_SECONDS := 0.22
const GULP_POP := 1.12
const GULP_POP_SECONDS := 0.05
const GULP_SHRINK := 0.55


## Flies [param ghost] (already in the world, at its start pose) into
## [param p]'s chest, chasing them if they move, then frees it. After
## [param delay] seconds (hidden until then).
static func into_player(ghost: Node3D, p: Node3D, seconds: float = SECONDS,
		delay: float = 0.0) -> Tween:
	if ghost == null or p == null or not ghost.is_inside_tree():
		return null
	var start := ghost.global_position
	var size := ghost.scale
	# A weak ref: a lambda holding the player errors every frame once they leave.
	var who: WeakRef = weakref(p)
	var land := func(t: float) -> void:
		var flyer := who.get_ref() as Node3D
		if flyer == null or not flyer.is_inside_tree() or not is_instance_valid(ghost):
			return
		var target := flyer.global_position + Vector3.UP * CHEST
		ghost.global_position = start.lerp(target, t) + Vector3.UP * sin(t * PI) * ARC
		ghost.scale = size * lerpf(1.0, 0.25, t * t)
	var tween := ghost.create_tween()
	if delay > 0.0:
		ghost.visible = false
		tween.tween_interval(delay)
		tween.tween_callback(func() -> void: ghost.visible = true)
	tween.tween_method(land, 0.0, 1.0, seconds).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_callback(ghost.queue_free)
	return tween


## Eaten or drunk, seen from outside: [param ghost] (already in the world, at
## the eater's hand) pops, dives into [param mouth], chasing it, and is freed.
static func into_mouth(ghost: Node3D, mouth: Node3D) -> Tween:
	if ghost == null or not ghost.is_inside_tree():
		return null
	var start := ghost.global_position
	var size := ghost.scale
	var who: WeakRef = weakref(mouth)
	var dive := func(t: float) -> void:
		if not is_instance_valid(ghost):
			return
		var at := who.get_ref() as Node3D
		var target := at.global_position if at != null and at.is_inside_tree() \
			else start + Vector3.DOWN * 0.3
		ghost.global_position = start.lerp(target, t)
		ghost.scale = size * lerpf(GULP_POP, GULP_SHRINK, t)
	var tween := ghost.create_tween()
	tween.tween_property(ghost, ^"scale", size * GULP_POP, GULP_POP_SECONDS)
	tween.tween_method(dive, 0.0, 1.0, GULP_SECONDS).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_callback(ghost.queue_free)
	return tween


## Flies [param ghost] (a child resting at its own transform) out of
## [param from] (world), growing into that rest pose. Shown from the start
## of its flight, so a hidden ghost stays hidden for [param delay] seconds.
static func to_rest(ghost: Node3D, from: Vector3, seconds: float = SECONDS,
		delay: float = 0.0) -> Tween:
	if ghost == null or not ghost.is_inside_tree():
		return null
	var host := ghost.get_parent() as Node3D
	var rest := ghost.transform
	var size := rest.basis.get_scale()
	var start := host.to_local(from) if host != null else from
	var up := Vector3.UP * LIFT
	if host != null:
		up = host.to_local(host.global_position + Vector3.UP * LIFT) - host.to_local(host.global_position)
	var land := func(t: float) -> void:
		if not is_instance_valid(ghost):
			return
		ghost.position = start.lerp(rest.origin, t) + up * sin(t * PI)
		ghost.scale = size * lerpf(0.3, 1.0, t)
	var tween := ghost.create_tween()
	if delay > 0.0:
		ghost.visible = false
		tween.tween_interval(delay)
	else:
		# This frame already draws it at the hands, not at rest.
		ghost.visible = true
		land.call(0.0)
	tween.tween_callback(func() -> void:
		if is_instance_valid(ghost):
			ghost.visible = true
			land.call(0.0))
	tween.tween_method(land, 0.0, 1.0, seconds).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_callback(func() -> void:
		if is_instance_valid(ghost):
			ghost.transform = rest)
	return tween


## A model of [param item_id] with no body behind it (already in a bag) flies
## from [param from] into [param p].
static func item_into_player(item_id: StringName, from: Vector3, p: Node3D,
		delay: float = 0.0) -> Node3D:
	var ghost := make_ghost(item_id, from)
	if ghost != null:
		into_player(ghost, p, SECONDS, delay)
	return ghost


## A model of [param item_id] flies out of [param from] to [param at] (world)
## and is gone on arrival: a body is waiting there, or shows up after.
static func item_to_point(item_id: StringName, from: Vector3, at: Vector3,
		delay: float = 0.0) -> Node3D:
	var ghost := make_ghost(item_id, at)
	if ghost == null:
		return null
	var tween := to_rest(ghost, from, SECONDS, delay)
	if tween != null:
		tween.tween_callback(ghost.queue_free)
	return ghost


## A fresh copy of [param item_id]'s model the way a pickup shows it, its
## middle at [param at], under the world's [code]LocalFx[/code]. Null with no
## world or no item.
static func make_ghost(item_id: StringName, at: Vector3) -> Node3D:
	var world := WorldRuntime.current
	var item := ItemDB.get_item(item_id)
	if world == null or item == null:
		return null
	var model := Placeholder.drop_visual_for(item)
	if model == null:
		return null
	var host: Node3D = world.local_fx if world.local_fx != null else world
	var ghost := Node3D.new()
	ghost.name = "ItemFly"
	ghost.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	ghost.add_child(model)
	model.position -= _bounds_of(model).get_center()
	for node: Node in model.find_children("*", "CollisionObject3D", true, false):
		(node as CollisionObject3D).collision_layer = 0
		(node as CollisionObject3D).collision_mask = 0
	for node: Node in model.find_children("*", "GeometryInstance3D", true, false):
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	host.add_child(ghost)
	ghost.global_position = at
	return ghost


static func _bounds_of(model: Node3D) -> AABB:
	var out := AABB()
	var found := false
	var meshes: Array[Node] = model.find_children("*", "MeshInstance3D", true, false)
	meshes.append(model)
	for node: Node in meshes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var at: Node = mi
		while at != null and at != model.get_parent():
			if at is Node3D:
				xf = (at as Node3D).transform * xf
			at = at.get_parent()
		var box := xf * mi.mesh.get_aabb()
		out = box if not found else out.merge(box)
		found = true
	return out
