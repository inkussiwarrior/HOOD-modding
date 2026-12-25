class_name PhoneHolder
extends Node3D

## First-person phone. Rides on the active camera (first person, third person,
## the car's chase camera). Sits closer than the held item, slightly left of
## center, and leans toward the cursor. The screen is a live UI viewport.

const PHONE_SCENE := preload("res://assets/Phone/Phone.glb")
const SCREEN_SHADER := preload("res://shaders/phone_screen.gdshader")
const GRAIN_TEX := preload("res://assets/Phone/Phone_Screen_V4.png")

signal raised_changed(on: bool)

@export_group("Pose")
## Camera-local. +X right, +Y up, −Z forward. Default is closer than the hand
## and a little left of center so the screen is readable.
@export var hold_position := Vector3(-0.048, -0.062, -0.255)
@export var hold_rotation_degrees := Vector3(-16.0, 10.0, 5.0)
@export var hold_scale := 0.44

@export_group("Raise")
@export var raise_seconds := 0.28
@export var lower_seconds := 0.16
@export var raise_from := Vector3(0.04, -0.14, 0.06)
@export var raise_from_degrees := Vector3(-38.0, 18.0, 12.0)

@export_group("Focus")
## Inside an app ([method set_focused]) the phone comes up centred, facing
## the camera, its screen filling this much of the view's height.
@export var focus_fill := 0.82
@export var focus_seconds := 0.26
## How far in front of the camera the focused phone sits (scaled to fit).
@export var focus_distance := 0.08

@export_group("Cursor tilt")
@export var tilt_degrees := 10.0
@export var tilt_speed := 10.0
## Cursor tilt while focused, as a share of [member tilt_degrees].
@export var focus_tilt := 0.2

@export_group("Screen")
@export var grain_mix := 0.35
@export var flip_screen_v := false

var _model: Node3D
var _pivot: Node3D
var _screen_mesh: MeshInstance3D
var _screen_surface: int = -1
var _screen_mat: ShaderMaterial
var _screen_tris: Array[Dictionary] = []
var _uv_rect := Rect2(Vector2(0.112952, 0.011735), Vector2(0.767465, 0.959115))
var _wanted := false
var _suppressed := false
var _raised := false
var _anim: Tween
var _tilt := Vector2.ZERO
var _tilt_target := Vector2.ZERO
var _focused := false
## {position, rotation, scale} of the close-up, worked out once per view size.
var _focus_pose: Dictionary = {}
var _focus_key := Vector3.ZERO


func _ready() -> void:
	visible = false
	set_process(false)
	if not _is_local_avatar():
		return
	_pivot = Node3D.new()
	_pivot.name = "Pivot"
	add_child(_pivot)
	_model = PHONE_SCENE.instantiate() as Node3D
	if _model == null:
		push_warning("PhoneHolder: Phone.glb failed to instance")
		return
	_model.name = "Model"
	_pivot.add_child(_model)
	_disable_shadows(_model)
	_find_screen(_model)
	_cache_screen_tris()
	_apply_pose()


func _is_local_avatar() -> bool:
	var node: Node = self
	while node != null:
		if node is Player:
			var p := node as Player
			if p.peer_id <= 0:
				return true
			return multiplayer.multiplayer_peer == null \
				or p.peer_id == multiplayer.get_unique_id()
		node = node.get_parent()
	return true


func bind_screen(viewport: SubViewport) -> void:
	if _screen_mesh == null or viewport == null:
		return
	if _screen_mat == null:
		_screen_mat = ShaderMaterial.new()
		_screen_mat.shader = SCREEN_SHADER
	_screen_mat.set_shader_parameter(&"screen_tex", viewport.get_texture())
	_screen_mat.set_shader_parameter(&"grain_tex", GRAIN_TEX)
	_screen_mat.set_shader_parameter(&"uv_rect", Vector4(
		_uv_rect.position.x, _uv_rect.position.y,
		_uv_rect.end.x, _uv_rect.end.y))
	_screen_mat.set_shader_parameter(&"grain_mix", grain_mix)
	_screen_mat.set_shader_parameter(&"flip_v", flip_screen_v)
	_screen_mesh.set_surface_override_material(_screen_surface, _screen_mat)


## The screen surface for [ScreenOverlay] (drawn at window resolution over
## this mesh): mesh, triangles with UVs, the UV island, flip and dust look.
func screen_info() -> Dictionary:
	return {"mesh": _screen_mesh, "tris": _screen_tris, "uv_rect": _uv_rect,
		"flip_v": flip_screen_v, "grain_tex": GRAIN_TEX, "grain_mix": grain_mix}


func set_wanted(on: bool) -> void:
	if _wanted == on:
		return
	_wanted = on
	_sync_raised()


func set_suppressed(on: bool) -> void:
	if _suppressed == on:
		return
	_suppressed = on
	_sync_raised()


func is_raised() -> bool:
	return _raised


## Close-up for reading an app: centred, square to the camera, big.
func set_focused(on: bool) -> void:
	if _focused == on:
		return
	_focused = on
	if not _raised:
		return
	var pose := _rest_pose()
	var t := _fresh_anim()
	t.set_parallel(true)
	t.tween_property(self, ^"position", pose["position"], focus_seconds)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"rotation", pose["rotation"], focus_seconds)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"scale", pose["scale"], focus_seconds)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func is_focused() -> bool:
	return _focused


## Where the phone rests while raised: the hand pose, or the close-up.
func _rest_pose() -> Dictionary:
	if _focused:
		var focus := _compute_focus()
		if not focus.is_empty():
			return focus
	return {"position": hold_position, "rotation": hold_rotation_degrees * PI / 180.0,
		"scale": Vector3.ONE * hold_scale}


## Fits the screen mesh in the camera: turn it square to the lens (keeping the
## hand pose's roll), then size it so it fills [member focus_fill] of the view.
func _compute_focus() -> Dictionary:
	var cam := get_parent() as Camera3D
	if cam == null or _screen_mesh == null or _screen_tris.is_empty():
		return {}
	var view := Vector2(cam.get_viewport().get_visible_rect().size)
	var key := Vector3(view.x, view.y, cam.fov)
	if not _focus_pose.is_empty() and key.is_equal_approx(_focus_key):
		return _focus_pose
	# Screen mesh in this node's local frame (no holder pose, no tilt).
	var pivot_rot := _pivot.rotation if _pivot != null else Vector3.ZERO
	if _pivot != null:
		_pivot.rotation = Vector3.ZERO
	var to_mesh := global_transform.affine_inverse() * _screen_mesh.global_transform
	if _pivot != null:
		_pivot.rotation = pivot_rot
	var pts: Array[Vector3] = []
	for tri: Dictionary in _screen_tris:
		for k: String in ["a", "b", "c"]:
			pts.append(to_mesh * (tri[k] as Vector3))
	var center := Vector3.ZERO
	for p: Vector3 in pts:
		center += p
	center /= float(pts.size())
	var first: Dictionary = _screen_tris[0]
	var normal := (to_mesh.basis * ((first["b"] as Vector3) - (first["a"] as Vector3))).cross(
		to_mesh.basis * ((first["c"] as Vector3) - (first["a"] as Vector3))).normalized()
	var hold_basis := Basis.from_euler(hold_rotation_degrees * PI / 180.0)
	var hold_center := hold_position + hold_basis * (center * hold_scale)
	var facing := hold_basis * normal
	if facing.dot(-hold_center) < 0.0:
		facing = -facing
	var turn := Quaternion(facing.normalized(), Vector3(0.0, 0.0, 1.0))
	var focus_basis := Basis(turn) * hold_basis
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p: Vector3 in pts:
		var q := focus_basis * (p - center)
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	var extent := hi - lo
	if extent.x <= 0.0 or extent.y <= 0.0:
		return {}
	var dist := maxf(focus_distance, cam.near * 2.5)
	var view_h := 2.0 * dist * tan(deg_to_rad(cam.fov) * 0.5)
	var view_w := view_h * (view.x / maxf(view.y, 1.0))
	var fit := minf(focus_fill * view_h / extent.y, 0.92 * view_w / extent.x)
	# Centre the screen's box (not its vertex average) on the lens axis.
	var mid := (lo + hi) * 0.5
	_focus_pose = {
		"position": Vector3(0.0, 0.0, -dist) - focus_basis * (center * fit) - Vector3(mid.x, mid.y, 0.0) * fit,
		"rotation": focus_basis.get_euler(),
		"scale": Vector3.ONE * fit,
	}
	_focus_key = key
	return _focus_pose


func wants_raised() -> bool:
	return _wanted and not _suppressed


func _sync_raised() -> void:
	var show := wants_raised()
	if show == _raised:
		return
	if show:
		_play_raise()
	else:
		_play_lower()


func _process(delta: float) -> void:
	if not _raised:
		return
	_tick_tilt(delta)
	if _pivot != null:
		_pivot.rotation = Vector3(deg_to_rad(_tilt.x), deg_to_rad(_tilt.y), 0.0)


func _tick_tilt(delta: float) -> void:
	var n := _cursor_n()
	_tilt_target = Vector2(n.y, -n.x) * tilt_degrees * (focus_tilt if _focused else 1.0)
	var w := clampf(tilt_speed * delta, 0.0, 1.0)
	_tilt = _tilt.lerp(_tilt_target, w)


func _cursor_n() -> Vector2:
	var cam := get_parent() as Camera3D
	if cam == null:
		return Vector2.ZERO
	var vp := cam.get_viewport()
	var host := vp.get_parent() as SubViewportContainer
	var size := host.size if host != null else Vector2(vp.get_visible_rect().size)
	if size.x < 2.0 or size.y < 2.0:
		return Vector2.ZERO
	var mouse := get_tree().root.get_mouse_position() if host != null \
		else vp.get_mouse_position()
	if host != null:
		mouse = host.get_global_transform_with_canvas().affine_inverse() * mouse
	var n := (mouse / size - Vector2(0.5, 0.5)) * 2.0
	n.x = clampf(n.x, -1.0, 1.0)
	n.y = clampf(n.y, -1.0, 1.0)
	return n


## Ray from the FPS camera through [param vp_mouse] (game-viewport pixels).
## Returns screen UI UV in 0–1, or (−1, −1) on a miss.
func pick_screen_uv(cam: Camera3D, vp_mouse: Vector2) -> Vector2:
	if cam == null or _screen_mesh == null or _screen_tris.is_empty():
		return Vector2(-1, -1)
	var from := cam.project_ray_origin(vp_mouse)
	var dir := cam.project_ray_normal(vp_mouse)
	var xf := _screen_mesh.global_transform
	var inv := xf.affine_inverse()
	var local_from := inv * from
	var local_dir := inv.basis * dir
	var best_d := 1.0e9
	var best_uv := Vector2(-1, -1)
	for tri: Dictionary in _screen_tris:
		var hit: Variant = Geometry3D.ray_intersects_triangle(
			local_from, local_dir, tri["a"], tri["b"], tri["c"])
		if hit == null:
			continue
		var p := hit as Vector3
		var d := local_from.distance_to(p)
		if d >= best_d:
			continue
		best_d = d
		best_uv = _bary_uv(p, tri)
	if best_uv.x < 0.0:
		return best_uv
	return _mesh_uv_to_ui(best_uv)


func _mesh_uv_to_ui(mesh_uv: Vector2) -> Vector2:
	var span := _uv_rect.size
	if span.x < 0.0001 or span.y < 0.0001:
		return Vector2(-1, -1)
	var ui := (mesh_uv - _uv_rect.position) / span
	if flip_screen_v:
		ui.y = 1.0 - ui.y
	if ui.x < -0.02 or ui.x > 1.02 or ui.y < -0.02 or ui.y > 1.02:
		return Vector2(-1, -1)
	ui.x = clampf(ui.x, 0.0, 1.0)
	ui.y = clampf(ui.y, 0.0, 1.0)
	return ui


func _bary_uv(p: Vector3, tri: Dictionary) -> Vector2:
	var a: Vector3 = tri["a"]
	var b: Vector3 = tri["b"]
	var c: Vector3 = tri["c"]
	var v0 := b - a
	var v1 := c - a
	var v2 := p - a
	var d00 := v0.dot(v0)
	var d01 := v0.dot(v1)
	var d11 := v1.dot(v1)
	var d20 := v2.dot(v0)
	var d21 := v2.dot(v1)
	var denom := d00 * d11 - d01 * d01
	if absf(denom) < 0.0000001:
		return Vector2(-1, -1)
	var v := (d11 * d20 - d01 * d21) / denom
	var w := (d00 * d21 - d01 * d20) / denom
	var u := 1.0 - v - w
	var uv_a: Vector2 = tri["uva"]
	var uv_b: Vector2 = tri["uvb"]
	var uv_c: Vector2 = tri["uvc"]
	return uv_a * u + uv_b * v + uv_c * w


func _play_raise() -> void:
	_raised = true
	raised_changed.emit(true)
	visible = true
	set_process(true)
	_apply_pose()
	position = hold_position + raise_from
	rotation = (hold_rotation_degrees + raise_from_degrees) * PI / 180.0
	if _pivot != null:
		_pivot.rotation = Vector3.ZERO
	_tilt = Vector2.ZERO
	_tilt_target = Vector2.ZERO
	var pose := _rest_pose()
	var t := _fresh_anim()
	t.set_parallel(true)
	t.tween_property(self, ^"position", pose["position"], raise_seconds)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"rotation", pose["rotation"], raise_seconds)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(self, ^"scale", pose["scale"], raise_seconds)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _play_lower() -> void:
	_raised = false
	raised_changed.emit(false)
	set_process(false)
	if _pivot != null:
		_pivot.rotation = Vector3.ZERO
	var t := _fresh_anim()
	t.set_parallel(true)
	t.tween_property(self, ^"position", hold_position + raise_from, lower_seconds)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_property(self, ^"rotation",
		(hold_rotation_degrees + raise_from_degrees) * PI / 180.0, lower_seconds)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_property(self, ^"scale", Vector3.ONE * hold_scale, lower_seconds)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.set_parallel(false)
	t.tween_callback(func() -> void:
		if not _raised:
			visible = false
	)


func _fresh_anim() -> Tween:
	if _anim != null and _anim.is_valid():
		_anim.kill()
	_anim = create_tween()
	return _anim


func _apply_pose() -> void:
	position = hold_position
	rotation = hold_rotation_degrees * PI / 180.0
	scale = Vector3.ONE * hold_scale


func _disable_shadows(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		mi.extra_cull_margin = 2.0
	for child: Node in node.get_children():
		_disable_shadows(child)


func _find_screen(node: Node) -> void:
	if _screen_mesh != null and _named_screen():
		return
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				var mat := mi.mesh.surface_get_material(i)
				var n := String(mat.resource_name) if mat != null else ""
				if n.findn("screen") >= 0:
					_screen_mesh = mi
					_screen_surface = i
					return
				if _screen_mesh == null and mi.mesh.get_surface_count() > 1 and i == 1:
					_screen_mesh = mi
					_screen_surface = i
	for child: Node in node.get_children():
		_find_screen(child)


func _named_screen() -> bool:
	if _screen_mesh == null or _screen_mesh.mesh == null or _screen_surface < 0:
		return false
	var mat := _screen_mesh.mesh.surface_get_material(_screen_surface)
	return mat != null and String(mat.resource_name).findn("screen") >= 0


func _cache_screen_tris() -> void:
	_screen_tris.clear()
	if _screen_mesh == null or _screen_mesh.mesh == null or _screen_surface < 0:
		return
	var arrays := _screen_mesh.mesh.surface_get_arrays(_screen_surface)
	if arrays.is_empty():
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if verts.is_empty() or uvs.is_empty():
		return
	var uv_min := Vector2(1.0, 1.0)
	var uv_max := Vector2(0.0, 0.0)
	for uv: Vector2 in uvs:
		uv_min.x = minf(uv_min.x, uv.x)
		uv_min.y = minf(uv_min.y, uv.y)
		uv_max.x = maxf(uv_max.x, uv.x)
		uv_max.y = maxf(uv_max.y, uv.y)
	_uv_rect = Rect2(uv_min, uv_max - uv_min)
	if idx.is_empty():
		for i in range(0, verts.size() - 2, 3):
			_screen_tris.append(_tri(verts, uvs, i, i + 1, i + 2))
		return
	for i in range(0, idx.size() - 2, 3):
		_screen_tris.append(_tri(verts, uvs, idx[i], idx[i + 1], idx[i + 2]))


func _tri(verts: PackedVector3Array, uvs: PackedVector2Array, ia: int, ib: int, ic: int) -> Dictionary:
	return {
		"a": verts[ia], "b": verts[ib], "c": verts[ic],
		"uva": uvs[ia], "uvb": uvs[ib], "uvc": uvs[ic],
	}
