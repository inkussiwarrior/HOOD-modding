class_name LockRig
extends Node3D

## Base for the 3D locks the lock games mount on the player's camera: the
## door pin lock ([code]lockpick_rig.gd[/code]), the car wheel
## ([code]car_lock_rig.gd[/code]) and the ATM breach box
## ([code]atm_lock_rig.gd[/code]). They render in the low-res world view, so
## they get the PSX look and the world's post for free, and only exist while
## their window is open.
##
## The base mounts the rig a fixed share of the view in front of the lens
## (the distance follows the camera FOV), lights it, leans it a few degrees
## toward the mouse cursor ([constant FOLLOW_TILT]), and lays the spare picks
## from the bag on a strip beside the lock ([method set_stock]); a pick that
## snaps drops off it ([method _drop_spare]). Subclasses
## build the lock in [method _build] and set [member cam_offset],
## [member cam_tilt], [member dock_local] and [member stock_local].

const PICK_SCENE := preload("res://assets/items/Crafting/lockpick.glb")
const BASIC_TINT := Color(0.72, 0.7, 0.62)
const ADVANCED_TINT := Color(0.55, 0.62, 0.72)
## Spare picks drawn per tier; the rest stay in the bag.
const STOCK_MAX_BASIC := 6
const STOCK_MAX_ADVANCED := 4
const STOCK_LENGTH := 0.052
const STOCK_PITCH := 0.012
## A snapped pick kicks up, flashes red ([constant SNAP_RED]), then falls
## [constant DROP_FALL] (rig metres) with a [constant DROP_TUMBLE] degree
## tumble and fades, over [constant DROP_SECONDS].
const DROP_SECONDS := 0.62
const DROP_KICK := 0.07
const DROP_FALL := 0.07
const DROP_TUMBLE := 55.0
const SNAP_RED := UITheme.ERROR
## The snap: a short noise crack, pitched down.
const SNAP_SFX := &"card_deal"
## FOV the offsets are tuned at.
const BASE_FOV := 75.0
## The lock is built in real-ish metres, then shrunk about the lens (same
## picture) until its origin sits this far in front of it, at every FOV: far
## enough that the tools coming back toward the lens stay past the near plane
## ([constant NEAR_MARGIN]), near enough that the whole rig stays inside the
## player capsule (radius 0.34) and never sinks into the wall, door or car it
## is picking. A wider FOV makes the rig bigger at this depth instead of
## pulling it closer, so it fills the same share of the view.
const LENS_DEPTH := 0.17
## Every mesh of the rig stays at least this far (metres) past the camera's
## near plane (smoke [code]_test_lock_rig_frame[/code]).
const NEAR_MARGIN := 0.01
## Cursor follow: the lock turns its face toward the mouse by up to this many
## degrees (pitch, yaw) and drifts this far (rig metres), eased at
## [constant FOLLOW_RATE] per second.
const FOLLOW_TILT := Vector2(4.0, 6.0)
const FOLLOW_SHIFT := 0.012
const FOLLOW_RATE := 5.0
## Key light reach, rig metres.
const FILL_RANGE := 0.55
## A pad stick past this (or any pad button) hands the rig back to rest.
const PAD_DEAD := 0.3

## Rig origin in camera space at [constant BASE_FOV], in rig metres (the
## mount scales it to [constant LENS_DEPTH]).
var cam_offset := Vector3(0.0, -0.04, -0.36)
## Rig tilt (degrees) so the lock leans toward the lens.
var cam_tilt := Vector3(12.0, 0.0, 0.0)
## Point (rig space) the counter dock hangs under.
var dock_local := Vector3(0.0, -0.05, 0.0)
## Top-left of the spare-pick strip (rig space).
var stock_local := Vector3(-0.15, -0.02, 0.0)
## Key light in front of the lock (energy, rig-space position).
var fill_energy := 1.4
var fill_at := Vector3(0.05, 0.08, 0.12)

## Off pins the rig at rest (captures, tests).
var follow_cursor := true

var _rest_pos := Vector3.ZERO
## Scale the mount gave the rig (rig metres to camera metres).
var _rig_scale := 1.0
## -1..1 of the screen, eased toward the cursor.
var _follow := Vector2.ZERO
var _mouse_seen := Vector2.INF
## The mouse moved since the mount (and no pad input since).
var _mouse_live := false
var _stock_root: Node3D
var _stock_picks: Array[Node3D] = []
var _stock_mats: Array[StandardMaterial3D] = []
var _stock_inv: Inventory
var _stock_sig := Vector2i(-1, -1)
## Picks in the bag last seen (basic, advanced), uncapped; -1 before the first look.
var _stock_count := Vector2i(-1, -1)


func _ready() -> void:
	_build_light()
	_build()


## Subclasses build their lock here.
func _build() -> void:
	pass


## Rig metres to camera metres at [param fov]: the rig origin lands at
## [constant LENS_DEPTH] and, at [constant BASE_FOV], [member cam_offset]
## away in rig metres (a wider FOV, a shorter way in rig metres, so the lock
## fills the same share of the view).
func mount_scale(fov: float) -> float:
	var reach := tan(deg_to_rad(BASE_FOV * 0.5)) / tan(deg_to_rad(clampf(fov, 30.0, 120.0) * 0.5))
	return LENS_DEPTH / maxf(absf(cam_offset.z) * reach, 0.01)


func mount_on(camera: Camera3D) -> void:
	if camera == null:
		return
	if get_parent() != camera:
		if get_parent() != null:
			get_parent().remove_child(self)
		camera.add_child(self)
	_rig_scale = mount_scale(camera.fov)
	_rest_pos = Vector3(cam_offset.x * _rig_scale, cam_offset.y * _rig_scale, -LENS_DEPTH)
	position = _rest_pos
	rotation_degrees = cam_tilt
	scale = Vector3.ONE * _rig_scale
	var fill := get_node_or_null(^"Fill") as OmniLight3D
	if fill != null:
		fill.omni_range = FILL_RANGE * _rig_scale
	_follow = Vector2.ZERO
	_mouse_seen = Vector2.INF
	_mouse_live = false
	visible = true


## Leans the lock a few degrees toward the cursor (see [constant FOLLOW_TILT]).
## Rests centred until the mouse moves, and again after pad input.
func _process(delta: float) -> void:
	if not visible or camera() == null:
		return
	var want := _cursor_aim()
	if want == _follow and _follow == Vector2.ZERO:
		return
	_follow = _follow.lerp(want, 1.0 - exp(-FOLLOW_RATE * delta))
	if _follow.length_squared() < 0.000001 and want == Vector2.ZERO:
		_follow = Vector2.ZERO
	lean_to(_follow)


## Poses the rig leaned toward [param follow] (-1..1 of the screen, y down).
func lean_to(follow: Vector2) -> void:
	_follow = follow
	position = _rest_pos + Vector3(follow.x, -follow.y, 0.0) * FOLLOW_SHIFT * _rig_scale
	rotation_degrees = cam_tilt + Vector3(follow.y * FOLLOW_TILT.x, follow.x * FOLLOW_TILT.y, 0.0)


## Cursor offset from the screen centre, -1..1 (y down), or zero at rest.
func _cursor_aim() -> Vector2:
	if not follow_cursor or not Juicy.enabled() \
			or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return Vector2.ZERO
	var root := get_tree().root
	var at := root.get_mouse_position()
	if _mouse_seen != Vector2.INF and at.distance_squared_to(_mouse_seen) > 0.25:
		_mouse_live = true
	_mouse_seen = at
	if _mouse_live and _pad_used():
		_mouse_live = false
	if not _mouse_live:
		return Vector2.ZERO
	var half := root.get_visible_rect().size * 0.5
	if half.x < 4.0 or half.y < 4.0:
		return Vector2.ZERO
	return ((at - half) / half).limit_length(1.0)


static func _pad_used() -> bool:
	for pad: int in Input.get_connected_joypads():
		for axis in 4:
			if absf(Input.get_joy_axis(pad, axis as JoyAxis)) > PAD_DEAD:
				return true
		for button in 15:
			if Input.is_joy_button_pressed(pad, button as JoyButton):
				return true
	return false


func dismount() -> void:
	visible = false
	watch_stock(null)
	if get_parent() != null:
		get_parent().remove_child(self)


func _exit_tree() -> void:
	watch_stock(null)


## Keeps the spare-pick strip in step with [param bag] (null stops).
func watch_stock(bag: Inventory) -> void:
	if _stock_inv != null and is_instance_valid(_stock_inv) \
			and _stock_inv.changed.is_connected(_refresh_stock):
		_stock_inv.changed.disconnect(_refresh_stock)
	_stock_inv = bag
	_stock_count = Vector2i(-1, -1)
	if bag == null:
		return
	if not bag.changed.is_connected(_refresh_stock):
		bag.changed.connect(_refresh_stock)
	_refresh_stock()


func _refresh_stock() -> void:
	if _stock_inv == null or not is_instance_valid(_stock_inv):
		return
	var basic := _stock_inv.count_of(&"lockpick")
	var advanced := _stock_inv.count_of(&"advanced_lockpick")
	# One fewer than last time: that pick snapped. Its slot is the last of its
	# tier on the strip as it stood (advanced first, then basic).
	if _stock_count.x >= 0:
		var shown_adv := mini(_stock_count.y, STOCK_MAX_ADVANCED)
		if advanced < _stock_count.y:
			_drop_spare(shown_adv - 1, true)
		elif basic < _stock_count.x:
			_drop_spare(shown_adv + mini(_stock_count.x, STOCK_MAX_BASIC) - 1, false)
	_stock_count = Vector2i(basic, advanced)
	set_stock(basic, advanced)


## Picks standing on the strip right now.
func stock_shown() -> int:
	var shown := 0
	for pick: Node3D in _stock_picks:
		if pick.visible:
			shown += 1
	return shown


## Snapped picks still falling off the strip.
func drops_falling() -> int:
	if _stock_root == null:
		return 0
	var falling := 0
	for child: Node in _stock_root.get_children():
		if child.name.begins_with("Drop") and not child.is_queued_for_deletion():
			falling += 1
	return falling


## The pick in strip slot [param index] snaps: a copy kicks up and flashes
## red, then tumbles down off the strip and fades. The strip itself has
## already moved on ([method set_stock]). Juice off: just the sound.
func _drop_spare(index: int, advanced: bool) -> void:
	Sfx.play_ui(SNAP_SFX, -3.0, 0.72)
	if index < 0 or not Juicy.enabled():
		return
	if _stock_root == null:
		_build_stock()
		_stock_root.position = stock_local
	var tint := ADVANCED_TINT if advanced else BASIC_TINT
	var mat := _metal(tint, 0.45)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var pick := _spare_pick(mat)
	pick.name = "Drop"
	var rest := -4.0 + float(index % 3) * 3.0
	pick.position = Vector3(STOCK_PITCH * float(index), 0.0, 0.004)
	pick.rotation_degrees = Vector3(0.0, 0.0, rest)
	_stock_root.add_child(pick, true)
	var side := -1.0 if index % 2 == 0 else 1.0
	var fall := DROP_SECONDS - DROP_KICK
	var t := pick.create_tween()
	t.set_parallel(true)
	# Snap: a hop and a red flash.
	t.tween_property(pick, ^"position:y", DROP_FALL * 0.12, DROP_KICK)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_method(_tint_drop.bind(mat, tint), 0.0, 1.0, DROP_KICK * 1.6)
	# Drop: gravity, a tumble toward the lens, then gone.
	t.chain().tween_property(pick, ^"position:y", -DROP_FALL, fall)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_property(pick, ^"position:z", 0.018, fall)
	t.tween_property(pick, ^"rotation_degrees:z", rest + side * DROP_TUMBLE, fall)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	t.tween_property(mat, ^"albedo_color:a", 0.0, fall * 0.55).set_delay(fall * 0.45)
	t.chain().tween_callback(pick.queue_free)


## Steel to red, lit so it reads in the low-res view.
func _tint_drop(k: float, mat: StandardMaterial3D, steel: Color) -> void:
	var col := steel.lerp(SNAP_RED, k)
	col.a = mat.albedo_color.a
	mat.albedo_color = col
	mat.emission = Color(steel * 0.22).lerp(SNAP_RED * 0.6, k)


## World point the counter dock hangs under.
func dock_point() -> Vector3:
	return to_global(dock_local)


func camera() -> Camera3D:
	return get_parent() as Camera3D


## Spare picks beside the lock: advanced ones (blue steel) first, then basic.
## A pick that snaps simply leaves the strip.
func set_stock(basic: int, advanced: int) -> void:
	var sig := Vector2i(mini(basic, STOCK_MAX_BASIC), mini(advanced, STOCK_MAX_ADVANCED))
	if sig == _stock_sig:
		return
	_stock_sig = sig
	if _stock_root == null:
		_build_stock()
	_stock_root.position = stock_local
	for i in _stock_picks.size():
		var shown := i < sig.y + sig.x
		_stock_picks[i].visible = shown
		if shown:
			_stock_mats[i].albedo_color = ADVANCED_TINT if i < sig.y else BASIC_TINT
			_stock_mats[i].emission = _stock_mats[i].albedo_color * 0.22


## The strip and one pick per slot, built once; [method set_stock] only
## shows, hides and tints them.
func _build_stock() -> void:
	_stock_root = Node3D.new()
	_stock_root.name = "Stock"
	add_child(_stock_root)
	var count := STOCK_MAX_BASIC + STOCK_MAX_ADVANCED
	_add_box(_stock_root, "Strip", Vector3(STOCK_PITCH * float(count) + 0.01, STOCK_LENGTH + 0.012, 0.003),
		_paint(Color(0.07, 0.06, 0.05), 0.9),
		Vector3((STOCK_PITCH * float(count) + 0.01) * 0.5 - 0.005 - STOCK_PITCH * 0.5,
			-STOCK_LENGTH * 0.5, -0.004))
	for i in count:
		var mat := _metal(BASIC_TINT, 0.45)
		var pick := _spare_pick(mat)
		pick.name = "Pick%d" % i
		pick.position = Vector3(STOCK_PITCH * float(i), 0.0, 0.0)
		pick.rotation_degrees = Vector3(0.0, 0.0, -4.0 + float(i % 3) * 3.0)
		_stock_root.add_child(pick)
		_stock_picks.append(pick)
		_stock_mats.append(mat)


## One lockpick model standing on its tip, [constant STOCK_LENGTH] long.
func _spare_pick(mat: StandardMaterial3D) -> Node3D:
	var wrap := Node3D.new()
	var model := PICK_SCENE.instantiate() as Node3D
	if model == null:
		return wrap
	wrap.add_child(model)
	var aabb := _aabb_of(wrap)
	# Stand the longest side along Y.
	if aabb.size.x >= aabb.size.y and aabb.size.x >= aabb.size.z:
		model.rotation_degrees = Vector3(0.0, 0.0, 90.0)
	elif aabb.size.z >= aabb.size.y:
		model.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	aabb = _aabb_of(wrap)
	var long := maxf(aabb.size.y, 0.001)
	model.scale = Vector3.ONE * (STOCK_LENGTH / long)
	aabb = _aabb_of(wrap)
	model.position = Vector3(-aabb.get_center().x, -aabb.end.y, -aabb.get_center().z)
	for node: Node in wrap.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for s in mi.get_surface_override_material_count():
			mi.set_surface_override_material(s, mat)
		_finish_mesh(mi)
	return wrap


func _build_light() -> void:
	var fill := OmniLight3D.new()
	fill.name = "Fill"
	fill.light_color = Color(0.95, 0.93, 0.86)
	fill.light_energy = fill_energy
	fill.omni_range = FILL_RANGE * _rig_scale
	fill.shadow_enabled = false
	# Flat falloff: the light sits centimetres from the lock, where inverse
	# square would blow it out.
	fill.omni_attenuation = 0.0
	fill.position = fill_at
	add_child(fill)


# --------------------------------------------------------------------------
# Mesh helpers
# --------------------------------------------------------------------------

## Seats a tool model (awl, screwdriver) under [param parent]: [param length]
## long, its tip on the parent's origin and its handle back toward +Z (the
## lens), turned by [param tilt_deg].
func _mount_tool(
		parent: Node3D,
		packed: PackedScene,
		length: float,
		albedo: Texture2D,
		tilt_deg: Vector3
) -> void:
	var wrap := Node3D.new()
	wrap.name = "Model"
	wrap.rotation_degrees = tilt_deg
	parent.add_child(wrap)
	var model := packed.instantiate() as Node3D
	if model == null:
		return
	wrap.add_child(model)
	var aabb := _aabb_of(wrap)
	var long := maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z))
	model.scale = Vector3.ONE * (length / maxf(long, 0.001))
	# Meshes stand on Y with the handle at +Y. +90 X seats the tip at the
	# origin and sends the handle back toward +Z (the camera).
	model.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	aabb = _aabb_of(wrap)
	var center := aabb.get_center()
	model.position = Vector3(-center.x, -center.y, -aabb.position.z)
	for node: Node in wrap.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var tex := albedo
		var existing := mi.get_active_material(0)
		if existing is StandardMaterial3D and existing.albedo_texture != null:
			tex = existing.albedo_texture
		if tex != null:
			mi.material_override = _tool_material(tex)
		_finish_mesh(mi)

func _finish_mesh(mi: MeshInstance3D) -> void:
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.extra_cull_margin = 0.4


func _add_box(parent: Node3D, node_name: String, box_size: Vector3, mat: Material,
		pos: Vector3, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := BoxMesh.new()
	mesh.size = box_size
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	_finish_mesh(mi)
	parent.add_child(mi)
	return mi


func _add_cyl(
		parent: Node3D,
		node_name: String,
		radius: float,
		height: float,
		mat: Material,
		pos: Vector3,
		rot_deg: Vector3,
		segments: int = 20
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 0
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	_finish_mesh(mi)
	parent.add_child(mi)
	return mi


## A flat ring sector in the XY plane facing +Z, [param depth] thick
## (from z 0 to z depth). Angles in radians, counter-clockwise from +X.
static func arc_mesh(r_in: float, r_out: float, a0: float, a1: float, depth: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var steps := maxi(2, ceili(absf(a1 - a0) / deg_to_rad(6.0)))
	for k in steps:
		var t0 := lerpf(a0, a1, float(k) / float(steps))
		var t1 := lerpf(a0, a1, float(k + 1) / float(steps))
		var d0 := Vector3(cos(t0), sin(t0), 0.0)
		var d1 := Vector3(cos(t1), sin(t1), 0.0)
		var front := Vector3(0, 0, depth)
		_quad(st, d0 * r_in + front, d0 * r_out + front, d1 * r_out + front, d1 * r_in + front)
		_quad(st, d0 * r_out, d1 * r_out, d1 * r_out + front, d0 * r_out + front)
		_quad(st, d1 * r_in, d0 * r_in, d0 * r_in + front, d1 * r_in + front)
	var e0 := Vector3(cos(a0), sin(a0), 0.0)
	var e1 := Vector3(cos(a1), sin(a1), 0.0)
	var f := Vector3(0, 0, depth)
	_quad(st, e0 * r_in, e0 * r_out, e0 * r_out + f, e0 * r_in + f)
	_quad(st, e1 * r_out, e1 * r_in, e1 * r_in + f, e1 * r_out + f)
	st.generate_normals()
	return st.commit()


## Two triangles a-b-c, a-c-d, wound so the face points at the viewer when
## the corners run counter-clockwise.
static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	st.set_smooth_group(-1)
	for v: Vector3 in [a, c, b, a, d, c]:
		st.add_vertex(v)


func _aabb_of(root: Node3D) -> AABB:
	var boxes: Array[AABB] = []
	_collect_aabb(root, Transform3D.IDENTITY, boxes, true)
	if boxes.is_empty():
		return AABB()
	var merged := boxes[0]
	for i in range(1, boxes.size()):
		merged = merged.merge(boxes[i])
	return merged


func _collect_aabb(node: Node, parent_xf: Transform3D, out: Array[AABB], is_root: bool) -> void:
	var xf := parent_xf
	if node is Node3D and not is_root:
		xf = parent_xf * (node as Node3D).transform
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null:
		var local := mi.mesh.get_aabb()
		var box := AABB()
		var started := false
		for i in 8:
			var corner := xf * local.get_endpoint(i)
			if not started:
				box = AABB(corner, Vector3.ZERO)
				started = true
			else:
				box = box.expand(corner)
		out.append(box)
	for child: Node in node.get_children():
		_collect_aabb(child, xf, out, false)


# --------------------------------------------------------------------------
# Materials
# --------------------------------------------------------------------------

func _tool_material(albedo: Texture2D) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = RetroStyle.get_surface_shader()
	mat.set_shader_parameter(&"albedo_color", Color.WHITE)
	mat.set_shader_parameter(&"albedo_texture", albedo)
	mat.set_shader_parameter(&"uv_tiling", Vector2.ONE)
	mat.set_shader_parameter(&"emission_strength", 0.12)
	mat.set_shader_parameter(&"emission_color", Color.WHITE)
	mat.set_shader_parameter(&"ambient_floor", 0.28)
	mat.render_priority = 6
	return mat


func _metal(color: Color, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = 0.84
	mat.roughness = roughness
	mat.emission_enabled = true
	mat.emission = color * 0.22
	mat.render_priority = 6
	return mat


## Painted (non-metal) surface: shell paint, rubber, leather.
func _paint(color: Color, roughness: float = 0.7) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.emission_enabled = true
	mat.emission = color * 0.18
	mat.render_priority = 6
	return mat


## Gives [param mat] a worn texture: tinted by its colour, sampled nearest
## (the PSX look) and mapped by position (triplanar), so every face of every
## box gets the same texel size. [param tile] repeats per metre.
static func wear(mat: StandardMaterial3D, tex: Texture2D, tile: float = 4.0) -> StandardMaterial3D:
	mat.albedo_texture = tex
	mat.emission_texture = tex
	# Add (the default) would light the raw texture on top of the tint.
	mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3.ONE * tile
	return mat


## A lit mark that reads from across the screen (green zones, lamps): its
## colour also glows, by [param glow].
func _glow(color: Color, glow: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.5
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = glow
	mat.render_priority = 6
	return mat


static func set_glow(mat: StandardMaterial3D, color: Color, glow: float) -> void:
	if mat == null:
		return
	mat.albedo_color = color
	mat.emission = color
	mat.emission_energy_multiplier = glow
