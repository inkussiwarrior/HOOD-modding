class_name WorldProp
extends RigidBody3D

## Scene-placed clutter (barrels, boxes, ...). Can be held and thrown, but
## never goes into an inventory slot. Duplicate these scenes in the editor
## to scatter them; collision and grab prompts are built at runtime if missing.

const BODY_LAYER := 16
## World, players, NPCs, props, loose items, vehicles and storage interiors.
const BODY_MASK := 1 | 2 | 4 | 16 | 64 | 128 | 512
const RAGDOLL_SPEED := 3.8
const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
## Jolt only sleeps a body below ~3 cm/s, so bags in a pile can micro-jitter
## forever. Slower than this for [constant REST_SECONDS], unheld, it is put
## to sleep anyway.
const REST_SPEED := 0.15
const REST_SPIN := 0.6
const REST_SECONDS := 2.0
## A prop this far below its spot found no floor there ([method _pin_lost]).
const LOST_DEPTH := 40.0

@export var display_name: String = "Prop"

## Replicated. Clients interpolate these instead of running physics.
var net_position: Vector3 = Vector3.ZERO
var net_rotation: Vector3 = Vector3.ZERO
var net_carried_by: int = 0

var _rest_layer: int = BODY_LAYER
var _rest_mask: int = BODY_MASK
var _spawn_xform: Transform3D = Transform3D.IDENTITY
var _spawn_captured := false
var _interact_radius: float = 0.7
## Server: seconds spent below the rest speeds while awake.
var _still_for := 0.0
## Server: when (msec) an NPC walking into this prop last shoved it aside
## ([method NpcMover._push]). A shoved prop knocks nobody over for
## [constant SHOVE_GRACE_MSEC]: a barrel tipped by a passer-by is not a thrown one.
var shoved_msec := -100000
const SHOVE_GRACE_MSEC := 1500


## The map holds about a thousand of these. A prop rests asleep (no physics,
## no script tick) until something touches, carries or hits it, and drops back
## to sleep a couple of seconds after it stops.
func _ready() -> void:
	add_to_group(CarryController.GROUP)
	add_to_group(&"world_prop")
	collision_layer = BODY_LAYER
	collision_mask = BODY_MASK
	PhysicsUtil.configure_loose_body(self)
	if NetUtil.is_server(self):
		contact_monitor = true
		max_contacts_reported = 4
		if not body_entered.is_connected(_on_body_entered):
			body_entered.connect(_on_body_entered)
		# Placed in the editor at rest: start asleep instead of every prop
		# in the city settling at once on load.
		if owner != null and not freeze:
			sleeping = true
	if not NetUtil.is_server(self):
		freeze = true
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	PhysicsUtil.configure_pose_sync(self)
	PhysicsUtil.publish_pose(self)
	call_deferred("_finish_setup")
	call_deferred("_request_pose")
	set_physics_process(true)
	SaveGame.mark_dirty(self)


## Saved pose ([SavePropCache]): gone from the tree, gone from the save.
func _exit_tree() -> void:
	SaveGame.mark_dirty(self)
	CarryController.forget_clear(self)


func _request_pose() -> void:
	if NetUtil.is_server(self) or multiplayer.multiplayer_peer == null:
		return
	rpc_id(NetUtil.SERVER_ID, &"rpc_request_pose")


@rpc("any_peer", "call_remote", "reliable")
func rpc_request_pose() -> void:
	if not NetUtil.is_server(self):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer == 0:
		return
	rpc_id(peer, &"rpc_pose_snapshot", global_position, rotation, net_carried_by)


func _physics_process(delta: float) -> void:
	if NetUtil.is_server(self):
		# Ticking on the server means it may be moving (awake, carried,
		# stowed): the autosave asks for its pose again.
		SaveGame.mark_dirty(self)
		if freeze:
			# Frozen on the server = pinned in a StorageVolume, on a stove or
			# where it was lost: nothing to simulate. The volume marks it
			# dirty when it carries it along (StorageVolume._pin_all); every
			# unfreeze path turns the tick back on.
			set_physics_process(false)
			return
		if _spawn_captured and net_carried_by == 0 and _can_be_lost() \
				and global_position.y < _spawn_xform.origin.y - LOST_DEPTH:
			_pin_lost()
			return
		if sleeping:
			PhysicsUtil.flush_pose(self, false)
			# Settled pose sent (a few repeats for dropped packets): nothing
			# left to do until the body wakes (see [method _integrate_forces]).
			if net_carried_by == 0 and PhysicsUtil.pose_settled(self):
				set_physics_process(false)
		return
	if has_meta(&"cargo_hold"):
		return
	# Client copy sitting on the last streamed pose: idle until the next
	# pose or carry change arrives (see [method rpc_net_pose]).
	if PhysicsUtil.tick_client_visual(self, delta) and net_carried_by == 0:
		set_physics_process(false)


## Only runs while the body is awake, so whatever woke it (a hit, a blast,
## a script setting [member RigidBody3D.sleeping]) turns the tick back on.
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if not NetUtil.is_server(self) or freeze:
		return
	SaveGame.mark_dirty(self)
	if not is_physics_processing():
		set_physics_process(true)
	PhysicsUtil.flush_pose(self, not state.sleeping)
	PhysicsUtil.update_ccd(self, state.linear_velocity.length())
	if state.sleeping or net_carried_by != 0:
		_still_for = 0.0
		return
	if state.linear_velocity.length_squared() < REST_SPEED * REST_SPEED \
			and state.angular_velocity.length_squared() < REST_SPIN * REST_SPIN:
		_still_for += state.step
		if _still_for >= REST_SECONDS:
			_still_for = 0.0
			state.linear_velocity = Vector3.ZERO
			state.angular_velocity = Vector3.ZERO
			state.sleeping = true
	else:
		_still_for = 0.0


func setup(prop_name: String, size: Vector3) -> void:
	if prop_name != "":
		display_name = prop_name
	var volume := maxf(size.x * size.y * size.z, 0.05)
	mass = clampf(volume * 80.0, 2.0, 40.0)
	_interact_radius = maxf(0.55, size.length() * 0.32)
	if physics_material_override == null:
		var mat := PhysicsMaterial.new()
		mat.bounce = 0.08
		mat.friction = 0.85
		physics_material_override = mat


func capture_spawn() -> void:
	_spawn_xform = global_transform
	_spawn_captured = true


func carry_display_name() -> String:
	return display_name


func restore_collision() -> void:
	# Still pinned in a container (a grab the server turned down): it stays on
	# the Storage layer the volume put it on.
	var hold: Variant = get_meta(&"cargo_hold") if has_meta(&"cargo_hold") else null
	if is_instance_valid(hold) and hold is StorageVolume:
		collision_layer = (hold as StorageVolume).stored_layer(self)
	else:
		collision_layer = StorageVolume.LAYER if is_instance_valid(hold) else _rest_layer
	collision_mask = _rest_mask


## Sitting in a [StorageVolume]. The volume owns freeze and collision.
func set_cargo_stored(_on: bool) -> void:
	set_physics_process(true)


func drop_extent_y() -> float:
	for child: Node in get_children():
		var col := child as CollisionShape3D
		if col == null or col.shape == null:
			continue
		if col.shape is BoxShape3D:
			return (col.shape as BoxShape3D).size.y * 0.5
		if col.shape is SphereShape3D:
			return (col.shape as SphereShape3D).radius
		if col.shape is CapsuleShape3D:
			var cap := col.shape as CapsuleShape3D
			return cap.height * 0.5 + cap.radius
	return 0.12


func apply_carried(carried: bool, peer_id: int = 0) -> void:
	set_physics_process(true)
	net_carried_by = peer_id if carried else 0
	CarryController.note_carrier(self, net_carried_by)
	if carried:
		set_meta(&"carrier_peer", peer_id)
		if peer_id > 0:
			set_meta(CarryController.LAST_HANDS_META, peer_id)
	elif has_meta(&"carrier_peer"):
		remove_meta(&"carrier_peer")
	PhysicsUtil.apply_hold_state(self, carried)
	if not carried and not NetUtil.is_server(self):
		# This peer's bodies stay clear of the copy a moment, as the server's
		# do of the real body ([method CarryController.except_released]).
		CarryController.except_released(self, int(get_meta(CarryController.LAST_HANDS_META, 0)))
	PhysicsUtil.flush_pose(self, true, true)
	var area := get_node_or_null(^"Interact") as Area3D
	if area != null:
		area.collision_layer = 0 if carried else 8


## The one-off answer to [method rpc_request_pose], reliable: a prop at rest
## streams nothing more, so a lost unreliable answer left a late joiner's copy
## where the scene file put it (a cart in a wall, a ghost collider).
@rpc("authority", "call_remote", "reliable")
func rpc_pose_snapshot(pos: Vector3, rot: Vector3, carried_by: int) -> void:
	rpc_net_pose(pos, rot, carried_by)


@rpc("authority", "call_remote", "unreliable_ordered")
func rpc_net_pose(pos: Vector3, rot: Vector3, carried_by: int) -> void:
	if NetUtil.is_server(self):
		return
	if not PhysicsUtil.accept_pose(self, carried_by):
		return
	net_position = pos
	net_rotation = rot
	net_carried_by = carried_by
	CarryController.note_carrier(self, carried_by)
	set_physics_process(true)


@rpc("authority", "call_remote", "reliable")
func rpc_set_carried(carried: bool, peer_id: int = 0) -> void:
	apply_carried(carried, peer_id)


func to_save_state() -> Dictionary:
	return {
		"pos": [global_position.x, global_position.y, global_position.z],
		"rot": [rotation.x, rotation.y, rotation.z],
	}


func apply_save_state(data: Variant) -> void:
	SaveGame.mark_dirty(self)
	if typeof(data) != TYPE_DICTIONARY:
		return
	var row: Dictionary = data
	var pos: Variant = row.get("pos", [])
	if typeof(pos) == TYPE_ARRAY and (pos as Array).size() >= 3:
		var a: Array = pos
		global_position = Vector3(float(a[0]), float(a[1]), float(a[2]))
	var rot: Variant = row.get("rot", [])
	if typeof(rot) == TYPE_ARRAY and (rot as Array).size() >= 3:
		var r: Array = rot
		rotation = Vector3(float(r[0]), float(r[1]), float(r[2]))
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	reset_physics_interpolation()
	PhysicsUtil.publish_pose(self)
	set_physics_process(true)


## Server: this prop fell [constant LOST_DEPTH] below its spot, so there is
## no floor under it (map edge, a mesh without collision, a pocket placed past
## its terrace). Left alone it falls forever: an awake CCD body every tick.
## Put it back and pin it.
func _pin_lost() -> void:
	reset_for_new_game()
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	freeze = true
	continuous_cd = false
	push_warning("%s %s has no floor under its spot; pinned it there." % [
		"TrashBag" if self is TrashBag else "WorldProp", get_path()])


## False while the prop is parked off-map on purpose (a dumped trash bag).
func _can_be_lost() -> bool:
	return true


func reset_for_new_game() -> void:
	SaveGame.mark_dirty(self)
	if _spawn_captured:
		global_transform = _spawn_xform
		reset_physics_interpolation()
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	apply_carried(false)
	sleeping = false
	_still_for = 0.0
	PhysicsUtil.publish_pose(self)


func _finish_setup() -> void:
	var mi := _find_mesh()
	if mi != null:
		var size := _mesh_size(mi)
		if physics_material_override == null:
			var label := display_name
			if label == "" or label == "Prop":
				label = _nice_name(name)
			setup(label, size)
		if get_node_or_null(^"Shape") == null:
			_build_shape(mi, size)
	if not _spawn_captured:
		capture_spawn()
	_ensure_interact()
	PhysicsUtil.publish_pose(self)


func _find_mesh() -> MeshInstance3D:
	for node: Node in find_children("*", "MeshInstance3D", true, false):
		return node as MeshInstance3D
	return null


func _mesh_size(mi: MeshInstance3D) -> Vector3:
	if mi.mesh == null:
		return Vector3(0.4, 0.4, 0.4)
	var aabb := mi.mesh.get_aabb()
	var scale := mi.global_transform.basis.get_scale().abs()
	return Vector3(aabb.size.x * scale.x, aabb.size.y * scale.y, aabb.size.z * scale.z)


func _build_shape(mi: MeshInstance3D, size: Vector3) -> void:
	var col := CollisionShape3D.new()
	col.name = "Shape"
	var convex: Shape3D = null
	var scale := mi.global_transform.basis.get_scale().abs()
	if mi.mesh != null and scale.is_equal_approx(Vector3.ONE):
		convex = mi.mesh.create_convex_shape(true, true)
	if convex != null:
		col.shape = convex
		add_child(col)
		col.global_transform = mi.global_transform
	else:
		var box := BoxShape3D.new()
		box.size = size
		col.shape = box
		add_child(col)
		if mi.mesh != null:
			var center := mi.mesh.get_aabb().get_center()
			col.global_position = mi.to_global(center)


## The node name as players read it, variant numbers dropped ("Crate03" ->
## "Crate"): [method WorldPropExtractor.display_name_of].
func _nice_name(raw: String) -> String:
	return WorldPropExtractor.display_name_of(raw)


func _on_body_entered(other: Node) -> void:
	# A flat stripped bare ([method BuildingInterior._strip_items]) takes its
	# props out of the tree one by one, and a touching prop already out still
	# hears the contact: no tree, no multiplayer to ask.
	if not is_inside_tree() or not NetUtil.is_server(self) or freeze:
		return
	# Swinging a held box around should not floor people or shove cars.
	if net_carried_by != 0:
		return
	if other is Vehicle:
		var speed := linear_velocity.length()
		if speed >= 2.2:
			(other as Vehicle).apply_prop_bump(linear_velocity, global_position)
		return
	var target := Damage.victim_of(other)
	if target == null:
		return
	var speed := linear_velocity.length()
	if speed < RAGDOLL_SPEED or Time.get_ticks_msec() - shoved_msec < SHOVE_GRACE_MSEC:
		return
	var push := linear_velocity.normalized()
	if push.length_squared() < 0.01:
		push = Vector3.FORWARD
	var strength := clampf(mass * speed * 0.18, 6.0, 16.0)
	var impulse := push * strength + Vector3.UP * 3.4
	if target.has_method("apply_prop_knock"):
		target.call("apply_prop_knock", impulse, global_position)


## E holds clutter in the hands ([method CarryController.try_grab_with_e]).
func grabs_with_e() -> bool:
	return true


func _ensure_interact() -> void:
	if has_node(^"Interact"):
		return
	var area := Interactable.new()
	area.name = "Interact"
	area.display_name = display_name
	area.verb = "Hold"
	area.max_distance = 3.0
	area.sound_on_interact = &""
	area.visual_root_path = ^".."
	# E (or LMB) holds it, even with a weapon drawn ([method grabs_with_e]).
	area.prompt_key = "E"
	area.marker_hollow = true
	area.prompt_provider = func(p: Node) -> String:
		return CarryController.grab_prompt(p as Player, self, display_name)
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = _interact_radius
	shape.shape = sphere
	area.add_child(shape)
	add_child(area)
	area.refresh_visuals()
