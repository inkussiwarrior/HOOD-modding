@tool
class_name WorldMapRig
extends Node3D

## Overhead fly camera for the fullscreen map. Tweak the cyan box in the
## inspector — that rectangle is the XZ band the camera is allowed to travel.

const GROUP := &"world_map_rig"
const GIZMO_LAYER := 20

static var current: WorldMapRig

## World XZ corner (x, z). Inclusive travel rectangle.
@export var bounds_min: Vector2 = Vector2(-117.305, -604.968):
	set(value):
		bounds_min = value
		_queue_gizmo()
@export var bounds_max: Vector2 = Vector2(237.665, 100.155):
	set(value):
		bounds_max = value
		_queue_gizmo()
## Ground of the gizmo volume. Drop this onto the street.
@export var bounds_floor: float = -13.0:
	set(value):
		bounds_floor = value
		_queue_gizmo()

@export_group("Zoom")
## Lowest the camera may fly (closest / most zoomed in).
@export var zoom_min: float = 28.0:
	set(value):
		zoom_min = value
		_queue_gizmo()
## Highest the camera may fly (farthest / most zoomed out).
@export var zoom_max: float = 160.0:
	set(value):
		zoom_max = value
		_queue_gizmo()
@export var zoom_default: float = 52.0
@export var zoom_step: float = 1.12
@export var fov: float = 52.0

@export_group("Move")
## World units per second at [member zoom_default]. Scales with height.
@export var move_speed: float = 42.0
@export var follow_speed: float = 10.0
@export var edge_pan_margin: float = 32.0
@export var edge_pan_speed: float = 0.85

var camera: Camera3D
var _active := false
var _target := Vector3.ZERO
var _gizmo: Node3D
var _fill: MeshInstance3D
var _wire: MeshInstance3D
var _gizmo_queued := false


func _enter_tree() -> void:
	add_to_group(GROUP)
	current = self
	if Engine.is_editor_hint():
		set_notify_transform(true)


func _exit_tree() -> void:
	_gizmo_queued = false
	_clear_gizmo()
	if current == self:
		current = null


func _ready() -> void:
	if Engine.is_editor_hint():
		_gizmo_queued = false
		_queue_gizmo()
		return
	_build_camera()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_queue_gizmo()
	elif what == NOTIFICATION_EDITOR_PRE_SAVE:
		_clear_gizmo()
	elif what == NOTIFICATION_EDITOR_POST_SAVE:
		_queue_gizmo()


func is_active() -> bool:
	return _active


func height() -> float:
	return _target.y if _active else zoom_default


func activate(focus: Vector3) -> void:
	if Engine.is_editor_hint():
		return
	if camera == null:
		_build_camera()
	if camera == null:
		return
	_target = Vector3(focus.x, _zoom_lo(), focus.z)
	_clamp_target()
	camera.global_position = _target
	camera.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	camera.fov = fov
	_apply_map_environment(true)
	camera.make_current()
	_active = true


func deactivate() -> void:
	if not _active:
		return
	_active = false
	_apply_map_environment(false)
	if camera != null:
		camera.clear_current(false)
	_restore_player_camera()


func pan_world(delta_xz: Vector2, snap := false) -> void:
	_target.x += delta_xz.x
	_target.z += delta_xz.y
	_clamp_target()
	if snap and camera != null:
		camera.global_position = Vector3(_target.x, camera.global_position.y, _target.z)


func zoom_by(factor: float) -> void:
	_target.y = clampf(_target.y / factor, _zoom_lo(), _zoom_hi())
	_clamp_target()


func tick(delta: float, pan_dir: Vector2) -> void:
	if not _active or camera == null:
		return
	if pan_dir.length_squared() > 0.0001:
		var dir := pan_dir.limit_length(1.0)
		var speed := move_speed * (_target.y / maxf(zoom_default, 1.0))
		_target.x += dir.x * speed * delta
		_target.z += dir.y * speed * delta
		_clamp_target()
	var w := 1.0 - exp(-follow_speed * delta)
	camera.global_position = camera.global_position.lerp(_target, w)
	camera.rotation_degrees = Vector3(-90.0, 0.0, 0.0)


func contains_xz(pos: Vector3) -> bool:
	var lo := _lo()
	var hi := _hi()
	return pos.x >= lo.x and pos.x <= hi.x and pos.z >= lo.y and pos.z <= hi.y


func world_to_screen(world: Vector3, ui_size: Vector2 = Vector2.ZERO) -> Vector2:
	if camera == null or not _active:
		return Vector2(-1, -1)
	if camera.is_position_behind(world):
		return Vector2(-1, -1)
	var source := camera.get_viewport()
	if source == null:
		return Vector2(-1, -1)
	var view_size := source.get_visible_rect().size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		return Vector2(-1, -1)
	if ui_size.x < 1.0 or ui_size.y < 1.0:
		ui_size = view_size
	return camera.unproject_position(world) * (ui_size / view_size)


func screen_delta_to_world(delta: Vector2, ui_size: Vector2 = Vector2.ZERO) -> Vector2:
	if camera == null:
		return Vector2.ZERO
	if ui_size.x < 1.0 or ui_size.y < 1.0:
		var source := camera.get_viewport()
		if source == null:
			return Vector2.ZERO
		ui_size = source.get_visible_rect().size
	if ui_size.x < 1.0 or ui_size.y < 1.0:
		return Vector2.ZERO
	var half_h := tan(deg_to_rad(camera.fov) * 0.5) * maxf(_target.y, 1.0)
	var half_w := half_h * (ui_size.x / ui_size.y)
	return Vector2(
		(delta.x / ui_size.x) * half_w * 2.0,
		(delta.y / ui_size.y) * half_h * 2.0)


func _build_camera() -> void:
	if camera != null:
		return
	camera = Camera3D.new()
	camera.name = "MapFlyCamera"
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.current = false
	camera.fov = fov
	camera.near = 0.8
	camera.far = 2400.0
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	# The local player's FP arms and held item stay off the map.
	camera.cull_mask = BuildingInterior.without_fp(camera.cull_mask)
	add_child(camera)
	var mid := _center()
	camera.position = Vector3(mid.x, zoom_default, mid.y)
	camera.rotation_degrees = Vector3(-90.0, 0.0, 0.0)


func _apply_map_environment(on: bool) -> void:
	if camera == null:
		return
	if not on:
		camera.environment = null
		return
	var env := _clone_world_environment()
	env.fog_enabled = false
	env.volumetric_fog_enabled = false
	if env.ambient_light_energy < 0.35:
		env.ambient_light_energy = 0.55
	camera.environment = env


func _clone_world_environment() -> Environment:
	var src: Environment = null
	if WorldRuntime.current != null:
		var we := WorldRuntime.current.world_environment
		if we != null:
			src = we.environment
	if src == null and is_inside_tree():
		var world := get_world_3d()
		if world != null:
			src = world.environment
	if src != null:
		return src.duplicate() as Environment
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.10, 0.12, 0.14)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.72, 0.74, 0.78)
	env.ambient_light_energy = 0.7
	return env


func _restore_player_camera() -> void:
	if UIManager == null:
		return
	var player := UIManager.local_player as Player
	if player != null and player.camera != null:
		player.camera.make_current()


func _clamp_target() -> void:
	var lo := _lo()
	var hi := _hi()
	_target.x = clampf(_target.x, lo.x, hi.x)
	_target.z = clampf(_target.z, lo.y, hi.y)
	_target.y = clampf(_target.y, _zoom_lo(), _zoom_hi())


func _lo() -> Vector2:
	return Vector2(minf(bounds_min.x, bounds_max.x), minf(bounds_min.y, bounds_max.y))


func _hi() -> Vector2:
	return Vector2(maxf(bounds_min.x, bounds_max.x), maxf(bounds_min.y, bounds_max.y))


func _center() -> Vector2:
	return (_lo() + _hi()) * 0.5


func _zoom_lo() -> float:
	return minf(zoom_min, zoom_max)


func _zoom_hi() -> float:
	return maxf(zoom_min, zoom_max)


func world_width() -> float:
	return maxf(1.0, _hi().x - _lo().x)


func world_depth() -> float:
	return maxf(1.0, _hi().y - _lo().y)


# --------------------------------------------------------------------------
# Editor gizmo
# --------------------------------------------------------------------------

func _queue_gizmo() -> void:
	if _gizmo_queued or not Engine.is_editor_hint():
		return
	_gizmo_queued = true
	if is_inside_tree():
		_update_gizmo.call_deferred()


func _clear_gizmo() -> void:
	if _gizmo != null and is_instance_valid(_gizmo):
		_gizmo.queue_free()
	_gizmo = null
	_fill = null
	_wire = null


func _update_gizmo() -> void:
	_gizmo_queued = false
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	if _gizmo == null or not is_instance_valid(_gizmo) or not _gizmo.is_inside_tree():
		_clear_gizmo()
		_gizmo = Node3D.new()
		_gizmo.name = "_MapBoundsGizmo"
		add_child(_gizmo, false, Node.INTERNAL_MODE_BACK)
		_fill = _make_gizmo_mesh("Fill")
		_gizmo.add_child(_fill, false, Node.INTERNAL_MODE_BACK)
		_wire = _make_gizmo_mesh("Wire")
		_gizmo.add_child(_wire, false, Node.INTERNAL_MODE_BACK)
	if _fill == null or not is_instance_valid(_fill) or _wire == null or not is_instance_valid(_wire):
		return
	if not _fill.is_inside_tree() or not _wire.is_inside_tree():
		return
	var w := world_width()
	var d := world_depth()
	var floor_y := bounds_floor
	var top_y := maxf(floor_y + 1.0, _zoom_hi())
	var mid_local := _to_local_point(Vector3(
		(_lo().x + _hi().x) * 0.5,
		floor_y + 0.15,
		(_lo().y + _hi().y) * 0.5))
	var box := BoxMesh.new()
	box.size = Vector3(w, 0.3, d)
	_fill.mesh = box
	_fill.material_override = _gizmo_fill_mat()
	_fill.transform = Transform3D(Basis.IDENTITY, mid_local)
	_wire.mesh = _gizmo_wire_mesh(floor_y, top_y)
	_wire.material_override = _gizmo_wire_mat()
	_wire.transform = Transform3D.IDENTITY


func _make_gizmo_mesh(mesh_name: String) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.name = mesh_name
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mesh.layers = 1 << (GIZMO_LAYER - 1)
	return mesh


func _to_local_point(world: Vector3) -> Vector3:
	return transform.affine_inverse() * world


func _gizmo_fill_mat() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(0.28, 0.78, 0.92, 0.22)
	mat.disable_fog = true
	return mat


func _gizmo_wire_mat() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.45, 0.92, 1.0, 1.0)
	mat.disable_fog = true
	return mat


func _gizmo_wire_mesh(floor_y: float, top_y: float) -> ImmediateMesh:
	var x0 := _lo().x
	var x1 := _hi().x
	var z0 := _lo().y
	var z1 := _hi().y
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	_gizmo_rect(mesh, x0, x1, z0, z1, floor_y)
	_gizmo_rect(mesh, x0, x1, z0, z1, top_y)
	_gizmo_line(mesh, Vector3(x0, floor_y, z0), Vector3(x0, top_y, z0))
	_gizmo_line(mesh, Vector3(x1, floor_y, z0), Vector3(x1, top_y, z0))
	_gizmo_line(mesh, Vector3(x0, floor_y, z1), Vector3(x0, top_y, z1))
	_gizmo_line(mesh, Vector3(x1, floor_y, z1), Vector3(x1, top_y, z1))
	mesh.surface_end()
	return mesh


func _gizmo_rect(mesh: ImmediateMesh, x0: float, x1: float, z0: float, z1: float, y: float) -> void:
	_gizmo_line(mesh, Vector3(x0, y, z0), Vector3(x1, y, z0))
	_gizmo_line(mesh, Vector3(x1, y, z0), Vector3(x1, y, z1))
	_gizmo_line(mesh, Vector3(x1, y, z1), Vector3(x0, y, z1))
	_gizmo_line(mesh, Vector3(x0, y, z1), Vector3(x0, y, z0))


func _gizmo_line(mesh: ImmediateMesh, a: Vector3, b: Vector3) -> void:
	mesh.surface_add_vertex(_to_local_point(a))
	mesh.surface_add_vertex(_to_local_point(b))
