class_name HeistMapView
extends SubViewportContainer

## The city seen from above, boxed inside the heist planner. A second
## [SubViewport] shares the game's [World3D] and carries its own hovering
## camera, so the planner can show the live map without hijacking the
## player's view. Travel bounds and zoom limits are borrowed from the
## [WorldMapRig] in the scene when one exists.

const DEFAULT_MIN := Vector2(-117.0, -605.0)
const DEFAULT_MAX := Vector2(238.0, 100.0)
const PITCH_DEG := 68.0
const FOLLOW := 6.5
const ZOOM_STEP := 1.14
const DEFAULT_ZOOM := 46.0
const MOVE_SPEED := 40.0

var _vp: SubViewport
var _cam: Camera3D
var _target := Vector3.ZERO ## x/z: look-at point on the ground. y: ground height.
var _height := DEFAULT_ZOOM
var _bounds_min := DEFAULT_MIN
var _bounds_max := DEFAULT_MAX
var _zoom_min := 22.0
var _zoom_max := 170.0
var _floor := -13.0
var _active := false


func _ready() -> void:
	stretch = true
	stretch_shrink = 2
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_MOVE
	clip_contents = true
	_vp = SubViewport.new()
	_vp.name = "MapViewport"
	_vp.disable_3d = false
	_vp.transparent_bg = false
	_vp.handle_input_locally = false
	_vp.audio_listener_enable_3d = false
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.positional_shadow_atlas_size = 1024
	add_child(_vp)
	_cam = Camera3D.new()
	_cam.name = "MapCamera"
	_cam.fov = 50.0
	_cam.near = 0.6
	_cam.far = 2600.0
	_cam.keep_aspect = Camera3D.KEEP_HEIGHT
	_cam.cull_mask = BuildingInterior.without_fp(_cam.cull_mask)
	_cam.current = true
	_vp.add_child(_cam)
	_pull_rig_config()
	var mid := (_bounds_min + _bounds_max) * 0.5
	_target = Vector3(mid.x, _floor, mid.y)
	_height = _zoom_max
	_place_camera(true)


func _pull_rig_config() -> void:
	var rig := WorldMapRig.current
	if rig == null:
		return
	_bounds_min = Vector2(minf(rig.bounds_min.x, rig.bounds_max.x), minf(rig.bounds_min.y, rig.bounds_max.y))
	_bounds_max = Vector2(maxf(rig.bounds_min.x, rig.bounds_max.x), maxf(rig.bounds_min.y, rig.bounds_max.y))
	_zoom_min = minf(rig.zoom_min, rig.zoom_max)
	_zoom_max = maxf(rig.zoom_min, rig.zoom_max)
	_floor = rig.bounds_floor


func is_active() -> bool:
	return _active


## Start rendering. `focus` is where the camera settles first.
func activate(focus: Vector3) -> void:
	_pull_rig_config()
	var world := _game_world()
	if world != null and _vp.world_3d != world:
		_vp.world_3d = world
	_apply_environment()
	_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_active = true
	_height = _zoom_max
	fly_to(focus, _zoom_max, true)


func deactivate() -> void:
	_active = false
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED


func camera() -> Camera3D:
	return _cam


func height() -> float:
	return _height


## Glide the camera over `world`. Negative `height` keeps the current zoom.
func fly_to(world: Vector3, height: float = -1.0, snap: bool = false) -> void:
	if world == Vector3.ZERO:
		return
	_target = Vector3(world.x, world.y, world.z)
	if height > 0.0:
		_height = clampf(height, _zoom_min, _zoom_max)
	_clamp()
	if snap:
		_place_camera(true)


func pan_world(delta_xz: Vector2, snap := false) -> void:
	_target.x += delta_xz.x
	_target.z += delta_xz.y
	_clamp()
	if snap:
		_place_camera(true)


func zoom_by(factor: float) -> void:
	_height = clampf(_height / factor, _zoom_min, _zoom_max)
	_clamp()


func zoom_step(inward: bool) -> void:
	zoom_by(ZOOM_STEP if inward else 1.0 / ZOOM_STEP)


## Call every frame while the planner is open.
func tick(delta: float, pan_dir: Vector2) -> void:
	if not _active:
		return
	if pan_dir.length_squared() > 0.0001:
		var dir := pan_dir.limit_length(1.0)
		var speed := MOVE_SPEED * (_height / DEFAULT_ZOOM)
		_target.x += dir.x * speed * delta
		_target.z += dir.y * speed * delta
		_clamp()
	_place_camera(false, delta)


## Screen-drag in container pixels → world metres on the ground plane.
func screen_delta_to_world(delta: Vector2) -> Vector2:
	if size.x < 1.0 or size.y < 1.0:
		return Vector2.ZERO
	var half_h := tan(deg_to_rad(_cam.fov) * 0.5) * maxf(_height, 1.0)
	var half_w := half_h * (size.x / size.y)
	return Vector2((delta.x / size.x) * half_w * 2.0, (delta.y / size.y) * half_h * 2.0)


## World → this container's local pixel space. (-1, -1) when behind the camera.
func world_to_local(world: Vector3) -> Vector2:
	if _cam == null or not _active:
		return Vector2(-1, -1)
	if _cam.is_position_behind(world):
		return Vector2(-1, -1)
	var vp_size := Vector2(_vp.size)
	if vp_size.x < 1.0 or vp_size.y < 1.0:
		return Vector2(-1, -1)
	return _cam.unproject_position(world) * (size / vp_size)


func is_inside(local: Vector2, margin: float = 0.0) -> bool:
	return local.x >= -margin and local.y >= -margin \
			and local.x <= size.x + margin and local.y <= size.y + margin


func _place_camera(snap: bool, delta: float = 0.0) -> void:
	if _cam == null:
		return
	var pitch := deg_to_rad(PITCH_DEG)
	# Camera sits behind (toward +Z) and above the look-at point.
	var back := _height / tan(pitch)
	var want := Vector3(_target.x, _target.y + _height, _target.z + back)
	if snap:
		_cam.global_position = want
	else:
		var w := 1.0 - exp(-FOLLOW * delta)
		_cam.global_position = _cam.global_position.lerp(want, w)
	_cam.look_at(Vector3(_target.x, _target.y, _target.z), Vector3.UP)


func _clamp() -> void:
	_target.x = clampf(_target.x, _bounds_min.x, _bounds_max.x)
	_target.z = clampf(_target.z, _bounds_min.y, _bounds_max.y)
	_height = clampf(_height, _zoom_min, _zoom_max)


func _game_world() -> World3D:
	if WorldRuntime.current != null and WorldRuntime.current.is_inside_tree():
		return WorldRuntime.current.get_world_3d()
	var player := UIManager.local_player as Node3D if UIManager != null else null
	if player != null and player.is_inside_tree():
		return player.get_world_3d()
	return null


func _apply_environment() -> void:
	var src: Environment = null
	if WorldRuntime.current != null and WorldRuntime.current.world_environment != null:
		src = WorldRuntime.current.world_environment.environment
	var env: Environment
	if src != null:
		env = src.duplicate() as Environment
		env.fog_enabled = false
		env.volumetric_fog_enabled = false
		if env.ambient_light_energy < 0.35:
			env.ambient_light_energy = 0.55
	else:
		env = Environment.new()
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.08, 0.1, 0.12)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.72, 0.74, 0.78)
		env.ambient_light_energy = 0.7
	_cam.environment = env
