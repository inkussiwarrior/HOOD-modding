class_name MenuShot
extends Node3D

## Title-screen camera plus a standing tenant. Drop this scene in the world,
## then drag `MenuCamera` and `Character` to taste. At boot the body is the
## saved tenant, or a random catalog face when there is no save.
##
## Fly-in ([method begin_fly_in], driven by the main menu): the camera starts
## at [member fly_in_from] up the street, curves through [member fly_in_bend]
## and lands on its rest pose, eased in and out, aimed at the tenant until it
## settles into the rest framing. Both points are in this node's space, so
## they move with the shot; [method fly_in_transform] gives any point of it.

const ClothingShop := preload("res://scripts/props/clothing_catalog.gd")

@export_group("Cursor look")
@export var look_yaw_degrees := 2.4
@export var look_pitch_degrees := 1.5
@export var look_speed := 3.2

@export_group("Fly-in")
## Where the title-screen fly-in starts (this node's space): 15.5 m behind the
## camera and 2.4 m up, mid-street in Brookhatten's storefront alley.
@export var fly_in_from := Vector3(-3.5, 2.4, 15.5)
## The fly-in curves through this pull point (quadratic Bezier), a gentle
## swing to the camera's left on the way down.
@export var fly_in_bend := Vector3(-2.9, 1.9, 7.0)
## The tenant point the camera tracks while it flies (above its feet).
@export var fly_in_aim_height := 1.2
## Share of the (eased) flight after which the aim hands over to the rest
## framing, so the last stretch lands on the exact menu shot.
@export var fly_in_settle := 0.45
## Lens at the start of the flight (degrees); it widens to the camera's own
## with the hand-over, so the far-off tenant reads.
@export var fly_in_fov := 50.0

@onready var camera: Camera3D = $MenuCamera
@onready var character: CharacterVisual = $Character

var _rest_basis: Basis = Basis.IDENTITY
var _rest_origin := Vector3.ZERO
var _rest_fov := 75.0
var _rest_captured := false
var _look := Vector2.ZERO
## The camera is on the fly-in path (no cursor look meanwhile).
var _flying := false


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	if Net.is_online():
		set_shot_active(false)
		return
	set_shot_active(true)
	_apply_body()


func set_shot_active(enabled: bool) -> void:
	visible = enabled
	process_mode = Node.PROCESS_MODE_INHERIT if enabled else Node.PROCESS_MODE_DISABLED
	if camera == null:
		camera = get_node_or_null(^"MenuCamera") as Camera3D
	if camera == null:
		return
	if enabled:
		_capture_or_restore_rest()
		camera.make_current()
	else:
		end_fly_in()
		if camera.current:
			camera.clear_current(false)


## Puts the camera at the start of the fly-in; [method set_fly_in] moves it.
func begin_fly_in() -> void:
	if camera == null:
		return
	_capture_or_restore_rest()
	_flying = true
	set_fly_in(0.0)


## The camera at [param k] (0..1, time share; eased here) along the fly-in.
func set_fly_in(k: float) -> void:
	if camera == null or not _flying:
		return
	camera.transform = fly_in_transform(k)
	camera.fov = fly_in_lens(k)


## On the rest pose (the menu shot), cursor look from centre.
func end_fly_in() -> void:
	if not _flying:
		return
	_flying = false
	_look = Vector2.ZERO
	if camera != null and _rest_captured:
		camera.transform = Transform3D(_rest_basis, _rest_origin)
		camera.fov = _rest_fov


func is_flying() -> bool:
	return _flying


## The camera's transform (this node's space) at [param k] (0..1) of the
## fly-in: smoothstep eased along the curve, aimed at the tenant, turning into
## the rest framing after [member fly_in_settle]. k 1 is the rest pose.
func fly_in_transform(k: float) -> Transform3D:
	if not _rest_captured:
		_capture_or_restore_rest()
	var e := smoothstep(0.0, 1.0, clampf(k, 0.0, 1.0))
	if e >= 1.0:
		return Transform3D(_rest_basis, _rest_origin)
	var at := fly_in_from.lerp(fly_in_bend, e).lerp(fly_in_bend.lerp(_rest_origin, e), e)
	var rest := Basis(_rest_basis.get_rotation_quaternion())
	var basis := rest
	var aim := fly_in_aim() - at
	if aim.length_squared() > 0.01:
		var track := Basis.looking_at(aim, Vector3.UP)
		basis = track.slerp(rest, smoothstep(fly_in_settle, 1.0, e))
	return Transform3D(basis, at)


## The lens (degrees) at [param k] of the fly-in: [member fly_in_fov] widening
## to the camera's own as the aim hands over.
func fly_in_lens(k: float) -> float:
	if not _rest_captured:
		_capture_or_restore_rest()
	var e := smoothstep(0.0, 1.0, clampf(k, 0.0, 1.0))
	return lerpf(fly_in_fov, _rest_fov, smoothstep(fly_in_settle, 1.0, e))


## The tracked point on the tenant (this node's space).
func fly_in_aim() -> Vector3:
	var feet := character.position if character != null else Vector3.ZERO
	return feet + Vector3.UP * fly_in_aim_height


func _process(delta: float) -> void:
	if camera == null or not visible or _flying:
		return
	if not _rest_captured:
		_capture_or_restore_rest()
	var n := _cursor_n()
	var target := Vector2(-n.x * look_yaw_degrees, -n.y * look_pitch_degrees)
	var w := clampf(look_speed * delta, 0.0, 1.0)
	_look = _look.lerp(target, w)
	var extra := Basis.from_euler(Vector3(deg_to_rad(_look.y), deg_to_rad(_look.x), 0.0))
	camera.transform.basis = _rest_basis * extra


func _cursor_n() -> Vector2:
	var win := get_tree().root
	var size := win.get_visible_rect().size
	if size.x < 2.0 or size.y < 2.0:
		return Vector2.ZERO
	var n := (win.get_mouse_position() / size - Vector2(0.5, 0.5)) * 2.0
	n.x = clampf(n.x, -1.0, 1.0)
	n.y = clampf(n.y, -1.0, 1.0)
	return n


func _capture_or_restore_rest() -> void:
	if camera == null:
		return
	if _rest_captured:
		camera.transform = Transform3D(_rest_basis, _rest_origin)
		camera.fov = _rest_fov
		_look = Vector2.ZERO
		return
	_rest_basis = camera.transform.basis
	_rest_origin = camera.transform.origin
	_rest_fov = camera.fov
	_rest_captured = true


func _apply_body() -> void:
	dress_tenant(character)


## Dresses [param body] as the saved tenant (model, look, the clothes worn
## when they quit) and leaves it on its idle. No save: a random catalog face,
## or the default look when [param random_fallback] is off ([MenuOffice]).
static func dress_tenant(body: CharacterVisual, random_fallback: bool = true) -> void:
	if body == null:
		return
	var path := SaveGame.peek_local_body_model()
	if CharacterCatalog.is_valid_path(path):
		body.set_model_path(path)
	else:
		var saved := SaveGame.peek_local_appearance()
		var look := CharacterLook.defaults()
		if not saved.is_empty():
			look = CharacterLook.from_json(saved)
		elif random_fallback:
			look = CharacterLook.random()
		body.set_model_path(path if CharacterLook.is_custom_model(path) else CharacterLook.model_for(look))
		body.set_look(look)
	# Same clothes the saved tenant had on when they quit.
	body.set_worn_pieces(ClothingShop.worn_pieces(SaveGame.peek_local_worn()))
	body.play_idle()
