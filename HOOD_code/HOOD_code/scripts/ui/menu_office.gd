class_name MenuOffice
extends Node3D

## The title screen's room (`scenes/menu/menu_office.tscn`): the Kastel HQ
## boss office rebuilt on its own, the tenant in the chair behind the desk and
## a CRT monitor on the desk's left turned to the camera. [MainMenu] renders
## it in its own [SubViewport] and draws the menu on the monitor's glass
## ([member screen]); nothing here knows about the menu.
##
## Drag `MenuCamera` (Preview in the 3D viewport), `Seat` and
## `Decor/Desktop/Monitor` to taste: the camera's scene pose is the rest
## shot, and every helper reads the nodes where they are. The body is the
## saved tenant ([method MenuShot.dress_tenant]), else the default look.
##
## Push-in ([method begin_fly_in], driven by the main menu): the camera
## starts at [member fly_in_from] by the door and settles on the rest shot.

@export_group("Camera")
## How far the view turns after the cursor (degrees at the screen edge).
@export var look_yaw_degrees := 1.1
@export var look_pitch_degrees := 0.7
@export var look_speed := 3.2
## Breathing sway: the camera's rise and fall (m) and its period (s).
@export var sway_height := 0.004
@export var sway_seconds := 7.0
## The shot is framed for this aspect; a narrower window (4:3, 5:4) gets a
## wider lens so the monitor and the tenant both stay in it.
@export var framed_aspect := 16.0 / 9.0

@export_group("Push-in")
## Where the push-in starts (this node's space): by the door, standing height.
@export var fly_in_from := Vector3(0.95, 1.62, 2.35)
## It curves through this pull point (quadratic Bezier).
@export var fly_in_bend := Vector3(0.55, 1.5, 1.6)
## Lens at the start (degrees); it narrows to the camera's own on the way.
@export var fly_in_fov := 52.0
## Share of the (eased) move after which the aim hands over to the rest shot.
@export var fly_in_settle := 0.35

@export_group("Tenant")
## How far the tenant's head turns after the cursor (degrees).
@export var head_yaw_degrees := 14.0
@export var head_pitch_degrees := 6.0
## Where the hands rest on the desk (this node's space): `HandLeft` /
## `HandRight` markers in the scene. The body leans in this far (degrees).
@export var desk_lean_degrees := 7.0
## The elbows point this way from the arm (the tenant's space: out and down).
@export var elbow_out := 0.9
@export var elbow_down := 0.8

@onready var camera: Camera3D = $MenuCamera
@onready var character: CharacterVisual = $Seat/Character
@onready var seat: Node3D = $Seat
## The picture area on the monitor's glass (a [QuadMesh] facing its +Z).
@onready var screen: MeshInstance3D = $Decor/Desktop/Monitor/Screen

var _rest := Transform3D.IDENTITY
var _rest_fov := 40.0
var _rest_captured := false
var _look := Vector2.ZERO
var _flying := false
var _clock := 0.0
var _screen_mat: StandardMaterial3D


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	_capture_rest()
	_seat_tenant()


## The camera's rest shot is the pose it has in the scene.
func _capture_rest() -> void:
	if _rest_captured or camera == null:
		return
	_rest = camera.transform
	_rest_fov = camera.fov
	_rest_captured = true


func _seat_tenant() -> void:
	if character == null:
		return
	MenuShot.dress_tenant(character, false)
	character.set_seated(true)
	_pose_at_desk()


## The sit clip leaves the arms hanging: a modifier after the animation leans
## the body in and lays the hands on the desk (two-bone IK to the `HandLeft`
## / `HandRight` markers), with a slow breath and the odd finger tap.
func _pose_at_desk() -> void:
	var found := character.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return
	var skeleton := found[0] as Skeleton3D
	var old := skeleton.get_node_or_null(^"DeskPose")
	if old != null:
		old.free()
	var pose := DeskPose.new()
	pose.name = "DeskPose"
	pose.office = self
	skeleton.add_child(pose)


## Where a hand rests, in this node's space ([param left]: the tenant's left).
func hand_rest(left: bool) -> Vector3:
	var marker := get_node_or_null(^"Seat/HandLeft" if left else ^"Seat/HandRight") as Node3D
	return to_local(marker.global_position) if marker != null else head_point() + Vector3(0, -0.3, 0.5)


## Where the desk pose last put a hand, in this node's space (the skeleton
## itself shows the clip's pose again outside its modifiers); INF before the
## first posed frame.
func hand_point(left: bool) -> Vector3:
	var pose := character.find_child("DeskPose", true, false) as DeskPose if character != null else null
	if pose == null:
		return Vector3.INF
	return pose.left_hand if left else pose.right_hand


## Runs after the animation and the head aim ([AimOffsetModifier]).
class DeskPose extends SkeletonModifier3D:
	var office: MenuOffice
	var left_hand := Vector3.INF
	var right_hand := Vector3.INF
	var _clock := 0.0

	func _process_modification() -> void:
		var skeleton := get_skeleton()
		if skeleton == null or office == null or not office.character.is_seated():
			return
		_clock += skeleton.get_process_delta_time()
		var body := skeleton.find_bone("body")
		if body < 0:
			return
		# Lean in from the hips (the legs stay where the sit clip put them).
		var legs := {}
		for leg: String in ["upperleg.l", "upperleg.r"]:
			var i := skeleton.find_bone(leg)
			if i >= 0:
				legs[i] = skeleton.get_bone_global_pose(i)
		var hips := skeleton.get_bone_global_pose(body)
		var breath := sin(_clock * TAU / 4.6)
		var lean := deg_to_rad(office.desk_lean_degrees + breath * 0.5)
		var to_skel := skeleton.global_transform.affine_inverse()
		var forward := (to_skel.basis * office.seat.global_basis.z * -1.0).normalized()
		var side := Vector3.UP.cross(forward).normalized()
		hips.basis = Basis(side, -lean) * hips.basis
		skeleton.set_bone_global_pose(body, hips)
		for i: int in legs:
			skeleton.set_bone_global_pose(i, legs[i])
		for left: bool in [true, false]:
			var tag := "l" if left else "r"
			var upper := skeleton.find_bone("upperarm." + tag)
			var lower := skeleton.find_bone("lowerarm." + tag)
			var hand := skeleton.find_bone("hand." + tag)
			if upper < 0 or lower < 0 or hand < 0:
				continue
			var target := to_skel * office.to_global(office.hand_rest(left))
			# A finger tap now and then on the right, a slow shift on the left.
			if left:
				target += forward * sin(_clock * TAU / 9.0) * 0.006
			else:
				var beat := fmod(_clock, 5.2)
				target.y += maxf(sin(beat * TAU * 2.4), 0.0) * 0.012 if beat < 0.84 else 0.0
			var out := side * (1.0 if left else -1.0)
			# Which way is the tenant's left in the skeleton: the left shoulder's side.
			var s := skeleton.get_bone_global_pose(upper)
			var other := skeleton.find_bone("upperarm." + ("r" if left else "l"))
			if other >= 0:
				out = (s.origin - skeleton.get_bone_global_pose(other).origin).normalized()
			var e := skeleton.get_bone_global_pose(lower)
			var h := skeleton.get_bone_global_pose(hand)
			var a := s.origin.distance_to(e.origin)
			var b := e.origin.distance_to(h.origin)
			var reach := target - s.origin
			var d := clampf(reach.length(), absf(a - b) + 0.01, a + b - 0.005)
			var dir := reach.normalized()
			var pole := out * office.elbow_out + Vector3.DOWN * office.elbow_down
			pole = (pole - dir * pole.dot(dir)).normalized()
			var along := (a * a + d * d - b * b) / (2.0 * d)
			var elbow := s.origin + dir * along + pole * sqrt(maxf(a * a - along * along, 0.0))
			var wrist := s.origin + dir * d
			s = _aimed(s, s.origin, elbow - s.origin)
			skeleton.set_bone_global_pose(upper, s)
			e = _aimed(skeleton.get_bone_global_pose(lower), elbow, wrist - elbow)
			skeleton.set_bone_global_pose(lower, e)
			# The hand lies flat, along the forearm.
			var flat := wrist - elbow
			flat.y *= 0.15
			skeleton.set_bone_global_pose(hand, _aimed(skeleton.get_bone_global_pose(hand), wrist, flat))
			var placed := office.to_local(skeleton.global_transform * skeleton.get_bone_global_pose(hand).origin)
			if left:
				left_hand = placed
			else:
				right_hand = placed

	## [param pose] moved to [param at] with its +Y (the bone's length) along
	## [param dir], turned the short way so its roll and scale stay.
	static func _aimed(pose: Transform3D, at: Vector3, dir: Vector3) -> Transform3D:
		var from := pose.basis.y.normalized()
		var to := dir.normalized()
		var axis := from.cross(to)
		var basis := pose.basis
		if axis.length_squared() > 0.0000001:
			basis = Basis(axis.normalized(), from.angle_to(to)) * basis
		return Transform3D(basis, at)


## True once the tenant is in the chair's sit pose.
func is_seated() -> bool:
	return character != null and character.is_seated()


# --------------------------------------------------------------------------
# The monitor's screen
# --------------------------------------------------------------------------

## Shows [param picture] (the menu's [ViewportTexture]) on the glass in the
## room, unlit, so the 3D picture matches what the menu draws over it.
func set_screen_texture(picture: Texture2D) -> void:
	if screen == null:
		return
	if _screen_mat == null:
		_screen_mat = StandardMaterial3D.new()
		_screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_screen_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		screen.material_override = _screen_mat
	_screen_mat.albedo_texture = picture
	_screen_mat.albedo_color = Color.WHITE if picture != null else Color(0.02, 0.03, 0.03)


## True while the glass shows a picture (dark during the push-in).
func is_screen_lit() -> bool:
	return _screen_mat != null and _screen_mat.albedo_texture != null


## Width and height of the picture area (m).
func screen_size() -> Vector2:
	var quad := screen.mesh as QuadMesh if screen != null else null
	return quad.size if quad != null else Vector2.ONE


## The picture's corners in the world: top left, top right, bottom right,
## bottom left, as seen from in front of the glass.
func screen_corners() -> PackedVector3Array:
	var out := PackedVector3Array()
	if screen == null:
		return out
	var half := screen_size() * 0.5
	var xf := screen.global_transform
	for c: Vector2 in [Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		out.append(xf * Vector3(c.x * half.x, c.y * half.y, 0.0))
	return out


## The same corners in the camera's viewport pixels; empty when any of them
## is behind the camera.
func screen_quad() -> PackedVector2Array:
	var out := PackedVector2Array()
	if camera == null:
		return out
	for corner: Vector3 in screen_corners():
		if camera.is_position_behind(corner):
			return PackedVector2Array()
		out.append(camera.unproject_position(corner))
	return out


## Where the camera ray through [param view_pos] (viewport pixels) meets the
## picture: 0..1 across and down it, or (-1, -1) off the glass or from behind.
func screen_uv_at(view_pos: Vector2) -> Vector2:
	if camera == null or screen == null:
		return Vector2(-1, -1)
	var xf := screen.global_transform
	var normal := xf.basis.z.normalized()
	var from := camera.project_ray_origin(view_pos)
	var dir := camera.project_ray_normal(view_pos)
	var facing := dir.dot(normal)
	if facing > -0.0001:
		return Vector2(-1, -1)
	var hit := from + dir * ((xf.origin - from).dot(normal) / facing)
	var local := xf.affine_inverse() * hit
	var size := screen_size()
	var uv := Vector2(local.x / size.x + 0.5, 0.5 - local.y / size.y)
	if uv.x < 0.0 or uv.x > 1.0 or uv.y < 0.0 or uv.y > 1.0:
		return Vector2(-1, -1)
	return uv


## The camera's viewport pixel showing the picture's point [param uv] (0..1
## across and down it).
func screen_view_point(uv: Vector2) -> Vector2:
	if camera == null or screen == null:
		return Vector2(-1, -1)
	var size := screen_size()
	return camera.unproject_position(screen.global_transform
		* Vector3((uv.x - 0.5) * size.x, (0.5 - uv.y) * size.y, 0.0))


## Degrees between the glass's normal and the line to the camera (0: the
## monitor looks straight at it).
func screen_facing_degrees() -> float:
	if camera == null or screen == null:
		return 180.0
	var to_cam := (camera.global_position - screen.global_position).normalized()
	return rad_to_deg(screen.global_transform.basis.z.normalized().angle_to(to_cam))


# --------------------------------------------------------------------------
# Push-in
# --------------------------------------------------------------------------

## Puts the camera at the start of the push-in; [method set_fly_in] moves it.
func begin_fly_in() -> void:
	if camera == null:
		return
	_capture_rest()
	_flying = true
	set_fly_in(0.0)


## The camera at [param k] (0..1, time share; eased here) of the push-in.
func set_fly_in(k: float) -> void:
	if camera == null or not _flying:
		return
	camera.transform = fly_in_transform(k)
	camera.fov = fitted_fov(fly_in_lens(k))


## On the rest shot, cursor look from centre.
func end_fly_in() -> void:
	if not _flying:
		return
	_flying = false
	_look = Vector2.ZERO
	if camera != null and _rest_captured:
		camera.transform = _rest
		camera.fov = fitted_fov(_rest_fov)


func is_flying() -> bool:
	return _flying


## The camera's transform (this node's space) at [param k] (0..1) of the
## push-in: smoothstep eased along the curve, aimed at the desk, turning into
## the rest framing after [member fly_in_settle]. k 1 is the rest shot.
func fly_in_transform(k: float) -> Transform3D:
	_capture_rest()
	var e := smoothstep(0.0, 1.0, clampf(k, 0.0, 1.0))
	if e >= 1.0:
		return _rest
	var at := fly_in_from.lerp(fly_in_bend, e).lerp(fly_in_bend.lerp(_rest.origin, e), e)
	var rest := Basis(_rest.basis.get_rotation_quaternion())
	var basis := rest
	var aim := fly_in_aim() - at
	if aim.length_squared() > 0.01:
		basis = Basis.looking_at(aim, Vector3.UP).slerp(rest, smoothstep(fly_in_settle, 1.0, e))
	return Transform3D(basis, at)


func fly_in_lens(k: float) -> float:
	_capture_rest()
	var e := smoothstep(0.0, 1.0, clampf(k, 0.0, 1.0))
	return lerpf(fly_in_fov, _rest_fov, e)


## [param fov] (degrees, as framed at [member framed_aspect]) for the
## viewport the camera draws in: the same on that aspect or wider, opened up
## on a narrower one so the same width of the room shows.
func fitted_fov(fov: float) -> float:
	var view := camera.get_viewport() if camera != null else null
	if view == null:
		return fov
	var size := view.get_visible_rect().size
	if size.x < 1.0 or size.y < 1.0:
		return fov
	var aspect := size.x / size.y
	if aspect >= framed_aspect:
		return fov
	return clampf(rad_to_deg(2.0 * atan(tan(deg_to_rad(fov) * 0.5) * framed_aspect / aspect)), 1.0, 120.0)


## The point the push-in tracks (this node's space): midway between the
## tenant's head and the monitor's screen.
func fly_in_aim() -> Vector3:
	return (head_point() + to_local(screen.global_position)) * 0.5


## About where the seated tenant's head is (this node's space).
func head_point() -> Vector3:
	return seat.position + Vector3.UP * 0.72


# --------------------------------------------------------------------------
# Idle life
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if camera == null or not is_visible_in_tree():
		return
	var n := _cursor_n()
	_turn_head(n, delta)
	if _flying:
		return
	_clock += delta
	var target := Vector2(-n.x * look_yaw_degrees, -n.y * look_pitch_degrees)
	_look = _look.lerp(target, clampf(look_speed * delta, 0.0, 1.0))
	var extra := Basis.from_euler(Vector3(deg_to_rad(_look.y), deg_to_rad(_look.x), 0.0))
	var rise := sin(_clock * TAU / maxf(sway_seconds, 0.1)) * sway_height
	camera.transform = Transform3D(_rest.basis * extra, _rest.origin + Vector3.UP * rise)
	camera.fov = fitted_fov(_rest_fov)


## The tenant's eyes follow the cursor a little (the seat keeps the body).
## He faces the camera, so the cursor's screen left is his right: a
## clockwise (negative) yaw.
func _turn_head(n: Vector2, delta: float) -> void:
	if character == null or not character.is_seated():
		return
	var facing := seat.global_rotation.y
	character.set_look_aim(deg_to_rad(-n.y * head_pitch_degrees),
		facing + deg_to_rad(n.x * head_yaw_degrees), facing, false, delta)


## Smoke only: a cursor (-1..1 each way) used instead of the mouse; INF: none.
var test_cursor := Vector2.INF


## Cursor from the middle of the window, -1..1 each way.
func _cursor_n() -> Vector2:
	if test_cursor.is_finite():
		return test_cursor
	var win := get_tree().root
	var size := win.get_visible_rect().size
	if size.x < 2.0 or size.y < 2.0:
		return Vector2.ZERO
	var n := (win.get_mouse_position() / size - Vector2(0.5, 0.5)) * 2.0
	return Vector2(clampf(n.x, -1.0, 1.0), clampf(n.y, -1.0, 1.0))
