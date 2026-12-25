class_name ScreenOverlay
extends Node

## Draws an in-world UI screen (the phone in the hand, the ATM glass) at
## window resolution, exactly where the 3D view draws it, so Pixelation
## ([member GameConfig.pixel_shrink]) chunks the world and the device body but
## never the screen. The device's own 3D screen surface still renders
## underneath (it shows at the chunky rim, and whenever this is off).
##
## The quad is a canvas item under the game view's [SubViewportContainer]: it
## draws right after the 3D picture, so the fade layer, the HUD and every
## window stay on top. Each frame (on [signal RenderingServer.frame_pre_draw],
## after every process, tween and the view smoothing, so it never trails the
## device) the screen's corners go through the game camera, and the shader
## maps each pixel back onto the screen with the inverse homography:
## perspective-correct at any tilt, any Pixelation, any window size. Clicks
## still use the owner's 3D ray ([method PhoneHolder.pick_screen_uv]), which
## lands on the same spot.

const PhysicsUtil := preload("res://scripts/core/physics_util.gd")
const SHADER := preload("res://shaders/ui_screen_overlay.gdshader")
## [method fit_view]: the screen texture's scale cap and pixel budget.
const MAX_SCALE := 4
const MAX_PIXELS := 2560 * 1440
## The drawn box reaches this far (game-view units) past the quad for the soft rim.
const RIM := 2.0

var _ci := RID()
var _parent_ci := RID()
var _mat: ShaderMaterial
var _mesh: MeshInstance3D
## Mesh-local corners of the screen UI: top-left, top-right, bottom-left.
var _corners := PackedVector3Array()
var _active := false
## Released: keep drawing until the device hides (the phone lowering), then stop.
var _releasing := false
var _showing := false
## Screen UI (x, y, 1) -> game-view position (homogeneous), this frame.
var _to_view := Basis()
var _host: SubViewportContainer


func _init() -> void:
	name = "ScreenOverlay"
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_ci = RenderingServer.canvas_item_create()
	RenderingServer.canvas_item_set_material(_ci, _mat.get_rid())
	RenderingServer.canvas_item_set_visible(_ci, false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _ci.is_valid():
		RenderingServer.free_rid(_ci)
		_ci = RID()


func _exit_tree() -> void:
	set_active(false)


## [param screen] is the device's [code]screen_info()[/code]: mesh, tris (its
## screen surface, mesh space, with UVs), uv_rect, flip_v, grain_tex,
## grain_mix. [param view] is the UI drawn on it.
func bind(screen: Dictionary, view: SubViewport) -> void:
	var mesh := screen.get("mesh") as MeshInstance3D
	var uv_rect: Rect2 = screen.get("uv_rect", Rect2(0.0, 0.0, 1.0, 1.0))
	var flip := bool(screen.get("flip_v", false))
	if mesh != _mesh:
		_mesh = mesh
		_corners = ui_corners(screen.get("tris", []), uv_rect, flip)
	_mat.set_shader_parameter(&"screen_tex", view.get_texture() if view != null else null)
	_mat.set_shader_parameter(&"grain_tex", screen.get("grain_tex"))
	_mat.set_shader_parameter(&"grain_mix", float(screen.get("grain_mix", 0.0)))
	_mat.set_shader_parameter(&"uv_rect", Vector4(uv_rect.position.x, uv_rect.position.y,
		uv_rect.end.x, uv_rect.end.y))
	_mat.set_shader_parameter(&"flip_v", flip)


## On: drawn every frame while the device is visible. Off: gone now.
func set_active(on: bool) -> void:
	_releasing = false
	if _active == on:
		return
	_active = on
	var hook := Callable(self, &"refresh")
	if on and not RenderingServer.frame_pre_draw.is_connected(hook):
		RenderingServer.frame_pre_draw.connect(hook)
	elif not on and RenderingServer.frame_pre_draw.is_connected(hook):
		RenderingServer.frame_pre_draw.disconnect(hook)
	if not on:
		_show(false)


## Keep drawing until the device hides (the phone's lower), then switch off.
func release() -> void:
	if _active:
		_releasing = true


func is_active() -> bool:
	return _active


## True while the screen is drawn through this overlay (last refresh).
func is_showing() -> bool:
	return _showing


## Where screen UI point [param ui] (0-1) is on the canvas (the coordinates of
## a mouse event's global position), as of the last refresh.
func ui_to_canvas(ui: Vector2) -> Vector2:
	var p := _to_view * Vector3(ui.x, ui.y, 1.0)
	if absf(p.z) < 0.000001 or _host == null:
		return Vector2(-1, -1)
	return _host.get_global_transform_with_canvas() * Vector2(p.x / p.z, p.y / p.z)


## The screen's on-canvas bounding box, as of the last refresh.
func screen_rect() -> Rect2:
	if not _showing:
		return Rect2()
	var box := Rect2(ui_to_canvas(Vector2.ZERO), Vector2.ZERO)
	for ui: Vector2 in [Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
		box = box.expand(ui_to_canvas(ui))
	return box


## Projects the screen and redraws the quad. Runs on frame_pre_draw while
## active; call it directly where nothing draws (headless tests).
func refresh() -> void:
	var on := _active and _project()
	if not on and _releasing and _active and (_mesh == null or not is_instance_valid(_mesh) \
			or not _mesh.is_visible_in_tree()):
		set_active(false)
		return
	_show(on)


func _show(on: bool) -> void:
	_showing = on
	if _ci.is_valid():
		RenderingServer.canvas_item_set_visible(_ci, on)


func _project() -> bool:
	if _mesh == null or not is_instance_valid(_mesh) or _corners.size() != 3:
		return false
	if not _mesh.is_visible_in_tree():
		return false
	var vp := _mesh.get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	var host := vp.get_parent() as SubViewportContainer if vp != null else null
	if cam == null or host == null or not host.is_visible_in_tree():
		return false
	var view_size := Vector2(vp.get_visible_rect().size)
	if view_size.x < 1.0 or view_size.y < 1.0 or host.size.x < 1.0 or host.size.y < 1.0:
		return false
	_attach(host)
	var xf := PhysicsUtil.drawn_transform(_mesh)
	var eye := cam.get_camera_transform()
	if cam.is_physics_interpolated_and_enabled():
		var drawn := PhysicsUtil.drawn_transform(cam).orthonormalized()
		eye = Transform3D(drawn.basis, drawn.origin + drawn.basis.y * cam.v_offset
			+ drawn.basis.x * cam.h_offset)
	var to_eye := eye.affine_inverse()
	var proj := cam.get_camera_projection()
	var clip: Array[Vector4] = []
	for corner: Vector3 in _corners:
		var v := to_eye * (xf * corner)
		clip.append(proj * Vector4(v.x, v.y, v.z, 1.0))
	var du := clip[1] - clip[0]
	var dv := clip[2] - clip[0]
	# Every corner (bottom-right too) in front of the near plane, or the 3D
	# surface is clipped and this would not match it.
	for w: float in [clip[0].w, clip[1].w, clip[2].w, clip[0].w + du.w + dv.w]:
		if w < cam.near:
			return false
	# Clip space -> game-view pixels -> the container's own units.
	var half := view_size * 0.5
	var scale := host.size / view_size
	_to_view = Basis(_view_h(du, half, scale), _view_h(dv, half, scale), _view_h(clip[0], half, scale))
	if absf(_to_view.determinant()) < 0.0000001:
		return false
	var inv := _to_view.inverse().transposed()
	_mat.set_shader_parameter(&"to_ui_x", inv.x)
	_mat.set_shader_parameter(&"to_ui_y", inv.y)
	_mat.set_shader_parameter(&"to_ui_w", inv.z)
	var box := Rect2()
	var first := true
	for ui: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
		var p := _to_view * Vector3(ui.x, ui.y, 1.0)
		var at := Vector2(p.x / p.z, p.y / p.z)
		box = Rect2(at, Vector2.ZERO) if first else box.expand(at)
		first = false
	box = box.grow(RIM).intersection(Rect2(Vector2.ZERO, host.size).grow(RIM))
	if box.size.x <= 0.0 or box.size.y <= 0.0:
		return false
	RenderingServer.canvas_item_clear(_ci)
	RenderingServer.canvas_item_add_rect(_ci, box, Color.WHITE)
	return true


## Clip-space vector -> homogeneous game-view position (container units).
## Linear, so it maps corner differences as well as corners.
static func _view_h(c: Vector4, half: Vector2, scale: Vector2) -> Vector3:
	return Vector3(half.x * (c.x + c.w) * scale.x, half.y * (c.w - c.y) * scale.y, c.w)


## The quad draws as a child of the game view's canvas item: after the 3D
## picture, before anything above the game view.
func _attach(host: SubViewportContainer) -> void:
	if host == _host and _parent_ci == host.get_canvas_item():
		return
	_host = host
	_parent_ci = host.get_canvas_item()
	RenderingServer.canvas_item_set_parent(_ci, _parent_ci)


## Mesh-local positions of the screen UI's top-left, top-right and
## bottom-left corners. The screen is one flat, linearly unwrapped surface
## (the phone's and the ATM's are), so one triangle fixes the UV-to-position map.
static func ui_corners(tris: Array, uv_rect: Rect2, flip_v: bool) -> PackedVector3Array:
	var best: Dictionary = {}
	var best_area := 0.0
	for tri: Dictionary in tris:
		var area := absf(((tri["uvb"] as Vector2) - (tri["uva"] as Vector2)).cross(
			(tri["uvc"] as Vector2) - (tri["uva"] as Vector2)))
		if area > best_area:
			best_area = area
			best = tri
	if best.is_empty() or best_area < 0.0000001:
		return PackedVector3Array()
	var out := PackedVector3Array()
	for ui: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)]:
		var st := Vector2(ui.x, 1.0 - ui.y if flip_v else ui.y)
		out.append(_uv_to_local(best, uv_rect.position + st * uv_rect.size))
	return out


static func _uv_to_local(tri: Dictionary, uv: Vector2) -> Vector3:
	var a: Vector3 = tri["a"]
	var uva: Vector2 = tri["uva"]
	var e1: Vector2 = (tri["uvb"] as Vector2) - uva
	var e2: Vector2 = (tri["uvc"] as Vector2) - uva
	var d := uv - uva
	var det := e1.cross(e2)
	var s := d.cross(e2) / det
	var t := e1.cross(d) / det
	return a + ((tri["b"] as Vector3) - a) * s + ((tri["c"] as Vector3) - a) * t


## Renders [param view]'s UI (laid out at [param base]) at a whole multiple
## of its size, so a screen filling [param fill] of the window's height is
## drawn about 1:1. A 2D stretch: layouts and pushed input stay in [param base]
## units. Returns the multiple.
static func fit_view(view: SubViewport, base: Vector2i, fill: float) -> int:
	if view == null:
		return 1
	var window_h := 720.0
	if view.is_inside_tree():
		window_h = float(view.get_tree().root.size.y)
	var k := clampi(ceili(window_h * fill / float(maxi(base.y, 1)) - 0.15), 1, MAX_SCALE)
	while k > 1 and base.x * base.y * k * k > MAX_PIXELS:
		k -= 1
	view.size_2d_override = base
	view.size_2d_override_stretch = true
	view.oversampling_override = float(k)
	if view.size != base * k:
		view.size = base * k
	return k
