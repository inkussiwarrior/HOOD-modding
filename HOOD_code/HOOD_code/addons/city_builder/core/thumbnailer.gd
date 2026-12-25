@tool
class_name CBThumbnailer
extends Node

## Palette thumbnails for scenes the editor has no preview for: renders one
## scene at a time in an offscreen SubViewport (own world, sun, camera framed
## on the merged mesh bounds), waits for the frame, and caches the PNG in the
## editor cache folder so later sessions load it straight from disk.
## Asynchronous on purpose: EditorInterface.make_mesh_previews pumps the main
## loop and re-entered (and crashed) when driven from a timer.

const SIZE := 144

## [path, Callable(path, Texture2D)]
var _queue: Array = []
var _busy := false


## Calls [param done] with a texture for [param path] (cached file or a new
## render, later). Nothing is called when the scene has no mesh.
func request(path: String, done: Callable) -> void:
	var cached := cache_file(path)
	if FileAccess.file_exists(cached) and FileAccess.get_modified_time(cached) >= FileAccess.get_modified_time(path):
		var img := Image.load_from_file(cached)
		if img != null and not img.is_empty():
			done.call(path, ImageTexture.create_from_image(img))
			return
	_queue.append([path, done])
	if not _busy:
		_next.call_deferred()


## Drops queued requests whose callable belongs to [param target].
func cancel(target: Object) -> void:
	_queue = _queue.filter(func(job: Array) -> bool: return (job[1] as Callable).get_object() != target)


static func cache_file(path: String) -> String:
	return EditorInterface.get_editor_paths().get_cache_dir().path_join("city_builder_thumbs").path_join(path.md5_text() + ".png")


func _next() -> void:
	if _busy or _queue.is_empty() or not is_inside_tree():
		return
	_busy = true
	var job: Array = _queue.pop_front()
	var path: String = job[0]
	var done: Callable = job[1]
	var tex := await _render(path)
	_busy = false
	if tex != null and done.is_valid():
		done.call(path, tex)
	if not _queue.is_empty():
		_next.call_deferred()


func _render(path: String) -> Texture2D:
	var packed := load(path) as PackedScene
	if packed == null:
		return null
	var scene := packed.instantiate() as Node3D
	if scene == null:
		return null
	scene.scene_file_path = ""
	scene.process_mode = Node.PROCESS_MODE_DISABLED
	var vp := SubViewport.new()
	vp.size = Vector2i(SIZE, SIZE)
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 40, 0)
	vp.add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.75, 0.75, 0.8)
	env.environment.ambient_light_energy = 0.8
	vp.add_child(env)
	var cam := Camera3D.new()
	cam.fov = 35.0
	vp.add_child(cam)
	vp.add_child(scene)
	add_child(vp)
	var box := CBSnap.local_bounds(scene)
	var radius := maxf(box.size.length() * 0.5, 0.2)
	var dir := Vector3(1.0, 0.75, 1.3).normalized()
	var dist := radius / sin(deg_to_rad(cam.fov * 0.5)) * 1.05
	cam.far = dist * 4.0 + 10.0
	cam.near = maxf(dist * 0.01, 0.02)
	cam.look_at_from_position(box.get_center() + dir * dist, box.get_center())
	for i in 3:
		await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image() if is_instance_valid(vp) else null
	if is_instance_valid(vp):
		vp.queue_free()
	if img == null or img.is_empty():
		return null
	DirAccess.make_dir_recursive_absolute(cache_file(path).get_base_dir())
	img.save_png(cache_file(path))
	return ImageTexture.create_from_image(img)
